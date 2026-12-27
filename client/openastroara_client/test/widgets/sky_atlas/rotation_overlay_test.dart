import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/widgets/sky_atlas/rotation_overlay.dart';

void main() {
  group('rotation overlay geometry', () {
    test('north is straight up at position angle 0, either way round', () {
      expect(northScreenAngleDeg(0, flipped: false), -90);
      expect(northScreenAngleDeg(0, flipped: true), -90);
    });
    test('unflipped, north turns clockwise with the position angle', () {
      // East is to the left of an unflipped picture: the up axis turned 30°
      // toward east is 30° counterclockwise, so north sits 30° clockwise of up.
      expect(northScreenAngleDeg(30, flipped: false), -60);
    });
    test('a mirrored train reverses the sense', () {
      expect(northScreenAngleDeg(30, flipped: true), -120);
    });
    test(
      'the planned rectangle turns against the remaining delta, flip-aware',
      () {
        expect(plannedFrameScreenRotationDeg(23, flipped: false), -23);
        expect(plannedFrameScreenRotationDeg(23, flipped: true), 23);
        expect(plannedFrameScreenRotationDeg(0, flipped: false), 0);
      },
    );
  });

  testWidgets('the words on the picture are in the app\'s language, their figure too (#1751)', (tester) async {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    Future<String> caption(Locale locale, {required bool onTarget}) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RotationFrameView(
            frame: png,
            frameWidth: 3,
            frameHeight: 2,
            solvedPositionAngleDeg: 100,
            targetPositionAngleDeg: 120.5,
            deltaDeg: 20.5,
            flipped: false,
            onTarget: onTarget,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final paint = tester.widget<CustomPaint>(find.byKey(const Key('rotation-overlay')));
      return (paint.painter! as RotationOverlayPainter).caption;
    }

    const pt = Locale('pt', 'BR');
    expect(await caption(const Locale('en'), onTarget: false), 'planned framing · 120.5°');
    expect(await caption(const Locale('en'), onTarget: true), 'framing matches');
    expect(await caption(pt, onTarget: false), 'enquadramento planejado · 120,5°');
    expect(await caption(pt, onTarget: true), 'o enquadramento bate');
  });
}
