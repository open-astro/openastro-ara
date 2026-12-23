import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../models/profile_draft.dart';
import 'wizard/profile_edit.dart';

/// State for the §37 setup wizard — current step (1-18) + the working
/// ProfileDraft + skipped flag bookkeeping. Per-screen forms in Phase 12b
/// follow-ups will read/mutate ProfileDraft through `ref.read`.
class WizardController extends Notifier<WizardState> {
  @override
  WizardState build() => WizardState(step: 1, draft: ProfileDraft());

  /// Edit a saved profile with these steps, from the review page. Called before
  /// the wizard opens.
  void startEdit(ProfileEditSession session) => state = WizardState(
    step: ProfileWizard.totalSteps,
    draft: session.draft,
    edit: session,
  );

  void next() {
    if (state.step < ProfileWizard.totalSteps) {
      state = state.copyWith(step: state.step + 1);
      _resetStepValidity();
    }
  }

  void back() {
    if (state.step > 1) {
      state = state.copyWith(step: state.step - 1);
      _resetStepValidity();
    }
  }

  void skipCurrent() {
    state.draft.skippedScreens.add(state.step);
    if (state.step < ProfileWizard.totalSteps) {
      next();
    } else {
      // On the last step, `next()` is a no-op, so explicitly emit a new
      // state to notify listeners that `skippedScreens` mutated and the
      // skipped-banner needs to render.
      state = state.copyWith();
    }
  }

  void jumpTo(int step) {
    // `clamp` returns `num`; copyWith expects `int`. Explicit toInt() so
    // static analysis is happy.
    final clamped = step.clamp(1, ProfileWizard.totalSteps).toInt();
    state = state.copyWith(step: clamped);
    _resetStepValidity();
  }

  // A freshly-shown screen starts valid; it re-marks itself invalid via
  // [wizardStepValidProvider] if one of its fields is out of range. Reset on
  // every navigation so a non-validated screen never inherits the prior
  // screen's invalid flag and disables Next.
  void _resetStepValidity() {
    state.edit?.restoreBlanks();
    ref.read(wizardStepValidProvider.notifier).setValid(true);
  }

  /// Save & Exit per §37 — the caller persists the partial draft to the
  /// profile store. The state stays put; the wizard host pops back to the
  /// previous screen.
  ///
  /// Returns the **live** draft object (not a copy): `saveWizardProfile` stamps
  /// `savedProfileId` onto it so a retry after a partial save re-uses the same
  /// profile. The name makes that contract explicit at the call site.
  ProfileDraft liveDraft() => state.draft;
}

class WizardState {
  final int step;
  final ProfileDraft draft;

  /// The saved profile being edited, whose [draft] this is. Null: the wizard
  /// sets up a new one.
  final ProfileEditSession? edit;

  const WizardState({required this.step, required this.draft, this.edit});

  WizardState copyWith({int? step, ProfileDraft? draft}) =>
      WizardState(step: step ?? this.step, draft: draft ?? this.draft, edit: edit);
}

final wizardControllerProvider =
    NotifierProvider.autoDispose<WizardController, WizardState>(
        WizardController.new);

/// Whether the current wizard screen's inline field validation currently passes.
/// A validated screen (the capture-setup screens — plate-solve, autofocus,
/// imaging defaults, safety, site) calls [WizardStepValid.setValid] false while
/// one of its fields shows an inline error; [WizardShell] disables Next / Save
/// Profile until it's true. The [WizardController] resets it to true on every
/// step change. Any new screen that adds field validation should publish here.
class WizardStepValid extends Notifier<bool> {
  @override
  bool build() => true;
  void setValid(bool valid) => state = valid;
}

final wizardStepValidProvider =
    NotifierProvider.autoDispose<WizardStepValid, bool>(WizardStepValid.new);

/// Static wizard catalog so the shell can look up screen metadata + the
/// stage progress label without per-screen widgets being instantiated.
class ProfileWizard {
  static const int totalSteps = 5;

  /// §76.2 — the five Wizard 2.0 screens. Device facts are read from Alpaca
  /// on the "Your equipment" screen (never asked); everything the old 17-step
  /// wizard collected beyond real decisions now defaults and lives in Options.
  ///
  /// 1-based step → (stage number, stage label, screen title)
  static final Map<int, WizardStepInfo> steps = <int, WizardStepInfo>{
    1: WizardStepInfo(stage: 1, stageLabel: (l) => l.wizardStageWelcome, title: (l) => l.wizardTitleBasics),
    2: WizardStepInfo(stage: 2, stageLabel: (l) => l.wizardStageConnect, title: (l) => l.wizardTitleConnect),
    3: WizardStepInfo(stage: 3, stageLabel: (l) => l.wizardStageEquipment, title: (l) => l.wizardStageEquipment),
    4: WizardStepInfo(stage: 4, stageLabel: (l) => l.wizardStageGuiding, title: (_) => 'OpenAstro Guider'), // l10n-ok
    5: WizardStepInfo(stage: 5, stageLabel: (l) => l.wizardStageDone, title: (l) => l.wizardTitleReview),
  };
}

class WizardStepInfo {
  final int stage;
  final String Function(AppLocalizations) stageLabel;
  final String Function(AppLocalizations) title;
  const WizardStepInfo({
    required this.stage,
    required this.stageLabel,
    required this.title,
  });
}
