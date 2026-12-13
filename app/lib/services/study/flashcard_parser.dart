/// Turns the Markdown a model writes for the Flashcards mode into front/back
/// pairs.
///
/// The prompt asks for "Front: … / Back: …", but models decorate it: bold
/// labels, numbered lists, headings per card, Q/A instead of Front/Back, a
/// table, an answer that runs onto a second line. Each of those is read here;
/// anything that is not a recognisable pair is left out rather than guessed at.
class FlashcardParser {
  const FlashcardParser._();

  // A label at the start of a line, with whatever emphasis the model put
  // round it: "**Front:**", "__Q__:", "Question 3:", "A:".
  static final _label = RegExp(
    r'^[*_]*\s*(front|back|question|answer|q|a)\s*\d*\s*[*_]*\s*[:：]\s*[*_]*\s*(.*)$',
    caseSensitive: false,
  );

  // List bullets, numbers and heading marks before the label.
  static final _lead = RegExp(r'^(?:>\s*)?(?:#{1,6}\s+|[-*+•]\s+|\d+[.)]\s+)*');

  // A line that starts a new card rather than continuing the last answer.
  static final _divider = RegExp(
    r'^(?:#{1,6}\s|-{3,}\s*$|\*{3,}\s*$|_{3,}\s*$|[*_]*\s*(?:flash)?card\s*\d+)',
    caseSensitive: false,
  );

  // "Back:" written on the same line as the front.
  static final _inlineBack = RegExp(
    // "A:" only after a separator, so "Plan A: retreat" in a question stays.
    r'\s*(?:[|/–—-]\s*[*_]*\s*(?:back|answer|a)|[*_]*\s*\b(?:back|answer))'
    r'\s*[*_]*\s*[:：]\s*[*_]*\s*',
    caseSensitive: false,
  );

  static List<({String front, String back})> parse(String markdown) {
    final cards = <({String front, String back})>[];
    String? front;
    StringBuffer? back;
    // Which field a continuation line belongs to, if any.
    var appendingTo = '';

    void finish() {
      if (front != null && back != null) {
        final f = _clean(front!), b = _clean(back.toString());
        if (f.isNotEmpty && b.isNotEmpty) cards.add((front: f, back: b));
      }
      front = null;
      back = null;
      appendingTo = '';
    }

    for (final raw in markdown.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) {
        // A blank line ends a multi-line answer, but a front may still be
        // waiting for its back.
        if (appendingTo == 'back') finish();
        appendingTo = front != null && back == null ? '' : appendingTo;
        continue;
      }
      if (line.startsWith('|')) {
        finish();
        final row = _tableRow(line);
        if (row != null) cards.add(row);
        continue;
      }
      if (_divider.hasMatch(line) && _label.firstMatch(line.replaceFirst(_lead, '')) == null) {
        finish();
        continue;
      }

      final match = _label.firstMatch(line.replaceFirst(_lead, ''));
      if (match != null) {
        final kind = match.group(1)!.toLowerCase();
        final text = match.group(2)!;
        if (kind == 'front' || kind == 'question' || kind == 'q') {
          // A new front closes the card before it, complete or not.
          finish();
          final (question, answer) = _splitInline(text);
          front = question;
          if (answer != null) {
            back = StringBuffer(answer);
            appendingTo = 'back';
          } else {
            appendingTo = 'front';
          }
        } else if (front != null) {
          back = StringBuffer(text);
          appendingTo = 'back';
        }
        continue;
      }

      // An unlabelled line: more of the field above it.
      if (appendingTo == 'back') {
        back!.write(' $line');
      } else if (appendingTo == 'front' && back == null) {
        front = '$front $line';
      }
    }
    finish();
    return cards;
  }

  /// "What is X? — Back: Y" on one line, as (front, back?).
  static (String, String?) _splitInline(String text) {
    final m = _inlineBack.firstMatch(text);
    // Only a label after some question text counts; "A:" at the very start
    // was already taken as the label itself.
    if (m == null || m.start == 0) return (text, null);
    return (text.substring(0, m.start), text.substring(m.end));
  }

  /// A row of a two-column table; null for the header and the rule under it.
  static ({String front, String back})? _tableRow(String line) {
    var cells = line
        .split('|')
        .map((c) => c.trim())
        .toList();
    // Leading and trailing pipes leave empty ends.
    if (cells.isNotEmpty && cells.first.isEmpty) cells = cells.sublist(1);
    if (cells.isNotEmpty && cells.last.isEmpty) cells.removeLast();
    // A first column of card numbers.
    if (cells.length >= 3 && RegExp(r'^(?:#|#?\d+\.?)$').hasMatch(cells.first)) {
      cells = cells.sublist(1);
    }
    if (cells.length < 2) return null;
    if (cells.every((c) => RegExp(r'^:?-{2,}:?$').hasMatch(c))) return null;
    final head = _clean(cells[0]).toLowerCase();
    if (const {'front', 'question', 'q', 'term'}.contains(head)) return null;
    final f = _clean(cells[0]), b = _clean(cells[1]);
    if (f.isEmpty || b.isEmpty) return null;
    return (front: f, back: b);
  }

  /// Strips the emphasis left round a field and squeezes its spaces.
  static String _clean(String s) => s
      .replaceAll('**', '')
      .replaceAll('__', '')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
