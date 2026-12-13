import 'package:audiobook_reader/services/llm/providers/openai_compatible_provider.dart';
import 'package:audiobook_reader/services/playback/desktop_tray.dart';
import 'package:audiobook_reader/services/playback/mpris_server.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/stats_service.dart';
import 'package:audiobook_reader/services/preferences/theme_controller.dart';
import 'package:audiobook_reader/ui/launch_screen.dart';
import 'package:audiobook_reader/ui/library/library_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // espeak-ng is inside a native library, where Flutter cannot find its licence
  // by itself.
  LicenseRegistry.addLicense(() async* {
    for (final file in const ['NOTICE.md', 'GPL-3.0']) {
      yield LicenseEntryWithLineBreaks(const ['espeak-ng'],
          await rootBundle.loadString('assets/licenses/$file'));
    }
  });
  await pdfrxFlutterInitialize();

  final settings = await SettingsService.load();
  LocalServerProvider.address =
      settings.localServerUrl ?? LocalServerProvider.defaultAddress;
  final stats = await StatsService.load();
  final theme = await ThemeController.load();

  runApp(AudiobookReaderApp(
    settings: settings,
    stats: stats,
    theme: theme,
  ));

  // After runApp, so neither can delay the first frame; both fail quietly on
  // a desktop without a tray or a session bus.
  await DesktopTray.start();
  await MprisServer.start();
}

class AudiobookReaderApp extends StatelessWidget {
  final SettingsService settings;
  final StatsService stats;
  final ThemeController theme;

  const AudiobookReaderApp({
    super.key,
    required this.settings,
    required this.stats,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    // Rebuilds the whole app when appearance changes, so switching to dark
    // takes effect immediately rather than on the next navigation.
    return ListenableBuilder(
      listenable: theme,
      builder: (context, _) => MaterialApp(
        title: 'Audier',
        debugShowCheckedModeBanner: false,
        theme: theme.light,
        darkTheme: theme.dark,
        themeMode: theme.mode,
        home: LaunchGate(
          child: LibraryScreen(
            settings: settings,
            stats: stats,
            theme: theme,
          ),
        ),
      ),
    );
  }
}
