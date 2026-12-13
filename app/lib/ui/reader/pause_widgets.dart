import 'package:audiobook_reader/services/playback/pause_controller.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:flutter/material.dart';

String _clock(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// Floats over the page while the voice is paused.
class PausedBar extends StatelessWidget {
  const PausedBar({
    super.key,
    required this.pause,
    required this.page,
    required this.onResume,
    required this.onBack,
    required this.onForward,
    required this.onBookmark,
    required this.onOptions,
  });

  final PauseController pause;
  final int page;
  final VoidCallback onResume;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onBookmark;
  final VoidCallback onOptions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(28),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Only the clock listens, so the page is not rebuilt each second.
            Flexible(
              child: ListenableBuilder(
                listenable: pause,
                builder: (context, _) {
                  final left = pause.resumesIn;
                  return Text(
                    left == null
                        ? 'Paused ${_clock(pause.elapsed)} · page $page'
                        : 'Resuming in ${_clock(left)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge,
                  );
                },
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.skip_previous),
              tooltip: 'Back one sentence',
              onPressed: onBack,
            ),
            IconButton(
              icon: const Icon(Icons.skip_next),
              tooltip: 'Forward one sentence',
              onPressed: onForward,
            ),
            IconButton(
              icon: const Icon(Icons.bookmark_add_outlined),
              tooltip: 'Bookmark this page',
              onPressed: onBookmark,
            ),
            IconButton(
              icon: const Icon(Icons.more_time),
              tooltip: 'Pause options',
              onPressed: onOptions,
            ),
            FilledButton.icon(
              icon: const Icon(Icons.play_arrow, size: 18),
              label: const Text('Resume'),
              onPressed: onResume,
            ),
          ],
        ),
      ),
    );
  }
}

/// Everything pause can do, and how it behaves.
class PauseSheet extends StatefulWidget {
  const PauseSheet({
    super.key,
    required this.pause,
    required this.settings,
    required this.isSpeaking,
    required this.tracksSentences,
    required this.onPauseFor,
    required this.onPauseAt,
    required this.onRestartPage,
  });

  final PauseController pause;
  final SettingsService settings;
  final bool isSpeaking;

  /// Whether this voice says where it is, sentence by sentence.
  final bool tracksSentences;

  final ValueChanged<Duration> onPauseFor;
  final ValueChanged<PauseAt> onPauseAt;
  final VoidCallback onRestartPage;

  @override
  State<PauseSheet> createState() => _PauseSheetState();
}

class _PauseSheetState extends State<PauseSheet> {
  static const _lengths = [
    (Duration(seconds: 30), '30 seconds'),
    (Duration(minutes: 1), '1 minute'),
    (Duration(minutes: 5), '5 minutes'),
    (Duration(minutes: 10), '10 minutes'),
    (Duration(minutes: 30), '30 minutes'),
  ];

  void _do(VoidCallback action) {
    Navigator.pop(context);
    action();
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
        child: Semantics(
          header: true,
          child: Text(text, style: Theme.of(context).textTheme.labelLarge),
        ),
      );

  Widget _switch(String title, String hint, bool value,
          Future<void> Function(bool) save) =>
      SwitchListTile(
        dense: true,
        title: Text(title),
        subtitle: Text(hint),
        value: value,
        onChanged: (v) async {
          await save(v);
          if (mounted) setState(() {});
        },
      );

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final pause = widget.pause;
    final canPauseFor = widget.isSpeaking || pause.isPaused;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          _heading('Pause for a while, then carry on'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (length, label) in _lengths)
                  ActionChip(
                    label: Text(label),
                    onPressed: !canPauseFor
                        ? null
                        : () => _do(() => widget.onPauseFor(length)),
                  ),
                if (pause.resumesIn != null)
                  ActionChip(
                    avatar: const Icon(Icons.close, size: 16),
                    label: const Text('Stay paused'),
                    onPressed: () => _do(pause.cancelAutoResume),
                  ),
              ],
            ),
          ),
          _heading('Pause later'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilterChip(
                  label: const Text('After this sentence'),
                  selected: pause.pending == PauseAt.sentence,
                  onSelected: widget.isSpeaking && widget.tracksSentences
                      ? (_) => _do(() => widget.onPauseAt(PauseAt.sentence))
                      : null,
                ),
                FilterChip(
                  label: const Text('At the end of this page'),
                  selected: pause.pending == PauseAt.page,
                  onSelected: widget.isSpeaking
                      ? (_) => _do(() => widget.onPauseAt(PauseAt.page))
                      : null,
                ),
                ActionChip(
                  avatar: const Icon(Icons.replay, size: 16),
                  label: const Text('Restart this page'),
                  onPressed: () => _do(widget.onRestartPage),
                ),
              ],
            ),
          ),
          _heading('When it resumes, go back'),
          RadioGroup<PauseRewind>(
            groupValue: settings.pauseRewind,
            onChanged: (v) async {
              if (v == null) return;
              await settings.setPauseRewind(v);
              if (mounted) setState(() {});
            },
            child: Column(
              children: [
                for (final r in PauseRewind.values)
                  RadioListTile<PauseRewind>(
                    dense: true,
                    value: r,
                    title: Text(r.label),
                    subtitle: Text(r.hint),
                  ),
              ],
            ),
          ),
          _heading('Pause by itself'),
          _switch('While I write a note', 'Carries on once the note is closed',
              settings.pauseForNotes, settings.setPauseForNotes),
          _switch('When the window is hidden', 'Carries on when it is back',
              settings.pauseWhenHidden, settings.setPauseWhenHidden),
          _switch('Stop background music too', 'Whenever the voice pauses',
              settings.pauseStopsMusic, settings.setPauseStopsMusic),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}
