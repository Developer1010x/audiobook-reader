/// Where a sleep timer stopped, in the form it is stored: `"page:sentence"`.
///
/// Deliberately not a `Bookmark`: `addBookmark` replaces same-page entries, so
/// recording this as one would silently eat a bookmark the user placed on
/// purpose.
class ReadingAnchor {
  const ReadingAnchor(this.page, this.sentence);

  final int page;
  final int sentence;

  String encode() => '$page:$sentence';

  /// Null on anything malformed. A value written by an older build, or edited
  /// by hand, must not throw on the way into a book.
  static ReadingAnchor? decode(String? value) {
    if (value == null) return null;
    final parts = value.split(':');
    if (parts.length != 2) return null;
    final page = int.tryParse(parts[0]);
    final sentence = int.tryParse(parts[1]);
    if (page == null || sentence == null) return null;
    if (page < 1 || sentence < 0) return null;
    return ReadingAnchor(page, sentence);
  }

  ReadingAnchor rewound(int by) =>
      ReadingAnchor(page, (sentence - by).clamp(0, sentence));
}
