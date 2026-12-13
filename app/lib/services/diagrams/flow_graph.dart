/// A flowchart as Mermaid describes it: nodes, edges between them, and
/// optional named groups.
///
/// Plain data with no Flutter in it, so parsing and layout can be tested
/// without a widget tree and could run off the UI thread if a diagram ever got
/// big enough to need it.
library;

enum FlowDirection {
  topDown,
  bottomUp,
  leftRight,
  rightLeft;

  /// Ranks run across the page rather than down it.
  bool get horizontal => this == leftRight || this == rightLeft;

  /// Ranks are laid out in reverse along their axis.
  bool get reversed => this == bottomUp || this == rightLeft;
}

enum NodeShape { rect, round, stadium, circle, decision }

enum EdgeStroke { solid, dotted, thick, invisible }

class FlowNode {
  const FlowNode({required this.id, required this.label, this.shape = NodeShape.rect});

  final String id;
  final String label;
  final NodeShape shape;
}

class FlowEdge {
  const FlowEdge({
    required this.from,
    required this.to,
    this.label,
    this.stroke = EdgeStroke.solid,
    this.arrowEnd = true,
    this.arrowStart = false,
  });

  final String from;
  final String to;
  final String? label;
  final EdgeStroke stroke;
  final bool arrowEnd;
  final bool arrowStart;
}

class FlowSubgraph {
  const FlowSubgraph({required this.id, required this.title, required this.nodeIds});

  final String id;
  final String title;

  /// Every node inside, nested subgraphs' nodes included, so a parent's box
  /// encloses its children's.
  final List<String> nodeIds;
}

class FlowGraph {
  const FlowGraph({
    required this.direction,
    required this.nodes,
    required this.edges,
    this.subgraphs = const [],
  });

  final FlowDirection direction;

  /// In the order they were first mentioned, which is the order a reader of
  /// the source expects to see them in.
  final List<FlowNode> nodes;
  final List<FlowEdge> edges;
  final List<FlowSubgraph> subgraphs;
}
