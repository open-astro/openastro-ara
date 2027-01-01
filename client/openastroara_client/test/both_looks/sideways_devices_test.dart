import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/simple/filter_wheel.dart';

import 'fake_rig.dart';
import 'looks.dart';

/// The device windows on a phone held sideways: a drawn control beside its
/// rows, each window whole at a glance, and nothing that moves the rig easier
/// to press by mistake.

const _phone = Size(844, 390);

const _devices = [
  'camera',
  'mount',
  'focuser',
  'filterwheel',
  'rotator',
  'switch',
  'flat',
  'weather',
  'safety',
  'dome',
  'guider',
];

Finder _key(String key) => find.byKey(Key(key));

Finder _window(String device) =>
    _key('simple-device-${const {'switch': 'switches'}[device] ?? device}');

/// [device]'s answer with other [runtime] or [capabilities].
Map<String, Object?> _with(
  String device, {
  Map<String, Object?> runtime = const {},
  Map<String, Object?> capabilities = const {},
}) {
  final path = '/api/v1/equipment/$device';
  final was = rigAnswers()[path]! as Map<String, Object?>;
  Map<String, Object?> part(String name, Map<String, Object?> change) => {
    ...was[name] as Map<String, Object?>? ?? const {},
    ...change,
  };
  return {
    path: {
      ...was,
      'runtime': part('runtime', runtime),
      'capabilities': part('capabilities', capabilities),
    },
  };
}

final _notGuiding = _with('guider', runtime: {'state': 'stopped'});

final _planRunning = <String, Object?>{
  '/api/v1/sequences': {
    'items': [
      {'id': 'run', 'name': 'Horsehead', 'current_run_state': 'running'},
    ],
    'has_more': false,
  },
  '/api/v1/sequences/run/state': {
    'sequence_id': 'run',
    'run_id': 'x',
    'state': 'running',
  },
};

Future<ProviderContainer> _open(
  WidgetTester tester,
  FakeRig rig,
  String device, {
  Size size = _phone,
}) async {
  final shell = await showLook(tester, Look.phone, rig, size: size);
  if (size.width > 700) {
    tester.view.padding = const FakeViewPadding(left: 47, right: 47, bottom: 21);
  }
  await _show(tester, shell, device);
  return shell;
}

Future<void> _show(
  WidgetTester tester,
  ProviderContainer shell,
  String device,
) async {
  shell.read(selectedSettingsPanelProvider.notifier).select('eq.$device');
  shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
  await settle(tester);
  expect(_window(device), findsOneWidget);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await settle(tester);
}

/// How far [device]'s window scrolls: 0 when all of it is in view.
double _hidden(WidgetTester tester, String device) => tester
    .state<ScrollableState>(
      find.ancestor(of: _window(device), matching: find.byType(Scrollable)).first,
    )
    .position
    .maxScrollExtent;

void main() {
  setUpAll(prepareLooks);

  for (final size in const [_phone, Size(667, 375), Size(800, 360), Size(956, 440)]) {
    testWidgets('sideways (${size.width.toInt()}x${size.height.toInt()}) '
        'every device window is whole without scrolling', (tester) async {
      final shell = await showLook(tester, Look.phone, FakeRig(), size: size);
      if (size.width > 700) {
        tester.view.padding = const FakeViewPadding(left: 47, right: 47, bottom: 21);
      }
      for (final device in _devices) {
        await _show(tester, shell, device);
        // Five rows of 44 are 5 px more than the lowest phone has.
        final spare = size.height == 360 && device == 'mount' ? 6 : 1;
        expect(_hidden(tester, device), lessThan(spare), reason: device);
        expect(tester.takeException(), isNull, reason: device);
      }
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways the direction pad stands beside the mount rows, each arrow big enough', (tester) async {
    final shell = await _open(tester, FakeRig(_notGuiding), 'mount');
    final row = tester.getRect(_key('simple-window-row-Tracking'));
    final north = tester.getRect(_key('simple-mount-pad-n'));
    expect(north.left, greaterThan(row.right));
    for (final dir in ['nw', 'n', 'ne', 'w', 'home', 'e', 'sw', 's', 'se']) {
      final cell = tester.getSize(_key('simple-mount-pad-$dir'));
      expect(cell.shortestSide, greaterThanOrEqualTo(44), reason: dir);
    }
    await closeLook(tester, shell);
  });

  testWidgets('sideways the arrows rest while guiding, and a line says why; Home still works', (tester) async {
    final rig = FakeRig();
    final shell = await _open(tester, rig, 'mount');
    expect(find.text('Stop guiding to move'), findsOneWidget);
    expect(_key('simple-mount-speed-medium'), findsNothing);
    rig.told.clear();
    final hold = await tester.startGesture(tester.getCenter(_key('simple-mount-pad-n')));
    await settle(tester);
    await hold.up();
    await settle(tester);
    expect(rig.told.where((p) => p.contains('telescope')), isEmpty);
    await _tap(tester, 'simple-mount-pad-home');
    expect(rig.told.where((p) => p.endsWith('telescope/home')), hasLength(1));
    await closeLook(tester, shell);
  });

  testWidgets('sideways the mount limits open in place under their line', (tester) async {
    final shell = await _open(tester, FakeRig(_notGuiding), 'mount');
    expect(find.text('20° and up'), findsOneWidget);
    expect(_key('simple-mount-limits'), findsNothing);
    await _tap(tester, 'simple-mount-limits-open');
    final line = tester.getRect(find.text('20° and up'));
    final limits = tester.getRect(_key('simple-mount-limits'));
    expect(limits.top, greaterThan(line.bottom));
    expect(_key('simple-mount-lowest-up'), findsOneWidget);
    expect(_key('simple-mount-clearance-change'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('sideways the Parked switch asks before it parks under a running plan', (tester) async {
    final rig = FakeRig({..._notGuiding, ..._planRunning});
    final shell = await _open(tester, rig, 'mount');
    rig.told.clear();
    await _tap(tester, 'simple-mount-park-switch');
    expect(find.text('Park anyway'), findsOneWidget);
    expect(rig.told.where((p) => p.contains('park')), isEmpty);
    await tester.tap(find.text('Park anyway'));
    await settle(tester);
    expect(rig.told.where((p) => p.contains('park')), hasLength(1));
    await closeLook(tester, shell);
  });

  testWidgets('sideways the focuser position stays one line, however long', (tester) async {
    final shell = await _open(
      tester,
      FakeRig(_with('focuser', capabilities: {'max_position': 2000000}, runtime: {'position': 1131250})),
      'focuser',
      size: const Size(667, 375),
    );
    final number = tester.getRect(find.text('1 131 250'));
    expect(number.height, lessThan(45));
    expect(number.right, lessThan(tester.getRect(_key('simple-focuser-coarse')).left));
    await closeLook(tester, shell);
  });

  testWidgets('sideways the focus settings show their value, and the choice opens under it', (tester) async {
    final shell = await _open(tester, FakeRig(), 'focuser');
    expect(find.text('Normal'), findsOneWidget);
    expect(_key('simple-focuser-sharp-tight'), findsNothing);
    await _tap(tester, 'simple-focuser-sharp');
    final line = tester.getRect(find.text('Keep sharp'));
    expect(tester.getRect(_key('simple-focuser-sharp-tight')).top, greaterThan(line.bottom));
    // #2466: only what a plan does.
    expect(find.textContaining('Refocus when the temperature changes'), findsOneWidget);
    await _tap(tester, 'simple-focuser-af-filter');
    expect(find.textContaining('Autofocus does not switch to it'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('sideways the camera header has the temperature, and each slider shares its line', (tester) async {
    final shell = await _open(tester, FakeRig(), 'camera');
    final now = tester.getRect(find.text('−10 °C · 34 % power'));
    expect(now.bottom, lessThan(tester.getRect(_window('camera')).top));
    for (final (name, slider) in [('Target', 'simple-camera-target'), ('Gain', 'simple-camera-gain')]) {
      final word = tester.getRect(find.descendant(of: _window('camera'), matching: find.text(name)));
      final track = tester.getRect(_key(slider));
      expect((word.center.dy - track.center.dy).abs(), lessThan(4), reason: name);
      expect(track.left, greaterThan(word.right), reason: name);
      expect(track.width, greaterThanOrEqualTo(96), reason: name);
    }
    await closeLook(tester, shell);
  });

  testWidgets('sideways the rotator dial is large, and only Turn moves the rotator', (tester) async {
    final rig = FakeRig();
    final shell = await _open(tester, rig, 'rotator');
    expect(tester.getSize(_key('simple-rotator-dial')).width, greaterThanOrEqualTo(150));
    rig.told.clear();
    // No target yet.
    await _tap(tester, 'simple-rotator-hub');
    expect(rig.told, isEmpty);
    await tester.drag(_key('simple-rotator-target'), const Offset(40, 0));
    await settle(tester);
    expect(rig.told, isEmpty);
    await _tap(tester, 'simple-rotator-hub');
    expect(rig.told.where((p) => p.contains('/rotator/')), hasLength(1));
    await closeLook(tester, shell);
  });

  testWidgets('sideways Reverse says how it is set and opens the rotator page in Settings', (tester) async {
    final rig = FakeRig();
    final shell = await _open(tester, rig, 'rotator');
    rig.told.clear();
    expect(
      find.descendant(of: _key('simple-rotator-reverse'), matching: find.text('Off')),
      findsOneWidget,
    );
    await _tap(tester, 'simple-rotator-reverse');
    expect(find.text('Reverse direction'), findsOneWidget);
    expect(rig.told.where((p) => p.contains('reverse')), isEmpty);
    await closeLook(tester, shell);
  });

  testWidgets('sideways the dome slider only sets where to turn', (tester) async {
    final rig = FakeRig();
    final shell = await _open(tester, rig, 'dome');
    expect(tester.getSize(_key('simple-dome-dial')).width, greaterThanOrEqualTo(150));
    rig.told.clear();
    await tester.drag(_key('simple-dome-target-slider'), const Offset(40, 0));
    await settle(tester);
    expect(_key('simple-dome-target'), findsOneWidget);
    expect(rig.told, isEmpty);
    await closeLook(tester, shell);
  });

  testWidgets('sideways the filter wheel fills the height of its window', (tester) async {
    final shell = await _open(tester, FakeRig(), 'filterwheel');
    expect(tester.getSize(find.byType(SimpleFilterWheel)).height, greaterThan(200));
    await closeLook(tester, shell);
  });

  for (final slots in [9, 12]) {
    testWidgets('sideways a wheel of $slots slots has every cell 44 px, whole in its window, also while it moves', (tester) async {
      const path = '/api/v1/equipment/filterwheel';
      const long = 'Hydrogen alpha 3 nm';
      final wheel = {
        ...rigAnswers()[path]! as Map<String, Object?>,
        'slots': [
          for (var i = 0; i < slots; i++) {'position': i, 'name': i == 1 ? long : 'Luminance $i'},
        ],
        'runtime': {'state': 'idle', 'current_slot': 0},
      };
      for (final scale in [1.0, 1.3, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final rig = FakeRig({path: wheel});
        final shell = await _open(tester, rig, 'filterwheel');
        for (var i = 0; i < slots; i++) {
          final cell = tester.getSize(_key('simple-filterwheel-slot-$i'));
          expect(cell.shortestSide, greaterThanOrEqualTo(44), reason: 'slot $i at $scale');
        }
        expect(_hidden(tester, 'filterwheel'), 0, reason: 'text $scale');
        rig.answers[path] = {
          ...wheel,
          'runtime': {'state': 'moving', 'current_slot': 0},
        };
        await tester.tap(_key('simple-filterwheel-slot-1'));
        await tester.pump(const Duration(milliseconds: 100));
        // The status line is whole, and beside every cell.
        final words = find.descendant(of: _window('filterwheel'), matching: find.text('Moving to $long…'));
        final line = tester.getRect(words);
        for (var i = 0; i < slots; i++) {
          expect(line.overlaps(tester.getRect(_key('simple-filterwheel-slot-$i'))), isFalse, reason: 'slot $i at $scale');
        }
        expect(tester.renderObject<RenderParagraph>(find.descendant(of: words, matching: find.byType(RichText))).didExceedMaxLines, isFalse);
        expect(_hidden(tester, 'filterwheel'), 0, reason: 'moving at $scale');
        expect(tester.takeException(), isNull);
        await closeLook(tester, shell);
      }
    });
  }

  testWidgets('sideways the weather stands three across', (tester) async {
    final shell = await _open(tester, FakeRig(), 'weather');
    final tops = [
      for (final name in ['Temperature', 'Dew point', 'Humidity', 'Wind'])
        tester.getRect(find.descendant(of: _window('weather'), matching: find.text(name))).top,
    ];
    expect(tops[1], tops[0]);
    expect(tops[2], tops[0]);
    expect(tops[3], greaterThan(tops[0]));
    await closeLook(tester, shell);
  });

  for (final scale in [1.3, 2.0]) {
    testWidgets('sideways at text $scale no device window overflows, with its choices open', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final shell = await showLook(tester, Look.phone, FakeRig(_notGuiding), size: _phone);
      tester.view.padding = const FakeViewPadding(left: 47, right: 47, bottom: 21);
      await settle(tester);
      // The guiding strip and the Preview under the window have their own.
      final report = FlutterError.onError;
      final cut = <String>[];
      FlutterError.onError = (d) {
        final said = d.toString();
        if (!said.contains('overflowed')) return report?.call(d);
        if (RegExp(r'simple_device_windows|simple_mount_|sideways_rows').hasMatch(said)) {
          cut.add(said);
        }
      };
      for (final (device, folds) in [
        ('camera', ['simple-camera-fan']),
        ('mount', ['simple-mount-limits-open']),
        ('focuser', ['simple-focuser-sharp', 'simple-focuser-af-filter']),
        for (final d in ['filterwheel', 'rotator', 'switch', 'flat', 'weather', 'safety', 'dome', 'guider'])
          (d, <String>[]),
      ]) {
        await _show(tester, shell, device);
        for (final fold in folds) {
          await _tap(tester, fold);
        }
      }
      FlutterError.onError = report;
      expect(cut, isEmpty);
      await closeLook(tester, shell);
    });
  }
}
