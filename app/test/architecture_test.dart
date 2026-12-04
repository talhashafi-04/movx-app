import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The import rules and size limit from the architecture review (A9, A10, NFR-M1), checked on every run.
void main() {
  final files = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')).toList();

  test('screens and widgets never reach the server, the database or the pipeline backend directly', () {
    final ui = files.where((f) => f.path.contains('/screens/') || f.path.endsWith('widgets.dart'));
    final banned = RegExp(
        r"""import '(\.\./|package:movx/)?(api|backend|backend_native|backend_web|local_db|local_db_native|local_db_web)\.dart'""");
    // ... nor through the Pipeline object's backend or database.
    final reach = RegExp(r'\.(backend|db)\.');
    final bad = [
      for (final f in ui)
        if (banned.hasMatch(f.readAsStringSync()) || reach.hasMatch(f.readAsStringSync())) f.path
    ];
    expect(bad, isEmpty);
  });

  test('no class is longer than 400 lines', () {
    final start = RegExp(r'^(abstract |final |sealed )?class (\w+)');
    final long = <String>[];
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final m = start.firstMatch(lines[i]);
        if (m == null) continue;
        var j = i + 1;
        while (j < lines.length && !(lines[j] == '}' )) {
          j++;
        }
        if (j - i + 1 > 400) long.add('${f.path} ${m.group(2)} ${j - i + 1}');
      }
    }
    expect(long, isEmpty);
  });
}
