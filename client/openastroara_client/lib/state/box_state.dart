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
  /// AlpacaBridge is too old to say, or an install once broke off on it. It may
  /// then be a rig whose Ara Server is down. So a rig of this session is never
  /// offered, and a person who has a rig has to ask for a new SBC.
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

  /// What the SBC says; while it installs, what it said before that.
  final SuiteStatus? suite;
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
    final was = state[box.host];
    if (was?.running ?? false) return;
    _set(BoxSetup(box, BoxStage.running, suite: was?.suite));
    await _with(box, (client) async {
      var suite = await client.suite();
      if (suite != null && suite.running) {
        return _followInstall(box, client, before: suite);
      }
      if (suite == null && await _isRig(box)) return;
      // The clock of a rig in use is not touched. Any other reason may be out
      // of date, or go away with the right time.
      if (suite?.blocked case final no?
          when no.problem == BoxProblem.busy ||
              no.problem == BoxProblem.tracking) {
        throw no;
      }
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
        suite = await client.suite();
      }
      _set(
        BoxSetup(
          box,
          BoxStage.running,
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
      if (!suite.running) {
        if (suite.blocked?.problem == BoxProblem.nothingMissing) {
          return _meetRig(box, bridgeFirst: bridgeFirst, before: suite);
        }
        if (suite.blocked case final no?) throw no;
        if (suite.checkError != null) {
          throw const BoxTrouble(BoxProblem.serverUnreachable);
        }
        if (!suite.canInstall) throw const BoxTrouble(BoxProblem.internal);
        await _press(client.installSuite);
      }
      await _followInstall(
        box,
        client,
        bridgeFirst: bridgeFirst,
        before: suite,
      );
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
    // What stops it after AlpacaBridge was updated came too late for a refusal
    // that changed nothing.
    if (was != null && was.running && was.bridgeFirst && !was.updatingBridge) {
      trouble = BoxTrouble(trouble.problem, words: trouble.words, failed: true);
    }
    _set(
      BoxSetup(
        box,
        BoxStage.failed,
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
  Future<void> _followBridge(FoundBox box, BoxClient client) async {
    await _ask((silent) {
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
        failed: true,
      );
    });
    // From here on nothing reads as a refusal that changed nothing.
    _set(
      BoxSetup(
        box,
        BoxStage.running,
        bridgeFirst: true,
        step: SuiteStep.check,
      ),
    );
  }

  Future<void> _followInstall(
    FoundBox box,
    BoxClient client, {
    bool bridgeFirst = false,
    required SuiteStatus before,
  }) async {
    SuiteStatus? last;
    void show(bool silent) => _set(
      BoxSetup(
        box,
        BoxStage.running,
        bridgeFirst: bridgeFirst,
        step: last?.step ?? SuiteStep.check,
        silent: silent,
        suite: before,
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
    await _meetRig(box, bridgeFirst: bridgeFirst, before: before);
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

  /// Whether an Ara Server answers on [box] after all, and then the set-up ends
  /// at that rig. An old AlpacaBridge can't say what is on its SBC and restarts
  /// under a running night, so it is asked for before anything is changed, and
  /// twice: one answer can get lost.
  Future<bool> _isRig(FoundBox box) async {
    final info = await _rigInfo(box) ?? await _rigInfo(box);
    if (info != null) _arrive(box, info);
    return info != null;
  }

  static AraServer _rigAt(FoundBox box) => AraServer(
    hostname: box.host,
    port: ServerDiscoveryService.defaultPort,
  );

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
