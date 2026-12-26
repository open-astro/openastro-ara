import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/screens/tabs/imaging_tab.dart';
import 'package:openastroara/widgets/imaging/flip_timer_banner.dart';
import 'package:openastroara/widgets/imaging/guiding_strip.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/imaging/capture_progress_state.dart';
import 'package:openastroara/state/imaging/exposure_activity_state.dart';
import 'package:openastroara/state/imaging/last_frame_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

/// The Live tab's wiring between Take One's own capture card and the rail's
/// exposure timer banner (PR #1269): the banner steps aside while Take One is
/// capturing, and a successful Cancel drops the exposure activity so the
/// banner doesn't take over counting the sub that was just aborted.

const _abortPath = '/api/v1/equipment/camera/exposure/abort';
const _exposurePath = '/api/v1/equipment/camera/exposure';
const _noDisk =
    'No storage disk: nothing is mounted at /media/openastroara, so there is '
    'nowhere to save frames. Plug in the storage drive (Settings → Storage) '
    'before imaging.';

WsEvent _started(String frameId, num secs) => WsEvent(
  type: 'camera.exposure_started',
  ts: DateTime.utc(2026, 10, 4),
  seq: 1,
  payload: {
    'frame_id': frameId,
    'exposure_sec': secs,
    'started_utc': '2026-10-04T21:00:00.000Z',
    'kind': 'light',
  },
);

class _Rig {
  _Rig(this.container, this.ws);
  final ProviderContainer container;
  final StreamController<WsEvent> ws;

  CaptureProgressNotifier get progress =>
      container.read(captureProgressProvider.notifier);
}

Future<_Rig> _pumpTab(WidgetTester tester, {AraServer? server}) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final ws = StreamController<WsEvent>.broadcast();
  addTearDown(ws.close);
  final container = ProviderContainer(
    overrides: [
      activeServerProvider.overrideWithValue(server),
      // No real socket: the tab's WS-driven state is fed from [ws].
      wsEventStreamProvider.overrideWith((ref) => null),
      wsEventsProvider.overrideWith((ref) => ws.stream),
      wsConnectionStateProvider.overrideWith(
        (ref) => Stream.value(WsConnectionState.connected),
      ),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ImagingTab())),
    ),
  );
  await tester.pump();
  return _Rig(container, ws);
}

/// Unmount first so the banner ticker and the guiding strip's poll are
/// cancelled before the pending-timer check, then drop the container (which
/// cancels the exposure activity's watchdog).
Future<void> _teardown(WidgetTester tester, _Rig rig) async {
  rig.progress.reset();
  await tester.pumpWidget(const SizedBox());
  rig.container.dispose();
  // With a server set, the rail's own providers (equipment status, …) fired
  // requests from the fake-async zone, which never reach the socket; run
  // the clock past Dio's 3 s connect timeout so they fail out.
  await tester.pump(const Duration(seconds: 5));
}

final _banner = find.text('Exposing · Light');

/// A loopback daemon stand-in: CameraExposureApi and FramesApi build their own
/// Dio, so their requests have to reach a socket. The test binding mocks every
/// HttpClient to answer 400, so this lifts that for the calling test only.
Future<HttpServer> _loopback(
  WidgetTester tester,
  Future<void> Function(HttpRequest req) handle,
) async {
  final savedHttp = HttpOverrides.current;
  HttpOverrides.global = null;
  addTearDown(() => HttpOverrides.global = savedHttp);
  final server = (await tester.runAsync(() async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen(handle);
    return s;
  }))!;
  addTearDown(() => server.close(force: true));
  return server;
}

/// Taps Take One with real I/O, then pumps until the card leaves the
/// capturing phases or [limit] of wall time has passed.
Future<void> _takeOneUntilSettled(
  WidgetTester tester,
  _Rig rig, {
  Duration limit = const Duration(seconds: 4),
}) async {
  await tester.runAsync(() => tester.tap(find.text('Take One')));
  final deadline = DateTime.now().add(limit);
  do {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  } while (rig.container.read(captureProgressProvider).isCapturing &&
      DateTime.now().isBefore(deadline));
  await tester.pump();
}

void main() {
  testWidgets('the Live tab has the flip timer, also while Take One captures', (
    tester,
  ) async {
    final rig = await _pumpTab(tester);
    expect(find.byType(FlipTimerBanner), findsOneWidget);
    rig.progress.beginExposing(const Duration(seconds: 30));
    await tester.pump();
    expect(find.byType(FlipTimerBanner), findsOneWidget);
    await _teardown(tester, rig);
  });

  testWidgets('Standard: a tap on the picture hides the rail, the header and the guiding strip; the status stays in the corner, and another tap brings them back', (tester) async {
    final rig = await _pumpTab(tester);
    rig.container.read(lastCapturedFrameIdProvider.notifier).set('frame');
    rig.ws.add(_started('seq-1', 300));
    await tester.pump();
    await tester.pump();
    final picture = find.byKey(const Key('live-picture'));
    expect(find.text('Take One'), findsOneWidget);
    expect(find.byType(GuidingStrip), findsOneWidget);
    expect(find.text('Imaging'), findsOneWidget);

    await tester.tap(picture);
    await tester.pump(kDoubleTapTimeout);
    await tester.pump();
    expect(find.text('Take One'), findsNothing);
    expect(find.byType(GuidingStrip), findsNothing);
    expect(find.text('Imaging'), findsNothing);
    expect(find.byKey(const Key('live-clean-status')), findsOneWidget);
    expect(find.text('300 s'), findsOneWidget);
    expect(find.text('Tap the picture to bring the controls back'), findsOneWidget);
    // Hidden, not gone: what was typed in them stays.
    expect(find.byType(GuidingStrip, skipOffstage: false), findsOneWidget);

    await tester.tap(picture);
    await tester.pump(kDoubleTapTimeout);
    await tester.pump();
    expect(find.text('Take One'), findsOneWidget);
    expect(find.byType(GuidingStrip), findsOneWidget);
    expect(find.byKey(const Key('live-clean-status')), findsNothing);
    await _teardown(tester, rig);
  });

  testWidgets('Standard: with no picture yet a tap keeps the controls', (tester) async {
    final rig = await _pumpTab(tester);
    await tester.tap(find.byKey(const Key('live-picture')));
    await tester.pump(kDoubleTapTimeout);
    await tester.pump();
    expect(find.text('Take One'), findsOneWidget);
    expect(find.text('Tap the picture to bring the controls back'), findsNothing);
    await _teardown(tester, rig);
  });

  testWidgets('the guiding strip is sized from the Live tab height', (tester) async {
    final rig = await _pumpTab(tester);
    final tab = tester.getSize(find.byType(ImagingTab)).height;
    final strip = tester.widget<GuidingStrip>(find.byType(GuidingStrip));
    expect(strip.graphHeight, GuidingStrip.graphHeightFor(tab));
    expect(strip.graphHeight, isNot(GuidingStrip.defaultGraphHeight));
    await _teardown(tester, rig);
  });

  testWidgets('the rail exposure timer shows for a daemon exposure, and '
      'steps aside while Take One is capturing', (tester) async {
    final rig = await _pumpTab(tester);
    rig.ws.add(_started('seq-1', 120));
    await tester.pump();
    await tester.pump();
    expect(rig.container.read(exposureActivityProvider), isNotNull);
    expect(
      _banner,
      findsOneWidget,
      reason: 'a sequence sub with no Take One gets the rail timer',
    );

    rig.progress.beginExposing(const Duration(seconds: 10));
    await tester.pump();
    expect(
      find.text('Exposing 10s… 0%'),
      findsOneWidget,
      reason: "Take One's own card is up",
    );
    expect(
      _banner,
      findsNothing,
      reason: 'the banner hides while Take One is capturing',
    );

    rig.progress.reset();
    await tester.pump();
    expect(
      _banner,
      findsOneWidget,
      reason: 'and returns once Take One is no longer capturing',
    );

    await _teardown(tester, rig);
  });

  testWidgets('a successful Cancel clears the exposure activity so the '
      'banner does not take over the aborted sub', (tester) async {
    // A real loopback daemon stand-in: CameraExposureApi builds its own Dio,
    // so the abort POST has to reach a socket. The test binding mocks every
    // HttpClient to answer 400, so lift that for this test only.
    final savedHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = savedHttp);
    final hits = <String>[];
    final server = (await tester.runAsync(() async {
      final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      s.listen((req) async {
        hits.add('${req.method} ${req.uri.path}');
        req.response.statusCode = req.uri.path == _abortPath
            ? HttpStatus.ok
            : HttpStatus.notFound;
        await req.response.close();
      });
      return s;
    }))!;
    addTearDown(() => server.close(force: true));

    final rig = await _pumpTab(
      tester,
      server: AraServer(hostname: '127.0.0.1', port: server.port),
    );
    // A Take One in flight: the daemon announced the exposure and the card is
    // counting it down.
    rig.ws.add(_started('take-one-1', 30));
    rig.progress.beginExposing(const Duration(seconds: 30));
    await tester.pump();
    await tester.pump();
    expect(rig.container.read(exposureActivityProvider), isNotNull);
    expect(_banner, findsNothing);

    // Tapped inside runAsync so the abort POST runs on real I/O; then pump
    // until the cancel handler has finished with the response.
    await tester.runAsync(() => tester.tap(find.text('Cancel')));
    for (
      var i = 0;
      i < 250 && rig.container.read(captureProgressProvider).isCapturing;
      i++
    ) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pump();

    expect(hits, ['POST $_abortPath']);
    expect(rig.container.read(captureProgressProvider).isCapturing, isFalse);
    expect(
      find.byType(SnackBar),
      findsNothing,
      reason: 'the abort was accepted',
    );
    expect(
      rig.container.read(exposureActivityProvider),
      isNull,
      reason: 'a cancelled exposure must not leave the activity running',
    );
    expect(
      _banner,
      findsNothing,
      reason: 'the rail timer must not resume counting the aborted sub',
    );

    await _teardown(tester, rig);
  });

  testWidgets('Take One with no storage disk shows the daemon\'s refusal '
      'at once (#1450)', (tester) async {
    final hits = <String>[];
    final server = await _loopback(tester, (req) async {
      hits.add('${req.method} ${req.uri.path}');
      req.response
        ..statusCode = HttpStatus.conflict
        ..headers.contentType =
            ContentType('application', 'problem+json', charset: 'utf-8')
        ..write(jsonEncode({
          'title': 'store_unavailable',
          'status': 409,
          'detail': _noDisk,
        }));
      await req.response.close();
    });
    final rig = await _pumpTab(
      tester,
      server: AraServer(hostname: '127.0.0.1', port: server.port),
    );

    await _takeOneUntilSettled(tester, rig);

    expect(hits, ['POST $_exposurePath'], reason: 'no frame poll after a 409');
    final progress = rig.container.read(captureProgressProvider);
    expect(progress.phase, CapturePhase.failed);
    expect(progress.error, _noDisk);
    expect(find.text(_noDisk), findsOneWidget);

    await _teardown(tester, rig);
  });

  testWidgets('Take One onto a full disk shows the words of the app', (tester) async {
    final server = await _loopback(tester, (req) async {
      req.response
        ..statusCode = HttpStatus.conflict
        ..headers.contentType =
            ContentType('application', 'problem+json', charset: 'utf-8')
        ..write(jsonEncode({
          'title': 'The storage disk is full',
          'status': 409,
          'reason': 'storage-full',
          'free_gb': 0.4,
          'detail': 'THE DAEMON SENTENCE',
        }));
      await req.response.close();
    });
    final rig = await _pumpTab(
      tester,
      server: AraServer(hostname: '127.0.0.1', port: server.port),
    );

    await _takeOneUntilSettled(tester, rig);

    final said = lookupAppLocalizations(const Locale('en')).refusalStorageFull('0.4');
    expect(rig.container.read(captureProgressProvider).error, said);
    expect(find.text(said), findsOneWidget);

    await _teardown(tester, rig);
  });

  testWidgets('a frame the daemon fails ends the Take One wait with its '
      'reason, even when the failure beats the 202 (#1450)', (tester) async {
    late _Rig rig;
    final polls = <String>[];
    final server = await _loopback(tester, (req) async {
      if (req.method == 'POST' && req.uri.path == _exposurePath) {
        // The store went away between the 202 and the capture: the daemon's
        // pre-capture check fails the frame before this reply goes out.
        rig.ws.add(WsEvent(
          type: 'camera.exposure_failed',
          ts: DateTime.utc(2026, 10, 27),
          seq: 2,
          payload: {'frame_id': 'f-1', 'kind': 'light', 'reason': _noDisk},
        ));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        req.response
          ..statusCode = HttpStatus.accepted
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'frame_id': 'f-1',
            'exposure_sec': 30,
            'captured_at': '2026-10-27T21:00:00Z',
          }));
      } else {
        polls.add(req.uri.path);
        req.response.statusCode = HttpStatus.notFound;
      }
      await req.response.close();
    });
    rig = await _pumpTab(
      tester,
      server: AraServer(hostname: '127.0.0.1', port: server.port),
    );

    await _takeOneUntilSettled(tester, rig);

    final progress = rig.container.read(captureProgressProvider);
    expect(progress.phase, CapturePhase.failed,
        reason: 'ended by the failed event, not the exposure + 20 s timeout');
    expect(progress.error, _noDisk);
    expect(polls, isEmpty, reason: 'the failure was known before the first poll');

    await _teardown(tester, rig);
  });
}
