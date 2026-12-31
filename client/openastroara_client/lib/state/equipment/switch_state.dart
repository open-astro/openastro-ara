import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/discovered_device.dart';
import '../../models/server.dart';
import '../../models/switch_device.dart';
import '../../models/ws_event_types.dart';
import '../../services/switch_api.dart';
import '../saved_server_state.dart';
import 'equipment_device_state.dart';
import 'equipment_discovery_provider.dart';
import '../settings/equipment_connection_state.dart';
import '../ws/ws_providers.dart';

/// Builds a [SwitchClient] for a server. Overridable in tests so a pure fake can
/// be injected (the default constructs a real Dio-backed [SwitchApi]).
final switchApiFactoryProvider = Provider<SwitchClient Function(AraServer)>(
  (ref) => SwitchApi.new,
);

/// The **active** server ([activeServerProvider], null when none saved), deduped by
/// AraServer value equality so a same-content re-emit of savedServers doesn't
/// re-trigger dependents. The single change-trigger [switchApiProvider] and
/// [SwitchActingNotifier] both key off — factored so the two selectors can't
/// drift: the §25.3 acting reset only works because it fires on exactly the
/// change that rebuilds the API (abandoning any in-flight action).
final _activeSwitchServerProvider = Provider<AraServer?>(
  (ref) => ref.watch(activeServerProvider),
);

/// [SwitchClient] bound to the **active** server ([activeServerProvider]), or `null`
/// when no server is saved.
final switchApiProvider = Provider<SwitchClient?>((ref) {
  // The value-deduped active-server watch also keeps a same-content re-emit
  // from rebuilding this and force-closing a Dio mid-request.
  final server = ref.watch(_activeSwitchServerProvider);
  if (server == null) return null;
  final api = ref.watch(switchApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// List of connected/known switches for the active server. Empty when no server
/// is saved or no switch is connected. Exposes connect/disconnect/setValue actions
/// that re-read the list after the daemon accepts the request (all are
/// 202-Accepted, so the follow-up read may still show `connecting`).
///
/// Read is **pull-on-demand**: the list refreshes on build (active-server change),
/// after an action, and on an explicit `refresh()` — there is no periodic timer, so
/// a daemon-side change NOT triggered here (another client connects a switch, a
/// switch drops) is invisible until the next read. Periodic/live (WS) refresh is a
/// later slice; the UI can call `refresh()` on a cadence if needed.
/// §25.3 — true while a switch action (connect / disconnect / port write) is in
/// flight. The daemon reports no per-port actuation state, so `SwitchDevice`
/// can't carry busy; this is the "derive it from an in-flight set-value op"
/// signal the top-bar chip watches to show amber during actuation. Set by
/// [SwitchListNotifier._act]'s try/finally.
class SwitchActingNotifier extends Notifier<bool> {
  @override
  bool build() {
    // Reset on an active-server change — the SAME shared trigger that rebuilds
    // [switchApiProvider]. This is load-bearing, not hygiene: an action abandoned
    // against the OLD server has its clear deliberately generation-guarded away in
    // _act's finally (so it can't stomp a newer action's signal) — without this
    // rebuild the chip would stick amber forever after a mid-action server switch.
    ref.watch(_activeSwitchServerProvider);
    return false;
  }

  void set(bool v) => state = v;
}

final switchActingProvider = NotifierProvider<SwitchActingNotifier, bool>(
  SwitchActingNotifier.new,
);

class SwitchListNotifier extends AsyncNotifier<List<SwitchDevice>> {
  // Serializes manual refresh() so rapid taps don't stack concurrent getAll()s;
  // the post-action refresh from connect/etc. passes a pinned client and always
  // proceeds (see refresh()).
  bool _refreshing = false;
  // True while a connect/disconnect/setValue is in flight — a second action is
  // dropped (re-entrancy guard) without touching the list's AsyncValue, so a
  // one-off action failure never wipes the loaded device list.
  bool _acting = false;
  // A §60.9 push that landed during a manual read, replayed when it ends — see
  // EquipmentDeviceNotifier._pushPending. Unlike that notifier, a push during an
  // action's re-read is not held: refresh() doesn't drop reads while _acting, so
  // it runs alongside and the _readIssue guard keeps the newer result.
  bool _pushPending = false;
  // Bumped on every build() (active-server change). A refresh captures the gen at
  // its start and only writes if it still matches, so an in-flight read can't land
  // stale data over a new server's result.
  int _generation = 0;

  // Latest-issued-read-wins guard shared by build() and refresh() — see
  // EquipmentDeviceNotifier._readIssue for the §60.9 race this closes.
  int _readIssue = 0;

  /// Reads in a row that failed. Nothing polls the list, so a failed read asks
  /// for the next one itself: soon while the list may still be right, slowly once
  /// it is old.
  int _missedReads = 0;
  Timer? _readAgain;

  /// A failed read of a list with switches in it changes nothing until
  /// [EquipmentDeviceNotifier.staleAfterFailures] of them did, as for every
  /// other device.
  void _missed(AsyncError<List<SwitchDevice>> error) {
    _missedReads++;
    final blip =
        _missedReads < EquipmentDeviceNotifier.staleAfterFailures &&
        state is AsyncData<List<SwitchDevice>> &&
        (state.value?.isNotEmpty ?? false);
    if (!blip) state = error;
    _readAgain = Timer(
      blip
          ? EquipmentDeviceNotifier.settleInterval
          : EquipmentDeviceNotifier.livePollInterval,
      refresh,
    );
  }

  @override
  Future<List<SwitchDevice>> build() async {
    _missedReads = 0;
    ref.onDispose(() => _readAgain?.cancel());
    // Reset BOTH in-flight guards on a server change: a stale _acting from an
    // action against the old server would otherwise lock out actions on the new
    // one until the abandoned (force-closed) Dio call unwinds.
    _refreshing = false;
    _acting = false;
    _pushPending = false;
    _generation++;
    // Discovery records are per server (a same-id switch on another server is
    // the same physical device, but the map must not grow across servers for
    // the app's lifetime) — the next Connect re-discovers once, then reuses.
    _knownDevices.clear();
    // §60.9 push — the Switch list has NO poll fallback (pull-on-demand only),
    // so this is the only way a daemon-side switch transition (another client
    // connecting one, a slot replacement, a drop) reaches an open panel without
    // a manual refresh. Only state_changed is watched — the aliases duplicate
    // the same transition.
    ref.listen(wsEventsProvider, (previous, next) {
      final event = next.asData?.value;
      if (event == null || event.type != WsEventTypes.equipmentStateChanged) return;
      final eventType = DiscoveredDevice.tryParseDeviceType(
        event.payloadAs(EquipmentStateChangedPayload.fromJson)?.deviceType,
      );
      if (eventType != EquipmentDeviceType.switchDevice) return;
      if (_refreshing) {
        _pushPending = true;
      } else {
        refresh();
      }
    });
    // What changed while the link was lost was pushed to nobody.
    ref.listen(serverLinkUpProvider, (was, up) {
      if (was == false && up) refresh();
    });
    final api = ref.watch(switchApiProvider);
    if (api == null) return const <SwitchDevice>[];
    final issue = ++_readIssue;
    final devices = await api.getAll();
    // The notifier may have been disposed during the await (server removed /
    // last listener gone) — don't touch state on a torn-down notifier.
    if (!ref.mounted) return devices;
    if (issue != _readIssue) {
      // A fresher WS-push refresh landed during this rebuild's read — keep it.
      if (state case AsyncData<List<SwitchDevice>>(:final value)) {
        return value;
      }
    }
    return devices;
  }

  // connect/disconnect/setValue run the 202-Accepted request then re-read the
  // list. They share a re-entrancy guard (one action at a time) and return whether
  // the call was PERFORMED: `false` means it was dropped (another action in flight,
  // or no active server) so the caller can distinguish "accepted" from "ignored".
  // A failure is RETHROWN rather than pushed into the list's state — for a
  // multi-device list a one-off failure (one port write) shouldn't wipe the view
  // of every other switch. The UI wraps each control to surface the error; the
  // list keeps showing the last-read devices. (List-READ failures still surface as
  // the provider's AsyncError, since a list we can't read can't be shown.)
  Future<bool> connect(DiscoveredDevice device) {
    _knownDevices[device.uniqueId] = device;
    return _act((api) => api.connect(device));
  }

  // Discovery records of the switches this client connected (Add switch) or
  // found through the fallback below, by unique id. The daemon's discovery is
  // an uncached ~2 s UDP broadcast, so on a daemon WITHOUT the per-switch route
  // the card's Connect would otherwise pay that broadcast every time — the
  // measured "camera reconnects instantly, the switch takes a second". In
  // memory only: an app restart pays one broadcast per switch, then not again.
  final Map<String, DiscoveredDevice> _knownDevices = {};

  Future<bool> disconnect(String deviceId) =>
      _act((api) => api.disconnect(deviceId));

  /// Remove a stuck (non-connected) switch from the server's known list and
  /// its remembered auto-connect entry. Returns whether the call was performed.
  Future<bool> remove(String deviceId) => _act((api) => api.remove(deviceId));

  /// Reconnect every switch the daemon remembers (no re-discovery). Throws a 404
  /// when nothing has been connected yet. Returns whether the call was performed.
  Future<bool> reconnectAll() => _act((api) => api.reconnect());

  /// Reconnect ONE known switch by id — the card's Connect. Tries the daemon's
  /// per-switch route first; on a 404 (a daemon older than this client that
  /// lacks the route, or one that no longer knows the id) it falls back to the
  /// device's discovery record — the one kept from an earlier connect, else a
  /// discovery broadcast — and connects it through the plain `/connect` every
  /// daemon has. Rethrows the 404 only when the
  /// device is not discoverable either (→ "use Add switch"). Returns whether
  /// the call was performed.
  Future<bool> reconnectDevice(String deviceId) => _act((api) async {
    try {
      await api.reconnectDevice(deviceId);
    } on DioException catch (e) {
      if (e.response?.statusCode != 404) rethrow;
      final device =
          _knownDevices[deviceId] ?? await _discoverSwitch(deviceId);
      if (device == null) rethrow;
      _knownDevices[deviceId] = device;
      await api.connect(device);
    }
  });

  /// Find the switch with [deviceId] via the daemon's discovery endpoint —
  /// the cached list, then one forced rescan ONLY when that list came back
  /// empty (a populated list that lacks the id is an answer, and each scan is
  /// a ~2 s broadcast spent inside the acting guard). Null when it isn't
  /// there or discovery itself fails (the caller then surfaces its 404).
  Future<DiscoveredDevice?> _discoverSwitch(String deviceId) async {
    final server = ref.read(_activeSwitchServerProvider);
    if (server == null) return null;
    final discovery = ref.read(equipmentDiscoveryApiFactoryProvider)(server);
    try {
      for (final force in const [false, true]) {
        final found = await discovery.discover(
          EquipmentDeviceType.switchDevice,
          forceRefresh: force,
        );
        for (final d in found) {
          if (d.uniqueId == deviceId) return d;
        }
        if (found.isNotEmpty) return null;
      }
      return null;
    } on DioException {
      return null;
    } finally {
      discovery.close();
    }
  }

  Future<bool> setValue({
    required String deviceId,
    required int portId,
    required double value,
  }) => _act(
    (api) => api.setValue(deviceId: deviceId, portId: portId, value: value),
  );

  // Run a 202-Accepted action then re-read the list against the SAME client (a
  // mid-action server switch must not redirect the follow-up read). A failed
  // action surfaces as an error state rather than a bare throw.
  // Returns true if the action ran, false if it was dropped (re-entrancy / no API).
  Future<bool> _act(Future<void> Function(SwitchClient api) action) async {
    if (_acting) return false; // another action in flight — dropped
    final api = ref.read(switchApiProvider);
    if (api == null) return false; // no active server — dropped
    _acting = true;
    // §25.3 — mirror the guard onto the chip's busy signal (blue while actuating).
    ref.read(switchActingProvider.notifier).set(true);
    final gen = _generation;
    try {
      // The action throws on failure — propagate to the caller (the list stays as
      // last read). On success, re-read against the SAME client (a mid-action
      // server switch must not redirect the follow-up read).
      await action(api);
      if (ref.mounted) await refresh(api);
      return true;
    } finally {
      // Clear the guard ONLY if no server change happened mid-action. If the server
      // switched (gen bumped), build() already reset _acting for the new generation
      // — and a fresh action there may have set it true again; an unconditional clear
      // here would wipe that newer action's guard, letting two control actions fly at
      // once against the new server.
      if (gen == _generation) {
        _acting = false;
        if (ref.mounted) ref.read(switchActingProvider.notifier).set(false);
      }
    }
  }

  /// Re-read the switch list. [client] pins the read to a specific [SwitchClient]
  /// (used by the actions so a mid-action server switch can't redirect the
  /// follow-up read); when omitted it reads the current active client.
  Future<void> refresh([SwitchClient? client]) async {
    if (!ref.mounted) return;
    final manual = client == null;
    if (manual) {
      if (_refreshing) return;
      _refreshing = true;
    }
    final gen = _generation;
    final issue = ++_readIssue;
    try {
      final api = client ?? ref.read(switchApiProvider);
      // Keep the prior data visible while reloading (don't flash blank).
      final next = await AsyncValue.guard<List<SwitchDevice>>(() async {
        if (api == null) return const <SwitchDevice>[];
        return api.getAll();
      });
      if (ref.mounted && gen == _generation && issue == _readIssue) {
        _readAgain?.cancel();
        if (next is AsyncError<List<SwitchDevice>>) {
          _missed(next);
        } else {
          _missedReads = 0;
          state = next;
        }
      }
    } finally {
      // Clear the manual-refresh flag ONLY when no rebuild happened mid-flight.
      // The guard is deliberate, NOT an unconditional reset: if the server changed
      // (gen bumped), build() already set _refreshing = false for the new
      // generation AND a fresh manual refresh may have set it true again — an
      // unconditional clear here would wipe that newer refresh's flag (a race).
      // Every generation bump comes from build(), which resets the flag, so this
      // stale branch can never strand _refreshing == true.
      if (manual && gen == _generation) {
        _refreshing = false;
        if (_pushPending && ref.mounted) {
          _pushPending = false;
          refresh();
        }
      }
    }
  }
}

final switchListProvider =
    AsyncNotifierProvider<SwitchListNotifier, List<SwitchDevice>>(
      SwitchListNotifier.new,
    );
