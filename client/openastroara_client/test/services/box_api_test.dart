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

  test('the stored status of an SBC without Ara reads as contract v1 has it', () async {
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

  test('the stored status of an install that runs, and of one that failed, read as contract v1 has them', () async {
    box.sample = suiteSample('running');
    final runs = (await api.suite())!;
    expect(runs.running, isTrue);
    expect(runs.step, SuiteStep.download);
    expect(runs.failure, isNull);

    box.sample = suiteSample('failed');
    final failed = (await api.suite())!;
    expect(failed.state, BoxInstallerState.failed);
    expect(failed.step, SuiteStep.verify);
    expect(failed.failure!.problem, BoxProblem.startFailed);
    expect(failed.missing, isEmpty);
    expect(failed.wantsSetUp, isNull, reason: 'it is installed, and may be a rig by now');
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
    await api.installSuite();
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
    await api.installSuite();
    expect((await api.suite())!.step, SuiteStep.download);
  });

  test('the clock goes over as whole seconds', () async {
    await api.setClock(DateTime.utc(2026, 12, 25, 20));
    expect(bodies.last, 'POST /management/v1/synctime {"Epoch":1798228800}');
  });
}
