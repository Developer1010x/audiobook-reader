part of 'text_document.dart';

// Office files: Word (.docx), PowerPoint (.pptx) and their OpenDocument twins
// (.odt, .odp). All four are a zip of XML, so they are read the same way as
// EPUB — straight from the archive, no converter, nothing leaves the machine.
//
// Like the EPUB parser these run on whichever isolate `_parse` chose, so they
// stay pure: top-level, plain bytes in, a TextDocument out.

const _relNs =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

/// One paragraph-level unit of a document before it is paginated.
typedef _Block = ({String text, int? heading, bool listItem});

/// Elements by local name, whatever prefix the producer bound the namespace
/// to. Word always writes `w:`, but nothing requires it to.
Iterable<XmlElement> _all(XmlNode node, String local) =>
    node.findAllElements(local, namespaceUri: '*');

XmlElement? _child(XmlNode? node, String local) =>
    node?.findElements(local, namespaceUri: '*').firstOrNull;

String? _attr(XmlElement? element, String local) =>
    element?.getAttribute(local, namespaceUri: '*');

/// A reader over the zip's text entries, by archive path.
String? Function(String path) _zipText(Uint8List bytes, String kind) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    // A password-protected Office file is not a zip at all, and that is the
    // likeliest way to land here.
    throw FormatException('Not a readable $kind file. Is it password-protected?');
  }
  final byName = {
    for (final entry in archive.files)
      if (entry.isFile) entry.name.replaceAll('\\', '/'): entry,
  };
  return (path) {
    final entry = byName[path] ?? byName[Uri.decodeFull(path)];
    if (entry == null) return null;
    return utf8.decode(entry.readBytes() ?? [], allowMalformed: true);
  };
}

/// An OOXML part's relationships: id -> (archive path, relationship type).
///
/// Targets are relative to the part's own folder, so `../notesSlides/x.xml`
/// from a slide resolves against `ppt/slides/`.
Map<String, ({String path, String type})> _rels(
  String? Function(String) read,
  String part,
) {
  final dir = p.posix.dirname(part);
  final xml = read(p.posix.join(dir, '_rels', '${p.posix.basename(part)}.rels'));
  if (xml == null) return const {};
  final out = <String, ({String path, String type})>{};
  for (final rel in _all(XmlDocument.parse(xml), 'Relationship')) {
    final id = rel.getAttribute('Id');
    final target = rel.getAttribute('Target');
    if (id == null || target == null) continue;
    if (rel.getAttribute('TargetMode') == 'External') continue;
    out[id] = (
      path: target.startsWith('/')
          ? target.substring(1)
          : p.posix.normalize(p.posix.join(dir == '.' ? '' : dir, target)),
      type: rel.getAttribute('Type') ?? '',
    );
  }
  return out;
}

/// Blocks to text. Consecutive list items stay one paragraph, so pagination
/// never splits a short list across two pages.
String _joinBlocks(List<_Block> blocks) {
  final out = StringBuffer();
  for (var i = 0; i < blocks.length; i++) {
    if (i > 0) {
      out.write(blocks[i].listItem && blocks[i - 1].listItem ? '\n' : '\n\n');
    }
    out.write(blocks[i].text);
  }
  return out.toString();
}

/// Split a flowed document into chapters at its top heading level, then
/// paginate each — the same shape an EPUB's spine produces.
TextDocument _sectioned(List<_Block> blocks, String kind) {
  // A document's Title (level 0) usually appears once, at the top; chapters
  // are the highest real heading level under it.
  final levels = blocks.map((b) => b.heading).nonNulls;
  final real = levels.where((l) => l > 0);
  final chapterLevel = real.isEmpty
      ? (levels.isEmpty ? null : 0)
      : real.reduce((a, b) => a < b ? a : b);

  final pages = <TextPage>[];
  final chapters = <TextChapter>[];
  var section = <_Block>[];

  void flush() {
    final text = _joinBlocks(section).trim();
    section = [];
    if (text.isEmpty) return;
    pages.addAll(TextDocument._paginate(text, startNumber: pages.length + 1));
  }

  for (final block in blocks) {
    final level = block.heading;
    // A Title above real headings is the document's name, not a chapter: it
    // stays with whatever introduction follows it.
    final starts = level != null &&
        chapterLevel != null &&
        (level == 0 ? chapterLevel == 0 : level <= chapterLevel);
    if (starts) {
      flush();
      chapters.add(TextChapter(title: block.text, firstPage: pages.length + 1));
    }
    section.add(block);
  }
  flush();

  if (pages.isEmpty) {
    throw FormatException('This $kind file contains no readable text.');
  }
  // A heading with nothing after it at the very end points past the last page.
  return TextDocument(
    pages: pages,
    chapters: [
      for (final c in chapters)
        if (c.firstPage <= pages.length) c,
    ],
  );
}

// ── docx ──

TextDocument _parseDocx(Uint8List bytes) {
  final read = _zipText(bytes, 'Word');
  final main = _rels(read, '_rels/.rels')
          .values
          .where((r) => r.type.endsWith('/officeDocument'))
          .firstOrNull
          ?.path ??
      'word/document.xml';
  final xml = read(main);
  if (xml == null) throw const FormatException('Not a valid Word document.');

  final rels = _rels(read, main);
  String? part(String type) =>
      rels.values.where((r) => r.type.endsWith('/$type')).firstOrNull?.path;

  final styles = _docxStyles(read(part('styles') ?? 'word/styles.xml'));
  final bulletOf = _docxNumbering(read(part('numbering') ?? 'word/numbering.xml'));

  final blocks = <_Block>[];
  // Numbered lists count per list and level; a new item at one level restarts
  // the count of every deeper one, which is how "1. a. b. 2. a." works.
  final counters = <String, List<int>>{};

  void paragraph(XmlElement para) {
    final text = _docxRunText(para).trim();
    if (text.isEmpty) return;
    final props = _child(para, 'pPr');
    final style = _attr(_child(props, 'pStyle'), 'val');
    final outline = int.tryParse(_attr(_child(props, 'outlineLvl'), 'val') ?? '');
    final heading =
        styles.headings[style] ?? (outline == null ? null : outline + 1);

    // The paragraph's own numbering wins; otherwise its style's ("List
    // Bullet" carries its numbering in the style, not on each paragraph).
    final numPr = _child(props, 'numPr');
    final fromStyle = styles.lists[style];
    final numId = _attr(_child(numPr, 'numId'), 'val') ?? fromStyle?.numId;
    if (heading == null && numId != null && numId != '0') {
      final level =
          int.tryParse(_attr(_child(numPr, 'ilvl'), 'val') ?? '') ??
              fromStyle?.level ??
              0;
      final indent = '  ' * level;
      if (bulletOf(numId, level)) {
        blocks.add((text: '$indent• $text', heading: null, listItem: true));
      } else {
        final count = counters.putIfAbsent(numId, () => List.filled(9, 0));
        final at = level.clamp(0, 8);
        count[at]++;
        for (var deeper = at + 1; deeper < 9; deeper++) {
          count[deeper] = 0;
        }
        blocks.add((text: '$indent${count[at]}. $text', heading: null, listItem: true));
      }
      return;
    }
    blocks.add((text: text, heading: heading, listItem: false));
  }

  void walk(XmlElement container) {
    for (final element in container.childElements) {
      switch (element.localName) {
        case 'p':
          paragraph(element);
        case 'tbl':
          final table = _tableText(element, 'tr', 'tc', _docxRunText);
          if (table.isNotEmpty) {
            blocks.add((text: table, heading: null, listItem: false));
          }
        // Content controls and custom XML wrap ordinary paragraphs.
        case 'sdt':
          final content = _child(element, 'sdtContent');
          if (content != null) walk(content);
        case 'customXml' || 'smartTag':
          walk(element);
      }
    }
  }

  final body = _child(XmlDocument.parse(xml).rootElement, 'body');
  if (body == null) throw const FormatException('Word document has no body.');
  walk(body);
  return _sectioned(blocks, 'Word');
}

/// A paragraph's visible text. Walks runs rather than all descendants: a
/// paragraph's properties hold `w:tab` elements too, as tab *stops*, and
/// deleted text sits in `w:delText`, which must not be read.
String _docxRunText(XmlElement para) {
  final out = StringBuffer();
  for (final run in _all(para, 'r')) {
    for (final part in run.childElements) {
      switch (part.localName) {
        case 't':
          out.write(part.innerText);
        case 'tab':
          out.write('\t');
        case 'br' || 'cr':
          out.write('\n');
      }
    }
  }
  return out.toString();
}

/// What paragraph styles mean: style id -> heading level (0 for Title), and
/// style id -> the list it numbers into.
///
/// Ids are localised ("Überschrift1" in a German Word), so the style's English
/// *name* and outline level are trusted over the id.
({
  Map<String?, int> headings,
  Map<String?, ({String numId, int level})> lists,
}) _docxStyles(String? xml) {
  final headings = <String?, int>{
    'Title': 0,
    for (var i = 1; i <= 9; i++) 'Heading$i': i,
  };
  final lists = <String?, ({String numId, int level})>{};
  if (xml != null) {
    for (final style in _all(XmlDocument.parse(xml), 'style')) {
      final id = _attr(style, 'styleId');
      if (id == null) continue;
      final name = (_attr(_child(style, 'name'), 'val') ?? '').toLowerCase();
      final props = _child(style, 'pPr');
      final outline = int.tryParse(_attr(_child(props, 'outlineLvl'), 'val') ?? '');
      final match = RegExp(r'^heading (\d)$').firstMatch(name);
      if (name == 'title') {
        headings[id] = 0;
      } else if (match != null) {
        headings[id] = int.parse(match.group(1)!);
      } else if (outline != null && outline < 9) {
        headings[id] = outline + 1;
      }
      final numPr = _child(props, 'numPr');
      final numId = _attr(_child(numPr, 'numId'), 'val');
      if (numId != null) {
        lists[id] = (
          numId: numId,
          level: int.tryParse(_attr(_child(numPr, 'ilvl'), 'val') ?? '') ?? 0,
        );
      }
    }
  }
  return (headings: headings, lists: lists);
}

/// Whether list [numId] at a level is bulleted (rather than numbered).
bool Function(String numId, int level) _docxNumbering(String? xml) {
  if (xml == null) return (_, _) => true;
  final doc = XmlDocument.parse(xml);
  final formats = <String, String>{}; // abstractId:level -> numFmt
  for (final abstract in _all(doc, 'abstractNum')) {
    final id = _attr(abstract, 'abstractNumId');
    for (final level in _all(abstract, 'lvl')) {
      final fmt = _attr(_child(level, 'numFmt'), 'val');
      if (id != null && fmt != null) formats['$id:${_attr(level, 'ilvl')}'] = fmt;
    }
  }
  final abstractOf = <String, String>{};
  for (final num in _all(doc, 'num')) {
    final id = _attr(num, 'numId');
    final abstract = _attr(_child(num, 'abstractNumId'), 'val');
    if (id != null && abstract != null) abstractOf[id] = abstract;
  }
  return (numId, level) {
    final fmt = formats['${abstractOf[numId]}:$level'];
    return fmt == null || fmt == 'bullet' || fmt == 'none';
  };
}

/// A table as text: one row per line, cells separated by " | ". Read aloud
/// that is row by row, which is how a person would read a table out.
String _tableText(
  XmlElement table,
  String rowName,
  String cellName,
  String Function(XmlElement para) paraText,
) {
  final rows = <String>[];
  for (final row in _all(table, rowName)) {
    final cells = [
      for (final cell in row.childElements.where((c) => c.localName == cellName))
        _all(cell, 'p')
            .map(paraText)
            .map((t) => t.trim())
            .where((t) => t.isNotEmpty)
            .join(' '),
    ];
    if (cells.any((c) => c.isNotEmpty)) rows.add(cells.join(' | '));
  }
  return rows.join('\n');
}

// ── pptx ──

TextDocument _parsePptx(Uint8List bytes) {
  final read = _zipText(bytes, 'PowerPoint');
  const main = 'ppt/presentation.xml';
  final xml = read(main);
  if (xml == null) throw const FormatException('Not a valid PowerPoint file.');

  // The slide id list is the presentation order. Slide file names are not:
  // slide7.xml is wherever it was dragged to, not the seventh slide.
  final rels = _rels(read, main);
  final slidePaths = [
    for (final id in _all(XmlDocument.parse(xml), 'sldId'))
      ?rels[id.getAttribute('id', namespaceUri: _relNs)]?.path,
  ];

  final pages = <TextPage>[];
  final chapters = <TextChapter>[];
  for (final path in slidePaths) {
    final slideXml = read(path);
    if (slideXml == null) continue;
    final slide = XmlDocument.parse(slideXml);
    // Hidden slides are skipped in a slideshow, so they are skipped here.
    if (slide.rootElement.getAttribute('show') == '0') continue;

    final (title, body) = _pptxSlideText(slide);
    final notesPath = _rels(read, path)
        .values
        .where((r) => r.type.endsWith('/notesSlide'))
        .firstOrNull
        ?.path;
    final notesXml = notesPath == null ? null : read(notesPath);

    final number = pages.length + 1;
    pages.add(_slidePage(
      number,
      title,
      body,
      notesXml == null ? null : _pptxNotes(XmlDocument.parse(notesXml)),
    ));
    if (title != null) chapters.add(TextChapter(title: title, firstPage: number));
  }

  if (pages.isEmpty) throw const FormatException('This presentation has no slides.');
  return TextDocument(pages: pages, chapters: chapters, isSlides: true);
}

TextPage _slidePage(int number, String? title, String body, String? notes) {
  final text = [?title, if (body.isNotEmpty) body].join('\n\n');
  return TextPage(
    number: number,
    text: text,
    title: title,
    notes: (notes == null || notes.trim().isEmpty) ? null : notes.trim(),
  );
}

const _pptxSkip = {'dt', 'ftr', 'hdr', 'sldNum', 'sldImg'};

/// A slide's title and its body in reading order.
///
/// Shapes are stored in z-order (what was drawn last sits on top), which is
/// not reading order. When every text shape has a position, top-to-bottom
/// then left-to-right is the better guess; placeholders that inherit their
/// position from the layout have none, and then file order is all there is.
(String?, String) _pptxSlideText(XmlDocument slide) {
  String? title;
  final items = <({String text, int? y, int? x})>[];

  for (final shape in slide.descendants.whereType<XmlElement>()) {
    final kind = shape.localName;
    if (kind != 'sp' && kind != 'graphicFrame') continue;

    final ph = _all(shape, 'ph').firstOrNull;
    final type = ph?.getAttribute('type');
    if (_pptxSkip.contains(type)) continue;

    final off = kind == 'sp'
        ? _child(_child(_child(shape, 'spPr'), 'xfrm'), 'off')
        : _child(_child(shape, 'xfrm'), 'off');
    final y = int.tryParse(off?.getAttribute('y') ?? '');
    final x = int.tryParse(off?.getAttribute('x') ?? '');

    if (kind == 'graphicFrame') {
      final table = _all(shape, 'tbl').firstOrNull;
      if (table == null) continue;
      final text = _tableText(table, 'tr', 'tc', _drawingParaText);
      if (text.isNotEmpty) items.add((text: text, y: y, x: x));
      continue;
    }

    final body = _child(shape, 'txBody');
    if (body == null) continue;

    if (type == 'title' || type == 'ctrTitle') {
      final text = _all(body, 'p')
          .map(_drawingParaText)
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty)
          .join(' ');
      if (text.isNotEmpty) title ??= text;
      continue;
    }

    // Body and content placeholders are bulleted by the slide master; free
    // text boxes only when the paragraph says so itself.
    final placeholderBullets =
        ph != null && (type == null || type == 'body' || type == 'obj');
    final lines = <String>[];
    for (final para in body.childElements.where((e) => e.localName == 'p')) {
      final text = _drawingParaText(para).trim();
      if (text.isEmpty) continue;
      final props = _child(para, 'pPr');
      final level = int.tryParse(props?.getAttribute('lvl') ?? '') ?? 0;
      final bulleted = _child(props, 'buNone') == null &&
          (placeholderBullets ||
              _child(props, 'buChar') != null ||
              _child(props, 'buAutoNum') != null);
      lines.add(bulleted ? '${'  ' * level}• $text' : text);
    }
    if (lines.isNotEmpty) items.add((text: lines.join('\n'), y: y, x: x));
  }

  if (items.every((i) => i.y != null && i.x != null)) {
    // List.sort is not stable; the index tie-break keeps equal positions in
    // file order.
    final indexed = items.indexed.toList()
      ..sort((a, b) {
        final byY = a.$2.y!.compareTo(b.$2.y!);
        if (byY != 0) return byY;
        final byX = a.$2.x!.compareTo(b.$2.x!);
        return byX != 0 ? byX : a.$1.compareTo(b.$1);
      });
    return (title, indexed.map((e) => e.$2.text).join('\n'));
  }
  return (title, items.map((i) => i.text).join('\n'));
}

/// A DrawingML paragraph's text (`a:p`): runs, fields and line breaks.
String _drawingParaText(XmlElement para) {
  final out = StringBuffer();
  for (final part in para.descendants.whereType<XmlElement>()) {
    switch (part.localName) {
      case 't':
        out.write(part.innerText);
      case 'br':
        out.write('\n');
    }
  }
  return out.toString();
}

/// The speaker notes: the notes page's body placeholder. The rest of that page
/// is a thumbnail of the slide and a slide number.
String? _pptxNotes(XmlDocument notes) {
  for (final shape in _all(notes, 'sp')) {
    if (_all(shape, 'ph').firstOrNull?.getAttribute('type') != 'body') continue;
    final body = _child(shape, 'txBody');
    if (body == null) continue;
    return _all(body, 'p')
        .map(_drawingParaText)
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .join('\n');
  }
  return null;
}

// ── OpenDocument (odt, odp) ──

/// An OpenDocument paragraph's text. Spaces are collapsed in ODF, so runs of
/// them are written as `<text:s text:c="3"/>`; footnote bodies are left out —
/// read inline they interrupt the sentence they are attached to.
String _odfText(XmlElement element) {
  final out = StringBuffer();
  void walk(XmlNode node) {
    for (final child in node.children) {
      if (child is XmlText) {
        out.write(child.value);
      } else if (child is XmlElement) {
        switch (child.localName) {
          case 's':
            out.write(' ' * (int.tryParse(_attr(child, 'c') ?? '') ?? 1));
          case 'tab':
            out.write('\t');
          case 'line-break':
            out.write('\n');
          case 'note' || 'annotation' || 'bookmark-ref':
            break;
          default:
            walk(child);
        }
      }
    }
  }

  walk(element);
  return out.toString();
}

/// Paragraph blocks from an ODF text container: headings, paragraphs, lists
/// and tables, in document order.
void _odfBlocks(XmlElement container, List<_Block> out, {int depth = 0}) {
  for (final element in container.childElements) {
    switch (element.localName) {
      case 'h':
        final text = _odfText(element).trim();
        if (text.isNotEmpty) {
          final level = int.tryParse(_attr(element, 'outline-level') ?? '') ?? 1;
          out.add((text: text, heading: level, listItem: false));
        }
      case 'p':
        final text = _odfText(element).trim();
        if (text.isNotEmpty) out.add((text: text, heading: null, listItem: false));
      case 'list':
        for (final item in element.childElements) {
          if (item.localName != 'list-item' && item.localName != 'list-header') {
            continue;
          }
          final inner = <_Block>[];
          _odfBlocks(item, inner, depth: depth + 1);
          for (final block in inner) {
            out.add(block.listItem
                ? block
                : (
                    text: '${'  ' * depth}• ${block.text}',
                    heading: null,
                    listItem: true,
                  ));
          }
        }
      case 'table':
        final text = _tableText(element, 'table-row', 'table-cell', _odfText);
        if (text.isNotEmpty) out.add((text: text, heading: null, listItem: false));
      case 'section' || 'text-box':
        _odfBlocks(element, out, depth: depth);
    }
  }
}

XmlDocument _odfContent(Uint8List bytes, String kind) {
  final xml = _zipText(bytes, kind)('content.xml');
  if (xml == null) throw FormatException('Not a valid $kind file.');
  return XmlDocument.parse(xml);
}

TextDocument _parseOdt(Uint8List bytes) {
  final text = _all(_odfContent(bytes, 'OpenDocument text'), 'text').where(
    (e) => e.parentElement?.localName == 'body',
  );
  final blocks = <_Block>[];
  for (final container in text) {
    _odfBlocks(container, blocks);
  }
  return _sectioned(blocks, 'OpenDocument text');
}

TextDocument _parseOdp(Uint8List bytes) {
  final doc = _odfContent(bytes, 'OpenDocument presentation');
  final pages = <TextPage>[];
  final chapters = <TextChapter>[];

  for (final slide in _all(doc, 'page')) {
    if (slide.parentElement?.localName != 'presentation') continue;
    String? title;
    final body = <String>[];
    String? notes;

    for (final frame in slide.childElements.expand(_odpFrames)) {
      final role = _attr(frame, 'class');
      if (const {'page-number', 'footer', 'date-time', 'header'}.contains(role)) {
        continue;
      }
      final blocks = <_Block>[];
      _odfBlocks(_child(frame, 'text-box') ?? frame, blocks);
      if (blocks.isEmpty) continue;
      if (role == 'title' && title == null) {
        title = blocks.map((b) => b.text).join(' ');
      } else {
        body.add(blocks.map((b) => b.text).join('\n'));
      }
    }

    final notesPage = _child(slide, 'notes');
    if (notesPage != null) {
      final blocks = <_Block>[];
      for (final frame in notesPage.childElements.expand(_odpFrames)) {
        if (_attr(frame, 'class') != 'notes') continue;
        _odfBlocks(_child(frame, 'text-box') ?? frame, blocks);
      }
      notes = blocks.map((b) => b.text).join('\n');
    }

    final number = pages.length + 1;
    pages.add(_slidePage(number, title, body.join('\n'), notes));
    if (title != null) chapters.add(TextChapter(title: title, firstPage: number));
  }

  if (pages.isEmpty) throw const FormatException('This presentation has no slides.');
  return TextDocument(pages: pages, chapters: chapters, isSlides: true);
}

/// Text-bearing shapes on a slide, looking inside groups. Notes are their own
/// page and are read separately.
Iterable<XmlElement> _odpFrames(XmlElement element) sync* {
  switch (element.localName) {
    case 'frame' || 'custom-shape':
      yield element;
    case 'g':
      yield* element.childElements.expand(_odpFrames);
  }
}
