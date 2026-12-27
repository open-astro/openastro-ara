import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/main.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/util/friendly_error.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  // #1898: Settings › Devices has no "Guider" row; the guider connects on Camera (Guide).
  test('every no-guider hint names the Camera (Guide) row in Settings › Devices, in both languages (#1898)', () {
    for (final l in [en, lookupAppLocalizations(const Locale('pt', 'BR'))]) {
      final row = l.shellSectionGuider;
      final where = '${l.shellSettings} › ${l.shellSectionDevices}';
      for (final hint in [l.guideConnectFirst, l.calibrationGuideNoGuider, l.rigSetupCalibrationConnect]) {
        expect(hint, allOf(contains(row), contains(where)), reason: l.localeName);
      }
    }
  });

  test('a number has the decimal sign of the language', () {
    final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
    expect([en.decimal(1.425, 2), en.decimal(-0.4, 1), en.decimal(12, 0), en.decimalSign('1.5K')], ['1.43', '-0.4', '12', '1.5K']);
    expect([pt.decimal(1.425, 2), pt.decimal(-0.4, 1), pt.decimal(12, 0), pt.decimalSign('1.5K')], ['1,43', '-0,4', '12', '1,5K']);
  });

  test('one hidden message is one message to a screen reader', () {
    expect(en.pillsMoreSemantics(1), '1 more message');
    expect(en.pillsMoreSemantics(3), '3 more messages');
  });

  test(
    'Brazilian Portuguese has every English message, and the iPad set to pt-BR gets it',
    () {
      Set<String> keys(String f) => (jsonDecode(
        File('lib/l10n/$f').readAsStringSync(),
      ) as Map<String, dynamic>).keys.where((k) => !k.startsWith('@')).toSet();
      expect(keys('app_pt_BR.arb'), keys('app_en.arb'));
      expect(keys('app_pt.arb'), isEmpty,
          reason: 'only the base gen-l10n needs: pt alone is Portugal too');
      final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
      expect(pt.localeName, 'pt_BR');
      expect(pt.pillsMoreSemantics(1), isNot(en.pillsMoreSemantics(1)));
    },
  );

  test('pt-BR has one word for the rig: setup', () {
    Map<String, dynamic> arb(String f) =>
        jsonDecode(File('lib/l10n/$f').readAsStringSync()) as Map<String, dynamic>;
    final br = arb('app_pt_BR.arb');
    final other = [
      for (final e in arb('app_en.arb').entries)
        if (!e.key.startsWith('@') &&
            RegExp(r'\brigs?\b', caseSensitive: false).hasMatch(e.value as String) &&
            (br[e.key] as String).contains('equipamento'))
          e.key,
    ];
    expect(other, isEmpty);
  });

  test('pt-BR has one word each for the rotator, the guider, the guide camera and the guide scope', () {
    Map<String, dynamic> arb(String f) =>
        jsonDecode(File('lib/l10n/$f').readAsStringSync()) as Map<String, dynamic>;
    final br = arb('app_pt_BR.arb');
    // The programs' own names stay, and `guider{` is a case of a select.
    final names = RegExp(r'(OpenAstro|Ara) Guider|\bguider\{');
    // On the Guide camera tab; with the camera's name it is cut on a small phone with large text.
    const short = {'calibrationTapShutterGuideDefects'};
    final other = [
      for (final MapEntry(:key, :value) in arb('app_en.arb').entries)
        if (!key.startsWith('@') && !short.contains(key))
          for (final (english, portuguese) in [
            (r'\brotators?\b', 'rotador'),
            (r'\bguiders?\b', 'guia'),
            (r'\bguide[ -]camera\b', 'câmera de guiagem'),
            (r'\bguide[ -]scope\b', 'luneta guia'),
          ])
            if (RegExp(english, caseSensitive: false).hasMatch((value as String).replaceAll(names, '')) &&
                !RegExp('(^|\\W)$portuguese(\\W|\$)', caseSensitive: false).hasMatch(br[key] as String))
              '$key: ${br[key]}',
    ];
    expect(other, isEmpty);
    expect(
      [
        for (final MapEntry(:key, :value) in br.entries)
          if (RegExp(r'rotacionador|guiador|câmera (de )?guia(?!gem)|luneta de guiagem', caseSensitive: false).hasMatch('$value')) key,
      ],
      isEmpty,
    );
  });

  test('a pt-BR hint to a page of Settings names Settings as the tab of Standard does (#1751)', () {
    Map<String, dynamic> arb(String f) =>
        jsonDecode(File('lib/l10n/$f').readAsStringSync()) as Map<String, dynamic>;
    final br = arb('app_pt_BR.arb');
    // The settings of the phone or the computer itself.
    const own = {'gpsFillAllowMac', 'gpsFillAllowApple', 'gpsFillAllowWindows', 'gpsFillAllowAndroid'};
    final hints = {
      for (final MapEntry(:key, :value) in arb('app_en.arb').entries)
        if (!key.startsWith('@') && !own.contains(key) && (value as String).contains('Settings → ')) key: br[key] as String,
    };
    expect(hints, isNotEmpty);
    expect({...hints}..removeWhere((_, text) => text.contains('${br['appShellTabSettings']} → ')), isEmpty);
  });

  // Portuguese counts 0 as one: without a text of its own, 0 reads "1 quadro".
  test('every pt-BR count that can be 0 says 0', () {
    // Counts that never reach their text at 0.
    const neverZero = {
      'pillsMoreSemantics.count', 'deviceSwitchPorts.count', 'deviceDitherEveryFrames.count',
      'searchMatches.count', 'planMoreInQueue.count', 'subNoteDefaultFilter.count',
      'estopRunsAborted.count', 'focusToolOffsetsToMeasure.count', 'focusNudgeSteps.count',
      'albumShelfTitle.count', 'albumNightsTotal.nights', 'albumNewCards.count', 'albumTiersUp.count',
      'storageDiskContentsFrames.count', 'storageDiskContentsFramesUndated.count',
      'storageDiskContentsNotCopied.count', 'collimationDetail.hour', 'collimationSemantics.hour',
      'calibrationShootMissingFlats.count', 'calibrationAgeWeeks.count', 'calibrationAgeMonths.count',
      'calibrationDarkGroupCount.count', 'calibrationFlatsCount.count', 'libraryDeleteAllTitle.count',
      'libraryDeleteAllConfirm.count', 'rigSetupAlsoInChecklist.count', 'wizardReviewSlotSwitches.count',
      'wizardEquipmentSwitches.count', 'noticesUnread.count',
      'noticesHoursAgo.count', 'noticesDaysAgo.count', 'diagnosticsCritical.count',
      'diagnosticsWarning.count', 'diagnosticsInfo.count', 'diagnosticsOpen.count',
      'diagnosticsEvents.count', 'faultsCritical.count', 'faultsAdvisory.count',
      'preSleepUnforecast.count', 'wizardDiscoveryGear.count', 'nightPlanAdd.count', 'stepDitherEvery.n', 'planQueueTargets.count',
    };
    final arb = jsonDecode(File('lib/l10n/app_pt_BR.arb').readAsStringSync()) as Map<String, dynamic>;
    final without = {
      for (final MapEntry(:key, :value) in arb.entries)
        if (!key.startsWith('@'))
          for (final m in RegExp(r'\{\s*(\w+)\s*,\s*plural\s*,\s*(=0\s*\{)?').allMatches(value as String))
            if (m[2] == null) '$key.${m[1]}',
    };
    expect(without, neverZero, reason: 'Begin each new plural with =0{...}, or list it when 0 never reaches it.');

    final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
    expect([
      pt.liveCleanFrames(0), pt.planFrameCount(0), pt.guideStatsFrames(0), pt.simpleLiveStackLights(0),
      pt.guideAssistantApply(0), pt.shellGearConnected(0), pt.bestShowTargets(0),
      pt.polarAlignerConvergedPlain(0).split('.').first,
    ], [
      '0 quadros', '0 quadros', '0 quadros', 'Live Stack · 0 quadros',
      'Aplicar 0 sugestões', '0 conectados', 'Mostrar 0 alvos',
      'Dentro da sua tolerância sem nenhum movimento',
    ]);
  });

  test('Portuguese from Portugal reads English: only pt-BR is translated', () {
    final ptPt = lookupAppLocalizations(const Locale('pt', 'PT'));
    expect(ptPt.pillsMoreSemantics(1), en.pillsMoreSemantics(1));
  });

  testWidgets('a device set to Portuguese from Portugal reads English, dates and figures included', (tester) async {
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    for (final (device, app, date) in [
      (const [Locale('pt', 'PT')], 'en', 'December 26'),
      (const [Locale('pt')], 'en', 'December 26'),
      (const [Locale('pt', 'PT'), Locale('pt', 'BR')], 'pt_BR', '26 de dezembro'),
      (const [Locale('fr'), Locale('pt', 'BR')], 'pt_BR', '26 de dezembro'),
      (const [Locale('en', 'US')], 'en', 'December 26'),
    ]) {
      tester.platformDispatcher
        ..localeTestValue = device.first
        ..localesTestValue = device;
      late BuildContext at;
      await tester.pumpWidget(ProviderScope(
        key: ValueKey(device),
        child: OpenAstroAraApp(home: Builder(builder: (context) {
          at = context;
          return const SizedBox();
        })),
      ));
      await tester.pump();
      for (final l in [at.l10n, l10nFor(null)]) {
        expect(l.localeName, app, reason: '$device');
        expect(DateFormat.MMMMd(l.localeName).format(DateTime(2026, 12, 26)), date, reason: '$device');
        expect(l.decimal(1.5, 1), app == 'en' ? '1.5' : '1,5', reason: '$device');
      }
      expect(Localizations.localeOf(at).toString(), app, reason: '$device');
      expect(MaterialLocalizations.of(at).cancelButtonLabel, app == 'en' ? 'Cancel' : 'Cancelar', reason: '$device');
    }
  });

  test('shared wording reads in Portuguese, the action included', () {
    final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
    expect(
      friendlyError(
        pt,
        const FormatException('x'),
        action: pt.filterDropdownActionChange,
      ),
      startsWith('Não foi possível trocar o filtro — '),
    );
    expect(friendlyError(pt, Exception()), 'Não foi possível fazer isso.');
    expect(guiderRuntimeText(pt, GuiderRuntimeState.stopped), 'Sem guiagem');
  });

  test('the English is US English: the project is maintained in the US', () {
    final words = RegExp(
        r'\b(centre\w*|centred|centring|cancell\w*|colour\w*|metres?|grey|favour\w*|behaviour\w*|licence|catalogue\w*)\b',
        caseSensitive: false);
    final en = jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync()) as Map<String, dynamic>;
    final british = {
      for (final e in en.entries)
        if (!e.key.startsWith('@') && e.value is String && words.hasMatch(e.value as String)) e.key: e.value,
    };
    expect(british, isEmpty);
  });

  test('the question before a device is removed names the button that adds one', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l = lookupAppLocalizations(locale);
      expect(l.gearRemoveAsk('EAF'), contains(l.shellAddDevice));
    }
  });
}
