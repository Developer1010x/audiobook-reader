import 'package:audiobook_reader/models/book_language.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SettingsService settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await SettingsService.load();
  });

  test('a book with no voice of its own uses the last voice picked', () async {
    expect(settings.voiceFor('a'), isNull);
    await settings.setVoice('en_GB-alba-medium');
    expect(settings.voiceFor('a'), 'en_GB-alba-medium');
  });

  test('a voice chosen in one book stays with that book', () async {
    await settings.setVoiceFor('novel', 'en_US-ryan-high');
    await settings.setVoiceFor('textbook', 'en_GB-alba-medium');
    expect(settings.voiceFor('novel'), 'en_US-ryan-high');
    expect(settings.voiceFor('textbook'), 'en_GB-alba-medium');
    // ...and becomes the default for a book never set up.
    expect(settings.voiceFor('new'), 'en_GB-alba-medium');
  });

  group('book language', () {
    const voices = [
      'kokoro:af_heart',
      'kokoro:bm_fable',
      'kokoro:ef_dora',
      'kokoro:em_alex',
    ];

    test('detected once, "unknown" included; a user choice wins', () async {
      expect(settings.languageDetected('a'), isFalse);
      await settings.cacheDetectedLanguage('a', null);
      expect(settings.languageDetected('a'), isTrue);
      expect(settings.bookLanguage('a'), isNull);
      await settings.cacheDetectedLanguage('b', BookLanguage.spanish);
      expect(settings.bookLanguage('b'), BookLanguage.spanish);
      await settings.setLanguageOverride('b', BookLanguage.french);
      expect(settings.bookLanguage('b'), BookLanguage.french);
    });

    test('an English book reads exactly as before', () async {
      await settings.setVoice('kokoro:bm_fable');
      await settings.cacheDetectedLanguage('a', BookLanguage.english);
      expect(settings.narratorFor('a', voices), settings.voiceFor('a'));
      expect(settings.narratorFor('unknown', voices), 'kokoro:bm_fable');
    });

    test('a Spanish book gets a Spanish narrator, the one last liked',
        () async {
      await settings.setVoice('kokoro:bm_fable');
      await settings.cacheDetectedLanguage('quijote', BookLanguage.spanish);
      expect(settings.narratorFor('quijote', voices), 'kokoro:ef_dora');
      await settings.setVoiceFor('other', 'kokoro:em_alex',
          language: BookLanguage.spanish);
      expect(settings.voiceForLanguage(BookLanguage.spanish), 'kokoro:em_alex');
      expect(settings.narratorFor('quijote', voices), 'kokoro:em_alex');
      // The book's own choice beats the language.
      await settings.setVoiceFor('quijote', 'kokoro:af_heart');
      expect(settings.narratorFor('quijote', voices), 'kokoro:af_heart');
    });
  });

  test('rate is per book, null until changed, and clamped', () async {
    expect(settings.rateFor('a'), isNull);
    await settings.setRateFor('a', 0.75);
    await settings.setRateFor('b', 5);
    expect(settings.rateFor('a'), 0.75);
    expect(settings.rateFor('b'), 1.0);
    expect(settings.rateFor('c'), isNull);
  });

  test('pronunciations persist as typed and parse to rules', () async {
    await settings.setPronunciationsText('# names\nHermione = her-my-oh-nee');
    expect(settings.pronunciationsText, '# names\nHermione = her-my-oh-nee');
    expect(settings.pronunciations, {'Hermione': 'her-my-oh-nee'});
  });
}
