import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/ui/brand.dart';
import 'package:audiobook_reader/ui/library/book_tile.dart';
import 'package:flutter/material.dart';

/// The book you were in, first thing, with one button that goes straight back
/// to listening to it.
class ContinueListening extends StatelessWidget {
  const ContinueListening({
    super.key,
    required this.book,
    required this.settings,
    required this.progress,
    required this.where,
    required this.onListen,
    required this.onOpen,
  });

  final Book book;
  final SettingsService settings;

  /// 0..1 through the book.
  final double progress;

  /// Where you are, in words, or null when not known.
  final String? where;
  final VoidCallback onListen;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final type =
        settings.typeOverride(book.id) ?? settings.cachedClassification(book.id);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                BookCover(book: book, type: type, width: 104, height: 146, radius: 8),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Continue listening',
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 6),
                      Text(
                        book.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Brand.literata(
                            size: 28, weight: 600, height: 1.15, color: scheme.onSurface),
                      ),
                      if (where != null) ...[
                        const SizedBox(height: 6),
                        Text(where!,
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                      const SizedBox(height: 12),
                      // Its own node: merged into the card, it made the whole
                      // card announce itself as a progress bar.
                      Semantics(
                        container: true,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 5,
                            semanticsLabel: 'Listening progress',
                            color: theme.brightness == Brightness.dark
                                ? Brand.voiceDeep
                                : Brand.voiceOnPaper,
                            backgroundColor: scheme.surfaceContainerHighest,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: Brand.voice,
                              foregroundColor: Brand.onVoice,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 22, vertical: 14),
                              shape: const StadiumBorder(),
                            ),
                            onPressed: onListen,
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Listen'),
                          ),
                          TextButton(onPressed: onOpen, child: const Text('Open book')),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
