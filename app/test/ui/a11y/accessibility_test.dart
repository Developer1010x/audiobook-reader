import 'dart:io';

import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/playback/pause_controller.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/stats_service.dart';
import 'package:audiobook_reader/services/preferences/theme_controller.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:audiobook_reader/ui/brand.dart';
import 'package:audiobook_reader/ui/car_mode/car_mode_screen.dart';
import 'package:audiobook_reader/ui/library/book_tile.dart';
import 'package:audiobook_reader/ui/library/continue_listening.dart';
import 'package:audiobook_reader/ui/library/library_screen.dart';
import 'package:audiobook_reader/ui/library/library_tiles.dart';
import 'package:audiobook_reader/ui/reader/pause_widgets.dart';
import 'package:audiobook_reader/ui/reader/reader_chrome.dart';
import 'package:audiobook_reader/ui/reader/text_reader_screen.dart';
import 'package:audiobook_reader/ui/settings/settings_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// WCAG 2.x contrast ratio of two opaque colours.
double contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

/// Every theme the app can show: both brightnesses, normal and high contrast,
/// with each accent.
final themes = [
  for (final accent in AccentColour.values)
    for (final brightness in Brightness.values)
      for (final high in [false, true])
        (
          '${accent.name} ${brightness.name}${high ? ' high-contrast' : ''}',
          ThemeController.buildTheme(brightness, accent.seed, high),
        ),
];

/// The three looks screens are checked in.
final looks = {
  'light': ThemeController.buildTheme(Brightness.light, Brand.indigo, false),
  'dark': ThemeController.buildTheme(Brightness.dark, Brand.indigo, false),
  'high contrast': ThemeController.buildTheme(Brightness.dark, Brand.indigo, true),
};

/// Nodes that can be tapped but say nothing about what they do.
List<String> unlabelledButtons(WidgetTester tester) {
  final found = <String>[];
  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    if (data.hasAction(SemanticsAction.tap) &&
        !data.flagsCollection.isHidden &&
        data.label.isEmpty &&
        data.tooltip.isEmpty &&
        data.value.isEmpty) {
      found.add('$node');
    }
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
  return found;
}

void main() {
  group('contrast (WCAG AA)', () {
    test('text on every surface it is set on', () {
      final failures = <String>[];
      void check(String name, String pair, Color fg, Color bg, double min) {
        final r = contrast(fg, bg);
        if (r < min) failures.add('$name: $pair ${r.toStringAsFixed(2)} < $min');
      }

      for (final (name, theme) in themes) {
        final s = theme.colorScheme;
        final grounds = {
          'surface': s.surface,
          // Cards and the Continue listening panel.
          'containerLow': s.surfaceContainerLow,
          // Dialogs.
          'containerHigh': s.surfaceContainerHigh,
        };
        for (final MapEntry(key: ground, value: bg) in grounds.entries) {
          check(name, 'onSurface/$ground', s.onSurface, bg, 4.5);
          check(name, 'onSurfaceVariant/$ground', s.onSurfaceVariant, bg, 4.5);
          // Secondary text throughout the app is set in outline.
          check(name, 'outline/$ground', s.outline, bg, 4.5);
          // Text buttons.
          check(name, 'primary/$ground', s.primary, bg, 4.5);
          check(name, 'error/$ground', s.error, bg, 4.5);
        }
        check(name, 'onPrimary/primary', s.onPrimary, s.primary, 4.5);
        // The paused bar.
        check(name, 'onSurface/containerHighest', s.onSurface,
            s.surfaceContainerHighest, 4.5);
      }
      expect(failures, isEmpty);
    });

    test('the amber voice button', () {
      expect(contrast(Brand.onVoice, Brand.voice), greaterThanOrEqualTo(4.5));
    });

    test('body text under the spoken-sentence highlight', () {
      // The alpha the text reader paints the spoken sentence with
      // (text_reader_screen.dart); the PDF reader's 0.38 sits under the page
      // image's own black text, which only gets darker against it.
      Color behind(Color ground) =>
          Color.alphaBlend(Brand.voice.withValues(alpha: 0.32), ground);
      for (final (name, theme) in themes) {
        final s = theme.colorScheme;
        expect(contrast(s.onSurface, behind(s.surface)),
            greaterThanOrEqualTo(4.5), reason: name);
      }
      // Night mode's own page colours.
      expect(contrast(const Color(0xFFD8D8DC), behind(kNightBackground)),
          greaterThanOrEqualTo(4.5));
      expect(contrast(Colors.black, behind(Colors.white)),
          greaterThanOrEqualTo(4.5));
    });

    test('listening progress is visible against its track and card', () {
      for (final (name, theme) in themes) {
        final s = theme.colorScheme;
        final bar = theme.brightness == Brightness.dark
            ? Brand.voiceDeep
            : Brand.voiceOnPaper;
        expect(contrast(bar, s.surfaceContainerHighest),
            greaterThanOrEqualTo(3), reason: '$name track');
        expect(contrast(bar, s.surfaceContainerLow),
            greaterThanOrEqualTo(3), reason: '$name card');
      }
    });
  });

  group('screens', () {
    const keys = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    setUp(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(keys, (_) async => null));
    tearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(keys, null));

    Future<(SettingsService, StatsService, ThemeController)> services(
        [Map<String, Object> prefs = const {}]) async {
      SharedPreferences.setMockInitialValues(
          {'updates_auto': false, ...prefs});
      return (
        await SettingsService.load(),
        await StatsService.load(),
        await ThemeController.load(),
      );
    }

    Widget app(Widget home, {ThemeData? theme, double scale = 1}) =>
        MaterialApp(
          theme: theme ?? looks['light'],
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: home,
            ),
          ),
        );

    Future<void> checkGuidelines(WidgetTester tester,
        {bool contrast = true}) async {
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      if (contrast) {
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      }
    }

    group('settings', () {
      for (final MapEntry(key: look, value: theme) in looks.entries) {
        testWidgets('labels and contrast, $look', (tester) async {
          final semantics = tester.ensureSemantics();
          final (settings, _, controller) = await services();
          await tester.binding.setSurfaceSize(const Size(900, 4000));
          await tester.pumpWidget(app(
              SettingsScreen(settings: settings, theme: controller),
              theme: theme));
          await tester.pumpAndSettle();
          await checkGuidelines(tester);
          // Accent swatches are buttons that say which one is chosen.
          expect(
              tester.getSemantics(find.descendant(
                  of: find.byTooltip('Indigo'), matching: find.byType(InkWell))),
              isSemantics(
                tooltip: 'Indigo',
                isButton: true,
                isSelected: true,
                hasSelectedState: true,
                isInMutuallyExclusiveGroup: true,
                hasTapAction: true,
              ));
          semantics.dispose();
        });
      }

      testWidgets('survives 2x text', (tester) async {
        final (settings, _, controller) = await services();
        await tester.binding.setSurfaceSize(const Size(800, 6000));
        await tester.pumpWidget(app(
            SettingsScreen(settings: settings, theme: controller),
            scale: 2));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('an accent can be chosen from the keyboard', (tester) async {
        final (settings, _, controller) = await services();
        await tester.binding.setSurfaceSize(const Size(900, 4000));
        await tester.pumpWidget(
            app(SettingsScreen(settings: settings, theme: controller)));
        await tester.pumpAndSettle();
        // Tab until the Forest swatch has focus, then press Enter.
        var found = false;
        for (var i = 0; i < 80 && !found; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          final focused = FocusManager.instance.primaryFocus?.context;
          found = focused != null &&
              focused.findAncestorWidgetOfExactType<Tooltip>()?.message ==
                  'Forest';
        }
        expect(found, isTrue, reason: 'Tab reaches the accent swatches');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(controller.accent, AccentColour.forest);
      });
    });

    group('library', () {
      for (final MapEntry(key: look, value: theme) in looks.entries) {
        testWidgets('labels and contrast, $look', (tester) async {
          final semantics = tester.ensureSemantics();
          final (settings, stats, controller) = await services();
          await tester.binding.setSurfaceSize(const Size(1000, 800));
          await tester.pumpWidget(app(
              LibraryScreen(
                  settings: settings, stats: stats, theme: controller),
              theme: theme));
          await tester.pumpAndSettle();
          await checkGuidelines(tester);
          expect(find.byTooltip('More options'), findsOneWidget);
          semantics.dispose();
        });
      }

      testWidgets('survives 2x text', (tester) async {
        final (settings, stats, controller) = await services();
        await tester.binding.setSurfaceSize(const Size(800, 600));
        await tester.pumpWidget(app(
            LibraryScreen(settings: settings, stats: stats, theme: controller),
            scale: 2));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('Continue listening: progress is announced, the cover is not '
          'read twice, and it fits 2x text', (tester) async {
        final semantics = tester.ensureSemantics();
        final (settings, _, _) = await services();
        await tester.binding.setSurfaceSize(const Size(700, 600));
        final book = Book(
            file: File('/nowhere/Moby Dick.txt'),
            title: 'Moby Dick',
            ext: 'txt',
            sizeBytes: 1);
        await tester.pumpWidget(app(
            ContinueListening(
              book: book,
              settings: settings,
              progress: 0.4,
              where: 'Page 12 of 30',
              onListen: () {},
              onOpen: () {},
            ),
            scale: 2));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
            tester.getSemantics(find.bySemanticsLabel('Listening progress')),
            isSemantics(label: 'Listening progress', value: '40'));
        // The card itself stays a card, not a progress bar.
        // Once in the heading, never again from the generated cover.
        expect(find.bySemanticsLabel(RegExp('Moby Dick')), findsOneWidget);
        final card =
            tester.getSemantics(find.bySemanticsLabel(RegExp('Moby Dick')));
        expect('Moby Dick'.allMatches(card.label).length, 1);
        expect(card.getSemanticsData().role, isNot(SemanticsRole.progressBar));
        await checkGuidelines(tester);
        semantics.dispose();
      });
      testWidgets('book tiles: labelled star, progress as its own node',
          (tester) async {
        final semantics = tester.ensureSemantics();
        final book = Book(
            file: File('/nowhere/Emma.txt'),
            title: 'Emma',
            ext: 'txt',
            sizeBytes: 1);
        final (settings, _, _) = await services(
            {'last_page:${book.id}': 5, 'page_count:${book.id}': 10});
        await tester.pumpWidget(app(Scaffold(
          body: Column(children: [
            SizedBox(
              width: 160,
              height: 260,
              child: BookPoster(
                  book: book,
                  settings: settings,
                  onTap: () {},
                  onToggleFavourite: () {}),
            ),
            BookRow(
                book: book,
                settings: settings,
                onTap: () {},
                onToggleFavourite: () {}),
          ]),
        )));
        await tester.pump();
        expect(find.byTooltip('Favourite'), findsNWidgets(2));
        final bar = tester.getSemantics(find.bySemanticsLabel('Reading progress'));
        expect(bar.getSemanticsData().role, SemanticsRole.progressBar);
        expect(bar.label, 'Reading progress',
            reason: 'not merged with the tile around it');
        expect(unlabelledButtons(tester), isEmpty);
        semantics.dispose();
      });
    });

    group('text reader', () {
      late Directory dir;
      setUp(() => dir = Directory.systemTemp.createTempSync('a11y'));
      tearDown(() => dir.deleteSync(recursive: true));

      Future<void> open(WidgetTester tester,
          {ThemeData? theme, double scale = 1}) async {
        final file = File('${dir.path}/story.txt')
          ..writeAsStringSync('${List.filled(400, 'The whale swam on. ').join()}\n');
        final book = Book(
            file: file, title: 'Story', ext: 'txt', sizeBytes: file.lengthSync());
        final (settings, stats, _) = await services();
        await tester.binding.setSurfaceSize(const Size(1000, 800));
        await tester.runAsync(() async {
          await tester.pumpWidget(app(
              TextReaderScreen(book: book, settings: settings, stats: stats),
              theme: theme,
              scale: scale));
          await Future<void>.delayed(const Duration(milliseconds: 300));
        });
        await tester.pump();
        await tester.pump();
      }

      for (final MapEntry(key: look, value: theme) in looks.entries) {
        testWidgets('every control is labelled, $look', (tester) async {
          final semantics = tester.ensureSemantics();
          await open(tester, theme: theme);
          for (final tip in ['Previous page', 'Next page', 'More options']) {
            expect(find.byTooltip(tip), findsOneWidget, reason: tip);
          }
          expect(find.bySemanticsLabel('Reading speed'), findsOneWidget);
          // Not labeledTapTargetGuideline: the page is selectable text, whose
          // node carries the book text as its value and long-press to select,
          // and that guideline wants a label on it too.
          expect(unlabelledButtons(tester), isEmpty);
          semantics.dispose();
          await tester.pumpWidget(const SizedBox());
        });
      }

      testWidgets('survives 2x text', (tester) async {
        await open(tester, scale: 2);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    });

    group('Car Mode', () {
      Widget car() => CarModeScreen(
            tts: TtsService(preferNeural: false),
            title: 'Moby Dick',
            page: 3,
            pageCount: 90,
            onPlayPause: () {},
            onSkipSentence: (_) {},
            onSkipPage: (_) {},
            onExit: () {},
            onSetRate: (_) async {},
            onBookmark: () async => true,
            onAddSleep: (_) async => true,
            onCancelSleep: () {},
          );

      testWidgets('labelled, large targets, readable', (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.binding.setSurfaceSize(const Size(1000, 700));
        await tester.pumpWidget(app(car()));
        await tester.pump();
        await checkGuidelines(tester);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        semantics.dispose();
      });

      testWidgets('survives 2x text', (tester) async {
        await tester.binding.setSurfaceSize(const Size(1000, 700));
        await tester.pumpWidget(app(car(), scale: 2));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    });

    group('paused bar', () {
      Widget bar() => Scaffold(
            body: Center(
              child: PausedBar(
                pause: PauseController(),
                page: 4,
                onResume: () {},
                onBack: () {},
                onForward: () {},
                onBookmark: () {},
                onOptions: () {},
              ),
            ),
          );

      for (final MapEntry(key: look, value: theme) in looks.entries) {
        testWidgets('labels and contrast, $look', (tester) async {
          final semantics = tester.ensureSemantics();
          await tester.pumpWidget(app(bar(), theme: theme));
          await checkGuidelines(tester);
          semantics.dispose();
        });
      }

      testWidgets('survives 2x text on a narrow window', (tester) async {
        await tester.binding.setSurfaceSize(const Size(600, 400));
        await tester.pumpWidget(app(bar(), scale: 2));
        expect(tester.takeException(), isNull);
      });
    });
  });

  group('keyboard', () {
    testWidgets('Escape closes a sheet and focus goes back to its opener',
        (tester) async {
      final opener = FocusNode();
      addTearDown(opener.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: looks['light'],
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              focusNode: opener,
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: (_) =>
                    TextButton(onPressed: () {}, child: const Text('Inside')),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ));
      opener.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Inside'), findsOneWidget);
      expect(opener.hasFocus, isFalse, reason: 'focus moves into the sheet');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Inside'), findsNothing);
      expect(opener.hasFocus, isTrue);
    });

    test('keyboard focus is visible on cards and swatches', () {
      for (final (name, theme) in themes) {
        expect(theme.focusColor.a, greaterThanOrEqualTo(0.2), reason: name);
      }
    });
  });

  group('reduced motion', () {
    testWidgets('screens change without a transition', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          theme: looks['light'],
          home: Builder(builder: (context) {
            ctx = context;
            return const SizedBox();
          }),
        ),
      ));
      final route = MaterialPageRoute<void>(builder: (_) => const SizedBox());
      const child = Text('page');
      for (final builder in looks['light']!.pageTransitionsTheme.builders.values) {
        final built = builder.buildTransitions(route, ctx,
            const AlwaysStoppedAnimation(0.5), kAlwaysDismissedAnimation, child);
        expect(identical(built, child), isTrue, reason: '$builder');
      }
    });

    testWidgets('and still animate for everyone else', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        theme: looks['light'],
        home: Builder(builder: (context) {
          ctx = context;
          return const SizedBox();
        }),
      ));
      final route = MaterialPageRoute<void>(builder: (_) => const SizedBox());
      const child = Text('page');
      final builder = looks['light']!
          .pageTransitionsTheme
          .builders[defaultTargetPlatform]!;
      final built = builder.buildTransitions(route, ctx,
          const AlwaysStoppedAnimation(0.5), kAlwaysDismissedAnimation, child);
      expect(identical(built, child), isFalse);
    });
  });
}
