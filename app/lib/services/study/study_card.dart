import 'package:audiobook_reader/services/study/scheduler.dart';

/// Where a card came from: an AI flashcard answer, or the reader's own
/// highlight.
enum CardSource {
  flashcard,
  highlight;

  static CardSource from(String? name) => CardSource.values
      .firstWhere((s) => s.name == name, orElse: () => CardSource.flashcard);
}

/// One question and its answer, tied to the book (and page) it came from.
class StudyCard {
  const StudyCard({
    required this.id,
    required this.front,
    required this.back,
    required this.bookId,
    required this.bookTitle,
    required this.source,
    required this.createdAt,
    required this.schedule,
    this.page,
  });

  /// A card not yet studied, due straight away.
  factory StudyCard.create({
    required String front,
    required String back,
    required String bookId,
    required String bookTitle,
    required CardSource source,
    int? page,
    DateTime? now,
    int seq = 0,
  }) {
    final at = now ?? DateTime.now();
    return StudyCard(
      // Microseconds plus a sequence number: a batch of flashcards is made in
      // the same microsecond.
      id: '${at.microsecondsSinceEpoch}-$seq',
      front: front.trim(),
      back: back.trim(),
      bookId: bookId,
      // Kept on the card so the study screen can name the book without
      // scanning the library.
      bookTitle: bookTitle,
      page: page,
      source: source,
      createdAt: at.millisecondsSinceEpoch,
      schedule: CardSchedule.fresh(at),
    );
  }

  final String id;
  final String front;
  final String back;
  final String bookId;
  final String bookTitle;
  final int? page;
  final CardSource source;
  final int createdAt;
  final CardSchedule schedule;

  StudyCard withSchedule(CardSchedule s) => StudyCard(
        id: id,
        front: front,
        back: back,
        bookId: bookId,
        bookTitle: bookTitle,
        page: page,
        source: source,
        createdAt: createdAt,
        schedule: s,
      );

  /// Two cards on the same question in the same book are the same card,
  /// whatever the spacing or case: saving one answer twice adds nothing.
  String get dedupeKey =>
      '$bookId\u0000${front.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim()}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'front': front,
        'back': back,
        'bookId': bookId,
        'bookTitle': bookTitle,
        'page': page,
        'source': source.name,
        'createdAt': createdAt,
        'schedule': schedule.toJson(),
      };

  /// Null for an entry too damaged to study (no question, no book).
  static StudyCard? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final front = raw['front'], back = raw['back'], bookId = raw['bookId'];
    if (front is! String || front.trim().isEmpty) return null;
    if (back is! String || bookId is! String) return null;
    final createdAt = raw['createdAt'] as int? ?? 0;
    final schedule = raw['schedule'];
    return StudyCard(
      id: raw['id'] as String? ?? '$createdAt-$front',
      front: front,
      back: back,
      bookId: bookId,
      bookTitle: raw['bookTitle'] as String? ?? '',
      page: raw['page'] as int?,
      source: CardSource.from(raw['source'] as String?),
      createdAt: createdAt,
      schedule: CardSchedule.fromJson(
        schedule is Map<String, dynamic> ? schedule : null,
        DateTime.fromMillisecondsSinceEpoch(createdAt),
      ),
    );
  }
}
