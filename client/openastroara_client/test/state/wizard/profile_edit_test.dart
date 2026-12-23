import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/guider_pick.dart';
import 'package:openastroara/models/profile_draft.dart';
import 'package:openastroara/models/switch_device.dart' show CoolingFan;
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart';
import 'package:openastroara/state/wizard/profile_edit.dart';

import '../../support/edit_rig.dart';
import '../../support/fake_section_rig.dart' show rigDefaults, rigStorage;

Future<ProfileEditSession> _open(EditRig rig) =>
    loadProfileEdit(rig.api(), rig.gearApi(), profileId: 'p1');

Future<void> _save(EditRig rig, ProfileEditSession s, {bool busy = false}) =>
    saveProfileEdit(rig.api(), s, rigBusy: () async => busy);

Matcher _stops(ProfileEditProblem problem, {bool savedSome = false}) =>
    throwsA(
      isA<ProfileEditFailure>()
          .having((e) => e.problem, 'problem', problem)
          .having((e) => e.savedSome, 'savedSome', savedSome),
    );

DiscoveredDevice _device(String type, String id, {String? name, String? ip}) =>
    DiscoveredDevice.fromJson(
      gearJson(type, id, name: name, ip: ip ?? '10.0.0.5'),
    );

/// [filledProfile] with other numbers, names and choices in it.
Map<String, Map<String, Object?>> _anyProfile(Random r) {
  double n(double max) => r.nextInt(4) == 0
      ? 0
      : double.parse((r.nextDouble() * max).toStringAsFixed(r.nextInt(6)));
  T one<T>(List<T> of) => of[r.nextInt(of.length)];
  final p = filledProfile();
  p['site']!.addAll({
    'site_name': one(['', 'Hill', ' Two  words ']),
    'latitude_deg': n(180) - 90,
    'longitude_deg': n(360) - 180,
    'elevation_m': n(4000),
    'time_zone': one(['UTC', 'Europe/Lisbon', 'America/New_York']),
    'bortle_class': 1 + r.nextInt(9),
    'sqm_mag_per_arcsec2': n(22),
  });
  p['optics']!.addAll({
    'focal_length_mm': n(3000),
    'reducer_factor': one([1.0, 0.63, 0.7, 2.0]),
    'pixel_size_um': n(9),
    'aperture_mm': n(400),
    'sensor_width_px': r.nextInt(9000),
    'sensor_height_px': r.nextInt(9000),
  });
  p['imaging-defaults']!.addAll({
    'gain': r.nextInt(300) - 1,
    'offset': r.nextInt(300) - 1,
    'cooler_target_c': n(40) - 30,
    'warmup_at_session_end': r.nextBool(),
  });
  p['camera-electronics']!.addAll({
    'read_noise_e': n(10),
    'quantum_efficiency_peak': n(1),
  });
  p['filter-set'] = {
    'filters': [
      for (final name in ['L', 'Ha', 'OIII', 'Odd one', 'UV/IR'])
        if (r.nextBool())
          {
            'name': name,
            'kind': one(['l', 'osc', 'ha', 'sii', 'tri']),
            'bandwidth_nm': n(12),
          },
    ],
  };
  p['autofocus']!.addAll({
    'step_size': 1 + r.nextInt(500),
    'step_size_auto': r.nextBool(),
    'backlash_in_steps': r.nextInt(200),
    'backlash_out_steps': r.nextInt(200),
  });
  final camera = one(['', 'Alpaca Camera', 'ZWO ASI Camera']);
  p['phd2']!.addAll({
    'host': one(['localhost', 'fd00::12', '10.0.0.7', 'guider.lan']),
    'port': 1 + r.nextInt(65000),
    'dither_main_px': n(9),
    'settle_arcsec': n(4),
    'settle_time_sec': r.nextInt(60),
    'guide_focal_length': r.nextInt(900),
    'guide_pixel_size': n(6),
    'guider_camera': camera,
    'guider_alpaca_host': one(['', '10.0.0.5']),
    'guider_alpaca_port': one([0, 11111]),
    'guider_mount': one(['', 'On camera']),
    'guider_aux_mount': one(['', 'Aux']),
    'guider_setup_type': one(['guide_scope', 'oag']),
    'guide_exposure_min_ms': 1 + r.nextInt(2000),
    'guide_exposure_max_ms': 2001 + r.nextInt(9000),
  });
  p['safety']!.addAll({
    'meridian_flip_auto': r.nextBool(),
    'stop_before_meridian_min': one([null, 0, 5, r.nextInt(60)]),
    'on_unsafe': one(['pause_and_park', 'ignore']),
    'resume_delay_min': r.nextInt(60),
  });
  final limits = one([
    (null, null),
    (-170.5, 170.0),
    (350.0, 10.0),
    (n(100), 100 + n(200)),
  ]);
  p['rig-setup'] = {
    'slew_settle_seconds': one([null, 0, r.nextInt(121)]),
    'rotator_min_angle_deg': limits.$1,
    'rotator_max_angle_deg': limits.$2,
    'alpaca_bridge_address': one([null, 'bridge', '10.0.0.5:6801']),
  };
  // One in five is on a rig that is too old for it.
  if (r.nextInt(5) == 0) p.remove('rig-setup');
  return p;
}

void main() {
  test('any saved profile opens and saves with nothing written', () async {
    final random = Random(7);
    final all = [
      {...rigDefaults, 'storage': rigStorage},
      filledProfile(),
      for (var i = 0; i < 80; i++) _anyProfile(random),
    ];
    for (final (i, profile) in all.indexed) {
      final rig = EditRig(profile);
      final s = await _open(rig);
      s.restoreBlanks();
      final plan = s.plan();
      expect(plan.changed, isEmpty, reason: 'profile $i: $profile');
      expect(plan.isEmpty, isTrue, reason: 'profile $i');
      expect(plan.pushesGuider, isFalse);
      expect(plan.changesView, isFalse);
      expect(s.draft.guider.buildDarksOnFinish, isFalse);
      expect(s.draft.plateSolve.downloadSolverDatabase, isFalse);
      await _save(rig, s);
      expect(rig.told, isEmpty, reason: 'profile $i');
    }
  });

  final changes =
      <
        (
          String what,
          void Function(ProfileDraft),
          String section,
          Map<String, Object?>,
        )
      >[
        ('the site name', (d) => d.siteName = 'Valley', 'site', {'site_name': 'Valley'}),
        ('an emptied site name', (d) => d.siteName = null, 'site', {'site_name': ''}),
        ('the latitude', (d) => d.latitudeDeg = 12.5, 'site', {'latitude_deg': 12.5}),
        ('the time zone', (d) => d.timezone = 'UTC', 'site', {'time_zone': 'UTC'}),
        ('the focal length', (d) => d.telescope.focalLengthMm = 600, 'optics', {'focal_length_mm': 600.0}),
        ('an emptied aperture', (d) => d.telescope.apertureMm = null, 'optics', {'aperture_mm': 0}),
        ('the reducer', (d) => d.telescope.reducerFactor = 1, 'optics', {'reducer_factor': 1.0}),
        ('the pixel size', (d) => d.camera.pixelSizeMicrons = 4.6, 'optics', {'pixel_size_um': 4.6}),
        ('the cooling target', (d) => d.camera.coolingTargetC = -15, 'imaging-defaults', {'cooler_target_c': -15.0}),
        ('the warm-up', (d) => d.camera.warmupMode = CoolerWarmupMode.off, 'imaging-defaults', {'warmup_at_session_end': false}),
        ('the gain', (d) => d.camera.defaultGain = 120, 'imaging-defaults', {'gain': 120}),
        ('the read noise', (d) => d.camera.readNoiseE = 2.5, 'camera-electronics', {'read_noise_e': 2.5}),
        ('an emptied peak QE', (d) => d.camera.qePeakPct = null, 'camera-electronics', {'quantum_efficiency_peak': 0}),
        ('the backlash', (d) => d.focuser.backlashInSteps = 0, 'autofocus', {'backlash_in_steps': 0}),
        ('the guider address', (d) => d.guider.hostPort = '10.0.0.9:4500', 'phd2', {'host': '10.0.0.9'}),
        ('the dither', (d) => d.guider.ditherMainPx = 6, 'phd2', {'dither_main_px': 6.0}),
        ('the guide focal length', (d) => d.guider.guideFocalLengthMm = 200, 'phd2', {'guide_focal_length': 200}),
        ('an emptied guide pixel size', (d) => d.guider.guidePixelSizeUm = null, 'phd2', {'guide_pixel_size': 0}),
        ('the shortest guide exposure', (d) => d.guider.darkMinExposureMs = 2000, 'phd2', {'guide_exposure_min_ms': 2000}),
        ('the flip to Auto', (d) => d.mount.meridianFlip = MeridianFlipBehavior.auto, 'safety', {'meridian_flip_auto': true}),
        ('the flip to Never', (d) => d.mount.meridianFlip = MeridianFlipBehavior.never, 'safety', {'stop_before_meridian_min': null}),
        ('the settle time', (d) => d.mount.settleTimeAfterSlew = Duration.zero, 'rig-setup', {'slew_settle_seconds': 0}),
        ('an emptied settle time', (d) => d.mount.settleTimeAfterSlew = null, 'rig-setup', {'slew_settle_seconds': null}),
        (
          'the rotator limits',
          (d) => d.rotator
            ..minAngleDeg = 350
            ..maxAngleDeg = 10,
          'rig-setup',
          {'rotator_min_angle_deg': 350.0, 'rotator_max_angle_deg': 10.0},
        ),
        (
          'emptied rotator limits',
          (d) => d.rotator
            ..minAngleDeg = null
            ..maxAngleDeg = null,
          'rig-setup',
          {'rotator_min_angle_deg': null, 'rotator_max_angle_deg': null},
        ),
        ('the bridge address', (d) => d.alpacaBridgeAddress = 'other', 'rig-setup', {'alpaca_bridge_address': 'other'}),
        ('an emptied bridge address', (d) => d.alpacaBridgeAddress = null, 'rig-setup', {'alpaca_bridge_address': null}),
        ('the cooling fan', (d) => d.coolingFan = CoolingFan.none, 'cooling-fan', {'device_id': null, 'port_id': null}),
      ];
  for (final (what, change, section, keys) in changes) {
    test('changing $what writes that and nothing else', () async {
      final rig = EditRig();
      final s = await _open(rig);
      final old = {...rig.store.sectionOf(section)! as Map};
      change(s.draft);
      s.restoreBlanks();
      await _save(rig, s);
      expect(rig.told, ['PUT /api/v1/profile/$section']);
      expect(rig.store.puts.single.ifMatch, '"$section-v1"');
      expect(rig.store.sectionOf(section), {...old, ...keys});
      expect(s.plan().isEmpty, isTrue, reason: 'saved, so nothing is left');
    });
  }

  test('a rig without the rig setup section opens and saves the rest', () async {
    final rig = EditRig(filledProfile()..remove('rig-setup'));
    final s = await _open(rig);
    expect(s.saved.rigSetup, isNull);
    s.draft
      ..siteName = 'Valley'
      ..mount.meridianFlip = MeridianFlipBehavior.auto;
    await _save(rig, s);
    expect(rig.landed, ['site', 'safety']);
  });

  test('a filter keeps its own kind and bandwidth when another is added', () async {
    final rig = EditRig();
    final s = await _open(rig);
    s.draft.filterWheel.filters
      ..clear()
      ..addAll([
        for (final n in ['L', 'mystery', 'OIII']) FilterDef()..name = n,
      ]);
    await _save(rig, s);
    final now = (rig.store.sectionOf('filter-set')! as Map)['filters'] as List;
    expect(now[1], {'name': 'mystery', 'kind': 'duo', 'bandwidth_nm': 4.5});
    expect(now[2]['kind'], 'oiii');
    expect(now, hasLength(3));

    s.draft.filterWheel.filters.clear();
    await _save(rig, s);
    expect((rig.store.sectionOf('filter-set')! as Map)['filters'], isEmpty);
  });

  test('an emptied value the profile needs comes back as it was saved', () async {
    final s = await _open(EditRig());
    s.draft
      ..latitudeDeg = null
      ..timezone = null
      ..profileName = null
      ..camera.coolingTargetC = null
      ..guider.guiderPick = null;
    s.restoreBlanks();
    expect(s.draft.latitudeDeg, 41.123456);
    expect(s.draft.timezone, 'Europe/Lisbon');
    expect(s.draft.profileName, 'Backyard');
    expect(s.draft.camera.coolingTargetC, -7.5);
    expect(s.draft.guider.guiderPick?.camera, 'Guide cam [10.0.0.5:11111/1]');
    expect(s.plan().isEmpty, isTrue);
  });

  test('only a change the guider uses is pushed to it', () async {
    final s = await _open(EditRig());
    s.draft.guider.ditherMainPx = 9;
    expect(s.plan().pushesGuider, isFalse);
    s.draft.guider.guideFocalLengthMm = 200;
    expect(s.plan().pushesGuider, isTrue);
    expect(s.plan().changesView, isTrue);
  });

  test('another guide camera changes the guider section alone', () async {
    final rig = EditRig();
    final s = await _open(rig);
    s.draft.guider.guiderPick = const GuiderPick(
      camera: 'ZWO ASI Camera',
      uniqueId: '',
    );
    expect(s.plan().changed.keys, [ProfileSection.guider]);
    expect(s.plan().pushesGuider, isTrue);
    s.restoreGuideCamera();
    expect(s.plan().isEmpty, isTrue);
  });

  test('a new name renames the same profile', () async {
    final rig = EditRig();
    final s = await _open(rig);
    s.draft.profileName = ' Garden ';
    await _save(rig, s);
    expect(rig.told, ['PUT /api/v1/profiles/p1']);
    expect(rig.names, {'p1': 'Garden', 'p2': 'Travel'});
    expect(s.profileName, 'Garden');
  });

  group('the devices', () {
    test('that are switched off stay, and only the changed slot is touched', () async {
      final rig = EditRig();
      final s = await _open(rig);
      expect(s.draft.equipment.cameraDeviceId, 'cam');
      expect(s.draft.equipment.switchDeviceIds, ['power', 'dew']);
      s.pick(EquipmentDeviceType.mount, _device('telescope', 'new', name: 'New mount'));
      final gear = s.plan().gear;
      expect(gear.connect.map((d) => d.uniqueId), ['new']);
      expect(gear.forget, isEmpty);
      expect(gear.removeSwitches, isEmpty);
      await _save(rig, s);
      expect(await applyGearChanges(rig.gearApi(), s, gear), isEmpty);
      expect(rig.told, ['POST /api/v1/equipment/telescope/connect']);
    });

    test('picked and put back are no change', () async {
      final s = await _open(EditRig());
      s.pick(EquipmentDeviceType.camera, _device('camera', 'other'));
      expect(s.draft.camera.sensorWidthPx, isNull);
      expect(s.plan().changesView, isTrue);
      s.pick(EquipmentDeviceType.camera, _device('camera', 'cam'));
      expect(s.draft.camera.sensorWidthPx, 6248);
      expect(s.plan().isEmpty, isTrue);
    });

    test('set to none are forgotten, a removed switch leaves the other', () async {
      final rig = EditRig();
      final s = await _open(rig);
      s.pick(EquipmentDeviceType.focuser, null);
      s.draft.equipment.switchDeviceIds.remove('dew');
      expect(await applyGearChanges(rig.gearApi(), s, s.plan().gear), isEmpty);
      expect(rig.told, [
        'DELETE /api/v1/equipment/focuser/remembered',
        'POST /api/v1/equipment/focuser/disconnect',
        'POST /api/v1/equipment/switch/dew/disconnect',
        'DELETE /api/v1/equipment/switch/dew',
      ]);
    });

    test('that did not work are named, the rest goes on', () async {
      final rig = EditRig()
        ..refuse['/api/v1/equipment/camera/connect'] = (409, 'in use');
      final s = await _open(rig);
      s
        ..pick(EquipmentDeviceType.camera, _device('camera', 'a', name: 'A'))
        ..pick(EquipmentDeviceType.mount, _device('telescope', 'b'));
      final failed = await applyGearChanges(rig.gearApi(), s, s.plan().gear);
      expect(failed.single.device, 'A');
      expect(rig.told, contains('POST /api/v1/equipment/telescope/connect'));
    });

    test('the rig could not list are left alone', () async {
      final rig = EditRig()..gear = null;
      final s = await _open(rig);
      expect(s.gear, isNull);
      expect(s.plan().isEmpty, isTrue);
      s.draft.siteName = 'Valley';
      await _save(rig, s);
      expect(rig.told, ['PUT /api/v1/profile/site']);
    });
  });

  group('another device', () {
    test('changed the same section: nothing at all is written', () async {
      final rig = EditRig();
      final s = await _open(rig);
      s.draft
        ..siteName = 'Valley'
        ..telescope.focalLengthMm = 600;
      rig.store.daemonWrote('optics', {
        ...rig.store.sectionOf('optics')! as Map,
        'aperture_mm': 100.0,
      });
      await expectLater(_save(rig, s), _stops(ProfileEditProblem.changedElsewhere));
      expect(rig.told, isEmpty);
      expect(s.plan().changed.keys, [ProfileSection.site, ProfileSection.optics]);
    });

    test('changed a section this edit did not touch: the edit lands', () async {
      final rig = EditRig();
      final s = await _open(rig);
      s.draft.siteName = 'Valley';
      rig.store.daemonWrote('phd2', {
        ...rig.store.sectionOf('phd2')! as Map,
        'dither_main_px': 9.0,
      });
      await _save(rig, s);
      expect(rig.landed, ['site']);
    });

    test('writes between the look and the write: refused, not forced', () async {
      final rig = EditRig();
      final s = await _open(rig);
      s.draft.siteName = 'Valley';
      rig.before['/api/v1/profile/site'] = () => rig.store.savedElsewhere('site');
      await expectLater(_save(rig, s), _stops(ProfileEditProblem.changedElsewhere));
      expect(rig.landed, isEmpty);
    });

    test('made another profile active: nothing is written', () async {
      final rig = EditRig();
      final s = await _open(rig);
      s.draft.siteName = 'Valley';
      rig.activeId = 'p2';
      await expectLater(_save(rig, s), _stops(ProfileEditProblem.notActive));
      expect(rig.told, isEmpty);
    });
  });

  test('a profile that is not the active one does not open', () async {
    final rig = EditRig()..activeId = 'p2';
    await expectLater(_open(rig), _stops(ProfileEditProblem.notActive));
  });

  test('a rig that is off does not open an edit, and fails once', () async {
    final rig = EditRig()..off = true;
    await expectLater(_open(rig), throwsA(isA<DioException>()));
    // A second failure nobody waits for would end this test.
    await pumpEventQueue();
  });

  test('a rig without section versions does not open an edit', () async {
    final rig = EditRig()..store.sendsTags = false;
    await expectLater(_open(rig), throwsA(isA<SectionVersionMissingException>()));
  });

  test('a plan or guiding holds the save back', () async {
    final rig = EditRig();
    final s = await _open(rig);
    s.draft.siteName = 'Valley';
    await expectLater(_save(rig, s, busy: true), _stops(ProfileEditProblem.busy));
    expect(rig.told, isEmpty);
    await _save(rig, s);
    expect(rig.landed, ['site']);
  });

  test('a rig that is off keeps the edit, and a second Save lands it', () async {
    final rig = EditRig();
    final s = await _open(rig);
    s.draft.siteName = 'Valley';
    rig.off = true;
    await expectLater(_save(rig, s), _stops(ProfileEditProblem.noAnswer));
    rig.off = false;
    await _save(rig, s);
    expect(rig.landed, ['site']);
  });

  test('a write whose answer was lost is not sent again', () async {
    final rig = EditRig();
    final s = await _open(rig);
    s.draft
      ..siteName = 'Valley'
      ..guider.guideFocalLengthMm = 200;
    rig.lost.add('/api/v1/profile/phd2');
    await expectLater(
      _save(rig, s),
      _stops(ProfileEditProblem.noAnswer, savedSome: true),
    );
    await _save(rig, s);
    expect(rig.landed, ['site', 'phd2']);
    expect(s.guiderToTell, isTrue, reason: 'the guider has not heard of it');
  });

  test('an answer nobody can read and one more change after it: both land', () async {
    final rig = EditRig();
    final s = await _open(rig);
    s.draft.siteName = 'Valley';
    rig.store.dropFromReply['site'] = 'time_zone';
    await expectLater(_save(rig, s), _stops(ProfileEditProblem.refused));
    rig.store.dropFromReply.clear();
    s.draft.siteName = 'Peak';
    await _save(rig, s);
    expect((rig.store.sectionOf('site')! as Map)['site_name'], 'Peak');
    expect(s.plan().isEmpty, isTrue);
  });

  test('a lost answer and one more change after it: both land', () async {
    final rig = EditRig();
    final s = await _open(rig);
    s.draft.siteName = 'Valley';
    rig.lost.add('/api/v1/profile/site');
    await expectLater(_save(rig, s), _stops(ProfileEditProblem.noAnswer));
    s.draft.siteName = 'Peak';
    await _save(rig, s);
    expect(rig.landed, ['site', 'site']);
    expect((rig.store.sectionOf('site')! as Map)['site_name'], 'Peak');
  });

  test('an optics change that clears the first flip does not block a later '
      'safety write', () async {
    final rig = EditRig({
      ...filledProfile(),
      'safety': {...rigDefaults['safety']!, 'first_flip_confirmed': true},
    });
    final s = await _open(rig);
    s.draft.telescope.focalLengthMm = 600;
    await _save(rig, s);
    expect((rig.store.sectionOf('safety')! as Map)['first_flip_confirmed'], isFalse);
    s.draft.safety.resumeDelayMin = 25;
    await _save(rig, s);
    expect(rig.landed, ['optics', 'safety']);
  });

  test('a value the rig refuses says so and stays in the edit', () async {
    final rig = EditRig()
      ..refuse['/api/v1/profile/site'] = (400, 'Latitude is out of range.');
    final s = await _open(rig);
    s.draft.siteName = 'Valley';
    await expectLater(_save(rig, s), _stops(ProfileEditProblem.refused));
    expect(s.plan().changed.keys, [ProfileSection.site]);
  });

  test('what the wizard cannot show stays as the rig has it', () async {
    final rig = EditRig();
    final site = {
      ...rig.store.sectionOf('site')! as Map,
      'elevation_m': 112.4,
      'from_a_newer_rig': 'kept',
    };
    final guider = {
      ...rig.store.sectionOf('phd2')! as Map,
      'dec_minimum_move': null,
    };
    rig.store
      ..daemonWrote('site', site)
      ..daemonWrote('phd2', guider);
    final s = await _open(rig);
    s.draft
      ..siteName = 'Valley'
      ..guider.ditherMainPx = 6;
    await _save(rig, s);
    expect(rig.store.sectionOf('site'), {...site, 'site_name': 'Valley'});
    expect(rig.store.sectionOf('phd2'), {...guider, 'dither_main_px': 6.0});
  });

  for (final confirmed in [true, false]) {
    test('a flip changed after the optics answer was lost lands too '
        '(first flip confirmed: $confirmed)', () async {
      final rig = EditRig({
        ...filledProfile(),
        'safety': {
          ...rigDefaults['safety']!,
          'first_flip_confirmed': confirmed,
        },
      });
      final s = await _open(rig);
      s.draft.telescope.focalLengthMm = 600;
      rig.lost.add('/api/v1/profile/optics');
      await expectLater(_save(rig, s), _stops(ProfileEditProblem.noAnswer));
      s.draft.mount.meridianFlip = MeridianFlipBehavior.never;
      await _save(rig, s);
      expect(rig.landed, ['optics', 'safety']);
      expect(
        (rig.store.sectionOf('safety')! as Map)['meridian_flip_auto'],
        isFalse,
      );
      expect(s.plan().isEmpty, isTrue);
    });
  }

  test('the minimum moves the rig sets for new guide optics are not an edit', () async {
    final rig = EditRig()..guideOpticsSetMinimumMove = true;
    final s = await _open(rig);
    s.draft.guider.guideFocalLengthMm = 200;
    await _save(rig, s);
    expect((rig.store.sectionOf('phd2')! as Map)['minimum_move'], 0.33);
    expect(s.plan().isEmpty, isTrue);
  });

  test('a guider write the rig added its minimum moves to is ours when its '
      'answer was lost', () async {
    final rig = EditRig()..guideOpticsSetMinimumMove = true;
    final s = await _open(rig);
    s.draft.guider.guideFocalLengthMm = 200;
    rig.lost.add('/api/v1/profile/phd2');
    await expectLater(_save(rig, s), _stops(ProfileEditProblem.noAnswer));
    await _save(rig, s);
    expect(rig.landed, ['phd2']);
    expect(s.guiderToTell, isTrue);
    expect((rig.store.sectionOf('phd2')! as Map)['dec_minimum_move'], 0.44);
    expect(s.plan().isEmpty, isTrue);
  });

  test('a write whose answer was lost and that is taken back is written '
      'back', () async {
    final rig = EditRig();
    final s = await _open(rig);
    expect(s.unfinished, isFalse);
    s.draft.siteName = 'Valley';
    rig.lost.add('/api/v1/profile/site');
    await expectLater(_save(rig, s), _stops(ProfileEditProblem.noAnswer));
    s.draft.siteName = 'Hill';
    expect(s.plan().isEmpty, isTrue);
    expect(s.unfinished, isTrue, reason: 'the rig may hold Valley');
    await _save(rig, s);
    expect(rig.landed, ['site', 'site']);
    expect((rig.store.sectionOf('site')! as Map)['site_name'], 'Hill');
  });

  test('a Save that stopped halfway is unfinished until one goes through', () async {
    final rig = EditRig()..refuse['/api/v1/profile/optics'] = (400, 'No.');
    final s = await _open(rig);
    s.draft
      ..siteName = 'Valley'
      ..telescope.focalLengthMm = 600;
    await expectLater(
      _save(rig, s),
      _stops(ProfileEditProblem.refused, savedSome: true),
    );
    s.draft.telescope.focalLengthMm = 571.5;
    expect(s.plan().isEmpty, isTrue);
    expect(s.unfinished, isTrue);
  });

  group('the name', () {
    test('whose answer was lost is not sent again', () async {
      final rig = EditRig();
      final s = await _open(rig);
      s.draft.profileName = 'Garden';
      rig.lost.add('/api/v1/profiles/p1');
      await expectLater(_save(rig, s), _stops(ProfileEditProblem.noAnswer));
      expect(s.unfinished, isTrue);
      await _save(rig, s);
      expect(rig.told, ['PUT /api/v1/profiles/p1']);
      expect(s.profileName, 'Garden');
    });

    test('whose answer was lost and that is taken back is put back', () async {
      final rig = EditRig();
      final s = await _open(rig);
      s.draft.profileName = 'Garden';
      rig.lost.add('/api/v1/profiles/p1');
      await expectLater(_save(rig, s), _stops(ProfileEditProblem.noAnswer));
      s.draft.profileName = 'Backyard';
      await _save(rig, s);
      expect(rig.names['p1'], 'Backyard');
      expect(s.profileName, 'Backyard');
    });

    test('changed here and on another device is not written over', () async {
      final rig = EditRig();
      final s = await _open(rig);
      s.draft
        ..profileName = 'Garden'
        ..siteName = 'Valley';
      rig.names['p1'] = 'Elsewhere';
      await expectLater(_save(rig, s), _stops(ProfileEditProblem.changedElsewhere));
      expect(rig.told, isEmpty);
    });

    test('changed on another device only is kept', () async {
      final rig = EditRig();
      final s = await _open(rig);
      s.draft.siteName = 'Valley';
      rig.names['p1'] = 'Elsewhere';
      await _save(rig, s);
      expect(rig.told, ['PUT /api/v1/profile/site']);
      expect(s.profileName, 'Elsewhere');
      expect(s.draft.profileName, 'Elsewhere');
      expect(s.plan().isEmpty, isTrue);
    });
  });

  group('a device with the same id', () {
    test('at another address is connected anew', () async {
      final s = await _open(EditRig());
      s.pick(
        EquipmentDeviceType.mount,
        _device('telescope', 'mount', ip: '10.0.0.77'),
      );
      expect(s.plan().gear.connect.single.ipAddress, '10.0.0.77');
      expect(s.plan().gear.forget, isEmpty);
      s.pick(EquipmentDeviceType.mount, _device('telescope', 'mount'));
      expect(s.plan().isEmpty, isTrue);
    });

    test('at another address is a new address for a switch too', () async {
      final s = await _open(EditRig());
      s.pick(
        EquipmentDeviceType.switchDevice,
        _device('switch', 'power', ip: '10.0.0.77'),
      );
      expect(s.plan().gear.connect.single.ipAddress, '10.0.0.77');
      expect(s.plan().gear.removeSwitches, isEmpty);
      expect(s.draft.equipment.switchDeviceIds, ['power', 'dew']);
    });
  });
}
