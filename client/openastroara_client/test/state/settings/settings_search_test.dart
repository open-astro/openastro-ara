import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/settings/settings_search.dart';

void main() {
  group('searchSettings', () {
    late List<SettingsSearchEntry> index;

    setUp(() => index = buildSearchIndex());

    test('empty query returns empty', () {
      expect(searchSettings(index, ''), isEmpty);
      expect(searchSettings(index, '   '), isEmpty);
    });

    test('limit <= 0 short-circuits to empty', () {
      expect(searchSettings(index, 'camera', limit: 0), isEmpty);
      expect(searchSettings(index, 'camera', limit: -5), isEmpty);
    });

    test('exact label match ranks highest', () {
      final results = searchSettings(index, 'camera');
      expect(results.first.label, 'Camera');
    });

    test('§68.4 help entries are indexed as informational hits', () {
      final helpHits = index.where((e) => e.helpKey != null).toList();
      expect(helpHits, isNotEmpty, reason: 'the §69 help registry is indexed');
      expect(helpHits.every((e) => e.groupLabel == 'Help'), isTrue);
      expect(helpHits.every((e) => e.panelId == null && e.settingId == null),
          isTrue, reason: 'help hits open the sheet, never navigate');
    });

    test('§68.4 "equipment hub down" surfaces the AlpacaBridge troubleshoot '
        'help entry', () {
      final results = searchSettings(index, 'equipment hub down');
      expect(results, isNotEmpty);
      expect(results.first.helpKey, 'equipment.alpacabridge.troubleshoot');
    });

    test('§68.4 a help TITLE search finds the entry too', () {
      final results = searchSettings(index, 'alpacabridge not detected');
      expect(results.map((e) => e.helpKey),
          contains('equipment.alpacabridge.troubleshoot'));
    });

    test('keyword "dither" surfaces Guider panel', () {
      final results = searchSettings(index, 'dither');
      expect(results.any((e) => e.panelId == 'eq.guider'), isTrue);
    });

    test('keyword "park" surfaces both Mount and Safety Policies', () {
      final results = searchSettings(index, 'park').map((e) => e.panelId).toSet();
      expect(results, containsAll(['eq.mount', 'safety.policies']));
    });

    test('group label "equipment" surfaces equipment panels', () {
      final results = searchSettings(index, 'equipment');
      expect(results.any((e) => e.groupLabel == 'Equipment'), isTrue);
    });

    test('no-match query returns empty', () {
      expect(searchSettings(index, 'xyzzyplugh-no-such-word'), isEmpty);
    });

    test('limit caps result count', () {
      final all = searchSettings(index, 'a');
      final capped = searchSettings(index, 'a', limit: 2);
      expect(capped.length, lessThanOrEqualTo(2));
      expect(all.length, greaterThanOrEqualTo(capped.length));
    });
  });

  group('buildSearchIndex', () {
    test('returns one entry per panel in the settings tree', () {
      final entries = buildSearchIndex();
      expect(entries.length, greaterThan(20)); // 22 panels in Phase 12h.2
      // Spot-check a few known panels exist.
      final ids = entries.map((e) => e.panelId).toSet();
      expect(ids, containsAll([
        'eq.camera',
        'eq.mount',
        'img.defaults',
        'session.storage',
        'safety.diagnostics',
        'profile.active',
      ]));
    });

    test('Advanced Mode search has no Advanced settings hit (#2036)', () {
      bool advanced(SettingsSearchEntry e) =>
          e.settingId == 'app.settings.advanced';
      expect(buildSearchIndex(simple: false).where(advanced), isEmpty);
      expect(buildSearchIndex(simple: true).where(advanced), hasLength(1));
    });
  });

  group('§61.10 navigation entries', () {
    test('"go to sequence" surfaces the Sequence tab navigation hit first', () {
      final index = buildSearchIndex();
      final results = searchSettings(index, 'go to sequence');
      expect(results, isNotEmpty);
      expect(results.first.label, 'Go to Sequence');
      expect(results.first.tabIndex, kRunTabIndex);
    });

    test('each main tab is reachable by an intent word', () {
      final index = buildSearchIndex();
      expect(searchSettings(index, 'planning').any((e) => e.tabIndex == 0), isTrue);
      expect(searchSettings(index, 'sequencer').any((e) => e.tabIndex == kRunTabIndex), isTrue);
      expect(searchSettings(index, 'live view').any((e) => e.tabIndex == kLiveTabIndex), isTrue);
      expect(searchSettings(index, 'checklist').any((e) => e.tabIndex == kSetupTabIndex), isTrue);
      expect(searchSettings(index, 'preferences').any((e) => e.tabIndex == kOptionsTabIndex), isTrue);
    });

    test('navigation hits carry a stable synthetic id', () {
      final index = buildSearchIndex();
      final nav = index.where((e) => e.tabIndex != null).toList();
      expect(nav, hasLength(5));
      expect(nav.map((e) => e.id), everyElement(startsWith('nav.')));
    });
  });

  group('§61.10 action entries', () {
    test('every action id is unique and prefixed action.', () {
      final index = buildSearchIndex(switchLook: 'Switch look: Standard', skyAlbum: 'Sky Album');
      final actions = index.where((e) => e.actionId != null).toList();
      expect(actions, hasLength(18));
      expect(actions.map((e) => e.id).toSet().length, actions.length);
      expect(actions.map((e) => e.id), everyElement(startsWith('action.')));
    });

    test('actions are reachable by intent words', () {
      final index = buildSearchIndex(skyAlbum: 'Sky Album');
      expect(searchSettings(index, 'image library').any((e) => e.actionId == 'action.library'), isTrue);
      expect(searchSettings(index, 'dark library').any((e) => e.actionId == 'action.calibration'), isTrue);
      expect(searchSettings(index, 'best frames').any((e) => e.actionId == 'action.stats'), isTrue);
      expect(searchSettings(index, 'monitor').any((e) => e.actionId == 'action.monitor'), isTrue);
      expect(searchSettings(index, 'messier').any((e) => e.actionId == 'action.album'), isTrue);
      expect(searchSettings(index, 'idioma').any((e) => e.panelId == 'app.language'), isTrue);
      expect(searchSettings(index, 'backup').any((e) => e.actionId == 'action.backup'), isTrue);
      expect(searchSettings(index, 'wizard').any((e) => e.actionId == 'action.wizard'), isTrue);
      expect(searchSettings(index, 'unread').any((e) => e.actionId == 'action.notifications'), isTrue);
    });
  });

  test('Software & updates is found by its name and by its use, in both languages', () {
    final pt = buildSearchIndex(l10n: lookupAppLocalizations(const Locale('pt', 'BR')));
    for (final (index, words) in [
      (buildSearchIndex(), ['software & updates', 'update', 'version']),
      (pt, ['software e atualizações', 'atualizar']),
    ]) {
      for (final word in words) {
        expect(searchSettings(index, word).any((e) => e.panelId == 'app.updates'), isTrue, reason: word);
      }
    }
    expect(pt.singleWhere((e) => e.panelId == 'app.updates' && e.settingId == null).label, 'Software e atualizações');
  });

  test('the switch for newer versions of the app is found, and leads to its page', () {
    final index = buildSearchIndex();
    for (final word in ['newer version', 'beta', 'release']) {
      final hit = searchSettings(index, word).where((e) => e.settingId == 'app.updates.newer_version').single;
      expect(hit.panelId, 'app.updates', reason: word);
    }
  });

  test('#1154 the Run shortcuts and the planner are palette actions', () {
    final index = buildSearchIndex();
    String? actionFor(String label) =>
        index.where((e) => e.label == label).map((e) => e.actionId).firstOrNull;
    expect(actionFor('Run or resume the sequence (⌘R)'), 'action.run.start');
    expect(actionFor('Pause or resume the sequence (Space)'), 'action.run.pause');
    expect(actionFor('Plan tonight…'), 'action.plan.tonight');
    // Searching the key itself finds the shortcut (the palette is the cheat sheet).
    expect(searchSettings(index, 'cmd r', limit: 5).map((e) => e.actionId), contains('action.run.start'));
    expect(searchSettings(index, 'space', limit: 5).map((e) => e.actionId), contains('action.run.pause'));
    expect(searchSettings(index, 'plan tonight', limit: 5).first.actionId, 'action.plan.tonight');
  });

  test('#1170 equipment operations are palette actions', () {
    final index = buildSearchIndex();
    expect(searchSettings(index, 'park', limit: 10).map((e) => e.actionId), contains('action.mount.park'));
    expect(searchSettings(index, 'warm up', limit: 10).map((e) => e.actionId), contains('action.camera.cooler_off'));
    expect(searchSettings(index, 'tracking', limit: 10).map((e) => e.actionId),
        containsAll(['action.mount.tracking_on', 'action.mount.tracking_off']));
  });

  test('#1170 templates and tonight\'s targets become entries when the palette is given them', () {
    final index = buildSearchIndex(
      templateNames: ['Deep Sky LRGB', 'Narrowband SHO'],
      targets: [('M31', 'Andromeda Galaxy', 'galaxy'), ('NGC7000', 'North America Nebula', 'HII')],
    );
    expect(searchSettings(index, 'lrgb', limit: 5).first.actionId, '${templateActionPrefix}Deep Sky LRGB');
    expect(searchSettings(index, 'andromeda', limit: 5).first.actionId, '${gotoActionPrefix}M31');
    expect(searchSettings(index, 'andromeda', limit: 5).first.label, 'Go to Andromeda Galaxy');
    expect(searchSettings(index, 'north america', limit: 5).first.description, 'HII');
    expect(buildSearchIndex().where((e) => e.actionId?.startsWith(gotoActionPrefix) ?? false), isEmpty,
        reason: 'nothing dynamic without data');
  });

  test('#1774 Companion Mode search has no hit that opens the full UI', () {
    const fullUi = [
      'action.library',
      'action.calibration',
      'action.stats',
      'action.plan.tonight',
    ];
    bool template(SettingsSearchEntry e) =>
        e.actionId?.startsWith(templateActionPrefix) ?? false;
    bool goto(SettingsSearchEntry e) =>
        e.actionId?.startsWith(gotoActionPrefix) ?? false;
    const targets = [('m31', 'Andromeda', 'Galaxy')];
    final phone = buildSearchIndex(
      companion: true,
      templateNames: ['T'],
      targets: targets,
    );
    final ids = phone.map((e) => e.actionId).toSet();
    for (final id in fullUi) {
      expect(ids, isNot(contains(id)));
    }
    expect(phone.where(template), isEmpty);
    expect(phone.where(goto), isEmpty);
    expect(phone.where((e) => e.tabIndex != null), isEmpty);
    expect(ids, containsAll(['action.wizard', 'action.mount.park']));

    final desktop = buildSearchIndex(templateNames: ['T'], targets: targets);
    expect(desktop.map((e) => e.actionId), containsAll(fullUi));
    expect(desktop.where(template), isNotEmpty);
    expect(desktop.where(goto), isNotEmpty);
    expect(desktop.where((e) => e.tabIndex != null), isNotEmpty);
  });
}
