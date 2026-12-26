import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/guider_equipment_choices.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/wizard/screens/screen_guiding.dart';
import 'package:openastroara/services/alpaca_device_names_api.dart';
import 'package:openastroara/services/guider_equipment_api.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/state/guider/guider_equipment_state.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/settings/optics_settings_state.dart';
import 'package:openastroara/state/settings/phd2_settings_state.dart';
import 'package:openastroara/state/wizard_state.dart';
import 'package:openastroara/widgets/guider/guider_setup_wizard.dart'
    show alpacaDeviceNamesApiProvider;
import '../../support/field_notes.dart';
import '../../support/real_fonts.dart';
import '../../support/settings_values.dart';

/// §76 S3 — records the pixel-size lookup and answers with a scripted value.
class _FakeGuiderEquipment implements GuiderEquipmentClient {
  _FakeGuiderEquipment({this.pixelSize});
  final double? pixelSize;
  String? lastHost;
  int? lastPort;
  int? lastDevice;

  @override
  Future<double?> getAlpacaCameraPixelSize(
      {String? host, int? port, int? device}) async {
    lastHost = host;
    lastPort = port;
    lastDevice = device;
    return pixelSize;
  }

  @override
  void noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A fresh guider: it offers an Alpaca camera and "None", and has none picked.
class _FreshGuiderEquipment extends _FakeGuiderEquipment {
  _FreshGuiderEquipment({super.pixelSize});
  @override
  Future<GuiderEquipmentChoicesResponse> getChoices() async =>
      const GuiderEquipmentChoicesResponse(
          connected: true,
          choices: GuiderEquipmentChoices(
              cameras: ['Alpaca Camera [localhost:6800/0]', 'None']));
  @override
  Future<List<String>> discoverAlpaca(
          {int? numQueries, int? timeoutSeconds}) async =>
      const [];
}

/// The base profile the wizard clones: [camera] is its guide camera.
class _BaseProfileApi extends ProfileApi {
  _BaseProfileApi(this.camera)
      : super(const AraServer(hostname: 'h', port: 5555));
  final String camera;
  @override
  Future<Phd2Settings> getPhd2Settings() async =>
      TestPhd2Settings(guiderCamera: camera);
  @override
  Future<OpticsSettings> getOptics() async => const TestOpticsSettings();
}

class _NoAlpacaNames extends AlpacaDeviceNamesClient {
  @override
  Future<Map<String, AlpacaDeviceInfo>> fetchDevices(
          String host, int port) async =>
      const {};
  @override
  void close() {}
}

Future<ProviderContainer> _pump(WidgetTester tester,
    {GuiderEquipmentClient? equipment,
    ProfileApi? profile,
    Locale locale = const Locale('en'),
    void Function(ProviderContainer)? seedDraft}) async {
  final container = ProviderContainer(overrides: [
    guiderEquipmentApiProvider.overrideWithValue(equipment),
    if (profile != null) profileApiProvider.overrideWithValue(profile),
    alpacaDeviceNamesApiProvider.overrideWithValue(_NoAlpacaNames()),
  ]);
  addTearDown(container.dispose);
  container.listen(wizardStepValidProvider, (_, _) {});
  seedDraft?.call(container);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: ScreenGuider()),
    ),
  ));
  await tester.pump();
  return container;
}

void main() {
  group('guideCameraPickNeeded', () {
    const cameras = ['Alpaca Camera [localhost:6800/0]', 'None'];
    test('a fresh profile on a reachable guider must pick a camera', () {
      expect(
          guideCameraPickNeeded(
              baseLoaded: true,
              baseCamera: null,
              draftCamera: null,
              cameraChoices: cameras),
          isTrue);
    });
    test('any pick, None included, clears the gate', () {
      for (final pick in ['Alpaca Camera [localhost:6800/0]', 'None']) {
        expect(
            guideCameraPickNeeded(
                baseLoaded: true,
                baseCamera: null,
                draftCamera: pick,
                cameraChoices: cameras),
            isFalse,
            reason: pick);
      }
    });
    test('a base profile camera is kept, so no pick is needed', () {
      expect(
          guideCameraPickNeeded(
              baseLoaded: true,
              baseCamera: 'Alpaca Camera [localhost:6800/0]',
              draftCamera: null,
              cameraChoices: cameras),
          isFalse);
    });
    test('offline never blocks: base unread or no choices', () {
      expect(
          guideCameraPickNeeded(
              baseLoaded: false,
              baseCamera: null,
              draftCamera: null,
              cameraChoices: cameras),
          isFalse);
      expect(
          guideCameraPickNeeded(
              baseLoaded: true,
              baseCamera: null,
              draftCamera: null,
              cameraChoices: null),
          isFalse);
    });
  });

  testWidgets('a fresh profile holds Next until a guide camera is picked',
      (tester) async {
    final container = await _pump(tester,
        equipment: _FreshGuiderEquipment(), profile: _BaseProfileApi(''));
    await tester.pumpAndSettle();
    expect(container.read(wizardStepValidProvider), isFalse);
    expect(find.textContaining('No guide camera picked'), findsOneWidget);

    tester
        .widget<DropdownMenu<String>>(find.byType(DropdownMenu<String>).first)
        .onSelected!('Alpaca Camera [localhost:6800/0]');
    await tester.pumpAndSettle();
    expect(container.read(wizardStepValidProvider), isTrue);
    expect(find.textContaining('No guide camera picked'), findsNothing);
  });

  testWidgets('a base profile with a guide camera keeps Next open',
      (tester) async {
    final container = await _pump(tester,
        equipment: _FreshGuiderEquipment(),
        profile: _BaseProfileApi('Alpaca Camera [localhost:6800/0]'));
    await tester.pumpAndSettle();
    expect(container.read(wizardStepValidProvider), isTrue);
    expect(find.textContaining('No guide camera picked'), findsNothing);
  });

  testWidgets('the exposure range defaults to the guider\'s own 1.0–6.0 s '
      'and darks-on-finish defaults ON', (tester) async {
    final container = await _pump(tester);
    final draft = container.read(wizardControllerProvider).draft;
    expect(draft.guider.darkMinExposureMs, 1000);
    expect(draft.guider.darkMaxExposureMs, 6000);
    expect(draft.guider.buildDarksOnFinish, isTrue);
    expect(find.text('Build guide darks now'), findsOneWidget);
    expect(container.read(wizardStepValidProvider), isTrue);
  });

  testWidgets('an inverted range blocks Next and shows the error hint; '
      'fixing it re-validates', (tester) async {
    final container = await _pump(tester);

    // Shortest 2.5 s > Longest 1.0 s. Drive the DropdownMenu selection
    // callbacks directly — the exposure items sit inside the menu overlay's
    // own scrollable, where a coordinate tap silently misses; the range-gate
    // logic is what's under test, not Material's menu scrolling. (Two int
    // dropdowns on screen: index 0 = Shortest, 1 = Longest — the Advanced
    // frame-count dropdown only exists once the disclosure is expanded.)
    final shortest = find.byType(DropdownMenu<int>).at(0);
    final longest = find.byType(DropdownMenu<int>).at(1);
    tester.widget<DropdownMenu<int>>(shortest).onSelected!(2500);
    tester.widget<DropdownMenu<int>>(longest).onSelected!(1000);
    await tester.pumpAndSettle();

    expect(container.read(wizardStepValidProvider), isFalse);
    expect(find.text('Shortest exposure must not exceed the longest.'),
        findsOneWidget);

    tester.widget<DropdownMenu<int>>(longest).onSelected!(4000);
    await tester.pumpAndSettle();
    expect(container.read(wizardStepValidProvider), isTrue);

    final g = container.read(wizardControllerProvider).draft.guider;
    expect(g.darkMinExposureMs, 2500);
    expect(g.darkMaxExposureMs, 4000);
  });

  testWidgets('remounting with an inverted range persisted in the draft '
      're-locks Next (Back → Next cannot bypass the gate)', (tester) async {
    final container = await _pump(tester, seedDraft: (c) {
      c.read(wizardControllerProvider).draft.guider
        ..darkMinExposureMs = 2500
        ..darkMaxExposureMs = 1000;
      // Simulate the controller's unconditional reset on navigation.
      c.read(wizardStepValidProvider.notifier).setValid(true);
    });
    await tester.pump();
    expect(container.read(wizardStepValidProvider), isFalse,
        reason: 'mount re-derives the gate from the persisted draft');
    expect(find.text('Shortest exposure must not exceed the longest.'),
        findsOneWidget);
    // Tear the tree down and elapse any straggler one-shot timers (the
    // screen's providers arm short-lived ones) so the binding's
    // pending-timer teardown assert stays quiet.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a chosen Alpaca guide camera fills the pixel size from the '
      'driver and shows it as a read fact', (tester) async {
    final fake = _FakeGuiderEquipment(pixelSize: 2.9);
    final container = await _pump(tester, equipment: fake, seedDraft: (c) {
      c.read(wizardControllerProvider).draft.guider.guiderCamera =
          'Alpaca Camera [10.0.0.9:11111/1]';
    });
    await tester.pumpAndSettle();

    expect(fake.lastHost, '10.0.0.9');
    expect(fake.lastPort, 11111);
    expect(fake.lastDevice, 1);
    final g = container.read(wizardControllerProvider).draft.guider;
    expect(g.guidePixelSizeUm, 2.9);
    expect(find.textContaining('read from the camera driver'), findsOneWidget);
  });

  testWidgets('a non-Alpaca camera choice leaves the manual pixel-size field '
      'in Advanced', (tester) async {
    final container = await _pump(tester, seedDraft: (c) {
      c.read(wizardControllerProvider).draft.guider.guiderCamera = 'QHY5-II';
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('read from the camera driver'), findsNothing);

    await tester.ensureVisible(find.text('Advanced'));
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    expect(find.text('Guide pixel size (µm)'), findsOneWidget);
    expect(container.read(wizardControllerProvider).draft.guider.guidePixelSizeUm,
        isNull);
  });

  group('Guide Camera must not be the Main Camera', () {
    void seed(ProviderContainer c, String mainEndpoint, {String? guide}) {
      final d = c.read(wizardControllerProvider).draft;
      d.equipment.cameraDeviceId = 'cam-1';
      d.deviceEndpoints['cam-1'] = [mainEndpoint];
      if (guide != null) d.guider.guiderCamera = guide;
    }

    testWidgets('the same device holds Next and says why', (tester) async {
      final container = await _pump(tester, seedDraft: (c) {
        seed(c, '127.0.0.1:32323/0',
            guide: 'Alpaca Camera [127.0.0.1:32323/0]');
      });
      await tester.pumpAndSettle();
      expect(container.read(wizardStepValidProvider), isFalse);
      expect(find.textContaining('separate Guide Camera'), findsOneWidget);
    });

    testWidgets('localhost and 127.0.0.1 are the same host', (tester) async {
      final container = await _pump(tester, seedDraft: (c) {
        seed(c, '127.0.0.1:32323/0',
            guide: 'Alpaca Camera [localhost:32323/0]');
      });
      await tester.pumpAndSettle();
      expect(container.read(wizardStepValidProvider), isFalse);
      expect(find.textContaining('separate Guide Camera'), findsOneWidget);
    });

    for (final guide in [
      'Alpaca Camera [127.0.0.1:6800/0]',
      'Alpaca Camera [10.0.0.9:32323/0]',
    ]) {
      testWidgets('the same device number elsewhere is allowed: $guide',
          (tester) async {
        final container = await _pump(tester, seedDraft: (c) {
          seed(c, '127.0.0.1:32323/0', guide: guide);
        });
        await tester.pumpAndSettle();
        expect(container.read(wizardStepValidProvider), isTrue);
        expect(find.textContaining('separate Guide Camera'), findsNothing);
      });
    }

    testWidgets('a base-profile Guide Camera that clashes with the new Main '
        'Camera holds Next without touching the picker', (tester) async {
      final container = await _pump(tester,
          equipment: _FreshGuiderEquipment(),
          profile: _BaseProfileApi('Alpaca Camera [127.0.0.1:32323/0]'),
          seedDraft: (c) => seed(c, '127.0.0.1:32323/0'));
      await tester.pumpAndSettle();
      expect(container.read(wizardStepValidProvider), isFalse);
      expect(find.textContaining('separate Guide Camera'), findsOneWidget);
    });
  });

  group('in Brazilian Portuguese (#1751)', () {
    setUpAll(loadRealFonts);
    const pt = Locale('pt', 'BR');

    // Every text of the page and every entry of its menus.
    Set<String> words(WidgetTester tester) => {
      for (final s in [
        for (final t in tester.widgetList<Text>(find.byType(Text))) ?t.data,
        for (final m in tester.widgetList<DropdownMenu>(
          find.byWidgetPredicate((w) => w is DropdownMenu),
        ))
          for (final e in m.dropdownMenuEntries) e.label,
      ])
        if (s.contains(RegExp('[A-Za-z]'))) s,
    };
    // A guider with a camera to pick, none picked yet, and Advanced open.
    Future<void> show(WidgetTester tester, Locale locale) async {
      await _pump(
        tester,
        equipment: _FreshGuiderEquipment(pixelSize: 2.9),
        profile: _BaseProfileApi(''),
        locale: locale,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(ExpansionTile));
      await tester.tap(find.byType(ExpansionTile));
      await tester.pumpAndSettle();
    }

    testWidgets('the guiding page is in Brazilian Portuguese', (tester) async {
      await show(tester, const Locale('en'));
      final english = words(tester);
      await tester.pumpWidget(const SizedBox());
      await show(tester, pt);
      for (final text in [
        'Três decisões: como você guia, sua faixa de exposição e se quer capturar a biblioteca de darks agora (o telescópio já está tampado — clima perfeito para darks). O resto já tem valores padrão em Avançado.',
        'host:porta do OpenAstro Guider', 'Testar conexão', //
        'Câmera de guiagem', 'Escolha uma câmera de guiagem',
        'Nenhuma câmera de guiagem escolhida. Um guiador novo não tem câmera própria; por isso, a guiagem, o foco da câmera de guiagem e o alinhamento polar falham até você escolher uma. Escolha "Nenhuma" ("None") se este setup não tem câmera de guiagem.',
        'Nenhuma', '(manter o atual do guiador)', //
        'Montagem (recebe os pulsos)', 'Montagem auxiliar (opcional)',
        'Rotador (opcional)', 'Atualizar opções', //
        'Tipo de guiagem', 'Luneta de guiagem', 'Guia fora do eixo (OAG)',
        'Focal da luneta guia (mm)',
        'Faixa de exposição da guiagem', 'Mais curta', 'Mais longa', //
        '0,05 s', '15,0 s',
        'Uma escolha, dois usos: a biblioteca de darks cobre exatamente esta faixa e a guiagem fica dentro dela — as duas nunca divergem. Montagens rápidas (classe iOptron) costumam guiar melhor com exposições curtas (0,5–2 s); montagens mais lentas podem pedir 2–4 s.',
        'Avançado', 'Pixel da guiagem (µm)',
        'Normalmente lido do driver da câmera — só é necessário para uma câmera de guiagem sem Alpaca.',
        'Dithering (pixels da câmera principal)',
        'Tolerância de estabilização (arcsec)', 'Tempo de estabilização (s)',
      ]) {
        expect(words(tester), contains(text));
      }
      // Nothing else is left in English: what both pages hold is a name or an
      // address.
      expect(words(tester).intersection(english), {
        'OpenAstro Guider',
        'Alpaca Camera [localhost:6800/0]',
        'localhost:4400',
      });
    });

    testWidgets('a range the wrong way round is said in Brazilian Portuguese', (tester) async {
      await _pump(tester, locale: pt, seedDraft: (c) {
        c.read(wizardControllerProvider).draft.guider
          ..darkMinExposureMs = 2500
          ..darkMaxExposureMs = 1000;
      });
      await tester.pumpAndSettle();
      expect(find.text('A exposição mais curta não pode passar da mais longa.'), findsOneWidget);
    });

    testWidgets('the kept camera and its pixel size read in Brazilian Portuguese', (tester) async {
      final fake = _FreshGuiderEquipment(pixelSize: 2.9);
      await _pump(tester,
          equipment: fake, profile: _BaseProfileApi('QHY5-II'), locale: pt);
      await tester.pumpAndSettle();
      expect(words(tester), contains('(manter QHY5-II)'));
      tester
          .widget<DropdownMenu<String>>(find.byType(DropdownMenu<String>).first)
          .onSelected!('Alpaca Camera [localhost:6800/0]');
      await tester.pumpAndSettle();
      expect(find.text('Tamanho do pixel: 2,9 µm — lido do driver da câmera.'), findsOneWidget);
    });

    testWidgets('a profile that has no guide camera on purpose keeps "Nenhuma"', (tester) async {
      await _pump(tester,
          equipment: _FreshGuiderEquipment(),
          profile: _BaseProfileApi('None'),
          locale: pt);
      await tester.pumpAndSettle();
      expect(words(tester), contains('(manter Nenhuma)'));
    });

    testWidgets('an off-axis guider gets its focal length in Brazilian Portuguese', (tester) async {
      final container = await _pump(tester, locale: pt, seedDraft: (c) {
        c.read(wizardControllerProvider).draft.guider.setupType = 'oag';
      });
      await tester.pumpAndSettle();
      expect(find.text('Distância focal da guiagem: vem da óptica principal — corrija antes a distância focal do telescópio na tela Seu equipamento.'), findsOneWidget);
      container.read(wizardControllerProvider).draft.telescope.focalLengthMm = 530;
      tester.element(find.byType(ScreenGuider)).markNeedsBuild();
      await tester.pumpAndSettle();
      expect(find.text('Distância focal da guiagem: 530 mm (vem da óptica principal).'), findsOneWidget);
    });

    void screen(WidgetTester tester, Size size) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<void> pickCamera(WidgetTester tester) async {
      tester
          .widget<DropdownMenu<String>>(find.byType(DropdownMenu<String>).first)
          .onSelected!('Alpaca Camera [localhost:6800/0]');
      await tester.pumpAndSettle();
    }

    // No label, note or button is cut with "…"; the closed menus do not count.
    void expectNothingCut(WidgetTester tester) {
      final menus = find
          .descendant(of: find.byType(MenuItemButton), matching: find.byType(RichText))
          .evaluate();
      for (final e in find.byType(RichText).evaluate().toSet().difference(menus.toSet())) {
        final text = e.renderObject! as RenderParagraph;
        expect(text.didExceedMaxLines, isFalse, reason: text.text.toPlainText());
      }
    }

    for (final size in const [Size(360, 740), Size(390, 844)]) {
      testWidgets('the guiding page fits a ${size.width.round()} px phone in Brazilian Portuguese', (tester) async {
        screen(tester, size);
        await show(tester, pt);
        // With the line that says the pixel size.
        await pickCamera(tester);
        expect(find.textContaining('Tamanho do pixel: 2,9'), findsOneWidget);
        expect(tester.takeException(), isNull);
        expectNothingCut(tester);
      });
    }

    testWidgets('large letters cut no note of the guiding page in Brazilian Portuguese', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      screen(tester, const Size(360, 740));
      await show(tester, pt);
      expect(fieldNotes(tester), isNotEmpty);
      expect(cutNotes(tester), isEmpty);
    });

    testWidgets('large letters break no word of the guide pixel size in Brazilian Portuguese', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      screen(tester, const Size(360, 740));
      await show(tester, pt);
      await pickCamera(tester);
      final line = tester.renderObject<RenderParagraph>(
          find.text('Tamanho do pixel: 2,9 µm — lido do driver da câmera.'));
      final longestWord = line.getMinIntrinsicWidth(double.infinity);
      expect(line.constraints.maxWidth, greaterThanOrEqualTo(longestWord));
    });

    testWidgets('large letters cut no label of the guiding page on a phone on its side in Brazilian Portuguese', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      screen(tester, const Size(844, 390));
      await show(tester, pt);
      expectNothingCut(tester);
    });
  });
}
