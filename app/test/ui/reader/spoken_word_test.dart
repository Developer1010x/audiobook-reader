import 'package:audiobook_reader/core/brand.dart';
import 'package:audiobook_reader/services/document/reading_page.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/theme_controller.dart';
import 'package:audiobook_reader/services/speech/word_timing.dart';
import 'package:audiobook_reader/ui/reader/reading_page_view.dart';
import 'package:audiobook_reader/ui/reader/spoken_word.dart';
import 'package:audiobook_reader/ui/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const sentenceStyle = TextStyle(fontSize: 17, backgroundColor: Colors.amber);
  final wordStyle = spokenWordStyle(sentenceStyle);
  const text = 'The cat sat, quietly.';
  const base = TextStyle(fontSize: 17);

  // The page as the text reader draws it, the first sentence being spoken.
  final page = ReadingPage.plain('Before. $text');
  final word = ValueNotifier<SpokenWord?>(null);
  Widget view() => MaterialApp(
        home: Scaffold(
          body: SelectionArea(
            child: ReadingPageView(
              page: page,
              style: base,
              recognizers: const [],
              blockKeys: const {},
              activeSentence: 1,
              word: word,
            ),
          ),
        ),
      );

  /// The spans on screen carrying the word's solid amber, as text.
  List<String> lit(WidgetTester tester) {
    final out = <String>[];
    tester.widget<RichText>(find.byType(RichText)).text.visitChildren((s) {
      if (s is TextSpan &&
          s.text != null &&
          s.style?.color == Brand.onVoice) {
        out.add(s.text!);
      }
      return true;
    });
    return out;
  }

  testWidgets('lights exactly the word being spoken', (tester) async {
    await tester.pumpWidget(view());
    word.value = const SpokenWord(1, 4, 7);
    await tester.pump();
    expect(lit(tester), ['cat']);
    word.value = const SpokenWord(1, 13, 20);
    await tester.pump();
    expect(lit(tester), ['quietly']);
    word.value = null;
    await tester.pump();
    expect(lit(tester), isEmpty);
    // A word of a sentence no longer spoken lights nothing.
    word.value = const SpokenWord(0, 0, 6);
    await tester.pump();
    expect(lit(tester), isEmpty);
    expect(tester.widget<RichText>(find.byType(RichText)).text.toPlainText(),
        'Before. $text',
        reason: 'no text added or lost');
  });

  testWidgets('moving the word is a repaint, never a new layout',
      (tester) async {
    // The whole point of splitting every word: several moves a second must
    // not re-lay-out the page.
    word.value = null;
    await tester.pumpWidget(view());
    final context = tester.element(find.byType(ReadingPageView));
    final widget = tester.widget<ReadingPageView>(find.byType(ReadingPageView));
    TextSpan at(SpokenWord? w) => TextSpan(
        children: widget.spansFor(context, page.blocks.single, base,
            active: 1, word: w));
    expect(at(const SpokenWord(1, 4, 7)).compareTo(at(const SpokenWord(1, 8, 11))),
        RenderComparison.paint);
    expect(at(null).compareTo(at(const SpokenWord(1, 4, 7))),
        RenderComparison.paint);
  });

  test('the word is the voice colour, readable on it', () {
    expect(wordStyle.backgroundColor!.toARGB32() & 0xFFFFFF,
        Brand.voice.toARGB32() & 0xFFFFFF);
    expect(wordStyle.color, Brand.onVoice);
    expect(wordStyle.fontSize, sentenceStyle.fontSize);
  });

  group('setting', () {
    const keys = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    setUp(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(keys, (_) async => null));
    tearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(keys, null));

    testWidgets('on by default, and can be turned off', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsService.load();
      final theme = await ThemeController.load();
      expect(settings.wordHighlight, isTrue);
      await tester.binding.setSurfaceSize(const Size(800, 4000));
      await tester.pumpWidget(MaterialApp(
          home: SettingsScreen(settings: settings, theme: theme)));
      await tester.pumpAndSettle();

      final toggle = find.widgetWithText(
          SwitchListTile, 'Highlight each word as it is spoken');
      expect(toggle, findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(settings.wordHighlight, isFalse);
    });
  });
}
