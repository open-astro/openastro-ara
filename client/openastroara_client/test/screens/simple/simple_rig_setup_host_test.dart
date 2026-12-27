import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/simple/simple_rig_setup_sheet.dart';
import 'package:openastroara/state/rig_setup_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';

class _Dismissed extends RigSetupDismissedController {
  _Dismissed(this.dismissed);
  final bool dismissed;
  @override
  Future<bool> build() async => dismissed;
}

class _Facts extends Notifier<RigSetupFacts?> {
  @override
  RigSetupFacts? build() => null;
  void set(RigSetupFacts facts) => state = facts;
}

final _facts = NotifierProvider<_Facts, RigSetupFacts?>(_Facts.new);

void main() {
  // Seen on an upright phone: the layout around the host moved in the frame
  // the rig's answers came in.
  testWidgets('a host replaced before its sheet opened leaves the opening to the next one', (tester) async {
    final container = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(const AraServer(hostname: '192.0.2.10', port: 5555, uuid: 'rig-a')),
        rigSetupDismissedProvider.overrideWith(() => _Dismissed(false)),
        rigSetupFactsProvider.overrideWith((ref) => ref.watch(_facts)),
      ],
    );
    addTearDown(container.dispose);
    final opened = <String>{};
    Widget shell(String host) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SimpleRigSetupHost(
            key: Key(host),
            autoOpened: opened,
            onOpenRig: () {},
            onOpenOptics: () {},
            onOpenGuider: () {},
          ),
        ),
      ),
    );
    await tester.pumpWidget(shell('first'));
    await tester.pump();
    container.read(_facts.notifier).set(
      const RigSetupFacts(latitudeDeg: 0, longitudeDeg: 0, opticsConfigured: true),
    );
    // The first host hears of the gaps now, and is gone by the end of the frame.
    container.read(rigSetupGapsProvider);
    await tester.pumpWidget(shell('second'));
    await tester.pump();
    expect(find.byKey(const Key('simple-rig-setup')), findsOneWidget);
    expect(opened, {'rig-a'});

    // Closed by hand, it stays closed: a rebuilt host does not open it again.
    container.read(rigSetupSheetProvider.notifier).set(false);
    await tester.pumpWidget(shell('third'));
    await tester.pump();
    expect(find.byKey(const Key('simple-rig-setup')), findsNothing);
  });

  testWidgets('a sheet still marked open from another rig opens for this one once its facts are in', (tester) async {
    final container = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(const AraServer(hostname: '192.0.2.12', port: 5555, uuid: 'rig-c')),
        rigSetupDismissedProvider.overrideWith(() => _Dismissed(false)),
        rigSetupFactsProvider.overrideWith((ref) => ref.watch(_facts)),
      ],
    );
    addTearDown(container.dispose);
    container.read(rigSetupSheetProvider.notifier).set(true);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SimpleRigSetupHost(
              autoOpened: <String>{},
              onOpenRig: () {},
              onOpenOptics: () {},
              onOpenGuider: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    container.read(_facts.notifier).set(
      const RigSetupFacts(latitudeDeg: 0, longitudeDeg: 0, opticsConfigured: true),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('simple-rig-setup')), findsOneWidget);
  });

  // Left open on another rig, or before Standard's own Not now.
  testWidgets('a sheet left open by another shell shows neither the sheet nor its done pill', (tester) async {
    final container = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(const AraServer(hostname: '192.0.2.11', port: 5555, uuid: 'rig-b')),
        rigSetupDismissedProvider.overrideWith(() => _Dismissed(true)),
        rigSetupFactsProvider.overrideWith((ref) => ref.watch(_facts)),
      ],
    );
    addTearDown(container.dispose);
    container.read(rigSetupSheetProvider.notifier).set(true);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SimpleRigSetupHost(
              autoOpened: <String>{},
              onOpenRig: () {},
              onOpenOptics: () {},
              onOpenGuider: () {},
            ),
          ),
        ),
      ),
    );
    container.read(_facts.notifier).set(
      const RigSetupFacts(latitudeDeg: 0, longitudeDeg: 0, opticsConfigured: true),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('simple-rig-setup')), findsNothing);
    container.read(_facts.notifier).set(
      const RigSetupFacts(latitudeDeg: 41, longitudeDeg: -74, opticsConfigured: true),
    );
    await tester.pump();
    await tester.pump();
    expect(container.read(simpleMessagesProvider), isEmpty);
  });
}
