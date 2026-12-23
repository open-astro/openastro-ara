import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart' show HapticFeedback, LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/camera_status.dart' show CameraStatus, DewHeaterRef;
import '../../models/equipment_device_status.dart';
import '../../services/equipment_driver_api.dart';
import '../../models/filter_wheel_status.dart';
import '../../models/dome_status.dart';
import '../../models/focuser_status.dart';
import '../../models/switch_device.dart';
import '../../models/weather_status.dart';
import '../../widgets/equipment/device_driver_rows.dart';
import '../../widgets/equipment/ask_before_gear_moves.dart';
import '../../widgets/equipment/cooling_fan_picker.dart';
import '../../widgets/equipment/pose_solve_check.dart';
import '../../widgets/settings/section_load_state.dart';
import '../../widgets/simple/filter_wheel.dart';
import '../../state/equipment/camera_state.dart';
import '../../models/guider_status.dart';
import '../../models/mount_status.dart';
import '../../state/equipment/filter_wheel_state.dart';
import '../../state/equipment/filter_wheel_command_state.dart';
import '../../state/equipment/dome_state.dart';
import '../../state/equipment/dome_shutter_state.dart';
import '../../state/equipment/flat_panel_state.dart';
import '../../state/equipment/focuser_state.dart';
import '../../state/equipment/rotator_command_state.dart';
import '../../state/equipment/rotator_state.dart';
import '../../state/equipment/safety_monitor_state.dart';
import '../../state/equipment/switch_state.dart';
import '../../state/equipment/weather_state.dart';
import '../../state/guider/guider_equipment_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/settings/cooling_fan_state.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../state/settings/phd2_settings_state.dart';
import '../../state/focus/autofocus_live_state.dart';
import '../../state/focus/focus_presets.dart';
import '../../state/settings/autofocus_settings_state.dart';
import '../../state/imaging/exposure_state.dart';
import '../../state/equipment/mount_hold_state.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/imaging/main_camera_state.dart';
import '../../state/equipment/mount_home_state.dart';
import '../../state/polar_align/polar_align_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/settings/safety_policies_state.dart';
import '../../state/settings/settings_nav.dart'
    show highlightedSettingProvider, openSettingsPanel;
import '../../state/profile_management_state.dart';
import '../../state/settings/imaging_defaults_state.dart';
import '../../state/settings/loaded_section.dart';
import '../../state/app_locale_state.dart';
import '../../state/simple_messages_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/sky_tonight.dart' show moonPhase;
import '../../widgets/equipment/equipment_status_chip.dart'
    show switchChipLevel;
import '../../widgets/equipment/switch_port_layout.dart'
    show
        SwitchPortKind,
        classifySwitchPort,
        findModePort,
        isAutoRegulating,
        isDewModePort,
        snapToSwitchStep,
        switchPortUnit,
        switchSliderDivisions,
        usableSwitchStep;
import '../../widgets/equipment/equipment_glyphs.dart' show EquipmentGlyph;
import '../../widgets/status_indicator.dart' show StatusBlink, StatusDot;
import 'simple_preview_panel.dart' show SimpleStopSquare, kSimpleText;
import 'companion_portrait_shell.dart' show kSidewaysPanelWidth;
import 'phone_sheet.dart';
import 'sideways_rows.dart';
import 'simple_shell.dart' show SimpleSegment, SimpleSegments, simpleRailScale;
import 'simple_mount_controls.dart';
import 'simple_mount_limits.dart';
import '../../util/tracking_rate_words.dart';
import '../../util/friendly_error.dart';
import '../../widgets/imaging/guider_advanced_dialog.dart'
    show GuiderAdvancedPanel;
import '../../widgets/page_with_stop.dart' show AraPageRoute;
import '../../widgets/adaptive_controls.dart';
import '../../widgets/equipment/mount_home_question.dart';
import '../../widgets/equipment/mount_pointing_readout.dart';

/// One window per device in Simple Mode (design/briefs/simple-mode-settings.md):
/// the same widget opens from the device's dot in the top bar and as its page
/// in Settings. Bare minimum, no Connect / Disconnect (Settings › Devices has
/// those).

/// The status dot and "Type · name" every device window starts with.
class SimpleDeviceHeader extends StatelessWidget {
  const SimpleDeviceHeader({super.key, required this.type, this.status});

  final String type;
  final EquipmentDeviceStatus? status;

  @override
  Widget build(BuildContext context) {
    final s = status;
    return _WindowHeader(
      dot: simpleDeviceDot(s),
      title: s == null || s.name.isEmpty ? type : '$type · ${s.name}',
    );
  }
}

/// A device's state as its window's dot.
StatusDot simpleDeviceDot(EquipmentDeviceStatus? s) => StatusDot(
  color: switch (s?.connectionState) {
    EquipmentConnectionState.connected => AraColors.accentConnected,
    EquipmentConnectionState.connecting ||
    EquipmentConnectionState.waiting => AraColors.accentInfo,
    EquipmentConnectionState.error => AraColors.accentError,
    _ => AraColors.textDisabled,
  },
  ring: (s?.isConnecting ?? false) || (s?.isWaiting ?? false),
);

/// The guider's, whose states are its own.
StatusDot simpleGuiderDot(GuiderConnectionState? state) => StatusDot(
  color: switch (state) {
    GuiderConnectionState.connected => AraColors.accentConnected,
    GuiderConnectionState.connecting ||
    GuiderConnectionState.waiting => AraColors.accentInfo,
    GuiderConnectionState.error => AraColors.accentError,
    _ => AraColors.textDisabled,
  },
  ring:
      state == GuiderConnectionState.connecting ||
      state == GuiderConnectionState.waiting,
);

class _WindowHeader extends StatelessWidget {
  const _WindowHeader({required this.dot, required this.title});

  final Widget dot;
  final String title;

  // An upright phone's sheet has the device's name and state on it.
  @override
  Widget build(BuildContext context) => PhoneLook.of(context)
      ? const SizedBox.shrink()
      : Row(
          spacing: AraSpace.s8,
          children: [
            dot,
            Expanded(
              child: Text(
                title,
                style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        );
}

/// Under the header of a window whose device is not connected: that it connects,
/// that the rig waits for it (#1901), or neither.
class SimpleNotConnected extends StatelessWidget {
  const SimpleNotConnected(this.device, this.state, {super.key});

  final EquipmentDeviceType device;
  final EquipmentConnectionState? state;

  @override
  Widget build(BuildContext context) => Text(
    switch (state) {
      EquipmentConnectionState.connecting => context.l10n.deviceConnecting,
      EquipmentConnectionState.waiting =>
        '${context.l10n.equipmentWaiting(device.name)}. '
            '${context.l10n.equipmentWaitingDetail}',
      _ => context.l10n.deviceNotConnected,
    },
    style: AraText.caption,
  );
}

/// A °C value as the windows show it: a real minus sign, no ".0".
String simpleCelsius(double c) {
  final rounded = c == c.roundToDouble()
      ? c.toStringAsFixed(0)
      : c.toStringAsFixed(1);
  return '${rounded.replaceFirst('-', '−')} °C';
}

/// A focus offset in steps as Simple Mode shows it: signed, a real minus.
String simpleSigned(int steps) =>
    steps > 0 ? '+$steps' : '$steps'.replaceFirst('-', '−');

/// The camera's window: the cooler (On / Off), its target and what the
/// sensor reads now. The target is the profile's, so plans cool to it too.
class SimpleCameraWindow extends ConsumerStatefulWidget {
  const SimpleCameraWindow({super.key, this.inSettings = false});

  /// In Settings the window ends with the camera's versions; the short one
  /// from the dot leaves them out.
  final bool inSettings;

  /// The target slider's range and step (user, 2026-11-03: a stepped slider).
  static const double targetMin = -40, targetMax = 10, targetStep = 5;

  @override
  ConsumerState<SimpleCameraWindow> createState() => _SimpleCameraWindowState();
}

class _SimpleCameraWindowState extends ConsumerState<SimpleCameraWindow> {
  // While a thumb is held: the value it shows, sent only on letting go.
  double? _dragTarget;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(cameraStatusProvider).value;
    // Null until the profile's copy is in from the rig (ADR 0015): On then
    // sends no target and the target row says the setting is not loaded.
    final defaults = ref.watch(imagingDefaultsProvider);
    final target = _dragTarget ?? defaults.value?.coolerTargetC;
    final sideways = PhoneLook.sidewaysOf(context);
    final children = <Widget>[
      SimpleDeviceHeader(type: context.l10n.deviceCamera, status: s),
    ];
    if (s == null || !s.isConnected) {
      children.add(
        SimpleNotConnected(EquipmentDeviceType.camera, s?.connectionState),
      );
    } else {
      final caps = s.capabilities;
      final now = [
        if (s.ccdTemperature != null) simpleCelsius(s.ccdTemperature!),
        if (s.coolerPowerPct != null)
          context.l10n.devicePowerPercent(s.coolerPowerPct!.round()),
      ].join(' · ');
      // What the sensor reads, first; sideways in the panel's header, when it
      // has the room.
      if (now.isNotEmpty &&
          (widget.inSettings || simpleCameraReading(context, s) == null)) {
        children.add(
          _row(
            'Current temperature',
            context.l10n.deviceCurrentTemperature,
            Text(now, style: kSimpleText),
          ),
        );
      }
      if (caps == null || !caps.hasCooler) {
        children.add(
          _row(
            'Cooler',
            context.l10n.deviceCooler,
            Text(context.l10n.deviceNoCooler, style: kSimpleText),
          ),
        );
      } else {
        children.add(
          _row(
            'Cooler',
            context.l10n.deviceCooler,
            _OnOff(
              id: 'simple-camera-cooler',
              on: s.coolerSwitchedOn,
              onChanged: (on) => _run(
                () => ref
                    .read(cameraStatusProvider.notifier)
                    .setCooler(on, targetTemperatureC: on ? target : null),
              ),
            ),
          ),
        );
        // #2076 — switched on, but the camera does not run it (no 12 V).
        if (s.coolerNotResponding) {
          children.add(
            Text(
              context.l10n.simpleCoolerNotResponding,
              key: const Key('simple-camera-cooler-not-responding'),
              style: AraText.caption.copyWith(color: AraColors.accentWarning),
            ),
          );
        }
        // The target only while the cooler is on (On cools to the profile's).
        if (caps.canSetTemperature && s.coolerOn && target == null) {
          children.add(
            SectionNotLoaded(
              section: defaults,
              padding: EdgeInsets.zero,
              onRetry: _reloadDefaults,
            ),
          );
        } else if (caps.canSetTemperature && s.coolerOn && target != null) {
          const lo = SimpleCameraWindow.targetMin,
              hi = SimpleCameraWindow.targetMax;
          final slider = AdaptiveSlider(
            key: const Key('simple-camera-target'),
            min: lo,
            max: hi,
            divisions: ((hi - lo) / SimpleCameraWindow.targetStep).round(),
            value: target.clamp(lo, hi),
            label: simpleCelsius(target),
            onChanged: (v) => setState(() => _dragTarget = v),
            onChangeEnd: (v) {
              setState(() => _dragTarget = null);
              _setTarget(v, s.coolerOn);
            },
          );
          if (sideways) {
            children.add(
              SideSlide(
                label: context.l10n.deviceTargetShort,
                value: simpleCelsius(target),
                widest: simpleCelsius(lo),
                slider: slider,
              ),
            );
          } else {
            children
              ..add(
                _row(
                  'Target',
                  context.l10n.deviceTarget,
                  Text(simpleCelsius(target), style: kSimpleText),
                ),
              )
              ..add(slider);
          }
        }
      }
      if (caps != null && caps.hasCooler && sideways) {
        children.add(const PhoneLines(children: [_FanRow()]));
      } else if (caps != null && caps.hasCooler) {
        children.addAll([
          const Divider(height: AraSpace.s16),
          const ProfileCoolingFanPicker(style: kSimpleText),
        ]);
      }
      // The camera's own heater, when the rig paired one by serial (#1663).
      if (s.dewHeater != null) {
        children.add(_DewHeaterRow(heater: s.dewHeater!));
      }
      // The camera's gain, shared with Preview's chip.
      children.add(
        SimpleGainSlider(
          id: 'simple-camera-gain',
          value: ref.watch(exposureControllerProvider).gain,
          onSet: _setGain,
        ),
      );
    }
    // In Settings, the versions the rig reports (support asks), set out like
    // Rig's.
    if (widget.inSettings) {
      children.addAll(
        _versions(context, ref.watch(deviceDriverProvider('camera')).value),
      );
    }
    if (sideways) {
      return _SideBody(
        key: const Key('simple-device-camera'),
        groups: _sideGroups(children),
      );
    }
    return PanelLines(
      key: const Key('simple-device-camera'),
      // Tight: each row is already 44 pt, and a slider sits under its row.
      lines: children,
    );
  }

  /// Set once: the profile keeps it (plans cool to it), and a running cooler
  /// follows it at once.
  /// A target the rig did not save (not loaded, changed elsewhere, refused)
  /// says why and leaves the cooler where it is.
  Future<void> _setTarget(double celsius, bool coolerOn) async {
    // The slider shows only over a loaded copy (see build).
    final current = ref.read(imagingDefaultsProvider).value;
    if (current == null ||
        !ImagingDefaultsNotifier.validCoolerTargetC(celsius) ||
        celsius == current.coolerTargetC) {
      return;
    }
    final notify = userNotifier(context, origin: SimpleStatusOrigin.camera);
    final l10n = context.l10n;
    try {
      // Not loaded: one more load first, else refused with nothing sent. A
      // failed save puts the rig's copy back; a 412 reloads it.
      await ref
          .read(imagingDefaultsProvider.notifier)
          .changeAndSave((c) => c.copyWith(coolerTargetC: celsius));
    } catch (e) {
      notify(
        l10n.deviceCouldntSaveTarget,
        detail: e is SectionNotLoadedException || e is SectionConflictException
            ? e.toString()
            : failureReason(l10n, e),
        error: true,
      );
      return;
    }
    if (coolerOn && mounted) {
      await _run(
        () => ref
            .read(cameraStatusProvider.notifier)
            .setCooler(true, targetTemperatureC: celsius),
      );
    }
  }

  /// Retry for the not-loaded target row.
  void _reloadDefaults() {
    final api = ref.read(profileApiProvider);
    if (api != null) ref.read(imagingDefaultsProvider.notifier).load(api);
  }

  /// The camera's gain, the same one Preview's chip sets (a plan starts from
  /// it and keeps its own).
  void _setGain(int gain) =>
      ref.read(exposureControllerProvider.notifier).setGain(gain);

  Future<void> _run(Future<bool> Function() action) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.camera);
    final l10n = context.l10n;
    try {
      if (!await action()) _sayBusy(ref, l10n);
    } catch (e) {
      notify(
        l10n.deviceCouldntChangeCooler,
        detail: failureReason(l10n, e),
        error: true,
      );
    }
  }

  static Widget _row(String id, String label, Widget value) =>
      simpleWindowRow(label, value, id: id);
}

/// What a device does now, for the header of its panel on a sideways phone.
/// Null: the header has its name.
String? simpleDeviceDoing(BuildContext context, EquipmentDeviceStatus? s) =>
    switch (s) {
      CameraStatus() => simpleCameraReading(context, s),
      MountStatus(parked: true) => context.l10n.deviceParked,
      MountStatus(tracking: true) => context.l10n.deviceTracking,
      DomeStatus(isBusy: false, runtimeState: != 'error') =>
        s.shutterOpen ? context.l10n.deviceOpen : context.l10n.deviceClosed,
      _ => null,
    };

/// What the sensor reads now ("−10 °C · 34 % power") for the header of the
/// Camera panel on a sideways phone. Null where it doesn't fit beside the name
/// (large text, a longer language) or there is nothing to say: the panel then
/// has it on a line of its own.
String? simpleCameraReading(BuildContext context, CameraStatus? s) {
  if (s == null || !s.isConnected || !PhoneLook.sidewaysOf(context)) {
    return null;
  }
  final l10n = context.l10n;
  final line = [
    if (s.ccdTemperature != null) simpleCelsius(s.ccdTemperature!),
    if (s.coolerPowerPct != null)
      l10n.devicePowerPercent(s.coolerPowerPct!.round()),
  ].join(' · ');
  if (line.isEmpty) return null;
  double wide(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  // The header's margins, the gaps and the close button.
  const rest = AraSpace.s16 + AraSpace.s12 + AraSpace.s8 + 44 + AraSpace.s4 + 4;
  final room = kSidewaysPanelWidth * simpleRailScale(context) - rest;
  return wide(l10n.deviceCamera, PhoneSheetHeader.titleStyle) +
              wide(line, kSimpleUnit) <=
          room
      ? line
      : null;
}

/// A device's panel on a sideways phone: [groups] of lines one under the other,
/// or a [PhoneSplit], which puts a drawn control beside its lines.
class _SideBody extends StatelessWidget {
  const _SideBody({super.key, required this.groups});

  final List<Widget> groups;

  /// The least two columns need at 1x text. The device's own page in Settings
  /// has only what the list of pages leaves it.
  static const double _two = 440;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) => PhoneLook(
      sideways: true,
      columns:
          room.maxWidth < MediaQuery.textScalerOf(context).scale(_two) ? 1 : 2,
      child: PhoneLines(gap: AraSpace.s8, children: groups),
    ),
  );
}

/// Stop, right under the rows that started a move, while [onStop] is given and
/// the panel is one column: the Stop in the dial or the pad is then a scroll
/// away. Nothing at all beside it, in two columns.
class _StopBelow extends StatelessWidget {
  const _StopBelow({super.key, required this.onStop});

  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) => PhoneCell(
    padding: const EdgeInsets.all(AraSpace.s8),
    child: onStop == null || PhoneLook.columnsOf(context) > 1
        ? const SizedBox.shrink()
        : SizedBox(
            width: double.infinity,
            child: SimpleWindowButton(
              label: context.l10n.deviceStop,
              fill: AraColors.emergencyStop,
              onTap: onStop,
            ),
          ),
  );
}

/// What a device's own page in Settings adds on a sideways phone, a group for
/// what stood under each divider.
List<Widget> _sideGroups(Iterable<Widget> lines) {
  final groups = <List<Widget>>[[]];
  for (final line in lines) {
    if (line is SimpleDeviceHeader || line is _WindowHeader) continue;
    line is Divider ? groups.add([]) : groups.last.add(line);
  }
  return [
    for (final g in groups)
      if (g.isNotEmpty) PhoneGroup(rows: sideLines(g)),
  ];
}

/// The cooling fan on a sideways phone: the one chosen, and the choice in place
/// under it. Not in from the rig, or changed there: what the picker says.
class _FanRow extends ConsumerWidget {
  const _FanRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final section = ref.watch(coolingFanProvider);
    final fan = section.value;
    const picker = PhoneCell(
      padding: EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: ProfileCoolingFanPicker(style: kSimpleText, named: false),
    );
    if (fan == null || section.conflict) {
      return const PhoneCell(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: ProfileCoolingFanPicker(style: kSimpleText),
      );
    }
    final port = [
      for (final d
          in ref.watch(switchListProvider).value ?? const <SwitchDevice>[])
        if (d.isConnected && d.deviceId == fan.deviceId)
          for (final p in d.ports)
            if (p.id == fan.portId) p.label,
    ].firstOrNull;
    return SideFold(
      key: const Key('simple-camera-fan'),
      label: l10n.coolingFan,
      value: fan.isNone ? l10n.coolingFanNone : port ?? l10n.deviceNotConnected,
      children: const [picker],
    );
  }
}

/// The Camera window's Dew heater (#1663): the heater switch the rig paired
/// with the main camera, as On / Off for an on/off port, else a slider with
/// its level. Shown while that switch is connected and the port writable;
/// the level and range come from the switch list, and a write goes through
/// the Switches window's path (`switchListProvider`), rounded alike.
class _DewHeaterRow extends ConsumerStatefulWidget {
  const _DewHeaterRow({required this.heater});

  final DewHeaterRef heater;

  @override
  ConsumerState<_DewHeaterRow> createState() => _DewHeaterRowState();
}

class _DewHeaterRowState extends ConsumerState<_DewHeaterRow> {
  /// The value asked, until the rig answers: the control shows it meanwhile.
  double? _asked;

  /// A slider being dragged, and where.
  double? _drag;

  @override
  void initState() {
    super.initState();
    // The list has no live updates: read it fresh as the row appears.
    Future.microtask(() {
      if (mounted) ref.read(switchListProvider.notifier).refresh();
    });
  }

  SwitchPort? _port(List<SwitchDevice> devices) {
    for (final d in devices) {
      if (!d.isConnected || d.deviceId != widget.heater.deviceId) continue;
      for (final p in d.ports) {
        if (p.id == widget.heater.portId && p.canWrite && p.max > p.min) {
          return p;
        }
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = _port(ref.watch(switchListProvider).value ?? const []);
    if (p == null) return const SizedBox.shrink();
    final busy = _asked != null;
    final shown = (_drag ?? _asked ?? p.value).clamp(p.min, p.max);
    final level = _switchPercent(p, simpleSwitchRound(p, shown));
    final Widget control;
    if (p.isBoolean) {
      control = Semantics(
        label: l10n.deviceDewHeater,
        value: shown >= 0.5 ? l10n.deviceOn : l10n.deviceOff,
        container: true,
        child: Opacity(
          opacity: busy ? AraOpacity.locked : 1,
          child: _OnOff(
            id: 'simple-camera-dewheater',
            on: shown >= 0.5,
            enabled: !busy,
            onChanged: (on) => _write(p, on ? p.max : p.min),
          ),
        ),
      );
    } else {
      final slider = Slider(
        key: const Key('simple-camera-dewheater'),
        min: p.min,
        max: p.max,
        divisions: usableSwitchStep(p) == null
            ? null
            : switchSliderDivisions(p),
        value: shown,
        semanticFormatterCallback: (x) =>
            _switchPercent(p, simpleSwitchRound(p, x)),
        onChanged: (x) => setState(() => _drag = x),
        onChangeEnd: (x) {
          setState(() => _drag = null);
          _write(p, x);
        },
      );
      if (PhoneLook.sidewaysOf(context)) {
        return Opacity(
          opacity: busy ? AraOpacity.locked : 1,
          child: IgnorePointer(
            ignoring: busy,
            child: SideSlide(
              label: l10n.deviceDewHeater,
              value: level,
              widest: '100 %',
              valueKey: const Key('simple-camera-dewheater-level'),
              slider: slider,
            ),
          ),
        );
      }
      control = SizedBox(
        width: kSimpleWindowControlWidth,
        child: Row(
          children: [
            Expanded(
              child: Opacity(
                opacity: busy ? AraOpacity.locked : 1,
                child: IgnorePointer(
                  ignoring: busy,
                  // Merged, so the adjustable node is named "Dew heater".
                  child: MergeSemantics(
                    child: Semantics(
                      label: l10n.deviceDewHeater,
                      child: slider,
                    ),
                  ),
                ),
              ),
            ),
            // The slider already reads its level to a screen reader.
            ExcludeSemantics(
              child: simpleSliderLevel(
                context,
                level,
                key: const Key('simple-camera-dewheater-level'),
              ),
            ),
          ],
        ),
      );
    }
    return simpleWindowRow(
      l10n.deviceDewHeater,
      control,
      id: 'dewheater',
      labelInControl: true,
    );
  }

  Future<void> _write(SwitchPort p, double value) async {
    final v = simpleSwitchRound(p, value);
    final l10n = context.l10n;
    final notify = userNotifier(context, origin: SimpleStatusOrigin.camera);
    setState(() => _asked = v);
    try {
      // Re-reads the list once the rig takes it.
      final performed = await ref
          .read(switchListProvider.notifier)
          .setValue(
            deviceId: widget.heater.deviceId,
            portId: widget.heater.portId,
            value: v,
          );
      if (!performed && mounted) _sayBusy(ref, l10n);
    } catch (e) {
      notify(
        l10n.deviceCouldntSetPort(l10n.deviceDewHeater),
        detail: failureReason(l10n, e),
        error: true,
      );
    } finally {
      if (mounted) setState(() => _asked = null);
    }
  }
}

/// A tap the device's notifier dropped (its last command still running)
/// says so: one pill at a time, fading like a result (ALP-4982).
void _sayBusy(WidgetRef ref, AppLocalizations l10n) {
  final messages = ref.read(simpleMessagesProvider.notifier);
  if (ref.read(simpleMessagesProvider).any((m) => m.title == l10n.deviceBusy)) {
    return;
  }
  final id = messages.show(
    SimpleMessageKind.error,
    l10n.deviceBusy,
    detail: l10n.deviceBusyDetail,
  );
  Timer(kSimpleResultLife, () => messages.dismiss(id));
}

/// What the rig reports of a device's versions, set out like Rig's (only in
/// Settings, under a divider); nothing when it reports none.
List<Widget> _versions(BuildContext context, DeviceDriver? d) {
  final rows = deviceDriverRows(context.l10n, d);
  return rows.isEmpty
      ? const []
      : [const Divider(height: AraSpace.s16), SimpleVersions(rows: rows)];
}

/// The width of a device window's steppers and segment rows, so the controls
/// under each other line up as one column.
const double kSimpleWindowControlWidth = 216;

/// − value +, for a device window's numbers (refocus, dither). A null
/// [onLess] or [onMore] disables that button (the value is at its end);
/// [lessLabel] and [moreLabel] replace what a screen reader hears for them
/// ("Raise lowest altitude", #2044).
Widget simpleWindowStepper({
  required String id,
  required String text,
  // What it changes: read with Less and More on the buttons.
  String? name,
  required VoidCallback? onLess,
  required VoidCallback? onMore,
  String? lessLabel,
  String? moreLabel,
  // Sideways a line has half the panel: narrower between the buttons.
  double width = kSimpleWindowControlWidth,
}) {
  Widget button(
    String dir,
    IconData icon,
    String Function(AppLocalizations) label,
    String? spoken,
    VoidCallback? onTap,
  ) => Builder(
    builder: (context) => IconButton(
      key: Key('$id-$dir'),
      onPressed: onTap,
      icon: Icon(
        icon,
        semanticLabel: spoken ??
            (name == null ? label(context.l10n) : '$name, ${label(context.l10n)}'),
      ),
    ),
  );
  return DecoratedBox(
    decoration: BoxDecoration(
      color: AraColors.tileFill,
      borderRadius: BorderRadius.circular(AraRadius.container),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button('down', Icons.remove, (l) => l.deviceLess, lessLabel, onLess),
        // Gives way in a narrow window, keeping the buttons whole.
        Flexible(
          child: SizedBox(
            width: width - 96, // less the two 48 pt buttons
            child: Builder(
              builder: (context) {
                final value = Text(
                  text,
                  key: Key('$id-value'),
                  textAlign: TextAlign.center,
                  style: kSimpleText,
                );
                return PhoneLook.sidewaysOf(context)
                    ? WholeWords(child: value)
                    : value;
              },
            ),
          ),
        ),
        button('up', Icons.add, (l) => l.deviceMore, moreLabel, onMore),
      ],
    ),
  );
}

/// One height for every row of a device window (the 44 pt of its controls),
/// so a text-only row keeps the rhythm. [id] (English) names its Key. Too
/// narrow for label and control side by side (a one-third Split View), the
/// label goes over the control. [labelInControl]: the control says the name
/// to a screen reader, so the label isn't read a second time.
Widget simpleWindowRow(
  String label,
  Widget value, {
  required String id,
  bool labelInControl = false,
}) => LayoutBuilder(
  key: Key('simple-window-row-$id'),
  builder: (context, box) => PhoneLook.sidewaysOf(context)
      ? SideRow(label: label, control: value, spoken: !labelInControl)
      : PhoneLook.of(context)
      // Side by side as long as the words and the control have the room.
      ? ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: AraSpace.s12,
              children: [
                ExcludeSemantics(
                  excluding: labelInControl,
                  child: Text(label, style: kPhoneText),
                ),
                value,
              ],
            ),
          ),
        )
      : box.maxWidth < kSimpleWindowControlWidth + 96
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AraSpace.s4,
          children: [
            ExcludeSemantics(
              excluding: labelInControl,
              child: Text(label, style: kSimpleText),
            ),
            value,
          ],
        )
      : ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              Expanded(
                child: ExcludeSemantics(
                  excluding: labelInControl,
                  child: Text(label, style: kSimpleText),
                ),
              ),
              value,
            ],
          ),
        ),
);

/// A slider's level after it ("60 %"), as wide as "100 %", so the slider
/// keeps its width as the level changes.
Widget simpleSliderLevel(BuildContext context, String level, {Key? key}) {
  // The style the Text below draws in, so the measure matches it.
  final style = DefaultTextStyle.of(context).style.merge(kSimpleText);
  final widest = TextPainter(
    text: TextSpan(text: '100 %', style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  // Rounded up: a fractional width wrapped "100 %" onto two lines.
  final width = widest.width.ceilToDouble() + 1;
  widest.dispose();
  return SizedBox(
    width: width,
    child: Text(
      level,
      key: key,
      maxLines: 1,
      softWrap: false,
      textAlign: TextAlign.end,
      style: kSimpleText,
    ),
  );
}

/// A window's ask before a move that would disturb a running plan: the
/// question with Cancel and [confirm]. Too narrow for the question beside
/// its buttons (as [simpleWindowRow]), the buttons go under it; always so on a
/// sideways phone, where a window has half the width or larger words, and it
/// scrolls into view there.
Widget simpleWindowConfirm({
  required String question,
  required String confirm,
  required VoidCallback onCancel,
  required VoidCallback onConfirm,
}) => LayoutBuilder(
  builder: (context, box) {
    final text = Text(
      question,
      style: kSimpleText.copyWith(color: AraColors.accentBusy),
    );
    final buttons = [
      TextButton(onPressed: onCancel, child: Text(context.l10n.deviceCancel)),
      TextButton(onPressed: onConfirm, child: Text(confirm)),
    ];
    final under = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        text,
        Wrap(alignment: WrapAlignment.end, children: buttons),
      ],
    );
    if (PhoneLook.sidewaysOf(context)) return SideRevealed(child: under);
    return box.maxWidth < kSimpleWindowControlWidth + 96
        ? under
        : Row(
            spacing: AraSpace.s8,
            children: [
              Expanded(child: text),
              ...buttons,
            ],
          );
  },
);

/// On / Off as named segments, never a bare toggle (DESIGN.md); [labels]
/// names them otherwise ("Auto" / "Off"), [ids] their Keys in English.
class _OnOff extends StatelessWidget {
  const _OnOff({
    required this.id,
    required this.on,
    required this.onChanged,
    this.labels,
    this.ids = ('on', 'off'),
    this.enabled = true,
    this.fill = false,
    this.known = true,
    this.group,
  });

  final String id;
  final bool on;

  /// What the segments choose, read to a screen reader with each segment's
  /// word and state ("Follows the mount, On, selected").
  final String? group;

  /// False: the state isn't known (a faulted shutter), so neither segment
  /// reads as selected and both take a tap.
  final bool known;
  final ValueChanged<bool> onChanged;
  final (String, String)? labels;
  final (String, String) ids;

  /// False: both segments show the state but take no tap.
  final bool enabled;

  /// True: the two segments share the width they're given.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    // Sideways every pair is a switch, for its height; never where neither
    // side is known to be on.
    final sideways = PhoneLook.sidewaysOf(context) && known;
    // A choice between two things ("Open" / "Closed") stays a pair.
    if (!sideways &&
        !(PhoneLook.of(context) && known && !fill && ids.$2 == 'off')) {
      return _pair(context);
    }
    final toggle = PhoneSwitch(
      id: id,
      on: on,
      words: (
        labels?.$1 ?? context.l10n.deviceOn,
        labels?.$2 ?? context.l10n.deviceOff,
      ),
      onId: ids.$1,
      group: group,
      onChanged: enabled ? onChanged : null,
    );
    // Material pads a switch, to 48 high and on its right: the line is 44, and
    // the switch itself stands at the card's margin.
    return sideways
        ? Transform.translate(
            offset: const Offset(6, 0),
            child: SizedBox(height: 44, child: toggle),
          )
        : toggle;
  }

  Widget _pair(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: AraColors.tileFill,
      borderRadius: BorderRadius.circular(AraRadius.container),
    ),
    child: Row(
      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
      children: [
        for (final (v, key, word) in [
          (true, ids.$1, labels?.$1 ?? context.l10n.deviceOn),
          (false, ids.$2, labels?.$2 ?? context.l10n.deviceOff),
        ])
          Flexible(
            fit: fill ? FlexFit.tight : FlexFit.loose,
            child: SimpleSegment(
              key: Key('$id-$key'),
              label: word,
              group: group,
              selected: known && on == v,
              radius: AraRadius.container,
              onTap: (known && on == v) || !enabled ? null : () => onChanged(v),
            ),
          ),
      ],
    ),
  );
}

/// A name over a wrapping row of tile chips, one pick ([options] as (value,
/// label, id), keys '[keyPrefix]-id'): for a choice whose chips may not fit
/// one line (the wheel's filters, the Keep focus sharp presets at large
/// text). The picked chip takes no tap.
class SimpleChipsRow<T> extends StatelessWidget {
  const SimpleChipsRow({
    super.key,
    required this.label,
    required this.keyPrefix,
    required this.options,
    required this.selected,
    required this.onPick,
    this.named = true,
  });

  final String label;

  /// False: the line it opened from says [label]; a screen reader hears it.
  final bool named;
  final String keyPrefix;
  final List<(T, String, String)> options;
  final T? selected;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AraSpace.s4,
    children: [
      if (named) Text(label, style: kSimpleText),
      // Few enough to share an upright phone's line.
      if (PhoneLook.of(context) &&
          options.length <= 3 &&
          MediaQuery.textScalerOf(context).scale(1) <= 1.3)
        SimpleSegments<T?>(
          keyPrefix: keyPrefix,
          group: label,
          options: options,
          // Half a panel wide sideways: shrunk a hair, never cut.
          shrinkToFit: PhoneLook.sidewaysOf(context),
          selected: selected,
          onPick: (v) => onPick(v as T),
        )
      else
        Wrap(
          spacing: AraSpace.s4,
          runSpacing: AraSpace.s4,
          children: [
            for (final (value, name, id) in options)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: AraColors.tileFill,
                  borderRadius: BorderRadius.circular(AraRadius.container),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 52),
                  child: _hug(
                    context,
                    SimpleSegment(
                      key: Key('$keyPrefix-$id'),
                      label: name,
                      group: label,
                      selected: value == selected,
                      radius: AraRadius.container,
                      onTap: value == selected ? null : () => onPick(value),
                    ),
                  ),
                ),
              ),
          ],
        ),
    ],
  );
}

/// A chip as wide as its word sideways, where a line each would fill the panel.
Widget _hug(BuildContext context, Widget chip) =>
    PhoneLook.sidewaysOf(context) ? IntrinsicWidth(child: chip) : chip;

/// A titled two-column list of versions, each beside its name (Settings ›
/// Rig, a device's page in Settings and the OpenAstro Ara sheet).
class SimpleVersions extends StatelessWidget {
  const SimpleVersions({
    super.key,
    required this.rows,
    this.title,
    this.titleAction,
  });

  final List<(String, String)> rows;

  /// "Versions" unless given.
  final String? title;

  /// A tall button at the title line's end; its height replaces the gap.
  final Widget? titleAction;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: titleAction == null ? AraSpace.s8 : 0,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              title ?? context.l10n.deviceVersions,
              style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          ?titleAction,
        ],
      ),
      Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        defaultVerticalAlignment: TableCellVerticalAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          for (final (name, value) in rows)
            TableRow(
              children: [
                Padding(
                  padding: const EdgeInsets.only(
                    right: AraSpace.s24,
                    bottom: AraSpace.s4,
                  ),
                  child: Text(
                    name,
                    style: kSimpleText.copyWith(color: AraColors.textSecondary),
                  ),
                ),
                Text(value, style: kSimpleText),
              ],
            ),
        ],
      ),
    ],
  );
}

/// A park (true) or unpark (false) Simple Mode asked for, until the mount
/// gets there: the Mount window reads Parking… / Unparking… and the status
/// pill says so. The daemon reports a park as a slew, so the ask is what
/// tells a park from any other move. Null when none is under way.
class SimpleMountMotionNotifier extends Notifier<bool?> {
  /// Tracking On on a parked mount: track once the unpark lands.
  bool _trackAfter = false;

  /// The mount has moved since the ask: stopping now without getting there
  /// means the move ended short.
  bool _moved = false;

  /// The look again after the mount stopped short of the ask.
  Timer? _settle;

  void _unfinished(bool asked) {
    _settle?.cancel();
    _settle = null;
    _trackAfter = false;
    state = null;
    final l10n = l10nFor(ref.read(appLocaleProvider));
    ref
        .read(simpleMessagesProvider.notifier)
        .show(
          SimpleMessageKind.error,
          asked ? l10n.deviceParkUnfinished : l10n.deviceUnparkUnfinished,
          origin: SimpleStatusOrigin.mount,
        );
  }

  @override
  bool? build() {
    ref.onDispose(() => _settle?.cancel());
    ref.listen(mountProvider, (_, next) {
      final asked = state;
      if (asked == null || next.isLoading) return;
      final m = next.value;
      // Gone: say so at once, and give the Park row its control back.
      if (m == null || !m.isConnected) {
        _unfinished(asked);
        return;
      }
      // Stopped short of the ask (aborted, faulted)? Drivers often drop
      // Slewing a moment before AtPark, so look again in a moment first
      // (review of #1486); an unchanged mount sends no new reading.
      if (_moved && !m.isBusy && m.parked != asked) {
        _settle ??= Timer(const Duration(seconds: 2), () {
          _settle = null;
          final now = ref.read(mountProvider).value;
          if (state == asked &&
              (now == null || (!now.isBusy && now.parked != asked))) {
            _unfinished(asked);
          }
        });
        return;
      }
      _settle?.cancel();
      _settle = null;
      if (m.isBusy) _moved = true;
      // Done once the mount says so and has stopped moving out of park.
      if (m.parked == asked &&
          m.runtimeState != 'unparking' &&
          (asked || m.runtimeState != 'slewing')) {
        final track = _trackAfter && !asked;
        _trackAfter = false;
        state = null;
        if (track) _track().ignore();
      }
    });
    return null;
  }

  /// Tracking on after an unpark: a mount still settling refuses it, so it
  /// is asked again, up to five times a second apart.
  Future<void> _track() async {
    try {
      await ref.read(mountProvider.notifier).ensureTracking();
    } catch (_) {
      // Still refused: the Tracking row shows it.
    }
  }

  /// Parks or unparks; true when the mount took the ask (it throws why not).
  Future<bool> park(bool park, {bool thenTrack = false}) async {
    final mount = ref.read(mountProvider.notifier);
    state = park;
    _trackAfter = thenTrack;
    _moved = false;
    try {
      final ok = await (park ? mount.park() : mount.unpark());
      if (!ok) state = null;
      return ok;
    } catch (_) {
      state = null;
      rethrow;
    }
  }
}

final simpleMountMotionProvider =
    NotifierProvider<SimpleMountMotionNotifier, bool?>(
      SimpleMountMotionNotifier.new,
    );

/// The mount's window: tracking (On / Off) and its speed, Parked / Unparked
/// / Home, the automatic meridian flip (the profile's, so plans flip by it
/// too), and beside them the direction pad, its bottom level with the
/// Pointing row's Check (#1649, #1650); on a narrow window the pad sits under
/// the rows.
class SimpleMountWindow extends ConsumerStatefulWidget {
  const SimpleMountWindow({super.key, this.inSettings = false});

  /// In Settings the window ends with the mount's versions.
  final bool inSettings;

  @override
  ConsumerState<SimpleMountWindow> createState() => _SimpleMountWindowState();
}

/// Wide enough for the rows and the pad side by side.
const double kSimpleMountWideWidth = 560;

class _SimpleMountWindowState extends ConsumerState<SimpleMountWindow> {
  /// Parked (false: Home) tapped while a plan runs: the window asks first.
  bool? _asking;

  /// A plan is on the rig, or the rig has not said yet.
  bool get _mustAsk => ref.read(planOnRigProvider) ?? true;

  /// "The mount IS at Home" tapped: the window asks first (#2070).
  bool _confirmingHome = false;

  /// Read up front: dispose clears the Check answer, and ref is gone by then.
  late final SimplePointingNotifier _pointing;

  @override
  void initState() {
    super.initState();
    _pointing = ref.read(simplePointingProvider.notifier)..opened();
  }

  @override
  void dispose() {
    // After this frame: a provider can't change while the tree is finalized.
    final pointing = _pointing;
    Future.microtask(pointing.closed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(mountProvider).value;
    final children = <Widget>[
      SimpleDeviceHeader(type: context.l10n.deviceMount, status: m),
    ];
    if (m == null || !m.isConnected) {
      children.add(
        SimpleNotConnected(EquipmentDeviceType.mount, m?.connectionState),
      );
    } else {
      final caps = m.capabilities;
      final notifier = ref.read(mountProvider.notifier);
      if (m.positionUnverified) _addPositionUnverified(context, children, m);
      if (PhoneLook.sidewaysOf(context)) return _sideways(context, m);
      // A park is done once the mount says so; until then it reads Parking….
      final parking = ref.watch(simpleMountMotionProvider);
      final moving = parking != null || m.runtimeState == 'unparking';
      // Watched, so it's known by the time Parked is tapped.
      final planRunning = ref.watch(planOnRigProvider) ?? false;
      if (caps?.canSetTracking ?? false) {
        children.add(
          simpleWindowRow(
            context.l10n.deviceTracking,
            id: 'Tracking',
            _OnOff(
              id: 'simple-mount-tracking',
              on: m.tracking && !m.parked,
              // A parked mount unparks first, then tracks; none while moving.
              enabled: !moving && (!m.parked || (caps?.canUnpark ?? false)),
              onChanged: (on) => on && m.parked
                  ? _park(context, false, thenTrack: true)
                  : _run(context, () => notifier.setTracking(on)),
            ),
          ),
        );
      }
      final rates = [
        for (final r in kTrackingRateOrder)
          if (caps?.trackingRates.contains(r) ?? false) r,
      ];
      if (rates.length > 1) {
        final rate = m.trackingRate;
        children.add(
          simpleWindowRow(
            context.l10n.deviceTrackingSpeed,
            id: 'Tracking speed',
            SimpleSegments<String>(
              keyPrefix: 'simple-mount-rate',
              group: context.l10n.deviceTrackingSpeed,
              expand: false,
              shrinkToFit: true,
              options: [
                for (final r in rates)
                  (r, trackingRateWord(context.l10n, r), r.toLowerCase()),
              ],
              selected: rate,
              onPick: m.parked || moving
                  ? null
                  : (r) => _run(
                      context,
                      () => notifier.setTrackingRate(r),
                      failure: context.l10n.deviceCouldntSetTrackingSpeed,
                    ),
            ),
          ),
        );
        if (rate != null && rate != 'Sidereal' && rates.contains(rate)) {
          children.add(
            Text(
              context.l10n.deviceTrackingOffSidereal(
                rate == 'King'
                    ? trackingRateWord(context.l10n, rate)
                    : trackingRateWord(context.l10n, rate).toLowerCase(),
              ),
              key: const Key('simple-mount-rate-caption'),
              style: kSimpleCaption,
            ),
          );
        }
      }
      final homing = ref.watch(mountHomeProvider);
      final canHome = caps?.canFindHome ?? false;
      final position = m.parked ? 'parked' : 'unparked';
      children.add(
        simpleWindowRow(
          // Home is the pad's centre now; the row still says where it is. An
          // unverified Home is no Home (#2070).
          m.atHome && canHome && !homing && !m.positionUnverified
              ? '${context.l10n.deviceMountPosition} · ${context.l10n.deviceAtHome}'
              : context.l10n.deviceMountPosition,
          id: 'Position',
          moving || homing
              ? SizedBox(
                  height: 44,
                  child: Center(
                    child: StatusBlink(
                      // The mount moving is working: blinking green, as the
                      // Dome window's Parking… (user, 2026-11-11).
                      on: true,
                      child: Text(
                      homing
                          ? context.l10n.deviceFindingHome
                          : (parking ?? !m.parked)
                          ? context.l10n.deviceParking
                          : context.l10n.deviceUnparking,
                      style: kSimpleText.copyWith(
                        color: AraColors.accentConnected,
                      ),
                    ),
                    ),
                  ),
                )
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: AraColors.tileFill,
                    borderRadius: BorderRadius.circular(AraRadius.container),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (id, word, enabled, onTap) in [
                        (
                          'parked',
                          context.l10n.deviceParked,
                          // #2070 — a park from an unverified position is refused.
                          (caps?.canPark ?? false) && !m.positionUnverified,
                          () => _mustAsk
                              ? setState(() => _asking = true)
                              : _park(context, true),
                        ),
                        (
                          'unparked',
                          context.l10n.deviceUnparked,
                          !m.parked || (caps?.canUnpark ?? false),
                          () => _park(context, false),
                        ),
                      ])
                        Flexible(
                          child: SimpleSegment(
                            key: Key('simple-mount-park-$id'),
                            label: word,
                            group: context.l10n.deviceMountPosition,
                            shrinkToFit: true,
                            selected: position == id,
                            radius: AraRadius.container,
                            onTap: position == id || !enabled ? null : onTap,
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      );
      if (_asking case final park?) {
        final (question, anyway) =
            (park ? GearMove.parkMount : GearMove.homeMount).words(context.l10n);
        children.add(
          simpleWindowConfirm(
            question: question,
            confirm: anyway,
            onCancel: () => setState(() => _asking = null),
            onConfirm: () {
              setState(() => _asking = null);
              park ? _park(context, true) : _home(context);
            },
          ),
        );
      }
      // Null until the profile's copy is in from the rig (ADR 0015): the row
      // says so, with Retry, and nothing can be sent.
      final policies = ref.watch(safetyPoliciesProvider);
      if (policies.value case final p?) {
        children.add(_flipRow(context, p));
        children.add(_clearanceRow(context, p));
      } else {
        children.add(_policiesNotLoaded(policies));
      }
      _addPadAndPointing(context, children, m, planRunning: planRunning);
      // #2044 — what the mount must not do, across the full width under the
      // rows and the pad, so the pad and Check stay at the top of the window.
      children.add(const PhoneLoose(child: SimpleMountLimits()));
    }
    if (widget.inSettings) {
      children.addAll(
        _versions(context, ref.watch(deviceDriverProvider('telescope')).value),
      );
    }
    return PanelLines(
      key: const Key('simple-device-mount'),
      lines: children,
    );
  }

  /// As the pad's Stop: never locked by what else is under way.
  Future<void> _stopMount(BuildContext context) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.mount);
    final l10n = context.l10n;
    try {
      await ref.read(mountProvider.notifier).abortSlew();
    } catch (e) {
      notify(l10n.estopFailStopMount, detail: failureReason(l10n, e), error: true);
    }
  }

  /// The rate line of [_sideways] is open.
  bool _rateOpen = false;

  /// The window on a sideways phone: what the mount does and its limits on the
  /// left, the pad with its speeds on the right.
  Widget _sideways(BuildContext context, MountStatus m) {
    final l10n = context.l10n;
    final caps = m.capabilities;
    final notifier = ref.read(mountProvider.notifier);
    final parking = ref.watch(simpleMountMotionProvider);
    final moving = parking != null || m.runtimeState == 'unparking';
    final homing = ref.watch(mountHomeProvider);
    final planRunning = ref.watch(planOnRigProvider) ?? false;
    final policies = ref.watch(safetyPoliciesProvider);
    final guiding =
        ref.watch(guiderStatusProvider).value?.stopEndsPhase ?? false;
    final checkBusy = _checkBusy(context);
    final rates = [
      for (final r in kTrackingRateOrder)
        if (caps?.trackingRates.contains(r) ?? false) r,
    ];
    final rate = m.trackingRate;
    final offSidereal =
        rates.length > 1 &&
        rate != null &&
        rate != 'Sidereal' &&
        rates.contains(rate);
    final unverified = <Widget>[];
    if (m.positionUnverified) _addPositionUnverified(context, unverified, m);
    final (question, anyway) =
        (_asking ?? true ? GearMove.parkMount : GearMove.homeMount).words(l10n);
    return _SideBody(
      key: const Key('simple-device-mount'),
      groups: [
        PhoneSplit(
          leftFlex: 27,
          rightFlex: 20,
          left: [
            // Beside the pad, whose Home is the way out of it.
            if (unverified.isNotEmpty)
              PhoneGroup(
                rows: [
                  for (final w in unverified)
                    PhoneCell(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: w,
                    ),
                ],
              ),
            PhoneGroup(
              rows: [
                if (caps?.canSetTracking ?? false)
                  PhoneCell(
                    key: const Key('simple-window-row-Tracking'),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: SideRow(
                      label: l10n.deviceTracking,
                      sub: rates.length > 1 ? _rateLine(context, rate) : null,
                      onLabel: rates.length > 1
                          ? () => setState(() => _rateOpen = !_rateOpen)
                          : null,
                      control: _OnOff(
                        id: 'simple-mount-tracking',
                        on: m.tracking && !m.parked,
                        // A parked mount unparks first, then tracks; none
                        // while moving.
                        enabled:
                            !moving &&
                            (!m.parked || (caps?.canUnpark ?? false)),
                        onChanged: (on) => on && m.parked
                            ? _park(context, false, thenTrack: true)
                            : _run(context, () => notifier.setTracking(on)),
                      ),
                    ),
                  )
                else if (rates.length > 1)
                  PhoneRow(
                    label: l10n.deviceTrackingSpeed,
                    value: rate == null ? '—' : trackingRateWord(l10n, rate),
                    onTap: () => setState(() => _rateOpen = !_rateOpen),
                  ),
                if (_rateOpen && rates.length > 1)
                  PhoneCell.choice(
                    child: SimpleSegments<String>(
                      keyPrefix: 'simple-mount-rate',
                      group: l10n.deviceTrackingSpeed,
                      shrinkToFit: true,
                      options: [
                        for (final r in rates)
                          (r, trackingRateWord(l10n, r), r.toLowerCase()),
                      ],
                      selected: rate,
                      onPick: m.parked || moving
                          ? null
                          : (r) => _run(
                              context,
                              () => notifier.setTrackingRate(r),
                              failure: l10n.deviceCouldntSetTrackingSpeed,
                            ),
                    ),
                  ),
                if (offSidereal)
                  PhoneCell(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
                    child: Text(
                      l10n.deviceTrackingOffSidereal(
                        rate == 'King'
                            ? trackingRateWord(l10n, rate)
                            : trackingRateWord(l10n, rate).toLowerCase(),
                      ),
                      key: const Key('simple-mount-rate-caption'),
                      style: kSimpleCaption,
                    ),
                  ),
                PhoneCell(
                  key: const Key('simple-window-row-Position'),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: SideRow(
                    label: l10n.deviceParked,
                    // An unverified Home is no Home (#2070).
                    sub:
                        m.atHome &&
                            (caps?.canFindHome ?? false) &&
                            !homing &&
                            !m.positionUnverified
                        ? Text(l10n.deviceAtHome, style: kSimpleUnit)
                        : null,
                    control: moving || homing
                        ? StatusBlink(
                            on: true,
                            child: Text(
                              homing
                                  ? l10n.deviceFindingHome
                                  : (parking ?? !m.parked)
                                  ? l10n.deviceParking
                                  : l10n.deviceUnparking,
                              style: kPhoneText.copyWith(
                                color: AraColors.accentConnected,
                              ),
                            ),
                          )
                        : _OnOff(
                            id: 'simple-mount-park',
                            ids: const ('parked', 'off'),
                            labels: (l10n.wizardReviewYes, l10n.wizardReviewNo),
                            group: l10n.deviceParked,
                            on: m.parked,
                            enabled: m.parked
                                ? caps?.canUnpark ?? false
                                // #2070 — a park from an unverified position
                                // is refused.
                                : (caps?.canPark ?? false) &&
                                      !m.positionUnverified,
                            onChanged: (park) => !park
                                ? _park(context, false)
                                : _mustAsk
                                ? setState(() => _asking = true)
                                : _park(context, true),
                          ),
                  ),
                ),
                _StopBelow(
                  key: const Key('simple-mount-stop-below'),
                  onStop:
                      moving ||
                          homing ||
                          (m.isBusy && !ref.watch(mountPadMovingProvider))
                      ? () => _stopMount(context)
                      : null,
                ),
                if (_asking case final park?)
                  PhoneCell(
                    padding: const EdgeInsets.fromLTRB(14, 8, 6, 0),
                    child: simpleWindowConfirm(
                      question: question,
                      confirm: anyway,
                      onCancel: () => setState(() => _asking = null),
                      onConfirm: () {
                        setState(() => _asking = null);
                        park ? _park(context, true) : _home(context);
                      },
                    ),
                  ),
                if (policies.value case final p?) ...[
                  ...sideLines([_flipRow(context, p)]),
                  SideFold(
                    key: const Key('simple-mount-limits-open'),
                    label: l10n.limitsTitle,
                    value: simpleLimitsWord(ref, l10n, p),
                    children: [
                      ...sideLines([_clearanceRow(context, p)]),
                      const SimpleMountLimits(),
                    ],
                  ),
                ] else
                  ...sideLines([_policiesNotLoaded(policies)]),
                SimpleMountPointingRow(mount: m, busy: checkBusy),
                PhoneCell(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  child: SimpleMountPointingResult(
                    busy: checkBusy,
                    idle: !planRunning && !guiding && !m.isBusy && !m.parked,
                  ),
                ),
              ],
            ),
          ],
          right: [
            PhoneGroup(
              rows: [
                PhoneCell(
                  padding: EdgeInsets.zero,
                  child: _pad(context, m, guiding: guiding),
                ),
              ],
            ),
          ],
        ),
        if (widget.inSettings)
          ..._sideGroups(
            _versions(
              context,
              ref.watch(deviceDriverProvider('telescope')).value,
            ),
          ),
      ],
    );
  }

  /// What rate it tracks at, under Tracking: opens the choice.
  Widget _rateLine(BuildContext context, String? rate) {
    final l10n = context.l10n;
    final word = rate == null ? '—' : trackingRateWord(l10n, rate);
    return Semantics(
      key: const Key('simple-mount-rate-open'),
      button: true,
      expanded: _rateOpen,
      label: '${l10n.deviceTrackingSpeed}, $word',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(word, style: kSimpleUnit),
          Icon(
            _rateOpen ? Icons.expand_less : Icons.expand_more,
            size: 16,
            color: AraColors.textSecondary,
          ),
        ],
      ),
    );
  }

  /// Why Check (and so Center) is off, or null.
  String? _checkBusy(BuildContext context) {
    final l10n = context.l10n;
    final cameraOn =
        ref.watch(cameraStatusProvider).asData?.value?.isConnected ?? false;
    return !cameraOn
        ? l10n.pointingNoCamera
        : ref.watch(polarAlignLiveProvider).isActive
        ? l10n.padPolarRunning
        : ref.watch(mainCameraBusyProvider)
        ? l10n.shellMainCameraBusy
        : null;
  }

  Widget _flipRow(BuildContext context, SafetyPolicies p) => simpleWindowRow(
    context.l10n.deviceMeridianFlip,
    id: 'Meridian flip',
    _OnOff(
      id: 'simple-mount-flip',
      ids: const ('auto', 'off'),
      labels: (context.l10n.deviceAuto, context.l10n.deviceOff),
      on: p.meridianFlipAuto,
      onChanged: (on) => _setFlip(context, on),
    ),
  );

  /// #1589 — the rig's clearance limit, read-only here: it is measured per rig
  /// and set on its page in All settings.
  Widget _clearanceRow(BuildContext context, SafetyPolicies p) =>
      simpleWindowRow(
        context.l10n.deviceClearanceLimit,
        id: 'Clearance limit',
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Tooltip(
              message: context.l10n.deviceClearanceLimitHint,
              child: Text(
                p.clearanceLimitEnabled
                    ? context.l10n.deviceClearanceLimitAt(
                        _clearanceDegText(p.clearanceMaxAltitudeDeg),
                      )
                    : context.l10n.deviceOff,
                key: const Key('simple-mount-clearance'),
                style: kSimpleText,
              ),
            ),
            TextButton(
              key: const Key('simple-mount-clearance-change'),
              onPressed: () {
                ref
                    .read(highlightedSettingProvider.notifier)
                    .highlight('safety.policies.clearance_limit_enabled');
                openSettingsPanel(ref, 'safety.policies');
              },
              child: Text(
                context.l10n.shellChange,
                semanticsLabel: context.l10n.deviceClearanceLimitChange,
              ),
            ),
          ],
        ),
      );

  Widget _policiesNotLoaded(LoadedSection<SafetyPolicies> section) =>
      SectionNotLoaded(
        section: section,
        padding: EdgeInsets.zero,
        onRetry: () {
          final api = ref.read(profileApiProvider);
          if (api != null) {
            ref.read(safetyPoliciesProvider.notifier).load(api);
          }
        },
      );

  /// The direction pad, or why there is none. [guiding] on a sideways phone:
  /// Home rests too, as the pad's note says.
  Widget _pad(BuildContext context, MountStatus m, {bool guiding = false}) {
    final l10n = context.l10n;
    final caps = m.capabilities;
    final speeds = (caps?.canMoveAxis ?? false)
        ? simplePadSpeeds(caps?.padRateBands ?? const [])
        : const <(String, double)>[];
    if (speeds.isEmpty) {
      return PhoneLook.sidewaysOf(context)
          ? PhoneNote(l10n.padNoRates, key: const Key('simple-mount-pad-none'))
          : SizedBox(
              width:
                  kSimplePadCell * simpleRailScale(context) * 3 +
                  AraSpace.s8 * 2,
              child: Text(
                l10n.padNoRates,
                key: const Key('simple-mount-pad-none'),
                textAlign: TextAlign.center,
                style: kSimpleCaption,
              ),
            );
    }
    final blocker = watchMountHoldBlocker(ref, l10n, m);
    return SimpleMountPad(
      speeds: speeds,
      // The centre: Home, and Stop while the mount moves on its own
      // (a Home, a GoTo, a park); a pad move stops on letting go.
      moving:
          ref.watch(mountHomeProvider) ||
          (m.isBusy && !ref.watch(mountPadMovingProvider)),
      canHome: caps?.canFindHome ?? false,
      // #2173 — Home stays on while the position is unverified (NINA allows
      // Find Home at any time): it is the way out of an unverified position.
      onHome: m.parked || m.isBusy || guiding
          ? null
          : () => _mustAsk ? setState(() => _asking = false) : _home(context),
      blocker: guiding && blocker == l10n.padStopGuiding
          ? l10n.padStopGuidingShort
          : blocker,
    );
  }

  /// Lays the rows built so far (after the header) out with the pad and the
  /// Pointing row: side by side when wide, the pad's bottom level with Check;
  /// the pad under the rows when narrow. Check's answer goes under both.
  void _addPadAndPointing(
    BuildContext context,
    List<Widget> children,
    MountStatus m, {
    required bool planRunning,
  }) {
    final scale = simpleRailScale(context);
    final guiding =
        ref.watch(guiderStatusProvider).value?.stopEndsPhase ?? false;
    final pad = _pad(context, m);
    final checkBusy = _checkBusy(context);
    final pointing = SimpleMountPointingRow(mount: m, busy: checkBusy);
    const divider = Divider(height: AraSpace.s12, color: AraColors.border);
    final result = SimpleMountPointingResult(
      busy: checkBusy,
      idle: !planRunning && !guiding && !m.isBusy && !m.parked,
    );
    if (PhoneLook.of(context)) {
      children.addAll([
        divider,
        PhoneCell(
          padding: const EdgeInsets.all(AraSpace.s12),
          child: Center(child: pad),
        ),
        divider,
        pointing,
        result,
        divider,
      ]);
      return;
    }
    final rows = children.sublist(1);
    children.removeRange(1, children.length);
    children
      ..add(
        LayoutBuilder(
          builder: (context, box) => box.maxWidth >= kSimpleMountWideWidth * scale
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: AraSpace.s16,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: AraSpace.s4,
                        children: [...rows, divider, pointing],
                      ),
                    ),
                    pad,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AraSpace.s4,
                  children: [
                    ...rows,
                    divider,
                    Center(child: pad),
                    divider,
                    pointing,
                  ],
                ),
        ),
      )
      ..add(result);
  }

  // Item L — a park or Home refused for an unverified mount asks "Is the
  // mount at Home?" here, then goes again after a yes.
  void _park(BuildContext context, bool park, {bool thenTrack = false}) => _run(
    context,
    () => retryAfterHomeQuestion(
      context,
      MountHomeAction.park,
      () => ref
          .read(simpleMountMotionProvider.notifier)
          .park(park, thenTrack: thenTrack),
    ),
  );

  void _home(BuildContext context) => _run(
    context,
    () => retryAfterHomeQuestion(
      context,
      MountHomeAction.home,
      () => ref.read(mountHomeProvider.notifier).home(),
    ),
  );

  /// Set once: the profile keeps it. Applied to the rig's copy (loaded once
  /// more first when it isn't in) and saved whole; not loaded, refused or
  /// stale: nothing is sent, the rig's setting shows again and it says why
  /// (ADR 0015).
  Future<void> _setFlip(BuildContext context, bool on) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.mount);
    final l10n = context.l10n;
    try {
      await ref
          .read(safetyPoliciesProvider.notifier)
          .changeAndSave((p) => p.copyWith(meridianFlipAuto: on));
    } catch (e) {
      notify(
        l10n.deviceCouldntSaveMeridianFlip,
        detail: e is SectionNotLoadedException || e is SectionConflictException
            ? e.toString()
            : failureReason(l10n, e),
        error: true,
      );
    }
  }

  /// #2070 — the rig does not trust the mount's position (a power loss leaves a
  /// mount without absolute encoders reporting Home wherever it points): say
  /// so, and offer the Home confirmation once the mount reports Home (after its
  /// own zero search, or when it really is there).
  void _addPositionUnverified(
    BuildContext context,
    List<Widget> children,
    MountStatus m,
  ) {
    final l10n = context.l10n;
    children.add(
      Column(
        key: const Key('simple-mount-position-unverified'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s4,
        children: [
          Text(
            l10n.mountPositionUnverifiedTitle,
            style: kSimpleText.copyWith(color: AraColors.errorText),
          ),
          Text(
            m.positionUnverifiedByStop
                ? l10n.mountPositionStopUnconfirmedBody
                : l10n.mountPositionUnverifiedBody,
            style: kSimpleCaption,
          ),
          // Item L — where the mount says it points, as the Home question
          // shows it.
          MountPointingReadout(
            compact:
                MediaQuery.sizeOf(context).width < 600 ||
                PhoneLook.sidewaysOf(context),
          ),
          if (!m.atHome)
            Text(
              // #2173 — Home is the way out on a mount that can find Home (then
              // an eye check, unless only the stop was unconfirmed or the driver
              // says its Home is a sensor search).
              (m.capabilities?.canFindHome ?? false)
                  ? (m.positionUnverifiedByStop
                        ? l10n.mountPositionStopUnconfirmedPressHome
                        : (m.capabilities?.homeIsSensorSearch ?? false)
                        ? l10n.mountPositionSensorSearchPressHome
                        : l10n.mountPositionUnverifiedPressHome)
                  : l10n.mountPositionUnverifiedRunZeroSearch,
              key: const Key('simple-mount-run-zero-search'),
              style: kSimpleCaption,
            )
          else if (_confirmingHome)
            simpleWindowConfirm(
              question: l10n.mountConfirmAtHomeQuestion,
              confirm: l10n.mountConfirmAtHomeYes,
              onCancel: () => setState(() => _confirmingHome = false),
              onConfirm: () {
                setState(() => _confirmingHome = false);
                _run(
                  context,
                  ref.read(mountProvider.notifier).confirmHome,
                  failure: l10n.mountCouldntConfirmHome,
                );
              },
            )
          else
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('simple-mount-confirm-home'),
                onPressed: () => setState(() => _confirmingHome = true),
                child: Text(l10n.mountConfirmAtHome),
              ),
            ),
          // #2173 — or a plate solve, which moves nothing.
          const PoseSolveCheck(textStyle: kSimpleCaption),
        ],
      ),
    );
  }

  /// False when the mount refused (a pill says why: [failure], or that it
  /// couldn't move).
  Future<bool> _run(
    BuildContext context,
    Future<bool> Function() action, {
    String? failure,
  }) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.mount);
    final l10n = context.l10n;
    try {
      final performed = await action();
      if (!performed) _sayBusy(ref, l10n);
      return performed;
    } catch (e) {
      notify(
        failure ?? l10n.deviceCouldntMoveMount,
        detail: failureReason(l10n, e),
        error: true,
      );
      return false;
    }
  }
}

/// Gain as a slider over the connected camera's range in steps of 10 (named
/// gain modes slide through their names), with its value beside the label;
/// set when the thumb is let go. The Camera window, Preview's settings and
/// Plan's sheet share it.
class SimpleGainSlider extends ConsumerStatefulWidget {
  const SimpleGainSlider({
    super.key,
    required this.id,
    required this.value,
    required this.onSet,
  });

  final String id;
  final int value;
  final ValueChanged<int> onSet;

  @override
  ConsumerState<SimpleGainSlider> createState() => _SimpleGainSliderState();
}

class _SimpleGainSliderState extends ConsumerState<SimpleGainSlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final caps = ref.watch(cameraStatusProvider).value?.capabilities;
    final named = caps?.gains ?? const <String>[];
    final lo = named.isNotEmpty ? 0 : caps?.minGain ?? 0;
    final reported = caps?.maxGain ?? 0;
    final hi = named.isNotEmpty
        ? named.length - 1
        : (reported > 0 ? reported : 300);
    final gain = _drag?.round() ?? widget.value;
    String text(int g) =>
        named.isNotEmpty && g >= 0 && g < named.length ? named[g] : '$g';
    // A numeric gain moves in steps of 10 (the range's ends stay reachable).
    double snap(double v) =>
        named.isNotEmpty ? v : ((v / 10).round() * 10).clamp(lo, hi).toDouble();
    final slider = AdaptiveSlider(
      key: Key(widget.id),
      min: lo.toDouble(),
      max: hi.toDouble(),
      divisions: hi > lo ? hi - lo : null,
      value: gain.clamp(lo, hi).toDouble(),
      label: text(gain),
      onChanged: (v) => setState(() => _drag = snap(v)),
      onChangeEnd: (v) {
        setState(() => _drag = null);
        widget.onSet(snap(v).round());
      },
    );
    if (PhoneLook.sidewaysOf(context)) {
      return SideSlide(
        label: context.l10n.deviceGain,
        value: text(gain),
        widest: named.isEmpty ? '$hi' : null,
        slider: slider,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        simpleWindowRow(
          context.l10n.deviceGain,
          id: 'Gain',
          Text(text(gain), style: kSimpleText),
        ),
        slider,
      ],
    );
  }
}

/// "80" or "79.5": the clearance limit as the rig stops at it (#1589). Whole
/// degrees only when the value is whole, and one decimal rounded down
/// otherwise, so the readout never shows a limit higher than the real stop.
String _clearanceDegText(double v) {
  final tenths = (v * 10 + 1e-9).floorToDouble() / 10;
  return tenths == tenths.roundToDouble()
      ? tenths.toStringAsFixed(0)
      : tenths.toStringAsFixed(1);
}

/// "12 000": a focuser position, grouped in thousands.
String simpleSteps(int n) =>
    (n < 0 ? '−' : '') +
    n.abs().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ' ');

/// [number] with spaces that no line breaks at, for a narrow column.
String _oneLine(String number) => number.replaceAll(' ', '\u00A0');

/// The focuser's window: where it is and its temperature on the left, and a
/// coarse and a fine knob on the right, upright like a focuser's knobs seen
/// from the side. Rolling a knob up goes in and down goes out, as the
/// drawtube does; the target shows while rolling and the focuser goes there
/// on letting go.
class SimpleFocuserWindow extends ConsumerStatefulWidget {
  const SimpleFocuserWindow({super.key, this.inSettings = false});

  /// In Settings the window ends with the focuser's versions.
  final bool inSettings;

  @override
  ConsumerState<SimpleFocuserWindow> createState() =>
      _SimpleFocuserWindowState();
}

/// How far a finger or a scroll rolls a focus knob for one click.
const double kSimpleFocusClick = 14;

class _SimpleFocuserWindowState extends ConsumerState<SimpleFocuserWindow> {
  /// While a knob rolls: where it will send the focuser.
  int? _target;

  /// The last place sent, for "Moving to …".
  int? _sent;

  /// Each knob takes Tab like any control; Up moves it in a click, Down out.
  final _coarseFocus = FocusNode(debugLabel: 'simple-focuser-coarse');
  final _fineFocus = FocusNode(debugLabel: 'simple-focuser-fine');
  FocusNode? _highlighted;

  @override
  void dispose() {
    _coarseFocus.dispose();
    _fineFocus.dispose();
    super.dispose();
  }

  /// One click of each knob: coarse about 1 % of the travel, fine a tenth of
  /// that; 100 and 10 for a focuser with no travel to scale by (a relative
  /// one).
  (int, int) _clicks(FocuserStatus s) {
    final c = s.capabilities;
    if (c == null || !c.absoluteFocuser || c.maxPosition <= c.minPosition) {
      return (100, 10);
    }
    final coarse = math.max(1, ((c.maxPosition - c.minPosition) / 100).round());
    return (coarse, math.max(1, (coarse / 10).round()));
  }

  int _clamp(int v, FocuserStatus s) {
    final c = s.capabilities;
    return c == null || c.maxPosition <= c.minPosition
        ? v
        : v.clamp(c.minPosition, c.maxPosition);
  }

  /// Set zero asked, waiting for its confirm.
  bool _askZero = false;

  /// Settings' Position section (mock `design/preview/simple-focuser-zero-mock.html`
  /// B): Set zero and Calibrate travel, each only when the driver offers it.
  /// Rare, and a zero moves every saved position, so neither is on the
  /// window the night runs on.
  List<Widget> _position(FocuserStatus s) {
    final c = s.capabilities;
    if (c == null || !(c.canSetZero || c.canCalibrate)) return const [];
    final l10n = context.l10n;
    final calibrating = s.calibration == 'calibrating';
    final still = !s.isMoving && !calibrating;
    final pos = s.position ?? 0;
    return [
      const Divider(height: AraSpace.s16),
      Text(
        l10n.focuserPosition,
        key: const Key('simple-focuser-position-section'),
        style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
      ),
      if (c.canSetZero) ...[
        simpleWindowRow(
          l10n.focuserSetZero,
          id: 'SetZero',
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton(
              key: const Key('simple-focuser-set-zero'),
              onPressed: still && !_askZero && pos != 0
                  ? () => setState(() => _askZero = true)
                  : null,
              child: Text(l10n.focuserSetZeroButton),
            ),
          ),
        ),
        Text(l10n.focuserSetZeroHint, style: AraText.caption),
        if (_askZero)
          simpleWindowConfirm(
            question: l10n.focuserSetZeroAsk('$pos'),
            confirm: l10n.focuserSetZero,
            onCancel: () => setState(() => _askZero = false),
            onConfirm: () => _run(
              () => ref.read(focuserProvider.notifier).setZero(),
              l10n.focuserCouldntSetZero,
            ),
          ),
      ],
      if (c.canCalibrate) ...[
        simpleWindowRow(
          l10n.focuserCalibrate,
          id: 'Calibrate',
          Align(
            alignment: Alignment.centerRight,
            child: calibrating
                ? FilledButton(
                    key: const Key('simple-focuser-calibrate-stop'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AraColors.emergencyStop,
                      foregroundColor: AraColors.selectionFg,
                    ),
                    onPressed: () => _run(
                      () => ref
                          .read(focuserProvider.notifier)
                          .calibrate(abort: true),
                      l10n.focuserCouldntCalibrate,
                    ),
                    child: Text(l10n.deviceStop),
                  )
                : OutlinedButton(
                    key: const Key('simple-focuser-calibrate'),
                    onPressed: still
                        ? () => _run(
                            () => ref.read(focuserProvider.notifier).calibrate(),
                            l10n.focuserCouldntCalibrate,
                          )
                        : null,
                    child: Text(l10n.focuserCalibrateButton),
                  ),
          ),
        ),
        Text(
          switch (s.calibration) {
            'calibrating' => l10n.focuserCalibrating,
            'calibrated' => l10n.focuserCalibrated,
            _ => l10n.focuserCalibrateHint,
          },
          key: const Key('simple-focuser-calibration'),
          style: AraText.caption,
        ),
        if (calibrating) const LinearProgressIndicator(),
      ],
    ];
  }

  /// One Position action; a refusal or a lost rig says why in a pill.
  Future<void> _run(Future<bool> Function() action, String failed) async {
    setState(() => _askZero = false);
    final notify = userNotifier(context, origin: SimpleStatusOrigin.focuser);
    final l10n = context.l10n;
    try {
      if (!await action()) _sayBusy(ref, l10n);
    } catch (e) {
      notify(failed, detail: failureReason(l10n, e), error: true);
    }
  }

  /// The knobs move nothing while autofocus runs (a touch would spoil its
  /// curve) or while the position is unknown (a roll would jump from 0).
  bool _locked(FocuserStatus s) =>
      s.position == null || ref.read(autofocusLiveProvider).run.isRunning;

  Future<void> _go(FocuserStatus s, int target) async {
    if (_locked(s)) return;
    final from = s.position!;
    if (target == from) return;
    setState(() => _sent = target);
    // A relative focuser takes the change, not a position.
    final absolute = s.capabilities?.absoluteFocuser ?? true;
    final notify = userNotifier(context, origin: SimpleStatusOrigin.focuser);
    final l10n = context.l10n;
    try {
      final performed = await ref
          .read(focuserProvider.notifier)
          .move(absolute ? target : target - from);
      if (!performed) _sayBusy(ref, l10n);
    } catch (e) {
      notify(
        l10n.deviceCouldntMoveFocuser,
        detail: failureReason(l10n, e),
        error: true,
      );
    }
  }

  /// #1544 — the Simple tier of focus: whether plans refocus by themselves,
  /// how sharp to keep focus, and the filter autofocus runs through. The
  /// profile's four triggers, the exposure, binning and step size stay in
  /// Advanced Mode's Settings.
  List<Widget> _autofocusSettings() {
    final l10n = context.l10n;
    final section = ref.watch(autofocusSettingsProvider);
    final af = section.value;
    if (af == null) {
      return [
        SectionNotLoaded(
          section: section,
          padding: EdgeInsets.zero,
          onRetry: () {
            final api = ref.read(profileApiProvider);
            if (api != null) {
              ref.read(autofocusSettingsProvider.notifier).load(api);
            }
          },
        ),
      ];
    }
    final on = autofocusDuringPlans(af);
    final sharp = keepFocusSharpOf(af);
    final slots = ref.watch(filterWheelProvider).value?.slots ?? const [];
    return [
      simpleWindowRow(
        l10n.deviceAutofocusDuringPlans,
        id: 'Autofocus during plans',
        _OnOff(
          id: 'simple-focuser-plans',
          on: on,
          group: l10n.deviceAutofocusDuringPlans,
          onChanged: (v) =>
              _saveAutofocus((s) => withAutofocusDuringPlans(s, v)),
        ),
      ),
      Text(
        on ? l10n.deviceAutofocusOnHint : l10n.deviceAutofocusOffHint,
        key: const Key('simple-focuser-plans-hint'),
        style: kSimpleCaption,
      ),
      if (on) ...[
        _sharpChips(sharp),
        Text(
          _sharpHint(sharp),
          key: const Key('simple-focuser-sharp-hint'),
          style: kSimpleCaption,
        ),
        // Without a wheel there is no filter to pick.
        if (slots.isNotEmpty) ...[
          _filterChips(af.afFilter, [
            for (final f in slots)
              if (f.name.isNotEmpty) (f.name, f.name, f.name),
          ]),
          Text(l10n.deviceAfFilterHint, style: kSimpleCaption),
        ],
      ],
    ];
  }

  /// [_autofocusSettings] on a sideways phone: what is set, a line each; the
  /// choice and what it does open under it.
  List<Widget> _sideAutofocus() {
    final l10n = context.l10n;
    final af = ref.watch(autofocusSettingsProvider).value;
    if (af == null) return _autofocusSettings();
    final on = autofocusDuringPlans(af);
    final sharp = keepFocusSharpOf(af);
    final filters = [
      for (final f
          in ref.watch(filterWheelProvider).value?.slots ??
              const <FilterSlot>[])
        if (f.name.isNotEmpty) (f.name, f.name, f.name),
    ];
    Widget choice(Widget chips) =>
        PhoneCell(padding: const EdgeInsets.fromLTRB(3, 3, 3, 0), child: chips);
    return [
      simpleWindowRow(
        l10n.deviceRefocusInPlans,
        id: 'Autofocus during plans',
        _OnOff(
          id: 'simple-focuser-plans',
          on: on,
          group: l10n.deviceAutofocusDuringPlans,
          onChanged: (v) =>
              _saveAutofocus((s) => withAutofocusDuringPlans(s, v)),
        ),
      ),
      if (!on)
        Text(
          l10n.deviceAutofocusOffHint,
          key: const Key('simple-focuser-plans-hint'),
          style: kSimpleCaption,
        )
      else ...[
        SideFold(
          key: const Key('simple-focuser-sharp'),
          label: l10n.deviceKeepSharp,
          value: switch (sharp) {
            KeepFocusSharp.relaxed => l10n.deviceKeepSharpRelaxed,
            KeepFocusSharp.normal => l10n.deviceKeepSharpNormal,
            KeepFocusSharp.tight => l10n.deviceKeepSharpTight,
            _ => l10n.deviceKeepSharpCustom,
          },
          children: [
            choice(_sharpChips(sharp, named: false)),
            PhoneNote(_sharpHint(sharp)),
          ],
        ),
        if (filters.isNotEmpty)
          SideFold(
            key: const Key('simple-focuser-af-filter'),
            label: l10n.deviceAutofocusFilter,
            value: af.afFilter.isEmpty ? '—' : af.afFilter,
            children: [
              choice(_filterChips(af.afFilter, filters, named: false)),
              PhoneNote(l10n.deviceAfFilterHint),
            ],
          ),
      ],
    ];
  }

  Widget _sharpChips(KeepFocusSharp? sharp, {bool named = true}) {
    final l10n = context.l10n;
    return SimpleChipsRow<KeepFocusSharp>(
      label: l10n.deviceKeepFocusSharp,
      named: named,
      keyPrefix: 'simple-focuser-sharp',
      options: [
        (KeepFocusSharp.relaxed, l10n.deviceKeepSharpRelaxed, 'relaxed'),
        (KeepFocusSharp.normal, l10n.deviceKeepSharpNormal, 'normal'),
        (KeepFocusSharp.tight, l10n.deviceKeepSharpTight, 'tight'),
        // What the triggers read when they match no preset: shown picked,
        // takes no tap, and a preset over it overwrites them.
        if (sharp == KeepFocusSharp.custom)
          (KeepFocusSharp.custom, l10n.deviceKeepSharpCustom, 'custom'),
      ],
      selected: sharp,
      onPick: (p) => _saveAutofocus((s) => withKeepFocusSharp(s, p)),
    );
  }

  String _sharpHint(KeepFocusSharp? sharp) => sharp == KeepFocusSharp.custom
      ? context.l10n.deviceKeepSharpCustomHint
      : context.l10n.deviceKeepSharpHint(
          simpleCelsius(sharp!.tempC),
          sharp.hfrPct.round().toString(),
          sharp.hours.toString(),
        );

  Widget _filterChips(
    String picked,
    List<(String, String, String)> filters, {
    bool named = true,
  }) => SimpleChipsRow<String>(
    label: context.l10n.deviceAfFilter,
    named: named,
    keyPrefix: 'simple-focuser-af-filter',
    options: filters,
    selected: picked,
    onPick: (f) => _saveAutofocus((s) => s.copyWith(afFilter: f)),
  );

  /// Applies [change] to the autofocus settings and keeps it in the profile.
  /// Not loaded from the rig: refused with nothing sent, and says why; a
  /// failed save puts the rig's copy back (ADR 0015).
  Future<void> _saveAutofocus(
    AutofocusSettings Function(AutofocusSettings) change,
  ) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.focuser);
    final l10n = context.l10n;
    try {
      await ref.read(autofocusSettingsProvider.notifier).changeAndSave(change);
    } catch (e) {
      notify(
        l10n.deviceCouldntSaveThat,
        detail: e is SectionNotLoadedException || e is SectionConflictException
            ? e.toString()
            : failureReason(l10n, e),
        error: true,
      );
    }
  }

  /// One knob with its name under it ("Coarse"): a slider to
  /// screen readers, Up and Down a click from the keyboard. It sits centred
  /// in a slot [slot] tall (the coarse knob's height), so both knobs' marks
  /// and both captions line up.
  Widget _knob(
    FocuserStatus s,
    String id,
    String name,
    String label,
    int step,
    FocusNode focus,
    Size size,
    double slot,
  ) {
    final pos = s.position ?? 0;
    // Locked while autofocus runs or the position is unknown (see _locked).
    final enabled =
        s.position != null &&
        !ref.watch(autofocusLiveProvider.select((l) => l.run.isRunning));
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: AraSpace.s4,
      children: [
        SizedBox(
          height: slot,
          child: Center(
            child: FocusableActionDetector(
              focusNode: focus,
              onShowFocusHighlight: (v) =>
                  setState(() => _highlighted = v ? focus : null),
              // Up goes in, like the knob rolled up.
              shortcuts: const {
                SingleActivator(LogicalKeyboardKey.arrowUp): _DialStep(-1),
                SingleActivator(LogicalKeyboardKey.arrowDown): _DialStep(1),
              },
              actions: {
                _DialStep: CallbackAction<_DialStep>(
                  onInvoke: (i) => _go(s, _clamp(pos + i.dir * step, s)),
                ),
              },
              child: Semantics(
                slider: true,
                enabled: enabled,
                label: label,
                // Increase is the bigger number, out; the knob rolled up and
                // the Up key go in, so the reader says which way it goes.
                hint: context.l10n.deviceKnobHint,
                value: simpleSteps(pos),
                increasedValue: simpleSteps(_clamp(pos + step, s)),
                decreasedValue: simpleSteps(_clamp(pos - step, s)),
                onIncrease: enabled
                    ? () => _go(s, _clamp(pos + step, s))
                    : null,
                onDecrease: enabled
                    ? () => _go(s, _clamp(pos - step, s))
                    : null,
                child: _FocusThumbwheel(
                  key: Key('simple-focuser-$id'),
                  size: size,
                  line: PhoneLook.sidewaysOf(context),
                  focused: _highlighted == focus,
                  enabled: enabled,
                  onClicks: (n) {
                    HapticFeedback.selectionClick();
                    setState(
                      () => _target = _clamp((_target ?? pos) + n * step, s),
                    );
                  },
                  onRelease: () {
                    final t = _target;
                    setState(() => _target = null);
                    if (t != null) _go(s, t);
                  },
                  // The system took the finger: nothing moves.
                  onCancel: () => setState(() => _target = null),
                ),
              ),
            ),
          ),
        ),
        Text(name, style: AraText.caption),
      ],
    );
  }

  /// The position and the two knobs on a sideways phone, on a card as high as
  /// the panel: a longer knob is a finer one.
  Widget _knobs(FocuserStatus s, int pos, int coarse, int fine) {
    final l10n = context.l10n;
    final scale = simpleRailScale(context);
    // Less the words over and under a knob.
    final high = (simpleSideRoom(context) - 60 * scale).clamp(120.0, 200.0);
    Widget knob(
      String id,
      String name,
      String label,
      int step,
      FocusNode focus,
      double wide,
    ) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.arrow_drop_up,
              size: 18,
              color: AraColors.textSecondary,
            ),
            Text(l10n.deviceIn, style: AraText.caption),
          ],
        ),
        const SizedBox(height: 2),
        _knob(s, id, name, label, step, focus, Size(wide * scale, high), high),
      ],
    );
    return PhoneGroup(
      rows: [
        PhoneCell(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
          child: LayoutBuilder(
            builder: (context, box) {
              final reading = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  WholeWords(
                    child: Text(l10n.devicePosition, style: AraText.caption),
                  ),
                  // Never over two lines: "31 250" is one number.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      simpleSteps(pos),
                      maxLines: 1,
                      style: kSimpleReadingLarge,
                    ),
                  ),
                  StatusBlink(
                    on: _target == null && s.isMoving,
                    child: WholeWords(
                      child: Text(
                        _target != null
                            ? l10n.deviceLetGoToMoveTo(
                                _oneLine(simpleSteps(_target!)),
                              )
                            : s.isMoving
                            ? (_sent != null
                                  ? l10n.deviceMovingTo(
                                      _oneLine(simpleSteps(_sent!)),
                                    )
                                  : l10n.deviceMoving)
                            : '',
                        style: AraText.caption.copyWith(
                          color: AraColors.accentConnected,
                        ),
                      ),
                    ),
                  ),
                  if (s.temperature != null) ...[
                    const SizedBox(height: AraSpace.s4),
                    WholeWords(
                      child: Text(
                        l10n.deviceTemperature,
                        style: AraText.caption,
                      ),
                    ),
                    WholeWords(
                      child: Text(
                        _oneLine(simpleCelsius(s.temperature!)),
                        style: kPhoneText.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              );
              final wheels = [
                knob(
                  'coarse',
                  l10n.deviceCoarse,
                  l10n.deviceCoarseFocus,
                  coarse,
                  _coarseFocus,
                  60,
                ),
                knob(
                  'fine',
                  l10n.deviceFine,
                  l10n.deviceFineFocus,
                  fine,
                  _fineFocus,
                  44,
                ),
              ];
              // Too thin a column beside them for the numbers: over the knobs.
              // A knob is as wide as the words over it.
              final painter = TextPainter(
                text: TextSpan(
                  text: l10n.deviceIn,
                  style: DefaultTextStyle.of(
                    context,
                  ).style.merge(AraText.caption),
                ),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
              )..layout();
              final words = painter.width + 18;
              painter.dispose();
              final beside =
                  box.maxWidth -
                      math.max(60 * scale, words) -
                      math.max(44 * scale, words) -
                      2 * AraSpace.s16 >=
                  MediaQuery.textScalerOf(context).scale(76);
              return beside
                  ? Row(
                      spacing: AraSpace.s16,
                      children: [Expanded(child: reading), ...wheels],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AraSpace.s8,
                      children: [
                        reading,
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: wheels,
                        ),
                      ],
                    );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(focuserProvider).value;
    final children = <Widget>[
      SimpleDeviceHeader(type: context.l10n.deviceFocuser, status: s),
    ];
    if (s == null || !s.isConnected) {
      children.add(
        SimpleNotConnected(EquipmentDeviceType.focuser, s?.connectionState),
      );
    } else {
      final pos = s.position ?? 0;
      final (coarse, fine) = _clicks(s);
      final l10n = context.l10n;
      final scale = simpleRailScale(context);
      if (PhoneLook.sidewaysOf(context)) {
        return _SideBody(
          key: const Key('simple-device-focuser'),
          groups: [
            PhoneSplit(
              leftFlex: 23,
              rightFlex: 20,
              left: [_knobs(s, pos, coarse, fine)],
              right: [
                PhoneGroup(rows: sideLines(_sideAutofocus())),
                const PhoneGroup(
                  rows: [
                    PhoneCell(
                      padding: EdgeInsets.all(AraSpace.s8),
                      child: _AutofocusButton(),
                    ),
                  ],
                ),
              ],
            ),
            if (widget.inSettings)
              ..._sideGroups([
                ..._position(s),
                ..._versions(
                  context,
                  ref.watch(deviceDriverProvider('focuser')).value,
                ),
              ]),
          ],
        );
      }
      children.addAll([
        Row(
          spacing: AraSpace.s12,
          children: [
            // Where the focuser is, big; where it will go shows under it.
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(l10n.devicePosition, style: AraText.caption),
                  Text(
                    simpleSteps(pos),
                    style: kSimpleReadingLarge,
                  ),
                  // Moving is working: blinking green (DESIGN.md status rule).
                  StatusBlink(
                    on: _target == null && s.isMoving,
                    child: Text(
                      _target != null
                          ? l10n.deviceLetGoToMoveTo(simpleSteps(_target!))
                          : s.isMoving
                          ? (_sent != null
                                ? l10n.deviceMovingTo(simpleSteps(_sent!))
                                : l10n.deviceMoving)
                          : '',
                      style: AraText.caption.copyWith(
                        color: AraColors.accentConnected,
                      ),
                    ),
                  ),
                  if (s.temperature != null) ...[
                    const SizedBox(height: AraSpace.s8),
                    Text(l10n.deviceTemperature, style: AraText.caption),
                    Text(simpleCelsius(s.temperature!), style: kSimpleText),
                  ],
                ],
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              spacing: AraSpace.s4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.arrow_drop_up,
                      size: 20,
                      color: AraColors.textSecondary,
                    ),
                    Text(l10n.deviceIn, style: AraText.caption),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: AraSpace.s8,
                  children: [
                    _knob(
                      s,
                      'coarse',
                      l10n.deviceCoarse,
                      l10n.deviceCoarseFocus,
                      coarse,
                      _coarseFocus,
                      Size(72 * scale, 180 * scale),
                      180 * scale,
                    ),
                    _knob(
                      s,
                      'fine',
                      l10n.deviceFine,
                      l10n.deviceFineFocus,
                      fine,
                      _fineFocus,
                      Size(56 * scale, 140 * scale),
                      180 * scale,
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.arrow_drop_down,
                      size: 20,
                      color: AraColors.textSecondary,
                    ),
                    Text(l10n.deviceOut, style: AraText.caption),
                  ],
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: AraSpace.s12),
        const _AutofocusButton(),
        ..._autofocusSettings(),
      ]);
    }
    if (widget.inSettings) {
      children.addAll([
        if (s != null && s.isConnected) ..._position(s),
        ..._versions(context, ref.watch(deviceDriverProvider('focuser')).value),
      ]);
    }
    return PanelLines(
      key: const Key('simple-device-focuser'),
      lines: children,
    );
  }
}

/// A dial drawn like a safe's: the whole face turns under a fixed mark,
/// reporting each [detent] turned (clockwise +1, counter-clockwise −1), then
/// the release. A scroll over it turns it the same way and counts as let go
/// once the scrolling stops. [angle] turns the face to the reading the mark
/// shows; [centre] sits in the middle and takes its own taps. Turned on, it
/// claims the finger at once (no drag slop), so the dial follows from the
/// first touch; turned off, it takes no finger, so a swipe on it scrolls the
/// page. A finger that strays well off the face drops the turn, as a cancel.
/// iOS has no rotary control of its own.
class _Dial extends StatefulWidget {
  const _Dial({
    super.key,
    required this.detent,
    required this.angle,
    required this.painter,
    required this.onDetent,
    required this.onRelease,
    required this.onCancel,
    required this.centre,
    required this.size,
    this.focused = false,
    this.enabled = true,
  });

  /// One click's turn, in radians.
  final double detent;

  /// The face's turn at rest, in radians; the parent moves it a detent at
  /// each click, so the face keeps only the part of a turn not yet a click.
  final double angle;
  final CustomPainter painter;
  final double size;

  final ValueChanged<int> onDetent;
  final VoidCallback onRelease;

  /// A turn the system cut off (a pointer cancel), instead of [onRelease].
  final VoidCallback onCancel;
  final Widget centre;

  /// Off: the face is dimmed and turns nothing; the middle still works.
  final bool enabled;

  /// Keyboard focus: a ring round the face.
  final bool focused;

  @override
  State<_Dial> createState() => _DialState();
}

class _DialState extends State<_Dial> {
  double get _size => widget.size;

  /// The turn not yet a whole detent, and the finger's last angle.
  double _pending = 0;
  double? _last;

  /// This drag is a trackpad's two-finger pan, with no usable position.
  bool _panned = false;
  double _scrolled = 0;

  /// A scroll counts as let go this long after its last tick.
  static const _scrollRest = Duration(milliseconds: 350);
  Timer? _scrollTimer;

  @override
  void dispose() {
    _scrollTimer?.cancel();
    super.dispose();
  }

  double _at(Offset p) => math.atan2(p.dy - _size / 2, p.dx - _size / 2);

  void _turnBy(double d) {
    if (!widget.enabled) return;
    setState(() => _pending += d);
    final whole = (_pending / widget.detent).truncate();
    if (whole != 0) {
      _pending -= whole * widget.detent;
      widget.onDetent(whole);
    }
  }

  void _turn(Offset p) {
    if (_last == null) return; // dropped: dragged off the face
    // Well off the face (a quarter of it past the rim): drop the turn.
    if ((p - Offset(_size / 2, _size / 2)).distance > _size * 0.75) {
      _cancelled = true;
      _end();
      return;
    }
    final a = _at(p);
    var d = a - (_last ?? a);
    if (d > math.pi) d -= 2 * math.pi;
    if (d < -math.pi) d += 2 * math.pi;
    _last = a;
    _turnBy(d);
  }

  /// Set by a pointer cancel, which reaches the pan as an ordinary end.
  bool _cancelled = false;

  void _end() {
    if (_last == null) return;
    _last = null;
    setState(() => _pending = 0);
    _cancelled ? widget.onCancel() : widget.onRelease();
    _cancelled = false;
  }

  void _scroll(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !widget.enabled) return;
    // Claimed, so the sheet under the window doesn't scroll as well.
    GestureBinding.instance.pointerSignalResolver.register(e, (e) {
      // One notch, one click, however many pixels the wheel reports; a
      // smooth wheel's small deltas add up to 7 first.
      _scrolled += (e as PointerScrollEvent).scrollDelta.dy;
      if (_scrolled.abs() < 7) return;
      final dir = _scrolled.sign;
      _scrolled = 0;
      _pending = 0;
      _turnBy(dir * widget.detent);
      _scrollTimer?.cancel();
      _scrollTimer = Timer(_scrollRest, () {
        setState(() => _pending = 0);
        widget.onRelease();
      });
    });
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: _size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        if (widget.focused)
          DecoratedBox(
            decoration: const ShapeDecoration(
              shape: CircleBorder(
                side: BorderSide(color: AraColors.accentInfo, width: 2),
              ),
            ),
            child: SizedBox.square(dimension: _size),
          ),
        // A listener sees the cancel before the pan turns it into an end.
        Listener(
          onPointerDown: (_) => _cancelled = false,
          onPointerCancel: (_) => _cancelled = true,
          onPointerSignal: _scroll,
          child: RawGestureDetector(
            gestures: {
              if (widget.enabled)
                _EagerPan: GestureRecognizerFactoryWithHandlers<_EagerPan>(
                  _EagerPan.new,
                  (r) {
                    r
                      ..dragStartBehavior = DragStartBehavior.down
                      ..onStart = (d) {
                        _panned = d.kind == PointerDeviceKind.trackpad;
                        _last = _panned ? 0 : _at(d.localPosition);
                      }
                      ..onUpdate = (d) {
                        if (_panned) {
                          // Two fingers: 7 pt of travel a degree, down
                          // clockwise, as the wheel.
                          if (_last != null) {
                            _turnBy(d.delta.dy * math.pi / 1260);
                          }
                        } else {
                          _turn(d.localPosition);
                        }
                      }
                      ..onEnd = (_) {
                        _end();
                      }
                      ..onCancel = () {
                        _cancelled = true;
                        _end();
                      };
                  },
                ),
            },
            child: Opacity(
              opacity: widget.enabled ? 1 : 0.4,
              child: Transform.rotate(
                angle: widget.angle + _pending,
                // Painted once and turned, not repainted every frame.
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: Size.square(_size),
                    painter: widget.painter,
                  ),
                ),
              ),
            ),
          ),
        ),
        // The fixed mark the face turns under; a finger on it turns the dial.
        const Positioned(
          top: 0,
          child: IgnorePointer(
            child: Icon(
              Icons.arrow_drop_down,
              size: 28,
              color: AraColors.accentInfo,
            ),
          ),
        ),
        SizedBox.square(dimension: _size * 0.36, child: widget.centre),
      ],
    ),
  );
}

/// A focus knob seen from the side: an upright knurled cylinder whose ridges
/// roll with the finger, reporting each click ([kSimpleFocusClick] of
/// travel: down +1, out; up −1, in), then the release. A scroll over it
/// rolls it the same way and counts as let go once the scrolling stops.
/// Turned on, it claims the finger at once (no drag slop), so it follows from
/// the first touch; turned off, it takes no finger, so a swipe on it scrolls
/// the page. A finger that strays a knob's width off either side drops the
/// roll, as a cancel.
class _FocusThumbwheel extends StatefulWidget {
  const _FocusThumbwheel({
    super.key,
    required this.size,
    required this.onClicks,
    required this.onRelease,
    required this.onCancel,
    this.focused = false,
    this.enabled = true,
    this.line = false,
  });

  final Size size;

  /// The fixed mark is a line across it, not a tip either side: the knob then
  /// fills its width.
  final bool line;
  final ValueChanged<int> onClicks;
  final VoidCallback onRelease;

  /// A roll the system cut off (a pointer cancel), instead of [onRelease].
  final VoidCallback onCancel;

  /// Off: dimmed, and it rolls nothing.
  final bool enabled;

  /// Keyboard focus: a ring round it.
  final bool focused;

  @override
  State<_FocusThumbwheel> createState() => _FocusThumbwheelState();
}

class _FocusThumbwheelState extends State<_FocusThumbwheel> {
  /// How far the surface has rolled, and the roll not yet a whole click.
  double _rolled = 0;
  double _pending = 0;
  bool _dragging = false;

  /// How far this drag has strayed sideways; past a knob's width off its
  /// side, the roll drops.
  double _sideways = 0;

  /// Set by a pointer cancel, which reaches the drag as an ordinary end.
  bool _cancelled = false;

  /// A scroll counts as let go this long after its last tick.
  static const _scrollRest = Duration(milliseconds: 350);
  Timer? _scrollTimer;
  double _scrolled = 0;

  @override
  void dispose() {
    _scrollTimer?.cancel();
    super.dispose();
  }

  void _roll(double dy) {
    if (!widget.enabled) return;
    setState(() => _rolled += dy);
    _pending += dy;
    final whole = (_pending / kSimpleFocusClick).truncate();
    if (whole != 0) {
      _pending -= whole * kSimpleFocusClick;
      widget.onClicks(whole);
    }
  }

  void _end() {
    if (!_dragging) return;
    _dragging = false;
    _pending = 0;
    _cancelled ? widget.onCancel() : widget.onRelease();
    _cancelled = false;
  }

  void _scroll(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !widget.enabled) return;
    // Claimed, so the sheet under the window doesn't scroll as well.
    GestureBinding.instance.pointerSignalResolver.register(e, (e) {
      // A wheel notch is tens of pixels: one notch, one click. A smooth
      // wheel's small deltas add up to half a click first.
      _scrolled += (e as PointerScrollEvent).scrollDelta.dy;
      if (_scrolled.abs() >= kSimpleFocusClick / 2) {
        final dir = _scrolled.sign;
        _scrolled = 0;
        _pending = 0;
        _roll(dir * kSimpleFocusClick);
      }
      _scrollTimer?.cancel();
      _scrollTimer = Timer(_scrollRest, () {
        _pending = 0;
        widget.onRelease();
      });
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _cancelled = false,
    onPointerCancel: (_) => _cancelled = true,
    onPointerSignal: _scroll,
    child: RawGestureDetector(
      gestures: {
        if (widget.enabled)
          _EagerPan: GestureRecognizerFactoryWithHandlers<_EagerPan>(
            _EagerPan.new,
            (r) {
              r
                ..dragStartBehavior = DragStartBehavior.down
                ..onStart = (_) {
                  _dragging = true;
                  _sideways = 0;
                }
                ..onUpdate = (d) {
                  if (!_dragging) return; // dropped: dragged off the knob
                  // Counted from the finger's own travel: a trackpad's
                  // two-finger pan reports no usable position.
                  _sideways += d.delta.dx;
                  if (_sideways.abs() > widget.size.width * 1.5) {
                    _cancelled = true;
                    _end();
                    return;
                  }
                  _roll(d.delta.dy);
                }
                ..onEnd = (_) {
                  _end();
                }
                ..onCancel = () {
                  _cancelled = true;
                  _end();
                };
            },
          ),
      },
      child: Opacity(
        opacity: widget.enabled ? 1 : 0.4,
        child: CustomPaint(
          size: widget.size,
          painter: _ThumbwheelPainter(
            _rolled,
            focused: widget.focused,
            line: widget.line,
          ),
        ),
      ),
    ),
  );
}

/// The knob's side: a shaded cylinder with ridges round it at a fixed pitch,
/// drawn where they face the viewer, and the fixed marks it rolls past.
class _ThumbwheelPainter extends CustomPainter {
  const _ThumbwheelPainter(
    this.rolled, {
    this.focused = false,
    this.line = false,
  });

  /// How far the surface has rolled, in logical pixels (down positive).
  final double rolled;
  final bool focused;
  final bool line;

  @override
  void paint(Canvas canvas, Size size) {
    final side = line ? 0.0 : 6.0;
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(side, 0, size.width - side * 2, size.height),
      const Radius.circular(AraRadius.pill),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AraColors.bgPrimary,
            AraColors.tileFill,
            AraColors.bgPrimary,
          ],
        ).createShader(body.outerRect),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = focused ? AraColors.accentInfo : AraColors.border
        ..strokeWidth = focused ? 2 : 1,
    );
    final r = size.height / 2 - 6;
    final cy = size.height / 2;
    // A ridge every 1.4 clicks of surface, rolling with the finger.
    final n = (2 * math.pi * r / (kSimpleFocusClick * 1.4)).round();
    final pitch = 2 * math.pi / n;
    final turned = -rolled / r;
    for (var i = 0; i < n; i++) {
      final a = turned + i * pitch;
      final facing = math.cos(a);
      if (facing <= 0.05) continue;
      final y = cy - math.sin(a) * r;
      canvas.drawLine(
        Offset(side + 8, y),
        Offset(size.width - side - 8, y),
        Paint()
          ..color = AraColors.textPrimary.withValues(
            alpha: 0.08 + 0.32 * facing,
          )
          ..strokeWidth = 1 + 2.2 * facing,
      );
    }
    // The fixed marks either side that the ridges roll past.
    final mark = Paint()..color = AraColors.accentInfo;
    if (line) {
      canvas.drawRect(Rect.fromLTRB(4, cy - 2, size.width - 4, cy + 2), mark);
      return;
    }
    canvas.drawPath(
      Path()
        ..moveTo(0, cy - 6)
        ..lineTo(7, cy)
        ..lineTo(0, cy + 6),
      mark,
    );
    canvas.drawPath(
      Path()
        ..moveTo(size.width, cy - 6)
        ..lineTo(size.width - 7, cy)
        ..lineTo(size.width, cy + 6),
      mark,
    );
  }

  @override
  bool shouldRepaint(_ThumbwheelPainter old) =>
      old.rolled != rolled || old.focused != focused || old.line != line;
}

/// One keyboard step of a knob or dial (+1 or −1).
class _DialStep extends Intent {
  const _DialStep(this.dir);
  final int dir;
}

/// A pan that wins the finger on touch-down, ahead of the sheet's scroll and
/// without waiting for the drag slop.
class _EagerPan extends PanGestureRecognizer {
  _EagerPan({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }

  /// A two-finger trackpad scroll (macOS sends it as a pan, not a wheel
  /// signal) rolls the control the same way, ahead of the page's scroll.
  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    super.addAllowedPointerPanZoom(event);
    resolve(GestureDisposition.accepted);
  }
}

/// The rotator dial's face: a knurled rim, a tick every 5°, and a long one
/// with its number every 30°, running clockwise from 0 at the top. The
/// numbers follow the user's text size, as the dial itself does.
class _AngleScalePainter extends CustomPainter {
  const _AngleScalePainter(this.textScaler);

  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 14;
    canvas.drawCircle(c, r, Paint()..color = AraColors.tileFill);
    // The knurled grip round the edge.
    final grip = Paint()
      ..color = AraColors.border
      ..strokeWidth = 2;
    for (var i = 0; i < 90; i++) {
      final a = i * 2 * math.pi / 90;
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + dir * (r - 6), c + dir * r, grip);
    }
    for (var deg = 0; deg < 360; deg += 5) {
      final a = (deg - 90) * math.pi / 180;
      final dir = Offset(math.cos(a), math.sin(a));
      final major = deg % 30 == 0;
      canvas.drawLine(
        c + dir * (r - (major ? 22 : 15)),
        c + dir * (r - 9),
        Paint()
          ..color = major ? AraColors.textPrimary : AraColors.textSecondary
          ..strokeWidth = major ? 2.5 : 1.2,
      );
      if (!major) continue;
      final label = TextPainter(
        text: TextSpan(
          text: '$deg',
          style: AraText.caption.copyWith(
            color: AraColors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      label.paint(
        canvas,
        c + dir * (r - 32) - Offset(label.width / 2, label.height / 2),
      );
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(_AngleScalePainter old) => old.textScaler != textScaler;
}

/// Autofocus under the knobs, full width: green to start, red with Cancel
/// autofocus while it runs (user, 2026-11-07). Dark words on the green and
/// white on Emergency Stop's red (5:1; Fault Red gives 4.2:1).
class _AutofocusButton extends ConsumerWidget {
  const _AutofocusButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(autofocusLiveProvider);
    final running = live.run.isRunning;
    final af = ref.read(autofocusLiveProvider.notifier);
    final label = running
        ? context.l10n.deviceCancelAutofocus
        : context.l10n.deviceAutofocus;
    final sideways = PhoneLook.sidewaysOf(context);
    // Sideways blue, as a phone panel's main action.
    final fg = running || sideways
        ? AraColors.selectionFg
        : AraColors.bgPrimary;
    return Material(
      color: running
          ? AraColors.emergencyStop
          : sideways
          ? AraColors.selectionBg
          : AraColors.accentConnected,
      borderRadius: BorderRadius.circular(AraRadius.simplePanel),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const Key('simple-focuser-autofocus'),
        onTap: live.busy ? null : (running ? af.cancel : af.start),
        child: Semantics(
          button: true,
          enabled: !live.busy,
          label: label,
          excludeSemantics: true,
          child: Container(
            constraints: BoxConstraints(minHeight: sideways ? 44 : 48),
            padding: const EdgeInsets.symmetric(horizontal: AraSpace.s12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: AraSpace.s8,
              children: [
                if (!running && !sideways)
                  Icon(Icons.center_focus_strong, size: 22, color: fg),
                Flexible(
                  child: Text(
                    label,
                    style: kSimpleText.copyWith(
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The guide camera's window, titled with its camera like Camera's: its
/// connection and gain. The guider's own settings are in the Guider panel.
class SimpleGuiderWindow extends ConsumerStatefulWidget {
  const SimpleGuiderWindow({super.key, this.inSettings = false});

  /// In Settings the window ends with the guide camera's versions.
  final bool inSettings;

  @override
  ConsumerState<SimpleGuiderWindow> createState() => _SimpleGuiderWindowState();
}

class _SimpleGuiderWindowState extends ConsumerState<SimpleGuiderWindow> {
  @override
  Widget build(BuildContext context) {
    final g = ref.watch(guiderStatusProvider).value;
    final camera = ref.watch(deviceDriverProvider('guidecamera')).value;
    final children = <Widget>[
      _WindowHeader(
        dot: simpleGuiderDot(g?.connectionState),
        title: camera?.name == null
            ? context.l10n.deviceGuiderCamera
            : '${context.l10n.deviceGuiderCamera} · ${camera!.name}',
      ),
    ];
    if (g == null || !g.isConnected) {
      children.add(
        SimpleNotConnected(EquipmentDeviceType.guider, switch (g?.connectionState) {
          GuiderConnectionState.connecting =>
            EquipmentConnectionState.connecting,
          GuiderConnectionState.waiting => EquipmentConnectionState.waiting,
          _ => null,
        }),
      );
    }
    // The guide camera's gain, the same slider and value as Guide mode's.
    children.add(const SimpleGuideGainSlider());
    // Rare and for experts: the full UI's own list, not a panel here.
    void advanced() => unawaited(
      Navigator.of(context).push(
        AraPageRoute<void>(
          builder: (_) => const Scaffold(
            body: SafeArea(
              child: Center(
                child: SizedBox(width: 760, child: GuiderAdvancedPanel()),
              ),
            ),
          ),
        ),
      ),
    );
    children.add(
      PhoneLook.sidewaysOf(context)
          ? PhoneRow(
              key: const Key('simple-guider-advanced'),
              label: context.l10n.guideAdvancedSettings,
              onTap: advanced,
            )
          : TextButton(
              key: const Key('simple-guider-advanced'),
              style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: advanced,
              child: Text(context.l10n.guideAdvancedSettings),
            ),
    );
    if (widget.inSettings) children.addAll(_versions(context, camera));
    if (PhoneLook.sidewaysOf(context)) {
      return _SideBody(
        key: const Key('simple-device-guider'),
        groups: _sideGroups(children),
      );
    }
    return PanelLines(
      key: const Key('simple-device-guider'),
      lines: children,
    );
  }
}

/// Changes the guider settings and saves them to the profile; [live] also
/// sends the guider its tuning (exposure, gain) without stopping guiding.
/// [change] is applied to the rig's copy (loaded once more first when it
/// isn't in) and saved whole. Not loaded, refused or stale: nothing is sent,
/// the rig's value shows again and it says why (ADR 0015).
Future<void> simpleSaveGuider(
  BuildContext context,
  WidgetRef ref,
  Phd2Settings Function(Phd2Settings) change, {
  bool live = false,
}) async {
  // The container, not ref: a mode change can unmount the panel while the
  // save is out, and a disposed ref would turn a saved setting into
  // "Couldn't save that" (review, #1490).
  final container = ProviderScope.containerOf(context, listen: false);
  final notify = userNotifier(context);
  final l10n = context.l10n;
  if (container.read(profileApiProvider) == null) {
    notify(
      l10n.deviceCouldntSaveThat,
      detail: l10n.shellRigNotConnected,
      error: true,
    );
    return;
  }
  try {
    await container.read(phd2SettingsProvider.notifier).changeAndSave(change);
    if (live &&
        container.read(guiderStatusProvider).value?.isConnected == true) {
      await container
          .read(guiderEquipmentProvider.notifier)
          .pushProfile(tuningOnly: true);
    }
  } catch (e) {
    notify(
      l10n.deviceCouldntSaveThat,
      detail: e is SectionNotLoadedException || e is SectionConflictException
          ? e.toString()
          : failureReason(l10n, e),
      error: true,
    );
  }
}

/// The Guider panel's slider row: label, slider and value on one line, so the
/// panel still fits an iPad without scrolling. [slider] carries the name and
/// value for screen readers, so the row's own text is left out of them.
Widget simpleSliderRow(
  BuildContext context,
  String label,
  Widget slider,
  String value,
) {
  final scale = MediaQuery.textScalerOf(context).scale;
  // As the rows around it.
  final sideways = PhoneLook.sidewaysOf(context);
  final style = sideways ? kPhoneText : kSimpleText;
  return Row(
    children: [
      ExcludeSemantics(
        child: SizedBox(
          width: scale(sideways ? 48 : 44),
          child: Text(label, style: style, maxLines: 1),
        ),
      ),
      Expanded(child: SizedBox(height: 44, child: slider)),
      ExcludeSemantics(
        child: SizedBox(
          width: scale(48),
          child: Text(
            value,
            style: sideways
                ? style.copyWith(color: AraColors.textSecondary)
                : style,
            textAlign: TextAlign.end,
            maxLines: 1,
          ),
        ),
      ),
    ],
  );
}

/// The guide camera's gain: the guider's own scale, percent of the camera's
/// range, set when the thumb is let go (Guide mode and the Guide Camera
/// window share it).
class SimpleGuideGainSlider extends ConsumerStatefulWidget {
  const SimpleGuideGainSlider({super.key, this.oneLine = false});

  /// Label, slider and value on one line, for the Guider panel's height.
  final bool oneLine;

  @override
  ConsumerState<SimpleGuideGainSlider> createState() =>
      _SimpleGuideGainSliderState();
}

class _SimpleGuideGainSliderState extends ConsumerState<SimpleGuideGainSlider> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    // Not in from the rig yet: no value and no slider (ADR 0015: never a
    // client default); the section loads itself.
    final gain =
        _drag ??
        ref.watch(phd2SettingsProvider).value?.guideCameraGain.toDouble();
    if (gain == null) {
      return simpleWindowRow(
        context.l10n.deviceGain,
        id: 'Gain',
        Text('—', style: kSimpleText),
      );
    }
    // Merged: Slider's own node carries the value as its label, so a plain
    // Semantics parent would leave VoiceOver's adjustable node unnamed.
    final slider = MergeSemantics(
      child: Semantics(
        label: context.l10n.deviceGain,
        child: AdaptiveSlider(
          key: const Key('simple-guider-gain'),
          min: 0,
          max: 100,
          divisions: 20,
          value: gain.clamp(0, 100),
          label: '${gain.round()} %',
          onChanged: (v) => setState(() => _drag = v),
          onChangeEnd: (v) {
            setState(() => _drag = null);
            simpleSaveGuider(
              context,
              ref,
              (p) => p.copyWith(guideCameraGain: v.round().clamp(0, 100)),
              live: true,
            );
          },
        ),
      ),
    );
    if (PhoneLook.sidewaysOf(context)) {
      return SideSlide(
        label: context.l10n.deviceGain,
        value: '${gain.round()} %',
        widest: '100 %',
        slider: slider,
      );
    }
    final value = Text('${gain.round()} %', style: kSimpleText);
    if (widget.oneLine) {
      return simpleSliderRow(
        context,
        context.l10n.deviceGain,
        slider,
        '${gain.round()} %',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        simpleWindowRow(context.l10n.deviceGain, id: 'Gain', value),
        slider,
      ],
    );
  }
}

/// A rotator angle as the window shows it: whole degrees, as the dial sets
/// them (user, 2026-11-07; the full UI keeps the decimals), 359.6 reading 0°.
String simpleDegrees(double a) => '${a.round() % 360}°';

/// The rotator's window: the sky angle big on the left (the mechanical angle
/// under it when they differ) and a dial on the right whose face is the sky
/// angle. The number under its mark is where the rotator is or, once turned,
/// where it will go: each click is a degree, and the target waits for the
/// dial's middle, Start (move there), which turns into Stop while the rotator
/// turns, or for Sync under the dial (tell the rotator it is there, without
/// moving; user, 2026-11-07). Reverse stays in the full UI.
class SimpleRotatorWindow extends ConsumerStatefulWidget {
  const SimpleRotatorWindow({super.key, this.inSettings = false});

  /// In Settings the window ends with the rotator's versions.
  final bool inSettings;

  @override
  ConsumerState<SimpleRotatorWindow> createState() =>
      _SimpleRotatorWindowState();
}

class _SimpleRotatorWindowState extends ConsumerState<SimpleRotatorWindow> {
  /// The Reverse switch: the rig keeps it. Says why when it can't.
  Future<void> _reverse(bool on) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.rotator);
    final l10n = context.l10n;
    try {
      if (!await ref.read(rotatorProvider.notifier).setReverse(on)) {
        _sayBusy(ref, l10n);
      }
    } catch (e) {
      notify(
        l10n.deviceCouldntReverse,
        detail: failureReason(l10n, e),
        error: true,
      );
    }
  }

  /// Where the dial was turned to, waiting for Rotate or Sync.
  double? _target;

  final _dialFocus = FocusNode(debugLabel: 'simple-rotator-dial');
  bool _dialFocused = false;

  @override
  void dispose() {
    _dialFocus.dispose();
    super.dispose();
  }

  static double _norm(double a) => (a % 360 + 360) % 360;

  static bool _same(double a, double b) => (_norm(a - b) + 0.05) % 360 < 0.1;

  /// [n] whole degrees from [from]: the first is the next whole degree that
  /// way (92.4: up 93, down 92).
  static double _snap(double from, int n) {
    final first = n > 0 ? (from + 1e-6).floor() : (from - 1e-6).ceil();
    return _norm((first + n).toDouble());
  }

  /// The signed shortest turn from [from] to [to], in (-180, 180].
  static double _delta(double from, double to) {
    final d = _norm(to - from);
    return d > 180 ? d - 360 : d;
  }

  /// Moves the target [n] degrees, the first click from the angle shown
  /// (92.4 reads 92°: down 91, up 93). Back to or across the rotator's angle
  /// there is nothing to do, so the target clears; across the far side, 180°
  /// away, it keeps counting.
  void _nudge(double sky, int n) {
    // One pan update can report several detents; each one is a click, so a
    // run that passes through the rotator's angle clears the target there.
    for (var i = 0; i < n.abs(); i++) {
      _step(sky, n.sign);
    }
  }

  void _step(double sky, int n) {
    final shown = sky.roundToDouble();
    final old = _target;
    final t = _snap(old ?? shown, n);
    final before = old == null ? 0.0 : _delta(sky, old);
    final after = _delta(sky, t);
    final crossed =
        old != null &&
        before.sign != after.sign &&
        before.abs() < 90 &&
        after.abs() < 90;
    setState(
      () => _target = crossed || _same(t, sky) || _same(t, shown) ? null : t,
    );
  }

  /// Rotate and Sync go through the shared rotator command (ADR 0013): it
  /// asks first while a plan runs (a Sync shifts the sky angle the plan frames
  /// by, #1670 re-audit), sends, and reports. The dial's target is spent once
  /// the command is sent.
  void _rotate() {
    final t = _target;
    if (t == null) return;
    ref
        .read(rotatorCommandProvider.notifier)
        .request(RotatorTarget.move(t, useSkyAngle: true), by: this);
  }

  void _sync() {
    final t = _target;
    if (t == null) return;
    ref
        .read(rotatorCommandProvider.notifier)
        .request(RotatorTarget.sync(t), by: this);
  }

  void _onCommand(
    DeviceCommand<RotatorTarget>? prev,
    DeviceCommand<RotatorTarget> next,
  ) {
    if (next.by != this) return;
    if (next.phase == DeviceCommandPhase.moving &&
        prev?.phase != DeviceCommandPhase.moving) {
      setState(() => _target = null); // spent, as a plain Start
    }
    if (next.outcomes == prev?.outcomes) return;
    final l10n = context.l10n;
    final notify = userNotifier(context, origin: SimpleStatusOrigin.rotator);
    final sync = prev?.target?.isSync ?? false;
    switch (next.refusal) {
      case DeviceCommandRefusal.busy:
        _sayBusy(ref, l10n);
      case DeviceCommandRefusal.failed:
        notify(
          sync ? l10n.deviceCouldntSyncRotator : l10n.deviceCouldntMoveRotator,
          detail: failureReason(l10n, next.error!),
          error: true,
        );
      case DeviceCommandRefusal.didntMove:
        notify(l10n.deviceCouldntMoveRotator, error: true);
      case null:
        break;
    }
  }

  Future<void> _halt() async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.rotator);
    final l10n = context.l10n;
    try {
      await ref.read(rotatorProvider.notifier).halt();
      if (mounted) ref.read(rotatorCommandProvider.notifier).stopped();
    } catch (e) {
      notify(
        l10n.deviceCouldntStopRotator,
        detail: failureReason(l10n, e),
        error: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(rotatorCommandProvider, _onCommand);
    final command = ref.watch(rotatorCommandProvider);
    final l10n = context.l10n;
    final s = ref.watch(rotatorProvider).value;
    final children = <Widget>[
      SimpleDeviceHeader(type: l10n.shellRotator, status: s),
    ];
    if (s == null || !s.isConnected) {
      children.add(
        SimpleNotConnected(EquipmentDeviceType.rotator, s?.connectionState),
      );
    } else {
      final sentTo =
          command.phase == DeviceCommandPhase.moving &&
              !(command.target?.isSync ?? true)
          ? command.target!.angleDeg
          : null;
      final sky = s.skyAngleDeg;
      final mech = s.mechanicalAngleDeg;
      final enabled = sky != null && !s.isMoving;
      final shown = _target ?? sky ?? 0;
      final scale = simpleRailScale(context);
      final sideways = PhoneLook.sidewaysOf(context);
      children.add(
        LayoutBuilder(
          // 180 pt, more with large text; never more than about half a narrow
          // window, so the reading keeps its room.
          builder: (context, box) {
            final dial = sideways
                // As high as the panel, beside a reading that is short.
                ? math.min(
                    simpleSideRoom(context) - AraSpace.s16,
                    math.min(210.0, box.maxWidth - 74 * scale),
                  )
                : math.min(180 * scale, box.maxWidth * 0.55);
            return Row(
              spacing: AraSpace.s12,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(l10n.deviceSkyAngle, style: AraText.caption),
                      // Shrinks in a narrow window rather than wrap.
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          sky == null ? '—' : simpleDegrees(sky),
                          maxLines: 1,
                          style: kSimpleReadingLarge,
                        ),
                      ),
                      // Moving is working: blinking green (DESIGN.md status rule).
                      StatusBlink(
                        on: s.isMoving,
                        child: Text(
                          s.isMoving
                              ? (sentTo != null
                                    ? l10n.deviceMovingTo(simpleDegrees(sentTo))
                                    : l10n.deviceMoving)
                              : '',
                          style: AraText.caption.copyWith(
                            color: AraColors.accentConnected,
                          ),
                        ),
                      ),
                      if (sky != null &&
                          mech != null &&
                          simpleDegrees(sky) != simpleDegrees(mech)) ...[
                        const SizedBox(height: AraSpace.s8),
                        Text(
                          l10n.deviceMechanicalAngle,
                          style: AraText.caption,
                        ),
                        Text(simpleDegrees(mech), style: kSimpleText),
                      ],
                    ],
                  ),
                ),
                FocusableActionDetector(
                  focusNode: _dialFocus,
                  onShowFocusHighlight: (v) => setState(() => _dialFocused = v),
                  // Up or right a degree up, as the screen reader's increase.
                  shortcuts: const {
                    SingleActivator(LogicalKeyboardKey.arrowUp): _DialStep(1),
                    SingleActivator(LogicalKeyboardKey.arrowRight): _DialStep(
                      1,
                    ),
                    SingleActivator(LogicalKeyboardKey.arrowDown): _DialStep(
                      -1,
                    ),
                    SingleActivator(LogicalKeyboardKey.arrowLeft): _DialStep(
                      -1,
                    ),
                  },
                  actions: {
                    _DialStep: CallbackAction<_DialStep>(
                      onInvoke: (i) => enabled ? _nudge(sky, i.dir) : null,
                    ),
                  },
                  child: Semantics(
                    slider: true,
                    label: l10n.deviceSkyAngle,
                    // The dial reads what is under its mark: the target once
                    // turned, else where the rotator is.
                    value: sky == null ? null : simpleDegrees(shown),
                    increasedValue: sky == null
                        ? null
                        : simpleDegrees(
                            _snap(_target ?? sky.roundToDouble(), 1),
                          ),
                    decreasedValue: sky == null
                        ? null
                        : simpleDegrees(
                            _snap(_target ?? sky.roundToDouble(), -1),
                          ),
                    enabled: enabled,
                    onIncrease: enabled ? () => _nudge(sky, 1) : null,
                    onDecrease: enabled ? () => _nudge(sky, -1) : null,
                    child: _Dial(
                      key: const Key('simple-rotator-dial'),
                      size: dial,
                      detent: math.pi / 180,
                      // The reading sits under the mark at the top.
                      angle: -shown * math.pi / 180,
                      painter: _AngleScalePainter(
                        MediaQuery.textScalerOf(context),
                      ),
                      focused: _dialFocused,
                      enabled: enabled,
                      // Clockwise brings lower numbers under the mark.
                      onDetent: (d) {
                        HapticFeedback.selectionClick();
                        _nudge(sky!, -d);
                      },
                      // The target waits for Rotate or Sync.
                      onRelease: () {},
                      // The system took the finger: the target drops.
                      onCancel: () => setState(() => _target = null),
                      // Sideways Turn and Stop are a button beside the dial.
                      centre: sideways
                          ? const _DialHub()
                          : _RotatorHub(
                              moving: s.isMoving,
                              label: s.isMoving
                                  ? l10n.deviceStopRotator
                                  : _target == null
                                  ? l10n.deviceRotate
                                  : l10n.deviceRotateTo(
                                      simpleDegrees(_target!),
                                    ),
                              onTap: s.isMoving
                                  ? _halt
                                  : enabled && _target != null
                                  ? _rotate
                                  : null,
                            ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );
      Widget? ask;
      if (command.phase == DeviceCommandPhase.asking &&
          command.by == this &&
          command.target != null) {
        final sync = command.target!.isSync;
        final cmd = ref.read(rotatorCommandProvider.notifier);
        ask = simpleWindowConfirm(
          question: sync
              ? l10n.devicePlanRunningSync
              : l10n.devicePlanRunningRotate,
          confirm: sync ? l10n.deviceSyncAnyway : l10n.deviceRotateAnyway,
          onCancel: cmd.cancel,
          onConfirm: cmd.confirm,
        );
      }
      final target = _target == null ? null : simpleDegrees(_target!);
      if (sideways) {
        // Reverse turns every later move round: not while a plan frames by it.
        final planQuiet = ref.watch(planOnRigProvider) == false;
        return _SideBody(
          key: const Key('simple-device-rotator'),
          groups: [
            PhoneSplit(
              leftFlex: 6,
              rightFlex: 5,
              left: [
                if (ask != null) _askCard(ask),
                PhoneGroup(
                  rows: [
                    PhoneCell(
                      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                      child: children.last,
                    ),
                  ],
                ),
              ],
              right: [
                PhoneGroup(
                  rows: [
                    ...sideLines([
                      SideSlide(
                        label: l10n.deviceTurnToLabel,
                        value: sky == null ? '—' : simpleDegrees(shown),
                        widest: '359°',
                        slider: AdaptiveSlider(
                          key: const Key('simple-rotator-target'),
                          max: 359,
                          divisions: 359,
                          value: (shown.roundToDouble() % 360).clamp(0, 359),
                          semanticFormatterCallback: simpleDegrees,
                          // Only the target: Turn moves it.
                          onChanged: enabled
                              ? (v) => setState(
                                  () => _target =
                                      _same(v, sky) ||
                                          _same(v, sky.roundToDouble())
                                      ? null
                                      : v.roundToDouble(),
                                )
                              : null,
                        ),
                      ),
                    ]),
                    PhoneCell(
                      padding: const EdgeInsets.all(AraSpace.s8),
                      child: Row(
                        spacing: AraSpace.s8,
                        children: [
                          Expanded(
                            child: SimpleWindowButton(
                              key: const Key('simple-rotator-sync'),
                              label: l10n.deviceSync,
                              spoken: target == null
                                  ? null
                                  : l10n.deviceSyncTo(target),
                              onTap: enabled && _target != null ? _sync : null,
                            ),
                          ),
                          Expanded(
                            child: s.isMoving
                                ? SimpleWindowButton(
                                    key: const Key('simple-rotator-hub'),
                                    label: l10n.deviceStop,
                                    spoken: l10n.deviceStopRotator,
                                    fill: AraColors.emergencyStop,
                                    onTap: _halt,
                                  )
                                : SimpleWindowButton(
                                    key: const Key('simple-rotator-hub'),
                                    label: l10n.deviceTurn,
                                    spoken: target == null
                                        ? l10n.deviceRotate
                                        : l10n.deviceRotateTo(target),
                                    fill: AraColors.selectionBg,
                                    onTap: enabled && _target != null
                                        ? _rotate
                                        : null,
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (s.capabilities?.canReverse ?? false)
                  PhoneGroup(
                    rows: sideLines([
                      simpleWindowRow(
                        l10n.deviceReverse,
                        id: 'Reverse',
                        _OnOff(
                          id: 'simple-rotator-reverse',
                          on: s.reverse,
                          group: l10n.deviceReverse,
                          enabled: !s.isMoving && planQuiet,
                          onChanged: _reverse,
                        ),
                      ),
                    ]),
                  ),
              ],
            ),
            if (widget.inSettings)
              ..._sideGroups(
                _versions(
                  context,
                  ref.watch(deviceDriverProvider('rotator')).value,
                ),
              ),
          ],
        );
      }
      if (ask != null) children.add(ask);
      children.addAll([
        const SizedBox(height: AraSpace.s12),
        SimpleWindowButton(
          key: const Key('simple-rotator-sync'),
          label: target == null ? l10n.deviceSync : l10n.deviceSyncTo(target),
          onTap: enabled && _target != null ? _sync : null,
        ),
      ]);
    }
    if (widget.inSettings) {
      children.addAll(
        _versions(context, ref.watch(deviceDriverProvider('rotator')).value),
      );
    }
    return PanelLines(
      key: const Key('simple-device-rotator'),
      lines: children,
    );
  }
}

/// A window's plain button: Sync under the rotator's dial, full width,
/// carrying the target ("Sync to 75°"; dimmed and taking no tap with no
/// target), the Dome's Park and Home, the Mount window's Check, Center and Sync.
class SimpleWindowButton extends StatelessWidget {
  const SimpleWindowButton({
    super.key,
    required this.label,
    required this.onTap,
    this.outlined = false,
    this.accent,
    this.fill,
    this.spoken,
  });

  final String label;
  final VoidCallback? onTap;

  /// The panel's main action (blue), or a stop (red); quiet without.
  final Color? fill;

  /// What a screen reader hears, where [label] is cut down to its verb.
  final String? spoken;

  /// The second of a pair (Delete beside Rebuild): a Hairline outline, no fill.
  final bool outlined;

  /// A fix for what needs attention (Rig setup): outline and label in this
  /// colour, no fill.
  final Color? accent;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onTap != null,
    label: spoken ?? label,
    excludeSemantics: true,
    child: Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: Material(
        color: outlined || accent != null
            ? Colors.transparent
            : fill ??
                  // On a sideways panel's card the tile's own grey is lost.
                  (PhoneLook.sidewaysOf(context)
                      ? AraColors.bgInput
                      : AraColors.tileFill),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
          side: switch (accent) {
            final c? => BorderSide(color: c),
            null when outlined => const BorderSide(color: AraColors.border),
            null => BorderSide.none,
          },
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(
              minHeight: PhoneLook.sidewaysOf(context) ? 44 : 48,
            ),
            padding: const EdgeInsets.symmetric(horizontal: AraSpace.s8),
            alignment: Alignment.center,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: kSimpleText.copyWith(
                fontWeight: FontWeight.w600,
                color: accent ?? AraColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A question a sideways panel must have answered, on a card of its own.
Widget _askCard(Widget question) => PhoneGroup(
  rows: [
    PhoneCell(padding: const EdgeInsets.fromLTRB(14, 8, 6, 0), child: question),
  ],
);

/// A dial's middle where its buttons stand beside it: nothing to press.
class _DialHub extends StatelessWidget {
  const _DialHub();

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: AraColors.bgPrimary,
        shape: BoxShape.circle,
      ),
      child: SizedBox.expand(),
    ),
  );
}

/// The rotator dial's middle, like the shutter: Start (a play triangle,
/// green with a target to go to, grey and taking no tap without one), which
/// turns into Stop (the red stop square) while the rotator turns.
class _RotatorHub extends StatelessWidget {
  const _RotatorHub({
    required this.moving,
    required this.label,
    required this.onTap,
    this.inkKey = const Key('simple-rotator-hub'),
  });

  final bool moving;
  final String label;
  final VoidCallback? onTap;

  /// The tap target's Key (the Dome window's dial has one too).
  final Key inkKey;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onTap != null,
    label: label,
    excludeSemantics: true,
    child: Material(
      color: AraColors.bgPrimary,
      shape: const CircleBorder(side: BorderSide(color: AraColors.border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: inkKey,
        onTap: onTap,
        child: Center(
          child: moving
              ? const SimpleStopSquare()
              : Icon(
                  Icons.play_arrow,
                  size: 40,
                  color: onTap == null
                      ? AraColors.textDisabled
                      : AraColors.accentConnected,
                ),
        ),
      ),
    ),
  );
}

/// The filter wheel's window: the filter in place, with its saved focus
/// offset once any slot has one (#1675), and a tap on a filter moves to it. A
/// manual wheel asks the user to swap it by hand and confirm. Names and labels
/// stay in the full UI.

class SimpleFilterWheelWindow extends ConsumerStatefulWidget {
  const SimpleFilterWheelWindow({super.key, this.inSettings = false});

  /// In Settings the window ends with the wheel's versions.
  final bool inSettings;

  @override
  ConsumerState<SimpleFilterWheelWindow> createState() =>
      _SimpleFilterWheelWindowState();
}

class _SimpleFilterWheelWindowState
    extends ConsumerState<SimpleFilterWheelWindow> {
  String _name(FilterSlot slot) =>
      slot.name.isEmpty ? context.l10n.deviceSlot(slot.position) : slot.name;

  /// A filter's segment: its position first, as the full UI's list shows
  /// it, so the slot is known before the tap.
  String _labelled(FilterSlot slot) => slot.name.isEmpty
      ? context.l10n.deviceSlot(slot.position)
      : context.l10n.deviceSlotFilter(slot.position, slot.name);

  /// A cell's own words: the letters astronomers use for the usual filters
  /// (Green G, Clear L), else the filter's name when it fits (four letters),
  /// else its slot number.
  String _cellLabel(FilterSlot slot) =>
      kFilterShortNames[slot.name.trim().toLowerCase()] ??
      (slot.name.isNotEmpty && slot.name.characters.length <= 4
          ? slot.name
          : '${slot.position}');

  @override
  Widget build(BuildContext context) {
    // The change itself is the shared device command's (ADR 0013); a refused
    // one says why in a pill.
    ref.listen(filterWheelCommandProvider, (prev, next) {
      if (next.outcomes == prev?.outcomes || next.by != this) return;
      final l10n = context.l10n;
      switch (next.refusal) {
        case DeviceCommandRefusal.busy:
          _sayBusy(ref, l10n);
        case DeviceCommandRefusal.failed:
          userNotifier(context, origin: SimpleStatusOrigin.filterWheel)(
            l10n.deviceCouldntChangeFilter,
            detail: failureReason(context.l10n, next.error!),
            error: true,
          );
        case DeviceCommandRefusal.didntMove:
          userNotifier(context, origin: SimpleStatusOrigin.filterWheel)(
            l10n.filterDropdownDidntMove,
            error: true,
          );
        case null:
          break;
      }
    });
    final command = ref.watch(filterWheelCommandProvider);
    final l10n = context.l10n;
    final w = ref.watch(filterWheelProvider).value;
    final sideways = PhoneLook.sidewaysOf(context);
    // Sideways a question stands over the wheel, which fills the panel.
    final questions = <Widget>[];
    final children = <Widget>[
      SimpleDeviceHeader(type: l10n.shellFilterWheel, status: w),
    ];
    if (w == null || !w.isConnected) {
      children.add(
        SimpleNotConnected(EquipmentDeviceType.filterWheel, w?.connectionState),
      );
    } else {
      final sentSlot = command.phase == DeviceCommandPhase.moving
          ? command.target
          : null;
      final sent = sentSlot == null
          ? null
          : w.slots.where((s) => s.position == sentSlot).firstOrNull;
      final moving = sent != null || w.isMoving;
      final pending = w.isAwaitingUser ? w.pending : null;
      // The filter in place until the wheel lands; the status line names the
      // target meanwhile.
      final shownSlot = w.current;
      final shownName = shownSlot == null ? '—' : _name(shownSlot);
      // Moving is working: blinking green (DESIGN.md status rule); a hand
      // swap waits in amber.
      final status = sent != null
          ? l10n.deviceMovingTo(_name(sent))
          : w.isMoving
          ? l10n.deviceMoving
          : pending != null
          ? l10n.deviceSwapIn(_name(pending))
          : '';
      final statusLine = StatusBlink(
        on: moving,
        child: Text(
          status,
          style: AraText.caption.copyWith(
            color: pending != null && !moving
                ? AraColors.accentBusy
                : AraColors.accentConnected,
          ),
        ),
      );
      final asked =
          command.phase == DeviceCommandPhase.asking && command.by == this;
      final cmd = ref.read(filterWheelCommandProvider.notifier);
      if (w.slots.isEmpty) {
        children.add(Text(l10n.deviceNoFilters, style: AraText.caption));
      } else {
        final large = w.slots.length > 8;
        final scale = simpleRailScale(context);
        // The saved offset of the filter in place, once any slot has one
        // (#1675): a caption under the slot line.
        final offset =
            !moving &&
                shownSlot != null &&
                w.slots.any((s) => s.focusOffset != 0)
            ? Text(
                l10n.deviceFocusOffset(simpleSigned(shownSlot.focusOffset)),
                key: const Key('simple-filterwheel-offset'),
                style: AraText.caption,
              )
            : null;
        FilterCellRing ringOf(int position) => sentSlot == position
            ? FilterCellRing.moving
            : asked && command.target == position
            ? FilterCellRing.asked
            : pending?.position == position
            ? FilterCellRing.swap
            : w.currentSlot == position && !moving
            ? FilterCellRing.here
            : FilterCellRing.none;
        children.add(
          LayoutBuilder(
            builder: (context, box) {
              // 180 pt (260 with more than 8 slots), more with large text;
              // the small wheel never more than about half a narrow window,
              // so the reading keeps its room.
              // Sideways as high as the panel, less its mark and the card.
              final room = simpleSideRoom(context) - AraSpace.s16;
              final size = sideways
                  ? math.min(
                      (large ? room - 12 * scale : room) * 0.94,
                      large
                          ? box.maxWidth
                          : math.min(210 * scale, box.maxWidth - 84 * scale),
                    )
                  : large
                  ? math.min(260 * scale, box.maxWidth)
                  : math.min(180 * scale, box.maxWidth * 0.55);
              final wheel = SimpleFilterWheel(
                slots: w.slots,
                size: size,
                large: large,
                // A manual wheel turns only once the hand swap is confirmed.
                pointAt: w.manual ? w.currentSlot : sentSlot ?? w.currentSlot,
                ringOf: ringOf,
                locked: moving || pending != null || asked,
                semanticLabel: _labelled,
                slotLabel: _cellLabel,
                onPick: (position) => cmd.request(position, by: this),
                hub: !large
                    ? null
                    // Scaled down as one block when the hub is small.
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(l10n.deviceFilter, style: AraText.caption),
                            Text(shownName, maxLines: 1, style: kSimpleReading),
                            if (shownSlot != null && shownSlot.name.isNotEmpty)
                              Text(
                                l10n
                                    .deviceSlot(shownSlot.position)
                                    .toLowerCase(),
                                style: AraText.caption,
                              ),
                            ?offset,
                          ],
                        ),
                      ),
              );
              if (large) {
                return Column(
                  spacing: AraSpace.s8,
                  children: [
                    wheel,
                    Center(child: statusLine),
                  ],
                );
              }
              return Row(
                spacing: AraSpace.s12,
                children: [
                  Expanded(
                    child: Column(
                      key: const Key('simple-filterwheel-reading'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(l10n.deviceFilter, style: AraText.caption),
                        // Shrinks in a narrow window rather than wrap.
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            shownName,
                            maxLines: 1,
                            style: kSimpleReadingLarge,
                          ),
                        ),
                        if (shownSlot != null && shownSlot.name.isNotEmpty)
                          Text(
                            l10n.deviceSlot(shownSlot.position),
                            style: AraText.caption,
                          ),
                        ?offset,
                        statusLine,
                      ],
                    ),
                  ),
                  wheel,
                ],
              );
            },
          ),
        );
      }
      if (asked) {
        (sideways ? questions : children).add(
          simpleWindowConfirm(
            question: l10n.devicePlanRunningChangeFilter,
            confirm: l10n.deviceChangeAnyway,
            onCancel: cmd.cancel,
            onConfirm: cmd.confirm,
          ),
        );
      }
      if (pending != null) {
        (sideways ? questions : children).add(
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: AraSpace.s8,
            children: [
              TextButton(
                onPressed: () => _run((n) => n.cancelManualSwap()),
                child: Text(l10n.deviceCancelSwap),
              ),
              TextButton(
                onPressed: () =>
                    _run((n) => n.reportInstalled(pending.position)),
                child: Text(l10n.deviceFilterIsIn(_name(pending))),
              ),
            ],
          ),
        );
      }
    }
    if (widget.inSettings) {
      children.addAll(
        _versions(
          context,
          ref.watch(deviceDriverProvider('filterwheel')).value,
        ),
      );
    }
    if (sideways) {
      return _SideBody(
        key: const Key('simple-device-filterwheel'),
        groups: [
          for (final q in questions) _askCard(q),
          PhoneGroup(
            rows: [
              for (final line
                  in children.skip(1).takeWhile((l) => l is! Divider))
                PhoneCell(
                  padding: const EdgeInsets.fromLTRB(14, 6, 10, 10),
                  child: line,
                ),
            ],
          ),
          ..._sideGroups(children.skip(1).skipWhile((l) => l is! Divider)),
        ],
      );
    }
    return PanelLines(
      key: const Key('simple-device-filterwheel'),
      lines: children,
    );
  }

  /// False when the wheel refused or dropped it (a pill says why).
  Future<bool> _run(Future<bool> Function(FilterWheelNotifier) action) async {
    final notify = userNotifier(
      context,
      origin: SimpleStatusOrigin.filterWheel,
    );
    final l10n = context.l10n;
    try {
      final performed = await action(ref.read(filterWheelProvider.notifier));
      if (!performed) _sayBusy(ref, l10n);
      return performed;
    } catch (e) {
      notify(
        l10n.deviceCouldntChangeFilter,
        detail: failureReason(l10n, e),
        error: true,
      );
      return false;
    }
  }
}

/// A switch port's level or reading as Simple Mode shows it: no ".0", at
/// most 2 places.
String _simpleLevel(double v) {
  final r = (v * 100).roundToDouble() / 100;
  return r == r.roundToDouble()
      ? r.toStringAsFixed(0)
      : r.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
}

/// A switch port's value as it is sent: on the device's step (#1680); without
/// one, whole numbers over a range of 10 or more, else to 0.01. The Switches
/// window and the Camera window's Dew heater (#1663) round with this one
/// function, so the two renderings of one port can't disagree.
double simpleSwitchRound(SwitchPort p, double v) =>
    snapToSwitchStep(p, v) ??
    (p.max - p.min >= 10
        ? (p.min + (v - p.min).roundToDouble()).clamp(p.min, p.max)
        : (v * 100).roundToDouble() / 100);

/// A slider port's level as a percent of its range ("50 %"); anything off
/// the bottom reads at least 1 % and anything short of the top at most 99 %,
/// so only the ends read 0 % and 100 %. The rig is still sent its own value.
String _switchPercent(SwitchPort p, double v) {
  final pct = v <= p.min
      ? 0
      : v >= p.max
      ? 100
      : ((v - p.min) * 100 / (p.max - p.min)).round().clamp(1, 99);
  return '$pct %';
}

/// A port the rig can't set, as Settings › Switches lists it: On / Off for an
/// on/off reading, else its value and the unit its name gives (#1683).
String simpleSwitchReading(AppLocalizations l10n, SwitchPort p) {
  if (p.isBoolean) return p.value >= 0.5 ? l10n.deviceOn : l10n.deviceOff;
  // The unit the full UI infers from the name; none when it recognises none.
  final unit = switchPortUnit(p);
  return unit.isEmpty
      ? _simpleLevel(p.value)
      : '${_simpleLevel(p.value)} $unit';
}

/// The port a Switches window write is on its way to, for the status pill
/// (#1668); null when none.
class SimpleSwitchSettingNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? port) => state = port;
}

final simpleSwitchSettingProvider =
    NotifierProvider<SimpleSwitchSettingNotifier, String?>(
      SimpleSwitchSettingNotifier.new,
    );

/// The switch devices' window (#1651): each connected device's ports by
/// name, as On / Off or a level slider. In Settings ([inSettings]) each device
/// also lists its readings (ports the rig can't set) under Sensors, and its
/// versions, like any device. The camera's cooling fan, which the rig runs
/// with the cooler, is left out.
class SimpleSwitchesWindow extends ConsumerStatefulWidget {
  const SimpleSwitchesWindow({super.key, this.inSettings = false});

  final bool inSettings;

  @override
  ConsumerState<SimpleSwitchesWindow> createState() =>
      _SimpleSwitchesWindowState();
}

class _SimpleSwitchesWindowState extends ConsumerState<SimpleSwitchesWindow> {
  /// The port written ("device-port") and the value asked, until the rig
  /// answers: the control shows it meanwhile.
  ({String port, double value})? _asked;

  /// A slider being dragged, and where.
  ({String port, double value})? _drag;

  /// Locked for longer than [_dimAfter]: the other ports dim. A rig that
  /// answers sooner never dims them, so a write doesn't flash the window.
  bool _dim = false;
  Timer? _dimTimer;
  static const _dimAfter = Duration(milliseconds: 300);

  /// Called whenever the lock may have changed (a write asked or answered,
  /// the notifier busy or free), never from build.
  void _relock() {
    if (!mounted) return;
    final locked = ref.read(switchActingProvider) || _asked != null;
    setState(() {
      if (!locked) {
        _dimTimer?.cancel();
        _dimTimer = null;
        _dim = false;
        return;
      }
      // A drag the lock cut short sends nothing: show the rig's value again.
      _drag = null;
      if (_dimTimer == null && !_dim) {
        _dimTimer = Timer(_dimAfter, () {
          _dimTimer = null;
          if (mounted) setState(() => _dim = true);
        });
      }
    });
  }

  /// A dew output whose mode port reads Auto: the controller sets it.
  static bool _autoRegulated(SwitchDevice d, SwitchPort p) =>
      isAutoRegulating(findModePort(p, d.ports));

  @override
  void dispose() {
    _dimTimer?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // The list has no live updates: read it fresh as the window opens.
    Future.microtask(() => ref.read(switchListProvider.notifier).refresh());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final async = ref.watch(switchListProvider);
    final acting = ref.watch(switchActingProvider);
    final fan = ref.watch(coolingFanProvider).value ?? CoolingFan.none;
    // Settings lists the versions and the sensors too, in its own columns.
    final phone = PhoneLook.of(context) && !widget.inSettings;
    final connected = [
      for (final d in async.value ?? const <SwitchDevice>[])
        if (d.isConnected) d,
    ];
    // Only what can be switched: a port the rig can't set is a reading,
    // listed under Sensors in Settings only (user, 2026-11-07).
    final devices = [
      for (final d in connected)
        (
          device: d,
          ports: [
            for (final p in d.ports)
              // A range of one value has nothing to set. A dew output its
              // controller regulates shows, as a readout, even when the
              // driver reports it read-only meanwhile.
              if (!isCoolingFanPort(d, p, fan) &&
                  (p.canWrite && p.max > p.min || _autoRegulated(d, p)))
                p,
          ],
          readings: [
            for (final p in d.ports)
              if (!p.canWrite &&
                  !isCoolingFanPort(d, p, fan) &&
                  !_autoRegulated(d, p))
                p,
          ],
        ),
    ].where((e) => widget.inSettings || e.ports.isNotEmpty).toList();
    final children = <Widget>[
      _WindowHeader(
        dot: StatusDot.of(switchChipLevel(async, acting: acting)),
        title: l10n.shellSwitches,
      ),
    ];
    final waiting = async.value?.any((d) => d.isWaiting) ?? false;
    if (waiting) {
      children.add(
        const SimpleNotConnected(
          EquipmentDeviceType.switchDevice,
          EquipmentConnectionState.waiting,
        ),
      );
    }
    if (devices.isEmpty && !(waiting && connected.isEmpty)) {
      children.add(
        Text(
          connected.isEmpty
              ? l10n.deviceNotConnected
              : l10n.deviceNothingToSwitch,
          style: AraText.caption,
        ),
      );
    }
    ref.listen(switchActingProvider, (_, _) => _relock());
    // The notifier drops a write while another is on its way: lock them all.
    final locked = acting || _asked != null;
    for (final (i, (:device, :ports, :readings)) in devices.indexed) {
      final name = device.name.isEmpty ? l10n.shellSwitches : device.name;
      if (phone) {
        children.add(
          PhoneGroup(
            key: Key('simple-switch-device-${device.deviceId}'),
            head: ports.isEmpty
                ? name
                : l10n.deviceSwitchPorts(name, ports.length),
            rows: PhoneLook.sidewaysOf(context)
                ? sideLines([for (final p in ports) _port(device, p, locked)])
                : [
                    for (final p in ports)
                      PhoneCell(child: _port(device, p, locked)),
                  ],
          ),
        );
        continue;
      }
      children.add(
        Column(
          key: Key('simple-switch-device-${device.deviceId}'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AraSpace.s4,
          children: [
            Padding(
              // A device after another one's tables gets more room above its
              // title than the tables have between them, so it reads as the
              // next device, not one more table.
              padding: EdgeInsets.only(
                top: i > 0 && widget.inSettings ? AraSpace.s24 : AraSpace.s12,
              ),
              child: Text(
                ports.isEmpty
                    ? name
                    : l10n.deviceSwitchPorts(name, ports.length),
                style: kSimpleText.copyWith(
                  color: AraColors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final p in ports) _port(device, p, locked),
            if (widget.inSettings && readings.isNotEmpty) ...[
              const Divider(height: AraSpace.s16),
              SimpleVersions(
                title: l10n.deviceSensors,
                rows: [
                  for (final p in readings)
                    (p.label, simpleSwitchReading(l10n, p)),
                ],
              ),
            ],
            if (widget.inSettings)
              ..._versions(
                context,
                ref
                    .watch(
                      deviceDriverProvider(
                        'switch/${Uri.encodeComponent(device.deviceId)}',
                      ),
                    )
                    .value,
              ),
          ],
        ),
      );
    }
    return PanelLines(
      key: const Key('simple-device-switches'),
      lines: children,
    );
  }

  Widget _port(SwitchDevice d, SwitchPort p, bool locked) {
    final l10n = context.l10n;
    final id = '${d.deviceId}-${p.id}';
    final asked = _asked?.port == id ? _asked!.value : null;
    // Locked past [_dimAfter], the other ports read locked; the asked one
    // stays bright.
    final dimmed = locked && _dim && asked == null;
    final Widget control;
    if (_autoRegulated(d, p)) {
      // The full UI's readout: fighting the regulation helps nobody.
      control = Text(
        l10n.deviceSetAutomatically,
        style: kSimpleText.copyWith(color: AraColors.textSecondary),
      );
    } else if (classifySwitchPort(p) == SwitchPortKind.mode) {
      // A few named states (a dew channel's Auto / Manual / Switch, a fan's
      // speeds) are segments, as the full UI's mode picker, not a level.
      final lo = p.min.round();
      final names = isDewModePort(p)
          ? [l10n.deviceAuto, l10n.deviceModeManual, l10n.deviceModeSwitch]
          : [for (var v = lo; v <= p.max.round(); v++) '$v'];
      final on = (asked ?? p.value).round();
      control = Semantics(
        label: p.label,
        container: true,
        child: Opacity(
          opacity: dimmed ? AraOpacity.locked : 1,
          child: SimpleSegments<int>(
            options: [
              for (final (i, name) in names.indexed)
                (lo + i, name, '${lo + i}'),
            ],
            selected: on,
            onPick: locked ? null : (v) => _write(d, p, v.toDouble()),
            keyPrefix: 'simple-switch-$id',
            expand: false,
          ),
        ),
      );
    } else if (p.isBoolean) {
      control = Semantics(
        label: p.label,
        container: true,
        child: Opacity(
          opacity: dimmed ? AraOpacity.locked : 1,
          child: _OnOff(
            id: 'simple-switch-$id',
            on: (asked ?? p.value) >= 0.5,
            enabled: !locked,
            onChanged: (on) => _write(d, p, on ? 1 : 0),
          ),
        ),
      );
    } else {
      final v = (_drag?.port == id ? _drag!.value : asked ?? p.value).clamp(
        p.min,
        p.max,
      );
      // The level after the slider, as the Flat panel window's brightness:
      // after the name it wrapped "Light Box · 60 %" onto two lines.
      final slider = AdaptiveSlider(
        key: Key('simple-switch-$id'),
        min: p.min,
        max: p.max,
        divisions: usableSwitchStep(p) == null
            ? null
            : switchSliderDivisions(p),
        value: v,
        semanticFormatterCallback: (x) =>
            _switchPercent(p, simpleSwitchRound(p, x)),
        // Locked: it takes nothing; once dimmed it fades as the segments do
        // and takes no touch or screen-reader action, so a fast answer doesn't
        // flash it.
        onChanged: (x) {
          if (!locked) setState(() => _drag = (port: id, value: x));
        },
        onChangeEnd: (x) {
          if (locked) return;
          setState(() => _drag = null);
          _write(d, p, x);
        },
      );
      if (PhoneLook.sidewaysOf(context)) {
        return Opacity(
          opacity: dimmed ? AraOpacity.locked : 1,
          child: IgnorePointer(
            ignoring: dimmed,
            child: SideSlide(
              label: p.label,
              value: _switchPercent(p, simpleSwitchRound(p, v)),
              widest: '100 %',
              valueKey: Key('simple-switch-$id-level'),
              slider: slider,
            ),
          ),
        );
      }
      control = SizedBox(
        width: kSimpleWindowControlWidth,
        child: Row(
          children: [
            Expanded(
              child: Opacity(
                opacity: dimmed ? AraOpacity.locked : 1,
                child: IgnorePointer(
                  ignoring: dimmed,
                  child: Semantics(label: p.label, child: slider),
                ),
              ),
            ),
            // The slider already reads its level to a screen reader.
            ExcludeSemantics(
              child: Opacity(
                opacity: dimmed ? AraOpacity.locked : 1,
                child: simpleSliderLevel(
                  context,
                  _switchPercent(p, simpleSwitchRound(p, v)),
                  key: Key('simple-switch-$id-level'),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return simpleWindowRow(
      p.label,
      control,
      id: 'switch-$id',
      // The readout has no name of its own: the row's label says it.
      labelInControl: !_autoRegulated(d, p),
    );
  }

  Future<void> _write(SwitchDevice d, SwitchPort p, double value) async {
    final v = simpleSwitchRound(p, value);
    final l10n = context.l10n;
    final notify = userNotifier(context, origin: SimpleStatusOrigin.switches);
    final setting = ref.read(simpleSwitchSettingProvider.notifier);
    setState(() => _asked = (port: '${d.deviceId}-${p.id}', value: v));
    _relock();
    // Two devices with a port of this name: the pill says which device.
    final shared = (ref.read(switchListProvider).value ?? const []).any(
      (o) =>
          o.deviceId != d.deviceId &&
          o.isConnected &&
          o.ports.any((q) => q.label == p.label),
    );
    setting.set(
      shared
          ? l10n.deviceSwitchPortOnDevice(
              p.label,
              d.name.isEmpty ? l10n.shellSwitches : d.name,
            )
          : p.label,
    );
    try {
      // Re-reads the list once the rig takes it.
      final performed = await ref
          .read(switchListProvider.notifier)
          .setValue(deviceId: d.deviceId, portId: p.id, value: v);
      if (!performed && mounted) _sayBusy(ref, l10n);
    } catch (e) {
      notify(
        l10n.deviceCouldntSetPort(p.label),
        detail: failureReason(l10n, e),
        error: true,
      );
    } finally {
      setting.set(null);
      if (mounted) {
        setState(() => _asked = null);
        _relock();
      }
    }
  }
}

/// The flat panel's window: the cover (Open / Closed), the light (On / Off)
/// and its brightness, with a drawing of the panel face beside them. Only
/// the parts the panel has show. Auto-brightness, auto-flats and the
/// safety policies stay in the full UI.
class SimpleFlatPanelWindow extends ConsumerStatefulWidget {
  const SimpleFlatPanelWindow({super.key, this.inSettings = false});

  /// In Settings the window ends with the panel's versions.
  final bool inSettings;

  @override
  ConsumerState<SimpleFlatPanelWindow> createState() =>
      _SimpleFlatPanelWindowState();
}

class _SimpleFlatPanelWindowState extends ConsumerState<SimpleFlatPanelWindow> {
  /// The light asked for, while its command is on its way, so the segment
  /// moves under the finger (the light has no moving state to poll).
  bool? _pendingLight;

  /// The brightness under the finger, then sent, until the command lands.
  int? _level;

  /// A command is on its way: a second ask says busy and leaves
  /// [_pendingLight] and [_level] to the first.
  bool _applying = false;

  /// A change asked for while a plan runs: the window asks first.
  ({bool? openCover, bool? lightOn, int? brightness})? _asking;

  /// The panel face's size beside the rows, at most.
  static const double _face = 140;

  /// The narrowest the rows go beside the face (both segments' words whole).
  static const double _rowsMin = 176;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(flatPanelProvider).value;
    final children = <Widget>[
      SimpleDeviceHeader(type: l10n.shellFlatPanel, status: s),
    ];
    if (s == null || !s.isConnected) {
      children.add(
        SimpleNotConnected(EquipmentDeviceType.flatPanel, s?.connectionState),
      );
    } else {
      // Listened to, so it's known by the time a control is used.
      ref.listen(planOnRigProvider, (_, _) {});
      final asking = _asking != null;
      void send({bool? openCover, bool? lightOn, int? brightness}) =>
          ref.read(planOnRigProvider) ?? true
          ? setState(
              () => _asking = (
                openCover: openCover,
                lightOn: lightOn,
                brightness: brightness,
              ),
            )
          : _apply(
              openCover: openCover,
              lightOn: lightOn,
              brightness: brightness,
            );
      final lightOn = _pendingLight ?? s.lightOn;
      final max = s.maxBrightness;
      final level = (_level ?? s.brightness).clamp(0, max);
      final sideways = PhoneLook.sidewaysOf(context);
      // Each row's label over its segments, a state beside the label (blinking
      // green Moving…, blue Warming up…) while the segments stay, locked, so
      // the window keeps its size.
      Widget row(String label, Widget? state, Widget control) => sideways
          ? SideRow(label: label, sub: state, control: control)
          : Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s4,
        children: [
          Row(
            spacing: AraSpace.s8,
            children: [
              Text(label, style: kSimpleText),
              if (state != null) Flexible(child: state),
            ],
          ),
          control,
        ],
      );
      final rows = <Widget>[
        if (s.hasCover)
          row(
            l10n.deviceCover,
            // Moving is working: blinking green (DESIGN.md status rule). The
            // cover is one motor, so neither segment takes a tap meanwhile.
            s.isMoving
                ? StatusBlink(
                    on: true,
                    child: Text(
                      l10n.deviceMoving,
                      overflow: TextOverflow.ellipsis,
                      style: kSimpleText.copyWith(
                        color: AraColors.accentConnected,
                      ),
                    ),
                  )
                : null,
            _OnOff(
              id: 'simple-flat-cover',
              ids: ('open', 'closed'),
              labels: (l10n.deviceOpen, l10n.deviceClosed),
              on: s.coverOpen,
              enabled: !asking && !s.isMoving,
              fill: true,
              onChanged: (open) => send(openCover: open),
            ),
          ),
        if (s.hasCalibrator)
          row(
            l10n.deviceLight,
            // Warming up is a change between two states: blue (status rule).
            s.lightWarming
                ? Text(
                    l10n.deviceWarmingUp,
                    overflow: TextOverflow.ellipsis,
                    style: kSimpleText.copyWith(color: AraColors.accentInfo),
                  )
                : null,
            _OnOff(
              id: 'simple-flat-light',
              on: lightOn,
              enabled: !asking && !_applying && !s.lightWarming,
              fill: true,
              onChanged: (on) => send(lightOn: on),
            ),
          ),
      ];
      // Says nothing the rows don't, so screen readers skip it.
      Widget drawn(double face) => ExcludeSemantics(
        child: _FlatPanelFace(
          key: const Key('simple-flat-face'),
          size: face,
          hasCover: s.hasCover,
          cover: s.isMoving ? 0.5 : (s.coverOpen ? 1 : 0),
          glow: !s.hasCalibrator || !lightOn
              ? 0
              : s.lightWarming
              ? 0.25
              : max == 0
              ? 1
              : 0.15 + 0.85 * level / max,
        ),
      );
      if (sideways) {
        children.add(
          LayoutBuilder(
            builder: (context, box) {
              final lines = PhoneLines(line: true, children: rows);
              // Beside the rows, as high as they are; gone at large text.
              return MediaQuery.textScalerOf(context).scale(1) > 1.3
                  ? lines
                  : Row(
                      spacing: AraSpace.s16,
                      children: [
                        Expanded(child: lines),
                        drawn(rows.length > 1 ? 76 : 40),
                      ],
                    );
            },
          ),
        );
      } else {
        children.add(
          LayoutBuilder(
            builder: (context, box) {
              // As big as the rows leave room for, up to 140 pt; under 96 pt
              // (a narrow window, large text) it gives way.
              final face = math.min(
                _face,
                box.maxWidth -
                    AraSpace.s12 -
                    MediaQuery.textScalerOf(context).scale(_rowsMin),
              );
              final column = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AraSpace.s8,
                children: rows,
              );
              return face < 96
                  ? column
                  : Row(
                      spacing: AraSpace.s12,
                      children: [
                        Expanded(child: column),
                        drawn(face),
                      ],
                    );
            },
          ),
        );
      }
      if (_asking != null) {
        final ask = _asking!;
        final (question, anyway) = GearMove.changeFlatPanel.words(l10n);
        children.insert(
          sideways ? 1 : children.length,
          simpleWindowConfirm(
            question: question,
            confirm: anyway,
            onCancel: () => setState(() {
              _asking = null;
              _level = null;
            }),
            onConfirm: () {
              setState(() => _asking = null);
              _apply(
                openCover: ask.openCover,
                lightOn: ask.lightOn,
                brightness: ask.brightness,
              );
            },
          ),
        );
      }
      if (s.hasCalibrator) {
        final slider = AdaptiveSlider(
          key: const Key('simple-flat-brightness'),
          value: level.toDouble(),
          // Slider needs max > min: held at 1 and disabled until the panel
          // reports its range.
          max: (max > 0 ? max : 1).toDouble(),
          semanticFormatterCallback: (v) =>
              max == 0 ? '—' : _percent(v.round(), max),
          onChanged: max == 0 || asking || _applying
              ? null
              : (v) => setState(() => _level = v.round()),
          // Sent on release only: each change is a blocking round trip to the
          // panel.
          onChangeEnd: max == 0 || asking || _applying
              ? null
              : (v) => send(brightness: v.round()),
        );
        final word = max == 0 ? '—' : _percent(level, max);
        children.addAll(
          sideways
              ? [
                  SideSlide(
                    label: l10n.deviceBrightness,
                    value: word,
                    widest: '100 %',
                    slider: slider,
                  ),
                ]
              : [
                  Text(l10n.deviceBrightness, style: kSimpleText),
                  Row(
                    children: [
                      Expanded(child: slider),
                      simpleSliderLevel(context, word),
                    ],
                  ),
                ],
        );
      }
    }
    if (widget.inSettings) {
      children.addAll(
        _versions(context, ref.watch(deviceDriverProvider('flatdevice')).value),
      );
    }
    if (PhoneLook.sidewaysOf(context)) {
      return _SideBody(
        key: const Key('simple-device-flat'),
        groups: _sideGroups(children),
      );
    }
    return PanelLines(
      key: const Key('simple-device-flat'),
      lines: children,
    );
  }

  /// A level as a percent of the panel's maximum ("50 %"); anything above
  /// 0 reads at least 1 %, so a lit panel never reads 0 %. The panel is still
  /// sent its own units.
  static String _percent(int level, int max) {
    assert(max > 0);
    return '${level == 0 ? 0 : math.max(1, (level * 100 / max).round())} %';
  }

  Future<void> _apply({bool? openCover, bool? lightOn, int? brightness}) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.flatPanel);
    final l10n = context.l10n;
    if (_applying) return _sayBusy(ref, l10n);
    _applying = true;
    // A level alone sets the light too: above 0 on, 0 off (as the daemon does).
    final light = lightOn ?? (brightness == null ? null : brightness > 0);
    setState(() {
      _pendingLight = light;
      if (brightness != null) _level = brightness;
    });
    try {
      final notifier = ref.read(flatPanelProvider.notifier);
      final performed = await notifier.apply(
        openCover: openCover,
        lightOn: lightOn,
        brightness: brightness,
      );
      if (!performed) {
        _sayBusy(ref, l10n);
      } else if (!notifier.lastApplyConfirmed) {
        notify(
          l10n.deviceFlatPanelUnconfirmed,
          detail: l10n.deviceFlatPanelUnconfirmedDetail,
          error: true,
        );
      }
    } catch (e) {
      notify(
        l10n.deviceCouldntChangeFlatPanel,
        detail: failureReason(l10n, e),
        error: true,
      );
    } finally {
      // The panel's own reading takes over again, landed or not.
      _applying = false;
      if (mounted) {
        setState(() {
          _pendingLight = null;
          _level = null;
        });
      }
    }
  }
}

/// The panel face as it sits on the scope: two lids that slide apart as the
/// cover opens ([cover] 0 closed to 1 open), over a face that lights up with
/// the brightness ([glow] 0 dark to 1 full).
class _FlatPanelFace extends StatelessWidget {
  const _FlatPanelFace({
    super.key,
    required this.size,
    required this.hasCover,
    required this.cover,
    required this.glow,
  });

  final double size;
  final bool hasCover;
  final double cover;
  final double glow;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: cover),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 600),
    curve: Curves.easeInOut,
    builder: (context, open, _) => CustomPaint(
      size: Size.square(size),
      painter: _FlatPanelFacePainter(
        open: hasCover ? open : 1,
        hasCover: hasCover,
        glow: glow,
      ),
    ),
  );
}

class _FlatPanelFacePainter extends CustomPainter {
  _FlatPanelFacePainter({
    required this.open,
    required this.hasCover,
    required this.glow,
  });

  final double open;
  final bool hasCover;
  final double glow;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final face = Rect.fromCircle(center: c, radius: r - 5);
    canvas.drawCircle(c, r - 5, Paint()..color = AraColors.flatPanelFace);
    if (glow > 0) {
      canvas.drawCircle(
        c,
        r - 5,
        Paint()
          ..shader = RadialGradient(
            colors: [
              AraColors.flatPanelLightCentre.withValues(alpha: glow),
              AraColors.flatPanelLightEdge.withValues(alpha: glow),
            ],
          ).createShader(face),
      );
    }
    if (hasCover && open < 1) {
      canvas.save();
      canvas.clipPath(Path()..addOval(face));
      final lid = Paint()..color = AraColors.flatPanelLid;
      final seam = Paint()
        ..color = AraColors.flatPanelSeam
        ..strokeWidth = 1;
      final shift = face.width / 2 * open;
      for (final (left, dir) in [(face.left, -1.0), (face.center.dx, 1.0)]) {
        final half = Rect.fromLTWH(
          left + dir * shift,
          face.top,
          face.width / 2,
          face.height,
        );
        canvas.drawRect(half, lid);
        // Ribs across each lid, so the two halves read as hinged panels.
        for (var x = half.left + 6; x < half.right; x += 6) {
          canvas.drawLine(Offset(x, half.top), Offset(x, half.bottom), seam);
        }
      }
      canvas.restore();
    }
    canvas.drawCircle(
      c,
      r - 3,
      Paint()
        ..color = AraColors.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5,
    );
  }

  @override
  bool shouldRepaint(_FlatPanelFacePainter old) =>
      old.open != open || old.hasCover != hasCover || old.glow != glow;
}

/// The weather station's window: its current readings as tiles, two across,
/// the moon after them, and how old the readings are. Read-only, so no pill
/// and no plan guard (#1662, mock `design/preview/simple-weather-mock.html`).
class SimpleWeatherWindow extends ConsumerStatefulWidget {
  const SimpleWeatherWindow({super.key, this.inSettings = false});

  /// In Settings the window ends with the station's versions.
  final bool inSettings;

  @override
  ConsumerState<SimpleWeatherWindow> createState() =>
      _SimpleWeatherWindowState();
}

class _SimpleWeatherWindowState extends ConsumerState<SimpleWeatherWindow> {
  /// The safety limits couldn't be read: the defaults mark nothing, so the
  /// window says so rather than look calm.
  bool _limitsUnknown = false;

  @override
  void initState() {
    super.initState();
    // The safety limits the tiles are checked against: they load themselves
    // (ADR 0015); one more load when they aren't in from the rig yet.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final api = ref.read(profileApiProvider);
      if (api == null) {
        setState(() => _limitsUnknown = true);
        return;
      }
      if (ref.read(safetyPoliciesProvider).canSave) return;
      final ok = await ref.read(safetyPoliciesProvider.notifier).load(api);
      if (!ok && mounted) setState(() => _limitsUnknown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(weatherProvider).value;
    final children = <Widget>[
      SimpleDeviceHeader(type: l10n.shellWeather, status: s),
    ];
    if (s?.connectionState == EquipmentConnectionState.error) {
      // A failed read shows no numbers, so old ones can't pass for live.
      children.add(
        Text(
          l10n.deviceSensorReadFailed,
          style: kSimpleText.copyWith(color: AraColors.errorText),
        ),
      );
    } else if (s == null || !s.isConnected) {
      children.add(
        SimpleNotConnected(EquipmentDeviceType.weather, s?.connectionState),
      );
    } else {
      children.add(_tiles(context, s));
      if (_limitsUnknown) {
        children.add(
          Text(
            l10n.deviceSafetyLimitsNotLoaded,
            style: kSimpleCaption.copyWith(
              color: AraColors.accentWarning,
            ),
          ),
        );
      }
      final at = s.capturedAt;
      if (at != null) {
        children.add(
          Padding(
            padding: PhoneLook.sidewaysOf(context)
                ? const EdgeInsets.symmetric(vertical: AraSpace.s8)
                : const EdgeInsets.only(top: AraSpace.s4),
            child: _WeatherAge(at),
          ),
        );
      }
    }
    if (widget.inSettings) {
      children.addAll(
        _versions(
          context,
          ref.watch(deviceDriverProvider('observingconditions')).value,
        ),
      );
    }
    if (PhoneLook.sidewaysOf(context)) {
      final now = s != null && s.isConnected;
      return _SideBody(
        key: const Key('simple-device-weather'),
        groups: [
          // The cells reach the card's edges.
          if (now)
            PhoneGroup(
              rows: [PhoneCell(padding: EdgeInsets.zero, child: children[1])],
            ),
          ..._sideGroups(children.skip(now ? 2 : 1)),
        ],
      );
    }
    return PanelLines(
      key: const Key('simple-device-weather'),
      lines: children,
    );
  }

  /// A reading as the tiles show it: whole numbers bare, otherwise one
  /// decimal, a real minus sign.
  static String _num(double v, {int decimals = 1}) =>
      (v == v.roundToDouble() && decimals == 1
              ? v.toStringAsFixed(0)
              : v.toStringAsFixed(decimals))
          .replaceFirst('-', '−');

  static bool _ok(double? v) => v != null && v.isFinite;

  /// A tile's icon from Material or Cupertino.
  static Widget Function(Color) _icon(IconData icon) =>
      (color) => Icon(icon, size: 22, color: color);

  /// Material's dew point mark reads as a second thermometer: a leaf with a
  /// drop instead (user, 2026-11-08).
  static Widget _dew(Color color) =>
      EquipmentGlyph.dewPoint(size: 22, color: color);

  Widget _tiles(BuildContext context, WeatherStatus s) {
    final l10n = context.l10n;
    // Not in from the rig: no limits, which mark nothing.
    final p = ref.watch(safetyPoliciesProvider).value;
    // Marked only when these limits act (the daemon's same checks, §35.1).
    final mark = p != null && p.weatherTriggersEnabled;
    final t = s.temperatureC, dew = s.dewPointC, hum = s.humidityPct;
    final speed = s.windSpeedMs, gust = s.windGustMs;
    final tiles = <_WeatherTile>[
      if (_ok(s.cloudCoverPct))
        _WeatherTile(
          'cloud',
          _icon(Icons.cloud_outlined),
          _num(s.cloudCoverPct!),
          '%',
          l10n.deviceCloudCover,
        ),
      if (_ok(s.skyQualityMagArcsec2))
        _WeatherTile(
          'sqm',
          _icon(Icons.auto_awesome_outlined),
          _num(s.skyQualityMagArcsec2!, decimals: 2),
          'mag/arcsec²',
          l10n.deviceSkyQuality,
          // Too long beside the number in a half tile: it goes under it.
          unitBeside: false,
        ),
      if (_ok(t))
        _WeatherTile(
          'temperature',
          _icon(Icons.thermostat),
          _num(t!),
          '°C',
          l10n.deviceTemperature,
        ),
      if (_ok(dew))
        _WeatherTile(
          'dew',
          _dew,
          _num(dew!),
          '°C',
          l10n.deviceDewPoint,
          past: mark && _ok(t) && t! - dew < p.minDewDeltaC
              ? l10n.deviceMargin('${_num(p.minDewDeltaC)} °C')
              : null,
        ),
      if (_ok(hum))
        _WeatherTile(
          'humidity',
          _icon(Icons.water_drop_outlined),
          _num(hum!),
          '%',
          l10n.deviceHumidity,
          past: mark && hum > p.maxHumidityPct
              ? l10n.deviceLimit('${p.maxHumidityPct} %')
              : null,
        ),
      // A number even when dry: "Nenhuma" didn't fit a narrow half tile.
      // Drizzle under 0.1 would read "0.0", a hair from dry's "0".
      if (_ok(s.rainRate))
        _WeatherTile(
          'rain',
          _icon(CupertinoIcons.cloud_rain),
          s.rainRate! > 0 && s.rainRate! < 0.1 ? '< 0.1' : _num(s.rainRate!),
          'mm/h',
          l10n.deviceRain,
        ),
    ];
    if (_ok(speed) || _ok(gust)) {
      // Checked as the daemon does: the worse of speed and gust, and nothing
      // when either reads NaN (its Math.Max gives NaN, which breaches nothing).
      final nan =
          (speed != null && !speed.isFinite) ||
          (gust != null && !gust.isFinite);
      bool over(double? ms) =>
          mark && !nan && _ok(ms) && ms! * 3.6 > p.maxWindKmh;
      final shown = _ok(speed) ? speed : gust;
      final gustOver = _ok(speed) && over(gust);
      final dir = s.windDirectionDeg;
      const points = ['n', 'ne', 'e', 'se', 's', 'sw', 'w', 'nw'];
      tiles.add(
        _WeatherTile(
          'wind',
          _icon(Icons.air),
          _num(shown! * 3.6),
          'km/h',
          l10n.deviceWind,
          details: [
            if (_ok(dir))
              (
                l10n.deviceCompass(points[(dir! / 45).round() % 8]),
                null,
                false,
              ),
            if (_ok(speed) && _ok(gust))
              (
                l10n.deviceGusts(_num(gust! * 3.6)),
                l10n.deviceGusts('${_num(gust * 3.6)} km/h'),
                gustOver,
              ),
          ],
          // A gust past the limit marks the tile and its gust, not the lower
          // sustained speed the number shows.
          past: mark && (over(shown) || gustOver)
              ? l10n.deviceLimit('${p.maxWindKmh} km/h')
              : null,
          numberPast: over(shown),
        ),
      );
    }
    // Computed, not read: how much moon washes out the sky tonight.
    final moon = moonPhase(clock.now().toUtc());
    final phase = moon.phaseName.split(' ');
    tiles.add(
      _WeatherTile(
        'moon',
        _icon(Icons.nightlight_outlined),
        '${(moon.illuminatedFraction * 100).round()}',
        '%',
        l10n.deviceMoon,
        details: [
          (
            l10n.deviceMoonPhase(
              phase[0] + phase[1][0].toUpperCase() + phase[1].substring(1),
            ),
            null,
            false,
          ),
        ],
      ),
    );
    if (PhoneLook.sidewaysOf(context)) return _sideTiles(context, tiles);
    final rows = <Widget>[
      for (var i = 0; i < tiles.length; i += 2)
        // An odd count's last tile spans the row, so no row has a hole.
        i + 1 < tiles.length
            ? Row(
                spacing: AraSpace.s8,
                children: [
                  Expanded(child: tiles[i]),
                  Expanded(child: tiles[i + 1]),
                ],
              )
            : tiles[i],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: rows,
    );
  }
}

/// The readings on a sideways phone: cells on one card, three across, fewer
/// where the words need the room.
Widget _sideTiles(BuildContext context, List<_WeatherTile> tiles) =>
    LayoutBuilder(
      builder: (context, box) {
        final least = MediaQuery.textScalerOf(context).scale(94);
        final across = (box.maxWidth / least).floor().clamp(1, 3);
        return Column(
          children: [
            for (var i = 0; i < tiles.length; i += across) ...[
              if (i > 0) const Divider(height: 1, color: AraColors.border),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = i; j < i + across; j++) ...[
                      if (j > i)
                        const VerticalDivider(
                          width: 1,
                          color: AraColors.border,
                        ),
                      Expanded(
                        child: j < tiles.length
                            ? tiles[j]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );

/// How old the readings are, redrawn once a second on its own so the tiles
/// don't rebuild with it; amber past a minute.
class _WeatherAge extends StatefulWidget {
  const _WeatherAge(this.capturedAt);

  final DateTime capturedAt;

  @override
  State<_WeatherAge> createState() => _WeatherAgeState();
}

class _WeatherAgeState extends State<_WeatherAge> {
  /// Older readings than this read amber: the daemon reads every 2 s and Ara
  /// asks every 15 s, so a live station never gets near it.
  static const Duration _stale = Duration(seconds: 60);

  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  /// "8 s", "4 min", "2 h".
  static String _age(Duration d) {
    final s = math.max(0, d.inSeconds);
    if (s < 60) return '$s s';
    if (s < 3600) return '${s ~/ 60} min';
    return '${s ~/ 3600} h';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final age = clock.now().toUtc().difference(widget.capturedAt);
    final stale = age > _stale;
    return Text(
      stale
          ? l10n.deviceLastReadingAgo(_age(age))
          : l10n.deviceUpdatedAgo(_age(age)),
      key: const Key('simple-weather-age'),
      style: kSimpleCaption.copyWith(
        color: stale ? AraColors.accentWarning : null,
      ),
    );
  }
}

/// One reading: the number big with its unit, its name and details under it,
/// and on a line of its own the limit it is past (so the caption can't cut
/// off why the tile is amber).
class _WeatherTile extends StatelessWidget {
  const _WeatherTile(
    this.id,
    this.icon,
    this.value,
    this.unit,
    this.label, {
    this.unitBeside = true,
    this.details = const [],
    this.past,
    bool? numberPast,
  }) : numberPast = numberPast ?? past != null;

  final String id;

  /// In front of the value, as large as its number, in the colour given.
  final Widget Function(Color color) icon;
  final String value;
  final String unit;
  final String label;

  /// The unit beside the number; else after the name (too long for a half
  /// tile beside the number: mag/arcsec²).
  final bool unitBeside;

  /// After the name: what it shows, what a screen reader hears (null: the
  /// same), and whether it is the part past the limit.
  final List<(String, String?, bool)> details;

  /// The limit it is past ("limit 85 %"), or null.
  final String? past;

  /// The number itself is past the limit (not only a detail, as a gust).
  final bool numberPast;

  @override
  Widget build(BuildContext context) {
    final warn = past != null;
    final caption = kSimpleCaption;
    final amber = caption.copyWith(color: AraColors.accentWarning);
    // A detail past the limit is all the caption shows after the name, so its
    // one line under a warning can't cut it off (screen readers hear them all).
    final shownDetails = details.any((d) => d.$3)
        ? details.where((d) => d.$3)
        : details;
    final parts = [
      TextSpan(text: label),
      for (final (shown, _, over) in shownDetails)
        TextSpan(text: shown, style: over ? amber : null),
    ];
    return Semantics(
      key: Key('simple-weather-$id'),
      container: true,
      // The value next to the name, then its details, then why it's amber.
      label: [
        '$label $value${unit.isEmpty ? '' : ' $unit'}',
        for (final (shown, spoken, _) in details) spoken ?? shown,
        if (warn) '${context.l10n.devicePastLimit} ($past)',
      ].join(', '),
      excludeSemantics: true,
      child: PhoneLook.sidewaysOf(context)
          ? _cell(parts, amber)
          : Container(
        // One height for every tile: the number and two lines under it.
        height: MediaQuery.textScalerOf(context).scale(80),
        padding: const EdgeInsets.symmetric(
          horizontal: AraSpace.s12,
          vertical: AraSpace.s8,
        ),
        decoration: BoxDecoration(
          color: AraColors.tileFill,
          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
          border: warn
              ? Border.all(color: AraColors.accentWarning, width: 1.5)
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              spacing: AraSpace.s4,
              children: [
                icon(warn ? AraColors.accentWarning : AraColors.textSecondary),
                Flexible(
                  child: Text.rich(
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    TextSpan(
                      children: [
                        TextSpan(text: value),
                        if (unitBeside && unit.isNotEmpty)
                          TextSpan(
                            text: ' $unit',
                            style: kSimpleUnit,
                          ),
                      ],
                    ),
                    style: kSimpleReading.copyWith(
                      height: 1.2,
                      color: numberPast ? AraColors.accentWarning : null,
                    ),
                  ),
                ),
              ],
            ),
            Text.rich(
              TextSpan(
                children: [
                  for (final (i, part) in parts.indexed) ...[
                    if (i > 0) const TextSpan(text: ' · '),
                    part,
                  ],
                  // On its own line: after the name it broke at its slash.
                  if (!unitBeside && unit.isNotEmpty) TextSpan(text: '\n$unit'),
                ],
              ),
              maxLines: warn ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: caption,
            ),
            if (warn)
              Text(
                past!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: amber,
              ),
          ],
        ),
      ),
    );
  }

  /// Three to a row sideways: the number over its name, as high as it needs.
  Widget _cell(List<TextSpan> parts, TextStyle amber) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            unitBeside && unit.isNotEmpty ? '$value $unit' : value,
            maxLines: 1,
            style: kPhoneText.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: numberPast ? AraColors.accentWarning : null,
            ),
          ),
        ),
        Text.rich(
          TextSpan(
            children: [
              for (final (i, part) in parts.indexed) ...[
                if (i > 0) const TextSpan(text: ' · '),
                part,
              ],
              if (!unitBeside && unit.isNotEmpty)
                TextSpan(text: '\n$unit'), // l10n-ok
            ],
          ),
          style: kSimpleCaption,
        ),
        if (past != null) Text(past!, style: amber),
      ],
    ),
  );
}

/// The weather readings past the rig's safety limits ([weatherBreaches]), in
/// words.
List<String> simpleWeatherBreaches(
  AppLocalizations l10n,
  WeatherStatus w,
  SafetyPolicies p,
) => [for (final b in weatherBreaches(w, p)) simpleWeatherBreachText(l10n, b)];

/// One breach in words: "Wind 41 km/h, over the 36 km/h limit".
String simpleWeatherBreachText(
  AppLocalizations l10n,
  ({WeatherBreach kind, double value, double limit}) b,
) {
  String n(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
  return switch (b.kind) {
    WeatherBreach.wind => l10n.deviceWindOverLimit(b.value.toStringAsFixed(0), b.limit.round()),
    WeatherBreach.humidity => l10n.deviceHumidityOverLimit(b.value.toStringAsFixed(0), b.limit.round()),
    WeatherBreach.dewMargin => l10n.deviceDewUnderMargin(n(b.value), n(b.limit)),
  };
}

/// A local time of day as the windows and pills show it: 24 h, "02:14".
String simpleClockTime(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// A dome move that would disturb a running plan, so it asks first.
enum _DomeMove { open, close, park, home, turn }

/// A dome move Simple Mode asked for, and a turn's target.
typedef SimpleDomeAsk = ({SimpleDomeAskKind kind, int? target});

enum SimpleDomeAskKind { park, home, turn, open, close }

/// A dome move Simple Mode asked for, until the dome is done: the Dome
/// window's moving line and the status pill say what was asked ("Parking…",
/// "Turning to 245°…") from the tap, as Mount's Park does. A fast dome, or
/// one already there, moves between two reads and would show nothing
/// otherwise. Null when none is under way.
class SimpleDomeAskNotifier extends Notifier<SimpleDomeAsk?> {
  /// The dome was seen moving since the ask: still again means done.
  bool _moved = false;

  /// Nothing moved this long after the ask: it was already there.
  Timer? _still;

  @override
  SimpleDomeAsk? build() {
    ref.onDispose(() => _still?.cancel());
    ref.listen(domeProvider.select((s) => s.value), (_, d) {
      if (state == null) return;
      if (d == null || !d.isConnected || d.runtimeState == 'error') {
        return clear();
      }
      if (d.isBusy) {
        _moved = true;
        _still?.cancel();
        _still = null;
      } else if (_moved) {
        clear();
      }
    });
    return null;
  }

  void ask(SimpleDomeAsk a) {
    state = a;
    _moved = false;
    _still?.cancel();
    _still = Timer(const Duration(seconds: 3), () {
      if (!_moved) clear();
    });
  }

  void clear() {
    _still?.cancel();
    _still = null;
    state = null;
  }
}

final simpleDomeAskProvider =
    NotifierProvider<SimpleDomeAskNotifier, SimpleDomeAsk?>(
      SimpleDomeAskNotifier.new,
    );

/// What a dome ask reads while under way, and whether it is a change between
/// two states (the shutter: blue) rather than working (a move: green).
(String, bool) simpleDomeAskLabel(AppLocalizations l10n, SimpleDomeAsk a) =>
    switch (a.kind) {
      SimpleDomeAskKind.park => (l10n.deviceParking, false),
      SimpleDomeAskKind.home => (l10n.deviceFindingHome, false),
      SimpleDomeAskKind.turn => (l10n.deviceTurningTo('${a.target}°'), false),
      SimpleDomeAskKind.open => (l10n.deviceOpening, true),
      SimpleDomeAskKind.close => (l10n.deviceClosing, true),
    };

/// The dome's window: the azimuth with its compass point (and a turn's
/// target), then side by side the dome as it looks from the front, its two
/// pairs of shells fanning open and shut over about as long as this dome's
/// shutter takes, and a dial from above to turn it (drag to a target, play
/// in its middle; Stop while it moves). Then Follows the mount On / Off for
/// a dome that turns (#1689), the shutter as Open / Closed, Park and Home.
/// Only what the dome says it can do shows. Sync, set park and the follow
/// geometry stay in the full UI (#1662, mock
/// `design/preview/simple-dome-safety-mock.html` v12, the Baader AllSky
/// clamshell from the user's photos).
class SimpleDomeWindow extends ConsumerStatefulWidget {
  const SimpleDomeWindow({super.key, this.inSettings = false});

  /// In Settings the window ends with the dome's versions.
  final bool inSettings;

  @override
  ConsumerState<SimpleDomeWindow> createState() => _SimpleDomeWindowState();
}

class _SimpleDomeWindowState extends ConsumerState<SimpleDomeWindow> {
  /// A move asked for while a plan runs: the window asks first.
  _DomeMove? _asking;

  /// The dial's target, waiting for its play; whole degrees.
  int? _target;

  /// The target a Turn asked about while a plan runs.
  int? _askingTarget;

  /// The drawing and the dial, each at most.
  static const double _art = 150;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(domeProvider).value;
    final children = <Widget>[
      SimpleDeviceHeader(type: l10n.shellDome, status: s),
    ];
    if (s?.connectionState == EquipmentConnectionState.error) {
      children.add(
        Text(
          l10n.deviceDomeReadFailed,
          style: kSimpleText.copyWith(color: AraColors.errorText),
        ),
      );
    } else if (s == null || !s.isConnected) {
      children.add(
        SimpleNotConnected(EquipmentDeviceType.dome, s?.connectionState),
      );
    } else {
      // Listened to, so it's known by the time a control is used.
      ref.listen(planOnRigProvider, (_, _) {});
      bool planRunning() => ref.read(planOnRigProvider) ?? true;
      final shutter = ref.watch(domeShutterProvider);
      final caps = s.capabilities;
      final locked = _asking != null || s.isBusy;
      void send(_DomeMove move) =>
          planRunning() ? setState(() => _asking = move) : _run(move);
      final turning = s.runtimeState == 'slewing';
      // Turning is working: blinking green; the shutter on its way between
      // open and closed is a change: blue (DESIGN.md status rule). Which way
      // it goes is Ara's, from the shutter's state before it moved.
      // The line keeps its room while still, so the window keeps its size
      // as the dome starts and stops (user, 2026-11-08).
      final ask = ref.watch(simpleDomeAskProvider);
      final asked = ask == null ? null : simpleDomeAskLabel(l10n, ask);
      final Widget moving = s.runtimeState == 'error'
          // The daemon reads the shutter as faulted: in the moving line's
          // place, so the window keeps its size.
          ? Text(
              l10n.deviceShutterFault,
              style: kSimpleText.copyWith(color: AraColors.errorText),
            )
          : asked != null
          ? (asked.$2
                ? Text(
                    asked.$1,
                    style: kSimpleText.copyWith(color: AraColors.accentInfo),
                  )
                : StatusBlink(
                    on: true,
                    child: Text(
                      asked.$1,
                      style: kSimpleText.copyWith(
                        color: AraColors.accentConnected,
                      ),
                    ),
                  ))
          : !s.isBusy
          ? Visibility(
              visible: false,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: Text(l10n.deviceShutterMoving, style: kSimpleText),
            )
          : turning
          ? StatusBlink(
              on: true,
              child: Text(
                // The follower is turning it (#1689): not a move the user asked for.
                s.following ? l10n.deviceFollowingMount : l10n.deviceMoving,
                style: kSimpleText.copyWith(color: AraColors.accentConnected),
              ),
            )
          : Text(switch (shutter?.opening) {
              true => l10n.deviceOpening,
              false => l10n.deviceClosing,
              null => l10n.deviceShutterMoving,
            }, style: kSimpleText.copyWith(color: AraColors.accentInfo));
      final sideways = PhoneLook.sidewaysOf(context);
      final where = s.parked
          ? l10n.deviceParked
          : s.atHome
          ? l10n.deviceAtHome
          : null;
      final az = s.azimuthDeg;
      // A dome that turns and reports where; a roll-off roof has no azimuth.
      final rotates = (caps?.canSetAzimuth ?? false) && az != null;
      Widget dialOf(double size) => _DomeDial(
        key: const Key('simple-dome-dial'),
        size: size,
        azimuth: az!,
        target: _target,
        enabled: !locked,
        onTarget: (t) => setState(() => _target = t),
        hub: _RotatorHub(
          inkKey: const Key('simple-dome-hub'),
          moving: s.isBusy,
          label: s.isBusy
              ? l10n.deviceStopDome
              : _target == null
              ? l10n.deviceTurn
              : l10n.deviceTurnTo('${_target!}°'),
          // Stop never locks and never asks.
          onTap: s.isBusy
              ? _stop
              : !locked && _target != null
              ? () => planRunning()
                    ? setState(() {
                        _asking = _DomeMove.turn;
                        _askingTarget = _target;
                      })
                    : _turn(_target!)
              : null,
        ),
      );
      if (sideways) {
        return _sideways(
          context,
          s,
          moving: moving,
          where: where,
          dialOf: rotates ? dialOf : null,
          locked: locked,
          send: send,
        );
      }
      if (rotates) {
        children.add(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AraSpace.s4,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: AraSpace.s4,
                children: [
                  Text(
                    simpleDegrees(az),
                    style: kSimpleText.copyWith(
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      _compass(l10n, az),
                      style: kSimpleText.copyWith(
                        color: AraColors.textSecondary,
                      ),
                    ),
                  ),
                  if (_target != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '→ ${_target!}°',
                        key: const Key('simple-dome-target'),
                        style: kSimpleText.copyWith(
                          color: AraColors.accentConnected,
                        ),
                      ),
                    ),
                ],
              ),
              Text(
                where == null
                    ? l10n.deviceAzimuth
                    : '${l10n.deviceAzimuth} · $where',
                style: kSimpleCaption,
              ),
              moving,
            ],
          ),
        );
      } else {
        if (where != null) children.add(Text(where, style: AraText.caption));
        children.add(moving);
      }
      final face = _face(s);
      children.add(
        LayoutBuilder(
          builder: (context, box) {
            if (!rotates) {
              return Align(
                alignment: Alignment.centerLeft,
                child: SizedBox.square(
                  dimension: math.min(_art, box.maxWidth),
                  child: face,
                ),
              );
            }
            // Side by side, each up to 150 pt; too narrow for both (under
            // 96 pt each), the dial alone: it is the control.
            final each = math.min(_art, (box.maxWidth - AraSpace.s12) / 2);
            final dial = dialOf(
              each < 96 ? math.min(_art, box.maxWidth) : each,
            );
            if (each < 96) return Center(child: dial);
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              // The dial, the control, on the left; the drawing on the right
              // (user, 2026-11-08).
              children: [
                dial,
                SizedBox.square(dimension: each, child: face),
              ],
            );
          },
        ),
      );
      // Only a dome that can turn to an azimuth can follow the mount (#1689).
      if (caps?.canSetAzimuth ?? false) {
        children.add(const SizedBox(height: AraSpace.s12));
        children.add(
          simpleWindowRow(
            l10n.deviceFollowsMount,
            _OnOff(
              id: 'simple-dome-follow',
              on: s.following,
              group: l10n.deviceFollowsMount,
              onChanged: _follow,
            ),
            id: 'dome-follow',
            labelInControl: true,
          ),
        );
      }
      if (caps?.canSetShutter ?? false) {
        children.add(
          // Clear of the drawing's plinth (user, 2026-11-08).
          const SizedBox(height: AraSpace.s12),
        );
        children.add(
          simpleWindowRow(
            l10n.deviceShutter,
            _OnOff(
              id: 'simple-dome-shutter',
              ids: ('open', 'closed'),
              labels: (l10n.deviceOpen, l10n.deviceClosed),
              on: s.shutterOpen,
              // Faulted: neither reads as selected, so either clears it.
              known: s.runtimeState != 'error',
              enabled: !locked,
              onChanged: (open) =>
                  send(open ? _DomeMove.open : _DomeMove.close),
            ),
            id: 'dome-shutter',
          ),
        );
      }
      final buttons = [
        if (caps?.canPark ?? false)
          Expanded(
            child: SimpleWindowButton(
              key: const Key('simple-dome-park'),
              label: l10n.devicePark,
              onTap: locked ? null : () => send(_DomeMove.park),
            ),
          ),
        if (caps?.canFindHome ?? false)
          Expanded(
            child: SimpleWindowButton(
              key: const Key('simple-dome-home'),
              label: l10n.deviceHome,
              onTap: locked ? null : () => send(_DomeMove.home),
            ),
          ),
      ];
      if (buttons.isNotEmpty) {
        children.add(
          Padding(
            padding: const EdgeInsets.only(top: AraSpace.s4),
            child: Row(spacing: AraSpace.s8, children: buttons),
          ),
        );
      }
      // Without the dial's middle, Stop is a tile, dimmed while still so the
      // window keeps its size.
      if (!rotates) {
        children.add(
          SimpleWindowButton(
            key: const Key('simple-dome-stop'),
            label: l10n.deviceStop,
            onTap: s.isBusy ? _stop : null,
          ),
        );
      }
      if (_ask(context) case final question?) children.add(question);
    }
    if (widget.inSettings) {
      children.addAll(
        _versions(context, ref.watch(deviceDriverProvider('dome')).value),
      );
    }
    return PanelLines(key: const Key('simple-device-dome'), lines: children);
  }

  static String _compass(AppLocalizations l10n, double az) {
    const points = ['n', 'ne', 'e', 'se', 's', 'sw', 'w', 'nw'];
    return l10n.deviceCompass(points[(az / 45).round() % 8]);
  }

  Widget _face(DomeStatus s) => _DomeFront(
    key: const Key('simple-dome-front'),
    open: s.shutterOpen,
    move: s.runtimeState == 'shutter_moving'
        ? ref.watch(domeShutterProvider)
        : null,
  );

  /// The window on a sideways phone: the azimuth, the dial and its target on
  /// the left; the shutter, following and the buttons on the right. [dialOf]
  /// is null for a roof that does not turn.
  Widget _sideways(
    BuildContext context,
    DomeStatus s, {
    required Widget moving,
    required String? where,
    required Widget Function(double size)? dialOf,
    required bool locked,
    required void Function(_DomeMove) send,
  }) {
    final l10n = context.l10n;
    final caps = s.capabilities;
    final scale = simpleRailScale(context);
    final room = simpleSideRoom(context);
    final az = s.azimuthDeg;
    final shown = _target ?? (az ?? 0).round() % 360;
    final buttons = [
      if (caps?.canPark ?? false)
        Expanded(
          child: SimpleWindowButton(
            key: const Key('simple-dome-park'),
            label: l10n.devicePark,
            onTap: locked ? null : () => send(_DomeMove.park),
          ),
        ),
      if (caps?.canFindHome ?? false)
        Expanded(
          child: SimpleWindowButton(
            key: const Key('simple-dome-home'),
            label: l10n.deviceHome,
            onTap: locked ? null : () => send(_DomeMove.home),
          ),
        ),
      // Without the dial's middle, Stop stands with them, dimmed while still.
      if (dialOf == null)
        Expanded(
          child: SimpleWindowButton(
            key: const Key('simple-dome-stop'),
            label: l10n.deviceStop,
            onTap: s.isBusy ? _stop : null,
          ),
        ),
    ];
    final lines = [
      if (caps?.canSetShutter ?? false)
        simpleWindowRow(
          l10n.deviceShutter,
          _OnOff(
            id: 'simple-dome-shutter',
            ids: ('open', 'closed'),
            labels: (l10n.deviceOpen, l10n.deviceClosed),
            on: s.shutterOpen,
            group: l10n.deviceShutter,
            // Faulted: neither reads as selected, so either clears it.
            known: s.runtimeState != 'error',
            enabled: !locked,
            onChanged: (open) => send(open ? _DomeMove.open : _DomeMove.close),
          ),
          id: 'dome-shutter',
        ),
      // Only a dome that can turn to an azimuth can follow the mount (#1689).
      if (caps?.canSetAzimuth ?? false)
        simpleWindowRow(
          l10n.deviceFollowMount,
          _OnOff(
            id: 'simple-dome-follow',
            on: s.following,
            group: l10n.deviceFollowsMount,
            onChanged: _follow,
          ),
          id: 'dome-follow',
          labelInControl: true,
        ),
    ];
    // What the rows and the buttons leave of the panel's height.
    final rows = lines.length + (s.runtimeState == 'error' ? 1 : 0);
    final art = (room - 44 * rows - 62 - AraSpace.s8 - AraSpace.s16).clamp(
      44.0,
      96.0,
    );
    final reading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (dialOf != null && az != null) ...[
          Text(
            '${l10n.deviceAzimuth} · ${_compass(l10n, az)}',
            style: AraText.caption,
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              simpleDegrees(az),
              maxLines: 1,
              style: kSimpleReadingLarge,
            ),
          ),
        ],
        if (_target != null)
          Text(
            '→ ${_target!}°',
            key: const Key('simple-dome-target'),
            style: kPhoneText.copyWith(color: AraColors.accentConnected),
          ),
        if (where != null)
          WholeWords(child: Text(where, style: AraText.caption)),
        if (s.isBusy ||
            s.runtimeState == 'error' ||
            ref.watch(simpleDomeAskProvider) != null)
          WholeWords(child: moving),
      ],
    );
    return _SideBody(
      key: const Key('simple-device-dome'),
      groups: [
        PhoneSplit(
          leftFlex: 11,
          rightFlex: 10,
          left: [
            if (_ask(context) case final ask?) _askCard(ask),
            PhoneGroup(
              rows: [
                PhoneCell(
                  padding: const EdgeInsets.all(AraSpace.s8),
                  child: LayoutBuilder(
                    builder: (context, box) => Row(
                      spacing: AraSpace.s8,
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: reading,
                          ),
                        ),
                        if (dialOf == null)
                          SizedBox.square(
                            dimension: math.min(150, box.maxWidth / 2),
                            child: _face(s),
                          )
                        else
                          dialOf(
                            math.min(
                              (room - 45 - AraSpace.s16).clamp(120.0, 190.0),
                              box.maxWidth - 84 * scale,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                // Only the target, as a drag round the dial: its middle turns
                // the dome.
                if (dialOf != null)
                  ...sideLines([
                    SideSlide(
                      label: l10n.deviceTurnToLabel,
                      value: '$shown°',
                      widest: '359°',
                      slider: AdaptiveSlider(
                        key: const Key('simple-dome-target-slider'),
                        max: 359,
                        divisions: 359,
                        value: shown.toDouble(),
                        semanticFormatterCallback: (v) => '${v.round()}°',
                        onChanged: locked
                            ? null
                            : (v) => setState(() => _target = v.round()),
                      ),
                    ),
                  ]),
              ],
            ),
          ],
          right: [
            PhoneGroup(
              rows: [
                ...sideLines(lines),
                if (dialOf != null)
                  PhoneCell(
                    padding: const EdgeInsets.all(AraSpace.s8),
                    child: Center(
                      heightFactor: 1,
                      child: SizedBox.square(dimension: art, child: _face(s)),
                    ),
                  ),
              ],
            ),
            if (buttons.isNotEmpty)
              PhoneGroup(
                rows: [
                  PhoneCell(
                    padding: const EdgeInsets.all(AraSpace.s8),
                    child: Row(spacing: AraSpace.s8, children: buttons),
                  ),
                  if (dialOf != null)
                    _StopBelow(
                      key: const Key('simple-dome-stop-below'),
                      onStop: s.isBusy ? _stop : null,
                    ),
                ],
              ),
          ],
        ),
        if (widget.inSettings)
          ..._sideGroups(
            _versions(context, ref.watch(deviceDriverProvider('dome')).value),
          ),
      ],
    );
  }

  /// The question a move asks while a plan runs; null without one.
  Widget? _ask(BuildContext context) {
    final move = _asking;
    if (move == null) return null;
    final target = _askingTarget;
    final (question, anyway) = GearMove.changeDome.words(context.l10n);
    void done() => setState(() {
      _asking = null;
      _askingTarget = null;
    });
    return simpleWindowConfirm(
      question: question,
      confirm: anyway,
      onCancel: done,
      onConfirm: () {
        done();
        move == _DomeMove.turn ? _turn(target!) : _run(move);
      },
    );
  }

  Future<void> _turn(int target) async {
    setState(() => _target = null); // spent, as the rotator's Start
    final notify = userNotifier(context, origin: SimpleStatusOrigin.dome);
    final l10n = context.l10n;
    final asks = ref.read(simpleDomeAskProvider.notifier)
      ..ask((kind: SimpleDomeAskKind.turn, target: target));
    final wasFollowing = ref.read(domeProvider).value?.following ?? false;
    try {
      final performed = await ref
          .read(domeProvider.notifier)
          .slew(target.toDouble());
      if (!performed) {
        asks.clear();
        _sayBusy(ref, l10n);
      } else if (wasFollowing) {
        // The daemon turned following off with the move: say so once.
        notify(l10n.deviceStoppedFollowingMount);
      }
    } catch (e) {
      asks.clear();
      notify(
        l10n.deviceCouldntMoveDome,
        detail: failureReason(l10n, e),
        error: true,
      );
    }
  }

  Future<void> _run(_DomeMove move) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.dome);
    final l10n = context.l10n;
    final n = ref.read(domeProvider.notifier);
    final wasFollowing = ref.read(domeProvider).value?.following ?? false;
    if (move == _DomeMove.open || move == _DomeMove.close) {
      ref.read(domeShutterProvider.notifier).asked();
    }
    final asks = ref.read(simpleDomeAskProvider.notifier)
      ..ask((
        kind: switch (move) {
          _DomeMove.open => SimpleDomeAskKind.open,
          _DomeMove.close => SimpleDomeAskKind.close,
          _DomeMove.park => SimpleDomeAskKind.park,
          _ => SimpleDomeAskKind.home,
        },
        target: null,
      ));
    try {
      final performed = await switch (move) {
        _DomeMove.open => n.openShutter(),
        _DomeMove.close => n.closeShutter(),
        _DomeMove.park => n.park(),
        _DomeMove.home => n.findHome(),
        _DomeMove.turn => throw StateError('a turn goes through _turn'),
      };
      if (!performed) {
        asks.clear();
        ref.read(domeShutterProvider.notifier).cancelAsk();
        _sayBusy(ref, l10n);
      } else if (wasFollowing &&
          (move == _DomeMove.park || move == _DomeMove.home)) {
        // The daemon turned following off with the move: say so once.
        notify(l10n.deviceStoppedFollowingMount);
      }
    } catch (e) {
      asks.clear();
      ref.read(domeShutterProvider.notifier).cancelAsk();
      notify(
        l10n.deviceCouldntMoveDome,
        detail: failureReason(l10n, e),
        error: true,
      );
    }
  }

  /// The Follows the mount segments: the daemon says why when it can't.
  Future<void> _follow(bool on) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.dome);
    final l10n = context.l10n;
    try {
      final performed = await ref.read(domeProvider.notifier).followMount(on);
      if (!performed) _sayBusy(ref, l10n);
    } catch (e) {
      notify(
        l10n.deviceCouldntFollowMount,
        detail: failureReason(l10n, e),
        error: true,
      );
    }
  }

  Future<void> _stop() async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.dome);
    final l10n = context.l10n;
    ref.read(simpleDomeAskProvider.notifier).clear();
    final wasFollowing = ref.read(domeProvider).value?.following ?? false;
    try {
      final performed = await ref.read(domeProvider.notifier).abortSlew();
      if (!performed) {
        _sayBusy(ref, l10n);
      } else if (wasFollowing) {
        // The daemon turned following off with the stop: say so once.
        notify(l10n.deviceStoppedFollowingMount);
      }
    } catch (e) {
      notify(
        l10n.deviceCouldntStopDome,
        detail: failureReason(l10n, e),
        error: true,
      );
    }
  }
}

/// The dome from the front: the shells closed ([open] false), open, or on
/// their way ([move]), redrawn each frame while they move.
class _DomeFront extends StatefulWidget {
  const _DomeFront({super.key, required this.open, required this.move});

  final bool open;
  final DomeShutterMove? move;

  @override
  State<_DomeFront> createState() => _DomeFrontState();
}

class _DomeFrontState extends State<_DomeFront>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => setState(() {}));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_DomeFront old) {
    super.didUpdateWidget(old);
    _sync();
  }

  /// Runs only while a move of known direction slides; with reduce motion
  /// the shells stay put, so nothing redraws every frame (#1690 audit).
  void _sync() {
    final run =
        widget.move?.opening != null &&
        !MediaQuery.disableAnimationsOf(context);
    if (run && !_ticker.isActive) _ticker.start();
    if (!run && _ticker.isActive) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.move;
    // Reduce motion: no slide, the shells sit where they were until done.
    final p = MediaQuery.disableAnimationsOf(context)
        ? 0.0
        : m?.progressAt(clock.now()) ?? 0;
    final open = switch (m?.opening) {
      true => p,
      false => 1 - p,
      // A move whose start Ara didn't see: half open, still.
      null when m != null => 0.5,
      null => widget.open ? 1.0 : 0.0,
    };
    // While it slides each frame sets the shells; when the dome reports it
    // landed they ease the rest of the way rather than jump there (user,
    // 2026-11-08: the end was always glitchy).
    final still = m == null && !MediaQuery.disableAnimationsOf(context);
    // Says nothing the reading and the segments don't.
    return ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: open),
        duration: still ? const Duration(milliseconds: 500) : Duration.zero,
        curve: Curves.easeOutCubic,
        builder: (context, shown, _) => CustomPaint(
          painter: _AllSkyDomePainter(open: shown, moving: m != null),
        ),
      ),
    );
  }
}

/// A Baader AllSky style clamshell from the front (user's photos,
/// 2026-11-08): a sphere on a base with sloped shoulders and a round plinth,
/// the door running up into the sphere. Each side of the top is two nested
/// shells fanned on a bolt at the centre. Closed ([open] 0) the outer shells
/// meet at the crown; opening, both fan outward and down, the outer one
/// twice as fast, until at 1 they lie stacked over the lower half, their
/// lower edges on the base's shoulders.
class _AllSkyDomePainter extends CustomPainter {
  _AllSkyDomePainter({required this.open, required this.moving});

  final double open;
  final bool moving;

  static const _lower = [AraColors.domeLowerLight, AraColors.domeLowerDark];
  static const _shell = [AraColors.domeShellLight, AraColors.domeShellDark];

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 120 grid so the dome fills its box, as tall as the dial
    // beside it is wide (user, 2026-11-08).
    final k = size.shortestSide / 120;
    final cx = size.width / 2, cy = 57 * k, r = 52 * k;
    final edge = Paint()
      ..color = moving ? AraColors.accentInfo : AraColors.textSecondary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final line = Paint()
      ..color = AraColors.textSecondary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    Paint fill(List<Color> c, Rect rect) => Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: c,
      ).createShader(rect);
    final sphere = Rect.fromCircle(center: Offset(cx, cy), radius: r);
    // The fixed lower half.
    final lower = Path()
      ..moveTo(cx - r, cy)
      ..arcTo(sphere, math.pi, -math.pi, false)
      ..close();
    canvas.drawPath(lower, fill(_lower, sphere));
    canvas.drawPath(lower, line);
    // The base: sloped shoulders out from the door, straight sides, a plinth.
    final sy = cy + r * 0.3, sh = cy + r * 0.8, by = cy + r * 1.08;
    final dw = 12 * k;
    final base = Path()
      ..moveTo(cx - dw, sy)
      ..lineTo(cx - r * 0.92, sh)
      ..lineTo(cx - r * 0.92, by)
      ..lineTo(cx + r * 0.92, by)
      ..lineTo(cx + r * 0.92, sh)
      ..lineTo(cx + dw, sy)
      ..close();
    canvas.drawPath(base, fill(_lower, base.getBounds()));
    canvas.drawPath(base, line);
    final plinth = RRect.fromRectAndRadius(
      Rect.fromLTWH(cx - r * 1.04, by, r * 2.08, 4 * k),
      Radius.circular(2 * k),
    );
    canvas.drawRRect(plinth, Paint()..color = AraColors.domePlinth);
    canvas.drawRRect(plinth, line);
    // The door, its top cut like a hexagon.
    final dy = cy + 14 * k;
    final door = Path()
      ..moveTo(cx - dw, by)
      ..lineTo(cx - dw, dy + 6 * k)
      ..lineTo(cx - dw / 2, dy)
      ..lineTo(cx + dw / 2, dy)
      ..lineTo(cx + dw, dy + 6 * k)
      ..lineTo(cx + dw, by)
      ..close();
    canvas.drawPath(door, fill(_lower, door.getBounds()));
    canvas.drawPath(door, line);
    // The shells: theta in degrees from straight up, clockwise on the right
    // side and mirrored on the left.
    for (final side in [-1.0, 1.0]) {
      // One hinge point for all four shells, so closed they meet with no gap
      // (user, 2026-11-08).
      final pivot = Offset(cx, cy);
      Path fan(double from, double to, double radius) {
        final rect = Rect.fromCircle(center: pivot, radius: radius);
        final start = side > 0
            ? (from - 90) * math.pi / 180
            : (-90 - from) * math.pi / 180;
        final sweep = side * (to - from) * math.pi / 180;
        return Path()
          ..moveTo(pivot.dx, pivot.dy)
          ..arcTo(rect, start, sweep, false)
          ..close();
      }

      // Fully open, both stop with their lower edge on the base's shoulder
      // (132° from straight up), not past it.
      final inner = fan(46 + 36 * open, 92 + 40 * open, r + 1 * k);
      final outer = fan(-3 + 83 * open, 52 + 80 * open, r + 3 * k);
      for (final shell in [inner, outer]) {
        canvas.drawPath(shell, fill(_shell, shell.getBounds()));
        canvas.drawPath(shell, edge);
      }
    }
    // The hinge bolt, over all four shells.
    final bolt = Offset(cx, cy);
    canvas.drawCircle(bolt, 3 * k, Paint()..color = AraColors.domeBolt);
    canvas.drawCircle(bolt, 3 * k, line);
  }

  @override
  bool shouldRepaint(_AllSkyDomePainter old) =>
      old.open != open || old.moving != moving;
}

/// The dome from above, North up: the slit at the azimuth, a turn's target
/// as a green slit. Drag round it or tap it to pick the target (whole
/// degrees); a mouse wheel steps it a degree a notch and two fingers on a
/// trackpad 7 pt a degree, down clockwise, as the rotator's dial, both from
/// the target already picked. [hub] in its middle goes there.
class _DomeDial extends StatefulWidget {
  const _DomeDial({
    super.key,
    required this.size,
    required this.azimuth,
    required this.target,
    required this.enabled,
    required this.onTarget,
    required this.hub,
  });

  final double size;
  final double azimuth;
  final int? target;
  final bool enabled;
  final ValueChanged<int> onTarget;
  final Widget hub;

  @override
  State<_DomeDial> createState() => _DomeDialState();
}

class _DomeDialState extends State<_DomeDial> {
  /// This drag is a trackpad's two-finger pan: it steps, it doesn't point
  /// (where the fingers rest is no target; #1662, the target jumped there).
  bool _panned = false;
  double _travel = 0;

  /// The target last sent: several scroll steps can land before the
  /// window rebuilds with it.
  int? _sent;

  final _focus = FocusNode(debugLabel: 'simple-dome-dial');
  bool _focused = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  int get _from => _sent ?? widget.target ?? widget.azimuth.round() % 360;

  @override
  void didUpdateWidget(_DomeDial old) {
    super.didUpdateWidget(old);
    if (widget.target != _sent) _sent = widget.target; // spent, or set here
  }

  void _send(int deg) {
    _sent = deg;
    widget.onTarget(deg);
  }

  void _step(int n) {
    if (n == 0) return;
    HapticFeedback.selectionClick();
    _send(((_from + n) % 360 + 360) % 360);
  }

  void _point(Offset p) {
    final size = widget.size;
    final d = p - Offset(size / 2, size / 2);
    // The middle is the hub's.
    if (d.distance < size * 0.18) return;
    final deg = (math.atan2(d.dx, -d.dy) * 180 / math.pi + 360).round() % 360;
    if (deg != _from) {
      HapticFeedback.selectionClick();
      _send(deg);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final enabled = widget.enabled;
    final size = widget.size;
    const points = [('n', 0.0), ('e', 90.0), ('s', 180.0), ('w', 270.0)];
    final k = size / 150;
    final scaler = MediaQuery.textScalerOf(context);
    final letterBox = Size(scaler.scale(24 * k), scaler.scale(16 * k));
    // Up or right a degree clockwise, as the screen reader's increase and
    // the rotator's dial (#1690 audit: no keyboard path).
    return FocusableActionDetector(
      focusNode: _focus,
      enabled: enabled,
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowUp): _DialStep(1),
        SingleActivator(LogicalKeyboardKey.arrowRight): _DialStep(1),
        SingleActivator(LogicalKeyboardKey.arrowDown): _DialStep(-1),
        SingleActivator(LogicalKeyboardKey.arrowLeft): _DialStep(-1),
      },
      actions: {
        _DialStep: CallbackAction<_DialStep>(
          onInvoke: (i) => enabled ? _step(i.dir) : null,
        ),
      },
      child: Semantics(
        slider: true,
        label: l10n.deviceAzimuth,
        value: '$_from°',
        increasedValue: '${(_from + 1) % 360}°',
        decreasedValue: '${(_from + 359) % 360}°',
        onIncrease: enabled ? () => _step(1) : null,
        onDecrease: enabled ? () => _step(-1) : null,
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (_focused)
                DecoratedBox(
                  key: const Key('simple-dome-dial-focus'),
                  decoration: const ShapeDecoration(
                    shape: CircleBorder(
                      side: BorderSide(color: AraColors.accentInfo, width: 2),
                    ),
                  ),
                  child: SizedBox.square(dimension: size),
                ),
              Listener(
                onPointerSignal: (e) {
                  if (e is! PointerScrollEvent || !enabled) return;
                  // Claimed, so the sheet under the window doesn't scroll too.
                  GestureBinding.instance.pointerSignalResolver.register(e, (
                    e,
                  ) {
                    final dy = (e as PointerScrollEvent).scrollDelta.dy;
                    if (dy != 0) _step(dy > 0 ? 1 : -1);
                  });
                },
                child: GestureDetector(
                  dragStartBehavior: DragStartBehavior.down,
                  onTapUp: enabled ? (d) => _point(d.localPosition) : null,
                  onPanStart: enabled
                      ? (d) {
                          _panned = d.kind == PointerDeviceKind.trackpad;
                          _travel = 0;
                          if (!_panned) _point(d.localPosition);
                        }
                      : null,
                  onPanUpdate: enabled
                      ? (d) {
                          if (!_panned) return _point(d.localPosition);
                          _travel += d.delta.dy;
                          final n = (_travel / 7).truncate();
                          _travel -= n * 7;
                          _step(n);
                        }
                      : null,
                  child: Opacity(
                    opacity: enabled ? 1 : 0.4,
                    child: ExcludeSemantics(
                      child: CustomPaint(
                        size: Size.square(size),
                        painter: _DomeDialPainter(
                          azimuth: widget.azimuth,
                          target: widget.target,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // The compass points in the reader's language, as the
              // azimuth's own ("245° SO" beside an O, not a W).
              for (final (p, deg) in points)
                // A box that grows with the text, centred on the point, so
                // large text isn't cut off (#1690 re-audit, WCAG 1.4.4).
                Positioned(
                  left:
                      size / 2 +
                      math.sin(deg * math.pi / 180) * (size / 2 - 23 * k) -
                      letterBox.width / 2,
                  top:
                      size / 2 -
                      math.cos(deg * math.pi / 180) * (size / 2 - 23 * k) -
                      letterBox.height / 2,
                  width: letterBox.width,
                  height: letterBox.height,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: Center(
                        child: Text(
                          l10n.deviceCompass(p),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.visible,
                          style: TextStyle(
                            fontSize: 11 * k,
                            height: 1,
                            color: AraColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              SizedBox.square(dimension: size * 0.3, child: widget.hub),
            ],
          ),
        ),
      ),
    );
  }
}

class _DomeDialPainter extends CustomPainter {
  _DomeDialPainter({required this.azimuth, required this.target});

  final double azimuth;
  final int? target;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 3;
    final k = size.shortestSide / 150;
    canvas.drawCircle(c, r, Paint()..color = AraColors.tileFill);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = AraColors.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    Offset at(double deg, double radius) =>
        c +
        Offset(
          math.sin(deg * math.pi / 180) * radius,
          -math.cos(deg * math.pi / 180) * radius,
        );
    final tick = Paint()
      ..color = AraColors.textSecondary
      ..strokeWidth = 1;
    for (var i = 0; i < 36; i++) {
      final len = i % 9 == 0 ? 10 : (i % 3 == 0 ? 6 : 3);
      canvas.drawLine(at(i * 10.0, r - len * k), at(i * 10.0, r), tick);
    }
    Path slit(double deg) {
      // 32° wide (user, 2026-11-08: 16° read too narrow).
      const w = 16 * math.pi / 180;
      final mid = (deg - 90) * math.pi / 180;
      final r0 = 26 * k;
      return Path()
        ..moveTo(c.dx + math.cos(mid - w) * r0, c.dy + math.sin(mid - w) * r0)
        ..arcTo(
          Rect.fromCircle(center: c, radius: r - 1),
          mid - w,
          2 * w,
          false,
        )
        ..lineTo(c.dx + math.cos(mid + w) * r0, c.dy + math.sin(mid + w) * r0)
        ..close();
    }

    if (target != null) {
      // Dashed would need a path dash; a thin green outline reads as "to be".
      canvas.drawPath(
        slit(target!.toDouble()),
        Paint()
          ..color = AraColors.accentConnected
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
    final now = slit(azimuth);
    canvas.drawPath(now, Paint()..color = AraColors.domeSlit);
    canvas.drawPath(
      now,
      Paint()
        ..color = AraColors.textPrimary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
  }

  @override
  bool shouldRepaint(_DomeDialPainter old) =>
      old.azimuth != azimuth || old.target != target;
}

/// The safety monitor's window: Safe or Unsafe and since when, and while
/// Unsafe what the rig's safety policy does next. Read-only; the policies
/// stay in the full UI (#1662, mock
/// `design/preview/simple-dome-safety-mock.html`).
class SimpleSafetyMonitorWindow extends ConsumerStatefulWidget {
  const SimpleSafetyMonitorWindow({super.key, this.inSettings = false});

  /// In Settings the window ends with the monitor's versions.
  final bool inSettings;

  @override
  ConsumerState<SimpleSafetyMonitorWindow> createState() =>
      _SimpleSafetyMonitorWindowState();
}

class _SimpleSafetyMonitorWindowState
    extends ConsumerState<SimpleSafetyMonitorWindow> {
  /// "since 02:14 · 1 h 12 min" counts on.
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    // Read, never written here: they load themselves (ADR 0015); one more
    // load when they aren't in from the rig yet.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final api = ref.read(profileApiProvider);
      if (api == null || ref.read(safetyPoliciesProvider).canSave) return;
      // Stays unloaded on a failure: nothing said beats a wrong promise.
      await ref.read(safetyPoliciesProvider.notifier).load(api);
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  /// "7 min", "1 h 12 min".
  static String _for(Duration d) {
    final min = math.max(0, d.inMinutes);
    return min >= 60 ? '${min ~/ 60} h ${min % 60} min' : '$min min';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(safetyMonitorProvider).value;
    final children = <Widget>[
      SimpleDeviceHeader(type: l10n.shellSafetyMonitor, status: s),
    ];
    if (s?.connectionState == EquipmentConnectionState.error) {
      // A failed read shows no state, so an old Safe can't pass for live.
      children.add(
        Text(
          l10n.deviceSensorReadFailed,
          style: kSimpleText.copyWith(color: AraColors.errorText),
        ),
      );
    } else if (s == null || !s.isConnected) {
      children.add(
        SimpleNotConnected(EquipmentDeviceType.safetyMonitor, s?.connectionState),
      );
    } else {
      // Only the rig's copy: the defaults could say the wrong thing, so until
      // it is in the window says nothing about what happens next.
      final section = ref.watch(safetyPoliciesProvider);
      final p = section.canSave ? section.value : null;
      final w = ref.watch(weatherProvider).value;
      // Weather past its limits makes the rig unsafe too (the daemon's same
      // checks, §35.1), even while the monitor reads Safe.
      final breaches = p != null && p.weatherTriggersEnabled && w != null
          ? simpleWeatherBreaches(l10n, w, p)
          : const <String>[];
      final name = s.name.isEmpty ? l10n.shellSafetyMonitor : s.name;
      String policy(SafetyPolicies p) => switch (p.onUnsafe) {
        UnsafeAction.pauseAndPark => l10n.deviceOnUnsafePause,
        UnsafeAction.parkOnly => l10n.deviceOnUnsafePark,
        UnsafeAction.abortAndPark => l10n.deviceOnUnsafeAbort,
        UnsafeAction.ignore => l10n.deviceOnUnsafeIgnore,
      };
      final monitorSafe = s.safe;
      // The card says what the rig is: the monitor's word, or the weather
      // past its limits while the monitor reads Safe (#1690 audit: a big
      // green Safe over amber reasons). The monitor's own reading goes under.
      final safe = monitorSafe && breaches.isEmpty;
      // Unsafe takes the warning colour (#1662), not the error red: the
      // monitor works, the sky doesn't.
      final colour = safe ? AraColors.accentConnected : AraColors.accentWarning;
      final word = safe ? l10n.deviceSafe : l10n.deviceUnsafe;
      final at = s.lastTransitionAt;
      final since = monitorSafe && !safe
          ? l10n.deviceMonitorReadsSafe(name)
          : at == null
          ? null
          : l10n.deviceSafetySince(
              simpleClockTime(at.toLocal()),
              _for(clock.now().difference(at)),
            );
      final sideways = PhoneLook.sidewaysOf(context);
      children.add(
        Semantics(
          container: true,
          label: since == null ? word : '$word, $since',
          excludeSemantics: true,
          child: Container(
            key: const Key('simple-safety-state'),
            constraints: BoxConstraints(minHeight: sideways ? 60 : 80),
            padding: EdgeInsets.symmetric(
              horizontal: sideways ? 0 : AraSpace.s12,
              vertical: AraSpace.s8,
            ),
            // Sideways it is the first line of the card, not a card on it.
            decoration: sideways
                ? null
                : BoxDecoration(
                    color: AraColors.tileFill,
                    borderRadius: BorderRadius.circular(AraRadius.simplePanel),
                    border: safe ? null : Border.all(color: colour, width: 1.5),
                  ),
            child: Row(
              spacing: AraSpace.s12,
              children: [
                Icon(
                  safe
                      ? Icons.verified_user_outlined
                      : Icons.gpp_maybe_outlined,
                  size: 34,
                  color: colour,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        word,
                        style: kSimpleText.copyWith(
                          fontSize: 26,
                          fontWeight: FontWeight.w600,
                          color: colour,
                        ),
                      ),
                      if (since != null)
                        Text(
                          since,
                          style: kSimpleCaption.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      // Sideways there is room to say beforehand what an unsafe sky does.
      if (safe && sideways && p != null) {
        children.add(Text(policy(p), style: kSimpleUnit));
      }
      if (!safe || breaches.isNotEmpty) {
        Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: AraSpace.s8),
          child: Text(text, style: kSimpleCaption),
        );
        Widget row(IconData icon, String text, {bool warn = false}) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AraSpace.s8,
          children: [
            Icon(
              icon,
              size: 18,
              color: warn ? AraColors.accentWarning : AraColors.textSecondary,
            ),
            Expanded(
              child: Text(
                text,
                style: kSimpleText.copyWith(
                  fontSize: AraFontSize.simpleUnit,
                  color: warn ? AraColors.accentWarning : null,
                ),
              ),
            ),
          ],
        );
        children.add(heading(l10n.deviceWhy));
        // An ASCOM safety monitor reports safe or unsafe, never why.
        if (!monitorSafe) {
          children.add(row(Icons.sensors, l10n.deviceMonitorNoReason(name)));
        }
        for (final b in breaches) {
          // The pill uses the same words without the stop.
          children.add(
            row(Icons.air, l10n.deviceReasonSentence(b), warn: true),
          );
        }
        // What the rig's policy does, once it has loaded: a default could
        // promise the wrong thing.
        if (p != null) {
          children.addAll([
            heading(l10n.deviceWhatAraDoes),
            row(Icons.shield_outlined, policy(p)),
            // Only a paused plan resumes (the daemon tracks paused runs).
            if (p.onUnsafe == UnsafeAction.pauseAndPark)
              Padding(
                padding: const EdgeInsets.only(left: 26),
                child: Text(
                  p.autoResumeWhenSafe
                      ? l10n.deviceResumesAfterSafe(p.resumeDelayMin)
                      : l10n.deviceStaysPaused,
                  style: kSimpleCaption,
                ),
              ),
          ]);
        }
      }
    }
    if (widget.inSettings) {
      children.addAll(
        _versions(
          context,
          ref.watch(deviceDriverProvider('safetymonitor')).value,
        ),
      );
    }
    if (PhoneLook.sidewaysOf(context)) {
      // The state, then why and what Ara does as one text, no line between.
      final body = children.skip(1).takeWhile((w) => w is! Divider).toList();
      return _SideBody(
        key: const Key('simple-device-safety'),
        groups: [
          PhoneGroup(
            rows: [
              ...sideLines(body.take(1)),
              if (body.length > 1)
                PhoneCell(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: AraSpace.s4,
                    children: body.sublist(1),
                  ),
                ),
            ],
          ),
          ..._sideGroups(children.skip(1).skipWhile((w) => w is! Divider)),
        ],
      );
    }
    return PanelLines(
      key: const Key('simple-device-safety'),
      lines: children,
    );
  }
}
