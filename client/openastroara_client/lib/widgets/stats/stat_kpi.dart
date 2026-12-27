import 'package:material_ui/material_ui.dart';

import '../../theme/ara_colors.dart';

/// One figure in the Stats dashboard's list (user, 2026-11-13, mock
/// `design/preview/stats-layouts-mock.html` B): the label at the left, the
/// value at the right, a note under them when there is one.
class StatKpi extends StatelessWidget {
  final String label;
  final String value;
  final String? subtitle;

  const StatKpi({
    super.key,
    required this.label,
    required this.value,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AraColors.bgPanel,
        border: Border.all(color: AraColors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  label, // whole: it wraps beside a wide value (a date on a phone)
                  style: theme.labelMedium?.copyWith(
                    color: AraColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                value,
                maxLines: 1,
                style: theme.titleMedium?.copyWith(
                  color: AraColors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (subtitle != null)
            Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.bodySmall?.copyWith(color: AraColors.textDisabled),
            ),
        ],
      ),
    );
  }
}

/// [StatKpi]s in [columns] equal columns, each row as tall as its tallest.
class StatKpiGrid extends StatelessWidget {
  final List<Widget> children;
  final int columns;

  const StatKpiGrid({super.key, required this.children, this.columns = 2});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      for (var i = 0; i < children.length; i += columns)
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              for (var j = i; j < i + columns; j++)
                Expanded(
                  child: j < children.length
                      ? children[j]
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        ),
    ],
  );
}
