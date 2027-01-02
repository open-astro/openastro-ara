import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../app_shell_state.dart';

/// Settings navigation per §25.5.5. Phase 12h.1 ships the tree structure +
/// the selected-panel id state. Phase 12h.3 wires the §61 smart-search
/// ⌘K cross-cutting that uses this same tree to deep-link to any setting.

/// The app-shell tab index of the **Settings** tab (opened from the top-bar
/// gear, not the rail). Named rather than a bare literal so a tab reorder is a
/// one-line change (the command palette uses the same index, app_shell.dart).
/// It must stay the last tab: the rail lists the tabs before it.
const int kOptionsTabIndex = 4;

/// The rail destination for app-shell tab [tab]: the same index for the
/// workflow tabs, none while Settings (top-bar gear) is showing.
int? railIndexFor(int tab) => tab == kOptionsTabIndex ? null : tab;

/// The app-shell tab index of the **Run** (sequencer) tab — used by every
/// "...and jump to the Run tab" flow (Planning's create-run, the calibration
/// screen's generated sequences). Guarded by the same app_shell assert as
/// [kOptionsTabIndex] so a rail reorder can't silently strand these jumps.
const int kRunTabIndex = 2;

/// The app-shell tab indices of the **Planning**, **Setup** and **Live** tabs
/// — guarded by the same app_shell asserts, so every tab constant fails
/// loudly on a rail reorder. Setup landed with the §25 flow redesign (the
/// rail reads as the night: Planning → Checklist → Sequence → Live; Settings is the
/// top-bar gear).
const int kPlanningTabIndex = 0;
const int kSetupTabIndex = 1;
const int kLiveTabIndex = 3;

/// Jump straight to the settings panel [panelId] (a [settingsTree] id):
/// selects it and brings the Settings tab forward — the same navigation the
/// ⌘K command palette and the top-bar equipment chips use.
void openSettingsPanel(WidgetRef ref, String panelId) {
  ref.read(selectedSettingsPanelProvider.notifier).select(panelId);
  ref.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
}

class SettingsPanelInfo {
  final String id;

  /// The English name, or null when [words] has it in the person's language.
  final String? label;
  final String Function(AppLocalizations)? words;
  final String groupId;
  const SettingsPanelInfo({
    required this.id,
    this.label,
    this.words,
    required this.groupId,
  }) : assert((label == null) != (words == null));

  String name(AppLocalizations l10n) => words?.call(l10n) ?? label!;
}

String _updates(AppLocalizations l10n) => l10n.softwareTitle;
String _remoteAccess(AppLocalizations l10n) => l10n.remoteTitle;
String _whenSomethingBreaks(AppLocalizations l10n) => l10n.settingsWhenSomethingBreaks;

class SettingsGroup {
  final String id;
  final String label;
  final List<SettingsPanelInfo> panels;
  const SettingsGroup({
    required this.id,
    required this.label,
    required this.panels,
  });
}

/// Canonical settings tree per playbook §25.5.5 + §61. Order matters —
/// matches NINA's hierarchy. Panels referenced by id from
/// `selectedSettingsPanelProvider`.
const List<SettingsGroup> settingsTree = <SettingsGroup>[
  SettingsGroup(
    id: 'location',
    label: 'Location & sky',
    panels: <SettingsPanelInfo>[
      SettingsPanelInfo(
        id: 'safety.site',
        label: 'Where you observe',
        groupId: 'location',
      ),
    ],
  ),
  SettingsGroup(
    id: 'equipment',
    label: 'Equipment',
    panels: <SettingsPanelInfo>[
      SettingsPanelInfo(id: 'eq.camera', label: 'Camera', groupId: 'equipment'),
      SettingsPanelInfo(id: 'eq.mount', label: 'Mount', groupId: 'equipment'),
      SettingsPanelInfo(
        id: 'eq.focuser',
        label: 'Focuser',
        groupId: 'equipment',
      ),
      SettingsPanelInfo(
        id: 'eq.filterwheel',
        label: 'Filter Wheel',
        groupId: 'equipment',
      ),
      SettingsPanelInfo(
        id: 'eq.rotator',
        label: 'Rotator',
        groupId: 'equipment',
      ),
      SettingsPanelInfo(
        id: 'eq.guider',
        label: 'OpenAstro Guider',
        groupId: 'equipment',
      ),
      SettingsPanelInfo(
        id: 'eq.flat',
        label: 'Flat Panel',
        groupId: 'equipment',
      ),
      SettingsPanelInfo(id: 'eq.dome', label: 'Dome', groupId: 'equipment'),
      SettingsPanelInfo(
        id: 'eq.weather',
        label: 'Weather',
        groupId: 'equipment',
      ),
      SettingsPanelInfo(
        id: 'eq.safety',
        label: 'Safety Monitor',
        groupId: 'equipment',
      ),
      SettingsPanelInfo(id: 'eq.switch', label: 'Switch', groupId: 'equipment'),
    ],
  ),
  SettingsGroup(
    id: 'imaging',
    label: 'Imaging',
    panels: <SettingsPanelInfo>[
      SettingsPanelInfo(
        id: 'img.defaults',
        label: 'Defaults',
        groupId: 'imaging',
      ),
      SettingsPanelInfo(
        id: 'img.optics',
        label: 'Optics (FOV)',
        groupId: 'imaging',
      ),
      SettingsPanelInfo(
        id: 'img.electronics',
        label: 'Camera electronics',
        groupId: 'imaging',
      ),
      SettingsPanelInfo(
        id: 'img.filterset',
        label: 'Filter set',
        groupId: 'imaging',
      ),
      SettingsPanelInfo(
        id: 'img.autofocus',
        label: 'Autofocus',
        groupId: 'imaging',
      ),
      SettingsPanelInfo(
        id: 'img.platesolve',
        label: 'Plate Solving',
        groupId: 'imaging',
      ),
      SettingsPanelInfo(
        id: 'img.unguided',
        label: 'Unguided',
        groupId: 'imaging',
      ),
      SettingsPanelInfo(
        id: 'img.polar',
        label: 'Polar align',
        groupId: 'imaging',
      ),
    ],
  ),
  SettingsGroup(
    id: 'session',
    label: 'Your night',
    panels: <SettingsPanelInfo>[
      SettingsPanelInfo(
        id: 'session.storage',
        label: 'Storage',
        groupId: 'session',
      ),
      SettingsPanelInfo(
        id: 'session.filenames',
        label: 'Files & headers',
        groupId: 'session',
      ),
      SettingsPanelInfo(
        id: 'session.notifications',
        label: 'Notifications',
        groupId: 'session',
      ),
      SettingsPanelInfo(
        id: 'session.calibration',
        label: 'Calibration',
        groupId: 'session',
      ),
      SettingsPanelInfo(
        id: 'session.stats',
        label: 'Stats',
        groupId: 'session',
      ),
    ],
  ),
  // "Policies" and "Diagnostics mode" were our words for these. What the user
  // is actually deciding is when Ara should stop on its own while they sleep,
  // and what it should do when something breaks.
  SettingsGroup(
    id: 'safety',
    label: 'Unattended running',
    panels: <SettingsPanelInfo>[
      SettingsPanelInfo(
        id: 'safety.policies',
        label: 'When to stop',
        groupId: 'safety',
      ),
      SettingsPanelInfo(
        id: 'safety.diagnostics',
        words: _whenSomethingBreaks,
        groupId: 'safety',
      ),
    ],
  ),
  SettingsGroup(
    id: 'profile',
    label: 'Profile',
    panels: <SettingsPanelInfo>[
      SettingsPanelInfo(
        id: 'profile.active',
        label: 'Active profile',
        groupId: 'profile',
      ),
      SettingsPanelInfo(
        id: 'profile.wizard',
        label: 'Run wizard again',
        groupId: 'profile',
      ),
      SettingsPanelInfo(
        id: 'profile.rig',
        label: 'Rig limits & bridge',
        groupId: 'profile',
      ),
    ],
  ),
  SettingsGroup(
    id: 'system',
    label: 'System',
    panels: <SettingsPanelInfo>[
      // Was "Sky Atlas → Data Manager". Stellarium renders its own sky, so the
      // atlas needs no downloads — what remains is COMPUTE data (DSO catalog
      // for Tonight's Sky, star catalogs for plate solving, ephemerides),
      // which is system data, not atlas imagery.
      SettingsPanelInfo(
        id: 'sky.data',
        label: 'Sky data',
        groupId: 'system',
      ),
      SettingsPanelInfo(
        id: 'app.updates',
        words: _updates,
        groupId: 'system',
      ),
      SettingsPanelInfo(
        id: 'app.remote',
        words: _remoteAccess,
        groupId: 'system',
      ),
      SettingsPanelInfo(
        id: 'app.language',
        label: 'Language / Idioma', // l10n-ok
        groupId: 'system',
      ),
      SettingsPanelInfo(id: 'app.changelog', label: 'About', groupId: 'system'),
    ],
  ),
  // §54 Support — the live daemon-log tail + bug-report bundle. Folded in here
  // (rather than its own nav-rail destination) so the rail stays focused on the
  // Planning → Run → Live → Options workflow.
  SettingsGroup(
    id: 'support',
    label: 'Support',
    panels: <SettingsPanelInfo>[
      SettingsPanelInfo(
        id: 'support.logs',
        label: 'Logs & bug report',
        groupId: 'support',
      ),
    ],
  ),
];

class SelectedSettingsPanelNotifier extends Notifier<String> {
  @override
  String build() => 'img.defaults';
  void select(String panelId) {
    ref.read(settingsPlaceProvider.notifier)._picked();
    state = panelId;
  }
}

/// What Settings shows where the list and a page don't fit side by side (a
/// phone, a narrow window): the list, a page picked from it (Back returns to
/// the list), or a page that something else opened (Back leaves Settings).
/// Where both fit, both show and this changes nothing.
enum SettingsPlace { list, pageFromList, page }

class SettingsPlaceNotifier extends Notifier<SettingsPlace> {
  @override
  SettingsPlace build() => SettingsPlace.page;

  void show(SettingsPlace place) => state = place;

  void _picked() {
    if (state == SettingsPlace.list) state = SettingsPlace.pageFromList;
  }
}

final settingsPlaceProvider =
    NotifierProvider<SettingsPlaceNotifier, SettingsPlace>(
      SettingsPlaceNotifier.new,
    );

final selectedSettingsPanelProvider =
    NotifierProvider<SelectedSettingsPanelNotifier, String>(
      SelectedSettingsPanelNotifier.new,
    );

class HighlightedSettingNotifier extends Notifier<String?> {
  Timer? _clear;

  @override
  String? build() {
    ref.onDispose(() => _clear?.cancel());
    return null;
  }

  void highlight(String settingId) {
    state = settingId;
    // Auto-clear after 2 seconds per §61.2.
    _clear?.cancel();
    _clear = Timer(const Duration(seconds: 2), () => state = null);
  }
}

final highlightedSettingProvider =
    NotifierProvider<HighlightedSettingNotifier, String?>(
      HighlightedSettingNotifier.new,
    );

/// The Options sidebar: [settingsTree] without Equipment, whose panels the
/// top-bar device chips (and search) open directly.
final List<SettingsGroup> settingsSidebarGroups =
    settingsTree.where((g) => g.id != 'equipment').toList(growable: false);

/// The list behind Simple Mode's All settings. What guards a night nobody
/// watches comes first, with Notifications beside it. Equipment is in it, as a
/// device's dot opens Simple Mode's own window there.
final List<SettingsGroup> simpleSettingsGroups = () {
  SettingsGroup group(String id) => settingsTree.firstWhere((g) => g.id == id);
  final night = group('session').panels;
  final alerts = night.firstWhere((p) => p.id == 'session.notifications');
  return List<SettingsGroup>.unmodifiable([
    for (final g in [
      group('safety'),
      for (final g in settingsTree)
        if (g.id != 'safety' && g.id != 'equipment' && g.id != 'support') g,
      group('equipment'),
      group('support'),
    ])
      SettingsGroup(
        id: g.id,
        label: g.label,
        panels: switch (g.id) {
          'safety' => [g.panels.first, alerts, ...g.panels.skip(1)],
          'session' => [
            for (final p in g.panels)
              if (p != alerts) p,
          ],
          _ => g.panels,
        },
      ),
  ]);
}();

SettingsPanelInfo? findPanelInfo(String id) {
  for (final g in settingsTree) {
    for (final p in g.panels) {
      if (p.id == id) return p;
    }
  }
  return null;
}
