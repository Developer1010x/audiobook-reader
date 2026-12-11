import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:audiobook_reader/core/runtime_env.dart';
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// One narrator the Kokoro model can speak as.
class KokoroVoice {
  const KokoroVoice(this.id, this.speaker, this.label);

  /// What is stored in settings. Prefixed so it can never collide with a Piper
  /// voice name.
  final String id;

  /// The model's own index for this narrator.
  final int speaker;
  final String label;

  bool get isBritish => id.startsWith('kokoro:b');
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

  /// Best first: the first entry is the default narrator.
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
      british: narrator.isBritish,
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
    required this.british,
    required this.speed,
    required this.outPath,
  });

  final String text;
  final int speaker;
  final bool british;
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
    bool? accent;

    // One accent loaded at a time: the lexicon is fixed when the model loads,
    // and a British narrator reading American pronunciations sounds wrong.
    sherpa.OfflineTts load(bool british) {
      if (engine != null && accent == british) return engine!;
      engine?.free();
      accent = british;
      String at(String name) => p.join(dir, name);
      return engine = sherpa.OfflineTts(sherpa.OfflineTtsConfig(
        model: sherpa.OfflineTtsModelConfig(
          kokoro: sherpa.OfflineTtsKokoroModelConfig(
            model: at('model.onnx'),
            voices: at('voices.bin'),
            tokens: at('tokens.txt'),
            dataDir: at('espeak-ng-data'),
            lexicon: at(british ? 'lexicon-gb-en.txt' : 'lexicon-us-en.txt'),
            lang: british ? 'en-gb' : 'en-us',
          ),
          // Leaves cores for the page: the voice only has to outrun speech.
          numThreads: (Platform.numberOfProcessors ~/ 2).clamp(1, 4),
        ),
      ));
    }

    jobs.listen((message) {
      final (int id, _Job job) = message as (int, _Job);
      try {
        final audio = load(job.british)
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
