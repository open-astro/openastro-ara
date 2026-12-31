import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/equipment/mount_home_ask_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _mount = '/api/v1/equipment/telescope';
const _home = '$_mount/home';
const _slew = '$_mount/slew';
const _abort = '$_mount/abort';
const _confirm = '$_mount/confirm-home';
const _polar = '/api/v1/equipment/polaralign/start';
const _emergency = '/api/v1/server/emergency-stop';

/// Up all night at the fake rig's 41° north, whatever the hour the test runs.
const _polaris = PlanetariumSelection(
  name: 'Polaris',
  kind: 'Star',
  raHours: 3.0,
  decDeg: 89.3,
  raJ2000Hours: 2.53,
  decJ2000Deg: 89.26,
  altDeg: 41,
  maxAltDeg: 41.7,
);

Map<String, Object?> _wire({
  bool atHome = true,
  String runtime = 'idle',
  bool unverified = false,
}) {
  final mount = {...rigAnswers()[_mount]! as Map<String, Object?>};
  mount['runtime'] = {
    ...mount['runtime']! as Map<String, Object?>,
    'at_home': atHome,
    'state': runtime,
    'position_unverified': unverified,
    if (unverified) 'position_unverified_reason': 'pose_jump_in_session',
  };
  return mount;
}

/// What the rig says to a move while it does not trust the mount's position.
Map<String, Object?> _refusal() => {
  'reason': 'mount-position-unverified',
  'detail': 'Mount position unverified.',
  'position_unverified_reason': 'pose_jump_in_session',
  'home_is_sensor_search': false,
};

/// The ways to a refused move in Simple Mode: what opens the place it is asked
/// from, what is pressed there, and the path that the rig refuses once.
typedef _Ask = ({
  String name,
  List<String> open,
  String shows,
  List<String> press,
  String path,
});

const _asks = <_Ask>[
  (
    name: "the sky card's Go to",
    open: ['#simple-sky'],
    shows: '#sky',
    press: ['simple-sky-goto', 'simple-sky-goto-move'],
    path: _slew,
  ),
  (
    name: "the Mount window's Home",
    open: ['tip:Settings', '#simple-menu-nav-Mount'],
    shows: '#simple-mount-pad-home',
    press: ['simple-mount-pad-home'],
    path: _home,
  ),
  (
    name: 'the Polar align panel',
    open: ['section:polarAlign'],
    shows: '#polar-align-start',
    press: ['polar-align-start', 'simple-pole-star-yes'],
    path: _polar,
  ),
  (
    name: 'the shutter with no panel open',
    open: ['section:polarAlign', '#phone-sheet-close'],
    shows: '#simple-shutter',
    press: ['simple-shutter', 'simple-pole-star-yes'],
    path: _polar,
  ),
];

final _title = find.textContaining('Is the mount at Home?', findRichText: true);

final _failed = find.textContaining(
  "Couldn't stop the mount",
  findRichText: true,
);

bool _isAsk(SimpleMessage m) => m.title == 'Is the mount at Home?';

/// A button of the question, by its words, wherever it is asked.
Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
);

Future<void> _tap(WidgetTester tester, Finder at) async {
  await tester.ensureVisible(at);
  await tester.pump();
  await tester.tap(at.hitTestable());
  // The plan check waits at most a few seconds for the rig to say.
  await tester.pump(const Duration(seconds: 4));
  await settle(tester);
}

Future<ProviderContainer> _ask(
  WidgetTester tester,
  Look look,
  FakeRig rig,
  _Ask ask, {
  Size? size,
  RigLink? link,
}) async {
  rig.answers[_mount] = _wire();
  rig.refuseNext[ask.path] = [_refusal()];
  final c = await showLook(
    tester,
    look,
    rig,
    size: size,
    socket: (link ?? RigLink()).call,
  );
  final (open, last) = (ask.open, ask.open.last);
  final close = last == '#phone-sheet-close';
  final way = close ? open.sublist(0, open.length - 1) : open;
  expect(
    await follow(tester, look, Way(way, shows: close ? last : ask.shows)),
    isNull,
  );
  if (close) await _tap(tester, find.byKey(const Key('phone-sheet-close')));
  if (ask.path == _slew) {
    c.read(planetariumSelectionProvider.notifier).set(_polaris);
    await settle(tester);
  }
  for (final key in ask.press) {
    await _tap(tester, find.byKey(Key(key)));
  }
  expect(_title, findsWidgets);
  expect(rig.told.where((p) => p == ask.path), hasLength(1));
  return c;
}

/// Held two seconds, the one Stop on screen reaches the rig.
Future<void> _hold(WidgetTester tester, FakeRig rig) async {
  final stop = find.byType(EmergencyStopButton).hitTestable();
  expect(stop, findsOneWidget, reason: 'Emergency Stop is covered');
  final press = await tester.startGesture(tester.getCenter(stop));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 2100));
  await press.up();
  await settle(tester);
  expect(rig.told.where((p) => p == _emergency), hasLength(1));
}

/// The rig says what the mount does now.
Future<void> _says(
  WidgetTester tester,
  ProviderContainer c,
  FakeRig rig,
  Map<String, Object?> wire,
) async {
  rig.answers[_mount] = wire;
  await tester.runAsync(() => c.read(mountProvider.notifier).refresh());
  await settle(tester);
}

/// Standard's Settings page of the mount, where Home is refused.
const _standard = (
  name: "Standard's Home",
  open: ['tip:Mount'],
  shows: '#mount_find_home',
  press: ['mount_find_home'],
  path: _home,
);

/// Home is refused once more in the question's own words, then the mount goes.
Future<void> _sendHome(
  WidgetTester tester,
  ProviderContainer c,
  FakeRig rig,
) async {
  await _says(tester, c, rig, _wire(atHome: false, unverified: true));
  await _tap(tester, _button('Send it Home'));
  await _says(
    tester,
    c,
    rig,
    _wire(atHome: false, unverified: true, runtime: 'slewing'),
  );
}

/// The Mount page of All settings, opened from Simple Mode.
const _fullPage = (
  name: 'the full Mount page',
  open: ['tip:Settings', '#simple-all-settings', 'Mount'],
  shows: '#mount_find_home',
  press: ['mount_find_home'],
  path: _home,
);

void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.simple, Look.phone]) {
    for (final ask in _asks) {
      testWidgets(
        '${look.title}: one hold on Emergency Stop works while ${ask.name} asks if the mount is at Home',
        (tester) async {
          final rig = FakeRig();
          final c = await _ask(tester, look, rig, ask);
          expect(find.byType(Dialog), findsNothing);
          await _hold(tester, rig);
          expect(_title, findsWidgets, reason: 'the hold answers nothing');
          await closeLook(tester, c);
        },
      );
    }
  }

  for (final (look, ask) in [
    for (final look in [Look.simple, Look.phone])
      for (final ask in _asks) (look, ask),
    (Look.full, _standard),
  ]) {
    testWidgets(
      '${look.title}: Stop stops the mount that ${ask.name} sent Home, and Cancel only closes the question',
      (tester) async {
        final rig = FakeRig();
        final c = await _ask(tester, look, rig, ask);
        final homes = ask.path == _home ? 2 : 1;
        await _sendHome(tester, c, rig);
        expect(rig.told.where((p) => p == _home), hasLength(homes));
        expect(rig.told, isNot(contains(_abort)));

        await _tap(tester, _button('Stop the mount'));
        expect(rig.told.where((p) => p == _abort), hasLength(1));
        expect(_title, findsWidgets, reason: 'it still waits for an answer');

        // It stands, away from Home; what was asked for is not sent by itself.
        await _says(tester, c, rig, _wire(atHome: false, unverified: true));
        expect(_button('Stop the mount'), findsNothing);
        await _tap(tester, _button('Cancel'));
        expect(find.text('Send it Home'), findsNothing);
        expect(rig.told.where((p) => p == _abort), hasLength(1));
        expect(
          rig.told.where((p) => p == ask.path),
          hasLength(ask.path == _home ? 2 : 1),
        );
        await closeLook(tester, c);
      },
    );
  }

  for (final (look, ask) in [
    for (final look in [Look.simple, Look.phone])
      for (final ask in _asks) (look, ask),
    (Look.full, _standard),
  ]) {
    testWidgets(
      '${look.title}: a yes sends what ${ask.name} asked for once more',
      (tester) async {
        final rig = FakeRig();
        final c = await _ask(tester, look, rig, ask);
        await _tap(tester, _button("Yes, it's at Home"));
        expect(rig.told.where((p) => p == _confirm), hasLength(1));
        expect(rig.told.where((p) => p == ask.path), hasLength(2));
        expect(find.text("Yes, it's at Home"), findsNothing);
        await closeLook(tester, c);
      },
    );
  }

  for (final (look, ask) in [
    (Look.simple, _asks.first),
    (Look.phone, _asks.last),
    (Look.full, _standard),
  ]) {
    testWidgets(
      '${look.title}: a Stop that does not reach the rig says so where the question is, and can be pressed again',
      (tester) async {
        final rig = FakeRig();
        final c = await _ask(tester, look, rig, ask);
        await _sendHome(tester, c, rig);
        rig.refuse[_abort] = (500, 'the cable is out');
        await _tap(tester, _button('Stop the mount'));
        expect(
          find
              .textContaining("Couldn't stop the mount", findRichText: true)
              .hitTestable(),
          findsOneWidget,
        );
        rig.refuse.remove(_abort);
        await _tap(tester, _button('Stop the mount'));
        expect(rig.told.where((p) => p == _abort), hasLength(2));
        expect(
          find.textContaining("Couldn't stop the mount", findRichText: true),
          findsNothing,
        );
        await closeLook(tester, c);
      },
    );
  }

  // Large text and a phone held sideways: the Stop of the question, the words of
  // one that failed and Emergency Stop are all in reach.
  for (final (ask, size, held) in [
    (_asks[1], const Size(844, 390), 'sideways'),
    (_asks[2], const Size(390, 844), 'upright'),
    (_asks[3], const Size(390, 844), 'upright'),
  ]) {
    testWidgets(
      'Simple on a phone held $held with 2x text: the mount that ${ask.name} sent Home can be stopped both ways',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final rig = FakeRig();
        final c = await _ask(tester, Look.phone, rig, ask, size: size);
        await _sendHome(tester, c, rig);
        rig.refuse[_abort] = (500, 'the cable is out');
        await _tap(tester, _button('Stop the mount'));
        expect(_failed.hitTestable(at: Alignment.topCenter), findsOneWidget);
        await _hold(tester, rig);
        await closeLook(tester, c);
      },
    );
  }

  for (final (stop, how) in [(true, 'Stop'), (false, 'Emergency Stop')]) {
    testWidgets(
      'Simple: after $how, a mount that comes to stand at a trusted Home sends nothing by itself',
      (tester) async {
        final rig = FakeRig();
        final c = await _ask(tester, Look.simple, rig, _asks[0]);
        await _sendHome(tester, c, rig);
        stop
            ? await _tap(tester, _button('Stop the mount'))
            : await _hold(tester, rig);
        await _says(tester, c, rig, _wire());
        expect(rig.told.where((p) => p == _slew), hasLength(1));
        expect(_title, findsWidgets);
        await closeLook(tester, c);
      },
    );
  }

  testWidgets(
    'Simple: a mount that is sent Home and trusted there goes on with what was asked for',
    (tester) async {
      final rig = FakeRig();
      final c = await _ask(tester, Look.simple, rig, _asks[0]);
      await _sendHome(tester, c, rig);
      expect(rig.told.where((p) => p == _slew), hasLength(1));
      await _says(tester, c, rig, _wire());
      expect(rig.told.where((p) => p == _slew), hasLength(2));
      expect(_title, findsNothing);
      await closeLook(tester, c);
    },
  );

  for (final look in [Look.simple, Look.phone]) {
    testWidgets(
      '${look.title}: closing the question while the mount goes Home sends no stop',
      (tester) async {
        final rig = FakeRig();
        final c = await _ask(tester, look, rig, _asks[0]);
        await _sendHome(tester, c, rig);
        await _tap(tester, _button('Cancel'));
        expect(_title, findsNothing);
        expect(rig.told, isNot(contains(_abort)));
        expect(rig.told, isNot(contains(_emergency)));
        // Home, later: the go to was given up.
        await _says(tester, c, rig, _wire());
        expect(rig.told.where((p) => p == _slew), hasLength(1));
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: the question that its panel leaves behind is a message with its Stop, and is back in the panel later',
      (tester) async {
        final rig = FakeRig();
        final c = await _ask(tester, look, rig, _asks[2]);
        await _sendHome(tester, c, rig);
        expect(c.read(simpleMessagesProvider).where(_isAsk), isEmpty);
        // Settings takes the panel's place.
        expect(
          await follow(
            tester,
            look,
            const Way(['tip:Settings'], shows: '#simple-menu'),
          ),
          isNull,
        );
        expect(find.byKey(const Key('home-ask')), findsNothing);
        expect(c.read(simpleMessagesProvider).where(_isAsk), hasLength(1));
        await _tap(tester, _button('Stop the mount'));
        expect(rig.told.where((p) => p == _abort), hasLength(1));
        // A tap on its words opens the panel again.
        await _tap(tester, _title);
        expect(find.byKey(const Key('home-ask')), findsOneWidget);
        expect(c.read(simpleMessagesProvider).where(_isAsk), isEmpty);
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: while the question has the Stop of a mount that goes Home there is no second one, and one comes when it is closed',
      (tester) async {
        final rig = FakeRig();
        final link = RigLink();
        final c = await _ask(tester, look, rig, _asks[2], link: link);
        final second = find.byKey(const Key('simple-stop-mount'));
        await _sendHome(tester, c, rig);
        link.send('telescope.slew_started');
        await settle(tester);
        expect(find.byKey(const Key('home-ask')), findsOneWidget);
        expect(second, findsNothing);
        // Settings takes the panel's place: the question is a message.
        expect(
          await follow(
            tester,
            look,
            const Way(['tip:Settings'], shows: '#simple-menu'),
          ),
          isNull,
        );
        expect(c.read(simpleMessagesProvider).where(_isAsk), hasLength(1));
        expect(_button('Stop the mount'), findsOneWidget);
        expect(second, findsNothing);
        await _tap(tester, _button('Cancel'));
        expect(c.read(simpleMessagesProvider).where(_isAsk), isEmpty);
        expect(second.hitTestable(), findsOneWidget);
        await closeLook(tester, c);
      },
    );
  }

  testWidgets(
    'Simple on a phone: turning it keeps the question, and a yes still goes through',
    (tester) async {
      final rig = FakeRig();
      final c = await _ask(tester, Look.phone, rig, _asks[1]);
      tester.view.physicalSize = const Size(844, 390);
      await settle(tester);
      expect(find.byKey(const Key('home-ask')), findsOneWidget);
      await _tap(tester, _button("Yes, it's at Home"));
      expect(rig.told.where((p) => p == _confirm), hasLength(1));
      expect(rig.told.where((p) => p == _home), hasLength(2));
      await closeLook(tester, c);
    },
  );

  for (final look in [Look.simple, Look.phone]) {
    testWidgets(
      '${look.title}: with a plan on the rig, Send it Home asks about it in the same place',
      (tester) async {
        final rig = FakeRig();
        final c = await _ask(tester, look, rig, _asks[0]);
        // Someone started it since.
        rig.answers['/api/v1/sequences'] = {
          'items': [
            {
              'id': 'run',
              'name': 'Horsehead',
              'created_utc': '2026-12-30T00:00:00Z',
              'current_run_state': 'running',
            },
          ],
          'has_more': false,
        };
        await tester.runAsync(() => c.read(rigRunsProvider.notifier).refresh());
        await settle(tester);
        await _says(tester, c, rig, _wire(atHome: false, unverified: true));
        await _tap(tester, _button('Send it Home'));
        expect(find.byType(Dialog), findsNothing);
        expect(
          find.textContaining('A plan is running').hitTestable(),
          findsOneWidget,
        );
        expect(rig.told, isNot(contains(_home)));
        // No: back to the question.
        await _tap(tester, _button('Cancel'));
        await _tap(tester, _button('Send it Home'));
        await _tap(tester, _button('Home anyway'));
        expect(rig.told.where((p) => p == _home), hasLength(1));
        await closeLook(tester, c);
      },
    );
  }

  testWidgets(
    'Simple: the full Mount page asks in the page, with Stop and Emergency Stop in reach',
    (tester) async {
      final rig = FakeRig();
      final c = await _ask(tester, Look.simple, rig, _fullPage);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byKey(const Key('home-ask')), findsOneWidget);
      await _sendHome(tester, c, rig);
      await _tap(tester, _button('Stop the mount'));
      expect(rig.told.where((p) => p == _abort), hasLength(1));
      await _hold(tester, rig);
      await closeLook(tester, c);
    },
  );

  testWidgets('changing the look closes the question and sends nothing', (
    tester,
  ) async {
    final rig = FakeRig();
    final c = await _ask(tester, Look.simple, rig, _asks[0]);
    await c.read(simpleModeProvider.notifier).set(false);
    await settle(tester);
    expect(c.read(mountHomeAskProvider), isNull);
    expect(_title, findsNothing);
    expect(rig.told.where((p) => p == _slew), hasLength(1));
    expect(rig.told, isNot(contains(_confirm)));
    await closeLook(tester, c);
  });

  for (final (look, ask) in [(Look.simple, _asks[0]), (Look.full, _standard)]) {
    testWidgets(
      '${look.title}: a Stop that fails after the question was closed is told too',
      (tester) async {
        final rig = FakeRig();
        final c = await _ask(tester, look, rig, ask);
        await _sendHome(tester, c, rig);
        // Closed while the stop is on its way, and the answer never comes.
        rig.lost[_abort] = c.read(mountHomeAskProvider.notifier).cancel;
        await _tap(tester, _button('Stop the mount'));
        expect(find.byKey(const Key('home-ask')), findsNothing);
        expect(
          find
              .textContaining('The stop failed. The mount may still move.')
              .hitTestable(),
          findsOneWidget,
        );
        await closeLook(tester, c);
      },
    );
  }

  testWidgets(
    'Simple: another pick on the sky closes the question of a go to',
    (tester) async {
      final rig = FakeRig();
      final c = await _ask(tester, Look.simple, rig, _asks[0]);
      c
          .read(planetariumSelectionProvider.notifier)
          .set(
            const PlanetariumSelection(
              name: 'Kochab',
              kind: 'Star',
              raHours: 14.8,
              decDeg: 74,
              raJ2000Hours: 14.8,
              decJ2000Deg: 74.2,
              altDeg: 41,
              maxAltDeg: 57,
            ),
          );
      await settle(tester);
      expect(c.read(mountHomeAskProvider), isNull);
      expect(_title, findsNothing);
      expect(rig.told.where((p) => p == _slew), hasLength(1));
      await closeLook(tester, c);
    },
  );

  // Another Screen is picked, so nothing of the one that asked is left.
  for (final (ask, next, shows) in [
    (_asks[1], 'section:polarAlign', '#polar-align-start'),
    (_asks[2], 'section:focus', '#simple-focus-af-exposure-5'),
  ]) {
    testWidgets(
      'Simple: a yes in the message sends what ${ask.name}, closed by now, asked for',
      (tester) async {
        final rig = FakeRig();
        final c = await _ask(tester, Look.simple, rig, ask);
        expect(
          await follow(tester, Look.simple, Way([next], shows: shows)),
          isNull,
        );
        expect(find.byKey(const Key('home-ask')), findsNothing);
        await _tap(tester, _button("Yes, it's at Home"));
        expect(rig.told.where((p) => p == _confirm), hasLength(1));
        expect(rig.told.where((p) => p == ask.path), hasLength(2));
        await closeLook(tester, c);
      },
    );
  }

  testWidgets(
    'Simple: a start that fails after a yes, with its panel closed by now, is told in a message',
    (tester) async {
      final rig = FakeRig();
      final c = await _ask(tester, Look.simple, rig, _asks[2]);
      expect(
        await follow(
          tester,
          Look.simple,
          const Way(['section:focus'], shows: '#simple-focus-af-exposure-5'),
        ),
        isNull,
      );
      rig.refuse[_polar] = (500, 'the cable is out');
      await _tap(tester, _button("Yes, it's at Home"));
      expect(rig.told.where((p) => p == _polar), hasLength(2));
      expect(
        find.textContaining("Couldn't start", findRichText: true).hitTestable(),
        findsOneWidget,
      );
      await closeLook(tester, c);
    },
  );
}
