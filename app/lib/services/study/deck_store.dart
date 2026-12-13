import 'dart:convert';

import 'package:audiobook_reader/services/study/scheduler.dart';
import 'package:audiobook_reader/services/study/study_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every study card, across all books, kept on this machine.
///
/// One JSON list in SharedPreferences, as annotations and bookmarks are: a
/// personal deck runs to hundreds of cards, not millions, and one list keeps
/// "what is due across the library" a single read.
class DeckStore {
  static const _kCards = 'study_cards';

  final SharedPreferences _prefs;
  DeckStore(this._prefs);

  static Future<DeckStore> load() async =>
      DeckStore(await SharedPreferences.getInstance());

  /// All cards, oldest first. Damaged entries are skipped, and unreadable
  /// storage reads as an empty deck: a bad write must not stop the app.
  List<StudyCard> get cards => decode(_prefs.getString(_kCards));

  static List<StudyCard> decode(String? raw) {
    if (raw == null || raw.isEmpty) return <StudyCard>[];
    Object? list;
    try {
      list = jsonDecode(raw);
    } on FormatException {
      return <StudyCard>[];
    }
    if (list is! List) return <StudyCard>[];
    final out = <StudyCard>[];
    for (final entry in list) {
      try {
        final card = StudyCard.fromJson(entry);
        if (card != null) out.add(card);
      } on TypeError {
        // One card with a wrong-typed field loses that card, not the deck.
      }
    }
    return out;
  }

  Future<void> _save(List<StudyCard> cards) => _prefs.setString(
      _kCards, jsonEncode([for (final c in cards) c.toJson()]));

  List<StudyCard> forBook(String bookId) =>
      cards.where((c) => c.bookId == bookId).toList();

  /// Cards due today, soonest first; all books unless [bookId] is given.
  List<StudyCard> due({String? bookId, DateTime? now}) {
    final at = now ?? DateTime.now();
    return cards
        .where((c) => bookId == null || c.bookId == bookId)
        .where((c) => Scheduler.isDue(c.schedule, at))
        .toList()
      ..sort((a, b) => a.schedule.due.compareTo(b.schedule.due));
  }

  int dueCount({String? bookId, DateTime? now}) =>
      due(bookId: bookId, now: now).length;

  /// When the next card not yet due comes up, or null if none is waiting.
  DateTime? nextDue({String? bookId, DateTime? now}) {
    final at = now ?? DateTime.now();
    DateTime? soonest;
    for (final c in cards) {
      if (bookId != null && c.bookId != bookId) continue;
      if (Scheduler.isDue(c.schedule, at)) continue;
      if (soonest == null || c.schedule.due.isBefore(soonest)) {
        soonest = c.schedule.due;
      }
    }
    return soonest;
  }

  /// Adds [incoming], skipping any already in the deck (same book, same
  /// question). Returns how many were new.
  Future<int> addAll(List<StudyCard> incoming) async {
    final all = cards;
    final seen = {for (final c in all) c.dedupeKey};
    var added = 0;
    for (final c in incoming) {
      if (c.front.isEmpty || !seen.add(c.dedupeKey)) continue;
      all.add(c);
      added++;
    }
    if (added > 0) await _save(all);
    return added;
  }

  /// Replaces the stored card with the same id; a card no longer stored (it
  /// was removed elsewhere) is not brought back.
  Future<void> update(StudyCard card) async {
    final all = cards;
    final i = all.indexWhere((c) => c.id == card.id);
    if (i < 0) return;
    all[i] = card;
    await _save(all);
  }

  Future<void> remove(String id) async {
    final all = cards;
    final before = all.length;
    all.removeWhere((c) => c.id == id);
    if (all.length != before) await _save(all);
  }
}
