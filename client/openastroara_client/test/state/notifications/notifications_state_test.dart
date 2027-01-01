import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/cursor_page.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/notifications_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/notifications/notifications_state.dart';
import 'package:openastroara/state/rig_read.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

import '../../support/rig_errors.dart';

class _FakeSavedServerService implements SavedServerService {
  _FakeSavedServerService(List<AraServer> stored) : _stored = [...stored];
  final List<AraServer> _stored;
  @override
  Future<List<AraServer>> loadAll() async => List.unmodifiable(_stored);
  @override
  Future<void> saveAll(List<AraServer> servers) async => _stored
    ..clear()
    ..addAll(servers);
  @override
  Future<void> add(AraServer server) async => _stored.add(server);
}

AraNotification _n(String id,
        {bool read = false,
        bool dismissed = false,
        NotificationSeverity severity = NotificationSeverity.info}) =>
    AraNotification(
      id: id,
      postedUtc: DateTime.utc(2026, 8, 2, 3),
      severity: severity,
      category: NotificationCategory.equipment,
      title: 'Guider gave up',
      message: 'It could not find a star after three tries.',
      read: read,
      dismissed: dismissed,
    );

class _FakeClient implements NotificationsClient {
  _FakeClient(this.items);

  List<AraNotification> items;
  int reads = 0;
  final List<String> markedRead = <String>[];
  final List<String> dismissed = <String>[];
  bool failMutations = false;
  bool failReads = false;
  Object readError = rigNoAnswer;
  /// When true, serves [items] in pages of [limit] like the real server.
  bool paginate = false;

  @override
  Future<CursorPage<AraNotification>> list({
    int limit = 50,
    String? cursor,
    bool? unreadOnly,
  }) async {
    reads++;
    if (failReads) {
      throw readError;
    }
    if (!paginate) {
      return CursorPage(items: items, nextCursor: null, hasMore: false);
    }
    final start = int.tryParse(cursor ?? '0') ?? 0;
    final end = (start + limit).clamp(0, items.length);
    final more = end < items.length;
    return CursorPage(
      items: items.sublist(start, end),
      nextCursor: more ? '$end' : null,
      hasMore: more,
    );
  }

  @override
  Future<AraNotification?> markRead(String id) async {
    if (failMutations) throw StateError('nope');
    markedRead.add(id);
    return null;
  }

  @override
  Future<AraNotification?> dismiss(String id, {String? reason}) async {
    if (failMutations) throw StateError('nope');
    dismissed.add(id);
    return null;
  }

  @override
  void close() {}
}

ProviderContainer _container(
  _FakeClient client, {
  Stream<WsEvent>? events,
  Stream<WsConnectionState>? link,
}) {
  final container = ProviderContainer(overrides: [
    savedServerServiceProvider.overrideWithValue(
        _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)])),
    notificationsApiFactoryProvider.overrideWithValue((_) => client),
    if (events != null) wsEventsProvider.overrideWith((ref) => events),
    if (link != null) wsConnectionStateProvider.overrideWith((ref) => link),
  ]);
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('dismissed entries never reach the inbox', () async {
    final client = _FakeClient([_n('a'), _n('b', dismissed: true)]);
    final container = _container(client);
    await container.read(savedServersProvider.future);
    final items = await container.read(notificationInboxProvider.future);
    expect(items!.map((n) => n.id), ['a']);
  });

  test('the badge counts only unread, and reddens on error or worse', () async {
    final client = _FakeClient([
      _n('a'),
      _n('b', read: true),
      _n('c', severity: NotificationSeverity.critical),
    ]);
    final container = _container(client);
    await container.read(savedServersProvider.future);
    await container.read(notificationInboxProvider.future);
    expect(container.read(unreadNotificationCountProvider), 2);
    expect(container.read(hasUrgentNotificationProvider), isTrue);
  });

  test('nothing unread and urgent means no alarm colour', () async {
    final client = _FakeClient([
      _n('a', read: true, severity: NotificationSeverity.critical),
    ]);
    final container = _container(client);
    await container.read(savedServersProvider.future);
    await container.read(notificationInboxProvider.future);
    expect(container.read(unreadNotificationCountProvider), 0);
    expect(container.read(hasUrgentNotificationProvider), isFalse);
  });

  test('marking read answers the tap before the server does', () async {
    final client = _FakeClient([_n('a'), _n('b')]);
    final container = _container(client);
    await container.read(savedServersProvider.future);
    await container.read(notificationInboxProvider.future);
    await container.read(notificationInboxProvider.notifier).markRead('a');
    expect(container.read(unreadNotificationCountProvider), 1);
    expect(client.markedRead, ['a']);
  });

  test('a failed dismiss puts the entry back instead of losing it', () async {
    final client = _FakeClient([_n('a'), _n('b')])..failMutations = true;
    final container = _container(client);
    await container.read(savedServersProvider.future);
    await container.read(notificationInboxProvider.future);
    await container.read(notificationInboxProvider.notifier).dismiss('a');
    expect(container.read(notificationInboxProvider).value!.map((n) => n.id),
        ['a', 'b'],
        reason: 'the server refused, so the inbox is unchanged');
  });

  test('mark all read clears the badge', () async {
    final client = _FakeClient([_n('a'), _n('b'), _n('c', read: true)]);
    final container = _container(client);
    await container.read(savedServersProvider.future);
    await container.read(notificationInboxProvider.future);
    // The server keeps serving the original page, so a real refresh would
    // undo this; the fake mirrors what a real server returns after the calls.
    client.items = [_n('a', read: true), _n('b', read: true), _n('c', read: true)];
    await container.read(notificationInboxProvider.notifier).markAllRead();
    expect(client.markedRead, containsAll(<String>['a', 'b']));
    expect(client.markedRead, isNot(contains('c')));
    expect(container.read(unreadNotificationCountProvider), 0);
  });

  test('a burst of new notices is read once, at once', () async {
    final events = StreamController<WsEvent>();
    addTearDown(events.close);
    final client = _FakeClient([_n('a')]);
    final container = _container(client, events: events.stream);
    await container.read(savedServersProvider.future);
    container.listen(notificationInboxProvider, (_, _) {});
    await container.read(notificationInboxProvider.future);
    client.items = [_n('c'), _n('b'), _n('a')];
    for (var i = 0; i < 2; i++) {
      events.add(
        WsEvent(
          type: 'notification.posted',
          ts: DateTime.utc(2026, 12, 16),
          seq: i,
          payload: const {'id': 'b', 'severity': 'warning'},
        ),
      );
    }
    await Future<void>.delayed(kNotificationPostedSettle * 2);
    expect(container.read(notificationInboxProvider).value, hasLength(3));
    expect(client.reads, 2, reason: 'the first read and one for the burst');
  });

  test('the list is read again when the link comes back', () async {
    final link = StreamController<WsConnectionState>();
    addTearDown(link.close);
    final client = _FakeClient([_n('a')]);
    final container = _container(client, link: link.stream);
    await container.read(savedServersProvider.future);
    container.listen(notificationInboxProvider, (_, _) {});
    await container.read(notificationInboxProvider.future);
    link.add(WsConnectionState.connected);
    await pumpEventQueue();
    expect(client.reads, 1, reason: 'this is the link of the first read');
    client.items = [_n('b'), _n('a')];
    link
      ..add(WsConnectionState.reconnecting)
      ..add(WsConnectionState.connected);
    await pumpEventQueue();
    expect(container.read(notificationInboxProvider).value, hasLength(2));
  });

  // The rig had 57 waiting the first time this ran. One page of 50 would have
  // shown 50 and told the user "50 unread" — wrong by seven.
  test('more than one page still counts every unread', () async {
    final client = _FakeClient(
        List.generate(57, (i) => _n('n$i')))
      ..paginate = true;
    final container = _container(client);
    await container.read(savedServersProvider.future);
    final items = await container.read(notificationInboxProvider.future);
    expect(items, hasLength(57));
    expect(container.read(unreadNotificationCountProvider), 57);
    expect(container.read(notificationInboxProvider.notifier).truncated, isFalse);
  });

  test('an absurd backlog stops at a limit and admits it', () async {
    final client = _FakeClient(List.generate(900, (i) => _n('n$i')))
      ..paginate = true;
    final container = _container(client);
    await container.read(savedServersProvider.future);
    final items = await container.read(notificationInboxProvider.future);
    expect(items, hasLength(500), reason: '10 pages of 50, then it stops');
    expect(container.read(notificationInboxProvider.notifier).truncated, isTrue);
  });

  test('severity and category survive the wire', () {
    final parsed = AraNotification.fromJson(const {
      'id': 'x',
      'posted_utc': '2026-08-02T03:00:00Z',
      'severity': 'critical',
      'category': 'safety',
      'title': 'Clouds rolled in',
      'message': 'The run was parked.',
      'read': false,
      'dismissed': false,
    });
    expect(parsed.severity, NotificationSeverity.critical);
    expect(parsed.category, NotificationCategory.safety);
    expect(parsed.postedUtc.isUtc, isFalse, reason: 'shown in local time');
  });

  test('#1138 the related entity survives the wire and a markRead copy', () {
    final parsed = AraNotification.fromJson(const {
      'id': 'x',
      'posted_utc': '2026-10-13T03:30:00Z',
      'severity': 'warning',
      'category': 'safety',
      'title': 'Unattended shutdown executed',
      'message': 'put to bed',
      'read': false,
      'dismissed': false,
      'related_entity_type': 'sequence',
      'related_entity_id': 'seq-1',
    });
    expect(parsed.relatedEntityType, 'sequence');
    expect(parsed.relatedEntityId, 'seq-1');
    final read = parsed.copyWith(read: true);
    expect(read.relatedEntityType, 'sequence');
    expect(read.relatedEntityId, 'seq-1');
    expect(AraNotification.fromJson(const {'id': 'y'}).relatedEntityId, isNull);
  });

  test('an unknown severity from a newer server degrades to info', () {
    final parsed = AraNotification.fromJson(const {
      'id': 'x',
      'posted_utc': '2026-08-02T03:00:00Z',
      'severity': 'apocalyptic',
      'category': 'wormhole',
      'title': 't',
      'message': 'm',
    });
    expect(parsed.severity, NotificationSeverity.info);
    expect(parsed.category, NotificationCategory.software);
  });

  test('a failed read of the inbox keeps the list (#2502)', () async {
    final client = _FakeClient([_n('n1')]);
    final container = ProviderContainer(overrides: [
      notificationsApiProvider.overrideWithValue(client),
      wsEventsProvider.overrideWith((ref) => const Stream.empty()),
      wsConnectionStateProvider.overrideWith((ref) => const Stream.empty()),
    ]);
    addTearDown(container.dispose);
    container.listen(notificationInboxProvider, (_, _) {});
    await container.read(notificationInboxProvider.future);
    client.failReads = true;
    await container.read(notificationInboxProvider.notifier).refresh();
    final inbox = container.read(notificationInboxProvider);
    expect(inbox.hasError, isFalse);
    expect(inbox.value?.map((n) => n.id), ['n1']);
  });

  test('a failed read of the inbox is tried again while the link is up', () => fakeAsync((time) {
    final client = _FakeClient([_n('n1')]);
    final link = StreamController<WsConnectionState>.broadcast();
    final container = ProviderContainer(overrides: [
      notificationsApiProvider.overrideWithValue(client),
      wsEventsProvider.overrideWith((ref) => const Stream.empty()),
      wsConnectionStateProvider.overrideWith((ref) => link.stream),
    ]);
    container.listen(notificationInboxProvider, (_, _) {});
    link.add(WsConnectionState.connected);
    time.elapse(Duration.zero);
    void failARead() {
      client.failReads = true;
      unawaited(container.read(notificationInboxProvider.notifier).refresh());
      time.elapse(Duration.zero);
    }

    // All within a minute: the inbox reads by itself after that.
    failARead();
    client
      ..failReads = false
      ..items = [_n('n1'), _n('n2')];
    final asked = client.reads;
    time.elapse(kRigReadRetry - const Duration(milliseconds: 1));
    expect(client.reads, asked, reason: 'Riverpod asks no second time of its own');
    time.elapse(const Duration(milliseconds: 1));
    expect(client.reads, asked + 1);
    expect(container.read(notificationInboxProvider).value, hasLength(2));

    client.readError = rigAnswers(503);
    failARead();
    final busy = client.reads;
    time.elapse(kRigReadRetry);
    expect(client.reads, busy + 1, reason: 'a rig in trouble can answer later');
    client.readError = rigAnswers(403);
    failARead();
    final refused = client.reads;
    time.elapse(kRigReadRetry);
    expect(client.reads, refused, reason: 'a later try is refused too');
    client.readError = rigNoAnswer;

    failARead();
    link.add(WsConnectionState.reconnecting);
    time.elapse(Duration.zero);
    final reads = client.reads;
    time.elapse(kRigReadRetry);
    expect(client.reads, reads, reason: 'no link: nobody to ask');

    link.add(WsConnectionState.connected);
    time.elapse(Duration.zero);
    container.dispose();
    expect(time.pendingTimers, isEmpty);
  }));
}
