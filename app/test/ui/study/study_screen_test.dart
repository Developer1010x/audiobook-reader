import 'dart:io';

import 'package:audiobook_reader/models/annotation.dart';
import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/study/deck_store.dart';
import 'package:audiobook_reader/services/study/study_card.dart';
import 'package:audiobook_reader/ui/reader/notes_sheet.dart';
import 'package:audiobook_reader/ui/study/study_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime(2026, 3, 10, 9);
  late DeckStore deck;

  StudyCard card(String front, String back, {String book = 'b1', int seq = 0}) =>
      StudyCard.create(
        front: front,
        back: back,
        bookId: book,
        bookTitle: 'Book $book',
        source: CardSource.flashcard,
        page: 7,
        now: now.subtract(const Duration(hours: 1)),
        seq: seq,
      );

  Widget screen({String? bookId}) => MaterialApp(
        home: StudyScreen(store: deck, clock: () => now, bookId: bookId),
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    deck = await DeckStore.load();
  });

  testWidgets('says how to get cards when there are none', (t) async {
    await t.pumpWidget(screen());
    await t.pump();
    expect(find.text('No study cards yet'), findsOneWidget);
  });

  testWidgets('front, then Space for the back, then keys to grade',
      (t) async {
    await deck.addAll([
      card('What is a monad?', 'A way to chain computations.'),
      card('Who coined it?', 'Moggi.', seq: 1),
    ]);
    await t.pumpWidget(screen());
    await t.pump();

    expect(find.text('What is a monad?'), findsOneWidget);
    expect(find.text('A way to chain computations.'), findsNothing);
    expect(find.text('2 to review'), findsOneWidget);

    // Grading before the answer is shown does nothing.
    await t.sendKeyEvent(LogicalKeyboardKey.digit3);
    await t.pump();
    expect(find.text('What is a monad?'), findsOneWidget);

    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(find.text('A way to chain computations.'), findsOneWidget);
    expect(find.text('Good'), findsOneWidget);
    expect(find.text('3 · 1 day'), findsOneWidget);

    await t.sendKeyEvent(LogicalKeyboardKey.digit3);
    await t.pumpAndSettle();
    expect(find.text('Who coined it?'), findsOneWidget);
    expect(find.text('1 to review'), findsOneWidget);
    // Saved: no longer due today.
    expect(deck.dueCount(now: now), 1);

    // Again: it comes round once more in the same sitting.
    await t.tap(find.text('Show answer'));
    await t.pump();
    await t.tap(find.text('Again'));
    await t.pumpAndSettle();
    expect(find.text('Who coined it?'), findsOneWidget);

    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.digit4);
    await t.pumpAndSettle();
    expect(find.text('Done for now'), findsOneWidget);
    expect(find.text('3 reviewed'), findsOneWidget);
    expect(find.text('The next card is due tomorrow.'), findsOneWidget);
    expect(deck.dueCount(now: now), 0);
  });

  testWidgets('a book shows only its own cards', (t) async {
    await deck.addAll([
      card('Mine?', 'Yes.'),
      card('Theirs?', 'No.', book: 'b2', seq: 1),
    ]);
    await t.pumpWidget(screen(bookId: 'b2'));
    await t.pump();
    expect(find.text('Theirs?'), findsOneWidget);
    expect(find.text('1 to review'), findsOneWidget);
  });

  testWidgets('a highlight becomes a card from the notes sheet', (t) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsService.load();
    deck = await DeckStore.load();
    final book = Book(
        file: File('/books/a.pdf'), title: 'A Book', ext: 'pdf', sizeBytes: 1);
    await settings.addAnnotation(
      book.id,
      const Annotation(
          id: '1', page: 12, quote: 'Water boils at 100 C.', createdAt: 0),
    );
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NotesSheet(book: book, settings: settings, deck: deck),
      ),
    ));
    await t.pump();

    await t.tap(find.byTooltip('Make a card'));
    await t.pumpAndSettle();
    expect(find.text('Make a card'), findsWidgets);
    // No question yet, so nothing to save.
    final save = find.widgetWithText(FilledButton, 'Save card');
    expect(t.widget<FilledButton>(save).onPressed, isNull);

    await t.enterText(find.widgetWithText(TextField, 'Question'),
        'At what temperature does water boil?');
    await t.pump();
    await t.tap(save);
    await t.pumpAndSettle();

    final saved = deck.cards.single;
    expect(saved.front, 'At what temperature does water boil?');
    expect(saved.back, 'Water boils at 100 C.');
    expect(saved.page, 12);
    expect(saved.source, CardSource.highlight);
    expect(saved.bookTitle, 'A Book');
  });
}
