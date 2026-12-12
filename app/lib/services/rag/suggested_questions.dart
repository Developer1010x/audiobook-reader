import 'package:audiobook_reader/services/rag/keyword_index.dart';

/// Questions worth asking about the page being read.
///
/// Worked out from its words, with no model: they appear the moment the panel
/// opens, and cost nothing if ignored.
List<String> suggestedQuestions(String pageText) => [
      'What is this book about?',
      'Explain this page simply',
      for (final name in namesIn(pageText).take(3)) 'What does the book say about $name?',
      'What should I remember from this page?',
    ];

/// Ways on from a question that has been answered. Each stands alone, because
/// every question is searched for afresh.
List<String> followUps(String question) {
  final q = question.trim().replaceFirst(RegExp(r'[?.!\s]+$'), '');
  // Not a follow-up to a follow-up: they would grow without end.
  if (q.contains(': ')) return const [];
  return [
    'Explain simply: $q?',
    'Give examples from the book: $q?',
  ];
}

/// People, places and terms [text] names, the most mentioned first.
List<String> namesIn(String text) {
  final count = <String, int>{};
  // A capital that does not follow the start of a sentence, where every word
  // has one.
  final pattern = RegExp(
      r"(?<=[\p{Ll},;]['’”]?\s)(\p{Lu}[\p{L}'’-]{2,}(?:\s\p{Lu}[\p{L}'’-]{2,}){0,2})",
      unicode: true);
  for (final m in pattern.allMatches(text.replaceAll(RegExp(r'\s+'), ' '))) {
    final name = m[1]!.replaceFirst(RegExp(r"['’]s$"), '');
    if (KeywordIndex.words(name).isEmpty || _notNames.contains(name)) continue;
    count[name] = (count[name] ?? 0) + 1;
  }
  return count.keys.toList()..sort((a, b) => count[b]!.compareTo(count[a]!));
}

const _notNames = {
  'Chapter', 'Figure', 'Table', 'Section', 'Page', 'Part', 'Appendix',
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
  'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
  'September', 'October', 'November', 'December',
};
