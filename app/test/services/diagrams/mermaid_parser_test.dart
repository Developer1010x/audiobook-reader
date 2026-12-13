import 'package:audiobook_reader/services/diagrams/flow_graph.dart';
import 'package:audiobook_reader/services/diagrams/mermaid_parser.dart';
import 'package:flutter_test/flutter_test.dart';

FlowNode node(FlowGraph g, String id) => g.nodes.firstWhere((n) => n.id == id);

void main() {
  group('header', () {
    test('directions', () {
      expect(MermaidParser.parse('flowchart TD\nA').direction, FlowDirection.topDown);
      expect(MermaidParser.parse('graph TB\nA').direction, FlowDirection.topDown);
      expect(MermaidParser.parse('graph LR\nA').direction, FlowDirection.leftRight);
      expect(MermaidParser.parse('graph RL\nA').direction, FlowDirection.rightLeft);
      expect(MermaidParser.parse('flowchart BT\nA').direction, FlowDirection.bottomUp);
      expect(MermaidParser.parse('graph\nA').direction, FlowDirection.topDown);
    });

    test('statements may share a line with the header via semicolons', () {
      final g = MermaidParser.parse('graph LR; A-->B; B-->C;');
      expect(g.nodes.map((n) => n.id), ['A', 'B', 'C']);
      expect(g.edges, hasLength(2));
    });

    test('other diagram types are unsupported, not malformed', () {
      expect(() => MermaidParser.parse('sequenceDiagram\nA->>B: hi'),
          throwsA(isA<MermaidUnsupported>()));
      expect(() => MermaidParser.parse('pie title Pets\n"Dogs": 3'),
          throwsA(isA<MermaidUnsupported>()));
    });

    test('nonsense is malformed', () {
      expect(() => MermaidParser.parse('hello world'), throwsA(isA<MermaidException>()));
      expect(() => MermaidParser.parse(''), throwsA(isA<MermaidException>()));
      expect(() => MermaidParser.parse('graph XY\nA'), throwsA(isA<MermaidException>()));
    });

    test('front matter and init directives are skipped', () {
      final g = MermaidParser.parse('---\ntitle: Plan\n---\n%%{init: {"theme":"dark"}}%%\nflowchart LR\nA-->B');
      expect(g.direction, FlowDirection.leftRight);
      expect(g.edges.single.to, 'B');
    });
  });

  group('node shapes', () {
    final g = MermaidParser.parse('''
flowchart TD
  a[Rectangle]
  b(Rounded)
  c{Decide?}
  d((Circle))
  e([Stadium])
  f[[Subroutine]]
  g[(Database)]
  h{{Hexagon}}
  i>Flag]
  j
''');

    test('each shape and label', () {
      expect(node(g, 'a').shape, NodeShape.rect);
      expect(node(g, 'a').label, 'Rectangle');
      expect(node(g, 'b').shape, NodeShape.round);
      expect(node(g, 'c').shape, NodeShape.decision);
      expect(node(g, 'c').label, 'Decide?');
      expect(node(g, 'd').shape, NodeShape.circle);
      expect(node(g, 'd').label, 'Circle');
      expect(node(g, 'e').shape, NodeShape.stadium);
      expect(node(g, 'e').label, 'Stadium');
    });

    test('unsupported shapes fall back to the nearest supported one', () {
      expect(node(g, 'f').shape, NodeShape.rect);
      expect(node(g, 'f').label, 'Subroutine');
      expect(node(g, 'g').label, 'Database');
      expect(node(g, 'h').shape, NodeShape.decision);
      expect(node(g, 'i').label, 'Flag');
    });

    test('a bare id is its own label', () {
      expect(node(g, 'j').label, 'j');
    });

    test('quoted labels may hold brackets, and <br> breaks lines', () {
      final q = MermaidParser.parse('graph TD\nA["Call f(x) [twice]"]\nB[One<br/>Two]\nC["#quot;hi#quot;"]');
      expect(node(q, 'A').label, 'Call f(x) [twice]');
      expect(node(q, 'B').label, 'One\nTwo');
      expect(node(q, 'C').label, '"hi"');
    });

    test('a later definition gives an earlier bare mention its label', () {
      final q = MermaidParser.parse('graph TD\nA --> B\nB{Ready?}');
      expect(node(q, 'B').shape, NodeShape.decision);
      expect(node(q, 'B').label, 'Ready?');
      expect(q.nodes.map((n) => n.id), ['A', 'B']);
    });

    test('unclosed shape is an error with a line number', () {
      expect(
        () => MermaidParser.parse('graph TD\nA --> B[oops'),
        throwsA(isA<MermaidException>().having((e) => e.line, 'line', 2)),
      );
    });

    test('class shorthand is ignored', () {
      final q = MermaidParser.parse('graph TD\nA:::warn --> B');
      expect(q.edges.single.from, 'A');
    });

    test('non-Latin ids', () {
      final q = MermaidParser.parse('graph TD\nभारत --> 日本');
      expect(q.nodes.map((n) => n.id), ['भारत', '日本']);
    });
  });

  group('edges', () {
    FlowEdge one(String line) => MermaidParser.parse('graph TD\n$line').edges.single;

    test('kinds of line', () {
      expect(one('A-->B').stroke, EdgeStroke.solid);
      expect(one('A-->B').arrowEnd, isTrue);
      expect(one('A --- B').arrowEnd, isFalse);
      expect(one('A -.-> B').stroke, EdgeStroke.dotted);
      expect(one('A -.- B').arrowEnd, isFalse);
      expect(one('A ==> B').stroke, EdgeStroke.thick);
      expect(one('A === B').arrowEnd, isFalse);
      expect(one('A ~~~ B').stroke, EdgeStroke.invisible);
      expect(one('A ---> B').arrowEnd, isTrue);
      expect(one('A <--> B').arrowStart, isTrue);
    });

    test('labels, both syntaxes', () {
      expect(one('A -- yes --> B').label, 'yes');
      expect(one('A -->|no| B').label, 'no');
      expect(one('A -- two words --- B').label, 'two words');
      expect(one('A -. maybe .-> B').label, 'maybe');
      expect(one('A -. maybe .-> B').stroke, EdgeStroke.dotted);
      expect(one('A == sure ==> B').label, 'sure');
      expect(one('A == sure ==> B').stroke, EdgeStroke.thick);
      expect(one('A-->|"quoted"|B').label, 'quoted');
      expect(one('A --> B').label, isNull);
    });

    test('chains', () {
      final g = MermaidParser.parse('graph LR\nA --> B -- x --> C -.-> D');
      expect([for (final e in g.edges) '${e.from}${e.to}'], ['AB', 'BC', 'CD']);
      expect(g.edges[1].label, 'x');
      expect(g.edges[2].stroke, EdgeStroke.dotted);
    });

    test('ampersand groups fan out', () {
      final g = MermaidParser.parse('graph TD\nA & B --> C & D');
      expect([for (final e in g.edges) '${e.from}${e.to}'], ['AC', 'AD', 'BC', 'BD']);
    });

    test('shapes inside chains', () {
      final g = MermaidParser.parse('graph TD\nA[Start] --> B{Ok?} -->|yes| C((End))');
      expect(node(g, 'B').shape, NodeShape.decision);
      expect(node(g, 'C').shape, NodeShape.circle);
      expect(g.edges.last.label, 'yes');
    });

    test('an edge to nowhere is an error', () {
      expect(() => MermaidParser.parse('graph TD\nA -->'), throwsA(isA<MermaidException>()));
      expect(() => MermaidParser.parse('graph TD\nA ?? B'), throwsA(isA<MermaidException>()));
    });
  });

  group('structure', () {
    test('comments are dropped, whole-line and trailing', () {
      final g = MermaidParser.parse('graph TD\n%% a note\nA --> B %% trailing\n  %% indented');
      expect(g.nodes, hasLength(2));
      expect(g.edges, hasLength(1));
    });

    test('styling statements are ignored', () {
      final g = MermaidParser.parse('graph TD\nA-->B\nclassDef red fill:#f00\nclass A red\n'
          'style B fill:#0f0\nlinkStyle 0 stroke:#00f\nclick A callback');
      expect(g.nodes, hasLength(2));
    });

    test('subgraphs, nested, with titles', () {
      final g = MermaidParser.parse('''
flowchart TB
  subgraph outer [The outside]
    a1 --> a2
    subgraph inner
      b1
    end
  end
  subgraph "Quoted title"
    c1
  end
  a2 --> b1 --> c1
''');
      expect(g.subgraphs, hasLength(3));
      final outer = g.subgraphs.firstWhere((s) => s.id == 'outer');
      expect(outer.title, 'The outside');
      expect(outer.nodeIds, containsAll(['a1', 'a2', 'b1']));
      final inner = g.subgraphs.firstWhere((s) => s.id == 'inner');
      expect(inner.nodeIds, ['b1']);
      expect(g.subgraphs.last.title, 'Quoted title');
      expect(g.subgraphs.last.nodeIds, ['c1']);
      expect(g.edges, hasLength(3));
    });

    test('direction inside a subgraph is accepted and ignored', () {
      final g = MermaidParser.parse('graph LR\nsubgraph s\ndirection TB\nA-->B\nend');
      expect(g.subgraphs.single.nodeIds, ['A', 'B']);
    });

    test('unbalanced end is an error', () {
      expect(() => MermaidParser.parse('graph TD\nA\nend'), throwsA(isA<MermaidException>()));
      expect(() => MermaidParser.parse('graph TD\nsubgraph s\nA'), throwsA(isA<MermaidException>()));
    });

    test('cycles and self-loops parse', () {
      final g = MermaidParser.parse('graph TD\nA-->B-->C-->A\nC-->C');
      expect(g.edges, hasLength(4));
    });

    test('CRLF line endings', () {
      final g = MermaidParser.parse('graph TD\r\nA-->B\r\nB-->C\r\n');
      expect(g.edges, hasLength(2));
    });
  });
}
