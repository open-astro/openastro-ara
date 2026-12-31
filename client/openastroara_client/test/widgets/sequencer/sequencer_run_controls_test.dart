import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_node.dart';
import 'package:openastroara/state/time_sync_state.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/sequence/sequence_share_export.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/sequencer/sequencer_toolbar.dart';

import 'toolbar_surface.dart';

/// Connected client; getRunState returns whatever's configured. Lifecycle calls
/// record which action fired so the gating wiring can be asserted.
class _FakeClient implements SequenceClient {
  @override
  Future<SequenceDetail> addRunItem(String id,
          {required List<int> parentPath,
          int? index,
          required Map<String, dynamic> item}) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> removeRunItem(String id, List<int> path) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> moveRunItem(String id, List<int> path, int newIndex) =>
      throw UnimplementedError();
  /// The daemon's refusal text for a live field save, when set.
  String? refuseFields;
  @override
  Future<SequenceDetail> setRunFields(String id, List<FieldChange> changes,
          {String? baseModifiedUtc}) async {
    calls.add('fields');
    if (refuseFields != null) {
      final req = RequestOptions(path: '/api/v1/sequences/$id/run/fields');
      throw DioException(
          requestOptions: req,
          type: DioExceptionType.badResponse,
          response: Response(
              requestOptions: req, statusCode: 422, data: {'error': refuseFields}));
    }
    return SequenceDetail(id: id, name: id, body: _editedBody);
  }

  @override
  Future<String> decideAutoFlats(String id,
          {required String choice, required bool remember}) =>
      throw UnimplementedError();
  @override
  Future<bool> deleteSequence(String id) => throw UnimplementedError();
  @override
  Future<SequenceValidationResult> validate(Map<String, dynamic> body) async =>
      const SequenceValidationResult(valid: true);
  _FakeClient({this.runState, this.throwOnStart = false, this.startRefusal, this.startError});
  final SequenceRunStateInfo? runState;
  final bool throwOnStart;
  /// The daemon's Problem body for a refused start (409), when set.
  final Map<String, dynamic>? startRefusal;
  /// Any other failure of a start, when set.
  final DioException? startError;
  final List<String> calls = [];

  /// A daemon from before the skip-target route.
  bool oldRig = false;

  /// The daemon's Problem body for a refused skip (409), when set.
  Map<String, dynamic>? skipRefusal;
  Map<String, dynamic>? resumeRefusal;

  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => runState;
  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      SequenceDetail(id: id, name: id, body: const {});
  @override
  Future<SequenceDetail> updateSequence(String id,
      {String? name, String? description, Map<String, dynamic>? body}) async {
    calls.add('save');
    if (refuseSave) {
      final req = RequestOptions(path: '/api/v1/sequences/$id');
      throw DioException(
          requestOptions: req,
          type: DioExceptionType.badResponse,
          response: Response(
              requestOptions: req, statusCode: 422, data: {'detail': 'exposure time must be above 0'}));
    }
    return SequenceDetail(id: id, name: name ?? id, description: description, body: body ?? const {});
  }

  /// Refuse a PATCH with a 422, when set.
  bool refuseSave = false;
  @override
  Future<SequenceNode> getSequence(String id) async => SequenceNode(
      id: 'root', kind: SequenceNodeKind.root, displayName: 'fake');
  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async => const SequencePage(items: []);
  @override
  Future<String> start(String id) async {
    calls.add('start');
    if (throwOnStart) {
      throw const FormatException('start accepted but no operation_id');
    }
    if (startError case final error?) throw error;
    if (startRefusal case final body?) {
      final req = RequestOptions(path: '/api/v1/sequences/$id/start');
      throw DioException(
          requestOptions: req,
          type: DioExceptionType.badResponse,
          response: Response(requestOptions: req, statusCode: 409, data: body));
    }
    return 'op';
  }
  @override
  Future<String> pause(String id) async => (calls..add('pause')).last;
  @override
  Future<String> pauseAfterFrame(String id) async =>
      (calls..add('pauseAfterFrame')).last;
  (bool, bool)? resumeFlags;
  @override
  Future<String> resumeAtCameraAngle(String id) =>
      throw UnimplementedError();
  @override
  Future<String> resume(String id,
      {bool recenter = true, bool refocus = false}) async {
    resumeFlags = (recenter, refocus);
    if (resumeRefusal case final body?) {
      final req = RequestOptions(path: '/api/v1/sequences/$id/resume');
      throw DioException(
          requestOptions: req,
          type: DioExceptionType.badResponse,
          response: Response(requestOptions: req, statusCode: 409, data: body));
    }
    calls.add('resume');
    return 'op';
  }
  @override
  Future<String> skipTarget(String id) async {
    if (oldRig) throw const SkipTargetUnsupported();
    if (skipRefusal case final body?) {
      final req = RequestOptions(path: '/api/v1/sequences/$id/skip-target');
      throw DioException(
          requestOptions: req,
          type: DioExceptionType.badResponse,
          response: Response(requestOptions: req, statusCode: 409, data: body));
    }
    calls.add('skip-target');
    return 'op';
  }
  @override
  Future<Map<String, List<int>>?> getPlanFrames(String id) async => null;
  @override
  Future<String> skipCurrent(String id) async => (calls..add('skip-current')).last;
  @override
  Future<String> abort(String id) async => (calls..add('abort')).last;
  @override
  Future<String> stop(String id) async => (calls..add('stop')).last;
  @override
  Future<SequenceShareExport> exportShare(String id) async => throw UnimplementedError();
  @override
  Future<List<SequenceTemplate>> listTemplates() async => const [];
  @override
  Future<String> instantiateTemplate(String t, String n) async => 'new-seq';
  @override
  Future<String> create(String name, Map<String, dynamic> body,
          {String? description, String? idempotencyKey}) async =>
      'new-seq';
  @override
  void close() {}
}

/// A rig on which 'seq-2' runs, so it refuses to start any other plan (#1185).
class _BusyRig extends _FakeClient {
  _BusyRig()
      : super(startRefusal: const {
          'title': 'Another plan is running',
          'detail': 'DAEMON DETAIL SENTENCE',
          'reason': 'another-plan-running',
          'running_sequence_id': 'seq-2',
          'running_sequence_name': 'M31 night',
          'running_state': 'running',
        });
  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => id == 'seq-2'
      ? const SequenceRunStateInfo(
          sequenceId: 'seq-2', state: SequenceRunState.running)
      : null;
}

/// Pins the run-state provider to a fixed value for gating tests.
class _FakeRunNotifier extends SequenceRunStateNotifier {
  _FakeRunNotifier(this._v);
  final SequenceRunStateInfo? _v;
  @override
  Future<SequenceRunStateInfo?> build() async => _v;
}

/// A one-exposure body for the live-save tests (#2168).
const Map<String, dynamic> _editedBody = {
  r'$type': 'X.SequentialContainer',
  'Items': {
    r'$type': itemsWrapperType,
    r'$values': [
      {r'$type': 'X.TakeExposure', 'ExposureTime': 5.0},
    ],
  },
};

SequenceRunStateInfo _info(SequenceRunState s, {int done = 0, int total = 0}) =>
    SequenceRunStateInfo(state: s, instructionsCompleted: done, instructionsTotal: total);

void main() {
  group('run-state provider', () {
    test('null when nothing selected', () async {
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeClient(runState: _info(SequenceRunState.running))),
      ]);
      addTearDown(container.dispose);
      expect(await container.read(sequenceRunStateProvider.future), isNull);
    });

    test('reads run state for the selected sequence', () async {
      final container = ProviderContainer(overrides: [
        sequenceApiProvider
            .overrideWithValue(_FakeClient(runState: _info(SequenceRunState.running, done: 3, total: 9))),
      ]);
      addTearDown(container.dispose);
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      final info = await container.read(sequenceRunStateProvider.future);
      expect(info!.state, SequenceRunState.running);
      expect(info.instructionsCompleted, 3);
    });
  });

  group('toolbar run controls gating', () {
    Future<ProviderContainer> pump(
      WidgetTester tester, {
      SequenceRunStateInfo? run,
    }) async {
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeClient()),
        sequenceRunStateProvider.overrideWith(() => _FakeRunNotifier(run)),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SequencerToolbar())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pumpAndSettle();
      return container;
    }

    // Lifecycle buttons vary by kind since S2 (filled Run, outlined Abort,
    // text Pause) — match any ButtonStyleButton carrying the label.
    ButtonStyleButton btn(WidgetTester tester, String label) =>
        tester.widget<ButtonStyleButton>(find.ancestor(
            of: find.text(label),
            matching: find.bySubtype<ButtonStyleButton>()));

    testWidgets('the status line counts INSTRUCTIONS, never "frames" (r1 on the '
        'frames_*→instructions_* rename)', (tester) async {
      await wideSurface(tester);
      await pump(tester, run: _info(SequenceRunState.running, done: 3, total: 9));
      expect(find.textContaining('3/9 instructions'), findsOneWidget,
          reason: 'the counters are sequence-tree leaves — slews and autofocus '
              'steps included — not camera exposures');
      expect(find.textContaining('frames'), findsNothing);
    });

    testWidgets('no active run → Run enabled, Pause/Abort disabled', (tester) async {
      await wideSurface(tester);
      await pump(tester, run: null);
      expect(btn(tester, 'Run').onPressed, isNotNull);
      expect(btn(tester, 'Pause').onPressed, isNull);
      expect(btn(tester, 'Abort').onPressed, isNull);
    });

    testWidgets('running → Pause + Abort enabled, Run disabled', (tester) async {
      await wideSurface(tester);
      await pump(tester, run: _info(SequenceRunState.running));
      expect(btn(tester, 'Run').onPressed, isNull);
      expect(btn(tester, 'Pause').onPressed, isNotNull);
      expect(btn(tester, 'Abort').onPressed, isNotNull);
    });

    testWidgets('paused → Run shows Resume (enabled), Abort enabled, Pause disabled',
        (tester) async {
      await wideSurface(tester);
      // The daemon's §38 instruction-boundary pause is real now: Paused means
      // the engine actually suspended, Resume releases it.
      await pump(tester, run: _info(SequenceRunState.paused));
      expect(find.text('Resume'), findsOneWidget);
      expect(btn(tester, 'Resume').onPressed, isNotNull);
      expect(btn(tester, 'Pause').onPressed, isNull);
      expect(btn(tester, 'Abort').onPressed, isNotNull);
    });

    testWidgets(
        'pausedAwaitingUser → Resume enabled, needs-attention status, Pause disabled',
        (tester) async {
      await wideSurface(tester);
      // §58.12 — the engine paused ITSELF after an urgent failure (a failed
      // meridian flip, mount in safe rest). Same controls as an operator
      // pause — Resume releases the same gate — but the status line says the
      // rig needs a human, not that someone chose to pause.
      await pump(tester, run: _info(SequenceRunState.pausedAwaitingUser));
      expect(find.text('Resume'), findsOneWidget);
      expect(btn(tester, 'Resume').onPressed, isNotNull);
      expect(btn(tester, 'Pause').onPressed, isNull);
      expect(btn(tester, 'Abort').onPressed, isNotNull);
      expect(find.textContaining('needs your attention'), findsOneWidget);
    });

    testWidgets('starting → Run + Pause disabled, Abort enabled', (tester) async {
      await wideSurface(tester);
      await pump(tester, run: _info(SequenceRunState.starting));
      expect(btn(tester, 'Run').onPressed, isNull);
      expect(btn(tester, 'Pause').onPressed, isNull);
      expect(btn(tester, 'Abort').onPressed, isNotNull);
    });

    testWidgets('aborting → Abort disabled (already aborting)', (tester) async {
      await wideSurface(tester);
      await pump(tester, run: _info(SequenceRunState.aborting));
      expect(btn(tester, 'Abort').onPressed, isNull);
      expect(btn(tester, 'Run').onPressed, isNull);
    });

    testWidgets('completed → Run re-enabled (re-run), Pause disabled', (tester) async {
      await wideSurface(tester);
      await pump(tester, run: _info(SequenceRunState.completed));
      expect(btn(tester, 'Run').onPressed, isNotNull);
      expect(btn(tester, 'Pause').onPressed, isNull);
      expect(btn(tester, 'Abort').onPressed, isNull);
    });

    testWidgets('running → Skip enabled', (tester) async {
      await wideSurface(tester);
      await pump(tester, run: _info(SequenceRunState.running));
      expect(btn(tester, 'Skip').onPressed, isNotNull);
    });

    testWidgets('no active run → Skip disabled', (tester) async {
      await wideSurface(tester);
      await pump(tester, run: null);
      expect(btn(tester, 'Skip').onPressed, isNull);
    });

    testWidgets('aborting → Skip disabled (teardown already underway)',
        (tester) async {
      await wideSurface(tester);
      await pump(tester, run: _info(SequenceRunState.aborting));
      expect(btn(tester, 'Skip').onPressed, isNull);
    });

    testWidgets('paused → Skip enabled (parity with Abort)', (tester) async {
      await wideSurface(tester);
      // Skip shares Abort's gate exactly: paused is an active state, so both
      // controls stay enabled there. (The daemon never actually reaches paused
      // today — pause is a no-op — but the gate is pinned so the decision is
      // explicit rather than incidental.)
      await pump(tester, run: _info(SequenceRunState.paused));
      expect(btn(tester, 'Skip').onPressed, isNotNull);
      expect(btn(tester, 'Abort').onPressed, isNotNull);
    });

    testWidgets('Pause after this frame calls pauseAfterFrame', (tester) async {
      // #2172 — Pause stops the frame in progress; this one keeps it. Enabled with Pause, never while paused.
      await wideSurface(tester);
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeClient()),
        sequenceRunStateProvider
            .overrideWith(() => _FakeRunNotifier(_info(SequenceRunState.running))),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SequencerToolbar())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pumpAndSettle();
      btn(tester, 'Pause after this frame').onPressed!();
      await tester.pumpAndSettle();
      final fake = container.read(sequenceApiProvider) as _FakeClient;
      expect(fake.calls, ['pauseAfterFrame']);
    });

    testWidgets('paused → Pause after this frame disabled', (tester) async {
      await wideSurface(tester);
      await pump(tester, run: _info(SequenceRunState.paused));
      expect(btn(tester, 'Pause after this frame').onPressed, isNull);
    });

    testWidgets('pressing Skip fires skip-current', (tester) async {
      await wideSurface(tester);
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeClient()),
        sequenceRunStateProvider
            .overrideWith(() => _FakeRunNotifier(_info(SequenceRunState.running))),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SequencerToolbar())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pumpAndSettle();
      btn(tester, 'Skip').onPressed!();
      await tester.pumpAndSettle();
      final fake = container.read(sequenceApiProvider) as _FakeClient;
      expect(fake.calls, contains('skip-current'));
    });

    testWidgets('Skip this target ends the target, and is there only while one is in hand',
        (tester) async {
      await wideSurface(tester);
      final container = await pump(
        tester,
        run: const SequenceRunStateInfo(
          sequenceId: 'seq-1',
          state: SequenceRunState.running,
          currentBlockName: 'M 31',
        ),
      );
      btn(tester, 'Skip this target').onPressed!();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('skip-target-confirm')));
      await tester.pumpAndSettle();
      final fake = container.read(sequenceApiProvider) as _FakeClient;
      expect(fake.calls, ['skip-target']);
      await pump(tester, run: _info(SequenceRunState.running));
      expect(find.text('Skip this target'), findsNothing);
    });

    testWidgets('Skip this target on a rig that has no such route says to update the rig', (tester) async {
      await wideSurface(tester);
      final container = await pump(
        tester,
        run: const SequenceRunStateInfo(
          sequenceId: 'seq-1',
          state: SequenceRunState.running,
          currentBlockName: 'M 31',
        ),
      );
      (container.read(sequenceApiProvider) as _FakeClient).oldRig = true;
      btn(tester, 'Skip this target').onPressed!();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('skip-target-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('This rig cannot skip a whole target yet. Update the rig.'), findsOneWidget);
    });

    testWidgets('Skip this target after the plan left it says there is none to skip', (tester) async {
      await wideSurface(tester);
      final container = await pump(
        tester,
        run: const SequenceRunStateInfo(
          sequenceId: 'seq-1',
          state: SequenceRunState.running,
          currentBlockName: 'M 31',
        ),
      );
      (container.read(sequenceApiProvider) as _FakeClient).skipRefusal = const {
        'title': 'The plan is not on a target',
        'reason': 'no-target-in-hand',
        'detail': 'THE DAEMON SENTENCE',
      };
      btn(tester, 'Skip this target').onPressed!();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('skip-target-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('The plan is not on a target right now, so there is none to skip.'), findsOneWidget);
    });

    testWidgets('one click on Skip this target asks and sends nothing', (tester) async {
      // It ends every frame left of the target, between Skip and Abort, on a
      // narrow window as a bare icon.
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = await pump(
        tester,
        run: const SequenceRunStateInfo(
          sequenceId: 'seq-1',
          state: SequenceRunState.running,
          currentBlockName: 'M 31',
        ),
      );
      final fake = container.read(sequenceApiProvider) as _FakeClient;
      await tester.tap(find.byTooltip('Skip this target'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Skip M 31?'), findsOneWidget);
      expect(fake.calls, isEmpty);
      await tester.tap(find.text('Keep imaging'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Skip M 31?'), findsNothing);
      expect(fake.calls, isEmpty);
    });

    testWidgets('the icon-only Skip (phone width) fires skip-current too',
        (tester) async {
      // Skip is the one run verb rendered by _CompactToolButton below the
      // labelled threshold; prove that branch forwards onPressed.
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container =
          await pump(tester, run: _info(SequenceRunState.running));
      expect(find.text('Skip'), findsNothing); // icon-only at this width
      await tester.tap(find.byTooltip('Skip'));
      await tester.pumpAndSettle();
      final fake = container.read(sequenceApiProvider) as _FakeClient;
      expect(fake.calls, contains('skip-current'));
    });

    testWidgets('a command in flight disables the controls', (tester) async {
      await wideSurface(tester);
      final container = await pump(tester, run: null);
      // Run is enabled at rest...
      expect(btn(tester, 'Run').onPressed, isNotNull);
      // ...but disabled while a command is busy (the in-flight guard).
      container.read(sequenceCommandBusyProvider.notifier).setBusy(true);
      await tester.pump();
      expect(btn(tester, 'Run').onPressed, isNull);
    });

    testWidgets('the icon-only Run (phone width) starts the sequence too',
        (tester) async {
      // The compact _LifecycleButton branch must wire onPressed like the
      // labelled one: tap the tooltip'd icon and expect the same pre-flight.
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pump(tester, run: null);
      expect(find.text('Run'), findsNothing); // icon-only at this width
      await tester.tap(find.byTooltip('Run'));
      await tester.pumpAndSettle();
      expect(find.text('Not polar aligned — run anyway?'), findsOneWidget);
    });

    testWidgets('pressing Run starts the sequence', (tester) async {
      await wideSurface(tester);
      final container = await pump(tester, run: null);
      // Invoke the handler directly: this test is about what Run DOES, and
      // the gating tests above already cover that the button is enabled.
      btn(tester, 'Run').onPressed!();
      await tester.pumpAndSettle();
      // §25 flow redesign: no polar alignment this session → the soft
      // pre-flight confirm appears first. It suggests, never blocks.
      expect(find.text('Not polar aligned — run anyway?'), findsOneWidget);
      await tester.tap(find.text('Run anyway'));
      await tester.pumpAndSettle();
      final fake = container.read(sequenceApiProvider) as _FakeClient;
      expect(fake.calls, contains('start'));
    });

    testWidgets('an aligned session starts without the pre-flight confirm',
        (tester) async {
      await wideSurface(tester);
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeClient()),
        sequenceRunStateProvider.overrideWith(() => _FakeRunNotifier(null)),
        polarAlignLiveProvider.overrideWith(() => _AlignedLiveNotifier()),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SequencerToolbar())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pumpAndSettle();
      btn(tester, 'Run').onPressed!();
      await tester.pumpAndSettle();
      expect(find.text('Not polar aligned — run anyway?'), findsNothing);
      final fake = container.read(sequenceApiProvider) as _FakeClient;
      expect(fake.calls, contains('start'));
    });

    Future<(ProviderContainer, _FakeClient)> pumpAlignedWithEdit(
        WidgetTester tester, {bool refuseSave = false}) async {
      await wideSurface(tester);
      final fake = _FakeClient()..refuseSave = refuseSave;
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(fake),
        sequenceRunStateProvider.overrideWith(() => _FakeRunNotifier(null)),
        polarAlignLiveProvider.overrideWith(() => _AlignedLiveNotifier()),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SequencerToolbar())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pumpAndSettle();
      final editor = container.read(sequenceEditorProvider.notifier);
      editor.load(SequenceDetail(id: 'seq-1', name: 'seq-1', body: _editedBody));
      editor.removeNode(const [0]); // an unsaved change to the plan's layout
      await tester.pumpAndSettle();
      return (container, fake);
    }

    testWidgets('Run saves unsaved edits before starting', (tester) async {
      // #2168 — a run started from the stored copy could never take them, and
      // Resume would be stuck behind them.
      final (container, fake) = await pumpAlignedWithEdit(tester);
      btn(tester, 'Run').onPressed!();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start run'));
      await tester.pumpAndSettle();
      expect(fake.calls, ['save', 'start']);
      expect(container.read(sequenceEditorProvider)!.isDirty, isFalse);
    });

    testWidgets("Run doesn't start when saving the edits is refused",
        (tester) async {
      final (container, fake) = await pumpAlignedWithEdit(tester, refuseSave: true);
      btn(tester, 'Run').onPressed!();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start run'));
      await tester.pumpAndSettle();
      expect(fake.calls, ['save'], reason: 'not started on the old copy');
      expect(find.textContaining("couldn't be saved, so the run didn't start"), findsOneWidget);
      expect(container.read(sequenceEditorProvider)!.isDirty, isTrue);
    });

    testWidgets('a non-Dio lifecycle failure surfaces a SnackBar, not a crash',
        (tester) async {
      await wideSurface(tester);
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeClient(throwOnStart: true)),
        sequenceRunStateProvider.overrideWith(() => _FakeRunNotifier(null)),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SequencerToolbar())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pumpAndSettle();
      btn(tester, 'Run').onPressed!(); // start() throws FormatException
      await tester.pumpAndSettle(); // pre-flight confirm (unaligned session)
      await tester.tap(find.text('Run anyway'));
      await tester.pump(); // flush the async handler's microtasks
      await tester.pump(const Duration(milliseconds: 400)); // SnackBar entrance
      expect(find.textContaining("Couldn't do that sequence action — your rig sent something"), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    Future<ProviderContainer> pumpRefusing(
        WidgetTester tester, Map<String, dynamic>? refusal,
        {Locale? locale, DioException? error}) async {
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeClient(startRefusal: refusal, startError: error)),
        sequenceRunStateProvider.overrideWith(() => _FakeRunNotifier(null)),
        polarAlignLiveProvider.overrideWith(() => _AlignedLiveNotifier()),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: SequencerToolbar()),
        ),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pumpAndSettle();
      return container;
    }

    // What a rig of today answers: the reason, and a title that nothing reads.
    for (final (reason, said, body) in [
      ('storage-unavailable', lookupAppLocalizations(const Locale('en')).refusalStorageUnavailable, const <String, dynamic>{}),
      ('storage-full', lookupAppLocalizations(const Locale('en')).refusalStorageFull('0.4'), const <String, dynamic>{'free_gb': 0.4}),
    ]) {
      testWidgets('$reason: a dialog with the words of the app opens Storage', (tester) async {
        await wideSurface(tester);
        final container = await pumpRefusing(tester, {
          'title': 'A human title',
          'reason': reason,
          'detail': 'THE DAEMON SENTENCE',
          ...body,
        });
        btn(tester, 'Run').onPressed!();
        await tester.pumpAndSettle();
        expect(find.text("Can't save frames"), findsOneWidget, reason: 'true for a missing and for a full disk');
        expect(find.text(said), findsOneWidget);
        await tester.tap(find.text('Open Storage'));
        await tester.pumpAndSettle();
        expect(container.read(selectedTabIndexProvider), kOptionsTabIndex);
        expect(container.read(selectedSettingsPanelProvider), 'session.storage');
      });
    }

    testWidgets('no storage disk: a dialog says so and opens Storage',
        (tester) async {
      // 2026-10-16: a run started without its drive and failed every frame.
      // A rig from before the reasons: the title alone, and its own words.
      await wideSurface(tester);
      final container = await pumpRefusing(tester, const {
        'title': 'store_unavailable',
        'detail': 'No storage disk: nothing is mounted at /media/openastroara, '
            'so there is nowhere to save frames.',
      });
      btn(tester, 'Run').onPressed!();
      await tester.pumpAndSettle();
      expect(find.text("Can't save frames"), findsOneWidget);
      expect(find.textContaining('nothing is mounted at /media/openastroara'),
          findsOneWidget);
      await tester.tap(find.text('Open Storage'));
      await tester.pumpAndSettle();
      expect(container.read(selectedTabIndexProvider), kOptionsTabIndex);
      expect(container.read(selectedSettingsPanelProvider), 'session.storage');
    });

    testWidgets('Run while the Bahtinov mask is on says so with the words of the app', (tester) async {
      await wideSurface(tester);
      const locale = Locale('pt', 'BR');
      await pumpRefusing(tester, const {
        'title': 'The Bahtinov focus readout is running',
        'reason': 'bahtinov-focus-active',
        'detail': 'THE DAEMON SENTENCE',
      }, locale: locale);
      btn(tester, 'Run').onPressed!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400)); // SnackBar entrance
      expect(find.text(lookupAppLocalizations(locale).refusalBahtinovFocusActive), findsOneWidget);
    });

    testWidgets('a fault in the app is not worded as a refused command, and the buttons come back', (tester) async {
      await wideSurface(tester);
      final container = await pumpRefusing(tester, null);
      final context = tester.element(find.byType(SequencerToolbar));
      await expectLater(
        runSequenceLifecycle(context, container.read, (api, id) async => throw StateError('a fault')),
        throwsStateError,
      );
      await tester.pump();
      expect(find.byType(SnackBar), findsNothing);
      expect(container.read(sequenceCommandBusyProvider), isFalse);
    });

    testWidgets("any other refusal shows the daemon's words", (tester) async {
      await wideSurface(tester);
      await pumpRefusing(tester, const {
        'title': 'bahtinov_focus_active',
        'detail': 'The Bahtinov focus readout is running. Finish it and remove '
            'the mask before starting a sequence.',
      });
      btn(tester, 'Run').onPressed!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400)); // SnackBar entrance
      expect(find.textContaining('remove the mask'), findsOneWidget);
    });

    testWidgets("a failure the rig sent no words for is said in the app's language", (tester) async {
      await wideSurface(tester);
      const locale = Locale('pt', 'BR');
      final pt = lookupAppLocalizations(locale);
      final request = RequestOptions();
      await pumpRefusing(tester, null, locale: locale, error: DioException(
        requestOptions: request,
        type: DioExceptionType.badResponse,
        response: Response(requestOptions: request, statusCode: 500),
      ));
      btn(tester, 'Run').onPressed!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400)); // SnackBar entrance
      expect(
        find.text('${pt.errorCouldnt(pt.actionSequenceAction)} — ${pt.errorServer}'),
        findsOneWidget,
      );
    });

    testWidgets("Run refused for a reason the app knows says so in the app's language", (tester) async {
      await wideSurface(tester);
      const locale = Locale('pt', 'BR');
      final pt = lookupAppLocalizations(locale);
      await pumpRefusing(tester, const {
        'title': "The mount's position is unverified",
        'reason': 'mount-position-unverified',
        'position_unverified_reason': 'at_home_on_connect',
        'home_is_sensor_search': false,
        'detail': 'Mount position unverified: press Home.',
      }, locale: locale);
      btn(tester, 'Run').onPressed!();
      await tester.pumpAndSettle();
      // The person does not answer "Is the mount at Home?": the refusal stands.
      await tester.tap(find.text(pt.homeAskCancel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400)); // SnackBar entrance
      expect(find.text(pt.refusalMountPositionUnverified), findsOneWidget);
      expect(find.textContaining('press Home'), findsNothing);
    });

    testWidgets('Abort asks for confirmation; Keep running cancels', (tester) async {
      await wideSurface(tester);
      await pump(tester, run: _info(SequenceRunState.running, done: 1, total: 9));
      btn(tester, 'Abort').onPressed!();
      await tester.pumpAndSettle();
      expect(find.text('Abort this run?'), findsOneWidget);
      await tester.tap(find.text('Keep running'));
      await tester.pumpAndSettle();
      expect(find.text('Abort this run?'), findsNothing);
    });

    testWidgets('Run while another plan is not over says which, and opens that one with its Pause and Abort',
        (tester) async {
      await wideSurface(tester);
      final rig = _BusyRig();
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(rig),
        polarAlignLiveProvider.overrideWith(() => _AlignedLiveNotifier()),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SequencerToolbar())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pumpAndSettle();
      expect(btn(tester, 'Abort').onPressed, isNull, reason: 'precondition: this plan does not run');

      btn(tester, 'Run').onPressed!();
      await tester.pumpAndSettle();
      expect(rig.calls, ['start']);
      expect(find.text('Not started: the plan "M31 night" is not over yet. Stop it first.'), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget, reason: 'said once');
      expect(container.read(selectedSequenceIdProvider), 'seq-2');
      expect(btn(tester, 'Pause').onPressed, isNotNull);
      expect(btn(tester, 'Abort').onPressed, isNotNull);
    });
  });

  // §38.10 — resuming a paused run offers the re-center/refocus choice; the
  // selected options ride the resume request body.
  group('resume refinement dialog', () {
    late ProviderContainer container;
    Future<_FakeClient> pumpPaused(WidgetTester tester,
        {_FakeClient? withClient, String? block}) async {
      final client = withClient ?? _FakeClient();
      container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(client),
        sequenceRunStateProvider.overrideWith(() => _FakeRunNotifier(
            SequenceRunStateInfo(
                sequenceId: 'seq-1',
                runId: 'run-1',
                currentBlockName: block,
                state: SequenceRunState.paused))),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SequencerToolbar())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pumpAndSettle();
      return client;
    }

    /// The rig, 2026-11-21: paused, 5 s → 180 s typed, Resume (no Save).
    void editWhilePaused() {
      final editor = container.read(sequenceEditorProvider.notifier);
      editor.load(SequenceDetail(id: 'seq-1', name: 'seq-1', body: _editedBody));
      editor.setNodeField(const [0], 'ExposureTime', 180.0);
    }

    Future<void> tapResume(WidgetTester tester) async {
      // Invoke the button directly — the toolbar overflows the 800px test
      // viewport, so a coordinate tap can't reach it (same technique as the
      // gating group's btn() assertions).
      tester
          .widget<ButtonStyleButton>(find.ancestor(
              of: find.text('Resume'),
              matching: find.bySubtype<ButtonStyleButton>()))
          .onPressed!();
      await tester.pumpAndSettle();
      expect(find.text('Resume imaging?'), findsOneWidget);
    }

    for (final block in [kEndFlatsBlockName, kCalibrationBlockName]) {
      testWidgets('Resume in the $block of a plan just goes on: there is no target to re-center on (#2491)',
          (tester) async {
        await wideSurface(tester);
        final client = await pumpPaused(tester, block: block);
        tester
            .widget<ButtonStyleButton>(find.ancestor(
                of: find.text('Resume'),
                matching: find.bySubtype<ButtonStyleButton>()))
            .onPressed!();
        await tester.pumpAndSettle();
        expect(find.text('Resume imaging?'), findsNothing);
        expect(client.calls, contains('resume'));
        expect(client.resumeFlags, (false, false));
      });
    }

    testWidgets('the default action resumes with re-center only',
        (tester) async {
      await wideSurface(tester);
      final client = await pumpPaused(tester);
      await tapResume(tester);
      await tester.tap(find.text('Resume & re-center'));
      await tester.pumpAndSettle();
      expect(client.calls, contains('resume'));
      expect(client.resumeFlags, (true, false));
    });

    testWidgets('a Resume refused behind a closed dome says to open it', (tester) async {
      await wideSurface(tester);
      final client = await pumpPaused(tester);
      client.resumeRefusal = const {
        'title': 'The dome is not open',
        'reason': 'dome-not-open',
        'detail': 'THE DAEMON SENTENCE',
        'dome': 'closed',
      };
      await tapResume(tester);
      await tester.tap(find.text('Resume & re-center'));
      await tester.pumpAndSettle();
      expect(find.text('The dome is closed. Open it, then press Resume.'), findsOneWidget);
    });

    testWidgets("'Re-center + refocus' sends both flags", (tester) async {
      await wideSurface(tester);
      final client = await pumpPaused(tester);
      await tapResume(tester);
      await tester.tap(find.text('Re-center + refocus'));
      await tester.pumpAndSettle();
      expect(client.resumeFlags, (true, true));
    });

    testWidgets("'Just resume' declines both", (tester) async {
      await wideSurface(tester);
      final client = await pumpPaused(tester);
      await tapResume(tester);
      await tester.tap(find.text('Just resume'));
      await tester.pumpAndSettle();
      expect(client.resumeFlags, (false, false));
    });

    testWidgets('Resume with unsaved field edits saves them first',
        (tester) async {
      await wideSurface(tester);
      final client = await pumpPaused(tester);
      editWhilePaused();
      await tapResume(tester);
      await tester.tap(find.text('Just resume'));
      await tester.pumpAndSettle();
      expect(client.calls, ['fields', 'resume'],
          reason: 'the 180 s reaches the live plan before the run goes on');
    });

    testWidgets('a refused live save keeps the run paused', (tester) async {
      await wideSurface(tester);
      final client = await pumpPaused(tester,
          withClient: _FakeClient()..refuseFields = 'ExposureTime not changed');
      editWhilePaused();
      await tapResume(tester);
      await tester.tap(find.text('Just resume'));
      await tester.pumpAndSettle();
      expect(client.calls, ['fields'], reason: 'no resume on the old values');
      expect(container.read(liveEditNoticeProvider), 'ExposureTime not changed');
    });

    testWidgets('dismissing the dialog resumes nothing (user backed out)',
        (tester) async {
      await wideSurface(tester);
      final client = await pumpPaused(tester);
      await tapResume(tester);
      await tester.tapAt(const Offset(5, 5)); // barrier
      await tester.pumpAndSettle();
      expect(find.text('Resume imaging?'), findsNothing);
      expect(client.calls, isNot(contains('resume')));
    });
  });
  group('Run on a rig clock that could not be set (#1945)', () {
    Future<ProviderContainer> pump(WidgetTester tester) async {
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeClient()),
        sequenceRunStateProvider.overrideWith(() => _FakeRunNotifier(null)),
        polarAlignLiveProvider.overrideWith(() => _AlignedLiveNotifier()),
        timeSyncClockErrorProvider.overrideWith(
            (ref) async => const TimeSyncClockError(seconds: 120, slow: true)),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: SequencerToolbar())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pumpAndSettle();
      final run = tester.widget<ButtonStyleButton>(find.ancestor(
          of: find.text('Run'), matching: find.bySubtype<ButtonStyleButton>()));
      run.onPressed!();
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('Run asks first, saying by how much; Not now starts nothing',
        (tester) async {
      await wideSurface(tester);
      final container = await pump(tester);
      expect(find.textContaining('2 min slow'), findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      final fake = container.read(sequenceApiProvider) as _FakeClient;
      expect(fake.calls, isNot(contains('start')));
    });

    testWidgets('Start anyway starts the run', (tester) async {
      await wideSurface(tester);
      final container = await pump(tester);
      await tester.tap(find.text('Start anyway'));
      await tester.pumpAndSettle();
      final fake = container.read(sequenceApiProvider) as _FakeClient;
      expect(fake.calls, contains('start'));
    });
  });
}

/// Green-zone live view — satisfies the pre-flight gate.
class _AlignedLiveNotifier extends PolarAlignLiveNotifier {
  @override
  PolarAlignLive build() => const PolarAlignLive(
      phase: PolarAlignStates.stopped, zone: 'green', totalErrorArcmin: 0.5);
}
