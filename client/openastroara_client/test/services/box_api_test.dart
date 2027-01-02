import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/box_api.dart';

import '../helpers/fake_box.dart';

/// [BoxApi] over real HTTP, against [FakeBox] as a server.
void main() {
  late HttpServer server;
  late BoxApi api;
  late FakeBox box;
  late List<String> bodies;

  setUp(() async {
    box = FakeBox();
    bodies = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = await utf8.decodeStream(request);
      bodies.add('${request.method} ${request.uri.path} $body'.trim());
      final (status, answer) = box.off
          ? (503, 'starting')
          : box.answer(
              request.method,
              request.uri.path,
              body.isEmpty ? null : jsonDecode(body),
            );
      request.response
        ..statusCode = status
        ..headers.contentType = box.off ? ContentType.text : ContentType.json
        ..write(answer is String ? answer : jsonEncode(answer));
      await request.response.close();
    });
    api = BoxApi('127.0.0.1', port: server.port);
  });

  tearDown(() async {
    api.close();
    await server.close(force: true);
  });

  test('the stored status of an SBC without Ara reads as the contract has it', () async {
    final suite = (await api.suite())!;
    expect(suite.installed, {'alpacabridge'});
    expect(suite.missing, {SuiteStatus.server, SuiteStatus.guider});
    expect(suite.latest, {
      'alpacabridge': '7.1.0',
      SuiteStatus.server: '0.9.0',
      SuiteStatus.guider: '3.1.0',
    });
    expect(suite.canInstall, isTrue);
    expect(suite.blocked, isNull);
    expect(suite.state, BoxInstallerState.idle);
    expect(suite.step, isNull);
    expect(suite.failure, isNull);
    expect(suite.wantsSetUp, isTrue);
  });

  test('the stored status of an install that runs, and of one that failed, read as the contract has them', () async {
    box.sample = suiteSample('running');
    final runs = (await api.suite())!;
    expect(runs.running, isTrue);
    expect(runs.step, SuiteStep.install);
    expect(runs.failure, isNull);
    expect(runs.wantsSetUp, isNull, reason: 'a part that is being replaced reads as not installed');

    box.sample = suiteSample('failed');
    final failed = (await api.suite())!;
    expect(failed.state, BoxInstallerState.failed);
    expect(failed.step, SuiteStep.verify);
    expect(failed.failure!.problem, BoxProblem.startFailed);
    expect(failed.missing, isEmpty);
    expect(failed.wantsSetUp, isNull, reason: 'it is installed, and may be a rig by now');
  });

  test('the stored status of a rig says what is newer, what is not, and how the last update ended', () async {
    box.sample = suiteSample('update_available');
    final newer = (await api.suite())!;
    expect(newer.contract, 2);
    expect(newer.parts[SuiteStatus.server]!.newer, isTrue);
    expect(newer.parts[SuiteStatus.guider]!.newer, isFalse);
    expect(newer.wantsUpdate, isTrue);
    expect(newer.upToDate, isFalse);
    expect(newer.wantsSetUp, isFalse);

    box.sample = suiteSample('up_to_date');
    final same = (await api.suite())!;
    expect((same.wantsUpdate, same.upToDate), (false, true));

    box.sample = suiteSample('succeeded');
    final forgot = (await api.suite())!;
    expect(forgot.state, BoxInstallerState.succeeded);
    expect(forgot.upToDate, isFalse, reason: 'AlpacaBridge restarted and has not looked again');
    expect(forgot.startedAt, DateTime.utc(2026, 12, 25, 16, 36, 8));

    box.sample = suiteSample('put_back');
    final back = (await api.suite())!;
    expect(back.putBack, PutBack.done);
    expect(back.failure!.problem, BoxProblem.startFailed);

    box.sample = suiteSample('blocked');
    expect((await api.suite())!.blocked!.problem, BoxProblem.tracking);
  });

  test('nobody says up to date before a good look at the download server', () async {
    Future<SuiteStatus> with_(void Function(Map<String, dynamic> value) change) async {
      final value = suiteSample('up_to_date');
      change(value);
      box.sample = value;
      return (await api.suite())!;
    }

    void lacksGuider(Map<String, dynamic> v) =>
        ((v['Packages'] as List).last as Map)['LatestVersion'] = null;

    expect((await with_((v) => v['CheckedAt'] = null)).upToDate, isFalse);
    expect((await with_((v) => v['CheckErrorCode'] = 'no_internet')).upToDate, isFalse);
    expect((await with_((v) => v['CheckInProgress'] = true)).upToDate, isFalse);
    expect((await with_((v) => v.remove('ContractVersion'))).upToDate, isFalse);
    final lacks = await with_(lacksGuider);
    expect(lacks.upToDate, isFalse);
    expect(lacks.notOnServer, {SuiteStatus.guider});
    expect((await with_((v) {
      lacksGuider(v);
      v['CheckErrorCode'] = 'no_internet';
    })).notOnServer, isEmpty, reason: 'it was not asked');
  });

  test('a part that somebody built by hand reads as newer than the released one', () async {
    box
      ..serverInstalled = true
      ..guiderInstalled = true
      ..handBuilt.add(SuiteStatus.server)
      ..versions[SuiteStatus.server] = '0.9.2~git12';
    final suite = (await api.suite())!;
    expect(suite.parts[SuiteStatus.server]!.ahead, isTrue);
    expect(suite.parts[SuiteStatus.guider]!.ahead, isFalse);
    expect(suite.wantsUpdate, isFalse);
  });

  test('another Alpaca server at the address of a rig is not taken for ours', () async {
    expect(await api.ours(), isTrue);
    await server.close(force: true);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'Value': {'ServerName': 'Simulator', 'Manufacturer': 'Somebody else'},
          'ErrorNumber': 0,
          'ErrorMessage': '',
        }));
      await request.response.close();
    });
    final other = BoxApi('127.0.0.1', port: server.port);
    addTearDown(other.close);
    expect(await other.ours(), isFalse);
  });

  test('an AlpacaBridge from before the suite reads as too old, one that starts as silent', () async {
    box.knowsSuite = false;
    expect(await api.suite(), isNull);
    expect(await api.checkSuite(), isNull);
    box.off = true;
    await expectLater(
      api.suite(),
      throwsA(isA<BoxTrouble>().having((t) => t.problem, 'problem', BoxProblem.noAnswer)),
    );
    await server.close(force: true);
    await expectLater(
      api.suite(),
      throwsA(isA<BoxTrouble>().having((t) => t.problem, 'problem', BoxProblem.noAnswer)),
    );
  });

  test('every reason of the contract is known by its code; another one keeps its own words', () async {
    const codes = [
      'busy', 'tracking', 'other_update_running', 'nothing_missing', //
      'not_on_server', 'no_internet', 'server_unreachable', 'clock_wrong',
      'not_enough_space', 'apt_refused', 'start_failed', 'interrupted', 'internal',
    ];
    for (final code in codes) {
      box
        ..blocked = code
        ..failure = code;
      final suite = (await api.suite())!;
      expect(suite.blocked!.problem.code, code);
      expect(suite.blocked!.failed, isFalse);
      expect(suite.failure!.problem.code, code);
      expect(suite.failure!.failed, isTrue);
    }
    box
      ..blocked = 'moon_too_bright'
      ..blockedText = 'The moon is too bright.';
    final odd = (await api.suite())!.blocked!;
    expect(odd.problem, BoxProblem.unknown);
    expect(odd.words, 'The moon is too bright.');
  });

  test('an install names nothing, and a refusal gives the reason', () async {
    expect((await api.installSuite()).running, isTrue);
    expect(bodies, ['POST /management/v1/suite/install']);

    box
      ..installer = 'idle'
      ..refusal = 'An exposure is running.'
      ..blocked = 'busy';
    await expectLater(
      api.installSuite(),
      throwsA(isA<BoxTrouble>().having((t) => t.problem, 'problem', BoxProblem.busy)),
    );
    box.blocked = null;
    await expectLater(
      api.installSuite(),
      throwsA(isA<BoxTrouble>().having((t) => t.words, 'words', 'An exposure is running.')),
    );
  });

  test('an AlpacaBridge that refuses its own update now is said in our words, another reason in its own', () async {
    Matcher trouble(BoxProblem problem, String? words) => throwsA(
      isA<BoxTrouble>()
          .having((t) => t.problem, 'problem', problem)
          .having((t) => t.words, 'words', words),
    );
    box.updateRefusal = (0x40B, 'Mount is tracking.');
    await expectLater(api.updateBridge(), trouble(BoxProblem.bridgeRefused, null));
    box.updateRefusal = (0x500, 'systemd said no.');
    await expectLater(api.updateBridge(), trouble(BoxProblem.unknown, 'systemd said no.'));
  });

  test('odd fields in a status read as unknown, never as an error', () async {
    box.sample = {'Packages': {}, 'Missing': 'x', 'CheckedAt': 'y', 'Installer': 7};
    final odd = (await api.suite())!;
    expect(odd.installed, isEmpty);
    expect(odd.state, BoxInstallerState.idle);
  });

  test('an install that another app started first is joined', () async {
    box
      ..installer = 'running'
      ..step = 'download'
      ..refusal = 'Already running.';
    expect((await api.installSuite()).step, SuiteStep.download);
  });

  test('the clock goes over as whole seconds', () async {
    await api.setClock(DateTime.utc(2026, 12, 25, 20));
    expect(bodies.last, 'POST /management/v1/synctime {"Epoch":1798228800}');
  });

  group('Tailscale (#2552)', () {
    test('the stored answers read as the contract has them', () async {
      Future<TailscaleStatus> read(String state) async {
        box.tailscale = tailscaleSample(state);
        return (await api.tailscale())!;
      }

      final fresh = await read('not_installed');
      expect((fresh.state, fresh.linked, fresh.moving, fresh.failure), (TailscaleState.notInstalled, false, false, null));
      final installs = await read('installing');
      expect((installs.state, installs.action, installs.moving), (TailscaleState.installing, 'on', true));
      final login = await read('needs_login');
      expect((login.state, login.moving), (TailscaleState.needsLogin, true));
      expect('${login.loginUrl}', 'https://login.tailscale.com/a/0123456789abcdef');
      final on = await read('connected');
      expect((on.state, on.linked, on.moving, on.viaTailscale), (TailscaleState.connected, true, false, true));
      expect((on.account, on.name), ('observer@example.com', 'openastro.tail1234.ts.net'));
      expect(on.addresses, ['100.101.102.103', 'fd7a:115c:a1e0::1']);
      expect((on.expiresAt, on.neverExpires), (DateTime.utc(2027, 7, 1), false));
      final off = await read('off_linked');
      expect((off.state, off.linked, off.account), (TailscaleState.off, true, 'observer@example.com'));
      final failed = await read('failed_install');
      expect(failed.failure?.problem, BoxProblem.noInternet);
      expect((await read('not_answering')).state, TailscaleState.notAnswering);
    });

    test('a state, a link or a field that is odd reads as unknown, not as an error', () async {
      box.tailscale = {'State': 'dancing', 'LoginUrl': 'javascript:alert(1)', 'Addresses': 'x', 'KeyExpiresAt': 'soon'};
      final odd = (await api.tailscale())!;
      expect((odd.state, odd.loginUrl, odd.expiresAt), (TailscaleState.unknown, null, null));
      expect(odd.addresses, isEmpty);
    });

    test('a press sends no body, and an AlpacaBridge without remote access answers null', () async {
      await api.tailscaleOn();
      await api.tailscaleOff();
      await api.tailscaleUnlink();
      expect(bodies, [for (final a in ['on', 'off', 'unlink']) 'POST /management/v1/tailscale/$a']);
      box.tailscale = null;
      expect(await api.tailscale(), isNull);
      expect(await api.tailscaleOn(), isNull);
    });

    test('another action or an update on the SBC refuses a press', () async {
      box.tailscaleRefusal = 0x40B;
      await expectLater(api.tailscaleOn(), throwsA(isA<BoxTrouble>().having((t) => t.problem, 'problem', BoxProblem.otherUpdateRunning)));
    });
  });
}
