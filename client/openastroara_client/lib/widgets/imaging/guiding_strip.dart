import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/guider_status.dart';
import '../../models/pa_residual.dart';
import '../../state/equipment/live_reading.dart';
import '../../state/guider/guide_graph_settings.dart';
import '../../state/guider/guide_replay_state.dart';
import '../../state/guider/guide_step_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/guider/pa_residual_state.dart';
import '../../state/guider/live_guiding_state.dart';
import '../../state/imaging/main_camera_state.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../state/settings/phd2_settings_state.dart';
import '../../l10n/l10n.dart';
import '../../screens/stats/guide_stats_screen.dart' show openGuideStats;
import '../../services/guider_api.dart' show GuideStartFailed;
import '../../state/stop_state.dart';
import '../equipment/old_reading_text.dart';
import '../../util/friendly_error.dart';
import '../../theme/ara_colors.dart';
import '../../util/guide_graph_stats.dart';
import '../../util/phd2_guide_log.dart';
import '../guider/paused_run_notice.dart';
import '../sequencer/sequencer_toolbar.dart' show promptAndResumeSequence;
import 'guide_camera_panel.dart';
import 'guiding_tune_dialog.dart';
import 'polar_error_rating.dart';

/// Whether the Live tab's guiding strip shows its graph. Root-scoped so a
/// collapse survives a tab switch (the tab bodies are rebuilt on return).
class GuidingStripExpandedNotifier extends Notifier<bool> {
  @override
  bool build() => true;
  void toggle() => state = !state;
}

final guidingStripExpandedProvider =
    NotifierProvider<GuidingStripExpandedNotifier, bool>(
        GuidingStripExpandedNotifier.new);

/// §63.18 live guiding — the strip along the BOTTOM of the Live tab, built to
/// behave like PHD2's graph window (the guider IS PHD2): a scrolling RA / Dec
/// error graph with the correction pulses as bars, PHD2's markers (dither
/// line, shaded settle window, star-lost marks), its window controls (frames
/// in view, y range, arcsec / px, corrections on/off) and its stats block
/// (RMS RA / Dec / Total, peak per axis, RA oscillation index) — all computed
/// over the frames in view (RMS about zero, see [GuideGraphStats]), less the
/// settle frames after a dither (Ara's choice: PHD2 counts them). The header
/// stays as a
/// one-line status when the graph is collapsed. Quick-adjust tuning lives in
/// [GuidingTuneDialog] (the Tune button).
///
/// Points come from the daemon's per-frame `guider.step` events, markers from
/// `guider.event` ([guideStepsProvider] / [guideMarkersProvider]); the header
/// state comes from the guider status, kept fresh by the 2 s poll
/// [liveGuidingRmsProvider] runs while the strip is expanded.
class GuidingStrip extends ConsumerWidget {
  /// Height of the open graph area (graph + its control row); the Live tab
  /// sizes it from its own height.
  final double graphHeight;
  const GuidingStrip({super.key, this.graphHeight = defaultGraphHeight});

  static const _emDash = '—';

  static const double defaultGraphHeight = 164;

  /// The open graph's height for a Live tab [tabHeight] tall: a fifth of it,
  /// so the frame being captured keeps most of the tab; never under what the
  /// stats grid needs, never a billboard.
  static double graphHeightFor(double tabHeight) =>
      (tabHeight * 0.2).clamp(110.0, 220.0);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reading = ref.watchReading(guiderStatusProvider);
    final status = reading.current;
    final last = reading.last;
    final expanded = ref.watch(guidingStripExpandedProvider);
    // Keeps the guider-status poller alive (autoDispose) only while the graph
    // is open — collapsing the strip stops the 2 s polling.
    if (expanded) ref.watch(liveGuidingRmsProvider);
    final settings = ref.watch(guideGraphSettingsProvider);
    final replay = ref.watch(guideReplayProvider);
    // Watched collapsed too: the settle windows keep a dither's own frames
    // out of the header RMS, the one figure the collapsed strip shows.
    final model = watchGuideGraphModel(ref);
    final stats = model.stats;
    final paResidual = ref.watch(paResidualProvider);

    return Container(
      decoration: const BoxDecoration(
        color: AraColors.bgPanel,
        border: Border(top: BorderSide(color: AraColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () =>
                ref.read(guidingStripExpandedProvider.notifier).toggle(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  Icon(expanded ? Icons.expand_more : Icons.chevron_right,
                      size: 18, color: AraColors.textSecondary),
                  const SizedBox(width: 4),
                  const Icon(Icons.track_changes,
                      size: 16, color: AraColors.textSecondary),
                  const SizedBox(width: 6),
                  Text('Guiding',
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(width: 12),
                  // Flexible: the calibration leg ("calibrating · North step 7 ·
                  // 11.9 of 25 px") is long and gives way before the buttons.
                  Flexible(
                    child: Text(
                      readingLabel(context.l10n, reading),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(
                              color: reading.old == OldReading.readFailed
                                  ? AraColors.accentError
                                  : _stateColor(status)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'RMS ${fmt(stats.rmsTotal, model.unitSuffix)}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AraColors.textSecondary,
                        ),
                  ),
                  if (paResidual != null && (status?.isConnected ?? false)) ...[
                    const SizedBox(width: 12),
                    Flexible(child: PaResidualChip(residual: paResidual)),
                  ],
                  const Spacer(),
                  if (replay != null) ...[
                    _ReplayChip(replay: replay),
                    const SizedBox(width: 12),
                  ],
                  if (expanded) ...[
                    const _LegendDot(color: AraColors.accentInfo, label: 'RA'),
                    const SizedBox(width: 10),
                    const _LegendDot(color: AraColors.accentError, label: 'Dec'),
                    const SizedBox(width: 8),
                  ],
                  // An old reading takes the Stop away from nobody, and offers
                  // no start.
                  if (last != null &&
                      last.isConnected &&
                      (reading.old == null || last.stopEndsPhase))
                    _GuideButton(status: last),
                  IconButton(
                    key: const Key('guide-camera-button'),
                    tooltip: 'Guide camera…',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.camera_outlined,
                        size: 16, color: AraColors.textSecondary),
                    onPressed: () => showGuideCameraDialog(context),
                  ),
                  IconButton(
                    tooltip: 'Tune guiding…',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.tune,
                        size: 16, color: AraColors.textSecondary),
                    onPressed: () => showGuidingTuneDialog(context),
                  ),
                ],
              ),
            ),
          ),
          PausedRunNotice(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            onResume: () => promptAndResumeSequence(context, ref.read),
          ),
          if (expanded)
            SizedBox(
              height: graphHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 8, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: GuideGraphArea(model: model),
                          ),
                          const SizedBox(height: 4),
                          _ControlsRow(settings: settings, model: model),
                        ],
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1, color: AraColors.border),
                  SizedBox(
                    width: 260,
                    child: _StatsColumn(model: model),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// [stateLabel], or why there is no state to say.
  static String readingLabel(
    AppLocalizations l,
    LiveReading<GuiderStatus> reading,
  ) => switch (reading.old) {
    final old? => oldReadingText(l, old, EquipmentDeviceType.guider),
    null => stateLabel(l, reading.current),
  };

  /// The phase in the one shared wording (`guiderRuntimeText`), lower case,
  /// with the calibration leg while calibrating (#1364 item 6). Only an
  /// unpolled runtime reads differently: "connected", not "unknown".
  static String stateLabel(AppLocalizations l, GuiderStatus? status) {
    if (status == null || !status.isConnected) return 'disconnected';
    if (status.cameraGone) return status.phaseText(l).toLowerCase();
    if (status.runtimeState == GuiderRuntimeState.unknown) return 'connected';
    // The leg and step while the guider calibrates — its own page only says
    // "guiding" for the same minutes (2026-10-16).
    final base = guiderRuntimeText(l, status.runtimeState).toLowerCase();
    final leg = status.runtimeState == GuiderRuntimeState.calibrating ? status.calibrationText(l) : null;
    return leg == null ? base : '$base · $leg';
  }

  static Color _stateColor(GuiderStatus? status) {
    if (status == null || !status.isConnected) {
      return AraColors.accentDisconnected;
    }
    if (status.cameraGone) return AraColors.accentError;
    switch (status.runtimeState) {
      case GuiderRuntimeState.guiding:
        return AraColors.accentConnected;
      case GuiderRuntimeState.starLost:
        return AraColors.accentBusy; // a warning: still looking (DESIGN.md status rule)
      case GuiderRuntimeState.calibrating:
      case GuiderRuntimeState.dithering:
      case GuiderRuntimeState.settling:
      case GuiderRuntimeState.looping:
      case GuiderRuntimeState.starSelected:
      case GuiderRuntimeState.assistant:
      case GuiderRuntimeState.paused:
        return AraColors.accentInfo;
      case GuiderRuntimeState.stopped:
        return AraColors.accentConnected; // idle and healthy
      case GuiderRuntimeState.unknown:
        return AraColors.textSecondary;
    }
  }

  /// `0.52″` / `0.14 px` / em-dash.
  static String fmt(double? v, String unitSuffix) =>
      v == null ? _emDash : '${v.toStringAsFixed(2)}$unitSuffix';
}

/// Why the guide graph and its figures have nothing of now to show. A replayed
/// log is no reading.
OldReading? _oldGuiding(WidgetRef ref) =>
    ref.watch(guideReplayProvider) != null
    ? null
    : ref.watchReading(guiderStatusProvider).old;

/// The guide graph as both looks draw it: the steps and markers in view with
/// the graph's settings, in arc-seconds from the guider's own pixel scale, or
/// from the guide train's (§63.5) until the daemon reports one (none while
/// the guider settings are not loaded). Watched, so a new step redraws it.
GuideGraphModel watchGuideGraphModel(WidgetRef ref) {
  final phd2 = ref.watch(phd2SettingsProvider).value;
  final old = _oldGuiding(ref) != null;
  return GuideGraphModel(
    steps: old ? const [] : ref.watch(guideStepsProvider),
    markers: old ? const [] : ref.watch(guideMarkersProvider),
    settings: ref.watch(guideGraphSettingsProvider),
    fallbackScale: phd2 == null
        ? null
        : guiderArcsecPerPixel(phd2.guideFocalLength, phd2.guidePixelSize),
  );
}

/// Clear: an empty graph, which also ends a log replay.
void clearGuideGraph(WidgetRef ref) {
  ref.read(guideReplayProvider.notifier).stop();
  ref.read(guideStepsProvider.notifier).clear();
  ref.read(guideMarkersProvider.notifier).clear();
}

/// Load log… is offered on a desktop only: a phone has no PHD2 log to open.
bool get guideLogLoadable =>
    !kIsWeb && (Platform.isMacOS || Platform.isLinux || Platform.isWindows);

/// Everything the graph, its controls and its stats derive from the raw
/// history + settings, resolved once per build: which steps are in view,
/// which unit they are plotted in, the y half-range, and PHD2's stats over
/// that window. Pure Dart — unit-tested without widgets.
class GuideGraphModel {
  GuideGraphModel({
    required this.steps,
    required this.markers,
    required this.settings,
    required this.fallbackScale,
  })  : visible = steps.length > settings.xRange
            ? steps.sublist(steps.length - settings.xRange)
            : steps {
    scale = _reportedScale(steps) ?? fallbackScale;
    inArcsec = switch (settings.unit) {
      GuideGraphUnit.arcsec => true,
      GuideGraphUnit.px => false,
      GuideGraphUnit.auto => scale != null,
    };
    settleWindows = _settleWindows(markers);
    // Frames taken while settling after a dither stay OUT of the RMS / peak
    // figures (they are drawn, but they are the dither, not the guiding) —
    // otherwise one dither reads as 5″ RMS and pins the auto y range at ±16″
    // for the next 100 frames. Ara's choice: PHD2's own graph counts them.
    stats = GuideGraphStats.compute(
        visible.where((s) => !isSettling(s.at)).toList(growable: false), pick);
    yHalfRange = settings.yHalfRange ?? _autoHalfRange();
  }

  /// Closed-open settle windows [start, end) from the marker stream; an
  /// unfinished one runs to the end of time.
  late final List<(DateTime, DateTime?)> settleWindows;

  bool isSettling(DateTime at) {
    for (final (start, end) in settleWindows) {
      if (!at.isBefore(start) && (end == null || at.isBefore(end))) return true;
    }
    return false;
  }

  static List<(DateTime, DateTime?)> _settleWindows(List<GuideMarker> markers) {
    final out = <(DateTime, DateTime?)>[];
    DateTime? open;
    for (final m in markers) {
      switch (m.kind) {
        case GuideMarkerKind.dithered:
        case GuideMarkerKind.settling:
          open ??= m.at;
        case GuideMarkerKind.settleDone:
        // A lost settle_done (WS reconnect mid-settle) must not hold the
        // window open forever: guiding starting or stopping ends any settle.
        case GuideMarkerKind.guidingStarted:
        case GuideMarkerKind.guidingStopped:
          if (open != null) {
            out.add((open, m.at));
            open = null;
          }
        default:
          break;
      }
    }
    if (open != null) out.add((open, null));
    return out;
  }

  final List<GuideStep> steps;
  final List<GuideMarker> markers;
  final GuideGraphSettings settings;
  final double? fallbackScale;
  final List<GuideStep> visible;
  late final double? scale;
  late final bool inArcsec;
  late final GuideGraphStats stats;
  late final double yHalfRange;

  String get unitSuffix => inArcsec ? '″' : ' px';
  String get unitLabel => inArcsec ? 'arc-sec' : 'px';

  /// (ra, dec) of a step in the graph's unit; null axis when unknown. Arcsec
  /// without any scale is honest about it: null, never a pixel in disguise.
  (double?, double?) pick(GuideStep s) => inArcsec
      ? (s.raArcsecWith(scale), s.decArcsecWith(scale))
      : (s.raPx, s.decPx);

  /// The guider's own pixel scale, from the newest step that carried one.
  static double? _reportedScale(List<GuideStep> steps) {
    for (var i = steps.length - 1; i >= 0; i--) {
      final s = steps[i].pixelScaleArcsec;
      if (s != null && s > 0) return s;
    }
    return null;
  }

  /// Auto y: the smallest rung of PHD2's ladder that holds every visible
  /// point, so steady guiding is not drawn flat and one bad frame does not
  /// squash the trace forever.
  double _autoHalfRange() {
    final peak = math.max(stats.peakRa ?? 0, stats.peakDec ?? 0);
    return GuideGraphSettings.yRanges.firstWhere((r) => r >= peak,
        orElse: () => GuideGraphSettings.yRanges.last);
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 3,
          decoration: BoxDecoration(
              color: color, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 4),
        Text(label,
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: AraColors.textSecondary)),
      ],
    );
  }
}

/// PHD2's graph-window controls, under the plot: frames in view, y range,
/// units, corrections, and Clear.
class _ControlsRow extends ConsumerWidget {
  const _ControlsRow({required this.settings, required this.model});
  final GuideGraphSettings settings;
  final GuideGraphModel model;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.read(guideGraphSettingsProvider.notifier);
    final small = Theme.of(context)
        .textTheme
        .labelSmall
        ?.copyWith(color: AraColors.textSecondary);
    // Scrolls sideways rather than overflowing when the strip is narrow (a
    // phone in landscape, a split window) — PHD2's row simply clips.
    return SizedBox(
      height: 22,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
        children: [
          Text('x:', style: small),
          const SizedBox(width: 2),
          _Pick<int>(
            value: settings.xRange,
            items: [
              for (final x in GuideGraphSettings.xRanges) (x, '$x'),
            ],
            onChanged: n.setXRange,
          ),
          const SizedBox(width: 10),
          Text('y:', style: small),
          const SizedBox(width: 2),
          _Pick<double?>(
            value: settings.yHalfRange,
            items: [
              (null, 'Auto'),
              for (final y in GuideGraphSettings.yRanges)
                (y, '±${y == y.roundToDouble() ? y.toStringAsFixed(0) : y.toStringAsFixed(1)}'),
            ],
            onChanged: n.setYHalfRange,
          ),
          const SizedBox(width: 10),
          _Pick<GuideGraphUnit>(
            value: settings.unit,
            items: const [
              (GuideGraphUnit.auto, 'auto'),
              (GuideGraphUnit.arcsec, 'arc-sec'),
              (GuideGraphUnit.px, 'pixels'),
            ],
            onChanged: n.setUnit,
          ),
          const SizedBox(width: 10),
          InkWell(
            onTap: () => n.setShowCorrections(!settings.showCorrections),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  settings.showCorrections
                      ? Icons.check_box
                      : Icons.check_box_outline_blank,
                  size: 14,
                  color: AraColors.textSecondary,
                ),
                const SizedBox(width: 3),
                Text('Corrections', style: small),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Text(
            model.scale == null
                ? 'no scale'
                : '${model.scale!.toStringAsFixed(2)}″/px',
            style: small,
          ),
          const SizedBox(width: 12),
          // #1874 — the whole session, from the guider's log on the rig.
          InkWell(
            key: const Key('guide-graph-stats'),
            onTap: () => openGuideStats(context),
            child: Text(
              context.l10n.guideStatsTitle,
              style: small?.copyWith(color: AraColors.accentInfo),
            ),
          ),
          const SizedBox(width: 12),
          InkWell(
            // Also ends a log replay — Clear means "empty graph".
            onTap: () => clearGuideGraph(ref),
            child: Text('Clear', style: small?.copyWith(color: AraColors.accentInfo)),
          ),
          // PHD2's log viewer, in miniature: play a saved guide log through
          // this graph to check it against a real night. Desktop only — a
          // phone has no PHD2 log to open.
          if (guideLogLoadable) ...[
            const SizedBox(width: 12),
            InkWell(
              onTap: () => loadGuideLog(context, ref),
              child: Text('Load log…', style: small?.copyWith(color: AraColors.accentInfo)),
            ),
          ],
        ],
        ),
      ),
    );
  }
}

/// Load log…: plays a saved PHD2 guide log through the graph.
Future<void> loadGuideLog(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final picked = await FilePicker.pickFiles(
    dialogTitle: 'Open a PHD2 guide log',
    type: FileType.custom,
    allowedExtensions: const ['txt'],
  );
  // file_picker 13: a list of PlatformFile, empty when the panel is cancelled.
  final path = picked.isEmpty ? null : picked.first.path;
  if (path == null) return;
  final String text;
  try {
    text = await File(path).readAsString();
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text("Couldn't read that log: $e")));
    return;
  }
  final log = Phd2GuideLog.parse(text);
  final name = path.split(Platform.pathSeparator).last;
  if (!ref.read(guideReplayProvider.notifier).start(name, log)) {
    messenger.showSnackBar(
        const SnackBar(content: Text('No guiding session in that log.')));
  }
}

/// "Replaying PHD2_GuideLog_… 123 / 661" in the header while a log plays.
class _ReplayChip extends StatelessWidget {
  const _ReplayChip({required this.replay});
  final GuideReplay replay;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context)
        .textTheme
        .labelSmall
        ?.copyWith(color: AraColors.accentWarning);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(replay.playing ? Icons.play_arrow : Icons.stop,
            size: 14, color: AraColors.accentWarning),
        const SizedBox(width: 4),
        Text(
          '${replay.playing ? 'Replaying' : 'Replayed'} ${replay.fileName} · ${replay.played} / ${replay.total}',
          style: style,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

/// #1311 — the polar alignment left after Align, measured from the Dec drift
/// the guider corrects in the first minutes of guiding: "PA ≥ 48″ · Excellent"
/// with the Polar Align quality card's bands, "measuring 2:00 / 5:00" while
/// it samples. The figure is a lower bound (one hour angle sees one component
/// of the error), hence "≥"; the tooltip says so and compares it with Align.
class PaResidualChip extends StatelessWidget {
  const PaResidualChip({super.key, required this.residual});
  final PaResidual residual;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).textTheme.bodySmall;
    final l = context.l10n;
    final r = residual;
    final IconData icon;
    final Color color;
    final String label;
    final String tooltip;
    switch (r.status) {
      case PaResidualStatus.measuring:
        icon = Icons.timelapse;
        color = AraColors.textSecondary;
        label = l.paResidualChipMeasuring(paResidualClock(r.sampleSeconds), paResidualClock(r.targetSeconds));
        tooltip = l.paResidualTipMeasuring(paResidualClock(r.targetSeconds));
      case PaResidualStatus.unavailable:
        icon = Icons.do_not_disturb_on_outlined;
        color = AraColors.textSecondary;
        label = l.paResidualChipUnavailable;
        tooltip = l.paResidualTipUnavailable(paResidualReasonText(l, r.reason));
      case PaResidualStatus.done:
        final error = r.paErrorMinArcmin!;
        final value = formatPoleOffset(error).$1;
        final rating = polarErrorRating(error);
        // #2072 a disagreement with Polar Align is said as one, never as a rating.
        icon = r.aboveAlign ? Icons.compare_arrows : r.reliable ? polarErrorRatingIcon(error) : Icons.blur_on;
        color = r.reliable && !r.aboveAlign ? zoneColor(error) : AraColors.textSecondary;
        label = r.aboveAlign
            ? l.paResidualChipDisagrees(value)
            : r.reliable
            ? l.paResidualChipRated(value, rating.$1)
            : r.backlash
            ? l.paResidualChipBacklash(value)
            : l.paResidualChipNoisy(value);
        tooltip = paResidualDetail(l, r);
    }
    return Tooltip(
      message: tooltip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: base?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// A compact dropdown — PHD2's small combo boxes — without the Material
/// 48 px minimum height.
class _Pick<T> extends StatelessWidget {
  const _Pick({required this.value, required this.items, required this.onChanged});
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    return PopupMenuButton<T>(
      tooltip: '',
      padding: EdgeInsets.zero,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final (v, label) in items)
          PopupMenuItem<T>(value: v, height: 28, child: Text(label, style: style)),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          border: Border.all(color: AraColors.border),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(items.firstWhere((e) => e.$1 == value, orElse: () => items.first).$2,
                style: style),
            const Icon(Icons.arrow_drop_down, size: 14, color: AraColors.textSecondary),
          ],
        ),
      ),
    );
  }
}

/// PHD2's stats block beside the graph: RMS per axis + total, peak per
/// axis, RA oscillation index — all over the frames in view.
class _StatsColumn extends StatelessWidget {
  const _StatsColumn({required this.model});
  final GuideGraphModel model;

  @override
  Widget build(BuildContext context) {
    final s = model.stats;
    final u = model.unitSuffix;
    final theme = Theme.of(context).textTheme;
    final label = theme.labelSmall?.copyWith(color: AraColors.textSecondary);
    final value = theme.bodySmall;
    Widget cell(String name, String v) => Expanded(
          child: Row(
            children: [
              SizedBox(width: 56, child: Text(name, maxLines: 1, style: label)),
              Expanded(
                child: Text(v, maxLines: 1, style: value, textAlign: TextAlign.right),
              ),
            ],
          ),
        );
    // Two columns of three (RMS beside peak) so the stats fit a short strip.
    Widget row(Widget a, Widget b) => Row(children: [a, const SizedBox(width: 14), b]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          row(cell('RMS RA', GuidingStrip.fmt(s.rmsRa, u)), cell('Peak RA', GuidingStrip.fmt(s.peakRa, u))),
          row(cell('RMS Dec', GuidingStrip.fmt(s.rmsDec, u)), cell('Peak Dec', GuidingStrip.fmt(s.peakDec, u))),
          row(cell('RMS Tot', GuidingStrip.fmt(s.rmsTotal, u)),
              cell('RA Osc', s.raOscIndex == null ? '—' : s.raOscIndex!.toStringAsFixed(2))),
          Text(
            '${s.samples} of ${model.steps.length} frames · ${model.unitLabel}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: label,
          ),
        ],
      ),
    );
  }
}

/// The graph itself, or why it is empty.
class GuideGraphArea extends ConsumerWidget {
  const GuideGraphArea({super.key, required this.model});
  final GuideGraphModel model;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(guiderStatusProvider).value;
    final String? empty;
    if (_oldGuiding(ref) case final old?) {
      empty = oldReadingText(context.l10n, old, EquipmentDeviceType.guider);
    } else if (status == null || !status.isConnected) {
      empty = 'Guider not connected';
    } else if (model.visible.isEmpty) {
      empty = status.isCorrecting
          ? 'Waiting for guide frames…'
          : 'Not guiding';
    } else {
      empty = null;
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        color: AraColors.bgPanelAlt,
        child: empty != null
            ? Center(
                child: Text(empty,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: AraColors.textDisabled)),
              )
            : CustomPaint(
                size: Size.infinite,
                painter: GuideGraphPainter(
                  model,
                  // The theme's font, so the axis labels match the UI
                  // instead of the engine default.
                  labelStyle: Theme.of(context).textTheme.labelSmall ??
                      const TextStyle(fontSize: 9),
                ),
              ),
      ),
    );
  }
}

/// PHD2's graph: time runs left → right with the newest frame at the right
/// edge and a fixed window of `xRange` frames, so the trace scrolls as frames
/// arrive. RA error in blue, Dec in red, correction pulses as faint bars from
/// the zero line (same hues). Markers like PHD2: a dashed vertical "Dither"
/// line at each dither, the settle window shaded until settle done, a red ×
/// on the zero line where the star was lost.
class GuideGraphPainter extends CustomPainter {
  GuideGraphPainter(
    this.model, {
    TextStyle? labelStyle,
    this.compact = false,
    this.corrections = true,
  }) : labelStyle = labelStyle ?? const TextStyle(fontSize: 9);

  /// On a phone held sideways: the traces take the whole width, with only the
  /// zero line behind them, and Dec is dashed. What is around the graph names
  /// the lines and its height.
  final bool compact;

  /// Off leaves the correction pulses out whatever the graph's setting.
  final bool corrections;

  final GuideGraphModel model;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final visible = model.visible;
    final half = model.yHalfRange;
    final unit = model.inArcsec ? '″' : 'px';
    const leftGutter = 34.0;
    final plot = compact
        ? Offset.zero & size
        : Rect.fromLTWH(leftGutter, 4, size.width - leftGutter - 4,
            size.height - 8);
    final midY = plot.center.dy;
    double yOf(double v) =>
        (midY - (v / half) * (plot.height / 2)).clamp(plot.top, plot.bottom);

    // Grid: zero line, ±half, ±half/2.
    final grid = Paint()
      ..color = AraColors.border
      ..strokeWidth = 1;
    final zero = Paint()
      ..color = AraColors.textDisabled
      ..strokeWidth = 1;
    if (compact) {
      for (var x = plot.left; x < plot.right; x += 7) {
        canvas.drawLine(Offset(x, midY), Offset(math.min(x + 4, plot.right), midY), zero);
      }
    } else {
      for (final f in [-1.0, -0.5, 0.5, 1.0]) {
        final y = yOf(f * half);
        canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      }
      canvas.drawLine(Offset(plot.left, midY), Offset(plot.right, midY), zero);
      _label(canvas, '+${_fmt(half)}$unit', Offset(0, plot.top - 2));
      _label(canvas, '0', Offset(0, midY - 6));
      _label(canvas, '−${_fmt(half)}$unit', Offset(0, plot.bottom - 10));
    }

    if (visible.isEmpty) return;
    final slot = plot.width / math.max(1, model.settings.xRange - 1);
    double xOf(int i) => plot.right - (visible.length - 1 - i) * slot;

    // Markers go under everything else.
    _markers(canvas, plot, visible, xOf, slot);

    // Pulses next, so the traces draw over them. Scaled to the largest pulse
    // in view (≥ 100 ms so a run of tiny nudges stays tiny).
    if (corrections && model.settings.showCorrections) {
      var maxPulse = 100.0;
      for (final s in visible) {
        maxPulse = math.max(maxPulse, math.max(s.raPulseMs.abs(), s.decPulseMs.abs()));
      }
      final raPulse = Paint()
        ..color = AraColors.accentInfo.withValues(alpha: 0.35)
        ..strokeWidth = math.max(1, slot * 0.6);
      final decPulse = Paint()
        ..color = AraColors.accentError.withValues(alpha: 0.35)
        ..strokeWidth = math.max(1, slot * 0.6);
      for (var i = 0; i < visible.length; i++) {
        final s = visible[i];
        final x = xOf(i);
        if (s.raPulseMs != 0) {
          final h = s.raPulseMs / maxPulse * (plot.height / 2) * 0.8;
          canvas.drawLine(Offset(x, midY), Offset(x, midY - h), raPulse);
        }
        if (s.decPulseMs != 0) {
          final h = s.decPulseMs / maxPulse * (plot.height / 2) * 0.8;
          canvas.drawLine(Offset(x, midY), Offset(x, midY - h), decPulse);
        }
      }
    }

    // Error traces. A null sample (lost star) breaks the line.
    _trace(canvas, visible, xOf, yOf, AraColors.accentInfo, (s) => model.pick(s).$1);
    _trace(canvas, visible, xOf, yOf, compact ? AraColors.errorText : AraColors.accentError, (s) => model.pick(s).$2, dashed: compact);
  }

  /// x of a marker: between the last frame at or before it and the next one;
  /// null when it predates the window (the caller still tracks its state —
  /// a settle that began before the first visible frame is still a settle).
  double? _markerX(GuideMarker m, List<GuideStep> visible,
          double Function(int) xOf, double slot) =>
      _timeX(m.at, visible, xOf, slot);

  double? _timeX(DateTime at, List<GuideStep> visible,
      double Function(int) xOf, double slot) {
    if (visible.isEmpty || at.isBefore(visible.first.at)) return null;
    var i = visible.length - 1;
    while (i > 0 && visible[i].at.isAfter(at)) {
      i--;
    }
    return xOf(i) + slot / 2;
  }

  void _markers(Canvas canvas, Rect plot, List<GuideStep> visible,
      double Function(int) xOf, double slot) {
    final dither = Paint()
      ..color = AraColors.accentWarning
      ..strokeWidth = 1;
    final settle = Paint()
      ..color = AraColors.accentWarning.withValues(alpha: 0.08);
    final lost = Paint()
      ..color = AraColors.accentError
      ..strokeWidth = 2;
    // The settle shading is drawn from the model's own windows, so the graph
    // and the stats agree on what is settling (a lost settle_done ends at
    // the next guiding start/stop in both). A window opened before the first
    // visible frame starts at the left edge; one that also ended before it
    // draws nothing (the first replay of a real log shaded the whole plot
    // that way); one still open runs to the right edge.
    if (visible.isNotEmpty) {
      for (final (start, end) in model.settleWindows) {
        if (end != null && end.isBefore(visible.first.at)) continue;
        final x0 = _timeX(start, visible, xOf, slot) ?? plot.left;
        final x1 = end == null ? plot.right : (_timeX(end, visible, xOf, slot) ?? plot.left);
        if (x1 > x0) {
          canvas.drawRect(Rect.fromLTRB(x0, plot.top, x1, plot.bottom), settle);
        }
      }
    }
    for (final m in model.markers) {
      final x = _markerX(m, visible, xOf, slot);
      switch (m.kind) {
        case GuideMarkerKind.dithered:
          if (x != null) {
            _dashedVertical(canvas, x, plot, dither);
            _label(canvas, 'Dither', Offset(x + 2, plot.top), color: AraColors.accentWarning);
          }
        case GuideMarkerKind.settling:
        case GuideMarkerKind.settleDone:
          break; // drawn above, from model.settleWindows
        case GuideMarkerKind.starLost:
          if (x != null) {
            final y = plot.center.dy;
            canvas.drawLine(Offset(x - 5, y - 5), Offset(x + 5, y + 5), lost);
            canvas.drawLine(Offset(x - 5, y + 5), Offset(x + 5, y - 5), lost);
          }
        case GuideMarkerKind.guidingStarted:
        case GuideMarkerKind.resumed:
          if (x != null) {
            _dashedVertical(canvas, x, plot,
                Paint()..color = AraColors.accentConnected..strokeWidth = 1);
          }
        case GuideMarkerKind.calibrationStarted:
        case GuideMarkerKind.calibrationComplete:
        case GuideMarkerKind.calibrationFailed:
        case GuideMarkerKind.guidingStopped:
        case GuideMarkerKind.paused:
        case GuideMarkerKind.lockPositionLost:
          break;
      }
    }
  }

  void _dashedVertical(Canvas canvas, double x, Rect plot, Paint paint) {
    for (var y = plot.top; y < plot.bottom; y += 6) {
      canvas.drawLine(Offset(x, y), Offset(x, math.min(y + 3, plot.bottom)), paint);
    }
  }

  void _trace(Canvas canvas, List<GuideStep> visible, double Function(int) xOf,
      double Function(double) yOf, Color color, double? Function(GuideStep) pick,
      {bool dashed = false}) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = compact ? 2 : 1.5
      ..color = color;
    final path = Path();
    var open = false;
    for (var i = 0; i < visible.length; i++) {
      final v = pick(visible[i]);
      if (v == null) {
        open = false;
        continue;
      }
      final p = Offset(xOf(i), yOf(v));
      if (!open) {
        path.moveTo(p.dx, p.dy);
        open = true;
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    if (!dashed) return canvas.drawPath(path, paint);
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 7) {
        canvas.drawPath(m.extractPath(d, math.min(d + 4, m.length)), paint);
      }
    }
  }

  static String _fmt(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  void _label(Canvas canvas, String text, Offset at, {Color? color}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: labelStyle.copyWith(
            fontSize: 9, color: color ?? AraColors.textSecondary),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 40);
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(GuideGraphPainter old) =>
      old.model.steps != model.steps ||
      old.model.markers != model.markers ||
      old.model.settings != model.settings ||
      old.model.fallbackScale != model.fallbackScale ||
      old.compact != compact ||
      old.corrections != corrections ||
      old.labelStyle != labelStyle;
}

/// Guide / Stop guiding on the strip header. Guiding stopped by hand — or by
/// the guide camera's Stop — used to have no way back short of a run's Start
/// Guiding step (2026-10-17).
class _GuideButton extends ConsumerStatefulWidget {
  final GuiderStatus status;
  const _GuideButton({required this.status});

  @override
  ConsumerState<_GuideButton> createState() => _GuideButtonState();
}

class _GuideButtonState extends ConsumerState<_GuideButton> {
  bool _busy = false;

  Future<void> _start() async {
    setState(() => _busy = true);
    try {
      await ref.read(guiderStatusProvider.notifier).startGuiding();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(e is GuideStartFailed
              ? friendlyError(context.l10n, e)
              : context.l10n.guidingStripGuideFailed(failureReason(context.l10n, e)))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final guiding = widget.status.stopEndsPhase;
    // Calibration turns the mount: no start under a main-camera frame. Stop
    // never waits.
    final waits = !guiding && ref.watch(rigCameraTakingFramesProvider);
    final button = TextButton.icon(
      key: const Key('guide-toggle-button'),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: Theme.of(context).textTheme.bodySmall,
      ),
      onPressed: guiding
          ? () => unawaited(ref.read(stopProvider.notifier).guiding())
          : _busy || waits
          ? null
          : _start,
      icon: Icon(guiding ? Icons.stop : Icons.play_arrow, size: 16),
      label: Text(guiding ? context.l10n.guideStop : context.l10n.guidingStripGuide),
    );
    return waits
        ? Tooltip(message: context.l10n.shellMainCameraBusy, child: button)
        : button;
  }
}
