import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/plan_edit_lost_state.dart';
import 'package:openastroara/state/preflight/preflight_state.dart';
import 'package:openastroara/state/rig_setup_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/session/session_summary_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/util/session_summary.dart';
import 'package:openastroara/widgets/album/album_card.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/page_with_stop.dart';
import 'package:openastroara/widgets/preflight/preflight_checklist_card.dart';
import 'package:openastroara/widgets/sequencer/sequence_load_dialog.dart';
import 'package:openastroara/widgets/sequencer/sequence_new_dialog.dart';
import 'package:openastroara/widgets/ws_connection_indicator.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// #2464: in Standard Mode Emergency Stop stays lit and works under every
/// window, and a window that Ara opens by itself never ends a hold on it.

const _emergency = '/api/v1/server/emergency-stop';
const _runState = '/api/v1/sequences/run/state';

class _Bedtime extends PreflightPromptNotifier {
  @override
  Future<PreflightPromptState> build() async => const PreflightPromptState(
    shouldPrompt: false,
    acknowledgedTonight: false,
  );

  void ask() => state = const AsyncData(
    PreflightPromptState(shouldPrompt: true, acknowledgedTonight: false),
  );

  @override
  Future<void> acknowledgeTonight() async {}
}

class _Morning extends SessionSummaryNotifier {
  @override
  Future<SessionSummary?> build() async => null;

  void tell() => state = AsyncData(
    SessionSummary(
      sequenceId: 'run',
      runId: 'r1',
      sequenceName: 'M81 night',
      state: SequenceRunState.completed,
      framesCaptured: 47,
      incidents: const [],
    ),
  );

  @override
  Future<void> acknowledge(SessionSummary summary) async {}
}

class _Gaps extends Notifier<List<RigSetupGap>> {
  @override
  List<RigSetupGap> build() => const [];
  void miss(RigSetupGap gap) => state = [gap];
}

final _gaps = NotifierProvider<_Gaps, List<RigSetupGap>>(_Gaps.new);

/// The app in Standard Mode, with the hands of a test on its rig.
class _Standard {
  _Standard(this.tester);

  final WidgetTester tester;
  final link = RigLink();
  final requests = StreamController<WsConnectionRequest>.broadcast();
  final rig = FakeRig({
    '/api/v1/preflight/today': {
      'generated_utc': '2026-07-19T05:00:00Z',
      'items': [
        {
          'key': 'm',
          'status': 'ok',
          'title': 'Mount safety',
          'detail': 'Tracking.',
        },
      ],
      'all_good': true,
    },
    _runState: _run('running'),
  });
  late final ProviderContainer app;

  static Map<String, Object?> _run(String state) => {
    'sequence_id': 'run',
    'run_id': 'r1',
    'state': state,
  };

  Future<void> open({Size? size, TargetPlatform? platform}) async {
    app = await showLook(
      tester,
      Look.full,
      rig,
      size: size,
      platform: platform,
      socket: link.call,
      rigSetup: true,
      overrides: [
        preflightPromptProvider.overrideWith(_Bedtime.new),
        sessionSummaryProvider.overrideWith(_Morning.new),
        rigSetupGapsProvider.overrideWith((ref) => ref.watch(_gaps)),
        wsTakeoverRequestsProvider.overrideWith((ref) => requests.stream),
      ],
    );
    app.read(selectedSequenceIdProvider.notifier).select('run');
    await settle(tester);
    await settle(tester);
  }

  int get stops => rig.told.where((p) => p == _emergency).length;

  Future<void> close() async {
    unawaited(requests.close());
    await closeLook(tester, app);
  }
}

/// A window that Ara opens by itself: what makes it come, and what it shows.
typedef _Unasked = ({
  String name,
  void Function(_Standard s) come,
  Finder shows,
});

final _unasked = <_Unasked>[
  (
    name: 'the bedtime checklist',
    come: (s) =>
        (s.app.read(preflightPromptProvider.notifier) as _Bedtime).ask(),
    shows: find.byType(PreflightChecklistDialog),
  ),
  (
    name: 'what happened last night',
    come: (s) =>
        (s.app.read(sessionSummaryProvider.notifier) as _Morning).tell(),
    shows: find.text('47 frames captured'),
  ),
  (
    name: 'calibration frames tonight',
    come: (s) =>
        s.link.send('sequence.auto_flats_prompt', {'sequence_id': 'run'}),
    shows: find.text('Not tonight'),
  ),
  (
    name: 'another device wants to connect',
    come: (s) =>
        s.requests.add(const WsConnectionRequest(requestId: 'q', from: 'iPad')),
    shows: find.textContaining('iPad'),
  ),
  (
    name: 'the session is on another device',
    come: (s) => s.link
      ..closeCode = 4004
      ..drop(),
    shows: find.widgetWithText(AlertDialog, 'Reconnect'),
  ),
  (
    name: 'what the rig asks',
    come: (s) => s.app.read(planEditLostProvider.notifier).lost('M42'),
    shows: find.textContaining('M42 is no longer on the list'),
  ),
  (
    name: 'the rig setup',
    come: (s) => s.app.read(_gaps.notifier).miss(RigSetupGap.site),
    shows: find.byKey(const Key('rig-setup-window')),
  ),
  (
    name: 'the mount stopped',
    come: (s) => s.link.send('telescope.slew_aborted', {
      'reason': 'user',
      'halted_ra_hours': 1.0,
      'halted_dec_degrees': 2.0,
    }),
    shows: find.text('End session'),
  ),
  (
    name: 'the run is complete',
    come: (s) {
      s.rig.answers[_runState] = _Standard._run('completed');
      s.link.send('sequence.completed', _Standard._run('completed'));
    },
    shows: find.byType(BottomSheet),
  ),
];

/// The Emergency Stop of the bottom bar.
final _bar = find.descendant(
  of: find.byType(StopStatusBar),
  matching: find.byType(EmergencyStopButton),
);

/// The bottom bar on the screen: the page's own, or the one under a window.
final _foot = find.ancestor(of: _bar, matching: find.byType(StopStatusBar));

/// Holds the bar's Emergency Stop for its 2 seconds.
Future<void> _hold(WidgetTester tester) async {
  final finger = await tester.startGesture(
    tester.getCenter(_bar.hitTestable()),
  );
  await tester.pump(const Duration(milliseconds: 2100));
  await finger.up();
  await settle(tester);
}

/// The bar as it stands with no window: at the foot, the whole width.
void _barInPlace(WidgetTester tester, Rect before) {
  expect(tester.getRect(_foot), before);
  expect(find.byType(WsConnectionIndicator).hitTestable(), findsOneWidget);
}

/// No part of a window or of its dimmed page lies over or under the bar.
void _clearOfBar(WidgetTester tester) {
  final bar = tester.getRect(_foot);
  final windows = [
    ...find.byType(ModalBarrier).evaluate(),
    ...find.byType(Dialog).evaluate(),
    ...find.byType(BottomSheet).evaluate(),
  ];
  expect(windows, isNotEmpty);
  for (final window in windows) {
    final box = window.renderObject! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    expect(rect.bottom, lessThanOrEqualTo(bar.top), reason: '$window');
  }
}

void main() {
  setUpAll(prepareLooks);

  for (final w in _unasked) {
    testWidgets('one hold sends the stop under: ${w.name}', (tester) async {
      final s = _Standard(tester);
      await s.open();
      final bar = tester.getRect(_foot);
      expect(w.shows, findsNothing);
      w.come(s);
      await settle(tester);
      expect(w.shows, findsWidgets);
      _barInPlace(tester, bar);
      _clearOfBar(tester);
      await _hold(tester);
      expect(s.stops, 1);
      expect(w.shows, findsWidgets, reason: 'the window stays');
      await s.close();
    });

    testWidgets('a hold goes on, and then it opens: ${w.name}', (tester) async {
      final s = _Standard(tester);
      await s.open();
      final finger = await tester.startGesture(tester.getCenter(_bar));
      await tester.pump(const Duration(milliseconds: 500));
      w.come(s);
      await settle(tester);
      expect(w.shows, findsNothing);
      expect(s.stops, 0);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(s.stops, 1);
      expect(w.shows, findsNothing, reason: 'the finger is still down');
      await finger.up();
      await settle(tester);
      expect(s.stops, 1);
      expect(w.shows, findsWidgets);
      await s.close();
    });
  }

  testWidgets('a hold let go early sends nothing, and the window opens', (
    tester,
  ) async {
    final s = _Standard(tester);
    await s.open();
    final finger = await tester.startGesture(tester.getCenter(_bar));
    await tester.pump(const Duration(milliseconds: 500));
    _unasked.first.come(s);
    await settle(tester);
    await finger.up();
    await settle(tester);
    expect(_unasked.first.shows, findsWidgets);
    await tester.pump(const Duration(seconds: 3));
    expect(s.stops, 0);
    await s.close();
  });

  testWidgets('a question answered elsewhere while it waits never opens', (
    tester,
  ) async {
    final s = _Standard(tester);
    await s.open();
    final finger = await tester.startGesture(tester.getCenter(_bar));
    for (final from in ['iPad', 'Phone']) {
      s.requests.add(WsConnectionRequest(requestId: from, from: from));
      await settle(tester);
    }
    await finger.up();
    await settle(tester);
    expect(find.textContaining('iPad'), findsNothing);
    expect(find.textContaining('Phone'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    await s.close();
  });

  testWidgets('a window that closes by itself does not end the hold', (
    tester,
  ) async {
    final s = _Standard(tester);
    await s.open();
    s.requests.add(const WsConnectionRequest(requestId: 'q', from: 'iPad'));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 23500));
    expect(find.textContaining('iPad'), findsOneWidget);
    final finger = await tester.startGesture(
      tester.getCenter(_bar.hitTestable()),
    );
    await tester.pump(const Duration(milliseconds: 1500));
    await settle(tester);
    expect(find.textContaining('iPad'), findsNothing);
    expect(_bar.hitTestable(), findsOneWidget);
    await finger.up();
    expect(s.stops, 1);
    await settle(tester);
    // The page has its own bar back, launchers and all.
    expect(find.text('Image Library').hitTestable(), findsOneWidget);
    await _hold(tester);
    expect(s.stops, 2);
    await s.close();
  });

  /// Asks before the run is stopped, as every window that a press opens.
  Future<void> ask(WidgetTester tester, {WidgetBuilder? builder}) async {
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(Scaffold).first),
        builder:
            builder ??
            (context) => AlertDialog(
              title: const Text('Sure?'),
              content: const TextField(autofocus: true),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Yes'),
                ),
              ],
            ),
      ),
    );
    await settle(tester);
  }

  final sure = find.text('Sure?');

  testWidgets('the window keeps its keys, its focus, Escape and a tap beside', (
    tester,
  ) async {
    final s = _Standard(tester);
    await s.open();
    final page = tester.getRect(find.byType(Scaffold).first);
    await ask(tester);
    expect(
      tester.getRect(find.byType(Scaffold).first),
      page,
      reason: 'the page under it does not move',
    );
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    // A hold takes nothing from the window.
    await _hold(tester);
    expect(s.stops, 1);
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final at = FocusManager.instance.primaryFocus!.context!;
      expect(at.findAncestorWidgetOfExactType<AlertDialog>(), isNotNull);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(sure, findsNothing);
    await ask(tester);
    await tester.tapAt(const Offset(20, 500));
    await settle(tester);
    expect(sure, findsNothing);
    await ask(tester);
    await tester.tap(find.text('Yes'));
    await settle(tester);
    expect(sure, findsNothing);
    expect(s.stops, 1);
    await s.close();
  });

  testWidgets('a screen reader has the window and Emergency Stop, no more', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final s = _Standard(tester);
    await s.open();
    await ask(tester);
    expect(find.semantics.byLabel('Sure?'), findsOne);
    expect(find.semantics.byLabel('Emergency Stop'), findsOne);
    expect(find.semantics.byLabel('Image Library'), findsNothing);
    // It cannot hold, so it is asked: a second window over the first.
    tester.semantics.tap(find.semantics.byLabel('Emergency Stop'));
    await settle(tester);
    expect(find.text('Stop everything now?'), findsOneWidget);
    await tester.tap(find.text('EMERGENCY STOP'));
    await settle(tester);
    expect(s.stops, 1);
    expect(sure, findsOneWidget);
    handle.dispose();
    await s.close();
  });

  testWidgets('its own question under no other window still sends the stop', (
    tester,
  ) async {
    final s = _Standard(tester);
    await s.open();
    Focus.of(
      tester.element(
        find.descendant(of: _bar, matching: find.byIcon(Icons.report)),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('Stop everything now?'), findsOneWidget);
    await tester.tap(find.text('EMERGENCY STOP'));
    await settle(tester);
    expect(s.stops, 1);
    await s.close();
  });

  testWidgets('two windows at once: one hold, and each closes by itself', (
    tester,
  ) async {
    final s = _Standard(tester);
    await s.open();
    final bar = tester.getRect(_foot);
    await ask(tester);
    _unasked.first.come(s);
    await settle(tester);
    expect(_unasked.first.shows, findsWidgets);
    expect(sure, findsOneWidget);
    _clearOfBar(tester);
    await _hold(tester);
    expect(s.stops, 1);
    Navigator.of(tester.element(sure)).pop();
    await settle(tester);
    expect(_unasked.first.shows, findsNothing);
    expect(sure, findsOneWidget);
    _barInPlace(tester, bar);
    await _hold(tester);
    expect(s.stops, 2);
    await s.close();
  });

  testWidgets('a stop that failed says so over an open window, and Send again works', (
    tester,
  ) async {
    final s = _Standard(tester);
    await s.open();
    s.rig.refuse[_emergency] = (503, 'busy');
    final bar = tester.getRect(_foot);
    final failed = find.textContaining('EMERGENCY STOP FAILED');
    await ask(tester);
    await _hold(tester);
    expect(s.stops, 1);
    expect(failed.hitTestable(), findsOneWidget);
    expect(sure.hitTestable(), findsOneWidget);
    _barInPlace(tester, bar);
    _clearOfBar(tester);
    s.rig.refuse.remove(_emergency);
    await tester.tap(find.text('Send again').hitTestable());
    await settle(tester);
    expect(s.stops, 2);
    expect(failed, findsNothing);
    // It is one strip: over the window, then on the page, and closes in both.
    s.rig.refuse[_emergency] = (503, 'busy');
    await _hold(tester);
    Navigator.of(tester.element(sure)).pop();
    await settle(tester);
    expect(failed.hitTestable(), findsOneWidget);
    await ask(tester);
    // The newest is first; the one under it tells of the stop that worked.
    await tester.tap(find.byTooltip('Dismiss').hitTestable().first);
    await settle(tester);
    expect(failed, findsNothing);
    expect(sure, findsOneWidget);
    await s.close();
  });

  testWidgets('a window over a page with its own Stop bar', (tester) async {
    final s = _Standard(tester);
    await s.open();
    expect(
      await follow(
        tester,
        Look.full,
        const Way(['Image Library'], shows: 'tip:Session actions'),
      ),
      isNull,
    );
    final bar = tester.getRect(_foot);
    await ask(tester);
    _barInPlace(tester, bar);
    _clearOfBar(tester);
    await _hold(tester);
    expect(s.stops, 1);
    // And a page over a window.
    unawaited(
      Navigator.of(tester.element(sure)).push(
        AraPageRoute<void>(builder: (_) => const Scaffold(body: Text('Page'))),
      ),
    );
    await settle(tester);
    expect(find.text('Page').hitTestable(), findsOneWidget);
    await _hold(tester);
    expect(s.stops, 2);
    await s.close();
  });

  for (final (name, size, platform, scale) in const [
    ('1100x600', Size(1100, 600), TargetPlatform.linux, 1.0),
    ('1100x600 with 2x text', Size(1100, 600), TargetPlatform.linux, 2.0),
    ('an upright tablet', Size(820, 1180), TargetPlatform.iOS, 1.0),
    (
      'an upright tablet with 2x text',
      Size(820, 1180),
      TargetPlatform.iOS,
      2.0,
    ),
    ('a tablet on its side', Size(1180, 820), TargetPlatform.iOS, 1.0),
  ]) {
    testWidgets('every window that opens by itself is clear of the bar: $name', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      // Standard's equipment chips and Run tab run over at this size without a
      // window too: only what a window holds counts here.
      final report = FlutterError.onError;
      final s = _Standard(tester);
      await s.open(size: size, platform: platform);
      final shown = FlutterError.onError;
      FlutterError.onError = (d) {
        if (!d.toString().contains('equipment_chip.dart')) shown?.call(d);
      };
      for (final w in _unasked) {
        // The link is gone after this one; it has the same dialog as the rest.
        if (w.name.startsWith('the session')) continue;
        w.come(s);
        await settle(tester);
        expect(w.shows, findsWidgets, reason: w.name);
        _clearOfBar(tester);
        expect(_bar.hitTestable(), findsOneWidget, reason: w.name);
        Navigator.of(tester.element(w.shows.first)).pop();
        await settle(tester);
        expect(w.shows, findsNothing, reason: w.name);
      }
      await _hold(tester);
      expect(s.stops, 1);
      await s.close();
      FlutterError.onError = report;
    });
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'the lists to start from fit over the bar at 1100x600, text ${scale}x',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final s = _Standard(tester);
        s.rig.answers['/api/v1/sequences/templates'] = [
          for (var i = 0; i < 9; i++) {'name': 'Night $i', 'description': 'D'},
        ];
        await s.open(size: const Size(1100, 600));
        final page = tester.element(find.byType(Scaffold).first);
        final report = FlutterError.onError;
        final over = <String>[];
        FlutterError.onError = (d) => over.add('$d');
        for (final (dialog, shows) in const [
          (SequenceLoadDialog(), 'Horsehead'),
          (SequenceNewDialog(), 'Night 0'),
        ]) {
          unawaited(showDialog<void>(context: page, builder: (_) => dialog));
          await settle(tester);
          final at = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(shows),
          );
          expect(at, findsWidgets);
          _clearOfBar(tester);
          Navigator.of(tester.element(at.first)).pop();
          await settle(tester);
        }
        FlutterError.onError = report;
        expect(over.where((o) => o.contains('sequence_')), isEmpty);
        await s.close();
      },
    );
  }

  testWidgets('a keyboard lifts the bar and the window', (tester) async {
    final s = _Standard(tester);
    await s.open(size: const Size(1180, 820), platform: TargetPlatform.iOS);
    await ask(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await settle(tester);
    expect(tester.getRect(_foot).bottom, 820 - 300);
    _clearOfBar(tester);
    await _hold(tester);
    expect(s.stops, 1);
    await s.close();
  });

  testWidgets('an open Sky Album card is clear of the bar', (tester) async {
    final s = _Standard(tester);
    await s.open(size: const Size(1100, 600));
    expect(
      await follow(
        tester,
        Look.full,
        const Way(['tip:Sky Album'], shows: 'Collected'),
      ),
      isNull,
    );
    await tester.tap(find.byType(AlbumCard).hitTestable().first);
    await settle(tester);
    final card = tester.getRect(find.byType(AlbumCardBack));
    final bar = tester.getRect(_foot);
    expect(card.bottom, lessThanOrEqualTo(bar.top - 16));
    await _hold(tester);
    expect(s.stops, 1);
    await s.close();
  });

  testWidgets('no window of the start screens has a bar', (tester) async {
    final shell = await showLook(tester, Look.full, FakeRig(), launch: true);
    shell.read(serverChooserRequestedProvider.notifier).request();
    await settle(tester);
    expect(find.byType(StopStatusBar), findsNothing);
    await ask(tester);
    expect(sure, findsOneWidget);
    expect(find.byType(EmergencyStopButton), findsNothing);
    await closeLook(tester, shell);
  });

  group('Backup & Restore', () {
    const backups = {
      '/api/v1/backup/snapshots': [
        {
          'backup_id': 'b1',
          'created_utc': '2026-12-01T20:00:00Z',
          'size_bytes': 2048,
          'download_url': '/api/v1/backup/snapshot/b1/download',
          'included_areas': ['profiles', 'sequences', 'frames_metadata'],
        },
      ],
    };
    for (final (look, size, scale) in [
      for (final look in Look.values) (look, look.size, 1.0),
      (Look.full, const Size(1100, 600), 2.0),
    ]) {
      testWidgets('${look.title} at ${size.width}, text ${scale}x: a page with '
          'Emergency Stop, and red to overwrite', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final rig = FakeRig(backups);
        final shell = await showLook(tester, look, rig, size: size);
        final report = FlutterError.onError;
        FlutterError.onError = (d) {
          if (!'$d'.contains('equipment_chip.dart')) report?.call(d);
        };
        final storage = features.firstWhere(
          (f) => f.covers.contains('BackupRestoreModal'),
        );
        final way = switch (look) {
          Look.simple => storage.simple,
          Look.phone => storage.phone,
          Look.full => storage.full,
        } as Way;
        expect(
          await follow(
            tester,
            look,
            Way([
              ...way.presses,
              'Open Backup & Restore',
            ], shows: 'Create backup'),
          ),
          isNull,
        );
        expect(find.textContaining('2.0 KB'), findsOneWidget);
        final stop = find.byType(EmergencyStopButton).hitTestable();
        expect(stop, findsOneWidget);
        final finger = await tester.startGesture(tester.getCenter(stop));
        await tester.pump(const Duration(milliseconds: 2100));
        await finger.up();
        await settle(tester);
        expect(rig.told.where((p) => p == _emergency), hasLength(1));

        await tester.tap(find.text('Restore').hitTestable());
        await settle(tester);
        final overwrite = find.widgetWithText(FilledButton, 'Restore');
        final fill = tester.widget<Material>(
          find.descendant(of: overwrite, matching: find.byType(Material)).first,
        );
        expect(fill.color, AraColors.emergencyStop);
        if (look == Look.full) {
          _clearOfBar(tester);
        } else {
          expect(find.byType(StopStatusBar), findsNothing);
        }
        Navigator.of(tester.element(overwrite)).pop();
        await settle(tester);
        await tester.tap(find.byTooltip('Back').hitTestable().first);
        await settle(tester);
        expect(find.textContaining('2.0 KB'), findsNothing);
        await closeLook(tester, shell);
        FlutterError.onError = report;
      });
    }
  });
}
