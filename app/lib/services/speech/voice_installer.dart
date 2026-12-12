import 'dart:async';
import 'dart:io';

import 'package:audiobook_reader/services/speech/kokoro_tts.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// Downloads and unpacks the Kokoro voice.
///
/// A singleton, so leaving Settings does not abandon a 330 MB download and
/// coming back shows how far it has got.
class VoiceInstaller extends ChangeNotifier {
  VoiceInstaller._();
  static final instance = VoiceInstaller._();

  static const sizeLabel = '330 MB';

  static final _url = Uri.parse('https://github.com/k2-fsa/sherpa-onnx/releases/'
      'download/tts-models/${KokoroTts.archiveName}.tar.bz2');

  /// Pinned, so a tampered or truncated download is refused before anything in
  /// it is unpacked.
  static const sha256Hex =
      '60703707bc05ccd48d60e1eb723f38b07d6e474795a0b6a588d7220400e0f7a4';

  bool _running = false;
  bool _cancelled = false;
  double? _progress;
  String? _stage;
  String? _error;

  bool get isRunning => _running;

  /// 0..1 while downloading, null while the length is unknown or unpacking.
  double? get progress => _progress;
  String? get stage => _stage;
  String? get error => _error;

  void cancel() => _cancelled = true;

  void _say(String? stage, [double? progress]) {
    _stage = stage;
    _progress = progress;
    notifyListeners();
  }

  Future<void> install() async {
    final target = KokoroTts.modelDir;
    if (_running || target == null || KokoroTts.isInstalled) return;
    _running = true;
    _cancelled = false;
    _error = null;
    _say('Starting…');

    final parent = target.parent;
    final archive = File(p.join(parent.path, '${KokoroTts.archiveName}.part'));
    final unpack = Directory(p.join(parent.path, '.unpack'));
    try {
      await parent.create(recursive: true);
      await _download(archive);
      _say('Checking the download…');
      if ('${await sha256.bind(archive.openRead()).first}' != sha256Hex) {
        await archive.delete(); // resuming from a bad file would fail forever
        throw Exception('The download was damaged. Please try again.');
      }
      _say('Unpacking…');
      if (await unpack.exists()) await unpack.delete(recursive: true);
      await unpack.create();
      // The system's tar: every target ships one (Windows since 10 1803), and
      // pure-Dart bzip2 takes minutes on a file this size.
      final result = await Process.run(
          'tar', ['-xf', archive.path, '-C', unpack.path]);
      if (result.exitCode != 0) {
        throw Exception('Could not unpack the voice: ${'${result.stderr}'.trim()}');
      }
      final unpacked = Directory(p.join(unpack.path, KokoroTts.archiveName));
      if (!KokoroTts.isComplete(unpacked)) {
        throw Exception('The voice download is missing files.');
      }
      // Renamed into place last, so an interrupted install is never mistaken
      // for a finished one.
      if (await target.exists()) await target.delete(recursive: true);
      await unpacked.rename(target.path);
      await archive.delete();
    } catch (e) {
      if (!_cancelled) _error = '$e'.replaceFirst('Exception: ', '');
    } finally {
      if (await unpack.exists()) await unpack.delete(recursive: true);
      KokoroTts.refresh();
      _running = false;
      _say(null);
    }
  }

  /// Resumes from whatever is already on disk: 330 MB is too much to repeat
  /// because a laptop went to sleep.
  Future<void> _download(File archive) async {
    final have = await archive.exists() ? await archive.length() : 0;
    final client = http.Client();
    try {
      final request = http.Request('GET', _url);
      if (have > 0) request.headers['Range'] = 'bytes=$have-';
      final response = await client.send(request);
      if (response.statusCode == 416) return; // already complete
      if (response.statusCode != 200 && response.statusCode != 206) {
        throw Exception('The voice server answered ${response.statusCode}.');
      }
      final resumed = response.statusCode == 206;
      var done = resumed ? have : 0;
      final length = response.contentLength;
      final total = length == null ? null : done + length;
      final sink =
          archive.openWrite(mode: resumed ? FileMode.append : FileMode.write);
      var shown = -1;
      try {
        await for (final bytes
            in response.stream.timeout(const Duration(seconds: 30))) {
          if (_cancelled) throw Exception('Cancelled.');
          sink.add(bytes);
          done += bytes.length;
          if (total == null) continue;
          final percent = done * 100 ~/ total;
          if (percent != shown) {
            shown = percent;
            _say('Downloading… $percent%', done / total);
          }
        }
      } finally {
        await sink.close();
      }
    } on TimeoutException {
      throw Exception('The download stalled. Try again to carry on from here.');
    } finally {
      client.close();
    }
  }
}
