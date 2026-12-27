import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/wizard_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/typed_number.dart';

/// Shared chrome + field widgets for the real §37 wizard screens. Every
/// gear screen renders inside [WizardScreenScaffold] so the stage header,
/// the "this screen was skipped" banner, and the 560px reading column match
/// the placeholder layout they replace.

/// Standard scaffold for a wizard screen body: stage label + title + the
/// skipped banner (driven by the live draft) + a scrolling column of form
/// rows constrained to a comfortable reading width.
class WizardScreenScaffold extends ConsumerWidget {
  final int step;
  final List<Widget> children;

  /// Optional one-line intro under the title (the "what this screen does"
  /// line — keeps screens self-explanatory without a tooltip).
  final String? intro;

  /// Hears of each number field of the step whose text cannot be read, and
  /// when that is over, so that the step can wait for it.
  final void Function(Object field, bool bad)? onUnreadable;

  const WizardScreenScaffold({
    super.key,
    required this.step,
    required this.children,
    this.intro,
    this.onUnreadable,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    assert(ProfileWizard.steps.containsKey(step), 'Unknown wizard step $step');
    final info = ProfileWizard.steps[step]!;
    // Watch only the skipped-set membership so the banner appears/clears when
    // the user toggles Skip, without rebuilding on unrelated draft edits.
    final wasSkipped = ref.watch(wizardControllerProvider
        .select((s) => s.draft.skippedScreens.contains(step)));
    // The stages are the way through a new profile; an edit has none.
    final editing = ref.watch(
      wizardControllerProvider.select((s) => s.edit != null),
    );

    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!editing) Text(
                  context.l10n.wizardKitStage(info.stage, info.stageLabel(context.l10n)),
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: AraColors.textSecondary,
                        letterSpacing: 0.6,
                      ),
                ),
                const SizedBox(height: 4),
                Text(info.title(context.l10n),
                    style: Theme.of(context).textTheme.headlineSmall),
                if (intro != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    intro!,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: AraColors.textSecondary,
                        ),
                  ),
                ],
                if (wasSkipped) ...[
                  const SizedBox(height: 16),
                  const _SkippedBanner(),
                ],
                const SizedBox(height: 20),
                ...children,
                // Trailing breathing room so the last field clears the nav bar.
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SkippedBanner extends StatelessWidget {
  const _SkippedBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AraColors.accentBusy.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: AraColors.accentBusy),
      ),
      child: Text(
        context.l10n.wizardKitSkipped,
        style: Theme.of(context)
            .textTheme
            .bodySmall
            ?.copyWith(color: AraColors.accentBusy),
      ),
    );
  }
}

/// The most lines of a note or an error under a field: enough for the longest
/// one with large letters on a phone. Past it Flutter cuts the text with "…".
const kWizardNoteLines = 16;

/// A labelled text field bound to the draft. Writes back on every change so
/// the draft is always current when the user navigates away or hits Save &
/// Exit — wizard screens never rely on an explicit "apply" step.
class WizardTextField extends StatefulWidget {
  final String label;
  final String? hint;
  final String? helperText;
  final String? errorText;
  final String? initialValue;
  final bool required;

  /// Hides the text as typed (a secret, #1580).
  final bool obscureText;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String> onChanged;

  /// §37 clear-field affordance. When set, the field shows a reset suffix
  /// button that empties the text and invokes this callback — the screen marks
  /// the field in `ProfileDraft.clearedFields` so Save writes the section
  /// DEFAULT instead of keeping the cloned profile's value (a blank field
  /// alone means "keep"). Typing again un-marks it via the screen's
  /// [onChanged].
  final VoidCallback? onCleared;

  /// Told when the text of a number field becomes unreadable (true) and when
  /// it no longer is, or the field goes away (false). Without it the
  /// [WizardScreenScaffold] around the field is told.
  final void Function(Object field, bool bad)? onUnreadable;

  const WizardTextField({
    super.key,
    required this.label,
    required this.onChanged,
    this.hint,
    this.helperText,
    this.errorText,
    this.initialValue,
    this.required = false,
    this.obscureText = false,
    this.keyboardType,
    this.inputFormatters,
    this.onCleared,
    this.onUnreadable,
  });

  @override
  State<WizardTextField> createState() => _WizardTextFieldState();
}

class _WizardTextFieldState extends State<WizardTextField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hold =
        widget.onUnreadable ??
        context
            .findAncestorWidgetOfExactType<WizardScreenScaffold>()
            ?.onUnreadable;
  }

  @override
  void dispose() {
    _report(false);
    _controller.dispose();
    super.dispose();
  }

  /// Told while the text is no number. The draft keeps its last good number
  /// meanwhile, which must not be saved in place of what the field shows.
  void Function(Object field, bool bad)? _hold;
  bool _bad = false;

  void _report(bool bad) {
    if (bad != _bad) _hold?.call(this, bad);
    _bad = bad;
  }

  NumberFormatter? get _number =>
      widget.inputFormatters?.whereType<NumberFormatter>().firstOrNull;

  /// Why nothing is taken of the text in a number field.
  String? _unreadable() {
    final number = _number, l10n = context.l10n, text = _controller.text;
    if (number == null || text.trim().isEmpty || number.reads(l10n, text)) {
      return null;
    }
    return number.whole ? l10n.numberNotWhole : l10n.numberUnreadable;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        controller: _controller,
        obscureText: widget.obscureText,
        keyboardType: widget.keyboardType,
        inputFormatters: widget.inputFormatters,
        onChanged: (text) {
          if (_number != null) setState(() => _report(_unreadable() != null));
          widget.onChanged(text);
        },
        style: const TextStyle(color: AraColors.textPrimary),
        decoration: InputDecoration(
          labelText: widget.required ? '${widget.label} *' : widget.label,
          hintText: widget.hint,
          helperText: widget.helperText,
          errorText: _unreadable() ?? widget.errorText,
          helperMaxLines: kWizardNoteLines,
          errorMaxLines: kWizardNoteLines,
          filled: true,
          fillColor: AraColors.bgInput,
          border: const OutlineInputBorder(),
          suffixIcon: widget.onCleared == null
              ? null
              : IconButton(
                  tooltip: context.l10n.wizardKitResetOnSave,
                  icon: const Icon(Icons.settings_backup_restore, size: 18),
                  onPressed: () {
                    _controller.clear();
                    widget.onCleared!();
                  },
                ),
        ),
      ),
    );
  }
}

/// A labelled dropdown bound to an enum/value. Selecting writes back to the
/// draft via [onChanged].
class WizardDropdown<T> extends StatelessWidget {
  final String label;
  final T value;
  final List<DropdownMenuEntry<T>> entries;
  final ValueChanged<T?> onChanged;
  final String? helperText;

  /// [helperText] is a warning.
  final bool warning;

  const WizardDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.entries,
    required this.onChanged,
    this.helperText,
    this.warning = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownMenu<T>(
            initialSelection: value,
            label: Text(label),
            expandedInsets: EdgeInsets.zero,
            onSelected: onChanged,
            dropdownMenuEntries: entries,
          ),
          if (helperText != null) ...[
            const SizedBox(height: 4),
            Text(
              helperText!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: warning
                        ? AraColors.accentWarning
                        : AraColors.textSecondary,
                  ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A small read-only "derived value" chip — used for focal ratio, image
/// scale, etc. that the wizard computes from the user's inputs.
class WizardDerivedValue extends StatelessWidget {
  final String label;
  final String value;

  const WizardDerivedValue({super.key, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AraColors.bgPanelAlt,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: AraColors.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: AraColors.textSecondary)),
            const SizedBox(width: 12),
            // Long derived strings (e.g. "1.49 arcsec/pixel — wide-field DSO")
            // must wrap instead of overflowing the row.
            Expanded(
              child: Text(value,
                  textAlign: TextAlign.right,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: AraColors.textPrimary)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Section heading inside a screen (e.g. "Backlash compensation").
class WizardSectionHeader extends StatelessWidget {
  final String text;
  const WizardSectionHeader(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, top: 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: AraColors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

/// The characters the numeric fields take.
typedef WizardInput = NumberInput;
