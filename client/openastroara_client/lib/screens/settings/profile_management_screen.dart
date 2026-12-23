import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/profile_list.dart';
import '../../models/profile_meta.dart';
import '../../models/profile_share_export.dart';
import '../../services/profile_share_file.dart';
import '../../state/profile_management_state.dart';
import '../../theme/ara_colors.dart';
import '../../widgets/ask_before_losing_work.dart';
import '../../widgets/page_with_stop.dart';
import '../../widgets/profile/delete_profile_dialog.dart';
import '../../widgets/profile/profile_import_flow.dart';
import '../wizard/profile_editor.dart';
import '../wizard/wizard_shell.dart';
import '../../widgets/adaptive_controls.dart';

/// §37/§30 multi-profile management. Lists the daemon's known profiles with the
/// active one badged, and offers Edit / Select / Rename / Delete per profile plus an
/// "Add profile" action that runs the §37 wizard. Any profile is deletable —
/// the confirm dialog spells out the daemon's fallback for active/last deletes.
class ProfileManagementScreen extends ConsumerWidget {
  const ProfileManagementScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(profileManagementProvider);
    final l = context.l10n;
    // A phone has room for the title or for these words, not for both.
    final narrow =
        MediaQuery.sizeOf(context).width <
        MediaQuery.textScalerOf(context).scale(450);
    Widget action(IconData icon, String label, VoidCallback onPressed) => narrow
        ? IconButton(icon: Icon(icon), tooltip: label, onPressed: onPressed)
        : TextButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 18),
            label: Text(label),
          );
    return Scaffold(
      appBar: AppBar(
        title: Text(l.profilesTitle),
        actions: [
          action(
            Icons.file_download_outlined,
            l.profilesImport,
            () => unawaited(runProfileImportFlow(context, ref)),
          ),
          action(Icons.add, l.profilesAdd, () => _addProfile(context)),
          const SizedBox(width: 8),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: AdaptiveProgressIndicator()),
        error: (e, _) => _ErrorState(
          message: friendlyDaemonError(e, fallback: "Couldn't load the profiles"),
          onRetry: () => ref.read(profileManagementProvider.notifier).refresh(),
        ),
        data: (list) => _ProfileListView(list: list),
      ),
    );
  }

  Future<void> _addProfile(BuildContext context) async {
    // The wizard invalidates profileManagementProvider itself on a successful
    // save, so this list refreshes on its own — no onComplete/refresh needed here.
    // (A cancelled wizard never invalidates, so there's no needless re-fetch.)
    await Navigator.of(context).push<void>(
      AraPageRoute(builder: (_) => const WizardShell()),
    );
  }

}

class _ProfileListView extends ConsumerWidget {
  const _ProfileListView({required this.list});
  final ProfileList list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    if (list.profiles.isEmpty) {
      return Center(
        child: Text(l.profilesNone,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AraColors.textSecondary)),
      );
    }
    return ListView.separated(
      itemCount: list.profiles.length,
      separatorBuilder: (_, _) =>
          const Divider(height: 1, color: AraColors.border),
      itemBuilder: (context, i) {
        final p = list.profiles[i];
        final isActive = p.id == list.activeId;
        return ListTile(
          leading: Icon(
            isActive ? Icons.radio_button_checked : Icons.radio_button_unchecked,
            color: isActive ? AraColors.accentConnected : AraColors.textSecondary,
          ),
          title: Text(p.name),
          subtitle: isActive
              ? Text(l.profilesActive, style: const TextStyle(color: AraColors.accentConnected))
              : null,
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 20),
              tooltip: l.wizardEditTitle(p.name),
              onPressed: () => unawaited(openProfileEditor(context, p)),
            ),
            PopupMenuButton<String>(
              onSelected: (action) =>
                  unawaited(_onAction(context, ref, action, p, isActive)),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'edit',
                  child: Text(l.wizardReviewEdit),
                ),
                if (!isActive)
                  PopupMenuItem(value: 'select', child: Text(l.profilesMakeActive)),
                PopupMenuItem(value: 'rename', child: Text(l.profilesRename)),
                // Export writes via FilePicker.saveFile(bytes:), which is only
                // reliable on the desktop targets — hide it elsewhere rather than
                // offer an action that would silently no-op.
                if (Platform.isMacOS || Platform.isLinux || Platform.isWindows)
                  PopupMenuItem(value: 'export', child: Text(l.profilesExport)),
                // Any profile is deletable: the daemon activates the newest
                // remaining profile when the active one goes, and returns to the
                // zero-profile (fresh-install) state when the last one goes.
                PopupMenuItem(value: 'delete', child: Text(l.profilesDelete)),
              ],
            ),
          ]),
        );
      },
    );
  }

  Future<void> _onAction(BuildContext context, WidgetRef ref, String action,
      ProfileMeta p, bool isActive) async {
    final messenger = ScaffoldMessenger.of(context);
    final notifier = ref.read(profileManagementProvider.notifier);
    switch (action) {
      case 'edit':
        await openProfileEditor(context, p);
        break;
      case 'select':
        // The other profile has its own settings.
        if (!await mayLoseUnsavedWork(context, sequence: false)) break;
        await _run(messenger, () async {
          showProfileDeviceMessages(messenger, await notifier.select(p.id));
        }, 'Couldn\'t switch profile');
        break;
      case 'rename':
        final name = await _promptName(context, initial: p.name);
        if (name != null && name != p.name) {
          await _run(messenger, () => notifier.rename(p.id, name), 'Couldn\'t rename profile');
        }
        break;
      case 'export':
        await _exportProfile(context, ref, p);
        break;
      case 'delete':
        final choice = await showDeleteProfileDialog(context,
            name: p.name,
            isActive: isActive,
            isLast: list.profiles.length == 1,
            preview: () => notifier.guiderTwin(p.id));
        if (choice != null) {
          await _run(messenger, () async {
            final result = await notifier.delete(p.id,
                deleteGuiderProfile: choice.deleteGuiderProfile);
            showGuiderTwinOutcome(messenger, result);
          }, 'Couldn\'t delete profile');
        }
        break;
    }
  }

  /// §70 export — render the profile into a `profile-share-v1` template (paths /
  /// secrets / location / network already stripped by the daemon) and write it to
  /// a file the user picks. The recipient imports it as a starting template.
  Future<void> _exportProfile(
      BuildContext context, WidgetRef ref, ProfileMeta p) async {
    final messenger = ScaffoldMessenger.of(context);
    final api = ref.read(profileApiProvider);
    if (api == null) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Connect to your rig first to export a profile.')));
      return;
    }

    ProfileShareExport share;
    try {
      share = await runWithBlockingSpinner(context, () => api.exportProfile(p.id));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text(friendlyDaemonError(e, fallback: "Couldn't export that profile")),
          backgroundColor: AraColors.accentError));
      return;
    }

    if (!context.mounted) return;
    // Pretty-print so a shared file is human-readable. The manifest is already
    // stripped of paths / secrets / location / network by the daemon. saveFile
    // writes the bytes itself on the desktop targets and returns the saved
    // location as a Uri (null if the user cancels).
    final jsonBytes = Uint8List.fromList(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(share.manifest)));
    final Uri? saved;
    try {
      saved = await FilePicker.saveFile(
        dialogTitle: 'Save profile share',
        fileName: shareFileName(
            share.profileName.isEmpty ? p.name : share.profileName),
        bytes: jsonBytes,
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text(friendlyDaemonError(e, fallback: "Couldn't save the file")),
          backgroundColor: AraColors.accentError));
      return;
    }
    if (saved == null || !context.mounted) return; // cancelled / screen gone

    messenger.showSnackBar(SnackBar(
        content: Text('Exported "${p.name}" — share this file; the recipient '
            'imports it as a starting template.')));
  }

  Future<void> _run(ScaffoldMessengerState messenger, Future<void> Function() op,
      String fallback) async {
    try {
      await op();
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text(friendlyDaemonError(e, fallback: fallback)),
        backgroundColor: AraColors.accentError,
      ));
    }
  }
}

Future<String?> _promptName(BuildContext context, {required String initial}) {
  final controller = TextEditingController(text: initial);
  // Dispose the controller once the dialog future settles — controllers hold
  // resources Flutter won't reclaim automatically.
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.l10n.profilesRenameTitle),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(labelText: ctx.l10n.wizardBasicsProfileName),
        // Match the Rename button: an empty value returns null (no rename), so a
        // cleared field + Enter can't push an empty name to the daemon.
        onSubmitted: (v) {
          final t = v.trim();
          Navigator.of(ctx).pop(t.isEmpty ? null : t);
        },
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel)),
        FilledButton(
          onPressed: () {
            final v = controller.text.trim();
            Navigator.of(ctx).pop(v.isEmpty ? null : v);
          },
          child: Text(ctx.l10n.profilesRename),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AraColors.textSecondary)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}
