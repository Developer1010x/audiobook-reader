import 'dart:io';

import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/ui/assist/summary_sheet.dart';
import 'package:audiobook_reader/ui/reader/slide_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

Book _book(String ext) => Book(
      file: File('/nowhere/deck.$ext'),
      title: 'deck',
      ext: ext,
      sizeBytes: 1,
    );

void main() {
  group('SlideView', () {
    testWidgets('speaker notes are hidden until asked for', (tester) async {
      var shown = false;
      await tester.pumpWidget(StatefulBuilder(
        builder: (context, setState) => _host(SlideView(
          isEmpty: false,
          night: false,
          notes: 'Stress the light stage.',
          showNotes: shown,
          onToggleNotes: () => setState(() => shown = !shown),
          child: const Text('Photosynthesis'),
        )),
      ));

      expect(find.text('Photosynthesis'), findsOneWidget);
      expect(find.text('Stress the light stage.'), findsNothing);

      await tester.tap(find.text('Show speaker notes'));
      await tester.pump();
      expect(find.text('Stress the light stage.'), findsOneWidget);

      await tester.tap(find.text('Hide speaker notes'));
      await tester.pump();
      expect(find.text('Stress the light stage.'), findsNothing);
    });

    testWidgets('no notes, no toggle; a blank slide says so', (tester) async {
      await tester.pumpWidget(_host(const SlideView(
        isEmpty: true,
        night: false,
        child: Text('unused'),
      )));
      expect(find.textContaining('speaker notes'), findsNothing);
      expect(find.text('No text on this slide.'), findsOneWidget);
    });

    testWidgets('keeps a slide shape', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(_host(const SlideView(
        isEmpty: false,
        night: false,
        child: Text('Short'),
      )));
      final size = tester.getSize(find.byType(DecoratedBox).first);
      expect(size.height, closeTo(size.width * 9 / 16, 1));
    });
  });

  group('AI defaults for slides', () {
    test('Explain is the default for a deck, apart from the book default',
        () async {
      SharedPreferences.setMockInitialValues({'ai_mode': 'interview'});
      final settings = await SettingsService.load();
      expect(_book('pptx').isPresentation, isTrue);
      expect(_book('odp').isPresentation, isTrue);
      expect(_book('docx').isPresentation, isFalse);
      expect(settings.slidesAiMode, AiMode.explain);
      expect(settings.aiMode, AiMode.interview);

      await settings.setSlidesAiMode(AiMode.teach);
      expect(settings.slidesAiMode, AiMode.teach);
      expect(settings.aiMode, AiMode.interview);
    });

    testWidgets('the AI panel offers "Explain this slide" only for a deck',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsService.load();
      await tester.binding.setSurfaceSize(const Size(800, 3000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Future<void> open(String ext) async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SummarySheet(
              key: UniqueKey(),
              book: _book(ext),
              settings: settings,
              initialPage: 2,
              pageCount: 5,
              textProvider: (_, _) async => 'Slide text.',
              embedded: true,
            ),
          ),
        ));
        await tester.pump();
      }

      await open('pptx');
      expect(find.text('Explain this slide'), findsOneWidget);
      final explain = tester.widget<ChoiceChip>(
          find.widgetWithText(ChoiceChip, 'Explain'));
      expect(explain.selected, isTrue);
      expect(find.widgetWithText(ChoiceChip, 'Teach'), findsOneWidget);

      await open('docx');
      expect(find.text('Explain this slide'), findsNothing);
      expect(
          tester
              .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Summary'))
              .selected,
          isTrue);
    });
  });
}
