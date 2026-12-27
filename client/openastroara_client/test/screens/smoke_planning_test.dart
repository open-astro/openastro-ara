import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/main.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/screens/first_run_screen.dart';
import 'package:openastroara/services/client_error_log.dart';
import 'package:openastroara/smoke_planning.dart';
import 'package:openastroara/state/sky_atlas/sky_page_state.dart';

import '../both_looks/looks.dart';

/// Every address outside this computer the app asks for.
class _Outside extends HttpOverrides {
  final asked = <Uri>[];
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(asked);
}

class _Client implements HttpClient {
  _Client(this.asked);
  final List<Uri> asked;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (url.host != '127.0.0.1') asked.add(url);
    throw const SocketException('no network here');
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// CI starts the Linux app with `--smoke-planning` and looks at its picture
/// (`scripts/linux-smoke.sh`, #1202). Only the build made for that
/// (`--dart-define=ARA_SMOKE=true`) knows the argument.
void main() {
  setUpAll(prepareLooks);

  testWidgets('the smoke start opens Planning over a made-up site with no rig and no network', (tester) async {
    final outside = _Outside();
    HttpOverrides.global = outside;
    final window = SkyPageNotifier.ownWindow;
    SkyPageNotifier.ownWindow = true;
    addTearDown(() => SkyPageNotifier.ownWindow = window);
    final loaded = <Uri>[];
    var visible = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('org.openastro.openastroara/planetarium'),
      (call) async {
        final a = call.arguments as Map;
        if (call.method == 'setUrl') loaded.add(Uri.parse(a['url'] as String));
        if (call.method == 'setVisible') visible = a['visible'] as bool;
        return null;
      },
    );

    await tester.pumpWidget(SmokePlanning(errorLog: ClientErrorLog()));
    await settle(tester);

    expect(find.byType(AppShell), findsOneWidget);
    expect(visible || !Platform.isLinux, isTrue, reason: 'the sky shows');
    final page = loaded.single.queryParameters;
    expect((page['lat'], page['lon'], page['api']), ('40.0', '0.0', ''));
    expect(find.byType(FirstRunScreen), findsNothing, reason: 'it looks for a rig');
    expect(outside.asked, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('the smoke start with an alarm shows the safety alert over Planning', (tester) async {
    HttpOverrides.global = _Outside();
    await tester.pumpWidget(SmokePlanning(errorLog: ClientErrorLog(), alarm: true));
    await settle(tester);
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.text('SAFETY ALERT'), findsOneWidget);
    await tester.tap(find.text('Silence alarm'));
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
  });

  test('the app people get does not know the smoke argument', () {
    final root = rootFor(['--smoke-planning', '--smoke-alarm'], ClientErrorLog());
    expect(root, isNot(isA<SmokePlanning>()));
    expect(((root as ProviderScope).child as OpenAstroAraApp).home, isNull);
  });
}
