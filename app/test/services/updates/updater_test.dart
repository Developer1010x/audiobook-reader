import 'dart:convert';
import 'dart:io';

import 'package:audiobook_reader/core/app_version.dart';
import 'package:audiobook_reader/services/updates/installer.dart';
import 'package:audiobook_reader/services/updates/release_info.dart';
import 'package:audiobook_reader/services/updates/updater.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> release(String tag,
        {bool pre = false, Map<String, String> assets = const {}}) =>
    {
      'tag_name': tag,
      'prerelease': pre,
      'draft': false,
      'body': 'Notes',
      'html_url': 'https://github.com/x/y/releases/tag/$tag',
      'assets': [
        for (final a in assets.entries)
          {'name': a.key, 'browser_download_url': a.value},
      ],
    };

void main() {
  test('the version in the code is the version in pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final declared = RegExp(r'^version: (\S+?)\+', multiLine: true)
        .firstMatch(pubspec)![1];
    expect(appVersion, declared);
  });

  group('versions', () {
    test('compare as numbers, not text', () {
      expect(Version.parse('2.0.10')! > Version.parse('2.0.9')!, isTrue);
      expect(Version.parse('v3.0.0')! > Version.parse('2.9.9')!, isTrue);
      expect(Version.parse('2.0.1')! > Version.parse('2.0.1')!, isFalse);
    });

    test('anything that is not three numbers is never an update', () {
      for (final bad in ['macos-v1.1.0', '2.0', '2.0.0-beta', '']) {
        expect(Version.parse(bad), isNull, reason: bad);
      }
    });
  });

  group('releases', () {
    test('drafts, pre-releases and odd tags are ignored', () {
      expect(ReleaseInfo.fromJson(release('9.0.0', pre: true)), isNull);
      expect(ReleaseInfo.fromJson(release('macos-v9.0.0')), isNull);
      expect(ReleaseInfo.fromJson(release('9.0.0')), isNotNull);
    });

    test('downloads are only taken from github.com', () {
      final r = ReleaseInfo.fromJson(release('9.0.0', assets: {
        'a-macos.dmg': 'https://evil.example/a-macos.dmg',
        'b-windows-x64.zip': 'https://github.com/x/y/b-windows-x64.zip',
      }))!;
      expect(r.assets.keys, ['b-windows-x64.zip']);
    });

    test('each kind of install takes its own file', () {
      const names = [
        'audiobook-reader-9.0.0-macos.dmg',
        'audiobook-reader-9.0.0-windows-x64.zip',
        'audiobook-reader-9.0.0-x86_64.AppImage',
        'audiobook-reader-9.0.0-linux-x64.tar.gz',
        'audiobook-reader_9.0.0_amd64.deb',
      ];
      final r = ReleaseInfo.fromJson(release('9.0.0', assets: {
        for (final n in names) n: 'https://github.com/x/y/$n',
      }))!;
      for (final (i, kind) in InstallKind.values.indexed) {
        expect(r.assetFor(kind)?.key, names[i], reason: kind.name);
      }
    });

    test('how this copy was installed is read from where it runs', () {
      expect(
          InstallKind.current(
              os: 'macos', executable: '/Applications/Audier.app/Contents/MacOS/Audier'),
          InstallKind.macApp);
      expect(
          InstallKind.current(
              os: 'linux', executable: '/tmp/.mount_x/usr/bin/a', env: {'APPIMAGE': '/h/a.AppImage'}),
          InstallKind.appImage);
      expect(
          InstallKind.current(
              os: 'linux', executable: '/opt/audiobook-reader/audiobook_reader', env: {}),
          InstallKind.debian);
      expect(InstallKind.current(os: 'linux', executable: '/home/a/x/audiobook_reader', env: {}),
          InstallKind.linuxFolder);
    });

    test('checksums are read from a sha256sum list', () {
      final sums = '${'a' * 64}  one.zip\n${'B' * 64} *two.dmg\n';
      expect(expectedSha256(sums, 'two.dmg'), 'b' * 64);
      expect(expectedSha256(sums, 'three.deb'), isNull);
    });
  });

  group('the updater', () {
    final zip = utf8.encode('the real file');
    final good = '${sha256.convert(zip)}';
    final assets = {
      'a-9.0.0-windows-x64.zip': 'https://github.com/x/y/a-9.0.0-windows-x64.zip',
      'SHA256SUMS.txt': 'https://github.com/x/y/SHA256SUMS.txt',
    };

    Updater updater({String tag = '9.0.0', String sum = '', List<int>? body}) =>
        Updater(
            client: MockClient((req) async {
          if (req.url.host == 'api.github.com') {
            return http.Response(jsonEncode(release(tag, assets: assets)), 200);
          }
          if (req.url.path.endsWith('SHA256SUMS.txt')) {
            return http.Response('${sum.isEmpty ? good : sum}  a-9.0.0-windows-x64.zip\n', 200);
          }
          return http.Response.bytes(body ?? zip, 200);
        }));

    test('offers only a newer version', () async {
      expect(await updater().check(), isNotNull);
      expect(await updater(tag: appVersion).check(), isNull);
      expect(await updater(tag: '0.0.1').check(), isNull);
    });

    test('no network is no update, not an error', () async {
      final offline = Updater(
          client: MockClient((_) async => throw const SocketException('down')));
      expect(await offline.check(), isNull);
    });

    test('keeps a download that matches its checksum', () async {
      final u = updater();
      final file = await u.download((await u.check())!, InstallKind.windowsFolder);
      expect(await file.readAsString(), 'the real file');
      await file.parent.delete(recursive: true);
    });

    test('throws away a download that does not', () async {
      final u = updater(body: utf8.encode('something else'));
      await expectLater(
          u.download((await u.check())!, InstallKind.windowsFolder),
          throwsA(predicate((e) => '$e'.contains('checksum'))));
    });
  });

  group('install scripts', () {
    test('survive paths with spaces and quotes', () async {
      final mac = Installer.macScript(
          123, "/tmp/it's here/a.dmg", "/Applications/My Apps/Audier.app", "/tmp/w x");
      final linux = Installer.linuxScript(123, "/tmp/a b/a.tar.gz", "/home/o'n/app", "/tmp/w");
      for (final script in [mac, linux]) {
        final f = File('${Directory.systemTemp.path}/audier_script_test.sh')
          ..writeAsStringSync(script);
        final check = await Process.run('sh', ['-n', f.path]);
        expect(check.exitCode, 0, reason: '${check.stderr}');
      }
      expect(mac, contains("'/Applications/My Apps/Audier.app'"));
    }, skip: Platform.isWindows ? 'needs sh' : false);

    test('Windows never deletes what sits beside the app', () {
      final s = Installer.windowsScript(1, r'C:\t\a.zip', r'C:\Apps\Audier', r'C:\t');
      expect(s, contains('/E'));
      expect(s, isNot(contains('/MIR')));
    });
  });
}
