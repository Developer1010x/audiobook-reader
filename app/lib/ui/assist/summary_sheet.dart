import 'dart:math';

import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/document/ocr_service.dart';
import 'package:audiobook_reader/services/document/reader_service.dart';
import 'package:audiobook_reader/services/llm/ai_mode.dart';
import 'package:audiobook_reader/services/llm/auto_select.dart';
import 'package:audiobook_reader/services/llm/llm_error.dart';
import 'package:audiobook_reader/services/llm/llm_provider.dart';
import 'package:audiobook_reader/services/llm/provider_registry.dart';
import 'package:audiobook_reader/services/llm/summariser.dart';
import 'package:audiobook_reader/services/llm/summary_length.dart';
import 'package:audiobook_reader/services/llm/usage_ledger.dart';
import 'package:audiobook_reader/services/preferences/settings_service.dart';
import 'package:audiobook_reader/services/rag/passages.dart';
import 'package:audiobook_reader/services/rag/reading_plan.dart';
import 'package:audiobook_reader/services/speech/tts_service.dart';
import 'package:audiobook_reader/services/study/deck_store.dart';
import 'package:audiobook_reader/services/study/flashcard_parser.dart';
import 'package:audiobook_reader/services/study/study_card.dart';
import 'package:audiobook_reader/ui/assist/ai_setup.dart';
import 'package:audiobook_reader/ui/assist/ai_tips.dart';
import 'package:audiobook_reader/ui/assist/ask_panel.dart';
import 'package:audiobook_reader/ui/assist/markdown_text.dart';
import 'package:audiobook_reader/ui/assist/read_next.dart';
import 'package:flutter/material.dart';

/// AiMode stores a raw Material codepoint so the service layer never has to
/// import Flutter. Building an IconData from a variable at the use site defeats
/// icon tree-shaking — the analyser flags it as non-const — so the mapping back
/// to the real constants lives here, in the layer that already depends on
/// Material.
const _modeIcons = <AiMode, IconData>{
  AiMode.summary: Icons.notes,
  AiMode.learning: Icons.school,
  AiMode.interview: Icons.person,
  AiMode.flashcards: Icons.style,
  AiMode.keyTerms: Icons.list_alt,
  AiMode.explain: Icons.lightbulb_outline,
  AiMode.teach: Icons.co_present,
};

/// The only place in the app that contacts an LLM, and only when the user asks
/// for it.
class SummarySheet extends StatefulWidget {
  final Book book;
  final SettingsService settings;
  final int initialPage;
  final int pageCount;

  /// Supplies the text for a page range. PDFs use the PDF pipeline (with OCR);
  /// txt/md/epub pass their already-loaded pages in here.
  final Future<String> Function(int start, int end)? textProvider;

  /// True when docked beside the page rather than presented as a sheet.
  ///
  /// A docked panel owns no scroll sheet of its own and needs no title — its
  /// host supplies both — so the layout differs enough to be worth a flag
  /// rather than a second widget that would drift out of sync.
  final bool embedded;

  /// Jump to a page an answer cites.
  final ValueChanged<int>? onGoToPage;
  final ReadNext? readNext;

  const SummarySheet({
    super.key,
    required this.book,
    required this.settings,
    required this.initialPage,
    required this.pageCount,
    this.textProvider,
    this.embedded = false,
    this.onGoToPage,
    this.readNext,
  });

  @override
  State<SummarySheet> createState() => _SummarySheetState();
}

class _SummarySheetState extends State<SummarySheet> {
  late int _start = widget.initialPage;
  late int _end = widget.initialPage;
  late AiMode _mode = widget.book.isPresentation
      ? widget.settings.slidesAiMode
      : widget.settings.aiMode;
  late SummaryLength _length = widget.settings.summaryLength;

  /// Bumped when the page range is set from code, so the From/To fields —
  /// which only read their value when built — show it.
  int _rangeEpoch = 0;

  bool _running = false;
  String? _result;
  String? _error;
  String? _stage;
  int? _charCount;

  final _tts = TtsService();
  CancellationToken? _cancel;
  UsageLedger? _ledger;

  @override
  void initState() {
    super.initState();
    _findAi();
    UsageLedger.load().then((l) {
      if (mounted) setState(() => _ledger = l);
    });
  }

  /// Who will answer and why, once known.
  AiSetup? _setup;
  AiChoice? get _choice => _setup?.choice;

  LlmProvider get _provider =>
      _choice?.provider ?? providerById(widget.settings.providerId);

  Future<AiChoice> _findAi() async {
    final setup = await AiSetup.find(widget.settings);
    if (mounted) setState(() => _setup = setup);
    return setup.choice;
  }

  /// What was sent for the answer on screen.
  ReadingPlan? _plan;

  /// The mode and first page of the answer on screen: the chips can change
  /// after it arrives, and the answer must still be read as what it is.
  AiMode? _resultMode;
  int _resultPage = 1;

  /// The chosen pages' text. Stops between pages when cancelled.
  Future<List<PageText>> _readPages(CancellationToken token) async {
    final first = min(_start, _end), last = max(_start, _end);
    // OCR runs automatically here: a scanned chapter should still be usable,
    // and the user has already opted into waiting by pressing the button.
    final ocr = widget.textProvider == null && await OcrService.isAvailable();
    final pages = <PageText>[];
    for (var n = first; n <= last; n++) {
      token.throwIfCancelled();
      if ((n - first) % 10 == 0 && mounted) {
        setState(() => _stage = 'Reading page $n of $last…');
      }
      final text = widget.textProvider != null
          ? await widget.textProvider!(n, n)
          : await ReaderService.rangeText(
              widget.book,
              n,
              n,
              ocrFallback: ocr,
              language: widget.settings.bookLanguage(widget.book.id),
              onProgress: (stage) {
                if (mounted) setState(() => _stage = stage);
              },
            );
      pages.add((page: n, text: text));
    }
    return pages;
  }

  Future<void> _run({bool everything = false}) async {
    final token = CancellationToken();
    _cancel = token;
    setState(() {
      _plan = null;
      _resultMode = _mode;
      _resultPage = min(_start, _end);
      _running = true;
      _error = null;
      _result = null;
      _stage = 'Reading pages $_start–$_end…';
    });
    try {
      final pages = await _readPages(token);
      if (pages.every((p) => p.text.trim().isEmpty)) {
        throw const InvalidRequest(
          'No text on those pages, and OCR could not read them either.',
        );
      }
      // Looked up again: Ollama may have been started since the panel opened.
      final choice = await _findAi();
      final provider = choice.provider;
      final model = choice.model;
      if (!mounted) return;
      if (!await confirmCloud(context, widget.settings, provider)) {
        if (mounted) {
          setState(() {
            _running = false;
            _stage = null;
          });
        }
        return;
      }
      final key = await keyFor(widget.settings, provider);

      final plan = ReadingPlan.of(pages, provider, everything: everything);
      token.throwIfCancelled();

      if (!mounted) return;
      setState(() {
        _plan = plan;
        _charCount = plan.text.length;
        _stage = '${_mode.label} via ${provider.name}…';
      });

      // Streamed output: the answer appears as it is generated rather than
      // after it completes.
      final buffer = StringBuffer();
      final out = await Summariser.run(
        provider: provider,
        text: plan.text,
        mode: _mode,
        length: _length,
        model: model,
        apiKey: key,
        cancel: token,
        ledger: _ledger,
        onProgress: (stage) {
          if (mounted) setState(() => _stage = stage);
        },
        onDelta: (delta) {
          buffer.write(delta);
          if (mounted && !token.isCancelled) {
            setState(() => _result = buffer.toString());
          }
        },
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _result = out;
        _running = false;
        _stage = null;
      });
    } on Cancelled {
      // Stopped on purpose; the button that did it already said so.
    } catch (e) {
      // A stopped run must not write over the one started after it.
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '$e';
        _running = false;
        _stage = null;
      });
    }
  }

  /// Turns a flashcards answer into study cards, kept on this machine.
  Future<void> _saveCards() async {
    final pairs = FlashcardParser.parse(_result ?? '');
    final messenger = ScaffoldMessenger.of(context);
    if (pairs.isEmpty) {
      messenger.showSnackBar(const SnackBar(
          content: Text('No question and answer pairs found in this answer.')));
      return;
    }
    final now = DateTime.now();
    final deck = await DeckStore.load();
    final added = await deck.addAll([
      for (final (i, p) in pairs.indexed)
        StudyCard.create(
          front: p.front,
          back: p.back,
          bookId: widget.book.id,
          bookTitle: widget.book.title,
          page: _resultPage,
          source: CardSource.flashcard,
          now: now,
          seq: i,
        ),
    ]);
    final skipped = pairs.length - added;
    messenger.showSnackBar(SnackBar(
      content: Text(added == 0
          ? 'These cards are already in your study cards.'
          : 'Saved $added study card${added == 1 ? '' : 's'}'
              '${skipped > 0 ? ', $skipped already saved' : ''}. '
              'Study them from the library or the book menu.'),
    ));
  }

  /// Explain mode, on just the slide the panel was opened from.
  Future<void> _explainThisSlide() {
    setState(() {
      _mode = AiMode.explain;
      _start = _end = widget.initialPage;
      _rangeEpoch++;
    });
    return _run();
  }

  @override
  void dispose() {
    // Closing the sheet must stop work nobody will see — on a cloud provider
    // that is money still being spent.
    _cancel?.cancel();
    _tts.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final provider = _provider;

    if (widget.embedded) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: _body(theme, provider),
      );
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      builder: (context, scrollController) => ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          Text('AI assist', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(widget.book.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.outline)),
          const SizedBox(height: 18),
          ..._body(theme, provider),
        ],
      ),
    );
  }

  /// The controls and output, shared by the docked panel and the sheet so the
  /// two presentations cannot drift apart.
  List<Widget> _body(ThemeData theme, LlmProvider provider) {
    return [
          if (_setup case final setup?)
            AiTips(
              setup: setup,
              settings: widget.settings,
              onChanged: _findAi,
            ),
          AskPanel(
            book: widget.book,
            settings: widget.settings,
            page: widget.initialPage,
            pageCount: widget.pageCount,
            textOfPage: (n) => widget.textProvider != null
                ? widget.textProvider!(n, n)
                : ReaderService.pageText(widget.book, n,
                    language: widget.settings.bookLanguage(widget.book.id)),
            onGoToPage: widget.onGoToPage,
          ),
          const Divider(height: 36),

          // The one-press path for a deck: the slide on screen, explained.
          if (widget.book.isPresentation) ...[
            FilledButton.tonalIcon(
              onPressed: _running ? null : _explainThisSlide,
              icon: const Icon(Icons.lightbulb_outline, size: 18),
              label: const Text('Explain this slide'),
            ),
            const SizedBox(height: 18),
          ],

          // What to do with the passage — the same pages serve very different
          // purposes, so this is the first choice, not a buried setting.
          Semantics(
              header: true,
              child: Text('What do you need?', style: theme.textTheme.labelLarge)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in AiMode.values)
                ChoiceChip(
                  avatar: Icon(_modeIcons[mode] ?? Icons.notes, size: 16),
                  label: Text(mode.label),
                  selected: _mode == mode,
                  onSelected: (_) {
                    setState(() => _mode = mode);
                    if (widget.book.isPresentation) {
                      widget.settings.setSlidesAiMode(mode);
                    } else {
                      widget.settings.setAiMode(mode);
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _mode.description,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.outline),
          ),
          const SizedBox(height: 18),

          Semantics(
              header: true,
              child: Text('How long?', style: theme.textTheme.labelLarge)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final len in SummaryLength.values)
                ChoiceChip(
                  label: Text(len.label),
                  selected: _length == len,
                  onSelected: (_) {
                    setState(() => _length = len);
                    widget.settings.setSummaryLength(len);
                  },
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _length.hint,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.outline),
          ),
          const SizedBox(height: 18),

          _PrivacyBanner(provider: provider, charCount: _charCount),
          if (_choice != null) ...[
            const SizedBox(height: 6),
            Text(_choice!.why,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.outline)),
          ],
          const SizedBox(height: 16),

          Row(
            key: ValueKey(_rangeEpoch),
            children: [
              Expanded(child: _pageField('From', _start, (v) => setState(() => _start = v))),
              const SizedBox(width: 12),
              Expanded(child: _pageField('To', _end, (v) => setState(() => _end = v))),
            ],
          ),
          const SizedBox(height: 16),

          if (_running)
            OutlinedButton.icon(
              onPressed: () {
                _cancel?.cancel();
                setState(() { _running = false; _stage = 'Cancelled.'; });
              },
              icon: const Icon(Icons.stop, size: 18),
              label: const Text('Stop'),
            )
          else
          FilledButton.icon(
            onPressed: _running ? null : _run,
            icon: _running
                ? const SizedBox(
                    width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.auto_awesome, size: 18),
            label: Text(_running ? 'Working…' : '${_mode.label} · ${provider.name}'),
          ),

          if (_stage != null) ...[
            const SizedBox(height: 10),
            Text(_stage!,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.outline)),
          ],

          if (_error != null) ...[
            const SizedBox(height: 20),
            Card(
              color: theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Semantics(
                  liveRegion: true,
                  child: Text(_error!,
                      style: TextStyle(color: theme.colorScheme.onErrorContainer)),
                ),
              ),
            ),
          ],

          if (_result != null) ...[
            const SizedBox(height: 20),
            Row(
              children: [
                Text(_mode.label, style: theme.textTheme.titleMedium),
                const Spacer(),
                IconButton(
                  icon: Icon(_tts.isSpeaking ? Icons.stop : Icons.volume_up),
                  tooltip: 'Read this aloud',
                  onPressed: () => _tts.isSpeaking
                      ? _tts.stop()
                      : _tts.speak(MarkdownText.toSpeech(_result!)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Models answer in Markdown, and the prompts ask for that structure
            // because it is what makes a summary scannable. Showing the raw
            // asterisks threw that away.
            MarkdownText(_result!),
            if (_resultMode == AiMode.flashcards && !_running) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _saveCards,
                  icon: const Icon(Icons.style_outlined, size: 18),
                  label: const Text('Save as study cards'),
                ),
              ),
            ],
            if (_plan case final plan?) ...[
              const SizedBox(height: 12),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                title: Text('How this was read',
                    style: theme.textTheme.bodyMedium),
                subtitle: Text(
                    plan.isPartial
                        ? 'Key passages, ${plan.percent}% of these pages'
                        : 'All of these pages',
                    style: theme.textTheme.bodySmall),
                children: [
                  Text(plan.why, style: theme.textTheme.bodySmall),
                  if (plan.isPartial && !_running) ...[
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: () => _run(everything: true),
                      child: Text('Read every page instead '
                          '(${plan.partsForAll + 1} requests)'),
                    ),
                  ],
                ],
              ),
            ],
          ],
          if (widget.readNext case final next?) ReadNextList(next),
    ];
  }

  Widget _pageField(String label, int value, ValueChanged<int> onChanged) {
    return TextFormField(
      initialValue: '$value',
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        helperText: '1–${widget.pageCount}',
      ),
      onChanged: (v) {
        final n = int.tryParse(v);
        if (n != null && n >= 1 && n <= widget.pageCount) onChanged(n);
      },
    );
  }
}

class _PrivacyBanner extends StatelessWidget {
  final LlmProvider provider;
  final int? charCount;
  const _PrivacyBanner({required this.provider, this.charCount});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cloud = provider.isCloud;
    final color = cloud
        ? theme.colorScheme.tertiaryContainer
        : theme.colorScheme.secondaryContainer;
    final onColor = cloud
        ? theme.colorScheme.onTertiaryContainer
        : theme.colorScheme.onSecondaryContainer;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(cloud ? Icons.cloud_upload_outlined : Icons.lock_outline,
              size: 18, color: onColor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              cloud
                  ? 'This sends the selected pages'
                      '${charCount != null ? " ($charCount characters)" : ""} '
                      'to ${provider.name}. The text leaves this device.'
                  : 'Runs on this device via ${provider.name}. '
                      'No page text leaves the machine.',
              style: theme.textTheme.bodySmall?.copyWith(color: onColor),
            ),
          ),
        ],
      ),
    );
  }
}
