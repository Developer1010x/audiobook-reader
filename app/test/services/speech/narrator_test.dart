import 'dart:io';

import 'package:audiobook_reader/models/book_language.dart';
import 'package:audiobook_reader/services/speech/kokoro_tts.dart';
import 'package:audiobook_reader/services/speech/neural_speech.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('the narrator table', () {
    test('English narrators are unchanged, and still first', () {
      expect(
          [for (final v in KokoroTts.voices.take(10)) (v.id, v.speaker)],
          const [
            ('kokoro:af_heart', 3),
            ('kokoro:af_bella', 2),
            ('kokoro:af_nicole', 6),
            ('kokoro:am_michael', 16),
            ('kokoro:am_fenrir', 14),
            ('kokoro:am_puck', 18),
            ('kokoro:bf_emma', 21),
            ('kokoro:bf_isabella', 22),
            ('kokoro:bm_george', 26),
            ('kokoro:bm_fable', 25),
          ]);
    });

    test('every language with a narrator is a language a book can be in', () {
      expect({for (final v in KokoroTts.voices) v.language},
          BookLanguage.values.toSet());
    });

    test('ids and speakers are unique, and prefixes match the language', () {
      final ids = {for (final v in KokoroTts.voices) v.id};
      final speakers = {for (final v in KokoroTts.voices) v.speaker};
      expect(ids.length, KokoroTts.voices.length);
      expect(speakers.length, KokoroTts.voices.length);
      // Kokoro's own naming: the first letter of the voice is its language.
      const prefix = {
        BookLanguage.english: ['a', 'b'],
        BookLanguage.spanish: ['e'],
        BookLanguage.french: ['f'],
        BookLanguage.italian: ['i'],
        BookLanguage.portuguese: ['p'],
        BookLanguage.hindi: ['h'],
        BookLanguage.japanese: ['j'],
        BookLanguage.chinese: ['z'],
      };
      for (final v in KokoroTts.voices) {
        expect(prefix[v.language], contains(v.id[7]), reason: v.id);
        expect(v.speaker, inInclusiveRange(0, 53));
      }
    });

    test('English loads what it always did, with a British voice that exists',
        () {
      expect(KokoroTts.voiceById('kokoro:af_heart')!.dialect.lang, 'en-us');
      expect(KokoroTts.voiceById('kokoro:af_heart')!.dialect.lexicons,
          ['lexicon-us-en.txt']);
      // Not `en-gb`: espeak-ng has no such voice and the engine went silent.
      expect(KokoroTts.voiceById('kokoro:bm_george')!.dialect.lang, 'en');
      expect(KokoroTts.voiceById('kokoro:bm_george')!.dialect.lexicons,
          ['lexicon-gb-en.txt']);
      expect(KokoroDialect.american.ruleFsts, isEmpty);
      expect(KokoroDialect.british.ruleFsts, isEmpty);
    });
  });

  group('languageOf', () {
    test('Kokoro narrators know their language; Piper names carry a locale',
        () {
      expect(NeuralSpeech.languageOf('kokoro:ff_siwis'), BookLanguage.french);
      expect(NeuralSpeech.languageOf('kokoro:bm_fable'), BookLanguage.english);
      expect(NeuralSpeech.languageOf('es_ES-davefx-medium'),
          BookLanguage.spanish);
      expect(NeuralSpeech.languageOf('de_DE-thorsten-high'), isNull);
      expect(NeuralSpeech.languageOf(null), isNull);
    });
  });

  group('pick', () {
    final all = [for (final v in KokoroTts.voices) v.id];

    test('an unknown language changes nothing', () {
      expect(
          NeuralSpeech.pick(
              language: null, available: all, lastVoice: 'kokoro:bm_fable'),
          'kokoro:bm_fable');
      expect(NeuralSpeech.pick(language: null, available: all), isNull);
    });

    test('an English book keeps the usual English voice, null included', () {
      expect(
          NeuralSpeech.pick(
              language: BookLanguage.english,
              available: all,
              lastVoice: 'kokoro:bm_fable'),
          'kokoro:bm_fable');
      // Null means "the default", which is English: still null.
      expect(
          NeuralSpeech.pick(language: BookLanguage.english, available: all),
          isNull);
    });

    test('a book in another language gets its best narrator', () {
      expect(
          NeuralSpeech.pick(
              language: BookLanguage.spanish,
              available: all,
              lastVoice: 'kokoro:af_heart'),
          'kokoro:ef_dora');
      expect(
          NeuralSpeech.pick(language: BookLanguage.chinese, available: all),
          'kokoro:zf_xiaoxiao');
    });

    test('the narrator last chosen for that language is preferred', () {
      expect(
          NeuralSpeech.pick(
              language: BookLanguage.spanish,
              available: all,
              lastVoice: 'kokoro:af_heart',
              languageVoice: 'kokoro:em_alex'),
          'kokoro:em_alex');
      // ...unless it no longer speaks it, or is gone.
      expect(
          NeuralSpeech.pick(
              language: BookLanguage.spanish,
              available: all,
              languageVoice: 'kokoro:af_bella'),
          'kokoro:ef_dora');
    });

    test("the book's own choice always wins", () {
      expect(
          NeuralSpeech.pick(
              language: BookLanguage.spanish,
              available: all,
              bookVoice: 'kokoro:af_heart'),
          'kokoro:af_heart');
    });

    test('with no narrator for the language, the usual voice stays', () {
      expect(
          NeuralSpeech.pick(
              language: BookLanguage.hindi,
              available: const ['en_US-ryan-high', 'es_ES-davefx-medium'],
              lastVoice: 'en_US-ryan-high'),
          'en_US-ryan-high');
      expect(
          NeuralSpeech.pick(
              language: BookLanguage.spanish,
              available: const ['en_US-ryan-high', 'es_ES-davefx-medium'],
              lastVoice: 'en_US-ryan-high'),
          'es_ES-davefx-medium');
    });
  });

  // Every narrator really speaks: a wrong speaker number or language setting
  // shows up as silence. Needs the downloaded model and the native library,
  // so it only runs where both are (AUDIER_SHERPA_LIB set by the developer).
  final lib = Platform.environment['AUDIER_SHERPA_LIB'];
  test('every narrator produces sound in its own language', () async {
    final out = Directory.systemTemp.createTempSync('audier_narrators');
    addTearDown(() => out.deleteSync(recursive: true));
    final silent = <String>[];
    for (final v in KokoroTts.voices) {
      try {
        final wav = await KokoroTts.synthesise(
          _phrase[v.language]!,
          voice: v.id,
          rate: 0.5,
          outPath: p.join(out.path, '${v.speaker}.wav'),
        );
        // A 44-byte header and nothing else is silence.
        if (wav.lengthSync() < 16000) silent.add(v.id);
      } catch (e) {
        silent.add('${v.id}: $e');
      }
    }
    expect(silent, isEmpty);
  },
      skip: lib == null || !KokoroTts.isInstalled
          ? 'needs the Kokoro model and AUDIER_SHERPA_LIB'
          : false,
      timeout: const Timeout(Duration(minutes: 5)));
}

const _phrase = {
  BookLanguage.english: 'Hello, how are you today?',
  BookLanguage.spanish: 'Hola, ¿cómo estás hoy?',
  BookLanguage.french: 'Bonjour, comment allez-vous?',
  BookLanguage.italian: 'Ciao, come stai oggi?',
  BookLanguage.portuguese: 'Olá, tudo bem com você?',
  BookLanguage.hindi: 'नमस्ते, आप कैसे हैं?',
  BookLanguage.japanese: 'こんにちは、げんきですか。',
  BookLanguage.chinese: '你好，今天是2024年。',
};
