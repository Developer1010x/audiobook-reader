import 'dart:convert';

import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';
import 'package:http/http.dart' as http;

/// A completed generation, with enough accounting to price it.
class LlmResult {
  const LlmResult({
    required this.text,
    this.inputTokens = 0,
    this.outputTokens = 0,
  });

  final String text;
  final int inputTokens;
  final int outputTokens;

  LlmResult operator +(LlmResult other) => LlmResult(
        text: other.text,
        inputTokens: inputTokens + other.inputTokens,
        outputTokens: outputTokens + other.outputTokens,
      );
}

/// Called with each new fragment as it arrives.
typedef TokenSink = void Function(String delta);

/// One LLM backend. Everything the UI needs to decide whether to offer it, warn
/// about it, or ask for a key is declared here rather than special-cased in widgets.
abstract class LlmProvider {
  const LlmProvider();

  String get id;
  String get name;
  String get defaultModel;
  List<String> get suggestedModels;

  /// True when text leaves the device. Drives the warning banner in the UI.
  bool get isCloud;

  /// Env var / stored-key name. Null for providers that need no key (Ollama).
  String? get keyName;

  /// False where the provider cannot work at all — Ollama on mobile, since there
  /// is no localhost daemon on iOS or Android.
  bool get isAvailableOnThisPlatform => true;

  String? get keyUrl;

  /// Usable context in *tokens*, stated conservatively.
  ///
  /// Erring high is the dangerous direction: the model silently sees only part
  /// of the input and answers confidently about text it never read.
  int get contextTokens;

  /// Characters we are willing to send as input in one request. Roughly 3.6
  /// characters per token, and only half of the window — the prompt and the
  /// answer need the rest.
  int get inputCharBudget => (contextTokens * 0.5 * 3.6).round();

  /// How many requests this provider tolerates in parallel. Local inference is
  /// serial by nature (one GPU/CPU); hosted APIs are happy with a few.
  int get maxConcurrency => isCloud ? 4 : 1;

  /// Models this account or machine can use, asked of the provider itself.
  /// Empty when it cannot say; never throws.
  Future<List<String>> listModels(String? apiKey) async => const [];

  Future<LlmResult> generate(
    String text, {
    String? model,
    String? apiKey,
    AiMode mode = AiMode.summary,
    SummaryLength length = SummaryLength.standard,
    String? promptOverride,
    TokenSink? onDelta,
    CancellationToken? cancel,
  });

  /// Convenience for callers that only want the text.
  Future<String> summarise(
    String text, {
    String? model,
    String? apiKey,
    AiMode mode = AiMode.summary,
    SummaryLength length = SummaryLength.standard,
    String? promptOverride,
  }) async =>
      (await generate(text,
              model: model,
              apiKey: apiKey,
              mode: mode,
              length: length,
              promptOverride: promptOverride))
          .text;
}

/// Model names from a provider's list endpoint; empty on any failure, since a
/// missing list only costs the user some typing.
Future<List<String>> modelIds(
    Uri url, Map<String, String> headers, String list, String field) async {
  try {
    final response = await http
        .get(url, headers: headers)
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) return const [];
    final items = (jsonDecode(response.body) as Map)[list] as List? ?? const [];
    return [
      for (final m in items)
        if (m is Map && m[field] is String) m[field] as String,
    ];
  } catch (_) {
    return const [];
  }
}
