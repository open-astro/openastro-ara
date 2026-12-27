import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart' show clockProvider;
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/imaging/exposure_timer_banner.dart';

WsEvent _ev(String type, Map<String, dynamic> payload, [int seq = 1, bool replayed = false]) => WsEvent(
    type: type, ts: DateTime.utc(2026, 10, 4), seq: seq, payload: payload, replayed: replayed);

class _Camera extends CameraStatusNotifier {
  @override
  Future<CameraStatus?> build() async => null;
  void says(String state, [double? pct]) => this.state = AsyncData(CameraStatus.fromJson({
        'device_id': 'c',
        'name': 'Camera',
        'state': 'connected',
        'runtime': {'state': state, 'exposure_progress_pct': pct},
      }));
}

Map<String, dynamic> _shot(String kind, double seconds) => {
      'frame_id': 'f1',
      'exposure_sec': seconds,
      'started_utc': '2026-10-04T21:00:00.000Z',
      'kind': kind,
      'filter_name': null,
    };

Future<(ProviderContainer, StreamController<WsEvent>)> _pump(WidgetTester tester, {Locale? locale}) async {
  // Broadcast: close() then completes with no listener left, so the
      // teardown cannot hang on an undelivered done event.
      final ws = StreamController<WsEvent>.broadcast();
  final container = ProviderContainer(overrides: [
    wsEventsProvider.overrideWith((ref) => ws.stream),
    wsConnectionStateProvider
        .overrideWith((ref) => Stream.value(WsConnectionState.connected)),
    cameraStatusProvider.overrideWith(_Camera.new),
    clockProvider.overrideWithValue(() => clock.now()),
  ]);
  addTearDown(ws.close);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(locale: locale, localizationsDelegates: appLocalizationsDelegates, supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: ExposureTimerBanner())),
  ));
  return (container, ws);
}

/// Unmount first so the banner's 250 ms ticker is cancelled before the
/// pending-timer check, then drop the container.
Future<void> _teardown(WidgetTester tester, ProviderContainer c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
  await tester.pump();
}

final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  testWidgets('the exposure timer is Brazilian Portuguese with a decimal comma (#1751)', (tester) async {
    final (c, ws) = await _pump(tester, locale: const Locale('pt', 'BR'));
    for (final (i, (kind, seconds, line)) in const [
      ('light', 9.5, 'Expondo · Light · OIII'),
      ('plate-solve', 9.5, 'Expondo · Plate solve · OIII'),
      ('analysis', 0.0, 'Baixando · Teste de foco · OIII'),
    ].indexed) {
      ws.add(_ev('camera.exposure_started', {
        'frame_id': 'f$i',
        'exposure_sec': seconds,
        'started_utc': '2026-10-04T21:00:00.000Z',
        'kind': kind,
        'filter_name': 'OIII',
      }, i + 1));
      await tester.pump();
      await tester.pump();
      expect(find.text(line), findsOneWidget);
      if (seconds > 0) {
        expect(find.textContaining('/ 9,5 s'), findsOneWidget);
        expect(find.textContaining(RegExp(r'^faltam \d,\d s$')), findsOneWidget);
      } else {
        expect(find.text('Lendo o sensor…'), findsOneWidget);
      }
    }
    await _teardown(tester, c);
  });

  testWidgets('hidden while nothing is exposing', (tester) async {
    final (c, _) = await _pump(tester);
    expect(find.textContaining('Exposing'), findsNothing);
    await _teardown(tester, c);
  });

  testWidgets('shows kind, filter and the elapsed / total clock while '
      'exposing, then Downloading once the exposure time is up, then hides',
      (tester) async {
    final (c, ws) = await _pump(tester);
    ws.add(_ev('camera.exposure_started', {
      'frame_id': 'f1',
      'exposure_sec': 120,
      'started_utc': '2026-10-04T21:00:00.000Z',
      'kind': 'light',
      'filter_name': 'OIII',
    }));
    await tester.pump();
    await tester.pump();
    expect(find.text('Exposing · Light · OIII'), findsOneWidget);
    expect(find.textContaining('/ 2:00'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^[12]:[0-5]\d left$')), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator));
    expect(bar.value, isNotNull);

    // A zero-length exposure is "downloading" the moment it starts.
    ws.add(_ev('camera.exposure_started', {
      'frame_id': 'f2',
      'exposure_sec': 0,
      'started_utc': '2026-10-04T21:00:00.000Z',
      'kind': 'plate-solve',
    }, 2));
    await tester.pump();
    await tester.pump();
    expect(find.text('Downloading · Plate solve'), findsOneWidget);
    expect(find.text('Reading out the sensor…'), findsOneWidget);
    expect(find.textContaining('left'), findsNothing);
    expect(
        tester
            .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
            .value,
        isNull,
        reason: 'indeterminate while the daemon reads out');

    ws.add(_ev('camera.exposure_complete', {
      'frame_id': 'f2',
      'exposure_sec': 0,
      'started_utc': '2026-10-04T21:00:00.000Z',
      'kind': 'plate-solve',
      'elapsed_ms': 900,
    }, 3));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Downloading'), findsNothing);
    expect(find.textContaining('Exposing'), findsNothing);
    await _teardown(tester, c);
  });

  testWidgets('a frame told of again after a lost link shows no time left until the camera says how far it is', (tester) async {
    final (c, ws) = await _pump(tester);
    ws.add(_ev('camera.exposure_started', _shot('light', 120), 1, true));
    await tester.pump();
    await tester.pump();
    expect(find.text('Exposing · Light'), findsOneWidget);
    expect(find.textContaining('left'), findsNothing);
    expect(find.textContaining('/'), findsNothing, reason: 'nor how long it has run');
    expect(find.text('2:00'), findsOneWidget, reason: 'its length is known');
    LinearProgressIndicator bar() => tester.widget(find.byType(LinearProgressIndicator));
    expect(bar().value, isNull);

    await tester.pump(const Duration(seconds: 1));
    (c.read(cameraStatusProvider.notifier) as _Camera).says('exposing', 75);
    await tester.pump();
    expect(find.text('30.0 s left'), findsOneWidget);
    expect(find.text('1:30 / 2:00'), findsOneWidget);
    expect(bar().value, closeTo(.75, .01));

    (c.read(cameraStatusProvider.notifier) as _Camera).says('downloading');
    await tester.pump();
    expect(find.text('Downloading · Light'), findsOneWidget);
    await _teardown(tester, c);
  });

  testWidgets('another shot told of again after a lost link shows no time left', (tester) async {
    final (c, ws) = await _pump(tester);
    ws.add(_ev('camera.exposure_started', _shot('dark', 120), 1, true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Exposing · Dark'), findsOneWidget);
    expect(find.textContaining('left'), findsNothing);
    await _teardown(tester, c);
  });

  test('formatRemaining', () {
    expect(formatRemaining(_en, const Duration(seconds: 73)), '1:13');
    expect(formatRemaining(_en, const Duration(milliseconds: 4200)), '4.2 s');
    expect(formatRemaining(_en, Duration.zero), '0.0 s');
  });

  test('formatExposureClock', () {
    expect(formatExposureClock(_en, const Duration(seconds: 47), const Duration(minutes: 2)),
        '0:47 / 2:00');
    expect(formatExposureClock(_en, const Duration(seconds: 125), const Duration(seconds: 300)),
        '2:05 / 5:00');
    expect(formatExposureClock(_en, const Duration(milliseconds: 4200), const Duration(seconds: 10)),
        '4.2 / 10 s');
    expect(formatExposureClock(_en, const Duration(milliseconds: 500), const Duration(milliseconds: 2500)),
        '0.5 / 2.5 s');
    // Elapsed never overshoots the total (the download phase).
    expect(formatExposureClock(_en, const Duration(seconds: 12), const Duration(seconds: 10)),
        '10.0 / 10 s');
    expect(formatExposureClock(_en, const Duration(minutes: 3), const Duration(minutes: 2)),
        '2:00 / 2:00');
  });
}
