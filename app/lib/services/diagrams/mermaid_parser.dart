import 'package:audiobook_reader/services/diagrams/flow_graph.dart';

/// Why a diagram could not be drawn. The message is shown to the reader under
/// the diagram's source, so it is written for a person, not a log.
class MermaidException implements Exception {
  const MermaidException(this.message, {this.line});

  final String message;

  /// 1-based line in the source, when the problem has one.
  final int? line;

  @override
  String toString() => line == null ? message : 'Line $line: $message';
}

/// A diagram type other than a flowchart. Kept distinct so the note can say
/// "not supported" rather than implying the source is wrong.
class MermaidUnsupported extends MermaidException {
  const MermaidUnsupported(super.message);
}

/// Parses the flowchart part of Mermaid.
///
/// Supported: `flowchart`/`graph` with TD/TB/LR/RL/BT; node shapes `[rect]`,
/// `(round)`, `{decision}`, `((circle))`, `([stadium])` (other shapes fall
/// back to the nearest of these); edges `-->`, `---`, `-.->`, `==>`, `~~~`,
/// labelled with `-- text -->` or `-->|text|`; chains (`A --> B --> C`); `&`
/// groups; `subgraph … end`; `%%` comments. Styling statements (`classDef`,
/// `style`, `click`, …) are ignored rather than rejected: they change how a
/// diagram looks, not what it says.
///
/// Throws [MermaidException] for anything it cannot read. The caller shows the
/// source instead, which is always better than a wrong picture.
class MermaidParser {
  MermaidParser._();

  static FlowGraph parse(String source) => _Parser(source).run();

  // Ids are words: letters (with their combining marks, which Indic scripts
  // need), digits and underscores in any script. Hyphens
  // are left out because `A-->B` must read as A, an arrow, and B.
  static final _id = RegExp(r'[\p{L}\p{M}\p{N}_]+', unicode: true);

  // An edge with no text, or with `|text|` after it. Order matters: the
  // arrow-ended forms are tried before the open ones they start with.
  static final _plainEdge = RegExp(
    r'(<)?(-{2,}>|-{2,}[xo](?=[\s|]|$)|-{3,}|-\.+->|-\.+-|={2,}>|={3,}|~{3,})'
    r'(?:\s*\|([^|]*)\|)?',
  );

  // `-- text -->`, `-. text .->`, `== text ==>`.
  static final _textEdge = RegExp(
    r'(<)?(--|==|-\.)\s*([^\s\-=.>].*?)\s*(-{2,}>|-{3,}|\.-+>|\.-|={2,}>|={3,})',
  );

  static const _ignored = {
    'classDef',
    'class',
    'style',
    'linkStyle',
    'click',
    'accTitle',
    'accDescr',
    'direction',
  };

  static const _otherTypes = [
    'sequenceDiagram',
    'classDiagram',
    'stateDiagram',
    'erDiagram',
    'journey',
    'gantt',
    'pie',
    'quadrantChart',
    'requirementDiagram',
    'gitGraph',
    'mindmap',
    'timeline',
    'sankey',
    'xychart',
    'block',
    'packet',
    'kanban',
    'architecture',
    'C4',
  ];

  // Opening bracket -> (shape, closing). Longest openings first, so `((`
  // is a circle rather than a round node whose label starts with `(`.
  static const _shapes = <(String, NodeShape, List<String>)>[
    ('(((', NodeShape.circle, [')))']),
    ('((', NodeShape.circle, ['))']),
    ('([', NodeShape.stadium, ['])']),
    ('[[', NodeShape.rect, [']]']),
    ('[(', NodeShape.rect, [')]']),
    ('[/', NodeShape.rect, ['/]', r'\]']),
    (r'[\', NodeShape.rect, [r'\]', '/]']),
    ('{{', NodeShape.decision, ['}}']),
    ('[', NodeShape.rect, [']']),
    ('(', NodeShape.round, [')']),
    ('{', NodeShape.decision, ['}']),
    ('>', NodeShape.rect, [']']),
  ];

  /// Mermaid's escapes for characters its grammar reserves.
  static final _entity = RegExp(r'#(quot|amp|lt|gt|\d+);');

  static String cleanLabel(String raw) {
    var text = raw.trim();
    if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
      text = text.substring(1, text.length - 1);
    }
    // Markdown strings: "`**bold**`". The backticks are notation.
    if (text.length >= 2 && text.startsWith('`') && text.endsWith('`')) {
      text = text.substring(1, text.length - 1);
    }
    text = text
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAllMapped(_entity, (m) => switch (m.group(1)!) {
              'quot' => '"',
              'amp' => '&',
              'lt' => '<',
              'gt' => '>',
              final code => String.fromCharCode(int.parse(code)),
            });
    return text.split('\n').map((l) => l.trim()).join('\n').trim();
  }
}

class _Statement {
  const _Statement(this.text, this.line);
  final String text;
  final int line;
}

class _Parser {
  _Parser(this.source);

  final String source;
  final _nodes = <String, FlowNode>{};
  final _edges = <FlowEdge>[];
  final _subgraphs = <({String id, String title, List<String> nodes})>[];
  final _open = <int>[]; // indices into _subgraphs, innermost last
  final _placed = <String>{}; // nodes already inside some subgraph

  FlowGraph run() {
    final statements = _statements();
    if (statements.isEmpty) throw const MermaidException('The diagram is empty.');

    final header = statements.first;
    final direction = _header(header);

    for (final statement in statements.skip(1)) {
      _statement(statement);
    }
    if (_open.isNotEmpty) {
      throw MermaidException(
          'A subgraph is never closed with “end”.', line: statements.last.line);
    }
    if (_nodes.isEmpty) throw const MermaidException('The diagram has no nodes.');

    return FlowGraph(
      direction: direction,
      nodes: _nodes.values.toList(),
      edges: _edges,
      subgraphs: [
        for (final s in _subgraphs)
          FlowSubgraph(id: s.id, title: s.title, nodeIds: List.unmodifiable(s.nodes)),
      ],
    );
  }

  /// Lines, minus comments, front matter and directives, split on `;` where
  /// it is not inside a label.
  List<_Statement> _statements() {
    final lines = source.replaceAll('\r\n', '\n').split('\n');
    final out = <_Statement>[];
    var i = 0;

    // YAML front matter (`---` … `---`) holds a title and config, not graph.
    while (i < lines.length && lines[i].trim().isEmpty) {
      i++;
    }
    if (i < lines.length && lines[i].trim() == '---') {
      final close = lines.indexWhere((l) => l.trim() == '---', i + 1);
      if (close > 0) i = close + 1;
    }

    for (; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().startsWith('%%')) continue;
      for (final part in _splitOutsideLabels(line)) {
        final text = part.trim();
        if (text.isNotEmpty) out.add(_Statement(text, i + 1));
      }
    }
    return out;
  }

  /// Split on `;` and cut at `%%`, but only outside quotes and brackets: a
  /// label may well contain either.
  static List<String> _splitOutsideLabels(String line) {
    final parts = <String>[];
    var depth = 0;
    var quoted = false;
    var start = 0;
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (c == '"') {
        quoted = !quoted;
      } else if (quoted) {
        continue;
      } else if ('[({'.contains(c)) {
        depth++;
      } else if (')]}'.contains(c)) {
        if (depth > 0) depth--;
      } else if (depth == 0 && c == ';') {
        parts.add(line.substring(start, i));
        start = i + 1;
      } else if (depth == 0 && c == '%' && line.startsWith('%%', i)) {
        parts.add(line.substring(start, i));
        return parts;
      }
    }
    parts.add(line.substring(start));
    return parts;
  }

  FlowDirection _header(_Statement statement) {
    final match = RegExp(r'^(flowchart(?:-elk)?|graph)(?:\s+(\w+))?\s*$', caseSensitive: false)
        .firstMatch(statement.text);
    if (match == null) {
      final word = statement.text.split(RegExp(r'[\s:-]')).first;
      final known = MermaidParser._otherTypes.any((t) => word.startsWith(t));
      throw known
          ? MermaidUnsupported('“$word” diagrams are not drawn here; only flowcharts are.')
          : MermaidException(
              'A diagram should start with “flowchart” or “graph”.',
              line: statement.line,
            );
    }
    final dir = match.group(2)?.toUpperCase();
    return switch (dir) {
      null || 'TD' || 'TB' => FlowDirection.topDown,
      'BT' => FlowDirection.bottomUp,
      'LR' => FlowDirection.leftRight,
      'RL' => FlowDirection.rightLeft,
      _ => throw MermaidException('Unknown direction “$dir”.', line: statement.line),
    };
  }

  void _statement(_Statement statement) {
    final text = statement.text;
    final keyword = text.split(RegExp(r'\s')).first;

    if (keyword == 'end' && text == 'end') {
      if (_open.isEmpty) {
        throw MermaidException('“end” without a subgraph to close.', line: statement.line);
      }
      _open.removeLast();
      return;
    }
    if (keyword == 'subgraph') {
      _subgraph(text.substring('subgraph'.length).trim());
      return;
    }
    if (MermaidParser._ignored.contains(keyword)) return;

    _chain(statement);
  }

  void _subgraph(String rest) {
    String id;
    String title;
    final bracketed = RegExp(r'^([\p{L}\p{N}_]+)\s*\[(.*)\]$', unicode: true).firstMatch(rest);
    if (bracketed != null) {
      id = bracketed.group(1)!;
      title = MermaidParser.cleanLabel(bracketed.group(2)!);
    } else if (rest.isEmpty) {
      id = 'subgraph${_subgraphs.length + 1}';
      title = '';
    } else {
      title = MermaidParser.cleanLabel(rest);
      id = RegExp(r'^[\p{L}\p{N}_]+$', unicode: true).hasMatch(rest)
          ? rest
          : 'subgraph${_subgraphs.length + 1}';
    }
    _subgraphs.add((id: id, title: title, nodes: <String>[]));
    _open.add(_subgraphs.length - 1);
  }

  /// `A --> B -- text --> C & D`: groups of nodes joined by edges.
  void _chain(_Statement statement) {
    final cursor = _Cursor(statement.text);
    var previous = _group(cursor, statement);

    while (true) {
      cursor.skipSpace();
      if (cursor.done) return;
      final edge = _edge(cursor);
      if (edge == null) {
        throw MermaidException('Could not read “${cursor.rest}”.', line: statement.line);
      }
      cursor.skipSpace();
      final next = _group(cursor, statement);
      for (final from in previous) {
        for (final to in next) {
          _edges.add(FlowEdge(
            from: from,
            to: to,
            label: edge.label,
            stroke: edge.stroke,
            arrowEnd: edge.arrowEnd,
            arrowStart: edge.arrowStart,
          ));
        }
      }
      previous = next;
    }
  }

  List<String> _group(_Cursor cursor, _Statement statement) {
    final ids = [_node(cursor, statement)];
    while (true) {
      final mark = cursor.at;
      cursor.skipSpace();
      if (!cursor.take('&')) {
        cursor.at = mark;
        return ids;
      }
      cursor.skipSpace();
      ids.add(_node(cursor, statement));
    }
  }

  String _node(_Cursor cursor, _Statement statement) {
    final idMatch = MermaidParser._id.matchAsPrefix(cursor.text, cursor.at);
    if (idMatch == null) {
      throw MermaidException(
        cursor.done ? 'An edge has nothing at its end.' : 'Expected a node at “${cursor.rest}”.',
        line: statement.line,
      );
    }
    final id = idMatch.group(0)!;
    cursor.at = idMatch.end;

    FlowNode? declared;
    for (final (open, shape, closes) in MermaidParser._shapes) {
      if (!cursor.text.startsWith(open, cursor.at)) continue;
      cursor.at += open.length;
      final label = _label(cursor, closes, statement);
      declared = FlowNode(id: id, label: label, shape: shape);
      break;
    }
    // `A:::className` attaches a style; the style is ignored, the node kept.
    final styled = RegExp(r':::[\w-]+').matchAsPrefix(cursor.text, cursor.at);
    if (styled != null) cursor.at = styled.end;

    final existing = _nodes[id];
    if (declared != null) {
      _nodes[id] = declared;
    } else if (existing == null) {
      _nodes[id] = FlowNode(id: id, label: id);
    }
    if (_open.isNotEmpty && _placed.add(id)) {
      for (final index in _open) {
        _subgraphs[index].nodes.add(id);
      }
    }
    return id;
  }

  String _label(_Cursor cursor, List<String> closes, _Statement statement) {
    cursor.skipSpace();
    final start = cursor.at;
    if (cursor.text.startsWith('"', start)) {
      final endQuote = cursor.text.indexOf('"', start + 1);
      if (endQuote < 0) {
        throw MermaidException('A label’s quote is never closed.', line: statement.line);
      }
      cursor.at = endQuote + 1;
      cursor.skipSpace();
      for (final close in closes) {
        if (cursor.take(close)) {
          return MermaidParser.cleanLabel(cursor.text.substring(start, endQuote + 1));
        }
      }
      throw MermaidException('Expected “${closes.first}” after a label.', line: statement.line);
    }
    var best = -1;
    var bestClose = '';
    for (final close in closes) {
      final index = cursor.text.indexOf(close, start);
      if (index >= 0 && (best < 0 || index < best)) {
        best = index;
        bestClose = close;
      }
    }
    if (best < 0) {
      throw MermaidException('A node’s “${closes.first}” is missing.', line: statement.line);
    }
    cursor.at = best + bestClose.length;
    return MermaidParser.cleanLabel(cursor.text.substring(start, best));
  }

  ({String? label, EdgeStroke stroke, bool arrowEnd, bool arrowStart})? _edge(_Cursor cursor) {
    final plain = MermaidParser._plainEdge.matchAsPrefix(cursor.text, cursor.at);
    if (plain != null) {
      cursor.at = plain.end;
      final token = plain.group(2)!;
      final label = plain.group(3);
      return (
        label: label == null || label.trim().isEmpty ? null : MermaidParser.cleanLabel(label),
        stroke: _stroke(token),
        arrowEnd: !token.endsWith('-') && !token.endsWith('=') && !token.endsWith('~'),
        arrowStart: plain.group(1) != null,
      );
    }
    final texted = MermaidParser._textEdge.matchAsPrefix(cursor.text, cursor.at);
    if (texted != null) {
      cursor.at = texted.end;
      final close = texted.group(4)!;
      return (
        label: MermaidParser.cleanLabel(texted.group(3)!),
        stroke: _stroke(texted.group(2)! + close),
        arrowEnd: close.endsWith('>'),
        arrowStart: texted.group(1) != null,
      );
    }
    return null;
  }

  static EdgeStroke _stroke(String token) {
    if (token.contains('~')) return EdgeStroke.invisible;
    if (token.contains('.')) return EdgeStroke.dotted;
    if (token.contains('=')) return EdgeStroke.thick;
    return EdgeStroke.solid;
  }
}

class _Cursor {
  _Cursor(this.text);

  final String text;
  int at = 0;

  bool get done => at >= text.length;
  String get rest => text.substring(at);

  void skipSpace() {
    while (at < text.length && (text[at] == ' ' || text[at] == '\t')) {
      at++;
    }
  }

  bool take(String token) {
    if (!text.startsWith(token, at)) return false;
    at += token.length;
    return true;
  }
}
