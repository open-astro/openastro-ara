import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/screens/offline_launch_screen.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/services/profile_cache_service.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/profile_cache_state.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/l10n_delegates.dart';

import '../support/settings_values.dart';

/// In-memory cache double — widget tests can't await real file IO (it doesn't
/// advance under the test binding's fake clock, so pumpAndSettle times out).
class _MemCache extends ProfileCacheService {
  Map<String, dynamic> store = {};

  @override
  Future<Map<String, dynamic>> load() async => store;

  @override
  Future<void> saveList(
      String? activeId, List<({String id, String name})> profiles) async {
    store['active_id'] = activeId;
    store['profiles'] = [
      for (final p in profiles) {'id': p.id, 'name': p.name},
    ];
  }

  @override
  Future<void> saveSections(String profileId, Map<String, dynamic> sections,
      {Set<String> keep = const {}}) async {
    (store['sections'] ??= <String, dynamic>{})[profileId] = sections;
  }
}

void main() {
  late _MemCache cache;

  setUp(() {
    cache = _MemCache();
  });

  Future<ProviderContainer> pump(WidgetTester tester, {Locale? locale}) async {
    final container = ProviderContainer(overrides: [
      profileCacheServiceProvider.overrideWithValue(cache),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const OfflineLaunchScreen(),
      ),
    ));
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('the offline launch screen is in Brazilian Portuguese',
      (tester) async {
    await pump(tester, locale: const Locale('pt', 'BR'));
    expect(find.text('Planejando offline — nenhum servidor conectado'),
        findsOneWidget);
    expect(find.text('Planning offline — no server connected'), findsNothing);
  });

  testWidgets(
      'empty cache: no defaults path — only the way back to server setup',
      (tester) async {
    final container = await pump(tester);
    container.read(offlineModeProvider.notifier).enter();
    expect(find.textContaining('No profiles are cached'), findsOneWidget);
    expect(find.text('Plan'), findsNothing); // no way to plan without a profile
    await tester.tap(find.text('Back to server setup'));
    await tester.pumpAndSettle();
    expect(container.read(offlineModeProvider), isFalse);
    expect(container.read(profileGatePassedProvider), isFalse);
  });

  testWidgets(
      'cached profiles: pre-selects the active one; Plan seeds gear + passes the gate',
      (tester) async {
    await cache.saveList('p1', [
      (id: 'p1', name: 'RedCat 91'),
      (id: 'p2', name: 'Travel Rig'),
    ]);
    // As the client writes it (every key: the seed reads it strictly).
    await cache.saveSections('p1', {
      'optics': ProfileApi.opticsToJson(
        const TestOpticsSettings(
          focalLengthMm: 382,
          apertureMm: 51,
          pixelSizeUm: 3.76,
        ),
      ),
    });
    final container = await pump(tester);
    expect(find.text('RedCat 91'), findsOneWidget); // pre-selected
    await tester.tap(find.text('Plan'));
    await tester.pumpAndSettle();
    expect(container.read(profileGatePassedProvider), isTrue);
    expect(container.read(opticsSettingsProvider).value!.focalLengthMm, 382);
  });

  testWidgets('a profile without cached sections warns about defaults',
      (tester) async {
    await cache.saveList('p2', [
      (id: 'p2', name: 'Travel Rig'),
    ]);
    await pump(tester);
    expect(find.textContaining('haven\'t been cached yet'), findsOneWidget);
    expect(find.text('Plan'), findsOneWidget);
  });
}
