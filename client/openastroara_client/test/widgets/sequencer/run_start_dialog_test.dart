import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/run_start_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/services/time_sync_api.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/state/setup/setup_readiness.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/state/time_sync_state.dart';
import 'package:openastroara/state/turns_by_hand_state.dart';
import 'package:openastroara/util/sky_tonight.dart';
import 'package:openastroara/widgets/sequencer/sequencer_toolbar.dart';

import '../../support/settings_values.dart';
import 'toolbar_surface.dart';

/// The rig: one stored plan, what it was sent and whether it was started.
class _Rig implements SequenceClient {
  _Rig(this.stored);
  Map<String, dynamic> stored;
  final calls = <String>[];
  Object? readError;
  String? modified;

  @override
  Future<SequenceDetail> getSequenceDetail(String id) async {
    if (readError case final e?) throw e;
    return SequenceDetail(id: id, name: 'M31', body: stored, modifiedUtc: modified);
  }

  @override
  Future<SequenceDetail> updateSequence(String id,
      {String? name, String? description, Map<String, dynamic>? body}) async {
    calls.add('save');
    stored = body!;
    return SequenceDetail(id: id, name: 'M31', body: stored, modifiedUtc: 'v2');
  }

  @override
  Future<String> start(String id) async {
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

const _site = TestSiteSettings(latitudeDeg: 35, longitudeDeg: -105);
final _night = DateTime.utc(2026, 9, 26, 5);
final _day = DateTime.utc(2026, 9, 25, 21);

String _hhmm(DateTime t) =>
    '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';

Map<String, dynamic> _plan() => buildImagingRunBody(
    raDeg: 10, decDeg: 41, targetName: 'M31', exposureSeconds: 120, frameCount: 10);

List<String> _steps(Map<String, dynamic> body) => [
      for (final c in childrenOf(body)) c['${r'$'}type'].toString().split(',').first.split('.').last,
    ];

void main() {
  late _Rig rig;
  late _Clock clock;
  late ProviderContainer c;

  Future<void> pressRun(WidgetTester tester,
      {required DateTime now,
      Map<String, dynamic>? plan,
      SiteSettings site = _site,
      bool byHand = false,
      int times = 1}) async {
    await wideSurface(tester);
    rig = _Rig(plan ?? _plan());
    clock = _Clock(0);
    c = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(rig),
      timeSyncApiProvider.overrideWithValue(clock),
      setupPolarAlignStateProvider.overrideWithValue(SetupStepState.done),
      clockProvider.overrideWithValue(() => now.toLocal()),
      siteSettingsProvider.overrideWith(() => _Site(site)),
      turnsByHandProvider.overrideWithValue(byHand),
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
