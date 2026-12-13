import 'package:audiobook_reader/models/book_language.dart';
import 'package:audiobook_reader/ui/reader/reader_dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('voices group by language, in the order they are listed', () {
    final groups = groupVoices(const [
      'kokoro:af_heart',
      'kokoro:ef_dora',
      'de_DE-thorsten-high',
      'kokoro:bm_fable',
      'es_ES-davefx-medium',
    ]);
    // Records compare lists by identity, so flatten for the comparison.
    expect([for (final (h, vs) in groups) '$h: ${vs.join(', ')}'], [
      'English: kokoro:af_heart, kokoro:bm_fable',
      'Spanish: kokoro:ef_dora, es_ES-davefx-medium',
      'Other voices: de_DE-thorsten-high',
    ]);
  });

  testWidgets('an English-only list has no headings', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showVoiceDialog(context,
              voices: const ['kokoro:af_heart', 'kokoro:bm_fable'],
              current: 'kokoro:af_heart'),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Heart — warm American woman'), findsOneWidget);
    expect(find.text('English'), findsNothing);
    expect(find.text('This book is in'), findsNothing);
  });

  testWidgets('narrators sit under their language; choosing one returns it',
      (tester) async {
    late Future<VoiceChoice?> result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => result = showVoiceDialog(context,
              voices: const ['kokoro:af_heart', 'kokoro:ff_siwis'],
              current: 'kokoro:af_heart',
              bookLanguage: BookLanguage.french,
              askLanguage: true),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsOneWidget);
    expect(find.text('This book is in'), findsOneWidget);
    // The dropdown shows the book's language; the heading says it again.
    expect(find.text('French'), findsNWidgets(2));
    await tester.tap(find.text('Siwis — French woman'));
    await tester.pumpAndSettle();
    final choice = await result;
    expect(choice, isA<VoicePicked>());
    expect((choice! as VoicePicked).voice, 'kokoro:ff_siwis');
  });

  testWidgets('correcting the language closes with it', (tester) async {
    late Future<VoiceChoice?> result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => result = showVoiceDialog(context,
              voices: const ['kokoro:af_heart', 'kokoro:ef_dora'],
              current: 'kokoro:af_heart',
              askLanguage: true),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not detected'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Italian').last);
    await tester.pumpAndSettle();
    final choice = await result;
    expect(choice, isA<LanguagePicked>());
    expect((choice! as LanguagePicked).language, BookLanguage.italian);
  });
}
