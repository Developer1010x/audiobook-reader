import 'dart:async';

import 'package:audiobook_reader/ui/car_mode/car_style.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// One of the six. Fixed size, fixed place, and present even when it refuses.
class CarTile extends StatelessWidget {
  const CarTile({
    super.key,
    required this.side,
    required this.palette,
    required this.slop,
    required this.calm,
    required this.haptics,
    required this.icon,
    required this.label,
    required this.hint,
    required this.onTap,
    this.onHold,
    this.enabled = true,
  });

  final double side;
  final CarPalette palette;
  final double slop;
  final bool calm;
  final bool haptics;
  final IconData icon;
  final String label;
  final String hint;
  final VoidCallback onTap;
  final VoidCallback? onHold;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final foreground = enabled ? palette.text : palette.textDisabled;
    final iconSize = (side * 0.4).clamp(30.0, 54.0);

    return CarPressable(
      slop: slop,
      calm: calm,
      haptics: haptics,
      enabled: enabled,
      semanticLabel: label,
      semanticHint: hint,
      onTap: onTap,
      onHold: onHold,
      builder: (pressed, focused) => Container(
        width: side,
        height: side,
        decoration: BoxDecoration(
          color: pressed ? palette.tilePressed : palette.tile,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: focused
                ? palette.text
                : (enabled ? palette.border : palette.textDisabled),
            width: focused ? 5 : 2,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // At its limit the icon is struck through as well as dimmed: colour
            // alone would leave the state invisible in glare, in monochrome and
            // to a colour-blind driver.
            Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, size: iconSize, color: foreground),
                if (!enabled)
                  SizedBox(
                    width: iconSize,
                    height: iconSize,
                    child: CustomPaint(
                      painter: _SlashPainter(colour: foreground),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            // The icon carries the meaning, so the grid keeps its shape rather
            // than the label its size: a wrapped label would break the row.
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SlashPainter extends CustomPainter {
  const _SlashPainter({required this.colour});

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(size.width * 0.12, size.height * 0.88),
      Offset(size.width * 0.88, size.height * 0.12),
      paint,
    );
  }

  @override
  bool shouldRepaint(_SlashPainter old) => old.colour != colour;
}

/// The press behaviour every car control shares.
///
/// Taps fire on release, with a raised slop tolerance so a thumb that drifts on
/// a bump still counts. The optional hold is driven off the same recogniser, so
/// it inherits that tolerance too — [LongPressGestureRecognizer] does not let
/// its pre-accept tolerance be set, and 18 px of travel is nothing in a car.
class CarPressable extends StatefulWidget {
  const CarPressable({
    super.key,
    required this.slop,
    required this.calm,
    required this.haptics,
    required this.semanticLabel,
    required this.semanticHint,
    required this.builder,
    this.onTap,
    this.onHold,
    this.enabled = true,
    this.holdDuration = const Duration(milliseconds: 600),
    this.holdTicks = false,
  });

  final double slop;

  /// Reduced motion: the press feedback becomes an instant change of colour
  /// rather than a scale, and spinners are replaced by a static icon.
  final bool calm;
  final bool haptics;
  final String semanticLabel;
  final String semanticHint;

  /// Called with the press and keyboard-focus states, so each control draws
  /// them in its own shape — a rectangular focus ring around a circle reads as
  /// a rendering bug.
  final Widget Function(bool pressed, bool focused) builder;
  final VoidCallback? onTap;
  final VoidCallback? onHold;

  /// Appearance and semantics only. A control at its limit still fires its
  /// handler — that is what produces the "refused" haptic, and a control that
  /// swallowed the press silently would send the driver looking at the screen.
  final bool enabled;

  final Duration holdDuration;

  /// Haptic ticks on the way to a hold, so its progress is felt rather than
  /// watched. Used by the exit control, where the wait is longest.
  final bool holdTicks;

  @override
  State<CarPressable> createState() => _CarPressableState();
}

class _CarPressableState extends State<CarPressable> {
  bool _pressed = false;

  /// Whether to *draw* the focus ring. Follows the focus highlight mode, so a
  /// thumb does not leave rings behind it.
  bool _focused = false;

  /// Whether this control actually holds focus. Tracked separately from
  /// [_focused] because the semantics tree needs the fact, not the highlight
  /// policy: with a screen reader driving, the highlight can be off while focus
  /// is very much here.
  bool _hasFocus = false;

  bool _holdFired = false;
  Timer? _hold;
  final _ticks = <Timer>[];

  @override
  void dispose() {
    _cancelHold();
    super.dispose();
  }

  void _cancelHold() {
    _hold?.cancel();
    _hold = null;
    for (final tick in _ticks) {
      tick.cancel();
    }
    _ticks.clear();
  }

  void _down(TapDownDetails _) {
    setState(() => _pressed = true);
    _holdFired = false;
    if (widget.onHold == null) return;
    if (widget.holdTicks) {
      for (final ms in const [250, 500, 750]) {
        _ticks.add(Timer(Duration(milliseconds: ms), () {
          if (widget.haptics) HapticFeedback.selectionClick();
        }));
      }
    }
    _hold = Timer(widget.holdDuration, () {
      if (!mounted) return;
      _holdFired = true;
      setState(() => _pressed = false);
      widget.onHold!.call();
    });
  }

  void _up(TapUpDetails _) {
    _cancelHold();
    if (mounted) setState(() => _pressed = false);
    // A hold that already fired must not also fire the tap: releasing after
    // "previous page" should not additionally step a sentence.
    if (_holdFired) return;
    widget.onTap?.call();
  }

  void _cancel() {
    _cancelHold();
    if (mounted) setState(() => _pressed = false);
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(_pressed, _focused);

    return Semantics(
      container: true,
      button: true,
      enabled: widget.enabled,
      // The Focus that knows about focus is inside the ExcludeSemantics below,
      // so without these two the semantics tree never learns that Tab moved —
      // and a screen-reader user tabbing the six hears nothing at all.
      focusable: true,
      focused: _hasFocus,
      label: widget.semanticLabel,
      hint: widget.semanticHint,
      // The semantic tap bypasses the recogniser entirely, which is why the
      // raised slop can be a touch-only concern.
      onTap: widget.onTap,
      onLongPress: widget.onHold,
      child: ExcludeSemantics(
        child: RawGestureDetector(
          // Slop is fixed when the recogniser is built, so a change of input
          // mode has to rebuild it rather than mutate it.
          key: ValueKey(widget.slop),
          behavior: HitTestBehavior.opaque,
          gestures: {
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              () => TapGestureRecognizer(
                debugOwner: this,
                preAcceptSlopTolerance: widget.slop,
                postAcceptSlopTolerance: widget.slop,
              ),
              (recogniser) => recogniser
                ..onTapDown = _down
                ..onTapUp = _up
                ..onTapCancel = _cancel,
            ),
          },
          // Tab reaches every control and Enter fires it — Space is left alone
          // because it means play/pause everywhere in this mode, focus or no
          // focus.
          child: FocusableActionDetector(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
            },
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  widget.onTap?.call();
                  return null;
                },
              ),
            },
            onShowFocusHighlight: (shown) {
              if (mounted && shown != _focused) setState(() => _focused = shown);
            },
            onFocusChange: (has) {
              if (mounted && has != _hasFocus) setState(() => _hasFocus = has);
            },
            child: widget.calm
                ? child
                : AnimatedScale(
                    scale: _pressed ? 0.97 : 1.0,
                    duration: const Duration(milliseconds: 90),
                    child: child,
                  ),
          ),
        ),
      ),
    );
  }
}
