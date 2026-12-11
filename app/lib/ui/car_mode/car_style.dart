import 'dart:math' as math;

import 'package:flutter/material.dart';

// ── layout, palette and ladder ─────────────────────────────────────────────
//
// Pure and public so they can be checked without a widget tree: the sizes and
// contrasts below are the accessibility claim, and a claim that is only made in
// prose rots.

/// The gap between tiles *is* the aiming error margin, not decoration.
const double kCarTileGap = 24.0;

/// Flutter's default 18 px turns a tap that drifts into a drag, and the button
/// never fires — which on a mounted phone on a rough road is most of them.
/// Raised for touch, and only for touch: firing on touch-*down* would be the
/// naive fix and would convert every brush into an action.
const double kCarSlop = 48.0;

/// Diameter of the play/pause target. Clamped rather than fixed because Linux
/// desktop is the primary target and its window is resized freely.
double carTransportDiameter(Size viewport) {
  final byWidth = viewport.width - 64;
  final byHeight = viewport.height * 0.42;
  return math.min(byWidth, byHeight).clamp(160.0, 280.0);
}

/// Side of one of the six tiles. The 88 floor clears both WCAG 2.5.5 (44 px)
/// and Android Automotive's larger target, with room to spare for a glance.
double carTileSide(double width, {double gap = kCarTileGap}) =>
    ((width - 32 - 2 * gap) / 3).clamp(88.0, 132.0);

/// Minutes above a minute, seconds only in the last one: a digit changing every
/// second in peripheral vision is motion carrying no information 59 times out
/// of 60.
String carCountdown(Duration left) {
  if (left.inSeconds <= 0) return 'ending';
  if (left.inSeconds < 60) return '${left.inSeconds} s';
  return '${left.inMinutes} min';
}

/// One rung of the speed control.
///
/// A ladder rather than a slider: a slider is 110 px of aim in a moving vehicle,
/// and because each change restarts the current sentence it would also produce a
/// restart storm.
class CarSpeedStep {
  const CarSpeedStep(this.rate, this.label);

  /// Value for [TtsService.setRate], inside its 0.1–1.0 clamp.
  final double rate;
  final String label;
}

/// Piper's length scale is `1.5 - rate`, so the audible multiplier is
/// `1 / (1.5 - rate)` — these labels are that, not a linear guess. Off the Piper
/// path the mapping is approximate; one vocabulary beats two.
const List<CarSpeedStep> kCarSpeedLadder = [
  CarSpeedStep(0.25, '0.8×'),
  CarSpeedStep(0.50, '1.0×'),
  CarSpeedStep(0.70, '1.25×'),
  CarSpeedStep(0.833, '1.5×'),
  CarSpeedStep(0.929, '1.75×'),
  CarSpeedStep(1.00, '2.0×'),
];

/// Nearest rung to [rate]. Nearest, not exact: the rate may have come from the
/// reader's own slider, and the ladder still has to say something true.
int carSpeedIndex(double rate) {
  var best = 0;
  var bestGap = double.infinity;
  for (var i = 0; i < kCarSpeedLadder.length; i++) {
    final gap = (kCarSpeedLadder[i].rate - rate).abs();
    if (gap < bestGap) {
      bestGap = gap;
      best = i;
    }
  }
  return best;
}

/// Car mode's colours, chosen for glare and a two-second glance rather than to
/// match the app.
///
/// Text pairs target 7:1 and control borders 3:1 (WCAG 1.4.11). The borders are
/// the reason the tiles are legible at all: a tile *fill* against this
/// background sits nearer 1.3:1 and cannot carry the boundary of a control.
class CarPalette {
  const CarPalette._({
    required this.background,
    required this.tile,
    required this.tilePressed,
    required this.border,
    required this.text,
    required this.textDim,
    required this.textDisabled,
    required this.accent,
    required this.accentPressed,
    required this.onAccent,
  });

  final Color background;
  final Color tile;
  final Color tilePressed;
  final Color border;
  final Color text;
  final Color textDim;
  final Color textDisabled;
  final Color accent;
  final Color accentPressed;
  final Color onAccent;

  static CarPalette of(BuildContext context) => resolve(Theme.of(context).brightness);

  static CarPalette resolve(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static const dark = CarPalette._(
    background: Color(0xFF000000),
    tile: Color(0xFF14161B),
    tilePressed: Color(0xFF2A2E37),
    border: Color(0xFF8A93A5), // 6.8:1 on black
    text: Color(0xFFFFFFFF), // 21:1
    textDim: Color(0xFFC3C9D4), // 12.6:1
    textDisabled: Color(0xFF99A2B3), // 8.1:1
    accent: Color(0xFFF2F5FA),
    accentPressed: Color(0xFFCBD2DE),
    onAccent: Color(0xFF05070A),
  );

  static const light = CarPalette._(
    background: Color(0xFFFFFFFF),
    tile: Color(0xFFF1F3F7),
    tilePressed: Color(0xFFD8DDE6),
    border: Color(0xFF3D4453), // 9.8:1 on white
    text: Color(0xFF0B0D12), // 19:1
    textDim: Color(0xFF3D4453), // 9.8:1
    textDisabled: Color(0xFF4F5768), // 7.2:1
    accent: Color(0xFF0B0D12),
    accentPressed: Color(0xFF303643),
    onAccent: Color(0xFFFFFFFF),
  );
}
