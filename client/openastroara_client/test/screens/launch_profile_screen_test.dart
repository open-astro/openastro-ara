import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guider_twin.dart';
import 'package:openastroara/models/profile_list.dart';
import 'package:openastroara/models/profile_meta.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/launch_profile_screen.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/saved_server_state.dart';

/// In-memory ProfileApi double — same shape as the one in
/// profile_management_state_test.dart, plus a select-error injector.
class _FakeApi extends ProfileApi {
  _FakeApi() : super(const AraServer(hostname: 'test', port: 1));

  List<ProfileMeta> profiles = const [
    ProfileMeta(id: 'id-1', name: 'My Backyard Rig'),
    ProfileMeta(id: 'id-2', name: 'Travel Rig'),
  ];
  String? activeId = 'id-1';
  final List<String> selectCalls = [];
  Object? selectError;
  List<ProfileDeviceMessage> selectMessages = const [];

  @override
  Future<ProfileList> listProfiles() async =>
      ProfileList(activeId: activeId, profiles: List.of(profiles));

  @override
  Future<List<ProfileDeviceMessage>> selectProfile(String id) async {
    selectCalls.add(id);
    if (selectError != null) throw selectError!;
    activeId = id;
    return selectMessages;
  }

  final List<String> deleteCalls = [];
  final List<bool> deleteGuiderFlags = [];
  Object? deleteError;
  ProfileDeleteResult deleteResult = ProfileDeleteResult.kept;
  GuiderTwinPreview? twin;

  @override
  Future<ProfileDeleteResult> deleteProfile(String id,
      {bool deleteGuiderProfile = false}) async {
    deleteCalls.add(id);
    deleteGuiderFlags.add(deleteGuiderProfile);
    if (deleteError != null) throw deleteError!;
    profiles = [for (final p in profiles) if (p.id != id) p];
    return deleteResult;
  }

  @override
  Future<GuiderTwinPreview> getGuiderTwin(String id) async {
    final t = twin;
    if (t == null) throw StateError('no twin preview (old daemon)');
    return t;
  }
}

Future<ProviderContainer> _pump(WidgetTester tester, _FakeApi api) async {
  final container = ProviderContainer(
      overrides: [profileApiProvider.overrideWithValue(api)]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(home: LaunchProfileScreen()),
  ));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('shows the active profile pre-selected with an Image button',
      (tester) async {
    final container = await _pump(tester, _FakeApi());
    expect(find.text('My Backyard Rig'), findsOneWidget); // dropdown value
    expect(find.text('Image'), findsOneWidget);
    // §30.2: Add / Import always visible.
    expect(find.text('Add a Profile'), findsOneWidget);
    expect(find.text('Import Profile'), findsOneWidget);
    expect(container.read(profileGatePassedProvider), isFalse);
  });

  testWidgets('Image on the already-active profile passes the gate without a select RPC',
      (tester) async {
    final api = _FakeApi();
    final container = await _pump(tester, api);
    await tester.tap(find.text('Image'));
    await tester.pumpAndSettle();
    expect(api.selectCalls, isEmpty);
    expect(container.read(profileGatePassedProvider), isTrue);
  });

  testWidgets('picking another profile then Image selects it on the daemon first',
      (tester) async {
    final api = _FakeApi();
    final container = await _pump(tester, api);
    await tester.tap(find.text('My Backyard Rig'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Travel Rig').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Image'));
    await tester.pumpAndSettle();
    expect(api.selectCalls, ['id-2']);
    expect(container.read(profileGatePassedProvider), isTrue);
  });

  testWidgets('a failed profile switch keeps the gate closed and shows the error',
      (tester) async {
    final api = _FakeApi()..selectError = StateError('daemon said no');
    final container = await _pump(tester, api);
    await tester.tap(find.text('My Backyard Rig'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Travel Rig').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Image'));
    await tester.pumpAndSettle();
    expect(container.read(profileGatePassedProvider), isFalse);
    expect(find.text('daemon said no'), findsOneWidget);
  });

  testWidgets('a device that failed the switch is named in a SnackBar and the gate still passes',
      (tester) async {
    final api = _FakeApi()
      ..selectMessages = const [
        ProfileDeviceMessage(deviceName: 'AM5', message: 'Could not connect.'),
      ];
    final c = await _pump(tester, api);
    await tester.tap(find.text('My Backyard Rig'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Travel Rig').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Image'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('AM5: Could not connect.'), findsOneWidget);
    expect(c.read(profileGatePassedProvider), isTrue);
  });

  testWidgets('no profiles: dropdown + Image hidden, Add / Import remain',
      (tester) async {
    final api = _FakeApi()
      ..profiles = const []
      ..activeId = null;
    await _pump(tester, api);
    expect(find.text('Image'), findsNothing);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.text('Add a Profile'), findsOneWidget);
    expect(find.text('Import Profile'), findsOneWidget);
  });

  testWidgets('no server: shows the friendly error with a Retry action',
      (tester) async {
    final container = ProviderContainer(
        overrides: [profileApiProvider.overrideWithValue(null)]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: LaunchProfileScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Connect to your rig'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Image'), findsNothing);
  });

  testWidgets(
      'deleting the ACTIVE profile is allowed and spells out the fallback',
      (tester) async {
    // Any profile is deletable now — the daemon falls back (newest remaining,
    // or a reseeded factory Default for the last one), so the client no
    // longer disables the button; the confirm dialog states the consequence.
    final api = _FakeApi();
    await _pump(tester, api);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.text('Delete profile?'), findsOneWidget);
    expect(find.textContaining('most recent remaining profile becomes active'),
        findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(api.deleteCalls, ['id-1']); // pre-selected = the active profile
  });

  testWidgets('picking a non-active profile enables delete; confirm deletes it',
      (tester) async {
    final api = _FakeApi();
    await _pump(tester, api);
    await tester.tap(find.text('My Backyard Rig'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Travel Rig').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithIcon(IconButton, Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.text('Delete profile?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(api.deleteCalls, ['id-2']);
    // The dropdown fell back to the (still-active) remaining profile.
    expect(find.text('My Backyard Rig'), findsOneWidget);
  });

  testWidgets('deleting the LAST profile warns it goes back to profile setup',
      (tester) async {
    final api = _FakeApi()
      ..profiles = const [ProfileMeta(id: 'id-1', name: 'My Backyard Rig')];
    await _pump(tester, api);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.textContaining('taken back to profile setup'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(api.deleteCalls, ['id-1']);
    // The list is now empty → the box shows the no-profiles state, and the
    // always-visible Add/Import actions are the way forward (§30.2).
    expect(find.textContaining('No profiles yet'), findsOneWidget);
    expect(find.text('Add a Profile'), findsOneWidget);
  });

  testWidgets('the guider checkbox passes the choice to the API and reports the outcome',
      (tester) async {
    final api = _FakeApi()
      ..twin = const GuiderTwinPreview(
          twinNames: ['Travel Rig', 'ara-travel-rig-deadbeef'],
          exists: true,
          shared: false,
          canDeleteNow: true)
      ..deleteResult =
          const ProfileDeleteResult(guiderProfile: GuiderTwinOutcome.deleted);
    await _pump(tester, api);
    await tester.tap(find.text('My Backyard Rig'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Travel Rig').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithIcon(IconButton, Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.textContaining('Also delete its OpenAstro Guider profile "Travel Rig"'),
        findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(api.deleteCalls, ['id-2']);
    expect(api.deleteGuiderFlags, [true], reason: 'the checkbox defaults on');
    expect(find.text('Guider profile deleted'), findsOneWidget);
  });

  testWidgets('an old daemon with no twin route offers nothing about the guider',
      (tester) async {
    final api = _FakeApi(); // twin stays null → getGuiderTwin throws
    await _pump(tester, api);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.textContaining('OpenAstro Guider profile'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(api.deleteGuiderFlags, [false]);
  });

  testWidgets('cancel deletes nothing', (tester) async {
    final api = _FakeApi();
    await _pump(tester, api);
    await tester.tap(find.text('My Backyard Rig'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Travel Rig').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithIcon(IconButton, Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.deleteCalls, isEmpty);
  });

  // #1129: the header read "Connected to openastro" while the profile load
  // said the rig didn't answer, and the screen had no way back to the scan.
  testWidgets('an unreachable rig is named, not reported as connected', (tester) async {
    final api = _UnreachableApi();
    final container = ProviderContainer(overrides: [
      profileApiProvider.overrideWithValue(api),
      activeServerProvider.overrideWithValue(
          const AraServer(hostname: 'rig.local', port: 5555, mdnsName: 'openastro')),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: LaunchProfileScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Rig: openastro'), findsOneWidget);
    expect(find.textContaining('Connected to'), findsNothing);
    expect(find.textContaining("didn't answer"), findsOneWidget);

    // ...and the screen is no longer a dead end: the rig chooser opens.
    expect(container.read(serverChooserRequestedProvider), isFalse);
    await tester.tap(find.text('Choose a different rig'));
    await tester.pump();
    expect(container.read(serverChooserRequestedProvider), isTrue);
  });

  testWidgets('on a phone a long profile name ends before the arrow, inside its box', (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _FakeApi()
      ..profiles = const [ProfileMeta(id: 'id-1', name: 'Askar 120APO + ASI2600MM Pro at the dark site')];
    await _pump(tester, api);
    final name = tester.getRect(find.text('Askar 120APO + ASI2600MM Pro at the dark site').first);
    final arrow = tester.getRect(find.byIcon(Icons.arrow_drop_down));
    expect(name.right, lessThanOrEqualTo(arrow.left), reason: 'name $name, arrow $arrow');
  });
}

class _UnreachableApi extends _FakeApi {
  @override
  Future<ProfileList> listProfiles() async => throw DioException.connectionError(
        requestOptions: RequestOptions(path: '/api/v1/profiles'),
        reason: 'No route to host',
      );
}
