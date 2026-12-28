import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/l10n/l10n.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

// #2067 — a mount that has just connected is not moved at once: Polar Align
// waits, and says why in both looks.

const _polar = '/api/v1/equipment/polaralign';
const _why = 'Mount just connected: waiting half a minute…';

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    final way = look != Look.full
        ? const Way(['section:polarAlign'], shows: '#polar-align-home')
        : const Way(['Checklist', 'Polar align'], shows: '#polar-align-home');

    testWidgets('${look.title}: Polar Align says that it waits for a mount that has just connected, until it goes on', (tester) async {
      final link = RigLink();
      final rig = FakeRig({'$_polar/status': {'state': 'idle'}, '$_polar/frame.jpg': onePixel});
      final c = await showLook(tester, look, rig, socket: link.call);
      expect(await follow(tester, look, way), isNull);

      void stage(bool waits) => link.send('polar_align.stage', {
        'stage': 'align', 'state': 'seeding', 'check_solves_done': 0, 'check_solves_total': 3, 'waiting_for_mount': waits,
      });
      link.send('polar_align.started', {'state': 'seeding', 'stage': 'align', 'camera': 'guide'});
      await settle(tester);
      expect(find.text(_why), findsNothing);
      stage(true);
      await settle(tester);
      expect(find.text(_why), findsOneWidget);
      stage(false);
      await settle(tester);
      expect(find.text(_why), findsNothing);
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: an app opened during the wait for the mount says so too', (tester) async {
      final rig = FakeRig({
        '$_polar/status': {'state': 'seeding', 'stage': 'align', 'camera': 'guide', 'waiting_for_mount': true},
        '$_polar/frame.jpg': onePixel,
      });
      final c = await showLook(tester, look, rig);
      expect(await follow(tester, look, Way(way.presses, shows: _why)), isNull);
      expect(find.text(_why), findsOneWidget);
      await closeLook(tester, c);
    });
  }

  for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
    testWidgets('in $locale on a small phone at twice the text size the wait for the mount is read in full', (tester) async {
      const size = Size(360, 640);
      tester.platformDispatcher
        ..textScaleFactorTestValue = 2
        ..localesTestValue = [locale];
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final rig = FakeRig({
        '$_polar/status': {'state': 'seeding', 'stage': 'align', 'camera': 'guide', 'waiting_for_mount': true},
        '$_polar/frame.jpg': onePixel,
      });
      final c = await showLook(tester, Look.phone, rig, size: size);
      expect(await follow(tester, Look.phone, const Way(['section:polarAlign'], shows: '#phone-sheet')), isNull);
      expect(tester.takeException(), isNull, reason: 'everything has its room');

      final words = find.textContaining(lookupAppLocalizations(locale).polarWaitingForMount, findRichText: true).hitTestable();
      expect(words, findsOneWidget);
      expect(tester.renderObject<RenderParagraph>(words).didExceedMaxLines, isFalse);
      final at = tester.getRect(words);
      expect(at.left >= 0 && at.right <= size.width, isTrue, reason: '$at');
      expect(at.bottom, lessThanOrEqualTo(tester.getRect(find.byKey(const Key('phone-sheet'))).top), reason: 'the panel is under it');
      await closeLook(tester, c);
    });
  }
}
