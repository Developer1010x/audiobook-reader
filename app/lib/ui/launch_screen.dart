import 'package:audiobook_reader/ui/brand.dart';
import 'package:flutter/material.dart';

/// The one animated moment in the app: the book opens and the voice rises out
/// of it, then the library takes its place.
///
/// About a second and a half, shown once per launch, and skipped entirely when
/// the system asks for reduced motion.
class LaunchGate extends StatefulWidget {
  const LaunchGate({super.key, required this.child});

  final Widget child;

  @override
  State<LaunchGate> createState() => _LaunchGateState();
}

class _LaunchGateState extends State<LaunchGate>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1700));
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _clock.forward().whenComplete(() {
      if (mounted) setState(() => _done = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) && !_done) {
      _clock.value = 1;
      _done = true;
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  /// The part of the clock between [from] and [to], as 0..1.
  double _phase(double from, double to) =>
      ((_clock.value - from) / (to - from)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Built underneath from the start, so the library has loaded by the
        // time it is revealed.
        widget.child,
        // Decoration: a screen reader goes straight to the library beneath.
        ExcludeSemantics(
          child: AnimatedBuilder(
          animation: _clock,
          builder: (context, _) {
            final leave = Curves.easeInCubic.transform(_phase(0.78, 1));
            return IgnorePointer(
              ignoring: leave > 0.5,
              child: Opacity(
                opacity: 1 - leave,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Brand.indigo, Brand.night],
                    ),
                  ),
                  // A Material so the wordmark has a text style: without one
                  // Flutter underlines it in yellow.
                  child: Material(
                    type: MaterialType.transparency,
                    child: Center(
                    child: Transform.scale(
                      scale: 1 + 0.08 * leave,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AudierMark(
                            size: 168,
                            open: _phase(0, 0.32),
                            rise: _phase(0.22, 0.72),
                          ),
                          const SizedBox(height: 18),
                          Opacity(
                            opacity: Curves.easeOut.transform(_phase(0.45, 0.7)),
                            child: Text(
                              'Audier',
                              style: Brand.literata(
                                  size: 34, weight: 600, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ),
                ),
              ),
            );
          },
          ),
        ),
      ],
    );
  }
}
