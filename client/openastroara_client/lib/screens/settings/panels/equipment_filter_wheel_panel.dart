import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/equipment_device_status.dart';
import '../../../models/filter_offset_calibration.dart';
import '../../../models/filter_wheel_status.dart';
import '../../../state/equipment/filter_wheel_command_state.dart';
import '../../../state/equipment/filter_wheel_state.dart';
import '../../../state/focus/filter_offset_calibration_state.dart';
import '../../../state/profile_management_state.dart';
import '../../../state/settings/autofocus_settings_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../state/settings/filter_wheel_labels_state.dart';
import '../../../state/settings/filter_wheel_policy_state.dart';
import '../../../state/settings/loaded_section.dart';
import '../../../theme/ara_colors.dart';
import '../../../theme/ara_metrics.dart';
import '../../../widgets/equipment/ask_before_gear_moves.dart';
import '../../../widgets/equipment/equipment_connection_card.dart';
import '../../../widgets/equipment/manual_filter_wheel_body.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/editable_field.dart';
import '../../../widgets/settings/section_load_state.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../simple/simple_device_windows.dart' show simpleSigned;
import '../../../util/friendly_error.dart';
import '../../../l10n/l10n.dart';
import '../../../widgets/adaptive_controls.dart';

/// §37.4 Filter Wheel panel. Shows the connected wheel's live slots (the device's
/// own names + focus offsets) with a per-slot select, via the shared connection
/// card. Slot names are the device's, not local labels (§37.4 hydration).
class EquipmentFilterWheelPanel extends ConsumerStatefulWidget {
  const EquipmentFilterWheelPanel({super.key});

  @override
  ConsumerState<EquipmentFilterWheelPanel> createState() =>
      _EquipmentFilterWheelPanelState();
}

class _EquipmentFilterWheelPanelState
    extends ConsumerState<EquipmentFilterWheelPanel> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(filterOffsetCalibrationProvider.notifier).pageOpened();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(filterWheelProvider);
    final notifier = ref.read(filterWheelProvider.notifier);
    final labelsSection = ref.watch(filterWheelLabelsProvider);
    final labels = labelsSection.canSave ? labelsSection.value : null;
    final labelsN = ref.read(filterWheelLabelsProvider.notifier);
    final policySection = ref.watch(filterWheelPolicyProvider);
    final policy = policySection.canSave ? policySection.value : null;
    final policyN = ref.read(filterWheelPolicyProvider.notifier);
    // While a wheel is connected its own driver slot names are authoritative and
    // shown live above, so the local "Slot labels" section is pure duplication —
    // only surface it for offline sequence authoring. Show it ONLY on a resolved
    // status that is genuinely absent/disconnected; loading and (transient) error
    // keep it hidden so a single failed poll can't flash the editor in over a
    // still-registered wheel.
    // #1298 — the manual filter wheel has no driver names: its slots ARE these
    // labels, so the editor stays up while it is connected.
    final manual = status.maybeWhen(
      data: (s) => s != null && s.manual && s.isConnected,
      orElse: () => false,
    );
    final showSlotLabels = status.maybeWhen(
      data: (s) => s == null || !s.isConnected || s.manual,
      orElse: () => false,
    );

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        SettingsSectionHeader(context.l10n.wizardReviewSecConnection),
        EquipmentConnectionCard<FilterWheelStatus>(
          status: status,
          deviceType: EquipmentDeviceType.filterWheel,
          deviceTypeLabel: context.l10n.equipmentTypeWord('filterWheel'),
          emptyLabel: context.l10n.equipmentNone('filterWheel'),
          onConnect: notifier.connect,
          onDisconnect: notifier.disconnect,
          onReconnect: notifier.reconnect,
          onForget: notifier.forget,
          onRetry: notifier.refresh,
          connectedBody: (context, s) => _FilterWheelBody(status: s),
        ),
        AutoConnectRow(EquipmentDeviceType.filterWheel),
        if (policy == null)
          SectionNotLoaded(
            section: policySection,
            onRetry: _reload(ref, filterWheelPolicyProvider),
            // A row of the list: start where the rows start.
            padding: const EdgeInsets.symmetric(vertical: AraSpace.s12),
          )
        else ...[
          if (policySection.conflict)
            SectionConflictBanner(
              onReload: _reload(ref, filterWheelPolicyProvider),
            ),
          // #1075 — the daemon's first-connect home (#1066) is a profile policy
          // the user can turn off; the daemon reads it at connect time.
          // Nothing to park on a wheel you turn by hand.
          if (!manual)
            SettingsSwitchRow(
              label: context.l10n.wheelPanelHomeOnConnect,
              helpKey: 'eq.filterwheel.home_on_first_connect',
              value: policy.homeOnFirstConnect,
              onChanged: (v) =>
                  _autoSave(context, () => policyN.setHomeOnFirstConnect(v)),
            ),
          SettingsSwitchRow(
            label: context.l10n.wheelPanelUseOffsets,
            helpKey: 'eq.filterwheel.use_focus_offsets',
            value: policy.useFilterWheelOffsets,
            onChanged: (v) =>
                _autoSave(context, () => policyN.setUseFilterWheelOffsets(v)),
          ),
        ],
        // #1675: measure the offsets that switch uses (Simple Mode's Focus ›
        // Offsets drives the same daemon routine; ADR 0009 rule 1).
        if (status.value case final s? when s.isConnected && !s.manual)
          _FocusOffsetsSection(slots: s.slots),
        // Slot labels — the user's filter names, loaded from the rig, that the
        // §38 editor offers (it reads `filterWheelLabelsProvider`); independent
        // of the connected wheel's own names shown live above. Hidden
        // while a wheel is connected (its driver names take over) to avoid duplication.
        if (showSlotLabels) ...[
          SettingsSectionHeader(
            manual
                ? context.l10n.wheelPanelManualFilters
                : context.l10n.wheelPanelSlotLabels,
          ),
          if (labels == null)
            SectionNotLoaded(
              section: labelsSection,
              onRetry: _reload(ref, filterWheelLabelsProvider),
              // A row of the list: start where the rows start.
              padding: const EdgeInsets.symmetric(vertical: AraSpace.s12),
            )
          else ...[
            if (labelsSection.conflict)
              SectionConflictBanner(
                onReload: _reload(ref, filterWheelLabelsProvider),
              ),
            for (var slot = 1; slot <= labels.slotCount; slot++)
              EditableTextRow(
                label: context.l10n.deviceSlot(slot),
                helpKey: slot == 1
                    ? (manual
                          ? 'eq.filterwheel.manual_filters'
                          : 'eq.filterwheel.slot_labels')
                    : null,
                currentValue: labels.labelAt(slot),
                getCanonical: () =>
                    ref.read(filterWheelLabelsProvider).value?.labelAt(slot) ??
                    '',
                // Each committed row saves to the rig; a refusal shows in a
                // SnackBar and the edit stays on screen (a 412 can be reloaded).
                parse: (s) {
                  labelsN.setLabel(slot, s);
                  unawaited(_persistLabels(context, ref));
                },
                hint: context.l10n.wheelPanelEmptyUnused,
              ),
          ],
        ],
      ],
    );
  }
}

/// The connected wheel's live body: the current filter + a HIG-style slot
/// list. Each row is FULLY tappable (the trailing chevron marks a selectable
/// row, the green check the active slot). While a move is in flight — from
/// here, the Imaging picker, or a sequence — the pending row shows a spinner
/// and the rest are disabled: the same busy semantics as the Imaging picker,
/// so a wide-screen layout never requires aiming at a far-right button.
class _FilterWheelBody extends ConsumerStatefulWidget {
  final FilterWheelStatus status;
  const _FilterWheelBody({required this.status});

  @override
  ConsumerState<_FilterWheelBody> createState() => _FilterWheelBodyState();
}

class _FilterWheelBodyState extends ConsumerState<_FilterWheelBody> {
  /// The change, its timers and the question while a plan runs are the shared
  /// command's (record 0013); this list draws them for the changes it asked
  /// for.
  void _onCommand(DeviceCommand<int>? prev, DeviceCommand<int> next) {
    if (next.by != this) return;
    if (next.phase == DeviceCommandPhase.asking &&
        prev?.phase != DeviceCommandPhase.asking) {
      unawaited(_ask());
    }
    if (next.outcomes == prev?.outcomes) return;
    final l10n = context.l10n;
    final said = switch (next.refusal) {
      DeviceCommandRefusal.busy => l10n.filterDropdownBusy,
      DeviceCommandRefusal.failed =>
        '${l10n.deviceCouldntChangeFilter}: ${failureReason(l10n, next.error!)}',
      DeviceCommandRefusal.didntMove => l10n.filterDropdownDidntMove,
      null => null,
    };
    if (said == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(said),
        backgroundColor: next.refusal == DeviceCommandRefusal.busy
            ? null
            : AraColors.accentError,
      ),
    );
  }

  Future<void> _ask() async {
    final go = await askToMoveGear(context, GearMove.changeFilter);
    if (!mounted) return;
    final now = ref.read(filterWheelCommandProvider);
    if (now.phase != DeviceCommandPhase.asking || now.by != this) return;
    final command = ref.read(filterWheelCommandProvider.notifier);
    go ? command.confirm() : command.cancel();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(filterWheelCommandProvider, _onCommand);
    final command = ref.watch(filterWheelCommandProvider);
    final l10n = context.l10n;

    final status = widget.status;
    if (status.isConnecting) return Text(context.l10n.domePanelReadingSettings);
    if (status.manual && status.isConnected) {
      return ManualFilterWheelBody(status: status);
    }
    if (status.connectionState == EquipmentConnectionState.error) {
      return Row(
        children: [
          const Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(context.l10n.equipmentReadFailed('filterWheel'))),
        ],
      );
    }
    final current = status.current;
    final pending = command.phase == DeviceCommandPhase.moving
        ? command.target
        : null;
    final busy = status.isMoving || pending != null;
    final currentText = pending != null
        ? l10n.wheelPanelChanging
        : (current != null
            ? l10n.wheelPanelCurrentSlot(
                current.name.isEmpty
                    ? l10n.deviceSlot(current.position)
                    : current.name,
                current.position,
              )
            : (status.isMoving ? l10n.wheelPanelChanging : '—'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(l10n.wheelPanelCurrentFilter)),
            if (pending != null || status.isMoving)
              const Padding(
                padding: EdgeInsets.only(right: 6),
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: AdaptiveProgressIndicator(strokeWidth: 2),
                ),
              ),
            Text(currentText),
          ],
        ),
        const Divider(height: 20, color: AraColors.border),
        if (status.slots.isEmpty)
          Text(l10n.wheelPanelNoSlots)
        else
          // Focus offsets are only meaningful when the driver actually reports
          // them; most wheels (e.g. ZWO EFW) report 0 for every slot, so hide the
          // column entirely rather than show a row of "focus offset 0".
          for (final slot in status.slots)
            _SlotRow(
              slot: slot,
              isCurrent: slot.position == status.currentSlot,
              busy: busy,
              pending: slot.position == pending,
              showOffset: status.slots.any((s) => s.focusOffset != 0),
              onSelect: () => ref
                  .read(filterWheelCommandProvider.notifier)
                  .request(slot.position, by: this),
            ),
      ],
    );
  }
}

/// One HIG-style row: the whole row is the tap target, the active slot gets a
/// green check, selectable rows a trailing chevron, and the pending row a
/// spinner (with the rest disabled while a move is in flight).
class _SlotRow extends StatelessWidget {
  final FilterSlot slot;
  final bool isCurrent;
  final bool busy;
  final bool pending;
  // Whether to show the focus-offset column (any slot has a non-zero offset).
  final bool showOffset;
  final VoidCallback onSelect;
  const _SlotRow({
    required this.slot,
    required this.isCurrent,
    required this.busy,
    required this.pending,
    required this.showOffset,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final secondary = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary);
    // Same empty-name fallback the "Current filter" header uses, so an unnamed
    // slot reads consistently in both places.
    final name = slot.name.isEmpty
        ? context.l10n.deviceSlot(slot.position)
        : slot.name;
    final selectable = !busy && !isCurrent;
    // transparent (not null): Material's canvas default would paint the
    // theme's canvasColor (#1A1A1A) instead of blending into the card's
    // bgPanel (#262626) behind every non-pending row.
    return Material(
      color: pending
          ? AraColors.accentConnected.withValues(alpha: 0.08)
          : Colors.transparent,
      child: InkWell(
        onTap: selectable ? onSelect : null,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              // The driver's own slot number (0-indexed, matching "Current
              // filter (slot N)").
              SizedBox(
                width: 26,
                child: Text(
                  '${slot.position}',
                  textAlign: TextAlign.center,
                  style: secondary?.copyWith(
                    color: isCurrent
                        ? AraColors.accentConnected
                        : AraColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(name)),
              if (showOffset)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Text(context.l10n.wheelPanelFocusOffset(slot.focusOffset),
                      style: secondary),
                ),
              // Trailing affordance: spinner on the pending row, green check
              // on the active row, chevron on selectable rows.
              if (pending)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: AdaptiveProgressIndicator(strokeWidth: 2),
                )
              else if (isCurrent)
                const Icon(Icons.check_circle,
                    size: 20, color: AraColors.accentConnected)
              else
                Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: busy
                      ? AraColors.textDisabled
                      : AraColors.textSecondary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

VoidCallback _reload(
  WidgetRef ref,
  NotifierProvider<SectionNotifier<Object?>, LoadedSection<Object?>> section,
) => () {
  final api = ref.read(profileApiProvider);
  if (api != null) ref.read(section.notifier).load(api);
};

/// A switch that saves on change: a refusal shows in a SnackBar and the switch
/// stays on the rig's value.
Future<void> _autoSave(
  BuildContext context,
  Future<void> Function() save,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  try {
    await save();
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          e is SectionNotLoadedException || e is SectionConflictException
              ? e.toString()
              : friendlyError(l10n, e, action: l10n.actionSave),
        ),
      ),
    );
  }
}

/// Persist the slot labels to the daemon, surfacing a failure as a SnackBar
/// (the edit stays on screen so a 412 can be reloaded).
Future<void> _persistLabels(BuildContext context, WidgetRef ref) async {
  try {
    await ref.read(filterWheelLabelsProvider.notifier).persistToServer();
    // #1298 — a manual wheel's slots are these labels: re-read so the card
    // above shows the new names straight away.
    final wheel = ref.read(filterWheelProvider).asData?.value;
    if (wheel != null && wheel.manual) {
      unawaited(ref.read(filterWheelProvider.notifier).refresh());
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e is SectionNotLoadedException || e is SectionConflictException
                ? e.toString()
                : friendlyError(
                    context.l10n,
                    e,
                    action: context.l10n.actionSaveSlotLabels,
                  ),
          ),
        ),
      );
    }
  }
}

/// Calibrate the wheel's focus offsets: every named filter but a dark, from
/// the reference (the autofocus filter, else L or Lum, else the lowest), then
/// the results to save or discard. The daemon refuses a start it can't run
/// (a plan or focus routine running, no camera or absolute focuser) and says
/// why.
class _FocusOffsetsSection extends ConsumerWidget {
  final List<FilterSlot> slots;
  const _FocusOffsetsSection({required this.slots});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final live = ref.watch(filterOffsetCalibrationProvider);
    final notifier = ref.read(filterOffsetCalibrationProvider.notifier);
    final cal = live.calibration;
    final running = live.isRunning;
    final picks = defaultOffsetPicks(slots);
    final reference = offsetReference(
        slots, picks, ref.watch(autofocusSettingsProvider.select((s) => s.value?.afFilter)) ?? '');
    final all = {...picks, ?reference}.toList()..sort();
    final theme = Theme.of(context).textTheme;
    final dim = theme.bodySmall?.copyWith(color: AraColors.textSecondary);
    String rowValue(FilterOffsetRow r) => r.isMeasured
        ? '${simpleSigned(r.offset!)} · ${l.focusFitR2} ${r.rSquared == null ? '–' : l.decimal(r.rSquared!, 2)}'
            ' · ${l.focusOffsetsColPrevious} ${simpleSigned(r.previousOffset)}'
        : r.isFailed
            ? '${l.focusOffsetsRowFailed}${r.failureReason == null ? '' : ': ${r.failureReason}'}'
            : running
                ? l.focusOffsetsRowPending
                : l.focusOffsetsRowSkipped;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSectionHeader(
          l.focusOffsetsTitle,
          trailing: running
              ? OutlinedButton(
                  key: const Key('settings-offsets-cancel'),
                  onPressed: live.busy ? null : notifier.cancel,
                  child: Text(l.focusOffsetsCancel),
                )
              : OutlinedButton(
                  key: const Key('settings-offsets-start'),
                  onPressed: live.busy || reference == null || all.length < 2
                      ? null
                      : () => notifier.start(all),
                  child: Text(l.focusOffsetsStart),
                ),
        ),
        if (cal == null)
          Text(
            reference == null || all.length < 2
                ? l.focusOffsetsPickOne
                : l.focusOffsetsReference(
                    slots.firstWhere((s) => s.position == reference).name),
            style: dim,
          )
        else ...[
          if (running)
            Text(
              cal.currentName == null
                  ? l.focusOffsetsStarting
                  : l.focusOffsetsMeasuring(cal.currentName!, cal.runIndex, cal.runCount),
            )
          else if (cal.state == 'cancelled')
            Text(l.focusOffsetsStopped, style: dim)
          else if (cal.state == 'failed')
            Text(cal.reason ?? l.focusOffsetsFailed,
                style: const TextStyle(color: AraColors.errorText)),
          for (final r in cal.filters)
            SettingsRow(label: r.name.isEmpty ? l.deviceSlot(r.position) : r.name, value: rowValue(r)),
          if (cal.driftWarning && cal.referenceFirstPosition != null && cal.referenceSecondPosition != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AraSpace.s8,
              children: [
                const Icon(Icons.warning_amber_rounded, size: 18, color: AraColors.accentWarning),
                Expanded(
                  child: Text(
                    l.focusOffsetsDrift(
                        (cal.referenceSecondPosition! - cal.referenceFirstPosition!).abs(), cal.cfzSteps ?? 0),
                    style: const TextStyle(color: AraColors.accentWarning),
                  ),
                ),
              ],
            ),
          if (cal.isComplete && !live.saved)
            Wrap(
              spacing: AraSpace.s8,
              children: [
                FilledButton(
                  key: const Key('settings-offsets-save'),
                  onPressed: live.busy ? null : notifier.save,
                  child: Text(l.focusOffsetsSave),
                ),
                OutlinedButton(
                  key: const Key('settings-offsets-discard'),
                  onPressed: live.busy ? null : notifier.discard,
                  child: Text(l.focusOffsetsDiscard),
                ),
              ],
            )
          else if (!running && !live.saved)
            OutlinedButton(
              key: const Key('settings-offsets-discard'),
              onPressed: live.busy ? null : notifier.discard,
              child: Text(l.focusOffsetsDiscard),
            ),
          if (live.saved) Text(l.focusOffsetsSaved, style: dim),
        ],
        if (live.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(friendlyError(l, live.error!, action: l.focusOffsetsStart.toLowerCase()),
                style: const TextStyle(color: AraColors.errorText)),
          ),
      ],
    );
  }
}
