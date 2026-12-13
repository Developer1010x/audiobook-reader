import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:audiobook_reader/core/brand.dart';
import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/preferences/stats_service.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:audiobook_reader/services/speech/word_timing.dart';
import 'package:audiobook_reader/ui/reader/slide_view.dart';
import 'package:audiobook_reader/ui/reader/text_reader_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A voice that says nothing: it records what it was asked to read and
/// reports the first segment started, as a real one does.
class _QuietTts extends TtsService {
  _QuietTts() : super(preferNeural: false);

  final spoken = <List<String>>[];

  @override
  Future<void> stop() async {}

  @override
  Future<void> speakSegments(List<String> segments) async {
    spoken.add(segments);
    onSegment?.call(0);
  }
}

const _p = 'http://schemas.openxmlformats.org/presentationml/2006/main';
const _a = 'http://schemas.openxmlformats.org/drawingml/2006/main';
const _r = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

String _rels(List<(String, String, String)> rels) => '''
<?xml version="1.0"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
${rels.map((r) => '<Relationship Id="${r.$1}" Type="$_r/${r.$2}" Target="${r.$3}"/>').join('\n')}
</Relationships>''';

String _shape(List<String> paras, String ph) => '<p:sp><p:nvSpPr>'
    '<p:cNvPr id="2" name="s"/><p:cNvSpPr/><p:nvPr>$ph</p:nvPr></p:nvSpPr>'
    '<p:spPr/><p:txBody><a:bodyPr/>'
    '${paras.map((t) => '<a:p><a:r><a:t>$t</a:t></a:r></a:p>').join()}'
    '</p:txBody></p:sp>';

/// A one-slide deck: a title over two bullets.
File _deck(Directory dir) {
  final entries = {
    'ppt/presentation.xml': '<?xml version="1.0"?>'
        '<p:presentation xmlns:p="$_p" xmlns:r="$_r"><p:sldIdLst>'
        '<p:sldId id="256" r:id="rId2"/></p:sldIdLst></p:presentation>',
    'ppt/_rels/presentation.xml.rels':
        _rels([('rId2', 'slide', 'slides/slide1.xml')]),
    'ppt/slides/slide1.xml': '<?xml version="1.0"?>'
        '<p:sld xmlns:p="$_p" xmlns:a="$_a" xmlns:r="$_r"><p:cSld><p:spTree>'
        '<p:nvGrpSpPr/><p:grpSpPr/>'
        '${_shape(['Photosynthesis'], '<p:ph type="title"/>')}'
        '${_shape(['Light is absorbed', 'Sugar is made'], '<p:ph idx="1"/>')}'
        '</p:spTree></p:cSld></p:sld>',
    'ppt/slides/_rels/slide1.xml.rels': _rels([]),
  };
  final archive = Archive();
  entries.forEach((path, content) {
    final bytes = utf8.encode(content);
    archive.add(ArchiveFile(path, bytes.length, bytes));
  });
  return File('${dir.path}/deck.pptx')
    ..writeAsBytesSync(ZipEncoder().encode(archive));
}

/// Every leaf span on screen.
List<TextSpan> _spans(WidgetTester tester) => [
      for (final rich in tester.widgetList<RichText>(find.byType(RichText)))
        ...() {
          final out = <TextSpan>[];
          rich.text.visitChildren((s) {
            if (s is TextSpan && s.text != null) out.add(s);
            return true;
          });
          return out;
        }(),
    ];

void main() {
  late Directory dir;
  late SettingsService settings;
  late StatsService stats;
  late _QuietTts tts;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'updates_auto': false});
    settings = await SettingsService.load();
    stats = await StatsService.load();
    tts = _QuietTts();
    dir = Directory.systemTemp.createTempSync('audier_reader_test');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> open(WidgetTester tester, File file) async {
    final book = Book(
        file: file,
        title: 'Book',
        ext: file.path.split('.').last,
        sizeBytes: file.lengthSync());
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          home: TextReaderScreen(
              book: book, settings: settings, stats: stats, tts: tts)));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
  }

  testWidgets(
      'a slide: the title is large, tapping a line reads from it, and the '
      'spoken word is lit inside the sentence', (tester) async {
    await open(tester, _deck(dir));
    expect(find.byType(SlideView), findsOneWidget);

    // The title is set large, the way the slide sets it.
    final title = _spans(tester).firstWhere((s) => s.text == 'Photosynthesis');
    final line = _spans(tester).firstWhere((s) => s.text!.contains('Light'));
    expect(title.style!.fontSize, greaterThan(line.style!.fontSize! * 1.5));

    // Tapping the second bullet reads from that line, not the slide's top;
    // each line is its own sentence, and the bullet is not spoken.
    await tester.tapOnText(find.textRange.ofSubstring('Sugar is made'));
    await tester.pump();
    expect(tts.spoken.single.map((s) => s.trim()), ['Sugar is made']);
    final state = tester.state(find.byType(TextReaderScreen)) as dynamic;
    expect((state.currentSentence as String).trim(), '• Sugar is made');

    // The voice reaches "Sugar": solid amber inside the sentence's amber.
    tts.onWord!(const SpokenWord(0, 2, 7));
    await tester.pump();
    final word = _spans(tester).firstWhere((s) => s.text == 'Sugar');
    expect(word.style!.color, Brand.onVoice);
    expect(word.style!.backgroundColor, Brand.voice.withValues(alpha: 0.9));
    final rest = _spans(tester).firstWhere((s) => s.text == 'made');
    expect(rest.style!.backgroundColor, Brand.voice.withValues(alpha: 0.38));
    expect(rest.style!.color, isNot(Brand.onVoice));
    final other = _spans(tester).firstWhere((s) => s.text!.contains('Light'));
    expect(other.style!.backgroundColor, isNull);

    await tester.pumpWidget(const SizedBox());
  });

  group('following the voice', () {
    File longBook() => File('${dir.path}/book.txt')
      ..writeAsStringSync(List.generate(
        40,
        (p) => List.generate(12, (s) => 'Sentence $s of paragraph $p is here.')
            .join(' '),
      ).join('\n\n'));

    testWidgets('scrolls the spoken sentence into view', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await open(tester, longBook());
      final state = tester.state(find.byType(TextReaderScreen)) as dynamic;
      final position = tester
          .stateList<ScrollableState>(find.byType(Scrollable))
          .map((s) => s.position)
          .firstWhere((p) => p.axis == Axis.vertical && p.maxScrollExtent > 0);
      expect(position.pixels, 0);

      final last = (state.sentenceCount as int) - 1;
      tts.onSegment!(last);
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      // The spoken sentence is on screen.
      final spoken = (state.currentSentence as String).trim();
      final box = tester.getRect(find.byWidgetPredicate((w) =>
          w is RichText && w.text.toPlainText().contains(spoken)));
      expect(box.bottom, greaterThan(0));
      expect(box.top, lessThan(600));

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the word walking along a sentence rebuilds only its paragraph',
        (tester) async {
      await open(tester, longBook());
      tts.onSegment!(0);
      await tester.pump();

      final rebuilt = <String>[];
      debugOnRebuildDirtyWidget = (e, _) => rebuilt.add('${e.widget.runtimeType}');
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      final counts = <int>[];
      for (final (start, end) in WordTiming.words('Sentence 0 of paragraph')) {
        rebuilt.clear();
        tts.onWord!(SpokenWord(0, start, end));
        await tester.pump();
        counts.add(rebuilt.length);
        // One paragraph and the text inside it; never the page or the screen.
        expect(rebuilt.where((w) => w == '_BlockText'), hasLength(1));
        expect(rebuilt, isNot(contains('ReadingPageView')));
        expect(rebuilt, isNot(contains('TextReaderScreen')));
      }
      debugOnRebuildDirtyWidget = null;
      // ignore: avoid_print
      print('perf: reader rebuilds per word           $counts');
      expect(counts.reduce(max), lessThan(10));

      await tester.pumpWidget(const SizedBox());
    });
  });
}
