import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/profile_share_import_preview.dart';
import '../../services/profile_share_file.dart';
import '../../state/profile_management_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';
import '../adaptive_controls.dart';

/// Opens the OS file picker for a profile share. Swappable in widget tests
/// (the real FilePicker plugin isn't available there) — the same seam shape as
/// `frameExportSaver` (#1150).
@visibleForTesting
Future<PlatformFile?> Function(String title) profileSharePicker =
    (title) => FilePicker.pickFile(type: FileType.any, dialogTitle: title);

/// 1 MB ceiling — shares are a few KB of JSON, so anything large is a mis-pick
/// and is refused rather than slurped into memory.
const int maxProfileShareBytes = 1024 * 1024;

/// Outcome of [readProfileShare].
sealed class ProfileShareRead {
  const ProfileShareRead();
}

class ProfileShareReadOk extends ProfileShareRead {
  final List<int> bytes;
  const ProfileShareReadOk(this.bytes);
}

/// The length could not be determined, the path was null, or the read failed.
class ProfileShareUnreadable extends ProfileShareRead {
  const ProfileShareUnreadable();
}

class ProfileShareTooLarge extends ProfileShareRead {
  const ProfileShareTooLarge();
}

/// Size-gate and read a picked share file. file_picker 13 returns a null
/// length when it could not be determined (a failed disk read), distinct from a
/// genuinely empty file (0): that is unreadable, not "small enough". The byte
/// length is re-checked after the read because `length()` was taken before
/// that gap (stale on some backends, or the file grew). [readBytes] is the
/// disk read, injectable for tests; the default is a dart:io read (desktop
/// targets — on web `path` is null and this branch is never reached).
Future<ProfileShareRead> readProfileShare(
  PlatformFile file, {
  Future<List<int>> Function(String path)? readBytes,
}) async {
  final length = await file.length();
  if (length == null) return const ProfileShareUnreadable();
  if (length > maxProfileShareBytes) return const ProfileShareTooLarge();
  final path = file.path;
  if (path == null) return const ProfileShareUnreadable();
  final List<int> bytes;
  try {
    bytes = await (readBytes ?? (p) => File(p).readAsBytes())(path);
  } catch (_) {
    return const ProfileShareUnreadable();
  }
  if (bytes.length > maxProfileShareBytes) return const ProfileShareTooLarge();
  return ProfileShareReadOk(bytes);
}

/// §70 import — pick a shared profile-share file, preview what it'll create +
/// what the recipient must re-enter, and on confirm commit it into a new
/// (non-active) profile. The imported profile is a template: the user makes it
/// active and fills in their own equipment via the wizard afterward.
///
/// Shared between the Settings → Profiles screen and the §30.2 launch profile
/// box, which both offer [Import Profile] against the same daemon flow.
Future<void> runProfileImportFlow(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  final api = ref.read(profileApiProvider);
  if (api == null) {
    messenger.showSnackBar(SnackBar(
        content: Text(l10n.profileImportNoRig)));
    return;
  }

  // Pick metadata only (no file bytes) so we can size-check before reading the
  // file in — a profile share is a few KB of JSON, so anything large is a
  // mis-pick and we refuse rather than slurp it into memory. The picker itself
  // can throw (e.g. a macOS sandbox / denied-permission PlatformException), not
  // just return null — catch it so it can't become a silent unhandled rejection
  // under unawaited().
  final PlatformFile? picked;
  try {
    picked = await profileSharePicker(l10n.profileImportPick);
  } catch (e) {
    messenger.showSnackBar(SnackBar(
        content:
            Text(friendlyError(l10n, e, action: l10n.profileImportActionPick)),
        backgroundColor: AraColors.accentError));
    return;
  }
  if (picked == null) return; // user cancelled
  // Size gate + read, behind a seam so every branch (cancel, unreadable
  // length, too large, no path, read failure, grew past the ceiling) has a
  // test without the real picker (#1150).
  final List<int> bytes;
  switch (await readProfileShare(picked)) {
    case ProfileShareReadOk(bytes: final read):
      bytes = read;
    case ProfileShareUnreadable():
      messenger.showSnackBar(
          SnackBar(content: Text(l10n.profileImportUnreadable)));
      return;
    case ProfileShareTooLarge():
      messenger.showSnackBar(SnackBar(
          content: Text(l10n.profileImportTooLarge),
          backgroundColor: AraColors.accentError));
      return;
  }

  if (!context.mounted) return;
  final Map<String, dynamic> manifest;
  try {
    manifest = parseShareManifest(bytes);
  } on FormatException {
    messenger.showSnackBar(SnackBar(
        content: Text(l10n.profileImportNotShare),
        backgroundColor: AraColors.accentError));
    return;
  }
  ProfileShareImportPreview preview;
  try {
    // Spinner over the preview RPC so a slow daemon doesn't look like a no-op.
    preview = await runWithBlockingSpinner(
        context, () => api.importPreview(manifest));
  } catch (e) {
    messenger.showSnackBar(SnackBar(
        content:
            Text(friendlyError(l10n, e, action: l10n.profileImportActionRead)),
        backgroundColor: AraColors.accentError));
    return;
  }

  if (!context.mounted) return;
  final confirmed = await _confirmImport(context, preview);
  // Re-check after the dialog's async gap: the screen may have been popped
  // while it was open, which would make the post-commit ref.read/refresh run
  // against a disposed WidgetRef.
  if (!confirmed || !context.mounted) return;

  // Only a commit failure means the import didn't happen — keep it in its own
  // try so a later list-refresh failure can't masquerade as "couldn't import".
  try {
    await runWithBlockingSpinner(
        context, () => api.importCommit(preview.importToken));
  } catch (e) {
    messenger.showSnackBar(SnackBar(
        content:
            Text(friendlyError(l10n, e, action: l10n.profileImportActionImport)),
        backgroundColor: AraColors.accentError));
    return;
  }
  // The profile now exists on the daemon — confirm success regardless of the
  // refresh outcome (messenger is pre-captured, so safe even if unmounted).
  messenger.showSnackBar(SnackBar(
      content: Text(l10n.profileImportDone(preview.profileName))));
  // Best-effort reconcile of the list; only if still mounted (the commit was
  // another async gap), and a refresh failure is non-critical here.
  if (context.mounted) {
    try {
      await ref.read(profileManagementProvider.notifier).refresh();
    } catch (_) {}
  }
}

/// Runs [op] behind a blocking, non-dismissible spinner so the import RPCs give
/// feedback instead of a silent hang on a slow daemon. Mirrors the wizard's
/// save-spinner pattern (same navigator via useRootNavigator:false; PopScope
/// blocks the system-back button). Always removes the spinner, then rethrows so
/// the caller handles success/failure.
Future<T> runWithBlockingSpinner<T>(
    BuildContext context, Future<T> Function() op) async {
  final navigator = Navigator.of(context, rootNavigator: false);
  // Push an explicit spinner route we hold a handle to, then remove exactly that
  // route when done. showDialog()'s push is deferred a frame, so a synchronously
  // completing op could otherwise reach a bare Navigator.pop() before the spinner
  // is on the stack and pop the screen itself. removeRoute(spinner) targets the
  // specific route, so it's safe regardless of frame timing.
  final spinner = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: Center(child: AdaptiveProgressIndicator()),
    ),
  );
  unawaited(navigator.push(spinner));
  try {
    return await op();
  } finally {
    // Guard on the NAVIGATOR's mounted state, not the screen's context: if the
    // screen is popped mid-RPC but its parent navigator lives on, context.mounted
    // would be false and leave the (canPop:false) spinner stranded on that
    // navigator with no way to dismiss it. navigator.mounted removes the spinner
    // whenever the navigator survives, and skips only when it's truly disposed.
    if (navigator.mounted) navigator.removeRoute(spinner);
  }
}

Future<bool> _confirmImport(
    BuildContext context, ProfileShareImportPreview preview) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.l10n.profileImportTitle(preview.profileName)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Fallback so the dialog is never blank (the daemon normally sends at
            // least one warning, but a sparse preview shouldn't show an empty box).
            if (preview.warnings.isEmpty && preview.droppedFields.isEmpty)
              Text(ctx.l10n.profileImportAsk),
            for (final w in preview.warnings) ...[
              Text(w),
              const SizedBox(height: 8),
            ],
            if (preview.droppedFields.isNotEmpty) ...[
              Text(ctx.l10n.profileImportYouSetUp,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              for (final d in preview.droppedFields)
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 2),
                  child: Text('• $d',
                      style: const TextStyle(color: AraColors.textSecondary)),
                ),
            ],
            if (shareExpiryNote(ctx.l10n, preview.expiresUtc) case final note?) ...[
              const SizedBox(height: 12),
              Text(note,
                  style: const TextStyle(
                      color: AraColors.textSecondary,
                      fontStyle: FontStyle.italic,
                      fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(ctx.l10n.deviceCancel)),
        FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(ctx.l10n.profilesImport)),
      ],
    ),
  );
  return ok ?? false;
}

/// Turn a transport error into a user-facing line — prefer the daemon's
/// ProblemDetails `detail` (e.g. the 409 "select another profile first"). When
/// the server sent nothing (timeouts, connection failures, the browser's
/// CORS-masked network errors), delegate to [friendlyError] so a raw
/// DioException/XHR dump never reaches the user — the fallback's
/// `"Couldn't <action>"` wording becomes friendlyError's action.
String friendlyDaemonError(Object e, {String fallback = 'Something went wrong'}) {
  if (e is DioException) {
    // friendlyError gives the daemon's own words on a 400, 409 or 422 (#1699).
    return friendlyError(lookupAppLocalizations(const Locale('en')), e, action: _actionFromFallback(fallback));
  }
  if (e is StateError) return e.message;
  return fallback;
}

/// Derives friendlyError's action from a fallback sentence, whatever its
/// wording: `"Couldn't load the profiles"`, `"Could not load guider settings"`
/// or `"Connect failed"` all yield a meaningful verb phrase instead of the
/// generic "do that".
String _actionFromFallback(String fallback) {
  final action = fallback
      .replaceFirst(RegExp(r"^Couldn't\s+", caseSensitive: false), '')
      .replaceFirst(RegExp(r'^Could not\s+', caseSensitive: false), '')
      .replaceFirst(RegExp(r'\s+failed.*$', caseSensitive: false), '')
      .trim();
  return action.isEmpty ? 'do that' : action;
}
