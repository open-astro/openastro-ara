import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../l10n/l10n.dart';
import '../models/server.dart';
import '../services/last_rig_service.dart' show LastRig;
import '../util/friendly_error.dart';
import 'app_locale_state.dart';
import 'equipment/flat_panel_command_state.dart';
import 'equipment/flat_panel_state.dart';
import 'equipment/focuser_state.dart';
import 'equipment/mount_state.dart';
import 'equipment/rotator_state.dart';
import 'guider/guider_state.dart';
import 'guider/guiding_assistant_state.dart';
import 'guider/guiding_tune_state.dart';
import 'polar_align/polar_align_state.dart';
import 'polar_align/polar_aligner_state.dart';
import 'saved_server_state.dart';
import 'sequencer/sequence_list_state.dart' show sequenceApiProvider;
import 'server_state.dart' show autoPickRig, lastRigProvider, sameRig;
import 'simple_messages_state.dart';

/// What a stop is for, and so what may still move when it fails.
enum StopOf {
  mount(SimpleStatusOrigin.mount),
  plan(SimpleStatusOrigin.plan),
  calibration(SimpleStatusOrigin.calibration),
  polarAlign(SimpleStatusOrigin.polar),
  polarAligner(SimpleStatusOrigin.polarAligner),
  guiding(SimpleStatusOrigin.guide),
  guidingStep(SimpleStatusOrigin.guide),
  guidingAssistant(SimpleStatusOrigin.guide),
  rotator(SimpleStatusOrigin.rotator),
  focuser(SimpleStatusOrigin.focuser),
  autofocus(SimpleStatusOrigin.focuser),
  flatCover(SimpleStatusOrigin.flatPanel);

  const StopOf(this.origin);

  final SimpleStatusOrigin origin;

  String _failed(AppLocalizations l) => switch (this) {
    mount => l.stopFailedMount,
    plan => l.stopFailedPlan,
    calibration => l.stopFailedCalibration,
    polarAlign => l.stopFailedPolarAlign,
    polarAligner => l.stopFailedPolarAligner,
    guiding => l.stopFailedGuiding,
    guidingStep => l.stopFailedGuidingStep,
    guidingAssistant => l.stopFailedGuidingAssistant,
    rotator => l.stopFailedRotator,
    focuser => l.stopFailedFocuser,
    autofocus => l.stopFailedAutofocus,
    flatCover => l.stopFailedFlatCover,
  };
}

/// The rig a stop was for: the one connected at the press, else the last one
/// the app knows by name.
typedef _Rig = ({AraServer? server, LastRig? last});

/// Every Stop but Emergency Stop goes through here (#2500). A stop waits for no
/// other command and for no other stop. One that fails, is refused, is lost or
/// is not sent leaves a message in both looks, as a failed Emergency Stop does:
/// it stays until the person closes it or a later stop of the same thing works,
/// and Send again sends one more.
class StopNotifier extends Notifier<void> {
  var _count = 0;

  /// The number of the last stop of each thing that worked.
  final _worked = <StopOf, int>{};

  /// The message of each thing's last failure.
  final _failures = <StopOf, ({int number, int message, _Rig rig})>{};

  @override
  void build() {}

  /// Stops the mount: every move of it, a GoTo and a held arrow too.
  Future<bool> mount() =>
      send(StopOf.mount, () => ref.read(mountProvider.notifier).abortSlew());

  /// Ends the run [id]; [abort]: with the frame in hand, as Abort of the
  /// Sequence tab does.
  Future<bool> run(
    String? id, {
    StopOf what = StopOf.plan,
    bool abort = false,
  }) => runs([
    if (id != null && id.isNotEmpty) id,
  ], what: what, abort: abort);

  /// Ends all of [ids] as one stop: it has worked when each of them has.
  Future<bool> runs(
    List<String> ids, {
    StopOf what = StopOf.plan,
    bool abort = false,
  }) => send(
    what,
    () => ids.isEmpty
        ? Future.value(false)
        : _through(sequenceApiProvider, (api) async {
            (Object, StackTrace)? failed;
            for (final id in ids) {
              try {
                await (abort ? api.abort(id) : api.stop(id));
              } catch (e, at) {
                failed ??= (e, at);
              }
            }
            if (failed case (final e, final at)) Error.throwWithStackTrace(e, at);
          }),
  );

  /// Ends the polar alignment routine, which moves the mount.
  Future<bool> polarAlign() => send(
    StopOf.polarAlign,
    () => _through(polarAlignApiProvider, (api) => api.stop()),
  );

  /// Stops the Polar Aligner's motors; [inRoutine]: the correction that a
  /// running polar alignment makes with them.
  Future<bool> polarAligner({required bool inRoutine}) => send(
    StopOf.polarAligner,
    () => _through(
      polarAlignerApiProvider,
      (api) => inRoutine ? api.stopInRoutine() : api.stop(),
    ),
  );

  Future<bool> guiding() => send(
    StopOf.guiding,
    () => ref.read(guiderStatusProvider.notifier).stopGuiding(),
  );

  /// Ends the Guiding step, which slews, calibrates and measures.
  Future<bool> guidingStep() => send(
    StopOf.guidingStep,
    () => _through(guidingTuneApiProvider, (api) => api.stop()),
  );

  /// Ends the Guiding Assistant, whose backlash test moves the mount.
  Future<bool> guidingAssistant() => send(
    StopOf.guidingAssistant,
    () => _through(guidingAssistantApiProvider, (api) => api.stop()),
  );

  Future<bool> rotator() =>
      send(StopOf.rotator, () => ref.read(rotatorProvider.notifier).halt());

  /// Stops the focuser only: a plan or an autofocus that moves it goes on.
  Future<bool> focuser() =>
      send(StopOf.focuser, () => ref.read(focuserProvider.notifier).halt());

  Future<bool> autofocus() => send(
    StopOf.autofocus,
    () => _through(autofocusApiProvider, (api) => api.cancel()),
  );

  /// Stops the flat panel's cover. What the app waited for from the panel, a
  /// light behind the cover too, does not come any more.
  Future<bool> flatCover() => send(StopOf.flatCover, () async {
    if (!await ref.read(flatPanelProvider.notifier).haltCover()) return false;
    if (ref.mounted) {
      ref.read(flatCoverCommandProvider.notifier).stopped();
      ref.read(flatLightCommandProvider.notifier).stopped();
    }
    return true;
  });

  /// [stop] through the client of [link], held open until the rig has answered:
  /// nobody else may be using it. False with no rig.
  Future<bool> _through<T>(
    ProviderListenable<T?> link,
    Future<void> Function(T api) stop,
  ) async {
    final held = ref.container.listen(link, (_, _) {});
    try {
      final api = held.read();
      if (api == null) return false;
      await stop(api);
      return true;
    } finally {
      held.close();
    }
  }

  /// Sends [stop], which answers false when it could not be sent at all. True
  /// when the rig took it; otherwise the message is up already.
  Future<bool> send(StopOf what, Future<bool> Function() stop) =>
      _send(what, stop, _rigNow());

  Future<bool> _send(
    StopOf what,
    Future<bool> Function() stop,
    _Rig rig,
  ) async {
    final number = ++_count;
    Object? error;
    // Never to another rig than the one it is for.
    if (_connected(rig)) {
      try {
        if (await stop()) {
          if (ref.mounted) _works(what, number);
          return true;
        }
      } catch (e) {
        error = e;
      }
    }
    if (ref.mounted) _fails(what, stop, rig, number, error);
    return false;
  }

  /// A stop of [what] sent another way (Emergency Stop, the sky page) worked, on
  /// [rig]; null: the one connected now.
  void worked(StopOf what, {AraServer? rig}) =>
      _works(what, ++_count, rig: rig);

  /// A stop of [what] sent another way failed: [error] says why, null when it
  /// did not reach the rig. [again] is what Send again sends.
  void failed(
    StopOf what,
    Future<bool> Function() again,
    Object? error, {
    AraServer? rig,
  }) => _fails(
    what,
    again,
    rig == null ? _rigNow() : (server: rig, last: null),
    ++_count,
    error,
  );

  void _works(StopOf what, int number, {AraServer? rig}) {
    if (number > (_worked[what] ?? 0)) _worked[what] = number;
    final failure = _failures[what];
    if (failure == null ||
        failure.number > number ||
        !_connected(failure.rig, now: rig)) {
      return;
    }
    _failures.remove(what);
    ref.read(simpleMessagesProvider.notifier).dismiss(failure.message);
  }

  void _fails(
    StopOf what,
    Future<bool> Function() again,
    _Rig rig,
    int number,
    Object? error,
  ) {
    // A later press got through while this one was on its way.
    if (number < (_worked[what] ?? 0)) return;
    final l = l10nFor(ref.read(appLocaleProvider));
    final messages = ref.read(simpleMessagesProvider.notifier);
    if (_failures[what] case final before?) messages.dismiss(before.message);
    final name = rig.server?.mdnsName ?? rig.last?.name ?? '';
    final message = messages.show(
      SimpleMessageKind.error,
      what._failed(l),
      detail: error != null
          ? failureReason(l, error)
          : name.isEmpty
          ? l.stopNotSent
          : l.estopNotReached(name),
      origin: what.origin,
      sticky: true,
      urgent: true,
      bothLooks: true,
      actions: [
        SimpleMessageAction(
          l.estopSendAgain,
          () => unawaited(_send(what, again, rig)),
        ),
      ],
    );
    _failures[what] = (number: number, message: message, rig: rig);
  }

  _Rig _rigNow() {
    final server = ref.read(activeServerProvider);
    return (
      server: server,
      last: server == null ? ref.read(lastRigProvider).value : null,
    );
  }

  /// Whether [rig] is [now], the one connected, as far as the app can tell.
  bool _connected(_Rig rig, {AraServer? now}) {
    now ??= ref.read(activeServerProvider);
    if (rig.server case final server?) return now != null && sameRig(server, now);
    // Nothing is known of it: whoever sends the stop says if it can.
    return now == null || rig.last == null || autoPickRig([now], rig.last) != null;
  }
}

final stopProvider = NotifierProvider<StopNotifier, void>(StopNotifier.new);
