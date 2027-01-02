import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/app_version.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/first_run_screen.dart';
import 'package:openastroara/services/last_rig_service.dart';
import 'package:openastroara/services/remote_rig_service.dart';
import 'package:openastroara/services/server_api.dart';
import 'package:openastroara/services/server_discovery_service.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/services/multicast_lock.dart';
import 'package:openastroara/state/remote_rig_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/server_state.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/widgets/adaptive_controls.dart';

/// Counts the cache resets the screen asks for; discovery yields [rigs].
class _FakeDiscovery extends ServerDiscoveryService {
  _FakeDiscovery([this.rigs = const []]);
  final List<AraServer> rigs;
  int resets = 0;
  final blocked = ValueNotifier<bool>(false);

  @override
  Stream<AraServer> discover() => Stream.fromIterable(rigs);

  @override
  void resetSweepCache() => resets++;

  @override
  ValueListenable<bool> get localNetworkBlocked => blocked;
}

/// In-memory last rig.
class _MemLastRig extends LastRigService {
  _MemLastRig([this.rig]);
  LastRig? rig;
  int saves = 0;
  String? get name => rig?.name;
  @override
  Future<LastRig?> load() async => rig;
  @override
  Future<void> save(LastRig rig) async {
    saves++;
    this.rig = rig;
  }
}

/// In-memory remembered Tailscale names.
class _MemRemote extends RemoteRigService {
  _MemRemote([this.rigs = const []]);
  List<RemoteRig> rigs;
  @override
  Future<List<RemoteRig>> load() async => rigs;
  @override
  Future<void> save(List<RemoteRig> rigs) async => this.rigs = rigs;
}

/// ALP-4890: the scan screen with a remembered rig and a handshake that
/// answers with the rig's nickname, without a network.
Future<ProviderContainer> _scan(WidgetTester tester, List<AraServer> rigs, _MemLastRig last,
    {bool chooser = false, Locale? locale, Future<ServerInfo> Function()? answer, _MemRemote? remote}) async {
  FlutterSecureStorage.setMockInitialValues({});
  final container = ProviderContainer(overrides: [
    discoveryServiceProvider.overrideWithValue(_FakeDiscovery(rigs)),
    lastRigServiceProvider.overrideWithValue(last),
    remoteRigServiceProvider.overrideWithValue(remote ?? _MemRemote()),
    serverHandshakeProvider.overrideWith((ref) async {
      final s = ref.watch(selectedServerProvider);
      if (s != null && answer != null) return answer();
      return s == null
          ? null
          : ServerInfo(name: s.mdnsName ?? s.hostname, version: '1', apiVersion: '1', uuid: 'uuid-${s.hostname}');
    }),
  ]);
  addTearDown(container.dispose);
  if (chooser) container.read(serverChooserRequestedProvider.notifier).request();
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const FirstRunScreen(),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
  return container;
}

void main() {
  testWidgets('the first-run screen is in Brazilian Portuguese', (tester) async {
    await _scan(tester, const [], _MemLastRig(), locale: const Locale('pt', 'BR'));
    expect(find.text('Conectar ao OpenAstro Ara'), findsOneWidget);
    expect(find.text('Ou adicione manualmente:'), findsOneWidget);
    expect(find.text('Connect to OpenAstro Ara'), findsNothing);
  });

  test('autoPickRig: the last rig by name, in either spelling, first found wins', () {
    const sweep = AraServer(hostname: '10.0.0.5', port: 5555, mdnsName: 'astro.lan');
    const mdns = AraServer(hostname: '10.0.0.6', port: 5555, mdnsName: 'astro-lan');
    const other = AraServer(hostname: '10.0.0.7', port: 5555, mdnsName: 'garage');
    expect(autoPickRig([other, sweep], const LastRig('astro.lan')), sweep);
    expect(autoPickRig([mdns], const LastRig('Astro.lan')), mdns);
    expect(autoPickRig([mdns, sweep], const LastRig('astro.lan')), mdns);
    expect(autoPickRig([other], const LastRig('astro.lan')), isNull);
    expect(autoPickRig([sweep], null), isNull);
    expect(autoPickRig([const AraServer(hostname: '10.0.0.8', port: 5555)], const LastRig('astro.lan')), isNull);
  });

  test('autoPickRig: a rig that says its uuid is matched on it, not on its name (#1485)', () {
    const mine = AraServer(hostname: '10.0.0.5', port: 5555, mdnsName: 'astro', uuid: 'u-mine');
    const twin = AraServer(hostname: '10.0.0.6', port: 5555, mdnsName: 'astro', uuid: 'u-twin');
    const unnamed = AraServer(hostname: '10.0.0.9', port: 5555, uuid: 'u-mine');
    const noUuid = AraServer(hostname: '10.0.0.7', port: 5555, mdnsName: 'astro');
    expect(autoPickRig([twin, mine], const LastRig('astro', uuid: 'u-mine')), mine, reason: 'two rigs, one hostname');
    expect(autoPickRig([twin], const LastRig('astro', uuid: 'u-mine')), isNull);
    expect(autoPickRig([unnamed], const LastRig('OpenAstro Ara', uuid: 'u-mine')), unnamed,
        reason: 'a rig with no nickname still comes back');
    expect(autoPickRig([noUuid], const LastRig('astro', uuid: 'u-mine')), noUuid,
        reason: 'a path that cannot say the uuid (raw multicast) falls back to the name');
    expect(autoPickRig([twin], const LastRig('astro')), twin, reason: 'a rig remembered before uuids: by name');
  });

  testWidgets('the auto-picked rig is confirmed once, however often the handshake answers (#1485)', (tester) async {
    const rig = AraServer(hostname: '10.0.0.5', port: 5555, mdnsName: 'astro');
    final last = _MemLastRig(const LastRig('astro'));
    final c = await _scan(tester, const [rig], last);
    expect(last.saves, 1);
    c.invalidate(serverHandshakeProvider);
    await tester.pump();
    await tester.pump();
    expect(last.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a confirmed rig is remembered with its uuid', (tester) async {
    const rig = AraServer(hostname: '10.0.0.5', port: 5555, mdnsName: 'astro');
    final last = _MemLastRig();
    await _scan(tester, const [rig], last);
    await tester.tap(find.text('astro'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(last.rig, const LastRig('astro', uuid: 'uuid-10.0.0.5'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ALP-4890: the last rig connects on its own when the scan finds it', (tester) async {
    const rig = AraServer(hostname: '10.0.0.5', port: 5555, mdnsName: 'astro');
    const other = AraServer(hostname: '10.0.0.7', port: 5555, mdnsName: 'garage');
    final c = await _scan(tester, const [other, rig], _MemLastRig(const LastRig('astro')));
    expect(c.read(selectedServerProvider), rig);
    expect(await c.read(savedServersProvider.future), [rig]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ALP-4890: no remembered rig, or another rig, waits for a tap; a tap remembers it', (tester) async {
    const rig = AraServer(hostname: '10.0.0.5', port: 5555, mdnsName: 'astro');
    final last = _MemLastRig(const LastRig('garage'));
    final c = await _scan(tester, const [rig], last);
    expect(c.read(selectedServerProvider), isNull);
    expect(await c.read(savedServersProvider.future), isEmpty);
    await tester.tap(find.text('astro'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(last.name, 'astro');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ALP-4890: Launchpad\'s chooser never connects on its own', (tester) async {
    const rig = AraServer(hostname: '10.0.0.5', port: 5555, mdnsName: 'astro');
    final c = await _scan(tester, const [rig], _MemLastRig(const LastRig('astro')), chooser: true);
    expect(c.read(selectedServerProvider), isNull);
    expect(await c.read(savedServersProvider.future), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // Joey's Pixel 6a, 2026-12-21: the system bars and a short screen.
  group('on a phone', () {
    const rig = AraServer(hostname: '10.0.0.5', port: 5555, mdnsName: 'astro');

    Future<Rect> phone(WidgetTester tester, Size size, EdgeInsets bars, {Future<ServerInfo> Function()? answer}) async {
      final padding = FakeViewPadding(left: bars.left, top: bars.top, right: bars.right, bottom: bars.bottom);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size
        ..padding = padding
        ..viewPadding = padding;
      addTearDown(tester.view.reset);
      await _scan(tester, const [rig], _MemLastRig(), answer: answer);
      return bars.deflateRect(Offset.zero & size);
    }

    Future<void> pick(WidgetTester tester, String name) async {
      await tester.tap(find.text(name));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    void expectInside(WidgetTester tester, Finder button, Rect clear) {
      expect(button.hitTestable(), findsOneWidget);
      final r = tester.getRect(button);
      expect(clear.expandToInclude(r), clear, reason: '$r is under a system bar of $clear');
    }

    testWidgets('held sideways, picking a rig brings Continue into view, clear of the system bars', (tester) async {
      for (final size in const [Size(914, 411), Size(844, 390)]) {
        final clear = await phone(tester, size, const EdgeInsets.only(top: 24, right: 48));
        expectInside(tester, find.widgetWithText(FilledButton, 'Use'), clear);
        await pick(tester, 'astro');
        expect(tester.takeException(), isNull, reason: '$size');
        expectInside(tester, find.text('Continue'), clear);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('picking the same rig again brings its answer back into view', (tester) async {
      final clear = await phone(tester, const Size(844, 390), const EdgeInsets.only(top: 24, right: 48));
      await pick(tester, 'astro');
      await tester.drag(find.text('Connected to astro'), const Offset(0, 170));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Continue').hitTestable(), findsNothing);
      await pick(tester, 'astro');
      expectInside(tester, find.text('Continue'), clear);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('reopened with the last rig still selected, the list stays in view', (tester) async {
      await phone(tester, const Size(844, 390), const EdgeInsets.only(top: 24, right: 48));
      final c = ProviderScope.containerOf(tester.element(find.byType(FirstRunScreen)));
      final top = tester.getTopLeft(find.text('Rigs found on your network'));
      c.read(selectedServerProvider.notifier).select(rig);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Connected to astro', skipOffstage: false), findsOneWidget);
      expect(tester.getTopLeft(find.text('Rigs found on your network')), top);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('on a narrow phone the Connecting line wraps inside its card', (tester) async {
      final answer = Completer<ServerInfo>();
      await phone(tester, const Size(320, 640), EdgeInsets.zero, answer: () => answer.future);
      await pick(tester, 'astro');
      expect(find.textContaining('Connecting to'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'a row that runs over reports it');
      answer.complete(ServerInfo(name: 'astro', version: '1', apiVersion: '1', uuid: 'u'));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a rig slow to answer shows Connecting at once, and never pulls back who scrolled away', (tester) async {
      final answer = Completer<ServerInfo>();
      final clear = await phone(tester, const Size(844, 390), const EdgeInsets.only(top: 24, right: 48),
          answer: () => answer.future);
      await pick(tester, 'astro');
      expectInside(tester, find.textContaining('Connecting to'), clear);
      await tester.drag(find.text('Or add manually:'), const Offset(0, 60));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final left = tester.getTopLeft(find.text('Or add manually:'));
      answer.complete(ServerInfo(name: 'astro', version: '1', apiVersion: '1', uuid: 'u'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Connected to astro', skipOffstage: false), findsOneWidget);
      expect(tester.getTopLeft(find.text('Or add manually:')), left);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('held upright, Continue sits above the navigation bar', (tester) async {
      final clear = await phone(tester, const Size(411, 914), const EdgeInsets.only(top: 24, bottom: 48));
      await pick(tester, 'astro');
      expectInside(tester, find.byWidgetPredicate((w) => w is FilledButton && w.onPressed != null).last, clear);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a later answer from the same rig does not scroll again', (tester) async {
      await phone(tester, const Size(844, 390), const EdgeInsets.only(top: 24, right: 48));
      await pick(tester, 'astro');
      final c = ProviderScope.containerOf(tester.element(find.byType(FirstRunScreen)));
      final shown = tester.getTopLeft(find.text('Continue'));
      await tester.drag(find.text('Connected to astro'), const Offset(0, 80));
      await tester.pump(const Duration(milliseconds: 100));
      final moved = tester.getTopLeft(find.text('Continue'));
      expect(moved.dy, greaterThan(shown.dy));
      c.invalidate(serverHandshakeProvider);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.getTopLeft(find.text('Continue')), moved);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('⟳ Rescan forgets the shared sweep before re-running discovery', (
    tester,
  ) async {
    // The PR guarantee: a daemon that went away must not replay from the
    // cached sweep onto the list when the user taps Rescan. The service-level
    // contract is covered elsewhere; this pins the screen's call to it.
    final fake = _FakeDiscovery();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [discoveryServiceProvider.overrideWithValue(fake)],
        child: const MaterialApp(home: FirstRunScreen()),
      ),
    );
    await tester.pump();
    expect(fake.resets, 0, reason: 'no reset until the user asks');

    await tester.tap(find.byTooltip('Rescan for servers'));
    await tester.pump();
    expect(fake.resets, 1);

    // Dispose the screen so its 4 s rescan timer does not outlive the test.
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pulling the list down rescans, like ⟳', (tester) async {
    final fake = _FakeDiscovery();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [discoveryServiceProvider.overrideWithValue(fake)],
        child: const MaterialApp(home: FirstRunScreen()),
      ),
    );
    await tester.pump();

    await tester.fling(find.textContaining('Looking for servers'), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(fake.resets, 1);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a Local Network block shows how to allow it, and clears',
      (tester) async {
    // #1111 — on macOS a denied Local Network prompt made every mDNS send
    // fail silently; the screen said "looking for servers" forever.
    final fake = _FakeDiscovery();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [discoveryServiceProvider.overrideWithValue(fake)],
        child: const MaterialApp(home: FirstRunScreen()),
      ),
    );
    await tester.pump();
    expect(find.textContaining('blocking local network'), findsNothing);

    fake.blocked.value = true;
    await tester.pump();
    expect(find.textContaining('blocking local network'), findsOneWidget);
    expect(find.textContaining('Adding the rig manually below'), findsOneWidget);

    fake.blocked.value = false;
    await tester.pump();
    expect(find.textContaining('blocking local network'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  // #1129: the setting lives in a different place per OS.
  testWidgets('the Local Network banner names the right settings path per platform',
      (tester) async {
    for (final (platform, needle) in [
      (TargetPlatform.iOS, 'Settings → Privacy & Security → Local Network → OpenAstro Ara'),
      (TargetPlatform.macOS, 'System Settings → Privacy & Security → Local Network'),
      (TargetPlatform.android, 'network privacy settings'),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      final fake = _FakeDiscovery();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [discoveryServiceProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: FirstRunScreen()),
        ),
      );
      fake.blocked.value = true;
      await tester.pump();
      expect(find.textContaining(needle), findsOneWidget, reason: '$platform');
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  group('a Tailscale name (#2552)', () {
    const host = 'rig.tail1234.ts.net';
    const saved = RemoteRig(host: host, port: 5555, name: 'Backyard', uuid: 'uuid-$host');
    final box = find.byType(AdaptiveCheckbox);

    Future<void> type(WidgetTester tester, String address) async {
      await tester.enterText(find.byType(TextField).first, address);
      await tester.ensureVisible(find.text('Use'));
      await tester.tap(find.text('Use'));
      await tester.pumpAndSettle();
    }

    Future<void> press(WidgetTester tester, Finder what) async {
      await tester.ensureVisible(what);
      await tester.pumpAndSettle();
      await tester.tap(what);
      await tester.pumpAndSettle();
    }

    testWidgets('is remembered only after the person ticks it, and any other address never is', (tester) async {
      final remote = _MemRemote();
      await _scan(tester, const [], _MemLastRig(), remote: remote);
      await type(tester, '192.0.2.5');
      expect(box, findsNothing);
      await type(tester, host);
      expect(tester.widget<AdaptiveCheckbox>(box).value, isFalse);
      await press(tester, find.text('Continue'));
      expect(remote.rigs, isEmpty);
      await press(tester, box);
      await press(tester, find.text('Continue'));
      expect(remote.rigs, const [RemoteRig(host: host, port: 5555, name: host, uuid: 'uuid-$host')]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('that is remembered is listed, waits for a tap, and is not asked about again', (tester) async {
      const garage = AraServer(hostname: '192.0.2.7', port: 5555, mdnsName: 'garage');
      final c = await _scan(tester, const [garage], _MemLastRig(const LastRig('Backyard', uuid: 'uuid-$host')), remote: _MemRemote([saved]));
      await tester.pump(const Duration(seconds: 5)); // a second scan, with the list read by now
      await tester.pump();
      expect(find.text('Your rigs through Tailscale'), findsOneWidget);
      expect(c.read(selectedServerProvider), isNull, reason: 'not even the last rig connects through the VPN by itself');
      await press(tester, find.text('Backyard'));
      expect(c.read(selectedServerProvider), const AraServer(hostname: host, port: 5555));
      expect(box, findsNothing);
      expect(find.textContaining('This is not the rig'), findsNothing);
      await press(tester, find.text('Continue'));
      expect(await c.read(savedServersProvider.future), const [AraServer(hostname: host, port: 5555)]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('is forgotten with one press', (tester) async {
      final remote = _MemRemote([saved]);
      await _scan(tester, const [], _MemLastRig(), remote: remote);
      await press(tester, find.byTooltip('Forget $host'));
      expect(remote.rigs, isEmpty);
      expect(find.text('Backyard'), findsNothing);
      expect(find.text('Your rigs through Tailscale'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('that leads to another rig says so, and keeps the old one unless it is ticked', (tester) async {
      final remote = _MemRemote([const RemoteRig(host: host, port: 5555, name: 'Backyard', uuid: 'old')]);
      await _scan(tester, const [], _MemLastRig(), remote: remote);
      await press(tester, find.text('Backyard'));
      expect(find.textContaining('This is not the rig you saved here as Backyard'), findsOneWidget);
      await press(tester, find.text('Continue'));
      expect(remote.rigs.single.uuid, 'old');
      await press(tester, box);
      await press(tester, find.text('Continue'));
      expect(remote.rigs.single.uuid, 'uuid-$host');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('that leads to another rig connects as that rig, not as the remembered one', (tester) async {
      final remote = _MemRemote([const RemoteRig(host: host, port: 5555, name: 'Backyard', uuid: 'old')]);
      final c = await _scan(tester, const [], _MemLastRig(), remote: remote,
          answer: () async => ServerInfo(name: 'Porch', version: '1', apiVersion: '1', uuid: 'new'));
      await press(tester, find.text('Backyard'));
      await press(tester, find.text('Continue'));
      await c.read(savedServersProvider.future);
      final active = c.read(activeServerProvider)!;
      expect((active.uuid, active.mdnsName), ('new', 'Porch'));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('of the same rig on another port is brought up to date', (tester) async {
      final remote = _MemRemote([saved]);
      await _scan(tester, const [], _MemLastRig(), remote: remote);
      await tester.enterText(find.byType(TextField).last, '5556');
      await type(tester, host);
      await press(tester, find.text('Continue'));
      expect(remote.rigs.single.port, 5556);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('that does not answer says to check Tailscale, in both languages; another address does not', (tester) async {
      for (final (locale, hint) in [(null, 'Check that Tailscale is on'), (const Locale('pt', 'BR'), 'Verifique se o Tailscale')]) {
        final c = await _scan(tester, const [], _MemLastRig(), locale: locale, answer: () async => throw const SocketException('no route'));
        c.read(selectedServerProvider.notifier).select(const AraServer(hostname: host, port: 5555));
        await tester.pumpAndSettle();
        expect(find.textContaining(hint), findsOneWidget);
        c.read(selectedServerProvider.notifier).select(const AraServer(hostname: '192.0.2.5', port: 5555));
        await tester.pumpAndSettle();
        expect(find.textContaining(hint), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('fits a narrow phone with large text', (tester) async {
      tester.view
        ..physicalSize = const Size(320, 568)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _scan(tester, const [], _MemLastRig(), remote: _MemRemote([const RemoteRig(host: host, port: 5555, name: 'Backyard', uuid: 'old')]));
      await tester.scrollUntilVisible(find.text('Backyard'), 80, scrollable: find.byType(Scrollable).first);
      await press(tester, find.text('Backyard'));
      await press(tester, box);
      expect(tester.widget<AdaptiveCheckbox>(box).value, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  // #1129: every launch scans, and the user always taps the rig — a site can
  // have four or five, some not up yet, so even a lone rig is never picked
  // automatically.
  testWidgets('a rig found is listed and waits for the user to pick it', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    const rig = AraServer(hostname: 'rig-a.test', port: 5555, mdnsName: 'openastro');
    final container = ProviderContainer(overrides: [
      discoveryServiceProvider.overrideWithValue(_FakeDiscovery(const [rig])),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: FirstRunScreen()),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('openastro'), findsOneWidget);
    expect(container.read(selectedServerProvider), isNull);
    expect(await container.read(savedServersProvider.future), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // #2093: a server from another X.Y release line is flagged next to its
  // version, without stopping the user from continuing.
  group('server version warning', () {
    Future<void> handshakeWith(WidgetTester tester, String serverVersion,
        {Locale? locale}) async {
      FlutterSecureStorage.setMockInitialValues({});
      const rig = AraServer(hostname: 'rig-a.test', port: 5555, mdnsName: 'openastro');
      final container = ProviderContainer(overrides: [
        discoveryServiceProvider.overrideWithValue(_FakeDiscovery(const [rig])),
        lastRigServiceProvider.overrideWithValue(_MemLastRig()),
        appVersionProvider.overrideWithValue('1.0.0-beta.2'),
        serverHandshakeProvider.overrideWith((ref) async =>
            ref.watch(selectedServerProvider) == null
                ? null
                : ServerInfo(name: 'openastro', version: serverVersion, apiVersion: '1', uuid: 'u')),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const FirstRunScreen(),
        ),
      ));
      await tester.pump();
      container.read(selectedServerProvider.notifier).select(rig);
      // The handshake, then the app's own version the warning reads.
      await tester.pump();
      await tester.pump();
      await tester.pump();
    }

    testWidgets('another release line warns and still offers Continue', (tester) async {
      await handshakeWith(tester, '1.1.0');
      expect(find.text('Server version: 1.1.0'), findsOneWidget);
      expect(
        find.text('This app (1.0.0-beta.2) is older than Ara on the SBC (1.1.0). Update the app.'),
        findsOneWidget,
      );
      expect(find.text('Continue'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('the warning is in Brazilian Portuguese too', (tester) async {
      await handshakeWith(tester, '2.0.0', locale: const Locale('pt', 'BR'));
      expect(find.textContaining('Este app (1.0.0-beta.2) é mais antigo que o Ara no SBC (2.0.0).'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('the same release line, or an old daemon version, shows none', (tester) async {
      for (final v in ['1.0.0', '1.0.0.0', 'dev-build']) {
        await handshakeWith(tester, v);
        expect(find.text('Server version: $v'), findsOneWidget);
        expect(find.byKey(const Key('version-mismatch-warning')), findsNothing, reason: v);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  });

  // #1129: Android drops mDNS answers without a multicast lock; the scan
  // screen holds it only while it is open (battery), nowhere else.
  group('multicast lock', () {
    late List<String> calls;
    const channel = MethodChannel('openastroara/multicast_lock');

    setUp(() {
      calls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      MulticastLock.isAndroid = () => defaultTargetPlatform == TargetPlatform.android;
    });

    Future<void> openAndClose(WidgetTester tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [discoveryServiceProvider.overrideWithValue(_FakeDiscovery())],
        child: const MaterialApp(home: FirstRunScreen()),
      ));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }

    testWidgets('Android: held while the scan screen is open', (tester) async {
      MulticastLock.isAndroid = () => true;
      await openAndClose(tester);
      expect(calls, ['acquire', 'release']);
    });

    testWidgets('other platforms: never touched', (tester) async {
      MulticastLock.isAndroid = () => false;
      await openAndClose(tester);
      expect(calls, isEmpty);
    });
  });
}
