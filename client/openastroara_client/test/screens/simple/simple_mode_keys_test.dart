import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/screens/simple/simple_device_windows.dart';
import 'package:openastroara/screens/simple/simple_queue_screen.dart'
    show simpleQueueSheetProvider;
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart'
    show kLiveTabIndex, kOptionsTabIndex, selectedSettingsPanelProvider;
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart'
    show
        SimpleModeScreen,
        nightFocusStateProvider,
        nightPolarAlignStateProvider,
        simpleShowingProvider;
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/setup/setup_readiness.dart'
    show SetupStepState;
import 'package:openastroara/state/server_state.dart'
    show discoveredServersProvider;
import 'package:openastroara/models/server.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/models/autofocus_run.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/state/focus/autofocus_live_state.dart';
import 'package:openastroara/services/polar_align_api.dart'
    show PolarAlignClient;
import 'package:openastroara/state/polar_align/polar_align_state.dart';

import '../../support/real_fonts.dart';

// The modes by the keyboard, and the marks the menu puts on them. The shell's
// own harness lives in simple_shell_test.dart; this file keeps a small copy.

class _MemPrefs extends SimpleModePrefsService {
  bool value = true;
  @override
  Future<bool> load() async => value;
  @override
  Future<void> save(bool enabled) async => value = enabled;
}

class _RunState extends SequenceRunStateNotifier {
  _RunState(this.value);
  final SequenceRunStateInfo value;
  @override
  Future<SequenceRunStateInfo?> build() async => value;
}

class _Plan extends SimpleRunNotifier {
  _Plan(this.value);
  final SimpleRun value;
  @override
  SimpleRun build() => value;
}

/// A plan of 40 frames with 12 taken, running.
final _runningPlan = <Override>[
  simpleRunProvider.overrideWith(
    () => _Plan(
      const SimpleRun(
        sequenceId: 'seq-1',
        started: true,
        targets: [
          SimpleTarget(
            name: 'M31',
            steps: [
              FilterPlanStep(
                filterName: 'L',
                exposureSeconds: 120,
                frameCount: 40,
              ),
            ],
          ),
        ],
      ),
    ),
  ),
  sequenceRunStateProvider.overrideWith(
    () => _RunState(
      const SequenceRunStateInfo(
        sequenceId: 'seq-1',
        state: SequenceRunState.running,
        framesCaptured: 12,
      ),
    ),
  ),
];

/// The live views with a setter, so a case can fold a later run into them.
class _FocusLive extends AutofocusLiveNotifier {
  @override
  AutofocusLive build() => AutofocusLive.idle;
  void put(AutofocusLive v) => state = v;
}

class _PolarLive extends PolarAlignLiveNotifier {
  @override
  PolarAlignLive build() => const PolarAlignLive();
  void put(PolarAlignLive v) => state = v;
}

/// The daemon's polar status: green tonight, ended `failed`.
class _FailedPolarApi implements PolarAlignClient {
  @override
  Future<void> measurePrecision({int count = 3}) async {}
  @override
  Future<PolarAlignStatus?> getStatus() async => PolarAlignStatus(
    state: PolarAlignStates.failed,
    lastResult: PolarAlignLastResult(
      errorArcmin: 4,
      completedUtc: DateTime.now().toUtc(),
    ),
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StartOnLive extends SelectedTabIndexNotifier {
  @override
  int build() => kLiveTabIndex;
}

const _computer = Size(1280, 900);
const _tablet = Size(820, 1180);
const _phone = Size(390, 844);

/// The six modes that have a key, in the order of the night.
const _order = [
  SimpleModeScreen.preview,
  SimpleModeScreen.focus,
  SimpleModeScreen.polarAlign,
  SimpleModeScreen.guide,
  SimpleModeScreen.plan,
  SimpleModeScreen.calibration,
];

Finder _tile(String name) => find.byKey(Key('companion-section-$name'));
Finder _tick(String name) => find.descendant(
  of: _tile(name),
  matching: find.byKey(const Key('menu-tile-done')),
);
Finder _dot(String name) => find.descendant(
  of: _tile(name),
  matching: find.byKey(const Key('menu-tile-running')),
);

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('companion-menu-button')));
  await tester.pump();
  expect(find.byKey(const Key('companion-menu')), findsOneWidget);
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Size size, {
  List<Override> extra = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      companionPlatformProvider.overrideWithValue(
        size == _computer ? TargetPlatform.linux : TargetPlatform.iOS,
      ),
      simpleModePrefsProvider.overrideWithValue(_MemPrefs()),
      simpleModeFeaturePrefsProvider.overrideWithValue(_MemPrefs()),
      discoveredServersProvider.overrideWith(
        (ref) => const Stream<AraServer>.empty(),
      ),
      selectedTabIndexProvider.overrideWith(_StartOnLive.new),
      ...extra,
    ],
  );
  addTearDown(container.dispose);
  await container.read(simpleModeProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: const SimpleShell(planetarium: SizedBox(key: Key('sky'))),
      ),
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  setUpAll(loadRealFonts);

  for (final size in [_computer, _tablet, _phone]) {
    group('modes at ${size.width.toInt()}', () {
      testWidgets(
        'keys 1 to 6 pick the mode in the order of the night; the arrow keys walk the modes',
        (tester) async {
          final c = await _pump(tester, size);
          const digits = [
            LogicalKeyboardKey.digit1,
            LogicalKeyboardKey.digit2,
            LogicalKeyboardKey.digit3,
            LogicalKeyboardKey.digit4,
            LogicalKeyboardKey.digit5,
            LogicalKeyboardKey.digit6,
          ];
          for (var i = 0; i < 6; i++) {
            await tester.sendKeyEvent(digits[i]);
            await tester.pump();
            expect(
              c.read(simpleShowingProvider),
              _order[i],
              reason: 'key ${i + 1}',
            );
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          expect(
            c.read(simpleShowingProvider),
            SimpleModeScreen.polarAlign,
            reason: 'arrow down: the next mode',
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pump();
          expect(
            c.read(simpleShowingProvider),
            SimpleModeScreen.preview,
            reason: 'arrow up twice: Preview',
          );
        },
      );

      testWidgets(
        'a tick marks Focus when it is done tonight, stays on while Focus is open, and Polar align has none (#1565 reads)',
        (tester) async {
          final c = await _pump(
            tester,
            size,
            extra: [
              nightFocusStateProvider.overrideWithValue(SetupStepState.done),
              nightPolarAlignStateProvider.overrideWithValue(
                SetupStepState.pending,
              ),
            ],
          );
          await _openMenu(tester);
          expect(_tick('focus'), findsOneWidget);
          expect(_tick('polarAlign'), findsNothing);
          expect(
            tester.getSemantics(_tile('focus')).label,
            contains('Focus, done tonight'),
          );
          expect(
            tester.getSemantics(_tile('polarAlign')).label,
            isNot(contains('done tonight')),
          );
          await tester.tap(_tile('focus'));
          await tester.pump();
          expect(c.read(simpleShowingProvider), SimpleModeScreen.focus);
          await _openMenu(tester);
          expect(
            _tick('focus'),
            findsOneWidget,
            reason: 'the tick stays on the open mode',
          );
        },
      );

      testWidgets('a steady dot marks the mode that runs and does not blink', (
        tester,
      ) async {
        await _pump(tester, size, extra: _runningPlan);
        await _openMenu(tester);
        final dot = _dot('plan');
        expect(dot, findsOneWidget);
        expect(_dot('focus'), findsNothing);
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 500));
          expect(dot, findsOneWidget, reason: 'visible at ${i * 500} ms');
          // Only fades between the dot and its own tile count: the shell and
          // its routes put fades above every widget.
          for (final w in [FadeTransition, AnimatedOpacity, Opacity]) {
            expect(
              find.descendant(
                of: _tile('plan'),
                matching: find.ancestor(of: dot, matching: find.byType(w)),
              ),
              findsNothing,
              reason: 'no $w between the dot and its tile',
            );
          }
        }
      });

      testWidgets('the arrow keys wrap at both ends', (tester) async {
        final c = await _pump(tester, size);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(c.read(simpleShowingProvider), SimpleModeScreen.calibration);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(c.read(simpleShowingProvider), SimpleModeScreen.preview);
      });

      testWidgets('with the menu open the arrow keys are left to its tiles', (
        tester,
      ) async {
        final c = await _pump(tester, size);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
        await _openMenu(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(c.read(simpleShowingProvider), SimpleModeScreen.focus);
        expect(find.byKey(const Key('companion-menu')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
        await tester.pump();
        expect(c.read(simpleShowingProvider), SimpleModeScreen.guide);
      });

      testWidgets(
        'with Settings, a device window or a list open, the digits and the arrow keys leave it and the mode alone (#2465)',
        (tester) async {
          final c = await _pump(tester, size);
          await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
          await tester.pump();
          Future<void> settings() async {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
            await tester.sendKeyEvent(LogicalKeyboardKey.comma);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          }

          Future<void> tap(String key) => tester.tap(find.byKey(Key(key)));
          // As a tap on the camera's dot.
          Future<void> camera() async {
            c.read(selectedSettingsPanelProvider.notifier).select('eq.camera');
            c.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
          }

          for (final (open, window) in [
            (settings, find.byKey(const Key('simple-menu'))),
            (() => tap('simple-bell'), find.byKey(const Key('simple-notices'))),
            (() => tap('simple-ara-mark'), find.byKey(const Key('simple-ara-sheet'))),
            (camera, find.byType(SimpleCameraWindow)),
          ]) {
            await open();
            await tester.pump(const Duration(milliseconds: 400));
            expect(window, findsOneWidget);
            for (final key in [
              LogicalKeyboardKey.digit4,
              LogicalKeyboardKey.arrowDown,
              LogicalKeyboardKey.arrowUp,
              LogicalKeyboardKey.arrowLeft,
              LogicalKeyboardKey.arrowRight,
            ]) {
              await tester.sendKeyEvent(key);
              await tester.pump(const Duration(milliseconds: 400));
              final reason = '$window, ${key.keyLabel}';
              expect(c.read(simpleShowingProvider), SimpleModeScreen.focus, reason: reason);
              expect(window, findsOneWidget, reason: reason);
            }
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pump(const Duration(milliseconds: 400));
            expect(window, findsNothing);
          }
          // Plan's own window, to add or change a target.
          await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          c.read(simpleQueueSheetProvider.notifier).open();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          expect(c.read(simpleQueueSheetProvider).adding, isTrue);
          expect(c.read(simpleShowingProvider), SimpleModeScreen.plan);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump(const Duration(milliseconds: 400));
          await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
          await tester.pump();
          expect(c.read(simpleShowingProvider), SimpleModeScreen.guide);
        },
      );

      testWidgets(
        'a digit typed into a focused text field does not switch the mode (Search)',
        (tester) async {
          final c = await _pump(tester, size);
          c.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.plan);
          await tester.pump();
          await tester.tap(find.byKey(const Key('simple-search-button')));
          await tester.pump();
          final field = find.byKey(const Key('simple-search-field'));
          await tester.tap(field);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
          await tester.enterText(field, '1');
          await tester.pump();
          expect(c.read(simpleShowingProvider), SimpleModeScreen.plan);
          expect(tester.widget<TextField>(field).controller!.text, '1');
        },
      );

      testWidgets(
        'a digit and the arrows reach a focused text field: the mode keys do not take them',
        (tester) async {
          final c = await _pump(tester, size);
          c.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.plan);
          await tester.pump();
          await tester.tap(find.byKey(const Key('simple-search-button')));
          await tester.pump();
          final field = find.byKey(const Key('simple-search-field'));
          await tester.tap(field);
          await tester.pump();
          await tester.enterText(field, 'abc');
          final controller = tester.widget<TextField>(field).controller!;
          controller.selection = const TextSelection.collapsed(offset: 3);
          await tester.pump();
          expect(
            await tester.sendKeyEvent(LogicalKeyboardKey.digit1),
            isFalse,
            reason: 'the field gets the digit',
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pump();
          expect(controller.selection.baseOffset, 2);
          expect(c.read(simpleShowingProvider), SimpleModeScreen.plan);
        },
      );

      testWidgets(
        'Emergency Stop stays in its place while the keys change the mode',
        (tester) async {
          await _pump(tester, size);
          final stop = find.byType(EmergencyStopButton).hitTestable();
          final at = tester.getRect(stop);
          for (final key in [
            LogicalKeyboardKey.digit2,
            LogicalKeyboardKey.digit5,
            LogicalKeyboardKey.digit6,
          ]) {
            await tester.sendKeyEvent(key);
            await tester.pump();
            expect(tester.getRect(stop), at, reason: key.keyLabel);
          }
        },
      );

      testWidgets(
        'Focus done, then a failed Focus run: no tick, and no "done tonight" in the label (clears on failure)',
        (tester) async {
          final c = await _pump(
            tester,
            size,
            extra: [autofocusLiveProvider.overrideWith(_FocusLive.new)],
          );
          await _openMenu(tester);
          final focus = c.read(autofocusLiveProvider.notifier) as _FocusLive;
          // A run that finished this session: done tonight, tick on.
          focus.put(
            AutofocusLive(
              run: AutofocusRun(
                state: AutofocusRunStates.complete,
                startedUtc: DateTime.now().toUtc(),
                completedUtc: DateTime.now().toUtc(),
              ),
              focusedThisSession: true,
              hydrated: true,
            ),
          );
          await tester.pump();
          expect(_tick('focus'), findsOneWidget);
          // A re-run that fails: focusedThisSession stays true (the Setup
          // checklist reads it), so the tick must come from the run too.
          focus.put(
            AutofocusLive(
              run: AutofocusRun(
                state: AutofocusRunStates.failed,
                startedUtc: DateTime.now().toUtc(),
              ),
              focusedThisSession: true,
              hydrated: true,
            ),
          );
          await tester.pump();
          expect(_tick('focus'), findsNothing);
          expect(
            tester.getSemantics(_tile('focus')).label,
            isNot(contains('done tonight')),
          );
        },
      );

      testWidgets(
        'Polar align done, then a failed routine: no tick, and no "done tonight" in the label (clears on failure)',
        (tester) async {
          final c = await _pump(
            tester,
            size,
            extra: [polarAlignLiveProvider.overrideWith(_PolarLive.new)],
          );
          await _openMenu(tester);
          final polar = c.read(polarAlignLiveProvider.notifier) as _PolarLive;
          polar.put(
            const PolarAlignLive(
              phase: PolarAlignStates.checked,
              zone: 'green',
              stage: PolarAlignStages.align,
            ),
          );
          await tester.pump();
          expect(_tick('polarAlign'), findsOneWidget);
          // The zone survives a failure, and polarAlignStepState reads a green
          // zone before the phase.
          polar.put(
            const PolarAlignLive(
              phase: PolarAlignStates.failed,
              zone: 'green',
              stage: PolarAlignStages.align,
            ),
          );
          await tester.pump();
          expect(_tick('polarAlign'), findsNothing);
          expect(
            tester.getSemantics(_tile('polarAlign')).label,
            isNot(contains('done tonight')),
          );
        },
      );

      testWidgets(
        'Focus failed, then a manual focus mark: the tick and "done tonight" are back',
        (tester) async {
          final c = await _pump(
            tester,
            size,
            extra: [autofocusLiveProvider.overrideWith(_FocusLive.new)],
          );
          await _openMenu(tester);
          final focus = c.read(autofocusLiveProvider.notifier) as _FocusLive;
          focus.put(
            AutofocusLive(
              run: AutofocusRun(
                state: AutofocusRunStates.failed,
                startedUtc: DateTime.now().toUtc(),
              ),
              focusedThisSession: true,
              hydrated: true,
            ),
          );
          await tester.pump();
          expect(_tick('focus'), findsNothing);
          focus.markFocusedManually();
          await tester.pump();
          expect(_tick('focus'), findsOneWidget);
          expect(
            tester.getSemantics(_tile('focus')).label,
            contains('Focus, done tonight'),
          );
        },
      );

      testWidgets(
        'Polar align green tonight, the daemon says failed, live idle after a relaunch: no tick',
        (tester) async {
          await _pump(
            tester,
            size,
            extra: [polarAlignApiProvider.overrideWithValue(_FailedPolarApi())],
          );
          await tester.pump();
          await _openMenu(tester);
          expect(_tick('polarAlign'), findsNothing);
          expect(
            tester.getSemantics(_tile('polarAlign')).label,
            isNot(contains('done tonight')),
          );
        },
      );
    });
  }
}
