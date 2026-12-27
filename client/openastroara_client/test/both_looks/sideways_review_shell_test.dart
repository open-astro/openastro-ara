import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/screens/simple/simple_guide_graph.dart';
import 'package:openastroara/screens/simple/simple_queue_screen.dart' show simpleQueueSheetProvider;
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/plan_framing_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A phone held sideways: a hold of STOP outlasts what opens, closes and turns
/// around it, one panel is in front at a time and its x closes it, and a
/// question is never put away by a turn.

const _side = Size(844, 390);
const _upright = Size(390, 844);
const _stopRoute = '/api/v1/server/emergency-stop';

Finder _key(String key) => find.byKey(Key(key));

final _stop = find.byType(EmergencyStopButton).hitTestable();
final _close = _key('phone-sheet-close').hitTestable();
final _bell = _key('simple-bell');
final _chip = _key('simple-settings');
final _folded = _key('simple-messages-folded').hitTestable();

/// The names of the panels that can be seen.
List<String?> _titles() => [
  for (final e in _key('phone-sheet-title').hitTestable().evaluate())
    (e.widget as Text).data,
];

class _TwoTargets extends SimpleRunNotifier {
  @override
  SimpleRun build() {
    super.build();
    const steps = [
      FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 60),
    ];
    return const SimpleRun(
      sequenceId: 'night',
      targets: [
        SimpleTarget(name: 'Orion Nebula', tag: 'M42', raDeg: 83.8, decDeg: -5.39, steps: steps),
        SimpleTarget(name: 'Pleiades', tag: 'M45', raDeg: 56.8, decDeg: 24.1, steps: steps),
      ],
    );
  }

  @override
  Future<void> readFromRig({bool openWaiting = true}) async {}
}

Future<ProviderContainer> _phone(
  WidgetTester tester, {
  Size size = _side,
  FakeRig? rig,
  List<Object> overrides = const [],
}) async {
  final shell = await showLook(
    tester,
    Look.phone,
    rig ?? FakeRig(),
    size: size,
    socket: RigLink().call,
    overrides: overrides,
  );
  for (final m in shell.read(simpleMessagesProvider)) {
    shell.read(simpleMessagesProvider.notifier).dismiss(m.id);
  }
  await settle(tester);
  return shell;
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.tap(what.hitTestable().first);
  await settle(tester);
  await settle(tester);
}

Future<void> _turn(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await settle(tester);
  await settle(tester);
}

/// [mode]'s panel, open.
Future<void> _mode(WidgetTester tester, String mode) async {
  await tapInPhoneMenu(tester, 'companion-section-$mode');
  await settle(tester);
  if (_titles().isEmpty) await _tap(tester, _chip);
  expect(_titles(), hasLength(1));
}

Future<void> _window(WidgetTester tester, ProviderContainer shell, String device) async {
  shell.read(selectedSettingsPanelProvider.notifier).select('eq.$device');
  shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
  await settle(tester);
  await settle(tester);
}

void _keyboard(WidgetTester tester, double height) {
  tester.view.viewInsets = FakeViewPadding(bottom: height);
  addTearDown(tester.view.resetViewInsets);
}

/// STOP is pressed, [then] happens under the finger, and the finger stays down
/// for as long as a stop takes: the rig hears of it once.
Future<void> _hold(WidgetTester tester, FakeRig rig, Future<void> Function() then) async {
  final finger = await tester.startGesture(tester.getCenter(_stop), pointer: 7);
  await tester.pump(const Duration(milliseconds: 300));
  await then();
  expect(rig.told, isNot(contains(_stopRoute)), reason: 'not before its time');
  for (var i = 0; i < 25; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(rig.told.where((p) => p == _stopRoute), hasLength(1));
  await finger.up();
  await settle(tester);
}

SimpleMessage _asked(ProviderContainer shell) => shell
    .read(simpleMessagesProvider)
    .firstWhere((m) => m.title == 'Is it raining?');

void _ask(ProviderContainer shell) =>
    shell.read(simpleMessagesProvider.notifier).show(
      SimpleMessageKind.question,
      'Is it raining?',
      actions: [
        SimpleMessageAction('No way', () {}),
        SimpleMessageAction('Yes it is', () {}),
      ],
    );

final _yes = find.text('Yes it is').hitTestable();

FakeRig _homeRig() => FakeRig({
  '/api/v1/equipment/telescope': {
    'device_id': 'd', 'state': 'connected', 'name': 'Mount',
    'capabilities': {'can_find_home': true, 'can_park': true, 'can_slew': true},
    'runtime': {
      'state': 'idle', 'tracking': false, 'at_home': true, 'parked': false,
      'right_ascension_hours': 5.5, 'declination_degrees': 89.9,
      'position_unverified': true, 'position_unverified_reason': 'at_home_on_connect',
    },
  },
});

void main() {
  setUpAll(prepareLooks);

  testWidgets('sideways a hold of STOP goes on when guiding ends and its graph closes', (tester) async {
    final rig = FakeRig();
    final shell = await _phone(tester, rig: rig);
    shell.read(simpleGuideGraphShownProvider.notifier).set(true);
    await settle(tester);
    expect(find.byType(SimpleGuideGraphPanel), findsOneWidget);
    await _hold(tester, rig, () async {
      rig.answers['/api/v1/equipment/guider'] = {
        'device_id': 'd', 'state': 'connected', 'name': 'G',
        'runtime': {'state': 'stopped'},
      };
      await tester.runAsync(() => shell.read(guiderStatusProvider.notifier).refresh());
      await tester.pump();
      await tester.pump();
      expect(find.byType(SimpleGuideGraphPanel), findsNothing);
    });
    await closeLook(tester, shell);
  });

  testWidgets('sideways a hold of STOP goes on when its own press closes the keyboard', (tester) async {
    const path = '/api/v1/rotation-assist';
    final rig = FakeRig({
      '/api/v1/equipment/rotator': {'device_id': 'd', 'name': 'Rotator', 'state': 'disconnected'},
      '$path/state': {
        'active': false, 'state': 'idle', 'default_exposure_seconds': 4,
        'auto_binning': 2, 'max_binning': 4,
      },
    });
    final shell = await _phone(tester, rig: rig);
    shell.read(planetariumSelectionProvider.notifier).set(
      const PlanetariumSelection(
        name: 'M 31', kind: 'Galaxy', raHours: 0.73, decDeg: 41.4,
        raJ2000Hours: 0.71, decJ2000Deg: 41.27, altDeg: 62, maxAltDeg: 74,
      ),
    );
    shell.read(planFramingProvider.notifier).set(
      const PlanFraming(on: true, raDeg: 11.2, decDeg: 41.7, rotationDeg: 35, name: 'M 31'),
    );
    await _mode(tester, 'plan');
    if (_key('simple-run-rotate').evaluate().isEmpty) await _tap(tester, _key('simple-run-options'));
    await tester.ensureVisible(_key('simple-run-rotate'));
    await tester.pump();
    await _tap(tester, _key('simple-run-rotate'));
    final field = _key('rotation-assist-exposure');
    await tester.ensureVisible(field);
    await tester.pump();
    await tester.showKeyboard(field);
    _keyboard(tester, 200);
    await settle(tester);
    await _hold(tester, rig, () async {
      final typing = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>();
      expect(typing, isNull, reason: 'a press beside the field ends the typing');
      _keyboard(tester, 0);
      await tester.pump();
    });
    await closeLook(tester, shell);
  });

  for (final (what, from, to) in [('comes', 0.0, 196.0), ('goes', 196.0, 0.0)]) {
    testWidgets('sideways a hold of STOP goes on when the keyboard $what beside the search', (tester) async {
      final rig = FakeRig();
      final shell = await _phone(tester, rig: rig);
      await _tap(tester, _key('simple-search-button'));
      _keyboard(tester, from);
      await settle(tester);
      await _hold(tester, rig, () async {
        _keyboard(tester, to);
        await tester.pump();
      });
      await closeLook(tester, shell);
    });
  }

  for (final (what, from) in [('upright', _side), ('sideways', _upright)]) {
    testWidgets('a hold of STOP goes on when the phone is turned $what', (tester) async {
      final rig = FakeRig();
      final shell = await _phone(tester, size: from, rig: rig);
      await _mode(tester, 'focus');
      await _hold(tester, rig, () async {
        tester.view.physicalSize = from.flipped;
        await tester.pump();
        expect(find.text('HOLD'), findsOneWidget, reason: 'and still says so');
      });
      await closeLook(tester, shell);
    });
  }

  for (final (what, full) in [('come back over', true), ('leave for', false)]) {
    testWidgets('sideways a hold of STOP goes on when the controls $what the full picture', (tester) async {
      final rig = FakeRig();
      final shell = await _phone(tester, rig: rig);
      if (full) await _tap(tester, _key('simple-frame'));
      expect(_key('simple-show-controls'), full ? findsOneWidget : findsNothing);
      await _hold(tester, rig, () async {
        // A second finger, on the picture, which waits for a second tap first.
        await tester.tapAt(const Offset(400, 200), pointer: 9);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(_key('simple-show-controls'), full ? findsNothing : findsOneWidget);
        expect(find.text('HOLD'), findsOneWidget);
      });
      await closeLook(tester, shell);
    });
  }

  for (final turned in [false, true]) {
    testWidgets("a hold of a page's STOP goes on when the ${turned ? 'phone is turned' : 'keyboard goes sideways'}", (tester) async {
      final rig = FakeRig();
      final shell = await _phone(tester, rig: rig);
      await tapInPhoneMenu(tester, 'simple-library');
      if (!turned) _keyboard(tester, 196);
      await settle(tester);
      await _hold(tester, rig, () async {
        turned ? tester.view.physicalSize = _upright : _keyboard(tester, 0);
        await tester.pump();
      });
      await closeLook(tester, shell);
    });
  }

  testWidgets("sideways the x closes Preflight's panel that was opened from the menu over another", (tester) async {
    final shell = await _phone(tester);
    await _mode(tester, 'plan');
    await tapInPhoneMenu(tester, 'companion-section-preflight');
    await settle(tester);
    expect(_titles(), ['Preflight']);
    await _tap(tester, _close);
    expect(_titles(), isEmpty);
    await closeLook(tester, shell);
  });

  testWidgets("sideways the x closes a mode's panel that a message in the bell's list opened", (tester) async {
    final shell = await _phone(tester);
    await _mode(tester, 'guide');
    await _tap(tester, _bell);
    shell.read(simpleMessagesProvider.notifier).show(
      SimpleMessageKind.error, 'Guiding failed', origin: SimpleStatusOrigin.guide,
    );
    await settle(tester);
    await _tap(tester, find.textContaining('Guiding failed'));
    expect(_titles(), ['Guider']);
    await _tap(tester, _close);
    expect(_titles(), isEmpty);
    await closeLook(tester, shell);
  });

  testWidgets('sideways the open list of the bell stays when a Preflight step ends, and nothing is stuck after it', (tester) async {
    final shell = await _phone(tester);
    final list = _key('simple-notices').hitTestable();
    await _mode(tester, 'preflight');
    await _tap(tester, _bell);
    shell.read(simplePreflightProvider.notifier).next();
    await settle(tester);
    expect(list, findsOneWidget);
    await _tap(tester, _bell);
    expect(list, findsNothing);
    expect(_titles(), ['Preflight'], reason: 'the next step waited under it');
    await _tap(tester, _close);
    expect(_titles(), isEmpty);
    await closeLook(tester, shell);
  });

  testWidgets('a question stays open when the phone is turned, however it was held', (tester) async {
    for (final from in [_side, _upright]) {
      final shell = await _phone(tester, size: from);
      await _mode(tester, 'focus');
      _ask(shell);
      await settle(tester);
      expect(_yes, findsOneWidget);
      for (final to in [from.flipped, from, from.flipped]) {
        await _turn(tester, to);
        expect(_yes, findsOneWidget, reason: '$from, turned to $to');
      }
      await closeLook(tester, shell);
    }
  });

  testWidgets('a question the person folded away stays folded when the phone is turned', (tester) async {
    final shell = await _phone(tester, size: _upright);
    await _mode(tester, 'focus');
    _ask(shell);
    await settle(tester);
    await _tap(tester, _key('simple-messages-more'));
    expect(_folded, findsOneWidget);
    await _turn(tester, _side);
    await _turn(tester, _upright);
    expect(_yes, findsNothing);
    expect(_folded, findsOneWidget);
    expect(_asked(shell).actions, hasLength(2), reason: 'and is still asked');
    await closeLook(tester, shell);
  });

  testWidgets('turned upright only the window in front shows, and its panel is there when it closes', (tester) async {
    final shell = await _phone(tester);
    await _mode(tester, 'focus');
    for (final (how, back) in [('its x', _close), ('the chip', _chip)]) {
      await _window(tester, shell, 'camera');
      final window = _titles().single;
      expect(window, isNot('Focus'));
      await _turn(tester, _upright);
      expect(_titles(), [window]);
      expect(_close, findsOneWidget, reason: 'one x');
      await _tap(tester, back);
      expect(_titles(), ['Focus'], reason: how);
      await _turn(tester, _side);
      expect(_titles(), ['Focus']);
    }
    // Another mode picked upright is not hidden by it.
    await _window(tester, shell, 'camera');
    await _turn(tester, _upright);
    await _mode(tester, 'guide');
    expect(_titles(), ['Guider']);
    await closeLook(tester, shell);
  });

  testWidgets("sideways a message of the mode that shows opens its panel in a window's place", (tester) async {
    final shell = await _phone(tester);
    await _mode(tester, 'guide');
    await _tap(tester, _close);
    await _window(tester, shell, 'mount');
    shell.read(simpleMessagesProvider.notifier).show(
      SimpleMessageKind.error, 'Guiding failed', origin: SimpleStatusOrigin.guide,
    );
    await settle(tester);
    expect(_titles(), ['Mount']);
    await _tap(tester, find.textContaining('Guiding failed'));
    expect(_titles(), ['Guider']);
    await _tap(tester, _close);
    expect(_titles(), isEmpty);
    await closeLook(tester, shell);
  });

  for (final changed in [false, true]) {
    testWidgets('sideways the chip brings an edit ${changed ? 'with a change ' : ''}back from under a window, and closes it only from in front', (tester) async {
      final shell = await _phone(
        tester,
        overrides: [simpleRunProvider.overrideWith(_TwoTargets.new)],
      );
      String? editing() => shell.read(simpleQueueSheetProvider).editing;
      bool asks() => shell
          .read(simpleMessagesProvider)
          .any((m) => m.title.contains('Discard changes'));
      await _mode(tester, 'plan');
      await _tap(tester, _key('simple-run-queue-open'));
      await _tap(tester, _key('simple-run-queue-edit'));
      await _tap(tester, _key('simple-run-edit-1'));
      expect(editing(), 'Pleiades');
      if (changed) await _tap(tester, _key('simple-run-exposure-0-300'));
      final name = _titles();
      for (final cover in ['window', 'bell']) {
        cover == 'bell' ? await _tap(tester, _bell) : await _window(tester, shell, 'mount');
        await _tap(tester, _chip);
        expect(editing(), 'Pleiades', reason: cover);
        expect(asks(), isFalse, reason: cover);
        expect(_titles(), name, reason: cover);
      }
      await _tap(tester, _chip);
      expect(asks(), changed);
      expect(editing(), changed ? 'Pleiades' : null);
      await closeLook(tester, shell);
    });
  }

  for (final size in const [Size(667, 375), _side]) {
    testWidgets('sideways (${size.width.toInt()}) at text 2x the question of Home has its buttons in view and its words scroll', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final shell = await _phone(tester, size: size, rig: _homeRig());
      if (size == _side) {
        tester.view.padding = const FakeViewPadding(left: 59, right: 59, bottom: 21);
        addTearDown(tester.view.resetPadding);
        await settle(tester);
      }
      final card = tester.getRect(_key('home-connect-banner'));
      expect(card.bottom, lessThanOrEqualTo(size.height));
      expect(card.overlaps(tester.getRect(_stop)), isFalse);
      for (final key in ['home-connect-yes', 'home-connect-not-sure']) {
        final button = tester.getRect(_key(key).hitTestable());
        expect(button.bottom, lessThanOrEqualTo(card.bottom), reason: key);
      }
      final words = _key('home-connect-body');
      await tester.drag(find.descendant(of: _key('home-connect-banner'), matching: find.byType(Scrollable)), const Offset(0, -2000));
      await settle(tester);
      expect(
        tester.getRect(words).bottom,
        lessThanOrEqualTo(tester.getRect(_key('home-connect-yes')).top),
        reason: 'read to its end',
      );
      expect(tester.takeException(), isNull);
      // Over the keyboard all of it scrolls.
      _keyboard(tester, 200);
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(_key('home-connect-banner')).bottom, lessThanOrEqualTo(size.height - 200));
      await closeLook(tester, shell);
    });
  }
}
