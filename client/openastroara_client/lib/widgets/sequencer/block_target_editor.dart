/// The target of a Deep Sky Object block, on the block and on the steps in it.
library;

import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/sequence/block_target.dart';
import '../../models/sequence/camera_turns.dart' show sameFramingAngle;
import '../../models/sequence/instruction_catalog.dart' show defaultTarget;
import '../../models/sequence/nina_dom.dart' show copyOfValue;
import '../../state/sequencer/sequence_editor_state.dart'
    show SequenceEditorController;
import '../../theme/ara_colors.dart';
import 'coordinates_editor.dart';
import 'editor_fields.dart';

/// The block's own `Target`: its name and coordinates. Every change writes the
/// whole object back and keeps what is not shown (the angle of an import).
class BlockTargetEditor extends StatelessWidget {
  const BlockTargetEditor({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final Object? value;
  final ValueChanged<Map<String, dynamic>> onChanged;

  @override
  Widget build(BuildContext context) {
    final target = value is Map
        ? Map<String, dynamic>.from(value as Map)
        : defaultTarget;
    final name = target['TargetName'];
    final coordinates = target['InputCoordinates'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NameEditor(
          label: context.l10n.sequenceBlockTargetName,
          fieldKey: const Key('Target_name'),
          name: name is String ? name : '',
          onChanged: (v) => onChanged({...target, 'TargetName': v}),
        ),
        const SizedBox(height: 8),
        CoordinatesEditor(
          fieldKey: 'Target',
          value: coordinates,
          onChanged: (v) => onChanged({...target, 'InputCoordinates': v}),
        ),
        if (positionIn(coordinates) == null)
          _Note(context.l10n.sequenceBlockHasNoTarget, warns: true),
      ],
    );
  }
}

/// The coordinates of [step], a go-to: where it goes, and in a Deep Sky Object
/// [block] whether that is the target of the block. Typing here gives the step
/// coordinates of its own.
class GoToTargetEditor extends StatelessWidget {
  const GoToTargetEditor({
    super.key,
    required this.step,
    required this.block,
    required this.write,
  });

  final Map<String, dynamic> step;

  /// Null outside any block.
  final Map<String, dynamic>? block;

  /// Writes these fields of the step ([SequenceEditorController.setNodeFields]).
  final void Function(Map<String, Object?> fields, {bool typed}) write;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final block = this.block;
    if (block == null) {
      final own = step['Coordinates'];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CoordinatesEditor(
            fieldKey: 'Coordinates',
            value: own,
            onChanged: (v) =>
                write({'Coordinates': v, ...sameFramingAngle(step)}),
          ),
          if (positionIn(own) == null)
            _Note(l10n.sequenceStepHasNoCoordinates, warns: true),
        ],
      );
    }
    final follows = goesToBlockTarget(step);
    final target = blockTargetCoordinates(block);
    final hasTarget = positionIn(target) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CoordinatesEditor(
          fieldKey: 'Coordinates',
          value: follows ? target : step['Coordinates'],
          onChanged: (v) => write({
            'Coordinates': v,
            'Inherited': false,
            ...sameFramingAngle(step),
          }),
        ),
        if (follows)
          hasTarget
              ? _Note(l10n.sequenceStepGoesToBlockTarget(blockTargetName(block)))
              : _Note(l10n.sequenceStepBlockHasNoTarget, warns: true)
        else if (hasTarget) ...[
          _Note(l10n.sequenceStepHasOwnCoordinates),
          TextButton(
            onPressed: () =>
                write({
                  'Coordinates': copyOfValue(target),
                  'Inherited': true,
                  ...sameFramingAngle(step),
                }, typed: false),
            child: Text(
              l10n.sequenceStepUseBlockTarget(blockTargetName(block)),
            ),
          ),
        ],
      ],
    );
  }
}

/// In place of the coordinates of a loop condition: in a block with a target the
/// rig always gives it that target.
class UsesBlockTarget extends StatelessWidget {
  const UsesBlockTarget({super.key, required this.block});

  final Map<String, dynamic> block;

  @override
  Widget build(BuildContext context) =>
      _Note(context.l10n.sequenceUsesBlockTarget(blockTargetName(block)));
}

/// The coordinates of Center After Drift. The rig stays where the plan sent the
/// mount, so [editor], the trigger's own, counts only in a plan that says nothing.
class DriftPlaceEditor extends StatelessWidget {
  const DriftPlaceEditor({super.key, required this.block, required this.editor});

  /// The block with a target around the trigger; null: none.
  final Map<String, dynamic>? block;
  final Widget editor;

  @override
  Widget build(BuildContext context) {
    final block = this.block;
    return block != null
        ? _Note(context.l10n.sequenceDriftStaysInBlock(blockTargetName(block)))
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [editor, _Note(context.l10n.sequenceDriftStays)],
          );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.warns = false});

  final String text;
  final bool warns;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(
      text,
      style: TextStyle(
        color: warns ? AraColors.accentWarning : AraColors.textSecondary,
        fontSize: 12,
      ),
    ),
  );
}
