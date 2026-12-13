import 'dart:async';

import 'package:flutter/foundation.dart';

/// Follows a playing clip word by word, from the clock alone.
///
/// Driven by elapsed playback time rather than by counting ticks, so a late
/// timer never puts it behind, and a pause is just the clock stopping: [hold]
/// freezes on the current word, and [start] again from wherever the resumed
/// audio begins carries on in step.
class WordFollower {
  WordFollower(this.onWord, {@visibleForTesting Stopwatch? clock})
      : _clock = clock ?? Stopwatch();

  /// Called with the index of each word as it is reached, and only on change.
  final void Function(int index) onWord;

  /// The soonest the clock is looked at again: about fifteen times a second.
  /// Words last a quarter of a second or more, so any faster would only
  /// repaint the same word.
  static const tick = Duration(milliseconds: 66);

  final Stopwatch _clock;
  List<TimedWord> _words = const [];
  int _at = -1;
  Duration _base = Duration.zero;
  Timer? _timer;

  /// The words of the clip about to play.
  void load(List<TimedWord> words) {
    forget();
    _words = words;
  }

  /// The player has started, [base] into the clip.
  void start(Duration base) {
    if (_words.isEmpty) return;
    _base = base;
    _clock
      ..reset()
      ..start();
    _tick();
  }

  /// Stay on the current word: paused, or the clip has ended.
  void hold() {
    _timer?.cancel();
    _timer = null;
    _clock.stop();
  }

  void forget() {
    hold();
    _words = const [];
    _at = -1;
  }

  /// Light the word the voice has reached, then sleep until the next one is
  /// due rather than polling: a long word costs one timer, not a dozen.
  void _tick() {
    _timer?.cancel();
    _timer = null;
    if (_words.isEmpty || !_clock.isRunning) return;
    final now = _base + _clock.elapsed;
    final i = WordTiming.indexAt(_words, now);
    if (i != _at) {
      _at = i;
      onWord(i);
    }
    if (i + 1 >= _words.length) return;
    final due = _words[i + 1].from - now;
    _timer = Timer(due < tick ? tick : due, _tick);
  }
}

/// The word being heard: which segment, and where in that segment's text as
/// the caller handed it over (before pronunciations were applied).
class SpokenWord {
  const SpokenWord(this.segment, this.start, this.end);

  final int segment;

  /// Character range in the segment, end exclusive.
  final int start;
  final int end;

  @override
  bool operator ==(Object other) =>
      other is SpokenWord &&
      other.segment == segment &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(segment, start, end);

  @override
  String toString() => 'SpokenWord($segment: $start-$end)';
}

/// One word of a sentence: where it is in the text and when it is heard.
class TimedWord {
  const TimedWord(this.start, this.end, this.from, this.to);

  /// Character range in the sentence, end exclusive.
  final int start;
  final int end;

  /// When the word starts and stops sounding, from the start of the clip.
  final Duration from;
  final Duration to;

  @override
  String toString() => 'TimedWord($start-$end, ${from.inMilliseconds}'
      '-${to.inMilliseconds} ms)';
}

/// Guesses when each word of a sentence is spoken, from the clip's length alone.
///
/// The neural voices hand back samples and nothing else — sherpa-onnx 1.13.8's
/// `GeneratedAudio` is a sample buffer and a rate, Piper's CLI writes a bare
/// WAV — so there is no alignment to read. What is known is the whole clip's
/// duration, and speech time is spread over a sentence unevenly but
/// predictably: long words take longer, and the voice stops for breath at
/// commas and full stops. Sharing the clip out in those proportions lands the
/// highlight on the right word most of the time, which for following along by
/// eye is what matters; measured against Kokoro in
/// `test/services/speech/word_timing_measure_test.dart`.
class WordTiming {
  const WordTiming._();

  /// A word: letters and digits, holding together across inner apostrophes,
  /// hyphens and points ("don't", "well-known", "3.14"). Punctuation around it
  /// is left out, so the highlight covers the word and not its comma.
  static final _word =
      RegExp(r"[\p{L}\p{N}]+(?:['’.\-][\p{L}\p{N}]+)*", unicode: true);

  static final _vowels = RegExp('[aeiouy]+');
  static final _sentenceEnd = RegExp(r'[.!?…]');
  static final _clauseBreak = RegExp(r'[,;:—–]|\s-\s');

  // Weights, in syllables. Calibrated against Kokoro (see the measuring test):
  // Kokoro breathes about 150 ms at a full stop, under a syllable, and less
  // or not at all at a comma.
  static const _clausePause = 0.5;
  static const _sentencePause = 0.8;

  /// Every word costs a little beyond its syllables — the onset, the glide
  /// into the next — which is why "Monday was cold" takes longer than its four
  /// syllables suggest.
  static const _perWord = 0.3;

  /// Silence the voices put before the first word and after the last, as a
  /// share of the clip. Measured on Kokoro: about 1% and 1.6%.
  static const _leadShare = 0.01;
  static const _tailShare = 0.016;

  /// Every word's character range in [text].
  static List<(int, int)> words(String text) => [
        for (final m in _word.allMatches(text)) (m.start, m.end),
      ];

  /// About how many syllables [word] takes to say.
  ///
  /// Vowel groups, less a silent final "e", is right for most English words
  /// and within one for nearly all the rest. Digits are said as words, about a
  /// syllable each ("1984" is five), and a short all-capitals word is usually
  /// spelt out ("BBC" is three).
  static double syllables(String word) {
    final digits = word.replaceAll(RegExp(r'\D'), '').length;
    if (digits > 0) return digits * 1.4;
    final letters = word.replaceAll(RegExp(r"['’.\-]"), '');
    if (letters.length >= 2 &&
        letters.length <= 4 &&
        letters == letters.toUpperCase() &&
        letters != letters.toLowerCase()) {
      return letters.length.toDouble();
    }
    final lower = letters.toLowerCase();
    var count = _vowels.allMatches(lower).length;
    if (count > 1 && lower.endsWith('e') && !lower.endsWith('le')) count--;
    // Letters carry a little weight of their own: "strengths" is one syllable
    // but takes longer than "a".
    return (count < 1 ? 1 : count) + lower.length * 0.08;
  }

  /// Each word of [text] with an estimated time, spread over [duration].
  static List<TimedWord> estimate(String text, Duration duration) {
    final spans = words(text);
    if (spans.isEmpty || duration <= Duration.zero) return const [];

    // Each word's own weight, and the pause that follows it.
    final speech = <double>[];
    final pause = <double>[];
    for (var i = 0; i < spans.length; i++) {
      final (start, end) = spans[i];
      speech.add(_perWord + syllables(text.substring(start, end)));
      final after = text.substring(
          end, i + 1 < spans.length ? spans[i + 1].$1 : text.length);
      // The last word's trailing pause is the clip's tail, accounted below.
      pause.add(i + 1 == spans.length
          ? 0
          : _sentenceEnd.hasMatch(after)
              ? _sentencePause
              : _clauseBreak.hasMatch(after)
                  ? _clausePause
                  : 0);
    }
    final total = speech.fold<double>(0, (a, b) => a + b) +
        pause.fold<double>(0, (a, b) => a + b);

    final micros = duration.inMicroseconds;
    final lead = micros * _leadShare;
    final perUnit = micros * (1 - _leadShare - _tailShare) / total;

    final out = <TimedWord>[];
    var clock = lead;
    for (var i = 0; i < spans.length; i++) {
      final from = clock;
      final to = from + speech[i] * perUnit;
      clock = to + pause[i] * perUnit;
      out.add(TimedWord(
        spans[i].$1,
        spans[i].$2,
        Duration(microseconds: from.round()),
        Duration(microseconds: to.round()),
      ));
    }
    return out;
  }

  /// The word in [shown] that matches word [index] of [spoken], its spoken form.
  ///
  /// Pronunciations rewrite what is said ("Dr" becomes "Doctor", a name gains
  /// a syllable), but the page still shows the original, and that is what has
  /// to light up. Most fixes swap one word for one word, so counting along
  /// finds it exactly; where a fix changes the count, the position is scaled,
  /// which is off by at most the words that fix added or removed.
  static (int, int)? matchWord(String spoken, String shown, int index) {
    final shownWords = words(shown);
    if (shownWords.isEmpty) return null;
    if (identical(spoken, shown) || spoken == shown) {
      return shownWords[index.clamp(0, shownWords.length - 1)];
    }
    final spokenCount = words(spoken).length;
    if (spokenCount == 0) return null;
    final at = spokenCount == shownWords.length
        ? index
        : (index * shownWords.length / spokenCount).floor();
    return shownWords[at.clamp(0, shownWords.length - 1)];
  }

  /// Index of the word in [text] at character [offset]: the last to start at
  /// or before it. The macOS voice reports progress as offsets.
  static int indexOfOffset(String text, int offset) {
    var found = 0;
    final all = words(text);
    for (var i = 0; i < all.length; i++) {
      if (all[i].$1 > offset) break;
      found = i;
    }
    return found;
  }

  /// Index of the word being heard at [at]: the last one to have started.
  ///
  /// Through a pause the word before it stays lit rather than the highlight
  /// blinking off; before the first word, the first is shown — the voice is
  /// about to say it.
  static int indexAt(List<TimedWord> words, Duration at) {
    var lo = 0;
    var hi = words.length - 1;
    var found = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (words[mid].from <= at) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return found;
  }
}
