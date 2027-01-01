import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/state/equipment/awaited_answers.dart';
import 'package:openastroara/state/equipment/rotator_state.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart' show EquipmentDeviceType;
import 'package:openastroara/state/ws/ws_providers.dart' show serverLinkUpProvider;
import 'package:openastroara/widgets/adaptive_controls.dart' show AdaptiveProgressIndicator;
import 'package:openastroara/widgets/equipment/equipment_connection_card.dart' show EquipmentConnectionCard;
import 'package:openastroara/widgets/equipment/equipment_status_chip.dart' show TopEquipmentChips;
import 'package:openastroara/widgets/equipment/kept_device_part.dart' show KeptDevicePart;
import 'package:openastroara/widgets/equipment/stops_mount.dart' show StopsMount;
import 'package:openastroara/widgets/equipment/switch_device_body.dart' show SwitchDeviceBody;
import 'package:openastroara/widgets/resume_refresh_listener.dart' show ResumeRefreshListener;
import 'package:openastroara/widgets/settings/settings_row.dart' show SettingsSectionHeader;
import 'package:openastroara/widgets/status_indicator.dart' show StatusLevel;

import 'fake_rig.dart';
import 'looks.dart';
import 'old_readings_rig.dart';
import 'way_in.dart';

/// #2502 — the app or its link came back, and the rig has not said yet how its
/// devices are: what was shown before is old until it has.

/// The app was out of sight and is in front again.
void _sleep(WidgetTester tester) => const [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
].forEach(tester.binding.handleAppLifecycleStateChanged);

/// How the app comes back.
final _returns = <String, Future<void> Function(WidgetTester, RigLink)>{
  'after a sleep': (tester, _) async => _sleep(tester),
  'after a lost link': (tester, link) async {
    link.drop();
    await settle(tester);
    link.comeBack();
    // Just until it is up: a read held for longer than 10 s is a failed one.
    final app = ProviderScope.containerOf(tester.element(find.byType(ResumeRefreshListener)));
    while (!app.read(serverLinkUpProvider)) {
      await tester.pump(const Duration(seconds: 1));
    }
  },
};

/// [device] answers its reads only once the result is done.
Completer<void> _hold(FakeRig rig, String device) {
  final answer = Completer<void>();
  rig.slowReads[devicePath(device)] = answer.future;
  return answer;
}

Finder _in(Finder place, String words) =>
    find.descendant(of: place, matching: find.textContaining(words));

/// Those of [found] that a person can see: an awaited part of a page keeps its
/// room, unseen.
Finder _shown(Finder found) => _Shown(found);

class _Shown extends ChainedFinder {
  _Shown(super.parent);

  @override
  String get description => '${parent.describeMatch(Plurality.many)} (shown)';

  @override
  Iterable<Element> filter(Iterable<Element> parentCandidates) => parentCandidates.where(Visibility.of);
}

List<StatusLevel> _chips(WidgetTester tester) =>
    TopEquipmentChips.levels(tester.element(find.byType(Consumer).first) as WidgetRef);

void main() {
  setUpAll(prepareLooks);

  for (final MapEntry(key: how, value: comeBack) in _returns.entries) {
    testWidgets('Simple: $how no device window shows a state until its device answers', (tester) async {
      for (final MapEntry(key: device, value: state) in deviceStates.entries) {
        final link = RigLink();
        final rig = FakeRig(busyRig);
        final shell = await showLook(tester, Look.phone, rig, socket: link.call);
        await openDevice(tester, shell, device);
        final window = deviceWindow(device);
        expect(_in(window, state), findsWidgets, reason: device);

        final answer = _hold(rig, device);
        await comeBack(tester, link);
        await settle(tester);
        expect(_in(window, state), findsNothing, reason: device);
        expect(_in(window, 'Reading…'), findsOneWidget, reason: device);

        answer.complete();
        await settle(tester);
        expect(_in(window, state), findsWidgets, reason: '$device, answered');
        await closeLook(tester, shell);
      }
    });

    testWidgets('Full: $how no device page shows a state until its device answers', (tester) async {
      for (final device in [
        'camera', 'mount', 'focuser', 'filterwheel', 'rotator', 'flat',
        'weather', 'safety', 'dome', 'switch', //
      ]) {
        final link = RigLink();
        final rig = FakeRig(busyRig);
        final shell = await showLook(tester, Look.full, rig, socket: link.call);
        await openDevice(tester, shell, device);
        final connected = _shown(find.text('Connected'));
        expect(connected, findsWidgets, reason: device);

        final answer = _hold(rig, device);
        await comeBack(tester, link);
        await settle(tester);
        expect(connected, findsNothing, reason: device);

        answer.complete();
        await settle(tester);
        expect(connected, findsWidgets, reason: '$device, answered');
        await closeLook(tester, shell);
      }
    });

    testWidgets('$how the guider page, the strip and the lines do not say Guiding until the guider answers', (
      tester,
    ) async {
      for (final look in [Look.full, Look.phone]) {
        final link = RigLink();
        final rig = FakeRig();
        final shell = await showLook(tester, look, rig, socket: link.call);
        if (look == Look.full) await openDevice(tester, shell, 'guider');
        final guiding = find.textContaining('Guiding').hitTestable();
        final before = guiding.evaluate().length;
        final answer = _hold(rig, 'guider');
        await comeBack(tester, link);
        await settle(tester);
        await tester.pump(const Duration(seconds: 2));
        final waiting = guiding.evaluate().length;
        expect(waiting, lessThan(before), reason: look.title);
        answer.complete();
        await settle(tester);
        await tester.pump(const Duration(seconds: 2));
        expect(guiding.evaluate().length, before, reason: look.title);
        await closeLook(tester, shell);
      }
    });

    for (final look in [Look.full, Look.phone]) {
      testWidgets('${look.title}: $how Monitor says Last known until the devices answer', (tester) async {
        final link = RigLink();
        final rig = FakeRig();
        final shell = await showLook(tester, look, rig, socket: link.call);
        if (look == Look.full) {
          expect(await follow(tester, look, const Way(['Monitor'], shows: '#simple-monitor')), isNull);
        } else {
          await tapInPhoneMenu(tester, 'companion-section-monitor');
        }
        await settle(tester);
        final monitor = find.byKey(const Key('simple-monitor'));
        expect(_in(monitor, 'Last known'), findsNothing);
        final answers = [for (final d in ['safety', 'guider', 'mount', 'camera']) _hold(rig, d)];
        await comeBack(tester, link);
        await settle(tester);
        expect(_in(monitor, 'Last known'), findsWidgets);
        expect(find.descendant(of: monitor, matching: find.text('Safe')), findsNothing);
        for (final answer in answers) {
          answer.complete();
        }
        await settle(tester);
        await tester.pump(const Duration(seconds: 2));
        expect(_in(monitor, 'Last known'), findsNothing);
        expect(find.descendant(of: monitor, matching: find.text('Safe')), findsOneWidget);
        await closeLook(tester, shell);
      });
    }

    testWidgets('$how a moving device keeps its Stop until it answers, and it stops', (tester) async {
      for (final look in [Look.phone, Look.full]) {
        for (final (device, command) in [('rotator', 'halt'), ('dome', 'abort')]) {
          final link = RigLink();
          final rig = FakeRig(busyRig);
          final shell = await showLook(tester, look, rig, socket: link.call);
          await openDevice(tester, shell, device);
          final answer = _hold(rig, device);
          await comeBack(tester, link);
          await settle(tester);
          final stop = look == Look.full
              ? _shown(find.widgetWithText(OutlinedButton, 'Stop'))
              : find.byKey(const Key('simple-old-reading-stop'));
          expect(stop, findsOneWidget, reason: '${look.title}, $device');
          await tester.ensureVisible(stop);
          await tester.pump();
          rig.told.clear();
          await tester.tap(stop);
          await settle(tester);
          expect(
            rig.told.where((p) => p.startsWith(devicePath(device)) && p.contains(command)),
            hasLength(1),
            reason: '${look.title}, $device',
          );
          answer.complete();
          await settle(tester);
          await closeLook(tester, shell);
        }
      }
    });
  }

  for (final MapEntry(key: how, value: comeBack) in _returns.entries) {
    testWidgets('$how a read that was under way before is no answer', (tester) async {
      for (final (device, type, read) in <(String, EquipmentDeviceType, Future<void> Function(ProviderContainer))>[
        ('rotator', EquipmentDeviceType.rotator, (app) => app.read(rotatorProvider.notifier).refresh()),
        ('switch', EquipmentDeviceType.switchDevice, (app) => app.read(switchListProvider.notifier).refresh()),
        ('guider', EquipmentDeviceType.guider, (app) => app.read(guiderStatusProvider.notifier).refresh()),
      ]) {
        final link = RigLink();
        final rig = FakeRig();
        final app = await showLook(tester, Look.phone, rig, socket: link.call);
        await settle(tester);
        bool awaits() => app.read(awaitedAnswersProvider.notifier).awaits(type);
        expect(awaits(), isFalse, reason: device);
        final before = _hold(rig, device);
        rig.asked.clear();
        unawaited(read(app));
        await settle(tester);
        expect(rig.asked, contains(devicePath(device)), reason: '$device is being read');
        final after = _hold(rig, device);
        rig.asked.clear();
        await comeBack(tester, link);
        await settle(tester);
        expect(rig.asked, contains(devicePath(device)), reason: '$device is read at once');
        before.complete();
        await settle(tester);
        expect(awaits(), isTrue, reason: device);
        after.complete();
        await settle(tester);
        expect(awaits(), isFalse, reason: device);
        await closeLook(tester, app);
      }
    });
  }

  testWidgets('Full: the Mount page offers no move until the mount answers', (tester) async {
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig, socket: RigLink().call);
    await openDevice(tester, shell, 'mount');
    final pad = _shown(find.byWidgetPredicate((w) => '${w.runtimeType}' == '_ManualMovePad'));
    expect(pad, findsOneWidget);
    final answer = _hold(rig, 'mount');
    _sleep(tester);
    await settle(tester);
    expect(pad, findsNothing);
    answer.complete();
    await settle(tester);
    expect(pad, findsOneWidget);
    await closeLook(tester, shell);
  });

  for (final (how, comeBack, answers) in [
    ('after a sleep', _returns['after a sleep']!, true),
    ('after a lost link', _returns['after a lost link']!, true),
    ('after a sleep when the answer fails', _returns['after a sleep']!, false),
  ]) {
    testWidgets('Full: typed text is still there $how', (
      tester,
    ) async {
      for (final (device, label) in [
        ('focuser', 'Target'),
        ('rotator', 'Angle (°)'),
        ('dome', 'Azimuth (°)'),
        ('camera', 'Custom (°C)'),
        ('mount', 'RA (h, JNow)'),
      ]) {
        final link = RigLink();
        final rig = FakeRig();
        final shell = await showLook(tester, Look.full, rig, socket: link.call, size: const Size(1400, 2400));
        await openDevice(tester, shell, device);
        final field = find.widgetWithText(TextField, label);
        await tester.enterText(field, '12');
        final answer = _hold(rig, device);
        await comeBack(tester, link);
        await settle(tester);
        if (answers) {
          answer.complete();
        } else {
          rig.slowReads.clear();
          rig.silent.add(devicePath(device));
          answer.completeError(const SocketException('no answer'));
          await passTime(tester, link, const Duration(seconds: 80));
          expect(find.textContaining("Couldn't read"), findsOneWidget, reason: device);
          expect(field, findsNothing, reason: device);
          rig.silent.clear();
          await passTime(tester, link, const Duration(seconds: 20));
        }
        await settle(tester);
        expect(tester.widget<TextField>(field).controller!.text, '12', reason: device);
        await closeLook(tester, shell);
      }
    });
  }

  for (final MapEntry(key: how, value: comeBack) in _returns.entries) {
    for (final size in const [Size(390, 560), Size(667, 300)]) {
      testWidgets('Simple, $size: $how a device window is where it was once its device answers', (tester) async {
        for (final device in ['mount', 'dome']) {
          final link = RigLink();
          final rig = FakeRig();
          final shell = await showLook(tester, Look.phone, rig, socket: link.call, size: size);
          await openDevice(tester, shell, device);
          final page = Scrollable.of(tester.element(deviceWindow(device))).position;
          page.jumpTo(page.maxScrollExtent);
          await settle(tester);
          final before = page.pixels;
          expect(before, greaterThan(20), reason: device);
          final answer = _hold(rig, device);
          await comeBack(tester, link);
          await settle(tester);
          expect(find.text('Reading…').hitTestable(), findsWidgets, reason: device);
          answer.complete();
          await settle(tester);
          expect(page.pixels, before, reason: device);
          await closeLook(tester, shell);
        }
      });
    }
  }

  testWidgets('Full: after a sleep a page in a small window keeps its place, its text and the keyboard', (tester) async {
    for (final size in const [Size(900, 500), Size(700, 1000)]) {
      for (final (device, label) in [
        ('mount', 'RA (h, JNow)'),
        ('focuser', 'Target'),
      ]) {
        final rig = FakeRig();
        final shell = await showLook(tester, Look.full, rig, socket: RigLink().call, size: size);
        await openDevice(tester, shell, device);
        final field = find.widgetWithText(TextField, label);
        await tester.scrollUntilVisible(
          field,
          100,
          scrollable: find.byWidget(
            Scrollable.of(tester.element(find.byWidgetPredicate((w) => w is EquipmentConnectionCard))).widget,
          ),
        );
        await tester.enterText(field, '12');
        await settle(tester);
        final page = Scrollable.of(tester.element(field)).position;
        final (before, why) = (page.pixels, '$device, $size');
        bool typing() => tester.testTextInput.isVisible && tester.testTextInput.hasAnyClients;
        expect(typing(), isTrue, reason: why);

        final answer = _hold(rig, device);
        _sleep(tester);
        await settle(tester);
        expect(page.pixels, before, reason: why);
        expect(typing(), isTrue, reason: why);
        expect(field.hitTestable(), findsNothing, reason: why);
        // Nor is a button there that Tab and Enter reach.
        rig.told.clear();
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          final focus = FocusManager.instance.primaryFocus!.context!;
          expect(
            focus.findAncestorWidgetOfExactType<KeptDevicePart>() == null || focus.findAncestorWidgetOfExactType<StopsMount>() != null,
            isTrue,
            reason: '$why, Tab $i',
          );
        }

        answer.complete();
        await settle(tester);
        expect(page.pixels, before, reason: why);
        expect(tester.widget<TextField>(field).controller!.text, '12', reason: why);
        expect(field.hitTestable(), findsOneWidget, reason: why);
        await closeLook(tester, shell);
      }
    }
  });

  testWidgets('Full: Enter presses no button that had the focus before a sleep until the mount answers', (tester) async {
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig, socket: RigLink().call, size: const Size(1400, 2400));
    await openDevice(tester, shell, 'mount');
    await tester.enterText(find.widgetWithText(TextField, 'RA (h, JNow)'), '5');
    await tester.enterText(find.widgetWithText(TextField, 'Dec (°, JNow)'), '20');
    Future<void> enter() async {
      rig.told.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
    }

    void focusGoTo() => Focus.of(tester.element(find.text('GoTo'))).requestFocus();
    focusGoTo();
    await tester.pump();
    final answer = _hold(rig, 'mount');
    _sleep(tester);
    await settle(tester);
    await enter();
    expect(rig.told, isEmpty);
    answer.complete();
    await settle(tester);
    focusGoTo();
    await tester.pump();
    await enter();
    expect(rig.told, ['${devicePath('mount')}/slew'], reason: 'the same key starts it once the mount answered');
    await closeLook(tester, shell);
  });

  testWidgets('Full: no device page gets shorter or moves while its device is awaited after a sleep', (tester) async {
    final ports = [
      for (var i = 0; i < 24; i++)
        {'id': i, 'name': 'Port $i', 'value': 0, 'min': 0, 'max': 1, 'can_write': true},
    ];
    for (final device in [
      'camera', 'mount', 'focuser', 'filterwheel', 'rotator', 'flat',
      'weather', 'safety', 'dome', 'guider', 'switch', //
    ]) {
      final rig = FakeRig();
      rig.answers[devicePath('safety')] = {
        ...rig.answers[devicePath('safety')]! as Map<String, Object?>,
        'safe': false,
      };
      final switches = rig.answers[devicePath('switch')]! as List<Object?>;
      rig.answers[devicePath('switch')] = [
        for (final s in switches) {...s! as Map<String, Object?>, 'ports': ports},
      ];
      final shell = await showLook(
        tester,
        Look.full,
        rig,
        socket: RigLink().call,
        size: const Size(900, 500),
      );
      await openDevice(tester, shell, device);
      final page = Scrollable.of(tester.element(find.byType(SettingsSectionHeader).last)).position;
      // The list knows its length once its end is built.
      for (var i = 0; i < 3; i++) {
        page.jumpTo(page.maxScrollExtent);
        await settle(tester);
      }
      final before = (page.pixels, page.maxScrollExtent);
      final answer = _hold(rig, device);
      _sleep(tester);
      await settle(tester);
      expect((page.pixels, page.maxScrollExtent), before, reason: device);
      answer.complete();
      await settle(tester);
      expect((page.pixels, page.maxScrollExtent), before, reason: '$device, answered');
      await closeLook(tester, shell);
    }
  });

  testWidgets('Full: a setting below the guider card stays in its place while the guider is awaited', (tester) async {
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig, socket: RigLink().call, size: const Size(900, 700));
    await openDevice(tester, shell, 'guider');
    final host = find.text('Host');
    final before = tester.getTopLeft(host);
    final answer = _hold(rig, 'guider');
    _sleep(tester);
    await settle(tester);
    expect(tester.getTopLeft(host), before);
    expect(_shown(find.text('Guiding')), findsNothing);
    answer.complete();
    await settle(tester);
    expect(tester.getTopLeft(host), before);
    await closeLook(tester, shell);
  });

  testWidgets('Full: no switch takes a command until the switches answer, and the wheel is in view', (tester) async {
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig, socket: RigLink().call);
    await openDevice(tester, shell, 'switch');
    final port = find.descendant(of: find.byType(SwitchDeviceBody), matching: find.byType(Switch)).first;
    final answer = _hold(rig, 'switch');
    _sleep(tester);
    await settle(tester);
    expect(_shown(find.text('Dew A')), findsNothing);
    expect(find.byType(AdaptiveProgressIndicator).hitTestable(), findsNothing, reason: 'a drag goes through it');
    expect(_shown(find.byType(AdaptiveProgressIndicator)), findsOneWidget);
    rig.told.clear();
    await tester.tap(port, warnIfMissed: false);
    await settle(tester);
    expect(rig.told, isEmpty);
    answer.complete();
    await settle(tester);
    await tester.tap(port);
    await settle(tester);
    expect(rig.told, hasLength(1));
    await closeLook(tester, shell);
  });

  testWidgets('a read that fails just after a sleep is asked again twice, soon, and then with the poll', (tester) async {
    for (final device in ['mount', 'safety', 'switch', 'guider']) {
      final rig = FakeRig();
      final link = RigLink();
      // Simple reads the guider each 2 s by itself.
      final shell = await showLook(tester, Look.full, rig, socket: link.call);
      await openDevice(tester, shell, device);
      int asked() => rig.asked.where((p) => p == devicePath(device)).length;
      rig.silent.add(devicePath(device));
      rig.asked.clear();
      _sleep(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final first = asked();
      await tester.pump(const Duration(seconds: 9));
      expect(asked() - first, 2, reason: device);
      await closeLook(tester, shell);

      // One read lost, the rig well: no wait for the poll.
      final (rig2, link2) = (FakeRig(), RigLink());
      final again = await showLook(tester, Look.phone, rig2, socket: link2.call);
      await openDevice(tester, again, device);
      final window = deviceWindow(device);
      rig2.silent.add(devicePath(device));
      _sleep(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_in(window, 'Reading…'), findsOneWidget, reason: device);
      rig2.silent.clear();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_in(window, 'Reading…'), findsNothing, reason: device);
      await closeLook(tester, again);
    }
  });

  testWidgets('Full: another device of the type that answers after a sleep does not get the typed text', (
    tester,
  ) async {
    for (final (device, label) in [('mount', 'RA (h, JNow)'), ('focuser', 'Target')]) {
      final rig = FakeRig();
      final shell = await showLook(
        tester,
        Look.full,
        rig,
        socket: RigLink().call,
        size: const Size(1400, 2400),
      );
      await openDevice(tester, shell, device);
      final field = find.widgetWithText(TextField, label);
      await tester.enterText(field, '12');
      final answer = _hold(rig, device);
      _sleep(tester);
      await settle(tester);
      rig.answers[devicePath(device)] = {
        ...rig.answers[devicePath(device)]! as Map<String, Object?>,
        'device_id': 'another',
        'name': 'Another one',
      };
      answer.complete();
      await settle(tester);
      expect(tester.widget<TextField>(field).controller!.text, isNot('12'), reason: device);
      await closeLook(tester, shell);
    }
  });

  for (final size in const [Size(390, 844), Size(844, 390)]) {
    testWidgets('Simple, $size: no Park on a mount that was unparking until it answers', (tester) async {
      final rig = FakeRig(answersWith({
        'mount': {'state': 'unparking'},
      }));
      final shell = await showLook(tester, Look.phone, rig, socket: RigLink().call, size: size);
      await openDevice(tester, shell, 'mount');
      final answer = _hold(rig, 'mount');
      _sleep(tester);
      await settle(tester);
      expect(_in(deviceWindow('mount'), 'Reading…'), findsOneWidget);
      expect(find.byKey(const Key('simple-mount-park-parked')), findsNothing);
      answer.complete();
      await settle(tester);
      await closeLook(tester, shell);
    });
  }

  for (final look in Look.values) {
    testWidgets('${look.title}: Park stays until the mount answers, not after failed reads or without the link', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call);
      await openDevice(tester, shell, 'mount');
      final park = look == Look.full
          ? _shown(find.widgetWithText(OutlinedButton, 'Park'))
          : find.byKey(const Key('simple-mount-park-parked'));
      expect(park, findsOneWidget);
      rig.silent.add(devicePath('mount'));
      _sleep(tester);
      await settle(tester);
      expect(park, findsOneWidget);
      await passTime(tester, link, const Duration(seconds: 80));
      expect(park, findsNothing, reason: 'the reads failed');
      rig.silent.clear();
      await passTime(tester, link, const Duration(seconds: 20));
      expect(park, findsOneWidget);
      await dropLink(tester, link);
      expect(park, findsNothing, reason: 'no link');

      final answer = _hold(rig, 'mount');
      await _returns['after a lost link']!(tester, link);
      await settle(tester);
      await tester.ensureVisible(park);
      await tester.pump();
      rig.told.clear();
      await tester.tap(park);
      await settle(tester);
      expect(rig.told, contains('${devicePath('mount')}/park'));
      answer.complete();
      await settle(tester);
      await closeLook(tester, shell);
    });
  }

  testWidgets('Full: the Switches page offers no Reconnect until the switches answer', (tester) async {
    final switches = rigAnswers()[devicePath('switch')]! as List<Object?>;
    final rig = FakeRig({
      devicePath('switch'): [
        for (final s in switches) {...s! as Map<String, Object?>, 'state': 'disconnected'},
      ],
    });
    final shell = await showLook(tester, Look.full, rig, socket: RigLink().call);
    await openDevice(tester, shell, 'switch');
    final reconnect = _shown(find.widgetWithText(TextButton, 'Reconnect'));
    expect(reconnect, findsOneWidget);
    final answer = _hold(rig, 'switch');
    _sleep(tester);
    await settle(tester);
    expect(reconnect, findsNothing);
    answer.complete();
    await settle(tester);
    expect(reconnect, findsOneWidget);
    await closeLook(tester, shell);
  });

  for (final look in Look.values) {
    testWidgets('${look.title}: a chip is blue until its device answers, and gear that is not there stays grey', (
      tester,
    ) async {
      final rig = FakeRig()..answers.remove(devicePath('dome'));
      final shell = await showLook(tester, look, rig, socket: RigLink().call);
      final before = _chips(tester);
      expect(before[0], StatusLevel.connected);
      expect(before.last, StatusLevel.disconnected);
      final answers = [for (final d in ['camera', 'guider', 'switch', 'dome']) _hold(rig, d)];
      _sleep(tester);
      await settle(tester);
      final waiting = _chips(tester);
      expect([waiting[0], waiting[2], waiting[7]], everyElement(StatusLevel.info));
      expect(waiting.last, StatusLevel.disconnected);
      for (final answer in answers) {
        answer.complete();
      }
      await settle(tester);
      expect(_chips(tester), before);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: a window that only lost the focus keeps its state', (tester) async {
      final link = RigLink();
      final rig = FakeRig(busyRig);
      final shell = await showLook(tester, look, rig, socket: link.call);
      await openDevice(tester, shell, 'weather');
      final shown = find.textContaining('Humidity');
      expect(shown, findsWidgets);
      final answer = _hold(rig, 'weather');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(shown, findsWidgets);
      answer.complete();
      await settle(tester);
      await closeLook(tester, shell);
    });
  }

  testWidgets('a device that does not answer after a sleep goes from Reading… to read failed once, and back at its answer', (
    tester,
  ) async {
    final answers = rigAnswers();
    for (final (device, state) in [
      ('rotator', 'connected'),
      for (final device in ['rotator', 'switch', 'guider']) (device, 'disconnected'),
    ]) {
      final link = RigLink();
      final rig = FakeRig({
        devicePath(device): switch (answers[devicePath(device)]!) {
          final List<Object?> all => [
            for (final one in all) {...one! as Map<String, Object?>, 'state': state},
          ],
          final one => {...one as Map<String, Object?>, 'state': state},
        },
      });
      final shell = await showLook(tester, Look.phone, rig, socket: link.call);
      await openDevice(tester, shell, device);
      final window = deviceWindow(device);
      final failed = find.textContaining(RegExp('read failed|Could not reach'));
      rig.silent.add(devicePath(device));
      _sleep(tester);
      final said = <String>[];
      for (var s = 0; s < 80; s++) {
        if (s % 20 == 0) link.send('heartbeat');
        await tester.pump(const Duration(seconds: 1));
        final now = _in(window, 'Reading…').evaluate().isNotEmpty
            ? 'reading'
            : find.descendant(of: window, matching: failed).evaluate().isNotEmpty
            ? 'failed'
            : 'a state';
        if (said.lastOrNull != now) said.add(now);
      }
      expect(said, ['reading', 'failed'], reason: '$device, $state');
      rig.silent.clear();
      await passTime(tester, link, const Duration(seconds: 20));
      expect(_in(window, 'Reading…'), findsNothing, reason: '$device, $state');
      expect(find.descendant(of: window, matching: failed), findsNothing, reason: '$device, $state');
      await closeLook(tester, shell);
    }
  });
}
