import 'dart:convert';
import 'dart:io';

import 'package:audiobook_reader/core/app_version.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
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

    test('a cancelled download leaves nothing behind', () async {
      List<String> leftovers() => Directory.systemTemp
          .listSync()
          .map((e) => e.path)
          .where((p) => p.contains('audier_update_'))
          .toList();
      final before = leftovers();
      final u = updater(body: List.filled(1 << 16, 7));
      final release = (await u.check())!;
      final cancel = CancellationToken()..cancel();
      await expectLater(
          u.download(release, InstallKind.windowsFolder, cancel: cancel),
          throwsA(isA<Cancelled>()));
      expect(leftovers(), before);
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

    /// A pid nothing answers to any more, so the scripts do not wait.
    Future<int> deadPid() async {
      final p = await Process.start('true', const []);
      await p.exitCode;
      return p.pid;
    }

    test('a failed Linux update still reopens the app it closed', () async {
      final root = await Directory.systemTemp.createTemp('audier_inst_');
      addTearDown(() => root.delete(recursive: true));
      final dir = Directory('${root.path}/app')..createSync();
      final marker = File('${root.path}/launched');
      File('${dir.path}/audiobook_reader')
          .writeAsStringSync('#!/bin/sh\ntouch "${marker.path}"\n');
      await Process.run('chmod', ['+x', '${dir.path}/audiobook_reader']);
      final work = Directory('${root.path}/work')..createSync();
      final bad = File('${work.path}/a.tar.gz')..writeAsStringSync('not a tarball');
      final script = File('${work.path}/update.sh')
        ..writeAsStringSync(
            Installer.linuxScript(await deadPid(), bad.path, dir.path, work.path));
      await Process.run('sh', [script.path]);
      for (var i = 0; i < 50 && !marker.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(marker.existsSync(), isTrue);
    }, skip: Platform.isWindows ? 'needs sh' : false);

    test('a failed macOS update still reopens the app it closed', () async {
      final root = await Directory.systemTemp.createTemp('audier_inst_');
      addTearDown(() => root.delete(recursive: true));
      // Stand-ins for the system tools, so nothing real is mounted or opened.
      final bin = Directory('${root.path}/bin')..createSync();
      final opened = File('${root.path}/opened');
      File('${bin.path}/hdiutil').writeAsStringSync('#!/bin/sh\nexit 1\n');
      File('${bin.path}/open')
          .writeAsStringSync('#!/bin/sh\necho "\$1" > "${opened.path}"\n');
      await Process.run(
          'chmod', ['+x', '${bin.path}/hdiutil', '${bin.path}/open']);
      final work = Directory('${root.path}/work')..createSync();
      final app = '${root.path}/Audier.app';
      final script = File('${work.path}/update.sh')
        ..writeAsStringSync(Installer.macScript(
            await deadPid(), '${work.path}/a.dmg', app, work.path));
      await Process.run('sh', [script.path], environment: {
        'PATH': '${bin.path}:${Platform.environment['PATH']}',
      });
      expect(opened.existsSync(), isTrue);
      expect(opened.readAsStringSync().trim(), app);
    }, skip: Platform.isWindows ? 'needs sh' : false);

    test('the Windows script holds no path, so any user name survives', () {
      // cmd reads a script in the console code page, not UTF-8: a path like
      // this one written into it is garbled, and tar finds no zip.
      const zip = r'C:\Users\José\AppData\Local\Temp\u\a.zip';
      final s = Installer.windowsScript(1);
      expect(s.codeUnits.every((c) => c < 128), isTrue, reason: s);
      final env = Installer.windowsEnvironment(zip, r'C:\Users\José\Audier',
          r'C:\Users\José\AppData\Local\Temp\u');
      for (final name in env.keys) {
        expect(s, contains('%$name%'));
      }
      expect(env.values, contains(zip));
      // And a failed unpack still reopens the app rather than leaving it shut.
      expect(s, isNot(contains('exit /b')));
    });

    test('a Linux update replaces the app and starts the new one', () async {
      final root = await Directory.systemTemp.createTemp('audier_inst_');
      addTearDown(() => root.delete(recursive: true));
      final dir = Directory('${root.path}/app')..createSync();
      File('${dir.path}/audiobook_reader').writeAsStringSync('old');
      await Process.run('chmod', ['+x', '${dir.path}/audiobook_reader']);
      File('${dir.path}/mine.txt').writeAsStringSync('kept');
      final marker = File('${root.path}/launched');
      final staging = Directory('${root.path}/src/audiobook-reader')
        ..createSync(recursive: true);
      File('${staging.path}/audiobook_reader')
          .writeAsStringSync('#!/bin/sh\ntouch "${marker.path}"\n');
      await Process.run('chmod', ['+x', '${staging.path}/audiobook_reader']);
      final work = Directory('${root.path}/work')..createSync();
      final tarball = '${work.path}/a.tar.gz';
      await Process.run('tar', ['czf', tarball, '-C', '${root.path}/src', 'audiobook-reader']);
      final script = File('${work.path}/update.sh')
        ..writeAsStringSync(
            Installer.linuxScript(await deadPid(), tarball, dir.path, work.path));
      await Process.run('sh', [script.path]);
      for (var i = 0; i < 50 && !marker.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(marker.existsSync(), isTrue);
      expect(File('${dir.path}/mine.txt').readAsStringSync(), 'kept');
      expect(work.existsSync(), isFalse);
    }, skip: Platform.isWindows ? 'needs sh' : false);


    test('Windows never deletes what sits beside the app', () {
      final s = Installer.windowsScript(1);
      expect(s, contains('/E'));
      expect(s, isNot(contains('/MIR')));
    });
  });
}
