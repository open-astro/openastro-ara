import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/plate_solve_result.dart';
import 'package:openastroara/services/plate_solve_api.dart';
import 'package:openastroara/state/imaging/solve_state.dart';
import 'package:openastroara/screens/simple/simple_solve_panel.dart';
import 'package:openastroara/state/imaging/last_frame_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_run_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _solvePath = '/api/v1/platesolve/frames/frame/solve';

/// The rig's answer for the frame on screen: the Horsehead's field.
const _solved = {
  'success': true,
  'ra': 5.683,
  'dec': -2.45,
  'orientation': 12.4,
  'pixel_scale': 1.21,
};

class _Queue extends SimpleRunNotifier {
  @override
  SimpleRun build() => const SimpleRun(
    sequenceId: 'q',
    targets: [
      SimpleTarget(
        name: 'Horsehead Nebula',
        steps: [],
        raDeg: 85.25,
        decDeg: -2.43,
      ),
    ],
  );
}

class _Solver extends PlateSolveApi {
  _Solver(super.server);
  @override
  Future<PlateSolveResult> solve(String id) async =>
      PlateSolveResult.fromJson(_solved);
}

class _NoRun extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => null;
}

void main() {
  setUpAll(prepareLooks);

  for (final (look, info) in [
    (Look.simple, ['#simple-settings', '#simple-info-on']),
    (Look.phone, ['#simple-info']),
  ]) {
    testWidgets(
      '${look.title}: Solve frame solves the frame on screen and shows its figures',
      (tester) async {
        final rig = FakeRig({'/api/v1/frames/next/preview': onePixel})
          ..replies[_solvePath] = _solved;
        final container = await showLook(tester, look, rig);
        expect(
          await follow(tester, look, Way(info, shows: '#simple-solve-frame')),
          isNull,
        );
        await tester.tap(find.byKey(const Key('simple-solve-frame')));
        await settle(tester);
        // The same call as Standard's Solve frame, on the frame shown: no
        // new exposure.
        expect(rig.told, contains(_solvePath));
        expect(
          rig.told.where((p) => p.contains('/exposure')),
          isEmpty,
          reason: 'it solves the frame shown, it takes none',
        );
        expect(find.textContaining('Solved in '), findsOneWidget);
        expect(find.text('5h 40m 59s'), findsOneWidget);
        expect(find.text('12.4°'), findsOneWidget);
        expect(find.text('1.21″/px'), findsOneWidget);
        expect(find.text('Solve again'), findsOneWidget);
        // Above the deck and inside the screen.
        final panel = tester.getRect(
          find.byKey(const Key('simple-solve-panel')),
        );
        expect(panel.right, lessThanOrEqualTo(look.size.width));
        expect(panel.top, greaterThanOrEqualTo(0));
        final deck = find.byKey(const Key('companion-deck'));
        if (deck.evaluate().isNotEmpty) {
          expect(panel.bottom, lessThanOrEqualTo(tester.getRect(deck).top));
        }
        final button = tester.getSize(
          find.byKey(const Key('simple-solve-frame')),
        );
        expect(button.height, greaterThanOrEqualTo(44));
        // The next frame starts again from nothing.
        container.read(lastCapturedFrameIdProvider.notifier).set('next');
        await settle(tester);
        expect(find.textContaining('Solved in '), findsNothing);
        expect(find.text('Solve frame'), findsOneWidget);
        await closeLook(tester, container);
      },
    );
  }

  testWidgets('Simple: no solution and no frame are said in plain words', (
    tester,
  ) async {
    final rig = FakeRig()..replies[_solvePath] = {'success': false};
    final container = await showLook(tester, Look.simple, rig, frame: false);
    expect(
      await follow(
        tester,
        Look.simple,
        const Way([
          '#simple-settings',
          '#simple-info-on',
        ], shows: '#simple-solve-frame'),
      ),
      isNull,
    );
    await tester.tap(find.byKey(const Key('simple-solve-frame')));
    await settle(tester);
    expect(find.text('Take a frame first, then solve it.'), findsOneWidget);
    expect(rig.told, isNot(contains(_solvePath)));
    container.read(lastCapturedFrameIdProvider.notifier).set('frame');
    await settle(tester);
    await tester.tap(find.byKey(const Key('simple-solve-frame')));
    await settle(tester);
    expect(find.textContaining('No solution: too few stars'), findsOneWidget);
    await closeLook(tester, container);
  });

  testWidgets('the solve says how far it is from the plan\'s target', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(
          const AraServer(hostname: 'rig.test', port: 5555),
        ),
        simpleRunProvider.overrideWith(_Queue.new),
        sequenceRunStateProvider.overrideWith(_NoRun.new),
        plateSolveApiFactoryProvider.overrideWithValue((s) => _Solver(s)),
      ],
    );
    container.read(lastCapturedFrameIdProvider.notifier).set('frame');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SimpleSolvePanel(facts: [('HFR', '2.10')])),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('simple-solve-frame')));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(
      find.text('1.2′ from Horsehead Nebula, the plan\'s target.'),
      findsOneWidget,
    );
    await closeLook(tester, container);
  });
}
