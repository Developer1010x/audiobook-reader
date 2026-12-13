import 'package:audiobook_reader/services/study/flashcard_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<(String, String)> parse(String md) => [
        for (final c in FlashcardParser.parse(md)) (c.front, c.back),
      ];

  test('the format the prompt asks for', () {
    expect(parse('''
Front: What is a monad?
Back: A way to chain computations.

Front: Who coined it?
Back: Eugenio Moggi.
'''), [
      ('What is a monad?', 'A way to chain computations.'),
      ('Who coined it?', 'Eugenio Moggi.'),
    ]);
  });

  test('bold labels in a numbered list', () {
    expect(parse('''
1. **Front:** What does TCP guarantee?
   **Back:** Ordered, reliable delivery.
2. **Front**: What does UDP not?
   **Back**: Either of those.
'''), [
      ('What does TCP guarantee?', 'Ordered, reliable delivery.'),
      ('What does UDP not?', 'Either of those.'),
    ]);
  });

  test('a heading per card, with Q and A', () {
    expect(parse('''
Here are your flashcards:

### Card 1
- **Q:** What is entropy?
- **A:** A measure of disorder.

### Card 2
- **Question 2:** Its unit?
- **Answer 2:** Joules per kelvin.
'''), [
      ('What is entropy?', 'A measure of disorder.'),
      ('Its unit?', 'Joules per kelvin.'),
    ]);
  });

  test('an answer that runs onto the next line', () {
    expect(parse('''
Front: Name the three branches.
Back: Legislative,
executive and judicial.

Front: Next?
Back: Yes.
'''), [
      ('Name the three branches.', 'Legislative, executive and judicial.'),
      ('Next?', 'Yes.'),
    ]);
  });

  test('front and back on one line', () {
    expect(parse('Front: What is 2+2? — Back: Four.\n'
        '- **Front:** Capital of France? | **Back:** Paris.'), [
      ('What is 2+2?', 'Four.'),
      ('Capital of France?', 'Paris.'),
    ]);
  });

  test('a table', () {
    expect(parse('''
| # | Front | Back |
|---|-------|------|
| 1 | What is DNS? | Name to address lookup. |
| 2 | Port for HTTPS? | 443 |
'''), [
      ('What is DNS?', 'Name to address lookup.'),
      ('Port for HTTPS?', '443'),
    ]);
  });

  test('leaves out what is not a pair', () {
    expect(parse('''
Back: an answer with no question
Front: Real one
Back: Real answer

Let me know if you would like more.
Front: A question left without an answer
'''), [
      ('Real one', 'Real answer'),
    ]);
    expect(parse('Just prose, no cards at all.'), isEmpty);
    expect(parse(''), isEmpty);
  });

  test('a blank line between front and back still pairs them', () {
    expect(parse('Front: One?\n\nBack: Two.'), [('One?', 'Two.')]);
  });

  test('a capital A in a question is not taken for a label', () {
    expect(parse('Front: Why was Plan A: retreat chosen?\nBack: Fewer losses.'),
        [('Why was Plan A: retreat chosen?', 'Fewer losses.')]);
  });

  test('Windows line endings', () {
    expect(parse('Front: One?\r\nBack: Two.\r\n'), [('One?', 'Two.')]);
  });
}
