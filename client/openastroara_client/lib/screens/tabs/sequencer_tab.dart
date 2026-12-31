import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/sequence/draft_sequence.dart';
import '../../models/sequence/sequence_summary.dart';
import '../../state/alarm/local_emergency_stop_state.dart';
import '../../state/sequencer/draft_sequences_state.dart';
import '../../state/sequencer/sequence_editor_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/ws/ws_providers.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/reduce_motion.dart';
import '../../widgets/ask_before_losing_work.dart';
import '../../widgets/sequencer/run_completion_sheet.dart';
import '../../widgets/sequencer/run_dashboard_band.dart';
import '../../widgets/sequencer/sequence_editor_tree.dart';
import '../../widgets/sequencer/sequence_field_editor.dart';
import '../../widgets/sequencer/sequence_load_dialog.dart';
import '../../widgets/sequencer/sequence_new_dialog.dart';
import '../../widgets/sequencer/sequencer_palette.dart';
import '../../widgets/sequencer/sequencer_toolbar.dart';
import '../../widgets/sequencer/sub_length_strip.dart';
import '../../widgets/sky_atlas/session_plan_dialog.dart';
import '../../widgets/stop_mount_overlay.dart' show StopMountListener;

/// Sequencer tab per playbook §25.5.3 / §38: toolbar + the NINA-style edit
/// surface — instruction palette, the raw-body tree, and the selected node's
/// field editor. Selecting a sequence loads its body into the editor
/// ([sequenceEditorProvider]); Run/Pause/Abort live on the toolbar.
class SequencerTab extends ConsumerStatefulWidget {
  const SequencerTab({super.key});

  @override
  ConsumerState<SequencerTab> createState() => _SequencerTabState();
}

class _SequencerTabState extends ConsumerState<SequencerTab> {
  // The sequence id whose body is currently loaded into the editor — guards
  // against re-fetching the same sequence on rebuilds and lets us detect an
  // already-selected sequence on (re)mount. Reset to null on a failed load so
  // the same sequence can be retried.
  String? _loadedId;

  @override
  void initState() {
    super.initState();
    // ref.listen only fires on *changes*, so an already-selected sequence (e.g.
    // the tab was navigated away from and back) wouldn't load. Pick it up here.
    final id = ref.read(selectedSequenceIdProvider);
    if (id != null) unawaited(_open(id));
  }

  // A question about the open sequence's unsaved edits is on screen.
  bool _asking = false;

  Future<void> _showCompletion(SequenceRunStateInfo run) async {
    await ref.read(emergencyStopHeldProvider.notifier).released();
    if (mounted) await RunCompletionSheet.show(context, run);
  }

  /// Show [id]: at once, or after the question when the open sequence has
  /// unsaved edits. Edits to [id] itself (the tab was rebuilt) stay as they
  /// are: Run asks which to keep when the copy on the rig changed too, Save
  /// writes over it.
  Future<void> _open(String id) async {
    final open = ref.read(sequenceEditorProvider);
    if (open == null || !open.isDirty) return _load(id);
    if (open.id == id) {
      _loadedId = id;
      return;
    }
    if (_asking) return; // the answer below picks up the latest selection
    _asking = true;
    // After this frame: the tab may be just being built.
    await WidgetsBinding.instance.endOfFrame;
    final discard = mounted && await mayLoseUnsavedWork(context, settings: false);
    _asking = false;
    if (!mounted) return;
    if (discard) {
      final wanted = ref.read(selectedSequenceIdProvider);
      if (wanted != null) _load(wanted);
    } else {
      _loadedId = open.id;
      ref.read(selectedSequenceIdProvider.notifier).select(open.id);
    }
  }

  void _load(String id) {
    _loadedId = id;
    unawaited(_loadSelectedBody(id));
  }

  /// Fetch the sequence's raw body and load it into the editor. Best-effort: a
  /// missing client / transport failure surfaces a SnackBar, leaves the current
  /// editor in place, and clears [_loadedId] so the sequence can be retried.
  /// A `draft:` id loads from the local draft store instead of the daemon (§2
  /// offline planning), so drafts open with or without a server.
  Future<void> _loadSelectedBody(String id, {bool keepEdits = false}) async {
    if (isDraftSequenceId(id)) {
      await _loadDraftBody(id);
      return;
    }
    final api = ref.read(sequenceApiProvider);
    if (api == null) {
      _onLoadFailed(id);
      return;
    }
    try {
      final detail = await api.getSequenceDetail(id);
      if (!mounted) return;
      // Drop a stale response: a newer selection landed while this was in flight,
      // so loading now would clobber the editor with the wrong (older) sequence.
      if (ref.read(selectedSequenceIdProvider) != id) return;
      final editor = ref.read(sequenceEditorProvider.notifier);
      keepEdits ? editor.adopt(detail) : editor.load(detail);
    } catch (e) {
      debugPrint('[sequencer] failed to load sequence body for $id: $e');
      _onLoadFailed(id);
    }
  }

  Future<void> _loadDraftBody(String id) async {
    try {
      final drafts = await ref.read(draftSequencesProvider.future);
      if (!mounted) return;
      if (ref.read(selectedSequenceIdProvider) != id) return; // stale — see above
      final draft = drafts.where((d) => d.id == id).firstOrNull;
      if (draft == null) {
        _onLoadFailed(id);
        return;
      }
      ref.read(sequenceEditorProvider.notifier).load(SequenceDetail(
            id: draft.id,
            name: draft.name,
            body: draft.body,
          ));
    } catch (e) {
      debugPrint('[sequencer] failed to load draft body for $id: $e');
      _onLoadFailed(id);
    }
  }

  void _onLoadFailed(String id) {
    if (!mounted) return;
    // Ignore a superseded load entirely: if `id` is no longer the one we last
    // kicked off, the user has already moved to another sequence (which may have
    // loaded fine), so neither clear their selection nor nag them with an error.
    // (The success path uses the provider value for the same race; here the field
    // is authoritative because a failed load never reaches the provider read.)
    if (_loadedId != id) return;
    _loadedId = null;
    // Clear the selection: nothing actually loaded, so it shouldn't claim a
    // sequence. This also makes retry work — re-picking the same sequence then
    // emits a fresh change (null → id), which a same-value `select(id)` alone
    // would not (Riverpod skips equal values).
    ref.read(selectedSequenceIdProvider.notifier).select(null);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
      content: Text(
          "Couldn't load the sequence. Check the connection and try again."),
      backgroundColor: AraColors.accentError,
    ));
  }

  @override
  Widget build(BuildContext context) {
    // When the picked sequence changes, fetch its body into the editor.
    // Deselecting (next == null) intentionally leaves the current editor in
    // place — this slice is load-only; clearing the editor is a later slice.
    ref.listen<String?>(selectedSequenceIdProvider, (prev, next) {
      if (next != null && next != _loadedId) unawaited(_open(next));
    });
    // §Run-redesign S6 — a finished run is an event: on the active→terminal
    // transition, present the completion sheet (replacing the old silent
    // status-line flip). Abort is excluded — the user just confirmed it.
    ref.listen(sequenceRunStateProvider, (prev, next) {
      final was = prev?.value?.state;
      final now = next.value?.state;
      if (was == null || now == null || was == now) return;
      final wasActive = was.isActive && now != SequenceRunState.aborting;
      final terminal = now == SequenceRunState.completed ||
          now == SequenceRunState.failed;
      if (wasActive && terminal && mounted) {
        unawaited(_showCompletion(next.value!));
      }
    });
    // §38.9 — a refused/failed live edit surfaces its reason here (the editor
    // controller can't own a ScaffoldMessenger); one-shot, then cleared.
    ref.listen<String?>(liveEditNoticeProvider, (prev, next) {
      if (next == null || !mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(next)));
      ref.read(liveEditNoticeProvider.notifier).clear();
    });
    // §38.9 — an applied live edit changed the STORED body (this client's edit
    // or another's): re-fetch the detail so the tree matches the executing
    // plan. The editor reload path already drops stale/mismatched responses.
    ref.listen(wsEventsProvider, (prev, next) {
      final event = next.asData?.value;
      if (event == null) return;
      final id = ref.read(selectedSequenceIdProvider);
      if (id == null || event.payload['sequence_id'] != id) return;
      if (event.type == 'sequence.run_items_changed') {
        // #2168 — unsaved setting edits are moved onto the new copy, not
        // dropped: an item added, removed or moved elsewhere shifts positions.
        unawaited(_loadSelectedBody(id, keepEdits: true));
      } else if (event.type == 'sequence.resume_recentering' && mounted) {
        // §38.10 — the daemon is refining pointing/focus before imaging
        // continues; tell the user why frames aren't rolling yet.
        final refocus = event.payload['refocus'] == true;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
            content: Text(refocus
                ? 'Re-centering and refocusing before imaging continues…'
                : 'Re-centering the target before imaging continues…')));
      }
    });
    final hasSequence = ref.watch(sequenceEditorProvider) != null;
    // §Run-redesign S13 — live mood: while a run is active the palette and
    // inspector recede (dim, still interactive) so the tree + dashboard carry
    // the stage. Reduced-motion honours the platform setting.
    final runActive =
        ref.watch(sequenceRunStateProvider).value?.state?.isActive ?? false;
    final motionOff = reduceMotionOf(context);
    final dimDuration =
        motionOff ? Duration.zero : const Duration(milliseconds: 250);
    Widget dimmed(Widget child) => AnimatedOpacity(
        opacity: runActive ? 0.55 : 1.0, duration: dimDuration, child: child);

    // §Run-redesign S12 — editor keyboard: ⌘Z/⌘⇧Z undo-redo, Delete removes
    // the selected node, ↑/↓ walk the tree, ⌘R runs/resumes and Space
    // pauses/resumes — the lifecycle keys drive the toolbar's OWN fenced path
    // (runSequenceLifecycle: busy re-entrancy guard + state re-read), gated by
    // the same conditions as its buttons. Abort stays mouse-only: destructive,
    // behind its confirm dialog.
    //
    // All of it lives in this Focus's onKeyEvent rather than CallbackShortcuts,
    // because a matched CallbackShortcuts binding ALWAYS consumes the key even
    // when its callback decides to do nothing. That swallowed the key on its
    // way to whatever had focus: Space never reached an inspector text field
    // (you could not type a space into a note or a container name), ↑/↓ never
    // moved the caret, and ⌘Z never hit the field's own undo. Returning
    // `ignored` hands the key onward; only a key we actually act on is
    // `handled`.
    return Focus(
      autofocus: true,
      onKeyEvent: _onTabKeyEvent,
        child: Column(
      children: [
        const SequencerToolbar(),
        // §Run-redesign S5 — the live dashboard band renders only while a run
        // is active (SizedBox.shrink otherwise), so compose-mood layout and
        // its tests are untouched.
        const RunDashboardBand(),
        const SubLengthStrip(),
        Expanded(
          // §Run-redesign S6 — with nothing loaded, the tab invites instead of
          // presenting three empty grey panes.
          child: !hasSequence
              ? const _ZeroState()
              : Row(
                  children: [
                    _pane(flex: 2, child: dimmed(const SequencerPalette())),
                    _pane(flex: 3, child: const SequenceEditorTree()),
                    // Rightmost pane: same bg as the others, no trailing divider.
                    _pane(
                        flex: 2,
                        border: false,
                        child: dimmed(const SequenceFieldEditor())),
                  ],
                ),
        ),
      ],
      ),
    );
  }

  /// Every tab-level shortcut, in one place. Returns `ignored` for anything it
  /// doesn't actually act on, so the key continues to whatever has focus.
  KeyEventResult _onTabKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // While the inspector or any text field (the palette's search box) owns
    // focus, every one of these keys belongs to it — not to the tree or the
    // run controls.
    if (_focusOwnsKeys) return KeyEventResult.ignored;

    final keyboard = HardwareKeyboard.instance;
    final accel = keyboard.isMetaPressed || keyboard.isControlPressed;
    final shift = keyboard.isShiftPressed;
    final alt = keyboard.isAltPressed;
    final key = event.logicalKey;
    final editor = ref.read(sequenceEditorProvider.notifier);

    // Every branch matches its modifiers EXACTLY, the way the SingleActivators
    // these replaced did — an activator fires only when the modifiers it does
    // NOT name are all up. A held modifier usually means the key belongs to
    // someone else: Shift+↑/↓ is a selection idiom, Alt+Backspace deletes a
    // word, and ⌘⇧R isn't Run. Anything we don't match falls through to
    // whatever has focus, which is the whole point of this handler.
    final plain = !accel && !shift && !alt;

    if (plain &&
        (key == LogicalKeyboardKey.delete ||
            key == LogicalKeyboardKey.backspace)) {
      // Only the step the person is on: with the keyboard on its row, or on no
      // control at all, where the selection is the one mark on the screen.
      if (!node.hasPrimaryFocus && !_selectedRowFocused) {
        return KeyEventResult.ignored;
      }
      _deleteSelected();
      return KeyEventResult.handled;
    }
    if (plain && key == LogicalKeyboardKey.arrowUp) {
      editor.selectAdjacent(next: false);
      return KeyEventResult.handled;
    }
    if (plain && key == LogicalKeyboardKey.arrowDown) {
      editor.selectAdjacent(next: true);
      return KeyEventResult.handled;
    }
    // ⌘Z / ⌘⇧Z (and the Ctrl equivalents) — shift is the redo half of this
    // pair, so it is the one binding that reads it rather than rejecting it.
    if (accel && !alt && key == LogicalKeyboardKey.keyZ) {
      shift ? editor.redo() : editor.undo();
      return KeyEventResult.handled;
    }
    if (accel && !shift && !alt && key == LogicalKeyboardKey.keyR) {
      return _runOrResumeKey() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (plain && key == LogicalKeyboardKey.space) {
      // §57.3 — while the mount slews Space is its stop key, here too.
      // A focused control (a button, a row, a palette tile) gets Space to
      // activate itself; firing the lifecycle shortcut on top would
      // double-command the daemon.
      if (StopMountListener.takesSpace(context) || !node.hasPrimaryFocus) {
        return KeyEventResult.ignored;
      }
      return _spaceKey() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  /// True while focus is inside the field editor (inspector) — any field type
  /// (text, dropdown, switch) must win over tree shortcuts, so editing a value
  /// never deletes/moves the selected instruction — or in any text field
  /// elsewhere on the tab, so Backspace in the palette's search box deletes a
  /// character rather than the selected instruction.
  bool get _focusOwnsKeys {
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx != null &&
        (ctx.findAncestorWidgetOfExactType<SequenceFieldEditor>() != null ||
            ctx.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  bool get _selectedRowFocused {
    final focus = FocusManager.instance.primaryFocus;
    return focus is SequenceRowFocus &&
        listEquals(focus.path, ref.read(sequenceEditorProvider)?.selectedPath);
  }

  void _deleteSelected() {
    final editor = ref.read(sequenceEditorProvider);
    final path = editor?.selectedPath;
    if (path == null || path.isEmpty) return;
    ref.read(sequenceEditorProvider.notifier).removeNode(path);
  }

  /// The toolbar buttons' gate, for the lifecycle keys: a real (non-draft)
  /// sequence selected on a connected daemon with no command in flight.
  bool get _lifecycleKeysArmed => lifecycleArmed(ref.read);

  /// ⌘R — Run when idle/finished, Resume when paused. Mirrors the toolbar's
  /// canRunOrResume gate exactly; a mid-run press is a silent no-op.
  /// Returns true when it actually started/resumed — a no-op press must not
  /// consume the key.
  bool _runOrResumeKey() {
    if (!_lifecycleKeysArmed) return false;
    final state = ref.read(sequenceRunStateProvider).value?.state;
    final isPaused = state?.isAnyPaused ?? false;
    if ((state?.isActive ?? false) && !isPaused) return false;
    // §38.10 — a keyboard resume offers the same re-center/refocus choice as
    // the toolbar button (one path, one dialog).
    unawaited(isPaused
        ? promptAndResumeSequence(context, ref.read)
        : preflightAndRunSequence(context, ref.read));
    return true;
  }

  /// Space — Pause while running, Resume while paused; anything else no-ops
  /// (so Space can't START a run by surprise — starting is ⌘R's deliberate
  /// gesture). Skipped while a control owns focus: Space there activates the
  /// control, and firing both would double-command the daemon.
  /// Returns true when it actually paused/resumed — see [_runOrResumeKey].
  bool _spaceKey() {
    if (!_lifecycleKeysArmed) return false;
    final state = ref.read(sequenceRunStateProvider).value?.state;
    if (state == SequenceRunState.running) {
      unawaited(runSequenceLifecycle(context, ref.read, (api, id) => api.pause(id)));
      return true;
    }
    if (state?.isAnyPaused ?? false) {
      unawaited(promptAndResumeSequence(context, ref.read));
      return true;
    }
    return false;
  }

  // An editor pane: shared bg, with a trailing divider before the next pane
  // ([border]) for all but the rightmost.
  Widget _pane({required int flex, required Widget child, bool border = true}) =>
      Expanded(
        flex: flex,
        child: Container(
          decoration: BoxDecoration(
            color: AraColors.bgPrimary,
            border: border
                ? const Border(right: BorderSide(color: AraColors.border))
                : null,
          ),
          child: child,
        ),
      );
}


/// Inviting zero state: what this tab is for + the three ways in. Replaces the
/// old bare "No sequence loaded" center-text (which still guards the tree for
/// the loaded-but-cleared edge).
class _ZeroState extends ConsumerWidget {
  const _ZeroState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      color: AraColors.bgPrimary,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.movie_filter_outlined,
                size: 44, color: AraColors.textDisabled),
            const SizedBox(height: AraSpace.s16),
            const Text('Ready to build tonight\'s run', style: AraText.title),
            const SizedBox(height: AraSpace.s8),
            const SizedBox(
              width: 380,
              child: Text(
                'Compose a sequence from instructions, or let the planner '
                'pick tonight\'s best targets and times for you.',
                textAlign: TextAlign.center,
                style: AraText.caption,
              ),
            ),
            const SizedBox(height: AraSpace.s24),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.icon(
                  icon: const Icon(Icons.auto_awesome, size: 16),
                  label: const Text('Plan tonight'),
                  // #1154 item 11 — straight into the session planner (its
                  // "Show on atlas" takes the user to the planetarium itself).
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const SessionPlanDialog(),
                  ),
                ),
                const SizedBox(width: AraSpace.s12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.note_add_outlined, size: 16),
                  label: const Text('New sequence'),
                  onPressed: () => SequenceNewDialog.show(context),
                ),
                const SizedBox(width: AraSpace.s12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.folder_open_outlined, size: 16),
                  label: const Text('Load'),
                  onPressed: () => SequenceLoadDialog.show(context),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
