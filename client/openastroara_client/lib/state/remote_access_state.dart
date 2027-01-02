import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/box_api.dart';
import '../services/server_api.dart' show RigUse;
import 'box_state.dart';
import 'saved_server_state.dart';

/// Remote access through Tailscale on the SBC of the rig in use (#2552). The
/// page of both looks reads it from here; AlpacaBridge does the work.
@immutable
class RemoteAccess {
  const RemoteAccess({
    this.status,
    this.tooOld = false,
    this.silent = false,
    this.asking = false,
    this.refusal,
  });

  /// The last answer; null before the first one.
  final TailscaleStatus? status;

  /// This AlpacaBridge has no remote access yet.
  final bool tooOld;

  /// AlpacaBridge does not answer: [status] is from before.
  final bool silent;

  /// A press is on its way.
  final bool asking;

  /// Why the last press changed nothing, or the last question got no status.
  final BoxTrouble? refusal;
}

/// Asks AlpacaBridge for as long as the page is open.
final remoteAccessProvider =
    NotifierProvider.autoDispose<RemoteAccessNotifier, RemoteAccess>(
      RemoteAccessNotifier.new,
    );

class RemoteAccessNotifier extends Notifier<RemoteAccess> {
  /// Between two questions while something happens, and while nothing does:
  /// another device on the network can change it too.
  static const _soon = Duration(seconds: 2);
  static const _later = Duration(seconds: 15);

  BoxClient? _client;
  Timer? _next;

  /// Grows with each question; the answer to an older one is no news.
  var _asked = 0;

  /// The refusal on the page is that of a press.
  var _pressRefused = false;

  @override
  RemoteAccess build() {
    final host = ref.watch(activeServerProvider.select((s) => s?.hostname));
    final client = host == null ? null : ref.read(boxClientProvider)(host);
    _client = client;
    _asked++;
    ref.onDispose(() {
      _next?.cancel();
      client?.close();
    });
    if (client != null) scheduleMicrotask(_read);
    return const RemoteAccess();
  }

  Future<void> _read() => _ask((client) => client.tailscale());

  /// Installing takes the SBC's network and disk, so it waits for a free rig
  /// (ADR 0028 rule 6), also where Tailscale does not answer: that can be an
  /// installation that was cut off, which this finishes. Connecting one that
  /// has Tailscale does not wait.
  Future<void> turnOn() => _press((client) async {
    if (const {
      TailscaleState.notInstalled,
      TailscaleState.notAnswering,
    }.contains(state.status?.state)) {
      await _rigIsFree();
    }
    return client.tailscaleOn();
  });

  /// Never refused for a rig in use: both restart Tailscale at most, and no
  /// part of the rig, and a person must be able to shut a stranger out then
  /// too. Without internet an unlink only turns it off: the SBC stays linked.
  Future<void> turnOff() => _press((client) => client.tailscaleOff());
  Future<void> unlink() => _press((client) => client.tailscaleUnlink());

  Future<void> _rigIsFree() async {
    final rig = ref.read(activeServerProvider);
    if (rig == null) return;
    switch (await ref.read(rigUseProvider)(rig)) {
      case RigUse.free || RigUse.nobody:
        return;
      case RigUse.tracking:
        throw const BoxTrouble(BoxProblem.tracking);
      case RigUse.busy || RigUse.busyOther:
        throw const BoxTrouble(BoxProblem.busy);
      case RigUse.unclear:
        throw const BoxTrouble(BoxProblem.rigUnclear);
    }
  }

  Future<void> _press(
    Future<TailscaleStatus?> Function(BoxClient client) press,
  ) async {
    if (state.asking || _client == null) return;
    state = RemoteAccess(status: state.status, asking: true);
    await _ask(press, pressed: true);
  }

  Future<void> _ask(
    Future<TailscaleStatus?> Function(BoxClient client) question, {
    bool pressed = false,
  }) async {
    final client = _client;
    if (client == null) return;
    _next?.cancel();
    final asked = ++_asked;
    RemoteAccess now;
    try {
      final status = await question(client);
      // Another Alpaca server than ours is not asked anything more.
      if (status == null && !await client.ours()) {
        if (_isNews(asked)) state = const RemoteAccess(silent: true);
        return;
      }
      now = RemoteAccess(
        status: status,
        tooOld: status == null,
        refusal: pressed ? null : _still(status),
      );
    } on BoxTrouble catch (trouble) {
      if (!_isNews(asked)) return;
      if (trouble.problem != BoxProblem.noAnswer) _pressRefused = pressed;
      // The answer to a press can get lost while its work begins, and turning
      // Tailscale off takes it away when the app came through it. What is true
      // then, the next question tells.
      now = trouble.problem == BoxProblem.noAnswer
          ? RemoteAccess(
              status: state.status,
              silent: !pressed,
              refusal: state.refusal,
            )
          : RemoteAccess(status: state.status, refusal: trouble);
    }
    if (!_isNews(asked)) return;
    state = now;
    final soon =
        pressed ||
        now.silent ||
        (now.status?.moving ?? false) ||
        // One slow answer of Tailscale must not hold up a sign-in.
        now.status?.state == TailscaleState.notAnswering;
    _next = Timer(soon ? _soon : _later, _read);
  }

  /// The refusal of a press stays until the next one, or until something
  /// changed; that of a question ends with the next answer.
  BoxTrouble? _still(TailscaleStatus? status) =>
      _pressRefused && status?.state == state.status?.state
      ? state.refusal
      : null;

  bool _isNews(int asked) => ref.mounted && asked == _asked;
}
