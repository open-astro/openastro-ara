import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/help/registry.dart';
import 'package:openastroara/settings/registry.dart';
import 'package:openastroara/state/settings/settings_search.dart';

/// #1589 — "Use telescope side of pier" is explained in plain words and can be
/// found by search.
void main() {
  const id = 'safety.policies.meridian_use_side_of_pier';

  test('the side of pier help says what it does, to leave it on, and when to turn it off', () {
    final help = helpRegistry[id]!;
    expect(help.key, id);
    expect(help.title, 'Use telescope side of pier');
    expect(help.body, contains('leave it on normally'));
    expect(help.body, contains('reports the wrong side'));
    expect(
      help.body,
      contains('the flip never starts after the target crosses the meridian'),
    );
    expect(help.body, contains('flips by time alone'));
    // The cases where the flip routine can run once more match the changelog
    // and the user guide.
    for (final repeat in [
      'when a run starts or is stopped and started again',
      'when the same target is queued twice',
      'when a run made before this version changes filter',
      'when mosaic panels sit very close together',
    ]) {
      expect(
        help.body,
        contains(repeat),
        reason: 'the Off bullet names: $repeat',
      );
    }
    // A mount with no side of pier is flipped once per target with the switch
    // on, so the help must not send its owner to the switch.
    expect(help.body, contains('A mount that reports no side at all needs no change'));
    // The body names no mount brand; per-vendor driverNotes are free to.
    for (final brand in ['iOptron', 'ZWO', 'Sky-Watcher', 'Celestron']) {
      expect(
        help.body.toLowerCase(),
        isNot(contains(brand.toLowerCase())),
        reason: 'no mount brand is named in the body',
      );
    }
    expect(
      helpRegistry['safety.policies.meridian_flip_auto']!.relatedSettings,
      contains(id),
      reason: 'reachable from the Auto flip help',
    );
  });

  test('the side of pier switch is in the settings registry with no client default, and search finds it', () {
    final setting = settingsRegistry.singleWhere((s) => s.id == id);
    expect(setting.label, 'Use telescope side of pier');
    expect(
      setting.description,
      isNot(contains('#')),
      reason: 'search shows the description: no issue number',
    );
    expect(setting.type.kind, SettingTypeKind.bool);
    expect(
      setting.defaultValue,
      isNull,
      reason: 'the rig owns the default (ADR 0015 rule 3)',
    );
    expect(setting.profilePath, 'safety.meridian_use_side_of_pier');
    expect(setting.path, ['Settings', 'Unattended running', 'When to stop']);

    final hits = searchSettings(buildSearchIndex(), 'side of pier');
    expect(hits.map((e) => e.settingId), contains(id));
  });
}
