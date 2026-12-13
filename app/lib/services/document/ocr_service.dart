import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:audiobook_reader/core/runtime_env.dart';
import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/models/book_language.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

/// Optical character recognition for scanned pages.
///
/// A large share of the library is scanned — the page is an image, so PDF text
/// extraction returns nothing and both read-aloud and summarising have nothing
/// to work with. OCR fills that gap by rasterising the page and running
/// Tesseract over it.
///
/// **Desktop only for now.** Tesseract is invoked as a subprocess, which works
/// on Linux, macOS and Windows but not on iOS or Android — those need an
/// in-process engine (ML Kit) that is not wired up yet. [isAvailable] reports
/// this honestly rather than failing at the point of use.
///
/// Results are cached to disk: OCR of a single page takes seconds, and a reader
/// revisits pages constantly.
class OcrService {
  /// Rendering width in pixels. Tesseract wants roughly 300 DPI to be accurate;
  /// at typical page proportions this lands in that range. Lower is much faster
  /// but noticeably worse on small print.
  static const _renderWidth = 2000;

  static Directory? _cacheDir;
  static bool? _available;

  static Future<Directory> _dir() async {
    if (_cacheDir != null) return _cacheDir!;
    final base = await getApplicationCacheDirectory();
    final dir = Directory(p.join(base.path, 'ocr'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return _cacheDir = dir;
  }

  static bool get isSupportedPlatform =>
      Platform.isLinux || Platform.isMacOS || Platform.isWindows;

  /// Whether OCR can actually run here — the platform supports it *and* the
  /// tesseract binary exists.
  static Future<bool> isAvailable() async {
    if (!isSupportedPlatform) return false;
    if (_available != null) return _available!;
    final binary = RuntimeEnv.findBinary('tesseract');
    if (binary == null) return _available = false;
    try {
      final result = await Process.run(binary, ['--version']);
      return _available = result.exitCode == 0;
    } catch (_) {
      return _available = false;
    }
  }

  static String get unavailableMessage {
    if (!isSupportedPlatform) {
      return 'This page is a scan. OCR is not available on this platform yet.';
    }
    final packaged = RuntimeEnv.installHint('Tesseract OCR');
    if (packaged.isNotEmpty) return packaged;
    // The command has to match the platform: `sudo apt` on a Mac is not just
    // unhelpful, it reads as the app being broken rather than a tool missing.
    final install = switch (Platform.operatingSystem) {
      'macos' => '    brew install tesseract',
      'windows' => '    winget install UB-Mannheim.TesseractOCR',
      _ => '    sudo apt install tesseract-ocr',
    };
    return 'This page is a scan and needs OCR. Install it with:\n$install';
  }

  /// The cache name for a page. English keeps the name it always had, so pages
  /// recognised before languages existed are still found; any other language
  /// gets its own, since the same page read as English is different text.
  static String _key(Book book, int page, [BookLanguage? language]) {
    final base =
        '${sha256.convert(book.path.codeUnits).toString().substring(0, 16)}_p$page';
    return language == null || language == BookLanguage.english
        ? base
        : '${base}_${language.code}';
  }

  static Set<String>? _installedLanguages;

  /// Which traineddata Tesseract has, asked once. Empty when it cannot say,
  /// which simply means English.
  static Future<Set<String>> _languages(String tesseract) async {
    if (_installedLanguages != null) return _installedLanguages!;
    try {
      final result = await Process.run(tesseract, ['--list-langs']);
      // Older versions print the list on stderr.
      return _installedLanguages =
          parseLanguages('${result.stdout}\n${result.stderr}');
    } catch (_) {
      return _installedLanguages = const {};
    }
  }

  /// The language names in `tesseract --list-langs` output. The header line
  /// and script models (`script/Latin`) are not languages a book is in.
  static Set<String> parseLanguages(String output) => {
        for (final line in output.split('\n'))
          if (RegExp(r'^[a-z][a-z_]*$').hasMatch(line.trim())) line.trim(),
      };

  /// Tesseract's arguments for one page.
  ///
  /// `-l` only when [language] is not English and its traineddata is
  /// [installed]: without it Tesseract reads English, exactly as before, and
  /// asking for a missing language is an error rather than a fallback. English
  /// is added alongside when present — most books quote some.
  static List<String> tesseractArgs(
    String image,
    String outBase, {
    BookLanguage? language,
    Set<String> installed = const {},
  }) {
    final code = language?.tesseract;
    if (code == null ||
        language == BookLanguage.english ||
        !installed.contains(code)) {
      return [image, outBase];
    }
    final langs = installed.contains('eng') ? '$code+eng' : code;
    return [image, outBase, '-l', langs];
  }

  /// Cached OCR text for this page, or null if it has not been run.
  static Future<String?> cached(Book book, int page,
      {BookLanguage? language}) async {
    final file = File(
        p.join((await _dir()).path, '${_key(book, page, language)}.txt'));
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  /// OCR a single page, returning the recognised text.
  ///
  /// [onProgress] reports a human-readable stage, since this is slow enough
  /// that the UI must say what is happening. [language] is the book's, when
  /// known; Tesseract reads English otherwise.
  static Future<String> recognisePage(
    Book book,
    int page, {
    BookLanguage? language,
    void Function(String stage)? onProgress,
  }) async {
    final hit = await cached(book, page, language: language);
    if (hit != null) return hit;

    if (!await isAvailable()) throw OcrException(unavailableMessage);

    onProgress?.call('Rendering page $page…');
    final dir = await _dir();
    final imageFile = File(p.join(dir.path, '${_key(book, page)}.png'));

    final doc = await PdfDocument.openFile(book.path);
    try {
      if (page < 1 || page > doc.pages.length) {
        throw OcrException('Page $page is out of range.');
      }
      final pdfPage = doc.pages[page - 1];
      final height = (_renderWidth * pdfPage.height / pdfPage.width).round();
      final rendered = await pdfPage.render(
        fullWidth: _renderWidth.toDouble(),
        fullHeight: height.toDouble(),
      );
      if (rendered == null) throw OcrException('Could not render page $page.');
      try {
        final image = await rendered.createImage();
        // dispose() must be in a finally: a throw from toByteData would
        // otherwise strand a full-page bitmap, and pages now render several at
        // a time so one leak becomes cpuPool leaks.
        try {
          final png = await image.toByteData(format: ImageByteFormat.png);
          if (png == null) throw OcrException('Could not encode page $page.');
          await imageFile.writeAsBytes(png.buffer.asUint8List(), flush: true);
        } finally {
          image.dispose();
        }
      } finally {
        rendered.dispose();
      }
    } finally {
      await doc.dispose();
    }

    onProgress?.call('Reading text from page $page…');
    // Tesseract appends .txt to the output base itself.
    final outBase = p.join(dir.path, _key(book, page, language));
    final tesseract = RuntimeEnv.findBinary('tesseract')!;

    final ProcessResult result;
    try {
      result = await Process.run(
          tesseract,
          tesseractArgs(imageFile.path, outBase,
              language: language,
              installed: language == null || language == BookLanguage.english
                  ? const {}
                  : await _languages(tesseract)));
    } finally {
      // The rendered PNG is several megabytes and is only OCR input. Deleting
      // it in a finally means a crashed or missing Tesseract does not leave the
      // cache filling with page images.
      try {
        await imageFile.delete();
      } catch (_) {}
    }

    if (result.exitCode != 0) {
      throw OcrException('Tesseract failed: ${result.stderr}');
    }

    final textFile = File('$outBase.txt');
    if (!await textFile.exists()) {
      throw OcrException('Tesseract produced no output for page $page.');
    }
    return textFile.readAsString();
  }

  /// Drop every cached OCR result.
  static Future<void> clear() async {
    final dir = await _dir();
    if (await dir.exists()) await dir.delete(recursive: true);
    _cacheDir = null;
  }
}

class OcrException implements Exception {
  final String message;
  const OcrException(this.message);
  @override
  String toString() => message;
}
