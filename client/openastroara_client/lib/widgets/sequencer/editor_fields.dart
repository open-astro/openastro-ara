/// The plain text and number fields that the editors of the sequence field panel
/// share.
library;

import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/sequence/instruction_catalog.dart' show InstructionField;
import '../../theme/ara_colors.dart';
import '../../util/typed_number.dart';

/// A labelled free-text field for the name of a container or of its target.
/// Commits every keystroke straight to the raw body (an empty name is allowed —
/// the tree falls back to the catalog label for it). Like [NumField], it owns a
/// controller and re-syncs in [didUpdateWidget] when [name] changes externally
/// (e.g. a future undo/redo) so the displayed text can't lag the model. The
/// path-based [Key] in the parent still gives a fresh editor per selection.
class NameEditor extends StatefulWidget {
  const NameEditor({
    super.key,
    required this.label,
    required this.fieldKey,
    required this.name,
    required this.onChanged,
  });

  final String label;

  /// The [Key] of the text field itself.
  final Key fieldKey;

  final String name;
  final ValueChanged<String> onChanged;

  @override
  State<NameEditor> createState() => _NameEditorState();
}

class _NameEditorState extends State<NameEditor> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.name,
  );

  @override
  void didUpdateWidget(NameEditor old) {
    super.didUpdateWidget(old);
    // Re-seed only on a genuine external change, and never clobber an identical
    // value mid-edit (would move the caret): the guard on _controller.text keeps
    // the user's own keystroke-driven updates untouched.
    if (widget.name != old.name && _controller.text != widget.name) {
      _controller.text = widget.name;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        widget.label,
        style: const TextStyle(color: AraColors.textSecondary, fontSize: 12),
      ),
      const SizedBox(height: 4),
      TextField(
        key: widget.fieldKey,
        controller: _controller,
        style: const TextStyle(color: AraColors.textPrimary, fontSize: 13),
        decoration: const InputDecoration(
          isDense: true,
          border: OutlineInputBorder(),
        ),
        onChanged: widget.onChanged,
      ),
    ],
  );
}

/// Runs [onLeave] when the field below loses the focus: a text that is no
/// number then gives way to the value the plan holds.
class OnLeave extends StatelessWidget {
  const OnLeave({super.key, required this.onLeave, required this.child});
  final VoidCallback onLeave;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      if (!focused) onLeave();
    },
    child: child,
  );
}

/// A controlled non-negative numeric field (int or double) clamped to an
/// optional `[min, max]`. A committed value is always in range: an out-of-range
/// entry snaps to the bound AND the displayed text is corrected, so the field
/// can never diverge from the model. An empty/partial entry is transient
/// (mid-edit) and commits nothing until it parses.
class NumField extends StatefulWidget {
  const NumField({
    super.key,
    required this.value,
    required this.onChanged,
    required this.isInt,
    this.min,
    this.max,
    this.enabled = true,
    this.signed = false,
    this.thousands = false,
  });
  final num value;
  final ValueChanged<num> onChanged;
  final bool isInt;
  final num? min;
  final num? max;
  final bool enabled;

  /// Allow a leading minus (e.g. an altitude/horizon offset that may be
  /// negative). Off by default — most fields are non-negative.
  final bool signed;

  /// [InstructionField.thousands].
  final bool thousands;

  @override
  State<NumField> createState() => _NumFieldState();
}

class _NumFieldState extends State<NumField> {
  late final TextEditingController _controller = TextEditingController(
    text: _fmt(widget.value),
  );

  String _fmt(num v) {
    // Display the in-range value (same clamp as on commit), so an out-of-range
    // model value — e.g. a server-supplied 59.9995 — shows as 59.999, never a
    // rounded-up 60. The model stays verbatim until the user actually edits.
    final c = _clamp(v);
    if (widget.isInt) return '${c.toInt()}';
    final d = c.toDouble();
    if (d == d.truncateToDouble()) return '${d.toInt()}';
    // TRUNCATE (not round) to ≤3 decimals + strip trailing zeros: a float
    // artifact like 30.300000000000004 shows 30.3, and an in-range 29.9995 shows
    // 29.999 (rounding would flip it to '30' while the model still holds 29.9995).
    // The 1e-9 nudge absorbs IEEE-754 representation noise (30.3 is stored as
    // 30.29999…, so a bare floor would truncate to 30.299); it's far below the
    // 3-decimal resolution, so a genuine 59.9995 still floors to 59.999.
    final t = (d * 1000 + 1e-9).floorToDouble() / 1000;
    if (t == t.truncateToDouble()) return '${t.toInt()}';
    return t
        .toStringAsFixed(3)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  @override
  void didUpdateWidget(NumField old) {
    super.didUpdateWidget(old);
    // Text that already reads as the value stays as it was typed ("3,70").
    if (widget.value != old.value &&
        _read(_controller.text) != _clamp(widget.value)) {
      _controller.text = _fmt(widget.value);
    }
  }

  num? _read(String text) => widget.isInt
      ? context.l10n.readWhole(text)
      : context.l10n.readNumber(text, thousands: widget.thousands);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  num _clamp(num v) {
    if (widget.min != null && v < widget.min!) return widget.min!;
    if (widget.max != null && v > widget.max!) return widget.max!;
    return v;
  }

  void _onChanged(String s) {
    final v = _read(s);
    if (v == null) return; // transient — keep the model, allow retyping
    final clamped = _clamp(v);
    if (clamped != v) {
      final t = _fmt(clamped);
      _controller.value = TextEditingValue(
        text: t,
        selection: TextSelection.collapsed(offset: t.length),
      );
    }
    // Skip a no-op write (e.g. retyping the current value) to avoid a redundant
    // setNodeField + rebuild.
    if (clamped == widget.value) return;
    widget.onChanged(clamped);
  }

  @override
  Widget build(BuildContext context) => OnLeave(
    onLeave: () {
      final text = _controller.text;
      if (text.isNotEmpty && _read(text) == null) {
        _controller.text = _fmt(widget.value);
      }
    },
    child: TextField(
      controller: _controller,
      enabled: widget.enabled,
      keyboardType: TextInputType.numberWithOptions(
        decimal: !widget.isInt,
        signed: widget.signed,
      ),
      inputFormatters: NumberInput.of(
        decimal: !widget.isInt,
        signed: widget.signed,
      ),
      style: const TextStyle(color: AraColors.textPrimary, fontSize: 13),
      textAlign: TextAlign.center,
      decoration: const InputDecoration(
        isDense: true,
        border: OutlineInputBorder(),
        // The default horizontal padding ate ~24px of a 44px box and clipped
        // two-digit values ("20" → "2("): compact padding + centered text.
        contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 9),
      ),
      onChanged: _onChanged,
    ),
  );
}
