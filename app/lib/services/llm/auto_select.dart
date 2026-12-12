import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/provider_registry.dart';

/// The AI that will answer, and why it was picked.
class AiChoice {
  const AiChoice(this.provider, this.model, this.why);

  final LlmProvider provider;
  final String model;

  /// One sentence, written for the person reading the book.
  final String why;
}

/// What this machine can use right now. Gathered once, then decided on by
/// [chooseAi], which is pure so every case can be tested.
class AiOptions {
  const AiOptions({
    required this.ollamaModels,
    required this.serverModels,
    required this.keyed,
    this.modelFor = _none,
    this.ramMb,
  });

  static String? _none(String _) => null;

  /// Installed Ollama models, as name → size in bytes. Empty when not running.
  final Map<String, int> ollamaModels;

  /// Models offered by the user's own local server. Empty when not running.
  final List<String> serverModels;

  /// Ids of cloud providers with a saved key.
  final Set<String> keyed;

  /// The model the user picked for a provider, if any.
  final String? Function(String providerId) modelFor;
  final int? ramMb;
}

const kAutoProvider = 'auto';

/// Cloud providers in the order Auto tries them, best answers first.
const _cloudOrder = [
  'anthropic', 'openai', 'gemini', 'groq', 'openrouter', 'together',
  'huggingface',
];

/// Decide who answers.
///
/// A named provider is always honoured. `auto` stays on this computer whenever
/// anything here can answer, and only then considers a cloud provider, and only
/// one the user has given a key.
AiChoice chooseAi(String providerId, AiOptions has) {
  if (providerId == kAutoProvider) {
    if (has.ollamaModels.isNotEmpty) return _ollama(has, auto: true);
    if (has.serverModels.isNotEmpty) return _server(has, auto: true);
    for (final id in _cloudOrder) {
      if (!has.keyed.contains(id)) continue;
      final p = providerById(id);
      return AiChoice(p, has.modelFor(id) ?? p.defaultModel,
          'No AI is running on this computer, so ${p.name} will answer. It is '
          'the best one you have added a key for.');
    }
    final p = providerById('ollama');
    return AiChoice(p, has.modelFor('ollama') ?? p.defaultModel,
        'No AI is set up yet. Start Ollama for a private, free one, or add a '
        'key in Settings.');
  }
  final p = providerById(providerId);
  if (p.id == 'ollama' && has.ollamaModels.isNotEmpty) return _ollama(has);
  if (p.id == 'local' && has.serverModels.isNotEmpty) return _server(has);
  return AiChoice(p, has.modelFor(p.id) ?? p.defaultModel,
      'You chose ${p.name} in Settings.');
}

AiChoice _ollama(AiOptions has, {bool auto = false}) {
  final p = providerById('ollama');
  final wanted = has.modelFor('ollama') ?? p.defaultModel;
  final where = auto
      ? 'It runs on this computer, so nothing you read leaves it'
      : 'You chose Ollama in Settings';
  if (has.ollamaModels.containsKey(wanted)) {
    return AiChoice(p, wanted,
        '$where. Using $wanted.${_caution(has.ollamaModels[wanted])}');
  }
  final best = bestLocalModel(has.ollamaModels, ramMb: has.ramMb);
  return AiChoice(p, best,
      '$where. Using $best, the most capable model installed that fits in '
      'memory.${_caution(has.ollamaModels[best])}');
}

/// Under about 3 GB a model mixes people and facts up, and says it just as
/// confidently: a 2 GB one, given Frankenstein, confused Victor with his
/// creature.
String _caution(int? bytes) => bytes != null && bytes > 0 && bytes < 3000000000
    ? ' It is a small model, so check its answers against the page. A larger '
        'one from Settings will do better.'
    : '';

AiChoice _server(AiOptions has, {bool auto = false}) {
  final p = providerById('local');
  final wanted = has.modelFor('local');
  final model = wanted != null && has.serverModels.contains(wanted)
      ? wanted
      : has.serverModels.first;
  return AiChoice(p, model,
      '${auto ? 'Your own AI server is running' : 'You chose your own AI server'}'
      '. Using $model.');
}

/// The largest model that leaves room for everything else, size being the best
/// guide to quality that is known without running it. The smallest when none
/// fits comfortably.
String bestLocalModel(Map<String, int> models, {int? ramMb}) {
  final bySize = models.entries.toList()
    ..sort((a, b) => a.value.compareTo(b.value));
  final limit = ramMb == null ? null : ramMb * 1024 * 1024 * 0.4;
  final fits = bySize.where((m) => limit == null || m.value <= limit);
  return (fits.isEmpty ? bySize.first : fits.last).key;
}
