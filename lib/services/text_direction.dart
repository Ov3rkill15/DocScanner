import 'dart:math';

/// A recognised line and the direction it reads in, in degrees clockwise from left to right.
typedef DirectedText = ({String text, double angle});

/// Fewer letters than this say too little; marks and patterns are sometimes read as text.
const _enoughLetters = 12;

/// Clockwise quarter turns that make [lines] read from left to right, or null when there is too
/// little text or it points in several directions.
int? turnsToReadUpright(Iterable<DirectedText> lines) {
  final letters = List.filled(4, 0);
  for (final line in lines) {
    final direction = (line.angle / 90).round() % 4;
    letters[(4 - direction) % 4] += RegExp(
      '[A-Za-z0-9]',
    ).allMatches(line.text).length;
  }
  final total = letters.reduce((a, b) => a + b);
  final most = letters.reduce(max);
  if (most < _enoughLetters || most * 3 < total * 2) return null;
  return letters.indexOf(most);
}

/// Direction of a line from its first corner (start of the text) to its second (end), with y
/// pointing down.
double readingAngle(Point<int> start, Point<int> end) =>
    atan2(end.y - start.y, end.x - start.x) * 180 / pi;
