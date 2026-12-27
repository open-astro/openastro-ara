import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/server_discovery_service.dart';

const _name = ServerDiscoveryService.sbcName;

/// A subnet of 130 hosts, with what each answers on the two ports.
class _Net {
  _Net({this.bridges = const {}, this.rigs = const {}, this.refuses = const {}});

  /// Who runs our AlpacaBridge: asked name or address, and its address.
  final Map<String, String> bridges;
  final Set<String> rigs;

  /// Hosts that are there, with nothing on the rig's port.
  final Set<String> refuses;

  /// Every question, in order: `rig 192.0.2.1`, `sbc openastro.local`.
  final asked = <String>[];
  static final hosts = [for (var n = 1; n <= 130; n++) '192.0.2.$n'];

  /// How long a question waits for its answer.
  Future<void> Function() answer = () async {};

  ServerDiscoveryService service({Stream<AraServer> Function()? mdns}) =>
      ServerDiscoveryService(
        mdnsSource: mdns ?? () => const Stream<AraServer>.empty(),
        localAddresses: () async => const ['192.0.2.200'],
        sweepHosts: () async => hosts,
        probeHost: (host) async {
          asked.add('rig $host');
          await answer();
          return ProbeResult(
            answered: rigs.contains(host) || refuses.contains(host),
            server: rigs.contains(host)
                ? AraServer(hostname: host, port: 5555)
                : null,
          );
        },
        probeBridge: (host) async {
          asked.add('sbc $host');
          await answer();
          final at = bridges[host];
          return at == null ? null : BridgeHost(at);
        },
      );

  List<String> get sbcAsked => [
    for (final a in asked)
      if (a.startsWith('sbc ')) a.substring(4),
  ];
}

Future<List<String>> _found(Stream<BridgeHost> search) async => [
  for (final bridge in await search.toList()) bridge.host,
];

void main() {
  test('an SBC with AlpacaBridge and no Ara Server is found by its name first', () async {
    final net = _Net(bridges: {_name: '192.0.2.7'});
    final service = net.service(
      mdns: () => Stream.value(const AraServer(hostname: '192.0.2.9', port: 5555)),
    );
    await service.discover().toList();
    expect(await _found(service.discoverNewSbcs()), ['192.0.2.7']);
    expect(
      net.sbcAsked,
      [_name],
      reason: 'a rig answered over mDNS: the network is not swept for this',
    );
  });

  test('an SBC that also answers as Ara Server is not new', () async {
    final net = _Net(bridges: {_name: '192.0.2.7'}, rigs: {'192.0.2.7'});
    expect(await _found(net.service().discoverNewSbcs()), isEmpty);
  });

  test('where a rig sweep ran, the whole network is asked once, hosts that refused the rig first', () async {
    final net = _Net(
      bridges: {'192.0.2.120': '192.0.2.120'},
      refuses: {'192.0.2.120'},
    );
    final service = net.service();
    await service.discover().toList();
    expect(await _found(service.discoverNewSbcs()), ['192.0.2.120']);
    expect(net.sbcAsked.take(2), [_name, '192.0.2.120']);
    expect(net.sbcAsked.toSet(), {_name, ..._Net.hosts});
    // The same sweep is not followed a second time.
    net.asked.clear();
    expect(await _found(service.discoverNewSbcs()), isEmpty);
    expect(net.sbcAsked, [_name]);
  });

  test('an SBC under two addresses it was asked by is one SBC, and a known one is asked again', () async {
    final net = _Net(
      bridges: {_name: '192.0.2.7', '192.0.2.7': '192.0.2.7', '192.0.2.8': '192.0.2.8'},
    );
    expect(
      await _found(net.service().discoverNewSbcs(known: ['192.0.2.7', '192.0.2.8'])),
      ['192.0.2.7', '192.0.2.8'],
    );
  });

  test('a person who asks for a new SBC has every address asked, also beside a rig', () async {
    final net = _Net(bridges: {'192.0.2.90': '192.0.2.90'});
    expect(
      await _found(net.service().discoverNewSbcs(everyHost: true)),
      ['192.0.2.90'],
    );
  });

  test('the sweep for rigs is never shared: a rig is found exactly as before', () async {
    Future<(List<String>, List<String>)> sweep({required bool search}) async {
      final net = _Net(rigs: {'192.0.2.100'}, refuses: {'192.0.2.1'})
        ..answer = () => Future.delayed(const Duration(milliseconds: 5));
      final service = net.service();
      final found = <String>[];
      final done = service.discover().listen((s) {
        final asked = net.asked.where((a) => a.startsWith('rig '));
        found.add('${s.hostname} after ${asked.length} questions');
      }).asFuture<void>();
      // Asked for in the middle of the rig sweep, by a person who wants it all.
      await Future<void>.delayed(const Duration(milliseconds: 2));
      if (search) {
        unawaited(service.discoverNewSbcs(everyHost: true).drain<void>());
      }
      await done;
      return (found, [...net.asked]);
    }

    final (alone, _) = await sweep(search: false);
    final (beside, asked) = await sweep(search: true);
    expect(alone.single, startsWith('192.0.2.100'));
    expect(beside, alone);
    // The rest of the network waited for the end of the rig sweep.
    expect(
      asked.takeWhile((a) => a != 'sbc 192.0.2.1').where((a) => a.startsWith('rig ')),
      hasLength(130),
    );
  });

  test('leaving the screen ends the search', () async {
    final net = _Net()
      ..answer = () => Future.delayed(const Duration(milliseconds: 5));
    final sub = net
        .service()
        .discoverNewSbcs(everyHost: true)
        .listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 8));
    await sub.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(net.sbcAsked.length, lessThan(130));
  });

  group('only our own AlpacaBridge', () {
    Future<BridgeHost?> ask(
      Object? value, {
      int status = 200,
      String host = '127.0.0.1',
    }) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        expect(request.uri.path, '/management/v1/description');
        request.response
          ..statusCode = status
          ..write(jsonEncode({'Value': value, 'ErrorNumber': 0}))
          ..close();
      });
      try {
        return await ServerDiscoveryService.probeBridgeForTest(
          host,
          server.port,
        );
      } finally {
        await server.close(force: true);
      }
    }

    const ours = {
      'ServerName': 'AlpacaHTTP',
      'Manufacturer': 'OpenAstro.net',
      'ManufacturerVersion': '6.0.1',
      'Location': '',
      'ClockSynchronized': false,
      'SyncSystemClockFromClients': true,
    };

    test('is taken from its description, with its address', () async {
      expect((await ask(ours))?.host, '127.0.0.1');
    });

    test('is kept by its address when it was asked by name', () async {
      expect((await ask(ours, host: 'localhost'))?.host, '127.0.0.1');
    });

    test('another Alpaca server on the same port is left alone', () async {
      expect(
        await ask({
          'ServerName': 'ASCOM Remote',
          'Manufacturer': 'Peter Simpson',
          'ManufacturerVersion': '6.7',
          'Location': 'Anywhere',
        }),
        isNull,
      );
      expect(await ask({...ours, 'Manufacturer': 'Somebody else'}), isNull);
      // Our maker's name alone is not enough: another product may carry it.
      expect(await ask({'Manufacturer': 'OpenAstro.net'}), isNull);
      expect(await ask(ours, status: 404), isNull);
      expect(await ask('text'), isNull);
    });
  });
}
