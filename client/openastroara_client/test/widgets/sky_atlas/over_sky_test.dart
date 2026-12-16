import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/widgets/sky_atlas/over_sky.dart';

void main() {
  const room = Rect.fromLTWH(0, 0, 1000, 800);

  test('nothing over the sky leaves it the room', () {
    expect(largestClear(room, const []), room);
  });

  test('the sky takes the largest part nothing is on', () {
    final clear = largestClear(room, const [
      Rect.fromLTRB(0, 0, 1000, 60), // a strip along the top
      Rect.fromLTRB(0, 200, 80, 600), // a rail on the left
      Rect.fromLTRB(900, 100, 1000, 700), // and one on the right
      Rect.fromLTRB(100, 70, 400, 130), // a message
    ]);
    expect(clear, const Rect.fromLTRB(80, 130, 900, 800));
  });

  test('covered whole, there is none', () {
    expect(largestClear(room, [room]), Rect.zero);
  });
}
