import 'package:flutter/material.dart';

/// A slide on screen: its text in a 16:9 frame, with the speaker notes
/// beneath it on request.
///
/// A deck shown as flowing prose loses the one thing that makes it a deck —
/// the slide as a unit, title on top. The frame keeps that, while the text
/// inside stays the reader's own selectable, tap-to-read text.
class SlideView extends StatelessWidget {
  const SlideView({
    super.key,
    required this.child,
    required this.isEmpty,
    required this.night,
    this.notes,
    this.showNotes = false,
    this.onToggleNotes,
  });

  /// The slide's text, laid out by the reader.
  final Widget child;

  /// No text on the slide at all — usually a picture or a chart.
  final bool isEmpty;
  final bool night;

  final String? notes;
  final bool showNotes;
  final VoidCallback? onToggleNotes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final notes = this.notes;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A minimum, not a fixed size: a dense slide grows rather than
        // clipping its last bullets.
        LayoutBuilder(
          builder: (context, box) => ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxWidth * 9 / 16),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: night
                    ? const Color(0xFF1B1B21)
                    : scheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(36, 32, 36, 32),
                child: isEmpty
                    ? Center(
                        child: Text(
                          'No text on this slide.',
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: scheme.outline),
                        ),
                      )
                    : child,
              ),
            ),
          ),
        ),
        if (notes != null) ...[
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: onToggleNotes,
              icon: Icon(
                showNotes ? Icons.expand_less : Icons.speaker_notes_outlined,
                size: 18,
              ),
              label: Text(
                  showNotes ? 'Hide speaker notes' : 'Show speaker notes'),
            ),
          ),
          if (showNotes)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: night
                    ? const Color(0xFF16161B)
                    : scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(10),
              ),
              child: SelectableText(
                notes,
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.5,
                  color: night ? const Color(0xFFB8B8BE) : null,
                ),
              ),
            ),
        ],
      ],
    );
  }
}
