import 'package:audiobook_reader/services/diagrams/mermaid_fences.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('plain Markdown is one part', () {
    final parts = MermaidFences.split('# Title\n\nSome text.');
    expect(parts.single.isDiagram, isFalse);
    expect(MermaidFences.contains('# Title'), isFalse);
  });

  test('a mermaid fence is lifted out between text parts', () {
    final parts = MermaidFences.split('Before.\n\n```mermaid\ngraph TD\nA-->B\n```\n\nAfter.');
    expect(parts.map((p) => p.isDiagram), [false, true, false]);
    expect(parts[1].text, 'graph TD\nA-->B');
    expect(parts[2].text.trim(), 'After.');
  });

  test('other code fences stay in the Markdown', () {
    final parts = MermaidFences.split('```dart\nvoid main() {}\n```');
    expect(parts.single.isDiagram, isFalse);
    expect(parts.single.text, contains('void main'));
  });

  test('an unfinished fence stays code until it closes', () {
    final parts = MermaidFences.split('Text\n```mermaid\ngraph TD\nA-->');
    expect(parts.any((p) => p.isDiagram), isFalse);
  });

  test('a mermaid example inside a longer fence stays code', () {
    const md = '````markdown\n```mermaid\ngraph TD\n```\n````';
    expect(MermaidFences.split(md).any((p) => p.isDiagram), isFalse);
  });

  test('tilde fences and info after the language', () {
    final parts = MermaidFences.split('~~~mermaid title\ngraph LR\nA-->B\n~~~');
    expect(parts.single.isDiagram, isTrue);
  });
}
