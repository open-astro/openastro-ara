import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/guiding_assistant.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';

/// A suggestion's setting name in the user's language; the model's names are English.
String guideSuggestionName(
  AppLocalizations l10n,
  GuidingAssistantSuggestion s,
) => switch (s.key) {
  'exposure' => l10n.guideSuggestExposure,
  'min_move_ra' => l10n.guideSuggestMinMoveRa,
  'min_move_dec' => l10n.guideSuggestMinMoveDec,
  'dec_backlash' => l10n.guideSuggestDecBacklash,
  'dec_guide_mode' => l10n.guideDecMode,
  'dec_algorithm' => l10n.guideSuggestDecAlgorithm,
  GuidingAssistantRecommendations.ditherRaOnlyKey => l10n.guideSuggestDither,
  _ => s.label,
};

/// A suggestion's value with the language's decimal sign; the guider names its Dec guide mode in English ("North").
String guideSuggestionValue(
  AppLocalizations l10n,
  GuidingAssistantSuggestion s,
) => switch (s.key) {
  'dec_guide_mode' => guideDecModeName(l10n, s.value.toLowerCase()) ?? s.value,
  GuidingAssistantRecommendations.ditherRaOnlyKey => l10n.guideDitherRaOnly,
  _ => l10n.decimalSign(s.value),
};

/// A Dec guide mode (auto, north, south, off) in the user's language; null for any other word.
String? guideDecModeName(AppLocalizations l10n, String mode) => switch (mode) {
  'north' => l10n.guideDecNorth,
  'south' => l10n.guideDecSouth,
  'off' => l10n.deviceOff,
  'auto' => l10n.guideDecAuto,
  _ => null,
};

/// A Dec guide mode that guides one way only (North or South).
bool isOneWayDecMode(String? mode) {
  final m = mode?.trim().toLowerCase();
  return m == 'north' || m == 'south';
}

/// Under a Dec guide mode picked by hand: with one-way Dec, PHD2 advises
/// dithering in RA only. Dither is left as it is; this only says so.
class DecOneWayDitherHint extends StatelessWidget {
  final String? decGuideMode;
  const DecOneWayDitherHint({super.key, required this.decGuideMode});

  @override
  Widget build(BuildContext context) {
    if (!isOneWayDecMode(decGuideMode)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AraSpace.s4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, size: 14, color: AraColors.accentInfo),
          const SizedBox(width: AraSpace.s4),
          Expanded(
            child: Text(
              context.l10n.guideDecOneWayDitherHint,
              key: const Key('dec-one-way-dither-hint'),
              style: AraText.caption.copyWith(color: AraColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
