import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/cursor_page.dart';
import '../../models/fault_row.dart';
import '../../models/server.dart';
import '../../models/ws_event.dart';
import '../../models/ws_event_types.dart';
import '../../services/faults_api.dart';
import '../../widgets/status_indicator.dart';
import '../rig_read.dart';
import '../saved_server_state.dart';
import '../ws/ws_providers.dart';

/// Builds a [FaultsClient] for a server. Overridable in tests.
final faultsApiFactoryProvider =
    Provider<FaultsClient Function(AraServer)>((ref) => FaultsApi.new);

/// [FaultsClient] bound to the active server, or null when none is saved.
final faultsApiProvider = Provider.autoDispose<FaultsClient?>((ref) {
  final server =
      ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(faultsApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// One device's currently-standing fault, folded from the live
/// `equipment.fault` stream.
class ActiveFault {
  /// Lowercase server `DeviceType` token (`camera`, `telescope`, …).
  final String deviceType;
  final String? deviceName;

  /// Fault-kind wire token (`disconnected`, `tracking_lost`, `stall_timeout`,
  /// `value_mismatch`, `op_error`, `cooling_drift`).
  final String kind;
  final String? details;

  /// Event arrival time — drives the advisory TTL prune.
  final DateTime at;

  /// Chip overlay severity: [StatusLevel.error] for the recovery-tracked kinds
  /// (disconnected / tracking_lost — cleared by `recovered` or a reconnect),
  /// [StatusLevel.busy] (amber) for the advisory one-shot kinds (TTL-pruned).
  final StatusLevel level;

  const ActiveFault({
    required this.deviceType,
    required this.deviceName,
    required this.kind,
    required this.details,
    required this.at,
    required this.level,
  });
}

/// Fault-kind wire token → chip overlay severity. Recovery-tracked kinds run a
/// §42.3 episode and get a definite clear signal, so they hold red; everything
/// else (including an unknown future kind) is a one-shot advisory held amber
/// until the TTL prune. `degraded` is the exception: amber (the device still
/// answers, only its reads fail) but standing — see [isStandingFaultKind].
StatusLevel faultKindLevel(String kind) => switch (kind) {
      'disconnected' || 'tracking_lost' => StatusLevel.error,
      _ => StatusLevel.busy,
    };

/// Kinds with a definite clear signal (`recovered` / `released` / a fresh
/// connect): they are never TTL-pruned. `degraded` (a device whose essential
/// read keeps failing while its probe answers — the 2026-10-16 filter wheel)
/// is standing amber: it holds until the reads come back or a reconnect lands.
bool isStandingFaultKind(String kind) => switch (kind) {
      'disconnected' || 'tracking_lost' || 'degraded' => true,
      _ => false,
    };

/// The set of devices with a standing fault, keyed by the lowercase
/// `DeviceType` token. Reference identity (no value `==`) — change is
/// signalled by the accumulator returning a fresh snapshot, mirroring
/// `DiagnosticsSnapshot`.
class ActiveFaultsSnapshot {
  final Map<String, ActiveFault> byDeviceType;
  const ActiveFaultsSnapshot(
      {this.byDeviceType = const <String, ActiveFault>{}});

  /// Worst standing-fault severity across [deviceTypes], or null when none of
  /// them has a fault. A chip covering two wire tokens (FLAT =
  /// covercalibrator + flatdevice) passes both.
  StatusLevel? worstFor(Set<String> deviceTypes) {
    StatusLevel? worst;
    for (final type in deviceTypes) {
      final fault = byDeviceType[type];
      if (fault == null) continue;
      if (worst == null || statusLevelRank(fault.level) > statusLevelRank(worst)) {
        worst = fault.level;
      }
    }
    return worst;
  }
}

/// Severity ordering shared by the fault blend: error > busy > info >
/// connected > disconnected.
int statusLevelRank(StatusLevel level) => switch (level) {
      StatusLevel.error => 4,
      StatusLevel.busy => 3,
      StatusLevel.info || StatusLevel.changing || StatusLevel.waiting => 2,
      StatusLevel.connected || StatusLevel.active => 1,
      StatusLevel.disconnected => 0,
    };

/// Blends a chip's connection-derived dot with the device's standing-fault
/// overlay: worst-of, so a red fault shows through a green "connected" dot and
/// an advisory turns a healthy chip amber — but a fault can never make a chip
/// look HEALTHIER than its connection state. Pure → unit-testable.
StatusLevel blendFaultLevel(StatusLevel base, StatusLevel? fault) =>
    fault != null && statusLevelRank(fault) > statusLevelRank(base)
        ? fault
        : base;

/// Folds the live `equipment.fault` / `equipment.fault_action_taken` /
/// `equipment.connected` stream into the standing-fault set. Pure — no
/// Riverpod, no I/O, no wall clock (callers pass `now` into [prune]) — so the
/// reduction is unit-testable in isolation, mirroring `DiagnosticsAccumulator`.
class ActiveFaultsAccumulator {
  ActiveFaultsAccumulator({
    this.advisoryTtl = const Duration(minutes: 10),
    this.staleRedGuard = const Duration(hours: 24),
    this.maxDevices = 32,
  });

  /// How long a one-shot advisory fault (no clear signal exists for it) holds
  /// its chip amber before the periodic prune drops it.
  final Duration advisoryTtl;

  /// [seed] skips unresolved recovery-tracked history rows older than this:
  /// a `gave_up` fault the user fixed by hand stays unresolved in the server's
  /// fault log (no `recovered` ever fires), and seeding it days later would
  /// permanently redden a healthy chip with no clear signal in sight.
  final Duration staleRedGuard;

  /// Defence against a misbehaving server flooding fabricated device_type
  /// tokens — the real vocabulary is the 12 `DeviceType` values.
  final int maxDevices;

  final Map<String, ActiveFault> _active = <String, ActiveFault>{};
  // When a LIVE signal (recovered / reconnect) last cleared each device type.
  // [seed] skips a history row detected at-or-before that instant: a seed
  // response that was in flight when the clear arrived must not resurrect the
  // fault from stale history (the server resolves the row on `recovered`, but
  // the read raced it). Timestamp-scoped, not a permanent flag — a genuinely
  // NEWER fault (detected after the clear, e.g. while the socket was down)
  // still seeds (review finding on #797).
  final Map<String, DateTime> _clearedAt = <String, DateTime>{};

  // The last fault of each device that its worse standing one hid. It shows if
  // the rig's answer then ends that one ([resync]).
  final Map<String, ActiveFault> _hidden = <String, ActiveFault>{};

  void _recordClear(String deviceType, DateTime at) {
    _hidden.remove(deviceType);
    final prev = _clearedAt[deviceType];
    if (prev == null || at.isAfter(prev)) {
      _clearedAt[deviceType] = at;
    }
  }

  /// Fold one event and return the new snapshot, or `null` when the event was
  /// not one this accumulator folds or was a no-op — the null lets the caller
  /// skip a state write ([ActiveFaultsSnapshot] has reference identity).
  ActiveFaultsSnapshot? apply(WsEvent event) {
    final changed = switch (event.type) {
      WsEventTypes.equipmentFault => _applyFault(event),
      WsEventTypes.equipmentFaultActionTaken => _applyAction(event),
      WsEventTypes.equipmentConnected => _applyConnected(event),
      _ => false,
    };
    return changed ? snapshot : null;
  }

  ActiveFaultsSnapshot get snapshot => ActiveFaultsSnapshot(
      byDeviceType: Map<String, ActiveFault>.unmodifiable(_active));

  bool _applyFault(WsEvent event) {
    final p = event.payloadAs(EquipmentFaultPayload.fromJson);
    final deviceType = _string(p?.deviceType);
    final kind = _string(p?.kind);
    if (p == null || deviceType == null || kind == null) return false;
    final level = faultKindLevel(kind);
    final fault = ActiveFault(
      deviceType: deviceType,
      deviceName: _string(p.deviceName),
      kind: kind,
      details: _string(p.details),
      at: event.ts,
      level: level,
    );
    final existing = _active[deviceType];
    // Worst-standing wins: an advisory arriving while a recovery-tracked red
    // fault is mid-episode must not soften the chip — the red one still owns
    // the clear signal. Equal severity → the newer fault replaces (fresher
    // details + timestamp), EXCEPT that a standing entry is never swapped for
    // a one-shot of the same rank: a degraded wheel whose filter change then
    // fails with op_error must stay degraded, or the TTL prune would turn the
    // chip green ten minutes into the outage (review on #1384).
    if (existing != null && !_mayReplace(existing, kind, level)) {
      _hidden[deviceType] = fault;
      return false;
    }
    if (existing == null && _active.length >= maxDevices) {
      return false; // cap defence — unreachable under a conformant server
    }
    _active[deviceType] = fault;
    return true;
  }

  /// Whether an incoming fault of [kind] / [level] takes over a device's
  /// standing entry: a worse one always; an equal one only when the existing
  /// entry is not standing, or the incoming one is standing too.
  static bool _mayReplace(ActiveFault existing, String kind, StatusLevel level) {
    final existingRank = statusLevelRank(existing.level);
    final rank = statusLevelRank(level);
    if (rank > existingRank) return true;
    if (rank < existingRank) return false;
    return !isStandingFaultKind(existing.kind) || isStandingFaultKind(kind);
  }

  bool _applyAction(WsEvent event) {
    // `recovered` clears, and so does `released` (#1307: the user disconnected
    // the device mid-recovery; the server resolves the row, so a relaunch
    // would show no chip and the live view must agree). The in-flight actions
    // (sequence_paused, reconnecting) and the terminal `gave_up` all leave the
    // device faulted.
    final action = _string(event.payload['action']);
    if (action != 'recovered' && action != 'released') return false;
    final deviceType = _string(event.payload['device_type']);
    if (deviceType == null) return false;
    _recordClear(deviceType, event.ts);
    return _active.remove(deviceType) != null;
  }

  /// A fresh successful connect is the heal for a standing fault whose episode
  /// never recovered (manual user reconnect after the §42.3 ladder `gave_up`,
  /// or a degraded device the user reconnected). Advisory faults are left to their TTL —
  /// reconnecting a switch doesn't retract a port read-back mismatch.
  bool _applyConnected(WsEvent event) {
    final deviceType = _string(
        event.payloadAs(EquipmentConnectedPayload.fromJson)?.deviceType);
    if (deviceType == null) return false;
    _recordClear(deviceType, event.ts);
    final existing = _active[deviceType];
    if (existing == null || !isStandingFaultKind(existing.kind)) return false;
    _active.remove(deviceType);
    return true;
  }

  /// Fold unresolved history rows (`GET /api/v1/faults?unresolvedOnly=true`)
  /// into the standing set — the launch/reconnect resync the transition-edge
  /// WS events can't provide (each fault broadcasts exactly once, so a fault
  /// that fired while the client was closed is otherwise invisible until the next
  /// transition). Live state always wins: a seeded row never downgrades or
  /// replaces an equal-or-worse entry that live events already produced.
  /// Advisory rows older than [advisoryTtl] and recovery-tracked rows older
  /// than [staleRedGuard] are skipped. Returns the new snapshot, or null when
  /// nothing folded.
  ActiveFaultsSnapshot? seed(Iterable<FaultRow> rows, DateTime now) {
    var changed = false;
    for (final row in rows) {
      if (row.resolved) continue; // defence — the caller queries unresolvedOnly
      // Cleared-then-seeded race guard: skip only rows the clear supersedes;
      // a fault detected AFTER the clear is genuinely new and must seed.
      final clearedAt = _clearedAt[row.equipmentType];
      if (clearedAt != null && !row.detectedUtc.isAfter(clearedAt)) continue;
      final level = faultKindLevel(row.faultType);
      final age = now.difference(row.detectedUtc);
      if (age >
          (isStandingFaultKind(row.faultType) ? staleRedGuard : advisoryTtl)) {
        continue;
      }
      final existing = _active[row.equipmentType];
      // Live state wins on a tie, and a standing live entry wins over any
      // seeded one-shot of the same rank (the same rule as _applyFault).
      if (existing != null &&
          (statusLevelRank(existing.level) >= statusLevelRank(level) &&
              !(statusLevelRank(existing.level) == statusLevelRank(level) &&
                  !isStandingFaultKind(existing.kind) &&
                  isStandingFaultKind(row.faultType)))) {
        continue;
      }
      if (existing == null && _active.length >= maxDevices) continue;
      _active[row.equipmentType] = ActiveFault(
        deviceType: row.equipmentType,
        deviceName: row.equipmentName,
        kind: row.faultType,
        details: row.details,
        at: row.detectedUtc,
        level: level,
      );
      changed = true;
    }
    return changed ? snapshot : null;
  }

  /// Fold the rig's whole answer (#2502): a held fault that [page] no longer
  /// has was resolved while its event could not be heard, so it goes; the rest
  /// is [seed]ed. A fault in [live], by its device type and kind, came by an
  /// event that can be newer than the answer, so it does not go; a worse row
  /// still takes its place. A cut-off page says nothing of faults older than its last row.
  ActiveFaultsSnapshot? resync(
    CursorPage<FaultRow> page,
    DateTime now, {
    Set<Object> live = const {},
  }) {
    final rows = page.items;
    final open = {for (final r in rows) (r.equipmentType, r.faultType)};
    final oldest = page.hasMore && rows.isNotEmpty
        ? rows.last.detectedUtc
        : null;
    final held = {..._active};
    _active.removeWhere(
      (type, fault) =>
          !live.contains((type, fault.kind)) &&
          !open.contains((type, fault.kind)) &&
          (oldest == null || fault.at.isAfter(oldest)),
    );
    final gone = held.keys.where((type) => !_active.containsKey(type)).toList();
    for (final type in gone) {
      final hidden = _hidden.remove(type);
      if (hidden != null && live.contains((type, hidden.kind))) {
        _active[type] = hidden;
      }
    }
    return seed(rows, now) ?? (gone.isEmpty ? null : snapshot);
  }

  /// Drop advisory faults older than [advisoryTtl]. Standing kinds (red, and
  /// the amber `degraded`) wait for their clear signal. Returns the new
  /// snapshot when anything was dropped, else null. The notifier drives this
  /// on a periodic timer; `now` is a parameter so tests control the clock.
  ActiveFaultsSnapshot? prune(DateTime now) {
    final cutoff = now.subtract(advisoryTtl);
    final before = _active.length;
    _active.removeWhere((_, fault) =>
        !isStandingFaultKind(fault.kind) && fault.at.isBefore(cutoff));
    return _active.length == before ? null : snapshot;
  }

  static String? _string(dynamic value) =>
      value is String && value.isNotEmpty ? value : null;
}

/// Live standing-fault set for the active server, driven by the `equipment.*`
/// fault WS events. A fresh accumulator is built per active stream (a server
/// switch resets the set); when no server is saved the set is empty.
class ActiveFaultsNotifier extends Notifier<ActiveFaultsSnapshot> {
  /// Test seam — how often the advisory-TTL prune runs.
  static const pruneInterval = Duration(minutes: 1);

  RigRead<CursorPage<FaultRow>>? _fromRig;

  @override
  ActiveFaultsSnapshot build() {
    final stream = ref.watch(wsEventStreamProvider);
    if (stream == null) {
      _fromRig = null;
      return const ActiveFaultsSnapshot();
    }
    final acc = ActiveFaultsAccumulator();
    // Safe to assign state from the listener: wsEventsProvider delivers
    // asynchronously (next microtask), never synchronously inside this build().
    ref.listen(wsEventsProvider, (prev, next) {
      final event = next.asData?.value;
      if (event == null || !event.type.startsWith('equipment.')) return;
      // The end of a fault needs no note: [ActiveFaultsAccumulator.seed] knows it.
      if (!event.replayed && event.type == WsEventTypes.equipmentFault) {
        _fromRig?.heard((event.payload['device_type'], event.payload['kind']));
      }
      final folded = acc.apply(event);
      if (folded != null) state = folded;
    });
    // The fault WS events are transition-edge one-shots — a fault that fired
    // while the client was closed (or while the socket was down past the resume
    // window) never re-broadcasts, and neither does its end. The §42.5 fault
    // log tells both.
    final api = ref.watch(faultsApiProvider);
    _fromRig = api == null
        ? null
        : RigRead(
            ref,
            what: 'faults',
            ask: () => api.list(unresolvedOnly: true),
            show: (page, live) {
              final folded = acc.resync(page, DateTime.now(), live: live);
              if (folded != null) state = folded;
            },
          );
    // Advisory faults have no clear signal — age them out so a one-shot
    // mismatch from hours ago doesn't hold a chip amber all night.
    final timer = Timer.periodic(pruneInterval, (_) {
      final pruned = acc.prune(DateTime.now());
      if (pruned != null) state = pruned;
    });
    ref.onDispose(timer.cancel);
    return acc.snapshot;
  }

  /// Asks the rig again: the app comes back.
  Future<void> readFromRig() async => _fromRig?.again();
}

/// §42 standing faults for the active server. Intentionally **not**
/// autoDispose (mirrors `diagnosticsStateProvider`): the fault overlay must
/// keep folding while no fault-aware widget is mounted, so a chip lighting up
/// red is never contingent on which tab was open when the fault fired.
final activeFaultsProvider =
    NotifierProvider<ActiveFaultsNotifier, ActiveFaultsSnapshot>(
        ActiveFaultsNotifier.new);
