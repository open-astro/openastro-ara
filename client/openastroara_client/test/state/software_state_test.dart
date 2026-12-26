import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/box_api.dart';
import 'package:openastroara/services/end_night_api.dart' show endNightApiProvider;
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/services/server_api.dart' show RigUse;
import 'package:openastroara/services/server_maintenance_api.dart' show daemonVersionsProvider;
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/box_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart' show clockProvider;
import 'package:openastroara/state/software_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../helpers/fake_box.dart';

const _host = '192.0.2.7';
const _rig = AraServer(hostname: _host, port: 5555, mdnsName: 'openastro', uuid: 'the-rig');
const _nextHost = '192.0.2.8';
const _nextRig = AraServer(hostname: _nextHost, port: 5555, mdnsName: 'openastro', uuid: 'the-next-rig');

class _Servers extends SavedServerService {
  final _all = [_rig];
  @override
  Future<List<AraServer>> loadAll() async => [..._all];
  @override
  Future<void> add(AraServer server) async => _all.add(server);
}

/// No folder for a file: the log of checks lasts for this session.
class _NoDisk extends PathProviderPlatform {}

class _Disk extends PathProviderPlatform {
  _Disk(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

/// One device whose rig is on [box], in fake time. [next]: the SBC of the rig
/// that [switchRig] goes to. [socket]: its real link to Ara Server, in place of
/// what [link] says.
class _App {
  _App(this.async, this.box, {UpdateCheckLog? log, bool connected = true, FakeBox? next, WsEventStream? socket}) {
    container = ProviderContainer(
      overrides: [
        ...box.overrides(_host, others: {_nextHost: ?next}).cast(),
        savedServerServiceProvider.overrideWithValue(_Servers()),
        wsEventStreamProvider.overrideWithValue(socket),
        if (socket == null) wsConnectionStateProvider.overrideWith((ref) => _states.stream),
        endNightApiProvider.overrideWithValue(null),
        updateCheckLogProvider.overrideWithValue(log ?? UpdateCheckLog()),
        clockProvider.overrideWithValue(() => now),
        daemonVersionsProvider.overrideWith((ref) async {
          askedVersions++;
          return null;
        }),
      ],
    );
    container.listen(savedServersProvider, (_, _) {});
    container.listen(rigAwayProvider, (_, _) {});
    container.listen(daemonVersionsProvider, (_, _) {});
    settle();
    if (socket != null) {
      socket.connect();
      settle();
    } else if (connected) {
      link(WsConnectionState.connected);
    }
  }

  final FakeAsync async;
  final FakeBox box;
  final _states = StreamController<WsConnectionState>.broadcast();
  late final ProviderContainer container;

  /// This device's clock.
  DateTime now = DateTime.now();

  /// How often it asked Ara Server for its versions.
  int askedVersions = 0;

  Software get software => container.read(softwareProvider);
  SoftwareNotifier get page => container.read(softwareProvider.notifier);
  RigAway? get away => container.read(rigAwayProvider);
  BoxSetup? get run => container.read(boxSetupsProvider)[_host];
  BoxProblem? get problem => run?.trouble?.problem;

  void link(WsConnectionState state) {
    _states.add(state);
    settle();
  }

  void lose() => link(WsConnectionState.reconnecting);
  void comeBack() => link(WsConnectionState.connected);

  void press() {
    page.update();
    settle();
  }

  void switchRig() {
    unawaited(container.read(savedServersProvider.notifier).add(_nextRig));
    settle();
  }

  void settle() => async.elapse(const Duration(milliseconds: 1));
  void wait([int seconds = 2]) => async.elapse(Duration(seconds: seconds));

  void close() {
    container.dispose();
    unawaited(_states.close());
  }
}

/// The body of a test: one [_App], or more on the same SBC, in fake time.
void Function() _with(void Function(_App app) body, {FakeBox Function()? box}) =>
    () => fakeAsync((async) {
      final app = _App(async, box?.call() ?? FakeBox.rig());
      // It looked for updates when it met the rig.
      app.box.told.clear();
      body(app);
      app.close();
      async.elapse(const Duration(minutes: 16));
    });

FakeBox _old() => FakeBox.rig(knowsSuite: false, newerBridge: true);

void main() {
  setUpAll(() => PathProviderPlatform.instance = _NoDisk());

  group('Update now', () {
    test('brings everything to the newest version in one press, and looks once more', _with((app) {
      expect(app.software.wantsUpdate, isTrue);
      app.press();
      expect(app.box.told, ['suite/check', 'suite/install']);
      for (final step in SuiteStep.values) {
        app.box.step = step.name;
        app.wait();
        expect(app.run!.running, isTrue);
        expect(app.run!.step, step);
      }
      app.box.finish();
      app.wait();
      expect(app.run!.stage, BoxStage.done);
      expect(app.box.told, ['suite/check', 'suite/install', 'suite/check']);
      expect(app.software.wantsUpdate, isFalse);
      expect(app.software.suite!.upToDate, isTrue);
    }));

    test('changes nothing on a rig in use, or one that does not say so clearly, not even its clock', () {
      for (final box in [FakeBox.rig, _old]) {
        for (final (use, problem) in [
          (RigUse.busy, BoxProblem.busy),
          (RigUse.busyOther, BoxProblem.busy),
          (RigUse.tracking, BoxProblem.tracking),
          (RigUse.unclear, BoxProblem.rigUnclear),
        ]) {
          _with((app) {
            app.box
              ..rigUse = use
              ..clockKept = false
              ..clockOff = const Duration(hours: 1);
            app.press();
            app.wait(10);
            expect(app.problem, problem, reason: '$use');
            expect(app.run!.trouble!.failed, isFalse);
            expect(app.box.told, isEmpty, reason: '$use');
          }, box: box)();
        }
      }
    });

    test('asks the rig once more right before the press, also before the own update of AlpacaBridge', () {
      for (final (box, look) in [(FakeBox.rig, 'suite/check'), (_old, 'update/check')]) {
        _with((app) {
          // Somebody starts a plan while the SBC looks at the download server.
          app.box.nextUse.addAll([RigUse.free, RigUse.busy]);
          app.press();
          expect(app.problem, BoxProblem.busy);
          expect(app.box.told, [look]);
        }, box: box)();
      }
    });

    test('changes nothing while a camera or a mount of AlpacaBridge itself works', () {
      for (final box in [FakeBox.rig, _old]) {
        _with((app) {
          app.box.bridgeBusy = 'EQ6-R is slewing.';
          app.press();
          expect(app.problem, BoxProblem.busy);
          expect(app.box.told, isEmpty);
        }, box: box)();
      }
    });

    test('believes that no Ara Server runs only after half a minute without one', _with((app) {
      app.box.rigUp = false;
      app.press();
      app.wait(28);
      expect(app.box.told, isEmpty);
      app.wait(3);
      expect(app.box.told, ['suite/check', 'suite/install']);
    }));

    test('updates an old AlpacaBridge first, waits for the equipment, and does the rest by itself', () {
      for (final knows in [false, true]) {
        _with((app) {
          app.box.contract = 1;
          app.press();
          expect(app.box.told, ['update/check', 'update/install']);
          expect(app.run!.updatingBridge, isTrue);
          app.box.off = true;
          app.wait(4);
          expect(app.run!.silent, isTrue);
          app.box
            ..off = false
            ..knowsSuite = true
            ..contract = 2
            ..newerBridge = false
            ..updater = 'succeeded'
            ..rigUse = RigUse.busyOther;
          app.wait(40);
          expect(app.box.told, hasLength(2), reason: 'Ara Server connects its equipment again');
          app.box.rigUse = null;
          app.wait();
          expect(app.box.told.skip(2), ['suite/check', 'suite/install']);
          expect(app.run!.bridgeFirst, isTrue);
          app.box.finish();
          app.wait();
          expect(app.run!.stage, BoxStage.done);
        }, box: () => FakeBox.rig(knowsSuite: knows, newerBridge: true))();
      }
    });

    test('says that an old AlpacaBridge with no newer one can do no updates', () {
      for (final knows in [false, true]) {
        _with((app) {
          app.box.contract = 1;
          app.press();
          expect(app.problem, BoxProblem.bridgeTooOld);
          expect(app.box.told, isNot(contains('update/install')));
          expect(app.box.told, isNot(contains('suite/install')));
        }, box: () => FakeBox.rig(knowsSuite: knows))();
      }
    });

    test('that the SBC has begun may keep it silent for as long as any, also when it goes on with an older run', _with((app) {
      app.box
        ..breakOff('interrupted', back: 'failed')
        ..rigUp = true
        ..startedAt = 1798200000
        ..repairs = true;
      app.press();
      expect(app.box.told, ['suite/check', 'suite/install']);
      app.box.off = true;
      app.wait(10 * 60);
      expect(app.run!.running, isTrue);
      expect(app.run!.silent, isTrue);
      app.box
        ..off = false
        ..breakOff('interrupted', back: 'done');
      app.wait(10);
      expect(app.problem, BoxProblem.interrupted);
      expect(app.software.putBack, PutBack.done);
    }));

    test('does not take the end of an older run for that of a press that never arrived', _with((app) {
      app.box
        ..installer = 'succeeded'
        ..startedAt = 1798200000
        ..losesPress = true;
      app.press();
      app.wait(4);
      expect(app.run!.running, isTrue);
      app.wait();
      expect(app.problem, BoxProblem.notStarted);
    }));

    test('on two phones at once is one run, and both see its end', () {
      for (final together in [true, false]) {
        _with((app) {
          final other = _App(app.async, app.box);
          app.box.told.clear();
          app.page.update();
          if (!together) app.wait();
          other.press();
          app.wait();
          expect(
            app.box.told,
            together
                ? ['suite/check', 'suite/check', 'suite/install', 'suite/install']
                : ['suite/check', 'suite/install'],
          );
          expect((app.run!.running, other.run!.running), (true, true));
          app.box.finish();
          app.wait();
          expect((app.run!.stage, other.run!.stage), (BoxStage.done, BoxStage.done));
          other.close();
        })();
      }
    });

    test('of a phone that comes too late finds everything up to date', _with((app) {
      app.box.finish();
      app.press();
      expect(app.run!.stage, BoxStage.done);
      expect(app.run!.trouble, isNull);
      expect(app.box.told, isNot(contains('suite/install')));
    }));

    test('repairs a start that broke off also without the internet', _with((app) {
      app.box
        ..breakOff('start_failed', back: 'failed')
        ..checkCode = 'no_internet';
      app.press();
      app.wait(31);
      expect(app.box.told, ['suite/check', 'suite/install']);
    }));

    test('asks again when one answer of Ara Server gets lost', _with((app) {
      app.box.nextUse.addAll([RigUse.unclear, RigUse.unclear]);
      app.press();
      expect(app.box.told, isEmpty);
      app.wait(4);
      expect(app.box.told, ['suite/check', 'suite/install']);
    }));

    test('is refused while another updater works, and does not wait for a run that never comes', _with((app) {
      app.box
        ..slowCheck = const Duration(seconds: 1)
        ..refusal = 'Another update is running.';
      app.press();
      // It starts right after the look at the download server.
      app.box.blocked = 'other_update_running';
      app.wait(6);
      expect(app.problem, BoxProblem.otherUpdateRunning);
      expect(app.run!.trouble!.failed, isFalse);
      expect(app.box.told, ['suite/check', 'suite/install']);
    }));

    test('says that the SBC is silent only after two lost answers', _with((app) {
      app.press();
      app.box.off = true;
      app.wait();
      expect(app.run!.silent, isFalse);
      app.wait();
      expect(app.run!.silent, isTrue);
    }));

    test('says so when the own update of an AlpacaBridge that knows a little fails', _with((app) {
      app.box.contract = 1;
      app.press();
      app.box.updater = 'failed';
      app.wait();
      expect(app.problem, BoxProblem.bridgeUpdateFailed);
      expect(app.run!.trouble!.failed, isTrue);
    }, box: () => FakeBox.rig(newerBridge: true)));

    test('ends well when only AlpacaBridge could be updated, and says what is left out', () {
      for (final knows in [false, true]) {
        _with((app) {
          app.box.contract = 1;
          app.press();
          app.box
            ..slowCheck = const Duration(seconds: 1)
            ..knowsSuite = knows
            ..versions[SuiteStatus.bridge] = '7.2.0'
            ..newerBridge = false
            ..updater = 'succeeded';
          app.wait(4);
          expect(app.run!.stage, BoxStage.done);
          expect(app.software.bridge!.part.installed, '7.2.0');
          expect(app.software.wantsUpdate, isFalse);
          expect(app.problem, BoxProblem.bridgeTooOld);
          expect(app.box.told, isNot(contains('suite/install')));
          unawaited(app.page.open());
          app.settle();
          app.page.close();
          expect(app.run, isNull, reason: 'read');
        }, box: () => FakeBox.rig(knowsSuite: knows, newerBridge: true))();
      }
    });

    test('without the internet says so and starts nothing', _with((app) {
      app.box
        ..checkCode = 'no_internet'
        ..checkedAt = null;
      app.press();
      expect(app.problem, BoxProblem.noInternet);
      expect(app.box.told, ['suite/check']);
    }));
  });

  group('the old versions come back', () {
    test('while they do, the run goes on, and then every device says so until the next update', _with((app) {
      final other = _App(app.async, app.box);
      app.press();
      app.box
        ..step = 'verify'
        ..putBack = 'running';
      app.wait();
      expect(app.run!.running, isTrue);
      expect(app.run!.puttingBack, isTrue);
      app.box.breakOff('start_failed', back: 'done');
      app.wait();
      expect(app.problem, BoxProblem.startFailed);
      expect(app.run!.trouble!.failed, isTrue);
      expect(app.software.putBack, PutBack.done);

      unawaited(other.page.read());
      other.settle();
      expect(other.software.putBack, PutBack.done);
      other.press();
      other.box.finish();
      other.wait();
      expect(other.run!.stage, BoxStage.done);
      expect(other.software.putBack, isNull);
      other.close();
    }));

    test('a failure that changed nothing is told only to the person who pressed', _with((app) {
      app.box.installer = 'running';
      app.lose();
      expect(app.run!.running, isTrue);
      app.box.breakOff('no_internet');
      app.wait();
      expect(app.run, isNull);
      expect(app.software.putBack, isNull);
    }));
  });

  group('how an update ended', () {
    test('shows at once, before the SBC has looked at the download server again', () {
      for (final back in [null, 'done']) {
        _with((app) {
          final other = _App(app.async, app.box);
          app.press();
          other.lose();
          app.wait();
          app.box
            ..slow = const Duration(seconds: 1)
            ..slowCheck = const Duration(seconds: 20);
          back == null ? app.box.finish() : app.box.breakOff('start_failed', back: back);
          for (final device in [app, other]) {
            while (device.run?.running ?? false) {
              app.async.elapse(const Duration(milliseconds: 100));
            }
            expect(device.software.putBack, back == null ? null : PutBack.done);
            expect(
              device.software.suite!.parts[SuiteStatus.server]!.installed,
              back == null ? '0.9.1' : '0.9.0',
            );
            expect(device.software.wantsUpdate, back != null);
          }
          app.wait(5);
          expect(app.software.checking, isTrue);
          app.wait(30);
          expect(app.software.checking, isFalse);
          other.close();
        })();
      }
    });

    test('never reads as if looking for updates were switched off', _with((app) {
      unawaited(app.page.open());
      app.press();
      // AlpacaBridge starts again while the page is open.
      app.box
        ..checkedAt = null
        ..slow = const Duration(milliseconds: 300);
      app.wait(8);
      app.box.finish();
      for (var i = 0; i < 50; i++) {
        expect(app.software.neverLooks, isFalse);
        app.async.elapse(const Duration(milliseconds: 100));
      }
      expect(app.run!.running, isFalse);
      expect(app.software.checkedAt, isNotNull);
      app.page.close();
    }));

    test('is not undone by an answer from before the end', _with((app) {
      app.press();
      app.wait();
      app.box.slow = const Duration(seconds: 3);
      unawaited(app.page.read());
      app.settle();
      app.box
        ..slow = Duration.zero
        ..breakOff('apt_refused');
      app.wait();
      expect(app.problem, BoxProblem.aptRefused);
      app.wait(3);
      expect(app.problem, BoxProblem.aptRefused);
      expect(app.software.suite!.running, isFalse);
    }));

    test('stays until another device has updated the rig', () {
      for (final back in [null, 'done', 'failed']) {
        _with((app) {
          app.press();
          app.box.breakOff('start_failed', back: back);
          app.wait();
          unawaited(app.page.open());
          app.wait(60);
          app.page.close();
          expect(app.problem, BoxProblem.startFailed, reason: 'nothing happened since');

          // This device sleeps, and another one presses.
          app.box
            ..startedAt = app.box.startedAt! + 600
            ..putBack = null
            ..failure = null
            ..finish();
          unawaited(app.page.open());
          app.settle();
          expect(app.run, isNull);
          expect(app.software.suite!.upToDate, isTrue);
          app.page.close();
        })();
      }
    });

    test('is old news also when the SBC was not heard between its end and the next update', _with((app) {
      app.press();
      app.box
        ..slow = const Duration(seconds: 1)
        ..breakOff('start_failed');
      while (app.run!.running) {
        app.async.elapse(const Duration(milliseconds: 100));
      }
      app.box.off = true;
      app.wait(30);
      expect(app.problem, BoxProblem.startFailed);
      app.box
        ..off = false
        ..startedAt = app.box.startedAt! + 600
        ..finish();
      unawaited(app.page.read());
      app.wait(3);
      expect(app.run, isNull);
    }));

    test('is not told of another SBC at the same address', () {
      for (final done in [true, false]) {
        _with((app) {
          app.press();
          done ? app.box.finish() : app.box.breakOff('start_failed');
          app.wait();
          unawaited(app.page.open());
          app.settle();
          expect(app.run!.running, isFalse);
          app.box
            ..installer = 'idle'
            ..step = app.box.failure = null
            ..startedAt = null;
          app.wait(5);
          expect(app.run, isNull);
          app.page.close();
        })();
      }
    });

    test('stays when AlpacaBridge itself was the reason, until that one is another', _with((app) {
      app.press();
      app.box.updater = 'failed';
      app.wait();
      expect(app.problem, BoxProblem.bridgeUpdateFailed);
      unawaited(app.page.open());
      app.wait(60);
      expect(app.problem, BoxProblem.bridgeUpdateFailed);
      app.box
        ..updater = 'succeeded'
        ..versions[SuiteStatus.bridge] = '7.2.0'
        ..newerBridge = false;
      app.wait(5);
      expect(app.run, isNull);
      app.page.close();
    }, box: _old));

    test('is no news any more when an SBC that went silent answers again', _with((app) {
      app.box.losesAnswer = true;
      app.press();
      app.box.off = true;
      app.wait(4 * 60);
      expect(app.problem, BoxProblem.noAnswer);
      expect(app.run!.trouble!.failed, isTrue);
      app.box
        ..off = false
        ..installer = 'idle'
        ..startedAt = null;
      unawaited(app.page.read());
      app.settle();
      expect(app.run, isNull);
    }));

    test('is forgotten once it was read, but not a failure', () {
      for (final (use, back) in [(null, false), (null, true), (RigUse.busy, false)]) {
        _with((app) {
          unawaited(app.page.open());
          app.box.rigUse = use;
          app.press();
          back ? app.box.breakOff('start_failed') : app.box.finish();
          app.wait();
          expect(app.run!.running, isFalse);
          app.page.close();
          expect(app.run, back ? isNotNull : isNull);
        })();
      }
    });
  });

  group('a rig that is away', () {
    test('for an update that another device started is not lost, however long it takes', _with((app) {
      app.box
        ..installer = 'running'
        ..step = 'download'
        ..rigUp = false;
      app.lose();
      expect(app.away, RigAway.updates);
      app.wait(3600);
      expect(app.away, RigAway.updates);
      // AlpacaBridge restarts.
      app.box.off = true;
      app.wait(14 * 60);
      expect(app.away, RigAway.updates);
      expect(app.run!.silent, isTrue);
      app.box
        ..off = false
        ..finish();
      app.wait();
      expect(app.away, RigAway.updates, reason: 'its link needs a moment');
      app.comeBack();
      expect(app.away, isNull);
      expect(app.box.told, ['suite/check'], reason: 'AlpacaBridge forgot the last one');
    }));

    test('is lost when its SBC stays silent for longer than any update takes, until it answers', _with((app) {
      app.press();
      app.wait();
      app.box.off = true;
      app.lose();
      app.wait(14 * 60);
      expect(app.away, RigAway.updates);
      app.wait(70);
      expect(app.away, isNull);
      expect(app.run!.running, isTrue, reason: 'it still asks');
      expect(app.run!.lost, isTrue);
      app.box.off = false;
      app.wait(10);
      expect(app.away, RigAway.updates);
      expect(app.run!.lost, isFalse);
    }));

    test('without an update is lost at once, or after seconds when its SBC says nothing', _with((app) {
      app.lose();
      expect(app.away, isNull);
      app.comeBack();
      app.box.slow = const Duration(seconds: 30);
      app.lose();
      expect(app.away, RigAway.asks);
      app.wait(3);
      expect(app.away, RigAway.asks);
      app.wait();
      expect(app.away, isNull);
    }));

    test('is lost when it does not come back after an update', _with((app) {
      app.press();
      app.wait();
      app.lose();
      app.box
        ..finish()
        ..rigUp = false;
      app.wait(50);
      expect(app.away, RigAway.updates);
      app.wait(20);
      expect(app.away, isNull);
    }));

    test('is not lost while Ara Server asks another device whether this one may take over', () {
      // Each try to connect comes up to 10 s after the last one, and the other
      // device may take 30 s to say nothing.
      for (var away = 60; away < 70; away++) {
        fakeAsync((async) {
          final box = FakeBox.rig();
          var up = true;
          var asks = Duration.zero;
          var frames = StreamController<dynamic>();
          final socket = WsEventStream(
            _rig,
            claimSession: () async {
              if (!up) throw const SocketException('refused');
              await Future<void>.delayed(asks);
              return null;
            },
            connect: (_, _) {
              frames = StreamController<dynamic>();
              up ? frames.add('{"resumed":false}') : unawaited(frames.close());
              return WsSocket(stream: frames.stream, send: (_) {}, close: () async {});
            },
          );
          final app = _App(async, box, socket: socket);
          expect(socket.connectionState, WsConnectionState.connected);
          box
            ..installer = 'running'
            ..step = 'prepare'
            ..rigUp = false;
          up = false;
          unawaited(frames.close());
          app.wait(away);
          up = true;
          asks = const Duration(seconds: 30);
          app.wait(1);
          box.finish();
          for (var s = 0; s < 60 && socket.connectionState != WsConnectionState.connected; s++) {
            expect(app.away, RigAway.updates, reason: 'away for $away s, $s s after the end');
            app.wait(1);
          }
          expect(socket.connectionState, WsConnectionState.connected);
          app.settle();
          expect(app.away, isNull);
          app.close();
          unawaited(socket.dispose());
          async.elapse(const Duration(minutes: 16));
        });
      }
    });

    test('waits for the answer that is already on its way', _with((app) {
      app.box
        ..installer = 'running'
        ..slow = const Duration(seconds: 1);
      unawaited(app.page.read());
      app.settle();
      app.lose();
      expect(app.away, RigAway.asks);
      app.wait();
      expect(app.away, RigAway.updates);
    }));

    test('says its versions again once it is back', _with((app) {
      app.lose();
      final before = app.askedVersions;
      app.comeBack();
      expect(app.askedVersions, before + 1);
    }));

    test('is not asked for when another device took it over', _with((app) {
      app.box.slow = const Duration(seconds: 2);
      app.link(WsConnectionState.takenOver);
      expect(app.away, isNull);
    }));

    test('is lost at once when the old versions did not come back either', _with((app) {
      app.press();
      app.wait();
      app.lose();
      app.box.breakOff('start_failed', back: 'failed');
      app.wait();
      expect(app.away, isNull);
      expect(app.software.putBack, PutBack.failed);
    }));

    test('is lost when another Alpaca server answers at its address, and gets no update', _with((app) {
      app.box
        ..foreign = true
        ..newerBridge = true;
      app.lose();
      expect(app.away, isNull);
      expect(app.software.trouble!.problem, BoxProblem.noAnswer);
      app.comeBack();
      expect(app.box.told, isEmpty);
    }));

    test('is found to be updating by a device that is switched on in the middle of it', () => fakeAsync((async) {
      final box = FakeBox.rig()
        ..installer = 'running'
        ..rigUp = false;
      final app = _App(async, box, connected: false);
      app.link(WsConnectionState.connecting);
      expect(app.away, isNull);
      app.lose();
      expect(app.away, RigAway.updates);
      app.close();
      async.elapse(const Duration(minutes: 16));
    }));
  });

  group('what the SBC says', () {
    test('of the rig before never shows for the next one, however late it comes', () => fakeAsync((async) {
      final next = FakeBox.rig()..versions[SuiteStatus.bridge] = '6.9.9';
      final app = _App(async, FakeBox.rig(), next: next);
      final seen = <String?>{};
      app.box.slow = const Duration(seconds: 3);
      unawaited(app.page.read());
      app.settle();
      app.container.listen(softwareProvider, (_, now) => seen.add(now.suite?.parts[SuiteStatus.bridge]?.installed));
      app.switchRig();
      app.wait(10);
      expect(seen, {null, '6.9.9'});
      app.close();
      async.elapse(const Duration(minutes: 16));
    }));

    test('counts until two answers in a row are lost, as long as Ara Server answers', _with((app) {
      unawaited(app.page.open());
      app.settle();
      app.box.off = true;
      app.wait(5);
      expect(app.software.trouble, isNull);
      app.wait(5);
      expect(app.software.trouble!.problem, BoxProblem.noAnswer);
      app.box.off = false;
      app.wait(5);
      expect(app.software.trouble, isNull);
      app.box.off = true;
      app.lose();
      expect(app.software.trouble!.problem, BoxProblem.noAnswer, reason: 'neither of the two answers');
      app.page.close();
    }));

    test('of a rig that it can not ask is not taken for a rig that works', _with((app) {
      // To AlpacaBridge an Ara Server that says nothing clear is a busy one.
      app.box
        ..blocked = 'busy'
        ..rigUse = RigUse.unclear;
      unawaited(app.page.read());
      app.settle();
      expect(app.software.blocked!.problem, BoxProblem.rigUnclear);
    }));
  });

  group('looking for updates', () {
    void met(FakeBox box, void Function(_App app) body, {UpdateCheckLog? log, DateTime? now}) =>
        fakeAsync((async) {
          final app = _App(async, box, log: log, connected: false);
          if (now != null) app.now = now;
          app.comeBack();
          body(app);
          app.close();
          async.elapse(const Duration(minutes: 16));
        });

    test('happens by itself once a day for an SBC, also over two starts of the app', () {
      final box = FakeBox.rig();
      final log = UpdateCheckLog();
      met(box, log: log, (app) {
        expect(box.told, ['suite/check']);
        expect(app.software.wantsUpdate, isTrue);
        app.wait(3 * 3600);
      });
      expect(box.told, ['suite/check'], reason: 'never on a timer');
      box.checkedAt = null; // it was switched off meanwhile
      met(box, log: log, (_) {});
      expect(box.told, ['suite/check']);
      met(box, log: log, now: DateTime.now().add(const Duration(days: 1, minutes: 1)), (_) {});
      expect(box.told, ['suite/check', 'suite/check']);
    });

    test('is left out when the SBC looked today, and never disturbs a rig in use', () {
      final today = FakeBox.rig()
        ..checkedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 3600;
      met(today, (app) => expect(app.software.wantsUpdate, isTrue));
      expect(today.told, isEmpty);
      for (final use in [RigUse.busy, RigUse.busyOther, RigUse.tracking, RigUse.unclear, RigUse.nobody]) {
        final box = FakeBox.rig()..rigUse = use;
        met(box, (_) {});
        expect(box.told, isEmpty, reason: '$use');
      }
      final slews = FakeBox.rig()..bridgeBusy = 'EQ6-R is slewing.';
      met(slews, (_) {});
      expect(slews.told, isEmpty);
    });

    test('a clock of the SBC that was in the future is no reason to believe it looked', () {
      final box = FakeBox.rig()
        ..checkedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 7200;
      met(box, (_) => expect(box.told, ['suite/check']));
    });

    test('at a dark site finds nothing, and is not tried again by itself', () {
      final box = FakeBox.rig()..checkCode = 'no_internet';
      met(box, (app) {
        expect(app.software.wantsUpdate, isFalse);
        expect(app.software.checkTrouble!.problem, BoxProblem.noInternet);
        expect(app.software.suite!.upToDate, isFalse);
        app.wait(3600);
      });
      expect(box.told, ['suite/check']);
    });

    test('happens when the page opens, unless the SBC looked today, and on Check again', _with((app) {
      unawaited(app.page.open());
      app.settle();
      expect(app.box.told, isEmpty);
      unawaited(app.page.check());
      app.settle();
      expect(app.box.told, ['suite/check']);
      app.page.close();
      app.box.checkedAt = null;
      unawaited(app.page.open());
      app.settle();
      expect(app.box.told, ['suite/check', 'suite/check']);
      app.page.close();
    }));

    test('happens again on an open page when AlpacaBridge has forgotten the last one, and that is not called switched off', _with((app) {
      unawaited(app.page.open());
      app.settle();
      expect(app.box.told, isEmpty);
      app.box
        ..checkedAt = null
        ..slowCheck = const Duration(seconds: 3);
      app.wait(5);
      expect(app.software.checkedAt, isNull);
      expect(app.software.checking, isTrue);
      expect(app.software.neverLooks, isFalse);
      app.wait(60);
      expect(app.box.told, ['suite/check']);
      expect(app.software.wantsUpdate, isTrue);
      app.page.close();
      app.box.checkedAt = null;
      app.wait(60);
      expect(app.box.told, ['suite/check'], reason: 'nobody reads the page');
    }));

    test('goes by the last look at everything, not by the one at AlpacaBridge alone', () {
      for (final knows in [true, false]) {
        _with((app) {
          app.box
            ..checkedAt = null
            ..bridgeCheckedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 3600;
          unawaited(app.page.open());
          app.settle();
          expect(app.box.told, knows ? ['suite/check'] : isEmpty);
          app.page.close();
        }, box: () => FakeBox.rig(knowsSuite: knows))();
      }
    });

    test('an SBC on which looking is switched off is not said to be up to date', () {
      final box = FakeBox.rig()
        ..neverLooks = true
        ..checkedAt = null;
      met(box, (app) {
        expect(app.software.neverLooks, isTrue);
        expect(app.software.suite!.upToDate, isFalse);
      });
    });

    test('a newer AlpacaBridge is enough for the dot when it can not say more yet', () {
      met(_old(), (app) => expect(app.software.wantsUpdate, isTrue));
      met(FakeBox.rig(knowsSuite: false), (app) => expect(app.software.wantsUpdate, isFalse));
    });
  });

  test('the log of checks is kept in a file, for each SBC by itself', () async {
    final folder = Directory.systemTemp.createTempSync('ara-update-checks');
    final before = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Disk(folder.path);
    addTearDown(() {
      PathProviderPlatform.instance = before;
      folder.deleteSync(recursive: true);
    });
    final now = DateTime.utc(2026, 12, 25, 20);
    expect(await UpdateCheckLog().mayLook('one', now), isTrue);
    expect(await UpdateCheckLog().mayLook('one', now.add(const Duration(hours: 23))), isFalse);
    expect(await UpdateCheckLog().mayLook('two', now), isTrue);
    expect(await UpdateCheckLog().mayLook('one', now.add(const Duration(hours: 25))), isTrue);
    File('${folder.path}/update_checks.json').writeAsStringSync('broken');
    expect(await UpdateCheckLog().mayLook('one', now), isTrue);
  });
}
