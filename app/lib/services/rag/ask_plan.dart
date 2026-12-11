/// How a question about a book gets answered.
enum AskMethod {
  everything('Read the whole book'),
  pages('Read the pages you named'),
  overview('Read the key passages from start to finish'),
  hybrid('Searched by meaning and by keyword'),
  keyword('Searched by keyword, in several wordings');

  const AskMethod(this.label);
  final String label;
}

class AskPlan {
  const AskPlan(this.method, this.why, {this.from, this.to});

  final AskMethod method;

  /// Why this one, for the reader to see.
  final String why;

  /// The pages asked about, for [AskMethod.pages].
  final int? from;
  final int? to;
}

final _pageRange = RegExp(
    r'\bpages?\s+(\d+)(?:\s*(?:-|–|—|to|and|through)\s*(\d+))?',
    caseSensitive: false);
final _thisPage = RegExp(r'\b(this|current) page\b', caseSensitive: false);
final _overview = RegExp(
    r'\b(summar\w*|overview|gist|main (idea|point|theme|argument|message)s?|'
    r'key (idea|point|theme|takeaway)s?|themes?|takeaways?|'
    r'whole book|entire book|(this|the) book about|about (this|the) book)\b',
    caseSensitive: false);

/// Pick a method for [question].
///
/// No model is asked. The rules are few, cost nothing, and can be explained in
/// a sentence, which a model's own choice cannot.
AskPlan planAsk(
  String question, {
  required int bookChars,
  required int budget,
  required int pageCount,
  required int currentPage,
  required bool canEmbed,
}) {
  final named = _pageRange.firstMatch(question);
  if (named != null || _thisPage.hasMatch(question)) {
    final from = named == null ? currentPage : int.parse(named[1]!);
    final to = int.parse(named?[2] ?? '$from');
    if (from >= 1 && from <= to && from <= pageCount) {
      final last = to.clamp(from, pageCount);
      return AskPlan(
          AskMethod.pages,
          'Your question names ${from == last ? 'page $from' : 'pages $from–$last'}, '
          'so there was nothing to search for.',
          from: from,
          to: last);
    }
  }
  if (bookChars <= budget) {
    return const AskPlan(AskMethod.everything,
        'The whole book fits in one request, so nothing had to be left out.');
  }
  if (_overview.hasMatch(question)) {
    return const AskPlan(
        AskMethod.overview,
        'You asked about the book as a whole. Searching would find only the '
        'passages that match your words, so the most important ones from '
        'every section were read instead.');
  }
  if (canEmbed) {
    return const AskPlan(
        AskMethod.hybrid,
        'You asked about something specific. Searching by meaning finds '
        'passages that use different words; searching by keyword finds names '
        'and exact terms. Passages both agree on were read first.');
  }
  return const AskPlan(
      AskMethod.keyword,
      'You asked about something specific, and no model for searching by '
      'meaning is installed, so your question was reworded a few ways and '
      'each was searched for.');
}
