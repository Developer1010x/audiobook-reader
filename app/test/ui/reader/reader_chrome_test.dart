import 'package:audiobook_reader/ui/reader/reader_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the PDF viewer: it counts how often it is built from scratch.
class _Probe extends StatefulWidget {
  const _Probe(this.onInit);
  final VoidCallback onInit;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  testWidgets('toggling night mode keeps the viewer alive', (tester) async {
    var created = 0;
    Widget page(bool night) =>
        NightFilter(night: night, child: _Probe(() => created++));

    await tester.pumpWidget(page(false));
    await tester.pumpWidget(page(true));
    expect(find.byType(ColorFiltered), findsOneWidget);
    await tester.pumpWidget(page(false));
    expect(find.byType(ColorFiltered), findsNothing);

    // Recreating the viewer reopens the book at its starting page.
    expect(created, 1);
  });

  testWidgets('Car Mode covers the page and blocks taps to it', (tester) async {
    var taps = 0;
    Widget page(Widget? overlay) => MaterialApp(
          home: ReaderStack(
            carOverlay: overlay,
            child: GestureDetector(
                behavior: HitTestBehavior.opaque, onTap: () => taps++),
          ),
        );

    await tester.pumpWidget(page(null));
    await tester.tapAt(const Offset(50, 50));
    expect(taps, 1);

    await tester.pumpWidget(page(const IgnorePointer()));
    await tester.tapAt(const Offset(50, 50));
    expect(taps, 1);
  });
}
