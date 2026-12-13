import 'package:audiobook_reader/models/book_language.dart';

/// Guesses what language a book is written in from a sample of its text.
///
/// Runs on the device with no model and no network: the text of a book is not
/// sent anywhere to learn what it is. Two cheap signals are enough for the few
/// languages the narrators speak — the script for Hindi, Japanese and Chinese,
/// and the commonest short words for the languages written in Latin letters.
///
/// Returns null when unsure, which callers treat as "leave the voice alone":
/// a wrong guess would swap the narrator for one that cannot read the book.
class LanguageDetector {
  const LanguageDetector._();

  /// Below this many letters there is not enough to go on — a title page, or
  /// a scan with no text yet.
  static const _minLetters = 40;

  /// The words that make up a large share of any running text in each
  /// language. Words shared between languages (`de`, `que`, `a`) still count
  /// for each: it is the totals that separate them.
  static const _stopWords = <BookLanguage, Set<String>>{
    BookLanguage.english: {
      'the', 'and', 'of', 'to', 'in', 'is', 'that', 'it', 'was', 'he', 'she',
      'for', 'with', 'as', 'his', 'her', 'on', 'be', 'at', 'by', 'this', 'had',
      'not', 'are', 'but', 'from', 'they', 'you', 'which', 'were', 'have',
      'would', 'there', 'what', 'when', 'their', 'an', 'or', 'been', 'will',
    },
    BookLanguage.spanish: {
      'el', 'la', 'de', 'que', 'y', 'en', 'los', 'del', 'se', 'las', 'por',
      'un', 'una', 'con', 'no', 'es', 'lo', 'como', 'más', 'pero', 'sus', 'le',
      'ya', 'muy', 'sin', 'sobre', 'también', 'hasta', 'donde', 'él', 'ella',
      'cuando', 'porque', 'esta', 'está', 'era', 'yo', 'mi', 'qué', 'fue',
    },
    BookLanguage.french: {
      'le', 'la', 'les', 'de', 'des', 'et', 'en', 'un', 'une', 'du', 'est',
      'que', 'qui', 'dans', 'pour', 'pas', 'au', 'sur', 'ne', 'il', 'elle',
      'avec', 'ce', 'son', 'sa', 'ses', 'je', 'nous', 'vous', 'mais', 'aux',
      'était', 'avait', 'cette', 'comme', 'plus', 'tout', 'été', 'leur', 'où',
    },
    BookLanguage.italian: {
      'il', 'di', 'che', 'e', 'la', 'per', 'un', 'una', 'non', 'del', 'della',
      'in', 'si', 'con', 'gli', 'le', 'lo', 'da', 'ma', 'come', 'anche',
      'sono', 'nel', 'nella', 'alla', 'dei', 'delle', 'era', 'più', 'questo',
      'ha', 'aveva', 'lui', 'lei', 'io', 'perché', 'quando', 'sua', 'suo',
    },
    BookLanguage.portuguese: {
      'o', 'a', 'os', 'as', 'de', 'do', 'da', 'dos', 'das', 'que', 'e', 'em',
      'um', 'uma', 'para', 'com', 'não', 'no', 'na', 'por', 'mais', 'se',
      'como', 'mas', 'foi', 'ao', 'ele', 'ela', 'seu', 'sua', 'são', 'você',
      'também', 'quando', 'muito', 'já', 'eu', 'isso', 'está', 'nos',
    },
  };

  static final _word = RegExp(r"[\p{L}']+", unicode: true);

  static BookLanguage? detect(String sample) {
    var latin = 0, devanagari = 0, kana = 0, han = 0;
    for (final rune in sample.runes) {
      if (rune >= 0x0900 && rune <= 0x097F) {
        devanagari++;
      } else if (rune >= 0x3040 && rune <= 0x30FF) {
        kana++;
      } else if ((rune >= 0x4E00 && rune <= 0x9FFF) ||
          (rune >= 0x3400 && rune <= 0x4DBF)) {
        han++;
      } else if ((rune >= 0x41 && rune <= 0x5A) ||
          (rune >= 0x61 && rune <= 0x7A) ||
          (rune >= 0xC0 && rune <= 0x24F)) {
        latin++;
      }
    }
    // One Han character carries a word where Latin letters need several, so
    // each counts for more when weighing scripts against each other.
    final cjk = (kana + han) * 3;
    final indic = devanagari;
    if (cjk + indic + latin < _minLetters) return null;

    if (cjk > latin && cjk >= indic) {
      // Japanese is written in kanji *and* kana; Chinese has no kana at all.
      // A tenth is far below any Japanese prose and far above a stray quote.
      return kana * 10 >= kana + han ? BookLanguage.japanese : BookLanguage.chinese;
    }
    if (indic > latin) return BookLanguage.hindi;
    return _latin(sample);
  }

  static BookLanguage? _latin(String sample) {
    final words = [
      for (final m in _word.allMatches(sample.toLowerCase())) m.group(0)!,
    ];
    if (words.length < 10) return null;
    BookLanguage? best;
    var bestHits = 0;
    for (final MapEntry(key: language, value: stops) in _stopWords.entries) {
      final hits = words.where(stops.contains).length;
      // Ties go to the earlier language, English first: it is what the app
      // did before it could tell, so a tie changes nothing.
      if (hits > bestHits) {
        best = language;
        bestHits = hits;
      }
    }
    // In ordinary prose a quarter or more of words are stop words. Well under
    // that is a language without narrators (German, Polish…) borrowing a few
    // short words by coincidence.
    return bestHits * 8 >= words.length ? best : null;
  }
}
