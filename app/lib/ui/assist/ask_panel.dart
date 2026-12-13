import 'dart:async';

import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/rag/ask_book.dart';
import 'package:audiobook_reader/services/rag/passages.dart';
import 'package:audiobook_reader/services/rag/suggested_questions.dart';
import 'package:audiobook_reader/ui/assist/ai_setup.dart';
import 'package:audiobook_reader/ui/assist/markdown_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

/// Ask a question about the whole book, and see how the answer was found.
class AskPanel extends StatefulWidget {
  const AskPanel({
    super.key,
    required this.book,
    required this.settings,
    required this.page,
    required this.pageCount,
    required this.textOfPage,
    this.onGoToPage,
  });

  final Book book;
  final SettingsService settings;
  final int page;
  final int pageCount;
  final Future<String> Function(int page) textOfPage;
  final ValueChanged<int>? onGoToPage;

  @override
  State<AskPanel> createState() => _AskPanelState();
}

class _AskPanelState extends State<AskPanel> {
  /// The last book asked about, kept so closing the panel does not throw away
  /// its index. One only: an index holds a whole book's text.
  static String? _preparedId;
  static AskBook? _prepared;

  final _question = TextEditingController();
  CancellationToken? _cancel;
  String? _stage;
  String? _error;
  String? _partial;
  AskAnswer? _answer;
  String? _aiWhy;

  bool get _running => _cancel != null;

  List<String> _ideas = suggestedQuestions('');

  /// The question the answer on screen is to.
  String _asked = '';

  @override
  void initState() {
    super.initState();
    _findIdeas();
  }

  @override
  void didUpdateWidget(AskPanel old) {
    super.didUpdateWidget(old);
    if (old.page != widget.page) _findIdeas();
  }

  Future<void> _findIdeas() async {
    final page = widget.page;
    try {
      final text = await widget.textOfPage(page);
      // Turned again while that page was being read.
      if (!mounted || page != widget.page) return;
      setState(() => _ideas = suggestedQuestions(text));
    } catch (_) {
      // The general ones are still there.
    }
  }

  void _askThis(String question) {
    _question.text = question;
    _ask();
  }

  Widget _chips(List<String> questions) => Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final q in questions)
            ActionChip(
              visualDensity: VisualDensity.compact,
              label: Text(q),
              onPressed: _running ? null : () => _askThis(q),
            ),
        ],
      );

  @override
  void dispose() {
    _cancel?.cancel();
    _question.dispose();
    super.dispose();
  }

  Future<AskBook> _prepare(CancellationToken token) async {
    final ready = _prepared;
    if (ready != null && _preparedId == widget.book.id) return ready;
    final pages = <PageText>[];
    for (var n = 1; n <= widget.pageCount; n++) {
      token.throwIfCancelled();
      if (n % 10 == 1) _say('Reading the book… page $n of ${widget.pageCount}');
      var text = '';
      try {
        text = await widget.textOfPage(n);
      } catch (_) {
        // One unreadable page should not lose the other three hundred.
      }
      pages.add((page: n, text: text));
    }
    // Assigned together, after the await, so a failed preparation never
    // leaves an older book's index filed under this one.
    final prepared = await AskBook.prepare(pages);
    _preparedId = widget.book.id;
    return _prepared = prepared;
  }

  void _say(String stage) {
    if (mounted) setState(() => _stage = stage);
  }

  Future<void> _ask() async {
    final question = _question.text.trim();
    if (question.isEmpty || _running) return;
    final token = CancellationToken();
    setState(() {
      _cancel = token;
      _asked = question;
      _error = null;
      _answer = null;
      _partial = null;
      _aiWhy = null;
      _stage = 'Choosing an AI…';
    });
    try {
      final setup = await AiSetup.find(widget.settings);
      final provider = setup.choice.provider;
      if (!mounted) return;
      if (!await confirmCloud(context, widget.settings, provider)) {
        throw const Cancelled();
      }
      final key = await keyFor(widget.settings, provider);
      final book = await _prepare(token);
      final heard = StringBuffer();
      final answer = await book.ask(
        question,
        provider: provider,
        model: setup.choice.model,
        apiKey: key,
        currentPage: widget.page,
        embedder: setup.embedder,
        reranker: setup.reranker,
        cancel: token,
        onStage: _say,
        onDelta: (delta) {
          heard.write(delta);
          if (mounted) setState(() => _partial = heard.toString());
        },
      );
      if (!mounted) return;
      setState(() {
        _answer = answer;
        _aiWhy = setup.choice.why;
      });
      // Once, when it is done: the answer streams in word by word, and a live
      // region on it would read every fragment.
      if (MediaQuery.supportsAnnounceOf(context)) {
        unawaited(SemanticsService.sendAnnouncement(
            View.of(context), 'Answer ready', Directionality.of(context)));
      }
    } on Cancelled {
      // Asked for; nothing to explain.
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) {
        setState(() {
          _cancel = null;
          _stage = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final answer = _answer;
    final text = answer?.text ?? _partial;
    final quiet = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text('Ask this book', style: theme.textTheme.labelLarge),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _question,
          minLines: 1,
          maxLines: 3,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _ask(),
          decoration: InputDecoration(
            hintText: 'What does it say about…?',
            border: const OutlineInputBorder(),
            suffixIcon: _running
                ? IconButton(
                    icon: const Icon(Icons.stop),
                    tooltip: 'Stop',
                    onPressed: () => _cancel?.cancel(),
                  )
                : IconButton(
                    icon: const Icon(Icons.send),
                    tooltip: 'Ask',
                    onPressed: _ask,
                  ),
          ),
        ),
        if (text == null && !_running) ...[
          const SizedBox(height: 10),
          _chips(_ideas),
        ],
        if (_stage != null) ...[
          const SizedBox(height: 8),
          Text(_stage!, style: quiet),
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ),
        ],
        if (text != null) ...[
          const SizedBox(height: 14),
          MarkdownText(text),
        ],
        if (answer != null) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final page in citedPages(answer))
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  label: Text('p. $page'),
                  onPressed: widget.onGoToPage == null
                      ? null
                      : () => widget.onGoToPage!(page),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _chips([...followUps(_asked), ..._ideas.take(2)]),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: Text('How this was answered',
                style: theme.textTheme.bodyMedium),
            subtitle: Text(answer.method.label, style: quiet),
            children: [
              for (final line in [answer.why, ...answer.steps, ?_aiWhy])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(line, style: theme.textTheme.bodySmall),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Pages the answer cites, limited to pages the model was really given: a
/// citation it made up must not become a button that looks like evidence.
List<int> citedPages(AskAnswer answer) {
  final cited = <int>{
    for (final m in RegExp(r'\bpp?\.\s*(\d+)').allMatches(answer.text))
      int.parse(m[1]!),
  };
  return answer.pages.where(cited.contains).toList();
}
