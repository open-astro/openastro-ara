import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/auto_flats_prompt_listener.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';

/// Records the §48 decision call; every other member is unused by the dialog.
class _RecordingClient implements SequenceClient {
  @override
  Future<SequenceDetail> addRunItem(String id,
          {required List<int> parentPath,
          int? index,
          required Map<String, dynamic> item}) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> removeRunItem(String id, List<int> path) =>
      throw UnimplementedError();
  @override
  Future<SequenceDetail> moveRunItem(String id, List<int> path, int newIndex) =>
      throw UnimplementedError();

  String? lastId;
  String? lastChoice;
  bool? lastRemember;
  int calls = 0;

  @override
  Future<String> decideAutoFlats(String id,
      {required String choice, required bool remember}) async {
    calls++;
    lastId = id;
    lastChoice = choice;
    lastRemember = remember;
    return 'accepted';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Prefs extends SimpleModePrefsService {
  _Prefs(this.value);
  bool value;
  @override
  Future<bool> load() async => value;
  @override
  Future<void> save(bool enabled) async => value = enabled;
}

class _FakeSocket {
  final StreamController<dynamic> incoming = StreamController<dynamic>();
  final List<String> sent = <String>[];
  int? closeCode;

  late final WsSocket socket = WsSocket(
    stream: incoming.stream,
    send: sent.add,
    close: () async {
      if (!incoming.isClosed) await incoming.close();
    },
    closeCode: () => closeCode,
  );
}

class _FakeConnector {
  final List<_FakeSocket> legs = <_FakeSocket>[];
  WsSocket connect(Uri url, Map<String, String> headers) {
    final leg = _FakeSocket();
    legs.add(leg);
    return leg.socket;
  }
}

void main() {
  const server = AraServer(hostname: 'host-a', port: 5555);

  Future<(_FakeConnector, _RecordingClient)> pumpListener(
    WidgetTester tester, {
    bool simple = false,
    bool companion = false,
  }) async {
    final conn = _FakeConnector();
    final client = _RecordingClient();
    final stream = WsEventStream(server, connect: conn.connect);
    addTearDown(() => stream.dispose());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          wsEventStreamProvider.overrideWith((ref) {
            stream.connect();
            // Mirror the real provider: tearing the scope down disposes the
            // stream. Without this the stream's connected-link timers outlive
            // the widget tree and the test fails on a pending timer.
            ref.onDispose(() => unawaited(stream.dispose()));
            return stream;
          }),
          sequenceApiProvider.overrideWith((ref) => client),
          simpleModePrefsProvider.overrideWithValue(_Prefs(simple)),
          simpleModeFeaturePrefsProvider.overrideWithValue(_Prefs(simple)),
          companionPlatformProvider.overrideWithValue(TargetPlatform.android),
          companionShortestSideProvider.overrideWithValue(
            companion ? 390 : 800,
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: AutoFlatsPromptListener(child: SizedBox.shrink()),
          ),
        ),
      ),
    );
    await tester.pump();
    return (conn, client);
  }

  void emitPrompt(_FakeConnector conn, {String sequenceId = 'seq-1', int seq = 1}) {
    conn.legs.first.incoming.add(jsonEncode({
      'type': 'sequence.auto_flats_prompt',
      'ts': '2026-01-01T00:00:00Z',
      'seq': seq,
      'payload': {'sequence_id': sequenceId, 'run_id': 'run-1'},
    }));
  }

  group('AutoFlatsPromptListener (§48)', () {
    testWidgets(
        'the prompt event shows the dialog; a remembered panel choice posts the decision',
        (tester) async {
      final (conn, client) = await pumpListener(tester);

      emitPrompt(conn);
      await tester.pump();
      await tester.pump();

      expect(find.text('Capture calibration frames tonight?'), findsOneWidget);
      expect(
        ProviderScope.containerOf(tester.element(find.byType(AutoFlatsPromptListener))).read(simpleMessagesProvider),
        isEmpty,
        reason: 'the full UI asks; it has no pill to show',
      );

      await tester.tap(find.text('Remember my choice (stop asking)'));
      await tester.pump();
      await tester.tap(find.text('Panel flats at end'));
      await tester.pump();

      expect(find.text('Capture calibration frames tonight?'), findsNothing);
      expect(client.lastId, 'seq-1');
      expect(client.lastChoice, 'panel_at_end');
      expect(client.lastRemember, isTrue);
    });

    // Falsified by: auto_flats_prompt_listener.dart build, drop the companionModeProvider term.
    testWidgets('#1774 Companion Mode with both prefs off says not tonight, with no popup', (tester) async {
      final (conn, client) = await pumpListener(tester, companion: true);
      await tester.pump();

      emitPrompt(conn);
      await tester.pump();
      await tester.pump();

      expect(find.text('Capture calibration frames tonight?'), findsNothing);
      expect(client.lastId, 'seq-1');
      expect(client.lastChoice, 'later');
      expect(client.lastRemember, isFalse);
    });

    testWidgets("Simple Mode says not tonight: its flats are per target, in the queue (#1757)", (tester) async {
      final (conn, client) = await pumpListener(tester, simple: true);
      await tester.pump();

      emitPrompt(conn);
      await tester.pump();
      await tester.pump();

      expect(client.lastChoice, 'later');
    });

    testWidgets('the question says that sky flats start by themselves and move the telescope', (tester) async {
      final (conn, _) = await pumpListener(tester);

      emitPrompt(conn);
      await tester.pump();
      await tester.pump();

      expect(
        find.textContaining('When the run ends after sunrise, it is too late for sky flats and Ara does not take them. Otherwise they start by themselves at the next dawn. The telescope moves then.'),
        findsOneWidget,
      );
    });

    testWidgets('in a small window with large text the whole question can be read', (tester) async {
      tester.view
        ..physicalSize = const Size(800, 600)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final (conn, _) = await pumpListener(tester);

      emitPrompt(conn);
      await tester.pumpAndSettle();
      final remember = find.text('Remember my choice (stop asking)');
      await tester.ensureVisible(remember);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: 'nothing is cut off');
      expect(remember.hitTestable(), findsOneWidget);
    });

    testWidgets('"Not tonight" posts later without remember', (tester) async {
      final (conn, client) = await pumpListener(tester);

      emitPrompt(conn);
      await tester.pump();
      await tester.pump();

      await tester.tap(find.text('Not tonight'));
      await tester.pump();

      expect(client.lastChoice, 'later');
      expect(client.lastRemember, isFalse);
    });

    testWidgets('a newer run\'s prompt replaces a stale unanswered dialog',
        (tester) async {
      final (conn, client) = await pumpListener(tester);

      emitPrompt(conn, sequenceId: 'seq-old', seq: 1);
      await tester.pump();
      await tester.pump();
      emitPrompt(conn, sequenceId: 'seq-new', seq: 2);
      await tester.pump();
      await tester.pump();

      // One dialog only — the stale one closed unanswered.
      expect(find.text('Capture calibration frames tonight?'), findsOneWidget);

      await tester.tap(find.text('Sky flats at twilight'));
      await tester.pump();

      expect(client.calls, 1);
      expect(client.lastId, 'seq-new',
          reason: 'the answer must bind to the run that is actually asking');
      expect(client.lastChoice, 'sky_at_twilight');
    });
  });
}
