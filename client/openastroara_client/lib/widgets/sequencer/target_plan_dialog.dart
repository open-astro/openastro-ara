import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/sequence/imaging_run_body.dart';
import '../../state/settings/camera_electronics_state.dart';
import '../../state/settings/filter_set_state.dart';
import '../../state/settings/filter_wheel_labels_state.dart';
import '../../state/settings/imaging_defaults_state.dart';
import '../../state/settings/optics_settings_state.dart';
import '../../state/settings/phd2_settings_state.dart';
import '../../state/settings/site_settings_state.dart';
import '../../state/planning/planning_prefs_state.dart';
import '../../state/planning/sky_model_calibration_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/optimal_sub_local.dart';
import '../adaptive_dialog.dart';

/// What the user picked in the target-plan chooser: a per-filter plan (or
/// null for the plain default loop) and whether to guide + dither.
class TargetPlanChoice {
  final List<FilterPlanStep>? filterPlan;
  final bool guide;

  /// True when the rig has NO filter wheel configured: the plan's filter
  /// changes become Wait-for-User pauses (S58.12-b) so the user can swap
  /// screw-in filters by hand and press Resume.
  final bool manualFilterSwap;
  const TargetPlanChoice(
      {this.filterPlan, required this.guide, this.manualFilterSwap = false});
}

/// One selectable plan card: a label plus its ready-computed steps
/// (null steps = the basic default loop).
class _PlanOption {
  final String label;
  final String subtitle;
  final List<FilterPlanStep>? steps;
  const _PlanOption(this.label, this.subtitle, this.steps);
}

/// §Run smart targets — the plan chooser shown when a target is sent to the
/// sequencer and the user has a planning filter set to choose from. Builds
/// SHO / LRGB / single-filter options with per-filter exposures from the
/// local Glover calculation (clamped to a practical range) and frame counts
/// that split tonight's remaining dark window across the chosen filters.
///
/// Returns null when the user cancels. When the filter set offers no real
/// choice (empty, or OSC/dual-band only), callers should skip the dialog via
/// [planOptionsAvailable] and build the basic run directly.
Future<TargetPlanChoice?> showTargetPlanDialog(
  BuildContext context, {
  required String targetName,
  required double raDeg,
  required double decDeg,
  double? remainingDarkHours,
  // Whether the rig has a guider at all. Without one the guide toggle is not
  // offered (the run is cooked from the rig — no guider, no guiding).
  bool guiderAvailable = true,
}) async {
  // #1140 P2 — the rig's fitted sky-model calibration, resolved BEFORE the
  // dialog builds its options (built once in initState): a fresh launch may
  // still be loading the store. An unreachable rig plans with the spec sheet.
  var skyCalibrationK = const <String, double>{};
  try {
    skyCalibrationK = (await ProviderScope.containerOf(context, listen: false)
                .read(skyModelCalibrationProvider.future))
            ?.appliedK ??
        const {};
  } catch (_) {
    // no scope, or the store failed: spec-sheet model
  }
  if (!context.mounted) return null;
  return showAdaptiveAlert<TargetPlanChoice>(
    context: context,
    builder: (_) => _TargetPlanDialog(
      targetName: targetName,
      raDeg: raDeg,
      decDeg: decDeg,
      remainingDarkHours: remainingDarkHours,
      guiderAvailable: guiderAvailable,
      skyCalibrationK: skyCalibrationK,
    ),
  );
}

/// Whether [filters] offers a real filter-change choice (any mono narrowband
/// or broadband filter). OSC / dual- / tri-band shooters image through one
/// fixed filter — no plan to choose.
bool planOptionsAvailable(List<PlanningFilter> filters) {
  final hasMono = filters.any(
    (f) => switch (f.kind) {
      FilterKind.ha ||
      FilterKind.oiii ||
      FilterKind.sii ||
      FilterKind.l ||
      FilterKind.r ||
      FilterKind.g ||
      FilterKind.b =>
        true,
      FilterKind.osc || FilterKind.duo || FilterKind.tri => false,
    },
  );
  // An OSC/manual rig with two or more swappable filters (e.g. a dual-band
  // plus a UV/IR cut) also has a real choice to make - the plan chooser
  // offers "X only" sessions and the swaps become Wait-for-User pauses.
  final swappable = filters.where((f) => f.kind != FilterKind.osc).length;
  return hasMono || swappable >= 2;
}

/// A practical per-filter sub length (the plan chooser's, and Simple Mode
/// Run's hint): the local Glover recommendation, never below the user's
/// default exposure (Glover's floor is a MINIMUM — "8 s works" is true but
/// nobody wants 3,000 files), never above the
/// saturation ceiling, capped at 10 min so a narrowband floor can't demand
/// unguidable subs. Falls back to the default exposure when the setup
/// can't compute.
double suggestedSubSeconds(
  WidgetRef ref, {
  required String filterName,
  required double raDeg,
  required double decDeg,
  required double defaultExposure,
  Map<String, double> skyCalibrationK = const {},
}) {
  final outcome = resolveOptimalSubLocal(
    optics: ref.read(opticsSettingsProvider.notifier).saved,
    electronics: ref.read(cameraElectronicsProvider.notifier).saved,
    site: ref.read(siteSettingsProvider.notifier).saved,
    filterSet: ref.read(filterSetProvider.notifier).saved ?? const FilterSetSettings(),
    filterName: filterName,
    raDeg: raDeg,
    decDeg: decDeg,
    noiseTolerancePct: ref.read(planningPrefsProvider).noiseTolerancePct,
    skyCalibrationK: skyCalibrationK,
  );
  if (outcome is! LocalOptimalSubSuccess) {
    return defaultExposure > 0 ? defaultExposure : 60;
  }
  final r = outcome.result;
  var sec = math.max(r.recommendedSec, defaultExposure);
  if (r.viable) sec = math.min(sec, r.ceilingSec);
  // Floor at 30 s: past the Glover floor the quality penalty is essentially
  // flat, but a 10 s luminance plan means ~350 files/hour — hours of extra
  // stacking for no measurable gain. (The per-node advisor still shows the
  // pure floor; this floor is a PLAN practicality, not physics.) The
  // saturation ceiling still wins when the sky is truly that bright.
  sec = sec.clamp(30.0, 600.0);
  if (r.viable && r.ceilingSec < sec) sec = math.max(1.0, r.ceilingSec);
  // Round to something a human would type: nearest 10 s above a minute,
  // nearest 5 s below.
  final step = sec >= 60 ? 10 : 5;
  return math.max(step, (sec / step).round() * step).toDouble();
}

/// A plan row's frames (the plan chooser's, and Simple Mode Plan's): tonight's
/// remaining window split evenly across [filterCount] filters at
/// [exposureSeconds] a sub; with no window, 60 frames split the same way.
int planFrameCount(
  double exposureSeconds, {
  required double? remainingDarkHours,
  required int filterCount,
}) =>
    defaultFrameCount(
      exposureSeconds,
      remainingDarkHours:
          remainingDarkHours == null ? null : remainingDarkHours / filterCount,
      fallbackFrames: math.max(12, 60 ~/ filterCount),
    );

class _TargetPlanDialog extends ConsumerStatefulWidget {
  const _TargetPlanDialog({
    required this.targetName,
    required this.raDeg,
    required this.decDeg,
    required this.remainingDarkHours,
    required this.guiderAvailable,
    this.skyCalibrationK = const {},
  });

  final String targetName;
  final double raDeg;
  final double decDeg;
  final double? remainingDarkHours;
  final bool guiderAvailable;

  /// #1140 P2 — the rig's sky-model calibration by filter-kind wire token
  /// (`SkyModelCalibration.appliedK`), resolved by [showTargetPlanDialog].
  final Map<String, double> skyCalibrationK;

  @override
  ConsumerState<_TargetPlanDialog> createState() => _TargetPlanDialogState();
}

class _TargetPlanDialogState extends ConsumerState<_TargetPlanDialog> {
  int _selected = 0;
  late bool _guide;
  late final bool _manualSwap;
  late final List<_PlanOption> _options;

  @override
  void initState() {
    super.initState();
    // Guide whenever the rig has a guider; dithering is the guider settings'
    // own call (see _ditherCadence), not the reason to guide.
    _guide = widget.guiderAvailable;
    // No labelled wheel slots = no filter wheel on this rig: the plan's
    // filter changes become Wait-for-User pauses (screw-in swap + Resume).
    final wheel = ref.read(filterWheelLabelsProvider).value;
    _manualSwap =
        wheel != null &&
        !List.generate(
          wheel.slotCount,
          (i) => wheel.labelAt(i + 1),
        ).any((l) => l.trim().isNotEmpty);
    _options = _buildOptions();
  }

  List<FilterPlanStep> _steps(List<PlanningFilter> picked) {
    // The create refuses before this chooser while the defaults are not
    // loaded (create_imaging_run); 0 = no default sub (ADR 0015).
    final defaults = ref.read(imagingDefaultsProvider.notifier).saved;
    final defaultExposure = defaults == null
        ? 0.0
        : defaults.defaultExposure.inMilliseconds /
            Duration.millisecondsPerSecond;
    return [
      for (final f in picked)
        () {
          final exp = suggestedSubSeconds(
            ref,
            filterName: f.name,
            raDeg: widget.raDeg,
            decDeg: widget.decDeg,
            defaultExposure: defaultExposure,
            skyCalibrationK: widget.skyCalibrationK,
          );
          return FilterPlanStep(
            filterName: f.name,
            exposureSeconds: exp,
            frameCount: planFrameCount(
              exp,
              remainingDarkHours: widget.remainingDarkHours,
              filterCount: picked.length,
            ),
          );
        }(),
    ];
  }

  static String _fmtSec(double s) =>
      s >= 120 ? '${(s / 60).toStringAsFixed(s % 60 == 0 ? 0 : 1)} min' : '${s.round()} s';

  String _subtitle(List<FilterPlanStep> steps) => steps
      .map((s) => '${s.filterName} ${_fmtSec(s.exposureSeconds)} × ${s.frameCount}')
      .join(' ·   ');

  List<_PlanOption> _buildOptions() {
    final filters = ref.read(filterSetProvider.notifier).saved?.filters ?? const [];
    PlanningFilter? byKind(FilterKind k) =>
        filters.where((f) => f.kind == k).firstOrNull;

    final options = <_PlanOption>[];

    final narrow = [
      for (final k in [FilterKind.ha, FilterKind.oiii, FilterKind.sii])
        ?byKind(k),
    ];
    if (narrow.isNotEmpty) {
      final steps = _steps(narrow);
      options.add(_PlanOption(
        narrow.length == 3
            ? 'Narrowband · SHO'
            : 'Narrowband · ${narrow.map((f) => f.name).join(" / ")}',
        _subtitle(steps),
        steps,
      ));
    }

    final broad = [
      for (final k in [FilterKind.l, FilterKind.r, FilterKind.g, FilterKind.b])
        ?byKind(k),
    ];
    if (broad.isNotEmpty) {
      final steps = _steps(broad);
      options.add(_PlanOption(
        broad.length >= 4 ? 'Broadband · LRGB' : 'Broadband · ${broad.map((f) => f.name).join(" / ")}',
        _subtitle(steps),
        steps,
      ));
    }

    // Every filter singly — for the "just shoot Ha tonight" session.
    for (final f in filters) {
      if (f.kind == FilterKind.osc) continue;
      final steps = _steps([f]);
      options.add(_PlanOption('${f.name} only', _subtitle(steps), steps));
    }

    options.add(const _PlanOption(
      'Basic',
      'One loop with your Imaging Defaults — no filter changes.',
      null,
    ));
    return options;
  }

  /// The dither cadence the run takes; none while the guider settings are
  /// not loaded (ADR 0015: never a client default).
  String get _ditherNote =>
      switch (ref.read(phd2SettingsProvider.notifier).saved?.ditherEveryNFrames) {
        null => '',
        final n => ', dithers every $n frame(s)',
      };

  @override
  Widget build(BuildContext context) {
    return adaptiveAlertDialog(
      backgroundColor: AraColors.bgPanel,
      title: Text('Plan for ${widget.targetName}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Pick how tonight gets imaged — exposures come from your '
                'optics and sky, frames split the window across filters. '
                'Everything stays editable in the sequence afterwards.',
                style:
                    TextStyle(color: AraColors.textSecondary, fontSize: 12),
              ),
              if (_manualSwap) ...[
                const SizedBox(height: 8),
                const Text(
                  'No filter wheel configured - at each filter change the run '
                  'will pause and wait for you to swap the filter and press '
                  'Resume.',
                  style:
                      TextStyle(color: AraColors.accentInfo, fontSize: 12),
                ),
              ],
              const SizedBox(height: 12),
              for (var i = 0; i < _options.length; i++)
                _PlanCard(
                  option: _options[i],
                  selected: _selected == i,
                  onTap: () => setState(() => _selected = i),
                ),
              const SizedBox(height: 4),
              if (!widget.guiderAvailable)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    'No guider on this rig — the run has no guiding steps.',
                    style: TextStyle(
                        color: AraColors.textSecondary, fontSize: 11.5),
                  ),
                )
              else
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Guide with OpenAstro Guider',
                    style: TextStyle(
                        color: AraColors.textPrimary, fontSize: 13)),
                subtitle: Text(
                  _guide
                      ? 'Starts guiding after autofocus$_ditherNote.'
                      : 'No guiding steps in the run.',
                  style: const TextStyle(
                      color: AraColors.textSecondary, fontSize: 11.5),
                ),
                value: _guide,
                onChanged: (v) => setState(() => _guide = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        adaptiveDialogAction(
          context,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        adaptiveDialogAction(
          context,
          filled: true,
          isDefault: true,
          onPressed: () => Navigator.of(context).pop(TargetPlanChoice(
            filterPlan: _options[_selected].steps,
            guide: _guide,
            manualFilterSwap: _manualSwap,
          )),
          child: const Text('Create run'),
        ),
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final _PlanOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: selected ? AraColors.accentInfo : AraColors.border,
                width: selected ? 1.5 : 1,
              ),
              color: selected
                  ? AraColors.accentInfo.withValues(alpha: 0.08)
                  : Colors.transparent,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(option.label,
                    style: const TextStyle(
                        color: AraColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(option.subtitle,
                    style: const TextStyle(
                        color: AraColors.textSecondary, fontSize: 11.5)),
              ],
            ),
          ),
        ),
      );
}
