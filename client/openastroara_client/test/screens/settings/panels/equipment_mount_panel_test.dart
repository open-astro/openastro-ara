import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/settings/panels/equipment_mount_panel.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/equipment/mount_hold_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/util/slew_rates.dart';
import '../../../support/settings_values.dart';

class _FakeSavedServerService implements SavedServerService {
  _FakeSavedServerService(this._stored);
  final List<AraServer> _stored;
  @override
  Future<List<AraServer>> loadAll() async => List.unmodifiable(_stored);
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {}
}

class _FixedSite extends SiteSettingsNotifier {
  _FixedSite(this._site);
  final SiteSettings _site;
  @override
  LoadedSection<SiteSettings> build() =>
      LoadedSection(value: _site, source: SectionSource.rig);
}

class _FakeProfileApi extends ProfileApi {
  _FakeProfileApi() : super(const AraServer(hostname: 'h', port: 5555));
  @override
  Future<({SiteSettings value, String? etag})> getSiteSection() async => (
    value: const TestSiteSettings(latitudeDeg: 12.5989, longitudeDeg: -75.8408),
    etag: '"v1"',
  );
}

class _FakeMountApi implements EquipmentDeviceClient<MountStatus> {
  @override
  Future<void> forget() async {
    calls.add('forget');
  }
  _FakeMountApi(this.status, {this.moveAxisError, this.moveAxisStopError});
  MountStatus? status;
  final List<String> calls = [];

  /// Each command with its body.
  final List<(String, Map<String, dynamic>?)> bodies = [];

  /// Thrown by an abort when set.
  Object? abortError;

  /// Thrown by a moveaxis START (rate != 0) when set — the daemon's refusal.
  final Object? moveAxisError;

  /// Thrown by a moveaxis STOP (rate 0) when set. A DIFFERENT error from the
  /// start's, so the pad's per-press dedupe cannot mask it: only the
  /// rate != 0 guard keeps the release silent.
  final Object? moveAxisStopError;
  @override
  Future<MountStatus?> getStatus() async => status;
  @override
  Future<void> connect(DiscoveredDevice device) async =>
      calls.add('connect:${device.name}');
  @override
  Future<void> disconnect() async => calls.add('disconnect');
  /// When set, an unforced slew is refused the way the daemon refuses one
  /// while a run is in progress (409, problem title run_in_progress).
  bool refuseSlewDuringRun = false;
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {
    bodies.add((subpath, body));
    if (subpath == 'abort' && abortError != null) throw abortError!;
    // moveaxis carries axis/rate; everything else carries (or omits) `enabled`.
    calls.add(
      body != null && body.containsKey('rate')
          ? 'command:$subpath:axis=${body['axis']}:rate=${body['rate']}'
          : subpath == 'slew'
              ? 'command:slew:force=${body?['force'] == true}'
              : 'command:$subpath:enabled=${body?['enabled']}',
    );
    if (subpath == 'slew' && refuseSlewDuringRun && body?['force'] != true) {
      final request = RequestOptions(path: '/slew');
      throw DioException.badResponse(
        statusCode: 409,
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 409,
          data: {
            'title': 'run_in_progress',
            'detail': 'a sequence run is in progress: slewing now stops guiding '
                'and pauses the run awaiting you. Repeat with force to slew anyway.',
          },
        ),
      );
    }
    if (subpath == 'moveaxis') {
      final stopping = (body?['rate'] ?? 0) == 0;
      final err = stopping ? moveAxisStopError : moveAxisError;
      if (err != null) throw err;
    }
  }
  @override
  void close() {}
}

class _Run extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => null;
  void image() => state = const AsyncData(
    SequenceRunStateInfo(sequenceId: 's', state: SequenceRunState.running),
  );
}

class _Polar extends PolarAlignLiveNotifier {
  @override
  PolarAlignLive build() => const PolarAlignLive();
  void align() => state = const PolarAlignLive(phase: PolarAlignStates.adjusting);
}

class _Guider extends GuiderStatusNotifier {
  @override
  Future<GuiderStatus?> build() async => null;
  void guide() => state = AsyncData(
    GuiderStatus.fromJson(const {
      'state': 'connected',
      'runtime': {'state': 'guiding'},
    }),
  );
}

MountStatus _status({
  EquipmentConnectionState state = EquipmentConnectionState.connected,
  bool canSlew = true,
  bool canSetTracking = true,
  bool canFindHome = false,
  bool canMoveAxis = false,
  bool homeIsSensorSearch = false,
  List<double> axisRates = const [],
  List<SlewRateBand> axisRateBands = const [],
  bool tracking = false,
  bool parked = false,
  String runtimeState = 'idle',
  double? targetRaHours,
  double? targetDecDegrees,
  List<String> trackingRates = const [],
  String? trackingRate,
  bool atHome = false,
  bool positionUnverified = false,
  String unverifiedReason = 'at_home_on_connect',
}) => MountStatus(
  deviceId: 'mount-0',
  name: 'EQ6-R',
  connectionState: state,
  capabilities: MountCapabilities(
    canSlew: canSlew,
    canSync: true,
    canPark: true,
    canUnpark: true,
    canSetTracking: canSetTracking,
    canFindHome: canFindHome,
    canMoveAxis: canMoveAxis,
    homeIsSensorSearch: homeIsSensorSearch,
    axisRatesDegPerSec: axisRates,
    axisRateBands: axisRateBands,
    trackingRates: trackingRates,
  ),
  runtimeState: runtimeState,
  rightAscensionHours: 5.5,
  declinationDegrees: -12.25,
  targetRightAscensionHours: targetRaHours,
  targetDeclinationDegrees: targetDecDegrees,
  tracking: tracking,
  parked: parked,
  atHome: atHome,
  trackingRate: trackingRate,
  positionUnverified: positionUnverified,
  positionUnverifiedReason: positionUnverified ? unverifiedReason : null,
);

Future<void> _wideSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1200, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<_FakeMountApi> _pump(
  WidgetTester tester,
  MountStatus? status, {
  SiteSettings? site,
}) async {
  await _wideSurface(tester);
  final api = _FakeMountApi(status);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => true),
        savedServerServiceProvider.overrideWithValue(
          _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)]),
        ),
        mountApiFactoryProvider.overrideWithValue((_) => api),
        sequenceApiProvider.overrideWithValue(null), // no plan on the rig
        if (site != null)
          siteSettingsProvider.overrideWith(() => _FixedSite(site)),
      ],
      child: const MaterialApp(home: Scaffold(body: EquipmentMountPanel())),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('renders live RA/Dec + tracking switch + Park', (tester) async {
    await _pump(tester, _status());
    expect(find.text('EQ6-R'), findsOneWidget);
    expect(find.text('RA (Right Ascension)'), findsOneWidget);
    expect(find.text('Dec (Declination)'), findsOneWidget);
    expect(find.text('05h 30m 00s'), findsOneWidget);
    expect(find.text('-12° 15′ 00″'), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(2)); // tracking + auto-connect
    expect(find.widgetWithText(OutlinedButton, 'Park'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Stop'), findsOneWidget);
  });

  testWidgets('shows the slew target rows (— when the mount has none)', (
    tester,
  ) async {
    await _pump(tester, _status());
    expect(find.text('Target RA'), findsOneWidget);
    expect(find.text('Target Dec'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(2));
  });

  testWidgets('formats a commanded target from the mount bookkeeping', (
    tester,
  ) async {
    await _pump(tester, _status(targetRaHours: 10.5, targetDecDegrees: 55));
    expect(find.text('10h 30m 00s'), findsOneWidget);
    expect(find.text('+55° 00′ 00″'), findsOneWidget);
  });

  testWidgets('shows the observing site lat/long below Declination when set', (
    tester,
  ) async {
    await _pump(
      tester,
      _status(),
      site: const TestSiteSettings(latitudeDeg: 12.5989, longitudeDeg: -75.8408),
    );
    expect(find.text('Latitude'), findsOneWidget);
    expect(find.text('12.60° N'), findsOneWidget);
    expect(find.text('Longitude'), findsOneWidget);
    expect(find.text('75.84° W'), findsOneWidget);
    // They sit between Declination and Parked.
    final decY = tester.getTopLeft(find.text('-12° 15′ 00″')).dy;
    final latY = tester.getTopLeft(find.text('12.60° N')).dy;
    final parkedY = tester.getTopLeft(find.text('Parked')).dy;
    expect(latY, greaterThan(decY));
    expect(parkedY, greaterThan(latY));
  });

  testWidgets('hides lat/long when the profile has no site configured', (
    tester,
  ) async {
    await _pump(tester, _status());
    expect(find.text('Latitude'), findsNothing);
    expect(find.text('Longitude'), findsNothing);
  });

  testWidgets('the site loads itself from the rig and shows lat/long', (tester) async {
    await _wideSurface(tester);
    final api = _FakeMountApi(_status());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverLinkUpProvider.overrideWith((ref) => true),
          savedServerServiceProvider.overrideWithValue(
            _FakeSavedServerService(const [
              AraServer(hostname: 'h', port: 5555),
            ]),
          ),
          mountApiFactoryProvider.overrideWithValue((_) => api),
          sequenceApiProvider.overrideWithValue(null), // no plan on the rig
          profileApiProvider.overrideWithValue(_FakeProfileApi()),
        ],
        child: const MaterialApp(home: Scaffold(body: EquipmentMountPanel())),
      ),
    );
    await tester.pumpAndSettle();
    // The site loaded itself from the rig (ADR 0015; not overridden).
    expect(find.text('Latitude'), findsOneWidget);
    expect(find.text('12.60° N'), findsOneWidget);
    expect(find.text('Longitude'), findsOneWidget);
    expect(find.text('75.84° W'), findsOneWidget);
  });

  testWidgets('toggling tracking sends the tracking command', (tester) async {
    final api = await _pump(tester, _status());
    await tester.tap(find.byKey(const Key('mount_tracking_switch')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:tracking:enabled=true'));
  });

  testWidgets('Tracking speed lists the mount rates and sets the one picked (#1649)', (tester) async {
    await _pump(tester, _status());
    expect(find.byKey(const Key('mount_tracking_rate')), findsNothing, reason: 'one rate or none: no row');
    final api = await _pump(
      tester,
      _status(trackingRates: const ['Sidereal', 'Lunar', 'Solar'], trackingRate: 'Sidereal'),
    );
    expect(find.text('King'), findsNothing);
    await tester.tap(find.text('Lunar'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:trackingrate:axis=null:rate=Lunar'));
  });

  testWidgets('Park sends the park command', (tester) async {
    final api = await _pump(tester, _status());
    await tester.tap(find.widgetWithText(OutlinedButton, 'Park'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:park:enabled=null'));
  });

  testWidgets('Home is hidden when the mount cannot find home', (tester) async {
    await _pump(tester, _status(canFindHome: false));
    expect(find.widgetWithText(OutlinedButton, 'Home'), findsNothing);
  });

  testWidgets('Home shows and sends the home command when supported', (
    tester,
  ) async {
    final api = await _pump(tester, _status(canFindHome: true));
    await tester.tap(find.widgetWithText(OutlinedButton, 'Home'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:home:enabled=null'));
  });

  testWidgets('Home is disabled while parked', (tester) async {
    await _pump(tester, _status(canFindHome: true, parked: true));
    final home = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Home'),
    );
    expect(home.onPressed, isNull); // must unpark before homing
  });

  // #2173 — Home is the way out of an unverified position on any mount that
  // can find Home, so it stays on; Park stays off.
  testWidgets('an unverified position turns Park off, keeps Home on and says to press Home (#2173)', (
    tester,
  ) async {
    final api = await _pump(tester, _status(canFindHome: true, positionUnverified: true));
    expect(find.byKey(const Key('mount_position_unverified')), findsOneWidget);
    expect(find.text('Mount position unverified'), findsOneWidget);
    final park = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Park'),
    );
    expect(park.onPressed, isNull, reason: 'the rig refuses a park from an unverified position');
    expect(
      find.textContaining('Press Home'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('mount_find_home')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:home:enabled=null'));
    expect(
      find.byKey(const Key('mount_confirm_home')),
      findsNothing,
      reason: 'the mount does not report Home yet',
    );
  });

  // #2173 — the Home search ended at Home and the rig trusts the position
  // again: the warning goes and Park comes back on the next status.
  testWidgets('the unverified warning clears once the rig trusts the position again (#2173)', (tester) async {
    final api = await _pump(tester, _status(canFindHome: true, positionUnverified: true));
    expect(find.byKey(const Key('mount_position_unverified')), findsOneWidget);
    api.status = _status(canFindHome: true, atHome: true);
    final container = ProviderScope.containerOf(tester.element(find.byType(EquipmentMountPanel)));
    await container.read(mountProvider.notifier).refresh();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mount_position_unverified')), findsNothing);
    expect(
      tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Park')).onPressed,
      isNotNull,
    );
  });

  // #2066 polar alignment's stop was not confirmed: the warning says so, not
  // "the mount may have lost power".
  testWidgets('Advanced: a position left unverified by an unconfirmed stop says why', (tester) async {
    await _pump(tester, _status(canFindHome: true, positionUnverified: true, unverifiedReason: 'stop_unconfirmed'));
    final en = lookupAppLocalizations(const Locale('en'));
    expect(find.text(en.mountPositionStopUnconfirmedBody), findsOneWidget);
    expect(find.text(en.mountPositionUnverifiedBody), findsNothing);
  });

  // #2173 review — after a power loss the user confirms Home by eye after the
  // Home; after an unconfirmed stop a Home that ends at Home is enough.
  testWidgets('Advanced: Home is followed by an eye check after a power loss, not after an unconfirmed stop (#2173)', (tester) async {
    final en = lookupAppLocalizations(const Locale('en'));
    await _pump(tester, _status(canFindHome: true, positionUnverified: true));
    expect(find.text(en.mountPositionUnverifiedPressHome), findsOneWidget);
    expect(find.textContaining('confirm by eye'), findsOneWidget);
    await _pump(tester, _status(canFindHome: true, positionUnverified: true, unverifiedReason: 'stop_unconfirmed'));
    expect(find.text(en.mountPositionStopUnconfirmedPressHome), findsOneWidget);
    expect(find.textContaining('confirm by eye'), findsNothing);
  });

  // #2173 — a mount whose driver says its Find Home is a real sensor search:
  // a Home that ends at Home clears the warning by itself, after a power loss
  // too, so no eye check is asked for.
  testWidgets('Advanced: a sensor-search mount says Home clears the warning by itself (#2173)', (tester) async {
    final en = lookupAppLocalizations(const Locale('en'));
    await _pump(
      tester,
      _status(canFindHome: true, homeIsSensorSearch: true, positionUnverified: true),
    );
    expect(find.text(en.mountPositionSensorSearchPressHome), findsOneWidget);
    expect(find.textContaining('confirm by eye'), findsNothing);
  });

  testWidgets('a trusted position keeps Park and Home on and shows no warning (#2070)', (
    tester,
  ) async {
    await _pump(tester, _status(canFindHome: true, atHome: true));
    expect(find.byKey(const Key('mount_position_unverified')), findsNothing);
    expect(
      tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Park')).onPressed,
      isNotNull,
    );
    expect(
      tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Home')).onPressed,
      isNotNull,
    );
  });

  testWidgets('confirming Home at an unverified Home asks first, and Cancel sends nothing (#2070)', (
    tester,
  ) async {
    final api = await _pump(
      tester,
      _status(atHome: true, positionUnverified: true),
    );
    await tester.tap(find.byKey(const Key('mount_confirm_home')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(api.calls.where((c) => c.contains('confirm-home')), isEmpty, reason: 'the panel asks first');
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.contains('confirm-home')), isEmpty);

    await tester.tap(find.byKey(const Key('mount_confirm_home')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mount_confirm_home_yes')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:confirm-home:enabled=null'));
  });

  testWidgets('parked mount shows Unpark and hides Park; tracking disabled', (
    tester,
  ) async {
    await _pump(tester, _status(parked: true));
    expect(find.widgetWithText(OutlinedButton, 'Unpark'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Park'), findsNothing);
    final tracking = tester.widget<Switch>(
      find.byKey(const Key('mount_tracking_switch')),
    );
    expect(tracking.onChanged, isNull); // disabled while parked
  });

  testWidgets('no device connected shows the empty state + Connect…', (
    tester,
  ) async {
    await _pump(tester, null);
    expect(find.text('No mount connected.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
  });

  testWidgets(
    'manual control surfaces GoTo + speed + direction pad for a capable mount',
    (tester) async {
      await _pump(
        tester,
        _status(canMoveAxis: true, axisRates: const [1.0, 4.0]),
      );
      expect(find.text('Manual control'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'GoTo'), findsOneWidget);
      expect(find.text('Speed'), findsOneWidget);
      // [1, 4] is one band: presets of 4 from its minimum up (#1085).
      expect(find.text('100% · 4°/s'), findsOneWidget);
      expect(
        find.byIcon(Icons.north),
        findsOneWidget,
      ); // a direction-pad button
      expect(find.byIcon(Icons.stop), findsOneWidget); // the centre stop
    },
  );

  testWidgets('the direction pad sits above the Manual control section', (
    tester,
  ) async {
    await _pump(
      tester,
      _status(canMoveAxis: true, axisRates: const [1.0, 4.0]),
    );
    final padY = tester.getTopLeft(find.byIcon(Icons.north)).dy;
    final manualY = tester.getTopLeft(find.text('Manual control')).dy;
    expect(padY, lessThan(manualY));
  });

  testWidgets(
    'a MoveAxis-only mount gets the pad and no empty Manual control header',
    (tester) async {
      await _pump(
        tester,
        _status(canSlew: false, canMoveAxis: true, axisRates: const [4.0]),
      );
      expect(find.byIcon(Icons.north), findsOneWidget);
      expect(find.text('Manual control'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'GoTo'), findsNothing);
    },
  );

  testWidgets(
    'a single-rate mount (6, 6) gets one chip, selected, and the pad sends it',
    (tester) async {
      // #1126 — the legacy list [6.0] built six percentage presets and defaulted
      // to 0.6 °/s, which the daemon refused (409): a dead pad. The band says
      // the mount offers 6 °/s only.
      await _wideSurface(tester);
      final api = await _pump(
        tester,
        _status(
          canMoveAxis: true,
          axisRates: const [6.0],
          axisRateBands: const [SlewRateBand(6.0, 6.0)],
        ),
      );
      expect(find.byType(ChoiceChip), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '6°/s'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      final hold = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.north)),
      );
      await tester.pump(kMountTouchDelay);
      expect(
        api.calls.any(
          (c) => c.startsWith('command:moveaxis') && c.endsWith('rate=6.0'),
        ),
        isTrue,
        reason: 'the only rate is the default, no chip tap needed',
      );
      await hold.up();
      await tester.pump();
    },
  );

  testWidgets('the direction pad is hidden when the mount cannot MoveAxis', (
    tester,
  ) async {
    await _pump(tester, _status(canMoveAxis: false));
    expect(find.byIcon(Icons.north), findsNothing);
  });

  testWidgets('GoTo dispatches a slew to the entered coordinates', (
    tester,
  ) async {
    final api = await _pump(
      tester,
      _status(canMoveAxis: true, axisRates: const [4.0]),
    );
    await tester.enterText(find.widgetWithText(TextField, 'RA (h, JNow)'), '5.5');
    await tester.enterText(find.widgetWithText(TextField, 'Dec (°, JNow)'), '-12.25');
    await tester.tap(find.widgetWithText(FilledButton, 'GoTo'));
    await tester.pumpAndSettle();
    expect(api.calls.any((c) => c.startsWith('command:slew')), isTrue);
  });

  testWidgets('GoTo takes three decimals behind a comma', (tester) async {
    final api = await _pump(
      tester,
      _status(canMoveAxis: true, axisRates: const [4.0]),
    );
    await tester.enterText(find.widgetWithText(TextField, 'RA (h, JNow)'), '5,125');
    await tester.enterText(find.widgetWithText(TextField, 'Dec (°, JNow)'), '-12,250');
    await tester.tap(find.widgetWithText(FilledButton, 'GoTo'));
    await tester.pumpAndSettle();
    expect(api.calls.any((c) => c.startsWith('command:slew')), isTrue);
  });

  testWidgets('a GoTo during a run asks first and slews forced on Slew anyway', (
    tester,
  ) async {
    // Rig night 2026-10-18: a Planning GoTo mid-dither was accepted without a
    // word; the guider stopped and the run parked awaiting the user.
    final api = await _pump(
      tester,
      _status(canMoveAxis: true, axisRates: const [4.0]),
    );
    api.refuseSlewDuringRun = true;
    await tester.enterText(find.widgetWithText(TextField, 'RA (h, JNow)'), '5.5');
    await tester.enterText(find.widgetWithText(TextField, 'Dec (°, JNow)'), '-12.25');
    await tester.tap(find.widgetWithText(FilledButton, 'GoTo'));
    await tester.pumpAndSettle();
    expect(find.text('A run is in progress'), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('command:slew')).toList(),
        ['command:slew:force=false']);

    await tester.tap(find.byKey(const Key('mount-goto-anyway')));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('command:slew')).toList(),
        ['command:slew:force=false', 'command:slew:force=true']);
    expect(find.text('A run is in progress'), findsNothing);
  });

  testWidgets('a GoTo during a run left alone sends nothing more', (
    tester,
  ) async {
    final api = await _pump(
      tester,
      _status(canMoveAxis: true, axisRates: const [4.0]),
    );
    api.refuseSlewDuringRun = true;
    await tester.enterText(find.widgetWithText(TextField, 'RA (h, JNow)'), '5.5');
    await tester.enterText(find.widgetWithText(TextField, 'Dec (°, JNow)'), '-12.25');
    await tester.tap(find.widgetWithText(FilledButton, 'GoTo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave the run'));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('command:slew')).toList(),
        ['command:slew:force=false']);
    expect(find.textContaining("Couldn't slew"), findsNothing);
  });

  group('the arrows', () {
    // "axis rate lease" of each MoveAxis, and "abort".
    List<String> sent(_FakeMountApi api) => [
      for (final c in api.bodies)
        if (c.$1 == 'moveaxis')
          '${c.$2!['axis']} ${c.$2!['rate']} ${c.$2!['lease_ms']}'
        else if (c.$1 == 'abort')
          'abort',
    ];

    Future<(_FakeMountApi, _Run, _Polar, _Guider)> pumpPad(
      WidgetTester tester, {
      bool parked = false,
    }) async {
      await _wideSurface(tester);
      final api = _FakeMountApi(
        _status(canMoveAxis: true, axisRates: const [4.0], parked: parked),
      );
      final run = _Run(), polar = _Polar(), guider = _Guider();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            serverLinkUpProvider.overrideWith((ref) => true),
            savedServerServiceProvider.overrideWithValue(
              _FakeSavedServerService(const [
                AraServer(hostname: 'h', port: 5555),
              ]),
            ),
            mountApiFactoryProvider.overrideWithValue((_) => api),
           sequenceApiProvider.overrideWithValue(null), // no plan on the rig
            sequenceRunStateProvider.overrideWith(() => run),
            polarAlignLiveProvider.overrideWith(() => polar),
            guiderStatusProvider.overrideWith(() => guider),
          ],
          child: const MaterialApp(home: Scaffold(body: EquipmentMountPanel())),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '100% · 4°/s'));
      await tester.pump();
      api.bodies.clear();
      return (api, run, polar, guider);
    }

    Future<TestGesture> press(WidgetTester tester, IconData arrow) async {
      final finger = await tester.startGesture(
        tester.getCenter(find.byIcon(arrow)),
      );
      await tester.pump(kMountTouchDelay);
      return finger;
    }

    testWidgets('a held arrow is renewed on a short lease and ends on release', (
      tester,
    ) async {
      final (api, _, _, _) = await pumpPad(tester);
      final hold = await press(tester, Icons.north);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(sent(api), List.filled(4, '1 4.0 1000'));
      await hold.up();
      await tester.pump(const Duration(seconds: 4));
      expect(sent(api).skip(4), ['1 0.0 null'], reason: 'nothing renews it');
    });

    testWidgets('a held arrow keeps moving while the mount calls it a slew', (
      tester,
    ) async {
      final (api, _, _, _) = await pumpPad(tester);
      final hold = await press(tester, Icons.north);
      api.status = _status(
        canMoveAxis: true,
        axisRates: const [4.0],
        runtimeState: 'slewing',
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(sent(api), isNot(contains('1 0.0 null')));
      await hold.up();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('leaving the app or the panel ends a held move', (
      tester,
    ) async {
      final (api, _, _, _) = await pumpPad(tester);
      final hold = await press(tester, Icons.west);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(sent(api).last, '0 0.0 null');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await hold.up();
      await tester.pump(const Duration(seconds: 4));

      api.bodies.clear();
      await press(tester, Icons.east);
      await tester.pumpWidget(const SizedBox());
      expect(sent(api), ['0 4.0 1000', '0 0.0 null']);
      await tester.pump(const Duration(seconds: 4));
    });

    for (final (what, why, start) in [
      (
        'a plan',
        'Pause the plan to move the mount',
        (_Run r, _Polar p, _Guider g) => r.image(),
      ),
      (
        'polar alignment',
        'Polar alignment is running',
        (_Run r, _Polar p, _Guider g) => p.align(),
      ),
      (
        'guiding',
        'Stop guiding to move the mount',
        (_Run r, _Polar p, _Guider g) => g.guide(),
      ),
    ]) {
      testWidgets('$what locks them and ends a held move, and Stop still stops', (
        tester,
      ) async {
        final (api, run, polar, guider) = await pumpPad(tester);
        final hold = await press(tester, Icons.north);
        await tester.pump();
        start(run, polar, guider);
        await tester.pump();
        await tester.pump();
        expect(sent(api).last, '1 0.0 null');
        expect(find.text(why), findsOneWidget);
        await hold.up();
        await tester.pump(const Duration(seconds: 4));

        api.bodies.clear();
        final again = await press(tester, Icons.north);
        await tester.pump(const Duration(seconds: 1));
        await again.up();
        expect(sent(api), isEmpty, reason: 'locked');
        await tester.tap(find.byIcon(Icons.stop));
        await tester.pump();
        expect(sent(api), ['abort'], reason: 'a stop is never locked');
      });
    }

    testWidgets('a Stop that does not reach the mount says so', (tester) async {
      final (api, _, _, _) = await pumpPad(tester);
      api.abortError = StateError('no link');
      await tester.tap(find.byIcon(Icons.stop));
      await tester.pump();
      await tester.pump();
      // The app's messages show it, over every tab.
      final messages = ProviderScope.containerOf(
        tester.element(find.byIcon(Icons.stop)),
      ).read(simpleMessagesProvider);
      expect(messages.single.title, 'The stop failed. The mount may still move.');
    });
  });

  DioException refusal(String detail) => DioException(
        requestOptions: RequestOptions(path: '/moveaxis'),
        response: Response<Object?>(
          requestOptions: RequestOptions(path: '/moveaxis'),
          statusCode: 409,
          data: {'detail': detail},
        ),
        type: DioExceptionType.badResponse,
      );

  testWidgets('a refused diagonal press (two starts, same refusal) toasts once',
      (tester) async {
    await _wideSurface(tester);
    final api = _FakeMountApi(
      _status(canMoveAxis: true, axisRates: const [4.0]),
      moveAxisError: refusal('mount is not connected'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverLinkUpProvider.overrideWith((ref) => true),
          savedServerServiceProvider.overrideWithValue(
            _FakeSavedServerService(const [
              AraServer(hostname: 'h', port: 5555),
            ]),
          ),
          mountApiFactoryProvider.overrideWithValue((_) => api),
          sequenceApiProvider.overrideWithValue(null), // no plan on the rig
        ],
        child: const MaterialApp(home: Scaffold(body: EquipmentMountPanel())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '100% · 4°/s'));
    await tester.pump();
    final hold = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.north_west)),
    );
    await tester.pump(kMountTouchDelay);
    await tester.pump();
    expect(
      api.calls.where((c) => c.startsWith('command:moveaxis') && !c.endsWith('rate=0.0')).length,
      2,
      reason: 'a diagonal press starts both axes',
    );
    expect(find.textContaining('mount is not connected'), findsOneWidget,
        reason: 'two identical refusals → one toast (delete the dedupe and the second queues)');
    await hold.up();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('mount is not connected'), findsNothing,
        reason: 'no second identical toast surfaces once the first dismisses');
  });

  testWidgets('a refused nudge (409) is shown once per press; the release stays silent',
      (tester) async {
    await _wideSurface(tester);
    final api = _FakeMountApi(
      _status(canMoveAxis: true, axisRates: const [4.0]),
      moveAxisError: refusal('Mount reports no MoveAxis rate for this axis (or its '
          'capabilities are still being read); manual nudge refused.'),
      // A distinct refusal on the STOP: if the rate != 0 guard were missing it
      // would queue a second, different toast that surfaces once the first
      // one auto-dismisses.
      moveAxisStopError: refusal('STOP REFUSED — must never be shown'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverLinkUpProvider.overrideWith((ref) => true),
          savedServerServiceProvider.overrideWithValue(
            _FakeSavedServerService(const [
              AraServer(hostname: 'h', port: 5555),
            ]),
          ),
          mountApiFactoryProvider.overrideWithValue((_) => api),
          sequenceApiProvider.overrideWithValue(null), // no plan on the rig
        ],
        child: const MaterialApp(home: Scaffold(body: EquipmentMountPanel())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '100% · 4°/s'));
    await tester.pump();
    final hold = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.north)),
    );
    await tester.pump(kMountTouchDelay);
    await tester.pump();
    expect(find.textContaining('manual nudge refused'), findsOneWidget,
        reason: 'the daemon\'s 409 detail reaches the user');
    await hold.up();
    await tester.pump();
    await tester.pump();
    expect(
      api.calls.where((c) => c.startsWith('command:moveaxis') && c.endsWith('rate=0.0')),
      isNotEmpty,
      reason: 'the stop still goes out',
    );
    // Let the start's SnackBar auto-dismiss (~4 s) so a queued second toast
    // would now be built: with the guard nothing more ever appears.
    // The SnackBar's auto-dismiss timer only starts once its entrance animation
    // completed: one pump to finish that, one past the ~4 s duration, then settle.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('STOP REFUSED'), findsNothing,
        reason: 'the release (rate 0) is refused too but never toasts');
    expect(find.textContaining('manual nudge refused'), findsNothing,
        reason: 'the start toast has been dismissed and nothing replaced it');
  });
}
