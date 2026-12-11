import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/providers/anthropic_provider.dart';
import 'package:audiobook_reader/services/llm/providers/gemini_provider.dart';
import 'package:audiobook_reader/services/llm/providers/ollama_provider.dart';
import 'package:audiobook_reader/services/llm/providers/openai_compatible_provider.dart';

/// Every provider the app knows about. Ollama is first so it is the default.
const kProviders = <LlmProvider>[
  OllamaProvider(),
  LocalServerProvider(),
  AnthropicProvider(),
  OpenAiProvider(),
  GeminiProvider(),
  GroqProvider(),
  OpenRouterProvider(),
  TogetherProvider(),
  HuggingFaceProvider(),
];

LlmProvider providerById(String id) =>
    kProviders.firstWhere((p) => p.id == id, orElse: () => kProviders.first);
