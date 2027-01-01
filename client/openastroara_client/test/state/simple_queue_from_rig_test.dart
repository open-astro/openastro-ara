import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/time_sync_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/state/alarm/local_emergency_stop_state.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/queued_targets.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/sequence/trigger_catalog.dart';
import 'package:openastroara/models/sequence/run_start_body.dart' show withDawnStops;
import 'package:openastroara/screens/simple/simple_queue_screen.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/services/custom_targets_service.dart';
import 'package:openastroara/services/dso_catalog_service.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/state/equipment/filter_wheel_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/state/plan_edit_lost_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/simple_start_state.dart';
import 'package:openastroara/state/sky_atlas/custom_targets_state.dart';
import 'package:openastroara/state/sky_atlas/dso_catalog_state.dart';
import 'package:openastroara/state/sky_atlas/plan_framing_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/util/input_coordinates.dart';
import 'package:openastroara/util/sky_tonight.dart';
import 'package:openastroara/widgets/sequencer/run_start_dialog.dart';

import '../support/fake_section_rig.dart';
import '../support/imaging_sections.dart';
import '../support/phd2_section.dart';
import '../support/settings_values.dart';

/// Record 0010 — the list of the night is the rig's: a device that did not
/// make it (a restart, a second one) reads it back from there.

const _m31 = PlanetariumSelection(
  name: 'Andromeda Galaxy',
  kind: 'Galaxy',
  raHours: 0.73,
  decDeg: 41.4,
  raJ2000Hours: 0.71,
  decJ2000Deg: 41.27,
  altDeg: 62.4,
  maxAltDeg: 74.2,
  designations: ['M 31'],
);

const _m42 = PlanetariumSelection(
  name: 'M42',
  kind: 'Nebula',
  raHours: 5.59,
  decDeg: -5.39,
  raJ2000Hours: 5.59,
  decJ2000Deg: -5.39,
  altDeg: 30,
  maxAltDeg: 45,
);

const _m45 = PlanetariumSelection(
  name: 'M45',
  kind: 'Cluster',
  raHours: 3.81,
  decDeg: 24.19,
  raJ2000Hours: 3.79,
  decJ2000Deg: 24.12,
  altDeg: 60,
  maxAltDeg: 70,
);

const _m42Framed = PlanFraming(
  on: true,
  raDeg: 84.1,
  decDeg: -5.1,
  rotationDeg: 135,
  name: 'M42',
);

class _Sel extends PlanetariumSelectionNotifier {
  @override
  PlanetariumSelection? build() => null;
}

/// The rig: the sequences it keeps and what runs.
class _Rig implements SequenceClient {
  final bodies = <String, Map<String, dynamic>>{};
  final descriptions = <String, String?>{};
  final names = <String, String>{};
  final changed = <String, DateTime>{};
  final runs = <String, SequenceRunState>{};
  final began = <String, DateTime>{};
  final places = <String, (String, int)>{};
  final reasons = <String, (String, String)>{};
  final planFrames = <String, Map<String, List<int>>>{};
  DateTime now = DateTime.utc(2026, 12, 16, 20);

  int writes = 0;

  /// The link drops at every write.
  bool writeFails = false;

  /// Runs at the next read of a run.
  void Function()? whileRun;

  /// Runs once the next write counts.
  void Function()? whileWriting;

  /// The next write counts, and its answer does not come.
  bool answerLost = false;

  /// Runs while the rig answers a read of a sequence.
  void Function()? whileReading;

  /// Runs while the rig makes a sequence.
  void Function()? whileMaking;

  @override
  Future<String> create(
    String name,
    Map<String, dynamic> body, {
    String? description,
    String? idempotencyKey,
  }) async {
    whileMaking?.call();
    final id = 'seq-${bodies.length + 1}';
    bodies[id] = body;
    descriptions[id] = description;
    changed[id] = now;
    return id;
  }

  @override
  Future<SequenceDetail> getSequenceDetail(String id) async {
    final body = bodies[id]!;
    whileReading?.call();
    return SequenceDetail(id: id, name: names[id] ?? '', body: body);
  }

  @override
  Future<SequenceDetail> updateSequence(
    String id, {
    String? name,
    String? description,
    Map<String, dynamic>? body,
  }) async {
    if (writeFails) throw StateError('link dropped');
    if (body != null) bodies[id] = body;
    writes++;
    changed[id] = now;
    final then = whileWriting;
    whileWriting = null;
    then?.call();
    if (answerLost) {
      answerLost = false;
      throw StateError('answer lost');
    }
    return SequenceDetail(id: id, body: bodies[id]!);
  }

  /// Holds back the answer to the next read of the list, which says what was so
  /// when it was asked.
  Completer<void>? holdList;

  /// How often the rig was asked for its sequences.
  int lists = 0;

  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async {
    final page = SequencePage(
      items: [
        for (final id in bodies.keys)
          SequenceListItem(
            id: id,
            description: descriptions[id],
            modifiedUtc: changed[id],
            currentRunState: runs[id],
          ),
      ],
    );
    lists++;
    final hold = holdList;
    holdList = null;
    await hold?.future;
    return page;
  }

  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async {
    if (starts.isNotEmpty) await holdRun?.future;
    final then = whileRun;
    whileRun = null;
    then?.call();
    return runs[id] == null
      ? null
      : SequenceRunStateInfo(
          sequenceId: id,
          state: runs[id],
          reasonCode: reasons[id]?.$1,
          reasonText: reasons[id]?.$2,
          givesWay: ownFlats == id,
          startedUtc: began[id],
          currentBlockName: places[id]?.$1,
          planFramesDone: places[id]?.$2 ?? 0,
        );
  }

  /// Holds back the state of a run that was started here.
  Completer<void>? holdRun;

  @override
  Future<Map<String, List<int>>?> getPlanFrames(String id) async =>
      planFrames[id];

  @override
  Future<bool> deleteSequence(String id) async => bodies.remove(id) != null;
  final starts = <String>[];

  /// Flats that Ara started by itself after a night: a plan ends them.
  String? ownFlats;

  /// One plan at a time, as the rig has it (#1185). A plan that runs already is
  /// answered as if it had just started. False: a rig from before that.
  bool onePlan = true;

  /// The next start is refused: the position of the mount is not verified.
  bool poseUnknown = false;
  @override
  Future<String> start(String id) async {
    starts.add(id);
    if (poseUnknown) {
      poseUnknown = false;
      final request = RequestOptions(path: '/api/v1/sequences/$id/start');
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
    for (final MapEntry(key: other, value: state) in runs.entries) {
      if (onePlan && other != id && other != ownFlats && state.isActive) {
        final request = RequestOptions(path: '/api/v1/sequences/$id/start');
        throw DioException.badResponse(
          statusCode: 409,
          requestOptions: request,
          response: Response(
            requestOptions: request,
            statusCode: 409,
            data: {
              'reason': 'another-plan-running',
              'running_sequence_id': other,
              'running_sequence_name': names[other],
              'running_state': state.name,
            },
          ),
        );
      }
    }
    runs[id] = SequenceRunState.running;
    reasons.remove(id);
    return 'op';
  }

  /// The live edits sent. The rig takes them for a plan that runs only.
  final live = <String>[];
  SequenceDetail _live(
    String edit,
    String id,
    void Function(List<Map<String, dynamic>> blocks) apply,
  ) {
    live.add('$edit $id');
    if (!(runs[id]?.isActive ?? false)) {
      final request = RequestOptions(path: '/api/v1/sequences/$id/run/items');
      throw DioException.badResponse(
        statusCode: 409,
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 409,
          data: {'detail': 'Sequence $id: no active run for this sequence'},
        ),
      );
    }
    final blocks = childrenOf(bodies[id]!);
    apply(blocks);
    return SequenceDetail(
      id: id,
      body: bodies[id] = withChildren(bodies[id]!, blocks),
    );
  }

  @override
  Future<SequenceDetail> addRunItem(
    String id, {
    required List<int> parentPath,
    int? index,
    required Map<String, dynamic> item,
  }) async => _live('add', id, (b) => b.insert(index ?? b.length, item));

  @override
  Future<SequenceDetail> removeRunItem(String id, List<int> path) async =>
      _live('remove', id, (b) => b.removeAt(path.single));

  @override
  Future<SequenceDetail> moveRunItem(
    String id,
    List<int> path,
    int newIndex,
  ) async =>
      _live('move', id, (b) => b.insert(newIndex, b.removeAt(path.single)));

  /// The target blocks of a plan, in its order.
  List<String> blocks(String id) => [
    for (final b in queuedBlocksOf(bodies[id]!)) b.name,
  ];

  @override
  void close() {}
  @override
  void noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Wheel extends FilterWheelNotifier {
  @override
  Future<FilterWheelStatus?> build() async => FilterWheelStatus(
    deviceId: 'w',
    name: 'Wheel',
    connectionState: EquipmentConnectionState.connected,
    runtimeState: 'idle',
    currentSlot: 0,
    slots: const [],
  );
}

class _Guider extends GuiderStatusNotifier {
  _Guider([this.connection = 'connected']);
  final String connection;

  @override
  Future<GuiderStatus?> build() async => GuiderStatus.fromJson({
    'device_id': 'g',
    'name': 'Guider',
    'state': connection,
    'runtime': {'state': connection == 'connected' ? 'guiding' : 'idle'},
  });
}

const _serverA = AraServer(hostname: 'a.invalid', port: 5555);

/// The rig the app is on.
class _Server extends Notifier<AraServer?> {
  @override
  AraServer? build() => _serverA;
  void go(AraServer? to) => state = to;
}

class _SiteAt extends SiteSettingsNotifier {
  _SiteAt(this.site);
  final SiteSettings site;

  @override
  LoadedSection<SiteSettings> build() =>
      LoadedSection(value: site, source: SectionSource.rig);
}

/// A site that is in once [answer] comes, when it is asked for; with [opened]
/// not for the read as the app opens, and at once after the one that waits.
class _SlowSite extends SiteSettingsNotifier {
  _SlowSite(this.site, this.answer, {this.opened = false});
  final bool opened;
  int _asked = 0;
  final SiteSettings site;
  final Future<void> answer;

  @override
  LoadedSection<SiteSettings> build() => const LoadedSection();

  @override
  Future<SiteSettings?> rigCopy() async {
    final n = ++_asked;
    if (opened && n == 1) return null;
    if (!opened || n == 2) await answer;
    if (ref.mounted) state = LoadedSection(value: site, source: SectionSource.rig);
    return site;
  }
}

class _Recent extends CustomTargetsNotifier {
  _Recent(this.targets);
  final List<CustomTarget> targets;

  @override
  Future<List<CustomTarget>> build() async => targets;
}

/// Where the go-to of the list's only target points.
Object? _goesTo(_Rig rig) {
  Object? found;
  void walk(Map<String, dynamic> n) {
    if (n[r'$type'] == centerAndRotateType ||
        n[r'$type'] == slewScopeToRaDecType && n['Center'] != false) {
      found ??= n['Coordinates'];
    }
    childrenOf(n).forEach(walk);
  }

  walk(rig.bodies.values.single);
  return found;
}

/// A device on [rig]: an app just opened.
ProviderContainer _device(
  _Rig rig, {
  bool guider = false,
  bool connected = true,
  List<CustomTarget> recent = const [],
  Future<void>? catalogReady,
  SiteSettings? site,
  ProfileApi? profile,
  Future<TimeSyncClockError?> Function()? clock,
  _SlowSite? slowSite,
  NotifierProvider<_Server, AraServer?>? server,
  _Rig? otherRig,
}) {
  final c = ProviderContainer(
    overrides: [
      ...imagingSectionsFromRig(),
      if (clock != null)
        timeSyncClockErrorProvider.overrideWith((ref) => clock()),
      if (server != null) ...[
        activeServerProvider.overrideWith((ref) => ref.watch(server)),
        timeSyncApiProvider.overrideWithValue(null),
        profileApiProvider.overrideWithValue(null),
      ],
      sequenceApiProvider.overrideWith(
        (ref) => switch (server == null ? _serverA : ref.watch(server)) {
          _serverA => rig,
          null => null,
          _ => otherRig,
        },
      ),
      planetariumSelectionProvider.overrideWith(_Sel.new),
      filterWheelProvider.overrideWith(_Wheel.new),
      if (guider) ...[
        guiderStatusProvider.overrideWith(
          () => _Guider(connected ? 'connected' : 'disconnected'),
        ),
        phd2FromRig(),
      ],
      clockProvider.overrideWithValue(() => rig.now),
      // A [profile] says itself whether the site can be read.
      if (profile == null)
        siteSettingsProvider.overrideWith(
          () => slowSite ?? _SiteAt(site ?? const TestSiteSettings()),
        )
      else
        profileApiProvider.overrideWithValue(profile),
      customTargetsProvider.overrideWith(() => _Recent(recent)),
      bundledCatalogProvider.overrideWith(
        (ref) async => const [
          PlanningDso(
            id: 'NGC1976',
            name: 'Orion Nebula',
            type: 'HII',
            magnitude: 4,
            raDeg: 83.82,
            decDeg: -5.39,
            aliases: ['M 42'],
          ),
        ],
      ),
      dsoCatalogProvider.overrideWith(
        (ref) async {
          await catalogReady;
          return const [
          PlanningDso(
            id: 'NGC0224',
            name: 'Andromeda Galaxy',
            type: 'Galaxy',
            magnitude: 3.4,
            raDeg: 10.7,
            decDeg: 41.3,
            aliases: ['M 31'],
          ),
        ];
        },
      ),
    ],
  );
  addTearDown(c.dispose);
  c.listen(sequenceRunStateProvider, (_, _) {});
  return c;
}

const _lrgb = [
  FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 30),
  FilterPlanStep(filterName: 'Ha', exposureSeconds: 300, frameCount: 12),
];
const _oiii = [
  FilterPlanStep(filterName: 'OIII', exposureSeconds: 300, frameCount: 20),
];
const _colour = [
  FilterPlanStep(filterName: '', exposureSeconds: 60, frameCount: 200),
];

Future<void> _queue(
  ProviderContainer c,
  PlanetariumSelection target,
  List<FilterPlanStep> steps, {
  int? gain,
  SimpleTargetFlats flats = SimpleTargetFlats.none,
  bool guide = true,
}) async {
  c.read(planetariumSelectionProvider.notifier).set(target);
  c.read(simpleRunPlanProvider.notifier).load(steps);
  c.read(simpleRunGainProvider.notifier).seed(gain);
  c.read(simpleRunFlatsProvider.notifier).set(flats);
  if (!guide) c.read(simpleRunGuideProvider.notifier).set(false);
  expect(await c.read(simpleRunProvider.notifier).create(), isTrue);
}

Future<SimpleRun> _open(ProviderContainer c) async {
  await c.read(simpleRunProvider.notifier).readFromRig();
  await pumpEventQueue();
  return c.read(simpleRunProvider);
}

List<(String, double, int)> _rows(SimpleTarget t) => [
  for (final s in t.steps) (s.filterName, s.exposureSeconds, s.frameCount),
];

Map<String, dynamic> calibrationBlock() => {
  ...instructionForType(sequentialContainerType)!.build(),
  'Name': kCalibrationBlockName,
};

void main() {
  late _Rig rig;
  late ProviderContainer phone;

  setUp(() {
    rig = _Rig();
    phone = _device(rig);
  });

  /// The kinds of step in each target's block, by its name.
  Map<String, List<Object?>> stepsOf(_Rig rig) => {
    for (final b in childrenOf(rig.bodies.values.single))
      if (isContainer(b)) b['Name'] as String: [for (final c in childrenOf(b)) c[r'$type']],
  };

  // Preflight starts no guiding, so the queue must hold the step (user, 2026-12-22).
  test('a queue made before the rig had a guider starts guiding once one is there', () async {
    await _queue(phone, _m31, _lrgb, gain: 100);
    await _queue(phone, _m42, _oiii);
    expect(stepsOf(rig)['Andromeda Galaxy'], isNot(contains(startGuidingType)), reason: 'precondition: no guider yet');
    // A change made in Standard, which Simple does not read.
    final body = rig.bodies.values.single;
    rig.bodies[rig.bodies.keys.single] = withChildren(body, [
      for (final b in childrenOf(body))
        b['Name'] == 'M42' ? withChildren(b, [...childrenOf(b), {r'$type': annotationType, 'Text': 'mine'}]) : b,
    ]);
    final later = _device(rig, guider: true);
    await later.read(guiderStatusProvider.future);
    await _open(later);
    rig.writes = 0;
    expect(await later.read(simpleRunProvider.notifier).start(), isTrue);
    expect(rig.writes, 1, reason: 'one write: a start that breaks off loses no target');
    expect(stepsOf(rig)['M42'], contains(annotationType));
    final steps = stepsOf(rig);
    expect(steps.keys.where({'Andromeda Galaxy', 'M42'}.contains), ['Andromeda Galaxy', 'M42'], reason: 'their order');
    for (final name in ['Andromeda Galaxy', 'M42']) {
      expect(steps[name], contains(startGuidingType), reason: name);
      expect(steps[name], isNot(contains(trackingProbeType)), reason: name);
    }
    // The loops: dither for the unguided guard and re-centre, the flip calibrates.
    final triggers = <Object?>[];
    void walk(Map<String, dynamic> n) {
      for (final t in triggersOf(n)) {
        triggers.add(t[r'$type']);
        if (t[r'$type'] == meridianFlipTriggerType) expect(t['RecalibrateGuider'], isTrue);
      }
      childrenOf(n).forEach(walk);
    }

    walk(rig.bodies.values.single);
    expect(triggers.where((t) => t == ditherAfterExposuresType), hasLength(3), reason: 'one per filter loop');
    expect(triggers, isNot(contains(unguidedExposureGuardType)));
    expect(triggers, isNot(contains(centerAfterDriftType)));
    final run = later.read(simpleRunProvider);
    expect(_rows(run.targets.first), [('L', 120, 30), ('Ha', 300, 12)]);
    expect(run.targets.first.gain, 100);
    expect(rig.runs.values, [SequenceRunState.running]);
  });

  test("a target edited while Standard's Sequence tab holds the queue is on the rig once", () async {
    await _queue(phone, _m31, _lrgb);
    await _queue(phone, _m42, _oiii);
    final id = rig.bodies.keys.single;
    phone.read(sequenceEditorProvider.notifier).load(await rig.getSequenceDetail(id));
    expect(await phone.read(simpleRunProvider.notifier).edit(0, _oiii), isTrue);
    expect(
      [for (final b in childrenOf(rig.bodies[id]!)) if (isContainer(b)) b['Name']].where({'Andromeda Galaxy', 'M42'}.contains),
      ['Andromeda Galaxy', 'M42'],
    );
  });

  test("a target removed in Simple leaves the unsaved settings of Standard's Sequence tab", () async {
    await _queue(phone, _m31, _lrgb);
    await _queue(phone, _m42, _oiii);
    final id = rig.bodies.keys.single;
    final editor = phone.read(sequenceEditorProvider.notifier)..load(await rig.getSequenceDetail(id));
    Iterable<Object?> exposures(Map<String, dynamic> n) => [n['ExposureTime'], ...childrenOf(n).expand(exposures)].nonNulls;
    NodePath? exposure(Map<String, dynamic> n, NodePath at) {
      if (n['ExposureTime'] != null) return at;
      for (final (i, c) in childrenOf(n).indexed) {
        if (exposure(c, [...at, i]) case final found?) return found;
      }
      return null;
    }

    Map<String, dynamic> body() => phone.read(sequenceEditorProvider)!.body;
    final m42 = indexOfTargetBlock(body(), 'M42');
    editor.setNodeField(exposure(childrenOf(body())[m42], [m42])!, 'ExposureTime', 77.0);
    expect(exposures(body()), contains(77.0), reason: 'precondition');

    await phone.read(simpleRunProvider.notifier).remove('Andromeda Galaxy');

    expect(indexOfTargetBlock(body(), 'Andromeda Galaxy'), -1);
    expect(exposures(body()), contains(77.0));
    expect(phone.read(sequenceEditorProvider)!.isDirty, isTrue, reason: 'still to be saved');

    // A step moved there has no place in the new queue: the tab shows the queue as it is.
    await _queue(phone, _m31, _lrgb);
    editor.load(await rig.getSequenceDetail(id));
    editor.removeNode([indexOfTargetBlock(body(), 'M42')]);
    expect(phone.read(sequenceEditorProvider)!.isDirty, isTrue, reason: 'precondition');
    await phone.read(simpleRunProvider.notifier).remove('M42');
    expect(body(), rig.bodies[id]);
  });

  test('a target queued without guiding stays so when the queue starts', () async {
    final c = _device(rig, guider: true);
    await _queue(c, _m31, _lrgb, guide: false);
    final before = stepsOf(rig);
    expect(await c.read(simpleRunProvider.notifier).start(), isTrue);
    expect(stepsOf(rig)['Andromeda Galaxy'], before['Andromeda Galaxy']);
    expect(before['Andromeda Galaxy'], isNot(contains(startGuidingType)));
  });

  test('a second device shows the whole list, not started', () async {
    await _queue(
      phone,
      _m31,
      _lrgb,
      gain: 100,
      flats: SimpleTargetFlats.endOfNight,
    );
    phone.read(planFramingProvider.notifier).set(_m42Framed);
    await _queue(
      phone,
      _m42,
      _oiii,
      gain: 139,
      flats: SimpleTargetFlats.afterTarget,
    );
    final made = phone.read(simpleRunProvider);

    final tablet = _device(rig);
    final run = await _open(tablet);

    expect(run.sequenceId, made.sequenceId);
    expect(run.started, isFalse);
    expect([for (final t in run.targets) t.name], [
      'Andromeda Galaxy',
      'M42',
      'Flats',
    ]);
    final [m31, m42, flats] = run.targets;
    expect(m31.tag, made.targets[0].tag);
    expect(_rows(m31), _rows(made.targets[0]));
    expect(m31.gain, 100);
    expect(m31.flats, SimpleTargetFlats.endOfNight);
    expect(m31.raDeg, closeTo(0.71 * 15, 1e-6));
    expect(m31.decDeg, closeTo(41.27, 1e-6));
    expect(m31.positionAngleDeg, isNull);
    expect(_rows(m42), _rows(made.targets[1]));
    expect(m42.flats, SimpleTargetFlats.afterTarget);
    expect(m42.positionAngleDeg, 135);
    expect(m42.framingRaDeg, closeTo(84.1, 1e-6));
    expect(m42.framingDecDeg, closeTo(-5.1, 1e-6));
    expect(flats.calibration, isTrue);
    expect(_rows(flats), _rows(made.targets[2]));
    expect(tablet.read(selectedSequenceIdProvider), made.sequenceId);
  });

  group('a framed target read back', () {
    CustomTarget typed(String name, double ra, double dec) => CustomTarget(
      name: name,
      raDeg: ra,
      decDeg: dec,
      typedAsJNow: false,
      savedUtc: DateTime.utc(2026, 12, 16, 18),
    );

    Future<void> queueFramed([PlanetariumSelection sel = _m42]) async {
      phone.read(planFramingProvider.notifier).set(
        PlanFraming(
          on: true, raDeg: 84.1, decDeg: -5.1, rotationDeg: 135, name: sel.name),
      );
      await _queue(phone, sel, _oiii);
      expect(_goesTo(rig), inputCoordinatesFromDeg(84.1, -5.1));
    }

    for (final (title, recent, at) in [
      ("the catalog's place", <CustomTarget>[], (83.82, -5.39)),
      ('where it was typed, not the object of that name', [typed('M42', 85, -6)], (85.0, -6.0)),
      ("the catalog's place, when the typed one is another sky", [typed('M42', 200, 30)], (83.82, -5.39)),
    ]) {
      test('goes back to $title when its framing is cleared', () async {
        await queueFramed();
        final tablet = _device(rig, recent: recent);
        final t = (await _open(tablet)).targets.single;
        expect(t.placeKnown, isTrue);
        expect((t.raDeg, t.decDeg), at);
        expect(t.framingRaDeg, closeTo(84.1, 1e-6));
        expect(t.framingDecDeg, closeTo(-5.1, 1e-6));
        // Read again (a reconnect): still known.
        expect((await _open(tablet)).targets.single.raDeg, at.$1);
        final run = tablet.read(simpleRunProvider.notifier);
        expect(await run.edit(0, _oiii), isTrue);
        expect(_goesTo(rig), inputCoordinatesFromDeg(84.1, -5.1));
        expect(await run.edit(0, _oiii, unframe: true), isTrue);
        expect(_goesTo(rig), inputCoordinatesFromDeg(at.$1, at.$2));
      });
    }

    test('keeps its framing when nothing says where the target is', () async {
      await queueFramed(const PlanetariumSelection(
        name: 'My dust', kind: '', raHours: 5.59, decDeg: -5.39,
        raJ2000Hours: 5.59, decJ2000Deg: -5.39, altDeg: 30, maxAltDeg: 45,
      ));
      final tablet = _device(rig);
      final t = (await _open(tablet)).targets.single;
      expect(t.placeKnown, isFalse);
      expect(t.positionAngleDeg, 135);
      expect(await tablet.read(simpleRunProvider.notifier).edit(0, _oiii, unframe: true), isTrue);
      expect(tablet.read(simpleRunProvider).targets.single.positionAngleDeg, 135);
      expect(_goesTo(rig), inputCoordinatesFromDeg(84.1, -5.1));
    });
  });

  test('a target set to no guiding stops the guider first, and stays so', () async {
    phone = _device(rig, guider: true);
    await _queue(phone, _m31, _oiii, guide: false);
    await _queue(phone, _m42, _oiii);

    List<Object?> steps(String name) => [
      for (final c in childrenOf(rig.bodies.values.single))
        if (c['Name'] == name)
          for (final s in childrenOf(c)) s[r'$type'],
    ];
    expect(steps('Andromeda Galaxy').first, stopGuidingType, reason: 'a go-to starts guiding again when it found it on');
    expect(steps('Andromeda Galaxy'), isNot(contains(startGuidingType)));
    expect(steps('M42'), contains(startGuidingType), reason: 'guiding is on for each new target');
    expect(steps('M42'), isNot(contains(stopGuidingType)));

    final tablet = _device(rig, guider: true);
    expect([for (final t in (await _open(tablet)).targets) t.guide], [false, true]);
    // An edit, and Undo after a removal, make the block again.
    expect(await tablet.read(simpleRunProvider.notifier).edit(0, _lrgb, gain: 100), isTrue);
    expect(steps('Andromeda Galaxy'), isNot(contains(startGuidingType)));
    expect(tablet.read(simpleRunProvider).targets.first.guide, isFalse);
  });

  test('no guiding holds for a list made before the guider is connected', () async {
    phone = _device(rig, guider: true, connected: false);
    await _queue(phone, _m31, _oiii);
    await _queue(phone, _m42, _oiii, guide: false);
    final m42 = childrenOf(rig.bodies.values.single)
        .firstWhere((c) => c['Name'] == 'M42');
    expect(childrenOf(m42).first[r'$type'], stopGuidingType,
        reason: 'M31 left the guider guiding');
  });

  test('the next target joins the list that was read back', () async {
    await _queue(phone, _m31, _lrgb);
    final tablet = _device(rig);
    await _open(tablet);
    await _queue(tablet, _m42, _colour);
    expect(rig.bodies, hasLength(1));
    expect([for (final b in queuedBlocksOf(rig.bodies['seq-1']!)) b.name], ['Andromeda Galaxy', 'M42']);
  });

  test('a list another device started is running here', () async {
    await _queue(phone, _m31, _lrgb);
    final tablet = _device(rig);
    await _open(tablet);
    rig.runs['seq-1'] = SequenceRunState.running;
    final run = await _open(tablet);
    expect(run.started, isTrue);
    await tablet.read(sequenceRunStateProvider.notifier).refresh();
    expect(
      simpleRunPhase(run, tablet.read(sequenceRunStateProvider).value),
      SimpleRunPhase.imaging,
    );
  });

  test('a list started in the full UI reads back the same, with the start and the dawn picked there', () async {
    await _queue(
      phone,
      _m31,
      _lrgb,
      gain: 100,
      flats: SimpleTargetFlats.endOfNight,
    );
    await _queue(phone, _m42, _oiii, flats: SimpleTargetFlats.afterTarget);
    final tablet = _device(rig);
    final made = await _open(tablet);
    expect(made.startAt, isNull);

    // More than 12 hours ahead: the run is on, so the rig does wait that long.
    final at = rig.now.add(const Duration(hours: 13)).toLocal();
    rig.bodies['seq-1'] = withDawnStops(
      RunStart(
        at: at,
        park: false,
      ).applyTo(rig.bodies['seq-1']!, now: rig.now.toLocal()),
      (label: 'Nautical Dawn', offset: 0),
    ).body;
    rig.runs['seq-1'] = SequenceRunState.running;
    rig.began['seq-1'] = rig.now;
    await tablet.read(sequenceRunStateProvider.notifier).refresh();
    await pumpEventQueue();

    final run = tablet.read(simpleRunProvider);
    expect(run.started, isTrue);
    expect(run.startAt, at);
    expect(run.dawnStop, 'Nautical Dawn');
    expect(
      [for (final t in run.targets) (t.name, t.gain, t.flats, '${_rows(t)}')],
      [for (final t in made.targets) (t.name, t.gain, t.flats, '${_rows(t)}')],
    );
  });

  group('a start time of a run the rig forgot', () {
    late String id;
    List<String> waits() => [
      for (final c in childrenOf(rig.bodies[id]!))
        if (c[r'$type'] == waitForTimeType) '${c['Hours']}:${c['Minutes']}',
    ];

    setUp(() async {
      rig.now = DateTime(2026, 12, 16, 18).toUtc();
      await _queue(phone, _m31, _oiii);
      final started = await (phone.read(simpleRunProvider.notifier)
          ..pickStart(DateTime(2026, 12, 16, 21)))
          .startQueue();
      expect(started, isTrue);
      id = phone.read(simpleRunProvider).sequenceId!;
      expect(waits(), contains('21:0'));
      rig.runs.clear(); // the daemon restarted
    });

    test('once it has passed, Start leaves no wait until tomorrow', () async {
      rig.now = DateTime(2026, 12, 16, 22, 30).toUtc();
      final again = _device(rig);
      final run = await _open(again);
      expect((run.started, run.startAt), (false, DateTime(2026, 12, 16, 21)), reason: 'its hour, passed: now');
      expect(await again.read(simpleRunProvider.notifier).start(), isTrue);
      expect(waits(), isEmpty);
    });

    test('Start now on the sheet takes the old wait out too', () async {
      rig.now = DateTime(2026, 12, 16, 20).toUtc();
      final again = _device(rig);
      await _open(again);
      final list = again.read(simpleRunProvider.notifier)..pickStart(null);
      expect(await list.startQueue(), isTrue);
      expect(waits(), isEmpty);
      expect(again.read(simpleRunProvider).startAt, isNull);
    });

    test('still ahead, it comes back with the list, and Start keeps it', () async {
      rig.now = DateTime(2026, 12, 16, 20, 30).toUtc();
      final again = _device(rig);
      final run = await _open(again);
      expect((run.started, run.startAt), (false, DateTime(2026, 12, 16, 21)));
      expect(await again.read(simpleRunProvider.notifier).start(), isTrue);
      expect(waits(), ['20:45', '21:0']);
    });
  });

  // #2501 — the start hour is part of the list, not of the sheet or the button.
  group('the start hour of a list not started yet', () {
    final nine = DateTime(2026, 12, 16, 21);
    SimpleRunNotifier list(ProviderContainer c) => c.read(simpleRunProvider.notifier);
    List<String> waits() => [
      for (final c in childrenOf(rig.bodies['seq-1']!))
        if (c[r'$type'] == waitForTimeType) '${c['Hours']}:${c['Minutes']}',
    ];

    setUp(() => rig.now = DateTime(2026, 12, 16, 18).toUtc());

    test('is on the rig: a restarted app and a second device start at it', () async {
      list(phone).pickStart(nine);
      await _queue(phone, _m31, _oiii);
      expect(waits(), ['20:45', '21:0']);

      final again = _device(rig);
      final run = await _open(again);
      expect((run.started, run.startAt), (false, nine));
      expect(await list(again).startQueue(), isTrue);
      expect(waits(), ['20:45', '21:0']);
    });

    test('follows the last hour the sheet showed at Add to queue', () async {
      list(phone).pickStart(nine);
      await _queue(phone, _m31, _oiii);
      rig.writes = 0;
      await _queue(phone, _m42, _oiii);
      expect(rig.writes, 1, reason: 'the target alone: the hour is there already');
      list(phone).pickStart(null);
      await _queue(phone, _m45, _oiii);
      expect(waits(), isEmpty, reason: 'now');
      expect(rig.blocks('seq-1'), ['Andromeda Galaxy', 'M42', 'M45']);
    });

    test("is the first slot's for Plan my night, also in a queue that had another", () async {
      list(phone).pickStart(nine);
      await _queue(phone, _m31, _oiii);
      phone.read(planetariumSelectionProvider.notifier).set(_m42);
      phone.read(simpleRunPlanProvider.notifier).load(_oiii);
      expect(await list(phone).create(startsAt: DateTime(2026, 12, 16, 22, 7)), isTrue);
      expect(await list(phone).start(), isTrue);
      expect(waits(), ['21:52', '22:7']);
    });

    test('is picked for one start: a refused one keeps the hour, one the rig took does too, and no pick', () async {
      await _queue(phone, _m31, _oiii);
      rig.names['other'] = 'M31 night';
      rig.runs['other'] = SequenceRunState.running;
      list(phone).pickStart(nine);
      expect(await list(phone).start(), isFalse);
      expect((phone.read(simpleRunProvider).start.pick, phone.read(simpleRunProvider).startAt), (null, nine));
      rig.runs.remove('other');
      expect(await list(phone).start(), isTrue);
      expect(phone.read(simpleRunProvider).start.pick, isNull);
      expect(phone.read(simpleRunProvider).startAt, nine);
    });

    test('a write that fails costs no target, and the start sends the hour', () async {
      list(phone).pickStart(nine);
      rig.writeFails = true;
      await _queue(phone, _m31, _oiii);
      expect(waits(), isEmpty);
      rig.writeFails = false;
      expect(await list(phone).start(), isTrue);
      expect(waits(), ['20:45', '21:0']);
    });

    test('does not hold back "Start the queue now?" after calibration frames', () async {
      list(phone).pickStart(nine);
      await _queue(phone, _m31, _oiii);
      await list(phone).runCalibration(calibrationBlock());
      phone.read(simpleMessagesProvider).single.actions.last.onPressed();
      await pumpEventQueue();
      expect(rig.starts, ['seq-1']);
      expect(waits(), isEmpty);
    });

    group('and its night', () {
      final site = TestSiteSettings(
        latitudeDeg: 40,
        longitudeDeg: DateTime(2026, 12, 16).timeZoneOffset.inMinutes / 4,
      );
      late ProviderContainer tablet;
      setUp(() {
        phone = _device(rig, site: site);
        tablet = _device(rig, site: site);
      });
      void at(int day, int hour, [int minute = 0]) =>
          rig.now = DateTime(2026, 12, day, hour, minute).toUtc();
      DateTime darkOf(int day) =>
          darkStart(site, DateTime(2026, 12, day, 12).toUtc())!.toLocal();
      DateTime? shown(ProviderContainer c) => c.read(simpleStartHourProvider(false)).at;
      String hm(DateTime t) => '${t.hour}:${t.minute}';

      for (final (name, hour, pick) in [
        ('dark', 15, () => darkOf(16)),
        ('now', 23, () => null),
        ('an hour', 15, () => DateTime(2026, 12, 16, 22)),
      ]) {
        test('a pick of $name ends with its night: the next day starts at dark', () async {
          at(16, hour);
          list(phone).pickStart(pick());
          expect(shown(phone), pick());
          at(17, 15);
          phone.invalidate(simpleStartHourProvider);
          phone.invalidate(simpleDarkStartProvider);
          expect(shown(phone), darkOf(17));
          await _queue(phone, _m31, _oiii);
          expect(await list(phone).start(), isTrue);
          expect(waits(), contains(hm(darkOf(17))));
        });
      }

      test('a pick for a list another device started is not for the next list', () async {
        await _queue(phone, _m31, _oiii);
        await _open(tablet);
        list(tablet).pickStart(null);
        rig.runs['seq-1'] = SequenceRunState.running;
        rig.began['seq-1'] = rig.now;
        final run = await _open(tablet);
        expect((run.started, run.start.pick), (true, null));
      });

      test('a list made after one that was stopped keeps the hour that the sheet shows', () async {
        at(16, 16);
        list(phone).pickStart(nine);
        await _queue(phone, _m31, _oiii);
        expect(await list(phone).start(), isTrue);
        at(16, 16, 30);
        rig.runs['seq-1'] = SequenceRunState.stopped;
        // Another finished plan is the open one: this app shows the list as ready.
        rig.bodies['other'] = const {};
        rig.runs['other'] = SequenceRunState.completed;
        phone.read(selectedSequenceIdProvider.notifier).select('other');
        await pumpEventQueue();
        expect(phone.read(simpleStartHourProvider(true)).at, nine);
        phone.read(planetariumSelectionProvider.notifier).set(_m42);
        phone.read(simpleRunPlanProvider.notifier).load(_oiii);
        expect(await list(phone).createAndStart(), isTrue);
        final made = rig.bodies[phone.read(simpleRunProvider).sequenceId!]!;
        expect(
          [
            for (final c in childrenOf(made))
              if (c[r'$type'] == waitForTimeType) '${c['Hours']}:${c['Minutes']}',
          ],
          ['20:45', '21:0'],
        );
      });

      test('a start whose site was not in loads it first, so the plan keeps its stop at dawn', () async {
        at(16, 15);
        await _queue(phone, _m31, _oiii);
        final stop = dawnStopOf(rig.bodies['seq-1']!);
        expect(stop, isNotNull);
        // Made while nobody knew the dawn.
        rig.bodies['seq-1'] = withDawnStop(rig.bodies['seq-1']!, null);
        final profile = FakeSectionRig({
          'site': {
            ...rigDefaults['site']!,
            'latitude_deg': site.latitudeDeg,
            'longitude_deg': site.longitudeDeg,
          },
        })..failGet.add('site');
        final c = _device(rig, profile: profile.api());
        await _open(c);
        c.read(siteSettingsProvider);
        await pumpEventQueue();
        profile.failGet.clear(); // the rig answers again
        expect(await list(c).start(), isTrue);
        expect(dawnStopOf(rig.bodies['seq-1']!), stop);
        expect(waits(), contains(hm(darkOf(16))));
      });

      test('an Emergency Stop while Start looks for another plan that runs: nothing starts', () async {
        await _queue(phone, _m31, _oiii);
        rig.bodies['other'] = const {};
        rig.runs['other'] = SequenceRunState.running;
        phone.read(selectedSequenceIdProvider.notifier).select('other');
        await pumpEventQueue();
        rig.runs['other'] = SequenceRunState.completed; // not heard of here
        list(phone).pickStart(nine); // so that Start writes it
        rig.whileWriting = () => rig.whileRun = phone.read(localEmergencyStopProvider.notifier).pressed;
        expect(await list(phone).start(), isFalse);
        expect(rig.whileRun, isNull);
        expect(rig.starts, isEmpty);
      });

      for (final (way, begin) in [
        ('the shutter', (SimpleRunNotifier n) => n.start()),
        ("Preflight's last step", (SimpleRunNotifier n) => n.startQueue()),
      ]) {
        test('dark comes while "Is the mount at Home?" is open after $way: the plan starts now and stops at dawn', () async {
          final dark = darkOf(16);
          at(16, dark.hour, dark.minute - 5);
          await _queue(phone, _m31, _oiii);
          rig.poseUnknown = true;
          var asked = 0;
          list(phone).askHome = (_) async {
            asked++;
            rig.now = dark.add(const Duration(minutes: 2)).toUtc();
            return true;
          };
          expect(await begin(list(phone)), isTrue);
          expect((asked, rig.starts.length), (1, 2));
          expect(waits(), isEmpty, reason: 'the rig would wait for the hour of tomorrow');
          expect(dawnStopOf(rig.bodies['seq-1']!), 'Astronomical Dawn');
          expect(phone.read(simpleRunProvider).started, isTrue);
        });
      }

      test('"Start the queue now?" stays now after "Is the mount at Home?"', () async {
        at(16, 15);
        await _queue(phone, _m31, _oiii);
        await list(phone).runCalibration(calibrationBlock());
        rig.poseUnknown = true;
        list(phone).askHome = (_) async => true;
        phone.read(simpleMessagesProvider).single.actions.last.onPressed();
        await pumpEventQueue();
        expect(rig.starts, hasLength(2));
        expect(waits(), isEmpty);
      });

      test('the dark of yesterday, a minute before the one of today, keeps the stop at dawn', () async {
        at(16, 15);
        list(phone).pickStart(darkOf(16).subtract(const Duration(minutes: 1)));
        await _queue(phone, _m31, _oiii);
        await _open(tablet);
        expect(await list(tablet).start(), isTrue);
        expect(dawnStopOf(rig.bodies['seq-1']!), 'Astronomical Dawn');
      });

      test('a list of last night does not come back while the site is not in yet', () async {
        at(16, 16);
        await _queue(phone, _m31, _oiii);
        at(17, 15);
        final c = _device(rig, slowSite: _SlowSite(site, Future<void>.delayed(Duration.zero)));
        expect((await _open(c)).targets, isEmpty);
      });

      test('a start with no answer about the site leaves the stop at dawn that the plan has', () async {
        at(16, 15);
        await _queue(phone, _m31, _oiii);
        final c = _device(rig, profile: (FakeSectionRig(const {})..failGet.add('site')).api());
        await _open(c);
        list(c).pickStart(null);
        expect(await list(c).start(), isTrue);
        expect(dawnStopOf(rig.bodies['seq-1']!), 'Astronomical Dawn');
      });

      test('a stop at dawn that was taken out with the answer lost comes back at the next start', () async {
        at(16, 15);
        await _queue(phone, _m31, _oiii);
        rig.answerLost = true;
        list(phone).pickStart(null); // by day: no stop at dawn
        expect(await list(phone).start(), isFalse);
        expect(dawnStopOf(rig.bodies['seq-1']!), isNull);
        list(phone).pickStart(nine);
        expect(await list(phone).start(), isTrue);
        expect(dawnStopOf(rig.bodies['seq-1']!), 'Astronomical Dawn');
      });

      test('a failed start does not count an hour as written', () async {
        await _queue(phone, _m31, _oiii);
        list(phone).pickStart(nine);
        rig.writeFails = true;
        expect(await list(phone).start(), isFalse);
        rig.writeFails = false;
        await _queue(phone, _m42, _oiii);
        expect(waits(), ['20:45', '21:0']);
      });

      test('an hour another device wrote later replaces the one picked here', () async {
        list(phone).pickStart(nine);
        await _queue(phone, _m31, _oiii);
        await _open(tablet);
        list(tablet).pickStart(DateTime(2026, 12, 16, 23));
        await _queue(tablet, _m42, _oiii);
        await _open(phone);
        expect(shown(phone), DateTime(2026, 12, 16, 23));
        await _queue(phone, _m45, _oiii);
        expect(waits(), ['22:45', '23:0']);
      });

      test('an hour picked while the one before is written is not lost', () async {
        await _queue(phone, _m31, _oiii);
        list(phone).pickStart(nine);
        rig.whileReading = () {
          if (!rig.blocks('seq-1').contains('M42')) return; // the hour is written after the target
          rig.whileReading = null;
          list(phone).pickStart(DateTime(2026, 12, 16, 23));
        };
        await _queue(phone, _m42, _oiii);
        expect(shown(phone), DateTime(2026, 12, 16, 23));
      });

      test('an hour more than 12 hours ahead is the same on a second device', () async {
        at(16, 15);
        final late = DateTime(2026, 12, 17, 4);
        list(phone).pickStart(late);
        await _queue(phone, _m31, _oiii);
        await _open(tablet);
        expect(shown(tablet), late);
        expect(await list(tablet).start(), isTrue);
        expect(waits(), ['3:45', '4:0']);
      });

      test('an hour that has passed is now on every device', () async {
        at(16, 15);
        final early = darkOf(16).subtract(const Duration(hours: 1));
        list(phone).pickStart(early);
        await _queue(phone, _m31, _oiii);
        rig.now = early.add(const Duration(minutes: 5)).toUtc(); // dark is ahead
        await _open(tablet);
        phone.invalidate(simpleStartHourProvider);
        expect((shown(phone), shown(tablet)), (null, null));
        expect(await list(tablet).start(), isTrue);
        expect(waits(), isEmpty);
      });

      test('a morning hour that has just passed is now, also after a read of the rig', () async {
        at(16, 9);
        list(phone).pickStart(DateTime(2026, 12, 16, 10));
        await _queue(phone, _m31, _oiii);
        expect(waits(), ['9:45', '10:0']);
        at(16, 10, 5);
        await _open(phone);
        await _open(tablet);
        for (final c in [phone, tablet]) {
          c.invalidate(simpleStartHourProvider);
          expect(shown(c), isNull);
        }
        expect(await list(phone).start(), isTrue);
        expect(waits(), isEmpty);
      });

      for (final (name, queued, press) in <(String, bool, Future<Object?> Function())>[
        ('Start', true, () => list(phone).start()),
        ('Create and start', true, () {
          phone.read(planetariumSelectionProvider.notifier).set(_m42);
          phone.read(simpleRunPlanProvider.notifier).load(_oiii);
          return list(phone).createAndStart();
        }),
        ('the start of calibration frames', false, () => list(phone).runCalibration(calibrationBlock())),
      ]) {
        test('an Emergency Stop during $name: nothing starts, and a message says why', () async {
          if (queued) await _queue(phone, _m31, _oiii);
          rig.whileReading = () {
            rig.whileReading = null;
            phone.read(localEmergencyStopProvider.notifier).pressed();
          };
          expect(await press(), anyOf(isFalse, isNull));
          expect(rig.whileReading, isNull);
          expect(rig.starts, isEmpty);
          expect(phone.read(simpleMessagesProvider).single.title, startsWith('Not started: Emergency Stop'));
          expect(await list(phone).start(), isTrue, reason: 'a new press starts it');
        });
      }

      /// Each way to start the list, by its name.
      Future<Object?> press(ProviderContainer c, String way) async {
        final run = list(c);
        switch (way) {
          case 'Start':
            return run.start();
          case 'Preflight':
            return run.startQueue();
          case 'Create and start':
            c.read(planetariumSelectionProvider.notifier).set(_m42);
            c.read(simpleRunPlanProvider.notifier).load(_oiii);
            return run.createAndStart();
          default:
            await run.runCalibration(calibrationBlock());
            c.read(simpleMessagesProvider).last.actions.last.onPressed();
            return pumpEventQueue();
        }
      }

      for (final way in ['Start', 'Preflight', 'Create and start', 'Start the queue now']) {
        test('an Emergency Stop while $way reads the clock of the rig: nothing starts', () async {
          var clock = Future<TimeSyncClockError?>.value();
          final c = _device(rig, site: site, clock: () => clock);
          await _queue(c, _m31, _oiii);
          final held = Completer<TimeSyncClockError?>();
          clock = held.future;
          final going = press(c, way);
          await pumpEventQueue();
          c.read(localEmergencyStopProvider.notifier).pressed();
          held.complete(null);
          await going;
          await pumpEventQueue();
          expect(rig.starts, isEmpty);
          expect(c.read(simpleRunProvider).busy, isFalse);
          expect(c.read(simpleMessagesProvider).map((m) => m.title), contains(startsWith('Not started: Emergency Stop')));
          clock = Future.value();
          expect(await list(c).start(), isTrue, reason: 'a new press starts it');
        });

        test('an Emergency Stop while $way asks about the clock: Start anyway starts nothing', () async {
          final c = _device(rig, site: site, clock: () async => const TimeSyncClockError(seconds: 120, slow: true));
          await _queue(c, _m31, _oiii);
          final going = press(c, way);
          await pumpEventQueue();
          expect(c.read(simpleRunProvider).busy, isFalse, reason: 'the question holds nothing');
          c.read(localEmergencyStopProvider.notifier).pressed();
          c.read(simpleMessagesProvider).last.actions.last.onPressed();
          await going;
          await pumpEventQueue();
          expect(rig.starts, isEmpty);
          expect(c.read(simpleRunProvider).busy, isFalse);
        });
      }

      for (final (name, to) in [
        ('another rig', const AraServer(hostname: 'b.invalid', port: 5555)),
        ('no rig', null),
      ]) {
        for (final read in ['clock', 'site', 'plan']) {
          test('a change to $name while Start reads the $read: nothing starts', () async {
            at(16, 15);
            final other = _Rig()..now = rig.now;
            await _queue(_device(other, site: site), _m42, _oiii);
            final theirs = other.bodies['seq-1'];
            final server = NotifierProvider<_Server, AraServer?>(_Server.new);
            final held = Completer<void>();
            final slow = _SlowSite(site, held.future, opened: true);
            final c = _device(rig, site: site, server: server, otherRig: other,
                slowSite: read == 'site' ? slow : null,
                clock: () async {
                  if (read == 'clock') await held.future;
                  return null;
                });
            await _queue(phone, _m31, _oiii);
            await _open(c);
            void move() => c.read(server.notifier).go(to);
            if (read == 'plan') rig.whileReading = move;
            final going = list(c).start();
            if (read != 'plan') {
              await pumpEventQueue();
              move();
            }
            if (to != null && read != 'plan') await _open(c);
            held.complete();
            expect(await going, isFalse);
            expect([...rig.starts, ...other.starts], isEmpty);
            expect(other.bodies['seq-1'], theirs);
            final now = c.read(simpleRunProvider);
            expect((now.busy, now.started), (false, false));
            if (to != null && read != 'plan') expect(now.targets.single.name, 'M42');
          });
        }
      }

      test('a change to another rig while the list of calibration frames is made: it starts nothing there', () async {
        final other = _Rig()..now = rig.now;
        final server = NotifierProvider<_Server, AraServer?>(_Server.new);
        final c = _device(rig, site: site, server: server, otherRig: other);
        rig.whileMaking = () {
          c.read(server.notifier).go(const AraServer(hostname: 'b.invalid', port: 5555));
          c.read(simpleRunProvider); // the screen shows the other rig
        };
        expect(await list(c).runCalibration(calibrationBlock()), isNull);
        expect([...rig.starts, ...other.starts], isEmpty);
        final now = c.read(simpleRunProvider);
        expect((now.sequenceId, now.busy), (null, false));
      });

      test('Undo after a change to another rig puts nothing in the queue there', () async {
        final other = _Rig()..now = rig.now;
        await _queue(_device(other, site: site), _m45, _oiii);
        await _queue(phone, _m31, _oiii);
        await _queue(phone, _m42, _oiii);
        final server = NotifierProvider<_Server, AraServer?>(_Server.new);
        final c = _device(rig, site: site, server: server, otherRig: other);
        await _open(c);
        final gone = c.read(simpleRunProvider).targets.last;
        final from = list(c).shown;
        expect(await list(c).remove('M42'), 1);
        c.read(server.notifier).go(const AraServer(hostname: 'b.invalid', port: 5555));
        await _open(c);
        expect(c.read(simpleRunProvider).sequenceId, from.list, reason: 'the two lists have the same id');
        final undo = list(c).restore(gone, 1, from: from);
        await pumpEventQueue();
        expect(c.read(simpleRunProvider).busy, isFalse);
        expect(await undo, isFalse);
        expect(other.blocks('seq-1'), hasLength(1));
      });

      test('an app that closes while Start reads the clock: nothing starts', () async {
        final held = Completer<TimeSyncClockError?>();
        final c = _device(rig, site: site, clock: () => held.future);
        await _queue(c, _m31, _oiii);
        final going = list(c).start();
        await pumpEventQueue();
        c.dispose();
        held.complete(null);
        expect(await going, isFalse);
        expect(rig.starts, isEmpty);
      });

      group('with the question on a wrong clock open, the last press on Start is the one it asks about:', () {
        const wrong = TimeSyncClockError(seconds: 120, slow: true);
        SimpleMessage question(ProviderContainer c) =>
            c.read(simpleMessagesProvider).singleWhere((m) => m.title.contains(wrong.label));
        Future<void> startAnyway(ProviderContainer c) async {
          question(c).actions.last.onPressed();
          await pumpEventQueue();
        }

        test('the hour picked after "Start the queue now?"', () async {
          final c = _device(rig, site: site, clock: () async => wrong);
          await _queue(c, _m31, _oiii);
          await press(c, 'Start the queue now');
          list(c).pickStart(nine);
          unawaited(list(c).start());
          await pumpEventQueue();
          await startAnyway(c);
          expect(rig.starts, hasLength(1));
          expect(waits(), ['20:45', '21:0']);
        });

        test('a press after an Emergency Stop', () async {
          final c = _device(rig, site: site, clock: () async => wrong);
          await _queue(c, _m31, _oiii);
          final first = list(c).start();
          await pumpEventQueue();
          c.read(localEmergencyStopProvider.notifier).pressed();
          final second = list(c).start();
          await pumpEventQueue();
          await startAnyway(c);
          expect((await first, await second), (false, true));
          expect(rig.starts, hasLength(1));
        });

        test('a press whose clock read finds no error takes the question away', () async {
          TimeSyncClockError? error = wrong;
          final c = _device(rig, site: site, clock: () async => error);
          await _queue(c, _m31, _oiii);
          final first = list(c).start();
          await pumpEventQueue();
          expect(question(c).actions, hasLength(2));
          error = null;
          expect(await list(c).start(), isTrue);
          expect(await first, isFalse);
          expect(c.read(simpleMessagesProvider), isEmpty);
          expect(rig.starts, hasLength(1));
        });

        test('a list that is not shown any more is not started, nor the one in its place', () async {
          final c = _device(rig, site: site, clock: () async => wrong);
          await _queue(c, _m31, _oiii);
          final first = list(c).start();
          await pumpEventQueue();
          // Another device deleted the list and made one.
          rig.bodies['seq-9'] = rig.bodies.remove('seq-1')!;
          rig.descriptions['seq-9'] = kSimpleQueueDescription;
          rig.changed['seq-9'] = rig.now;
          expect((await _open(c)).sequenceId, 'seq-9');
          await startAnyway(c);
          expect(await first, isFalse);
          expect(rig.starts, isEmpty);
          expect(c.read(simpleRunProvider).busy, isFalse);
        });

        test('"Create and start" makes its list first, and that one starts', () async {
          final c = _device(rig, site: site, clock: () async => wrong);
          final going = press(c, 'Create and start');
          await pumpEventQueue();
          expect(rig.starts, isEmpty);
          await startAnyway(c);
          expect(await going, isTrue);
          expect(rig.starts, ['seq-1']);
        });

        test('a press on another rig', () async {
          final other = _Rig()..now = rig.now;
          await _queue(phone, _m31, _oiii);
          await _queue(_device(other, site: site), _m42, _oiii);
          final server = NotifierProvider<_Server, AraServer?>(_Server.new);
          final c = _device(rig, site: site, server: server, otherRig: other, clock: () async => wrong);
          await _open(c);
          unawaited(list(c).start());
          await pumpEventQueue();
          c.read(server.notifier).go(const AraServer(hostname: 'b.invalid', port: 5555));
          await _open(c);
          final second = list(c).start();
          await pumpEventQueue();
          await startAnyway(c);
          expect(await second, isTrue);
          expect((rig.starts.length, other.starts.length), (0, 1));
        });
      });

      test('a second tap before the run that began is read starts and writes nothing more', () async {
        at(16, 15);
        await _queue(phone, _m31, _oiii);
        list(phone).pickStart(null);
        rig.holdRun = Completer();
        final first = list(phone).start();
        await pumpEventQueue();
        expect(rig.starts, hasLength(1));
        final writes = rig.writes;
        final second = list(phone).start();
        await pumpEventQueue();
        rig.holdRun!.complete();
        expect((await first, await second), (true, false));
        expect((rig.starts.length, rig.writes), (1, writes));
        expect(phone.read(simpleRunProvider).busy, isFalse);
      });

      test('a removal before the run that began is read is refused in words, and the next one goes', () async {
        await _queue(phone, _m31, _oiii);
        await _queue(phone, _m42, _oiii);
        rig.holdRun = Completer();
        final first = list(phone).start();
        await pumpEventQueue();
        expect(rig.starts, hasLength(1));
        final removal = list(phone).remove('M42');
        await pumpEventQueue();
        expect(
          phone.read(simpleMessagesProvider).map((m) => m.title),
          contains('The queue is still updating on the rig. Try again in a moment.'),
        );
        rig.holdRun!.complete();
        expect((await first, await removal), (true, null));
        expect(rig.blocks('seq-1'), ['Andromeda Galaxy', 'M42']);
        expect(await list(phone).remove('M42'), 1);
        expect(rig.blocks('seq-1'), ['Andromeda Galaxy']);
      });

      test('Undo after an Emergency Stop still puts the target back', () async {
        await _queue(phone, _m31, _oiii);
        await _queue(phone, _m42, _oiii);
        final gone = phone.read(simpleRunProvider).targets.last;
        final from = list(phone).shown;
        expect(await list(phone).remove('M42'), 1);
        phone.read(localEmergencyStopProvider.notifier).pressed();
        expect(await list(phone).restore(gone, 1, from: from), isTrue);
        expect(rig.blocks('seq-1'), ['Andromeda Galaxy', 'M42']);
      });

      test('a start whose run is not read yet holds no start on another rig', () async {
        final other = _Rig()..now = rig.now;
        await _queue(phone, _m31, _oiii);
        await _queue(_device(other, site: site), _m42, _oiii);
        final server = NotifierProvider<_Server, AraServer?>(_Server.new);
        final c = _device(rig, site: site, server: server, otherRig: other);
        await _open(c);
        rig.holdRun = Completer();
        final first = list(c).start();
        while (rig.starts.isEmpty) {
          await pumpEventQueue();
        }
        c.read(server.notifier).go(const AraServer(hostname: 'b.invalid', port: 5555));
        await _open(c);
        expect(await list(c).start(), isTrue);
        expect(other.starts, hasLength(1));
        rig.holdRun!.complete();
        expect(await first, isTrue);
      });

      test('a run that cannot be read holds no later start', () async {
        await _queue(phone, _m31, _oiii);
        rig.holdRun = Completer();
        final first = list(phone).start();
        await pumpEventQueue();
        rig.holdRun!.completeError(StateError('link dropped'));
        expect(await first, isTrue);
        rig.holdRun = null;
        expect(await list(phone).start(), isTrue);
        expect(rig.starts, hasLength(2));
      });

      test('a double tap with Now picked: the plan that runs gets no pick', () async {
        at(16, 15);
        await _queue(phone, _m31, _oiii);
        list(phone).pickStart(null);
        final both = await Future.wait([list(phone).start(), list(phone).start()]);
        expect(both, [true, false]);
        expect(rig.starts, hasLength(1));
        final run = phone.read(simpleRunProvider);
        expect((run.started, run.busy, run.start.pick), (true, false, null));
      });

      test('a refused "Start the queue now?" leaves the hour as it was', () async {
        list(phone).pickStart(nine);
        await _queue(phone, _m31, _oiii);
        await list(phone).runCalibration(calibrationBlock());
        rig.names['other'] = 'M31 night';
        rig.runs['other'] = SequenceRunState.running;
        phone.read(simpleMessagesProvider).single.actions.last.onPressed();
        await pumpEventQueue();
        expect(shown(phone), nine);
        rig.runs.remove('other');
        expect(await list(phone).start(), isTrue);
        expect(waits(), ['20:45', '21:0']);
      });

      test('calibration frames whose start was refused do not wait for dark', () async {
        at(16, 12);
        rig.names['other'] = 'M31 night';
        rig.runs['other'] = SequenceRunState.running;
        await list(phone).runCalibration(calibrationBlock());
        expect(phone.read(simpleRunProvider).started, isFalse);
        rig.runs.remove('other');
        expect(await list(phone).start(), isTrue);
        expect(waits(), isEmpty);
      });

      test('calibration frames left alone in a list do not wait for dark, but do for a picked hour', () async {
        at(16, 12);
        await _queue(phone, _m31, _oiii);
        await list(phone).addCalibration(calibrationBlock());
        expect(waits(), contains(hm(darkOf(16))), reason: 'put there for the target');
        expect(await list(phone).remove('Andromeda Galaxy'), 0);
        expect(shown(phone), isNull);
        list(phone).pickStart(nine);
        expect(shown(phone), nine);
        list(phone).pickStart(null);
        expect(await list(phone).start(), isTrue);
        expect(waits(), isEmpty);
      });

      test('a second tap while Start loads the site starts nothing more', () async {
        final profile = FakeSectionRig({'site': rigDefaults['site']});
        final c = _device(rig, profile: profile.api());
        await _queue(c, _m31, _oiii);
        c.invalidate(siteSettingsProvider);
        final both = await Future.wait([list(c).start(), list(c).start()]);
        expect(both.where((ok) => ok), hasLength(1));
        expect(rig.starts, hasLength(1));
        expect(c.read(simpleMessagesProvider), hasLength(1), reason: 'the second tap says that the plan is busy');
      });

      test('a start before the site is loaded waits for it, and for dark', () async {
        final json = {
          ...rigDefaults['site']!,
          'latitude_deg': site.latitudeDeg,
          'longitude_deg': site.longitudeDeg,
        };
        final profile = FakeSectionRig({'site': json})..failGet.add('site');
        at(16, 15);
        final c = _device(rig, profile: profile.api());
        await _queue(c, _m31, _oiii);
        expect(await list(c).start(), isFalse);
        expect(rig.starts, isEmpty);
        expect(c.read(simpleMessagesProvider), hasLength(1), reason: 'and says why');
        profile.failGet.clear();
        expect(await list(c).start(), isTrue);
        expect(waits(), contains(hm(darkOf(16))));
      });
    });
  });

  test("the list's frames are counted while another sequence is open", () async {
    await _queue(phone, _m31, _lrgb);
    await _queue(phone, _m42, _oiii);
    rig.runs['seq-1'] = SequenceRunState.running;
    rig.places['seq-1'] = ('M42', 5);
    const done = {
      'Andromeda Galaxy': [4, 0],
      'M42': [1],
    };
    rig.planFrames['seq-1'] = done;
    phone.read(selectedSequenceIdProvider.notifier).select('other');
    phone.listen(simplePlanFramesProvider, (_, _) {});
    await pumpEventQueue();
    expect(phone.read(simplePlanFramesProvider).value, done);
  });

  test('what does not come back: an ended list, a list from last night, and a '
      'sequence made in Full', () async {
    await _queue(phone, _m31, _lrgb);
    rig.runs['seq-1'] = SequenceRunState.stopped;
    expect((await _open(_device(rig))).sequenceId, isNull);

    rig.runs.clear();
    final made = rig.now;
    rig.now = made.add(const Duration(days: 2));
    expect((await _open(_device(rig))).sequenceId, isNull);

    rig.now = made;
    rig.descriptions['seq-1'] = null;
    expect((await _open(_device(rig))).sequenceId, isNull);

    rig.descriptions['seq-1'] = kSimpleQueueDescription;
    expect((await _open(_device(rig))).sequenceId, 'seq-1');
  });

  test('a target removed on another device goes here too', () async {
    await _queue(phone, _m31, _lrgb);
    await _queue(phone, _m42, _colour);
    final tablet = _device(rig);
    await _open(tablet);
    await phone.read(simpleRunProvider.notifier).remove('Andromeda Galaxy');
    expect([for (final t in (await _open(tablet)).targets) t.name], ['M42']);
  });

  test('an edit stays with its target when another device takes one off the '
      'list', () async {
    await _queue(phone, _m31, _lrgb);
    await _queue(phone, _m42, _oiii);
    final tablet = _device(rig);
    await _open(tablet);
    tablet.read(simpleQueueSheetProvider.notifier).open(edit: 1);
    expect(tablet.read(simpleQueueSheetProvider).editing, 'M42');
    await phone.read(simpleRunProvider.notifier).remove('Andromeda Galaxy');
    await _open(tablet);
    expect(tablet.read(simpleQueueSheetProvider).editing, 'M42');
    expect(tablet.read(simpleMessagesProvider), isEmpty);
  });

  test('an edit whose target another device removed closes and says so', () async {
    await _queue(phone, _m31, _lrgb);
    await _queue(phone, _m42, _oiii);
    final tablet = _device(rig);
    await _open(tablet);
    tablet.read(simpleQueueSheetProvider.notifier).open(edit: 1);
    await phone.read(simpleRunProvider.notifier).remove('M42');
    await _open(tablet);
    expect(tablet.read(simpleQueueSheetProvider), (
      adding: false,
      editing: null,
    ));
    expect(tablet.read(planEditLostProvider), 'M42');
    expect(tablet.read(simpleMessagesProvider), isEmpty);
    await _queue(phone, _m42, _oiii);
    await _open(tablet);
    expect(tablet.read(planEditLostProvider), isNull);
  });

  group('while another plan runs on the rig', () {
    const says = 'Not started: the plan "M31 night" is not over yet. Stop it first.';
    List<String> pills() => [
      for (final m in phone.read(simpleMessagesProvider)) m.title,
    ];
    SimpleRunPhase phase() => simpleRunPhase(
      phone.read(simpleRunProvider),
      phone.read(sequenceRunStateProvider).value,
    );


    /// The plan another device made and started, open on this one or not.
    Future<void> otherRuns({required bool open}) async {
      await pumpEventQueue(); // this device has looked for a run, and found none
      rig.bodies['other'] = rig.bodies['seq-1'] ?? const {};
      rig.names['other'] = 'M31 night';
      rig.runs['other'] = SequenceRunState.running;
      if (open) phone.read(selectedSequenceIdProvider.notifier).select('other');
      await pumpEventQueue();
    }

    test('Start says so, leaves the list to start later and shows the plan that runs', () async {
      await _queue(phone, _m31, _oiii);
      await otherRuns(open: false);
      expect(phase(), SimpleRunPhase.ready, reason: 'precondition');

      expect(await phone.read(simpleRunProvider.notifier).start(), isFalse);
      await pumpEventQueue();
      expect(pills(), [says]);
      final list = phone.read(simpleRunProvider);
      expect((list.sequenceId, list.started, list.busy), ('seq-1', false, false));
      expect(phone.read(selectedSequenceIdProvider), 'other');
      expect(phase(), SimpleRunPhase.imaging, reason: 'its Pause and Stop are on the screen');
    });

    test('with that plan open, Start now still means the list, and is refused', () async {
      await _queue(phone, _m31, _oiii);
      await otherRuns(open: true);

      expect(await phone.read(simpleRunProvider.notifier).startQueue(), isFalse);
      await pumpEventQueue();
      expect(pills(), [says]);
      expect(phone.read(simpleRunProvider).started, isFalse);
      expect(phone.read(selectedSequenceIdProvider), 'other');
    });

    test('a rig that would start the list beside it gets no Start', () async {
      rig.onePlan = false;
      await _queue(phone, _m31, _oiii);
      await otherRuns(open: true);
      final list = phone.read(simpleRunProvider.notifier);

      expect(await list.startQueue(), isFalse);
      await pumpEventQueue();
      expect(rig.starts, isEmpty);
      expect(pills(), [says]);
      expect(phone.read(simpleRunProvider).started, isFalse);
      expect(phone.read(selectedSequenceIdProvider), 'other');

      rig.runs['other'] = SequenceRunState.aborting;
      expect(await list.start(), isFalse);
      expect(rig.starts, isEmpty);
      expect(pills().first, 'Not started: the plan "M31 night" is still stopping. Try again in a moment.');
    });

    test('calibration frames wait in a list that is not started', () async {
      await otherRuns(open: false);
      expect(phone.read(sequenceRunStateProvider).value, isNull, reason: 'precondition: not heard of it');

      final id = await phone
          .read(simpleRunProvider.notifier)
          .runCalibration(calibrationBlock());
      await pumpEventQueue();
      expect(id, isNull);
      expect(pills(), [says]);
      final list = phone.read(simpleRunProvider);
      expect((list.targets.single.calibration, list.started), (true, false));
      expect(phone.read(selectedSequenceIdProvider), 'other');
    });

    test('calibration frames do not go into a list that is over', () async {
      final list = phone.read(simpleRunProvider.notifier);
      await _queue(phone, _m31, _oiii);
      expect(await list.start(), isTrue);
      rig.runs['seq-1'] = SequenceRunState.completed;
      await phone.read(sequenceRunStateProvider.notifier).refresh();
      await otherRuns(open: true);

      expect(await list.addCalibration(calibrationBlock()), isFalse);
      expect(pills(), ['Queue a target first: the darks and bias run after it.']);
      expect(rig.blocks('seq-1'), ['Andromeda Galaxy']);

      expect(await list.runCalibration(calibrationBlock()), isNull);
      await pumpEventQueue();
      expect(pills().first, says);
      final own = phone.read(simpleRunProvider);
      expect(own.sequenceId, isNot('seq-1'), reason: 'a list of their own');
      expect((own.targets.single.calibration, own.started), (true, false));
      expect(rig.blocks('seq-1'), ['Andromeda Galaxy']);
      expect(phone.read(selectedSequenceIdProvider), 'other');
    });

    test('calibration frames join the waiting list, which says that it waits', () async {
      await _queue(phone, _m31, _oiii);
      await otherRuns(open: true);

      expect(await phone.read(simpleRunProvider.notifier).runCalibration(calibrationBlock()), isNull);
      await pumpEventQueue();
      final said = phone.read(simpleMessagesProvider).single;
      expect(
        said.title,
        'The calibration frames are in the queue after your targets. '
        'Start the queue when the plan that runs now is over.',
      );
      expect(said.actions, isEmpty, reason: 'the rig would refuse the start');
      expect(phone.read(simpleRunProvider).targets.last.calibration, isTrue);
      expect(rig.live, isEmpty);
      expect(rig.starts, isEmpty);
      expect(phone.read(selectedSequenceIdProvider), 'other');
    });

    test('a new list does not take its place on the screen', () async {
      await otherRuns(open: true);
      await _queue(phone, _m31, _oiii);
      expect(phone.read(simpleRunProvider).targets.single.name, 'Andromeda Galaxy');
      expect(phone.read(selectedSequenceIdProvider), 'other');
      expect(phase(), SimpleRunPhase.imaging);
    });

    test('once it is over, Start starts the list and shows it', () async {
      await _queue(phone, _m31, _oiii);
      await otherRuns(open: true);
      rig.runs['other'] = SequenceRunState.stopped;
      await phone.read(sequenceRunStateProvider.notifier).refresh();

      expect(await phone.read(simpleRunProvider.notifier).start(), isTrue);
      await pumpEventQueue();
      expect(rig.starts, ['seq-1']);
      expect(phone.read(selectedSequenceIdProvider), 'seq-1');
      expect(phase(), SimpleRunPhase.imaging);
    });

    test('its end not heard of yet, the list still gets its start time', () async {
      rig.now = DateTime(2026, 12, 16, 18).toUtc();
      await _queue(phone, _m31, _oiii);
      await otherRuns(open: true);
      rig.runs['other'] = SequenceRunState.stopped;

      final started = await (phone.read(simpleRunProvider.notifier)
          ..pickStart(DateTime(2026, 12, 16, 21)))
          .startQueue();
      expect(started, isTrue);
      expect(
        [
          for (final c in childrenOf(rig.bodies['seq-1']!))
            if (c[r'$type'] == waitForTimeType) '${c['Hours']}:${c['Minutes']}',
        ],
        contains('21:0'),
      );
    });

    test('a target added when the list is over makes a new list', () async {
      final list = phone.read(simpleRunProvider.notifier);
      await _queue(phone, _m31, _oiii);
      expect(await list.start(), isTrue);
      rig.runs['seq-1'] = SequenceRunState.completed;
      await phone.read(sequenceRunStateProvider.notifier).refresh();
      await otherRuns(open: true);

      await _queue(phone, _m42, _lrgb);
      final own = phone.read(simpleRunProvider);
      expect([for (final t in own.targets) t.name], ['M42']);
      expect(rig.blocks(own.sequenceId!), ['M42'], reason: 'a Start does not run the old list again');
      expect(rig.blocks('seq-1'), ['Andromeda Galaxy']);
      expect(phone.read(selectedSequenceIdProvider), 'other');
    });

    test('a mosaic added when the list is over makes a new list', () async {
      final list = phone.read(simpleRunProvider.notifier);
      await _queue(phone, _m31, _oiii);
      rig.runs['seq-1'] = SequenceRunState.stopped;
      await otherRuns(open: true);

      expect(
        await list.addMosaic(
          const SimpleMosaic(
            name: 'M 33',
            raDeg: 23.46,
            decDeg: 30.66,
            rotationDeg: 0,
            panels: [(raDeg: 23, decDeg: 30.66), (raDeg: 24, decDeg: 30.66)],
          ),
        ),
        isTrue,
      );
      final own = phone.read(simpleRunProvider);
      expect(rig.blocks(own.sequenceId!), ['M 33 1/2', 'M 33 2/2']);
      expect(rig.blocks('seq-1'), ['Andromeda Galaxy']);
    });

    // They wait for the dawn, or shoot on the panel: the rig ends them for a plan.
    test('that is only the flats Ara started, Start starts the list and never the flats', () async {
      await _queue(phone, _m31, _oiii);
      await otherRuns(open: true);
      rig.ownFlats = 'other';

      expect(await phone.read(simpleRunProvider.notifier).startQueue(), isTrue);
      await pumpEventQueue();
      expect(rig.starts, ['seq-1']);
      expect(pills(), isEmpty);
      expect(phone.read(selectedSequenceIdProvider), 'seq-1');
      expect(phase(), SimpleRunPhase.imaging);
    });

    test('that is only the flats Ara started, calibration frames ask to start the list', () async {
      await _queue(phone, _m31, _oiii);
      await otherRuns(open: true);
      rig.ownFlats = 'other';

      await phone.read(simpleRunProvider.notifier).runCalibration(calibrationBlock());
      await pumpEventQueue();
      expect(phone.read(simpleMessagesProvider).single.actions, hasLength(2));
    });

    // The refused Start opens the plan that runs. The list here still waits, and
    // its changes go into the plan the rig keeps, not to the one that runs.
    group('and Start was refused, the waiting list', () {
      Future<SimpleRunNotifier> refused({
        SimpleTargetFlats flats = SimpleTargetFlats.none,
      }) async {
        await _queue(phone, _m31, _oiii, flats: flats);
        await _queue(phone, _m42, _lrgb, flats: flats);
        await otherRuns(open: false);
        final list = phone.read(simpleRunProvider.notifier);
        expect(await list.start(), isFalse, reason: 'precondition');
        await pumpEventQueue();
        expect(phone.read(selectedSequenceIdProvider), 'other');
        return list;
      }

      List<String> shown() => [
        for (final t in phone.read(simpleRunProvider).targets) t.name,
      ];

      void onRigToo(List<String> names) {
        expect(shown(), names);
        expect(rig.blocks('seq-1'), names);
        expect(rig.live, isEmpty);
        expect(pills(), [says], reason: 'nothing failed after the refusal');
        expect(phone.read(selectedSequenceIdProvider), 'other');
        expect(phase(), SimpleRunPhase.imaging, reason: 'its Pause and Stop stay on the screen');
      }

      test('lets a target go', () async {
        final list = await refused();
        expect(await list.remove('Andromeda Galaxy'), 0);
        onRigToo(['M42']);
      });

      test('takes another order', () async {
        final list = await refused();
        expect(await list.reorder(1, 0), isTrue);
        onRigToo(['M42', 'Andromeda Galaxy']);
      });

      test('takes new rows for a target', () async {
        final list = await refused();
        expect(await list.edit(0, _colour), isTrue);
        onRigToo(['Andromeda Galaxy', 'M42']);
        expect(_rows(phone.read(simpleRunProvider).targets.first), [('', 60, 200)]);
      });

      test('takes a target back with Undo', () async {
        final list = await refused();
        final gone = phone.read(simpleRunProvider).targets.first;
        await list.remove('Andromeda Galaxy');
        expect(await list.restore(gone, 0), isTrue);
        onRigToo(['Andromeda Galaxy', 'M42']);
      });

      test('takes one more target, and a mosaic', () async {
        final list = await refused();
        await _queue(phone, _m45, _oiii);
        onRigToo(['Andromeda Galaxy', 'M42', 'M45']);
        expect(
          await list.addMosaic(
            const SimpleMosaic(
              name: 'M 33',
              raDeg: 23.46,
              decDeg: 30.66,
              rotationDeg: 0,
              panels: [(raDeg: 23, decDeg: 30.66), (raDeg: 24, decDeg: 30.66)],
            ),
          ),
          isTrue,
        );
        expect(rig.blocks('seq-1'), ['Andromeda Galaxy', 'M42', 'M45', 'M 33 1/2', 'M 33 2/2']);
        expect(phone.read(selectedSequenceIdProvider), 'other');
        expect(phase(), SimpleRunPhase.imaging);
      });

      test('takes calibration frames', () async {
        final list = await refused();
        expect(await list.addCalibration(calibrationBlock()), isTrue);
        expect(shown(), ['Andromeda Galaxy', 'M42', kCalibrationBlockName]);
        expect(indexOfTargetBlock(rig.bodies['seq-1']!, kCalibrationBlockName), greaterThan(0));
        expect(rig.live, isEmpty);
        expect(pills(), [says]);
      });

      test('keeps its end-of-night flats in step with its targets', () async {
        final list = await refused(flats: SimpleTargetFlats.endOfNight);
        expect(shown(), ['Andromeda Galaxy', 'M42', kEndFlatsBlockName], reason: 'precondition');
        expect(await list.remove('Andromeda Galaxy'), 0);
        onRigToo(['M42', kEndFlatsBlockName]);
        expect(
          [for (final s in phone.read(simpleRunProvider).targets.last.steps) s.filterName],
          ['L', 'Ha'],
        );
      });
    });
  });

  group('a list that is over takes nothing more, so a Start does not run it again,', () {
    /// This device's list, started and at its end, still the open plan.
    Future<SimpleRunNotifier> over([
      SequenceRunState end = SequenceRunState.completed,
    ]) async {
      final list = phone.read(simpleRunProvider.notifier);
      await _queue(phone, _m31, _oiii);
      expect(await list.start(), isTrue);
      rig.runs['seq-1'] = end;
      await phone.read(sequenceRunStateProvider.notifier).refresh();
      return list;
    }

    /// The next Start runs only [names], in a plan of their own.
    Future<void> startsOnly(List<String> names) async {
      final own = phone.read(simpleRunProvider);
      expect([for (final t in own.targets) t.name], names);
      expect(rig.blocks(own.sequenceId!), names);
      expect(rig.blocks('seq-1'), ['Andromeda Galaxy']);
      rig.starts.clear();
      expect(await phone.read(simpleRunProvider.notifier).start(), isTrue);
      expect(rig.starts, [own.sequenceId]);
      expect(own.sequenceId, isNot('seq-1'));
    }

    test('also when it is the open plan', () async {
      await over();
      expect(
        simpleRunPhase(
          phone.read(simpleRunProvider),
          phone.read(sequenceRunStateProvider).value,
        ),
        SimpleRunPhase.done,
        reason: 'precondition',
      );
      await _queue(phone, _m42, _lrgb);
      expect(phone.read(selectedSequenceIdProvider), isNot('seq-1'));
      await startsOnly(['M42']);
    });

    test('also when the plan that is open is over too', () async {
      await over();
      rig.bodies['other'] = const {};
      rig.runs['other'] = SequenceRunState.completed;
      phone.read(selectedSequenceIdProvider.notifier).select('other');
      await pumpEventQueue();
      await _queue(phone, _m42, _lrgb);
      await startsOnly(['M42']);
    });

    test('also when this app has not heard of its end', () async {
      await over(SequenceRunState.running);
      rig.runs['seq-1'] = SequenceRunState.stopped;
      await _queue(phone, _m42, _lrgb);
      await startsOnly(['M42']);
    });

    test('a mosaic too', () async {
      final list = await over();
      const mosaic = SimpleMosaic(
        name: 'M 33',
        raDeg: 23.46,
        decDeg: 30.66,
        rotationDeg: 0,
        panels: [(raDeg: 23, decDeg: 30.66), (raDeg: 24, decDeg: 30.66)],
      );
      expect(await list.addMosaic(mosaic), isTrue);
      await startsOnly(['M 33 1/2', 'M 33 2/2']);
    });

    test('but it stays when there is nothing to plan the new target with', () async {
      final list = await over();
      phone.read(planetariumSelectionProvider.notifier).set(_m42);
      phone.read(simpleRunPlanProvider.notifier).load(const []);
      expect(await list.create(), isFalse);
      final own = phone.read(simpleRunProvider);
      expect((own.sequenceId, own.targets.single.name), ('seq-1', 'Andromeda Galaxy'));
      expect(own.error, isNotNull);
    });

    test('and the same target can be shot once more', () async {
      await over();
      await _queue(phone, _m31, _lrgb);
      await startsOnly(['Andromeda Galaxy']);
    });
  });

  group('a list that never began, as the rig was not free in time,', () {
    const why = 'The plan did not start: the last step of the stopped plan did not end in time. Wait a moment, then start the plan again.';

    /// This device's list, started, and given up by the rig before its first step.
    Future<SimpleRunNotifier> gaveUp() async {
      final list = phone.read(simpleRunProvider.notifier);
      await _queue(phone, _m31, _oiii);
      expect(await list.start(), isTrue);
      rig.runs['seq-1'] = SequenceRunState.failed;
      rig.reasons['seq-1'] = ('rig_not_free', why);
      return list;
    }

    Future<void> heard() => phone.read(sequenceRunStateProvider.notifier).refresh();
    SimpleRunPhase phase() => simpleRunPhase(
      phone.read(simpleRunProvider),
      phone.read(sequenceRunStateProvider).value,
    );

    test('says why, stays ready, and Start runs it', () async {
      final list = await gaveUp();
      await heard();
      final said = phone.read(simpleMessagesProvider).single;
      expect((said.title, said.detail), ('The rig was not free in time, so the plan did not start.', why));
      final own = phone.read(simpleRunProvider);
      expect((own.sequenceId, own.targets.single.name, own.started), ('seq-1', 'Andromeda Galaxy', false));
      expect(phase(), SimpleRunPhase.ready);
      expect(
        simpleRunPhase(own.copyWith(started: true), phone.read(sequenceRunStateProvider).value),
        SimpleRunPhase.ready,
        reason: 'also while the next Start is on its way',
      );

      expect(await list.start(), isTrue);
      await pumpEventQueue();
      expect(rig.starts, ['seq-1', 'seq-1']);
      expect((phone.read(simpleRunProvider).started, phase()), (true, SimpleRunPhase.imaging));
    });

    test('takes one more target', () async {
      await gaveUp();
      await _queue(phone, _m42, _lrgb);
      expect(phone.read(simpleRunProvider).sequenceId, 'seq-1');
      expect(rig.blocks('seq-1'), ['Andromeda Galaxy', 'M42']);
    });

    test('takes calibration frames after its targets', () async {
      final list = await gaveUp();
      final block = {
        ...instructionForType(sequentialContainerType)!.build(),
        'Name': kCalibrationBlockName,
      };
      expect(await list.runCalibration(block), isNull);
      expect(phone.read(simpleRunProvider).sequenceId, 'seq-1');
      expect(rig.blocks('seq-1'), ['Andromeda Galaxy', kCalibrationBlockName]);
      expect(rig.starts, ['seq-1'], reason: 'it asks first');
    });

    test('is there after a restart of the app too', () async {
      await gaveUp();
      final again = await _open(_device(rig));
      expect((again.sequenceId, again.targets.single.name, again.started), ('seq-1', 'Andromeda Galaxy', false));

      // This device did not hear of the end: the read says it.
      expect((await _open(phone)).started, isFalse);
    });
  });

  test('with another plan open, a change to the list that runs goes to the run', () async {
    await _queue(phone, _m31, _oiii);
    await _queue(phone, _m42, _lrgb);
    rig.bodies['other'] = const {};
    rig.runs['seq-1'] = SequenceRunState.running;
    phone.read(selectedSequenceIdProvider.notifier).select('other');
    await pumpEventQueue();

    rig.writes = 0;
    expect(await phone.read(simpleRunProvider.notifier).remove('M42'), 1);
    expect(rig.live, ['remove seq-1']);
    expect(rig.writes, 0, reason: 'the stored plan is not what runs');
    expect(rig.blocks('seq-1'), ['Andromeda Galaxy']);
  });

  test('a change made here while the rig answers is kept', () async {
    await _queue(phone, _m31, _lrgb);
    await _queue(phone, _m42, _colour);
    rig.whileReading = () {
      rig.whileReading = null;
      phone.read(simpleRunProvider.notifier).newPlan();
    };
    expect((await _open(phone)).targets, isEmpty);
  });

  test('a start is seen when an older read of the rig ends during the new one', () async {
    await _queue(phone, _m31, _lrgb);
    final desk = _device(rig);
    final read = desk.read(simpleRunProvider.notifier).readFromRig;
    final older = rig.holdList = Completer<void>();
    unawaited(read(openWaiting: false));
    rig.runs['seq-1'] = SequenceRunState.running;
    final newer = rig.holdList = Completer<void>();
    unawaited(read(openWaiting: false));
    older.complete();
    await pumpEventQueue();
    expect(desk.read(simpleRunProvider).started, isFalse, reason: 'the older read is shown');
    expect(desk.read(selectedSequenceIdProvider), isNull);
    newer.complete();
    await pumpEventQueue();
    expect(desk.read(simpleRunProvider).started, isTrue);
    expect(desk.read(selectedSequenceIdProvider), 'seq-1');
  });

  test('an older read of the rig that ends last does not bring back the list before', () async {
    await _queue(phone, _m31, _lrgb);
    rig.runs['seq-1'] = SequenceRunState.running;
    final desk = _device(rig);
    final read = desk.read(simpleRunProvider.notifier).readFromRig;
    final older = rig.holdList = Completer<void>();
    unawaited(read());
    rig.runs['seq-1'] = SequenceRunState.completed;
    final next = await rig.create('M31', rig.bodies['seq-1']!, description: kSimpleQueueDescription);
    rig.runs[next] = SequenceRunState.running;
    await read();
    expect(desk.read(simpleRunProvider).sequenceId, next);
    older.complete();
    await pumpEventQueue();
    expect(desk.read(simpleRunProvider).sequenceId, next);
  });

  test('a start is seen when the short names come in while the rig answers', () async {
    await _queue(phone, _m31, _lrgb);
    final catalog = Completer<void>();
    final desk = _device(rig, catalogReady: catalog.future);
    final read = desk.read(simpleRunProvider.notifier).readFromRig;
    await read(openWaiting: false);
    expect(desk.read(simpleRunProvider).targets.single.tag, isNull);
    rig.runs['seq-1'] = SequenceRunState.running;
    final hold = rig.holdList = Completer<void>();
    unawaited(read(openWaiting: false));
    catalog.complete();
    await pumpEventQueue();
    expect(desk.read(simpleRunProvider).targets.single.tag, 'M 31');
    hold.complete();
    await pumpEventQueue();
    final run = desk.read(simpleRunProvider);
    expect(run.started, isTrue);
    expect(run.targets.single.tag, 'M 31');
    expect(desk.read(selectedSequenceIdProvider), 'seq-1');
  });

  test('a list counts as the one of tonight until the next dawn', () {
    const site = TestSiteSettings(latitudeDeg: 41, longitudeDeg: -74);
    final afternoon = DateTime.utc(2026, 12, 16, 20);
    final dawn = nightEnd(site, darkStart(site, afternoon)!)!;
    bool at(DateTime t) => simpleQueueIsTonights(afternoon, site, t);
    expect(at(dawn.subtract(const Duration(minutes: 1))), isTrue);
    expect(at(dawn.add(const Duration(minutes: 1))), isFalse);
    expect(
      simpleQueueIsTonights(
        afternoon,
        null,
        afternoon.add(const Duration(hours: 23)),
      ),
      isTrue,
    );
  });

  test('a plan that waits for the dark says when it starts', () {
    final made = buildImagingRunBody(
      raDeg: 10,
      decDeg: 41,
      targetName: 'M31',
      exposureSeconds: 60,
      frameCount: 10,
      coolToC: -10,
    );
    final at = DateTime.utc(2026, 12, 16, 23, 40);
    final body = scheduleRunBody(
      made,
      at,
      now: DateTime.utc(2026, 12, 16, 20),
      daemonUtcOffsetMinutes: -300,
    );
    expect(
      scheduledStartOf(
        body,
        now: DateTime.utc(2026, 12, 16, 20, 5),
        daemonUtcOffsetMinutes: -300,
      )?.toUtc(),
      at,
    );
    expect(scheduledStartOf(made, now: at), isNull);
  });

  test('a target another device removes during a removal here leaves this list too', () async {
    await _queue(phone, _m31, _oiii);
    await _queue(phone, _m42, _oiii);
    await _queue(phone, _m45, _oiii);
    rig.runs['seq-1'] = SequenceRunState.running;
    Future<void>? read;
    rig.whileReading = () {
      rig.whileReading = null;
      // The tablet takes M45 out, and the rig tells every device.
      rig.bodies['seq-1'] = removeTargetFromRunBody(rig.bodies['seq-1']!, 'M45')!;
      read = phone.read(simpleRunProvider.notifier).readFromRig();
    };
    expect(await phone.read(simpleRunProvider.notifier).remove('M42'), 1);
    await read;
    expect(rig.blocks('seq-1'), ['Andromeda Galaxy'], reason: 'precondition');
    expect(
      phone.read(simpleRunProvider).targets.map((t) => t.name),
      ['Andromeda Galaxy'],
    );
  });

  test('the reads asked for during a removal become one read after it', () async {
    await _queue(phone, _m31, _oiii);
    await _queue(phone, _m42, _oiii);
    rig.runs['seq-1'] = SequenceRunState.running;
    final reads = <Future<void>>[];
    rig.whileReading = () {
      rig.whileReading = null;
      rig.lists = 0;
      for (var n = 0; n < 3; n++) {
        reads.add(phone.read(simpleRunProvider.notifier).readFromRig());
      }
    };
    expect(await phone.read(simpleRunProvider.notifier).remove('M42'), 1);
    await Future.wait(reads);
    expect(reads, hasLength(3));
    expect(rig.lists, 1);
  });

  for (final first in ['the site', 'the removal']) {
    test('reads asked for during a removal with the site not known: $first comes first, and one read follows', () async {
      final site = Completer<void>();
      final c = _device(rig, slowSite: _SlowSite(const TestSiteSettings(), site.future));
      await _queue(phone, _m31, _oiii);
      final list = c.read(simpleRunProvider.notifier);
      list.state = phone.read(simpleRunProvider).copyWith(removing: true);
      rig.lists = 0;
      final reads = [for (var n = 0; n < 3; n++) list.readFromRig()];
      void free() => list.state = list.state.copyWith(removing: false);
      first == 'the site' ? site.complete() : free();
      await pumpEventQueue();
      expect(rig.lists, 0);
      first == 'the site' ? free() : site.complete();
      await Future.wait(reads);
      expect(rig.lists, 1);
    });
  }

  test('a removal that begins while a read waits for the site: the read comes after it', () async {
    final site = Completer<void>();
    final c = _device(rig, slowSite: _SlowSite(const TestSiteSettings(), site.future));
    await _queue(phone, _m31, _oiii);
    final list = c.read(simpleRunProvider.notifier);
    rig.lists = 0;
    final read = list.readFromRig();
    list.state = list.state.copyWith(removing: true);
    site.complete();
    await pumpEventQueue();
    expect(rig.lists, 0);
    list.state = list.state.copyWith(removing: false);
    await read;
    expect(rig.lists, 1);
  });
}
