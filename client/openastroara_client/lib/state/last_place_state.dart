import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app_shell_state.dart';
import 'settings/settings_nav.dart';
import 'simple_mode_state.dart';
import 'simple_preflight_state.dart';

/// Where the full UI stands: its tab, with the Checklist's step or the open
/// Settings page where the tab has one.
typedef FullPlace = ({int tab, SetupStep? step, String? panel});

/// Where Simple Mode stands: its Screen, the Sky Map over it, and the
/// Settings page or device window open on top ([panel], a Settings page id).
typedef SimplePlace = ({SimpleModeScreen screen, bool sky, String? panel});

/// The place in Simple Mode that shows what [full] shows.
SimplePlace simplePlaceFor(FullPlace full) {
  SimplePlace on(SimpleModeScreen s) => (screen: s, sky: false, panel: null);
  return switch (full.tab) {
    kPlanningTabIndex => (
      screen: SimpleModeScreen.preview,
      sky: true,
      panel: null,
    ),
    kSetupTabIndex => on(switch (full.step) {
      SetupStep.focus => SimpleModeScreen.focus,
      SetupStep.polarAlign => SimpleModeScreen.polarAlign,
      // The Guiding step's card sits at the top of Simple's Guider section.
      SetupStep.guiding => SimpleModeScreen.guide,
      SetupStep.calibration => SimpleModeScreen.calibration,
      _ => SimpleModeScreen.preview,
    }),
    kRunTabIndex => on(SimpleModeScreen.plan),
    kOptionsTabIndex => (
      screen: SimpleModeScreen.preview,
      sky: false,
      panel: full.panel,
    ),
    _ => on(SimpleModeScreen.preview),
  };
}

/// The place in the full UI that shows what [simple] shows.
FullPlace fullPlaceFor(SimplePlace simple) {
  FullPlace tab(int t, [SetupStep? step]) => (tab: t, step: step, panel: null);
  if (simple.panel case final panel?) {
    return (tab: kOptionsTabIndex, step: null, panel: panel);
  }
  if (simple.sky) return tab(kPlanningTabIndex);
  return switch (simple.screen) {
    SimpleModeScreen.focus => tab(kSetupTabIndex, SetupStep.focus),
    SimpleModeScreen.polarAlign => tab(kSetupTabIndex, SetupStep.polarAlign),
    SimpleModeScreen.calibration => tab(kSetupTabIndex, SetupStep.calibration),
    SimpleModeScreen.plan => tab(kRunTabIndex),
    SimpleModeScreen.preview ||
    SimpleModeScreen.guide ||
    SimpleModeScreen.preflight => tab(kLiveTabIndex),
  };
}

/// The file the places are kept in, on this device; overridden in tests.
class LastPlaceStore {
  Future<void> _chain = Future<void>.value();

  Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/last_place.json');

  Future<Map<String, Object?>> load() async {
    try {
      final f = await _file();
      if (!f.existsSync()) return const {};
      final json = jsonDecode(f.readAsStringSync());
      return json is Map<String, Object?> ? json : const {};
    } catch (_) {
      return const {};
    }
  }

  Future<void> save(Map<String, Object?> places) =>
      _chain = _chain.then((_) async {
        try {
          await (await _file()).writeAsString(jsonEncode(places), flush: true);
        } catch (_) {
          /* best effort: the next start opens on the usual place */
        }
      });
}

final lastPlaceStoreProvider = Provider<LastPlaceStore>(
  (ref) => LastPlaceStore(),
);

/// Where each look was left: a switch opens the matching place in the other
/// look, and a restart opens the look where it was. It only ever chooses what
/// shows. Preflight is never kept (it ends at a switch or a restart, as
/// always), so nothing here starts anything on the rig.
final lastPlaceProvider = Provider<LastPlace>(LastPlace._);

class LastPlace {
  LastPlace._(this._ref) {
    void moved(Object? was, Object? now) {
      if (was == now || _placing) return;
      _moved = true;
      _keep();
    }

    _ref.listen(selectedTabIndexProvider, moved);
    _ref.listen(setupStepProvider, moved);
    _ref.listen(selectedSettingsPanelProvider, moved);
    _ref.listen(simpleShowingProvider, moved);
    // A tab jump made from Simple Mode leaves for the full UI too.
    _ref.listen(simpleModeProvider, (was, now) {
      if (was?.hasValue ?? false) moved(was?.value, now.value);
    });
    unawaited(_restore());
  }

  static const _tabs = ['planning', 'checklist', 'sequence', 'live', 'settings'];

  final Ref _ref;
  FullPlace? _full;
  SimplePlace? _simple;

  /// The person went somewhere already, so a late file changes nothing.
  bool _moved = false;

  /// A place is being set from here: nothing to keep.
  bool _placing = false;

  bool _sky = false;
  String? Function() _panel = () => null;
  SimplePlace? _arriving;

  bool get _inSimple => _ref.read(simpleModeActiveProvider);

  FullPlace get _fullNow {
    final tab = _ref.read(selectedTabIndexProvider);
    return (
      tab: tab,
      step: tab == kSetupTabIndex ? _ref.read(setupStepProvider) : null,
      panel: tab == kOptionsTabIndex
          ? _ref.read(selectedSettingsPanelProvider)
          : null,
    );
  }

  SimplePlace get _simpleNow =>
      (screen: _ref.read(simpleShowingProvider), sky: _sky, panel: _panel());

  /// Simple Mode's shell says what it has over its Screen, on every build.
  void simpleShows({required bool sky, required String? Function() panel}) {
    _panel = panel;
    if (sky == _sky) return;
    _sky = sky;
    _moved = true;
    _keep();
  }

  /// Where Simple Mode's shell opens, once: null for where its Screen is.
  SimplePlace? takeArrival() {
    final place = _arriving;
    _arriving = null;
    return place;
  }

  /// The look changes by [change], and opens where it matches this one: where
  /// the person left it, unless they went somewhere else in this look since.
  Future<void> switchTo({
    required bool simple,
    required Future<void> Function() change,
  }) {
    _moved = true;
    final Future<void> changed;
    if (simple) {
      final here = _full = _fullNow;
      final last = _simple;
      final to = last != null && fullPlaceFor(last) == here
          ? last
          : simplePlaceFor(here);
      changed = change();
      _openSimple(to);
      // The full UI is left on Live, so a later tab jump made from Simple
      // Mode is a change and brings the full UI back.
      _place(
        () => _ref.read(selectedTabIndexProvider.notifier).select(kLiveTabIndex),
      );
    } else {
      final here = _simple = _simpleNow;
      final last = _full;
      final to = last != null && simplePlaceFor(last) == here
          ? last
          : fullPlaceFor(here);
      changed = change();
      _openFull(to);
    }
    _save();
    return changed;
  }

  void _openSimple(SimplePlace to) => _place(() {
    _ref.read(simpleShowingProvider.notifier).pick(to.screen);
    _sky = to.sky;
    _simple = _arriving = to;
  });

  void _openFull(FullPlace to) => _place(() {
    if (to.step case final step?) {
      _ref.read(setupStepProvider.notifier).select(step);
    }
    if (to.panel case final panel?) {
      _ref.read(selectedSettingsPanelProvider.notifier).select(panel);
    }
    _ref.read(selectedTabIndexProvider.notifier).select(to.tab);
    _full = to;
  });

  void _place(void Function() set) {
    _placing = true;
    set();
    _placing = false;
  }

  void _keep() {
    if (_inSimple) {
      _simple = _simpleNow;
    } else {
      _full = _fullNow;
    }
    _save();
  }

  void _save() {
    final full = _full;
    final simple = _simple;
    unawaited(
      _ref.read(lastPlaceStoreProvider).save({
        if (full != null)
          'full': {
            'tab': _tabs[full.tab],
            'step': ?full.step?.name,
            'panel': ?full.panel,
          },
        // A window or Settings page over Simple Mode is not opened again.
        if (simple != null)
          'simple': {'screen': simple.screen.name, 'sky': simple.sky},
      }),
    );
  }

  Future<void> _restore() async {
    final saved = await _ref.read(lastPlaceStoreProvider).load();
    if (!_ref.mounted) return;
    await _ref.read(simpleModeProvider.future);
    if (!_ref.mounted || _moved) return;
    _full = _readFull(saved['full']);
    // On Linux the sky is a native window above the app. It keeps clear of the
    // controls, but should it ever fail to, a restart has to be the way out.
    final withSky =
        _ref.read(companionPlatformProvider) != TargetPlatform.linux;
    _simple = _readSimple(saved['simple'], withSky: withSky);
    if (_inSimple) {
      if (_simple case final place?) _openSimple(place);
    } else {
      if (_full case final place?) _openFull(place);
    }
  }

  static FullPlace? _readFull(Object? json) {
    if (json is! Map) return null;
    final tab = _tabs.indexOf('${json['tab']}');
    final panel = json['panel'];
    if (tab < 0) return null;
    final known = settingsTree.any((g) => g.panels.any((p) => p.id == panel));
    return (
      tab: tab,
      step: tab == kSetupTabIndex
          ? SetupStep.values.asNameMap()[json['step']] ?? SetupStep.connect
          : null,
      panel: tab == kOptionsTabIndex && known ? panel as String : null,
    );
  }

  static SimplePlace? _readSimple(Object? json, {required bool withSky}) {
    if (json is! Map) return null;
    final screen = SimpleModeScreen.values.asNameMap()[json['screen']];
    // Preflight starts something when it is picked: never from a file.
    if (screen == null || screen == SimpleModeScreen.preflight) return null;
    return (screen: screen, sky: withSky && json['sky'] == true, panel: null);
  }
}
