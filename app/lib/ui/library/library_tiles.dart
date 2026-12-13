import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/models/library_node.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/ui/library/book_tile.dart';
import 'package:flutter/material.dart';

class FolderCard extends StatelessWidget {
  final LibraryFolder folder;
  final VoidCallback onTap;
  const FolderCard({super.key, required this.folder, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(Icons.folder_rounded, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600)),
                    Text(
                        '${folder.totalBooks} book${folder.totalBooks == 1 ? '' : 's'}',
                        style: theme.textTheme.labelSmall
                            ?.copyWith(color: theme.colorScheme.outline)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class BookRow extends StatelessWidget {
  final Book book;
  final SettingsService settings;
  final VoidCallback onTap;
  final VoidCallback onToggleFavourite;
  final String? subtitle;

  const BookRow({
    super.key,
    required this.book,
    required this.settings,
    required this.onTap,
    required this.onToggleFavourite,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final type =
        settings.typeOverride(book.id) ?? settings.cachedClassification(book.id);
    final favourite = settings.isFavourite(book.id);

    return ListTile(
      onTap: onTap,
      leading:
          BookCover(book: book, type: type, width: 40, height: 54, radius: 5),
      title: Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        subtitle ??
            [
              if (type != null) type.label,
              book.ext.toUpperCase(),
              book.sizeLabel,
            ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall,
      ),
      trailing: IconButton(
        icon: Icon(favourite ? Icons.star : Icons.star_border,
            color: favourite ? Colors.amber : null),
        tooltip: favourite ? 'Remove from favourites' : 'Favourite',
        onPressed: onToggleFavourite,
      ),
    );
  }
}
