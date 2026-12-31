import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/widgets/album/album_card.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// #2464: in Simple Mode STOP stays lit, in its place and in use while a
/// window, a question, a card or a menu is open.

const _emergency = '/api/v1/server/emergency-stop';
const _telescope = '/api/v1/equipment/telescope';
const _guider = '/api/v1/equipment/guider';

/// Simple's shapes: a computer, a phone both ways and an upright tablet.
const _shapes = <(String, Look, Size)>[
  ('a computer', Look.simple, Size(1280, 900)),
  ('an upright phone', Look.phone, Size(390, 844)),
  ('a sideways phone', Look.phone, Size(844, 390)),
  ('an upright tablet', Look.simple, Size(820, 1180)),
];

FakeRig _rig() {
  final mount = rigAnswers()[_telescope]! as Map<String, Object?>;
  final guider = rigAnswers()[_guider]! as Map<String, Object?>;
  final tuning = rigAnswers()['$_guider/tuning']! as Map<String, Object?>;
  return FakeRig({
    _telescope: {
      ...mount,
      'runtime': {...mount['runtime']! as Map, 'at_home': true},
    },
    _guider: {
      ...guider,
      'runtime': {'state': 'stopped'},
    },
    '$_guider/tuning': {...tuning, 'darks_missing': true},
    '/api/v1/equipment/polaralign/status': {'state': 'idle'},
    '/api/v1/autofocus/state': {'state': 'idle'},
  });
}

/// A window of Simple Mode: what opens it, and what it shows.
typedef _Window = ({String name, List<String> presses, Finder shows});

final _windows = <_Window>[
  (
    name: 'the clocks of Imaging hours',
    presses: ['section:best', '#best-filter', '#best-window-pick'],
    shows: find.byType(TimePickerDialog),
  ),
  (
    name: 'the guide darks',
    presses: ['section:guide', '#guiding-step-darks'],
    shows: find.byKey(const Key('guide-darks-dialog')),
  ),
  (
    name: 'the question before guiding starts',
    presses: ['section:guide', '#guiding-step-start'],
    shows: find.byKey(const Key('guiding-step-ask')),
  ),
  (
    name: 'the pole star question',
    presses: ['section:polarAlign', '#simple-shutter'],
    shows: find.byKey(const Key('simple-pole-star')),
  ),
  (
    name: 'a Sky Album card',
    presses: ['section:album', '#album-card-first'],
    shows: find.byType(AlbumCardBack),
  ),
];

final _stop = find.byType(EmergencyStopButton).hitTestable();

/// The app in Simple Mode with a window's button in view.
class _Simple {
  _Simple(this.tester, this.look, this.size);

  final WidgetTester tester;
  final Look look;
  final Size size;
  final rig = _rig();
  late final ProviderContainer app;

  final link = RigLink();

  Future<void> open({double text = 1}) async {
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    app = await showLook(tester, look, rig, size: size, socket: link.call);
    await settle(tester);
  }

  /// Goes to the page of [w] and opens it. The place of STOP just before is
  /// the answer.
  Future<Rect> show(_Window w) async {
    late Rect before;
    for (final (i, press) in w.presses.indexed) {
      final last = i == w.presses.length - 1;
      if (press.startsWith('section:')) {
        await tapInPhoneMenu(tester, 'companion-section-${press.substring(8)}');
        await settle(tester);
        continue;
      }
      final album = press == '#album-card-first';
      if (album && find.byType(AlbumCard).evaluate().isEmpty) {
        // Large text fills the first screen with what is above the cards.
        await tester.dragFrom(size.center(Offset.zero), const Offset(0, -300));
        await settle(tester);
      }
      final button = album
          ? find.byType(AlbumCard).first
          : find.byKey(Key(press.substring(1)));
      await tester.ensureVisible(button);
      await settle(tester);
      if (last) before = tester.getRect(_stop);
      await tester.tap(button);
      await settle(tester);
    }
    await settle(tester);
    expect(w.shows, findsOneWidget, reason: '${w.name} is open');
    return before;
  }

  /// Holds the STOP on the screen for its 2 seconds.
  Future<void> hold() async {
    final finger = await tester.startGesture(tester.getCenter(_stop));
    await tester.pump(const Duration(milliseconds: 1900));
    expect(find.text('HOLD').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await finger.up();
    await settle(tester);
  }

  int get stops => rig.told.where((p) => p == _emergency).length;

  Future<void> close() => closeLook(tester, app);
}

/// No part of a window or of its dimmed page lies over or under STOP.
void _clearOfStop(WidgetTester tester, Finder window) {
  final stop = tester.getRect(_stop);
  for (final e in [
    ...window.evaluate(),
    ...find.byType(ModalBarrier).hitTestable().evaluate(),
  ]) {
    final box = e.renderObject! as RenderBox;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    expect(rect.overlaps(stop), isFalse, reason: '$e');
  }
}

/// What a stop that failed says.
final _failed = find.textContaining('EMERGENCY STOP FAILED');

/// The rig says that the mount is about to flip, on a profile whose flip nobody
/// has confirmed.
void _flipComes(RigLink link) => link.send('sequence.progress', const {
  'sequence_id': 'seq-1',
  'run_id': 'run-1',
  'state': 'running',
  'reason_code': 'meridian',
  'meridian_wait_seconds_left': 636,
  'meridian_flip_unconfirmed': true,
});

void main() {
  setUpAll(prepareLooks);

  for (final (shape, look, size, text) in [
    for (final (shape, look, size) in _shapes) (shape, look, size, 1.0),
    ('an upright phone', Look.phone, const Size(390, 844), 2.0),
    ('a sideways phone', Look.phone, const Size(844, 390), 2.0),
  ]) {
    for (final w in _windows) {
      testWidgets(
        'on $shape, text ${text}x, one hold sends the stop over ${w.name}',
        (tester) async {
          final s = _Simple(tester, look, size);
          await s.open(text: text);
          final before = await s.show(w);
          expect(_stop, findsOneWidget);
          expect(tester.getRect(_stop), before, reason: 'STOP does not move');
          _clearOfStop(tester, w.shows);
          s.rig.told.clear();
          await s.hold();
          expect(s.stops, 1);
          expect(w.shows, findsOneWidget, reason: 'the window stays');
          expect(tester.takeException(), isNull);
          await s.close();
        },
      );
    }
  }

  for (final (shape, look, size) in _shapes) {
    testWidgets('on $shape one hold sends the stop over a menu', (
      tester,
    ) async {
      final s = _Simple(tester, look, size);
      await s.open();
      final before = tester.getRect(_stop);
      final page = tester.element(find.byType(Scaffold).first);
      showMenu<void>(
        context: page,
        position: RelativeRect.fromLTRB(size.width, size.height, 0, 0),
        items: [
          for (var i = 0; i < 4; i++) PopupMenuItem(child: Text('Choice $i')),
        ],
      ).ignore();
      await settle(tester);
      expect(find.text('Choice 0').hitTestable(), findsOneWidget);
      expect(tester.getRect(_stop), before);
      await s.hold();
      expect(s.stops, 1);
      expect(find.text('Choice 0'), findsOneWidget, reason: 'it stays open');
      // Beside it a press closes it, as ever.
      await tester.tapAt(const Offset(20, 80));
      await settle(tester);
      expect(find.text('Choice 0'), findsNothing);
      expect(tester.getRect(_stop), before);
      await s.close();
    });

    testWidgets('on $shape a window over a page of Simple Mode leaves STOP', (
      tester,
    ) async {
      final s = _Simple(tester, look, size);
      await s.open();
      expect(
        await follow(
          tester,
          look,
          const Way(['#simple-library'], shows: 'tip:Session actions'),
        ),
        isNull,
      );
      final before = tester.getRect(_stop);
      final page = tester.getRect(find.byTooltip('Session actions').first);
      final ask = _ask(tester);
      await settle(tester);
      expect(tester.getRect(_stop), before);
      expect(
        tester.getRect(find.byTooltip('Session actions').first),
        page,
        reason: 'the page under it does not move',
      );
      _clearOfStop(tester, find.byType(AlertDialog));
      await s.hold();
      expect(s.stops, 1);
      Navigator.of(tester.element(_sure)).pop();
      await ask;
      await settle(tester);
      expect(tester.getRect(_stop), before);
      await s.hold();
      expect(s.stops, 2);
      await s.close();
    });

    testWidgets('on $shape a keyboard lifts the window and STOP', (
      tester,
    ) async {
      final s = _Simple(tester, look, size);
      await s.open();
      _ask(tester).ignore();
      await settle(tester);
      final keyboard = size.height < 500 ? 200.0 : 336.0;
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await settle(tester);
      final top = size.height - keyboard;
      expect(tester.getRect(_stop).bottom, lessThanOrEqualTo(top));
      final yes = find.widgetWithText(TextButton, 'Yes');
      expect(tester.getRect(yes).bottom, lessThan(top));
      expect(yes.hitTestable(), findsOneWidget);
      _clearOfStop(tester, find.byType(AlertDialog));
      await s.hold();
      expect(s.stops, 1);
      expect(tester.takeException(), isNull);
      await s.close();
    });

    testWidgets(
      'on $shape a stop that failed says so over a window, clear of STOP, and Send again works',
      (tester) async {
        final s = _Simple(tester, look, size);
        await s.open();
        await s.show(_windows[1]);
        s.rig.refuse[_emergency] = (503, 'busy');
        // Many messages, opened, do not grow over STOP either.
        for (var i = 0; i < 12; i++) {
          s.app
              .read(simpleMessagesProvider.notifier)
              .show(SimpleMessageKind.warning, 'Warning $i');
        }
        await s.hold();
        expect(s.stops, 1);
        expect(_failed.hitTestable(), findsOneWidget);
        expect(_stop, findsOneWidget);
        _clearOfStop(
          tester,
          find.ancestor(
            of: _failed.hitTestable(),
            matching: find.byType(SingleChildScrollView),
          ),
        );
        s.rig.refuse.remove(_emergency);
        await tester.tap(find.text('Send again').hitTestable());
        await settle(tester);
        expect(s.stops, 2);
        expect(_failed, findsNothing);
        expect(_windows[1].shows, findsOneWidget);
        await s.close();
      },
    );
  }

  testWidgets('the second clock opens under a hold, and does not end it', (
    tester,
  ) async {
    final s = _Simple(tester, Look.phone, const Size(390, 844));
    await s.open();
    await s.show(_windows.first);
    final finger = await tester.startGesture(tester.getCenter(_stop));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('OK'));
    await settle(tester);
    expect(find.text('Imaging ends'), findsOneWidget);
    expect(s.stops, 0);
    await tester.pump(const Duration(milliseconds: 1000));
    expect(s.stops, 1);
    await finger.up();
    await settle(tester);
    expect(s.stops, 1);
    await s.close();
  });

  testWidgets('a window that closes does not end the hold', (tester) async {
    final s = _Simple(tester, Look.phone, const Size(390, 844));
    await s.open();
    await s.show(_windows[1]);
    final finger = await tester.startGesture(tester.getCenter(_stop));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Later'));
    await settle(tester);
    expect(_windows[1].shows, findsNothing);
    await tester.pump(const Duration(milliseconds: 1000));
    expect(s.stops, 1);
    await finger.up();
    await settle(tester);
    await s.hold();
    expect(s.stops, 2);
    await s.close();
  });

  testWidgets('a tap, a short press and a swipe on STOP send nothing', (
    tester,
  ) async {
    final s = _Simple(tester, Look.phone, const Size(390, 844));
    await s.open();
    await s.show(_windows[2]);
    await tester.tap(_stop);
    await settle(tester);
    final short = await tester.startGesture(tester.getCenter(_stop));
    await tester.pump(const Duration(milliseconds: 1900));
    await short.up();
    await tester.pump(const Duration(seconds: 3));
    await tester.drag(_stop, const Offset(-200, -100));
    await tester.drag(
      find.byKey(const Key('guiding-step-ask')),
      const Offset(150, 300),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(s.stops, 0);
    expect(_windows[2].shows, findsOneWidget, reason: 'none closes it');
    await s.close();
  });

  testWidgets('a phone that turns keeps the window and takes STOP along', (
    tester,
  ) async {
    final s = _Simple(tester, Look.phone, const Size(390, 844));
    await s.open();
    final upright = await s.show(_windows[1]);
    tester.view.physicalSize = const Size(844, 390);
    await settle(tester);
    expect(tester.getRect(_stop), isNot(upright));
    _clearOfStop(tester, _windows[1].shows);
    final over = tester.getRect(_stop);
    await s.hold();
    expect(s.stops, 1);
    await tester.tap(find.text('Later'));
    await settle(tester);
    expect(tester.getRect(_stop), over, reason: 'the place of the page');
    await s.close();
  });

  testWidgets('the window keeps its focus, Escape and a tap beside', (
    tester,
  ) async {
    final s = _Simple(tester, Look.simple, const Size(1280, 900));
    await s.open();
    _ask(tester).ignore();
    await settle(tester);
    bool typing() => tester
        .widget<EditableText>(find.byType(EditableText))
        .focusNode
        .hasFocus;
    expect(typing(), isTrue);
    await s.hold();
    expect(typing(), isTrue);
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final at = FocusManager.instance.primaryFocus!.context!;
      expect(at.findAncestorWidgetOfExactType<AlertDialog>(), isNotNull);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(_sure, findsNothing);
    _ask(tester).ignore();
    await settle(tester);
    await tester.tapAt(const Offset(20, 500));
    await settle(tester);
    expect(_sure, findsNothing);
    expect(s.stops, 1);
    await s.close();
  });

  testWidgets('a screen reader has the window and STOP, no more', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final s = _Simple(tester, Look.phone, const Size(390, 844));
    await s.open();
    await s.show(_windows[2]);
    expect(find.semantics.byLabel('Cancel'), findsOne);
    expect(find.semantics.byLabel('STOP'), findsOne);
    expect(find.semantics.byLabel('Sky Map'), findsNothing);
    // It cannot hold, so it presses twice.
    tester.semantics.tap(find.semantics.byLabel('STOP'));
    await settle(tester);
    expect(s.stops, 0);
    tester.semantics.tap(find.semantics.byLabel(RegExp('PRESS')));
    await settle(tester);
    expect(s.stops, 1);
    expect(_windows[2].shows, findsOneWidget);
    handle.dispose();
    await s.close();
  });

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: the flip alert comes during a hold and leaves Emergency Stop in use',
      (tester) async {
        final s = _Simple(tester, look, look.size);
        await s.open();
        s.app.read(profileGatePassedProvider.notifier).pass();
        await settle(tester);
        final before = tester.getRect(_stop);
        final alert = find.byKey(const Key('flip-alert-stop')).hitTestable();
        final finger = await tester.startGesture(before.center);
        await tester.pump(const Duration(milliseconds: 500));
        _flipComes(s.link);
        await settle(tester);
        expect(alert, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 1000));
        expect(s.stops, 1);
        await finger.up();
        await settle(tester);
        expect(tester.getRect(_stop), before);
        _clearOfStop(tester, find.byKey(const Key('flip-alert')));
        s.rig.refuse[_emergency] = (503, 'busy');
        final again = await tester.startGesture(tester.getCenter(_stop));
        await tester.pump(const Duration(milliseconds: 2100));
        await again.up();
        await settle(tester);
        expect(s.stops, 2);
        expect(_failed.hitTestable(), findsWidgets);
        s.rig.refuse.remove(_emergency);
        await tester.tap(find.text('Send again').hitTestable().first);
        await settle(tester);
        expect(s.stops, 3);
        expect(alert, findsOneWidget);
        await s.close();
      },
    );

    testWidgets(
      '${look.title}: a screen reader stops everything over the flip alert with a second press',
      (tester) async {
        final handle = tester.ensureSemantics();
        final s = _Simple(tester, look, look.size);
        await s.open();
        s.app.read(profileGatePassedProvider.notifier).pass();
        await settle(tester);
        _flipComes(s.link);
        await settle(tester);
        expect(find.byKey(const Key('flip-alert')), findsOneWidget);
        tester.semantics.tap(
          find.semantics.byLabel(look == Look.full ? 'Emergency Stop' : 'STOP'),
        );
        await settle(tester);
        expect(s.stops, 0);
        tester.semantics.tap(
          find.semantics.byLabel(
            RegExp(r'press\s+again', caseSensitive: false),
          ),
        );
        await settle(tester);
        expect(s.stops, 1);
        handle.dispose();
        await s.close();
      },
    );
  }

  testWidgets('a message of Standard Mode does not cover STOP after a switch', (
    tester,
  ) async {
    final app = await showLook(
      tester,
      Look.full,
      _rig(),
      launch: true,
      size: const Size(1280, 900),
    );
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
      ..showSnackBar(const SnackBar(content: Text('The plan was saved')))
      ..showSnackBar(
        SnackBar(
          content: const Text('Could not save the plan'),
          action: SnackBarAction(label: 'Try again', onPressed: () {}),
        ),
      );
    await settle(tester);
    expect(find.byType(SnackBar), findsOneWidget);
    await tester.tap(find.byKey(const Key('switch-look')));
    await settle(tester);
    expect(find.byType(SnackBar), findsNothing);
    expect(_stop, findsOneWidget);
    final stop = tester.getRect(_stop);
    for (final at in [stop.topLeft, stop.bottomLeft, stop.bottomRight]) {
      final inside = Offset.lerp(at, stop.center, 0.2)!;
      expect(
        tester
            .hitTestOnBinding(inside)
            .path
            .any((e) => e.target == tester.renderObject(_stop)),
        isTrue,
      );
    }
    // What it said is not lost: it is a message there.
    expect(find.text('The plan was saved').hitTestable(), findsOneWidget);
    expect(find.text('Could not save the plan').hitTestable(), findsOneWidget);
    expect(find.text('Try again').hitTestable(), findsOneWidget);
    await closeLook(tester, app);
  });

  testWidgets('no window of the start screens has a STOP', (tester) async {
    final app = await showLook(tester, Look.simple, FakeRig(), launch: true);
    app.read(serverChooserRequestedProvider.notifier).request();
    await settle(tester);
    _ask(tester).ignore();
    await settle(tester);
    expect(_sure, findsOneWidget);
    expect(find.byType(EmergencyStopButton), findsNothing);
    await closeLook(tester, app);
  });
}

final _sure = find.text('Sure?');

/// Any other window: a question with a field in it.
Future<void> _ask(WidgetTester tester) => showDialog<void>(
  context: tester.element(find.byType(Scaffold).last),
  builder: (context) => const AlertDialog(
    scrollable: true,
    title: Text('Sure?'),
    content: TextField(autofocus: true),
    actions: [TextButton(onPressed: null, child: Text('Yes'))],
  ),
);
