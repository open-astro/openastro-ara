import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/filter_wheel_status.dart';
import '../../state/equipment/filter_wheel_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';

/// #1298 — the Equipment card body for the driverless manual filter wheel.
///
/// Nothing moves on its own, so the slot list answers one question: which
/// filter is in the train right now? Tapping a row reports it installed. A
/// hand swap the daemon is waiting for (a run's filter change, or one asked
/// for from the Imaging tab) shows as a card on top with a confirm button.
class ManualFilterWheelBody extends ConsumerStatefulWidget {
  final FilterWheelStatus status;

  const ManualFilterWheelBody({super.key, required this.status});

  @override
  ConsumerState<ManualFilterWheelBody> createState() =>
      _ManualFilterWheelBodyState();
}

class _ManualFilterWheelBodyState extends ConsumerState<ManualFilterWheelBody> {
  bool _busy = false;

  Future<void> _run(
    Future<bool> Function(FilterWheelNotifier n) action,
    String failure,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    final l10n = context.l10n;
    void sayFailed(String why) => messenger.showSnackBar(
      SnackBar(
        content: Text('$failure: $why'),
        backgroundColor: AraColors.accentError,
      ),
    );
    try {
      if (!await action(ref.read(filterWheelProvider.notifier))) {
        sayFailed(l10n.filterDropdownBusy);
      }
    } catch (e) {
      sayFailed(failureReason(l10n, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final current = status.current;
    final pending = status.isAwaitingUser ? status.pending : null;
    final secondary = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: AraColors.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(context.l10n.manualWheelInstalled)),
            Text(current?.name ?? context.l10n.guiderStateUnknown),
          ],
        ),
        if (pending != null) ...[
          const SizedBox(height: 12),
          ManualSwapCard(
            target: pending.name,
            current: current?.name,
            busy: _busy,
            onDone: () => _run(
              (n) => n.reportInstalled(pending.position),
              context.l10n.filterSwapCouldntConfirm,
            ),
            onCancel: () => _run(
              (n) => n.cancelManualSwap(),
              context.l10n.filterSwapCouldntCancel,
            ),
          ),
        ],
        const Divider(height: 20, color: AraColors.border),
        if (status.slots.isEmpty)
          Text(context.l10n.manualWheelNoFilters)
        else ...[
          Text(
            current == null
                ? context.l10n.manualWheelTap
                : context.l10n.manualWheelSwapped,
            style: secondary,
          ),
          const SizedBox(height: 4),
          for (final slot in status.slots)
            ListTile(
              key: ValueKey('manual-slot-${slot.position}'),
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              title: Text(slot.name),
              trailing: slot.position == status.currentSlot
                  ? const Icon(
                      Icons.check_circle,
                      size: 20,
                      color: AraColors.accentConnected,
                    )
                  : null,
              enabled: !_busy,
              onTap: slot.position == status.currentSlot
                  ? null
                  : () => _run(
                      (n) => n.reportInstalled(slot.position),
                      context.l10n.filterSwapCouldntConfirm,
                    ),
            ),
        ],
      ],
    );
  }
}

/// The "install the X filter" call to action, shared by the Equipment card
/// and the app-wide prompt.
class ManualSwapCard extends StatelessWidget {
  final String target;
  final String? current;
  final bool busy;
  final VoidCallback onDone;
  final VoidCallback onCancel;

  const ManualSwapCard({
    super.key,
    required this.target,
    required this.current,
    required this.busy,
    required this.onDone,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AraColors.accentWarning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AraColors.accentWarning),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.filterSwapInstall(target),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(manualSwapDetail(context.l10n, target, current)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: busy ? null : onDone,
                child: Text(context.l10n.filterSwapIsIn(target)),
              ),
              TextButton(
                onPressed: busy ? null : onCancel,
                child: Text(context.l10n.filterSwapCancel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One sentence explaining a pending hand swap.
String manualSwapDetail(AppLocalizations l, String target, String? current) =>
    current == null
    ? l.filterSwapDetail(target)
    : l.filterSwapDetailFrom(current, target);
