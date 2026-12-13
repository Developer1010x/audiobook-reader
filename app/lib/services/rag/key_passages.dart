import 'dart:math';

import 'package:audiobook_reader/services/rag/keyword_index.dart';
import 'package:audiobook_reader/services/rag/passages.dart';

/// The passages that say most about a long stretch of a book, within [budget]
/// characters, in reading order.
///
/// Chosen on this computer, with no model: the point is to decide what is worth
/// a model's attention *before* sending it anything.
///
/// The stretch is divided into sections and each gets an equal share, so the
/// last chapter is represented as well as the first. Within one, a passage
/// scores by how much it uses the words that section keeps coming back to but
/// the rest of the book does not.
List<Passage> keyPassages(List<Passage> all, int budget, {int sections = 12}) {
  final total = all.fold(0, (sum, p) => sum + p.text.length);
  if (total <= budget) return all;

  final words = [for (final p in all) KeywordIndex.words(p.text).toList()];
  // Each passage's distinct words, made once: the scoring and the repeat check
  // below used to rebuild them for every comparison.
  final bags = [for (final w in words) w.toSet()];
  final inPassages = <String, int>{};
  for (final bag in bags) {
    for (final term in bag) {
      inPassages[term] = (inPassages[term] ?? 0) + 1;
    }
  }
  final rarities = {
    for (final e in inPassages.entries) e.key: log(all.length / e.value),
  };
  double rarity(String term) => rarities[term]!;

  final kept = <int>[];
  final count = min(sections, all.length);
  var left = budget;
  for (var s = 0; s < count; s++) {
    final from = s * all.length ~/ count;
    final to = (s + 1) * all.length ~/ count;
    // What earlier sections did not use is shared among those still to come.
    var share = left ~/ (count - s);

    final weight = <String, double>{};
    for (var i = from; i < to; i++) {
      for (final term in words[i]) {
        weight[term] = (weight[term] ?? 0) + rarity(term);
      }
    }
    double score(int i) {
      final own = bags[i];
      if (own.length < 6) return 0; // a heading, a page number, a caption
      var sum = 0.0;
      for (final term in own) {
        sum += weight[term]!;
      }
      // By the root of its length, so long passages are not simply favoured.
      return sum / sqrt(own.length) * _substance(all[i].text);
    }

    final scores = {for (var i = from; i < to; i++) i: score(i)};
    final ranked = scores.keys.toList()
      ..sort((a, b) => scores[b]!.compareTo(scores[a]!));
    final chosen = <int>[];
    for (final i in ranked) {
      final length = all[i].text.length;
      if (length > share) continue;
      final own = bags[i];
      final repeats = chosen.any((j) {
        final other = bags[j];
        final shared = own.where(other.contains).length;
        // |A ∪ B| = |A| + |B| − |A ∩ B|, without building either set.
        return shared / max(1, own.length + other.length - shared) > 0.6;
      });
      if (repeats) continue;
      chosen.add(i);
      share -= length;
      left -= length;
    }
    kept.addAll(chosen);
  }
  kept.sort();
  return [for (final i in kept) all[i]];
}

final _cue = RegExp(
    r'\b(is defined as|is called|we define|means that|in other words|therefore|'
    r'in summary|in conclusion|we conclude|the key|importantly|for example|'
    r'theorem|definition)\b',
    caseSensitive: false);

/// How likely [text] is to be an argument rather than a list of references, an
/// index or a table of contents.
double _substance(String text) {
  final marks = RegExp(r'[\d.…]').allMatches(text).length / text.length;
  if (marks > 0.2) return 0.2;
  return _cue.hasMatch(text) ? 1.25 : 1;
}
