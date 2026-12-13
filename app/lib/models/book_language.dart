/// A language a book can be read aloud in.
///
/// Exactly the languages the Kokoro model has narrators for: detecting a
/// language nothing can speak would only switch the voice to nothing.
enum BookLanguage {
  english('en', 'English', 'eng'),
  spanish('es', 'Spanish', 'spa'),
  french('fr', 'French', 'fra'),
  italian('it', 'Italian', 'ita'),
  portuguese('pt', 'Portuguese', 'por'),
  hindi('hi', 'Hindi', 'hin'),
  japanese('ja', 'Japanese', 'jpn'),
  chinese('zh', 'Chinese', 'chi_sim');

  const BookLanguage(this.code, this.label, this.tesseract);

  /// ISO 639-1, which is also how Piper voice names begin (`es_ES-…`).
  final String code;
  final String label;

  /// Tesseract's name for the language's traineddata.
  final String tesseract;

  /// [code] may carry a region (`pt-BR`, `en_GB`); only the language counts.
  static BookLanguage? fromCode(String? code) {
    if (code == null) return null;
    final language = code.split(RegExp('[-_]')).first.toLowerCase();
    for (final l in values) {
      if (l.code == language) return l;
    }
    return null;
  }
}
