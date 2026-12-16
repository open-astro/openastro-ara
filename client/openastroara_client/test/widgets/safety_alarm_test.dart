import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/server_api.dart';
import 'package:openastroara/state/alarm/safety_alarm_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/ws/client_session_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/theme/ara_theme.dart';
import 'package:openastroara/widgets/safety_alarm.dart';

/// Drives alarm state manually — no WS, no player, no prefs.
class _ManualAlarm extends SafetyAlarmController {
  @override
  SafetyAlarmState build() => const SafetyAlarmState();

  void startPending(String reason) =>
      state = state.copyWith(pending: true, reason: reason);

  @override
  void silence() {
    if (state.pending || state.ringing) {
      state = state.copyWith(pending: false, ringing: false);
    }
  }
}

class _Rig implements ServerApi {
  int stops = 0;

  @override
  Future<EmergencyStopResult> emergencyStop() async {
    stops++;
    return const EmergencyStopResult(
      alreadyInProgress: false,
      runsAborted: 0,
      exposureAborted: false,
      guidingStopped: false,
      mountStopped: true,
      flatPanelLightOff: false,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
      'Silence closes the alarm and nothing else',
      (tester) async {
    final container = ProviderContainer(overrides: [
      safetyAlarmProvider.overrideWith(_ManualAlarm.new),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Stack(fit: StackFit.expand, children: [Text('UNDERLYING SCREEN'), FullSafetyAlarm()]),
          ),
        ),
      ),
    );

    (container.read(safetyAlarmProvider.notifier) as _ManualAlarm)
        .startPending('wind over the limit');
    await tester.pumpAndSettle();

    expect(find.text('SAFETY ALERT'), findsOneWidget);
    expect(find.textContaining('wind'), findsOneWidget);

    await tester.tap(find.text('Silence alarm'));
    await tester.pumpAndSettle();

    expect(find.text('SAFETY ALERT'), findsNothing);
    expect(find.text('UNDERLYING SCREEN'), findsOneWidget);
  });

  testWidgets('the alarm dialog speaks Brazilian Portuguese when that is the language (#1751)',
      (tester) async {
    final container = ProviderContainer(overrides: [
      safetyAlarmProvider.overrideWith(_ManualAlarm.new),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          locale: Locale('pt', 'BR'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Stack(fit: StackFit.expand, children: [Text('UNDERLYING SCREEN'), FullSafetyAlarm()]),
          ),
        ),
      ),
    );

    // No reason from the rig: the dialog states the default itself.
    (container.read(safetyAlarmProvider.notifier) as _ManualAlarm)
        .startPending('');
    await tester.pumpAndSettle();

    expect(find.text('ALERTA DE SEGURANÇA'), findsOneWidget);
    expect(find.text('Condições INSEGURAS.'), findsOneWidget);
    expect(find.text('Silenciar alarme'), findsOneWidget);
    expect(find.text('SAFETY ALERT'), findsNothing);
    expect(find.text('Silence alarm'), findsNothing);
  });

  testWidgets('safety.safe closes the alarm too',
      (tester) async {
    final container = ProviderContainer(overrides: [
      safetyAlarmProvider.overrideWith(_ManualAlarm.new),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Stack(fit: StackFit.expand, children: [Text('UNDERLYING SCREEN'), FullSafetyAlarm()]),
          ),
        ),
      ),
    );

    final alarm =
        container.read(safetyAlarmProvider.notifier) as _ManualAlarm;
    alarm.startPending('unsafe');
    await tester.pumpAndSettle();
    expect(find.text('SAFETY ALERT'), findsOneWidget);

    alarm.silence(); // the safety.safe path lands here too
    await tester.pumpAndSettle();

    expect(find.text('SAFETY ALERT'), findsNothing);
    expect(find.text('UNDERLYING SCREEN'), findsOneWidget);
  });

  // #1843 A4: the theme error is error-text now; the alarm stays Fault Red.
  testWidgets('the alarm icon and Silence button stay Fault Red', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [safetyAlarmProvider.overrideWith(_ManualAlarm.new)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAraTheme(),
          home: const Scaffold(
            body: Stack(fit: StackFit.expand, children: [Text('UNDERLYING SCREEN'), FullSafetyAlarm()]),
          ),
        ),
      ),
    );

    (container.read(safetyAlarmProvider.notifier) as _ManualAlarm).startPending(
      'unsafe',
    );
    await tester.pumpAndSettle();

    final icon = tester.widget<Icon>(find.byIcon(Icons.notifications_active));
    expect(icon.color, AraColors.accentError);
    final silence = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Silence alarm'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(silence.style?.backgroundColor?.resolve({}), AraColors.accentError);
  });

  // Full puts the alarm above the Navigator: no dialog can open from there.
  testWidgets('on the alarm a keyboard presses Emergency Stop twice', (
    tester,
  ) async {
    final api = _Rig();
    final page = FocusNode();
    addTearDown(page.dispose);
    final container = ProviderContainer(
      overrides: [
        safetyAlarmProvider.overrideWith(_ManualAlarm.new),
        activeServerProvider.overrideWithValue(
          const AraServer(hostname: 'rig.test', port: 5555),
        ),
        serverApiFactoryProvider.overrideWithValue((_) => api),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) =>
              Stack(children: [child!, const FullSafetyAlarm()]),
          home: Scaffold(body: TextField(focusNode: page)),
        ),
      ),
    );
    page.requestFocus();
    await tester.pump();
    (container.read(safetyAlarmProvider.notifier) as _ManualAlarm).startPending(
      'unsafe',
    );
    await tester.pump();
    await tester.pump();

    // The first Tab goes to Silence, the second to the stop.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('Press again'), findsOneWidget);
    expect(api.stops, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(api.stops, 1);
    await tester.pump();
    expect(find.text('SAFETY ALERT'), findsNothing);
    expect(page.hasFocus, isTrue, reason: 'the keyboard is back on the page');
    await tester.pump(const Duration(seconds: 11));
  });
}
