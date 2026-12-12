import 'dart:io';

import 'package:audiobook_reader/services/speech/kokoro_tts.dart';
import 'package:audiobook_reader/services/speech/piper_tts.dart';

/// Whichever neural voices this machine has, behind one door.
///
/// Kokoro where its model is installed, Piper where that is. Both render one
/// sentence to a WAV, so playback, highlighting, pause and export do not care
/// which is speaking.
class NeuralSpeech {
  const NeuralSpeech._();

  /// Both engines need something to play the WAV with.
  static bool get isAvailable =>
      PiperTts.player != null && (KokoroTts.isInstalled || PiperTts.isAvailable);

  /// Best first; the first is the default.
  static List<String> get voices => [
        if (PiperTts.player != null && KokoroTts.isInstalled)
          for (final v in KokoroTts.voices) v.id,
        if (PiperTts.isAvailable) ...PiperTts.voices,
      ];

  static String get engineName =>
      KokoroTts.isInstalled ? 'Kokoro (natural)' : 'Piper (neural)';

  /// [wanted] if it can still be spoken, otherwise the best there is. A saved
  /// choice outlives its voice: the model can be removed, or be a Piper voice
  /// from another machine.
  static String resolve(String? wanted) {
    final all = voices;
    return wanted != null && all.contains(wanted) ? wanted : all.first;
  }

  static Future<File> synthesise(
    String text, {
    required String voice,
    required double rate,
    required String outPath,
  }) =>
      KokoroTts.voiceById(voice) != null
          ? KokoroTts.synthesise(text,
              voice: voice, rate: rate, outPath: outPath)
          : PiperTts.synthesise(text,
              voice: voice, rate: rate, outPath: outPath);
}
