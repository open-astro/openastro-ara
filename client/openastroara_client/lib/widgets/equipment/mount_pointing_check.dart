import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/mount_status.dart';
import '../../screens/simple/simple_mount_controls.dart'
    show
        SimplePointing,
        SimplePointingNotifier,
        SimplePointingPhase,
        simpleIntendedJ2000,
        simplePointingProvider,
        simplePointingTargetName,
        simpleSeparation;
import '../../state/equipment/camera_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/imaging/exposure_state.dart';
import '../../state/imaging/main_camera_state.dart';
import '../../state/polar_align/polar_align_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/settings/settings_nav.dart';
import '../../state/simple_mode_state.dart';
import '../../state/simple_run_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';
import '../status_indicator.dart' show StatusBlink;
import 'mount_home_question.dart';

/// The full UI's Pointing section on the mount's page (Simple Mode has the
/// same in its Mount window, over the same [simplePointingProvider]): a fresh
/// photo solved on the rig, how far off the mount is, and then Center or Sync.
/// Check and Sync move nothing; Center slews, on the user's tap.
class MountPointingCheck extends ConsumerStatefulWidget {
  const MountPointingCheck({super.key, required this.mount});

  final MountStatus mount;

  @override
  ConsumerState<MountPointingCheck> createState() => _MountPointingCheckState();
}

class _MountPointingCheckState extends ConsumerState<MountPointingCheck> {
  /// Read up front: ref is gone by dispose.
  late final SimplePointingNotifier _pointing;

  @override
  void initState() {
    super.initState();
    _pointing = ref.read(simplePointingProvider.notifier)..opened();
  }

  @override
  void dispose() {
    // After this frame: a provider can't change while the tree is finalized.
    Future.microtask(_pointing.closed);
    super.dispose();
  }

  Future<void> _sync() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      if (await _pointing.sync()) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.pointingSyncedPill)));
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('${l10n.pointingCouldntSync}: ${failureReason(l10n, e)}'),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final m = widget.mount;
    final p = ref.watch(simplePointingProvider);
    final camera =
        ref.watch(cameraStatusProvider).value?.isConnected ?? false;
    final polar = ref.watch(polarAlignLiveProvider).isActive;
    final guiding =
        ref.watch(guiderStatusProvider).value?.stopEndsPhase ?? false;
    final exposure = ref.watch(
      exposureControllerProvider.select((e) => e.exposure),
    );
    final why = !camera
        ? l10n.pointingNoCamera
        : polar
        ? l10n.padPolarRunning
        : ref.watch(rigCameraBusyProvider)
        ? l10n.shellMainCameraBusy
        : null;
    // Sync writes into the mount's model: only while nothing uses the mount,
    // and not before the rig has said that no plan runs.
    final idle =
        ref.watch(planOnRigProvider) == false &&
        !guiding &&
        !polar &&
        !m.isBusy &&
        !m.parked;
    final solved =
        p.phase == SimplePointingPhase.result && (p.result?.success ?? false);
    final ra = solved ? p.result?.solvedRaHours : null;
    final dec = solved ? p.result?.solvedDecDegrees : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Row(
          spacing: 12,
          children: [
            Tooltip(
              message: l10n.pointingCheckHint,
              child: OutlinedButton(
                key: const Key('mount-check'),
                onPressed: why != null || p.working
                    ? null
                    : () => _pointing.check(
                        exposureSeconds: exposure.inMilliseconds / 1000,
                      ),
                child: Text(l10n.pointingCheck),
              ),
            ),
            Expanded(
              child: Text(
                why ??
                    (ra != null && dec != null
                        ? '${l10n.pointingSolved}: '
                              '${formatRaHours(ra)} · ${formatDecDegrees(dec)}'
                        : l10n.pointingCheckHint),
                key: const Key('mount-check-line'),
                style: const TextStyle(color: AraColors.textSecondary),
              ),
            ),
          ],
        ),
        Semantics(
          liveRegion: !p.working,
          container: true,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: _answer(l10n, p, why: why, idle: idle),
          ),
        ),
      ],
    );
  }

  /// What the check or the centring found, with what can be done about it.
  List<Widget> _answer(
    AppLocalizations l10n,
    SimplePointing p, {
    required String? why,
    required bool idle,
  }) {
    const working = TextStyle(color: AraColors.accentConnected);
    switch (p.phase) {
      case SimplePointingPhase.idle:
        return const [];
      case SimplePointingPhase.solving:
        return [
          StatusBlink(
            on: true,
            child: Text(l10n.pointingSolving, style: working),
          ),
        ];
      case SimplePointingPhase.centring:
        return [
          StatusBlink(
            on: true,
            child: Text(l10n.pointingCentring, style: working),
          ),
          OutlinedButton(
            key: const Key('mount-centre-cancel'),
            onPressed: _pointing.cancelCentre,
            child: Text(l10n.deviceCancel),
          ),
        ];
      case SimplePointingPhase.error:
        return [
          Text(
            p.error ?? '',
            key: const Key('mount-pointing-error'),
            style: const TextStyle(color: AraColors.errorText),
          ),
          if (p.fix case (final panel, final label))
            TextButton(
              onPressed: () => openSettingsPanel(ref, panel),
              child: Text(label),
            ),
        ];
      case SimplePointingPhase.result:
        break;
    }
    final r = p.result;
    if (r == null) return const [];
    if (!r.success) {
      return [
        Text(
          [l10n.pointingCouldntSolve, ?r.note].join(' · '),
          style: const TextStyle(color: AraColors.accentWarning),
        ),
      ];
    }
    final off = r.solvedToIntendedArcmin;
    final target = simpleIntendedJ2000(r);
    final name = target == null
        ? null
        : simplePointingTargetName(
            ref.watch(simpleRunProvider.select((s) => s.targets)),
            target.raDeg,
            target.decDeg,
          );
    return [
      if (off != null)
        Text(
          name == null
              ? l10n.pointingFromLastGoto(simpleSeparation(l10n, off))
              : l10n.pointingFrom(simpleSeparation(l10n, off), name),
        ),
      if (off != null && off <= 1) Text(l10n.pointingOnTarget, style: working),
      if (off != null && off > 1 && target != null)
        OutlinedButton(
          key: const Key('mount-centre'),
          onPressed: why != null
              ? null
              // Item L — an unverified mount asks "Is the mount at Home?" here.
              : () => _pointing.centre(
                  target.raDeg,
                  target.decDeg,
                  askHome: mountHomeAsk(context, MountHomeAction.center),
                ),
          child: Text(l10n.pointingCentre),
        ),
      if (idle)
        OutlinedButton(
          key: const Key('mount-sync'),
          onPressed: p.synced ? null : _sync,
          child: Text(p.synced ? l10n.pointingSynced : l10n.pointingSync),
        ),
      if (r.solvedToMountArcmin case final m?)
        Text(
          l10n.pointingMountOff(simpleSeparation(l10n, m)),
          style: const TextStyle(color: AraColors.textSecondary),
        ),
      if (r.rotatorSyncedDegrees case final a?)
        Text(
          l10n.pointingRotatorSynced('${l10n.decimal(a, 1)}°'),
          style: const TextStyle(color: AraColors.textSecondary),
        ),
    ];
  }
}

/// Full: a check or a centring that ends badly after its page was closed says
/// so on whatever page shows. Simple Mode has a message pill for it.
class MountPointingListener extends ConsumerStatefulWidget {
  const MountPointingListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<MountPointingListener> createState() =>
      _MountPointingListenerState();
}

class _MountPointingListenerState extends ConsumerState<MountPointingListener> {
  @override
  void initState() {
    super.initState();
    // Manual: a listen in build stops while a page covers the app.
    ref.listenManual(simplePointingProvider, (was, now) {
      if (was == null || ref.read(simpleModeActiveProvider)) return;
      final failed = ref
          .read(simplePointingProvider.notifier)
          .failedUnseen(was, now);
      if (failed == null) return;
      final (title, detail) = failed;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(detail == null ? title : '$title: $detail'),
          backgroundColor: AraColors.accentError,
          duration: const Duration(seconds: 8),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
