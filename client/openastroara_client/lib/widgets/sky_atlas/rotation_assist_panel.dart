import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/rotation_assist.dart';
import '../../screens/simple/phone_sheet.dart' show PhoneFoot;
import '../../state/equipment/live_reading.dart' show OldReading;
import '../../state/rotation/rotation_assist_state.dart';
import '../../state/sky_atlas/plan_framing_state.dart';
import '../../state/sky_atlas/sky_atlas_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../help_icon.dart';
import 'rotation_overlay.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';
import '../adaptive_controls.dart';

/// What a waiting run wants the camera turned to (#2344): the target's name and
/// its angle in the plan, in degrees east of north.
typedef AskedAngle = ({String? name, double angleDeg});

/// The by-hand rotation readout, docked beside the planetarium on the Plan
/// screen. The planned angle is the framing dial's; the daemon plate-solves
/// the main camera against it — one frame at a time (**Single**: take a frame,
/// turn, take another) or continuously (**Loop**) — and the panel shows the
/// delta still to turn, advice relative to the last move, and the solved frame
/// with north and the planned framing drawn over it. Every solve also lands on
/// the sky as the amber scope box beside the planned (blue) framing box.
class RotationAssistPanel extends ConsumerStatefulWidget {
  static const double width = 360;

  const RotationAssistPanel({super.key, this.onClose})
    : asked = null,
      answer = null;

  /// The readout for a run that waits for the camera (#2344), on a page that
  /// scrolls it: measured against [asked], not the framing dial. [answer] is
  /// the button beside the capture one, in place of Done: the run checks the
  /// angle itself.
  const RotationAssistPanel.asked({
    super.key,
    required AskedAngle this.asked,
    required Widget this.answer,
  }) : onClose = null;

  final AskedAngle? asked;
  final Widget? answer;

  /// Simple Mode: the readout inside the plan sheet, as wide as the sheet and
  /// scrolling with it, what it reads first and its settings last. Close calls
  /// this, and a loop started here stops with the panel.
  final VoidCallback? onClose;

  @override
  ConsumerState<RotationAssistPanel> createState() =>
      _RotationAssistPanelState();
}

class _RotationAssistPanelState extends ConsumerState<RotationAssistPanel> {
  final _exposureCtrl = TextEditingController();
  String _mode = RotationAssistModes.loop;
  // null = the daemon's auto choice (the camera's largest, capped at 4).
  int? _binning;
  // Set once from the daemon's default so a user's own value is never clobbered
  // by a later status poll.
  bool _exposureSeeded = false;

  bool get _inSheet => widget.onClose != null || widget.asked != null;

  /// Text under 14 px: Simple Mode's smallest is its caption.
  double _small(double full) =>
      _inSheet ? math.max(AraFontSize.simpleCaption, full) : full;
  VisualDensity get _density =>
      _inSheet ? VisualDensity.standard : VisualDensity.compact;

  // Kept for dispose, where `ref` is gone.
  late RotationAssistNotifier _assist;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _assist.pageOpened();
    });
  }

  @override
  void dispose() {
    // What was started here stops here: in Simple Mode nothing else shows it.
    if (_inSheet) unawaited(_assist.stopOwnLoop());
    _exposureCtrl.dispose();
    super.dispose();
  }

  void _seedExposure(RotationAssistStatus status) {
    if (_exposureSeeded) return;
    if (status.defaultExposureSeconds <= 0 && status.exposureSeconds <= 0) {
      return;
    }
    _exposureSeeded = true;
    // A readout already running / just run: show its settings. Otherwise the
    // suggested loop exposure for the auto binning.
    final s = status.exposureSeconds > 0 && status.seq > 0
        ? status.exposureSeconds
        : status.defaultExposureSeconds > 0
        ? suggestedLoopExposure(
            status.defaultExposureSeconds,
            status.autoBinning,
          )
        : status.exposureSeconds;
    _exposureCtrl.text = _fmtSeconds(s);
    if (status.mode == RotationAssistModes.single) {
      _mode = RotationAssistModes.single;
    }
  }

  /// A binning choice re-suggests the exposure: b² more light per pixel.
  void _pickBinning(int? b, RotationAssistStatus status) {
    setState(() {
      _binning = b;
      final full = status.defaultExposureSeconds;
      if (full > 0) {
        _exposureCtrl.text = _fmtSeconds(
          suggestedLoopExposure(full, b ?? status.autoBinning),
        );
      }
    });
  }

  String _fmtSeconds(double s) =>
      context.l10n.decimal(s, s == s.roundToDouble() ? 0 : 2);

  /// The exposure field as seconds, or null when it is not a usable number
  /// (the daemon then falls back to the profile's plate-solve exposure).
  double? get _exposureSeconds {
    final v = context.l10n.readNumber(_exposureCtrl.text);
    if (v == null || v < 0.01 || v > 60) return null;
    return v;
  }

  Future<void> _start(double positionAngleDeg) => _assist.start(
    positionAngleDeg: positionAngleDeg,
    exposureSeconds: _exposureSeconds,
    mode: _mode,
    binning: _binning,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    _assist = ref.watch(rotationAssistProvider.notifier);
    final last = ref.watch(rotationAssistProvider);
    final live = switch (widget.asked) {
      final asked? => last.forAngle(asked.angleDeg),
      null => last,
    };
    final status = live.status;
    final now = ref.watch(rotationAssistOldProvider) == null;
    final framing = widget.asked == null ? ref.watch(planFramingProvider) : null;
    _seedExposure(status);
    final hasTarget = framing?.hasTarget ?? true;
    final angleDeg = framing?.rotationDeg ?? widget.asked!.angleDeg;
    final exposureOk = _exposureSeconds != null || _exposureCtrl.text.isEmpty;
    final canStart = now && hasTarget && !live.busy && !status.busy && exposureOk;
    final single = _mode == RotationAssistModes.single;
    // The readout measures against the angle the daemon was started with. Once
    // the dial moves away from it the readout is stale: Done would approve the
    // old angle, so it is disabled until a new start measures against the new one.
    final stale =
        hasTarget &&
        (status.latest != null || status.busy) &&
        !status.measures(angleDeg);
    // Done: something has solved toward this target. A running loop is fine —
    // the daemon stops it itself before the 1×1 check.
    final canConfirm =
        now &&
        status.latest != null &&
        !live.busy &&
        !status.confirming &&
        hasTarget &&
        !stale;
    // Simple Mode has one blue button, the next step: a frame first, then Done.
    // The theme makes it blue.
    final quiet = _inSheet ? PhoneFoot.quietColors : null;
    final captureStyle = canConfirm ? quiet : null;

    final buttons = Row(
      children: [
        Expanded(
          child: status.confirming
              ? FilledButton.tonalIcon(
                  key: const Key('rotation-assist-confirming'),
                  onPressed: null,
                  icon: const SizedBox(
                    width: 16,
                    height: 16,
                    child: AdaptiveProgressIndicator(
                      strokeWidth: 2,
                    ),
                  ),
                  label: Text(l10n.rotateChecking),
                )
              : single
              ? FilledButton.icon(
                  key: const Key('rotation-assist-take-frame'),
                  style: captureStyle,
                  onPressed: canStart
                      ? () =>
                            unawaited(_start(angleDeg))
                      : null,
                  icon: status.active
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: AdaptiveProgressIndicator(
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(
                          Icons.camera_alt_outlined,
                          size: 18,
                        ),
                  label: Text(
                    status.active
                        ? l10n.rotateExposing
                        : l10n.rotateTakeFrame,
                  ),
                )
              : status.active
              ? FilledButton.tonalIcon(
                  key: const Key('rotation-assist-stop'),
                  style: quiet,
                  onPressed: live.busy
                      ? null
                      : () => unawaited(_assist.stop()),
                  icon: const Icon(Icons.stop_rounded, size: 18),
                  label: Text(l10n.rotateStopLoop),
                )
              : FilledButton.icon(
                  key: const Key('rotation-assist-start'),
                  style: captureStyle,
                  onPressed: canStart
                      ? () =>
                            unawaited(_start(angleDeg))
                      : null,
                  icon: const Icon(Icons.loop, size: 18),
                  label: Text(l10n.rotateStartLoop),
                ),
        ),
        const SizedBox(width: AraSpace.s8),
        // Done: the approval comes from one 1×1 frame at the
        // full exposure, never from the quick binned loop.
        widget.answer ?? FilledButton.icon(
          key: const Key('rotation-assist-done'),
          style: _inSheet
              ? null
              : FilledButton.styleFrom(
                  backgroundColor: AraColors.accentConnected,
                ),
          onPressed: canConfirm
              ? () => unawaited(_assist.confirm())
              : null,
          icon: const Icon(Icons.task_alt, size: 18),
          label: Text(l10n.rotateDone),
        ),
      ],
    );
    final warnings = [
      if (!hasTarget)
        Padding(
          padding: const EdgeInsets.only(top: AraSpace.s8),
          child: Text(
            l10n.rotateNoFraming,
            style: const TextStyle(
              fontSize: 12,
              color: AraColors.textSecondary,
              height: 1.3,
            ),
          ),
        ),
      if (stale)
        Padding(
          padding: const EdgeInsets.only(top: AraSpace.s8),
          child: Text(
            l10n.rotateStale(
              status.targetPositionAngleDeg.toStringAsFixed(0),
              angleDeg.toStringAsFixed(0),
            ),
            key: const Key('rotation-assist-stale'),
            style: const TextStyle(
              fontSize: 12,
              color: AraColors.accentWarning,
              height: 1.3,
            ),
          ),
        ),
      if (!exposureOk)
        Padding(
          padding: const EdgeInsets.only(top: AraSpace.s8),
          child: Text(
            l10n.rotateExposureRange,
            style: const TextStyle(
              fontSize: 12,
              color: AraColors.accentError,
            ),
          ),
        ),
    ];
    if (_inSheet) {
      return Column(
        key: const Key('rotation-assist-panel'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s12,
        children: [
          // The page it is on has the title and the way back.
          if (widget.onClose != null) Row(
            children: [
              Expanded(
                child: Text(
                  l10n.rotateTitle,
                  style: const TextStyle(
                    fontSize: AraFontSize.simpleHeading,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                key: const Key('rotation-assist-close'),
                tooltip: l10n.rotateClose,
                icon: const Icon(Icons.close, size: 20),
                onPressed: widget.onClose,
              ),
            ],
          ),
          _targetBlock(framing, angleDeg),
          _readout(live),
          buttons,
          ...warnings,
          _captureControls(single, status),
        ],
      );
    }
    return Material(
      color: AraColors.bgPanel,
      child: SizedBox(
        width: RotationAssistPanel.width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context),
            Expanded(
              child: ListView(
                key: const Key('rotation-assist-panel'),
                padding: const EdgeInsets.fromLTRB(
                  AraSpace.s16,
                  AraSpace.s8,
                  AraSpace.s16,
                  AraSpace.s16,
                ),
                children: [
                  _targetBlock(framing, angleDeg),
                  const SizedBox(height: AraSpace.s12),
                  _captureControls(single, status),
                  const SizedBox(height: AraSpace.s12),
                  buttons,
                  ...warnings,
                  const SizedBox(height: AraSpace.s16),
                  _readout(live),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AraSpace.s16,
      AraSpace.s12,
      AraSpace.s8,
      0,
    ),
    child: Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  context.l10n.rotateTitle.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    letterSpacing: 1.1,
                    color: AraColors.textSecondary,
                  ),
                ),
              ),
              const HelpIcon(helpKey: 'session.rotate_by_hand'),
            ],
          ),
        ),
        IconButton(
          key: const Key('rotation-assist-close'),
          tooltip: context.l10n.rotateClose,
          icon: const Icon(Icons.close, size: 18),
          onPressed: () => ref
              .read(skyAtlasModeProvider.notifier)
              .set(SkyAtlasMode.catalogView),
        ),
      ],
    ),
  );

  Widget _targetBlock(PlanFraming? framing, double angleDeg) {
    final l10n = context.l10n;
    final hasTarget = framing?.hasTarget ?? true;
    final name = framing?.name ?? widget.asked!.name ?? '';
    return Container(
      padding: const EdgeInsets.all(AraSpace.s12),
      decoration: BoxDecoration(
        color: AraColors.bgPrimary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AraColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  !hasTarget
                      ? l10n.rotateNoFramingTitle
                      : name.isEmpty
                      ? l10n.rotateTargetFallback
                      : name,
                  key: const Key('rotation-assist-target'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AraColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  widget.asked != null
                      ? l10n.cameraTurnFromPlan
                      : hasTarget
                      ? l10n.rotateFromDial
                      : l10n.rotateFramingOff,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AraColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                hasTarget
                    ? '${angleDeg.toStringAsFixed(0)}°'
                    : '—',
                key: const Key('rotation-assist-planned-angle'),
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w300,
                  color: AraColors.textPrimary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                l10n.rotatePlannedAngle,
                style: TextStyle(
                  fontSize: _small(11),
                  color: AraColors.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _captureControls(bool single, RotationAssistStatus status) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Text(
            context.l10n.rotateExposure,
            style: const TextStyle(fontSize: 13, color: AraColors.textSecondary),
          ),
          const SizedBox(width: AraSpace.s8),
          SizedBox(
            width: 84,
            child: TextField(
              key: const Key('rotation-assist-exposure'),
              controller: _exposureCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                isDense: true,
                suffixText: 's',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
            ),
          ),
          const SizedBox(width: AraSpace.s8),
          Expanded(
            child: Text(
              context.l10n.rotatePerFrame,
              maxLines: _inSheet ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: _small(11.5),
                color: AraColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: AraSpace.s8),
      _binningRow(status),
      const SizedBox(height: AraSpace.s8),
      SegmentedButton<String>(
        key: const Key('rotation-assist-mode'),
        showSelectedIcon: false,
        style: ButtonStyle(
          visualDensity: _density,
          tapTargetSize: _inSheet
              ? MaterialTapTargetSize.padded
              : MaterialTapTargetSize.shrinkWrap,
        ),
        segments: [
          ButtonSegment(
            value: RotationAssistModes.loop,
            label: Text(context.l10n.rotateLoop),
            icon: const Icon(Icons.loop, size: 16),
          ),
          ButtonSegment(
            value: RotationAssistModes.single,
            label: Text(context.l10n.rotateSingle),
            icon: const Icon(Icons.camera, size: 16),
          ),
        ],
        selected: {_mode},
        onSelectionChanged: (sel) => setState(() => _mode = sel.first),
      ),
    ],
  );

  /// 1× / 2× / 4× for the readout frames (Single and Loop; Done is 1×1);
  /// choices above the camera's ceiling are greyed. "Auto" is the daemon's
  /// pick (the ceiling, capped at 4).
  Widget _binningRow(RotationAssistStatus status) {
    final max = status.maxBinning > 0 ? status.maxBinning : 4;
    final auto = status.autoBinning;
    Widget chip(int? b) {
      final allowed = b == null || b <= max;
      final selected = _binning == b;
      return ChoiceChip(
        key: Key('rotation-assist-bin-${b ?? 'auto'}'),
        label: Text(
          b == null
              ? context.l10n.rotateBinAuto('$auto')
              : '$b×$b', // l10n-ok
        ),
        selected: selected,
        onSelected: allowed ? (_) => _pickBinning(b, status) : null,
        visualDensity: _density,
        labelStyle: const TextStyle(fontSize: 12),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.rotateBinning,
          style: const TextStyle(fontSize: 13, color: AraColors.textSecondary),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [chip(null), chip(1), chip(2), chip(4)],
        ),
      ],
    );
  }

  Widget _readout(RotationAssistLive live) {
    final l10n = context.l10n;
    final status = live.status;
    final latest = status.latest;
    final hasSomething =
        latest != null ||
        status.busy ||
        status.state == RotationAssistStates.error ||
        live.error != null;
    if (!hasSomething) {
      return Text(
        widget.asked != null
            ? l10n.cameraTurnIntro
            : _inSheet
            ? l10n.rotateIntroSimple
            : l10n.rotateIntro,
        key: const Key('rotation-assist-intro'),
        style: const TextStyle(
          fontSize: 12.5,
          color: AraColors.textSecondary,
          height: 1.35,
        ),
      );
    }
    final hint = rotationHint(status, l10n);
    final delta = latest?.deltaDeg;
    final reading = ref.watch(rotationAssistOldProvider);
    final onTarget =
        reading == null &&
        (hint.advice == RotateAdvice.onTarget ||
            hint.advice == RotateAdvice.confirmed);
    // The rig does not answer, or its newest frames did not solve: the angle is
    // that of an earlier one.
    final old = reading != null || hint.advice == RotateAdvice.noSolve;
    final (icon, color) = switch (hint.advice) {
      RotateAdvice.confirming => (
        Icons.hourglass_top_rounded,
        AraColors.accentInfo,
      ),
      RotateAdvice.confirmed => (
        Icons.verified_outlined,
        AraColors.accentConnected,
      ),
      RotateAdvice.notConfirmed => (
        Icons.error_outline,
        AraColors.accentWarning,
      ),
      RotateAdvice.keepGoing => (
        Icons.arrow_forward_rounded,
        AraColors.accentConnected,
      ),
      RotateAdvice.goBack => (
        Icons.u_turn_left_rounded,
        AraColors.accentWarning,
      ),
      RotateAdvice.onTarget => (
        Icons.check_circle_outline,
        AraColors.accentConnected,
      ),
      RotateAdvice.noSolve => (
        Icons.visibility_off_outlined,
        AraColors.accentWarning,
      ),
      RotateAdvice.wait => (
        Icons.hourglass_empty_rounded,
        AraColors.textSecondary,
      ),
      RotateAdvice.makeAMove => (
        Icons.rotate_90_degrees_ccw_outlined,
        AraColors.accentInfo,
      ),
    };
    String deg(double? v, [int d = 1]) =>
        v == null ? '—' : '${l10n.decimal(v, d)}°';
    // Of an old reading the line in place of the advice says why.
    final error = switch (reading == null ? live.error : live.actionError) {
      final e? => failureReason(l10n, e),
      null => reading == null ? status.error : null,
    };
    final frame = status.confirmation?.seq == live.frameSeq
        ? l10n.rotateFrameCheck('${live.frameSeq}')
        : status.binning > 1
        ? '${live.frameSeq} (${status.binning}×${status.binning})'
        : '${live.frameSeq}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          delta == null ? '—' : '${delta >= 0 ? '+' : '−'}${deg(delta.abs())}',
          key: const Key('rotation-assist-delta'),
          style: TextStyle(
            fontSize: 40,
            fontWeight: FontWeight.w300,
            height: 1.05,
            color: onTarget
                ? AraColors.accentConnected
                : old
                ? AraColors.textSecondary
                : AraColors.textPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          l10n.rotateToGo(
            deg(status.targetPositionAngleDeg),
            deg(latest?.solvedPositionAngleDeg),
            deg(status.toleranceDeg),
          ),
          style: const TextStyle(fontSize: 12, color: AraColors.textSecondary),
        ),
        const SizedBox(height: AraSpace.s8),
        if (reading != null)
          Text(
            reading == OldReading.linkDown
                ? l10n.shellRigNotConnected
                : failureReason(l10n, live.readError!),
            key: const Key('rotation-assist-old'),
            style: const TextStyle(fontSize: 13, color: AraColors.textSecondary),
          )
        else ...[
          Row(
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 18, color: color),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          hint.title,
                          key: const Key('rotation-assist-advice'),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: color,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            hint.detail,
            style: const TextStyle(
              fontSize: 13,
              color: AraColors.textSecondary,
              height: 1.3,
            ),
          ),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              error,
              key: const Key('rotation-assist-error'),
              style: const TextStyle(
                fontSize: 12,
                color: AraColors.accentError,
              ),
            ),
          ),
        if (live.frame != null && latest != null) ...[
          const SizedBox(height: AraSpace.s12),
          RotationFrameView(
            key: const Key('rotation-assist-frame'),
            frame: live.frame!,
            frameWidth: latest.frameWidth,
            frameHeight: latest.frameHeight,
            solvedPositionAngleDeg: latest.solvedPositionAngleDeg,
            targetPositionAngleDeg: status.targetPositionAngleDeg,
            deltaDeg: latest.deltaDeg,
            flipped: latest.flipped,
            onTarget: onTarget,
            height: 220,
          ),
          // It says that the sky shows where the camera points right now.
          if (!old) ...[
            const SizedBox(height: 4),
            Text(
              onTarget
                  ? l10n.rotateFrameNoteMatch(frame)
                  : l10n.rotateFrameNoteOff(frame),
              style: TextStyle(
                fontSize: _small(11.5),
                color: AraColors.textSecondary,
                height: 1.3,
              ),
            ),
          ],
        ],
      ],
    );
  }
}
