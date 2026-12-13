import 'dart:io';

import 'package:audiobook_reader/services/speech/kokoro_tts.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:audiobook_reader/services/speech/word_timing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_tts');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> calls;
  late Object? pauseResult;

  setUp(() {
    calls = [];
    pauseResult = 1;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'pause') return pauseResult;
      return 1;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  // Linux speaks through a subprocess, which has no pause.
  group('system voice', () {
    test('pauses in place and carries on', () async {
      final tts = TtsService(preferNeural: false);
      await tts.speakSegments(['One.', 'Two.']);
      expect(tts.isSpeaking, isTrue);

      expect(await tts.pause(), isTrue);
      expect((tts.isSpeaking, tts.isPaused), (false, true));

      calls.clear();
      await tts.resume();
      expect((tts.isSpeaking, tts.isPaused), (true, false));
      expect(calls, ['speak'], reason: 'how the plugin is told to continue');
      await tts.stop();
      tts.dispose();
    });

    test('when it cannot pause it stops, and says so', () async {
      pauseResult = 0;
      final tts = TtsService(preferNeural: false);
      await tts.speak('Hello.');
      expect(await tts.pause(), isFalse);
      expect((tts.isSpeaking, tts.isPaused), (false, false));
      tts.dispose();
    });

    test('follows the voice from sentence to sentence', () async {
      final tts = TtsService(preferNeural: false);
      final seen = <int?>[];
      await tts.speakSegments(['One.', 'Two.']);
      tts.onSegment = seen.add;
      Future<void> progress(int start) => messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('speak.onProgress', {
            'text': 'One. Two.',
            'start': '$start',
            'end': '${start + 3}',
            'word': 'w',
          })),
          (_) {});
      await progress(0);
      await progress(5);
      expect(seen, [1]);
      await tts.stop();
      tts.dispose();
    });

    test('follows the voice word by word, onto the words the page shows',
        () async {
      // The voice says "Doctor"; the page says "Dr", and that is what lights.
      final tts = TtsService(preferNeural: false)
        ..pronunciations = {'Dr': 'Doctor'};
      final words = <SpokenWord>[];
      tts.onWord = words.add;
      const shown = ['Ask Dr Who.', 'Then go.'];
      await tts.speakSegments(shown);
      Future<void> progress(int start) => messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('speak.onProgress', {
            'text': 'Ask Doctor Who. Then go.',
            'start': '$start',
            'end': '${start + 2}',
            'word': 'w',
          })),
          (_) {});
      await progress(4); // "Doctor"
      await progress(4); // repeated: no second call
      await progress(11); // "Who"
      await progress(21); // "go", in the second segment
      expect([
        for (final w in words) shown[w.segment].substring(w.start, w.end)
      ], ['Dr', 'Who', 'go']);
      expect(words.last.segment, 1);
      await tts.stop();
      tts.dispose();
    });

    test('no words when word highlighting is off', () async {
      final tts = TtsService(preferNeural: false)..followWords = false;
      final words = <SpokenWord>[];
      tts.onWord = words.add;
      await tts.speakSegments(['One two.']);
      await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(const MethodCall('speak.onProgress',
              {'text': 'One two.', 'start': '4', 'end': '7', 'word': 'two'})),
          (_) {});
      expect(words, isEmpty);
      await tts.stop();
      tts.dispose();
    });

    test('a second speaker does not take over the first one\'s callbacks',
        () async {
      var finished = 0;
      final reader = TtsService(preferNeural: false)
        ..onPageFinished = () => finished++;
      await reader.speak('The page.');
      final panel = TtsService(preferNeural: false); // never speaks
      await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(const MethodCall('speak.onComplete')),
          (_) {});
      expect(finished, 1);
      calls.clear();
      panel.dispose();
      expect(calls, isNot(contains('stop')));
      reader.dispose();
    });
  }, skip: Platform.isLinux ? 'speech-dispatcher cannot pause' : false);

  test('pausing when nothing is playing does nothing', () async {
    final tts = TtsService(preferNeural: false);
    expect(await tts.pause(), isFalse);
    expect(calls, isNot(contains('pause')),
        reason: 'an idle pause leaves the macOS voice stuck paused');
    tts.dispose();
  });

  test('the best downloaded system voice wins, in the right language', () {
    Map<String, String> v(String name, String locale, String quality) =>
        {'name': name, 'locale': locale, 'quality': quality};
    final voices = [
      v('Sam', 'en-US', 'default'),
      v('Ava', 'en-US', 'enhanced'),
      v('Zoe', 'en-US', 'premium'),
      v('Thomas', 'fr-FR', 'premium'),
    ];
    expect(TtsService.bestSystemVoice(voices, 'en_GB')?['name'], 'Zoe');
    expect(TtsService.bestSystemVoice(voices.take(1).toList(), 'en'), isNull);
  });

  test('a voice whose reader has closed says nothing', () async {
    // The reader awaits stop() before speaking; closed in that gap, it used to
    // start a voice nobody could stop.
    final tts = TtsService(preferNeural: false)..dispose();
    await tts.speakSegments(['Too late.']);
    await tts.speak('Too late.');
    expect(calls, isNot(contains('speak')));
  });

  test('an incomplete voice download does not count as installed', () {
    final dir = Directory.systemTemp.createTempSync('audier_voice');
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(KokoroTts.isComplete(dir), isFalse);
    expect(KokoroTts.isComplete(null), isFalse);
  });

  test('the speech runtime still says words it does not know', () {
    // 2.x silently skips them, so every unusual name in a novel would vanish.
    // Windows checks files out with \r\n line endings.
    final lock =
        File('pubspec.lock').readAsStringSync().replaceAll('\r\n', '\n');
    final version = RegExp(r'\n  sherpa_onnx:\n(?:    .*\n)*?    version: "(\d+)\.')
        .firstMatch(lock)?[1];
    expect(version, '1');
  });
}
