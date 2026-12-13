import 'dart:math' as math;

import 'package:audiobook_reader/services/diagrams/flow_graph.dart';

/// Measures a label: its width and height in logical pixels. Supplied by the
/// widget, which knows the font; the layout itself never touches Flutter.
typedef LabelMeasure = (double, double) Function(String text);

class DiagramPoint {
  const DiagramPoint(this.x, this.y);
  final double x;
  final double y;

  @override
  String toString() => '(${x.toStringAsFixed(1)}, ${y.toStringAsFixed(1)})';
}

/// An axis-aligned box by its top-left corner.
class DiagramBox {
  const DiagramBox(this.left, this.top, this.width, this.height);
  final double left;
  final double top;
  final double width;
  final double height;

  double get right => left + width;
  double get bottom => top + height;
  double get centerX => left + width / 2;
  double get centerY => top + height / 2;

  bool overlaps(DiagramBox other) =>
      left < other.right && other.left < right && top < other.bottom && other.top < bottom;
}

class NodeLayout {
  const NodeLayout(this.node, this.box);
  final FlowNode node;
  final DiagramBox box;
}

class EdgeLayout {
  const EdgeLayout(this.edge, this.points, {this.labelAt});
  final FlowEdge edge;

  /// From the edge's source to its target, in the source's direction even
  /// when layout had to reverse the edge to break a cycle.
  final List<DiagramPoint> points;

  /// Centre of the label, when the edge has one.
  final DiagramPoint? labelAt;
}

class ClusterLayout {
  const ClusterLayout(this.subgraph, this.box);
  final FlowSubgraph subgraph;
  final DiagramBox box;
}

class FlowLayout {
  const FlowLayout({
    required this.width,
    required this.height,
    required this.nodes,
    required this.edges,
    required this.clusters,
  });

  final double width;
  final double height;
  final List<NodeLayout> nodes;
  final List<EdgeLayout> edges;
  final List<ClusterLayout> clusters;
}

/// Layered ("Sugiyama") layout, the classic way to draw a flowchart:
///
/// 1. break cycles by reversing back edges, so there is a direction to follow;
/// 2. rank each node by the longest path to it, so every edge points onward;
/// 3. split long edges into chains of invisible points, one per rank crossed;
/// 4. order each rank by the barycentre of its neighbours, sweeping down and
///    up, keeping the order with the fewest crossings;
/// 5. place nodes across each rank near their neighbours without overlapping.
///
/// Everything is computed with ranks running down the page and turned at the
/// end for LR, RL and BT, so there is one algorithm rather than four.
class FlowLayoutEngine {
  FlowLayoutEngine._();

  static const padX = 14.0;
  static const padY = 9.0;
  static const nodeGap = 28.0;
  static const dummyGap = 18.0;

  /// The width a long edge takes up as it passes through a rank, so it does
  /// not graze the nodes beside it.
  static const dummySize = 8.0;
  static const rankGap = 44.0;
  static const margin = 12.0;
  static const clusterPad = 12.0;
  static const sweeps = 24;

  static FlowLayout layout(FlowGraph graph, LabelMeasure measure) {
    final horizontal = graph.direction.horizontal;
    final ids = [for (final n in graph.nodes) n.id];
    final index = {for (var i = 0; i < ids.length; i++) ids[i]: i};
    final n = ids.length;

    // Node sizes, then split into "cross" (along a rank) and "main" (from rank
    // to rank) so the rest of the algorithm need not care about direction.
    final sizes = [for (final node in graph.nodes) _nodeSize(node, measure)];
    final cross = <double>[for (final s in sizes) horizontal ? s.$2 : s.$1];
    final main = <double>[for (final s in sizes) horizontal ? s.$1 : s.$2];

    // ── 1. cycles ──
    final links = <(int, int, int)>[]; // (from, to, edge index), self-loops out
    for (var e = 0; e < graph.edges.length; e++) {
      final edge = graph.edges[e];
      final a = index[edge.from], b = index[edge.to];
      if (a == null || b == null || a == b) continue;
      links.add((a, b, e));
    }
    final reversed = _backEdges(n, links);
    final dag = [
      for (var i = 0; i < links.length; i++)
        reversed.contains(i) ? (links[i].$2, links[i].$1, links[i].$3) : links[i],
    ];

    // ── 2. ranks ──
    final rank = _rank(n, dag);
    final rankCount = n == 0 ? 0 : rank.reduce(math.max) + 1;

    // ── 3. long edges become chains through dummy vertices ──
    final layerOf = <int>[...rank];
    final vCross = <double>[...cross];
    final vMain = <double>[...main];
    final chains = <List<int>>[]; // per dag link: the vertices it passes
    final down = List.generate(n, (_) => <int>[]);
    final up = List.generate(n, (_) => <int>[]);
    for (final (a, b, _) in dag) {
      final chain = [a];
      var prev = a;
      for (var r = rank[a] + 1; r < rank[b]; r++) {
        final dummy = layerOf.length;
        layerOf.add(r);
        vCross.add(dummySize);
        vMain.add(0);
        down.add([]);
        up.add([]);
        down[prev].add(dummy);
        up[dummy].add(prev);
        chain.add(dummy);
        prev = dummy;
      }
      down[prev].add(b);
      up[b].add(prev);
      chain.add(b);
      chains.add(chain);
    }
    final vertexCount = layerOf.length;

    // ── 4. ordering ──
    var layers = List.generate(rankCount, (_) => <int>[]);
    for (var v = 0; v < vertexCount; v++) {
      layers[layerOf[v]].add(v);
    }
    layers = _order(layers, down, up);
    layers = _groupClusters(layers, graph, index);

    // ── 5. positions across each rank ──
    final pos = _place(layers, vCross, n, down, up);

    // Main-axis offset of each rank: the tallest member decides its band.
    final labelled = graph.edges.where((e) => e.label != null && e.label!.isNotEmpty);
    var gap = rankGap;
    for (final edge in labelled) {
      final (w, h) = measure(edge.label!);
      gap = math.max(gap, (horizontal ? w : h) + 2 * padY + 16);
    }
    final bandSize = List.filled(rankCount, 0.0);
    for (var v = 0; v < n; v++) {
      bandSize[rank[v]] = math.max(bandSize[rank[v]], vMain[v]);
    }
    final bandStart = List.filled(rankCount, 0.0);
    for (var r = 1; r < rankCount; r++) {
      bandStart[r] = bandStart[r - 1] + bandSize[r - 1] + gap;
    }
    final totalMain = rankCount == 0 ? 0.0 : bandStart.last + bandSize.last;
    double mainCentre(int v) {
      final r = layerOf[v];
      final centre = bandStart[r] + bandSize[r] / 2;
      return graph.direction.reversed ? totalMain - centre : centre;
    }

    DiagramPoint centreOf(int v) =>
        horizontal ? DiagramPoint(mainCentre(v), pos[v]) : DiagramPoint(pos[v], mainCentre(v));

    // ── output, before shifting into view ──
    final boxes = <DiagramBox>[
      for (var v = 0; v < n; v++)
        DiagramBox(
          centreOf(v).x - sizes[v].$1 / 2,
          centreOf(v).y - sizes[v].$2 / 2,
          sizes[v].$1,
          sizes[v].$2,
        ),
    ];

    final edgeLayouts = <EdgeLayout>[];
    final chainOf = <int, (List<int>, bool)>{};
    for (var i = 0; i < links.length; i++) {
      chainOf[links[i].$3] = (chains[i], reversed.contains(i));
    }
    for (var e = 0; e < graph.edges.length; e++) {
      final edge = graph.edges[e];
      final a = index[edge.from], b = index[edge.to];
      if (a == null || b == null) continue;
      List<DiagramPoint> points;
      if (a == b) {
        points = _selfLoop(boxes[a], horizontal);
      } else {
        final (chain, flipped) = chainOf[e]!;
        points = [for (final v in chain) centreOf(v)];
        if (flipped) points = points.reversed.toList();
        points[0] = _clip(graph.nodes[a].shape, boxes[a], points[1], points[0]);
        points[points.length - 1] =
            _clip(graph.nodes[b].shape, boxes[b], points[points.length - 2], points.last);
      }
      final label = edge.label;
      edgeLayouts.add(EdgeLayout(
        edge,
        points,
        labelAt: label == null || label.isEmpty ? null : _midpoint(points),
      ));
    }

    final clusters = <ClusterLayout>[];
    for (final sub in graph.subgraphs) {
      final members = [for (final id in sub.nodeIds) if (index[id] != null) boxes[index[id]!]];
      if (members.isEmpty) continue;
      final titleHeight = sub.title.isEmpty ? 0.0 : measure(sub.title).$2 + 4;
      final left = members.map((b) => b.left).reduce(math.min) - clusterPad;
      final top = members.map((b) => b.top).reduce(math.min) - clusterPad - titleHeight;
      final right = members.map((b) => b.right).reduce(math.max) + clusterPad;
      final bottom = members.map((b) => b.bottom).reduce(math.max) + clusterPad;
      var width = right - left;
      if (sub.title.isNotEmpty) width = math.max(width, measure(sub.title).$1 + 2 * clusterPad);
      clusters.add(ClusterLayout(sub, DiagramBox(left, top, width, bottom - top)));
    }
    // Parents are drawn first so children sit on top of them.
    clusters.sort((a, b) => b.subgraph.nodeIds.length.compareTo(a.subgraph.nodeIds.length));

    // ── shift everything so the top-left is at the margin ──
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    void include(double x0, double y0, double x1, double y1) {
      minX = math.min(minX, x0);
      minY = math.min(minY, y0);
      maxX = math.max(maxX, x1);
      maxY = math.max(maxY, y1);
    }

    for (final b in boxes) {
      include(b.left, b.top, b.right, b.bottom);
    }
    for (final c in clusters) {
      include(c.box.left, c.box.top, c.box.right, c.box.bottom);
    }
    for (final e in edgeLayouts) {
      for (final p in e.points) {
        include(p.x, p.y, p.x, p.y);
      }
      final at = e.labelAt;
      if (at != null) {
        final (w, h) = measure(e.edge.label!);
        include(at.x - w / 2 - 4, at.y - h / 2 - 2, at.x + w / 2 + 4, at.y + h / 2 + 2);
      }
    }
    if (minX == double.infinity) {
      return const FlowLayout(width: 0, height: 0, nodes: [], edges: [], clusters: []);
    }
    final dx = margin - minX, dy = margin - minY;
    DiagramBox shiftBox(DiagramBox b) => DiagramBox(b.left + dx, b.top + dy, b.width, b.height);
    DiagramPoint shift(DiagramPoint p) => DiagramPoint(p.x + dx, p.y + dy);

    return FlowLayout(
      width: maxX - minX + 2 * margin,
      height: maxY - minY + 2 * margin,
      nodes: [for (var v = 0; v < n; v++) NodeLayout(graph.nodes[v], shiftBox(boxes[v]))],
      edges: [
        for (final e in edgeLayouts)
          EdgeLayout(
            e.edge,
            [for (final p in e.points) shift(p)],
            labelAt: e.labelAt == null ? null : shift(e.labelAt!),
          ),
      ],
      clusters: [for (final c in clusters) ClusterLayout(c.subgraph, shiftBox(c.box))],
    );
  }

  /// A node's outer size for its label and shape.
  static (double, double) _nodeSize(FlowNode node, LabelMeasure measure) {
    final (w, h) = measure(node.label);
    switch (node.shape) {
      case NodeShape.circle:
        final d = math.sqrt(w * w + h * h) + 2 * padY;
        return (d, d);
      case NodeShape.decision:
        // A diamond with half-diagonals a and b holds a w×h box when
        // w/2a + h/2b <= 1; a = b = (w + h)/2 + pad satisfies it.
        final side = w + h + 2 * padY;
        return (side, side);
      case NodeShape.stadium:
        final height = h + 2 * padY;
        return (w + 2 * padX + height / 2, height);
      case NodeShape.rect:
      case NodeShape.round:
        return (w + 2 * padX, h + 2 * padY);
    }
  }

  /// Indices into [links] of edges that close a cycle, found by depth-first
  /// search in source order: an edge to a node still on the stack points back.
  static Set<int> _backEdges(int n, List<(int, int, int)> links) {
    final out = List.generate(n, (_) => <int>[]);
    for (var i = 0; i < links.length; i++) {
      out[links[i].$1].add(i);
    }
    final state = List.filled(n, 0); // 0 new, 1 on stack, 2 done
    final back = <int>{};
    for (var root = 0; root < n; root++) {
      if (state[root] != 0) continue;
      // Iterative, so a long chain cannot overflow the stack.
      final stack = <(int, int)>[(root, 0)];
      state[root] = 1;
      while (stack.isNotEmpty) {
        final (v, next) = stack.last;
        if (next >= out[v].length) {
          state[v] = 2;
          stack.removeLast();
          continue;
        }
        stack[stack.length - 1] = (v, next + 1);
        final link = out[v][next];
        final w = links[link].$2;
        if (state[w] == 1) {
          back.add(link);
        } else if (state[w] == 0) {
          state[w] = 1;
          stack.add((w, 0));
        }
      }
    }
    return back;
  }

  /// Longest-path ranking, then each source pulled down next to its nearest
  /// successor so a lone start node does not leave a long edge behind it.
  static List<int> _rank(int n, List<(int, int, int)> dag) {
    final out = List.generate(n, (_) => <int>[]);
    final indegree = List.filled(n, 0);
    for (final (a, b, _) in dag) {
      out[a].add(b);
      indegree[b]++;
    }
    final order = <int>[];
    final queue = [for (var v = 0; v < n; v++) if (indegree[v] == 0) v];
    final remaining = [...indegree];
    for (var i = 0; i < queue.length; i++) {
      final v = queue[i];
      order.add(v);
      for (final w in out[v]) {
        if (--remaining[w] == 0) queue.add(w);
      }
    }
    final rank = List.filled(n, 0);
    for (final v in order) {
      for (final w in out[v]) {
        rank[w] = math.max(rank[w], rank[v] + 1);
      }
    }
    for (final v in order.reversed) {
      if (indegree[v] != 0 || out[v].isEmpty) continue;
      rank[v] = out[v].map((w) => rank[w]).reduce(math.min) - 1;
    }
    final lowest = n == 0 ? 0 : rank.reduce(math.min);
    return [for (final r in rank) r - lowest];
  }

  /// Barycentre ordering. Vertices with no neighbour on the side being
  /// considered keep their current position as their key, so they stay put
  /// rather than all drifting to one end.
  static List<List<int>> _order(List<List<int>> layers, List<List<int>> down, List<List<int>> up) {
    final position = <int, int>{};
    void index(List<List<int>> ls) {
      for (final layer in ls) {
        for (var i = 0; i < layer.length; i++) {
          position[layer[i]] = i;
        }
      }
    }

    var current = [for (final l in layers) [...l]];
    index(current);
    var best = [for (final l in current) [...l]];
    var bestCrossings = _crossings(best, down);

    for (var sweep = 0; sweep < sweeps && bestCrossings > 0; sweep++) {
      final downward = sweep.isEven;
      final range = downward
          ? [for (var r = 1; r < current.length; r++) r]
          : [for (var r = current.length - 2; r >= 0; r--) r];
      for (final r in range) {
        final layer = current[r];
        final key = <int, double>{};
        for (final v in layer) {
          final neighbours = downward ? up[v] : down[v];
          key[v] = neighbours.isEmpty
              ? position[v]!.toDouble()
              : neighbours.map((w) => position[w]!).reduce((a, b) => a + b) / neighbours.length;
        }
        // Stable: equal keys keep their order, which stops oscillation.
        final sorted = [...layer.indexed]
          ..sort((a, b) {
            final c = key[a.$2]!.compareTo(key[b.$2]!);
            return c != 0 ? c : a.$1.compareTo(b.$1);
          });
        current[r] = [for (final (_, v) in sorted) v];
        for (var i = 0; i < current[r].length; i++) {
          position[current[r][i]] = i;
        }
      }
      final crossings = _crossings(current, down);
      if (crossings < bestCrossings) {
        bestCrossings = crossings;
        best = [for (final l in current) [...l]];
      }
    }
    return best;
  }

  /// Edge crossings between adjacent ranks: pairs of edges whose ends are in
  /// opposite orders.
  static int crossingsOf(List<List<int>> layers, List<List<int>> down) => _crossings(layers, down);

  static int _crossings(List<List<int>> layers, List<List<int>> down) {
    var total = 0;
    for (var r = 0; r + 1 < layers.length; r++) {
      final below = {for (var i = 0; i < layers[r + 1].length; i++) layers[r + 1][i]: i};
      final pairs = <(int, int)>[];
      for (var i = 0; i < layers[r].length; i++) {
        for (final w in down[layers[r][i]]) {
          final j = below[w];
          if (j != null) pairs.add((i, j));
        }
      }
      for (var p = 0; p < pairs.length; p++) {
        for (var q = p + 1; q < pairs.length; q++) {
          final (a1, b1) = pairs[p];
          final (a2, b2) = pairs[q];
          if ((a1 - a2) * (b1 - b2) < 0) total++;
        }
      }
    }
    return total;
  }

  /// Within each rank, pull members of the same subgraph together at the
  /// place of the first one, so its box does not have to stretch over
  /// strangers.
  static List<List<int>> _groupClusters(
      List<List<int>> layers, FlowGraph graph, Map<String, int> index) {
    if (graph.subgraphs.isEmpty) return layers;
    // The innermost (smallest) subgraph a node belongs to names its group.
    final group = <int, int>{};
    final bySize = [...graph.subgraphs.indexed]
      ..sort((a, b) => b.$2.nodeIds.length.compareTo(a.$2.nodeIds.length));
    for (final (i, sub) in bySize) {
      for (final id in sub.nodeIds) {
        final v = index[id];
        if (v != null) group[v] = i;
      }
    }
    return [
      for (final layer in layers)
        () {
          final buckets = <Object, List<int>>{};
          for (final v in layer) {
            (buckets[group[v] ?? 'v$v'] ??= []).add(v);
          }
          return [for (final bucket in buckets.values) ...bucket];
        }(),
    ];
  }

  /// Positions along each rank. Starts packed, then repeatedly moves each
  /// vertex towards the mean of its neighbours and settles overlaps by
  /// averaging a left-packed and a right-packed solution — both keep the order
  /// and spacing, so their average does too.
  static List<double> _place(List<List<int>> layers, List<double> size, int realCount,
      List<List<int>> down, List<List<int>> up) {
    final pos = List.filled(size.length, 0.0);
    double gapBetween(int a, int b) =>
        (size[a] + size[b]) / 2 + (a < realCount && b < realCount ? nodeGap : dummyGap);

    for (final layer in layers) {
      var x = 0.0;
      for (var i = 0; i < layer.length; i++) {
        if (i > 0) x += gapBetween(layer[i - 1], layer[i]);
        pos[layer[i]] = x;
      }
    }

    void settle(List<int> layer, List<double> want) {
      final m = layer.length;
      if (m == 0) return;
      final left = [...want];
      for (var i = 1; i < m; i++) {
        left[i] = math.max(left[i], left[i - 1] + gapBetween(layer[i - 1], layer[i]));
      }
      final right = [...want];
      for (var i = m - 2; i >= 0; i--) {
        right[i] = math.min(right[i], right[i + 1] - gapBetween(layer[i], layer[i + 1]));
      }
      for (var i = 0; i < m; i++) {
        pos[layer[i]] = (left[i] + right[i]) / 2;
      }
    }

    for (var pass = 0; pass < 12; pass++) {
      final downward = pass.isEven;
      final both = pass >= 8;
      final range = downward
          ? [for (var r = 0; r < layers.length; r++) r]
          : [for (var r = layers.length - 1; r >= 0; r--) r];
      for (final r in range) {
        final layer = layers[r];
        final want = [
          for (final v in layer)
            () {
              final neighbours = both ? [...up[v], ...down[v]] : (downward ? up[v] : down[v]);
              if (neighbours.isEmpty) return pos[v];
              return neighbours.map((w) => pos[w]).reduce((a, b) => a + b) / neighbours.length;
            }(),
        ];
        settle(layer, want);
      }
    }
    return pos;
  }

  /// Where the segment from [outside] towards the centre of [box] meets the
  /// shape's outline. Falls back to [centre] if the two coincide.
  static DiagramPoint _clip(
      NodeShape shape, DiagramBox box, DiagramPoint outside, DiagramPoint centre) {
    final dx = outside.x - centre.x, dy = outside.y - centre.y;
    if (dx == 0 && dy == 0) return centre;
    final hw = box.width / 2, hh = box.height / 2;
    double t;
    switch (shape) {
      case NodeShape.circle:
        t = hw / math.sqrt(dx * dx + dy * dy);
      case NodeShape.decision:
        t = 1 / (dx.abs() / hw + dy.abs() / hh);
      case NodeShape.rect:
      case NodeShape.round:
      case NodeShape.stadium:
        final tx = dx == 0 ? double.infinity : hw / dx.abs();
        final ty = dy == 0 ? double.infinity : hh / dy.abs();
        t = math.min(tx, ty);
    }
    t = math.min(t, 1);
    return DiagramPoint(centre.x + dx * t, centre.y + dy * t);
  }

  /// A small loop on the side across the flow, where no other edge leaves.
  static List<DiagramPoint> _selfLoop(DiagramBox box, bool horizontal) {
    if (horizontal) {
      final b = box.bottom, x = box.centerX, q = box.width / 4;
      return [
        DiagramPoint(x + q, b),
        DiagramPoint(x + q, b + 22),
        DiagramPoint(x - q, b + 22),
        DiagramPoint(x - q, b),
      ];
    }
    final r = box.right, y = box.centerY, q = box.height / 4;
    return [
      DiagramPoint(r, y - q),
      DiagramPoint(r + 22, y - q),
      DiagramPoint(r + 22, y + q),
      DiagramPoint(r, y + q),
    ];
  }

  /// Half-way along the polyline by length.
  static DiagramPoint _midpoint(List<DiagramPoint> points) {
    var total = 0.0;
    for (var i = 1; i < points.length; i++) {
      total += _distance(points[i - 1], points[i]);
    }
    var remaining = total / 2;
    for (var i = 1; i < points.length; i++) {
      final d = _distance(points[i - 1], points[i]);
      if (d >= remaining && d > 0) {
        final t = remaining / d;
        return DiagramPoint(
          points[i - 1].x + (points[i].x - points[i - 1].x) * t,
          points[i - 1].y + (points[i].y - points[i - 1].y) * t,
        );
      }
      remaining -= d;
    }
    return points.first;
  }

  static double _distance(DiagramPoint a, DiagramPoint b) =>
      math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
}
