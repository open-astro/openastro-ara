import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/app_shell_state.dart' show selectedTabIndexProvider;
import '../../state/settings/advanced_settings_state.dart';
import '../../state/settings/migrated_sections.dart';
import '../../state/settings/panel_save_registry.dart';
import '../../state/settings/settings_nav.dart';
import '../../theme/ara_colors.dart';
import '../../widgets/ask_before_losing_work.dart';
import '../../widgets/command_palette.dart';
import '../../widgets/settings/editable_field.dart' show SettingTyped;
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
import 'panels/app_language_panel.dart';
import '../../state/simple_mode_state.dart';
import 'panels/optics_panel.dart';
import 'panels/profile_active_panel.dart';
import 'panels/profile_rig_panel.dart';
import 'panels/profile_wizard_panel.dart';
import 'panels/safety_policies_panel.dart';
import 'panels/safety_site_panel.dart';
import 'panels/session_calibration_panel.dart';
import 'panels/session_filenames_panel.dart';
import 'panels/session_notifications_panel.dart';
import 'panels/sky_data_panel.dart';
import 'panels/remote_access_panel.dart';
import 'panels/software_panel.dart';
import '../simple/phone_page.dart' show phonePageSideways;
import '../simple/simple_shell.dart' show simpleRailScale;
import '../../widgets/scroll_from_beside.dart';
import '../../widgets/update_dot.dart';
import '../tabs/support_tab.dart';
import 'panels/session_stats_panel.dart';
import 'panels/storage_panel.dart';
import '../../widgets/adaptive_controls.dart';

/// Settings shell per §25.5.5 — tree on the left, selected panel on the
/// right. Replaces the Phase 12a OptionsTab placeholder. Phase 12h.1 ships
/// 3 fully-rendered panels (Imaging Defaults, Storage, Diagnostics Mode) +
/// placeholders for the rest. Phase 12h.2 fills in the remaining panels +
/// wires persistence; 12h.3 layers the §61 ⌘K smart search on top.
///
/// Where the two don't fit side by side (a phone, a narrow window), the list
/// comes first and a page takes its place; [settingsPlaceProvider] says which.
class SettingsShell extends ConsumerStatefulWidget {
  const SettingsShell({super.key});

  /// The narrowest room for the list beside a page.
  static const double sideBySide = 600;

  /// The widest a page gets in Simple Mode, at 1x text.
  static const double widestInSimple = 760;

  @override
  ConsumerState<SettingsShell> createState() => _SettingsShellState();
}

class _SettingsShellState extends ConsumerState<SettingsShell> {
  // A field of the page holds text that the setting does not have yet.
  bool _typed = false;

  // Keeps the page, and what is being typed in it, when the window is turned.
  final _page = GlobalKey();

  /// Takes what is being typed as if the field had been left. At once, so it
  /// counts before the page goes.
  void _takeTyped() {
    if (!_typed) return;
    setState(() => _typed = false);
    FocusManager.instance
      ..primaryFocus?.unfocus()
      ..applyFocusChangesIfNeeded();
  }

  /// Back, where it may not simply close the page.
  void _back(bool toList) {
    if (toList) {
      ref.read(settingsPlaceProvider.notifier).show(SettingsPlace.list);
      return;
    }
    _takeTyped();
    if (hasUnsavedSettings(ProviderScope.containerOf(context, listen: false))) {
      unawaited(_leaveSettings(context));
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Another page, the list or another tab: the old page is still there now.
    for (final way in [
      selectedSettingsPanelProvider,
      settingsPlaceProvider,
      selectedTabIndexProvider,
    ]) {
      ref.listen<Object>(way, (_, _) => _takeTyped());
    }
    final selectedId = ref.watch(selectedSettingsPanelProvider);
    final place = ref.watch(settingsPlaceProvider);
    final simple = ref.watch(simpleModeActiveProvider);
    // Simple Mode shows the settings as saved, so it asks before it goes back
    // there with changes that are not. In the full UI the tab keeps them.
    var unsaved = false;
    if (simple) {
      for (final s in migratedSections) {
        ref.watch(s.provider);
        unsaved |= ref.read(s.provider.notifier).hasUnsavedEdits;
      }
    }
    final groups = simple
        ? simpleSettingsGroups
        : settingsSidebarGroups;
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < SettingsShell.sideBySide;
        final page = NotificationListener<SettingTyped>(
          key: _page,
          onNotification: (n) {
            if (n.waiting != _typed) setState(() => _typed = n.waiting);
            return true;
          },
          child: Column(
            children: [
              _PanelHeader(
                info: findPanelInfo(selectedId),
                alone: narrow,
                beforeSave: _takeTyped,
              ),
              Expanded(
                child: !simple
                    ? _PanelBody(panelId: selectedId)
                    // A field as wide as a computer's window is hard to read
                    // across.
                    : ScrollFromBeside(
                        alignment: Alignment.topLeft,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth:
                                SettingsShell.widestInSimple *
                                simpleRailScale(context),
                          ),
                          child: _PanelBody(panelId: selectedId),
                        ),
                      ),
              ),
            ],
          ),
        );
        final list = DecoratedBox(
          decoration: const BoxDecoration(
            color: AraColors.bgPanel,
            border: Border(right: BorderSide(color: AraColors.border)),
          ),
          child: _SettingsTree(
            groups: groups,
            rowHeight: simple ? 44 : 0,
            selectedId: narrow ? null : selectedId,
            onSelect: ref.read(selectedSettingsPanelProvider.notifier).select,
          ),
        );
        final toList = narrow && place == SettingsPlace.pageFromList;
        return PopScope(
          // An iPhone's swipe back works only while this is true: it cannot
          // ask, so it waits for Back once something is typed or not saved.
          canPop: !toList && !unsaved && !(simple && _typed),
          onPopInvokedWithResult: (popped, _) {
            if (!popped) _back(toList);
          },
          child: !narrow
              ? Row(
                  children: [
                    SizedBox(width: 260, child: list),
                    Expanded(child: page),
                  ],
                )
              : place == SettingsPlace.list
              ? Column(
                  children: [
                    const _ListHeader(),
                    Expanded(child: list),
                  ],
                )
              : page,
        );
      },
    );
  }
}

/// Closes the settings over Simple Mode, for [page] of its own or to go back,
/// unless unsaved changes would be lost and the person keeps editing.
Future<void> _leaveSettings(BuildContext context, [String? page]) async {
  if (await mayLoseUnsavedWork(context, sequence: false) && context.mounted) {
    Navigator.of(context).pop(page);
  }
}

class _SettingsTree extends StatelessWidget {
  final List<SettingsGroup> groups;

  /// The least height of a row: a finger's in Simple Mode.
  final double rowHeight;

  /// Null where the list stands alone, with no page beside it.
  final String? selectedId;
  final ValueChanged<String> onSelect;

  const _SettingsTree({
    required this.groups,
    required this.rowHeight,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        for (final group in groups) ...[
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
            _PanelRow(
              panel: panel,
              height: rowHeight,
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
  final double height;
  final bool selected;
  final VoidCallback onTap;
  const _PanelRow({
    required this.panel,
    required this.height,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(minHeight: height),
        padding: const EdgeInsets.fromLTRB(28, 8, 16, 8),
        color: selected ? AraColors.selectionBg.withValues(alpha: 0.25) : null,
        child: Row(
          children: [
            Expanded(
              child: Text(
                panel.name(context.l10n),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            if (panel.id == 'app.updates') const UpdateDot(),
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

/// The bar over the list or over a page.
Widget _headerBar(Widget child) => Container(
  height: 48,
  padding: const EdgeInsets.symmetric(horizontal: 16),
  decoration: const BoxDecoration(
    color: AraColors.bgPanel,
    border: Border(bottom: BorderSide(color: AraColors.border)),
  ),
  child: child,
);

/// Over the list when it stands alone: what a page's own header has no room
/// for beside Save.
class _ListHeader extends ConsumerWidget {
  const _ListHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) => _headerBar(
    Row(
      children: [
        if (ref.watch(simpleModeActiveProvider)) const _AdvancedToggle(),
        const Spacer(),
        const _SearchButton(compact: true),
      ],
    ),
  );
}

class _PanelHeader extends ConsumerStatefulWidget {
  final SettingsPanelInfo? info;

  /// The page stands alone: a button leads to the list.
  final bool alone;

  /// Hands over what is still being typed, so Save sends it.
  final VoidCallback beforeSave;
  const _PanelHeader({
    required this.info,
    required this.alone,
    required this.beforeSave,
  });

  @override
  ConsumerState<_PanelHeader> createState() => _PanelHeaderState();
}

class _PanelHeaderState extends ConsumerState<_PanelHeader> {
  // Busy flag for the header Save: the panel's registered save() owns error
  // reporting; the header only shows progress and guards double-taps.
  bool _saving = false;

  Future<void> _save(Future<void> Function() action) async {
    if (_saving) return;
    widget.beforeSave();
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
    // Less on a phone held sideways, where the row is at its narrowest.
    final gap = phonePageSideways(context) ? 8.0 : 12.0;
    return _headerBar(
      // A narrow window or large text: the title ends in an ellipsis and
      // search shrinks to its icon, so the row never overflows.
      LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            if (widget.alone)
              IconButton(
                key: const Key('settings-open-list'),
                tooltip: context.l10n.settingsAll,
                onPressed: () => ref
                    .read(settingsPlaceProvider.notifier)
                    .show(SettingsPlace.list),
                icon: const Icon(Icons.list),
              ),
            Expanded(
              child: Text(
                widget.info?.name(context.l10n) ?? 'Settings',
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
              SizedBox(width: gap),
            ],
            if (!widget.alone && ref.watch(simpleModeActiveProvider)) ...[
              const _AdvancedToggle(),
              SizedBox(width: gap),
            ],
            _SearchButton(
              compact:
                  box.maxWidth < MediaQuery.textScalerOf(context).scale(640),
            ),
          ],
        ),
      ),
    );
  }
}

/// #1544 — the one global Advanced toggle, on by default: off shows only the
/// Autofocus panel's Simple tier. #2036: Simple Mode's Settings only; Advanced
/// Mode shows every tier and has no switch.
class _AdvancedToggle extends ConsumerWidget {
  const _AdvancedToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) => MergeSemantics(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          context.l10n.settingsAdvancedToggle,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        Switch(
          key: const Key('settings-advanced-toggle'),
          value: ref.watch(advancedSettingsProvider).value ?? true,
          onChanged: (v) => ref.read(advancedSettingsProvider.notifier).set(v),
        ),
      ],
    ),
  );
}

/// §61 smart search — opens the global command palette (also reachable via
/// ⌘K / Ctrl+K from anywhere in AppShell). The hint adapts to the host platform
/// so the displayed shortcut matches what the user can actually press.
class _SearchButton extends StatelessWidget {
  const _SearchButton({required this.compact});

  /// Only the icon.
  final bool compact;

  /// A page of Simple Mode closes the settings over it and opens there.
  Future<void> _search(BuildContext context) async {
    final page = await showCommandPalette(context);
    if (page != null && context.mounted) await _leaveSettings(context, page);
  }

  @override
  Widget build(BuildContext context) {
    final shortcutLabel = Theme.of(context).platform == TargetPlatform.macOS
        ? '⌘K'
        : 'Ctrl+K';
    final label = 'Search settings ($shortcutLabel)';
    return compact
        ? IconButton(
            key: const Key('settings-search-compact'),
            tooltip: label,
            onPressed: () => unawaited(_search(context)),
            icon: const Icon(Icons.search, size: 16),
          )
        : TextButton.icon(
            onPressed: () => unawaited(_search(context)),
            icon: const Icon(Icons.search, size: 16),
            label: Text(label),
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
      'profile.rig' => const ProfileRigPanel(),
      'app.updates' => const SoftwarePanel(),
      'app.remote' => const RemoteAccessPanel(),
      'app.language' => const AppLanguagePanel(),
      'app.changelog' => const AboutPanel(),
      'support.logs' => const SupportTab(),
      _ => GenericPlaceholderPanel(
        panelId: panelId,
        label: findPanelInfo(panelId)?.name(context.l10n) ?? panelId,
        note: 'This section is not available yet.',
      ),
    };
  }
}
