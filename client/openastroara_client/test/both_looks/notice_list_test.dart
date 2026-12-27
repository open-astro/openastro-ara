import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/notifications/notifications_state.dart';
import 'package:openastroara/state/notifications/rig_notices_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/notifications/notification_center.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

FakeRig _rig(int notices, {int faults = 0}) => FakeRig({
  '/api/v1/faults': {
    'items': [
      for (var i = 0; i < faults; i++)
        {
          'id': 'f$i',
          'detected_utc': DateTime.utc(2026, 12, 15, 23 - i).toIso8601String(),
          'equipment_type': 'camera',
          'equipment_name': 'Camera $i',
          'fault_type': 'op_error',
        },
    ],
    'has_more': false,
  },
  '/api/v1/notifications': {
    'items': [
      for (var i = 0; i < notices; i++)
        {
          'id': 'n$i',
          'posted_utc': DateTime.now().toUtc().toIso8601String(),
          'severity': 'warning',
          'category': 'equipment',
          'title': 'Warning $i',
          'message': 'What Ara did about it.',
          'read': false,
          'dismissed': false,
        },
    ],
    'has_more': false,
  },
});

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets('${look.title}: the bell counts and opens the list', (
      tester,
    ) async {
      final shell = await showLook(tester, look, _rig(12));
      await tester.tap(find.byTooltip('12 unread notifications'));
      await settle(tester);
      expect(find.byType(NotificationList), findsOneWidget);
      expect(find.text('Mark all read').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(
        look == Look.full
            ? find.byTooltip('Close notifications')
            : find.byKey(const Key('phone-sheet-close')),
      );
      await settle(tester);
      expect(find.byType(NotificationList), findsNothing);
      await closeLook(tester, shell);
    });
  }

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: the open list keeps Emergency Stop in reach', (
      tester,
    ) async {
      final shell = await showLook(tester, look, _rig(12));
      await tester.tap(find.byTooltip('12 unread notifications'));
      await settle(tester);
      expect(find.byType(EmergencyStopButton).hitTestable(), findsOneWidget);
      // What is wrong now stays in view under a long list.
      expect(
        find.text('Diagnostics: nominal').hitTestable(),
        findsOneWidget,
      );
      await closeLook(tester, shell);
    });
  }

  for (final (name, size) in [
    ('a sideways phone', const Size(844, 390)),
    ('a small phone', const Size(375, 667)),
  ]) {
    testWidgets('$name: notices stay in reach with Faults open', (
      tester,
    ) async {
      final shell = await showLook(tester, Look.phone, _rig(12, faults: 12));
      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      await settle(tester);
      await tester.tap(find.byTooltip('12 unread notifications'));
      await settle(tester);
      // Not the message about them, which is beside the list sideways.
      final list = find.byType(NotificationList);
      expect(
        find.descendant(of: list, matching: find.text('Warning 0')).hitTestable(),
        findsOneWidget,
      );
      // Sideways the all-clear lines follow the notices.
      final faults = find.text('Faults: none standing');
      if (size.width > size.height) {
        await tester.dragUntilVisible(faults, find.byKey(const Key('simple-notices')), const Offset(0, -120));
        await settle(tester);
      }
      await tester.tap(faults);
      await settle(tester);
      expect(tester.takeException(), isNull);
      final fault = find.textContaining('Camera 0');
      if (size.width > size.height) {
        await tester.ensureVisible(fault);
        await settle(tester);
      }
      expect(fault.hitTestable(), findsOneWidget);
      await tester.drag(
        find.byTooltip('Refresh fault history'),
        Offset(0, size.width > size.height ? 200 : -200),
      );
      // A list pulled past its end springs back, and a tap would only stop it.
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      final notice = find.descendant(
        of: list,
        matching: find.textContaining(RegExp(r'^Warning \d+$')),
      ).hitTestable();
      expect(notice, findsWidgets);
      await tester.tap(notice.first);
      await settle(tester);
      expect(shell.read(unreadNotificationCountProvider), 11);
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });
  }

  testWidgets('Simple: Review on a page goes back and opens the list', (
    tester,
  ) async {
    final shell = await showLook(tester, Look.simple, _rig(5));
    await tapInPhoneMenu(tester, 'simple-library');
    expect(
      shell.read(simpleMessagesProvider).single.title,
      '5 warnings from the rig',
    );
    // The menu folded it to one line.
    await tester.tap(find.byKey(const Key('simple-messages-folded')));
    await settle(tester);
    await tester.tap(find.text('Review').hitTestable());
    await settle(tester);
    expect(find.byType(NotificationList).hitTestable(), findsOneWidget);
    expect(shell.read(noticeListAskedProvider), 1);
    expect(shell.read(simpleMessagesProvider), isEmpty);
    expect(shell.read(unreadNotificationCountProvider), 5);
    await closeLook(tester, shell);
  });
}
