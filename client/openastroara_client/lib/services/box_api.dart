import 'dart:convert';

import 'package:dio/dio.dart';

import 'server_discovery_service.dart' show ServerDiscoveryService;

/// Why an SBC does not install, or did not finish. The words are in the arb
/// files; [unknown], [aptRefused] and [internal] show the box's own, when it
/// gives some ([BoxTrouble.words]): only it knows which package or setting it is.
enum BoxProblem {
  // The box's own codes, as `suite/*` sends them.
  busy('busy'),
  tracking('tracking'),
  otherUpdateRunning('other_update_running'),
  nothingMissing('nothing_missing'),
  notOnServer('not_on_server'),
  noInternet('no_internet'),
  serverUnreachable('server_unreachable'),
  clockWrong('clock_wrong'),
  notEnoughSpace('not_enough_space'),
  aptRefused('apt_refused'),
  aptFailed('apt_failed'),
  notSupported('not_supported'),
  startFailed('start_failed'),
  interrupted('interrupted'),
  internal('internal'),

  // What the app sees by itself.
  noAnswer(null),

  /// AlpacaBridge is too old to install Ara, and there is no newer one.
  bridgeTooOld(null),
  bridgeUpdateFailed(null),

  /// It refuses its own update now: the rig is in use, or it updates already.
  bridgeRefused(null),

  /// AlpacaBridge was not installed as a package, so it cannot install.
  cannotInstall(null),

  /// Everything is installed, but Ara Server does not answer.
  araSilent(null),

  /// Ara Server is there and does not say clearly whether the rig is in use.
  rigUnclear(null),

  /// The SBC never heard the press.
  notStarted(null),
  unknown(null);

  const BoxProblem(this.code);
  final String? code;
}

/// A [problem] that stops a set-up. [words] are the box's own. [failed]: it
/// broke off; otherwise the box said no before it changed anything.
class BoxTrouble implements Exception {
  const BoxTrouble(this.problem, {this.words, this.failed = false});

  /// A code of the box, or null when it gives none.
  static BoxTrouble? fromCode(
    Object? code, {
    Object? words,
    bool failed = false,
  }) {
    if (code is! String || code.isEmpty) return null;
    final known = BoxProblem.values.where((p) => p.code == code).firstOrNull;
    return BoxTrouble(
      known ?? BoxProblem.unknown,
      words: words is String && words.isNotEmpty
          ? words
          : known == null
          ? code
          : null,
      failed: failed,
    );
  }

  final BoxProblem problem;
  final String? words;
  final bool failed;

  @override
  String toString() => 'BoxTrouble($problem, $words)';
}

/// Whether the old versions went back after an update that did not work:
/// `Installer.PutBack`.
enum PutBack { running, done, failed }

/// How far a root unit on the box is: `Installer.State` of `update/status` and
/// `suite/status`.
enum BoxInstallerState { idle, running, succeeded, failed, unavailable }

BoxInstallerState _state(Map<String, dynamic> installer) =>
    BoxInstallerState.values
        .where((s) => s.name == installer['State'])
        .firstOrNull ??
    BoxInstallerState.idle;

/// The steps of an install, in order.
enum SuiteStep { check, download, prepare, install, start, verify }

Map<String, dynamic> _map(Object? value) =>
    value is Map ? value.cast<String, dynamic>() : const {};

List<Object?> _list(Object? value) => value is List ? value : const [];

String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

DateTime? _time(Object? seconds) => seconds is num
    ? DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000, isUtc: true)
    : null;

/// One package on the box. [latest] is what the download server has, null until
/// a check found it. AlpacaBridge alone compares the two ([newer]).
class SuitePart {
  const SuitePart({
    this.title,
    this.installed,
    this.latest,
    this.newer = false,
  });

  /// Its name where the box writes sentences.
  final String? title;
  final String? installed;
  final String? latest;

  /// The download server has a newer one than is installed.
  final bool newer;

  /// Newer than the released one: somebody built it by hand. It stays.
  bool get ahead =>
      installed != null && latest != null && latest != installed && !newer;
}

/// What `suite/status` says: which parts of Ara the box has, whether the rest
/// or something newer can be installed, and how far that is. A missing or odd
/// field reads as "don't know", never as an error.
class SuiteStatus {
  SuiteStatus(Map<String, dynamic> value)
    : contract = switch (value['ContractVersion']) {
        final int version => version,
        _ => 1,
      },
      parts = {
        for (final p in _list(value['Packages']))
          '${_map(p)['Name']}': SuitePart(
            title: _text(_map(p)['Title']),
            installed: _text(_map(p)['InstalledVersion']),
            latest: _text(_map(p)['LatestVersion']),
            newer: _map(p)['UpdateAvailable'] == true,
          ),
      },
      missing = {
        for (final name in _list(value['Missing'])) '$name',
      },
      newer = value['UpdateAvailable'] == true,
      checkedAt = _time(value['CheckedAt']),
      checking = value['CheckInProgress'] == true,
      // The words are technical: only a known code says more than "failed".
      checkTrouble =
          BoxTrouble.fromCode(value['CheckErrorCode']) ??
          (_text(value['CheckError']) == null
              ? null
              : const BoxTrouble(BoxProblem.serverUnreachable)),
      canInstall = value['CanInstall'] == true,
      blocked = BoxTrouble.fromCode(
        value['BlockedCode'],
        words: value['BlockedText'],
      ),
      state = _state(_map(value['Installer'])),
      step = SuiteStep.values
          .where((s) => s.name == _map(value['Installer'])['Step'])
          .firstOrNull,
      startedAt = _time(_map(value['Installer'])['StartedAt']),
      putBack = PutBack.values
          .where((p) => p.name == _map(value['Installer'])['PutBack'])
          .firstOrNull,
      failure = BoxTrouble.fromCode(
        _map(value['Installer'])['FailureCode'],
        // After the way back they are about that too, which [putBack] says.
        words: _map(value['Installer'])['PutBack'] == null
            ? _map(value['Installer'])['Detail']
            : null,
        failed: true,
      );

  static const bridge = 'alpacabridge';
  static const server = 'openastroara-server';
  static const guider = 'openastro-guider';

  /// 1 only installs what is missing; from 2 on it also updates what is there.
  final int contract;

  /// By package name.
  final Map<String, SuitePart> parts;
  final Set<String> missing;

  /// The download server has something newer for an installed part.
  final bool newer;

  /// The last look at the download server, also one that failed
  /// ([checkTrouble]). Null after a restart of AlpacaBridge, and after a check
  /// without a trouble when checks are switched off on this SBC.
  final DateTime? checkedAt;
  final bool checking;
  final BoxTrouble? checkTrouble;
  final bool canInstall;
  final BoxTrouble? blocked;

  final BoxInstallerState state;
  final SuiteStep? step;

  /// Names the run: another time is another run.
  final DateTime? startedAt;
  final PutBack? putBack;
  final BoxTrouble? failure;

  bool get running => state == BoxInstallerState.running;

  /// The part that does not answer after a run that changed it, or left it as it
  /// was: the box's words for `start_failed` begin with its name.
  String? get silentPart {
    if (failure case BoxTrouble(
      problem: BoxProblem.startFailed,
      :final words?,
    )) {
      for (final MapEntry(:key, :value) in parts.entries) {
        if (value.title case final title? when words.startsWith(title)) {
          return key;
        }
      }
    }
    return null;
  }

  Set<String> get installed => {
    for (final MapEntry(:key, :value) in parts.entries)
      if (value.installed != null) key,
  };

  /// What the download server has, by name.
  Map<String, String> get latest => {
    for (final MapEntry(:key, :value) in parts.entries) key: ?value.latest,
  };

  /// There is something to install: a newer part, or one that is not there.
  bool get wantsUpdate => newer || missing.isNotEmpty;

  /// A good check found nothing newer. Anything less is "don't know".
  bool get upToDate =>
      contract >= 2 &&
      _checked &&
      !wantsUpdate &&
      parts.values.every((p) => p.latest != null);

  /// The parts that the download server does not have, after a good check.
  Set<String> get notOnServer => {
    if (_checked)
      for (final MapEntry(:key, :value) in parts.entries)
        if (value.latest == null) key,
  };

  bool get _checked => checkedAt != null && checkTrouble == null && !checking;

  /// Whether Ara Server is still to come. Null when the box can't say: an
  /// install or an update goes on, or broke off, and this may be a working rig
  /// whose Ara Server is only half unpacked.
  bool? get wantsSetUp => switch (state) {
    BoxInstallerState.running || BoxInstallerState.failed => null,
    _ => !installed.contains(server),
  };
}

/// What `update/status` says about AlpacaBridge itself.
class BridgeUpdate {
  BridgeUpdate(Map<String, dynamic> value)
    : part = SuitePart(
        installed: _text(value['InstalledVersion']),
        latest: _text(value['LatestVersion']),
        newer: value['UpdateAvailable'] == true,
      ),
      checkedAt = _time(value['CheckedAt']),
      checking = value['CheckInProgress'] == true,
      checkError = _text(value['CheckError']),
      rigBusy = _text(value['RigBusy']),
      state = _state(_map(value['Installer']));

  final SuitePart part;
  final DateTime? checkedAt;
  final bool checking;
  final String? checkError;

  /// Why its own cameras and mounts allow no update now, in its own words; one
  /// from before it could tell says nothing.
  final String? rigBusy;
  final BoxInstallerState state;

  bool get available => part.newer;
  bool get running => state == BoxInstallerState.running;
}

/// Where the SBC stands with Tailscale: `State` of `tailscale/status`.
enum TailscaleState {
  /// AlpacaBridge was not installed as a package, so it cannot install.
  unavailable('unavailable'),
  notInstalled('not_installed'),
  installing('installing'),
  off('off'),
  connecting('connecting'),
  needsLogin('needs_login'),

  /// The owner of the Tailscale network has to let the SBC in.
  needsApproval('needs_approval'),
  connected('connected'),

  /// The sign-in ran out.
  expired('expired'),

  /// Installed, but silent: whether the SBC is connected, nobody knows.
  notAnswering('not_answering'),

  /// One that this app does not know yet.
  unknown(null);

  const TailscaleState(this.code);
  final String? code;
}

/// What `tailscale/status` says (contract v1). A missing or odd field reads as
/// "don't know", never as an error.
class TailscaleStatus {
  TailscaleStatus(Map<String, dynamic> value)
    : state =
          TailscaleState.values
              .where((s) => s.code != null && s.code == value['State'])
              .firstOrNull ??
          TailscaleState.unknown,
      action = _text(value['Action']),
      failure = BoxTrouble.fromCode(
        // A text without a code is a reason too.
        _text(value['ErrorCode']) ?? value['ErrorText'],
        words: value['ErrorText'],
        failed: true,
      ),
      linked = value['Linked'] == true,
      loginUrl = switch (Uri.tryParse(_text(value['LoginUrl']) ?? '')) {
        final url? when url.isScheme('https') && url.host.isNotEmpty => url,
        _ => null,
      },
      account = _text(value['Account']),
      name = _text(value['DnsName']),
      addresses = [for (final a in _list(value['Addresses'])) ?_text(a)],
      expiresAt = _time(value['KeyExpiresAt']),
      neverExpires = value['KeyNeverExpires'] == true,
      viaTailscale = value['ViaTailscale'] == true;

  final TailscaleState state;

  /// What the SBC is doing now (`on`, `off`, `unlink`); null when nothing.
  final String? action;

  /// Why the last action did not work.
  final BoxTrouble? failure;

  /// The SBC belongs to a Tailscale account, also while it is off.
  final bool linked;

  /// Where a person signs in. Whoever has it can link the SBC, so it goes into
  /// no log.
  final Uri? loginUrl;
  final String? account;

  /// The full name, `rig.tailnet.ts.net`.
  final String? name;
  final List<String> addresses;

  /// When the sign-in runs out; null without [neverExpires] is "don't know".
  final DateTime? expiresAt;
  final bool neverExpires;

  /// This answer came through Tailscale: turning it off cuts the app off.
  final bool viaTailscale;

  /// Another answer will follow soon.
  bool get moving =>
      action != null ||
      const {
        TailscaleState.installing,
        TailscaleState.connecting,
        TailscaleState.needsLogin,
        TailscaleState.needsApproval,
      }.contains(state);
}

/// The part of AlpacaBridge the app itself talks to: finding, setting up and
/// updating an SBC, and its remote access. Everything else on the rig goes through Ara Server
/// (ADR 0028).
///
/// Every call throws a [BoxTrouble] for a box that does not answer or says no,
/// so no caller reads a status code or an error number.
abstract class BoxClient {
  /// The name of the box's own Wi-Fi (`OpenAstro-65CD`), which tells one box
  /// from the next; null when it has none.
  Future<String?> name();

  /// Whether this is OpenAstro's own AlpacaBridge, and not another Alpaca
  /// server at the address of a rig.
  Future<bool> ours();

  /// Whether the internet keeps the box's clock right.
  Future<bool> clockKept();

  /// The box's clock, or null when it is too far off to say.
  Future<DateTime?> clock();
  Future<void> setClock(DateTime now);

  /// Null: this AlpacaBridge is too old to install Ara.
  Future<SuiteStatus?> suite();

  /// Asks the download server what it has, then answers as [suite].
  Future<SuiteStatus?> checkSuite();

  /// Starts an install or an update, or joins one that already runs, and answers
  /// as [suite].
  Future<SuiteStatus> installSuite();

  Future<BridgeUpdate> bridge();
  Future<BridgeUpdate> checkBridge();
  Future<void> updateBridge();

  /// Null: this AlpacaBridge is too old for remote access.
  Future<TailscaleStatus?> tailscale();

  /// Each starts its work and answers at once as [tailscale]. Saying it again
  /// changes nothing.
  Future<TailscaleStatus?> tailscaleOn();
  Future<TailscaleStatus?> tailscaleOff();

  /// Takes the SBC out of the Tailscale account it belongs to.
  Future<TailscaleStatus?> tailscaleUnlink();

  void close();
}

/// AlpacaBridge's own page, for its Wi-Fi.
Uri boxPage(String host) =>
    Uri.parse('http://$host:${ServerDiscoveryService.bridgePort}/');

/// [BoxClient] over `/management/v1/` (the sample answers of both contracts are
/// in `test/fixtures/suite_status.json` and `tailscale_status.json`).
class BoxApi implements BoxClient {
  BoxApi(String host, {Dio? dio, int port = ServerDiscoveryService.bridgePort})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'http://$host:$port',
              connectTimeout: const Duration(seconds: 3),
              receiveTimeout: const Duration(seconds: 5),
            ),
          );

  final Dio _dio;

  /// The box fetches a list from the internet before it answers a check.
  static const _checkTime = Duration(seconds: 90);

  /// `NotImplemented`: the helper that installs is not on this box.
  static const _notImplemented = 0x400;

  /// `InvalidOperation`: not now.
  static const _invalidOperation = 0x40B;

  /// The `Value` of an answer, or a [_Refused] when the box says no.
  Future<Object?> _ask(
    String path, {
    bool write = false,
    Object? body,
    Duration? wait,
  }) async {
    final Response<dynamic> res;
    try {
      res = await _dio.request<dynamic>(
        '/management/v1/$path',
        data: body,
        options: Options(
          method: write ? 'POST' : 'GET',
          receiveTimeout: wait,
          validateStatus: (_) => true,
        ),
      );
    } on DioException {
      throw const BoxTrouble(BoxProblem.noAnswer);
    }
    var data = res.data;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } on FormatException {
        data = null;
      }
    }
    final status = res.statusCode ?? 0;
    // Up, but not ready yet (it is starting).
    if (status >= 500) throw const BoxTrouble(BoxProblem.noAnswer);
    final answer = _map(data);
    final error = answer['ErrorNumber'];
    if (status != 200 || error is! num || error != 0) {
      throw _Refused(
        error is num ? error.toInt() : status,
        _text(answer['ErrorMessage']),
        status: status,
      );
    }
    return answer['Value'];
  }

  @override
  Future<String?> name() async {
    try {
      final ap = _map(await _ask('wifi/ap'));
      return ap['Configured'] == true ? _text(ap['Ssid']) : null;
    } on BoxTrouble {
      return null;
    }
  }

  @override
  Future<bool> ours() async {
    try {
      return ServerDiscoveryService.isOurBridge(await _ask('description'));
    } on _Refused {
      return false;
    }
  }

  @override
  Future<bool> clockKept() async =>
      _map(await _ask('description'))['ClockSynchronized'] == true;

  @override
  Future<DateTime?> clock() async {
    try {
      final epoch = await _ask('synctime');
      return epoch is num
          ? DateTime.fromMillisecondsSinceEpoch(
              epoch.toInt() * 1000,
              isUtc: true,
            )
          : null;
    } on _Refused {
      return null; // before 2000 or after 2100
    }
  }

  @override
  Future<void> setClock(DateTime now) => _ask(
    'synctime',
    write: true,
    body: {'Epoch': now.millisecondsSinceEpoch ~/ 1000},
  );

  @override
  Future<SuiteStatus?> suite() async {
    try {
      return SuiteStatus(_map(await _ask('suite/status')));
    } on _Refused {
      return null;
    }
  }

  @override
  Future<SuiteStatus?> checkSuite() async {
    try {
      return SuiteStatus(
        _map(await _ask('suite/check', write: true, wait: _checkTime)),
      );
    } on _Refused {
      // A check that failed: the status says why.
      return suite();
    }
  }

  @override
  Future<SuiteStatus> installSuite() async {
    try {
      return SuiteStatus(
        _map(await _ask('suite/install', write: true, wait: _checkTime)),
      );
    } on _Refused catch (no) {
      final now = await suite();
      if (now != null && now.running) return now; // another app was first
      throw now?.blocked ?? no.asTrouble();
    }
  }

  @override
  Future<BridgeUpdate> bridge() async {
    try {
      return await _bridge('update/status');
    } on _Refused {
      throw const BoxTrouble(BoxProblem.cannotInstall);
    }
  }

  @override
  Future<BridgeUpdate> checkBridge() async {
    try {
      return await _bridge('update/check', write: true);
    } on _Refused catch (no) {
      if (no.number == _notImplemented) {
        throw const BoxTrouble(BoxProblem.cannotInstall);
      }
      return bridge(); // it says why the check failed
    }
  }

  @override
  Future<void> updateBridge() async {
    try {
      await _ask('update/install', write: true, wait: _checkTime);
    } on _Refused catch (no) {
      if ((await bridge()).running) return; // another app was first
      throw no.number == _invalidOperation
          ? const BoxTrouble(BoxProblem.bridgeRefused)
          : no.asTrouble();
    }
  }

  Future<BridgeUpdate> _bridge(String path, {bool write = false}) async =>
      BridgeUpdate(
        _map(await _ask(path, write: write, wait: write ? _checkTime : null)),
      );

  @override
  Future<TailscaleStatus?> tailscale() async {
    try {
      return TailscaleStatus(_map(await _ask('tailscale/status')));
    } on _Refused catch (no) {
      if (no.status == 404) return null; // by now too: it was replaced
      rethrow;
    }
  }

  @override
  Future<TailscaleStatus?> tailscaleOn() => _tailscale('on');
  @override
  Future<TailscaleStatus?> tailscaleOff() => _tailscale('off');
  @override
  Future<TailscaleStatus?> tailscaleUnlink() => _tailscale('unlink');

  Future<TailscaleStatus?> _tailscale(String action) async {
    try {
      return TailscaleStatus(
        _map(await _ask('tailscale/$action', write: true)),
      );
    } on _Refused catch (no) {
      if (no.status == 404) return null;
      throw no.number == _invalidOperation
          ? const BoxTrouble(BoxProblem.otherUpdateRunning)
          : no.asTrouble();
    }
  }

  @override
  void close() => _dio.close(force: true);
}

/// The box answered, and said no. Stays inside this file, except from a call
/// where no caller expects a refusal: there it reads as the box's own words.
class _Refused extends BoxTrouble {
  const _Refused(this.number, String? words, {this.status = 200})
    : super(BoxProblem.unknown, words: words);
  final int number;

  /// Of HTTP: 404 is a route that this AlpacaBridge does not have.
  final int status;

  BoxTrouble asTrouble() => number == BoxApi._notImplemented
      ? const BoxTrouble(BoxProblem.cannotInstall)
      : BoxTrouble(BoxProblem.unknown, words: words);
}
