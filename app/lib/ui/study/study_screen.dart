import 'dart:async';

import 'package:audiobook_reader/services/study/deck_store.dart';
import 'package:audiobook_reader/services/study/scheduler.dart';
import 'package:audiobook_reader/services/study/study_card.dart';
import 'package:audiobook_reader/ui/brand.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Today's due cards, one at a time: the question, then the answer, then how
/// well it was remembered.
///
/// All books unless [bookId] is given. Kept deliberately plain: a count of
/// what is left and nothing else, because the point is the recall, not a score.
class StudyScreen extends StatefulWidget {
  const StudyScreen({
    super.key,
    this.bookId,
    this.bookTitle,
    this.store,
    this.clock,
  });

  final String? bookId;
  final String? bookTitle;

  /// For tests; the app loads the shared store.
  final DeckStore? store;
  final DateTime Function()? clock;

  @override
  State<StudyScreen> createState() => _StudyScreenState();
}

class _StudyScreenState extends State<StudyScreen> {
  DeckStore? _deck;
  List<StudyCard> _queue = [];
  int _done = 0;
  bool _revealed = false;
  final _focus = FocusNode(debugLabel: 'study');

  DateTime get _now => (widget.clock ?? DateTime.now)();
  StudyCard? get _card => _queue.isEmpty ? null : _queue.first;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final deck = widget.store ?? await DeckStore.load();
    if (!mounted) return;
    setState(() {
      _deck = deck;
      _queue = deck.due(bookId: widget.bookId, now: _now);
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _reveal() {
    if (_card == null || _revealed) return;
    setState(() => _revealed = true);
    _focus.requestFocus();
  }

  Future<void> _grade(Grade grade) async {
    final card = _card;
    final deck = _deck;
    if (card == null || deck == null || !_revealed) return;
    final now = _now;
    final next = card.withSchedule(Scheduler.review(card.schedule, grade, now));
    setState(() {
      _queue.removeAt(0);
      // A forgotten card comes round again before the sitting ends.
      if (grade == Grade.again) _queue.add(next);
      _done++;
      _revealed = false;
    });
    _focus.requestFocus();
    await deck.update(next);
  }

  Future<void> _remove() async {
    final card = _card;
    final deck = _deck;
    if (card == null || deck == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this card?'),
        content: const Text('It will not come up for study again.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _queue.removeWhere((c) => c.id == card.id);
      _revealed = false;
    });
    _focus.requestFocus();
    await deck.remove(card.id);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.enter) {
      if (_revealed || _card == null) return KeyEventResult.ignored;
      _reveal();
      return KeyEventResult.handled;
    }
    final grade = _keyGrades[key];
    if (grade != null && _revealed) {
      unawaited(_grade(grade));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static final _keyGrades = {
    LogicalKeyboardKey.digit1: Grade.again,
    LogicalKeyboardKey.digit2: Grade.hard,
    LogicalKeyboardKey.digit3: Grade.good,
    LogicalKeyboardKey.digit4: Grade.easy,
    LogicalKeyboardKey.numpad1: Grade.again,
    LogicalKeyboardKey.numpad2: Grade.hard,
    LogicalKeyboardKey.numpad3: Grade.good,
    LogicalKeyboardKey.numpad4: Grade.easy,
  };

  @override
  Widget build(BuildContext context) {
    final card = _card;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.bookTitle ?? 'Study'),
        actions: [
          if (card != null)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Remove this card',
              onPressed: _remove,
            ),
        ],
      ),
      body: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: _deck == null
                  ? const SizedBox()
                  : card == null
                      ? _finished(context)
                      : _session(context, card),
            ),
          ),
        ),
      ),
    );
  }

  Widget _session(BuildContext context, StudyCard card) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.outline;
    final left = _queue.length;
    final where = [
      if (widget.bookId == null && card.bookTitle.isNotEmpty) card.bookTitle,
      if (card.page != null) 'page ${card.page}',
      if (card.source == CardSource.highlight) 'from your highlight',
    ].join(' · ');

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      children: [
        Text('$left to review', style: theme.textTheme.bodySmall?.copyWith(color: muted)),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: _done / (_done + left),
          minHeight: 3,
          borderRadius: BorderRadius.circular(2),
        ),
        const SizedBox(height: 28),
        Card(
          elevation: 0,
          color: theme.colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (where.isNotEmpty)
                  Text(where[0].toUpperCase() + where.substring(1),
                      style: theme.textTheme.labelSmall?.copyWith(color: muted)),
                const SizedBox(height: 12),
                SelectableText(card.front,
                    style: Brand.literata(
                        size: 22, weight: 500, height: 1.35,
                        color: theme.colorScheme.onSurface)),
                if (_revealed) ...[
                  const Divider(height: 40),
                  SelectableText(card.back,
                      key: const ValueKey('study-back'),
                      style: Brand.literata(
                          size: 18, height: 1.5,
                          color: theme.colorScheme.onSurface)),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        if (!_revealed)
          Center(
            child: FilledButton(
              onPressed: _reveal,
              child: const Text('Show answer'),
            ),
          )
        else
          _gradeButtons(context, card),
        const SizedBox(height: 12),
        Center(
          child: Text(
            _revealed ? 'Keys 1 to 4 answer' : 'Space shows the answer',
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        ),
      ],
    );
  }

  Widget _gradeButtons(BuildContext context, StudyCard card) {
    final theme = Theme.of(context);
    final now = _now;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final (i, g) in Grade.values.indexed)
          SizedBox(
            width: 128,
            child: (g == Grade.good ? FilledButton.new : FilledButton.tonal)(
              onPressed: () => _grade(g),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(g.label),
                    Text('${i + 1} · ${Scheduler.preview(card.schedule, g, now)}',
                        style: theme.textTheme.labelSmall?.copyWith(
                            color: g == Grade.good
                                ? theme.colorScheme.onPrimary.withValues(alpha: 0.8)
                                : theme.colorScheme.onSecondaryContainer
                                    .withValues(alpha: 0.8))),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _finished(BuildContext context) {
    final theme = Theme.of(context);
    final deck = _deck!;
    final hasCards = widget.bookId == null
        ? deck.cards.isNotEmpty
        : deck.forBook(widget.bookId!).isNotEmpty;
    final next = deck.nextDue(bookId: widget.bookId, now: _now);

    final String title, body;
    if (!hasCards) {
      title = 'No study cards yet';
      body = 'Save flashcards from the AI panel, or make a card from a '
          'highlight in Highlights and notes. They come back here when it is '
          'time to review them.';
    } else {
      title = _done > 0 ? 'Done for now' : 'Nothing due';
      body = next == null ? '' : 'The next card is due ${_when(next)}.';
    }

    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(hasCards ? Icons.check_circle_outline : Icons.style_outlined,
              size: 40, color: theme.colorScheme.primary),
          const SizedBox(height: 14),
          Text(title, style: Brand.literata(size: 22, weight: 500)),
          if (_done > 0) ...[
            const SizedBox(height: 6),
            Text('$_done reviewed', style: theme.textTheme.bodyMedium),
          ],
          if (body.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(body,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.outline)),
          ],
        ],
      ),
    );
  }

  String _when(DateTime due) {
    final days = Scheduler.startOfDay(due)
        .difference(Scheduler.startOfDay(_now))
        .inDays;
    return switch (days) {
      <= 1 => 'tomorrow',
      < 14 => 'in $days days',
      _ => 'on ${due.day} ${_months[due.month - 1]}',
    };
  }

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July',
    'August', 'September', 'October', 'November', 'December',
  ];
}
