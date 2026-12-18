import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/util/guide_optics.dart';

void main() {
  group('guideFocalLengthLooksCopiedFromMainScope (#1715)', () {
    test('flags a guide focal length equal to the main focal length, with or without the reducer', () {
      expect(guideFocalLengthLooksCopiedFromMainScope(375, 375, 1.0), isTrue);
      expect(guideFocalLengthLooksCopiedFromMainScope(300, 375, 0.8), isTrue);
      expect(guideFocalLengthLooksCopiedFromMainScope(375, 375, 0.8), isTrue);
    });

    test('does not flag a different guide scope, or anything unset', () {
      expect(guideFocalLengthLooksCopiedFromMainScope(128, 375, 1.0), isFalse);
      expect(guideFocalLengthLooksCopiedFromMainScope(0, 0, 1.0), isFalse);
      expect(guideFocalLengthLooksCopiedFromMainScope(375, 0, 1.0), isFalse);
    });
  });

  group('derivedOagGuideFocalLength (§63.19)', () {
    test('multiplies main focal length by the reducer factor', () {
      expect(derivedOagGuideFocalLength(1480, 0.8), 1184);
      expect(derivedOagGuideFocalLength(1000, 1.0), 1000);
      expect(derivedOagGuideFocalLength(400, 2.0), 800); // barlow
    });

    test('rounds to the nearest integer millimetre', () {
      expect(derivedOagGuideFocalLength(530, 0.63), 334); // 333.9
      expect(derivedOagGuideFocalLength(999, 0.5), 500); // 499.5 rounds up
    });

    test('returns 0 (unset) when optics are unset or reducer invalid', () {
      expect(derivedOagGuideFocalLength(0, 1.0), 0);
      expect(derivedOagGuideFocalLength(-100, 1.0), 0);
      expect(derivedOagGuideFocalLength(1000, 0), 0);
      expect(derivedOagGuideFocalLength(1000, -0.5), 0);
    });
  });

  group('dither and settle in guide pixels', () {
    test('a dither in main-camera pixels converts with both image scales', () {
      // Main 3.76 µm / 775.5 mm = 1.0″/px, guide 4.0″/px: 8 main px = 2 guide px.
      final main = imageScaleArcsecPerPx(3.76, 775.5)!;
      expect(main, closeTo(1.0, 1e-3));
      expect(ditherGuidePx(8, main, 4.0), closeTo(2.0, 1e-2));
      expect(ditherGuidePx(8, null, 4.0), isNull);
      expect(imageScaleArcsecPerPx(0, 500), isNull);
    });

    test('a settle tolerance in arc-seconds converts with the guide scale', () {
      expect(settleGuidePx(1.5, 3.0), closeTo(0.5, 1e-9));
      expect(settleGuidePx(1.5, null), isNull);
    });
  });
}
