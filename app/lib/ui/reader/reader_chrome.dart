import 'package:audiobook_reader/services/playback/pause_controller.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:audiobook_reader/ui/brand.dart';
import 'package:flutter/material.dart';

/// Behind a night-mode page, in both readers.
const kNightBackground = Color(0xFF101014);

/// The reader's body with Car Mode, when it is up, laid over the top.
///
/// The body slot grows by both bars on the way into Car Mode, so the page
/// relayouts once each way. That is the price of the overlay being the whole
/// screen: leaving either bar up would put a strip of ordinary reader chrome
/// along the edge of a driving surface.
class ReaderStack extends StatelessWidget {
  const ReaderStack({
    super.key,
    required this.child,
    required this.carOverlay,
    this.pausedBar,
  });

  final Widget child;

  /// Floats over the page rather than taking space from it: a bar that resized
  /// the viewer would make the page jump on every pause.
  final Widget? pausedBar;

  /// Null when Car Mode is closed.
  final Widget? carOverlay;

  @override
  Widget build(BuildContext context) {
    final covered = carOverlay != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Behind the overlay the reader is scenery. Painting over it is not
        // enough: a screen reader would still walk the whole page of book text
        // before reaching the six controls, and a tap landing in a safe-area
        // inset — where Car Mode's own hit-test layer stops — would fall
        // through to tap-to-read and restart the book somewhere else.
        ExcludeSemantics(
          excluding: covered,
          child: IgnorePointer(ignoring: covered, child: child),
        ),
        if (pausedBar != null && !covered)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Center(child: pausedBar),
          ),
        // A sibling of the reader's body, never a child of it: night mode wraps
        // the PDF in an inverting filter, and a driving UI rendered
        // photo-negative is worse than no driving UI.
        if (covered) Positioned.fill(child: carOverlay!),
      ],
    );
  }
}

/// Title and page line for the app bar.
class ReaderTitle extends StatelessWidget {
  const ReaderTitle({super.key, required this.title, this.position});

  final String title;

  /// "Page 3 of 90", or null until the book has loaded.
  final String? position;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium),
        if (position != null)
          Text(position!,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.outline)),
      ],
    );
  }
}

/// Play/pause, its options, stop, and the speed slider.
class ReaderTransport extends StatelessWidget {
  const ReaderTransport({
    super.key,
    required this.tts,
    required this.pause,
    required this.onPlayPause,
    required this.onStop,
    required this.onOptions,
    required this.onRate,
    this.available = true,
  });

  final TtsService tts;
  final PauseController pause;
  final VoidCallback onPlayPause;
  final VoidCallback onStop;
  final VoidCallback onOptions;
  final ValueChanged<double> onRate;
  final bool available;

  @override
  Widget build(BuildContext context) {
    final speaking = tts.isSpeaking;
    final paused = pause.isPaused;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onSecondaryTap: onOptions,
          onLongPress: onOptions,
          child: IconButton.filled(
            // Amber is the voice: this is the button that makes the book speak.
            style: IconButton.styleFrom(
              backgroundColor: Brand.voice,
              foregroundColor: Brand.onVoice,
            ),
            isSelected: paused,
            icon: tts.isPreparing && speaking
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(speaking ? Icons.pause : Icons.play_arrow),
            tooltip: !available
                ? 'No speech engine installed'
                : speaking
                    ? 'Pause (Space)'
                    : paused
                        ? 'Resume (Space)'
                        : 'Read this page aloud · ${TtsService.engineName}',
            onPressed: onPlayPause,
          ),
        ),
        IconButton(
          icon: Badge(
            isLabelVisible: pause.pending != PauseAt.none,
            smallSize: 8,
            child: const Icon(Icons.more_time, size: 20),
          ),
          tooltip: 'Pause options',
          onPressed: onOptions,
        ),
        IconButton(
          icon: const Icon(Icons.stop),
          tooltip: 'Stop and go back to the top of the page',
          onPressed: speaking || paused ? onStop : null,
        ),
        // The bar has a fixed height and no room to wrap, so on a narrow
        // window the least urgent control gives way. ↑ and ↓ still work.
        if (MediaQuery.sizeOf(context).width >= 780)
          SizedBox(
            width: 110,
            child: Slider(
              value: tts.rate,
              min: 0.1,
              max: 1.0,
              // The label is for screen readers; continuous sliders show no
              // value bubble, and this one should not start.
              label: 'Reading speed',
              showValueIndicator: ShowValueIndicator.never,
              semanticFormatterCallback: (v) => '${(v * 100).round()}%',
              onChanged: onRate,
            ),
          ),
      ],
    );
  }
}

/// Long-running work with no other visible cause, e.g. OCR on a scanned page.
class BusyBanner extends StatelessWidget {
  const BusyBanner(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colour = theme.colorScheme.onSecondaryContainer;
    return Material(
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: colour),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(message,
                  style: theme.textTheme.bodySmall?.copyWith(color: colour)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Inverts [child] when [night] is on.
///
/// The [GlobalKey] is the point: adding or removing the filter moves [child] to
/// a different place in the tree, which without it destroys and rebuilds the
/// PDF viewer — and a rebuilt viewer reopens at the page the book was opened
/// on, losing the reader's place on every toggle.
class NightFilter extends StatefulWidget {
  const NightFilter({super.key, required this.night, required this.child});

  final bool night;
  final Widget child;

  @override
  State<NightFilter> createState() => _NightFilterState();
}

class _NightFilterState extends State<NightFilter> {
  final _keep = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final kept = KeyedSubtree(key: _keep, child: widget.child);
    if (!widget.night) return kept;
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix([
        -1, 0, 0, 0, 255, //
        0, -1, 0, 0, 255, //
        0, 0, -1, 0, 255, //
        0, 0, 0, 1, 0, //
      ]),
      child: kept,
    );
  }
}
