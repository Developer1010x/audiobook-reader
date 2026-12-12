import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/speech/kokoro_tts.dart';
import 'package:audiobook_reader/services/speech/neural_speech.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:audiobook_reader/services/speech/voice_installer.dart';
import 'package:audiobook_reader/ui/reader/reader_dialogs.dart';
import 'package:flutter/material.dart';

/// The read-aloud voice: choose a narrator, or download the natural one.
class VoiceTile extends StatefulWidget {
  const VoiceTile({super.key, required this.settings});

  final SettingsService settings;

  @override
  State<VoiceTile> createState() => _VoiceTileState();
}

class _VoiceTileState extends State<VoiceTile> {
  final _sample = TtsService();

  @override
  void dispose() {
    _sample.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final current = NeuralSpeech.resolve(widget.settings.voice);
    final chosen = await showVoiceDialog(context,
        voices: NeuralSpeech.voices, current: current);
    if (chosen == null) return;
    await widget.settings.setVoice(chosen);
    if (!mounted) return;
    setState(() {});
    // Hearing it is the only way to know whether it is the right one.
    _sample.voice = chosen;
    await _sample.speak('This is how your books will sound.');
  }

  @override
  Widget build(BuildContext context) {
    final installer = VoiceInstaller.instance;
    return ListenableBuilder(
      listenable: installer,
      builder: (context, _) => Column(
        children: [
          if (NeuralSpeech.isAvailable)
            ListTile(
              leading: const Icon(Icons.graphic_eq),
              title: const Text('Voice'),
              subtitle: Text(
                describeVoice(NeuralSpeech.resolve(widget.settings.voice)),
                style: const TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _choose,
            ),
          if (!KokoroTts.isInstalled)
            ListTile(
              leading: const Icon(Icons.auto_awesome),
              title: const Text('Get the natural voice'),
              subtitle: installer.isRunning
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(installer.stage ?? ''),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: installer.progress),
                      ],
                    )
                  : Text(
                      installer.error ??
                          'Ten narrators that sound like people. One '
                              '${VoiceInstaller.sizeLabel} download, then it '
                              'runs on this computer with no internet.',
                      style: TextStyle(
                        fontSize: 12,
                        color: installer.error == null
                            ? null
                            : Theme.of(context).colorScheme.error,
                      ),
                    ),
              trailing: installer.isRunning
                  ? TextButton(
                      onPressed: installer.cancel, child: const Text('Cancel'))
                  : FilledButton.tonal(
                      onPressed: installer.install,
                      child: Text(installer.error == null ? 'Get' : 'Retry')),
            ),
        ],
      ),
    );
  }
}
