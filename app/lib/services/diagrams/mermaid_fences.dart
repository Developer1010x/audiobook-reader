/// A stretch of Markdown, or a finished ```mermaid block taken out of it.
class MarkdownPart {
  const MarkdownPart.markdown(this.text) : isDiagram = false;
  const MarkdownPart.diagram(this.text) : isDiagram = true;

  final String text;
  final bool isDiagram;
}

/// Lifts ```mermaid fences out of Markdown so they can be drawn rather than
/// shown as code.
///
/// Only *closed* fences count. An AI answer arrives a few words at a time, and
/// a half-written diagram would otherwise flash "could not be drawn" on every
/// update until its closing fence arrived; left in the Markdown it shows as a
/// code block until it is complete.
class MermaidFences {
  MermaidFences._();

  static final _open = RegExp(r'^ {0,3}(`{3,}|~{3,})\s*mermaid\b.*$', caseSensitive: false);
  static final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');

  static bool contains(String markdown) => split(markdown).any((p) => p.isDiagram);

  static List<MarkdownPart> split(String markdown) {
    final lines = markdown.split('\n');
    final parts = <MarkdownPart>[];
    final pending = <String>[];

    void flushMarkdown() {
      final text = pending.join('\n');
      if (text.trim().isNotEmpty) parts.add(MarkdownPart.markdown(text));
      pending.clear();
    }

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final fence = _fence.firstMatch(line);
      if (fence == null) {
        pending.add(line);
        i++;
        continue;
      }
      // Any fence: find where it closes, so a ```mermaid example *inside*
      // another code block (say, a Markdown tutorial) stays code.
      final marker = fence.group(1)!;
      final close = _closing(lines, i + 1, marker);
      final isMermaid = _open.hasMatch(line);
      if (close < 0 || !isMermaid) {
        final end = close < 0 ? lines.length : close + 1;
        pending.addAll(lines.sublist(i, end));
        i = end;
        continue;
      }
      flushMarkdown();
      parts.add(MarkdownPart.diagram(lines.sublist(i + 1, close).join('\n')));
      i = close + 1;
    }
    flushMarkdown();
    return parts;
  }

  /// The line closing a fence opened with [marker]: the same character, at
  /// least as many of it, and nothing else. -1 if it never closes.
  static int _closing(List<String> lines, int from, String marker) {
    for (var j = from; j < lines.length; j++) {
      final m = RegExp(r'^ {0,3}(`{3,}|~{3,})\s*$').firstMatch(lines[j]);
      if (m == null) continue;
      final c = m.group(1)!;
      if (c[0] == marker[0] && c.length >= marker.length) return j;
    }
    return -1;
  }
}
