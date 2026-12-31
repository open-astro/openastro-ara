import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/equipment_device_status.dart';
import '../../models/guider_status.dart';
import '../../state/equipment/live_reading.dart';
import '../../state/guider/guider_state.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../l10n/l10n.dart';
import '../../theme/ara_colors.dart';
import 'equipment_connection_card.dart' show EquipmentOfflineRow;
import 'equipment_state_chip.dart';
import '../adaptive_controls.dart';
import '../focus/focus_section.dart' show InlineNotice;

/// The §63 guider link: status rows plus Refresh and Connect/Disconnect. Lives
/// at the top of the guider's Settings panel, where the top-bar GUIDE chip
/// lands like every other device chip.
class GuiderConnectionSection extends ConsumerStatefulWidget {
  const GuiderConnectionSection({super.key, this.onBeforeConnect});

  /// Awaited before a Connect. The guider page passes its pending auto-save,
  /// so a Host/Port edit made within the save delay reaches the daemon before
  /// the daemon reads the host it should connect to.
  final Future<void> Function()? onBeforeConnect;

  @override
  ConsumerState<GuiderConnectionSection> createState() => _GuiderConnectionSectionState();
}

class _GuiderConnectionSectionState extends ConsumerState<GuiderConnectionSection> {
  // Local feedback for a manual Refresh: the notifier's refresh() deliberately
  // doesn't emit a loading state (so the body doesn't flash blank), so the
  // button tracks its own in-flight flag to disable + spinner.
  bool _refreshing = false;

  Future<void> _connect(GuiderStatusNotifier notifier) async {
    await widget.onBeforeConnect?.call();
    await notifier.connect();
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    try {
      await ref.read(guiderStatusProvider.notifier).refresh();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Nothing else in Standard reads the guider again while this page is open.
    ref.watch(guiderPollProvider);
    final async = ref.watch(guiderStatusProvider);
    final notifier = ref.read(guiderStatusProvider.notifier);
    final busy = async.isLoading;
    final status = async.asData?.value;
    final connected = status?.isConnected ?? false;
    final waiting = status?.connectionState == GuiderConnectionState.waiting;
    final actionsLocked = busy || _refreshing;
    final text = Theme.of(context).textTheme;

    // The same card as the mount / camera / focuser connection
    // (EquipmentConnectionCard): name + link-state chip + link action, divider,
    // then the live body.
    return Card(
      color: AraColors.bgPanel,
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: ref.watchReading(guiderStatusProvider).old == OldReading.linkDown
            ? const EquipmentOfflineRow()
            : busy && status == null
            ? const Padding(
                padding: EdgeInsets.all(12),
                child: Center(child: AdaptiveProgressIndicator()),
              )
            : async.hasError
                ? Row(
                    children: [
                      const Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
                      const SizedBox(width: 8),
                      // Don't interpolate the raw error — a DioException can carry URLs/
                      // headers/stack excerpts into a user-visible string.
                      Expanded(
                        child: Text(context.l10n.guiderCardUnreachable),
                      ),
                      TextButton(
                        onPressed: actionsLocked ? null : _refresh,
                        child: _refreshing ? const _BusySpinner() : Text(context.l10n.settingsSectionRetry),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(status?.name ?? 'OpenAstro Guider', style: text.titleMedium), // l10n-ok
                          ),
                          EquipmentStateChip(state: _chipState(status?.connectionState)),
                          if (connected)
                            IconButton(
                              tooltip: context.l10n.shellDisconnect,
                              icon: busy ? const _BusySpinner() : const Icon(Icons.link_off, size: 18),
                              onPressed: actionsLocked ? null : () => notifier.disconnect(),
                            )
                          else ...[
                            IconButton(
                              tooltip: context.l10n.shellConnect,
                              icon: busy ? const _BusySpinner() : const Icon(Icons.link, size: 18),
                              onPressed: actionsLocked ? null : () => _connect(notifier),
                            ),
                            if (waiting)
                              IconButton(
                                tooltip: context.l10n.equipmentStopWaiting,
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: actionsLocked ? null : () => notifier.disconnect(),
                              ),
                          ],
                        ],
                      ),
                      const Divider(height: 20, color: AraColors.border),
                      if (status == null)
                        Text(context.l10n.guiderCardNone,
                            style: text.bodySmall?.copyWith(color: AraColors.textSecondary))
                      else if (waiting)
                        const EquipmentWaitingNote(EquipmentDeviceType.guider)
                      else if (!connected)
                        Text(context.l10n.equipmentNotConnected,
                            style: text.bodySmall?.copyWith(color: AraColors.textSecondary))
                      else ...[
                        if (guideCameraNote(context.l10n, status) case final lost?)
                          Padding(
                            padding: const EdgeInsets.only(right: 8, bottom: 8),
                            child: (status.cameraGone ? InlineNotice.error : InlineNotice.warning)(lost, key: const Key('guide-camera-lost')),
                          ),
                        _StatusBody(status: status),
                      ],
                    ],
                  ),
      ),
    );
  }

  static EquipmentConnectionState _chipState(GuiderConnectionState? s) => switch (s) {
        GuiderConnectionState.connected => EquipmentConnectionState.connected,
        GuiderConnectionState.connecting => EquipmentConnectionState.connecting,
        GuiderConnectionState.error => EquipmentConnectionState.error,
        GuiderConnectionState.waiting => EquipmentConnectionState.waiting,
        _ => EquipmentConnectionState.disconnected,
      };
}

class _BusySpinner extends StatelessWidget {
  const _BusySpinner();
  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 16, height: 16, child: AdaptiveProgressIndicator(strokeWidth: 2));
}

class _StatusBody extends StatelessWidget {
  final GuiderStatus status;
  const _StatusBody({required this.status});

  @override
  Widget build(BuildContext context) {
    final rms = status.rmsTotal;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row(context, context.l10n.guiderCardState, status.phaseText(context.l10n)),
        if (status.currentProfile != null) _row(context, context.l10n.guiderCardProfile, status.currentProfile!),
        if (rms != null) _row(context, 'RMS', '${context.l10n.decimal(rms, 2)}"'),
      ],
    );
  }

  // Label left, value right — the mount / camera / focuser card rows.
  Widget _row(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(value),
        ],
      ),
    );
  }

}
