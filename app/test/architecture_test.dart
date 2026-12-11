import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The layering in docs/DESIGN.md, checked rather than described.
const _layers = ['core', 'models', 'services', 'ui'];

final _import =
    RegExp(r"^(?:import|export) 'package:audiobook_reader/([^']+)'", multiLine: true);

void main() {
  // Every internal import as (from, to), both relative to lib/.
  final edges = <(String, String)>[
    for (final file in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart')))
      for (final match in _import.allMatches(file.readAsStringSync()))
        (
          file.path.replaceAll(r'\', '/').replaceFirst('lib/', ''),
          match.group(1)!,
        ),
  ];

  test('imports were found at all', () {
    // Otherwise a broken regex would make every rule below pass silently.
    expect(edges.length, greaterThan(100));
  });

  test('a layer never imports one above it', () {
    int rank(String path) => _layers.indexOf(path.split('/').first);
    final upward = [
      for (final (from, to) in edges)
        // main.dart is the composition root and may import anything.
        if (from != 'main.dart' && rank(from) < rank(to)) '$from -> $to',
    ];
    expect(upward, isEmpty);
  });

  test('every source file lives in a known layer', () {
    final strays = [
      for (final (from, _) in edges)
        if (from != 'main.dart' && !_layers.contains(from.split('/').first))
          from,
    ];
    expect(strays, isEmpty);
  });

  test('service groups do not depend on each other in a circle', () {
    String? group(String path) {
      final parts = path.split('/');
      return parts.first == 'services' && parts.length > 2 ? parts[1] : null;
    }

    final needs = <String, Set<String>>{};
    for (final (from, to) in edges) {
      final a = group(from), b = group(to);
      if (a != null && b != null && a != b) (needs[a] ??= {}).add(b);
    }

    void visit(String at, List<String> trail) {
      if (trail.contains(at)) fail('cycle: ${[...trail, at].join(' -> ')}');
      for (final next in needs[at] ?? const <String>{}) {
        visit(next, [...trail, at]);
      }
    }

    needs.keys.toList().forEach((g) => visit(g, const []));
  });
}
