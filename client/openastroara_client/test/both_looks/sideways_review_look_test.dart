import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/simple/simple_plan_sideways.dart'
    show SideFoot, SideLayout;
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/setup/setup_readiness.dart'
    show SetupStepState;
import 'package:openastroara/state/simple_preflight_state.dart'
    show nightFocusStateProvider;
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart'
    show clockProvider;

import 'fake_rig.dart';
import 'looks.dart';
import 'sideways_pages_rig.dart';
import 'way_in.dart';

/// Words on a phone held sideways where the place is narrow: whole, readable,
/// in view, and named for a screen reader. A small phone, a longer language and
/// larger text each take room.

const _phone = Size(844, 390);
const _small = Size(667, 375);

/// Beside the camera cutout, as a long phone has it.
const _notch = FakeViewPadding(left: 59, right: 59, bottom: 21);

Finder _key(String key) => find.byKey(Key(key));

Future<ProviderContainer> _open(
  WidgetTester tester, {
  Size size = _small,
  double text = 1,
  bool portuguese = false,
  FakeRig? rig,
  bool rigSetup = false,
  List<Object> overrides = const [],
}) async {
  final platform = tester.platformDispatcher;
  platform.textScaleFactorTestValue = text;
  addTearDown(platform.clearTextScaleFactorTestValue);
  platform.localesTestValue = [
    portuguese ? const Locale('pt', 'BR') : const Locale('en'),
  ];
  addTearDown(platform.clearLocalesTestValue);
  final shell = await showLook(
    tester,
    Look.phone,
    rig ?? FakeRig(),
    size: size,
    rigSetup: rigSetup,
    overrides: overrides,
  );
  if (size.width > 700) tester.view.padding = _notch;
  await settle(tester);
  await settle(tester);
  return shell;
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key).first);
  await tester.pump();
  await tester.tap(_key(key).hitTestable().first);
  await settle(tester);
}

/// Settings, and [device]'s own page in it.
Future<void> _settings(WidgetTester tester, String device) async {
  await tester.tap(find.byIcon(Icons.settings_outlined));
  await settle(tester);
  await _tap(tester, 'simple-menu-nav-$device');
}

/// The window of the device behind a banner button.
Future<void> _window(
  WidgetTester tester,
  ProviderContainer shell,
  String device,
) async {
  shell.read(selectedSettingsPanelProvider.notifier).select('eq.$device');
  shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
  await settle(tester);
}

/// The words under [root] that run on in the next line, or end in "…".
List<String> _broken(WidgetTester tester, [Finder? root]) {
  final found = <String>[];
  void visit(RenderObject o) {
    if (o is RenderParagraph && o.hasSize) {
      final text = o.text.toPlainText();
      if (o.didExceedMaxLines) found.add('cut: $text');
      for (final w in RegExp(r'[\p{L}\d]{2,}', unicode: true).allMatches(text)) {
        final boxes = o.getBoxesForSelection(
          TextSelection(baseOffset: w.start, extentOffset: w.end),
        );
        if (boxes.length > 1 && boxes.last.top - boxes.first.top > 6) {
          found.add('${w[0]} in "$text"');
        }
      }
    }
    o.visitChildren(visit);
  }

  for (final e in (root ?? find.byType(MaterialApp).first).evaluate()) {
    visit(e.renderObject!);
  }
  return found;
}

/// The words with [part] in them are whole.
void _whole(WidgetTester tester, String part) {
  final text = find.textContaining(part);
  expect(text, findsWidgets, reason: part);
  expect(_broken(tester, text), isEmpty);
}

const _planRunning = <String, Object?>{
  '/api/v1/sequences': {
    'items': [
      {'id': 'run', 'name': 'Horsehead', 'current_run_state': 'running'},
    ],
    'has_more': false,
  },
  '/api/v1/sequences/run/state': {
    'sequence_id': 'run',
    'run_id': 'x',
    'state': 'running',
  },
};

/// The mount may be moved: nothing guides.
Map<String, Object?> _still() {
  const path = '/api/v1/equipment/guider';
  final was = rigAnswers()[path]! as Map<String, Object?>;
  return {
    path: {
      ...was,
      'runtime': {
        ...was['runtime']! as Map<String, Object?>,
        'state': 'stopped',
      },
    },
  };
}

/// Every device in [state].
Map<String, Object?> _all(String state) => {
  for (final MapEntry(:key, :value) in rigAnswers().entries)
    if (key.startsWith('/api/v1/equipment/'))
      if (value is Map<String, Object?> && value.containsKey('state'))
        key: {...value, 'state': state},
};

class _Run extends SimpleRunNotifier {
  _Run(this.run);
  final SimpleRun run;
  @override
  SimpleRun build() {
    super.build();
    return run;
  }

  @override
  Future<void> readFromRig({bool openWaiting = true}) async {}
}

class _Imaging extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => const SequenceRunStateInfo(
    sequenceId: 'q',
    runId: 'r',
    state: SequenceRunState.running,
    framesCaptured: 143,
    estimatedRemainingSeconds: 42840,
    currentTargetName: _long,
    currentBlockName: _long,
  );
}

const _long = 'Flaming Star Nebula and Tadpoles mosaic';

/// Never under 30° over the rig: every frame of it fits.
const _up = PlanetariumSelection(
  name: 'Polaris Flare',
  kind: 'Nebula',
  raHours: 2.5,
  decDeg: 89,
  raJ2000Hours: 2.5,
  decJ2000Deg: 89,
  altDeg: 41,
  maxAltDeg: 42,
);

/// Never 30° up over the rig: no frame of it fits.
const _tooLow = PlanetariumSelection(
  name: 'Omega Centauri',
  kind: 'Cluster',
  raHours: 13.4,
  decDeg: -47,
  raJ2000Hours: 13.4,
  decJ2000Deg: -47,
  altDeg: -20,
  maxAltDeg: 2,
  designations: ['NGC 5139'],
);

/// Plan over a run on a target with a long name.
Future<ProviderContainer> _openRun(
  WidgetTester tester, {
  Size size = _small,
  double text = 1,
  bool portuguese = false,
  List<FilterPlanStep> steps = const [
    FilterPlanStep(filterName: 'Red', exposureSeconds: 300, frameCount: 960),
  ],
}) async {
  final run = SimpleRun(
    sequenceId: 'q',
    started: true,
    targets: [
      SimpleTarget(
        name: _long,
        tag: 'IC 405',
        raDeg: 80,
        decDeg: 34,
        steps: steps,
      ),
    ],
  );
  final shell = await _open(
    tester,
    size: size,
    text: text,
    portuguese: portuguese,
    overrides: [
      simpleRunProvider.overrideWith(() => _Run(run)),
      sequenceRunStateProvider.overrideWith(_Imaging.new),
    ],
  );
  await tapInPhoneMenu(tester, 'companion-section-plan');
  if (_key('phone-sheet').evaluate().isEmpty) {
    await _tap(tester, 'simple-settings');
  }
  return shell;
}

void main() {
  setUpAll(prepareLooks);

  for (final (size, text, portuguese) in [
    (_small, 1.0, false),
    (_small, 1.0, true),
    (_phone, 1.0, false),
    (_phone, 1.3, false),
  ]) {
    final how =
        '${size.width.toInt()}x${size.height.toInt()}, text $text'
        '${portuguese ? ', Portuguese' : ''}';
    testWidgets('sideways the device pages in Settings have the width for their words ($how)', (
      tester,
    ) async {
      for (final (page, window) in [
        ('Focuser', 'focuser'),
        ('Mount', 'mount'),
        ('Rotator', 'rotator'),
        ('Dome', 'dome'),
      ]) {
        final shell = await _open(
          tester,
          size: size,
          text: text,
          portuguese: portuguese,
        );
        await _settings(tester, page);
        expect(tester.takeException(), isNull, reason: page);
        expect(_broken(tester, _key('simple-device-$window')), isEmpty);
        await closeLook(tester, shell);
      }
    });
  }

  for (final (name, device, button, question, confirm, size, portuguese) in [
    ('Park', 'mount', 'simple-mount-park-switch', 'Estacionar a montagem', 'Estacionar mesmo assim', _phone, true),
    ('Home', 'mount', 'simple-mount-pad-home', 'Enviar a montagem', 'Ir mesmo assim', _phone, true),
    ('the light', 'flat', 'simple-flat-light-switch', 'Alterar o painel', 'Trocar mesmo assim', _phone, true),
    ('the dome', 'dome', 'simple-dome-home', 'Change the dome', 'Change anyway', const Size(956, 440), false),
  ]) {
    testWidgets('sideways the question before $name under a plan reads in whole words over its buttons', (
      tester,
    ) async {
      final shell = await _open(
        tester,
        size: size,
        text: 1.3,
        portuguese: portuguese,
        rig: FakeRig({..._still(), ..._planRunning}),
      );
      await _window(tester, shell, device);
      await _tap(tester, button);
      expect(tester.takeException(), isNull);
      _whole(tester, question);
      final asked = tester.getRect(find.textContaining(question));
      expect(asked.width, greaterThan(150));
      expect(
        tester.getRect(find.text(confirm)).top,
        greaterThanOrEqualTo(asked.bottom),
      );
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways a question far above the button that asks it scrolls into view', (
    tester,
  ) async {
    final shell = await _open(tester, rig: FakeRig({..._still(), ..._planRunning}));
    await _settings(tester, 'Dome');
    await _tap(tester, 'simple-dome-home');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Change the dome').hitTestable(), findsOneWidget);
    expect(find.text('Change anyway').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  for (final (size, text, portuguese) in [
    (_phone, 1.0, false),
    (_small, 1.0, true),
    (_phone, 1.3, true),
    (_phone, 2.0, true),
  ]) {
    final how =
        '${size.width.toInt()}, text $text${portuguese ? ', Portuguese' : ''}';
    testWidgets('sideways Plan says how many frames fit, never on the picture ($how)', (
      tester,
    ) async {
      final shell = await _open(
        tester,
        size: size,
        text: text,
        portuguese: portuguese,
        // In the evening: before sunrise no night is left to fit frames in.
        overrides: [
          clockProvider.overrideWithValue(() => DateTime.utc(2026, 1, 10, 1)),
        ],
      );
      shell
          .read(planetariumSelectionProvider.notifier)
          .set(_tooLow);
      await tapInPhoneMenu(tester, 'companion-section-plan');
      expect(tester.takeException(), isNull);
      final card = _key('simple-run-target-card');
      expect(_broken(tester, card), isEmpty);
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining(
            portuguese ? 'Abaixo do' : 'Below your horizon',
          ),
        ),
        findsOneWidget,
      );
      final fits = _key('simple-run-frames-fit');
      expect(fits, findsOneWidget);
      expect(find.descendant(of: card, matching: fits), findsNothing);
      expect(_broken(tester, fits), isEmpty);
      // Large text has no room for it beside the buttons: among the rows.
      expect(
        find.descendant(of: find.byType(SideFoot), matching: fits),
        text == 1 ? findsOneWidget : findsNothing,
      );
      await closeLook(tester, shell);
    });
  }

  // The least room beside the buttons: long words, and in Preflight three
  // buttons.
  for (final (section, text, portuguese, words) in [
    ('plan', 1.0, true, 'Cabem 0 de 60 quadros esta noite'),
    ('plan', 1.15, true, 'Cabem 0 de 60'),
    ('preflight', 1.0, true, 'Cabem 0 de 60'),
    ('preflight', 1.0, false, '0 of 60 frames fit tonight'),
  ]) {
    final how = '$section, text $text${portuguese ? ', Portuguese' : ''}';
    testWidgets('sideways on a small phone the warning that frames do not fit moves no row out of view ($how)', (
      tester,
    ) async {
      final heights = <double>[];
      for (final target in [_up, _tooLow]) {
        final shell = await _open(
          tester,
          text: text,
          portuguese: portuguese,
          overrides: [
            // In the afternoon: the plan waits for dark.
            clockProvider.overrideWithValue(
              () => DateTime.utc(2026, 1, 10, 19),
            ),
            nightFocusStateProvider.overrideWithValue(SetupStepState.done),
          ],
        );
        shell.read(planetariumSelectionProvider.notifier).set(target);
        await tapInPhoneMenu(tester, 'companion-section-$section');
        await settle(tester);
        final fits = _key('simple-run-frames-fit');
        expect(fits, target == _tooLow ? findsOneWidget : findsNothing);
        if (target == _tooLow) expect(_broken(tester, fits), isEmpty);
        // Fewer words where the buttons leave little room, not smaller ones.
        if (target == _tooLow) expect(find.text(words), findsOneWidget);
        final rows = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byType(SideLayout),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        heights.add(rows.position.maxScrollExtent);
        await closeLook(tester, shell);
      }
      expect(heights.last, lessThanOrEqualTo(heights.first));
    });
  }

  testWidgets('sideways the running plan keeps a long name and its frames on the picture at large text', (
    tester,
  ) async {
    final shell = await _openRun(tester, size: _phone, text: 2);
    expect(tester.takeException(), isNull);
    final frames = _key('simple-run-progress');
    final line = tester.getRect(find.textContaining('to go'));
    expect(tester.getRect(frames).bottom, lessThanOrEqualTo(line.top));
    expect(_broken(tester, frames), isEmpty);
    await closeLook(tester, shell);
  });

  testWidgets("sideways Tonight's Best keeps its title whole and leaves the sort line out for it", (
    tester,
  ) async {
    var shell = await _open(tester, portuguese: true, overrides: [bestTonight]);
    await tapInPhoneMenu(tester, 'companion-section-best');
    _whole(tester, 'Melhores da Noite');
    expect(find.textContaining('Ordem: '), findsNothing);
    _whole(tester, 'Fotografar');
    await closeLook(tester, shell);
    // With the room for both it is there.
    shell = await _open(tester, size: _phone, overrides: [bestTonight]);
    await tapInPhoneMenu(tester, 'companion-section-best');
    _whole(tester, "Tonight's Best");
    expect(find.textContaining('Sort: ').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets("sideways Tonight's Best filter keeps its words whole in Portuguese", (
    tester,
  ) async {
    final shell = await _open(tester, portuguese: true, overrides: [bestTonight]);
    await tapInPhoneMenu(tester, 'companion-section-best');
    await _tap(tester, 'best-filter');
    for (final words in ['Acima de', 'Todos os campos', 'Cabe no meu campo']) {
      _whole(tester, words);
    }
    await closeLook(tester, shell);
  });

  for (final (button, words) in [
    ('simple-bell', ['Notificações']),
    ('simple-gear-button', ['Rotacionador', 'Interruptores']),
    ('simple-guide-bar', ['Correções']),
  ]) {
    testWidgets('sideways what $button opens has whole words in Portuguese on a small phone', (
      tester,
    ) async {
      final shell = await _open(
        tester,
        portuguese: true,
        rig: FakeRig({
          '/api/v1/notifications': {
            'items': [
              {
                'id': 'n',
                'posted_utc': DateTime.now().toUtc().toIso8601String(),
                'severity': 'info',
                'category': 'equipment',
                'title': 'Autofocus done',
                'message': 'Star size 2.10',
                'read': false,
                'dismissed': false,
              },
            ],
            'has_more': false,
          },
        }),
      );
      await _tap(tester, button);
      for (final w in words) {
        _whole(tester, w);
      }
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways the Focuser window has whole words in Portuguese on a small phone', (
    tester,
  ) async {
    final shell = await _open(tester, portuguese: true);
    await _window(tester, shell, 'focuser');
    _whole(tester, 'Temperatura');
    await closeLook(tester, shell);
  });

  testWidgets('sideways Plan has a whole target name and whole settings on a small phone', (
    tester,
  ) async {
    final shell = await _open(tester, portuguese: true);
    shell
        .read(planetariumSelectionProvider.notifier)
        .set(
          const PlanetariumSelection(
            name: _long,
            kind: 'Nebula',
            raHours: 5.6,
            decDeg: 34,
            raJ2000Hours: 5.588,
            decJ2000Deg: 34,
            altDeg: 37,
            maxAltDeg: 84,
            designations: ['IC 405'],
          ),
        );
    await tapInPhoneMenu(tester, 'companion-section-plan');
    _whole(tester, 'Segundos');
    // Smaller letters, not fewer.
    expect(_broken(tester, _key('simple-run-target-card')), isEmpty);
    await closeLook(tester, shell);
  });

  testWidgets('sideways Focus in Preflight has a whole exposure name on a small phone', (
    tester,
  ) async {
    final shell = await _open(tester, portuguese: true);
    await tapInPhoneMenu(tester, 'companion-section-preflight');
    await _tap(tester, 'preflight-skip');
    _whole(tester, 'Exposição');
    await closeLook(tester, shell);
  });

  testWidgets('sideways Stop plan asks with both answers whole and in view', (
    tester,
  ) async {
    final shell = await _openRun(tester, portuguese: true);
    await _tap(tester, 'simple-run-stop');
    await tester.pump(const Duration(milliseconds: 300));
    _whole(tester, 'Continuar fotografando');
    expect(_key('simple-run-stop-keep').hitTestable(), findsOneWidget);
    expect(_key('simple-run-stop-confirm').hitTestable(), findsOneWidget);
    final sheet = tester.getRect(_key('phone-sheet'));
    final add = tester.getRect(_key('simple-run-add'));
    for (final k in ['simple-run-stop-keep', 'simple-run-stop-confirm']) {
      final r = tester.getRect(_key(k));
      expect(r.top, greaterThan(sheet.top));
      expect(r.bottom, lessThanOrEqualTo(add.top), reason: k);
    }
    await closeLook(tester, shell);
  });

  testWidgets('sideways Not now in Rig setup is as wide as its words', (
    tester,
  ) async {
    final shell = await _open(
      tester,
      size: _phone,
      text: 1.3,
      portuguese: true,
      rigSetup: true,
      rig: FakeRig({
        '/api/v1/equipment/guider/live/calibration': {
          'connected': true,
          'run_state': 'idle',
          'verdict': 'redo',
        },
      }),
    );
    final words = find.descendant(
      of: _key('simple-rig-setup-not-now'),
      matching: find.byType(RichText),
    );
    expect(tester.getSize(words).height, lessThan(30));
    await closeLook(tester, shell);
  });

  testWidgets('sideways Monitor says Disconnected in whole words on a small phone', (
    tester,
  ) async {
    final shell = await _open(tester, rig: FakeRig(_all('error')));
    await tapInPhoneMenu(tester, 'companion-section-monitor');
    _whole(tester, 'Disconnected');
    await closeLook(tester, shell);
  });

  testWidgets('sideways Guiding tonight is one button with a name for a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final shell = await _open(tester, size: _phone, rig: fullNightRig());
    await tapInPhoneMenu(tester, 'companion-section-stats');
    await tester.ensureVisible(_key('stats-guiding-open'));
    await tester.pump();
    SemanticsNode button() => tester.getSemantics(_key('stats-guiding-open'));
    // With what is merged into it.
    String name() => button().getSemanticsData().label;
    expect(name(), contains('Guiding tonight'));
    expect(name(), contains('frames'));
    expect(
      button(),
      isSemantics(
        isButton: true,
        hasTapAction: true,
        hasExpandedState: true,
        isExpanded: false,
      ),
    );
    await _tap(tester, 'stats-guiding-open');
    expect(button(), isSemantics(hasExpandedState: true, isExpanded: true));
    await closeLook(tester, shell);
    semantics.dispose();
  });

  Map<String, Object?> moving(String device) {
    final path = '/api/v1/equipment/$device';
    final was = rigAnswers()[path]! as Map<String, Object?>;
    return {
      ..._still(),
      path: {
        ...was,
        'runtime': {
          ...was['runtime']! as Map<String, Object?>,
          'state': 'slewing',
        },
      },
    };
  }

  for (final size in const [_phone, Size(800, 360), _small]) {
    for (final (page, device, starts, stop) in const [
      ('Dome', 'dome', 'simple-dome-home', 'simple-dome-stop-below'),
      ('Mount', 'telescope', 'simple-window-row-Position', 'simple-mount-stop-below'),
    ]) {
      testWidgets('sideways the $page page in Settings has Stop beside what moves it '
          '(${size.width.toInt()}x${size.height.toInt()})', (tester) async {
        final rig = FakeRig(moving(device));
        final shell = await _open(tester, size: size, rig: rig);
        await _settings(tester, page);
        await tester.ensureVisible(_key(starts));
        await settle(tester);
        final button = find.descendant(
          of: _key(stop),
          matching: find.text('Stop'),
        );
        expect(button.hitTestable(), findsOneWidget);
        rig.told.clear();
        await tester.tap(button);
        await settle(tester);
        expect(rig.told.join(' '), contains(device));
        await closeLook(tester, shell);
        final still = await _open(tester, size: size, rig: FakeRig(_still()));
        await _settings(tester, page);
        expect(button, findsNothing, reason: 'only while it moves');
        await closeLook(tester, still);
      });
    }
  }

  testWidgets('sideways the Focuser page stays readable in Portuguese at large text on a small phone', (
    tester,
  ) async {
    final shell = await _open(tester, text: 1.3, portuguese: true);
    await _settings(tester, 'Focuser');
    for (final words in ['Temperatura', 'Posição']) {
      expect(
        tester.getRect(find.text(words).first).height,
        greaterThan(12),
        reason: words,
      );
    }
    await closeLook(tester, shell);
  });

  for (final portuguese in [false, true]) {
    testWidgets('sideways the running plan has room for its filters on a small phone at large text'
        '${portuguese ? ', Portuguese' : ''}', (tester) async {
      final shell = await _openRun(
        tester,
        text: 1.3,
        portuguese: portuguese,
        steps: const [
          FilterPlanStep(filterName: 'Luminance', exposureSeconds: 300, frameCount: 960),
          FilterPlanStep(filterName: 'Red', exposureSeconds: 300, frameCount: 960),
        ],
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining(' / 960'), findsAtLeastNWidgets(2));
      _whole(tester, 'Luminance');
      await closeLook(tester, shell);
    });
  }

  testWidgets("sideways Tonight's Best title is whole in Portuguese at large text on a small phone", (
    tester,
  ) async {
    final shell = await _open(tester, text: 1.3, portuguese: true);
    await tapInPhoneMenu(tester, 'companion-section-best');
    _whole(tester, 'Melhores da');
    await closeLook(tester, shell);
  });

  testWidgets('sideways Plan has the word for frames whole on a small phone', (
    tester,
  ) async {
    for (final portuguese in [false, true]) {
      final shell = await _open(tester, text: 1.3, portuguese: portuguese);
      await tapInPhoneMenu(tester, 'companion-section-plan');
      _whole(tester, portuguese ? 'Quadros' : 'Frames');
      await closeLook(tester, shell);
    }
  });
}
