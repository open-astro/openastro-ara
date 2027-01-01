import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/dome_status.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/simple/phone_sheet.dart'
    show PhoneLook, PhoneSwitch;
import 'package:openastroara/screens/simple/simple_device_windows.dart';
import 'package:openastroara/screens/simple/simple_shell.dart'
    show SimpleSegment;
import 'package:openastroara/services/equipment_driver_api.dart';
import 'package:openastroara/state/equipment/device_command_state.dart';
import 'package:openastroara/state/equipment/dome_command_state.dart';
import 'package:openastroara/state/equipment/dome_shutter_state.dart';
import 'package:openastroara/state/equipment/dome_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/status_indicator.dart' show StatusBlink;

import '../../support/refused_answer.dart';

/// A dome that records what it was asked to do.
class _Dome extends DomeNotifier {
  _Dome(this.json);
  final Map<String, dynamic> json;
  final calls = <String>[];

  /// Another command still in flight: asks are dropped.
  bool busy = false;

  /// The dome refuses the next command.
  bool refuse = false;

  /// What a refused command throws.
  Object error = StateError('Shutter jammed');

  /// Commands the rig has not answered yet, by name.
  final held = <String, Completer<void>>{};

  @override
  Future<DomeStatus?> build() async => DomeStatus.fromJson(json);

  /// No rig to read again: what [set] reported stays.
  @override
  Future<void> refresh([client]) async {}

  Future<bool> _call(String name) async {
    calls.add(name);
    await held[name]?.future;
    if (refuse) throw error;
    return !busy;
  }

  @override
  Future<bool> openShutter() => _call('open');
  @override
  Future<bool> closeShutter() => _call('close');
  @override
  Future<bool> park() => _call('park');
  @override
  Future<bool> findHome() => _call('home');
  @override
  Future<bool> abortSlew() => _call('abort');
  @override
  Future<bool> followMount(bool on) => _call('follow ${on ? 'on' : 'off'}');
  @override
  Future<bool> slew(double targetAzimuthDeg) =>
      _call('slew ${targetAzimuthDeg.round()}');

  void set(Map<String, dynamic> next) =>
      state = AsyncData(DomeStatus.fromJson(next));
}

/// Shutter times kept in memory, not on disk.
class _Times extends DomeShutterTimesService {
  _Times() : times = {};
  Map<String, double> times;

  @override
  Future<Map<String, double>> load() async => Map.of(times);

  @override
  Future<void> save(Map<String, double> next) async => times = Map.of(next);
}

Map<String, dynamic> _wire({
  String state = 'connected',
  String runtime = 'idle',
  double? azimuth = 212,
  bool open = false,
  bool parked = false,
  bool home = false,
  bool shutter = true,
  bool rotates = true,
  bool canPark = true,
  bool canHome = true,
  bool following = false,
}) => {
  'device_id': 'd',
  'name': 'ScopeDome',
  'state': state,
  'capabilities': {
    'can_set_shutter': shutter,
    'can_set_azimuth': rotates,
    'can_park': canPark,
    'can_find_home': canHome,
  },
  'runtime': {
    'state': runtime,
    'azimuth_deg': azimuth,
    'shutter_open': open,
    'at_home': home,
    'parked': parked,
    'following': following,
  },
};

class _Running extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => const SequenceRunStateInfo(
    sequenceId: 'seq-1',
    state: SequenceRunState.running,
  );
}

Future<(ProviderContainer, _Dome)> _pump(
  WidgetTester tester,
  Map<String, dynamic> wire, {
  bool inSettings = false,
  DeviceDriver? driver,
  bool planRunning = false,
  double width = 328,
  Locale? locale,
  _Times? times,
  bool reduceMotion = false,
  double textScale = 1,
  bool sideways = false,
}) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
  final dome = _Dome(wire);
  final c = ProviderContainer(
    overrides: [
      serverLinkUpProvider.overrideWithValue(true),
      domeProvider.overrideWith(() => dome),
      domeShutterTimesServiceProvider.overrideWithValue(times ?? _Times()),
      simpleModeActiveProvider.overrideWithValue(true), // errors go to a pill
      deviceDriverProvider.overrideWith(
        (ref, type) async => type == 'dome' ? driver : null,
      ),
      if (planRunning) sequenceRunStateProvider.overrideWith(_Running.new),
    ],
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        locale: locale,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduceMotion,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: sideways
                  ? PhoneLook(
                      sideways: true,
                      child: SimpleDomeWindow(inSettings: inSettings),
                    )
                  : SimpleDomeWindow(inSettings: inSettings),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (c, dome);
}

Finder _key(String k) => find.byKey(Key('simple-dome-$k'));

/// The Follows the mount switch, with its state in a word beside it.
Finder get _follow => find.ancestor(
  of: _key('follow-switch'),
  matching: find.byType(PhoneSwitch),
);

void main() {
  testWidgets(
    'the dome from the front and from above, its azimuth, and the shutter as segments',
    (tester) async {
      final (_, dome) = await _pump(tester, _wire());
      expect(
        tester.getSize(_key('front')),
        const Size.square(144),
        reason: 'each half of the card',
      );
      expect(tester.getSize(_key('dial')), const Size.square(144));
      expect(
        tester.getCenter(_key('dial')).dx,
        lessThan(tester.getCenter(_key('front')).dx),
        reason: 'the dial on the left, the drawing on the right',
      );
      expect(find.text('212°'), findsOneWidget);
      expect(find.text('SW'), findsOneWidget);
      expect(
        tester.widget<SimpleSegment>(_key('shutter-closed')).selected,
        isTrue,
      );
      await tester.tap(_key('shutter-open'));
      await tester.pump();
      await tester.tap(_key('park'), warnIfMissed: false);
      await tester.pump();
      expect(dome.calls, ['open'], reason: 'one move at a time, from the tap');
      dome.set(_wire(open: true));
      await tester.pump();
      await tester.tap(_key('park'));
      await tester.pump();
      dome.set(_wire(open: true, parked: true));
      await tester.pump();
      await tester.tap(_key('home'));
      await tester.pump();
      expect(dome.calls, ['open', 'park', 'home']);
      dome.set(_wire(open: true, home: true));
      await tester.pump();
    },
  );

  testWidgets('parked and at home read under the azimuth', (tester) async {
    await _pump(tester, _wire(parked: true));
    expect(find.text('Azimuth · Parked'), findsOneWidget);
    await _pump(tester, _wire(home: true, azimuth: 0));
    expect(find.text('Azimuth · At home'), findsOneWidget);
  });

  testWidgets(
    'turning reads Moving… in blinking green; Stop sits in the dial\'s middle',
    (tester) async {
      final (_, dome) = await _pump(tester, _wire(runtime: 'slewing'));
      expect(find.text('Moving…'), findsOneWidget);
      expect(
        tester
            .widget<StatusBlink>(
              find.ancestor(
                of: find.text('Moving…'),
                matching: find.byType(StatusBlink),
              ),
            )
            .on,
        isTrue,
      );
      expect(tester.widget<SimpleSegment>(_key('shutter-open')).onTap, isNull);
      await tester.tap(_key('park'));
      await tester.pump();
      expect(dome.calls, isEmpty, reason: 'Park and Home lock while it moves');
      await tester.tap(_key('hub'));
      await tester.pump();
      expect(dome.calls, ['abort']);
    },
  );

  testWidgets('the shutter moving reads Shutter moving… and Stop shows', (
    tester,
  ) async {
    final (_, dome) = await _pump(tester, _wire(runtime: 'shutter_moving'));
    expect(find.text('Shutter moving…'), findsOneWidget);
    await tester.tap(_key('hub'));
    await tester.pump();
    expect(dome.calls, ['abort']);
  });

  testWidgets('no Stop while the dome stands still', (tester) async {
    await _pump(tester, _wire());
    expect(_key('stop'), findsNothing);
  });

  testWidgets(
    'a roll-off roof gets the shutter alone: no azimuth, no Park, no Home',
    (tester) async {
      final (_, dome) = await _pump(
        tester,
        _wire(rotates: false, canPark: false, canHome: false, azimuth: null),
      );
      expect(_key('dial'), findsNothing);
      expect(find.textContaining('Azimuth'), findsNothing);
      expect(_key('park'), findsNothing);
      expect(_key('home'), findsNothing);
      await tester.tap(_key('shutter-open'));
      await tester.pump();
      expect(dome.calls, ['open']);
      await tester.pump(const Duration(seconds: 4)); // the move's 3 s check
    },
  );

  testWidgets('a roof that moves gets its Stop as a button', (tester) async {
    final (_, dome) = await _pump(
      tester,
      _wire(
        rotates: false,
        canPark: false,
        canHome: false,
        runtime: 'shutter_moving',
      ),
    );
    await tester.tap(_key('stop'));
    await tester.pump();
    expect(dome.calls, ['abort']);
  });

  testWidgets('a dome without park or home has neither button', (tester) async {
    await _pump(tester, _wire(canPark: false, canHome: false));
    expect(_key('dial'), findsOneWidget);
    expect(_key('park'), findsNothing);
    expect(_key('home'), findsNothing);
  });

  testWidgets('a refused command says why in a pill', (tester) async {
    final (c, dome) = await _pump(tester, _wire());
    dome.refuse = true;
    await tester.tap(_key('shutter-open'));
    await tester.pump();
    final pill = c.read(simpleMessagesProvider).single;
    expect(
      (pill.kind, pill.title),
      (SimpleMessageKind.error, "Couldn't move the dome"),
    );
  });

  testWidgets(
    'a command the rig refuses because no dome is connected says so in a pill (#2366)',
    (tester) async {
      for (final (runtime, key) in [
        ('idle', 'shutter-open'),
        ('idle', 'park'),
        ('idle', 'home'),
        ('idle', 'follow-on'),
        ('shutter_moving', 'stop'),
      ]) {
        final (c, dome) = await _pump(
          tester,
          _wire(runtime: runtime, rotates: runtime == 'idle'),
        );
        dome
          ..refuse = true
          ..error = refusedAnswer('dome-not-connected');
        await tester.tap(_key(key));
        await tester.pump();
        expect(dome.calls, hasLength(1), reason: key);
        expect(
          c.read(simpleMessagesProvider).single.detail,
          'No dome is connected. Connect it, then try again.',
          reason: key,
        );
      }
    },
  );

  testWidgets(
    'a tap dropped while the last command runs says so in a pill, once',
    (tester) async {
      final (c, dome) = await _pump(tester, _wire());
      dome.busy = true;
      await tester.tap(_key('park'));
      await tester.pump();
      await tester.tap(_key('home'));
      await tester.pump();
      final pill = c.read(simpleMessagesProvider).single;
      expect((pill.kind, pill.title), (SimpleMessageKind.error, 'Still busy'));
      await tester.pump(const Duration(seconds: 11)); // it fades like a result
    },
  );

  testWidgets('while a plan runs, a move asks first; Stop never asks', (
    tester,
  ) async {
    // Wide: the test font is wider than the real one and overflows the ask.
    final (_, dome) = await _pump(
      tester,
      _wire(),
      planRunning: true,
      width: 600,
    );
    await tester.pump(); // the run state arrives
    await tester.tap(_key('shutter-open'));
    await tester.pump();
    expect(dome.calls, isEmpty);
    expect(find.textContaining('A plan is running'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(find.textContaining('A plan is running'), findsNothing);
    await tester.tap(_key('park'));
    await tester.pump();
    expect(dome.calls, isEmpty);
    await tester.tap(find.text('Change anyway'));
    await tester.pump();
    expect(dome.calls, ['park']);
    final (_, moving) = await _pump(
      tester,
      _wire(runtime: 'slewing'),
      planRunning: true,
    );
    await tester.pump();
    await tester.tap(_key('hub'));
    await tester.pump();
    expect(moving.calls, ['abort']);
    await tester.pump(const Duration(seconds: 4)); // the move's 3 s check
  });

  testWidgets(
    'drag the dial to a target, then its middle turns the dome there',
    (tester) async {
      final (_, dome) = await _pump(tester, _wire());
      // East is the dial's right edge.
      final dial = tester.getRect(_key('dial'));
      await tester.dragFrom(
        Offset(dial.right - 10, dial.center.dy - 30),
        const Offset(0, 30),
      );
      await tester.pump();
      expect(find.text('→ 90°'), findsOneWidget);
      await tester.tap(_key('hub'));
      await tester.pump();
      expect(dome.calls, ['slew 90']);
      expect(find.text('→ 90°'), findsNothing, reason: 'spent');
      await tester.pump(const Duration(seconds: 4)); // the move's 3 s check
    },
  );

  testWidgets(
    'two fingers on a trackpad step the target from where it is, each time',
    (tester) async {
      await _pump(tester, _wire());
      // Anywhere on the face: where the fingers land doesn't pick a target.
      final at = tester.getRect(_key('dial')).centerLeft + const Offset(12, 0);
      Future<void> scroll(double dy) async {
        final g = await tester.createGesture(kind: PointerDeviceKind.trackpad);
        await g.panZoomStart(at);
        await g.panZoomUpdate(at, pan: Offset(0, dy));
        await g.panZoomEnd();
        await tester.pump();
      }

      await scroll(21); // 7 pt a degree, down clockwise, as the rotator's
      expect(find.text('→ 215°'), findsOneWidget);
      await scroll(14);
      expect(
        find.text('→ 217°'),
        findsOneWidget,
        reason: 'a second scroll goes on from the target, not from the finger',
      );
    },
  );

  testWidgets('a mouse wheel steps the target a degree a notch', (
    tester,
  ) async {
    await _pump(tester, _wire());
    final at = tester.getRect(_key('dial')).centerLeft + const Offset(12, 0);
    final g = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(g.hover(at));
    await tester.sendEventToBinding(g.scroll(const Offset(0, 20)));
    await tester.pump();
    await tester.sendEventToBinding(g.scroll(const Offset(0, 20)));
    await tester.pump();
    expect(find.text('→ 214°'), findsOneWidget);
  });

  testWidgets(
    'a keyboard picks the target: the arrows step it a degree, with a focus ring',
    (tester) async {
      final (_, dome) = await _pump(tester, _wire());
      for (
        var i = 0;
        i < 12 &&
            FocusManager.instance.primaryFocus?.debugLabel !=
                'simple-dome-dial';
        i++
      ) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'simple-dome-dial',
      );
      expect(_key('dial-focus'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(find.text('→ 214°'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(find.text('→ 213°'), findsOneWidget);
      expect(dome.calls, isEmpty, reason: 'nothing moves until its middle');
    },
  );

  testWidgets('the dial\'s compass letters follow the language', (
    tester,
  ) async {
    await _pump(tester, _wire(), locale: const Locale('pt', 'BR'));
    final dial = find.byKey(const Key('simple-dome-dial'));
    for (final letter in ['N', 'L', 'S', 'O']) {
      expect(
        find.descendant(of: dial, matching: find.text(letter)),
        findsOneWidget,
        reason: letter,
      );
    }
    expect(find.descendant(of: dial, matching: find.text('W')), findsNothing);
  });

  testWidgets(
    'the dial\'s compass letters grow with large text, never cut off',
    (tester) async {
      // Room for the rest of the window at 2× with the wide test font; the
      // letters are what this pins.
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(tester, _wire(), textScale: 2, width: 600);
      final dial = find.byKey(const Key('simple-dome-dial'));
      final n = find.descendant(of: dial, matching: find.text('N'));
      // 11 pt at 2× is a 22 pt line: a fixed 16 pt box clipped it (#1690
      // re-audit, WCAG 1.4.4).
      expect(tester.getSize(n).height, greaterThanOrEqualTo(22));
    },
  );

  testWidgets('with reduce motion the drawing doesn\'t redraw every frame', (
    tester,
  ) async {
    final (_, dome) = await _pump(tester, _wire(), reduceMotion: true);
    await tester.tap(_key('shutter-open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1)); // the tap's ripple ends
    await tester.pump(const Duration(seconds: 1)); // and Stop's fade to live
    // Whatever else animates (none of it the drawing) stays as it was.
    final before = tester.binding.transientCallbackCount;
    dome.set(_wire(runtime: 'shutter_moving'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Opening…'), findsOneWidget);
    expect(
      tester.binding.transientCallbackCount,
      before,
      reason: 'no ticker for the shells while motion is off',
    );
    dome.set(_wire(open: true));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('without a target the dial\'s middle takes no tap', (
    tester,
  ) async {
    final (_, dome) = await _pump(tester, _wire());
    await tester.tap(_key('hub'));
    await tester.pump();
    expect(dome.calls, isEmpty);
  });

  testWidgets('while a plan runs, a turn asks first', (tester) async {
    final (_, dome) = await _pump(
      tester,
      _wire(),
      planRunning: true,
      width: 600,
    );
    await tester.pump();
    final dial = tester.getRect(_key('dial'));
    await tester.tapAt(Offset(dial.center.dx, dial.bottom - 8)); // south
    await tester.pump();
    expect(find.text('→ 180°'), findsOneWidget);
    await tester.tap(_key('hub'));
    await tester.pump();
    expect(dome.calls, isEmpty);
    await tester.tap(find.text('Change anyway'));
    await tester.pump();
    expect(dome.calls, ['slew 180']);
    await tester.pump(const Duration(seconds: 4)); // the move's 3 s check
  });

  testWidgets(
    'a shutter seen from its start reads Opening…, and its time is kept',
    (tester) async {
      final times = _Times();
      final (_, dome) = await _pump(tester, _wire(), times: times);
      await tester.tap(_key('shutter-open'));
      await tester.pump();
      dome.set(_wire(runtime: 'shutter_moving'));
      await tester.pump();
      expect(find.text('Opening…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 12));
      dome.set(_wire(open: true));
      await tester.pump();
      expect(find.text('Opening…'), findsNothing);
      expect(
        times.times['d'],
        closeTo(12, 0.5),
        reason: 'the next move slides over about 12 s',
      );
      dome.set(_wire(open: true, runtime: 'shutter_moving'));
      await tester.pump();
      expect(find.text('Closing…'), findsOneWidget);
      dome.set(_wire(open: true));
      await tester.pump();
    },
  );

  testWidgets('the window keeps its size while the dome moves', (tester) async {
    for (final rotates in [true, false]) {
      final (_, dome) = await _pump(
        tester,
        _wire(rotates: rotates, canPark: rotates, canHome: rotates),
      );
      // The window shrink-wraps in the shell: where its last row sits is its
      // height.
      double bottom() => tester
          .getBottomLeft(
            find.byKey(
              Key(
                rotates ? 'simple-window-row-dome-shutter' : 'simple-dome-stop',
              ),
            ),
          )
          .dy;
      final still = bottom();
      for (final runtime in ['shutter_moving', 'slewing', 'idle']) {
        dome.set(
          _wire(
            rotates: rotates,
            canPark: rotates,
            canHome: rotates,
            runtime: runtime,
          ),
        );
        await tester.pump();
        expect(bottom(), still, reason: '$runtime, rotates: $rotates');
      }
    }
  });

  testWidgets("a roll-off roof's Stop is red while the roof moves", (
    tester,
  ) async {
    for (final sideways in [false, true]) {
      await _pump(
        tester,
        _wire(rotates: false, runtime: 'shutter_moving'),
        width: sideways ? 700 : 328,
        sideways: sideways,
      );
      final stop = tester.widget<SimpleWindowButton>(_key('stop'));
      expect(stop.fill, AraColors.emergencyStop, reason: 'sideways: $sideways');
      expect(stop.onTap, isNotNull);
    }
  });

  testWidgets('a shutter move Ara didn\'t ask for is drawn but not timed', (
    tester,
  ) async {
    // A plan or the safety policy started it: seen up to a poll late, its
    // start would make the learned time too short.
    final times = _Times();
    final (_, dome) = await _pump(tester, _wire(), times: times);
    dome.set(_wire(runtime: 'shutter_moving'));
    await tester.pump();
    expect(find.text('Opening…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 12));
    dome.set(_wire(open: true));
    await tester.pump();
    expect(times.times, isEmpty);
  });

  testWidgets('a shutter fault says so in red, in the moving line\'s place', (
    tester,
  ) async {
    // Wide: the test font is wider than the real one and wraps the line.
    final (_, dome) = await _pump(tester, _wire(), width: 600);
    double bottom() => tester
        .getBottomLeft(find.byKey(const Key('simple-window-row-dome-shutter')))
        .dy;
    final still = bottom();
    dome.set(_wire(runtime: 'error'));
    await tester.pump();
    expect(find.text('Shutter fault: open or close again.'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.text('Shutter fault: open or close again.'))
          .style
          ?.color,
      AraColors.errorText,
    );
    expect(bottom(), still, reason: 'the window keeps its size');
  });

  testWidgets(
    'after a shutter fault both segments take a tap, so it can be cleared',
    (tester) async {
      // A driver clears a faulted shutter on the next open or close; Closed
      // read as selected and took no tap, so only Open was left.
      final (_, dome) = await _pump(tester, _wire(runtime: 'error'));
      expect(find.text('Shutter fault: open or close again.'), findsOneWidget);
      expect(
        tester.widget<SimpleSegment>(_key('shutter-closed')).selected,
        isFalse,
      );
      await tester.tap(_key('shutter-closed'));
      await tester.pump();
      expect(dome.calls, ['close']);
      await tester.pump(const Duration(seconds: 4)); // the move's 3 s check
    },
  );

  testWidgets('what was asked shows at once, until the dome is done', (
    tester,
  ) async {
    // A fast dome (or one already there) moves between two reads: the ask
    // says Parking… / Finding home… / Turning to … from the tap, as Mount's
    // Park does.
    final (c, dome) = await _pump(tester, _wire());
    await tester.tap(_key('park'));
    await tester.pump();
    expect(find.text('Parking…'), findsOneWidget);
    dome.set(_wire(runtime: 'slewing'));
    await tester.pump();
    expect(find.text('Parking…'), findsOneWidget);
    dome.set(_wire(runtime: 'parked', parked: true));
    await tester.pump();
    expect(find.text('Parking…'), findsNothing);
    expect(c.read(domeCommandProvider).phase, DeviceCommandPhase.landed);
    expect(c.read(simpleMessagesProvider), isEmpty);
  });

  testWidgets('a dome that never moves says so in a pill after 3 s', (
    tester,
  ) async {
    final (c, _) = await _pump(tester, _wire());
    await tester.tap(_key('home'));
    await tester.pump();
    expect(find.text('Finding home…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Finding home…'), findsNothing);
    final pill = c.read(simpleMessagesProvider).single;
    expect(
      (pill.kind, pill.title),
      (SimpleMessageKind.error, "Couldn't move the dome"),
    );
    expect(
      tester.widget<SimpleWindowButton>(_key('home')).onTap,
      isNotNull,
      reason: 'and it can be asked again',
    );
  });

  testWidgets('a dome that never moves says so with its window closed too', (
    tester,
  ) async {
    final (c, _) = await _pump(tester, _wire());
    await tester.tap(_key('park'));
    await tester.pump();
    await tester.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(c.read(simpleMessagesProvider).map((m) => m.title), [
      "Couldn't move the dome",
    ]);
  });

  testWidgets('a move under way still shows when the window opens again', (
    tester,
  ) async {
    final (c, dome) = await _pump(tester, _wire());
    await tester.tap(_key('park'));
    await tester.pump();
    dome.set(_wire(runtime: 'slewing', azimuth: 100));
    await tester.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    await tester.pump(const Duration(seconds: 90));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: SimpleDomeWindow(inSettings: false)),
        ),
      ),
    );
    expect(find.text('Parking…'), findsOneWidget);
    expect(tester.widget<SimpleWindowButton>(_key('park')).onTap, isNull);
    dome.set(_wire(runtime: 'parked', parked: true));
    await tester.pump();
    expect(find.text('Parking…'), findsNothing);
  });

  testWidgets('a question nobody answered goes with its window', (
    tester,
  ) async {
    final (c, dome) = await _pump(
      tester,
      _wire(),
      planRunning: true,
      width: 600,
    );
    await tester.pump(); // the run state arrives
    await tester.tap(_key('park'));
    await tester.pump();
    expect(find.textContaining('A plan is running'), findsOneWidget);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: SimpleDomeWindow(inSettings: false)),
        ),
      ),
    );
    expect(find.textContaining('A plan is running'), findsNothing);
    expect(tester.widget<SimpleWindowButton>(_key('park')).onTap, isNotNull);
    expect(dome.calls, isEmpty);
  });

  testWidgets('Stop is there from the tap, and ends the move with no pill', (
    tester,
  ) async {
    final (c, dome) = await _pump(tester, _wire());
    await tester.tap(_key('park'));
    await tester.pump();
    await tester.tap(_key('hub'));
    await tester.pump();
    expect(dome.calls, ['park', 'abort']);
    expect(find.text('Parking…'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    expect(c.read(simpleMessagesProvider), isEmpty);
  });

  testWidgets('a turn reads Turning to 90°…', (tester) async {
    await _pump(tester, _wire());
    final dial = tester.getRect(_key('dial'));
    await tester.tapAt(Offset(dial.right - 8, dial.center.dy));
    await tester.pump();
    await tester.tap(_key('hub'));
    await tester.pump();
    expect(find.text('Turning to 90°…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('the shutter segments sit clear of the drawing', (tester) async {
    await _pump(tester, _wire());
    final gap =
        tester
            .getTopLeft(find.byKey(const Key('simple-window-row-dome-shutter')))
            .dy -
        tester.getBottomLeft(_key('front')).dy;
    expect(gap, greaterThanOrEqualTo(12));
  });

  testWidgets(
    'when the shutter lands the shells ease into place, not jump there',
    (tester) async {
      final (_, dome) = await _pump(tester, _wire());
      await tester.tap(_key('shutter-open'));
      await tester.pump(const Duration(seconds: 1)); // the tap's ripple ends
      dome.set(_wire(runtime: 'shutter_moving'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5)); // a few % along of 60 s
      dome.set(_wire(open: true));
      await tester.pump();
      final settled = tester.binding.transientCallbackCount;
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester.binding.transientCallbackCount,
        greaterThan(0),
        reason: 'the shells still moving to fully open',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.transientCallbackCount, lessThanOrEqualTo(settled));
      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets('a narrow window drops the drawing, keeping the dial', (
    tester,
  ) async {
    await _pump(tester, _wire(), width: 200);
    expect(tester.takeException(), isNull);
    expect(_key('front'), findsNothing);
    expect(_key('dial'), findsOneWidget);
    expect(find.text('212°'), findsOneWidget);
  });

  testWidgets('a failed read shows no state', (tester) async {
    await _pump(tester, _wire(state: 'error'));
    expect(find.text('Dome read failed — check the device.'), findsOneWidget);
    expect(_key('shutter-open'), findsNothing);
    expect(find.text('212°'), findsNothing);
  });

  testWidgets('a dome that isn\'t connected shows its state and no controls', (
    tester,
  ) async {
    await _pump(tester, _wire(state: 'disconnected'));
    expect(find.text('Not connected'), findsOneWidget);
    expect(_key('shutter-open'), findsNothing);
    expect(_key('front'), findsNothing);
  });

  testWidgets('Follows the mount shows only for a dome that turns', (
    tester,
  ) async {
    await _pump(tester, _wire());
    expect(find.text('Follows the mount'), findsOneWidget);
    expect(_follow, findsOneWidget);

    await _pump(tester, _wire(rotates: false, azimuth: null));
    expect(find.text('Follows the mount'), findsNothing);
    expect(_follow, findsNothing);
  });

  testWidgets('the Follows the mount switch sends the follow command', (
    tester,
  ) async {
    final (_, dome) = await _pump(tester, _wire());
    expect(tester.widget<PhoneSwitch>(_follow).on, isFalse);
    await tester.tap(_key('follow-switch'));
    await tester.pump();
    dome.set(_wire(following: true));
    await tester.pump();
    expect(tester.widget<PhoneSwitch>(_follow).on, isTrue);
    await tester.tap(_key('follow-switch'));
    await tester.pump();
    expect(dome.calls, ['follow on', 'follow off']);
  });

  testWidgets('a refused Follows the mount says why in a pill', (tester) async {
    final (c, dome) = await _pump(tester, _wire());
    dome.refuse = true;
    await tester.tap(_key('follow-on'));
    await tester.pump();
    final pill = c.read(simpleMessagesProvider).single;
    expect(
      (pill.kind, pill.title),
      (
        SimpleMessageKind.error,
        "Couldn't change whether the dome follows the mount",
      ),
    );
  });

  testWidgets(
    'the dial, Park and Home stay usable, send the move, and say once '
    'that following is off',
    (tester) async {
      final (c, dome) = await _pump(tester, _wire(following: true));
      expect(tester.widget<SimpleWindowButton>(_key('park')).onTap, isNotNull);

      await tester.tap(_key('park'));
      await tester.pump();
      expect(dome.calls, ['park']);
      var pills = c.read(simpleMessagesProvider);
      expect(pills.map((m) => m.title), [
        'The dome no longer follows the mount',
      ]);

      // The daemon turned it off with the move: a later Home says nothing more.
      dome.set(_wire(parked: true));
      await tester.pump();
      await tester.tap(_key('home'));
      await tester.pump();
      expect(dome.calls, ['park', 'home']);
      pills = c.read(simpleMessagesProvider);
      expect(pills, hasLength(1), reason: 'once, not on every move');
      dome.set(_wire(home: true));
      await tester.pump(const Duration(seconds: 11));
    },
  );

  testWidgets('a turn of the dial says following is off', (tester) async {
    final (c, dome) = await _pump(tester, _wire(following: true));
    final dial = tester.getRect(_key('dial'));
    await tester.dragFrom(
      Offset(dial.right - 10, dial.center.dy - 30),
      const Offset(0, 30),
    );
    await tester.pump();
    await tester.tap(_key('hub'));
    await tester.pump();
    expect(dome.calls, ['slew 90']);
    expect(c.read(simpleMessagesProvider).map((m) => m.title), [
      'The dome no longer follows the mount',
    ]);
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('Stop while following says once that following is off', (
    tester,
  ) async {
    final (c, dome) = await _pump(
      tester,
      _wire(runtime: 'slewing', following: true),
    );
    await tester.tap(_key('hub'));
    await tester.pump();
    expect(dome.calls, ['abort']);
    expect(c.read(simpleMessagesProvider).map((m) => m.title), [
      'The dome no longer follows the mount',
    ]);

    // The daemon turned it off with the stop: a later Stop says nothing more.
    dome.set(_wire(runtime: 'slewing'));
    await tester.pump();
    await tester.tap(_key('hub'));
    await tester.pump();
    expect(dome.calls, ['abort', 'abort']);
    expect(c.read(simpleMessagesProvider), hasLength(1));
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('a Stop before the move is answered says once that following is '
      'off, whichever the rig answers first', (tester) async {
    for (final order in [
      ['park', 'abort'],
      ['abort', 'park'],
    ]) {
      final (c, dome) = await _pump(tester, _wire(following: true));
      dome.held.addAll({for (final name in order) name: Completer<void>()});
      await tester.tap(_key('park'));
      await tester.pump();
      await tester.tap(_key('hub'));
      await tester.pump();
      expect(dome.calls, ['park', 'abort']);
      for (final name in order) {
        dome.held[name]!.complete();
        await tester.pump();
      }
      expect(c.read(simpleMessagesProvider).map((m) => m.title), [
        'The dome no longer follows the mount',
      ], reason: '${order.first} answered first');
      await tester.pump(const Duration(seconds: 11));
    }
  });

  testWidgets('the follower turning the dome reads Following the mount…, '
      'blinking green', (tester) async {
    await _pump(tester, _wire(runtime: 'slewing', following: true));
    expect(find.text('Following the mount…'), findsOneWidget);
    expect(find.text('Moving…'), findsNothing);
    final blink = tester.widget<StatusBlink>(
      find.ancestor(
        of: find.text('Following the mount…'),
        matching: find.byType(StatusBlink),
      ),
    );
    expect(blink.on, isTrue);
    expect(
      tester.widget<Text>(find.text('Following the mount…')).style?.color,
      AraColors.accentConnected,
    );
  });

  testWidgets('Follows the mount reads to a screen reader as its name, the '
      'word and the state', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, _wire(following: true));
    expect(
      tester.getSemantics(_follow),
      isSemantics(
        label: 'Follows the mount',
        value: 'On',
        isToggled: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('Follows the mount in pt-BR', (tester) async {
    await _pump(
      tester,
      _wire(runtime: 'slewing', following: true),
      locale: const Locale('pt', 'BR'),
    );
    expect(find.text('Segue a montagem'), findsOneWidget);
    expect(find.text('Seguindo a montagem…'), findsOneWidget);
  });

  testWidgets('in pt-BR', (tester) async {
    await _pump(
      tester,
      _wire(
        rotates: false,
        canPark: false,
        canHome: false,
        runtime: 'shutter_moving',
      ),
      locale: const Locale('pt', 'BR'),
    );
    expect(find.text('Janela'), findsOneWidget);
    expect(find.text('Janela em movimento…'), findsOneWidget);
    expect(find.text('Parar'), findsOneWidget);
  });

  testWidgets(
    'in Settings it ends with the dome\'s versions; from the dot, none',
    (tester) async {
      const driver = DeviceDriver(driverVersion: '5.1.0');
      await _pump(tester, _wire(), driver: driver);
      expect(find.text('Versions'), findsNothing);
      await _pump(tester, _wire(), driver: driver, inSettings: true);
      await tester.pump();
      expect(find.text('5.1.0'), findsOneWidget);
    },
  );
}
