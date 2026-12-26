import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/profile_draft.dart'
    show ClearableField, MeridianFlipBehavior, ProfileDraft;
import '../../state/profile_management_state.dart';
import '../../state/settings/rig_setup_state.dart';
import '../../state/settings/safety_policies_state.dart';
import '../../theme/ara_colors.dart';
import 'wizard_form_kit.dart';
import 'wizard_save.dart' show meridianFlipOf;

/// What the rig holds of the choices in steps 2 and 3. A new profile starts as
/// a copy of it, so a field nobody touched shows it.
typedef WizardRigValues = ({
  SafetyPolicies safety,

  /// Null: the rig's software is too old to have it.
  RigSetup? setup,
});

/// Null: no rig. One try: the fields work without it.
final wizardRigValuesProvider = FutureProvider.autoDispose<WizardRigValues?>((
  ref,
) async {
  final api = ref.watch(profileApiProvider);
  if (api == null) return null;
  final (safety, setup) = await (
    api.getSafetySection(),
    readRigSetup(api),
  ).wait;
  return (safety: safety.value, setup: setup?.value);
}, retry: (_, _) => null);

/// 350, not 350.0.
String plainNumber(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

String rotatorLimitsText(AppLocalizations l, RotatorLimitsProblem problem) =>
    switch (problem) {
      RotatorLimitsProblem.oneMissing => l.rigRotatorOneMissing,
      RotatorLimitsProblem.outOfBounds => l.rigRotatorOutOfBounds,
      RotatorLimitsProblem.sameAngle => l.rigRotatorSameAngle,
      RotatorLimitsProblem.fullTurn => l.rigRotatorFullTurn,
    };

/// A quiet line between fields.
class WizardNote extends StatelessWidget {
  const WizardNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
    ),
  );
}

/// What the mount does at the meridian. Shows the rig's own choice until the
/// user makes one.
class MeridianFlipField extends StatefulWidget {
  const MeridianFlipField({super.key, required this.draft, required this.saved});
  final ProfileDraft draft;

  /// Null: the rig has not told.
  final SafetyPolicies? saved;

  @override
  State<MeridianFlipField> createState() => _MeridianFlipFieldState();
}

class _MeridianFlipFieldState extends State<MeridianFlipField> {
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final mount = widget.draft.mount;
    final value =
        mount.meridianFlip ??
        switch (widget.saved) {
          final saved? => meridianFlipOf(saved),
          null => null,
        };
    return WizardDropdown<MeridianFlipBehavior?>(
      label: l.wizardReviewRowFlip,
      value: value,
      entries: [
        DropdownMenuEntry(
          value: MeridianFlipBehavior.auto,
          label: l.wizardReviewFlipAuto,
        ),
        DropdownMenuEntry(
          value: MeridianFlipBehavior.prompt,
          label: l.wizardReviewFlipPrompt,
        ),
        DropdownMenuEntry(
          value: MeridianFlipBehavior.never,
          label: l.wizardReviewFlipNever,
        ),
      ],
      helperText: switch (value) {
        MeridianFlipBehavior.auto => l.wizardFlipAutoNote,
        MeridianFlipBehavior.prompt => l.wizardFlipPromptNote,
        MeridianFlipBehavior.never => l.wizardFlipNeverNote,
        null => l.wizardFlipUnknownNote,
      },
      warning: value == MeridianFlipBehavior.never,
      onChanged: (v) => setState(() => mount.meridianFlip = v),
    );
  }
}

/// Seconds to wait after a slew. The draft keeps the last good entry; [onError]
/// tells the step whether what stands here now can be saved.
class SettleTimeField extends StatefulWidget {
  const SettleTimeField({
    super.key,
    required this.draft,
    required this.saved,
    required this.onError,
  });
  final ProfileDraft draft;
  final RigSetup? saved;
  final ValueChanged<bool> onError;

  @override
  State<SettleTimeField> createState() => _SettleTimeFieldState();
}

class _SettleTimeFieldState extends State<SettleTimeField> {
  static const _field = ClearableField.settleTimeAfterSlew;
  bool _bad = false;

  void _typed(String text) {
    final draft = widget.draft;
    final seconds = context.l10n.readWhole(text);
    final empty = text.trim().isEmpty;
    final bad = !empty && (seconds == null || !settleSecondsAllowed(seconds));
    if (empty) {
      draft.mount.settleTimeAfterSlew = null;
      draft.clearedFields.add(_field);
    } else if (!bad) {
      draft.mount.settleTimeAfterSlew = Duration(seconds: seconds!);
      draft.clearedFields.remove(_field);
    }
    setState(() => _bad = bad);
    widget.onError(bad);
  }

  @override
  void dispose() {
    if (_bad) widget.onError(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final draft = widget.draft;
    return WizardTextField(
      key: const ValueKey('details-mount-settle'),
      label: l.rigSettleLabel,
      initialValue:
          (draft.mount.settleTimeAfterSlew?.inSeconds ??
                  (draft.clearedFields.contains(_field)
                      ? null
                      : widget.saved?.slewSettleSeconds))
              ?.toString(),
      helperText: l.rigSettleNote,
      errorText: _bad ? l.rigSettleRange(RigSetup.maxSettleSeconds) : null,
      keyboardType: TextInputType.number,
      inputFormatters: WizardInput.unsignedInt,
      onChanged: _typed,
    );
  }
}

/// The rotator's two limits: a pair, so the draft takes both or neither.
class RotatorLimitFields extends StatefulWidget {
  const RotatorLimitFields({
    super.key,
    required this.draft,
    required this.saved,
    required this.onError,
  });
  final ProfileDraft draft;
  final RigSetup? saved;
  final ValueChanged<bool> onError;

  @override
  State<RotatorLimitFields> createState() => _RotatorLimitFieldsState();
}

class _RotatorLimitFieldsState extends State<RotatorLimitFields> {
  static const _field = ClearableField.rotatorLimits;
  late String _min;
  late String _max;
  RotatorLimitsProblem? _problem;

  @override
  void initState() {
    super.initState();
    final draft = widget.draft;
    final r = draft.rotator;
    final chosen =
        r.minAngleDeg != null ||
        r.maxAngleDeg != null ||
        draft.clearedFields.contains(_field);
    String text(double? v) => v == null ? '' : plainNumber(v);
    _min = text(chosen ? r.minAngleDeg : widget.saved?.rotatorMinDeg);
    _max = text(chosen ? r.maxAngleDeg : widget.saved?.rotatorMaxDeg);
  }

  void _typed() {
    final draft = widget.draft;
    double? angle(String text) => text.trim().isEmpty
        ? null
        : context.l10n.readNumber(text, max: 360) ?? double.nan; // "-" is no angle yet
    final min = angle(_min), max = angle(_max);
    final problem = rotatorLimitsProblem(min, max);
    if (problem == null) {
      draft.rotator
        ..minAngleDeg = min
        ..maxAngleDeg = max;
      min == null
          ? draft.clearedFields.add(_field)
          : draft.clearedFields.remove(_field);
    }
    setState(() => _problem = problem);
    widget.onError(problem != null);
  }

  @override
  void dispose() {
    if (_problem != null) widget.onError(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    const keyboard = TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WizardNote(l.rigRotatorNote),
        WizardTextField(
          key: const ValueKey('details-rotator-min'),
          label: l.rigRotatorMin,
          initialValue: _min,
          keyboardType: keyboard,
          inputFormatters: WizardInput.signedDecimal,
          onChanged: (v) {
            _min = v;
            _typed();
          },
        ),
        WizardTextField(
          key: const ValueKey('details-rotator-max'),
          label: l.rigRotatorMax,
          initialValue: _max,
          errorText: switch (_problem) {
            final problem? => rotatorLimitsText(l, problem),
            null => null,
          },
          keyboardType: keyboard,
          inputFormatters: WizardInput.signedDecimal,
          onChanged: (v) {
            _max = v;
            _typed();
          },
        ),
      ],
    );
  }
}
