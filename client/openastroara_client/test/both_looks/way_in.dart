import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/page_with_stop.dart';

import 'looks.dart';

final _string = RegExp(
  r"""r?(?:'((?:[^'\\\n]|\\.)*)'|"((?:[^"\\\n]|\\.)*)")""",
);
final _test = RegExp(
  '\\b(?:test|testWidgets)\\(\\s*((?:(?:${_string.pattern})\\s*)+)',
);

/// The names of the tests in a Dart file, as they stand there: `$size` stays
/// `$size`, and the strings of a name that goes over lines are joined.
Set<String> testNames(String source) => {
  for (final t in _test.allMatches(source))
    _string
        .allMatches(t[1]!)
        .map((s) => s[1] ?? s[2]!)
        .join()
        .replaceAllMapped(RegExp(r"""\\(['"])"""), (q) => q[1]!),
};

/// Simple has its sections, its pages and Info in the menu of its bar: opens
/// it, when it is not open yet.
Future<void> openPhoneMenu(WidgetTester tester) async {
  final button = find.byKey(const Key('companion-menu-button')).hitTestable();
  if (button.evaluate().isEmpty ||
      find.byKey(const Key('companion-menu')).evaluate().isNotEmpty) {
    return;
  }
  await tester.tap(button);
  await settle(tester);
}

/// Opens the menu, then taps the tile [key] in it.
Future<void> tapInPhoneMenu(WidgetTester tester, String key) async {
  await openPhoneMenu(tester);
  final tile = find.byKey(Key(key));
  await tester.ensureVisible(tile);
  await tester.pump();
  await tester.tap(tile);
  await settle(tester);
}

bool _inPhoneMenu(String spot) =>
    spot.startsWith('section:') ||
    spot == '#simple-library' ||
    spot == '#simple-info';

Finder _find(String spot, Look look) {
  if (spot.startsWith('#')) return find.byKey(Key(spot.substring(1)));
  if (spot.startsWith('tip:')) {
    return find.byTooltip(RegExp('^${RegExp.escape(spot.substring(4))}'));
  }
  if (spot.startsWith('section:')) {
    final name = spot.substring(8);
    return find.byKey(Key('companion-section-$name'));
  }
  return find.text(spot);
}

/// The sky is a web page, so its controls are looked up in the page. Simple
/// shows only the parts its rule `.bare .ui:not(#…)` leaves out, and of those
/// nothing marked `full-only` (the page's styles).
bool _onSkyPage(String id, Look look) {
  final page = File('assets/stellarium/index.html').readAsStringSync();
  if (!page.contains(' id="$id"')) return false;
  if (look == Look.full) return true;
  final rule = RegExp(
    r'\.bare \.ui((?::not\(#[\w-]+\))+) \{ display: none !important; \}',
  ).firstMatch(page);
  if (rule == null) return false;
  final shown = {
    for (final m in RegExp(r'#([\w-]+)').allMatches(rule[1]!)) m[1]!,
  };
  // Every open element on the way to [id], with its id and its classes.
  final open = <({String tag, String? id, List<String> classes})>[];
  const empty = {'br', 'img', 'input', 'meta', 'link', 'hr'};
  final body = page.substring(page.indexOf('<body>'));
  for (final t in RegExp(r'<(/?)([a-zA-Z][\w-]*)([^>]*)>').allMatches(body)) {
    final tag = t[2]!.toLowerCase();
    if (t[1]!.isNotEmpty) {
      final at = open.lastIndexWhere((e) => e.tag == tag);
      if (at >= 0) open.removeRange(at, open.length);
      continue;
    }
    if (tag == 'script') break;
    final attrs = t[3]!;
    final element = (
      tag: tag,
      id: RegExp(r'\bid="([^"]*)"').firstMatch(attrs)?[1],
      classes: (RegExp(r'\bclass="([^"]*)"').firstMatch(attrs)?[1] ?? '').split(' '),
    );
    if (element.id == id) {
      final path = [...open, element];
      return path.any((e) => shown.contains(e.id)) &&
          !path.any((e) => e.classes.contains('full-only'));
    }
    if (!empty.contains(tag) && !attrs.trimRight().endsWith('/')) open.add(element);
  }
  return false;
}

/// [_reach], asked again for as long as a page may take to load.
Future<Finder?> _await(
  WidgetTester tester,
  String spot,
  Look look, {
  bool part = false,
}) async {
  for (var i = 0; i < 5; i++) {
    final found = await _reach(tester, spot, look, part: part);
    if (found != null) return found;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await settle(tester);
  }
  return null;
}

/// [whole] on the screen, or a part of it where its middle is an empty gap
/// between a name and its value.
Finder _seen(Finder whole) {
  final shown = whole.hitTestable();
  return shown.evaluate().isNotEmpty
      ? shown
      : find.descendant(of: whole, matching: find.byType(Text)).hitTestable();
}

/// Brings [spot] on screen, scrolling any list it may sit further down in.
/// [part] is for what a way shows, which nobody presses: see [_seen].
Future<Finder?> _reach(
  WidgetTester tester,
  String spot,
  Look look, {
  bool part = false,
}) async {
  final target = _find(spot, look);
  Future<Finder?> inView() async {
    if (target.evaluate().isEmpty) return null;
    await Scrollable.ensureVisible(target.evaluate().last, alignment: 0.5);
    await tester.pump();
    final shown = part ? _seen(target) : target.hitTestable();
    return shown.evaluate().isEmpty ? null : shown.first;
  }

  final here = await inView();
  if (here != null) return here;
  final lists = tester
      .stateList<ScrollableState>(find.byType(Scrollable).hitTestable())
      .toList();
  for (final list in lists) {
    var last = double.negativeInfinity;
    // A list that springs back (a message came up over it) is let go.
    while (list.mounted &&
        list.position.pixels < list.position.maxScrollExtent &&
        list.position.pixels > last) {
      final at = list.position;
      last = at.pixels;
      at.jumpTo(
        min(at.pixels + at.viewportDimension * 0.7, at.maxScrollExtent),
      );
      await tester.pump();
      final found = await inView();
      if (found != null) return found;
    }
  }
  return null;
}

/// Follows [way] in the look on screen. Null when it opens, else what is wrong
/// with it, in plain words.
Future<String?> follow(WidgetTester tester, Look look, Way way) async {
  final pressed = <String>[];
  String after() => pressed.isEmpty
      ? 'On the first screen'
      : 'After pressing ${pressed.map((p) => '"$p"').join(', then ')}';
  bool there() =>
      !way.shows.startsWith('sky:') &&
      _seen(_find(way.shows, look)).evaluate().isNotEmpty;
  final last = way.presses.lastIndexWhere((p) => !p.startsWith('fold:'));
  for (final (i, press) in way.presses.indexed) {
    if (i == last && there()) {
      return '"${way.shows}" is there before "$press" is pressed, so it proves '
          'nothing. Name something only that page shows.';
    }
    if (press.startsWith('fold:')) {
      // Only one shape of Simple needs this line.
      if (there()) continue;
      final line = await _reach(tester, press.substring(5), look);
      if (line == null) continue;
      await tester.tap(line);
    } else if (press.startsWith('type:')) {
      final field = find.byType(EditableText).hitTestable();
      if (field.evaluate().isEmpty) {
        return '${after()}, there is no text field.';
      }
      await tester.enterText(field.first, press.substring(5));
    } else {
      if (look != Look.full && _inPhoneMenu(press)) await openPhoneMenu(tester);
      final target = await _await(tester, press, look);
      if (target == null) return '${after()}, there is no "$press" to press.';
      await tester.tap(target);
    }
    await settle(tester);
    pressed.add(press);
  }
  final found = way.shows.startsWith('sky:')
      ? _onSkyPage(way.shows.substring(4), look)
      : await _await(tester, way.shows, look, part: true) != null;
  return found ? null : '${after()}, "${way.shows}" is not on the screen.';
}

/// Emergency Stop can be pressed now. In Standard Mode also under a window,
/// though a menu, which dims nothing, still covers it. In Simple Mode a window
/// does too (#2464): a press beside it or Escape brings Stop back.
bool stopInReach() {
  bool covered(bool Function(ModalBarrier) by) => find
      .byWidgetPredicate((w) => w is ModalBarrier && w.dismissible && by(w))
      .evaluate()
      .isNotEmpty;
  if (find.byType(EmergencyStopButton).hitTestable().evaluate().isNotEmpty) {
    return true;
  }
  return find.byType(StopStatusBar, skipOffstage: false).evaluate().isNotEmpty
      ? covered((barrier) => barrier.color == null)
      : find.byType(Dialog).evaluate().isNotEmpty || covered((_) => true);
}
