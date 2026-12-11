import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/provider_registry.dart';
import 'package:audiobook_reader/services/llm/providers/anthropic_provider.dart';
import 'package:audiobook_reader/services/llm/providers/ollama_provider.dart';
import 'package:audiobook_reader/services/llm/summariser.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';
import 'package:audiobook_reader/services/rag/key_passages.dart';
import 'package:audiobook_reader/services/rag/passages.dart';
import 'package:audiobook_reader/services/rag/reading_plan.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records the size of everything sent, and answers with [reply].
class Spy extends OllamaProvider {
  Spy({this.reply = 'A note.'});
  final String reply;
  final sizes = <int>[];
  int running = 0;
  int mostAtOnce = 0;

  @override
  Future<LlmResult> generate(String text,
      {String? model,
      String? apiKey,
      AiMode mode = AiMode.summary,
      SummaryLength length = SummaryLength.standard,
      String? promptOverride,
      TokenSink? onDelta,
      CancellationToken? cancel}) async {
    sizes.add(text.length);
    running++;
    if (running > mostAtOnce) mostAtOnce = running;
    await Future<void>.delayed(Duration.zero);
    running--;
    return LlmResult(text: reply);
  }
}

/// [n] pages of about 2,000 characters, each about its own subject.
List<PageText> textbook(int n) => [
      for (var i = 1; i <= n; i++)
        (
          page: i,
          text: List.generate(
              25,
              (s) => 'Subject$i relates mechanism${s % 7} to outcome${i * s} '
                  'through careful study.').join(' '),
        ),
    ];

Future<Spy> summarise(String text, {Spy? spy}) async {
  final provider = spy ?? Spy();
  await Summariser.run(
      provider: provider,
      text: text,
      mode: AiMode.summary,
      length: SummaryLength.standard,
      useCache: false);
  return provider;
}

void main() {
  final book = textbook(500);

  test('no provider, however large, is ever handed a whole textbook', () async {
    for (final p in kProviders) {
      final plan = ReadingPlan.of(book, p);
      final limit = Summariser.requestBudget(plan.text, p);
      expect(limit, lessThanOrEqualTo(24000), reason: p.id);
      expect(plan.parts, lessThanOrEqualTo(ReadingPlan.maxParts), reason: p.id);
      expect(plan.isPartial, isTrue, reason: p.id);
    }
  });

  test('every request stays within its limit, combining included', () async {
    final spy = await summarise(ReadingPlan.of(book, Spy()).text);
    final limit = Summariser.requestBudget('english', spy);
    expect(spy.sizes.every((s) => s <= limit), isTrue, reason: '${spy.sizes}');
    expect(spy.sizes.length, lessThanOrEqualTo(ReadingPlan.maxParts + 1));
  });

  test('a model that will not be brief still cannot overflow', () async {
    final spy = await summarise(
        ReadingPlan.of(book, Spy()).text, spy: Spy(reply: 'blah ' * 4000));
    final limit = Summariser.requestBudget('english', spy);
    expect(spy.sizes.last, lessThanOrEqualTo(limit));
  });

  test('this computer is asked one thing at a time', () async {
    final spy = await summarise(ReadingPlan.of(book, Spy()).text);
    expect(spy.mostAtOnce, 1);
  });

  test('a few pages are read in full', () {
    final plan = ReadingPlan.of(textbook(3), const AnthropicProvider());
    expect((plan.percent, plan.parts), (100, 1));
  });

  test('every page is read when that is what was asked for', () {
    final plan = ReadingPlan.of(book, Spy(), everything: true);
    expect(plan.isPartial, isFalse);
    expect(plan.parts, plan.partsForAll);
    expect(plan.parts, greaterThan(ReadingPlan.maxParts));
  });

  test('languages with denser text get a smaller limit', () {
    const p = OllamaProvider();
    expect(Summariser.requestBudget('漢字' * 5000, p),
        lessThan(Summariser.requestBudget('word ' * 5000, p) ~/ 3));
  });

  group('key passages', () {
    test('stay within budget, in order, from start to end', () {
      final all = splitPassages(book);
      final kept = keyPassages(all, 30000);
      expect(kept.fold(0, (n, p) => n + p.text.length),
          lessThanOrEqualTo(30000));
      final pages = [for (final p in kept) p.page];
      expect(pages, orderedEquals([...pages]..sort()));
      expect(pages.first, lessThan(50));
      expect(pages.last, greaterThan(450));
    });

    test('an index or contents page loses to real prose', () {
      final all = [
        const Passage(1, 'Osmosis is defined as the movement of water across a '
            'membrane from dilute to concentrated solutions over time.'),
        const Passage(2, 'Osmosis 12, 45, 67. Membrane 88, 91, 102. Water '
            '4.1.2 ..... 15. Solutions 7.3 ..... 201, 230, 250, 261, 270.'),
      ];
      final kept = keyPassages(all, 170, sections: 1);
      expect([for (final p in kept) p.page], [1]);
    });
  });
}
