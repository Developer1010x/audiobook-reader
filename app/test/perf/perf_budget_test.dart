import 'dart:io';
import 'dart:math';

import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/models/library_node.dart';
import 'package:audiobook_reader/services/document/text_document.dart';
import 'package:audiobook_reader/services/library/library_service.dart';
import 'package:audiobook_reader/services/library/recommender.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/stats_service.dart';
import 'package:audiobook_reader/services/preferences/theme_controller.dart';
import 'package:audiobook_reader/services/rag/ask_book.dart';
import 'package:audiobook_reader/services/rag/key_passages.dart';
import 'package:audiobook_reader/services/rag/keyword_index.dart';
import 'package:audiobook_reader/services/rag/passages.dart';
import 'package:audiobook_reader/ui/library/library_screen.dart';
import 'package:audiobook_reader/ui/reader/text_reader_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Timing budgets for the paths a large library or a long book makes slow.
///
/// The limits are several times what the code takes today, on purpose: they
/// are here to catch a return to the old behaviour (seconds, not
/// milliseconds), not to fail a slow CI runner. Each prints its median, so a
/// run with `-r expanded` doubles as the benchmark.

/// Median of [runs] timings, in milliseconds.
Future<double> _median(int runs, Future<void> Function() body) async {
  await body(); // warm-up: the first run pays for JIT compilation
  final times = <int>[];
  for (var i = 0; i < runs; i++) {
    final watch = Stopwatch()..start();
    await body();
    times.add(watch.elapsedMicroseconds);
  }
  times.sort();
  return times[runs ~/ 2] / 1000;
}

void _report(String name, double ms) =>
    // ignore: avoid_print
    print('perf: ${name.padRight(36)} ${ms.toStringAsFixed(1)} ms');

/// A book's worth of deterministic prose: [pages] pages of about 2,000
/// characters, from a vocabulary with a few rare words, so BM25 and key
/// passages have something to rank.
List<PageText> _syntheticBook(int pages) {
  final random = Random(7);
  const common = [
    'variation', 'species', 'nature', 'selection', 'animals', 'plants',
    'common', 'great', 'many', 'conditions', 'life', 'forms', 'structure',
    'differences', 'believe', 'cases', 'parts', 'period', 'country', 'water',
  ];
  const rare = ['pigeon', 'barnacle', 'orchid', 'glacier', 'mollusc', 'finch'];
  return [
    for (var n = 1; n <= pages; n++)
      (
        page: n,
        text: List.generate(24, (_) {
          final words = List.generate(12 + random.nextInt(8), (_) {
            if (random.nextInt(40) == 0) return rare[random.nextInt(rare.length)];
            return common[random.nextInt(common.length)];
          });
          return '${words.join(' ')}.';
        }).join(' '),
      ),
  ];
}

const _samples = '/Users/Shared/Audier Samples';

void main() {
  group('library of 5,000 books', () {
    late Directory root;
    late List<Book> books;

    setUpAll(() async {
      root = Directory.systemTemp.createTempSync('audier_perf_library');
      for (var a = 0; a < 25; a++) {
        for (var b = 0; b < 10; b++) {
          final dir = Directory('${root.path}/Subject $a/Topic $b')
            ..createSync(recursive: true);
          for (var c = 0; c < 20; c++) {
            File('${dir.path}/Book $a-$b-$c Learning Networks.pdf')
                .writeAsStringSync('x' * (c + 1));
          }
        }
      }
      books = await LibraryService.scan(root.path);
    });
    tearDownAll(() => root.deleteSync(recursive: true));

    test('scans, builds its tree, searches and recommends in time', () async {
      expect(books, hasLength(5000));

      final scan = await _median(3, () => LibraryService.scan(root.path));
      _report('scan', scan);
      expect(scan, lessThan(10000));

      final tree = await _median(5, () async {
        LibraryFolder.build(books, root.path);
      });
      _report('tree', tree);
      expect(tree, lessThan(250));
      expect(LibraryFolder.build(books, root.path).totalBooks, 5000);

      final search = await _median(5, () async {
        LibraryService.search(books, 'learning net');
      });
      _report('search', search);
      expect(search, lessThan(200));

      final input = buildRecommenderInput(
        books: books,
        recentIds: [for (var i = 0; i < 12; i++) books[i * 97].id],
        favouriteIds: {for (var i = 0; i < 20; i++) books[i * 53].id},
        progressOf: (id) => id.hashCode % 3 == 0 ? 0.3 : 0,
        typeOf: (_) => 'textbook',
        annotationsOf: (_) => 0,
      );
      final recommend = await _median(5, () async {
        Recommender.score(input);
      });
      _report('recommender', recommend);
      expect(recommend, lessThan(500));
    });
  });

  group('preparing a whole book for questions', () {
    final pages = _syntheticBook(400);
    final passages = splitPassages(pages);
    final text = pages.map((p) => p.text).join(' ');

    test('word splitting is linear and cheap', () async {
      // The Unicode-class regex this replaced took ~0.8 s over a book this
      // size; the scanner takes a few tens of milliseconds.
      final words = await _median(5, () async {
        KeywordIndex.words(text).length;
      });
      _report('words() over ${text.length ~/ 1000} kB', words);
      expect(words, lessThan(300));
    });

    test('splitting, indexing and choosing key passages', () async {
      final split = await _median(5, () async => splitPassages(pages));
      _report('split ${passages.length} passages', split);
      expect(split, lessThan(500));

      final index = await _median(5, () async {
        KeywordIndex([for (final p in passages) p.text]);
      });
      _report('BM25 index', index);
      expect(index, lessThan(500));

      final key = await _median(5, () async => keyPassages(passages, 24000));
      _report('key passages', key);
      expect(key, lessThan(1000));
    });

    test('off the UI thread, the prepared book is the same book', () async {
      final inline = AskBook(pages);
      final prepared = await AskBook.prepare(pages);
      expect(prepared.pageCount, inline.pageCount);
      expect([for (final p in prepared.passages) (p.page, p.text)],
          [for (final p in inline.passages) (p.page, p.text)]);
    });
  });

  group('sample books', () {
    final origin = File('$_samples/Study/The Origin of Species.epub');

    test('a long EPUB opens quickly', () async {
      final book = Book(
          file: origin,
          title: 'Origin',
          ext: 'epub',
          sizeBytes: origin.lengthSync());
      final open = await _median(3, () => TextDocument.open(book));
      _report('open Origin of Species', open);
      expect(open, lessThan(3000));
    }, skip: origin.existsSync() ? false : 'sample books not installed');
  });

  group('rebuilds', () {
    setUp(() => SharedPreferences.setMockInitialValues({'updates_auto': false}));
    tearDown(() => debugOnRebuildDirtyWidget = null);

    testWidgets('following the voice repaints the text, not the screen',
        (tester) async {
      final settings = await SettingsService.load();
      final stats = await StatsService.load();
      final dir = Directory.systemTemp.createTempSync('audier_perf_reader');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/book.txt')
        ..writeAsStringSync(List.generate(
            40,
            (p) => List.generate(
                12, (s) => 'Sentence $s of paragraph $p is here.').join(' '),
          ).join('\n\n'));
      final book = Book(
          file: file, title: 'Book', ext: 'txt', sizeBytes: file.lengthSync());

      await tester.runAsync(() async {
        await tester.pumpWidget(MaterialApp(
            home: TextReaderScreen(
                book: book, settings: settings, stats: stats)));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      // The highlight is driven exactly as the TTS drives it.
      final state = tester.state(find.byType(TextReaderScreen)) as dynamic;
      final onSegment = state.tts.onSegment as void Function(int?);

      var rebuilds = 0;
      debugOnRebuildDirtyWidget = (_, _) => rebuilds++;
      final counts = <int>[];
      for (var i = 0; i < 5; i++) {
        rebuilds = 0;
        onSegment(i);
        await tester.pump();
        counts.add(rebuilds);
      }
      debugOnRebuildDirtyWidget = null;
      // ignore: avoid_print
      print('perf: reader rebuilds per sentence       $counts');
      // A screen-wide setState rebuilt 424 widgets per sentence; the text
      // alone is under 20.
      expect(counts.reduce(max), lessThan(60));

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an idle library schedules no frames', (tester) async {
      final dir = Directory.systemTemp.createTempSync('audier_perf_idle');
      addTearDown(() => dir.deleteSync(recursive: true));
      for (var c = 0; c < 50; c++) {
        File('${dir.path}/Book $c.txt').writeAsStringSync('x');
      }
      SharedPreferences.setMockInitialValues(
          {'library_path': dir.path, 'updates_auto': false});
      final settings = await SettingsService.load();
      final stats = await StatsService.load();
      final theme = await ThemeController.load();

      await tester.runAsync(() async {
        await tester.pumpWidget(MaterialApp(
            home: LibraryScreen(
                settings: settings, stats: stats, theme: theme)));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pump();
      expect(find.textContaining('Search all 50'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      // Nothing on the library ticks: no clock, no polling rebuild.
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(const SizedBox());
    });
  });
}
