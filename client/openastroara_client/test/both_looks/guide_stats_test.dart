import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/guider/guide_logs_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import '../support/guide_log_text.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// #1874 — Guide Stats, opened from the enlarged guiding graph of each look, and
/// from its Stats page whether the guider guides or not.

const _logs = '/api/v1/equipment/guider/logs';
const _sideways = Size(844, 390);

final _now = DateTime.now();

/// The rig guides since half an hour ago, in a log with a session of the hour
/// before; the older log is of two nights ago.
final _began = _now.subtract(const Duration(minutes: 30));
final _first = _now.subtract(const Duration(minutes: 90));
final _tonight = guideLogName(_now.subtract(const Duration(minutes: 95)));
final _old = _now.subtract(const Duration(days: 2));
final _oldName = guideLogName(_old);

Map<String, Object?> _list({int size = 1000}) => {
  'name': _tonight,
  'size_bytes': size,
  'modified_utc': _now.toUtc().toIso8601String(),
};

FakeRig _rig([Map<String, Object?> changes = const {}]) => FakeRig({
  _logs: [
    _list(),
    {
      'name': _oldName,
      'size_bytes': 1000,
      'modified_utc': _old
          .add(const Duration(minutes: 20))
          .toUtc()
          .toIso8601String(),
    },
  ],
  '$_logs/$_tonight': utf8.encode(
    guideLogHead +
        guideLogSession(_first, minutes: 40, ra: 0.5) +
        guideLogSession(_began, minutes: 30, ended: false),
  ),
  '$_logs/$_oldName': utf8.encode(
    guideLogHead + guideLogSession(_old, ra: 0.1, dec: 0.4, scale: null),
  ),
  ...changes,
});

Finder _key(String key) => find.byKey(Key(key));

String _text(WidgetTester tester, String key) => [
  for (final e in find
      .descendant(
        of: _key(key),
        matching: find.byType(RichText),
        matchRoot: true,
      )
      .evaluate())
    (e.widget as RichText).text.toPlainText(),
].join(' | ');

/// Opens the page of [look] the way a person does.
Future<void> _page(
  WidgetTester tester,
  Look look,
  FakeRig rig,
  Future<void> Function() then, {
  Size? size,
  double text = 1,
  DateTime Function()? clock,
}) async {
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  void scale() => tester.platformDispatcher.textScaleFactorTestValue = text;
  // Standard's own main screen does not hold twice the text; this page does.
  if (look != Look.full) scale();
  final c = await showLook(tester, look, rig, size: size, clock: clock);
  if (look == Look.full) {
    await tester.tap(find.text('Live'));
    await settle(tester);
    await _tap(tester, 'guide-graph-stats');
  } else {
    await _tap(tester, 'simple-guide-bar');
    await _tap(tester, 'simple-guide-graph-stats');
  }
  scale();
  await settle(tester);
  await then();
  await closeLook(tester, c);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key).first);
  await tester.pump();
  await tester.tap(_key(key).first);
  await settle(tester);
}

void main() {
  setUpAll(prepareLooks);

  const shapes = [
    (Look.simple, null),
    (Look.phone, null),
    (Look.phone, _sideways),
    (Look.full, null),
  ];

  for (final (look, size) in shapes) {
    final name = size == null ? look.title : '${look.title}, sideways';
    testWidgets('$name: the graph opens the numbers of the session that runs', (
      tester,
    ) async {
      await _page(tester, look, _rig(), size: size, () async {
        expect(_text(tester, 'guide-stats-about'), startsWith('Tonight · '));
        expect(_text(tester, 'guide-stats-about'), endsWith('running'));
        // RA 0.2 px and Dec 0.1 px to each side at 2″/px.
        expect(_text(tester, 'guide-stats-rms-ra'), contains('0.40″'));
        expect(_text(tester, 'guide-stats-rms-ra'), contains('0.20 px'));
        expect(_text(tester, 'guide-stats-rms-dec'), contains('0.20″'));
        expect(_text(tester, 'guide-stats-rms-total'), contains('0.45″'));
        expect(
          _text(tester, 'guide-stats-verdict'),
          startsWith('RA is the weaker axis. No steady drift.'),
        );
        expect(_text(tester, 'guide-stats-used'), '56 of 60 frames used');
        expect(tester.takeException(), isNull);
        // Back to the graph it came from.
        await tester.tap(find.byTooltip('Back').hitTestable().first);
        await settle(tester);
        expect(_key('guide-stats-page'), findsNothing);
        expect(
          _key(look == Look.full ? 'guide-graph-stats' : 'simple-guide-graph'),
          findsWidgets,
        );
      });
    });

    testWidgets('$name: Stats opens the last session when nothing guides', (
      tester,
    ) async {
      for (final (guider, night) in [
        (
          {
            'device_id': 'd',
            'state': 'connected',
            'name': 'OpenAstro Guider',
            'runtime': {'state': 'stopped'},
          },
          {'tuning_enabled': true, 'measured_frames': 42},
        ),
        (
          {
            'device_id': 'd',
            'state': 'disconnected',
            'name': 'OpenAstro Guider',
          },
          // Not in yet: the button does not wait for it.
          null,
        ),
      ]) {
        final c = await showLook(
          tester,
          look,
          _rig({
            '/api/v1/equipment/guider': guider,
            '/api/v1/stats/guiding-night': ?night,
            '$_logs/$_tonight': utf8.encode(
              guideLogHead + guideLogSession(_first, minutes: 40, ra: 0.5),
            ),
          }),
          size: size,
        );
        expect(_key('simple-guide-bar'), findsNothing);
        expect(
          await follow(
            tester,
            look,
            Way([
              look == Look.full ? 'Stats' : 'section:stats',
              '#stats-guide-stats',
            ], shows: '#guide-stats-numbers'),
          ),
          isNull,
          reason: '${guider['state']}',
        );
        expect(_text(tester, 'guide-stats-about'), endsWith('40 min'));
        expect(_text(tester, 'guide-stats-rms-ra'), contains('1.00″'));
        expect(tester.takeException(), isNull);
        await closeLook(tester, c);
      }
    });

    testWidgets('$name: an earlier session and an earlier night can be picked', (
      tester,
    ) async {
      await _page(tester, look, _rig(), size: size, () async {
        if (look == Look.full) {
          await _tap(tester, 'guide-stats-session');
          await tester.tap(find.textContaining('40 min').last);
          await settle(tester);
        } else {
          await _tap(tester, 'guide-stats-sessions');
          expect(_key('guide-stats-session-1'), findsOneWidget);
          await _tap(tester, 'guide-stats-session-1');
          expect(_key('phone-sheet'), findsNothing);
        }
        expect(_text(tester, 'guide-stats-about'), endsWith('40 min'));
        expect(_text(tester, 'guide-stats-rms-ra'), contains('1.00″'));

        if (look == Look.full) {
          await _tap(tester, 'guide-stats-log');
          await tester.tap(
            find.textContaining(RegExp(r'^\w{3} \d+ · ')).last,
          );
          await settle(tester);
        } else {
          await _tap(tester, 'guide-stats-sessions');
          await _tap(tester, 'guide-stats-log-1');
          expect(
            _key('phone-sheet'),
            findsOneWidget,
            reason: 'its sessions are to pick from',
          );
          await _tap(tester, 'guide-stats-session-0');
        }
        expect(
          _text(tester, 'guide-stats-about'),
          isNot(startsWith('Tonight')),
        );
        // The log has no pixel scale: pixels, and the page says why.
        expect(_text(tester, 'guide-stats-rms-dec'), contains('0.40 px'));
        expect(_text(tester, 'guide-stats-rms-dec'), isNot(contains('″')));
        expect(
          find.textContaining('This log has no pixel scale'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('$name: a drag, From and To, and settling change the numbers', (
      tester,
    ) async {
      await _page(tester, look, _rig(), size: size, () async {
        await tester.ensureVisible(_key('guide-stats-timeline'));
        await tester.pump();
        final graph = tester.getRect(_key('guide-stats-timeline'));
        await tester.dragFrom(
          graph.centerLeft + Offset(graph.width * 0.7, 0),
          Offset(graph.width * 0.2, 0),
        );
        await settle(tester);
        expect(_key('guide-stats-picked'), findsOneWidget);
        final used = RegExp(r'^(\d+) of (\d+)');
        final part = used.firstMatch(_text(tester, 'guide-stats-used'))!;
        expect(int.parse(part[2]!), inInclusiveRange(9, 16));

        await _tap(tester, 'guide-stats-whole');
        expect(_key('guide-stats-picked'), findsNothing);
        expect(_text(tester, 'guide-stats-used'), '56 of 60 frames used');

        // The same without a drag, one minute for each press.
        await _tap(tester, 'guide-stats-from-up');
        await _tap(tester, 'guide-stats-from-up');
        expect(_key('guide-stats-picked'), findsOneWidget);
        final less = used.firstMatch(_text(tester, 'guide-stats-used'))!;
        expect(int.parse(less[2]!), inInclusiveRange(55, 58));
        await _tap(tester, 'guide-stats-to-down');
        final lesser = used.firstMatch(_text(tester, 'guide-stats-used'))!;
        expect(int.parse(lesser[2]!), lessThan(int.parse(less[2]!)));
        await _tap(tester, 'guide-stats-whole');

        await _tap(tester, 'guide-stats-settling-switch');
        expect(_text(tester, 'guide-stats-used'), '58 of 60 frames used');
        expect(_text(tester, 'guide-stats-rms-ra'), isNot(contains('0.40″')));
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('every shape holds the whole page, also at large text', (
    tester,
  ) async {
    for (final (look, size, text) in [
      (Look.phone, const Size(320, 640), 1.0),
      (Look.phone, null, 2.0),
      (Look.phone, _sideways, 2.0),
      (Look.phone, const Size(667, 375), 1.0),
      (Look.simple, const Size(1024, 1366), 1.0),
      (Look.simple, const Size(2560, 1440), 1.0),
      (Look.full, const Size(1024, 700), 1.0),
      (Look.full, const Size(1600, 1000), 2.0),
    ]) {
      await _page(tester, look, _rig(), size: size, text: text, () async {
        final where = '${look.title} $size x$text';
        for (final part in [
          'guide-stats-timeline',
          'guide-stats-scatter',
          'guide-stats-table',
        ]) {
          await tester.ensureVisible(_key(part));
          await tester.pump();
        }
        // Three columns of large figures do not fit: one line for each.
        expect(
          find.textContaining(' · RA'),
          text == 1 ? findsNothing : findsWidgets,
          reason: where,
        );
        expect(tester.takeException(), isNull, reason: where);
        expect(
          find.byType(EmergencyStopButton).hitTestable(),
          findsWidgets,
          reason: where,
        );
      });
    }
  });

  testWidgets('a wide window has the graph over the dots and the table', (
    tester,
  ) async {
    for (final look in [Look.simple, Look.full]) {
      await _page(tester, look, _rig(), () async {
        final graph = tester.getRect(_key('guide-stats-timeline'));
        final dots = tester.getRect(_key('guide-stats-scatter'));
        final table = tester.getRect(_key('guide-stats-table'));
        expect(dots.top, greaterThan(graph.bottom));
        expect(table.left, greaterThan(dots.right));
        expect(graph.right, closeTo(table.right, 20));
      });
    }
  });

  testWidgets('Simple draws the page larger in a large window, in one column', (
    tester,
  ) async {
    await _page(tester, Look.simple, _rig(), size: const Size(2560, 1440), () async {
      final numbers = _key('guide-stats-numbers');
      expect(
        tester.getRect(numbers).width / tester.getSize(numbers).width,
        greaterThan(1.3),
      );
    });
    await _page(tester, Look.simple, _rig(), size: const Size(1024, 1366), () async {
      final numbers = tester.getRect(_key('guide-stats-numbers'));
      expect(numbers.width, lessThan(660));
      expect(numbers.center.dx, closeTo(512, 1));
      // Its sheet stands by the bar, over the whole page.
      await _tap(tester, 'guide-stats-sessions');
      expect(tester.getRect(_key('phone-sheet')).center.dx, closeTo(512, 1));
      expect(
        tester.getRect(_key('phone-page-barrier')).width,
        1024,
      );
    });
  });

  testWidgets('the numbers are words to a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await _page(tester, Look.phone, _rig(), () async {
      await tester.ensureVisible(_key('guide-stats-table'));
      await tester.pump();
      expect(find.bySemanticsLabel('RMS, RA: 0.40″, 0.20 px'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'^Peak, Dec: 0\.20″')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('The RA and Dec errors over the session'),
        findsOneWidget,
      );
    });
    semantics.dispose();
  });

  testWidgets('while the guider guides the page keeps up with the log', (
    tester,
  ) async {
    final rig = _rig();
    await _page(tester, Look.phone, rig, () async {
      expect(_text(tester, 'guide-stats-used'), '56 of 60 frames used');
      rig.answers['$_logs/$_tonight'] = utf8.encode(
        guideLogHead + guideLogSession(_began, minutes: 32, ended: false),
      );
      (rig.answers[_logs]! as List)[0] = _list(size: 2000);
      await tester.pump(kGuideStatsEvery);
      await settle(tester);
      expect(_text(tester, 'guide-stats-used'), '60 of 64 frames used');

      // The link is lost: the numbers stay, and the page says so.
      rig.off = true;
      await tester.pump(kGuideStatsEvery);
      await settle(tester);
      expect(_text(tester, 'guide-stats-used'), '60 of 64 frames used');
      expect(_key('guide-stats-stale'), findsOneWidget);
      rig.off = false;
      await _tap(tester, 'guide-stats-retry');
      expect(_key('guide-stats-stale'), findsNothing);
    });
  });

  testWidgets('tonight goes by the clock of the rig, not by when its log was closed', (
    tester,
  ) async {
    // 19:00 here. The last session ended at 22:00 the evening before, and the
    // guider closed its log at 06:00, both by the clock of the rig.
    final now = DateTime(2026, 10, 4, 19);
    final began = DateTime(2026, 10, 3, 21);
    final closed = DateTime(2026, 10, 4, 6);
    final name = guideLogName(DateTime(2026, 10, 3, 20, 30));
    for (final (behind, day) in [
      (Duration.zero, 'Oct 3 · '),
      // 11:00 on the rig, whose night ends at noon.
      (const Duration(hours: 8), 'Tonight · '),
    ]) {
      final rig = _rig({
        '/api/v1/server/time-sync': {
          'synced': true,
          'source': 'ntp',
          'utc_offset_minutes': (now.timeZoneOffset - behind).inMinutes,
        },
        _logs: [
          {
            'name': name,
            'size_bytes': 1000,
            'modified_utc': closed.add(behind).toUtc().toIso8601String(),
          },
        ],
        '$_logs/$name': utf8.encode(
          guideLogHead +
              guideLogSession(began, minutes: 60) +
              guideLogClosed(closed),
        ),
      });
      await _page(tester, Look.phone, rig, clock: () => now, () async {
        expect(_text(tester, 'guide-stats-about'), startsWith(day));
        await _tap(tester, 'guide-stats-sessions');
        expect(_text(tester, 'guide-stats-log-0'), startsWith(day));
      });
    }
  });

  testWidgets('without a log the page says what is missing', (tester) async {
    for (final (rig, words) in [
      (_rig({_logs: <Object>[]}), 'No guide logs on your rig yet'),
      (
        _rig()..answers.remove(_logs),
        'an older version of Ara',
      ),
      (
        // Only a calibration so far.
        _rig({
          '$_logs/$_tonight': utf8.encode(guideLogHead),
          '$_logs/$_oldName': utf8.encode(guideLogHead),
        }),
        'No guiding session in your guide logs yet',
      ),
    ]) {
      for (final look in [Look.phone, Look.full]) {
        await _page(tester, look, rig, () async {
          expect(find.textContaining(words), findsOneWidget);
          expect(_key('guide-stats-numbers'), findsNothing);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  testWidgets('a log that does not come can be left for another', (
    tester,
  ) async {
    for (final look in [Look.phone, Look.full]) {
      final rig = _rig()..answers.remove('$_logs/$_oldName');
      await _page(tester, look, rig, () async {
        Future<void> log(int i) async {
          if (look == Look.full) {
            await _tap(tester, 'guide-stats-log');
            await tester.tap(find.byType(DropdownMenuItem<String>).hitTestable().at(i));
          } else {
            if (_key('phone-sheet').evaluate().isEmpty) {
              await _tap(tester, 'guide-stats-sessions');
            }
            await _tap(tester, 'guide-stats-log-$i');
          }
          await settle(tester);
        }

        await log(1);
        expect(_key('guide-stats-error'), findsOneWidget);
        expect(_key('guide-stats-numbers'), findsNothing);
        await log(0);
        expect(_key('guide-stats-error'), findsNothing);
        expect(_text(tester, 'guide-stats-used'), '56 of 60 frames used');
      });
    }
  });
}
