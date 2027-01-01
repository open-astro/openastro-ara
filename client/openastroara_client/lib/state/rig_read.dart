import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ws/ws_providers.dart';

/// How long until a rig that did not answer is asked again.
const kRigReadRetry = Duration(seconds: 10);

/// Whether a later try of a failed read can help: the rig did not answer, or was
/// in trouble (a 5xx). What it refuses once it refuses again.
bool rigCanAnswerLater(Object? error) =>
    error is DioException && (error.response?.statusCode ?? 500) >= 500;

/// #2502 — what the rig says of itself, for a notifier that follows it by
/// events. Events are missed while the link is down or the app is away, so the
/// rig is asked once when its link comes up, and once by [again] when the app
/// comes back. It only asks: it sends the rig no command.
///
/// Make one in the notifier's `build`; it ends with that build. The last
/// question asked is the one that counts. No answer changes nothing, and the
/// rig is asked again after [kRigReadRetry] if that can help.
class RigRead<T> {
  RigRead(
    this._ref, {
    required this._what,
    required this._ask,
    required this._show,
  }) {
    _ref.onDispose(_drop);
    _ref.listen(serverLinkUpProvider, (_, up) {
      if (up) {
        unawaited(again());
      } else {
        // What happens from here on is missed: the next answer knows better.
        _drop();
        _heard.clear();
      }
    }, fireImmediately: true);
  }

  /// The rig sends an event a moment before it can read the same thing back.
  static const _behind = Duration(seconds: 5);

  final Ref _ref;
  final String _what;
  final Future<T> Function() _ask;

  /// Shows an answer. What is in `live` came by an event that can be newer.
  final void Function(T answer, Set<Object> live) _show;

  int _asked = 0;
  Timer? _retry;
  final _heard = <Object, DateTime>{};

  /// A live event told of [what]: an answer on its way is older.
  void heard(Object what) => _heard[what] = clock.now();

  /// Counts no answer that is on its way, and asks no more.
  void _drop() {
    _asked++;
    _retry?.cancel();
  }

  Future<void> again() async {
    if (!_ref.mounted || !_ref.read(serverLinkUpProvider)) return;
    _drop();
    final asked = _asked;
    final now = clock.now();
    // Later than now: the clock was set back.
    _heard.removeWhere(
      (_, at) => at.isBefore(now.subtract(_behind)) || at.isAfter(now),
    );
    try {
      final answer = await _ask();
      if (asked == _asked) _show(answer, {..._heard.keys});
    } catch (e) {
      debugPrint('[$_what] could not ask the rig: $e');
      if (asked == _asked && rigCanAnswerLater(e)) {
        _retry = Timer(kRigReadRetry, again);
      }
    }
  }
}
