import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/server.dart';
import '../../models/ws_event_types.dart';
import '../../services/notifications_api.dart';
import '../../services/ws_event_stream.dart';
import '../rig_read.dart' show kRigReadRetry, rigCanAnswerLater;
import '../saved_server_state.dart';
import '../ws/ws_providers.dart';

/// §46 notification inbox. The server has posted these all along — a guider
/// that gave up, a fault reaction, a sequence that stopped — and until now the
/// only way to read one was to be looking at the right screen when it
/// happened. This is where they wait for you.

/// Overridable in tests, mirroring `faultsApiFactoryProvider`.
final notificationsApiFactoryProvider =
    Provider<NotificationsClient Function(AraServer)>(
        (ref) => (server) => NotificationsApi(server));

final notificationsApiProvider = Provider<NotificationsClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(notificationsApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// How often the badge re-checks. A rig that is up to date says so itself
/// (`notification.posted`); the poll finds what an older rig, or a link that
/// was down, never said. A minute is often enough for that and slow enough to
/// be invisible.
const Duration kNotificationPollInterval = Duration(minutes: 1);

/// The wait between the rig's word and the read, so a burst (a reconnect
/// replays the night's events) is one read, not one for each.
const Duration kNotificationPostedSettle = Duration(milliseconds: 250);

/// One page is 50; the rig had 57 waiting the first time this ran, so a
/// single page would have shown 50 of them and undercounted the badge. Follow
/// the cursor, but stop somewhere — nobody triages 500 notifications, and an
/// inbox that never finishes loading is worse than one that admits a limit.
const int _pageSize = 50;
const int _maxPages = 10;

/// Newest-first, dismissed entries excluded. Null = no server bound.
class NotificationInboxNotifier extends AsyncNotifier<List<AraNotification>?> {
  int _gen = 0;
  Timer? _retry;

  @override
  Future<List<AraNotification>?> build() async {
    final api = ref.watch(notificationsApiProvider);
    if (api == null) return null;
    final timer = Timer.periodic(kNotificationPollInterval, (_) => refresh());
    Timer? settle;
    ref.onDispose(() {
      timer.cancel();
      settle?.cancel();
      _retry?.cancel();
    });
    ref.listen(wsEventsProvider, (_, next) {
      if (next.value?.type != WsEventTypes.notificationPosted) return;
      settle ??= Timer(kNotificationPostedSettle, () {
        settle = null;
        refresh();
      });
    });
    // What was posted while the link was down.
    ref.listen(wsConnectionStateProvider, (prev, next) {
      if (next.value != WsConnectionState.connected) _retry?.cancel();
      if (next.value == WsConnectionState.connected &&
          prev?.value != null &&
          prev?.value != WsConnectionState.connected) {
        refresh();
      }
    });
    final gen = ++_gen;
    final (all, truncated) = await _fetchAll(api);
    if (gen != _gen) return state.value;
    _truncated = truncated;
    return all;
  }

  /// True when the server had more than [_maxPages] pages — the list says so
  /// rather than quietly pretending it's complete.
  bool get truncated => _truncated;
  bool _truncated = false;

  /// Returns the visible list plus whether the server had more pages.
  /// Deliberately touches no notifier state — the caller decides, under its
  /// own generation guard, whether this fetch still gets to win.
  Future<(List<AraNotification>, bool)> _fetchAll(
      NotificationsClient api) async {
    final acc = <AraNotification>[];
    String? cursor;
    var truncated = false;
    for (var page = 0; page < _maxPages; page++) {
      final res = await api.list(limit: _pageSize, cursor: cursor);
      acc.addAll(res.items);
      cursor = res.nextCursor;
      if (!res.hasMore || cursor == null) break;
      if (page == _maxPages - 1) truncated = true;
    }
    return (_visible(acc), truncated);
  }

  /// Hides dismissed entries and dedupes by id — an insert landing between
  /// page fetches can shift the server's cursor window so a notification
  /// appears on two consecutive pages; first sighting wins.
  static List<AraNotification> _visible(List<AraNotification> all) {
    final seen = <String>{};
    return all
        .where((n) => !n.dismissed && seen.add(n.id))
        .toList(growable: false);
  }

  Future<void> refresh() async {
    final api = ref.read(notificationsApiProvider);
    if (api == null) return;
    _retry?.cancel();
    final gen = ++_gen;
    final next = await AsyncValue.guard(() => _fetchAll(api));
    if (ref.mounted && gen == _gen) {
      if (next case AsyncData(value: (final all, final truncated))) {
        _truncated = truncated;
        state = AsyncData(all);
      } else {
        // A list that is there stays: no answer says nothing of it (#2502).
        if (!state.hasValue) state = AsyncError(next.error!, next.stackTrace!);
        if (ref.read(serverLinkUpProvider) && rigCanAnswerLater(next.error)) {
          _retry = Timer(kRigReadRetry, refresh);
        }
      }
    }
  }

  /// Mark one read. Applied locally first so the badge answers the tap
  /// immediately; the server is the one that makes it stick, and a failure
  /// puts the dot back rather than lying about it.
  Future<void> markRead(String id) => _mutate(
        id,
        optimistic: (n) => n.copyWith(read: true),
        call: (api) => api.markRead(id),
      );

  /// Dismiss one — it leaves the list entirely.
  Future<void> dismiss(String id) => _mutate(
        id,
        optimistic: null,
        call: (api) => api.dismiss(id),
      );

  /// Mark every unread entry read. Nothing to undo, so it just re-reads the
  /// list at the end rather than tracking each call.
  Future<void> markAllRead() async {
    final api = ref.read(notificationsApiProvider);
    final current = state.value;
    if (api == null || current == null) return;
    final unread = current.where((n) => !n.read).toList();
    if (unread.isEmpty) return;
    if (ref.mounted) {
      state = AsyncData(
          current.map((n) => n.read ? n : n.copyWith(read: true)).toList());
    }
    try {
      await Future.wait(unread.map((n) => api.markRead(n.id)));
    } catch (_) {
      // Whatever actually landed, the server knows — ask it.
    }
    await refresh();
  }

  Future<void> _mutate(
    String id, {
    required AraNotification? Function(AraNotification)? optimistic,
    required Future<AraNotification?> Function(NotificationsClient) call,
  }) async {
    final api = ref.read(notificationsApiProvider);
    final before = state.value;
    if (api == null || before == null) return;
    final after = <AraNotification>[
      for (final n in before)
        if (n.id != id)
          n
        else if (optimistic != null)
          optimistic(n)!,
    ];
    state = AsyncData(after);
    try {
      await call(api);
    } catch (_) {
      if (!ref.mounted) return;
      if (identical(state.value, after)) {
        // Nothing else has touched the list — put it back exactly as it
        // was: a failed dismiss that silently vanished from the list would
        // lose the entry until the next poll.
        state = AsyncData(before);
      } else {
        // Another mutation or a poll won in the meantime; restoring our
        // stale snapshot would resurrect items they removed. The server
        // knows what actually landed — ask it.
        await refresh();
      }
    }
  }
}

final notificationInboxProvider =
    AsyncNotifierProvider<NotificationInboxNotifier, List<AraNotification>?>(
        NotificationInboxNotifier.new);

/// How many are waiting to be read — what the bell shows.
final unreadNotificationCountProvider = Provider<int>((ref) {
  final inbox = ref.watch(notificationInboxProvider).value;
  if (inbox == null) return 0;
  return inbox.where((n) => !n.read).length;
});

/// True when anything unread is an error or worse, so the bell can say
/// "something needs you" rather than just "something happened".
final hasUrgentNotificationProvider = Provider<bool>((ref) {
  final inbox = ref.watch(notificationInboxProvider).value;
  if (inbox == null) return false;
  return inbox.any((n) =>
      !n.read && n.severity.index >= NotificationSeverity.error.index);
});
