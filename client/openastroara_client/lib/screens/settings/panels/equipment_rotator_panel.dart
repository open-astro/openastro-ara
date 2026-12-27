import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../widgets/status_indicator.dart' show StatusBlink;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/equipment_device_status.dart';
import '../../../models/rotator_status.dart';
import '../../../state/equipment/device_command_state.dart';
import '../../../state/equipment/rotator_command_state.dart';
import '../../../state/equipment/rotator_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../widgets/help_icon.dart';
import '../../../widgets/equipment/ask_before_gear_moves.dart';
import '../../../widgets/equipment/equipment_connection_card.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../../util/friendly_error.dart';
import '../../../util/typed_number.dart';
import '../../../l10n/l10n.dart';
import '../../../widgets/adaptive_controls.dart';

/// §37.4 Rotator panel. Shows the connected rotator's live sky/mechanical angle
/// with move, reverse, and sky-angle sync controls, via the shared connection
/// card. The §38 plate-solve framing hook drives sync programmatically.
class EquipmentRotatorPanel extends ConsumerWidget {
  const EquipmentRotatorPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(rotatorProvider);
    final notifier = ref.read(rotatorProvider.notifier);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        SettingsSectionHeader(context.l10n.wizardReviewSecConnection),
        EquipmentConnectionCard<RotatorStatus>(
          status: status,
          deviceType: EquipmentDeviceType.rotator,
          deviceTypeLabel: context.l10n.equipmentTypeWord('rotator'),
          emptyLabel: context.l10n.equipmentNone('rotator'),
          onConnect: notifier.connect,
          onDisconnect: notifier.disconnect,
          onReconnect: notifier.reconnect,
          onForget: notifier.forget,
          onRetry: notifier.refresh,
          connectedBody: (context, s) => _RotatorBody(status: s),
        ),
        AutoConnectRow(EquipmentDeviceType.rotator),
        SettingsSectionHeader(context.l10n.planFramingRow),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            context.l10n.rotatorPanelFramingNote,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// The connected rotator's live body: sky + mechanical angle, a reverse toggle,
/// and move / sync controls.
class _RotatorBody extends ConsumerStatefulWidget {
  final RotatorStatus status;
  const _RotatorBody({required this.status});

  @override
  ConsumerState<_RotatorBody> createState() => _RotatorBodyState();
}

class _RotatorBodyState extends ConsumerState<_RotatorBody> {
  // Seeded once from the current sky angle, when the field first shows; the user's target, not a live value.
  TextEditingController? _angle;
  TextEditingController get _target => _angle ??= TextEditingController(
    text: switch (widget.status.skyAngleDeg) {
      final angle? => context.l10n.decimal(angle, 1),
      null => '',
    },
  );
  bool _useSkyAngle = true;

  @override
  void dispose() {
    _angle?.dispose();
    super.dispose();
  }

  /// While a plan runs a move or sync asks first, in a dialog (the Simple
  /// Mode window asks inline). The answer applies only while the question is
  /// still this panel's: another window may have replaced or ended it.
  Future<void> _ask(RotatorTarget target) async {
    final cmd = ref.read(rotatorCommandProvider.notifier);
    final go = await askToMoveGear(
      context,
      target.isSync ? GearMove.syncRotator : GearMove.rotate,
    );
    if (!mounted) return;
    final now = ref.read(rotatorCommandProvider);
    if (now.phase != DeviceCommandPhase.asking || now.by != this) return;
    if (go) {
      cmd.confirm();
    } else {
      cmd.cancel();
    }
  }

  void _onCommand(
    DeviceCommand<RotatorTarget>? prev,
    DeviceCommand<RotatorTarget> next,
  ) {
    // Only a command this panel asked for.
    if (next.by != this) return;
    final target = next.target;
    if (next.phase == DeviceCommandPhase.asking &&
        target != null &&
        (prev?.phase != DeviceCommandPhase.asking || prev?.by != this)) {
      unawaited(_ask(target));
    }
    if (next.outcomes == prev?.outcomes) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final verb = (prev?.target?.isSync ?? false) ? l10n.actionSyncIt : l10n.actionMoveIt;
    switch (next.refusal) {
      case DeviceCommandRefusal.busy:
        _busy(messenger, l10n);
      case DeviceCommandRefusal.failed:
        _failed(messenger, l10n, verb, next.error!);
      case DeviceCommandRefusal.didntMove:
        messenger.showSnackBar(
          SnackBar(
            content: Text(l10n.deviceCouldntMoveRotator),
            backgroundColor: AraColors.accentError,
          ),
        );
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(rotatorCommandProvider, _onCommand);
    final busy =
        widget.status.isMoving ||
        ref.watch(rotatorCommandProvider).phase == DeviceCommandPhase.moving;
    final s = widget.status;
    if (s.isConnecting) return Text(context.l10n.domePanelReadingSettings);
    if (s.connectionState == EquipmentConnectionState.error) {
      return Row(
        children: [
          const Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(context.l10n.equipmentReadFailed('rotator'))),
        ],
      );
    }
    final caps = s.capabilities;
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row(l10n.deviceSkyAngle, _fmt(l10n, s.skyAngleDeg)),
        _row(l10n.deviceMechanicalAngle, _fmt(l10n, s.mechanicalAngleDeg)),
        if (s.isMoving)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: StatusBlink(
              on: true,
              child: Text(
                l10n.deviceMoving,
                style: const TextStyle(color: AraColors.accentConnected),
              ),
            ),
          ),
        if (caps?.canReverse ?? false)
          Row(
            children: [
              Flexible(child: Text(l10n.rotatorReverseDirection)),
              const HelpIcon(helpKey: 'eq.rotator.reverse'),
              const Spacer(),
              Switch(
                value: s.reverse,
                onChanged: s.isMoving ? null : (v) => _setReverse(v),
              ),
            ],
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 130,
              child: TextField(
                controller: _target,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: NumberInput.unsignedDecimal,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: l10n.rotatorPanelAngleField,
                  helperText: '0–360',
                ),
              ),
            ),
            FilledButton(
              onPressed: busy ? null : _move,
              child: Text(l10n.equipmentMove),
            ),
            OutlinedButton(
              onPressed: busy ? null : _sync,
              child: Text(l10n.deviceSync),
            ),
            // Never disabled and never asks, as the dome's and the mount's.
            OutlinedButton(
              key: const Key('rotator-stop'),
              onPressed: _halt,
              child: Text(context.l10n.deviceStop),
            ),
            HelpIcon(helpKey: 'eq.rotator.move', device: s.name),
          ],
        ),
        Row(
          children: [
            AdaptiveCheckbox(
              value: _useSkyAngle,
              onChanged: (v) => setState(() => _useSkyAngle = v ?? true),
            ),
            Flexible(
              child: Text(l10n.rotatorPanelSkyAngleBox),
            ),
            const HelpIcon(helpKey: 'eq.rotator.sky_angle'),
          ],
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

  static String _fmt(AppLocalizations l10n, double? deg) =>
      deg == null ? '—' : '${l10n.decimal(deg, 1)}°';

  // Parse + range-check [0, 360); returns null (with a SnackBar) on bad input.
  double? _parseAngle(ScaffoldMessengerState messenger) {
    final v = context.l10n.readNumber(_target.text);
    if (v == null || v < 0 || v >= 360) {
      messenger.showSnackBar(
        SnackBar(content: Text(context.l10n.rotatorPanelEnterAngle)),
      );
      return null;
    }
    return v;
  }

  void _move() {
    final angle = _parseAngle(ScaffoldMessenger.of(context));
    if (angle == null) return;
    ref
        .read(rotatorCommandProvider.notifier)
        .request(
          RotatorTarget.move(angle, useSkyAngle: _useSkyAngle),
          by: this,
        );
  }

  void _sync() {
    final angle = _parseAngle(ScaffoldMessenger.of(context));
    if (angle == null) return;
    ref
        .read(rotatorCommandProvider.notifier)
        .request(RotatorTarget.sync(angle), by: this);
  }

  Future<void> _halt() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      await ref.read(rotatorProvider.notifier).halt();
      if (mounted) ref.read(rotatorCommandProvider.notifier).stopped();
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${l10n.deviceCouldntStopRotator}: ${failureReason(l10n, e)}',
          ),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }

  Future<void> _setReverse(bool reverse) async {
    final messenger = ScaffoldMessenger.of(context);
    await _run(
      messenger,
      context.l10n.actionSetReverse,
      () => ref.read(rotatorProvider.notifier).setReverse(reverse),
    );
  }

  Future<void> _run(
    ScaffoldMessengerState messenger,
    String verb,
    Future<bool> Function() action,
  ) async {
    // The page can close while the rig answers; the message still shows.
    final l10n = context.l10n;
    try {
      if (!await action()) _busy(messenger, l10n);
    } catch (e) {
      _failed(messenger, l10n, verb, e);
    }
  }

  void _busy(ScaffoldMessengerState messenger, AppLocalizations l10n) => messenger.showSnackBar(
    SnackBar(content: Text(l10n.filterDropdownBusy)),
  );

  void _failed(ScaffoldMessengerState messenger, AppLocalizations l10n, String verb, Object e) =>
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${l10n.errorCouldnt(verb)}: '
            '${failureReason(l10n, e)}',
          ),
          backgroundColor: AraColors.accentError,
        ),
      );
}
