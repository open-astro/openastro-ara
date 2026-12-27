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
  Future<LiveFrame?> fetchFrame() async => null;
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
