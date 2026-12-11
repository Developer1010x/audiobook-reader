import 'dart:async';
import 'dart:convert';

import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/llm/llm_prompt.dart';
import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';
import 'package:http/http.dart' as http;

/// Streams an OpenAI-compatible `/chat/completions` SSE response.
///
/// Groq, OpenRouter, Together and Hugging Face all speak this shape, so one
/// implementation covers four providers.
Future<LlmResult> openAiCompatible({
  required String baseUrl,
  required String model,
  required String apiKey,
  required String prompt,
  required String providerName,
  Map<String, String> extraHeaders = const {},
  int maxOutputTokens = 1200,
  bool reasoningModel = false,
  TokenSink? onDelta,
  CancellationToken? cancel,
}) async {
  if (apiKey.isEmpty) {
    throw AuthFailed('needs an API key. Add one in Settings.',
        provider: providerName);
  }
  cancel?.throwIfCancelled();

  final client = http.Client();
  try {
    final request = http.Request('POST', Uri.parse('$baseUrl/chat/completions'))
      ..headers.addAll({
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $apiKey',
        ...extraHeaders,
      })
      ..body = jsonEncode({
        'model': model,
        'messages': [
          {'role': 'user', 'content': prompt},
        ],
        // OpenAI's own reasoning models refuse both of the usual settings, and
        // spend the token limit on thinking before they write anything.
        if (reasoningModel)
          'max_completion_tokens': maxOutputTokens + 8000
        else ...{
          // Low but not zero: summarising should be faithful, not creative.
          'temperature': 0.3,
          'max_tokens': maxOutputTokens,
        },
        'stream': true,
        'stream_options': {'include_usage': true},
      });

    final http.StreamedResponse response;
    try {
      response = await client.send(request);
    } catch (e) {
      throw TransportFailure('$e', provider: providerName);
    }

    if (response.statusCode != 200) {
      final body = await response.stream.bytesToString();
      throw errorForStatus(response.statusCode, body, providerName);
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
      if (payload.isEmpty || payload == '[DONE]') continue;

      try {
        final chunk = jsonDecode(payload) as Map<String, dynamic>;
        final usage = chunk['usage'] as Map<String, dynamic>?;
        if (usage != null) {
          inputTokens = (usage['prompt_tokens'] as num?)?.toInt() ?? inputTokens;
          outputTokens =
              (usage['completion_tokens'] as num?)?.toInt() ?? outputTokens;
        }
        final choices = chunk['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;
        final delta = choices.first['delta']?['content'] as String?;
        if (delta != null && delta.isNotEmpty) {
          buffer.write(delta);
          onDelta?.call(delta);
        }
      } catch (_) {
        continue; // a malformed frame should not kill the stream
      }
    }

    final text = buffer.toString().trim();
    if (text.isEmpty) {
      throw EmptyResponse('returned an empty response.', provider: providerName);
    }
    return LlmResult(
      text: text,
      inputTokens: inputTokens > 0 ? inputTokens : estimateTokens(prompt),
      outputTokens: outputTokens > 0 ? outputTokens : estimateTokens(text),
    );
  } finally {
    client.close();
  }
}

/// Base for the four OpenAI-compatible hosted providers.
abstract class _OpenAiCompatibleProvider extends LlmProvider {
  const _OpenAiCompatibleProvider();

  String get baseUrl;
  Map<String, String> get extraHeaders => const {};

  /// See [openAiCompatible].
  bool get reasoningModel => false;

  @override
  Future<List<String>> listModels(String? apiKey) => modelIds(
      Uri.parse('$baseUrl/models'),
      {if (apiKey != null && apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey'},
      'data',
      'id');

  @override
  bool get isCloud => true;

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
  }) =>
      openAiCompatible(
        baseUrl: baseUrl,
        model: model ?? defaultModel,
        apiKey: keyName == null ? 'none' : apiKey ?? '',
        prompt: buildPrompt(text,
            mode: mode, length: length, promptOverride: promptOverride),
        providerName: name,
        extraHeaders: extraHeaders,
        maxOutputTokens: length.outputTokenBudget,
        reasoningModel: reasoningModel,
        onDelta: onDelta,
        cancel: cancel,
      );
}

/// Groq — open models (Llama, Qwen), free tier, very fast.
class GroqProvider extends _OpenAiCompatibleProvider {
  const GroqProvider();

  @override
  String get id => 'groq';
  @override
  String get name => 'Groq';
  @override
  String get baseUrl => 'https://api.groq.com/openai/v1';
  @override
  String get defaultModel => 'llama-3.3-70b-versatile';
  @override
  List<String> get suggestedModels =>
      ['llama-3.3-70b-versatile', 'llama-3.1-8b-instant', 'qwen-2.5-32b'];
  @override
  String? get keyName => 'GROQ_API_KEY';
  @override
  String? get keyUrl => 'https://console.groq.com/keys';
  @override
  int get contextTokens => 32000;
}

/// OpenRouter — one key, hundreds of models, many open and free.
class OpenRouterProvider extends _OpenAiCompatibleProvider {
  const OpenRouterProvider();

  @override
  String get id => 'openrouter';
  @override
  String get name => 'OpenRouter';
  @override
  String get baseUrl => 'https://openrouter.ai/api/v1';
  @override
  Map<String, String> get extraHeaders => const {'X-Title': 'audiobook-reader'};
  @override
  String get defaultModel => 'meta-llama/llama-3.3-70b-instruct:free';
  @override
  List<String> get suggestedModels => [
        'meta-llama/llama-3.3-70b-instruct:free',
        'qwen/qwen-2.5-72b-instruct',
        'deepseek/deepseek-chat',
        'mistralai/mistral-small',
      ];
  @override
  String? get keyName => 'OPENROUTER_API_KEY';
  @override
  String? get keyUrl => 'https://openrouter.ai/keys';

  /// Varies wildly by model, so this is the conservative floor.
  @override
  int get contextTokens => 32000;
}

/// Together AI — open models, paid.
class TogetherProvider extends _OpenAiCompatibleProvider {
  const TogetherProvider();

  @override
  String get id => 'together';
  @override
  String get name => 'Together AI';
  @override
  String get baseUrl => 'https://api.together.xyz/v1';
  @override
  String get defaultModel => 'meta-llama/Llama-3.3-70B-Instruct-Turbo';
  @override
  List<String> get suggestedModels => [
        'meta-llama/Llama-3.3-70B-Instruct-Turbo',
        'Qwen/Qwen2.5-72B-Instruct-Turbo',
        'deepseek-ai/DeepSeek-V3',
      ];
  @override
  String? get keyName => 'TOGETHER_API_KEY';
  @override
  String? get keyUrl => 'https://api.together.xyz/settings/api-keys';
  @override
  int get contextTokens => 32000;
}

/// Hugging Face router — open models, free tier is rate-limited.
class HuggingFaceProvider extends _OpenAiCompatibleProvider {
  const HuggingFaceProvider();

  @override
  String get id => 'huggingface';
  @override
  String get name => 'Hugging Face';
  @override
  String get baseUrl => 'https://router.huggingface.co/v1';
  @override
  String get defaultModel => 'meta-llama/Llama-3.1-8B-Instruct';
  @override
  List<String> get suggestedModels => [
        'meta-llama/Llama-3.1-8B-Instruct',
        'Qwen/Qwen2.5-7B-Instruct',
        'mistralai/Mistral-7B-Instruct-v0.3',
      ];
  @override
  String? get keyName => 'HF_TOKEN';
  @override
  String? get keyUrl => 'https://huggingface.co/settings/tokens';
  @override
  int get contextTokens => 16000;
}

/// OpenAI — the GPT models.
class OpenAiProvider extends _OpenAiCompatibleProvider {
  const OpenAiProvider();

  @override
  String get id => 'openai';
  @override
  String get name => 'OpenAI';
  @override
  String get baseUrl => 'https://api.openai.com/v1';
  @override
  bool get reasoningModel => true;

  /// A safe starting point; Settings lists what the account really has.
  @override
  String get defaultModel => 'gpt-5-mini';
  @override
  List<String> get suggestedModels => ['gpt-5-mini', 'gpt-5'];
  @override
  String? get keyName => 'OPENAI_API_KEY';
  @override
  String? get keyUrl => 'https://platform.openai.com/api-keys';
  @override
  int get contextTokens => 120000;
}

/// Any server that speaks OpenAI's protocol: LM Studio, llama.cpp, Jan, vLLM,
/// LocalAI, or one of your own.
class LocalServerProvider extends _OpenAiCompatibleProvider {
  const LocalServerProvider();

  /// LM Studio's address, the commonest of them.
  static const defaultAddress = 'http://localhost:1234/v1';

  /// Set from settings at startup. Providers are constants, so this is the one
  /// piece of configuration that has to live outside them.
  static String address = defaultAddress;

  @override
  String get id => 'local';
  @override
  String get name => 'My own AI server';
  @override
  String get baseUrl => address;

  /// Only this computer counts as local. An address anywhere else gets the
  /// same "this leaves your device" warning as any cloud provider.
  @override
  bool get isCloud => !isThisComputer(address);

  static bool isThisComputer(String url) => const {
        'localhost', '127.0.0.1', '::1', '[::1]',
      }.contains(Uri.tryParse(url)?.host.toLowerCase());

  @override
  String get defaultModel => 'default';
  @override
  List<String> get suggestedModels => const [];
  @override
  String? get keyName => null;
  @override
  String? get keyUrl => null;
  @override
  int get contextTokens => 8192;
}
