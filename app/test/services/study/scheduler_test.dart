import 'package:audiobook_reader/services/study/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 3, 10, 14, 30);
  final fresh = CardSchedule.fresh(now);

  test('a new card is due at once', () {
    expect(Scheduler.isDue(fresh, now), isTrue);
    expect(fresh.isNew, isTrue);
  });

  test('first answers set the first steps', () {
    expect(Scheduler.review(fresh, Grade.hard, now).intervalDays, 1);
    expect(Scheduler.review(fresh, Grade.good, now).intervalDays, 1);
    expect(Scheduler.review(fresh, Grade.easy, now).intervalDays, 4);
  });

  test('due dates fall at the start of a day, counted from today', () {
    final next = Scheduler.review(fresh, Grade.good, now);
    expect(next.due, DateTime(2026, 3, 11));
    expect(Scheduler.isDue(next, now), isFalse);
    expect(Scheduler.isDue(next, DateTime(2026, 3, 11, 0, 1)), isTrue);
  });

  test('good answers make the interval grow', () {
    var s = fresh;
    var at = now;
    final gaps = <double>[];
    for (var i = 0; i < 6; i++) {
      s = Scheduler.review(s, Grade.good, at);
      gaps.add(s.intervalDays);
      at = s.due;
    }
    for (var i = 1; i < gaps.length; i++) {
      expect(gaps[i], greaterThan(gaps[i - 1]), reason: '$gaps');
    }
    expect(gaps.take(3), [1, 3, 8]);
  });

  test('the four grades are ordered once a card is learnt', () {
    var s = fresh;
    for (var i = 0; i < 3; i++) {
      s = Scheduler.review(s, Grade.good, now);
    }
    double gap(Grade g) => Scheduler.review(s, g, now).intervalDays;
    expect(gap(Grade.hard), lessThanOrEqualTo(gap(Grade.good)));
    expect(gap(Grade.good), lessThan(gap(Grade.easy)));
    expect(gap(Grade.hard), greaterThan(s.intervalDays));
  });

  test('again brings the card back the same day and counts a lapse', () {
    final learnt = Scheduler.review(
        Scheduler.review(fresh, Grade.good, now), Grade.good, now);
    final forgot = Scheduler.review(learnt, Grade.again, now);
    expect(forgot.due, now.add(Scheduler.relearn));
    expect(Scheduler.isDue(forgot, now), isTrue);
    expect(forgot.reps, 0);
    expect(forgot.lapses, 1);
    expect(forgot.ease, closeTo(learnt.ease - 0.2, 1e-9));
    // And starts again from the first step.
    expect(Scheduler.review(forgot, Grade.good, now).intervalDays, 1);
  });

  test('ease stays within bounds', () {
    var s = fresh;
    for (var i = 0; i < 20; i++) {
      s = Scheduler.review(s, Grade.again, now);
    }
    expect(s.ease, Scheduler.minEase);
    for (var i = 0; i < 20; i++) {
      s = Scheduler.review(s, Grade.easy, now);
    }
    expect(s.ease, Scheduler.maxEase);
    expect(s.intervalDays, lessThanOrEqualTo(365));
  });

  test('preview names what each button will do', () {
    expect(Scheduler.preview(fresh, Grade.again, now), '10 min');
    expect(Scheduler.preview(fresh, Grade.good, now), '1 day');
    expect(Scheduler.preview(fresh, Grade.easy, now), '4 days');
  });

  test('a schedule survives JSON, and bad values fall back', () {
    final s = Scheduler.review(fresh, Grade.easy, now);
    final back = CardSchedule.fromJson(s.toJson(), now);
    expect(back.due, s.due);
    expect(back.intervalDays, s.intervalDays);
    expect(back.ease, s.ease);
    expect(back.reps, s.reps);

    final odd = CardSchedule.fromJson({'due': 'soon', 'ease': 99}, now);
    expect(odd.due, now);
    expect(odd.ease, Scheduler.maxEase);
  });
}
