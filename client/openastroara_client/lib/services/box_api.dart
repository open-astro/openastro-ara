import 'dart:convert';

import 'package:dio/dio.dart';

import 'server_discovery_service.dart' show ServerDiscoveryService;

/// Why an SBC does not install, or did not finish. The words are in the arb
/// files; only [unknown] shows the box's own ([BoxTrouble.words]).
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
  unknown(null);

  const BoxProblem(this.code);
  final String? code;
}

/// A [problem] that stops a set-up. [words] are the box's own, for
/// [BoxProblem.unknown]. [failed]: it broke off; otherwise the box said no
/// before it changed anything.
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
      words: words is String && words.isNotEmpty ? words : code,
      failed: failed,
    );
  }

  final BoxProblem problem;
  final String? words;
  final bool failed;

  @override
  String toString() => 'BoxTrouble($problem, $words)';
}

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

/// What `suite/status` says: which parts of Ara the box has, whether the rest
/// can be installed, and how far that is. A missing or odd field reads as
/// "don't know", never as an error.
class SuiteStatus {
  SuiteStatus(Map<String, dynamic> value)
    : installed = {
        for (final p in _list(value['Packages']))
          if (_text(_map(p)['InstalledVersion']) != null) '${_map(p)['Name']}',
      },
      latest = {
        for (final p in _list(value['Packages']))
          '${_map(p)['Name']}': ?_text(_map(p)['LatestVersion']),
      },
      missing = {
        for (final name in _list(value['Missing'])) '$name',
      },
      checking = value['CheckInProgress'] == true,
      checkError = _text(value['CheckError']),
      canInstall = value['CanInstall'] == true,
      blocked = BoxTrouble.fromCode(
        value['BlockedCode'],
        words: value['BlockedText'],
      ),
      state = _state(_map(value['Installer'])),
      step = SuiteStep.values
          .where((s) => s.name == _map(value['Installer'])['Step'])
          .firstOrNull,
      failure = BoxTrouble.fromCode(
        _map(value['Installer'])['FailureCode'],
        words: _map(value['Installer'])['Detail'],
        failed: true,
      );

  static const server = 'openastroara-server';
  static const guider = 'openastro-guider';

  /// Package names; [latest] is what the download server has, by name.
  final Set<String> installed;
  final Map<String, String> latest;
  final Set<String> missing;

  final bool checking;
  final String? checkError;
  final bool canInstall;
  final BoxTrouble? blocked;

  final BoxInstallerState state;
  final SuiteStep? step;
  final BoxTrouble? failure;

  bool get running => state == BoxInstallerState.running;

  /// Whether Ara Server is still to come: it is not on this box, or an install
  /// runs. Null when the box can't say: it has Ara Server after an install that
  /// broke off, and may be a working rig by now.
  bool? get wantsSetUp => !installed.contains(server) || running
      ? true
      : state == BoxInstallerState.failed
      ? null
      : false;
}

/// What `update/status` says about AlpacaBridge itself.
class BridgeUpdate {
  BridgeUpdate(Map<String, dynamic> value)
    : available = value['UpdateAvailable'] == true,
      checking = value['CheckInProgress'] == true,
      checkError = _text(value['CheckError']),
      state = _state(_map(value['Installer']));

  final bool available;
  final bool checking;
  final String? checkError;
  final BoxInstallerState state;

  bool get running => state == BoxInstallerState.running;
}

/// The part of AlpacaBridge the app itself talks to: finding, setting up and
/// updating an SBC. Everything else on the rig goes through Ara Server
/// (ADR 0028).
///
/// Every call throws a [BoxTrouble] for a box that does not answer or says no,
/// so no caller reads a status code or an error number.
abstract class BoxClient {
  /// The name of the box's own Wi-Fi (`OpenAstro-65CD`), which tells one box
  /// from the next; null when it has none.
  Future<String?> name();

  /// Whether the internet keeps the box's clock right.
  Future<bool> clockKept();

  /// The box's clock, or null when it is too far off to say.
  Future<DateTime?> clock();
  Future<void> setClock(DateTime now);

  /// Null: this AlpacaBridge is too old to install Ara.
  Future<SuiteStatus?> suite();

  /// Asks the download server what it has, then answers as [suite].
  Future<SuiteStatus?> checkSuite();

  /// Starts the install, or joins one that already runs.
  Future<void> installSuite();

  Future<BridgeUpdate> bridge();
  Future<BridgeUpdate> checkBridge();
  Future<void> updateBridge();

  void close();
}

/// AlpacaBridge's own page, for its Wi-Fi.
Uri boxPage(String host) =>
    Uri.parse('http://$host:${ServerDiscoveryService.bridgePort}/');

/// [BoxClient] over `/management/v1/` (contract v1; a sample answer is in
/// `test/fixtures/suite_status.json`).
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
  Future<void> installSuite() async {
    try {
      await _ask('suite/install', write: true, wait: _checkTime);
    } on _Refused catch (no) {
      final now = await suite();
      if (now != null && now.running) return; // another app was first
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
  void close() => _dio.close(force: true);
}

/// The box answered, and said no. Stays inside this file, except from a call
/// where no caller expects a refusal: there it reads as the box's own words.
class _Refused extends BoxTrouble {
  const _Refused(this.number, String? words)
    : super(BoxProblem.unknown, words: words);
  final int number;

  BoxTrouble asTrouble() => number == BoxApi._notImplemented
      ? const BoxTrouble(BoxProblem.cannotInstall)
      : BoxTrouble(BoxProblem.unknown, words: words);
}
