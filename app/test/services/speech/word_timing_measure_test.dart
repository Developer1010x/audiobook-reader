import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audiobook_reader/services/speech/audiobook_exporter.dart';
import 'package:audiobook_reader/services/speech/kokoro_tts.dart';
import 'package:audiobook_reader/services/speech/word_timing.dart';
import 'package:flutter_test/flutter_test.dart';

/// How far the word-timing guess is from real Kokoro speech.
///
/// Not part of the normal run: it needs the Kokoro model installed and the
/// native library pointed at (`AUDIER_SHERPA_LIB`), and takes a while. It
/// prints its numbers rather than asserting tight bounds, because they are a
/// measurement to read, not a contract; the one assertion is a loose floor
/// that would catch the estimator going badly wrong.
///
/// The ground truth is silence, which is only trustworthy where it is long.
/// Short silences inside a sentence are as often a "p" or "t" closing as a
/// gap between words, and Kokoro skips some commas altogether — so the test
/// renders passages of several sentences and uses the full-stop pauses, which
/// are long and always there. Each sits after a run of words the estimate had
/// to share time across, so the error there is the drift a reader would see
/// mid-passage. It says nothing direct about each word within a run.
void main() {
  final enabled = Platform.environment['AUDIER_SHERPA_LIB'] != null &&
      KokoroTts.isInstalled;

  test('word timing against Kokoro', () async {
    final out = Directory.systemTemp.createTempSync('audier_words');
    addTearDown(() => out.deleteSync(recursive: true));

    const passages = [
      'The rain stopped. Birds began to sing in the hedges. A dog barked '
          'somewhere far away. Then it was quiet again.',
      'Monday was cold. Tuesday, extraordinarily, was warmer. By Wednesday '
          'the international forecasters had given up entirely.',
      'In 1984 the committee met twice. Its findings surprised almost '
          'everyone. Nobody resigned.',
      'She packed a torch, a blanket, and two sandwiches. The map was old. '
          'It would have to do.',
      'It was the best of times, it was the worst of times. It was the age '
          'of wisdom. It was the age of foolishness.',
      'Nobody expected the experiment to work. Nevertheless, the results '
          'were unambiguous. The paper was published in March.',
      'When the train finally arrived, three hours late, the platform was '
          'empty. Everyone had gone home. Only the stationmaster remained.',
      'Photosynthesis converts light into chemical energy. Chlorophyll '
          'absorbs mostly red and blue. Green is reflected.',
    ];

    final errors = <double>[];
    final wordLengths = <double>[];
    var rightWord = 0;
    var skipped = 0;
    final leads = <double>[];
    final tails = <double>[];

    var n = 0;
    for (final text in passages) {
      final f = await KokoroTts.synthesise(text,
          voice: KokoroTts.voices.first.id,
          rate: 0.5,
          outPath: '${out.path}/s${n++}.wav');
      final bytes = await f.readAsBytes();
      final speech = _Speech.read(bytes);
      final duration = AudiobookExporter.wavDuration(bytes)!;
      final ms = duration.inMicroseconds / 1000;
      leads.add(speech.lead / ms);
      tails.add((ms - speech.tail) / ms);

      final words = WordTiming.estimate(text, duration);
      final spans = WordTiming.words(text);
      wordLengths.add((speech.tail - speech.lead) / words.length);
      final stops = [
        for (var i = 0; i + 1 < spans.length; i++)
          if (RegExp(r'[.!?]')
              .hasMatch(text.substring(spans[i].$2, spans[i + 1].$1)))
            i,
      ];
      // Silences of 120 ms or more are breaths. When there is exactly one per
      // full stop they can be paired up in order; otherwise a comma took a
      // breath too, and which is which cannot be told, so the passage is
      // left out rather than guessed at.
      final pauses = [
        for (final g in speech.gaps)
          if (g.$2 - g.$1 >= 120) g,
      ];
      if (pauses.length != stops.length) {
        skipped++;
        continue;
      }
      for (var k = 0; k < stops.length; k++) {
        final i = stops[k];
        final truth = (pauses[k].$1 + pauses[k].$2) / 2;
        final guess = (words[i].to.inMicroseconds +
                words[i + 1].from.inMicroseconds) /
            2000;
        errors.add(guess - truth);
        // 100 ms into the next sentence, is its first word the one lit?
        final lit = WordTiming.indexAt(words,
            Duration(microseconds: ((pauses[k].$2 + 100) * 1000).round()));
        if (lit == i + 1) rightWord++;
      }
    }

    double avg(List<double> xs) => xs.reduce((a, b) => a + b) / xs.length;
    final size = [for (final e in errors) e.abs()]..sort();
    // ignore: avoid_print
    print('lead share ${avg(leads).toStringAsFixed(3)}, '
        'tail share ${avg(tails).toStringAsFixed(3)}, '
        'mean word ${avg(wordLengths).round()} ms\n'
        'sentence boundaries: ${errors.length} '
        '(${passages.length} passages, $skipped skipped)\n'
        'error: mean ${avg(size).round()} ms, '
        'median ${size[size.length ~/ 2].round()} ms, '
        'max ${size.last.round()} ms; '
        'bias ${avg(errors).round()} ms (positive = guessed late)\n'
        'right word lit 100 ms into the next sentence: '
        '$rightWord / ${errors.length}');

    expect(errors, isNotEmpty);
    expect(avg(size), lessThan(400));
  },
      skip: enabled ? false : 'needs Kokoro and AUDIER_SHERPA_LIB',
      timeout: const Timeout(Duration(minutes: 5)));
}


/// Where a clip is quiet, in milliseconds.
class _Speech {
  _Speech(this.lead, this.tail, this.gaps);

  /// First and last moment of speech.
  final double lead;
  final double tail;

  /// Silences of 40 ms or more between them, as (start, end).
  final List<(double, double)> gaps;

  static _Speech read(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    String tag(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));
    var rate = 0;
    var at = 12;
    var samples = Int16List(0);
    while (at + 8 <= bytes.length) {
      final size = view.getUint32(at + 4, Endian.little);
      if (tag(at) == 'fmt ') {
        expect(view.getUint16(at + 8, Endian.little), 1, reason: 'PCM');
        expect(view.getUint16(at + 10, Endian.little), 1, reason: 'mono');
        rate = view.getUint32(at + 12, Endian.little);
        expect(view.getUint16(at + 22, Endian.little), 16, reason: '16-bit');
      } else if (tag(at) == 'data') {
        final end = min(at + 8 + size, bytes.length);
        samples = Int16List.fromList([
          for (var i = at + 8; i + 1 < end; i += 2)
            view.getInt16(i, Endian.little),
        ]);
        break;
      }
      at += 8 + size + (size.isOdd ? 1 : 0);
    }

    // 10 ms frames; quiet is 30 dB under the loudest frame.
    final frame = rate ~/ 100;
    final rms = <double>[];
    for (var i = 0; i + frame <= samples.length; i += frame) {
      var sum = 0.0;
      for (var j = i; j < i + frame; j++) {
        sum += samples[j] * samples[j];
      }
      rms.add(sqrt(sum / frame));
    }
    final loudest = rms.reduce(max);
    final quiet = [for (final r in rms) r < loudest * 0.0316];
    final first = quiet.indexWhere((q) => !q);
    final last = quiet.lastIndexWhere((q) => !q);
    final gaps = <(double, double)>[];
    var runStart = -1;
    for (var i = first; i <= last; i++) {
      if (quiet[i]) {
        if (runStart < 0) runStart = i;
      } else if (runStart >= 0) {
        if (i - runStart >= 4) gaps.add((runStart * 10.0, i * 10.0));
        runStart = -1;
      }
    }
    return _Speech(first * 10.0, (last + 1) * 10.0, gaps);
  }
}
