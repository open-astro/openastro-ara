import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/ws_event_stream.dart';
import 'ws_providers.dart';

/// §27 — another device's request to take over, while it waits for the person.
/// Null: none does. It is kept here, not in the look that shows it, so it is
/// still open after a change of look, with the time that is left.
///
/// Only [answer] says anything to the rig, and only the person calls it.
class TakeoverRequestNotifier extends Notifier<WsConnectionRequest?> {
  /// Just under the rig's own 30 s: it takes no answer after that.
  static const limit = Duration(seconds: 25);

  Timer? _over;

  @override
  WsConnectionRequest? build() {
    ref.onDispose(() => _over?.cancel());
    return null;
  }

  /// The rig asks one at a time, so an older request is over.
  void ask(WsConnectionRequest request) {
    _over?.cancel();
    _over = Timer(limit, () => putAway(request));
    state = request;
  }

  void answer(WsConnectionRequest request, {required bool allow}) {
    if (state != request) return;
    ref
        .read(wsEventStreamProvider)
        ?.sendConnectionResponse(request.requestId, allow: allow);
    putAway(request);
  }

  /// Closes [request] without an answer.
  void putAway(WsConnectionRequest? request) {
    if (!ref.mounted || request == null || state != request) return;
    _over?.cancel();
    state = null;
  }
}

final takeoverRequestProvider =
    NotifierProvider<TakeoverRequestNotifier, WsConnectionRequest?>(
      TakeoverRequestNotifier.new,
    );

/// §27 — another device took over, and the person has not said yet what to do.
class SessionTransferredNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool transferred) {
    if (ref.mounted) state = transferred;
  }
}

final sessionTransferredProvider =
    NotifierProvider<SessionTransferredNotifier, bool>(
      SessionTransferredNotifier.new,
    );
