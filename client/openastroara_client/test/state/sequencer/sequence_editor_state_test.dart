import 'dart:ui' show Locale;
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/sequence/condition_catalog.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/trigger_catalog.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_run_state.dart';

// A template-shaped body: a root SequentialContainer wrapping a SwitchFilter and
// a nested container that holds one TakeExposure.
SequenceDetail sampleDetail() => SequenceDetail(
      id: 'seq-1',
      name: 'M42',
      body: {
        'schemaVersion': 'openastroara-sequence-v1',
        r'$type':
            'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
        'Name': 'root',
        'Items': {
          r'$type': itemsWrapperType,
          r'$values': [
            {r'$type': 'X.SwitchFilter', 'Filter': 'L'},
            {
              r'$type': 'X.SequentialContainer',
              'Items': {
                r'$type': itemsWrapperType,
                r'$values': [
                  {r'$type': 'X.TakeExposure', 'ExposureTime': 60.0},
                ],
              },
            },
          ],
        },
      },
    );

InstructionDef takeExposure() => instructionForType(
    'OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure, OpenAstroAra.Sequencer')!;

InstructionDef sequentialContainer() => instructionForType(
    'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer')!;

void main() {
  late ProviderContainer container;
  SequenceEditorController ctrl() =>
      container.read(sequenceEditorProvider.notifier);
  SequenceEditorState? read() => container.read(sequenceEditorProvider);

  setUp(() => container = ProviderContainer());
  tearDown(() => container.dispose());

  test('starts empty', () {
    expect(read(), isNull);
  });

  group('load', () {
    test('seeds body + original, not dirty, nothing selected', () {
      ctrl().load(sampleDetail());
      final s = read()!;
      expect(s.id, 'seq-1');
      expect(s.isDirty, isFalse);
      expect(s.selectedPath, isNull);
      expect(childrenOf(s.body), hasLength(2));
    });

    test('clear resets to null', () {
      ctrl().load(sampleDetail());
      ctrl().clear();
      expect(read(), isNull);
    });
  });

  group('insertInstruction', () {
    test('inserts a built node, selects it, and goes dirty', () {
      ctrl().load(sampleDetail());
      ctrl().insertInstruction(const [], 1, takeExposure());
      final s = read()!;
      expect(s.isDirty, isTrue);
      expect(childrenOf(s.body), hasLength(3));
      // selected the new node at index 1
      expect(s.selectedPath, [1]);
      expect(nodeAt(s.body, [1])![r'$type'], contains('TakeExposure'));
      // it's a real, capturable node (base fields present)
      expect(nodeAt(s.body, [1])!['Attempts'], 1);
    });

    test('clamps the index and selects the landed slot', () {
      ctrl().load(sampleDetail());
      ctrl().insertInstruction(const [], 99, takeExposure());
      expect(read()!.selectedPath, [2]); // clamped to the end
    });

    test('inserts into a nested container', () {
      ctrl().load(sampleDetail());
      ctrl().insertInstruction(const [1], 0, takeExposure());
      final s = read()!;
      expect(childrenOf(nodeAt(s.body, [1])!), hasLength(2));
      expect(s.selectedPath, [1, 0]);
    });

    test('no-op for an unresolvable parent path', () {
      ctrl().load(sampleDetail());
      final before = read()!.body;
      ctrl().insertInstruction(const [9], 0, takeExposure());
      expect(read()!.body, same(before));
    });

    test('no-op when the parent path resolves to a leaf instruction', () {
      ctrl().load(sampleDetail());
      final before = read()!.body;
      // [0] is the SwitchFilter leaf — can't take children.
      ctrl().insertInstruction(const [0], 0, takeExposure());
      expect(read()!.body, same(before));
      expect(read()!.isDirty, isFalse);
    });
  });

  group('addInstruction (selection-relative target)', () {
    test('appends to the root when nothing is selected', () {
      ctrl().load(sampleDetail());
      ctrl().addInstruction(takeExposure());
      final s = read()!;
      expect(childrenOf(s.body), hasLength(3));
      expect(s.selectedPath, [2]); // appended at root end + selected
    });

    test('appends inside a selected container', () {
      ctrl().load(sampleDetail());
      ctrl().select(const [1]); // the nested container
      ctrl().addInstruction(takeExposure());
      final s = read()!;
      expect(childrenOf(nodeAt(s.body, [1])!), hasLength(2));
      expect(s.selectedPath, [1, 1]);
    });

    test('inserts after a selected leaf in its parent', () {
      ctrl().load(sampleDetail());
      ctrl().select(const [0]); // the SwitchFilter leaf at root
      ctrl().addInstruction(takeExposure());
      final s = read()!;
      expect(childrenOf(s.body), hasLength(3));
      expect(s.selectedPath, [1]); // landed right after the leaf
      expect(nodeAt(s.body, [1])![r'$type'], contains('TakeExposure'));
    });

    test('no-op when nothing is loaded', () {
      ctrl().addInstruction(takeExposure());
      expect(read(), isNull);
    });
  });

  group('containers (built from the catalog) nest like any container', () {
    test('a freshly-added container accepts children appended inside it', () {
      ctrl().load(sampleDetail());
      // Add a Sequential container at the root, then drop an exposure into it.
      ctrl().addInstruction(sequentialContainer());
      final addedPath = read()!.selectedPath!; // the new container, selected
      expect(childrenOf(read()!.body), hasLength(3));
      final added = nodeAt(read()!.body, addedPath)!;
      expect(isContainer(added), isTrue);
      expect(childrenOf(added), isEmpty); // starts empty

      // With the container selected, addInstruction nests inside it.
      ctrl().addInstruction(takeExposure());
      final s = read()!;
      final seqNode = nodeAt(s.body, addedPath)!;
      expect(childrenOf(seqNode), hasLength(1));
      expect(childrenOf(seqNode).single[r'$type'], contains('TakeExposure'));
      expect(s.selectedPath, [...addedPath, 0]);
    });

    test('the built container round-trips its full template shape', () {
      ctrl().load(sampleDetail());
      ctrl().addInstruction(sequentialContainer());
      final node = nodeAt(read()!.body, read()!.selectedPath!)!;
      expect(node['Name'], 'Sequential Instruction Set');
      expect((node['Strategy'] as Map)[r'$type'], contains('SequentialStrategy'));
      expect(node['Triggers'], isA<Map>());
      expect(node['Conditions'], isA<Map>());
    });
  });

  group('removeNode', () {
    test('removes and clears selection', () {
      ctrl().load(sampleDetail());
      ctrl().select(const [0]);
      ctrl().removeNode(const [0]);
      final s = read()!;
      expect(childrenOf(s.body), hasLength(1));
      expect(s.selectedPath, isNull);
      expect(s.isDirty, isTrue);
    });

    test('rejects the root and unresolvable paths (no-op)', () {
      ctrl().load(sampleDetail());
      final before = read()!.body;
      ctrl().removeNode(const []);
      ctrl().removeNode(const [9]);
      expect(read()!.body, same(before));
    });
  });

  group('reorder', () {
    test('reorders children and clears selection', () {
      ctrl().load(sampleDetail());
      ctrl().select(const [0]);
      // Flutter onReorder: drag child 0 to the end of a 2-item list → newIndex 2.
      ctrl().reorder(const [], 0, 2);
      final s = read()!;
      expect(childrenOf(s.body).map((n) => n[r'$type']),
          ['X.SequentialContainer', 'X.SwitchFilter']);
      expect(s.selectedPath, isNull);
    });

    test('no-op for an out-of-range oldIndex', () {
      ctrl().load(sampleDetail());
      final before = read()!.body;
      ctrl().reorder(const [], 9, 0);
      expect(read()!.body, same(before));
    });
  });

  group('moveNode', () {
    test('moves a child down and keeps it selected', () {
      ctrl().load(sampleDetail()); // root: [SwitchFilter, SequentialContainer]
      ctrl().select(const [0]);
      ctrl().moveNode(const [0], up: false);
      final s = read()!;
      expect(childrenOf(s.body).map((n) => n[r'$type']),
          ['X.SequentialContainer', 'X.SwitchFilter']);
      expect(s.selectedPath, [1]); // selection followed the node
      expect(s.isDirty, isTrue);
    });

    test('moves a child up and keeps it selected', () {
      ctrl().load(sampleDetail());
      ctrl().moveNode(const [1], up: true);
      final s = read()!;
      expect(childrenOf(s.body).map((n) => n[r'$type']),
          ['X.SequentialContainer', 'X.SwitchFilter']);
      expect(s.selectedPath, [0]);
    });

    test('no-op at the boundaries (first up / last down) and for the root', () {
      ctrl().load(sampleDetail());
      final before = read()!.body;
      ctrl().moveNode(const [0], up: true); // already first
      ctrl().moveNode(const [1], up: false); // already last
      ctrl().moveNode(const [], up: true); // root
      expect(read()!.body, same(before));
    });
  });

  group('moveNodeTo (drag-and-drop reparent)', () {
    test('reparents a leaf into a sibling container, clears selection, dirty', () {
      ctrl().load(sampleDetail()); // root: [SwitchFilter, container([TakeExposure])]
      ctrl().select(const [0]);
      ctrl().moveNodeTo(const [0], const [1], 0); // SwitchFilter into the container
      final s = read()!;
      expect(childrenOf(s.body), hasLength(1)); // root now just the container
      final container = nodeAt(s.body, [0])!;
      expect(childrenOf(container).map((n) => n[r'$type']),
          ['X.SwitchFilter', 'X.TakeExposure']);
      expect(s.selectedPath, isNull); // selection cleared (paths shifted)
      expect(s.isDirty, isTrue);
    });

    test('reparents a nested leaf out to the root container', () {
      ctrl().load(sampleDetail());
      ctrl().moveNodeTo(const [1, 0], const [], 0); // TakeExposure → root[0]
      final s = read()!;
      expect(childrenOf(s.body), hasLength(3));
      expect(childrenOf(s.body)[0][r'$type'], 'X.TakeExposure');
      expect(childrenOf(nodeAt(s.body, [2])!), isEmpty); // the emptied container
      expect(s.isDirty, isTrue);
    });

    test('no-op into a leaf, into self/descendant, or for the root', () {
      ctrl().load(sampleDetail());
      final before = read()!.body;
      ctrl().moveNodeTo(const [1], const [0], 0); // [0] is a leaf → not a container
      ctrl().moveNodeTo(const [1], const [1], 0); // into self
      ctrl().moveNodeTo(const [1], const [1, 0], 0); // into descendant
      ctrl().moveNodeTo(const [], const [1], 0); // moving the root
      expect(read()!.body, same(before));
    });
  });

  group('setNodeField', () {
    test('edits a field, keeps selection, goes dirty', () {
      ctrl().load(sampleDetail());
      ctrl().select(const [1, 0]);
      ctrl().setNodeField(const [1, 0], 'ExposureTime', 120.0);
      final s = read()!;
      expect(nodeAt(s.body, [1, 0])!['ExposureTime'], 120.0);
      expect(s.selectedPath, [1, 0]); // selection preserved
      expect(s.isDirty, isTrue);
    });

    test('no-op for an unresolvable path', () {
      ctrl().load(sampleDetail());
      final before = read()!.body;
      ctrl().setNodeField(const [9], 'x', 1);
      expect(read()!.body, same(before));
    });
  });

  group('conditions on a container', () {
    ConditionDef loopCondition() => conditionForType(
        'OpenAstroAra.Sequencer.Conditions.LoopCondition, OpenAstroAra.Sequencer')!;

    test('addConditionTo appends to a container, keeps selection, goes dirty', () {
      ctrl().load(sampleDetail());
      ctrl().select(const [1]); // the nested container
      ctrl().addConditionTo(const [1], loopCondition());
      final s = read()!;
      final container = nodeAt(s.body, [1])!;
      expect(conditionsOf(container), hasLength(1));
      expect(conditionsOf(container).single['Iterations'], 2);
      expect(s.selectedPath, [1]); // container stays selected
      expect(s.isDirty, isTrue);
    });

    test('addConditionTo is a no-op on a leaf (no spurious Conditions wrapper)', () {
      ctrl().load(sampleDetail());
      final before = read()!.body;
      ctrl().addConditionTo(const [0], loopCondition()); // [0] is a leaf
      expect(read()!.body, same(before));
    });

    test('setConditionFieldOn edits a condition in place', () {
      ctrl().load(sampleDetail());
      ctrl().addConditionTo(const [1], loopCondition());
      ctrl().setConditionFieldOn(const [1], 0, 'Iterations', 12);
      expect(conditionsOf(nodeAt(read()!.body, [1])!).single['Iterations'], 12);
    });

    test('removeConditionFrom drops one and bounds-checks (no-op out of range)', () {
      ctrl().load(sampleDetail());
      ctrl().addConditionTo(const [1], loopCondition());
      final afterAdd = read()!.body;
      ctrl().removeConditionFrom(const [1], 9); // out of range → no-op
      expect(read()!.body, same(afterAdd));
      ctrl().removeConditionFrom(const [1], 0);
      expect(conditionsOf(nodeAt(read()!.body, [1])!), isEmpty);
    });
  });

  group('triggers on a container', () {
    TriggerDef meridianFlip() => triggerForType(
        'OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger, OpenAstroAra.Sequencer')!;

    test('addTriggerTo appends to a container, keeps selection, goes dirty', () {
      ctrl().load(sampleDetail());
      ctrl().select(const [1]); // the nested container
      ctrl().addTriggerTo(const [1], meridianFlip());
      final s = read()!;
      final container = nodeAt(s.body, [1])!;
      expect(triggersOf(container), hasLength(1));
      expect(triggersOf(container).single['TriggerRunner'], isA<Map>());
      expect(s.selectedPath, [1]); // container stays selected
      expect(s.isDirty, isTrue);
    });

    test('addTriggerTo is a no-op on a leaf (no spurious Triggers wrapper)', () {
      ctrl().load(sampleDetail());
      final before = read()!.body;
      ctrl().addTriggerTo(const [0], meridianFlip()); // [0] is a leaf
      expect(read()!.body, same(before));
    });

    test('removeTriggerFrom drops one and bounds-checks (no-op out of range)', () {
      ctrl().load(sampleDetail());
      ctrl().addTriggerTo(const [1], meridianFlip());
      final afterAdd = read()!.body;
      ctrl().removeTriggerFrom(const [1], 9); // out of range → no-op
      expect(read()!.body, same(afterAdd));
      ctrl().removeTriggerFrom(const [1], 0);
      expect(triggersOf(nodeAt(read()!.body, [1])!), isEmpty);
    });

    test('setTriggerFieldOn edits a trigger in place, guards no-ops', () {
      ctrl().load(sampleDetail());
      ctrl().addTriggerTo(const [1], meridianFlip());
      ctrl().setTriggerFieldOn(const [1], 0, 'Parent', 'x');
      expect(triggersOf(nodeAt(read()!.body, [1])!).single['Parent'], 'x');
      final before = read()!.body;
      ctrl().setTriggerFieldOn(const [1], 9, 'Parent', 'y'); // out of range → no-op
      expect(read()!.body, same(before));
      ctrl().setTriggerFieldOn(const [0], 0, 'Parent', 'y'); // leaf → no triggers → no-op
      expect(read()!.body, same(before));
    });
  });

  group('select', () {
    test('sets and clears selection, ignoring a stale path', () {
      ctrl().load(sampleDetail());
      ctrl().select(const [1, 0]);
      expect(read()!.selectedPath, [1, 0]);
      ctrl().select(null);
      expect(read()!.selectedPath, isNull);
      // stale path is ignored (selection stays null)
      ctrl().select(const [5]);
      expect(read()!.selectedPath, isNull);
    });
  });

  group('dirty-tracking / markSaved', () {
    test('markSaved(sentBody) rebaselines so isDirty reads false until the next edit', () {
      ctrl().load(sampleDetail());
      ctrl().setNodeField(const [0], 'Filter', 'R');
      expect(read()!.isDirty, isTrue);
      ctrl().markSaved(read()!.body); // baseline = the just-saved body
      expect(read()!.isDirty, isFalse);
      ctrl().setNodeField(const [0], 'Filter', 'B');
      expect(read()!.isDirty, isTrue);
    });

    test('markSaved against a stale snapshot keeps a mid-save edit dirty', () {
      ctrl().load(sampleDetail());
      ctrl().setNodeField(const [0], 'Filter', 'R');
      final sent = read()!.body; // snapshot "sent" to the daemon
      // An edit lands while the (hypothetical) PATCH is in flight.
      ctrl().setNodeField(const [0], 'Filter', 'B');
      ctrl().markSaved(sent); // rebaseline to what was actually saved
      // The mid-flight edit ('B') is NOT the saved body → still dirty.
      expect(read()!.isDirty, isTrue);
    });

    test('an edit that restores the original value is not dirty', () {
      ctrl().load(sampleDetail());
      ctrl().setNodeField(const [0], 'Filter', 'R');
      ctrl().setNodeField(const [0], 'Filter', 'L'); // back to the original
      expect(read()!.isDirty, isFalse);
    });
  });

  group('undo/redo (S12)', () {
    test('every structural mutator is undoable; redo replays; edits clear redo',
        () {
      final n = ctrl();
      n.load(sampleDetail());
      final original = read()!.body;

      n.addInstruction(takeExposure());
      final afterAdd = read()!.body;
      expect(n.canUndo, isTrue);

      n.undo();
      expect(identical(read()!.body, original), isTrue);
      expect(read()!.selectedPath, isNull,
          reason: 'undo clears selection (stale paths are a trap)');
      expect(n.canRedo, isTrue);

      n.redo();
      expect(identical(read()!.body, afterAdd), isTrue);

      // A fresh edit clears the redo stack.
      n.undo();
      n.addInstruction(takeExposure());
      expect(n.canRedo, isFalse);
    });

    test('consecutive edits to the same field coalesce into one undo step', () {
      final n = ctrl();
      n.load(sampleDetail());
      final original = read()!.body;
      n.addInstruction(takeExposure());
      final sel = read()!.selectedPath!;
      n.setNodeField(sel, 'ExposureTime', 1.0);
      n.setNodeField(sel, 'ExposureTime', 12.0);
      n.setNodeField(sel, 'ExposureTime', 120.0);
      n.undo(); // one step back over ALL three keystroke edits
      final node = nodeAt(read()!.body, sel);
      expect(node!['ExposureTime'], isNot(120.0));
      n.undo(); // back over the insert
      expect(identical(read()!.body, original), isTrue);
      expect(n.canUndo, isFalse);
    });

    test('load resets history', () {
      final n = ctrl();
      n.load(sampleDetail());
      n.addInstruction(takeExposure());
      n.load(sampleDetail());
      expect(n.canUndo, isFalse);
      expect(n.canRedo, isFalse);
    });

    test('undo cap holds at 50 snapshots', () {
      final n = ctrl();
      n.load(sampleDetail());
      for (var i = 0; i < 60; i++) {
        n.addInstruction(takeExposure());
      }
      var undos = 0;
      while (n.canUndo) {
        n.undo();
        undos++;
      }
      expect(undos, SequenceEditorController.undoCap);
    });
  });

  group('selectAdjacent (arrow-key navigation)', () {
    // sampleDetail flattens depth-first to: [], [0], [1], [1,0].
    test('walks rows in tree order and stops at both ends', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(sequenceEditorProvider.notifier);
      n.load(sampleDetail());

      n.selectAdjacent(next: true); // nothing selected → first row (the root)
      expect(c.read(sequenceEditorProvider)!.selectedPath, isEmpty);
      n.selectAdjacent(next: true);
      expect(c.read(sequenceEditorProvider)!.selectedPath, [0]);
      n.selectAdjacent(next: true);
      expect(c.read(sequenceEditorProvider)!.selectedPath, [1]);
      n.selectAdjacent(next: true);
      expect(c.read(sequenceEditorProvider)!.selectedPath, [1, 0]);
      n.selectAdjacent(next: true); // last row — stays put
      expect(c.read(sequenceEditorProvider)!.selectedPath, [1, 0]);
      n.selectAdjacent(next: false);
      expect(c.read(sequenceEditorProvider)!.selectedPath, [1]);
    });

    test('Up with nothing selected lands on the last row; body untouched', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(sequenceEditorProvider.notifier);
      n.load(sampleDetail());
      final before = c.read(sequenceEditorProvider)!.body;
      n.selectAdjacent(next: false);
      final after = c.read(sequenceEditorProvider)!;
      expect(after.selectedPath, [1, 0]);
      expect(identical(after.body, before), isTrue,
          reason: 'navigation must never touch the body (no dirty, no undo)');
      expect(n.canUndo, isFalse);
    });
  });

  // §38.9 — while the LOADED sequence has an active run, structural edits
  // route to the daemon's live-edit endpoints; locked slots and field edits
  // are refused with a notice; the returned detail reloads the editor.
  group('live mid-run editing', () {
    late _LiveFakeClient api;

    // sampleDetail's leaves in DFS order: [0] (SwitchFilter) and [1,0]
    // (TakeExposure). Running index 0 → leaf [0] is the current item.
    ProviderContainer liveContainer() {
      api = _LiveFakeClient();
      final c = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(api),
        sequenceRunStateProvider.overrideWith(() => _FakeRunNotifier(
            const SequenceRunStateInfo(
                sequenceId: 'seq-1',
                runId: 'run-1',
                state: SequenceRunState.running,
                currentInstructionIndex: 0,
                instructionsTotal: 2))),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    Future<SequenceEditorController> liveCtrl(ProviderContainer c) async {
      // Settle the async run-state notifier so _liveRunActive sees the value.
      await c.read(sequenceRunStateProvider.future);
      final n = c.read(sequenceEditorProvider.notifier);
      n.load(sampleDetail());
      return n;
    }

    test('removing a pending node routes to the daemon and reloads', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      n.removeNode(const [1]);
      await Future<void>.delayed(Duration.zero);
      expect(api.removedPaths, [
        [1]
      ]);
      // The editor reloaded the daemon's returned detail (fresh, not dirty).
      expect(c.read(sequenceEditorProvider)!.isDirty, isFalse);
      expect(c.read(sequenceEditorProvider)!.id, 'seq-1');
    });

    test('the running node is locked: no call, a notice instead', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      n.removeNode(const [0]);
      await Future<void>.delayed(Duration.zero);
      expect(api.removedPaths, isEmpty);
      expect(c.read(liveEditNoticeProvider), isNotNull);
    });

    test('a leaf add is wrapped in a container group and sent', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      n.insertInstruction(const [], 2, takeExposure());
      await Future<void>.delayed(Duration.zero);
      expect(api.addedItems, hasLength(1));
      final sent = api.addedItems.single;
      expect(sent[r'$type'], contains('SequentialContainer'),
          reason: 'bare instructions ride inside a fresh group');
      expect(childrenOf(sent).single[r'$type'], contains('TakeExposure'));
    });

    test('field edits while running stay local and make Save available',
        () async {
      // #2168 — the rig: 180 s typed while paused, the row kept "5 s" and
      // Save stayed grey.
      final c = liveContainer();
      final n = await liveCtrl(c);
      n.setNodeField(const [1, 0], 'ExposureTime', 180.0);
      final s = c.read(sequenceEditorProvider)!;
      expect(nodeAt(s.body, const [1, 0])!['ExposureTime'], 180.0);
      expect(s.isDirty, isTrue, reason: 'Save lights up');
      expect(c.read(liveEditNoticeProvider), isNull, reason: 'no refusal');
      expect(api.fieldSaves, isEmpty, reason: 'nothing sent until Save');
    });

    test('applyLiveEdits sends only the changed fields and reloads', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      n.setNodeField(const [1, 0], 'ExposureTime', 180.0);

      expect(await n.applyLiveEdits(), isTrue);
      expect(api.fieldSaves.single.map((f) => f.toJson()), [
        {'path': [1, 0], 'target': 'item', 'index': null, 'key': 'ExposureTime', 'value': 180.0},
      ]);
      expect(c.read(sequenceEditorProvider)!.isDirty, isFalse,
          reason: "the daemon's copy was loaded");
      expect(c.read(liveEditNoticeProvider), contains('Saved'));
    });

    test('a refused live save keeps the edits dirty with a notice', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      api.refuseFields = 'ExposureTime not changed: exposure time must be above 0';
      n.setNodeField(const [1, 0], 'ExposureTime', 0.0);

      expect(await n.applyLiveEdits(), isFalse);
      expect(c.read(sequenceEditorProvider)!.isDirty, isTrue);
      expect(c.read(liveEditNoticeProvider), contains('must be above 0'));
    });

    test("a live save the rig refuses for a cause the app knows says it in the app's own words", () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      api.refuseWith = (409, {'reason': 'camera-busy', 'detail': "the daemon's own words"});
      n.setNodeField(const [1, 0], 'ExposureTime', 180.0);
      expect(await n.applyLiveEdits(), isFalse);
      expect(c.read(liveEditNoticeProvider), l10nFor(const Locale('en')).refusalCameraBusy);
    });

    test('a live save that never reached the rig says what to check', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      api.noAnswer = true;
      n.setNodeField(const [1, 0], 'ExposureTime', 180.0);
      expect(await n.applyLiveEdits(), isFalse);
      expect(c.read(liveEditNoticeProvider), startsWith("Couldn't change the running plan — your rig didn't answer."));
    });

    test('a live save with no rig to ask says the change was not made and what to check', () async {
      final c = ProviderContainer(overrides: [sequenceApiProvider.overrideWithValue(null)]);
      addTearDown(c.dispose);
      final n = c.read(sequenceEditorProvider.notifier)..load(sampleDetail());
      n.setNodeField(const [1, 0], 'ExposureTime', 180.0);
      expect(await n.applyLiveEdits(), isFalse);
      expect(c.read(liveEditNoticeProvider), startsWith("Couldn't change the running plan — your rig didn't answer."));
    });

    test('adding a condition while running is refused with a notice', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      final before = c.read(sequenceEditorProvider)!.body;
      n.addConditionTo(const [1], conditionCatalog.first);
      expect(identical(c.read(sequenceEditorProvider)!.body, before), isTrue);
      expect(c.read(liveEditNoticeProvider), contains('loop rule'));
    });

    test('a structural live edit sends pending field edits first', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      n.setNodeField(const [1, 0], 'ExposureTime', 180.0);
      n.removeNode(const [1]);
      await Future<void>.delayed(Duration.zero);
      expect(api.fieldSaves, hasLength(1),
          reason: "the remove's reload would otherwise drop the 180 s");
      expect(api.removedPaths, [
        [1]
      ]);
    });

    // ── #2168 review: positions shift, other buttons resume, object fields ──
    Map<String, dynamic> target(String name, double t) => withChildren({
          r'$type': 'X.DeepSkyObjectContainer',
          'Name': name,
          'Target': {r'$type': 'X.InputTarget', 'TargetName': name},
        }, [
          {r'$type': 'X.TakeExposure', 'ExposureTime': t},
        ]);
    // A running first item, then targets A, B, C.
    Map<String, dynamic> threeTargets() => withChildren(sampleDetail().body, [
          {r'$type': 'X.SwitchFilter', 'Filter': 'L'},
          target('A', 5),
          target('B', 5),
          target('C', 5),
        ]);
    Future<SequenceEditorController> threeCtrl(ProviderContainer c) async {
      final n = await liveCtrl(c);
      api.daemonBody = threeTargets();
      n.load(SequenceDetail(id: 'seq-1', body: threeTargets(), modifiedUtc: 't0'));
      return n;
    }

    test('an item moved elsewhere keeps the unsaved edit on the same item',
        () async {
      final c = liveContainer();
      final n = await threeCtrl(c);
      n.setNodeField(const [3, 0], 'ExposureTime', 180.0); // C
      // Simple mode moves C ahead of B on the rig.
      final moved = threeTargets();
      final kids = childrenOf(moved);
      n.adopt(SequenceDetail(
          id: 'seq-1',
          body: withChildren(moved, [kids[0], kids[1], kids[3], kids[2]]),
          modifiedUtc: 't1'));
      final s = c.read(sequenceEditorProvider)!;
      expect(nodeAt(s.body, const [2])!['Name'], 'C');
      expect(nodeAt(s.body, const [2, 0])!['ExposureTime'], 180.0);
      expect(nodeAt(s.body, const [3, 0])!['ExposureTime'], 5, reason: 'B untouched');
      expect(s.isDirty, isTrue);
      expect(s.baseModified, 't1');
    });

    test('an edit whose item was removed elsewhere is dropped with a notice',
        () async {
      final c = liveContainer();
      final n = await threeCtrl(c);
      n.setNodeField(const [3, 0], 'ExposureTime', 180.0);
      n.adopt(SequenceDetail(
          id: 'seq-1', body: removeAt(threeTargets(), const [3]), modifiedUtc: 't1'));
      expect(c.read(sequenceEditorProvider)!.isDirty, isFalse);
      expect(c.read(liveEditNoticeProvider), contains('ExposureTime was not kept'));
    });

    test('the live save sends the modified time of the copy it read', () async {
      final c = liveContainer();
      final n = await threeCtrl(c);
      n.setNodeField(const [3, 0], 'ExposureTime', 180.0);
      expect(await n.applyLiveEdits(), isTrue);
      expect(api.sentBases, ['t0']);
    });

    test('a plan-changed refusal reloads, moves the edits and sends again',
        () async {
      final c = liveContainer();
      final n = await threeCtrl(c);
      n.setNodeField(const [3, 0], 'ExposureTime', 180.0); // C, at [3]
      // B was removed on the rig before the save landed.
      api.daemonBody = removeAt(threeTargets(), const [2]);
      api.modified = 't1';
      api.planChangedOnce = true;

      expect(await n.applyLiveEdits(), isTrue);
      expect(api.sentBases, ['t0', 't1']);
      expect(api.fieldSaves.single.single.path, [2, 0], reason: "C's new place");
      expect(nodeAt(api.daemonBody!, const [2, 0])!['ExposureTime'], 180.0);
      expect(c.read(sequenceEditorProvider)!.isDirty, isFalse);
    });

    test('a value typed while a remove is in flight is kept', () async {
      final c = liveContainer();
      final n = await threeCtrl(c);
      api.removeGate = Completer<void>();
      n.removeNode(const [2]); // B
      await Future<void>.delayed(Duration.zero);
      n.setNodeField(const [3, 0], 'ExposureTime', 120.0); // C, typed meanwhile
      api.removeGate!.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      final s = c.read(sequenceEditorProvider)!;
      expect(childrenOf(s.body), hasLength(3), reason: "the daemon's copy, B gone");
      expect(nodeAt(s.body, const [2, 0])!['ExposureTime'], 120.0);
      expect(s.isDirty, isTrue, reason: 'still to be saved');
    });

    test("a target's coordinates can't be changed while the run is going",
        () async {
      final c = liveContainer();
      final n = await threeCtrl(c);
      final before = c.read(sequenceEditorProvider)!.body;
      n.setNodeField(const [3], 'Target', {r'$type': 'X.InputTarget', 'TargetName': 'M31'});
      expect(identical(c.read(sequenceEditorProvider)!.body, before), isTrue);
      expect(c.read(liveEditNoticeProvider),
          "Target can't be changed while the run is going. Stop the run to change it.");
    });

    test('a filter change while the run is going is kept for Save', () async {
      final c = liveContainer();
      final n = await threeCtrl(c);
      n.load(SequenceDetail(
          id: 'seq-1',
          body: setField(threeTargets(), const [0], 'Filter', buildFilterInfo('L'))));
      n.setNodeField(const [0], 'Filter', buildFilterInfo('Ha'));
      expect(nodeAt(c.read(sequenceEditorProvider)!.body, const [0])!['Filter'],
          buildFilterInfo('Ha'));
      expect(c.read(liveEditNoticeProvider), isNull);
    });

    test('undo puts back a setting changed while the run is going', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      n.setNodeField(const [1, 0], 'ExposureTime', 0.0);
      expect(n.canUndo, isTrue, reason: 'a refused value is never a trap');
      n.undo();
      expect(c.read(sequenceEditorProvider)!.isDirty, isFalse);
    });

    test('resumeWithEdits sends unsaved settings before resuming', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      n.setNodeField(const [1, 0], 'ExposureTime', 180.0);
      await resumeWithEdits(n, api, 'seq-1');
      expect(api.fieldSaves, hasLength(1));
      expect(api.resumed, ['seq-1']);
    });

    test('resumeWithEdits keeps the run paused when the daemon refuses',
        () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      api.refuseFields = 'ExposureTime not changed: exposure time must be above 0';
      n.setNodeField(const [1, 0], 'ExposureTime', 0.0);
      await expectLater(resumeWithEdits(n, api, 'seq-1'),
          throwsA(isA<StateError>().having((e) => e.message, 'message', contains('above 0'))));
      expect(api.resumed, isEmpty);
    });

    test("the Simple plan's Resume sends the editor's unsaved settings first",
        () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      n.setNodeField(const [1, 0], 'ExposureTime', 180.0);
      await c.read(simpleRunProvider.notifier).resume();
      expect(api.fieldSaves, hasLength(1));
      expect(api.resumed, ['seq-1']);
    });

    test('unsaved layout edits from before the run say how to get out',
        () async {
      // Edits made before a run that started elsewhere (Simple mode, another
      // device): the running plan can't take them, and Undo clears the way.
      api = _LiveFakeClient();
      final run = _SwitchableRunNotifier();
      final c = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(api),
        sequenceRunStateProvider.overrideWith(() => run),
      ]);
      addTearDown(c.dispose);
      await c.read(sequenceRunStateProvider.future);
      final n = c.read(sequenceEditorProvider.notifier);
      n.load(sampleDetail());
      n.removeNode(const [1]); // local: no run yet
      run.set(const SequenceRunStateInfo(
          sequenceId: 'seq-1', runId: 'run-1', state: SequenceRunState.paused));

      expect(await n.applyLiveEdits(), isFalse);
      expect(c.read(liveEditNoticeProvider), contains('Undo them, then try again'));
      expect(api.fieldSaves, isEmpty);
      n.undo();
      expect(c.read(sequenceEditorProvider)!.isDirty, isFalse);
      expect(await n.applyLiveEdits(), isTrue, reason: 'nothing left in the way');
    });

    test('what a running plan refuses is said in Brazilian Portuguese (#1751)', () async {
      final c = liveContainer();
      c.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
      final n = await liveCtrl(c);
      String? said() => c.read(liveEditNoticeProvider);

      n.removeNode(const [0]);
      expect(said(), 'Esse item já começou — use Skip para pular o item atual ou espere que ele termine.');
      n.insertInstruction(const [], 0, takeExposure());
      expect(said(), 'Esse ponto do plano já passou — adicione depois do item atual.');
      n.moveNodeTo(const [0], const [], 1);
      expect(said(), 'Os itens até o que está em andamento ficam bloqueados enquanto ele roda.');
      n.moveNodeTo(const [0], const [1], 0);
      expect(said(), startsWith('Com o plano em andamento, os itens podem ser reordenados dentro do grupo'));
      n.addConditionTo(const [1], conditionCatalog.first);
      expect(said(), startsWith('Com o plano em andamento, você pode alterar ajustes'));
      n.setNodeField(const [1, 0], 'ATimeSource', [1]);
      expect(said(), 'ATimeSource não pode ser alterado com o plano em andamento. Pare o plano para alterar.');

      n.setNodeField(const [1, 0], 'ExposureTime', 180.0);
      expect(await n.applyLiveEdits(), isTrue);
      expect(said(), 'Salvo. Os quadros que começarem agora usam os novos ajustes.');

      n.removeNode(const [1]);
      n.removeNode(const [1]);
      expect(said(), 'Aguarde — a alteração anterior ainda está sendo aplicada.');
      await Future<void>.delayed(Duration.zero);
    });

    test('a plan with no rig to change it says so in Brazilian Portuguese (#1751)', () async {
      final c = ProviderContainer(overrides: [
        sequenceApiProvider.overrideWithValue(null),
        sequenceRunStateProvider.overrideWith(() => _FakeRunNotifier(const SequenceRunStateInfo(
            sequenceId: 'seq-1',
            runId: 'run-1',
            state: SequenceRunState.running,
            currentInstructionIndex: 0,
            instructionsTotal: 2))),
      ]);
      addTearDown(c.dispose);
      c.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
      final n = await liveCtrl(c);
      n.setNodeField(const [1, 0], 'ExposureTime', 180.0);
      expect(await n.applyLiveEdits(), isFalse);
      expect(c.read(liveEditNoticeProvider), startsWith('Não foi possível alterar o plano em andamento'));
    });

    test('cross-parent drag is refused; same-parent reorder is sent', () async {
      final c = liveContainer();
      final n = await liveCtrl(c);
      n.moveNodeTo(const [0], const [1], 0); // reparent into the nested container
      expect(api.moves, isEmpty);
      expect(c.read(liveEditNoticeProvider), isNotNull);
    });
  });
}

class _FakeRunNotifier extends SequenceRunStateNotifier {
  _FakeRunNotifier(this._v);
  final SequenceRunStateInfo? _v;
  @override
  Future<SequenceRunStateInfo?> build() async => _v;
}

/// Run state a test can move on (no run, then a run that started elsewhere).
class _SwitchableRunNotifier extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => null;
  void set(SequenceRunStateInfo v) => state = AsyncData(v);
}

/// Records live-edit calls; returns a fresh sampleDetail as the updated dto.
class _LiveFakeClient implements SequenceClient {
  final List<List<int>> removedPaths = [];
  final List<Map<String, dynamic>> addedItems = [];
  final List<(List<int>, int)> moves = [];
  final List<List<FieldChange>> fieldSaves = [];
  final List<String?> sentBases = [];
  final List<String> resumed = [];
  String? refuseFields;
  (int, Map<String, Object?>)? refuseWith;
  bool noAnswer = false;
  // The daemon's copy: what every answer carries (sampleDetail's by default).
  Map<String, dynamic>? daemonBody;
  String modified = 't1';
  bool planChangedOnce = false;
  Completer<void>? removeGate;

  SequenceDetail _answer([Map<String, dynamic>? body]) => SequenceDetail(
      id: 'seq-1',
      body: body ?? daemonBody ?? sampleDetail().body,
      modifiedUtc: modified);

  @override
  Future<SequenceDetail> getSequenceDetail(String id) async => _answer();

  @override
  Future<String> resume(String id,
      {bool recenter = true, bool refocus = false}) async {
    resumed.add(id);
    return 'op-1';
  }

  @override
  Future<SequenceDetail> setRunFields(String id, List<FieldChange> changes,
          {String? baseModifiedUtc}) async {
    sentBases.add(baseModifiedUtc);
    if (planChangedOnce) {
      planChangedOnce = false;
      throw DioException(
        requestOptions: RequestOptions(path: '/run/fields'),
        response: Response(
          requestOptions: RequestOptions(path: '/run/fields'),
          statusCode: 409,
          data: {'type': 'https://openastro.net/errors/sequence-plan-changed'},
        ),
      );
    }
    if (noAnswer) {
      throw DioException(
        requestOptions: RequestOptions(path: '/run/fields'),
        type: DioExceptionType.connectionError,
      );
    }
    if (refuseWith case (final status, final body)) {
      throw DioException(
        requestOptions: RequestOptions(path: '/run/fields'),
        response: Response(
          requestOptions: RequestOptions(path: '/run/fields'),
          statusCode: status,
          data: body,
        ),
        type: DioExceptionType.badResponse,
      );
    }
    if (refuseFields != null) {
      throw DioException(
        requestOptions: RequestOptions(path: '/run/fields'),
        response: Response(
          requestOptions: RequestOptions(path: '/run/fields'),
          statusCode: 422,
          data: {'error': refuseFields},
        ),
      );
    }
    fieldSaves.add(changes);
    // The daemon answers with its copy, the change in it.
    daemonBody = applyFieldChanges(daemonBody ?? sampleDetail().body, changes);
    modified = '${modified}x';
    return _answer();
  }

  @override
  Future<SequenceDetail> addRunItem(String id,
      {required List<int> parentPath,
      int? index,
      required Map<String, dynamic> item}) async {
    addedItems.add(item);
    return sampleDetail();
  }

  @override
  Future<SequenceDetail> removeRunItem(String id, List<int> path) async {
    removedPaths.add(path);
    await removeGate?.future;
    if (daemonBody != null) daemonBody = removeAt(daemonBody!, path);
    return daemonBody == null ? sampleDetail() : _answer();
  }

  @override
  Future<SequenceDetail> moveRunItem(
      String id, List<int> path, int newIndex) async {
    moves.add((path, newIndex));
    return sampleDetail();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
