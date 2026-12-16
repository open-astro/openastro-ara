import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/imaging/capture_progress_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_live_stack_state.dart';
import 'package:openastroara/widgets/imaging/frame_viewer.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _stack = '/api/v1/equipment/camera/live-stack';

Map<String, Object?> _on({int lights = 3}) => {
  'enabled': true,
  'stack_seq': lights,
  'lights_stacked': lights,
  'lights_unregistered': 1,
  'target_name': 'M31',
};

/// The Live tab over a rig whose stack is as [status] says.
Future<(ProviderContainer, FakeRig)> _live(
  WidgetTester tester,
  Map<String, Object?> status,
) async {
  final rig = FakeRig({_stack: status, '$_stack/frame': onePixel});
  final shell = await showLook(tester, Look.full, rig);
  expect(
    await follow(tester, Look.full, const Way(['Live'], shows: 'Solve frame')),
    isNull,
  );
  await settle(tester);
  return (shell, rig);
}

final _picture = find.byKey(const Key('live-stack-frame'));
final _switch = find.byKey(const Key('live-stack-switch'));

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.tap(what);
  await settle(tester);
}

/// The rig's Live Stack on Full's Live tab.
void main() {
  setUpAll(prepareLooks);

  testWidgets('Full: the stacked picture fills the Live tab, and Last light '
      'brings the frames back', (tester) async {
    final (shell, rig) = await _live(tester, {'enabled': false});
    expect(_picture, findsNothing);
    expect(find.text('Last light'), findsNothing);

    rig.answers[_stack] = _on();
    await _tap(tester, _switch);
    expect(rig.told, contains('$_stack/start'));
    expect(_picture, findsOneWidget);
    expect(find.text('Live Stack · 3 lights · 1 left out · M31'), findsOneWidget);

    await _tap(tester, find.text('Last light'));
    expect(_picture, findsNothing);
    expect(find.byType(FrameViewer).hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('Full: Reset empties the stack and the switch stops it', (
    tester,
  ) async {
    final (shell, rig) = await _live(tester, _on());
    await _tap(tester, find.byKey(const Key('live-stack-reset')));
    expect(rig.told, contains('$_stack/reset'));
    expect(rig.told, isNot(contains('$_stack/stop')));
    rig.answers[_stack] = {'enabled': false};
    await _tap(tester, _switch);
    expect(rig.told, contains('$_stack/stop'));
    expect(find.byKey(const Key('live-stack-reset')), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Full: a photo of your own shows over the stack', (tester) async {
    final (shell, _) = await _live(tester, _on());
    expect(_picture, findsOneWidget);
    shell
        .read(captureProgressProvider.notifier)
        .beginExposing(const Duration(seconds: 2));
    await tester.pump();
    await tester.pump();
    expect(_picture, findsNothing);
    shell.read(captureProgressProvider.notifier).reset();
    await settle(tester);
    expect(_picture, findsNothing, reason: 'the photo stays up');
    await _tap(
      tester,
      find.descendant(
        of: find.byKey(const Key('live-stack-view')),
        matching: find.text('Live Stack'),
      ),
    );
    expect(_picture, findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('Full: a camera that cannot stack says why, without a switch', (
    tester,
  ) async {
    final (shell, _) = await _live(tester, {'unsupported': 'not_colour'});
    expect(find.text('Needs a color camera'), findsOneWidget);
    expect(_switch, findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('Full: the rig is asked about the stack only while the Live tab '
      'shows', (tester) async {
    final (shell, rig) = await _live(tester, _on());
    rig.asked.clear();
    await tester.pump(kSimpleLiveStackPoll);
    await settle(tester);
    expect(rig.asked, contains(_stack));

    shell.read(selectedTabIndexProvider.notifier).select(kRunTabIndex);
    await settle(tester);
    rig.asked.clear();
    await tester.pump(kSimpleLiveStackPoll * 3);
    await settle(tester);
    expect(rig.asked, isNot(contains(_stack)));
    await closeLook(tester, shell);
  });
}
