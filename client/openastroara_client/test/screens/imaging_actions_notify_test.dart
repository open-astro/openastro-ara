import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/imaging_actions.dart';
import 'package:openastroara/services/live_view_api.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/state/imaging/capture_progress_state.dart';
import 'package:openastroara/state/imaging/live_view_frame_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/saved_server_state.dart';

class _Prefs extends SimpleModePrefsService {
  _Prefs(this.value);
  final bool value;
  @override
  Future<bool> load() async => value;
  @override
  Future<void> save(bool enabled) async {}
}

/// A rig that will not start Live View.
class _NoLiveView implements LiveViewClient {
  @override
  Future<void> start({required double exposureSec, int? gain, int binX = 2, int binY = 2}) async {
    final options = RequestOptions(path: '/liveview/start');
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.badResponse,
      response: Response(
        requestOptions: options,
        statusCode: 409,
        data: {'detail': 'Live View is already running.'},
      ),
    );
  }

  @override
  Future<bool> isActive() async => false;
  @override
  Future<void> stop() async {}
  @override
  Future<LiveFrame?> fetchFrame({void Function()? onBytes}) async => null;
  @override
  void close() {}
}

Future<ProviderContainer> _pump(WidgetTester tester, {required bool simple, AraServer? server, Locale? locale}) async {
  final c = ProviderContainer(overrides: [
    simpleModePrefsProvider.overrideWithValue(_Prefs(simple)),
    // Simple Mode shows only with the Experimental switch on too.
    simpleModeFeaturePrefsProvider.overrideWithValue(_Prefs(true)),
    activeServerProvider.overrideWithValue(server),
    liveViewApiFactoryProvider.overrideWithValue((_) => _NoLiveView()),
  ]);
  addTearDown(c.dispose);
  await c.read(simpleModeProvider.future);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: c,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Consumer(
          builder: (context, ref, _) => Column(
            children: [
              TextButton(
                onPressed: () => takeOne(context, ref),
                child: const Text('Take One'),
              ),
              TextButton(
                onPressed: () => toggleLiveView(context, ref, true),
                child: const Text('Loop'),
              ),
              TextButton(
                onPressed: () => cancelCapture(context, ref),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    ),
  ));
  return c;
}

void main() {
  for (final (simple, look) in [(true, 'Simple'), (false, 'Standard')]) {
    testWidgets('Take One with no rig answers in Brazilian Portuguese, $look (#1751)', (tester) async {
      final c = await _pump(tester, simple: simple, locale: const Locale('pt', 'BR'));
      await tester.tap(find.text('Take One'));
      await tester.pump(const Duration(milliseconds: 10));
      const says = 'Sem conexão com um servidor.';
      if (simple) {
        expect(c.read(simpleMessagesProvider).single.title, says);
      } else {
        expect(find.text(says), findsOneWidget);
      }
    });
  }

  testWidgets("Live View the rig refuses says the rig's own reason, not a status code", (tester) async {
    final c = await _pump(tester, simple: true, server: const AraServer(hostname: 'h', port: 5555));
    await tester.tap(find.text('Loop'));
    await tester.pump(const Duration(milliseconds: 10));
    expect(c.read(simpleMessagesProvider).single.detail, 'Live View is already running.');
  });

  for (final (simple, look, locale, says) in [
    (true, 'Simple', null, 'No camera is connected. Connect one in Camera settings, then try again.'),
    (false, 'Standard in Brazilian Portuguese', const Locale('pt', 'BR'), 'Nenhuma câmera está conectada. Conecte uma'),
  ]) {
    testWidgets('a Cancel the rig refuses because no camera is connected says so, $look (#2366)', (tester) async {
      // CameraExposureApi builds its own Dio, so the request has to reach a socket.
      final savedHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = savedHttp);
      final hits = <String>[];
      final rig = (await tester.runAsync(() => HttpServer.bind(InternetAddress.loopbackIPv4, 0)))!;
      addTearDown(() => rig.close(force: true));
      rig.listen((req) async {
        hits.add('${req.method} ${req.uri.path}');
        req.response
          ..statusCode = HttpStatus.conflict
          ..headers.contentType = ContentType('application', 'problem+json')
          ..write(jsonEncode({'reason': 'no-camera', 'title': 'A human title', 'detail': "The rig's English sentence."}));
        await req.response.close();
      });
      final c = await _pump(tester, simple: simple, locale: locale, server: AraServer(hostname: '127.0.0.1', port: rig.port));
      final progress = c.read(captureProgressProvider.notifier)..beginExposing(const Duration(seconds: 30));

      await tester.runAsync(() => tester.tap(find.text('Cancel')));
      bool told() => simple ? c.read(simpleMessagesProvider).isNotEmpty : find.byType(SnackBar).evaluate().isNotEmpty;
      for (var i = 0; i < 250 && !told(); i++) {
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }

      expect(hits, contains('POST /api/v1/equipment/camera/exposure/abort'));
      if (simple) {
        expect(c.read(simpleMessagesProvider).single.title, contains(says));
      } else {
        expect(find.textContaining(says), findsOneWidget);
      }
      progress.reset();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  // No server saved in a test: Take One can't go anywhere.
  testWidgets('Take One with no rig: an error pill in Simple Mode', (tester) async {
    final c = await _pump(tester, simple: true);
    await tester.tap(find.text('Take One'));
    await tester.pump(const Duration(milliseconds: 10));
    final m = c.read(simpleMessagesProvider).single;
    expect(m.kind, SimpleMessageKind.error);
    expect(m.title, 'Not connected to a server.');
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('Take One with no rig: the full UI keeps its plain snackbar', (tester) async {
    final c = await _pump(tester, simple: false);
    await tester.tap(find.text('Take One'));
    await tester.pump(const Duration(milliseconds: 10));
    expect(c.read(simpleMessagesProvider), isEmpty);
    expect(find.text('Not connected to a server.'), findsOneWidget);
    expect(tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor, isNull, reason: 'not red, as before');
  });
}
