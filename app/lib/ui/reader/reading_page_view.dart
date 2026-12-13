import 'package:audiobook_reader/services/document/reading_page.dart';
import 'package:audiobook_reader/services/speech/word_timing.dart';
import 'package:audiobook_reader/ui/brand.dart';
import 'package:audiobook_reader/ui/diagrams/mermaid_view.dart';
import 'package:audiobook_reader/ui/reader/spoken_word.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A saved highlight placed on the page: offsets into [ReadingPage.text].
class PaintedRange {
  const PaintedRange(this.start, this.end, this.color, {this.underlineOnly = false});
  final int start;
  final int end;
  final Color color;

  /// A note with no highlight colour: marked, but quietly.
  final bool underlineOnly;
}

/// Draws a [ReadingPage]: its blocks styled as a book, with the spoken
/// sentence in amber, saved highlights painted under the text, and every
/// sentence tappable to start reading there.
///
/// Each paragraph's text is cut wherever a sentence, a highlight or an inline
/// style begins or ends, so those three can overlap freely. Highlights are a
/// background tint; when the voice reaches a highlighted sentence its amber is
/// blended over the highlight rather than replacing it.
///
/// The voice moves several times a second, so it is followed through
/// listenables rather than by rebuilding the page: each paragraph listens for
/// itself and rebuilds only when the spoken sentence enters, leaves or moves
/// within it. Inside the spoken sentence the text is always cut at every
/// word, lit or not, so the word walking along it is a style change alone —
/// a repaint, never a new layout.
class ReadingPageView extends StatelessWidget {
  const ReadingPageView({
    super.key,
    required this.page,
    required this.style,
    required this.recognizers,
    required this.blockKeys,
    this.activeSentence,
    this.active,
    this.word,
    this.highlights = const [],
  });

  final ReadingPage page;

  /// Body text style: family, size, line height and colour.
  final TextStyle style;

  /// One per sentence of [page], owned by the caller so they outlive builds.
  final List<GestureRecognizer> recognizers;

  /// One per paintable block, so the caller can find a sentence on screen.
  final Map<int, GlobalKey> blockKeys;

  /// The spoken sentence, for a page drawn once with it fixed.
  final int? activeSentence;

  /// The spoken sentence as it moves; takes the place of [activeSentence].
  final ValueListenable<int?>? active;

  /// The word being spoken, by sentence index and range in that sentence's
  /// text. Null when words are not followed: the sentence is then not cut
  /// into words at all.
  final ValueListenable<SpokenWord?>? word;

  final List<PaintedRange> highlights;

  static double headingScale(int level) => switch (level) {
        1 => 1.6,
        2 => 1.35,
        3 => 1.18,
        _ => 1.05,
      };

  @override
  Widget build(BuildContext context) {
    final size = style.fontSize ?? 17;
    final children = <Widget>[];
    for (var i = 0; i < page.blocks.length; i++) {
      final block = page.blocks[i];
      final previous = i == 0 ? null : page.blocks[i - 1];
      // Space before a block: a heading needs more above than below it, so it
      // reads as belonging to what follows.
      final gap = i == 0
          ? 0.0
          : block.kind == BlockKind.heading
              ? size * 1.5
              : previous?.kind == BlockKind.listItem && block.kind == BlockKind.listItem
                  ? size * 0.35
                  : size * 0.9;
      if (gap > 0) children.add(SizedBox(height: gap));
      children.add(_quoted(context, block, _block(context, i, block)));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  Widget _quoted(BuildContext context, ReadingBlock block, Widget child) {
    if (block.quoteDepth == 0) return child;
    return Container(
      padding: EdgeInsets.only(left: 14.0 * block.quoteDepth),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: Theme.of(context).colorScheme.primary, width: 3)),
      ),
      child: child,
    );
  }

  Widget _block(BuildContext context, int index, ReadingBlock block) {
    final scheme = Theme.of(context).colorScheme;
    final quoteStyle = block.quoteDepth > 0 ? style.copyWith(color: scheme.onSurfaceVariant) : style;
    switch (block.kind) {
      case BlockKind.paragraph:
        return _text(context, index, block, quoteStyle);
      case BlockKind.heading:
        final heading = quoteStyle.merge(Brand.literata(
          size: (style.fontSize ?? 17) * headingScale(block.level),
          weight: 650,
          height: 1.3,
        ));
        return Semantics(header: true, child: _text(context, index, block, heading));
      case BlockKind.listItem:
        return Padding(
          padding: EdgeInsets.only(left: 24.0 * (block.level - 1)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 28,
                child: Text(block.marker ?? '', style: quoteStyle.copyWith(color: scheme.primary)),
              ),
              Expanded(child: _text(context, index, block, quoteStyle)),
            ],
          ),
        );
      case BlockKind.code:
        final code = TextStyle(
          fontFamily: 'monospace',
          fontSize: (style.fontSize ?? 17) * 0.82,
          height: 1.45,
          color: scheme.onSurface,
        );
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _text(context, index, block, code),
          ),
        );
      case BlockKind.diagram:
        return MermaidView(source: block.text);
      case BlockKind.rule:
        return Divider(color: scheme.outlineVariant, height: 1);
      case BlockKind.table:
        final cell = style.copyWith(fontSize: (style.fontSize ?? 17) * 0.88, height: 1.4);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder.all(color: scheme.outlineVariant),
            children: [
              for (final (r, row) in block.rows.indexed)
                TableRow(children: [
                  for (final text in row)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Text(
                        text,
                        style: r == 0 ? cell.copyWith(fontWeight: FontWeight.w700) : cell,
                      ),
                    ),
                  // A short row still needs a cell per column.
                  for (var c = row.length; c < block.rows.first.length; c++) const SizedBox(),
                ]),
            ],
          ),
        );
    }
  }

  Widget _text(BuildContext context, int index, ReadingBlock block, TextStyle base) => _BlockText(
        key: blockKeys[index],
        view: this,
        block: block,
        style: base,
      );

  /// Which of [page]'s sentences fall in [block].
  (int, int) _sentenceRange(ReadingBlock block) {
    var first = -1, last = -1;
    for (final (i, s) in page.sentences.indexed) {
      if (s.start < block.end && s.end > block.start) {
        if (first < 0) first = i;
        last = i;
      }
    }
    return (first, last);
  }

  /// The block's text cut into spans at every boundary that changes how a
  /// stretch looks or what a tap on it does.
  ///
  /// [active] and [word] override the view's own, for a block drawing the
  /// voice's position as it is right now.
  List<InlineSpan> spansFor(
    BuildContext context,
    ReadingBlock block,
    TextStyle base, {
    int? active,
    SpokenWord? word,
  }) {
    final activeSentence = active ?? this.active?.value ?? this.activeSentence;
    word ??= this.word?.value;
    final scheme = Theme.of(context).colorScheme;
    final length = block.text.length;
    final local = <({int start, int end, int sentence})>[
      for (final (i, s) in page.sentences.indexed)
        if (s.start < block.end && s.end > block.start)
          (start: s.start - block.start, end: s.end - block.start, sentence: i),
    ];
    final marks = [
      for (final h in highlights)
        if (h.start < block.end && h.end > block.start)
          (start: h.start - block.start, end: h.end - block.start, range: h),
    ];

    final cuts = <int>{0, length};
    for (final r in block.runs) {
      cuts..add(r.start)..add(r.end);
    }
    for (final s in local) {
      cuts..add(s.start.clamp(0, length))..add(s.end.clamp(0, length));
    }
    for (final m in marks) {
      cuts..add(m.start.clamp(0, length))..add(m.end.clamp(0, length));
    }
    // Every word of the spoken sentence, whichever is lit, so the tree keeps
    // its shape as the word moves.
    final spokenHere = local.where((s) => s.sentence == activeSentence).firstOrNull;
    if (spokenHere != null && this.word != null) {
      for (final (a, b) in WordTiming.words(page.sentences[spokenHere.sentence].text)) {
        cuts..add((spokenHere.start + a).clamp(0, length))..add((spokenHere.start + b).clamp(0, length));
      }
    }
    final lit = spokenHere != null && word != null && word.segment == spokenHere.sentence
        ? (start: spokenHere.start + word.start, end: spokenHere.start + word.end)
        : null;
    final points = cuts.toList()..sort();

    final spans = <InlineSpan>[];
    for (var p = 0; p + 1 < points.length; p++) {
      final a = points[p], b = points[p + 1];
      if (a >= b) continue;
      var piece = base;
      for (final r in block.runs) {
        if (r.start <= a && r.end >= b) piece = _styled(piece, r.style, scheme);
      }
      final sentence = local.where((s) => s.start <= a && s.end >= b).firstOrNull;
      final mark = marks.where((m) => m.start <= a && m.end >= b).lastOrNull;
      final spoken = sentence != null && sentence.sentence == activeSentence;

      Color? background;
      if (mark != null && !mark.range.underlineOnly) {
        background = mark.range.color.withValues(alpha: 0.30);
      }
      if (spoken) {
        // Amber is the voice, and it sits on top: blended over a highlight so
        // both still show.
        final amber = Brand.voice.withValues(alpha: 0.38);
        background = background == null ? amber : Color.alphaBlend(amber, background);
      }
      if (background != null) piece = piece.copyWith(backgroundColor: background);
      if (mark != null && mark.range.underlineOnly) {
        piece = piece.copyWith(
          decoration: TextDecoration.underline,
          decorationColor: mark.range.color,
          decorationStyle: TextDecorationStyle.dotted,
        );
      }
      // The word being heard: solid amber inside the sentence's softer amber.
      if (spoken && lit != null && lit.start <= a && lit.end >= b) piece = spokenWordStyle(piece);

      spans.add(TextSpan(
        text: block.text.substring(a, b),
        style: piece,
        // Tap a sentence to start reading from exactly there.
        recognizer: sentence == null || sentence.sentence >= recognizers.length
            ? null
            : recognizers[sentence.sentence],
      ));
    }
    return spans;
  }

  TextStyle _styled(TextStyle style, int flags, ColorScheme scheme) {
    var s = style;
    if (flags & RunStyle.bold != 0) {
      // Literata is a variable font: the weight is asked of the font itself.
      s = s.copyWith(fontWeight: FontWeight.w700, fontVariations: const [FontVariation('wght', 700)]);
    }
    if (flags & RunStyle.italic != 0) s = s.copyWith(fontStyle: FontStyle.italic);
    if (flags & RunStyle.strike != 0) s = s.copyWith(decoration: TextDecoration.lineThrough);
    if (flags & RunStyle.code != 0) {
      s = s.copyWith(
        fontFamily: 'monospace',
        fontSize: (s.fontSize ?? 17) * 0.88,
        fontVariations: const [],
        backgroundColor: scheme.surfaceContainerHighest,
      );
    }
    if (flags & RunStyle.link != 0) {
      // Shown, never followed: a tap reads the sentence like any other.
      s = s.copyWith(
        color: scheme.primary,
        decoration: TextDecoration.underline,
        decorationColor: scheme.primary.withValues(alpha: 0.5),
      );
    }
    return s;
  }
}

/// One paragraph of the page, following the voice by itself.
///
/// It rebuilds only when what it shows of the voice changes: the spoken
/// sentence arriving in it or leaving it, or the word moving within it. The
/// rest of the page, and the screen around it, never hear about either.
class _BlockText extends StatefulWidget {
  const _BlockText({super.key, required this.view, required this.block, required this.style});

  final ReadingPageView view;
  final ReadingBlock block;
  final TextStyle style;

  @override
  State<_BlockText> createState() => _BlockTextState();
}

class _BlockTextState extends State<_BlockText> {
  /// This block's sentences, first and last index; (-1, -1) for none.
  late (int, int) _range;

  /// What was last drawn: the spoken sentence if it is in this block, and the
  /// word if it is in that sentence.
  int? _shownActive;
  SpokenWord? _shownWord;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(_BlockText old) {
    super.didUpdateWidget(old);
    if (old.view.active != widget.view.active || old.view.word != widget.view.word) {
      old.view.active?.removeListener(_changed);
      old.view.word?.removeListener(_changed);
      _subscribe();
    } else {
      _range = widget.view._sentenceRange(widget.block);
    }
  }

  void _subscribe() {
    _range = widget.view._sentenceRange(widget.block);
    widget.view.active?.addListener(_changed);
    widget.view.word?.addListener(_changed);
  }

  @override
  void dispose() {
    widget.view.active?.removeListener(_changed);
    widget.view.word?.removeListener(_changed);
    super.dispose();
  }

  int? get _active {
    final view = widget.view;
    final active = view.active?.value ?? view.activeSentence;
    return active != null && active >= _range.$1 && active <= _range.$2 ? active : null;
  }

  SpokenWord? _wordIn(int? active) {
    final word = widget.view.word?.value;
    return active != null && word?.segment == active ? word : null;
  }

  void _changed() {
    final active = _active;
    if (active == _shownActive && _wordIn(active) == _shownWord) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final active = _shownActive = _active;
    final word = _shownWord = _wordIn(active);
    return Text.rich(
      TextSpan(
        children: widget.view.spansFor(context, widget.block, widget.style, active: active ?? -1, word: word),
      ),
      style: widget.style,
    );
  }
}
