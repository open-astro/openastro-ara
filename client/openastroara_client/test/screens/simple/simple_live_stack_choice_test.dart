import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n/app_localizations_en.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/simple/phone_sheet.dart';
import 'package:openastroara/screens/simple/simple_live_stack_row.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/simple_live_stack_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/theme/ara_colors.dart';

import '../../helpers/fake_session_live_stack_client.dart';

class _MemPrefs extends SimpleModePrefsService {
  bool value = false;
  @override
  Future<bool> load() async => value;
  @override
  Future<void> save(bool enabled) async => value = enabled;
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  FakeSessionLiveStackClient daemon,
) async {
  final c = ProviderContainer(
    overrides: [
      activeServerProvider.overrideWithValue(
        const AraServer(hostname: '192.0.2.10', port: 5000),
      ),
      sessionLiveStackApiFactoryProvider.overrideWithValue((_) => daemon),
      simpleLiveStackViewPrefsProvider.overrideWithValue(_MemPrefs()),
    ],
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 248,
              child: PhoneLook(child: SimpleLiveStackRow()),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return c;
}

Color? _fill(WidgetTester tester, String id) => tester
    .widget<Material>(
      find
          .ancestor(
            of: find.byKey(Key('simple-live-stack-view-$id')),
            matching: find.byType(Material),
          )
          .first,
    )
    .color;

void main() {
  testWidgets('the chosen view is filled with the selection tint and the '
      'other with the tile fill, not Material chips', (tester) async {
    await _pump(tester, FakeSessionLiveStackClient()..enabled = true);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(
      (_fill(tester, 'stack'), _fill(tester, 'last')),
      (AraColors.selectionTint, AraColors.tileFill),
    );
    await tester.tap(find.byKey(const Key('simple-live-stack-view-last')));
    await tester.pump();
    expect(
      (_fill(tester, 'stack'), _fill(tester, 'last')),
      (AraColors.tileFill, AraColors.selectionTint),
    );
  });

  testWidgets('Live Stack is a switch beside the word for its state', (
    tester,
  ) async {
    final daemon = FakeSessionLiveStackClient()..enabled = true;
    await _pump(tester, daemon);
    final word = find.descendant(
      of: find.byType(PhoneSwitch),
      matching: find.byType(Text),
    );
    bool on() => tester.widget<Switch>(find.byType(Switch)).value;
    expect((on(), tester.widget<Text>(word).data), (true, 'On'));
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.pump();
    expect((on(), tester.widget<Text>(word).data), (false, 'Off'));
    expect(daemon.count('stop'), 1);
  });

  testWidgets('a failed Live Stack start shows one message pill', (
    tester,
  ) async {
    final c = await _pump(
      tester,
      FakeSessionLiveStackClient()..startError = StateError('refused'),
    );
    expect(c.read(simpleMessagesProvider), isEmpty);
    await tester.tap(find.byKey(const Key('simple-live-stack-on')));
    await tester.pump();
    final pills = c.read(simpleMessagesProvider);
    expect(pills, hasLength(1));
    expect(
      (pills.single.kind, pills.single.title),
      (
        SimpleMessageKind.error,
        AppLocalizationsEn().simpleLiveStackCouldntStart,
      ),
    );
  });

  testWidgets('with the stack on, the switch, the view choice and Reset keep '
      '8 px apart, at normal and large text', (tester) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pump(tester, FakeSessionLiveStackClient()..enabled = true);
    Rect rect(String id) =>
        tester.getRect(find.byKey(Key('simple-live-stack-$id')));
    for (final scale in [1.0, 1.3, 2.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pump();
      expect(
        rect('view-last').top - tester.getRect(find.byType(PhoneSwitch)).bottom,
        greaterThanOrEqualTo(8),
        reason: 'the switch to the view choice at ${scale}x',
      );
      expect(
        rect('reset').top - rect('view-stack').bottom,
        greaterThanOrEqualTo(8),
        reason: 'the view choice to Reset at ${scale}x',
      );
    }
  });
}
