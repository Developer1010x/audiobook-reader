import 'package:audiobook_reader/models/reading_anchor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('round-trips', () {
    final anchor = ReadingAnchor.decode(const ReadingAnchor(12, 4).encode())!;
    expect((anchor.page, anchor.sentence), (12, 4));
  });

  test('malformed values are ignored, not thrown', () {
    for (final bad in [null, '', '3', '1:2:3', 'a:b', '0:1', '1:-1']) {
      expect(ReadingAnchor.decode(bad), isNull, reason: '$bad');
    }
  });

  test('rewinding stops at the start of the page', () {
    expect(const ReadingAnchor(2, 1).rewound(3).sentence, 0);
  });
}
