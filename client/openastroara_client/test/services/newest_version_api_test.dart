import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/newest_version_api.dart';
import 'package:openastroara/version/ara_version.dart';

/// The local fake of the address: it answers [answer] and keeps what it was
/// asked.
class _Server {
  _Server(this._http, this.answer) {
    _http.listen((request) async {
      asked.add(request);
      await answer(request.response);
    });
  }

  static Future<_Server> start(
    FutureOr<void> Function(HttpResponse) answer,
  ) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    return _Server(http, answer);
  }

  final HttpServer _http;
  FutureOr<void> Function(HttpResponse) answer;
  final asked = <HttpRequest>[];
  Uri get address => Uri.parse('http://127.0.0.1:${_http.port}/newest');
}

Future<void> Function(HttpResponse) _says(String text, {int status = 200}) =>
    (response) {
      response
        ..statusCode = status
        ..write(text);
      return response.close();
    };

const _final = AraVersion(0, 9, 0);
const _beta = AraVersion(0, 10, 0, beta: 1);

void main() {
  test('the address is the one that every app in use asks, over https', () {
    expect(
      kNewestVersionAddress,
      'https://updates.openastro.net/ara.json',
      reason: 'apps in use ask no other one, and over http anybody on the network could answer',
    );
  });

  test('the newest release and the newest beta are read, whatever else is in the answer', () async {
    final server = await _Server.start(
      _says('{"stable": "0.9.0", "beta": "0.10.0-beta.1", "page": "https://example.com", "x": [1]}'),
    );
    expect(await askNewestVersions(server.address), {_final, _beta});
    server.answer = _says('{"stable": "0.9.0"}');
    expect(await askNewestVersions(server.address), {_final});
    server.answer = _says('{"stable": "0.9.0-rc.1", "beta": "0.10.0-beta.1"}');
    expect(await askNewestVersions(server.address), {_beta});
  });

  test('the request names no app, no person and no rig', () async {
    final server = await _Server.start(_says('{}'));
    await askNewestVersions(server.address);
    final request = server.asked.single;
    final headers = <String, List<String>>{};
    request.headers.forEach((name, values) => headers[name] = values);
    expect(headers, {
      'host': [server.address.authority],
    });
    expect(request.method, 'GET');
    expect(request.uri.toString(), '/newest');
    expect(request.cookies, isEmpty);
  });

  test('an answer that it does not understand is no version', () async {
    final server = await _Server.start(_says(''));
    for (final bad in [
      '',
      '<html>Sign in to the hotel Wi-Fi</html>',
      '"0.9.0"',
      '["0.9.0"]',
      'null',
      '{',
      '{}',
      '{"stable": 9, "beta": {"version": "0.9.0"}}',
      '{"stable": "newest"}',
      '{"stable": "99999999999999999999.0.0"}',
    ]) {
      server.answer = _says(bad);
      expect(await askNewestVersions(server.address), isEmpty, reason: bad);
    }
    server.answer = (response) {
      response.add([0xff, 0xfe, 0x00]);
      return response.close();
    };
    expect(await askNewestVersions(server.address), isEmpty);
    server.answer = _says('{"stable": "0.9.0"}', status: 500);
    expect(await askNewestVersions(server.address), isEmpty);
  });

  test('an answer that is too long is not read to its end', () async {
    final long = '{"stable": "0.9.0", "x": "${' ' * kNewestVersionMaxBytes}"}';
    final server = await _Server.start(_says(long));
    expect(await askNewestVersions(server.address), isEmpty);

    // One that never ends: it hangs up, long before the time is over.
    final never = Completer<void>();
    server.answer = (response) async {
      response
        ..bufferOutput = false
        ..write(long);
      await response.flush();
      await never.future;
    };
    const limit = Duration(minutes: 5);
    expect(await askNewestVersions(server.address, limit: limit), isEmpty);
    never.complete();
  });

  test('a redirect is not followed', () async {
    final other = await _Server.start(_says('{"stable": "0.9.0"}'));
    final server = await _Server.start(
      (response) => response.redirect(other.address),
    );
    expect(await askNewestVersions(server.address), isEmpty);
    expect(other.asked, isEmpty);
  });

  test('without internet, or with a server that stays silent, it gives up without an error', () async {
    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = closed.port;
    await closed.close();
    expect(
      await askNewestVersions(Uri.parse('http://127.0.0.1:$port/newest')),
      isEmpty,
    );

    final never = Completer<void>();
    final silent = await _Server.start((_) => never.future);
    const limit = Duration(milliseconds: 200);
    final slow = await _Server.start((response) async {
      response
        ..bufferOutput = false
        ..write('{');
      await response.flush();
      await never.future;
    });
    for (final server in [silent, slow]) {
      final clock = Stopwatch()..start();
      expect(await askNewestVersions(server.address, limit: limit), isEmpty);
      expect(server.asked, hasLength(1));
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
    }
    never.complete();
  });

  test('a packed answer is not unpacked', () async {
    final server = await _Server.start((response) {
      response
        ..headers.set(HttpHeaders.contentEncodingHeader, 'gzip')
        ..add(gzip.encode(utf8.encode('{"stable": "0.9.0"}')));
      return response.close();
    });
    expect(await askNewestVersions(server.address), isEmpty);
  });
}
