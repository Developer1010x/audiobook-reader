import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:audiobook_reader/core/runtime_env.dart';
import 'package:audiobook_reader/models/book_language.dart';
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// One narrator the Kokoro model can speak as.
class KokoroVoice {
  const KokoroVoice(this.id, this.speaker, this.label,
      [this.language = BookLanguage.english]);

  /// What is stored in settings. Prefixed so it can never collide with a Piper
  /// voice name.
  final String id;

  /// The model's own index for this narrator: its position in the model's
  /// `speaker_names` metadata, which is also the order of `voices.bin`.
  final int speaker;
  final String label;

  /// What this narrator reads. Any narrator can be handed any text, but only
  /// sounds right in the language its voice was recorded in.
  final BookLanguage language;

  bool get isBritish => id.startsWith('kokoro:b');

  /// How the engine must be set up to read for this narrator.
  KokoroDialect get dialect => switch (language) {
        BookLanguage.english =>
          isBritish ? KokoroDialect.british : KokoroDialect.american,
        BookLanguage.spanish => KokoroDialect.spanish,
        BookLanguage.french => KokoroDialect.french,
        BookLanguage.italian => KokoroDialect.italian,
        BookLanguage.portuguese => KokoroDialect.portuguese,
        BookLanguage.hindi => KokoroDialect.hindi,
        BookLanguage.japanese => KokoroDialect.japanese,
        BookLanguage.chinese => KokoroDialect.chinese,
      };
}

/// The text front end the engine loads: how words become sounds.
///
/// Fixed when the model loads, so the engine holds one dialect at a time.
/// English and Chinese words come from the model's own lexicons; every other
/// language is spelled out by the bundled espeak-ng, whose voice is [lang].
enum KokoroDialect {
  american('en-us', ['lexicon-us-en.txt']),
  // espeak-ng's British English is plain `en`; it has no `en-gb` voice, and
  // asking for one left every British narrator silent ("no audio produced").
  british('en', ['lexicon-gb-en.txt']),
  spanish('es'),
  // espeak-ng names French `fr`; with `fr-fr` the engine produces no sound.
  french('fr'),
  italian('it'),
  portuguese('pt-br'),
  hindi('hi'),
  // espeak-ng reads kana but has no kanji dictionary, so kanji are skipped.
  japanese('ja'),
  // Chinese characters go through the Chinese lexicon whatever [lang] says;
  // `en-us` is for the English words a Chinese book quotes. The rule files
  // turn digits, dates and phone numbers into characters first, or they would
  // be read out in English.
  chinese('en-us', ['lexicon-us-en.txt', 'lexicon-zh.txt'],
      ['date-zh.fst', 'phone-zh.fst', 'number-zh.fst']);

  const KokoroDialect(this.lang,
      [this.lexicons = const [], this.ruleFsts = const []]);

  final String lang;
  final List<String> lexicons;
  final List<String> ruleFsts;
}

/// Kokoro-82M, run in-process through sherpa-onnx.
///
/// The best voice the app has, and the same one on Linux, macOS and Windows:
/// the runtime ships inside the app as a native library, so unlike Piper there
/// is no Python to install and nothing on PATH to find. Only the model itself
/// has to be downloaded, once.
class KokoroTts {
  const KokoroTts._();

  static const archiveName = 'kokoro-multi-lang-v1_0';

  /// Best first within each language: the first entry is the default
  /// narrator, and the first of each language is the one a book in that
  /// language is given. Speaker numbers are positions in the model's own
  /// `speaker_names` metadata (af_alloy = 0 … zm_yunyang = 52), read from
  /// kokoro-multi-lang-v1_0's model.onnx rather than from documentation.
  static const voices = [
    KokoroVoice('kokoro:af_heart', 3, 'Heart — warm American woman'),
    KokoroVoice('kokoro:af_bella', 2, 'Bella — bright American woman'),
    KokoroVoice('kokoro:af_nicole', 6, 'Nicole — soft, whispered American woman'),
    KokoroVoice('kokoro:am_michael', 16, 'Michael — calm American man'),
    KokoroVoice('kokoro:am_fenrir', 14, 'Fenrir — deep American man'),
    KokoroVoice('kokoro:am_puck', 18, 'Puck — lively American man'),
    KokoroVoice('kokoro:bf_emma', 21, 'Emma — British woman'),
    KokoroVoice('kokoro:bf_isabella', 22, 'Isabella — British woman'),
    KokoroVoice('kokoro:bm_george', 26, 'George — British man'),
    KokoroVoice('kokoro:bm_fable', 25, 'Fable — British storyteller'),
    KokoroVoice('kokoro:ef_dora', 28, 'Dora — Spanish woman',
        BookLanguage.spanish),
    KokoroVoice('kokoro:em_alex', 29, 'Alex — Spanish man',
        BookLanguage.spanish),
    KokoroVoice('kokoro:ff_siwis', 30, 'Siwis — French woman',
        BookLanguage.french),
    KokoroVoice('kokoro:if_sara', 35, 'Sara — Italian woman',
        BookLanguage.italian),
    KokoroVoice('kokoro:im_nicola', 36, 'Nicola — Italian man',
        BookLanguage.italian),
    KokoroVoice('kokoro:pf_dora', 42, 'Dora — Brazilian woman',
        BookLanguage.portuguese),
    KokoroVoice('kokoro:pm_alex', 43, 'Alex — Brazilian man',
        BookLanguage.portuguese),
    KokoroVoice('kokoro:hf_alpha', 31, 'Alpha — Hindi woman',
        BookLanguage.hindi),
    KokoroVoice('kokoro:hf_beta', 32, 'Beta — Hindi woman',
        BookLanguage.hindi),
    KokoroVoice('kokoro:hm_omega', 33, 'Omega — Hindi man',
        BookLanguage.hindi),
    KokoroVoice('kokoro:hm_psi', 34, 'Psi — Hindi man', BookLanguage.hindi),
    KokoroVoice('kokoro:jf_alpha', 37, 'Alpha — Japanese woman',
        BookLanguage.japanese),
    KokoroVoice('kokoro:jf_gongitsune', 38, 'Gongitsune — Japanese woman',
        BookLanguage.japanese),
    KokoroVoice('kokoro:jf_tebukuro', 40, 'Tebukuro — Japanese woman',
        BookLanguage.japanese),
    KokoroVoice('kokoro:jm_kumo', 41, 'Kumo — Japanese man',
        BookLanguage.japanese),
    KokoroVoice('kokoro:zf_xiaoxiao', 47, 'Xiaoxiao — Mandarin woman',
        BookLanguage.chinese),
    KokoroVoice('kokoro:zf_xiaoyi', 48, 'Xiaoyi — Mandarin woman',
        BookLanguage.chinese),
    KokoroVoice('kokoro:zm_yunxi', 50, 'Yunxi — Mandarin man',
        BookLanguage.chinese),
    KokoroVoice('kokoro:zm_yunjian', 49, 'Yunjian — Mandarin man',
        BookLanguage.chinese),
  ];

  static KokoroVoice? voiceById(String? id) {
    for (final v in voices) {
      if (v.id == id) return v;
    }
    return null;
  }

  /// Where the model lives. Null when there is no user data directory.
  static Directory? get modelDir {
    final data = RuntimeEnv.appDataDir;
    if (data.isEmpty) return null;
    return Directory(p.join(data, 'audier-voices', archiveName));
  }

  static bool? _installed;

  /// Whether the model is on disk. Cached, because the UI asks on every build.
  static bool get isInstalled => _installed ??= isComplete(modelDir);

  /// Look again — after an install or a removal.
  static void refresh() => _installed = null;

  /// Every file the engine needs, not just the folder: a half-finished unpack
  /// must read as "not installed" rather than fail on the first sentence.
  static bool isComplete(Directory? dir) =>
      dir != null &&
      const ['model.onnx', 'voices.bin', 'tokens.txt', 'lexicon-us-en.txt',
            'lexicon-gb-en.txt']
          .every((f) => File(p.join(dir.path, f)).existsSync()) &&
      Directory(p.join(dir.path, 'espeak-ng-data')).existsSync();

  /// The app's 0.1–1.0 rate as a speed multiplier. The same curve Piper uses,
  /// so switching engine does not change how fast a book is read.
  static double speedFor(double rate) =>
      1 / (1.5 - rate).clamp(0.5, 2.0);

  static Future<_Worker>? _worker;

  /// Render [text] to a WAV at [outPath].
  static Future<File> synthesise(
    String text, {
    required String voice,
    required double rate,
    required String outPath,
  }) async {
    final dir = modelDir;
    if (dir == null || !isInstalled) {
      throw Exception('The natural voice is not installed.');
    }
    final narrator = voiceById(voice) ?? voices.first;
    final worker = await (_worker ??= _Worker.start(dir.path));
    await worker.run(_Job(
      text: text,
      speaker: narrator.speaker,
      dialect: narrator.dialect,
      speed: speedFor(rate),
      outPath: outPath,
    ));
    return File(outPath);
  }
}

class _Job {
  const _Job({
    required this.text,
    required this.speaker,
    required this.dialect,
    required this.speed,
    required this.outPath,
  });

  final String text;
  final int speaker;
  final KokoroDialect dialect;
  final double speed;
  final String outPath;
}

/// The isolate that owns the model.
///
/// Loading takes a second and holds ~500 MB, so it happens once and the isolate
/// stays. Off the UI isolate because each sentence is a few hundred
/// milliseconds of solid CPU.
class _Worker {
  _Worker._(this._to);

  final SendPort _to;
  final _waiting = <int, Completer<void>>{};
  int _next = 0;

  static Future<_Worker> start(String modelDir) async {
    final from = ReceivePort();
    final ready = Completer<_Worker>();
    late final _Worker worker;
    from.listen((message) {
      switch (message) {
        case final SendPort port:
          ready.complete(worker = _Worker._(port));
        case (final int id, final String? error):
          final done = worker._waiting.remove(id);
          error == null ? done?.complete() : done?.completeError(Exception(error));
        // onError / onExit: the isolate died. Fail what was queued and let the
        // next sentence start a fresh one, rather than hanging playback.
        default:
          KokoroTts._worker = null;
          from.close();
          // onError sends [error, stack]; onExit sends null.
          final reason = 'The voice engine stopped'
              '${message is List ? ': ${message.first}' : ' unexpectedly.'}';
          if (!ready.isCompleted) {
            ready.completeError(Exception(reason));
          } else {
            for (final c in worker._waiting.values) {
              c.completeError(Exception(reason));
            }
            worker._waiting.clear();
          }
      }
    });
    await Isolate.spawn(_main, (from.sendPort, modelDir),
        onError: from.sendPort, onExit: from.sendPort);
    return ready.future;
  }

  Future<void> run(_Job job) {
    final id = _next++;
    final done = _waiting[id] = Completer<void>();
    _to.send((id, job));
    return done.future;
  }

  static void _main((SendPort, String) args) {
    final (reply, dir) = args;
    final jobs = ReceivePort();
    // Set only by tests, which run outside the app bundle the library ships in.
    sherpa.initBindings(Platform.environment['AUDIER_SHERPA_LIB']);

    sherpa.OfflineTts? engine;
    KokoroDialect? loaded;

    // One dialect loaded at a time: the lexicon and espeak voice are fixed
    // when the model loads, and a British narrator reading American
    // pronunciations — or a Spanish one reading by English rules — sounds
    // wrong.
    sherpa.OfflineTts load(KokoroDialect dialect) {
      if (engine != null && loaded == dialect) return engine!;
      engine?.free();
      loaded = dialect;
      String at(String name) => p.join(dir, name);
      return engine = sherpa.OfflineTts(sherpa.OfflineTtsConfig(
        model: sherpa.OfflineTtsModelConfig(
          kokoro: sherpa.OfflineTtsKokoroModelConfig(
            model: at('model.onnx'),
            voices: at('voices.bin'),
            tokens: at('tokens.txt'),
            dataDir: at('espeak-ng-data'),
            lexicon: dialect.lexicons.map(at).join(','),
            lang: dialect.lang,
          ),
          // Leaves cores for the page: the voice only has to outrun speech.
          numThreads: (Platform.numberOfProcessors ~/ 2).clamp(1, 4),
        ),
        ruleFsts: dialect.ruleFsts.map(at).join(','),
      ));
    }

    jobs.listen((message) {
      final (int id, _Job job) = message as (int, _Job);
      try {
        final audio = load(job.dialect)
            .generate(text: job.text, sid: job.speaker, speed: job.speed);
        if (audio.samples.isEmpty) throw Exception('no audio produced');
        if (!sherpa.writeWave(
            filename: job.outPath,
            samples: audio.samples,
            sampleRate: audio.sampleRate)) {
          throw Exception('could not write ${job.outPath}');
        }
        reply.send((id, null));
      } catch (e) {
        reply.send((id, '$e'));
      }
    });
    reply.send(jobs.sendPort);
  }
}
