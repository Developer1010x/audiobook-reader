import 'dart:convert';

import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:http/http.dart' as http;

/// Reads search results properly, to put the ones that answer first.
///
/// Search compares a question with a passage by their words or their gist. This
/// shows a model the two together and asks whether one answers the other, which
/// is slower and much better: over 30 questions about a novel, the right page
/// was in the top three 19 times, against 11 for search alone. Taking more
/// passages finds as many pages without it; what it buys is needing fewer.
///
/// Ollama only. It is run on far more text than the answer needs, which is not
/// something to send, or pay, anyone else for.
class Reranker {
  const Reranker(this.model);

  final String model;

  /// How many search results to check.
  static const pool = 18;

  /// Below this a model's yes and no mean little.
  static const minBytes = 1500000000;

  /// Higher means likelier to answer [question]. Null when the model said
  /// neither yes nor no.
  Future<double?> score(String question, String passage) async {
    final response = await http
        .post(Uri.parse('http://localhost:11434/api/generate'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'model': model,
              'prompt': 'Passage from a book:\n$passage\n\n'
                  'Question: $question\n\n'
                  'Does this passage contain the answer to the question? '
                  'Reply with only Yes or No.',
              'stream': false,
              'logprobs': true,
              'top_logprobs': 20,
              'options': {
                'num_predict': 1,
                'temperature': 0,
                // The same as answering uses, or Ollama reloads the model
                // between the two.
                'num_ctx': 8192,
              },
            }))
        .timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) {
      throw errorForStatus(response.statusCode, response.body, 'Ollama');
    }
    return confidence(jsonDecode(response.body) as Map);
  }

  /// How far the model leaned towards yes, from its first word's odds. Its
  /// word alone is not enough: "no" is the answer to nearly every passage, and
  /// the ordering is in how nearly it said yes.
  static double? confidence(Map<dynamic, dynamic> reply) {
    final first = (reply['logprobs'] as List?)?.firstOrNull;
    final options = first is Map ? first['top_logprobs'] as List? : null;
    double? yes, no;
    for (final o in options ?? const []) {
      if (o is! Map || o['logprob'] is! num) continue;
      final p = (o['logprob'] as num).toDouble();
      switch ('${o['token']}'.trim().toLowerCase()) {
        case 'yes':
          if (yes == null || p > yes) yes = p;
        case 'no':
          if (no == null || p > no) no = p;
      }
    }
    if (yes == null && no == null) return null;
    return (yes ?? -20) - (no ?? -20);
  }

  /// [ranked], with its best [pool] put in order of how well they answer.
  Future<List<int>> rerank(
    String question,
    List<int> ranked,
    String Function(int) textOf, {
    void Function(int done, int total)? onProgress,
    CancellationToken? cancel,
  }) async {
    final top = ranked.take(pool).toList();
    final scores = <int, double>{};
    for (final (n, i) in top.indexed) {
      cancel?.throwIfCancelled();
      onProgress?.call(n, top.length);
      final s = await score(question, textOf(i));
      if (s != null) scores[i] = s;
    }
    if (scores.length * 2 < top.length) {
      throw const EmptyResponse('gave no yes or no.', provider: 'Ollama');
    }
    final at = {for (final (n, i) in top.indexed) i: n};
    top.sort((a, b) {
      final by = (scores[b] ?? -99).compareTo(scores[a] ?? -99);
      return by != 0 ? by : at[a]!.compareTo(at[b]!);
    });
    return [...top, ...ranked.skip(pool)];
  }
}
