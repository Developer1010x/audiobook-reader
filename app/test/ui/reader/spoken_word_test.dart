import 'package:audiobook_reader/core/brand.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/theme_controller.dart';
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

  TextSpan span(int? wordStart) => spokenSentenceSpan(text,
      sentence: sentenceStyle, word: wordStyle, wordStart: wordStart);

  /// The child spans that carry the word style, as text.
  List<String> lit(TextSpan s) => [
        for (final c in s.children!.cast<TextSpan>())
          if (c.style == wordStyle) c.text!,
      ];

  test('lights exactly the word being spoken', () {
    expect(lit(span(4)), ['cat']);
    expect(lit(span(13)), ['quietly']);
    expect(lit(span(null)), isEmpty);
    expect(span(4).toPlainText(), text, reason: 'no text added or lost');
  });

  test('moving the word is a repaint, never a new layout', () {
    // The whole point of splitting every word: several moves a second must
    // not re-lay-out the page.
    expect(span(4).compareTo(span(8)), RenderComparison.paint);
    expect(span(null).compareTo(span(4)), RenderComparison.paint);
  });

  test('the word is the voice colour, readable on it', () {
    expect(wordStyle.backgroundColor!.toARGB32() & 0xFFFFFF,
        Brand.voice.toARGB32() & 0xFFFFFF);
    expect(wordStyle.color, Brand.onVoice);
    expect(wordStyle.fontSize, sentenceStyle.fontSize);
  });

  testWidgets('shown in a page of text', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SelectableText.rich(TextSpan(children: [
          const TextSpan(text: 'Before. '),
          span(8),
        ])),
      ),
    ));
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    final root = editable.controller
        .buildTextSpan(
            context: tester.element(find.byType(EditableText)),
            withComposing: false)
        .toPlainText();
    expect(root, 'Before. $text');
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
