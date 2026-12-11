import 'package:audiobook_reader/ui/library/library_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('names the folder relative to the library', () {
    final posix = p.Context(style: p.Style.posix);
    expect(relativeFolderLabel('/lib/a/b/x.pdf', '/lib', context: posix), 'a/b');
    expect(relativeFolderLabel('/lib/x.pdf', '/lib', context: posix), 'Library');
    expect(relativeFolderLabel('/lib/x.pdf', '/lib/', context: posix), 'Library');
  });

  test('handles Windows paths, which contain no forward slash', () {
    final windows = p.Context(style: p.Style.windows);
    expect(
      relativeFolderLabel(r'C:\Books\CS\x.pdf', r'C:\Books', context: windows),
      'CS',
    );
  });
}
