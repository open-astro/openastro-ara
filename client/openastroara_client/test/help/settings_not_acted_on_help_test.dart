import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/help/registry.dart';
import 'package:openastroara/l10n/help_pt_br.dart';
import 'package:openastroara/settings/registry.dart';
import 'package:openastroara/state/settings/settings_search.dart';

// #2466: what help and search say of a setting is what the rig does with it.

String _description(String id) =>
    settingsRegistry.singleWhere((s) => s.id == id).description;

void main() {
  test('search says that Ara does not act on a setting it only stores', () {
    for (final id in [
      'diagnostics.mode',
      'safety.policies.skip_target_if_recovery_fails',
      'session.notifications.on_sequence_complete',
      'session.notifications.on_autofocus_failed',
      'session.notifications.on_plate_solve_failed',
      'img.autofocus.method',
      'img.autofocus.run_after_filter_change',
      'img.autofocus.abort_sequence_on_af_failure',
      'session.filenames.date_separator',
    ]) {
      expect(_description(id), contains('Ara does not act on'), reason: id);
    }
  });

  test('help says that Ara does not act on a setting it only stores', () {
    for (final key in [
      'diagnostics.mode',
      'session.notifications.on_plate_solve_failed',
      'img.autofocus.method',
      'session.filenames.date_separator',
    ]) {
      expect(helpRegistry[key]!.body, contains('Ara does not act on'), reason: key);
      expect(
        helpPtBr[key]!.body,
        contains('O Ara ainda não faz nada com'),
        reason: key,
      );
    }
  });

  test('the Pushover app token comes from an application, not from the user key', () {
    const id = 'session.notifications.pushover_token';
    final body = helpRegistry[id]!.body;
    expect(body, contains('create an application'));
    expect(body, isNot(contains('copy the User Key')));
    expect(helpPtBr[id]!.body, contains('crie um aplicativo'));
    expect(_description(id), contains('application'));
    expect(_description(id), isNot(contains('user key for')));
  });

  test('no help or search text ties the guider retry time to plate solving', () {
    for (final key in [
      'safety.policies.guider_retry_timeout',
      'session.notifications.on_plate_solve_failed',
      'eq.guider.settle_timeout_sec',
    ]) {
      final help = helpRegistry[key]!;
      expect(help.body, isNot(contains('plate-solve-failed')), reason: key);
      expect(help.body, isNot(contains('guider-retry-timeout')), reason: key);
    }
    expect(
      _description('safety.policies.guider_retry_timeout'),
      isNot(contains('plate-solve')),
    );
    expect(
      _description('session.notifications.on_plate_solve_failed'),
      isNot(contains('guider')),
    );
  });

  test('help ties the guider retry time to a lost connection, not to a lost star', () {
    final help = helpRegistry['safety.policies.on_guider_lost']!;
    expect(help.body, contains('goes on when the guider has the star again'));
    expect(help.body, isNot(contains('retry until')));
    expect(
      help.relatedSettings,
      isNot(contains('safety.policies.skip_target_if_recovery_fails')),
    );
  });

  test('help and search put a lost guider under Critical diagnostic, not Safety event', () {
    const safety = 'session.notifications.on_safety_event';
    const critical = 'session.notifications.on_critical_diagnostic';
    for (final text in [helpRegistry[safety]!.body, _description(safety)]) {
      expect(text.toLowerCase(), contains('unsafe'));
      expect(text.toLowerCase(), isNot(contains('altitude')));
      expect(text.toLowerCase(), isNot(contains('guider')));
    }
    for (final text in [helpRegistry[critical]!.body, _description(critical)]) {
      expect(text.toLowerCase(), contains('guider'));
      expect(text.toLowerCase(), isNot(contains('mount drift')));
      expect(text, isNot(contains('tracking deviation')));
    }
  });

  test('help lists an End Night under Safety event only when it goes wrong', () {
    final body = helpRegistry['session.notifications.on_safety_event']!.body;
    expect(body, contains('an End Night that has problems or stops early'));
    expect(body, isNot(contains('the end of the night')));
  });

  test('search says which problems of a plan Sequence paused sends', () {
    final text = _description('session.notifications.on_sequence_paused');
    expect(text, contains('a step fails'));
    expect(text, contains('A pause of your own sends nothing'));
    expect(text, contains('a pause for weather comes under Safety event'));
    expect(text, isNot(contains('user request')));
  });

  test('help and search put a plan that waits for you under Safety event', () {
    const bed = 'Put the rig to bed if nobody responds';
    const safety = 'session.notifications.on_safety_event';
    const paused = 'session.notifications.on_sequence_paused';
    for (final text in [
      helpRegistry[safety]!.body,
      helpRegistry[paused]!.body,
      _description(safety),
      _description(paused),
    ]) {
      expect(text, contains('waits for you'));
      expect(text, contains(bed));
    }
    for (final key in [safety, paused]) {
      expect(helpPtBr[key]!.body, contains('espera por você'), reason: key);
      expect(helpPtBr[key]!.body, contains(bed), reason: key);
    }
    expect(_description(paused), contains('Safety event'));
  });

  test('search ties the low disk alert to your own limit', () {
    final text = _description('session.notifications.on_disk_space_low');
    expect(text, contains('your limit'));
    expect(text, isNot(contains('below ~10 GB')));
  });

  test('help and search say that every device connects by itself by default', () {
    const key = 'eq.auto_connect_on_boot';
    expect(helpRegistry[key]!.body, contains('On by default for every device'));
    expect(helpRegistry[key]!.body, isNot(contains('Manual-connect')));
    expect(helpPtBr[key]!.body, contains('Ligado por padrão em todos'));
    for (final s in settingsRegistry.where((s) => s.id.endsWith('.auto_connect'))) {
      expect(s.description.toLowerCase(), isNot(contains('defaults off')), reason: s.id);
      expect(s.description, isNot(contains('tracking comes on')), reason: s.id);
    }
  });

  test('help and search name the dome turn that can follow a connect', () {
    const key = 'eq.auto_connect_on_boot';
    expect(helpRegistry[key]!.body, contains('can then turn the dome'));
    expect(helpPtBr[key]!.body, contains('pode girar a cúpula em seguida'));
    expect(_description('eq.dome.auto_connect'), contains('can then turn the dome'));
    expect(_description('eq.mount.auto_connect'), contains('your site and the time'));
  });

  test('help and search say that autofocus does not switch to the AF filter', () {
    final help = helpRegistry['img.autofocus.filter']!.body;
    expect(help, contains('focus offsets'));
    expect(help, contains('does not switch to it'));
    expect(helpPtBr['img.autofocus.filter']!.body, contains('não troca para ele'));
    expect(_description('img.autofocus.af_filter'), contains('does not switch to it'));
  });

  test('search ties Keep focus sharp to the triggers that a plan has', () {
    for (final id in ['img.autofocus.during_plans', 'img.autofocus.keep_focus_sharp']) {
      expect(_description(id), contains('three refocus triggers'), reason: id);
      expect(_description(id), isNot(contains('filter change')), reason: id);
    }
  });

  test('search finds When something breaks by critical, pause and abort', () {
    final index = buildSearchIndex();
    for (final query in ['critical', 'pause', 'abort']) {
      final page = searchSettings(index, query)
          .where((e) => e.panelId == 'safety.diagnostics' && e.settingId == null);
      expect(page.map((e) => e.label), ['When something breaks'], reason: query);
    }
  });
}
