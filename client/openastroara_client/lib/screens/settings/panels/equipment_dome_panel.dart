import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../widgets/status_indicator.dart' show StatusBlink;
import '../../../models/dome_settings.dart';
import '../../../models/dome_status.dart';
import '../../../models/equipment_device_status.dart';
import '../../../state/equipment/device_command_state.dart'
    show DeviceCommandRefusal;
import '../../../state/equipment/dome_command_state.dart';
import '../../../state/equipment/dome_state.dart';
import '../../../state/profile_management_state.dart';
import '../../../state/settings/dome_settings_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../theme/ara_metrics.dart';
import '../../../widgets/help_icon.dart';
import '../../../widgets/equipment/ask_before_gear_moves.dart';
import '../../../widgets/equipment/equipment_connection_card.dart';
import '../../../widgets/settings/editable_field.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/section_load_state.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../../util/friendly_error.dart';
import '../../../util/typed_number.dart';
import '../../../l10n/l10n.dart';

/// §37.4 Dome panel. Shows the connected dome's live shutter / azimuth / park
/// state with shutter, slew, and park controls (each gated on the device's
/// capabilities) via the shared connection card.
class EquipmentDomePanel extends ConsumerWidget {
  const EquipmentDomePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(domeProvider);
    final notifier = ref.read(domeProvider.notifier);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        SettingsSectionHeader(context.l10n.wizardReviewSecConnection),
        EquipmentConnectionCard<DomeStatus>(
          status: status,
          deviceType: EquipmentDeviceType.dome,
          deviceTypeLabel: context.l10n.equipmentTypeWord('dome'),
          emptyLabel: context.l10n.equipmentNone('dome'),
          onConnect: notifier.connect,
          onDisconnect: notifier.disconnect,
          onReconnect: notifier.reconnect,
          onForget: notifier.forget,
          onRetry: notifier.refresh,
          connectedBody: (context, s) => _DomeBody(status: s),
          stop: (_) => const _DomeStop(),
        ),
        AutoConnectRow(
          EquipmentDeviceType.dome,
          hint: context.l10n.domePanelAutoConnectHint,
        ),
        SettingsSectionHeader(context.l10n.domePanelFollowingHeader),
        const _DomeFollowSection(),
      ],
    );
  }
}

/// #1689 — the dome follows the mount: the switch, then the geometry that
/// places the slit right (the scope's place in the dome and the mount's axis
/// offsets), the tolerance and whether the dome also turns during a mount slew.
/// The daemon refuses a scope outside the dome when it saves.
class _DomeFollowSection extends ConsumerWidget {
  const _DomeFollowSection();

  // The dome loads itself; this is Retry and the conflict banner's Reload.
  VoidCallback _reload(WidgetRef ref) => () {
    final api = ref.read(profileApiProvider);
    if (api != null) ref.read(domeSettingsProvider.notifier).load(api);
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final section = ref.watch(domeSettingsProvider);
    final settings = section.value;
    if (settings == null) {
      return SectionNotLoaded(
        section: section,
        onRetry: _reload(ref),
        // A row of the list: start where the rows start.
        padding: const EdgeInsets.symmetric(vertical: AraSpace.s12),
      );
    }
    final dome = ref.watch(domeProvider).value;
    final canTurn = dome?.capabilities?.canSetAzimuth ?? false;
    // The dome status, not the saved settings: parking, a turn of the dial or
    // a safety reaction turns following off on the daemon while this is open.
    final following = dome?.following ?? false;

    Future<void> save(DomeSettings next) async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await ref.read(domeSettingsProvider.notifier).apply(next);
      } catch (e) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '${l10n.domePanelCouldntSave}: ${failureReason(l10n, e)}',
            ),
            backgroundColor: AraColors.accentError,
          ),
        );
      }
    }

    Future<void> follow(bool on) async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await ref.read(domeProvider.notifier).followMount(on);
      } catch (e) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '${l10n.deviceCouldntFollowMount}: ${failureReason(l10n, e)}',
            ),
            backgroundColor: AraColors.accentError,
          ),
        );
      }
    }

    Widget number(
      String label,
      double value,
      DomeSettings Function(double) apply, {
      String? helpKey,
      bool thousands = true,
    }) => EditableNumberRow(
      label: label,
      helpKey: helpKey,
      currentValue: _num(value),
      getCanonical: () => _num(value),
      parse: (text) {
        final v = context.l10n.readNumber(text, thousands: thousands);
        if (v != null && v != value) save(apply(v));
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (section.conflict) SectionConflictBanner(onReload: _reload(ref)),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            l10n.domePanelFollowNote,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: AraColors.textSecondary),
          ),
        ),
        SettingsSwitchRow(
          label: l10n.domePanelFollowMount,
          helpKey: 'eq.dome.follow',
          value: following,
          onChanged: canTurn || following ? follow : (_) {},
          hint: canTurn || following ? null : l10n.domePanelFollowNeedsAzimuth,
        ),
        SettingsSectionHeader(l10n.domePanelGeometryHeader),
        SettingsDropdownRow<String>(
          label: l10n.domePanelMountType,
          helpKey: 'eq.dome.geometry',
          value: settings.mountType,
          items: {
            'equatorial': l10n.domePanelMountGermanEquatorial,
            'fork_on_wedge': l10n.domePanelMountForkOnWedge,
          },
          onChanged: (v) {
            if (v != null && v != settings.mountType) {
              save(settings.copyWith(mountType: v));
            }
          },
        ),
        number(
          l10n.domePanelDomeRadius,
          settings.domeRadiusMm,
          (v) => settings.copyWith(domeRadiusMm: v),
          helpKey: 'eq.dome.geometry',
        ),
        number(
          l10n.domePanelScopeNorth,
          settings.scopePositionNorthSouthMm,
          (v) => settings.copyWith(scopePositionNorthSouthMm: v),
        ),
        number(
          l10n.domePanelScopeEast,
          settings.scopePositionEastWestMm,
          (v) => settings.copyWith(scopePositionEastWestMm: v),
        ),
        number(
          l10n.domePanelScopeAbove,
          settings.scopePositionUpDownMm,
          (v) => settings.copyWith(scopePositionUpDownMm: v),
        ),
        if (settings.isEquatorial) ...[
          number(
            l10n.domePanelMountAxisLength,
            settings.gemAxisMm,
            (v) => settings.copyWith(gemAxisMm: v),
          ),
          number(
            l10n.domePanelMountLateralOffset,
            settings.lateralAxisMm,
            (v) => settings.copyWith(lateralAxisMm: v),
          ),
          number(
            l10n.domePanelDecAxisOffset,
            settings.decOffsetHorizontalMm,
            (v) => settings.copyWith(decOffsetHorizontalMm: v),
          ),
        ],
        number(
          l10n.domePanelAzimuthTolerance,
          settings.azimuthToleranceDegrees,
          (v) => settings.copyWith(azimuthToleranceDegrees: v),
          thousands: false,
          helpKey: 'eq.dome.tolerance',
        ),
        SettingsSwitchRow(
          label: l10n.domePanelTurnDuringSlews,
          helpKey: 'eq.dome.tolerance',
          value: settings.synchronizeDuringMountSlew,
          onChanged: (v) =>
              save(settings.copyWith(synchronizeDuringMountSlew: v)),
          hint: l10n.domePanelTurnDuringSlewsHint,
        ),
      ],
    );
  }

  static String _num(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
}

/// Runs [action] and says when the rig did not take it.
Future<void> _run(
  BuildContext context,
  String verb,
  Future<bool> Function() action,
) async {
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
        content: Text('${l10n.errorCouldnt(verb)}: ${failureReason(l10n, e)}'),
        backgroundColor: AraColors.accentError,
      ),
    );
  }
}

/// Stops the dome, whatever its reading says.
class _DomeStop extends ConsumerWidget {
  const _DomeStop();

  @override
  Widget build(BuildContext context, WidgetRef ref) => OutlinedButton(
    onPressed: () => _run(context, context.l10n.actionStopIt, () async {
      final command = ref.read(domeCommandProvider.notifier);
      final stopped = await ref.read(domeProvider.notifier).abortSlew();
      if (stopped) command.stopped();
      return stopped;
    }),
    child: Text(context.l10n.deviceStop),
  );
}

/// The connected dome's live body: shutter/azimuth/home/park state + shutter,
/// slew, and park controls gated on capabilities.
class _DomeBody extends ConsumerStatefulWidget {
  final DomeStatus status;
  const _DomeBody({required this.status});

  @override
  ConsumerState<_DomeBody> createState() => _DomeBodyState();
}

class _DomeBodyState extends ConsumerState<_DomeBody> {
  late final TextEditingController _az = TextEditingController(
    text: widget.status.azimuthDeg?.toStringAsFixed(0) ?? '',
  );

  @override
  void dispose() {
    _az.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    listenForGearQuestion(
      context,
      ref,
      domeCommandProvider,
      GearMove.changeDome,
      by: this,
    );
    final l10n = context.l10n;
    final s = widget.status;
    // A move on its way locks the rest, also before the dome reads as moving.
    final busy = s.isBusy || ref.watch(domeCommandProvider).inFlight != null;
    if (s.isConnecting) return Text(context.l10n.domePanelReadingSettings);
    if (s.connectionState == EquipmentConnectionState.error) {
      return Row(
        children: [
          const Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(context.l10n.deviceDomeReadFailed)),
        ],
      );
    }
    final caps = s.capabilities;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row(
          l10n.deviceShutter,
          s.shutterOpen ? l10n.deviceOpen : l10n.deviceClosed,
        ),
        _row(
          l10n.deviceAzimuth,
          s.azimuthDeg == null ? '—' : '${s.azimuthDeg!.toStringAsFixed(0)}°',
        ),
        _row(l10n.deviceAtHome, s.atHome ? l10n.wizardReviewYes : l10n.wizardReviewNo),
        _row(l10n.deviceParked, s.parked ? l10n.wizardReviewYes : l10n.wizardReviewNo),
        if (s.isBusy)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            // DESIGN.md status rule: slewing is working (blinking green), the
            // shutter is on its way between open and closed (blue).
            child: StatusBlink(
              on: s.runtimeState == 'slewing',
              child: Text(
                s.runtimeState == 'slewing' // l10n-ok
                    ? (s.following
                          ? context.l10n.deviceFollowingMount
                          : context.l10n.domePanelSlewing)
                    : l10n.deviceShutterMoving,
                style: TextStyle(
                  color: s.runtimeState == 'slewing'
                      ? AraColors.accentConnected
                      : AraColors.accentInfo,
                ),
              ),
            ),
          ),
        // An open or close that ends in a fault: this is what says so.
        if (s.runtimeState == 'error' && (caps?.canSetShutter ?? false))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              context.l10n.deviceShutterFault,
              style: const TextStyle(color: AraColors.errorText),
            ),
          ),
        const SizedBox(height: 8),
        if (caps?.canSetShutter ?? false)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                onPressed: busy ? null : () => _move(DomeTarget.open),
                child: Text(l10n.domePanelOpenShutter),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => _move(DomeTarget.close),
                child: Text(l10n.domePanelCloseShutter),
              ),
              const HelpIcon(helpKey: 'eq.dome.shutter'),
            ],
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (caps?.canPark ?? false)
                OutlinedButton(
                  onPressed: busy ? null : () => _move(DomeTarget.park),
                  child: Text(l10n.devicePark),
                ),
              if (caps?.canSetPark ?? false)
                OutlinedButton(
                  onPressed: busy
                      ? null
                      : () => _run(
                          context,
                          l10n.actionSetParkPosition,
                          ref.read(domeProvider.notifier).setPark,
                        ),
                  child: Text(l10n.domePanelSetParkHere),
                ),
              if (caps?.canFindHome ?? false)
                OutlinedButton(
                  onPressed: busy ? null : () => _move(DomeTarget.home),
                  child: Text(l10n.domePanelFindHome),
                ),
              // Deliberately NOT disabled while busy — stopping a moving dome is
              // exactly when you need it (§57 panic-stop shape).
              const _DomeStop(),
            ],
          ),
        ),
        if (caps?.canSetAzimuth ?? false)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 130,
                  child: TextField(
                    controller: _az,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: NumberInput.unsignedDecimal,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: l10n.domePanelAzimuthField,
                      helperText: l10n.domePanelAzimuthRange,
                    ),
                  ),
                ),
                FilledButton(
                  onPressed: busy ? null : _slew,
                  child: Text(l10n.domePanelSlew),
                ),
                if (caps?.canSyncAzimuth ?? false)
                  OutlinedButton(
                    onPressed: busy ? null : _sync,
                    child: Text(l10n.deviceSync),
                  ),
              ],
            ),
          ),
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

  void _slew() {
    final messenger = ScaffoldMessenger.of(context);
    // ASCOM azimuth is [0, 360) — 360° ≡ 0° (North), so 360 is rejected (matches
    // the daemon's IsAzimuthOutOfRange).
    final v = context.l10n.readNumber(_az.text);
    if (v == null || v < 0 || v >= 360) {
      messenger.showSnackBar(
        SnackBar(content: Text(context.l10n.domePanelEnterAzimuth)),
      );
      return;
    }
    _move(DomeTarget.turn(v));
  }

  Future<void> _sync() async {
    final messenger = ScaffoldMessenger.of(context);
    // Same [0, 360) rule as _slew — sync re-labels the current position, no motion.
    final v = context.l10n.readNumber(_az.text);
    if (v == null || v < 0 || v >= 360) {
      messenger.showSnackBar(
        SnackBar(content: Text(context.l10n.domePanelEnterAzimuth)),
      );
      return;
    }
    await _run(
      context,
      context.l10n.actionSyncIt,
      () => ref.read(domeProvider.notifier).syncToAzimuth(v),
    );
  }

  /// What moves the dome goes through the shared command: it asks first while
  /// a plan is on the rig, and says so when the dome does not move.
  void _move(DomeTarget target) {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    ref
        .read(domeCommandProvider.notifier)
        .request(
          target,
          by: this,
          onRefused: (refusal, error) => messenger.showSnackBar(
            refusal == DeviceCommandRefusal.busy
                ? SnackBar(content: Text(l10n.filterDropdownBusy))
                : SnackBar(
                    content: Text(
                      error == null
                          ? l10n.deviceCouldntMoveDome
                          : '${l10n.deviceCouldntMoveDome}: '
                                '${failureReason(l10n, error)}',
                    ),
                    backgroundColor: AraColors.accentError,
                  ),
          ),
        );
  }
}
