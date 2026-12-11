import 'package:audiobook_reader/services/playback/pause_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;
  late PauseController pause;

  setUp(() {
    now = DateTime(2026);
    pause = PauseController(now: () => now);
  });
  tearDown(() => pause.dispose());

  void wait(Duration d) => now = now.add(d);

  test('the longer the pause, the further back it resumes', () {
    pause.begin();
    expect(pause.sentencesToRewind(PauseRewind.auto), 0);
    wait(const Duration(seconds: 30));
    expect(pause.sentencesToRewind(PauseRewind.auto), 1);
    wait(const Duration(minutes: 5));
    expect(pause.sentencesToRewind(PauseRewind.auto), 2);
    wait(const Duration(hours: 1));
    expect(pause.sentencesToRewind(PauseRewind.auto), 3);
  });

  test('a fixed choice ignores how long it was', () {
    pause.begin();
    wait(const Duration(hours: 1));
    expect(pause.sentencesToRewind(PauseRewind.none), 0);
    expect(pause.sentencesToRewind(PauseRewind.two), 2);
  });

  test('a place the user skipped to is never stepped back from', () {
    pause.begin();
    wait(const Duration(hours: 1));
    pause.moved();
    expect(pause.sentencesToRewind(PauseRewind.three), 0);
  });

  test('a timed pause resumes once, when it runs out', () {
    var resumed = 0;
    pause
      ..onAutoResume = (() => resumed++)
      ..begin()
      ..resumeIn(const Duration(minutes: 1));
    wait(const Duration(seconds: 59));
    pause.tick();
    expect(resumed, 0);
    expect(pause.resumesIn, const Duration(seconds: 1));
    wait(const Duration(seconds: 2));
    pause
      ..tick()
      ..tick();
    expect(resumed, 1);
  });

  test('resuming by hand calls off the timer', () {
    var resumed = 0;
    pause
      ..onAutoResume = (() => resumed++)
      ..begin()
      ..resumeIn(const Duration(minutes: 1))
      ..end();
    wait(const Duration(minutes: 5));
    pause.tick();
    expect(resumed, 0);
    expect(pause.isPaused, isFalse);
  });

  test('pausing uses up a pause that was still to come', () {
    pause
      ..pauseAt(PauseAt.page)
      ..begin();
    expect(pause.pending, PauseAt.none);
  });
}
