import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/refusal.dart';
import 'package:openastroara/state/equipment/mount_home_ask_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/rig_prompts_state.dart';
import 'package:openastroara/widgets/equipment/mount_home_connect_banner.dart';
import 'package:openastroara/widgets/rig_prompts_listener.dart';

/// Item L — the banner that asks "Is it at Home?" right after the mount
/// connects saying Home.

final _en = lookupAppLocalizations(const Locale('en'));

class _Mount extends MountNotifier {
  @override
  Future<MountStatus?> build() async => MountStatus.fromJson(const {
    'device_id': 'm',
    'name': 'Test mount',
    'state': 'connected',
    'runtime': {
      'state': 'idle',
      'declination_degrees': 89.97,
      'altitude_degrees': 40.04,
      'at_home': true,
      'position_unverified': true,
      'position_unverified_reason': 'at_home_on_connect',
    },
  });

  @override
  Future<void> refresh([EquipmentDeviceClient<MountStatus>? client]) async {}
}

/// The module with the question open; records its Yes.
class _Prompts extends RigPromptsNotifier {
  final confirmed = <RigPrompt>[];

  @override
  List<RigPrompt> build() => const [
    RigPrompt(RigPromptKind.mountHomeOnConnect),
  ];

  @override
  Future<void> confirmHome(RigPrompt prompt) async {
    confirmed.add(prompt);
    close(prompt);
  }
}

Future<_Prompts> _pump(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final prompts = _Prompts();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mountProvider.overrideWith(_Mount.new),
        rigPromptsProvider.overrideWith(() => prompts),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MountHomeConnectBanner(
          child: RigPromptsListener(child: Scaffold(body: Text('page'))),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return prompts;
}

void main() {
  testWidgets(
    'the banner asks with where the mount says it points, and never the blocking dialog',
    (tester) async {
      await _pump(tester);
      expect(find.text(_en.homeAskConnectTitle), findsOneWidget);
      expect(
        find.text(_en.homeAskConnectBody('+89° 58′', '40° 02′')),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing, reason: 'it never blocks');
      await tester.tap(find.text('page'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Yes on the banner confirms Home through the Prompt module', (
    tester,
  ) async {
    final prompts = await _pump(tester);
    await tester.tap(find.byKey(const Key('home-connect-yes')));
    await tester.pumpAndSettle();
    expect(prompts.confirmed, hasLength(1));
    expect(find.byKey(const Key('home-connect-banner')), findsNothing);
  });

  testWidgets('Not sure closes the banner', (tester) async {
    final prompts = await _pump(tester);
    await tester.tap(find.byKey(const Key('home-connect-not-sure')));
    await tester.pumpAndSettle();
    expect(prompts.confirmed, isEmpty);
    expect(find.byKey(const Key('home-connect-banner')), findsNothing);
  });

  testWidgets('the banner waits while a refused move asks the same question', (
    tester,
  ) async {
    await _pump(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.text('page')),
    );
    final ask = container.read(mountHomeAskProvider.notifier);
    final answer = ask.ask(
      const Refusal(
        cause: RefusalCause.mountPositionUnverified,
        reason: 'mount-position-unverified',
        detail: 'Mount position unverified.',
      ),
      MountHomeAction.park,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home-connect-banner')), findsNothing);
    ask.cancel();
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
    expect(find.byKey(const Key('home-connect-banner')), findsOneWidget);
  });

  testWidgets('on a phone the banner fits with 44 px buttons', (tester) async {
    await _pump(tester, size: const Size(390, 844));
    final screen = Offset.zero & const Size(390, 844);
    for (final k in [
      'home-connect-banner',
      'home-connect-yes',
      'home-connect-not-sure',
    ]) {
      final r = tester.getRect(find.byKey(Key(k)));
      expect(
        screen.contains(r.topLeft) && screen.contains(r.bottomRight),
        isTrue,
        reason: '$k is on screen',
      );
    }
    for (final k in ['home-connect-yes', 'home-connect-not-sure']) {
      expect(
        tester.getSize(find.byKey(Key(k))).height,
        greaterThanOrEqualTo(44),
      );
    }
    expect(tester.takeException(), isNull);
  });
}
