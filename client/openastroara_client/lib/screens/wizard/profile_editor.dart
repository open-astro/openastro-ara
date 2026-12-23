import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/guider_status.dart' show GuiderRuntimeState;
import '../../models/profile_list.dart';
import '../../models/profile_meta.dart';
import '../../state/guider/guider_state.dart';
import '../../state/profile_management_state.dart';
import '../../state/saved_server_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/wizard/profile_edit.dart';
import '../../state/wizard_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';
import '../../widgets/ask_before_losing_work.dart';
import '../../widgets/page_with_stop.dart';
import '../../widgets/profile/delete_profile_dialog.dart';
import '../../widgets/profile/profile_import_flow.dart';
import 'wizard_shell.dart';

/// A plan or guiding is at work on the rig. A profile write takes effect at
/// once, so neither a switch nor a Save may land under it. A rig that cannot
/// say whether a plan runs counts as yes.
Future<bool> rigWorksOnPlanOrGuiding(ProviderContainer container) async {
  if (await planRunsOnRig(container)) return true;
  final guider = await container.read(guiderApiProvider)?.getStatus();
  if (guider == null || !guider.isConnected) return false;
  return switch (guider.runtimeState) {
    GuiderRuntimeState.calibrating ||
    GuiderRuntimeState.guiding ||
    GuiderRuntimeState.settling ||
    GuiderRuntimeState.paused ||
    GuiderRuntimeState.starLost ||
    GuiderRuntimeState.dithering ||
    GuiderRuntimeState.assistant => true,
    GuiderRuntimeState.stopped ||
    GuiderRuntimeState.looping ||
    GuiderRuntimeState.starSelected ||
    GuiderRuntimeState.unknown => false,
  };
}

/// Opens [profile] in the setup wizard, on the review page, to change it. The
/// rig can only change its active profile, so another one is made active first,
/// after a question.
Future<void> openProfileEditor(BuildContext context, ProfileMeta profile) async {
  // A switch on the start screen can replace the page this was tapped on, so
  // everything here hangs on the navigator.
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final l = context.l10n;
  void say(String message) => messenger.showSnackBar(
    SnackBar(content: Text(message), backgroundColor: AraColors.accentError),
  );
  Future<T> busy<T>(Future<T> Function() op) =>
      runWithBlockingSpinner(navigator.context, op);

  // A Save here reads Settings anew, so nothing unsaved may wait there.
  if (!await mayLoseUnsavedWork(context, sequence: false)) return;
  final server = container.read(activeServerProvider);
  final api = container.read(profileApiProvider);
  if (server == null || api == null || !navigator.mounted) return;

  final gear = container.read(profileGearApiFactoryProvider)(server);
  try {
    // Asked anew: another device may have switched since the list was read.
    final (active, works) = await busy(() async {
      final active = (await api.listProfiles()).activeId == profile.id;
      return (active, !active && await rigWorksOnPlanOrGuiding(container));
    });
    if (works) return say(l.wizardEditSwitchBusy);
    if (!active) {
      if (!navigator.mounted || !await _askToSwitch(navigator.context, profile)) {
        return;
      }
      final List<ProfileDeviceMessage> messages;
      try {
        messages = await busy(
          () => container
              .read(profileManagementProvider.notifier)
              .select(profile.id),
        );
      } catch (e) {
        return say(friendlyDaemonError(e, fallback: "Couldn't switch profile"));
      }
      showProfileDeviceMessages(messenger, messages);
    }
    if (!navigator.mounted) return;
    final session = await busy(
      () => loadProfileEdit(api, gear, profileId: profile.id),
    );
    if (!navigator.mounted) return;
    // Held until the wizard itself watches it: it is gone with its last user.
    final hold = container.listen(wizardControllerProvider, (_, _) {});
    container.read(wizardControllerProvider.notifier).startEdit(session);
    try {
      await navigator.push<void>(
        AraPageRoute(
          builder: (_) => const WizardShell(),
          fullscreenDialog: true,
        ),
      );
    } finally {
      hold.close();
    }
  } on ProfileEditFailure {
    say(l.wizardEditNotActive(profile.name));
  } catch (e) {
    say(friendlyError(l, e, action: l.actionReadProfile));
  } finally {
    gear.close();
  }
}

Future<bool> _askToSwitch(BuildContext context, ProfileMeta profile) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final l = ctx.l10n;
        return AlertDialog(
          scrollable: true, // large letters on a small phone
          title: Text(l.wizardEditAskTitle(profile.name)),
          content: Text(l.wizardEditAskBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(l.wizardEditAskYes),
            ),
          ],
        );
      },
    ) ??
    false;

/// Why Save stopped, for the person editing [name].
String profileEditProblem(AppLocalizations l, ProfileEditFailure e, String name) {
  final reason = switch (e.problem) {
    ProfileEditProblem.noAnswer => l.wizardEditNoAnswer,
    ProfileEditProblem.notActive => l.wizardEditNotActive(name),
    ProfileEditProblem.busy => l.wizardEditBusy,
    ProfileEditProblem.changedElsewhere => l.wizardEditChangedElsewhere,
    ProfileEditProblem.refused => friendlyError(
      l,
      e.cause!,
      action: l.actionSaveProfileChanges,
    ),
  };
  return e.savedSome ? '$reason ${l.wizardEditSavedSome}' : reason;
}
