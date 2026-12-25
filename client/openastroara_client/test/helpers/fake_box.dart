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
/// `running`, `failed`). The file is the one AlpacaBridge tests its own answers
/// against (contract v1); neither repository changes it alone.
Map<String, dynamic> suiteSample(String state) =>
    (jsonDecode(File('test/fixtures/suite_status.json').readAsStringSync())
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

  /// Answers this for `suite/status`, whatever the knobs say.
  Map<String, dynamic>? sample;

  /// The next [client] fails with an error that no caller foresaw.
  bool clientIsOdd = false;

  final told = <String>[];
  int? clockSet;

  /// One question, as `(HTTP status, body)`.
  (int, Object?) answer(String method, String path, Object? body) {
    final sub = path.replaceFirst('/management/v1/', '');
    if (method != 'GET') told.add(sub);
    (int, Object?) ok(Object? value) => (
      200,
      {'Value': value, 'ErrorNumber': 0, 'ErrorMessage': ''},
    );
    (int, Object?) no(int number, String words) => (
      200,
      {'ErrorNumber': number, 'ErrorMessage': words},
    );

    switch (sub) {
      case 'description':
        return ok({
          'ServerName': 'AlpacaHTTP',
          'Manufacturer': 'OpenAstro.net',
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
          'UpdateAvailable': newerBridge,
          'CheckInProgress': false,
          'CheckError': checkError,
          'Installer': {'State': updater},
        });
      case _ when !knowsSuite:
        return (404, {'ErrorNumber': 0x400, 'ErrorMessage': 'Not found'});
      case 'suite/install' when refusal != null:
        return no(0x40B, refusal!);
      case 'suite/status' when sample != null:
        return ok(sample);
      case 'suite/status' || 'suite/check' || 'suite/install':
        if (sub == 'suite/install') {
          installer = 'running';
          step = 'check';
        }
        final value = suiteSample('missing');
        if (serverInstalled) {
          (value['Packages'] as List)[1]['InstalledVersion'] = '0.9.0';
        }
        if (guiderInstalled) {
          (value['Packages'] as List)[2]['InstalledVersion'] = '2.2.0';
        }
        value['Missing'] = [
          if (!serverInstalled) 'openastroara-server',
          if (!guiderInstalled) 'openastro-guider',
        ];
        value['CheckError'] = checkError;
        value['CanInstall'] = blocked == null;
        value['BlockedCode'] = blocked;
        value['BlockedText'] = blockedText;
        value['Installer'] = {
          ...value['Installer'] as Map,
          'State': installer,
          'Step': step,
          'FailureCode': failure,
        };
        return ok(value);
    }
    return (404, {'ErrorNumber': 0x401, 'ErrorMessage': 'Unknown: $sub'});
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
    final (status, body) = answer(options.method, options.path, options.data);
    if (slow > Duration.zero) await Future<void>.delayed(slow);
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

  /// For a container that meets this box at [host].
  List<Object> overrides(String host) {
    addresses.add(host);
    return [
      discoveryServiceProvider.overrideWithValue(network(host)),
      boxClientProvider.overrideWithValue(client),
      newRigInfoProvider.overrideWithValue(rigInfo),
    ];
  }
}

class _OddClient extends BoxApi {
  _OddClient(super.host);
  @override
  Future<SuiteStatus?> suite() async => throw StateError('odd');
}
