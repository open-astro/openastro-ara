import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/profile_draft.dart';
import '../../models/server.dart';
import '../../services/pending_profile_draft_service.dart';
import '../../services/profile_api.dart';
import '../../state/guider/guide_darks_state.dart';
import '../../state/guider/guider_equipment_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/pending_profile_drafts_state.dart';
import '../../state/profile_management_state.dart';
import '../../state/saved_server_state.dart';
import '../../state/sky_atlas/data_manager_state.dart';
import '../../state/wizard/profile_edit.dart';
import '../../state/wizard_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';
import 'profile_editor.dart';
import 'wizard_equipment_apply.dart';
import '../../state/settings/migrated_sections.dart';
import 'wizard_save.dart';
import 'wizard_screens.dart';
import '../../widgets/adaptive_controls.dart';
import '../../widgets/profile/profile_import_flow.dart'
    show runWithBlockingSpinner;
import '../../widgets/guider/guide_darks_view.dart' show GuideDarksFlow;

/// §37 wizard host. Renders progress bar + current screen + nav bar.
/// Launched from "Add a Profile" / "Run Wizard Again" or first-run when no
/// profile exists. Calls `onComplete` with the final ProfileDraft when the
/// user hits Save Profile on Screen 18 (or Save & Exit at any point).
class WizardShell extends ConsumerStatefulWidget {
  final void Function(ProfileDraftSnapshot snapshot)? onComplete;

  /// Builds the [ProfileApi] used to persist the profile. Defaults to the real
  /// `ProfileApi.new`; widget tests inject a fake so the Save flow (spinner,
  /// double-tap guard, navigation) can be exercised without a live daemon.
  final ProfileApi Function(AraServer server)? createApi;

  const WizardShell({super.key, this.onComplete, this.createApi});

  @override
  ConsumerState<WizardShell> createState() => _WizardShellState();
}

class _WizardShellState extends ConsumerState<WizardShell> {
  // Guards the brief async window between the Save tap and the blocking spinner
  // mounting: without it a rapid double-tap launches two concurrent saves that
  // race-write all four sections. Stays true until the save settles.
  bool _isSaving = false;

  // §76.2 S4 — when a darks build was kicked off at Finish, the wizard stays
  // open on a Done view with the §63.8 live progress instead of popping (the
  // user can still leave any time; the build runs daemon-side).
  bool _showDone = false;
  List<String> _finishNotes = const [];

  /// Why the last Save of an edit stopped. Said on the review page itself: a
  /// message over the page covers its button on a phone, and outlives a second
  /// Save that works.
  String? _editProblem;

  @override
  Widget build(BuildContext context) {
    if (_showDone) {
      return WizardDoneView(
        notes: _finishNotes,
        onFinish: () {
          final draft = ref.read(wizardControllerProvider).draft;
          Navigator.of(context).pop();
          widget.onComplete?.call(ProfileDraftSnapshot(draft));
        },
      );
    }
    final state = ref.watch(wizardControllerProvider);
    final controller = ref.read(wizardControllerProvider.notifier);
    // Gate Next / Save Profile on the current screen's inline validation (set by
    // the validated screens; reset to true by the controller on each step).
    final stepValid = ref.watch(wizardStepValidProvider);
    final info = ProfileWizard.steps[state.step]!;
    final body = wizardScreenBuilders[state.step]?.call(context) ??
        Center(child: Text(context.l10n.wizardMissingScreen(state.step)));
    if (state.edit case final edit?) {
      return _editor(edit, state.step, body, stepValid: stepValid);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.wizardTitle(state.step, ProfileWizard.totalSteps)),
        actions: [
          TextButton.icon(
            onPressed: () => _saveAndExit(controller),
            icon: const Icon(Icons.logout, size: 18),
            label: Text(context.l10n.wizardSaveExit),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          LinearProgressIndicator(
            value: state.step / ProfileWizard.totalSteps,
            backgroundColor: AraColors.bgPanel,
            valueColor: const AlwaysStoppedAnimation(AraColors.accentInfo),
          ),
          Expanded(child: body),
          _BottomNavBar(
            currentStep: state.step,
            stageLabel: info.stageLabel(context.l10n),
            onBack: state.step > 1 ? controller.back : null,
            onSkip: controller.skipCurrent,
            onNext: state.step < ProfileWizard.totalSteps
                ? controller.next
                : () => _saveAndExit(controller, finalSave: true),
            isLast: state.step == ProfileWizard.totalSteps,
            canAdvance: stepValid,
          ),
        ],
      ),
    );
  }

  /// The same steps around a saved profile: the review page is home, every
  /// other step leads back to it, and nothing is written before Save changes.
  Widget _editor(
    ProfileEditSession edit,
    int step,
    Widget body, {
    required bool stepValid,
  }) {
    final l = context.l10n;
    final review = step == ProfileWizard.totalSteps;
    void toReview() => ref
        .read(wizardControllerProvider.notifier)
        .jumpTo(ProfileWizard.totalSteps);
    // Read once: on a step the user is changing something about it.
    if (!review) _editProblem = null;
    final button = review
        ? FilledButton.icon(
            onPressed: () => unawaited(_saveEdit(edit)),
            icon: const Icon(Icons.check),
            label: Text(l.wizardEditSave),
          )
        : FilledButton.icon(
            onPressed: stepValid ? toReview : null,
            icon: const Icon(Icons.chevron_left),
            label: Text(l.wizardEditBackToReview),
          );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (review) {
          unawaited(_leaveEdit(edit));
        } else if (stepValid) {
          toReview();
        } else {
          _showError(ScaffoldMessenger.of(context), l.wizardNextBlocked);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: review ? const CloseButton() : const BackButton(),
          title: Text(l.wizardEditTitle(edit.profileName)),
        ),
        body: body,
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(
            color: AraColors.bgPanel,
            border: Border(top: BorderSide(color: AraColors.border)),
          ),
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_editProblem case final problem?)
                  _EditProblem(problem),
                Align(
                  alignment:
                      review ? Alignment.centerRight : Alignment.centerLeft,
                  heightFactor: 1,
                  child: stepValid || review
                      ? button
                      : Tooltip(message: l.wizardNextBlocked, child: button),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Out of the editor; with changes in it only after a question.
  Future<void> _leaveEdit(ProfileEditSession edit) async {
    if (_isSaving) return;
    final nav = Navigator.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    if (edit.unfinished || !edit.plan().isEmpty) {
      final discard = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (ctx) {
          final l = ctx.l10n;
          return AlertDialog(
            scrollable: true, // large letters on a small phone
            title: Text(l.unsavedAsk),
            content: Text(l.wizardEditUnsaved(edit.profileName)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l.shellDiscard),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l.shellKeepEditing),
              ),
            ],
          );
        },
      );
      if (discard != true) return;
      // Its part of the edit is on the rig already.
      if (edit.guiderToTell) unawaited(_tellGuiderLater(container, edit));
    }
    if (nav.mounted) nav.pop();
  }

  /// Writes the changes into the same profile. Whatever goes wrong before that
  /// is done, the editor stays open with everything in it. Never kept on this
  /// device for later: by then the profile may be another.
  Future<void> _saveEdit(ProfileEditSession edit) async {
    if (_isSaving) return;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    final solver = edit.draft.plateSolve;
    if (edit.plan().isEmpty &&
        !edit.unfinished &&
        !(solver.downloadSolverDatabase &&
            solver.solverDatabasePackageIds.isNotEmpty)) {
      nav.pop();
      messenger.showSnackBar(SnackBar(content: Text(l.wizardEditNothing)));
      return;
    }
    final server = ref.read(activeServerProvider);
    final api = server == null
        ? null
        : (widget.createApi?.call(server) ?? ref.read(profileApiProvider));
    if (server == null || api == null) {
      setState(() => _editProblem = l.wizardEditNoAnswer);
      return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    _isSaving = true;
    setState(() => _editProblem = null);
    final List<String> notes;
    try {
      notes = await runWithBlockingSpinner(context, () async {
        await edit.guideCameraRead;
        await saveProfileEdit(
          api,
          edit,
          rigBusy: () => rigWorksOnPlanOrGuiding(container),
        );
        return _finishEdit(container, server, edit, l);
      });
    } on ProfileEditFailure catch (e) {
      debugPrint('[edit] $e');
      if (e.savedSome) _readSettingsAnew(container);
      if (mounted) {
        setState(
          () => _editProblem = profileEditProblem(l, e, edit.profileName),
        );
      }
      return;
    } finally {
      _isSaving = false;
    }
    _readSettingsAnew(container);
    if (nav.mounted) nav.pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text([l.wizardEditSaved(edit.profileName), ...notes].join('\n')),
        duration: Duration(seconds: notes.isEmpty ? 4 : 10),
      ),
    );
  }

  /// Settings and the profile list hold copies from before the write.
  void _readSettingsAnew(ProviderContainer container) {
    resetMigratedSections(container.read);
    container.invalidate(profileManagementProvider);
  }

  /// What follows a saved edit, each only where the user changed it: the
  /// devices, the guider's own settings, the star database. Guide darks are
  /// never taken here. Returns what did not work.
  Future<List<String>> _finishEdit(
    ProviderContainer container,
    AraServer server,
    ProfileEditSession edit,
    AppLocalizations l,
  ) async {
    final notes = <String>[];
    final plan = edit.plan();
    if (plan.changesGear) {
      final gear = container.read(profileGearApiFactoryProvider)(server);
      try {
        for (final f in await applyGearChanges(gear, edit, plan.gear)) {
          notes.add('${f.device}: ${failureReason(l, f.error)}');
        }
      } finally {
        gear.close();
      }
    }
    if (edit.guiderToTell) {
      try {
        await _tellGuider(container, edit);
      } catch (e) {
        debugPrint('[edit] guider profile push failed: $e');
        notes.add(
          e is DioException && e.response != null
              ? 'Guider: ${friendlyError(l, e, action: l.actionPushGuiderProfile)}'
              : l.wizardEditGuiderNotTold,
        );
      }
    }
    await _queueSolverDatabases(edit.draft);
    return notes;
  }

  /// Hands the saved guider settings to the guider.
  static Future<void> _tellGuider(
    ProviderContainer container,
    ProfileEditSession edit,
  ) async {
    // A guider that is off gets the profile's settings when it connects.
    final guider = await container.read(guiderApiProvider)?.getStatus();
    if (guider?.isConnected ?? false) {
      await container.read(guiderEquipmentProvider.notifier).pushProfile();
    }
    edit.guiderToTell = false;
  }

  /// The same for an edit that is given up after its guider settings landed.
  static Future<void> _tellGuiderLater(
    ProviderContainer container,
    ProfileEditSession edit,
  ) async {
    try {
      if (!await rigWorksOnPlanOrGuiding(container)) {
        await _tellGuider(container, edit);
      }
    } catch (e) {
      // The rig is away. The guider gets them when it connects.
      debugPrint('[edit] guider profile push failed: $e');
    }
  }

  // Persist the draft as a new profile (§37 Save / Save & Exit — both paths save
  // partial-or-complete state per §37.8), then exit the wizard. Shows a blocking
  // spinner during the round-trip and keeps the wizard open on failure so the
  // user doesn't lose their entries.
  
  /// §36.10 — queue the star database(s) the fifth screen chose, on the rig,
  /// after the profile is saved. Best-effort and per id: a refused or failed
  /// queue never fails the save (the user can download from Settings → Sky
  /// data); 409 (already installed, e.g. another profile fetched it) is fine.
  Future<void> _queueSolverDatabases(ProfileDraft draft) async {
    final ps = draft.plateSolve;
    if (!ps.downloadSolverDatabase || ps.solverDatabasePackageIds.isEmpty) return;
    final api = ref.read(dataManagerApiProvider);
    if (api == null) return;
    for (final id in ps.solverDatabasePackageIds) {
      try {
        await api.download(id);
      } catch (e) {
        debugPrint('[wizard] could not queue solver database $id: $e');
      }
    }
  }

  Future<void> _saveAndExit(WizardController controller,
      {bool finalSave = false}) async {
    if (_isSaving) return; // double-tap guard until the spinner blocks input
    // liveDraft() returns the live draft object: saveWizardProfile stamps
    // draft.savedProfileId on the first attempt so a retry re-uses the same
    // profile instead of orphaning a new one.
    final draft = controller.liveDraft();
    // Capture the Navigator, Messenger and strings BEFORE the async gap so a
    // pop/snackbar is safe even if the widget unmounts mid-save (otherwise an
    // early `!context.mounted` return would strand the non-dismissible spinner
    // forever, and State.context throws once the widget is gone).
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;

    final server = ref.read(activeServerProvider);
    if (server == null) {
      // §2 / #1137 — no rig in reach: keep the profile on this device and
      // apply it the moment a server connects (pending_profile_drafts_state).
      // The guard covers the file write: a second tap must not store a second
      // draft that the replay would turn into two profiles.
      setState(() => _isSaving = true);
      await _saveLocallyGuarded(
        draft,
        server: null,
        finalSave: finalSave,
        nav: nav,
        messenger: messenger,
        l: l,
      );
      return;
    }
    final api = (widget.createApi ?? ProfileApi.new)(server);

    setState(() => _isSaving = true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      // Push the spinner onto the SAME navigator we captured in `nav`
      // (Navigator.of(context), the nearest one the wizard route lives on).
      // showDialog defaults to useRootNavigator:true, which would put the
      // spinner on the root navigator while nav.pop() targets the nearest —
      // leaving the (canPop:false, barrierDismissible:false) spinner stuck if
      // the wizard ever runs inside a nested navigator.
      useRootNavigator: false,
      // PopScope(canPop: false) also blocks the Android system-back button from
      // dismissing the spinner; otherwise a back press mid-save would pop the
      // spinner early and the nav.pop() calls below would pop the wizard (and the
      // route under it) instead of the spinner.
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(child: AdaptiveProgressIndicator()),
      ),
    );

    String? error;
    try {
      await saveWizardProfile(api, draft);
      resetMigratedSections(ref.read);
    } on ProfileSaveTransportFailure {
      // #1137 — the profile may already exist on this server (savedProfileId):
      // keep the draft pinned to it and replay the sections on reconnect.
      if (nav.mounted) nav.pop(); // the spinner
      // _isSaving stays set until the file write is done: a second tap while
      // the wizard is still open must not start another network save.
      await _saveLocallyGuarded(
        draft,
        server: server,
        finalSave: finalSave,
        nav: nav,
        messenger: messenger,
        l: l,
      );
      return;
    } on DioException catch (e) {
      if (e.response == null) {
        // #1137 — the daemon never answered (down, out of Wi-Fi range): a
        // transport failure, not a rejection. Keep the draft on this device
        // and replay it on reconnect, exactly like the no-server path.
        if (nav.mounted) nav.pop(); // the spinner
        await _saveLocallyGuarded(
          draft,
          server: server,
          finalSave: finalSave,
          nav: nav,
          messenger: messenger,
          l: l,
        );
        return;
      }
      error = 'Couldn\'t save the profile: ${e.message ?? 'network error'} '
          '(${e.response!.statusCode}).';
    } catch (e) {
      // Keep the raw detail in the logs; show the user a clean message (no
      // "Exception:" prefix / internal section text) — Save is retryable.
      debugPrint('[wizard] profile save failed: $e');
      error = 'Couldn\'t save the profile. Please try again.';
    }

    // Screen 17 — on a successful save, queue the user's chosen sky-data
    // downloads while the blocking spinner is STILL up, so the (fast, best-effort
    // 202) queue requests show a busy indicator instead of a momentarily-static
    // wizard. Kept OUTSIDE the save try/catch with its own swallow-all catch: any
    // error escaping the per-id catches inside must NOT turn a successful save
    // into a failure (downloads are fire-and-forget, visible in Settings → Data).
    // It runs here — before the wizard pops and while the widget is still mounted
    // — so the method's `!mounted` guard never skips queuing (firing it after the
    // wizard exit would race disposal and silently drop the downloads).
    if (error == null) {
      try {
        await _queueSolverDatabases(ref.read(wizardControllerProvider).draft);
      } catch (_) {
        // truly best-effort — per-id failures are already logged inside the method
      }
    }

    // Hand the assigned equipment to the daemon while the spinner is still up:
    // connect every assigned device (switch/weather/flat/safety/dome have no
    // per-device wizard screen, so this is their ONLY connect) and forget the
    // remembered device for any slot deliberately set to None (otherwise
    // auto-connect keeps erroring on hardware the user no longer has). Skipped
    // on save failure — the wizard stays open for a retry. Never throws.
    var equipmentNotes = const <String>[];
    if (error == null) {
      equipmentNotes = await applyWizardEquipment(server, draft.equipment, l);
    }

    // §76.2 S4 — guider provisioning + darks kickoff, both best-effort (a
    // failure degrades to an amber note, never fails the wizard). The push
    // re-sends the just-saved profile (incl. the exposure range + camera
    // pick) so the guider twin named after this profile carries the final
    // config even if the daemon's own profile-switch follow raced the
    // section PUTs.
    // Only a FINAL-step Save provisions the guider + shoots darks — a mid-
    // wizard "Save & Exit" persists a partial draft the user intends to
    // resume, and half-configured guiding must not push or expose frames.
    var darksStarted = false;
    final finishNotes = <String>[...equipmentNotes];
    if (error == null && finalSave) {
      var pushed = true;
      try {
        await ref.read(guiderEquipmentProvider.notifier).pushProfile();
      } catch (e) {
        pushed = false;
        debugPrint('[wizard] guider profile push failed: $e');
        // A server refusal carries its own reason; the "when the guider is
        // reachable" advice only fits a guider that gave no answer.
        finishNotes.add(e is DioException && e.response != null
            ? 'Guider: ${friendlyError(l, e, action: l.actionPushGuiderProfile)}'
            : 'The guider profile push didn\'t complete — push it '
                'from Settings → OpenAstro Guider (the top-bar Guider button) when the guider is reachable.');
      }
      if (draft.guider.buildDarksOnFinish && !pushed) {
        // The guider is still on the previous profile's twin: darks would be
        // shot with the previous rig's Guide Camera.
        finishNotes.add(l.wizardDarksSkippedPushFailed);
      } else if (draft.guider.buildDarksOnFinish) {
        // Guide darks: Ara asks for the cap (or closes its cover), checks for
        // light, then takes darks for every binning it may guide with. The
        // Done view shows it, with Later; Rig setup offers it until built.
        final darksApi = ref.read(guideDarksApiProvider);
        if (darksApi == null) {
          finishNotes.add(l.darksWizardNotStarted);
        } else {
          try {
            await darksApi.build();
            darksStarted = true;
          } catch (e) {
            debugPrint('[wizard] guide darks kickoff failed: $e');
            finishNotes.add(l.darksWizardNotStarted);
          }
        }
      }
    }

    if (nav.mounted) nav.pop(); // close the spinner — independent of widget mount state
    // Clear the guard inside setState when still mounted (Flutter contract for
    // state mutations); fall back to a bare assignment if the widget is gone.
    if (mounted) {
      setState(() => _isSaving = false);
    } else {
      _isSaving = false;
    }

    if (error != null) {
      _showError(messenger, error);
      return; // keep the wizard open so the user can retry
    }

    // §76.2 S4 — darks running: swap to the Done view with live progress
    // instead of popping. Notes (equipment/guider degrades) show there.
    if (darksStarted && mounted) {
      ref.invalidate(profileManagementProvider);
      setState(() {
        _showDone = true;
        _finishNotes = finishNotes;
      });
      return;
    }

    // The new profile is now persisted + active on the daemon. Invalidate the
    // cached profile list so it shows up immediately — the wizard is launched
    // from entry points that pass no onComplete (the app-shell + Settings
    // launchers), so we can't rely on the caller to refresh. Without this the
    // save succeeds but the stale list makes it look like nothing was saved.
    if (mounted) ref.invalidate(profileManagementProvider);

    // Exit the wizard first, THEN notify — so if onComplete routes/pops, it can't
    // race our pop into popping an unintended route.
    if (nav.mounted) nav.pop(); // exit the wizard
    // Profile saved fine, but some follow-ups degraded (device connects,
    // guider push, darks) — tell the user which, with where to finish them.
    if (finishNotes.isNotEmpty) {
      messenger.showSnackBar(SnackBar(
        content: Text(l.wizardSavedWithNotes(finishNotes.join(' '))),
        duration: const Duration(seconds: 8),
      ));
    }
    widget.onComplete?.call(ProfileDraftSnapshot(draft));
  }

  /// §2 / #1137 — persist the draft as a pending profile on this device and
  /// leave the wizard; `pendingProfileDraftReplayProvider` applies it when a
  /// server connects. A persist failure keeps the wizard open with an error.
  /// [_saveLocally] with the double-tap guard held until the file write is
  /// done (the caller set `_isSaving`); released even when the write throws.
  Future<void> _saveLocallyGuarded(
    ProfileDraft draft, {
    required AraServer? server,
    required bool finalSave,
    required NavigatorState nav,
    required ScaffoldMessengerState messenger,
    required AppLocalizations l,
  }) async {
    try {
      await _saveLocally(
        draft,
        server: server,
        finalSave: finalSave,
        nav: nav,
        messenger: messenger,
        l: l,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      } else {
        _isSaving = false;
      }
    }
  }

  Future<void> _saveLocally(
    ProfileDraft draft, {
    required AraServer? server,
    required bool finalSave,
    required NavigatorState nav,
    required ScaffoldMessengerState messenger,
    required AppLocalizations l,
  }) async {
    final name = wizardProfileName(draft);
    try {
      final store = ref.read(pendingProfileDraftServiceProvider);
      await ref.read(pendingProfileDraftsProvider.notifier).add(PendingProfileDraft(
        id: store.newId(),
        name: name,
        savedUtc: DateTime.now().toUtc(),
        draft: draft,
        finalSave: finalSave,
        // A save that broke off partway created the profile on THIS server
        // (savedProfileId); the replay must go back to it, not to the next rig.
        serverKey: server == null ? null : pendingDraftServerKey(server),
      ));
    } catch (e) {
      debugPrint('[wizard] local profile save failed: $e');
      _showError(messenger, 'Couldn\'t save the profile on this device. Please try again.');
      return;
    }
    if (nav.mounted) nav.pop(); // exit the wizard
    messenger.showSnackBar(SnackBar(
      content: Text(l.wizardSavedLocally(name)),
      duration: const Duration(seconds: 6),
    ));
    widget.onComplete?.call(ProfileDraftSnapshot(draft));
  }

  void _showError(ScaffoldMessengerState messenger, String message) {
    messenger.showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AraColors.accentError),
    );
  }
}

/// Why a Save stopped, above the button that tries again.
class _EditProblem extends StatelessWidget {
  const _EditProblem(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    // Large letters on a small phone: the text scrolls, the button stays.
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.35,
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline, size: 18, color: AraColors.accentError),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                text,
                style: const TextStyle(color: AraColors.accentError),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Opaque snapshot of a ProfileDraft. The caller can read the draft fields
/// for serialization but shouldn't mutate it after Save & Exit — the
/// underlying controller will keep state and a subsequent "Run Wizard Again"
/// call gets a fresh draft anyway via the auto-dispose provider.
class ProfileDraftSnapshot {
  final dynamic draft;
  const ProfileDraftSnapshot(this.draft);
}

class _BottomNavBar extends StatelessWidget {
  final int currentStep;
  final String stageLabel;
  final VoidCallback? onBack;
  final VoidCallback onSkip;
  final VoidCallback onNext;
  final bool isLast;

  /// False when the current screen has a blocking inline validation error or an
  /// unmet advance-gate (§68.2 bridge detection) — disables Next / Save Profile
  /// AND Skip: both advance the wizard, so a gate one of them ignored would be
  /// no gate at all (and on field-validation screens the invalid value is
  /// already in the draft — skipping wouldn't discard it). Back always works,
  /// so the user is never trapped.
  final bool canAdvance;

  const _BottomNavBar({
    required this.currentStep,
    required this.stageLabel,
    required this.onBack,
    required this.onSkip,
    required this.onNext,
    required this.isLast,
    required this.canAdvance,
  });

  @override
  Widget build(BuildContext context) {
    final nextButton = FilledButton.icon(
      onPressed: canAdvance ? onNext : null,
      icon: Icon(isLast ? Icons.check : Icons.chevron_right),
      label: Text(
        isLast ? context.l10n.wizardSaveProfile : context.l10n.wizardNext,
      ),
    );
    final skipText = Text(
      context.l10n.wizardSkipDefaults,
      overflow: TextOverflow.ellipsis,
    );
    final back = TextButton.icon(
      onPressed: onBack,
      icon: const Icon(Icons.chevron_left),
      label: Text(context.l10n.wizardBack),
    );
    // Gated like Next (see canAdvance) — a skippable gate is no gate.
    final skip = canAdvance
        ? TextButton(onPressed: onSkip, child: skipText)
        : Tooltip(
            message: context.l10n.wizardSkipBlocked,
            child: TextButton(onPressed: null, child: skipText),
          );
    // Only wrap in a Tooltip when disabled — an empty-message Tooltip on the
    // enabled button can flash a blank popup on hover on some platforms.
    final next = canAdvance
        ? nextButton
        : Tooltip(message: context.l10n.wizardNextBlocked, child: nextButton);
    final width = MediaQuery.sizeOf(context).width;
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AraColors.bgPanel,
        border: Border(top: BorderSide(color: AraColors.border)),
      ),
      // Back clears the camera cutout of a phone held sideways.
      padding: EdgeInsets.fromLTRB(
        math.max(16, MediaQuery.paddingOf(context).left),
        12,
        16,
        12,
      ),
      // A small phone, or large letters on any phone: Next takes a line of its
      // own, so neither Skip nor Save Profile is cut off.
      child: width < MediaQuery.textScalerOf(context).scale(340)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  children: [back, skip],
                ),
                Align(alignment: Alignment.centerRight, child: next),
              ],
            )
          : Row(
              children: [
                back,
                const SizedBox(width: 8),
                // Expanded (tight) takes all free space, so Next stays on the right
                // edge; Skip ellipsizes only when the footer is really narrow.
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: skip),
                ),
                // A phone already shows the stage above the form and the step in
                // the app bar; the footer label would squeeze Skip off the row.
                if (width >= 600) ...[
                  Text(
                    stageLabel,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: AraColors.textSecondary),
                  ),
                  const SizedBox(width: 16),
                ],
                next,
              ],
            ),
    );
  }
}

/// §76.2 S4 — the post-Finish Done view: the profile is saved and guide darks
/// are under way: Ara asks for the cap on the guide scope (or closes its
/// cover), checks for light, then takes darks for every binning it may guide
/// with, with progress and the time left. Later leaves at any point; the build
/// goes on on the server, and Rig setup offers a skipped one again.
class WizardDoneView extends ConsumerWidget {
  const WizardDoneView({super.key, required this.notes, required this.onFinish});

  final List<String> notes;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.wizardDoneTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.check_circle,
                    size: 44, color: AraColors.accentConnected),
                const SizedBox(height: 12),
                Text(context.l10n.wizardDoneHeading,
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(
                  context.l10n.darksWizardDoneBody,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: AraColors.textSecondary),
                ),
                const SizedBox(height: 20),
                Text(context.l10n.darksTitle,
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                GuideDarksFlow(onLater: onFinish),
                for (final note in notes) ...[
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.warning_amber_rounded,
                          size: 16, color: AraColors.accentBusy),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(note,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: AraColors.textSecondary)),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
