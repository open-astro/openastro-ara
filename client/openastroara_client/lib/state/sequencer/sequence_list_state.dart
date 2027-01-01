import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/sequence/draft_sequence.dart';
import '../../models/sequence/sequence_summary.dart';
import '../../models/server.dart';
import '../../models/ws_event.dart';
import '../../services/refusal.dart';
import '../../services/sequence_api.dart';
import '../../services/ws_event_stream.dart' show WsConnectionState;
import '../rig_read.dart' show kRigReadRetry, rigCanAnswerLater;
import '../saved_server_state.dart';
import '../ws/ws_providers.dart';

/// §28.12 `sequence.*` WS event-type tokens the run-state notifier consumes to
/// track a run live (mirrors `WsEventCatalog` on the server). Routing is by the
/// shared `sequence.` prefix; the specific tokens are listed for reference.
abstract final class SequenceWsEvents {
  static const prefix = 'sequence.';
  static const started = 'sequence.started';
  static const progress = 'sequence.progress';
  static const paused = 'sequence.paused';
  static const resumed = 'sequence.resumed';
  static const aborted = 'sequence.aborted';
  static const stopped = 'sequence.stopped';
  static const complete = 'sequence.complete';
  static const failed = 'sequence.failed';
}

/// Builds a [SequenceClient] for a server. Overridable in tests.
final sequenceApiFactoryProvider =
    Provider<SequenceClient Function(AraServer)>((ref) => SequenceApi.new);

/// [SequenceClient] bound to the active server ([activeServerProvider]), or `null`
/// when no server is saved. autoDispose so the Dio client is released (and
/// re-created fresh) when the sequencer tab has no listeners. Closes the old
/// Dio on a server change.
final sequenceApiProvider = Provider.autoDispose<SequenceClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(sequenceApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// The active server's saved sequences (newest-first). `null` data means no
/// server is bound; an empty list means a connected server with no sequences yet.
class SequenceListNotifier extends AsyncNotifier<List<SequenceListItem>?> {
  // Bumped per refresh() call; only the most-recently-issued refresh writes
  // state, so two rapid refreshes can't let an older (slower) response overwrite
  // a newer one (last-issued-wins, not last-completed-wins).
  int _refreshGen = 0;

  @override
  Future<List<SequenceListItem>?> build() async {
    // Invalidate any in-flight refresh: Riverpod re-runs build() (e.g. on a
    // server change) on the SAME notifier instance, then sets fresh AsyncData.
    // Bumping the generation here means a refresh() awaiting the old (now-closed)
    // server loses the write race and can't clobber that fresh state.
    _refreshGen++;
    final api = ref.watch(sequenceApiProvider);
    if (api == null) return null;
    return loadSequencePages(api);
  }

  /// Re-read the list (after a create/delete, or a manual refresh). Surfaces
  /// transport errors as an AsyncError state rather than leaving stale data.
  /// Deliberately does NOT flip to AsyncLoading first — the current list stays
  /// visible during the round-trip (no flicker); a superseded concurrent refresh
  /// is dropped via [_refreshGen].
  Future<void> refresh() async {
    final gen = ++_refreshGen;
    final api = ref.read(sequenceApiProvider);
    final next = await AsyncValue.guard<List<SequenceListItem>?>(() async {
      if (api == null) return null;
      return loadSequencePages(api);
    });
    // Drop a stale write: a newer refresh was issued while this one was in flight.
    // Also guard against disposal during the await (autoDispose + tab switch):
    // writing `state` after the notifier is gone throws StateError.
    if (ref.mounted && gen == _refreshGen) state = next;
  }
}

/// Walks every page instead of showing the first one silently: a rig with
/// more sequences than the page limit used to lose the rest with only a
/// debug line. Bounded so a runaway cursor can't spin forever.
Future<List<SequenceListItem>> loadSequencePages(SequenceClient api) async {
  const maxPages = 20;
  final all = <SequenceListItem>[];
  String? cursor;
  for (var page = 0; page < maxPages; page++) {
    final result = await api.list(cursor: cursor);
    all.addAll(result.items);
    if (!result.hasMore || result.nextCursor == null) {
      return all;
    }
    cursor = result.nextCursor;
  }
  debugPrint('[sequencer] stopped after $maxPages pages of sequences '
      '(${all.length} loaded) — Ara kept returning a cursor.');
  return all;
}

final sequenceListProvider = AsyncNotifierProvider.autoDispose<
    SequenceListNotifier, List<SequenceListItem>?>(SequenceListNotifier.new);

/// The daemon's starting-point sequence templates for the "New" dialog. Null
/// when no server is connected (distinct from an empty list — a connected daemon
/// with no templates). autoDispose: only alive while the New dialog watches it.
final sequenceTemplatesProvider =
    FutureProvider.autoDispose<List<SequenceTemplate>?>((ref) async {
  final api = ref.watch(sequenceApiProvider);
  if (api == null) return null;
  return api.listTemplates();
});

/// Id of the sequence the user picked in the Load dialog (null = none loaded).
/// The tab's tree/run controls key off this. Riverpod 3.x removed
/// `StateProvider`, so this is a thin Notifier (matching [selectedNodeIdProvider]).
///
/// Clears itself when the active server changes or disconnects: an id from one
/// server must never stay live and drive `getSequence`/lifecycle calls against a
/// different one. We listen to the active-server selector (the keep-alive
/// `savedServersProvider`, NOT the autoDispose `sequenceApiProvider`) so this
/// keep-alive notifier doesn't pin an autoDispose provider open.
class SelectedSequenceIdNotifier extends Notifier<String?> {
  @override
  String? build() {
    ref.listen(
      activeServerProvider,
      (prev, next) {
        if (prev != next) state = null;
      },
    );
    return null;
  }

  void select(String? id) => state = id;

  /// #1185 — [error] as the refusal of a Start because another plan is not over,
  /// for its words. That plan is opened, so its Pause and Stop are on the
  /// screen. Null for any other failure, which opens nothing.
  Refusal? openPlanInTheWay(Object error) {
    final refusal = Refusal.anotherPlanOf(error);
    if (refusal?.runningPlanId case final id?) select(id);
    return refusal;
  }
}

final selectedSequenceIdProvider =
    NotifierProvider<SelectedSequenceIdNotifier, String?>(
        SelectedSequenceIdNotifier.new);

/// Live run state of the currently-selected sequence (null = nothing selected,
/// no server, or no active run for it). Rebuilds when the selection or server
/// changes; [refresh] re-reads after a lifecycle action (start/pause/abort).
class SequenceRunStateNotifier extends AsyncNotifier<SequenceRunStateInfo?> {
  // Adoption happens once per notifier and server: a selection cleared on
  // purpose (a delete, the editor giving up on a body it cannot load) must not
  // pull the same run straight back. The editor's load-failure path clears the
  // selection and shows a SnackBar; re-adopting there would loop list, detail
  // and run-state reads until the run ended. The provider is autoDispose, so a
  // torn-down notifier (nothing watched it during a tab switch) adopts once
  // more when it comes back: a single retry, never a loop. A server change
  // resets it, so switching to a rig that is mid-run adopts that rig's run.
  bool _adopted = false;
  SequenceClient? _adoptedFor;

  // What the rig told of the run while a refresh is on its way: newer than its
  // answer. One list per refresh, so an earlier one that answers late is known
  // by its own.
  List<WsEvent>? _since;
  Timer? _readAgain;

  Future<SequenceRunStateInfo?> _read() async {
    var id = ref.read(selectedSequenceIdProvider);
    final api = ref.read(sequenceApiProvider);
    if (api == null) return null;
    if (!identical(api, _adoptedFor)) {
      _adopted = false;
      _adoptedFor = api;
    }
    if (id == null && !_adopted) {
      _adopted = true;
      // Nothing picked yet (a fresh launch, or a relaunch while the daemon is
      // mid-run): adopt the daemon's active run instead of showing nothing.
      // Rig night 2026-10-18: the client was relaunched with a run paused
      // awaiting the user, the Run tab came up empty, and the only way to
      // Resume or Abort was the API over ssh while the unattended-shutdown
      // countdown ran. Selecting the run here rebuilds this notifier with the
      // id and loads it into the editor, exactly as a Load-dialog pick would.
      id = await _activeRunId();
      if (id == null || !ref.mounted) return null;
      // A pick made while the list was loading (the Load dialog, a new draft)
      // wins: an explicit selection is never overridden.
      if (ref.read(selectedSequenceIdProvider) != null) return null;
      // Selecting rebuilds this notifier with the id; that build does the read.
      ref.read(selectedSequenceIdProvider.notifier).select(id);
      return null;
    }
    // A local draft (§2 offline planning) has no daemon run state — never send
    // its client-side id to the run-state endpoint.
    if (id == null || isDraftSequenceId(id)) return null;
    return api.getRunState(id);
  }

  /// The id of the daemon sequence whose run is in progress, or null when none
  /// is (or the list could not be read — a transport failure here must not
  /// take the run state down with it). The daemon runs one sequence at a time;
  /// if the list ever names several, the most recently modified one wins.
  Future<String?> _activeRunId() async {
    List<SequenceListItem>? list;
    try {
      list = await ref.read(sequenceListProvider.future);
    } catch (e) {
      debugPrint('[sequencer] could not look for an active run: $e');
      return null;
    }
    SequenceListItem? active;
    for (final s in list ?? const <SequenceListItem>[]) {
      if (s.currentRunState?.isActive != true) continue;
      if (active == null ||
          (s.modifiedUtc ?? DateTime(0))
              .isAfter(active.modifiedUtc ?? DateTime(0))) {
        active = s;
      }
    }
    return active?.id;
  }

  @override
  Future<SequenceRunStateInfo?> build() {
    // watch (not read) so a selection/server change rebuilds the run state.
    final selectedId = ref.watch(selectedSequenceIdProvider);
    ref.watch(sequenceApiProvider);
    _since = null;
    ref.onDispose(() => _readAgain?.cancel());

    // Live updates: fold `sequence.*` WS frames for the selected sequence onto
    // the current run state so the toolbar/status line track a run in real time
    // (previously the state only refreshed on selection or a lifecycle action).
    ref.listen(wsEventsProvider, (prev, next) {
      final event = next.asData?.value;
      if (event != null) _applyWsEvent(event, selectedId);
    });
    // What happened while the link was down may never be replayed.
    ref.listen(wsConnectionStateProvider, (prev, next) {
      if (next.value != WsConnectionState.connected) _readAgain?.cancel();
      if (_cameUp(prev, next)) unawaited(refresh());
    });

    return _read();
  }

  /// Fold one WS frame into [state] when it's a `sequence.*` event for the
  /// selected sequence. Synchronous (called from a ref.listen callback while the
  /// notifier is alive), so writing `state` here is safe without a mounted guard.
  void _applyWsEvent(WsEvent event, String? selectedId) {
    if (selectedId == null) return;
    if (!event.type.startsWith(SequenceWsEvents.prefix)) return;
    // Require the frame to name the selected sequence. The daemon stamps
    // sequence_id on every sequence.* event, so a missing/non-String id is
    // treated as "not for us" and dropped — defensive against ever applying a
    // stray frame to the wrong sequence's displayed state.
    if (event.payload['sequence_id'] != selectedId) return;
    if (!event.replayed) _since?.add(event);
    // Apply only when settled on a value (AsyncData). This skips both the
    // initial in-flight read AND the AsyncLoading-with-previous-value window
    // when build() re-runs on a selection change — applying then could flash the
    // outgoing sequence's data. A refresh failure deliberately keeps the prior
    // AsyncData (see refresh()), so live tracking still survives a REST hiccup.
    if (state is! AsyncData) return;
    // Use whatever value we currently hold: a refresh failure leaves the prior
    // AsyncData in place (see refresh()), so this is the last good snapshot.
    final current = state.value ?? const SequenceRunStateInfo();
    final next = current.applyWsProgress(event.payload);
    state = AsyncData(next);
    // A start/terminal frame carries only the state flip; re-read once to
    // backfill the REST-only fields it omits — startedUtc + target name on
    // `started` (so an externally-started run shows them), completedUtc on a
    // terminal event. The daemon keeps active and (retained) terminal runs, so
    // getRunState returns the full DTO rather than null in both cases. A new
    // run whose `started` was missed is read as well (#2502).
    final runId = current.runId;
    if (_backfillsRestFields(event.type) ||
        runId.isNotEmpty && next.runId != runId) {
      unawaited(refresh());
    }
  }

  static bool _backfillsRestFields(String type) =>
      type == SequenceWsEvents.started ||
      type == SequenceWsEvents.complete ||
      type == SequenceWsEvents.failed ||
      type == SequenceWsEvents.stopped ||
      type == SequenceWsEvents.aborted;

  /// Re-read the run state (after a lifecycle transition). On failure the last
  /// good value is retained (the error is logged, not promoted to a value-less
  /// AsyncError) so `state.hasValue` stays true and the live WS stream keeps
  /// updating the status line instead of freezing on a transient REST hiccup.
  /// A real transport failure of the action itself is surfaced by the toolbar's
  /// own SnackBar, not here.
  ///
  /// The last refresh asked for is the one that counts, and an event that came
  /// while it was on its way stands over its answer (#2502).
  Future<void> refresh() async {
    // The page that asked is gone (a stop can answer after its tab closed).
    if (!ref.mounted) return;
    _readAgain?.cancel();
    final forId = ref.read(selectedSequenceIdProvider);
    final since = _since = <WsEvent>[];
    final next = await AsyncValue.guard(_read);
    // Guard against disposal during the await (autoDispose + tab switch): writing
    // `state` after the notifier is gone throws StateError.
    if (!ref.mounted) return;
    // Drop a stale write: the selection changed while this read was in flight
    // (the same notifier instance survives a selection change), so applying it
    // would flash the old sequence's state over the newly-selected one.
    if (ref.read(selectedSequenceIdProvider) != forId) return;
    if (!identical(since, _since)) return;
    _since = null;
    if (next.hasError) {
      // developer.log (not debugPrint) so the failure survives release builds —
      // it can be the only signal that e.g. completedUtc never reloaded.
      developer.log('run-state refresh failed',
          name: 'sequencer', error: next.error, stackTrace: next.stackTrace);
      if (ref.read(serverLinkUpProvider) && rigCanAnswerLater(next.error)) {
        _readAgain = Timer(kRigReadRetry, refresh);
      }
    } else if (since.isEmpty) {
      state = next;
    } else {
      state = AsyncData(
        since.fold<SequenceRunStateInfo>(
          next.value ?? const SequenceRunStateInfo(),
          (run, event) => run.applyWsProgress(event.payload),
        ),
      );
    }
  }
}

final sequenceRunStateProvider = AsyncNotifierProvider.autoDispose<
    SequenceRunStateNotifier, SequenceRunStateInfo?>(SequenceRunStateNotifier.new);

/// The event link is up, and was not before this.
bool _cameUp(
  AsyncValue<WsConnectionState>? prev,
  AsyncValue<WsConnectionState> next,
) =>
    next.value == WsConnectionState.connected &&
    prev?.value != null &&
    prev?.value != WsConnectionState.connected;

/// How long until a rig that could not list its runs is asked again.
const kRigRunsRetry = Duration(seconds: 5);

/// The run state of every sequence on the rig, by its id, whatever is picked:
/// [sequenceRunStateProvider] only knows the picked one, and a run goes on
/// while another sequence is open in the editor. Kept live by the `sequence.*`
/// events; read again when their link was down, or when a read failed.
/// autoDispose: it costs nothing while no page asks.
class RigRunsNotifier extends Notifier<Map<String, SequenceRunState>> {
  /// The rig's own list is in (true), cannot be read (false), or on its way.
  bool? get listed => _listed;
  bool? _listed;
  Timer? _retry;
  int _load = 0; // only the last one asked for may answer
  // What the rig told since the last read asked: newer than its answer.
  final _heard = <String, SequenceRunState>{};

  @override
  Map<String, SequenceRunState> build() {
    final api = ref.watch(sequenceApiProvider);
    _listed = api == null ? true : null;
    ref.onDispose(() => _retry?.cancel());
    ref.listen(wsConnectionStateProvider, (prev, next) {
      if (_cameUp(prev, next)) {
        unawaited(refresh());
      } else if (prev?.value == WsConnectionState.connected &&
          next.value != WsConnectionState.connected) {
        _forget(); // no event comes now, so nobody knows
      }
    });
    ref.listen(wsEventsProvider, (_, next) {
      final event = next.asData?.value;
      if (event == null || !event.type.startsWith(SequenceWsEvents.prefix)) {
        return;
      }
      final id = event.payload['sequence_id'];
      final run = SequenceRunState.fromWire(event.payload['state']);
      if (id is String && run != null) {
        _heard[id] = run;
        state = {...state, id: run};
      }
    });
    if (api != null) unawaited(_read(api));
    return const {};
  }

  void _forget() {
    if (ref.read(sequenceApiProvider) == null) return;
    _load++;
    _retry?.cancel();
    _listed = null;
    state = {};
  }

  /// Asks the rig again. What is known is forgotten first, unless [keep]: for
  /// an app that lost no event, as one whose window was only behind another.
  Future<void> refresh({bool keep = false}) async {
    final api = ref.read(sequenceApiProvider);
    if (api == null) return;
    if (!keep) _forget();
    await _read(api);
  }

  Future<void> _read(SequenceClient api) async {
    final load = ++_load;
    _retry?.cancel();
    _heard.clear();
    try {
      final items = await loadSequencePages(api);
      if (!ref.mounted || load != _load) return;
      _listed = true;
      // An event that came in meanwhile is newer than the list.
      state = {
        for (final s in items)
          s.id: ?s.currentRunState,
        ..._heard,
      };
    } catch (e) {
      debugPrint('[sequencer] could not read the runs on the rig: $e');
      if (!ref.mounted || load != _load) return;
      _listed = false;
      state = {...state}; // the same runs, so whoever asked hears of it
      _retry = Timer(kRigRunsRetry, () => _read(api));
    }
  }
}

final rigRunsProvider =
    NotifierProvider.autoDispose<RigRunsNotifier, Map<String, SequenceRunState>>(
      RigRunsNotifier.new,
    );

/// The whole run state of one sequence on the rig, picked or not, kept live by
/// the `sequence.*` events. [rigRunsProvider] has only the word.
class RigRunNotifier extends AsyncNotifier<SequenceRunStateInfo?> {
  RigRunNotifier(this.id);
  final String id;

  @override
  Future<SequenceRunStateInfo?> build() async {
    final api = ref.watch(sequenceApiProvider);
    ref.listen(wsConnectionStateProvider, (prev, next) {
      if (_cameUp(prev, next)) ref.invalidateSelf();
    });
    ref.listen(wsEventsProvider, (_, next) {
      final event = next.asData?.value;
      if (event == null ||
          !event.type.startsWith(SequenceWsEvents.prefix) ||
          event.payload['sequence_id'] != id) {
        return;
      }
      final known = state.value;
      if (known == null) return;
      final now = known.applyWsProgress(event.payload);
      state = AsyncData(now);
      // A new run: its start is read, no event has it.
      if (known.runId.isNotEmpty && now.runId != known.runId) {
        ref.invalidateSelf();
      }
    });
    return api?.getRunState(id);
  }
}

final rigRunProvider = AsyncNotifierProvider.autoDispose
    .family<RigRunNotifier, SequenceRunStateInfo?, String>(RigRunNotifier.new);

/// A plan is at work on the rig: one runs and is not paused. True for a run
/// the user has not picked too. Null while the rig has not said, or cannot:
/// the mount's arrows stay off then.
final planImagingProvider = Provider.autoDispose<bool?>((ref) {
  bool works(SequenceRunState? run) =>
      run != null && run.isActive && !run.isAnyPaused;
  final picked = ref.watch(sequenceRunStateProvider);
  final rig = ref.watch(rigRunsProvider);
  if (works(picked.value?.state)) return true;
  final id = picked.value?.sequenceId;
  if (rig.entries.any((r) => r.key != id && works(r.value))) return true;
  final listed = ref.read(rigRunsProvider.notifier).listed;
  return picked.hasValue && listed == true ? false : null;
});

/// A plan runs or is paused on the rig, picked by the user or not: what a move
/// of the gear asks about first (record 0013). Null until the rig has said; a
/// rig that cannot be asked counts as yes, the safe side.
final planOnRigProvider = Provider.autoDispose<bool?>((ref) {
  final picked = ref.watch(sequenceRunStateProvider);
  final rig = ref.watch(rigRunsProvider);
  if (picked.value?.state?.isActive ?? false) return true;
  final id = picked.value?.sequenceId;
  if (rig.entries.any((r) => r.key != id && r.value.isActive)) return true;
  final listed = ref.read(rigRunsProvider.notifier).listed;
  if ((picked.hasError && !picked.hasValue) || listed == false) return true;
  return picked.hasValue && listed != null ? false : null;
});

/// [planOnRigProvider], waited for: a tap that comes before the rig has said.
Future<bool> planRunsOnRig(ProviderContainer container) async {
  final said = Completer<bool>();
  final sub = container.listen(planOnRigProvider, (_, runs) {
    if (runs != null && !said.isCompleted) said.complete(runs);
  }, fireImmediately: true);
  try {
    return await said.future.timeout(planOnRigWait, onTimeout: () => true);
  } finally {
    sub.close();
  }
}

/// How long a tap waits for [planOnRigProvider] before it asks anyway.
const planOnRigWait = Duration(seconds: 3);

/// True while a sequence lifecycle command (start/pause/resume/abort) is
/// in-flight, so the toolbar can disable the controls and a rapid double-tap
/// can't fire two concurrent commands. Intentionally keep-alive (NOT autoDispose
/// like [sequenceRunStateProvider]): the busy flag must survive the brief windows
/// where the run-state notifier rebuilds; the autoDispose run-state provider
/// instead guards its post-await writes with `ref.mounted` in [refresh].
class SequenceCommandBusyNotifier extends Notifier<bool> {
  @override
  bool build() => false;
  void setBusy(bool value) => state = value;
}

final sequenceCommandBusyProvider =
    NotifierProvider<SequenceCommandBusyNotifier, bool>(
        SequenceCommandBusyNotifier.new);
