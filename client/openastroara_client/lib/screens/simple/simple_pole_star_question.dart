import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/polar_align.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';

/// Simple's question before Polar Align starts: can the scope see the pole
/// star (Polaris in the north, Sigma Octantis in the south)? Yes starts from
/// Home; No says where to point and starts from where the mount points once
/// the user presses Start. Returns the start mode ([PolarAlignStartModes]),
/// or null when the user cancels.
///
/// [sideways]: on a phone held sideways the two answers stand side by side.
Future<String?> askPoleStar(
  BuildContext context, {
  required bool southern,
  bool sideways = false,
}) =>
    showDialog<String>(
      context: context,
      barrierColor: AraColors.dialogScrim,
      builder: (_) =>
          SimplePoleStarQuestion(southern: southern, sideways: sideways),
    );

/// The question's dialog: the two answers, then (after No) where to point and
/// Start. Scrolls on a short screen; every button at least 44 px high.
class SimplePoleStarQuestion extends StatefulWidget {
  const SimplePoleStarQuestion({
    super.key,
    required this.southern,
    this.sideways = false,
  });

  /// Low and wide: the answers side by side, or the second is out of sight.
  final bool sideways;

  /// The site is south of the equator: σ Octantis, and point north.
  final bool southern;

  @override
  State<SimplePoleStarQuestion> createState() => _SimplePoleStarQuestionState();
}

class _SimplePoleStarQuestionState extends State<SimplePoleStarQuestion> {
  bool _pointing = false;

  static const _minTap = Size(0, 56);

  Widget _answer({
    required Key key,
    required String title,
    required String sub,
    required bool primary,
    required VoidCallback onPressed,
  }) {
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: AraFontSize.simpleHeading,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          sub,
          style: const TextStyle(
            fontSize: AraFontSize.simpleUnit,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(_minTap),
      alignment: Alignment.centerLeft,
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: AraSpace.s16, vertical: AraSpace.s8),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AraRadius.pill),
        ),
      ),
    );
    return primary
        ? FilledButton(
            key: key,
            style: style,
            onPressed: onPressed,
            child: label,
          )
        : OutlinedButton(
            key: key,
            style: style,
            onPressed: onPressed,
            child: label,
          );
  }

  /// Side by side only while each has room for its words.
  List<Widget> _answers(List<Widget> answers) =>
      widget.sideways && MediaQuery.textScalerOf(context).scale(1) <= 1.3
      ? [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AraSpace.s12,
              children: [for (final a in answers) Expanded(child: a)],
            ),
          ),
        ]
      : answers;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final south = widget.southern;
    final cancel = TextButton(
      key: const Key('simple-pole-star-cancel'),
      style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
      onPressed: () => Navigator.of(context).pop(),
      child: Text(l10n.paHereCancel),
    );
    final List<Widget> body = _pointing
        ? [
            Text(l10n.paHerePointTitle, style: kSimpleHeading),
            Text(
              south ? l10n.paHerePointSouth : l10n.paHerePointNorth,
              key: const Key('simple-pole-star-point'),
              style: kSimpleText.copyWith(height: 1.5),
            ),
            FilledButton(
              key: const Key('simple-pole-star-start'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () =>
                  Navigator.of(context).pop(PolarAlignStartModes.here),
              child: Text(l10n.polarStart),
            ),
          ]
        : [
            Text(
              south ? l10n.paHerePoleTitleSouth : l10n.paHerePoleTitleNorth,
              key: const Key('simple-pole-star-title'),
              style: kSimpleHeading,
            ),
            Text(l10n.paHerePoleBody, style: kSimpleText.copyWith(height: 1.5)),
            ..._answers([
            _answer(
              key: const Key('simple-pole-star-yes'),
              title: l10n.paHerePoleYes,
              sub: l10n.paHerePoleYesSub,
              primary: true,
              onPressed: () =>
                  Navigator.of(context).pop(PolarAlignStartModes.home),
            ),
            _answer(
              key: const Key('simple-pole-star-no'),
              title: l10n.paHerePoleNo,
              sub: south
                  ? l10n.paHerePoleNoSubSouth
                  : l10n.paHerePoleNoSubNorth,
              primary: false,
              onPressed: () => setState(() => _pointing = true),
            ),
            ]),
          ];
    return Dialog(
      key: const Key('simple-pole-star'),
      backgroundColor: AraColors.bgPanel,
      insetPadding: const EdgeInsets.all(AraSpace.s16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AraRadius.pill),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.sideways ? 640 : 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              ...body,
              Align(alignment: Alignment.centerLeft, child: cancel),
            ],
          ),
        ),
      ),
    );
  }
}
