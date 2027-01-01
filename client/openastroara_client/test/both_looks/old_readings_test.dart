import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/screens/simple/phone_sheet.dart';
import 'package:openastroara/screens/simple/simple_mount_controls.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/equipment/mount_moving_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/status_indicator.dart'
    show StatusBlink, StatusDot;

import '../support/fake_section_rig.dart' show rigDefaults;
import 'fake_rig.dart';
import 'looks.dart';
import 'old_readings_rig.dart';
import 'way_in.dart';

/// #2502 — a reading the rig no longer backs never looks current, in both looks,
/// and it takes no Stop away.

const _sideways = Size(844, 390);

/// What each window says while its reading is fresh, on [_busy].
const _states = {
  'camera': 'Cooler',
  'mount': 'Tracking',
  'focuser': 'Moving…',
  'filterwheel': 'Moving…',
  'rotator': 'Moving…',
  'flat': 'Moving…',
  'weather': 'Humidity',
  'safety': 'Safe',
  'dome': 'Moving…',
  'switch': 'Dew A',
};

/// Everything that can move does.
final _busy = answersWith({
  'focuser': {'state': 'moving'},
  'filterwheel': {'state': 'moving'},
  'rotator': {'state': 'moving'},
  'flat': {'state': 'cover_moving'},
  'dome': {'state': 'slewing'},
  'camera': {'ccd_temperature': 5.0},
});

Finder _key(String key) => find.byKey(Key(key));

Finder _window(String device) => _key(
  'simple-device-${const {'switch': 'switches'}[device] ?? device}',
);

/// [device]'s window in Simple, its page in Standard.
Future<void> _open(
  WidgetTester tester,
  ProviderContainer shell,
  String device,
) async {
  shell.read(selectedSettingsPanelProvider.notifier).select('eq.$device');
  shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
  await settle(tester);
}

Iterable<StatusBlink> _blinking(WidgetTester tester, Finder within) => tester
    .widgetList<StatusBlink>(
      find.descendant(of: within, matching: find.byType(StatusBlink)),
    )
    .where((b) => b.on);

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    for (final state in ['Safe', 'Unsafe']) {
      testWidgets('${look.title}: after four failed reads the safety monitor '
          'does not say $state, after three it does', (tester) async {
        final link = RigLink();
        final rig = FakeRig({
          devicePath('safety'): {
            ...rigAnswers()[devicePath('safety')]! as Map<String, Object?>,
            'safe': state == 'Safe',
          },
        });
        final shell = await showLook(tester, look, rig, socket: link.call);
        await _open(tester, shell, 'safety');
        final word = find.text(state);
        final monitor = look == Look.full ? word : find.descendant(of: _window('safety'), matching: word);
        expect(monitor, findsWidgets);

        rig.silent.add(devicePath('safety'));
        int reads() => rig.asked.where((p) => p == devicePath('safety')).length;
        final before = reads();
        while (reads() < before + 3) {
          await passTime(tester, link, const Duration(seconds: 5));
        }
        expect(monitor, findsWidgets, reason: 'a blip changes nothing');
        while (reads() < before + 4) {
          await passTime(tester, link, const Duration(seconds: 5));
        }
        expect(monitor, findsNothing);
        expect(find.textContaining('says unsafe'), findsNothing);
        expect(find.textContaining(look == Look.full ? "Couldn't read" : 'read failed'), findsWidgets);

        rig.silent.clear();
        await passTime(tester, link, const Duration(seconds: 20));
        expect(monitor, findsWidgets);
        await closeLook(tester, shell);
      });
    }
  }

  for (final (name, size) in [('upright', Look.phone.size), ('sideways', _sideways)]) {
    testWidgets('$name: with the link down no device window shows a state', (tester) async {
      for (final MapEntry(key: device, value: state) in _states.entries) {
        final link = RigLink();
        final shell = await showLook(tester, Look.phone, FakeRig(_busy), size: size, socket: link.call);
        await _open(tester, shell, device);
        final said = find.descendant(of: _window(device), matching: find.text(state));
        expect(said, findsWidgets, reason: device);
        await dropLink(tester, link);
        expect(said, findsNothing, reason: device);
        expect(_blinking(tester, _window(device)), isEmpty, reason: device);
        expect(
          find.descendant(of: _window(device), matching: find.text('Rig not connected')),
          findsOneWidget,
          reason: device,
        );
        expect(tester.takeException(), isNull, reason: device);
        link.comeBack();
        await tester.pump(const Duration(seconds: 12));
        await settle(tester);
        expect(said, findsWidgets, reason: '$device, back');
        await closeLook(tester, shell);
      }
    });
  }

  testWidgets('after four failed reads each device window says that its device did not answer', (tester) async {
    for (final MapEntry(key: device, value: state) in _states.entries) {
      final link = RigLink();
      final rig = FakeRig(_busy);
      final shell = await showLook(tester, Look.phone, rig, socket: link.call);
      await _open(tester, shell, device);
      rig.silent.add(devicePath(device));
      await passTime(tester, link, const Duration(seconds: 70));
      final window = _window(device);
      expect(find.descendant(of: window, matching: find.text(state)), findsNothing, reason: device);
      expect(find.descendant(of: window, matching: find.textContaining('read failed')), findsOneWidget, reason: device);
      await closeLook(tester, shell);
    }
  });

  for (final (name, size) in [('upright', Look.phone.size), ('sideways', _sideways)]) {
    testWidgets('$name: with the link down no status line says Guiding, Moving or Cooling', (tester) async {
      final link = RigLink();
      final shell = await showLook(tester, Look.phone, FakeRig(_busy), size: size, socket: link.call);
      final lines = [
        find.textContaining('Guiding'),
        find.textContaining('Moving'),
        find.textContaining('Cooling'),
      ];
      for (final line in lines) {
        expect(line.hitTestable(), findsWidgets);
      }
      await dropLink(tester, link);
      for (final line in lines) {
        expect(line, findsNothing);
      }
      await closeLook(tester, shell);
    });
  }

  for (final (name, look, size) in [
    ('Full', Look.full, null),
    ('Simple', Look.phone, null),
    ('Simple, sideways', Look.phone, _sideways),
  ]) {
    testWidgets('$name: after four failed reads Monitor says Last known, never Safe or Guiding', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, size: size, socket: link.call);
      if (look == Look.full) {
        expect(await follow(tester, look, const Way(['Monitor'], shows: '#simple-monitor')), isNull);
      } else {
        await tapInPhoneMenu(tester, 'companion-section-monitor');
      }
      await settle(tester);
      Finder said(String word) => find.descendant(of: _key('simple-monitor'), matching: find.text(word));
      expect(said('Safe'), findsOneWidget);
      expect(said('Last known'), findsNothing);
      rig.silent.addAll([devicePath('safety'), devicePath('guider'), devicePath('mount')]);
      await passTime(tester, link, const Duration(seconds: 70));
      for (final word in ['Safe', 'Guiding', 'Tracking', 'RA solid · Dec dashed']) {
        expect(said(word), findsNothing, reason: word);
      }
      expect(said('Last known'), findsWidgets);
      expect(said('Safety monitor does not answer'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });
  }

  testWidgets('one guider read that fails leaves the Guiding line up, four take it away', (tester) async {
    final link = RigLink();
    final rig = FakeRig();
    final shell = await showLook(tester, Look.phone, rig, socket: link.call);
    final line = find.textContaining('Guiding').hitTestable();
    expect(line, findsWidgets);
    rig.silent.add(devicePath('guider'));
    int reads() => rig.asked.where((p) => p == devicePath('guider')).length;
    final before = reads();
    while (reads() == before) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 1300));
    expect(line, findsWidgets);
    await passTime(tester, link, const Duration(seconds: 15));
    expect(line, findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('sideways with a window open the top strip says that the rig is not connected', (tester) async {
    final link = RigLink();
    final shell = await showLook(tester, Look.phone, FakeRig(), size: _sideways, socket: link.call);
    await _open(tester, shell, 'mount');
    expect(_key('simple-no-devices'), findsNothing);
    await dropLink(tester, link);
    final note = _key('simple-no-devices');
    expect(find.descendant(of: note, matching: find.text('Rig not connected')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    // The card of the lost rig says it itself, over the icons.
    await tester.tap(find.byTooltip('Close').hitTestable().first);
    await settle(tester);
    expect(_key('simple-rig-card'), findsOneWidget);
    expect(note, findsNothing);
    await closeLook(tester, shell);
  });

  final stops = <String, (Map<String, Object?>, String)>{
    'mount': (answersWith({'mount': {'state': 'slewing'}}), 'abort'),
    'rotator': (_busy, 'halt'),
    'dome': (_busy, 'abort'),
    'focuser': (answersWith({'focuser': {'state': 'moving'}}), 'halt'),
    'flat': (answersWith({'flat': {'state': 'cover_moving'}}), 'halt'),
  };
  for (final (how, down) in howOld) {
    testWidgets('Simple: $how a moving device keeps its Stop, and it stops', (tester) async {
      for (final MapEntry(key: device, value: (answers, command)) in stops.entries) {
        final link = RigLink();
        final rig = FakeRig(answers);
        final shell = await showLook(tester, Look.phone, rig, socket: link.call);
        await _open(tester, shell, device);
        if (down) {
          await dropLink(tester, link);
        } else {
          rig.silent.add(devicePath(device));
          await passTime(tester, link, const Duration(seconds: 70));
        }
        final stop = _key('simple-old-reading-stop');
        await tester.ensureVisible(stop);
        await tester.pump();
        rig.told.clear();
        await tester.tap(stop);
        await settle(tester);
        expect(rig.told.where((p) => p.startsWith(devicePath(device)) && p.contains(command)), hasLength(1), reason: device);
        await closeLook(tester, shell);
      }
    });
  }

  testWidgets("Simple: the mount window's Stop on an old reading is the only one", (tester) async {
    final link = RigLink();
    final rig = FakeRig(answersWith({'mount': {'state': 'slewing'}}));
    final shell = await showLook(tester, Look.phone, rig, socket: link.call);
    await _open(tester, shell, 'mount');
    rig.silent.add(devicePath('mount'));
    link.send('telescope.slew_started');
    await passTime(tester, link, const Duration(seconds: 70));
    expect(shell.read(mountMovingProvider), isTrue);
    expect(_key('simple-old-reading-stop').hitTestable(), findsOneWidget);
    expect(find.text('Stop mount').hitTestable(), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Simple: a device that stood still has no Stop on an old reading', (tester) async {
    for (final device in ['rotator', 'focuser', 'flat']) {
      final link = RigLink();
      final shell = await showLook(tester, Look.phone, FakeRig(), socket: link.call);
      await _open(tester, shell, device);
      await dropLink(tester, link);
      expect(_key('simple-old-reading-stop'), findsNothing, reason: device);
      await closeLook(tester, shell);
    }
  });

  testWidgets('an old reading of a device that cannot be stopped offers no Stop, in Simple and in Full', (tester) async {
    final focuser = answersWith({'focuser': {'state': 'moving'}});
    (focuser[devicePath('focuser')]! as Map<String, Object?>)['capabilities'] = {'can_halt': false};
    final flat = answersWith({'flat': {'state': 'cover_moving', 'cover_can_stop': false}});
    for (final look in [Look.phone, Look.full]) {
      for (final (device, answers) in [('focuser', focuser), ('flat', flat)]) {
        final link = RigLink();
        final shell = await showLook(tester, look, FakeRig(answers), socket: link.call);
        await _open(tester, shell, device);
        await dropLink(tester, link);
        for (final key in ['simple-old-reading-stop', 'focuser-stop', 'flat-cover-stop']) {
          expect(_key(key), findsNothing, reason: '${look.title}, $device, $key');
        }
        await closeLook(tester, shell);
      }
    }
  });

  testWidgets('Full: after failed reads a device page keeps its Stop, and it stops', (tester) async {
    for (final MapEntry(key: device, value: (answers, command)) in stops.entries) {
      final link = RigLink();
      final rig = FakeRig(answers);
      final shell = await showLook(tester, Look.full, rig, socket: link.call);
      await _open(tester, shell, device);
      rig.silent.add(devicePath(device));
      await passTime(tester, link, const Duration(seconds: 70));
      expect(find.textContaining("Couldn't read"), findsOneWidget, reason: device);
      rig.told.clear();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Stop'));
      await settle(tester);
      expect(rig.told.where((p) => p.startsWith(devicePath(device)) && p.contains(command)), hasLength(1), reason: device);
      await closeLook(tester, shell);
    }
  });

  testWidgets('after failed reads a focuser that calibrates keeps its Stop, in Simple and in Full', (tester) async {
    for (final look in [Look.phone, Look.full]) {
      final link = RigLink();
      final rig = FakeRig(answersWith({'focuser': {'calibration': 'calibrating'}}));
      final shell = await showLook(tester, look, rig, socket: link.call);
      await _open(tester, shell, 'focuser');
      rig.silent.add(devicePath('focuser'));
      await passTime(tester, link, const Duration(seconds: 70));
      final stop = _key(look == Look.full ? 'focuser-calibrate-stop' : 'simple-old-reading-stop');
      await tester.ensureVisible(stop);
      await tester.pump();
      rig.told.clear();
      await tester.tap(stop);
      await settle(tester);
      expect(rig.told, contains('${devicePath('focuser')}/halt'), reason: look.title);
      await closeLook(tester, shell);
    }
  });

  for (final (how, down) in howOld) {
    for (final (name, look, size) in [
      ('Simple', Look.phone, null),
      ('Simple, sideways', Look.phone, _sideways),
      // With the link down a cover lies over every page of Standard.
      if (!down) ('Full', Look.full, null),
    ]) {
      testWidgets('$name: $how a running centring keeps its Cancel', (tester) async {
        final link = RigLink();
        final rig = FakeRig();
        final shell = await showLook(tester, look, rig, size: size, socket: link.call);
        await _open(tester, shell, 'mount');
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        shell.read(simplePointingProvider.notifier).state = const SimplePointing(phase: SimplePointingPhase.centring);
        await settle(tester);
        if (down) {
          await dropLink(tester, link);
        } else {
          rig.silent.add(devicePath('mount'));
          await passTime(tester, link, const Duration(seconds: 70));
        }
        final cancel = _key(look == Look.full ? 'mount-centre-cancel' : 'simple-mount-centre-cancel');
        await tester.ensureVisible(cancel);
        await tester.pump();
        expect(cancel.hitTestable(), findsOneWidget);
        await closeLook(tester, shell);
      });
    }

    testWidgets('Simple: $how a filter swap by hand keeps its Cancel', (tester) async {
      final link = RigLink();
      final rig = FakeRig(answersWith({'filterwheel': {'state': 'awaiting_user', 'pending_slot': 4}}));
      final shell = await showLook(tester, Look.phone, rig, socket: link.call);
      await _open(tester, shell, 'filterwheel');
      if (down) {
        await dropLink(tester, link);
      } else {
        rig.silent.add(devicePath('filterwheel'));
        await passTime(tester, link, const Duration(seconds: 70));
      }
      expect(find.text('Cancel swap').hitTestable(), findsOneWidget);
      expect(find.text('Ha is in').hitTestable(), findsNothing);
      await closeLook(tester, shell);
    });
  }

  testWidgets('Simple: with the link down a running autofocus keeps its Cancel', (tester) async {
    final link = RigLink();
    final rig = FakeRig({
      '/api/v1/autofocus/state': {'job_id': 'j', 'state': 'running', 'phase': 'sweep'},
    });
    final shell = await showLook(tester, Look.phone, rig, socket: link.call);
    await _open(tester, shell, 'focuser');
    expect(find.text('Cancel autofocus'), findsOneWidget);
    await dropLink(tester, link);
    expect(find.text('Cancel autofocus'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('Full: the Guider page shows no state with the link down', (tester) async {
    final link = RigLink();
    final shell = await showLook(tester, Look.full, FakeRig(), socket: link.call);
    await _open(tester, shell, 'guider');
    final page = find.byType(Card).first;
    expect(find.descendant(of: page, matching: find.text('Guiding')), findsOneWidget);
    await dropLink(tester, link);
    expect(find.descendant(of: page, matching: find.text('Guiding')), findsNothing);
    expect(find.descendant(of: page, matching: find.text('Connected')), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('a held arrow keeps its pad and its move while the mount reads fail', (tester) async {
    final rig = FakeRig(answersWith({'guider': {'state': 'stopped'}}));
    final shell = await showLook(tester, Look.phone, rig);
    await _open(tester, shell, 'mount');
    final north = _key('simple-mount-pad-n');
    await tester.ensureVisible(north);
    await tester.pump();
    final hold = await tester.startGesture(tester.getCenter(north));
    await tester.pump(const Duration(milliseconds: 400));
    final axis = '${devicePath('mount')}/moveaxis';
    expect((rig.sent[axis]! as Map)['rate'], isNot(0));
    rig.silent.add(devicePath('mount'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(shell.read(mountProvider).hasError, isTrue);
    expect(north, findsOneWidget);
    expect((rig.sent[axis]! as Map)['rate'], isNot(0));
    await hold.up();
    await settle(tester);
    expect((rig.sent[axis]! as Map)['rate'], 0);
    // The mount slows down for a moment, and then the pad goes.
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(north, findsNothing);
    await closeLook(tester, shell);
  });

  Color dot(WidgetTester tester, Finder within) => tester
      .widget<StatusDot>(find.descendant(of: within, matching: find.byType(StatusDot)))
      .color;

  for (final (how, down) in howOld) {
    testWidgets("$how the header of a device's window is not green", (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, Look.phone, rig, socket: link.call);
      await _open(tester, shell, 'safety');
      final header = find.byType(PhoneSheetHeader);
      expect(dot(tester, header), AraColors.accentConnected);
      if (down) {
        await dropLink(tester, link);
      } else {
        rig.silent.add(devicePath('safety'));
        await passTime(tester, link, const Duration(seconds: 70));
      }
      expect(dot(tester, header), down ? AraColors.textDisabled : AraColors.accentError);
      await closeLook(tester, shell);
    });
  }

  testWidgets('after four failed reads a device in Settings › Devices says Failed, and keeps its button', (tester) async {
    final link = RigLink();
    final rig = FakeRig();
    final shell = await showLook(tester, Look.phone, rig, socket: link.call);
    const way = Way(['tip:Settings', '#simple-menu-nav-Devices'], shows: '#simple-gear-safety');
    expect(await follow(tester, Look.phone, way), isNull);
    final row = _key('simple-gear-safety');
    expect(find.descendant(of: row, matching: find.text('Connected')), findsOneWidget);
    rig.silent.add(devicePath('safety'));
    await passTime(tester, link, const Duration(seconds: 70));
    expect(dot(tester, row), AraColors.accentError);
    expect(find.descendant(of: row, matching: find.text('Connected')), findsNothing);
    expect(find.descendant(of: row, matching: find.text('Failed')), findsOneWidget);
    expect(_key('simple-gear-safety-disconnect'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('Monitor: a silent focuser marks its own group, and Past limit stays', (tester) async {
    final link = RigLink();
    final rig = FakeRig({
      devicePath('weather'): {
        ...rigAnswers()[devicePath('weather')]! as Map<String, Object?>,
        'humidity_pct': 99.0,
      },
      '/api/v1/profile/safety': {
        ...rigDefaults['safety']!,
        'weather_triggers_enabled': true,
        'max_humidity_pct': 85,
      },
    });
    final shell = await showLook(tester, Look.phone, rig, socket: link.call);
    await tapInPhoneMenu(tester, 'companion-section-monitor');
    await settle(tester);
    Finder said(String word) => find.descendant(
      of: _key('simple-monitor-conditions'),
      matching: find.text(word),
    );
    await tester.ensureVisible(find.byKey(const Key('simple-monitor-conditions'), skipOffstage: false));
    await settle(tester);
    expect(said('Past limit'), findsOneWidget);
    rig.silent.add(devicePath('focuser'));
    await passTime(tester, link, const Duration(seconds: 70));
    expect(said('Past limit'), findsOneWidget);
    expect(said('Last known'), findsNothing);
    expect(said('Camera and focuser · Last known'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets("the focuser window names no old target when somebody else moves it", (tester) async {
    final link = RigLink();
    final answers = {...rigAnswers()};
    final rig = FakeRig(answers);
    final shell = await showLook(tester, Look.phone, rig, socket: link.call);
    await _open(tester, shell, 'focuser');
    Future<void> reads(String state, int position) async {
      rig.answers.addAll(answersWith({'focuser': {'state': state, 'position': position}}));
      link.send('equipment.state_changed', {'device_type': 'focuser', 'state': 'connected'});
      await settle(tester);
    }

    await reads('idle', 5000);
    final knob = find.byKey(const Key('simple-focuser-fine'));
    await tester.ensureVisible(knob);
    await tester.pump();
    rig.answers.addAll(answersWith({'focuser': {'state': 'moving', 'position': 5000}}));
    await tester.drag(knob, const Offset(0, 60));
    await settle(tester);
    expect(find.textContaining('Moving to'), findsOneWidget);
    await reads('idle', 5010);
    await reads('moving', 5010);
    expect(find.textContaining('Moving to'), findsNothing);
    expect(find.text('Moving…'), findsOneWidget);
    await closeLook(tester, shell);
  });
}
