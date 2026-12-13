import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/ui/assist/read_next.dart';
import 'package:audiobook_reader/ui/assist/summary_sheet.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

/// The book's table of contents, docked beside the page.
class OutlinePanel extends StatelessWidget {
  const OutlinePanel({
    super.key,
    required this.outline,
    required this.onSelect,
    required this.onClose,
  });

  final List<PdfOutlineNode> outline;
  final ValueChanged<PdfDest> onSelect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 280,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(
          right: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                Text('Contents', style: theme.textTheme.titleSmall),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  tooltip: 'Close contents',
                  onPressed: onClose,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                for (final node in outline) ..._tiles(node, 0, theme),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _tiles(PdfOutlineNode node, int depth, ThemeData theme) {
    final dest = node.dest;
    return [
      InkWell(
        onTap: dest == null ? null : () => onSelect(dest),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16.0 + depth * 14, 7, 12, 7),
          child: Text(
            node.title,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: depth == 0 ? FontWeight.w600 : FontWeight.normal,
              color: depth == 0
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
      for (final child in node.children) ..._tiles(child, depth + 1, theme),
    ];
  }
}

/// The docked assistant. Width is capped so the page never becomes a column.
class AssistPanel extends StatelessWidget {
  const AssistPanel({
    super.key,
    required this.book,
    required this.settings,
    required this.page,
    required this.pageCount,
    required this.onClose,
    required this.onGoToPage,
    this.readNext,
  });

  final ReadNext? readNext;

  final ValueChanged<int> onGoToPage;
  final Book book;
  final SettingsService settings;
  final int page;
  final int pageCount;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: (MediaQuery.sizeOf(context).width * 0.34).clamp(320.0, 520.0),
      child: Material(
        color: theme.colorScheme.surfaceContainerLow,
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text('AI assist', style: theme.textTheme.titleSmall),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Close',
                    onPressed: onClose,
                  ),
                ],
              ),
            ),
            Expanded(
              child: SummarySheet(
                book: book,
                settings: settings,
                initialPage: page,
                pageCount: pageCount,
                embedded: true,
                onGoToPage: onGoToPage,
                readNext: readNext,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The app bar while searching inside a PDF.
class PdfSearchBar extends StatelessWidget implements PreferredSizeWidget {
  const PdfSearchBar({
    super.key,
    required this.searcher,
    required this.field,
    required this.focus,
    required this.onClose,
  });

  final PdfTextSearcher? searcher;
  final TextEditingController field;
  final FocusNode focus;
  final VoidCallback onClose;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final matches = searcher?.matches.length ?? 0;
    final current = searcher?.currentIndex;
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        tooltip: 'Close search',
        onPressed: onClose,
      ),
      title: TextField(
        controller: field,
        focusNode: focus,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: 'Search in this book',
          border: InputBorder.none,
        ),
        onChanged: (v) => searcher?.startTextSearch(v, caseInsensitive: true),
        onSubmitted: (_) => searcher?.goToNextMatch(),
      ),
      actions: [
        if (field.text.isNotEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                matches == 0
                    ? 'none'
                    : '${current == null ? "–" : current + 1}/$matches',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        IconButton(
          icon: const Icon(Icons.keyboard_arrow_up),
          tooltip: 'Previous match',
          onPressed: matches == 0 ? null : () => searcher?.goToPrevMatch(),
        ),
        IconButton(
          icon: const Icon(Icons.keyboard_arrow_down),
          tooltip: 'Next match',
          onPressed: matches == 0 ? null : () => searcher?.goToNextMatch(),
        ),
      ],
    );
  }
}
