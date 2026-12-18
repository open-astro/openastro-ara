import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/simple/simple_status_card.dart';
import 'package:openastroara/state/simple_messages_state.dart';

import '../../both_looks/fake_rig.dart';
import '../../both_looks/looks.dart';
import '../../both_looks/way_in.dart';

/// Simple Mode's time bar and its amber line are drawn by the sky page, over
/// the app's status card (top left, at most 420 px wide). The page cannot see
/// the card, so it keeps clear of it by fixed sizes: this test reads where the
/// page's own CSS puts the bar and the line at a window size, and measures the
/// card the app really draws there.

final _css = () {
  final page = File('assets/stellarium/index.html').readAsStringSync();
  return RegExp(r'<style>([\s\S]*?)</style>')
      .firstMatch(page)!
      .group(1)!
      .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
}();

bool _media(String cond, double w, double h) {
  if (cond.contains(',')) {
    return cond.split(',').any((one) => _media(one.trim(), w, h));
  }
  return cond.split(RegExp(r'\s+and\s+')).every((part) {
    if (part == '(prefers-reduced-motion: reduce)') return false;
    final m = RegExp(
      r'^\((max-width|min-width|max-height|orientation):\s*([a-z0-9]+?)(px)?\)$',
    ).firstMatch(part);
    if (m == null) throw StateError('unknown media condition $part');
    if (m[1] == 'orientation') {
      return (h >= w ? 'portrait' : 'landscape') == m[2];
    }
    final v = double.parse(m[2]!);
    return switch (m[1]) {
      'max-width' => w <= v,
      'min-width' => w >= v,
      _ => h <= v,
    };
  });
}

/// The declarations for [selector] that apply in a w × h view, the later
/// winning, from the style block and the media blocks that match.
Map<String, String> _rule(String selector, double w, double h) {
  final decls = <String, String>{};
  void walk(String text) {
    var i = 0;
    while (true) {
      final open = text.indexOf('{', i);
      if (open < 0) return;
      var depth = 1, close = open;
      while (depth > 0) {
        close++;
        depth += text[close] == '{' ? 1 : (text[close] == '}' ? -1 : 0);
      }
      final head = text.substring(i, open).trim();
      final body = text.substring(open + 1, close);
      if (head.startsWith('@media')) {
        if (_media(head.substring(6).trim(), w, h)) walk(body);
      } else if (head.split(',').any((s) => s.trim() == selector)) {
        for (final d in body.split(';')) {
          final k = d.indexOf(':');
          if (k > 0) {
            decls[d.substring(0, k).trim()] = d
                .substring(k + 1)
                .replaceAll('!important', '')
                .trim();
          }
        }
      }
      i = close + 1;
    }
  }

  walk(_css);
  return decls;
}

/// `Npx`, or `calc(A% - Bpx)` of [of].
double _px(String value, double of) {
  final calc = RegExp(r'^calc\((\d+(?:\.\d+)?)% - (\d+(?:\.\d+)?)px\)$')
      .firstMatch(value);
  if (calc != null) {
    return of * double.parse(calc[1]!) / 100 - double.parse(calc[2]!);
  }
  final m = RegExp(r'^(\d+(?:\.\d+)?)px$').firstMatch(value);
  if (m == null) throw StateError('not a px length: $value');
  return double.parse(m[1]!);
}

/// Where the page puts the time bar: four buttons of a fixed width, the bar's
/// 4 px padding and gaps and its half-pixel border, in a row or a column.
Rect _timeBar(double w, double h) {
  final bar = _rule('.bare #timebar', w, h);
  final button = _rule('.bare #timebar button', w, h);
  final bw = _px(button['width']!, w);
  final bh = _px(button['min-height']!, h);
  final gap = _px(bar['gap']!, w);
  final column = bar['flex-direction'] == 'column';
  final width = (column ? bw : bw * 4 + gap * 3) + 8 + 1;
  final height = (column ? bh * 4 + gap * 3 : bh) + 8 + 1;
  final right = _px(bar['right']!, w);
  return Rect.fromLTWH(w - right - width, _px(bar['top']!, h), width, height);
}

/// Where the page puts the amber line at its widest; its height wraps, so
/// three lines of 14 px text are allowed for.
Rect _timeNote(double w, double h) {
  final note = _rule('.bare.pinned #t-note', w, h);
  final width = _px(note['max-width']!, w);
  final right = _px(note['right']!, w);
  return Rect.fromLTWH(w - right - width, _px(note['top']!, h), width, 80);
}

const _sizes = [
  Size(667, 375), // a small phone on its side: no bar
  Size(744, 1133), // an iPad mini upright: no bar
  Size(760, 560), // the smallest launchpad window
  Size(768, 1024), // an iPad upright
  Size(900, 668),
  Size(1000, 668),
  Size(1100, 668), // the desktop window's floor
  Size(1199, 668),
  Size(1200, 668),
  Size(1280, 668), // the 1080p laptop at 150 %
  Size(3840, 2160),
];

void main() {
  setUpAll(prepareLooks);

  testWidgets(
    "Simple: the sky's time bar and its line keep clear of the status card at every window size",
    (tester) async {
      for (final size in _sizes) {
        final c = await showLook(tester, Look.simple, FakeRig(), size: size);
        expect(
          await follow(
            tester,
            Look.simple,
            const Way(['#simple-sky'], shows: '#sky'),
          ),
          isNull,
        );
        // The widest the card gets: a long message.
        c
            .read(simpleMessagesProvider.notifier)
            .show(
              SimpleMessageKind.error,
              'The mount did not answer in time, so Ara stopped what it was doing '
              'and waits for you to look at the rig before it goes on.',
            );
        await settle(tester);
        final drawn = tester.getRect(find.byType(SimpleStatusCard));
        if (_rule('.bare #timebar', size.width, size.height)['display'] ==
            'none') {
          expect(
            _rule('.bare.pinned #t-note', size.width, size.height)['display'],
            'none',
            reason: '$size: the line without its bar',
          );
          await closeLook(tester, c);
          continue;
        }
        // As drawn, and as it would be when tall: moved right of the left
        // rail (88 px), as wide as it gets.
        final beside = Rect.fromLTRB(
          104,
          drawn.top,
          math.min(104 + 420, size.width - 104),
          drawn.bottom,
        );
        final bar = _timeBar(size.width, size.height);
        final note = _timeNote(size.width, size.height);
        expect(
          note.width,
          greaterThan(0),
          reason: '$size: no room for the line',
        );
        expect(
          bar.right,
          lessThanOrEqualTo(size.width),
          reason: '$size: bar $bar off screen',
        );
        for (final card in [drawn, beside]) {
          expect(
            card.inflate(8).overlaps(bar),
            isFalse,
            reason: '$size: the time bar $bar is over the status card $card',
          );
          expect(
            card.inflate(8).overlaps(note),
            isFalse,
            reason: '$size: the amber line $note is over the status card $card',
          );
        }
        await closeLook(tester, c);
      }
    },
  );
}
