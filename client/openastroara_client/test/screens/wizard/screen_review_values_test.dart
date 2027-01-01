import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/profile_draft.dart';
import 'package:openastroara/screens/wizard/screens/screen_data_and_review.dart';
import 'package:openastroara/screens/wizard/wizard_save.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/sky_atlas/data_manager_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart'
    show clockProvider;
import 'package:openastroara/state/wizard_state.dart';

import '../../support/fake_section_rig.dart';
import '../../support/review_page.dart';

/// A rig at the HTTP level that can hold its answers back.
class _Rig extends FakeSectionRig {
  _Rig([
    Map<String, Map<String, Object?>> changes = const {},
    bool withoutRigSetup = false,
  ]) : super({
         for (final s in {...rigDefaults, 'storage': rigStorage}.entries)
           if (!withoutRigSetup || s.key != 'rig-setup')
             s.key: {...s.value, ...?changes[s.key]},
       });

  Completer<void>? hold;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await hold?.future;
    return super.fetch(options, requestStream, cancelFuture);
  }
}

const _here = {'latitude_deg': 41.5, 'longitude_deg': -74.25};

Future<ProviderContainer> _pump(
  WidgetTester tester,
  _Rig? rig, {
  void Function(ProfileDraft)? seed,
  Locale locale = const Locale('en'),
  Size size = const Size(1000, 4000),
  double text = 1,
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final api = rig?.api();
  final container = ProviderContainer(
    overrides: [
      dataManagerApiProvider.overrideWithValue(null),
      profileApiProvider.overrideWithValue(api),
      clockProvider.overrideWithValue(() => DateTime(2026, 12, 22, 23, 4, 5)),
    ],
  );
  addTearDown(container.dispose);
  seed?.call(container.read(wizardControllerProvider).draft);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationsDelegates,
        home: const Scaffold(body: ScreenReview()),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return container;
}

/// Every choice the draft can hold that a mapper writes, none at a default.
void _chooseEverything(ProfileDraft d) {
  d
    ..profileName = ' Remote '
    ..siteName = ' Hilltop '
    ..latitudeDeg = 12.5
    ..longitudeDeg = 34.25
    ..altitudeMeters = 900
    ..timezone = 'Europe/Paris';
  d.telescope
    ..focalLengthMm = 800
    ..apertureMm = 200
    ..reducerFactor = 0.63;
  d.camera
    ..pixelSizeMicrons = 3.76
    ..coolingTargetC = -15
    ..warmupMode = CoolerWarmupMode.ramp
    ..defaultGain = 56
    ..defaultOffset = 21
    ..defaultBin = 2
    ..readNoiseE = 1.4
    ..qePeakPct = 91;
  d.equipment
    ..filterWheelDeviceId = 'fw'
    ..focuserDeviceId = 'foc'
    ..rotatorDeviceId = 'rot';
  d.filterWheel.filters.addAll([
    FilterDef()..name = 'Ha 6nm',
    FilterDef()..name = 'ha 6NM',
    FilterDef()..name = 'OIII',
  ]);
  d.focuser
    ..stepSizeMicrons = 4
    ..backlashInSteps = 120
    ..backlashOutSteps = 1;
  d.plateSolve
    ..astapBinaryPath = '/home/me/astap'
    ..starDatabasePath = '/mnt/stars'
    ..searchRadiusDeg = 12
    ..downsampleFactor = 2;
  d.autofocus
    ..exposureSeconds = 8
    ..steps = 4
    ..runAfterFilterChange = false;
  d.fileSaving
    ..saveDirectory = '/mnt/usb'
    ..format = ImageFormat.xisf
    ..compress = false
    ..filenameTemplate = '{night}/{filter}_{n}';
  d.imagingDefaults
    ..exposure = const Duration(minutes: 3)
    ..frameType = FrameType.dark;
  d.safety
    ..onUnsafe = UnsafeConditionAction.pauseAndPark
    ..autoResumeWhenSafe = true
    ..resumeDelayMin = 25;
  d.site
    ..hardMinAltitudeDeg = 33
    ..twilight = TwilightOption.nautical;
  d
    ..alpacaBridgeAddress = 'bridge:6801'
    ..mount.meridianFlip = MeridianFlipBehavior.never
    ..mount.settleTimeAfterSlew = Duration.zero;
  d.rotator
    ..minAngleDeg = 350
    ..maxAngleDeg = 10;
}

const _chosen = {
  'Profile basics': {
    'Name': 'Remote',
    'Site name': 'Hilltop',
    'Latitude': '12.5°',
    'Longitude': '34.25°',
    'Altitude': '900 m',
    'Time zone': 'Europe/Paris',
  },
  'Telescope': {
    'Focal length': '800 mm',
    'Aperture': '200 mm',
    'Reducer / Barlow': '0.63× → 504 mm',
    'Focal ratio': 'f/2.5',
  },
  'Camera': {
    'Cooling target': '-15 °C',
    'Warm up at the end': 'Yes',
    'Gain': '56',
    'Offset': '21',
    'Binning': '2×2',
    'Pixel size': '3.76 µm',
    'Read noise': '1.4 e⁻',
    'Peak QE': '91 %',
  },
  'Filter wheel': {'Filters': 'Ha 6nm, OIII'},
  'Focuser': {
    'Step size': '4 µm',
    'Backlash inward': '120 steps',
    'Backlash outward': '1 step',
  },
  'Plate solving': {
    'Solver': '/home/me/astap',
    'Star database': '/mnt/stars',
    'Search radius': '12°',
    'Downsample': '2×',
  },
  'File saving': {
    'Folder': '/mnt/usb',
    'Format': 'XISF',
    'Compression': 'Off',
    'File names': 'For example: 2026-12-22 / L_0042.xisf',
  },
  'Imaging defaults': {'Exposure': '3 min', 'Frame type': 'Dark'},
  'Connection': {'AlpacaBridge': 'bridge:6801'},
  'Mount': {
    'Meridian flip': 'Never. The mount tracks past the meridian',
    'Settle time': 'No wait',
  },
  'Rotator': {'Range': '350° – 10°'},
  'Safety': {
    'When it turns unsafe': 'Pause the plan, park and close the dome',
    'When it is safe again': 'Carry on after 25 min; with a dome, only if it is open',
  },
  'Site preferences': {
    'Lowest target altitude': '33°',
    'Dark enough at': 'Nautical twilight (sun 12° below the horizon)',
  },
};

const _held = {
  'slew_settle_seconds': 9,
  'rotator_min_angle_deg': -170.5,
  'rotator_max_angle_deg': 170.0,
  'alpaca_bridge_address': 'bridge.lan:6801',
};

void main() {
  final notSet = find.textContaining('Not set');

  testWidgets('each section shows the values the rig really uses', (
    tester,
  ) async {
    await _pump(tester, _Rig({'site': _here}));
    final page = readReview(tester);
    expect(page['Plate solving'], {
      'Solver': 'Built in',
      'Star database': 'Standard folder on the rig',
      'Search radius': '30°',
      'Downsample': 'Automatic',
    });
    expect(page['Autofocus'], {
      'Exposure': '5 s',
      'Steps': '7 on each side of focus',
      'Step size': 'Automatic',
    });
    expect(page['File saving'], {
      'Folder': '/media/openastroara',
      'Format': 'FITS',
      'Compression': 'Not compressed (FITS files never are)',
      'File names':
          'For example: M 31 / 2026-12-22 / Light / '
          '2026-12-22_23-04-05_L_180s.fits',
    });
    expect(page['Imaging defaults'], {'Exposure': '5 s', 'Frame type': 'Light'});
    expect(page['Safety'], {
      'When it turns unsafe': 'Pause the plan, park and close the dome',
      'When it is safe again': 'Carry on after 10 min; with a dome, only if it is open',
    });
    expect(page['Site preferences'], {
      'Lowest target altitude': '20°',
      'Dark enough at': 'Astronomical twilight (sun 18° below the horizon)',
    });
    expect(page['Profile basics'], {
      'Name': 'Untitled profile',
      'Site name': 'Backyard',
      'Latitude': '41.5°',
      'Longitude': '-74.25°',
      'Altitude': '0 m',
      'Time zone': 'UTC',
    });
    expect(page['Telescope'], {
      'Focal length': 'Not known yet',
      'Aperture': 'Not known yet',
      'Reducer / Barlow': 'None',
    });
    expect(page['Camera'], {
      'Cooling target': '-10 °C',
      'Warm up at the end': 'No',
      'Gain': '100',
      'Offset': '50',
      'Binning': '1×1',
      'Pixel size': 'Not known yet',
    });
    expect(page['Focuser'], {
      'Backlash inward': 'None',
      'Backlash outward': 'None',
    });
    expect(notSet, findsNothing);
    expect(find.textContaining("Ara's default"), findsNothing);
  });

  testWidgets('a rig with its own settings shows those', (tester) async {
    await _pump(
      tester,
      _Rig({
        'site': {
          ..._here,
          'use_custom_horizon': true,
          'twilight_definition': 'civil',
        },
        'optics': {'telescope_name': 'Old refractor'},
        'plate-solve': {
          'path_or_endpoint': '/usr/local/bin/astap_cli',
          'index_download_path': '/mnt/stars',
          'downsample_factor': 4,
        },
        'autofocus': {'step_size_auto': false, 'step_size': 35},
        'safety': {'on_unsafe': 'pause_and_park', 'auto_resume_when_safe': false},
        'filter-set': {
          'filters': [
            {'name': 'Ha', 'kind': 'ha', 'bandwidth_nm': 7},
          ],
        },
        'storage': {'save_directory': '', 'filename_template': ''},
        'custom-horizon': {
          'points': [
            {'azimuth_deg': 0, 'altitude_deg': 15},
          ],
        },
      }),
      seed: (d) => d.equipment.filterWheelDeviceId = 'fw',
    );
    final page = readReview(tester);
    expect(page['Plate solving'], {
      'Solver': '/usr/local/bin/astap_cli',
      'Star database': '/mnt/stars',
      'Search radius': '30°',
      'Downsample': '4×',
    });
    expect(page['Autofocus']!['Step size'], '35 steps');
    expect(page['Safety']!['When it is safe again'], 'Stay paused until you resume');
    expect(page['Site preferences'], {
      'Lowest target altitude': 'Your measured horizon',
      'Dark enough at': 'Civil twilight (sun 6° below the horizon)',
    });
    expect(page['Telescope']!['Name'], 'Old refractor');
    expect(page['Filter wheel'], {'Filters': 'Ha'});
    expect(page['File saving'], containsPair('Folder', 'Chosen by Ara'));
    expect(page['File saving'], containsPair('File names', 'Chosen by Ara'));
  });

  testWidgets('another solver shows its name, a blank path is the built-in one', (
    tester,
  ) async {
    await _pump(
      tester,
      _Rig({
        'plate-solve': {
          'engine': 'astrometry_net',
          'path_or_endpoint': 'https://nova.astrometry.net',
          'index_download_path': '',
        },
      }),
    );
    expect(readReview(tester)['Plate solving'], {
      'Solver': 'astrometry.net',
      'Star database': 'Standard folder on the rig',
      'Search radius': '30°',
      'Downsample': 'Automatic',
    });

    await tester.pumpWidget(const SizedBox());
    await _pump(
      tester,
      _Rig({
        'plate-solve': {'path_or_endpoint': ''},
      }),
    );
    expect(readReview(tester)['Plate solving']!['Solver'], 'Built in');
  });

  testWidgets('what the user chose wins over the rig', (tester) async {
    await _pump(tester, _Rig(), seed: _chooseEverything);
    final page = readReview(tester);
    for (final MapEntry(key: title, value: rows) in _chosen.entries) {
      expect(page[title], rows, reason: title);
    }
    expect(page['Autofocus'], {
      'Exposure': '8 s',
      'Steps': '4 on each side of focus',
      'Step size': 'Automatic',
    });
  });

  for (final (title, choose) in [
    ('with every choice made', _chooseEverything),
    ('with nothing chosen', (ProfileDraft d) {}),
    (
      'with the old paths reset and the step size worked out',
      (ProfileDraft d) {
        d.telescope
          ..focalLengthMm = 714
          ..apertureMm = 102;
        d.focuser.stepSizeMicrons = 4;
        d.clearedFields.addAll([
          ClearableField.astapBinaryPath,
          ClearableField.starDatabasePath,
          ClearableField.saveDirectory,
          ClearableField.filenameTemplate,
        ]);
      },
    ),
  ]) {
    testWidgets('the page says what Save then writes, $title', (tester) async {
      final rig = _Rig({
        'site': _here,
        'optics': {'focal_length_mm': 500, 'reducer_factor': 0.8},
        'autofocus': {'step_size_auto': false},
        'plate-solve': {
          'path_or_endpoint': '/old/astap',
          'index_download_path': '/old/stars',
        },
        'storage': {'save_directory': '/old/frames', 'file_format': 'xisf'},
        'filter-set': {
          'filters': [
            {'name': 'Ha', 'kind': 'ha', 'bandwidth_nm': 7},
          ],
        },
        'camera-electronics': {
          'read_noise_e': 3.1,
          'quantum_efficiency_peak': 0.8,
        },
        'imaging-defaults': {'warmup_at_session_end': true},
        'safety': {
          'meridian_flip_auto': false,
          'stop_before_meridian_min': 12,
        },
        'rig-setup': _held,
      });
      void seed(ProfileDraft d) {
        choose(d);
        d.savedProfileId = 'p'; // the profile is there: Save writes sections
      }

      final container = await _pump(tester, rig, seed: seed);
      final before = readReview(tester);

      final draft = container.read(wizardControllerProvider).draft;
      await tester.runAsync(() => saveWizardProfile(rig.api(), draft));
      expect(rig.puts.map((p) => p.section), containsAll(['site', 'storage']));

      // The saved copy alone, with no choices on top: what is on the rig now.
      // (Warmup has no "not chosen", and hidden sections need their device.)
      await tester.pumpWidget(const SizedBox());
      await _pump(
        tester,
        rig,
        seed: (d) {
          d.camera.warmupMode = draft.camera.warmupMode;
          d.equipment
            ..filterWheelDeviceId = draft.equipment.filterWheelDeviceId
            ..focuserDeviceId = draft.equipment.focuserDeviceId
            ..rotatorDeviceId = draft.equipment.rotatorDeviceId;
        },
      );
      final after = readReview(tester);
      for (final page in [before, after]) {
        // Named and measured by the user and the devices, not by a section.
        page['Profile basics']!.remove('Name');
        page['Focuser']!.remove('Step size');
      }
      expect(before, after);
    });
  }

  testWidgets('with no rig, the choices show and the rest is Ara\'s default', (
    tester,
  ) async {
    await _pump(tester, null, seed: _chooseEverything);
    final page = readReview(tester);
    for (final MapEntry(key: title, value: rows) in _chosen.entries) {
      expect(page[title], rows, reason: title);
    }
    // The rig alone knows whether a step size counts.
    expect(page['Autofocus']!['Step size'], "Ara's default");

    await tester.pumpWidget(const SizedBox());
    await _pump(
      tester,
      null,
      seed: (d) => d
        ..latitudeDeg = 41.5
        ..longitudeDeg = -74.25,
    );
    final untouched = readReview(tester);
    for (final title in [
      'Telescope', // so the reducer is not guessed to be none
      'Focuser',
      'Plate solving',
      'Autofocus',
      'File saving',
      'Imaging defaults',
      'Safety',
      'Site preferences',
      'Mount',
    ]) {
      expect(untouched[title]!.values.toSet(), {"Ara's default"}, reason: title);
    }
    // The one choice that is always made: Save writes it.
    expect(untouched['Camera']!.remove('Warm up at the end'), 'No');
    expect(untouched['Camera']!.values.toSet(), {"Ara's default"});
    expect(notSet, findsNothing);
    expect(find.textContaining('No rig is connected'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('a failed read says so, shows no guess and can be tried again', (
    tester,
  ) async {
    final rig = _Rig({'site': _here})..failGet.add('storage');
    final container = await _pump(
      tester,
      rig,
      seed: (d) => d.camera.defaultGain = 56,
    );
    // It keeps to one try: no reading behind the page's back.
    await tester.pump(const Duration(minutes: 1));
    expect(find.textContaining("couldn't read your rig"), findsOneWidget);
    var page = readReview(tester);
    expect(page['Camera'], containsPair('Gain', '56'));
    expect(page['Camera'], containsPair('Offset', "Ara's default"));
    expect(page['Plate solving']!.values.toSet(), {"Ara's default"});
    expect(notSet, findsNothing);
    expect(
      container.read(wizardStepValidProvider),
      isTrue,
      reason: 'Save stays open',
    );

    rig.failGet.clear();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.textContaining("couldn't read your rig"), findsNothing);
    page = readReview(tester);
    expect(page['Camera'], containsPair('Offset', '50'));
    expect(page['File saving'], containsPair('Folder', '/media/openastroara'));
  });

  testWidgets('while the rig is read, only the choices show', (tester) async {
    final rig = _Rig()..hold = Completer<void>();
    await _pump(
      tester,
      rig,
      seed: (d) => d.camera.defaultGain = 56,
      settle: false,
    );
    await tester.pump();
    final page = readReview(tester);
    expect(page['Camera'], containsPair('Gain', '56'));
    expect(page['Camera'], containsPair('Offset', '…'));
    expect(page['Profile basics'], containsPair('Latitude', '…'));
    expect(find.text("Ara's default"), findsNothing);
    expect(notSet, findsNothing);
    for (final t in tester.widgetList<Text>(find.text('…'))) {
      expect(t.semanticsLabel, 'Loading these settings from your rig…');
    }
    rig.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('…'), findsNothing);
  });

  testWidgets('each visit reads the rig again', (tester) async {
    final rig = _Rig({'site': _here});
    final container = await _pump(tester, rig);
    expect(readReview(tester)['Camera']!['Gain'], '100');
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SizedBox()),
    );
    await tester.pump();
    rig.daemonWrote('imaging-defaults', {
      ...rigDefaults['imaging-defaults']!,
      'gain': 7,
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ScreenReview())),
      ),
    );
    await tester.pumpAndSettle();
    expect(readReview(tester)['Camera']!['Gain'], '7');
  });

  for (final (title, seed, said) in [
    ('found', (ProfileDraft d) => d.alpacaBridgeFound = true, 'Found automatically'),
    ('not found', (ProfileDraft d) {}, 'Ara will look for it when it connects'),
    (
      'typed',
      (ProfileDraft d) => d
        ..alpacaBridgeFound = true
        ..alpacaBridgeAddress = '192.168.1.50:11111',
      '192.168.1.50:11111',
    ),
  ]) {
    testWidgets('AlpacaBridge $title', (tester) async {
      await _pump(tester, _Rig(), seed: seed);
      expect(readReview(tester)['Connection'], {'AlpacaBridge': said});
    });
  }

  testWidgets('compression counts for XISF only', (tester) async {
    for (final (format, compression, said) in [
      ('fits', 'zstd', 'Not compressed (FITS files never are)'),
      ('fits', 'off', 'Not compressed (FITS files never are)'),
      ('xisf', 'zstd', 'On, without quality loss'),
      ('xisf', 'off', 'Off'),
    ]) {
      await _pump(
        tester,
        _Rig({
          'storage': {'file_format': format, 'compression': compression},
        }),
      );
      final rows = readReview(tester)['File saving']!;
      expect(rows['Compression'], said, reason: '$format, $compression');
      expect(rows['File names'], endsWith('.$format'));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('what has nothing to say is left out', (tester) async {
    await _pump(tester, _Rig());
    var page = readReview(tester);
    expect(page.keys, isNot(contains('Rotator')));
    expect(page.keys, isNot(contains('Filter wheel')));
    expect(page['Mount'], {
      'Meridian flip': 'Auto',
      'Settle time': 'Chosen by Ara (5 s)',
    });
    expect(page['Focuser']!.keys, ['Backlash inward', 'Backlash outward']);

    await tester.pumpWidget(const SizedBox());
    await _pump(
      tester,
      _Rig(),
      seed: (d) {
        d.equipment
          ..rotatorDeviceId = 'rot'
          ..filterWheelDeviceId = 'fw'
          ..focuserDeviceId = 'foc';
        d.rotator
          ..minAngleDeg = 0 // no maximum: not a range
          ..reverse = false;
        d.mount.settleTimeAfterSlew = const Duration(seconds: 4);
      },
    );
    page = readReview(tester);
    expect(page['Rotator'], {'Range': 'No limits', 'Reversed': 'No'});
    expect(page['Filter wheel'], {'Filters': 'None named yet'});
    expect(page['Mount'], {'Meridian flip': 'Auto', 'Settle time': '4 s'});
    expect(page['Focuser']!['Step size'], 'Not reported by the focuser');

    await tester.pumpWidget(const SizedBox());
    await _pump(tester, _Rig(), seed: (d) => d.equipment.rotatorDeviceId = 'r');
    page = readReview(tester);
    expect(page['Equipment'], {'Assigned': 'Rotator'});
    expect(page['Rotator'], {'Range': 'No limits'});
  });

  testWidgets("the rig's own flip, settle time, rotator limits and bridge show "
      'until the user chooses', (tester) async {
    for (final (safety, said) in [
      ({'meridian_flip_auto': true}, 'Auto'),
      (
        {'meridian_flip_auto': false, 'stop_before_meridian_min': 12},
        'Ara stops the mount 12 min before the meridian and alerts you',
      ),
      (
        {'meridian_flip_auto': false, 'stop_before_meridian_min': null},
        'Never. The mount tracks past the meridian',
      ),
    ]) {
      await _pump(
        tester,
        _Rig({'safety': safety, 'rig-setup': _held}),
        seed: (d) => d.equipment.rotatorDeviceId = 'rot',
      );
      final page = readReview(tester);
      expect(page['Mount'], {'Meridian flip': said, 'Settle time': '9 s'});
      expect(page['Rotator'], {'Range': '-170.5° – 170°'});
      expect(page['Connection'], {'AlpacaBridge': 'bridge.lan:6801'});
      await tester.pumpWidget(const SizedBox());
    }

    await _pump(
      tester,
      _Rig({'rig-setup': _held}),
      seed: (d) {
        d.equipment.rotatorDeviceId = 'rot';
        d.mount.meridianFlip = MeridianFlipBehavior.prompt;
        d.clearedFields.addAll([
          ClearableField.settleTimeAfterSlew,
          ClearableField.rotatorLimits,
          ClearableField.alpacaBridgeAddress,
        ]);
      },
    );
    final page = readReview(tester);
    expect(page['Mount'], {
      'Meridian flip':
          'Ara stops the mount 5 min before the meridian and alerts you',
      'Settle time': 'Chosen by Ara (5 s)',
    });
    expect(page['Rotator'], {'Range': 'No limits'});
    expect(page['Connection'], {
      'AlpacaBridge': 'Ara will look for it when it connects',
    });
  });

  testWidgets('a rig too old for the settle time, the rotator limits and the '
      'bridge address is not said to keep them', (tester) async {
    await _pump(
      tester,
      _Rig(const {}, true),
      seed: (d) {
        d.equipment.rotatorDeviceId = 'rot';
        d
          ..alpacaBridgeAddress = 'bridge'
          ..mount.settleTimeAfterSlew = const Duration(seconds: 4);
      },
    );
    final page = readReview(tester);
    expect(find.textContaining("couldn't read your rig"), findsNothing);
    expect(page['Mount'], {'Meridian flip': 'Auto'});
    expect(page.keys, isNot(contains('Rotator')));
    expect(page['Connection'], {
      'AlpacaBridge': 'Ara will look for it when it connects',
    });
  });

  testWidgets('each answer to unsafe conditions reads as what the rig does', (
    tester,
  ) async {
    for (final (action, said, resumes) in [
      ('pause_and_park', 'Pause the plan, park and close the dome', true),
      ('park_only', 'Park; the plan carries on', false),
      ('abort_and_park', 'Stop the plan and park', false),
      ('ignore', 'Nothing; imaging carries on', false),
    ]) {
      await _pump(tester, _Rig({'safety': {'on_unsafe': action}}));
      expect(readReview(tester)['Safety'], {
        'When it turns unsafe': said,
        if (resumes) 'When it is safe again': 'Carry on after 10 min; with a dome, only if it is open',
      });
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a measured horizon with no points reads as the flat one the '
      'rig then uses', (tester) async {
    await _pump(
      tester,
      _Rig({
        'site': {
          ..._here,
          'use_custom_horizon': true,
          'default_horizon_altitude_deg': 25.0,
        },
      }),
    );
    expect(
      readReview(tester)['Site preferences'],
      containsPair('Lowest target altitude', '25°'),
    );
  });

  testWidgets('the guider address reads as Save writes it', (tester) async {
    for (final (typed, saved, alone) in [
      ('guidebox:5000', 'guidebox:5000', 'guidebox:5000'),
      ('guidebox', 'guidebox:4401', 'guidebox'),
      ('guidebox:44o0', 'guidebox:4401', 'guidebox'),
      (':5000', 'oldhost:5000', ':5000'),
      ('fe80::1', '[fe80::1]:4401', 'fe80::1'),
    ]) {
      for (final (rig, said) in [
        (_Rig({'phd2': {'host': 'oldhost', 'port': 4401}}), saved),
        (null, alone),
      ]) {
        await _pump(tester, rig, seed: (d) => d.guider.hostPort = typed);
        expect(readReview(tester)['OpenAstro Guider'], containsPair('Address', said));
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('a missing location stands out, on the rig and without one', (
    tester,
  ) async {
    for (final rig in [_Rig(), null]) {
      await _pump(tester, rig);
      final basics = readReview(tester)['Profile basics']!;
      expect(basics['Latitude'], 'Not set');
      expect(basics['Longitude'], 'Not set');
      expect(notSet, findsNWidgets(2), reason: 'the location and nothing else');
      expect(find.byIcon(Icons.location_off), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    }
    // Half a place typed: the other half stands out.
    for (final rig in [_Rig(), null]) {
      await _pump(tester, rig, seed: (d) => d.latitudeDeg = 41.5);
      final basics = readReview(tester)['Profile basics']!;
      expect(basics['Latitude'], '41.5°');
      expect(basics['Longitude'], 'Not set');
      await tester.pumpWidget(const SizedBox());
    }
    // Ara has no place of its own to fall back on when the rig cannot be read.
    await _pump(tester, _Rig()..failGet.add('storage'));
    final unread = readReview(tester)['Profile basics']!;
    expect(unread['Latitude'], 'Not known yet');
    expect(unread['Longitude'], 'Not known yet');
    await tester.pumpWidget(const SizedBox());
    // On the equator a longitude is enough to know the place.
    await _pump(
      tester,
      _Rig({
        'site': {'longitude_deg': 30.0},
      }),
    );
    expect(readReview(tester)['Profile basics']!['Latitude'], '0°');
    expect(notSet, findsNothing);
  });

  for (final (locale, title, rows) in const [
    (Locale('en'), 'Autofocus', ['Exposure', 'Steps', 'Step size']),
    (Locale('pt', 'BR'), 'Autofoco', ['Exposição', 'Passos', 'Tamanho do passo']),
  ]) {
    testWidgets('in $locale the autofocus lines are only what a plan acts on (#2466)', (
      tester,
    ) async {
      await _pump(
        tester,
        _Rig(),
        locale: locale,
        seed: (d) => d.autofocus.runAfterFilterChange = true,
      );
      expect(readReview(tester)[title]!.keys, rows);
    });
  }

  testWidgets('the summary is in Portuguese', (tester) async {
    const pt = Locale('pt', 'BR');
    await _pump(
      tester,
      _Rig({'site': _here}),
      locale: pt,
      seed: (d) => d.equipment.focuserDeviceId = 'foc',
    );
    final page = readReview(tester);
    expect(page['Plate solving'], {
      'Solver': 'Já incluído',
      'Banco de estrelas': 'Pasta padrão no setup',
      'Raio de busca': '30°',
      'Redução da imagem': 'Automático',
    });
    expect(page['Conexão'], {
      'AlpacaBridge': 'O Ara vai procurá-lo quando se conectar',
    });
    expect(page['Autofoco']!['Passos'], '7 de cada lado do foco');
    expect(page['Focalizador'], {
      'Tamanho do passo': 'Não informado pelo focalizador',
      'Folga para dentro': 'Nenhuma',
      'Folga para fora': 'Nenhuma',
    });
    expect(find.text('Fase 5 — Pronto'), findsOneWidget);
    expect(find.text('Revisar e salvar'), findsOneWidget);
    expect(find.textContaining('Nenhum setup ao alcance'), findsOneWidget);
    expect(page['Salvamento de arquivos']!['Nomes dos arquivos'],
        startsWith('Por exemplo: M 31 / '));
    // A label that reads the same in English is a word both use.
    const same = {
      'AlpacaBridge', 'Latitude', 'Longitude', 'Altitude', 'Offset', //
      'Binning', 'Solver',
    };
    await tester.pumpWidget(const SizedBox());
    await _pump(
      tester,
      _Rig({'site': _here}),
      seed: (d) => d.equipment.focuserDeviceId = 'foc',
    );
    final english = {for (final s in readReview(tester).values) ...s.keys};
    final portuguese = {for (final s in page.values) ...s.keys};
    expect(portuguese.intersection(english).difference(same), isEmpty);
  });

  for (final width in [320.0, 390.0, 430.0]) {
    for (final text in [1.0, 2.0]) {
      testWidgets('it fits ${width.round()} px at text size $text', (
        tester,
      ) async {
        for (final locale in [const Locale('en'), const Locale('pt', 'BR')]) {
          await _pump(
            tester,
            _Rig(),
            locale: locale,
            size: Size(width, 700),
            text: text,
            seed: (d) {
              _chooseEverything(d);
              d.fileSaving.saveDirectory =
                  '/media/openastroara/a-long-folder-name-without-any-space/2026';
              d.latitudeDeg = d.longitudeDeg = 0;
              d.skippedScreens.addAll([1, 5]);
              d.rotator
                ..minAngleDeg = -170.5
                ..maxAngleDeg = 170.5;
            },
          );
          expect(tester.takeException(), isNull);
          // A folder has the width of the page, not what a label leaves of it.
          final folder = tester.getRect(find.textContaining('/media/open'));
          final page = tester.getRect(find.byType(ScreenReview));
          expect(folder.left, page.left + 24);
          expect(folder.right, lessThanOrEqualTo(page.right - 24));
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  }

  testWidgets('in a wide window the values stand beside their labels', (
    tester,
  ) async {
    await _pump(tester, _Rig());
    final label = tester.getRect(find.text('Search radius'));
    final value = tester.getRect(find.text('30°'));
    expect(value.top, label.top);
    expect(value.left, greaterThan(label.right));
    expect(value.left, tester.getRect(find.text('/media/openastroara')).left);
  });
}
