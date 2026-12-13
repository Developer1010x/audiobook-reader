import 'package:audiobook_reader/services/study/deck_store.dart';
import 'package:audiobook_reader/services/study/scheduler.dart';
import 'package:audiobook_reader/services/study/study_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 3, 10, 9);
  late DeckStore deck;

  StudyCard card(String front, {String book = 'b1', int seq = 0}) =>
      StudyCard.create(
        front: front,
        back: 'answer to $front',
        bookId: book,
        bookTitle: 'Book $book',
        source: CardSource.flashcard,
        page: 4,
        now: now,
        seq: seq,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    deck = await DeckStore.load();
  });

  test('starts empty', () {
    expect(deck.cards, isEmpty);
    expect(deck.dueCount(now: now), 0);
    expect(deck.nextDue(now: now), isNull);
  });

  test('cards are saved and read back whole', () async {
    expect(await deck.addAll([card('One?'), card('Two?', seq: 1)]), 2);
    final again = DeckStore(await SharedPreferences.getInstance());
    final cards = again.cards;
    expect(cards.map((c) => c.front), ['One?', 'Two?']);
    expect(cards.first.back, 'answer to One?');
    expect(cards.first.page, 4);
    expect(cards.first.bookTitle, 'Book b1');
    expect(cards.first.source, CardSource.flashcard);
    expect(cards.map((c) => c.id).toSet(), hasLength(2));
  });

  test('saving the same question twice adds it once', () async {
    await deck.addAll([card('What is X?')]);
    expect(await deck.addAll([card('  what is   x? ', seq: 1)]), 0);
    // The same question in another book is a different card.
    expect(await deck.addAll([card('What is X?', book: 'b2')]), 1);
    expect(deck.cards, hasLength(2));
  });

  test('due cards, per book and across the library', () async {
    await deck.addAll([
      card('A', seq: 0),
      card('B', seq: 1),
      card('C', book: 'b2', seq: 2),
    ]);
    expect(deck.dueCount(now: now), 3);
    expect(deck.dueCount(bookId: 'b2', now: now), 1);

    final a = deck.cards.first;
    await deck.update(
        a.withSchedule(Scheduler.review(a.schedule, Grade.good, now)));
    expect(deck.dueCount(now: now), 2);
    expect(deck.due(now: now).map((c) => c.front), isNot(contains('A')));
    expect(deck.nextDue(now: now), DateTime(2026, 3, 11));
    // Tomorrow it is back.
    expect(deck.dueCount(now: DateTime(2026, 3, 11, 8)), 3);
  });

  test('remove, and updating a removed card does not bring it back', () async {
    await deck.addAll([card('A')]);
    final a = deck.cards.single;
    await deck.remove(a.id);
    await deck.update(a);
    expect(deck.cards, isEmpty);
  });

  test('corrupt storage reads as an empty deck rather than crashing', () async {
    SharedPreferences.setMockInitialValues({'study_cards': '{not json'});
    expect(DeckStore(await SharedPreferences.getInstance()).cards, isEmpty);
    SharedPreferences.setMockInitialValues({'study_cards': '{"a": 1}'});
    expect(DeckStore(await SharedPreferences.getInstance()).cards, isEmpty);
  });

  test('one damaged card is skipped, the rest survive', () {
    final cards = DeckStore.decode('['
        '{"front": "Good?", "back": "Yes", "bookId": "b"},'
        '{"front": 7, "back": "x", "bookId": "b"},'
        '{"front": "Typed wrong", "back": "x", "bookId": "b", "page": "two"},'
        '"just a string",'
        '{"front": "", "back": "x", "bookId": "b"}'
        ']');
    expect(cards.map((c) => c.front), ['Good?']);
    // No schedule stored: treated as new and due.
    expect(cards.single.schedule.isNew, isTrue);
  });
}
