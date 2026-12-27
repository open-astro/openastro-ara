import 'dart:convert';
// TODO(web): dart:io (File/Platform) won't compile for a web target. ARA ships
// desktop/mobile only today; add a conditional-import split for readNinaSequenceFile
// (file bytes via file_picker's `bytes`) if web is ever supported.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/box_state.dart' show newRigInfoProvider;
import '../../state/saved_server_state.dart' show activeServerProvider;
import '../../state/sequencer/draft_sequences_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../util/nina_import.dart';
import '../../theme/ara_colors.dart';

/// Upper bound on a picked NINA sequence file. Real exports are KBs; 32 MiB is
/// far above any plausible sequence while still bounding memory before decode.
const int _maxSequenceFileBytes = 32 * 1024 * 1024;

/// Why reading a picked sequence file failed — drives a specific user message
/// (too-large, can't-read, and unparseable each need different wording).
enum NinaFileError { tooLarge, readError, notJson }

/// Outcome of [readNinaSequenceFile]: on success [nina] and [name] are set and
/// [error] is null; on failure [error] says which message to show.
class NinaFileReadResult {
  const NinaFileReadResult.success(this.nina, this.name) : error = null;
  const NinaFileReadResult.failure(this.error) : nina = null, name = null;

  final Map<String, dynamic>? nina;

  /// The sequence name to fall back to — the file's basename without `.json`.
  final String? name;
  final NinaFileError? error;

  bool get ok => error == null;
}

/// Read + validate a picked sequence file off disk (size cap → JSON decode →
/// object-shape check) without touching the UI, so the size/non-object paths
/// are unit-testable. The caller maps [NinaFileReadResult.error] to a message.
Future<NinaFileReadResult> readNinaSequenceFile(String path) async {
  String contents;
  // I/O phase — a too-large file, a revoked permission, or an unplugged drive
  // is a read failure, distinct from a file we read fine but couldn't parse.
  // NINA sequences are KBs; cap before reading so an accidental huge file can't
  // spike memory in jsonDecode.
  try {
    final file = File(path);
    if (await file.length() > _maxSequenceFileBytes) {
      return const NinaFileReadResult.failure(NinaFileError.tooLarge);
    }
    contents = await file.readAsString();
  } on FileSystemException catch (e, st) {
    debugPrint('[sequencer] NINA file read failed: $e\n$st');
    return const NinaFileReadResult.failure(NinaFileError.readError);
  }
  // Parse phase — bad bytes / wrong shape is a "not a sequence" problem.
  try {
    final decoded = jsonDecode(contents);
    if (decoded is! Map<String, dynamic>) {
      return const NinaFileReadResult.failure(NinaFileError.notJson);
    }
    // Split on either separator so a path is handled the same on every host
    // (a Windows path can carry '\', a posix one '/') — more robust than
    // Platform.pathSeparator, which only matches the current OS.
    final base = path.split(RegExp(r'[/\\]')).last;
    final name = base.toLowerCase().endsWith('.json')
        ? base.substring(0, base.length - 5)
        : base;
    return NinaFileReadResult.success(decoded, name);
  } on FormatException catch (e, st) {
    debugPrint('[sequencer] NINA file parse failed: $e\n$st');
    return const NinaFileReadResult.failure(NinaFileError.notJson);
  }
}

/// The user-facing message for a [NinaFileError]. A file that is not JSON gets
/// the importer's own refusal sentence: it is not a NINA sequence.
String ninaFileErrorMessage(AppLocalizations l10n, NinaFileError error) =>
    switch (error) {
      NinaFileError.tooLarge => l10n.sequenceImportTooLarge,
      NinaFileError.readError => l10n.sequenceImportReadError,
      NinaFileError.notJson => l10n.sequenceImportNotNina,
    };

/// The sentence for a [NinaImportWarning] (docs/specs/sequence-v2.md, "What the
/// user is told").
String ninaWarningText(AppLocalizations l10n, NinaImportWarning warning) =>
    switch (warning.what) {
      NinaWarning.step => l10n.sequenceImportStep(warning.name),
      NinaWarning.loop => l10n.sequenceImportLoop(warning.name, warning.where),
      NinaWarning.safetyLoop => l10n.sequenceImportSafetyLoop(warning.where),
      NinaWarning.device => l10n.sequenceImportDevice(
        warning.name,
        warning.where,
      ),
    };

/// §38.4 — let the user pick a NINA sequence `.json` and import it. A cancelled
/// pick is a no-op; an oversized / unreadable / non-JSON file surfaces a
/// specific SnackBar. On a valid file it delegates to [importSequenceFromJson].
///
/// Returns true only when a sequence was actually imported, so the caller can
/// keep the Load dialog open on a cancel/error (and close it only on success).
Future<bool> pickAndImportSequence(BuildContext context, WidgetRef ref) async {
  final picked = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: ['json'],
  );
  // `path` is populated on desktop/mobile (ARA's targets); Flutter Web surfaces
  // file content via `bytes` instead, so a `bytes` path would be needed before
  // web is supported (a null path here reads as a cancel).
  final path = picked?.path;
  if (path == null) return false; // cancelled

  final read = await readNinaSequenceFile(path);
  if (!read.ok) {
    // Resolve the messenger only after confirming the context is still mounted
    // (it survived the picker await), so we never reach for a disposed Scaffold.
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ninaFileErrorMessage(context.l10n, read.error!)),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
    return false;
  }

  if (!context.mounted) return false;
  final nina = read.nina!;
  // Prefer the NINA root's own name; fall back to the file name.
  final rootName = nina['Name'];
  final name = (rootName is String && rootName.trim().isNotEmpty)
      ? rootName.trim()
      : read.name!;
  final id = await importSequenceFromJson(
    context,
    ref,
    name: name,
    ninaJson: nina,
  );
  return id != null;
}

/// Import an already-decoded NINA sequence body: make the upload of it, show
/// the warnings (one per placeholder or unmatched device) and upload only when
/// the user confirms. On success: refresh the list so the new sequence appears,
/// select it (→ the tab loads it into the tree) and confirm in a SnackBar. A
/// file the importer refuses, and a failed upload, show a SnackBar; a cancelled
/// confirmation shows nothing. Returns the created sequence id, or null when
/// nothing was imported.
Future<String?> importSequenceFromJson(
  BuildContext context,
  WidgetRef ref, {
  required String name,
  required Map<String, dynamic> ninaJson,
}) async {
  final api = ref.read(sequenceApiProvider);
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;

  // Translation is CLIENT-side (PORT_DECISIONS 2026-07-15) — the file lives on
  // this machine; only the create is a daemon call, and offline the result
  // lands as a local draft that pushes on reconnect.
  final NinaImportTranslation translated;
  try {
    translated = ninaSequenceToUpload(ninaJson);
  } on NinaImportRefused catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(switch (e.refusal) {
          NinaRefusal.notNina => l10n.sequenceImportNotNina,
          NinaRefusal.sharedNode => l10n.sequenceImportSharedNode,
        }),
        backgroundColor: AraColors.accentError,
      ),
    );
    return null;
  }

  // The user sees what will not run BEFORE anything is uploaded or saved.
  final warnings = [...translated.warnings];
  if (warnings.any((w) => w.what == NinaWarning.safetyLoop) &&
      await _rigRunsSafetyLoops(ref)) {
    warnings.removeWhere((w) => w.what == NinaWarning.safetyLoop);
  }
  if (warnings.isNotEmpty) {
    if (!context.mounted) return null;
    final confirmed = await _confirmWarnings(context, name, warnings);
    if (!confirmed) return null;
  }

  // Stable per logical import so a retried create dedupes (PR E) — minted
  // BEFORE the branch so a degraded connected create can stamp the same key
  // into the fallback draft (the eventual push then dedupes server-side even
  // if the "failed" create actually landed).
  final importKey =
      'import-${DateTime.now().microsecondsSinceEpoch}-${identityHashCode(ninaJson).toRadixString(16)}';

  // Save the translated body as a local draft (the offline path, and the
  // degraded-connected fallback). Throws on a failed disk write.
  Future<String> saveAsDraft() => ref
      .read(draftSequencesProvider.notifier)
      .create(name, translated.body, pushKey: importKey);

  String id;
  try {
    if (api == null) {
      // Offline import → a local draft (§2).
      id = await saveAsDraft();
    } else {
      try {
        id = await api.create(
          name,
          translated.body,
          description:
              'Imported from NINA', // l10n-ok: stored data, not shown here
          idempotencyKey: importKey,
        );
      } on DioException catch (e) {
        // A chosen server isn't necessarily a reachable one. Pure transport failure
        // (no response at all) → degrade to a local draft, same as
        // create_imaging_run: the translation isn't lost, and the draft's
        // stamped pushKey dedupes if the create actually landed.
        if (e.response != null) rethrow;
        id = await saveAsDraft();
      }
    }
  } catch (_) {
    if (context.mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.sequenceImportFailed),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
    return null;
  }

  // Check mounted BEFORE touching `ref`: the import succeeded, but if the
  // widget was disposed during the await, `ref.invalidate`/`ref.read` would
  // throw a StateError on a defunct Ref.
  if (!context.mounted) return id;

  // Surface the new sequence: invalidate the list so it re-fetches (and shows the
  // import) next time it's watched, and select it so the tab loads it now.
  // invalidate (not notifier.refresh) so this works even when the autoDispose
  // list provider currently has no listeners.
  ref.invalidate(sequenceListProvider);
  if (id.isNotEmpty) {
    ref.read(selectedSequenceIdProvider.notifier).select(id);
  }
  messenger.showSnackBar(
    SnackBar(content: Text(l10n.sequenceImportDone(name))),
  );
  return id;
}

/// Whether the rig runs a loop on the safety monitor. No rig, and one that
/// gives no answer, count as an older one, which does not.
Future<bool> _rigRunsSafetyLoops(WidgetRef ref) async {
  final server = ref.read(activeServerProvider);
  if (server == null) return false;
  try {
    return (await ref.read(newRigInfoProvider)(server)).safetyLoops;
  } catch (_) {
    return false;
  }
}

/// Lists [warnings] and asks whether to import anyway. Dismissing the dialog is
/// a cancel.
Future<bool> _confirmWarnings(
  BuildContext context,
  String name,
  List<NinaImportWarning> warnings,
) async {
  final l10n = context.l10n;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.sequenceImportConfirmTitle(name)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.sequenceImportConfirmBody),
              for (final w in warnings)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    ninaWarningText(l10n, w),
                    style: const TextStyle(color: AraColors.textSecondary),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n.sequenceImportCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(l10n.sequenceImportConfirm),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
