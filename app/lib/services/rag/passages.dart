/// A stretch of the book small enough to quote, and the page it is on.
class Passage {
  const Passage(this.page, this.text);
  final int page;
  final String text;
}

/// One page of the book, as text.
typedef PageText = ({int page, String text});

/// Cut pages into passages of about [size] characters, on sentence ends.
///
/// Small on purpose: a short passage is about one thing, so it matches a
/// question about that thing. Over 20 questions about a novel, 500 characters
/// found the right page 12 times where 900 found it 10.
///
/// Never across a page: a passage has exactly one page to cite.
List<Passage> splitPassages(List<PageText> pages, {int size = 500}) {
  final out = <Passage>[];
  for (final page in pages) {
    final text = page.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final buffer = StringBuffer();
    void flush() {
      if (buffer.isNotEmpty) out.add(Passage(page.page, buffer.toString().trim()));
      buffer.clear();
    }

    for (final sentence in text.split(RegExp(r'(?<=[.!?])\s+'))) {
      if (sentence.isEmpty) continue;
      if (buffer.isNotEmpty && buffer.length + sentence.length > size) flush();
      // No sentence ends at all — a table, or code. Cut it anyway, or one
      // passage swallows the page.
      for (var i = 0; i < sentence.length; i += size) {
        if (i > 0) flush();
        final end = (i + size).clamp(0, sentence.length);
        buffer.write('${sentence.substring(i, end)} ');
      }
    }
    flush();
  }
  return out;
}
