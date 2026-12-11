import 'package:audiobook_reader/ui/assist/markdown_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('an image in an AI answer is never fetched', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: MarkdownText('![a chart](https://example.com/t.png?q=x)'))));
    expect(find.byType(Image), findsNothing);
    expect(find.text('a chart'), findsOneWidget);
  });
}
