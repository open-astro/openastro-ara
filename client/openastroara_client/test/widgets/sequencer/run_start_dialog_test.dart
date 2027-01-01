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
    expect(dawnStopsIn(rig.stored), {(label: 'Astronomical Dawn', offset: 0)});
    expect(_steps(rig.stored), _steps(_plan()));
    final editor = c.read(sequenceEditorProvider)!;
    expect(dawnStopsIn(editor.body), {(label: 'Astronomical Dawn', offset: 0)}, reason: 'the tree shows what runs');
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
    await pressRun(tester, now: _night, plan: withDawnStops(_plan(), (label: 'Astronomical Dawn', offset: 0)).body);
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

  group('a night without full dark (#2501)', () {
    const north = TestSiteSettings(latitudeDeg: 53, longitudeDeg: 0.1);
    final night = DateTime.utc(2026, 6, 21, 23, 30);
    final nautical = nightEnd(
      north.copyWith(twilightDefinition: TwilightDefinition.nautical),
      night,
    )!;
    final named = 'Stop at nautical dawn (${_hhmm(nautical.toLocal())})';

    testWidgets('at night Run names the lighter dawn and stops there', (tester) async {
      await pressRun(tester, now: night, site: north);
      expect(find.text(named), findsOneWidget);
      expect(find.text('It does not get fully dark tonight.'), findsOneWidget);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Nautical Dawn', offset: 0)});
    });

    testWidgets('a dawn stop of the plan that does not come tonight gives way to it', (tester) async {
      await pressRun(tester,
          now: night, site: north, plan: withDawnStops(_plan(), (label: 'Astronomical Dawn', offset: 0)).body);
      expect(find.text(named), findsOneWidget);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Nautical Dawn', offset: 0)});
    });

    testWidgets('a lighter dawn stop of the plan stays', (tester) async {
      await pressRun(tester,
          now: night, site: north, plan: withDawnStops(_plan(), (label: 'Civil Dawn', offset: 0)).body);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Civil Dawn', offset: 0)});
    });

    testWidgets('by day, and with no dawn to come, Run says that there is no dawn stop', (tester) async {
      const later = 'It is not dark yet at that start. A start at night can stop at dawn.';
      for (final (now, site, hint) in [
        (DateTime.utc(2026, 6, 21, 15), north, ' $later'),
        (DateTime.utc(2026, 6, 22, 3, 15), north, ''),
        (night, north.copyWith(latitudeDeg: 63), ''),
      ]) {
        await pressRun(tester, now: now, site: site);
        expect(ticked(tester, 'Stop at dawn'), isFalse);
        expect(find.text('It does not get fully dark tonight. No dawn stop.$hint'), findsOneWidget);
        await answer(tester, 'Start run');
        expect(dawnStopsIn(rig.stored), isEmpty);
      }
    });

    testWidgets('where the sun only grazes civil dark Run says that it does not get fully dark', (tester) async {
      // The sun goes 6.01 degrees under at most.
      await pressRun(tester,
          now: night,
          site: north.copyWith(latitudeDeg: 60.552, twilightDefinition: TwilightDefinition.civil));
      expect(find.text('It does not get fully dark tonight. No dawn stop.'), findsOneWidget);
    });

    testWidgets('in the polar night Run says that it stays dark', (tester) async {
      await pressRun(tester,
          now: DateTime.utc(2026, 12, 21, 23),
          site: north.copyWith(latitudeDeg: 78, twilightDefinition: TwilightDefinition.civil));
      expect(find.text('It stays dark all day. No dawn stop.'), findsOneWidget);
    });

    testWidgets('a dawn that passed while the question was open is not the one it stops at', (tester) async {
      await pressRun(tester, now: night, site: north);
      later = nautical.add(const Duration(minutes: 1));
      await answer(tester, 'Start run');
      expect(rig.calls, isEmpty, reason: 'the question says the new dawn first');
      expect(find.text('The dawn stop changed just now. Check it, then start again.').hitTestable(), findsOneWidget);
      expect(find.textContaining('Stop at civil dawn'), findsOneWidget);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Civil Dawn', offset: 0)});
    });
  });

  group('a dawn stop that the sequence has (#2501)', () {
    Map<String, dynamic> stopping(String dawn) => withDawnStops(_plan(), (label: dawn, offset: 0)).body;
    SiteSettings by(SiteSettings site, TwilightDefinition twilight) =>
        site.copyWith(twilightDefinition: twilight);
    String dawnOf(SiteSettings site, TwilightDefinition twilight, DateTime from) =>
        _hhmm(nightEnd(by(site, twilight), from)!.toLocal());
    const moves = 'A dawn stop that cannot come moves to';
    const north = TestSiteSettings(latitudeDeg: 53, longitudeDeg: 0.1);
    final june = DateTime.utc(2026, 6, 21, 23, 30);

    testWidgets('one that never comes moves, also with a lighter twilight setting', (tester) async {
      await pressRun(tester,
          now: june,
          site: by(north, TwilightDefinition.nautical),
          plan: stopping('Astronomical Dawn'));
      expect(find.text('Stop at dawn (${dawnOf(north, TwilightDefinition.nautical, june)})'), findsOneWidget);
      expect(find.textContaining(moves), findsOneWidget);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Nautical Dawn', offset: 0)});
    });

    testWidgets('on a night without full dark Run says that it moves', (tester) async {
      await pressRun(tester, now: june, site: north, plan: stopping('Astronomical Dawn'));
      expect(find.text('It does not get fully dark tonight. '
          '$moves nautical dawn (${dawnOf(north, TwilightDefinition.nautical, june)}).'), findsOneWidget);
      await tester.tap(find.textContaining('Stop at nautical dawn'));
      await tester.pump();
      expect(find.textContaining(moves), findsNothing, reason: 'the box is clear');
    });

    testWidgets('a later one is named with its time, and stays', (tester) async {
      await pressRun(tester, now: _night, plan: stopping('Nautical Dawn'));
      final nautical = dawnOf(_site, TwilightDefinition.nautical, _night);
      expect(find.text('Stop at nautical dawn ($nautical)'), findsOneWidget);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Nautical Dawn', offset: 0)});
    });

    testWidgets('a darker one that is still to come stays', (tester) async {
      final site = by(_site, TwilightDefinition.civil);
      final dusk = darkStart(site, _day)!;
      await pressRun(tester, now: dusk, site: site, plan: stopping('Astronomical Dawn'));
      expect(
          find.text('Stop at astronomical dawn (${dawnOf(_site, TwilightDefinition.astronomical, _night)})'),
          findsOneWidget);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Astronomical Dawn', offset: 0)});
    });

    testWidgets('one that passes while the question is open moves, and the question says so', (tester) async {
      final site = by(_site, TwilightDefinition.civil);
      await pressRun(tester, now: _night, site: site, plan: stopping('Nautical Dawn'));
      later = nightEnd(by(_site, TwilightDefinition.nautical), _night)!.add(const Duration(minutes: 1));
      await answer(tester, 'Start run');
      expect(rig.calls, isEmpty);
      expect(find.textContaining(moves), findsOneWidget);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Civil Dawn', offset: 0)});
    });

    testWidgets('with Stop at dawn clear, a dawn that passes does not hold the start back', (tester) async {
      await pressRun(tester, now: june, site: north);
      await tester.tap(find.textContaining('Stop at nautical dawn'));
      await tester.pump();
      later = DateTime.utc(2026, 6, 22, 2);
      await answer(tester, 'Start run');
      expect(rig.calls, contains('start'));
      expect(dawnStopsIn(rig.stored), isEmpty);
    });
  });

  group('the dawn stops of the sequence are the person\'s (#2501)', () {
    const north = TestSiteSettings(latitudeDeg: 53, longitudeDeg: 0.1);
    final june = DateTime.utc(2026, 6, 21, 23, 30);
    final civilSite = _site.copyWith(twilightDefinition: TwilightDefinition.civil);
    DateTime dawn(TwilightDefinition twilight, {SiteSettings site = _site, DateTime? from}) =>
        nightEnd(site.copyWith(twilightDefinition: twilight), from ?? _night)!;
    final astronomical = dawn(TwilightDefinition.astronomical);
    final nautical = dawn(TwilightDefinition.nautical);
    final civil = dawn(TwilightDefinition.civil);
    Duration min(int minutes) => Duration(minutes: minutes);
    String at(DateTime t) => _hhmm(t.toLocal());

    /// One target for each stop, in this order.
    Map<String, dynamic> stopping(List<PlanDawn> stops) => withChildren(_plan(), [
          for (final stop in stops)
            ...childrenOf(withDawnStops(_plan(), stop).body),
        ]);
    for (final (why, stop, site, now, title) in [
      ('nautical dawn −60 min', (label: 'Nautical Dawn', offset: -60), _site, _night,
          'Stop at nautical dawn −60 min (${at(nautical.subtract(min(60)))})'),
      ("the site's own dawn −30 min", (label: 'Astronomical Dawn', offset: -30), _site, _night,
          'Stop at dawn −30 min (${at(astronomical.subtract(min(30)))})'),
      ('40 min after a dawn that is over', (label: 'Astronomical Dawn', offset: 40), civilSite, astronomical.add(min(2)),
          'Stop at astronomical dawn +40 min (${at(astronomical.add(min(40)))})'),
      ("40 min after the site's own dawn that is over", (label: 'Astronomical Dawn', offset: 40), _site, astronomical.add(min(2)),
          'Stop at astronomical dawn +40 min (${at(astronomical.add(min(40)))})'),
      ("nautical dawn after the site's own dawn", (label: 'Nautical Dawn', offset: 0), _site, astronomical.add(min(2)),
          'Stop at nautical dawn (${at(nautical)})'),
      ('an hour after civil dawn, started after sunrise', (label: 'Civil Dawn', offset: 60), _site, civil.add(min(40)),
          'Stop at civil dawn +60 min (${at(civil.add(min(60)))})'),
    ]) {
      testWidgets('one that still comes stays, with its offset in the time: $why', (tester) async {
        await pressRun(tester, now: now, site: site, plan: stopping([stop]));
        expect(find.text(title), findsOneWidget);
        expect(find.textContaining('moves to'), findsNothing);
        await answer(tester, 'Start run');
        expect(dawnStopsIn(rig.stored), {stop});
      });
    }

    for (final (why, stop, site, now, to, shown) in [
      ('over', (label: 'Nautical Dawn', offset: -60), civilSite, nautical.subtract(min(30)), 'Civil Dawn', ''),
      ('never', (label: 'Astronomical Dawn', offset: -30), north, june, 'Nautical Dawn', 'It does not get fully dark tonight. '),
    ]) {
      testWidgets('an offset does not move with a stop that is $why, and Run says so', (tester) async {
        await pressRun(tester, now: now, site: site, plan: stopping([stop]));
        expect(
            find.textContaining(RegExp('^${shown}A dawn stop that cannot come moves to .*, without its offset\\.\$')),
            findsOneWidget);
        await answer(tester, 'Start run');
        expect(dawnStopsIn(rig.stored), {(label: to, offset: 0)});
      });
    }

    testWidgets('of several, one that is over stays while another still comes', (tester) async {
      const both = [(label: 'Astronomical Dawn', offset: 0), (label: 'Nautical Dawn', offset: 0)];
      for (final site in [_site, civilSite]) {
        await pressRun(tester, now: astronomical.add(min(2)), site: site, plan: stopping(both));
        expect(ticked(tester, 'Stop at dawn'), isTrue);
        expect(find.textContaining('moves to'), findsNothing);
        await answer(tester, 'Start run');
        expect(dawnStopsIn(rig.stored), both.toSet());
      }
    });

    testWidgets('of several, all move when none still comes', (tester) async {
      await pressRun(tester,
          now: nautical.add(min(2)),
          site: civilSite,
          plan: stopping([(label: 'Astronomical Dawn', offset: 0), (label: 'Nautical Dawn', offset: 0)]));
      expect(find.text('A dawn stop that cannot come moves to dawn (${at(civil)}).'), findsOneWidget);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Civil Dawn', offset: 0)});
    });

    testWidgets('of several, one that never comes moves, and the others stay', (tester) async {
      await pressRun(tester,
          now: june, site: north, plan: stopping([(label: 'Astronomical Dawn', offset: 15), (label: 'Civil Dawn', offset: 0)]));
      final to = at(dawn(TwilightDefinition.nautical, site: north, from: june));
      expect(
          find.text('It does not get fully dark tonight. '
              'A dawn stop that cannot come moves to nautical dawn ($to), without its offset.'),
          findsOneWidget);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Nautical Dawn', offset: 0), (label: 'Civil Dawn', offset: 0)});
    });

    testWidgets("after the site's dawn, one that never comes moves to one that still does", (tester) async {
      final site = north.copyWith(twilightDefinition: TwilightDefinition.nautical);
      final now = dawn(TwilightDefinition.nautical, site: north, from: june).add(min(2));
      await pressRun(tester,
          now: now, site: site, plan: stopping([(label: 'Astronomical Dawn', offset: 0), (label: 'Civil Dawn', offset: -5)]));
      final to = dawn(TwilightDefinition.civil, site: north, from: june).subtract(min(5));
      expect(
          find.text('A dawn stop that cannot come moves to civil dawn −5 min (${at(to)}).'),
          findsOneWidget);
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), {(label: 'Civil Dawn', offset: -5)});
    });

    testWidgets("one that still comes after the site's dawn goes when the box is cleared", (tester) async {
      await pressRun(tester, now: astronomical.add(min(2)), plan: stopping([(label: 'Nautical Dawn', offset: 0)]));
      await tester.tap(find.textContaining('Stop at nautical dawn'));
      await tester.pump();
      await answer(tester, 'Start run');
      expect(dawnStopsIn(rig.stored), isEmpty);
    });

    for (final (why, site, now, without) in [
      ('in September', _site, _day, 'Astronomical Dawn'),
      ('on a night without full dark', north, DateTime.utc(2026, 6, 21, 15), 'Nautical Dawn'),
    ]) {
      testWidgets('one stays for a start between sunset and dusk: $why', (tester) async {
        final dusk = darkStart(site.copyWith(twilightDefinition: TwilightDefinition.civil), now)!;
        const own = (label: 'Civil Dawn', offset: 0);
        await pressRun(tester, now: dusk.subtract(min(15)), site: site, plan: stopping([own]));
        expect(find.textContaining('Stop at civil dawn ('), findsOneWidget);
        await answer(tester, 'Start run');
        expect(dawnStopsIn(rig.stored), {own});

        await pressRun(tester, now: dusk.subtract(min(15)), site: site);
        await answer(tester, 'Start run');
        expect(dawnStopsIn(rig.stored), {(label: without, offset: 0)}, reason: 'a plan with no stop');

        await pressRun(tester, now: dusk.subtract(min(90)), site: site, plan: stopping([own]));
        expect(ticked(tester, 'Stop at dawn'), isFalse);
        await answer(tester, 'Start run');
        expect(dawnStopsIn(rig.stored), isEmpty, reason: 'by day');
      });
    }

    group('just before the start,', () {
      const nauticalStop = (label: 'Nautical Dawn', offset: 0);
      const civilStop = (label: 'Civil Dawn', offset: 0);
      const over = (label: 'Astronomical Dawn', offset: 0);
      final juneNautical = dawn(TwilightDefinition.nautical, site: north, from: june);
      final dusk = darkStart(civilSite, _day)!;

      /// Start run, with [edited] on an edit that is not saved, and a yes at Home
      /// after [meanwhile].
      Future<void> yesAtHome(WidgetTester tester,
          {required DateTime now,
          required SiteSettings site,
          required Map<String, dynamic> plan,
          required void Function() meanwhile,
          bool edited = true}) async {
        await pressRun(tester, now: now, site: site, plan: plan, mount: _HomeMount());
        final editor = c.read(sequenceEditorProvider.notifier)
          ..load(SequenceDetail(id: 'seq-1', name: 'M31', body: rig.stored));
        if (edited) editor.setNodeField(const [], 'Name', 'mine');
        rig.poseUnknown = true;
        await answer(tester, 'Start run');
        expect(rig.calls, isNot(contains('start')));
        meanwhile();
        await tester.tap(find.byKey(const Key('home-ask-yes')));
        await tester.pumpAndSettle();
      }

      for (final (why, site, start, own, changed, yes, stops) in [
        ('another device set a stop that still comes', north, june, [over], [(label: 'Civil Dawn', offset: -5)], june,
            {(label: 'Civil Dawn', offset: -5)}),
        ('another device added a stop that still comes, so one that is over stays', civilSite, astronomical.add(min(2)), [over],
            [over, nauticalStop], astronomical.add(min(3)), {over, nauticalStop}),
        ('another device set a stop that never comes', north, june, <PlanDawn>[], [(label: 'Astronomical Dawn', offset: 20)], june, {nauticalStop}),
        ('the dawn passed, and a lighter one still comes', north, june, [over], null, juneNautical.add(min(2)), {civilStop}),
        ('by day at the question, and the plan has a stop that now comes', _site, dusk.subtract(min(90)), [civilStop], null, dusk, {civilStop}),
        ('by day at the question, and the plan has a stop before a dawn that now comes', _site, dusk.subtract(min(90)),
            [(label: 'Civil Dawn', offset: -20)], null, dusk, {(label: 'Civil Dawn', offset: -20)}),
        ('by day at the question, and another device set a stop that now comes', _site, dusk.subtract(min(90)), <PlanDawn>[], [nauticalStop],
            dusk, {nauticalStop}),
      ]) {
        testWidgets('the answer goes into the copy on the rig: $why', (tester) async {
          await yesAtHome(tester,
              now: start,
              site: site,
              plan: own.isEmpty ? _plan() : stopping(own),
              meanwhile: () {
                if (changed != null) rig.stored = stopping(changed);
                later = yes;
              });
          expect(rig.calls.last, 'start');
          expect(dawnStopsIn(rig.stored), stops);
        });
      }

      testWidgets('a target that got its stop from Run gets the next dawn, beside a stop of the plan', (tester) async {
        for (final edited in [true, false]) {
          later = null;
          await yesAtHome(tester,
              now: june,
              site: north,
              edited: edited,
              plan: withChildren(_plan(), [...childrenOf(stopping([civilStop])), ...childrenOf(_plan())]),
              meanwhile: () {
                expect(dawnStopsIn(rig.stored), {civilStop, nauticalStop});
                later = juneNautical.add(min(2));
              });
          expect(rig.calls.last, 'start');
          expect(dawnStopsIn(rig.stored), {civilStop});
        }
      });

      testWidgets('with no dawn left to stop at the run does not start, and a message says so', (tester) async {
        await yesAtHome(tester,
            now: june,
            site: north,
            plan: _plan(),
            meanwhile: () => later = juneNautical.add(min(180)));
        expect(rig.calls, isNot(contains('start')));
        expect(find.text("The dawn to stop at has passed, so the run didn't start. Press Run to start without a stop at dawn."),
            findsOneWidget);
        expect(c.read(sequenceCommandBusyProvider), isFalse);
      });
    });

    testWidgets('a yes at Home after the hour and after that dawn stops at the next one', (tester) async {
      final hour = nautical.subtract(min(60)).toLocal();
      await pressRun(tester,
          now: _night,
          site: civilSite,
          plan: scheduleRunBody(stopping([(label: 'Nautical Dawn', offset: 0)]), hour,
              now: _night.toLocal(), daemonUtcOffsetMinutes: 0),
          mount: _HomeMount());
      rig.poseUnknown = true;
      await answer(tester, 'Start at ${_hhmm(hour)}');
      later = nautical.add(min(2));
      await tester.tap(find.byKey(const Key('home-ask-yes')));
      await tester.pumpAndSettle();
      expect(rig.calls.last, 'start');
      expect(dawnStopsIn(rig.stored), {(label: 'Civil Dawn', offset: 0)});
    });

    group('a plan that waits for the night itself,', () {
      const sunWait = <String, dynamic>{
        r'$type': 'OpenAstroAra.Sequencer.SequenceItem.Utility.WaitForSunAltitude, OpenAstroAra.Sequencer',
      };
      final hourWait = instructionForType(waitForTimeType)!.build()
        ..['SelectedProvider'] = timeProviderValue('Nautical Dusk');
      const own = (label: 'Civil Dawn', offset: -5);
      const nauticalStop = (label: 'Nautical Dawn', offset: 0);
      const civilStop = (label: 'Civil Dawn', offset: 0);
      final juneDay = DateTime.utc(2026, 6, 21, 15);
      SiteSettings at(double lat, [TwilightDefinition twilight = TwilightDefinition.astronomical]) =>
          north.copyWith(latitudeDeg: lat, twilightDefinition: twilight);
      Map<String, dynamic> waiting(List<PlanDawn> stops, {Map<String, dynamic> wait = sunWait}) {
        final plan = stops.isEmpty ? _plan() : stopping(stops);
        return withChildren(plan, [wait, ...childrenOf(plan)]);
      }

      for (final (why, site, now, wait, stop) in [
        ('a usual night', _site, _day, sunWait, (label: 'Astronomical Dawn', offset: 0)),
        ('no full dark', north, juneDay, sunWait, nauticalStop),
        ('no full dark, and a wait for an hour', north, juneDay, hourWait, nauticalStop),
        ('the sun only grazes full dark', at(48.56), juneDay, sunWait, nauticalStop),
        ('full dark comes the next night', at(48.72), DateTime.utc(2026, 6, 27, 23, 53), sunWait, nauticalStop),
        ('only civil dark', at(58), juneDay, sunWait, civilStop),
        ('no nautical dark, with that setting', at(58, TwilightDefinition.nautical), juneDay, sunWait, civilStop),
      ]) {
        testWidgets('started before the dark, gets the dawn after it: $why', (tester) async {
          await pressRun(tester, now: now, site: site, plan: waiting([], wait: wait));
          expect(ticked(tester, 'Stop at '), isTrue);
          await answer(tester, 'Start run');
          expect(dawnStopsIn(rig.stored), {stop});

          await pressRun(tester, now: now, site: site, plan: waiting([own], wait: wait));
          expect(find.textContaining('Stop at civil dawn −5 min ('), findsOneWidget);
          await answer(tester, 'Start run');
          expect(dawnStopsIn(rig.stored), {own}, reason: 'a stop of its own stays');
        });
      }

      for (final site in [at(63, TwilightDefinition.civil), at(78)]) {
        testWidgets('is told that no dawn stops it where no dark comes: ${site.latitudeDeg}', (tester) async {
          await pressRun(tester, now: juneDay, site: site, plan: waiting([own]));
          expect(ticked(tester, 'Stop at dawn'), isFalse);
          expect(find.textContaining('It does not get fully dark tonight. No dawn stop'), findsOneWidget);
          await answer(tester, 'Start run');
          expect(dawnStopsIn(rig.stored), isEmpty);
        });
      }

      testWidgets('gets the same after a yes at Home', (tester) async {
        // At dusk, and once the lighter dark is there.
        for (final (yes, stops, stored) in [
          for (final yes in [DateTime.utc(2026, 6, 21, 22), DateTime.utc(2026, 6, 21, 23, 45)]) ...[
            (yes, <PlanDawn>[], nauticalStop),
            (yes, [own], own),
          ],
        ]) {
          later = null;
          await pressRun(tester, now: juneDay, site: north, plan: waiting(stops), mount: _HomeMount());
          rig.poseUnknown = true;
          await answer(tester, 'Start run');
          expect(dawnStopsIn(rig.stored), {stored});
          later = yes;
          await tester.tap(find.byKey(const Key('home-ask-yes')));
          await tester.pumpAndSettle();
          expect(rig.calls.last, 'start');
          expect(dawnStopsIn(rig.stored), {stored});
        }
      });
    });

    testWidgets('the words that the dawn stop changed go when another start is picked', (tester) async {
      for (final pick in [['At dark ('], ['Pick a time', 'OK']]) {
        later = null;
        await pressRun(tester,
            now: civil.add(min(40)), plan: stopping([(label: 'Civil Dawn', offset: 60)]));
        later = civil.add(min(61));
        await answer(tester, 'Start run');
        expect(find.textContaining('changed just now'), findsOneWidget);
        for (final tap in pick) {
          await tester.tap(find.textContaining(tap));
          await tester.pumpAndSettle();
        }
        expect(find.textContaining('changed just now'), findsNothing);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
    });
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
    expect(dawnStopsIn(rig.stored), {(label: 'Astronomical Dawn', offset: 0)});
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
    expect(dawnStopsIn(rig.stored), {(label: 'Astronomical Dawn', offset: 0)});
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
    expect(dawnStopsIn(rig.stored), {(label: 'Astronomical Dawn', offset: 0)});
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
        expect(dawnStopsIn(childrenOf(rig.stored)[at]), {(label: 'Astronomical Dawn', offset: 0)});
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
      expect(dawnStopsIn(rig.stored), {(label: 'Astronomical Dawn', offset: 0)});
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
    final plan = withDawnStops(_plan(), (label: 'Civil Dawn', offset: 0)).body;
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
