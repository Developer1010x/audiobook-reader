import 'package:markdown/markdown.dart' as md;

/// Inline styling, as bit flags so a run can be bold *and* a link.
abstract final class RunStyle {
  static const plain = 0;
  static const bold = 1;
  static const italic = 2;
  static const code = 4;
  static const link = 8;
  static const strike = 16;
}

/// A styled stretch of a block's text, by offsets into [ReadingBlock.text].
class TextRun {
  const TextRun(this.start, this.end, this.style);
  final int start;
  final int end;
  final int style;
}

enum BlockKind { paragraph, heading, listItem, code, diagram, rule, table }

/// One block of a page as it is shown: a paragraph, a heading, a list item, a
/// code block, a diagram.
class ReadingBlock {
  const ReadingBlock({
    required this.kind,
    required this.text,
    required this.start,
    this.runs = const [],
    this.level = 0,
    this.quoteDepth = 0,
    this.marker,
    this.language,
    this.rows = const [],
  });

  final BlockKind kind;

  /// Exactly the characters drawn, so an offset into it is an offset into the
  /// rendered paragraph — which is what lets a sentence be found on screen.
  final String text;

  /// Where [text] begins in [ReadingPage.text].
  final int start;

  final List<TextRun> runs;

  /// Heading level (1–6), or list nesting depth (1 = top level).
  final int level;

  /// How many `>` deep.
  final int quoteDepth;

  /// "•", "3." or a checkbox, for a list item's first paragraph.
  final String? marker;

  /// A code block's language, e.g. `dart`; for a diagram, its source is [text].
  final String? language;

  /// A table's cells, header row first.
  final List<List<String>> rows;

  int get end => start + text.length;

  /// Prose is read aloud; code, diagrams and tables are not. A voice reading
  /// out `}` `)` `;` helps nobody, and the same rule already applies to AI
  /// answers read aloud.
  bool get speakable =>
      (kind == BlockKind.paragraph || kind == BlockKind.heading || kind == BlockKind.listItem) &&
      text.trim().isNotEmpty;

  /// Kinds whose text is drawn as one paragraph, so ranges inside it can be
  /// painted (the spoken sentence, saved highlights).
  bool get paintable => speakable || kind == BlockKind.code;
}

class ReadingSentence {
  const ReadingSentence({required this.start, required this.end, required this.text, required this.block});

  /// Offsets into [ReadingPage.text].
  final int start;
  final int end;
  final String text;

  /// Index into [ReadingPage.blocks].
  final int block;
}

/// A page laid out as blocks, with the sentences read-aloud speaks.
///
/// Both plain text and Markdown come out in this one shape, so the reader has
/// one way to draw a page, highlight the spoken sentence, start reading where
/// it is tapped, and paint saved highlights. Sentences never cross a block: a
/// heading with no full stop is its own sentence instead of running into the
/// paragraph under it.
class ReadingPage {
  ReadingPage._(this.blocks, {RegExp? sentence})
      : text = blocks.map((b) => b.text).join(_separator) {
    sentences = [
      for (var i = 0; i < blocks.length; i++)
        if (blocks[i].speakable) ..._split(blocks[i], i, sentence ?? _sentence),
    ];
  }

  static const _separator = '\n\n';

  final List<ReadingBlock> blocks;

  /// The blocks' text joined by blank lines: the space every offset refers to.
  final String text;

  late final List<ReadingSentence> sentences;

  static final _sentence = RegExp(r'[^.!?]*[.!?]+[\s"”)\]]*|[^.!?]+$');

  /// Slide lines rarely end in a full stop, so on a slide a line break ends a
  /// sentence too — otherwise the title and every bullet would be read, and
  /// highlighted, as one breathless run.
  static final _slideSentence = RegExp(r'[^.!?\n]*[.!?]+[ \t"”)\]]*\n*|[^.!?\n]+\n*');

  static List<ReadingSentence> _split(ReadingBlock block, int index, RegExp pattern) => [
        for (final m in pattern.allMatches(block.text))
          if (m.group(0)!.trim().isNotEmpty)
            ReadingSentence(
              start: block.start + m.start,
              end: block.start + m.end,
              text: m.group(0)!,
              block: index,
            ),
      ];

  /// Plain text: one paragraph per blank-line-separated stretch, line breaks
  /// inside a paragraph kept (verse, addresses).
  factory ReadingPage.plain(String text) {
    final blocks = <ReadingBlock>[];
    var offset = 0;
    for (final paragraph in text.split(RegExp(r'\n\s*\n'))) {
      final trimmed = paragraph.trim();
      if (trimmed.isEmpty) continue;
      blocks.add(ReadingBlock(kind: BlockKind.paragraph, text: trimmed, start: offset));
      offset += trimmed.length + _separator.length;
    }
    return ReadingPage._(blocks);
  }

  /// A slide: its [title] (which [text] begins with) as a heading, set large
  /// the way the slide itself sets it, then the body as paragraphs whose every
  /// line is a sentence of its own.
  factory ReadingPage.slide(String text, {String? title}) {
    final blocks = <ReadingBlock>[];
    var body = text;
    final heading = title?.trim() ?? '';
    if (heading.isNotEmpty && text.startsWith(title!)) {
      blocks.add(ReadingBlock(kind: BlockKind.heading, text: heading, start: 0, level: 1));
      body = text.substring(title.length);
    }
    var offset = blocks.isEmpty ? 0 : heading.length + _separator.length;
    for (final paragraph in body.split(RegExp(r'\n\s*\n'))) {
      // Only the ends: a bullet's indent shows its level.
      final trimmed = paragraph.replaceFirst(RegExp(r'^\s*\n'), '').trimRight();
      if (trimmed.trim().isEmpty) continue;
      blocks.add(ReadingBlock(kind: BlockKind.paragraph, text: trimmed, start: offset));
      offset += trimmed.length + _separator.length;
    }
    return ReadingPage._(blocks, sentence: _slideSentence);
  }

  /// Markdown, rendered: headings, lists, quotes, emphasis, code, tables.
  /// Images become their alt text — nothing is ever fetched — and links are
  /// shown but not followed.
  factory ReadingPage.markdown(String source) {
    final nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    ).parse(source);
    final builder = _MarkdownBuilder()..blocks(nodes);
    return ReadingPage._(builder.out);
  }

  /// Index of the sentence containing page offset [offset], or of the next
  /// one after it; null past the last.
  int? sentenceAt(int offset) {
    for (var i = 0; i < sentences.length; i++) {
      if (offset < sentences[i].end) return i;
    }
    return null;
  }

  /// Where [quote] appears in [text], ignoring whitespace entirely.
  ///
  /// A highlight is saved as the text that was selected, and selection across
  /// paragraphs joins them however the toolkit likes (a newline, two, or
  /// none). Matching only the visible characters finds it either way.
  (int, int)? locate(String quote) => locateIn(text, quote);

  static (int, int)? locateIn(String haystack, String quote) {
    final compact = StringBuffer();
    final map = <int>[];
    for (var i = 0; i < haystack.length; i++) {
      final c = haystack.codeUnitAt(i);
      if (_isSpace(c)) continue;
      compact.writeCharCode(c);
      map.add(i);
    }
    final needle = quote.replaceAll(RegExp(r'\s+'), '');
    if (needle.isEmpty) return null;
    final at = compact.toString().indexOf(needle);
    if (at < 0) return null;
    return (map[at], map[at + needle.length - 1] + 1);
  }

  static bool _isSpace(int c) => c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0xA0;
}

/// Walks the Markdown syntax tree into [ReadingBlock]s.
class _MarkdownBuilder {
  final out = <ReadingBlock>[];
  var _offset = 0;

  void _add({
    required BlockKind kind,
    String text = '',
    List<TextRun> runs = const [],
    int level = 0,
    int quote = 0,
    String? marker,
    String? language,
    List<List<String>> rows = const [],
  }) {
    out.add(ReadingBlock(
      kind: kind,
      text: text,
      start: _offset,
      runs: runs,
      level: level,
      quoteDepth: quote,
      marker: marker,
      language: language,
      rows: rows,
    ));
    _offset += text.length + ReadingPage._separator.length;
  }

  void blocks(List<md.Node> nodes, {int list = 0, int quote = 0}) {
    final loose = <md.Node>[];
    void flushLoose() {
      if (loose.isEmpty) return;
      final inline = _Inline()..walk(loose, RunStyle.plain);
      if (inline.text.trim().isNotEmpty) {
        _add(kind: BlockKind.paragraph, text: inline.text.trim(), runs: inline.trimmedRuns(), quote: quote);
      }
      loose.clear();
    }

    for (final node in nodes) {
      if (node is! md.Element || !_blockTags.contains(node.tag)) {
        loose.add(node);
        continue;
      }
      flushLoose();
      _block(node, list: list, quote: quote);
    }
    flushLoose();
  }

  static const _blockTags = {
    'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'li', 'blockquote', 'pre', //
    'hr', 'table', 'div', 'section', 'details', 'summary',
  };

  void _block(md.Element e, {required int list, required int quote}) {
    switch (e.tag) {
      case 'p':
        _prose(BlockKind.paragraph, e.children ?? const [], quote: quote);
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        _prose(BlockKind.heading, e.children ?? const [], level: int.parse(e.tag.substring(1)), quote: quote);
      case 'ul' || 'ol':
        final ordered = e.tag == 'ol';
        var number = int.tryParse(e.attributes['start'] ?? '') ?? 1;
        for (final child in e.children ?? const <md.Node>[]) {
          if (child is! md.Element || child.tag != 'li') continue;
          _item(child, ordered ? '${number++}.' : '•', depth: list + 1, quote: quote);
        }
      case 'blockquote':
        blocks(e.children ?? const [], list: list, quote: quote + 1);
      case 'pre':
        final code = (e.children ?? const []).whereType<md.Element>().where((c) => c.tag == 'code').firstOrNull;
        final language = code?.attributes['class']?.replaceFirst('language-', '');
        final source = _decode((code ?? e).textContent).replaceFirst(RegExp(r'\n$'), '');
        if (language?.toLowerCase() == 'mermaid') {
          _add(kind: BlockKind.diagram, text: source, language: 'mermaid', quote: quote);
        } else {
          _add(kind: BlockKind.code, text: source, language: language, quote: quote);
        }
      case 'hr':
        _add(kind: BlockKind.rule, quote: quote);
      case 'table':
        final rows = <List<String>>[];
        void collect(md.Node n) {
          if (n is! md.Element) return;
          if (n.tag == 'tr') {
            rows.add([
              for (final cell in n.children ?? const <md.Node>[])
                if (cell is md.Element) _decode(cell.textContent).trim(),
            ]);
          } else {
            (n.children ?? const []).forEach(collect);
          }
        }

        collect(e);
        if (rows.isNotEmpty) _add(kind: BlockKind.table, text: rows.map((r) => r.join('\t')).join('\n'), rows: rows, quote: quote);
      default:
        blocks(e.children ?? const [], list: list, quote: quote);
    }
  }

  void _prose(BlockKind kind, List<md.Node> children, {int level = 0, int quote = 0, String? marker}) {
    final inline = _Inline()..walk(children, kind == BlockKind.heading ? RunStyle.bold : RunStyle.plain);
    final text = inline.text.trim();
    if (text.isEmpty && marker == null) return;
    _add(kind: kind, text: text, runs: inline.trimmedRuns(), level: level, quote: quote, marker: marker);
  }

  /// A list item: its opening text gets the marker; nested lists and any
  /// further paragraphs follow as their own blocks, indented under it.
  void _item(md.Element li, String bullet, {required int depth, required int quote}) {
    var marker = bullet;
    final children = [...?li.children];
    // GitHub task lists: a checkbox leads the item.
    final box = children.whereType<md.Element>().where((c) => c.tag == 'input').firstOrNull;
    if (box != null) {
      marker = box.attributes.containsKey('checked') ? '☑' : '☐';
      children.remove(box);
    }

    String? pending = marker;
    final inline = <md.Node>[];
    void flushInline() {
      if (inline.isEmpty) return;
      _prose(BlockKind.listItem, [...inline], level: depth, quote: quote, marker: pending);
      pending = null;
      inline.clear();
    }

    for (final child in children) {
      if (child is md.Element && child.tag == 'p') {
        flushInline();
        _prose(BlockKind.listItem, child.children ?? const [], level: depth, quote: quote, marker: pending);
        pending = null;
      } else if (child is md.Element && _blockTags.contains(child.tag)) {
        flushInline();
        _block(child, list: depth, quote: quote);
      } else {
        inline.add(child);
      }
    }
    flushInline();
    // An empty item still shows its bullet.
    if (pending != null) _add(kind: BlockKind.listItem, level: depth, quote: quote, marker: pending);
  }
}

/// Inline Markdown flattened into text plus styled runs.
class _Inline {
  final _buffer = StringBuffer();
  final _runs = <TextRun>[];

  String get text => _buffer.toString();

  void _append(String text, int style) {
    if (text.isEmpty) return;
    final start = _buffer.length;
    _buffer.write(text);
    _runs.add(TextRun(start, _buffer.length, style));
  }

  void walk(List<md.Node> nodes, int style) {
    for (final node in nodes) {
      if (node is md.Text) {
        // A single newline inside a paragraph is a soft break: a space.
        _append(_decode(node.text).replaceAll('\n', ' '), style);
        continue;
      }
      if (node is! md.Element) {
        _append(_decode(node.textContent), style);
        continue;
      }
      switch (node.tag) {
        case 'strong':
          walk(node.children ?? const [], style | RunStyle.bold);
        case 'em':
          walk(node.children ?? const [], style | RunStyle.italic);
        case 'del':
          walk(node.children ?? const [], style | RunStyle.strike);
        case 'code':
          _append(_decode(node.textContent), style | RunStyle.code);
        case 'a':
          walk(node.children ?? const [], style | RunStyle.link);
        case 'img':
          // Never fetched: a book is not a reason to contact a server. The
          // alt text says what was there.
          final alt = node.attributes['alt']?.trim() ?? '';
          _append(alt.isEmpty ? '[image]' : '[$alt]', style | RunStyle.italic);
        case 'br':
          _append('\n', style);
        case 'input':
          break;
        default:
          walk(node.children ?? const [], style);
      }
    }
  }

  /// Runs re-based after trimming the text's leading whitespace, clipped to
  /// the trimmed length.
  List<TextRun> trimmedRuns() {
    final raw = text;
    final lead = raw.length - raw.trimLeft().length;
    final length = raw.trim().length;
    return [
      for (final r in _runs)
        if (r.end - lead > 0 && r.start - lead < length)
          TextRun((r.start - lead).clamp(0, length), (r.end - lead).clamp(0, length), r.style),
    ];
  }
}

/// The few entities that survive in source text.
String _decode(String text) => text.contains('&')
    ? text
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
    : text;
