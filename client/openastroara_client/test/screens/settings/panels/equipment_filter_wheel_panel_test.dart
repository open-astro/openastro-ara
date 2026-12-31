import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_offset_calibration.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/settings/panels/equipment_filter_wheel_panel.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/equipment/filter_wheel_state.dart';
import 'package:openastroara/state/focus/filter_offset_calibration_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/filter_wheel_labels_state.dart';
import 'package:openastroara/state/settings/filter_wheel_policy_state.dart';
import 'package:openastroara/widgets/settings/section_load_state.dart';
import 'package:openastroara/widgets/settings/editable_field.dart';

import '../../../support/fake_section_rig.dart';
import '../../../support/settings_values.dart';

class _FakeSavedServerService implements SavedServerService {
  _FakeSavedServerService(this._stored);
  final List<AraServer> _stored;
  @override
  Future<List<AraServer>> loadAll() async => List.unmodifiable(_stored);
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {}
}

class _FakeFwApi implements EquipmentDeviceClient<FilterWheelStatus> {
  @override
  Future<void> forget() async {
    calls.add('forget');
  }
  _FakeFwApi(this.status);
  FilterWheelStatus? status;

  /// The rig refuses every command for this declared reason.
  String? refuse;

  /// A command stays open until this is done.
  Future<void>? hold;
  final List<String> calls = [];
  @override
  Future<FilterWheelStatus?> getStatus() async => status;
  @override
  Future<void> connect(DiscoveredDevice device) async =>
      calls.add('connect:${device.name}');
  @override
  Future<void> disconnect() async => calls.add('disconnect');
  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {
    calls.add('command:$subpath:${body?['position']}');
    await hold;
    if (refuse == null) return;
    final request = RequestOptions(path: '/filterwheel/$subpath');
    throw DioException.badResponse(
      statusCode: 409,
      requestOptions: request,
      response: Response(requestOptions: request, statusCode: 409, data: {
        'reason': refuse,
        'title': 'A human title',
        'detail': "The rig's English sentence.",
      }),
    );
  }
  @override
  void close() {}
}

FilterWheelStatus _manual({int? currentSlot, int? pendingSlot}) => FilterWheelStatus(
      deviceId: 'ara-manual-filter-wheel',
      name: 'Manual filter wheel',
      connectionState: EquipmentConnectionState.connected,
      runtimeState: pendingSlot == null ? 'idle' : 'awaiting_user',
      currentSlot: currentSlot,
      pendingSlot: pendingSlot,
      manual: true,
      slots: const [
        FilterSlot(position: 0, name: 'L', focusOffset: 0),
        FilterSlot(position: 1, name: 'Hα', focusOffset: 0),
      ],
    );

FilterWheelStatus _status({
  EquipmentConnectionState state = EquipmentConnectionState.connected,
  int? currentSlot = 0,
  String runtimeState = 'idle',
}) =>
    FilterWheelStatus(
      deviceId: 'fw-0',
      name: 'EFW',
      connectionState: state,
      runtimeState: runtimeState,
      currentSlot: currentSlot,
      slots: const [
        FilterSlot(position: 0, name: 'L', focusOffset: 0),
        FilterSlot(position: 1, name: 'Hα', focusOffset: 12),
      ],
    );

Future<void> _wideSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1200, 1200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

/// The offsets routine with no rig behind it: records what the panel asks.
class _Offsets extends FilterOffsetCalibrationNotifier {
  _Offsets([this.initial = FilterOffsetLive.idle]);
  final FilterOffsetLive initial;
  final calls = <String>[];
  @override
  FilterOffsetLive build() => initial;
  void refuse(Object why) => state = state.copyWith(actionError: why);
  @override
  Future<void> refresh() async {}
  @override
  Future<void> start(List<int> positions) async => calls.add('start $positions');
  @override
  Future<void> save() async => calls.add('save');
  @override
  Future<void> discard() async => calls.add('discard');
}

Future<_FakeFwApi> _pump(
  WidgetTester tester,
  FilterWheelStatus? status, {
  bool settle = true,
  _Offsets? offsets,
  bool rig = true,
  bool policyLoadFails = false,
  FakeSectionRig? sectionRig,
  Locale? locale,
}) async {
  await _wideSurface(tester);
  final api = _FakeFwApi(status);
  final policyRig =
      sectionRig ??
      FakeSectionRig({
        'filter-wheel/policy': rigDefaults['filter-wheel/policy'],
        'filter-wheel/labels': {
          'labels': ['L', 'Hα'],
        },
      });
  if (policyLoadFails) policyRig.failGet.add('filter-wheel/policy');
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWith((ref) => true),
        profileApiProvider.overrideWithValue(rig ? policyRig.api() : null),
        savedServerServiceProvider.overrideWithValue(
          _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)]),
        ),
        filterWheelApiFactoryProvider.overrideWithValue((_) => api),
        sequenceApiProvider.overrideWithValue(null), // no plan on the rig
        if (offsets != null)
          filterOffsetCalibrationProvider.overrideWith(() => offsets),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: EquipmentFilterWheelPanel()),
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('renders the device slots with the active one marked', (tester) async {
    await _pump(tester, _status(currentSlot: 0));
    expect(find.text('EFW'), findsOneWidget);
    expect(find.text('L'), findsWidgets);
    expect(find.text('Hα'), findsWidgets);
    // Focus offset is shown because Hα has a non-zero offset.
    expect(find.text('focus offset 12'), findsOneWidget);
    // Active slot gets a green check; the selectable row a chevron.
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
  });

  testWidgets('shows the driver slot numbers (0-indexed)', (tester) async {
    await _pump(tester, _status(currentSlot: 0));
    expect(find.text('0'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('hides the focus-offset column when every slot is 0', (tester) async {
    await _pump(
        tester,
        FilterWheelStatus(
          deviceId: 'fw-0',
          name: 'EFW',
          connectionState: EquipmentConnectionState.connected,
          runtimeState: 'idle',
          currentSlot: 0,
          slots: const [
            FilterSlot(position: 0, name: 'L', focusOffset: 0),
            FilterSlot(position: 1, name: 'R', focusOffset: 0),
          ],
        ));
    // The slot column's "focus offset N", not the Focus offsets section's button.
    expect(find.textContaining(RegExp(r'^focus offset')), findsNothing);
  });

  testWidgets('the focus-offset row toggles the policy, off by default', (
    tester,
  ) async {
    await _pump(tester, null);
    final rowText = find.text("Move the focuser by each filter's offset");
    expect(rowText, findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(rowText));
    expect(
      container.read(filterWheelPolicyProvider).value!.useFilterWheelOffsets,
      isFalse,
    );
    final toggle = find.ancestor(
      of: rowText,
      matching: find.byType(SettingsSwitchRow),
    );
    await tester.ensureVisible(toggle);
    await tester.tap(
      find.descendant(of: toggle, matching: find.byType(Switch)),
    );
    await tester.pump();
    expect(
      container.read(filterWheelPolicyProvider).value!.useFilterWheelOffsets,
      isTrue,
    );
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('the full UI calibrates focus offsets: every named filter, from the reference (#1675, ADR 0009 rule 1)',
      (tester) async {
    final offsets = _Offsets();
    await _pump(tester, _status(), offsets: offsets);
    expect(find.text('Offsets are measured from L, the reference.'), findsOneWidget);
    final start = find.byKey(const Key('settings-offsets-start'));
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pump();
    expect(offsets.calls, ['start [0, 1]']);
  });

  testWidgets("a refused offset calibration says why in the app's language (#1847)", (tester) async {
    const locale = Locale('pt', 'BR');
    final request = RequestOptions();
    final refused = DioException(
      requestOptions: request,
      response: Response(requestOptions: request, statusCode: 409, data: const {
        'title': 'No focuser is connected',
        'reason': 'focuser-not-connected',
        'detail': 'THE DAEMON SENTENCE',
      }),
    );
    final offsets = _Offsets();
    await _pump(tester, _status(), offsets: offsets, locale: locale);
    offsets.refuse(refused);
    await tester.pump();
    expect(find.text(lookupAppLocalizations(locale).refusalFocuserNotConnected), findsOneWidget);
  });

  testWidgets('the page of the filter wheel opens without what was refused the last time (#2491)', (tester) async {
    final offsets = _Offsets(const FilterOffsetLive(actionError: 'refused', readError: 'no answer'));
    await _pump(tester, _status(), offsets: offsets);
    await tester.pump();
    expect(offsets.state.actionError, isNull);
    expect(offsets.state.readError, 'no answer');
  });

  testWidgets('a finished offset calibration lists each filter and offers Save and Discard', (tester) async {
    final offsets = _Offsets(FilterOffsetLive(
        calibration: FilterOffsetCalibration.fromJson(const {
      'state': 'complete', 'reference_position': 0, 'reference_name': 'L', 'run_index': 3, 'run_count': 3,
      'filters': [
        {'position': 0, 'name': 'L', 'status': 'measured', 'offset': 0, 'r_squared': 0.98, 'previous_offset': 0},
        {'position': 1, 'name': 'Hα', 'status': 'measured', 'offset': 41, 'r_squared': 0.93, 'previous_offset': 12},
      ],
    })));
    await _pump(tester, _status(), offsets: offsets);
    expect(find.text('+41 · Fit R² 0.93 · Before +12'), findsOneWidget);
    final save = find.byKey(const Key('settings-offsets-save'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    expect(offsets.calls, ['save']);
    expect(find.byKey(const Key('settings-offsets-discard')), findsOneWidget);
  });

  testWidgets('an unnamed slot and a focus drift warning read from the catalogue, the warning with its icon', (tester) async {
    final offsets = _Offsets(FilterOffsetLive(
        calibration: FilterOffsetCalibration.fromJson(const {
      'state': 'complete', 'reference_position': 0, 'reference_name': 'L', 'run_index': 2, 'run_count': 2,
      'drift_warning': true, 'reference_first_position': 100, 'reference_second_position': 140, 'cfz_steps': 20,
      'filters': [
        {'position': 0, 'name': 'L', 'status': 'measured', 'offset': 0, 'r_squared': 0.98, 'previous_offset': 0},
        {'position': 3, 'name': '', 'status': 'measured', 'offset': 5, 'r_squared': 0.9, 'previous_offset': 1},
      ],
    })));
    await _pump(tester, _status(), offsets: offsets);
    expect(find.text('Slot 3'), findsOneWidget);
    final warning = find.byIcon(Icons.warning_amber_rounded);
    await tester.ensureVisible(warning);
    expect(warning, findsOneWidget);
  });

  testWidgets('a negative focus offset reads with the real minus sign, both now and before', (tester) async {
    final offsets = _Offsets(FilterOffsetLive(
        calibration: FilterOffsetCalibration.fromJson(const {
      'state': 'complete', 'reference_position': 0, 'reference_name': 'L', 'run_index': 2, 'run_count': 2,
      'filters': [
        {'position': 0, 'name': 'L', 'status': 'measured', 'offset': 0, 'r_squared': 0.98, 'previous_offset': 0},
        {'position': 1, 'name': 'Hα', 'status': 'measured', 'offset': -41, 'r_squared': 0.93, 'previous_offset': -12},
      ],
    })));
    await _pump(tester, _status(), offsets: offsets);
    expect(find.text('−41 · Fit R² 0.93 · Before −12'), findsOneWidget);
  });

  testWidgets(
    'the first-connect home policy toggle is shown and flips the setting (#1075)',
    (tester) async {
      await _pump(tester, null);
      final rowText = find.text('Park on slot 0 on first connect');
      expect(rowText, findsOneWidget);
      final container = ProviderScope.containerOf(tester.element(rowText));
      expect(
        container.read(filterWheelPolicyProvider).value!.homeOnFirstConnect,
        isTrue,
      );
      final toggle = find.ancestor(
        of: rowText,
        matching: find.byType(SettingsSwitchRow),
      );
      await tester.tap(
        find.descendant(of: toggle, matching: find.byType(Switch)),
      );
      await tester.pump();
      expect(
        container.read(filterWheelPolicyProvider).value!.homeOnFirstConnect,
        isFalse,
      );
      // Let the save to the fake rig finish so no timer outlives the test.
      await tester.pump(const Duration(seconds: 20));
    },
  );

  testWidgets('no rig: the policy and the slot labels show not loaded, no '
      'switches or slot fields', (tester) async {
    await _pump(tester, null, rig: false);
    expect(find.byType(SectionNotLoaded), findsNWidgets(2));
    expect(find.text('Park on slot 0 on first connect'), findsNothing);
    expect(find.text("Move the focuser by each filter's offset"), findsNothing);
    expect(find.text('Slot 1'), findsNothing);
  });

  testWidgets('no rig: an offline cache copy of the policy and the labels is '
      'not editable', (tester) async {
    await _pump(tester, null, rig: false);
    final c = ProviderScope.containerOf(
      tester.element(find.byType(EquipmentFilterWheelPanel)),
    );
    c
        .read(filterWheelLabelsProvider.notifier)
        .seed(FilterWheelLabels(labels: const ['L', 'Hα']));
    c.read(filterWheelPolicyProvider.notifier).seed(const TestFilterWheelPolicy());
    await tester.pumpAndSettle();
    expect(find.byType(SectionNotLoaded), findsNWidgets(2));
    expect(find.text('Slot 1'), findsNothing);
    expect(find.text('Park on slot 0 on first connect'), findsNothing);
  });

  testWidgets('the slot labels come from the rig, one row per slot', (
    tester,
  ) async {
    await _pump(tester, null);
    expect(find.byType(SectionNotLoaded), findsNothing);
    expect(find.text('Slot 1'), findsOneWidget);
    expect(find.text('Slot 2'), findsOneWidget);
    expect(find.text('Slot 3'), findsNothing);
  });

  testWidgets('a slot label edit the rig refuses as stale shows the labels '
      'conflict banner with Reload', (tester) async {
    final rig = FakeSectionRig({
      'filter-wheel/policy': rigDefaults['filter-wheel/policy'],
      'filter-wheel/labels': {
        'labels': ['L', 'Hα'],
      },
    });
    await _pump(tester, null, sectionRig: rig);
    rig.savedElsewhere('filter-wheel/labels');
    await tester.enterText(
      find.descendant(
        of: find.widgetWithText(EditableTextRow, 'Slot 1'),
        matching: find.byType(TextField),
      ),
      'Lum',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(rig.puts, isEmpty);
    expect(find.byType(SectionConflictBanner), findsOneWidget);
    expect(find.byKey(const Key('section-reload')), findsOneWidget);
  });

  testWidgets('the policy not-loaded row lines up with the other rows', (
    tester,
  ) async {
    await _pump(tester, null, rig: false);
    final rowX = tester.getTopLeft(find.text('Auto-connect on boot')).dx;
    // Policy row first, slot labels row last: both start where the rows start.
    expect(tester.getTopLeft(find.text('Rig not connected').first).dx, rowX);
    expect(tester.getTopLeft(find.text('Rig not connected').last).dx, rowX);
  });

  testWidgets('a failed policy load: text and Retry line up with the rows', (
    tester,
  ) async {
    await _pump(tester, null, policyLoadFails: true);
    final rowX = tester.getTopLeft(find.text('Auto-connect on boot')).dx;
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: find.byType(SectionNotLoaded),
              matching: find.textContaining('Not loaded — these settings'),
            ),
          )
          .dx,
      rowX,
    );
    expect(tester.getTopLeft(find.byKey(const Key('section-retry'))).dx, rowX);
  });

  testWidgets('hides the Slot labels section while a wheel is connected',
      (tester) async {
    await _pump(tester, _status(currentSlot: 0));
    expect(find.text('Slot labels (for sequences)'), findsNothing);
  });

  testWidgets('shows the Slot labels section when no wheel is connected',
      (tester) async {
    await _pump(tester, null);
    expect(find.text('Slot labels (for sequences)'), findsOneWidget);
  });

  testWidgets('tapping a row sends the change command', (tester) async {
    final api = await _pump(tester, _status(currentSlot: 0));
    // The whole row is the tap target — no far-right button to aim at.
    await tester.tap(find.text('Hα'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(api.calls, contains('command:change:1'));
    // Let the backstop timers clear so nothing outlives the test.
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
  });

  // #1847 — a change on a wheel that dropped off, and an answer to a swap that another device took away.
  testWidgets("a change and a swap answer the rig refuses are worded in the app's language", (tester) async {
    const locale = Locale('pt', 'BR');
    final l = lookupAppLocalizations(locale);
    final motor = await _pump(tester, _status(currentSlot: 0), locale: locale);
    motor.refuse = 'filter-wheel-not-connected';
    await tester.tap(find.text('Hα'));
    await tester.pumpAndSettle();
    expect(find.text('${l.deviceCouldntChangeFilter}: ${l.refusalFilterWheelNotConnected}'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    final byHand = await _pump(tester, _manual(currentSlot: 0, pendingSlot: 1), locale: locale);
    byHand.refuse = 'not-manual-filter-wheel';
    for (final (answer, failure) in [
      (find.widgetWithText(FilledButton, l.filterSwapIsIn('Hα')), l.filterSwapCouldntConfirm),
      (find.text(l.filterSwapCancel), l.filterSwapCouldntCancel),
      (find.byKey(const ValueKey('manual-slot-1')), l.filterSwapCouldntConfirm),
    ]) {
      await tester.tap(answer);
      await tester.pumpAndSettle();
      expect(find.text('$failure: ${l.refusalNotManualFilterWheel}'), findsOneWidget);
      ScaffoldMessenger.of(tester.element(answer)).removeCurrentSnackBar();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('an answer to a hand swap that was not sent, as the wheel is busy, says so', (tester) async {
    final l = lookupAppLocalizations(const Locale('en'));
    final api = await _pump(tester, _manual(currentSlot: 0, pendingSlot: 1));
    final done = Completer<void>();
    api.hold = done.future;
    // The question over the page was answered at the same time.
    final wheel = ProviderScope.containerOf(tester.element(find.byType(EquipmentFilterWheelPanel))).read(filterWheelProvider.notifier);
    final other = wheel.reportInstalled(1);
    for (final (answer, failure) in [
      (find.widgetWithText(FilledButton, 'Hα is in'), l.filterSwapCouldntConfirm),
      (find.text('Cancel swap'), l.filterSwapCouldntCancel),
    ]) {
      await tester.tap(answer);
      await tester.pumpAndSettle();
      expect(find.text('$failure: ${l.filterDropdownBusy}'), findsOneWidget);
      ScaffoldMessenger.of(tester.element(answer)).removeCurrentSnackBar();
      await tester.pumpAndSettle();
    }
    expect(api.calls, ['command:installed:1'], reason: 'neither tap reached the rig');
    done.complete();
    await other;
    await tester.pumpAndSettle();
  });

  testWidgets('selecting shows an instant spinner on the pending row',
      (tester) async {
    final api = await _pump(tester, _status(currentSlot: 0));
    await tester.tap(find.text('Hα'));
    await tester.pump(); // one frame — before any poll reports the move
    expect(find.byType(CircularProgressIndicator), findsWidgets,
        reason: 'instant busy feedback, not waiting for the live poll');
    expect(api.calls, contains('command:change:1'));
    await tester.pump(const Duration(seconds: 11)); // stall backstop clears
    await tester.pump();
  });

  testWidgets('a stalled command clears the busy UI (spinner + re-enable)',
      (tester) async {
    final api = await _pump(tester, _status(currentSlot: 0));
    await tester.tap(find.text('Hα'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(CircularProgressIndicator), findsWidgets,
        reason: 'busy spinner while the command is in flight');

    // The fake never reports the wheel moving or landing — the 10 s stall
    // fires, takes one fresh look, then clears AND rebuilds.
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing,
        reason: 'the spinner must clear after a stalled command');
    expect(find.textContaining("didn't start moving"), findsOneWidget,
        reason: 'and it says so, as the Live tab does');
    ScaffoldMessenger.of(tester.element(find.text('Hα'))).clearSnackBars();
    await tester.pumpAndSettle();
    expect(api.calls, contains('command:change:1'));

    // The list is re-enabled: tapping again issues a fresh command.
    await tester.tap(find.text('Hα'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(api.calls.where((c) => c.startsWith('command:change')).length, 2,
        reason: 'rows re-enable after the stall clears');
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
  });

  testWidgets('a moving wheel is not selectable', (tester) async {
    final api = await _pump(
        tester, _status(currentSlot: null, runtimeState: 'moving'),
        settle: false);
    // Let the async status read land, then render the slot rows.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Hα'), findsOneWidget, reason: 'slots render while moving');
    await tester.tap(find.text('Hα'));
    await tester.pump();
    expect(api.calls.where((c) => c.startsWith('command:change')), isEmpty,
        reason: 'rows are disabled while the wheel is moving');
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
  });

  testWidgets('no device connected shows the empty state + Connect…',
      (tester) async {
    await _pump(tester, null);
    expect(find.text('No filter wheel connected.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect…'), findsOneWidget);
  });

  group('#1298 manual filter wheel', () {
    testWidgets('asks which filter is in, keeps the filter editor, drops the park toggle',
        (tester) async {
      await _pump(tester, _manual());
      expect(find.text('Unknown'), findsOneWidget);
      expect(find.text('Tap the filter that is in the train now.'), findsOneWidget);
      expect(find.text('Filters (manual filter wheel)'), findsOneWidget);
      expect(find.text('Park on slot 0 on first connect'), findsNothing);
    });

    testWidgets('tapping a filter reports it installed (no change command)',
        (tester) async {
      final api = await _pump(tester, _manual(currentSlot: 0));
      await tester.tap(find.byKey(const ValueKey('manual-slot-1')));
      await tester.pump();
      expect(api.calls, contains('command:installed:1'));
      expect(api.calls.where((c) => c.startsWith('command:change')), isEmpty);
    });

    // #1751: the help of this page names both buttons by these words.
    testWidgets('a pending swap is asked in Brazilian Portuguese', (tester) async {
      await _pump(tester, _manual(currentSlot: 0, pendingSlot: 1), locale: const Locale('pt', 'BR'));
      expect(find.text('Coloque o filtro Hα'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Hα colocado'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Cancelar troca'), findsOneWidget);
    });

    testWidgets('a pending swap shows the call to action; confirm and cancel',
        (tester) async {
      final api = await _pump(tester, _manual(currentSlot: 0, pendingSlot: 1));
      // The card on the panel (the app-wide dialog lives in the shell).
      expect(find.text('Install the Hα filter'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Hα is in'));
      await tester.pump();
      expect(api.calls, contains('command:installed:1'));
      await tester.tap(find.widgetWithText(TextButton, 'Cancel swap'));
      await tester.pump();
      expect(api.calls, contains('command:swap/cancel:null'));
    });
  });
}
