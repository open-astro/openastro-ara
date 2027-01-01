import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/sequence_node.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/models/sequence/sequence_share_export.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/services/ws_event_stream.dart' show WsConnectionState;
import 'package:openastroara/state/rig_read.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

import '../../support/rig_errors.dart';

/// Fake whose `list()` returns a future the test completes by hand, so the
/// refresh-race ordering is fully controllable. Lifecycle ops are unused here.
class _FakeSeqClient implements SequenceClient {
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
  @override
  Future<SequenceDetail> setRunFields(String id, List<FieldChange> changes,
          {String? baseModifiedUtc}) =>
      throw UnimplementedError();

  @override
  Future<String> decideAutoFlats(String id,
          {required String choice, required bool remember}) =>
      throw UnimplementedError();
  @override
  Future<bool> deleteSequence(String id) => throw UnimplementedError();
  @override
  Future<SequenceValidationResult> validate(Map<String, dynamic> body) async =>
      const SequenceValidationResult(valid: true);
  final List<Completer<SequencePage>> calls = [];

  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) {
    final c = Completer<SequencePage>();
    calls.add(c);
    return c.future;
  }

  SequenceRunStateInfo? runState;
  // Per-id override (for cross-sequence races); falls back to [runState].
  Map<String, SequenceRunStateInfo?>? runStateById;
  // When set, getRunState awaits this gate so a test can hold the read in flight
  // (to exercise the "skip WS while loading" / stale-write paths).
  Completer<SequenceRunStateInfo?>? runStateGate;
  // When true, getRunState throws — to exercise the refresh-failure path.
  bool throwOnRead = false;
  int runReads = 0;
  Object readError = rigNoAnswer;
  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async {
    runReads++;
    if (throwOnRead) {
      throw readError;
    }
    // The gate only holds the read in flight; its completion value is unused.
    if (runStateGate != null) await runStateGate!.future;
    return runStateById != null ? runStateById![id] : runState;
  }
  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      SequenceDetail(id: id, name: id, body: const {});
  @override
  Future<SequenceDetail> updateSequence(String id,
          {String? name, String? description, Map<String, dynamic>? body}) async =>
      SequenceDetail(id: id, name: name ?? id, description: description, body: body ?? const {});
  @override
  Future<SequenceNode> getSequence(String id) async => SequenceNode(
      id: 'root', kind: SequenceNodeKind.root, displayName: 'fake');
  @override
  Future<String> start(String id) async => 'op';
  @override
  Future<String> pause(String id) async => 'op';
  @override
  Future<String> pauseAfterFrame(String id) async => 'op';
  @override
  Future<String> resumeAtCameraAngle(String id) =>
      throw UnimplementedError();
  @override
  Future<String> resume(String id,
          {bool recenter = true, bool refocus = false}) async => 'op';
  @override
  Future<String> skipTarget(String id) => throw UnimplementedError();
  @override
  Future<Map<String, List<int>>?> getPlanFrames(String id) async => null;
  @override
  Future<String> skipCurrent(String id) async => 'op';
  @override
  Future<String> abort(String id) async => 'op';
  @override
  Future<String> stop(String id) async => 'op';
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

class _NothingPicked extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => null;
}

SequenceListItem _item(String id) => SequenceListItem(id: id, name: id);

void main() {
  test('refresh() is last-issued-wins: a slow older response cannot overwrite a newer one',
      () async {
    final fake = _FakeSeqClient();
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(fake),
    ]);
    addTearDown(container.dispose);

    // Initial build() issues calls[0] synchronously; complete it FIRST, then
    // await the resulting data.
    final sub = container.listen(sequenceListProvider, (_, _) {});
    addTearDown(sub.close);
    expect(fake.calls.length, 1);
    fake.calls[0].complete(SequencePage(items: [_item('initial')]));
    await container.read(sequenceListProvider.future);

    final notifier = container.read(sequenceListProvider.notifier);

    // Two rapid refreshes: calls[1] (older) and calls[2] (newer) both in flight.
    final older = notifier.refresh();
    final newer = notifier.refresh();
    expect(fake.calls.length, 3);

    // Newer completes first, then the older (slower) one resolves afterwards.
    fake.calls[2].complete(SequencePage(items: [_item('newer')]));
    fake.calls[1].complete(SequencePage(items: [_item('older')]));
    await Future.wait([older, newer]);

    // The older response must NOT have clobbered the newer one.
    expect(container.read(sequenceListProvider).value, [_item('newer')]);
  });

  group('sequenceRunStateProvider adopts the active run', () {
    // Rig night 2026-10-18: a client relaunched mid-run showed an empty Run
    // tab because nothing was selected, so the paused run could not be
    // resumed or aborted from the client.
    ProviderContainer setup(_FakeSeqClient fake, {String? selectFirst}) {
      final controller = StreamController<WsEvent>.broadcast();
      addTearDown(controller.close);
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(fake),
        wsEventsProvider.overrideWith((ref) => controller.stream),
      ]);
      addTearDown(container.dispose);
      if (selectFirst != null) {
        container.read(selectedSequenceIdProvider.notifier).select(selectFirst);
      }
      final sub = container.listen(sequenceRunStateProvider, (_, _) {});
      addTearDown(sub.close);
      return container;
    }

    test('with nothing selected, the daemon\'s active run is selected and read',
        () async {
      final fake = _FakeSeqClient()
        ..runStateById = {
          'paused-run': const SequenceRunStateInfo(
              state: SequenceRunState.pausedAwaitingUser, runId: 'run-1'),
        };
      final container = setup(fake);
      await pumpEventQueue();
      fake.calls.single.complete(SequencePage(items: [
        const SequenceListItem(
            id: 'done', currentRunState: SequenceRunState.completed),
        const SequenceListItem(
            id: 'paused-run',
            currentRunState: SequenceRunState.pausedAwaitingUser),
        const SequenceListItem(id: 'idle'),
      ]));
      await pumpEventQueue();
      // The selection rebuilds the notifier; wait for the read keyed on it.
      await container.read(sequenceRunStateProvider.future);
      await pumpEventQueue();

      expect(container.read(selectedSequenceIdProvider), 'paused-run');
      expect(container.read(sequenceRunStateProvider).value?.state,
          SequenceRunState.pausedAwaitingUser);
    });

    test('a selection cleared after adoption is not adopted again', () async {
      // The editor clears the selection when it cannot load the body; adopting
      // the same run again would loop list, detail and run-state reads.
      final fake = _FakeSeqClient()
        ..runStateById = {
          'paused-run': const SequenceRunStateInfo(
              state: SequenceRunState.pausedAwaitingUser, runId: 'run-1'),
        };
      final container = setup(fake);
      await pumpEventQueue();
      fake.calls.single.complete(SequencePage(items: [
        const SequenceListItem(
            id: 'paused-run',
            currentRunState: SequenceRunState.pausedAwaitingUser),
      ]));
      await pumpEventQueue();
      await container.read(sequenceRunStateProvider.future);
      expect(container.read(selectedSequenceIdProvider), 'paused-run');

      container.read(selectedSequenceIdProvider.notifier).select(null);
      await pumpEventQueue();
      await container.read(sequenceRunStateProvider.future);
      await pumpEventQueue();

      expect(container.read(selectedSequenceIdProvider), isNull);
      expect(fake.calls, hasLength(1), reason: 'the list is not read again');
      expect(container.read(sequenceRunStateProvider).value, isNull);
    });

    test('a pick made while the list is still loading is not overridden',
        () async {
      final fake = _FakeSeqClient();
      final container = setup(fake);
      await pumpEventQueue();
      // The list read is in flight; the user picks a sequence meanwhile.
      container.read(selectedSequenceIdProvider.notifier).select('mine');
      await pumpEventQueue();
      fake.calls.single.complete(SequencePage(items: [
        const SequenceListItem(
            id: 'paused-run',
            currentRunState: SequenceRunState.pausedAwaitingUser),
      ]));
      await pumpEventQueue();
      await container.read(sequenceRunStateProvider.future);
      await pumpEventQueue();

      expect(container.read(selectedSequenceIdProvider), 'mine');
    });

    test('with nothing selected and no active run, nothing is selected',
        () async {
      final fake = _FakeSeqClient();
      final container = setup(fake);
      await pumpEventQueue();
      fake.calls.single.complete(SequencePage(items: [
        const SequenceListItem(
            id: 'done', currentRunState: SequenceRunState.completed),
      ]));
      await container.read(sequenceRunStateProvider.future);

      expect(container.read(selectedSequenceIdProvider), isNull);
      expect(container.read(sequenceRunStateProvider).value, isNull);
    });

    test('an explicit selection is never overridden by an active run',
        () async {
      final fake = _FakeSeqClient();
      final container = setup(fake, selectFirst: 'mine');
      await container.read(sequenceRunStateProvider.future);

      expect(fake.calls, isEmpty, reason: 'the list is not consulted');
      expect(container.read(selectedSequenceIdProvider), 'mine');
    });
  });

  group('sequenceRunStateProvider live WS updates', () {
    WsEvent event(String type, Map<String, dynamic> payload) =>
        WsEvent(type: type, ts: DateTime.utc(2026), seq: 1, payload: payload);

    Future<(ProviderContainer, StreamController<WsEvent>, _FakeSeqClient)> setup(
        String selectId,
        {bool awaitInitial = true,
        Completer<SequenceRunStateInfo?>? gate}) async {
      final controller = StreamController<WsEvent>.broadcast();
      addTearDown(controller.close);
      final fake = _FakeSeqClient()..runStateGate = gate;
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(fake),
        wsEventsProvider.overrideWith((ref) => controller.stream),
      ]);
      addTearDown(container.dispose);
      container.read(selectedSequenceIdProvider.notifier).select(selectId);
      final sub = container.listen(sequenceRunStateProvider, (_, _) {});
      addTearDown(sub.close);
      if (awaitInitial) {
        await container.read(sequenceRunStateProvider.future); // initial (null)
      }
      return (container, controller, fake);
    }

    test('a sequence.progress frame for the selected sequence updates run state',
        () async {
      final (container, controller, _) = await setup('seq-1');
      controller.add(event(SequenceWsEvents.progress, const {
        'sequence_id': 'seq-1',
        'run_id': 'run-9',
        'state': 'running',
        'current_instruction_index': 3,
        'instructions_completed': 12,
        'instructions_total': 60,
      }));
      await pumpEventQueue();

      final info = container.read(sequenceRunStateProvider).value;
      expect(info?.state, SequenceRunState.running);
      expect(info?.instructionsCompleted, 12);
      expect(info?.instructionsTotal, 60);
      expect(info?.currentInstructionIndex, 3);
    });

    test('a frame naming a different sequence is ignored', () async {
      final (container, controller, _) = await setup('seq-1');
      controller.add(event(SequenceWsEvents.progress, const {
        'sequence_id': 'other',
        'state': 'running',
        'instructions_completed': 7,
      }));
      await pumpEventQueue();

      expect(container.read(sequenceRunStateProvider).value, isNull);
    });

    test('a non-sequence event is ignored', () async {
      final (container, controller, _) = await setup('seq-1');
      controller.add(event('diagnostics.issue_detected', const {
        'sequence_id': 'seq-1',
        'state': 'running',
      }));
      await pumpEventQueue();

      expect(container.read(sequenceRunStateProvider).value, isNull);
    });

    test('a frame arriving while loading is skipped; tracking resumes once loaded',
        () async {
      // Hold the initial getRunState open so the provider stays loading.
      final gate = Completer<SequenceRunStateInfo?>();
      final (container, controller, _) =
          await setup('seq-1', awaitInitial: false, gate: gate);
      // First WS frame lands DURING loading — must be skipped (it would be
      // clobbered by the resolving build() future).
      controller.add(event(SequenceWsEvents.progress, const {
        'sequence_id': 'seq-1',
        'state': 'running',
        'instructions_completed': 5,
      }));
      await pumpEventQueue();
      expect(container.read(sequenceRunStateProvider).isLoading, isTrue);

      // Initial read resolves (no active run yet), THEN a fresh frame applies.
      gate.complete(null);
      await container.read(sequenceRunStateProvider.future);
      controller.add(event(SequenceWsEvents.progress, const {
        'sequence_id': 'seq-1',
        'state': 'running',
        'instructions_completed': 9,
        'instructions_total': 30,
      }));
      await pumpEventQueue();

      final info = container.read(sequenceRunStateProvider).value;
      expect(info?.state, SequenceRunState.running);
      expect(info?.instructionsCompleted, 9);
      expect(info?.instructionsTotal, 30);
    });

    test('a terminal frame re-reads to backfill REST-only fields', () async {
      final (container, controller, fake) = await setup('seq-1');
      // The retained terminal DTO the post-event refresh() will fetch — it
      // carries completedUtc + target name that the WS frame omits.
      fake.runState = SequenceRunStateInfo(
        sequenceId: 'seq-1',
        runId: 'run-9',
        state: SequenceRunState.completed,
        currentTargetName: 'M31',
        completedUtc: DateTime.utc(2026, 6, 18, 10),
        instructionsCompleted: 60,
        instructionsTotal: 60,
      );
      controller.add(event(SequenceWsEvents.complete, const {
        'sequence_id': 'seq-1',
        'state': 'completed',
        'instructions_completed': 60,
        'instructions_total': 60,
      }));
      await pumpEventQueue();

      final info = container.read(sequenceRunStateProvider).value;
      expect(info?.state, SequenceRunState.completed);
      // Backfilled by the one-shot refresh, not present on the WS frame.
      expect(info?.completedUtc, DateTime.utc(2026, 6, 18, 10));
      expect(info?.currentTargetName, 'M31');
    });

    test('a sequence.started frame backfills startedUtc via refresh', () async {
      final (container, controller, fake) = await setup('seq-1');
      // An externally-started run: the running DTO the post-event refresh fetches
      // carries startedUtc/target that the WS frame omits.
      fake.runState = SequenceRunStateInfo(
        sequenceId: 'seq-1',
        runId: 'run-9',
        state: SequenceRunState.running,
        currentTargetName: 'M31',
        startedUtc: DateTime.utc(2026, 6, 18, 9),
        instructionsTotal: 60,
      );
      controller.add(event(SequenceWsEvents.started, const {
        'sequence_id': 'seq-1',
        'state': 'running',
        'instructions_completed': 0,
        'instructions_total': 60,
      }));
      await pumpEventQueue();

      final info = container.read(sequenceRunStateProvider).value;
      expect(info?.state, SequenceRunState.running);
      expect(info?.startedUtc, DateTime.utc(2026, 6, 18, 9)); // backfilled
      expect(info?.currentTargetName, 'M31');
    });

    test('a refresh in flight does not write back after the selection changes',
        () async {
      final (container, controller, fake) = await setup('seq-1');
      // The refresh's read hangs; seq-1 would resolve to a terminal DTO, seq-2 to
      // a fresh (null) state.
      final terminal = SequenceRunStateInfo(
          sequenceId: 'seq-1', state: SequenceRunState.completed);
      fake
        ..runStateById = {'seq-1': terminal, 'seq-2': null}
        ..runStateGate = Completer<SequenceRunStateInfo?>();

      // Start a refresh for seq-1 (read hangs), then switch to seq-2.
      final pending = container.read(sequenceRunStateProvider.notifier).refresh();
      container.read(selectedSequenceIdProvider.notifier).select('seq-2');
      fake.runStateGate!.complete(null); // release both in-flight reads
      await pending;
      await pumpEventQueue();

      // seq-1's terminal state must NOT have landed on seq-2 (the guard dropped
      // the stale write); seq-2 shows its own (null) state.
      expect(container.read(sequenceRunStateProvider).value, isNull);
    });

    test('a refresh asked for after the page is gone does nothing (#2500)',
        () async {
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeSeqClient()),
      ]);
      addTearDown(container.dispose);
      final page = container.listen(sequenceRunStateProvider, (_, _) {});
      final notifier = container.read(sequenceRunStateProvider.notifier);
      page.close();
      await pumpEventQueue();
      await expectLater(notifier.refresh(), completes);
    });

    test('a refresh() failure does not freeze live WS tracking', () async {
      final (container, controller, fake) = await setup('seq-1');
      // A refresh fails (e.g. a network hiccup after pressing Pause). The last
      // good value is retained (error logged, not promoted to a value-less
      // AsyncError), so hasValue stays true and the WS guard keeps applying.
      fake.throwOnRead = true;
      await container.read(sequenceRunStateProvider.notifier).refresh();
      expect(container.read(sequenceRunStateProvider).hasValue, isTrue);

      // A subsequent WS frame must still apply (not be dropped by the guard).
      controller.add(event(SequenceWsEvents.progress, const {
        'sequence_id': 'seq-1',
        'state': 'running',
        'instructions_completed': 21,
        'instructions_total': 60,
      }));
      await pumpEventQueue();

      final info = container.read(sequenceRunStateProvider).value;
      expect(info?.state, SequenceRunState.running);
      expect(info?.instructionsCompleted, 21);
    });
  });

  test('a run the user has not picked counts as a plan at work, until it pauses',
      () async {
    final fake = _FakeSeqClient();
    final events = StreamController<WsEvent>.broadcast();
    addTearDown(events.close);
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(fake),
      wsEventsProvider.overrideWith((ref) => events.stream),
      sequenceRunStateProvider.overrideWith(_NothingPicked.new),
    ]);
    addTearDown(container.dispose);
    container.listen(planImagingProvider, (_, _) {});
    expect(container.read(planImagingProvider), isNull, reason: 'the rig has not said');

    fake.calls.single.complete(const SequencePage(items: [
      SequenceListItem(id: 'a', name: 'a', currentRunState: SequenceRunState.running),
      SequenceListItem(id: 'b', name: 'b', currentRunState: SequenceRunState.completed),
    ]));
    await pumpEventQueue();
    expect(container.read(planImagingProvider), isTrue, reason: 'it ran before this page opened');

    Future<void> say(String id, String state) async {
      events.add(WsEvent(
        type: 'sequence.progress',
        ts: DateTime.utc(2026),
        seq: 1,
        payload: {'sequence_id': id, 'state': state},
      ));
      await pumpEventQueue();
    }

    await say('a', 'paused');
    expect(container.read(planImagingProvider), isFalse);
    await say('b', 'running');
    expect(container.read(planImagingProvider), isTrue);
  });

  group('what runs on the rig, after the link was down', () {
    const runs = SequencePage(items: [
      SequenceListItem(id: 'a', name: 'a', currentRunState: SequenceRunState.running),
    ]);
    const gone = SequencePage(items: [
      SequenceListItem(id: 'a', name: 'a', currentRunState: SequenceRunState.completed),
    ]);
    for (final (what, before, after) in [
      ('a run that started meanwhile is known', gone, runs),
      ('a run that ended meanwhile is gone', runs, gone),
    ]) {
      test(what, () async {
        final fake = _FakeSeqClient();
        final link = StreamController<WsConnectionState>();
        addTearDown(link.close);
        final container = ProviderContainer(overrides: [
          sequenceApiProvider.overrideWithValue(fake),
          wsEventsProvider.overrideWith((ref) => const Stream.empty()),
          wsConnectionStateProvider.overrideWith((ref) => link.stream),
          sequenceRunStateProvider.overrideWith(_NothingPicked.new),
        ]);
        addTearDown(container.dispose);
        container.listen(planImagingProvider, (_, _) {});
        container.listen(planOnRigProvider, (_, _) {});
        link.add(WsConnectionState.connected);
        await pumpEventQueue();
        fake.calls.last.complete(before);
        await pumpEventQueue();
        expect(container.read(planImagingProvider), before == runs);

        link.add(WsConnectionState.reconnecting);
        await pumpEventQueue();
        expect(container.read(planImagingProvider), isNull, reason: 'no event can come');
        expect(container.read(planOnRigProvider), isNull);

        final asked = fake.calls.length;
        link.add(WsConnectionState.connected);
        await pumpEventQueue();
        expect(fake.calls, hasLength(asked + 1));
        expect(container.read(planImagingProvider), isNull);
        fake.calls.last.complete(after);
        await pumpEventQueue();
        expect(container.read(planImagingProvider), after == runs);
        expect(container.read(planOnRigProvider), after == runs);
      });
    }

    test('the open sequence is read again too', () async {
      final fake = _FakeSeqClient();
      final link = StreamController<WsConnectionState>();
      addTearDown(link.close);
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(fake),
        wsEventsProvider.overrideWith((ref) => const Stream.empty()),
        wsConnectionStateProvider.overrideWith((ref) => link.stream),
      ]);
      addTearDown(container.dispose);
      container.read(selectedSequenceIdProvider.notifier).select('a');
      fake.runState = const SequenceRunStateInfo(sequenceId: 'a', state: SequenceRunState.completed);
      container.listen(sequenceRunStateProvider, (_, _) {});
      link.add(WsConnectionState.connected);
      await pumpEventQueue();
      link.add(WsConnectionState.reconnecting);
      fake.runState = const SequenceRunStateInfo(sequenceId: 'a', state: SequenceRunState.running);
      link.add(WsConnectionState.connected);
      await pumpEventQueue();
      expect(container.read(sequenceRunStateProvider).value?.state, SequenceRunState.running);
    });
  });

  test('a rig that cannot list its runs is asked again until it does', () {
    fakeAsync((async) {
      final fake = _FakeSeqClient();
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(fake),
        wsEventsProvider.overrideWith((ref) => const Stream.empty()),
        wsConnectionStateProvider.overrideWith((ref) => const Stream.empty()),
        sequenceRunStateProvider.overrideWith(_NothingPicked.new),
      ]);
      addTearDown(container.dispose);
      container.listen(planImagingProvider, (_, _) {});
      async.flushMicrotasks();
      expect(container.read(planImagingProvider), isNull, reason: 'not said yet');
      fake.calls.single.completeError(StateError('no answer'));
      async.flushMicrotasks();
      expect(container.read(planImagingProvider), isNull, reason: 'it could not say');
      async.elapse(kRigRunsRetry);
      expect(fake.calls, hasLength(2));
      fake.calls.last.complete(const SequencePage(items: []));
      async.flushMicrotasks();
      expect(container.read(planImagingProvider), isFalse);
      async.elapse(kRigRunsRetry * 3);
      expect(fake.calls, hasLength(2), reason: 'answered: no more asking');
    });
  });

  group('a plan on the rig', () {
    Future<(ProviderContainer, _FakeSeqClient)> rig() async {
      final fake = _FakeSeqClient();
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(fake),
        wsEventsProvider.overrideWith((ref) => const Stream.empty()),
        sequenceRunStateProvider.overrideWith(_NothingPicked.new),
      ]);
      addTearDown(container.dispose);
      container.listen(planOnRigProvider, (_, _) {});
      await pumpEventQueue();
      return (container, fake);
    }

    test('is not known until the rig has listed its runs, then a paused one the user has not picked counts', () async {
      final (container, fake) = await rig();
      expect(container.read(planOnRigProvider), isNull);
      fake.calls.single.complete(const SequencePage(items: [
        SequenceListItem(id: 'a', name: 'a', currentRunState: SequenceRunState.paused),
      ]));
      await pumpEventQueue();
      expect(container.read(planOnRigProvider), isTrue);
    });

    test('is no when the rig lists none, and yes when it cannot be asked', () async {
      final (idle, idleRig) = await rig();
      idleRig.calls.single.complete(const SequencePage(items: [
        SequenceListItem(id: 'a', name: 'a', currentRunState: SequenceRunState.completed),
      ]));
      await pumpEventQueue();
      expect(idle.read(planOnRigProvider), isFalse);

      final (down, downRig) = await rig();
      downRig.calls.single.completeError(StateError('no answer'));
      await pumpEventQueue();
      expect(down.read(planOnRigProvider), isTrue, reason: 'the safe side: ask');
    });

    test('a rig that does not answer in time counts as running a plan', () {
      fakeAsync((async) {
        final container = ProviderContainer(overrides: [
          sequenceApiProvider.overrideWithValue(_FakeSeqClient()),
          wsEventsProvider.overrideWith((ref) => const Stream.empty()),
          sequenceRunStateProvider.overrideWith(_NothingPicked.new),
        ]);
        addTearDown(container.dispose);
        bool? answer;
        planRunsOnRig(container).then((a) => answer = a);
        async.elapse(const Duration(seconds: 2));
        expect(answer, isNull);
        async.elapse(const Duration(seconds: 2));
        expect(answer, isTrue);
      });
    });
  });

  group('coming back to the app (#2502)', () {
    late StreamController<WsEvent> events;
    void say(String state) => events.add(WsEvent(
        type: 'sequence.$state',
        ts: DateTime.now(),
        seq: 1,
        payload: {'sequence_id': 'a', 'run_id': 'r', 'state': state}));
    ProviderContainer rig(_FakeSeqClient fake) {
      events = StreamController<WsEvent>.broadcast();
      addTearDown(events.close);
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(fake),
        wsEventsProvider.overrideWith((ref) => events.stream),
        wsConnectionStateProvider.overrideWith((ref) => const Stream.empty()),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    test('an event that came during the read of the run stands over its answer', () async {
      final fake = _FakeSeqClient();
      final container = rig(fake);
      container.read(selectedSequenceIdProvider.notifier).select('a');
      final running = SequenceRunStateInfo(
          sequenceId: 'a', runId: 'r', state: SequenceRunState.running, startedUtc: DateTime.utc(2026));
      fake.runState = running;
      container.listen(sequenceRunStateProvider, (_, _) {});
      await pumpEventQueue();

      fake.runStateGate = Completer();
      final read = container.read(sequenceRunStateProvider.notifier).refresh();
      say('paused');
      await pumpEventQueue();
      fake.runStateGate!.complete(null);
      await read;
      final run = container.read(sequenceRunStateProvider).value!;
      expect(run.state, SequenceRunState.paused);
      expect(run.startedUtc, DateTime.utc(2026), reason: 'the answer still fills in the rest');
    });

    test('a new run that is first heard of by its progress is read for its start', () async {
      final fake = _FakeSeqClient();
      final container = rig(fake);
      container.read(selectedSequenceIdProvider.notifier).select('a');
      SequenceRunStateInfo run(String id, int day) => SequenceRunStateInfo(
          sequenceId: 'a', runId: id, state: SequenceRunState.running, startedUtc: DateTime.utc(2026, 1, day));
      fake.runState = run('before', 1);
      container.listen(sequenceRunStateProvider, (_, _) {});
      container.listen(rigRunProvider('a'), (_, _) {});
      await pumpEventQueue();
      fake.runState = run('r', 2);
      say('progress');
      await pumpEventQueue();
      expect(container.read(sequenceRunStateProvider).value!.startedUtc, DateTime.utc(2026, 1, 2));
      expect(container.read(rigRunProvider('a')).value!.startedUtc, DateTime.utc(2026, 1, 2));
    });

    test('a failed read of the run is tried again while the link is up', () => fakeAsync((time) {
      final fake = _FakeSeqClient();
      final link = StreamController<WsConnectionState>.broadcast();
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(fake),
        wsEventsProvider.overrideWith((ref) => const Stream.empty()),
        wsConnectionStateProvider.overrideWith((ref) => link.stream),
      ]);
      container.read(selectedSequenceIdProvider.notifier).select('a');
      fake.runState = const SequenceRunStateInfo(sequenceId: 'a', runId: 'r');
      container.listen(sequenceRunStateProvider, (_, _) {});
      link.add(WsConnectionState.connected);
      time.elapse(Duration.zero);
      void failARead() {
        fake.throwOnRead = true;
        unawaited(container.read(sequenceRunStateProvider.notifier).refresh());
        time.elapse(Duration.zero);
        fake.throwOnRead = false;
      }

      DateTime? started() => container.read(sequenceRunStateProvider).value!.startedUtc;
      SequenceRunStateInfo from(int year) => SequenceRunStateInfo(
          sequenceId: 'a', runId: 'r', startedUtc: DateTime.utc(year));
      failARead();
      fake.runState = from(2026);
      final asked = fake.runReads;
      time.elapse(kRigReadRetry - const Duration(milliseconds: 1));
      expect(fake.runReads, asked, reason: 'Riverpod asks no second time of its own');
      time.elapse(const Duration(milliseconds: 1));
      expect(fake.runReads, asked + 1);
      expect(started(), DateTime.utc(2026));

      fake.readError = rigAnswers(404);
      failARead();
      final refused = fake.runReads;
      time.elapse(kRigReadRetry * 2);
      expect(fake.runReads, refused, reason: 'a later try is refused too');
      fake.readError = rigNoAnswer;

      failARead();
      link.add(WsConnectionState.reconnecting);
      fake.runState = from(2027);
      time.elapse(kRigReadRetry * 2);
      expect(started(), DateTime.utc(2026), reason: 'no link: nobody to ask');

      link.add(WsConnectionState.connected);
      time.elapse(Duration.zero);
      failARead();
      container.dispose();
      expect(time.pendingTimers, isEmpty);
    }));

    test('an earlier read of the run that answers late never replaces a later one', () async {
      final fake = _FakeSeqClient();
      final container = rig(fake);
      container.read(selectedSequenceIdProvider.notifier).select('a');
      container.listen(sequenceRunStateProvider, (_, _) {});
      await pumpEventQueue();
      final notifier = container.read(sequenceRunStateProvider.notifier);
      final gate = fake.runStateGate = Completer();
      final early = notifier.refresh();
      fake
        ..runStateGate = null
        ..runState = const SequenceRunStateInfo(sequenceId: 'a', state: SequenceRunState.paused);
      await notifier.refresh();
      fake.runState = const SequenceRunStateInfo(sequenceId: 'a', state: SequenceRunState.running);
      gate.complete(null);
      await early;
      expect(container.read(sequenceRunStateProvider).value?.state, SequenceRunState.paused);
    });

    test('an app that lost no event keeps the runs while it asks, and an event stands over the list', () async {
      final fake = _FakeSeqClient();
      final container = rig(fake);
      container.listen(planImagingProvider, (_, _) {});
      container.listen(rigRunsProvider, (_, _) {});
      await pumpEventQueue();
      for (final call in fake.calls) {
        call.complete(const SequencePage(items: [
          SequenceListItem(id: 'b', name: 'b', currentRunState: SequenceRunState.completed),
        ]));
      }
      await pumpEventQueue();
      expect(container.read(planImagingProvider), isFalse);

      final read = container.read(rigRunsProvider.notifier).refresh(keep: true);
      expect(container.read(planImagingProvider), isFalse, reason: 'the arrows stay on');
      say('running');
      await pumpEventQueue();
      expect(container.read(planImagingProvider), isTrue);
      fake.calls.last.complete(const SequencePage(items: []));
      await read;
      expect(container.read(rigRunsProvider), {'a': SequenceRunState.running},
          reason: 'b is gone from the rig; a began after the list was made');

      unawaited(container.read(rigRunsProvider.notifier).refresh());
      expect(container.read(rigRunsProvider), isEmpty, reason: 'after a sleep nobody knows');
    });
  });
}
