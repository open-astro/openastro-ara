import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/services/profile_share_file.dart';

void main() {
  group('parseShareManifest', () {
    test('decodes a JSON object into the manifest map', () {
      final bytes = utf8.encode(
          '{"schema_version":"profile-share-v1","settings":{"a":1}}');
      final manifest = parseShareManifest(bytes);
      expect(manifest['schema_version'], 'profile-share-v1');
      expect(manifest['settings'], isA<Map<String, dynamic>>());
    });

    test('throws a friendly FormatException on non-JSON bytes', () {
      final bytes = utf8.encode('not json at all');
      expect(
        () => parseShareManifest(bytes),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains("isn't a profile share"))),
      );
    });

    test('throws when the JSON is not an object (e.g. an array)', () {
      final bytes = utf8.encode('[1,2,3]');
      expect(
        () => parseShareManifest(bytes),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('expected a JSON object'))),
      );
    });
  });

  group('shareFileName', () {
    test('sanitizes illegal characters and appends the suffix', () {
      expect(shareFileName('My Rig'), 'My-Rig.araprofile.json');
      expect(shareFileName('a/b:c*d?'), 'a-b-c-d.araprofile.json');
      expect(shareFileName('  spaced  out  '), 'spaced-out.araprofile.json');
    });

    test('falls back to "profile" when nothing usable remains', () {
      expect(shareFileName('///'), 'profile.araprofile.json');
      expect(shareFileName(''), 'profile.araprofile.json');
    });

    test('prefixes Windows reserved device names', () {
      expect(shareFileName('NUL'), '_NUL.araprofile.json');
      expect(shareFileName('com1'), '_com1.araprofile.json');
      // A name only *containing* a reserved word is fine.
      expect(shareFileName('nullarbor'), 'nullarbor.araprofile.json');
    });

    test('§70.5 sequence export overrides the fallback base + extension', () {
      // Same sanitization, different suffix/fallback for the .araseq.json share.
      expect(
          shareFileName('M31 LRGB', fallbackBase: 'sequence', extension: 'araseq.json'),
          'M31-LRGB.araseq.json');
      expect(shareFileName('///', fallbackBase: 'sequence', extension: 'araseq.json'),
          'sequence.araseq.json');
      expect(shareFileName('NUL', fallbackBase: 'sequence', extension: 'araseq.json'),
          '_NUL.araseq.json');
    });
  });

  group('shareExpiryNote', () {
    final now = DateTime.utc(2026, 6, 18, 4, 0, 0);
    final en = l10nFor(const Locale('en'));

    test('returns null when there is no expiry', () {
      expect(shareExpiryNote(en, null, now: now), isNull);
    });

    test('shows minutes remaining for a future expiry', () {
      final note =
          shareExpiryNote(en, now.add(const Duration(minutes: 14)), now: now);
      expect(note, contains('about 14 minutes'));
    });

    test('under a minute remaining reads "less than a minute"', () {
      final note =
          shareExpiryNote(en, now.add(const Duration(seconds: 30)), now: now);
      expect(note, contains('less than a minute'));
    });

    test('says expired once the deadline has passed', () {
      final note =
          shareExpiryNote(en, now.subtract(const Duration(seconds: 1)), now: now);
      expect(note, contains('expired'));
    });

    test('is in Brazilian Portuguese (#1751)', () {
      final pt = l10nFor(const Locale('pt', 'BR'));
      String? note(Duration left) => shareExpiryNote(pt, now.add(left), now: now);
      expect(note(const Duration(minutes: 14)), 'Importe em cerca de 14 minutos — depois disso esta prévia expira.');
      expect(note(const Duration(seconds: 90)), 'Importe em cerca de um minuto — depois disso esta prévia expira.');
      expect(note(const Duration(seconds: 30)), 'Importe em menos de um minuto — depois disso esta prévia expira.');
      expect(note(const Duration(seconds: -1)), 'Esta prévia expirou — escolha o arquivo de novo para importar.');
    });

    test('normalizes a local-time expiry to UTC before comparing', () {
      // A non-UTC DateTime must still compare correctly (both sides → UTC).
      final localExpiry = now.add(const Duration(minutes: 10)).toLocal();
      expect(shareExpiryNote(en, localExpiry, now: now), contains('about 10'));
    });
  });
}
