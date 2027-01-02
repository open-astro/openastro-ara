import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/box_api.dart';
import 'package:openastroara/services/server_api.dart';
import 'package:openastroara/services/server_discovery_service.dart';
import 'package:openastroara/state/box_state.dart';
import 'package:openastroara/state/server_state.dart';

/// What AlpacaBridge answers to `suite/status` for an SBC in [state] (`missing`,
/// `update_available`, `up_to_date`, `running`, `succeeded`, `put_back`,
/// `blocked`, `failed`). The file is the one AlpacaBridge tests its own answers
/// against (contract v2); neither repository changes it alone.
Map<String, dynamic> suiteSample(String state) =>
    (jsonDecode(File('test/fixtures/suite_status.json').readAsStringSync())
            as Map<String, dynamic>)[state]
        as Map<String, dynamic>;

/// The same for `tailscale/status` (contract v1): `not_installed`, `installing`,
/// `needs_login`, `connected`, `off_linked`, `failed_install`, `not_answering`,
/// `needs_login_hidden`.
Map<String, dynamic> tailscaleSample(String state) =>
    (jsonDecode(File('test/fixtures/tailscale_status.json').readAsStringSync())
            as Map<String, dynamic>)[state]
        as Map<String, dynamic>;

/// An SBC as its AlpacaBridge answers for it. A test turns its knobs, as the
/// box itself would change; [told] is every write that reached it.
class FakeBox implements HttpClientAdapter {
  FakeBox({
    this.knowsSuite = true,
    this.newerBridge = false,
    this.clockKept = true,
    this.hotspot = 'OpenAstro-65CD',
  });

  /// The SBC of a working rig, for which the download server has a newer
  /// AlpacaBridge and a newer Ara Server.
  factory FakeBox.rig({bool knowsSuite = true, bool newerBridge = false}) =>
      FakeBox(knowsSuite: knowsSuite, newerBridge: newerBridge)
        ..serverInstalled = true
        ..guiderInstalled = true
        ..rigUp = true
        ..onServer[SuiteStatus.bridge] = '7.2.0'
        ..onServer[SuiteStatus.server] = '0.9.1';

  /// 1: from before it could update what is installed.
  int contract = 2;

  /// What is installed, for the parts that are, and what the download server
  /// has. A part in [handBuilt] is newer than the released one.
  final versions = {
    SuiteStatus.bridge: '7.1.0',
    SuiteStatus.server: '0.9.0',
    SuiteStatus.guider: '3.1.0',
  };
  final onServer = {
    SuiteStatus.bridge: '7.1.0',
    SuiteStatus.server: '0.9.0',
    SuiteStatus.guider: '3.1.0',
  };
  final handBuilt = <String>{};

  /// Its last look at the download server; null after a restart.
  int? checkedAt = 1790535600;

  /// The same as `update/*` tells it, where that is another time.
  int? bridgeCheckedAt;

  /// Why every look fails.
  String? checkCode;

  /// It looks at no download server at all.
  bool neverLooks = false;

  /// Another maker's Alpaca server.
  bool foreign = false;

  /// Its Host check knows no such name: it refuses every question.
  bool refusesHost = false;

  /// False: an AlpacaBridge from before `suite/*`.
  bool knowsSuite;

  /// The download server has an AlpacaBridge that knows `suite/*`.
  bool newerBridge;
  bool clockKept;
  Duration clockOff = Duration.zero;
  bool clockRefused = false;
  String? hotspot;

  bool off = false;

  /// Its addresses ([overrides] adds the first); nothing answers elsewhere.
  final addresses = <String>{};

  /// How long the next answers take. They still say how it was when asked.
  Duration slow = Duration.zero;

  /// The same for a look at the download server alone.
  Duration slowCheck = Duration.zero;

  /// The answer to the next press of an install gets lost on the way.
  bool losesAnswer = false;

  /// Which of the next `suite/status` answers gets lost: 1 is the first.
  int losesSuite = 0;
  bool serverInstalled = false;
  bool guiderInstalled = false;

  /// Ara Server answers on its own port.
  bool rigUp = false;

  /// How many of the next questions to it get no answer.
  int rigMisses = 0;

  /// What it says to "may this rig be updated now?": free as long as it is up.
  RigUse? rigUse;

  /// Its next answers to that, before [rigUse] counts.
  final nextUse = <RigUse>[];

  /// How often it was asked that.
  int askedUse = 0;

  /// Why AlpacaBridge's own cameras and mounts allow no update.
  String? bridgeBusy;

  /// Its answer is one that the app can't read.
  bool rigIsOdd = false;

  String? blocked;
  String? blockedText;
  String? checkError;

  /// The installer refuses a press with these words.
  String? refusal;

  /// AlpacaBridge refuses its own update with this number and these words.
  (int, String)? updateRefusal;

  String updater = 'idle';
  String installer = 'idle';
  String? step;
  String? failure;

  /// What it says of [failure] in its own words.
  String? detail;
  String? putBack;
  int? startedAt;

  /// The next press goes on with an update that a power cut broke off, so its
  /// run keeps [startedAt].
  bool repairs = false;

  /// The next press of an install never arrives.
  bool losesPress = false;

  /// Answers this for `suite/status`, whatever the knobs say.
  Map<String, dynamic>? sample;

  /// The next [client] fails with an error that no caller foresaw.
  bool clientIsOdd = false;

  final told = <String>[];

  /// What it says to `tailscale/status`; null: from before remote access.
  Map<String, dynamic>? tailscale = tailscaleSample('not_installed');

  /// What the next `on`, `off` and `unlink` lead to.
  final tailscaleNext = <String, Map<String, dynamic>>{
    'on': tailscaleSample('installing'),
    'off': tailscaleSample('off_linked'),
    'unlink': tailscaleSample('not_installed')..['State'] = 'off',
  };

  /// It refuses `on`, `off` and `unlink` with this number.
  int? tailscaleRefusal;

  /// How many questions reached it that change nothing.
  int asked = 0;
  int? clockSet;

  /// One question, as `(HTTP status, body)`.
  (int, Object?) answer(String method, String path, Object? body) {
    final sub = path.replaceFirst('/management/v1/', '');
    method == 'GET' ? asked++ : told.add(sub);
    (int, Object?) ok(Object? value) => (
      200,
      {'Value': value, 'ErrorNumber': 0, 'ErrorMessage': ''},
    );
    (int, Object?) no(int number, String words) => (
      200,
      {'ErrorNumber': number, 'ErrorMessage': words},
    );

    if (refusesHost) {
      return (
        403,
        {
          'ErrorNumber': 0x401,
          'ErrorMessage': "Host 'rig.lan' is not allowed; open the web UI by "
              'IP address and add it under Allowed host names',
        },
      );
    }
    switch (sub) {
      case 'description':
        return ok({
          'ServerName': 'AlpacaHTTP',
          'Manufacturer': foreign ? 'Somebody else' : 'OpenAstro.net',
          'ManufacturerVersion': '7.1.0',
          'ClockSynchronized': clockKept,
          'SyncSystemClockFromClients': true,
        });
      case 'wifi/ap':
        return ok({'Configured': hotspot != null, 'Ssid': ?hotspot});
      case 'synctime' when method == 'GET':
        return ok(
          DateTime.now().add(clockOff).millisecondsSinceEpoch ~/ 1000,
        );
      case 'synctime':
        if (clockRefused) return no(0x500, 'no CAP_SYS_TIME');
        clockSet = (body as Map)['Epoch'] as int;
        clockOff = Duration.zero;
        return ok(clockSet);
      case 'update/install' when updateRefusal != null:
        return no(updateRefusal!.$1, updateRefusal!.$2);
      case 'update/status' || 'update/check' || 'update/install':
        if (sub == 'update/install') updater = 'running';
        return ok({
          'InstalledVersion': versions[SuiteStatus.bridge],
          'LatestVersion': newerBridge ? '7.2.0' : versions[SuiteStatus.bridge],
          'UpdateAvailable': newerBridge,
          'CheckedAt': bridgeCheckedAt ?? checkedAt,
          'CheckInProgress': false,
          'CheckError': checkError,
          'RigBusy': bridgeBusy,
          'Installer': {'State': updater},
        });
      case _ when sub.startsWith('tailscale/'):
        if (tailscale == null || foreign) {
          return (404, {'ErrorNumber': 0x400, 'ErrorMessage': 'Not found'});
        }
        if (sub != 'tailscale/status') {
          if (tailscaleRefusal case final number?) return no(number, 'Not now.');
          tailscale = tailscaleNext[sub.split('/').last];
        }
        return ok(tailscale);
      case _ when !knowsSuite || foreign:
        return (404, {'ErrorNumber': 0x400, 'ErrorMessage': 'Not found'});
      case 'suite/install' when installer == 'running' && refusal == null:
        return no(0x40B, 'The installation is already running.');
      case 'suite/install' when refusal != null:
        return no(0x40B, refusal!);
      case 'suite/status' when sample != null:
        return ok(sample);
      case 'suite/status' || 'suite/check' || 'suite/install':
        if (sub == 'suite/install') {
          installer = 'running';
          step = 'check';
          failure = detail = putBack = null;
          if (!repairs) startedAt = (startedAt ?? 1798216567) + 1;
        }
        if (sub == 'suite/check' && !neverLooks) {
          checkedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        }
        return ok(_suite());
    }
    return (404, {'ErrorNumber': 0x401, 'ErrorMessage': 'Unknown: $sub'});
  }

  Map<String, dynamic> _suite() {
    final value = suiteSample('missing');
    final trouble =
        checkCode ?? (checkError == null ? null : 'server_unreachable');
    final looked = checkedAt != null && trouble == null;
    final missing = [
      if (!serverInstalled) SuiteStatus.server,
      if (!guiderInstalled) SuiteStatus.guider,
    ];
    for (final part in (value['Packages'] as List).cast<Map<String, dynamic>>()) {
      final name = part['Name'] as String;
      final latest = looked ? onServer[name] : null;
      part['InstalledVersion'] = missing.contains(name) ? null : versions[name];
      part['LatestVersion'] = latest;
      part['UpdateAvailable'] =
          latest != null &&
          !missing.contains(name) &&
          !handBuilt.contains(name) &&
          latest != versions[name];
      if (contract < 2) part.remove('UpdateAvailable');
    }
    final newer = (value['Packages'] as List).any((p) => p['UpdateAvailable'] == true);
    final running = installer == 'running';
    final code = running
        ? 'other_update_running'
        : missing.isEmpty && !newer && installer != 'failed'
        ? 'nothing_missing'
        : blocked ?? (missing.isEmpty ? null : trouble);
    value
      ..['ContractVersion'] = contract
      ..['Missing'] = missing
      ..['UpdateAvailable'] = newer
      ..['CheckedAt'] = checkedAt
      ..['CheckError'] = checkError ?? (trouble == null ? null : 'curl: (6)')
      ..['CheckErrorCode'] = trouble
      ..['CanInstall'] = code == null
      ..['BlockedCode'] = code
      ..['BlockedText'] = blockedText
      ..['Installer'] = {
        ...value['Installer'] as Map,
        'State': installer,
        'Step': step,
        'StartedAt': startedAt,
        'PutBack': putBack,
        'FailureCode': failure,
        'Detail': detail ?? '',
      };
    if (contract < 2) {
      value
        ..remove('UpdateAvailable')
        ..remove('CheckErrorCode');
      (value['Installer'] as Map)
        ..remove('StartedAt')
        ..remove('PutBack');
    }
    return value;
  }

  /// The run worked: everything has the version of the download server, and
  /// AlpacaBridge forgot its last look when it started again.
  void finish() {
    versions.addAll(onServer);
    serverInstalled = guiderInstalled = rigUp = true;
    installer = 'succeeded';
    step = 'verify';
    checkedAt = null;
  }

  /// The run failed for [code], in its own [words], and [back]: the
  /// way back to the old versions.
  void breakOff(String code, {String? back, String? words}) {
    installer = 'failed';
    failure = code;
    detail = words;
    putBack = back;
    rigUp = back != 'failed';
  }

  /// [BoxApi] itself, over this box instead of a network.
  BoxClient client(String host) {
    if (clientIsOdd) {
      clientIsOdd = false;
      return _OddClient(host);
    }
    return BoxApi(
      host,
      dio: Dio(BaseOptions(baseUrl: 'http://$host:6800'))
        ..httpClientAdapter = this,
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (off ||
        addresses.isNotEmpty && !addresses.contains(options.uri.host)) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'the SBC is off',
      );
    }
    if (losesPress && options.path.endsWith('/install')) {
      losesPress = false;
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'a gap in the Wi-Fi',
      );
    }
    final (status, body) = answer(options.method, options.path, options.data);
    final wait = options.path.endsWith('/check') ? slow + slowCheck : slow;
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    final lost = losesAnswer && options.path.endsWith('/install');
    if (lost ||
        options.path.endsWith('suite/status') && losesSuite > 0 && --losesSuite == 0) {
      if (lost) losesAnswer = false;
      throw DioException.receiveTimeout(
        timeout: Duration.zero,
        requestOptions: options,
      );
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}

  /// A network on which only this box is, by its name at [host].
  ServerDiscoveryService network(String host) => ServerDiscoveryService(
    mdnsSource: () => const Stream<AraServer>.empty(),
    sweepSource: () => const Stream<AraServer>.empty(),
    localAddresses: () async => const ['192.0.2.5'],
    sweepHosts: () async => [...addresses],
    probeBridge: (asked) async => off
        ? null
        : asked == ServerDiscoveryService.sbcName
        ? BridgeHost(host)
        : addresses.contains(asked)
        ? BridgeHost(asked)
        : null,
    probeHost: (asked) async => ProbeResult(
      answered: true,
      server: rigUp ? AraServer(hostname: asked, port: 5555) : null,
    ),
  );

  Future<RigUse> use(AraServer at) async {
    askedUse++;
    if (nextUse.isNotEmpty) return nextUse.removeAt(0);
    return rigUse ?? (rigUp && !off ? RigUse.free : RigUse.nobody);
  }

  Future<ServerInfo> rigInfo(AraServer at) async => rigIsOdd
      ? throw TypeError()
      : rigUp && rigMisses-- <= 0
      ? const ServerInfo(
          name: 'openastro',
          version: '0.9.0',
          apiVersion: 'v1',
          uuid: 'new-rig',
        )
      : throw const SocketException('refused');

  /// For a container that meets this box at [host], and [others] at theirs.
  List<Object> overrides(String host, {Map<String, FakeBox> others = const {}}) {
    addresses.add(host);
    others.forEach((at, box) => box.addresses.add(at));
    FakeBox on(String at) => others[at] ?? this;
    return [
      discoveryServiceProvider.overrideWithValue(network(host)),
      boxClientProvider.overrideWithValue((at) => on(at).client(at)),
      newRigInfoProvider.overrideWithValue((rig) => on(rig.hostname).rigInfo(rig)),
      rigUseProvider.overrideWithValue((rig) => on(rig.hostname).use(rig)),
    ];
  }
}

class _OddClient extends BoxApi {
  _OddClient(super.host);
  @override
  Future<SuiteStatus?> suite() async => throw StateError('odd');
}
