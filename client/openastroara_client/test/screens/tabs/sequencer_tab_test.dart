import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/sequence_node.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/screens/tabs/sequencer_tab.dart';
import 'package:openastroara/widgets/sky_atlas/session_plan_dialog.dart';
import 'package:openastroara/models/sequence/sequence_share_export.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/sequencer/sequence_editor_tree.dart';
import 'package:openastroara/widgets/sequencer/sequence_field_editor.dart';
import 'package:openastroara/widgets/sequencer/sequencer_palette.dart';
import 'package:openastroara/widgets/sequencer/sequencer_toolbar.dart';

// A body whose single child is a Take Exposure, so the tree renders a row the
// test can see — and the root Name carries the id to prove the right load.
Map<String, dynamic> _bodyFor(String id) => {
      r'$type':
          'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
      'Name': 'Seq $id',
      'Items': {
        r'$type': itemsWrapperType,
        r'$values': [
          (instructionForType(
                      'OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure, OpenAstroAra.Sequencer') ??
                  (throw StateError('TakeExposure missing from the catalog')))
              .build(),
        ],
      },
    };

/// What Tab would give the keyboard: the row, tile or button that [of] is in.
FocusNode _focusOf(WidgetTester tester, Finder of) =>
    Focus.of(tester.element(of));

Finder _inTree(Finder what) =>
    find.descendant(of: find.byType(SequenceEditorTree), matching: what);
final _row = _inTree(find.text('Take Exposure'));
final _otherRow = _inTree(find.text('Seq seq-d'));
final _tile = find.descendant(
    of: find.byType(SequencerPalette), matching: find.byType(InkWell)).first;

class _FakeClient implements SequenceClient {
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
  @override
  Future<SequenceDetail> setRunFields(String id, List<FieldChange> changes,
          {String? baseModifiedUtc}) =>
      throw UnimplementedError();

  @override
  Future<String> decideAutoFlats(String id,
          {required String choice, required bool remember}) =>
      throw UnimplementedError();
  @override
  Future<bool> deleteSequence(String id) => throw UnimplementedError();
  @override
  Future<SequenceValidationResult> validate(Map<String, dynamic> body) async =>
      const SequenceValidationResult(valid: true);
  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      SequenceDetail(id: id, name: id, body: _bodyFor(id));
  @override
  Future<SequenceDetail> updateSequence(String id,
          {String? name, String? description, Map<String, dynamic>? body}) async =>
      SequenceDetail(id: id, name: name ?? id, description: description, body: body ?? const {});
  @override
  Future<SequenceNode> getSequence(String id) async =>
      SequenceNode(id: 'root', kind: SequenceNodeKind.root, displayName: 'Loaded $id');
  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => null;
  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async => const SequencePage(items: []);
  @override
  Future<String> start(String id) async => 'op';
  @override
  Future<String> pause(String id) async => 'op';
  @override
  Future<String> pauseAfterFrame(String id) async => 'op';
  @override
  Future<String> resumeAtCameraAngle(String id) =>
      throw UnimplementedError();
  @override
  Future<String> resume(String id,
          {bool recenter = true, bool refocus = false}) async => 'op';
  @override
  Future<String> skipTarget(String id) => throw UnimplementedError();
  @override
  Future<Map<String, List<int>>?> getPlanFrames(String id) async => null;
  @override
  Future<String> skipCurrent(String id) async => 'op';
  @override
  Future<String> abort(String id) async => 'op';
  @override
  Future<String> stop(String id) async => 'op';
  @override
  Future<SequenceShareExport> exportShare(String id) async => throw UnimplementedError();
  @override
  Future<List<SequenceTemplate>> listTemplates() async => const [];
  @override
  Future<String> instantiateTemplate(String t, String n) async => 'new-seq';
  @override
  Future<String> create(String name, Map<String, dynamic> body,
          {String? description, String? idempotencyKey}) async =>
      'new-seq';
  @override
  void close() {}
}

/// getSequenceDetail returns a future the test completes by hand (keyed by id),
/// so a concurrent-load race can be ordered deterministically.
class _ControllableClient extends _FakeClient {
  final Map<String, Completer<SequenceDetail>> calls = {};
  @override
  Future<SequenceDetail> getSequenceDetail(String id) {
    final c = Completer<SequenceDetail>();
    calls[id] = c;
    return c.future;
  }
}

class _ThrowingClient extends _FakeClient {
  @override
  Future<SequenceDetail> getSequenceDetail(String id) async =>
      throw Exception('boom');
}

/// Throws on the first call (transient failure), succeeds afterwards.
class _FlakyOnceClient extends _FakeClient {
  int calls = 0;
  @override
  Future<SequenceDetail> getSequenceDetail(String id) async {
    calls++;
    if (calls == 1) throw Exception('transient');
    return SequenceDetail(id: id, name: id, body: _bodyFor(id));
  }
}

String? _loadedId(ProviderContainer c) => c.read(sequenceEditorProvider)?.id;

void main() {
  testWidgets('#1154 the zero state\'s Plan tonight opens the session planner, not just the Planning tab', (tester) async {
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(_FakeClient()),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SequencerTab())),
    ));
    expect(find.text('Plan tonight'), findsOneWidget);
    await tester.tap(find.text('Plan tonight'));
    await tester.pumpAndSettle();
    expect(find.byType(SessionPlanDialog), findsOneWidget);
  });

  testWidgets('a live-edit event does not drop unsaved setting edits',
      (tester) async {
    // #2168 — typed 180 s while paused; another edit's (or this client's own)
    // run_items_changed reload would have put the old 5 s back.
    final ws = StreamController<WsEvent>.broadcast();
    addTearDown(ws.close);
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(_FakeClient()),
      wsEventsProvider.overrideWith((ref) => ws.stream),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SequencerTab())),
    ));
    container.read(selectedSequenceIdProvider.notifier).select('seq-1');
    await tester.pumpAndSettle();
    container
        .read(sequenceEditorProvider.notifier)
        .setNodeField(const [0], 'ExposureTime', 180.0);

    ws.add(WsEvent(
        type: 'sequence.run_items_changed',
        ts: DateTime.utc(2026, 11, 21),
        seq: 1,
        payload: const {'sequence_id': 'seq-1', 'op': 'add'}));
    await tester.pumpAndSettle();

    final s = container.read(sequenceEditorProvider)!;
    expect(s.isDirty, isTrue);
    expect(nodeAt(s.body, const [0])!['ExposureTime'], 180.0);
  });

  testWidgets('selecting a sequence loads its body into the editor', (tester) async {
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(_FakeClient()),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SequencerTab())),
    ));

    // Nothing loaded before selection.
    expect(_loadedId(container), isNull);
    // S6: with nothing loaded the tab shows the inviting zero state, not the
    // bare tree placeholder.
    expect(find.text("Ready to build tonight's run"), findsOneWidget);

    container.read(selectedSequenceIdProvider.notifier).select('seq-42');
    await tester.pumpAndSettle();

    // The tab fetched the body, loaded the editor, and the tree renders it.
    expect(_loadedId(container), 'seq-42');
    expect(find.text('Seq seq-42'), findsOneWidget); // root row (tree only)
    // 'Take Exposure' now appears twice: the palette tile + the loaded tree row.
    expect(find.text('Take Exposure'), findsNWidgets(2));
  });

  testWidgets('a stale load response does not clobber a newer selection',
      (tester) async {
    final client = _ControllableClient();
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(client),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SequencerTab())),
    ));

    container.read(selectedSequenceIdProvider.notifier).select('seq-1');
    await tester.pump();
    container.read(selectedSequenceIdProvider.notifier).select('seq-2');
    await tester.pump();

    // Newer (seq-2) resolves first, then the stale seq-1.
    client.calls['seq-2']!.complete(SequenceDetail(id: 'seq-2', body: _bodyFor('seq-2')));
    client.calls['seq-1']!.complete(SequenceDetail(id: 'seq-1', body: _bodyFor('seq-1')));
    await tester.pumpAndSettle();

    expect(_loadedId(container), 'seq-2'); // seq-1 stale, must not overwrite
  });

  testWidgets('a stale load FAILURE shows no SnackBar and keeps the selection',
      (tester) async {
    final client = _ControllableClient();
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(client),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SequencerTab())),
    ));

    container.read(selectedSequenceIdProvider.notifier).select('seq-1');
    await tester.pump();
    container.read(selectedSequenceIdProvider.notifier).select('seq-2');
    await tester.pump();

    client.calls['seq-2']!.complete(SequenceDetail(id: 'seq-2', body: _bodyFor('seq-2')));
    await tester.pumpAndSettle();
    client.calls['seq-1']!.completeError(Exception('late failure'));
    await tester.pumpAndSettle();

    expect(find.textContaining("Couldn't load the sequence"), findsNothing);
    expect(container.read(selectedSequenceIdProvider), 'seq-2');
    expect(_loadedId(container), 'seq-2');
  });

  testWidgets('loads a sequence already selected when the tab mounts',
      (tester) async {
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(_FakeClient()),
    ]);
    addTearDown(container.dispose);
    container.read(selectedSequenceIdProvider.notifier).select('seq-7');

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SequencerTab())),
    ));
    await tester.pumpAndSettle();

    expect(_loadedId(container), 'seq-7');
  });

  testWidgets('a load failure shows a SnackBar', (tester) async {
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(_ThrowingClient()),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SequencerTab())),
    ));
    container.read(selectedSequenceIdProvider.notifier).select('seq-x');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.textContaining("Couldn't load the sequence"), findsOneWidget);
  });

  testWidgets('no client (disconnected) shows the SnackBar too', (tester) async {
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(null),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SequencerTab())),
    ));
    container.read(selectedSequenceIdProvider.notifier).select('seq-x');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.textContaining("Couldn't load the sequence"), findsOneWidget);
  });

  testWidgets('a failed load can be retried by re-selecting the sequence',
      (tester) async {
    final container = ProviderContainer(overrides: [
      sequenceApiProvider.overrideWithValue(_FlakyOnceClient()),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SequencerTab())),
    ));

    container.read(selectedSequenceIdProvider.notifier).select('seq-r');
    await tester.pumpAndSettle();
    expect(container.read(selectedSequenceIdProvider), isNull); // cleared on fail

    container.read(selectedSequenceIdProvider.notifier).select('seq-r');
    await tester.pumpAndSettle();
    expect(_loadedId(container), 'seq-r'); // retry succeeded
  });

  // The bug this PR fixes: Delete/Backspace inside an inspector field used to
  // delete the whole instruction instead of a character, because
  // CallbackShortcuts always consumes a key it matched.
  group('Delete/Backspace vs the field editor', () {
    Future<ProviderContainer> pumpLoaded(WidgetTester tester) async {
      // The tab renders the tree AND the inspector side by side once a node is
      // selected; the default 800x600 test surface overflows.
      await tester.binding.setSurfaceSize(const Size(1600, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeClient()),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SequencerTab())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-d');
      await tester.pumpAndSettle();
      // Select the single Take Exposure child so there's something to delete.
      container.read(sequenceEditorProvider.notifier).select(const [0]);
      await tester.pumpAndSettle();
      return container;
    }

    int childCount(ProviderContainer c) =>
        childrenOf(c.read(sequenceEditorProvider)!.body).length;

    // Focus each kind of inspector field in turn: the old guard only
    // recognised EditableText, so a focused dropdown or switch let Delete
    // fall through and remove the whole instruction.
    for (final (label, matcher) in <(String, Finder)>[
      ('a text field', find.byType(EditableText)),
      ('a dropdown', find.byType(DropdownButton<String>)),
    ]) {
      testWidgets('Delete with $label focused leaves the instruction alone',
          (tester) async {
        final container = await pumpLoaded(tester);
        expect(childCount(container), 1);

        final field = find.descendant(
          of: find.byType(SequenceFieldEditor),
          matching: matcher,
        );
        expect(field, findsWidgets, reason: 'the inspector must show $label');
        await tester.tap(field.first, warnIfMissed: false);
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.delete);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pumpAndSettle();

        expect(childCount(container), 1,
            reason: 'editing a field must never delete the instruction');
      });
    }

    testWidgets('Alt+Delete outside the inspector removes nothing',
        (tester) async {
      // Alt+Backspace/Delete is a word-delete elsewhere; it was never bound to
      // removing an instruction.
      final container = await pumpLoaded(tester);
      expect(childCount(container), 1);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();

      expect(childCount(container), 1);
    });

    testWidgets('Delete outside the inspector still removes the selection',
        (tester) async {
      final container = await pumpLoaded(tester);
      expect(childCount(container), 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();

      expect(childCount(container), 0);
    });

    for (final (label, finder) in <(String, Finder)>[
      ('a palette tile',
          find.descendant(of: _tile, matching: find.byType(Text)).first),
      ('a toolbar button',
          find.descendant(
              of: find.byType(SequencerToolbar), matching: find.text('Load'))),
      ("a row's own button", _inTree(find.byIcon(Icons.delete_outline))),
      ('another row of the tree', _otherRow),
    ]) {
      testWidgets('Delete with $label focused leaves the selected step alone (#2465)',
          (tester) async {
        final container = await pumpLoaded(tester);
        final node = _focusOf(tester, finder)..requestFocus();
        await tester.pumpAndSettle();
        expect(node.hasPrimaryFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.delete);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pumpAndSettle();

        expect(childCount(container), 1);
      });
    }

    testWidgets('the arrow keys take the focus with them, and Delete removes the row it is on (#2465)',
        (tester) async {
      final container = await pumpLoaded(tester);
      container.read(sequenceEditorProvider.notifier).select(const []);
      _focusOf(tester, _otherRow).requestFocus();
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(_focusOf(tester, _row).hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(childCount(container), 0);
    });

    testWidgets('Backspace in the palette search edits the query, not the tree',
        (tester) async {
      final container = await pumpLoaded(tester);
      expect(childCount(container), 1);

      final search = find.descendant(
        of: find.byType(SequencerPalette),
        matching: find.byType(TextField),
      );
      await tester.tap(search);
      await tester.enterText(search, 'take ex');
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();

      expect(childCount(container), 1,
          reason: 'searching must never delete the selected instruction');
      expect(tester.widget<EditableText>(find.descendant(
        of: search,
        matching: find.byType(EditableText),
      )).controller.text, 'take e');
    });
  });

  // A shortcut the tab declines must reach the widget that has focus. The tab
  // is wrapped in a recorder Focus: key events bubble UP from the focused node,
  // so anything the tab consumes never arrives — which is exactly the bug
  // (typing a space into an inspector field did nothing, because the tab's
  // Space binding ate it).
  group('inspector typing beats the tab shortcuts', () {
    Future<List<LogicalKeyboardKey>> pumpWithRecorder(
        WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1600, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final seen = <LogicalKeyboardKey>[];
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(_FakeClient()),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Focus(
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent) seen.add(event.logicalKey);
                return KeyEventResult.ignored;
              },
              child: const SequencerTab(),
            ),
          ),
        ),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-k');
      await tester.pumpAndSettle();
      container.read(sequenceEditorProvider.notifier).select(const [0]);
      await tester.pumpAndSettle();

      // Focus a field in the inspector — the "I am typing" state.
      await tester.tap(find.descendant(
        of: find.byType(SequenceFieldEditor),
        matching: find.byType(EditableText),
      ).first);
      await tester.pumpAndSettle();
      seen.clear();
      return seen;
    }

    testWidgets('Space reaches the focused field instead of the run controls',
        (tester) async {
      final seen = await pumpWithRecorder(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(seen, contains(LogicalKeyboardKey.space),
          reason: 'a swallowed space is a space you cannot type');
    });

    testWidgets('arrow keys reach the focused field (caret movement)',
        (tester) async {
      final seen = await pumpWithRecorder(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(seen, contains(LogicalKeyboardKey.arrowDown));
      expect(seen, contains(LogicalKeyboardKey.arrowUp));
    });

    // A held modifier the binding doesn't name means the key belongs to
    // someone else — the SingleActivators these replaced fired only with every
    // unnamed modifier up. Shift+↑ is a selection idiom; Alt+Backspace deletes
    // a word.
    for (final (name, modifier) in <(String, LogicalKeyboardKey)>[
      ('Shift', LogicalKeyboardKey.shiftLeft),
      ('Alt', LogicalKeyboardKey.altLeft),
    ]) {
      testWidgets('$name + a shortcut key is not that shortcut',
          (tester) async {
        final seen = await pumpWithRecorder(tester);
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.sendKeyUpEvent(modifier);
        await tester.pumpAndSettle();
        expect(seen, contains(LogicalKeyboardKey.arrowDown));
        expect(seen, contains(LogicalKeyboardKey.space));
        expect(seen, contains(LogicalKeyboardKey.backspace));
      });
    }

    testWidgets("undo reaches the field's own undo, not the tree's",
        (tester) async {
      final seen = await pumpWithRecorder(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(seen, contains(LogicalKeyboardKey.keyZ));
    });
  });

  // §Run-redesign S12 — the lifecycle keys (review #864: the riskiest wiring
  // needs coverage: state-dependent gating + the focus guard).
  group('lifecycle keyboard shortcuts', () {
    Future<(ProviderContainer, _RecordingClient)> pumpWithRun(
        WidgetTester tester, SequenceRunState? state) async {
      final client = _RecordingClient(state);
      final container = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(client),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: SequencerTab())),
      ));
      container.read(selectedSequenceIdProvider.notifier).select('seq-1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return (container, client);
    }

    testWidgets('meta-R starts an idle sequence (through the pre-flight)',
        (tester) async {
      final (_, client) = await pumpWithRun(tester, SequenceRunState.idle);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      // §25 flow redesign: with no polar alignment this session, the soft
      // pre-flight confirm intercepts the start — it suggests, never blocks.
      expect(find.text('Not polar aligned — run anyway?'), findsOneWidget);
      await tester.tap(find.text('Run anyway'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Start run'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.calls, contains('start'));
    });

    testWidgets('meta-R while paused offers the §38.10 resume choice',
        (tester) async {
      final (_, paused) = await pumpWithRun(tester, SequenceRunState.paused);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      // The keyboard resume routes through the same dialog as the button.
      expect(find.text('Resume imaging?'), findsOneWidget);
      await tester.tap(find.text('Resume & re-center'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(paused.calls, contains('resume'));
    });

    testWidgets('Space pauses while running', (tester) async {
      final (_, running) = await pumpWithRun(tester, SequenceRunState.running);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(running.calls, contains('pause'));
    });

    testWidgets('Space is a no-op when idle (it must never START a run)',
        (tester) async {
      final (_, client) = await pumpWithRun(tester, SequenceRunState.idle);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.calls, isEmpty);
    });

    testWidgets('Space defers to a focused button instead of pausing',
        (tester) async {
      final (_, client) = await pumpWithRun(tester, SequenceRunState.running);
      // Tab moves primary focus from the tab-level Focus into the first
      // toolbar button; Space must then activate THAT (or nothing), never
      // fire the pause shortcut on top of it (review #864 — the old widget-
      // type check never matched a Material button's internal focus node).
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.calls.where((c) => c == 'pause' || c == 'resume'), isEmpty,
          reason: 'the shortcut must yield while a button owns focus');
    });

    testWidgets('Space on a focused row selects it instead of pausing (#2465)',
        (tester) async {
      final (container, client) = await pumpWithRun(tester, SequenceRunState.running);
      _focusOf(tester, _row).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.calls, isEmpty);
      expect(container.read(sequenceEditorProvider)!.selectedPath, const [0]);
    });

    testWidgets('Space on a focused palette tile adds its step instead of pausing (#2465)',
        (tester) async {
      final (container, client) = await pumpWithRun(tester, SequenceRunState.running);
      _focusOf(tester, find.descendant(of: _tile, matching: find.byType(Text)).first)
          .requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.calls, isEmpty);
      expect(childrenOf(container.read(sequenceEditorProvider)!.body), hasLength(2));
    });

    testWidgets('Space in the palette search types a space instead of pausing',
        (tester) async {
      final (_, client) = await pumpWithRun(tester, SequenceRunState.running);
      final search = find.descendant(
        of: find.byType(SequencerPalette),
        matching: find.byType(TextField),
      );
      await tester.tap(search);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.calls.where((c) => c == 'pause' || c == 'resume'), isEmpty,
          reason: 'searching must never pause a running sequence');
    });
  });
}

/// [_FakeClient] with a pinned run state and recorded lifecycle calls, for the
/// keyboard-shortcut tests.
class _RecordingClient extends _FakeClient {
  _RecordingClient(this._state);
  final SequenceRunState? _state;
  final List<String> calls = [];
  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => _state == null
      ? null
      : SequenceRunStateInfo(
          state: _state, instructionsCompleted: 0, instructionsTotal: 0);
  @override
  Future<String> start(String id) async {
    calls.add('start');
    return 'op';
  }

  @override
  Future<String> pause(String id) async {
    calls.add('pause');
    return 'op';
  }

  @override
  Future<String> resume(String id,
          {bool recenter = true, bool refocus = false}) async {
    calls.add('resume');
    return 'op';
  }
}
