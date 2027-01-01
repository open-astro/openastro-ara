import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/equipment_device_status.dart';
import '../../models/switch_device.dart';
import '../../state/equipment/camera_state.dart';
import '../../state/equipment/dome_state.dart';
import '../../state/equipment/filter_wheel_state.dart';
import '../../state/equipment/flat_panel_state.dart';
import '../../state/equipment/focuser_state.dart';
import '../../state/equipment/live_reading.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/equipment/rotator_state.dart';
import '../../state/equipment/safety_monitor_state.dart';
import '../../state/equipment/switch_state.dart';
import '../../state/equipment/weather_state.dart';
import '../../state/faults/faults_state.dart';
import '../../state/guider/guider_state.dart' show guiderStatusProvider;
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../state/settings/settings_nav.dart';
import '../../state/ws/ws_providers.dart';
import '../../theme/ara_colors.dart';
import '../../l10n/l10n.dart';
import '../equipment_chip.dart';
import 'equipment_glyphs.dart';
import '../status_indicator.dart';
import 'guider_chip.dart';

/// Maps a single-instance device's resolved status to the top-bar chip's dot.
/// Pure → unit-testable. Connected → green (blinking green while exposing, slewing
/// or moving),
/// connecting → info, waiting → waiting, error → error, disconnected/unknown/null → grey.
StatusLevel equipmentStatusLevel(EquipmentDeviceStatus? status) {
  if (status == null) return StatusLevel.disconnected;
  return switch (status.connectionState) {
    EquipmentConnectionState.connected =>
      status.isBusy ? StatusLevel.active : StatusLevel.connected,
    EquipmentConnectionState.connecting => StatusLevel.info,
    EquipmentConnectionState.waiting => StatusLevel.waiting,
    EquipmentConnectionState.error => StatusLevel.error,
    EquipmentConnectionState.disconnected ||
    EquipmentConnectionState.unknown =>
      StatusLevel.disconnected,
  };
}

/// The dot of a reading that may be old: grey with no link to the rig, red when
/// the device does not answer, blue until a new rig's first read is in, else
/// [level], the one of its state.
StatusLevel readingLevel(OldReading? old, StatusLevel level) => switch (old) {
  OldReading.linkDown => StatusLevel.disconnected,
  OldReading.readFailed => StatusLevel.error,
  OldReading.unread => StatusLevel.info,
  null => level,
};

/// Maps a device's async status (any [EquipmentDeviceStatus] subtype) to the
/// chip dot: loading → info (a connect/poll is in flight), error → error,
/// resolved → [equipmentStatusLevel]. Generic so each call site can hand it the
/// device's own `AsyncValue<XStatus?>` without an unsafe cast.
StatusLevel equipmentChipLevel<T extends EquipmentDeviceStatus>(
        AsyncValue<T?> async) =>
    async.when(
      data: (s) => equipmentStatusLevel(s),
      loading: () => StatusLevel.info,
      error: (_, _) => StatusLevel.error,
    );

/// The §25.3 top-bar equipment chips, the most used first (Camera, Mount,
/// Guider, Focuser), then the rest in device-type order: each shows live
/// connection status (green dot when connected) and, on tap, jumps to that
/// device's Settings panel to connect/control it. GUIDE keeps its bespoke
/// [GuiderChip] (own status type; it opens the guider panel too); SW is multi-instance.
class TopEquipmentChips extends StatelessWidget {
  const TopEquipmentChips({super.key, this.direction = Axis.horizontal});

  /// A row in the top bar; a column down the side on a phone-width window.
  final Axis direction;

  /// How many chips [build] lays out, for the room a named row needs.
  static const int count = 11;

  /// The Settings panel each chip opens, in the chips' order.
  static const List<String> panels = [
    'eq.camera',
    'eq.mount',
    'eq.guider',
    'eq.focuser',
    'eq.filterwheel',
    'eq.rotator',
    'eq.flat',
    'eq.switch',
    'eq.weather',
    'eq.safety',
    'eq.dome',
  ];

  /// Each device's state in the chips' order, its faults included. The last one
  /// known while the link to the rig is down.
  static List<StatusLevel> levels(WidgetRef ref) {
    final faults = ref.watch(activeFaultsProvider);
    StatusLevel of(StatusLevel level, Set<String> types) =>
        blendFaultLevel(level, faults.worstFor(types));
    return [
      of(equipmentChipLevel(ref.watch(cameraStatusProvider)), const {'camera'}),
      of(equipmentChipLevel(ref.watch(mountProvider)), const {'telescope'}),
      guiderChipLevel(ref.watch(guiderStatusProvider)),
      of(equipmentChipLevel(ref.watch(focuserProvider)), const {'focuser'}),
      of(
        equipmentChipLevel(ref.watch(filterWheelProvider)),
        const {'filterwheel'},
      ),
      of(equipmentChipLevel(ref.watch(rotatorProvider)), const {'rotator'}),
      of(
        equipmentChipLevel(ref.watch(flatPanelProvider)),
        const {'covercalibrator', 'flatdevice'},
      ),
      of(
        switchChipLevel(
          ref.watch(switchListProvider),
          acting: ref.watch(switchActingProvider),
        ),
        const {'switch'},
      ),
      of(
        equipmentChipLevel(ref.watch(weatherProvider)),
        const {'observingconditions'},
      ),
      of(
        equipmentChipLevel(ref.watch(safetyMonitorProvider)),
        const {'safetymonitor'},
      ),
      of(equipmentChipLevel(ref.watch(domeProvider)), const {'dome'}),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final chips = this.chips(context);
    // Tiles carry their own margins, and gear that is not there takes no room.
    if (EquipmentChipTiles.maybeOf(context) != null) {
      return Wrap(children: chips);
    }
    return Flex(
      direction: direction,
      mainAxisSize: MainAxisSize.min,
      children: chips,
    );
  }

  /// The chips by themselves, for a row that shows only some of them.
  List<Widget> chips(BuildContext context) {
    // Simple Mode's strip has its own icons and names; the full UI keeps its own.
    final simple = EquipmentChipHideDisconnected.of(context);
    return <Widget>[
        EquipmentStatusChip(
            icon: Icons.camera_alt,
            label: simple
                ? context.l10n.deviceCamera
                : context.l10n.equipmentChipName('camera'),
            tileLabel: context.l10n.shellSectionCamera,
            panelId: 'eq.camera',
            device: EquipmentDeviceType.camera,
            faultTypes: const {'camera'},
            watchLevel: (ref) => equipmentChipLevel(ref.watch(cameraStatusProvider))),
        EquipmentStatusChip(
            icon: Icons.public,
            glyph: const EquipmentGlyph.telescope(color: AraColors.textPrimary),
            label: context.l10n.equipmentChipName('mount'),
            tileLabel: context.l10n.shellSectionMount,
            panelId: 'eq.mount',
            device: EquipmentDeviceType.mount,
            faultTypes: const {'telescope'},
            watchLevel: (ref) => equipmentChipLevel(ref.watch(mountProvider))),
        const GuiderChip(),
        EquipmentStatusChip(
            icon: simple ? Icons.center_focus_strong : Icons.adjust,
            label: context.l10n.equipmentChipName('focuser'),
            tileLabel: context.l10n.shellSectionFocuser,
            panelId: 'eq.focuser',
            device: EquipmentDeviceType.focuser,
            faultTypes: const {'focuser'},
            watchLevel: (ref) => equipmentChipLevel(ref.watch(focuserProvider))),
        EquipmentStatusChip(
            icon: Icons.filter_alt,
            glyph: const EquipmentGlyph.filterWheel(color: AraColors.textPrimary),
            label: context.l10n.equipmentChipName('filterWheel'),
            tileLabel: context.l10n.shellFilterWheel,
            panelId: 'eq.filterwheel',
            device: EquipmentDeviceType.filterWheel,
            faultTypes: const {'filterwheel'},
            watchLevel: (ref) => equipmentChipLevel(ref.watch(filterWheelProvider))),
        EquipmentStatusChip(
            icon: Icons.rotate_right,
            label: context.l10n.equipmentChipName('rotator'),
            tileLabel: context.l10n.shellRotator,
            panelId: 'eq.rotator',
            device: EquipmentDeviceType.rotator,
            faultTypes: const {'rotator'},
            watchLevel: (ref) => equipmentChipLevel(ref.watch(rotatorProvider))),
        EquipmentStatusChip(
            icon: Icons.wb_sunny,
            glyph: simple ? const EquipmentGlyph.flatPanel(color: AraColors.textPrimary) : null,
            label: context.l10n.equipmentChipName('flatPanel'),
            tileLabel: context.l10n.shellFlatPanel,
            panelId: 'eq.flat',
            device: EquipmentDeviceType.flatPanel,
            // One physical device under two wire tokens (the reconnector
            // grouping) — the chip listens on both.
            faultTypes: const {'covercalibrator', 'flatdevice'},
            watchLevel: (ref) =>
                equipmentChipLevel(ref.watch(flatPanelProvider))),
        simple
            ? SwitchStatusChip(icon: Icons.toggle_on, label: context.l10n.shellSwitches, tileLabel: context.l10n.shellSwitches)
            : SwitchStatusChip(icon: Icons.power, label: context.l10n.equipmentChipName('switchDevice')),
        EquipmentStatusChip(
            icon: Icons.cloud_outlined,
            label: context.l10n.equipmentChipName('weather'),
            tileLabel: context.l10n.shellWeather,
            panelId: 'eq.weather',
            device: EquipmentDeviceType.weather,
            faultTypes: const {'observingconditions'},
            watchLevel: (ref) => equipmentChipLevel(ref.watch(weatherProvider))),
        EquipmentStatusChip(
            icon: simple ? Icons.verified_user : Icons.shield_outlined,
            label: context.l10n.equipmentChipName('safetyMonitor'),
            tileLabel: context.l10n.shellSafetyMonitor,
            panelId: 'eq.safety',
            device: EquipmentDeviceType.safetyMonitor,
            faultTypes: const {'safetymonitor'},
            watchLevel: (ref) => equipmentChipLevel(ref.watch(safetyMonitorProvider))),
        EquipmentStatusChip(
            icon: Icons.home_outlined,
            glyph: simple ? const EquipmentGlyph.dome(color: AraColors.textPrimary) : null,
            label: context.l10n.equipmentChipName('dome'),
            tileLabel: context.l10n.shellDome,
            panelId: 'eq.dome',
            device: EquipmentDeviceType.dome,
            faultTypes: const {'dome'},
            watchLevel: (ref) => equipmentChipLevel(ref.watch(domeProvider))),
    ];
  }
}

/// A top-bar equipment status chip: [watchLevel] watches the device's status
/// provider (called in build, so the watch registers a dependency) and maps it
/// to the dot; on tap it jumps to the device's Settings panel. One widget serves
/// every single-instance device — mirroring [GuiderChip], which is bespoke only
/// because the guider has its own status type.
///
/// [faultTypes] are the device's `DeviceType` wire tokens in the §42 fault
/// channel; a standing fault on any of them blends into the dot worst-of, so a
/// mid-episode red (or an advisory amber) shows even while the polled
/// connection status still reads healthy.
class EquipmentStatusChip extends ConsumerWidget {
  final IconData icon;
  final Widget? glyph;
  final String label;

  /// The name on the phone's Gear panel ([EquipmentChip.tileLabel]).
  final String? tileLabel;
  final String panelId;
  final EquipmentDeviceType device;
  final StatusLevel Function(WidgetRef ref) watchLevel;
  final Set<String> faultTypes;

  const EquipmentStatusChip({
    super.key,
    required this.icon,
    this.glyph,
    required this.label,
    this.tileLabel,
    required this.panelId,
    required this.device,
    required this.watchLevel,
    this.faultTypes = const <String>{},
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Stale-guard: while the server link is down the last device status can't be
    // trusted — show the dot grey (disconnected) instead of a false green.
    final level = ref.watch(serverLinkUpProvider)
        ? blendFaultLevel(watchLevel(ref),
            ref.watch(activeFaultsProvider).worstFor(faultTypes))
        : StatusLevel.disconnected;
    return EquipmentChip(
      icon: icon,
      glyph: glyph,
      label: label,
      tileLabel: tileLabel,
      status: level,
      waiting: context.l10n.equipmentWaiting(device.name),
      onTap: () => openSettingsPanel(ref, panelId),
    );
  }
}

/// Maps the multi-instance Switch list to the chip dot: busy (amber) while an
/// action — a connect/disconnect or a port write — is in flight ([acting], the
/// §25.3 derived signal, since the daemon reports no per-port actuation state),
/// else connected (green) when *any* switch is connected, else error (red) when
/// any device is in an error state (a failed auto-connect — matches how the
/// single-instance chips surface a device error, so SW turns red alongside them
/// instead of reading a misleading grey), else waiting when the rig waits for
/// any, else disconnected; loading → info,
/// list-fetch error → error. Pure → unit-testable.
StatusLevel switchChipLevel(AsyncValue<List<SwitchDevice>> async,
        {bool acting = false}) =>
    async.when(
      data: (list) => acting
          ? StatusLevel.changing
          : list.any((s) => s.isConnected)
              ? StatusLevel.connected
              : list.any((s) => s.connectionState == SwitchConnectionState.error)
                  ? StatusLevel.error
                  : list.any((s) => s.isWaiting)
                  ? StatusLevel.waiting
                  : StatusLevel.disconnected,
      loading: () => StatusLevel.info,
      error: (_, _) => StatusLevel.error,
    );

/// The Switch top-bar chip. Switch is multi-instance (a list of devices, each
/// with its own connection), so it shows connected when *any* switch is connected.
class SwitchStatusChip extends ConsumerWidget {
  final IconData icon;
  final String label;
  final String? tileLabel;
  const SwitchStatusChip({
    super.key,
    required this.icon,
    required this.label,
    this.tileLabel,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(serverLinkUpProvider)
        ? blendFaultLevel(
            switchChipLevel(ref.watch(switchListProvider),
                acting: ref.watch(switchActingProvider)),
            ref.watch(activeFaultsProvider).worstFor(const {'switch'}))
        : StatusLevel.disconnected;
    return EquipmentChip(
      icon: icon,
      label: label,
      tileLabel: tileLabel,
      status: level,
      waiting: context.l10n.equipmentWaiting(
        EquipmentDeviceType.switchDevice.name,
      ),
      onTap: () => openSettingsPanel(ref, 'eq.switch'),
    );
  }
}
