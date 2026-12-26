import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../models/equipment_device_status.dart';
import '../sequencer/sequence_list_state.dart';
import 'equipment_device_state.dart';

/// Where a commanded device move stands (ADR 0013): asked about while a plan
/// runs, sent and not yet landed, or landed on its target.
enum DeviceCommandPhase { idle, asking, moving, landed }

/// Why a move came to nothing: the device was still on its last command, the
/// call failed, or the device accepted it and never moved.
enum DeviceCommandRefusal { busy, failed, didntMove }

@immutable
class DeviceCommand<T> {
  const DeviceCommand({
    this.phase = DeviceCommandPhase.idle,
    this.target,
    this.refusal,
    this.error,
    this.outcomes = 0,
    this.byRef,
  });

  final DeviceCommandPhase phase;

  /// What was asked about or is moving to.
  final T? target;

  /// The last move's refusal, with the error behind [DeviceCommandRefusal.failed].
  final DeviceCommandRefusal? refusal;
  final Object? error;

  /// Counts finished moves (landed, refused or reverted), so a presentation
  /// can react to each once.
  final int outcomes;

  /// Who asked for this move (a presentation passes itself): only it renders the
  /// question and reacts to the outcome, so two pickers on screen never both
  /// ask or both report. Held weakly: a presentation that closed is not kept alive.
  final WeakReference<Object>? byRef;
  Object? get by => byRef?.target;

  /// What the device is on its way to; null while none is under way.
  T? get inFlight => phase == DeviceCommandPhase.moving ? target : null;

  /// Whether the question that shows is [who]'s to put to the user.
  bool asks(Object who) =>
      phase == DeviceCommandPhase.asking && identical(by, who);

  DeviceCommand<T> copyWith({
    DeviceCommandPhase? phase,
    T? target,
    DeviceCommandRefusal? refusal,
    Object? error,
    bool outcome = false,
    Object? by,
  }) => DeviceCommand<T>(
    phase: phase ?? this.phase,
    target: target,
    refusal: refusal,
    error: error,
    outcomes: outcomes + (outcome ? 1 : 0),
    byRef: by == null ? byRef : WeakReference(by),
  );
}

/// The shared part of a commanded device move (ADR 0013): ask first while a
/// plan runs, the move in flight, stall detection and the refused or busy
/// outcome. A device supplies the hooks; widgets render [DeviceCommand] and
/// hold no timer, pending target or asking state of their own. [T] is what is
/// asked for, [S] the device's status.
abstract class DeviceCommandNotifier<T, S extends EquipmentDeviceStatus>
    extends Notifier<DeviceCommand<T>> {
  /// A live poll is slow; a move re-reads the device this often (for up to
  /// [_reconcileFor]) so a landing shows within seconds.
  Duration get reconcileEvery => const Duration(milliseconds: 1500);
  static const _reconcileFor = Duration(minutes: 1);

  /// The device's status, listened in [build] and read when a stall fires.
  ProviderListenable<AsyncValue<S?>> get device;

  /// What reads [device] again.
  EquipmentDeviceNotifier<S> get reader;

  /// Send [target]: false means the device is busy, a throw means it failed.
  Future<bool> send(T target);

  /// Nothing left to watch: the move ends with no refusal.
  bool gone(S? s);

  /// The device reads as moving.
  bool moving(S s);

  /// The device's own "motion seen" rule; moving by default.
  bool motionSeen(S s, T target) => moving(s);

  /// On target. [motionSeen] is true once motion was seen during this move.
  bool landed(S s, T target, {required bool motionSeen});

  /// No motion seen in this long after [send] was answered fails the move;
  /// motion seen arms [backstop].
  Duration firstStall(T target);
  Duration backstop(T target);

  /// False: the move lands as soon as [send] returns true, with no timers.
  bool expectsMotion(T target) => true;

  /// True: a device that goes still off its target ends the move with nothing
  /// to say, the presentations show where it stopped. False: it may have the
  /// command yet to carry out (a light waits for the cover), so it gets
  /// [firstStall] again, and then it did not make the move.
  bool get endsWhereItStops => true;

  /// True: timers stop while nothing listens and resume with a listener.
  /// False: a move is followed to its end with every window closed too.
  bool get pausesWithoutListeners => true;

  Timer? _stall;
  Timer? _reconcile;
  bool _sawTurning = false;
  bool _sawMotion = false;

  // Counts the moves sent or stopped: an answer or a read that comes back after
  // its move is over says nothing about the next one.
  int _move = 0;

  // False while the call of the move in flight is still out.
  bool _answered = false;

  /// The target the timers watch, kept apart from [state]: life-cycle
  /// callbacks such as onResume may not read [state] (Riverpod asserts).
  T? _timed;

  // What the one who asked says of the move; see [request].
  void Function()? _onSent;
  void Function(DeviceCommandRefusal refusal, Object? error)? _onRefused;

  @override
  DeviceCommand<T> build() {
    ref.onDispose(_stopTimers);
    if (pausesWithoutListeners) {
      ref.onCancel(_stopTimers);
      ref.onResume(() {
        if (_timed case final target?) _arm(target);
      });
    }
    ref.listen(device, (_, next) => _follow(next.value));
    // Kept live while a presentation shows, so a tap knows whether a plan runs.
    ref.listen(planOnRigProvider, (_, _) {});
    return DeviceCommand<T>();
  }

  /// Ask for [target] on behalf of [by]; while a plan runs this asks first,
  /// and [confirm] sends it.
  ///
  /// [onSent] runs once the device took it, [onRefused] if it then comes to
  /// nothing. Both reach the user after [by] closed too, unlike a listen in its
  /// build: a move that fails says so whatever is on screen by then.
  void request(
    T target, {
    Object? by,
    void Function()? onSent,
    void Function(DeviceCommandRefusal refusal, Object? error)? onRefused,
  }) {
    if (state.phase == DeviceCommandPhase.moving) return;
    void decide(bool planRunning) {
      if (!ref.mounted || state.phase == DeviceCommandPhase.moving) return;
      _onSent = onSent;
      _onRefused = onRefused;
      _decide(target, by, planRunning);
    }

    final running = ref.read(planOnRigProvider);
    if (running != null) return decide(running);
    // Not read yet: wait for it rather than send without asking.
    unawaited(planRunsOnRig(ref.container).then(decide));
  }

  void _decide(T target, Object? by, bool planRunning) {
    if (planRunning) {
      state = state.copyWith(
        phase: DeviceCommandPhase.asking,
        target: target,
        by: by,
      );
      return;
    }
    unawaited(_send(target, by: by));
  }

  /// The question's "anyway".
  void confirm() {
    final target = state.target;
    if (state.phase != DeviceCommandPhase.asking || target == null) return;
    unawaited(_send(target));
  }

  /// The question's Cancel.
  void cancel() {
    if (state.phase == DeviceCommandPhase.asking) {
      _onSent = _onRefused = null;
      state = state.copyWith(phase: DeviceCommandPhase.idle);
    }
  }

  /// The user stopped the device: a move in flight ends with nothing to say.
  void stopped() {
    if (state.phase != DeviceCommandPhase.moving) return;
    _move++;
    _end(null);
  }

  Future<void> _send(T target, {Object? by}) async {
    final onSent = _onSent;
    final move = ++_move;
    _answered = false;
    // A light sent while the cover moves waits for it from the start.
    final now = ref.read(device).value;
    _sawTurning = _sawMotion = !endsWhereItStops && now != null && moving(now);
    state = state.copyWith(
      phase: DeviceCommandPhase.moving,
      target: target,
      by: by,
    );
    final expects = expectsMotion(target);
    if (expects) _watch(target);
    final bool performed;
    try {
      performed = await send(target);
    } catch (e) {
      if (_stillMoving(move)) _end(DeviceCommandRefusal.failed, error: e);
      return;
    }
    if (!ref.mounted || move != _move) return;
    _answered = true;
    if (performed) onSent?.call();
    // A poll may have ended the move while the call was out (send re-reads).
    if (!_stillMoving(move)) return;
    if (!performed) {
      _end(DeviceCommandRefusal.busy);
    } else if (expects) {
      _watch(target);
    } else {
      _land();
    }
  }

  bool _stillMoving(int move) =>
      ref.mounted &&
      move == _move &&
      state.phase == DeviceCommandPhase.moving;

  void _follow(S? s) {
    if (state.phase != DeviceCommandPhase.moving) return;
    final target = state.target;
    if (target == null) return;
    if (gone(s)) {
      _end(null);
      return;
    }
    if (s == null) return;
    final isMoving = moving(s);
    if (isMoving) _sawTurning = true;
    if (motionSeen(s, target)) _sawMotion = true;
    if (isMoving) return;
    if (landed(s, target, motionSeen: _sawMotion)) {
      _land();
    } else if (_sawTurning && endsWhereItStops) {
      // Turned and stopped elsewhere: the presentations show where.
      _end(null);
    } else if (_sawTurning) {
      _sawTurning = _sawMotion = false;
      _watch(target);
    }
  }

  void _watch(T target) {
    _timed = target;
    if (pausesWithoutListeners && ref.isPaused) return; // onResume arms them
    _arm(target);
  }

  /// The re-reads run from the tap. The check runs from the answer: until then
  /// [send] says itself how the move went, a rig that is slow to answer or does
  /// not answer included.
  void _arm(T target) {
    _armReconcile();
    if (_answered) _armStall(target);
  }

  void _armStall(T target) {
    _stall?.cancel();
    _stall = Timer(firstStall(target), () {
      if (_sawMotion) {
        _stall = Timer(
          backstop(target),
          () => unawaited(_stallHard(afterBackstop: true)),
        );
      } else {
        unawaited(_stallHard(afterBackstop: false));
      }
    });
  }

  void _armReconcile() {
    _reconcile?.cancel();
    var ticks = 0;
    _reconcile = Timer.periodic(reconcileEvery, (t) {
      if (state.phase != DeviceCommandPhase.moving ||
          reconcileEvery * ++ticks > _reconcileFor) {
        t.cancel();
        return;
      }
      unawaited(reader.refresh());
    });
  }

  /// A landing no poll saw is still a landing: ask the device before failing.
  /// A read that is already out does not do: on a slow link it may have been
  /// asked for before the device started to move.
  Future<void> _stallHard({required bool afterBackstop}) async {
    if (state.phase != DeviceCommandPhase.moving) return;
    final move = _move;
    try {
      await reader.refreshNow();
    } catch (_) {
      // The read failed; no news.
    }
    if (!_stillMoving(move)) return;
    final target = state.target;
    if (target == null) return;
    final s = ref.read(device).value;
    if (s != null) {
      if (motionSeen(s, target)) _sawMotion = true;
      if (landed(s, target, motionSeen: _sawMotion)) {
        _land();
        return;
      }
    }
    if (!afterBackstop && _sawMotion) {
      // The re-read found motion no poll had seen: give it the backstop. A
      // resume during the read may have armed a new check; it is replaced.
      _stall?.cancel();
      _stall = Timer(
        backstop(target),
        () => unawaited(_stallHard(afterBackstop: true)),
      );
      return;
    }
    _end(DeviceCommandRefusal.didntMove);
  }

  void _land() {
    _stopTimers();
    _timed = null;
    _onSent = _onRefused = null;
    state = state.copyWith(
      phase: DeviceCommandPhase.landed,
      target: state.target,
      outcome: true,
    );
  }

  void _end(DeviceCommandRefusal? refusal, {Object? error}) {
    _stopTimers();
    _timed = null;
    final onRefused = _onRefused;
    _onSent = _onRefused = null;
    state = state.copyWith(
      phase: DeviceCommandPhase.idle,
      refusal: refusal,
      error: error,
      outcome: true,
    );
    if (refusal != null) onRefused?.call(refusal, error);
  }

  void _stopTimers() {
    _stall?.cancel();
    _reconcile?.cancel();
  }
}
