import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/simple/simple_focus_frame.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/widgets/imaging/frame_viewer.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _mask = '/api/v1/bahtinov-focus';
const _picture = Key('simple-focus-frame');

/// A mask readout taking frames: the whole 4000 × 4000 frame, or the crop
/// around a picked star.
Map<String, Object?> _measuring({required bool picked}) => {
  '$_mask/state': {
    'active': true,
    'state': 'running',
    'exposure_sec': 2,
    'seq': 3,
    'has_frame': true,
    'frame_seq': 3,
    'frame_width': 4000,
    'frame_height': 4000,
    if (picked) ...{
      'frame_crop': {'left': 1000, 'top': 2000, 'size': 400},
      'pick_x': 1200,
      'pick_y': 2200,
    },
  },
  '$_mask/frame': onePixel,
};

void main() {
  setUpAll(prepareLooks);

  /// A phone's panel lies over the picture: the chip puts it away and back.
  Future<void> panel(WidgetTester tester, Look look) async {
    if (look != Look.phone) return;
    await tester.tap(find.byKey(const Key('simple-settings')));
    await settle(tester);
  }

  /// A readout already running opens Focus on it.
  Future<void> open(WidgetTester tester, Look look) async {
    expect(
      await follow(tester, look, const Way(['section:focus'], shows: '#simple-bahtinov-zoom-1')),
      isNull,
    );
    await panel(tester, look);
  }

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: a tap on the mask picture picks the star, zoomed or not, and Whole frame lets it go', (tester) async {
      final rig = FakeRig(_measuring(picked: false));
      final c = await showLook(tester, look, rig);
      await open(tester, look);
      expect(find.text('Tap a star to zoom in on it'), findsOneWidget);
      expectHintInView(tester, 'simple-mask-star-hint');
      final picture = tester.getRect(find.byKey(_picture));
      // The square frame fills the shorter side: 4000 px over this many points.
      final side = picture.shortestSide;
      await tester.tapAt(picture.center + Offset(-side / 8, side / 16));
      await settle(tester);
      expect(rig.sent['$_mask/pick'], {'x': closeTo(1500, 8), 'y': closeTo(2250, 8)});

      // The rig now sends the crop around it; 4× magnifies about its middle.
      rig.answers.addAll(_measuring(picked: true));
      await settle(tester);
      expect(find.text('Tap a star to zoom in on it'), findsNothing);
      await panel(tester, look);
      final four = find.byKey(const Key('simple-bahtinov-zoom-4'));
      await tester.ensureVisible(four);
      await tester.pump();
      await tester.tap(four);
      await settle(tester);
      await panel(tester, look);
      await tester.tapAt(picture.center + Offset(-side / 8, side / 16));
      await settle(tester);
      // 400 px of sky over the side, and a quarter of that at 4×.
      expect(rig.sent['$_mask/pick'], {'x': closeTo(1187, 2), 'y': closeTo(2206, 2)});

      await panel(tester, look);
      final whole = find.byKey(const Key('simple-bahtinov-whole-frame'));
      await tester.ensureVisible(whole);
      await tester.pump();
      rig.answers.remove('$_mask/state');
      rig.answers.addAll(_measuring(picked: false));
      await tester.tap(whole);
      await settle(tester);
      expect(rig.told.where((p) => p == '$_mask/pick'), hasLength(3), reason: 'two picks and the way back');
      expect(c.read(simpleMaskZoomProvider), 1, reason: 'the whole frame opens whole');
      await closeLook(tester, c);
    });
  }

  testWidgets('the mouse wheel zooms the mask picture beside its readout, and the buttons follow', (tester) async {
    final c = await showLook(tester, Look.simple, FakeRig(_measuring(picked: true)));
    await open(tester, Look.simple);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    mouse.hover(tester.getRect(find.byKey(_picture)).centerLeft + const Offset(300, 0));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -200)));
    await settle(tester);
    expect(c.read(simpleMaskZoomProvider), greaterThan(1.5));
    expect(find.byKey(const Key('simple-bahtinov-zoom-1')), findsOneWidget, reason: 'the readout stays open');
    await tester.tap(find.byKey(const Key('simple-bahtinov-zoom-1')));
    await settle(tester);
    final viewer = tester.widget<InteractiveViewer>(find.descendant(of: find.byKey(_picture), matching: find.byType(InteractiveViewer)));
    expect(viewer.transformationController!.value, Matrix4.identity());
    await closeLook(tester, c);
  });

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: with the controls hidden two fingers zoom the picture, and no star is picked or asked for', (tester) async {
      final rig = FakeRig(_measuring(picked: false));
      final c = await showLook(tester, look, rig);
      // Focus on the running readout, and the controls put away in Preview.
      await open(tester, look);
      c.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.preview);
      await settle(tester);
      if (look == Look.simple) {
        await tester.tap(find.byKey(const Key('simple-settings')));
        await settle(tester);
      }
      final at = tester.getCenter(find.byKey(const Key('simple-frame')));
      await tester.tapAt(at);
      await settle(tester);
      expect(find.byKey(const Key('simple-shutter')).hitTestable(), findsNothing);

      final viewer = find.descendant(of: find.byType(FrameViewer), matching: find.byType(InteractiveViewer));
      double zoom() => tester.widget<InteractiveViewer>(viewer).transformationController!.value.getMaxScaleOnAxis();
      final fitted = zoom();
      await _spread(tester, at);
      expect(zoom(), isNot(fitted));

      c.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.focus);
      await settle(tester);
      expect(find.byKey(const Key('simple-shutter')).hitTestable(), findsNothing);
      expect(find.text('Tap a star to zoom in on it'), findsNothing);
      await _spread(tester, at);
      expect(c.read(simpleMaskZoomProvider), greaterThan(1.5));
      await tester.tapAt(at);
      await settle(tester);
      expect(rig.told.where((p) => p == '$_mask/pick'), isEmpty);
      expect(find.byKey(const Key('simple-shutter')).hitTestable(), findsOneWidget);
      await closeLook(tester, c);
    });
  }
}

/// Two fingers about [at], from 40 to 200 points apart.
Future<void> _spread(WidgetTester tester, Offset at) async {
  final left = await tester.startGesture(at - const Offset(20, 0), pointer: 11);
  final right = await tester.startGesture(at + const Offset(20, 0), pointer: 12);
  for (var i = 0; i < 10; i++) {
    await left.moveBy(const Offset(-8, 0));
    await right.moveBy(const Offset(8, 0));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await left.up();
  await right.up();
  await settle(tester);
}
