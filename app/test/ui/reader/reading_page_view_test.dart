import 'package:audiobook_reader/core/brand.dart';
import 'package:audiobook_reader/services/document/reading_page.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/ui/diagrams/mermaid_view.dart';
import 'package:audiobook_reader/ui/reader/reading_page_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const green = Color(0xFF4FA37A);

/// The page as the text reader wires it: inside a SelectionArea, with one
/// recognizer per sentence.
class _Harness extends StatefulWidget {
  const _Harness({super.key, required this.page, this.active, this.highlights = const []});
  final ReadingPage page;
  final int? active;
  final List<PaintedRange> highlights;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  final tapped = <int>[];
  late final recognizers = [
    for (var i = 0; i < widget.page.sentences.length; i++)
      TapGestureRecognizer()..onTap = () => tapped.add(i),
  ];
  late final keys = {
    for (var i = 0; i < widget.page.blocks.length; i++)
      if (widget.page.blocks[i].paintable) i: GlobalKey(),
  };

  @override
  void dispose() {
    for (final r in recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SelectionArea(
              child: ReadingPageView(
                page: widget.page,
                style: const TextStyle(fontSize: 17, height: 1.7),
                recognizers: recognizers,
                blockKeys: keys,
                activeSentence: widget.active,
                highlights: widget.highlights,
              ),
            ),
          ),
        ),
      );
}

/// Every leaf span on screen with its text.
List<TextSpan> spans(WidgetTester tester) {
  final out = <TextSpan>[];
  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.text != null) out.add(span);
      return true;
    });
  }
  return out;
}

void main() {
  testWidgets('Markdown renders without its notation', (tester) async {
    await tester.pumpWidget(_Harness(
      page: ReadingPage.markdown('# Getting started\n\nInstall **it** now.\n\n- one\n- two'),
    ));
    expect(find.textContaining('#'), findsNothing);
    expect(find.textContaining('**'), findsNothing);
    expect(find.text('Getting started'), findsOneWidget);
    expect(find.text('•'), findsNWidgets(2));
    final bold = spans(tester).firstWhere((s) => s.text == 'it');
    expect(bold.style?.fontWeight, FontWeight.w700);
  });

  testWidgets('tapping a sentence inside the selection area starts it', (tester) async {
    final state = GlobalKey<_HarnessState>();
    await tester.pumpWidget(_Harness(
      key: state,
      page: ReadingPage.markdown('## Title\n\nFirst sentence. Second sentence.'),
    ));
    await tester.tapOnText(find.textRange.ofSubstring('Second sentence.'));
    await tester.pump();
    expect(state.currentState!.tapped, [2]);
  });

  testWidgets('the spoken sentence is amber; others are not', (tester) async {
    await tester.pumpWidget(_Harness(page: ReadingPage.plain('One here. Two here.'), active: 1));
    final two = spans(tester).firstWhere((s) => s.text!.contains('Two'));
    final one = spans(tester).firstWhere((s) => s.text!.contains('One'));
    expect(two.style?.backgroundColor, Brand.voice.withValues(alpha: 0.38));
    expect(one.style?.backgroundColor, isNull);
  });

  testWidgets('a saved highlight is painted, and amber blends over it', (tester) async {
    final page = ReadingPage.plain('Alpha beta gamma. Delta.');
    final at = page.locate('beta gamma')!;
    await tester.pumpWidget(_Harness(
      page: page,
      active: 0,
      highlights: [PaintedRange(at.$1, at.$2, green)],
    ));
    final marked = spans(tester).firstWhere((s) => s.text == 'beta gamma');
    final expected = Color.alphaBlend(Brand.voice.withValues(alpha: 0.38), green.withValues(alpha: 0.30));
    expect(marked.style?.backgroundColor, expected);

    await tester.pumpWidget(_Harness(
      page: page,
      highlights: [PaintedRange(at.$1, at.$2, green)],
    ));
    final quiet = spans(tester).firstWhere((s) => s.text == 'beta gamma');
    expect(quiet.style?.backgroundColor, green.withValues(alpha: 0.30));
    final rest = spans(tester).firstWhere((s) => s.text!.startsWith('Alpha'));
    expect(rest.style?.backgroundColor, isNull);
  });

  testWidgets('a mermaid block in a Markdown book is drawn', (tester) async {
    await tester.pumpWidget(_Harness(
      page: ReadingPage.markdown('Before.\n\n```mermaid\ngraph TD\nA-->B\n```\n\nAfter.'),
    ));
    expect(find.byType(MermaidView), findsOneWidget);
    expect(find.byType(MermaidFallback), findsNothing);
  });

  testWidgets('code blocks and tables render', (tester) async {
    await tester.pumpWidget(_Harness(
      page: ReadingPage.markdown('```\nlet x = 1;\n```\n\n| a | b |\n|---|---|\n| 1 |'),
    ));
    expect(find.text('let x = 1;'), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('reading width and line spacing persist', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsService.load();
    expect(settings.readerWidth, 720);
    expect(settings.readerLineHeight, 1.7);
    await settings.setReaderWidth(960);
    await settings.setReaderLineHeight(2.0);
    final again = await SettingsService.load();
    expect(again.readerWidth, 960);
    expect(again.readerLineHeight, 2.0);
  });
}
