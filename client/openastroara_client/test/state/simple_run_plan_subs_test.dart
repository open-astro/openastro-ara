import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/equipment/filter_wheel_state.dart';
import 'package:openastroara/state/planning/suggested_sub.dart';
import 'package:openastroara/state/profile_management_state.dart'
    show profileApiProvider;
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';
import 'package:openastroara/state/settings/imaging_defaults_state.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';

import '../support/fake_section_rig.dart';
import '../support/imaging_sections.dart';

/// Simple's plan rows start at each filter's own recommended sub, and what the
/// user set stays (#1532). The settings come from a rig over HTTP, as in the
/// app: a re-read makes new objects.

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

class _Seq implements SequenceClient {
  final bodies = <Map<String, dynamic>>[];
  @override
  Future<String> create(
    String name,
    Map<String, dynamic> body, {
    String? description,
    String? idempotencyKey,
  }) async {
    bodies.add(body);
    return 'seq-${bodies.length}';
  }

  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async =>
      const SequencePage(items: []);
  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => null;
  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      SequenceDetail(id: id, body: bodies.last);
  @override
  void close() {}
  @override
  void noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

PlanetariumSelection _pick(String name, double ra) => PlanetariumSelection(
  name: name,
  kind: 'Nebula',
  raHours: ra,
  decDeg: 41,
  raJ2000Hours: ra,
  decJ2000Deg: 41,
  altDeg: 60,
  maxAltDeg: 70,
);

TonightSkyObject _ranked(String name, double hours) => TonightSkyObject(
  id: name,
  name: name,
  type: 'HII',
  magnitude: 6,
  raDeg: 10,
  decDeg: 41,
  altitudeDeg: 60,
  maxAltitudeDeg: 70,
  remainingHours: hours,
);

Map<String, Object?> _optics({double aperture = 91}) => {
  ...rigDefaults['optics']!,
  'focal_length_mm': 447,
  'pixel_size_um': 3.76,
  'aperture_mm': aperture,
  'sensor_width_px': 6248,
  'sensor_height_px': 4176,
};

void main() {
  late FakeSectionRig rig;
  late _Seq seq;
  late List<TonightSkyObject> tonight;

  setUp(() {
    seq = _Seq();
    tonight = [_ranked('M 31', 2), _ranked('M 33', 4)];
    rig = FakeSectionRig({
      for (final MapEntry(:key, :value) in rigDefaults.entries) key: value,
      'optics': _optics(),
      'camera-electronics': {
        ...rigDefaults['camera-electronics']!,
        'read_noise_e': 1.5,
        'full_well_e': 50000,
        'quantum_efficiency_peak': 0.8,
      },
      'filter-set': {
        'filters': [
          {'name': 'L', 'kind': 'l', 'bandwidth_nm': 100},
          {'name': 'R', 'kind': 'r', 'bandwidth_nm': 10},
          {'name': 'Ha', 'kind': 'ha', 'bandwidth_nm': 7},
        ],
      },
    });
  });

  Future<ProviderContainer> plan({
    PlanetariumSelection? target,
    bool load = true,
  }) async {
    final api = rig.api();
    final c = ProviderContainer(
      overrides: [
        profileApiProvider.overrideWithValue(api),
        ...imagingSectionsFromRig().skip(1),
        filterWheelProvider.overrideWith(_Wheel.new),
        tonightSkyProvider.overrideWith((ref) async => tonight),
        sequenceApiProvider.overrideWith((ref) => seq),
      ],
    );
    addTearDown(c.dispose);
    c
        .read(planetariumSelectionProvider.notifier)
        .set(target ?? _pick('M 31', 0.7));
    await c.read(filterWheelProvider.future);
    await c.read(tonightSkyProvider.future);
    if (load) {
      await Future.wait([
        c.read(imagingDefaultsProvider.notifier).load(api),
        c.read(filterSetProvider.notifier).load(api),
        loadSuggestedSubInputs(c),
      ]);
      c.listen(simpleRunPlanProvider, (_, _) {});
      await c.pump();
    }
    return c;
  }

  Map<String, double> subs(ProviderContainer c) => {
    for (final s in c.read(simpleRunPlanProvider)) s.filterName: s.exposureSeconds,
  };
  Map<String, int> frames(ProviderContainer c) => {
    for (final s in c.read(simpleRunPlanProvider)) s.filterName: s.frameCount,
  };

  test('each filter starts at its own suggested sub, and fills its share of the window', () async {
    final c = await plan();
    expect(subs(c), {'L': 30.0, 'R': 90.0});
    // 2 h over two rows.
    expect(frames(c), {'L': 120, 'R': 40});
    c.read(simpleRunPlanProvider.notifier).add('Ha');
    expect(subs(c), {'L': 30.0, 'R': 90.0, 'Ha': 130.0});
    // 2 h over three.
    expect(frames(c), {'L': 80, 'R': 26, 'Ha': 18});
  });

  test('an edited sub survives a new target and a settings re-read', () async {
    final c = await plan();
    c.read(simpleRunPlanProvider.notifier).setExposure(1, 240);
    expect(frames(c)['R'], 15);

    c.read(planetariumSelectionProvider.notifier).set(_pick('M 33', 1.5));
    await c.pump();
    expect(subs(c), {'L': 30.0, 'R': 240.0});
    expect(frames(c), {'L': 240, 'R': 30}, reason: 'the new target has 4 h');

    // A smaller telescope and a new default: L follows, the user's own stays.
    rig.daemonWrote('optics', _optics(aperture: 30));
    rig.daemonWrote('imaging-defaults', {
      ...rigDefaults['imaging-defaults']!,
      'exposure_seconds': 20,
    });
    await c.read(opticsSettingsProvider.notifier).load(rig.api());
    await c.read(imagingDefaultsProvider.notifier).load(rig.api());
    await c.read(filterSetProvider.notifier).load(rig.api());
    await c.pump();
    expect(subs(c), {'L': 80.0, 'R': 240.0});
  });

  test('a count the user set stays as the night passes, and goes with the target', () async {
    final c = await plan();
    c.read(simpleRunPlanProvider.notifier).setFrames(0, 47);
    tonight = [_ranked('M 31', 1), _ranked('M 33', 4)];
    c.invalidate(tonightSkyProvider);
    await c.read(tonightSkyProvider.future);
    await c.pump();
    expect(frames(c), {'L': 47, 'R': 20}, reason: '1 h left');
    c.read(planetariumSelectionProvider.notifier).set(_pick('M 33', 1.5));
    await c.pump();
    expect(frames(c), {'L': 240, 'R': 80});
  });

  test('Use all puts the suggestions back, and the rows follow them again', () async {
    final c = await plan();
    final rows = c.read(simpleRunPlanProvider.notifier);
    rows
      ..setExposure(0, 300)
      ..setExposure(1, 300)
      ..useSuggested([30, 90]);
    expect(subs(c), {'L': 30.0, 'R': 90.0});
    rig.daemonWrote('optics', _optics(aperture: 30));
    await c.read(opticsSettingsProvider.notifier).load(rig.api());
    await c.pump();
    expect(subs(c)['L'], 80.0);
  });

  test("a queued target's rows are its own: no setting, target or hour changes them", () async {
    final c = await plan();
    const queued = [
      FilterPlanStep(filterName: 'L', exposureSeconds: 5, frameCount: 500),
    ];
    c.read(simpleRunPlanProvider.notifier).load(queued);
    rig.daemonWrote('optics', _optics(aperture: 30));
    await c.read(opticsSettingsProvider.notifier).load(rig.api());
    tonight = [_ranked('M 31', 1), _ranked('M 33', 4)];
    c.invalidate(tonightSkyProvider);
    await c.read(tonightSkyProvider.future);
    c.read(planetariumSelectionProvider.notifier).set(_pick('M 33', 1.5));
    await c.pump();
    expect(subs(c), {'L': 5.0});
    expect(frames(c), {'L': 500});
  });

  test('without the optics the rows are at the default exposure, and follow it', () async {
    rig.daemonWrote('optics', rigDefaults['optics']);
    final c = await plan();
    expect(subs(c), {'L': 5.0, 'R': 5.0});
    c.read(simpleRunPlanProvider.notifier).setExposure(1, 60);
    rig.daemonWrote('imaging-defaults', {
      ...rigDefaults['imaging-defaults']!,
      'exposure_seconds': 20,
    });
    await c.read(imagingDefaultsProvider.notifier).load(rig.api());
    await c.pump();
    expect(subs(c), {'L': 20.0, 'R': 60.0});
  });

  test('a target queued before Plan was ever opened gets the recommended subs too', () async {
    final c = await plan(load: false);
    expect(c.read(opticsSettingsProvider).value, isNull, reason: 'precondition');
    expect(await c.read(simpleRunProvider.notifier).create(), isTrue);
    expect(
      {
        for (final s in c.read(simpleRunProvider).targets.single.steps)
          s.filterName: s.exposureSeconds,
      },
      {'L': 30.0, 'R': 90.0},
    );
    expect(seq.bodies.single.toString(), contains('ExposureTime: 90.0'));
  });

  test('two taps make one sequence, also while the settings are still read', () async {
    final c = await plan(load: false);
    final run = c.read(simpleRunProvider.notifier);
    expect(await Future.wait([run.create(), run.create()]), [true, false]);
    expect(seq.bodies, hasLength(1));
    expect(c.read(simpleRunProvider).targets, hasLength(1));
  });
}
