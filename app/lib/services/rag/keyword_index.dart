import 'dart:math';

/// BM25: ranks passages by the words they share with a question, weighting rare
/// words over common ones. Finds names, formulas and exact terms, which search
/// by meaning is bad at.
class KeywordIndex {
  KeywordIndex(List<String> documents) {
    for (final doc in documents) {
      final counts = <String, int>{};
      for (final w in words(doc)) {
        counts[w] = (counts[w] ?? 0) + 1;
      }
      _counts.add(counts);
      _lengths.add(counts.values.fold(0, (a, b) => a + b));
      for (final w in counts.keys) {
        _seenIn[w] = (_seenIn[w] ?? 0) + 1;
      }
    }
    final total = _lengths.fold(0, (a, b) => a + b);
    _average = _lengths.isEmpty ? 1 : max(1, total / _lengths.length);
  }

  final _counts = <Map<String, int>>[];
  final _lengths = <int>[];
  final _seenIn = <String, int>{};
  late final double _average;

  static const _k1 = 1.4;
  static const _b = 0.75;

  static const _stop = {
    'the', 'and', 'for', 'are', 'was', 'were', 'what', 'who', 'whom', 'when',
    'where', 'why', 'how', 'does', 'did', 'this', 'that', 'with', 'from',
    'have', 'has', 'had', 'his', 'her', 'its', 'their', 'they', 'them', 'you',
    'your', 'about', 'which', 'would', 'could', 'should', 'into', 'than',
    'then', 'there', 'these', 'those', 'been', 'being', 'but', 'not', 'can',
    'will', 'book', 'explain', 'tell', 'say', 'says', 'is', 'in', 'of', 'to',
    'it', 'on', 'as', 'at', 'by', 'an', 'or', 'be', 'do', 'me', 'he', 'she',
  };

  /// Words worth matching, lightly stemmed so "networks" finds "network".
  static Iterable<String> words(String text) sync* {
    for (final m
        in RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(text.toLowerCase())) {
      final w = m[0]!;
      if (w.length < 2 || _stop.contains(w)) continue;
      yield _stem(w);
    }
  }

  static String _stem(String w) {
    for (final end in const ['ing', 'ies', 'ed', 'es', 's']) {
      if (w.length > end.length + 3 && w.endsWith(end) && !w.endsWith('ss')) {
        return w.substring(0, w.length - end.length);
      }
    }
    return w;
  }

  /// Matching documents, best first.
  List<int> search(String query, {int limit = 30}) {
    final terms = words(query).toSet();
    final scores = <int, double>{};
    for (final term in terms) {
      final seen = _seenIn[term];
      if (seen == null) continue;
      final rarity = log(1 + (_counts.length - seen + 0.5) / (seen + 0.5));
      for (var i = 0; i < _counts.length; i++) {
        final n = _counts[i][term];
        if (n == null) continue;
        final norm = _k1 * (1 - _b + _b * _lengths[i] / _average);
        scores[i] = (scores[i] ?? 0) + rarity * n * (_k1 + 1) / (n + norm);
      }
    }
    final ranked = scores.keys.toList()
      ..sort((a, b) => scores[b]!.compareTo(scores[a]!));
    return ranked.take(limit).toList();
  }
}

/// Merge rankings made by different methods (reciprocal rank fusion).
///
/// By position rather than score, because a BM25 score and a cosine similarity
/// are not on the same scale. What several methods agree on rises to the top.
List<int> fuse(List<List<int>> rankings) {
  final scores = <int, double>{};
  for (final ranking in rankings) {
    for (var i = 0; i < ranking.length; i++) {
      scores[ranking[i]] = (scores[ranking[i]] ?? 0) + 1 / (60 + i);
    }
  }
  return scores.keys.toList()
    ..sort((a, b) => scores[b]!.compareTo(scores[a]!));
}
