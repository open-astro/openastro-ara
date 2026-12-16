import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/alarm/safety_alarm_state.dart';
import 'package:openastroara/state/alarm/flip_alert_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/widgets/sky_atlas/linux_planetarium_overlay.dart';

const _channel = MethodChannel('org.openastro.openastroara/planetarium');

class _Alarm extends SafetyAlarmController {
  @override
  SafetyAlarmState build() => const SafetyAlarmState();

  void show(bool on) => state = state.copyWith(pending: on);
}

class _Alert extends FlipAlertNotifier {
  @override
  FlipAlert? build() => null;
}

void main() {
  testWidgets('a window that grew while Planning was hidden re-pushes the bounds after showing', (t) async {
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      final a = call.arguments;
      calls.add(call.method == 'setBounds'
          ? 'setBounds ${(a as Map)['width']}x${a['height']}'
          : call.method == 'setVisible'
              ? 'setVisible ${(a as Map)['visible']}'
              : call.method);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));

    final size = ValueNotifier(const Size(400, 300));
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await t.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorObservers: [planetariumRouteObserver],
        home: Align(
          alignment: Alignment.topLeft,
          child: ValueListenableBuilder<Size>(
            valueListenable: size,
            builder: (context, s, _) =>
                SizedBox.fromSize(size: s, child: const LinuxPlanetariumOverlay()),
          ),
        ),
      ),
    ));
    await t.pump();
    expect(calls, containsAllInOrder(['setBounds 400.0x300.0', 'setVisible true']));

    // Another tab, then the window grows while Planning is hidden.
    container.read(selectedTabIndexProvider.notifier).select(1);
    await t.pump();
    await t.pump();
    size.value = const Size(800, 600);
    await t.pump();
    await t.pump();
    calls.clear();

    // Back to Planning: in its place, shown, then the current bounds again,
    // even though the hidden resize already sent them once.
    container.read(selectedTabIndexProvider.notifier).select(0);
    await t.pump();
    await t.pump();
    expect(calls, ['setBounds 800.0x600.0', 'setVisible true', 'setBounds 800.0x600.0']);
  });

  testWidgets('loaded offstage with its tickers off, the native overlay hides', (t) async {
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'setVisible') calls.add('setVisible ${(call.arguments as Map)['visible']}');
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));

    final ticking = ValueNotifier(true);
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(
        navigatorObservers: [planetariumRouteObserver],
        home: ValueListenableBuilder<bool>(
          valueListenable: ticking,
          builder: (context, on, _) =>
              TickerMode(enabled: on, child: const LinuxPlanetariumOverlay()),
        ),
      ),
    ));
    await t.pump();
    expect(calls.last, 'setVisible true');

    // Simple Mode shows a frame: the sky stays mounted with its tickers off.
    ticking.value = false;
    await t.pump();
    await t.pump();
    expect(calls.last, 'setVisible false');
  });

  testWidgets('the safety alarm hides the native sky, which would draw over it', (t) async {
    final calls = <bool>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'setVisible') calls.add((call.arguments as Map)['visible'] as bool);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));
    final container = ProviderContainer(overrides: [safetyAlarmProvider.overrideWith(_Alarm.new)]);
    addTearDown(container.dispose);
    await t.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: LinuxPlanetariumOverlay()),
    ));
    await t.pump();
    expect(calls.last, isTrue);

    final alarm = container.read(safetyAlarmProvider.notifier) as _Alarm;
    alarm.show(true);
    await t.pump();
    expect(calls.last, isFalse);
    alarm.show(false);
    await t.pump();
    expect(calls.last, isTrue);
  });

  testWidgets('the native overlay hides under the flip alert, which no route announces (#1589)', (t) async {
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'setVisible') calls.add('setVisible ${(call.arguments as Map)['visible']}');
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));
    final alert = _Alert();
    await t.pumpWidget(ProviderScope(
      overrides: [flipAlertProvider.overrideWith(() => alert)],
      child: const MaterialApp(home: LinuxPlanetariumOverlay(url: 'http://127.0.0.1:1/')),
    ));
    await t.pump();
    expect(calls.last, 'setVisible true');
    alert.state = const FlipAlert(sequenceId: 's', runId: 'r');
    await t.pump();
    await t.pump();
    expect(calls.last, 'setVisible false');
    alert.state = null;
    await t.pump();
    await t.pump();
    expect(calls.last, 'setVisible true');
  });
}
