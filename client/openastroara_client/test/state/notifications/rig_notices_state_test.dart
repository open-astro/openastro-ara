import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/notifications_api.dart';
import 'package:openastroara/state/alarm/local_emergency_stop_state.dart';
import 'package:openastroara/state/notifications/notifications_state.dart';
import 'package:openastroara/state/notifications/rig_notices_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/session/session_summary_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/util/session_summary.dart';

final _now = DateTime(2026, 12, 16, 2);

AraNotification _n(
  String id, {
  String? condition,
  NotificationSeverity severity = NotificationSeverity.warning,
  Duration age = const Duration(minutes: 5),
  bool read = false,
  String? title,
}) => AraNotification(
  id: id,
  postedUtc: _now.subtract(age),
  severity: severity,
  category: NotificationCategory.equipment,
  title: title ?? 'Title $id',
  message: 'Message',
  read: read,
  dismissed: false,
  relatedEntityType: condition == null ? null : 'condition',
  relatedEntityId: condition,
);

/// The inbox as the rig serves it; a test puts in what comes next.
class _Inbox extends NotificationInboxNotifier {
  _Inbox(this.first);
  final List<AraNotification>? first;
  final read = <String>[];

  @override
  Future<List<AraNotification>?> build() async => first;

  void now(List<AraNotification> items) => state = AsyncData(items);
  void fail() => state = AsyncError(StateError('no rig'), StackTrace.empty);

  @override
  Future<void> markRead(String id) async {
    read.add(id);
    now([
      for (final n in state.value!) n.id == id ? n.copyWith(read: true) : n,
    ]);
  }
}

class _Summary extends SessionSummaryNotifier {
  @override
  Future<SessionSummary?> build() async => null;

  void now(SessionSummary? s) => state = AsyncData(s);
}

void main() {
  late _Inbox inbox;
  late _Summary summary;
  late StreamController<WsEvent> ws;
  late ProviderContainer c;

  Future<void> start([List<AraNotification> first = const []]) async {
    inbox = _Inbox(first);
    summary = _Summary();
    ws = StreamController<WsEvent>();
    c = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(
          const AraServer(hostname: 'h', port: 5555),
        ),
        notificationInboxProvider.overrideWith(() => inbox),
        sessionSummaryProvider.overrideWith(() => summary),
        wsEventsProvider.overrideWith((ref) => ws.stream),
        rigNoticesClockProvider.overrideWithValue(() => _now),
      ],
    );
    addTearDown(c.dispose);
    addTearDown(ws.close);
    c.listen(rigNoticesProvider, (_, _) {});
    await pumpEventQueue();
  }

  List<String> open() => [
    for (final p in c.read(rigNoticesProvider)) p.lead.id,
  ];

  Future<void> meridianEvent() async {
    ws.add(
      WsEvent(
        type: 'telescope.limit_reached',
        ts: _now,
        seq: 1,
        payload: const {},
      ),
    );
    await pumpEventQueue();
  }

  test('an unread warning or worse is a notice; info and read ones are not', () async {
    await start([
      _n('warning'),
      _n('critical', severity: NotificationSeverity.critical),
      _n('info', severity: NotificationSeverity.info),
      _n('read', read: true),
    ]);
    expect(open(), unorderedEquals(['warning', 'critical']));
  });

  test('a notice older than a day waits in the list; one that arrives now always shows', () async {
    await start([_n('old', age: const Duration(days: 2)), _n('tonight')]);
    expect(open(), ['tonight']);
    // A rig with no clock posts with an old date.
    inbox.now([
      _n('old', age: const Duration(days: 2)),
      _n('tonight'),
      _n('bad clock', age: const Duration(days: 9000)),
    ]);
    expect(open(), unorderedEquals(['tonight', 'bad clock']));
  });

  test('the newest word about a device takes the place of those before it', () async {
    await start([_n('lost', condition: 'fault.camera')]);
    expect(open(), ['lost']);

    final gone = _n('not back', condition: 'fault.camera', age: const Duration(minutes: 3));
    inbox.now([gone, _n('lost', condition: 'fault.camera')]);
    expect(open(), ['not back']);

    // Closed in the list: the older word does not come back.
    inbox.now([_n('lost', condition: 'fault.camera')]);
    expect(open(), isEmpty);
  });

  test('"recovered" takes the warning back', () async {
    await start([_n('lost', condition: 'fault.camera')]);
    inbox.now([
      _n(
        'back',
        condition: 'fault.camera',
        severity: NotificationSeverity.info,
        age: Duration.zero,
      ),
      _n('lost', condition: 'fault.camera'),
    ]);
    expect(open(), isEmpty);
  });

  test('the same words twice are one notice', () async {
    await start([
      _n('b', title: 'A plan step failed', age: const Duration(minutes: 1)),
      _n('a', title: 'A plan step failed'),
    ]);
    expect(open(), ['b']);
  });

  test('what Simple already asks from the live state is not told twice', () async {
    await start([
      _n('dew', condition: 'dew_formation'),
      _n('calibration', condition: 'guider.calibration.failed'),
      _n('filter', condition: 'filter_wheel.manual_swap'),
    ]);
    expect(open(), isEmpty);
  });

  test('a meridian stop the app showed live is not told twice; the next one it missed is', () async {
    await start();
    await meridianEvent();
    inbox.now([_n('first', condition: 'mount.meridian_limit')]);
    expect(open(), isEmpty);

    inbox.now([
      _n('second', condition: 'mount.meridian_limit', age: Duration.zero),
      _n('first', condition: 'mount.meridian_limit'),
    ]);
    expect(open(), ['second']);
  });

  test('a replayed meridian event after the list takes the notice back', () async {
    await start([_n('stop', condition: 'mount.meridian_limit')]);
    expect(open(), ['stop']);
    await meridianEvent();
    expect(open(), isEmpty);
  });

  test("this device's own Emergency Stop says itself what it did", () async {
    await start();
    inbox.now([
      _n('by another', condition: 'safety.emergency_stop'),
    ]);
    expect(open(), ['by another']);

    c.read(localEmergencyStopProvider.notifier).pressed();
    inbox.now([
      _n('mine', condition: 'safety.emergency_stop', age: Duration.zero),
    ]);
    expect(open(), isEmpty);
  });

  test("the morning message covers the night's notices, also after OK", () async {
    final night = [
      _n('drift', age: const Duration(hours: 1)),
      _n('cloud', age: const Duration(hours: 3)),
    ];
    final before = _n('before the run', age: const Duration(hours: 9));
    await start([...night, before]);
    expect(open(), hasLength(3));

    summary.now(
      SessionSummary(
        sequenceId: 's',
        runId: 'r',
        sequenceName: 'M81',
        state: SequenceRunState.completed,
        startedUtc: _now.subtract(const Duration(hours: 8)),
        incidents: night,
      ),
    );
    expect(open(), ['before the run']);
    summary.now(null);
    expect(open(), ['before the run']);
  });

  test('what the morning message does not list still shows', () async {
    final told = _n('told', age: const Duration(hours: 1));
    await start([told, _n('not told', age: const Duration(hours: 2))]);
    summary.now(
      SessionSummary(
        sequenceId: 's',
        runId: 'r',
        sequenceName: 'M81',
        state: SequenceRunState.completed,
        startedUtc: _now.subtract(const Duration(hours: 8)),
        incidents: [told],
      ),
    );
    expect(open(), ['not told']);
  });

  test('more than three become one notice that names the worst', () async {
    await start([
      _n('a', age: const Duration(minutes: 1)),
      _n('b', age: const Duration(minutes: 2)),
      _n('worst', severity: NotificationSeverity.critical),
      _n('c', age: const Duration(minutes: 3)),
    ]);
    final notice = c.read(rigNoticesProvider).single;
    expect(notice.kind, RigNoticeKind.several);
    expect(notice.items, hasLength(4));
    expect(notice.lead.id, 'worst');
  });

  test('closing a notice marks it read for every device and keeps it closed', () async {
    await start([
      _n('not back', condition: 'fault.camera', age: const Duration(minutes: 1)),
      _n('lost', condition: 'fault.camera'),
    ]);
    await c
        .read(rigNoticesProvider.notifier)
        .close(c.read(rigNoticesProvider).single);
    expect(open(), isEmpty);
    expect(inbox.read, unorderedEquals(['not back', 'lost']));

    // The rig did not take it: the list says unread again, the pill stays away.
    inbox.now([_n('not back', condition: 'fault.camera')]);
    expect(open(), isEmpty);
  });

  test('closing several leaves the ones it did not name unread in the list', () async {
    await start([for (final id in ['a', 'b', 'c', 'd']) _n(id)]);
    final notice = c.read(rigNoticesProvider).single;
    await c.read(rigNoticesProvider.notifier).close(notice);
    expect(open(), isEmpty);
    expect(inbox.read, [notice.lead.id]);
    expect(c.read(unreadNotificationCountProvider), 3);
  });

  test('a notice read on another device goes; a failed poll changes nothing', () async {
    await start([_n('a'), _n('b')]);
    inbox.fail();
    await pumpEventQueue();
    expect(open(), unorderedEquals(['a', 'b']));
    inbox.now([_n('a', read: true), _n('b')]);
    expect(open(), ['b']);
  });
}
