import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/discovered_device.dart';
import '../../models/equipment_device_status.dart';
import '../../models/ws_event.dart';
import '../../models/ws_event_types.dart';
import '../../services/equipment_device_api.dart';
import '../settings/equipment_connection_state.dart';
import '../sky_atlas/tonight_sky_state.dart' show clockProvider;
import '../ws/ws_providers.dart';
import 'awaited_answers.dart';
import 'missed_reads.dart';

/// Shared connect / disconnect / refresh / settle engine for the single-instance
/// equipment devices (everything except the multi-instance Switch). A subclass
/// binds it to one device type by supplying its API-client provider via
/// [watchClient] (build-time, subscribes) and [readClient] (action-time, doesn't).
///
/// State is the device's live status, or `null` when none is connected (the
/// daemon's status GET 404s). Connect/disconnect are 202-Accepted + background, so
/// the post-action read shows `connecting`; the engine then polls every
/// [settleInterval] until the device settles (connected / error / disconnected),
/// so a card reaches its real state without the user re-opening the panel. This is
/// the device-agnostic equivalent of the Switch list's poll, lifted to one place.
abstract class EquipmentDeviceNotifier<T extends EquipmentDeviceStatus>
    extends AsyncNotifier<T?> {
  /// Cadence of the mid-connect settle-poll. Matches the Switch panel's poll.
  static const Duration settleInterval = Duration(milliseconds: 1500);

  /// Upper bound on settle-poll ticks (~60 s at [settleInterval]). A device
  /// wedged in `connecting` — or a daemon that never settles it — must not keep
  /// the timer (and its network reads) alive for the whole session. After the cap
  /// the poll stops (a connected device drops to the liveness poll instead).
  static const int maxSettlePolls = 40;

  /// This device's settle-poll budget; [maxSettlePolls] unless a device's
  /// moves outlast it (a dome's shutter or a long turn).
  @protected
  int get settlePollCap => maxSettlePolls;

  /// Cadence of the background liveness poll that keeps a CONNECTED device's
  /// reading current (its state — e.g. a SafetyMonitor's is_safe, weather sensors —
  /// changes autonomously on the device, not just at connect). Slow by design; the
  /// daemon caches device reads, and §60.9 equipment WS events will eventually
  /// replace this poll with push.
  static const Duration livePollInterval = Duration(seconds: 15);

  // Fast, capped poll while a device is mid-connect (drives it to settlement).
  Timer? _settleTimer;
  int _settleTicks = 0;
  // The settle cap tripped on a connected device that is still busy: keep it on
  // the liveness poll until it goes idle, rather than re-arming a fresh budget.
  bool _busyCapSpent = false;
  // Slow, uncapped poll while a device is connected (keeps the live reading fresh).
  Timer? _liveTimer;
  // True while a manual (timer/user) refresh is in flight — a second is dropped so
  // a slow getStatus can't stack overlapping reads. Action-driven refreshes pass a
  // pinned client and bypass this guard (they must always re-read after the 202).
  bool _refreshing = false;
  // True while a connect/disconnect is in flight (re-entrancy guard).
  bool _acting = false;
  // A §60.9 push that landed while a read was in flight. refresh() drops reads
  // during another read, but that in-flight read may predate the transition the
  // push announces (the daemon pushes Connected, then pushes again once the
  // device's details are cached) — so the push is replayed when the read ends.
  bool _pushPending = false;
  // Bumped on every build() (active-server change). A refresh captures the gen at
  // its start and only writes if it still matches, so an in-flight read can't land
  // stale data over a new server's result.
  int _generation = 0;

  // Consecutive failed reads of a device that WAS connected. A momentary blip
  // (one or two lost polls) must not flip anything — the liveness poll keeps
  // retrying — but a real outage shouldn't hold the last "connected" green
  // forever. After [MissedReads.limit] it surfaces an error to the panels;
  // the next successful read restores the live status.
  final _missed = MissedReads();

  AwaitedAnswers get _awaited => ref.read(awaitedAnswersProvider.notifier);

  // Monotonic per-read issue number, shared by build() and refresh(). A read's
  // result applies only if it is still the LATEST issued read when it resolves:
  // a §60.9 WS-push refresh fired while build()'s own read was in flight would
  // otherwise land its fresher status first, then be clobbered when the pending
  // (staler, issued-before-the-transition) build read completes — the generation
  // guard can't catch that, both reads share the generation.
  int _readIssue = 0;

  /// A push came while a read was on its way: the state can be older than what
  /// the push told, and the next read follows at once.
  bool get readsAgain => _pushPending;

  // Done when the latest issued [refresh] is; null while none is out.
  Future<void>? _readOut;

  /// When the state was read from the rig, by this device's clock: a progress
  /// in it is that old. Null before the first read.
  DateTime? get readAt => _readAt;
  DateTime? _readAt;

  /// The API client bound to the **active** server, read with `ref.watch` so a
  /// server change rebuilds the notifier. Returns `null` when no server is active.
  EquipmentDeviceClient<T>? watchClient();

  /// The same client, read with `ref.read` (for actions / refresh — must not
  /// subscribe, or an action would re-trigger build()).
  EquipmentDeviceClient<T>? readClient();

  /// Which device the daemon's §60.9 `equipment.*` events must match for this
  /// notifier to react (the events carry the lowercase `device_type` token).
  EquipmentDeviceType get deviceType;

  /// Whether [event] says that this device has something new to read.
  @protected
  bool isPush(WsEvent event) =>
      event.type == WsEventTypes.equipmentStateChanged &&
      DiscoveredDevice.tryParseDeviceType(
            event.payloadAs(EquipmentStateChangedPayload.fromJson)?.deviceType,
          ) ==
          deviceType;

  /// The rig answered a read, maybe with the same as before: [state] is new.
  @protected
  void onRead() {}

  @override
  Future<T?> build() async {
    // Reset the in-flight guards on a server change: a stale guard from the old
    // server would otherwise lock out actions on the new one.
    _refreshing = false;
    _acting = false;
    _pushPending = false;
    _readOut = null;
    // Failures counted against the OLD server must not carry over: three
    // failures on server A plus one on server B would otherwise trip the
    // threshold on a device that has failed once on its current link.
    _missed.clear();
    _generation++;
    _busyCapSpent = false;
    _cancelAllPolls();
    // Tear down both timers when the notifier is disposed OR rebuilt. Riverpod
    // invokes and CLEARS onDispose callbacks on each rebuild before re-running
    // build(), so registering per-build cleans up the prior build's timers without
    // the callback list accumulating across server switches.
    ref.onDispose(_cancelAllPolls);
    // Scope the background liveness poll to when a panel is actually watching:
    // stop it when the last listener leaves (no point polling a device nobody is
    // viewing — overnight that'd be thousands of idle GETs), and on a listener's
    // return do an immediate fresh read which re-arms the poll if still connected.
    // Only the LIVE poll is paused on listener-loss; the settle-poll is left to run
    // (it's brief + capped, and under the default no-keepAlive lifecycle a fully
    // listener-less notifier is disposed — onDispose → _cancelAllPolls tears down
    // both timers). If this provider ever gains keepAlive, also cancel settle here.
    ref.onCancel(_cancelLive);
    ref.onResume(() {
      // Deferred: refresh() does a ref.read (readClient), which Riverpod
      // forbids synchronously inside a life-cycle callback.
      scheduleMicrotask(() {
        if (ref.mounted) refresh();
      });
    });
    // §60.9 push — an equipment.state_changed for THIS device type triggers an
    // immediate re-read instead of waiting out the next poll tick. Only the
    // state_changed event is watched (the connected/disconnected/failed aliases
    // duplicate the same transition and would double the refresh). The full
    // status still comes from REST — the event only says the state machine
    // moved — and both polls stay as fallback for daemons predating the events.
    ref.listen(wsEventsProvider, (previous, next) {
      final event = next.asData?.value;
      if (event != null && isPush(event)) _onPush();
    });
    // What changed while the link was lost was pushed to nobody (#1901: a restart
    // of the rig's computer, after which it connects its devices by itself).
    // A read that starts now: one under way is from before, or waits on a dead link.
    ref.listen(serverLinkUpProvider, (was, up) {
      if (was == false && up) unawaited(refresh(readClient()));
    });
    final api = watchClient();
    if (api == null) return null;
    final issue = ++_readIssue;
    final T? status;
    try {
      status = await api.getStatus();
    } catch (_) {
      // Riverpod tries again for half a minute: then this poll does.
      if (ref.mounted) _armLive();
      rethrow;
    }
    // The notifier may have been disposed during the await — don't arm a (briefly)
    // stale timer.
    if (!ref.mounted) return status;
    if (issue != _readIssue) {
      // A fresher read (a WS-push refresh racing this rebuild) already landed —
      // returning ours would silently revert the panel to a pre-transition
      // status until the next poll tick. Keep the fresher value.
      if (state case AsyncData<T?>(:final value)) {
        _syncPolls(value);
        return value;
      }
    }
    _readAt = ref.read(clockProvider)();
    if (issue == _readIssue) _awaited.answered(deviceType);
    _syncPolls(status);
    return status;
  }

  /// Connect the chosen device. Returns whether the call was PERFORMED — `false`
  /// means it was dropped (another action in flight, or no active server).
  Future<bool> connect(DiscoveredDevice device) =>
      _act((api) => api.connect(device), pollAfter: true);

  /// Disconnect the device. Returns whether the call was performed (see [connect]).
  Future<bool> disconnect() => _act((api) => api.disconnect());

  /// Reconnect the last-connected device of this type — the daemon remembers it,
  /// so no re-discovery is needed (§52.1, `POST /equipment/{type}/reconnect`).
  /// Throws a 404 when nothing has ever been connected for this type. Returns
  /// whether the call was performed (see [connect]).
  Future<bool> reconnect() =>
      _act((api) => api.command('reconnect'), pollAfter: true);

  /// Remove the retained (not-connected) device and its auto-connect entry —
  /// the card's Remove. The follow-up read then 404s → `null` ("no device").
  /// Throws a 409 while the device is connected. Returns whether the call was
  /// performed (see [connect]).
  Future<bool> forget() => _act((api) => api.forget());

  /// Run a device-specific control action (e.g. a focuser move, a filter change)
  /// through the same 202-accept + re-read + re-entrancy machinery as
  /// connect/disconnect. Subclasses expose typed wrappers over this. Returns
  /// whether it was performed (`false` if dropped by the re-entrancy guard).
  ///
  /// Leave [pollAfter] `false` for move-like commands: the post-202 re-read
  /// returns the device's busy sub-state (e.g. `isMoving`), and [isBusy] then
  /// drives the fast settle-poll to track it to rest. `pollAfter: true` is only
  /// for actions that begin a `connecting` transition (i.e. connect itself).
  @protected
  Future<bool> performAction(
    Future<void> Function(EquipmentDeviceClient<T> api) action, {
    bool pollAfter = false,
  }) => _act(action, pollAfter: pollAfter);

  // Run a 202-Accepted action then re-read against the SAME client (a mid-action
  // server switch must not redirect the follow-up read). A failed action is
  // RETHROWN to the caller (the UI surfaces it) rather than wiping the last-read
  // status. Returns true if performed, false if dropped (re-entrancy / no API).
  // [pollAfter] arms the settle-poll on success (connect expects a
  // connecting→connected transition) BEFORE the re-read, so a transient failure of
  // that first re-read can't leave the device un-polled — the poll reads it to
  // settlement on its own.
  Future<bool> _act(
    Future<void> Function(EquipmentDeviceClient<T> api) action, {
    bool pollAfter = false,
  }) async {
    if (_acting) return false;
    final api = readClient();
    if (api == null) return false;
    _acting = true;
    final gen = _generation;
    try {
      await action(api);
      if (ref.mounted) {
        if (pollAfter) {
          // A new command starts a new busy period: track it at the fast cadence.
          _busyCapSpent = false;
          _armSettle();
        }
        await refresh(api);
      }
      return true;
    } finally {
      // Clear the guard only if no server change happened mid-action — build()
      // already reset it for the new generation, and a fresh action there may have
      // set it true again; an unconditional clear would wipe that newer guard.
      if (gen == _generation) {
        _acting = false;
        _replayPendingPush();
      }
    }
  }

  void _onPush() {
    if (_refreshing || _acting) {
      _pushPending = true;
      return;
    }
    refresh();
  }

  // Re-read once for a push that arrived mid-read (see [_pushPending]). The flag
  // stays set while the other guard still holds (a manual read ending under an
  // action), since refresh() would drop the read; the action's finally replays it.
  void _replayPendingPush() {
    if (!_pushPending || !ref.mounted || _refreshing || _acting) return;
    _pushPending = false;
    refresh();
  }

  /// Read the device with a read that starts now, whatever else is out, and
  /// come back once the state shows it: [refresh] may be dropped for a read that
  /// was asked for before what the caller wants to see. An older read that ends
  /// later is dropped by its issue number; a later one takes this one's place.
  Future<void> refreshNow() async {
    await refresh(readClient());
    while (ref.mounted) {
      final later = _readOut;
      if (later == null) return;
      await later;
    }
  }

  /// Re-read the device status. [client] pins the read to a specific client (used
  /// by the actions so a mid-action server switch can't redirect it); when omitted
  /// it reads the current active client and is serialized by [_refreshing].
  Future<void> refresh([EquipmentDeviceClient<T>? client]) async {
    if (!ref.mounted) return;
    final manual = client == null;
    if (manual) {
      // Drop a manual (Retry / settle-poll) read while another read is in flight —
      // either a prior manual one (_refreshing) OR an action's pinned post-202
      // re-read (_acting, which uses the manual=false path and doesn't set
      // _refreshing). Avoids two concurrent getStatus()es where the slower, staler
      // response could land last within the same generation.
      if (_refreshing || _acting) return;
      _refreshing = true;
    }
    final gen = _generation;
    final issue = ++_readIssue;
    final done = Completer<void>();
    _readOut = done.future;
    try {
      final api = client ?? readClient();
      // AsyncValue.guard captures the read into data/error rather than throwing;
      // `state` isn't reassigned until it resolves, so the prior status stays
      // visible while the read is in flight (no blank flash).
      final next = await AsyncValue.guard<T?>(() async {
        if (api == null) return null;
        return api.getStatus();
      });
      if (ref.mounted && gen == _generation && issue == _readIssue) {
        if (next case AsyncData<T?>(:final value)) {
          _missed.clear();
          _readAt = ref.read(clockProvider)();
          state = next;
          _awaited.answered(deviceType);
          onRead();
          _syncPolls(value);
        } else if (next case AsyncError<T?>(:final error, :final stackTrace)) {
          // A real outage must not hold stale "connected" green forever: after
          // [MissedReads.limit] consecutive failed reads of a device that WAS
          // connected, surface an error (one good read restores the live
          // status).
          final last = state.value;
          final wasConnected = last != null &&
              last.connectionState == EquipmentConnectionState.connected;
          final awaited = _awaited.awaits(deviceType);
          _awaited.failed(deviceType, refresh);
          if (wasConnected || awaited) {
            // Nothing else polls a device that was not connected.
            if (!wasConnected) _armLive();
            if (_missed.missed(known: true)) {
              // The last status stays in the error's `value`, and is a minute
              // old: a screen takes a state from [LiveReading], which knows
              // that, and shows its read-failed treatment until a good read
              // lands.
              state = AsyncError<T?>(error, stackTrace);
            }
          } else {
            // Not connected as far as we know: nothing to keep up, but for a
            // device that never answered.
            _missed.clear();
            if (state.hasError) _armLive();
          }
          // Leave the poll armed — a transient error must keep retrying; the
          // counter only trips after the threshold above.
        }
      }
    } finally {
      if (issue == _readIssue) _readOut = null;
      done.complete();
      if (manual && gen == _generation) {
        _refreshing = false;
        _replayPendingPush();
      }
    }
  }

  // Pick the right poll for the current state: the fast settle-poll while
  // connecting, the slow liveness-poll while connected or waited for, neither otherwise. On a
  // refresh that fails to read, this isn't called (see refresh()) so a transient
  // error leaves the running timer in place rather than stranding the device.
  void _syncPolls(T? status) {
    if (status == null) {
      _cancelAllPolls();
      return;
    }
    // Fast-poll (settle cadence) while connecting OR while connected-but-busy (a
    // focuser moving, a dome slewing) so the panel tracks the device to rest; the
    // slow liveness-poll otherwise, also while the rig waits for it (the push that
    // ends the wait can be lost); nothing when disconnected/errored.
    final busy = status.isConnected && status.isBusy;
    if (!busy) _busyCapSpent = false;
    if (busy && _busyCapSpent) {
      _cancelSettle();
      _armLive();
    } else if (status.isConnecting || busy) {
      _cancelLive();
      _armSettle();
    } else if (status.isConnected || status.isWaiting) {
      _cancelSettle();
      _armLive();
    } else {
      _cancelAllPolls();
    }
  }

  // Start the bounded settle-poll if it isn't already running. Idempotent — a
  // no-op when a timer is already polling, so repeated arms keep the SAME timer +
  // tick budget rather than restarting (or stacking) it.
  void _armSettle() {
    if (_settleTimer != null) return;
    _settleTicks = 0;
    _settleTimer = Timer.periodic(settleInterval, (_) {
      if (!ref.mounted) {
        _cancelSettle();
        return;
      }
      // Skip WITHOUT spending a tick when a read is already in flight — either a
      // manual refresh (user hit Retry) or an action's post-202 re-read (_acting).
      // This keeps the budget honest AND avoids a second concurrent GET racing the
      // re-read that _armSettle() was started alongside.
      if (_refreshing || _acting) return;
      // Bound the poll so a device stuck in `connecting` can't keep firing reads
      // for the whole session (e.g. the network dropped after the connect 202).
      if (_settleTicks >= settlePollCap) {
        _cancelSettle();
        // A connected device still busy (an exposure past the cap) drops to the
        // liveness poll, so its reading can't freeze on "exposing".
        if (state.value?.isConnected ?? false) {
          _busyCapSpent = true;
          _armLive();
        }
        return;
      }
      _settleTicks++;
      refresh();
    });
  }

  // Start the liveness-poll if it isn't already running. Uncapped — it runs as
  // long as the device stays connected, keeping the reading current.
  void _armLive() {
    if (_liveTimer != null) return;
    _liveTimer = Timer.periodic(livePollInterval, (_) {
      if (!ref.mounted) {
        _cancelLive();
        return;
      }
      if (_refreshing || _acting) return; // a read is already in flight
      refresh();
    });
  }

  void _cancelSettle() {
    _settleTimer?.cancel();
    _settleTimer = null;
    _settleTicks = 0;
  }

  void _cancelLive() {
    _liveTimer?.cancel();
    _liveTimer = null;
  }

  void _cancelAllPolls() {
    _cancelSettle();
    _cancelLive();
  }
}
