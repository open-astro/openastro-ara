import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/server.dart';
import '../services/box_api.dart';
import '../services/last_rig_service.dart';
import '../services/server_api.dart';
import '../services/server_discovery_service.dart';
import 'launch_gate_state.dart';
import 'saved_server_state.dart';
import 'server_state.dart';

/// Finding an SBC that has AlpacaBridge and no Ara Server yet, and setting it
/// up. Both looks, and every screen, read it from here.

/// Builds a [BoxClient] for an SBC's address. Overridable in tests.
final boxClientProvider = Provider<BoxClient Function(String host)>(
  (ref) => BoxApi.new,
);

/// Asks a freshly installed Ara Server who it is. Overridable in tests.
final newRigInfoProvider = Provider<Future<ServerInfo> Function(AraServer)>(
  (ref) => (server) => ServerApi(server).getInfo(),
);

/// An SBC by its address, with [name] when it has one of its own.
@immutable
class FoundBox {
  const FoundBox(this.host, {this.name});
  final String host;
  final String? name;

  String get label => name ?? host;

  @override
  bool operator ==(Object other) =>
      other is FoundBox && other.host == host && other.name == name;
  @override
  int get hashCode => Object.hash(host, name);
}

/// The SBCs on this network that wait to be set up. It looks for as long as
/// somebody watches it, again and again: an SBC may be switched on only now.
final newBoxesProvider =
    NotifierProvider.autoDispose<NewBoxesNotifier, List<FoundBox>>(
      NewBoxesNotifier.new,
    );

class NewBoxesNotifier extends Notifier<List<FoundBox>> {
  static const _every = Duration(seconds: 4);

  /// How long an Ara Server may take to come up after its AlpacaBridge. A
  /// person who has a rig is not offered that rig as new while it starts.
  static const _startTime = Duration(seconds: 30);

  final _found = <String, ({FoundBox? box, int round, int first})>{};
  StreamSubscription<BridgeHost>? _search;
  var _round = 0;
  var _everywhere = false;

  @override
  List<FoundBox> build() {
    final timer = Timer.periodic(_every, (_) => _look());
    ref.onDispose(() {
      timer.cancel();
      unawaited(_search?.cancel());
    });
    scheduleMicrotask(_look);
    return const [];
  }

  /// The person asks for a new SBC ([on]): every address of the network is
  /// asked, also where a rig answered, and every find counts at once.
  void lookEverywhere(bool on) {
    if (on == _everywhere) return;
    _everywhere = on;
    if (!on) return;
    unawaited(_search?.cancel());
    _search = null;
    _look();
  }

  void _look() {
    if (!ref.mounted || _search != null) return;
    _round++;
    final asked = <Future<void>>[];
    late final StreamSubscription<BridgeHost> search;
    _search = search = ref
        .read(discoveryServiceProvider)
        .discoverNewSbcs(known: [..._found.keys], everyHost: _everywhere)
        .listen(
          (bridge) => asked.add(_meet(bridge.host)),
          onDone: () async {
            await Future.wait(asked);
            // [lookEverywhere] may have started the next one meanwhile.
            if (!ref.mounted || _search != search) return;
            _search = null;
            // One that missed a round may only be busy; two, and it is gone.
            _found.removeWhere((_, seen) => _round - seen.round > 1);
            _tell();
          },
        );
  }

  /// Asks the SBC at [host] itself whether it waits to be set up.
  Future<void> _meet(String host) async {
    final client = ref.read(boxClientProvider)(host);
    try {
      final suite = await client.suite();
      final box = _found[host]?.box ?? FoundBox(host, name: await client.name());
      if (!ref.mounted) return;
      final first = _found[host]?.first ?? _round;
      // An AlpacaBridge that can't say what is installed may belong to a rig
      // whose Ara Server is still starting.
      final starting =
          suite == null &&
          !_everywhere &&
          _every * (_round - first) < _startTime &&
          await ref.read(lastRigProvider.future) != null;
      if (!ref.mounted) return;
      _found[host] = (
        box: (suite?.wantsSetUp ?? !starting) ? box : null,
        round: _round,
        first: first,
      );
      _tell();
    } on BoxTrouble {
      // It went away between two questions.
    } finally {
      client.close();
    }
  }

  void _tell() {
    final names = <String>{};
    final now = [
      for (final seen in _found.values)
        // One SBC on the cable and on its own Wi-Fi is one SBC.
        if (seen.box case final box? when names.add(box.label)) box,
    ];
    if (!listEquals(now, state)) state = now;
  }
}

/// How far the set-up of one SBC is.
enum BoxStage { asking, ready, running, done, failed }

@immutable
class BoxSetup {
  const BoxSetup(
    this.box,
    this.stage, {
    this.bridgeFirst = false,
    this.updatingBridge = false,
    this.step,
    this.silent = false,
    this.suite,
    this.trouble,
    this.unread = false,
    this.server,
    this.info,
  });

  final FoundBox box;
  final BoxStage stage;

  /// AlpacaBridge has to be updated before it can install Ara: two steps.
  final bool bridgeFirst;

  /// The first of those two runs now.
  final bool updatingBridge;

  /// Where the install is, once the SBC says so.
  final SuiteStep? step;

  /// The SBC does not answer right now; it may be starting again.
  final bool silent;

  final SuiteStatus? suite;
  final BoxTrouble? trouble;

  /// It failed before the person could see what is installed.
  final bool unread;

  /// The new rig, once its Ara Server answers.
  final AraServer? server;
  final ServerInfo? info;

  bool get running => stage == BoxStage.running;
}

/// The set-ups of this session, by the SBC's address. They run on when their
/// screen closes, so coming back shows them again; after a restart of the app
/// the SBC itself says that one runs.
final boxSetupsProvider =
    NotifierProvider<BoxSetupsNotifier, Map<String, BoxSetup>>(
      BoxSetupsNotifier.new,
    );

class BoxSetupsNotifier extends Notifier<Map<String, BoxSetup>> {
  static const _poll = Duration(seconds: 2);

  /// How often in a row an SBC may stay silent (it restarts AlpacaBridge, or
  /// somebody pulled its cable) before the app gives up: some 3 minutes.
  static const _patience = 90;

  final _pauses = <Timer>{};

  @override
  Map<String, BoxSetup> build() {
    ref.onDispose(() {
      for (final timer in _pauses) {
        timer.cancel();
      }
    });
    return const {};
  }

  void _set(BoxSetup setup) {
    if (ref.mounted) state = {...state, setup.box.host: setup};
  }

  /// Never ends once the app is gone.
  Future<void> _pause() {
    final over = Completer<void>();
    late final Timer timer;
    timer = Timer(_poll, () {
      _pauses.remove(timer);
      over.complete();
    });
    _pauses.add(timer);
    return over.future;
  }

  /// The set-up screen opened on [box]: read how it stands, and follow what
  /// already runs. Changes nothing on the SBC.
  Future<void> open(FoundBox box) async {
    if (state[box.host]?.running ?? false) return;
    _set(BoxSetup(box, BoxStage.asking));
    await _with(box, (client) async {
      var suite = await client.suite();
      if (suite == null && (await client.bridge()).running) {
        await _followBridge(box, client);
        suite = await client.suite();
      }
      if (suite?.running ?? false) return _followInstall(box, client);
      if (suite?.state == BoxInstallerState.failed) {
        throw suite!.failure ?? _brokeOff;
      }
      _set(
        BoxSetup(box, BoxStage.ready, bridgeFirst: suite == null, suite: suite),
      );
    });
  }

  /// After a failure: from where the person was.
  Future<void> tryAgain(FoundBox box) =>
      state[box.host]?.unread ?? true ? open(box) : start(box);

  /// Start: everything from the clock to a rig that answers.
  Future<void> start(FoundBox box) async {
    if (state[box.host]?.running ?? false) return;
    _set(BoxSetup(box, BoxStage.running));
    await _with(box, (client) async {
      var suite = await client.suite();
      if (suite != null && suite.running) return _followInstall(box, client);
      await _setClock(client);
      final bridgeFirst = suite == null;
      if (suite == null) {
        _set(
          BoxSetup(
            box,
            BoxStage.running,
            bridgeFirst: true,
            updatingBridge: true,
          ),
        );
        await _updateBridge(client);
        await _followBridge(box, client);
      }
      _set(
        BoxSetup(
          box,
          BoxStage.running,
          bridgeFirst: bridgeFirst,
          step: SuiteStep.check,
        ),
      );
      suite = await client.checkSuite();
      while (suite != null && suite.checking) {
        await _pause();
        suite = await client.suite();
      }
      if (suite == null) throw const BoxTrouble(BoxProblem.bridgeTooOld);
      if (suite.state == BoxInstallerState.unavailable) {
        throw const BoxTrouble(BoxProblem.cannotInstall);
      }
      if (!suite.running) {
        if (suite.blocked?.problem == BoxProblem.nothingMissing) {
          return _meetRig(box, bridgeFirst: bridgeFirst);
        }
        if (suite.blocked case final no?) throw no;
        if (suite.checkError != null) {
          throw const BoxTrouble(BoxProblem.serverUnreachable);
        }
        if (!suite.canInstall) throw const BoxTrouble(BoxProblem.internal);
        await _press(client.installSuite);
      }
      await _followInstall(box, client, bridgeFirst: bridgeFirst);
    });
  }

  static const _brokeOff = BoxTrouble(BoxProblem.interrupted, failed: true);

  Future<void> _with(
    FoundBox box,
    Future<void> Function(BoxClient client) work,
  ) async {
    final client = ref.read(boxClientProvider)(box.host);
    try {
      await work(client);
    } on BoxTrouble catch (trouble) {
      if (!ref.mounted) return;
      final was = state[box.host];
      _set(
        BoxSetup(
          box,
          BoxStage.failed,
          bridgeFirst: was?.bridgeFirst ?? false,
          trouble: trouble,
          unread: was?.stage == BoxStage.asking && !trouble.failed,
        ),
      );
    } finally {
      client.close();
    }
  }

  /// The download server's certificate and package list are dated: with a wrong
  /// clock the SBC refuses both. This device's time is right enough; a clock
  /// that the internet keeps is left alone.
  Future<void> _setClock(BoxClient client) async {
    if (await client.clockKept()) return;
    final clock = await client.clock();
    if (clock != null &&
        clock.difference(DateTime.now()).abs() < const Duration(minutes: 1)) {
      return;
    }
    try {
      await client.setClock(DateTime.now());
    } on BoxTrouble {
      // It then says `clock_wrong` itself, if it matters.
    }
  }

  Future<void> _updateBridge(BoxClient client) async {
    var update = await client.checkBridge();
    while (update.checking) {
      await _pause();
      update = await client.bridge();
    }
    if (update.running) return;
    if (update.checkError != null) {
      throw const BoxTrouble(BoxProblem.serverUnreachable);
    }
    if (!update.available) throw const BoxTrouble(BoxProblem.bridgeTooOld);
    await _press(client.updateBridge);
  }

  /// The answer to a press can get lost while its work begins; what follows
  /// asks the SBC whether it runs.
  static Future<void> _press(Future<void> Function() press) async {
    try {
      await press();
    } on BoxTrouble catch (trouble) {
      if (trouble.problem != BoxProblem.noAnswer) rethrow;
    }
  }

  /// Until AlpacaBridge has started again and can install Ara.
  Future<void> _followBridge(FoundBox box, BoxClient client) =>
      _ask((silent) {
        _set(
          BoxSetup(
            box,
            BoxStage.running,
            bridgeFirst: true,
            updatingBridge: true,
            silent: silent,
          ),
        );
      }, () async {
        final update = await client.bridge();
        if (update.running) return false;
        if (await client.suite() != null) return true;
        throw BoxTrouble(
          update.state == BoxInstallerState.succeeded
              ? BoxProblem.bridgeTooOld
              : BoxProblem.bridgeUpdateFailed,
          failed: update.state != BoxInstallerState.succeeded,
        );
      });

  Future<void> _followInstall(
    FoundBox box,
    BoxClient client, {
    bool bridgeFirst = false,
  }) async {
    SuiteStatus? last;
    void show(bool silent) => _set(
      BoxSetup(
        box,
        BoxStage.running,
        bridgeFirst: bridgeFirst,
        step: last?.step ?? SuiteStep.check,
        silent: silent,
      ),
    );
    show(false);
    await _ask(show, () async {
      final suite = await client.suite();
      if (suite == null) throw const BoxTrouble(BoxProblem.noAnswer);
      last = suite;
      return switch (suite.state) {
        BoxInstallerState.running => false,
        BoxInstallerState.succeeded => true,
        _ => throw suite.failure ?? _brokeOff,
      };
    });
    await _meetRig(box, bridgeFirst: bridgeFirst);
  }

  /// Asks again and again until [done], [show]ing in between whether the SBC
  /// is silent.
  Future<void> _ask(
    void Function(bool silent) show,
    Future<bool> Function() done,
  ) async {
    for (var silent = 0; ; ) {
      await _pause();
      try {
        if (await done()) return;
        silent = 0;
      } on BoxTrouble catch (trouble) {
        if (trouble.problem != BoxProblem.noAnswer) rethrow;
        if (++silent >= _patience) {
          throw const BoxTrouble(BoxProblem.noAnswer, failed: true);
        }
      }
      // One lost answer is nothing to show.
      show(silent > 1);
    }
  }

  Future<void> _meetRig(FoundBox box, {required bool bridgeFirst}) async {
    if (!ref.mounted) return;
    final ask = ref.read(newRigInfoProvider);
    _set(
      BoxSetup(
        box,
        BoxStage.running,
        bridgeFirst: bridgeFirst,
        step: SuiteStep.verify,
      ),
    );
    final at = AraServer(
      hostname: box.host,
      port: ServerDiscoveryService.defaultPort,
    );
    for (var tries = 0; tries < _patience; tries++) {
      try {
        final info = await ask(at);
        _set(
          BoxSetup(
            box,
            BoxStage.done,
            bridgeFirst: bridgeFirst,
            info: info,
            server: AraServer(
              hostname: at.hostname,
              port: at.port,
              mdnsName: info.name,
              uuid: info.uuid,
            ),
          ),
        );
        return;
      } on Exception {
        await _pause(); // still starting
      }
    }
    throw const BoxTrouble(BoxProblem.araSilent, failed: true);
  }

  /// Goes to the rig that [box] has become, from its profile on, as for any
  /// other rig a person picks.
  Future<void> connect(FoundBox box) async {
    final BoxSetup(:server, :info) =
        state[box.host] ?? BoxSetup(box, BoxStage.asking);
    if (server == null || info == null) return;
    unawaited(
      ref.read(lastRigServiceProvider).save(LastRig(info.name, uuid: info.uuid)),
    );
    await ref.read(savedServersProvider.notifier).add(server);
    ref.read(offlineModeProvider.notifier).exit();
    ref.read(serverChooserRequestedProvider.notifier).clear();
    ref.read(profileGatePassedProvider.notifier).reset();
    state = {...state}..remove(box.host);
  }
}
