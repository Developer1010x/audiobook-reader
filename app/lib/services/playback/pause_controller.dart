import 'dart:async';

import 'package:flutter/foundation.dart';

/// A pause waiting to happen.
enum PauseAt { none, sentence, page }

/// How far back to start again after a pause.
enum PauseRewind {
  auto('Depends how long', 'None after a moment, up to three sentences after a long break'),
  none('Not at all', 'Carry on from the exact word'),
  one('One sentence', 'Always repeat the last sentence'),
  two('Two sentences', 'Always repeat the last two'),
  three('Three sentences', 'Always repeat the last three');

  const PauseRewind(this.label, this.hint);
  final String label;
  final String hint;
}

/// The state of a pause: since when, until when, and what comes next.
///
/// Knows nothing about speech. The reader tells it when the voice pauses and
/// asks it how far back to resume.
class PauseController extends ChangeNotifier {
  PauseController({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  DateTime? _since;
  DateTime? _resumeAt;
  PauseAt _pending = PauseAt.none;
  bool _moved = false;
  Timer? _ticker;

  /// Called when a timed pause runs out.
  VoidCallback? onAutoResume;

  bool get isPaused => _since != null;
  PauseAt get pending => _pending;

  Duration get elapsed =>
      _since == null ? Duration.zero : _now().difference(_since!);

  /// Time until it carries on by itself, or null if it will not.
  Duration? get resumesIn {
    final at = _resumeAt;
    if (at == null) return null;
    final left = at.difference(_now());
    return left.isNegative ? Duration.zero : left;
  }

  /// [moved] when the pause is already at the sentence to start from.
  void begin({bool moved = false}) {
    _since = _now();
    _resumeAt = null;
    _pending = PauseAt.none;
    _moved = moved;
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    notifyListeners();
  }

  void end() {
    if (!isPaused) return;
    _ticker?.cancel();
    _since = null;
    _resumeAt = null;
    _moved = false;
    notifyListeners();
  }

  /// The reader moved while paused, so there is a chosen place to start from
  /// and stepping back from it would be wrong.
  void moved() => _moved = true;

  void pauseAt(PauseAt at) {
    _pending = at;
    notifyListeners();
  }

  void resumeIn(Duration length) {
    if (!isPaused) return;
    _resumeAt = _now().add(length);
    notifyListeners();
  }

  void cancelAutoResume() {
    _resumeAt = null;
    notifyListeners();
  }

  int sentencesToRewind(PauseRewind setting) {
    if (_moved) return 0;
    return switch (setting) {
      PauseRewind.none => 0,
      PauseRewind.one => 1,
      PauseRewind.two => 2,
      PauseRewind.three => 3,
      // Long enough to lose the thread, longer to lose the scene.
      PauseRewind.auto => switch (elapsed) {
          < const Duration(seconds: 15) => 0,
          < const Duration(minutes: 2) => 1,
          < const Duration(minutes: 15) => 2,
          _ => 3,
        },
    };
  }

  @visibleForTesting
  void tick() {
    if (resumesIn == Duration.zero) {
      _resumeAt = null;
      onAutoResume?.call();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}
