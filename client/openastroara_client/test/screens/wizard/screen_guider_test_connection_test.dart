import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/screens/wizard/wizard_screens.dart';
import 'package:openastroara/services/guider_api.dart';
import 'package:openastroara/state/guider/guider_state.dart';

/// The connection under test is DAEMON→OpenAstro Guider (the SBC's network), so the fake
/// records what host:port the daemon was asked to reach and scripts the
/// resulting link state.
class _FakeGuider implements GuiderClient {
  String? lastHost;
  int? lastPort;
  bool connectedAfter = true;
  Object? refusal;

  @override
  Future<void> connect(
      {String host = kDefaultGuiderHost, int port = kDefaultGuiderPort}) async {
    lastHost = host;
    lastPort = port;
    if (refusal case final e?) throw e;
  }

  @override
  Future<GuiderStatus?> getStatus() async => GuiderStatus(
        name: 'OpenAstro Guider',
        connectionState: connectedAfter
            ? GuiderConnectionState.connected
            : GuiderConnectionState.disconnected,
        runtimeState: GuiderRuntimeState.stopped,
      );

  @override
  void noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  Future<void> pump(WidgetTester tester, GuiderClient? api,
      {Locale locale = const Locale('en')}) async {
    final container = ProviderContainer(overrides: [
      guiderApiProvider.overrideWithValue(api),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: Builder(builder: (c) => wizardScreenBuilders[4]!(c)))),
    ));
    await tester.pump();
  }

  testWidgets('Test connection asks the DAEMON to reach the entered host:port',
      (tester) async {
    final api = _FakeGuider();
    await pump(tester, api);

    // The user's SBC case: OpenAstro Guider on another machine, non-default port.
    await tester.enterText(find.byType(TextField).first, 'sbc.local:8080');
    await tester.ensureVisible(find.text('Test connection'));
    await tester.tap(find.text('Test connection'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(api.lastHost, 'sbc.local');
    expect(api.lastPort, 8080);
    expect(find.textContaining('Connected to OpenAstro Guider at sbc.local:8080'),
        findsOneWidget);
  });

  testWidgets('an unreachable OpenAstro Guider reports a hint instead of hanging',
      (tester) async {
    final api = _FakeGuider()..connectedAfter = false;
    await pump(tester, api);

    await tester.ensureVisible(find.text('Test connection'));
    await tester.tap(find.text('Test connection'));
    // The poll gives up after 20 × 500 ms.
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();

    expect(api.lastPort, 4400, reason: 'blank field falls back to the default');
    // The guider has no screens of its own, so no menu to send the user to.
    expect(
      find.text('No OpenAstro Guider answered at localhost:4400 within 10 s. '
          'Check that OpenAstro Guider is running on that machine.'),
      findsOneWidget,
    );
  });

  testWidgets('offline explains the server does the talking', (tester) async {
    await pump(tester, null);
    await tester.ensureVisible(find.text('Test connection'));
    await tester.tap(find.text('Test connection'));
    await tester.pumpAndSettle();
    expect(find.textContaining('the server is what talks to OpenAstro Guider'),
        findsOneWidget);
  });

  group('in Brazilian Portuguese (#1751)', () {
    Future<void> test(WidgetTester tester, GuiderClient? api) async {
      await pump(tester, api, locale: const Locale('pt', 'BR'));
      await tester.ensureVisible(find.text('Testar conexão'));
      await tester.tap(find.text('Testar conexão'));
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
    }

    testWidgets('a guider that does not answer says so in Portuguese', (tester) async {
      await test(tester, _FakeGuider()..connectedAfter = false);
      expect(find.text('Nenhum OpenAstro Guider respondeu em localhost:4400 em 10 s. Verifique se o OpenAstro Guider está em execução nessa máquina.'), findsOneWidget);
    });

    testWidgets('a guider that answers says so in Portuguese', (tester) async {
      await test(tester, _FakeGuider());
      expect(find.text('Conectado ao OpenAstro Guider em localhost:4400.'), findsOneWidget);
    });

    testWidgets('a rig that does not answer is wholly in Portuguese', (tester) async {
      await test(
        tester,
        _FakeGuider()
          ..refusal = DioException(
            requestOptions: RequestOptions(path: '/api/v1/equipment/guider/connect'),
            type: DioExceptionType.receiveTimeout,
          ),
      );
      expect(find.text('Não foi possível falar com o OpenAstro Guider em localhost:4400 — seu setup demorou demais para responder. Ele pode estar ocupado; tente de novo em instantes.'), findsOneWidget);
    });

    testWidgets('no rig is said in Portuguese', (tester) async {
      await test(tester, null);
      expect(find.text('Sem conexão com um servidor — é o servidor que fala com o OpenAstro Guider.'), findsOneWidget);
    });
  });
}
