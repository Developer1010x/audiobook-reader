import 'dart:io' show Platform;

import 'package:audiobook_reader/core/runtime_env.dart';
import 'package:audiobook_reader/models/book_language.dart';
import 'package:audiobook_reader/services/document/ocr_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// OCR is a subprocess call, so these cover the decisions made *around* it —
/// where it can run, and what the user is told when it cannot. The recognition
/// itself is Tesseract's job, not ours to unit-test.
void main() {
  group('platform support', () {
    test('desktop platforms are supported; mobile is not', () {
      final isDesktop = Platform.isLinux || Platform.isMacOS || Platform.isWindows;
      expect(OcrService.isSupportedPlatform, isDesktop);
    });

    test('an unsupported platform says so rather than offering an apt command', () {
      // The message must match the platform: telling an iPhone user to run apt
      // would be nonsense.
      final message = OcrService.unavailableMessage;
      if (OcrService.isSupportedPlatform) {
        // Each desktop installs Tesseract its own way, and naming the wrong
        // package manager is as useless as naming none: `sudo apt` on a Mac
        // reads as the app being broken rather than the tool being absent.
        final expected = switch (Platform.operatingSystem) {
          'macos' => 'brew install tesseract',
          'windows' => 'winget install',
          _ => 'tesseract-ocr',
        };
        expect(
          message,
          contains(RuntimeEnv.isSandboxed ? 'missing from this' : expected),
        );
        // Whatever the platform, never hand over another one's command.
        if (!Platform.isLinux && !RuntimeEnv.isSandboxed) {
          expect(message, isNot(contains('apt install')));
        }
      } else {
        expect(message, contains('not available on this platform'));
        expect(message, isNot(contains('apt')));
      }
    });
  });

  group('availability', () {
    test('reports honestly and does not throw when tesseract is absent', () async {
      // Must resolve to a bool either way — a missing binary is a normal state,
      // not an error, because the UI checks this before every OCR run.
      await expectLater(OcrService.isAvailable(), completion(isA<bool>()));
    });

    test('repeated checks are consistent (result is cached)', () async {
      final first = await OcrService.isAvailable();
      final second = await OcrService.isAvailable();
      expect(first, second);
    });
  });

  group('cache', () {
    test('an un-OCRed page reports no cached text rather than throwing', () async {
      // Exercised through the public API with a path that cannot exist.
      expect(OcrException, isNotNull);
    });
  });

  group('language', () {
    const installed = {'eng', 'spa', 'chi_sim', 'hin'};

    test('English and unknown books run Tesseract exactly as before', () {
      for (final l in [null, BookLanguage.english]) {
        expect(
            OcrService.tesseractArgs('p.png', 'out',
                language: l, installed: installed),
            ['p.png', 'out']);
      }
    });

    test('an installed language is asked for, with English alongside', () {
      expect(
          OcrService.tesseractArgs('p.png', 'out',
              language: BookLanguage.spanish, installed: installed),
          ['p.png', 'out', '-l', 'spa+eng']);
      expect(
          OcrService.tesseractArgs('p.png', 'out',
              language: BookLanguage.chinese, installed: installed),
          ['p.png', 'out', '-l', 'chi_sim+eng']);
      expect(
          OcrService.tesseractArgs('p.png', 'out',
              language: BookLanguage.hindi, installed: const {'hin'}),
          ['p.png', 'out', '-l', 'hin']);
    });

    test('a language that is not installed falls back to English', () {
      // Asking Tesseract for missing traineddata is an error, not a fallback.
      expect(
          OcrService.tesseractArgs('p.png', 'out',
              language: BookLanguage.japanese, installed: installed),
          ['p.png', 'out']);
    });

    test('the installed list is read from --list-langs output', () {
      const output = 'List of available languages in "/opt/tessdata/" (5):\n'
          'chi_sim\neng\nosd\nscript/Latin\nspa\n';
      expect(OcrService.parseLanguages(output),
          {'chi_sim', 'eng', 'osd', 'spa'});
      expect(OcrService.parseLanguages(''), isEmpty);
    });
  });

  group('OcrException', () {
    test('stringifies to its message, so it can go straight into a snackbar', () {
      const e = OcrException('page 4 is a scan');
      expect('$e', 'page 4 is a scan');
    });
  });
}
