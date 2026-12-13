import 'dart:async';

import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/models/book_language.dart';
import 'package:audiobook_reader/models/reading_anchor.dart';
import 'package:audiobook_reader/services/document/chapter_index.dart';
import 'package:audiobook_reader/services/playback/media_player_service.dart';
import 'package:audiobook_reader/services/playback/pause_controller.dart';
import 'package:audiobook_reader/services/playback/playback_remote.dart';
import 'package:audiobook_reader/services/playback/sleep_timer.dart';
import 'package:audiobook_reader/services/playback/wakeful.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:audiobook_reader/ui/car_mode/car_mode_screen.dart';
import 'package:audiobook_reader/ui/car_mode/car_style.dart';
import 'package:audiobook_reader/ui/reader/sleep_chip.dart';
import 'package:audiobook_reader/ui/reader/sleep_sheet.dart';
import 'package:flutter/material.dart';

/// Everything Car Mode and the sleep timer need from a reader.
///
/// The two readers cannot share a base class — one has page geometry and a
/// native viewer, the other a laid-out string — but the playback *cursor*, the
/// sleep endings and the Car Mode lifecycle are identical in both, and
/// duplicating them is exactly how the two screens drift apart under the user.
///
/// The host supplies [speakAt] and the getters below; everything else lives
/// here. It must also call [initPlayback] from `initState` and [disposePlayback]
/// from `dispose`.
mixin ReaderPlayback<T extends StatefulWidget> on State<T> {
  // ── supplied by the host ──

  TtsService get tts;
  SettingsService get settings;
  Book get book;
  MediaPlayerService get music;
  ChapterIndex get chapters;

  String get bookTitle;
  int get page;
  int get pageCount;

  /// Sentences on the current page, or zero while none are split.
  int get sentenceCount;

  /// The sentence being spoken, or null while the list is out of range or being
  /// rebuilt. Opt-in display only, so a stale one is worse than none.
  String? get currentSentence;

  bool get isBookmarkedHere;

  /// Long-running work with no other visible cause, e.g. OCR on a scanned page.
  String? get busyMessage;

  /// Start speaking the current page from [resumeSentence].
  Future<void> startPlayback();

  /// Add a bookmark here, returning false when there already was one. Never
  /// deletes: a mis-aimed second press in a car must not undo the first.
  Future<bool> bookmarkHere();

  /// Speak [pageNumber] from [sentence], turning the page first if needed.
  ///
  /// A negative [sentence] counts back from the end of that page, so -1 is its
  /// last sentence. That is where a backwards skip across a page boundary has to
  /// land, or N back taps would not undo N forward taps.
  ///
  /// With [resume] false the cursor and the highlight move but nothing is
  /// spoken: skipping while paused has to stay paused.
  Future<void> speakAt(int pageNumber, int sentence, {required bool resume});

  /// Chrome the host must put away when Car Mode opens. Called immediately
  /// before the rebuild, so it should mutate fields directly rather than call
  /// `setState` itself.
  void onCarModeChanged(bool active) {}

  // ── state ──

  final SleepTimer _sleep = SleepTimer();
  final PauseController _pause = PauseController();
  AppLifecycleListener? _lifecycle;
  bool _hiddenPause = false;

  bool _carMode = false;

  /// The page speech is running on, which is not always [page]: a programmatic
  /// page turn is reported back to us a frame or more later.
  int? _spokenPage;
  int? _lastSpoken;

  int _pendingSkip = 0;
  Timer? _skipDebounce;
  Timer? _rateDebounce;
  DateTime? _anchorSavedAt;

  SleepTimer get sleep => _sleep;

  PauseController get pause => _pause;

  bool get inCarMode => _carMode;

  /// Where Play picks up on the current page.
  ///
  /// Zero once the page has changed, because the cursor belongs to the page it
  /// was recorded on and a stale index would land anywhere.
  int get resumeSentence => (_spokenPage == page ? _lastSpoken : null) ?? 0;

  // ── lifecycle ──

  /// This reader's handle in [PlaybackRemote], for the tray and media keys.
  late final PlaybackTarget _remote = PlaybackTarget(
    title: bookTitle,
    isPlaying: () => tts.isSpeaking,
    isPaused: () => _pause.isPaused,
    togglePlay: togglePlay,
    pause: pausePlayback,
    stop: stopPlayback,
    skip: skipSentences,
  );

  void _notifyRemote() => PlaybackRemote.instance.changed();

  /// Call from the host's `initState`, once its [TtsService] exists.
  void initPlayback() {
    PlaybackRemote.instance.claim(_remote);
    tts.addListener(_notifyRemote);
    tts.voice = settings.narratorFor(book.id, tts.availableVoices);
    tts.pronunciations = settings.pronunciations;
    final rate = settings.rateFor(book.id);
    if (rate != null) unawaited(tts.setRate(rate));
    _sleep
      ..onExpire = _onSleepExpired
      ..onFadeTick = (volume) => unawaited(tts.setVolume(volume));
    tts.onBoundaryStop = _onBoundaryStop;
    _pause
      ..onAutoResume = (() => unawaited(resumePlayback()))
      ..addListener(_notifyRemote);
    _lifecycle = AppLifecycleListener(
      onHide: () {
        if (!settings.pauseWhenHidden || !tts.isSpeaking) return;
        _hiddenPause = true;
        unawaited(pausePlayback());
      },
      onShow: () {
        // Only undo our own pause, never one the user made.
        if (_hiddenPause) unawaited(resumePlayback());
      },
    );
    _offerSleepResume();
  }

  /// Learn the book's language once, with [detect], and give it a narrator who
  /// speaks it. Call once the host can read its text.
  ///
  /// Remembered per book, "unknown" included, so later opens cost nothing.
  /// A user's own choice of language or voice for the book always wins.
  Future<void> resolveLanguage(Future<BookLanguage?> Function() detect) async {
    if (!settings.languageDetected(book.id)) {
      BookLanguage? found;
      try {
        found = await detect();
      } catch (_) {
        // An unreadable sample leaves the voice as it was, not the reader
        // broken; it is retried on the next open.
        return;
      }
      await settings.cacheDetectedLanguage(book.id, found);
    }
    if (!mounted) return;
    tts.voice = settings.narratorFor(book.id, tts.availableVoices);
  }

  /// Call from the host's `dispose`, before the [TtsService] is disposed.
  ///
  /// Car Mode itself needs no teardown — it is an overlay over the reader's own
  /// Scaffold, so nothing is constructed or disposed on the way in or out, and
  /// the speech it drives is the reader's own, stopped by the reader's own
  /// `dispose`. The timers and the inhibitor do need it: they are the only
  /// things here that outlive the widget tree if left alone, and a machine
  /// unable to idle after the reader is gone is the one failure a user would
  /// never trace back to this app.
  void disposePlayback() {
    tts.removeListener(_notifyRemote);
    PlaybackRemote.instance.release(_remote);
    _skipDebounce?.cancel();
    _rateDebounce?.cancel();
    tts.onBoundaryStop = null;
    _lifecycle?.dispose();
    _pause.dispose();
    _sleep.removeListener(_onSleepTick);
    _sleep.dispose();
    unawaited(Wakeful.release());
  }

  // ── the sleep endings ──

  Future<void> _onSleepExpired() async {
    if (!mounted) return;
    // Nothing has started yet, or the engine speaks a whole page in one process
    // and has no sentence boundary to end on: stopping now is the honest ending.
    if (tts.isPreparing || !tts.canStopCleanly) {
      await tts.stop();
    } else {
      tts.stopAfterCurrentSegment();
    }
    // The fade left the volume down and nothing else restores it until the next
    // speak(). Without this the app is silently mute rather than asleep.
    await tts.setVolume(1.0);
    if (settings.sleepStopsMusic) await music.stop();
    if (settings.sleepPausesMpris) await MprisControl.pause();
    await Wakeful.release();

    // Deliberately no page turn and no stats.recordPage(): the pages after this
    // one were not read, and the cursor stays where the voice stopped.
    final at = _lastSpoken;
    if (at != null) {
      await settings.setSleepStop(book.id, _spokenPage ?? page, at);
    }
    if (mounted) setState(() {});
  }

  /// Speech ended exactly where we asked it to.
  ///
  /// [TtsService.onPageFinished] is deliberately not fired for a boundary stop,
  /// so auto-advance stays put; this only refreshes the transport controls.
  void _onBoundaryStop() {
    if (_pause.pending == PauseAt.sentence) unawaited(_pauseAfterSentence());
    if (mounted) setState(() {});
  }

  /// Tell the timer a page has been read out, and report whether that ended the
  /// session. Auto-advance must call this before turning the page.
  ///
  /// The duration ending arrives through [SleepTimer.onExpire]; the end-of-page
  /// and end-of-chapter endings can only be recognised here, because only the
  /// reader knows a page has finished and where the chapters are. Both latch
  /// through the same [SleepTimer.hasExpired] everything else checks.
  bool sleepEndsHere() {
    // Recomputed from where the reader actually is, so end-of-chapter
    // re-targets for free: skip into a new chapter with it armed and it means
    // *that* chapter's end.
    _sleep.pageFinished(isChapterEnd: !chapters.sameSection(page, page + 1));
    return _sleep.hasExpired;
  }

  /// Whether auto-advance may turn the page now that one has been read out.
  bool mayAdvance() {
    // The latch covers the window between this firing and speech restarting: a
    // timer expiring in there would stop an engine that is already idle, and
    // the queued advance would speak anyway — all night.
    if (!mounted || _sleep.hasExpired) return false;
    // TtsService reports "stopped" one line before it reports "page finished",
    // so syncSleepHold has already held the timer by the time we get here — and
    // SleepTimer.pageFinished is ignored while held. Lift that for the endings
    // with no clock to freeze, or they never fire at all and the book reads on
    // all night. Car Mode's hold is deliberate and stays: it exists so a
    // section ending cannot silence the audio mid-drive.
    if (_sleep.mode != SleepMode.duration &&
        !(_carMode && settings.sleepHoldInCar)) {
      _sleep.resume();
    }
    // The end-of-page and end-of-chapter endings land here, on the same latch
    // the duration ending sets.
    if (sleepEndsHere()) return false;
    // A pause asked for at the end of the page — or of its last sentence.
    if (_pause.pending != PauseAt.none) {
      if (page < pageCount) unawaited(speakAt(page + 1, 0, resume: false));
      _beginPause(moved: true);
      return false;
    }
    return true;
  }

  /// Keep the countdown honest: it may only drain while the voice is running.
  ///
  /// A timer that keeps counting while you fiddle with the voice picker is a
  /// bug. One that expires mid-drive silences the audio for no visible reason,
  /// and the driver's next move is to look at the phone to find out why — a
  /// hazard Car Mode itself would have manufactured.
  ///
  /// Called from the host's TTS listener, so every start, stop and pause routes
  /// through one place rather than a hold/resume pair per call site.
  void syncSleepHold() {
    // Every start routes through here too, so nothing that begins speaking has
    // to remember that the book is no longer paused.
    if (tts.isSpeaking && _pause.isPaused) _endPause();
    if (!_sleep.isArmed) return;
    final shouldHold = !tts.isSpeaking || (_carMode && settings.sleepHoldInCar);
    if (shouldHold) {
      _sleep.hold();
    } else {
      _sleep.resume();
    }
  }

  /// Extend the countdown from Car Mode, or start one. False means the cap was
  /// reached, which the caller turns into the "refused" haptic.
  Future<bool> addSleep(Duration extra) async {
    const cap = Duration(hours: 3);
    if (_sleep.mode == SleepMode.duration) {
      if (_sleep.remaining + extra > cap) return false;
      _sleep.extend(extra);
    } else {
      // No countdown to move — an end-of-chapter ending, or nothing armed. The
      // driver asked for minutes, so give them minutes; arm replaces by design.
      _sleep.arm(SleepMode.duration,
          total: extra, fadeSeconds: settings.sleepFadeSeconds);
    }
    syncSleepHold();
    if (mounted) setState(() {});
    return true;
  }

  void cancelSleep() {
    // cancel() lifts any fade in progress through onFadeTick, so the volume
    // comes back on its own.
    _sleep.cancel();
    if (mounted) setState(() {});
  }

  /// A book the timer closed reopens with an offer to pick up where the voice
  /// stopped, rewound a little because nobody remembers the last thing they
  /// heard before falling asleep.
  void _offerSleepResume() {
    final slept = ReadingAnchor.decode(settings.sleepStop(book.id));
    final paused = ReadingAnchor.decode(settings.pausedAt(book.id));
    final anchor = slept ?? paused;
    if (anchor == null) return;
    unawaited(settings.clearPausedAt(book.id));
    // Used once, whatever the user does with it: an offer that reappears on
    // every open is a nag, and the position only means anything for the night
    // it was written.
    unawaited(settings.clearSleepStop(book.id));
    final at = anchor.rewound(settings.sleepRewindSentences);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(slept != null
            ? 'The sleep timer stopped on page ${at.page}.'
            : 'You paused on page ${at.page}.'),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: 'Resume',
          onPressed: () =>
              unawaited(speakAt(at.page, at.sentence, resume: true)),
        ),
      ));
    });
  }

  // ── the reading cursor ──

  /// Record where a speech run starts.
  ///
  /// The page is passed explicitly because [page] still reports the old one
  /// until the viewer catches up with a programmatic turn.
  void noteSpeechStart(int pageNumber, int sentence) {
    _spokenPage = pageNumber;
    _lastSpoken = sentence;
  }

  /// Record the sentence now being spoken.
  ///
  /// Set-only by design. `stop()` reports a null segment to clear the
  /// highlight, and pause *is* stop on Linux, so letting that null through here
  /// would destroy the very position Play needs to resume from.
  void noteSpoken(int sentence) {
    // Engines with no clean boundary to stop on are paused as the next
    // sentence begins, which is the first we hear of the last one ending.
    final next = _lastSpoken != null && sentence > _lastSpoken!;
    if (next && _pause.pending == PauseAt.sentence && !tts.canStopCleanly) {
      _lastSpoken = sentence;
      unawaited(pausePlayback());
      return;
    }
    _lastSpoken = sentence;
    _saveAnchor(sentence);
  }

  /// Persist the position while a timer is armed, so a machine killed overnight
  /// still reopens where the voice stopped.
  ///
  /// Only while armed: otherwise this is a disk write per sentence for a
  /// position `lastPage` already covers. Throttled, because only the last one
  /// written before the machine goes quiet ever matters.
  void _saveAnchor(int sentence) {
    if (!_sleep.isArmed) return;
    final now = DateTime.now();
    final last = _anchorSavedAt;
    if (last != null && now.difference(last) < const Duration(seconds: 5)) {
      return;
    }
    _anchorSavedAt = now;
    unawaited(settings.setSleepStop(book.id, _spokenPage ?? page, sentence));
  }

  // ── pause ──

  /// What every play/pause control does, wherever it is.
  Future<void> togglePlay() async {
    if (tts.isSpeaking) return pausePlayback();
    if (_pause.isPaused) return resumePlayback();
    return startPlayback();
  }

  /// Pause here. With [resumeAfter], carry on again by itself after that long.
  Future<void> pausePlayback({Duration? resumeAfter}) async {
    if (tts.isSpeaking) {
      await tts.pause();
      if (!mounted) return;
      _beginPause();
    }
    if (_pause.isPaused && resumeAfter != null) _pause.resumeIn(resumeAfter);
  }

  void _beginPause({bool moved = false}) {
    _pause.begin(moved: moved);
    final at = _lastSpoken;
    if (at != null) {
      unawaited(settings.setPausedAt(book.id, _spokenPage ?? page, at));
    }
    if (settings.pauseStopsMusic) unawaited(music.stop());
    syncSleepHold();
    if (mounted) setState(() {});
  }

  void _endPause() {
    _hiddenPause = false;
    _pause.end();
    unawaited(settings.clearPausedAt(book.id));
  }

  /// Carry on from a pause: exactly where the voice stopped after a short one,
  /// a little earlier after a long one, per [SettingsService.pauseRewind].
  Future<void> resumePlayback() async {
    if (!_pause.isPaused) return;
    final rewind = _pause.sentencesToRewind(settings.pauseRewind);
    sleep.clearExpiry();
    // Turned to another page meanwhile: read what is being looked at.
    if (_spokenPage != page) {
      await tts.stop();
      return startPlayback();
    }
    if (tts.isPaused && rewind == 0) return tts.resume();
    await tts.stop();
    if (!mounted) return;
    // No sentences to count back through, e.g. a scanned page.
    if (sentenceCount == 0) return startPlayback();
    final from = (resumeSentence - rewind).clamp(0, sentenceCount - 1);
    await speakAt(page, from, resume: true);
  }

  /// Stop, and forget the place: the next Play starts the page again.
  Future<void> stopPlayback() async {
    await tts.stop();
    if (!mounted) return;
    _endPause();
    _pause.pauseAt(PauseAt.none);
    _lastSpoken = null;
    if (mounted) setState(() {});
  }

  /// Start the page over.
  Future<void> restartPage() async {
    await stopPlayback();
    if (mounted) await startPlayback();
  }

  /// Pause at the end of the sentence or page being read, or call that off.
  void schedulePause(PauseAt at) {
    if (at != PauseAt.none && !tts.isSpeaking) return;
    // Asking twice takes it back.
    final wanted = _pause.pending == at ? PauseAt.none : at;
    _pause.pauseAt(wanted);
    if (wanted == PauseAt.sentence && tts.canStopCleanly) {
      tts.stopAfterCurrentSegment();
    } else {
      tts.cancelBoundaryStop();
    }
    if (mounted) setState(() {});
  }

  /// The neural pipeline stops itself between sentences; move on to the one
  /// it was about to read, and wait there.
  Future<void> _pauseAfterSentence() async {
    final next = (_lastSpoken ?? -1) + 1;
    if (next < sentenceCount) {
      await speakAt(page, next, resume: false);
    } else if (page < pageCount) {
      await speakAt(page + 1, 0, resume: false);
    }
    if (mounted) _beginPause(moved: true);
  }

  /// Moving while paused: what was frozen is no longer where we are.
  Future<void> _dropFrozen() async {
    if (!_pause.isPaused) return;
    _pause.moved();
    if (tts.isPaused) await tts.stop();
  }

  // ── transport, shared by Car Mode and the ordinary chrome ──

  Future<void> skipSentences(int delta) async {
    if (delta == 0) return;
    _pendingSkip += delta;
    // Every skip throws the whole look-ahead window away and restarts
    // synthesis, so four fast taps would be four full restarts and four gaps of
    // silence. The caller has already given its own feedback, so the control
    // still feels instant; the audio catches up once.
    _skipDebounce?.cancel();
    _skipDebounce = Timer(const Duration(milliseconds: 350), _applySkip);
  }

  Future<void> _applySkip() async {
    final delta = _pendingSkip;
    _pendingSkip = 0;
    if (delta == 0 || !mounted) return;
    await _dropFrozen();
    if (!mounted) return;

    final resume = tts.isSpeaking;
    final target = resumeSentence + delta;
    final count = sentenceCount;

    // Nothing split yet, so there is no boundary to reason about; speakAt
    // clamps once the sentences arrive.
    if (count == 0) {
      return speakAt(page, target < 0 ? 0 : target, resume: resume);
    }
    if (target >= 0 && target < count) {
      return speakAt(page, target, resume: resume);
    }
    if (target < 0) {
      if (page <= 1) return speakAt(page, 0, resume: resume);
      // The overflow carries and stays negative, so it counts back from the end
      // of the previous page. That is what makes the skip exactly reversible
      // across a boundary.
      return speakAt(page - 1, target, resume: resume);
    }
    if (page >= pageCount) return speakAt(page, count - 1, resume: resume);
    return speakAt(page + 1, target - count, resume: resume);
  }

  Future<void> jumpPages(int delta) async {
    if (delta == 0 || pageCount <= 0) return;
    final target = (page + delta).clamp(1, pageCount);
    if (target == page) return;
    // A page jump supersedes any sentence skip still waiting to fire.
    _skipDebounce?.cancel();
    _pendingSkip = 0;
    await _dropFrozen();
    if (!mounted) return;
    await speakAt(target, 0, resume: tts.isSpeaking);
  }

  /// Change the speech rate and re-start the current sentence at it.
  ///
  /// Piper reads the rate when a chunk is rendered, and up to `lookAhead + 1`
  /// chunks are already rendered or queued — so without the restart the change
  /// lands three sentences later, or never, and the user changes it again and
  /// overshoots. Re-hearing one sentence is much the cheaper mistake.
  Future<void> setSpeechRate(double rate) async {
    await tts.setRate(rate);
    unawaited(settings.setRateFor(book.id, tts.rate));
    _rateDebounce?.cancel();
    // Frozen audio is at the old speed; resuming re-reads its sentence instead.
    if (tts.isPaused) await tts.stop();
    if (tts.isSpeaking) {
      _rateDebounce = Timer(const Duration(milliseconds: 400), () {
        if (mounted) unawaited(speakAt(page, resumeSentence, resume: true));
      });
    }
    if (mounted) setState(() {});
  }

  /// Step the speech rate [steps] rungs along Car Mode's speed ladder.
  ///
  /// The ladder rather than a fixed increment, so ↑/↓ in the reader and in Car
  /// Mode land on the same named speeds (1.0×, 1.25×, …) instead of two scales.
  Future<void> nudgeRate(int steps) async {
    final i = (carSpeedIndex(tts.rate) + steps)
        .clamp(0, kCarSpeedLadder.length - 1);
    final target = kCarSpeedLadder[i].rate;
    if (target != tts.rate) await setSpeechRate(target);
  }

  // ── Car Mode ──

  void enterCarMode() {
    if (_carMode) return;
    onCarModeChanged(true);
    setState(() => _carMode = true);
    // Only while the overlay is up. The countdown is the one thing on it that
    // changes without the reader changing, and off the overlay a listener here
    // would repaint the viewer once a second for a clock.
    _sleep.addListener(_onSleepTick);
    syncSleepHold();
    if (settings.carKeepAwake) unawaited(Wakeful.acquire());
  }

  void exitCarMode() {
    if (!_carMode) return;
    onCarModeChanged(false);
    setState(() => _carMode = false);
    _sleep.removeListener(_onSleepTick);
    syncSleepHold();
    unawaited(Wakeful.release());
  }

  void _onSleepTick() {
    if (mounted) setState(() {});
  }

  /// The driving surface, mounted as a sibling of the reader's own body.
  ///
  /// It is handed the reader's [TtsService] and a set of callbacks, never a way
  /// to build its own: two instances in one process render Piper chunks to
  /// byte-identical temp paths and eat each other's audio.
  Widget carOverlay() => CarModeScreen(
        tts: tts,
        title: bookTitle,
        page: page,
        pageCount: pageCount,
        onPlayPause: () => unawaited(togglePlay()),
        onSkipSentence: (delta) => unawaited(skipSentences(delta)),
        onSkipPage: (delta) => unawaited(jumpPages(delta)),
        onExit: exitCarMode,
        onSetRate: setSpeechRate,
        onBookmark: bookmarkHere,
        onAddSleep: addSleep,
        onCancelSleep: cancelSleep,
        isBookmarked: isBookmarkedHere,
        // Only a countdown has time left to show; the end-of-section endings
        // have no knowable length.
        sleepRemaining:
            _sleep.mode == SleepMode.duration ? _sleep.remaining : null,
        sleepHeld: _sleep.isHeld,
        sentence: currentSentence,
        showSentence: settings.carShowText,
        busy: busyMessage,
        haptics: settings.carHaptics,
      );

  void openSleepSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SleepSheet(
        settings: settings,
        timer: _sleep,
        chapters: chapters,
      ),
    ).then((_) {
      if (!mounted) return;
      syncSleepHold();
      setState(() {});
    });
  }

  /// The countdown for the app bar.
  ///
  /// Only this listens to the timer while the reader is on screen. A listener
  /// at screen level would rebuild the whole viewer and re-run its paint
  /// callbacks once a second, for a clock.
  Widget sleepChip() => ListenableBuilder(
        listenable: _sleep,
        builder: (context, _) => _sleep.isArmed
            ? SleepChip(timer: _sleep, onTap: openSleepSheet)
            : const SizedBox.shrink(),
      );
}
