import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/settings/advanced_settings_state.dart';
import '../../state/settings/panel_save_registry.dart';
import '../../state/settings/settings_nav.dart';
import '../../theme/ara_colors.dart';
import '../../widgets/command_palette.dart';
import 'panels/diagnostics_mode_panel.dart';
import 'panels/equipment_camera_panel.dart';
import 'panels/equipment_dome_panel.dart';
import 'panels/equipment_filter_wheel_panel.dart';
import 'panels/equipment_flat_panel.dart';
import 'panels/equipment_focuser_panel.dart';
import 'panels/equipment_guider_panel.dart';
import 'panels/equipment_mount_panel.dart';
import 'panels/equipment_rotator_panel.dart';
import 'panels/equipment_safety_monitor_panel.dart';
import 'panels/equipment_switch_panel.dart';
import 'panels/equipment_weather_panel.dart';
import 'panels/generic_placeholder_panel.dart';
import 'panels/imaging_autofocus_panel.dart';
import 'panels/imaging_polar_panel.dart';
import 'panels/imaging_unguided_panel.dart';
import 'panels/imaging_defaults_panel.dart';
import 'panels/imaging_plate_solve_panel.dart';
import 'panels/camera_electronics_panel.dart';
import 'panels/filter_set_panel.dart';
import 'panels/about_panel.dart';
import '../../state/simple_mode_state.dart';
import 'panels/experimental_panel.dart';
import 'panels/optics_panel.dart';
import 'panels/profile_active_panel.dart';
import 'panels/profile_wizard_panel.dart';
import 'panels/safety_policies_panel.dart';
import 'panels/safety_site_panel.dart';
import 'panels/session_calibration_panel.dart';
import 'panels/session_filenames_panel.dart';
import 'panels/session_notifications_panel.dart';
import 'panels/sky_data_panel.dart';
import '../tabs/support_tab.dart';
import 'panels/session_stats_panel.dart';
import 'panels/storage_panel.dart';
import '../../widgets/adaptive_controls.dart';

/// Settings shell per §25.5.5 — tree on the left, selected panel on the
/// right. Replaces the Phase 12a OptionsTab placeholder. Phase 12h.1 ships
/// 3 fully-rendered panels (Imaging Defaults, Storage, Diagnostics Mode) +
/// placeholders for the rest. Phase 12h.2 fills in the remaining panels +
/// wires persistence; 12h.3 layers the §61 ⌘K smart search on top.
class SettingsShell extends ConsumerWidget {
  const SettingsShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedId = ref.watch(selectedSettingsPanelProvider);
    final selectedInfo = findPanelInfo(selectedId);
    // Companion Mode: the Experimental toggle is not reachable.
    final companion = ref.watch(companionModeProvider);
    final hidden = companion && selectedId == 'app.experimental';

    return Row(
      children: [
        SizedBox(
          width: 260,
          child: Container(
            decoration: const BoxDecoration(
              color: AraColors.bgPanel,
              border: Border(right: BorderSide(color: AraColors.border)),
            ),
            child: _SettingsTree(
              selectedId: selectedId,
              companion: companion,
              onSelect: ref.read(selectedSettingsPanelProvider.notifier).select,
            ),
          ),
        ),
        Expanded(
          child: Column(
            children: [
              _PanelHeader(
                info: hidden ? findPanelInfo('app.changelog') : selectedInfo,
              ),
              Expanded(
                child: _PanelBody(
                  panelId: hidden ? 'app.changelog' : selectedId,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsTree extends StatelessWidget {
  final String selectedId;
  final ValueChanged<String> onSelect;
  final bool companion;

  const _SettingsTree({
    required this.selectedId,
    required this.onSelect,
    required this.companion,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        for (final group in settingsSidebarGroups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              group.label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: AraColors.textSecondary,
                letterSpacing: 0.5,
              ),
            ),
          ),
          for (final panel in group.panels)
            if (!(companion && panel.id == 'app.experimental'))
              _PanelRow(
                panel: panel,
                selected: panel.id == selectedId,
                onTap: () => onSelect(panel.id),
              ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }
}

class _PanelRow extends StatelessWidget {
  final SettingsPanelInfo panel;
  final bool selected;
  final VoidCallback onTap;
  const _PanelRow({
    required this.panel,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(28, 8, 16, 8),
        color: selected ? AraColors.selectionBg.withValues(alpha: 0.25) : null,
        child: Row(
          children: [
            Expanded(
              child: Text(
                panel.label,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            if (selected)
              const Icon(
                Icons.chevron_right,
                size: 16,
                color: AraColors.textSecondary,
              ),
          ],
        ),
      ),
    );
  }
}

class _PanelHeader extends ConsumerStatefulWidget {
  final SettingsPanelInfo? info;
  const _PanelHeader({required this.info});

  @override
  ConsumerState<_PanelHeader> createState() => _PanelHeaderState();
}

class _PanelHeaderState extends ConsumerState<_PanelHeader> {
  // Busy flag for the header Save: the panel's registered save() owns error
  // reporting; the header only shows progress and guards double-taps.
  bool _saving = false;

  Future<void> _save(Future<void> Function() action) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The visible panel's Save action, registered via PanelSaveRegistration.
    // In fixed chrome (not the panel's scroll view) so it is ALWAYS visible —
    // panels used to hide Save below the fold of long forms.
    final saveAction = ref.watch(panelSaveActionProvider);
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        color: AraColors.bgPanel,
        border: Border(bottom: BorderSide(color: AraColors.border)),
      ),
      // A narrow window or large text: the title ends in an ellipsis and
      // search shrinks to its icon, so the row never overflows.
      child: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            Expanded(
              child: Text(
                widget.info?.label ?? 'Settings',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (saveAction != null) ...[
              FilledButton.icon(
                onPressed: _saving ? null : () => _save(saveAction),
                icon: _saving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: AdaptiveProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save, size: 16),
                label: Text(_saving ? 'Saving…' : 'Save'),
              ),
              const SizedBox(width: 12),
            ],
            // #1544 — the one global Advanced toggle, on by default: off shows
            // only the Autofocus panel's Simple tier. #2036: Simple Mode's
            // Settings only; Advanced Mode shows every tier and has no switch.
            if (ref.watch(simpleModeActiveProvider)) ...[
              MergeSemantics(
                child: Row(
                  children: [
                    Text(
                      context.l10n.settingsAdvancedToggle,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    Switch(
                      key: const Key('settings-advanced-toggle'),
                      value: ref.watch(advancedSettingsProvider).value ?? true,
                      onChanged: (v) =>
                          ref.read(advancedSettingsProvider.notifier).set(v),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
            ],
            // §61 smart search — opens the global command palette (also
            // reachable via ⌘K / Ctrl+K from anywhere in AppShell). Hint
            // adapts to host platform so the displayed shortcut matches
            // what the user can actually press.
            Builder(
              builder: (context) {
                final shortcutLabel =
                    Theme.of(context).platform == TargetPlatform.macOS
                    ? '⌘K'
                    : 'Ctrl+K';
                final label = 'Search settings ($shortcutLabel)';
                if (box.maxWidth <
                    MediaQuery.textScalerOf(context).scale(640)) {
                  return IconButton(
                    key: const Key('settings-search-compact'),
                    tooltip: label,
                    onPressed: () => showCommandPalette(context),
                    icon: const Icon(Icons.search, size: 16),
                  );
                }
                return TextButton.icon(
                  onPressed: () => showCommandPalette(context),
                  icon: const Icon(Icons.search, size: 16),
                  label: Text(label),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _PanelBody extends StatelessWidget {
  final String panelId;
  const _PanelBody({required this.panelId});

  @override
  Widget build(BuildContext context) {
    return switch (panelId) {
      'eq.camera' => const EquipmentCameraPanel(),
      'eq.mount' => const EquipmentMountPanel(),
      'eq.focuser' => const EquipmentFocuserPanel(),
      'eq.filterwheel' => const EquipmentFilterWheelPanel(),
      'eq.rotator' => const EquipmentRotatorPanel(),
      'eq.guider' => const EquipmentGuiderPanel(),
      'eq.flat' => const EquipmentFlatPanel(),
      'eq.dome' => const EquipmentDomePanel(),
      'eq.weather' => const EquipmentWeatherPanel(),
      'eq.safety' => const EquipmentSafetyMonitorPanel(),
      'eq.switch' => const EquipmentSwitchPanel(),
      'img.defaults' => const ImagingDefaultsPanel(),
      'img.optics' => const OpticsPanel(),
      'img.electronics' => const CameraElectronicsPanel(),
      'img.filterset' => const FilterSetPanel(),
      'img.autofocus' => const ImagingAutofocusPanel(),
      'img.platesolve' => const ImagingPlateSolvePanel(),
      'img.unguided' => const ImagingUnguidedPanel(),
      'img.polar' => const ImagingPolarPanel(),
      'session.storage' => const StoragePanel(),
      'session.filenames' => const SessionFilenamesPanel(),
      'session.notifications' => const SessionNotificationsPanel(),
      'session.calibration' => const SessionCalibrationPanel(),
      'session.stats' => const SessionStatsPanel(),
      'safety.policies' => const SafetyPoliciesPanel(),
      'safety.diagnostics' => const DiagnosticsModePanel(),
      'safety.site' => const SafetySitePanel(),
      'sky.data' => const SkyDataPanel(),
      'profile.active' => const ProfileActivePanel(),
      'profile.wizard' => const ProfileWizardPanel(),
      'app.experimental' => const ExperimentalPanel(),
      'app.changelog' => const AboutPanel(),
      'support.logs' => const SupportTab(),
      _ => GenericPlaceholderPanel(
        panelId: panelId,
        label: findPanelInfo(panelId)?.label ?? panelId,
        note: 'This section is not available yet.',
      ),
    };
  }
}
