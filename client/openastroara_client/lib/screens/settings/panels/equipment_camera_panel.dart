import 'package:material_ui/material_ui.dart';

import '../../../widgets/status_indicator.dart' show StatusBlink;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/camera_status.dart';
import '../../../models/equipment_device_status.dart';
import '../../../state/equipment/camera_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../widgets/help_icon.dart';
import '../../../widgets/equipment/equipment_connection_card.dart';
import '../../../widgets/equipment/cooler_controls.dart';
import '../../../widgets/equipment/cooling_fan_picker.dart';
import '../../../widgets/equipment/fan_switch_row.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../../util/friendly_error.dart';
import '../../../l10n/l10n.dart';

/// §37.4 + §52 Camera panel. Shows the connected camera's live CCD temperature
/// and cooler with on/off + set-point control, plus the sensor/gain/offset/bin
/// capabilities, via the shared connection card.
class EquipmentCameraPanel extends ConsumerWidget {
  const EquipmentCameraPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(cameraStatusProvider);
    final notifier = ref.read(cameraStatusProvider.notifier);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        SettingsSectionHeader(context.l10n.wizardReviewSecConnection),
        EquipmentConnectionCard<CameraStatus>(
          status: status,
          deviceType: EquipmentDeviceType.camera,
          deviceTypeLabel: context.l10n.equipmentTypeWord('camera'),
          emptyLabel: context.l10n.equipmentNone('camera'),
          onConnect: notifier.connect,
          onDisconnect: notifier.disconnect,
          onReconnect: notifier.reconnect,
          onForget: notifier.forget,
          onRetry: notifier.refresh,
          connectedBody: (context, s) => _CameraBody(status: s),
        ),
        AutoConnectRow(EquipmentDeviceType.camera),
      ],
    );
  }
}

/// The connected camera's live body: cooling (temp/power/on-off + set-point) and
/// a read-only sensor/gain/offset/bin capability summary.
class _CameraBody extends ConsumerStatefulWidget {
  final CameraStatus status;
  const _CameraBody({required this.status});

  @override
  ConsumerState<_CameraBody> createState() => _CameraBodyState();
}

class _CameraBodyState extends ConsumerState<_CameraBody> {
  // The cooler target the user is setting (their intent, not a live mirror).

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = widget.status;
    if (s.isConnecting) return Text(context.l10n.domePanelReadingSettings);
    if (s.connectionState == EquipmentConnectionState.error) {
      return Row(
        children: [
          const Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(context.l10n.equipmentReadFailed('camera'))),
        ],
      );
    }
    final caps = s.capabilities;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (s.isExposing)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            // Working normally: blinking green (DESIGN.md status rule).
            child: StatusBlink(
              on: true,
              child: Text(
                s.exposureProgressPct == null
                    ? '${l10n.deviceExposing}…'
                    : '${l10n.deviceExposing}… ${s.exposureProgressPct!.toStringAsFixed(0)}%',
                style: const TextStyle(color: AraColors.accentConnected),
              ),
            ),
          ),
        // §25.5.5 — cooler on/off + target presets (−10/−5/0/+5 °C) + custom
        // target, shared with the Imaging tab. The cooling-fan sync is
        // daemon-side (#1065/#1076): the server starts the designated fan
        // port before a cooler-on and stops it after a cooler-off.
        // Always built: CoolerControls itself renders the sensor-temperature
        // row + a "Does not support cooling" note for uncooled cameras.
        const CoolerControls(),
        // Cooling fan — the switch port the profile designates (#1700);
        // hidden when none is designated and connected. Turning the
        // fan off while the TEC is cooling is refused (it vents the heat
        // sink), closing the manual fan-off gap left by #964.
        const FanSwitchRow(),
        if (caps?.hasCooler ?? false) const ProfileCoolingFanPicker(),

        const Divider(height: 20, color: AraColors.border),
        if (caps != null) ...[
          _row(l10n.monitorSensor, '${caps.sensorWidth} × ${caps.sensorHeight}'),
          if (caps.pixelSizeUm > 0)
            _row(
              l10n.wizardReviewRowPixelSize,
              caps.pixelSizeUmY > 0 && caps.pixelSizeUmY != caps.pixelSizeUm
                  ? '${l10n.decimal(caps.pixelSizeUm, 2)} × ${l10n.decimal(caps.pixelSizeUmY, 2)} μm'
                  : '${l10n.decimal(caps.pixelSizeUm, 2)} μm',
            ),
          _row(
            l10n.cameraPanelSensorType,
            caps.isColor
                ? l10n.cameraPanelColor('${caps.bayerPattern}')
                : l10n.cameraPanelMono,
          ),
          if (caps.maxGain > caps.minGain)
            _row(l10n.cameraPanelGainRange, '${caps.minGain}–${caps.maxGain}'),
          if (caps.maxOffset > caps.minOffset)
            _row(l10n.cameraPanelOffsetRange, '${caps.minOffset}–${caps.maxOffset}'),
          _row(l10n.cameraPanelMaxBinning, '${caps.maxBinX}×${caps.maxBinY}'),
          // §25.5.5 — readout-mode picker (driver-defined list; select by
          // index) as chips, matching the cooler preset chips.
          if (caps.readoutModes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(l10n.cameraPanelReadoutMode),
                      HelpIcon(
                        helpKey: 'eq.camera.readout_mode',
                        device: s.name,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (var i = 0; i < caps.readoutModes.length; i++)
                        ChoiceChip(
                          label: Text(caps.readoutModes[i]),
                          selected:
                              _readoutIndex(caps.readoutModes, s.readoutMode) ==
                              i,
                          onSelected: s.isBusy
                              ? null
                              : (_) => _run(
                                  () => ref
                                      .read(cameraStatusProvider.notifier)
                                      .setReadoutMode(i),
                                ),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(value),
      ],
    ),
  );

  /// The dropdown's selected index: the runtime's current mode name located in
  /// the caps list (null → no selection shown, e.g. daemon didn't report one).
  static int? _readoutIndex(List<String> modes, String? current) {
    if (current == null) return null;
    final i = modes.indexOf(current);
    return i >= 0 ? i : null;
  }

  Future<void> _run(Future<bool> Function() action) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      final performed = await action();
      if (!performed) {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.filterDropdownBusy)),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('${l10n.errorCouldnt(l10n.actionChangeThat)}: ${failureReason(l10n, e)}'),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }
}
