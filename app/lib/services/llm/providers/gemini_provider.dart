import 'dart:async';
import 'dart:convert';

import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/llm/llm_prompt.dart';
import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';
import 'package:http/http.dart' as http;

class GeminiProvider extends LlmProvider {
  const GeminiProvider();

  @override
  String get id => 'gemini';
  @override
  String get name => 'Google Gemini';
  @override
  String get defaultModel => 'gemini-2.5-flash';
  @override
  List<String> get suggestedModels =>
      ['gemini-2.5-flash', 'gemini-2.5-pro', 'gemini-2.0-flash'];
  @override
  bool get isCloud => true;
  @override
  String? get keyName => 'GEMINI_API_KEY';
  @override
  String? get keyUrl => 'https://aistudio.google.com/apikey';

  /// Gemini advertises far more; this is a deliberate cap so a single request
  /// never becomes enormous and slow.
  @override
  int get contextTokens => 120000;

  @override
  Future<List<String>> listModels(String? apiKey) async {
    if (apiKey == null || apiKey.isEmpty) return const [];
    final names = await modelIds(
        Uri.parse('https://generativelanguage.googleapis.com/v1beta/models'
            '?pageSize=200'),
        {'x-goog-api-key': apiKey},
        'models',
        'name');
    return [
      for (final n in names)
        if (n.contains('gemini')) n.replaceFirst('models/', ''),
    ];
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
          provider: 'Gemini');
    }
    cancel?.throwIfCancelled();

    final m = model ?? defaultModel;
    final prompt = buildPrompt(text,
        mode: mode, length: length, promptOverride: promptOverride);

    final client = http.Client();
    try {
      final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$m:streamGenerateContent?alt=sse');
      final request = http.Request('POST', uri)
        ..headers.addAll({
          'Content-Type': 'application/json',
          'x-goog-api-key': apiKey,
        })
        ..body = jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt}
              ]
            }
          ],
          'generationConfig': {
            'temperature': 0.3,
            'maxOutputTokens': length.outputTokenBudget,
          },
        });

      final http.StreamedResponse response;
      try {
        response = await client.send(request);
      } catch (e) {
        throw TransportFailure('$e', provider: 'Gemini');
      }

      if (response.statusCode != 200) {
        final body = await response.stream.bytesToString();
        throw errorForStatus(response.statusCode, body, 'Gemini');
      }

      final buffer = StringBuffer();
      var inputTokens = 0;
      var outputTokens = 0;

      await for (final line in response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        if (cancel?.isCancelled ?? false) throw const Cancelled();
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload.isEmpty) continue;
        try {
          final chunk = jsonDecode(payload) as Map<String, dynamic>;
          final usage = chunk['usageMetadata'] as Map<String, dynamic>?;
          if (usage != null) {
            inputTokens =
                (usage['promptTokenCount'] as num?)?.toInt() ?? inputTokens;
            outputTokens =
                (usage['candidatesTokenCount'] as num?)?.toInt() ?? outputTokens;
          }
          final candidates = chunk['candidates'] as List?;
          if (candidates == null || candidates.isEmpty) continue;
          final parts = candidates.first['content']?['parts'] as List? ?? [];
          for (final part in parts) {
            final delta = part['text'] as String?;
            if (delta != null && delta.isNotEmpty) {
              buffer.write(delta);
              onDelta?.call(delta);
            }
          }
        } catch (_) {
          continue;
        }
      }

      final out = buffer.toString().trim();
      if (out.isEmpty) {
        // Usually a safety block — surface it rather than returning blank.
        throw const EmptyResponse(
            'returned nothing — the request may have been blocked.',
            provider: 'Gemini');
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
