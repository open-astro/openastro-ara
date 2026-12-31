import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/pose_solve_check.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/mount_pose_reason.dart';
import 'package:openastroara/services/pose_solve_check_api.dart';
import 'package:openastroara/services/refusal.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/equipment/pose_solve_check_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/widgets/equipment/mount_home_question.dart';
import 'package:openastroara/widgets/equipment/mount_pointing_readout.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

import '../../support/settings_values.dart';

/// Item L — "Is the mount at Home?" where a move is refused.

final _en = lookupAppLocalizations(const Locale('en'));
final _pt = lookupAppLocalizations(const Locale('pt', 'BR'));

Map<String, dynamic> _wire({
  bool atHome = true,
  bool canFindHome = true,
  bool unverified = true,
  String reason = 'at_home_on_connect',
  double dec = 89.97,
  double alt = 40.04,
  bool tracking = false,
  String state = 'connected',
  String runtime = 'idle',
}) => {
  'device_id': 'm',
  'name': 'Test mount',
  'state': state,
  'capabilities': {'can_find_home': canFindHome, 'can_slew': true},
  'runtime': {
    'state': runtime,
    'right_ascension_hours': 2.5303,
    'declination_degrees': dec,
    'altitude_degrees': alt,
    'azimuth_degrees': 0.02,
    'side_of_pier': 'east',
    'tracking': tracking,
    'parked': false,
    'at_home': atHome,
    'position_unverified': unverified,
    'position_unverified_reason': unverified ? reason : null,
  },
};

/// A mount with no HTTP: reports what the test says, records its asks.
class _Mount extends MountNotifier {
  _Mount(this.wire);
  Map<String, dynamic> wire;
  final calls = <String>[];

  @override
  Future<MountStatus?> build() async => MountStatus.fromJson(wire);

  void report(Map<String, dynamic> next) {
    wire = next;
    state = AsyncData(MountStatus.fromJson(next));
  }

  @override
  Future<void> refresh([EquipmentDeviceClient<MountStatus>? client]) async {}

  @override
  Future<bool> confirmHome() async {
    calls.add('confirm-home');
    return true;
  }

  @override
  Future<bool> findHome() async {
    calls.add('home');
    return true;
  }
}

class _Site extends SiteSettingsNotifier {
  _Site(this.latitude);
  final double latitude;
  @override
  LoadedSection<SiteSettings> build() => LoadedSection(
    value: TestSiteSettings(latitudeDeg: latitude, longitudeDeg: -105),
    source: SectionSource.rig,
  );
}

class _Photo implements PoseSolveCheckClient {
  _Photo(this.results);
  final List<PoseSolveCheckResult> results;
  int checks = 0;

  @override
  Future<PoseSolveAvailability> availability() async =>
      const PoseSolveAvailability(
        available: true,
        camera: PoseSolveCamera.main,
        unavailableReason: null,
      );

  @override
  Future<PoseSolveCheckResult> check() async => results[checks++];

  @override
  Future<PoseSolveCheckResult> sync(String checkId) =>
      throw UnimplementedError();

  @override
  void close() {}
}

PoseSolveCheckResult _photo(
  PoseSolveOutcome outcome, {
  double solvedDec = 89.95,
}) => PoseSolveCheckResult(
  outcome: outcome,
  camera: PoseSolveCamera.main,
  frame: 'JNOW',
  mountRaHours: 2.53,
  mountDecDegrees: 89.97,
  solvedRaHours: 2.6,
  solvedDecDegrees: solvedDec,
  separationDegrees: outcome == PoseSolveOutcome.trusted ? 0.023 : 48.2,
  checkId: null,
  detail: 'English detail',
);

/// The refusal a move gets while the position is unverified.
Refusal _refusal([String reason = 'at_home_on_connect']) => Refusal(
  cause: RefusalCause.mountPositionUnverified,
  reason: 'mount-position-unverified',
  detail: 'Mount position unverified.',
  parameters: {
    'position_unverified_reason': reason,
    'home_is_sensor_search': false,
  },
  status: 409,
);

/// A refused action: throws [refusal] once, then answers 'done'.
class _Action {
  _Action({Refusal? refusal}) : refusal = refusal ?? _refusal();
  final int refusals = 1;
  final Refusal refusal;
  int runs = 0;
  Object? outcome;

  Future<String> call() async {
    runs++;
    if (runs <= refusals) throw refusal;
    return 'done';
  }
}

Future<(_Mount, ProviderContainer)> _pump(
  WidgetTester tester, {
  required Map<String, dynamic> wire,
  required _Action action,
  _Photo? photo,
  double latitude = 40,
  Size size = const Size(1280, 800),
  MountHomeAction what = MountHomeAction.polarAlign,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final mount = _Mount(wire);
  late ProviderContainer container;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverLinkUpProvider.overrideWithValue(true),
        mountProvider.overrideWith(() => mount),
        siteSettingsProvider.overrideWith(() => _Site(latitude)),
        poseSolveCheckApiProvider.overrideWithValue(photo),
        sequenceApiProvider.overrideWithValue(null),
        planOnRigProvider.overrideWithValue(false),
        // Standard, however small the window: a phone always has Simple Mode,
        // which asks in place (test/both_looks/mount_home_ask_test.dart).
        companionPlatformProvider.overrideWithValue(TargetPlatform.linux),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Consumer(
          builder: (context, ref, _) {
            container = ProviderScope.containerOf(context);
            return Scaffold(
              body: Center(
                child: TextButton(
                  key: const Key('go'),
                  onPressed: () async {
                    try {
                      action.outcome = await retryAfterHomeQuestion(
                        context,
                        what,
                        action.call,
                      );
                    } catch (e) {
                      action.outcome = e;
                    }
                  },
                  child: const Text('Go'),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('go')));
  await tester.pumpAndSettle();
  return (mount, container);
}

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

void main() {
  testWidgets('the Home question shows where the mount says it points, live', (
    tester,
  ) async {
    final action = _Action();
    final (mount, _) = await _pump(tester, wire: _wire(), action: action);

    expect(find.text(_en.homeAskTitle), findsOneWidget);
    expect(find.text(_en.homeAskWhyAtHomeOnConnect), findsOneWidget);
    expect(_text(tester, 'mount-readout-ra'), formatRaHours(2.5303));
    expect(_text(tester, 'mount-readout-dec'), formatDecDegrees(89.97));
    expect(_text(tester, 'mount-readout-alt'), '40° 02′');
    expect(_text(tester, 'mount-readout-az'), '0° 01′');
    expect(_text(tester, 'mount-readout-side'), _en.homeAskEast);
    expect(find.text(_en.homeAskAtHome), findsOneWidget);
    expect(find.text(_en.homeAskNotTracking), findsOneWidget);
    expect(_text(tester, 'mount-readout-pole'), _en.homeAskPole('+90°', '40°'));

    mount.report(_wire(dec: 45.5, alt: 12.5, atHome: false, tracking: true));
    await tester.pumpAndSettle();
    expect(_text(tester, 'mount-readout-dec'), formatDecDegrees(45.5));
    expect(_text(tester, 'mount-readout-alt'), '12° 30′');
    expect(find.text(_en.homeAskNotAtHome), findsOneWidget);
    expect(find.text(_en.homeAskTracking), findsOneWidget);
  });

  test('Home is the pole at Dec -90 in the south, at the site latitude', () {
    expect(homeIsThePole(_en, -33.9), _en.homeAskPole('-90°', '34°'));
    expect(homeIsThePole(_en, 36.1), _en.homeAskPole('+90°', '36°'));
    expect(homeIsThePole(_en, null), _en.homeAskPoleNoSite('±90°'));
  });

  test('each of the six reasons has its own plain line, in both languages', () {
    for (final l in [_en, _pt]) {
      final lines = {
        for (final r in MountPoseReason.values) mountHomeWhy(l, r),
      };
      expect(lines, hasLength(MountPoseReason.values.length));
    }
    expect(MountPoseReason.values, hasLength(6));
    expect(
      MountPoseReason.fromToken('pose_jump_on_reconnect'),
      MountPoseReason.poseJumpOnReconnect,
    );
  });

  testWidgets('Yes confirms Home and the refused action goes again', (
    tester,
  ) async {
    final action = _Action();
    final (mount, _) = await _pump(tester, wire: _wire(), action: action);

    await tester.tap(find.byKey(const Key('home-ask-yes')));
    await tester.pumpAndSettle();

    expect(mount.calls, ['confirm-home']);
    expect(action.runs, 2, reason: 'tried again after the yes');
    expect(action.outcome, 'done');
    expect(find.byKey(const Key('home-ask')), findsNothing);
  });

  testWidgets('Cancel trusts nothing and does not try again', (tester) async {
    final action = _Action();
    final (mount, _) = await _pump(tester, wire: _wire(), action: action);

    await tester.tap(find.byKey(const Key('home-ask-cancel')));
    await tester.pumpAndSettle();

    expect(mount.calls, isEmpty);
    expect(action.runs, 1);
    expect(action.outcome, isA<Refusal>(), reason: 'the refusal stands');
  });

  testWidgets(
    'Send it Home homes it, then asks Yes when a Home alone does not trust it',
    (tester) async {
      final action = _Action();
      final (mount, _) = await _pump(
        tester,
        wire: _wire(atHome: false),
        action: action,
      );
      final yes = find.byKey(const Key('home-ask-yes'));
      expect(
        tester.widget<FilledButton>(yes).onPressed,
        isNull,
        reason: 'it does not say Home now',
      );
      expect(find.text(_en.homeAskSayNotHome), findsOneWidget);

      await tester.tap(find.byKey(const Key('home-ask-send-home')));
      await tester.pump();
      expect(mount.calls, ['home']);
      mount.report(_wire(atHome: false, runtime: 'slewing'));
      await tester.pump();
      mount.report(_wire());
      await tester.pumpAndSettle();
      expect(find.text(_en.homeAskAtHomeNow), findsOneWidget);
      expect(action.runs, 1, reason: 'no trust without the yes');

      await tester.tap(yes);
      await tester.pumpAndSettle();
      expect(mount.calls, ['home', 'confirm-home']);
      expect(action.outcome, 'done');
    },
  );

  testWidgets(
    'Send it Home goes on by itself when that Home trusts the position',
    (tester) async {
      final action = _Action(refusal: _refusal('stop_unconfirmed'));
      final (mount, _) = await _pump(
        tester,
        wire: _wire(atHome: false, reason: 'stop_unconfirmed'),
        action: action,
      );

      await tester.tap(find.byKey(const Key('home-ask-send-home')));
      await tester.pump();
      mount.report(_wire(unverified: false));
      await tester.pumpAndSettle();

      expect(mount.calls, ['home'], reason: 'no confirm: the rig trusted it');
      expect(action.outcome, 'done');
    },
  );

  testWidgets(
    'a photo that agrees shows both positions and Carry on goes again',
    (tester) async {
      final action = _Action();
      final (mount, _) = await _pump(
        tester,
        wire: _wire(),
        action: action,
        photo: _Photo([_photo(PoseSolveOutcome.trusted)]),
      );

      await tester.tap(find.byKey(const Key('home-ask-photo')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home-ask-photo-agrees')), findsOneWidget);
      expect(find.text(_en.homeAskCheckedTitle), findsOneWidget);
      expect(
        _text(tester, 'home-ask-compare'),
        _en.homeAskCompare('+89° 57′', '+89° 58′', '1.4′'),
      );
      await tester.tap(
        find.text(_en.homeAskCarryOn(_en.homeAskActionPolarAlign)),
      );
      await tester.pumpAndSettle();
      expect(
        mount.calls,
        isEmpty,
        reason: 'the photo trusted it, not a confirm',
      );
      expect(action.outcome, 'done');
    },
  );

  testWidgets(
    'a photo that disagrees says what to do next and offers Check again',
    (tester) async {
      final action = _Action();
      await _pump(
        tester,
        wire: _wire(canFindHome: false),
        action: action,
        photo: _Photo([_photo(PoseSolveOutcome.mismatch, solvedDec: 41.17)]),
      );

      await tester.tap(find.byKey(const Key('home-ask-photo')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home-ask-photo-disagrees')), findsOneWidget);
      expect(find.text(_en.homeAskLostTrackHand), findsOneWidget);
      expect(
        _text(tester, 'home-ask-compare'),
        _en.homeAskCompare('+41° 10′', '+89° 58′', '48°'),
      );
      expect(find.byKey(const Key('home-ask-check-again')), findsOneWidget);
      expect(find.byKey(const Key('home-ask-yes')), findsNothing);
      expect(action.runs, 1);
    },
  );

  testWidgets(
    'a mount that cannot find Home keeps the hand-controller words and no Send it Home',
    (tester) async {
      await _pump(
        tester,
        wire: _wire(atHome: false, canFindHome: false),
        action: _Action(),
      );
      expect(
        find.text(_en.mountPositionUnverifiedRunZeroSearch),
        findsOneWidget,
      );
      expect(find.byKey(const Key('home-ask-send-home')), findsNothing);
    },
  );

  testWidgets(
    'just after a connect, Try again goes again with nothing trusted',
    (tester) async {
      final action = _Action(refusal: _refusal('not_read_yet'));
      final (mount, _) = await _pump(tester, wire: _wire(), action: action);

      expect(find.text(_en.homeAskWhyNotReadYet), findsOneWidget);
      expect(find.byKey(const Key('home-ask-yes')), findsNothing);
      await tester.tap(find.byKey(const Key('home-ask-try-again')));
      await tester.pumpAndSettle();
      expect(mount.calls, isEmpty);
      expect(action.outcome, 'done');
    },
  );

  testWidgets('any other failure is not asked about', (tester) async {
    final action = _Action(
      refusal: const Refusal(
        cause: RefusalCause.cameraBusy,
        reason: 'camera-busy',
        detail: 'busy',
        status: 409,
      ),
    );
    await _pump(tester, wire: _wire(), action: action);
    expect(find.byKey(const Key('home-ask')), findsNothing);
    expect(action.outcome, isA<Refusal>());
  });

  testWidgets('on a phone the question fits with 44 px buttons in a column', (
    tester,
  ) async {
    await _pump(
      tester,
      wire: _wire(),
      action: _Action(),
      photo: _Photo(const []),
      size: const Size(390, 844),
    );
    expect(find.byKey(const Key('mount-readout-line1')), findsOneWidget);
    expect(find.byKey(const Key('mount-readout-line2')), findsOneWidget);
    final screen = Offset.zero & const Size(390, 844);
    final keys = [
      'home-ask-yes',
      'home-ask-photo',
      'home-ask-send-home',
      'home-ask-cancel',
    ];
    double? lastTop;
    for (final k in keys) {
      final r = tester.getRect(find.byKey(Key(k)));
      expect(
        screen.contains(r.topLeft) && screen.contains(r.bottomRight),
        isTrue,
        reason: '$k is on screen',
      );
      expect(
        r.height,
        greaterThanOrEqualTo(44),
        reason: '$k is a 44 px target',
      );
      if (lastTop != null) {
        expect(r.top, greaterThan(lastTop), reason: 'stacked');
      }
      lastTop = r.top;
    }
    expect(tester.takeException(), isNull);
  });
}
