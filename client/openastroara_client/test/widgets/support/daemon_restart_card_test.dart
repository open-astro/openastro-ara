import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/server_maintenance_api.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/support/daemon_restart_card.dart';

import '../../support/real_fonts.dart';

const _onIdle = '/api/v1/server/restart-on-idle';
const _state = '/api/v1/server/state';

/// The rig's restart routes, answering as Ara Server does.
class _Rig implements HttpClientAdapter {
  /// A restart waits: what its state says.
  bool waits = false;

  /// Something runs on it, so a restart has to wait.
  bool runs = true;

  /// False: from before the answer had a `status` (#1951).
  bool saysStatus = true;

  /// The next answer to this method and path does not come until it completes.
  /// It still says how it was when asked.
  final holds = <String, Completer<void>>{};

  /// Answers 500 to this method and path.
  final fails = <String>{};

  /// Every request, in order.
  final asked = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final what = '${options.method} ${options.path}';
    asked.add(what);
    final ok = !fails.contains(what);
    final (code, body) = switch (what) {
      _ when !ok => (500, null),
      'GET $_state' => (200, {
        'pending_restart': waits
            ? {
                'reason': 'operator_requested',
                'requested_utc': '2026-12-25T21:00:00Z',
                'planned_at_utc': null,
                'restart_on_idle': true,
              }
            : null,
      }),
      'POST $_onIdle' => (202, {
        'operation_type': 'server.restart-on-idle',
        if (saysStatus) 'status': runs ? 'queued' : 'restarting',
      }),
      'POST /api/v1/server/restart' => (202, <String, Object?>{}),
      'DELETE $_onIdle' => (204, null),
      _ => throw StateError('no route for $what'),
    };
    if (ok && what == 'POST $_onIdle') waits = runs;
    if (ok && what == 'DELETE $_onIdle') waits = false;
    await holds.remove(what)?.future;
    return ResponseBody.fromString(
      body == null ? '' : jsonEncode(body),
      code,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Link extends Notifier<bool> {
  @override
  bool build() => true;
  void set(bool up) => state = up;
}

final _link = NotifierProvider<_Link, bool>(_Link.new);

/// The page with the card on it, open at the rig.
class _Page {
  _Page(this.tester, this.rig);

  final WidgetTester tester;
  final _Rig rig;
  final _events = StreamController<WsEvent>.broadcast();

  static Future<_Page> open(
    WidgetTester tester,
    _Rig rig, {
    Locale locale = const Locale('en'),
    double text = 1,
    bool settle = true,
  }) async {
    final page = _Page(tester, rig);
    addTearDown(page._events.close);
    final api = ServerMaintenanceApi(
      const AraServer(hostname: 'rig.local', port: 5555),
      dio: Dio(BaseOptions(baseUrl: 'http://rig.local:5555'))
        ..httpClientAdapter = rig,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverMaintenanceApiProvider.overrideWithValue(api),
          wsEventsProvider.overrideWith((ref) => page._events.stream),
          serverLinkUpProvider.overrideWith((ref) => ref.watch(_link)),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery.withClampedTextScaling(
            minScaleFactor: text,
            maxScaleFactor: text,
            child: const Scaffold(
              body: SingleChildScrollView(child: DaemonRestartCard()),
            ),
          ),
        ),
      ),
    );
    settle ? await tester.pumpAndSettle() : await tester.pump();
    return page;
  }

  ProviderContainer get container => ProviderScope.containerOf(
    tester.element(find.byType(DaemonRestartCard)),
  );

  Future<void> press(String button) async {
    await tester.tap(find.widgetWithText(OutlinedButton, button));
    await tester.pumpAndSettle();
  }

  Future<void> hear(String type) async {
    _events.add(
      WsEvent(
        type: type,
        ts: DateTime.utc(2026, 12, 25, 21),
        seq: 1,
        payload: const {'reason': 'operator_requested'},
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> link({required bool up}) async {
    container.read(_link.notifier).set(up);
    await tester.pumpAndSettle();
  }

  void expectQueued() {
    expect(find.text('Restarts when the rig is idle'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Cancel'), findsOneWidget);
    expect(find.text('Restart when idle'), findsNothing);
    _expectRestartNow();
  }

  void expectNotQueued() {
    expect(find.text('Restarts when the rig is idle'), findsNothing);
    expect(find.text('Cancel'), findsNothing);
    expect(_enabled('Restart when idle'), isTrue);
    _expectRestartNow();
  }

  void _expectRestartNow() => expect(_enabled('Restart now…'), isTrue);

  bool _enabled(String button) => tester
      .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, button))
      .enabled;
}

void main() {
  setUpAll(loadRealFonts);

  testWidgets('a restart that waits shows as queued, with Cancel', (
    tester,
  ) async {
    final page = await _Page.open(tester, _Rig());
    page.expectNotQueued();

    await page.press('Restart when idle');

    expect(page.rig.asked, contains('POST $_onIdle'));
    page.expectQueued();
    expect(
      find.text('Queued — the server restarts when the rig is idle.'),
      findsOneWidget,
    );
  });

  testWidgets('a restart that starts at once is not called queued', (
    tester,
  ) async {
    final page = await _Page.open(tester, _Rig()..runs = false);

    await page.press('Restart when idle');

    page.expectNotQueued();
    expect(find.textContaining('Queued'), findsNothing);
    expect(find.text('Restart requested — reconnecting…'), findsOneWidget);
  });

  testWidgets('Cancel sends the DELETE and the card is as before', (
    tester,
  ) async {
    final page = await _Page.open(tester, _Rig());
    await page.press('Restart when idle');

    await page.press('Cancel');

    expect(page.rig.asked.last, 'DELETE $_onIdle');
    page.expectNotQueued();
  });

  testWidgets(
    'a restart queued earlier, or by another device, shows when the page opens',
    (tester) async {
      final page = await _Page.open(tester, _Rig()..waits = true);

      page.expectQueued();
      expect(page.rig.asked, ['GET $_state']);
    },
  );

  testWidgets('a restart that another device queues shows at once', (
    tester,
  ) async {
    final page = await _Page.open(tester, _Rig());

    await page.hear('server.restart_pending');

    page.expectQueued();
  });

  testWidgets('a restart that has to wait after all shows again, with Cancel', (
    tester,
  ) async {
    final page = await _Page.open(tester, _Rig()..runs = false);
    await page.press('Restart when idle');
    await page.hear('server.restart_imminent');
    page.expectNotQueued();

    // New work started in the seconds before the restart.
    await page.hear('server.restart_pending');

    page.expectQueued();
  });

  for (final (what, event) in [
    ('was cancelled', 'server.restart_cancelled'),
    ('restarts', 'server.restart_imminent'),
  ]) {
    testWidgets('the queued line goes when the rig says it $what', (
      tester,
    ) async {
      final page = await _Page.open(tester, _Rig()..waits = true);
      page.expectQueued();

      await page.hear(event);

      page.expectNotQueued();
    });
  }

  testWidgets('an older rig without the status field still says queued', (
    tester,
  ) async {
    final page = await _Page.open(tester, _Rig()..saysStatus = false);

    await page.press('Restart when idle');

    page.expectQueued();
  });

  testWidgets('a failed Cancel says so and stays queued', (tester) async {
    final rig = _Rig()
      ..waits = true
      ..fails.add('DELETE $_onIdle');
    final page = await _Page.open(tester, rig);

    await page.press('Cancel');

    expect(find.textContaining("Couldn't cancel the restart"), findsOneWidget);
    page.expectQueued();
  });

  testWidgets('a failed Restart when idle says so and is not queued', (
    tester,
  ) async {
    final page = await _Page.open(tester, _Rig()..fails.add('POST $_onIdle'));

    await page.press('Restart when idle');

    expect(find.textContaining("Couldn't restart your rig"), findsOneWidget);
    page.expectNotQueued();
  });

  testWidgets('Restart now asks first, also while a restart waits', (
    tester,
  ) async {
    final page = await _Page.open(tester, _Rig()..waits = true);

    await page.press('Restart now…');
    expect(find.text('Restart the server now?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(page.rig.asked, ['GET $_state']);
    page.expectQueued();

    await page.press('Restart now…');
    await tester.tap(find.widgetWithText(FilledButton, 'Restart now'));
    await tester.pumpAndSettle();

    expect(page.rig.asked.last, 'POST /api/v1/server/restart');
    expect(find.text('Restart requested — reconnecting…'), findsOneWidget);
  });

  testWidgets('both buttons work while the rig is asked what waits', (
    tester,
  ) async {
    final held = Completer<void>();
    final rig = _Rig()..holds['GET $_state'] = held;
    final page = await _Page.open(tester, rig, settle: false);
    page.expectNotQueued();

    // Pressed meanwhile: the slower read, from before the press, does not undo it.
    await page.press('Restart when idle');
    page.expectQueued();
    held.complete();
    await tester.pumpAndSettle();

    page.expectQueued();
  });

  testWidgets('what the rig says meanwhile counts more than a slower read', (
    tester,
  ) async {
    final held = Completer<void>();
    final rig = _Rig()
      ..waits = true
      ..holds['GET $_state'] = held;
    final page = await _Page.open(tester, rig, settle: false);

    await page.hear('server.restart_cancelled');
    held.complete();
    await tester.pumpAndSettle();

    page.expectNotQueued();
  });

  testWidgets(
    'a wait that ends before its own answer arrives is not shown as queued',
    (tester) async {
      final held = Completer<void>();
      final rig = _Rig()..holds['POST $_onIdle'] = held;
      final page = await _Page.open(tester, rig);
      await page.press('Restart when idle');

      await page.hear('server.restart_pending');
      await page.hear('server.restart_imminent');
      held.complete();
      await tester.pumpAndSettle();

      page.expectNotQueued();
    },
  );

  testWidgets('the rig is asked again when the link is back', (tester) async {
    final page = await _Page.open(tester, _Rig()..waits = true);
    page.expectQueued();

    // It restarted while nobody heard it.
    await page.link(up: false);
    page.rig.waits = false;
    await page.link(up: true);

    page.expectNotQueued();
  });

  testWidgets('a cancel that came while another page covered the card counts', (
    tester,
  ) async {
    final page = await _Page.open(tester, _Rig()..waits = true);
    // The rest of the app listens on.
    page.container.listen(wsEventsProvider, (_, _) {});
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      ),
    );
    await tester.pumpAndSettle();

    page.rig.waits = false;
    await page.hear('server.restart_cancelled');
    await page.hear('frame.complete');
    navigator.pop();
    await tester.pumpAndSettle();

    page.expectNotQueued();
  });

  testWidgets('a failed read says so and leaves both buttons', (tester) async {
    final rig = _Rig()..fails.add('GET $_state');
    final page = await _Page.open(tester, rig, settle: false);
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.textContaining("Couldn't check whether a restart is waiting"),
      findsOneWidget,
    );
    page.expectNotQueued();

    // It tries again by itself.
    rig
      ..fails.clear()
      ..waits = true;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.textContaining("Couldn't"), findsNothing);
    page.expectQueued();
  });

  for (final locale in [const Locale('en'), const Locale('pt', 'BR')]) {
    testWidgets('the queued card fits a small phone at 2x text, in $locale', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(320, 568)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await _Page.open(tester, _Rig()..waits = true, locale: locale, text: 2);

      // Both the waiting line's Cancel and Restart now, whole and in reach.
      expect(find.byType(OutlinedButton), findsNWidgets(2));
      for (final button in find.byType(OutlinedButton).evaluate()) {
        final box = tester.getRect(find.byWidget(button.widget));
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(320));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
