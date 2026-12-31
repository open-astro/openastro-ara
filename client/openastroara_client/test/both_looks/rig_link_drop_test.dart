import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/screens/launch_profile_screen.dart';
import 'package:openastroara/screens/tabs/sequencer_tab.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/sequencer/sequencer_palette.dart';

import 'fake_rig.dart';
import 'looks.dart';

/// Gap 1 of ADR 0027: when the rig link drops, Standard stays on the page the
/// person was on, under the same Connect to your rig card Simple shows.

/// A name in each part of the window: the top bar, the tabs, the status bar,
/// the page and the card.
const _names = [
  'Night mode',
  'Checklist',
  'Emergency Stop',
  'Ready to build tonight',
  'Connect to your rig',
];

void main() {
  setUpAll(prepareLooks);

  final card = find.byKey(const Key('simple-rig-card'));

  testWidgets(
    'Standard keeps its page under the Connect card while the link is down, and the card goes when it is back',
    (tester) async {
      final link = RigLink();
      final shell = await showLook(
        tester,
        Look.full,
        FakeRig(),
        launch: true,
        socket: link.call,
      );
      shell.read(profileGatePassedProvider.notifier).pass();
      await settle(tester);
      final page = tester.state(find.byType(AppShell));
      expect(card, findsNothing);

      link.drop();
      await settle(tester);
      // Long after the 15 s that used to send Standard to the profiles (#1570).
      await tester.pump(const Duration(minutes: 2));
      await settle(tester);
      expect(find.byType(LaunchProfileScreen), findsNothing);
      expect(card, findsOneWidget);
      expect(find.text('Connect to your rig'), findsOneWidget);
      expect(
        find.byKey(const Key('simple-rig-card-reconnect')),
        findsOneWidget,
      );
      // The very same page, state and all, under the card.
      expect(tester.state(find.byType(AppShell)), same(page));

      link.comeBack();
      await tester.pump(const Duration(seconds: 15));
      await settle(tester);
      expect(card, findsNothing);
      expect(tester.state(find.byType(AppShell)), same(page));
      await closeLook(tester, shell);
    },
  );

  testWidgets(
    'Standard planning offline shows the card to go online, and × folds it into a bar',
    (tester) async {
      final shell = await showLook(tester, Look.full, FakeRig());
      shell.read(offlineModeProvider.notifier).enter();
      await settle(tester);
      expect(card, findsOneWidget);
      expect(find.text('Go online'), findsOneWidget);

      await tester.tap(find.byKey(const Key('simple-rig-card-close')));
      await settle(tester);
      expect(card, findsNothing);
      expect(find.byKey(const Key('rig-link-cover-bar')), findsOneWidget);

      await tester.tap(find.byKey(const Key('simple-rig-bar-connect')));
      await settle(tester);
      expect(card, findsOneWidget);
      await closeLook(tester, shell);
    },
  );

  /// Whether what has the keyboard is in [of].
  bool focusIn(Finder of) {
    final at = FocusManager.instance.primaryFocus?.context as Element?;
    if (at == null) return false;
    final wanted = of.evaluate().toSet();
    var found = wanted.contains(at);
    at.visitAncestorElements((e) => !(found = found || wanted.contains(e)));
    return found;
  }

  testWidgets(
    'under the Connect card Tab reaches the card, the bars and Emergency Stop, never the dimmed page',
    (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, Look.full, rig, socket: link.call);
      final page = find.byType(SequencerTab);
      final places = {
        'the page': page,
        'the card': card,
        'the tabs': find.byType(NavigationRail),
        'the top bar': find.widgetWithIcon(
          IconButton,
          Icons.nights_stay_outlined,
        ),
        'Emergency Stop': find.byType(EmergencyStopButton),
      };
      Future<Set<String>> tabThrough() async {
        final been = <String>{};
        for (var i = 0; i < 80; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          for (final MapEntry(:key, :value) in places.entries) {
            if (focusIn(value)) been.add(key);
          }
        }
        return been;
      }

      expect(await tabThrough(), contains('the page'));
      link.drop();
      await settle(tester);
      expect(card, findsOneWidget);
      expect(await tabThrough(), {...places.keys}..remove('the page'));
      await closeLook(tester, shell);
    },
  );

  testWidgets(
    'under the Connect card a screen reader finds the card, the bars and Emergency Stop, never the dimmed page',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final link = RigLink();
      final shell = await showLook(
        tester,
        Look.full,
        FakeRig(),
        socket: link.call,
      );
      Future<Set<String>> heard() async {
        await tester.pump();
        return {
          for (final n in find.semantics.byPredicate((_) => true).evaluate())
            for (final said in [n.label, n.tooltip])
              for (final name in _names)
                if (said.contains(name)) name,
        };
      }

      expect(await heard(), {..._names}..remove('Connect to your rig'));
      link.drop();
      await settle(tester);
      expect(card, findsOneWidget);
      expect(await heard(), {..._names}..remove('Ready to build tonight'));
      semantics.dispose();
      await closeLook(tester, shell);
    },
  );

  testWidgets(
    'a field of the page has the keyboard back once the link is, unless the person went elsewhere',
    (tester) async {
      final link = RigLink();
      final shell = await showLook(
        tester,
        Look.full,
        FakeRig(),
        socket: link.call,
      );
      final field = find.descendant(
        of: find.byType(SequencerPalette),
        matching: find.byType(EditableText),
      );
      Future<void> down() async {
        link.drop();
        await settle(tester);
        expect(card, findsOneWidget);
        expect(focusIn(find.byType(SequencerTab)), isFalse);
      }

      Future<void> up() async {
        link.comeBack();
        await tester.pump(const Duration(seconds: 15));
        await settle(tester);
        expect(card, findsNothing);
      }

      shell.read(selectedSequenceIdProvider.notifier).select('run');
      await settle(tester);
      await tester.tap(field);
      await settle(tester);
      await down();
      await up();
      expect(focusIn(field), isTrue);

      await down();
      final stop = find.byType(EmergencyStopButton);
      for (var i = 0; i < 80 && !focusIn(stop); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focusIn(stop), isTrue);
      await up();
      expect(focusIn(stop), isTrue);
      await closeLook(tester, shell);
    },
  );

  test('the card waits for a fresh shell to dial, and leaves a rig that is going down alone', () {
    bool shows({
      bool offline = false,
      bool armed = true,
      bool linkUp = false,
      bool leaving = false,
      bool takenOver = false,
    }) => standardShowsRigCard(
      offline: offline,
      hasServer: true,
      linkUp: linkUp,
      armed: armed,
      leaving: leaving,
      takenOver: takenOver,
    );
    expect(shows(), isTrue);
    expect(shows(linkUp: true), isFalse);
    expect(shows(armed: false), isFalse);
    expect(shows(leaving: true), isFalse);
    expect(shows(takenOver: true), isFalse);
    expect(shows(offline: true, armed: false, linkUp: false), isTrue);
  });
}
