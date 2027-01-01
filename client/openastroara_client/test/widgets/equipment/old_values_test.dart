import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/simple/simple_plan_panel.dart' show SimplePlanAbout;
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/equipment/mount_pointing_readout.dart';

/// #2502 — lines with a number of a device drop it when the link is down.

class _Mount extends MountNotifier {
  @override
  Future<MountStatus?> build() async => MountStatus.fromJson(const {
    'state': 'connected',
    'runtime': {'right_ascension_hours': 5.5, 'dec_deg': 20.0, 'altitude_deg': 45.5, 'azimuth_deg': 90.5},
  });
}

class _Guider extends GuiderStatusNotifier {
  @override
  Future<GuiderStatus?> build() async => GuiderStatus.fromJson(const {
    'state': 'connected',
    'runtime': {'state': 'guiding', 'rms_total_arcsec': 0.62},
  });
}

class _Run extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async =>
      const SequenceRunStateInfo(sequenceId: 's', runId: 'r', state: SequenceRunState.running);
}

Future<void> _show(WidgetTester tester, Widget line, {required bool linkUp}) async {
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        mountProvider.overrideWith(_Mount.new),
        guiderStatusProvider.overrideWith(_Guider.new),
        sequenceRunStateProvider.overrideWith(_Run.new),
        serverLinkUpProvider.overrideWithValue(linkUp),
      ],
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: line),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('with the link down the mount readout has no position', (tester) async {
    final digits = find.textContaining('05h 30m');
    await _show(tester, const MountPointingReadout(), linkUp: true);
    expect(digits, findsWidgets);
    await _show(tester, const MountPointingReadout(), linkUp: false);
    expect(digits, findsNothing);
  });

  testWidgets("with the link down the plan's line has no guiding RMS", (tester) async {
    final rms = find.textContaining('0.62');
    await _show(tester, const SimplePlanAbout(), linkUp: true);
    expect(rms, findsOneWidget);
    await _show(tester, const SimplePlanAbout(), linkUp: false);
    expect(rms, findsNothing);
  });
}
