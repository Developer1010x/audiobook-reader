import 'dart:io';

/// What kind of document this is, which decides how the app treats it.
///
/// It shapes what is recommended next. It does not decide whether AI is on
/// offer: that is there for every book, and only ever runs when asked.
enum BookType {
  storybook(
    label: 'Storybook',
    description: 'Fiction and narrative — read start to finish',
  ),

  textbook(
    label: 'Textbook',
    description: 'Study material — explanations, exercises, diagrams',
  ),

  documentation(
    label: 'Documentation',
    description: 'Reference and manuals — looked up, not read through',
  ),

  paper(
    label: 'Paper',
    description: 'Research — abstract, method, results, citations',
  ),

  letter(
    label: 'Letter',
    description: 'Correspondence, memos and short documents',
  ),

  notes(
    label: 'Notes',
    description: 'Your own notes and drafts',
  ),

  magazine(
    label: 'Magazine',
    description: 'Articles and periodicals — browsed by piece',
  );

  const BookType({
    required this.label,
    required this.description,
  });

  final String label;
  final String description;

  /// Written to inform rather than to be enjoyed or to remember by. The
  /// classifier wants clear evidence before calling a book one of these.
  bool get isStudyMaterial => const {
        BookType.textbook, BookType.documentation, BookType.paper,
        BookType.letter,
      }.contains(this);

  /// The AI mode that fits this kind of document, used as the starting point
  /// rather than always defaulting to a plain summary.
  String get defaultAiMode => switch (this) {
        BookType.textbook => 'learning',
        BookType.paper => 'keyTerms',
        BookType.documentation => 'keyTerms',
        BookType.letter => 'summary',
        _ => 'summary',
      };

  /// Types worth offering when the user overrides the automatic choice.
  static List<BookType> get selectable => BookType.values;

  static BookType from(String? name) => BookType.values
      .firstWhere((t) => t.name == name, orElse: () => BookType.storybook);
}

/// A book in the library. Metadata only — the file is read in place, never copied.
class Book {
  final File file;
  final String title;
  final String ext;
  final int sizeBytes;

  /// Null until the book has been classified (which needs its text).
  final BookType? type;

  /// True when [type] came from the user overriding the auto-detection.
  final bool typeIsManual;

  const Book({
    required this.file,
    required this.title,
    required this.ext,
    required this.sizeBytes,
    this.type,
    this.typeIsManual = false,
  });

  String get path => file.path;

  /// Slides rather than prose: read a slide at a time, and explained rather
  /// than summarised by default.
  bool get isPresentation => const {'pptx', 'odp'}.contains(ext);

  /// Stable identity across runs. The path is the natural key — two files with
  /// the same title are genuinely different books.
  String get id => file.path;

  Book copyWith({BookType? type, bool? typeIsManual}) => Book(
    file: file,
    title: title,
    ext: ext,
    sizeBytes: sizeBytes,
    type: type ?? this.type,
    typeIsManual: typeIsManual ?? this.typeIsManual,
  );

  String get sizeLabel {
    final mb = sizeBytes / (1024 * 1024);
    return mb >= 1
        ? '${mb.toStringAsFixed(1)} MB'
        : '${(sizeBytes / 1024).round()} KB';
  }
}
