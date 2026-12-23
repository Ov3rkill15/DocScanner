import 'dart:math';

import 'package:coba_aplikasi_flutter/services/text_direction.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<DirectedText> card(double angle) => [
        (text: 'PROVINSI JAWA BARAT', angle: angle + 3),
        (text: 'NIK 0000000000000000', angle: angle - 4),
      ];

  test('the turn makes the text read from left to right', () {
    expect(turnsToReadUpright(card(0)), 0);
    // Reading downwards means the card was turned clockwise, so it goes back three quarters.
    expect(turnsToReadUpright(card(90)), 3);
    expect(turnsToReadUpright(card(-90)), 1);
    expect(turnsToReadUpright(card(180)), 2);
    expect(turnsToReadUpright(card(-178)), 2);
  });

  test('little or conflicting text gives no answer', () {
    expect(turnsToReadUpright(const []), isNull);
    expect(turnsToReadUpright([(text: 'KTP', angle: 90)]), isNull);
    expect(turnsToReadUpright([...card(0), ...card(90)]), isNull);
  });

  test('the angle follows the corners, with y pointing down', () {
    expect(readingAngle(const Point(0, 0), const Point(10, 0)), 0);
    expect(readingAngle(const Point(5, 0), const Point(5, 10)), 90);
    expect(readingAngle(const Point(5, 10), const Point(5, 0)), -90);
  });
}
