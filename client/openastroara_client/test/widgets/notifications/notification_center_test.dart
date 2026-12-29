import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/cursor_page.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/notifications_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/notifications/notifications_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/widgets/notifications/notification_center.dart';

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

class _FakeClient implements NotificationsClient {
  _FakeClient(this.items);
  List<AraNotification> items;
  final List<String> dismissed = <String>[];

  @override
  Future<CursorPage<AraNotification>> list({
    int limit = 50,
    String? cursor,
    bool? unreadOnly,
  }) async =>
      CursorPage(items: items, nextCursor: null, hasMore: false);

  @override
  Future<AraNotification?> markRead(String id) async => null;

  @override
  Future<AraNotification?> dismiss(String id, {String? reason}) async {
    dismissed.add(id);
    items = items.where((n) => n.id != id).toList();
    return null;
  }

  @override
  void close() {}
}

AraNotification _n(String id,
        {required String title,
        bool read = false,
        NotificationSeverity severity = NotificationSeverity.warning,
        String message = 'It could not find a star after three tries.',
        Duration age = const Duration(minutes: 4)}) =>
    AraNotification(
      id: id,
      postedUtc: DateTime.now().subtract(age),
      severity: severity,
      category: NotificationCategory.equipment,
      title: title,
      message: message,
      read: read,
      dismissed: false,
    );

Future<void> _pump(WidgetTester tester, _FakeClient client) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      savedServerServiceProvider.overrideWithValue(
          _FakeSavedServerService(const [AraServer(hostname: 'h', port: 5555)])),
      notificationsApiFactoryProvider.overrideWithValue((_) => client),
    ],
    child: const MaterialApp(
      home: Scaffold(appBar: null, body: Center(child: NotificationBell())),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the bell stays quiet when nothing is waiting', (tester) async {
    await _pump(tester, _FakeClient(const []));
    expect(find.byIcon(Icons.notifications_none), findsOneWidget);
    expect(find.text('1'), findsNothing);
  });

  testWidgets('unread count rides on the bell', (tester) async {
    await _pump(
        tester,
        _FakeClient([
          _n('a', title: 'Guider gave up'),
          _n('b', title: 'Disk nearly full', read: true),
        ]));
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('an empty inbox says so instead of showing a blank list',
      (tester) async {
    await _pump(tester, _FakeClient(const []));
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(find.text("You're all caught up."), findsOneWidget);
  });

  testWidgets('opening the bell lists what happened, newest wording intact',
      (tester) async {
    await _pump(tester, _FakeClient([_n('a', title: 'Guider gave up')]));
    await tester.tap(find.byType(IconButton).first);
    await tester.pumpAndSettle();
    expect(find.text('Guider gave up'), findsOneWidget);
    expect(find.textContaining('Equipment · 4 minutes ago'), findsOneWidget);
  });

  testWidgets('the list says why the mount stopped at the meridian limit', (
    tester,
  ) async {
    // As MeridianStopWatch posts it.
    const why =
        'Tracking stopped 10 min before the meridian (meridian flip off). Plan '
        "paused. Ara didn't move the mount. Skip this target, or wait until it is "
        'past the meridian. Then resume the plan.';
    await _pump(
      tester,
      _FakeClient([
        _n(
          'a',
          title: 'Meridian limit reached: tracking stopped',
          severity: NotificationSeverity.critical,
          message: why,
        ),
      ]),
    );
    await tester.tap(find.byType(IconButton).first);
    await tester.pumpAndSettle();
    expect(
      find.text('Meridian limit reached: tracking stopped'),
      findsOneWidget,
    );
    expect(find.text(why), findsOneWidget);
  });

  testWidgets('dismiss appears when you reach for the row, not before',
      (tester) async {
    final client = _FakeClient([_n('a', title: 'Guider gave up')]);
    await _pump(tester, client);
    await tester.tap(find.byType(IconButton).first);
    await tester.pumpAndSettle();

    // At rest the row is just what happened — an unread dot, no controls.
    expect(find.byTooltip('Dismiss'), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Guider gave up')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Dismiss'), findsOneWidget);

    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(client.dismissed, ['a']);
    expect(find.text('Guider gave up'), findsNothing);
    expect(find.text("You're all caught up."), findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'on a touch screen, which has no hover, dismiss is always there',
    (tester) async {
      final client = _FakeClient([_n('a', title: 'Guider gave up')]);
      await _pump(tester, client);
      await tester.tap(find.byType(IconButton).first);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byTooltip('Dismiss')).shortestSide,
        greaterThanOrEqualTo(44),
      );
      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pumpAndSettle();
      expect(client.dismissed, ['a']);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('a backlog reads as a timeline, not one undifferentiated wall',
      (tester) async {
    await _pump(
        tester,
        _FakeClient([
          // Zero age: the default 4 minutes lands on yesterday in the first
          // minutes after midnight, and the TODAY header goes missing.
          _n('a', title: 'Guider gave up', age: Duration.zero),
          _n('b', title: 'Disk nearly full', age: const Duration(days: 1)),
        ]));
    await tester.tap(find.byType(IconButton).first);
    await tester.pumpAndSettle();
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('YESTERDAY'), findsOneWidget);
  });

  test('45 to 59 seconds ago is less than 1 minute ago (#1751)', () {
    final en = l10nFor(const Locale('en'));
    final now = DateTime(2026, 8, 2, 22);
    String ago(int seconds) => relativeTime(en, now.subtract(Duration(seconds: seconds)), now: now);
    expect([ago(44), ago(45), ago(59), ago(60)], ['just now', 'less than 1 minute ago', 'less than 1 minute ago', '1 minute ago']);
  });

  test('45 to 59 seconds ago is not a whole minute in Brazilian Portuguese (#1751)', () {
    final pt = l10nFor(const Locale('pt', 'BR'));
    final now = DateTime(2026, 8, 2, 22);
    String ago(int seconds) => relativeTime(pt, now.subtract(Duration(seconds: seconds)), now: now);
    expect([ago(44), ago(45), ago(59), ago(60)], ['agora mesmo', 'há menos de 1 minuto', 'há menos de 1 minuto', 'há 1 minuto']);
  });

  test('relative time reads the way you would say it', () {
    final l10n = l10nFor(const Locale('en'));
    final now = DateTime(2026, 8, 2, 22);
    expect(relativeTime(l10n, now.subtract(const Duration(seconds: 5)), now: now),
        'just now');
    expect(relativeTime(l10n, now.subtract(const Duration(minutes: 1)), now: now),
        '1 minute ago');
    expect(relativeTime(l10n, now.subtract(const Duration(minutes: 40)), now: now),
        '40 minutes ago');
    expect(relativeTime(l10n, now.subtract(const Duration(hours: 3)), now: now),
        '3 hours ago');
    expect(relativeTime(l10n, now.subtract(const Duration(days: 1)), now: now),
        'yesterday');
    expect(relativeTime(l10n, now.subtract(const Duration(days: 30)), now: now),
        '2026-07-03');
  });
}
