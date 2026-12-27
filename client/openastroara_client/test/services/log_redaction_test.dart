import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/log_redaction.dart';

void main() {
  group('LogRedaction.redactLine (§54.6)', () {
    test('our own token header is stripped in any casing', () {
      expect(
        LogRedaction.redactLine('headers: {X-Ara-Token: abcdefghij12345}'),
        'headers: {X-Ara-Token: [REDACTED-TOKEN]}',
      );
      expect(
        LogRedaction.redactLine('x-ara-token=abcdefghij12345&x=1'),
        'x-ara-token=[REDACTED-TOKEN]&x=1',
      );
      expect(
        LogRedaction.redactLine('x-ara-token: [abcdefghij12345]'),
        'x-ara-token: [[REDACTED-TOKEN]]',
      );
    });

    test('bearer tokens, query tokens and vendor key prefixes', () {
      expect(
        LogRedaction.redactLine(
          'Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc',
        ),
        'Authorization: Bearer [REDACTED-TOKEN]',
      );
      expect(
        LogRedaction.redactLine('GET /dss/x.jpg?token=abcdefghijkl'),
        'GET /dss/x.jpg?token=[REDACTED-TOKEN]',
      );
      expect(
        LogRedaction.redactLine('key ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123 here'),
        'key ghp_[REDACTED-TOKEN] here',
      );
      expect(
        LogRedaction.redactLine('xoxb-1234567890-abcdefghijk'),
        'xoxb-[REDACTED-TOKEN]',
      );
    });

    test('base64-looking runs with padding are stripped, hashes are not', () {
      expect(
        LogRedaction.redactLine(
          'secret=QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo0MTIzNDU2Nzg5MA==',
        ),
        'secret=[REDACTED-TOKEN]',
      );
      // URL-safe alphabet with padding (§54.6's own pattern) is caught too,
      // and a standard-base64 bearer token is not cut at its first `+`.
      expect(
        LogRedaction.redactLine('k=abcdefghij-klmnopqrst_uvwxyzABCDEF0123=='),
        'k=[REDACTED-TOKEN]',
      );
      // Unpadded and short of the base64 rule's 32-run floor, so only the
      // Bearer rule can catch it; the old one stopped at the `+`.
      expect(
        LogRedaction.redactLine('Bearer abcdefghij+klmnopqrst/uvwxyz'),
        'Bearer [REDACTED-TOKEN]',
      );
      // A git SHA has no padding and is diagnostic.
      const sha = 'commit 6c42c9af4a1b2c3d4e5f60718293a4b5c6d7e8f9';
      expect(LogRedaction.redactLine(sha), sha);
    });

    test('hostnames, paths and coordinates are left alone (§54.1)', () {
      const line =
          '[discovery] openastro.local 192.168.1.235 /Users/joey/x lat=30.27';
      expect(LogRedaction.redactLine(line), line);
    });
  });

  group('LogRedaction.redactLine, everything (a redacted bug report)', () {
    // The lines both sides see are also in the daemon's BugReportRedactorTest:
    // the ZIP and the app log beside it are scrubbed alike.
    void scrubs(Map<String, String> lines) {
      lines.forEach((line, expected) {
        expect(LogRedaction.redactLine(line, everything: true), expected);
      });
    }

    void keeps(List<String> lines) => scrubs({for (final l in lines) l: l});

    test('a home path loses the user name', () {
      scrubs({
        'save to /home/sam/Pictures/ara': 'save to /home/[REDACTED-USER]/Pictures/ara',
        'HOME=/home/sam': 'HOME=/home/[REDACTED-USER]',
        "no write access to '/Users/sam', using /tmp":
            "no write access to '/Users/[REDACTED-USER]', using /tmp",
        '#4 main (file:///home/sam/ara/lib/main.dart:12:3)':
            '#4 main (file:///home/[REDACTED-USER]/ara/lib/main.dart:12:3)',
        r'profile C:\Users\Sam': r'profile C:\Users\[REDACTED-USER]',
        r"path = 'C:\Users\Sam Example\AppData\ara.log'":
            r"path = 'C:\Users\[REDACTED-USER]\AppData\ara.log'",
        r"path = 'C:\Users\Sam Example', errno = 5":
            r"path = 'C:\Users\[REDACTED-USER]', errno = 5",
        r"path = 'C:\Users\Sam O'Example'": r"path = 'C:\Users\[REDACTED-USER]'",
        r'{"path":"C:\\Users\\Sam Example","size":5}':
            r'{"path":"C:\\Users\\[REDACTED-USER]","size":5}',
        'file:///C:/Users/Sam%20Example/ara/main.dart':
            'file:///C:/Users/[REDACTED-USER]/ara/main.dart',
      });
      scrubs({
        r'{"detail":"Access to \u0027/home/sam\u0027 is denied"}':
            r'{"detail":"Access to \u0027/home/[REDACTED-USER]\u0027 is denied"}',
      });
      keeps(['GET /api/v1/telescope/home 200']);
    });

    test('a private address goes, a version number and a public address stay', () {
      scrubs({
        'uri=http://192.168.0.10:5555/api/v1/server/info':
            'uri=http://[REDACTED-IP]:5555/api/v1/server/info',
        'address = 10.0.0.7, port = 51234': 'address = [REDACTED-IP], port = 51234',
        'via 172.16.4.2.': 'via [REDACTED-IP].',
        'bridge version 192.168.0.10': 'bridge version [REDACTED-IP]',
        'connecting to...10.0.0.7:11111': 'connecting to...[REDACTED-IP]:11111',
        'server version: 10.0.0.7:5555': 'server version: [REDACTED-IP]:5555',
        'curl -v 10.0.0.7': 'curl -v [REDACTED-IP]',
        'conversion 10.0.0.7': 'conversion [REDACTED-IP]',
        'IP 192.168.0.10.5555 > 172.16.4.2.80':
            'IP [REDACTED-IP].5555 > [REDACTED-IP].80',
      });
      keeps([
        'driver version 10.1.2.3 loaded',
        '{"driver_version":"10.1.2.3"}',
        'firmware v10.1.2.3',
        'firmware ver. 10.1.2.3',
        'build 3.10.2.1.4',
        'range 10.300.2.1',
        'range 192.168.0.256',
        '{"DriverVersion":"10.1.2.3"}',
        'dns 192.0.2.8',
        'outside 172.32.0.1',
      ]);
    });

    test('a computer name goes, a public host name stays', () {
      scrubs({
        "Failed host lookup: 'observatory.local' (OS Error: x, errno = 8)":
            "Failed host lookup: '[REDACTED-HOST].local' (OS Error: x, errno = 8)",
        'GET http://mount.observatory.lan:11111/':
            'GET http://[REDACTED-HOST].lan:11111/',
        "Failed host lookup: 'observatory'":
            "Failed host lookup: '[REDACTED-HOST]'",
        'Connection refused, address = observatory, port = 5555':
            'Connection refused, address = [REDACTED-HOST], port = 5555',
        'SocketException: Connection timed out, host: observatory, port: 5555':
            'SocketException: Connection timed out, host: [REDACTED-HOST], port: 5555',
        'HTTP connection timed out after 0:00:10.000000, host: observatory, port: 5555':
            'HTTP connection timed out after 0:00:10.000000, host: [REDACTED-HOST], port: 5555',
        'host: observatory:5555': 'host: [REDACTED-HOST]:5555',
        'Lost the link to the guider at observatory:4400. It runs on another machine':
            'Lost the link to the guider at [REDACTED-HOST]:4400. It runs on another machine',
        'GET http://observatory.fritz.box:11111/':
            'GET http://[REDACTED-HOST].fritz.box:11111/',
        'Connection refused (observatory:11111)':
            'Connection refused ([REDACTED-HOST]:11111)',
        'Connection refused (observatory:80)':
            'Connection refused ([REDACTED-HOST]:80)',
        'Bad value (line:42)': 'Bad value (line:42)',
        'ws://observatory/api/v1/ws closed':
            'ws://[REDACTED-HOST]/api/v1/ws closed',
        'GET http://observatory:5555/api/v1/server/info':
            'GET http://[REDACTED-HOST]:5555/api/v1/server/info',
        'reached by 2026-rig:4400, by usb-box:4400 and by observatory.cc:4400':
            'reached by [REDACTED-HOST]:4400, by [REDACTED-HOST]:4400 and by [REDACTED-HOST]:4400',
      });
      keeps([
        'http://localhost:5555/, address = localhost, port = 5555',
        'Connection timed out, host: localhost, port: 5555',
        'done at 22:00:01, guider at localhost:4400, api at 8.8.8.8:443',
        'no such host: unknown error',
        'GET https://example.org/x',
      ]);
    });

    test('a time, a source line or a USB port is not a computer name', () {
      keeps([
        'setting system clock to 2026-10-28T20:00:01 UTC (1793217601)',
        'GPS fix taken at 2026-10-28T20:00+00:00',
        'handler threw at alpaca_server.cpp:1234',
        'at stellarium.js:1234:5',
        'at main.dart:42',
        'USB HID v1.10 Device [Example] on usb-0000:01:00.0-1.2/input0',
      ]);
    });

    test('credentials go as in every export', () {
      scrubs({
        'x-ara-token: abcdefghij12345 to 10.0.0.7':
            'x-ara-token: [REDACTED-TOKEN] to [REDACTED-IP]',
      });
      expect(
        LogRedaction.redactText(
          'on 10.0.0.7\n-----BEGIN RSA PRIVATE KEY-----\nxx\n-----END RSA PRIVATE KEY-----',
          everything: true,
        ),
        'on [REDACTED-IP]\n[REDACTED-KEY]',
      );
    });
  });

  group('LineRedactor', () {
    test('a private-key block becomes one placeholder line', () {
      final text = [
        'before',
        '-----BEGIN OPENSSH PRIVATE KEY-----',
        'b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW',
        '-----END OPENSSH PRIVATE KEY-----',
        'after',
      ].join('\n');
      expect(LogRedaction.redactText(text), 'before\n[REDACTED-KEY]\nafter');
    });

    test('an unterminated block stops at the next entry marker', () {
      expect(
        LogRedaction.redactText('a\n-----BEGIN RSA PRIVATE KEY-----\nxx\nyy'),
        'a\n[REDACTED-KEY]',
      );
      expect(
        LogRedaction.redactText(
          'a\n-----BEGIN RSA PRIVATE KEY-----\nxx\n=== 2026 b ===\nkept',
        ),
        'a\n[REDACTED-KEY]\n=== 2026 b ===\nkept',
      );
    });

    test('a one-line key block does not swallow what follows', () {
      expect(
        LogRedaction.redactText(
          '-----BEGIN RSA PRIVATE KEY----- -----END RSA PRIVATE KEY-----\nz',
        ),
        '[REDACTED-KEY]\nz',
      );
    });
  });
}
