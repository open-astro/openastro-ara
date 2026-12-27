import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/guiding/frame_guiding.dart';
import '../../theme/ara_colors.dart';

String _arcsec(AppLocalizations l10n, double? v) =>
    v == null ? '—' : l10n.decimal(v, 2);

String _hhmm(DateTime t) {
  final l = t.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// The frame's guiding in plain words, one line each: the figures, the
/// direction its stars are stretched (in RA/Dec once a plate solve says how
/// the picture sits on the sky), and whatever stands out against tonight.
/// Pure: the same lines in both looks.
List<String> frameGuidingLines(AppLocalizations l10n, FrameGuiding g) {
  final lines = <String>[];
  if (g.totalRms != null) {
    lines.add(
      l10n.frameGuidingRms(
        _arcsec(l10n, g.totalRms),
        _arcsec(l10n, g.raRms),
        _arcsec(l10n, g.decRms),
        _arcsec(l10n, g.peak),
      ),
    );
  } else {
    lines.add(l10n.frameGuidingNone);
  }
  switch (g.axis) {
    case StretchAxis.ra:
      lines.add(l10n.frameStretchRa(_arcsec(l10n, g.raRms)));
    case StretchAxis.dec:
      lines.add(l10n.frameStretchDec(_arcsec(l10n, g.decRms)));
    case StretchAxis.between:
      lines.add(l10n.frameStretchBetween(_arcsec(l10n, g.totalRms)));
    case null:
      if (g.elongationAngle case final a?) {
        lines.add(l10n.frameStretchPicture(a.round().toString()));
      }
  }
  if (g.rmsHigh) {
    lines.add(l10n.frameGuidingHigh(_arcsec(l10n, g.nightMedianRms)));
  }
  if (g.stretchHigh) lines.add(l10n.frameStretchHigh);
  if (g.startedUnsettled == true) lines.add(l10n.frameStartedUnsettled);
  return lines;
}

/// One of tonight's guiding changes, as the night's record lists it:
/// "23:41 guiding: RA correction raised to 90%, stars rounder after".
String guidingChangeLine(AppLocalizations l10n, GuidingTuningChange c) {
  final pct = (c.to * 100).round().toString();
  final change = switch (c.setting) {
    'ra_aggressiveness' || 'dec_aggressiveness' =>
      (c.to > c.from ? l10n.frameNightRaised : l10n.frameNightLowered)(
        c.setting == 'ra_aggressiveness'
            ? l10n.frameNightAxisRa
            : l10n.frameNightAxisDec,
        pct,
      ),
    _ => l10n.frameNightExposure(_seconds(l10n, c.to)),
  };
  final outcome = switch ((c.outcome, c.result)) {
    ('reverted', _) => l10n.frameNightReverted,
    ('kept', 'stars_rounder') => l10n.frameNightRounder,
    ('kept', 'guiding_better') => l10n.frameNightBetter,
    ('kept', _) => l10n.frameNightNoWorse,
    _ => l10n.frameNightChecking,
  };
  return l10n.frameNightLine(_hhmm(c.at), change, outcome);
}

String _seconds(AppLocalizations l10n, double ms) {
  final s = ms / 1000;
  return s == s.roundToDouble() ? s.toStringAsFixed(0) : l10n.decimalSign('$s');
}

/// A flagged frame in the night's record: "23:58 M 31: why it stands out".
String flaggedFrameLine(AppLocalizations l10n, FlaggedFrame f) {
  final reason = [
    if (f.guiding.rmsHigh)
      l10n.frameGuidingHigh(_arcsec(l10n, f.guiding.nightMedianRms)),
    if (f.guiding.stretchHigh) l10n.frameStretchHigh,
  ].join('; ');
  return l10n.frameNightFlaggedLine(_hhmm(f.captured), f.target, reason);
}

/// The Guiding block on a frame's info, the same in both looks.
class FrameGuidingSection extends StatelessWidget {
  const FrameGuidingSection({super.key, required this.guiding});
  final FrameGuiding guiding;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final style = Theme.of(context).textTheme.bodySmall;
    final warn = guiding.rmsHigh || guiding.stretchHigh;
    return Column(
      key: const Key('frame-guiding'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.frameGuidingTitle,
          style: style?.copyWith(fontWeight: FontWeight.w600),
        ),
        for (final line in frameGuidingLines(l10n, guiding))
          Text(
            line,
            style: style?.copyWith(
              color: warn ? AraColors.accentBusy : AraColors.textSecondary,
            ),
          ),
      ],
    );
  }
}
