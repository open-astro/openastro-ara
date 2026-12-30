import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/guide_darks.dart';
import '../../screens/simple/phone_pick.dart' show PhonePick;
import '../../state/guider/guide_darks_state.dart';
import '../../state/guider/guider_state.dart' show guiderPollProvider, guiderStatusProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';

/// "0.5–4 s": a guide exposure range in seconds.
String guideDarksRange(AppLocalizations l10n, int minMs, int maxMs) {
  String s(int ms) {
    final v = ms / 1000;
    return v == v.roundToDouble() ? v.toStringAsFixed(0) : l10n.decimalSign('$v');
  }

  if (minMs == maxMs) return '${s(minMs)} s';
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

/// Why Ara asks for guide darks, in plain words.
String guideDarksMissing(AppLocalizations l10n, GuideDarks d) =>
    switch (d.missingReason) {
      'none' => l10n.darksReasonNone,
      'camera' => l10n.darksReasonCamera,
      'gain' => l10n.darksReasonGain,
      'temperature' => l10n.darksReasonTemperature,
      'binning' => l10n.darksReasonBinning,
      'exposure' => l10n.darksReasonExposure,
      'old' => l10n.darksReasonOld,
      'pending' => l10n.darksReasonPending,
      'unrecorded' => switch (d.loaded) {
        final has? => l10n.darksReasonUnrecordedRange(
          guideDarksRange(l10n, has.minExposureMs, has.maxExposureMs),
        ),
        null => l10n.darksReasonUnrecorded,
      },
      _ => l10n.darksMissingLine,
    };

/// How a build ended, in the app's language; the server's own words for a
/// reason this app does not know.
String? guideDarksMessage(AppLocalizations l10n, GuideDarks d) =>
    switch (d.messageReason) {
      'cover_not_closed' => l10n.darksMsgCoverNotClosed,
      'stars' => l10n.darksMsgStars,
      'light' => l10n.darksMsgLight,
      'no_copy' => l10n.darksMsgNoCopy,
      'darks_not_back' => l10n.darksMsgNotBack,
      'darks_may_be_gone' => l10n.darksMsgMayBeGone,
      'binning_not_restored' => l10n.darksMsgBinningNotRestored,
      'no_bin_two' => l10n.darksMsgNoBinTwo,
      'earlier_build' => l10n.darksMsgEarlierBuild,
      'finished_anyway' => l10n.darksMsgFinishedAnyway,
      'profile_changed' => l10n.darksMsgProfileChanged,
      'cover_not_opened' => l10n.darksMsgCoverNotOpened,
      _ => d.message,
    };

/// Why guide darks are asked for, on the Guiding step: the reason once it is
/// read.
String guideDarksMissingNow(AppLocalizations l10n, WidgetRef ref) {
  final s = ref.watch(guideDarksProvider);
  return s.loaded && s.darks.missing
      ? guideDarksMissing(l10n, s.darks)
      : l10n.darksMissingLine;
}

/// #2438 — asks to take the cap of the guide darks off, or whether it is still
/// on, until the guide camera sees light or the person says that it is off.
/// Nothing when Ara knows of no cap.
class GuideScopeCapNote extends ConsumerStatefulWidget {
  const GuideScopeCapNote({super.key});

  @override
  ConsumerState<GuideScopeCapNote> createState() => _GuideScopeCapNoteState();
}

class _GuideScopeCapNoteState extends ConsumerState<GuideScopeCapNote> {
  bool _busy = false;
  Object? _error;

  Future<void> _off() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    Object? error;
    try {
      await ref.read(guiderStatusProvider.notifier).capIsOff();
    } catch (e) {
      error = e;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final asks = ref.watch(
      guiderStatusProvider.select(
        (s) => switch (s.value) {
          final g? when g.asksIfCapIsOn => l10n.capStillOn,
          final g? when g.isConnected && g.guideScopeCap != null =>
            l10n.capTakeOff,
          _ => null,
        },
      ),
    );
    if (asks == null) return const SizedBox.shrink();
    // So that it goes by itself: the rig pushes nothing when it sees light.
    ref.watch(guiderPollProvider);
    final warn = AraText.body.copyWith(color: AraColors.accentWarning);
    return Column(
      key: const Key('guide-scope-cap'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AraSpace.s4,
      children: [
        Text(asks, style: warn),
        if (_error case final error?)
          Text(failureReason(l10n, error), style: warn),
        _GuideDarksFlowState._quiet(
          'guide-scope-cap-off',
          l10n.capIsOff,
          _busy ? null : _off,
        ),
      ],
    );
  }
}

/// One plain line saying what guide darks exist, for the guider settings and
/// tools in both looks; with [offerBuild], a button opens the build, also when
/// the darks are all there.
class GuideDarksLine extends ConsumerWidget {
  final bool offerBuild;
  const GuideDarksLine({super.key, this.offerBuild = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final s = ref.watch(guideDarksProvider);
    if (!s.loaded || s.unsupported) return const SizedBox.shrink();
    final d = s.darks;
    // "None yet" says it all; of others it says what is wrong with them.
    final why = d.missing && !(d.sets.isEmpty && d.missingReason == 'none')
        ? d.missingReason
        : null;
    final text = Text(
      why == null
          ? guideDarksSummary(l10n, d)
          : [
              if (d.sets.isNotEmpty) guideDarksSummary(l10n, d),
              guideDarksMissing(l10n, d),
            ].join('\n'),
      key: const Key('guide-darks-line'),
      style: AraText.caption.copyWith(
        color: d.missing ? AraColors.accentWarning : AraColors.textSecondary,
      ),
    );
    if (!offerBuild) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [text, const GuideScopeCapNote()],
      );
    }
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
          child: Text(d.missing || d.sets.isEmpty ? l10n.darksBuild : l10n.darksBuildAgain),
        ),
        const GuideScopeCapNote(),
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

/// The guide dark build, in both looks: what it takes and how long that takes
/// (Change opens the choice), the cap (or Ara's own cover), the light check,
/// progress with the time left and Stop, and Later, which skips it without
/// blocking anything.
class GuideDarksFlow extends ConsumerStatefulWidget {
  /// Later / Close. Null: no such button (the host has its own).
  final VoidCallback? onLater;
  const GuideDarksFlow({super.key, this.onLater});

  static const minTap = Size(64, 44);

  @override
  ConsumerState<GuideDarksFlow> createState() => _GuideDarksFlowState();
}

class _GuideDarksFlowState extends ConsumerState<GuideDarksFlow> {
  /// What the person chose; null is what Ara guides with.
  GuideDarksChoice? _choice;
  bool _choosing = false;

  /// Build again, after one that is done.
  bool _again = false;

  @override
  void initState() {
    super.initState();
    // Another page or app may have built or stopped since the last look.
    Future<void>.microtask(() {
      if (mounted) ref.read(guideDarksProvider.notifier).open();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // A build that is done: the next one starts at what Ara guides with.
    ref.listen(guideDarksProvider.select((s) => s.darks.state), (was, now) {
      if (now != was && const {'done', 'stopped', 'failed'}.contains(now)) {
        // Whether the cap is on the guide scope now (#2438).
        unawaited(ref.read(guiderStatusProvider.notifier).refresh());
      }
      if (now == was || now != 'done') return;
      setState(() {
        _choice = null;
        _choosing = false;
        _again = false;
      });
    });
    final s = ref.watch(guideDarksProvider);
    final d = s.darks;
    final notifier = ref.read(guideDarksProvider.notifier);
    final caption = AraText.caption.copyWith(color: AraColors.textSecondary);
    final warn = AraText.caption.copyWith(color: AraColors.accentWarning);
    final children = <Widget>[];
    final buttons = <Widget>[];
    final done = d.state == 'done' && !d.missing;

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
          style: FilledButton.styleFrom(minimumSize: GuideDarksFlow.minTap),
          onPressed: s.busy ? null : notifier.continueBuild,
          child: Text(l10n.darksContinue),
        ),
      );
      // Nothing runs yet: not a red Stop.
      buttons.add(
        _quiet('guide-darks-stop', l10n.darksStop, s.busy ? null : notifier.stop),
      );
    } else if (d.isRunning) {
      final (:fraction, :leftSec) = _progress(d);
      children.add(
        Text(_doing(l10n, d, s.stopping), key: const Key('guide-darks-progress')),
      );
      children.add(
        LinearProgressIndicator(
          value: fraction,
          backgroundColor: AraColors.bgPanel,
        ),
      );
      if (s.stopping == null) {
        children.add(
          Text(
            l10n.darksTimeLeft(guideDarksTime(l10n, leftSec)),
            style: caption,
          ),
        );
      }
      buttons.add(
        FilledButton(
          key: const Key('guide-darks-stop'),
          style: FilledButton.styleFrom(
            minimumSize: GuideDarksFlow.minTap,
            backgroundColor: AraColors.emergencyStop,
            foregroundColor: AraColors.onEmergencyStop,
          ),
          onPressed: s.busy || s.stopping != null ? null : notifier.stop,
          child: Text(l10n.darksStop),
        ),
      );
    } else {
      final ended = guideDarksMessage(l10n, d);
      if (done) {
        children.add(Text(l10n.darksDone, style: AraText.body));
        if (d.sets.isNotEmpty) {
          children.add(
            Text(
              guideDarksSummary(l10n, d),
              key: const Key('guide-darks-built'),
              style: caption,
            ),
          );
        }
      } else if (d.state == 'stopped') {
        children.add(Text(l10n.darksStopped, style: caption));
      }
      if (ended != null && d.state != 'idle') {
        children.add(
          Text(ended, key: const Key('guide-darks-failed'), style: warn),
        );
      }
      if (d.state != 'idle' && !_again) children.add(const GuideScopeCapNote());
      if (done && !_again) {
        buttons.add(
          _quiet(
            'guide-darks-again',
            l10n.darksBuildAgain,
            s.busy ? null : () => setState(() => _again = true),
          ),
        );
      } else {
        if (d.missing && d.missingReason != null) {
          children.add(
            Text(
              guideDarksMissing(l10n, d),
              key: const Key('guide-darks-why'),
              style: d.missingReason == 'none' ? caption : warn, // l10n-ok
            ),
          );
        }
        children.addAll(_whatIsBuilt(l10n, d, caption));
        children.add(
          Text(
            d.cover == 'device' // l10n-ok
                ? l10n.darksCoverAuto
                : l10n.darksCapNote,
            style: caption,
          ),
        );
        buttons.add(
          FilledButton(
            key: const Key('guide-darks-build'),
            style: FilledButton.styleFrom(minimumSize: GuideDarksFlow.minTap),
            onPressed: s.busy ? null : () => notifier.startBuild(_choice),
            child: Text(
              d.state == 'failed' // l10n-ok
                  ? l10n.darksTryAgain
                  : l10n.darksBuild,
            ),
          ),
        );
      }
    }
    if (widget.onLater != null) {
      buttons.add(
        _quiet(
          'guide-darks-later',
          (done && !_again) || d.isRunning ? l10n.darksClose : l10n.darksLater,
          widget.onLater,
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

  /// One main button is blue; these are grey.
  static Widget _quiet(String key, String label, VoidCallback? onPressed) =>
      OutlinedButton(
        key: Key(key),
        style: OutlinedButton.styleFrom(
          minimumSize: GuideDarksFlow.minTap,
          backgroundColor: AraColors.bgInput,
          foregroundColor: AraColors.textPrimary,
          side: const BorderSide(color: AraColors.border),
        ),
        onPressed: onPressed,
        child: Text(label, textAlign: TextAlign.center),
      );

  /// What a running build does now.
  static String _doing(AppLocalizations l10n, GuideDarks d, String? stopping) {
    if (stopping == 'after_frame_set') return l10n.darksStoppingAfterSet;
    if (stopping != null) return l10n.darksStopping;
    final p = d.progress;
    return switch (d.state) {
      'closing_cover' => l10n.darksClosingCover,
      'checking' => l10n.darksChecking,
      'opening_cover' => l10n.darksOpeningCover,
      _ when p != null && p.exposureMs > 0 => l10n.darksProgress(
        _bin(p.binning),
        _seconds(l10n, p.exposureMs),
        p.exposureIndex,
        p.exposureCount,
      ),
      _ => l10n.darksBuilding(
        d.step <= 1 && d.steps <= 1
            ? _binnings(l10n, d.binnings)
            : '${d.step}/${d.steps}',
      ),
    };
  }

  /// The bar and the time left: from the frames, or from the clock on a server
  /// that does not say which frame it takes.
  static ({double? fraction, int leftSec}) _progress(GuideDarks d) {
    if (d.work case final work?) {
      return (fraction: work.fraction, leftSec: work.leftSec);
    }
    final started = d.startedAt;
    final elapsed = started == null
        ? 0
        : DateTime.now().difference(started).inSeconds;
    final left = d.estimateSec - elapsed;
    return (
      fraction: d.estimateSec <= 0
          ? null
          : (elapsed / d.estimateSec).clamp(0.0, 0.99),
      leftSec: left < 0 ? 0 : left,
    );
  }

  /// The quiet line that says what a build takes, with Change; open, the
  /// choices under it.
  List<Widget> _whatIsBuilt(
    AppLocalizations l10n,
    GuideDarks d,
    TextStyle caption,
  ) {
    final choices = d.choices;
    final choice =
        _choice ??
        GuideDarksChoice(d.exposureMinMs, d.exposureMaxMs, d.binnings);
    final line = Text(
      l10n.darksIntro(
        _binnings(l10n, choice.binnings),
        guideDarksRange(l10n, choice.minMs, choice.maxMs),
        guideDarksTime(
          l10n,
          _choice == null || choices == null
              ? d.estimateSec
              : choices.seconds(choice),
        ),
      ),
      key: const Key('guide-darks-what'),
      style: caption,
    );
    if (choices == null) return [line];
    final narrower =
        choice.minMs > d.exposureMinMs ||
        choice.maxMs < d.exposureMaxMs ||
        (!choices.oneBinning &&
            d.binnings.any((b) => !choice.binnings.contains(b)));
    return [
      line,
      if (!_choosing)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _quiet(
            'guide-darks-change',
            l10n.darksChange,
            () => setState(() => _choosing = true),
          ),
        )
      else ...[
        _exposures(l10n, choices, choice, caption),
        if (choices.binnings.length > 1) ...[
          Text(l10n.darksBinning, style: caption),
          PhonePick<String>(
            keyPrefix: 'guide-darks-binning',
            group: l10n.darksBinning,
            fill: true,
            selected: choice.binnings.join('-'),
            options: [
              for (final b in choices.binnings) ('$b', _bin(b), '$b'),
              if (!choices.oneBinning)
                (
                  choices.binnings.join('-'),
                  choices.binnings.length == 2
                      ? l10n.darksBothBinnings
                      : choices.binnings.map(_bin).join(', '),
                  'all',
                ),
            ],
            onPick: (v) => _choose(
              choice.minMs,
              choice.maxMs,
              [for (final b in v.split('-')) int.parse(b)],
            ),
          ),
        ],
        if (choices.oneBinning && choices.binnings.length > 1)
          Text(
            l10n.darksOneBinningNote,
            key: const Key('guide-darks-one-binning'),
            style: caption,
          ),
      ],
      if (narrower)
        Text(
          l10n.darksNarrowNote,
          key: const Key('guide-darks-narrow'),
          style: caption,
        ),
    ];
  }

  void _choose(int minMs, int maxMs, List<int> binnings) =>
      setState(() => _choice = GuideDarksChoice(minMs, maxMs, binnings));

  Widget _exposures(
    AppLocalizations l10n,
    GuideDarksChoices choices,
    GuideDarksChoice choice,
    TextStyle caption,
  ) {
    // The profile's own guide exposure may lie between two of the guider's.
    final values = {
      ...choices.exposuresMs,
      choice.minMs,
      choice.maxMs,
    }.toList()..sort();
    Widget pick(String key, String label, int value, ValueChanged<int> onPick) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: caption),
            MergeSemantics(
              child: Semantics(
                label: label,
                child: DropdownButton<int>(
                  key: Key(key),
                  isExpanded: true,
                  value: value,
                  onChanged: (v) {
                    if (v != null && v != value) onPick(v);
                  },
                  items: [
                    for (final ms in values)
                      DropdownMenuItem(
                        value: ms,
                        child: Text(_seconds(l10n, ms)),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
    // The other end follows one that is picked past it.
    final shortest = pick(
      'guide-darks-shortest',
      l10n.darksShortest,
      choice.minMs,
      (ms) => _choose(
        ms,
        ms > choice.maxMs ? ms : choice.maxMs,
        choice.binnings,
      ),
    );
    final longest = pick(
      'guide-darks-longest',
      l10n.darksLongest,
      choice.maxMs,
      (ms) => _choose(
        ms < choice.minMs ? ms : choice.minMs,
        ms,
        choice.binnings,
      ),
    );
    // Large text needs the width.
    return MediaQuery.textScalerOf(context).scale(1) > 1.3
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [shortest, longest],
          )
        : Row(
            spacing: AraSpace.s16,
            children: [
              Expanded(child: shortest),
              Expanded(child: longest),
            ],
          );
  }

  static String _bin(int b) => '$b×$b';

  static String _binnings(AppLocalizations l10n, List<int> binnings) =>
      binnings.length == 1
      ? _bin(binnings.first)
      : binnings.length == 2
      ? l10n.darksTwoBinnings(_bin(binnings.first), _bin(binnings.last))
      : binnings.map(_bin).join(', ');

  static String _seconds(AppLocalizations l10n, int ms) =>
      '${ms % 1000 == 0 ? ms ~/ 1000 : l10n.decimalSign('${ms / 1000}')} s';
}
