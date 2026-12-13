import 'dart:async';

import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/document/chapter_index.dart';
import 'package:audiobook_reader/services/document/document_cache.dart';
import 'package:audiobook_reader/services/document/ocr_service.dart';
import 'package:audiobook_reader/services/document/reader_service.dart';
import 'package:audiobook_reader/services/document/spoken_text.dart';
import 'package:audiobook_reader/services/library/classifier.dart';
import 'package:audiobook_reader/services/playback/media_player_service.dart';
import 'package:audiobook_reader/services/playback/pause_controller.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/stats_service.dart';
import 'package:audiobook_reader/services/speech/audiobook_exporter.dart';
import 'package:audiobook_reader/services/speech/neural_speech.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:audiobook_reader/services/speech/word_timing.dart';
import 'package:audiobook_reader/ui/assist/read_next.dart';
import 'package:audiobook_reader/ui/brand.dart';
import 'package:audiobook_reader/ui/reader/export_sheet.dart';
import 'package:audiobook_reader/ui/reader/pdf_panels.dart';
import 'package:audiobook_reader/ui/reader/reader_actions.dart';
import 'package:audiobook_reader/ui/reader/reader_chrome.dart';
import 'package:audiobook_reader/ui/reader/reader_dialogs.dart';
import 'package:audiobook_reader/ui/reader/reader_playback.dart';
import 'package:audiobook_reader/ui/reader/reader_shortcuts.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

class PdfReaderScreen extends StatefulWidget {
  final Book book;
  final SettingsService settings;
  final StatsService stats;
  final ReadNext? readNext;

  /// Start reading aloud as soon as the book is open.
  final bool autoPlay;
  const PdfReaderScreen({
    super.key,
    required this.book,
    required this.settings,
    required this.stats,
    this.readNext,
    this.autoPlay = false,
  });

  @override
  State<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState extends State<PdfReaderScreen>
    with ReaderPlayback<PdfReaderScreen>, ReaderActions<PdfReaderScreen> {
  final _controller = PdfViewerController();
  final _searchField = TextEditingController();
  final _searchFocus = FocusNode();
  late final TtsService _tts;
  final _music = MediaPlayerService();
  PdfTextSearcher? _searcher;

  int _page = 1;
  int _pageCount = 0;
  BookType? _type;
  Classification? _classification;
  bool _ttsAvailable = true;
  bool _searching = false;
  String? _busy;
  bool _showOutline = false;

  /// AI assist is a docked panel, not a sheet over the page.
  ///
  /// A summary is meant to be read *against* the passage it came from, so
  /// covering the passage to show it defeats the feature. It sits on the left
  /// beside the contents panel, where a reader already expects a sidebar.
  bool _showAi = false;
  late bool _night = widget.settings.nightMode;

  /// When on, tapping the page starts reading from that sentence.
  bool _readFromTap = true;

  /// When on, the view follows the spoken sentence down the page.
  bool _autoScroll = true;

  List<PdfOutlineNode> _outline = const [];

  /// The current page's text split into sentences, used for both the
  /// follow-along highlight and tap-to-start.
  PageSpeech? _speech;
  int? _speechPage;
  int? _activeSegment;

  /// The word being spoken, by page segment, with its range inside that
  /// segment's text. Kept out of setState: it changes several times a second
  /// and only the page painting needs it, so the viewer alone is invalidated.
  SpokenWord? _word;

  /// Whether the TTS run maps onto this page's sentences. The plain-text
  /// fallbacks (OCR, pages with no sentence map) speak chunks that do not, and
  /// a word painted from them would land on the wrong line.
  bool _wordsMapped = false;

  /// The page whose sentences the reader currently wants. A load that finishes
  /// after this has moved on is dropped rather than installed.
  int? _speechWanted;

  /// Index of the segment speech started from, so segment 0 of the TTS run maps
  /// back to the right sentence on the page.
  int _segmentOffset = 0;

  /// First pages of the book's sections, for the "end of chapter" sleep ending.
  ChapterIndex _chapters = ChapterIndex.empty;

  /// Where to reopen the book. Read once in initState, because the viewer needs
  /// it as an initial value rather than a live one.
  late final int _resumePage = widget.settings.lastPage(widget.book.id) ?? 1;

  bool _autoPlayed = false;

  @override
  void initState() {
    super.initState();
    _tts = TtsService()..addListener(_onTts);
    _tts.onPageFinished = _continueToNextPage;
    _tts.onSegment = (index) {
      if (!mounted) return;
      final active = index == null ? null : _segmentOffset + index;
      // Before the setState, and only when non-null: stop() clears the
      // highlight by reporting null, and that must not clear the resume point.
      if (active != null) noteSpoken(active);
      _word = null;
      setState(() => _activeSegment = active);
      if (active != null && _autoScroll) _scrollToSegment(active);
    };
    _tts.followWords = widget.settings.wordHighlight;
    _tts.onWord = (word) {
      if (!mounted || !_wordsMapped) return;
      _word = SpokenWord(_segmentOffset + word.segment, word.start, word.end);
      if (_controller.isReady) _controller.invalidate();
    };
    initPlayback();
    _resolveType();
    _checkTts();
  }

  Future<void> _checkTts() async {
    final available = await TtsService.isAvailable();
    if (mounted) setState(() => _ttsAvailable = available);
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
  int get pageCount => _pageCount;

  @override
  int get sentenceCount =>
      _speechPage == _page ? (_speech?.segments.length ?? 0) : 0;

  @override
  String? get currentSentence {
    final speech = _speech;
    final index = _activeSegment;
    // Null rather than a guess while the list is being rebuilt: the display is
    // opt-in and a stale sentence is worse than none.
    if (speech == null || index == null || _speechPage != _page) return null;
    if (index < 0 || index >= speech.segments.length) return null;
    return speech.segments[index].text;
  }

  @override
  bool get isBookmarkedHere =>
      widget.settings.isBookmarked(widget.book.id, _page);

  @override
  String? get busyMessage => _busy;

  /// The controller is authoritative; [_page] lags until onPageChanged fires.
  @override
  int get visiblePage =>
      (_controller.isReady ? _controller.pageNumber : null) ?? _page;

  @override
  void goToPage(int page) =>
      unawaited(_controller.goToPage(pageNumber: page));

  @override
  Future<String> textOfPage(int page) =>
      ReaderService.pageText(widget.book, page);

  @override
  Future<void> toggleBookmark() {
    if (visiblePage != _page) setState(() => _page = visiblePage);
    return super.toggleBookmark();
  }

  @override
  Future<void> speakAt(int pageNumber, int sentence,
      {required bool resume}) async {
    final target = _pageCount > 0 ? pageNumber.clamp(1, _pageCount) : pageNumber;
    // Only once the viewer is laid out — goToPage throws before that.
    if (_pageCount > 0 && target != visiblePage) {
      goToPage(target);
    }
    final speech = await _loadSpeech(target);
    if (!mounted || speech == null || speech.isEmpty) return;
    // A negative index counts back from the end of the page.
    final index = (sentence < 0 ? speech.segments.length + sentence : sentence)
        .clamp(0, speech.segments.length - 1);
    if (!resume) {
      // Skipping while paused moves the cursor and stays paused.
      _segmentOffset = index;
      noteSpeechStart(target, index);
      setState(() => _activeSegment = index);
      return;
    }
    await _speakFrom(speech, index, target);
  }

  @override
  void onCarModeChanged(bool active) {
    if (!active) return;
    // Search and the contents panel have no place behind a driving overlay, and
    // a live searcher keeps repainting matches nobody can see.
    if (_searching) {
      _searcher?.resetTextSearch();
      _searchField.clear();
      _searching = false;
    }
    _showOutline = false;
  }

  Future<void> _resolveType() async {
    final override = widget.settings.typeOverride(widget.book.id);
    if (override != null) {
      setState(() => _type = override);
      return;
    }
    final cached = widget.settings.cachedClassification(widget.book.id);
    if (cached != null) {
      setState(() => _type = cached);
      return;
    }
    try {
      final result = await ReaderService.classify(widget.book);
      if (!mounted) return;
      await widget.settings.cacheClassification(widget.book.id, result.type);
      if (!mounted) return;
      setState(() {
        _type = result.type;
        _classification = result;
      });
    } catch (_) {
      if (mounted) setState(() => _type = BookType.storybook);
    }
  }

  // ── reading position ──

  void _onPageChanged(int? pageNumber) {
    if (pageNumber == null) return;
    setState(() {
      _page = pageNumber;
      // Also supersedes any sentence load still in flight for the page just
      // left, so it cannot install itself over this one.
      _speechWanted = pageNumber;
      if (_speechPage != pageNumber) {
        _speech = null;
        _activeSegment = null;
      }
    });
    // Persist as you read, so closing the app mid-chapter loses nothing.
    widget.settings.setLastPage(widget.book.id, pageNumber);
    widget.stats.recordPage();
  }

  Future<void> _jumpToPage() async {
    final target =
        await showGoToPageDialog(context, page: _page, pageCount: _pageCount);
    if (target != null && mounted) goToPage(target);
  }

  // ── speech ──

  /// Load and cache the current page's sentence map.
  Future<PageSpeech?> _loadSpeech(int page) async {
    // Recorded before the cache hit, not after: returning a cached page while
    // a load for a *different* one is still in flight would otherwise leave
    // that load's page as the one wanted, and it would install itself over the
    // page now being read — killing the highlight for the rest of it.
    _speechWanted = page;
    if (_speech != null && _speechPage == page) return _speech;
    try {
      final speech = await ReaderService.pageSpeech(widget.book, page);
      // Superseded while it loaded. Installing it now would leave _speech — and
      // with it the highlight and the auto-scroll — describing a page the reader
      // has already left, which auto-scroll would then yank back to.
      if (!mounted || _speechWanted != page) return null;
      setState(() {
        _speech = speech;
        _speechPage = page;
      });
      return speech;
    } catch (_) {
      return null;
    }
  }

  /// Start reading from a tapped point on the page.
  Future<void> _speakFromTap(Offset localPosition) async {
    final hit = _controller.getPdfPageHitTestResult(
      localPosition,
      useDocumentLayoutCoordinates: false,
    );
    if (hit == null) return;

    final speech = await _loadSpeech(hit.page.pageNumber);
    if (speech == null || speech.isEmpty) return;

    final segment = speech.segmentAt(hit.offset);
    if (segment == null) return;

    final from = speech.segments.indexOf(segment);
    await _speakFrom(speech, from, hit.page.pageNumber);
  }

  /// Speak [speech] starting at segment [from].
  Future<void> _speakFrom(PageSpeech speech, int from, int page) async {
    if (!_ttsAvailable) {
      snack(TtsService.unavailableMessage);
      return;
    }
    // Every path into speech funnels through here, so this is the one place the
    // expiry latch is cleared. Scattering that across the entry points would
    // leave the next one added needing to remember.
    sleep.clearExpiry();
    await _tts.stop();
    _segmentOffset = from;
    _wordsMapped = true;
    noteSpeechStart(page, from);
    setState(() => _activeSegment = from);
    final segments =
        speech.segments.sublist(from).map((s) => s.text).toList();
    await _tts.speakSegments(segments);
  }

  @override
  Future<void> startPlayback() async {
    if (!_ttsAvailable) {
      snack(TtsService.unavailableMessage);
      return;
    }
    // The OCR fallback below is the one play path that never reaches
    // _speakFrom, so the expiry latch has to be cleared here as well.
    sleep.clearExpiry();
    try {
      // The controller is the source of truth: _page stays 1 until onPageChanged
      // fires, so pressing Play right after opening would otherwise read page 1.
      final page = visiblePage;
      if (page != _page) setState(() => _page = page);

      // Prefer the sentence-mapped path so the highlight follows along.
      final speech = await _loadSpeech(page);
      if (speech != null && !speech.isEmpty) {
        // From the cursor, not the top: pause is stop on Linux, so restarting
        // at sentence 0 would re-read the whole page after every pause.
        await _speakFrom(
          speech,
          resumeSentence.clamp(0, speech.segments.length - 1),
          page,
        );
        return;
      }

      // A scanned page has no embedded text, so fall through to OCR rather than
      // refusing to read. It takes seconds, hence the progress banner.
      var text = await ReaderService.pageText(widget.book, page);
      if (text.trim().isEmpty) {
        if (!await OcrService.isAvailable()) {
          snack(OcrService.unavailableMessage);
          return;
        }
        if (!mounted) return;
        setState(() => _busy = 'Scanned page — running OCR…');
        text = await ReaderService.pageText(
          widget.book,
          page,
          ocrFallback: true,
          onProgress: (stage) {
            if (mounted) setState(() => _busy = stage);
          },
        );
        if (mounted) setState(() => _busy = null);
      }
      if (text.trim().isEmpty) {
        snack('OCR found no text on this page.');
        return;
      }
      _segmentOffset = 0;
      _wordsMapped = false;
      noteSpeechStart(page, 0);
      await _tts.speak(text);
    } catch (e) {
      if (mounted) setState(() => _busy = null);
      snack('$e');
    }
  }

  /// Run OCR on the current page and show what it found, so the user can check
  /// quality before trusting read-aloud or a summary built on it.
  Future<void> _runOcr() async {
    if (!await OcrService.isAvailable()) {
      snack(OcrService.unavailableMessage);
      return;
    }
    if (!mounted) return;
    // Captured: the reader can turn the page while this one is recognised.
    final page = _page;
    setState(() => _busy = 'Running OCR on page $page…');
    try {
      final text = await OcrService.recognisePage(
        widget.book,
        page,
        onProgress: (stage) {
          if (mounted) setState(() => _busy = stage);
        },
      );
      if (!mounted) return;
      setState(() => _busy = null);
      unawaited(showOcrResult(context, page: page, text: text));
    } catch (e) {
      if (mounted) setState(() => _busy = null);
      snack('$e');
    }
  }

  /// Scroll the spoken sentence into view.
  ///
  /// Sentence rectangles are in PDF page space, so they are converted to
  /// document space before scrolling. Only the vertical position matters —
  /// yanking horizontally while zoomed in would be disorienting.
  void _scrollToSegment(int index) {
    // Car Mode covers the viewer, so this would be a 420 ms animation per
    // sentence with nothing on screen to show for it.
    if (inCarMode) return;
    final speech = _speech;
    if (speech == null || _speechPage == null) return;
    if (index < 0 || index >= speech.segments.length) return;

    final rects = speech.rectsFor(speech.segments[index]);
    if (rects.isEmpty) return;

    try {
      final pageIndex = _speechPage! - 1;
      final layout = _controller.layout.pageLayouts[pageIndex];
      final page = _controller.pages[pageIndex];
      final target = rects.first
          .toRectInDocument(page: page, pageRect: layout)
          .inflate(28);
      _controller.ensureVisible(
        target,
        // One 420 ms slide per sentence is the most repetitive motion in the
        // app; a reader who has asked the system to stop animating gets the
        // same position without the travel.
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 420),
      );
    } catch (_) {
      // Layout not ready yet — the next segment will scroll instead.
    }
  }

  /// Paint a highlight over the sentence currently being spoken, so the eye can
  /// follow the voice. Drawn per page, so only the visible page costs anything.
  void _paintSpokenSegment(Canvas canvas, Rect pageRect, PdfPage page) {
    final speech = _speech;
    final active = _activeSegment;
    if (speech == null || active == null) return;
    if (_speechPage != page.pageNumber) return;
    if (active < 0 || active >= speech.segments.length) return;

    final paint = Paint()
      ..color = Brand.voice.withValues(alpha: 0.38);

    void fill(Segment span, Paint paint) {
      for (final rect in speech.rectsFor(span)) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rect
                .toRect(page: page, scaledPageSize: pageRect.size)
                .translate(pageRect.left, pageRect.top)
                .inflate(1.5),
            const Radius.circular(2),
          ),
          paint,
        );
      }
    }

    final segment = speech.segments[active];
    fill(segment, paint);

    // The word, from the same character boxes: the page's text layer places
    // every glyph, so a word is just a shorter run of them.
    final word = _word;
    if (word == null || word.segment != active) return;
    fill(
      Segment(
        start: segment.start + word.start,
        end: segment.start + word.end,
        text: '',
      ),
      // Multiplied rather than laid over: full amber paper, but the ink under
      // it stays black and readable.
      Paint()
        ..color = Brand.voice
        ..blendMode = BlendMode.multiply,
    );
  }

  /// Highlight the sentence currently spoken (or the first on the page), since
  /// the PDF viewer's own selection is not exposed to us here.
  Future<void> _annotateCurrent() async {
    final speech = await _loadSpeech(visiblePage);
    if (speech == null || speech.isEmpty) {
      snack('No selectable text on this page.');
      return;
    }
    final index = _activeSegment ?? 0;
    final quote = speech
        .segments[index.clamp(0, speech.segments.length - 1)]
        .text;

    if (!mounted) return;
    await annotate(quote);
  }

  @override
  Future<void> export() => exportAudiobook(
        context,
        bookId: widget.book.id,
        title: widget.book.title,
        chapters: AudiobookExporter.plan(_chapters, _pageCount, widget.book.title),
        // OCR included: a scanned book is exactly the kind someone wants to
        // listen to, and recognised pages are cached for the reader too.
        textOf: (start, end) =>
            ReaderService.rangeText(widget.book, start, end, ocrFallback: true),
        settings: widget.settings,
        rate: _tts.rate,
      );

  Future<void> _pickVoice() async {
    final voices = _tts.availableVoices;
    if (voices.isEmpty) {
      snack('Get the natural voice in Settings → Read-aloud.');
      return;
    }
    final current = NeuralSpeech.resolve(_tts.voice);
    final chosen =
        await showVoiceDialog(context, voices: voices, current: current);
    if (chosen == null || !mounted) return;
    setState(() => _tts.voice = chosen);
    await widget.settings.setVoiceFor(widget.book.id, chosen);
  }

  Future<void> _continueToNextPage() async {
    if (!mayAdvance()) return;
    // Captured before any await: goToPage can fire onPageChanged in between,
    // and reading _page + 1 a second time would then fetch the page after next.
    final next = _page + 1;
    if (next > _pageCount) return;
    goToPage(next);

    // Prefer the sentence-mapped path. Falling through to speak() would hand
    // Piper 350-character chunks while _segmentOffset still holds a sentence
    // offset, so onSegment would report indices into a different list.
    final speech = await _loadSpeech(next);
    if (!mounted || sleep.hasExpired) return;
    if (speech != null && !speech.isEmpty) return _speakFrom(speech, 0, next);

    final text = await ReaderService.pageText(widget.book, next);
    if (!mounted || sleep.hasExpired) return;
    if (text.trim().isEmpty) return;
    // No sentence map for this page, so onSegment will report chunk indices;
    // zero the offset rather than add them to a stale sentence position.
    _segmentOffset = 0;
    _wordsMapped = false;
    noteSpeechStart(next, 0);
    await _tts.speak(text);
  }

  // ── chrome ──

  Future<void> _changeType() async {
    final chosen = await showBookTypeDialog(context, _type);
    if (chosen == null) return;
    await widget.settings.setTypeOverride(widget.book.id, chosen);
    if (mounted) setState(() => _type = chosen);
  }

  void _openSummary() {
    setState(() {
      _showAi = !_showAi;
      // The two side panels would halve the page between them; opening one
      // closes the other.
      if (_showAi) _showOutline = false;
    });
  }

  void _flipNight() {
    _night = !_night;
    unawaited(widget.settings.setNightMode(_night));
  }

  @override
  void dispose() {
    DocumentCache.release(widget.book);
    // Before the engine goes: the sleep timer and the keep-awake inhibitor do
    // not ride on the TTS session, so nothing else would ever cancel them.
    disposePlayback();
    _tts.removeListener(_onTts);
    _tts.dispose();
    _music.dispose();
    _searcher?.dispose();
    _searchField.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// Page keys follow the arrow buttons' rules: nothing before the viewer is
  /// laid out (goToPage throws then) and nothing past either end of the book.
  void _turnPage(int delta) {
    if (_pageCount == 0) return;
    final target = (_page + delta).clamp(1, _pageCount);
    if (target != _page) goToPage(target);
  }

  void _openSearch() {
    setState(() => _searching = true);
    _searchFocus.requestFocus();
  }

  void _closeSearch() {
    _searcher?.resetTextSearch();
    _searchField.clear();
    setState(() => _searching = false);
  }

  @override
  Widget build(BuildContext context) => ReaderShortcuts(
        enabled: !inCarMode,
        onPlayPause: () => unawaited(togglePlay()),
        onSkipSentence: (d) => unawaited(skipSentences(d)),
        onRateStep: (d) => unawaited(nudgeRate(d)),
        onPage: _turnPage,
        onPauseAfterSentence: () => schedulePause(PauseAt.sentence),
        onBookmark: () => unawaited(toggleBookmark()),
        onSearch: _openSearch,
        // Esc closes an open search first; only then does it leave the book.
        onBack: () =>
            _searching ? _closeSearch() : Navigator.maybePop(context),
        child: Builder(builder: _buildScreen),
      );

  Widget _buildScreen(BuildContext context) {
    final theme = Theme.of(context);
    final isTextbook = _type == BookType.textbook;

    return Scaffold(
      // Car Mode is the whole screen or it is not a driving surface. It brings
      // its own PopScope and Escape binding, so back exits the overlay rather
      // than dumping a driver back into the library.
      appBar: _carModeBar(theme, isTextbook),
      body: ReaderStack(
        carOverlay: inCarMode ? carOverlay() : null,
        pausedBar: pausedBar(),
        child: _readerBody(theme),
      ),
      bottomNavigationBar: inCarMode ? null : _bottomBar(theme),
    );
  }

  PreferredSizeWidget? _carModeBar(ThemeData theme, bool isTextbook) {
    if (inCarMode) return null;
    if (!_searching) return _titleBar(theme, isTextbook);
    return PdfSearchBar(
      searcher: _searcher,
      field: _searchField,
      focus: _searchFocus,
      onClose: _closeSearch,
    );
  }

  Widget _readerBody(ThemeData theme) {
    return Column(
      children: [
        if (_busy != null) BusyBanner(_busy!),
        Expanded(
          child: Row(
            children: [
              if (_showOutline && _outline.isNotEmpty)
                OutlinePanel(
                  outline: _outline,
                  onSelect: (dest) => unawaited(_controller.goToDest(dest)),
                  onClose: () => setState(() => _showOutline = false),
                ),
              if (_showAi)
                AssistPanel(
                  book: widget.book,
                  settings: widget.settings,
                  page: _page,
                  pageCount: _pageCount,
                  onGoToPage: goToPage,
                  readNext: widget.readNext,
                  onClose: () => setState(() => _showAi = false),
                ),
              Expanded(child: _viewer(theme)),
            ],
          ),
        ),
      ],
    );
  }

  PreferredSizeWidget _titleBar(ThemeData theme, bool isTextbook) {
    return AppBar(
      title: ReaderTitle(
        title: widget.book.title,
        position: _pageCount == 0 ? null : 'Page $_page of $_pageCount',
      ),
      actions: [
        sleepChip(),
        if (_outline.isNotEmpty)
          IconButton(
            icon: Icon(_showOutline ? Icons.menu_open : Icons.toc),
            tooltip: 'Contents',
            onPressed: () => setState(() => _showOutline = !_showOutline),
          ),
        IconButton(
          icon: const Icon(Icons.search),
          tooltip: 'Search in book',
          onPressed: _openSearch,
        ),
        IconButton(
          icon: Icon(widget.settings.isBookmarked(widget.book.id, _page)
              ? Icons.bookmark
              : Icons.bookmark_border),
          tooltip: 'Bookmark this page',
          onPressed: toggleBookmark,
        ),
        // Everything below is used occasionally, so it lives in a menu rather
        // than competing for space with search and bookmarks.
        readerMenu(() => [
              ...listeningEntries(),
              menuItem(Icons.format_quote, 'Highlight this sentence',
                  () => unawaited(_annotateCurrent())),
              ...notesEntries(),
              menuItem(Icons.record_voice_over_outlined, 'Voice',
                  () => unawaited(_pickVoice()),
                  subtitle: TtsService.engineName),
              exportEntry(),
              menuToggle('Tap to read from here', _readFromTap,
                  () => _readFromTap = !_readFromTap),
              menuToggle('Follow the voice', _autoScroll,
                  () => _autoScroll = !_autoScroll),
              menuItem(Icons.document_scanner_outlined, 'Run OCR on this page',
                  () => unawaited(_runOcr())),
              menuToggle('Night mode', _night, _flipNight),
            ]),
        if (_type != null)
          Padding(
            padding: const EdgeInsets.only(right: 8, left: 4),
            child: ActionChip(
              avatar: Icon(
                isTextbook ? Icons.school_outlined : Icons.auto_stories_outlined,
                size: 16,
              ),
              label: Text(_type!.label),
              onPressed: _changeType,
              tooltip: _classification == null
                  ? 'Change book type'
                  : 'Auto-detected: ${_classification!.signals.take(3).join(", ")}',
            ),
          ),
      ],
    );
  }

  Widget _viewer(ThemeData theme) {
    final viewer = PdfViewer.file(
      widget.book.path,
      controller: _controller,
      params: PdfViewerParams(
        backgroundColor: _night ? kNightBackground : theme.colorScheme.surfaceDim,
        onViewerReady: (document, controller) async {
          final outline = await document.loadOutline();
          if (!mounted) return;
          setState(() {
            _pageCount = document.pages.length;
            _outline = outline;
            _chapters =
                ChapterIndex.fromPdfOutline(outline, document.pages.length);
            _searcher?.dispose();
            _searcher = PdfTextSearcher(controller)..addListener(_onSearch);
          });
          unawaited(widget.settings
              .setPageCount(widget.book.id, document.pages.length));
          unawaited(widget.settings.markOpened(widget.book.id));
          // Restore the reading position once the document is actually laid out.
          if (_resumePage > 1 && _resumePage <= document.pages.length) {
            unawaited(controller.goToPage(pageNumber: _resumePage));
          }
          // Once, and only after the page has settled, so it reads the page
          // being shown.
          if (widget.autoPlay && !_autoPlayed) {
            _autoPlayed = true;
            Future<void>.delayed(const Duration(milliseconds: 600), () {
              if (mounted) unawaited(togglePlay());
            });
          }
        },
        onPageChanged: _onPageChanged,
        pagePaintCallbacks: [
          if (_searcher != null) _searcher!.pageTextMatchPaintCallback,
          _paintSpokenSegment,
        ],
        viewerOverlayBuilder: (context, size, handleLinkTap) => [
          // Tap anywhere in the text to start reading from that sentence.
          // Must be translucent and forward taps, or links stop working.
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTapUp: (details) {
              handleLinkTap(details.localPosition);
              if (_readFromTap) _speakFromTap(details.localPosition);
            },
          ),
          PdfViewerScrollThumb(
            controller: _controller,
            orientation: ScrollbarOrientation.right,
            thumbSize: const Size(40, 25),
            thumbBuilder: (context, thumbSize, pageNumber, controller) => Container(
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Center(
                child: Text(
                  '$pageNumber',
                  style: TextStyle(
                    color: theme.colorScheme.onPrimary,
                    fontSize: 11,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    return NightFilter(night: _night, child: viewer);
  }

  void _onSearch() {
    if (mounted) setState(() {});
  }

  Widget _bottomBar(ThemeData theme) {
    return BottomAppBar(
      height: 62,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          ReaderTransport(
            tts: _tts,
            available: _ttsAvailable,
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
            onPressed: _page <= 1
                ? null
                : () => goToPage(_page - 1),
          ),
          TextButton(
            onPressed: _pageCount == 0 ? null : _jumpToPage,
            child: Text(_pageCount == 0 ? '—' : '$_page / $_pageCount'),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            tooltip: 'Next page',
            onPressed: _page >= _pageCount
                ? null
                : () => goToPage(_page + 1),
          ),
          const VerticalDivider(indent: 14, endIndent: 14),
          IconButton(
            icon: const Icon(Icons.zoom_out),
            tooltip: 'Zoom out',
            onPressed: () => _controller.zoomDown(),
          ),
          IconButton(
            icon: const Icon(Icons.zoom_in),
            tooltip: 'Zoom in',
            onPressed: () => _controller.zoomUp(),
          ),
          const Spacer(),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.auto_awesome, size: 18),
              label: const Text("AI assist"),
              onPressed: _openSummary,
            ),
        ],
      ),
    );
  }
}
