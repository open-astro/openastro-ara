import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/refusal.dart';
import '../alarm/local_emergency_stop_state.dart';
import '../saved_server_state.dart';
import '../sequencer/sequence_list_state.dart' show planRunsOnRig;
import '../simple_mode_state.dart';
import '../stop_state.dart';
import 'mount_home_state.dart';
import 'mount_state.dart';
import 'pose_solve_check_state.dart';

/// What the person asked for when the rig said the mount's position is
/// unverified: the "Carry on with …" button names it.
enum MountHomeAction {
  polarAlign,
  repeatTest,
  guiding,
  goTo,
  park,
  home,
  center,
  plan,
}

/// What of the question did not work.
enum MountHomeTry { yes, sendHome, stop }

/// A failure to show. No [error]: nothing was sent, as another command of the
/// mount was on its way or, for a stop, no rig was connected.
typedef MountHomeFailure = ({MountHomeTry tried, Object? error});

/// The open question "Is the mount at Home?" and how far it is.
class MountHomeAsked {
  const MountHomeAsked({
    required this.id,
    required this.refusal,
    required this.action,
    this.busy = false,
    this.sentHome = false,
    this.stopping = false,
    this.photoAsked = false,
    this.planAsked = false,
    this.failure,
  });

  /// One question from the next: a late answer to an old one counts no more.
  final int id;
  final Refusal refusal;
  final MountHomeAction action;

  /// An answer is on its way to the rig.
  final bool busy;

  /// Send it Home was pressed here. When that Home trusts the position, the
  /// refused action goes by itself; any stop takes that back.
  final bool sentHome;

  /// A stop was sent and the mount still moves.
  final bool stopping;
  final bool photoAsked;

  /// A plan is on the rig: Send it Home asks first (ADR 0013).
  final bool planAsked;
  final MountHomeFailure? failure;

  /// [failure] goes with every change that does not name it.
  MountHomeAsked _with({
    bool? busy,
    bool? sentHome,
    bool? stopping,
    bool? photoAsked,
    bool? planAsked,
    MountHomeFailure? failure,
  }) => MountHomeAsked(
    id: id,
    refusal: refusal,
    action: action,
    busy: busy ?? this.busy,
    sentHome: sentHome ?? this.sentHome,
    stopping: stopping ?? this.stopping,
    photoAsked: photoAsked ?? this.photoAsked,
    planAsked: planAsked ?? this.planAsked,
    failure: failure,
  );
}

/// Item L — the one open question "Is the mount at Home?", for both looks
/// (ADR 0013). It outlives the panel that shows it, so a turned phone or a
/// closed panel loses no answer. Null while nothing is asked.
class MountHomeAskNotifier extends Notifier<MountHomeAsked?> {
  var _next = 0;
  Completer<bool>? _answer;
  var _watched = <ProviderSubscription<Object?>>[];

  @override
  MountHomeAsked? build() => null;

  /// Asks about [refusal]. True: the refused action may go again. A question
  /// that was open is over, unanswered.
  Future<bool> ask(Refusal refusal, MountHomeAction action) {
    _end(false);
    final answer = _answer = Completer<bool>();
    state = MountHomeAsked(id: _next++, refusal: refusal, action: action);
    _watched = [
      ref.listen(mountProvider.select((s) => s.value?.positionUnverified), (
        was,
        unverified,
      ) {
        // A Home the rig itself trusts (only the stop was in doubt, or a real
        // home-sensor search) lets the refused action go: the person pressed
        // both. Not after a stop.
        if ((state?.sentHome ?? false) &&
            was == true &&
            unverified == false &&
            (ref.read(mountProvider).value?.atHome ?? false)) {
          _end(true);
        }
      }),
      ref.listen(
        mountProvider.select((s) => s.value?.isBusy),
        (_, _) => _rested(),
      ),
      ref.listen(mountHomeProvider, (_, _) => _rested()),
      // Every stop that this device sends the mount, whichever control did.
      ref.listen(mountStopsSentProvider, (_, _) => _stopped()),
      ref.listen<bool>(emergencyStopInFlightProvider, (_, sent) {
        if (sent) _stopped();
      }),
      // The other look asks its own way, and another rig refused nothing.
      ref.listen(simpleModeActiveProvider, (_, _) => cancel()),
      ref.listen(activeServerProvider, (_, _) => cancel()),
    ];
    return answer.future;
  }

  /// Closes the question and moves or stops nothing. [only]: when it is about
  /// that action.
  void cancel({MountHomeAction? only}) {
    if (only == null || state?.action == only) _end(false);
  }

  /// The rig trusts the position, or the person tries again: go.
  void carryOn() => _end(true);

  void _end(bool go) {
    for (final w in _watched) {
      w.close();
    }
    _watched = [];
    final answer = _answer;
    _answer = null;
    if (ref.mounted) state = null;
    if (answer != null && !answer.isCompleted) answer.complete(go);
  }

  void _set(int id, MountHomeAsked Function(MountHomeAsked asked) change) {
    if (!ref.mounted) return;
    if (state case final asked? when asked.id == id) state = change(asked);
  }

  void _stopped() {
    if (state case final asked?) {
      _set(asked.id, (a) => a._with(sentHome: false, stopping: _moves));
    }
  }

  void _rested() {
    if (state case final asked? when asked.stopping && !_moves) {
      _set(asked.id, (a) => a._with(stopping: false, failure: a.failure));
    }
  }

  bool get _moves =>
      ref.read(mountHomeProvider) ||
      (ref.read(mountProvider).value?.isBusy ?? false);

  /// Yes: the person says that the mount is at Home.
  Future<void> yes() async {
    final id = state?.id;
    if (id == null) return;
    _set(id, (a) => a._with(busy: true));
    try {
      final took = await ref.read(mountProvider.notifier).confirmHome();
      if (!ref.mounted || state?.id != id) return;
      if (took) return _end(true);
      _failed(id, MountHomeTry.yes, null);
    } catch (e) {
      _failed(id, MountHomeTry.yes, e);
    }
  }

  void _failed(int id, MountHomeTry tried, Object? error) => _set(
    id,
    (a) => a._with(
      busy: false,
      sentHome: false,
      stopping: false,
      failure: (tried: tried, error: error),
    ),
  );

  /// Send it Home pressed where the question has to ask about a running plan
  /// itself (Simple Mode): it asks, or sends.
  Future<void> askSendHome() async {
    final id = state?.id;
    if (id == null) return;
    _set(id, (a) => a._with(busy: true));
    final runs = await planRunsOnRig(ref.container);
    if (!ref.mounted || state?.id != id) return;
    _set(id, (a) => a._with(busy: false, planAsked: runs));
    if (!runs) await sendHome();
  }

  /// The running plan's question answered with Cancel.
  void leavePlan() {
    if (state case final asked?) {
      _set(asked.id, (a) => a._with(planAsked: false));
    }
  }

  /// Sends the mount Home.
  Future<void> sendHome() async {
    final id = state?.id;
    if (id == null) return;
    _set(
      id,
      (a) => a._with(
        sentHome: true,
        stopping: false,
        photoAsked: false,
        planAsked: false,
      ),
    );
    try {
      final took = await ref.read(mountHomeProvider.notifier).home();
      if (!took) _failed(id, MountHomeTry.sendHome, null);
    } catch (e) {
      _failed(id, MountHomeTry.sendHome, e);
    }
  }

  /// Stops the mount. It never waits for another call. A failure shows in the
  /// open question; with the question gone, in the message of every failed stop.
  Future<void> stop() async {
    final id = state?.id;
    Object? error;
    try {
      if (await ref.read(mountProvider.notifier).abortSlew()) {
        if (!ref.mounted) return;
        ref.read(stopProvider.notifier).worked(StopOf.mount);
        ref.read(mountHomeProvider.notifier).clear();
        _rested();
        return;
      }
    } catch (e) {
      error = e;
    }
    if (!ref.mounted) return;
    if (id == null || state?.id != id) {
      ref
          .read(stopProvider.notifier)
          .failed(
            StopOf.mount,
            () => ref.read(mountProvider.notifier).abortSlew(),
            error,
          );
      return;
    }
    _failed(id, MountHomeTry.stop, error);
  }

  /// A photo checks where the mount points; nothing moves.
  Future<void> photo() async {
    final id = state?.id;
    if (id == null) return;
    _set(id, (a) => a._with(photoAsked: true));
    await ref.read(poseSolveCheckProvider.notifier).check();
  }
}

final mountHomeAskProvider =
    NotifierProvider<MountHomeAskNotifier, MountHomeAsked?>(
      MountHomeAskNotifier.new,
    );

/// The places on screen that can show the question themselves, each with the
/// actions it is about: a panel, a device's window, a page. A question with no
/// place is a message pill.
class MountHomePlaces extends Notifier<Map<Object, Set<MountHomeAction>>> {
  @override
  Map<Object, Set<MountHomeAction>> build() => const {};

  void open(Object place, Set<MountHomeAction> actions) {
    if (ref.mounted) state = {...state, place: actions};
  }

  void close(Object place) {
    if (ref.mounted && state.containsKey(place)) {
      state = {...state}..remove(place);
    }
  }
}

final mountHomePlacesProvider =
    NotifierProvider<MountHomePlaces, Map<Object, Set<MountHomeAction>>>(
      MountHomePlaces.new,
    );
