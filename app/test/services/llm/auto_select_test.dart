import 'package:audiobook_reader/services/llm/auto_select.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/llm/providers/anthropic_provider.dart';
import 'package:audiobook_reader/services/llm/providers/openai_compatible_provider.dart';
import 'package:flutter_test/flutter_test.dart';

AiOptions has({
  Map<String, int> ollama = const {},
  List<String> server = const [],
  Set<String> keyed = const {},
  Map<String, String> picked = const {},
}) =>
    AiOptions(
      ollamaModels: ollama,
      serverModels: server,
      keyed: keyed,
      modelFor: (id) => picked[id],
      ramMb: 16 * 1024,
    );

const gb = 1 << 30;

void main() {
  group('auto', () {
    test('stays on this computer even when cloud keys are saved', () {
      final c = chooseAi(
          'auto', has(ollama: {'llama3.2:3b': 2 * gb}, keyed: {'anthropic'}));
      expect((c.provider.id, c.model), ('ollama', 'llama3.2:3b'));
      expect(c.why, contains('on this computer'));
    });

    test('uses a running local server before any cloud', () {
      final c = chooseAi('auto', has(server: ['m'], keyed: {'openai'}));
      expect(c.provider.id, 'local');
    });

    test('only ever goes to a cloud provider with a key', () {
      expect(chooseAi('auto', has(keyed: {'gemini'})).provider.id, 'gemini');
      expect(chooseAi('auto', has(keyed: {'groq', 'anthropic'})).provider.id,
          'anthropic');
      expect(chooseAi('auto', has()).provider.isCloud, isFalse);
    });
  });

  test('a named provider is never second-guessed', () {
    final c = chooseAi('openai', has(ollama: {'m': gb}, keyed: {'anthropic'}));
    expect(c.provider.id, 'openai');
  });

  test('an Ollama default that is not installed gives way to one that is', () {
    expect(chooseAi('ollama', has(ollama: {'llama3.2:3b': 2 * gb})).model,
        'llama3.2:3b');
  });

  test('the local model picked by hand wins while it is installed', () {
    final c = chooseAi('auto',
        has(ollama: {'a': gb, 'b': 4 * gb}, picked: {'ollama': 'a'}));
    expect(c.model, 'a');
  });

  test('takes the biggest local model that fits in memory', () {
    final m = {'small': gb, 'good': 5 * gb, 'huge': 40 * gb};
    expect(bestLocalModel(m, ramMb: 16 * 1024), 'good');
    expect(bestLocalModel({'huge': 40 * gb}, ramMb: 8 * 1024), 'huge');
  });

  test('a model too small to trust comes with a warning', () {
    expect(chooseAi('auto', has(ollama: {'m': gb})).why, contains('check'));
    expect(chooseAi('auto', has(ollama: {'m': 5 * gb})).why,
        isNot(contains('check')));
  });

  test('a server on another machine counts as leaving this one', () {
    addTearDown(() =>
        LocalServerProvider.address = LocalServerProvider.defaultAddress);
    const p = LocalServerProvider();
    expect(p.isCloud, isFalse);
    for (final url in [
      'http://192.168.1.9:1234/v1',
      'https://localhost.evil.com/v1',
      'nonsense',
    ]) {
      LocalServerProvider.address = url;
      expect(p.isCloud, isTrue, reason: url);
    }
  });

  group('Claude stream', () {
    test('collects the answer and usage, and leaves thinking out', () {
      final s = ClaudeStream();
      for (final line in [
        'event: message_start',
        'data: {"type":"message_start","message":{"usage":{"input_tokens":25}}}',
        'data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hmm"}}',
        'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hel"}}',
        'data: {broken',
        'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"lo"}}',
        'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":12}}',
      ]) {
        s.read(line);
      }
      expect(s.finish(), 'Hello');
      expect((s.inputTokens, s.outputTokens), (25, 12));
    });

    test('a refusal is reported, not shown as an empty answer', () {
      final s = ClaudeStream()
        ..read('data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}');
      expect(s.finish, throwsA(isA<InvalidRequest>()));
    });

    test('an error after the stream has started can be retried', () {
      expect(
          () => ClaudeStream().read(
              'data: {"type":"error","error":{"message":"Overloaded"}}'),
          throwsA(isA<ProviderUnavailable>()));
    });
  });
}
