import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The owner wants empty text fields to be empty: a label may say what goes in, but there is no
/// example or other text inside.
void main() {
  test('no text field shows text of its own', () {
    final found = [
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') &&
            file.readAsStringSync().contains(RegExp(r'\bhint(Text)?\s*:')))
          file.path,
    ];
    expect(found, isEmpty);
  });
}
