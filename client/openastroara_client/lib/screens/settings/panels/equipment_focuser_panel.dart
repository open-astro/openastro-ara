import 'package:material_ui/material_ui.dart';
import '../../../widgets/status_indicator.dart' show StatusBlink;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/equipment_device_status.dart';
import '../../../models/focuser_status.dart';
import '../../../services/autofocus_api.dart';
import '../../../state/equipment/focuser_state.dart';
import '../../../state/focus/autofocus_live_state.dart';
import '../../../state/focus/autofocus_step_size_state.dart';
import '../../../state/settings/advanced_settings_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../state/settings/settings_nav.dart';
import '../../../state/simple_mode_state.dart';
import '../../../state/stop_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../widgets/help_icon.dart';
import '../../../widgets/equipment/equipment_connection_card.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../../util/friendly_error.dart';
import '../../../util/typed_number.dart';
import '../../../l10n/l10n.dart';
import '../../../widgets/adaptive_controls.dart';

/// §37.4 Focuser panel. Shows the connected focuser's live position / temperature
/// and a move control via the shared connection card. The §37.11 autofocus
/// settings live in their own editable panel (Imaging → Autofocus); this links there.
class EquipmentFocuserPanel extends ConsumerWidget {
  const EquipmentFocuserPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(focuserProvider);
    final notifier = ref.read(focuserProvider.notifier);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        SettingsSectionHeader(context.l10n.wizardReviewSecConnection),
        EquipmentConnectionCard<FocuserStatus>(
          status: status,
          deviceType: EquipmentDeviceType.focuser,
          deviceTypeLabel: context.l10n.equipmentTypeWord('focuser'),
          emptyLabel: context.l10n.equipmentNone('focuser'),
          onConnect: notifier.connect,
          onDisconnect: notifier.disconnect,
          onReconnect: notifier.reconnect,
          onForget: notifier.forget,
          onRetry: notifier.refresh,
          connectedBody: (context, s) => _FocuserBody(status: s),
          stop: (last) => last.calibration == 'calibrating'
              ? const _CalibrationStop()
              : last.canHalt
              ? const _FocuserStop()
              : null,
        ),
        AutoConnectRow(EquipmentDeviceType.focuser),
        SettingsSectionHeader(context.l10n.deviceAutofocus),
        // §59 — trigger one V-curve sweep with the profile's autofocus settings.
        // Runs as a daemon background job; the row polls it to a terminal state.
        // Enabled only while a focuser is connected (the sweep also needs the
        // camera, but the daemon fail-louds that — the job row shows the reason).
        _RunAutofocusRow(
          focuserConnected: status.asData?.value?.isConnected ?? false,
        ),
        // #1544: the step size the next sweep would use, read beside the
        // focuser it belongs to; it is edited, with its other inputs, in the
        // Autofocus panel only.
        // #2036: Advanced Mode has no toggle and always shows it.
        if (!ref.watch(simpleModeActiveProvider) ||
            (ref.watch(advancedSettingsProvider).value ?? true))
          if (ref.watch(autofocusStepSizeProvider).value case final derived?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                derivedStepSizeText(context.l10n, derived),
                key: const Key('focuser-derived-step-size'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        // The editable autofocus settings (temp compensation, AF-after-filter-change,
        // trigger temp delta — saved per profile) live in their own panel; link there
        // rather than duplicate them here.
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => ref
                .read(selectedSettingsPanelProvider.notifier)
                .select('img.autofocus'),
            icon: const Icon(Icons.tune, size: 16),
            label: Text(context.l10n.focuserPanelAutofocusLink),
          ),
        ),
      ],
    );
  }
}

/// Runs [action] and says [failed] when the rig did not take it.
Future<void> _run(
  BuildContext context,
  Future<bool> Function() action,
  String failed,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  try {
    if (!await action()) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.deviceBusyDetail)));
    }
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text('$failed: ${failureReason(l10n, e)}'),
        backgroundColor: AraColors.accentError,
      ),
    );
  }
}

/// Stops the focuser, whatever its reading says: never disabled and never asks,
/// as the rotator's.
class _FocuserStop extends ConsumerWidget {
  const _FocuserStop();

  @override
  Widget build(BuildContext context, WidgetRef ref) => OutlinedButton(
    key: const Key('focuser-stop'),
    onPressed: ref.read(stopProvider.notifier).focuser,
    child: Text(context.l10n.deviceStop),
  );
}

/// Ends the calibration, which drives the focuser from end to end.
class _CalibrationStop extends ConsumerWidget {
  const _CalibrationStop();

  @override
  Widget build(BuildContext context, WidgetRef ref) => FilledButton(
    key: const Key('focuser-calibrate-stop'),
    style: FilledButton.styleFrom(
      backgroundColor: AraColors.emergencyStop,
      foregroundColor: AraColors.selectionFg,
    ),
    onPressed: ref.read(stopProvider.notifier).focuser,
    child: Text(context.l10n.deviceStop),
  );
}

/// The connected focuser's live body: position + temperature + temp-comp state,
/// and a move-to-target control. A ConsumerStatefulWidget so the target field has
/// a controller and can dispatch the move.
class _FocuserBody extends ConsumerStatefulWidget {
  final FocuserStatus status;
  const _FocuserBody({required this.status});

  @override
  ConsumerState<_FocuserBody> createState() => _FocuserBodyState();
}

class _FocuserBodyState extends ConsumerState<_FocuserBody> {
  // Seeded once from the current position. Intentionally NOT reseeded on live
  // updates — this is the user's target, not a live value (the live position is
  // shown separately), so a background poll can't clobber what they're typing.
  late final TextEditingController _target = TextEditingController(
    text: widget.status.position?.toString() ?? '',
  );

  // Whether this move should enable the device's temperature compensation. Seeded
  // from the current state; the user toggles it per move (only shown when the
  // device supports temp-comp — it's the only way the daemon exposes setting it).
  late bool _useTempComp = widget.status.tempCompEnabled;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.status;
    if (s.isConnecting) return Text(context.l10n.domePanelReadingSettings);
    if (s.connectionState == EquipmentConnectionState.error) {
      return Row(
        children: [
          const Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(context.l10n.equipmentReadFailed('focuser'))),
        ],
      );
    }
    final caps = s.capabilities;
    // Absolute focusers take a destination (0..max, digits only); relative focusers
    // take a signed step delta (negative = inward), so allow a leading '-' and
    // don't clamp to the absolute range.
    final absolute = caps?.absoluteFocuser ?? true;
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row(l10n.focuserPosition, s.position?.toString() ?? '—'),
        if (s.temperature != null)
          _row(l10n.deviceTemperature, '${l10n.decimal(s.temperature!, 1)} °C'),
        _row(
          l10n.focuserPanelTempComp,
          s.tempCompEnabled ? l10n.deviceOn : l10n.deviceOff,
        ),
        if (s.isMoving)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: StatusBlink(
              on: true,
              child: Text(
                l10n.deviceMoving,
                style: const TextStyle(color: AraColors.accentConnected),
              ),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 140,
              child: TextField(
                controller: _target,
                keyboardType: TextInputType.number,
                inputFormatters: absolute
                    ? NumberInput.unsignedInt
                    : NumberInput.signedInt,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: absolute
                      ? l10n.deviceTargetShort
                      : l10n.focuserPanelSteps,
                  helperText: absolute
                      ? (caps != null && caps.maxPosition > caps.minPosition
                            ? l10n.focuserPanelRange(
                                caps.minPosition,
                                caps.maxPosition,
                              )
                            : null)
                      : l10n.focuserPanelRelative,
                ),
              ),
            ),
            FilledButton(
              onPressed: s.isMoving ? null : () => _move(caps, absolute),
              child: Text(l10n.equipmentMove),
            ),
            if (s.canHalt) const _FocuserStop(),
            HelpIcon(helpKey: 'eq.focuser.move', device: s.name),
          ],
        ),
        if (!s.canHalt) Text(l10n.refusalFocuserCannotStop),
        if (caps?.canTempComp ?? false)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                AdaptiveCheckbox(
                  value: _useTempComp,
                  onChanged: (v) => setState(() => _useTempComp = v ?? false),
                ),
                Flexible(
                  child: Text(l10n.focuserPanelUseTempComp),
                ),
              ],
            ),
          ),
        ..._positionActions(s),
      ],
    );
  }

  // Set zero asked, waiting for its confirm.
  bool _askZero = false;

  /// The driver's Set zero and Calibrate travel, each only when it offers it
  /// (ADR 0009: the same daemon routes Simple Mode's Focuser window uses).
  List<Widget> _positionActions(FocuserStatus s) {
    final c = s.capabilities;
    if (c == null || !(c.canSetZero || c.canCalibrate)) return const [];
    final l10n = context.l10n;
    final calibrating = s.calibration == 'calibrating';
    final still = !s.isMoving && !calibrating;
    final pos = s.position ?? 0;
    final n = ref.read(focuserProvider.notifier);
    return [
      const SizedBox(height: 12),
      if (c.canSetZero) ...[
        Row(
          children: [
            Expanded(child: Text(l10n.focuserSetZeroHint)),
            OutlinedButton(
              key: const Key('focuser-set-zero'),
              onPressed: still && !_askZero && pos != 0
                  ? () => setState(() => _askZero = true)
                  : null,
              child: Text(l10n.focuserSetZeroButton),
            ),
          ],
        ),
        if (_askZero)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(child: Text(l10n.focuserSetZeroAsk('$pos'))),
                TextButton(
                  onPressed: () => setState(() => _askZero = false),
                  child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
                ),
                FilledButton(
                  key: const Key('focuser-set-zero-confirm'),
                  onPressed: () =>
                      _runAction(n.setZero, l10n.focuserCouldntSetZero),
                  child: Text(l10n.focuserSetZero),
                ),
              ],
            ),
          ),
      ],
      if (c.canCalibrate) ...[
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                switch (s.calibration) {
                  'calibrating' => l10n.focuserCalibrating,
                  'calibrated' => l10n.focuserCalibrated,
                  _ => l10n.focuserCalibrateHint,
                },
              ),
            ),
            calibrating
                ? const _CalibrationStop()
                : OutlinedButton(
                    key: const Key('focuser-calibrate'),
                    onPressed: still
                        ? () => _runAction(
                            n.calibrate,
                            l10n.focuserCouldntCalibrate,
                          )
                        : null,
                    child: Text(l10n.focuserCalibrateButton),
                  ),
          ],
        ),
      ],
    ];
  }

  Future<void> _runAction(Future<bool> Function() action, String failed) {
    setState(() => _askZero = false);
    return _run(context, action, failed);
  }

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(value),
      ],
    ),
  );

  Future<void> _move(FocuserCapabilities? caps, bool absolute) async {
    final messenger = ScaffoldMessenger.of(context);
    final raw = context.l10n.readWhole(_target.text);
    if (raw == null) {
      messenger.showSnackBar(
        SnackBar(content: Text(context.l10n.focuserPanelEnterTarget)),
      );
      return;
    }
    // Clamp an absolute target to the device range (a typo can't drive past
    // limits) — but only when the range is actually known (max > min); a missing
    // max_position must not collapse the clamp to [0,0] and command a move to 0.
    // A relative step delta is sent as-is. Reflect the value actually sent back
    // into the field so it doesn't read a stale out-of-range number.
    final target =
        (absolute && caps != null && caps.maxPosition > caps.minPosition)
        ? raw.clamp(caps.minPosition, caps.maxPosition)
        : raw;
    if (mounted && target != raw) _target.text = target.toString();
    final l10n = context.l10n;
    try {
      final performed = await ref
          .read(focuserProvider.notifier)
          .move(target, useTempComp: _useTempComp);
      if (!performed) {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.filterDropdownBusy)),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${l10n.errorCouldnt(l10n.actionMoveIt)}: ${failureReason(l10n, e)}',
          ),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }
}

/// §59 — the "Run autofocus" control: starts the daemon's V-curve sweep as a
/// background job and polls it to a terminal state, surfacing progress and the
/// failure reason inline. A duplicate tap while a sweep runs joins the running
/// job (daemon single-job-per-type), so the button simply disables while busy.
class _RunAutofocusRow extends ConsumerStatefulWidget {
  final bool focuserConnected;
  const _RunAutofocusRow({required this.focuserConnected});

  @override
  ConsumerState<_RunAutofocusRow> createState() => _RunAutofocusRowState();
}

class _RunAutofocusRowState extends ConsumerState<_RunAutofocusRow> {
  bool _running = false;
  String? _result; // last terminal outcome, shown under the button
  bool _lastFailed = false;
  ({int done, int total})? _at; // the frames of the run that goes on

  Future<void> _run() async {
    final api = ref.read(autofocusApiProvider);
    if (api == null) return;
    setState(() {
      _running = true;
      _result = null;
      _lastFailed = false;
      _at = null;
    });
    try {
      final started = await api.start();
      var job = started;
      // Poll to terminal. A sweep is minutes of moves + probe exposures; 2s is
      // plenty responsive without hammering the daemon. Stop polling if this
      // panel is disposed mid-sweep — the daemon job keeps running regardless.
      //
      // Transient poll errors must NOT end the tracking (matching the device
      // liveness-poll convention): the daemon job keeps running through a
      // dropped request, and declaring failure on one blip would mislead the
      // user about a sweep that may complete moments later. Only a sustained
      // outage (~30s of consecutive failures) gives up — on the TRACKING, with
      // a message that says exactly that.
      var consecutivePollFailures = 0;
      const maxConsecutivePollFailures = 15;
      while (!job.isTerminal) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted) return;
        AutofocusJob? polled;
        try {
          polled = await api.job(job.jobId);
          consecutivePollFailures = 0;
        } catch (e) {
          if (++consecutivePollFailures >= maxConsecutivePollFailures) {
            if (!mounted) return;
            setState(() {
              _running = false;
              _lastFailed = true;
              _result = context.l10n.focuserAutofocusLostContact;
            });
            debugPrint(
              '[autofocus] poll gave up after $consecutivePollFailures consecutive failures: $e',
            );
            return;
          }
          continue; // transient blip — keep tracking
        }
        // Live probe count from the daemon's per-probe job ticks (3/9 …).
        if (polled != null && polled.total > 0 && mounted) {
          setState(() => _at = (done: polled!.done, total: polled.total));
        }
        if (polled == null) {
          // The daemon no longer knows the job. Its in-memory store never
          // evicts, so this means the daemon LOST STATE mid-sweep (a restart)
          // — the sweep was never confirmed terminal and the focuser may sit
          // at an arbitrary probe position. Say so; never report "finished".
          if (!mounted) return;
          setState(() {
            _running = false;
            _lastFailed = true;
            _result = context.l10n.focuserAutofocusLostTrack;
          });
          return;
        }
        job = polled;
      }
      if (!mounted) return;
      final l10n = context.l10n;
      setState(() {
        _running = false;
        _lastFailed = job.state == 'failed';
        _result = switch (job.state) {
          'complete' => l10n.focuserAutofocusComplete,
          'failed' => job.errorMessage ?? l10n.focusCardFailedSeeLogs,
          'cancelled' => l10n.focusAutofocusCancelled,
          _ => l10n.focuserAutofocusFinished,
        };
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _lastFailed = true;
        _result = failureReason(context.l10n, e);
      });
      debugPrint('[autofocus] run failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Also one that a plan, or the other look, started.
    final runs =
        _running ||
        ref.watch(autofocusLiveProvider.select((live) => live.run.isRunning));
    final canRun =
        widget.focuserConnected &&
        !runs &&
        ref.watch(autofocusApiProvider) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: canRun ? _run : null,
              icon: runs
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: AdaptiveProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.center_focus_strong, size: 16),
              label: Text(
                !runs
                    ? l10n.focusRunAutofocus
                    : switch (_at) {
                        (:final done, :final total) =>
                          l10n.focuserAutofocusingAt(done, total),
                        null => l10n.focuserAutofocusing,
                      },
              ),
            ),
            if (runs)
              OutlinedButton(
                key: const Key('focuser-autofocus-cancel'),
                onPressed: ref.read(autofocusLiveProvider.notifier).cancel,
                child: Text(l10n.deviceCancelAutofocus),
              ),
          ],
        ),
        if (!widget.focuserConnected)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              l10n.focuserAutofocusConnect,
              style: const TextStyle(fontSize: 12, color: AraColors.textSecondary),
            ),
          ),
        if (_result != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _result!,
              style: TextStyle(
                fontSize: 12,
                color: _lastFailed
                    ? AraColors.accentError
                    : AraColors.textSecondary,
              ),
            ),
          ),
      ],
    );
  }
}
