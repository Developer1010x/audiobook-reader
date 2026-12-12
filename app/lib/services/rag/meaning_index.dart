import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Turns text into vectors, so passages can be found by what they mean.
///
/// Ollama only, deliberately. Indexing reads the *whole book*, and the promise
/// is that a cloud provider only ever sees the passages an answer needs.
class Embedder {
  const Embedder(this.model);

  final String model;

  static const recommended = 'nomic-embed-text';
  static const _host = 'http://localhost:11434';

  /// An embedding model among [installed] Ollama models, or null.
  static String? pick(Iterable<String> installed) =>
      installed
          .where((m) => isEmbeddingModel(m) && !m.contains('rerank'))
          .firstOrNull;

  /// Or a reranker, which cannot hold a conversation either.
  static bool isEmbeddingModel(String name) =>
      RegExp('embed|minilm|bge-|rerank', caseSensitive: false).hasMatch(name);

  /// Nomic's models are trained with these prefixes and rank noticeably worse
  /// without them.
  String _prefixed(String text, {required bool query}) =>
      model.contains('nomic')
          ? '${query ? 'search_query' : 'search_document'}: $text'
          : text;

  Future<List<Float32List>> embed(List<String> texts,
      {bool query = false}) async {
    final response = await http
        .post(Uri.parse('$_host/api/embed'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'model': model,
              'input': [for (final t in texts) _prefixed(t, query: query)],
            }))
        .timeout(const Duration(minutes: 2));
    if (response.statusCode != 200) {
      throw errorForStatus(response.statusCode, response.body, 'Ollama');
    }
    final vectors = (jsonDecode(response.body)['embeddings'] as List);
    return [
      for (final v in vectors)
        _unit(Float32List.fromList(
            [for (final x in v as List) (x as num).toDouble()])),
    ];
  }

  static Float32List _unit(Float32List v) {
    final length = sqrt(v.fold<double>(0, (a, x) => a + x * x));
    if (length == 0) return v;
    for (var i = 0; i < v.length; i++) {
      v[i] /= length;
    }
    return v;
  }
}

/// Every passage's vector.
class MeaningIndex {
  MeaningIndex(this.vectors);

  final List<Float32List> vectors;

  static const _batch = 32;

  /// Index [texts], from disk when this exact text was indexed before.
  static Future<MeaningIndex> build(
    Embedder embedder,
    List<String> texts, {
    void Function(double done)? onProgress,
    CancellationToken? cancel,
    Directory? cacheDir,
  }) async {
    final key = sha256.convert(
        utf8.encode('${embedder.model}\u0000${texts.join('\u0000')}'));
    final dir = cacheDir ??
        Directory(p.join((await getApplicationCacheDirectory()).path, 'rag'));
    final file = File(p.join(dir.path, '$key.f32'));
    final saved = await _load(file, texts.length);
    if (saved != null) return MeaningIndex(saved);

    final vectors = <Float32List>[];
    for (var i = 0; i < texts.length; i += _batch) {
      cancel?.throwIfCancelled();
      onProgress?.call(i / texts.length);
      vectors.addAll(await embedder
          .embed(texts.sublist(i, min(i + _batch, texts.length))));
    }
    try {
      await dir.create(recursive: true);
      final part = File('${file.path}.part');
      final sink = part.openWrite();
      for (final v in vectors) {
        sink.add(v.buffer.asUint8List(v.offsetInBytes, v.lengthInBytes));
      }
      await sink.close();
      await part.rename(file.path);
    } on FileSystemException {
      // A cache that cannot be written costs time next time, not an answer.
    }
    return MeaningIndex(vectors);
  }

  static Future<List<Float32List>?> _load(File file, int count) async {
    try {
      if (count == 0 || !await file.exists()) return null;
      final all = (await file.readAsBytes()).buffer.asFloat32List();
      if (all.isEmpty || all.length % count != 0) return null;
      final width = all.length ~/ count;
      return [
        for (var i = 0; i < count; i++)
          Float32List.sublistView(all, i * width, (i + 1) * width),
      ];
    } catch (_) {
      return null;
    }
  }

  /// Passages closest in meaning to [query], best first.
  List<int> search(Float32List query, {int limit = 30}) {
    final scores = [
      for (final v in vectors)
        () {
          var dot = 0.0;
          for (var i = 0; i < min(v.length, query.length); i++) {
            dot += v[i] * query[i];
          }
          return dot;
        }(),
    ];
    final ranked = List.generate(vectors.length, (i) => i)
      ..sort((a, b) => scores[b].compareTo(scores[a]));
    return ranked.take(limit).toList();
  }
}
