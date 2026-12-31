import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/verify_position_result.dart';
import '../models/ws_event.dart';
import '../models/ws_event_types.dart';
import '../state/alarm/local_emergency_stop_state.dart';
import '../state/equipment/mount_state.dart';
import '../state/plate_solve/plate_solve_api_state.dart';
import '../state/sequencer/sequence_editor_state.dart'
    show resumeWithEdits, sequenceEditorProvider;
import '../state/sequencer/sequence_list_state.dart';
import '../state/simple_messages_state.dart';
import '../state/ws/ws_providers.dart';
import '../util/friendly_error.dart';
import '../l10n/l10n.dart';
import '../theme/ara_colors.dart';
import 'adaptive_dialog.dart';
import 'adaptive_controls.dart';
import 'sky_atlas/over_sky.dart';

/// Whether [event] is a stop that a running plan pauses for. Not when Ara ended
/// the last move of its own sky flats for a plan that starts (#1185): nobody
/// pressed Stop, and the plan goes on. A stop whose payload cannot be read is
/// one that pauses.
bool slewStopPausesPlan(WsEvent? event) =>
    event?.type == WsEventTypes.telescopeSlewAborted &&
    event?.payloadAs(TelescopeSlewAbortedPayload.fromJson)?.reason !=
        'sky_flats';

/// Space, unless it is typed into a text field: there it goes on to the field.
/// One that takes no text has no use for it, so the mount stops.
class _StopKey extends SingleActivator {
  const _StopKey() : super(LogicalKeyboardKey.space);

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) =>
      super.accepts(event, state) && !_typing;

  static bool get _typing {
    final field = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<EditableText>();
    return field != null && !field.readOnly;
  }
}

/// §57.2/57.3/57.4 — the Stop Mount panic button. Wraps the app shell's body:
/// while the daemon reports an autonomous slew in progress (any source —
/// sequencer, meridian flip, recovery, park/home, REST), a prominent red
/// overlay button surfaces near the top of the view; one tap (or Space on
/// desktop, §57.3) issues the panic stop, and the daemon's `slew_aborted`
/// event opens the post-stop modal (§57.4: halted position + Resume / Skip
/// target / End session against the run the daemon paused).
class StopMountListener extends ConsumerStatefulWidget {
  final Widget child;

  /// Simple Mode (no popups): no slewing banner and no "Mount stopped"
  /// dialog. Its own shutter stops a Go to, and Stop is always out.
  final bool quiet;

  const StopMountListener({super.key, required this.child, this.quiet = false});

  /// Whether Space stops the mount now: a key handler inside [child] gets the
  /// key first and must let this one go by.
  static bool takesSpace(BuildContext context) =>
      context.findAncestorStateOfType<_StopMountListenerState>()?._slewing ??
      false;

  @override
  ConsumerState<StopMountListener> createState() => _StopMountListenerState();
}

class _StopMountListenerState extends ConsumerState<StopMountListener> {
  bool _slewing = false;
  double? _targetRa;
  double? _targetDec;
  bool _stopRequested = false;

  /// The run(s) the daemon paused for this stop (§57.4 step 2) — stamped by
  /// the `sequence.paused` events that follow the abort (gate-arm: they can
  /// arrive seconds after the modal opens; the modal reads these at press
  /// time). A list because `PauseActiveRunsAsync` pauses EVERY active run
  /// (#837 r3) — the modal's actions apply to all of them.
  final List<String> _pausedRunIds = [];
  bool _awaitingPause = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addLateKeyEventHandler(_spaceNowhere);
    // Cold start during a server-initiated slew (flip/recovery/park) — the
    // started transition predates this session, so seed from the live status.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_reconcileFromStatus()),
    );
  }

  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_spaceNowhere);
    super.dispose();
  }

  /// Whoever leaves a text field (a click beside it, Save) leaves the focus on
  /// the page around this widget, where its own key never comes. Not under a
  /// dialog or an alert: their keys are theirs.
  KeyEventResult _spaceNowhere(KeyEvent event) {
    if (!_slewing) return KeyEventResult.ignored;
    final focus = FocusManager.instance.primaryFocus;
    final around = Focus.maybeOf(context, scopeOk: true, createDependency: false);
    if (around == null ||
        (focus != around && !around.ancestors.contains(focus)) ||
        ModalRoute.of(context)?.isCurrent == false ||
        !const _StopKey().accepts(event, HardwareKeyboard.instance)) {
      return KeyEventResult.ignored;
    }
    unawaited(_stopMount());
    return KeyEventResult.handled;
  }

  /// One-shot best-effort read of the mount's live state, arm-only: the
  /// slew's END always happens while we're connected, so slew_complete /
  /// slew_aborted (or a link drop) clears the overlay as usual. Reads the
  /// device API directly — a transient failure just means the next
  /// reconnect/event re-arms.
  Future<void> _reconcileFromStatus() async {
    final api = ref.read(mountApiProvider);
    if (api == null) return;
    try {
      final status = await api.getStatus();
      if (!mounted || status == null) return;
      if (status.runtimeState == 'slewing' && !_slewing) {
        setState(() {
          _slewing = true;
          _stopRequested = false;
          _targetRa = null; // the commanded target predates this session
          _targetDec = null;
        });
      }
    } catch (_) {
      // Best-effort reconciliation only — the event stream remains truth.
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(wsEventsProvider, (previous, next) {
      final event = next.asData?.value;
      if (event == null) return;
      // The event's name alone shows and takes away the Stop button. The payload
      // only gives the coordinates: with one that cannot be read they are left out.
      switch (event.type) {
        case WsEventTypes.telescopeSlewStarted:
          final slew = event.payloadAs(TelescopeSlewStartedPayload.fromJson);
          setState(() {
            _slewing = true;
            _stopRequested = false;
            _targetRa = slew?.targetRaHours;
            _targetDec = slew?.targetDecDegrees;
          });
        case WsEventTypes.telescopeSlewComplete:
          setState(() => _slewing = false);
        case WsEventTypes.telescopeSlewAborted:
          setState(() => _slewing = false);
          if (!slewStopPausesPlan(event)) return;
          // Arm the paused-run capture HERE, not in _stopMount (#837 r1): the
          // abort may not be ours — another connected client, or the server
          // itself. Clearing the previous cycle's id also stops a stale run
          // from being resumed/skipped by mistake. The daemon always publishes
          // slew_aborted before the follow-up sequence.paused (the pause is
          // requested after the abort and lands at an instruction boundary).
          _pausedRunIds.clear();
          _awaitingPause = true;
          if (!widget.quiet) {
            final stop = event.payloadAs(TelescopeSlewAbortedPayload.fromJson);
            unawaited(
              _showStoppedModal(
                haltedRa: stop?.haltedRaHours,
                haltedDec: stop?.haltedDecDegrees,
              ),
            );
          }
        case SequenceWsEvents.paused:
          if (_awaitingPause && event.payload['sequence_id'] is String) {
            final id = event.payload['sequence_id'] as String;
            if (!_pausedRunIds.contains(id)) {
              _pausedRunIds.add(id);
            }
          }
      }
    });
    // A dropped link means the slew state is unknown — don't strand a stale
    // panic button over the reconnect flow. A link coming back UP reconciles
    // against the live mount status (#837 r2): the event stream only carries
    // TRANSITIONS, so a slew already in progress at (re)connect — link drop
    // mid-slew, cold app start during a flip/recovery — never fires a fresh
    // slew_started and the panic button would stay hidden over a moving mount.
    ref.listen(serverLinkUpProvider, (previous, next) {
      if (!next && _slewing) {
        setState(() => _slewing = false);
      }
      if (next && previous == false) {
        unawaited(_reconcileFromStatus());
      }
    });

    // The SAME tree shape whether or not a slew is in progress (#1111): this
    // used to return `widget.child` bare when idle and `CallbackShortcuts(
    // Stack([child, banner]))` while slewing, so every slew start, stop,
    // abort and link drop remounted the entire shell under it — toolbar,
    // tab stack, every visited tab, the planetarium webview. Now only the
    // banner and the Space binding come and go; the child stays at slot 0
    // with the same parent and keeps its State.
    return CallbackShortcuts(
      // §57.3 — Space is the desktop panic key while (and only while) a slew
      // is in progress, also on a focused button.
      bindings: <ShortcutActivator, VoidCallback>{
        if (_slewing) const _StopKey(): _stopMount,
      },
      child: Stack(
        // Fill the parent regardless of the child's own size, so the banner's
        // hit region is never clipped to a smaller content box.
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_slewing && !widget.quiet)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            // The listener wraps the shell's SafeArea, so honor the top inset
            // here: at least 64 px down, more when a notch/status bar demands
            // it (#837 r1).
            child: SafeArea(
              bottom: false,
              minimum: const EdgeInsets.only(top: 64),
              child: Center(child: OverSky(child: _slewBanner(context))),
            ),
          ),
        ],
      ),
    );
  }

  Widget _slewBanner(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final target = positionText(l10n, _targetRa, _targetDec, decDigits: 1);
    return Material(
      key: const ValueKey('stop_mount_banner'),
      elevation: 8,
      borderRadius: BorderRadius.circular(12),
      color: AraColors.bgPanel,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              target == null
                  ? l10n.stopMountSlewing
                  : l10n.stopMountSlewingTo(target),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              // §57.3 — sized for panic-press.
              constraints: const BoxConstraints(minWidth: 200, minHeight: 80),
              child: FilledButton(
                key: const ValueKey('stop_mount_button'),
                style: FilledButton.styleFrom(
                  backgroundColor: AraColors.accentError,
                  foregroundColor: AraColors.onFill,
                  textStyle: theme.textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                // Single-tap, no confirmation gate — the button IS the
                // confirmation (§57.3).
                onPressed: _stopRequested ? null : _stopMount,
                child: Text(_stopRequested ? l10n.stopMountStopping : l10n.stopMountButton),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _stopMount() async {
    if (_stopRequested || !_slewing) return;
    setState(() => _stopRequested = true);
    // abortSlew bypasses the per-device re-entrancy guard (#837 r3, the
    // moveAxis pattern) so a panic tap can never be silently dropped while
    // another mount command is in flight; false = no server, throw = the
    // request failed in transit.
    var ok = false;
    Object? failure;
    try {
      ok = await ref.read(mountProvider.notifier).abortSlew();
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    if (!ok) {
      setState(() => _stopRequested = false);
      // A pill in Simple Mode, which has no popups (the Space key reaches here).
      final l10n = context.l10n;
      final why = failure == null
          ? null
          : friendlyError(l10n, failure, action: l10n.stopMountAction);
      userNotifier(context)(
        why == null
            ? l10n.stopMountNoServer
            : l10n.stopMountFailed(why.endsWith('.') ? why : '$why.'),
        error: true,
      );
    }
    // On success the daemon's slew_aborted event closes the overlay and
    // opens the post-stop modal — no optimistic hide, the event is truth.
  }

  Future<void> _showStoppedModal({double? haltedRa, double? haltedDec}) async {
    await ref.read(emergencyStopHeldProvider.notifier).released();
    if (!mounted) return;
    unawaited(
      showAdaptiveAlert<void>(
        context: context,
        builder: (dialogContext) => _MountStoppedDialog(
          haltedRa: haltedRa,
          haltedDec: haltedDec,
          onAction: (action) => _runSequenceAction(action),
          onVerify: _verifyPosition,
        ),
      ).whenComplete(() => _awaitingPause = false),
    );
  }

  Future<void> _runSequenceAction(_StopModalAction action) async {
    final api = ref.read(sequenceApiProvider);
    final editor = ref.read(sequenceEditorProvider.notifier);
    final ids = List<String>.of(_pausedRunIds);
    final messenger = ScaffoldMessenger.of(context);
    if (api == null || ids.isEmpty) {
      messenger.showSnackBar(
        SnackBar(content: Text(context.l10n.stopMountNoPausedRun)),
      );
      return;
    }
    try {
      // Every run the stop paused gets the same answer (#837 r3) — the
      // daemon pauses ALL active runs on a panic stop.
      for (final id in ids) {
        switch (action) {
          case _StopModalAction.resume:
            // §38.10 — DELIBERATELY no resume-options dialog here: this modal
            // is already the emergency-stop choice surface, and a pointing
            // re-center is exactly what a run needs right after a panic stop.
            // Explicit flags so the safe default reads as chosen, not inherited.
            await resumeWithEdits(editor, api, id, recenter: true, refocus: false);
          case _StopModalAction.skipTarget:
            // §57.4 "Skip this target": end the whole target, then let the run
            // go on with the rest of the plan. No re-center — the skipped
            // target's pointing is irrelevant and the next target block slews
            // itself.
            await api.skipTarget(id);
            await resumeWithEdits(editor, api, id, recenter: false, refocus: false);
          case _StopModalAction.endSession:
            await api.stop(id);
        }
      }
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(friendlyError(context.l10n, e, action: context.l10n.actionSequenceAction))),
      );
    }
  }

  /// §57.4 "Verify Position — show me an image": one quick snapshot, solved by
  /// the daemon, compared with where the mount says it is and where the slew
  /// was aimed. Null when there is no server; a 422/409 is thrown as a `Refusal`
  /// and worded by `friendlyError` for the dialog to show.
  Future<VerifyPositionResult?> _verifyPosition() async {
    final api = ref.read(plateSolveApiProvider);
    if (api == null) return null;
    return api.verifyPosition();
  }
}

enum _StopModalAction { resume, skipTarget, endSession }

/// §57.4 — the post-stop modal: where the mount halted, what was paused, and
/// the resume/skip/end choices, and §57.4 Verify-Position: one quick image,
/// solved, shown beside the mount's own figures so the user can confirm the
/// mount is somewhere sane before any further movement.
class _MountStoppedDialog extends StatefulWidget {
  final double? haltedRa;
  final double? haltedDec;
  final void Function(_StopModalAction action) onAction;

  /// Null = no server to ask. Throws a `Refusal` when the look cannot be
  /// taken (no camera, solver unconfigured).
  final Future<VerifyPositionResult?> Function() onVerify;

  const _MountStoppedDialog({
    required this.haltedRa,
    required this.haltedDec,
    required this.onAction,
    required this.onVerify,
  });

  @override
  State<_MountStoppedDialog> createState() => _MountStoppedDialogState();
}

class _MountStoppedDialogState extends State<_MountStoppedDialog> {
  bool _verifying = false;
  VerifyPositionResult? _verified;
  String? _verifyError;

  Future<void> _verify() async {
    setState(() {
      _verifying = true;
      _verifyError = null;
    });
    try {
      final result = await widget.onVerify();
      if (!mounted) return;
      setState(() {
        _verified = result;
        if (result == null) _verifyError = context.l10n.stopMountVerifyNoServer;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _verifyError = friendlyError(context.l10n, e, action: context.l10n.actionTakeVerification));
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final position = positionText(l10n, widget.haltedRa, widget.haltedDec, decDigits: 1);
    final verified = _verified;
    return adaptiveAlertDialog(
      // Scrollable: the verification lines push a 600 px-tall window past its
      // height, and the modal must never clip the Resume / Skip / End choices.
      scrollable: true,
      title: Text(l10n.stopMountTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(position == null ? l10n.stopMountPositionUnknown : l10n.stopMountPosition(position)),
          const SizedBox(height: 8),
          Text(l10n.stopMountBody, style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('stop_modal_verify'),
            onPressed: _verifying ? null : _verify,
            icon: _verifying
                ? const SizedBox(width: 16, height: 16, child: AdaptiveProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.camera_alt_outlined, size: 18),
            label: Text(_verifying ? l10n.stopMountVerifying : l10n.stopMountVerify),
          ),
          if (verified != null) ...[
            const SizedBox(height: 8),
            for (final (i, line) in verified.lines(l10n).indexed)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  line,
                  key: const ValueKey('stop_modal_verify_line'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    // The first line says whether the image solved.
                    color: i == 0 && !verified.success ? AraColors.accentBusy : null,
                  ),
                ),
              ),
          ],
          if (_verifyError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _verifyError!,
                key: const ValueKey('stop_modal_verify_error'),
                style: theme.textTheme.bodySmall?.copyWith(color: AraColors.accentError),
              ),
            ),
        ],
      ),
      actions: [
        adaptiveDialogAction(
          context,
          key: const ValueKey('stop_modal_resume'),
          onPressed: () {
            Navigator.of(context).pop();
            widget.onAction(_StopModalAction.resume);
          },
          child: Text(l10n.stopMountResume),
        ),
        adaptiveDialogAction(
          context,
          key: const ValueKey('stop_modal_skip'),
          onPressed: () {
            Navigator.of(context).pop();
            widget.onAction(_StopModalAction.skipTarget);
          },
          child: Text(l10n.planSkipTarget),
        ),
        adaptiveDialogAction(
          context,
          key: const ValueKey('stop_modal_end'),
          onPressed: () {
            Navigator.of(context).pop();
            widget.onAction(_StopModalAction.endSession);
          },
          child: Text(l10n.stopMountEndSession),
        ),
        adaptiveDialogAction(
          context,
          filled: true,
          isDefault: true,
          key: const ValueKey('stop_modal_close'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.stopMountClose),
        ),
      ],
    );
  }
}
