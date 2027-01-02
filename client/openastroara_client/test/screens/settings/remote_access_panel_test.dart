import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/settings/panels/remote_access_panel.dart';
import 'package:openastroara/services/remote_rig_service.dart';
import 'package:openastroara/services/server_api.dart' show RigUse;
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/remote_rig_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart'
    show kOptionsTabIndex;
import 'package:openastroara/state/simple_mode_state.dart';

import '../../helpers/fake_box.dart';

const _host = '192.0.2.7';
const _name = 'openastro.tail1234.ts.net';

class _Remote extends RemoteRigService {
  List<RemoteRig> rigs = const [];
  @override
  Future<List<RemoteRig>> load() async => rigs;
  @override
  Future<void> save(List<RemoteRig> rigs) async => this.rigs = rigs;
}

class _Tab extends SelectedTabIndexNotifier {
  @override
  int build() => kOptionsTabIndex;
}

Finder _key(String key) => find.byKey(Key(key));

Future<void> _settle(WidgetTester tester, [int seconds = 0]) async {
  for (var i = 0; i < seconds; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _press(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await _settle(tester);
}

/// The page alone, for a rig on [box].
Future<ProviderContainer> _show(
  WidgetTester tester,
  FakeBox box, {
  Size size = const Size(390, 760),
  double textScale = 1,
  bool simple = true,
  bool rig = true,
  Locale locale = const Locale('en'),
  _Remote? remote,
}) async {
  await tester.pumpWidget(const SizedBox());
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      ...box.overrides(_host).cast(),
      simpleModeActiveProvider.overrideWithValue(simple),
      selectedTabIndexProvider.overrideWith(_Tab.new),
      activeServerProvider.overrideWithValue(
        rig ? const AraServer(hostname: _host, port: 5555) : null,
      ),
      remoteRigServiceProvider.overrideWithValue(remote ?? _Remote()),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(body: RemoteAccessPanel()),
      ),
    ),
  );
  await _settle(tester);
  return container;
}

void main() {
  testWidgets(
    'Turn on installs, offers the sign-in page and its code, and ends with the account (#2552)',
    (tester) async {
      final box = FakeBox.rig();
      await _show(tester, box);
      expect(find.text('Remote access is off'), findsOneWidget);
      expect(_key('remote-link'), findsNothing);
      await _press(tester, 'remote-turn-on');
      expect(box.told, ['tailscale/on']);
      expect(find.text('Installing Tailscale…'), findsOneWidget);
      expect(_key('remote-turn-on'), findsNothing);
      box.tailscale = tailscaleSample('needs_login');
      await _settle(tester, 2);
      expect(find.text('Sign in to Tailscale'), findsOneWidget);
      expect(_key('remote-sign-in'), findsOneWidget);
      expect(_key('remote-qr'), findsOneWidget);
      box.tailscale = tailscaleSample('connected')..['ViaTailscale'] = false;
      await _settle(tester, 2);
      expect(find.text('Remote access is on'), findsOneWidget);
      for (final text in [
        'observer@example.com',
        _name,
        '100.101.102.103',
        DateFormat.yMMMd('en').format(DateTime.utc(2027, 7).toLocal()),
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(_key('remote-qr'), findsNothing);
    },
  );

  testWidgets(
    'the account stays in view while it is linked, also when it is off or has expired (#2552)',
    (tester) async {
      for (final state in ['off', 'expired', 'connecting', 'connected']) {
        await _show(
          tester,
          FakeBox.rig()
            ..tailscale = (tailscaleSample('off_linked')..['State'] = state),
        );
        expect(
          find.text('observer@example.com'),
          findsOneWidget,
          reason: state,
        );
        expect(_key('remote-unlink'), findsOneWidget, reason: state);
      }
    },
  );

  testWidgets(
    'an account that nobody can name is called unknown, and can be unlinked (#2552)',
    (tester) async {
      for (final (state, linked, words) in [
        ('connected', true, 'Not known.'),
        ('not_answering', true, 'Not known.'),
        ('not_answering', false, 'or to whose account'),
      ]) {
        await _show(
          tester,
          FakeBox.rig()
            ..tailscale = (tailscaleSample('not_installed')
              ..addAll({'State': state, 'Linked': linked})),
        );
        final why = '$state $linked';
        expect(find.textContaining(words), findsOneWidget, reason: why);
        expect(_key('remote-turn-off'), findsOneWidget, reason: why);
        expect(_key('remote-unlink'), findsOneWidget, reason: why);
      }
    },
  );

  testWidgets(
    'an AlpacaBridge that refuses the name of the rig says why (#2552)',
    (tester) async {
      await _show(tester, FakeBox.rig()..refusesHost = true);
      expect(
        find.textContaining('add it under Allowed host names'),
        findsOneWidget,
      );
      expect(find.text('Asking the SBC…'), findsNothing);
      expect(_key('remote-turn-on'), findsNothing);
    },
  );

  testWidgets(
    'who gets access is said in every state in which it can be turned on (#2552)',
    (tester) async {
      for (final state in [
        'not_installed',
        'installing',
        'needs_login',
        'connected',
        'off_linked',
        'failed_install',
        'not_answering',
        'needs_login_hidden',
      ]) {
        await _show(tester, FakeBox.rig()..tailscale = tailscaleSample(state));
        expect(
          find.textContaining(
            'Anyone on the rig’s Wi-Fi or in its Tailscale account',
          ),
          findsOneWidget,
          reason: state,
        );
      }
    },
  );

  testWidgets(
    'Turn off asks only when it cuts this app off, and Unlink always asks (#2552)',
    (tester) async {
      final box = FakeBox.rig()..tailscale = tailscaleSample('connected');
      await _show(tester, box);
      await _press(tester, 'remote-turn-off');
      expect(find.textContaining('will lose the rig'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(box.told, isEmpty);
      await _press(tester, 'remote-turn-off');
      await _press(tester, 'remote-sure');
      expect(box.told, ['tailscale/off']);

      final near = FakeBox.rig()
        ..tailscale = (tailscaleSample('connected')..['ViaTailscale'] = false);
      await _show(tester, near);
      await _press(tester, 'remote-unlink');
      expect(find.text('Unlink this rig from Tailscale?'), findsOneWidget);
      expect(find.textContaining('will lose the rig'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      await _press(tester, 'remote-turn-off');
      expect(near.told, ['tailscale/off']);
      await _press(tester, 'remote-unlink');
      await _press(tester, 'remote-sure');
      expect(near.told, ['tailscale/off', 'tailscale/unlink']);
      expect(_key('remote-link'), findsNothing);
    },
  );

  testWidgets(
    'a rig without internet, one in use and an old AlpacaBridge each say what to do (#2552)',
    (tester) async {
      await _show(
        tester,
        FakeBox.rig()..tailscale = tailscaleSample('failed_install'),
      );
      expect(find.textContaining('The SBC has no internet'), findsOneWidget);
      expect(_key('remote-turn-on'), findsOneWidget);

      await _show(tester, FakeBox.rig()..rigUse = RigUse.busy);
      await _press(tester, 'remote-turn-on');
      expect(
        find.textContaining('The SBC is working with your equipment'),
        findsOneWidget,
      );

      await _show(tester, FakeBox.rig()..tailscale = null);
      expect(find.text('AlpacaBridge is too old'), findsOneWidget);
      expect(_key('remote-updates'), findsOneWidget);
      expect(_key('remote-turn-on'), findsNothing);

      await _show(
        tester,
        FakeBox.rig()
          ..tailscale = (tailscaleSample('not_installed')
            ..['State'] = 'unavailable'),
      );
      expect(find.text('Not possible on this SBC'), findsOneWidget);
      expect(_key('remote-turn-on'), findsNothing);

      await _show(tester, FakeBox.rig(), rig: false);
      expect(_key('remote-no-rig'), findsOneWidget);
    },
  );

  testWidgets(
    'a lost SBC leaves nothing to press, and says that Tailscale cut it off (#2552)',
    (tester) async {
      final box = FakeBox.rig()..tailscale = tailscaleSample('connected');
      await _show(tester, box);
      box.off = true;
      await _settle(tester, 16);
      expect(
        find.textContaining('does not answer through Tailscale any more'),
        findsOneWidget,
      );
      expect(
        tester.widget<OutlinedButton>(_key('remote-turn-off')).onPressed,
        isNull,
      );
      expect(
        tester.widget<TextButton>(_key('remote-unlink')).onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'the name is remembered with the id of the rig, and forgotten again (#2552)',
    (tester) async {
      final remote = _Remote();
      await _show(
        tester,
        FakeBox.rig()..tailscale = tailscaleSample('connected'),
        remote: remote,
      );
      await _press(tester, 'remote-remember');
      expect(remote.rigs, const [
        RemoteRig(host: _name, port: 5555, name: 'openastro', uuid: 'new-rig'),
      ]);
      expect(find.text('Forget this name on this device'), findsOneWidget);
      await _press(tester, 'remote-remember');
      expect(remote.rigs, isEmpty);
    },
  );

  testWidgets('the name can be copied (#2552)', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _show(
      tester,
      FakeBox.rig()..tailscale = tailscaleSample('connected'),
    );
    await tester.ensureVisible(find.byTooltip('Copy $_name'));
    await tester.tap(find.byTooltip('Copy $_name'));
    await _settle(tester);
    expect(copied, _name);
  });

  testWidgets(
    'every state fits every screen, with large text and in Brazilian Portuguese (#2552)',
    (tester) async {
      for (final size in const [
        Size(320, 568),
        Size(390, 844),
        Size(844, 390),
        Size(1280, 800),
      ]) {
        for (final (scale, locale) in const [
          (1.0, Locale('en')),
          (2.0, Locale('pt', 'BR')),
        ]) {
          for (final state in [
            'not_installed',
            'installing',
            'needs_login',
            'connected',
            'off_linked',
            'failed_install',
            'not_answering',
            'needs_login_hidden',
          ]) {
            await _show(
              tester,
              FakeBox.rig()..tailscale = tailscaleSample(state),
              size: size,
              textScale: scale,
              locale: locale,
              simple: size.width < 1000,
            );
            expect(_key('remote-title'), findsOneWidget);
            expect(
              tester.takeException(),
              isNull,
              reason: '$size x$scale $state',
            );
          }
        }
      }
    },
  );

  testWidgets(
    'a refused Turn off or Unlink through Tailscale says so, and not that it is cut off (#2552)',
    (tester) async {
      for (final key in ['remote-turn-off', 'remote-unlink']) {
        for (final (number, words) in [
          (0x40B, 'busy with another change'),
          (0x500, 'Not now.'),
        ]) {
          final box = FakeBox.rig()
            ..tailscale = tailscaleSample('connected')
            ..tailscaleRefusal = number;
          await _show(tester, box);
          await _press(tester, key);
          await _press(tester, 'remote-sure');
          await _settle(tester, 5);
          expect(box.told, hasLength(1));
          expect(
            find.textContaining(words),
            findsOneWidget,
            reason: '$key $number',
          );
          expect(find.text('Remote access is on'), findsOneWidget);
          expect(_key('remote-silent'), findsNothing);
        }
      }
    },
  );

  testWidgets(
    'a failure is told of Tailscale, not of Ara, in every state (#2552)',
    (tester) async {
      for (final (code, words) in [
        ('start_failed', 'Tailscale did not start'),
        ('server_unreachable', 'can’t reach Tailscale'),
        ('clock_wrong', 'clock is wrong. Connect'),
        ('interrupted', 'The change was interrupted'),
        ('brand_new', 'The SBC says: New words.'),
      ]) {
        for (final state in ['off_linked', 'connected']) {
          final status = tailscaleSample(state)
            ..['ErrorCode'] = code
            ..['ErrorText'] = 'New words.';
          await _show(tester, FakeBox.rig()..tailscale = status);
          expect(
            find.textContaining(words),
            findsOneWidget,
            reason: '$code $state',
          );
        }
      }
    },
  );

  testWidgets(
    'a Tailscale that does not answer can be turned on, turned off and unlinked (#2552)',
    (tester) async {
      for (final (keys, told) in [
        (['remote-turn-on'], 'tailscale/on'),
        (['remote-turn-off'], 'tailscale/off'),
        (['remote-unlink', 'remote-sure'], 'tailscale/unlink'),
      ]) {
        final box = FakeBox.rig()..tailscale = tailscaleSample('not_answering');
        await _show(tester, box);
        expect(find.text('Tailscale does not answer'), findsOneWidget);
        expect(find.text('Turn off'), findsOneWidget, reason: 'not Cancel');
        for (final key in keys) {
          await _press(tester, key);
        }
        expect(box.told, [told]);
      }
    },
  );

  testWidgets(
    'an expired sign-in names its account before and while it is renewed (#2552)',
    (tester) async {
      final box = FakeBox.rig()
        ..tailscale = (tailscaleSample('not_installed')
          ..addAll({
            'State': 'expired',
            'Linked': true,
            'Account': 'observer@example.com',
          }));
      await _show(tester, box);
      expect(find.text('observer@example.com'), findsOneWidget);
      expect(_key('remote-turn-on'), findsOneWidget);
      box.tailscale = tailscaleSample('needs_login')
        ..addAll({'Linked': true, 'Account': 'observer@example.com'});
      await _settle(tester, 15);
      expect(_key('remote-sign-in'), findsOneWidget);
      expect(find.text('observer@example.com'), findsOneWidget);
      expect(_key('remote-unlink'), findsOneWidget);
    },
  );

  testWidgets(
    'a sign-in that the SBC keeps to itself offers a new one and Cancel (#2552)',
    (tester) async {
      for (final key in ['remote-turn-on', 'remote-turn-off']) {
        final box = FakeBox.rig()
          ..tailscale = tailscaleSample('needs_login_hidden');
        await _show(tester, box);
        expect(
          find.textContaining('started on the SBC itself'),
          findsOneWidget,
        );
        expect(_key('remote-sign-in'), findsNothing);
        expect(_key('remote-qr'), findsNothing);
        expect(find.text('Cancel'), findsOneWidget);
        await _press(tester, key);
        expect(box.told, [
          key == 'remote-turn-on' ? 'tailscale/on' : 'tailscale/off',
        ]);
      }
      await _show(
        tester,
        FakeBox.rig()..tailscale = tailscaleSample('needs_login'),
      );
      expect(_key('remote-turn-on'), findsNothing, reason: 'its page is there');
    },
  );

  testWidgets(
    'a linked rig without internet says that it connects by itself, and can be turned off (#2552)',
    (tester) async {
      final box = FakeBox.rig()
        ..tailscale = (tailscaleSample('off_linked')..['State'] = 'connecting');
      await _show(tester, box);
      expect(find.textContaining('connects by itself'), findsOneWidget);
      expect(find.text('Turn off'), findsOneWidget);
      expect(_key('remote-unlink'), findsOneWidget);
      await _press(tester, 'remote-turn-off');
      expect(box.told, ['tailscale/off']);

      await _show(
        tester,
        FakeBox.rig()
          ..tailscale = (tailscaleSample('not_installed')
            ..['State'] = 'connecting'),
      );
      expect(find.textContaining('connects by itself'), findsNothing);
    },
  );

  testWidgets(
    'an Unlink that failed says why, and can be pressed again (#2552)',
    (tester) async {
      for (final code in ['server_unreachable', null]) {
        final box = FakeBox.rig()
          ..tailscale = (tailscaleSample('off_linked')
            ..addAll({
              'ErrorCode': code,
              'ErrorText': 'The key is still there.',
            }));
        await _show(tester, box);
        expect(
          find.textContaining(
            code == null ? 'The key is still there.' : 'can’t reach Tailscale',
          ),
          findsOneWidget,
        );
        expect(find.text('observer@example.com'), findsOneWidget);
        await _press(tester, 'remote-unlink');
        await _press(tester, 'remote-sure');
        expect(box.told, ['tailscale/unlink']);
      }
    },
  );

  testWidgets(
    'a Tailscale that does not answer warns too before it cuts this app off (#2552)',
    (tester) async {
      for (final key in ['remote-turn-off', 'remote-unlink']) {
        final box = FakeBox.rig()
          ..tailscale = (tailscaleSample('not_answering')
            ..['ViaTailscale'] = true);
        await _show(tester, box);
        await _press(tester, key);
        expect(
          find.textContaining('will lose the rig'),
          findsOneWidget,
          reason: key,
        );
        expect(box.told, isEmpty);
      }
    },
  );
}
