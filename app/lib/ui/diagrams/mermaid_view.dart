import 'dart:math' as math;

import 'package:audiobook_reader/services/diagrams/flow_graph.dart';
import 'package:audiobook_reader/services/diagrams/flow_layout.dart';
import 'package:audiobook_reader/services/diagrams/mermaid_parser.dart';
import 'package:audiobook_reader/ui/brand.dart';
import 'package:flutter/material.dart';

/// A Mermaid flowchart, drawn here rather than by a web view.
///
/// Rendering Mermaid normally means a browser engine and its JavaScript; this
/// app draws the flowchart subset itself, so diagrams work offline on every
/// desktop and nothing is fetched. Anything it cannot draw — another diagram
/// type, a typo — is shown as its source with a short note, never an error
/// screen.
class MermaidView extends StatefulWidget {
  const MermaidView({super.key, required this.source});

  final String source;

  @override
  State<MermaidView> createState() => _MermaidViewState();
}

class _MermaidViewState extends State<MermaidView> {
  FlowGraph? _graph;
  String? _problem;

  // Layout is cached by everything it depends on: the reader rebuilds the page
  // for every spoken sentence and the diagram should not be laid out each time.
  FlowLayout? _layout;
  Object? _layoutKey;

  @override
  void initState() {
    super.initState();
    _parse();
  }

  @override
  void didUpdateWidget(MermaidView old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) _parse();
  }

  void _parse() {
    _layout = null;
    _layoutKey = null;
    try {
      _graph = MermaidParser.parse(widget.source);
      _problem = null;
    } on MermaidException catch (e) {
      _graph = null;
      _problem = e is MermaidUnsupported ? e.message : 'This diagram could not be drawn. $e';
    }
  }

  @override
  Widget build(BuildContext context) {
    final graph = _graph;
    if (graph == null) return MermaidFallback(source: widget.source, note: _problem ?? '');

    final colours = _DiagramColours.of(context);
    final textStyle = DefaultTextStyle.of(context).style.copyWith(
          fontSize: 13.5,
          height: 1.3,
          color: colours.text,
          fontVariations: const [],
          backgroundColor: Colors.transparent,
        );
    final scaler = MediaQuery.textScalerOf(context);
    final key = (textStyle.fontSize, scaler, textStyle.fontFamily);
    if (_layout == null || _layoutKey != key) {
      try {
        _layout = FlowLayoutEngine.layout(graph, (text) {
          final painter = _painter(text, textStyle, scaler);
          final size = (painter.width, painter.height);
          painter.dispose();
          return size;
        });
        _layoutKey = key;
      } catch (e) {
        // Layout is pure arithmetic and should not fail, but a reader's page
        // must never be taken down by a diagram in it.
        return MermaidFallback(source: widget.source, note: 'This diagram could not be drawn.');
      }
    }
    final layout = _layout!;

    final painted = CustomPaint(
      size: Size(layout.width, layout.height),
      painter: _FlowPainter(layout, colours, textStyle, scaler),
    );
    return Semantics(
      label: _describe(graph),
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: layout.width <= constraints.maxWidth
                ? Center(child: painted)
                // Shrinking a wide diagram to fit makes its words unreadable;
                // scrolling sideways keeps them at reading size.
                : Scrollbar(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: painted,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  /// Screen readers get the steps and their connections in words.
  static String _describe(FlowGraph graph) {
    final labels = {for (final n in graph.nodes) n.id: n.label.replaceAll('\n', ' ')};
    final steps = graph.edges
        .where((e) => e.stroke != EdgeStroke.invisible)
        .take(30)
        .map((e) => '${labels[e.from]} to ${labels[e.to]}${e.label == null ? '' : ' (${e.label})'}');
    return 'Flowchart with ${graph.nodes.length} steps. ${steps.join('; ')}';
  }
}

TextPainter _painter(String text, TextStyle style, TextScaler scaler, {double? maxWidth}) =>
    TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout(maxWidth: maxWidth ?? double.infinity);

/// Source shown as code, with a one-line reason above it.
class MermaidFallback extends StatelessWidget {
  const MermaidFallback({super.key, required this.source, required this.note});

  final String source;
  final String note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.schema_outlined, size: 15, color: scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  note,
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                source,
                style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: scheme.onSurface),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Indigo is structure, so nodes and their outlines are indigo; edges are a
/// quieter ink so the boxes read first. Amber is kept for sound and never
/// appears here.
class _DiagramColours {
  const _DiagramColours({
    required this.text,
    required this.nodeFill,
    required this.nodeStroke,
    required this.edge,
    required this.labelFill,
    required this.clusterFill,
    required this.clusterStroke,
    required this.clusterText,
  });

  final Color text;
  final Color nodeFill;
  final Color nodeStroke;
  final Color edge;
  final Color labelFill;
  final Color clusterFill;
  final Color clusterStroke;
  final Color clusterText;

  static _DiagramColours of(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    // Brand indigo is too deep to outline anything on night ink; lifted
    // towards white it keeps its hue and gains contrast.
    final indigo = dark ? Color.lerp(Brand.indigo, Colors.white, 0.45)! : Brand.indigo;
    final ground = scheme.surface;
    return _DiagramColours(
      text: scheme.onSurface,
      nodeFill: Color.alphaBlend(indigo.withValues(alpha: dark ? 0.20 : 0.09), ground),
      nodeStroke: indigo,
      edge: scheme.onSurfaceVariant,
      labelFill: ground,
      clusterFill: Color.alphaBlend(indigo.withValues(alpha: dark ? 0.07 : 0.035), ground),
      clusterStroke: indigo.withValues(alpha: 0.35),
      clusterText: scheme.onSurfaceVariant,
    );
  }
}

class _FlowPainter extends CustomPainter {
  _FlowPainter(this.layout, this.colours, this.style, this.scaler);

  final FlowLayout layout;
  final _DiagramColours colours;
  final TextStyle style;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    for (final cluster in layout.clusters) {
      _cluster(canvas, cluster);
    }
    for (final edge in layout.edges) {
      _edge(canvas, edge);
    }
    for (final node in layout.nodes) {
      _node(canvas, node);
    }
    // Labels last, so a line passing behind one never crosses its words.
    for (final edge in layout.edges) {
      _edgeLabel(canvas, edge);
    }
  }

  void _cluster(Canvas canvas, ClusterLayout cluster) {
    final b = cluster.box;
    final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(b.left, b.top, b.width, b.height), const Radius.circular(10));
    canvas.drawRRect(rect, Paint()..color = colours.clusterFill);
    canvas.drawRRect(
      rect,
      Paint()
        ..color = colours.clusterStroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    final title = cluster.subgraph.title;
    if (title.isEmpty) return;
    final painter = _painter(
      title,
      style.copyWith(color: colours.clusterText, fontWeight: FontWeight.w600, fontSize: (style.fontSize ?? 13) * 0.92),
      scaler,
    );
    painter.paint(canvas, Offset(b.left + FlowLayoutEngine.clusterPad, b.top + 5));
    painter.dispose();
  }

  void _edge(Canvas canvas, EdgeLayout edge) {
    if (edge.edge.stroke == EdgeStroke.invisible || edge.points.length < 2) return;
    final points = [for (final p in edge.points) Offset(p.x, p.y)];
    final paint = Paint()
      ..color = colours.edge
      ..style = PaintingStyle.stroke
      ..strokeWidth = edge.edge.stroke == EdgeStroke.thick ? 2.6 : 1.3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = _smooth(points);
    canvas.drawPath(edge.edge.stroke == EdgeStroke.dotted ? _dashed(path) : path, paint);

    final head = Paint()..color = colours.edge;
    final size = edge.edge.stroke == EdgeStroke.thick ? 10.0 : 8.0;
    if (edge.edge.arrowEnd) _arrow(canvas, points[points.length - 2], points.last, size, head);
    if (edge.edge.arrowStart) _arrow(canvas, points[1], points.first, size, head);
  }

  /// A polyline with its corners rounded. The radius is kept small so the
  /// line stays on the points layout chose for it: those points are what keep
  /// a long edge clear of the nodes it passes.
  static Path _smooth(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length - 1; i++) {
      final corner = points[i];
      final into = points[i - 1] - corner, out = points[i + 1] - corner;
      final r = math.min(14.0, math.min(into.distance, out.distance) / 2);
      final a = into.distance == 0 ? corner : corner + into / into.distance * r;
      final b = out.distance == 0 ? corner : corner + out / out.distance * r;
      path
        ..lineTo(a.dx, a.dy)
        ..quadraticBezierTo(corner.dx, corner.dy, b.dx, b.dy);
    }
    return path..lineTo(points.last.dx, points.last.dy);
  }

  static Path _dashed(Path source) {
    final out = Path();
    for (final metric in source.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 9) {
        out.addPath(metric.extractPath(d, math.min(d + 5, metric.length)), Offset.zero);
      }
    }
    return out;
  }

  static void _arrow(Canvas canvas, Offset from, Offset tip, double size, Paint paint) {
    final angle = math.atan2(tip.dy - from.dy, tip.dx - from.dx);
    Offset at(double a, double r) => tip - Offset(math.cos(a), math.sin(a)) * r;
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(at(angle - 0.42, size).dx, at(angle - 0.42, size).dy)
      ..lineTo(at(angle + 0.42, size).dx, at(angle + 0.42, size).dy)
      ..close();
    canvas.drawPath(path, paint);
  }

  void _edgeLabel(Canvas canvas, EdgeLayout edge) {
    final at = edge.labelAt;
    final label = edge.edge.label;
    if (at == null || label == null || edge.edge.stroke == EdgeStroke.invisible) return;
    final painter = _painter(label, style.copyWith(fontSize: (style.fontSize ?? 13) * 0.92), scaler);
    final rect = Rect.fromCenter(
      center: Offset(at.x, at.y),
      width: painter.width + 8,
      height: painter.height + 4,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(4)),
      Paint()..color = colours.labelFill,
    );
    painter.paint(canvas, Offset(rect.left + 4, rect.top + 2));
    painter.dispose();
  }

  void _node(Canvas canvas, NodeLayout node) {
    final b = node.box;
    final rect = Rect.fromLTWH(b.left, b.top, b.width, b.height);
    final fill = Paint()..color = colours.nodeFill;
    final stroke = Paint()
      ..color = colours.nodeStroke
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    final Path shape;
    switch (node.node.shape) {
      case NodeShape.rect:
        shape = Path()..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(3)));
      case NodeShape.round:
        shape = Path()..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(10)));
      case NodeShape.stadium:
        shape = Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)));
      case NodeShape.circle:
        shape = Path()..addOval(rect);
      case NodeShape.decision:
        shape = Path()
          ..moveTo(rect.center.dx, rect.top)
          ..lineTo(rect.right, rect.center.dy)
          ..lineTo(rect.center.dx, rect.bottom)
          ..lineTo(rect.left, rect.center.dy)
          ..close();
    }
    canvas
      ..drawPath(shape, fill)
      ..drawPath(shape, stroke);

    final painter = _painter(node.node.label, style, scaler);
    painter.paint(canvas, rect.center - Offset(painter.width / 2, painter.height / 2));
    painter.dispose();
  }

  // A rebuild means the theme, the text or the source may have changed, and a
  // diagram is a few dozen shapes: repainting is cheaper than comparing.
  @override
  bool shouldRepaint(_FlowPainter old) => true;
}
