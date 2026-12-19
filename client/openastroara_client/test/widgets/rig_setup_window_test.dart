import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/guider/guide_darks_state.dart';
import 'package:openastroara/state/rig_setup_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/rig_setup_window.dart';

import '../support/fake_guide_darks.dart';

const _rig = AraServer(hostname: '192.0.2.10', port: 5555, uuid: 'rig-a');

/// The site, the guide scope and its calibration missing.
const _new = RigSetupFacts(
  latitudeDeg: 0,
  longitudeDeg: 0,
  opticsConfigured: true,
  hasGuider: true,
);

/// "Not now" on this device, without a file.
class _MemPrefs extends SimpleModePrefsService {
  bool value = false;
  @override
  Future<bool> load() async => value;
  @override
  Future<void> save(bool enabled) async => value = enabled;
}

/// Gap 2 of ADR 0027: Standard's Rig setup window, as Simple's sheet.
void main() {
  Future<ProviderContainer> show(
    WidgetTester tester,
    _MemPrefs prefs, {
    RigSetupFacts? facts = _new,
  }) async {
    final container = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(_rig),
        rigSetupFactsProvider.overrideWith((ref) => facts),
        rigSetupDismissedPrefsProvider.overrideWith((ref, key) => prefs),
        // No HTTP: the guide darks build talks to a daemon in memory.
        guideDarksApiFactoryProvider.overrideWithValue((_) => FakeGuideDarks()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: RigSetupAutoOpen())),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  final window = find.byKey(const Key('rig-setup-window'));

  testWidgets(
    'Standard: the Rig setup window opens by itself while something is missing, and a fix opens its page',
    (tester) async {
      final container = await show(tester, _MemPrefs());
      expect(window, findsOneWidget);
      expect(find.text('1 of 4 done'), findsOneWidget);
      expect(find.byKey(const Key('rig-setup-optics-done')), findsOneWidget);
      expect(find.byKey(const Key('rig-setup-site-missing')), findsOneWidget);
      expect(find.text('Open the guider'), findsOneWidget);
      expect(
        find.text('Also at the top of Checklist until all four are done.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('rig-setup-site-action')));
      await tester.pumpAndSettle();
      expect(window, findsNothing);
      expect(container.read(selectedSettingsPanelProvider), 'safety.site');
      expect(container.read(selectedTabIndexProvider), kOptionsTabIndex);
    },
  );

  testWidgets(
    'Standard: Not now keeps the Rig setup window closed for this rig',
    (tester) async {
      final prefs = _MemPrefs();
      await show(tester, prefs);
      await tester.tap(find.byKey(const Key('rig-setup-not-now')));
      await tester.pumpAndSettle();
      expect(window, findsNothing);
      expect(prefs.value, isTrue);

      // The next start of the app.
      await tester.pumpWidget(const SizedBox());
      await show(tester, prefs);
      expect(window, findsNothing);
    },
  );

  testWidgets('Standard: a rig with nothing missing opens no window', (
    tester,
  ) async {
    await show(
      tester,
      _MemPrefs(),
      facts: const RigSetupFacts(
        latitudeDeg: 51.5,
        longitudeDeg: -0.1,
        opticsConfigured: true,
      ),
    );
    expect(window, findsNothing);
  });

  testWidgets(
    'Standard: missing guide darks are a Rig setup item whose fix opens their build',
    (tester) async {
      await show(
        tester,
        _MemPrefs(),
        facts: const RigSetupFacts(
          latitudeDeg: 51.5,
          longitudeDeg: -0.1,
          opticsConfigured: true,
          hasGuider: true,
          guideFocalLengthMm: 240,
          guidePixelSizeUm: 3.75,
          guiderConnected: true,
          calibrationHasData: true,
          calibrationVerdict: 'good',
          guideDarksMissing: true,
        ),
      );
      expect(window, findsOneWidget);
      expect(
        find.byKey(const Key('rig-setup-guide-darks-missing')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('rig-setup-guide-darks-action')));
      await tester.pumpAndSettle();
      expect(window, findsNothing);
      expect(find.byKey(const Key('guide-darks-dialog')), findsOneWidget);
    },
  );
}
