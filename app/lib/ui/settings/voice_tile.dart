import 'package:audiobook_reader/models/book_language.dart';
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
    final choice = await showVoiceDialog(context,
        voices: NeuralSpeech.voices, current: current);
    if (choice is! VoicePicked) return;
    final chosen = choice.voice;
    final language = NeuralSpeech.languageOf(chosen);
    await widget.settings.setVoice(chosen, language: language);
    if (!mounted) return;
    setState(() {});
    // Hearing it is the only way to know whether it is the right one, and an
    // English sentence would not tell much about a French narrator.
    _sample.voice = chosen;
    await _sample.speak(sampleSentence(language));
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
                          'Narrators that sound like people, in English, '
                              'Spanish, French, Italian, Portuguese, Hindi, '
                              'Japanese and Chinese. One '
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

/// What a narrator says when chosen, in the language it reads.
String sampleSentence(BookLanguage? language) => switch (language) {
      null || BookLanguage.english => 'This is how your books will sound.',
      BookLanguage.spanish => 'Así sonarán tus libros.',
      BookLanguage.french => 'Voici comment sonneront vos livres.',
      BookLanguage.italian => 'Ecco come suoneranno i tuoi libri.',
      BookLanguage.portuguese => 'É assim que seus livros vão soar.',
      BookLanguage.hindi => 'आपकी किताबें ऐसी सुनाई देंगी।',
      // Kana only: the engine has no kanji readings.
      BookLanguage.japanese => 'あなたの ほんは こんなふうに きこえます。',
      BookLanguage.chinese => '你的书听起来会是这样。',
    };
