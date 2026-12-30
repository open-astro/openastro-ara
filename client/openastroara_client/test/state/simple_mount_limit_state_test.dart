import 'dart:async';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

WsEvent _limit({bool stopped = true, int paused = 1, bool? planWaits, bool? sideUnknown}) => WsEvent(
  type: 'telescope.limit_reached',
  ts: DateTime.utc(2026, 11, 20, 11),
  seq: 1,
  payload: {
    'limit': 'stop_before_meridian',
    'minutes': 10,
    'tracking_stopped': stopped,
    'runs_paused': paused,
    'detail': 'Tracking stopped 10 min before the meridian (meridian flip off). Plan paused. Ara didn\'t move the mount.',
    'plan_waits': ?planWaits,
    'side_unknown': ?sideUnknown,
  },
);

/// #2044 — the daemon's meridian stop as Simple Mode shows it: an error pill,
/// and the reason under a paused run.
void main() {
  late StreamController<WsEvent> ws;
  late ProviderContainer c;
  setUp(() {
    ws = StreamController<WsEvent>();
    c = ProviderContainer(overrides: [wsEventsProvider.overrideWith((ref) => ws.stream)]);
    c.listen(simpleMountLimitProvider, (_, _) {});
  });
  tearDown(() {
    c.dispose();
    ws.close();
  });

  test('a meridian stop that paused the plan is an error pill and the run reason', () async {
    ws.add(_limit());
    await Future<void>.delayed(Duration.zero);
    const text = "Tracking stopped 10 min before the meridian. Plan paused. Ara didn't move the mount.";
    final pill = c.read(simpleMessagesProvider).single;
    expect((pill.kind, pill.title, pill.origin), (SimpleMessageKind.error, text, SimpleStatusOrigin.mount));
    expect(c.read(simpleMountLimitProvider), text);
  });

  test('with no plan running only the pill shows; a mount that kept tracking says to stop it', () async {
    ws.add(_limit(stopped: false, paused: 0));
    await Future<void>.delayed(Duration.zero);
    expect(
      c.read(simpleMessagesProvider).single.title,
      "The mount didn't stop tracking 10 min before the meridian. Stop it by hand. Ara didn't move the mount.",
    );
    expect(c.read(simpleMountLimitProvider), isNull);
  });

  test('a meridian stop while the plan waits for the person says to press Resume, in both languages', () async {
    const en =
        "Tracking stopped before the meridian. The plan still waits for you. Press Resume to go on: Ara turns tracking on again, and a meridian flip that is due comes before the next frame. Ara didn't move the mount.";
    const pt =
        'Rastreamento parado antes do meridiano. O plano ainda espera por você. Toque em Retomar para continuar: o Ara liga o rastreamento de novo e, se for hora da virada de meridiano, ela vem antes do próximo quadro. O Ara não moveu a montagem.';
    for (final (locale, text) in [(const Locale('en'), en), (const Locale('pt', 'BR'), pt)]) {
      c.read(appLocaleProvider.notifier).set(locale);
      ws.add(_limit(paused: 0, planWaits: true));
      await Future<void>.delayed(Duration.zero);
      expect(c.read(simpleMessagesProvider).map((m) => m.title), contains(text));
      expect(c.read(simpleMountLimitProvider), text);
    }
  });

  test('a mount whose side nobody knows: the pill and the run reason say to check it and press Resume, in both languages', () async {
    const en =
        "The target is past the meridian, and Ara can't tell if the mount made its flip. The plan is paused and tracking is stopped. Check that the mount can move freely, then press Resume: Ara turns tracking on again and flips the mount before the next frame. Ara didn't move the mount.";
    const pt =
        'O alvo já passou do meridiano, e o Ara não sabe se a montagem fez a virada. O plano está pausado e o rastreamento está parado. Confira se a montagem pode se mover livremente e toque em Retomar: o Ara liga o rastreamento de novo e vira a montagem antes do próximo quadro. O Ara não moveu a montagem.';
    for (final (locale, text) in [(const Locale('en'), en), (const Locale('pt', 'BR'), pt)]) {
      c.read(appLocaleProvider.notifier).set(locale);
      ws.add(_limit(paused: 0, planWaits: true, sideUnknown: true));
      await Future<void>.delayed(Duration.zero);
      expect(c.read(simpleMessagesProvider).map((m) => m.title), contains(text));
      expect(c.read(simpleMountLimitProvider), text);
    }
    ws.add(_limit(stopped: false, paused: 0, planWaits: true, sideUnknown: true));
    await Future<void>.delayed(Duration.zero);
    expect(c.read(simpleMountLimitProvider), contains('mas a montagem não parou de rastrear. Pare-a manualmente.'));
  });

  test('a mount that tracks on while the plan waits says to stop it by hand', () async {
    ws.add(_limit(stopped: false, paused: 0, planWaits: true));
    await Future<void>.delayed(Duration.zero);
    expect(
      c.read(simpleMountLimitProvider),
      "The mount didn't stop tracking before the meridian while the plan waits for you. Stop it by hand. Ara didn't move the mount.",
    );
  });
}
