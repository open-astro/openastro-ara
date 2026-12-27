import 'dart:async';

import '../status_indicator.dart' show StatusBlink;
import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/equipment/camera_state.dart';
import '../../state/imaging/exposure_activity_state.dart';
import '../../state/simple_plan_frame_state.dart' show lightFrameEndProvider;
import '../../theme/ara_colors.dart';
import '../adaptive_controls.dart';

/// The Live tab's exposure timer, in the right rail under Take One while the
/// camera is exposing — for every exposure the daemon runs (a sequence's
/// lights, a Smart Focus probe, a plate-solve capture), not only the ones
/// this client started; the tab hides it while its own Take One card is up. Counts elapsed / total with a bar, then switches
/// to "Downloading" once the shutter should have closed, and leaves the
/// screen when the daemon reports the pixels landed. Hidden when idle.
/// After a lost link nobody knows when the exposure began: a light frame then
/// goes by the camera's own progress, and one with none shows only its length.
class ExposureTimerBanner extends ConsumerStatefulWidget {
  const ExposureTimerBanner({super.key});

  @override
  ConsumerState<ExposureTimerBanner> createState() =>
      _ExposureTimerBannerState();
}

class _ExposureTimerBannerState extends ConsumerState<ExposureTimerBanner> {
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// Rebuild ~4×/s while an exposure is live so the clock counts smoothly;
  /// no timer at all while idle.
  void _syncTick(bool active) {
    if (active && _tick == null) {
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (mounted) setState(() {});
      });
    } else if (!active && _tick != null) {
      _tick!.cancel();
      _tick = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final activity = ref.watch(exposureActivityProvider);
    _syncTick(activity != null);
    if (activity == null) return const SizedBox.shrink();
    final now = clock.now();
    final l10n = context.l10n;
    final total = activity.exposure;
    final known = activity.kind == 'light'
        ? ref.watch(lightFrameEndProvider(total.inMilliseconds / 1000))
        : null;
    final end =
        known ?? (activity.replayed ? null : activity.startedAt.add(total));
    final left = end?.difference(now);
    final downloading = left == null
        ? ref.watch(cameraStatusProvider).value?.runtimeState == 'downloading'
        : left <= Duration.zero;
    final subject = activity.filterName == null
        ? activity.kindLabel(l10n)
        : '${activity.kindLabel(l10n)} · ${activity.filterName}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AraColors.bgPanel.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AraColors.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (downloading)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: AdaptiveProgressIndicator(strokeWidth: 2),
                )
              else
                const StatusBlink(
                  on: true,
                  child: Icon(Icons.camera, size: 16, color: AraColors.accentConnected),
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  downloading
                      ? l10n.exposureDownloading(subject)
                      : l10n.exposureExposing(subject),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                left == null
                    ? formatRemaining(l10n, total)
                    : formatExposureClock(
                        l10n,
                        left > total ? Duration.zero : total - left,
                        total,
                      ),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          // The question a user actually has mid-sub: how long is left.
          // Reads from the same clock as the bar; "Reading out" once the
          // shutter should have closed.
          if (downloading || left != null) Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              downloading
                  ? l10n.exposureReadingOut
                  : l10n.guideAssistantLeft(formatRemaining(l10n, left!)),
              style: const TextStyle(
                fontSize: 12,
                color: AraColors.textSecondary,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              // Indeterminate while the daemon reads the sensor out — the
              // download has no known length.
              value: downloading || left == null
                  ? null
                  : (1 - left.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0),
              minHeight: 5,
              backgroundColor: AraColors.bgPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

/// `elapsed / total` for the banner. Exposures of a minute or more read as
/// `m:ss / m:ss`; shorter ones as seconds with a decimal (`4.2 / 10 s`) so a
/// 3 s focus probe still visibly moves. Elapsed is clamped to the total — the
/// download phase keeps showing the full exposure, never `12 / 10 s`.
String formatExposureClock(AppLocalizations l10n, Duration elapsed, Duration total) {
  final e = elapsed > total ? total : elapsed;
  if (total.inSeconds >= 60) {
    return '${_mmss(e)} / ${_mmss(total)}';
  }
  final totalSec = total.inMilliseconds / 1000.0;
  final totalText = totalSec == totalSec.roundToDouble()
      ? l10n.decimal(totalSec, 0)
      : l10n.decimal(totalSec, 1);
  return '${l10n.decimal(e.inMilliseconds / 1000.0, 1)} / $totalText s';
}

/// Time left in the exposure: `m:ss` from a minute up, else seconds with a
/// decimal — the countdown a user watches during a sub.
String formatRemaining(AppLocalizations l10n, Duration remaining) {
  if (remaining.inSeconds >= 60) return _mmss(remaining);
  return '${l10n.decimal(remaining.inMilliseconds / 1000.0, 1)} s';
}

String _mmss(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}
