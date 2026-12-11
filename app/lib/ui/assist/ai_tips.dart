import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/llm/ollama_manager.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/rag/meaning_index.dart';
import 'package:audiobook_reader/services/rag/reranker.dart';
import 'package:audiobook_reader/ui/assist/ai_setup.dart';
import 'package:audiobook_reader/ui/settings/model_manager_sheet.dart';
import 'package:flutter/material.dart';

/// What would make the answers better on this computer. Nothing when there is
/// nothing to do.
class AiTips extends StatefulWidget {
  const AiTips({
    super.key,
    required this.setup,
    required this.settings,
    required this.onChanged,
  });

  final AiSetup setup;
  final SettingsService settings;

  /// Something was installed; look again at what is available.
  final VoidCallback onChanged;

  @override
  State<AiTips> createState() => _AiTipsState();
}

class _AiTipsState extends State<AiTips> {
  CancellationToken? _pulling;
  double? _progress;
  String? _error;

  @override
  void dispose() {
    _pulling?.cancel();
    super.dispose();
  }

  Future<void> _getEmbedder() async {
    final token = CancellationToken();
    setState(() {
      _pulling = token;
      _error = null;
    });
    try {
      await OllamaManager.pull(Embedder.recommended, cancel: token,
          onProgress: (p) {
        if (mounted) setState(() => _progress = p.fraction);
      });
      if (mounted) widget.onChanged();
    } on Cancelled {
      // Closed, or stopped.
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _pulling = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final setup = widget.setup;
    final local = !setup.choice.provider.isCloud;
    final best = OllamaManager.recommended();
    return Column(
      children: [
        if (setup.ollamaRunning && setup.embedder == null)
          _tip(
            'Find passages by meaning',
            _error ??
                'A 274 MB download that lets questions match passages using '
                    'different words.',
            _pulling == null ? 'Get' : 'Stop',
            _pulling == null ? _getEmbedder : () => _pulling?.cancel(),
            busy: _pulling != null,
          ),
        if (local && setup.ollamaRunning && setup.modelBytes < _small)
          _tip(
            'Recommended: ${best.label}',
            'Your current model is small and gets facts wrong. This one suits '
                'this computer (${best.downloadGb} GB).',
            'See models',
            () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => ModelManagerSheet(settings: widget.settings),
            ).then((_) => widget.onChanged()),
          ),
      ],
    );
  }

  /// Where [Reranker] is fine but answers are not.
  static const _small = 3000000000;

  Widget _tip(String title, String text, String label, VoidCallback onPressed,
          {bool busy = false}) =>
      Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: ListTile(
          leading: const Icon(Icons.lightbulb_outline),
          title: Text(title),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text),
              if (busy) ...[
                const SizedBox(height: 6),
                LinearProgressIndicator(value: _progress),
              ],
            ],
          ),
          trailing: TextButton(onPressed: onPressed, child: Text(label)),
        ),
      );
}
