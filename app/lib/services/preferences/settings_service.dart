import 'package:audiobook_reader/models/annotation.dart';
import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/models/book_language.dart';
import 'package:audiobook_reader/models/bookmark.dart';
import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';
import 'package:audiobook_reader/services/playback/pause_controller.dart';
import 'package:audiobook_reader/services/playback/sleep_timer.dart';
import 'package:audiobook_reader/services/speech/neural_speech.dart';
import 'package:audiobook_reader/services/speech/pronunciations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App settings and API keys.
///
/// Keys go in the platform secure store (Keychain / Keystore / libsecret), never
/// in SharedPreferences and never in a file in the repo. Everything else — the
/// library path, provider choice, per-book type overrides — is ordinary prefs.
class SettingsService {
  static const _kLibraryPath = 'library_path';
  static const _kProviderId = 'provider_id';
  static const _kModel = 'model';
  static const _kTypeOverride = 'type_override:';
  static const _kClassified = 'classified:';

  static const _secure = FlutterSecureStorage();

  final SharedPreferences _prefs;
  SettingsService(this._prefs);

  static Future<SettingsService> load() async =>
      SettingsService(await SharedPreferences.getInstance());

  // ── library ──
  String? get libraryPath => _prefs.getString(_kLibraryPath);
  Future<void> setLibraryPath(String path) => _prefs.setString(_kLibraryPath, path);

  // ── provider ──
  String get providerId => _prefs.getString(_kProviderId) ?? 'auto';
  Future<void> setProviderId(String id) => _prefs.setString(_kProviderId, id);

  /// Model for [providerId]. Stored per provider, because a model name is
  /// meaningless across providers — an Ollama tag is not a Gemini model.
  String? modelFor(String providerId) => _prefs.getString('$_kModel:$providerId');
  Future<void> setModelFor(String providerId, String model) =>
      _prefs.setString('$_kModel:$providerId', model);

  /// Where the user's own AI server is, if they run one.
  String? get localServerUrl => _prefs.getString('local_server_url');
  Future<void> setLocalServerUrl(String url) =>
      _prefs.setString('local_server_url', url);

  /// Whether Auto may use this cloud provider. Asked once, the first time it
  /// would: a saved key says the provider may be used, not that Auto may pick
  /// it without saying so.
  bool autoMayUse(String providerId) =>
      _prefs.getBool('auto_may_use:$providerId') ?? false;
  Future<void> setAutoMayUse(String providerId) =>
      _prefs.setBool('auto_may_use:$providerId', true);

  // ── API keys (secure store only) ──
  Future<String?> getKey(String keyName) => _secure.read(key: keyName);

  Future<void> setKey(String keyName, String value) => value.trim().isEmpty
      ? _secure.delete(key: keyName)
      : _secure.write(key: keyName, value: value.trim());

  Future<bool> hasKey(String? keyName) async {
    if (keyName == null) return true; // provider needs no key (Ollama)
    final v = await _secure.read(key: keyName);
    return v != null && v.isNotEmpty;
  }

  // ── reading position ──
  /// Last page read, so a book reopens where it was left rather than at page 1.
  int? lastPage(String bookId) => _prefs.getInt('last_page:$bookId');

  Future<void> setLastPage(String bookId, int page) =>
      _prefs.setInt('last_page:$bookId', page);

  /// Total pages, cached at first open so the library can show progress without
  /// opening every PDF.
  int? pageCount(String bookId) => _prefs.getInt('page_count:$bookId');

  Future<void> setPageCount(String bookId, int count) =>
      _prefs.setInt('page_count:$bookId', count);

  // ── AI mode ──
  /// Remembered across sessions: someone preparing for interviews wants that
  /// mode every time, not a summary they must re-select.
  AiMode get aiMode {
    final v = _prefs.getString('ai_mode');
    return AiMode.values.firstWhere((m) => m.name == v,
        orElse: () => AiMode.summary);
  }

  Future<void> setAiMode(AiMode mode) => _prefs.setString('ai_mode', mode.name);

  /// Kept apart from [aiMode]: a deck wants explaining, and choosing Teach for
  /// a lesson should not turn every novel into lesson plans, nor the other way
  /// round.
  AiMode get slidesAiMode {
    final v = _prefs.getString('ai_mode_slides');
    return AiMode.values.firstWhere((m) => m.name == v,
        orElse: () => AiMode.explain);
  }

  Future<void> setSlidesAiMode(AiMode mode) =>
      _prefs.setString('ai_mode_slides', mode.name);

  SummaryLength get summaryLength {
    final v = _prefs.getString('summary_length');
    return SummaryLength.values.firstWhere((l) => l.name == v,
        orElse: () => SummaryLength.standard);
  }

  Future<void> setSummaryLength(SummaryLength length) =>
      _prefs.setString('summary_length', length.name);

  // ── bookmarks ──
  List<Bookmark> bookmarks(String bookId) =>
      Bookmark.decode(_prefs.getString('bookmarks:$bookId'));

  Future<void> setBookmarks(String bookId, List<Bookmark> bookmarks) =>
      _prefs.setString('bookmarks:$bookId', Bookmark.encode(bookmarks));

  Future<void> addBookmark(String bookId, Bookmark bookmark) async {
    final list = bookmarks(bookId).toList()
      // One bookmark per page: adding again on the same page updates it rather
      // than stacking duplicates the user must clean up.
      ..removeWhere((b) => b.page == bookmark.page)
      ..add(bookmark)
      ..sort((a, b) => a.page.compareTo(b.page));
    await setBookmarks(bookId, list);
  }

  Future<void> removeBookmark(String bookId, int page) async {
    final list = bookmarks(bookId).toList()..removeWhere((b) => b.page == page);
    await setBookmarks(bookId, list);
  }

  bool isBookmarked(String bookId, int page) =>
      bookmarks(bookId).any((b) => b.page == page);

  // ── annotations & notes ──
  List<Annotation> annotations(String bookId) =>
      Annotation.decode(_prefs.getString('annotations:$bookId'));

  Future<void> setAnnotations(String bookId, List<Annotation> items) =>
      _prefs.setString('annotations:$bookId', Annotation.encode(items));

  Future<void> addAnnotation(String bookId, Annotation a) async {
    final list = annotations(bookId).toList()
      ..removeWhere((x) => x.id == a.id) // editing replaces in place
      ..add(a)
      ..sort((x, y) => x.page.compareTo(y.page));
    await setAnnotations(bookId, list);
  }

  Future<void> removeAnnotation(String bookId, String id) async {
    final list = annotations(bookId).toList()..removeWhere((a) => a.id == id);
    await setAnnotations(bookId, list);
  }

  int annotationCount(String bookId) => annotations(bookId).length;

  // ── favourites ──
  Set<String> get favourites =>
      (_prefs.getStringList('favourites') ?? const []).toSet();

  bool isFavourite(String bookId) => favourites.contains(bookId);

  Future<void> toggleFavourite(String bookId) async {
    final set = favourites;
    set.contains(bookId) ? set.remove(bookId) : set.add(bookId);
    await _prefs.setStringList('favourites', set.toList());
  }

  // ── recently opened ──
  /// Most recent first, capped so the list stays a shortcut rather than history.
  List<String> get recentBooks =>
      _prefs.getStringList('recent_books') ?? <String>[];

  Future<void> markOpened(String bookId) async {
    final list = recentBooks.toList()
      ..remove(bookId)
      ..insert(0, bookId);
    await _prefs.setStringList('recent_books', list.take(12).toList());
  }

  // ── background audio ──
  String? get musicFolder => _prefs.getString('music_folder');
  Future<void> setMusicFolder(String path) =>
      _prefs.setString('music_folder', path);

  // ── sleep timer ──
  /// The last duration chosen, pre-selected next time. Re-arming the same
  /// stretch every night is the common case and deserves to be one tap.
  int get sleepMinutes => _prefs.getInt('sleep_minutes') ?? 30;
  Future<void> setSleepMinutes(int minutes) =>
      _prefs.setInt('sleep_minutes', minutes.clamp(1, 24 * 60));

  /// The last mode chosen. [SleepMode.off] is never stored — cancelling a timer
  /// says nothing about what the user wants next time.
  SleepMode get sleepMode {
    final v = _prefs.getString('sleep_mode');
    return SleepMode.values.firstWhere(
        (m) => m.name == v && m != SleepMode.off,
        orElse: () => SleepMode.duration);
  }

  Future<void> setSleepMode(SleepMode mode) async {
    if (mode == SleepMode.off) return;
    await _prefs.setString('sleep_mode', mode.name);
  }

  /// How long the voice takes to fade out before the timer stops it. Zero cuts
  /// it dead, which some people prefer and everyone else finds alarming.
  int get sleepFadeSeconds => _prefs.getInt('sleep_fade_seconds') ?? 30;
  Future<void> setSleepFadeSeconds(int seconds) =>
      _prefs.setInt('sleep_fade_seconds', seconds.clamp(0, 120));

  /// Sentences to step back when picking a book up after a sleep stop. Nobody
  /// remembers the last thing they heard before dropping off.
  int get sleepRewindSentences => _prefs.getInt('sleep_rewind_sentences') ?? 2;
  Future<void> setSleepRewindSentences(int count) =>
      _prefs.setInt('sleep_rewind_sentences', count.clamp(0, 10));

  /// Stop our own background music too. On by default: silencing the voice and
  /// leaving the playlist running all night is not a sleep timer.
  bool get sleepStopsMusic => _prefs.getBool('sleep_stops_music') ?? true;
  Future<void> setSleepStopsMusic(bool value) =>
      _prefs.setBool('sleep_stops_music', value);

  /// Pause whatever else is playing over MPRIS. Off by default — we did not
  /// start Spotify, so we do not presume to stop it.
  bool get sleepPausesMpris => _prefs.getBool('sleep_pauses_mpris') ?? false;
  Future<void> setSleepPausesMpris(bool value) =>
      _prefs.setBool('sleep_pauses_mpris', value);

  /// Freeze the timer while Car Mode is on. On by default: audio cutting out
  /// mid-drive for no visible reason makes the driver look at the phone to find
  /// out why, which is the one thing Car Mode exists to prevent.
  bool get sleepHoldInCar => _prefs.getBool('sleep_hold_in_car') ?? true;
  Future<void> setSleepHoldInCar(bool value) =>
      _prefs.setBool('sleep_hold_in_car', value);

  /// Where a sleep timer stopped, as `"page:sentence"` — `ReadingAnchor`'s
  /// encoding, kept as a plain string so services need not know about the UI.
  ///
  /// Deliberately not a [Bookmark]: [addBookmark] replaces same-page entries,
  /// so recording this as one would silently eat a bookmark the user placed on
  /// purpose. The *running* timer is never persisted — waking to a twelve-hour
  /// expired countdown is nonsense — but where it left off is worth keeping,
  /// for the resume offered when the book is next opened.
  String? sleepStop(String bookId) => _prefs.getString('sleep_stop:$bookId');

  Future<void> setSleepStop(String bookId, int page, int sentence) =>
      _prefs.setString('sleep_stop:$bookId', '$page:$sentence');

  Future<void> clearSleepStop(String bookId) =>
      _prefs.remove('sleep_stop:$bookId');

  // ── pause ──
  /// How far to step back when playback resumes.
  PauseRewind get pauseRewind => PauseRewind.values.firstWhere(
      (r) => r.name == _prefs.getString('pause_rewind'),
      orElse: () => PauseRewind.auto);
  Future<void> setPauseRewind(PauseRewind value) =>
      _prefs.setString('pause_rewind', value.name);

  /// Light each word as it is spoken, inside the sentence's highlight. On by
  /// default; some readers find a highlight that moves every word distracting.
  bool get wordHighlight => _prefs.getBool('word_highlight') ?? true;
  Future<void> setWordHighlight(bool value) =>
      _prefs.setBool('word_highlight', value);

  /// Pause while a highlight or note is being written, then carry on.
  bool get pauseForNotes => _prefs.getBool('pause_for_notes') ?? true;
  Future<void> setPauseForNotes(bool value) =>
      _prefs.setBool('pause_for_notes', value);

  /// Pause when the window is hidden. Off by default: listening with the app
  /// out of sight is what an audiobook is for.
  bool get pauseWhenHidden => _prefs.getBool('pause_when_hidden') ?? false;
  Future<void> setPauseWhenHidden(bool value) =>
      _prefs.setBool('pause_when_hidden', value);

  /// Stop the background music whenever the voice pauses.
  bool get pauseStopsMusic => _prefs.getBool('pause_stops_music') ?? false;
  Future<void> setPauseStopsMusic(bool value) =>
      _prefs.setBool('pause_stops_music', value);

  /// Where the book was left paused, as `"page:sentence"`. Cleared on resume.
  String? pausedAt(String bookId) => _prefs.getString('paused_at:$bookId');
  Future<void> setPausedAt(String bookId, int page, int sentence) =>
      _prefs.setString('paused_at:$bookId', '$page:$sentence');
  Future<void> clearPausedAt(String bookId) =>
      _prefs.remove('paused_at:$bookId');

  // ── updates ──
  /// Look for a new version once a day. On by default; it only asks GitHub
  /// which version is newest, and sends nothing about the user or their books.
  bool get updatesAuto => _prefs.getBool('updates_auto') ?? true;
  Future<void> setUpdatesAuto(bool value) =>
      _prefs.setBool('updates_auto', value);

  DateTime? get updatesCheckedAt {
    final ms = _prefs.getInt('updates_checked_at');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setUpdatesCheckedAt(DateTime when) =>
      _prefs.setInt('updates_checked_at', when.millisecondsSinceEpoch);

  /// A version the user chose to skip, so it is not offered again.
  String? get skippedVersion => _prefs.getString('updates_skipped');
  Future<void> setSkippedVersion(String version) =>
      _prefs.setString('updates_skipped', version);

  // ── car mode ──
  /// Keep the screen on in Car Mode. On by default: a screen that sleeps while
  /// driving means fumbling to wake it, which is the situation Car Mode exists
  /// to avoid.
  bool get carKeepAwake => _prefs.getBool('car_keep_awake') ?? true;
  Future<void> setCarKeepAwake(bool value) =>
      _prefs.setBool('car_keep_awake', value);

  /// Show the sentence being read. Off by default — text is exactly what a
  /// driver should not be reading.
  bool get carShowText => _prefs.getBool('car_show_text') ?? false;
  Future<void> setCarShowText(bool value) =>
      _prefs.setBool('car_show_text', value);

  /// Confirm taps by feel, so a control can be used without looking at it.
  bool get carHaptics => _prefs.getBool('car_haptics') ?? true;
  Future<void> setCarHaptics(bool value) =>
      _prefs.setBool('car_haptics', value);

  // ── voice ──
  /// Chosen Piper voice, remembered across sessions.
  String? get voice => _prefs.getString('tts_voice');
  /// [language] is what the voice speaks, when known; the choice is then also
  /// remembered as the narrator for that language.
  Future<void> setVoice(String name, {BookLanguage? language}) async {
    await _prefs.setString('tts_voice', name);
    if (language != null) {
      await _prefs.setString('tts_voice_lang:${language.code}', name);
    }
  }

  /// The voice for one book: its own choice, else the last voice picked
  /// anywhere. A narrator chosen for one novel should not follow the user into
  /// a textbook, but a new book should start with the voice they like.
  String? voiceFor(String bookId) =>
      _prefs.getString('tts_voice:$bookId') ?? voice;

  Future<void> setVoiceFor(String bookId, String name,
      {BookLanguage? language}) async {
    await _prefs.setString('tts_voice:$bookId', name);
    await setVoice(name, language: language);
  }

  /// The narrator to read [bookId] with, out of [available]: the book's own
  /// choice, else one that speaks the book's language (see
  /// [NeuralSpeech.pick]). For a book whose language is unknown or matches the
  /// usual voice this is [voiceFor], as it always was.
  String? narratorFor(String bookId, List<String> available) {
    final language = bookLanguage(bookId);
    return NeuralSpeech.pick(
      language: language,
      available: available,
      bookVoice: bookVoice(bookId),
      lastVoice: voice,
      languageVoice: language == null ? null : voiceForLanguage(language),
    );
  }

  /// The voice chosen in this book itself, without the global fallback: an
  /// explicit choice, which beats any guess from the book's language.
  String? bookVoice(String bookId) => _prefs.getString('tts_voice:$bookId');

  /// The narrator last chosen for [language], so a Spanish book after an
  /// English one gets back the Spanish narrator the user liked.
  String? voiceForLanguage(BookLanguage language) =>
      _prefs.getString('tts_voice_lang:${language.code}');

  /// The language a book is read in: the user's choice, else what was
  /// detected, else null for "not known".
  BookLanguage? bookLanguage(String bookId) =>
      languageOverride(bookId) ??
      BookLanguage.fromCode(_prefs.getString('lang_detected:$bookId'));

  BookLanguage? languageOverride(String bookId) =>
      BookLanguage.fromCode(_prefs.getString('lang_override:$bookId'));

  Future<void> setLanguageOverride(String bookId, BookLanguage language) =>
      _prefs.setString('lang_override:$bookId', language.code);

  /// Whether detection already ran for this book. Detection reads several
  /// pages, so it runs once; "unknown" is remembered too (as an empty code).
  bool languageDetected(String bookId) =>
      _prefs.containsKey('lang_detected:$bookId');

  Future<void> cacheDetectedLanguage(String bookId, BookLanguage? language) =>
      _prefs.setString('lang_detected:$bookId', language?.code ?? '');

  /// Speech rate for one book (TtsService's 0.1–1.0 scale), or null before it
  /// was ever changed there. Kept per book only: a textbook read slowly and a
  /// thriller read fast are both the norm, and a global rate would make every
  /// switch between them a re-adjustment.
  double? rateFor(String bookId) => _prefs.getDouble('tts_rate:$bookId');

  Future<void> setRateFor(String bookId, double rate) =>
      _prefs.setDouble('tts_rate:$bookId', rate.clamp(0.1, 1.0));

  /// Words the voice gets wrong, as the user typed them (`term = spoken as`
  /// lines). Kept as text rather than a map so comments and order survive.
  String get pronunciationsText => _prefs.getString('pronunciations') ?? '';
  Map<String, String> get pronunciations =>
      Pronunciations.parse(pronunciationsText);
  Future<void> setPronunciationsText(String text) =>
      _prefs.setString('pronunciations', text);

  // ── appearance ──
  bool get nightMode => _prefs.getBool('night_mode') ?? false;
  Future<void> setNightMode(bool value) => _prefs.setBool('night_mode', value);

  /// The text reader's widest line, in logical pixels. A measure people choose
  /// for themselves: some read best in a narrow column, others want the whole
  /// width of a large monitor.
  double get readerWidth => _prefs.getDouble('reader_width') ?? 720;
  Future<void> setReaderWidth(double value) => _prefs.setDouble('reader_width', value);

  /// Line height as a multiple of the font size.
  double get readerLineHeight => _prefs.getDouble('reader_line_height') ?? 1.7;
  Future<void> setReaderLineHeight(double value) =>
      _prefs.setDouble('reader_line_height', value);

  // ── book type ──
  /// A user override wins permanently over auto-detection.
  BookType? typeOverride(String bookId) {
    final v = _prefs.getString('$_kTypeOverride$bookId');
    if (v == null) return null;
    return BookType.values.firstWhere((t) => t.name == v,
        orElse: () => BookType.storybook);
  }

  Future<void> setTypeOverride(String bookId, BookType type) =>
      _prefs.setString('$_kTypeOverride$bookId', type.name);

  Future<void> clearTypeOverride(String bookId) =>
      _prefs.remove('$_kTypeOverride$bookId');

  /// Cached auto-detection, so a book is classified once rather than on every open.
  BookType? cachedClassification(String bookId) {
    final v = _prefs.getString('$_kClassified$bookId');
    if (v == null) return null;
    return BookType.values.firstWhere((t) => t.name == v,
        orElse: () => BookType.storybook);
  }

  Future<void> cacheClassification(String bookId, BookType type) =>
      _prefs.setString('$_kClassified$bookId', type.name);
}
