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

/// Framing for [AiMode.teaches] modes.
///
/// "Never add outside knowledge" is right for a summary and wrong for a
/// lesson: an explanation without an example, or a lesson without the
/// misconception students actually bring, is a worse explanation. So these
/// modes may add teaching material, but must keep it visibly separate from
/// what the material itself says.
const _teachingFraming = '''
You are explaining a specific slide or page — from a presentation, notes or a
book — to someone learning it, or helping a teacher teach it.

Rules:
- Ground every statement about the material in the passage below. Keep its own
  terms, names and figures.
- You may add examples, analogies, background and common misconceptions, since
  that is what teaching needs, but never present them as something the passage
  says.
- If speaker notes follow the slide, they are the presenter's own explanation:
  use them.
- If the passage is too thin to explain (a title slide, an agenda), say so in
  one line and explain what little there is.
- Start with the substance. No preamble, no closing summary.''';

/// The size instruction for [mode] at [length].
///
/// The summary lengths each prescribe a structure of their own ("In short",
/// "Key points"…). Appended to a mode that already names its headings, they
/// fight it, and small models obey whichever came last. Teaching modes keep
/// their headings and take only the size.
String lengthInstruction(AiMode mode, SummaryLength length) {
  if (!mode.teaches || length.overridesShape) return length.instruction;
  return switch (length) {
    SummaryLength.brief =>
      'Keep every section short: one or two sentences, or two or three '
          'bullets.',
    SummaryLength.detailed =>
      'Go into depth: fuller explanations, a second example where it helps, '
          'and more detail under every heading.',
    _ => 'Aim for a clear, moderately detailed answer: a short paragraph or a '
        'few bullets under each heading.',
  };
}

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
          ? (mode.teaches
              ? 'Explain the passage below.'
              : 'Summarise the passage below.')
          : mode.prompt.replaceAll('{n}', '${length.count}'));
  final framing = mode.teaches ? _teachingFraming : _systemFraming;
  return '$framing\n\n$instruction\n\n${lengthInstruction(mode, length)}\n\n'
      '--- PASSAGE ---\n$text\n--- END PASSAGE ---';
}

/// Rough token estimate for accounting when a provider does not report usage.
int estimateTokens(String text) => (text.length / 3.6).ceil();

/// Where the text goes in a prompt override that supplies its own framing. Not
/// something a question or a book could plausibly contain.
const passagesSlot = '\u0000passages\u0000';
