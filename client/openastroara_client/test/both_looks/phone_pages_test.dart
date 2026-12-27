import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/simple_message_pills.dart';
import 'package:openastroara/screens/simple/simple_plan_panel.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/widgets/status_indicator.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';
import '../support/equipment_events.dart';

TonightSkyObject _target(
  String id,
  String type,
  double altitude, {
  double score = 50,
  double hours = 5,
}) => TonightSkyObject(
  id: id,
  name: 'Target $id',
  type: type,
  magnitude: 6,
  raDeg: 83,
  decDeg: 20,
  altitudeDeg: altitude,
  maxAltitudeDeg: 70,
  score: score,
  hoursLeft: hours,
  windowStartUtc: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
  windowEndUtc: DateTime.now().toUtc().add(const Duration(hours: 4)),
  framing: TonightFraming.good,
);

/// A phone held upright on a rig, Tonight's Best with three targets.
Future<ProviderContainer> _phone(WidgetTester tester, {Size? size, FakeRig? rig, RigLink? link}) => showLook(
  tester,
  Look.phone,
  rig ?? FakeRig(),
  size: size,
  socket: (link ?? RigLink()).call,
  overrides: [
    tonightsBestProvider.overrideWith(
      (ref) async => [
        _target('NGC1976', 'HII', 37, score: 90, hours: 3),
        _target('NGC224', 'G', 71, score: 80, hours: 8.5),
        _target('NGC2099', 'OCl', 50, score: 70, hours: 4),
      ],
    ),
  ],
);

Finder _key(String key) => find.byKey(Key(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key).hitTestable());
  await settle(tester);
}

/// The targets' rows, from the top.
List<String> _rows(WidgetTester tester) {
  final rows = [
    for (final id in ['NGC1976', 'NGC224', 'NGC2099'])
      if (_key('best-row-$id').evaluate().isNotEmpty)
        (tester.getTopLeft(_key('best-row-$id')).dy, id),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, id) in rows) id];
}

/// The phone's own pages and their sheets (DESIGN.md "Pages on a phone").
void main() {
  setUpAll(prepareLooks);

  testWidgets("on a phone Tonight's Best sorts from its Sort sheet, which closes on a pick", (tester) async {
    final shell = await _phone(tester);
    await tapInPhoneMenu(tester, 'companion-section-best');
    expect(_rows(tester), ['NGC1976', 'NGC224', 'NGC2099']);
    await _tap(tester, 'best-sort');
    await _tap(tester, 'best-sort-hours');
    expect(_key('phone-sheet'), findsNothing);
    expect(_rows(tester), ['NGC224', 'NGC2099', 'NGC1976']);
    expect(find.text('8.5 h left'), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets("on a phone Tonight's Best filters behind one button, which counts what is on", (tester) async {
    final shell = await _phone(tester);
    await tapInPhoneMenu(tester, 'companion-section-best');
    expect(_key('best-type-galaxy'), findsNothing, reason: 'nothing over the list');
    await _tap(tester, 'best-filter');
    await _tap(tester, 'best-type-galaxy');
    expect(find.text('Show 1 target'), findsOneWidget);
    await _tap(tester, 'best-filter-done');
    expect(_rows(tester), ['NGC224']);
    expect(find.text('Filter · 1'), findsOneWidget);
    await _tap(tester, 'best-filter');
    await _tap(tester, 'best-filter-clear');
    await _tap(tester, 'best-filter-done');
    expect(_rows(tester), hasLength(3));
    await closeLook(tester, shell);
  });

  testWidgets("on a phone a target's sheet opens Plan with Image this, or shows it on the Sky Map", (tester) async {
    for (final (key, there) in [
      ('best-image-NGC224', find.byType(SimpleRunSheet)),
      ('best-sky-NGC224', _key('simple-sky-image-this')),
    ]) {
      final shell = await _phone(tester);
      await tapInPhoneMenu(tester, 'companion-section-best');
      await _tap(tester, 'best-row-NGC224');
      expect(_key('best-card-NGC224'), findsOneWidget);
      await _tap(tester, key);
      expect(_key('best-screen'), findsNothing);
      expect(there, findsOneWidget, reason: key);
      expect(shell.read(planetariumSelectionProvider)?.name, contains('Target'));
      await closeLook(tester, shell);
    }
  });

  testWidgets("on a phone a target's sheet puts it in the Queue once, and starts nothing", (tester) async {
    final rig = FakeRig()..replies['/api/v1/sequences'] = {'id': 'new'};
    final shell = await _phone(tester, rig: rig);
    await tapInPhoneMenu(tester, 'companion-section-best');
    await _tap(tester, 'best-row-NGC224');
    await _tap(tester, 'best-queue-NGC224');
    expect(_key('phone-sheet'), findsNothing, reason: 'the sheet closes');
    expect(_key('best-screen'), findsOneWidget, reason: 'the page stays, for the next target');
    expect([for (final t in shell.read(simpleRunProvider).targets) t.name], ['Target NGC224']);
    final told = [for (final p in rig.told) if (p.startsWith('/api/v1/sequences')) p];
    expect(told, ['/api/v1/sequences'], reason: 'made, and not started');

    await _tap(tester, 'best-row-NGC224');
    final again = _key('best-queue-NGC224');
    expect(tester.widget<FilledButton>(again).onPressed, isNull);
    expect(find.descendant(of: again, matching: find.text('In Queue')), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('a mosaic is planned before Plan was ever opened', (tester) async {
    final rig = FakeRig()..replies['/api/v1/sequences'] = {'id': 'new'};
    // The filters did not come in at launch either.
    const filters = '/api/v1/profile/filter-set';
    rig.answers.remove(filters);
    final shell = await _phone(tester, rig: rig);
    rig.answers[filters] = {
      'filters': [
        for (final name in ['L', 'R', 'G', 'B'])
          {'name': name, 'kind': name.toLowerCase(), 'bandwidth_nm': 0},
      ],
    };
    expect(rig.asked, isNot(contains('/api/v1/profile/imaging-defaults')), reason: 'precondition: nothing read them yet');
    final mosaic = SimpleMosaic.fromEvent(const {
      'name': 'M 31',
      'raDeg': 10.7,
      'decDeg': 41.3,
      'rotationDeg': 0,
      'cols': 2,
      'rows': 1,
      'overlapPercent': 20,
      'panels': [
        {'raDeg': 10.0, 'decDeg': 41.3},
        {'raDeg': 11.4, 'decDeg': 41.3},
      ],
    })!;
    unawaited(shell.read(simpleRunProvider.notifier).addMosaic(mosaic));
    await settle(tester);
    expect(rig.told, contains('/api/v1/sequences'));
    expect([for (final t in shell.read(simpleRunProvider).targets) t.name], ['M 31 1/2', 'M 31 2/2']);
    final steps = shell.read(simpleRunProvider).targets.first.steps;
    expect([for (final s in steps) s.filterName], ['L', 'R', 'G', 'B'], reason: 'a row for each filter');
    await closeLook(tester, shell);
  });

  testWidgets("on a phone a target's sheet cannot queue it while the rig is out of reach", (tester) async {
    final link = RigLink();
    final shell = await _phone(tester, link: link);
    await tapInPhoneMenu(tester, 'companion-section-best');
    await _tap(tester, 'best-row-NGC224');
    FilledButton queue() => tester.widget(_key('best-queue-NGC224'));
    expect(queue().onPressed, isNotNull);
    link.drop();
    await settle(tester);
    expect(queue().onPressed, isNull);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone the Gear button shows the worst state of the devices and their faults', (tester) async {
    const mount = '/api/v1/equipment/telescope';
    Map<String, Object?> mountIn(String state, {bool waiting = false}) => {
      ...rigAnswers()[mount]! as Map<String, Object?>,
      'state': state,
      'waiting_for_device': waiting,
    };
    for (final (why, changes, fault, level) in [
      ('all is well', <String, Object?>{}, null, StatusLevel.connected),
      ('the rig waits for the mount', {mount: mountIn('error', waiting: true)}, null, StatusLevel.waiting),
      ('the mount failed', {mount: mountIn('error')}, null, StatusLevel.error),
      ('a device that answers has a warning', <String, Object?>{}, 'degraded', StatusLevel.busy),
      ('the warning is worse than the wait', {mount: mountIn('error', waiting: true)}, 'degraded', StatusLevel.busy),
    ]) {
      final link = RigLink();
      final shell = await _phone(tester, rig: FakeRig(changes), link: link);
      if (fault != null) {
        link.send('equipment.fault', equipmentFault('filterwheel', fault));
        await settle(tester);
      }
      final gear = _key('simple-gear-button');
      expect(tester.widget<Semantics>(gear).properties.label, 'Gear (${level.name})', reason: why);
      final dot = tester.widget<StatusDot>(find.descendant(of: gear, matching: find.byType(StatusDot)));
      expect((dot.color, dot.ring), (level.color, level == StatusLevel.waiting), reason: why);
      await closeLook(tester, shell);
    }
  });

  testWidgets('on a phone a message stands over the bar of a page, and at the top over its sheet', (tester) async {
    final shell = await _phone(tester);
    await tapInPhoneMenu(tester, 'companion-section-best');
    shell.read(simpleMessagesProvider.notifier).show(SimpleMessageKind.error, 'Something failed');
    await settle(tester);
    Rect pills() => tester.getRect(find.byType(SimpleMessagePills).last);
    final bar = tester.getRect(_key('companion-menu-button').hitTestable());
    expect(pills().bottom, lessThanOrEqualTo(bar.top));
    await _tap(tester, 'best-sort');
    await settle(tester);
    final sheet = tester.getRect(_key('phone-sheet'));
    expect(pills().bottom, lessThanOrEqualTo(sheet.top), reason: 'clear of the sheet');
    await closeLook(tester, shell);
  });

  testWidgets('on a phone Settings is a list by name, and Back on a page of it returns to the list', (tester) async {
    final shell = await _phone(tester);
    await tester.tap(find.byTooltip('Settings').hitTestable());
    await settle(tester);
    for (final section in ['Rig', 'Mount']) {
      await _tap(tester, 'simple-menu-nav-$section');
      expect(_key('simple-menu-nav-Rig'), findsNothing);
      await _tap(tester, 'phone-sheet-back');
      expect(_key('simple-menu-nav-Rig'), findsOneWidget);
    }
    await _tap(tester, 'phone-sheet-close');
    expect(_key('simple-menu'), findsNothing);
    await closeLook(tester, shell);
  });

  // Each page of the menu with each of its sheets, at the smallest phone and
  // twice the text: nothing overflows, and the bar keeps its STOP.
  const sheets = {
    'companion-section-best': ['best-sort', 'best-filter'],
    'companion-section-album': ['album-catalogs', 'album-show'],
    'simple-library': ['library-search', 'library-sessions'],
    'companion-section-stats': <String>[],
    'companion-section-monitor': <String>[],
  };
  for (final MapEntry(key: page, value: tools) in sheets.entries) {
    for (final text in [1.0, 2.0]) {
      testWidgets('on a phone 360 wide at ${text}x text $page and its sheets fit', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final shell = await _phone(tester, size: const Size(360, 740));
        await tapInPhoneMenu(tester, page);
        expect(tester.takeException(), isNull);
        expect(stopInReach(), isTrue);
        for (final tool in tools) {
          await _tap(tester, tool);
          expect(tester.takeException(), isNull, reason: tool);
          expect(stopInReach(), isTrue, reason: tool);
          await _tap(tester, tool);
        }
        await closeLook(tester, shell);
      });
    }
  }
}
