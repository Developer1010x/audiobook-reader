import 'dart:async';
import 'dart:math';

import 'package:audiobook_reader/core/concurrency.dart';
import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/llm/llm_prompt.dart' show lengthInstruction;
import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/summary_cache.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';
import 'package:audiobook_reader/services/llm/usage_ledger.dart';

/// Runs a summary over text of any length.
///
/// **The problem this solves.** Every model has a context window. Sending a
/// whole chapter in one request does not fail loudly — the model silently sees
/// only part of it and summarises that, producing a confident answer about text
/// it never read. That is the worst kind of wrong.
///
/// **The pipeline.** cache → plan → map (bounded parallel, with retry) → reduce
/// → cache. Chunks split on paragraph or sentence boundaries so none starts
/// mid-clause, and each carries a little overlap so an idea spanning a boundary
/// is not lost from both sides.
class Summariser {
  /// Rough tokens-per-character for English prose. Deliberately pessimistic:
  /// under-filling the window wastes a little capacity, over-filling silently
  /// truncates.
  static const _charsPerToken = 3.6;

  /// Characters repeated from the previous chunk, so a sentence split across a
  /// boundary still has context on one side.
  static const _overlapChars = 400;

  static const _maxAttempts = 4;
  static const _baseBackoff = Duration(milliseconds: 700);

  static int estimateTokens(String text) => (text.length / _charsPerToken).ceil();

  /// The most text put in front of a model at once, however large its window.
  ///
  /// About 7,000 tokens. A window is what a model *accepts*, not what it reads
  /// carefully: detail in the middle of a huge prompt is missed, and every
  /// request of that size is slow and, in the cloud, charged for.
  static const maxRequestChars = 24000;

  /// Characters of [text] to send [provider] in one request.
  static int requestBudget(String text, LlmProvider provider) {
    final byTokens =
        provider.inputCharBudget * charsPerToken(text) / _charsPerToken;
    return min(byTokens.round(), maxRequestChars);
  }

  /// Chinese, Japanese and Korean run at about a token a character. Counted as
  /// English they overflow the window, and its start is silently dropped.
  static double charsPerToken(String text) {
    if (text.isEmpty) return _charsPerToken;
    // A sample is enough, and this is asked of whole books.
    final step = max(1, text.length ~/ 2000);
    var dense = 0, seen = 0;
    for (var i = 0; i < text.length; i += step) {
      seen++;
      if (text.codeUnitAt(i) >= 0x2E80) dense++;
    }
    final f = dense / seen;
    return 1 / (f + (1 - f) / _charsPerToken);
  }

  static bool needsChunking(String text, LlmProvider provider) =>
      text.length > requestBudget(text, provider);

  static Future<String> run({
    required LlmProvider provider,
    required String text,
    required AiMode mode,
    required SummaryLength length,
    String? model,
    String? apiKey,
    void Function(String stage)? onProgress,
    TokenSink? onDelta,
    CancellationToken? cancel,
    UsageLedger? ledger,
    bool useCache = true,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const InvalidRequest('Nothing to summarise — no text on those pages.');
    }
    cancel?.throwIfCancelled();

    final resolvedModel = model ?? provider.defaultModel;

    // ── cache ──
    final cacheKey = SummaryCache.key(
      text: trimmed,
      mode: mode,
      length: length,
      provider: provider.id,
      model: resolvedModel,
    );
    if (useCache) {
      final hit = await SummaryCache.get(cacheKey);
      if (hit != null) {
        onProgress?.call('From cache — no request made.');
        onDelta?.call(hit);
        return hit;
      }
    }

    final budget = requestBudget(trimmed, provider);
    final result = trimmed.length <= budget
        ? await _singlePass(
            provider: provider,
            text: trimmed,
            mode: mode,
            length: length,
            model: resolvedModel,
            apiKey: apiKey,
            onProgress: onProgress,
            onDelta: onDelta,
            cancel: cancel,
          )
        : await _mapReduce(
            provider: provider,
            text: trimmed,
            mode: mode,
            length: length,
            model: resolvedModel,
            apiKey: apiKey,
            budget: budget,
            onProgress: onProgress,
            onDelta: onDelta,
            cancel: cancel,
            useCache: useCache,
          );

    await ledger?.record(
      provider: provider.id,
      inputTokens: result.inputTokens,
      outputTokens: result.outputTokens,
    );

    if (useCache) {
      await SummaryCache.put(cacheKey, result.text, meta: {
        'provider': provider.id,
        'model': resolvedModel,
        'inputTokens': result.inputTokens,
        'outputTokens': result.outputTokens,
      });
    }
    return result.text;
  }

  // ── single pass ──

  static Future<LlmResult> _singlePass({
    required LlmProvider provider,
    required String text,
    required AiMode mode,
    required SummaryLength length,
    required String model,
    String? apiKey,
    void Function(String stage)? onProgress,
    TokenSink? onDelta,
    CancellationToken? cancel,
  }) {
    onProgress?.call('Summarising ~${estimateTokens(text)} tokens…');
    return _withRetry(
      provider: provider,
      onProgress: onProgress,
      cancel: cancel,
      attempt: () => provider.generate(
        text,
        model: model,
        apiKey: apiKey,
        mode: mode,
        length: length,
        onDelta: onDelta,
        cancel: cancel,
      ),
    );
  }

  // ── map / reduce ──

  static Future<LlmResult> _mapReduce({
    required LlmProvider provider,
    required String text,
    required AiMode mode,
    required SummaryLength length,
    required String model,
    required int budget,
    required bool useCache,
    String? apiKey,
    void Function(String stage)? onProgress,
    TokenSink? onDelta,
    CancellationToken? cancel,
  }) async {
    final chunks = chunk(text, budget);
    onProgress?.call(
      '${text.length ~/ 1000}k characters — reading in ${chunks.length} parts…',
    );

    var done = 0;
    // Chunks are independent by construction, so a hosted provider can process
    // several at once — on an eight-part chapter that is roughly four times
    // less waiting. Order is preserved by mapBounded, which matters: notes
    // assembled by completion order would scramble the chapter.
    final notes = await Concurrency.mapBounded<String, LlmResult>(
      chunks,
      (part, index) async {
        // Kept part by part, so stopping half-way, or asking for flashcards
        // after a summary, does not read the same pages again.
        final partKey = SummaryCache.key(
          text: 'notes\u0000$part',
          mode: AiMode.summary,
          length: SummaryLength.standard,
          provider: provider.id,
          model: model,
        );
        if (useCache) {
          final known = await SummaryCache.get(partKey);
          if (known != null) {
            onProgress?.call('Read ${++done} of ${chunks.length} parts…');
            return LlmResult(text: known);
          }
        }
        final result = await _withRetry(
          provider: provider,
          onProgress: onProgress,
          cancel: cancel,
          // The map stage is not streamed: fragments from parallel workers would
          // interleave into nonsense on screen.
          attempt: () => provider.generate(
            part,
            model: model,
            apiKey: apiKey,
            mode: AiMode.summary,
            length: SummaryLength.standard,
            promptOverride: _mapPrompt(index + 1, chunks.length),
            cancel: cancel,
          ),
        );
        if (useCache) await SummaryCache.put(partKey, result.text);
        done++;
        onProgress?.call('Read $done of ${chunks.length} parts…');
        return result;
      },
      // One at a time on this computer: Ollama splits its memory between
      // parallel requests, and each then sees less of its text.
      concurrency: provider.maxConcurrency,
    );

    var totalIn = 0, totalOut = 0;
    final combined = <String>[];
    for (var i = 0; i < notes.length; i++) {
      totalIn += notes[i].inputTokens;
      totalOut += notes[i].outputTokens;
      combined.add('--- Part ${i + 1} of ${notes.length} ---\n${notes[i].text}');
    }

    cancel?.throwIfCancelled();
    onProgress?.call('Combining ${chunks.length} parts…');

    var reducible = combined.join('\n\n');
    // Pathological case: so many parts that the notes themselves overflow.
    // Condense once more rather than truncating them.
    // Again until it fits, while that is still making it shorter.
    for (var round = 0; reducible.length > budget && round < 4; round++) {
      final before = reducible.length;
      final condensed = await _condense(
          reducible, provider, budget, model, apiKey, onProgress, cancel);
      totalIn += condensed.inputTokens;
      totalOut += condensed.outputTokens;
      reducible = condensed.text.trim();
      if (reducible.length >= before) break;
    }
    if (reducible.length > budget) {
      // A model that will not be brief. Cut every part's notes alike: losing
      // the tail of each is better than losing the last parts outright.
      final notes = reducible.split('\n\n');
      final each = max(1, budget ~/ notes.length - 2);
      reducible = notes
          .map((n) => n.length > each ? n.substring(0, each) : n)
          .join('\n\n');
      if (reducible.length > budget) reducible = reducible.substring(0, budget);
    }

    final finalResult = await _withRetry(
      provider: provider,
      onProgress: onProgress,
      cancel: cancel,
      attempt: () => provider.generate(
        reducible,
        model: model,
        apiKey: apiKey,
        mode: mode,
        length: length,
        promptOverride: _reducePrompt(mode, length, chunks.length),
        onDelta: onDelta,
        cancel: cancel,
      ),
    );

    return LlmResult(
      text: finalResult.text,
      inputTokens: totalIn + finalResult.inputTokens,
      outputTokens: totalOut + finalResult.outputTokens,
    );
  }

  static Future<LlmResult> _condense(
    String notes,
    LlmProvider provider,
    int budget,
    String model,
    String? apiKey,
    void Function(String stage)? onProgress,
    CancellationToken? cancel,
  ) async {
    final parts = chunk(notes, budget);
    final out = StringBuffer();
    var totalIn = 0, totalOut = 0;
    for (var i = 0; i < parts.length; i++) {
      cancel?.throwIfCancelled();
      onProgress?.call('Condensing notes ${i + 1}/${parts.length}…');
      final r = await _withRetry(
        provider: provider,
        onProgress: onProgress,
        cancel: cancel,
        attempt: () => provider.generate(
          parts[i],
          model: model,
          apiKey: apiKey,
          length: SummaryLength.brief,
          promptOverride:
              'Condense these notes, losing no distinct fact. Bullet points only.',
          cancel: cancel,
        ),
      );
      totalIn += r.inputTokens;
      totalOut += r.outputTokens;
      out.writeln(r.text);
      out.writeln();
    }
    return LlmResult(
      text: out.toString(),
      inputTokens: totalIn,
      outputTokens: totalOut,
    );
  }

  // ── execution primitives ──

  /// Retry only what is worth retrying.
  ///
  /// Exponential backoff with jitter, honouring a provider-supplied delay when
  /// there is one. A bad API key fails on the first attempt rather than four
  /// times over twelve seconds.
  static Future<LlmResult> _withRetry({
    required LlmProvider provider,
    required Future<LlmResult> Function() attempt,
    void Function(String stage)? onProgress,
    CancellationToken? cancel,
  }) async {
    LlmError? last;
    for (var i = 0; i < _maxAttempts; i++) {
      cancel?.throwIfCancelled();
      try {
        return await attempt();
      } on Cancelled {
        rethrow;
      } on LlmError catch (e) {
        last = e;
        if (!e.isRetryable || i == _maxAttempts - 1) rethrow;

        final wait = e.retryAfter ??
            Duration(
              milliseconds: (_baseBackoff.inMilliseconds * pow(2, i)).round() +
                  Random().nextInt(250),
            );
        onProgress?.call(
          '${e.message} Retrying in ${(wait.inMilliseconds / 1000).toStringAsFixed(1)}s '
          '(${i + 2}/$_maxAttempts)…',
        );
        await Future<void>.delayed(wait);
      }
    }
    throw last ?? const ProviderUnavailable('Failed after retries.');
  }

  // ── prompts ──

  static String _mapPrompt(int part, int total) =>
      'These are pages $part of $total from a longer passage. Extract the key '
      'points as compact notes — facts, definitions, arguments and terminology. '
      'Do not write an introduction or conclusion; these notes will be combined '
      'with notes from the other parts. Passages marked [p. N] are separate '
      'excerpts with text left out between them, and the speaker may change '
      'from one to the next: do not join them up, and name who is speaking '
      'only where the text says. Keep the author\'s own terms. Do not '
      'invent anything not present in this text.';

  static String _reducePrompt(AiMode mode, SummaryLength length, int parts) =>
      'Below are notes taken from $parts consecutive sections of one passage.\n'
      'Working ONLY from these notes, produce the final answer.\n\n'
      '${mode.prompt.replaceAll('{n}', '${length.count}')}\n\n'
      '${lengthInstruction(mode, length)}\n\n'
      'Merge duplicate points across sections rather than repeating them, and '
      'keep the original order of ideas.';

  // ── chunking ──

  /// Split [text] into chunks of at most [budget] characters.
  ///
  /// Prefers paragraph breaks, falls back to sentence ends, and only cuts
  /// mid-sentence for a single sentence longer than the whole budget.
  static List<String> chunk(String text, int budget) {
    if (budget <= 0) return [text];
    if (text.length <= budget) return [text];

    final chunks = <String>[];
    var start = 0;

    while (start < text.length) {
      var end = start + budget;
      if (end >= text.length) {
        chunks.add(text.substring(start).trim());
        break;
      }

      // Search backwards from the limit for a clean break, but not so far back
      // that chunks become tiny.
      final floor = start + (budget * 0.5).round();
      var cut = text.lastIndexOf('\n\n', end);
      if (cut < floor) cut = _lastSentenceEnd(text, floor, end);
      if (cut < floor) cut = end; // no boundary found; hard cut

      chunks.add(text.substring(start, cut).trim());
      // Step back a little so an idea straddling the cut survives on one side.
      start = (cut - _overlapChars) > start ? cut - _overlapChars : cut;
    }

    return chunks.where((c) => c.isNotEmpty).toList();
  }

  static int _lastSentenceEnd(String text, int floor, int end) {
    for (var i = end; i > floor; i--) {
      final c = text.codeUnitAt(i);
      if (c == 0x2E || c == 0x21 || c == 0x3F) return i + 1; // . ! ?
    }
    return -1;
  }
}
