import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/sky_goto_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

import '../../support/settings_values.dart';

final _en = lookupAppLocalizations(const Locale('en'));

/// Near the pole: up all night at 41° north, whatever the hour.
const _polaris = PlanetariumSelection(
  name: 'Polaris',
  kind: 'Star',
  raHours: 3.0,
  decDeg: 89.3,
  raJ2000Hours: 2.53,
  decJ2000Deg: 89.26,
  altDeg: 41,
  maxAltDeg: 41.7,
);

/// The two frames in 2026, a third of a degree apart. Never sets at the test site.
const _deltaAurigae = PlanetariumSelection(
  name: 'δ Aurigae',
  kind: 'Star',
  raHours: 6.0324,
  decDeg: 54.2845,
  raJ2000Hours: 5.9954,
  decJ2000Deg: 54.2847,
  altDeg: 40,
  maxAltDeg: 76.7,
);

class _Servers implements SavedServerService {
  @override
  Future<List<AraServer>> loadAll() async => const [
    AraServer(hostname: 'h', port: 5555),
  ];
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {}
}

class _Site extends SiteSettingsNotifier {
  @override
  LoadedSection<SiteSettings> build() => const LoadedSection(
    value: TestSiteSettings(latitudeDeg: 41, longitudeDeg: -74),
    source: SectionSource.rig,
  );
}

DioException _refused(Map<String, Object?> body) {
  final request = RequestOptions(path: '/slew');
  return DioException.badResponse(
    statusCode: 409,
    requestOptions: request,
    response: Response(requestOptions: request, statusCode: 409, data: body),
  );
}

/// The rig's mount: what it was told, and a refusal for a slew when set.
class _Mount implements EquipmentDeviceClient<MountStatus> {
  _Mount({this.parked = false, this.refuse, this.refusals});
  final bool parked;

  /// Where it stands, and the frame it says that in (null: an older rig).
  (double, double) at = (5.5, 22);
  String? epoch;

  /// How many slews [refuse] answers; null: every unforced one.
  int? refusals;

  /// Thrown for an unforced slew (the rig's answer while a run is on).
  final DioException? refuse;
  final told = <(String, Map<String, dynamic>?)>[];

  /// What an unpark waits for.
  Completer<void>? unparked;

  @override
  Future<MountStatus?> getStatus() async => MountStatus(
    deviceId: 'm',
    name: 'Mount',
    connectionState: EquipmentConnectionState.connected,
    capabilities: const MountCapabilities(
      canSlew: true,
      canSync: true,
      canPark: true,
      canUnpark: true,
      canSetTracking: true,
      canFindHome: false,
      canMoveAxis: false,
    ),
    runtimeState: parked ? 'parked' : 'tracking',
    rightAscensionHours: at.$1,
    declinationDegrees: at.$2,
    mountEpoch: epoch,
    tracking: true,
    parked: parked,
    atHome: false,
  );
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {
    told.add((subpath, body));
    if (subpath == 'unpark') await unparked?.future;
    if (subpath == 'slew' && refuse != null && body?['force'] != true) {
      if (refusals case final n?) {
        if (n <= 0) return;
        refusals = n - 1;
      }
      throw refuse!;
    }
  }

  @override
  Future<void> connect(DiscoveredDevice device) async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> forget() async {}
  @override
  void close() {}
}

Future<ProviderContainer> _rig(_Mount mount) async {
  final c = ProviderContainer(
    overrides: [
      serverLinkUpProvider.overrideWith((ref) => true),
      savedServerServiceProvider.overrideWithValue(_Servers()),
      mountApiFactoryProvider.overrideWithValue((_) => mount),
      sequenceApiProvider.overrideWithValue(null), // no plan on the rig
      siteSettingsProvider.overrideWith(_Site.new),
    ],
  );
  addTearDown(c.dispose);
  await c.read(savedServersProvider.future);
  c.listen(skyGoToProvider, (_, _) {});
  c.listen(skyGoToRefusalProvider, (_, _) {});
  await c.read(mountProvider.future);
  c.read(planetariumSelectionProvider.notifier).set(_polaris);
  return c;
}

List<String> _slews(_Mount m) => [
  for (final (what, body) in m.told)
    if (what == 'slew') 'slew force=${body?['force'] == true}',
];

void main() {
  test('Go to asks once, and only Move the mount slews to the pick', () async {
    final mount = _Mount();
    final c = await _rig(mount);
    final goTo = c.read(skyGoToProvider.notifier);
    await goTo.ask();
    expect(c.read(skyGoToProvider)?.phase, SkyGoToPhase.asking);
    expect(c.read(skyGoToProvider)?.planRuns, isFalse);
    expect(_slews(mount), isEmpty, reason: 'nothing moves on the question');
    await goTo.go();
    expect(_slews(mount), ['slew force=false']);
    final slew = mount.told.lastWhere((t) => t.$1 == 'slew').$2!;
    expect(slew['right_ascension_hours'], 3.0);
    expect(slew['declination_degrees'], 89.3);
    expect(c.read(skyGoToProvider)?.phase, SkyGoToPhase.going);
  });

  test('a slew the rig refuses for a running plan asks again, saying the plan pauses, then goes forced', () async {
    final mount = _Mount(
      refuse: _refused({
        'title': 'run_in_progress',
        'detail': 'A run is in progress.',
      }),
    );
    final c = await _rig(mount);
    final goTo = c.read(skyGoToProvider.notifier);
    await goTo.ask();
    await goTo.go();
    expect(c.read(skyGoToProvider)?.phase, SkyGoToPhase.asking);
    expect(c.read(skyGoToProvider)?.planRuns, isTrue);
    await goTo.go();
    expect(_slews(mount), ['slew force=false', 'slew force=true']);
  });

  test(
    "the rig's own refusal shows with its reason, and nothing more is sent",
    () async {
      final mount = _Mount(
        refuse: _refused({
          'reason': 'polar-align-moving-mount',
          'detail': 'PA holds the mount.',
        }),
      );
      final c = await _rig(mount);
      final goTo = c.read(skyGoToProvider.notifier);
      await goTo.ask();
      await goTo.go();
      final now = c.read(skyGoToProvider)!;
      expect(now.phase, SkyGoToPhase.refused);
      expect(now.why, _en.refusalPolarAlignMovingMount);
      expect(_slews(mount), ['slew force=false']);
    },
  );

  test(
    'a parked mount is unparked before it slews, as the sky page does',
    () async {
      final mount = _Mount(parked: true);
      final c = await _rig(mount);
      final goTo = c.read(skyGoToProvider.notifier);
      await goTo.ask();
      await goTo.go();
      expect(mount.told.map((t) => t.$1).where((w) => w != 'tracking'), [
        'unpark',
        'slew',
      ]);
    },
  );

  test('stopped while it unparks: the slew is not sent (#2500)', () async {
    final mount = _Mount(parked: true)..unparked = Completer<void>();
    final c = await _rig(mount);
    final goTo = c.read(skyGoToProvider.notifier);
    await goTo.ask();
    final going = goTo.go();
    await goTo.stop();
    mount.unparked!.complete();
    await going;
    expect(mount.told.map((t) => t.$1), ['unpark', 'abort']);
    expect(c.read(skyGoToProvider), isNull);
  });

  test(
    'below the horizon, or never up here: refused with the reason, no question',
    () async {
      final mount = _Mount();
      final c = await _rig(mount);
      c
          .read(planetariumSelectionProvider.notifier)
          .set(
            const PlanetariumSelection(
              name: 'Achernar',
              kind: 'Star',
              raHours: 1.63,
              decDeg: -57.2,
              raJ2000Hours: 1.63,
              decJ2000Deg: -57.2,
              maxAltDeg: -8.2,
            ),
          );
      expect(c.read(skyGoToRefusalProvider), _en.skyGoToNeverRises('Achernar'));
      await c.read(skyGoToProvider.notifier).ask();
      expect(c.read(skyGoToProvider)?.phase, SkyGoToPhase.refused);
      expect(c.read(skyGoToProvider)?.why, _en.skyGoToNeverRises('Achernar'));
      expect(mount.told, isEmpty);
    },
  );

  test('the horizon check is of now: an object up at another hour is still refused', () {
    final before = skyGoToRefusal(
      _en,
      sel: const PlanetariumSelection(
        name: 'M 42',
        kind: 'Nebula',
        raHours: 5.59,
        decDeg: -5.39,
        raJ2000Hours: 5.59,
        decJ2000Deg: -5.39,
        // As the page may have said it for the hour the map shows.
        altDeg: 40,
        maxAltDeg: 43.6,
      ),
      mount: null,
      polarAligning: false,
      site: const TestSiteSettings(latitudeDeg: 41, longitudeDeg: -74),
      // Midnight in June: M 42 is under the ground at 41° north.
      utc: DateTime.utc(2026, 6, 21, 4),
    );
    expect(before, _en.skyGoToBelowHorizon('M 42'));
  });

  // #2367 — the rig puts the GoTo in the mount's frame, so a mount that counts
  // in J2000 arrives at the J2000 numbers: a third of a degree from the ones
  // sent, on a slew too short for the app to see it slewing.
  for (final (epoch, place, there) in [
    ('J2000', (_deltaAurigae.raJ2000Hours, _deltaAurigae.decJ2000Deg), true),
    ('J2000', (_deltaAurigae.raHours, _deltaAurigae.decDeg), false),
    ('JNOW', (_deltaAurigae.raHours, _deltaAurigae.decDeg), true),
    ('JNOW', (_deltaAurigae.raJ2000Hours, _deltaAurigae.decJ2000Deg), false),
    (null, (_deltaAurigae.raHours, _deltaAurigae.decDeg), true),
  ]) {
    final numbers = place.$1 == _deltaAurigae.raHours ? 'JNow' : 'J2000';
    test('a mount that counts in $epoch has arrived at the numbers of its own frame only: $numbers', () async {
      final mount = _Mount()..epoch = epoch;
      final c = await _rig(mount);
      final messages = c.listen(simpleMessagesProvider, (_, _) {});
      c.read(planetariumSelectionProvider.notifier).set(_deltaAurigae);
      final goTo = c.read(skyGoToProvider.notifier);
      await goTo.ask();
      await goTo.go();
      expect(c.read(skyGoToProvider)?.phase, SkyGoToPhase.going);
      mount.at = place;
      await c.read(mountProvider.notifier).refresh();
      expect(c.read(skyGoToProvider)?.phase, there ? null : SkyGoToPhase.going);
      expect(messages.read(), there ? isNotEmpty : isEmpty);
    });
  }

  test('Stop the mount aborts the move and ends the card', () async {
    final mount = _Mount();
    final c = await _rig(mount);
    final goTo = c.read(skyGoToProvider.notifier);
    await goTo.ask();
    await goTo.go();
    await goTo.stop();
    expect(mount.told.last.$1, 'abort');
    expect(c.read(skyGoToProvider), isNull);
  });

  // Item L — the rig refuses the GoTo for an unverified mount; the card asks
  // "Is the mount at Home?" and, after a yes, slews once more.
  test('an unverified mount is asked about and the GoTo goes again after a yes', () async {
    final mount = _Mount(
      refuse: _refused({
        'reason': 'mount-position-unverified',
        'detail': 'Mount position unverified.',
        'position_unverified_reason': 'at_home_on_connect',
      }),
      refusals: 1,
    );
    final c = await _rig(mount);
    expect(c.read(skyGoToRefusalProvider), isNull, reason: 'not refused in the app');
    await c.read(skyGoToProvider.notifier).ask();
    final asked = <Object>[];
    await c.read(skyGoToProvider.notifier).go(
      askHome: (e) async {
        asked.add(e);
        return true;
      },
    );
    expect(asked, hasLength(1));
    expect(_slews(mount), ['slew force=false', 'slew force=false']);
    expect(c.read(skyGoToProvider)?.phase, SkyGoToPhase.going);
  });
}
