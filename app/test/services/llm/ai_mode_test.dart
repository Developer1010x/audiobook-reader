import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/llm_prompt.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';
import 'package:flutter_test/flutter_test.dart';

/// The in-app renderer draws only this Mermaid subset. These tests pin the
/// contract from the prompt side: if a prompt stops teaching the syntax, or
/// starts teaching more of it, diagrams silently stop rendering.
void main() {
  group('Mermaid subset in the prompts', () {
    for (final mode in [AiMode.explain, AiMode.teach]) {
      test('${mode.name} asks for a fenced mermaid block in the subset', () {
        final prompt = buildPrompt('Photosynthesis.', mode: mode);
        expect(prompt, contains('```mermaid'));
        expect(prompt, contains('flowchart TD'));
        expect(prompt, contains('flowchart LR'));
        expect(prompt, contains('A[text]'));
        expect(prompt, contains('B(text)'));
        expect(prompt, contains('C{text}'));
        expect(prompt, contains('A --> B'));
        expect(prompt, contains('A -->|label| B'));
        expect(prompt, contains('no subgraph, style, classDef'));
      });
    }

    test('the example diagram uses only the subset', () {
      final block = RegExp(r'```mermaid\n([\s\S]*?)```')
          .firstMatch(mermaidRules)!
          .group(1)!
          .trim()
          .split('\n');
      expect(block.first, anyOf('flowchart TD', 'flowchart LR'));
      final node = r'[A-Za-z0-9]+(?:\[[^\[\]{}()|"]+\]|\([^\[\]{}()|"]+\)|\{[^\[\]{}()|"]+\})?';
      final line = RegExp('^$node(?: -->(?:\\|[^|]+\\|)? $node)?\$');
      for (final l in block.skip(1)) {
        expect(line.hasMatch(l.trim()), isTrue, reason: l);
      }
    });

    test('summary modes do not ask for diagrams', () {
      for (final mode in AiMode.values.where((m) => !m.teaches)) {
        expect(buildPrompt('x', mode: mode), isNot(contains('mermaid')),
            reason: mode.name);
      }
    });
  });

  group('explain and teach', () {
    test('explain covers meaning, why, example and a conditional diagram', () {
      final prompt = AiMode.explain.prompt;
      expect(prompt, contains('What it says'));
      expect(prompt, contains('Why it matters'));
      expect(prompt, contains('Example'));
      expect(prompt, contains('never force a diagram'));
    });

    test('teach covers outline, key points, a question and misconceptions', () {
      final prompt = AiMode.teach.prompt;
      for (final part in [
        'Lesson outline',
        'Key points to stress',
        'Ask the class',
        'Common misconceptions',
        'Diagram',
      ]) {
        expect(prompt, contains(part));
      }
    });

    test('may add examples, unlike the summary framing', () {
      final teaching = buildPrompt('x', mode: AiMode.explain);
      expect(teaching, contains('You may add examples'));
      expect(teaching, isNot(contains('Never add outside knowledge')));
      expect(buildPrompt('x'), contains('Never add outside knowledge'));
    });

    test('keeps its own headings instead of the summary structure', () {
      final prompt = buildPrompt('x',
          mode: AiMode.teach, length: SummaryLength.standard);
      expect(prompt, isNot(contains('**In short**')));
      expect(prompt, contains('5 steps at most'));
      // A summary still gets the full shape.
      expect(buildPrompt('x', length: SummaryLength.standard),
          contains('**In short**'));
    });

    test('one line still wins over the mode', () {
      final prompt = buildPrompt('x',
          mode: AiMode.explain, length: SummaryLength.oneLine);
      expect(prompt, contains('EXACTLY ONE sentence'));
      expect(prompt, isNot(contains('```mermaid')));
    });
  });
}
