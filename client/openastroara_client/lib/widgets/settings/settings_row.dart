import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../help_icon.dart';
import '../../state/settings/settings_nav.dart';
import '../../theme/ara_colors.dart';

/// A settings row: [label] in its column, then [field]. Too narrow for both (a
/// phone held upright), the field goes under its label, or, when it is as small
/// as a switch ([beside]), stays at the end of the label's line.
class SettingsLabelledField extends StatelessWidget {
  const SettingsLabelledField({
    super.key,
    this.label,
    required this.field,
    this.beside = false,
    this.crossAxisAlignment = CrossAxisAlignment.center,
  });

  /// Null for a note or button that belongs under the row above it.
  final Widget? label;
  final Widget field;
  final bool beside;

  /// Side by side only.
  final CrossAxisAlignment crossAxisAlignment;

  /// The label's 280 px column and room for a field.
  static const double sideBySide = 480;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.maxWidth >= sideBySide
        ? Row(
            crossAxisAlignment: crossAxisAlignment,
            children: [
              SizedBox(width: 280, child: label),
              if (beside) field else Expanded(child: field),
            ],
          )
        : beside
        ? Row(
            children: [
              Expanded(child: label ?? const SizedBox()),
              const SizedBox(width: 8),
              field,
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (label case final label?) ...[label, const SizedBox(height: 4)],
              field,
            ],
          ),
  );
}

/// Reusable label/value row for read-only settings panels.
class SettingsRow extends StatelessWidget {
  final String label;
  final String value;
  final String? hint;
  final String? helpKey;
  const SettingsRow({
    super.key,
    required this.label,
    required this.value,
    this.hint,
    this.helpKey,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SettingsLabelledField(
        crossAxisAlignment: CrossAxisAlignment.start,
        label: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(label,
                      style:
                          Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: AraColors.textSecondary,
                              )),
                ),
                if (helpKey != null) HelpIcon(helpKey: helpKey!),
              ],
            ),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  hint!,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: AraColors.textDisabled,
                      ),
                ),
              ),
          ],
        ),
        field: Text(value, style: Theme.of(context).textTheme.bodyMedium),
      ),
    );
  }
}

/// Section divider with title, for grouping rows inside a panel.
class SettingsSectionHeader extends StatelessWidget {
  final String title;

  /// Optional action riding on the header's baseline (a "See every header"
  /// link, a Rescan button) — the Apple pattern of putting the section's
  /// one action where the eye already is.
  final Widget? trailing;
  const SettingsSectionHeader(this.title, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    final text = Text(
      title,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: AraColors.textPrimary,
            letterSpacing: 0.4,
          ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
      child: trailing == null
          ? text
          : Row(
              children: [
                Expanded(child: text),
                trailing!,
              ],
            ),
    );
  }
}


/// Marks its [child] when a search hit or a link points at [settingId]: scrolls
/// it into view and draws a yellow border that fades (§61.2). The list around
/// it must build all its rows, or a row further down has no place to go to.
class SearchHighlight extends ConsumerStatefulWidget {
  final String settingId;
  final Widget child;

  const SearchHighlight({
    super.key,
    required this.settingId,
    required this.child,
  });

  @override
  ConsumerState<SearchHighlight> createState() => _SearchHighlightState();
}

class _SearchHighlightState extends ConsumerState<SearchHighlight> {
  @override
  void initState() {
    super.initState();
    // Picked before its page opened.
    _show(ref.read(highlightedSettingProvider));
  }

  void _show(String? hit) {
    if (hit != widget.settingId) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 0.2);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(highlightedSettingProvider, (_, hit) => _show(hit));
    final lit = ref.watch(highlightedSettingProvider) == widget.settingId;
    // In front, so the row keeps its place among its neighbours.
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      foregroundDecoration: BoxDecoration(
        border: Border.all(
          color: lit ? AraColors.searchHighlight : Colors.transparent,
          width: 2,
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      child: widget.child,
    );
  }
}
