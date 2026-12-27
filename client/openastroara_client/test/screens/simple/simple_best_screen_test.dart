import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/stats/stats_target.dart';
import 'package:openastroara/screens/simple/phone_page.dart';
import 'package:openastroara/screens/simple/phone_sheet.dart';
import 'package:openastroara/screens/simple/simple_best_screen.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart' show SimplePage;
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/state/sky_atlas/tonights_best_list_state.dart';
import 'package:openastroara/state/stats/stats_targets_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/theme/ara_metrics.dart';
import '../../support/real_fonts.dart';
import '../../support/settings_values.dart';

final _now = DateTime.utc(2026, 11, 17, 22);

TonightSkyObject _o(
  String id, {
  double score = 50,
  double alt = 40,
  double maxAlt = 70,
  String type = 'G',
  String? name,
  TonightFraming framing = TonightFraming.good,
  DateTime? transit,
  double? moonSep,
  DateTime? start,
  DateTime? end,
  bool noWindow = false,
}) => TonightSkyObject(
  id: id,
  name: name ?? id,
  type: type,
  magnitude: 9,
  raDeg: 10,
  decDeg: 20,
  altitudeDeg: alt,
  maxAltitudeDeg: maxAlt,
  score: score,
  transitUtc: transit,
  windowStartUtc: noWindow
      ? null
      : start ?? _now.subtract(const Duration(hours: 1)),
  windowEndUtc: noWindow ? null : end ?? _now.add(const Duration(hours: 4)),
  framing: framing,
  moonSeparationDeg: moonSep,
  moonUpFraction: moonSep == null ? null : 0.5,
  moonIlluminationPct: moonSep == null ? null : 80,
);

class _Site extends SiteSettingsNotifier {
  _Site(this.set);
  final bool set;
  @override
  LoadedSection<SiteSettings> build() => LoadedSection(
    value: set
        ? const TestSiteSettings(latitudeDeg: -33.856784, longitudeDeg: 151.215297)
        : const TestSiteSettings(),
    source: SectionSource.rig,
  );
}

class _Stats extends StatsTargetsNotifier {
  _Stats(this._v);
  final List<String> _v;
  @override
  Future<List<StatsTarget>?> build() async => [
    for (final n in _v) StatsTarget(targetName: n),
  ];
}

class _Run extends SequenceRunStateNotifier {
  _Run(this._v);
  final SequenceRunState _v;
  @override
  Future<SequenceRunStateInfo?> build() async =>
      SequenceRunStateInfo(state: _v);
}

/// create() adds the selected Target as a block, as the rig would.
class _FakeRun extends SimpleRunNotifier {
  @override
  Future<bool> create({bool first = false, DateTime? startsAt}) async {
    final sel = ref.read(planetariumSelectionProvider)!;
    state = state.copyWith(
      targets: [
        ...state.targets,
        SimpleTarget(name: sel.name),
      ],
    );
    return true;
  }
}

/// create() waits for [answer], then the rig refuses the add.
class _RefusedRun extends SimpleRunNotifier {
  _RefusedRun(this.answer);
  final Completer<void> answer;
  @override
  Future<bool> create({bool first = false, DateTime? startsAt}) async {
    await answer.future;
    state = state.copyWith(error: 'The plan is ending.');
    return false;
  }
}

class _World {
  _World(this.container, this.images);
  final ProviderContainer container;
  final List<String> images;
}

Future<_World> _pump(
  WidgetTester tester,
  List<TonightSkyObject> ranked, {
  Size size = const Size(390, 1600),
  double text = 1,
  bool siteSet = true,
  bool linkUp = true,
  SequenceRunState run = SequenceRunState.idle,
  List<String> queued = const [],
  List<String> collected = const [],
  List<int>? builds,
  DateTime Function()? clock,
  SimpleRunNotifier Function() simpleRun = _FakeRun.new,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final images = <String>[];
  final container = ProviderContainer(
    overrides: [
      siteSettingsProvider.overrideWith(() => _Site(siteSet)),
      // Nine in the morning at the site: Show starts on the whole night.
      clockProvider.overrideWithValue(clock ?? () => _now),
      // A live Stream.periodic would outlive the test; the list follows this
      // provider, so a tick is simulated by invalidating the ranking.
      skyClockProvider.overrideWith((ref) => const Stream<int>.empty()),
      tonightsBestProvider.overrideWith((ref) async {
        builds?.add(builds.length);
        return ranked;
      }),
      statsTargetsProvider.overrideWith(() => _Stats(collected)),
      serverLinkUpProvider.overrideWithValue(linkUp),
      sequenceRunStateProvider.overrideWith(() => _Run(run)),
      simpleRunProvider.overrideWith(simpleRun),
      tonightsBestPrefsServiceProvider.overrideWithValue(
        TonightsBestPrefsService(
          supportDir: () async => throw StateError('no disk'),
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.read(simpleRunProvider.notifier).state = SimpleRun(
    targets: [for (final n in queued) SimpleTarget(name: n)],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PhonePageFrame(
          page: SimplePage.best,
          child: TonightsBestScreen(
            onImage: (o) => images.add(o.id),
            onBack: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return _World(container, images);
}

Future<void> _tap(WidgetTester tester, String key) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// A way to sort, from the sheet that closes on a pick.
Future<void> _sort(WidgetTester tester, String by) async {
  await _tap(tester, 'best-sort');
  await _tap(tester, 'best-sort-$by');
}

List<String> _order(WidgetTester tester) {
  final ids = <String>[];
  for (final e
      in find
          .byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith('best-row-'),
          )
          .evaluate()) {
    ids.add((e.widget.key! as ValueKey<String>).value.substring(9));
  }
  return ids;
}

void main() {
  // A phone's width: the test font's squares would not fit.
  setUpAll(loadRealFonts);

  final a = _o(
    'A',
    score: 80,
    alt: 20,
    transit: _now.add(const Duration(hours: 3)),
  );
  final c = _o(
    'C',
    score: 70,
    alt: 60,
    transit: _now.add(const Duration(hours: 2)),
  );
  final b = _o(
    'B',
    score: 90,
    alt: 60,
    transit: _now.add(const Duration(hours: 1)),
  );

  testWidgets("a Target's card shows it on the sky; Image this plans it", (
    tester,
  ) async {
    final w = await _pump(tester, [a, c, b]);
    await _tap(tester, 'best-row-A');
    expect(find.byKey(const Key('best-card-A')), findsOneWidget);
    expect(w.container.read(planetariumSelectionProvider), isNull);
    await _tap(tester, 'best-sky-A');
    expect(w.container.read(planetariumSelectionProvider)?.name, 'A');
    expect(w.images, isEmpty, reason: 'only Image this plans');
    await _tap(tester, 'phone-sheet-close');
    await _tap(tester, 'best-row-C');
    await _tap(tester, 'best-image-C');
    expect(w.container.read(planetariumSelectionProvider)?.name, 'C');
    expect(w.images, ['C']);
    expect(
      w.container.read(simpleRunProvider).targets,
      isEmpty,
      reason: 'no plan running: nothing queued',
    );
  });

  testWidgets('No rig: Image this stays Image this and opens the plan sheet', (
    tester,
  ) async {
    final w = await _pump(tester, [a], linkUp: false);
    expect(find.byKey(const Key('best-offline')), findsOneWidget);
    expect(find.text('Rig not connected'), findsOneWidget);
    await _tap(tester, 'best-row-A');
    expect(
      find.descendant(
        of: find.byKey(const Key('best-image-A')),
        matching: find.text('Image this'),
      ),
      findsOneWidget,
    );
    await _tap(tester, 'best-image-A');
    expect(w.images, ['A']);
    expect(
      find.byKey(const Key('best-list')),
      findsOneWidget,
      reason: 'the list shows in full',
    );
  });

  testWidgets('the offline note, Up now / All night and the rows sit s12 apart', (
    tester,
  ) async {
    await _pump(tester, [a], linkUp: false);
    Rect card(String key) => tester.getRect(
      find
          .ancestor(of: find.byKey(Key(key)), matching: find.byType(PhoneGroup))
          .first,
    );
    final note = tester.getRect(find.byKey(const Key('best-offline')));
    final show = card('best-show-up');
    expect(show.top - note.bottom, AraSpace.s12);
    expect(card('best-row-A').top - show.bottom, AraSpace.s12);
  });

  testWidgets('Why? says why a Target is suggested, the advice and the hours', (
    tester,
  ) async {
    final o = TonightSkyObject(
      id: 'M42',
      name: 'Orion Nebula',
      type: 'HII',
      magnitude: 4,
      raDeg: 83.8,
      decDeg: -5.4,
      altitudeDeg: 40,
      maxAltitudeDeg: 60,
      windowStartUtc: _now.subtract(const Duration(hours: 1)),
      windowEndUtc: _now.add(const Duration(hours: 4)),
      scoreReasons: const ['fills the frame (+35)'],
      adviceReason: 'Narrowband sees less sky glow.',
      integrationBudget: 'core ~2 h',
      optimalSubS: 600,
    );
    const lines = [
      '• fills the frame (+35)',
      'Narrowband sees less sky glow.',
      'Hours needed: core ~2 h',
      'Optimal sub ≈ 10 min',
    ];
    // Sideways, where the picked Target stands beside the list.
    await _pump(tester, [o, a], size: const Size(1280, 800));
    expect(find.text(lines.first), findsNothing);
    await _tap(tester, 'best-why-M42');
    for (final line in lines) {
      expect(find.text(line), findsOneWidget);
    }
    await _tap(tester, 'best-why-M42');
    expect(find.text(lines.first), findsNothing);
    await _tap(tester, 'best-row-A');
    expect(find.byKey(const Key('best-card-A')), findsOneWidget);
    expect(
      find.byKey(const Key('best-why-A')),
      findsNothing,
      reason: 'nothing to say',
    );
    // Upright the Target's card says it at once.
    await _pump(tester, [o, a]);
    await _tap(tester, 'best-row-M42');
    expect(find.text('Why it is on the list'), findsOneWidget);
    for (final line in lines) {
      expect(find.text(line), findsOneWidget);
    }
    await _tap(tester, 'phone-sheet-close');
    await _tap(tester, 'best-row-A');
    expect(find.byKey(const Key('best-card-A')), findsOneWidget);
    expect(find.text('Why it is on the list'), findsNothing);
  });

  testWidgets('after dark with nothing up yet, the page says when the next one opens', (
    tester,
  ) async {
    // 22:30 in Sydney; the only Target's window opens two hours later.
    final night = DateTime.utc(2026, 11, 17, 11, 30);
    await _pump(
      tester,
      [
        _o(
          'LATE',
          start: night.add(const Duration(hours: 2)),
          end: night.add(const Duration(hours: 5)),
        ),
      ],
      clock: () => night,
    );
    expect(find.byKey(const Key('best-empty-up')), findsOneWidget);
    expect(find.textContaining('The next one opens at'), findsOneWidget);
    await _tap(tester, 'best-show-all-night');
    expect(_order(tester), ['LATE']);
  });

  testWidgets('a Target below the horizon now says so in the altitude line', (
    tester,
  ) async {
    await _pump(tester, [_o('LOW', alt: -8), _o('HIGH', alt: 33)]);
    expect(
      find.descendant(
        of: find.byKey(const Key('best-altitude-LOW')),
        matching: find.text('Now: below the horizon'),
      ),
      findsNothing,
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('best-altitude-LOW'))).data,
      'Now: below the horizon',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('best-altitude-HIGH'))).data,
      '33° up',
    );
    expect(
      find.byKey(const Key('best-row-LOW')),
      findsOneWidget,
      reason: 'kept in All night',
    );
  });

  testWidgets('a Target still to rise says from when, one that has set does not', (
    tester,
  ) async {
    await _pump(tester, [
      _o(
        'LATE',
        alt: -8,
        start: DateTime(2026, 11, 18, 23, 30),
        end: DateTime(2026, 11, 19, 3),
      ),
      _o(
        'GONE',
        alt: -8,
        start: _now.subtract(const Duration(hours: 5)),
        end: _now.subtract(const Duration(hours: 1)),
      ),
    ]);
    String said(String id) =>
        tester.widget<Text>(find.byKey(Key('best-altitude-$id'))).data!;
    expect(said('LATE'), 'from 23:30');
    expect(said('GONE'), 'Now: below the horizon');
    expect(
      tester.getSize(find.byKey(const Key('best-altitude-GONE'))).width,
      lessThanOrEqualTo(110),
      reason: 'over two lines: the name keeps its room',
    );
  });

  testWidgets('the Sort sheet reorders and Refresh ranks again', (
    tester,
  ) async {
    final builds = <int>[];
    await _pump(tester, [a, c, b], builds: builds);
    expect(_order(tester), ['A', 'C', 'B']);
    await _sort(tester, 'altitude');
    expect(_order(tester), ['C', 'B', 'A']);
    await _sort(tester, 'transit');
    expect(_order(tester), ['B', 'C', 'A']);
    await _sort(tester, 'score');
    expect(_order(tester), ['A', 'C', 'B']);
    final before = builds.length;
    await _tap(tester, 'best-refresh');
    expect(builds.length, before + 1);
  });

  testWidgets('a filter that hides every Target offers Clear filters', (
    tester,
  ) async {
    final w = await _pump(tester, [a, b]);
    await _tap(tester, 'best-filter');
    await _tap(tester, 'best-type-cluster');
    expect(find.byKey(const Key('best-empty-match')), findsOneWidget);
    expect(find.text('No Targets match'), findsOneWidget);
    // The controls stay so the filter can be changed.
    expect(find.byKey(const Key('best-type-cluster')), findsOneWidget);
    await _tap(tester, 'best-filter-done');
    expect(find.byKey(const Key('best-filter')), findsOneWidget);
    await _tap(tester, 'best-clear-filters');
    expect(find.byKey(const Key('best-list')), findsOneWidget);
    expect(w.container.read(tonightsBestChoicesProvider).filtered, isFalse);
  });

  testWidgets(
    'Fits my field is a pair of segments, disabled with a reason when no framing is known',
    (tester) async {
      final w = await _pump(tester, [
        _o('A', framing: TonightFraming.unknown),
        _o('B', framing: TonightFraming.unknown),
      ]);
      await _tap(tester, 'best-filter');
      expect(find.byType(Switch), findsNothing);
      expect(find.byKey(const Key('best-fits-on')), findsOneWidget);
      expect(find.byKey(const Key('best-fits-off')), findsOneWidget);
      expect(find.byKey(const Key('best-field-unknown')), findsOneWidget);
      expect(
        find.text(
          'Field not known. Set your camera and telescope in Settings.',
        ),
        findsOneWidget,
      );
      // Disabled as a widget (N12), not only by what a tap does.
      final sem = tester.getSemantics(find.byKey(const Key('best-fits-on')));
      expect(
        sem.getSemanticsData().flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      final ink = tester.widget<InkWell>(
        find.descendant(
          of: find.byKey(const Key('best-fits-on')),
          matching: find.byType(InkWell),
        ),
      );
      expect(ink.onTap, isNull);
      await tester.tap(
        find.byKey(const Key('best-fits-on')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(w.container.read(tonightsBestChoicesProvider).fitsField, isFalse);
      expect(_order(tester), ['A', 'B']);
      expect(find.byKey(const Key('best-empty-match')), findsNothing);
    },
  );

  testWidgets('Peak altitude and Fits my field narrow the list, Clear resets', (
    tester,
  ) async {
    final w = await _pump(tester, [
      _o('OK', maxAlt: 80),
      _o('LOW', maxAlt: 40),
      _o('BIG', maxAlt: 80, framing: TonightFraming.tooBig),
    ]);
    await _tap(tester, 'best-filter');
    expect(find.byKey(const Key('best-field-unknown')), findsNothing);
    await _tap(tester, 'best-peak-60');
    expect(_order(tester), ['OK', 'BIG']);
    await _tap(tester, 'best-fits-on');
    expect(_order(tester), ['OK']);
    await _tap(tester, 'best-type-nebula');
    expect(find.byKey(const Key('best-empty-match')), findsOneWidget);
    await _tap(tester, 'best-filter-done');
    await _tap(tester, 'best-clear-filters');
    final got = w.container.read(tonightsBestChoicesProvider);
    expect(got.minPeakAltDeg, 0);
    expect(got.fitsField, isFalse);
    expect(got.types, isEmpty);
    expect(_order(tester), ['OK', 'LOW', 'BIG']);
  });

  testWidgets(
    'Imaging hours: the pickers set the range, Any time and Clear reset it',
    (tester) async {
      // Local hours, so the case holds in any time zone.
      DateTime local(int day, int h) => DateTime(2026, 11, day, h).toUtc();
      final w = await _pump(tester, [
        _o('EVE', start: local(17, 20), end: local(17, 23)),
        _o('LATE', start: local(18, 3), end: local(18, 5)),
        _o('NONE', noWindow: true),
      ]);
      expect(_order(tester), ['EVE', 'LATE', 'NONE']);
      await _tap(tester, 'best-filter');
      // Defaults of the pickers: 21:00 to 01:00.
      await _tap(tester, 'best-window-pick');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final got = w.container.read(tonightsBestChoicesProvider);
      expect((got.windowFromMin, got.windowToMin), (21 * 60, 60));
      expect(find.text('21:00-01:00'), findsOneWidget);
      expect(_order(tester), ['EVE']);
      await _tap(tester, 'best-window-any');
      expect(
        w.container.read(tonightsBestChoicesProvider).windowFromMin,
        isNull,
      );
      expect(_order(tester), ['EVE', 'LATE', 'NONE']);
      w.container.read(tonightsBestChoicesProvider.notifier).setWindow(0, 60);
      await tester.pump();
      expect(_order(tester), isEmpty);
      await _tap(tester, 'best-filter-done');
      await _tap(tester, 'best-clear-filters');
      expect(w.container.read(tonightsBestChoicesProvider).windowToMin, isNull);
      expect(_order(tester), ['EVE', 'LATE', 'NONE']);
    },
  );

  testWidgets(
    'with a plan running a Target can only join the Queue: the pill, then In Queue disabled',
    (tester) async {
      final w = await _pump(tester, [a, b], run: SequenceRunState.running);
      await _tap(tester, 'best-row-A');
      expect(find.byKey(const Key('best-image-A')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('best-queue-A')),
          matching: find.text('Add to Queue'),
        ),
        findsOneWidget,
      );
      await _tap(tester, 'best-queue-A');
      expect(w.container.read(simpleRunProvider).targets.map((t) => t.name), [
        'A',
      ]);
      expect(
        w.images,
        isEmpty,
        reason: 'a running plan is added to, not replanned',
      );
      final pill = w.container.read(simpleMessagesProvider).single;
      expect(pill.title, 'A added to the Queue');
      expect(pill.kind, SimpleMessageKind.result);
      final marker = find.descendant(
        of: find.byKey(const Key('best-row-A')),
        matching: find.text('In Queue'),
      );
      expect(marker, findsOneWidget);
      await _tap(tester, 'best-row-A');
      final button = tester.widget<FilledButton>(
        find.byKey(const Key('best-queue-A')),
      );
      expect(button.onPressed, isNull);
      expect(
        find.descendant(
          of: find.byKey(const Key('best-queue-A')),
          matching: find.text('In Queue'),
        ),
        findsOneWidget,
      );
      // Dismiss the pill timer.
      w.container.read(simpleMessagesProvider.notifier).dismiss(pill.id);
    },
  );

  testWidgets('a refused add still says why after Back closes the page', (
    tester,
  ) async {
    final answer = Completer<void>();
    final w = await _pump(
      tester,
      [a],
      run: SequenceRunState.running,
      simpleRun: () => _RefusedRun(answer),
    );
    await _tap(tester, 'best-row-A');
    await tester.tap(find.byKey(const Key('best-queue-A')));
    await tester.pump();
    // Back before the rig answers: the page leaves, the providers stay.
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: w.container,
        child: const SizedBox(),
      ),
    );
    answer.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final pill = w.container.read(simpleMessagesProvider).single;
    expect(pill.kind, SimpleMessageKind.error);
    expect(pill.title, 'The plan is ending.');
  });

  testWidgets('a queued Target still opens the plan sheet when no plan runs', (
    tester,
  ) async {
    final w = await _pump(tester, [a], queued: ['A']);
    await _tap(tester, 'best-row-A');
    final button = tester.widget<FilledButton>(
      find.byKey(const Key('best-image-A')),
    );
    expect(button.onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('best-image-A')));
    await tester.pump();
    expect(w.images, ['A']);
  });

  testWidgets(
    'empty state: no site says Set your site and hides the controls',
    (tester) async {
      await _pump(tester, [a], siteSet: false);
      expect(find.text('Set your site'), findsOneWidget);
      expect(find.byKey(const Key('best-set-site')), findsOneWidget);
      expect(
        find.byKey(const Key('best-sort')),
        findsNothing,
        reason: 'nothing to sort',
      );
    },
  );

  testWidgets(
    'empty state: a site and an empty ranked list says nothing is well placed',
    (tester) async {
      await _pump(tester, const []);
      expect(find.text('Nothing well placed tonight'), findsOneWidget);
      expect(find.byKey(const Key('best-search')), findsOneWidget);
      expect(find.byKey(const Key('best-sort')), findsNothing);
    },
  );

  // N10: every row cut as never rising is "nothing well placed", not a filter
  // that hides everything (Clear filters would do nothing).
  testWidgets(
    'empty state: a list of Targets that never rise says nothing is well placed',
    (tester) async {
      await _pump(tester, [_o('N1', maxAlt: 0), _o('N2', maxAlt: -5)]);
      expect(find.text('Nothing well placed tonight'), findsOneWidget);
      expect(find.byKey(const Key('best-clear-filters')), findsNothing);
    },
  );

  testWidgets('markers read as words, never colour alone', (tester) async {
    await _pump(
      tester,
      [
        _o('Q', name: 'Queued one'),
        _o(
          'K',
          name: 'Collected one',
          moonSep: 28,
          framing: TonightFraming.tooBig,
        ),
      ],
      queued: ['Q'],
      collected: ['Collected one'],
    );
    final q = find.byKey(const Key('best-row-Q'));
    final k = find.byKey(const Key('best-row-K'));
    expect(
      find.descendant(of: q, matching: find.text('In Queue')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: k, matching: find.text('Collected')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: k, matching: find.textContaining('Needs a mosaic')),
      findsOneWidget,
    );
    await _tap(tester, 'best-row-K');
    final card = find.byKey(const Key('best-card-K'));
    for (final words in [
      'Collected',
      'Moon 28° away: brighter sky',
      'Needs a mosaic',
    ]) {
      expect(
        find.descendant(of: card, matching: find.text(words)),
        findsWidgets,
        reason: words,
      );
    }
  });

  testWidgets('the Imaging hours picker shows 24-hour times', (tester) async {
    await _pump(tester, [a, c, b]);
    await _tap(tester, 'best-filter');
    await _tap(tester, 'best-window-pick');
    expect(
      MediaQuery.of(tester.element(find.byType(TimePickerDialog)))
          .alwaysUse24HourFormat,
      isTrue,
    );
    expect(find.text('PM'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('at the largest text the time it was ranked is smaller, not cut', (
    tester,
  ) async {
    await _pump(tester, [a], size: const Size(360, 844), text: 3.2);
    expect(tester.takeException(), isNull);
    final time = tester.getRect(find.byKey(const Key('best-updated')));
    final button = tester.getRect(find.byKey(const Key('best-refresh')));
    expect(time.left, greaterThanOrEqualTo(button.left));
    expect(time.right, lessThanOrEqualTo(button.right));
  });

  testWidgets(
    'no overflow at 2x text and 390 px, every target at least 44 px',
    (tester) async {
      await _pump(
        tester,
        [
          _o(
            'NGC 7000',
            name: 'North America Nebula',
            type: 'EmN',
            moonSep: 20,
            framing: TonightFraming.tooSmall,
            transit: _now,
          ),
          _o('M 31', name: 'Andromeda Galaxy'),
        ],
        size: const Size(390, 844),
        text: 2,
        // Offline, so the note is on the page too.
        linkUp: false,
        queued: ['M 31'],
        collected: ['M 31'],
      );
      Future<void> whole(List<String> keys) async {
        expect(tester.takeException(), isNull);
        for (final k in keys) {
          final f = find.byKey(Key(k));
          await tester.ensureVisible(f);
          await tester.pump();
          expect(f.hitTestable(), findsOneWidget, reason: k);
          final r = tester.getRect(f);
          expect(r.height, greaterThanOrEqualTo(44), reason: '$k height');
          expect(r.width, greaterThanOrEqualTo(44), reason: '$k width');
        }
      }

      await whole([
        'best-back',
        'best-refresh',
        'best-show-up',
        'best-row-NGC 7000',
        'best-sort',
        'best-filter',
      ]);
      await _tap(tester, 'best-sort');
      await whole(['best-sort-score', 'phone-sheet-close']);
      await _tap(tester, 'best-filter');
      await whole([
        'best-type-galaxy',
        'best-fits-on',
        'best-peak-30',
        'best-window-pick',
        'best-filter-done',
      ]);
      await _tap(tester, 'best-window-pick');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await whole(['best-window-any']);
      await _tap(tester, 'best-window-any');
      await _tap(tester, 'best-filter-done');
      await _tap(tester, 'best-row-NGC 7000');
      await whole(['best-sky-NGC 7000', 'best-image-NGC 7000']);
    },
  );
}
