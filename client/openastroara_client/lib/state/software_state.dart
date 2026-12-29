import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../models/server.dart';
import '../services/box_api.dart';
import '../services/server_api.dart';
import '../services/server_maintenance_api.dart';
import '../services/ws_event_stream.dart' show WsConnectionState;
import '../util/once_a_day.dart';
import 'box_state.dart';
import 'launch_gate_state.dart';
import 'saved_server_state.dart';
import 'shutdown_state.dart';
import 'sky_atlas/tonight_sky_state.dart' show clockProvider;
import 'ws/ws_providers.dart';

/// What is installed on the SBC of the rig in use, whether something newer is
/// there, and whether the rig is away because it is being updated. The page
/// "Software & updates", the dot on Settings and everything that warns of a lost
/// rig read it from here, in both looks. The update itself is
/// [boxSetupsProvider]'s.

/// When this app last looked for updates by itself, for each SBC, by this
/// device's own clock. A small file: another start of the app the same day asks
/// no download server again.
class UpdateCheckLog {
  Map<String, Object?>? _times;

  Future<File> _file() async => File(
    '${(await getApplicationSupportDirectory()).path}/update_checks.json',
  );

  Future<Map<String, Object?>> _load() async {
    if (_times case final times?) return times;
    var times = <String, Object?>{};
    try {
      final json = jsonDecode(await (await _file()).readAsString());
      if (json is Map<String, Object?>) times = {...json};
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      // None yet, or no disk: this session remembers.
    }
    return _times ??= times;
  }

  /// Whether a day is over since the last look at [sbc], and then writes [now]
  /// down: a look that fails counts too.
  Future<bool> mayLook(String sbc, DateTime now) async {
    final times = await _load();
    final last = DateTime.tryParse('${times[sbc]}');
    if (untilNextDay(last, now) > Duration.zero) return false;
    times[sbc] = now.toUtc().toIso8601String();
    try {
      await (await _file()).writeAsString(jsonEncode(times), flush: true);
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      // Best effort.
    }
    return true;
  }
}

const _day = Duration(days: 1);

final updateCheckLogProvider = Provider<UpdateCheckLog>(
  (ref) => UpdateCheckLog(),
);

@immutable
class Software {
  const Software({
    this.read = false,
    this.suite,
    this.bridge,
    this.trouble,
    this.blocked,
    this.checking = false,
    this.looksOff = false,
    this.asks = false,
    this.returns = false,
  });

  /// The SBC gave an answer, or none, since the app met this rig.
  final bool read;

  /// Null with an AlpacaBridge from before it could update Ara, and as long as
  /// none has answered.
  final SuiteStatus? suite;

  /// What AlpacaBridge says of itself.
  final BridgeUpdate? bridge;

  /// Why the SBC can't be asked at all; what it said before stays.
  final BoxTrouble? trouble;

  /// Why nothing can be installed right now.
  final BoxTrouble? blocked;

  /// The SBC looks at the download server for this app.
  final bool checking;

  /// It did not look when this app last asked it to, and had no reason.
  final bool looksOff;

  /// The link was lost a moment ago, and the SBC is asked whether an update is
  /// the reason. Too early to warn of anything.
  final bool asks;

  /// An update is over, and the rig is about to answer again.
  final bool returns;

  /// Too old to say what is newer: AlpacaBridge itself is updated first.
  bool get oldBridge => bridge != null && (suite == null || suite!.contract < 2);

  /// Something can be installed.
  bool get wantsUpdate =>
      (suite?.wantsUpdate ?? false) ||
      (oldBridge && (bridge?.available ?? false));

  /// How the last update ended, when it went back to the old versions. It stays
  /// until the next one, on every device.
  PutBack? get putBack =>
      suite?.state == BoxInstallerState.failed &&
          suite!.putBack != PutBack.running
      ? suite!.putBack
      : null;

  /// The last look at the download server for every part. AlpacaBridge keeps
  /// another time for its own update, which counts where it knows no better.
  DateTime? get checkedAt =>
      oldBridge ? suite?.checkedAt ?? bridge!.checkedAt : suite?.checkedAt;

  /// Why the SBC could not look for updates.
  BoxTrouble? get checkTrouble =>
      suite?.checkTrouble ??
      (oldBridge && bridge?.checkError != null
          ? const BoxTrouble(BoxProblem.serverUnreachable)
          : null);

  /// Looking is switched off on this SBC. Without a look in its memory alone it
  /// may as well have started again.
  bool get neverLooks =>
      looksOff &&
      !checking &&
      trouble == null &&
      checkedAt == null &&
      checkTrouble == null &&
      !(suite?.checking ?? false);

  /// The SBC has no helper that installs.
  bool get cannotInstall =>
      trouble?.problem == BoxProblem.cannotInstall ||
      suite?.state == BoxInstallerState.unavailable ||
      (suite == null && bridge?.state == BoxInstallerState.unavailable);

  Software copyWith({
    bool? read,
    BoxTrouble? Function()? trouble,
    bool? checking,
    bool? looksOff,
    bool? asks,
    bool? returns,
  }) => Software(
    read: read ?? this.read,
    suite: suite,
    bridge: bridge,
    trouble: trouble == null ? this.trouble : trouble(),
    blocked: blocked,
    checking: checking ?? this.checking,
    looksOff: looksOff ?? this.looksOff,
    asks: asks ?? this.asks,
    returns: returns ?? this.returns,
  );
}

final softwareProvider = NotifierProvider<SoftwareNotifier, Software>(
  SoftwareNotifier.new,
);

class SoftwareNotifier extends Notifier<Software> {
  /// While its page is open, or the rig is away.
  static const _every = Duration(seconds: 5);

  /// How long a lost link may stay unexplained before it counts as lost.
  static const _askTime = Duration(seconds: 4);

  /// How long Ara Server's link may take to come back after an update: the next
  /// try to connect comes after up to 10 s, and Ara Server may then ask another
  /// device for 30 s whether this one may take over.
  static const _returnTime = Duration(seconds: 60);

  AraServer? _rig;
  Timer? _poll;
  Timer? _asking;
  Timer? _returning;
  var _pages = 0;
  var _away = false;
  Future<void>? _reading;

  /// The last question got no answer.
  var _missed = false;

  /// AlpacaBridge has forgotten its last look at the download server: it started
  /// again, or somebody changed where it looks.
  var _forgot = false;

  /// Counts the rigs and their updates, so an answer of the last rig, or from
  /// before the end of an update, is not taken for how it is now.
  var _session = 0;

  @override
  Software build() {
    _session++;
    _away = _missed = _forgot = false;
    _reading = null;
    ref.onDispose(() {
      _poll?.cancel();
      _asking?.cancel();
      _returning?.cancel();
      _poll = _asking = _returning = null;
    });
    final rig = _rig = ref.watch(activeServerProvider);
    if (rig == null || ref.watch(offlineModeProvider)) return const Software();
    ref.listen(wsConnectionStateProvider, (_, link) {
      // A link that is being built anew still carries what the last one said.
      if (link is! AsyncData<WsConnectionState>) return;
      switch (link.value) {
        case WsConnectionState.connected:
          _met();
        case WsConnectionState.reconnecting ||
            WsConnectionState.disconnected ||
            WsConnectionState.takenOver:
          _lost(warns: link.value != WsConnectionState.takenOver);
        case WsConnectionState.connecting:
          break;
      }
    });
    ref.listen(boxSetupsProvider.select((all) => all[rig.hostname]), (was, now) {
      if (was == null || !was.running || (now?.running ?? false)) return;
      // Refused before anything changed: nothing ended.
      final refused =
          now?.stage == BoxStage.failed && !(now!.trouble?.failed ?? true);
      unawaited(refused ? read() : _ended(now ?? was));
    });
    final session = _session;
    scheduleMicrotask(() {
      if (!_still(session)) return;
      if (ref.read(serverLinkUpProvider)) _met();
      if (_pages > 0) {
        _pace();
        unawaited(read());
      }
    });
    return const Software();
  }

  /// The rig answers, for the first time or again.
  void _met() {
    if (!ref.mounted) return;
    // Its versions may be others now.
    if (_away) ref.invalidate(daemonVersionsProvider);
    _away = false;
    _asking?.cancel();
    _returning?.cancel();
    _pace();
    if (state.asks || state.returns) {
      state = state.copyWith(asks: false, returns: false);
    }
    unawaited(_look());
  }

  /// Ara Server stopped answering. An update does that too: AlpacaBridge knows.
  void _lost({required bool warns}) {
    if (_away) return;
    _away = true;
    _pace();
    if (warns) {
      state = state.copyWith(asks: true);
      _asking?.cancel();
      _asking = Timer(_askTime, _asked);
    }
    unawaited(read().then((_) => _asked()));
  }

  void _asked() {
    _asking?.cancel();
    if (ref.mounted && state.asks) state = state.copyWith(asks: false);
  }

  void _pace() {
    final wanted = _pages > 0 || _away;
    if (wanted == (_poll?.isActive ?? false)) return;
    _poll?.cancel();
    _poll = wanted ? Timer.periodic(_every, (_) => unawaited(_again())) : null;
  }

  /// Somebody reads the page, or the rig is away.
  Future<void> _again() async {
    await read();
    if (!ref.mounted || !_forgot || _pages == 0 || state.trouble != null) return;
    // The end of an update looks by itself.
    if (ref.read(boxSetupsProvider)[_rig?.hostname]?.running ?? false) return;
    await check();
  }

  /// The page opened: it says how things are now.
  Future<void> open() async {
    _pages++;
    _pace();
    await read();
    if (ref.mounted && state.trouble == null && _stale) await check();
  }

  void close() {
    _pages--;
    if (!ref.mounted) return;
    _pace();
    // How it ended was read, unless it broke off: then it stays to try again.
    if (_pages > 0 || _rig == null) return;
    final run = ref.read(boxSetupsProvider)[_rig!.hostname];
    if (run != null && !(run.trouble?.failed ?? false)) {
      ref.read(boxSetupsProvider.notifier).forget(_rig!.hostname);
    }
  }

  /// The SBC has not looked at the download server for a day, or its clock was
  /// wrong then.
  bool get _stale {
    final at = state.checkedAt;
    if (at == null) return true;
    final age = ref.read(clockProvider)().difference(at);
    return age > _day || age < const Duration(minutes: -5);
  }

  /// Once after it met the rig, for the dot: at most once a day for an SBC, and
  /// never while the rig is in use.
  Future<void> _look() async {
    final session = _session;
    await read();
    final rig = _rig;
    if (!_still(session) || rig == null) return;
    if (state.trouble != null || !_stale) return;
    if (state.bridge?.rigBusy != null || state.bridge?.running == true) return;
    if (await ref.read(rigUseProvider)(rig) != RigUse.free) return;
    if (!_still(session)) return;
    final may = await ref
        .read(updateCheckLogProvider)
        .mayLook(rig.uuid ?? rig.hostname, ref.read(clockProvider)());
    if (may && _still(session)) await check();
  }

  bool _still(int session) => ref.mounted && session == _session;

  /// What the SBC says now. Fetches nothing from the internet.
  Future<void> read() {
    if (_rig == null) return Future.value();
    final session = _session;
    return _reading ??=
        _ask(session, (client) => client.suite(), again: true).whenComplete(() {
          if (_still(session)) _reading = null;
        });
  }

  /// The SBC looks at the download server.
  Future<void> check() async {
    if (state.checking || _rig == null) return;
    final session = _session;
    state = state.copyWith(checking: true);
    _forgot = false;
    final said = await _ask(session, (client) async {
      var suite = await client.checkSuite();
      while (suite != null && suite.checking) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!_still(session)) return suite;
        suite = await client.suite();
      }
      if (suite == null || suite.contract < 2) await client.checkBridge();
      return suite;
    });
    if (!_still(session)) return;
    state = state.copyWith(
      checking: false,
      looksOff: said == null
          ? null
          : said.checkedAt == null && said.checkTrouble == null,
    );
  }

  /// [again]: it asks soon again, so one lost answer is nothing to show as long
  /// as Ara Server answers. Null: no answer.
  Future<Software?> _ask(
    int session,
    Future<SuiteStatus?> Function(BoxClient client) question, {
    bool again = false,
  }) async {
    final rig = _rig!;
    final client = ref.read(boxClientProvider)(rig.hostname);
    try {
      final suite = await question(client);
      // Another Alpaca server than ours is not asked anything more.
      if (suite == null && !await client.ours()) {
        throw const BoxTrouble(BoxProblem.noAnswer);
      }
      final bridge = await client.bridge();
      if (!_still(session)) return null;
      _missed = false;
      final runs = ref.read(boxSetupsProvider.notifier);
      if (suite != null && suite.running) {
        unawaited(runs.follow(FoundBox.of(rig), suite));
      } else {
        runs.heard(rig.hostname, suite, bridge);
      }
      final now = Software(read: true, suite: suite, bridge: bridge);
      final blocked = await _whyNot(now, rig);
      if (!_still(session)) return null;
      if (state.checkedAt != null && now.checkedAt == null) _forgot = true;
      state = Software(
        read: true,
        suite: suite,
        bridge: bridge,
        blocked: blocked,
        checking: state.checking,
        looksOff: state.looksOff,
        asks: state.asks,
        returns: state.returns,
      );
      return now;
    } on BoxTrouble catch (trouble) {
      if (!_still(session)) return null;
      final first = !_missed;
      _missed = trouble.problem == BoxProblem.noAnswer;
      if (again && first && _missed && !_away && state.read) return null;
      state = state.copyWith(read: true, trouble: () => trouble);
      return null;
    } finally {
      client.close();
    }
  }

  /// Why [now] can't be updated at this moment, as far as the person can do
  /// something about it or has to wait.
  Future<BoxTrouble?> _whyNot(Software now, AraServer rig) async {
    if (!now.wantsUpdate && now.putBack == null) return null;
    final said = now.suite?.blocked;
    if (!now.oldBridge && said?.problem != BoxProblem.busy) {
      return said?.problem == BoxProblem.nothingMissing ? null : said;
    }
    // An AlpacaBridge that can't say it for the whole rig, or one that takes a
    // silent Ara Server for a busy one.
    if (now.bridge?.running ?? false) {
      return const BoxTrouble(BoxProblem.otherUpdateRunning);
    }
    if (now.bridge?.rigBusy != null) return const BoxTrouble(BoxProblem.busy);
    return switch (await ref.read(rigUseProvider)(rig)) {
      RigUse.tracking => const BoxTrouble(BoxProblem.tracking),
      RigUse.unclear => const BoxTrouble(BoxProblem.rigUnclear),
      RigUse.busy || RigUse.busyOther => const BoxTrouble(BoxProblem.busy),
      RigUse.free || RigUse.nobody => now.oldBridge ? null : said,
    };
  }

  /// Update now.
  void update() {
    final rig = _rig;
    if (rig == null) return;
    unawaited(
      ref
          .read(boxSetupsProvider.notifier)
          .start(FoundBox.of(rig), update: true),
    );
  }

  /// An update is over: [run] saw last how the SBC is now. AlpacaBridge may have
  /// forgotten what the download server has, and the link needs a moment to come
  /// back.
  Future<void> _ended(BoxSetup run) async {
    final session = ++_session;
    _reading = null;
    final silent = run.trouble?.problem == BoxProblem.noAnswer;
    final suite = silent ? null : run.suite;
    state = Software(
      read: true,
      suite: suite ?? state.suite,
      bridge: state.bridge,
      looksOff: state.looksOff,
      // Nothing is on its way back from a silent SBC, or from one where not
      // every old version came back: the rig needs a look.
      returns: _away && !silent && suite?.putBack != PutBack.failed,
    );
    _returning?.cancel();
    if (state.returns) {
      _returning = Timer(_returnTime, () {
        if (ref.mounted) state = state.copyWith(returns: false);
      });
    }
    ref.invalidate(daemonVersionsProvider);
    // The download server may need long for its answer.
    await read();
    if (_still(session)) await check();
  }
}

/// Something can be installed, and nobody does so yet: the dot on Settings.
final updateWaitsProvider = Provider<bool>((ref) {
  if (!ref.watch(softwareProvider.select((s) => s.wantsUpdate))) return false;
  final host = ref.watch(activeServerProvider)?.hostname;
  return !ref.watch(
    boxSetupsProvider.select((all) => all[host]?.running ?? false),
  );
});

/// Why the rig does not answer, when that is no reason to warn anybody.
enum RigAway {
  /// Somebody shut it down, or restarted it.
  shutsDown,
  restarts,

  /// Its SBC gets new software.
  updates,

  /// The app is still asking which of these it is.
  asks,
}

/// Null: a rig that does not answer is lost. Everything that warns of a lost rig
/// asks this first.
final rigAwayProvider = Provider<RigAway?>((ref) {
  final (leaves, restart) = ref.watch(
    shutdownProvider.select((s) => (s.rigLeaves, s.restart)),
  );
  if (leaves) return restart ? RigAway.restarts : RigAway.shutsDown;
  final host = ref.watch(activeServerProvider)?.hostname;
  final updates = ref.watch(
    boxSetupsProvider.select((all) {
      final run = all[host];
      return run != null && run.update && run.running && !run.lost;
    }),
  );
  final (returns, asks) = ref.watch(
    softwareProvider.select((s) => (s.returns, s.asks)),
  );
  return updates || returns
      ? RigAway.updates
      : asks
      ? RigAway.asks
      : null;
});
