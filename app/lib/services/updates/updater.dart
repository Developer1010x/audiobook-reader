import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audiobook_reader/core/app_version.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/updates/release_info.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// Finds, downloads and installs a newer Audier.
///
/// No account and no server of our own: the releases on GitHub are the update
/// feed, and the checksum file published with each one is what a download is
/// checked against before anything is replaced.
class Updater {
  Updater({http.Client? client, this.repo = 'Developer1010x/audiobook-reader'})
      : _client = client ?? http.Client();

  final http.Client _client;
  final String repo;

  static Version get current => Version.parse(appVersion)!;

  /// The newest release, if it is newer than this build. Never throws: no
  /// network only means no update today.
  Future<ReleaseInfo?> check() async {
    try {
      final response = await _client.get(
        Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
        headers: {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'Audier/$appVersion',
        },
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final release =
          ReleaseInfo.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
      if (release == null || !(release.version > current)) return null;
      return release;
    } catch (_) {
      return null;
    }
  }

  /// Download what updates [kind] and prove it is the published file.
  Future<File> download(
    ReleaseInfo release,
    InstallKind kind, {
    void Function(double? done)? onProgress,
    CancellationToken? cancel,
  }) async {
    final asset = release.assetFor(kind);
    final sumsUrl = release.checksumsUrl;
    if (asset == null || sumsUrl == null) {
      throw Exception('This release has no download for this computer.');
    }
    final sums = await _client.get(Uri.parse(sumsUrl));
    final expected = expectedSha256(sums.body, asset.key);
    if (sums.statusCode != 200 || expected == null) {
      throw Exception('The release has no checksum for ${asset.key}.');
    }

    final dir = await Directory.systemTemp.createTemp('audier_update_');
    try {
      final file = File(p.join(dir.path, asset.key));
      final response =
          await _client.send(http.Request('GET', Uri.parse(asset.value)));
      if (response.statusCode != 200) {
        throw Exception('The download failed (${response.statusCode}).');
      }
      final total = response.contentLength;
      var got = 0;
      final sink = file.openWrite();
      try {
        await for (final bytes in response.stream) {
          cancel?.throwIfCancelled();
          sink.add(bytes);
          got += bytes.length;
          onProgress?.call(total == null ? null : got / total);
        }
      } finally {
        await sink.close();
      }
      final actual = '${await sha256.bind(file.openRead()).first}';
      if (actual != expected) {
        throw Exception('The download did not match its published checksum, '
            'so it was thrown away.');
      }
      return file;
    } catch (_) {
      // A cancelled, failed or bad download is tens of megabytes that nothing
      // else would ever clear from the temp folder.
      await dir.delete(recursive: true);
      rethrow;
    }
  }
}
