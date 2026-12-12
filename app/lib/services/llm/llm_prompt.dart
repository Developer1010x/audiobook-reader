import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';

/// Framing applied to every request.
///
/// Small local models drift towards generic commentary about the *subject*
/// rather than the *passage* — "AI models are becoming more powerful" is true
/// of everything and tells the reader nothing. Naming the failure explicitly is
/// what stops it.
const _systemFraming = '''
You are summarising a specific passage of a book for someone who will rely on
your summary instead of rereading the page.

Absolute rules:
- Use ONLY what is in the passage below. Never add outside knowledge, context or
  opinion, however relevant it seems.
- Never write a sentence that would be true of any text on this subject. If a
  point survives deleting the passage, it is worthless — cut it.
- Keep the author's own terms, names, figures and examples. Specifics are the
  whole value.
- Do not open with "This passage discusses..." or close with a summary of your
  summary. Start with the substance.
- If the passage is fragmentary or mostly front matter, say so plainly in one
  line rather than manufacturing structure.''';

/// The prompt actually sent: instruction + length constraint + text.
///
/// A one-line answer overrides the mode's shape entirely — "one-line flashcards"
/// is incoherent, so the mode prompt is dropped rather than fought with.
String buildPrompt(
  String text, {
  AiMode mode = AiMode.summary,
  SummaryLength length = SummaryLength.standard,
  String? promptOverride,
}) {
  // A complete prompt of its own, rather than an instruction to wrap.
  if (promptOverride != null && promptOverride.contains(passagesSlot)) {
    return promptOverride.replaceFirst(passagesSlot, text);
  }
  final instruction = promptOverride ??
      (length.overridesShape
          ? 'Summarise the passage below.'
          : mode.prompt.replaceAll('{n}', '${length.count}'));
  return '$_systemFraming\n\n$instruction\n\n${length.instruction}\n\n'
      '--- PASSAGE ---\n$text\n--- END PASSAGE ---';
}

/// Rough token estimate for accounting when a provider does not report usage.
int estimateTokens(String text) => (text.length / 3.6).ceil();

/// Where the text goes in a prompt override that supplies its own framing. Not
/// something a question or a book could plausibly contain.
const passagesSlot = '\u0000passages\u0000';
