import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/album/sky_album_screen.dart';
import 'package:openastroara/widgets/album/album_card.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// The Sky Album and the language in Full.
void main() {
  setUpAll(prepareLooks);

  testWidgets('Full: a card of the Sky Album asks for the plan and adds the target', (
    tester,
  ) async {
    final rig = FakeRig({
      '/api/v1/profile/filter-set': {
        'filters': [
          for (final n in ['L', 'R', 'G', 'B']) 
            {'name': n, 'kind': n.toLowerCase(), 'bandwidth_nm': 0.0},
        ],
      },
    });
    rig.replies['/api/v1/sequences'] = {'id': 'new'};
    final shell = await showLook(tester, Look.full, rig);
    expect(
      await follow(
        tester,
        Look.full,
        const Way(['Sky Album'], shows: 'Collected'),
      ),
      isNull,
    );
    Future<void> imageIt() async {
      tester.widget<AlbumCard>(find.byType(AlbumCard).first).onAction();
      await settle(tester);
    }

    await imageIt();
    // Cancel adds nothing and goes back to the album.
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.byType(SkyAlbumScreen).hitTestable(), findsOneWidget);
    expect(rig.told, isNot(contains('/api/v1/sequences')));
    await imageIt();
    await tester.tap(find.text('Create run').hitTestable());
    await settle(tester);
    expect(find.byType(SkyAlbumScreen), findsNothing);
    expect(rig.told, contains('/api/v1/sequences'));
    await closeLook(tester, shell);
  });

  testWidgets('Full: the language picked in Settings changes the app', (
    tester,
  ) async {
    final shell = await showLook(tester, Look.full, FakeRig());
    expect(
      await follow(
        tester,
        Look.full,
        const Way(['tip:Settings', 'Language / Idioma'], shows: '#app-language'),
      ),
      isNull,
    );
    await tester.tap(find.text('Português Brasileiro'));
    await settle(tester);
    expect(find.text('Biblioteca de imagens'), findsOneWidget);
    await tester.tap(find.text('Sistema'));
    await settle(tester);
    expect(find.text('Image Library'), findsOneWidget);
    await closeLook(tester, shell);
  });
}
