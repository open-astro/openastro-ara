import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../screens/simple/simple_rig_setup_sheet.dart'
    show RigSetupItem, rigSetupItems, rigSetupProgressText;
import '../state/alarm/local_emergency_stop_state.dart';
import '../state/rig_setup_state.dart';
import '../state/saved_server_state.dart';
import '../state/settings/settings_nav.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';
import 'guider/guide_darks_view.dart';

/// Gap 2 of ADR 0027: what a new rig still needs, in Standard. The same items
/// as Simple Mode's Rig setup sheet (#1562), each open one with a button to
/// Standard's own page that fixes it: the site, the telescope and camera
/// numbers, the guider's page for its guide scope and its calibration.
/// Guide darks open their build in a dialog over [context].
void openStandardRigSetupFix(
  BuildContext context,
  WidgetRef ref,
  RigSetupGap gap,
) {
  if (gap == RigSetupGap.guideDarks) {
    showGuideDarksDialog(context);
    return;
  }
  openSettingsPanel(ref, switch (gap) {
    RigSetupGap.site => 'safety.site',
    RigSetupGap.mainOptics => 'img.optics',
    RigSetupGap.guideScope ||
    RigSetupGap.guiderCalibration ||
    RigSetupGap.guideDarks => 'eq.guider',
  });
}

/// The fix's words in Standard: its guider page, not Simple's Guider mode.
String _action(AppLocalizations l10n, RigSetupItem item) =>
    item.gap == RigSetupGap.guiderCalibration
    ? l10n.rigSetupGuiderAction
    : item.action;

/// The list itself: a heading with the count, then a line per item, a tick
/// and Done when it is done, else what is missing and its fix. [compact]: the
/// Checklist's narrow column, where the fix goes under the words. Nothing
/// while the facts are not trusted or nothing is missing ([onlyMissing]).
class RigSetupList extends ConsumerWidget {
  const RigSetupList({
    super.key,
    required this.onFix,
    this.compact = false,
    this.onlyMissing = false,
    this.padding = EdgeInsets.zero,
  });

  final ValueChanged<RigSetupGap> onFix;

  /// Around the list, when there is one.
  final EdgeInsets padding;
  final bool compact;

  /// Draw nothing once every item is done (the Checklist's place).
  final bool onlyMissing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final facts = ref.watch(rigSetupFactsProvider);
    if (facts == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final items = rigSetupItems(l10n, facts);
    if (onlyMissing && items.every((i) => i.missing == null)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final list = Column(
      key: Key(compact ? 'rig-setup-checklist' : 'rig-setup-list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: compact ? AraSpace.s8 : AraSpace.s12,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  l10n.rigSetupTitle,
                  style: compact
                      ? theme.textTheme.titleSmall
                      : theme.textTheme.titleMedium,
                ),
              ),
            ),
            Text(
              rigSetupProgressText(l10n, items),
              style: theme.textTheme.bodySmall?.copyWith(
                color: AraColors.textSecondary,
              ),
            ),
          ],
        ),
        if (!compact)
          Text(
            l10n.rigSetupIntro,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: AraColors.textSecondary,
            ),
          ),
        for (final item in items)
          _Line(
            item: item,
            action: _action(l10n, item),
            compact: compact,
            onFix: () => onFix(item.gap),
          ),
      ],
    );
    return Padding(padding: padding, child: list);
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.item,
    required this.action,
    required this.compact,
    required this.onFix,
  });

  final RigSetupItem item;
  final String action;
  final bool compact;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final missing = item.missing;
    final done = missing == null;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.label,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        if (missing != null)
          Text(
            missing,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AraColors.textSecondary,
            ),
          ),
      ],
    );
    final button = done
        ? null
        : OutlinedButton(
            key: Key('rig-setup-${item.id}-action'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AraColors.accentWarning,
              side: const BorderSide(color: AraColors.accentWarning),
              minimumSize: const Size(0, 36),
            ),
            onPressed: onFix,
            child: Text(action),
          );
    final row = Row(
      key: Key('rig-setup-${item.id}-${done ? 'done' : 'missing'}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AraSpace.s8,
      children: [
        Icon(
          done ? Icons.check_circle : Icons.radio_button_unchecked,
          size: 20,
          color: done ? AraColors.accentConnected : AraColors.textSecondary,
        ),
        Expanded(
          child: compact && button != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AraSpace.s8,
                  children: [words, button],
                )
              : words,
        ),
        if (done)
          Text(
            l10n.rigSetupItemDone,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AraColors.accentConnected,
            ),
          )
        else if (!compact)
          button!,
      ],
    );
    if (done) return row;
    // A missing fact and its fix in one amber box, as in Simple Mode.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AraColors.accentWarning.withValues(alpha: 0.10),
        border: Border.all(
          color: AraColors.accentWarning.withValues(alpha: 0.45),
        ),
        borderRadius: BorderRadius.circular(AraRadius.container),
      ),
      child: Padding(padding: const EdgeInsets.all(AraSpace.s8), child: row),
    );
  }
}

/// Standard's Rig setup window: the list, where it also stays (the top of
/// Checklist), and Not now, which keeps it closed for this rig on this device.
/// A fix closes it and opens its page. It closes by itself once nothing is
/// missing, or the facts can no longer be trusted (the link dropped).
class RigSetupWindow extends ConsumerWidget {
  const RigSetupWindow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    ref.listen(rigSetupFactsProvider, (_, facts) {
      if (facts == null || rigSetupGaps(facts).isEmpty) {
        Navigator.of(context).maybePop();
      }
    });
    final facts = ref.watch(rigSetupFactsProvider);
    final count = facts == null ? 0 : rigSetupItems(l10n, facts).length;
    return AlertDialog(
      key: const Key('rig-setup-window'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: RigSetupList(
            onFix: (gap) {
              final navigator = Navigator.of(context);
              navigator.pop();
              openStandardRigSetupFix(navigator.context, ref, gap);
            },
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        Text(
          l10n.rigSetupAlsoInChecklist(count),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: AraColors.textSecondary),
        ),
        TextButton(
          key: const Key('rig-setup-not-now'),
          onPressed: () {
            Navigator.of(context).pop();
            ref.read(rigSetupDismissedProvider.notifier).dismiss();
          },
          child: Text(l10n.rigSetupNotNow),
        ),
      ],
    );
  }
}

/// Opens [RigSetupWindow] by itself in Standard, as Simple Mode opens its
/// sheet: once per shell per rig, while something is missing and Not now was
/// not chosen for this rig on this device. Draws nothing.
class RigSetupAutoOpen extends ConsumerStatefulWidget {
  const RigSetupAutoOpen({super.key});

  @override
  ConsumerState<RigSetupAutoOpen> createState() => _RigSetupAutoOpenState();
}

class _RigSetupAutoOpenState extends ConsumerState<RigSetupAutoOpen> {
  final _opened = <String>{};

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      rigSetupGapsProvider,
      (_, _) => _autoOpen(),
      fireImmediately: true,
    );
    ref.listenManual(rigSetupDismissedProvider, (_, _) => _autoOpen());
  }

  void _autoOpen() {
    final key = rigSetupRigKey(ref.read(activeServerProvider));
    if (key == null || _opened.contains(key)) return;
    if (ref.read(rigSetupDismissedProvider).value != false) return;
    if (ref.read(rigSetupGapsProvider).isEmpty) return;
    _opened.add(key);
    // A frame late: this can fire while the tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await ref.read(emergencyStopHeldProvider.notifier).released();
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (_) => const RigSetupWindow(),
      );
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
