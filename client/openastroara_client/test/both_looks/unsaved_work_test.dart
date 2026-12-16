import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/notifications_settings_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/widgets/switch_look.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

Map<String, Object?> _sequence(String id) => {
  'id': id,
  'name': id,
  'created_utc': '2026-01-01T00:00:00Z',
  'body': {
    r'$type':
        'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
    'Name': id,
    'Items': {r'$type': itemsWrapperType, r'$values': <Object>[]},
  },
};

FakeRig _rig() => FakeRig({
  '/api/v1/sequences/a': _sequence('a'),
  '/api/v1/sequences/b': _sequence('b'),
});

/// Full with sequence a open and its name changed, not saved.
Future<ProviderContainer> _edited(WidgetTester tester) async {
  final container = await showLook(tester, Look.full, _rig());
  container.read(selectedSequenceIdProvider.notifier).select('a');
  await settle(tester);
  _rename(container, 'mine');
  return container;
}

void _rename(ProviderContainer c, String name) => c
    .read(sequenceEditorProvider.notifier)
    .setNodeField(const [], 'Name', name);

String? _open(ProviderContainer c) =>
    c.read(sequenceEditorProvider)?.body['Name'] as String?;

Future<void> _press(WidgetTester tester, String words) async {
  await tester.tap(
    find.descendant(of: find.byType(AlertDialog), matching: find.text(words)),
  );
  await settle(tester);
}

void main() {
  setUpAll(prepareLooks);

  testWidgets('the Sequence tab keeps unsaved edits when it is built again', (
    tester,
  ) async {
    final container = await _edited(tester);
    final tab = container.read(selectedTabIndexProvider.notifier);
    tab.select(kOptionsTabIndex);
    container.invalidate(visitedTabsProvider); // drops the tab, as a new shell
    await settle(tester);
    tab.select(kRunTabIndex);
    await settle(tester);
    expect(_open(container), 'mine');
    expect(container.read(sequenceEditorProvider.notifier).canUndo, isTrue);
    await closeLook(tester, container);
  });

  testWidgets('opening another sequence asks about unsaved edits first', (
    tester,
  ) async {
    final container = await _edited(tester);
    final pick = container.read(selectedSequenceIdProvider.notifier);
    pick.select('b');
    await settle(tester);
    expect(find.text('Discard your changes?'), findsOneWidget);
    await _press(tester, 'Keep editing');
    expect(_open(container), 'mine');
    expect(container.read(selectedSequenceIdProvider), 'a');

    pick.select('b');
    await settle(tester);
    await _press(tester, 'Discard');
    expect(_open(container), 'b');

    pick.select('a'); // nothing to lose: no question
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(_open(container), 'a');
    await closeLook(tester, container);
  });

  testWidgets('the launchpad asks about unsaved edits and drops them', (
    tester,
  ) async {
    final container = await _edited(tester);
    container.read(profileGatePassedProvider.notifier).pass();
    final pages = container.read(notificationsSettingsProvider.notifier);
    container.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
    container
        .read(selectedSettingsPanelProvider.notifier)
        .select('session.notifications');
    await settle(tester);
    pages.setPushoverToken('mine');
    expect(pages.hasUnsavedEdits, isTrue);
    Future<void> leave() async {
      await tester.tap(find.text('Launchpad'));
      await settle(tester);
    }

    await leave();
    expect(
      find.text(
        'Your changes to the sequence are not saved.\n'
        'Your changes in Settings are not saved.',
      ),
      findsOneWidget,
    );
    await _press(tester, 'Keep editing');
    expect(container.read(profileGatePassedProvider), isTrue);
    expect(_open(container), 'mine');
    expect(pages.hasUnsavedEdits, isTrue);

    await leave();
    await _press(tester, 'Discard');
    expect(container.read(profileGatePassedProvider), isFalse);
    expect(_open(container), 'a');
    expect(pages.hasUnsavedEdits, isFalse);
    await closeLook(tester, container);
  });

  testWidgets('another profile asks about unsaved settings first', (
    tester,
  ) async {
    final rig = FakeRig({
      '/api/v1/profiles': {
        'active_id': 'p',
        'profiles': [
          for (final id in ['p', 'q']) {'id': id, 'name': 'Profile $id'},
        ],
      },
    });
    final container = await showLook(tester, Look.full, rig);
    const way = Way([
      'tip:Settings',
      'Active profile',
      'Manage profiles…',
    ], shows: 'Profile q');
    expect(await follow(tester, Look.full, way), isNull);
    final pages = container.read(notificationsSettingsProvider.notifier);
    await tester.runAsync(
      () => pages.load(container.read(profileApiProvider)!),
    );
    pages.setPushoverToken('mine');

    Future<void> makeActive() async {
      await tester.tap(find.byType(PopupMenuButton<String>).last);
      await settle(tester);
      await tester.tap(find.text('Make active'));
      await settle(tester);
    }

    await makeActive();
    expect(
      find.text('Your changes in Settings are not saved.'),
      findsOneWidget,
    );
    await _press(tester, 'Keep editing');
    expect(rig.told, isNot(contains('/api/v1/profiles/q/select')));
    expect(pages.hasUnsavedEdits, isTrue);

    await makeActive();
    await _press(tester, 'Discard');
    expect(rig.told.where((p) => p.contains('/profiles/q')), hasLength(1));
    await closeLook(tester, container);
  });

  testWidgets('the other design asks about unsaved edits first', (
    tester,
  ) async {
    final container = await _edited(tester);
    Future<void> change() async {
      await tester.tap(find.byType(SwitchLookButton));
      await settle(tester);
    }

    await change();
    expect(
      find.text('Your changes to the sequence are not saved.'),
      findsOneWidget,
    );
    await _press(tester, 'Keep editing');
    expect(container.read(simpleModeActiveProvider), isFalse);
    expect(_open(container), 'mine');

    await change();
    await _press(tester, 'Discard');
    expect(container.read(simpleModeActiveProvider), isTrue);
    expect(_open(container), 'a');
    await closeLook(tester, container);
  });
}
