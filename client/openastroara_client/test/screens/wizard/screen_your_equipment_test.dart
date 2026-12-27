import 'package:dio/dio.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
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
import '../../support/field_notes.dart';
import '../../support/real_fonts.dart';
import '../../support/settings_values.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

const _server = AraServer(hostname: 'h', port: 5555);

class _FakeSavedServerService implements SavedServerService {
  _FakeSavedServerService([this.servers = const [_server]]);
  final List<AraServer> servers;
  @override
  Future<List<AraServer>> loadAll() async => servers;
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
  _FakeDiscoveryApi(this.byType, {this.error});
  final Map<EquipmentDeviceType, List<DiscoveredDevice>> byType;
  final Object? error;
  @override
  Future<List<DiscoveredDevice>> discover(
    EquipmentDeviceType type, {
    bool forceRefresh = false,
  }) async => error == null ? byType[type] ?? const [] : throw error!;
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

  /// What is wrong with a device: off the bridge, never connected, unreadable.
  EquipmentDeviceType? gone, neverConnects, unreadable;

  @override
  Future<DiscoveredDevice?> resolve(
      EquipmentDeviceType type, String assignedId) async {
    if (type == gone) return null;
    if (type == unreadable) throw Exception('a raw exception');
    for (final d in byType[type] ?? const <DiscoveredDevice>[]) {
      if (d.uniqueId == assignedId) return d;
    }
    return null;
  }

  @override
  Future<bool> connect(DiscoveredDevice device) async =>
      device.deviceType != neverConnects;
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
  Locale locale = const Locale('en'),
  Size? size,
  List<AraServer> servers = const [_server],
  Object? discoveryError,
  EquipmentDiscoveryApi Function(AraServer)? discovery,
  void Function(_FakeFactsSource)? facts,
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  final container = ProviderContainer(
    overrides: [
      if (profile != null)
        profileApiProvider.overrideWithValue(profile),
      if (baseOptics != null)
        profileApiProvider.overrideWithValue(_OpticsOnlyProfileApi(baseOptics)),
      savedServerServiceProvider.overrideWithValue(
        _FakeSavedServerService(servers),
      ),
      coolingFanProvider.overrideWith(
        fanLoaded ? _NoFan.new : _NotLoadedFan.new,
      ),
      switchListProvider.overrideWith(() => _Switches(switches)),
      equipmentDiscoveryApiFactoryProvider.overrideWithValue(
        discovery ?? (_) => _FakeDiscoveryApi(byType, error: discoveryError),
      ),
      deviceFactsSourceFactoryProvider.overrideWithValue(
        (_) {
          final source = _FakeFactsSource(
            byType,
            camera: camera,
            optics: optics,
            mount: mount,
          );
          facts?.call(source);
          return source;
        },
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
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

  /// The page with a camera, a mount and a focuser that report nothing, Details open.
  Future<ProviderContainer> pumpDetails(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
  }) async {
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
        EquipmentDeviceType.focuser: [
          _device(EquipmentDeviceType.focuser, 'foc-1', 'Focuser'),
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
      // A pixel cannot be 3760 µm wide.
      await type(tester, 'camera-pixel-size', '3,760');
      expect(draft.camera.pixelSizeMicrons, 3.76);
      await type(tester, 'focuser-step', '4,018');
      expect(draft.focuser.stepSizeMicrons, 4.018);
      // In English that is a thousand, as it was.
      await type(tester, 'mount-fl', '1,000');
      await type(tester, 'mount-aperture', '1,016');
      expect(
        (draft.telescope.focalLengthMm, draft.telescope.apertureMm),
        locale.languageCode == 'en' ? (1000, 1016) : (1, 1.016),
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

  testWidgets('an unreadable reducer waits until it is right, picked or folded away', (
    tester,
  ) async {
    final container = await pumpDetails(tester);
    container.listen(wizardStepValidProvider, (_, _) {});
    bool valid() => container.read(wizardStepValidProvider);
    final telescope = container.read(wizardControllerProvider).draft.telescope;
    await type(tester, 'mount-reducer', '0,63');
    await type(tester, 'mount-reducer', '0,6,3');
    expect((valid(), telescope.reducerFactor), (false, 0.63));
    await tester.tap(find.byKey(const ValueKey('details-mount-reducer-0.8')));
    await tester.pumpAndSettle();
    expect((valid(), telescope.reducerFactor), (true, 0.8));

    await type(tester, 'mount-reducer', '0,6,3');
    expect(valid(), isFalse);
    // The mount's card is the second of the three.
    await tester.tap(find.text('Details').at(1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('details-mount-reducer')), findsNothing);
    expect((valid(), telescope.reducerFactor), (true, 0.8));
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

  group('in Brazilian Portuguese (#1751)', () {
    setUpAll(loadRealFonts);
    const pt = Locale('pt', 'BR');
    DiscoveredDevice device(EquipmentDeviceType type, String name) =>
        _device(type, name, name);
    final rig = {
      for (final (type, name) in [
        (EquipmentDeviceType.camera, 'ASI2600MM'),
        (EquipmentDeviceType.mount, 'CEM70'),
        (EquipmentDeviceType.filterWheel, 'EFW'),
        (EquipmentDeviceType.focuser, 'EAF'),
        (EquipmentDeviceType.dome, 'NexDome'),
        (EquipmentDeviceType.switchDevice, 'Powerbox'),
      ])
        type: [device(type, name)],
    };
    const wholeCamera = CameraGeometry(
      sensorWidthPx: 6248,
      sensorHeightPx: 4176,
      pixelSizeUm: 3.76,
      maxBin: 4,
    );
    // A camera that says everything, and a mount, a wheel and a focuser that
    // leave out what they should say.
    Future<void> show(WidgetTester tester, Locale locale,
        {Size? size, CameraGeometry? camera = wholeCamera}) async {
      await _pump(
        tester,
        byType: rig,
        camera: camera,
        mount: const MountProps(maxSlewRateDegPerSec: 4.5),
        profile: FakeSectionRig({...rigDefaults}).api(),
        locale: locale,
        size: size,
      );
      for (final e in find.byType(ExpansionTile).evaluate().toList()) {
        await tester.ensureVisible(find.byWidget(e.widget));
        await tester.tap(find.byWidget(e.widget));
        await tester.pumpAndSettle();
      }
    }

    Set<String> words(WidgetTester tester) => {
      for (final t in tester.widgetList<Text>(find.byType(Text)))
        if (t.data case final s? when s.contains(RegExp('[A-Za-z]'))) s,
    };

    testWidgets('the equipment page is in Brazilian Portuguese', (tester) async {
      await show(tester, const Locale('en'));
      final english = words(tester);
      await tester.pumpWidget(const SizedBox());
      await show(tester, pt);
      for (final text in [
        'O Ara leu seu equipamento direto do AlpacaBridge — confirme, não digite de novo. O que estiver marcado com ⚠ é corrigido na origem: abra o dispositivo no AlpacaBridge, corrija e toque em Verificar de novo.',
        // The kind of each device, and a kind with none.
        'Câmera', 'Montagem (telescópio)', 'Roda de filtros', 'Focalizador', //
        'Rotador — sem dispositivo', 'Condições de observação — sem dispositivo',
        'Monitor de segurança — sem dispositivo', 'Painel de flat — sem dispositivo',
        'Cúpula — NexDome', 'Switches — 1 atribuído', //
        'Outros equipamentos', 'Adicionar switch',
        // What the devices said, and what they did not.
        'Tamanho do pixel: 3,76 µm', 'Binning: até 4×4', //
        'Velocidade máxima de movimento: 4,5°/s',
        'Compensação de temperatura: não disponível',
        'Distância focal — O driver não a informa. Defina-a no AlpacaBridge e toque em Verificar de novo.',
        'Abertura — O driver não a informa. Defina-a no AlpacaBridge e toque em Verificar de novo.',
        'Nomes dos filtros — A roda não informou nenhuma posição. Defina as posições no AlpacaBridge e toque em Verificar de novo.',
        'Tamanho do passo — Não informado (é comum — ex.: ZWO EAF). O autofoco trabalha em passos.',
        // The fields under Details.
        'Temperatura alvo (°C)', 'ex.: -10', 'Ganho padrão', 'Offset padrão', //
        'Ruído de leitura (e⁻)', 'QE de pico (%)',
        'Distância focal (mm) — manual', 'Abertura (mm) — manual',
        'Só é necessária porque o driver não a informou.',
        'Fator do redutor ou Barlow', '1 = nenhum',
        'Nomes dos filtros — manual',
        'Só são necessários porque a roda não informou suas posições. Separados por vírgula, na ordem das posições.',
        'Passo (µm) — opcional',
        'Melhora o ponto de partida do autofoco; pode ficar em branco.',
        'Folga para dentro (passos)', 'Folga para fora (passos)',
      ]) {
        expect(find.text(text), findsWidgets, reason: text);
      }
      expect(find.widgetWithText(TextButton, 'Escolher'), findsNWidgets(4));
      expect(find.widgetWithText(TextButton, 'Alterar'), findsNWidgets(5));
      expect(find.text('Detalhes'), findsNWidgets(4));
      expect(find.widgetWithText(OutlinedButton, 'Abrir no AlpacaBridge'), findsNWidgets(2));
      expect(find.widgetWithText(OutlinedButton, 'Verificar de novo'), findsNWidgets(3));
      // Nothing else is left in English: what both pages hold is a name.
      expect(words(tester).intersection(english), {
        'ASI2600MM', 'CEM70', 'EFW', 'EAF', 'Powerbox', //
        'Sensor: 6248×4176', 'L, R, G, B, Hα, OIII, SII',
      });
    });

    testWidgets('a rig without devices reads in Brazilian Portuguese', (tester) async {
      await _pump(tester, byType: const {}, locale: pt);
      for (final text in [
        'Câmera — sem dispositivo', 'Montagem (telescópio) — sem dispositivo', //
        'Roda de filtros — sem dispositivo', 'Focalizador — sem dispositivo',
        'Cúpula — sem dispositivo',
        'Switches — nenhum (adicione todos os hubs de switches que seu setup usa)',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      // The list of devices names the kind it is for.
      await tester.tap(find.text('Escolher').at(1));
      await tester.pumpAndSettle();
      expect(find.text('Escolher Montagem (telescópio)'), findsOneWidget);
    });

    testWidgets('a device that was not read says why in Brazilian Portuguese', (tester) async {
      await _pump(
        tester,
        byType: rig,
        locale: pt,
        facts: (f) => f
          ..gone = EquipmentDeviceType.mount
          ..neverConnects = EquipmentDeviceType.filterWheel
          ..unreadable = EquipmentDeviceType.focuser,
      );
      for (final text in [
        'Dispositivo — O dispositivo atribuído não está no AlpacaBridge agora. Verifique a alimentação e o USB e toque em Verificar de novo.',
        'Conexão — O dispositivo não terminou de se conectar. Verifique-o no AlpacaBridge e toque em Verificar de novo.',
        'Conexão — A leitura do dispositivo falhou: Não foi possível fazer isso. Toque em Verificar de novo para tentar outra vez.',
        'Tamanho do pixel + geometria do sensor — A câmera não informou um sensor utilizável. Defina-o no AlpacaBridge e toque em Verificar de novo.',
        // A device with no name of its own goes by its kind.
        'Montagem',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.text('Focalizador'), findsNWidgets(2));
      // The camera that said nothing gets a field for its pixel size.
      await tester.ensureVisible(find.text('Detalhes').first);
      await tester.tap(find.text('Detalhes').first);
      await tester.pumpAndSettle();
      expect(find.text('Tamanho do pixel (µm) — manual'), findsOneWidget);
      expect(find.text('Só é necessário porque a câmera não o informou.'), findsOneWidget);
    });

    testWidgets('with no rig the page and its list say so in Brazilian Portuguese', (tester) async {
      await _pump(tester, byType: const {}, locale: pt, servers: const []);
      expect(find.text('Não conectado — conecte-se ao seu setup para salvar.'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Procurar de novo'), findsOneWidget);
      await tester.tap(find.text('Escolher').first);
      await tester.pumpAndSettle();
      expect(find.text('Escolher Câmera'), findsOneWidget);
      expect(find.text('Conecte-se ao seu setup para procurar dispositivos.'), findsOneWidget);
    });

    testWidgets('a search that fails says so in Brazilian Portuguese', (tester) async {
      await _pump(
        tester,
        byType: const {},
        locale: pt,
        discovery: (_) => throw Exception('a raw exception'),
      );
      expect(
        find.text('A descoberta falhou: Não foi possível fazer isso. Verifique o AlpacaBridge e toque em Procurar de novo.'),
        findsOneWidget,
      );
    });

    for (final (locale, choose, why) in [
      (const Locale('en'), 'Choose', "Your rig didn't answer"),
      (pt, 'Escolher', 'Seu setup não respondeu'),
    ]) {
      testWidgets('the list of devices says in $locale why it is empty, not the raw error', (tester) async {
        await _pump(
          tester,
          byType: const {},
          locale: locale,
          discoveryError: DioException(
            requestOptions: RequestOptions(path: '/api/v1/equipment/discover'),
            type: DioExceptionType.connectionError,
            message: 'The connection errored: Connection refused',
          ),
        );
        await tester.tap(find.text(choose).first);
        await tester.pumpAndSettle();
        expect(find.textContaining(why), findsOneWidget);
        expect(find.textContaining('errored'), findsNothing);
      });
    }

    testWidgets('a settings page that does not open is said in Brazilian Portuguese', (tester) async {
      final before = UrlLauncherPlatform.instance;
      addTearDown(() => UrlLauncherPlatform.instance = before);
      UrlLauncherPlatform.instance = _NoBrowser();
      await _pump(
        tester,
        byType: {EquipmentDeviceType.mount: rig[EquipmentDeviceType.mount]!},
        mount: const MountProps(),
        locale: pt,
      );
      await tester.tap(find.text('Abrir no AlpacaBridge'));
      await tester.pumpAndSettle();
      expect(
        find.text('Não foi possível abrir http://10.0.0.9:11111/setup/v1/telescope/0/setup — abra este endereço no navegador.'),
        findsOneWidget,
      );
    });

    testWidgets('the reducer field reads in Brazilian Portuguese', (tester) async {
      final container = await _pump(
        tester,
        byType: {EquipmentDeviceType.mount: rig[EquipmentDeviceType.mount]!},
        mount: const MountProps(),
        locale: pt,
      );
      await tester.ensureVisible(find.text('Detalhes'));
      await tester.tap(find.text('Detalhes'));
      await tester.pumpAndSettle();
      // The field takes a comma, so the example has one.
      expect(
        find.text('Multiplica a distância focal: 0,63 para um redutor Celestron, 2 para uma Barlow 2×. 1 = nenhum.'),
        findsOneWidget,
      );
      final draft = container.read(wizardControllerProvider).draft
        ..telescope.focalLengthMm = 2032;
      Future<void> type(String v) async {
        await tester.enterText(key('details-mount-reducer'), v);
        await tester.pumpAndSettle();
      }

      await type('0.63');
      expect(find.text('Distância focal efetiva de 1280 mm · o campo aparece quando a câmera informar o sensor.'), findsOneWidget);
      draft.camera
        ..sensorWidthPx = 6248
        ..sensorHeightPx = 4176
        ..pixelSizeMicrons = 3.76;
      await type('1');
      expect(find.text('Distância focal efetiva de 2032 mm · campo de 0,66° × 0,44°.'), findsOneWidget);
      await type('9');
      expect(find.text('Digite um fator entre 0,1 e 5× (mantido 1×).'), findsOneWidget);
    });

    testWidgets('what Ara fills in the reducer field has a decimal comma', (tester) async {
      final container = await _pump(
        tester,
        byType: {EquipmentDeviceType.mount: rig[EquipmentDeviceType.mount]!},
        mount: const MountProps(),
        baseOptics: const TestOpticsSettings(reducerFactor: 0.8),
        locale: pt,
      );
      String shown() => tester.widget<TextField>(key('details-mount-reducer')).controller!.text;
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Detalhes'));
      expect(shown(), '0,8', reason: 'from the profile');
      await tap(key('details-mount-reducer-0.7'));
      expect(shown(), '0,7', reason: 'from the chip');
      expect(container.read(wizardControllerProvider).draft.telescope.reducerFactor, 0.7);
      await tap(key('details-mount-reducer-1.0'));
      expect(shown(), '1');
    });

    for (final size in const [Size(360, 740), Size(390, 844)]) {
      testWidgets('the equipment page fits a ${size.width.round()} px phone in Brazilian Portuguese', (tester) async {
        // The second camera did not give its pixel size, so there is a field.
        for (final said in [wholeCamera, null]) {
          await show(tester, pt, size: size, camera: said);
          expect(tester.takeException(), isNull);
          // No label, note or button is cut with "…".
          for (final e in find.byType(RichText).evaluate()) {
            final text = e.renderObject! as RenderParagraph;
            expect(text.didExceedMaxLines, isFalse, reason: text.text.toPlainText());
            expect(tester.getRect(find.byElementPredicate((x) => x == e)).right, lessThanOrEqualTo(size.width - 24));
          }
          await tester.pumpWidget(const SizedBox());
        }
      });
    }

    for (final size in const [Size(360, 740), Size(844, 390), Size(1280, 800)]) {
      testWidgets('large letters cut no note of the equipment page at ${size.width.round()} px in Brazilian Portuguese', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await show(tester, pt, size: size);
        expect(fieldNotes(tester), hasLength(greaterThanOrEqualTo(6)));
        expect(cutNotes(tester), isEmpty);
        // Nor what is wrong with a number.
        await tester.enterText(key('details-mount-reducer'), '9');
        await tester.enterText(
          find.descendant(of: key('details-mount-settle'), matching: find.byType(TextField)),
          '121',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Digite um fator entre'), findsOneWidget);
        expect(find.text('Digite de 0 a 120 ou deixe vazio.'), findsOneWidget);
        expect(cutNotes(tester), isEmpty);
      });
    }
  });
}

/// A device with no browser to open a page in.
class _NoBrowser extends Fake
    with MockPlatformInterfaceMixin
    implements UrlLauncherPlatform {
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async => false;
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
