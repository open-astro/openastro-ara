import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart'; // AsyncValue/AsyncData/AsyncError

import '../../models/discovered_device.dart';
import '../../models/equipment_device_status.dart';
import '../../services/equipment_device_api.dart';
import '../../state/equipment/awaited_answers.dart';
import '../../state/equipment/live_reading.dart';
import '../../state/settings/equipment_connection_state.dart';
import '../../state/ws/ws_providers.dart';
import '../../theme/ara_colors.dart';
import 'alpaca_chooser_dialog.dart';
import 'device_driver_rows.dart';
import 'equipment_state_chip.dart';
import 'kept_device_part.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';

/// Shared connection card for the single-instance equipment panels (everything on
/// the generic [EquipmentDeviceNotifier] core — i.e. all but the multi-instance
/// Switch). Renders the four async shapes of a device's live status and owns the
/// connect (via the §52.2 chooser) / disconnect / reconnect / remove controls +
/// their error SnackBars; each panel supplies only the device-specific live body
/// via [connectedBody].
class EquipmentConnectionCard<T extends EquipmentDeviceStatus>
    extends ConsumerWidget {
  final AsyncValue<T?> status;
  final EquipmentDeviceType deviceType;
  final String deviceTypeLabel;

  /// Shown (with the disconnected chip) when no device of this type is connected.
  final String emptyLabel;

  /// Connect/disconnect actions — return whether the call was PERFORMED (`false`
  /// when dropped by the notifier's re-entrancy guard). The card surfaces a
  /// SnackBar on a dropped or failed action.
  final Future<bool> Function(DiscoveredDevice device) onConnect;
  final Future<bool> Function() onDisconnect;
  final VoidCallback onRetry;

  /// Optional one-tap reconnect of the last-connected device (no re-discovery).
  /// When supplied, a **Reconnect** button is shown while nothing is known, and
  /// a **Connect** icon on a known device's card while it is not live.
  final Future<bool> Function()? onReconnect;

  /// Optional removal of a known-but-not-connected device (the daemon drops it
  /// and forgets its auto-connect entry — `DELETE /equipment/{type}`). When
  /// supplied, a **Remove** icon is shown on the card while the device is not
  /// live — the same escape hatch the multi-instance Switch card offers.
  final Future<bool> Function()? onForget;

  /// The device-specific live content shown once connected (e.g. a Safe/Unsafe
  /// indicator, a weather sensor grid). The header (name + state chip + disconnect)
  /// is rendered by the card.
  final Widget Function(BuildContext context, T status) connectedBody;

  /// The Stop of [connectedBody], for the device as it was last read; null when
  /// it has none now. The card keeps it when the reading gets old (#2502).
  final Widget? Function(T last)? stop;

  const EquipmentConnectionCard({
    super.key,
    required this.status,
    required this.deviceType,
    required this.deviceTypeLabel,
    required this.emptyLabel,
    required this.onConnect,
    required this.onDisconnect,
    required this.onRetry,
    required this.connectedBody,
    this.stop,
    this.onReconnect,
    this.onForget,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The app came back and the device has not answered since (#2502).
    final awaited = ref.watch(
      awaitedAnswersProvider.select((a) => a.containsValue(deviceType)),
    );
    return Card(
      color: AraColors.bgPanel,
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        // Stale-guard: with the server link down, the held status is stale and
        // connect/disconnect can't reach anything — show a clear "server offline"
        // state instead of a misleading connected/disconnected device layout.
        child: _inPlace(
          context,
          // A failed first read too, while Riverpod tries it again.
          oldReading(
            linkUp: ref.watch(serverLinkUpProvider),
            readFailed: status.failure != null,
            waiting: awaited || status is AsyncLoading,
          ),
        ),
      ),
    );
  }

  /// The device, or what is said in its place while its reading is [old]. The
  /// text a person typed stays (#2502), but not past a change of rig or for a
  /// device with another name: it is another device then.
  ///
  /// A device that's never been connected 404s (null) → the bare "nothing known"
  /// row (Reconnect + Connect…). One disconnected after a session reports a
  /// NON-null status with state == disconnected: the daemon still knows it, so it
  /// keeps its card — name, chip, Connect (that device, no chooser) and Remove —
  /// like a Switch card does.
  Widget _inPlace(BuildContext context, OldReading? old) {
    final last = status is AsyncLoading ? null : status.value;
    final message = switch (old) {
      null => null,
      OldReading.linkDown => const EquipmentOfflineRow(),
      OldReading.readFailed => _MessageRow(
          icon: Icons.error_outline,
          color: AraColors.accentError,
          text: context.l10n.equipmentUnread(
              deviceTypeLabel, failureReason(context.l10n, status.failure!)),
          onRetry: onRetry,
        ),
      OldReading.unread => const DeviceReadingWheel(),
    };
    if (last == null) {
      return message == null ? _noDevice(context) : _withStop(message);
    }
    return KeptDevicePart(
      key: ValueKey(last.name),
      awaited: old == OldReading.unread,
      gone: old == OldReading.linkDown || old == OldReading.readFailed,
      over: message == null ? const SizedBox.shrink() : _withStop(message),
      child: _device(context, last),
    );
  }

  /// [message] in place of the device, and the Stop it had when it was last read.
  Widget _withStop(Widget message) {
    final last = status.value;
    final stop = last != null && last.isConnected ? this.stop?.call(last) : null;
    if (stop == null) return message;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [message, const SizedBox(height: 8), stop],
    );
  }

  // On a small phone or with large text the buttons go under the words.
  Widget _noDevice(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const EquipmentStateChip(state: EquipmentConnectionState.disconnected),
            const SizedBox(width: 12),
            Flexible(child: Text(emptyLabel)),
          ],
        ),
        Wrap(
          children: [
            if (onReconnect != null)
              TextButton.icon(
                onPressed: () => _reconnect(context),
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(context.l10n.shellReconnect),
              ),
            TextButton.icon(
              onPressed: () => _connect(context),
              icon: const Icon(Icons.search, size: 16),
              label: Text(context.l10n.equipmentConnect),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _reconnect(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      final performed = await onReconnect!();
      if (!performed) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.equipmentBusy)));
      }
    } catch (e) {
      // 404 = nothing has ever been connected for this type, so there's no
      // remembered device to reconnect — point the user at Connect… instead.
      final text = isNotFoundEquipmentError(e)
          ? l10n.equipmentNonePrevious(deviceTypeLabel)
          : '${l10n.errorCouldnt(l10n.equipmentActionReconnect)}: ${failureReason(l10n, e)}';
      messenger.showSnackBar(SnackBar(
        content: Text(text),
        backgroundColor: AraColors.accentError,
      ));
    }
  }

  /// A device the daemon knows — connected, connecting, disconnected after a
  /// session, or in error. The header action follows the state: Disconnect (or
  /// Cancel) while live; Connect + Remove otherwise (Connect + Stop waiting while
  /// the rig waits for it: a try may be under way, so Remove is not offered). A lost weather source has
  /// Disconnect too. A not-live card also keeps
  /// the chooser ("Connect…") so a different device can be picked instead.
  Widget _device(BuildContext context, T value) {
    final title = _titleFor(value);
    final live = value.isConnected || value.isConnecting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(title, style: Theme.of(context).textTheme.titleMedium),
            ),
            EquipmentStateChip(state: value.connectionState),
            if (live)
              IconButton(
                // While connecting, the same action aborts the in-progress connect.
                tooltip: value.isConnecting
                    ? context.l10n.equipmentCancelConnecting
                    : context.l10n.shellDisconnect,
                icon: Icon(value.isConnecting ? Icons.close : Icons.link_off,
                    size: 18),
                onPressed: () => _disconnect(context),
              )
            else ...[
              if (onReconnect != null)
                IconButton(
                  tooltip: context.l10n.shellConnect,
                  icon: const Icon(Icons.link, size: 18),
                  onPressed: () => _reconnect(context),
                ),
              if (deviceType.watchesWeather &&
                  value.connectionState == EquipmentConnectionState.error)
                IconButton(
                  tooltip: context.l10n.shellDisconnect,
                  icon: const Icon(Icons.link_off, size: 18),
                  onPressed: () => _disconnect(context),
                ),
              if (value.isWaiting)
                IconButton(
                  tooltip: context.l10n.equipmentStopWaiting,
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => _disconnect(context),
                )
              else if (onForget != null)
                IconButton(
                  tooltip: context.l10n.equipmentRemoveTip(deviceTypeLabel),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => _remove(context, value),
                ),
            ],
          ],
        ),
        const Divider(height: 20, color: AraColors.border),
        // Under the device's own name + Disconnected chip, the type-level
        // emptyLabel ("No rotator connected.") would read as a contradiction.
        if (value.isDisconnected)
          Text(
            context.l10n.equipmentNotConnected,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: AraColors.textSecondary),
          )
        else if (value.isWaiting)
          EquipmentWaitingNote(deviceType)
        else
          connectedBody(context, value),
        // Last, as in Simple Mode's windows: for a support question.
        if (value.isConnected)
          if (_driverType case final type?)
            DeviceDriverRows(type: type, device: value.name),
        if (!live)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => _connect(context),
              icon: const Icon(Icons.search, size: 16),
              label: Text(context.l10n.equipmentConnect),
            ),
          ),
      ],
    );
  }

  /// The device's type as the rig names it for its driver's versions.
  String? get _driverType => switch (deviceType) {
    EquipmentDeviceType.camera => 'camera',
    EquipmentDeviceType.mount => 'telescope',
    EquipmentDeviceType.focuser => 'focuser',
    EquipmentDeviceType.filterWheel => 'filterwheel',
    EquipmentDeviceType.rotator => 'rotator',
    EquipmentDeviceType.flatPanel => 'flatdevice',
    EquipmentDeviceType.dome => 'dome',
    EquipmentDeviceType.weather => 'observingconditions',
    EquipmentDeviceType.safetyMonitor => 'safetymonitor',
    // Their pages show their own.
    EquipmentDeviceType.guider || EquipmentDeviceType.switchDevice => null,
  };

  /// Remove a known-but-not-connected device: the daemon drops it from the live
  /// service and forgets its auto-connect entry. Confirmed first, like the
  /// Switch card's Remove — it is the way out for dead or replaced hardware.
  Future<void> _remove(BuildContext context, T value) async {
    final messenger = ScaffoldMessenger.of(context);
    final name = value.name.isEmpty ? deviceTypeLabel : value.name;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.equipmentRemoveTitle(name)),
        content: Text(ctx.l10n.equipmentRemoveBody(deviceTypeLabel)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(ctx.l10n.deviceCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AraColors.accentError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(ctx.l10n.planRemove),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final l10n = context.l10n;
    try {
      final performed = await onForget!();
      if (!performed) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.equipmentBusy)));
      }
    } catch (e) {
      // 404 = a daemon older than this client (no DELETE /equipment/{type}
      // route yet) — say so rather than showing a bare "not found".
      final text = isNotFoundEquipmentError(e)
          ? l10n.equipmentRemoveOld(deviceTypeLabel)
          : '${l10n.errorCouldnt(l10n.equipmentActionRemove)}: ${failureReason(l10n, e)}';
      messenger.showSnackBar(SnackBar(
        content: Text(text),
        backgroundColor: AraColors.accentError,
      ));
    }
  }

  // The device's own name, or the capitalized device-type label as a fallback.
  String _titleFor(T value) {
    if (value.name.isNotEmpty) return value.name;
    if (deviceTypeLabel.isEmpty) return '';
    return deviceTypeLabel[0].toUpperCase() + deviceTypeLabel.substring(1);
  }

  Future<void> _connect(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    return showAlpacaChooserDialog(
      context,
      deviceType,
      deviceTypeLabel: deviceTypeLabel,
      onPick: (device) async {
        final l10n = context.l10n;
        try {
          final performed = await onConnect(device);
          if (!performed) {
            messenger.showSnackBar(SnackBar(content: Text(l10n.equipmentBusy)));
          }
        } catch (e) {
          messenger.showSnackBar(SnackBar(
            content: Text(
              '${l10n.shellGearActionFailed(l10n.shellConnect, device.name)}: ${failureReason(l10n, e)}',
            ),
            backgroundColor: AraColors.accentError,
          ));
        }
      },
    );
  }

  Future<void> _disconnect(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      final performed = await onDisconnect();
      if (!performed) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.equipmentBusy)));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text(
            '${l10n.errorCouldnt(l10n.equipmentActionDisconnect)}: ${failureReason(l10n, e)}'),
        backgroundColor: AraColors.accentError,
      ));
    }
  }
}

/// On a device's card while the server link is down: the device's status can't be
/// trusted and connect/disconnect would have nothing to talk to. No Retry button —
/// the link reconnects on its own, and the card refreshes when it does.
class EquipmentOfflineRow extends StatelessWidget {
  const EquipmentOfflineRow({super.key});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Icon(Icons.cloud_off, color: AraColors.textSecondary, size: 20),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          context.l10n.equipmentOffline,
          style: const TextStyle(color: AraColors.textSecondary),
        ),
      ),
    ],
  );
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
    return Row(
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
        TextButton(onPressed: onRetry, child: Text(context.l10n.deviceChooserRetry)),
      ],
    );
  }
}
