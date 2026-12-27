import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/guide_darks.dart';
import '../../state/guider/guide_darks_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';

/// "0.5–4 s": a guide exposure range in seconds.
String guideDarksRange(AppLocalizations l10n, int minMs, int maxMs) {
  String s(int ms) {
    final v = ms / 1000;
    return v == v.roundToDouble() ? v.toStringAsFixed(0) : l10n.decimalSign('$v');
  }

  return '${s(minMs)}–${s(maxMs)} s';
}

/// "about 4 min" or "40 s": a build's time.
String guideDarksTime(AppLocalizations l10n, int seconds) => seconds >= 90
    ? l10n.darksMinutes((seconds / 60).round())
    : l10n.darksSeconds(seconds < 0 ? 0 : seconds);

/// "Guide darks: 1×1 and 2×2, 0.5–4 s, built Dec 18", or "Guide darks: none
/// yet".
String guideDarksSummary(AppLocalizations l10n, GuideDarks d) {
  final built = d.builtAt;
  if (d.sets.isEmpty || built == null) return l10n.darksLineNone;
  final bins = [for (final s in d.sets) '${s.binning}×${s.binning}'];
  final binText = bins.length == 1
      ? bins.first
      : l10n.darksTwoBinnings(bins.first, bins.last);
  final minMs = d.sets
      .map((s) => s.minExposureMs)
      .reduce((a, b) => a < b ? a : b);
  final maxMs = d.sets
      .map((s) => s.maxExposureMs)
      .reduce((a, b) => a > b ? a : b);
  return l10n.darksLine(
    binText,
    guideDarksRange(l10n, minMs, maxMs),
    DateFormat.MMMd(l10n.localeName).format(built),
  );
}

/// One plain line saying what guide darks exist, for the guider settings and
/// tools in both looks; with [offerBuild], a button opens the build when some
/// are missing.
class GuideDarksLine extends ConsumerWidget {
  final bool offerBuild;
  const GuideDarksLine({super.key, this.offerBuild = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(guideDarksProvider);
    if (!s.loaded) return const SizedBox.shrink();
    final d = s.darks;
    final text = Text(
      guideDarksSummary(l10n, d),
      key: const Key('guide-darks-line'),
      style: AraText.caption.copyWith(
        color: d.missing ? AraColors.accentWarning : AraColors.textSecondary,
      ),
    );
    if (!offerBuild || !d.missing) return text;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AraSpace.s8,
      runSpacing: AraSpace.s4,
      children: [
        text,
        TextButton(
          key: const Key('guide-darks-line-build'),
          style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: () => showGuideDarksDialog(context),
          child: Text(l10n.darksBuild),
        ),
      ],
    );
  }
}

/// Open the guide dark build in a dialog (the Guiding step, Rig setup, the
/// guider line).
Future<void> showGuideDarksDialog(BuildContext context) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (dialogContext) => AlertDialog(
    key: const Key('guide-darks-dialog'),
    title: Text(dialogContext.l10n.darksTitle),
    content: SingleChildScrollView(
      child: GuideDarksFlow(onLater: () => Navigator.of(dialogContext).pop()),
    ),
  ),
);

/// The guide dark build, in both looks: what it does and how long it takes,
/// the cap (or Ara's own cover), the light check, progress with the time left,
/// and Later, which skips it without blocking anything.
class GuideDarksFlow extends ConsumerWidget {
  /// Later / Close. Null: no such button (the host has its own).
  final VoidCallback? onLater;
  const GuideDarksFlow({super.key, this.onLater});

  static const minTap = Size(64, 44);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(guideDarksProvider);
    final d = s.darks;
    final notifier = ref.read(guideDarksProvider.notifier);
    final caption = AraText.caption.copyWith(color: AraColors.textSecondary);
    final warn = AraText.caption.copyWith(color: AraColors.accentWarning);
    final bins = [for (final b in d.binnings) '$b×$b'];
    final binText = bins.length == 1
        ? bins.first
        : l10n.darksTwoBinnings(bins.first, bins.last);
    final children = <Widget>[];
    final buttons = <Widget>[];

    if (d.waitingForCap) {
      children.add(
        Text(
          l10n.darksCapAsk,
          key: const Key('guide-darks-cap-ask'),
          style: AraText.body,
        ),
      );
      buttons.add(
        FilledButton(
          key: const Key('guide-darks-continue'),
          style: FilledButton.styleFrom(minimumSize: minTap),
          onPressed: s.busy ? null : notifier.continueBuild,
          child: Text(l10n.darksContinue),
        ),
      );
      buttons.add(
        TextButton(
          key: const Key('guide-darks-stop'),
          style: TextButton.styleFrom(minimumSize: minTap),
          onPressed: s.busy ? null : notifier.stop,
          child: Text(l10n.darksStop),
        ),
      );
    } else if (d.isRunning) {
      final started = d.startedAt;
      final elapsed = started == null
          ? 0
          : DateTime.now().difference(started).inSeconds;
      final left = d.estimateSec - elapsed;
      final fraction = d.estimateSec <= 0
          ? null
          : (elapsed / d.estimateSec).clamp(0.0, 0.99);
      final what = switch (d.state) {
        'closing_cover' => l10n.darksClosingCover,
        'checking' => l10n.darksChecking,
        'opening_cover' => l10n.darksOpeningCover,
        _ => l10n.darksBuilding(
          d.step <= 1 && d.steps <= 1 ? binText : '${d.step}/${d.steps}',
        ),
      };
      children.add(Text(what, key: const Key('guide-darks-progress')));
      children.add(
        LinearProgressIndicator(
          value: fraction,
          backgroundColor: AraColors.bgPanel,
        ),
      );
      children.add(
        Text(
          l10n.darksTimeLeft(guideDarksTime(l10n, left < 0 ? 0 : left)),
          style: caption,
        ),
      );
      buttons.add(
        TextButton(
          key: const Key('guide-darks-stop'),
          style: TextButton.styleFrom(minimumSize: minTap),
          onPressed: s.busy ? null : notifier.stop,
          child: Text(l10n.darksStop),
        ),
      );
    } else {
      if (d.state == 'done') {
        children.add(Text(l10n.darksDone, style: AraText.body));
      } else if (d.state == 'stopped') {
        children.add(Text(l10n.darksStopped, style: caption));
      }
      if (d.state == 'failed' && d.message != null) {
        children.add(
          Text(d.message!, key: const Key('guide-darks-failed'), style: warn),
        );
      }
      children.add(
        Text(
          l10n.darksIntro(
            binText,
            guideDarksRange(l10n, d.exposureMinMs, d.exposureMaxMs),
            guideDarksTime(l10n, d.estimateSec),
          ),
          style: caption,
        ),
      );
      children.add(
        Text(
          d.cover == 'device' // l10n-ok
              ? l10n.darksCoverAuto
              : l10n.darksCapNote,
          style: caption,
        ),
      );
      if (d.state != 'done' || d.missing) { // l10n-ok
        buttons.add(
          FilledButton(
            key: const Key('guide-darks-build'),
            style: FilledButton.styleFrom(minimumSize: minTap),
            onPressed: s.busy ? null : notifier.startBuild,
            child: Text(
              d.state == 'failed' // l10n-ok
                  ? l10n.darksTryAgain
                  : l10n.darksBuild,
            ),
          ),
        );
      }
    }
    if (onLater != null) {
      buttons.add(
        TextButton(
          key: const Key('guide-darks-later'),
          style: TextButton.styleFrom(minimumSize: minTap),
          onPressed: onLater,
          child: Text(
            d.state == 'done' || d.isRunning // l10n-ok
                ? l10n.darksClose
                : l10n.darksLater,
          ),
        ),
      );
    }
    if (s.error != null) {
      children.add(Text(failureReason(l10n, s.error!), style: warn));
    }
    return Column(
      key: const Key('guide-darks-flow'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        ...children,
        Wrap(spacing: AraSpace.s8, runSpacing: AraSpace.s4, children: buttons),
      ],
    );
  }
}
