import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/mount_status.dart';
import '../../services/equipment_device_api.dart' show isRunInProgressRefusal;
import '../../services/mount_pose_reason.dart';
import '../../services/refusal.dart';
import '../../util/friendly_error.dart';
import '../../util/sky_tonight.dart' show altitudeDegAt, angularSeparationDeg;
import '../app_locale_state.dart';
import '../equipment/mount_home_ask_state.dart';
import '../equipment/mount_state.dart';
import '../polar_align/polar_align_state.dart';
import '../sequencer/sequence_list_state.dart' show planRunsOnRig;
import '../settings/site_settings_state.dart';
import '../simple_messages_state.dart';
import '../stop_state.dart';
import 'planetarium_selection_state.dart';
import 'tonight_sky_state.dart' show clockProvider;

/// Where Simple Mode's Go to on the sky's pick stands (ADR 0027, gap 8).
enum SkyGoToPhase {
  /// The card asks once: "Move the mount to M 42?".
  asking,

  /// The mount is on its way; the card shows how far it has to go.
  going,

  /// The rig or the app said no, and why.
  refused,
}

/// One Go to, of the object it was pressed on: [raHours] and [decDeg] are
/// JNOW, as the rig takes a GoTo; it puts them in the mount's frame (#2367).
/// [raJ2000Hours] and [decJ2000Deg] are the same place in J2000.
@immutable
class SkyGoTo {
  const SkyGoTo({
    required this.name,
    required this.raHours,
    required this.decDeg,
    required this.raJ2000Hours,
    required this.decJ2000Deg,
    required this.phase,
    this.planRuns = false,
    this.why,
  });

  SkyGoTo.of(PlanetariumSelection sel, SkyGoToPhase phase)
    : this(
        name: sel.name,
        raHours: sel.raHours,
        decDeg: sel.decDeg,
        raJ2000Hours: sel.raJ2000Hours,
        decJ2000Deg: sel.decJ2000Deg,
        phase: phase,
      );

  final String name;
  final double raHours;
  final double decDeg;
  final double raJ2000Hours;
  final double decJ2000Deg;
  final SkyGoToPhase phase;

  /// A plan runs on the rig: the question says it pauses, and the move is
  /// sent forced, as the full UI's "Slew anyway" sends it.
  final bool planRuns;

  /// Why it was refused, in the app's words or the rig's.
  final String? why;

  SkyGoTo to(SkyGoToPhase phase, {bool? planRuns, String? why}) => SkyGoTo(
    name: name,
    raHours: raHours,
    decDeg: decDeg,
    raJ2000Hours: raJ2000Hours,
    decJ2000Deg: decJ2000Deg,
    phase: phase,
    planRuns: planRuns ?? this.planRuns,
    why: why,
  );
}

/// How far the mount has to turn to [to], in degrees; null while its place is
/// not known. Counted in the mount's own frame: the two are a third of a degree
/// apart, more than [SkyGoToNotifier] allows for "it is there".
double? skyGoToDegrees(MountStatus? mount, SkyGoTo to) {
  final ra = mount?.rightAscensionHours, dec = mount?.declinationDegrees;
  if (ra == null || dec == null) return null;
  final (toRa, toDec) = mount?.mountEpoch == 'J2000'
      ? (to.raJ2000Hours, to.decJ2000Deg)
      : (to.raHours, to.decDeg);
  return angularSeparationDeg(ra * 15, dec, toRa * 15, toDec);
}

/// Why the mount cannot go to [sel] now, or null when it may: the full UI's
/// checks before a GoTo (the sky page's horizon check, the rig's refusals it
/// knows ahead). The rig still has the last word when the move is sent.
String? skyGoToRefusal(
  AppLocalizations l, {
  required PlanetariumSelection sel,
  required MountStatus? mount,
  required bool polarAligning,
  required SiteSettings? site,
  required DateTime utc,
}) {
  if (sel.neverRises) return l.skyGoToNeverRises(sel.name);
  final known =
      site != null && (site.latitudeDeg != 0 || site.longitudeDeg != 0);
  final alt = known
      ? altitudeDegAt(
          sel.raHours * 15,
          sel.decDeg,
          latitudeDeg: site.latitudeDeg,
          longitudeDeg: site.longitudeDeg,
          utc: utc,
        )
      : sel.altDeg;
  if (alt != null && alt <= 0) return l.skyGoToBelowHorizon(sel.name);
  if (mount == null || !mount.isConnected) return l.refusalMountNotConnected;
  if (polarAligning) return l.refusalPolarAlignMovingMount;
  // Item L — an unverified position is not refused here: the rig refuses the
  // GoTo, and the card asks "Is the mount at Home?" right there.
  return null;
}

/// [skyGoToRefusal] for the sky's pick now; null with nothing picked.
final skyGoToRefusalProvider = Provider<String?>((ref) {
  final sel = ref.watch(planetariumSelectionProvider);
  if (sel == null) return null;
  return skyGoToRefusal(
    l10nFor(ref.watch(appLocaleProvider)),
    sel: sel,
    mount: ref.watch(mountProvider).value,
    polarAligning: ref.watch(polarAlignLiveProvider.select((p) => p.isActive)),
    site: ref.watch(siteSettingsProvider).value,
    utc: ref.read(clockProvider)().toUtc(),
  );
});

/// Simple Mode's Go to: the full UI's GoTo of the sky's object card (its
/// "Slew anyway" while a plan runs) with the card's one question first. It
/// sends what the full UI sends: an unpark when the mount is parked, then
/// `slew`, forced only once the person said yes to the plan pausing. Nothing is
/// taken or saved.
class SkyGoToNotifier extends Notifier<SkyGoTo?> {
  Timer? _giveUp;
  bool _sawSlewing = false;

  /// A Stop is on its way, or one failed: a mount that stands is then no sign
  /// that it is there.
  bool _stopping = false;
  bool _stopFailed = false;

  /// How long the progress card waits for a mount that never says it arrived.
  static const longest = Duration(minutes: 3);

  @override
  SkyGoTo? build() {
    ref.onDispose(() => _giveUp?.cancel());
    // Another pick ends a question or a refusal; a move goes on, and Stop with it.
    ref.listen(planetariumSelectionProvider, (_, sel) {
      final now = state;
      if (now != null &&
          now.phase != SkyGoToPhase.going &&
          sel?.name != now.name) {
        state = null;
        // Its "Is the mount at Home?" too: a yes would send nothing.
        ref
            .read(mountHomeAskProvider.notifier)
            .cancel(only: MountHomeAction.goTo);
      }
    });
    ref.listen(mountProvider, (_, next) => _follow(next.value));
    return null;
  }

  AppLocalizations get _l => l10nFor(ref.read(appLocaleProvider));

  /// Go to pressed on the pick: refused at once with the reason, or asked.
  Future<void> ask() async {
    final sel = ref.read(planetariumSelectionProvider);
    if (sel == null || state?.phase == SkyGoToPhase.going) return;
    final to = SkyGoTo.of(sel, SkyGoToPhase.asking);
    final why = ref.read(skyGoToRefusalProvider);
    if (why != null) {
      state = to.to(SkyGoToPhase.refused, why: why);
      return;
    }
    final runs = await planRunsOnRig(ref.container);
    if (!ref.mounted ||
        ref.read(planetariumSelectionProvider)?.name != sel.name) {
      return;
    }
    state = to.to(SkyGoToPhase.asking, planRuns: runs);
  }

  /// Cancel: nothing moves.
  void cancel() {
    if (state?.phase != SkyGoToPhase.going) state = null;
  }

  /// Move the mount: what the person said yes to. [askHome] asks "Is the
  /// mount at Home?" when the rig refuses because the mount's position is
  /// unverified; after a yes the GoTo goes once more.
  Future<void> go({MountHomeAsk? askHome}) async {
    final asked = state;
    if (asked == null || asked.phase != SkyGoToPhase.asking) return;
    // The question may have waited: what was true then is asked again.
    final why = ref.read(skyGoToRefusalProvider);
    if (why != null) {
      state = asked.to(SkyGoToPhase.refused, why: why);
      return;
    }
    final going = asked.to(SkyGoToPhase.going);
    state = going;
    _sawSlewing = false;
    _stopping = _stopFailed = false;
    _giveUp?.cancel();
    _giveUp = Timer(longest, () {
      if (state?.phase == SkyGoToPhase.going) state = null;
    });
    final mount = ref.read(mountProvider.notifier);
    try {
      // A parked mount ignores a slew, so the full UI unparks first too.
      if (ref.read(mountProvider).value?.parked ?? false) {
        await mount.unpark();
        // Stopped meanwhile: the move is not sent.
        if (!ref.mounted || !identical(state, going)) return;
      }
      final sent = await mount.slewTo(
        asked.raHours,
        asked.decDeg,
        force: asked.planRuns,
      );
      if (!sent && identical(state, going)) {
        _end(asked.to(SkyGoToPhase.refused, why: _l.skyGoToBusy));
      }
    } catch (e) {
      if (!ref.mounted || !identical(state, going)) return;
      // A run the check did not see: the rig asks, so the card asks again.
      if (isRunInProgressRefusal(e) && !asked.planRuns) {
        _end(asked.to(SkyGoToPhase.asking, planRuns: true));
        return;
      }
      if (askHome != null && Refusal.mountPoseOf(e) != null) {
        // Back to its question while the person answers.
        _giveUp?.cancel();
        state = asked;
        final yes = await askHome(e);
        if (!ref.mounted || !identical(state, asked)) return;
        if (yes) return go();
        state = going;
      }
      _end(asked.to(SkyGoToPhase.refused, why: failureReason(_l, e)));
    }
  }

  /// The card's own Stop the mount: the mount stops, as with the big STOP. The
  /// card stays, with its Stop, until one works (#2500).
  Future<void> stop() async {
    // Another object: whatever go() still has under way ends here.
    final stopped = state?.to(SkyGoToPhase.going);
    state = stopped;
    _stopping = true;
    final worked = await ref.read(stopProvider.notifier).mount();
    if (!ref.mounted || !identical(state, stopped)) return;
    _stopping = false;
    if (worked) {
      _end(null);
    } else {
      _stopFailed = true;
    }
  }

  void _end(SkyGoTo? next) {
    _giveUp?.cancel();
    state = next;
  }

  // The mount said it is slewing and then that it stopped: it is there.
  void _follow(MountStatus? mount) {
    final now = state;
    if (now == null || now.phase != SkyGoToPhase.going || mount == null) return;
    if (mount.runtimeState == 'slewing') {
      _sawSlewing = true;
      return;
    }
    final left = skyGoToDegrees(mount, now);
    if (_stopping) return;
    final there = left != null && left < 0.25;
    if (_stopFailed && _sawSlewing && !there) return _end(null);
    if (_sawSlewing && !_stopFailed || there) {
      _end(null);
      ref
          .read(simpleMessagesProvider.notifier)
          .show(SimpleMessageKind.result, _l.skyGoToArrived(now.name));
    }
  }
}

final skyGoToProvider = NotifierProvider<SkyGoToNotifier, SkyGoTo?>(
  SkyGoToNotifier.new,
);
