import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/guiding_assistant.dart';
import '../../models/guiding_tune.dart';
import '../../state/guider/guider_state.dart';
import '../../state/guider/guiding_tune_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import 'guide_darks_view.dart' show showGuideDarksDialog;
import 'guide_suggestion_text.dart';

/// Which part of the Guiding step a [GuidingStepCard] shows.
enum GuidingStepShow {
  /// Everything: the Checklist's Guiding pane (Standard).
  all,

  /// Until guiding is ready tonight (and while it runs or waits for review):
  /// the top of Simple's Guider section.
  untilReady,

  /// Only once it is ready tonight: Simple's Guider Tools tab.
  whenReady,
}

/// The Checklist's Guiding step, in both looks: one Start moves the mount to
/// the tuning spot (after the person's "Move the mount"), calibrates the
/// guider there, then runs the Guiding Assistant and shows its suggestions.
/// The daemon runs the parts ([guidingTuneProvider] polls it).
class GuidingStepCard extends ConsumerWidget {
  final GuidingStepShow show;

  /// Standard's pane title and intro; Simple's card title and intro otherwise.
  final bool standard;
  const GuidingStepCard({
    super.key,
    this.show = GuidingStepShow.all,
    this.standard = false,
  });

  /// The 44 px touch target both looks keep on a phone.
  static const minTap = Size(64, 44);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(guidingTuneProvider);
    final tune = s.tune;
    final g = ref.watch(guiderStatusProvider).value;
    final connected = g != null && g.isConnected;
    final ready = tune.readyTonight && !tune.isRunning && !tune.inReview;
    switch (show) {
      case GuidingStepShow.untilReady:
        if (!s.loaded || !connected || ready) return const SizedBox.shrink();
      case GuidingStepShow.whenReady:
        if (!s.loaded || !connected || !ready) return const SizedBox.shrink();
      case GuidingStepShow.all:
        break;
    }
    final caption = AraText.caption.copyWith(color: AraColors.textSecondary);
    final body = <Widget>[];
    if (tune.isRunning) {
      body.add(_Running(tune: tune));
    } else if (tune.inReview) {
      body.add(_Review(tune: tune, busy: s.busy));
    } else if (ready) {
      body.add(_Ready(tune: tune, busy: s.busy, connected: connected));
    } else {
      body.add(_Parts(tune: tune));
      final problem = tune.state == 'failed'
          ? l10n.gsFailed(tune.error ?? '')
          : tune.state == 'stopped'
          ? l10n.gsStopped
          : null;
      if (problem != null) body.add(_Line(problem, warn: true));
      if (!connected) {
        body.add(_Line(l10n.gsConnectGuider, warn: true));
      } else if (tune.spot == null && tune.spotRefusal != null) {
        body.add(_Line(tune.spotRefusal!, warn: true));
      }
      // A skipped or failed guide dark build is offered again here.
      if (connected && tune.darksMissing) {
        body.add(_Line(l10n.darksMissingLine, warn: true));
        body.add(
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              key: const Key('guiding-step-darks'),
              style: OutlinedButton.styleFrom(minimumSize: minTap),
              onPressed: () => showGuideDarksDialog(context),
              child: Text(l10n.darksBuild),
            ),
          ),
        );
      }
      body.add(
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            key: const Key('guiding-step-start'),
            style: FilledButton.styleFrom(minimumSize: minTap),
            onPressed: connected && tune.spot != null && !s.busy
                ? () => askThenStart(context, ref, assistant: 'auto')
                : null,
            child: Text(l10n.gsStart),
          ),
        ),
      );
    }
    if (s.error != null) {
      body.add(_Line(failureReason(l10n, s.error!), warn: true));
    }
    return Container(
      key: const Key('guiding-step-card'),
      padding: const EdgeInsets.all(AraSpace.s12),
      decoration: BoxDecoration(
        color: AraColors.bgInput,
        border: Border.all(color: AraColors.border),
        borderRadius: BorderRadius.circular(AraRadius.card),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s8,
        children: [
          if (!ready) ...[
            Text(
              standard ? l10n.gsTitle : l10n.gsCardTitle,
              style: AraText.section,
            ),
            Text(standard ? l10n.gsIntro : l10n.gsCardIntro, style: caption),
          ],
          ...body,
        ],
      ),
    );
  }

  /// Ask first, then start: the step moves the mount, and never without the
  /// person's press. [assistant]: auto, always (Run assistant) or skip
  /// (Calibrate again).
  static Future<void> askThenStart(
    BuildContext context,
    WidgetRef ref, {
    required String assistant,
  }) async {
    final l10n = context.l10n;
    final spot = ref.read(guidingTuneProvider).tune.spot;
    if (spot == null) return;
    final notifier = ref.read(guidingTuneProvider.notifier);
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('guiding-step-ask'),
        content: Text(
          l10n.gsAsk(
            spot.azimuthDeg > 90 && spot.azimuthDeg < 270 ? 'south' : 'north',
            formatDec(spot.decDeg),
            '${spot.altitudeDeg.round()}°',
          ),
        ),
        actions: [
          TextButton(
            key: const Key('guiding-step-ask-cancel'),
            style: TextButton.styleFrom(minimumSize: minTap),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.deviceCancel),
          ),
          FilledButton(
            key: const Key('guiding-step-ask-move'),
            style: FilledButton.styleFrom(minimumSize: minTap),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.gsMoveTheMount),
          ),
        ],
      ),
    );
    if (go == true) await notifier.start(assistant: assistant);
  }

  /// A Dec in whole degrees with its sign: "+3°", "0°", "-12°".
  static String formatDec(double? dec) {
    if (dec == null) return '—';
    final d = dec.round();
    return '${d > 0 ? '+' : ''}$d°';
  }

  /// The Checklist row's line for this step (Standard).
  static String rowSubtitle(AppLocalizations l10n, GuidingTune tune) =>
      tune.isRunning
      ? l10n.gsRowRunning(tune.part ?? 1)
      : tune.inReview
      ? l10n.gsRowReview
      : tune.readyTonight
      ? l10n.gsRowReady
      : l10n.gsRowNotReady;
}

String _date(BuildContext context, DateTime at) =>
    DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag()).format(at);

class _Line extends StatelessWidget {
  final String text;
  final bool warn;
  const _Line(this.text, {this.warn = false});

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: AraText.caption.copyWith(
      color: warn ? AraColors.accentWarning : AraColors.textSecondary,
    ),
  );
}

/// One of the three parts: its number (or a check once done), name and line.
class _Part extends StatelessWidget {
  final int n;
  final String title;
  final String? detail;
  final bool done;
  final bool active;
  const _Part(
    this.n,
    this.title,
    this.detail, {
    this.done = false,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final colour = done
        ? AraColors.accentConnected
        : active
        ? AraColors.accentInfo
        : AraColors.textSecondary;
    return Row(
      key: Key('guiding-step-part-$n'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: colour),
          ),
          child: done
              ? Icon(Icons.check, size: 14, color: colour)
              : Text('$n', style: AraText.caption.copyWith(color: colour)),
        ),
        const SizedBox(width: AraSpace.s8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AraText.body),
              if (detail != null)
                Text(
                  detail!,
                  style: AraText.caption.copyWith(
                    color: AraColors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Before a Start: the three parts and what each will do tonight.
class _Parts extends StatelessWidget {
  final GuidingTune tune;
  const _Parts({required this.tune});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final spot = tune.spot;
    final cal = tune.calibratedTonight;
    final last = tune.assistantLastRun;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        _Part(
          1,
          l10n.gsPart1,
          spot == null
              ? null
              : l10n.gsPart1What(
                  GuidingStepCard.formatDec(spot.decDeg),
                  '${spot.altitudeDeg.round()}°',
                ),
        ),
        _Part(
          2,
          l10n.gsPart2,
          cal == null
              ? l10n.gsPart2What
              : l10n.gsPart2Last(
                  _date(context, cal.at),
                  GuidingStepCard.formatDec(cal.decDeg),
                ),
        ),
        _Part(
          3,
          l10n.gsPart3,
          tune.assistantNeeded || last == null
              ? l10n.gsPart3Needed
              : l10n.gsPart3Skipped(_date(context, last.at)),
        ),
      ],
    );
  }
}

/// While a part runs: the parts done so far, the one running, Stop.
class _Running extends ConsumerWidget {
  final GuidingTune tune;
  const _Running({required this.tune});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final busy = ref.watch(guidingTuneProvider.select((s) => s.busy));
    final part = tune.part ?? 1;
    final spot = tune.spot;
    final assistant = tune.assistant;
    final progress = assistant?.progress;
    final left = assistant?.durationSec != null && assistant?.elapsedSec != null
        ? (assistant!.durationSec! - assistant.elapsedSec!).clamp(0, 36000)
        : null;
    final leftText = left == null
        ? null
        : '${left ~/ 60}:${(left.round() % 60).toString().padLeft(2, '0')}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        _Part(
          1,
          part > 1 ? l10n.gsMoved : l10n.gsMoving,
          spot == null
              ? null
              : l10n.gsMovedAt(
                  GuidingStepCard.formatDec(spot.decDeg),
                  '${spot.altitudeDeg.round()}°',
                ),
          done: part > 1,
          active: part == 1,
        ),
        _Part(
          2,
          part > 2 ? l10n.gsCalibrated : l10n.gsPart2,
          part > 2
              ? l10n.gsCalibratedAt(
                  GuidingStepCard.formatDec(tune.calibratedTonight?.decDeg),
                )
              : part == 2
              ? l10n.gsCalibrating
              : null,
          done: part > 2,
          active: part == 2,
        ),
        if (tune.assistantThisRun)
          _Part(
            3,
            l10n.gsPart3,
            part < 3
                ? null
                : assistant?.state == 'measuring_backlash'
                ? l10n.gsMeasuringBacklash
                : leftText != null
                ? l10n.gsMeasuring(leftText)
                : l10n.gsMeasuringStart,
            active: part == 3,
          ),
        if (part == 3 && assistant?.state != 'measuring_backlash') ...[
          LinearProgressIndicator(
            key: const Key('guiding-step-progress'),
            value: progress,
          ),
          _Line(l10n.gsBacklashNext),
        ],
        Wrap(
          spacing: AraSpace.s8,
          runSpacing: AraSpace.s8,
          children: [
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: GuidingStepCard.minTap,
              ),
              onPressed: null,
              child: Text(l10n.gsRunning),
            ),
            OutlinedButton(
              key: const Key('guiding-step-stop'),
              style: OutlinedButton.styleFrom(
                minimumSize: GuidingStepCard.minTap,
              ),
              onPressed: busy
                  ? null
                  : ref.read(guidingTuneProvider.notifier).stop,
              child: Text(l10n.gsStop),
            ),
          ],
        ),
      ],
    );
  }
}

/// The suggestions the step shows: the assistant's, less an RA-only dither
/// row when dither is RA-only already. Pure — tested.
List<GuidingAssistantSuggestion> guidingStepSuggestions(GuidingTune tune) => [
  for (final s
      in tune.assistant?.recommendations?.suggestions ??
          const <GuidingAssistantSuggestion>[])
    if (!(s.key == GuidingAssistantRecommendations.ditherRaOnlyKey &&
        tune.now.ditherRaOnly == true))
      s,
];

/// The "Now" column for one suggestion: what the profile holds today.
String guidingStepNow(AppLocalizations l10n, GuidingTuneNow now, String key) {
  String px(double? v) => v == null ? '—' : '${v.toStringAsFixed(2)} px';
  return switch (key) {
    'exposure' =>
      now.exposureMs == null
          ? '—'
          : '${(now.exposureMs! / 1000).toStringAsFixed(now.exposureMs! % 1000 == 0 ? 0 : 1)} s',
    'min_move_ra' => px(now.minMoveRaPx),
    'min_move_dec' => px(now.minMoveDecPx),
    'dec_backlash' =>
      now.backlashEnabled == true && now.backlashPulseMs != null
          ? l10n.gsBacklashOn('${now.backlashPulseMs}')
          : l10n.deviceOff,
    'dec_guide_mode' =>
      now.decGuideMode == null
          ? '—'
          : guideDecModeName(l10n, now.decGuideMode!.toLowerCase()) ??
                now.decGuideMode!,
    'dec_algorithm' => now.decAlgorithm ?? '—',
    GuidingAssistantRecommendations.ditherRaOnlyKey =>
      now.ditherRaOnly == true
          ? l10n.guideDitherRaOnly
          : l10n.guideDitherBothAxes,
    _ => '—',
  };
}

/// The assistant is done: the table (setting / now / suggested), what it
/// measured, Not now and Apply.
class _Review extends ConsumerStatefulWidget {
  final GuidingTune tune;
  final bool busy;
  const _Review({required this.tune, required this.busy});

  @override
  ConsumerState<_Review> createState() => _ReviewState();
}

class _ReviewState extends ConsumerState<_Review> {
  /// Rows the person unticked: every suggestion is a choice, none is forced.
  final _off = <String>{};

  @override
  Widget build(BuildContext context) {
    final tune = widget.tune;
    final busy = widget.busy;
    final l10n = context.l10n;
    final notifier = ref.read(guidingTuneProvider.notifier);
    final suggestions = guidingStepSuggestions(tune);
    final ticked = [
      for (final s in suggestions)
        if (!_off.contains(s.key)) s.key,
    ];
    final ditherRow = suggestions.any(
      (s) => s.key == GuidingAssistantRecommendations.ditherRaOnlyKey,
    );
    final a = tune.assistant;
    String arcsec(double? px) {
      final v = a?.arcsec(px);
      return v == null ? '—' : '${v.toStringAsFixed(1)}″';
    }

    final measured = a == null || a.raRmsPx == null
        ? null
        : l10n.gsMeasured(
            arcsec(a.decDriftPxMin?.abs()),
            arcsec(a.raPeakPeakPx),
            a.backlashMs == null
                ? '—'
                : '${(a.backlashMs! / 1000).toStringAsFixed(1)} s',
          );
    final head = AraText.caption.copyWith(
      color: AraColors.textSecondary,
      fontWeight: FontWeight.w600,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        Text(
          l10n.gsStepsDone,
          style: AraText.caption.copyWith(color: AraColors.accentConnected),
        ),
        Text(l10n.gsReviewDone(suggestions.length), style: AraText.body),
        if (suggestions.isNotEmpty)
          Table(
            key: const Key('guiding-step-table'),
            columnWidths: const {
              0: FlexColumnWidth(4),
              1: FlexColumnWidth(3),
              2: FlexColumnWidth(3),
            },
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              TableRow(
                children: [
                  Text(l10n.gsColSetting.toUpperCase(), style: head),
                  Text(l10n.gsColNow.toUpperCase(), style: head),
                  Text(l10n.gsColSuggested.toUpperCase(), style: head),
                ],
              ),
              for (final s in suggestions)
                TableRow(
                  key: ValueKey('guiding-step-row-${s.key}'),
                  children: [
                    InkWell(
                      key: ValueKey('guiding-step-tick-${s.key}'),
                      onTap: busy
                          ? null
                          : () => setState(() {
                              if (!_off.remove(s.key)) _off.add(s.key);
                            }),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Icon(
                              _off.contains(s.key)
                                  ? Icons.check_box_outline_blank
                                  : Icons.check_box,
                              size: 18,
                              color: _off.contains(s.key)
                                  ? AraColors.textSecondary
                                  : AraColors.accentConnected,
                            ),
                            const SizedBox(width: AraSpace.s4),
                            Expanded(
                              child: Text(
                                guideSuggestionName(l10n, s),
                                style: AraText.caption,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: AraSpace.s4),
                      child: Text(
                        guidingStepNow(l10n, tune.now, s.key),
                        style: AraText.caption.copyWith(
                          color: AraColors.textSecondary,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: AraSpace.s4),
                      child: Text(
                        guideSuggestionValue(l10n, s),
                        style: AraText.caption.copyWith(
                          color: AraColors.accentConnected,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        if (ditherRow) _Line(l10n.guideDecOneWayDitherHint),
        if (measured != null) _Line(measured),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: AraSpace.s8,
          runSpacing: AraSpace.s8,
          children: [
            if (suggestions.isNotEmpty)
              OutlinedButton(
                key: const Key('guiding-step-not-now'),
                style: OutlinedButton.styleFrom(
                  minimumSize: GuidingStepCard.minTap,
                ),
                onPressed: busy ? null : notifier.notNow,
                child: Text(l10n.gsNotNow),
              ),
            FilledButton(
              key: const Key('guiding-step-apply'),
              style: FilledButton.styleFrom(
                minimumSize: GuidingStepCard.minTap,
              ),
              onPressed: busy
                  ? null
                  : ticked.isEmpty
                  ? notifier.notNow
                  : () => notifier.apply(ticked),
              child: Text(
                ticked.isEmpty
                    ? l10n.gsDone
                    : l10n.guideAssistantApply(ticked.length),
              ),
            ),
          ],
        ),
        if (suggestions.isNotEmpty) _Line(l10n.gsApplyNote),
      ],
    );
  }
}

/// Ready tonight: when it calibrated, the assistant's last run, and the two
/// ways to run a part again.
class _Ready extends ConsumerWidget {
  final GuidingTune tune;
  final bool busy;
  final bool connected;
  const _Ready({
    required this.tune,
    required this.busy,
    required this.connected,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final cal = tune.calibratedTonight;
    final last = tune.assistantLastRun;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final today = DateTime.now();
    final lastTonight =
        last != null && today.difference(last.at) < const Duration(hours: 18);
    final canStart = connected && tune.spot != null && !busy;
    return Column(
      key: const Key('guiding-step-ready'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        Row(
          children: [
            const Icon(
              Icons.check_circle,
              size: 18,
              color: AraColors.accentConnected,
            ),
            const SizedBox(width: AraSpace.s8),
            Expanded(child: Text(l10n.gsReadyTitle, style: AraText.section)),
          ],
        ),
        if (cal != null)
          _Line(
            l10n.gsReadyCalibrated(
              DateFormat.Hm(locale).format(cal.at),
              GuidingStepCard.formatDec(cal.decDeg),
            ),
          ),
        if (last != null)
          _Line(
            lastTonight
                ? l10n.gsReadyAssistantTonight
                : l10n.gsReadyAssistantSkipped(_date(context, last.at)),
          ),
        if (tune.state == 'done') _Line(l10n.gsThen),
        Wrap(
          spacing: AraSpace.s8,
          runSpacing: AraSpace.s8,
          children: [
            OutlinedButton(
              key: const Key('guiding-step-calibrate-again'),
              style: OutlinedButton.styleFrom(
                minimumSize: GuidingStepCard.minTap,
              ),
              onPressed: canStart
                  ? () => GuidingStepCard.askThenStart(
                      context,
                      ref,
                      assistant: 'skip',
                    )
                  : null,
              child: Text(l10n.gsCalibrateAgain),
            ),
            OutlinedButton(
              key: const Key('guiding-step-run-assistant'),
              style: OutlinedButton.styleFrom(
                minimumSize: GuidingStepCard.minTap,
              ),
              onPressed: canStart
                  ? () => GuidingStepCard.askThenStart(
                      context,
                      ref,
                      assistant: 'always',
                    )
                  : null,
              child: Text(l10n.gsRunAssistant),
            ),
          ],
        ),
      ],
    );
  }
}
