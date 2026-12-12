import 'package:audiobook_reader/core/system_info.dart';
import 'package:audiobook_reader/services/llm/auto_select.dart';
import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/provider_registry.dart';
import 'package:audiobook_reader/services/llm/providers/ollama_provider.dart';
import 'package:audiobook_reader/services/llm/providers/openai_compatible_provider.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/rag/meaning_index.dart';
import 'package:audiobook_reader/services/rag/reranker.dart';
import 'package:flutter/material.dart';

/// Which AI will answer right now, and what it can search with.
class AiSetup {
  const AiSetup(this.choice, this.embedder,
      {this.reranker, this.ollamaRunning = false, this.modelBytes = 0});

  final AiChoice choice;

  /// Null when no model for searching by meaning is installed.
  final Embedder? embedder;

  /// Null when no model here is up to it.
  final Reranker? reranker;
  final bool ollamaRunning;

  /// Size of the Ollama model in use; 0 for anything else.
  final int modelBytes;

  static Future<AiSetup> find(SettingsService settings) async {
    const server = LocalServerProvider();
    final (ollama, offered) = await (
      OllamaProvider.installed(),
      server.listModels(null),
    ).wait;
    final keyed = <String>{};
    for (final p in kProviders) {
      if (p.keyName != null && await settings.hasKey(p.keyName)) keyed.add(p.id);
    }
    final chat = {
      for (final m in ollama.entries)
        if (!Embedder.isEmbeddingModel(m.key)) m.key: m.value,
    };
    final choice = chooseAi(
        settings.providerId,
        AiOptions(
          ollamaModels: chat,
          // Auto must not treat a server on someone else's machine as local.
          serverModels: server.isCloud && settings.providerId == kAutoProvider
              ? const []
              : offered,
          keyed: keyed,
          modelFor: settings.modelFor,
          ramMb: SystemInfo.totalRamMb,
        ),
      );
    final able = {
      for (final m in chat.entries)
        if (m.value >= Reranker.minBytes) m.key: m.value,
    };
    return AiSetup(
      choice,
      switch (Embedder.pick(ollama.keys)) {
        final name? => Embedder(name),
        null => null,
      },
      // The answering model where it can do both: it is already loaded.
      reranker: able.isEmpty
          ? null
          : Reranker(choice.provider.id == 'ollama' &&
                  able.containsKey(choice.model)
              ? choice.model
              : bestLocalModel(able, ramMb: SystemInfo.totalRamMb)),
      ollamaRunning: ollama.isNotEmpty,
      modelBytes: choice.provider.id == 'ollama' ? chat[choice.model] ?? 0 : 0,
    );
  }
}

Future<String?> keyFor(SettingsService settings, LlmProvider provider) async =>
    provider.keyName == null ? null : await settings.getKey(provider.keyName!);

/// Ask before Auto sends text to a cloud provider for the first time. True to
/// go ahead; always true for anything on this computer or chosen by name.
Future<bool> confirmCloud(BuildContext context, SettingsService settings,
    LlmProvider provider) async {
  if (!provider.isCloud ||
      settings.providerId != kAutoProvider ||
      settings.autoMayUse(provider.id)) {
    return true;
  }
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Use ${provider.name}?'),
      content: Text(
        'No AI is running on this computer, so Auto wants to use '
        '${provider.name}. The text it needs from your book will be sent to '
        'them over the internet.\n\nYou will only be asked once.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text('Use ${provider.name}'),
        ),
      ],
    ),
  );
  if (yes != true) return false;
  await settings.setAutoMayUse(provider.id);
  return true;
}
