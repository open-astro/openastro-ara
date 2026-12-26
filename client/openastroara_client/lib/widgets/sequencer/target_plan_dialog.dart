import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/sequence/imaging_run_body.dart';
import '../../state/settings/filter_set_state.dart';
import '../../state/settings/filter_wheel_labels_state.dart';
import '../../state/settings/phd2_settings_state.dart';
import '../../state/planning/sky_model_calibration_state.dart';
import '../../state/planning/suggested_sub.dart';
import '../../theme/ara_colors.dart';
import '../adaptive_dialog.dart';
import 'sub_length_notes.dart';

/// What the user picked in the target-plan chooser: a per-filter plan (or
/// null for the plain default loop) and whether to guide + dither.
class TargetPlanChoice {
  final List<FilterPlanStep>? filterPlan;
  final bool guide;

  /// True when the rig has NO filter wheel configured: the plan's filter
  /// changes become Wait-for-User pauses (S58.12-b) so the user can swap
  /// screw-in filters by hand and press Resume.
  final bool manualFilterSwap;

  /// True when nobody was asked (no choice of filters to offer): the run takes
  /// the suggested sub. False for a Basic pick, which is the default exposure.
  final bool silent;
  const TargetPlanChoice({
    this.filterPlan,
    required this.guide,
    this.manualFilterSwap = false,
    this.silent = false,
  });
}

/// One selectable plan card: a label plus its ready-computed steps
/// (null steps = the basic default loop).
class _PlanOption {
  final String label;
  final String subtitle;
  final List<FilterPlanStep>? steps;

  /// What there is to say about the lengths ([subLengthNotes]).
  final List<SubLengthRow> subs;
  const _PlanOption(this.label, this.subtitle, this.steps, [this.subs = const []]);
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
  try {
    await ProviderScope.containerOf(
      context,
      listen: false,
    ).read(skyModelCalibrationProvider.future);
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
  });

  final String targetName;
  final double raDeg;
  final double decDeg;
  final double? remainingDarkHours;
  final bool guiderAvailable;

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

  /// The option [label] for [picked]: each filter at its own suggested sub,
  /// and the dark hours split between them.
  _PlanOption _option(String label, List<PlanningFilter> picked) {
    final inputs = ref.read(suggestedSubInputsProvider);
    final subs = <SubLengthRow>[
      for (final f in picked)
        switch (inputs.of(
          filterName: f.name,
          raDeg: widget.raDeg,
          decDeg: widget.decDeg,
        )) {
          final s => (filterName: f.name, seconds: s.seconds, suggested: s),
        },
    ];
    final steps = [
      for (final s in subs)
        FilterPlanStep(
          filterName: s.filterName,
          exposureSeconds: s.seconds,
          frameCount: planFrameCount(
            s.seconds,
            remainingDarkHours: widget.remainingDarkHours,
            filterCount: picked.length,
          ),
        ),
    ];
    return _PlanOption(label, _subtitle(steps), steps, subs);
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
      options.add(_option(
        narrow.length == 3
            ? 'Narrowband · SHO'
            : 'Narrowband · ${narrow.map((f) => f.name).join(" / ")}',
        narrow,
      ));
    }

    final broad = [
      for (final k in [FilterKind.l, FilterKind.r, FilterKind.g, FilterKind.b])
        ?byKind(k),
    ];
    if (broad.isNotEmpty) {
      options.add(_option(
        broad.length >= 4 ? 'Broadband · LRGB' : 'Broadband · ${broad.map((f) => f.name).join(" / ")}',
        broad,
      ));
    }

    // Every filter singly — for the "just shoot Ha tonight" session.
    for (final f in filters) {
      if (f.kind == FilterKind.osc) continue;
      options.add(_option('${f.name} only', [f]));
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
              if (typicalCameraNote(
                    context.l10n,
                    [for (final o in _options) ...o.subs],
                  )
                  case final note?) ...[
                const SizedBox(height: 8),
                Text(note.text,
                    style: const TextStyle(
                        color: AraColors.accentInfo, fontSize: 12)),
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
                for (final note in subLengthNotes(context.l10n, option.subs))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(note.text,
                        style: const TextStyle(
                            color: AraColors.accentInfo, fontSize: 11.5)),
                  ),
              ],
            ),
          ),
        ),
      );
}
