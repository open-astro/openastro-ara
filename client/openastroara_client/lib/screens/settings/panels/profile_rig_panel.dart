import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../../state/settings/panel_save_registry.dart';
import '../../../state/settings/rig_setup_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../widgets/settings/editable_field.dart';
import '../../../widgets/settings/section_panel.dart';
import '../../wizard/wizard_rig_fields.dart' show plainNumber, rotatorLimitsText;

/// What the rig must know that no device reports: the settle time after a
/// slew, the rotator limits and the AlpacaBridge address (profile section
/// `rig-setup`). Saved from the header, like every other page.
class ProfileRigPanel extends ConsumerStatefulWidget {
  const ProfileRigPanel({super.key});

  @override
  ConsumerState<ProfileRigPanel> createState() => _ProfileRigPanelState();
}

class _ProfileRigPanelState extends ConsumerState<ProfileRigPanel>
    with PanelSaveRegistration, SectionPanel {
  String? _lastError;

  @override
  List<PanelSection> get sections => [rigSetupProvider];

  /// What the rig would refuse, in the user's words. Null: it can be saved.
  String? _problem(RigSetup v) =>
      switch (rotatorLimitsProblem(v.rotatorMinDeg, v.rotatorMaxDeg)) {
        final problem? => rotatorLimitsText(context.l10n, problem),
        null =>
          bridgeAddressAllowed(v.bridgeAddress)
              ? null
              : context.l10n.rigBridgeBad,
      };

  @override
  Future<void> panelSave() async {
    final v = ref.read(rigSetupProvider).value;
    final problem = v == null ? null : _problem(v);
    if (problem != null) {
      // The fields say so too; they may be out of sight.
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(problem)));
      return;
    }
    setState(() => _lastError = null);
    final error = await saveSections();
    if (mounted) setState(() => _lastError = error);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final gate = sectionGate();
    if (gate != null) {
      return rigIsTooOldForSetup(ref.watch(rigSetupProvider).lastFailure)
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Text(l.rigSetupTooOld),
            )
          : gate;
    }
    final v = ref.watch(rigSetupProvider).value!;
    final n = ref.read(rigSetupProvider.notifier);
    RigSetup now() => ref.read(rigSetupProvider).value!;
    double? degrees(String text) => l.readNumber(text, max: 360);
    String angle(double? deg) => deg == null ? '' : plainNumber(deg);
    final dim = Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(color: AraColors.textSecondary);
    // Empty is an answer here. Anything that is no number leaves the value.
    void number<T>(
      String text,
      T? Function(String) parse,
      void Function(T?) set,
    ) {
      final t = text.trim();
      final value = parse(t);
      if (t.isEmpty || value != null) set(value);
    }

    Widget note(String text, {bool error = false}) => Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Text(
        text,
        style: error
            ? TextStyle(color: Theme.of(context).colorScheme.error)
            : dim,
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        ?sectionConflict(),
        EditableNumberRow(
          label: l.rigSettleLabel,
          helpKey: 'profile.rig.settle',
          currentValue: v.slewSettleSeconds?.toString() ?? '',
          getCanonical: () => now().slewSettleSeconds?.toString() ?? '',
          parse: (s) => number(s, int.tryParse, n.setSettle),
        ),
        note(l.rigSettleNote),
        const SizedBox(height: 16),
        EditableNumberRow(
          label: l.rigRotatorMin,
          helpKey: 'profile.rig.rotator_limits',
          currentValue: angle(v.rotatorMinDeg),
          getCanonical: () => angle(now().rotatorMinDeg),
          parse: (s) => number(s, degrees, n.setRotatorMin),
        ),
        EditableNumberRow(
          label: l.rigRotatorMax,
          helpKey: 'profile.rig.rotator_limits',
          currentValue: angle(v.rotatorMaxDeg),
          getCanonical: () => angle(now().rotatorMaxDeg),
          parse: (s) => number(s, degrees, n.setRotatorMax),
        ),
        if (rotatorLimitsProblem(v.rotatorMinDeg, v.rotatorMaxDeg)
            case final problem?)
          note(rotatorLimitsText(l, problem), error: true),
        note(l.rigRotatorNote),
        const SizedBox(height: 16),
        EditableTextRow(
          label: l.wizardDiscoveryAddressLabel,
          helpKey: 'profile.rig.bridge',
          currentValue: v.bridgeAddress ?? '',
          getCanonical: () => now().bridgeAddress ?? '',
          parse: n.setBridge,
        ),
        if (!bridgeAddressAllowed(v.bridgeAddress))
          note(l.rigBridgeBad, error: true),
        note(l.rigBridgeNote),
        if (_lastError case final error?) ...[
          const SizedBox(height: 24),
          note(error, error: true),
        ],
      ],
    );
  }
}
