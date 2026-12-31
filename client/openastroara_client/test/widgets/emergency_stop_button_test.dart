import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoActivityIndicator, CupertinoAlertDialog, CupertinoDialogAction;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/screens/simple/simple_message_pills.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:openastroara/l10n/app_localizations_en.dart';
import 'package:openastroara/l10n/app_localizations_pt.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/last_rig_service.dart';
import 'package:openastroara/services/server_api.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/server_state.dart' show lastRigServiceProvider;
import 'package:openastroara/state/ws/client_session_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/theme/ara_theme.dart';
import 'package:openastroara/screens/simple/simple_preview_panel.dart'
    show SimpleShutterButton, SimpleStatusPill;
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/page_with_stop.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';

import '../helpers/fake_last_rig.dart';

/// Records §35.3 emergency-stop calls; the handshake/§27 members are unused
/// by the button.
class _FakeServerApi implements ServerApi {
  int calls = 0;
  EmergencyStopResult result = const EmergencyStopResult(
    alreadyInProgress: false,
    runsAborted: 1,
    exposureAborted: true,
    guidingStopped: true,
    mountStopped: true,
    flatPanelLightOff: true,
  );

  /// The daemon can't be reached: the stop never happened.
  Object? error;

  /// When set, the stop stays in flight until this completes.
  Completer<void>? hold;
  @override
  Future<EmergencyStopResult> emergencyStop() async {
    calls++;
    await hold?.future;
    if (error != null) throw error!;
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FixedServers extends SavedServersNotifier {
  @override
  Future<List<AraServer>> build() async => const [
    AraServer(hostname: 'pi-test', port: 5555, uuid: 'rig-a'),
  ];

  /// The app connects to [server].
  void connect(AraServer server) => state = AsyncData([server]);
}

/// The app has just started and has connected to no rig yet.
class _NoServers extends _FixedServers {
  @override
  Future<List<AraServer>> build() async => const [];
}

class _Prefs extends SimpleModePrefsService {
  _Prefs(this.value);
  final bool value;
  @override
  Future<bool> load() async => value;
  @override
  Future<void> save(bool enabled) async {}
}

void main() {
  late _FakeServerApi fake;

  /// The rigs a stop was sent to, in order.
  late List<AraServer> sentTo;

  /// What a tap on a status line opened.
  late List<SimpleStatusOrigin> opened;

  test('the confirmation says the mount stops where it is and names every step, in both languages (#1737)', () {
    final en = AppLocalizationsEn().estopConfirmBody.toLowerCase();
    final pt = AppLocalizationsPtBr().estopConfirmBody.toLowerCase();
    // It parks nothing; only a closing roof depends on a mount that is parked (#2500).
    expect(en.replaceFirst('if the mount is parked', ''), isNot(contains('park')));
    expect(pt.replaceFirst('se a montagem estiver estacionada', ''), isNot(contains('estacion')));
    for (final step in ['where it is', 'tracking', 'bahtinov', 'autofocus', 'polar']) {
      expect(en, contains(step));
    }
    for (final step in ['onde ela', 'rastreamento', 'bahtinov', 'autofoco', 'polar']) {
      expect(pt, contains(step));
    }
  });

  Future<void> pumpButton(
    WidgetTester tester, {
    Widget button = const EmergencyStopButton(),
    bool simpleMode = false,
    bool pills = false,
    bool statusLines = false,
    bool offline = false,
    LastRig? lastRig,
  }) async {
    fake = _FakeServerApi();
    sentTo = [];
    opened = [];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          savedServersProvider.overrideWith(offline ? _NoServers.new : _FixedServers.new),
          lastRigServiceProvider.overrideWithValue(FakeLastRig(lastRig)),
          serverApiFactoryProvider.overrideWithValue((server) {
            sentTo.add(server);
            return fake;
          }),
          // The status lines read the safety policies: no network in a test.
          if (statusLines) profileApiProvider.overrideWithValue(null),
          simpleModePrefsProvider.overrideWithValue(_Prefs(simpleMode)),
          // Simple Mode shows only with the Experimental switch on too.
          simpleModeFeaturePrefsProvider.overrideWithValue(_Prefs(true)),
        ],
        child: MaterialApp(
          // The app's own theme: its onError is black, not the default white.
          // araTheme is built once at load, so the platform is set per test.
          theme: araTheme.copyWith(platform: defaultTargetPlatform),
          // Standard Mode's message stands over the bar that has the button.
          home: !simpleMode && !pills && !statusLines
              ? PageOverBar(bar: button, child: const Scaffold())
              : Scaffold(
            body: pills
                // The pill the stop's message lands in, as Simple Mode shows it.
                ? Column(children: [const SizedBox(width: 420, child: SimpleMessagePills(maxHeight: 600)), button])
                : statusLines
                ? Column(children: [SimpleStatusPill(onOpen: opened.add), button])
                : button,
          ),
        ),
      ),
    );
    // Materialize + settle the async saved-servers load so
    // activeServerProvider resolves to the fixed server at tap time.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );
    await container.read(savedServersProvider.future);
    await container.read(simpleModeProvider.future);
    await tester.pumpAndSettle();
  }

  testWidgets('a page that goes while its stop is held leaves no error', (
    tester,
  ) async {
    await pumpButton(tester);
    final press = await tester.startGesture(
      tester.getCenter(find.byType(EmergencyStopButton)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox());
    await press.up();
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
    expect(fake.calls, 0);
  });

  /// Keyboard Enter / a screen reader's activate: no hold possible, so the
  /// button falls back to the confirm dialog.
  Future<void> activateWithoutPointer(WidgetTester tester) async {
    tester
        .widget<FilledButton>(
          find.descendant(
            of: find.byType(EmergencyStopButton),
            matching: find.byType(FilledButton),
          ),
        )
        .onPressed!();
  }

  for (final (name, button) in [
    ('compact', const EmergencyStopButton(compact: true)),
    ('simple', const EmergencyStopButton(simple: true)),
    ('full UI', const EmergencyStopButton()),
  ]) {
    testWidgets(
      'Emergency Stop ($name): the label reads at 4.5:1 on the red, at rest and while held',
      (tester) async {
        await pumpButton(tester, button: button, simpleMode: true);
        double ratio(Color a, Color b) {
          final (x, y) = (a.computeLuminance(), b.computeLuminance());
          return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
        }

        final style = tester
            .widget<FilledButton>(find.byType(FilledButton))
            .style!;
        final fill = style.backgroundColor!.resolve({})!;
        final text = style.foregroundColor!.resolve({})!;
        expect(fill, AraColors.emergencyStop, reason: 'every Stop shares one red');
        expect(text, Colors.white, reason: 'the label is white, not the scheme\'s black');
        expect(ratio(fill, text), greaterThanOrEqualTo(4.5), reason: 'at rest');
        final g = await tester.startGesture(
          tester.getCenter(find.byType(EmergencyStopButton)),
        );
        await tester.pump(const Duration(seconds: 1));
        final sweep = tester
            .widgetList<ColoredBox>(
              find.descendant(
                of: find.byType(EmergencyStopButton),
                matching: find.byType(ColoredBox),
              ),
            )
            .last
            .color;
        expect(
          ratio(Color.alphaBlend(sweep, fill), text),
          greaterThanOrEqualTo(4.5),
          reason: 'under the sweep',
        );
        await g.up();
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('Simple Mode: a failed rung leads the message, so its two lines show what failed', (tester) async {
    await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true);
    fake.result = const EmergencyStopResult(
      alreadyInProgress: false,
      runsAborted: 1,
      exposureAborted: true,
      guidingStopped: true,
      mountStopped: false,
      flatPanelLightOff: true,
      failedRungs: ['stop_mount'],
    );
    await activateWithoutPointer(tester);
    await activateWithoutPointer(tester);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(EmergencyStopButton)));
    final title = container.read(simpleMessagesProvider).first.title;
    expect(title, startsWith('CHECK THE RIG: MOUNT STOP FAILED'));
    expect(title, contains('1 sequence run(s) aborted'), reason: 'what worked still follows');
  });

  testWidgets('a rotator that would not halt is called out by name (#1671)', (tester) async {
    await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true);
    fake.result = const EmergencyStopResult(
      alreadyInProgress: false,
      runsAborted: 0,
      exposureAborted: true,
      guidingStopped: true,
      mountStopped: true,
      flatPanelLightOff: false,
      failedRungs: ['halt_rotator'],
    );
    await activateWithoutPointer(tester);
    await activateWithoutPointer(tester);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(EmergencyStopButton)));
    expect(container.read(simpleMessagesProvider).first.title, startsWith('CHECK THE RIG: ROTATOR HALT FAILED'));
  });

  testWidgets('a Polar Aligner that would not stop is called out by name (#1971)', (tester) async {
    await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true);
    fake.result = const EmergencyStopResult(
      alreadyInProgress: false,
      runsAborted: 0,
      exposureAborted: true,
      guidingStopped: true,
      mountStopped: true,
      flatPanelLightOff: false,
      failedRungs: ['stop_polar_aligner'],
    );
    await activateWithoutPointer(tester);
    await activateWithoutPointer(tester);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(EmergencyStopButton)));
    expect(container.read(simpleMessagesProvider).first.title,
        startsWith('CHECK THE RIG: POLAR ALIGNER MAY STILL BE MOVING (stop failed)'));
  });

  for (final (rung, phrase) in const [
    ('stop_guide_focus', 'GUIDE-CAMERA FOCUS LOOP MAY STILL BE RUNNING'),
    ('stop_bahtinov', 'BAHTINOV READOUT MAY STILL BE RUNNING'),
    ('cancel_autofocus', 'AUTOFOCUS MAY STILL BE RUNNING'),
    ('stop_polar_align', 'POLAR ALIGNMENT MAY STILL BE RUNNING'),
    ('stop_dome', 'DOME STOP FAILED'),
    ('close_dome_shutter', 'DOME SHUTTER DID NOT START TO CLOSE AGAIN'),
    ('read_dome_shutter', 'DOME SHUTTER MAY BE OPEN'),
    ('roof_left_open', 'ROOF STOPPED PART WAY'),
    ('halt_focuser', 'FOCUSER STOP FAILED'),
    ('halt_flat_cover', 'FLAT PANEL COVER STOP FAILED'),
  ]) {
    testWidgets('a failed $rung is called out in words, not its wire token', (tester) async {
      await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true);
      fake.result = EmergencyStopResult(
        alreadyInProgress: false,
        runsAborted: 0,
        exposureAborted: true,
        guidingStopped: true,
        mountStopped: true,
        flatPanelLightOff: false,
        failedRungs: [rung],
      );
      await activateWithoutPointer(tester);
      await activateWithoutPointer(tester);
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(find.byType(EmergencyStopButton)));
      expect(container.read(simpleMessagesProvider).first.title, startsWith('CHECK THE RIG: $phrase'));
    });
  }

  testWidgets('Simple Mode: a stop that went through stays in its pill until closed (user, 2026-11-04: 6 s was too fast)',
      (tester) async {
    await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true, pills: true);
    fake.result = const EmergencyStopResult(
      alreadyInProgress: false,
      runsAborted: 1,
      exposureAborted: true,
      guidingStopped: true,
      mountStopped: true,
      flatPanelLightOff: true,
      failedRungs: [],
    );
    await activateWithoutPointer(tester);
    await activateWithoutPointer(tester);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 1));
    final pill = find.byKey(const Key('simple-message-0'));
    expect(pill, findsOneWidget, reason: 'a safety summary waits to be read');
    final container = ProviderScope.containerOf(tester.element(find.byType(EmergencyStopButton)));
    expect(container.read(simpleMessagesProvider).single.kind, SimpleMessageKind.warning,
        reason: 'amber: done, but the rig needs a look');
    await tester.tap(find.descendant(of: pill, matching: find.byTooltip('Dismiss')));
    await tester.pump();
    expect(pill, findsNothing);
  });

  testWidgets('Simple Mode: a stop with a failed rung is a red pill that outlives the 20 s error fade, until × '
      '(review, #1490: the fade had taken it)', (tester) async {
    await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true, pills: true);
    fake.result = const EmergencyStopResult(
      alreadyInProgress: false,
      runsAborted: 1,
      exposureAborted: true,
      guidingStopped: true,
      mountStopped: false,
      flatPanelLightOff: true,
      failedRungs: ['stop_mount'],
    );
    await activateWithoutPointer(tester);
    await activateWithoutPointer(tester);
    await tester.pumpAndSettle();
    await tester.pump(kSimpleErrorLife + const Duration(seconds: 1));
    final pill = find.byKey(const Key('simple-message-0'));
    expect(pill, findsOneWidget, reason: 'a failed rung waits to be read');
    final container = ProviderScope.containerOf(tester.element(find.byType(EmergencyStopButton)));
    expect(container.read(simpleMessagesProvider).single.kind, SimpleMessageKind.error, reason: 'red');
    await tester.tap(find.descendant(of: pill, matching: find.byTooltip('Dismiss')));
    await tester.pump();
    expect(pill, findsNothing);
  });

  testWidgets('Simple Mode: a stop that never reached the daemon is a red pill that waits to be read, past the '
      '20 s fade (ALP-5016)', (tester) async {
    await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true, pills: true);
    fake.error = Exception('connection refused');
    await activateWithoutPointer(tester);
    await activateWithoutPointer(tester);
    await tester.pumpAndSettle();
    await tester.pump(kSimpleErrorLife + const Duration(seconds: 1));
    final pill = find.byKey(const Key('simple-message-0'));
    expect(pill, findsOneWidget, reason: 'the stop did NOT happen: nobody may have read it yet');
    final container = ProviderScope.containerOf(tester.element(find.byType(EmergencyStopButton)));
    expect(container.read(simpleMessagesProvider).single.kind, SimpleMessageKind.error);
  });

  testWidgets('Simple Mode: the stop\'s message shows whole in its pill, every line (user, 2026-11-04: it was cut)',
      (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true, pills: true);
    fake.result = const EmergencyStopResult(
      alreadyInProgress: false,
      runsAborted: 1,
      exposureAborted: true,
      guidingStopped: true,
      mountStopped: true,
      flatPanelLightOff: true,
      failedRungs: ['stop_mount'],
    );
    await activateWithoutPointer(tester);
    await activateWithoutPointer(tester);
    await tester.pumpAndSettle();
    final pill = find.byKey(const Key('simple-message-0'));
    expect(pill, findsOneWidget);
    for (final p in tester.renderObjectList<RenderParagraph>(find.descendant(of: pill, matching: find.byType(RichText)))) {
      expect(p.didExceedMaxLines, isFalse, reason: '"${p.text.toPlainText()}" is cut short');
    }
  });

  // #1911 — a stop that did not work is one press from the next one.
  group('Send again', () {
    const mountFailed = EmergencyStopResult(
      alreadyInProgress: false,
      runsAborted: 1,
      exposureAborted: true,
      guidingStopped: true,
      mountStopped: false,
      flatPanelLightOff: true,
      failedRungs: ['stop_mount'],
    );
    const worked = EmergencyStopResult(
      alreadyInProgress: false,
      runsAborted: 0,
      exposureAborted: false,
      guidingStopped: false,
      mountStopped: true,
      flatPanelLightOff: false,
    );

    /// Sends one stop from the button, without a hold.
    Future<void> stop(WidgetTester tester, {required bool simple}) async {
      await activateWithoutPointer(tester);
      await tester.pumpAndSettle();
      simple ? await activateWithoutPointer(tester) : await tester.tap(find.text('EMERGENCY STOP'));
      await tester.pumpAndSettle();
    }

    for (final (look, simple) in const [('Simple', true), ('Standard', false)]) {
      for (final (what, reached, words) in const [
        ('never reached the rig', false, 'EMERGENCY STOP FAILED'),
        ('left one step undone', true, 'MOUNT STOP FAILED'),
      ]) {
        testWidgets('$look: a stop that $what offers Send again, which sends one more stop', (tester) async {
          await pumpButton(tester, button: EmergencyStopButton(compact: simple), simpleMode: simple, pills: simple);
          fake
            ..error = reached ? null : Exception('connection refused')
            ..result = mountFailed;
          await stop(tester, simple: simple);
          expect(find.textContaining(words), findsOneWidget);
          expect(fake.calls, 1);
          if (simple) {
            expect(
              tester.getRect(find.text('Send again')).top,
              greaterThanOrEqualTo(tester.getRect(find.textContaining(words)).bottom),
              reason: 'under the words, which are long',
            );
          }

          fake
            ..error = null
            ..result = worked;
          await tester.tap(find.text('Send again'));
          await tester.pumpAndSettle();
          expect(fake.calls, 2, reason: 'one press, one stop');
          expect(find.textContaining(words), findsNothing, reason: 'the old failure goes');
          expect(find.textContaining('Emergency stop executed'), findsOneWidget);
          expect(find.text('Send again'), findsNothing, reason: 'nothing failed this time');
        });
      }

      testWidgets('$look: holding STOP again takes the old failure away as well', (tester) async {
        await pumpButton(tester, button: EmergencyStopButton(compact: simple), simpleMode: simple, pills: simple);
        fake.error = Exception('connection refused');
        await stop(tester, simple: simple);
        expect(find.textContaining('EMERGENCY STOP FAILED'), findsOneWidget);
        fake
          ..error = null
          ..hold = Completer<void>();
        final press = await tester.startGesture(tester.getCenter(find.byType(EmergencyStopButton)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 2100));
        await press.up();
        await tester.pump(const Duration(milliseconds: 500));
        expect(fake.calls, 2);
        expect(find.textContaining('EMERGENCY STOP FAILED'), findsNothing,
            reason: 'the new stop is on its way: the old word on it is no longer true');
        fake.hold!.complete();
        await tester.pumpAndSettle();
        expect(find.textContaining('Emergency stop executed'), findsOneWidget);
      });
    }

    testWidgets('Standard: its button can be read', (tester) async {
      await pumpButton(tester);
      fake.error = Exception('connection refused');
      await stop(tester, simple: false);
      final again = find.widgetWithText(TextButton, 'Send again');
      final words = tester
          .widget<RichText>(find.descendant(of: again, matching: find.byType(RichText)))
          .text
          .style!
          .color!;
      final bar = tester.widget<Material>(find.ancestor(of: again, matching: find.byType(Material)).at(0)).color!;
      final (a, b) = (bar.computeLuminance(), words.computeLuminance());
      expect((math.max(a, b) + 0.05) / (math.min(a, b) + 0.05), greaterThanOrEqualTo(4.5));
    });

    for (final (what, answer) in const [
      ('went through', worked),
      (
        'found another one at work',
        EmergencyStopResult(
          alreadyInProgress: true,
          runsAborted: 0,
          exposureAborted: false,
          guidingStopped: false,
          mountStopped: false,
          flatPanelLightOff: false,
        ),
      ),
    ]) {
      testWidgets('a stop that $what offers nothing to send again', (tester) async {
        await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true, pills: true);
        fake.result = answer;
        await stop(tester, simple: true);
        expect(find.byKey(const Key('simple-message-0')), findsOneWidget);
        expect(find.text('Send again'), findsNothing);
      });
    }

    testWidgets('it still works when the page whose STOP was held has gone', (tester) async {
      await pumpButton(tester, button: const SizedBox(), simpleMode: true, pills: true);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: EmergencyStopButton(compact: true)))));
      await tester.pumpAndSettle();
      fake.error = Exception('connection refused');
      await stop(tester, simple: true);
      nav.pop();
      await tester.pumpAndSettle();
      expect(find.byType(EmergencyStopButton), findsNothing);
      await tester.tap(find.text('Send again'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(fake.calls, 2);
      expect(find.textContaining('EMERGENCY STOP FAILED'), findsOneWidget, reason: 'one failure, the newest');
    });

    // Android and iOS give an address and a name, and no uuid.
    const byName = AraServer(hostname: '192.0.2.5', port: 5555, mdnsName: 'OpenAstro Ara on pi.local');
    for (final (what, first, now, to) in const [
      (
        'the same rig at its new address',
        AraServer(hostname: 'pi-test', port: 5555, uuid: 'rig-a'),
        AraServer(hostname: 'pi-hotspot', port: 5555, uuid: 'rig-a'),
        'pi-hotspot',
      ),
      (
        'the rig it failed on, not another one that is connected by now',
        AraServer(hostname: 'pi-test', port: 5555, uuid: 'rig-a'),
        AraServer(hostname: 'other-pi', port: 5555, uuid: 'rig-b'),
        'pi-test',
      ),
      (
        'the same rig at its new address, known by its name alone',
        byName,
        AraServer(hostname: '192.0.2.9', port: 5555, mdnsName: 'OpenAstro Ara on pi-local'),
        '192.0.2.9',
      ),
      (
        'the rig it failed on, not one with another name',
        byName,
        AraServer(hostname: '192.0.2.9', port: 5555, mdnsName: 'OpenAstro Ara on dome.local'),
        '192.0.2.5',
      ),
      (
        'the address it failed on, not a rig typed in by hand',
        AraServer(hostname: '192.0.2.5', port: 5555),
        AraServer(hostname: '192.0.2.9', port: 5555),
        '192.0.2.5',
      ),
    ]) {
      testWidgets('it goes to $what', (tester) async {
        await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true, pills: true);
        final container = ProviderScope.containerOf(tester.element(find.byType(EmergencyStopButton)));
        final servers = container.read(savedServersProvider.notifier) as _FixedServers;
        servers.connect(first);
        await tester.pumpAndSettle();
        fake.error = Exception('connection refused');
        await stop(tester, simple: true);
        servers.connect(now);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Send again'));
        await tester.pumpAndSettle();
        expect([for (final s in sentTo) s.hostname], [first.hostname, to]);
      });
    }
  });

  // #2476 — the app knows no address of its last rig after a restart.
  group('offline after a restart', () {
    const last = LastRig('Backyard', uuid: 'rig-a');
    const failure = 'The stop did not reach Backyard';

    /// Holds the button for 2 s and lets go.
    Future<void> hold(WidgetTester tester) async {
      final press = await tester.startGesture(tester.getCenter(find.byType(EmergencyStopButton)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2100));
      await press.up();
      await tester.pumpAndSettle();
    }

    _FixedServers servers(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(EmergencyStopButton))).read(savedServersProvider.notifier)
            as _FixedServers;

    for (final (look, simple) in const [('Simple', true), ('Standard', false)]) {
      testWidgets('$look: a hold sends nothing and says that the stop did not reach the last rig', (tester) async {
        await pumpButton(tester, button: EmergencyStopButton(compact: simple), simpleMode: simple, pills: simple, offline: true, lastRig: last);
        await hold(tester);
        expect(sentTo, isEmpty);
        expect(find.textContaining(failure), findsOneWidget);
        expect(find.text(AppLocalizationsEn().estopNoServer), findsNothing);

        await tester.tap(find.text('Send again'));
        await tester.pumpAndSettle();
        expect(sentTo, isEmpty, reason: 'still no rig');
        expect(find.textContaining(failure), findsOneWidget, reason: 'one failure, the newest');

        servers(tester).connect(const AraServer(hostname: 'pi-test', port: 5555, uuid: 'rig-a'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Send again'));
        await tester.pumpAndSettle();
        expect([for (final s in sentTo) s.hostname], ['pi-test']);
        expect(find.textContaining(failure), findsNothing);
        expect(find.textContaining('Emergency stop executed'), findsOneWidget);
      });
    }

    testWidgets('no rig ever: the message says that there is nothing to stop', (tester) async {
      await pumpButton(tester, offline: true);
      await hold(tester);
      expect(find.text(AppLocalizationsEn().estopNoServer), findsOneWidget);
      expect(find.text('Send again'), findsNothing);
    });

    for (final (what, rig, now, sent) in const [
      ('another rig', last, AraServer(hostname: 'other-pi', port: 5555, uuid: 'rig-b'), false),
      ('a rig with another uuid and the same name', last, AraServer(hostname: 'other-pi', port: 5555, mdnsName: 'Backyard', uuid: 'rig-b'), false),
      ('a rig typed in by hand, which says no name', last, AraServer(hostname: 'other-pi', port: 5555), false),
      ('a rig with another name', LastRig('pi.local'), AraServer(hostname: 'other-pi', port: 5555, mdnsName: 'dome-local'), false),
      ('the same rig, known by its name alone', LastRig('pi.local'), AraServer(hostname: 'other-pi', port: 5555, mdnsName: 'pi-local'), true),
    ]) {
      testWidgets('Send again sends only the last rig a stop: $what', (tester) async {
        await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true, pills: true, offline: true, lastRig: rig);
        await hold(tester);
        servers(tester).connect(now);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Send again'));
        await tester.pumpAndSettle();
        expect(sentTo, hasLength(sent ? 1 : 0));
        expect(find.textContaining('The stop did not reach ${rig.name}'), sent ? findsNothing : findsOneWidget);
      });
    }
  });

  testWidgets('while the stop is on its way the status card says so, and it opens nothing (#1911)', (tester) async {
    await pumpButton(tester, button: const EmergencyStopButton(compact: true), simpleMode: true, statusLines: true);
    expect(find.byKey(const Key('simple-status-pill')), findsNothing);
    fake.hold = Completer<void>();
    await activateWithoutPointer(tester);
    await activateWithoutPointer(tester);
    await tester.pump();
    final line = find.byKey(const Key('simple-status-pill'));
    expect(line, findsOneWidget);
    expect(
      find.descendant(of: line, matching: find.textContaining('Stopping the mount and the camera…')),
      findsOneWidget,
    );
    expect(tester.getSemantics(line).label, 'Emergency Stop, Stopping the mount and the camera…');
    await tester.tap(line);
    expect(opened, isEmpty, reason: 'there is no page about it');
    fake.hold!.complete();
    await tester.pump();
    await tester.pump();
    expect(line, findsNothing, reason: 'the outcome is a message now');
    // The button's own timers run out.
    await tester.pump(const Duration(seconds: 3));
  });

  group('Simple Mode: keyboard and screen readers press again, no dialog', () {
    testWidgets(
      'the first press arms it (PRESS AGAIN, announced), the second within 3 s stops',
      (tester) async {
        await pumpButton(
          tester,
          button: const EmergencyStopButton(compact: true),
          simpleMode: true,
        );
        await activateWithoutPointer(tester);
        await tester.pump();
        expect(
          find.text('Stop everything now?'),
          findsNothing,
          reason: 'no popup in Simple Mode',
        );
        expect(find.text('PRESS\nAGAIN'), findsOneWidget);
        expect(fake.calls, 0);
        await activateWithoutPointer(tester);
        await tester.pump();
        expect(fake.calls, 1);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(EmergencyStopButton)),
        );
        expect(
          container.read(simpleMessagesProvider).single.title,
          startsWith('Emergency stop executed'),
          reason: 'the result is a pill',
        );
      },
    );

    testWidgets('left alone for 3 s it disarms and sends nothing', (
      tester,
    ) async {
      await pumpButton(
        tester,
        button: const EmergencyStopButton(compact: true),
        simpleMode: true,
      );
      await activateWithoutPointer(tester);
      await tester.pump(const Duration(seconds: 3, milliseconds: 100));
      expect(find.text('STOP'), findsOneWidget);
      await activateWithoutPointer(tester);
      await tester.pump();
      expect(fake.calls, 0, reason: 'that press only armed it again');
    });
  });

  // #2476 — with animations off Flutter runs an animation at a twentieth of
  // its time; the hold is not one.
  group('the hold takes its full 2 s', () {
    void animations(WidgetTester tester, {required bool on}) {
      if (on) return;
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }

    Offset centre(WidgetTester tester) => tester.getCenter(find.byType(EmergencyStopButton));
    const ms = Duration(milliseconds: 1);

    for (final (name, button) in const [
      ('compact', EmergencyStopButton(compact: true)),
      ('simple', EmergencyStopButton(simple: true)),
      ('full UI', EmergencyStopButton()),
    ]) {
      for (final (animated, on) in const [('on', true), ('off', false)]) {
        testWidgets('$name, animations $animated: a release at 1.9 s sends nothing, 2 s sends one stop', (tester) async {
          animations(tester, on: on);
          await pumpButton(tester, button: button);
          var press = await tester.startGesture(centre(tester));
          for (var t = 0; t < 1900; t += 50) {
            await tester.pump(ms * 50);
          }
          expect(fake.calls, 0);
          await press.up();
          await tester.pump(const Duration(seconds: 3));
          expect(fake.calls, 0, reason: 'released at 1.9 s');

          press = await tester.startGesture(centre(tester));
          await tester.pump(ms * 1999);
          expect(fake.calls, 0);
          await tester.pump(ms);
          expect(fake.calls, 1);
          await tester.pump(const Duration(seconds: 5));
          await press.up();
          await tester.pumpAndSettle();
          expect(fake.calls, 1, reason: 'held on: still one stop');
          expect(find.text('Stop everything now?'), findsNothing);
        });
      }

      testWidgets('$name: a second finger neither ends the hold nor starts it anew', (tester) async {
        await pumpButton(tester, button: button);
        final first = await tester.startGesture(centre(tester));
        await tester.pump(const Duration(seconds: 1));
        final second = await tester.startGesture(centre(tester));
        await tester.pump(ms * 500);
        await second.up();
        await tester.pump(ms * 499);
        expect(fake.calls, 0);
        await tester.pump(ms);
        expect(fake.calls, 1);
        await first.up();
        await tester.pump(const Duration(seconds: 5));
        expect(fake.calls, 1);
      });
    }

    testWidgets('a second finger has to hold for its own 2 s when the first one lifts', (tester) async {
      await pumpButton(tester);
      final first = await tester.startGesture(centre(tester));
      await tester.pump(const Duration(seconds: 1));
      final second = await tester.startGesture(centre(tester));
      await tester.pump(ms * 900);
      await first.up();
      await tester.pump();
      expect(find.text('Hold to confirm'), findsOneWidget);
      await tester.pump(ms * 1099);
      expect(fake.calls, 0);
      await tester.pump(ms);
      expect(fake.calls, 1);
      await second.up();
      await tester.pumpAndSettle();
    });

    testWidgets('two fingers that lift early leave no dialog and no stop', (tester) async {
      await pumpButton(tester);
      final first = await tester.startGesture(centre(tester));
      final second = await tester.startGesture(centre(tester));
      await tester.pump(ms * 300);
      await second.up();
      await tester.pump(ms * 100);
      await first.up();
      await tester.pumpAndSettle();
      expect(find.text('Stop everything now?'), findsNothing);
      expect(find.text('Emergency Stop'), findsOneWidget);
      expect(fake.calls, 0);
    });

    testWidgets('a finger that slides off still has to stay down for the full 2 s', (tester) async {
      await pumpButton(tester);
      for (final (held, calls) in [(1900, 0), (2000, 1)]) {
        final press = await tester.startGesture(centre(tester));
        await tester.pump(const Duration(seconds: 1));
        await press.moveBy(const Offset(0, 200));
        await tester.pump(ms * (held - 1000));
        await press.up();
        await tester.pump(const Duration(seconds: 3));
        expect(fake.calls, calls, reason: 'up at $held ms');
      }
    });

    double sweep(WidgetTester tester) => tester
        .widget<FractionallySizedBox>(
          find.descendant(of: find.byType(EmergencyStopButton), matching: find.byType(FractionallySizedBox)),
        )
        .widthFactor!;

    testWidgets('with animations off the fill moves in steps and is full only at the end', (tester) async {
      animations(tester, on: false);
      await pumpButton(tester);
      final press = await tester.startGesture(centre(tester));
      await tester.pump();
      final seen = <double>{};
      for (var t = 0; t < 1950; t += 50) {
        seen.add(sweep(tester));
        await tester.pump(ms * 50);
      }
      expect(seen, {0, 0.25, 0.5, 0.75});
      await press.up();
      await tester.pump();
      expect(sweep(tester), 0, reason: 'gone at once');
      await tester.pumpAndSettle();
    });

    testWidgets("with animations off the shutter's red fill is full only at the end too", (tester) async {
      animations(tester, on: false);
      await pumpButton(tester, simpleMode: true, button: Center(child: SimpleShutterButton(running: false, onPressed: () {})));
      final press = await tester.startGesture(tester.getCenter(find.byKey(const Key('simple-shutter'))));
      await tester.pump(ms * 500);
      await tester.pump();
      final seen = <double>{};
      for (var t = 500; t < 1950; t += 50) {
        final fill = tester.widget<CustomPaint>(
          find.descendant(of: find.byKey(const Key('emergency-hold-fill')), matching: find.byType(CustomPaint)),
        );
        seen.add((fill.painter as dynamic).progress as double);
        await tester.pump(ms * 50);
      }
      expect(seen, {0, 0.25, 0.5, 0.75});
      await press.up();
      await tester.pump(const Duration(seconds: 3));
      expect(fake.calls, 0);
    });
  });

  for (final (name, button) in const [
    ('compact', EmergencyStopButton(compact: true)),
    ('simple', EmergencyStopButton(simple: true)),
    ('full UI', EmergencyStopButton()),
    ("the alarm's", EmergencyStopButton(simple: true, label: 'Emergency Abort')),
  ]) {
    testWidgets('while a stop is on its way a screen reader hears Stopping… ($name)', (tester) async {
      await pumpButton(tester, button: button);
      fake.hold = Completer<void>();
      final press = await tester.startGesture(tester.getCenter(find.byType(EmergencyStopButton)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2100));
      await press.up();
      await tester.pump();
      expect(tester.getSemantics(find.byType(FilledButton)).label, 'Stopping…');
      fake.hold!.complete();
      await tester.pumpAndSettle();
    });
  }

  group('EmergencyStopButton hold to confirm', () {
    testWidgets(
      'pressing shows Hold to confirm; holding 2 s stops with no dialog',
      (tester) async {
        await pumpButton(tester);
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(EmergencyStopButton)),
        );
        await tester.pump();
        expect(find.text('Hold to confirm'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 1000));
        expect(fake.calls, 0, reason: 'not yet: a 2 s hold');
        await tester.pump(const Duration(milliseconds: 1100));
        expect(fake.calls, 1);
        expect(
          find.text('Stop everything now?'),
          findsNothing,
          reason: 'the hold is the confirmation',
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.textContaining('Emergency stop executed'), findsOneWidget);
      },
    );

    testWidgets('letting go early sends nothing and opens no dialog', (
      tester,
    ) async {
      await pumpButton(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(EmergencyStopButton)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1500));
      await gesture.up();
      await tester.pump(const Duration(seconds: 3));
      expect(fake.calls, 0);
      expect(find.text('Stop everything now?'), findsNothing);
      expect(
        find.text('Emergency Stop'),
        findsOneWidget,
        reason: 'back to its label',
      );
    });

    testWidgets('a right-click held 2 s does not stop', (tester) async {
      await pumpButton(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(EmergencyStopButton)),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump(const Duration(milliseconds: 2500));
      expect(fake.calls, 0);
      await gesture.up();
      await tester.pump();
    });
  });

  group('EmergencyStopButton (§35.3), keyboard / screen-reader path', () {
    testWidgets('the confirm dialog warning icon stays Fault Red', (
      tester,
    ) async {
      await pumpButton(tester);
      await activateWithoutPointer(tester);
      await tester.pumpAndSettle();
      final icon = tester.widget<Icon>(
        find.byIcon(Icons.warning_amber_rounded),
      );
      expect(
        icon.color,
        AraColors.accentError,
        reason: 'the theme error is error-text, a text colour',
      );
    });

    testWidgets('cancel in the confirm dialog sends nothing', (tester) async {
      await pumpButton(tester);

      await activateWithoutPointer(tester);
      await tester.pumpAndSettle();
      expect(find.text('Stop everything now?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(
        fake.calls,
        0,
        reason: 'the stop must never fire without confirmation',
      );
    });

    testWidgets('confirming posts the stop and reports the honest result', (
      tester,
    ) async {
      await pumpButton(tester);

      await activateWithoutPointer(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('EMERGENCY STOP'));
      await tester.pumpAndSettle();

      expect(fake.calls, 1);
      expect(find.textContaining('Emergency stop executed'), findsOneWidget);
      expect(find.textContaining('1 sequence run(s) aborted'), findsOneWidget);
      expect(find.textContaining('mount stopped'), findsOneWidget);
    });

    testWidgets(
      'every attempted-but-failed rung is called out, not papered over',
      (tester) async {
        await pumpButton(tester);
        fake.result = const EmergencyStopResult(
          alreadyInProgress: false,
          runsAborted: 0,
          exposureAborted: false,
          guidingStopped: false,
          mountStopped: false,
          flatPanelLightOff: false,
          failedRungs: ['stop_guiding', 'stop_mount'],
        );

        await activateWithoutPointer(tester);
        await tester.pumpAndSettle();
        await tester.tap(find.text('EMERGENCY STOP'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('CHECK THE RIG'),
          findsOneWidget,
          reason: 'failed rungs must be loud — the user must go look',
        );
        expect(find.textContaining('MOUNT STOP FAILED'), findsOneWidget);
        expect(
          find.textContaining('GUIDING MAY STILL BE ACTIVE'),
          findsOneWidget,
          reason:
              'a hung guider is as dangerous as a mount still moving — '
              'no rung fails silently',
        );
      },
    );

    testWidgets('the summary says the camera cooler was switched off', (
      tester,
    ) async {
      await pumpButton(tester);
      fake.result = EmergencyStopResult.fromJson(const {
        'runs_aborted': 1,
        'mount_stopped': true,
        'cooler_off': true,
        'failed_rungs': <String>[],
      });

      await activateWithoutPointer(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('EMERGENCY STOP'));
      await tester.pumpAndSettle();

      expect(find.textContaining('camera cooler off'), findsOneWidget);
    });

    testWidgets('the confirm window and the summary say what happens to the dome (#2500)', (
      tester,
    ) async {
      await pumpButton(tester);
      fake.result = EmergencyStopResult.fromJson(const {
        'mount_stopped': true,
        'dome_stopped': true,
        'dome_shutter_closes': true,
        'failed_rungs': <String>[],
      });

      await activateWithoutPointer(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('stops the dome if it is turning'), findsOneWidget);
      expect(find.textContaining('closing finishes closing'), findsOneWidget);
      expect(find.textContaining('if the mount is parked; if not, the roof stops'), findsOneWidget);
      await tester.tap(find.text('EMERGENCY STOP'));
      await tester.pumpAndSettle();

      expect(find.textContaining('dome stopped, dome shutter still closing'), findsOneWidget);
    });

    testWidgets('the confirm window and the summary say what happens to the focuser and the cover (#2500)', (
      tester,
    ) async {
      await pumpButton(tester);
      fake.result = EmergencyStopResult.fromJson(const {
        'mount_stopped': true,
        'focuser_stopped': true,
        'flat_cover_stopped': true,
        'failed_rungs': <String>[],
      });

      await activateWithoutPointer(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('stops the focuser and the flat panel cover where they are'), findsOneWidget);
      await tester.tap(find.text('EMERGENCY STOP'));
      await tester.pumpAndSettle();

      expect(find.textContaining('focuser stopped, flat panel cover stopped'), findsOneWidget);
      final pt = AppLocalizationsPtBr();
      expect(pt.estopConfirmBody, contains('para o focalizador e a tampa do painel de flat onde eles estão'));
    });

    testWidgets('a rig without a dome hears nothing of one', (tester) async {
      await pumpButton(tester);

      await activateWithoutPointer(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('EMERGENCY STOP'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Emergency stop executed'), findsOneWidget);
      expect(find.textContaining('dome'), findsNothing);
    });
  });

  group('adaptive look (#1632)', () {
    testWidgets(
      'on iOS the confirm is an iOS alert and its Stop action is the default one',
      (tester) async {
        await pumpButton(tester);
        await activateWithoutPointer(tester);
        await tester.pumpAndSettle();
        expect(find.byType(CupertinoAlertDialog), findsOneWidget);
        final stop = tester.widget<CupertinoDialogAction>(
          find.widgetWithText(CupertinoDialogAction, 'EMERGENCY STOP'),
        );
        expect(stop.isDefaultAction, isTrue);
        expect(stop.isDestructiveAction, isTrue);
        stop.onPressed!();
        await tester.pumpAndSettle();
        expect(fake.calls, 1);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'on Android and macOS the confirm stays a Material alert with the filled red Stop',
      (tester) async {
        await pumpButton(tester);
        await activateWithoutPointer(tester);
        await tester.pumpAndSettle();
        expect(find.byType(CupertinoAlertDialog), findsNothing);
        expect(find.byType(CupertinoDialogAction), findsNothing);
        await tester.tap(find.text('EMERGENCY STOP'));
        await tester.pumpAndSettle();
        expect(fake.calls, 1);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );

    for (final (platform, ios) in [
      (TargetPlatform.iOS, true),
      (TargetPlatform.android, false),
      (TargetPlatform.macOS, false),
    ]) {
      testWidgets(
        'a stop in flight on ${platform.name} spins the ${ios ? 'iOS' : 'Material'} indicator',
        (tester) async {
          await pumpButton(tester);
          fake.hold = Completer<void>();
          await activateWithoutPointer(tester);
          await tester.pumpAndSettle();
          if (ios) {
            tester
                .widget<CupertinoDialogAction>(
                  find.widgetWithText(CupertinoDialogAction, 'EMERGENCY STOP'),
                )
                .onPressed!();
          } else {
            await tester.tap(find.text('EMERGENCY STOP'));
          }
          await tester.pump();
          expect(
            find.byType(CupertinoActivityIndicator),
            ios ? findsOneWidget : findsNothing,
          );
          expect(find.byType(CircularProgressIndicator), findsOneWidget);
          fake.hold!.complete();
          await tester.pumpAndSettle();
        },
        variant: TargetPlatformVariant.only(platform),
      );
    }
  });

  // #1911 S4a: every Simple Mode shutter is the hold. A release before 500 ms
  // is a tap; the red fill and HOLD start at 500 ms; 2 s from pointer down is
  // one Emergency Stop; a release or slide-off between the two fires nothing.
  group('the shutter hold is Emergency Stop (#1911)', () {
    var taps = 0;
    Future<void> pumpShutter(WidgetTester tester, {bool enabled = true}) async {
      taps = 0;
      await pumpButton(
        tester,
        simpleMode: true,
        button: Center(
          child: SimpleShutterButton(
            running: false,
            onPressed: enabled ? () => taps++ : null,
          ),
        ),
      );
    }

    Future<TestGesture> press(WidgetTester tester) =>
        tester.startGesture(tester.getCenter(find.byKey(const Key('simple-shutter'))));

    testWidgets('a release at 99 ms is one tap and sends no stop', (tester) async {
      await pumpShutter(tester);
      final g = await press(tester);
      await tester.pump(const Duration(milliseconds: 99));
      await g.up();
      await tester.pump(const Duration(seconds: 3));
      expect(taps, 1);
      expect(fake.calls, 0);
      expect(find.text('HOLD'), findsNothing);
    });

    testWidgets('the red fill and HOLD start at 500 ms, not before', (tester) async {
      await pumpShutter(tester);
      final g = await press(tester);
      await tester.pump(const Duration(milliseconds: 499));
      expect(find.text('HOLD'), findsNothing);
      await tester.pump(const Duration(milliseconds: 2));
      expect(find.text('HOLD'), findsOneWidget);
      await g.up();
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a release at 1000 ms, after the fill started, fires nothing and is no tap', (tester) async {
      await pumpShutter(tester);
      final g = await press(tester);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.text('HOLD'), findsOneWidget);
      await g.up();
      await tester.pump(const Duration(seconds: 3));
      expect(taps, 0);
      expect(fake.calls, 0);
      expect(find.text('HOLD'), findsNothing, reason: 'the fill is gone');
    });

    testWidgets('1999 ms sends no stop; 2000 ms sends exactly one', (tester) async {
      await pumpShutter(tester);
      final g = await press(tester);
      await tester.pump(const Duration(milliseconds: 1999));
      expect(fake.calls, 0);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(fake.calls, 1);
      await tester.pump(const Duration(seconds: 3));
      await g.up();
      await tester.pump(const Duration(seconds: 3));
      expect(fake.calls, 1, reason: 'held on: still one stop');
      expect(taps, 0, reason: 'the release after a stop is no tap');
    });

    testWidgets('sliding off the shutter after the fill started cancels and fires nothing', (tester) async {
      await pumpShutter(tester);
      final g = await press(tester);
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.text('HOLD'), findsOneWidget);
      await g.moveBy(const Offset(200, 0));
      await tester.pump();
      expect(find.text('HOLD'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await g.up();
      await tester.pump(const Duration(seconds: 3));
      expect(fake.calls, 0);
      expect(taps, 0);
    });

    testWidgets('a second finger neither ends the hold nor makes it a tap', (tester) async {
      await pumpShutter(tester);
      for (final (held, calls) in [(1000, 0), (2000, 1)]) {
        final first = await press(tester);
        await tester.pump(const Duration(milliseconds: 600));
        final second = await press(tester);
        await tester.pump(const Duration(milliseconds: 100));
        await second.up();
        await tester.pump(Duration(milliseconds: held - 700));
        await first.up();
        await tester.pump(const Duration(seconds: 3));
        expect(taps, 0, reason: 'held $held ms');
        expect(fake.calls, calls, reason: 'held $held ms');
      }
    });

    testWidgets('a shutter greyed out for its own mode still holds for Emergency Stop', (tester) async {
      await pumpShutter(tester, enabled: false);
      final g = await press(tester);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await g.up();
      await tester.pump(const Duration(seconds: 3));
      expect(fake.calls, 1);
    });

    testWidgets('a keyboard or screen-reader activation is still a tap and never a stop', (tester) async {
      await pumpShutter(tester);
      final handle = tester.ensureSemantics();
      tester.semantics.tap(find.semantics.byLabel('Take a frame'));
      await tester.pump(const Duration(seconds: 3));
      expect(taps, 1);
      expect(fake.calls, 0);
      handle.dispose();
    });
  });
}
