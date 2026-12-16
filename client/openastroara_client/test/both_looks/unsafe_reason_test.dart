import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';

import '../support/fake_section_rig.dart' show rigDefaults;
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _connected = {'device_id': 'd', 'state': 'connected'};

/// Full's Safety Monitor page with the wind at 41 km/h and a limit of 36.
Future<ProviderContainer> _open(
  WidgetTester tester, {
  required Map<String, Object?> monitor,
  bool weatherTriggers = true,
}) async {
  final shell = await showLook(
    tester,
    Look.full,
    FakeRig({
      '/api/v1/equipment/safetymonitor': monitor,
      '/api/v1/equipment/observingconditions': {
        ..._connected,
        'name': 'Weather',
        'wind_speed_ms': 11.4,
        'humidity_pct': 60.0,
        'temperature_c': 8.0,
        'dew_point_c': 1.0,
      },
      '/api/v1/profile/safety': {
        ...rigDefaults['safety']!,
        'weather_triggers_enabled': weatherTriggers,
        'max_wind_kmh': 36,
      },
    }),
  );
  expect(
    await follow(
      tester,
      Look.full,
      const Way(['tip:Safety'], shows: 'Behavior'),
    ),
    isNull,
  );
  return shell;
}

const _wind = 'Wind 41 km/h, over the 36 km/h limit.';

/// One app, two looks: Full's Safety Monitor page says why the rig is unsafe
/// and since when, as Simple's window does.
void main() {
  setUpAll(prepareLooks);

  testWidgets('Full: an unsafe monitor says since when, and weather past its '
      'limit is a reason too', (tester) async {
    final shell = await _open(
      tester,
      monitor: {
        ..._connected,
        'name': 'CloudWatcher',
        'safe': false,
        'last_transition_at': '2026-12-15T02:14:00Z',
      },
    );
    expect(find.text('Unsafe'), findsOneWidget);
    expect(find.text('Unsafe since 2026-12-15 02:14 UTC'), findsOneWidget);
    expect(
      find.text("CloudWatcher says unsafe. It doesn't say why: check the device."),
      findsOneWidget,
    );
    expect(find.text(_wind), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('Full: the monitor Safe but the wind past its limit reads Unsafe', (
    tester,
  ) async {
    final shell = await _open(
      tester,
      monitor: {..._connected, 'name': 'CloudWatcher', 'safe': true},
    );
    expect(find.text('Unsafe'), findsOneWidget);
    expect(find.text('CloudWatcher reads Safe'), findsOneWidget);
    expect(find.text(_wind), findsOneWidget);
    expect(find.textContaining('says unsafe'), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Full: wind past its limit is a reason with no safety monitor', (
    tester,
  ) async {
    final shell = await _open(
      tester,
      monitor: {'device_id': 'd', 'state': 'disconnected', 'name': 'Cloud'},
    );
    expect(find.text(_wind), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('Full: weather is no reason while it does not trigger safety', (
    tester,
  ) async {
    final shell = await _open(
      tester,
      monitor: {..._connected, 'name': 'CloudWatcher', 'safe': true},
      weatherTriggers: false,
    );
    expect(find.text('Safe'), findsOneWidget);
    expect(find.text('Why'), findsNothing);
    expect(find.text(_wind), findsNothing);
    await closeLook(tester, shell);
  });
}
