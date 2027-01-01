import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/focus/guide_focus_state.dart';
import '../../state/guider/guider_live_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/imaging/capture_progress_state.dart';
import '../../state/simple_preflight_state.dart';
import '../../state/simple_messages_state.dart';
import '../../state/settings/equipment_connection_state.dart' show EquipmentDeviceType;
import '../../widgets/equipment/old_reading_text.dart';
import '../../widgets/imaging/guide_camera_panel.dart' show GuideCameraView, GuideMarksPainter;
import 'companion_portrait_shell.dart' show simpleSideways;
import 'simple_focus_frame.dart';
import 'simple_preview_panel.dart';
import 'simple_screen.dart';

/// Preview: the camera's settings, its shutter, and "5 s · 100" on the chip.
class SimplePreviewScreen extends SimpleScreen {
  const SimplePreviewScreen();

  @override
  SimpleModeScreen get id => SimpleModeScreen.preview;

  @override
  SimpleStatusOrigin get origin => SimpleStatusOrigin.preview;

  @override
  Widget panel(SimpleScreenHost host) =>
      SimpleSettingsPopover(onGuiderPage: host.onGuiderPage);

  /// Sideways, which camera: a row of its own would take the height.
  @override
  Widget? phoneAbout(BuildContext context, WidgetRef ref) =>
      simpleSideways(context, ref) &&
          SimplePreviewCameraPick.inHeader(context)
      ? const SimplePreviewCameraPick()
      : null;

  @override
  Widget get shutter => const SimpleShutter();

  @override
  String? hint(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    if (!simplePreviewGuide(ref)) {
      return ref.watch(captureProgressProvider.select((c) => c.isCapturing))
          ? null
          : l10n.shellTapShutter;
    }
    final guider = ref.watch(guiderStatusProvider).value;
    if (guider != null && guider.liveViewWaits) return l10n.guideCameraLostLiveViewWaits;
    final loops =
        ref.watch(guideFocusProvider.select((g) => g.status.active)) ||
        simpleGuideLooping(guider);
    return loops ? l10n.guideFocusStarting : l10n.previewGuideEmpty;
  }

  @override
  String caption(BuildContext context, WidgetRef ref) =>
      simpleSettingsSummary(context, ref);

  /// On the guide camera, the guider's looping frames (#1875 slice 3), or a
  /// guide-camera focus loop's found running.
  @override
  Widget? frame(WidgetRef ref) {
    if (!simplePreviewGuide(ref)) return null;
    if (ref.watch(guideFocusProvider.select((l) => l.status.active))) {
      final bytes = ref.watch(guideFocusProvider.select((l) => l.frame));
      return bytes == null ? null : simpleScreenFrame(bytes);
    }
    return ref.watch(guiderLiveProvider.select((l) => l.frame == null))
        ? null
        : const SimpleGuideStarFrame(key: Key('simple-focus-frame'));
  }

  /// What a tap on the guide picture does, or why the picture is old.
  @override
  Widget? frameCaption(WidgetRef ref) {
    if (!simplePreviewGuide(ref) ||
        ref.watch(guideFocusProvider.select((l) => l.status.active))) {
      return null;
    }
    final live = ref.watch(guiderLiveProvider.select((l) => l.live));
    final old = ref.watch(guiderLiveOldProvider);
    return live.connected && live.hasFrameSize
        ? Builder(
            builder: (context) => SimpleFrameHint(
              key: const Key('simple-guide-star-hint'),
              last: old != null,
              old != null
                  ? oldReadingText(context.l10n, old, EquipmentDeviceType.guider)
                  : live.hasLock
                  ? context.l10n.previewStarPicked
                  : context.l10n.previewStarPick,
            ),
          )
        : null;
  }
}

/// The guide camera's picture with the guider's marks: a tap on a star picks
/// it to guide on, a tap on the one picked clears it. The full UI's guide
/// camera view, filling the screen.
class SimpleGuideStarFrame extends ConsumerWidget {
  const SimpleGuideStarFrame({super.key});

  /// Half the box around the picked star that clears it, in points: a finger's
  /// width on a small screen, where the guider's own box is too small to hit.
  static const _reach = 22.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(guiderLiveProvider);
    final live = s.live;
    final old = ref.watch(guiderLiveOldProvider) != null;
    return LayoutBuilder(
      builder: (context, box) => GuideCameraView(
        frame: s.frame,
        live: live,
        onTap: old || !live.connected || !SimpleStarTaps.of(context)
            ? null
            : (x, y) {
                final scale = GuideMarksPainter.scaleFor(
                  live.frameWidth!,
                  live.frameHeight!,
                  box.biggest,
                );
                final half = math.max(
                  (live.searchRegion ?? 15).toDouble(),
                  _reach / scale,
                );
                final picked =
                    live.hasLock &&
                    (x - live.lockX!).abs() <= half &&
                    (y - live.lockY!).abs() <= half;
                unawaited(_tap(context, ref, picked ? null : (x, y)));
              },
      ),
    );
  }

  /// Picks the star at [at]; null clears the one picked. A refusal says why.
  static Future<void> _tap(
    BuildContext context,
    WidgetRef ref,
    (double, double)? at,
  ) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.preview);
    final l10n = context.l10n;
    final container = ProviderScope.containerOf(context, listen: false);
    if (container.read(guiderLiveProvider).busy) return;
    final live = ref.read(guiderLiveProvider.notifier);
    await (at == null ? live.deselectStar() : live.selectStar(at.$1, at.$2));
    if (!context.mounted) return;
    if (guiderLiveFailure(l10n, container.read(guiderLiveProvider))
        case final why?) {
      notify(why, error: true, snackBarRed: false);
    }
  }
}
