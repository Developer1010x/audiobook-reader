import 'package:audiobook_reader/services/document/reading_page.dart';
import 'package:audiobook_reader/services/document/text_document.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('plain', () {
    test('paragraphs become blocks; offsets index the joined text', () {
      final page = ReadingPage.plain('One. Two.\n\nThree!\nStill three.');
      expect(page.blocks, hasLength(2));
      for (final b in page.blocks) {
        expect(page.text.substring(b.start, b.end), b.text);
      }
      expect(page.sentences.map((s) => s.text.trim()), ['One.', 'Two.', 'Three!', 'Still three.']);
      for (final s in page.sentences) {
        expect(page.text.substring(s.start, s.end), s.text);
      }
    });

    test('a sentence never runs across paragraphs', () {
      final page = ReadingPage.plain('Chapter One\n\nIt began.');
      expect(page.sentences.map((s) => s.text.trim()), ['Chapter One', 'It began.']);
    });
  });

  group('markdown', () {
    test('headings, emphasis and links lose their notation', () {
      final page = ReadingPage.markdown('# The *Title*\n\nSome **bold** and a [link](http://x.y).');
      expect(page.blocks[0].kind, BlockKind.heading);
      expect(page.blocks[0].level, 1);
      expect(page.blocks[0].text, 'The Title');
      expect(page.blocks[1].text, 'Some bold and a link.');
      final bold = page.blocks[1].runs.firstWhere((r) => r.style & RunStyle.bold != 0);
      expect(page.blocks[1].text.substring(bold.start, bold.end), 'bold');
      final link = page.blocks[1].runs.firstWhere((r) => r.style & RunStyle.link != 0);
      expect(page.blocks[1].text.substring(link.start, link.end), 'link');
      expect(page.text, isNot(contains('http')));
    });

    test('speech never hears the notation', () {
      final page = ReadingPage.markdown('## Setup\n\n- First *step*.\n- Second `step`.');
      final spoken = page.sentences.map((s) => s.text).join(' ');
      expect(spoken, isNot(contains('#')));
      expect(spoken, isNot(contains('*')));
      expect(spoken, isNot(contains('`')));
      expect(page.sentences.first.text.trim(), 'Setup');
    });

    test('lists keep markers, order and nesting', () {
      final page = ReadingPage.markdown('3. three\n4. four\n   - nested\n\n- [x] done\n- [ ] todo');
      final items = page.blocks.where((b) => b.kind == BlockKind.listItem).toList();
      expect(items.map((b) => b.marker), ['3.', '4.', '•', '☑', '☐']);
      expect(items[2].level, 2);
      expect(items[2].text, 'nested');
      expect(items[3].text, 'done');
    });

    test('quotes are marked by depth', () {
      final page = ReadingPage.markdown('> quoted\n>\n> > deeper');
      expect(page.blocks.map((b) => b.quoteDepth), [1, 2]);
    });

    test('code is shown but not spoken; mermaid becomes a diagram', () {
      final page = ReadingPage.markdown(
          'Intro.\n\n```dart\nvoid main() {}\n```\n\n```mermaid\ngraph TD\nA-->B\n```\n\nEnd.');
      expect(page.blocks.map((b) => b.kind),
          [BlockKind.paragraph, BlockKind.code, BlockKind.diagram, BlockKind.paragraph]);
      expect(page.blocks[1].text, 'void main() {}');
      expect(page.blocks[1].language, 'dart');
      expect(page.blocks[2].text, 'graph TD\nA-->B');
      expect(page.sentences.map((s) => s.text.trim()), ['Intro.', 'End.']);
    });

    test('images are never fetched: their alt text stands in', () {
      final page = ReadingPage.markdown('See ![a cat](http://evil.example/track.png) here.');
      expect(page.blocks.single.text, 'See [a cat] here.');
    });

    test('tables become rows', () {
      final page = ReadingPage.markdown('| a | b |\n|---|---|\n| 1 | 2 |');
      final table = page.blocks.single;
      expect(table.kind, BlockKind.table);
      expect(table.rows, [['a', 'b'], ['1', '2']]);
    });

    test('offsets stay consistent across every kind of block', () {
      final page = ReadingPage.markdown('# H\n\n---\n\npara *x*\n\n> q\n\n1. a\n2. b');
      for (final b in page.blocks) {
        expect(page.text.substring(b.start, b.end), b.text);
      }
      for (final s in page.sentences) {
        expect(page.text.substring(s.start, s.end), s.text);
        expect(page.blocks[s.block].start, lessThanOrEqualTo(s.start));
      }
    });
  });

  group('locate', () {
    test('ignores how whitespace was joined', () {
      final page = ReadingPage.plain('The end of one.\n\nThe start of the next.');
      final hit = page.locate('one.The start')!;
      expect(page.text.substring(hit.$1, hit.$2), 'one.\n\nThe start');
      expect(page.locate('one.\nThe   start'), hit);
    });

    test('missing or empty quotes find nothing', () {
      final page = ReadingPage.plain('Some text.');
      expect(page.locate('absent'), isNull);
      expect(page.locate('   '), isNull);
    });

    test('sentenceAt finds the sentence holding an offset', () {
      final page = ReadingPage.plain('One. Two. Three.');
      expect(page.sentenceAt(0), 0);
      expect(page.sentenceAt(6), 1);
      expect(page.sentenceAt(999), isNull);
    });
  });

  group('markdown pagination', () {
    test('a fenced block with blank lines is never split', () {
      const text = 'Intro.\n\n```\nline one\n\nline two\n```\n\nOutro.';
      final paragraphs = TextDocument.markdownParagraphs(text);
      expect(paragraphs, hasLength(3));
      expect(paragraphs[1], '```\nline one\n\nline two\n```');
    });

    test('an unclosed fence runs to the end rather than being cut', () {
      final paragraphs = TextDocument.markdownParagraphs('A\n\n```\nx\n\ny');
      expect(paragraphs, ['A', '```\nx\n\ny']);
    });
  });

  group('slides', () {
    test('the title is a heading; every line is its own sentence', () {
      final page = ReadingPage.slide(
        'Photosynthesis\n\n• Light is absorbed\n  • By chlorophyll\n• Sugar is made',
        title: 'Photosynthesis',
      );
      expect(page.blocks.first.kind, BlockKind.heading);
      expect(page.blocks.first.text, 'Photosynthesis');
      expect(page.blocks[1].kind, BlockKind.paragraph);
      expect([for (final s in page.sentences) s.text.trim()],
          ['Photosynthesis', '• Light is absorbed', '• By chlorophyll', '• Sugar is made']);
      // Offsets still land on the text drawn.
      for (final s in page.sentences) {
        expect(page.text.substring(s.start, s.end), s.text);
      }
    });

    test('a slide with no title is all body', () {
      final page = ReadingPage.slide('Questions?');
      expect(page.blocks.single.kind, BlockKind.paragraph);
      expect(page.sentences.single.text, 'Questions?');
    });
  });
}
