import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:audiobook_reader/models/book.dart';
import 'package:audiobook_reader/services/document/text_document.dart';
import 'package:flutter_test/flutter_test.dart';

const _p = 'http://schemas.openxmlformats.org/presentationml/2006/main';
const _a = 'http://schemas.openxmlformats.org/drawingml/2006/main';
const _r = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
const _relType = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

File _zip(Directory dir, String name, Map<String, String> entries) {
  final archive = Archive();
  entries.forEach((path, content) {
    final bytes = utf8.encode(content);
    archive.add(ArchiveFile(path, bytes.length, bytes));
  });
  return File('${dir.path}/$name')..writeAsBytesSync(ZipEncoder().encode(archive));
}

Book _book(File file) => Book(
      file: file,
      title: 'test',
      ext: file.path.split('.').last,
      sizeBytes: file.lengthSync(),
    );

String _rels(List<(String id, String type, String target)> rels) => '''
<?xml version="1.0"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
${rels.map((r) => '<Relationship Id="${r.$1}" Type="$_relType/${r.$2}" Target="${r.$3}"/>').join('\n')}
</Relationships>''';

/// A text shape. [ph] is the placeholder type ('' for a content placeholder
/// with no type, null for a free text box).
String _shape(List<String> paras, {String? ph, (int, int)? at, List<int>? levels}) {
  final placeholder = ph == null
      ? ''
      : ph.isEmpty
          ? '<p:ph idx="1"/>'
          : '<p:ph type="$ph"/>';
  final xfrm = at == null
      ? '<p:spPr/>'
      : '<p:spPr><a:xfrm><a:off x="${at.$1}" y="${at.$2}"/><a:ext cx="10" cy="10"/></a:xfrm></p:spPr>';
  final body = [
    for (var i = 0; i < paras.length; i++)
      '<a:p>${levels == null ? '' : '<a:pPr lvl="${levels[i]}"/>'}'
          '<a:r><a:rPr lang="en-GB"/><a:t>${paras[i]}</a:t></a:r></a:p>',
  ].join();
  return '<p:sp><p:nvSpPr><p:cNvPr id="2" name="s"/><p:cNvSpPr/>'
      '<p:nvPr>$placeholder</p:nvPr></p:nvSpPr>$xfrm'
      '<p:txBody><a:bodyPr/>$body</p:txBody></p:sp>';
}

String _slide(List<String> shapes, {bool hidden = false}) => '''
<?xml version="1.0"?>
<p:sld xmlns:p="$_p" xmlns:a="$_a" xmlns:r="$_r"${hidden ? ' show="0"' : ''}>
<p:cSld><p:spTree><p:nvGrpSpPr/><p:grpSpPr/>${shapes.join()}</p:spTree></p:cSld>
</p:sld>''';

/// A deck whose presentation order deliberately differs from the file names.
File _pptx(Directory dir) => _zip(dir, 'deck.pptx', {
      'ppt/presentation.xml': '''
<?xml version="1.0"?>
<p:presentation xmlns:p="$_p" xmlns:r="$_r">
<p:sldIdLst>
  <p:sldId id="256" r:id="rId3"/>
  <p:sldId id="257" r:id="rId2"/>
  <p:sldId id="258" r:id="rId4"/>
  <p:sldId id="259" r:id="rId5"/>
</p:sldIdLst></p:presentation>''',
      'ppt/_rels/presentation.xml.rels': _rels([
        ('rId1', 'slideMaster', 'slideMasters/slideMaster1.xml'),
        ('rId2', 'slide', 'slides/slide1.xml'),
        ('rId3', 'slide', 'slides/slide2.xml'),
        ('rId4', 'slide', 'slides/slide3.xml'),
        ('rId5', 'slide', 'slides/slide4.xml'),
      ]),
      // First in the show, though named slide2.
      'ppt/slides/slide2.xml': _slide([
        _shape(['Photosynthesis'], ph: 'ctrTitle'),
        _shape(['How plants make food'], ph: 'subTitle'),
        _shape(['3'], ph: 'sldNum'),
      ]),
      'ppt/slides/_rels/slide2.xml.rels': _rels([
        ('rId1', 'slideLayout', '../slideLayouts/slideLayout1.xml'),
      ]),
      // Second: body drawn before the title in z-order, with positions, and
      // a nested bullet.
      'ppt/slides/slide1.xml': _slide([
        _shape(['Light is absorbed', 'By chlorophyll', 'Sugar is made'],
            ph: '', at: (100, 2000), levels: [0, 1, 0]),
        _shape(['The two stages'], ph: 'title', at: (100, 300)),
        _shape(['Source: textbook'], at: (100, 9000)),
      ]),
      'ppt/slides/_rels/slide1.xml.rels': _rels([
        ('rId1', 'slideLayout', '../slideLayouts/slideLayout2.xml'),
        ('rId2', 'notesSlide', '../notesSlides/notesSlide1.xml'),
      ]),
      'ppt/notesSlides/notesSlide1.xml': _slide([
        _shape([''], ph: 'sldImg'),
        _shape(['Stress that light comes first.', 'Ask about night time.'],
            ph: 'body'),
        _shape(['2'], ph: 'sldNum'),
      ]),
      // Hidden: not part of the show.
      'ppt/slides/slide3.xml': _slide([_shape(['Backup slide'], ph: 'title')],
          hidden: true),
      // No title at all.
      'ppt/slides/slide4.xml': _slide([_shape(['Questions?'])]),
    });

String _wPara(String text, {String? style, (int, int)? list}) {
  final props = [
    if (style != null) '<w:pStyle w:val="$style"/>',
    if (list != null)
      '<w:numPr><w:ilvl w:val="${list.$2}"/><w:numId w:val="${list.$1}"/></w:numPr>',
  ].join();
  return '<w:p><w:pPr>$props<w:tabs><w:tab w:val="left" w:pos="720"/></w:tabs></w:pPr>'
      '<w:r><w:t xml:space="preserve">$text</w:t></w:r></w:p>';
}

File _docx(Directory dir, List<String> body) => _zip(dir, 'notes.docx', {
      '_rels/.rels': _rels([('rId1', 'officeDocument', 'word/document.xml')]),
      'word/document.xml': '''
<?xml version="1.0"?>
<w:document xmlns:w="$_w"><w:body>${body.join()}<w:sectPr/></w:body></w:document>''',
      'word/_rels/document.xml.rels': _rels([
        ('rId1', 'styles', 'styles.xml'),
        ('rId2', 'numbering', 'numbering.xml'),
      ]),
      // Localised style ids: only the names say these are headings.
      'word/styles.xml': '''
<?xml version="1.0"?>
<w:styles xmlns:w="$_w">
  <w:style w:type="paragraph" w:styleId="Titel"><w:name w:val="Title"/></w:style>
  <w:style w:type="paragraph" w:styleId="berschrift1"><w:name w:val="heading 1"/></w:style>
  <w:style w:type="paragraph" w:styleId="berschrift2"><w:name w:val="heading 2"/></w:style>
  <w:style w:type="paragraph" w:styleId="ListBullet"><w:name w:val="List Bullet"/><w:pPr><w:numPr><w:numId w:val="5"/></w:numPr></w:pPr></w:style>
</w:styles>''',
      'word/numbering.xml': '''
<?xml version="1.0"?>
<w:numbering xmlns:w="$_w">
  <w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:numFmt w:val="bullet"/></w:lvl></w:abstractNum>
  <w:abstractNum w:abstractNumId="1">
    <w:lvl w:ilvl="0"><w:numFmt w:val="decimal"/></w:lvl>
    <w:lvl w:ilvl="1"><w:numFmt w:val="lowerLetter"/></w:lvl>
  </w:abstractNum>
  <w:num w:numId="5"><w:abstractNumId w:val="0"/></w:num>
  <w:num w:numId="6"><w:abstractNumId w:val="1"/></w:num>
</w:numbering>''',
    });

const _odfNs = 'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
    'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" '
    'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" '
    'xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" '
    'xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0"';

File _odf(Directory dir, String name, String body) => _zip(dir, name, {
      'mimetype': 'application/vnd.oasis.opendocument',
      'content.xml': '<?xml version="1.0"?>'
          '<office:document-content $_odfNs><office:body>$body</office:body>'
          '</office:document-content>',
    });

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('abr_office'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('office formats open in the text reader', () {
    for (final ext in ['docx', 'pptx', 'odt', 'odp']) {
      expect(TextDocument.handles(ext), isTrue, reason: ext);
    }
  });

  group('pptx', () {
    late TextDocument doc;
    setUp(() async => doc = await TextDocument.open(_book(_pptx(tmp))));

    test('one page per shown slide, in presentation order', () {
      expect(doc.isSlides, isTrue);
      expect(doc.pageCount, 3, reason: 'the hidden slide is skipped');
      expect(doc.pages.map((p) => p.title),
          ['Photosynthesis', 'The two stages', null]);
      expect(doc.pages.map((p) => p.number), [1, 2, 3]);
    });

    test('title first, then body in reading order, bullets kept', () {
      final page = doc.pages[1];
      expect(
        page.text,
        'The two stages\n\n'
        '• Light is absorbed\n'
        '  • By chlorophyll\n'
        '• Sugar is made\n'
        'Source: textbook',
      );
    });

    test('a subtitle is plain text and slide numbers are dropped', () {
      expect(doc.pages[0].text, 'Photosynthesis\n\nHow plants make food');
    });

    test('speaker notes are separate from the slide text', () {
      final page = doc.pages[1];
      expect(page.notes,
          'Stress that light comes first.\nAsk about night time.');
      expect(page.text, isNot(contains('Stress')));
      expect(page.textWithNotes, contains('Speaker notes:\nStress that light'));
      expect(doc.pages[0].notes, isNull);
      expect(doc.pages[0].textWithNotes, doc.pages[0].text);
    });

    test('titled slides become the contents', () {
      expect(doc.chapters.map((c) => (c.title, c.firstPage)),
          [('Photosynthesis', 1), ('The two stages', 2)]);
    });

    test('an untitled slide keeps its text', () {
      expect(doc.pages[2].text, 'Questions?');
    });
  });

  group('docx', () {
    test('headings, lists and tables come through as text', () async {
      final doc = await TextDocument.open(_book(_docx(tmp, [
        _wPara('Cell biology', style: 'Titel'),
        _wPara('Membranes', style: 'berschrift1'),
        _wPara('Every cell has one.'),
        _wPara('Lipids', list: (5, 0)),
        _wPara('Proteins', list: (5, 0)),
        _wPara('Styled', style: 'ListBullet'),
        _wPara('Transport', style: 'berschrift2'),
        _wPara('Diffuse', list: (6, 0)),
        _wPara('Passive', list: (6, 1)),
        _wPara('Active', list: (6, 1)),
        _wPara('Pump', list: (6, 0)),
        '<w:tbl><w:tr><w:tc>${_wPara('Name')}</w:tc><w:tc>${_wPara('Size')}</w:tc></w:tr>'
            '<w:tr><w:tc>${_wPara('Ion')}</w:tc><w:tc>${_wPara('Small')}</w:tc></w:tr></w:tbl>',
        '<w:p><w:r><w:t>Kept</w:t></w:r><w:del><w:r><w:delText>gone</w:delText></w:r></w:del></w:p>',
        _wPara('Energy', style: 'berschrift1'),
        _wPara('ATP powers it.'),
      ])));

      expect(doc.isSlides, isFalse);
      final all = doc.pages.map((p) => p.text).join('\n\n');
      expect(all, contains('• Lipids\n• Proteins\n• Styled'));
      expect(all, contains('1. Diffuse\n  1. Passive\n  2. Active\n2. Pump'));
      expect(all, contains('Name | Size\nIon | Small'));
      expect(all, contains('Kept'));
      expect(all, isNot(contains('gone')));
      // Chapters at the top real heading level, not at Heading 2.
      expect(doc.chapters.map((c) => c.title), ['Membranes', 'Energy']);
      expect(doc.pages[doc.chapters.last.firstPage - 1].text,
          startsWith('Energy'));
    });

    test('a document with no text is an error, not an empty reader', () {
      expect(TextDocument.open(_book(_docx(tmp, ['<w:p/>']))),
          throwsA(isA<FormatException>()));
    });

    test('a file that is not a zip says so', () {
      final file = File('${tmp.path}/locked.docx')..writeAsStringSync('nope');
      expect(TextDocument.open(_book(file)), throwsA(isA<FormatException>()));
    });
  });

  group('OpenDocument', () {
    test('odt headings, lists, spaces and tables', () async {
      final doc = await TextDocument.open(_book(_odf(tmp, 'a.odt', '''
<office:text>
  <text:h text:outline-level="1">Intro</text:h>
  <text:p>Two<text:s text:c="2"/>spaces<text:note><text:note-body><text:p>footnote</text:p></text:note-body></text:note>.</text:p>
  <text:list><text:list-item><text:p>First</text:p>
    <text:list><text:list-item><text:p>Inner</text:p></text:list-item></text:list>
  </text:list-item></text:list>
  <table:table><table:table-row><table:table-cell><text:p>A</text:p></table:table-cell><table:table-cell><text:p>B</text:p></table:table-cell></table:table-row></table:table>
  <text:h text:outline-level="1">Next</text:h>
  <text:p>More.</text:p>
</office:text>''')));
      final all = doc.pages.map((p) => p.text).join('\n\n');
      expect(all, contains('Two  spaces.'));
      expect(all, isNot(contains('footnote')));
      expect(all, contains('• First\n  • Inner'));
      expect(all, contains('A | B'));
      expect(doc.chapters.map((c) => c.title), ['Intro', 'Next']);
    });

    test('odp slides with titles, outlines and notes', () async {
      final doc = await TextDocument.open(_book(_odf(tmp, 'a.odp', '''
<office:presentation>
  <draw:page draw:name="one">
    <draw:frame presentation:class="title"><draw:text-box><text:p>Cells</text:p></draw:text-box></draw:frame>
    <draw:frame presentation:class="outline"><draw:text-box><text:list>
      <text:list-item><text:p>Nucleus</text:p></text:list-item>
      <text:list-item><text:p>Membrane</text:p></text:list-item>
    </text:list></draw:text-box></draw:frame>
    <draw:frame presentation:class="page-number"><draw:text-box><text:p>1</text:p></draw:text-box></draw:frame>
    <presentation:notes><draw:frame presentation:class="notes"><draw:text-box><text:p>Draw one.</text:p></draw:text-box></draw:frame></presentation:notes>
  </draw:page>
  <draw:page draw:name="two">
    <draw:g><draw:custom-shape><text:p>Grouped</text:p></draw:custom-shape></draw:g>
  </draw:page>
</office:presentation>''')));
      expect(doc.isSlides, isTrue);
      expect(doc.pageCount, 2);
      expect(doc.pages[0].text, 'Cells\n\n• Nucleus\n• Membrane');
      expect(doc.pages[0].notes, 'Draw one.');
      expect(doc.pages[1].title, isNull);
      expect(doc.pages[1].text, 'Grouped');
      expect(doc.chapters.single.title, 'Cells');
    });
  });
}
