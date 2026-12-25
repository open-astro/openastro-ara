import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/simple/simple_status_card.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/sky_atlas/sky_page_state.dart';

import '../../both_looks/fake_rig.dart';
import '../../both_looks/looks.dart';
import '../../both_looks/way_in.dart';

/// Simple Mode's sky page draws its own buttons and cards, over the app's
/// status card and between its bars. This test reads where the page's own CSS
/// puts them at a window size and what the app told the page, and measures what
/// the app really draws there.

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

/// A length in px: `Npx`, a `calc` that adds and takes away px, percents of
/// [of] and the page's `--cover` and `--foot` (what the app says on a phone),
/// or the `min` or `max` of two of them.
double _px(String value, double of, {double cover = 0, double foot = 0}) {
  final two = RegExp(r'^(min|max)\((.*)\)$').firstMatch(value);
  if (two != null) {
    var depth = 0, comma = -1;
    final inner = two[2]!;
    for (var i = 0; i < inner.length && comma < 0; i++) {
      if (inner[i] == '(') depth++;
      if (inner[i] == ')') depth--;
      if (inner[i] == ',' && depth == 0) comma = i;
    }
    final a = _px(inner.substring(0, comma).trim(), of, cover: cover, foot: foot);
    final b = _px(inner.substring(comma + 1).trim(), of, cover: cover, foot: foot);
    return two[1] == 'min' ? math.min(a, b) : math.max(a, b);
  }
  final sum = value
      .replaceAll('var(--cover, 0px)', '${cover}px')
      .replaceAll(RegExp(r'var\(--foot, \d+px\)'), '${foot}px')
      .replaceFirstMapped(RegExp(r'^calc\((.*)\)$'), (m) => m[1]!);
  var total = 0.0, sign = 1;
  for (final part in sum.split(' ')) {
    if (part == '+' || part == '-') {
      sign = part == '+' ? 1 : -1;
      continue;
    }
    final m = RegExp(r'^(\d+(?:\.\d+)?)(px|%)$').firstMatch(part);
    if (m == null) throw StateError('not a px length: $value');
    final n = double.parse(m[1]!);
    total += sign * (m[2] == '%' ? of * n / 100 : n);
  }
  return total;
}

void main() {
  setUpAll(prepareLooks);

  /// What the app last told the sky page about the room it covers.
  Map<String, Object?> told(ProviderContainer c) =>
      c.read(skyPageProvider.notifier).told('cover') ?? const {};
  double cover(ProviderContainer c) => (told(c)['px'] as double?) ?? 0;

  for (final size in const [
    Size(375, 667), Size(411, 914), Size(667, 375), Size(914, 411), // phones
    Size(744, 1133), Size(820, 1180), Size(1024, 1366), // tablets held upright
    Size(1100, 600), Size(1280, 668), Size(1470, 890), Size(3840, 2160), // computers
  ]) {
    final look = size.shortestSide < 600 ? Look.phone : Look.simple;
    final at = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets(
      "at $at the sky's own buttons stand under the messages and the Preflight steps",
      (tester) async {
        final c = await showLook(tester, look, FakeRig(), size: size);
        for (final m in c.read(simpleMessagesProvider)) {
          c.read(simpleMessagesProvider.notifier).dismiss(m.id);
        }
        expect(
          await follow(tester, look, const Way(['#simple-sky'], shows: '#sky')),
          isNull,
        );
        await settle(tester);

        late Rect Function() tools;

        // The hours, where the window has them, and an open Layers card: on the
        // screen and over the app's bottom rows. Below what covers them.
        void fits(Rect covers) {
          final foot = told(c)['foot']! as double;
          final floor = size.height - foot;
          if (size.width > size.height) {
            // Sideways the page's cards stand at the right, as high as they
            // need and no higher than its buttons.
            const card = ':root.bare.side #l-card';
            final rule = _rule(card, size.width, size.height);
            expect(rule['right'], 'var(--right)');
            expect(rule['bottom'], 'var(--foot)');
            expect(rule['max-height'], 'calc(100% - var(--top) - var(--foot))');
            final left = size.width - (told(c)['right']! as double) - _px(rule['width']!, size.width);
            expect(left, greaterThanOrEqualTo(tools().right + 8), reason: 'beside the buttons');
            expect(floor - tools().top, greaterThanOrEqualTo(270));
            return;
          }
          // Upright an open card is a sheet that stands on those rows.
          final rule = _rule(':root.bare:not(.side) #l-card', size.width, size.height);
          expect(rule['bottom'], 'var(--foot, 152px)');
          final high = _px(rule['max-height']!, size.height, cover: cover(c), foot: foot);
          expect(floor - high, greaterThanOrEqualTo(math.min(covers.bottom, floor - 120)), reason: 'a sheet of $high, rows from $floor, under $covers');
        }

        // Layers, Framing and Time: upright a stack at the right, 68 px wide
        // and 168 px high; sideways a column at the left, where the app says.
        tools = () {
          if (size.width > size.height) {
            final rule = _rule(':root.bare.side #bare-tools', size.width, size.height);
            final button = _rule(':root.bare.side #bare-tools button', size.width, size.height);
            expect((rule['left'], rule['top']), ('var(--left)', 'var(--top)'));
            return Rect.fromLTWH(told(c)['left']! as double, told(c)['top']! as double,
                _px(rule['width']!, size.width), 3 * _px(button['height']!, size.height) + 12);
          }
          final rule = _rule(':root.bare:not(.side) #bare-tools', size.width, size.height);
          expect(rule['right'], 'var(--right, 16px)');
          final right = told(c)['right']! as double;
          final top = _px(rule['top']!, size.height, cover: cover(c));
          return Rect.fromLTWH(size.width - right - 68, top, 68, 168);
        };

        c.read(simpleMessagesProvider.notifier).show(
          SimpleMessageKind.warning,
          'The mount did not answer in time, so Ara stopped what it was doing.',
        );
        await settle(tester);
        final card = tester.getRect(find.byType(SimpleStatusCard));
        expect(card.overlaps(tools()), isFalse, reason: 'card $card, buttons ${tools()}');
        expect(tools().bottom, lessThan(size.height - 60), reason: 'still on the screen');
        fits(card);
        for (final m in c.read(simpleMessagesProvider)) {
          c.read(simpleMessagesProvider.notifier).dismiss(m.id);
        }
        await settle(tester);
        // One status line (Guiding) may stay: a line and its gap at the most.
        expect(tools().top, lessThanOrEqualTo(144), reason: 'back up');

        c.read(simplePreflightProvider.notifier).start();
        await settle(tester);
        await settle(tester);
        final steps = tester.getRect(find.byKey(const Key('preflight-strip')));
        // Sideways the step's panel has them in its header, over the whole of
        // the sky page, which then hides its buttons.
        if (size.width > size.height) {
          expect(told(c)['behind'], isTrue);
        } else {
          expect(steps.overlaps(tools()), isFalse, reason: 'steps $steps, buttons ${tools()}');
          fits(steps);
        }
        c.read(simpleMessagesProvider.notifier).show(
          SimpleMessageKind.warning,
          'The mount did not answer in time, so Ara stopped what it was doing.',
        );
        await settle(tester);
        fits(Rect.zero);
        c.read(simplePreflightProvider.notifier).stop();
        await settle(tester);

        // Sideways the step's panel is still open, and would come back.
        final open = find.byTooltip('Close').hitTestable();
        if (size.width > size.height && open.evaluate().isNotEmpty) {
          await tester.tap(open);
          await settle(tester);
        }
        // Behind an open panel or window they would look out at its edges.
        c.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.focus);
        await settle(tester);
        await tester.tap(find.byKey(const Key('simple-search-button')));
        await settle(tester);
        expect(told(c)['behind'], isTrue);
        // Sideways the search lies over its button, and has an x.
        final x = find.byKey(const Key('simple-search-close'));
        await tester.tap(x.evaluate().isEmpty ? find.byKey(const Key('simple-search-button')) : x);
        await settle(tester);
        expect(told(c)['behind'], isFalse);
        await closeLook(tester, c);
      },
    );
  }
}
