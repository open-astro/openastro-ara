import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../state/sequencer/sequence_editor_state.dart';
import '../state/settings/migrated_sections.dart';

/// The sequence open in the editor has changes that are not saved.
bool hasUnsavedSequence(ProviderContainer c) =>
    c.read(sequenceEditorProvider)?.isDirty ?? false;

/// A Settings page holds changes that are not saved.
bool hasUnsavedSettings(ProviderContainer c) => migratedSections.any(
  (s) => c.read(s.provider.notifier).hasUnsavedEdits,
);

/// Whether the app may go where unsaved changes would be lost (the other
/// design, the launchpad, another sequence or profile): yes with none, else
/// the person's answer. Discard puts the saved copies back. [sequence] and
/// [settings] say which of the two would be lost there.
Future<bool> mayLoseUnsavedWork(
  BuildContext context, {
  bool sequence = true,
  bool settings = true,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  // A field still being typed in counts: leaving it commits it.
  FocusManager.instance.primaryFocus?.unfocus();
  await Future<void>.delayed(Duration.zero);
  if (!context.mounted) return false;
  final lost = (
    sequence: sequence && hasUnsavedSequence(container),
    settings: settings && hasUnsavedSettings(container),
  );
  if (!lost.sequence && !lost.settings) return true;
  final discard = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final l = ctx.l10n;
      return AlertDialog(
        title: Text(l.unsavedAsk),
        content: Text(
          [
            if (lost.sequence) l.unsavedSequence,
            if (lost.settings) l.unsavedSettings,
          ].join('\n'),
        ),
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
  if (discard != true) return false;
  if (lost.sequence) container.read(sequenceEditorProvider.notifier).revert();
  if (lost.settings) {
    for (final s in migratedSections) {
      final section = container.read(s.provider.notifier);
      if (section.hasUnsavedEdits) section.dropEdits();
    }
  }
  return true;
}
