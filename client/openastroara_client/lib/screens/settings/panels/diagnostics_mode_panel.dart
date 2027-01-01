import 'package:material_ui/material_ui.dart';
import '../../../util/friendly_error.dart';
import '../../../l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/settings/diagnostics_mode_state.dart';
import '../../../state/settings/loaded_section.dart';
import '../../../theme/ara_colors.dart';
import '../../../widgets/settings/section_panel.dart';

/// §51 diagnostics mode picker. Phase 12h.6j added the daemon round-
/// trip. Unlike the other settings panels (which use a Save button),
/// this picker auto-saves on each radio-button tap — the UX expectation
/// for single-choice radios is "I tapped it, it's set." A failed PUT
/// shows a snackbar and the radio goes back to the rig's value; a 412
/// keeps the choice under the conflict banner (ADR 0015 rule 6).
class DiagnosticsModePanel extends ConsumerStatefulWidget {
  const DiagnosticsModePanel({super.key});

  @override
  ConsumerState<DiagnosticsModePanel> createState() =>
      _DiagnosticsModePanelState();
}

class _DiagnosticsModePanelState extends ConsumerState<DiagnosticsModePanel>
    with SectionPanel {
  @override
  List<PanelSection> get sections => [diagnosticsModeProvider];

  Future<void> _selectAndSave(DiagnosticsMode mode) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      await ref.read(diagnosticsModeProvider.notifier).replaceAndSave(mode);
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

  @override
  Widget build(BuildContext context) {
    final gate = sectionGate();
    if (gate != null) return gate;
    final selected = ref.watch(diagnosticsModeProvider).value!;
    final l10n = context.l10n;
    final notActedOn = l10n.settingNotActedOn(l10n.settingInsteadCritical);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        ?sectionConflict(),
        _ModeOption(
          label: l10n.criticalNotifyOnly,
          description: l10n.criticalNotifyOnlyHint,
          selected: selected == DiagnosticsMode.notifyOnly,
          onTap: () => _selectAndSave(DiagnosticsMode.notifyOnly),
        ),
        // Nothing on the rig acts on these two (#2466).
        _ModeOption(
          label: l10n.criticalPause,
          description: notActedOn,
          selected: selected == DiagnosticsMode.pauseOnCritical,
          onTap: null,
        ),
        _ModeOption(
          label: l10n.criticalAbort,
          description: notActedOn,
          selected: selected == DiagnosticsMode.abortOnCritical,
          onTap: null,
        ),
      ],
    );
  }
}

class _ModeOption extends StatelessWidget {
  final String label;
  final String description;
  final bool selected;

  /// Null: the choice cannot be made.
  final VoidCallback? onTap;

  const _ModeOption({
    required this.label,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AraColors.bgPanel,
            border: Border.all(
              color: selected ? AraColors.selectionBg : AraColors.border,
              width: selected ? 2 : 1,
            ),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: selected
                    ? AraColors.selectionBg
                    : AraColors.textSecondary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: onTap == null ? AraColors.textSecondary : null,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AraColors.textSecondary,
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
  }
}
