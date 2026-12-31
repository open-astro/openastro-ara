import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/equipment_device_status.dart';
import '../../state/app_shell_state.dart';
import '../../state/equipment/camera_state.dart';
import '../../state/equipment/live_reading.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/focus/autofocus_live_state.dart';
import '../../state/guider/guiding_tune_state.dart';
import '../../state/polar_align/polar_align_state.dart';
import '../../state/preflight/preflight_state.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../state/settings/phd2_settings_state.dart';
import '../../state/settings/settings_nav.dart';
import '../../state/setup/setup_readiness.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/polar_align_error_text.dart';
import '../../widgets/equipment/old_reading_text.dart';
import '../../widgets/fit_pane.dart';
import '../../widgets/focus/focusing_pane.dart';
import '../../widgets/guider/guider_setup_wizard.dart';
import '../../widgets/guider/guiding_step_card.dart';
import '../../widgets/imaging/polar_align_panel.dart';
import '../../widgets/page_with_stop.dart';
import '../../widgets/preflight/pre_sleep_check.dart';
import '../../widgets/rig_setup_window.dart';
import '../calibration/calibration_screen.dart';

/// Setup tab — the dusk ritual as a two-pane surface (§25 flow redesign).
/// Left: the checklist (Connect equipment → Smart Focus → Polar align →
/// Guiding → Calibration frames → Before you sleep), each row with a live readiness glyph. Right: the selected step's
/// instrument. Gates are checkmarks, not dams — nothing here blocks; the rail
/// order just reads as the night (Planning → Checklist → Sequence → Live).
class SetupTab extends ConsumerWidget {
  const SetupTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown = ref.watch(setupStepProvider);
    final select = ref.read(setupStepProvider.notifier).select;
    // §58.14 — the bedtime card's Adjust lands on the Before you sleep step.
    ref.listen(setupPreSleepRequestProvider, (prev, next) {
      if (next != prev) select(SetupStep.preSleep);
    });
    final list = Material(
      color: AraColors.bgPanel,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          // Gap 2 (ADR 0027): what the rig still needs, until done.
          RigSetupList(
            compact: true,
            onlyMissing: true,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            onFix: (gap) => openStandardRigSetupFix(context, ref, gap),
          ),
          _ChecklistRow(
            step: SetupStep.connect,
            selected: shown,
            title: context.l10n.checklistConnect,
            onTap: select,
          ),
          _ChecklistRow(
            step: SetupStep.focus,
            selected: shown,
            title: 'Smart Focus', // l10n-ok
            onTap: select,
          ),
          _ChecklistRow(
            step: SetupStep.polarAlign,
            selected: shown,
            title: context.l10n.polarKnobSection,
            onTap: select,
          ),
          _ChecklistRow(
            step: SetupStep.guiding,
            selected: shown,
            title: context.l10n.gsTitle,
            onTap: select,
          ),
          _ChecklistRow(
            step: SetupStep.calibration,
            selected: shown,
            title: context.l10n.checklistCalibration,
            onTap: select,
          ),
          _ChecklistRow(
            step: SetupStep.preSleep,
            selected: shown,
            title: context.l10n.preSleepTitle,
            onTap: select,
          ),
        ],
      ),
    );
    final pane = switch (shown) {
      SetupStep.connect => const _ConnectPane(),
      SetupStep.focus => const FocusingPane(),
      SetupStep.polarAlign => const _PolarAlignPane(),
      SetupStep.guiding => const _GuidingPane(),
      SetupStep.calibration => const _CalibrationPane(),
      SetupStep.preSleep => const _PreSleepPane(),
    };
    // Border only — the fill comes from the Material, so the ListTiles'
    // selection/ink paint on it instead of being hidden.
    const line = BorderSide(color: AraColors.border);
    return LayoutBuilder(
      builder: (context, size) {
        // Beside the list a narrow window leaves the step no room: the list
        // then stands above it and scrolls.
        final beside = size.maxWidth >= AraBreakpoints.sideBySideWidthShort;
        return Flex(
          direction: beside ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: beside ? 280 : null,
              height: beside ? null : size.maxHeight * 0.4,
              decoration: BoxDecoration(
                border: beside
                    ? const Border(right: line)
                    : const Border(bottom: line),
              ),
              child: list,
            ),
            Expanded(child: pane),
          ],
        );
      },
    );
  }
}

class _ChecklistRow extends ConsumerWidget {
  final SetupStep step;
  final SetupStep selected;
  final String title;
  final void Function(SetupStep) onTap;
  const _ChecklistRow({
    required this.step,
    required this.selected,
    required this.title,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final (state, subtitle) = switch (step) {
      SetupStep.connect => (
        ref.watch(setupConnectStateProvider),
        _connectSubtitle(l10n, ref),
      ),
      SetupStep.focus => (
        ref.watch(setupFocusStateProvider),
        _focusSubtitle(l10n, ref),
      ),
      SetupStep.polarAlign => (
        ref.watch(setupPolarAlignStateProvider),
        _polarAlignSubtitle(l10n, ref),
      ),
      SetupStep.guiding => (
        _guidingState(ref),
        GuidingStepCard.rowSubtitle(
          l10n,
          ref.watch(guidingTuneProvider).tune,
        ),
      ),
      // No completion signal for calibration frames yet — the library is
      // reusable across nights, so the row stays a neutral shortcut.
      SetupStep.calibration => (
        SetupStepState.pending,
        l10n.checklistCalibrationAbout,
      ),
      SetupStep.preSleep => (
        ref.watch(setupPreSleepStateProvider),
        _preSleepSubtitle(l10n, ref),
      ),
    };
    return ListTile(
      selected: step == selected,
      selectedTileColor: AraColors.bgInput,
      leading: _StepGlyph(state: state),
      title: Text(title),
      subtitle: Text(
        subtitle,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => onTap(step),
    );
  }

  SetupStepState _guidingState(WidgetRef ref) {
    final tune = ref.watch(guidingTuneProvider).tune;
    if (tune.isRunning) return SetupStepState.inProgress;
    if (tune.readyTonight) return SetupStepState.done;
    if (tune.state == 'failed') return SetupStepState.problem;
    return SetupStepState.pending;
  }

  String _connectSubtitle(AppLocalizations l10n, WidgetRef ref) {
    final mount = ref.watchReading(mountProvider);
    final camera = ref.watchReading(cameraStatusProvider);
    if (mount.old case final old?) return oldReadingText(l10n, old, EquipmentDeviceType.mount);
    if (camera.old case final old?) return oldReadingText(l10n, old, EquipmentDeviceType.camera);
    final mountOk =
        mount.current?.connectionState == EquipmentConnectionState.connected;
    final cameraOk =
        camera.current?.connectionState == EquipmentConnectionState.connected;
    if (mountOk && cameraOk) return l10n.checklistMountCameraConnected;
    if (!mountOk && !cameraOk) return l10n.checklistMountCameraNotConnected;
    return mountOk ? l10n.checklistCameraNotConnected : l10n.checklistMountNotConnected;
  }

  String _focusSubtitle(AppLocalizations l10n, WidgetRef ref) {
    final live = ref.watch(autofocusLiveProvider);
    final run = live.run;
    return switch (ref.watch(setupFocusStateProvider)) {
      SetupStepState.done when run.isComplete && run.finalHfr != null && run.finalHfr! > 0 =>
        l10n.checklistInFocusAt(l10n.decimal(run.finalHfr!, 2), '${run.finalPosition}'),
      SetupStepState.done => l10n.focusCardInFocus,
      SetupStepState.inProgress => l10n.focusCardRunning,
      SetupStepState.problem => l10n.checklistFocusFailed,
      SetupStepState.pending => l10n.checklistFocusPending,
    };
  }

  String _preSleepSubtitle(AppLocalizations l10n, WidgetRef ref) {
    final checklist = ref.watch(preflightChecklistProvider);
    final acked =
        ref.watch(preflightPromptProvider).asData?.value.acknowledgedTonight ??
        false;
    final c = checklist.asData?.value;
    if (checklist.hasError) return l10n.checklistSleepUnread;
    if (c == null) return l10n.checklistSleepPending;
    if (c.hasFailure) return l10n.checklistSleepFailure;
    if (acked) {
      return c.hasWarning
          ? l10n.checklistSleepAnsweredWarnings
          : l10n.checklistSleepGood;
    }
    return c.hasWarning
        ? l10n.checklistSleepWarnings
        : l10n.checklistSleepOk;
  }

  String _polarAlignSubtitle(AppLocalizations l10n, WidgetRef ref) {
    final live = ref.watch(polarAlignLiveProvider);
    final total = live.totalErrorArcmin;
    return switch (ref.watch(setupPolarAlignStateProvider)) {
      SetupStepState.done when total != null =>
        l10n.checklistAlignedAt(l10n.decimal(total, 1)),
      SetupStepState.done => l10n.checklistAligned,
      SetupStepState.inProgress => l10n.checklistAligning,
      SetupStepState.problem =>
        polarAlignErrorText(l10n, live) ?? l10n.checklistAlignFailed,
      SetupStepState.pending => l10n.checklistNotAligned,
    };
  }
}

/// Checklist readiness glyph: green check when the gate is satisfied, amber
/// progress while underway, red on a problem, neutral dot otherwise.
class _StepGlyph extends StatelessWidget {
  final SetupStepState state;
  const _StepGlyph({required this.state});

  @override
  Widget build(BuildContext context) {
    return switch (state) {
      SetupStepState.done => const Icon(
        Icons.check_circle,
        size: 20,
        color: AraColors.accentConnected,
      ),
      SetupStepState.inProgress => const Icon(
        Icons.timelapse,
        size: 20,
        color: AraColors.accentInfo,
      ),
      SetupStepState.problem => const Icon(
        Icons.error_outline,
        size: 20,
        color: AraColors.accentError,
      ),
      SetupStepState.pending => const Icon(
        Icons.circle_outlined,
        size: 20,
        color: AraColors.textDisabled,
      ),
    };
  }
}

/// Connect step — per-device status rows with jumps to the matching Options
/// panel (the top equipment chips do the actual connect flow; this pane is the
/// checklist's "where do I look" surface).
class _ConnectPane extends ConsumerWidget {
  const _ConnectPane();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mount = ref.watchReading(mountProvider);
    final camera = ref.watchReading(cameraStatusProvider);
    return _PaneScaffold(
      title: context.l10n.checklistConnect,
      subtitle:
          context.l10n.checklistConnectAbout,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _DeviceRow(
            label: context.l10n.equipmentChipName('mount'),
            device: EquipmentDeviceType.mount,
            reading: mount,
            onConfigure: () => openSettingsPanel(ref, 'eq.mount'),
          ),
          _DeviceRow(
            label: context.l10n.equipmentChipName('camera'),
            device: EquipmentDeviceType.camera,
            reading: camera,
            onConfigure: () => openSettingsPanel(ref, 'eq.camera'),
          ),
          const SizedBox(height: 16),
          const _GuiderSection(),
        ],
      ),
    );
  }
}

/// Guider entry in the connect pane. Suggest-don't-interrupt: when the guider
/// profile looks unconfigured (no guide camera selected AND no guide optics
/// entered), the wizard gets a first-run callout and the prominent button;
/// once configured it demotes to a plain re-run affordance next to the full
/// settings link. Nothing auto-opens — the nudge lives in the page, not a
/// modal (macOS Setup Assistant energy, matching the checklist's glyphs).
class _GuiderSection extends ConsumerStatefulWidget {
  const _GuiderSection();

  /// Unconfigured = no guide camera picked. Guide optics alone don't count:
  /// a profile can carry a focal length and pixel size yet name no camera,
  /// and a fresh guider has none of its own, so nothing would ever connect.
  static bool looksUnconfigured(Phd2Settings s) => s.guiderCamera.trim().isEmpty;

  @override
  ConsumerState<_GuiderSection> createState() => _GuiderSectionState();
}

class _GuiderSectionState extends ConsumerState<_GuiderSection> {
  @override
  Widget build(BuildContext context) {
    // The guider settings load themselves from the rig (ADR 0015); until
    // they are in, the verdict waits rather than claim "not set up yet"
    // about a fully configured guider.
    final phd2 = ref.watch(phd2SettingsProvider).value;
    final unconfigured =
        phd2 != null && _GuiderSection.looksUnconfigured(phd2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          unconfigured
              ? context.l10n.checklistGuiderNotSetUp
              : context.l10n.checklistGuiderNeeded,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (unconfigured)
              FilledButton.icon(
                onPressed: () => showGuiderSetupWizard(context),
                icon: const Icon(Icons.auto_fix_high, size: 16),
                label: Text(context.l10n.checklistGuiderSetUp),
              )
            else
              TextButton.icon(
                onPressed: () => showGuiderSetupWizard(context),
                icon: const Icon(Icons.auto_fix_high, size: 16),
                label: Text(context.l10n.checklistGuiderAgain),
              ),
            TextButton.icon(
              onPressed: () => openSettingsPanel(ref, 'eq.guider'),
              icon: const Icon(Icons.tune, size: 16),
              label: Text(context.l10n.checklistGuiderSettings),
            ),
          ],
        ),
      ],
    );
  }
}

class _DeviceRow extends StatelessWidget {
  final String label;
  final EquipmentDeviceType device;
  final LiveReading<EquipmentDeviceStatus> reading;
  final VoidCallback onConfigure;
  const _DeviceRow({
    required this.label,
    required this.device,
    required this.reading,
    required this.onConfigure,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final name = reading.current?.name ?? '';
    final (color, text) = switch (reading.current?.connectionState) {
      _ when reading.old != null => (
        reading.old == OldReading.readFailed ? AraColors.accentError : AraColors.textDisabled,
        oldReadingText(l10n, reading.old!, device),
      ),
      EquipmentConnectionState.connected => (
        AraColors.accentConnected,
        name.isEmpty ? l10n.shellConnected : name,
      ),
      EquipmentConnectionState.connecting => (
        AraColors.accentInfo,
        l10n.checklistConnecting,
      ),
      EquipmentConnectionState.waiting => (
        AraColors.accentInfo,
        l10n.equipmentWaiting(device.name),
      ),
      EquipmentConnectionState.error => (AraColors.accentError, l10n.equipmentErrorChip),
      _ => (AraColors.textDisabled, l10n.shellNotConnected),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(Icons.circle, size: 10, color: color),
          const SizedBox(width: 8),
          // The button goes under the words where the line is too short.
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 72),
                      child: Text(
                        label,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    Text(
                      text,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AraColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                TextButton(
                  onPressed: onConfigure,
                  child: Text(l10n.checklistConfigure),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Polar-align step — the §45 bullseye instrument, moved here from the Live
/// tab (Live is telemetry-only; alignment is a setup ritual).
class _PolarAlignPane extends StatelessWidget {
  const _PolarAlignPane();

  @override
  Widget build(BuildContext context) {
    // Fills the window; scrolls only when it is shorter than the readouts.
    return FitPane(
      padding: EdgeInsets.all(AraBreakpoints.isShort(context) ? 8 : 12),
      child: const PolarAlignPanel(),
    );
  }
}

/// Guiding step — move to the tuning spot, calibrate, then the Guiding
/// Assistant: one calibration that every target tonight reuses.
class _GuidingPane extends ConsumerWidget {
  const _GuidingPane();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // While the step runs it uses the whole pane: the steps beside a large
    // guide picture, the calibration plot and the guide graph, in one window.
    final running = ref.watch(
      guidingTuneProvider.select((s) => s.tune.isRunning),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: running ? 1600 : 640),
          child: const GuidingStepCard(standard: true),
        ),
      ),
    );
  }
}

/// Calibration step — shortcut into the full-screen §39.10 calibration
/// screen (sessions, matching flats, the dark library).
class _CalibrationPane extends StatelessWidget {
  const _CalibrationPane();

  @override
  Widget build(BuildContext context) {
    return _PaneScaffold(
      title: context.l10n.checklistCalibration,
      subtitle:
          context.l10n.checklistCalibrationPane,
      child: Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed: () => Navigator.of(context).push(
            AraPageRoute<void>(builder: (_) => const CalibrationScreen()),
          ),
          icon: const Icon(Icons.flare_outlined, size: 16),
          label: Text(context.l10n.checklistOpenCalibration),
        ),
      ),
    );
  }
}

class _PaneScaffold extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget child;
  const _PaneScaffold({
    required this.title,
    required this.subtitle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: AraColors.textSecondary),
            ),
            const SizedBox(height: 20),
            child,
          ],
        ),
      ),
    );
  }
}

/// §58.14 — Before you sleep: the pre-flight check, as Simple Mode's page.
class _PreSleepPane extends StatelessWidget {
  const _PreSleepPane();

  @override
  Widget build(BuildContext context) => _PaneScaffold(
    title: context.l10n.preSleepTitle,
    subtitle: context.l10n.preSleepHint,
    child: const PreSleepCheck(),
  );
}
