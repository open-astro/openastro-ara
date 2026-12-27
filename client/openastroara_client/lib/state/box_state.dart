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

/// Finding an SBC that has AlpacaBridge and no Ara Server yet, setting it up,
/// and updating what is installed on it. Both looks, and every screen, read it
/// from here.

/// Builds a [BoxClient] for an SBC's address. Overridable in tests.
final boxClientProvider = Provider<BoxClient Function(String host)>(
  (ref) => BoxApi.new,
);

/// Asks an Ara Server who it is and what it can do. Overridable in tests.
final newRigInfoProvider = Provider<Future<ServerInfo> Function(AraServer)>(
  (ref) => (server) => ServerApi(server).getInfo(),
);

/// Asks an Ara Server whether its rig may be updated now. Overridable in tests.
final rigUseProvider = Provider<Future<RigUse> Function(AraServer)>(
  (ref) => (server) => ServerApi(server).use(),
);

/// An SBC by its address, with [name] when it has one of its own. [port]: where
/// its Ara Server answers.
@immutable
class FoundBox {
  const FoundBox(
    this.host, {
    this.name,
    this.port = ServerDiscoveryService.defaultPort,
  });

  /// The SBC of a rig.
  FoundBox.of(AraServer rig)
    : this(rig.hostname, name: rig.mdnsName, port: rig.port);

  final String host;
  final String? name;
  final int port;

  String get label => name ?? host;

  @override
  bool operator ==(Object other) =>
      other is FoundBox &&
      other.host == host &&
      other.name == name &&
      other.port == port;
  @override
  int get hashCode => Object.hash(host, name, port);
}

/// The SBCs on this network that wait to be set up. It looks for as long as
/// somebody watches it, again and again: an SBC may be switched on only now.
final newBoxesProvider =
    NotifierProvider.autoDispose<NewBoxesNotifier, List<FoundBox>>(
      NewBoxesNotifier.new,
    );

class NewBoxesNotifier extends Notifier<List<FoundBox>> {
  static const _every = Duration(seconds: 4);

  /// How long an Ara Server may take to come up after its AlpacaBridge.
  static const _startTime = Duration(seconds: 30);

  /// Every SBC that answers as no rig, by its address; without a [FoundBox]
  /// it is not offered. `since`: the tick that first saw it.
  final _found = <String, ({FoundBox? box, int round, int since})>{};
  StreamSubscription<BridgeHost>? _search;
  var _round = 0;
  var _ticks = 0;
  var _everywhere = false;

  @override
  List<FoundBox> build() {
    final timer = Timer.periodic(_every, (_) {
      _ticks++;
      _look();
    });
    ref.onDispose(() {
      timer.cancel();
      unawaited(_search?.cancel());
    });
    scheduleMicrotask(_look);
    return const [];
  }

  /// The person asks for a new SBC ([on]): every address of the network is
  /// asked, also where a rig answered.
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
      final since = _found[host]?.since ?? _ticks;
      final offered = suite?.wantsSetUp ?? await _mayBeNew(box, since);
      if (!ref.mounted) return;
      _found[host] = (box: offered ? box : null, round: _round, since: since);
      _tell();
    } on BoxTrouble {
      // It went away between two questions.
      // ignore: avoid_catches_without_on_clauses
    } catch (e) {
      // An answer that nobody foresaw must not stop the search.
      debugPrint('Search for a new SBC: $e');
    } finally {
      client.close();
    }
  }

  /// Whether to offer [box] when it can't say itself that it is new: its
  /// AlpacaBridge is too old to say, or an install or an update runs on it or
  /// once broke off. It may then be a rig whose Ara Server is down. So a rig of
  /// this session is never offered, and a person who has a rig has to ask for a
  /// new SBC.
  Future<bool> _mayBeNew(FoundBox box, int since) async {
    final rigs = ref.read(savedServersProvider).value ?? const <AraServer>[];
    if (rigs.any((rig) => rig.hostname == box.host)) return false;
    // The way back to a set-up that this person started.
    if (ref.read(boxSetupsProvider)[box.host]?.trouble != null) return true;
    if (rigs.isEmpty && await ref.read(lastRigProvider.future) == null) {
      return true;
    }
    // The last rig may only be starting.
    if (!_everywhere || _every * (_ticks - since) < _startTime) return false;
    if (box.name == null || !ref.mounted) return true;
    // A rig on the cable and on Wi-Fi at once has a second address.
    final names = await Future.wait([
      for (final rig in rigs) _nameAt(rig.hostname),
    ]);
    return !names.contains(box.name);
  }

  Future<String?> _nameAt(String host) async {
    final client = ref.read(boxClientProvider)(host);
    try {
      return await client.name();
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

/// How far the set-up, or the update, of one SBC is.
enum BoxStage { asking, ready, running, done, failed }

@immutable
class BoxSetup {
  const BoxSetup(
    this.box,
    this.stage, {
    this.update = false,
    this.mine = true,
    this.bridgeFirst = false,
    this.updatingBridge = false,
    this.step,
    this.puttingBack = false,
    this.silent = false,
    this.lost = false,
    this.suite,
    this.trouble,
    this.unread = false,
    this.server,
    this.info,
  });

  final FoundBox box;
  final BoxStage stage;

  /// The SBC is a rig that gets new versions, not a new SBC.
  final bool update;

  /// This app started it; else it only follows what another one started.
  final bool mine;

  /// AlpacaBridge has to be updated before it can install Ara: two steps.
  final bool bridgeFirst;

  /// The first of those two runs now.
  final bool updatingBridge;

  /// Where the install is, once the SBC says so; null while the app still asks
  /// whether it may start.
  final SuiteStep? step;

  /// The update did not work, and the old versions are on their way back.
  final bool puttingBack;

  /// The SBC does not answer right now; it may be starting again.
  final bool silent;

  /// It has been silent for longer than any update takes.
  final bool lost;

  /// What the SBC says; while it installs, what it said before that.
  final SuiteStatus? suite;

  /// Why it failed; at [BoxStage.done], what of it could not be done.
  final BoxTrouble? trouble;

  /// It failed before the person could see what is installed.
  final bool unread;

  /// The new rig, once its Ara Server answers.
  final AraServer? server;
  final ServerInfo? info;

  bool get running => stage == BoxStage.running;

  /// The parts that get installed: both, as long as the SBC can't say.
  Set<String> get parts =>
      suite?.missing ?? const {SuiteStatus.server, SuiteStatus.guider};
}

/// The set-ups and updates of this session, by the SBC's address. They run on
/// when their screen closes, so coming back shows them again; after a restart of
/// the app the SBC itself says that one runs.
final boxSetupsProvider =
    NotifierProvider<BoxSetupsNotifier, Map<String, BoxSetup>>(
      BoxSetupsNotifier.new,
    );

class BoxSetupsNotifier extends Notifier<Map<String, BoxSetup>> {
  static const _poll = Duration(seconds: 2);

  /// How often in a row a new Ara Server may give no answer before the app says
  /// that it is silent: some 3 minutes.
  static const _patience = 90;

  /// How long an SBC may stay silent (it restarts AlpacaBridge, or somebody
  /// pulled its cable) before the app says so. A new AlpacaBridge that does not
  /// answer is silent until the old one is back: twice up to 90 s to stop and 90
  /// s of waiting for an answer, and in between up to 5 minutes for another
  /// package tool. That is 11 minutes, and it has to unpack.
  static const _restartTime = Duration(minutes: 15);

  /// The same for a run that nobody told this app of: not even the press got an
  /// answer.
  static const _unseenTime = Duration(minutes: 3);

  /// How often it is asked after that.
  static const _slowPoll = Duration(seconds: 10);

  /// An Ara Server that is still starting refuses the connection too, for up to
  /// 30 seconds: so many refusals in a row, one every [_poll].
  static const _nobodyHome = 16;

  /// How often in a row an Ara Server may give no clear answer.
  static const _unclearAnswers = 3;

  /// After a restart of AlpacaBridge, Ara Server says "busy" until it has
  /// reached its equipment again: a minute.
  static const _reconnects = 30;

  final _timers = <Timer>{};

  @override
  Map<String, BoxSetup> build() {
    ref.onDispose(() {
      for (final timer in _timers) {
        timer.cancel();
      }
    });
    return const {};
  }

  void _set(BoxSetup setup) {
    if (ref.mounted) state = {...state, setup.box.host: setup};
  }

  /// Is gone with the app.
  Timer _after(Duration time, void Function() then) {
    late final Timer timer;
    timer = Timer(time, () {
      _timers.remove(timer);
      then();
    });
    _timers.add(timer);
    return timer;
  }

  void _stop(Timer? timer) {
    timer?.cancel();
    _timers.remove(timer);
  }

  /// Never ends once the app is gone.
  Future<void> _pause([Duration time = _poll]) {
    final over = Completer<void>();
    _after(time, over.complete);
    return over.future;
  }

  /// The set-up screen opened on [box]: read how it stands, and follow what
  /// already runs. Changes nothing on the SBC.
  Future<void> open(FoundBox box) async {
    if (state[box.host]?.stage case BoxStage.asking || BoxStage.running) return;
    _set(BoxSetup(box, BoxStage.asking));
    await _with(box, (client) async {
      var suite = await client.suite();
      if (suite == null && await _isRig(box)) return;
      if (suite == null && (await client.bridge()).running) {
        await _followBridge(box, client);
        suite = await client.suite();
      }
      if (suite != null && suite.running) {
        return _followInstall(box, client, before: suite);
      }
      if (suite?.state == BoxInstallerState.failed) {
        throw suite!.failure ?? _brokeOff;
      }
      if (suite != null && suite.missing.isEmpty) {
        return _meetRig(box, before: suite);
      }
      final bridgeFirst =
          suite == null ||
          (suite.contract < 2 && (await client.bridge()).available);
      _set(
        BoxSetup(box, BoxStage.ready, bridgeFirst: bridgeFirst, suite: suite),
      );
    });
  }

  /// After a failure: from where the person was.
  Future<void> tryAgain(FoundBox box) =>
      state[box.host]?.unread ?? true ? open(box) : start(box);

  /// Start, and Update now ([update]): everything from the clock to a rig that
  /// answers.
  Future<void> start(FoundBox box, {bool update = false}) async {
    final was = state[box.host];
    if (was?.running ?? false) return;
    _set(BoxSetup(box, BoxStage.running, update: update, suite: was?.suite));
    await _with(box, (client) => _run(box, client, update: update));
  }

  /// An update runs on the rig in use, and this app did not start it.
  Future<void> follow(FoundBox box, SuiteStatus now) async {
    if (state[box.host]?.running ?? false) return;
    _set(
      BoxSetup(
        box,
        BoxStage.running,
        update: true,
        mine: false,
        step: now.step,
        suite: now,
      ),
    );
    await _with(
      box,
      (client) => _followInstall(box, client, update: true, before: now),
    );
  }

  /// How the last update ended has been read.
  void forget(String host) {
    if (state[host] case final was? when was.update && !was.running) {
      state = {...state}..remove(host);
    }
  }

  /// What the SBC of a rig said first after an update ended here, by its
  /// address and with that end.
  final _since = <String, (BoxSetup, Object)>{};

  /// The SBC at [host] says how it is. How an update ended here is old news as
  /// soon as that is something else: another device updated the rig, or another
  /// SBC answers at its address.
  void heard(String host, SuiteStatus? suite, BridgeUpdate bridge) {
    final end = state[host];
    if (end == null || !end.update || end.running) return;
    final now = (
      (suite?.state, suite?.startedAt),
      (bridge.state, bridge.part.installed),
    );
    final bool news;
    if (_since[host] case (final of, final then) when identical(of, end)) {
      news = then != now;
    } else {
      _since[host] = (end, now);
      final then = end.suite;
      news =
          then != null && (then.state, then.startedAt) != now.$1 ||
          // It answers again.
          (end.trouble?.problem == BoxProblem.noAnswer && end.trouble!.failed);
    }
    if (news) forget(host);
  }

  Future<void> _run(
    FoundBox box,
    BoxClient client, {
    required bool update,
  }) async {
    var bridgeFirst = false;
    // Nobody listens where its Ara Server would.
    bool nobody;
    SuiteStatus? suite;
    while (true) {
      suite = await client.suite();
      if (suite != null && suite.running) {
        return _followInstall(
          box,
          client,
          update: update,
          bridgeFirst: bridgeFirst,
          before: suite,
        );
      }
      if (suite == null && !update && await _isRig(box)) return;
      // Nothing on a rig in use changes, not even its clock.
      nobody = await _rigIsFree(box, client, suite, restarted: bridgeFirst);
      await _setClock(client);
      final old = suite == null || suite.contract < 2;
      if (!old || bridgeFirst) break;
      _set(
        BoxSetup(
          box,
          BoxStage.running,
          update: update,
          bridgeFirst: true,
          updatingBridge: true,
          suite: suite,
        ),
      );
      final updated = await _updateBridge(
        box,
        client,
        nobody: nobody,
        // One that can install what is missing is good enough for that.
        must: suite == null || (update && suite.missing.isEmpty),
      );
      if (!updated) break;
      await _followBridge(box, client, update: update);
      bridgeFirst = true;
    }
    _set(
      BoxSetup(
        box,
        BoxStage.running,
        update: update,
        bridgeFirst: bridgeFirst,
        step: SuiteStep.check,
        suite: suite,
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
    final ready = suite;
    Future<void> nothingToDo() {
      if (!update) {
        return _meetRig(box, bridgeFirst: bridgeFirst, before: ready);
      }
      if (ready.checkTrouble case final no?) throw no;
      // It only knows what is missing, not what is old.
      if (ready.contract < 2) throw const BoxTrouble(BoxProblem.bridgeTooOld);
      _set(
        BoxSetup(
          box,
          BoxStage.done,
          update: true,
          bridgeFirst: bridgeFirst,
          suite: ready,
        ),
      );
      return Future.value();
    }

    var seen = ready.running;
    if (!seen) {
      if (ready.blocked?.problem == BoxProblem.nothingMissing) {
        return nothingToDo();
      }
      if (ready.blocked case final no?) throw no;
      // After a run that broke off, a new one also helps without the internet.
      if (ready.checkTrouble case final no?
          when ready.contract < 2 || !ready.canInstall) {
        throw no;
      }
      if (!ready.canInstall) throw const BoxTrouble(BoxProblem.internal);
      await _askRig(box, ready, nobody: nobody);
      try {
        seen = (await _press(client.installSuite))?.running ?? false;
      } on BoxTrouble catch (no) {
        switch (no.problem) {
          // Another device was a moment faster.
          case BoxProblem.nothingMissing:
            return nothingToDo();
          case BoxProblem.otherUpdateRunning when await _startsNow(client):
            break;
          case _:
            rethrow;
        }
      }
    }
    await _followInstall(
      box,
      client,
      update: update,
      bridgeFirst: bridgeFirst,
      before: ready,
      seen: seen,
    );
  }

  /// Another device pressed at the same moment: the SBC may need a second to say
  /// that its run goes on.
  Future<bool> _startsNow(BoxClient client) async {
    for (var tries = 0; tries < 2; tries++) {
      await _pause();
      try {
        if ((await client.suite())?.running ?? false) return true;
      } on BoxTrouble {
        return true; // it restarts: that run goes on
      }
    }
    return false;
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
      _fail(box, trouble);
      // An answer that nobody foresaw must not leave the page at a step.
      // ignore: avoid_catches_without_on_clauses
    } catch (e) {
      debugPrint('Set-up of an SBC: $e');
      final ran = ref.mounted && (state[box.host]?.running ?? false);
      _fail(box, BoxTrouble(BoxProblem.internal, failed: ran));
    } finally {
      client.close();
    }
  }

  void _fail(FoundBox box, BoxTrouble trouble) {
    if (!ref.mounted) return;
    final was = state[box.host];
    // Only the person who pressed hears of a failure that way; what went back
    // to the old versions is in the SBC's own status, for everybody.
    if (was != null && !was.mine) {
      state = {...state}..remove(box.host);
      return;
    }
    // What stops it after AlpacaBridge was updated came too late for a refusal
    // that changed nothing.
    if (was != null && was.running && was.bridgeFirst && !was.updatingBridge) {
      trouble = BoxTrouble(trouble.problem, words: trouble.words, failed: true);
    }
    // AlpacaBridge has its update; the rest has to wait for a later one.
    if (was != null &&
        was.update &&
        trouble.failed &&
        trouble.problem == BoxProblem.bridgeTooOld) {
      return _set(
        BoxSetup(
          box,
          BoxStage.done,
          update: true,
          bridgeFirst: true,
          suite: was.suite,
          trouble: const BoxTrouble(BoxProblem.bridgeTooOld),
        ),
      );
    }
    _set(
      BoxSetup(
        box,
        BoxStage.failed,
        update: was?.update ?? false,
        bridgeFirst: was?.bridgeFirst ?? false,
        suite: was?.suite,
        trouble: trouble,
        unread: was?.stage == BoxStage.asking && !trouble.failed,
      ),
    );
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

  /// Ends the run when the rig is in use, or when nobody can say that it is not:
  /// AlpacaBridge for its own cameras and mounts, Ara Server for the rest.
  Future<bool> _rigIsFree(
    FoundBox box,
    BoxClient client,
    SuiteStatus? suite, {
    required bool restarted,
  }) async {
    final nobody = await _askRig(box, suite, restarted: restarted);
    final now = suite == null ? null : await client.suite();
    if (now?.blocked case final no?
        when !restarted &&
            (no.problem == BoxProblem.busy ||
                no.problem == BoxProblem.tracking)) {
      throw no;
    }
    if ((await client.bridge()).rigBusy != null) {
      throw const BoxTrouble(BoxProblem.busy);
    }
    return nobody;
  }

  /// Asks Ara Server whether its rig is in use, and ends the run when it is or
  /// when that stays unclear: older versions of AlpacaBridge update under a
  /// running night. True when nobody listens there, for as long as one may take
  /// to start; once is enough where there is none ([nobody]: known from before).
  /// [restarted]: AlpacaBridge just was, so it reaches its equipment first.
  Future<bool> _askRig(
    FoundBox box,
    SuiteStatus? suite, {
    bool nobody = false,
    bool restarted = false,
  }) async {
    final ask = ref.read(rigUseProvider);
    final none =
        nobody ||
        (suite != null && !suite.installed.contains(SuiteStatus.server));
    var refused = 0;
    var unclear = 0;
    var others = 0;
    while (true) {
      switch (await ask(_rigAt(box))) {
        case RigUse.free:
          return false;
        case RigUse.tracking:
          throw const BoxTrouble(BoxProblem.tracking);
        case RigUse.busyOther when restarted && ++others <= _reconnects:
          refused = unclear = 0;
        case RigUse.busy || RigUse.busyOther:
          throw const BoxTrouble(BoxProblem.busy);
        case RigUse.nobody:
          unclear = 0;
          if (none || ++refused >= _nobodyHome) return true;
        case RigUse.unclear:
          refused = 0;
          if (++unclear >= _unclearAnswers) {
            throw const BoxTrouble(BoxProblem.rigUnclear);
          }
      }
      await _pause();
    }
  }

  /// False: there is no newer AlpacaBridge, and it does not have to be ([must]).
  Future<bool> _updateBridge(
    FoundBox box,
    BoxClient client, {
    required bool nobody,
    required bool must,
  }) async {
    var update = await client.checkBridge();
    while (update.checking) {
      await _pause();
      update = await client.bridge();
    }
    if (update.running) return true;
    if (update.checkError != null || !update.available) {
      if (!must) return false;
      throw BoxTrouble(
        update.checkError != null
            ? BoxProblem.serverUnreachable
            : BoxProblem.bridgeTooOld,
      );
    }
    if (update.rigBusy != null) throw const BoxTrouble(BoxProblem.busy);
    await _askRig(box, null, nobody: nobody);
    await _press(client.updateBridge);
    return true;
  }

  /// The answer to a press can get lost while its work begins; what follows
  /// asks the SBC whether it runs. Null then.
  static Future<T?> _press<T>(Future<T> Function() press) async {
    try {
      return await press();
    } on BoxTrouble catch (trouble) {
      if (trouble.problem != BoxProblem.noAnswer) rethrow;
      return null;
    }
  }

  /// Until AlpacaBridge has started again and can install Ara.
  Future<void> _followBridge(
    FoundBox box,
    BoxClient client, {
    bool update = false,
  }) async {
    var seen = false;
    await _ask((silent, lost) {
      _set(
        BoxSetup(
          box,
          BoxStage.running,
          update: update,
          bridgeFirst: true,
          updatingBridge: true,
          silent: silent,
          lost: lost,
        ),
      );
    }, seen: () => seen, () async {
      final own = await client.bridge();
      if (own.running) {
        seen = true;
        return false;
      }
      if (update && own.state == BoxInstallerState.failed) {
        throw const BoxTrouble(BoxProblem.bridgeUpdateFailed, failed: true);
      }
      final suite = await client.suite();
      // One that only installs what is missing is new enough for a set-up; an
      // update says what it can't do when it gets there.
      if (suite != null) return true;
      throw BoxTrouble(
        own.state == BoxInstallerState.succeeded
            ? BoxProblem.bridgeTooOld
            : BoxProblem.bridgeUpdateFailed,
        failed: true,
      );
    });
    // From here on nothing reads as a refusal that changed nothing.
    _set(
      BoxSetup(
        box,
        BoxStage.running,
        update: update,
        bridgeFirst: true,
        step: SuiteStep.check,
      ),
    );
  }

  /// Until the run is over. [before]: what the SBC said before it began, so an
  /// old result is not taken for this one's; [seen]: the SBC has said that it
  /// goes.
  Future<void> _followInstall(
    FoundBox box,
    BoxClient client, {
    bool update = false,
    bool bridgeFirst = false,
    required SuiteStatus before,
    bool seen = true,
  }) async {
    final mine = state[box.host]?.mine ?? true;
    SuiteStatus? last;
    var idle = 0;
    void show(bool silent, bool lost) => _set(
      BoxSetup(
        box,
        BoxStage.running,
        update: update,
        mine: mine,
        bridgeFirst: bridgeFirst,
        step: last?.step ?? before.step ?? SuiteStep.check,
        puttingBack: (last ?? before).putBack == PutBack.running,
        silent: silent,
        lost: lost,
        suite: before,
      ),
    );
    // The versions that are installed now, and whether the old ones are back.
    void ended() {
      if (!update || last == null) return;
      _set(
        BoxSetup(
          box,
          BoxStage.running,
          update: true,
          mine: mine,
          bridgeFirst: bridgeFirst,
          suite: last,
        ),
      );
    }

    show(false, false);
    try {
      await _ask(show, seen: () => seen, () async {
        final suite = await client.suite();
        if (suite == null) throw const BoxTrouble(BoxProblem.noAnswer);
        last = suite;
        if (suite.running) {
          seen = true;
          return false;
        }
        // From contract 2 on the SBC says which run its last result is of.
        if (!seen &&
            suite.contract >= 2 &&
            (suite.startedAt == null || suite.startedAt == before.startedAt)) {
          if (++idle < 3) return false;
          throw const BoxTrouble(BoxProblem.notStarted);
        }
        return suite.state == BoxInstallerState.succeeded
            ? true
            : throw suite.failure ?? _brokeOff;
      });
    } on BoxTrouble {
      ended();
      rethrow;
    }
    if (!update) {
      return _meetRig(box, bridgeFirst: bridgeFirst, before: before);
    }
    if (!ref.mounted) return;
    if (!mine) {
      ended();
      state = {...state}..remove(box.host);
      return;
    }
    _set(BoxSetup(box, BoxStage.done, update: true, suite: last));
  }

  /// Asks again and again until [done], [show]ing in between whether the SBC
  /// is silent, and whether it has been for too long. A run that somebody saw
  /// going ([seen]) is never given up: it goes on without this app.
  Future<void> _ask(
    void Function(bool silent, bool lost) show,
    Future<bool> Function() done, {
    required bool Function() seen,
  }) async {
    var silent = 0;
    var lost = false;
    Timer? limit;
    try {
      while (true) {
        await _pause(lost ? _slowPoll : _poll);
        try {
          if (await done()) return;
          silent = 0;
          lost = false;
          _stop(limit);
          limit = null;
        } on BoxTrouble catch (trouble) {
          if (trouble.problem != BoxProblem.noAnswer) rethrow;
          silent++;
          limit ??= _after(seen() ? _restartTime : _unseenTime, () {
            lost = true;
            show(true, true);
          });
          if (lost && !seen()) {
            throw const BoxTrouble(BoxProblem.noAnswer, failed: true);
          }
        }
        // One lost answer is nothing to show.
        show(silent > 1, lost);
      }
    } finally {
      _stop(limit);
    }
  }

  /// Whether an Ara Server answers on [box] after all, and then the set-up ends
  /// at that rig. An old AlpacaBridge can't say what is on its SBC and restarts
  /// under a running night, so it is asked for before anything is changed, and
  /// twice: one answer can get lost.
  Future<bool> _isRig(FoundBox box) async {
    final info = await _rigInfo(box) ?? await _rigInfo(box);
    if (info != null) _arrive(box, info);
    return info != null;
  }

  static AraServer _rigAt(FoundBox box) =>
      AraServer(hostname: box.host, port: box.port);

  /// Null: no Ara Server answers on [box].
  Future<ServerInfo?> _rigInfo(FoundBox box) async {
    final ask = ref.read(newRigInfoProvider);
    try {
      return await ask(_rigAt(box));
    } on Exception {
      return null;
    }
  }

  void _arrive(FoundBox box, ServerInfo info, {bool bridgeFirst = false}) {
    final at = _rigAt(box);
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
  }

  Future<void> _meetRig(
    FoundBox box, {
    bool bridgeFirst = false,
    required SuiteStatus before,
  }) async {
    if (!ref.mounted) return;
    _set(
      BoxSetup(
        box,
        BoxStage.running,
        bridgeFirst: bridgeFirst,
        step: SuiteStep.verify,
        suite: before,
      ),
    );
    for (var tries = 0; tries < _patience; tries++) {
      if (await _rigInfo(box) case final info?) {
        return _arrive(box, info, bridgeFirst: bridgeFirst);
      }
      await _pause(); // still starting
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
