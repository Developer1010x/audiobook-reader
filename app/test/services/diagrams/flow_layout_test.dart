import 'dart:math' as math;

import 'package:audiobook_reader/services/diagrams/flow_layout.dart';
import 'package:audiobook_reader/services/diagrams/mermaid_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fixed-width "font": 7 px per character, 16 px per line.
(double, double) measure(String text) {
  final lines = text.split('\n');
  return (lines.map((l) => l.length * 7.0).reduce(math.max), lines.length * 16.0);
}

FlowLayout lay(String source) => FlowLayoutEngine.layout(MermaidParser.parse(source), measure);

DiagramBox box(FlowLayout l, String id) => l.nodes.firstWhere((n) => n.node.id == id).box;

void expectNoOverlaps(FlowLayout l) {
  for (var i = 0; i < l.nodes.length; i++) {
    for (var j = i + 1; j < l.nodes.length; j++) {
      expect(l.nodes[i].box.overlaps(l.nodes[j].box), isFalse,
          reason: '${l.nodes[i].node.id} overlaps ${l.nodes[j].node.id}');
    }
  }
}

void expectInside(FlowLayout l) {
  for (final n in l.nodes) {
    expect(n.box.left, greaterThanOrEqualTo(0));
    expect(n.box.top, greaterThanOrEqualTo(0));
    expect(n.box.right, lessThanOrEqualTo(l.width + 0.001));
    expect(n.box.bottom, lessThanOrEqualTo(l.height + 0.001));
  }
}

void main() {
  test('top-down: each edge points down a rank', () {
    final l = lay('graph TD\nA-->B-->C\nA-->C');
    expect(box(l, 'A').bottom, lessThan(box(l, 'B').top));
    expect(box(l, 'B').bottom, lessThan(box(l, 'C').top));
    expectNoOverlaps(l);
    expectInside(l);
  });

  test('longest path: a shortcut does not pull its target up', () {
    final l = lay('graph TD\nA-->B-->C-->D\nA-->D');
    expect(box(l, 'D').top, greaterThan(box(l, 'C').bottom));
  });

  test('directions turn the same layout', () {
    final lr = lay('graph LR\nA-->B');
    expect(box(lr, 'A').right, lessThan(box(lr, 'B').left));
    final rl = lay('graph RL\nA-->B');
    expect(box(rl, 'A').left, greaterThan(box(rl, 'B').right));
    final bt = lay('graph BT\nA-->B');
    expect(box(bt, 'A').top, greaterThan(box(bt, 'B').bottom));
  });

  test('a cycle is laid out, and its back edge still runs from source to target', () {
    final l = lay('graph TD\nA-->B-->C-->A');
    expectNoOverlaps(l);
    final back = l.edges.firstWhere((e) => e.edge.from == 'C' && e.edge.to == 'A');
    // Starts at C's outline, ends at A's.
    final c = box(l, 'C'), a = box(l, 'A');
    expect(back.points.first.y, closeTo(c.top, 1));
    expect(back.points.last.y, closeTo(a.bottom, 1));
  });

  test('self-loops and two-node cycles', () {
    final l = lay('graph TD\nA-->A\nA-->B\nB-->A');
    expect(l.edges, hasLength(3));
    final loop = l.edges.first;
    expect(loop.points.first.x, closeTo(box(l, 'A').right, 0.01));
    expectNoOverlaps(l);
  });

  test('disconnected nodes and components sit side by side', () {
    final l = lay('graph TD\nA\nB\nC-->D\nE-->F');
    expect(l.nodes, hasLength(6));
    expectNoOverlaps(l);
    expectInside(l);
    expect(box(l, 'A').top, closeTo(box(l, 'B').top, 0.01));
  });

  test('edges end on the outline of their nodes', () {
    final l = lay('graph TD\nA[Start]-->B{Choose}\nB-->C((End))');
    final ab = l.edges[0];
    expect(ab.points.first.y, closeTo(box(l, 'A').bottom, 0.5));
    expect(ab.points.last.y, closeTo(box(l, 'B').top, 0.5));
    // The circle's top is its box's top when approached from straight above.
    final bc = l.edges[1];
    final c = box(l, 'C');
    final dx = bc.points.last.x - c.centerX, dy = bc.points.last.y - c.centerY;
    expect(math.sqrt(dx * dx + dy * dy), closeTo(c.width / 2, 0.5));
  });

  test('long edges bend through every rank they cross', () {
    final l = lay('graph TD\nA-->B-->C-->D\nA-->D');
    final long = l.edges.firstWhere((e) => e.edge.from == 'A' && e.edge.to == 'D');
    expect(long.points.length, 4); // two ends plus two dummy ranks
  });

  test('labels get a midpoint and room between ranks', () {
    final plain = lay('graph TD\nA-->B');
    final labelled = lay('graph TD\nA-->|a much longer label<br>over two lines|B');
    final e = labelled.edges.single;
    expect(e.labelAt, isNotNull);
    expect(e.labelAt!.y, greaterThan(box(labelled, 'A').bottom));
    expect(e.labelAt!.y, lessThan(box(labelled, 'B').top));
    final gapPlain = box(plain, 'B').top - box(plain, 'A').bottom;
    final gapLabelled = box(labelled, 'B').top - box(labelled, 'A').bottom;
    expect(gapLabelled, greaterThan(gapPlain));
    expect(plain.edges.single.labelAt, isNull);
  });

  test('a node is sized for its label', () {
    final l = lay('graph TD\nA[short]\nB[a considerably longer label]');
    expect(box(l, 'B').width, greaterThan(box(l, 'A').width));
  });

  test('ordering removes avoidable crossings', () {
    // Written crossed: A's child listed after B's. A good order uncrosses it.
    final l = lay('graph TD\nA & B --> X\nA-->P\nB-->Q\nP-->R\nQ-->S');
    final p = box(l, 'P'), q = box(l, 'Q'), a = box(l, 'A'), b = box(l, 'B');
    expect((p.centerX < q.centerX), (a.centerX < b.centerX));
  });

  test('crossing count is computed', () {
    final down = [<int>[2, 3], <int>[2, 3], <int>[], <int>[]];
    expect(FlowLayoutEngine.crossingsOf([[0, 1], [2, 3]], down), 1);
    expect(FlowLayoutEngine.crossingsOf([[0, 1], [2]], [[2], [2], []]), 0);
    expect(FlowLayoutEngine.crossingsOf([[0, 1], [3, 2]], [[2], [3], [], []]), 1);
  });

  test('subgraph boxes enclose their members', () {
    final l = lay('graph TD\nsubgraph s [Group]\nA-->B\nend\nB-->C');
    final cluster = l.clusters.single.box;
    for (final id in ['A', 'B']) {
      final b = box(l, id);
      expect(b.left, greaterThan(cluster.left));
      expect(b.right, lessThan(cluster.right));
      expect(b.top, greaterThan(cluster.top));
      expect(b.bottom, lessThan(cluster.bottom));
    }
    expect(cluster.top, greaterThanOrEqualTo(0));
  });

  test('every edge has at least two points and finite coordinates', () {
    final l = lay('graph LR\nA-->B & C\nB-->D\nC-->D\nD-->A\nD-.->E\nE==>F');
    for (final e in l.edges) {
      expect(e.points.length, greaterThanOrEqualTo(2));
      for (final p in e.points) {
        expect(p.x.isFinite && p.y.isFinite, isTrue);
      }
    }
  });

  test('50 nodes with cycles lay out quickly and cleanly', () {
    final random = math.Random(7);
    final lines = ['graph TD'];
    for (var i = 1; i < 50; i++) {
      lines.add('n${random.nextInt(i)}[Step $i] --> n$i');
    }
    for (var i = 0; i < 40; i++) {
      lines.add('n${random.nextInt(50)} --> n${random.nextInt(50)}');
    }
    final graph = MermaidParser.parse(lines.join('\n'));
    final watch = Stopwatch()..start();
    final l = FlowLayoutEngine.layout(graph, measure);
    watch.stop();
    expect(l.nodes, hasLength(50));
    expectNoOverlaps(l);
    expectInside(l);
    // Generous for a slow CI box; it takes a few milliseconds locally.
    expect(watch.elapsedMilliseconds, lessThan(1000));
  });
}
