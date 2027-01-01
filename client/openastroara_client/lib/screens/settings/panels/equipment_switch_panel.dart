import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/switch_device.dart';
import '../../../services/equipment_device_api.dart'
    show isNotFoundEquipmentError;
import '../../../state/equipment/awaited_answers.dart';
import '../../../state/equipment/live_reading.dart';
import '../../../state/equipment/switch_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../state/ws/ws_providers.dart';
import '../../../theme/ara_colors.dart';
import '../../../util/friendly_error.dart';
import '../../../l10n/l10n.dart';
import '../../../widgets/equipment/device_driver_rows.dart';
import '../../../widgets/equipment/alpaca_chooser_dialog.dart';
import '../../../widgets/equipment/equipment_state_chip.dart'
    show EquipmentWaitingNote;
import '../../../widgets/equipment/kept_device_part.dart';
import '../../../widgets/equipment/switch_device_body.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../../widgets/adaptive_controls.dart';

/// §6 Switch panel. Unlike the single-instance device panels, several ASCOM
/// Switch devices can be connected at once (each addressed by its Alpaca device
/// number), so this lists every connected switch with its ports + an "Add
/// switch" action, instead of the one-device `AlpacaDeviceRow`.
class EquipmentSwitchPanel extends ConsumerStatefulWidget {
  const EquipmentSwitchPanel({super.key});

  @override
  ConsumerState<EquipmentSwitchPanel> createState() =>
      _EquipmentSwitchPanelState();
}

class _EquipmentSwitchPanelState extends ConsumerState<EquipmentSwitchPanel> {
  // The daemon's connect is 202-accepted + background, so a freshly-added switch
  // first reads back as `connecting`. The provider is pull-on-demand (no periodic
  // refresh), so without this the card would stay stuck on "Connecting" until the
  // user re-opened the panel. While ANY switch is mid-connect, re-read so the card
  // settles to its real state; the tick is a no-op (no network) when nothing is
  // connecting, and stops when the panel is disposed.
  Timer? _settlePoll;

  /// Ticks spent waiting for a connected switch to report its ports. Bounded so
  /// a device that genuinely exposes none doesn't poll for the panel's lifetime.
  int _portWaitTicks = 0;
  static const _maxPortWaitTicks = 8; // ~12 s at the 1.5 s tick

  /// Free-running tick count, used to pace the telemetry re-read.
  int _tick = 0;

  /// Re-read every other tick (~3 s) while a connected switch exposes read-only
  /// telemetry. A power box's voltage/current/temperature/humidity are live
  /// values the user watches change; the list is otherwise read every 15 s and
  /// the daemon's `equipment.state_changed` events are not a dependable clock
  /// for them (they stop while the device sits idle), so the strip would freeze
  /// on whatever it read when the panel opened.
  static const _telemetryEveryNTicks = 2;

  @override
  void initState() {
    super.initState();
    _settlePoll = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      final list = ref.read(switchListProvider).value;
      if (list == null) return;
      final anyConnecting = list.any(
        (d) => d.connectionState == SwitchConnectionState.connecting,
      );
      // The daemon reports `connected` as soon as the Alpaca link opens, which
      // is BEFORE it has enumerated the device's ports — so a card can settle
      // to connected-with-zero-ports. Without this it would sit on "No ports reported
      // by this switch" until the slow poll.
      final awaitingPorts = list.any((d) => d.isConnected && d.ports.isEmpty);
      // Reset the budget whenever nothing is waiting, so a LATER gap (a
      // transient empty read on an already-settled device) gets its own full
      // budget instead of inheriting a spent one.
      if (anyConnecting || !awaitingPorts) _portWaitTicks = 0;
      final keepWaiting = awaitingPorts && _portWaitTicks < _maxPortWaitTicks;
      if (!anyConnecting && keepWaiting) _portWaitTicks++;
      // Keep the Readings strip live for as long as the panel is on screen.
      final hasTelemetry = list.any(
        (d) => d.isConnected && d.ports.any((p) => !p.canWrite),
      );
      _tick++;
      final telemetryDue =
          hasTelemetry && _tick % _telemetryEveryNTicks == 0;
      if (anyConnecting || keepWaiting || telemetryDue) {
        ref.read(switchListProvider.notifier).refresh();
      }
    });
  }

  @override
  void dispose() {
    _settlePoll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final read = ref.watch(switchListProvider);
    // The app came back and the rig has not answered since (#2502).
    final awaited = ref.watch(
      awaitedAnswersProvider.select((a) => a.containsKey(switchListProvider)),
    );
    final serverUp = ref.watch(serverLinkUpProvider);
    final old = oldReading(linkUp: serverUp, readFailed: read.hasError, waiting: awaited);
    final unread = old == OldReading.unread && read is AsyncData;
    Widget kept(Widget part, {Key? key}) => KeptDevicePart(
      key: key,
      awaited: unread,
      over: const SizedBox.shrink(),
      child: part,
    );
    // Only offer Reconnect while no switch is currently connected/connecting —
    // reconnectAll re-dispatches every remembered switch, and re-connecting one
    // that's live can tear it down if Ara's remembered UniqueId differs
    // from the live connection (e.g. its Alpaca host IP changed). An empty list
    // (every() is true) still offers it — that's the post-power-cycle case.
    final canReconnect =
        serverUp &&
        read.maybeWhen(
          data: (list) => list.every(
            (d) =>
                d.connectionState != SwitchConnectionState.connected &&
                d.connectionState != SwitchConnectionState.connecting,
          ),
          orElse: () => false,
        );
    final page = ListView(
      padding: const EdgeInsets.all(24),
      children: [
        // On a small phone or with large text the buttons go under the title.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SettingsSectionHeader(l10n.switchesTitle),
            Wrap(
              children: [
                // Reconnect every switch the daemon remembers (e.g. after a gear
                // power-cycle) without re-discovering each one.
                if (canReconnect)
                  kept(
                    TextButton.icon(
                      onPressed: () => _reconnectAll(context),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(l10n.shellReconnect),
                    ),
                  ),
                TextButton.icon(
                  onPressed: () => _addSwitch(context),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(l10n.wizardEquipmentAddSwitch),
                ),
              ],
            ),
          ],
        ),
        AutoConnectRow(EquipmentDeviceType.switchDevice),
        const SizedBox(height: 4),
        // Stale-guard: with the server link down the switch list is stale and
        // nothing can be reconnected — show a clear offline state.
        if (!serverUp)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const Icon(Icons.cloud_off, color: AraColors.textSecondary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.switchesOffline,
                    style: const TextStyle(color: AraColors.textSecondary),
                  ),
                ),
              ],
            ),
          )
        else
          ...switch (read) {
            // The list keeps up through a missed poll; an error means that it
            // is old, and an old card would show a state (#2502).
            AsyncValue(failure: final error?) => [
              _MessageRow(
                icon: Icons.error_outline,
                color: AraColors.accentError,
                text: l10n.switchesUnread(_msg(l10n, error)),
                onRetry: () => ref.read(switchListProvider.notifier).refresh(),
              ),
            ],
            // Not the cards of the rig before, while a new one is read.
            AsyncData(:final value) => [
              if (value.isEmpty)
                kept(const _EmptyState())
              else
                for (final d in value)
                  kept(_SwitchCard(device: d), key: ValueKey(d.deviceId)),
            ],
            _ => const [
              Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: AdaptiveProgressIndicator()),
              ),
            ],
          },
      ],
    );
    return Stack(
      children: [
        page,
        // In the middle of what is seen: a card can be longer than the screen.
        if (unread)
          const Positioned.fill(
            child: IgnorePointer(child: DeviceReadingWheel()),
          ),
      ],
    );
  }

  Future<void> _reconnectAll(BuildContext context) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final performed = await ref
          .read(switchListProvider.notifier)
          .reconnectAll();
      if (!performed) {
        // Re-entrancy guard fired (a port write/connect is still in flight) —
        // tell the user instead of swallowing the tap.
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.equipmentBusy)),
        );
      }
    } catch (e) {
      final text = isNotFoundEquipmentError(e)
          ? l10n.switchesNonePrevious
          : '${l10n.errorCouldnt(l10n.switchesActionReconnect)}: ${_msg(l10n, e)}';
      messenger.showSnackBar(
        SnackBar(content: Text(text), backgroundColor: AraColors.accentError),
      );
    }
  }

  Future<void> _addSwitch(BuildContext context) {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    return showAlpacaChooserDialog(
      context,
      EquipmentDeviceType.switchDevice,
      deviceTypeLabel: l10n.equipmentTypeWord('switchDevice'),
      // Multi-instance: connect the pick (adding to the list) rather than the
      // default single-selection write. Fire-and-forget by design — the chooser
      // closes on pick; a concurrent second connect (re-opening the chooser before
      // this one finishes) is dropped by the notifier's _acting re-entrancy guard,
      // and the server dedups a same-device reconnect anyway.
      onPick: (device) async {
        try {
          await ref.read(switchListProvider.notifier).connect(device);
        } catch (e) {
          messenger.showSnackBar(
            SnackBar(
              content: Text('${l10n.errorCouldnt(l10n.switchesActionConnectOne(device.name))}: ${_msg(l10n, e)}'),
              backgroundColor: AraColors.accentError,
            ),
          );
        }
      },
    );
  }
}

/// One connected (or known) switch device: header (name + state +
/// connect/disconnect) and its ports.
class _SwitchCard extends ConsumerWidget {
  final SwitchDevice device;
  const _SwitchCard({required this.device});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final title = device.name.isEmpty
        ? l10n.switchUnnamed(device.alpacaDeviceNumber)
        : device.name;
    final live =
        device.connectionState == SwitchConnectionState.connected ||
        device.connectionState == SwitchConnectionState.connecting;
    return Card(
      color: AraColors.bgPanel,
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                _StateChip(state: device.connectionState),
                // Disconnect while live (connected or mid-connect), Connect
                // otherwise. A card used to offer only Disconnect whatever its
                // state, so once a switch was disconnected the only ways back
                // were the header Reconnect (shown only when EVERY switch is
                // down) or re-picking the device via Add switch.
                if (live)
                  IconButton(
                    tooltip: l10n.shellDisconnect,
                    icon: const Icon(Icons.link_off, size: 18),
                    onPressed: () => _disconnect(context, ref),
                  )
                else
                  IconButton(
                    tooltip: l10n.shellConnect,
                    icon: const Icon(Icons.link, size: 18),
                    onPressed: () => _connect(context, ref),
                  ),
                // The stuck-device escape hatch: a dead/duplicate switch stays
                // listed until removed. Only while NOT live — the same gate as
                // Disconnect/Connect above: the server refuses removal of a
                // connected OR connecting switch (disconnect first), so a
                // mid-connect card must not offer a Remove that 409s (#1127).
                if (device.isWaiting)
                  IconButton(
                    tooltip: context.l10n.equipmentStopWaiting,
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => _disconnect(context, ref),
                  )
                else if (!live)
                  IconButton(
                    tooltip: l10n.switchRemoveTip,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: () => _remove(context, ref),
                  ),
              ],
            ),
            Text(
              l10n.switchNumber(device.alpacaDeviceNumber),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
            ),
            const Divider(height: 20, color: AraColors.border),
            if (device.isConnected && device.ports.isNotEmpty)
              SwitchDeviceBody(
                device: device,
                onWrite: (port, value) => _write(context, ref, port, value),
              )
            else if (device.isWaiting)
              const EquipmentWaitingNote(EquipmentDeviceType.switchDevice)
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  device.isConnected
                      ? l10n.switchNoPorts
                      : l10n.switchPortsLater,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AraColors.textSecondary,
                  ),
                ),
              ),
            if (device.isConnected)
              DeviceDriverRows(
                type: 'switch/${Uri.encodeComponent(device.deviceId)}',
                device: device.deviceId,
              ),
          ],
        ),
      ),
    );
  }

  /// Writes one port. Presentation lives in [SwitchDeviceBody]; error
  /// reporting stays here (the daemon's fan-off refusal arrives as a 409 whose
  /// reason is shown verbatim, #1065).
  ///
  /// Returns whether the write actually committed. Every failure path reports
  /// itself to the user AND answers false, so an optimistic control can snap
  /// back rather than display a value the hardware never took.
  Future<bool> _write(
    BuildContext context,
    WidgetRef ref,
    SwitchPort port,
    double value,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    // §25.5.6 / #1065 — the fan-off interlock (no stopping the Thermal-Switch
    // Fan while the TEC is or may be cooling) lives in the DAEMON; a refused
    // write comes back as a 409 whose reason the catch below shows verbatim.
    try {
      // false = the notifier's re-entrancy guard dropped it because another
      // change was still in flight. The grouped layout puts a slider and its
      // mode picker in one card, so that is easy to hit by accident — say so
      // instead of letting the control silently snap back.
      final performed = await ref
          .read(switchListProvider.notifier)
          .setValue(
            deviceId: device.deviceId,
            portId: port.id,
            value: value,
          );
      if (!performed) {
        // _act returns false both for the re-entrancy guard and for "no active
        // server", so word this for either — claiming another change is in
        // flight would be wrong in the second case.
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.switchNotSent)),
        );
      }
      return performed;
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('${l10n.errorCouldnt(l10n.switchActionSet(port.label))}: ${_msg(l10n, e)}'),
          backgroundColor: AraColors.accentError,
        ),
      );
      return false;
    }
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final name = device.name.isEmpty
        ? l10n.switchUnnamed(device.alpacaDeviceNumber).toLowerCase()
        : device.name;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.equipmentRemoveTitle(name)),
        content: Text(l10n.switchRemoveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.deviceCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AraColors.accentError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.planRemove),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await ref.read(switchListProvider.notifier).remove(device.deviceId);
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('${l10n.errorCouldnt(l10n.equipmentActionRemove)}: ${_msg(l10n, e)}'),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }

  /// Reconnect this known switch from the daemon's own discovery record — no
  /// rediscovery, no chooser. A 404 is EITHER the daemon no longer knowing the
  /// id (removed, or restarted without auto-connect) OR a daemon older than
  /// this client that lacks the route — an empty 404 either way, so the copy
  /// covers both and points at Add switch.
  Future<void> _connect(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final performed = await ref
          .read(switchListProvider.notifier)
          .reconnectDevice(device.deviceId);
      if (!performed) {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.equipmentBusy)),
        );
      }
    } catch (e) {
      final text = isNotFoundEquipmentError(e)
          ? l10n.switchReconnectOld
          : '${l10n.errorCouldnt(l10n.actionConnect)}: ${_msg(l10n, e)}';
      messenger.showSnackBar(
        SnackBar(content: Text(text), backgroundColor: AraColors.accentError),
      );
    }
  }

  Future<void> _disconnect(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(switchListProvider.notifier).disconnect(device.deviceId);
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('${l10n.errorCouldnt(l10n.equipmentActionDisconnect)}: ${_msg(l10n, e)}'),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }
}

class _StateChip extends StatelessWidget {
  final SwitchConnectionState state;
  const _StateChip({required this.state});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (color, text) = switch (state) {
      SwitchConnectionState.connected => (
        AraColors.accentConnected,
        l10n.shellConnected,
      ),
      SwitchConnectionState.connecting => (AraColors.accentInfo, l10n.equipmentConnectingChip),
      SwitchConnectionState.waiting => (
        AraColors.accentInfo,
        l10n.equipmentWaitingChip,
      ),
      SwitchConnectionState.error => (AraColors.accentError, l10n.equipmentErrorChip),
      SwitchConnectionState.disconnected => (
        AraColors.textSecondary,
        l10n.monitorDisconnected,
      ),
      SwitchConnectionState.unknown => (AraColors.textSecondary, l10n.guiderStateUnknown),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 12)),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Center(
        child: Column(
          children: [
            const Icon(
              Icons.power_outlined,
              size: 40,
              color: AraColors.textDisabled,
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.switchesNone,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              context.l10n.switchesNoneHint,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  final VoidCallback onRetry;
  const _MessageRow({
    required this.icon,
    required this.color,
    required this.text,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
          TextButton(onPressed: onRetry, child: Text(context.l10n.deviceChooserRetry)),
        ],
      ),
    );
  }
}

/// Human-friendly switch error. Uses [friendlyError], which prefers the
/// server's own human-readable `detail` (e.g. a 409 "switch ... is not
/// connected") over raw exception text — and strips friendlyError's
/// "Couldn't \`action\`" prefix because every call site here already supplies
/// its own "Couldn't …" wording.
String _msg(AppLocalizations l, Object e) {
  if (e is DioException ||
      e is SocketException ||
      e is FileSystemException ||
      e is FormatException ||
      e is StateError) {
    final full = friendlyError(l, e);
    // Strip only friendlyError's own generic lead-in. Splitting on the first
    // ' — ' would also cut a server message that happens to contain one
    // ('port is locked — stop the sequence first' → 'stop the sequence
    // first'), throwing away the half that says what went wrong.
    final lead = '${l.errorCouldnt(l.errorActionDefault)} — ';
    return full.startsWith(lead) ? full.substring(lead.length) : full;
  }
  return e.toString().replaceFirst('Exception: ', '');
}
