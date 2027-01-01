import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/guiding_assistant.dart';
import '../../state/guider/guider_live_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/guider/guiding_assistant_state.dart';
import '../../state/polar_align/polar_align_state.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../theme/ara_colors.dart';
import '../equipment/old_reading_text.dart';
import 'guide_camera_panel.dart' show GuideCameraView;
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';
import '../adaptive_controls.dart';
import '../guiding_assistant_tip_listener.dart' show guidingAssistantTipText;

Future<void> showGuidingAssistantDialog(BuildContext context) =>
    showDialog<void>(
      context: context,
      builder: (_) => const Dialog(
        insetPadding: EdgeInsets.all(24),
        child: SizedBox(
          width: 640,
          height: 600,
          child: GuidingAssistantPanel(),
        ),
      ),
    );

/// #1364 item 4 — PHD2's Guiding Assistant from Ara (openastro-guider #83):
/// guide output is held off while the star drifts for a couple of minutes;
/// the guider measures drift, seeing and (optionally) Dec backlash, then
/// suggests min-move, exposure and backlash compensation. Accept writes the
/// ticked suggestions to the guider's profile. Needs a selected star and a
/// calibrated mount — the guider says so when they are missing.
class GuidingAssistantPanel extends ConsumerStatefulWidget {
  const GuidingAssistantPanel({super.key});

  /// The sampling lengths offered, seconds. Two minutes is the guider's
  /// default and what PHD2's dialog asks for.
  static const durations = [60.0, 120.0, 180.0, 300.0];

  @override
  ConsumerState<GuidingAssistantPanel> createState() =>
      _GuidingAssistantPanelState();
}

class _GuidingAssistantPanelState extends ConsumerState<GuidingAssistantPanel> {
  double _durationSec = 120;
  bool _measureBacklash = true;
  final Set<String> _accept = {};
  // The suggestions ticked by default belong to one run: a new run re-ticks.
  // Armed (true) while a run is in progress so the next `done` re-ticks even
  // when its sample count equals the last run's (a fixed duration and
  // exposure give the same count run after run — review of #1387).
  bool _retickOnDone = true;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(guidingAssistantProvider);
    final notifier = ref.read(guidingAssistantProvider.notifier);
    final applied = ref.watch(guidingAssistantAppliedProvider);
    // The guider refuses the assistant while it guides (the star must drift
    // freely); Ara says so up front instead of letting a run's guiding be
    // interrupted by a Start that only fails (review of #1387).
    final guiding = ref.watch(
        guiderStatusProvider.select((s) => s.asData?.value?.stopEndsPhase ?? false));
    final liveState = ref.watch(guiderLiveProvider);
    final live = liveState.live;
    final old = ref.watch(guiderLiveOldProvider);
    final liveNotifier = ref.read(guiderLiveProvider.notifier);
    final looping = live.isLooping;
    final starSelected = looping && live.hasLock;
    final calibrated = liveState.calibration.data?.calibrated == true;
    final ready = old == null && looping && starSelected && calibrated;
    // Of an old reading one line says why: not the failed reads as well.
    final error = old == null ? state.error : state.actionError;
    final liveError = old == null ? liveState.error : liveState.actionError;
    final status = state.status;
    final text = Theme.of(context).textTheme;
    final recs = status.recommendations;
    if (status.isRunning) {
      _retickOnDone = true;
    } else if (status.isDone && recs != null && _retickOnDone) {
      _retickOnDone = false;
      // A reopened dialog finds the last run's results: what Accept already
      // wrote stays unticked (and marked applied) rather than being offered
      // again.
      _accept
        ..clear()
        ..addAll(
          recs.suggestions.map((s) => s.key).where((k) => !applied.contains(k)),
        );
    }
    // Asked for only when its advice is on show.
    final polarCheck = status.isDone && (recs?.tips.contains(GuidingAssistantTip.polarAlign) ?? false)
        ? ref.watch(lastPolarCheckProvider).value
        : null;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.insights,
                size: 18,
                color: AraColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Text('Guiding Assistant', style: text.titleMedium),
              const SizedBox(width: 12),
              if (_headline(
                    state,
                    old: old != null,
                    guiding: guiding,
                    ready: ready,
                  )
                  case final headline?)
                Flexible(
                  child: Text(
                    headline,
                    key: const Key('guiding-assistant-headline'),
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(
                      color: _headlineColor(state, guiding: guiding),
                    ),
                  ),
                ),
              const Spacer(),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Guiding is held off while the guider watches the star drift, so it can '
            'measure your mount and seeing and suggest min-move, exposure and Dec '
            'backlash settings. Needs a selected star and a calibrated mount. The '
            'drift phase takes the chosen time; the backlash test that follows runs '
            'until the backlash is measured, which can be ten minutes on a mount '
            'with a lot of it.',
            style: text.bodySmall?.copyWith(color: AraColors.textSecondary),
          ),
          const SizedBox(height: 8),
          // What it needs is not known from an old reading. The reason has a
          // line of its own, which wraps: the title row cut it.
          if (old != null)
            Text(
              oldReadingText(context.l10n, old, EquipmentDeviceType.guider),
              key: const Key('guiding-assistant-old'),
              style: text.bodySmall?.copyWith(color: AraColors.textSecondary),
            )
          else
            _Requirements(
              looping: looping,
              starSelected: starSelected,
              calibrated: calibrated,
              lockX: live.lockX,
              lockY: live.lockY,
              onFindStar:
                  !live.connected ||
                      liveState.busy ||
                      guiding ||
                      status.isRunning
                  ? null
                  : () => unawaited(liveNotifier.findStar()),
            ),
          // The picture the tap needs: the dialog covers the guide camera
          // window, so the locked star is shown here and a tap picks another.
          if (!status.isRunning && liveState.frame != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SizedBox(
                height: 200,
                child: GuideCameraView(
                  frame: liveState.frame,
                  live: live,
                  old: old != null,
                  onTap: old == null && live.connected && !liveState.busy && !guiding
                      ? (x, y) => unawaited(liveNotifier.selectStar(x, y))
                      : null,
                ),
              ),
            ),
          const SizedBox(height: 12),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (status.isRunning) _Progress(status: status),
                  if (status.hasStats) _Figures(status: status),
                  if (status.backlashStatus != null ||
                      status.backlashResult != null)
                    _Backlash(status: status),
                  if (status.isDone && recs != null)
                    _Suggestions(
                      tipText: (tip) => guidingAssistantTipText(
                        context.l10n,
                        tip,
                        status: status,
                        alignArcmin: polarCheck,
                      ),
                      recs: recs,
                      accepted: _accept,
                      applied: applied,
                      enabled: !state.busy,
                      onToggle: (key, on) => setState(
                        () => on ? _accept.add(key) : _accept.remove(key),
                      ),
                    ),
                  if (status.isFailed)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        status.error == null
                            ? 'The measurement failed.'
                            : 'The measurement failed: ${status.error}',
                        key: const Key('guiding-assistant-failed'),
                        style: text.bodyMedium?.copyWith(
                          color: AraColors.accentError,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          // A Wrap, not a Row: at the dialog's width the duration, the
          // backlash tick, Start and Accept do not fit on one line.
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!status.isRunning) ...[
                DropdownButton<double>(
                  key: const Key('guiding-assistant-duration'),
                  value: _durationSec,
                  isDense: true,
                  items: [
                    for (final d in GuidingAssistantPanel.durations)
                      DropdownMenuItem(
                        value: d,
                        child: Text('${(d / 60).round()} min'),
                      ),
                  ],
                  onChanged: state.busy
                      ? null
                      : (v) => setState(() => _durationSec = v ?? 120),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AdaptiveCheckbox(
                      key: const Key('guiding-assistant-backlash'),
                      value: _measureBacklash,
                      visualDensity: VisualDensity.compact,
                      onChanged: state.busy
                          ? null
                          : (v) => setState(() => _measureBacklash = v ?? true),
                    ),
                    const Text('Measure Dec backlash'),
                  ],
                ),
                FilledButton.icon(
                  key: const Key('guiding-assistant-start'),
                  onPressed: !status.connected || state.busy || guiding || !ready
                      ? null
                      : () => unawaited(
                          notifier.start(
                            durationSec: _durationSec,
                            measureBacklash: _measureBacklash,
                          ),
                        ),
                  icon: const Icon(Icons.play_arrow, size: 16),
                  label: Text(
                    status.isDone || status.isFailed ? 'Run again' : 'Start',
                  ),
                ),
              ] else
                FilledButton.tonalIcon(
                  key: const Key('guiding-assistant-stop'),
                  onPressed: () => unawaited(notifier.stop()),
                  icon: const Icon(Icons.stop, size: 16),
                  label: const Text('Stop'),
                ),
              if (status.isDone && recs != null)
                FilledButton.icon(
                  key: const Key('guiding-assistant-apply'),
                  onPressed: state.busy || _accept.isEmpty
                      ? null
                      : () => unawaited(
                          notifier.apply(
                            // Keep the dialog's order, not the tick order.
                            [
                              for (final s in recs.suggestions)
                                if (_accept.contains(s.key)) s.key,
                            ],
                          ),
                        ),
                  icon: const Icon(Icons.check, size: 16),
                  label: const Text('Accept ticked'),
                ),
            ],
          ),
          if (error != null || liveError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error != null
                    ? _plainError(failureReason(context.l10n, error))
                    : guiderLiveFailure(context.l10n, liveState)!,
                key: const Key('guiding-assistant-error'),
                style: text.bodySmall?.copyWith(color: AraColors.accentError),
              ),
            ),
        ],
      ),
    );
  }

  /// The guider's "no star selected - start looping and select a star first
  /// (loop + find_star)" is its own jargon: say what to press instead.
  static String _plainError(String e) => e.contains('no star selected')
      ? 'No star is selected yet. Press Find star, then Start again.'
      : e;

  static String? _headline(
    GuidingAssistantState state, {
    required bool old,
    required bool guiding,
    required bool ready,
  }) {
    final s = state.status;
    if (!state.loaded) return 'Reading…';
    if (!s.connected) {
      return 'Not available — connect a guider that has the assistant.';
    }
    return switch (s.state) {
      _ when old && s.isRunning => null,
      'measuring' => 'Measuring drift…',
      'measuring_backlash' => 'Measuring Dec backlash…',
      'done' => 'Done — review the suggestions.',
      'failed' => 'Failed.',
      _ when old => null,
      _ when guiding =>
        'Stop guiding first — the star must drift freely while it measures.',
      _ when ready => 'Ready. Press Start.',
      _ => 'Not ready — see the checklist below.',
    };
  }

  static Color _headlineColor(
    GuidingAssistantState state, {
    required bool guiding,
  }) {
    final s = state.status;
    if (!s.connected) return AraColors.accentDisconnected;
    if (s.isRunning) return AraColors.accentInfo;
    if (guiding && !s.isDone && !s.isFailed) return AraColors.accentBusy;
    if (s.isDone) return AraColors.accentConnected;
    if (s.isFailed) return AraColors.accentError;
    return AraColors.textSecondary;
  }
}

/// The three things the measurement needs, live, and the one action that
/// gets a stopped guider to the first two.
class _Requirements extends StatelessWidget {
  final bool looping;
  final bool starSelected;
  final bool calibrated;
  final double? lockX;
  final double? lockY;
  final VoidCallback? onFindStar;
  const _Requirements({
    required this.looping,
    required this.starSelected,
    required this.calibrated,
    required this.lockX,
    required this.lockY,
    required this.onFindStar,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final missing = [
      if (!looping) 'looping',
      if (!starSelected) 'a selected star',
      if (!calibrated) 'calibration (it runs the first time you press Guide)',
    ];
    Widget item(String id, String label, bool ok) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          ok ? Icons.check_circle : Icons.radio_button_unchecked,
          key: Key('ga-req-$id-${ok ? 'ok' : 'missing'}'),
          size: 16,
          color: ok ? AraColors.accentConnected : AraColors.textSecondary,
        ),
        const SizedBox(width: 4),
        Text(label, style: text.bodySmall),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            item('looping', 'Looping', looping),
            item('star', 'Star selected', starSelected),
            item('calibrated', 'Calibrated', calibrated),
            if (starSelected && lockX != null && lockY != null)
              Text(
                '${lockX!.round()}, ${lockY!.round()}',
                key: const Key('ga-lock-position'),
                style: text.bodySmall?.copyWith(color: AraColors.textSecondary),
              ),
            OutlinedButton.icon(
              key: const Key('guiding-assistant-find-star'),
              onPressed: onFindStar,
              icon: const Icon(Icons.auto_awesome, size: 16),
              label: const Text('Find star'),
            ),
          ],
        ),
        if (missing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Start needs ${missing.join(', ')}.',
              key: const Key('guiding-assistant-missing'),
              style: text.bodySmall?.copyWith(color: AraColors.accentBusy),
            ),
          ),
      ],
    );
  }
}

class _Progress extends StatelessWidget {
  final GuidingAssistantStatus status;
  const _Progress({required this.status});

  @override
  Widget build(BuildContext context) {
    final p = status.progress;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LinearProgressIndicator(
            value: status.state == 'measuring_backlash' ? null : p,
          ),
          const SizedBox(height: 4),
          Text(
            status.state == 'measuring_backlash'
                ? 'Dec backlash: ${status.backlashStatus ?? 'stepping the mount…'}'
                : '${status.elapsedSec?.round() ?? 0} of ${status.durationSec?.round() ?? 0} s · ${status.samples ?? 0} samples',
            key: const Key('guiding-assistant-progress'),
            style: text.bodySmall?.copyWith(color: AraColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _Figures extends StatelessWidget {
  final GuidingAssistantStatus status;
  const _Figures({required this.status});

  String _pxArc(double? px, {int digits = 2}) {
    if (px == null) return '—';
    final arc = status.arcsec(px);
    final p = px.toStringAsFixed(digits);
    return arc == null ? '$p px' : '$p px (${arc.toStringAsFixed(digits)}″)';
  }

  /// A missing drift reads '—', not '—/min'.
  String _perMin(double? px) => px == null ? '—' : '${_pxArc(px)}/min';

  @override
  Widget build(BuildContext context) {
    final pa = status.polarAlignErrorArcmin;
    final rows = <(String, String)>[
      ('RA drift', _perMin(status.raDriftPxMin)),
      ('Dec drift', _perMin(status.decDriftPxMin)),
      ('RA RMS', _pxArc(status.raRmsPx)),
      ('Dec RMS', _pxArc(status.decRmsPx)),
      ('High-frequency RMS (seeing)', _pxArc(status.highFreqRmsPx)),
      ('RA peak-to-peak', _pxArc(status.raPeakPeakPx)),
      if (pa != null)
        (
          'Polar alignment error',
          '${status.polarAlignErrorIsLowerBound == true ? '≥ ' : ''}${pa.toStringAsFixed(1)}′',
        ),
      if (status.snr != null) ('Star SNR', status.snr!.toStringAsFixed(1)),
    ];
    return _Table(title: 'Measured', rows: rows, keyPrefix: 'ga-figure');
  }
}

class _Backlash extends StatelessWidget {
  final GuidingAssistantStatus status;
  const _Backlash({required this.status});

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String)>[
      if (status.backlashMs != null)
        (
          'Dec backlash',
          '${status.backlashMs!.round()} ms'
              '${status.backlashSigmaMs != null ? ' ± ${status.backlashSigmaMs!.round()}' : ''}'
              '${status.backlashPx != null ? ' (${status.backlashPx!.toStringAsFixed(1)} px)' : ''}',
        ),
      if (status.backlashResult != null)
        ('Result', status.backlashResult!)
      else if (status.backlashStatus != null)
        ('Status', status.backlashStatus!),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return _Table(title: 'Dec backlash', rows: rows, keyPrefix: 'ga-backlash');
  }
}

class _Suggestions extends StatelessWidget {
  final GuidingAssistantRecommendations recs;
  final Set<String> accepted;
  final List<String> applied;
  final bool enabled;
  final void Function(String key, bool on) onToggle;

  /// A tip in words, with the numbers of this run.
  final String Function(GuidingAssistantTip tip) tipText;
  const _Suggestions({
    required this.tipText,
    required this.recs,
    required this.accepted,
    required this.applied,
    required this.enabled,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Suggested', style: text.titleSmall),
          if (recs.suggestions.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Nothing to change — your settings already suit this run.',
                key: const Key('guiding-assistant-no-suggestions'),
                style: text.bodySmall?.copyWith(color: AraColors.textSecondary),
              ),
            ),
          for (final s in recs.suggestions)
            CheckboxListTile(
              key: Key('ga-suggest-${s.key}'),
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              value: accepted.contains(s.key),
              onChanged: enabled ? (v) => onToggle(s.key, v ?? false) : null,
              title: Text(s.label),
              subtitle: Text(
                applied.contains(s.key) ? '${s.value} · applied' : s.value,
                style: text.bodySmall?.copyWith(
                  color: applied.contains(s.key)
                      ? AraColors.accentConnected
                      : AraColors.textSecondary,
                ),
              ),
            ),
          if (recs.minMoveSeeingBased == true)
            Text(
              'Min-move is set from the seeing, so guiding ignores the twinkle and chases the drift.',
              style: text.bodySmall?.copyWith(color: AraColors.textSecondary),
            ),
          // What Ara cannot apply, in plain words; the guider's own line for the rest.
          for (final tip in recs.tips)
            _Note(
              key: Key('ga-tip-${tip.name}'),
              text: tipText(tip),
            ),
          for (final m in recs.messages)
            if (GuidingAssistantTip.fromMessageId(m.id) == null)
              _Note(text: m.text),
        ],
      ),
    );
  }
}

/// One line of advice under the suggestions.
class _Note extends StatelessWidget {
  final String text;
  const _Note({super.key, required this.text});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline, size: 14, color: AraColors.accentInfo),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    ),
  );
}

class _Table extends StatelessWidget {
  final String title;
  final List<(String, String)> rows;
  final String keyPrefix;
  const _Table({
    required this.title,
    required this.rows,
    required this.keyPrefix,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: text.titleSmall),
        const SizedBox(height: 4),
        for (var i = 0; i < rows.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    rows[i].$1,
                    style: text.bodySmall?.copyWith(
                      color: AraColors.textSecondary,
                    ),
                  ),
                ),
                Text(
                  rows[i].$2,
                  key: Key('$keyPrefix-$i'),
                  style: text.bodyMedium,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
