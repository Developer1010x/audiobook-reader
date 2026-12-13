import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:audiobook_reader/core/concurrency.dart';
import 'package:audiobook_reader/core/runtime_env.dart';
import 'package:audiobook_reader/services/speech/neural_speech.dart';
import 'package:audiobook_reader/services/speech/piper_tts.dart';
import 'package:audiobook_reader/services/speech/pronunciations.dart';
import 'package:audiobook_reader/services/speech/wav.dart';
import 'package:audiobook_reader/services/speech/word_timing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path/path.dart' as p;

/// Read-aloud. Uses the OS voice on every platform, so nothing is sent anywhere —
/// and it never touches an LLM.
///
/// **Linux needs its own path.** flutter_tts ships implementations for Android,
/// iOS, macOS, Windows and web, but *not* Linux — calling it there fails silently,
/// which looks exactly like a broken Play button. On Linux we drive
/// speech-dispatcher (`spd-say`) directly instead.
class TtsService extends ChangeNotifier {
  /// One per process, whoever is speaking.
  ///
  /// Each `FlutterTts()` takes over the plugin's only callback channel, so a
  /// second one (the AI panel reads its answers aloud) would silently stop the
  /// reader ever hearing that its page had finished.
  static final FlutterTts _tts = FlutterTts();

  /// Who the system voice is speaking for, and so whose callbacks these are.
  static TtsService? _owner;
  static bool _handlersSet = false;

  /// The spd-say or Piper player process currently speaking.
  Process? _linuxProcess;

  bool _speaking = false;
  bool _paused = false;
  bool _preparing = false;
  double _rate = 0.5;

  /// Piper voice name; null means the first installed voice.
  String? _voice;

  /// The user's pronunciation fixes, applied to everything spoken.
  Map<String, String> pronunciations = const {};

  final bool _preferNeural;

  /// Bumped on every speak/stop, so a superseded chunk pipeline exits quietly.
  int _session = 0;

  /// Playback volume, 0..1. Used by the sleep timer to fade out rather than
  /// cutting off mid-word, which wakes people up instead of letting them go.
  double _volume = 1.0;

  /// Set when the sleep timer asks to stop at the next sentence boundary.
  bool _stopAtBoundary = false;

  /// Fired when a boundary stop actually takes effect, so the caller can record
  /// where the voice ended rather than guessing.
  void Function()? onBoundaryStop;

  /// How many chunks are rendered *ahead* of the one currently playing.
  ///
  /// Rendering a single chunk ahead is enough only while synthesis is faster
  /// than playback; a long sentence, a larger voice model or a busy machine
  /// tips that over and the gap between chunks is audible. Two absorbs the
  /// wobble. Much more would burn CPU and disk on audio nobody hears when the
  /// user stops after the first sentence.
  static const defaultLookAhead = 2;

  int _lookAhead = defaultLookAhead;

  int get lookAhead => _lookAhead;
  set lookAhead(int value) => _lookAhead = value.clamp(1, 4);

  /// Piper spends a whole core per process, so synthesis is capped far below
  /// the CPU pool: the point of rendering ahead is unbroken audio, not a busy
  /// machine behind a page that has stopped scrolling smoothly.
  late final _SynthGate _synthGate = _SynthGate(min(2, Concurrency.cpuPool));

  /// Audible, or about to be. False while paused.
  bool get isSpeaking => _speaking && !_paused;

  /// Frozen part-way through a sentence, ready for [resume].
  bool get isPaused => _speaking && _paused;

  /// Completed by [resume] or [stop]; the pipeline waits on it between
  /// sentences, for a pause that lands while nothing is playing.
  Completer<void>? _resumed;

  /// True while Piper is synthesising and no audio is playing yet.
  bool get isPreparing => _preparing;

  /// Which engine will actually be used, for display in the UI.
  static String get engineName {
    if (NeuralSpeech.isAvailable) return NeuralSpeech.engineName;
    return _usesLinuxBackend ? 'espeak-ng (robotic)' : 'System voice';
  }

  /// Installed neural voices; empty when there are none.
  List<String> get availableVoices => NeuralSpeech.voices;

  String? get voice => _voice;
  set voice(String? value) {
    _voice = value;
    notifyListeners();
  }

  bool get usingNeural => NeuralSpeech.isAvailable && _preferNeural;

  double get rate => _rate;

  double get volume => _volume;

  /// Whether this engine can stop at a sentence boundary.
  ///
  /// Piper plays one sentence per process, so it can. speech-dispatcher is
  /// handed a whole page in one call and has no boundary to end on, and
  /// flutter_tts gives no reliable per-sentence completion either — for those,
  /// an honest hard stop beats pretending.
  bool get canStopCleanly => usingNeural;

  /// Whether [onSegment] follows the voice from sentence to sentence. The
  /// macOS voice reports each word, which is enough to tell; speech-dispatcher
  /// and the Windows voice report nothing until the page is done.
  bool get tracksSegments => usingNeural || Platform.isMacOS;

  /// Whether to report each word as well as each sentence. Some readers find
  /// a highlight hopping word to word distracting, so it can be turned off;
  /// off, no word is worked out at all.
  bool followWords = true;

  /// Called with the word now being heard, for a stronger highlight inside
  /// the sentence's. Only ever a word of the segment [onSegment] last named.
  ///
  /// The macOS voice says which word it is on. The neural voices say nothing
  /// of the kind, so there the word is estimated from how far into the
  /// sentence's audio playback has got ([WordTiming]): right to within a word
  /// most of the time, and it keeps step across pause and resume because it
  /// is driven by the same clock as the audio.
  void Function(SpokenWord word)? onWord;

  bool get _wantWords => followWords && onWord != null;

  // The sentence whose words are being followed: what was said, and what the
  // page shows.
  int _wordSegment = 0;
  String _wordSpoken = '';
  String _wordShown = '';
  SpokenWord? _lastWord;

  late final _follower = WordFollower(
      (i) => _emitWord(_wordSegment, _wordSpoken, _wordShown, i));

  void _emitWord(int segment, String spoken, String shown, int index) {
    final range = WordTiming.matchWord(spoken, shown, index);
    if (range == null) return;
    final word = SpokenWord(segment, range.$1, range.$2);
    if (word == _lastWord) return;
    _lastWord = word;
    onWord?.call(word);
  }

  void _forgetWords() {
    _follower.forget();
    _lastWord = null;
  }

  /// Finish the sentence being spoken, then stop.
  ///
  /// The gentle ending for a sleep timer: cutting off mid-clause is what makes
  /// someone open their eyes.
  void stopAfterCurrentSegment() {
    if (!canStopCleanly) {
      unawaited(stop());
      return;
    }
    _stopAtBoundary = true;
  }

  /// Take back [stopAfterCurrentSegment].
  void cancelBoundaryStop() => _stopAtBoundary = false;

  /// Set playback volume for subsequent audio.
  ///
  /// Applied to the player rather than to synthesis, so a fade costs nothing
  /// and does not invalidate chunks already rendered ahead.
  Future<void> setVolume(double value) async {
    _volume = value.clamp(0.0, 1.0);
    if (!_usesLinuxBackend) {
      await _tts.setVolume(_volume);
    }
    notifyListeners();
  }

  static bool get _usesLinuxBackend => Platform.isLinux;

  /// Whether speech can work at all here. The UI disables Play rather than
  /// offering a button that does nothing.
  static Future<bool> isAvailable() async {
    if (!_usesLinuxBackend) return true;
    return NeuralSpeech.isAvailable || RuntimeEnv.findBinary('spd-say') != null;
  }

  /// Human-readable reason speech is unavailable, for the UI to show.
  ///
  /// Only Linux can genuinely have no engine at all: macOS and Windows both
  /// ship a system voice that `flutter_tts` drives, so the only thing worth
  /// suggesting there is Piper, for a better one.
  static String get unavailableMessage {
    if (Platform.isLinux) {
      return 'No speech engine found. Install one with:\n'
          '    sudo apt install speech-dispatcher speech-dispatcher-espeak-ng\n'
          '\nOr, for a far better voice:\n${PiperTts.installMessage}';
    }
    return 'No speech engine found. The system voice should be available here; '
        'check that a voice is installed in the system settings.\n'
        '\nOr install Piper for a better one:\n${PiperTts.installMessage}';
  }

  /// Fires when a chunk finishes, so the reader can turn the page and continue.
  VoidCallback? onPageFinished;

  TtsService({@visibleForTesting bool preferNeural = true})
      : _preferNeural = preferNeural {
    if (_usesLinuxBackend || _handlersSet) return;
    _handlersSet = true;
    _tts.setCompletionHandler(() {
      final owner = _owner;
      if (owner == null) return;
      owner._systemText = null;
      owner._reset();
      owner.onSegment?.call(null);
      owner.onPageFinished?.call();
    });
    _tts.setErrorHandler((msg) => _owner?._reset());
    _tts.setProgressHandler((text, start, end, word) {
      final owner = _owner;
      if (owner != null && text == owner._systemText) owner._atOffset(start);
    });
    // No cancel handler: only our own stop() cancels, and it resets state
    // itself. The native callback lands late enough to wipe out the *next*
    // speak() instead.
  }

  // ── the system voice ──

  /// What the system voice is reading, and where each segment starts in it.
  String? _systemText;
  List<int> _segmentStarts = const [];
  int _segmentAt = 0;

  /// Each segment as spoken, and as the page shows it, for finding the word.
  List<String> _systemSpoken = const [];
  List<String> _systemShown = const [];

  /// Pick the best system voice once. The default is the smallest one the OS
  /// ships, which is why it sounds it.
  static Future<void>? _bestSystemVoice;

  static Future<void> _chooseSystemVoice() async {
    if (!Platform.isMacOS) return;
    try {
      final voices = await _tts.getVoices;
      if (voices is! List) return;
      final best = bestSystemVoice([
        for (final v in voices)
          if (v is Map) v.map((k, value) => MapEntry('$k', '$value')),
      ], Platform.localeName);
      if (best != null) await _tts.setVoice(best);
    } catch (_) {
      // The default voice still speaks.
    }
  }

  /// The highest-quality downloaded voice for [locale]'s language, or null when
  /// there is nothing better than the default.
  @visibleForTesting
  static Map<String, String>? bestSystemVoice(
      List<Map<String, String>> voices, String locale) {
    final language = locale.split(RegExp('[-_]')).first.toLowerCase();
    int score(Map<String, String> v) => switch (v['quality']) {
          'premium' => 2,
          'enhanced' => 1,
          _ => 0,
        };
    Map<String, String>? best;
    for (final v in voices) {
      if (!(v['locale'] ?? '').toLowerCase().startsWith(language)) continue;
      if (score(v) > (best == null ? 0 : score(best))) best = v;
    }
    return best;
  }

  void _atOffset(int offset) {
    var i = _segmentAt;
    while (i + 1 < _segmentStarts.length && offset >= _segmentStarts[i + 1]) {
      i++;
    }
    if (i != _segmentAt) {
      _segmentAt = i;
      onSegment?.call(i);
    }
    // The voice reports each word as it starts it: no estimate needed.
    if (!_wantWords || i >= _systemSpoken.length) return;
    final spoken = _systemSpoken[i];
    _emitWord(i, spoken, _systemShown[i],
        WordTiming.indexOfOffset(spoken, offset - _segmentStarts[i]));
  }

  /// Speak already-prepared [segments] with the system voice. [shown] is each
  /// one as the page has it, when that differs.
  Future<void> _speakSystem(List<String> segments, {List<String>? shown}) async {
    final previous = _owner;
    if (previous != null && previous != this) await previous.stop();
    await stop();
    final session = _session;
    _owner = this;
    final text = StringBuffer();
    final starts = <int>[];
    for (final s in segments) {
      if (text.isNotEmpty) text.write(' ');
      starts.add(text.length);
      text.write(s);
    }
    await (_bestSystemVoice ??= _chooseSystemVoice());
    await _tts.setSpeechRate(_rate);
    // Stopped, or closed, while we were getting ready.
    if (session != _session || _disposed) return;
    _systemText = '$text';
    _segmentStarts = starts;
    _segmentAt = 0;
    _systemSpoken = segments;
    _systemShown = shown ?? segments;
    _lastWord = null;
    _speaking = true;
    _paused = false;
    notifyListeners();
    onSegment?.call(0);
    await _tts.speak('$text');
  }

  void _reset() {
    _speaking = false;
    _paused = false;
    notifyListeners();
  }


  /// Called with the index of the segment now being spoken, so the UI can
  /// highlight it. Null when speech stops.
  void Function(int? index)? onSegment;

  /// What actually reaches an engine: cleaned of PDF artefacts, then with the
  /// user's pronunciations applied.
  String _prepare(String text) =>
      Pronunciations.apply(_clean(text), pronunciations);

  /// Set by [dispose]. A reader closed while it awaited stop() would otherwise
  /// go on to start a voice that nothing is left to stop.
  bool _disposed = false;

  Future<void> speak(String text) async {
    if (_disposed) return;
    final clean = _prepare(text);
    if (clean.isEmpty) return;

    if (usingNeural) {
      await stop();
      if (_disposed) return;
      await _speakNeural(_chunk(clean));
      return;
    }
    if (_usesLinuxBackend) {
      await _speakLinux(clean);
      return;
    }
    await _speakSystem([clean]);
  }

  /// Speak an explicit list of segments, reporting which one is playing.
  ///
  /// This is what lets the reader follow along on the page: the caller owns the
  /// split (so it knows each segment's position), and gets told when each one
  /// starts.
  Future<void> speakSegments(List<String> segments) async {
    if (segments.isEmpty || _disposed) return;
    if (usingNeural) {
      await stop();
      if (_disposed) return;
      // Kept in step with the caller's list even where one is empty (a stray
      // page number), or every highlight after it would be a sentence out.
      await _speakNeural(segments.map(_prepare).toList(), shown: segments);
      return;
    }
    if (_usesLinuxBackend) {
      // One process reads the whole page, so there is nothing to follow.
      onSegment?.call(0);
      await speak(segments.join(' '));
      return;
    }
    await _speakSystem(segments.map(_prepare).toList(), shown: segments);
  }

  Future<void> _speakLinux(String text) async {
    await stop();
    if (_disposed) return;
    // spd-say rate is -100..100; the app's 0.1..1.0 maps onto it with 0.5 as normal.
    final rate = ((_rate - 0.5) * 200).round().clamp(-100, 100);
    try {
      // -w waits for completion, so awaiting exitCode tells us when the page
      // finished and the reader can advance to the next one.
      final spd = RuntimeEnv.findBinary('spd-say');
      if (spd == null) throw Exception(unavailableMessage);
      _linuxProcess = await Process.start(spd, ['-w', '-r', '$rate', '--', text]);
    } catch (e) {
      _reset();
      throw Exception(unavailableMessage);
    }
    _speaking = true;
    _paused = false;
    notifyListeners();

    final process = _linuxProcess;
    unawaited(process!.exitCode.then((_) {
      // Only fire completion if this process was not superseded by a newer one.
      if (!identical(_linuxProcess, process)) return;
      _linuxProcess = null;
      _speaking = false;
      _paused = false;
      notifyListeners();
      onPageFinished?.call();
    }));
  }

  /// Speak with a neural voice, chunk by chunk.
  ///
  /// Synthesising a whole page takes ~10 seconds, which would mean staring at a
  /// spinner before any sound. Instead the text is split into sentence-sized
  /// chunks and a small window of them is kept rendering ahead of the chunk
  /// being played ([lookAhead] deep, at most [_SynthGate.limit] processes at a
  /// time), so audio starts in about a second and a slow chunk has a head start
  /// rather than a gap.
  ///
  /// Playback itself stays strictly sequential: the window only decides *when*
  /// a chunk is rendered, never the order it is heard in.
  Future<void> _speakNeural(List<String> chunks, {List<String>? shown}) async {
    final session = ++_session;
    _preparing = true;
    _speaking = true;
    // A boundary stop that armed but never fired — the sleep timer expired
    // while nothing was speaking — must not silently kill the next page.
    _stopAtBoundary = false;
    notifyListeners();

    if (chunks.every((c) => c.isEmpty)) {
      _preparing = false;
      _reset();
      return;
    }
    final voice = NeuralSpeech.resolve(_voice);

    Future<File?> synth(int index) async {
      if (session != _session || chunks[index].isEmpty) return null;
      await _synthGate.acquire();
      try {
        // Checked again after queueing: a chunk that was superseded while it
        // waited for a slot must not cost a core, nor leave a file behind.
        if (session != _session) return null;
        // The pid keeps two running copies of the app off each other's audio —
        // the session counter alone restarts at zero in every process.
        return await NeuralSpeech.synthesise(
          chunks[index],
          voice: voice,
          rate: _rate,
          outPath: p.join(
            Directory.systemTemp.path,
            'audiobook_reader_tts_${pid}_${session}_$index.wav',
          ),
        );
      } catch (_) {
        return null; // a failed chunk is skipped rather than killing playback
      } finally {
        _synthGate.release();
      }
    }

    // Chunks rendering ahead of the playhead, keyed by index so playback can
    // claim exactly the one it needs next.
    final rendering = <int, Future<File?>>{};
    void schedule(int index) {
      if (index >= chunks.length) return;
      rendering.putIfAbsent(index, () => synth(index));
    }

    var stoppedAtBoundary = false;
    try {
      for (var i = 0; i <= _lookAhead; i++) {
        schedule(i);
      }

      var started = false;
      for (var i = 0; i < chunks.length; i++) {
        final audio = await (rendering.remove(i) ?? synth(i));
        // Stopped, or a newer speak() superseded this one.
        if (session != _session) {
          if (audio != null) _cleanup(audio);
          return;
        }
        // Top the window back up, so rendering continues under this playback.
        schedule(i + _lookAhead + 1);

        if (audio == null) continue;
        if (!started) {
          started = true;
          _preparing = false;
          notifyListeners();
        }
        await _resumed?.future;
        if (session != _session) {
          _cleanup(audio);
          return;
        }
        _forgetWords();
        if (_wantWords) {
          // The clip's length is all there is to time the words by.
          final length = wavDuration(await audio.readAsBytes());
          if (session != _session) {
            _cleanup(audio);
            return;
          }
          if (length != null) {
            _wordSegment = i;
            _wordSpoken = chunks[i];
            _wordShown = shown?[i] ?? chunks[i];
            _follower.load(WordTiming.estimate(chunks[i], length));
          }
        }
        onSegment?.call(i); // drives the on-page highlight
        await _play(audio, session);
        if (session != _session) return;

        // stopAfterCurrentSegment() armed this while the sentence above was in
        // flight. Between sentences is the only place it can be honoured, and
        // honouring it here is the whole feature: the sleep timer's ending
        // lands after a complete clause instead of cutting someone off.
        if (_stopAtBoundary) {
          _stopAtBoundary = false;
          stoppedAtBoundary = true;
          break;
        }
      }
    } finally {
      // Everything left in the window sits ahead of the playhead and will never
      // be heard. Its files are already on disk, or about to be, so they have to
      // be chased down on every exit — stop, supersede or throw alike.
      _discardRendered(rendering.values.toList());
      if (session == _session) {
        _forgetWords();
        _linuxProcess = null;
        _speaking = false;
        _paused = false;
        _preparing = false;
        onSegment?.call(null);
        notifyListeners();
        // A boundary stop is not the page ending — it is the reader being asked
        // to stop early. Firing onPageFinished here would auto-advance to the
        // next page, which is exactly what a sleep timer must not do.
        if (stoppedAtBoundary) {
          onBoundaryStop?.call();
        } else {
          onPageFinished?.call();
        }
      }
    }
  }

  /// Delete look-ahead audio that was abandoned before it could be played.
  ///
  /// Deliberately not awaited: a Piper process already running cannot be
  /// hurried, and stop() has to feel instant. Each delete happens as its render
  /// settles, long after the caller has moved on.
  void _discardRendered(Iterable<Future<File?>> rendering) {
    for (final render in rendering) {
      unawaited(render.then(
        (audio) {
          if (audio != null) _cleanup(audio);
        },
        onError: (_) {},
      ));
    }
  }

  /// Play one file and wait for it to finish.
  Future<void> _play(File audio, int session) async {
    final player = PiperTts.player!;
    var clip = audio;
    // Where in the sentence this player starts: zero, or wherever a resume
    // picked up from.
    var base = Duration.zero;
    try {
      while (true) {
        final process = await Process.start(
          player,
          PiperTts.playerArgs(player, clip.path, volume: _volume),
        );
        // Stopped while the player was starting: nothing else has a handle on
        // it, so it would play on under whatever comes next.
        if (session != _session) {
          _end(process);
          return;
        }
        _linuxProcess = process;
        final heard = Stopwatch()..start();
        _follower.start(base);
        if (_paused) _end(process); // paused while it was starting
        await process.exitCode;
        heard.stop();
        _follower.hold();

        final paused = _resumed;
        if (paused == null || session != _session) return;
        _linuxProcess = null;
        await paused.future;
        if (session != _session) return;
        // A shade early: the clock starts before the first sample is heard,
        // and repeating a syllable beats losing one.
        final from = heard.elapsed - const Duration(milliseconds: 250);
        final rest = wavAfter(await clip.readAsBytes(), from);
        if (rest == null) return; // it had in fact finished
        // The rest of the clip starts this far into the sentence, which is
        // what keeps the word highlight in step after a resume.
        if (from > Duration.zero) base += from;
        if (identical(clip, audio)) clip = File('${audio.path}.rest.wav');
        await clip.writeAsBytes(rest, flush: true);
      }
    } finally {
      _follower.hold();
      // The file goes whether or not the player ever started. This chunk is the
      // one path _discardRendered cannot cover — it was claimed out of the
      // window before playing — so a missing or broken audio tool would
      // otherwise strand one WAV in /tmp per chunk.
      _cleanup(audio);
      if (!identical(clip, audio)) _cleanup(clip);
    }
  }

  /// Silence a player now. Killed rather than asked: some finish their buffer
  /// first when told politely.
  static void _end(Process process) => process
      .kill(Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill);

  /// Split into chunks that end on sentence boundaries where possible, so the
  /// voice does not break mid-clause. Roughly [_chunkChars] each.
  static const _chunkChars = 350;

  /// Text exactly as playback would speak it, in Piper-sized chunks, for an
  /// export that must sound the same as listening in the app.
  static List<String> speakableChunks(
          String text, Map<String, String> pronunciations) =>
      _chunk(Pronunciations.apply(_clean(text), pronunciations));

  static List<String> _chunk(String text) {
    final sentences = text.split(RegExp(r'(?<=[.!?])\s+'));
    final chunks = <String>[];
    final buffer = StringBuffer();

    for (final sentence in sentences) {
      if (buffer.isNotEmpty && buffer.length + sentence.length > _chunkChars) {
        chunks.add(buffer.toString().trim());
        buffer.clear();
      }
      // A single sentence longer than a chunk is kept whole — splitting it
      // would sound worse than a slightly long chunk.
      buffer.write(buffer.isEmpty ? sentence : ' $sentence');
    }
    if (buffer.toString().trim().isNotEmpty) chunks.add(buffer.toString().trim());
    return chunks.where((c) => c.isNotEmpty).toList();
  }

  void _cleanup(File audio) {
    try {
      if (audio.existsSync()) audio.deleteSync();
    } catch (_) {}
  }

  /// Freeze where we are. Returns false when this engine cannot, in which case
  /// speech has been stopped instead and the caller must resume by position.
  Future<bool> pause() async {
    if (!isSpeaking) return false;
    // A neural pipeline may be running whichever engine is preferred now.
    if (_systemText == null && usingNeural) {
      _paused = true;
      _resumed = Completer<void>();
      _follower.hold();
      final process = _linuxProcess;
      if (process != null) _end(process);
      notifyListeners();
      return true;
    }
    if (_usesLinuxBackend) {
      // speech-dispatcher has no pause.
      await stop();
      return false;
    }
    if (await _tts.pause() != 1) {
      await stop();
      return false;
    }
    _paused = true;
    notifyListeners();
    return true;
  }

  /// Carry on from exactly where [pause] left off.
  Future<void> resume() async {
    if (!isPaused) return;
    _paused = false;
    final text = _systemText;
    if (text != null) {
      notifyListeners();
      // The plugin has no resume: speaking again while paused is how it is
      // told to continue, and the text is ignored.
      await _tts.speak(text);
      return;
    }
    _resumed?.complete();
    _resumed = null;
    notifyListeners();
  }

  Future<void> stop() async {
    // The Piper teardown runs on every platform, whichever engine is selected
    // now: a Piper session may still be playing after Piper was switched off.
    _session++; // invalidates any in-flight Piper chunk pipeline
    // That pipeline will not clear the spinner itself: its finally only
    // restores state for the *current* session. Stopping while the first
    // chunk is still rendering would otherwise leave "preparing" up for good,
    // and the Play button stuck as a spinner. Cleared here, synchronously
    // with the session bump, so a speak() racing this stop cannot have its
    // own spinner cleared by us afterwards.
    _preparing = false;
    _forgetWords();
    onSegment?.call(null);
    final wasFrozen = isPaused;
    _resumed?.complete();
    _resumed = null;
    final process = _linuxProcess;
    _linuxProcess = null; // clear first, so the exit handler stays quiet
    if (process != null) _end(process);
    if (_usesLinuxBackend) {
      try {
        final spd = RuntimeEnv.findBinary('spd-say');
        if (spd != null) await Process.run(spd, ['-C']); // cancel queued speech
      } catch (_) {}
    } else if (_owner == this) {
      // Cleared before the awaits, so a late callback finds nobody to tell.
      _owner = null;
      final wasSystem = _systemText != null;
      _systemText = null;
      await _tts.stop();
      // The macOS synthesiser goes on reporting itself paused for a moment
      // after being stopped, and in that window the plugin takes the next
      // speak() to mean "continue" and drops the text. Measured at under 50 ms.
      if (wasFrozen && wasSystem) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }
    _reset();
  }

  Future<void> setRate(double value) async {
    _rate = value.clamp(0.1, 1.0);
    if (!_usesLinuxBackend) await _tts.setSpeechRate(_rate);
    notifyListeners();
  }

  /// PDF text extraction leaves artefacts that sound wrong when spoken: hard line
  /// wraps mid-sentence, hyphenated breaks, page numbers stranded on their own line.
  static String _clean(String text) {
    return text
        .replaceAll(RegExp(r'-\n\s*'), '') // re-join hyphenated line breaks
        .replaceAll(RegExp(r'\n{2,}'), '. ') // paragraph break -> sentence pause
        .replaceAll(RegExp(r'(?<![.!?:])\n'), ' ') // soft wrap -> space
        .replaceAll(RegExp(r'^\s*\d+\s*$', multiLine: true), '') // lone page numbers
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }

  @override
  void dispose() {
    // Killing the player only ends the chunk being heard. Without invalidating
    // the session the Piper loop carries straight on to the next look-ahead
    // render — speaking after the screen is gone, and finally calling
    // notifyListeners() on a disposed notifier. Bumping the session is the same
    // signal stop() uses, so the pipeline exits through its own cleanup and its
    // unplayed renders are discarded.
    _disposed = true;
    _session++;
    _preparing = false;
    _forgetWords();
    _resumed?.complete();
    _resumed = null;
    final process = _linuxProcess;
    if (process != null) _end(process);
    _linuxProcess = null;
    if (_owner == this) {
      _owner = null;
      unawaited(_tts.stop());
    }
    super.dispose();
  }
}

/// A counting semaphore over Piper processes.
///
/// The look-ahead window would otherwise launch every queued chunk at once, and
/// three synthesisers running against a two-core machine make the page stutter
/// under the very audio they were meant to smooth out.
class _SynthGate {
  _SynthGate(this.limit);

  final int limit;
  int _active = 0;
  final _waiting = Queue<Completer<void>>();

  Future<void> acquire() {
    if (_active < limit) {
      _active++;
      return Future<void>.value();
    }
    final slot = Completer<void>();
    _waiting.add(slot);
    return slot.future;
  }

  /// A freed slot is handed straight to the longest waiter, keeping the queue
  /// first-come — the playhead's own chunk is always the first one queued.
  void release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
      return;
    }
    _active--;
  }
}
