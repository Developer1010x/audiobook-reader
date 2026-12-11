import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/summariser.dart';
import 'package:audiobook_reader/services/rag/key_passages.dart';
import 'package:audiobook_reader/services/rag/passages.dart';

/// What will be sent to the AI for a range of pages, decided before any of it
/// is.
class ReadingPlan {
  const ReadingPlan._({
    required this.text,
    required this.parts,
    required this.percent,
    required this.partsForAll,
    required this.why,
  });

  /// Exactly what the model will be given.
  final String text;

  /// Requests needed to read [text], not counting the one that combines them.
  final int parts;

  /// How much of the pages [text] is.
  final int percent;

  /// Requests needed to read every word instead.
  final int partsForAll;

  /// For the reader to see.
  final String why;

  bool get isPartial => percent < 100;

  /// The most requests spent on one range without being asked to.
  static const maxParts = 4;

  /// [everything] reads every word however long it takes, for a user who has
  /// seen what that costs and wants it.
  static ReadingPlan of(List<PageText> pages, LlmProvider provider,
      {bool everything = false}) {
    final all = [
      for (final p in pages)
        if (p.text.trim().isNotEmpty) p.text.trim(),
    ].join('\n\n');
    final limit = Summariser.requestBudget(all, provider);
    final needed = Summariser.chunk(all, limit).length;

    if (needed <= 1) {
      return ReadingPlan._(
        text: all,
        parts: 1,
        percent: 100,
        partsForAll: 1,
        why: 'These pages fit in one request, so all of them were read.',
      );
    }
    if (needed <= maxParts || everything) {
      return ReadingPlan._(
        text: all,
        parts: needed,
        percent: 100,
        partsForAll: needed,
        why: 'These pages are too long to read well in one go, so all of them '
            'were read in $needed parts, and the notes combined.',
      );
    }

    // A little under, because each passage also carries its page number.
    final passages = splitPassages(pages);
    final kept = keyPassages(passages, limit * maxParts * 9 ~/ 10);
    final text = kept.map((p) => '[p. ${p.page}] ${p.text}').join('\n\n');
    final total = passages.fold(0, (sum, p) => sum + p.text.length);
    final used = kept.fold(0, (sum, p) => sum + p.text.length);
    final parts = Summariser.chunk(text, limit).length;
    final percent = (used * 100 / total).round().clamp(1, 99);
    return ReadingPlan._(
      text: text,
      parts: parts,
      percent: percent,
      partsForAll: needed,
      why: 'That is too much to hand an AI at once: it would skim, or lose '
          'the start. So your computer first picked the $percent% that says '
          'most, with an equal share from every section, and only that was '
          'sent to ${provider.name}, in $parts parts.',
    );
  }
}
