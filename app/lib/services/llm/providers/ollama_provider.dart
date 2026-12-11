import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/llm/llm_prompt.dart';
import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';
import 'package:http/http.dart' as http;

/// Ollama. The private option: text never leaves the machine. Desktop only —
/// there is no localhost daemon to talk to on a phone.
class OllamaProvider extends LlmProvider {
  const OllamaProvider();

  @override
  String get id => 'ollama';
  @override
  String get name => 'Ollama (local)';
  @override
  String get defaultModel => 'qwen2.5:1.5b';
  @override
  List<String> get suggestedModels => ['qwen2.5:1.5b', 'llama3.2', 'mistral', 'phi3'];
  @override
  bool get isCloud => false;
  @override
  String? get keyName => null;
  @override
  String? get keyUrl => 'https://ollama.com/download';

  /// Requested explicitly via `num_ctx` below. Ollama's own default is only
  /// 2048–4096 regardless of what the model supports, which silently truncated
  /// every multi-page summary before this was set.
  @override
  int get contextTokens => 8192;

  @override
  bool get isAvailableOnThisPlatform =>
      Platform.isLinux || Platform.isMacOS || Platform.isWindows;

  /// Models actually pulled on this machine.
  ///
  /// The hard-coded suggestions are a guess; this is the truth. Offering a
  /// model that is not installed just produces a 404 at generation time.
  static Future<List<String>> installedModels() async =>
      (await installed()).keys.toList()..sort();

  @override
  Future<List<String>> listModels(String? apiKey) => installedModels();

  /// The models in an `/api/tags` reply that can do something for us.
  ///
  /// A model whose files have gone missing is still listed, but without the
  /// ability to complete or embed text. Offering it only ever ends in an error.
  static Map<String, int> usableModels(Map<dynamic, dynamic> reply) => {
        for (final m in reply['models'] as List? ?? const [])
          if (m is Map && m['name'] is String)
            if (switch (m['capabilities']) {
              final List<dynamic> can =>
                can.contains('completion') || can.contains('embedding'),
              _ => true, // an older Ollama that does not say
            })
              m['name'] as String: (m['size'] as num?)?.toInt() ?? 0,
      };

  /// Name → size in bytes; empty when Ollama is not running.
  static Future<Map<String, int>> installed() async {
    try {
      final resp = await http
          .get(Uri.parse('http://localhost:11434/api/tags'))
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return const {};
      return usableModels(jsonDecode(resp.body) as Map);
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<LlmResult> generate(
    String text, {
    String? model,
    String? apiKey,
    AiMode mode = AiMode.summary,
    SummaryLength length = SummaryLength.standard,
    String? promptOverride,
    TokenSink? onDelta,
    CancellationToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final m = model ?? defaultModel;
    final prompt = buildPrompt(text,
        mode: mode, length: length, promptOverride: promptOverride);

    final client = http.Client();
    try {
      final request =
          http.Request('POST', Uri.parse('http://localhost:11434/api/generate'))
            ..headers['Content-Type'] = 'application/json'
            ..body = jsonEncode({
              'model': m,
              'prompt': prompt,
              'stream': true,
              'options': {
                // Without this Ollama uses its small default and quietly drops
                // the rest of the prompt.
                'num_ctx': contextTokens,
                'temperature': 0.3,
                // Uncapped, an answer that rambles past the window pushes the
                // start of the prompt out of it, and it forgets the question.
                'num_predict': length.outputTokenBudget,
              },
            });

      final http.StreamedResponse response;
      try {
        response = await client.send(request);
      } catch (e) {
        throw const TransportFailure(
          'Could not reach Ollama at localhost:11434. Is `ollama serve` running?',
          provider: 'Ollama',
        );
      }

      if (response.statusCode != 200) {
        final body = await response.stream.bytesToString();
        if (response.statusCode == 404) {
          throw ModelUnavailable('Model "$m" is not pulled. Run: ollama pull $m',
              provider: 'Ollama');
        }
        throw errorForStatus(response.statusCode, body, 'Ollama');
      }

      final buffer = StringBuffer();
      var inputTokens = 0;
      var outputTokens = 0;

      // Ollama streams newline-delimited JSON rather than SSE.
      await for (final line in response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        if (cancel?.isCancelled ?? false) throw const Cancelled();
        if (line.trim().isEmpty) continue;
        try {
          final chunk = jsonDecode(line) as Map<String, dynamic>;
          final delta = chunk['response'] as String?;
          if (delta != null && delta.isNotEmpty) {
            buffer.write(delta);
            onDelta?.call(delta);
          }
          if (chunk['done'] == true) {
            inputTokens = (chunk['prompt_eval_count'] as num?)?.toInt() ?? 0;
            outputTokens = (chunk['eval_count'] as num?)?.toInt() ?? 0;
          }
        } catch (_) {
          continue;
        }
      }

      final out = buffer.toString().trim();
      if (out.isEmpty) {
        throw const EmptyResponse('returned an empty response.',
            provider: 'Ollama');
      }
      return LlmResult(
        text: out,
        inputTokens: inputTokens > 0 ? inputTokens : estimateTokens(prompt),
        outputTokens: outputTokens > 0 ? outputTokens : estimateTokens(out),
      );
    } finally {
      client.close();
    }
  }
}
