import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/equipment_device_status.dart';
import '../../../models/flat_panel_status.dart';
import '../../../state/equipment/device_command_state.dart';
import '../../../state/equipment/flat_panel_command_state.dart';
import '../../../state/equipment/flat_panel_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../state/settings/safety_policies_state.dart';
import '../../../state/stop_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../widgets/help_icon.dart';
import '../../../widgets/equipment/ask_before_gear_moves.dart';
import '../../../widgets/equipment/equipment_connection_card.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/section_load_state.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../../util/friendly_error.dart';
import '../../../l10n/l10n.dart';
import '../../../widgets/adaptive_controls.dart';

/// §37.4 Flat Panel (CoverCalibrator under Alpaca). Connect/disconnect/reconnect
/// run through the shared [EquipmentConnectionCard] on the live [flatPanelProvider]
/// — the same provider the top-bar FLAT chip watches, so connecting here turns the
/// chip green. The connected body is the live cover/light readout plus its
/// controls (open/close the cover, the light on/off, brightness); the §29.3
/// capture rows below stay as profile-policy references.
class EquipmentFlatPanel extends ConsumerWidget {
  const EquipmentFlatPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Read only: the rig's copy once it loads (ADR 0015); not loaded until.
    final policies = ref.watch(safetyPoliciesProvider).value;
    final status = ref.watch(flatPanelProvider);
    final notifier = ref.read(flatPanelProvider.notifier);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        SettingsSectionHeader(context.l10n.wizardReviewSecConnection),
        EquipmentConnectionCard<FlatPanelStatus>(
          status: status,
          deviceType: EquipmentDeviceType.flatPanel,
          deviceTypeLabel: context.l10n.equipmentTypeWord('flatPanel'),
          emptyLabel: context.l10n.equipmentNone('flatPanel'),
          onConnect: notifier.connect,
          onDisconnect: notifier.disconnect,
          onReconnect: notifier.reconnect,
          onForget: notifier.forget,
          onRetry: notifier.refresh,
          connectedBody: (context, s) => _FlatBody(status: s),
          stop: (last) =>
              last.hasCover && last.coverCanStop ? const _CoverStop() : null,
        ),
        AutoConnectRow(EquipmentDeviceType.flatPanel),
        SettingsSectionHeader(context.l10n.flatPanelCapture),
        if (policies == null)
          SectionNotLoadedRows(safetyPoliciesProvider)
        else ...[
          SettingsRow(
            label: context.l10n.flatPanelBrightnessTarget,
            helpKey: 'eq.flat.auto_brightness_target',
            value: context.l10n.flatPanelOfCameraRange(
              policies.flatTargetPercent.toStringAsFixed(0),
            ),
            hint: context.l10n.equipmentEditCalibration,
          ),
          SettingsRow(
            label: context.l10n.flatPanelTolerance,
            helpKey: 'eq.flat.target_tolerance',
            value: context.l10n.decimalSign(
              policies.flatTargetAduTolerancePct.toString(),
            ),
            hint: context.l10n.equipmentEditCalibration,
          ),
          SettingsRow(
            label: context.l10n.flatPanelFramesPerFilter,
            helpKey: 'eq.flat.frames_per_filter',
            value: policies.flatFramesPerFilter.toString(),
            hint: context.l10n.equipmentEditCalibration,
          ),
        ],
      ],
    );
  }
}

/// Stops the cover, whatever its reading says: never disabled and never asks,
/// as the rotator's.
class _CoverStop extends ConsumerWidget {
  const _CoverStop();

  @override
  Widget build(BuildContext context, WidgetRef ref) => OutlinedButton(
    key: const Key('flat-cover-stop'),
    onPressed: ref.read(stopProvider.notifier).flatCover,
    child: Text(context.l10n.deviceStop),
  );
}

/// The connected flat panel's live body: cover position + calibrator light state,
/// each with its control. While connecting it's the daemon default (transient →
/// "Reading…"); `error` is a failed read, not a flag.
class _FlatBody extends StatelessWidget {
  final FlatPanelStatus status;
  const _FlatBody({required this.status});

  @override
  Widget build(BuildContext context) {
    return switch (status.connectionState) {
      EquipmentConnectionState.connected => _FlatControls(status: status),
      EquipmentConnectionState.error => Row(
        children: [
          const Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(context.l10n.equipmentReadFailed('flatPanel'))),
        ],
      ),
      _ => Text(context.l10n.domePanelReadingSettings),
    };
  }
}

/// Cover state (open / closed / moving) + calibrator light (on at brightness, or
/// off), each row carrying the control that drives it through
/// `POST /equipment/flatdevice/apply`. Devices that report a part as NotPresent
/// (a bare light panel, a plain dust cover) hide that row rather than show a dead
/// control.
class _FlatControls extends ConsumerStatefulWidget {
  final FlatPanelStatus status;
  const _FlatControls({required this.status});

  @override
  ConsumerState<_FlatControls> createState() => _FlatControlsState();
}

class _FlatControlsState extends ConsumerState<_FlatControls> {
  /// Brightness being dragged. Non-null only between drag start and release, so
  /// the slider follows the finger without the 2s poll yanking it back; then the
  /// shared command holds the level until the panel shows it.
  int? _dragging;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    const move = GearMove.changeFlatPanel;
    listenForGearQuestion(context, ref, flatCoverCommandProvider, move, by: this);
    listenForGearQuestion(context, ref, flatLightCommandProvider, move, by: this);
    final light = ref.watch(flatLightCommandProvider);
    // The light on its way: the switch moves under the finger instead of waiting
    // for the device to be re-read.
    final lightTo = switch (light.inFlight) {
      final to? => FlatLightCommandNotifier.turnsOn(to),
      null => null,
    };
    final s = widget.status;
    final coverMoving =
        s.isMoving || ref.watch(flatCoverCommandProvider).inFlight != null;
    final (coverIcon, coverText) = coverMoving
        ? (Icons.sync, l10n.deviceCoverMoving)
        : s.coverStopped
        ? (Icons.unfold_more, l10n.flatPanelCoverStopped)
        : s.coverOpen
        ? (Icons.unfold_more, l10n.flatPanelCoverOpen)
        : (Icons.unfold_less, l10n.flatPanelCoverClosed);
    final max = s.maxBrightness;
    final asked = light.asks(this) || lightTo != null
        ? light.target?.brightness
        : null;
    final level = (_dragging ?? asked ?? s.brightness).clamp(
      0,
      max == 0 ? 0 : max,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (s.hasCover) ...[
          Row(
            children: [
              Icon(
                coverIcon,
                size: 20,
                color: coverMoving
                    ? AraColors.accentInfo
                    : AraColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Text(coverText),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          // The cover is a single motor: block both buttons
                          // while it moves rather than queue a reversal
                          // mid-travel.
                          onPressed: coverMoving ? null : () => _cover(true),
                          child: Text(l10n.flatPanelOpen),
                        ),
                        OutlinedButton(
                          onPressed: coverMoving ? null : () => _cover(false),
                          child: Text(l10n.rotateClose),
                        ),
                        if (s.coverCanStop) const _CoverStop(),
                      ],
                    ),
                  ],
                ),
              ),
              HelpIcon(helpKey: 'eq.flat.cover', device: s.name),
            ],
          ),
          if (!s.coverCanStop) Text(l10n.refusalFlatCoverCannotStop),
          const SizedBox(height: 6),
        ],
        if (s.hasCalibrator) ...[
          Row(
            children: [
              Icon(
                s.lightOn ? Icons.lightbulb : Icons.lightbulb_outline,
                size: 20,
                color: s.lightOn
                    ? AraColors.accentConnected
                    : AraColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  lightTo != null
                      ? (s.isMoving
                            ? (lightTo
                                  ? l10n.flatPanelLightOnAfterCover
                                  : l10n.flatPanelLightOffAfterCover)
                            : s.lightWarming
                            ? l10n.flatPanelLightWarming
                            : lightTo
                            ? l10n.flatPanelTurningOn
                            : l10n.flatPanelTurningOff)
                      : s.lightWarming
                      ? l10n.flatPanelLightWarming
                      : s.lightOn
                      ? l10n.flatPanelLightOn(s.brightness)
                      : l10n.flatPanelLightOff,
                  style: lightTo != null
                      ? const TextStyle(color: AraColors.accentInfo)
                      : null,
                ),
              ),
              Switch(
                // Keyed: the panel also hosts the auto-connect switch, and both
                // the tests and any driver need to target this one unambiguously.
                key: const Key('flat-light-switch'),
                value: lightTo ?? s.lightOn,
                // Dead while its own command is in flight.
                onChanged: lightTo != null
                    ? null
                    : (on) => _light((on: on, brightness: null)),
              ),
              HelpIcon(helpKey: 'eq.flat.light', device: s.name),
            ],
          ),
          Row(
            children: [
              const SizedBox(width: 28, child: Text('0')),
              Expanded(
                child: AdaptiveSlider(
                  value: level.toDouble(),
                  min: 0,
                  // A device whose MaxBrightness hasn't been read yet reports 0;
                  // Slider needs max > min, so hold at 1 and disable below.
                  max: (max > 0 ? max : 1).toDouble(),
                  divisions: max > 0 ? max.clamp(1, 100) : null,
                  label: level.toString(),
                  // Disabled until the daemon has read a real max — otherwise the
                  // control would command brightnesses the device rejects.
                  onChanged: max > 0 && lightTo == null
                      ? (v) => setState(() => _dragging = v.round())
                      : null,
                  // Commit on release only: dragging fires continuously and each
                  // change is a blocking ASCOM CalibratorOn round-trip.
                  onChangeEnd: max > 0 && lightTo == null
                      ? (v) {
                          setState(() => _dragging = null);
                          _light((on: null, brightness: v.round()));
                        }
                      : null,
                ),
              ),
              SizedBox(
                width: 48,
                child: Text(
                  max > 0 ? '$level' : '—',
                  textAlign: TextAlign.end,
                ),
              ),
              HelpIcon(helpKey: 'eq.flat.brightness', device: s.name),
            ],
          ),
          if (max == 0)
            Padding(
              padding: const EdgeInsets.only(left: 28),
              child: Text(
                l10n.flatPanelReadingRange,
                style: const TextStyle(color: AraColors.textSecondary, fontSize: 12),
              ),
            ),
        ],
      ],
    );
  }

  /// Both parts change through the shared command: it asks first while a plan
  /// is on the rig (the light would end up in its frames), and says so when the
  /// panel does not make the change.
  void _cover(bool open) => ref
      .read(flatCoverCommandProvider.notifier)
      .request(open, by: this, onRefused: _refused());

  void _light(FlatLight to) => ref
      .read(flatLightCommandProvider.notifier)
      .request(to, by: this, onRefused: _refused());

  void Function(DeviceCommandRefusal, Object?) _refused() {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    return (refusal, error) => messenger.showSnackBar(
      SnackBar(
        content: Text(switch (refusal) {
          DeviceCommandRefusal.busy => l10n.filterDropdownBusy,
          DeviceCommandRefusal.failed =>
            '${l10n.deviceCouldntChangeFlatPanel}: '
                '${failureReason(l10n, error!)}',
          DeviceCommandRefusal.didntMove =>
            '${l10n.deviceFlatPanelUnconfirmed}. '
                '${l10n.deviceFlatPanelUnconfirmedDetail}',
        }),
        backgroundColor: refusal == DeviceCommandRefusal.busy
            ? null
            : AraColors.accentError,
      ),
    );
  }
}
