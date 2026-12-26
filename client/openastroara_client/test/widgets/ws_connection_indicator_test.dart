import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/ws_event_stream.dart';
import 'package:openastroara/state/software_state.dart' show RigAway, rigAwayProvider;
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/status_indicator.dart';
import 'package:openastroara/widgets/ws_connection_indicator.dart';

void main() {
  group('describeWsConnection', () {
    test('maps each link state to a status level + label', () {
      expect(describeWsConnection(WsConnectionState.connecting), (StatusLevel.info, 'Server connecting…'));
      expect(describeWsConnection(WsConnectionState.connected), (StatusLevel.connected, 'Server connected'));
      expect(describeWsConnection(WsConnectionState.reconnecting), (StatusLevel.changing, 'Server reconnecting…')); // DESIGN.md status rule: on its way (blue)
      expect(describeWsConnection(WsConnectionState.disconnected), (StatusLevel.disconnected, 'Server disconnected'));
    });
  });

  testWidgets('says that the SBC is being updated instead of a lost server', (tester) async {
    for (final (away, words) in [
      (RigAway.updates, 'The SBC is being updated'),
      (null, 'Server reconnecting…'),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(ProviderScope(
        overrides: [
          rigAwayProvider.overrideWithValue(away),
          wsConnectionStateProvider.overrideWith((ref) => Stream.value(WsConnectionState.reconnecting)),
        ],
        child: const MaterialApp(home: Scaffold(body: WsConnectionIndicator())),
      ));
      await tester.pump();
      expect(find.text(words), findsOneWidget);
    }
  });

  testWidgets('renders Server disconnected by default (no server / provider loading)', (tester) async {
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: Scaffold(body: WsConnectionIndicator())),
    ));
    expect(find.text('Server disconnected'), findsOneWidget);
  });
}
