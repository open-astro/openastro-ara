import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/guider_equipment_choices.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/profile_meta.dart';
import 'package:openastroara/models/solver_recommendation.dart';
import 'package:openastroara/screens/launch_profile_screen.dart';
import 'package:openastroara/screens/settings/profile_management_screen.dart';
import 'package:openastroara/screens/wizard/profile_editor.dart';
import 'package:openastroara/screens/wizard/screens/screen_equipment_discovery.dart';
import 'package:openastroara/screens/wizard/wizard_form_kit.dart';
import 'package:openastroara/screens/wizard/wizard_shell.dart';
import 'package:openastroara/services/alpaca_device_names_api.dart';
import 'package:openastroara/services/data_manager_api.dart';
import 'package:openastroara/services/equipment_discovery_api.dart';
import 'package:openastroara/services/guider_api.dart';
import 'package:openastroara/services/guider_calibration_api.dart';
import 'package:openastroara/services/guider_equipment_api.dart';
import 'package:openastroara/services/pending_profile_draft_service.dart';
import 'package:openastroara/state/guider/guide_darks_state.dart';
import 'package:openastroara/state/guider/guider_calibration_state.dart';
import 'package:openastroara/state/guider/guider_choice_state.dart';
import 'package:openastroara/state/guider/guider_equipment_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/pending_profile_drafts_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart';
import 'package:openastroara/state/sky_atlas/data_manager_state.dart';
import 'package:openastroara/state/wizard/profile_edit.dart';
import 'package:openastroara/state/wizard/equipment_readiness_state.dart';
import 'package:openastroara/state/wizard_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

import '../../support/edit_rig.dart';
import '../../support/fake_guide_darks.dart';
import '../../support/fake_section_rig.dart' show rigDefaults, rigStorage;
import '../../support/review_page.dart';

class _Guider implements GuiderClient {
  GuiderRuntimeState state = GuiderRuntimeState.stopped;
  bool connected = true;
  @override
  Future<GuiderStatus?> getStatus() async => GuiderStatus(
    name: 'Guider',
    connectionState: connected
        ? GuiderConnectionState.connected
        : GuiderConnectionState.disconnected,
    runtimeState: state,
  );
  @override
  void close() {}
  @override
  void noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class _GuiderEquipment implements GuiderEquipmentClient {
  int pushes = 0;
  bool fails = false;

  /// The pixel size each camera's driver tells, by its device number.
  final sizes = <int, Future<double?>>{};
  @override
  Future<void> pushProfile({bool tuningOnly = false}) async {
    pushes++;
    if (fails) throw Exception('guider gone');
  }

  @override
  Future<GuiderEquipmentChoicesResponse> getChoices() async =>
      const GuiderEquipmentChoicesResponse(
        connected: true,
        choices: GuiderEquipmentChoices(
          cameras: [
            'Guide cam [10.0.0.5:11111/1]',
            'New cam [10.0.0.5:11111/2]',
            'Third cam [10.0.0.5:11111/3]',
          ],
          mounts: ['Only mount'],
        ),
      );
  @override
  Future<List<String>> discoverAlpaca({
    int? numQueries,
    int? timeoutSeconds,
  }) async => const ['10.0.0.5:11111'];
  // Another size than any profile here holds.
  @override
  Future<double?> getAlpacaCameraPixelSize({
    String? host,
    int? port,
    int? device,
  }) => sizes[device] ?? Future.value(9.9);
  @override
  void close() {}
  @override
  void noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

/// The bridge the guide camera is on has one mount: a new profile takes it.
class _Bridge extends AlpacaDeviceNamesClient {
  @override
  Future<Map<String, AlpacaDeviceInfo>> fetchDevices(String host, int port) async =>
      const {'telescope/0': AlpacaDeviceInfo(name: 'Bridge mount', uniqueId: 'm')};
  @override
  void close() {}
}

class _NoDarkLibrary implements GuiderCalibrationClient {
  @override
  Future<String?> getBuildRunning() async => null;

  int asked = 0;
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation i) {
    asked++;
    throw UnimplementedError('${i.memberName}');
  }
}

/// A rig that lacks one star database, whatever the optics.
class _Databases implements DataManagerClient {
  final downloads = <String>[];
  @override
  Future<SolverRecommendation> solverRecommendation(
    SolverRecommendationRequest request,
  ) async => const SolverRecommendation(
    packages: [SolverDatabasePick(role: 'camera', fovDeg: 1, packageId: 'd05', isInstalled: false)],
  );
  @override
  Future<String> download(String packageId, {bool forceReinstall = false}) async {
    downloads.add(packageId);
    return 'job';
  }

  @override
  void close() {}
  @override
  void noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class _Discovery implements EquipmentDiscoveryApi {
  @override
  Future<List<DiscoveredDevice>> discover(
    EquipmentDeviceType type, {
    bool forceRefresh = false,
  }) async => [
    if (type == EquipmentDeviceType.mount)
      DiscoveredDevice.fromJson(gearJson('telescope', 'new', name: 'New mount')),
  ];
  @override
  void close() {}
  @override
  void noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class _Drafts extends PendingProfileDraftService {
  int saves = 0;
  @override
  Future<List<PendingProfileDraft>> loadAll() async => const [];
  @override
  Future<void> save(PendingProfileDraft draft) async => saves++;
}

class _Bench {
  _Bench([EditRig? rig]) : rig = rig ?? EditRig();
  final EditRig rig;
  final guider = _Guider();
  final equipment = _GuiderEquipment();
  final library = _NoDarkLibrary();
  final darks = FakeGuideDarks();
  final databases = _Databases();
  final drafts = _Drafts();
  bool? planRuns = false;
  int deviceReads = 0;
  late final ProviderContainer container;

  Future<void> show(WidgetTester tester, [Widget? home]) async {
    tester.view.physicalSize = const Size(900, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(EditRig.server),
        activeServerFutureProvider.overrideWith((ref) async => EditRig.server),
        profileApiProvider.overrideWithValue(rig.api()),
        profileGearApiFactoryProvider.overrideWithValue((_) => rig.gearApi()),
        guiderApiProvider.overrideWithValue(guider),
        guiderEquipmentApiProvider.overrideWithValue(equipment),
        guiderCalibrationApiFactoryProvider.overrideWithValue((_) => library),
        guideDarksApiFactoryProvider.overrideWithValue((_) => darks),
        alpacaDeviceNamesApiProvider.overrideWithValue(_Bridge()),
        dataManagerApiProvider.overrideWithValue(databases),
        equipmentDiscoveryApiFactoryProvider.overrideWithValue(
          (_) => _Discovery(),
        ),
        // Nothing in an edit reads or connects a device by itself.
        deviceFactsSourceFactoryProvider.overrideWithValue(
          (_) {
            deviceReads++;
            throw StateError('an edit read a device');
          },
        ),
        pendingProfileDraftServiceProvider.overrideWithValue(drafts),
        planOnRigProvider.overrideWith((ref) => planRuns),
        wsEventStreamProvider.overrideWithValue(null),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home:
              home ??
              Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => openProfileEditor(
                      context,
                      const ProfileMeta(id: 'p1', name: 'Backyard'),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    await show(tester);
    await press(tester, find.text('Open'));
    expect(find.byType(WizardShell), findsOneWidget);
  }

  /// To [step] and into its details.
  Future<void> step(WidgetTester tester, int step) async {
    container.read(wizardControllerProvider.notifier).jumpTo(step);
    await tester.pumpAndSettle();
    for (final e in find.byType(ExpansionTile).evaluate().toList()) {
      await tester.tap(find.byWidget(e.widget));
      await tester.pumpAndSettle();
    }
  }
}

Future<void> press(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.tap(what);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) =>
    press(tester, find.text('Save changes'));

Finder _field(String label) => find.widgetWithText(TextField, label);

/// Picks [value] in the guiding step's list [label].
Future<void> _choose(WidgetTester tester, String label, String value) async {
  tester
      .widget<WizardDropdown<String>>(
        find.byWidgetPredicate(
          (w) => w is WizardDropdown<String> && w.label == label,
        ),
      )
      .onChanged(value);
  await tester.pump();
}

const _oldCam = 'Guide cam [10.0.0.5:11111/1]';
const _newCam = 'New cam [10.0.0.5:11111/2]';
const _thirdCam = 'Third cam [10.0.0.5:11111/3]';

void main() {
  for (final (what, profile) in [
    ('a fresh', {...rigDefaults, 'storage': rigStorage}),
    ('a filled', filledProfile()),
  ]) {
    testWidgets('$what profile looked at on every step is saved untouched', (
      tester,
    ) async {
      final b = _Bench(EditRig(profile));
      await b.open(tester);
      expect(find.text('Edit Backyard'), findsOneWidget);
      expect(find.text('Save & Exit'), findsNothing);
      expect(find.text('Skip'), findsNothing);
      // Less the bridge, which step 2 looks for, and the clock in a file name.
      Map<String, Map<String, String>> values() => readReview(tester)
        ..remove('Connection')
        ..remove('File saving');
      final page = values();
      for (final step in [1, 2, 3, 4, 3, 1]) {
        await b.step(tester, step);
        await press(tester, find.text('Back to review'));
      }
      expect(values(), page);
      final edit = b.container.read(wizardControllerProvider).edit!;
      expect(edit.plan().changed, isEmpty);
      expect(edit.plan().isEmpty, isTrue);
      await _save(tester);
      expect(find.byType(WizardShell), findsNothing);
      expect(b.rig.told, isEmpty);
      expect(b.equipment.pushes, 0);
      expect(b.darks.calls, isEmpty);
      expect(b.library.asked, 0);
      expect(b.deviceReads, 0);
      expect(b.databases.downloads, isEmpty);
    });
  }

  testWidgets('a value typed on a step shows on the review page and is the '
      'only thing saved', (tester) async {
    final b = _Bench();
    await b.open(tester);
    expect(readReview(tester)['Profile basics'], containsPair('Site name', 'Hill'));
    await press(tester, find.text('Edit').first);
    await tester.enterText(_field('Site name'), 'Valley');
    await press(tester, find.text('Back to review'));
    expect(readReview(tester)['Profile basics'], containsPair('Site name', 'Valley'));
    await _save(tester);
    expect(b.rig.told, ['PUT /api/v1/profile/site']);
    expect(find.text('Saved: Backyard'), findsOneWidget);
    expect(find.byType(WizardShell), findsNothing);
    expect(b.equipment.pushes, 0, reason: 'the guider does not use the site');
  });

  testWidgets('new coordinates keep a time zone chosen by hand', (tester) async {
    final b = _Bench();
    await b.open(tester);
    await b.step(tester, 1);
    await tester.enterText(_field('Latitude (°)'), '42.5');
    await tester.pumpAndSettle();
    final edit = b.container.read(wizardControllerProvider).edit!;
    expect(edit.plan().changed, {
      ProfileSection.site: {'latitude_deg'},
    });
  });

  testWidgets('leaving asks only when something would be lost', (tester) async {
    final b = _Bench();
    await b.open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(WizardShell), findsNothing);

    await press(tester, find.text('Open'));
    await b.step(tester, 1);
    await tester.enterText(_field('Site name'), 'Valley');
    // Back on a step is back to the review page; from there it leaves.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Save changes'), findsOneWidget);
    await b.step(tester, 1);
    await press(tester, find.byType(BackButton));
    expect(find.text('Save changes'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Your changes to Backyard are not saved.'), findsOneWidget);
    await press(tester, find.text('Keep editing'));
    expect(find.text('Valley'), findsOneWidget);

    await press(tester, find.byType(CloseButton));
    await press(tester, find.text('Discard'));
    expect(find.byType(WizardShell), findsNothing);
    expect(b.rig.told, isEmpty);
  });

  testWidgets('a rig that does not answer keeps the page and the changes', (
    tester,
  ) async {
    final b = _Bench();
    await b.open(tester);
    b.container.read(wizardControllerProvider).draft.siteName = 'Valley';
    b.rig.off = true;
    await _save(tester);
    expect(find.textContaining('Your rig did not answer.'), findsOneWidget);
    expect(find.byType(WizardShell), findsOneWidget);
    expect(b.drafts.saves, 0, reason: 'an edit is never kept for later');
    expect(find.byType(SnackBar), findsNothing, reason: 'it covers the button');
    b.rig.off = false;
    await _save(tester);
    expect(b.rig.landed, ['site']);
    expect(find.byType(WizardShell), findsNothing);
    expect(find.text('Saved: Backyard'), findsOneWidget);
    expect(find.textContaining('Your rig did not answer.'), findsNothing);
  });

  testWidgets('a change from another device is not written over', (tester) async {
    final b = _Bench();
    await b.open(tester);
    b.container.read(wizardControllerProvider).draft.siteName = 'Valley';
    b.rig.store.savedElsewhere('site');
    b.rig.store.daemonWrote('site', {
      ...b.rig.store.sectionOf('site')! as Map,
      'bortle_class': 8,
    });
    await _save(tester);
    expect(find.textContaining('Ara did not write over them'), findsOneWidget);
    expect(find.byType(WizardShell), findsOneWidget);
    expect(b.rig.told, isEmpty);
  });

  testWidgets('a profile switched away meanwhile is not written', (tester) async {
    final b = _Bench();
    await b.open(tester);
    b.container.read(wizardControllerProvider).draft.siteName = 'Valley';
    b.rig.activeId = 'p2';
    await _save(tester);
    expect(find.textContaining('no longer the active profile'), findsOneWidget);
    expect(b.rig.told, isEmpty);
  });

  for (final (what, plan, state) in [
    ('a plan', true, GuiderRuntimeState.stopped),
    ('a rig that cannot say', null, GuiderRuntimeState.stopped),
    ('guiding', false, GuiderRuntimeState.guiding),
    ('a lost guide star', false, GuiderRuntimeState.starLost),
  ]) {
    testWidgets('$what holds Save back', (tester) async {
      final b = _Bench()
        ..planRuns = plan
        ..guider.state = state;
      await b.open(tester);
      b.container.read(wizardControllerProvider).draft.siteName = 'Valley';
      await tester.tap(find.text('Save changes'));
      await tester.pump(planOnRigWait);
      await tester.pumpAndSettle();
      expect(find.textContaining('A plan or guiding is running'), findsOneWidget);
      expect(find.byType(WizardShell), findsOneWidget);
      expect(b.rig.told, isEmpty);
    });
  }

  testWidgets('a guide scope change goes to the guider once, with no darks', (
    tester,
  ) async {
    final b = _Bench();
    await b.open(tester);
    await b.step(tester, 4);
    expect(find.byType(SwitchListTile), findsNothing);
    await tester.enterText(_field('Guide scope focal length (mm)'), '200');
    await press(tester, find.text('Back to review'));
    await _save(tester);
    expect(b.rig.told, ['PUT /api/v1/profile/phd2']);
    expect(b.equipment.pushes, 1);
    expect(b.darks.calls, isEmpty);
    expect(b.library.asked, 0);
    expect(b.databases.downloads, ['d05'], reason: 'the guide view changed');
  });

  testWidgets('a guider that is off is not pushed to, and one that fails is '
      'named', (tester) async {
    final b = _Bench()..guider.connected = false;
    await b.open(tester);
    b.container.read(wizardControllerProvider).draft.guider.guideFocalLengthMm = 200;
    await _save(tester);
    expect(b.equipment.pushes, 0);
    expect(find.text('Saved: Backyard'), findsOneWidget);

    b
      ..guider.connected = true
      ..equipment.fails = true;
    await press(tester, find.text('Open'));
    b.container.read(wizardControllerProvider).draft.guider.guideFocalLengthMm = 210;
    await _save(tester);
    expect(b.equipment.pushes, 1);
    expect(find.byType(WizardShell), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('The guider did not get'), findsOneWidget);
  });

  testWidgets('a mount picked on the equipment step is the only device '
      'touched, after the settings', (tester) async {
    final b = _Bench();
    await b.open(tester);
    await b.step(tester, 3);
    for (final name in ['Main camera', 'Mount', 'Wheel', 'Power box']) {
      expect(find.textContaining(name), findsWidgets, reason: name);
    }
    await tester.enterText(_field('Focal length (mm)'), '600');
    await press(tester, find.text('Change').at(1));
    await press(tester, find.textContaining('New mount').last);
    expect(b.rig.told, isEmpty, reason: 'connected on Save, not before');
    await press(tester, find.text('Back to review'));
    expect(find.textContaining('New gear: New mount.'), findsOneWidget);
    await _save(tester);
    expect(b.rig.told, [
      'PUT /api/v1/profile/optics',
      'POST /api/v1/equipment/telescope/connect',
    ]);
  });

  testWidgets('devices the rig cannot list are said to stay', (tester) async {
    final b = _Bench(EditRig()..gear = null);
    await b.open(tester);
    expect(find.text('They stay as they are'), findsOneWidget);
    await b.step(tester, 3);
    expect(find.textContaining('could not read which devices'), findsOneWidget);
    expect(find.text('Change'), findsNothing);
    expect(_field('Focal length (mm)'), findsOneWidget);
  });

  testWidgets('a profile without a guide camera can leave the guiding step', (
    tester,
  ) async {
    final b = _Bench(EditRig({...rigDefaults, 'storage': rigStorage}));
    await b.open(tester);
    await b.step(tester, 4);
    await press(tester, find.text('Back to review'));
    expect(find.text('Save changes'), findsOneWidget);
  });

  testWidgets('an off-list guide exposure from Settings is shown', (tester) async {
    final b = _Bench();
    await b.open(tester);
    await b.step(tester, 4);
    final shown = [
      for (final f in tester.widgetList<TextField>(find.byType(TextField)))
        f.controller?.text,
    ];
    expect(shown, contains('1.7 s'));
    expect(shown, contains('5.3 s'));
  });

  group('another profile', () {
    Widget page() => const ProfileManagementScreen();

    testWidgets('is made active first, after a question', (tester) async {
      final b = _Bench();
      await b.show(tester, page());
      await press(tester, find.byTooltip('Edit Travel'));
      expect(find.text('Switch to Travel?'), findsOneWidget);
      await press(tester, find.text('Cancel'));
      expect(b.rig.told, isEmpty);
      expect(find.byType(WizardShell), findsNothing);

      await press(tester, find.byTooltip('Edit Travel'));
      await press(tester, find.text('Switch and edit'));
      expect(b.rig.told, ['POST /api/v1/profiles/p2/select']);
      expect(find.text('Edit Travel'), findsOneWidget);
      expect(b.container.read(wizardControllerProvider).edit!.profileId, 'p2');
    });

    testWidgets('is not switched to under a run', (tester) async {
      final b = _Bench()..planRuns = true;
      await b.show(tester, page());
      await press(tester, find.byTooltip('Edit Travel'));
      expect(find.textContaining('Stop it before you switch'), findsOneWidget);
      expect(find.text('Switch to Travel?'), findsNothing);
      expect(b.rig.told, isEmpty);
    });

    testWidgets('the rig refuses to switch to: its own words are shown', (
      tester,
    ) async {
      final b = _Bench(
        EditRig()
          ..refuse['/api/v1/profiles/p2/select'] = (409, 'Polar Align runs.'),
      );
      await b.show(tester, page());
      await press(tester, find.byTooltip('Edit Travel'));
      await press(tester, find.text('Switch and edit'));
      expect(find.textContaining('Polar Align runs.'), findsOneWidget);
      expect(find.byType(WizardShell), findsNothing);
    });

    testWidgets('list has Edit in its menu too', (tester) async {
      final b = _Bench();
      await b.show(tester, page());
      await press(tester, find.byTooltip('Show menu').first);
      await press(tester, find.text('Edit'));
      expect(find.text('Edit Backyard'), findsOneWidget);
      expect(b.rig.told, isEmpty, reason: 'it is active already');
    });
  });

  testWidgets('the start screen edits the profile that is picked there', (
    tester,
  ) async {
    final b = _Bench();
    await b.show(tester, const LaunchProfileScreen());
    await press(tester, find.byTooltip('Edit Backyard'));
    expect(find.byType(WizardShell), findsOneWidget);
    b.container.read(wizardControllerProvider).draft.profileName = 'Garden';
    await _save(tester);
    expect(b.rig.names['p1'], 'Garden');
    expect(find.byTooltip('Edit Garden'), findsOneWidget);
  });

  testWidgets('the start screen without a rig offers no Edit', (tester) async {
    final b = _Bench(EditRig()..off = true);
    await b.show(tester, const LaunchProfileScreen());
    expect(find.byTooltip(RegExp('^Edit ')), findsNothing);
  });

  testWidgets('a new profile after an edit starts empty', (tester) async {
    final b = _Bench();
    await b.open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final wizard = b.container.read(wizardControllerProvider);
    expect(wizard.edit, isNull);
    expect(wizard.draft.savedProfileId, isNull);
    expect(wizard.step, 1);
  });

  testWidgets('steps 2 and 3 show the saved bridge, flip, settle time and '
      'rotator limits, and save what changes', (tester) async {
    final b = _Bench(
      EditRig()..gear!.add(gearJson('rotator', 'rot', name: 'Rotator')),
    );
    await b.open(tester);
    String text(String label) =>
        tester.widget<TextField>(_field(label)).controller!.text;
    await b.step(tester, 2);
    expect(text('AlpacaBridge address'), 'bridge.lan:6801');
    await tester.enterText(_field('AlpacaBridge address'), 'http://no');
    await tester.pumpAndSettle();
    expect(find.textContaining('Use host or host:port'), findsOneWidget);
    expect(b.container.read(wizardStepValidProvider), isFalse);
    await tester.enterText(_field('AlpacaBridge address'), '');
    await tester.pumpAndSettle();
    expect(b.container.read(wizardStepValidProvider), isTrue);

    await b.step(tester, 3);
    expect(text('Settle time after a slew (s)'), '9');
    expect(text('Minimum angle (°)'), '-170.5');
    expect(text('Maximum angle (°)'), '170');
    expect(find.textContaining('It does not flip.'), findsOneWidget);
    await tester.enterText(_field('Settle time after a slew (s)'), '12');
    await tester.enterText(_field('Maximum angle (°)'), '160');
    await tester.pumpAndSettle();
    await press(tester, find.text('Back to review'));
    expect(readReview(tester)['Rotator'], {'Range': '-170.5° – 160°'});
    await _save(tester);
    expect(b.rig.told, ['PUT /api/v1/profile/rig-setup']);
    expect(b.rig.store.sectionOf('rig-setup'), {
      'slew_settle_seconds': 12,
      'rotator_min_angle_deg': -170.5,
      'rotator_max_angle_deg': 160.0,
      'alpaca_bridge_address': null,
    });
  });

  testWidgets('on an older rig steps 2 and 3 say what it cannot keep', (
    tester,
  ) async {
    final b = _Bench(EditRig(filledProfile()..remove('rig-setup')));
    await b.open(tester);
    await b.step(tester, 2);
    expect(find.textContaining('Your rig needs newer software'), findsOneWidget);
    expect(_field('AlpacaBridge address'), findsNothing);
    await b.step(tester, 3);
    // The mount's card and the rotator's.
    expect(find.textContaining('Your rig needs newer software'), findsNWidgets(2));
    expect(_field('Settle time after a slew (s)'), findsNothing);
    expect(find.text('Meridian flip'), findsOneWidget);
  });

  testWidgets('the reason a Save stopped goes away with the next change', (
    tester,
  ) async {
    final b = _Bench()..planRuns = true;
    await b.open(tester);
    b.container.read(wizardControllerProvider).draft.siteName = 'Valley';
    await tester.tap(find.text('Save changes'));
    await tester.pump(planOnRigWait);
    await tester.pumpAndSettle();
    expect(find.textContaining('A plan or guiding is running'), findsOneWidget);
    await b.step(tester, 1);
    await press(tester, find.text('Back to review'));
    expect(find.textContaining('A plan or guiding is running'), findsNothing);
  });

  testWidgets('Save with nothing changed says so', (tester) async {
    final b = _Bench();
    await b.open(tester);
    await _save(tester);
    expect(find.text('Nothing was changed.'), findsOneWidget);
    expect(b.rig.told, isEmpty);
  });

  testWidgets('a change taken back after a Save without an answer is still '
      'asked about and written back', (tester) async {
    final b = _Bench();
    await b.open(tester);
    final draft = b.container.read(wizardControllerProvider).draft;
    draft.siteName = 'Valley';
    b.rig.lost.add('/api/v1/profile/site');
    await _save(tester);
    draft.siteName = 'Hill';
    await press(tester, find.byType(CloseButton));
    expect(find.text('Discard your changes?'), findsOneWidget);
    await press(tester, find.text('Keep editing'));
    await _save(tester);
    expect((b.rig.store.sectionOf('site')! as Map)['site_name'], 'Hill');
    expect(find.text('Saved: Backyard'), findsOneWidget);
  });

  testWidgets('guider settings that landed reach the guider when the rest of '
      'the edit is given up', (tester) async {
    final b = _Bench();
    await b.open(tester);
    b.container.read(wizardControllerProvider).draft
      ..guider.guideFocalLengthMm = 200
      ..profileName = 'Garden';
    b.rig.refuse['/api/v1/profiles/p1'] = (409, 'That name is taken.');
    await _save(tester);
    expect(b.equipment.pushes, 0);
    await press(tester, find.byType(CloseButton));
    await press(tester, find.text('Discard'));
    expect(b.equipment.pushes, 1);
  });

  testWidgets('the review page says whether something waits to be saved', (
    tester,
  ) async {
    final b = _Bench();
    await b.open(tester);
    expect(find.textContaining('These are the saved settings.'), findsOneWidget);
    expect(find.textContaining('Stage 5'), findsNothing);
    expect(find.text('Change in Settings'), findsWidgets);
    expect(find.text('Change later in Settings'), findsNothing);
    final camera = readReview(tester)['Camera']!;
    expect(camera['Gain'], "The camera's own");
    expect(camera['Offset'], "The camera's own");
    await b.step(tester, 1);
    expect(find.textContaining('can be changed later'), findsNothing);
    await tester.enterText(_field('Site name'), 'Valley');
    await press(tester, find.text('Back to review'));
    expect(find.textContaining('These are the saved settings.'), findsNothing);
    expect(find.textContaining('changes that are not saved yet'), findsOneWidget);
  });

  group('a place that does not exist', () {
    for (final (label, bad, good, key) in [
      ('Latitude (°)', '412', '42.5', 'latitude_deg'),
      ('Longitude (°)', '-181', '-75', 'longitude_deg'),
      ('Altitude (m)', '9001', '1500', 'elevation_m'),
    ]) {
      testWidgets('($label) holds the step and is not kept', (tester) async {
        final b = _Bench();
        await b.open(tester);
        await b.step(tester, 1);
        await tester.enterText(_field(label), bad);
        await tester.pumpAndSettle();
        expect(find.textContaining(RegExp(r'^Enter -\d+ to \d+\.$')), findsOneWidget);
        final edit = b.container.read(wizardControllerProvider).edit!;
        await press(tester, find.text('Back to review'));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Save changes'), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        await tester.enterText(_field(label), good);
        await tester.pumpAndSettle();
        await press(tester, find.text('Back to review'));
        // The zone was chosen by hand and stays.
        expect(edit.plan().changed, {
          ProfileSection.site: {key},
        });
      });
    }
  });

  for (final (step, label, text, good) in [
    (1, 'Bortle class (1-9)', '4,5', '7'),
    (3, 'Backlash in (steps)', '12,5', '77'),
    (3, 'Backlash out (steps)', '6.0', '77'),
    (3, 'Focal length (mm)', '6,0,0', '77'),
    (3, 'Reducer or Barlow factor', '0,6,3', '0,7'),
    (4, 'Guide scope focal length (mm)', '240,5', '77'),
    (4, 'Settle time (s)', '1,5', '77'),
  ]) {
    testWidgets('($label) unreadable holds the step and keeps the saved number', (
      tester,
    ) async {
      final b = _Bench();
      await b.open(tester);
      await b.step(tester, step);
      await tester.enterText(_field(label), text);
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^Enter a (whole )?number\.$')), findsOneWidget);
      await press(tester, find.text('Back to review'));
      expect(find.text('Save changes'), findsNothing);
      final edit = b.container.read(wizardControllerProvider).edit!;
      expect(edit.plan().changed, isEmpty);

      await tester.enterText(_field(label), good);
      await tester.pumpAndSettle();
      await press(tester, find.text('Back to review'));
      expect(find.text('Save changes'), findsOneWidget);
      expect(edit.plan().changed, hasLength(1));
    });
  }

  testWidgets('an unreadable number folded away holds nothing', (tester) async {
    final b = _Bench();
    await b.open(tester);
    await b.step(tester, 4);
    await tester.enterText(_field('Settle time (s)'), '1,5');
    await tester.pumpAndSettle();
    await press(tester, find.text('Advanced'));
    expect(_field('Settle time (s)'), findsNothing);
    await press(tester, find.text('Back to review'));
    expect(find.text('Save changes'), findsOneWidget);
    final edit = b.container.read(wizardControllerProvider).edit!;
    expect(edit.plan().changed, isEmpty);
  });

  testWidgets('dither and settle take three decimals behind a comma', (
    tester,
  ) async {
    final b = _Bench();
    await b.open(tester);
    await b.step(tester, 4);
    await tester.enterText(_field('Dither (main-camera pixels)'), '3,125');
    await tester.enterText(_field('Settle tolerance (arc-seconds)'), '1,250');
    await tester.pumpAndSettle();
    final guider = b.container.read(wizardControllerProvider).draft.guider;
    expect((guider.ditherMainPx, guider.settleArcsec), (3.125, 1.25));
  });

  testWidgets('emptied guiding numbers come back as they were saved', (
    tester,
  ) async {
    final b = _Bench();
    await b.open(tester);
    await b.step(tester, 4);
    for (final label in [
      'Dither (main-camera pixels)',
      'Settle tolerance (arc-seconds)',
      'Settle time (s)',
    ]) {
      await tester.enterText(_field(label), '3');
      await tester.enterText(_field(label), '');
    }
    await tester.enterText(_field('OpenAstro Guider host:port'), '');
    await press(tester, find.text('Back to review'));
    final edit = b.container.read(wizardControllerProvider).edit!;
    expect(edit.plan().changed, isEmpty);
    expect(readReview(tester)['OpenAstro Guider']!['Address'], '[fd00::12]:4500');
  });

  group('another guide camera', () {
    for (final mount in ['', 'Alpaca Mount']) {
      testWidgets('and back is no change (saved mount: "$mount")', (
        tester,
      ) async {
        final profile = filledProfile();
        profile['phd2']!['guider_mount'] = mount;
        final b = _Bench(EditRig(profile));
        await b.open(tester);
        await b.step(tester, 4);
        await _choose(tester, 'Guide camera', _newCam);
        await tester.pumpAndSettle();
        final edit = b.container.read(wizardControllerProvider).edit!;
        expect(edit.draft.guider.guiderMount, 'Alpaca Mount [10.0.0.5:11111/0]');
        expect(edit.draft.guider.guidePixelSizeUm, 9.9);
        await _choose(tester, 'Guide camera', _oldCam);
        await tester.pumpAndSettle();
        expect(edit.plan().isEmpty, isTrue, reason: '${edit.plan().changed}');
      });
    }

    testWidgets('and back keeps a mount the user picked', (tester) async {
      final b = _Bench();
      await b.open(tester);
      await b.step(tester, 4);
      await _choose(tester, 'Guide camera', _newCam);
      await tester.pumpAndSettle();
      await _choose(
        tester,
        'Guide mount (pulse target)',
        'Alpaca Mount [10.0.0.5:11111/0]',
      );
      await _choose(tester, 'Guide camera', _oldCam);
      await tester.pumpAndSettle();
      expect(b.container.read(wizardControllerProvider).edit!.plan().changed, {
        ProfileSection.guider: {'guider_mount'},
      });
    });

    testWidgets('gets its own pixel size, not the one asked before', (
      tester,
    ) async {
      final slow = Completer<double?>();
      final b = _Bench();
      final slower = Completer<double?>();
      b.equipment.sizes.addAll({2: slow.future, 3: slower.future});
      await b.open(tester);
      await b.step(tester, 4);
      await _choose(tester, 'Guide camera', _newCam);
      final guider = b.container.read(wizardControllerProvider).draft.guider;
      expect(guider.guidePixelSizeUm, isNull, reason: 'not the old camera\'s');
      await _choose(tester, 'Guide camera', _thirdCam);
      slow.complete(2.4);
      await tester.pumpAndSettle();
      expect(guider.guidePixelSizeUm, isNull);
      slower.complete(4.4);
      await tester.pumpAndSettle();
      expect(guider.guidePixelSizeUm, 4.4);
    });

    for (final (what, size, saved) in [
      ('comes after the step is left', 2.4, 2.4),
      ('never comes', null, 0),
    ]) {
      testWidgets('whose pixel size $what: Save waits for it', (tester) async {
        final slow = Completer<double?>();
        final b = _Bench();
        b.equipment.sizes[2] = slow.future;
        await b.open(tester);
        await b.step(tester, 4);
        await _choose(tester, 'Guide camera', _newCam);
        await tester.tap(find.text('Back to review'));
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.text('Save changes'));
        await tester.pump(const Duration(seconds: 1));
        expect(b.rig.told, isEmpty);
        slow.complete(size);
        await tester.pumpAndSettle();
        final now = b.rig.store.sectionOf('phd2')! as Map;
        expect(now['guider_camera'], _newCam);
        expect(now['guide_pixel_size'], saved);
      });
    }
  });

  testWidgets('a saved filter name with a comma stays whole', (tester) async {
    final profile = filledProfile();
    profile['filter-set'] = {
      'filters': [
        {'name': 'L-eXtreme, 7nm', 'kind': 'duo', 'bandwidth_nm': 7},
        {'name': 'L', 'kind': 'l', 'bandwidth_nm': 0},
      ],
    };
    final b = _Bench(EditRig(profile));
    await b.open(tester);
    await b.step(tester, 3);
    await tester.enterText(
      _field('Filter names'),
      'L-eXtreme, 7nm, L, Ha',
    );
    await press(tester, find.text('Back to review'));
    await _save(tester);
    final now = (b.rig.store.sectionOf('filter-set')! as Map)['filters'] as List;
    expect([for (final f in now) f['name']], ['L-eXtreme, 7nm', 'L', 'Ha']);
    expect(now.first['kind'], 'duo');
  });
}
