import 'dart:io' show SocketException;
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/util/friendly_error.dart';
import 'package:openastroara/util/gps_site_fill.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  // "Fill from GPS" became reachable on phones and tablets when the Android
  // and iOS platforms shipped (#1063); before that the copy had only desktop
  // arms and a tablet fell through to the Linux wording ("plug a USB GPS
  // dongle into the machine running Ara Server").
  group('GPS site-fill copy per platform', () {
    test('mobile is not called a computer', () {
      expect(thisDeviceLabel(en, ClientPlatform.android), isNot('this computer'));
      expect(thisDeviceLabel(en, ClientPlatform.iOS), isNot('this computer'));
      expect(thisDeviceLabel(en, ClientPlatform.linux), 'this computer');
      expect(thisDeviceLabel(en, ClientPlatform.macOS), 'this Mac');
      expect(thisDeviceLabel(en, ClientPlatform.windows), 'this PC');
    });

    test('the device has its Brazilian Portuguese name in the sentences that name it (#1751)', () {
      final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
      expect(
        {for (final p in ClientPlatform.values) p: thisDeviceLabel(pt, p)},
        {
          ClientPlatform.macOS: 'este Mac',
          ClientPlatform.windows: 'este PC',
          ClientPlatform.linux: 'este computador',
          ClientPlatform.android: 'este dispositivo Android',
          ClientPlatform.iOS: 'este iPhone ou iPad',
        },
      );
      final here = thisDeviceLabel(pt, clientPlatform);
      expect(
        friendlyError(pt, const SocketException('x'), action: pt.actionConnect),
        'Não foi possível conectar — seu setup não respondeu. '
        'Verifique se ele está ligado e na mesma rede que $here.',
      );
      expect(pt.shellUseLocation(here), 'Obter local e hora com $here');
    });

    test('mobile permission hints point at the phone settings, not Linux', () {
      for (final p in [ClientPlatform.android, ClientPlatform.iOS]) {
        final hint = permissionHint(en, p);
        expect(hint, isNot(contains('Linux')), reason: '$p');
        expect(hint, isNot(contains('USB GPS dongle')), reason: '$p');
        expect(hint, contains('Location'), reason: '$p');
        expect(hint, contains('tap Fill from GPS again'), reason: '$p');
      }
      expect(permissionHint(en, ClientPlatform.linux), contains('Linux'));
    });

    test('a missing fix on mobile is not blamed on desktop networking', () {
      for (final p in [ClientPlatform.android, ClientPlatform.iOS]) {
        expect(noFixHint(en, p), isNot(contains('Desktop')), reason: '$p');
      }
      expect(noFixHint(en, ClientPlatform.macOS), contains('Desktop location'));
    });

    test('what to do is Brazilian Portuguese on every platform, and names the button as it reads (#1751)', () {
      final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
      for (final p in ClientPlatform.values) {
        for (final (hint, english) in [
          (permissionHint(pt, p), permissionHint(en, p)),
          (noFixHint(pt, p), noFixHint(en, p)),
        ]) {
          expect(hint, isNot(english), reason: '$p');
          expect(hint, contains(RegExp('[Ll]ocalização')), reason: '$p');
          if (english.contains(en.wizardBasicsFillGps)) expect(hint, contains(pt.wizardBasicsFillGps), reason: '$p');
        }
      }
    });
  });
}
