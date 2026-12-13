import 'dart:io';

import 'package:audiobook_reader/services/updates/release_info.dart';
import 'package:path/path.dart' as p;

/// Puts a downloaded, verified update in place of this copy and restarts it.
///
/// A running app cannot safely overwrite itself, so each platform gets a small
/// script that waits for this process to end, swaps the files, and starts the
/// new version. The caller quits as soon as [install] returns true.
class Installer {
  const Installer._();

  /// What happened, for the screen to say.
  static Future<InstallOutcome> install(File update, InstallKind kind) async {
    final exe = Platform.resolvedExecutable;
    final work = update.parent.path;
    switch (kind) {
      case InstallKind.macApp:
        final app = exe.substring(0, exe.indexOf('.app/') + 4);
        final script = File(p.join(work, 'update.sh'))
          ..writeAsStringSync(macScript(pid, update.path, app, work));
        await _detach('/bin/sh', [script.path]);
        return InstallOutcome.restarting;
      case InstallKind.windowsFolder:
        final script = File(p.join(work, 'update.cmd'))
          ..writeAsStringSync(windowsScript(pid, update.path, p.dirname(exe), work)
              .replaceAll('\n', '\r\n'));
        await _detach('cmd', ['/c', script.path]);
        return InstallOutcome.restarting;
      case InstallKind.appImage:
        final target = Platform.environment['APPIMAGE']!;
        final staged = '$target.new';
        await update.copy(staged);
        await Process.run('chmod', ['+x', staged]);
        // Renaming over a running file is safe on Linux: the old one lives on
        // until this process ends.
        await File(staged).rename(target);
        await _detach(target, const []);
        return InstallOutcome.restarting;
      case InstallKind.linuxFolder:
        final script = File(p.join(work, 'update.sh'))
          ..writeAsStringSync(linuxScript(pid, update.path, p.dirname(exe), work));
        await _detach('/bin/sh', [script.path]);
        return InstallOutcome.restarting;
      case InstallKind.debian:
        // Installed for everyone, so it needs an administrator. Hand the
        // package to the system's installer, the usual way to ask.
        final home = Platform.environment['HOME'] ?? work;
        final downloads = Directory(p.join(home, 'Downloads'));
        final keep = await update.copy(p.join(
            downloads.existsSync() ? downloads.path : work, p.basename(update.path)));
        await Process.start('xdg-open', [keep.path],
            mode: ProcessStartMode.detached);
        return InstallOutcome.handedToSystem;
    }
  }

  static Future<void> _detach(String exe, List<String> args) =>
      Process.start(exe, args, mode: ProcessStartMode.detached);

  /// Shell-quoted, for paths with spaces and quotes in them.
  static String _q(String s) => "'${s.replaceAll("'", r"'\''")}'";

  static String macScript(int pid, String dmg, String app, String work) => '''
#!/bin/sh
while kill -0 $pid 2>/dev/null; do sleep 0.5; done
MNT=${_q(p.join(work, 'mnt'))}
mkdir -p "\$MNT"
hdiutil attach -nobrowse -readonly -mountpoint "\$MNT" ${_q(dmg)} || exit 1
NEW=\$(find "\$MNT" -maxdepth 1 -name '*.app' | head -1)
APP=${_q(app)}
if [ -n "\$NEW" ]; then
  rm -rf "\$APP.old" && mv "\$APP" "\$APP.old" &&
  if ditto "\$NEW" "\$APP"; then rm -rf "\$APP.old"; else rm -rf "\$APP"; mv "\$APP.old" "\$APP"; fi
fi
hdiutil detach -quiet "\$MNT"
open "\$APP"
rm -rf ${_q(work)}
''';

  static String linuxScript(int pid, String tarball, String dir, String work) => '''
#!/bin/sh
while kill -0 $pid 2>/dev/null; do sleep 0.5; done
cd ${_q(work)} && tar xzf ${_q(tarball)} || exit 1
cp -rf audiobook-reader/. ${_q(dir)}/
${_q(p.join(dir, 'audiobook_reader'))} >/dev/null 2>&1 &
rm -rf ${_q(work)}
''';

  /// Copies over the folder rather than mirroring it, so that whatever else a
  /// user keeps beside the app is never deleted.
  static String windowsScript(int pid, String zip, String dir, String work) => '''
@echo off
:wait
tasklist /FI "PID eq $pid" | find "$pid" >nul && (timeout /t 1 /nobreak >nul & goto wait)
tar -xf "$zip" -C "$work" || exit /b 1
for /d %%D in ("$work\\Audier-*-windows") do robocopy "%%D\\Audier" "$dir" /E /NFL /NDL /NJH /NJS /NP >nul
start "" "$dir\\audiobook_reader.exe"
''';
}

enum InstallOutcome { restarting, handedToSystem }
