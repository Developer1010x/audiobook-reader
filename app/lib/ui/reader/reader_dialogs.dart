import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/models/book_language.dart';
import 'package:audiobook_reader/services/speech/kokoro_tts.dart';
import 'package:audiobook_reader/services/speech/neural_speech.dart';
import 'package:audiobook_reader/services/speech/piper_tts.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Ask for a page number. Null when cancelled or out of range.
Future<int?> showGoToPageDialog(BuildContext context,
    {required int page, required int pageCount}) async {
  final field = TextEditingController(text: '$page');
  final target = await showDialog<int>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Go to page'),
      content: TextField(
        controller: field,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          border: const OutlineInputBorder(),
          helperText: '1 – $pageCount',
        ),
        onSubmitted: (v) => Navigator.pop(context, int.tryParse(v)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, int.tryParse(field.text)),
          child: const Text('Go'),
        ),
      ],
    ),
  );
  return target != null && target >= 1 && target <= pageCount ? target : null;
}

/// What the voice dialog was closed with.
sealed class VoiceChoice {
  const VoiceChoice();
}

/// A narrator was chosen.
class VoicePicked extends VoiceChoice {
  const VoicePicked(this.voice);
  final String voice;
}

/// The book's language was corrected; choosing its narrator is the caller's.
class LanguagePicked extends VoiceChoice {
  const LanguagePicked(this.language);
  final BookLanguage language;
}

/// [voices] under a heading per language, languages in the order their first
/// voice appears — so the default narrator's language leads. A voice whose
/// language is unknown goes under "Other voices", last.
List<(String, List<String>)> groupVoices(List<String> voices) {
  final groups = <BookLanguage?, List<String>>{};
  for (final v in voices) {
    (groups[NeuralSpeech.languageOf(v)] ??= []).add(v);
  }
  final other = groups.remove(null);
  return [
    for (final MapEntry(:key, :value) in groups.entries) (key!.label, value),
    if (other != null) ('Other voices', other),
  ];
}

/// Choose a narrator. With [askLanguage], the book's language can be
/// corrected too: [bookLanguage] is what it was detected as, if anything.
Future<VoiceChoice?> showVoiceDialog(
  BuildContext context, {
  required List<String> voices,
  required String current,
  BookLanguage? bookLanguage,
  bool askLanguage = false,
}) {
  final groups = groupVoices(voices);
  return showDialog<VoiceChoice>(
    context: context,
    builder: (context) {
      final small = Theme.of(context).textTheme.bodySmall;
      return SimpleDialog(
        title: const Text('Voice'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
            child: Text('Engine: ${TtsService.engineName}', style: small),
          ),
          if (askLanguage)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
              child: Row(
                children: [
                  const Expanded(child: Text('This book is in')),
                  DropdownButton<BookLanguage>(
                    value: bookLanguage,
                    hint: const Text('Not detected'),
                    items: [
                      for (final l in BookLanguage.values)
                        DropdownMenuItem(value: l, child: Text(l.label)),
                    ],
                    onChanged: (l) {
                      if (l != null && l != bookLanguage) {
                        Navigator.pop(context, LanguagePicked(l));
                      }
                    },
                  ),
                ],
              ),
            ),
          RadioGroup<String>(
            groupValue: current,
            onChanged: (value) => Navigator.pop(
                context, value == null ? null : VoicePicked(value)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (heading, members) in groups) ...[
                  // One language needs no heading: an English-only list
                  // looks as it always did.
                  if (groups.length > 1)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 2),
                      child: Text(heading,
                          style: Theme.of(context).textTheme.labelLarge),
                    ),
                  for (final v in members)
                    RadioListTile<String>(
                      value: v,
                      title: Text(describeVoice(v),
                          style: const TextStyle(fontSize: 13)),
                    ),
                ],
              ],
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
            child: Text(
              // The folder, not a Linux-only command: voices are just .onnx +
              // .onnx.json pairs, so this holds on every platform.
              'More Piper voices: add .onnx voice files to\n'
              '${PiperTts.voiceDir ?? 'the piper-voices folder'}',
              style: small,
            ),
          ),
        ],
      );
    },
  );
}

/// Turn `en_GB-alba-medium` into something readable.
String describeVoice(String name) {
  final kokoro = KokoroTts.voiceById(name);
  if (kokoro != null) return kokoro.label;
  final parts = name.split('-');
  if (parts.length < 2) return name;
  final locale = parts.first.replaceAll('_', '-');
  final quality = parts.length > 2 ? parts.last : '';
  return quality.isEmpty ? locale : '$locale · $quality quality';
}

Future<BookType?> showBookTypeDialog(BuildContext context, BookType? current) =>
    showDialog<BookType>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Book type'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              'Audier guesses this from the text. It shapes what is suggested '
              'to you next.',
              style: TextStyle(fontSize: 13),
            ),
          ),
          RadioGroup<BookType>(
            groupValue: current,
            onChanged: (value) => Navigator.pop(context, value),
            child: Column(
              children: [
                for (final t in BookType.values)
                  RadioListTile<BookType>(
                    value: t,
                    title: Text(t.label),
                    subtitle: Text(t.description),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

/// What OCR found on [page], for checking before trusting speech built on it.
Future<void> showOcrResult(BuildContext context,
        {required int page, required String text}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (context, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
          children: [
            Text('OCR — page $page',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('${text.trim().length} characters recognised',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 16),
            SelectableText(
              text.trim().isEmpty ? '(nothing recognised)' : text.trim(),
            ),
          ],
        ),
      ),
    );
