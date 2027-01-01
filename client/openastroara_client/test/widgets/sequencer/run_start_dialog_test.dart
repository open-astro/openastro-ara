import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/sequence/condition_catalog.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/run_start_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/services/time_sync_api.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/safety_policies_state.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/state/setup/setup_readiness.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/state/time_sync_state.dart';
import 'package:openastroara/state/turns_by_hand_state.dart';
import 'package:openastroara/util/sky_tonight.dart';
import 'package:openastroara/widgets/sequencer/sequencer_toolbar.dart';

import '../../support/fake_mount.dart';
import '../../support/fake_section_rig.dart';
import '../../support/safety_section.dart';
import '../../support/settings_values.dart';
import 'toolbar_surface.dart';

/// The rig: one stored plan, what it was sent and whether it was started.
class _Rig implements SequenceClient {
  _Rig(this.stored);
  Map<String, dynamic> stored;
  final calls = <String>[];
  Object? readError;
  String? modified;

  /// The next read, or save, gets no answer before this completes.
  Completer<void>? slowRead, slowSave;

  @override
  Future<SequenceDetail> getSequenceDetail(String id) async {
    await slowRead?.future;
    if (readError case final e?) throw e;
    return SequenceDetail(id: id, name: 'M31', body: stored, modifiedUtc: modified);
  }

  @override
  Future<SequenceDetail> updateSequence(String id,
      {String? name, String? description, Map<String, dynamic>? body}) async {
    calls.add('save');
    await slowSave?.future;
    stored = body!;
    return SequenceDetail(id: id, name: 'M31', body: stored, modifiedUtc: 'v2');
  }

  /// The next start is refused: the position of the mount is not verified.
  bool poseUnknown = false;

  @override
  Future<String> start(String id) async {
    if (poseUnknown) {
      poseUnknown = false;
      final request = RequestOptions();
      throw DioException.badResponse(
        statusCode: 409,
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 409,
          data: {'reason': 'mount-position-unverified'},
        ),
      );
    }
    calls.add('start');
    return 'op';
  }

  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async =>
      const SequencePage(items: []);
  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => null;
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Clock implements TimeSyncClient {
  _Clock(this.offset);
  final int? offset;
  bool fails = false;
  @override
  Future<TimeSyncState> getState() async => fails
      ? throw DioException(requestOptions: RequestOptions())
      : TimeSyncState(synced: true, utcOffsetMinutes: offset);
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Site extends SiteSettingsNotifier {
  _Site(this._seed);
  final SiteSettings _seed;
  @override
  LoadedSection<SiteSettings> build() =>
      LoadedSection(value: _seed, source: SectionSource.rig);
}

/// The setting "Park the mount at the end" on a rig that answers when told to.
class _SlowSafety extends FakeSafetySection {
  final answers = Completer<void>();
  @override
  Future<Tagged<SafetyPolicies>> fetch(ProfileApi api) async {
    await answers.future;
    return super.fetch(api);
  }
}

/// A mount that is chosen but not connected, on a rig that answers when told to.
class _SlowMount extends FakeMount {
  final answers = Completer<void>();
  @override
  Future<MountStatus?> build() async {
    await answers.future;
    return MountStatus.fromJson({...mountWire(state: 'disconnected'), 'capabilities': null});
  }
}

/// A mount whose Home the rig trusts once the person says so.
class _HomeMount extends FakeMount {
  _HomeMount() : super.atHome();
  @override
  Future<bool> confirmHome() async => true;
}

/// The setting "Park the mount at the end" is off.
FakeSafetySection _parkOff() =>
    FakeSafetySection(initial: const TestSafetyPolicies(parkIfNoMoreTargets: false));

const _site = TestSiteSettings(latitudeDeg: 35, longitudeDeg: -105);
final _night = DateTime.utc(2026, 9, 26, 5);
final _day = DateTime.utc(2026, 9, 25, 21);

String _hhmm(DateTime t) =>
    '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';

Map<String, dynamic> _plan() => buildImagingRunBody(
    raDeg: 10, decDeg: 41, targetName: 'M31', exposureSeconds: 120, frameCount: 10);

/// A block of [steps] that runs once.
Map<String, dynamic> _block(String name, List<Map<String, dynamic>> steps) =>
    withChildren(instructionForType(sequentialContainerType)!.build()..['Name'] = name, steps);

List<String> _steps(Map<String, dynamic> body) => [
      for (final c in childrenOf(body)) c['${r'$'}type'].toString().split(',').first.split('.').last,
    ];

void main() {
  late _Rig rig;
  late _Clock clock;
  late ProviderContainer c;
  DateTime? later; // the clock moved on from a test's own now
  setUp(() => later = null);

  Future<void> pressRun(WidgetTester tester,
      {required DateTime now,
      Map<String, dynamic>? plan,
      SiteSettings site = _site,
      bool byHand = false,
      FakeSafetySection? safety,
      FakeMount? mount,
      int times = 1}) async {
    await wideSurface(tester);
    rig = _Rig(plan ?? _plan());
    clock = _Clock(0);
    c = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(rig),
      timeSyncApiProvider.overrideWithValue(clock),
      setupPolarAlignStateProvider.overrideWithValue(SetupStepState.done),
      clockProvider.overrideWithValue(() => (later ?? now).toLocal()),
      siteSettingsProvider.overrideWith(() => _Site(site)),
      turnsByHandProvider.overrideWithValue(byHand),
      mountProvider.overrideWith(() => mount ?? FakeMount.atHome()),
      if (safety != null) ...[
        profileApiProvider.overrideWithValue(FakeSectionRig({}).api()),
        safetyPoliciesProvider.overrideWith(() => safety),
      ],
    ]);
    addTearDown(c.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(home: Scaffold(body: SequencerToolbar())),
    ));
    c.read(selectedSequenceIdProvider.notifier).select('seq-1');
    await tester.pumpAndSettle();
    for (var i = 0; i < times; i++) {
      await tester.tap(find.text('Run'));
    }
    await tester.pumpAndSettle();
  }

  Future<void> answer(WidgetTester tester, String button) async {
    await tester.tap(find.widgetWithText(FilledButton, button));
    await tester.pumpAndSettle();
  }

  bool ticked(WidgetTester tester, String label) => tester
      .widget<CheckboxListTile>(
          find.ancestor(of: find.textContaining(label), matching: find.byType(CheckboxListTile)))
      .value!;

  testWidgets('at night Run starts now, stops at dawn and leaves the mount alone', (tester) async {
    await pressRun(tester, now: _night);
    final dawn = nightEnd(_site, _night)!.toLocal();
    expect(find.text('Stop at dawn (${_hhmm(dawn)})'), findsOneWidget);
    expect(ticked(tester, 'Stop at dawn'), isTrue);
    expect(ticked(tester, 'Park the mount'), isFalse, reason: 'no mount moves unasked');
    expect(rig.calls, isEmpty);

    c.read(sequenceEditorProvider.notifier)
        .load(SequenceDetail(id: 'seq-1', name: 'M31', body: rig.stored));
    await answer(tester, 'Start run');
    expect(rig.calls, ['save', 'start']);
    expect(dawnStopsIn(rig.stored), {'Astronomical Dawn'});
    expect(_steps(rig.stored), _steps(_plan()));
    final editor = c.read(sequenceEditorProvider)!;
    expect(dawnStopsIn(editor.body), {'Astronomical Dawn'}, reason: 'the tree shows what runs');
    expect(editor.isDirty, isFalse);
    expect(editor.baseModified, 'v2');
  });

  testWidgets('without a rotator Run names the targets the camera must be turned for', (tester) async {
    final framed = buildImagingRunBody(
        raDeg: 10, decDeg: 41, targetName: 'M31', exposureSeconds: 120, frameCount: 10, positionAngleDeg: 35);
    final line = find.textContaining('No rotator is connected');
    await pressRun(tester, now: _night, plan: framed, byHand: true);
    expect(line, findsOneWidget);
    expect(tester.widget<Text>(line).data, contains('M31 (35°)'));
    await answer(tester, 'Start run');
    expect(rig.calls, ['save', 'start']);

    await pressRun(tester, now: _night, plan: framed);
    expect(line, findsNothing, reason: 'a rotator does it');
  });

  testWidgets('a plan without a framing angle says nothing about the camera', (tester) async {
    await pressRun(tester, now: _night, byHand: true);
    expect(find.text('Start run'), findsOneWidget);
    expect(find.textContaining('No rotator is connected'), findsNothing);
  });

  testWidgets('Stop at dawn turned off takes an earlier dawn stop out', (tester) async {
    await pressRun(tester, now: _night, plan: withDawnStops(_plan(), 'Astronomical Dawn').body);
    await tester.tap(find.textContaining('Stop at dawn'));
    await tester.pump();
    await answer(tester, 'Start run');
    expect(dawnStopsIn(rig.stored), isEmpty);
    expect(rig.calls, ['save', 'start']);
  });

  testWidgets('Park at the end puts the step in; a plan that has it comes ticked', (tester) async {
    await pressRun(tester, now: _night);
    await tester.tap(find.text('Park the mount at the end'));
    await tester.pump();
    await answer(tester, 'Start run');
    expect(_steps(rig.stored).last, 'ParkScope');

    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();
    expect(ticked(tester, 'Park the mount'), isTrue);
    rig.calls.clear();
    await answer(tester, 'Start run');
    expect(rig.calls, ['start'], reason: 'nothing to change, so nothing to save');
  });

  // #2456: the setting "Park the mount at the end" is what the box starts from.
  const box = 'Park the mount at the end';
  bool startOffered(WidgetTester tester) => tester
      .widget<FilledButton>(find.widgetWithText(FilledButton, 'Start run'))
      .enabled;

  testWidgets('the setting on ticks Park, and the plan gets the step', (tester) async {
    await pressRun(tester, now: _night, safety: FakeSafetySection());
    expect(ticked(tester, box), isTrue);
    await answer(tester, 'Start run');
    expect(_steps(rig.stored).last, 'ParkScope');
    expect(rig.calls, ['save', 'start']);
  });

  testWidgets('the setting on, Park unticked for this run: the plan does not park', (tester) async {
    await pressRun(tester, now: _night, safety: FakeSafetySection());
    await tester.tap(find.text(box));
    await tester.pump();
    await answer(tester, 'Start run');
    expect(_steps(rig.stored), _steps(_plan()));
  });

  testWidgets('the setting off leaves Park empty, and a plan that parks keeps its step', (tester) async {
    await pressRun(tester, now: _night, safety: _parkOff());
    expect(ticked(tester, box), isFalse);
    await answer(tester, 'Start run');
    expect(_steps(rig.stored), _steps(_plan()));

    await pressRun(tester, now: _night, safety: _parkOff(), plan: withParkAtEnd(_plan(), true));
    expect(ticked(tester, box), isTrue);
    await answer(tester, 'Start run');
    expect(_steps(rig.stored).last, 'ParkScope');
  });

  testWidgets('with the setting on, a park inside a block stays the only one', (tester) async {
    final plan = _plan();
    final end = _block('End', [instructionForType(parkScopeType)!.build()]);
    final nested = withChildren(plan, [...childrenOf(plan), end]);
    await pressRun(tester, now: _night, safety: FakeSafetySection(), plan: nested);
    expect(ticked(tester, box), isTrue);
    expect(find.text('A step of the sequence already does this.'), findsOneWidget);
    await answer(tester, 'Start run');
    expect(_steps(rig.stored), _steps(nested));
  });

  testWidgets("a plan that parks and then switches the mount off keeps its one park (#2456)", (tester) async {
    final off = instructionForType(
        'OpenAstroAra.Sequencer.SequenceItem.Switch.SetSwitchValue, OpenAstroAra.Sequencer')!.build();
    final parked = withParkAtEnd(_plan(), true);
    final plan = withChildren(parked, [...childrenOf(parked), off]);
    for (final safety in [FakeSafetySection(), _parkOff()]) {
      await pressRun(tester, now: _night, safety: safety, plan: plan);
      expect(ticked(tester, box), isTrue);
      await answer(tester, 'Start run');
      expect(_steps(rig.stored), _steps(plan));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Start waits for the setting, so a quick press cannot leave the park out', (tester) async {
    final safety = _SlowSafety();
    await pressRun(tester, now: _night, safety: safety);
    expect(startOffered(tester), isFalse);
    safety.answers.complete();
    await tester.pumpAndSettle();
    expect(ticked(tester, box), isTrue);
    await answer(tester, 'Start run');
    expect(_steps(rig.stored).last, 'ParkScope');
  });

  testWidgets('Start waits for the mount too, and a mount that is not connected now gets its park', (tester) async {
    final mount = _SlowMount();
    await pressRun(tester, now: _night, safety: FakeSafetySection(), mount: mount);
    expect(startOffered(tester), isFalse);
    mount.answers.complete();
    await tester.pumpAndSettle();
    expect(ticked(tester, box), isTrue);
    expect(startOffered(tester), isTrue);
  });

  testWidgets('a click on Park wins over the setting that comes in after it', (tester) async {
    final safety = _SlowSafety();
    await pressRun(tester, now: _night, safety: safety);
    await tester.tap(find.text(box));
    await tester.pump();
    await tester.tap(find.text(box));
    await tester.pump();
    expect(startOffered(tester), isTrue, reason: 'the person has answered');
    safety.answers.complete();
    await tester.pumpAndSettle();
    expect(ticked(tester, box), isFalse);
    await answer(tester, 'Start run');
    expect(_steps(rig.stored), _steps(_plan()));
  });

  testWidgets('a setting that cannot be read leaves Park as the plan has it', (tester) async {
    await pressRun(tester, now: _night, safety: FakeSafetySection(initial: null));
    expect(ticked(tester, box), isFalse);
    await answer(tester, 'Start run');
    expect(rig.calls, ['save', 'start']);
    expect(_steps(rig.stored), _steps(_plan()));

    await pressRun(tester, now: _night,
        safety: FakeSafetySection(initial: null), plan: withParkAtEnd(_plan(), true));
    expect(ticked(tester, box), isTrue);
  });

  // A plan that ran before must still run: the rig refuses to start one that
  // moves a mount whose position it does not trust, and a park fails without a
  // mount, on one that is not connected and on one that cannot park.
  final darks = _block('Night', [
    instructionForType(unparkScopeType)!.build(),
    _block('Darks', [instructionForType(takeExposureType)!.build()..['ImageType'] = 'DARK']),
  ]);
  final light = instructionForType(takeExposureType)!.build();
  final noGoTo = _block('Night', [
    instructionForType(unparkScopeType)!.build(),
    _block('Where it points', [light]),
  ]);
  final repeats = withConditions(_plan(), [conditionForType(loopConditionType)!.build()]);
  final cannotPark = mountWire();
  (cannotPark['capabilities'] as Map)['can_park'] = false;
  final unverified = mountWire();
  (unverified['runtime'] as Map)['position_unverified'] = true;
  for (final (name, plan, mount) in [
    ('a plan without light frames', darks, FakeMount.atHome()),
    // It would begin its next run on a parked mount.
    ('a plan that never unparks the mount', _block('LRGB', [light]), FakeMount.atHome()),
    // The mount would park after the first pass.
    ('a plan that repeats as a whole', repeats, FakeMount.atHome()),
    ('a plan with no go-to while the position of the mount is not verified', noGoTo, FakeMount(unverified)),
    ('a rig with no mount', _plan(), FakeMount()),
    ('a mount that cannot park', _plan(), FakeMount(cannotPark)),
  ]) {
    testWidgets('the setting on does not tick Park by itself for $name', (tester) async {
      await pressRun(tester, now: _night, safety: FakeSafetySection(), plan: plan, mount: mount);
      expect(ticked(tester, box), isFalse);
      await answer(tester, 'Start run');
      expect(_steps(rig.stored), _steps(plan));
    });
  }

  testWidgets('the setting on ticks Park for light frames that begin where the scope points', (tester) async {
    await pressRun(tester, now: _night, safety: FakeSafetySection(), plan: noGoTo);
    expect(ticked(tester, box), isTrue);
  });

  testWidgets('by day there is no dawn to stop at now; at dark there is, and the rig waits', (tester) async {
    await pressRun(tester, now: _day);
    expect(ticked(tester, 'Stop at dawn'), isFalse);
    expect(find.textContaining('It is not dark at that start'), findsOneWidget);

    final dark = darkStart(_site, _day)!;
    await tester.tap(find.text('At dark (${_hhmm(dark.toLocal())})'));
    await tester.pump();
    expect(ticked(tester, 'Stop at dawn'), isTrue);
    await answer(tester, 'Start at ${_hhmm(dark.toLocal())}');
    final wait = childrenOf(rig.stored).first;
    expect(isType(wait, waitForTimeType), isTrue);
    expect((wait['Hours'], wait['Minutes']), (dark.hour, dark.minute), reason: "the rig's clock is UTC");
    expect(dawnStopsIn(rig.stored), {'Astronomical Dawn'});
    expect(rig.calls, ['save', 'start']);
  });

  testWidgets('dark comes while "Is the mount at Home?" is open: the plan starts then, not tomorrow', (tester) async {
    final dark = darkStart(_site, _day)!;
    await pressRun(tester, now: dark.subtract(const Duration(minutes: 5)), mount: _HomeMount());
    await tester.tap(find.textContaining('At dark'));
    await tester.pump();
    rig.poseUnknown = true;
    await answer(tester, 'Start at ${_hhmm(dark.toLocal())}');
    expect(_steps(rig.stored), contains('WaitForTime'));
    later = dark.add(const Duration(minutes: 1));
    await tester.tap(find.byKey(const Key('home-ask-yes')));
    await tester.pumpAndSettle();
    expect(rig.calls, ['save', 'save', 'start']);
    expect(_steps(rig.stored), isNot(contains('WaitForTime')));
    expect(dawnStopsIn(rig.stored), {'Astronomical Dawn'});
  });

  testWidgets('a yes at Home after the time to cool drops the wait for it: the rig would wait until tomorrow', (tester) async {
    final dark = darkStart(_site, _day)!;
    final plan = _plan();
    final cooled = withChildren(plan, [instructionForType(coolCameraType)!.build(), ...childrenOf(plan)]);
    await pressRun(tester, now: dark.subtract(const Duration(minutes: 30)), plan: cooled, mount: _HomeMount());
    await tester.tap(find.textContaining('At dark'));
    await tester.pump();
    rig.poseUnknown = true;
    await answer(tester, 'Start at ${_hhmm(dark.toLocal())}');
    expect(childrenOf(rig.stored).where((c) => isType(c, waitForTimeType)), hasLength(2));
    later = dark.subtract(const Duration(minutes: 8));
    await tester.tap(find.byKey(const Key('home-ask-yes')));
    await tester.pumpAndSettle();
    expect(rig.calls, ['save', 'save', 'start']);
    final waits = childrenOf(rig.stored).where((c) => isType(c, waitForTimeType)).toList();
    expect([for (final w in waits) (w['Hours'], w['Minutes'])], [(dark.hour, dark.minute)]);
  });

  testWidgets('a yes at Home a minute before the hour starts the plan then, not tomorrow', (tester) async {
    final dark = darkStart(_site, _day)!;
    await pressRun(tester, now: dark.subtract(const Duration(minutes: 30)), mount: _HomeMount());
    await tester.tap(find.textContaining('At dark'));
    await tester.pump();
    rig.poseUnknown = true;
    await answer(tester, 'Start at ${_hhmm(dark.toLocal())}');
    later = dark.subtract(const Duration(minutes: 1));
    await tester.tap(find.byKey(const Key('home-ask-yes')));
    await tester.pumpAndSettle();
    expect(rig.calls, ['save', 'save', 'start']);
    expect(_steps(rig.stored), isNot(contains('WaitForTime')));
    expect(dawnStopsIn(rig.stored), {'Astronomical Dawn'});
  });

  group('another device changes the plan', () {
    final dark = darkStart(_site, _day)!;
    final other = childrenOf(buildImagingRunBody(
            raDeg: 83, decDeg: -5, targetName: 'M42', exposureSeconds: 60, frameCount: 5))
        .firstWhere((n) => n['Name'] == 'M42');
    List<(Object?, Object?)> waits() => [
          for (final c in childrenOf(rig.stored))
            if (isType(c, waitForTimeType)) (c['Hours'], c['Minutes']),
        ];
    // With no dawn stop of its own: that is an answer of the start dialog here.
    void addM42() => rig
      ..stored = withChildren(rig.stored, [...childrenOf(rig.stored), other])
      ..modified = 'v3';

    /// Run at dark, with "Is the mount at Home?" open.
    Future<void> askHome(WidgetTester tester) async {
      final plan = _plan();
      final cooled = withChildren(plan, [instructionForType(coolCameraType)!.build(), ...childrenOf(plan)]);
      await pressRun(tester, now: dark.subtract(const Duration(minutes: 30)), plan: cooled, mount: _HomeMount());
      await tester.tap(find.textContaining('At dark'));
      await tester.pump();
      rig.poseUnknown = true;
      await answer(tester, 'Start at ${_hhmm(dark.toLocal())}');
      expect(waits(), hasLength(2));
    }

    Future<void> yes(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('home-ask-yes')));
      await tester.pumpAndSettle();
    }

    for (final (answered, minutes, left) in [
      ('after the time to cool', -8, [(dark.hour, dark.minute)]),
      ('after the hour', 1, <(int, int)>[]),
    ]) {
      testWidgets('a target added while the Home question is open runs too, with a yes $answered', (tester) async {
        await askHome(tester);
        c.read(sequenceEditorProvider.notifier)
            .load(SequenceDetail(id: 'seq-1', name: 'M31', body: rig.stored, modifiedUtc: 'v2'));
        addM42();
        later = dark.add(Duration(minutes: minutes));
        await yes(tester);
        expect(rig.calls, ['save', 'save', 'start']);
        expect(waits(), left);
        final at = indexOfTargetBlock(rig.stored, 'M42');
        expect(at, greaterThanOrEqualTo(0));
        expect(dawnStopsIn(childrenOf(rig.stored)[at]), {'Astronomical Dawn'});
        expect(indexOfTargetBlock(c.read(sequenceEditorProvider)!.body, 'M42'), at);
      });
    }

    testWidgets('a target added while the Home question is open shows here, also with nothing to save', (tester) async {
      await askHome(tester);
      c.read(sequenceEditorProvider.notifier)
          .load(SequenceDetail(id: 'seq-1', name: 'M31', body: rig.stored, modifiedUtc: 'v2'));
      rig.stored = appendTargetToRunBody(rig.stored, other); // as Simple Mode: it stops at dawn
      later = dark.subtract(const Duration(minutes: 25));
      await yes(tester);
      expect(rig.calls, ['save', 'start']);
      expect(indexOfTargetBlock(c.read(sequenceEditorProvider)!.body, 'M42'), greaterThanOrEqualTo(0));
    });

    testWidgets('a wait or a dawn stop changed while the Home question is open: the answers given here count', (tester) async {
      await askHome(tester);
      final mine = waits();
      rig.stored = withoutDawnStops(scheduleRunBody(rig.stored, dark.add(const Duration(hours: 2)),
          now: _day, daemonUtcOffsetMinutes: 0));
      expect(waits(), isNot(mine));
      later = dark.subtract(const Duration(minutes: 25));
      await yes(tester);
      expect(rig.calls, ['save', 'save', 'start']);
      expect(waits(), mine);
      expect(dawnStopsIn(rig.stored), {'Astronomical Dawn'});
    });

    testWidgets('a target added while the start dialog is open runs too', (tester) async {
      await pressRun(tester, now: _day);
      addM42();
      await tester.tap(find.textContaining('At dark'));
      await tester.pump();
      await answer(tester, 'Start at ${_hhmm(dark.toLocal())}');
      expect(rig.calls, ['save', 'start']);
      expect(indexOfTargetBlock(rig.stored, 'M42'), greaterThanOrEqualTo(0));
    });

    testWidgets('a plan that cannot be read after a yes at Home is not started, and a message says so', (tester) async {
      await askHome(tester);
      later = dark.add(const Duration(minutes: 1));
      rig.readError = DioException(requestOptions: RequestOptions(), type: DioExceptionType.receiveTimeout);
      await yes(tester);
      expect(rig.calls, ['save']);
      expect(find.textContaining("The sequence couldn't be read"), findsOneWidget);
      expect(c.read(sequenceCommandBusyProvider), isFalse);
    });
  });

  group('while Run waits for the rig', () {
    /// Start run, with the read or the save of the start not answered yet.
    Future<Completer<void>> startSlow(WidgetTester tester, {required bool read}) async {
      await pressRun(tester, now: _night);
      c.read(sequenceEditorProvider.notifier)
          .load(SequenceDetail(id: 'seq-1', name: 'M31', body: rig.stored, modifiedUtc: 'v1'));
      final slow = Completer<void>();
      read ? rig.slowRead = slow : rig.slowSave = slow;
      await tester.tap(find.widgetWithText(FilledButton, 'Start run'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return slow;
    }

    /// As a switch to Simple Mode: the toolbar goes, the app stays.
    Future<void> toolbarGoes(WidgetTester tester) => tester.pumpWidget(UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(home: Scaffold(body: SizedBox())),
        ));

    testWidgets('the toolbar goes during the read: nothing starts, and a message says so', (tester) async {
      final slow = await startSlow(tester, read: true);
      await toolbarGoes(tester);
      slow.complete();
      await tester.pumpAndSettle();
      expect(rig.calls, isEmpty);
      expect(find.textContaining("so the run didn't start"), findsOneWidget);
      expect(c.read(sequenceCommandBusyProvider), isFalse);
    });

    testWidgets('the toolbar goes during the save: the plan starts', (tester) async {
      final slow = await startSlow(tester, read: false);
      await toolbarGoes(tester);
      slow.complete();
      await tester.pumpAndSettle();
      expect(rig.calls, ['save', 'start']);
      expect(c.read(sequenceEditorProvider)!.body, rig.stored);
      expect(c.read(sequenceCommandBusyProvider), isFalse);
    });

    for (final (during, read) in [('read', true), ('save', false)]) {
      testWidgets('an edit typed during the $during stays, not saved yet', (tester) async {
        final slow = await startSlow(tester, read: read);
        c.read(sequenceEditorProvider.notifier).setNodeField(const [], 'Name', 'mine');
        slow.complete();
        await tester.pumpAndSettle();
        expect(rig.calls, ['save', 'start']);
        final editor = c.read(sequenceEditorProvider)!;
        expect(editor.body['Name'], 'mine');
        expect(editor.isDirty, isTrue);
        expect(editor.baseModified, 'v1');
      });
    }
  });

  testWidgets('at midnight the hour of the plan says tomorrow no more', (tester) async {
    final day = DateTime(2026, 9, 25);
    // The sun is lowest about an hour after midnight, in each zone of the computer.
    final site = TestSiteSettings(latitudeDeg: 35, longitudeDeg: day.timeZoneOffset.inMinutes / 4 - 15);
    await pressRun(tester, now: DateTime(2026, 9, 25, 23, 58), site: site);
    await tester.tap(find.text('Pick a time').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK')); // the clock opens at 23:58, which has passed
    await tester.pumpAndSettle();
    expect(find.text('Starts at 23:58 tomorrow'), findsOneWidget);
    later = DateTime(2026, 9, 26, 0, 3);
    await tester.pump(const Duration(minutes: 5));
    await tester.pump();
    expect(find.text('Starts at 23:58'), findsOneWidget);
  });

  testWidgets('Pick a time takes the next time the clock shows that hour', (tester) async {
    await pressRun(tester, now: _day);
    await tester.tap(find.text('Pick a time'));
    await tester.pumpAndSettle();
    final dark = darkStart(_site, _day)!.toLocal();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Starts at ${_hhmm(dark)}'), findsOneWidget, reason: 'the clock opens at dark');
    expect(find.widgetWithText(FilledButton, 'Start at ${_hhmm(dark)}'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // After midnight: today's has passed, and a passed time gets no wait.
    final late = _day.add(const Duration(hours: 11));
    rig.stored = scheduleRunBody(_plan(), late, now: _day, daemonUtcOffsetMinutes: 0);
    final waits = _steps(rig.stored);
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pick a time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await answer(tester, 'Start at ${_hhmm(late.toLocal())}');
    expect(_steps(rig.stored), waits);
  });

  testWidgets('a start time the plan already has comes chosen, and Now takes it out', (tester) async {
    final at = _day.add(const Duration(hours: 6));
    await pressRun(tester, now: _day,
        plan: scheduleRunBody(_plan(), at, now: _day, daemonUtcOffsetMinutes: 0));
    expect(find.widgetWithText(FilledButton, 'Start at ${_hhmm(at.toLocal())}'), findsOneWidget);
    await tester.tap(find.text('Now'));
    await tester.pump();
    await answer(tester, 'Start run');
    expect(_steps(rig.stored), _steps(_plan()));
  });

  testWidgets("a wait of the plan later on the same day comes chosen, however far ahead", (tester) async {
    final morning = DateTime(2026, 9, 25, 8);
    final at = DateTime(2026, 9, 25, 21, 30);
    await pressRun(tester, now: morning, site: const TestSiteSettings(),
        plan: scheduleRunBody(_plan(), at, now: morning, daemonUtcOffsetMinutes: 0));
    final waits = _steps(rig.stored);
    await answer(tester, 'Start at 21:30');
    expect(_steps(rig.stored), waits);
    expect(rig.calls, ['start']);
  });

  testWidgets('a wait after midnight comes chosen in the afternoon before, as in Simple Mode', (tester) async {
    final now = DateTime(2026, 9, 25, 15);
    final at = DateTime(2026, 9, 26, 4);
    await pressRun(tester, now: now, site: const TestSiteSettings(),
        plan: scheduleRunBody(_plan(), at, now: now, daemonUtcOffsetMinutes: 0));
    final waits = _steps(rig.stored);
    await answer(tester, 'Start at 04:00');
    expect(_steps(rig.stored), waits);
    expect(rig.calls, ['start']);
  });

  testWidgets('a wait of last evening has passed after midnight too, as in Simple Mode', (tester) async {
    final plan = scheduleRunBody(_plan(), DateTime(2026, 9, 25, 21),
        now: DateTime(2026, 9, 25, 18), daemonUtcOffsetMinutes: 0);
    await pressRun(tester, now: DateTime(2026, 9, 26, 2), site: const TestSiteSettings(), plan: plan);
    expect(find.text("The sequence's own wait until 21:00 is taken out."), findsOneWidget);
    await answer(tester, 'Start run');
    expect(_steps(rig.stored), _steps(_plan()));
  });

  group('between midnight and sunrise', () {
    // Solar midnight is near 00:00 of the clock here, in each time zone.
    final now = DateTime(2026, 9, 26, 2);
    final site = TestSiteSettings(latitudeDeg: 35, longitudeDeg: now.timeZoneOffset.inMinutes / 4);
    Map<String, dynamic> waitFor(int day, int hour) => scheduleRunBody(_plan(), DateTime(2026, 9, day, hour),
        now: DateTime(2026, 9, 25, 18), daemonUtcOffsetMinutes: 0);

    testWidgets('a wait for later in the night comes chosen, and Now takes it out', (tester) async {
      expect(scheduleAllowed(site, now.toUtc()), isFalse);
      final plan = waitFor(26, 4);
      await pressRun(tester, now: now, site: site, plan: plan);
      await answer(tester, 'Start at 04:00');
      expect(_steps(rig.stored), _steps(plan));
      await pressRun(tester, now: now, site: site, plan: plan);
      await tester.tap(find.text('Now'));
      await tester.pump();
      expect(find.text("The sequence's own wait until 04:00 is taken out."), findsOneWidget);
      await answer(tester, 'Start run');
      expect(_steps(rig.stored), _steps(_plan()));
    });

    testWidgets('a wait for later in the night can be chosen again, but no new hour', (tester) async {
      final plan = waitFor(26, 4);
      await pressRun(tester, now: now, site: site, plan: plan);
      await tester.tap(find.text('Now'));
      await tester.pump();
      await tester.tap(find.text('Starts at 04:00'));
      await tester.pump();
      expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Pick a time')).onPressed, isNull);
      await answer(tester, 'Start at 04:00');
      expect(_steps(rig.stored), _steps(plan));
    });

    testWidgets('a wait for the next evening is Now', (tester) async {
      await pressRun(tester, now: now, site: site, plan: waitFor(25, 20));
      expect(find.text("The sequence's own wait until 20:00 is taken out."), findsOneWidget);
      await answer(tester, 'Start run');
      expect(_steps(rig.stored), _steps(_plan()));
    });
  });

  testWidgets('a wait of a morning hour that has just passed is Now', (tester) async {
    final plan = scheduleRunBody(_plan(), DateTime(2026, 9, 25, 9),
        now: DateTime(2026, 9, 25, 8), daemonUtcOffsetMinutes: 0);
    await pressRun(tester, now: DateTime(2026, 9, 25, 10), site: const TestSiteSettings(), plan: plan);
    await answer(tester, 'Start run');
    expect(_steps(rig.stored), _steps(_plan()));
  });

  testWidgets("starting now says that the plan's own wait goes", (tester) async {
    // 21:00, asked at 22:30: that hour is tomorrow's.
    final now = DateTime(2026, 9, 25, 22, 30);
    final plan = scheduleRunBody(_plan(), DateTime(2026, 9, 25, 21),
        now: DateTime(2026, 9, 25, 18), daemonUtcOffsetMinutes: 0);
    await pressRun(tester, now: now, site: const TestSiteSettings(), plan: plan);
    expect(find.text("The sequence's own wait until 21:00 is taken out."), findsOneWidget);
    await answer(tester, 'Start run');
    expect(_steps(rig.stored), _steps(_plan()));
  });

  testWidgets('with no site the dawn box says why and the plan keeps its own stops', (tester) async {
    final plan = withDawnStops(_plan(), 'Civil Dawn').body;
    await pressRun(tester, now: _night, plan: plan, site: const TestSiteSettings());
    expect(find.textContaining('Set where you observe'), findsOneWidget);
    await answer(tester, 'Start run');
    expect(rig.calls, ['start']);
    expect(rig.stored, plan);
  });

  testWidgets('Cancel starts nothing, and a second press of Run asks once', (tester) async {
    await pressRun(tester, now: _night, times: 2);
    expect(find.text('Start the run'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Start the run'), findsNothing);
    expect(rig.calls, isEmpty);
  });

  testWidgets("a later start is refused when the rig's clock cannot be read", (tester) async {
    await pressRun(tester, now: _day);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    clock.fails = true;
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('At dark'));
    await tester.pump();
    await answer(tester, 'Start at ${_hhmm(darkStart(_site, _day)!.toLocal())}');
    expect(rig.calls, isEmpty);
    expect(find.textContaining("The rig's clock couldn't be read"), findsOneWidget);
  });

  /// Another device adds M42 to the stored plan while it is open here.
  Future<void> addedElsewhere(WidgetTester tester, {required bool editedHere}) async {
    await pressRun(tester, now: _night);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    final plan = _plan();
    final editor = c.read(sequenceEditorProvider.notifier)
      ..load(SequenceDetail(id: 'seq-1', name: 'M31', body: plan, modifiedUtc: 'v1'));
    if (editedHere) editor.setNodeField(const [], 'Name', 'mine');
    final other = childrenOf(buildImagingRunBody(
            raDeg: 83, decDeg: -5, targetName: 'M42', exposureSeconds: 60, frameCount: 5))
        .firstWhere((n) => n['Name'] == 'M42');
    rig
      ..stored = appendTargetToRunBody(plan, other)
      ..modified = 'v2';
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();
  }

  testWidgets('Run keeps a target that another device added', (tester) async {
    await addedElsewhere(tester, editedHere: false);
    await tester.tap(find.textContaining('Park'));
    await tester.pump();
    await answer(tester, 'Start run');
    expect(rig.calls, ['save', 'start']);
    expect(indexOfTargetBlock(rig.stored, 'M42'), greaterThanOrEqualTo(0));
    expect(indexOfTargetBlock(c.read(sequenceEditorProvider)!.body, 'M42'),
        greaterThanOrEqualTo(0), reason: 'the tree shows what runs');
  });

  testWidgets('Run does not write unsaved edits over a plan changed on another device',
      (tester) async {
    await addedElsewhere(tester, editedHere: true);
    expect(find.textContaining('changed on another device'), findsOneWidget);
    expect(rig.calls, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Start the run'), findsNothing);
    expect(rig.calls, isEmpty);
    expect(c.read(sequenceEditorProvider)!.isDirty, isTrue);
  });

  testWidgets("Run can take the rig's version in place of unsaved edits", (tester) async {
    await addedElsewhere(tester, editedHere: true);
    final theirs = rig.stored;
    await tester.tap(find.text("Take the rig's version"));
    await tester.pumpAndSettle();
    final editor = c.read(sequenceEditorProvider)!;
    expect(editor.body, theirs);
    expect(editor.isDirty, isFalse);
    expect(rig.calls, isEmpty, reason: 'it starts only after Start run');
    await tester.tap(find.textContaining('Park'));
    await tester.pump();
    await answer(tester, 'Start run');
    expect(rig.calls, ['save', 'start']);
    expect(indexOfTargetBlock(rig.stored, 'M42'), greaterThanOrEqualTo(0));
    expect(rig.stored['Name'], isNot('mine'));
  });

  testWidgets("Run can keep unsaved edits in place of the rig's version", (tester) async {
    await addedElsewhere(tester, editedHere: true);
    await tester.tap(find.text('Keep mine'));
    await tester.pumpAndSettle();
    expect(rig.calls, ['save'], reason: 'it starts only after Start run');
    expect(rig.stored['Name'], 'mine');
    expect(indexOfTargetBlock(rig.stored, 'M42'), lessThan(0));
    final editor = c.read(sequenceEditorProvider)!;
    expect((editor.isDirty, editor.baseModified), (false, 'v2'));
    expect(find.text('Start the run'), findsOneWidget);
  });

  testWidgets('a change made while Run asks which version to keep is asked about too',
      (tester) async {
    await addedElsewhere(tester, editedHere: true);
    rig.modified = 'v3';
    await tester.tap(find.text('Keep mine'));
    await tester.pumpAndSettle();
    expect(rig.calls, isEmpty);
    expect(find.text('Keep mine'), findsOneWidget);
    expect(find.text('Start the run'), findsNothing);
  });

  testWidgets('a plan that cannot be read is not started', (tester) async {
    await pressRun(tester, now: _night);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    rig.readError = DioException(requestOptions: RequestOptions());
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();
    expect(rig.calls, isEmpty);
    expect(find.textContaining("The sequence couldn't be read"), findsOneWidget);
  });
}
