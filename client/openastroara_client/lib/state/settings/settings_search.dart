import 'dart:ui' show Locale;

import '../../help/help_words.dart';
import '../../help/registry.dart';
import '../../l10n/l10n.dart';
import '../../settings/registry.dart';
import 'settings_nav.dart';

/// §61 smart-search registry. Indexes every settable panel from
/// `settingsTree`, individual settings from `settingsRegistry`, and — §68.4 —
/// the §69 help entries from `helpRegistry` (informational hits that open the
/// help sheet rather than jumping to a panel). Users can find things by intent
/// ("dither", "park", "equipment hub down") not just by exact label.

class SettingsSearchEntry {
  final String? panelId;
  final String? settingId;

  /// §68.4 — set for an informational help hit: activating it opens the §69
  /// help sheet instead of navigating to a settings panel.
  final String? helpKey;

  /// §61.10 — set for a "Go to `<tab>`" navigation hit: activating it switches
  /// the main tab instead of opening a settings panel.
  final int? tabIndex;

  /// §61.10 slice 2 — set for an ACTION hit: activating it runs the palette's
  /// handler for this id (open a full-screen route / dialog). Ids live in the
  /// palette's action switch (command_palette.dart).
  final String? actionId;
  final String label;
  final String groupLabel;
  final List<String> keywords;
  final String? description;
  final List<String> relatedSettings;

  const SettingsSearchEntry({
    this.panelId,
    this.settingId,
    this.helpKey,
    this.tabIndex,
    this.actionId,
    required this.label,
    required this.groupLabel,
    required this.keywords,
    this.description,
    this.relatedSettings = const <String>[],
  });

  String get id =>
      settingId ??
      panelId ??
      helpKey ??
      actionId ??
      (tabIndex != null ? 'nav.$tabIndex' : '');
}

/// Per-panel keyword corpus. Each entry lists user-intent words the panel
/// answers, beyond what the panel label already says. Curated by hand so
/// the palette feels useful from day one.
const Map<String, List<String>> _panelKeywords = {
  'eq.camera': [
    'sensor',
    'cooler',
    'cooling',
    'temperature',
    'pixel',
    'gain',
    'offset',
    'bayer',
    'alpaca',
    'connect',
    'image processing',
    'opencv',
    'opencvsharp',
    'bitmap',
    'warmup',
    'thermal shock',
    'condensation',
  ],
  'eq.mount': [
    'slew',
    'tracking',
    'park',
    'meridian',
    'flip',
    'altitude',
    'limit',
    'sidereal',
    'stop mount',
    'check pointing',
    'centre',
    'center',
    'sync',
    'safety',
    'slew safety',
  ],
  'eq.focuser': [
    'steps',
    'backlash',
    'autofocus',
    'temp',
    'compensation',
    'smart focus',
    'hocus focus',
  ],
  'eq.filterwheel': ['filter', 'slot', 'L', 'R', 'G', 'B', 'Ha', 'OIII', 'SII', 'efw'],
  'eq.rotator': ['angle', 'rotate', 'reverse'],
  'eq.guider': [
    'phd2',
    'guide',
    'dither',
    'settle',
    'calibration',
    'rms',
    'openastro-phd2',
    'aggressiveness',
  ],
  'eq.flat': ['cover', 'calibrator', 'panel', 'brightness', 'adu'],
  'eq.dome': ['shutter', 'slave', 'azimuth', 'home'],
  'eq.weather': [
    'cloud',
    'wind',
    'humidity',
    'rain',
    'dew',
    'observe',
    'poll',
    'wifi drops',
    'network unstable',
  ],
  'eq.safety': ['unsafe', 'safe', 'resume', 'monitor'],
  'img.defaults': [
    'exposure',
    'gain',
    'offset',
    'bin',
    'frame',
    'light',
    'cooler',
    'warmup',
    'target',
    'image rendering',
    'stf',
    'auto stretch',
  ],
  'img.autofocus': [
    'af',
    'autofocus',
    'hfr',
    'v-curve',
    'steps',
    'drift',
    'trigger',
    'recalibrate',
  ],
  'img.polar': ['polar', 'alignment', 'pole', 'tolerance', 'home', 'verify'],
  'img.unguided': [
    'unguided',
    'tracking',
    'trailing',
    'periodic error',
    'exposure ceiling',
    'tracking probe',
    'recalibrate',
  ],
  'img.platesolve': [
    'astap',
    'astrometry',
    'solve',
    'sync',
    'center',
    'blind',
    'iterations',
    'convergence',
  ],
  'session.storage': [
    'disk',
    'sd',
    'usb',
    'ext4',
    'format',
    'compression',
    'zstd',
    'xisf',
    'fits',
    'directory',
    'quarantine',
    'damaged file',
    'reformat',
    'eject',
  ],
  'session.filenames': [
    'naming',
    'template',
    'tokens',
    'date',
    'filter',
    'target',
    'fits',
    'xisf',
    'underscore',
    'snake case',
  ],
  'session.notifications': [
    'push',
    'pushover',
    'telegram',
    'sound',
    'alert',
    'alarm',
  ],
  'safety.policies': [
    'pause',
    'abort',
    'park',
    'meridian',
    'guider',
    'unsafe',
    'session',
    'end',
    'clearance',
    'zenith',
    'pier',
  ],
  'safety.diagnostics': [
    'extra logging', // its old name
    'diagnostics',
    'notify',
    'pause',
    'abort',
    'critical',
    'mode',
    'smart corrections',
    'auto refocus',
    'aggression dial',
  ],
  'safety.site': [
    'latitude',
    'longitude',
    'elevation',
    'timezone',
    'horizon',
    'bortle',
    'seeing',
    'twilight',
    'time sync',
    'gps',
    'utc',
    'clock',
  ],
  'sky.data': [
    'catalog',
    'openngc',
    'dso',
    'hyg',
    'stars',
    'tonight',
    'data manager',
    'downloads',
    'sky data',
  ],
  'profile.active': [
    'profile',
    'switch',
    'export',
    'import',
    'json',
    'duplicate',
    'delete',
    'nina profile',
  ],
  'profile.wizard': ['wizard', 'rerun', 'setup', 'walkthrough'],
  'profile.rig': [
    'settle',
    'slew',
    'rotator',
    'limit',
    'cable wrap',
    'alpacabridge',
    'bridge address',
  ],
  'app.updates': [
    'update',
    'upgrade',
    'version',
    'install',
    'ara server',
    'ara solver',
    'guider version',
    'alpacabridge',
    'atualizar',
    'atualização',
  ],
  'app.remote': ['remote', 'tailscale', 'vpn', 'internet', 'away', 'another network', 'remoto', 'fora de casa'],
  'app.language': ['language', 'idioma', 'english', 'portuguese', 'português', 'translation'],
  'app.changelog': [
    'changelog',
    'release notes',
    'what\'s new',
    'version history',
    'what changed',
  ],
};

/// §61.10 — the main tabs as palette navigation targets. Indices come from
/// the settings_nav constants, which app_shell runtime-asserts against the
/// actual tab labels — a rail reorder fails loudly instead of misnavigating.
/// Keywords cover what people expect each tab to be called, not just its label.
const List<SettingsSearchEntry> _navEntries = <SettingsSearchEntry>[
  SettingsSearchEntry(
    tabIndex: kPlanningTabIndex,
    label: 'Go to Planning',
    groupLabel: 'Navigate',
    keywords: ['planning', 'tonight', 'sky atlas', 'targets', 'framing', 'planetarium', 'what to shoot'],
  ),
  SettingsSearchEntry(
    tabIndex: kSetupTabIndex,
    label: 'Go to Checklist',
    groupLabel: 'Navigate',
    keywords: ['setup', 'tonight', 'checklist', 'polar align', 'polar alignment', 'connect equipment', 'calibration', 'focusing', 'focus', 'autofocus', 'v-curve', 'guide camera focus'],
  ),
  SettingsSearchEntry(
    tabIndex: kRunTabIndex,
    label: 'Go to Sequence',
    groupLabel: 'Navigate',
    keywords: ['run', 'sequencer', 'sequence', 'session', 'start', 'progress'],
  ),
  SettingsSearchEntry(
    tabIndex: kLiveTabIndex,
    label: 'Go to Live',
    groupLabel: 'Navigate',
    keywords: ['live', 'imaging', 'camera', 'live view', 'capture', 'exposure', 'preview'],
  ),
  SettingsSearchEntry(
    tabIndex: kOptionsTabIndex,
    label: 'Go to Settings',
    groupLabel: 'Navigate',
    keywords: ['options', 'settings', 'preferences', 'configuration'],
  ),
];

/// §61.10 slice 2 — palette actions: the top-bar screen/dialog launchers as
/// searchable commands. The palette owns the id → handler mapping.
const List<SettingsSearchEntry> _actionEntries = <SettingsSearchEntry>[
  SettingsSearchEntry(
    actionId: 'action.library',
    label: 'Open Image Library',
    groupLabel: 'Actions',
    keywords: ['image library', 'library', 'photos', 'frames', 'gallery', 'fits', 'catalog'],
  ),
  SettingsSearchEntry(
    actionId: 'action.monitor',
    label: 'Monitor', // l10n-ok
    groupLabel: 'Actions',
    keywords: ['monitor', 'night', 'overview', 'charts', 'awake', 'trends', 'countdown'],
  ),
  SettingsSearchEntry(
    actionId: 'action.calibration',
    label: 'Open Calibration',
    groupLabel: 'Actions',
    keywords: ['calibration', 'darks', 'flats', 'matching flats', 'dark library', 'defect map'],
  ),
  SettingsSearchEntry(
    actionId: 'action.stats',
    label: 'Open Stats',
    groupLabel: 'Actions',
    keywords: ['stats', 'statistics', 'dashboard', 'insights', 'best frames', 'achievements', 'streak'],
  ),
  SettingsSearchEntry(
    actionId: 'action.backup',
    label: 'Back up & restore…',
    groupLabel: 'Actions',
    keywords: ['backup', 'restore', 'snapshot', 'export profile', 'save settings'],
  ),
  SettingsSearchEntry(
    actionId: 'action.notifications',
    label: 'Read your notifications',
    groupLabel: 'Actions',
    keywords: ['notifications', 'inbox', 'alerts', 'what happened', 'unread',
        'messages', 'overnight'],
  ),
  SettingsSearchEntry(
    actionId: 'action.wizard',
    label: 'Run profile wizard',
    groupLabel: 'Actions',
    keywords: ['wizard', 'setup', 'walkthrough', 'new profile', 'first run', 'onboarding'],
  ),
  // #1154 item 13 — the Run tab's shortcuts, discoverable from ⌘K. The labels
  // carry the key so the palette doubles as the cheat sheet.
  SettingsSearchEntry(
    actionId: 'action.run.start',
    label: 'Run or resume the sequence (⌘R)',
    groupLabel: 'Actions',
    description: 'Starts the selected sequence, or resumes it when paused — the same pre-flight and resume choices as the Run button.',
    keywords: ['run', 'start', 'resume', 'go', 'begin', 'sequence', 'cmd r', 'ctrl r', 'shortcut'],
  ),
  SettingsSearchEntry(
    actionId: 'action.run.pause',
    label: 'Pause or resume the sequence (Space)',
    groupLabel: 'Actions',
    description: 'Pauses now: the frame in progress is stopped and taken again on Resume (a flat set or meridian flip finishes first; Pause after this frame on the toolbar keeps the frame), or resumes a paused one.',
    keywords: ['pause', 'resume', 'hold', 'space', 'sequence', 'running', 'shortcut'],
  ),
  // #1154 item 11 — the session planner, from anywhere.
  SettingsSearchEntry(
    actionId: 'action.plan.tonight',
    label: 'Plan tonight…',
    groupLabel: 'Actions',
    description: 'Opens the session planner: tonight\'s best targets and times, ready to send to a run.',
    keywords: ['plan', 'planner', 'tonight', 'session', 'what to shoot', 'targets', 'schedule'],
  ),
];

// #1170 — equipment operations as palette commands. Each goes through the same
// notifier the equipment chips use, so ⌘K "park the mount" is the chip's park.
const List<SettingsSearchEntry> _equipmentActionEntries = <SettingsSearchEntry>[
  SettingsSearchEntry(
    actionId: 'action.mount.park',
    label: 'Park the mount',
    groupLabel: 'Equipment',
    keywords: ['park', 'mount', 'telescope', 'stow', 'home position', 'end of night'],
  ),
  SettingsSearchEntry(
    actionId: 'action.mount.unpark',
    label: 'Unpark the mount',
    groupLabel: 'Equipment',
    keywords: ['unpark', 'mount', 'telescope', 'wake', 'start of night'],
  ),
  SettingsSearchEntry(
    actionId: 'action.mount.home',
    label: 'Find the mount\'s home position',
    groupLabel: 'Equipment',
    keywords: ['home', 'find home', 'mount', 'telescope', 'index'],
  ),
  SettingsSearchEntry(
    actionId: 'action.mount.tracking_on',
    label: 'Start tracking',
    groupLabel: 'Equipment',
    keywords: ['tracking', 'track', 'sidereal', 'mount', 'on'],
  ),
  SettingsSearchEntry(
    actionId: 'action.mount.tracking_off',
    label: 'Stop tracking',
    groupLabel: 'Equipment',
    keywords: ['tracking', 'track', 'stop', 'mount', 'off'],
  ),
  SettingsSearchEntry(
    actionId: 'action.camera.cooler_off',
    label: 'Switch the camera cooler off',
    groupLabel: 'Equipment',
    keywords: ['cooler', 'warm', 'warm up', 'camera', 'tec', 'off', 'end of night'],
  ),
];

/// #1170 — the prefixes of the DYNAMIC action ids built per palette open.
const String templateActionPrefix = 'action.template:';
const String gotoActionPrefix = 'action.goto:';

/// #1170 — "New sequence from template: X" for each daemon template.
List<SettingsSearchEntry> templateEntries(Iterable<String> templateNames) => [
  for (final name in templateNames)
    SettingsSearchEntry(
      actionId: '$templateActionPrefix$name',
      label: 'New sequence from template: $name',
      groupLabel: 'Sequence templates',
      keywords: ['template', 'new sequence', 'create', name.toLowerCase()],
    ),
];

/// #1170 — "Go to `<target>`" for each Tonight's Sky row (id, name, type).
List<SettingsSearchEntry> targetEntries(Iterable<(String id, String name, String type)> targets) => [
  for (final (id, name, type) in targets)
    SettingsSearchEntry(
      actionId: '$gotoActionPrefix$id',
      label: 'Go to $name',
      groupLabel: "Tonight's Sky",
      description: type,
      keywords: ['go to', 'target', 'frame', 'centre', 'center', name.toLowerCase(), type.toLowerCase()],
    ),
];

/// The Sky Album, [label] being its title.
SettingsSearchEntry albumEntry(String label) => SettingsSearchEntry(
  actionId: 'action.album',
  label: label,
  groupLabel: 'Actions',
  keywords: const ['sky album', 'collection', 'cards', 'messier', 'caldwell', 'collected'],
);

/// The other look, [label] being the button's own words (switch_look.dart).
SettingsSearchEntry switchLookEntry(String label) => SettingsSearchEntry(
  actionId: 'action.look',
  label: label,
  groupLabel: 'Actions',
  keywords: const ['simple mode', 'full ui', 'advanced', 'design', 'layout', 'experimental'],
);

/// The action hits for a page that both looks have, each in its own place. In
/// Simple Mode its shell opens them. A phone's deck has them, so its search
/// does not (#1774).
const Set<String> sharedPageActions = {
  'action.monitor',
  'action.library',
  'action.album',
  'action.calibration',
  'action.stats',
};

/// The action hits that only the full UI has. Simple Mode plans, starts and
/// pauses on its own Plan.
const Set<String> _fullUiActions = {
  'action.plan.tonight',
  'action.run.start',
  'action.run.pause',
};

List<SettingsSearchEntry> buildSearchIndex({
  Iterable<String> templateNames = const [],
  Iterable<(String id, String name, String type)> targets = const [],
  bool companion = false,
  bool simple = false,
  // The button's words; null on a phone, which has one look.
  String? switchLook,
  // The Sky Album's title; null on a phone, whose menu has it.
  String? skyAlbum,
  // The names of the pages; English without it.
  AppLocalizations? l10n,
}) {
  final words = l10n ?? lookupAppLocalizations(const Locale('en'));
  final entries = <SettingsSearchEntry>[];
  // 0. §61.10 — tab navigation ("go to run", "planning", …) + actions.
  // Simple Mode drops the hits that open a full-UI tab or dialog, so that only
  // Switch look leaves it.
  final full = !companion && !simple;
  if (full) entries.addAll(_navEntries);
  entries.addAll(
    _actionEntries.where(
      (e) =>
          (full || !_fullUiActions.contains(e.actionId)) &&
          (!companion || !sharedPageActions.contains(e.actionId)),
    ),
  );
  if (skyAlbum != null) entries.add(albumEntry(skyAlbum));
  if (switchLook != null) entries.add(switchLookEntry(switchLook));
  entries.addAll(_equipmentActionEntries);
  // #1170 — what the daemon offers right now: templates and tonight's targets.
  // Simple Mode drops both: a template opens the Sequence tab and a goto only
  // reaches the full UI's Planning tab sky view.
  if (full) {
    entries.addAll(templateEntries(templateNames));
    entries.addAll(targetEntries(targets));
  }
  // 1. Index panels.
  for (final group in settingsTree) {
    for (final panel in group.panels) {
      entries.add(SettingsSearchEntry(
        panelId: panel.id,
        label: panel.name(words),
        groupLabel: group.label,
        keywords: _panelKeywords[panel.id] ?? const <String>[],
      ));
    }
  }
  // 2. Index individual settings.
  for (final s in settingsRegistry) {
    // #2036 — Advanced Mode has no Advanced switch to find.
    if (!simple && s.id == 'app.settings.advanced') continue;
    entries.add(SettingsSearchEntry(
      settingId: s.id,
      label: s.label,
      groupLabel: s.path.join(' › '),
      keywords: s.keywords,
      description: s.description,
      relatedSettings: s.relatedSettings,
      // Map setting to its parent panel if possible for jumping.
      panelId: _mapSettingToPanel(s),
    ));
  }
  // 3. §68.4 — index help entries as informational hits. The body doubles as
  // the description so a phrase from the help text itself still matches (the
  // lowest-score tier, same as setting descriptions).
  for (final help in helpRegistry.values) {
    final h = help.inLanguage(words);
    entries.add(SettingsSearchEntry(
      helpKey: h.key,
      label: h.title,
      groupLabel: words.helpGroup,
      keywords: h.keywords,
      description: h.body,
    ));
  }
  return entries;
}

String? _mapSettingToPanel(Setting s) {
  // Map a setting's dotted ID to a panel ID in settingsTree.
  //
  // Two flavors:
  //   (a) IDs whose first segment already matches the panel-ID first segment
  //       (eq./img./session./safety.) — take the first two segments verbatim.
  //   (b) IDs whose first segment is a topic name that lives inside a panel
  //       (imaging.* lives in img., diagnostics.* in safety.diagnostics, etc.)
  //       — hand-map by topic.
  if (s.id.startsWith('eq.')) return s.id.split('.').take(2).join('.');
  if (s.id.startsWith('img.')) return s.id.split('.').take(2).join('.');
  if (s.id.startsWith('session.')) return s.id.split('.').take(2).join('.');
  if (s.id.startsWith('safety.')) return s.id.split('.').take(2).join('.');
  // Topic-name → panel mappings. Keep in sync with registry IDs + settingsTree.
  if (s.id.startsWith('imaging.defaults.')) return 'img.defaults';
  if (s.id.startsWith('imaging.autofocus.')) return 'img.autofocus';
  if (s.id.startsWith('imaging.platesolve.')) return 'img.platesolve';
  if (s.id.startsWith('diagnostics.')) return 'safety.diagnostics';
  if (s.id.startsWith('guider.')) return 'eq.guider';
  if (s.id.startsWith('camera.')) return 'eq.camera';
  if (s.id.startsWith('app.updates.')) return 'app.updates';
  if (s.id.startsWith('storage.')) return 'session.storage';
  if (s.id.startsWith('filenames.')) return 'session.filenames';
  return null;
}

/// Score an entry against a normalized lower-cased query. Higher = better.
/// Returns 0 for no match.
int _scoreEntry(SettingsSearchEntry entry, String query) {
  if (query.isEmpty) return 0;
  final label = entry.label.toLowerCase();
  final group = entry.groupLabel.toLowerCase();
  final desc = entry.description?.toLowerCase() ?? '';

  // Exact label match wins.
  if (label == query) return 1000;
  // Label starts with query.
  if (label.startsWith(query)) return 500;
  // Label contains query.
  if (label.contains(query)) return 300;
  // Group label match (e.g. typing "equipment" surfaces the group).
  if (group.startsWith(query)) return 250;
  if (group.contains(query)) return 200;
  // Keyword exact or prefix match.
  var keywordScore = 0;
  for (final kw in entry.keywords) {
    final k = kw.toLowerCase();
    if (k == query) {
      keywordScore = 180;
      break;
    }
    if (k.startsWith(query)) {
      keywordScore = keywordScore < 120 ? 120 : keywordScore;
    } else if (k.contains(query)) {
      keywordScore = keywordScore < 80 ? 80 : keywordScore;
    }
  }
  if (keywordScore > 0) return keywordScore;

  // Description match.
  if (desc.contains(query)) return 50;

  return 0;
}

class _ScoredEntry {
  final int score;
  final SettingsSearchEntry entry;
  _ScoredEntry(this.score, this.entry);
}

/// Top N matches for `query`, ranked by score descending. Capped at 20
/// (a fully empty query returns an empty list so the palette starts blank).
List<SettingsSearchEntry> searchSettings(
  List<SettingsSearchEntry> index,
  String query, {
  int limit = 20,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const <SettingsSearchEntry>[];
  if (limit <= 0) return const <SettingsSearchEntry>[];
  final List<_ScoredEntry> scored = [];
  for (final entry in index) {
    final s = _scoreEntry(entry, q);
    if (s > 0) scored.add(_ScoredEntry(s, entry));
  }
  scored.sort((a, b) => b.score.compareTo(a.score));
  return scored.take(limit).map((p) => p.entry).toList();
}
