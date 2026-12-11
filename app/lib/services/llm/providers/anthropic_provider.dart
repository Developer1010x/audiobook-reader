import 'dart:async';
import 'dart:convert';

import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/llm/llm_prompt.dart';
import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';
import 'package:http/http.dart' as http;

/// Anthropic's Claude, over the Messages API. Raw HTTP: there is no Dart SDK.
class AnthropicProvider extends LlmProvider {
  const AnthropicProvider();

  static const _base = 'https://api.anthropic.com/v1';

  static Map<String, String> _headers(String key) => {
        'content-type': 'application/json',
        'x-api-key': key,
        'anthropic-version': '2026-10-21',
      };

  @override
  String get id => 'anthropic';
  @override
  String get name => 'Anthropic Claude';
  @override
  String get defaultModel => 'claude-opus-5-5';
  @override
  List<String> get suggestedModels =>
      ['claude-opus-5-5', 'claude-sonnet-5-5', 'claude-haiku-5-5'];
  @override
  bool get isCloud => true;
  @override
  String? get keyName => 'ANTHROPIC_API_KEY';
  @override
  String? get keyUrl => 'https://platform.claude.com/settings/keys';

  /// These models take a million; capped, like Gemini, so that one request
  /// never becomes enormous, slow and expensive.
  @override
  int get contextTokens => 120000;

  @override
  Future<List<String>> listModels(String? apiKey) async {
    if (apiKey == null || apiKey.isEmpty) return const [];
    return modelIds(
        Uri.parse('$_base/models?limit=100'), _headers(apiKey), 'data', 'id');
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
    if (apiKey == null || apiKey.isEmpty) {
      throw const AuthFailed('needs an API key. Add one in Settings.',
          provider: 'Claude');
    }
    cancel?.throwIfCancelled();
    final prompt = buildPrompt(text,
        mode: mode, length: length, promptOverride: promptOverride);

    final client = http.Client();
    try {
      final request = http.Request('POST', Uri.parse('$_base/messages'))
        ..headers.addAll(_headers(apiKey))
        ..body = jsonEncode({
          'model': model ?? defaultModel,
          // No temperature: this API version rejects it. Thinking is always on
          // for these models and counts towards max_tokens, so the answer's
          // own budget needs headroom or it is cut off before it starts.
          'max_tokens': length.outputTokenBudget + 8000,
          'stream': true,
          'messages': [
            {'role': 'user', 'content': prompt},
          ],
        });
      final http.StreamedResponse response;
      try {
        response = await client.send(request);
      } catch (e) {
        throw TransportFailure('$e', provider: 'Claude');
      }
      if (response.statusCode != 200) {
        throw errorForStatus(response.statusCode,
            await response.stream.bytesToString(), 'Claude');
      }

      final reader = ClaudeStream();
      await for (final line in response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        if (cancel?.isCancelled ?? false) throw const Cancelled();
        final delta = reader.read(line);
        if (delta != null) onDelta?.call(delta);
      }
      final out = reader.finish();
      return LlmResult(
        text: out,
        inputTokens: reader.inputTokens > 0
            ? reader.inputTokens
            : estimateTokens(prompt),
        outputTokens: reader.outputTokens > 0
            ? reader.outputTokens
            : estimateTokens(out),
      );
    } finally {
      client.close();
    }
  }
}

/// Reads the Messages API's event stream. Apart from the request, so it can be
/// tested without one.
class ClaudeStream {
  final _text = StringBuffer();
  int inputTokens = 0;
  int outputTokens = 0;
  String? _stopReason;

  /// The answer text in [line], or null when it carries none.
  String? read(String line) {
    if (!line.startsWith('data:')) return null;
    final Object? event;
    try {
      event = jsonDecode(line.substring(5));
    } on FormatException {
      return null; // a malformed frame should not kill the stream
    }
    if (event is! Map) return null;
    switch (event['type']) {
      case 'message_start':
        inputTokens =
            (event['message']?['usage']?['input_tokens'] as num?)?.toInt() ?? 0;
      case 'content_block_delta':
        final delta = event['delta'];
        // Thinking arrives as deltas too, and is not part of the answer.
        if (delta is Map && delta['type'] == 'text_delta') {
          final text = '${delta['text'] ?? ''}';
          _text.write(text);
          return text;
        }
      case 'message_delta':
        _stopReason = event['delta']?['stop_reason'] as String? ?? _stopReason;
        outputTokens = (event['usage']?['output_tokens'] as num?)?.toInt() ??
            outputTokens;
      case 'error':
        // Arrives after a 200, so the status code cannot report it.
        throw ProviderUnavailable('${event['error']?['message']}',
            provider: 'Claude');
    }
    return null;
  }

  String finish() {
    if (_stopReason == 'refusal') {
      throw const InvalidRequest('declined to answer about this passage.',
          provider: 'Claude');
    }
    final out = _text.toString().trim();
    if (out.isEmpty) {
      throw const EmptyResponse('returned an empty response.',
          provider: 'Claude');
    }
    return out;
  }
}
