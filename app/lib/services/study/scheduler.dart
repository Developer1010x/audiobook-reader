import 'dart:math';

/// How well the reader remembered a card.
enum Grade {
  again('Again'),
  hard('Hard'),
  good('Good'),
  easy('Easy');

  const Grade(this.label);
  final String label;
}

/// Where a card stands in its review cycle. Immutable: the scheduler returns a
/// new one rather than changing it, so a review can be tested as a pure step.
class CardSchedule {
  const CardSchedule({
    required this.due,
    this.intervalDays = 0,
    this.ease = Scheduler.startEase,
    this.reps = 0,
    this.lapses = 0,
  });

  /// A card nobody has studied yet, due straight away.
  CardSchedule.fresh(DateTime now) : this(due: now);

  final DateTime due;

  /// Days until the next review, as last set. Zero while still learning.
  final double intervalDays;

  /// SM-2's ease factor: how fast the interval grows on a good answer.
  final double ease;

  /// Correct answers in a row. Reset by Again.
  final int reps;

  /// Times the card was forgotten after being learnt.
  final int lapses;

  bool get isNew => reps == 0 && lapses == 0;

  Map<String, dynamic> toJson() => {
        'due': due.millisecondsSinceEpoch,
        'interval': intervalDays,
        'ease': ease,
        'reps': reps,
        'lapses': lapses,
      };

  static CardSchedule fromJson(Map<String, dynamic>? json, DateTime fallback) {
    if (json == null) return CardSchedule.fresh(fallback);
    final due = json['due'];
    return CardSchedule(
      due: due is int ? DateTime.fromMillisecondsSinceEpoch(due) : fallback,
      intervalDays: (json['interval'] as num?)?.toDouble() ?? 0,
      ease: ((json['ease'] as num?)?.toDouble() ?? Scheduler.startEase)
          .clamp(Scheduler.minEase, Scheduler.maxEase),
      reps: json['reps'] as int? ?? 0,
      lapses: json['lapses'] as int? ?? 0,
    );
  }
}

/// SM-2, the algorithm behind SuperMemo and early Anki, with four grades.
///
/// Chosen over FSRS because its whole state is three numbers a person can
/// reason about, it needs no fitted parameters, and its behaviour on a small
/// personal deck is well known. Intervals are whole days counted from the
/// start of today, so "due today" means the same thing all day long.
class Scheduler {
  const Scheduler._();

  static const startEase = 2.5;
  static const minEase = 1.3;
  static const maxEase = 3.5;

  /// A forgotten card comes back within the same sitting rather than tomorrow:
  /// seeing the answer once is not the same as having learnt it.
  static const relearn = Duration(minutes: 10);

  /// The schedule after answering [s] with [grade] at [now].
  static CardSchedule review(CardSchedule s, Grade grade, DateTime now) {
    if (grade == Grade.again) {
      return CardSchedule(
        due: now.add(relearn),
        ease: max(minEase, s.ease - 0.2),
        reps: 0,
        lapses: s.reps > 0 ? s.lapses + 1 : s.lapses,
      );
    }

    final ease = switch (grade) {
      Grade.hard => max(minEase, s.ease - 0.15),
      Grade.easy => min(maxEase, s.ease + 0.15),
      _ => s.ease,
    };
    final days = _interval(s, grade, ease);
    return CardSchedule(
      due: startOfDay(now).add(Duration(days: days.round())),
      intervalDays: days,
      ease: ease,
      reps: s.reps + 1,
      lapses: s.lapses,
    );
  }

  static double _interval(CardSchedule s, Grade grade, double ease) {
    final last = s.intervalDays;
    // The first two steps are fixed, as in SM-2: one day, then a few.
    final good = switch (s.reps) {
      0 => 1.0,
      1 => 3.0,
      _ => max(last + 1, last * ease),
    };
    final days = switch (grade) {
      Grade.hard => s.reps == 0 ? 1.0 : max(last + 1, last * 1.2),
      Grade.easy => s.reps == 0 ? 4.0 : max(good + 1, good * 1.3),
      _ => good,
    };
    // Hard never jumps past Good, and nothing waits more than a year.
    return min(365, grade == Grade.hard ? min(days, good) : days).roundToDouble();
  }

  /// Due at any point today counts as due now: a card set for tomorrow's
  /// midnight is not, one forgotten ten minutes ago is.
  static bool isDue(CardSchedule s, DateTime now) =>
      s.due.isBefore(startOfDay(now).add(const Duration(days: 1)));

  static DateTime startOfDay(DateTime t) => DateTime(t.year, t.month, t.day);

  /// When the card would next come up for each grade, in words, so the four
  /// buttons say what they will do.
  static String preview(CardSchedule s, Grade grade, DateTime now) {
    final next = review(s, grade, now);
    if (grade == Grade.again) return '${relearn.inMinutes} min';
    final days = next.intervalDays.round();
    if (days < 30) return days == 1 ? '1 day' : '$days days';
    if (days < 365) return '${(days / 30).round()} mo';
    return '1 yr';
  }
}
