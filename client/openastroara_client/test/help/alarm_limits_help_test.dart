// The texts about the alarm promise only what the app does (#2467): it sets the
// volume of its own player, never that of the device, and it rings only while it
// is open.
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/help/help_words.dart';
import 'package:openastroara/help/registry.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/settings/registry.dart';

final _en = lookupAppLocalizations(const Locale('en'));
final _pt = lookupAppLocalizations(const Locale('pt', 'BR'));

String _help(String key, AppLocalizations l10n) =>
    helpRegistry[key]!.inLanguage(l10n).body;

void main() {
  test('no text says that the alarm sets the volume of the device', () {
    final alarm = RegExp('alarm|siren|sirene', caseSensitive: false);
    final promise = RegExp(
      r'(full|max|maximum|100 ?%) volume|volume (is |at |to )*(forced|full|max|100 ?%)|volume (no |ao )?máximo',
      caseSensitive: false,
    );
    for (final words in const [
      'at full volume',
      '100% volume',
      'volume at maximum',
      'Volume is forced to maximum',
      'Volume forced to max',
      'volume no máximo',
      'no volume máximo',
    ]) {
      expect(promise.hasMatch(words), isTrue, reason: words);
    }
    final texts = [
      for (final key in helpRegistry.keys)
        for (final l10n in [_en, _pt]) _help(key, l10n),
      for (final s in settingsRegistry) s.description,
      // One text a line in these, and one a paragraph in the guides.
      for (final path in const ['lib/l10n/app_en.arb', 'lib/l10n/app_pt_BR.arb'])
        ...File(path).readAsLinesSync(),
      for (final path in const [
        '../../docs/USER_GUIDE.md',
        '../../design/PORT_PLAYBOOK.md',
      ])
        ...File(path)
            .readAsStringSync()
            .split(RegExp(r'\n(?=\s*(?:\n|- |\* ))'))
            .map((text) => text.replaceAll(RegExp(r'\s+'), ' ')),
    ];
    expect([
      for (final text in texts)
        if (alarm.hasMatch(text) && promise.hasMatch(text)) text,
    ], isEmpty);
  });

  test('the alarm help says whose volume it is and that the app must stay open', () {
    for (final key in const [
      'session.notifications.alarm_tone',
      'session.notifications.alarm_delay',
    ]) {
      expect(_help(key, _en), contains('at the volume of this device'), reason: key);
      expect(_help(key, _en), contains('turn it up before you sleep'), reason: key);
      expect(_help(key, _en), contains('keep the app open'), reason: key);
      expect(_help(key, _pt), contains('no volume deste aparelho'), reason: key);
      expect(_help(key, _pt), contains('aumente-o antes de dormir'), reason: key);
      expect(_help(key, _pt), contains('deixe o app aberto'), reason: key);
    }
  });

  test('where the app names the device that rings, it says what that device needs', () {
    for (final text in [
      _help('session.notifications.alarm_tone', _en),
      _help('setup.presleep', _en),
      _en.preSleepAlarmOn('phone'),
    ]) {
      expect(text, contains('app open'));
      expect(text, contains('volume'));
      expect(text, matches('phone or tablet.*screen on'));
      expect(text, matches('computer.*awake'));
    }
    for (final text in [
      _help('session.notifications.alarm_tone', _pt),
      _help('setup.presleep', _pt),
      _pt.preSleepAlarmOn('celular'),
    ]) {
      expect(text, contains('app aberto'));
      expect(text, contains('volume'));
      expect(text, matches('celular ou tablet.*tela ligada'));
      expect(text, matches('computador.*suspender'));
    }
  });

  test('the help of the bedtime check names both answers and what is not good', () {
    for (final (l10n, warning) in [(_en, 'a warning'), (_pt, 'um aviso')]) {
      final help = _help('setup.presleep', l10n);
      expect(help, contains('"${l10n.preSleepBed}"'));
      expect(help, contains('"${l10n.preSleepBedAnyway}"'));
      expect(help, contains(warning));
    }
  });

  test('a silent alarm says how to turn its sound on, in the words of the look', () {
    for (final (l10n, standard, simple) in [
      (_en, 'Settings → ', 'All settings › Notifications.'),
      (_pt, 'Configurações → ', 'Todos os ajustes › Notifications.'),
    ]) {
      expect(l10n.preSleepAlarmOff('phone'), contains(standard));
      expect(l10n.preSleepAlarmOffSimple('phone'), endsWith(simple));
      expect(l10n.bedtimeAlarmOff, endsWith(simple));
    }
  });

  test('no setting says that the alarm tone follows how serious a message is', () {
    String about(String id) =>
        settingsRegistry.singleWhere((s) => s.id == id).description;
    expect(
      about('session.notifications.sound_alert'),
      isNot(contains('critical')),
    );
    expect(
      about('safety.policies.unattended_escalation'),
      contains('A critical message does not start the alarm tone'),
    );
  });
}
