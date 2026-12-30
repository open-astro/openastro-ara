import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/state/app_locale_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

// #2438 — the cap a person put on the guide scope for the guide darks: Ara asks
// to take it off, and asks about it first when the guide camera sees only black.

const _guider = '/api/v1/equipment/guider';
const _tuning = '$_guider/tuning';
const _focus = '$_guider/focus';
const _capOff = '$_guider/guide-darks/cap-off';
const _failed =
    'Is the cap still on the guide scope? The guide camera sees only black. The guider said: no star found';

final _en = lookupAppLocalizations(const Locale('en'));
final _pt = lookupAppLocalizations(const Locale('pt', 'BR'));

Map<String, Object?> _says(String? cap) => {
  ...rigAnswers()[_guider]! as Map<String, Object?>,
  'runtime': {'state': 'stopped', 'guide_scope_cap': cap},
};

Map<String, Object?> _tune(String state, [String? error]) => {
  ...rigAnswers()[_tuning]! as Map<String, Object?>,
  'state': state,
  'error': error,
  'calibrated_tonight': null,
};

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    final simple = look != Look.full;
    final step = simple
        ? const Way(['section:guide'], shows: '#simple-guide-panel')
        : const Way(['Checklist', 'Guiding'], shows: '#guiding-step-start');

    testWidgets(
      '${look.title}: the Guiding step asks to take the cap off, in both languages, until the person says that it is off',
      (tester) async {
        final rig = FakeRig({
          _guider: _says('take_off'),
          _tuning: _tune('idle'),
        });
        final c = await showLook(tester, look, rig);
        expect(await follow(tester, look, step), isNull);
        expect(find.text('Take the cap off the guide scope.'), findsOneWidget);
        c.read(appLocaleProvider.notifier).set(const Locale('pt', 'BR'));
        await settle(tester);
        expect(find.text('Tire a tampa da luneta guia.'), findsOneWidget);

        final off = find.byKey(const Key('guide-scope-cap-off'));
        await tester.ensureVisible(off);
        await settle(tester);
        rig.answers[_guider] = _says(null);
        await tester.tap(off);
        await settle(tester);
        expect(rig.told, contains(_capOff));
        expect(find.byKey(const Key('guide-scope-cap')), findsNothing);
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: a Guiding step that failed on a black picture asks about the cap in the language of the app',
      (tester) async {
        final rig = FakeRig({
          _guider: _says(null),
          _tuning: _tune('failed', _failed),
        });
        final c = await showLook(tester, look, rig);
        expect(await follow(tester, look, step), isNull);
        for (final (locale, l) in [
          (const Locale('pt', 'BR'), _pt),
          (const Locale('en'), _en),
        ]) {
          c.read(appLocaleProvider.notifier).set(locale);
          await settle(tester);
          expect(
            find.textContaining(
              '${l.capStillOn} ${l.capGuiderSaid('no star found')}',
            ),
            findsOneWidget,
          );
        }
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: guide focus on a black picture asks about the cap before it speaks of stars',
      (tester) async {
        final rig = FakeRig({
          _guider: _says('take_off'),
          _focus: {
            'active': true,
            'state': 'running',
            'exposure_sec': 2.0,
            'seq': 3,
            'sees_only_black': true,
            'latest': {
              'seq': 3,
              'hfr': 0.0,
              'stars': 0,
              'peak_adu': 0,
              'fwhm': 0,
            },
          },
        });
        final c = await showLook(tester, look, rig);
        expect(
          await follow(
            tester,
            look,
            simple
                ? const Way([
                    'section:focus',
                  ], shows: '#simple-guide-exposure-2')
                : const Way([
                    'Checklist',
                    'Smart Focus',
                    'Guide camera',
                  ], shows: 'Is the cap still on?'),
          ),
          isNull,
        );
        expect(find.text(_en.capStillOnShort), findsWidgets);
        expect(find.text(_en.capStillOnDetail), findsOneWidget);
        expect(find.text(_en.guideFocusNoStars), findsNothing);
        await closeLook(tester, c);
      },
    );

    testWidgets(
      '${look.title}: a plan that waits because guiding did not start asks about the cap',
      (tester) async {
        final link = RigLink();
        final rig = FakeRig({
          _guider: _says('take_off'),
          '/api/v1/sequences/run/state': {
            'sequence_id': 'run',
            'state': 'pausedawaitinguser',
            'current_instruction_description':
                'Guiding did not start ($_failed)',
          },
        });
        final c = await showLook(tester, look, rig, socket: link.call);
        expect(find.text(_en.capStillOn), findsNothing);

        rig.answers[_guider] = _says('still_on');
        link.send('sequence.paused', {
          'sequence_id': 'run',
          'state': 'pausedawaitinguser',
        });
        await settle(tester);
        expect(find.text(_en.capStillOn), findsOneWidget);

        rig.answers[_guider] = _says(null);
        await tester.tap(find.text(_en.capIsOff).hitTestable());
        await settle(tester);
        expect(rig.told, contains(_capOff));
        expect(find.text(_en.capStillOn), findsNothing);
        await closeLook(tester, c);
      },
    );
  }
}
