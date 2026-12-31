import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/sky_atlas/target_preview_state.dart';
import 'package:openastroara/widgets/sky_atlas/target_preview.dart';

/// #2150: the frame box on the survey preview turns the way the camera does.
/// The dial is the camera's up axis in degrees east of north (the daemon's
/// meaning); the survey cutout has north up and east on the left, so a
/// positive dial turns the box counter-clockwise on screen.

final _m31 = TonightSkyObject(
  id: 'M31',
  name: 'Andromeda Galaxy',
  type: 'galaxy',
  magnitude: 3.4,
  raDeg: 10.6847,
  decDeg: 41.269,
  altitudeDeg: 55,
  maxAltitudeDeg: 60,
  windowStartUtc: DateTime.utc(2026, 6, 29, 20, 14),
  windowEndUtc: DateTime.utc(2026, 6, 30, 4, 32),
  transitUtc: DateTime.utc(2026, 6, 30, 1, 10),
  integrationHours: 6.3,
  remainingHours: 3.2,
  framing: TonightFraming.good,
  score: 88,
  scoreReasons: const [],
);

void main() {
  testWidgets('the preview box turns counter-clockwise for a positive dial',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        targetPreviewProvider.overrideWith((ref, key) async => null),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: TargetPreview(
              object: _m31,
              frameFovArcmin: (187.0, 125.0),
              rotationDeg: 30,
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    final frame = find.descendant(
      of: find.byType(TargetPreview),
      matching: find.byWidgetPredicate((w) =>
          w is CustomPaint &&
          w.painter.runtimeType.toString() == '_FramePainter'),
    );
    expect(frame, findsOneWidget);
    // Flutter's canvas.rotate is clockwise for a positive angle (y down).
    expect(frame, paints..rotate(angle: -30 * math.pi / 180));
  });

  group('aiming (#2465)', () {
    /// The picture in a page that scrolls; every aim it asked for.
    Future<(ScrollController, List<(double, double)>)> pump(WidgetTester tester) async {
      final page = ScrollController();
      addTearDown(page.dispose);
      final aims = <(double, double)>[];
      await tester.pumpWidget(ProviderScope(
        overrides: [
          targetPreviewProvider.overrideWith((ref, key) async => null),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: page,
              child: Column(children: [
                const SizedBox(height: 100),
                StatefulBuilder(
                  builder: (context, setState) => SizedBox(
                    width: 320,
                    child: TargetPreview(
                      object: _m31,
                      frameFovArcmin: (187.0, 125.0),
                      aimOffsetArcmin: aims.lastOrNull ?? (0, 0),
                      onAim: (aim) => setState(() => aims.add(aim)),
                    ),
                  ),
                ),
                const SizedBox(height: 2000),
              ]),
            ),
          ),
        ),
      ));
      await tester.pump();
      return (page, aims);
    }

    final picture = find.byType(TargetPreview);

    testWidgets('a swipe by finger scrolls the page and leaves the aim', (tester) async {
      final (page, aims) = await pump(tester);
      await tester.drag(picture, const Offset(0, -60));
      await tester.pumpAndSettle();
      expect(page.offset, greaterThan(20));
      await tester.drag(picture, const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(aims, isEmpty);
    });

    testWidgets('a long press, then a drag, aims by finger and does not scroll', (tester) async {
      final (page, aims) = await pump(tester);
      final finger = await tester.startGesture(tester.getCenter(picture));
      await tester.pump(kLongPressTimeout + kPressTimeout);
      expect(aims, isEmpty);
      // Down and right: south and west, twice the same way.
      await finger.moveBy(const Offset(10, 20));
      await tester.pump();
      final (east, north) = aims.last;
      expect(east, isNegative);
      expect(north, closeTo(2 * east, 1e-6));
      await finger.moveBy(const Offset(10, 20));
      await tester.pump();
      expect(aims.last.$1, closeTo(2 * east, 1e-6));
      expect(aims.last.$2, closeTo(2 * north, 1e-6));
      await finger.up();
      await tester.pumpAndSettle();
      expect(page.offset, 0);
    });

    testWidgets('a mouse drag aims at once', (tester) async {
      final (page, aims) = await pump(tester);
      await tester.drag(picture, const Offset(0, 60), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(aims.last.$2, isNegative, reason: 'down is south');
      expect(page.offset, 0);
    });
  });
}
