import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../services/tonight_sky_api.dart';
import '../../state/stats/stats_targets_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/banked_hours.dart';

/// Why [object] is suggested tonight: the ranker's reasons, the filter advice,
/// the hours it needs, what is captured already and the sub length. The same
/// in both looks, each in its own [style].
class TargetWhy extends ConsumerWidget {
  const TargetWhy({super.key, required this.object, required this.style});

  final TonightSkyObject object;
  final TextStyle? style;

  /// Whether there is anything to say.
  static bool has(TonightSkyObject o) => o.scoreReasons?.isNotEmpty ?? false;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final quiet = style?.copyWith(color: AraColors.textSecondary);
    final targets = ref.watch(statsTargetsProvider).value;
    final captured = targets == null || targets.isEmpty
        ? null
        : bankedHoursFor(targets, id: object.id, name: object.name);
    return Column(
      key: Key('why-${object.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        for (final r in object.scoreReasons ?? const <String>[])
          Text('• ${l10n.decimalSign(r)}', style: quiet),
        if (object.adviceReason case final advice?)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(l10n.decimalSign(advice), style: quiet),
          ),
        // How many hours this target needs from this sky, in honest tiers.
        if (object.integrationBudget case final budget?)
          Text(
            l10n.whyHoursNeeded(l10n.decimalSign(budget)),
            style: style?.copyWith(color: AraColors.accentInfo),
          ),
        if (captured != null)
          Text(
            l10n.whyCaptured(l10n.decimal(captured, 1)),
            style: style?.copyWith(color: AraColors.accentConnected),
          ),
        if (object.optimalSubS case final sub?) ...[
          Text(l10n.whySubLength(_formatSub(l10n, sub)), style: style),
          // The credit is a condition of the permission to use the criterion.
          Text(l10n.whySubCredit, style: quiet?.copyWith(fontSize: 10)),
        ],
      ],
    );
  }

  /// The way imagers say it: whole seconds below 2 minutes ("90 s"), minutes
  /// above ("10 min"); narrowband under a dark sky routinely runs to many.
  static String _formatSub(AppLocalizations l10n, double seconds) => seconds < 120
      ? '${seconds.round()} s'
      : '${l10n.decimal(seconds / 60, seconds >= 600 ? 0 : 1)} min';
}
