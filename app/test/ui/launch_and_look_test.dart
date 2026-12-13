import 'package:audiobook_reader/ui/brand.dart';
import 'package:audiobook_reader/ui/launch_screen.dart';
import 'package:audiobook_reader/ui/library/book_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('generated covers', () {
    test('a long word gets a smaller size rather than being broken', () {
      const width = 98.0;
      final short = coverTitleSize('Emma', width);
      final long = coverTitleSize('Frankenstein', width);
      expect(long, lessThan(short));
      // Its longest word fits the line, at about 0.7 em a letter.
      expect('Frankenstein'.length * 0.7 * long, lessThanOrEqualTo(width * 0.8 + 0.01));
      expect(short, closeTo(width * 0.14, 0.01));
    });
  });

  group('launch', () {
    testWidgets('plays once, then leaves only the app', (tester) async {
      await tester.pumpWidget(const MaterialApp(
          home: LaunchGate(child: Text('library'))));
      expect(find.byType(AudierMark), findsOneWidget);
      expect(find.text('library'), findsOneWidget, reason: 'loads underneath');
      await tester.pump(const Duration(milliseconds: 1800));
      await tester.pump();
      expect(find.byType(AudierMark), findsNothing);
      expect(find.text('library'), findsOneWidget);
    });

    testWidgets('is skipped when the system asks for less motion',
        (tester) async {
      await tester.pumpWidget(const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: MaterialApp(home: LaunchGate(child: Text('library'))),
      ));
      await tester.pump();
      expect(find.byType(AudierMark), findsNothing);
    });

    testWidgets('the mark draws at every stage of its animation',
        (tester) async {
      for (final t in [0.0, 0.3, 0.7, 1.0]) {
        await tester.pumpWidget(Center(child: AudierMark(open: t, rise: t)));
        expect(tester.takeException(), isNull);
      }
    });
  });
}
