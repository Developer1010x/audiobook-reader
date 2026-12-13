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
          ..writeAsStringSync(windowsScript(pid).replaceAll('\n', '\r\n'));
        await _detach('cmd', ['/c', script.path],
            environment: windowsEnvironment(update.path, p.dirname(exe), work));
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

  static Future<void> _detach(String exe, List<String> args,
          {Map<String, String>? environment}) =>
      Process.start(exe, args,
          environment: environment, mode: ProcessStartMode.detached);

  /// Shell-quoted, for paths with spaces and quotes in them.
  static String _q(String s) => "'${s.replaceAll("'", r"'\''")}'";

  static String macScript(int pid, String dmg, String app, String work) => '''
#!/bin/sh
while kill -0 $pid 2>/dev/null; do sleep 0.5; done
MNT=${_q(p.join(work, 'mnt'))}
APP=${_q(app)}
mkdir -p "\$MNT"
# A failed update still reopens the copy that was closed for it.
if hdiutil attach -nobrowse -readonly -mountpoint "\$MNT" ${_q(dmg)}; then
  NEW=\$(find "\$MNT" -maxdepth 1 -name '*.app' | head -1)
  if [ -n "\$NEW" ]; then
    rm -rf "\$APP.old" && mv "\$APP" "\$APP.old" &&
    if ditto "\$NEW" "\$APP"; then rm -rf "\$APP.old"; else rm -rf "\$APP"; mv "\$APP.old" "\$APP"; fi
  fi
  hdiutil detach -quiet "\$MNT"
fi
open "\$APP"
rm -rf ${_q(work)}
''';

  static String linuxScript(int pid, String tarball, String dir, String work) => '''
#!/bin/sh
while kill -0 $pid 2>/dev/null; do sleep 0.5; done
# A failed update still reopens the copy that was closed for it.
cd ${_q(work)} && tar xzf ${_q(tarball)} && cp -rf audiobook-reader/. ${_q(dir)}/
${_q(p.join(dir, 'audiobook_reader'))} >/dev/null 2>&1 &
rm -rf ${_q(work)}
''';

  /// Copies over the folder rather than mirroring it, so that whatever else a
  /// user keeps beside the app is never deleted.
  ///
  /// The paths come from [windowsEnvironment], never the text: cmd reads a
  /// script in the console's code page, so a name like `José` written into it
  /// as UTF-8 is garbled, while a variable keeps it intact.
  static String windowsScript(int pid) => '''
@echo off
:wait
tasklist /FI "PID eq $pid" | find "$pid" >nul && (timeout /t 1 /nobreak >nul & goto wait)
tar -xf "%AUDIER_ZIP%" -C "%AUDIER_WORK%" || goto launch
for /d %%D in ("%AUDIER_WORK%\\Audier-*-windows") do robocopy "%%D\\Audier" "%AUDIER_DIR%" /E /NFL /NDL /NJH /NJS /NP >nul
:launch
start "" "%AUDIER_DIR%\\audiobook_reader.exe"
''';

  static Map<String, String> windowsEnvironment(
          String zip, String dir, String work) =>
      {'AUDIER_ZIP': zip, 'AUDIER_DIR': dir, 'AUDIER_WORK': work};
}

enum InstallOutcome { restarting, handedToSystem }
