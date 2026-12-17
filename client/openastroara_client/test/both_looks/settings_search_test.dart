import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/album/sky_album_screen.dart';
import 'package:openastroara/screens/settings/settings_shell.dart';
import 'package:openastroara/state/settings/settings_search.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/widgets/album/album_card.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _look = 'Switch look: Standard';
const _template = 'Deep Sky LRGB';

/// Everything the search of the full UI offers beside settings and help.
final _hits = buildSearchIndex(
  simple: false,
  templateNames: const [_template],
  skyAlbum: 'Sky Album',
  switchLook: _look,
).where((e) => e.actionId != null || e.tabIndex != null);

FakeRig _rig() => FakeRig({
  '/api/v1/sequences/templates': [
    {'name': _template, 'category': 'Imaging', 'is_built_in': true},
  ],
});

Finder _hit(String label) => find.descendant(
  of: find.byType(ListView),
  matching: find.byWidgetPredicate((w) => w is Text && w.data == label),
);

/// All settings in Simple Mode, its search open on [label].
Future<ProviderContainer> _search(WidgetTester tester, String label) async {
  final container = await showLook(tester, Look.simple, _rig());
  expect(
    await follow(
      tester,
      Look.simple,
      const Way([
        'tip:Settings',
        '#simple-all-settings',
      ], shows: 'Unattended running'),
    ),
    isNull,
  );
  await tester.tap(find.textContaining('Search settings ('));
  await settle(tester);
  await tester.enterText(find.byType(EditableText).hitTestable(), label);
  await settle(tester);
  return container;
}

Future<void> _open(WidgetTester tester, String label) async {
  await tester.ensureVisible(_hit(label).first);
  await tester.tap(_hit(label).first);
  await settle(tester);
}

/// The search in All settings, opened from Simple Mode.
void main() {
  setUpAll(prepareLooks);

  for (final hit in _hits) {
    testWidgets('search in Simple: "${hit.label}" never leaves Simple unasked', (
      tester,
    ) async {
      final container = await _search(tester, hit.label);
      if (_hit(hit.label).evaluate().isNotEmpty) {
        await _open(tester, hit.label);
        expect(
          container.read(simpleModeActiveProvider),
          hit.label != _look,
          reason: 'only Switch look leaves',
        );
      } else {
        expect(hit.label, isNot(_look));
      }
      await closeLook(tester, container);
    });
  }

  testWidgets("search in Simple lists none of the full UI's own places", (
    tester,
  ) async {
    final container = await _search(tester, 'Go to');
    Future<void> none(String words, String label) async {
      await tester.enterText(find.byType(EditableText).hitTestable(), words);
      await settle(tester);
      expect(_hit(label), findsNothing);
    }

    await none('Go to', 'Go to Sequence');
    await none('Plan tonight', 'Plan tonight…');
    await none('template', 'New sequence from template: $_template');
    // Simple starts and pauses its list on Plan.
    await none('sequence', 'Run or resume the sequence (⌘R)');
    await closeLook(tester, container);
  });

  testWidgets("search in Simple: a tile held on Monitor opens Simple's own place", (
    tester,
  ) async {
    final container = await _search(tester, 'Monitor');
    await _open(tester, 'Monitor');
    await tester.longPress(find.byKey(const Key('simple-monitor-conditions')));
    await settle(tester);
    expect(container.read(simpleModeActiveProvider), isTrue);
    expect(find.byType(SettingsShell), findsNothing);
    expect(find.byKey(const Key('simple-monitor')), findsNothing);
    await closeLook(tester, container);
  });

  testWidgets("search in Simple: Resume Target in the Image Library opens Simple's Plan", (
    tester,
  ) async {
    final container = await _search(tester, 'Open Image Library');
    await _open(tester, 'Open Image Library');
    expect(
      await follow(
        tester,
        Look.simple,
        const Way([
          'tip:Session actions',
          'Resume Target',
        ], shows: '#simple-run-target-card'),
      ),
      isNull,
    );
    await closeLook(tester, container);
  });

  testWidgets("search in Simple: a card of the Sky Album opens Simple's Plan", (
    tester,
  ) async {
    final container = await _search(tester, 'Sky Album');
    await _open(tester, 'Sky Album');
    tester.widget<AlbumCard>(find.byType(AlbumCard).first).onAction();
    await settle(tester);
    expect(find.byType(SkyAlbumScreen), findsNothing);
    expect(
      find.byKey(const Key('simple-run-target-card')).hitTestable(),
      findsOneWidget,
    );
    await closeLook(tester, container);
  });

  testWidgets("search in Simple: Calibration opens Simple's own", (
    tester,
  ) async {
    final container = await _search(tester, 'Open Calibration');
    await _open(tester, 'Open Calibration');
    expect(
      find.byKey(const Key('simple-calibration-tab-flats')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byType(SettingsShell), findsNothing);
    await closeLook(tester, container);
  });

  testWidgets('search in Simple still opens a settings page', (tester) async {
    final container = await _search(tester, 'where to find the solver');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('Solving parameters').hitTestable(), findsOneWidget);
    await closeLook(tester, container);
  });
}
