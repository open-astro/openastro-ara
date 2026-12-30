import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// What the rig answers for its list of notices, newest first.
Map<String, Object?> _list(List<Map<String, Object?>> items) => {
  'items': items,
  'has_more': false,
};

Map<String, Object?> _notice(
  String id,
  String title, {
  String severity = 'warning',
  String? condition,
  String message = 'What Ara did about it.',
  Map<String, Object?>? payload,
}) => {
  'id': id,
  'posted_utc': DateTime.now().toUtc().toIso8601String(),
  'severity': severity,
  'category': 'equipment',
  'title': title,
  'message': message,
  'read': false,
  'dismissed': false,
  'related_entity_type': condition == null ? null : 'condition',
  'related_entity_id': condition,
  'payload': payload,
};

const _path = '/api/v1/notifications';

void main() {
  setUpAll(prepareLooks);

  List<SimpleMessage> pills(ProviderContainer shell) =>
      shell.read(simpleMessagesProvider);

  for (final look in [Look.simple, Look.phone]) {
    testWidgets("${look.title}: the rig's warnings and critical notices show, and × reads them", (
      tester,
    ) async {
      final rig = FakeRig({
        _path: _list([
          _notice('a', 'Camera lost — recovering', condition: 'fault.camera'),
          _notice('b', 'Autofocus done', severity: 'info'),
          _notice('c', 'Mount NOT parked', severity: 'critical'),
        ]),
      });
      final shell = await showLook(tester, look, rig);
      expect(find.textContaining('Camera lost — recovering'), findsOneWidget);
      expect(find.textContaining('Autofocus done'), findsNothing);
      expect(
        [for (final p in pills(shell)) (p.title, p.kind)],
        unorderedEquals([
          ('Camera lost — recovering', SimpleMessageKind.warning),
          ('Mount NOT parked', SimpleMessageKind.error),
        ]),
      );

      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey(pills(shell).last.id)),
          matching: find.byTooltip('Dismiss'),
        ),
      );
      final left = pills(shell).single;
      // A minute and more later the other one still waits to be read.
      await tester.pump(const Duration(minutes: 2));
      await settle(tester);
      expect(pills(shell), [left]);
      expect(
        rig.told.where((p) => p.startsWith('$_path/')),
        hasLength(1),
        reason: 'read on the rig, so on every device',
      );
      await closeLook(tester, shell);
    });
  }

  testWidgets('Simple: a notice posted while a page is open shows on it at once', (
    tester,
  ) async {
    final link = RigLink();
    final rig = FakeRig();
    final shell = await showLook(tester, Look.simple, rig, socket: link.call);
    await tapInPhoneMenu(tester, 'simple-library');
    expect(pills(shell), isEmpty);

    rig.answers[_path] = _list([_notice('a', 'Low disk space')]);
    link.send('notification.posted', {'id': 'a', 'severity': 'warning'});
    await settle(tester);
    expect(
      find.textContaining('Low disk space').hitTestable(),
      findsOneWidget,
    );
    await closeLook(tester, shell);
  });

  // A run that ended after sunrise: Ara takes no sky flats and moves nothing (#1185).
  for (final look in Look.values) {
    testWidgets('${look.title}: too late for sky flats is said in the language of the app', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call);
      shell.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
      await settle(tester);
      rig.answers[_path] = _list([
        _notice('a', 'Too late for twilight flats this morning', condition: 'flats.sky_too_late'),
      ]);
      link.send('notification.posted', {'id': 'a', 'severity': 'warning'});
      await settle(tester);
      if (look == Look.full) {
        await tester.tap(find.byTooltip('1 notificação não lida'));
        await settle(tester);
      } else {
        expect(pills(shell).single.title, 'Tarde demais para os flats de crepúsculo desta manhã');
      }
      expect(find.textContaining('Tarde demais para os flats de crepúsculo').hitTestable(), findsOneWidget);
      expect(find.textContaining('o telescópio não se moveu').hitTestable(), findsOneWidget);
      expect(find.textContaining('Too late'), findsNothing);
      if (look == Look.full) {
        await tester.tap(find.byTooltip('Fechar notificações'));
        await settle(tester);
      }
      await closeLook(tester, shell);
    });
  }

  // #2406 — the flip is on, and the plan waits for the person.
  for (final look in Look.values) {
    testWidgets('${look.title}: a stop before the meridian while the plan waits is said in the language of the app', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call);
      shell.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
      await settle(tester);
      rig.answers[_path] = _list([
        _notice(
          'a',
          'Tracking stopped before the meridian: the plan waits for you',
          severity: 'critical',
          condition: 'mount.meridian_limit',
          payload: {'plan_waits': true, 'tracking_stopped': true},
        ),
      ]);
      link.send('notification.posted', {'id': 'a', 'severity': 'critical'});
      await settle(tester);
      if (look == Look.full) {
        await tester.tap(find.byTooltip('1 notificação não lida'));
        await settle(tester);
      }
      expect(find.textContaining('Rastreamento parado antes do meridiano: o plano espera por você').hitTestable(), findsOneWidget);
      expect(find.textContaining('Toque em Retomar para continuar').hitTestable(), findsOneWidget);
      expect(find.textContaining('Tracking stopped'), findsNothing);
      if (look == Look.full) {
        await tester.tap(find.byTooltip('Fechar notificações'));
        await settle(tester);
      }
      await closeLook(tester, shell);
    });
  }

  // #2355 — nobody can say on which side the mount is past the meridian.
  for (final look in Look.values) {
    testWidgets('${look.title}: the question about the side of the mount is said in the language of the app', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call);
      shell.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
      await settle(tester);
      rig.answers[_path] = _list([
        _notice(
          'a',
          'Check the mount: Ara cannot tell if it made its meridian flip',
          severity: 'critical',
          condition: 'mount.meridian_limit',
          payload: {'plan_waits': true, 'tracking_stopped': true, 'side_unknown': true},
        ),
      ]);
      link.send('notification.posted', {'id': 'a', 'severity': 'critical'});
      await settle(tester);
      if (look == Look.full) {
        await tester.tap(find.byTooltip('1 notificação não lida'));
        await settle(tester);
      }
      expect(find.textContaining('o Ara não sabe se ela fez a virada de meridiano').hitTestable(), findsOneWidget);
      expect(find.textContaining('toque em Retomar').hitTestable(), findsOneWidget);
      expect(find.textContaining('Check the mount'), findsNothing);
      if (look == Look.full) {
        await tester.tap(find.byTooltip('Fechar notificações'));
        await settle(tester);
      }
      await closeLook(tester, shell);
    });
  }

  testWidgets('Simple: the meridian stop shows once', (tester) async {
    final link = RigLink();
    final rig = FakeRig();
    final shell = await showLook(tester, Look.simple, rig, socket: link.call);
    link.send('telescope.limit_reached', {
      'limit': 'stop_before_meridian',
      'minutes': 10,
      'tracking_stopped': true,
      'runs_paused': 1,
      'detail': 'Tracking stopped 10 min before the meridian.',
    });
    rig.answers[_path] = _list([
      _notice(
        'a',
        'Meridian limit reached: tracking stopped',
        severity: 'critical',
        condition: 'mount.meridian_limit',
      ),
    ]);
    link.send('notification.posted', {'id': 'a', 'severity': 'critical'});
    await settle(tester);
    expect(pills(shell), hasLength(1));
    expect(pills(shell).single.title, contains('before the meridian'));
    await closeLook(tester, shell);
  });

  testWidgets('Simple: a mount fault the rig tells of takes the place of did-not-connect', (
    tester,
  ) async {
    final link = RigLink();
    final mount = {
      ...rigAnswers()['/api/v1/equipment/telescope']! as Map<String, Object?>,
      'state': 'error',
    };
    final rig = FakeRig({'/api/v1/equipment/telescope': mount});
    final shell = await showLook(tester, Look.simple, rig, socket: link.call);
    expect(find.textContaining("Mount didn't connect"), findsOneWidget);

    rig.answers[_path] = _list([
      _notice('a', 'Telescope not recovered', condition: 'fault.telescope'),
    ]);
    link.send('notification.posted', {'id': 'a', 'severity': 'warning'});
    await settle(tester);
    expect(find.textContaining('Telescope not recovered'), findsOneWidget);
    expect(find.textContaining("Mount didn't connect"), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Simple: a full night of notices is one message that names the worst', (
    tester,
  ) async {
    final rig = FakeRig({
      _path: _list([
        for (final i in [1, 2, 3, 4]) _notice('w$i', 'Warning $i'),
        _notice('x', 'Mount NOT parked', severity: 'critical'),
      ]),
    });
    final shell = await showLook(tester, Look.simple, rig);
    final pill = pills(shell).single;
    expect(
      (pill.title, pill.detail, pill.kind),
      ('5 warnings from the rig', 'Mount NOT parked', SimpleMessageKind.error),
    );
    await closeLook(tester, shell);
  });

  testWidgets('a notice follows the look: its pill goes with Simple', (
    tester,
  ) async {
    final rig = FakeRig({
      _path: _list([_notice('a', 'Low disk space')]),
    });
    final shell = await showLook(tester, Look.simple, rig, launch: true);
    expect(pills(shell), hasLength(1));
    await tester.tap(find.byKey(const Key('switch-look')));
    await settle(tester);
    expect(pills(shell), isEmpty);
    expect(
      rig.told.where((p) => p.startsWith('$_path/')),
      isEmpty,
      reason: 'nobody read it: it waits behind the bell',
    );
    await closeLook(tester, shell);
  });
}
