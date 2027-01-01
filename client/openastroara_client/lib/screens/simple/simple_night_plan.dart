import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/sequence/imaging_run_body.dart' show FilterPlanStep;
import '../../state/equipment/filter_wheel_state.dart';
import '../../state/planning/suggested_sub.dart';
import '../../state/settings/site_settings_state.dart';
import '../../state/simple_run_state.dart';
import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../state/sky_atlas/session_plan_maker.dart';
import '../../state/sky_atlas/session_plan_state.dart';
import '../../state/sky_atlas/tonight_sky_state.dart' show clockProvider, skyClockProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/imaging_regions.dart' show regionAwareName;
import '../../util/planned_start.dart' show isTomorrow;
import '../../util/session_planner.dart';
import '../../widgets/adaptive_controls.dart';
import '../../widgets/sequencer/sub_length_notes.dart';
import 'phone_sheet.dart';
import 'simple_plan_panel.dart' show simpleSelectionOf;
import 'simple_plan_sideways.dart' show SideFoot, SideLayout;
import 'simple_preview_panel.dart' show formatExposure;
import 'simple_shell.dart' show SimpleSegments;

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String _time(TimeOfDay t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Plan my night in Simple's Plan sheet (ADR 0027): what Standard's "Plan
/// tonight's session" asks (from, to, how many targets) and the same planner
/// ([makeSessionPlan]), so both looks suggest the same targets and times for
/// the same night. The suggestion shows before anything changes; one button
/// adds its targets to Simple's plan, in slot order, each with its filters
/// and frames. In place of the sheet's plan while it is open (inline: Simple
/// has no popups).
class SimpleNightPlanForm extends ConsumerStatefulWidget {
  const SimpleNightPlanForm({
    super.key,
    required this.onClose,
    required this.onAdded,
  });

  final VoidCallback onClose;

  /// The targets added, by name.
  final ValueChanged<List<String>> onAdded;

  @override
  ConsumerState<SimpleNightPlanForm> createState() =>
      _SimpleNightPlanFormState();
}

class _SimpleNightPlanFormState extends ConsumerState<SimpleNightPlanForm> {
  bool _planning = false;
  bool _adding = false;

  /// Add found the suggestion over: the one that shows now is new.
  bool _renewed = false;

  /// The wheel folded out under From (true) or To (false); null: none.
  bool? _wheel;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    // The suggestion at once, for the window as it stands.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final plan = ref.read(sessionPlanProvider).plan;
      if (plan == null || sessionPlanOver(plan, ref.read(clockProvider)())) {
        _plan();
      }
    });
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _plan() async {
    _again?.cancel();
    setState(() {
      _planning = true;
      _renewed = false;
    });
    try {
      await makeSessionPlan(ref, alive: () => mounted);
    } finally {
      if (mounted) setState(() => _planning = false);
    }
  }

  /// A change of window plans again once the wheel rests a moment.
  void _planSoon() {
    _again?.cancel();
    _again = Timer(const Duration(milliseconds: 600), () {
      if (mounted) _plan();
    });
  }

  /// The sub of a filter on the slot's target.
  SuggestedSub _subFor(SessionPlanTarget t, String filterName) =>
      ref.read(suggestedSubInputsProvider).of(
        filterName: filterName,
        raDeg: t.object.raDeg,
        decDeg: t.object.decDeg,
      );

  /// The slot's rows in Simple's plan.
  List<FilterPlanStep> _steps(SessionPlanTarget t, SessionOverheads o) {
    final inputs = ref.read(suggestedSubInputsProvider);
    SuggestedSub subFor(String filterName) => _subFor(t, filterName);
    // No recommended sub and no profile default: nothing to plan with
    // (ADR 0015).
    if (!subFor('').recommended && inputs.defaultSeconds == null) {
      return const [];
    }
    return simpleNightPlanSteps(
      t,
      o,
      inputs.filterSet?.filters ?? const [],
      subFor,
      // A wheel the daemon retains, connected or not.
      canChangeFilters: ref.read(filterWheelProvider).value != null,
    );
  }

  /// Each slot joins Simple's plan in order, as a picked target with its
  /// rows does on Add to queue, and the queue starts when the first slot does.
  /// Stops at the first that fails (the sheet says why).
  Future<void> _add(SessionPlan plan, SessionOverheads overheads) async {
    if (_adding) return;
    // Open since the day before: what it adds shows first.
    if (sessionPlanOver(plan, ref.read(clockProvider)())) {
      await _plan();
      if (mounted) setState(() => _renewed = true);
      return;
    }
    setState(() {
      _adding = true;
      _renewed = false;
    });
    // Held past the awaits: the sheet may close before the last answer.
    final container = ProviderScope.containerOf(context, listen: false);
    final run = ref.read(simpleRunProvider.notifier);
    final rows = ref.read(simpleRunPlanProvider.notifier);
    final selection = ref.read(planetariumSelectionProvider.notifier);
    final added = <String>[];
    final firstStart = plan.targets.first.startUtc.toLocal();
    try {
      final slots = [for (final t in plan.targets) (t, _steps(t, overheads))];
      for (final (t, steps) in slots) {
        if (steps.isEmpty) break;
        selection.set(simpleSelectionOf(t.object));
        rows.load(steps);
        if (!await run.create(startsAt: firstStart)) break;
        added.add(t.object.name);
      }
    } finally {
      // The sheet's rows go back to the profile's.
      container.invalidate(simpleRunPlanProvider);
      if (added.isNotEmpty) selection.set(null);
      if (mounted) setState(() => _adding = false);
    }
    if (added.isNotEmpty && mounted) widget.onAdded(added);
  }

  /// What there is to know about the lengths of [plan]'s slots.
  List<SubLengthNote> _notes(SessionPlan plan, SessionOverheads o) {
    final l10n = context.l10n;
    final subs = <SubLengthRow>[
      for (final t in plan.targets)
        for (final s in _steps(t, o))
          (
            filterName: s.filterName,
            seconds: s.exposureSeconds,
            suggested: _subFor(t, s.filterName),
          ),
    ];
    return [?typicalCameraNote(l10n, subs), ...subLengthNotes(l10n, subs)];
  }

  Widget _window(bool from, SessionPlanState s) {
    final l10n = context.l10n;
    final open = _wheel == from;
    return OutlinedButton.icon(
      key: Key(from ? 'simple-night-plan-from' : 'simple-night-plan-to'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(44, 44),
        foregroundColor: open ? AraColors.selectionFg : null,
        backgroundColor: open ? AraColors.selectionBg : null,
      ),
      icon: const Icon(Icons.schedule, size: 18),
      label: Text(
        from
            ? l10n.nightPlanFrom(_time(s.start))
            : l10n.nightPlanTo(_time(s.end)),
      ),
      onPressed: () => setState(() => _wheel = open ? null : from),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = ref.watch(sessionPlanProvider);
    final plan = s.plan;
    ref.watch(skyClockProvider); // midnight ends "tomorrow"
    // The slots' subs, as [_steps] reads them.
    ref.watch(suggestedSubInputsProvider);
    final busy = _planning || _adding;
    final n = ref.read(sessionPlanProvider.notifier);
    final wheel = _wheel;
    final dim = kSimpleText.copyWith(color: AraColors.textSecondary);
    final lines = <Widget>[
        PanelHead(l10n.planMyNight),
        Text(l10n.nightPlanIntro, style: dim),
        Row(
          spacing: AraSpace.s8,
          children: [
            Expanded(child: _window(true, s)),
            Expanded(child: _window(false, s)),
          ],
        ),
        if (wheel != null)
          SizedBox(
            key: const Key('simple-night-plan-wheel'),
            height: 132,
            child: CupertinoDatePicker(
              key: ValueKey(wheel),
              mode: CupertinoDatePickerMode.time,
              use24hFormat: MediaQuery.alwaysUse24HourFormatOf(context),
              minuteInterval: 5,
              initialDateTime: () {
                final t = wheel ? s.start : s.end;
                return DateTime(2000, 1, 1, t.hour, t.minute ~/ 5 * 5);
              }(),
              onDateTimeChanged: (d) {
                final t = TimeOfDay(hour: d.hour, minute: d.minute);
                wheel ? n.setStart(t) : n.setEnd(t);
                _planSoon();
              },
            ),
          ),
        Row(
          spacing: AraSpace.s8,
          children: [
            Text(l10n.nightPlanTargets, style: kSimpleText),
            Expanded(
              child: SimpleSegments<int>(
                keyPrefix: 'simple-night-plan-count',
                group: l10n.nightPlanTargets,
                options: [for (var i = 1; i <= 4; i++) (i, '$i', '$i')],
                selected: s.targetCount,
                onPick: busy
                    ? null
                    : (c) {
                        n.setTargetCount(c);
                        _plan();
                      },
              ),
            ),
          ],
        ),
        const Divider(height: 1, color: AraColors.border),
        if (_planning || plan == null)
          Row(
            spacing: AraSpace.s8,
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: AdaptiveProgressIndicator(strokeWidth: 2),
              ),
              Text(l10n.nightPlanPlanning, style: dim),
            ],
          )
        else if (plan.targets.isEmpty)
          Text(plan.notes.join(' '), style: dim)
        else ...[
          PanelHead(l10n.nightPlanSuggests),
          if (_renewed) Text(l10n.nightPlanRenewed, style: kSimpleText),
          if (isTomorrow(
            ref.watch(siteSettingsProvider).value,
            plan.targets.first.startUtc.toLocal(),
            ref.read(clockProvider)(),
          ))
            Text(l10n.nightPlanTomorrow, style: kSimpleText),
          for (final (i, t) in plan.targets.indexed)
            _Slot(
              key: Key('simple-night-plan-slot-$i'),
              time:
                  '${_hhmm(t.startUtc.toLocal())}–${_hhmm(t.endUtc.toLocal())}',
              name: regionAwareName(
                t.object.id,
                t.object.aliases,
                t.object.name,
              ),
              steps: _steps(t, s.overheads),
            ),
          for (final (i, note) in _notes(plan, s.overheads).indexed)
            Text(
              note.text,
              key: Key('simple-night-plan-note-$i'),
              style: AraText.caption,
            ),
        ],
    ];
    final add = Text(
      _adding
          ? l10n.nightPlanAdding
          : l10n.nightPlanAdd(
              plan == null || plan.targets.isEmpty
                  ? s.targetCount
                  : plan.targets.length,
            ),
    );
    final onAdd = busy || plan == null || plan.targets.isEmpty
        ? null
        : () => _add(plan, s.overheads);
    final foot = Row(
          mainAxisAlignment: MainAxisAlignment.end,
          spacing: AraSpace.s8,
          children: [
            OutlinedButton(
              key: const Key('simple-night-plan-cancel'),
              onPressed: _adding ? null : widget.onClose,
              child: Text(l10n.planCancel),
            ),
            Flexible(
              child: FilledButton(
                key: const Key('simple-night-plan-add'),
                onPressed: onAdd,
                child: add,
              ),
            ),
          ],
        );
    const key = Key('simple-night-plan');
    // Sideways: the hours on the left, what Ara suggests on the right.
    if (PhoneLook.sidewaysOf(context)) {
      final split = lines.indexWhere((line) => line is Divider);
      return SideLayout(
        key: key,
        // The words last: the choices show without a scroll.
        columns: [
          PanelLines(lines: [...lines.sublist(2, split), lines[1]]),
          PanelLines(lines: lines.sublist(split + 1)),
        ],
        foot: SideFoot(
          note: Text(
            l10n.planMyNight,
            style: kPhoneText.copyWith(fontWeight: FontWeight.w700),
          ),
          buttons: [
            FilledButton(
              key: const Key('simple-night-plan-cancel'),
              style: SideFoot.quiet,
              onPressed: _adding ? null : widget.onClose,
              child: Text(l10n.planCancel),
            ),
            FilledButton(
              key: const Key('simple-night-plan-add'),
              style: SideFoot.main,
              onPressed: onAdd,
              child: add,
            ),
          ],
        ),
      );
    }
    return PhoneSheetBody(key: key, foot: foot, children: phoneGroups(lines));
  }
}

/// One slot of the suggestion: its time, the target, and what it takes.
class _Slot extends StatelessWidget {
  const _Slot({
    super.key,
    required this.time,
    required this.name,
    required this.steps,
  });

  final String time;
  final String name;
  final List<FilterPlanStep> steps;

  @override
  Widget build(BuildContext context) {
    final filters = [
      for (final s in steps)
        if (s.filterName.isNotEmpty) s.filterName,
    ];
    String frames(int count, double seconds) => context.l10n.nightPlanFrames(
      count,
      formatExposure(context.l10n, Duration(milliseconds: (seconds * 1000).round())),
    );
    final alike = {for (final s in steps) s.exposureSeconds}.length == 1;
    final line = alike
        ? [
            if (filters.isNotEmpty) filters.join(', '),
            frames(simplePlanTotal(steps), steps.first.exposureSeconds),
          ]
        : [
            for (final s in steps)
              '${s.filterName} ${frames(s.frameCount, s.exposureSeconds)}',
          ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AraSpace.s8),
      child: Row(
        spacing: AraSpace.s12,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              time,
              style: kSimpleText.copyWith(
                color: AraColors.linkText,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
                ),
                if (line.isNotEmpty)
                  Text(line.join(' · '), style: AraText.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
