import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/state/equipment/filter_wheel_state.dart';
import 'package:openastroara/state/imaging/exposure_state.dart';
import 'package:openastroara/state/settings/filter_wheel_labels_state.dart';
import 'package:openastroara/widgets/imaging/exposure_controls_panel.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';

import '../../support/screen_words.dart';

class _FakeWheelNotifier extends FilterWheelNotifier {
  final List<int> changeCalls = [];
  int refreshCalls = 0;
  bool failMoves = false;
  bool failInFlight = false;
  // How long a successful move takes before the wheel reports the landing
  // (so a test can observe the busy state mid-flight).
  Duration moveDelay = Duration.zero;
  // What the wheel reports AFTER a move lands (default: the named _wheelAt
  // slots). Set to an unnamed-slot list to simulate a driver that never names
  // a position.
  List<FilterSlot>? slotsOverride;
  bool refuseMoves = false;
  @override
  Future<FilterWheelStatus?> build() async => null;
  @override
  Future<void> refresh([EquipmentDeviceClient<FilterWheelStatus>? client]) async {
    refreshCalls++;
    // No-op by design: the fake manages state via park(). The base refresh
    // would set state to AsyncData(null) — no API client exists in tests —
    // which the exposure controller reads as "wheel gone".
  }

  @override
  Future<bool> changeFilter(int position) async {
    changeCalls.add(position); // the driver was asked
    if (refuseMoves) return false;
    if (failMoves) throw StateError('driver rejected the move');
    if (failInFlight) {
      // Accepted (returns true) but the wheel never reaches the target: it
      // starts turning, then stalls and reports back where it was.
      final current = state.asData?.value;
      final oldSlot = current?.currentSlot;
      final slots = current?.slots ?? const [];
      park(FilterWheelStatus(
        deviceId: 'fw',
        name: 'FILTERWHEEL',
        connectionState: EquipmentConnectionState.connected,
        runtimeState: 'moving',
        currentSlot: null,
        slots: slots,
      ));
      await Future<void>.delayed(Duration.zero);
      park(FilterWheelStatus(
        deviceId: 'fw',
        name: 'FILTERWHEEL',
        connectionState: EquipmentConnectionState.connected,
        runtimeState: 'idle',
        currentSlot: oldSlot,
        slots: slots,
      ));
      return true;
    }
    if (moveDelay > Duration.zero) {
      await Future<void>.delayed(moveDelay);
    }
    park(FilterWheelStatus(
      deviceId: 'fw',
      name: 'FILTERWHEEL',
      connectionState: EquipmentConnectionState.connected,
      runtimeState: 'idle',
      currentSlot: position,
      slots: slotsOverride ??
          const [
            FilterSlot(position: 0, name: 'L', focusOffset: 0),
            FilterSlot(position: 1, name: 'Ha', focusOffset: 0),
            FilterSlot(position: 2, name: 'OIII', focusOffset: 0),
          ],
    ));
    return true;
  }

  void park(FilterWheelStatus status) => state = AsyncData(status);
}

FilterWheelStatus _wheelAt(int position, {bool connected = true}) =>
    FilterWheelStatus(
      deviceId: 'fw',
      name: 'FILTERWHEEL',
      connectionState: connected
          ? EquipmentConnectionState.connected
          : EquipmentConnectionState.disconnected,
      runtimeState: 'idle',
      currentSlot: position,
      slots: const [
        FilterSlot(position: 0, name: 'L', focusOffset: 0),
        FilterSlot(position: 1, name: 'Ha', focusOffset: 0),
        FilterSlot(position: 2, name: 'OIII', focusOffset: 0),
      ],
    );

Future<ProviderContainer> _pump(WidgetTester tester,
    {List<String>? labels,
    CameraStatus? cameraStatus,
    int initialBin = 1,
    bool awaitCamera = true,
    Locale? locale}) async {
  final container = ProviderContainer(overrides: [
    if (labels != null) ...[
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      // The picker shows only with a wheel connected (#2248): one named by
      // the labels, its slot not reported yet so nothing re-tags the capture.
      filterWheelProvider.overrideWith(() => _ParkedWheel(labels)),
    ],
    cameraStatusProvider.overrideWith(() => _FixedCameraStatus(cameraStatus)),
    exposureControllerProvider.overrideWith(() => _FixedExposure(initialBin)),
  ]);
  if (labels != null) _FixedLabels.labels = labels;
  // Resolve the camera status before the first frame so the dropdown's first
  // build already sees the camera's real bin range. Pass awaitCamera: false
  // to model the real mount order (provider still loading at first build,
  // capabilities arriving on a later frame).
  if (awaitCamera) await container.read(cameraStatusProvider.future);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: ExposureControlsPanel()),
    ),
  ));
  return container;
}

/// A connected wheel whose slots carry [names] (blanks skipped), slot unknown.
class _ParkedWheel extends _FakeWheelNotifier {
  final List<String> names;
  _ParkedWheel(this.names);
  @override
  Future<FilterWheelStatus?> build() async => FilterWheelStatus(
    deviceId: 'fw',
    name: 'FILTERWHEEL',
    connectionState: EquipmentConnectionState.connected,
    runtimeState: 'idle',
    currentSlot: null,
    slots: [
      for (var i = 0; i < names.length; i++)
        if (names[i].isNotEmpty)
          FilterSlot(position: i, name: names[i], focusOffset: 0),
    ],
  );
}

class _FixedLabels extends FilterWheelLabelsNotifier {
  static List<String> labels = const [];
  @override
  LoadedSection<FilterWheelLabels> build() => LoadedSection(
    value: FilterWheelLabels(labels: labels),
    source: SectionSource.rig,
  );
}

class _NotLoadedLabels extends FilterWheelLabelsNotifier {
  @override
  LoadedSection<FilterWheelLabels> build() => const LoadedSection();
}

class _FixedCameraStatus extends CameraStatusNotifier {
  final CameraStatus? status;
  _FixedCameraStatus(this.status);
  @override
  Future<CameraStatus?> build() async => status;
}

class _FixedExposure extends ExposureController {
  final int initialBin;
  _FixedExposure(this.initialBin);
  @override
  ExposureParams build() => ExposureParams(bin: initialBin);
}

/// A connected camera whose (symmetric) bin range tops out at [max].
CameraStatus _cameraWithMaxBin(int max) => CameraStatus.fromJson({
      'state': 'connected',
      'capabilities': {
        'sensor_width': 100,
        'sensor_height': 100,
        'min_bin_x': 1,
        'max_bin_x': max,
        'min_bin_y': 1,
        'max_bin_y': max,
      },
      'runtime': {'state': 'idle'},
    });

void main() {
  testWidgets('no line of the capture controls stays English in Brazilian Portuguese (#1751)', (tester) async {
    Future<Set<String>> lines(Locale locale) async {
      await _pump(tester, labels: const ['Ha'], locale: locale);
      await tester.pumpAndSettle();
      return linesIn(find.byType(ExposureControlsPanel));
    }

    expect(
      leftEnglish(
        await lines(const Locale('en')),
        await lines(const Locale('pt', 'BR')),
        shared: {'Offset', 'Bin', '1x1', 'Light', 'Ha', 'L'},
      ),
      isEmpty,
    );
  });

  testWidgets('PR #71: the filter picker exists and drives filterSlot',
      (tester) async {
    final container =
        await _pump(tester, labels: ['L', 'Ha', 'OIII', '', '']);
    await tester.pumpAndSettle();
    expect(find.text('Filter'), findsOneWidget);

    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();

    // The pick moves the wheel to Ha's slot; the wheel's landing (not the
    // pick) then names the capture.
    final wheel = container.read(filterWheelProvider.notifier) as _FakeWheelNotifier;
    expect(wheel.changeCalls, [1], reason: 'picking Ha commands the wheel there');
    // Empty slots never appear as choices.
    expect(find.text(''), findsNothing);
  });

  testWidgets('r1: duplicate slot labels dedupe instead of crashing the picker',
      (tester) async {
    // Two slots labelled 'Ha' would trip DropdownButtonFormField's
    // exactly-one-item-per-value assertion without the keep-first dedupe.
    final container = await _pump(tester, labels: ['L', 'Ha', 'Ha', 'OIII']);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    expect(find.text('Ha'), findsOneWidget, reason: 'the duplicate collapses to one choice');
    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();
    final wheel = container.read(filterWheelProvider.notifier) as _FakeWheelNotifier;
    expect(wheel.changeCalls, [1], reason: 'the kept-first Ha is slot 1');
  });

  testWidgets('a stored filter not among the labels stays selectable',
      (tester) async {
    final container = await _pump(tester, labels: ['Ha', 'OIII']);
    await tester.pumpAndSettle();
    // The default filterSlot 'L' isn't in the labels — it must still render
    // as the current selection rather than being silently dropped.
    expect(container.read(exposureControllerProvider).filterSlot, 'L');
    expect(find.text('L'), findsOneWidget);
  });

  testWidgets('a pick during the confirm flash does not drop the busy state',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    wheel.park(_wheelAt(0)); // on L
    wheel.moveDelay = const Duration(milliseconds: 400);
    await tester.pump();

    DropdownButtonFormField<String> field() => tester
        .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>));

    // First pick: long move (400 ms) so the confirm flash (600 ms) is still
    // playing after the menu cycles through close + reopen.
    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last);
    await tester.pump(const Duration(milliseconds: 50)); // busy mid-flight
    await tester.pump(const Duration(milliseconds: 400)); // move lands -> flash
    expect(field().onChanged, isNotNull,
        reason: 'enabled during the confirm flash');

    // Pick OIII DURING the flash — the busy state must survive the
    // interrupted flash's whenComplete.
    await tester.tap(find.text('Ha').last); // open (value is now Ha)
    await tester.pump(const Duration(milliseconds: 300)); // menu fully open
    await tester.tap(find.text('OIII').last);
    await tester.pump(const Duration(milliseconds: 50));
    expect(wheel.changeCalls, [1, 2], reason: 'the second pick was commanded');
    expect(field().onChanged, isNull,
        reason: 'the interrupted confirm flash must not drop the new busy state');
    expect(field().decoration.enabledBorder, isNotNull,
        reason: 'busy border stays while the new move is in flight');

    // Let everything settle and finish the pending timers.
    await tester.pump(const Duration(milliseconds: 500)); // second move lands
    await tester.pumpAndSettle();
    expect(container.read(exposureControllerProvider).filterSlot, 'OIII');
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('the reconcile poll re-reads the daemon while a move is pending',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    wheel.park(_wheelAt(0));
    wheel.moveDelay = const Duration(seconds: 10); // landing arrives late
    await tester.pump();

    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last);
    await tester.pump(const Duration(milliseconds: 100));

    final before = wheel.refreshCalls;
    await tester.pump(const Duration(milliseconds: 1600)); // one reconcile tick
    expect(wheel.refreshCalls, greaterThan(before),
        reason: 'the picker re-reads the daemon at the fast cadence while '
            'waiting for the landing');

    // The daemon catches up — the move lands.
    wheel.park(_wheelAt(1));
    await tester.pumpAndSettle();
    expect(container.read(exposureControllerProvider).filterSlot, 'Ha');
    // Let the fake's delayed move complete so no timers outlive the test.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('a filter pick refused for another action is a refused pill', (tester) async {
    final container = ProviderContainer(overrides: [
      simpleModeActiveProvider.overrideWithValue(true),
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();
    final wheel = container.read(filterWheelProvider.notifier) as _FakeWheelNotifier;
    wheel.park(_wheelAt(0));
    wheel.refuseMoves = true;
    await tester.pump();
    final field = tester.widget<DropdownButtonFormField<String>>(find.byType(DropdownButtonFormField<String>));
    field.onChanged!('Ha');
    await tester.pump();
    await tester.pump();
    expect(container.read(simpleMessagesProvider).single.kind, SimpleMessageKind.refused);
    await tester.pump(kSimpleResultLife);
  });

  testWidgets('the picker disables + pulses while the wheel is moving',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    wheel.park(_wheelAt(0)); // parked on L
    await tester.pump();

    DropdownButtonFormField<String> field() => tester
        .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>));
    expect(field().onChanged, isNotNull, reason: 'enabled while parked');

    // Wheel starts turning — the picker disables and the busy border shows.
    wheel.park(FilterWheelStatus(
      deviceId: 'fw',
      name: 'FILTERWHEEL',
      connectionState: EquipmentConnectionState.connected,
      runtimeState: 'moving',
      currentSlot: null,
      slots: const [
        FilterSlot(position: 0, name: 'L', focusOffset: 0),
        FilterSlot(position: 1, name: 'Ha', focusOffset: 0),
        FilterSlot(position: 2, name: 'OIII', focusOffset: 0),
      ],
    ));
    await tester.pump();
    expect(field().onChanged, isNull, reason: 'disabled while the wheel turns');
    expect(field().decoration.enabledBorder, isNotNull,
        reason: 'busy border pulse is active');

    // Wheel lands on Ha — re-enabled, value shows.
    wheel.park(_wheelAt(1));
    await tester.pumpAndSettle();
    expect(field().onChanged, isNotNull, reason: 're-enabled after landing');
    expect(field().decoration.enabledBorder, isNull,
        reason: 'busy border cleared after landing');
    expect(container.read(exposureControllerProvider).filterSlot, 'Ha');
  });

  for (final reduce in [false, true]) {
    testWidgets('a moving wheel blinks the underline green, as Simple Mode does; steady with reduce motion: $reduce',
        (tester) async {
      final container = ProviderContainer(overrides: [
        filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
        filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
      ]);
      _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduce),
            child: const Scaffold(body: ExposureControlsPanel()),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final wheel = container.read(filterWheelProvider.notifier) as _FakeWheelNotifier;
      wheel.park(FilterWheelStatus(
        deviceId: 'fw',
        name: 'FILTERWHEEL',
        connectionState: EquipmentConnectionState.connected,
        runtimeState: 'moving',
        currentSlot: null,
        slots: const [FilterSlot(position: 0, name: 'L', focusOffset: 0)],
      ));
      await tester.pump();
      Color underline() => (tester
              .widget<DropdownButtonFormField<String>>(find.byType(DropdownButtonFormField<String>))
              .decoration
              .disabledBorder as UnderlineInputBorder)
          .borderSide
          .color;
      expect(underline(), AraColors.accentConnected, reason: 'green, never the fault red');
      await tester.pump(const Duration(milliseconds: 300));
      if (reduce) {
        expect(underline(), AraColors.accentConnected, reason: 'reduce motion: no blink');
      } else {
        expect(underline(), isNot(AraColors.accentConnected), reason: 'it blinks');
      }
      wheel.park(_wheelAt(0));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('picking a filter also moves the connected wheel to that slot',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    wheel.park(_wheelAt(0)); // wheel parked on L
    await tester.pump();

    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();

    expect(container.read(exposureControllerProvider).filterSlot, 'Ha');
    expect(wheel.changeCalls, [1],
        reason: 'Ha is slot 1 — picking it must command the wheel there');
    // The controlled button must now DISPLAY Ha (it follows the state).
    expect(
      find.descendant(
        of: find.byType(DropdownButton<String>),
        matching: find.text('Ha'),
      ),
      findsOneWidget,
      reason: 'the picker shows the wheel\'s new filter after a successful move',
    );
  });

  testWidgets('while a plan runs, a filter change asks first; Cancel leaves the wheel alone (ADR 0013)',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
      sequenceRunStateProvider.overrideWith(_PlanRunning.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();
    final wheel = container.read(filterWheelProvider.notifier) as _FakeWheelNotifier;
    wheel.park(_wheelAt(0));
    await tester.pump();

    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();
    expect(find.text('A plan is running. Change the filter anyway?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(wheel.changeCalls, isEmpty);

    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change anyway'));
    await tester.pump();
    expect(wheel.changeCalls, [1]);
    wheel.park(_wheelAt(1));
    await tester.pumpAndSettle();
  });

  testWidgets('picking the already-current slot does not re-move the wheel',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    // Connect at L (the daemon-side first-connect home is a no-op there), then the wheel
    // is moved to Ha via the panel — the picker follows.
    wheel.park(_wheelAt(0));
    await tester.pump();
    wheel.park(_wheelAt(1)); // wheel now on Ha
    await tester.pump();

    // The dropdown mirrors the wheel (value = Ha); pick Ha again.
    await tester.tap(find.text('Ha').last); // open the dropdown
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last); // select Ha from the menu
    await tester.pumpAndSettle();

    expect(container.read(exposureControllerProvider).filterSlot, 'Ha');
    expect(wheel.changeCalls, isEmpty,
        reason: 'already on Ha — nothing to move');
  });

  testWidgets('a move accepted but failing in flight leaves no stale tag',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    wheel.park(_wheelAt(0)); // wheel on L
    wheel.failInFlight = true; // 202 accepted, but the motor never lands
    await tester.pump();

    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();

    // No optimistic tag: the picker stays truthful to the wheel (L) even
    // though the move was ACCEPTED — the capture is never tagged with a
    // filter that isn't actually in the light path.
    expect(container.read(exposureControllerProvider).filterSlot, 'L');
    expect(wheel.changeCalls, [1], reason: 'the move was commanded');
    expect(
      find.descendant(
        of: find.byType(DropdownButton<String>),
        matching: find.text('L'),
      ),
      findsOneWidget,
      reason: 'the picker still displays the wheel\'s actual filter',
    );
  });

  testWidgets("a connected wheel's names replace the local labels",
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    // Local labels say 'Ha'; the driver (AlpacaBridge) names that slot 'Hα'.
    // The wheel's name is the truth, so the picker offers 'Hα' only.
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    wheel.park(FilterWheelStatus(
      deviceId: 'fw',
      name: 'FILTERWHEEL',
      connectionState: EquipmentConnectionState.connected,
      runtimeState: 'idle',
      currentSlot: 0,
      slots: const [
        FilterSlot(position: 0, name: 'L', focusOffset: 0),
        FilterSlot(position: 1, name: 'Hα', focusOffset: 0),
        FilterSlot(position: 2, name: 'OIII', focusOffset: 0),
      ],
    ));
    await tester.pump();

    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    expect(find.text('Ha'), findsNothing,
        reason: "the stale local label isn't offered");
    await tester.tap(find.text('Hα').last);
    await tester.pumpAndSettle();
    expect(wheel.changeCalls, [1]);
  });

  testWidgets("labels beyond the connected wheel's slots aren't offered",
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    // A one-slot wheel: 'Ha' and 'OIII' have no physical slot.
    wheel.park(FilterWheelStatus(
      deviceId: 'fw',
      name: 'FILTERWHEEL',
      connectionState: EquipmentConnectionState.connected,
      runtimeState: 'idle',
      currentSlot: 0,
      slots: const [FilterSlot(position: 0, name: 'L', focusOffset: 0)],
    ));
    await tester.pump();

    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    expect(find.text('Ha'), findsNothing);
    expect(find.text('OIII'), findsNothing);
    expect(wheel.changeCalls, isEmpty);
  });

  testWidgets('a stale picked name on a connected wheel says so', (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    // The capture is tagged 'Ha' offline, then a one-slot wheel ('L' only)
    // connects without reporting its slot yet, so the follow-logic can't
    // re-tag it: the stale value stays at the head of the picker, not blanked.
    container.read(exposureControllerProvider.notifier).setFilterSlot('Ha');
    await tester.pump();
    expect(container.read(exposureControllerProvider).filterSlot, 'Ha');

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    wheel.park(FilterWheelStatus(
      deviceId: 'fw',
      name: 'FILTERWHEEL',
      connectionState: EquipmentConnectionState.connected,
      runtimeState: 'idle',
      currentSlot: null,
      slots: const [FilterSlot(position: 0, name: 'L', focusOffset: 0)],
    ));
    await tester.pump();
    expect(container.read(exposureControllerProvider).filterSlot, 'Ha');

    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();

    // No silent lie: no move, and a snackbar says the name isn't on the wheel.
    expect(wheel.changeCalls, isEmpty);
    expect(find.textContaining("isn't a slot on the connected wheel"),
        findsOneWidget);
  });

  testWidgets(
    'labels not loaded: a name off the connected wheel maps to no slot',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          filterWheelLabelsProvider.overrideWith(_NotLoadedLabels.new),
          filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: ExposureControlsPanel()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      container.read(exposureControllerProvider.notifier).setFilterSlot('R');

      final wheel =
          container.read(filterWheelProvider.notifier) as _FakeWheelNotifier;
      wheel.park(
        FilterWheelStatus(
          deviceId: 'fw',
          name: 'FILTERWHEEL',
          connectionState: EquipmentConnectionState.connected,
          runtimeState: 'idle',
          currentSlot: null,
          slots: const [
            FilterSlot(position: 0, name: 'L', focusOffset: 0),
            FilterSlot(position: 1, name: '', focusOffset: 0),
            FilterSlot(position: 2, name: 'OIII', focusOffset: 0),
          ],
        ),
      );
      await tester.pump();

      // 'R' is slot 2 of the reference labels; with nothing loaded it must not
      // resolve by position to the unnamed device slot.
      await tester.tap(find.text('R').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('R').last);
      await tester.pumpAndSettle();

      expect(wheel.changeCalls, isEmpty);
      expect(
        find.textContaining("isn't a slot on the connected wheel"),
        findsOneWidget,
      );
    },
  );

  testWidgets('a pick landing on an unnamed device slot tags the local label',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    // The driver never names slot 1 — only local label 'Ha' covers it.
    wheel.slotsOverride = const [
      FilterSlot(position: 0, name: 'L', focusOffset: 0),
      FilterSlot(position: 1, name: '', focusOffset: 0),
      FilterSlot(position: 2, name: 'OIII', focusOffset: 0),
    ];
    wheel.park(FilterWheelStatus(
      deviceId: 'fw',
      name: 'FILTERWHEEL',
      connectionState: EquipmentConnectionState.connected,
      runtimeState: 'idle',
      currentSlot: 0,
      slots: wheel.slotsOverride!,
    ));
    await tester.pump();

    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();

    // 'Ha' resolves by position to unnamed slot 1; the move lands, and the
    // picker tags the local label (the follow-logic can't — the slot is
    // unnamed), so a capture after the move isn't tagged with the previous
    // filter.
    expect(container.read(exposureControllerProvider).filterSlot, 'Ha');
    expect(wheel.changeCalls, [1]);
  });

  testWidgets('the busy pulse re-arms on every move (not just the first)',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    wheel.park(_wheelAt(0)); // on L
    wheel.moveDelay = const Duration(milliseconds: 400);
    await tester.pump();

    DropdownButtonFormField<String> field() => tester
        .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>));

    Future<void> pick(String name, String landedName) async {
      await tester.tap(find.text(container
              .read(exposureControllerProvider)
              .filterSlot)
          .last); // open
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pump(const Duration(milliseconds: 50)); // mid-flight
      expect(field().onChanged, isNull,
          reason: 'busy -> disabled while the move is in flight ($name)');
      expect(field().decoration.enabledBorder, isNotNull,
          reason: 'busy border pulse is active ($name)');
      await tester.pumpAndSettle(); // landing + green flash
      expect(field().onChanged, isNotNull,
          reason: 're-enabled after landing ($name)');
      expect(container.read(exposureControllerProvider).filterSlot, landedName);
    }

    // First move — and then a SECOND move: the pulse must re-arm both times
    // (a previous run resumed the controller at its end value, showing no red).
    await pick('Ha', 'Ha');
    await pick('OIII', 'OIII');
  });

  testWidgets('with no connected wheel Standard shows no filter picker',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    // #2248: a pick here moved nothing, so there is no picker, as in Simple.
    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    wheel.park(_wheelAt(0, connected: false));
    await tester.pump();
    expect(find.text('Filter'), findsNothing);
    expect(find.text('Frame type'), findsOneWidget);

    // A wheel connects: the picker comes back.
    wheel.park(_wheelAt(0));
    await tester.pump();
    expect(find.text('Filter'), findsOneWidget);
  });

  testWidgets('a failed wheel move does not tag the capture and shows an error',
      (tester) async {
    final container = ProviderContainer(overrides: [
      filterWheelLabelsProvider.overrideWith(_FixedLabels.new),
      filterWheelProvider.overrideWith(_FakeWheelNotifier.new),
    ]);
    _FixedLabels.labels = ['L', 'Ha', 'OIII', '', ''];
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: ExposureControlsPanel())),
    ));
    await tester.pumpAndSettle();

    final wheel = container.read(filterWheelProvider.notifier)
        as _FakeWheelNotifier;
    wheel.park(_wheelAt(0)); // wheel on L
    wheel.failMoves = true; // driver rejects the move
    await tester.pump();

    await tester.tap(find.text('L').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();

    // The failed move must NOT tag the capture with a filter that isn't in
    // the light path — the picker stays truthful to the wheel (L).
    expect(container.read(exposureControllerProvider).filterSlot, 'L');
    expect(wheel.changeCalls, [1], reason: 'the move was attempted');
    expect(find.text('driver rejected the move'), findsOneWidget,
        reason: 'the failure surfaces as a snackbar (StateError passes through '
            'friendlyError verbatim), not a silent drop');
    // The controlled button re-syncs to state: it must still DISPLAY L, not
    // the just-tapped name (DropdownButtonFormField would have lied here).
    expect(
      find.descendant(
        of: find.byType(DropdownButton<String>),
        matching: find.text('L'),
      ),
      findsOneWidget,
      reason: 'the picker shows the wheel\'s actual filter after a failed move',
    );
  });

  testWidgets(
      'Option A: bin renders as a symmetric dropdown from the camera range',
      (tester) async {
    final container = await _pump(tester, cameraStatus: _cameraWithMaxBin(4));
    expect(find.text('Bin'), findsOneWidget);
    // Default bin 1 is shown as 1x1 and the camera's max (4) is the cap.
    expect(find.text('1x1'), findsOneWidget);
    await tester.tap(find.text('1x1').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('3x3').last);
    await tester.pumpAndSettle();
    expect(container.read(exposureControllerProvider).bin, 3);
    // 5x5 is beyond the camera's 4x4 cap and must not be offered.
    expect(find.text('5x5'), findsNothing);
  });

  testWidgets('Option A: bin dropdown falls back to 1..8 with no camera',
      (tester) async {
    final container = await _pump(tester); // no camera connected
    expect(find.text('1x1'), findsOneWidget);
    await tester.tap(find.text('1x1').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('8x8').last);
    await tester.pumpAndSettle();
    expect(container.read(exposureControllerProvider).bin, 8);
    // Beyond the fallback cap nothing is offered.
    expect(find.text('9x9'), findsNothing);
  });

  testWidgets(
      'Option A: an out-of-range stored bin clamps to a valid selection '
      'AND the clamp is written back to state', (tester) async {
    // Camera caps at 2x2 but the stored bin is 8 (e.g. a camera swap) — the
    // picker must clamp rather than crash on a value with no matching item.
    final container =
        await _pump(tester, cameraStatus: _cameraWithMaxBin(2), initialBin: 8);
    expect(tester.takeException(), isNull);
    expect(find.text('2x2'), findsOneWidget);
    expect(find.text('8x8'), findsNothing);
    // The correction must reach ExposureParams.bin — a display-only clamp
    // would still submit bin 8 on capture.
    await tester.pump(); // post-frame write-back
    expect(container.read(exposureControllerProvider).bin, 2);
  });

  testWidgets(
      'Option A: capabilities arriving after the first build re-clamp the '
      'selection (no exactly-one-item-per-value crash)', (tester) async {
    // Real mount order: the camera provider is still loading on the first
    // frame (dropdown shows the 1..8 fallback with the stored bin 8), then
    // the capabilities resolve and narrow the range to 2.
    final container = await _pump(tester,
        cameraStatus: _cameraWithMaxBin(2), initialBin: 8, awaitCamera: false);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('2x2'), findsOneWidget);
    expect(find.text('8x8'), findsNothing);
    expect(container.read(exposureControllerProvider).bin, 2);
  });

  testWidgets(
      'Option A: malformed bin capabilities (min above max) keep the 1..8 '
      'fallback', (tester) async {
    final broken = CameraStatus.fromJson({
      'state': 'connected',
      'capabilities': {
        'sensor_width': 100,
        'sensor_height': 100,
        'min_bin_x': 6,
        'max_bin_x': 2,
        'min_bin_y': 6,
        'max_bin_y': 2,
      },
      'runtime': {'state': 'idle'},
    });
    await _pump(tester, cameraStatus: broken);
    expect(tester.takeException(), isNull);
    expect(find.text('1x1'), findsOneWidget);
    await tester.tap(find.text('1x1').last);
    await tester.pumpAndSettle();
    expect(find.text('8x8'), findsOneWidget); // full fallback range offered
  });


  group('Exposure (s) field', () {
    Finder exposureField() =>
        find.widgetWithText(TextField, 'Exposure (s)');

    Future<void> submit(WidgetTester tester, String text) async {
      await tester.enterText(exposureField(), text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
    }

    String shown(WidgetTester tester) =>
        tester.widget<TextField>(exposureField()).controller!.text;

    testWidgets('takes a sub-second exposure and shows it as typed',
        (tester) async {
      final container = await _pump(tester);
      await submit(tester, '0.5');
      expect(container.read(exposureControllerProvider).exposure,
          const Duration(milliseconds: 500));
      expect(shown(tester), '0.5');
    });

    testWidgets('accepts a comma decimal separator', (tester) async {
      final container = await _pump(tester);
      await submit(tester, '2,5');
      expect(container.read(exposureControllerProvider).exposure,
          const Duration(milliseconds: 2500));
      expect(shown(tester), '2.5');
    });

    testWidgets('the exposure keeps its decimal comma in Brazilian Portuguese (#1751)',
        (tester) async {
      const pt = Locale('pt', 'BR');
      final container = await _pump(tester, locale: pt);
      final field = find.widgetWithText(TextField, 'Exposição (s)');
      String text() => tester.widget<TextField>(field).controller!.text;
      await tester.enterText(field, '0,5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(container.read(exposureControllerProvider).exposure,
          const Duration(milliseconds: 500));
      expect(text(), '0,5');

      await tester.enterText(field, 'abc');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(text(), '0,5', reason: 'put back');

      container.read(exposureControllerProvider.notifier)
          .setExposure(const Duration(milliseconds: 2125));
      await tester.pumpAndSettle();
      expect(text(), '2,125', reason: 'changed elsewhere');

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          locale: pt,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: ExposureControlsPanel()),
        ),
      ));
      await tester.pumpAndSettle();
      expect(text(), '2,125', reason: 'opened again');
    });

    testWidgets('a comma before three digits marks thousands in English',
        (tester) async {
      final container = await _pump(tester);
      await submit(tester, '1,200');
      expect(container.read(exposureControllerProvider).exposure,
          const Duration(seconds: 1200));
      expect(shown(tester), '1200');
    });

    testWidgets('whole seconds still display without a decimal',
        (tester) async {
      final container = await _pump(tester);
      expect(shown(tester), '5');
      await submit(tester, '30');
      expect(container.read(exposureControllerProvider).exposure,
          const Duration(seconds: 30));
      expect(shown(tester), '30');
    });

    testWidgets('zero or junk puts back the exposure in force',
        (tester) async {
      final container = await _pump(tester);
      for (final bad in ['0', '-1', 'abc', 'NaN', 'Infinity']) {
        await submit(tester, bad);
        expect(container.read(exposureControllerProvider).exposure,
            const Duration(seconds: 5),
            reason: bad);
        expect(shown(tester), '5', reason: bad);
      }
    });

    testWidgets("floors at the camera's ExposureMin", (tester) async {
      final camera = CameraStatus.fromJson({
        'state': 'connected',
        'capabilities': {
          'sensor_width': 100,
          'sensor_height': 100,
          'min_bin_x': 1,
          'max_bin_x': 2,
          'min_bin_y': 1,
          'max_bin_y': 2,
          'min_exposure_sec': 0.01,
          'max_exposure_sec': 3600,
        },
        'runtime': {'state': 'idle'},
      });
      final container = await _pump(tester, cameraStatus: camera);
      await submit(tester, '0.001');
      expect(container.read(exposureControllerProvider).exposure,
          const Duration(milliseconds: 10));
      expect(shown(tester), '0.01');
    });

    testWidgets('a positive input under 1 ms floors to 1 ms', (tester) async {
      final container = await _pump(tester);
      await submit(tester, '0.0001');
      expect(container.read(exposureControllerProvider).exposure,
          const Duration(milliseconds: 1));
      expect(shown(tester), '0.001');
    });

    testWidgets("caps at the camera's ExposureMax", (tester) async {
      final camera = CameraStatus.fromJson({
        'state': 'connected',
        'capabilities': {
          'sensor_width': 100,
          'sensor_height': 100,
          'min_bin_x': 1,
          'max_bin_x': 2,
          'min_bin_y': 1,
          'max_bin_y': 2,
          'min_exposure_sec': 0.01,
          'max_exposure_sec': 600,
        },
        'runtime': {'state': 'idle'},
      });
      final container = await _pump(tester, cameraStatus: camera);
      await submit(tester, '900');
      expect(container.read(exposureControllerProvider).exposure,
          const Duration(seconds: 600));
      expect(shown(tester), '600');
    });

    testWidgets('an absurd input with no camera is bounded, not overflowed',
        (tester) async {
      final container = await _pump(tester);
      await submit(tester, '1e300');
      expect(tester.takeException(), isNull);
      expect(container.read(exposureControllerProvider).exposure,
          const Duration(hours: 24));
    });

    testWidgets('offers a decimal key on mobile keyboards', (tester) async {
      await _pump(tester);
      expect(tester.widget<TextField>(exposureField()).keyboardType,
          const TextInputType.numberWithOptions(decimal: true));
    });
  });
}

class _PlanRunning extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async =>
      const SequenceRunStateInfo(sequenceId: 'seq-1', state: SequenceRunState.running);
}
