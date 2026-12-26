import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/profile_draft.dart' show FilterDef;
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/tracking_calibration.dart';
import 'package:openastroara/screens/wizard/screens/screen_equipment_discovery.dart';
import 'package:openastroara/screens/wizard/screens/screen_your_equipment.dart';
import 'package:openastroara/services/camera_geometry_api.dart';
import 'package:openastroara/services/device_facts_source.dart';
import 'package:openastroara/services/equipment_discovery_api.dart';
import 'package:openastroara/services/filter_wheel_names_api.dart';
import 'package:openastroara/services/focuser_props_api.dart';
import 'package:openastroara/services/rotator_props_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/services/telescope_optics_api.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/state/settings/cooling_fan_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart';
import 'package:openastroara/models/switch_device.dart' show CoolingFan, SwitchConnectionState, SwitchDevice;
import 'package:openastroara/state/wizard/equipment_readiness_state.dart';
import 'package:openastroara/state/wizard_state.dart';
import '../../support/fake_section_rig.dart';
import '../../support/settings_values.dart';

const _server = AraServer(hostname: 'h', port: 5555);

class _FakeSavedServerService implements SavedServerService {
  @override
  Future<List<AraServer>> loadAll() async => const [_server];
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {}
}

DiscoveredDevice _device(EquipmentDeviceType type, String id, String name) =>
    DiscoveredDevice(
      uniqueId: id,
      name: name,
      deviceType: type,
      hostName: 'bridge.lan',
      ipAddress: '10.0.0.9',
      ipPort: 11111,
      alpacaDeviceNumber: 0,
      useHttps: false,
    );

/// Discovery fake serving a fixed per-type device list.
class _FakeDiscoveryApi implements EquipmentDiscoveryApi {
  _FakeDiscoveryApi(this.byType);
  final Map<EquipmentDeviceType, List<DiscoveredDevice>> byType;
  @override
  Future<List<DiscoveredDevice>> discover(
    EquipmentDeviceType type, {
    bool forceRefresh = false,
  }) async =>
      byType[type] ?? const [];
  @override
  void close() {}
}

/// Facts fake mirroring the discovery fake's devices.
class _FakeFactsSource implements DeviceFactsSource {
  _FakeFactsSource(this.byType, {this.camera, this.optics, this.mount});
  final Map<EquipmentDeviceType, List<DiscoveredDevice>> byType;
  final CameraGeometry? camera;
  final TelescopeOptics? optics;
  final MountProps? mount;
  TrackingCalibration? tracking;

  @override
  Future<DiscoveredDevice?> resolve(
      EquipmentDeviceType type, String assignedId) async {
    for (final d in byType[type] ?? const <DiscoveredDevice>[]) {
      if (d.uniqueId == assignedId) return d;
    }
    return null;
  }

  @override
  Future<bool> connect(DiscoveredDevice device) async => true;
  @override
  Future<CameraGeometry?> cameraGeometry() async => camera;
  @override
  Future<TelescopeOptics?> telescopeOptics() async => optics;
  @override
  Future<MountProps?> mountProps() async => mount;
  @override
  Future<TrackingCalibration?> trackingCalibration() async => tracking;
  @override
  Future<FilterWheelSlots?> filterWheelSlots() async => null;
  @override
  Future<FocuserProps?> focuserProps() async => null;
  @override
  Future<RotatorProps?> rotatorProps() async => null;
  @override
  void close() {}
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  List<SwitchDevice> switches = const [],
  required Map<EquipmentDeviceType, List<DiscoveredDevice>> byType,
  CameraGeometry? camera,
  TelescopeOptics? optics,
  MountProps? mount,
  OpticsSettings? baseOptics,
  bool fanLoaded = true,
  ProfileApi? profile,
  Locale? locale,
}) async {
  final container = ProviderContainer(
    overrides: [
      if (profile != null)
        profileApiProvider.overrideWithValue(profile),
      if (baseOptics != null)
        profileApiProvider.overrideWithValue(_OpticsOnlyProfileApi(baseOptics)),
      savedServerServiceProvider.overrideWithValue(_FakeSavedServerService()),
      coolingFanProvider.overrideWith(
        fanLoaded ? _NoFan.new : _NotLoadedFan.new,
      ),
      switchListProvider.overrideWith(() => _Switches(switches)),
      equipmentDiscoveryApiFactoryProvider.overrideWithValue(
        (_) => _FakeDiscoveryApi(byType),
      ),
      deviceFactsSourceFactoryProvider.overrideWithValue(
        (_) => _FakeFactsSource(
          byType,
          camera: camera,
          optics: optics,
          mount: mount,
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: locale == null ? null : appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: ScreenYourEquipment()),
    ),
  ));
  // Let the saved-server load, the post-frame prepare, and the parallel reads
  // all land.
  await tester.pumpAndSettle();
  return container;
}

void main() {
  test('a typed filter list keeps a known name with a comma whole', () {
    const known = ['L-eXtreme, 7nm', 'L', 'L-eXtreme, 7nm (old)'];
    for (final (text, names) in [
      ('L, R,G ,, B,', ['L', 'R', 'G', 'B']),
      ('L-eXtreme, 7nm, L', ['L-eXtreme, 7nm', 'L']),
      ('L, l-extreme, 7NM', ['L', 'l-extreme, 7NM']),
      ('L-eXtreme, 7nm (old),Ha', ['L-eXtreme, 7nm (old)', 'Ha']),
      ('L-eXtreme, 7nm new', ['L-eXtreme', '7nm new']),
      (' ', <String>[]),
    ]) {
      expect(filterNamesIn(text, known: known), names, reason: text);
    }
  });

  testWidgets('#1700: with no switch connected the wizard hides the Cooling fan row', (tester) async {
    await _pump(tester, byType: const {});
    expect(find.byKey(const Key('cooling-fan-picker')), findsNothing);
  });

  testWidgets('#1700: the cooling fan not loaded reads as None and writes '
      'nothing to the draft', (tester) async {
    final container = await _pump(
      tester,
      byType: const {},
      fanLoaded: false,
      switches: const [
        SwitchDevice(
          deviceId: 'sw',
          alpacaDeviceNumber: 0,
          name: 'Powerbox',
          connectionState: SwitchConnectionState.connected,
          ports: [],
        ),
      ],
    );
    expect(find.byKey(const Key('cooling-fan-picker')), findsOneWidget);
    expect(find.text('None'), findsWidgets);
    expect(container.read(wizardControllerProvider).draft.coolingFan, isNull);
  });

  testWidgets('#1700: the wizard offers the Cooling fan choice and keeps it in the draft', (tester) async {
    final container = await _pump(tester, byType: const {}, switches: const [
      SwitchDevice(
        deviceId: 'sw',
        alpacaDeviceNumber: 0,
        name: 'Powerbox',
        connectionState: SwitchConnectionState.connected,
        ports: [],
      ),
    ]);
    expect(find.byKey(const Key('cooling-fan-picker')), findsOneWidget);
    expect(container.read(wizardControllerProvider).draft.coolingFan, isNull,
        reason: 'untouched: Save keeps the base profile choice');
  });

  testWidgets(
      'a single discovered device auto-assigns, verifies, and writes its '
      'facts into the draft', (tester) async {
    final byType = {
      EquipmentDeviceType.camera: [
        _device(EquipmentDeviceType.camera, 'cam-1', 'ZWO ASI2600MM Pro'),
      ],
    };
    final container = await _pump(tester,
        byType: byType,
        camera: const CameraGeometry(
            sensorWidthPx: 6248,
            sensorHeightPx: 4176,
            pixelSizeUm: 3.76,
            maxBin: 4));

    // Card shows the REAL device name + read facts, no typing anywhere.
    expect(find.text('ZWO ASI2600MM Pro'), findsOneWidget);
    expect(find.text('Pixel size: 3.76 µm'), findsOneWidget);
    expect(find.text('Sensor: 6248×4176'), findsOneWidget);

    final draft = container.read(wizardControllerProvider).draft;
    expect(draft.equipment.cameraDeviceId, 'cam-1');
    expect(draft.camera.pixelSizeMicrons, 3.76);
    expect(draft.equipmentAutoAssigned, isTrue);
  });

  testWidgets('two cameras never auto-assign — ambiguity is a question',
      (tester) async {
    final byType = {
      EquipmentDeviceType.camera: [
        _device(EquipmentDeviceType.camera, 'cam-1', 'Main'),
        _device(EquipmentDeviceType.camera, 'cam-2', 'Guide'),
      ],
    };
    final container = await _pump(tester, byType: byType);

    final draft = container.read(wizardControllerProvider).draft;
    expect(draft.equipment.cameraDeviceId, isNull);
    expect(find.text('Camera — none'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Choose'), findsWidgets);
  });

  testWidgets(
      'a mount that reports no optics goes amber with the AlpacaBridge deep '
      'link, Recheck, and the manual fallback field in Details',
      (tester) async {
    final byType = {
      EquipmentDeviceType.mount: [
        _device(EquipmentDeviceType.mount, 'mnt-1', 'iOptron CEM70'),
      ],
    };
    await _pump(tester, byType: byType, mount: const MountProps());

    expect(find.textContaining('Focal length — '), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Open in AlpacaBridge'),
        findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Recheck'), findsOneWidget);

    // The escape hatch for non-reporting gear lives in the Details
    // disclosure, visually secondary.
    await tester.ensureVisible(find.text('Details').first);
    await tester.tap(find.text('Details').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Focal length (mm) — manual fallback'),
        findsOneWidget);
  });

  /// The page with a camera and a mount that report nothing, Details open.
  Future<ProviderContainer> pumpDetails(WidgetTester tester, {Locale? locale}) async {
    tester.view.physicalSize = const Size(1000, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = await _pump(
      tester,
      byType: {
        EquipmentDeviceType.camera: [
          _device(EquipmentDeviceType.camera, 'cam-1', 'Camera'),
        ],
        EquipmentDeviceType.mount: [
          _device(EquipmentDeviceType.mount, 'mnt-1', 'Mount'),
        ],
      },
      mount: const MountProps(),
      locale: locale,
    );
    for (final (i, _) in find.byType(ExpansionTile).evaluate().indexed) {
      await tester.tap(find.byType(ExpansionTile).at(i));
      await tester.pumpAndSettle();
    }
    return container;
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(ValueKey('details-$key')), text);
    await tester.pumpAndSettle();
  }

  String shown(WidgetTester tester, String key) => tester
      .widget<EditableText>(
        find.descendant(
          of: find.byKey(ValueKey('details-$key')),
          matching: find.byType(EditableText),
        ),
      )
      .controller
      .text;

  for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
    testWidgets('$locale: a wizard field takes a decimal comma', (tester) async {
      final container = await pumpDetails(tester, locale: locale);
      final draft = container.read(wizardControllerProvider).draft;
      await type(tester, 'camera-pixel-size', '3,76');
      expect(draft.camera.pixelSizeMicrons, 3.76);
      expect(shown(tester, 'camera-pixel-size'), '3,76');
      await type(tester, 'camera-cooling', '-7,5');
      expect(draft.camera.coolingTargetC, -7.5);
      await type(tester, 'mount-reducer', '0,63');
      expect(draft.telescope.reducerFactor, 0.63);
      // In English that is a thousand, as it was.
      await type(tester, 'mount-fl', '1,000');
      expect(
        draft.telescope.focalLengthMm,
        locale.languageCode == 'en' ? 1000 : 1,
      );
    });
  }

  testWidgets('a wizard field says when its text is no number, and joins no digits', (
    tester,
  ) async {
    final container = await pumpDetails(tester);
    final draft = container.read(wizardControllerProvider).draft;
    await type(tester, 'camera-pixel-size', '3,7,6');
    expect(find.text('Enter a number.'), findsOneWidget);
    await type(tester, 'camera-pixel-size', '3,7');
    expect(find.text('Enter a number.'), findsNothing);
    for (final text in ['1,5', '1.5']) {
      await type(tester, 'camera-gain', text);
      expect(shown(tester, 'camera-gain'), text);
      expect(draft.camera.defaultGain, isNull, reason: text);
      expect(find.text('Enter a whole number.'), findsOneWidget);
    }
    await type(tester, 'camera-gain', '1,000');
    expect(draft.camera.defaultGain, 1000);
    expect(find.text('Enter a whole number.'), findsNothing);
  });

  testWidgets('an untouched reducer field is seeded from the cloned profile, and blank means an explicit 1× (§36.10)',
      (tester) async {
    // New wizard profiles clone the active profile: with a 0.8× reducer there,
    // an untouched field must show 0.8× (and Save keeps 0.8), never 1×.
    final byType = {
      EquipmentDeviceType.mount: [
        _device(EquipmentDeviceType.mount, 'mnt-1', 'iOptron CEM70'),
      ],
    };
    final container = await _pump(tester, byType: byType, mount: const MountProps(),
        baseOptics: const TestOpticsSettings(reducerFactor: 0.8));
    final draft = container.read(wizardControllerProvider).draft;
    draft.telescope.focalLengthMm = 2032;
    expect(draft.telescope.reducerFactor, 0.8,
        reason: 'seeded on entry, before Details is ever opened, so the review row and Save agree');
    await tester.ensureVisible(find.text('Details').first);
    await tester.tap(find.text('Details').first);
    await tester.pumpAndSettle();

    expect(draft.telescope.reducerFactor, 0.8, reason: 'seeded from the base profile');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('details-mount-reducer'))).controller!.text, '0.8');
    expect(find.textContaining('1626 mm'), findsOneWidget, reason: '2032 × 0.8, what Save will write');

    // Clearing the field means "no reducer": an explicit 1×, not "keep 0.8".
    await tester.enterText(find.byKey(const ValueKey('details-mount-reducer')), '');
    await tester.pumpAndSettle();
    expect(draft.telescope.reducerFactor, 1.0);
    expect(find.textContaining('2032 mm'), findsOneWidget);
  });

  testWidgets('the reducer field and its quick picks write the draft and show the effective focal length (§36.10)',
      (tester) async {
    final byType = {
      EquipmentDeviceType.mount: [
        _device(EquipmentDeviceType.mount, 'mnt-1', 'iOptron CEM70'),
      ],
    };
    final container = await _pump(tester, byType: byType, mount: const MountProps());
    final draft = container.read(wizardControllerProvider).draft;
    draft.telescope.focalLengthMm = 2032;
    await tester.ensureVisible(find.text('Details').first);
    await tester.tap(find.text('Details').first);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const ValueKey('details-mount-reducer-0.63')));
    await tester.tap(find.byKey(const ValueKey('details-mount-reducer-0.63')));
    await tester.pumpAndSettle();
    expect(draft.telescope.reducerFactor, 0.63);
    expect(find.textContaining('1280 mm'), findsOneWidget, reason: '2032 × 0.63 effective focal length');

    // Any factor, not just the chips: a 2× Barlow.
    await tester.enterText(find.byKey(const ValueKey('details-mount-reducer')), '2');
    await tester.pumpAndSettle();
    expect(draft.telescope.reducerFactor, 2);
    expect(find.textContaining('4064 mm'), findsOneWidget);

    // Out of range is refused, says so, and leaves the last good value.
    await tester.enterText(find.byKey(const ValueKey('details-mount-reducer')), '9');
    await tester.pumpAndSettle();
    expect(draft.telescope.reducerFactor, 2);
    expect(find.textContaining('between 0.1 and 5×'), findsOneWidget);
  });

  // #1298: discovery always lists the daemon's manual filter wheel, so it
  // must not count toward the one-device auto-assign or be assigned by itself.
  final manualWheel = _device(EquipmentDeviceType.filterWheel,
      DiscoveredDevice.manualFilterWheelId, 'Manual filter wheel');

  testWidgets(
      'one Alpaca filter wheel still auto-assigns beside the manual wheel',
      (tester) async {
    final byType = {
      EquipmentDeviceType.filterWheel: [
        _device(EquipmentDeviceType.filterWheel, 'fw-1', 'ZWO EFW'),
        manualWheel,
      ],
    };
    final container = await _pump(tester, byType: byType);

    final draft = container.read(wizardControllerProvider).draft;
    expect(draft.equipment.filterWheelDeviceId, 'fw-1');
  });

  testWidgets('the manual filter wheel alone is never auto-assigned',
      (tester) async {
    final byType = {
      EquipmentDeviceType.filterWheel: [manualWheel],
    };
    final container = await _pump(tester, byType: byType);

    final draft = container.read(wizardControllerProvider).draft;
    expect(draft.equipment.filterWheelDeviceId, isNull);
  });

  testWidgets('taking the filter wheel off takes its filters off too', (
    tester,
  ) async {
    final container = await _pump(tester, byType: {
      EquipmentDeviceType.filterWheel: [
        _device(EquipmentDeviceType.filterWheel, 'fw-1', 'EFW'),
      ],
    });
    final draft = container.read(wizardControllerProvider).draft;
    expect(draft.equipment.filterWheelDeviceId, 'fw-1');
    draft.filterWheel.filters.add(FilterDef()..name = 'Ha');

    final change = find.text('Change');
    await tester.ensureVisible(change);
    await tester.tap(change);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.block));
    await tester.pumpAndSettle();
    expect(draft.equipment.filterWheelDeviceId, isNull);
    expect(draft.filterWheel.filters, isEmpty, reason: 'Save writes them');
  });

  testWidgets('re-entry does not re-assign a slot the user explicitly cleared',
      (tester) async {
    final byType = {
      EquipmentDeviceType.focuser: [
        _device(EquipmentDeviceType.focuser, 'foc-1', 'ZWO EAF'),
      ],
    };
    final container = await _pump(tester, byType: byType);
    final draft = container.read(wizardControllerProvider).draft;
    expect(draft.equipment.focuserDeviceId, 'foc-1');

    // The user clears the slot (simulate the sheet's "— None" outcome), then
    // the screen is rebuilt (Back → forward).
    draft.equipment.focuserDeviceId = null;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ScreenYourEquipment())),
    ));
    await tester.pumpAndSettle();

    expect(draft.equipment.focuserDeviceId, isNull,
        reason: 'auto-assign runs once per wizard session');
  });

  final gear = {
    EquipmentDeviceType.mount: [
      _device(EquipmentDeviceType.mount, 'mnt-1', 'iOptron CEM70'),
    ],
    EquipmentDeviceType.rotator: [
      _device(EquipmentDeviceType.rotator, 'rot-1', 'Falcon'),
    ],
  };
  Finder key(String k) => find.byKey(ValueKey(k));
  String text(WidgetTester tester, String k) => tester
      .widget<TextField>(
        find.descendant(of: key(k), matching: find.byType(TextField)),
      )
      .controller!
      .text;
  Future<void> openDetails(WidgetTester tester) async {
    for (final e in find.text('Details').evaluate().toList()) {
      await tester.ensureVisible(find.byWidget(e.widget));
      await tester.tap(find.byWidget(e.widget));
      await tester.pumpAndSettle();
    }
  }

  testWidgets("a new profile shows the rig's own flip, settle time and rotator "
      'limits, and looking changes nothing', (tester) async {
    final container = await _pump(
      tester,
      byType: gear,
      mount: const MountProps(),
      profile: FakeSectionRig({
        ...rigDefaults,
        'safety': {
          ...rigDefaults['safety']!,
          'meridian_flip_auto': false,
          'stop_before_meridian_min': null,
        },
        'rig-setup': {
          ...rigDefaults['rig-setup']!,
          'slew_settle_seconds': 9,
          'rotator_min_angle_deg': 350,
          'rotator_max_angle_deg': 10,
        },
      }).api(),
    );
    await openDetails(tester);
    expect(find.textContaining('the telescope can hit the tripod'), findsOneWidget);
    expect(text(tester, 'details-mount-settle'), '9');
    expect(text(tester, 'details-rotator-min'), '350');
    expect(text(tester, 'details-rotator-max'), '10');
    expect(find.textContaining('Park'), findsNothing);
    final draft = container.read(wizardControllerProvider).draft;
    expect(draft.mount.meridianFlip, isNull);
    expect(draft.mount.settleTimeAfterSlew, isNull);
    expect(draft.rotator.minAngleDeg, isNull);
    expect(draft.clearedFields, isEmpty);
  });

  testWidgets('a settle time or rotator range the rig would refuse is said and '
      'holds Next', (tester) async {
    final container = await _pump(
      tester,
      byType: gear,
      mount: const MountProps(),
      profile: FakeSectionRig({...rigDefaults}).api(),
    );
    container.listen(wizardStepValidProvider, (_, _) {});
    await openDetails(tester);
    final draft = container.read(wizardControllerProvider).draft;
    Future<void> type(String k, String v) async {
      await tester.enterText(
        find.descendant(of: key(k), matching: find.byType(TextField)),
        v,
      );
      await tester.pumpAndSettle();
    }

    bool valid() => container.read(wizardStepValidProvider);
    expect(valid(), isTrue);
    await type('details-mount-settle', '121');
    expect(find.text('Enter 0 to 120, or leave it empty.'), findsOneWidget);
    expect(valid(), isFalse);
    await type('details-mount-settle', '120');
    expect(valid(), isTrue);
    expect(draft.mount.settleTimeAfterSlew, const Duration(seconds: 120));

    await type('details-rotator-min', '-90');
    expect(find.textContaining('Fill in both angles'), findsOneWidget);
    expect(valid(), isFalse);
    expect(draft.rotator.minAngleDeg, isNull, reason: 'no half a range');
    await type('details-rotator-max', '90');
    expect(valid(), isTrue);
    expect((draft.rotator.minAngleDeg, draft.rotator.maxAngleDeg), (-90, 90));
    await type('details-rotator-max', '');
    expect(valid(), isFalse);
    // Closing the card takes the bad text with it.
    await tester.ensureVisible(find.text('Details').last);
    await tester.tap(find.text('Details').last);
    await tester.pumpAndSettle();
    expect(valid(), isTrue);
    expect(draft.rotator.maxAngleDeg, 90);
  });

  testWidgets('an older rig says it cannot keep a settle time or rotator limits', (
    tester,
  ) async {
    await _pump(
      tester,
      byType: gear,
      mount: const MountProps(),
      profile: FakeSectionRig({...rigDefaults}..remove('rig-setup')).api(),
    );
    await openDetails(tester);
    expect(find.textContaining('Your rig needs newer software'), findsNWidgets(2));
    expect(key('details-mount-settle'), findsNothing);
    expect(key('details-rotator-min'), findsNothing);
    expect(find.text('Meridian flip'), findsOneWidget);
  });
}

/// The base profile the wizard clones from, as far as the reducer field reads
/// it (only `getOptics` is called; anything else is a test bug).
class _OpticsOnlyProfileApi implements ProfileApi {
  _OpticsOnlyProfileApi(this.optics);
  final OpticsSettings optics;

  @override
  Future<OpticsSettings> getOptics() async => optics;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not used by the reducer field');
}

class _NotLoadedFan extends CoolingFanNotifier {
  @override
  LoadedSection<CoolingFan> build() => const LoadedSection();
}

class _NoFan extends CoolingFanNotifier {
  @override
  LoadedSection<CoolingFan> build() =>
      LoadedSection(value: CoolingFan.none, source: SectionSource.rig);
}

class _Switches extends SwitchListNotifier {
  _Switches(this.switches);
  final List<SwitchDevice> switches;
  @override
  Future<List<SwitchDevice>> build() async => switches;
}
