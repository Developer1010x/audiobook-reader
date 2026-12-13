import 'package:audiobook_reader/ui/assist/markdown_text.dart';
import 'package:audiobook_reader/ui/diagrams/mermaid_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child, {Brightness brightness = Brightness.light}) => MaterialApp(
      theme: ThemeData(brightness: brightness, useMaterial3: true),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

Finder diagram() => find.descendant(of: find.byType(MermaidView), matching: find.byType(CustomPaint));

void main() {
  testWidgets('a flowchart is drawn, not shown as source', (tester) async {
    await tester.pumpWidget(host(const MermaidView(
      source: 'flowchart TD\nA[Start] --> B{Ready?}\nB -->|yes| C((Go))\nB -- no --> A',
    )));
    expect(diagram(), findsWidgets);
    expect(find.byType(MermaidFallback), findsNothing);
    expect(find.textContaining('flowchart TD'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dark theme draws too', (tester) async {
    await tester.pumpWidget(host(
      const MermaidView(source: 'graph LR\nsubgraph s [Group]\nA-.->B\nend\nB==>C'),
      brightness: Brightness.dark,
    ));
    expect(find.byType(MermaidFallback), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('another diagram type shows its source with a note', (tester) async {
    const source = 'sequenceDiagram\nAlice->>Bob: Hi';
    await tester.pumpWidget(host(const MermaidView(source: source)));
    expect(find.byType(MermaidFallback), findsOneWidget);
    expect(find.text(source), findsOneWidget);
    expect(find.textContaining('only flowcharts'), findsOneWidget);
  });

  testWidgets('malformed source shows the source and the line, never throws', (tester) async {
    await tester.pumpWidget(host(const MermaidView(source: 'graph TD\nA --> B[oops')));
    expect(find.byType(MermaidFallback), findsOneWidget);
    expect(find.textContaining('Line 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wide diagram scrolls sideways rather than shrinking', (tester) async {
    final chain = List.generate(30, (i) => 'n$i[Step number $i]').join(' --> ');
    await tester.pumpWidget(host(SizedBox(width: 400, child: MermaidView(source: 'graph LR\n$chain'))));
    expect(
      find.descendant(of: find.byType(MermaidView), matching: find.byType(SingleChildScrollView)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing the source re-parses', (tester) async {
    await tester.pumpWidget(host(const MermaidView(source: 'pie\n"a": 1')));
    expect(find.byType(MermaidFallback), findsOneWidget);
    await tester.pumpWidget(host(const MermaidView(source: 'graph TD\nA-->B')));
    expect(find.byType(MermaidFallback), findsNothing);
  });

  testWidgets('AI answers draw mermaid fences', (tester) async {
    await tester.pumpWidget(host(const MarkdownText(
      'Here is the flow:\n\n```mermaid\ngraph TD\nA-->B\n```\n\nThat is all.',
    )));
    expect(find.byType(MermaidView), findsOneWidget);
    expect(find.text('Here is the flow:'), findsOneWidget);
    expect(find.text('That is all.'), findsOneWidget);
  });

  testWidgets('an answer still streaming in shows the fence as code', (tester) async {
    await tester.pumpWidget(host(const MarkdownText('Here:\n\n```mermaid\ngraph TD\nA-->')));
    expect(find.byType(MermaidView), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
