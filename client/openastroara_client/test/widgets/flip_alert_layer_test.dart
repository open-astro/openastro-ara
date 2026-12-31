import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/main.dart';
import 'package:openastroara/screens/simple/simple_safety_alarm.dart';
import 'package:openastroara/services/night_mode_prefs_service.dart';
import 'package:openastroara/state/alarm/alarm_sound_state.dart';
import 'package:openastroara/state/alarm/safety_alarm_state.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/night_mode_state.dart';
import 'package:openastroara/state/settings/notifications_settings_state.dart';
import 'package:openastroara/state/shutdown_state.dart';
import 'package:openastroara/widgets/flip_alert_layer.dart';

import '../support/flip_alert_rig.dart';
import '../support/section_load.dart';

class _NightPrefs extends NightModePrefsService {
  @override
  Future<bool> load() async => false;
  @override
  Future<void> save(bool enabled) async {}
}

class _Silent extends SafetyAlarmController {
  _Silent() {
    playerFactory = RecordingPlayer.new;
  }
}

class _Shutdown extends ShutdownNotifier {
  @override
  ShutdownState build() => const ShutdownState();
  @override
  void show() => state = const ShutdownState(open: true);
  @override
  void hide() => state = const ShutdownState();
}

/// The real app root with a page in place of the launch router.
Future<ProviderContainer> _app(
  WidgetTester tester,
  FlipRig rig,
  Widget home, {
  bool entered = true,
}) async {
  final List<Override> overrides = [
    ...rig.overrides,
    nightModePrefsProvider.overrideWithValue(_NightPrefs()),
    safetyAlarmProvider.overrideWith(_Silent.new),
    shutdownProvider.overrideWith(_Shutdown.new),
  ];
  final c = ProviderContainer(overrides: overrides);
  addTearDown(c.dispose);
  if (entered) c.read(profileGatePassedProvider.notifier).pass();
  await tester.pumpWidget(
    UncontrolledProviderScope(container: c, child: OpenAstroAraApp(home: home)),
  );
  await _settle(tester);
  return c;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

/// Ends with an alert still up: its timers go with the container.
Future<void> _end(WidgetTester tester, ProviderContainer c) async {
  await tester.pumpWidget(const SizedBox.shrink());
  c.dispose();
  await _settle(tester);
}

final _popup = find.byKey(const Key('flip-alert'));
const _home = Scaffold(body: Text('the sky'));

/// Every way the keyboard has to a button, each followed by every key that
/// presses one.
Future<void> _tryKeys(WidgetTester tester) async {
  for (final move in [
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.tab,
  ]) {
    for (final press in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.space,
    ]) {
      await tester.sendKeyEvent(move);
      await tester.pump();
      await tester.sendKeyEvent(press);
      await _settle(tester);
    }
  }
}

class _NoOutput extends RecordingPlayer {
  @override
  Future<void> playLoop(String assetPath) async =>
      throw const AlarmSoundMissing(AlarmSoundProblem.noOutput);
}

void main() {
  for (final (look, simple) in [('Full', false), ('Simple', true)]) {
    testWidgets('the flip alert says why it makes no sound, in $look mode', (tester) async {
      final rig = FlipRig(simple: simple, player: _NoOutput());
      await _app(tester, rig, _home);
      rig.frame(left: 635);
      await _settle(tester);
      // The silent delay goes by first.
      await tester.pump(const Duration(seconds: 6));
      await _settle(tester);
      expect(_popup, findsOneWidget);
      expect(find.text('No alarm sound. This computer has no speaker or other sound output.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('flip-alert-keep')));
      await _settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('with Sound alert off the flip alert keeps an earlier reason to itself, in $look mode', (tester) async {
      final rig = FlipRig(simple: simple);
      final c = await _app(tester, rig, _home);
      await tester.runAsync(() => loadSection(c, notificationsSettingsProvider, 'notifications'));
      await c
          .read(alarmSoundProblemProvider.notifier)
          .ring(() async => throw const AlarmSoundMissing(AlarmSoundProblem.noOutput));
      rig.frame(left: 635);
      await _settle(tester);
      expect(find.textContaining('No alarm sound'), findsOneWidget);
      c.read(notificationsSettingsProvider.notifier).setSoundAlert(false);
      await _settle(tester);
      expect(_popup, findsOneWidget);
      expect(find.textContaining('No alarm sound'), findsNothing);
      await tester.tap(find.byKey(const Key('flip-alert-keep')));
      await _settle(tester);
    });

    testWidgets('the flip alert covers a pushed page and counts down, in $look mode', (tester) async {
      final rig = FlipRig(simple: simple);
      await _app(tester, rig, _home);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('the library')))).ignore();
      await tester.pumpAndSettle();
      expect(_popup, findsNothing);

      rig.frame(left: 635);
      await _settle(tester);
      expect(_popup, findsOneWidget);
      expect(find.text('The mount moves in 10:35'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('The mount moves in 10:34'), findsOneWidget);

      await tester.tap(find.byKey(const Key('flip-alert-keep')));
      await _settle(tester);
      expect(_popup, findsNothing);
      expect(find.text('the library'), findsOneWidget, reason: 'the page under it stays');
      expect(rig.sequences.stops, isEmpty);
    });

    testWidgets('Stop run stops the run, then says the mount tracks and offers the mount, in $look mode', (tester) async {
      final rig = FlipRig(simple: simple);
      await _app(tester, rig, _home);
      rig.frame();
      await _settle(tester);
      await tester.tap(find.byKey(const Key('flip-alert-stop')));
      await _settle(tester);
      expect(rig.sequences.stops, ['seq-1']);
      expect(find.text('Stopping the run…'), findsOneWidget);
      expect(find.byKey(const Key('flip-alert-park')), findsNothing);
      expect(find.textContaining('The mount moves in'), findsOneWidget, reason: 'the rig has not answered yet');

      rig.frame(state: 'stopped', flag: false, left: null);
      await _settle(tester);
      expect(find.text('Stopping the run…'), findsOneWidget);
      expect(find.byKey(const Key('flip-alert-countdown')), findsNothing, reason: 'no flip is coming');

      rig.frame(type: 'sequence.stopped', state: 'stopped', flag: false, left: null);
      await _settle(tester);
      expect(find.text('The run is stopped'), findsOneWidget);
      expect(find.textContaining('The mount is tracking again'), findsOneWidget);

      rig.mount.error = StateError('Mount is not connected');
      await tester.tap(find.byKey(const Key('flip-alert-park')));
      await _settle(tester);
      expect(find.textContaining('Mount is not connected'), findsOneWidget);

      rig.mount.error = null;
      await tester.tap(find.byKey(const Key('flip-alert-stop-tracking')));
      await _settle(tester);
      expect(rig.mount.commands, ['park', 'tracking:false']);
      expect(find.text('The mount has stopped tracking.'), findsOneWidget);
      expect(find.byKey(const Key('flip-alert-stop-tracking')), findsNothing);
      await tester.tap(find.byKey(const Key('flip-alert-close')));
      await _settle(tester);
      expect(_popup, findsNothing);
    });

    testWidgets('arrows, Tab, Enter and Space press nothing on the flip alert, in $look mode', (tester) async {
      final rig = FlipRig(simple: simple);
      final c = await _app(tester, rig, _home);
      rig.frame();
      await _settle(tester);
      await _tryKeys(tester);
      expect(rig.sequences.stops, isEmpty);
      expect(find.byKey(const Key('flip-alert-keep')), findsOneWidget, reason: 'the question is still open');

      // The same for what it offers after a stop: Stop tracking, Park, Close.
      await tester.tap(find.byKey(const Key('flip-alert-stop')));
      rig.frame(type: 'sequence.stopped', state: 'stopped', flag: false, left: null);
      await _settle(tester);
      expect(find.byKey(const Key('flip-alert-park')), findsOneWidget);
      await _tryKeys(tester);
      expect(rig.mount.commands, isEmpty);
      expect(find.byKey(const Key('flip-alert-close')), findsOneWidget);
      await _end(tester, c);
    });

    testWidgets('a window that opens under the flip alert gets the keyboard only after it, in $look mode', (tester) async {
      final rig = FlipRig(simple: simple);
      await _app(tester, rig, _home);
      rig.frame();
      await _settle(tester);
      var pressed = 0;
      showDialog<void>(
        context: tester.element(find.text('the sky')),
        builder: (_) => AlertDialog(
          actions: [TextButton(autofocus: true, onPressed: () => pressed++, child: const Text('Park now'))],
        ),
      ).ignore();
      await tester.pumpAndSettle();
      expect(find.text('Park now'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _tryKeys(tester);
      expect(pressed, 0);
      expect(_popup, findsOneWidget);
      expect(rig.sequences.stops, isEmpty);

      await tester.tap(find.byKey(const Key('flip-alert-keep')));
      await _settle(tester);
      expect(_popup, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(pressed, 1, reason: 'the window has the keyboard now');
    });

    testWidgets('a screen reader presses the buttons of the flip alert, in $look mode', (tester) async {
      final semantics = tester.ensureSemantics();
      final rig = FlipRig(simple: simple);
      final c = await _app(tester, rig, _home);
      rig.frame();
      await _settle(tester);
      tester.semantics.tap(find.semantics.byLabel('Stop run'));
      await _settle(tester);
      expect(rig.sequences.stops, ['seq-1']);
      await _end(tester, c);
      semantics.dispose();
    });
  }

  testWidgets('the shut down window over the flip alert has the keyboard, and the alert after it', (tester) async {
    final rig = FlipRig();
    final c = await _app(tester, rig, _home);
    bool alertHasKeys() => FocusManager.instance.primaryFocus!.debugLabel == 'Flip alert';
    rig.frame();
    await _settle(tester);
    expect(alertHasKeys(), isTrue);
    c.read(shutdownProvider.notifier).show();
    await _settle(tester);
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'Shut down');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(c.read(shutdownProvider).open, isFalse);
    expect(alertHasKeys(), isTrue);
    await _end(tester, c);
  });

  testWidgets('the safety alarm shows first, and silencing it leaves the flip alert and the page', (tester) async {
    final rig = FlipRig();
    await _app(tester, rig, _home);
    rig.frame();
    await _settle(tester);
    expect(_popup, findsOneWidget);

    rig.send('safety.unsafe', {'reasons': ['wind']});
    await tester.pump(const Duration(seconds: 1));
    expect(_popup, findsNothing);
    await tester.tap(find.text('Silence alarm'));
    await tester.pump(const Duration(seconds: 1));
    await _settle(tester);
    expect(find.text('Silence alarm'), findsNothing);
    expect(_popup, findsOneWidget);
    await tester.tap(find.byKey(const Key('flip-alert-keep')));
    await _settle(tester);
    expect(find.text('the sky'), findsOneWidget);
  });

  testWidgets('Simple Mode shows its safety alarm before the flip alert too', (tester) async {
    final rig = FlipRig(simple: true);
    final c = await _app(tester, rig, _home);
    rig.frame();
    rig.send('safety.unsafe', {'reasons': ['wind']});
    await _settle(tester);
    expect(find.byKey(const Key('simple-safety-alarm')), findsOneWidget);
    expect(_popup, findsNothing);
    await tester.tap(find.byKey(const Key('simple-safety-silence')));
    await _settle(tester);
    expect(_popup, findsOneWidget);
    await _end(tester, c);
  });

  testWidgets('no key answers the flip alert, and the page has the keyboard back after it', (tester) async {
    final rig = FlipRig();
    var spaces = 0;
    final page = FocusNode();
    addTearDown(page.dispose);
    await _app(
      tester,
      rig,
      CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.space): () => spaces++},
        child: Focus(focusNode: page, child: _home),
      ),
    );
    page.requestFocus();
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(spaces, 1);

    rig.frame();
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _settle(tester);
    expect(spaces, 1);
    expect(_popup, findsOneWidget);
    expect(rig.sequences.stops, isEmpty);

    // The mount moves: Space is the Stop Mount key again.
    rig.frame(flag: false, left: null);
    await _settle(tester);
    expect(_popup, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(spaces, 2);
  });

  testWidgets('the alert waits for the shell, and stays when a lost link sends the user out of it', (tester) async {
    final rig = FlipRig();
    final c = await _app(tester, rig, _home, entered: false);
    rig.frame();
    await _settle(tester);
    expect(_popup, findsNothing);

    rig.runs('seq-1', left: 323);
    c.read(profileGatePassedProvider.notifier).pass();
    await _settle(tester);
    expect(find.text('The mount moves in 5:23'), findsOneWidget);
    rig.link(c, false);
    c.read(profileGatePassedProvider.notifier).reset();
    await _settle(tester);
    expect(_popup, findsOneWidget);
    await _end(tester, c);
  });

  testWidgets('the flip alert fits a phone in Portuguese at 2x text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rig = FlipRig(companion: true, simple: true);
    final c = ProviderContainer(overrides: rig.overrides);
    addTearDown(c.dispose);
    c.read(profileGatePassedProvider.notifier).pass();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          locale: const Locale('pt', 'BR'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
            child: SafetyAlarmLayer(child: FlipAlertLayer(child: child!)),
          ),
          home: _home,
        ),
      ),
    );
    rig.frame(left: 636);
    await _settle(tester);
    expect(find.text('A montagem se move em 10:36'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('flip-alert-stop')));
    await tester.tap(find.byKey(const Key('flip-alert-stop')));
    rig.frame(type: 'sequence.stopped', state: 'stopped', flag: false, left: null);
    await _settle(tester);
    expect(find.text('A sessão foi parada'), findsOneWidget);
    expect(find.text('Fechar'), findsOneWidget);
  });
}
