import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/box_api.dart';
import 'package:openastroara/services/last_rig_service.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/box_state.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/server_state.dart';

import '../helpers/fake_box.dart';

const _host = '192.0.2.7';
const _box = FoundBox(_host, name: 'OpenAstro-65CD');

/// How long an Ara Server that is still starting refuses too, in seconds.
const _startTime = 31;

class _LastRig extends LastRigService {
  _LastRig([this.rig]);
  LastRig? rig;
  @override
  Future<LastRig?> load() async => rig;
  @override
  Future<void> save(LastRig rig) async => this.rig = rig;
}

class _Servers extends SavedServerService {
  final all = <AraServer>[];
  @override
  Future<List<AraServer>> loadAll() async => [...all];
  @override
  Future<void> add(AraServer server) async => all.add(server);
}

/// One session of the app beside [box], in fake time.
class _App {
  _App(this.async, this.box, {LastRig? lastRig}) : last = _LastRig(lastRig) {
    container = ProviderContainer(
      overrides: [
        ...box.overrides(_host).cast(),
        lastRigServiceProvider.overrideWithValue(last),
        savedServerServiceProvider.overrideWithValue(_Servers()),
      ],
    );
  }

  final FakeAsync async;
  final FakeBox box;
  final _LastRig last;
  late final ProviderContainer container;

  BoxSetupsNotifier get setups => container.read(boxSetupsProvider.notifier);
  BoxSetup get setup => container.read(boxSetupsProvider)[_host]!;
  BoxProblem? get problem => setup.trouble?.problem;

  /// What the picker of rigs lists after [time].
  List<String> found([Duration time = const Duration(seconds: 1)]) {
    container.listen(newBoxesProvider, (_, _) {});
    async.elapse(time);
    return [for (final b in container.read(newBoxesProvider)) b.label];
  }

  /// The person connected to the rig at [host] in this session.
  void useRig(String host) {
    container
        .read(savedServersProvider.notifier)
        .add(AraServer(hostname: host, port: 5555));
    settle();
  }

  /// The person opens "Set up a new SBC".
  void askForNew() {
    container.listen(newBoxesProvider, (_, _) {});
    container.read(newBoxesProvider.notifier).lookEverywhere(true);
  }

  /// Until every answer is in: each takes a turn of the event loop.
  void settle() => async.elapse(const Duration(milliseconds: 1));

  void start() {
    setups.start(_box);
    settle();
  }

  void wait([int seconds = 2]) => async.elapse(Duration(seconds: seconds));
}

/// The body of a test: one [_App] in fake time.
void Function() _with(
  void Function(_App app) body, {
  FakeBox Function()? box,
  LastRig? lastRig,
}) =>
    () => fakeAsync((async) {
      final app = _App(async, box?.call() ?? FakeBox(), lastRig: lastRig);
      body(app);
      app.container.dispose();
      async.elapse(const Duration(minutes: 5));
    });

FakeBox _oldBox({bool newer = true}) =>
    FakeBox(knowsSuite: false, newerBridge: newer);

void main() {
  group('finding', () {
    test('a new SBC is listed by the name of its own Wi-Fi', _with((app) {
      expect(app.found(), ['OpenAstro-65CD']);
    }));

    test('an SBC without its own Wi-Fi is listed by its address', _with((app) {
      expect(app.found(), [_host]);
    }, box: () => FakeBox(hotspot: null)));

    test('an SBC that has Ara Server is no new one while the server is down', _with((app) {
      app.box.serverInstalled = true;
      expect(app.found(), isEmpty);
      // An install that runs or broke off still has to be reached.
      app.box.installer = 'running';
      expect(app.found(const Duration(seconds: 5)), ['OpenAstro-65CD']);
      app.box.installer = 'failed';
      expect(app.found(const Duration(seconds: 5)), ['OpenAstro-65CD']);
      app.box.installer = 'succeeded';
      expect(app.found(const Duration(seconds: 5)), isEmpty);
    }));

    test('an SBC that became a rig, or was switched off, leaves the list', _with((app) {
      expect(app.found(), hasLength(1));
      app.box.rigUp = true;
      expect(app.found(const Duration(seconds: 13)), isEmpty);
    }));

    test('a new SBC with an old AlpacaBridge shows at once to a new user', _with((app) {
      expect(app.found(), hasLength(1));
    }, box: _oldBox));

    test('a person who has a rig is not offered an SBC that may be that rig', _with((app) {
      const minutes = Duration(minutes: 5);
      expect(app.found(minutes), isEmpty, reason: 'its AlpacaBridge is too old to say');
      app.box
        ..knowsSuite = true
        ..serverInstalled = true
        ..installer = 'failed';
      expect(app.found(minutes), isEmpty, reason: 'an old failure, on a rig that is down now');
      app.box.serverInstalled = false;
      expect(app.found(minutes), isEmpty, reason: 'it may be only half unpacked');
      app.box.installer = 'running';
      expect(app.found(minutes), isEmpty, reason: 'an update runs on it');
      app.box.installer = 'idle';
      expect(app.found(const Duration(seconds: 5)), hasLength(1), reason: 'surely new');
    }, box: _oldBox, lastRig: const LastRig('openastro')));

    test('a person with a rig who asks for a new SBC sees it once a rig would have started', _with((app) {
      app.askForNew();
      expect(app.found(const Duration(seconds: 28)), isEmpty);
      expect(app.found(const Duration(seconds: 12)), hasLength(1));
    }, box: _oldBox, lastRig: const LastRig('openastro')));

    test('a rig of this session is never offered as new, also when the person asks for one', _with((app) {
      app.useRig(_host);
      expect(app.found(const Duration(minutes: 5)), isEmpty);
      app.askForNew();
      expect(app.found(const Duration(minutes: 5)), isEmpty);
      app.box.hotspot = null;
      expect(app.found(const Duration(minutes: 5)), isEmpty, reason: 'known by its address alone');
      app.box
        ..knowsSuite = true
        ..serverInstalled = true
        ..installer = 'failed';
      expect(app.found(const Duration(minutes: 5)), isEmpty);
    }, box: _oldBox));

    test('a rig of this session is not offered under its second address', _with((app) {
      app.box.addresses.add('192.0.2.8');
      app.useRig('192.0.2.8');
      app.askForNew();
      expect(app.found(const Duration(minutes: 5)), isEmpty);
      app.box.addresses.remove('192.0.2.8');
      expect(app.found(const Duration(seconds: 5)), hasLength(1), reason: 'another SBC than that rig');
    }, box: _oldBox));

    test('an SBC that says it has no Ara Server is new, also at the address of a rig', _with((app) {
      // Its card was written anew, or it is another SBC on its own Wi-Fi.
      app.useRig(_host);
      expect(app.found(), hasLength(1));
    }));

    test('a set-up that did not work stays in reach beside another rig', _with((app) {
      app.useRig('192.0.2.50');
      app.box.knowsSuite = false;
      app.start();
      app.wait(_startTime);
      expect(app.setup.trouble!.failed, isFalse, reason: 'refused, nothing changed');
      expect(app.found(), hasLength(1));

      app.box.knowsSuite = true;
      app.start();
      app.box
        ..serverInstalled = true
        ..installer = 'failed'
        ..failure = 'start_failed';
      app.wait();
      expect(app.problem, BoxProblem.startFailed);
      expect(app.found(const Duration(seconds: 5)), hasLength(1));
    }));

    test('one SBC on the cable and on its own Wi-Fi is listed once', _with((app) {
      app.box.addresses.add('192.0.2.8');
      app.askForNew();
      expect(app.found(const Duration(seconds: 5)), ['OpenAstro-65CD']);
    }));

    test('an error that nobody foresaw does not stop the search', _with((app) {
      app.box.clientIsOdd = true;
      expect(app.found(), isEmpty);
      expect(app.found(const Duration(seconds: 5)), hasLength(1));
    }));
  });

  group('setting up', () {
    test('Start checks, installs, shows each step, and ends at the new rig', _with((app) {
      app.setups.open(_box);
      app.settle();
      expect(app.setup.stage, BoxStage.ready);
      expect(app.box.told, isEmpty, reason: 'opening the page changes nothing');

      app.start();
      expect(app.box.told, ['suite/check', 'suite/install']);
      expect(app.setup.bridgeFirst, isFalse);
      for (final step in SuiteStep.values) {
        app.box.step = step.name;
        app.wait();
        expect(app.setup.running, isTrue);
        expect(app.setup.step, step);
      }
      app.box.installer = 'succeeded';
      app.wait(4);
      expect(app.setup.running, isTrue, reason: 'Ara Server does not answer yet');
      app.box.rigUp = true;
      app.wait();
      expect(app.setup.stage, BoxStage.done);
      expect(app.setup.server, const AraServer(hostname: _host, port: 5555));
      expect(app.box.told, ['suite/check', 'suite/install']);
    }));

    test('a wrong clock is set before anything else', _with((app) {
      app.box
        ..clockKept = false
        ..clockOff = const Duration(days: -400);
      app.start();
      expect(app.box.told.first, 'synctime');
      expect(
        app.box.clockSet,
        closeTo(DateTime.now().millisecondsSinceEpoch ~/ 1000, 5),
      );
      expect(app.setup.running, isTrue);
    }));

    test('an SBC in use, or whose mount tracks, keeps even its wrong clock', _with((app) {
      app.box
        ..clockKept = false
        ..clockOff = const Duration(hours: 1);
      for (final problem in [BoxProblem.busy, BoxProblem.tracking]) {
        app.box.blocked = problem.code;
        app.start();
        expect(app.problem, problem);
        expect(app.setup.trouble!.failed, isFalse);
        expect(app.box.told, isEmpty);
      }
      app.box.blocked = null;
      app.start();
      expect(app.box.told, ['synctime', 'suite/check', 'suite/install']);
    }));

    test('a clock that is right, or that the internet keeps, is left alone', _with((app) {
      app.box.clockKept = false;
      app.start();
      expect(app.box.told, isNot(contains('synctime')));
      app.box
        ..installer = 'idle'
        ..clockKept = true
        ..clockOff = const Duration(days: 1);
      app.wait();
      expect(app.setup.stage, BoxStage.failed);
      app.start();
      expect(app.box.told, isNot(contains('synctime')));
    }));

    test('a clock that cannot be set leaves the word to the SBC', _with((app) {
      app.box
        ..clockKept = false
        ..clockOff = const Duration(days: -400)
        ..clockRefused = true
        ..blocked = 'clock_wrong';
      app.start();
      expect(app.problem, BoxProblem.clockWrong);
      expect(app.box.told, ['synctime', 'suite/check']);
    }));

    test('an old AlpacaBridge is updated first, and its restart is waited for', _with((app) {
      app.setups.open(_box);
      app.settle();
      expect(app.setup.bridgeFirst, isTrue);
      app.start();
      app.wait(_startTime - 4);
      expect(app.box.told, isEmpty, reason: 'its Ara Server may only be starting');
      app.wait(4);
      expect(app.box.told, ['update/check', 'update/install']);
      expect(app.setup.updatingBridge, isTrue);

      app.box.off = true;
      app.wait(6);
      expect(app.setup.running, isTrue);
      expect(app.setup.silent, isTrue);

      // Up again with the new version, while its installer still finishes.
      app.box
        ..off = false
        ..knowsSuite = true;
      app.wait(4);
      expect(app.setup.updatingBridge, isTrue);
      expect(app.setup.silent, isFalse);
      app.box.updater = 'succeeded';
      app.wait();
      expect(app.box.told, [
        'update/check',
        'update/install',
        'suite/check',
        'suite/install',
      ]);
      expect(app.setup.updatingBridge, isFalse);
      expect(app.setup.bridgeFirst, isTrue, reason: 'step 2 of 2');
    }, box: _oldBox));

    test('an answer that gets lost right after the update does not read as if nothing was changed', _with((app) {
      app.setups.open(_box);
      app.settle();
      app.start();
      app.wait(_startTime);
      app.box
        ..knowsSuite = true
        ..losesSuite = 2 // the first one ends the wait for AlpacaBridge
        ..updater = 'succeeded';
      app.wait();
      expect(app.box.told, ['update/check', 'update/install']);
      expect(app.problem, BoxProblem.noAnswer);
      expect(app.setup.trouble!.failed, isTrue);
    }, box: _oldBox));

    test('an old AlpacaBridge with no newer one says so and changes nothing', _with((app) {
      app.start();
      app.wait(_startTime);
      expect(app.problem, BoxProblem.bridgeTooOld);
      expect(app.setup.trouble!.failed, isFalse);
      expect(app.box.told, ['update/check']);
    }, box: () => _oldBox(newer: false)));

    test('a page that opens on a rig with an old AlpacaBridge ends at that rig', _with((app) {
      app.box.rigUp = true;
      app.setups.open(_box);
      app.settle();
      expect(app.setup.stage, BoxStage.done);
      expect(app.setup.server, const AraServer(hostname: _host, port: 5555));
      expect(app.box.told, isEmpty);
    }, box: _oldBox));

    test('Start changes nothing on a rig that answers late, also when one answer gets lost', _with((app) {
      app.box
        ..clockKept = false
        ..clockOff = const Duration(hours: 1);
      app.setups.open(_box);
      app.settle();
      expect(app.setup.stage, BoxStage.ready);
      app.box
        ..rigUp = true
        ..rigMisses = 1;
      app.start();
      expect(app.box.told, isEmpty);
      expect(app.setup.stage, BoxStage.done);
    }, box: _oldBox));

    test('an AlpacaBridge that did not update says so', _with((app) {
      app.start();
      app.wait(_startTime);
      app.box.updater = 'failed';
      app.wait();
      expect(app.problem, BoxProblem.bridgeUpdateFailed);
      app.box.updater = 'succeeded';
      app.box.newerBridge = false;
      app.start();
      app.wait(_startTime);
      expect(app.problem, BoxProblem.bridgeTooOld);
    }, box: _oldBox));

    test('a package that is not on the download server stops it before the install', _with((app) {
      app.box.blocked = 'not_on_server';
      app.start();
      expect(app.problem, BoxProblem.notOnServer);
      expect(app.setup.trouble!.failed, isFalse);
      expect(app.box.told, ['suite/check']);
    }));

    test('a check that could not reach the download server says so', _with((app) {
      app.box.checkError = 'curl: (28) timeout';
      app.start();
      expect(app.problem, BoxProblem.serverUnreachable);
      expect(app.box.told, ['suite/check']);
    }));

    test('a failed install gives the reason, and Try again starts it again', _with((app) {
      app.start();
      app.box
        ..installer = 'failed'
        ..failure = 'not_enough_space';
      app.wait();
      expect(app.problem, BoxProblem.notEnoughSpace);
      expect(app.setup.trouble!.failed, isTrue);
      app.setups.tryAgain(_box);
      app.settle();
      expect(app.setup.running, isTrue);
      expect(app.box.told.where((t) => t == 'suite/install'), hasLength(2));
    }));

    test('a box that lost the run in a power cut reads as interrupted', _with((app) {
      app.start();
      app.box.off = true;
      app.wait(30);
      app.box
        ..off = false
        ..installer = 'idle';
      app.wait();
      expect(app.problem, BoxProblem.interrupted);
    }));

    test('a press whose answer got lost is followed, not pressed again', _with((app) {
      app.box.losesAnswer = true;
      app.start();
      app.box.step = 'download';
      app.wait();
      expect(app.setup.running, isTrue);
      expect(app.setup.step, SuiteStep.download);
      expect(app.box.told, ['suite/check', 'suite/install']);
    }));

    test('an SBC that stays silent is given up after some minutes, not before', _with((app) {
      app.box.losesAnswer = true;
      app.start();
      app.box.off = true;
      app.wait(170);
      expect(app.setup.running, isTrue);
      app.wait(12);
      expect(app.problem, BoxProblem.noAnswer);
      expect(app.setup.trouble!.failed, isTrue);
    }));

    test('an SBC that was silent when the page opened is read first, not installed', _with((app) {
      app.box.off = true;
      app.setups.open(_box);
      app.settle();
      expect(app.problem, BoxProblem.noAnswer);
      app.box.off = false;
      app.setups.tryAgain(_box);
      app.settle();
      expect(app.setup.stage, BoxStage.ready);
      expect(app.box.told, isEmpty);
    }));

    test('everything installed already goes straight to the rig', _with((app) {
      app.box
        ..serverInstalled = true
        ..guiderInstalled = true
        ..blocked = 'nothing_missing';
      app.start();
      expect(app.setup.running, isTrue);
      app.box.rigUp = true;
      app.wait();
      expect(app.setup.stage, BoxStage.done);
      expect(app.box.told, ['suite/check']);
    }));

    test('a page that opens on an SBC with everything installed asks for the rig', _with((app) {
      app.box
        ..serverInstalled = true
        ..guiderInstalled = true;
      app.setups.open(_box);
      app.settle();
      expect(app.setup.running, isTrue);
      expect(app.setup.parts, isEmpty);
      app.box.rigUp = true;
      app.wait();
      expect(app.setup.stage, BoxStage.done);
      expect(app.box.told, isEmpty);
    }));

    test('an SBC whose AlpacaBridge has no installer says so', _with((app) {
      app.box.installer = 'unavailable';
      app.start();
      expect(app.problem, BoxProblem.cannotInstall);
      expect(app.box.told, ['suite/check']);
    }));

    test('an error that nobody foresaw ends the set-up instead of leaving it at a step', _with((app) {
      app.start();
      app.box
        ..installer = 'succeeded'
        ..rigUp = true
        ..rigIsOdd = true;
      app.wait();
      expect(app.problem, BoxProblem.internal);
      expect(app.setup.trouble!.failed, isTrue);
    }));

    test('an Ara Server that never answers is said, not waited for all night', _with((app) {
      app.start();
      app.box.installer = 'succeeded';
      app.wait(200);
      expect(app.problem, BoxProblem.araSilent);
    }));
  });

  group('coming back', () {
    test('the set-up runs on while its page is closed', _with((app) {
      app.start();
      app.box.step = 'download';
      app.wait();
      app.setups.open(_box);
      app.settle();
      expect(app.setup.step, SuiteStep.download);
      expect(app.box.told, ['suite/check', 'suite/install']);
    }));

    test('a late answer for a page that opened twice does not hide the running install', _with((app) {
      app.box.slow = const Duration(seconds: 1);
      app.setups.open(_box);
      app.settle();
      // It would come between two questions of the running set-up.
      app.box.slow = const Duration(milliseconds: 4500);
      app.setups.open(_box);
      app.wait();
      expect(app.setup.stage, BoxStage.ready);
      app.box.slow = Duration.zero;
      app.start();
      expect(app.setup.running, isTrue);
      app.wait(3);
      expect(app.setup.running, isTrue);
    }));

    test('after a restart of the app the SBC itself says that it installs', _with((app) {
      app.box
        ..installer = 'running'
        ..step = 'install';
      app.setups.open(_box);
      app.wait();
      expect(app.setup.running, isTrue);
      expect(app.setup.step, SuiteStep.install);
      app.box
        ..installer = 'succeeded'
        ..rigUp = true;
      app.wait();
      expect(app.setup.stage, BoxStage.done);
      expect(app.box.told, isEmpty);
    }));

    test('after a restart of the app an AlpacaBridge update is followed, and then Start waits', _with((app) {
      app.box.updater = 'running';
      app.setups.open(_box);
      app.wait();
      expect(app.setup.updatingBridge, isTrue);
      app.box
        ..updater = 'succeeded'
        ..knowsSuite = true;
      app.wait();
      expect(app.setup.stage, BoxStage.ready);
      expect(app.setup.bridgeFirst, isFalse);
      expect(app.box.told, isEmpty, reason: 'nobody pressed Start in this session');
    }, box: _oldBox));

    test('the reason of an install that broke off is still there', _with((app) {
      app.box
        ..installer = 'failed'
        ..failure = 'interrupted';
      app.setups.open(_box);
      app.settle();
      expect(app.problem, BoxProblem.interrupted);
    }));
  });

  test('the new rig is picked as any other: kept, remembered, and through its profile', _with((app) {
    app.container.read(profileGatePassedProvider.notifier).pass();
    app.container.read(offlineModeProvider.notifier).enter();
    app.container.read(serverChooserRequestedProvider.notifier).request();
    app.start();
    app.box
      ..installer = 'succeeded'
      ..rigUp = true;
    app.wait();
    app.setups.connect(_box);
    app.settle();
    final rig = app.container.read(activeServerProvider)!;
    expect((rig.hostname, rig.port, rig.mdnsName, rig.uuid), (_host, 5555, 'openastro', 'new-rig'));
    expect(app.last.rig, const LastRig('openastro', uuid: 'new-rig'));
    expect(app.container.read(profileGatePassedProvider), isFalse);
    expect(app.container.read(offlineModeProvider), isFalse);
    expect(app.container.read(serverChooserRequestedProvider), isFalse);
    expect(app.container.read(boxSetupsProvider), isEmpty);
  }));
}
