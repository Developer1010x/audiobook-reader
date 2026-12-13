import 'dart:io';

import 'package:audiobook_reader/models/book_language.dart';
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

  /// The language [voice] reads, or null when its name does not say. Piper
  /// voices are named after their locale (`es_ES-davefx-medium`).
  static BookLanguage? languageOf(String? voice) {
    if (voice == null) return null;
    final kokoro = KokoroTts.voiceById(voice);
    if (kokoro != null) return kokoro.language;
    return BookLanguage.fromCode(voice);
  }

  /// The narrator for a book in [language], from the voices [available].
  ///
  /// A narrator chosen for this very book ([bookVoice]) always wins: that is
  /// the user overriding the guess. Otherwise the voice they use everywhere
  /// ([lastVoice]) is kept when it speaks the book's language, then the one
  /// they last picked for that language ([languageVoice]), then the best one
  /// there is for it. When nothing speaks the language, or it is unknown,
  /// [lastVoice] stays: a wrong accent still beats silence.
  ///
  /// Returns a voice name to store in the player, which may be null exactly
  /// when [lastVoice] is — the same "use the default" it always meant.
  static String? pick({
    required BookLanguage? language,
    required List<String> available,
    String? bookVoice,
    String? lastVoice,
    String? languageVoice,
  }) {
    if (bookVoice != null && available.contains(bookVoice)) return bookVoice;
    if (language == null || available.isEmpty) return lastVoice;
    final current =
        lastVoice != null && available.contains(lastVoice) ? lastVoice : available.first;
    if (languageOf(current) == language) return lastVoice;
    if (languageVoice != null &&
        available.contains(languageVoice) &&
        languageOf(languageVoice) == language) {
      return languageVoice;
    }
    for (final v in available) {
      if (languageOf(v) == language) return v;
    }
    return lastVoice;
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
