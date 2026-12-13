import 'dart:async';

import 'package:audiobook_reader/models/annotation.dart';
import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/document/chapter_index.dart';
import 'package:audiobook_reader/services/document/language_detector.dart';
import 'package:audiobook_reader/services/document/reading_page.dart';
import 'package:audiobook_reader/services/document/text_document.dart';
import 'package:audiobook_reader/services/library/classifier.dart';
import 'package:audiobook_reader/services/playback/media_player_service.dart';
import 'package:audiobook_reader/services/playback/pause_controller.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/stats_service.dart';
import 'package:audiobook_reader/services/preferences/theme_controller.dart';
import 'package:audiobook_reader/services/speech/audiobook_exporter.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:audiobook_reader/services/speech/word_timing.dart';
import 'package:audiobook_reader/ui/assist/read_next.dart';
import 'package:audiobook_reader/ui/assist/summary_sheet.dart';
import 'package:audiobook_reader/ui/brand.dart';
import 'package:audiobook_reader/ui/reader/export_sheet.dart';
import 'package:audiobook_reader/ui/reader/notes_sheet.dart';
import 'package:audiobook_reader/ui/reader/reader_actions.dart';
import 'package:audiobook_reader/ui/reader/reader_chrome.dart';
import 'package:audiobook_reader/ui/reader/reader_playback.dart';
import 'package:audiobook_reader/ui/reader/reader_shortcuts.dart';
import 'package:audiobook_reader/ui/reader/reading_page_view.dart';
import 'package:audiobook_reader/ui/reader/slide_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Reader for `.txt`, `.md`, `.epub` and office files; slides from `.pptx`
/// and `.odp` are laid out as slides.
///
/// These have no fixed page geometry, so unlike the PDF reader there is nothing
/// to render — the text is laid out by Flutter. That makes follow-along
/// highlighting *easier* than in the PDF: each sentence is a TextSpan, so the
/// spoken one can simply be styled, and tapping one starts reading there.
///
/// Every format draws through one renderer, [ReadingPageView]: Markdown is
/// rendered rather than shown as source, slides are laid out as title and
/// lines inside a [SlideView], and the rest is plain paragraphs. So sentence
/// and word highlighting, tap-to-read and saved highlights work the same in
/// all of them.
class TextReaderScreen extends StatefulWidget {
  final Book book;
  final SettingsService settings;
  final StatsService stats;
  final ReadNext? readNext;

  /// Start reading aloud as soon as the book is open.
  final bool autoPlay;

  /// The voice, for a test to stand in for; normally the screen makes its
  /// own, and either way it disposes of it.
  @visibleForTesting
  final TtsService? tts;

  const TextReaderScreen({
    super.key,
    required this.book,
    required this.settings,
    required this.stats,
    this.readNext,
    this.autoPlay = false,
    this.tts,
  });

  @override
  State<TextReaderScreen> createState() => _TextReaderScreenState();
}

class _TextReaderScreenState extends State<TextReaderScreen>
    with ReaderPlayback<TextReaderScreen>, ReaderActions<TextReaderScreen> {
  late final TtsService _tts;
  final _music = MediaPlayerService();
  final _scroll = ScrollController();

  TextDocument? _doc;
  String? _error;
  bool _loading = true;

  int _page = 1;

  /// The spoken sentence. A notifier, so that following the voice repaints
  /// only the page text: a `setState` per sentence rebuilt the whole screen,
  /// app bar and transport included, 424 widgets each time.
  final _active = ValueNotifier<int?>(null);
  int? get _activeSentence => _active.value;
  set _activeSentence(int? value) => _active.value = value;

  int _sentenceOffset = 0;

  /// The word being spoken, its segment already turned into a sentence index.
  /// A notifier rather than state: it changes several times a second, and
  /// only the page text needs to hear about it, not the whole screen.
  final _word = ValueNotifier<SpokenWord?>(null);
  double _fontSize = 17;
  late bool _night = widget.settings.nightMode;
  late double _width = widget.settings.readerWidth;
  late double _lineHeight = widget.settings.readerLineHeight;

  /// What the reader last selected, for the Highlight and Read from here
  /// menu entries.
  String _selected = '';

  /// Speaker notes shown under each slide. Off by default: the slide is what
  /// the audience sees, and the notes are a click away.
  bool _showNotes = false;

  /// First pages of the book's sections, for the "end of chapter" sleep ending.
  ChapterIndex _chapters = ChapterIndex.empty;

  /// The current page as rendered blocks and the sentences read aloud.
  ReadingPage _view = ReadingPage.plain('');

  /// One per sentence of [_view]; owned here and disposed on every re-split,
  /// since a recognizer leaked per page turn would accumulate.
  List<TapGestureRecognizer> _recognizers = const [];

  /// One per paintable block, so the spoken sentence can be found on screen
  /// and scrolled into view.
  final Map<int, GlobalKey> _blockKeys = {};

  List<ReadingSentence> get _sentences => _view.sentences;

  /// Auto-scroll can be turned off — it fights the user if they are reading
  /// ahead of the voice.
  bool _autoScroll = true;

  @override
  void initState() {
    super.initState();
    _tts = (widget.tts ?? TtsService())..addListener(_onTts);
    _tts.onSegment = (index) {
      if (!mounted) return;
      final active = index == null ? null : _sentenceOffset + index;
      // Before the setState, and only when non-null: stop() clears the
      // highlight by reporting null, and that must not clear the resume point.
      if (active != null) noteSpoken(active);
      _word.value = null;
      // Car Mode shows the sentence in its overlay, which is built with the
      // screen; otherwise only the paragraphs listening to [_active] need to change.
      if (inCarMode) {
        setState(() => _activeSentence = active);
      } else {
        _activeSentence = active;
      }
      if (active != null && _autoScroll) _scrollTo(active);
    };
    _tts.followWords = widget.settings.wordHighlight;
    _tts.onWord = (word) {
      if (!mounted) return;
      _word.value =
          SpokenWord(_sentenceOffset + word.segment, word.start, word.end);
    };
    _tts.onPageFinished = _autoAdvance;
    initPlayback();
    _load();
  }

  void _onTts() {
    // Every start, stop and pause passes through here, so this is the one place
    // the sleep countdown needs holding and releasing.
    syncSleepHold();
    setState(() {});
  }

  // ── the ReaderPlayback seam ──
  //
  // Car Mode and the sleep timer reach the book only through these. Car Mode
  // never constructs a TtsService: two instances in one process render Piper
  // chunks to byte-identical temp paths and eat each other's audio.

  @override
  TtsService get tts => _tts;

  @override
  SettingsService get settings => widget.settings;

  @override
  Book get book => widget.book;

  @override
  MediaPlayerService get music => _music;

  @override
  ChapterIndex get chapters => _chapters;

  @override
  String get bookTitle => widget.book.title;

  @override
  int get page => _page;

  @override
  int get pageCount => _doc?.pageCount ?? 0;

  @override
  int get sentenceCount => _sentences.length;

  @override
  String? get currentSentence {
    final index = _activeSentence;
    // Null rather than a guess: _splitSentences rebuilds this list on every page
    // turn, and an index into the old one would be a RangeError.
    if (index == null || index < 0 || index >= _sentences.length) return null;
    return _sentences[index].text;
  }

  @override
  bool get isBookmarkedHere =>
      widget.settings.isBookmarked(widget.book.id, _page);

  @override
  String? get busyMessage => _loading ? 'Opening ${widget.book.title}…' : null;

  @override
  void goToPage(int page) => _goToPage(page);

  @override
  Future<String> textOfPage(int page) async => _textOf(page, page);

  String _textOf(int start, int end) => [
        for (final page in _doc?.pages ?? const <TextPage>[])
          if (page.number >= start && page.number <= end) page.text,
      ].join('\n\n');

  /// What the AI reads: slides come with their speaker notes, which often
  /// carry the explanation the slide only hints at.
  String _aiTextOf(int start, int end) => [
        for (final page in _doc?.pages ?? const <TextPage>[])
          if (page.number >= start && page.number <= end) page.textWithNotes,
      ].join('\n\n');

  @override
  Future<void> speakAt(int pageNumber, int sentence,
      {required bool resume}) async {
    final doc = _doc;
    if (doc == null) return;
    final target = pageNumber.clamp(1, doc.pageCount);
    // _goToPage re-splits synchronously, so the new page's sentences are in
    // place by the time the index below is clamped against them.
    if (target != _page) _goToPage(target);
    if (_sentences.isEmpty) return;
    // A negative index counts back from the end of the page.
    final index = (sentence < 0 ? _sentences.length + sentence : sentence)
        .clamp(0, _sentences.length - 1);
    if (!resume) {
      // Skipping while paused moves the cursor and stays paused.
      _sentenceOffset = index;
      noteSpeechStart(target, index);
      setState(() => _activeSentence = index);
      return;
    }
    await _speakFrom(index);
  }

  Future<void> _load() async {
    try {
      final doc = await TextDocument.open(widget.book);
      if (!mounted) return;
      final resume = widget.settings.lastPage(widget.book.id) ?? 1;
      setState(() {
        _doc = doc;
        _loading = false;
        _page = resume.clamp(1, doc.pageCount);
        _chapters = ChapterIndex.fromTextChapters(doc.chapters, doc.pageCount);
      });
      unawaited(widget.settings.setPageCount(widget.book.id, doc.pageCount));
      unawaited(widget.settings.markOpened(widget.book.id));
      _resolveType();
      unawaited(resolveLanguage(
          () async => LanguageDetector.detect(_middleSample(doc))));
      _splitSentences();
      if (widget.autoPlay) unawaited(togglePlay());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  /// Classify from the middle of the book, matching the PDF path — front matter
  /// looks the same in every book.
  void _resolveType() {
    final doc = _doc;
    if (doc == null) return;
    final override = widget.settings.typeOverride(widget.book.id);
    if (override != null) {
      return;
    }
    final cached = widget.settings.cachedClassification(widget.book.id);
    if (cached != null) {
      return;
    }
    final result = BookClassifier.classify(_middleSample(doc));
    widget.settings.cacheClassification(widget.book.id, result.type);
  }

  static String _middleSample(TextDocument doc) => doc.pages
      .skip((doc.pageCount * 0.2).floor())
      .take(5)
      .map((p) => p.text)
      .join('\n');

  bool get _isMarkdown => widget.book.ext == 'md';

  /// The page as blocks: Markdown rendered, a slide as title and lines, and
  /// everything else as plain paragraphs.
  ReadingPage _layOut(TextPage? page) {
    final text = page?.text ?? '';
    if (_doc?.isSlides ?? false) return ReadingPage.slide(text, title: page?.title);
    return _isMarkdown ? ReadingPage.markdown(text) : ReadingPage.plain(text);
  }

  void _splitSentences() {
    final view = _layOut(_currentPage);
    for (final old in _recognizers) {
      old.dispose();
    }
    _blockKeys
      ..clear()
      ..addEntries([
        for (var i = 0; i < view.blocks.length; i++)
          if (view.blocks[i].paintable) MapEntry(i, GlobalKey()),
      ]);
    _word.value = null;
    setState(() {
      _view = view;
      _recognizers = [
        for (var i = 0; i < view.sentences.length; i++)
          TapGestureRecognizer()..onTap = () => _speakFrom(i),
      ];
      _activeSentence = null;
    });
  }

  /// Bring the spoken sentence into view, keeping it about a third down the
  /// viewport rather than jammed against the top edge — that is where the eye
  /// naturally sits when following along.
  ///
  /// A sentence is a stretch of a paragraph, not a widget, so it is found
  /// through its paragraph's layout: the caret position of its first
  /// character, revealed within the scroll view.
  void _scrollTo(int index) {
    // Car Mode covers the text, so this would be a 420 ms animation per
    // sentence with nothing on screen to show for it.
    if (inCarMode || index < 0 || index >= _sentences.length || !_scroll.hasClients) return;
    final sentence = _sentences[index];
    final paragraph = _paragraphIn(_blockKeys[sentence.block]?.currentContext?.findRenderObject());
    if (paragraph == null || !paragraph.hasSize) return;
    final local = sentence.start - _view.blocks[sentence.block].start;
    final position = TextPosition(offset: local);
    final caret = paragraph.getOffsetForCaret(position, Rect.zero);
    final line = paragraph.getFullHeightForCaret(position);
    final viewport = RenderAbstractViewport.maybeOf(paragraph);
    if (viewport == null) return;
    final target = viewport
        .getOffsetToReveal(paragraph, 0.35, rect: Rect.fromLTWH(caret.dx, caret.dy, 1, line))
        .offset
        .clamp(_scroll.position.minScrollExtent, _scroll.position.maxScrollExtent);
    // One 420 ms slide per sentence is the most repetitive motion in the app;
    // a reader who has asked the system to stop animating gets the same
    // position without the travel.
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      unawaited(_scroll.animateTo(target,
          duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic));
    }
  }

  /// The paragraph a block's text is laid out in. Selectable text wraps it
  /// (a mouse region for the text cursor), so it is looked for, not assumed.
  static RenderParagraph? _paragraphIn(RenderObject? node) {
    if (node == null || node is RenderParagraph) return node as RenderParagraph?;
    RenderParagraph? found;
    node.visitChildren((child) => found ??= _paragraphIn(child));
    return found;
  }

  TextPage? get _currentPage {
    final doc = _doc;
    if (doc == null || doc.pages.isEmpty) return null;
    return doc.pages[(_page - 1).clamp(0, doc.pageCount - 1)];
  }

  void _goToPage(int page) {
    final doc = _doc;
    if (doc == null) return;
    final target = page.clamp(1, doc.pageCount);
    setState(() => _page = target);
    widget.settings.setLastPage(widget.book.id, target);
    widget.stats.recordPage();
    _splitSentences();
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _speakFrom(int index) async {
    if (_sentences.isEmpty) return;
    // Every path into speech funnels through here, so this is the one place the
    // expiry latch is cleared. Scattering that across the entry points would
    // leave the next one added needing to remember.
    sleep.clearExpiry();
    await _tts.stop();
    if (!mounted) return; // closed while the voice stopped
    _sentenceOffset = index;
    noteSpeechStart(_page, index);
    setState(() => _activeSentence = index);
    await _tts.speakSegments(
      // A bullet is layout, not a word; some voices say it aloud. Blanked
      // rather than cut, so a spoken word's offsets still fall on the page.
      _sentences.sublist(index).map((s) => s.text.replaceAll('•', ' ')).toList(),
    );
  }

  /// Start reading at the sentence holding the selection.
  Future<void> _speakFromSelection(String selected) async {
    final at = _view.locate(selected);
    final index = at == null ? null : _view.sentenceAt(at.$1);
    if (index != null) await _speakFrom(index);
  }

  @override
  Future<void> startPlayback() async {
    if (!await TtsService.isAvailable()) {
      snack(TtsService.unavailableMessage);
      return;
    }
    if (_sentences.isEmpty) return;
    // From the cursor, not the top: pause is stop on Linux, so restarting at
    // sentence 0 would re-read the whole page after every pause.
    await _speakFrom(resumeSentence.clamp(0, _sentences.length - 1));
  }

  void _autoAdvance() {
    final doc = _doc;
    if (doc == null || !mayAdvance()) return;
    if (_page >= doc.pageCount) return;
    _goToPage(_page + 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || sleep.hasExpired) return;
      // A blank page (an image-only slide) has nothing to say; without this
      // read-aloud would stop there instead of carrying on.
      if (_sentences.isEmpty) return _autoAdvance();
      unawaited(_speakFrom(0));
    });
  }

  @override
  Future<void> export() async {
    final doc = _doc;
    if (doc == null) return;
    await exportAudiobook(
      context,
      bookId: widget.book.id,
      title: widget.book.title,
      chapters:
          AudiobookExporter.plan(_chapters, doc.pageCount, widget.book.title),
      textOf: (start, end) async => _textOf(start, end),
      settings: widget.settings,
      rate: _tts.rate,
    );
  }

  @override
  void dispose() {
    // Before the engine goes: the sleep timer and the keep-awake inhibitor do
    // not ride on the TTS session, so nothing else would ever cancel them.
    disposePlayback();
    _tts.removeListener(_onTts);
    _tts.dispose();
    _music.dispose();
    _scroll.dispose();
    _word.dispose();
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _active.dispose(); // after the TTS, whose dispose may still report a stop
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ReaderShortcuts(
        enabled: !inCarMode,
        onPlayPause: () => unawaited(togglePlay()),
        onSkipSentence: (d) => unawaited(skipSentences(d)),
        onRateStep: (d) => unawaited(nudgeRate(d)),
        // _goToPage clamps; skipping a no-op keeps a key held at the last page
        // from re-recording it as a page read.
        onPage: (d) {
          final count = pageCount;
          if (count == 0) return;
          final target = (_page + d).clamp(1, count);
          if (target != _page) _goToPage(target);
        },
        onPauseAfterSentence: () => schedulePause(PauseAt.sentence),
        onBookmark: () => unawaited(toggleBookmark()),
        onBack: () => Navigator.maybePop(context),
        child: Builder(builder: _buildScreen),
      );

  Widget _buildScreen(BuildContext context) {
    final theme = Theme.of(context);
    final doc = _doc;
    final bookmarked =
        doc != null && widget.settings.isBookmarked(widget.book.id, _page);

    return Scaffold(
      backgroundColor: _night ? kNightBackground : null,
      // Car Mode is the whole screen or it is not a driving surface. It brings
      // its own PopScope and Escape binding, so back exits the overlay rather
      // than dumping a driver back into the library.
      appBar: inCarMode ? null : _titleBar(theme, doc, bookmarked),
      body: ReaderStack(
        carOverlay: inCarMode ? carOverlay() : null,
        pausedBar: pausedBar(),
        child: _body(theme),
      ),
      bottomNavigationBar: doc == null || inCarMode ? null : _bottomBar(theme),
    );
  }

  PreferredSizeWidget _titleBar(
      ThemeData theme, TextDocument? doc, bool bookmarked) {
    return AppBar(
      backgroundColor: _night ? kNightBackground : null,
      title: ReaderTitle(
        title: widget.book.title,
        position: doc == null
            ? null
            : '${doc.isSlides ? 'Slide' : 'Page'} $_page of ${doc.pageCount} · '
                '${widget.book.ext.toUpperCase()}',
      ),
      // Only the controls reached for mid-sentence stay as icons. The rest moved
      // into a menu when Car Mode and the sleep timer arrived: nine actions
      // overflow the bar on a phone, and an overflowing bar quietly hides
      // whichever one was added last.
      actions: [
        sleepChip(),
        if (doc != null && doc.chapters.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.toc),
            tooltip: 'Contents',
            onPressed: _openChapters,
          ),
        IconButton(
          icon: Icon(bookmarked ? Icons.bookmark : Icons.bookmark_border),
          tooltip: bookmarked ? 'Remove bookmark' : 'Bookmark this page',
          onPressed: toggleBookmark,
        ),
        IconButton(
          icon: Icon(_night ? Icons.light_mode : Icons.dark_mode),
          tooltip: _night ? 'Normal colours' : 'Night mode',
          onPressed: () {
            setState(() => _night = !_night);
            widget.settings.setNightMode(_night);
          },
        ),
        _textMenu(),
        readerMenu(() => [
              ...listeningEntries(),
              ...notesEntries(),
              voiceEntry(),
              exportEntry(),
              menuToggle('Follow the voice', _autoScroll,
                  () => _autoScroll = !_autoScroll),
            ]),
      ],
    );
  }

  Widget _body(ThemeData theme) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 40, color: theme.colorScheme.outline),
              const SizedBox(height: 12),
              Text('Could not open this file',
                  style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      );
    }

    final page = _currentPage;
    if (page == null) return const Center(child: Text('Empty document.'));

    // Literata: a serif drawn for long reading on screens, so the book reads
    // as a book and the controls around it do not.
    final base = Brand.literata(
      size: _fontSize,
      height: _lineHeight,
      color: _night ? const Color(0xFFD8D8DC) : theme.colorScheme.onSurface,
    );

    final content = Scrollbar(
      controller: _scroll,
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
        child: Center(
          child: ConstrainedBox(
            // A comfortable measure — long lines are hard to track by eye —
            // chosen by the reader in the Text size menu.
            constraints: BoxConstraints(maxWidth: _width),
            child: _slideFrame(page, SelectionArea(
              onSelectionChanged: (content) => _selected = content?.plainText ?? '',
              contextMenuBuilder: (context, region) {
                // Captured now: the selection may be gone by the time a button
                // is pressed.
                final selected = _selected;
                return AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: region.contextMenuAnchors,
                  buttonItems: [
                    ...region.contextMenuButtonItems,
                    ContextMenuButtonItem(
                      label: 'Highlight',
                      onPressed: () {
                        ContextMenuController.removeAny();
                        unawaited(annotate(selected));
                      },
                    ),
                    ContextMenuButtonItem(
                      label: 'Read from here',
                      onPressed: () {
                        ContextMenuController.removeAny();
                        unawaited(_speakFromSelection(selected));
                      },
                    ),
                  ],
                );
              },
              child: ReadingPageView(
                page: _view,
                style: base,
                recognizers: _recognizers,
                blockKeys: _blockKeys,
                // The page listens to the voice itself: a new sentence
                // rebuilds the paragraph it leaves and the one it enters,
                // not this screen.
                active: _active,
                // Only the paragraph being spoken listens to the word, so the
                // word walking along the sentence repaints just that.
                word: _tts.followWords ? _word : null,
                highlights: _highlights(theme),
              ),
            )),
          ),
        ),
      ),
    );
    // Night mode darkens the page even when the app is light, so code blocks
    // and diagrams on it take their colours from a dark theme too.
    if (!_night || theme.brightness == Brightness.dark) return content;
    return Theme(
      data: ThemeController.buildTheme(Brightness.dark, theme.colorScheme.primary, false),
      child: content,
    );
  }

  /// A deck keeps its slides as slides: a 16:9 frame, title on top, the
  /// speaker notes a click away. Everything else is the page as it is.
  Widget _slideFrame(TextPage page, Widget text) {
    if (!(_doc?.isSlides ?? false)) return text;
    return SlideView(
      isEmpty: page.text.isEmpty,
      night: _night,
      notes: page.notes,
      showNotes: _showNotes,
      onToggleNotes: () => setState(() => _showNotes = !_showNotes),
      child: text,
    );
  }

  /// Saved highlights on this page, found by their quoted text. One whose
  /// text is no longer on the page (an edited file) is simply not painted; it
  /// is still in the notes list.
  List<PaintedRange> _highlights(ThemeData theme) => [
        for (final a in widget.settings.annotations(widget.book.id))
          if (a.page == _page)
            if (_view.locate(a.quote) case (final start, final end))
              PaintedRange(start, end, colorFor(a.color, theme),
                  underlineOnly: a.color == HighlightColor.none),
      ];

  /// Size, measure and spacing: one menu for how the page reads.
  Widget _textMenu() {
    PopupMenuEntry<VoidCallback> option(String label, bool checked, VoidCallback pick) =>
        CheckedPopupMenuItem(value: pick, checked: checked, child: Text(label));
    PopupMenuEntry<VoidCallback> heading(String label) => PopupMenuItem(
          enabled: false,
          height: 32,
          child: Text(label, style: Theme.of(context).textTheme.labelMedium),
        );

    return PopupMenuButton<VoidCallback>(
      icon: const Icon(Icons.format_size),
      tooltip: 'Text size',
      onSelected: (pick) => pick(),
      itemBuilder: (context) => [
        heading('Text size'),
        for (final size in [14.0, 17.0, 20.0, 24.0, 28.0])
          option('${size.round()} pt', size == _fontSize, () => setState(() => _fontSize = size)),
        const PopupMenuDivider(),
        heading('Width'),
        for (final (label, width) in _widths)
          option(label, width == _width, () {
            setState(() => _width = width);
            unawaited(widget.settings.setReaderWidth(width));
          }),
        const PopupMenuDivider(),
        heading('Line spacing'),
        for (final (label, height) in _lineHeights)
          option(label, height == _lineHeight, () {
            setState(() => _lineHeight = height);
            unawaited(widget.settings.setReaderLineHeight(height));
          }),
      ],
    );
  }

  static const _widths = [('Narrow', 560.0), ('Medium', 720.0), ('Wide', 960.0)];
  static const _lineHeights = [('Compact', 1.45), ('Comfortable', 1.7), ('Airy', 2.0)];

  void _openChapters() {
    final doc = _doc;
    if (doc == null) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (context, controller) => ListView(
          controller: controller,
          children: [
            for (final chapter in doc.chapters)
              ListTile(
                dense: true,
                title: Text(chapter.title,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: Text('p.${chapter.firstPage}'),
                onTap: () {
                  Navigator.pop(context);
                  _goToPage(chapter.firstPage);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar(ThemeData theme) {
    final doc = _doc!;
    return BottomAppBar(
      height: 62,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          ReaderTransport(
            tts: _tts,
            pause: pause,
            onPlayPause: togglePlay,
            onStop: stopPlayback,
            onOptions: openPauseOptions,
            onRate: setSpeechRate,
          ),
          const VerticalDivider(indent: 14, endIndent: 14),
          IconButton(
            icon: const Icon(Icons.chevron_left),
            tooltip: 'Previous page',
            onPressed: _page <= 1 ? null : () => _goToPage(_page - 1),
          ),
          Text('$_page / ${doc.pageCount}'),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            tooltip: 'Next page',
            onPressed: _page >= doc.pageCount ? null : () => _goToPage(_page + 1),
          ),
          const Spacer(),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.auto_awesome, size: 18),
              label: const Text('AI assist'),
              onPressed: () => showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (sheet) => SummarySheet(
                  // Out of the way first, or the page turns behind it unseen.
                  onGoToPage: (page) {
                    Navigator.pop(sheet);
                    _goToPage(page);
                  },
                  book: widget.book,
                  settings: widget.settings,
                  initialPage: _page,
                  pageCount: doc.pageCount,
                  textProvider: (start, end) async => _aiTextOf(start, end),
                  readNext: widget.readNext,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
