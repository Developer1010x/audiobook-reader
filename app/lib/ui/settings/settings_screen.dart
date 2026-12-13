import 'dart:async';

import 'package:audiobook_reader/core/app_version.dart';
import 'package:audiobook_reader/core/system_info.dart';
import 'package:audiobook_reader/services/document/ocr_service.dart';
import 'package:audiobook_reader/services/library/cover_service.dart';
import 'package:audiobook_reader/services/llm/auto_select.dart';
import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/provider_registry.dart';
import 'package:audiobook_reader/services/llm/providers/ollama_provider.dart';
import 'package:audiobook_reader/services/llm/providers/openai_compatible_provider.dart';
import 'package:audiobook_reader/services/llm/summary_cache.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/theme_controller.dart';
import 'package:audiobook_reader/services/rag/meaning_index.dart';
import 'package:audiobook_reader/services/updates/updater.dart';
import 'package:audiobook_reader/ui/assist/ai_setup.dart';
import 'package:audiobook_reader/ui/settings/model_manager_sheet.dart';
import 'package:audiobook_reader/ui/settings/update_dialog.dart';
import 'package:audiobook_reader/ui/settings/voice_tile.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

class SettingsScreen extends StatefulWidget {
  final SettingsService settings;
  final ThemeController theme;
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.theme,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final Map<String, bool> _hasKey = {};

  @override
  void initState() {
    super.initState();
    _refreshKeys();
    _findAuto();
  }

  Future<void> _refreshKeys() async {
    for (final p in kProviders) {
      _hasKey[p.id] = await widget.settings.hasKey(p.keyName);
    }
    if (mounted) setState(() {});
  }

  Future<void> _editPronunciations() async {
    final controller =
        TextEditingController(text: widget.settings.pronunciationsText);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pronunciations'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'One per line: word = how to say it. Whole words, any case. '
                'Takes effect the next time a book is opened.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                minLines: 6,
                maxLines: 12,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'Hermione = her-my-oh-nee\nSQL = sequel',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await widget.settings.setPronunciationsText(controller.text);
      if (mounted) setState(() {});
    }
    controller.dispose();
  }

  Future<void> _editKey(LlmProvider provider) async {
    final controller = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${provider.name} API key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Stored in this device\'s secure store (Keychain / Keystore / '
              'libsecret) — never in a file and never in the repo.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              obscureText: true,
              decoration: InputDecoration(
                labelText: provider.keyName,
                border: const OutlineInputBorder(),
                helperText: provider.keyUrl,
                helperMaxLines: 2,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          if (_hasKey[provider.id] == true)
            TextButton(
              onPressed: () async {
                await widget.settings.setKey(provider.keyName!, '');
                if (context.mounted) Navigator.pop(context, true);
              },
              child: const Text('Remove'),
            ),
          FilledButton(
            onPressed: () async {
              await widget.settings.setKey(provider.keyName!, controller.text);
              if (context.mounted) Navigator.pop(context, true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await _refreshKeys();
      await _findAuto();
    }
  }

  Future<void> _editServer() async {
    final field = TextEditingController(text: LocalServerProvider.address);
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your own AI server'),
        content: TextField(
          controller: field,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Address',
            border: OutlineInputBorder(),
            helperText: 'LM Studio, llama.cpp, Jan, vLLM or anything else that '
                'speaks OpenAI\'s protocol. Usually ends in /v1.',
            helperMaxLines: 3,
          ),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, field.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (url == null) return;
    final clean = url.trim().replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(clean);
    if (uri == null || !uri.isScheme('http') && !uri.isScheme('https') || uri.host.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('That is not an address. Try http://localhost:1234/v1')));
      return;
    }
    LocalServerProvider.address = clean;
    await widget.settings.setLocalServerUrl(clean);
    if (mounted) setState(() {});
  }

  Future<void> _editModel(LlmProvider provider) async {
    final current =
        widget.settings.modelFor(provider.id) ?? provider.defaultModel;

    // What the provider itself lists is the truth; the hard-coded suggestions
    // are only a starting point.
    final installed = [
      for (final m
          in await provider.listModels(await keyFor(widget.settings, provider)))
        if (!Embedder.isEmbeddingModel(m)) m,
    ];
    final options = <String>{
      ...installed,
      ...provider.suggestedModels,
      current,
    }.toList();

    if (!mounted) return;
    final controller = TextEditingController(text: current);

    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${provider.name} model'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (installed.isNotEmpty || provider is OllamaProvider)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    installed.isEmpty
                        ? 'Ollama is not reachable — showing suggestions only.'
                        : '${installed.length} available.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              Flexible(
                child: RadioGroup<String>(
                  groupValue: current,
                  onChanged: (v) => Navigator.pop(context, v),
                  child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final m in options)
                      RadioListTile<String>(
                        value: m,
                        dense: true,
                        title: Text(m, style: const TextStyle(fontSize: 13)),
                        subtitle: installed.contains(m)
                            ? const Text('available',
                                style: TextStyle(fontSize: 10))
                            : null,
                      ),
                  ],
                ),
                ),
              ),
              const Divider(),
              TextField(
                controller: controller,
                decoration: const InputDecoration(
                  labelText: 'Or type any model name',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (v) => Navigator.pop(context, v.trim()),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Use this'),
          ),
        ],
      ),
    );
    if (chosen == null || chosen.isEmpty) return;
    await widget.settings.setModelFor(provider.id, chosen);
    if (mounted) setState(() {});
  }

  /// The library location is always the user's choice — nothing about it is
  /// baked into the build.
  Future<void> _changeLibraryFolder() async {
    final path = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Choose your book library folder',
      initialDirectory: widget.settings.libraryPath,
    );
    if (path == null) return;
    await widget.settings.setLibraryPath(path);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Library folder set to $path')),
    );
  }

  Future<void> _clearCaches() async {
    await CoverService.clear();
    await OcrService.clear();
    await SummaryCache.clear();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Caches cleared')),
    );
  }

  void _openModelManager() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ModelManagerSheet(settings: widget.settings),
    ).then((_) {
      if (mounted) unawaited(_findAuto());
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = widget.settings.providerId;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Text('Appearance', style: theme.textTheme.titleMedium),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: SegmentedButton<ThemeMode>(
              segments: const [
                ButtonSegment(
                  value: ThemeMode.light,
                  icon: Icon(Icons.light_mode_outlined),
                  label: Text('Light'),
                ),
                ButtonSegment(
                  value: ThemeMode.system,
                  icon: Icon(Icons.brightness_auto_outlined),
                  label: Text('System'),
                ),
                ButtonSegment(
                  value: ThemeMode.dark,
                  icon: Icon(Icons.dark_mode_outlined),
                  label: Text('Dark'),
                ),
              ],
              selected: {widget.theme.mode},
              onSelectionChanged: (s) => widget.theme.setMode(s.first),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                for (final accent in AccentColour.values)
                  Tooltip(
                    message: accent.label,
                    child: Semantics(
                      button: true,
                      inMutuallyExclusiveGroup: true,
                      selected: widget.theme.accent == accent,
                      child: InkWell(
                        onTap: () => widget.theme.setAccent(accent),
                        borderRadius: BorderRadius.circular(22),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: accent.seed,
                            shape: BoxShape.circle,
                            border: widget.theme.accent == accent
                                ? Border.all(
                                    color: theme.colorScheme.onSurface, width: 2.5)
                                : null,
                          ),
                          child: widget.theme.accent == accent
                              ? const Icon(Icons.check,
                                  size: 16, color: Colors.white)
                              : null,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SwitchListTile(
            title: const Text('High contrast'),
            subtitle: const Text(
              'Stronger separation between surfaces and text.',
              style: TextStyle(fontSize: 12),
            ),
            value: widget.theme.highContrast,
            onChanged: (v) => widget.theme.setHighContrast(v),
          ),
          const Divider(height: 32),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: Text('AI provider', style: theme.textTheme.titleMedium),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Text(
              'Only used when you ask, from AI assist in any book. '
              'This machine has ${SystemInfo.ramLabel}.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.outline),
            ),
          ),
          RadioGroup<String>(
            groupValue: selected,
            onChanged: _selectProvider,
            child: Column(
              children: [
                RadioListTile<String>(
                  value: kAutoProvider,
                  title: const Text('Auto (recommended)'),
                  subtitle: Text(
                    _autoNow ??
                        'Uses AI on this computer when there is any. Otherwise '
                            'asks before using a cloud one you have a key for.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                _providerTile(providerById('ollama')),
                _group(
                  'Cloud AI',
                  _keysSaved == 0
                      ? 'Claude, OpenAI or Gemini, with your own key'
                      : '$_keysSaved key${_keysSaved == 1 ? '' : 's'} saved',
                  _mainCloud,
                  selected,
                  more: _group('More providers',
                      'Groq, OpenRouter, Together, Hugging Face', _otherCloud,
                      selected),
                ),
                _group(
                    'Advanced',
                    'Your own AI server: LM Studio, llama.cpp and others',
                    const ['local'],
                    selected),
              ],
            ),
          ),
          const Divider(height: 32),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Read-aloud', style: theme.textTheme.titleMedium),
          ),
          VoiceTile(settings: widget.settings),
          ListTile(
            leading: const Icon(Icons.record_voice_over_outlined),
            title: const Text('Pronunciations'),
            subtitle: Text(
              switch (widget.settings.pronunciations.length) {
                0 => 'Fix names and terms the voice gets wrong',
                1 => '1 word',
                final n => '$n words',
              },
              style: const TextStyle(fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _editPronunciations,
          ),
          SwitchListTile(
            title: const Text('Highlight each word as it is spoken'),
            subtitle: const Text(
              'A stronger mark on the word inside the sentence. Turn off if '
              'it distracts you; the sentence is still highlighted.',
              style: TextStyle(fontSize: 12),
            ),
            value: widget.settings.wordHighlight,
            onChanged: (v) async {
              await widget.settings.setWordHighlight(v);
              if (mounted) setState(() {});
            },
          ),
          const Divider(height: 32),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Updates', style: theme.textTheme.titleMedium),
          ),
          SwitchListTile(
            title: const Text('Check for updates automatically'),
            subtitle: const Text(
              'Once a day, asks GitHub which version is newest. Nothing about '
              'you or your books is sent.',
              style: TextStyle(fontSize: 12),
            ),
            value: widget.settings.updatesAuto,
            onChanged: (v) async {
              await widget.settings.setUpdatesAuto(v);
              if (mounted) setState(() {});
            },
          ),
          ListTile(
            leading: const Icon(Icons.system_update_alt),
            title: const Text('Check now'),
            subtitle: Text('This is Audier $appVersion',
                style: const TextStyle(fontSize: 12)),
            trailing: _checking
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : null,
            onTap: _checking ? null : _checkForUpdate,
          ),
          const Divider(height: 32),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Library', style: theme.textTheme.titleMedium),
          ),
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: const Text('Library folder'),
            subtitle: Text(
              widget.settings.libraryPath ?? 'Not set — tap to choose',
              style: const TextStyle(fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _changeLibraryFolder,
          ),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Clear caches'),
            subtitle: const Text(
              'Covers, recognised text and saved summaries. '
              'Bookmarks, notes and progress are kept.',
              style: TextStyle(fontSize: 12),
            ),
            onTap: _clearCaches,
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Licences'),
            onTap: () =>
                showLicensePage(context: context, applicationName: 'Audier'),
          ),
        ],
      ),
    );
  }

  Future<void> _selectProvider(String? id) async {
    if (id == null) return;
    await widget.settings.setProviderId(id);
    if (mounted) setState(() {});
    await _findAuto();
  }

  static const _mainCloud = ['anthropic', 'openai', 'gemini'];
  static const _otherCloud = ['groq', 'openrouter', 'together', 'huggingface'];

  /// A folded group of providers. Open from the start when it holds the one in
  /// use, so the choice is never hidden.
  Widget _group(String title, String subtitle, List<String> ids, String selected,
      {Widget? more}) {
    final holdsSelected = ids.contains(selected) ||
        (more != null && _otherCloud.contains(selected));
    return ExpansionTile(
      // Rebuilt open or closed when the choice moves in or out of it.
      key: PageStorageKey('ai-$title-$holdsSelected'),
      initiallyExpanded: holdsSelected,
      title: Text(title),
      subtitle: Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
      childrenPadding: const EdgeInsets.only(left: 8),
      children: [
        for (final id in ids) _providerTile(providerById(id)),
        ?more,
      ],
    );
  }

  int get _keysSaved => [
        for (final id in [..._mainCloud, ..._otherCloud])
          if (_hasKey[id] ?? false) id,
      ].length;

  bool _checking = false;

  Future<void> _checkForUpdate() async {
    setState(() => _checking = true);
    final release = await Updater().check();
    await widget.settings.setUpdatesCheckedAt(DateTime.now());
    if (!mounted) return;
    setState(() => _checking = false);
    if (release == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('You have the latest version, or GitHub could not be '
              'reached.')));
      return;
    }
    await showUpdateDialog(context, release);
  }

  /// What Auto would use right now, or null until known.
  String? _autoNow;

  /// What Ollama would really run, or why it would not, once known.
  String? _ollamaNow;

  Future<void> _findAuto() async {
    final setup = await AiSetup.find(widget.settings);
    final c = setup.choice;
    final installed = await OllamaProvider.installed();
    final local = chooseAi(
      'ollama',
      AiOptions(
        ollamaModels: {
          for (final m in installed.entries)
            if (!Embedder.isEmbeddingModel(m.key)) m.key: m.value,
        },
        serverModels: const [],
        keyed: const {},
        modelFor: widget.settings.modelFor,
        ramMb: SystemInfo.totalRamMb,
      ),
    );
    if (!mounted) return;
    _ollamaNow = installed.isEmpty
        ? 'Not running. Free and private once started.'
        : 'No API key needed · ${local.model}';
    setState(() => _autoNow = c.provider.isCloud
        ? 'Right now: ${c.provider.name}, because no AI is running on this '
            'computer.'
        : c.provider.id == 'ollama' && !setup.ollamaRunning
            ? 'Right now: nothing. Start Ollama for free, private answers, or '
                'add a key below.'
            : 'Right now: ${c.model}, on this computer.');
  }

  Widget _providerTile(LlmProvider p) {
    final theme = Theme.of(context);
    final available = p.isAvailableOnThisPlatform;
    final hasKey = _hasKey[p.id] ?? false;
    final model = widget.settings.modelFor(p.id) ?? p.defaultModel;

    return RadioListTile<String>(
      value: p.id,
      // Ollama on a phone has nothing to connect to, so it cannot be selected there.
      enabled: available,
      title: Text(p.id == 'ollama' ? 'On this computer (Ollama)' : p.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            !available
                ? 'Not available on this platform — needs a local daemon'
                : p is LocalServerProvider
                    ? LocalServerProvider.address
                : p is OllamaProvider && _ollamaNow != null
                    ? _ollamaNow!
                : p.keyName == null
                    ? 'No API key needed · $model'
                    : hasKey
                        ? 'Key saved · $model'
                        : 'No key yet · $model',
            style: theme.textTheme.bodySmall,
          ),
          if (available)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 8,
                children: [
                  if (p is LocalServerProvider)
                    OutlinedButton(
                      style: _tiny,
                      onPressed: _editServer,
                      child: const Text('Address'),
                    ),
                  if (p.keyName != null)
                    OutlinedButton(
                      style: _tiny,
                      onPressed: () => _editKey(p),
                      child: Text(hasKey ? 'Change key' : 'Add key'),
                    ),
                  OutlinedButton(
                    style: _tiny,
                    onPressed: p is OllamaProvider
                        ? _openModelManager
                        : () => _editModel(p),
                    child: Text(p is OllamaProvider ? 'Manage models' : 'Model'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static final _tiny = OutlinedButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    minimumSize: const Size(0, 32),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: const TextStyle(fontSize: 12),
  );
}
