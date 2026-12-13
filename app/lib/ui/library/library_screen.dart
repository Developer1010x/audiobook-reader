import 'dart:async';

import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/models/library_node.dart';
import 'package:audiobook_reader/services/document/text_document.dart';
import 'package:audiobook_reader/services/library/library_service.dart';
import 'package:audiobook_reader/services/library/library_watcher.dart';
import 'package:audiobook_reader/services/library/recommender.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/stats_service.dart';
import 'package:audiobook_reader/services/preferences/theme_controller.dart';
import 'package:audiobook_reader/services/study/deck_store.dart';
import 'package:audiobook_reader/services/updates/updater.dart';
import 'package:audiobook_reader/ui/assist/read_next.dart';
import 'package:audiobook_reader/ui/library/book_tile.dart';
import 'package:audiobook_reader/ui/library/continue_listening.dart';
import 'package:audiobook_reader/ui/library/library_tiles.dart';
import 'package:audiobook_reader/ui/library/reading_stats.dart';
import 'package:audiobook_reader/ui/reader/pdf_reader_screen.dart';
import 'package:audiobook_reader/ui/reader/text_reader_screen.dart';
import 'package:audiobook_reader/ui/settings/settings_screen.dart';
import 'package:audiobook_reader/ui/settings/update_dialog.dart';
import 'package:audiobook_reader/ui/study/study_screen.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

enum LibrarySort {
  title('Title'),
  recent('Recently opened'),
  size('Size');

  const LibrarySort(this.label);
  final String label;
}

/// The folder holding [bookPath], relative to the library [root].
///
/// Through `path` rather than string slicing on '/', which threw on Windows,
/// where the separator never occurs. [context] is for tests.
String relativeFolderLabel(String bookPath, String root, {p.Context? context}) {
  final paths = context ?? p.context;
  final relative = paths.relative(paths.dirname(bookPath), from: root);
  return relative == '.' ? 'Library' : relative;
}

class LibraryScreen extends StatefulWidget {
  final SettingsService settings;
  final StatsService stats;
  final ThemeController theme;
  const LibraryScreen({
    super.key,
    required this.settings,
    required this.stats,
    required this.theme,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<Book> _all = [];
  LibraryFolder? _root;
  final List<LibraryFolder> _stack = [];

  String _query = '';
  final _searchField = TextEditingController();
  bool _loading = false;
  String? _error;
  bool _gridView = true;
  bool _favouritesOnly = false;
  LibrarySort _sort = LibrarySort.title;

  /// Suggestions from the local heuristic model. Recomputed after a scan and
  /// after returning from a book, since progress and notes will have moved.
  List<Recommendation> _suggestions = const [];

  LibraryFolder? get _current => _stack.isEmpty ? _root : _stack.last;
  bool get _searching => _query.trim().isNotEmpty;
  bool get _atRoot => _stack.isEmpty;

  LibraryWatcher? _watcher;

  /// Study cards: whether there are any, and how many are due today. Counted
  /// on load and on coming back to the library, not on every build, since it
  /// means reading the whole deck.
  bool _hasCards = false;
  int _cardsDue = 0;

  @override
  void initState() {
    super.initState();
    final path = widget.settings.libraryPath;
    if (path != null) _scan(path);
    unawaited(_lookForUpdate());
    unawaited(_countCards());
  }

  Future<void> _countCards() async {
    final deck = await DeckStore.load();
    if (!mounted) return;
    setState(() {
      _hasCards = deck.cards.isNotEmpty;
      _cardsDue = deck.dueCount();
    });
  }

  void _openStudy() => unawaited(Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const StudyScreen()),
      ).then((_) => _countCards()));

  /// At most once a day, and quietly: an update is offered, never forced.
  Future<void> _lookForUpdate() async {
    final s = widget.settings;
    final last = s.updatesCheckedAt;
    if (!s.updatesAuto ||
        (last != null && DateTime.now().difference(last).inHours < 20)) {
      return;
    }
    final release = await Updater().check();
    await s.setUpdatesCheckedAt(DateTime.now());
    if (release == null || !mounted) return;
    final version = '${release.version}';
    if (s.skippedVersion == version) return;
    final banner = ScaffoldMessenger.of(context);
    banner.showMaterialBanner(MaterialBanner(
      leading: const Icon(Icons.system_update_alt),
      content: Text('Audier $version is available.'),
      actions: [
        TextButton(
          onPressed: () {
            banner.hideCurrentMaterialBanner();
            unawaited(s.setSkippedVersion(version));
          },
          child: const Text('Skip this version'),
        ),
        TextButton(
          onPressed: banner.hideCurrentMaterialBanner,
          child: const Text('Later'),
        ),
        FilledButton(
          onPressed: () {
            banner.hideCurrentMaterialBanner();
            unawaited(showUpdateDialog(context, release));
          },
          child: const Text('Update'),
        ),
      ],
    ));
  }

  @override
  void dispose() {
    unawaited(_watcher?.close());
    _searchField.dispose();
    super.dispose();
  }

  /// Watch [path] for added or removed books, replacing any earlier watch.
  void _watch(String path) {
    if (_watcher?.root == path) return;
    unawaited(_watcher?.close());
    _watcher = LibraryWatcher(path, onChanged: () {
      if (mounted && !_loading) unawaited(_scan(path, quiet: true));
    });
    unawaited(_watcher!.start());
  }

  /// [quiet] is the watcher's rescan: no spinner, and the folder the user is
  /// browsing stays open, since nothing they did asked for the view to reset.
  Future<void> _scan(String path, {bool quiet = false}) async {
    setState(() {
      if (!quiet) _loading = true;
      _error = null;
    });
    try {
      final books = await LibraryService.scan(path);
      if (!mounted) return;
      setState(() {
        final open = [for (final f in _stack) f.path];
        _all = books;
        _root = LibraryFolder.build(books, path);
        _stack.clear();
        if (quiet) _stack.addAll(_reopen(_root!, open));
        _loading = false;
      });
      _watch(path);
      unawaited(_recompute());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  /// The folders along [paths] in the rebuilt tree, stopping at the first one
  /// that no longer exists (its last book was removed).
  static List<LibraryFolder> _reopen(LibraryFolder root, List<String> paths) {
    final found = <LibraryFolder>[];
    var current = root;
    for (final path in paths) {
      final next = current.folders.where((f) => f.path == path).firstOrNull;
      if (next == null) break;
      found.add(next);
      current = next;
    }
    return found;
  }

  Future<void> _pickFolder() async {
    final path = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Choose your book library folder',
    );
    if (path == null) return;
    await widget.settings.setLibraryPath(path);
    await _scan(path);
  }

  void _open(Book book, {bool listen = false}) {
    widget.settings.markOpened(book.id);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TextDocument.handles(book.ext)
            ? TextReaderScreen(
                book: book,
                settings: widget.settings,
                stats: widget.stats,
                readNext: _readNext(book),
                autoPlay: listen)
            : PdfReaderScreen(
                book: book,
                settings: widget.settings,
                stats: widget.stats,
                readNext: _readNext(book),
                autoPlay: listen),
      ),
      // Progress, bookmarks and study cards may have changed while reading.
    ).then((_) {
      if (!mounted) return;
      setState(() {});
      unawaited(_countCards());
    });
  }

  ReadNext _readNext(Book book) => ReadNext(
        find: () async {
          // As if this one had just been opened, whatever else has been read:
          // the question is what goes with *this* book.
          final found = await Recommender.suggest(_tasteFrom([
            book.id,
            ...widget.settings.recentBooks.where((id) => id != book.id),
          ], limit: 5));
          final byId = {for (final b in _all) b.id: b};
          return [
            for (final r in found)
              if (r.bookId != book.id && byId[r.bookId] != null)
                (byId[r.bookId]!, r.reason.label),
          ].take(4).toList();
        },
        open: (next) {
          if (!mounted) return;
          // Back to the library first, so a chain of books does not pile up.
          Navigator.of(context).popUntil((route) => route.isFirst);
          _open(next);
        },
      );

  RecommenderInput _tasteFrom(List<String> recent, {int limit = 8}) =>
      buildRecommenderInput(
        books: _all,
        limit: limit,
        recentIds: recent,
        favouriteIds: widget.settings.favourites,
        progressOf: (id) {
          final page = widget.settings.lastPage(id);
          final total = widget.settings.pageCount(id);
          if (page == null || total == null || total <= 0) return 0;
          return (page / total).clamp(0.0, 1.0);
        },
        typeOf: (id) =>
            (widget.settings.typeOverride(id) ??
                    widget.settings.cachedClassification(id))
                ?.name,
        annotationsOf: widget.settings.annotationCount,
      );

  /// Re-run the recommender. Never blocks the UI: the model runs off-thread on
  /// a real library, and a failure here should cost a shelf, not the screen.
  Future<void> _recompute() async {
    if (_all.isEmpty) return;
    try {
      final out =
          await Recommender.suggest(_tasteFrom(widget.settings.recentBooks));
      if (mounted) setState(() => _suggestions = out);
    } catch (_) {
      // A missing shelf is better than a broken library screen.
    }
  }

  Future<void> _toggleFavourite(Book book) async {
    await widget.settings.toggleFavourite(book.id);
    if (mounted) setState(() {});
  }

  /// Books actually started, most recently opened first — the fastest route
  /// back to what you were reading.
  List<Book> get _continueReading {
    final byId = {for (final b in _all) b.id: b};
    return widget.settings.recentBooks
        .map((id) => byId[id])
        .whereType<Book>()
        .where((b) => (widget.settings.lastPage(b.id) ?? 1) > 1)
        .toList();
  }

  List<Book> _sorted(List<Book> books) {
    final list = books.toList();
    switch (_sort) {
      case LibrarySort.title:
        list.sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      case LibrarySort.size:
        list.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      case LibrarySort.recent:
        final order = widget.settings.recentBooks;
        int rank(Book b) {
          final i = order.indexOf(b.id);
          return i < 0 ? order.length : i; // never-opened sink to the bottom
        }

        list.sort((a, b) => rank(a).compareTo(rank(b)));
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _atRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _stack.removeLast());
      },
      child: Scaffold(
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : CustomScrollView(slivers: [_appBar(), ..._content()]),
      ),
    );
  }

  Widget _appBar() {
    final theme = Theme.of(context);
    return SliverAppBar(
      floating: true,
      snap: true,
      titleSpacing: _atRoot ? 20 : 4,
      leading: _atRoot
          ? null
          : IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: 'Back',
              onPressed: () => setState(() => _stack.removeLast()),
            ),
      title: Text(_atRoot ? 'Library' : _stack.last.name),
      actions: [
        if (_hasCards)
          IconButton(
            icon: Badge(
              isLabelVisible: _cardsDue > 0,
              label: Text('$_cardsDue'),
              backgroundColor: theme.colorScheme.primary,
              textColor: theme.colorScheme.onPrimary,
              child: const Icon(Icons.style_outlined),
            ),
            tooltip: _cardsDue > 0
                ? 'Study: $_cardsDue card${_cardsDue == 1 ? '' : 's'} due'
                : 'Study: nothing due',
            onPressed: _openStudy,
          ),
        if (_all.isNotEmpty) ...[
          IconButton(
            icon: Icon(_favouritesOnly ? Icons.star : Icons.star_border),
            tooltip: _favouritesOnly ? 'Showing favourites' : 'Favourites only',
            isSelected: _favouritesOnly,
            onPressed: () => setState(() => _favouritesOnly = !_favouritesOnly),
          ),
          IconButton(
            icon: Icon(_gridView ? Icons.view_list : Icons.grid_view),
            tooltip: _gridView ? 'List view' : 'Grid view',
            onPressed: () => setState(() => _gridView = !_gridView),
          ),
          PopupMenuButton<LibrarySort>(
            icon: const Icon(Icons.sort),
            tooltip: 'Sort by ${_sort.label}',
            initialValue: _sort,
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (context) => [
              for (final s in LibrarySort.values)
                PopupMenuItem(value: s, child: Text(s.label)),
            ],
          ),
        ],
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert),
          tooltip: 'More options',
          onSelected: (value) {
            switch (value) {
              case 'rescan':
                final path = widget.settings.libraryPath;
                if (path != null) _scan(path);
              case 'folder':
                _pickFolder();
              case 'settings':
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SettingsScreen(
                      settings: widget.settings,
                      theme: widget.theme,
                    ),
                  ),
                ).then((_) {
                  if (!mounted) return;
                  setState(() {});
                  // The folder can be changed in there, and nothing else would
                  // notice: the old library would stay on screen.
                  final path = widget.settings.libraryPath;
                  if (path != null && path != _root?.path) _scan(path);
                });
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'rescan', child: Text('Rescan library')),
            PopupMenuItem(value: 'folder', child: Text('Change folder')),
            PopupMenuItem(value: 'settings', child: Text('Settings')),
          ],
        ),
      ],
      bottom: _all.isEmpty
          ? null
          : PreferredSize(
              preferredSize: Size.fromHeight(_atRoot ? 60 : 90),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: SearchBar(
                      controller: _searchField,
                      hintText: 'Search all ${_all.length} books',
                      leading: const Icon(Icons.search),
                      elevation: const WidgetStatePropertyAll(0),
                      trailing: [
                        if (_searching)
                          IconButton(
                            icon: const Icon(Icons.close),
                            tooltip: 'Clear search',
                            // The field keeps its own text, so clearing only
                            // the query left the old words in the box.
                            onPressed: () {
                              _searchField.clear();
                              setState(() => _query = '');
                            },
                          ),
                      ],
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                  if (!_atRoot) _breadcrumbs(theme),
                ],
              ),
            ),
    );
  }

  Widget _breadcrumbs(ThemeData theme) => SizedBox(
        height: 30,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          children: [
            _crumb('Library', () => setState(() => _stack.clear())),
            for (var i = 0; i < _stack.length; i++) ...[
              Icon(Icons.chevron_right,
                  size: 16, color: theme.colorScheme.outline),
              _crumb(
                _stack[i].name,
                i == _stack.length - 1
                    ? null
                    : () => setState(
                        () => _stack.removeRange(i + 1, _stack.length)),
              ),
            ],
          ],
        ),
      );

  Widget _crumb(String label, VoidCallback? onTap) {
    final theme = Theme.of(context);
    return Center(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: onTap == null
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.primary,
              fontWeight: onTap == null ? FontWeight.w600 : null,
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content() {
    if (_error != null) {
      return [
        _emptySliver(Icons.error_outline, 'Could not read that folder', _error!,
            'Choose another folder', _pickFolder),
      ];
    }
    if (widget.settings.libraryPath == null) {
      return [
        _emptySliver(
          Icons.local_library_outlined,
          'Point the app at your books',
          'Your library stays where it is — the app only reads it, and never '
              'copies or uploads a book.',
          'Choose library folder',
          _pickFolder,
        ),
      ];
    }

    // Search spans the whole library, not the current folder: when hunting a
    // title you rarely remember which folder it is filed under.
    if (_searching) {
      final results = _filtered(LibraryService.search(_all, _query));
      if (results.isEmpty) {
        return [
          _emptySliver(Icons.search_off, 'No match for "$_query"',
              'Search covers all ${_all.length} books.', null, null),
        ];
      }
      return [
        _sectionHeader(
            '${results.length} result${results.length == 1 ? '' : 's'}'),
        _booksSliver(results, showPath: true),
      ];
    }

    final current = _current;
    if (current == null) return [const SliverToBoxAdapter()];

    final books = _filtered(current.books);
    final folders = _favouritesOnly ? <LibraryFolder>[] : current.folders;

    if (folders.isEmpty && books.isEmpty) {
      return [
        _emptySliver(
          _favouritesOnly ? Icons.star_border : Icons.folder_off_outlined,
          _favouritesOnly ? 'No favourites here' : 'Nothing readable here',
          _favouritesOnly
              ? 'Star a book to keep it close at hand.'
              : 'No PDF, EPUB, txt or md files in this folder.',
          null,
          null,
        ),
      ];
    }

    final shelf = _atRoot && !_favouritesOnly ? _continueReading : const <Book>[];

    return [
      if (shelf.isNotEmpty)
        SliverToBoxAdapter(
          child: ContinueListening(
            book: shelf.first,
            settings: widget.settings,
            progress: _progressOf(shelf.first),
            where: _whereIn(shelf.first),
            onListen: () => _open(shelf.first, listen: true),
            onOpen: () => _open(shelf.first),
          ),
        ),
      if (_atRoot && !_favouritesOnly)
        SliverToBoxAdapter(child: ReadingStats(stats: widget.stats)),
      if (shelf.length > 1) ...[
        _sectionHeader('Continue reading'),
        _shelfSliver(shelf.skip(1).toList()),
      ],
      if (_atRoot && !_favouritesOnly && _suggestions.isNotEmpty) ...[
        _sectionHeader('Suggested for you'),
        _suggestionSliver(),
      ],
      if (folders.isNotEmpty) ...[
        if (shelf.isNotEmpty) _sectionHeader('Folders'),
        _foldersSliver(folders),
      ],
      if (books.isNotEmpty) ...[
        if (folders.isNotEmpty || shelf.isNotEmpty) _sectionHeader('Books'),
        _booksSliver(books),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 32)),
    ];
  }

  List<Book> _filtered(List<Book> books) {
    final list = _favouritesOnly
        ? books.where((b) => widget.settings.isFavourite(b.id)).toList()
        : books;
    return _sorted(list);
  }

  Widget _sectionHeader(String title) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.outline),
            ),
          ),
        ),
      );

  Widget _shelfSliver(List<Book> books) => SliverToBoxAdapter(
        child: SizedBox(
          height: 196,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: books.length,
            separatorBuilder: (_, index) => const SizedBox(width: 14),
            itemBuilder: (context, i) => SizedBox(
              width: 98,
              child: BookPoster(
                book: books[i],
                settings: widget.settings,
                onTap: () => _open(books[i]),
                onToggleFavourite: () => _toggleFavourite(books[i]),
                subtitleOverride: _progressLabel(books[i]),
              ),
            ),
          ),
        ),
      );

  /// Suggestions from the local model, each captioned with why it is here.
  ///
  /// The caption is not decoration: an unexplained recommendation is one the
  /// user cannot judge, so they stop trusting the whole shelf.
  Widget _suggestionSliver() {
    final byId = {for (final b in _all) b.id: b};
    final picks = _suggestions
        .map((r) => (book: byId[r.bookId], reason: r.reason))
        .where((e) => e.book != null)
        .toList();
    if (picks.isEmpty) return const SliverToBoxAdapter();

    return SliverToBoxAdapter(
      child: SizedBox(
        height: 208,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: picks.length,
          separatorBuilder: (_, index) => const SizedBox(width: 14),
          itemBuilder: (context, i) => SizedBox(
            width: 98,
            child: BookPoster(
              book: picks[i].book!,
              settings: widget.settings,
              onTap: () => _open(picks[i].book!),
              onToggleFavourite: () => _toggleFavourite(picks[i].book!),
              subtitleOverride: picks[i].reason.label,
            ),
          ),
        ),
      ),
    );
  }

  double _progressOf(Book book) {
    final page = widget.settings.lastPage(book.id) ?? 0;
    final total = widget.settings.pageCount(book.id) ?? 0;
    return total <= 0 ? 0 : (page / total).clamp(0.0, 1.0);
  }

  String? _whereIn(Book book) {
    final page = widget.settings.lastPage(book.id);
    final total = widget.settings.pageCount(book.id);
    if (page == null) return null;
    return total == null || total == 0 ? 'Page $page' : 'Page $page of $total';
  }

  String? _progressLabel(Book book) {
    final page = widget.settings.lastPage(book.id);
    final total = widget.settings.pageCount(book.id);
    if (page == null) return null;
    if (total == null || total == 0) return 'p.$page';
    return '${((page / total) * 100).round()}% · p.$page';
  }

  Widget _foldersSliver(List<LibraryFolder> folders) => SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 260,
            mainAxisExtent: 66,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) => FolderCard(
              folder: folders[i],
              onTap: () => setState(() => _stack.add(folders[i])),
            ),
            childCount: folders.length,
          ),
        ),
      );

  Widget _booksSliver(List<Book> books, {bool showPath = false}) {
    if (!_gridView) {
      return SliverList.separated(
        itemCount: books.length,
        separatorBuilder: (_, index) => const Divider(height: 1, indent: 78),
        itemBuilder: (context, i) => BookRow(
          book: books[i],
          settings: widget.settings,
          onTap: () => _open(books[i]),
          onToggleFavourite: () => _toggleFavourite(books[i]),
          subtitle: showPath ? _relativeFolder(books[i]) : null,
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 132,
          // Cover (~4:3 tall) plus two label lines.
          mainAxisExtent: 216,
          crossAxisSpacing: 14,
          mainAxisSpacing: 18,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, i) => BookPoster(
            book: books[i],
            settings: widget.settings,
            onTap: () => _open(books[i]),
            onToggleFavourite: () => _toggleFavourite(books[i]),
            subtitleOverride: showPath ? _relativeFolder(books[i]) : null,
          ),
          childCount: books.length,
        ),
      ),
    );
  }

  String? _relativeFolder(Book book) {
    final root = widget.settings.libraryPath;
    if (root == null) return null;
    return relativeFolderLabel(book.path, root);
  }

  Widget _emptySliver(IconData icon, String title, String message,
          String? actionLabel, VoidCallback? onAction) =>
      // Centred in the space left, and free to grow past it: under large text
      // the message is taller than the window, and SliverFillRemaining measured
      // it at full width and cut the button off.
      SliverLayoutBuilder(
        builder: (context, constraints) => SliverToBoxAdapter(
          child: ConstrainedBox(
            constraints:
                BoxConstraints(minHeight: constraints.remainingPaintExtent),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon,
                          size: 44, color: Theme.of(context).colorScheme.outline),
                      const SizedBox(height: 16),
                      Text(title,
                          style: Theme.of(context).textTheme.titleMedium,
                          textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: Theme.of(context)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(color: Theme.of(context).colorScheme.outline),
                      ),
                      if (actionLabel != null) ...[
                        const SizedBox(height: 20),
                        FilledButton(onPressed: onAction, child: Text(actionLabel)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
