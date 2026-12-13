import 'package:audiobook_reader/services/speech/word_timing.dart';
import 'package:flutter_test/flutter_test.dart';

/// A stopwatch the test moves by hand, so the follower's clock and the fake
/// timers advance together.
class _HandClock implements Stopwatch {
  Duration now = Duration.zero;
  bool running = false;

  @override
  Duration get elapsed => now;
  @override
  bool get isRunning => running;
  @override
  void start() => running = true;
  @override
  void stop() => running = false;
  @override
  void reset() => now = Duration.zero;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const ms = Duration(milliseconds: 1);

  group('words', () {
    test('are letters and digits, without the punctuation around them', () {
      const text = '"Don\'t," she said — well-known 3.14 facts.';
      expect([for (final (s, e) in WordTiming.words(text)) text.substring(s, e)],
          ["Don't", 'she', 'said', 'well-known', '3.14', 'facts']);
    });

    test('include accented letters', () {
      expect(WordTiming.words('Café naïve').length, 2);
    });
  });

  group('syllables', () {
    test('grow with the word', () {
      expect(WordTiming.syllables('a'), lessThan(WordTiming.syllables('cat')));
      expect(WordTiming.syllables('cat'),
          lessThan(WordTiming.syllables('extraordinary')));
    });

    test('a year is said as words, and an acronym spelt out', () {
      expect(WordTiming.syllables('1984'), greaterThan(4));
      expect(WordTiming.syllables('BBC'), 3);
    });
  });

  group('estimate', () {
    const text = 'The cat sat, and then the extraordinary thing happened.';
    final words = WordTiming.estimate(text, const Duration(seconds: 4));

    test('covers every word, in order, inside the clip', () {
      expect(words.length, WordTiming.words(text).length);
      for (var i = 0; i < words.length; i++) {
        expect(words[i].from, lessThan(words[i].to));
        if (i > 0) expect(words[i].from, greaterThanOrEqualTo(words[i - 1].to));
      }
      expect(words.first.from, greaterThan(Duration.zero),
          reason: 'the voice draws breath first');
      expect(words.last.to, lessThan(const Duration(seconds: 4)));
    });

    test('long words take longer', () {
      final cat = words[1].to - words[1].from;
      final extraordinary = words[6].to - words[6].from;
      expect(extraordinary, greaterThan(cat * 2));
    });

    test('pauses at a comma and not between plain words', () {
      expect(words[3].from - words[2].to, greaterThan(Duration.zero));
      expect(words[1].from - words[0].to, Duration.zero);
    });

    test('scales with the clip', () {
      final slow = WordTiming.estimate(text, const Duration(seconds: 8));
      expect(slow[5].from.inMilliseconds,
          closeTo(words[5].from.inMilliseconds * 2, 2));
    });

    test('nothing to time', () {
      expect(WordTiming.estimate('', const Duration(seconds: 1)), isEmpty);
      expect(WordTiming.estimate('...', const Duration(seconds: 1)), isEmpty);
      expect(WordTiming.estimate('Hello', Duration.zero), isEmpty);
    });
  });

  group('indexAt', () {
    final words = WordTiming.estimate(
        'One, two three.', const Duration(seconds: 3));

    test('is the last word to have started', () {
      expect(WordTiming.indexAt(words, Duration.zero), 0);
      expect(WordTiming.indexAt(words, words[1].from), 1);
      expect(WordTiming.indexAt(words, words[1].from - ms), 0,
          reason: 'through the comma, "One" stays lit');
      expect(WordTiming.indexAt(words, const Duration(seconds: 10)), 2);
    });
  });

  group('matching spoken words to the page', () {
    test('word for word when a pronunciation swaps one for one', () {
      const shown = 'Ask Dr Who now.';
      const spoken = 'Ask Doctor Who now.';
      final (s, e) = WordTiming.matchWord(spoken, shown, 1)!;
      expect(shown.substring(s, e), 'Dr');
      final (s2, e2) = WordTiming.matchWord(spoken, shown, 2)!;
      expect(shown.substring(s2, e2), 'Who');
    });

    test('scaled when a pronunciation changes the count', () {
      const shown = 'The NASA rover landed safely.';
      const spoken = 'The N A S A rover landed safely.';
      final (s, e) = WordTiming.matchWord(spoken, shown, 8)!;
      expect(shown.substring(s, e), 'safely');
    });

    test('a character offset finds its word', () {
      const text = 'One two, three.';
      expect(WordTiming.indexOfOffset(text, 0), 0);
      expect(WordTiming.indexOfOffset(text, 4), 1);
      expect(WordTiming.indexOfOffset(text, 9), 2);
    });
  });

  group('WordFollower', () {
    // Four words, a second apart.
    final words = [
      for (var i = 0; i < 4; i++)
        TimedWord(i * 4, i * 4 + 3, Duration(seconds: i),
            Duration(seconds: i, milliseconds: 900)),
    ];

    testWidgets('moves on as the clock runs, and only on change',
        (tester) async {
      final clock = _HandClock();
      final seen = <int>[];
      final follower = WordFollower(seen.add, clock: clock)..load(words);
      Future<void> advance(Duration d) async {
        clock.now += d;
        await tester.pump(d);
      }

      follower.start(Duration.zero);
      await advance(const Duration(milliseconds: 500));
      await advance(const Duration(milliseconds: 600));
      await advance(const Duration(seconds: 1));
      expect(seen, [0, 1, 2]);
      follower.forget();
    });

    testWidgets('holds through a pause and picks up from the resume point',
        (tester) async {
      final clock = _HandClock();
      final seen = <int>[];
      final follower = WordFollower(seen.add, clock: clock)..load(words);
      Future<void> advance(Duration d) async {
        if (clock.isRunning) clock.now += d;
        await tester.pump(d);
      }

      follower.start(Duration.zero);
      await advance(const Duration(milliseconds: 1500));
      follower.hold(); // paused, in the second word
      await advance(const Duration(seconds: 5));
      expect(seen, [0, 1], reason: 'nothing moves while paused');

      // The player resumes 250 ms back, as TtsService does.
      follower.start(const Duration(milliseconds: 1250));
      await advance(const Duration(milliseconds: 500));
      expect(seen, [0, 1]);
      await advance(const Duration(milliseconds: 400));
      expect(seen, [0, 1, 2], reason: '1250 + 900 ms is into the third word');
      follower.forget();
    });

    testWidgets('never wakes faster than about fifteen times a second',
        (tester) async {
      // Words 10 ms apart: far shorter than any real word.
      final fast = [
        for (var i = 0; i < 50; i++)
          TimedWord(i, i + 1, ms * (i * 10), ms * (i * 10 + 9)),
      ];
      final clock = _HandClock();
      var calls = 0;
      final follower = WordFollower((_) => calls++, clock: clock)..load(fast);
      follower.start(Duration.zero);
      for (var t = 0; t < 500; t += 10) {
        clock.now += ms * 10;
        await tester.pump(ms * 10);
      }
      // 500 ms at one look per 66 ms, plus the first.
      expect(calls, lessThanOrEqualTo(9));
      follower.forget();
    });
  });
}
