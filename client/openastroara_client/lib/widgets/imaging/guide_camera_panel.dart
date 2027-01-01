import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/guider_live.dart';
import '../../state/guider/guider_live_state.dart';
import '../../state/guider/guiding_tune_state.dart';
import '../../state/imaging/main_camera_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../theme/ara_colors.dart';
import '../equipment/old_reading_text.dart';
import '../focus/bahtinov_focus_card.dart' show BahtinovFrameView;
import '../guider/paused_run_notice.dart';
import '../sequencer/sequencer_toolbar.dart' show promptAndResumeSequence;
import 'guide_calibration_panel.dart';
import 'guider_advanced_dialog.dart';
import 'guiding_assistant_dialog.dart';
import 'picture_badge.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';

/// #1364 (epic item 1) — the guide camera's own picture from Ara: what the
/// guider is looping on, the star it locked (cross + search box), the other
/// stars it found (rings; multi-star secondaries), the last guide frame's SNR
/// and mass. Tap a star to lock on it; Loop / Guide / Stop / Deselect are the
/// guider's own buttons. Opened from the Live tab's guiding strip.
Future<void> showGuideCameraDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const Dialog(
    insetPadding: EdgeInsets.all(24),
    child: SizedBox(width: 920, height: 640, child: GuideCameraPanel()),
  ),
);

Future<void> _toggleMultiStar(
  BuildContext context,
  WidgetRef ref,
  bool on,
) async {
  final api = ref.read(guiderAdvancedApiProvider);
  if (api == null) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l10n = context.l10n;
  try {
    await setMultiStar(api, on);
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(failureReason(l10n, e))));
  }
  await ref.read(guiderLiveProvider.notifier).refresh();
}

class GuideCameraPanel extends ConsumerWidget {
  const GuideCameraPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(guiderLiveProvider);
    final notifier = ref.read(guiderLiveProvider.notifier);
    final live = state.live;
    final old = ref.watch(guiderLiveOldProvider);
    final ready = live.connected && !state.busy && old == null;
    final text = Theme.of(context).textTheme;
    final multiStar = live.multiStarEnabled;
    // Calibration turns the mount: no start under a main-camera frame.
    final canGuide =
        ready &&
        (!live.isGuidingPhase || live.appState == 'LostLock');
    // #1871 — the guide camera is away and the live view starts again with it:
    // it is on, so Stop ends it.
    final waits = live.liveViewWaits;
    final guideWaits = canGuide && ref.watch(rigCameraTakingFramesProvider);
    // The Guiding step makes a calibration of its own and guides on it; the
    // rig refuses to clear it under the step.
    final stepRuns = ref.watch(
      guidingTuneProvider.select((s) => s.tune.isRunning),
    );
    // The guider takes the flag only with its equipment disconnected, which
    // would end a guide session: no toggle while one runs, nor while a
    // sequence does (the guider sits stopped between targets).
    final runActive =
        ref.watch(sequenceRunStateProvider).value?.state?.isActive ?? false;
    final onToggleMultiStar =
        multiStar == null || !ready || live.isGuidingPhase || runActive
        ? null
        : () => unawaited(_toggleMultiStar(context, ref, !multiStar));
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.track_changes,
                size: 18,
                color: AraColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Text('Guide camera', style: text.titleMedium),
              const SizedBox(width: 12),
              if (old == null)
                Flexible(
                  child: Text(
                    live.summary,
                    key: const Key('guide-camera-summary'),
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(color: _stateColor(live)),
                  ),
                ),
              const Spacer(),
              if (multiStar != null)
                Semantics(
                  button: true,
                  toggled: multiStar,
                  enabled: onToggleMultiStar != null,
                  label: 'Multi-star guiding',
                  onTap: onToggleMultiStar,
                  excludeSemantics: true,
                  child: Tooltip(
                    message: live.isGuidingPhase
                        ? 'Stop guiding to change multi-star.'
                        : runActive
                        ? 'A sequence is running: change multi-star when it ends.'
                        : multiStar
                        ? 'Multi-star: the guider tracks several stars (the rings are the secondaries). Tap for single star.'
                        : 'Single star. Tap for multi-star.',
                    child: ActionChip(
                      key: const Key('guide-camera-multistar'),
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        multiStar ? 'Multi-star' : 'Single star',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onPressed: onToggleMultiStar,
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              IconButton(
                key: const Key('guide-camera-assistant'),
                tooltip: 'Guiding Assistant…',
                icon: const Icon(Icons.insights, size: 18),
                onPressed: () => showGuidingAssistantDialog(context),
              ),
              IconButton(
                key: const Key('guide-camera-settings'),
                tooltip: 'Guider settings…',
                icon: const Icon(Icons.tune, size: 18),
                onPressed: () => showGuiderAdvancedDialog(context),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          PausedRunNotice(
            padding: const EdgeInsets.only(top: 8),
            onResume: () => promptAndResumeSequence(context, ref.read),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: GuideCameraView(
                    frame: state.frame,
                    live: live,
                    old: old != null,
                    onTap: ready
                        ? (x, y) => unawaited(notifier.selectStar(x, y))
                        : null,
                  ),
                ),
                const SizedBox(width: 12),
                // #1364 item 2 — the calibration beside the picture: the step
                // plot, the stored result and Ara's verdict. Of an old reading
                // none of it is known.
                SizedBox(
                  width: 260,
                  child: old != null
                      ? null
                      : GuideCalibrationPanel(
                        view: state.calibration,
                        clearWaits: stepRuns
                            ? context.l10n.refusalAnotherRoutineRunning(
                                'guiding_step',
                              )
                            : null,
                        onClear:
                            ready &&
                                !stepRuns &&
                                !state.calibration.isRunning
                            ? () => unawaited(notifier.clearCalibration())
                            : null,
                      ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // A line of its own, which wraps: beside the buttons a reason was cut.
          Text(
            switch (state.error) {
              _ when old != null => oldReadingText(
                context.l10n,
                old,
                EquipmentDeviceType.guider,
              ),
              final error? => failureReason(context.l10n, error),
              _ when waits => context.l10n.guideCameraLostLiveViewWaits,
              _ when guideWaits => context.l10n.shellMainCameraBusy,
              _ when !live.connected => 'Connect the guider first.',
              _ when live.hasFrame => 'Tap a star to guide on it.',
              _ when live.isLooping => context.l10n.guideFocusStarting,
              _ => 'Press Loop to see the guide camera.',
            },
            key: const Key('guide-camera-hint'),
            style: text.bodySmall?.copyWith(
              color: old == null && state.error != null
                  ? AraColors.accentError
                  : AraColors.textSecondary,
            ),
          ),
          // A Stop that failed must be read too.
          if (old != null && state.actionError != null)
            Text(
              failureReason(context.l10n, state.actionError!),
              style: text.bodySmall?.copyWith(color: AraColors.accentError),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton.tonalIcon(
                onPressed: !ready || live.isBusy || waits
                    ? null
                    : () => unawaited(notifier.loop()),
                icon: const Icon(Icons.loop, size: 16),
                label: const Text('Loop'),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                key: const Key('guide-camera-guide'),
                onPressed: !canGuide || guideWaits
                    ? null
                    : () => unawaited(notifier.guide()),
                icon: const Icon(Icons.play_arrow, size: 16),
                label: const Text('Guide'),
              ),
              const SizedBox(width: 8),
              // While guiding, Stop ends guiding — say so (2026-10-17: it
              // read "Stop" and quietly ended a run's guiding).
              FilledButton.tonalIcon(
                key: const Key('guide-camera-stop'),
                onPressed: !live.connected || state.busy || !(live.isBusy || waits)
                    ? null
                    : () => unawaited(notifier.stop()),
                icon: const Icon(Icons.stop, size: 16),
                label: Text(live.isGuidingPhase ? 'Stop guiding' : 'Stop'),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: !ready || !live.hasLock
                    ? null
                    : () => unawaited(notifier.deselectStar()),
                icon: const Icon(Icons.highlight_off, size: 16),
                label: const Text('Deselect star'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static Color _stateColor(GuiderLive live) {
    if (!live.connected) return AraColors.accentDisconnected;
    return switch (live.appState) {
      // DESIGN.md status rule: idle is healthy, a lost star a warning.
      'Guiding' || 'Stopped' => AraColors.accentConnected,
      'LostLock' => AraColors.accentBusy,
      'Calibrating' || 'Looping' || 'Selected' || 'Paused' => AraColors.accentInfo,
      _ => AraColors.textSecondary,
    };
  }
}

/// The picture with the guider's marks over it. The frame is drawn
/// BoxFit.contain; the marks are in guide-camera pixels and mapped through
/// the same letterbox arithmetic the Bahtinov view uses for taps.
///
/// A screen reader taps the middle of what it reads, so it reads neither the
/// picture nor the tap: either would pick a star nobody chose (#2465).
class GuideCameraView extends StatelessWidget {
  final Uint8List? frame;
  final GuiderLive live;

  /// [frame] is the last one, and no other comes now.
  final bool old;
  final void Function(double x, double y)? onTap;
  const GuideCameraView({
    super.key,
    required this.frame,
    required this.live,
    this.old = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final jpeg = frame;
    final small = Theme.of(context).textTheme.bodySmall;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        color: AraColors.frameBackdrop,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final box = constraints.biggest;
            return Stack(
              children: [
                Positioned.fill(
                  child: jpeg == null
                      ? Center(
                          child: Text(
                            live.connected
                                ? 'No guide frame yet'
                                : 'Guider not connected',
                            style: small?.copyWith(
                              color: AraColors.textSecondary,
                            ),
                          ),
                        )
                      : Image.memory(
                          jpeg,
                          excludeFromSemantics: onTap != null,
                          gaplessPlayback: true,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.medium,
                        ),
                ),
                if (jpeg != null && old)
                  const Positioned(
                    top: 8,
                    left: 8,
                    child: PictureBadge(live: false),
                  ),
                if (jpeg != null && live.hasFrameSize)
                  Positioned.fill(
                    child: CustomPaint(painter: GuideMarksPainter(live, box)),
                  ),
                if (jpeg != null && onTap != null && live.hasFrameSize)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTapUp: (d) {
                        final p = BahtinovFrameView.tapToFramePixel(
                          box: box,
                          tap: d.localPosition,
                          frameWidth: live.frameWidth!,
                          frameHeight: live.frameHeight!,
                        );
                        if (p != null) onTap!(p.x.toDouble(), p.y.toDouble());
                      },
                      child: const MouseRegion(
                        cursor: SystemMouseCursors.precise,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Lock cross + search box in amber, secondary stars as thin blue rings.
class GuideMarksPainter extends CustomPainter {
  final GuiderLive live;
  final Size box;
  GuideMarksPainter(this.live, this.box);

  /// Frame pixel → canvas point for a BoxFit.contain picture. Pure — tested.
  static Offset toCanvas(double x, double y, int frameWidth, int frameHeight, Size box) {
    final scale = scaleFor(frameWidth, frameHeight, box);
    final drawnW = frameWidth * scale;
    final drawnH = frameHeight * scale;
    return Offset((box.width - drawnW) / 2 + x * scale, (box.height - drawnH) / 2 + y * scale);
  }

  static double scaleFor(int frameWidth, int frameHeight, Size box) {
    final sx = box.width / frameWidth;
    final sy = box.height / frameHeight;
    return sx < sy ? sx : sy;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = live.frameWidth!;
    final h = live.frameHeight!;
    final scale = scaleFor(w, h, size);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = AraColors.accentInfo.withValues(alpha: 0.9);
    for (final s in live.stars) {
      if (live.hasLock &&
          (s.x - live.lockX!).abs() < 2 &&
          (s.y - live.lockY!).abs() < 2) {
        continue;
      }
      canvas.drawCircle(toCanvas(s.x, s.y, w, h, size), 7, ring);
    }
    if (live.hasLock) {
      final c = toCanvas(live.lockX!, live.lockY!, w, h, size);
      final amber = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = AraColors.accentBusy;
      final half = (live.searchRegion ?? 15) * scale;
      canvas.drawRect(
        Rect.fromCenter(center: c, width: 2 * half, height: 2 * half),
        amber,
      );
      const arm = 10.0;
      canvas.drawLine(
        c + const Offset(-arm - 4, 0),
        c + const Offset(-4, 0),
        amber,
      );
      canvas.drawLine(
        c + const Offset(4, 0),
        c + const Offset(arm + 4, 0),
        amber,
      );
      canvas.drawLine(
        c + const Offset(0, -arm - 4),
        c + const Offset(0, -4),
        amber,
      );
      canvas.drawLine(
        c + const Offset(0, 4),
        c + const Offset(0, arm + 4),
        amber,
      );
    }
  }

  @override
  bool shouldRepaint(GuideMarksPainter old) =>
      old.live != live || old.box != box;
}
