import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/simple/phone_pick.dart' show PhonePick;
import 'package:openastroara/screens/simple/phone_sheet.dart'
    show PhoneLines, PhoneRow;
import 'package:openastroara/screens/simple/simple_device_windows.dart'
    show SimpleWindowButton;
import 'package:openastroara/screens/simple/simple_plan_sideways.dart'
    show SideChoice;
import 'package:openastroara/screens/simple/simple_preview_panel.dart'
    show SimpleStopSquare;
import 'package:openastroara/screens/simple/simple_shell.dart'
    show SimpleSegments;
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/setup/setup_readiness.dart'
    show SetupStepState;
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/sky_atlas/plan_framing_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/version/ara_version.dart';

import '../support/fake_section_rig.dart' show rigDefaults;
import 'fake_rig.dart';
import 'looks.dart';
import 'sideways_pages_rig.dart' show bestTonight;
import 'way_in.dart';

/// A button of Simple has the same colours upright and sideways: turning the
/// phone or the tablet changes where it stands and its size, never its colour.
/// Every walk below is made both ways, and each button drawn in both is
/// compared by its key, or by its words when it has none.

const _phone = (Size(390, 844), Size(844, 390));
const _tablet = (Size(820, 1180), Size(1180, 820));

/// The same key on another kind of control: nothing to compare.
const _anotherControl = {
  // Upright one of two tabs, sideways a line and an arrow back.
  'simple-guider-tab-tools',
  'simple-guider-tab-guide',
  // Upright an icon inside the search field, sideways a button beside a line.
  'simple-run-coordinates',
  // Settings' list and Best's: the one whose page is open beside it is lit,
  // and upright no page is beside a list.
  'simple-menu-nav-Rig',
  'best-row-M42',
  // A page's header, its title and its arrow back.
  'page',
  // Messages, as many as there is room for.
  'simple-status-pill',
  // Upright all the devices in one button, sideways the ones that have no room
  // for an icon of their own, and the mark on each icon.
  'simple-gear-button',
  'equipment-chip-dot',
  // Upright a tile that starts with its name, sideways a picture or a line
  // of one card (the tiles have a test of their own).
  'simple-monitor-now',
  'simple-monitor-conditions',
  'simple-monitor-safety',
};

/// The same word in another place: nothing to compare.
final _anotherPlace = {
  // Upright the heading over a group, sideways the name of a line of it.
  'Light',
  'Dark library',
  'Bad-pixel map',
  'Build or refresh',
  'Limits',
  'Parked',
  'Plan my night',
  // Upright a choice's segment, sideways what a closed line has chosen.
  'L',
  'Normal',
  'Off',
  'Open',
  'System',
  // Upright a tab or a button, sideways the name of a line, or the other way.
  'Tools',
  'Shoot flats',
  'Get guiding ready',
  'Guiding',
  // Upright a line's name, sideways the small print under one.
  'Use while guiding',
  // Upright a mark, sideways a line's name.
  'On file',
  // Upright small print, sideways a page's only line.
  'Start a plan and this screen fills in.',
  // Upright large numbers side by side, sideways the end of a line.
  displayVersion(kAraAppVersion),
  '—',
  // A step's number and a count.
  '1',
  // A dial's, and the end of a line.
  '180°',
  '10°',
};

/// What closes on a tap beside it, and the picture: a tap there does
/// something, but it is no button with an edge to see.
const _noButton = {
  'simple-frame',
  'simple-background-close',
  'simple-menu-veil',
  'side-over-shade',
  'shutdown-beside',
  'picture-layer',
};

String _name(Color? c) => c == null || c.a == 0
    ? 'none'
    : '#${c.toARGB32().toRadixString(16).padLeft(8, '0')}';

/// What [button] is drawn in: its fill (and what paints it), its words (its
/// icon when it has no words) and its outline.
typedef _Paint = ({Color? fill, Element? by, Color? ink, Color? outline});

/// The fill and the outline that [e] itself paints.
(Color?, Color?) _painted(Element e) {
  Color? seen(Color? c) => c == null || c.a == 0 ? null : c;
  Color? side(BorderSide s) =>
      s.style == BorderStyle.none || s.width == 0 ? null : seen(s.color);
  return switch (e.widget) {
    Material(:final type, :final color, :final shape)
        when type != MaterialType.transparency =>
      (
        seen(color),
        shape is OutlinedBorder ? side(shape.side) : null,
      ),
    DecoratedBox(decoration: BoxDecoration(:final color, :final border)) => (
      seen(color),
      border is Border ? side(border.top) : null,
    ),
    Ink(decoration: BoxDecoration(:final color, :final border)) => (
      seen(color),
      border is Border ? side(border.top) : null,
    ),
    Ink(decoration: ShapeDecoration(:final color)) => (seen(color), null),
    ColoredBox(:final color) => (seen(color), null),
    _ => (null, null),
  };
}

bool _isIcon(RichText t) =>
    (t.text.style?.fontFamily ?? '').contains('Icon');

_Paint _paint(Element button) {
  Color? fill, words, icon, outline;
  Element? by;
  void visit(Element e, double opacity) {
    Color? seen(Color? c) =>
        c == null || c.a == 0 ? null : c.withValues(alpha: c.a * opacity);
    if (e.widget case Opacity(opacity: final o)) opacity *= o;
    if (e.widget case final RichText t) {
      // An icon is a letter of its own font.
      if (_isIcon(t)) {
        icon ??= seen(t.text.style?.color);
      } else {
        words ??= seen(t.text.style?.color);
      }
    }
    final (f, o) = _painted(e);
    // The square of a Stop is its icon.
    if (e.widget case SimpleStopSquare(:final color)) {
      icon ??= seen(color);
      return;
    }
    if (fill == null && f != null) (fill, by) = (seen(f), e);
    outline ??= seen(o);
    e.visitChildren((c) => visit(c, opacity));
  }

  visit(button, 1);
  // The key may be on the ink, inside what paints the button.
  if (fill == null && outline == null) {
    button.visitAncestorElements((e) {
      // The root of the screen has no size of its own to ask for.
      if (e.renderObject is! RenderBox || e.size != button.size) return false;
      // A row alone on its card: the fill is the card's.
      if (e.widget is PhoneLines) return false;
      if (e.widget case Material(:final type)
          when type != MaterialType.transparency) {
        final (f, o) = _painted(e);
        (fill, by, outline) = (f, e, o);
        return false;
      }
      return true;
    });
  }
  return (fill: fill, by: by, ink: words ?? icon, outline: outline);
}

String _drawn(Element button) {
  final p = _paint(button);
  return 'fill ${_name(p.fill)}, words ${_name(p.ink)}, '
      'outline ${_name(p.outline)}';
}

/// The colours on the screen that are no button's: every icon (and the disc it
/// stands on), every word and every tile with a key, by the key that they are
/// under.
Map<String, Set<String>> _loose() {
  final out = <String, Set<String>>{};
  void visit(Element e, String key, Element? keyed, String disc, double opacity) {
    if (e.widget.key case ValueKey<String>(:final value)) {
      (key, keyed, disc) = (value, e, '');
    }
    if (e.widget case Opacity(opacity: final o)) opacity *= o;
    String seen(Color? c) =>
        _name(c?.withValues(alpha: c.a * opacity));
    if (e.widget case final RichText t) {
      final said = t.text.toPlainText();
      final id = _isIcon(t)
          ? '$key: the icon ${said.runes.first.toRadixString(16)}'
          : '$key: "$said"';
      (out[id] ??= {}).add('${seen(t.text.style?.color)}$disc');
    }
    if (e.widget is Slider) {
      final t = SliderTheme.of(e);
      out['$key: the slider'] = {
        [t.thumbColor, t.activeTrackColor, t.inactiveTrackColor]
            .map(_name)
            .join(', '),
      };
    }
    final (fill, outline) = _painted(e);
    final round = switch (e.widget) {
      DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle)) => true,
      Material(shape: CircleBorder()) => true,
      _ => false,
    };
    if (round && fill != null) disc = ' on a disc ${seen(fill)}';
    if ((fill ?? outline) != null &&
        keyed != null &&
        keyed.renderObject is RenderBox &&
        e.size == keyed.size) {
      (out['$key: the tile'] ??= {}).add('${seen(fill)}, outline ${seen(outline)}');
      // What is inside it is not the tile.
      keyed = null;
    }
    e.debugVisitOnstageChildren((c) => visit(c, key, keyed, disc, opacity));
  }

  visit(WidgetsBinding.instance.rootElement!, 'the screen', null, '', 1);
  return out;
}

Map<String, Set<String>> _words() {
  final out = <String, Set<String>>{};
  for (final MapEntry(key: id, value: drawn) in _loose().entries) {
    if (id.split(': "') case [_, final said]) {
      (out[said.substring(0, said.length - 1)] ??= {}).addAll(drawn);
    }
  }
  return out;
}

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance() + 0.05, b.computeLuminance() + 0.05);
  return x > y ? x / y : y / x;
}

/// What a person sees behind [e]: every fill around it, one on the other.
Color _behind(Element e) {
  final around = <Color>[];
  e.visitAncestorElements((a) {
    if (_painted(a).$1 case final fill?) around.add(fill);
    return true;
  });
  return around.reversed.fold(
    AraColors.bgPrimary,
    (under, over) => Color.alphaBlend(over, under),
  );
}

/// The buttons whose end does not show: a fill of nearly the colour that is
/// behind it, and no outline that stands out from it.
Set<String> _edgeless() {
  final out = <String>{};
  bool visit(Element e, String key) {
    if (e.widget.key case ValueKey<String>(:final value)) key = value;
    var inside = false;
    e.debugVisitOnstageChildren((c) => inside = visit(c, key) || inside);
    final button = switch (e.widget) {
      ButtonStyleButton() || SimpleWindowButton() => true,
      InkResponse(:final onTap) => onTap != null,
      GestureDetector(:final onTap) => onTap != null,
      // The mount's pad.
      Semantics(:final properties) =>
        properties.button == true && properties.enabled != false,
      _ => false,
    };
    if (inside || !button || _noButton.contains(key)) return inside;
    final p = _paint(e);
    if (p case (fill: final fill?, by: final by?, :final outline, ink: _)) {
      final behind = _behind(by);
      final seen = Color.alphaBlend(fill, behind);
      final edge = outline == null ? seen : Color.alphaBlend(outline, behind);
      if (_contrast(seen, behind) < 1.15 && _contrast(edge, behind) < 1.15) {
        out.add(
          '"${_wordsOf(e)}" ($key) is ${_name(seen)} on ${_name(behind)}, '
          'outline ${_name(outline)}',
        );
      }
    }
    return true;
  }

  visit(WidgetsBinding.instance.rootElement!, 'no key');
  return out;
}

/// The words on [e], without its icons.
String _wordsOf(Element e) {
  final said = <String>[];
  void visit(Element x) {
    if (x.widget case final RichText t when !_isIcon(t)) {
      said.add(t.text.toPlainText());
    }
    x.visitChildren(visit);
  }

  visit(e);
  return said.join(' ').trim();
}

bool _takesATap(Element e) {
  var found = false;
  void visit(Element x) {
    found =
        found ||
        switch (x.widget) {
          ButtonStyleButton() || SimpleWindowButton() => true,
          InkResponse(:final onTap) => onTap != null,
          GestureDetector(:final onTap) => onTap != null,
          // Held, not tapped: the mount's pad.
          Semantics(:final properties) => properties.button ?? false,
          _ => false,
        };
    if (!found) x.visitChildren(visit);
  }

  visit(e);
  return found;
}

/// Every button on the screen, by its key or its words, and what it is drawn
/// in (more than one where the same words stand twice).
Map<String, Set<String>> _buttons() {
  final out = <String, Set<String>>{};
  bool visit(Element e) {
    var inside = false;
    e.debugVisitOnstageChildren((c) => inside = visit(c) || inside);
    if (inside) return true;
    final id = switch (e.widget) {
      Widget(key: ValueKey<String>(:final value)) when _takesATap(e) => value,
      ButtonStyleButton() || SimpleWindowButton() => _wordsOf(e),
      _ => '',
    };
    if (id.isEmpty) return false;
    (out[id] ??= {}).add(_drawn(e));
    return true;
  }

  visit(WidgetsBinding.instance.rootElement!);
  return out;
}

Finder _key(String key) => find.byKey(Key(key));

/// One walk through the app, held one way.
class _Walk {
  _Walk(this.tester, this.shell, this.link, {required this.sideways});

  final WidgetTester tester;
  final ProviderContainer shell;
  final RigLink link;
  final bool sideways;

  /// The buttons of each state that [look] saw.
  final seen = <String, Map<String, Set<String>>>{};

  /// The other colours of each state.
  final loose = <String, Map<String, Set<String>>>{};

  /// The colours of each word, whatever it is under.
  final words = <String, Map<String, Set<String>>>{};

  /// The buttons without a visible edge.
  final edgeless = <String>{};

  /// Notes the buttons now on the screen. [has] are there both ways: without
  /// them the comparison would be of nothing.
  void look(String state, List<String> has) {
    seen[state] = _buttons();
    loose[state] = _loose();
    words[state] = _words();
    edgeless.addAll([
      for (final b in _edgeless())
        '$state, ${sideways ? 'sideways' : 'upright'}: $b',
    ]);
    expect(
      seen[state]!.keys,
      containsAll(has),
      reason: '$state, ${sideways ? 'sideways' : 'upright'}',
    );
  }

  bool shows(String key) => _key(key).evaluate().isNotEmpty;

  Future<void> tap(String key) async {
    expect(_key(key), findsWidgets, reason: key);
    await tester.ensureVisible(_key(key).first);
    await tester.pump();
    await tester.tap(_key(key).first);
    await settle(tester);
  }

  /// For a step that only one layout has.
  Future<void> tapIfThere(String key) async {
    if (shows(key)) await tap(key);
  }

  /// A mode's panel, from the menu.
  Future<void> open(String mode) async {
    await tapInPhoneMenu(tester, 'companion-section-$mode');
    await settle(tester);
    if (!shows('phone-sheet')) await tap('simple-settings');
  }

  /// A device's window.
  Future<void> device(String id) async {
    shell.read(selectedSettingsPanelProvider.notifier).select('eq.$id');
    shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
    await settle(tester);
  }

  Future<void> pick(PlanetariumSelection target) async {
    shell.read(planetariumSelectionProvider.notifier).set(target);
    await settle(tester);
  }

  /// Plan's options, for a target framed at 35 degrees.
  Future<void> framed() async {
    await pick(_orion);
    shell
        .read(planFramingProvider.notifier)
        .set(
          const PlanFraming(
            on: true,
            raDeg: 83.8,
            decDeg: -5.39,
            rotationDeg: 35,
            name: 'Orion Nebula',
          ),
        );
    await open('plan');
    if (!shows('simple-run-rotate')) await tap('simple-run-options');
  }

  /// Plan's Rotate camera, for that target.
  Future<void> rotateCamera() async {
    await framed();
    await tap('simple-run-rotate');
  }
}

/// Makes the walk [steps] upright and sideways, and names every button that
/// changed its colour on the way.
void _same(
  String what,
  Future<void> Function(_Walk w) steps, {
  Map<String, Object?> rig = const {},
  List<Object> Function()? overrides,
  bool rigSetup = false,
}) {
  for (final (device, (upright, sideways)) in const [
    ('phone', _phone),
    ('tablet', _tablet),
  ]) {
    testWidgets(
      'on a $device the buttons of $what have the same colours upright and sideways',
      (tester) async {
        Future<_Walk> walk(Size size) async {
          final link = RigLink();
          final shell = await showLook(
            tester,
            device == 'phone' ? Look.phone : Look.simple,
            FakeRig({..._quiet, ...rig}),
            size: size,
            platform: TargetPlatform.iOS,
            socket: link.call,
            overrides: overrides?.call() ?? const [],
            rigSetup: rigSetup,
          );
          await settle(tester);
          final w = _Walk(tester, shell, link, sideways: size == sideways);
          await steps(w);
          await closeLook(tester, shell);
          return w;
        }

        final (up, side) = (await walk(upright), await walk(sideways));
        final wrong = <String>{
          for (final MapEntry(key: state, value: buttons) in up.seen.entries)
            for (final MapEntry(key: id, value: drawn) in buttons.entries)
              if (!_anotherControl.contains(id) && !_noButton.contains(id))
                if (side.seen[state]?[id] case final other?)
                  if (!setEquals(drawn, other))
                    '$state: "$id" is ${drawn.join(' and ')} upright, '
                        '${other.join(' and ')} sideways',
        };
        final other = <String>{
          for (final MapEntry(key: state, value: all) in up.loose.entries)
            for (final MapEntry(key: id, value: drawn) in all.entries)
              if (!_anotherControl.contains(id.split(':').first) &&
                  !_anotherPlace.any((said) => id.endsWith('"$said"')))
                if (side.loose[state]?[id] case final other?)
                if (!setEquals(drawn, other))
                  '$state: $id is ${drawn.join(' and ')} upright, '
                      '${other.join(' and ')} sideways',
        };
        // A word that is under one key upright and under another sideways.
        for (final MapEntry(key: state, value: all) in up.words.entries) {
          for (final MapEntry(key: said, value: drawn) in all.entries) {
            if (side.words[state]?[said] case final other?
                when !_anotherPlace.contains(said) &&
                    drawn.length == 1 &&
                    other.length == 1 &&
                    drawn.single != other.single) {
              wrong.add('$state: "$said" is $drawn upright, $other sideways');
            }
          }
        }
        wrong.addAll({...other, ...up.edgeless, ...side.edgeless});
        expect(wrong.join('\n'), isEmpty);
      },
    );
  }
}

/// Of the buttons in the panel that [steps] open, [main] is blue and [quiet]
/// is not, both ways. [shutter]: upright the shutter does what [quiet] does.
void _oneBlue(
  String what,
  String main,
  String quiet,
  Future<void> Function(_Walk w) steps, {
  Map<String, Object?> rig = const {},
  SimpleRun plan = const SimpleRun(),
  List<Object> Function()? overrides,
  bool shutter = false,
}) {
  testWidgets(
    '$what has one blue button, the same one upright and sideways',
    (tester) async {
      for (final size in [_phone.$1, _phone.$2]) {
        final link = RigLink();
        final shell = await showLook(
          tester,
          Look.phone,
          FakeRig({..._quiet, ...rig}),
          size: size,
          socket: link.call,
          overrides: (overrides ?? _plan(plan))(),
        );
        final w = _Walk(tester, shell, link, sideways: size == _phone.$2);
        await steps(w);
        w.look('the panel', [main, if (!shutter || w.sideways) quiet]);
        final fills = {
          for (final id in [main, quiet, 'preflight-skip'])
            id: w.seen['the panel']![id]?.single.split(',').first,
        };
        final blue = 'fill ${_name(AraColors.selectionBg)}';
        expect(
          {
            for (final MapEntry(key: id, value: fill) in fills.entries)
              if (fill == blue) id,
          },
          {main},
          reason: '$size $fills',
        );
        expect(
          fills.values,
          isNot(contains('fill ${_name(AraColors.accentConnected)}')),
          reason: '$size',
        );
        await closeLook(tester, shell);
      }
    },
  );
}

Map<String, Object?> _guider(String state, {bool ready = false}) => {
  '/api/v1/equipment/guider': {
    'device_id': 'd',
    'state': 'connected',
    'name': 'OpenAstro Guider',
    'runtime': {'state': state},
  },
  '/api/v1/equipment/guider/live/calibration': <String, Object?>{},
  '/api/v1/equipment/guider/live/assistant': <String, Object?>{},
  if (ready)
    '/api/v1/equipment/guider/tuning': {
      'state': 'idle',
      'assistant_needed': false,
      'ready_tonight': true,
      'now': <String, Object?>{},
    },
};

/// The Guiding step as [tune] says, with a spot to go to.
Map<String, Object?> _tuning(Map<String, Object?> tune) => {
  '/api/v1/equipment/guider/tuning': {
    ...rigAnswers()['/api/v1/equipment/guider/tuning']! as Map<String, Object?>,
    ...tune,
  },
};

/// Nothing runs.
final _quiet = <String, Object?>{
  '/api/v1/autofocus/state': {'state': 'idle'},
  '/api/v1/equipment/polaralign/status': {'state': 'idle'},
  '/api/v1/equipment/polaralign/frame.jpg': onePixel,
  '/api/v1/profile/filter-set': {
    'filters': [
      {'name': 'L', 'kind': 'l', 'bandwidth_nm': 300},
      {'name': 'R', 'kind': 'r', 'bandwidth_nm': 100},
    ],
  },
  ..._guider('stopped'),
};

/// [device]'s answer with another [runtime].
Map<String, Object?> _with(String device, Map<String, Object?> runtime) {
  final path = '/api/v1/equipment/$device';
  final was = rigAnswers()[path]! as Map<String, Object?>;
  return {
    path: {
      ...was,
      'runtime': {...was['runtime']! as Map<String, Object?>, ...runtime},
    },
  };
}

const _planRunning = <String, Object?>{
  '/api/v1/sequences': {
    'items': [
      {'id': 'run', 'name': 'Horsehead', 'current_run_state': 'running'},
    ],
    'has_more': false,
  },
  '/api/v1/sequences/run/state': {
    'sequence_id': 'run',
    'run_id': 'x',
    'state': 'running',
  },
};

const _orion = PlanetariumSelection(
  name: 'Orion Nebula',
  kind: 'Nebula',
  raHours: 5.6,
  decDeg: -5.4,
  raJ2000Hours: 5.588,
  decJ2000Deg: -5.39,
  altDeg: 37,
  maxAltDeg: 44,
  designations: ['M 42'],
);

/// Up all night at the fake rig's place.
const _polaris = PlanetariumSelection(
  name: 'Polaris',
  kind: 'Star',
  raHours: 3,
  decDeg: 89.3,
  raJ2000Hours: 2.53,
  decJ2000Deg: 89.26,
  altDeg: 41,
  maxAltDeg: 41.7,
);

/// The plan as given: the rig here has none to read.
class _Run extends SimpleRunNotifier {
  _Run(this.plan);
  final SimpleRun plan;

  @override
  SimpleRun build() {
    super.build();
    return plan;
  }

  @override
  Future<void> readFromRig({bool openWaiting = true}) async {}
}

/// Whether the night is focused, as the walk says.
class _Focused extends Notifier<SetupStepState> {
  @override
  SetupStepState build() => SetupStepState.pending;

  void done() => state = SetupStepState.done;
}

final _focused = NotifierProvider<_Focused, SetupStepState>(_Focused.new);

/// A mount on a permanent pier: no polar alignment.
class _Pier extends SimplePermanentPierController {
  @override
  Future<bool> build() async => true;
}

class _RunState extends SequenceRunStateNotifier {
  _RunState(this.run);
  final SequenceRunStateInfo run;

  @override
  Future<SequenceRunStateInfo?> build() async => run;
}

SimpleRun _queue({bool started = false}) => SimpleRun(
  sequenceId: 'night',
  started: started,
  targets: const [
    SimpleTarget(
      name: 'Orion Nebula',
      tag: 'M42',
      raDeg: 83.8,
      decDeg: -5.39,
      steps: [
        FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 90),
      ],
    ),
    SimpleTarget(
      name: 'Pleiades',
      tag: 'M45',
      raDeg: 56.8,
      decDeg: 24.1,
      steps: [
        FilterPlanStep(filterName: 'L', exposureSeconds: 120, frameCount: 60),
      ],
    ),
  ],
);

/// Plan with [plan] in it, and its run in [state].
List<Object> Function() _plan([
  SimpleRun plan = const SimpleRun(),
  SequenceRunState? state,
]) =>
    () => [
      simpleRunProvider.overrideWith(() => _Run(plan)),
      if (state != null)
        sequenceRunStateProvider.overrideWith(
          () => _RunState(
            SequenceRunStateInfo(
              sequenceId: 'night',
              runId: 'r',
              state: state,
              framesCaptured: 43,
              estimatedRemainingSeconds: 5640,
              currentTargetName: 'Orion Nebula',
              currentBlockName: state.isActive ? 'Orion Nebula' : null,
              startedUtc: DateTime.now().toUtc().subtract(
                const Duration(hours: 3),
              ),
              completedUtc: state.isActive ? null : DateTime.now().toUtc(),
            ),
          ),
        ),
    ];

/// A night whose [filters] have so many flats each, with a camera's library
/// and the guide camera's files.
Map<String, Object?> _calibration(Map<String, int> filters) {
  final day = DateTime.now()
      .toUtc()
      .subtract(const Duration(hours: 2))
      .toIso8601String();
  final night = {
    'id': 'night',
    'target_name': 'Orion Nebula',
    'session_start_utc': day,
    'session_end_utc': day,
    'light_frame_count': 90,
    'matching_flats_available': !filters.containsValue(0),
    'filters_used': [
      for (final MapEntry(key: name, value: flats) in filters.entries)
        {
          'filter_name': name,
          'light_frame_count': 30,
          'matching_flat_frames': flats,
          if (flats > 0) 'matching_flats_newest_utc': day,
        },
    ],
  };
  return {
    '/api/v1/calibration/sessions': {
      'items': [night],
      'has_more': false,
    },
    '/api/v1/calibration/sessions/night': night,
    '/api/v1/calibration/dark-library/status': {
      'status': 'idle',
      'camera': 'ASI2600MC',
      'entries': [
        {
          'id': 'd',
          'exposure_seconds': 60,
          'gain': 100,
          'temperature_c': -10,
          'frame_count': 30,
          'captured_utc': day,
        },
      ],
      'bias_entries': <Object?>[],
    },
    '/api/v1/equipment/guider/darklibrary/status': {
      'connected': true,
      'status': {
        'dark_library_exists': true,
        'defect_map_exists': true,
        'dark_library_loaded': true,
        'defect_map_loaded': false,
      },
    },
  };
}

/// Focus by hand with a mask on: a reading, and a picked star.
final _mask = <String, Object?>{
  '/api/v1/bahtinov-focus/state': {
    'active': true,
    'state': 'running',
    'exposure_sec': 2,
    'seq': 3,
    'has_frame': true,
    'frame_seq': 3,
    'frame_width': 4000,
    'frame_height': 4000,
    'steady': {'detected': true, 'offset_px': 0.1, 'within_zone': true},
    'latest': {'detected': true, 'offset_px': 0.1, 'within_zone': true},
    'frame_crop': {'left': 1000, 'top': 2000, 'size': 400},
    'pick_x': 1200,
    'pick_y': 2200,
  },
  '/api/v1/bahtinov-focus/frame': onePixel,
};

/// A measured offset that waits for Save or Discard.
const _offsets = <String, Object?>{
  '/api/v1/equipment/filterwheel/offsets/calibration': {
    'state': 'complete',
    'reference_position': 0,
    'drift_checked': true,
    'filters': [
      {
        'position': 0,
        'name': 'L',
        'status': 'measured',
        'offset': 0,
        'r_squared': 0.98,
        'previous_offset': 0,
      },
      {
        'position': 1,
        'name': 'R',
        'status': 'measured',
        'offset': 12,
        'r_squared': 0.98,
        'previous_offset': 0,
      },
    ],
  },
};

/// The readout of a camera turned by hand, in [state]; [solved] once a frame
/// says how far there is to turn.
Map<String, Object?> _rotate(
  String state, {
  bool solved = false,
  String mode = 'loop',
}) => {
  '/api/v1/equipment/rotator': {
    'device_id': 'd',
    'name': 'Rotator',
    'state': 'disconnected',
  },
  '/api/v1/rotation-assist/state': {
    'active': state == 'running',
    'state': state,
    'mode': mode,
    'target_position_angle_deg': 35,
    'tolerance_deg': 1,
    'default_exposure_seconds': 4,
    'exposure_seconds': 4,
    'auto_binning': 2,
    'max_binning': 4,
    'seq': 1,
    if (solved)
      'latest': {
        'seq': 1,
        'solved_position_angle_deg': 23.0,
        'delta_deg': 12.0,
      },
  },
};

Map<String, Object?> _aligner({bool moving = false}) => {
  '/api/v1/equipment/polaraligner': {
    'present': true,
    'carrier': 'switch',
    'name': 'Polar base',
    'drivable': true,
    'moving': moving,
  },
};

/// A polar alignment up to its live readings.
const _lostCamera = {
  '/api/v1/equipment/camera': {
    'device_id': 'd',
    'name': 'ASI2600MC',
    'state': 'disconnected',
  },
};

/// Settings › Devices, where the camera's Remove asks.
Future<void> _askRemove(_Walk w) async {
  await w.tester.tap(find.byIcon(Icons.settings_outlined).first);
  await settle(w.tester);
  await w.tap('simple-menu-nav-Devices');
  await w.tap('simple-gear-camera-more');
  await w.tap('simple-gear-camera-remove');
}

Future<void> _turnTheBolts(_Walk w, {String? caution}) async {
  w.link.send('polar_align.started', {
    'state': 'seeding',
    'stage': 'align',
    'camera': 'guide',
  });
  await settle(w.tester);
  await _reading(w, caution: caution);
}

Future<void> _reading(_Walk w, {String? caution}) async {
  w.link
    ..send('polar_align.frame_complete', {'frame_id': '1', 'solved': true})
    ..send('polar_align.progress', {
      'iteration': 1,
      'total_error_arcmin': 7.3,
      'altitude_error_arcmin': 6.2,
      'azimuth_error_arcmin': -3.8,
      'live_samples': 2,
      'readout_caution': ?caution,
    });
  await settle(w.tester);
}

void main() {
  setUpAll(prepareLooks);

  _same('Preview and Info', (w) async {
    await w.tap('simple-settings');
    w.look('Preview', ['simple-exposure', 'simple-offset-binning']);
    await tapInPhoneMenu(w.tester, 'simple-info');
    w.look('Info', ['simple-solve-frame']);
  });

  _same('Focus', (w) async {
    await w.open('focus');
    w.look('Auto', []);
    await w.tapIfThere('simple-focus-tools');
    await w.tap('simple-focus-tool-manual');
    w.look('Manual', ['simple-bahtinov-exposure-2']);
  });
  _same("Focus's mask and its question", (w) async {
    await w.open('focus');
    w.look('Manual', ['simple-bahtinov-finish', 'simple-bahtinov-whole-frame']);
    await w.tap('simple-bahtinov-finish');
    w.look('the question', ['Not yet', 'Mask removed']);
  }, rig: _mask);
  _same("Focus's offsets", (w) async {
    await w.open('focus');
    await w.tapIfThere('simple-focus-tools');
    await w.tapIfThere('simple-focus-tool-offsets');
    w.look('the results', ['simple-offsets-discard', 'simple-offsets-save']);
  }, rig: _offsets);

  _same('Polar align', (w) async {
    await w.open('polarAlign');
    w.look('not at Home', ['polar-align-home']);
    await _turnTheBolts(w);
    w.look('adjusting', ['simple-polar-done']);
    await _reading(w, caution: 'mount_shifted');
    w.look('shifted', ['polar-align-measure-again', 'simple-polar-done']);
    w.link.send('polar_align.checked', {
      'altitude_error_arcmin': 3.0,
      'azimuth_error_arcmin': 4.0,
      'total_error_arcmin': 5.0,
      'verdict': 'rough',
    });
    await settle(w.tester);
    w.look('the result', [
      'simple-polar-result-done',
      'simple-polar-adjust-again',
    ]);
  });
  _same(
    "Polar align's single frames",
    (w) async {
      await w.open('polarAlign');
      await _turnTheBolts(w);
      w.look('adjusting', ['simple-polar-capture', 'simple-polar-done']);
    },
    rig: {
      '/api/v1/profile/polar-align': {
        ...rigDefaults['polar-align']!,
        'loop_mode': 'single',
      },
    },
  );
  _same(
    'Polar align from Home, and where it starts',
    (w) async {
      await w.open('polarAlign');
      w.look('at Home', ['polar-align-start', 'polar-aligner-home']);
      await w.tap('polar-align-start');
      w.look('the pole star', ['simple-pole-star-yes', 'simple-pole-star-no']);
      await w.tap('simple-pole-star-no');
      w.look('point there', ['simple-pole-star-start']);
    },
    rig: {
      ..._aligner(),
      ..._with('telescope', {'at_home': true}),
    },
  );
  _same("the Polar Aligner's motors", (w) async {
    await w.open('polarAlign');
    await _turnTheBolts(w);
    for (final (state, button) in [
      ('moving', 'polar-aligner-stop'),
      ('stopped', 'polar-aligner-resume'),
    ]) {
      w.link.send('polar_align.correction', {
        'state': state,
        if (state == 'stopped') 'cause': 'stopped_by_user',
        'axis': 'azimuth',
        'arcmin': 3.8,
        'moves': 1,
      });
      await settle(w.tester);
      w.look(state, [button]);
    }
  }, rig: _aligner());

  _same('the Guider', (w) async {
    await w.open('guide');
    w.look('not ready', ['guiding-step-start', 'simple-guide-expert-settings']);
    await w.tap('simple-guider-tab-tools');
    w.look('Tools', ['simple-guider-recalibrate']);
  });
  for (final (name, tune, buttons) in const [
    (
      'without guide darks',
      {'ready_tonight': false, 'darks_missing': true},
      ['guiding-step-darks', 'guiding-step-start'],
    ),
    (
      'while its step runs',
      {'state': 'calibrating', 'part': 2, 'ready_tonight': false},
      ['guiding-step-stop'],
    ),
  ]) {
    _same('the Guider $name', (w) async {
      await w.open('guide');
      w.look('its panel', buttons);
    }, rig: _tuning(tune));
  }
  _same('the Guider while it guides', (w) async {
    await w.open('guide');
    w.look('Guide', ['simple-guide-expert-settings']);
    await w.tap('simple-guider-tab-tools');
    w.look('Tools', ['simple-guider-recalibrate']);
  }, rig: _guider('guiding', ready: true));

  _same('Plan with a new target', (w) async {
    await w.pick(_orion);
    await w.open('plan');
    w.look('new', [
      'simple-run-queue',
      'simple-run-start',
      'simple-run-find',
      'simple-night-plan-open',
    ]);
    if (!w.shows('simple-run-coordinates')) await w.tap('simple-run-find');
    await w.tap('simple-run-coordinates');
    w.look('coordinates', [
      'simple-run-coordinates-cancel',
      'simple-run-coordinates-use',
    ]);
  }, overrides: _plan());
  _same("Plan's options with a framing", (w) async {
    await w.framed();
    w.look('options', ['simple-run-rotate', 'simple-run-framing-clear']);
  }, rig: _rotate('idle'), overrides: _plan());
  for (final (name, rig, button) in [
    ('', _rotate('idle'), 'rotation-assist-start'),
    (
      ' with a solved frame',
      _rotate('running', solved: true),
      'rotation-assist-stop',
    ),
  ]) {
    _same('Rotate camera$name', (w) async {
      await w.rotateCamera();
      w.look('its panel', [button, 'rotation-assist-done']);
    }, rig: rig, overrides: _plan());
  }
  _same('Plan without a target', (w) async {
    await w.open('plan');
    w.look('empty', ['simple-run-queue', 'simple-run-start']);
    await w.tap('simple-night-plan-open');
    w.look('the Night plan', [
      'simple-night-plan-cancel',
      'simple-night-plan-add',
      'simple-night-plan-from',
    ]);
  }, overrides: _plan());
  for (final (name, state) in const [
    ('a running plan', SequenceRunState.running),
    ('a paused plan', SequenceRunState.paused),
  ]) {
    _same(name, (w) async {
      await w.open('plan');
      w.look('its panel', [
        'simple-run-add',
        'simple-run-stop',
        'simple-run-skip',
      ]);
      await w.tap('simple-run-stop');
      w.look('Stop plan asks', [
        'simple-run-stop-keep',
        'simple-run-stop-confirm',
      ]);
      await w.tap('simple-run-stop-keep');
      await w.tap('simple-run-skip');
      w.look('Skip asks', ['simple-run-skip-keep', 'simple-run-skip-confirm']);
      if (w.sideways) await w.tap('simple-run-queue-open');
      await w.tap('simple-run-edit-1');
      w.look("a target's edit", ['simple-run-save', 'Cancel']);
    }, overrides: _plan(_queue(started: true), state));
  }
  _same(
    'Night done',
    (w) async {
      await w.open('plan');
      w.look('its panel', ['simple-run-new-plan']);
    },
    overrides: _plan(_queue(started: true), SequenceRunState.completed),
    rig: _calibration({'L': 0}),
  );

  _same("Preflight's steps", (w) async {
    await w.pick(_orion);
    await w.open('preflight');
    w.look('Plan', ['simple-run-queue', 'simple-run-start', 'preflight-skip']);
    for (final step in [
      SimplePreflightStep.focus,
      SimplePreflightStep.polarAlign,
      SimplePreflightStep.guide,
    ]) {
      while (w.shell.read(simplePreflightProvider) != step) {
        await w.tap('preflight-skip');
      }
      w.look(step.name, [
        'preflight-skip',
        if (step == SimplePreflightStep.guide) 'simple-guide-preflight-done',
      ]);
    }
  }, overrides: _plan(_queue()));
  _same("Preflight's first step without a queue", (w) async {
    await w.pick(_orion);
    await w.open('preflight');
    w.look('Plan', ['simple-run-queue', 'simple-run-start', 'preflight-skip']);
  }, overrides: _plan());

  for (final (name, filters, flats) in const [
    ('missing flats', {'L': 30, 'Ha': 0}, 'simple-calibration-shoot-flats'),
    ('all its flats', {'L': 30}, 'simple-calibration-reshoot-flats'),
  ]) {
    _same('Calibration with $name', (w) async {
      w.shell.read(simpleRunPlanProvider.notifier).load(const [
        FilterPlanStep(filterName: 'L', exposureSeconds: 180, frameCount: 9),
      ]);
      await w.open('calibration');
      w.look('Flats', [flats]);
      await w.tap('simple-calibration-tab-darks');
      w.look('Darks & bias', [
        'simple-calibration-build-library',
        'simple-calibration-queue-library',
      ]);
      await w.tap('simple-calibration-tab-guide');
      w.look('Guide Camera', [
        'simple-calibration-guide-build-darks',
        'simple-calibration-guide-delete-darks',
      ]);
      await w.tap('simple-calibration-guide-delete-darks');
      w.look('Delete asks', [
        'simple-calibration-guide-delete-darks-ask-confirm',
      ]);
    }, rig: _calibration(filters));
  }

  Future<void> focusLast(_Walk w) async {
    await w.open('preflight');
    while (w.shell.read(simplePreflightProvider) !=
        SimplePreflightStep.focus) {
      await w.tap('preflight-skip');
    }
    w.shell.read(_focused.notifier).done();
    await settle(w.tester);
  }

  List<Object> onAPier() => [
    ..._plan(_queue())(),
    simplePermanentPierProvider.overrideWith(_Pier.new),
    nightFocusStateProvider.overrideWith((ref) => ref.watch(_focused)),
  ];
  _same(
    "Preflight's Focus as the last step",
    (w) async {
      await focusLast(w);
      w.look('Focus', ['simple-focus-preflight-done', 'preflight-skip']);
    },
    rig: _guider('guiding', ready: true),
    overrides: onAPier,
  );
  _oneBlue(
    "Preflight's Focus as the last step",
    'simple-focus-preflight-done',
    'simple-focus-go',
    focusLast,
    rig: _guider('guiding', ready: true),
    overrides: onAPier,
    shutter: true,
  );
  _oneBlue(
    "Preflight's Focus as the last step with a mask on",
    'simple-bahtinov-finish',
    'simple-focus-preflight-done',
    focusLast,
    rig: {..._guider('guiding', ready: true), ..._mask},
    overrides: onAPier,
  );
  _same(
    "Calibration when the Guider's files can't be read",
    (w) async {
      await w.open('calibration');
      await w.tap('simple-calibration-tab-guide');
      w.look('Guide Camera', ['simple-calibration-guide-retry']);
    },
    rig: {
      ..._calibration(const {'L': 30}),
      '/api/v1/equipment/guider/darklibrary/status': {'connected': false},
    },
  );

  for (final (device, buttons, withTarget) in const [
    (
      'mount',
      ['simple-mount-pad-home', 'simple-mount-pad-ne', 'simple-mount-check'],
      null,
    ),
    ('focuser', ['simple-focuser-autofocus'], null),
    ('rotator', ['simple-rotator-sync'], 'simple-rotator-sync'),
    ('dome', ['simple-dome-park', 'simple-dome-home'], 'simple-dome-hub'),
    ('guider', ['simple-guider-advanced'], null),
    ('camera', <String>[], null),
    ('filterwheel', <String>[], null),
    ('flat', <String>[], null),
    ('switch', <String>[], null),
  ]) {
    _same('the $device window', (w) async {
      await w.device(device);
      w.look('open', buttons);
      if (withTarget == null) return;
      // A finger on the dial's rim turns it to a target.
      final dial = w.tester.getRect(_key('simple-$device-dial'));
      final finger = await w.tester.startGesture(
        dial.topCenter + const Offset(0, 14),
      );
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(12, 3));
        await w.tester.pump();
      }
      await finger.up();
      await settle(w.tester);
      w.look('with a target', [withTarget]);
    });
  }
  for (final (name, device, runtime, button) in const [
    ('a turning rotator', 'rotator', {'state': 'moving'}, 'simple-rotator-hub'),
    ('a turning dome', 'dome', {'state': 'slewing'}, 'simple-dome-hub'),
  ]) {
    _same(name, (w) async {
      await w.device(device);
      w.look('Stop', [button]);
    }, rig: _with(device, runtime));
  }
  for (final (device, press) in const [
    ('mount', 'simple-mount-pad-home'),
    ('dome', 'simple-dome-park'),
  ]) {
    _same("the $device window's question under a plan", (w) async {
      await w.device(device);
      await w.tap(press);
      w.look('it asks', []);
    }, rig: _planRunning);
  }

  _same('the Rig setup sheet', (w) async {
    w.look('open', ['simple-rig-setup-not-now']);
  }, rigSetup: true);

  for (final (page, has) in const [
    ('Rig', 'simple-help'),
    ('Optics', 'simple-rig-sensor'),
    ('Devices', 'simple-gear-camera-disconnect'),
  ]) {
    _same("Settings' $page", (w) async {
      await w.tester.tap(find.byIcon(Icons.settings_outlined).first);
      await settle(w.tester);
      w.look('open', ['simple-menu-nav-$page']);
      await w.tap('simple-menu-nav-$page');
      w.look('its page', [has]);
    });
  }

  _same('the power window', (w) async {
    await w.tap('shutdown-button');
    w.look('Shut down', [
      'shutdown-instead-restart',
      'shutdown-instead-keepOn',
      'shutdown-go',
    ]);
    await w.tap('shutdown-instead-restart');
    w.look('Restart', ['shutdown-instead-shutDown', 'shutdown-go']);
    await w.tap('shutdown-instead-keepOn');
    w.look('Keep the computer on', ['shutdown-instead-shutDown', 'shutdown-go']);
  });
  _same('the power window while the rig goes down', (w) async {
    await w.tap('shutdown-button');
    w.look('its steps', ['shutdown-cancel']);
  }, rig: {
    '/api/v1/end-night/status': {
      'state': 'running',
      'run_id': 'r1',
      'cancellable': true,
      'cancel_requested': false,
      'steps': [
        {'id': 'stop_sequence', 'state': 'running'},
      ],
      'host_actions': ['shut_down', 'restart'],
    },
  });
  _same('Stats', (w) async {
    await tapInPhoneMenu(w.tester, 'companion-section-stats');
    w.look('the page', ['stats-guide-stats']);
  }, rig: const {
    '/api/v1/stats/guiding-night': {
      'tuning_enabled': true,
      'measured_frames': 42,
    },
  });
  _same('Sky Album', (w) async {
    await tapInPhoneMenu(w.tester, 'companion-section-album');
    w.look('the page', ['album-catalogs', 'album-show']);
  });
  _same('the Image Library', (w) async {
    await tapInPhoneMenu(w.tester, 'simple-library');
    w.look('the page', ['library-search', 'library-refresh']);
  });

  _same("the sky's card", (w) async {
    await follow(
      w.tester,
      Look.phone,
      const Way(['#simple-sky'], shows: '#sky'),
    );
    await w.pick(_polaris);
    w.look('the object', ['simple-sky-goto', 'simple-sky-image-this']);
    await w.tap('simple-sky-goto');
    // The plan check waits at most a few seconds for the rig to say.
    await w.tester.pump(const Duration(seconds: 4));
    await settle(w.tester);
    w.look('it asks', ['simple-sky-goto-cancel', 'simple-sky-goto-move']);
    await w.tap('simple-sky-goto-move');
    w.look('on its way', ['simple-sky-goto-stop']);
  });

  _same('Monitor', (w) async {
    await tapInPhoneMenu(w.tester, 'companion-section-monitor');
    w.look('its tiles', ['simple-monitor-now']);
  });
  for (final (what, button) in [
    ("the bar's notices", 'simple-bell'),
    ("the bar's search", 'simple-search-button'),
    ("the bar's Ara mark", 'simple-ara-mark'),
    ("the bar's power button", 'shutdown-button'),
  ]) {
    _same(what, (w) async {
      await w.tap(button);
      w.look('open', [button]);
    });
  }
  _same("the bar's list of devices", (w) async {
    if (!w.shows('simple-gear-button')) return;
    await w.tap('simple-gear-button');
    w.look('open', ['simple-gear-button']);
  });
  _same('the Connect to your rig card', (w) async {
    w.link.drop();
    await w.tester.pump(const Duration(seconds: 5));
    await settle(w.tester);
    await w.shell
        .read(savedServersProvider.notifier)
        .add(const AraServer(hostname: 'other.test', port: 5555));
    await settle(w.tester);
    await w.tapIfThere('simple-rig-bar-connect');
    w.look('its rigs', ['simple-rig-card-connect-rig.test:5555']);
  });
  _same('a device that is not connected', (w) async {
    await _askRemove(w);
    w.look('Remove asks', ['simple-gear-camera-remove-confirm']);
  }, rig: _lostCamera);

  _same('Best', (w) async {
    await tapInPhoneMenu(w.tester, 'companion-section-best');
    w.look('the list', []);
    await w.tap('best-filter');
    w.look('its filters', ['best-type-galaxy', 'best-direction-n']);
  }, overrides: () => [bestTonight]);

  // Plan is where the two colours stood side by side: green and blue upright,
  // grey and blue sideways.
  for (final (name, plan, mode, main, quiet) in [
    (
      'a new target',
      const SimpleRun(),
      'plan',
      'simple-run-start',
      'simple-run-queue',
    ),
    (
      'a queue in Preflight',
      _queue(),
      'preflight',
      'simple-run-start',
      'simple-run-queue',
    ),
    // Preflight can only go on once something is in the queue.
    (
      'no queue in Preflight',
      const SimpleRun(),
      'preflight',
      'simple-run-queue',
      'simple-run-start',
    ),
  ]) {
    _oneBlue('Plan with $name', main, quiet, (w) async {
      await w.pick(_orion);
      await w.open(mode);
    }, plan: plan);
  }

  // Getting guiding ready comes first, where there is a spot to do it at.
  for (final (name, rig, main, quiet) in [
    (
      '',
      const <String, Object?>{},
      'guiding-step-start',
      'simple-guide-preflight-done',
    ),
    (
      ' without a spot in the sky',
      _tuning({'spot': null}),
      'simple-guide-preflight-done',
      'guiding-step-start',
    ),
  ]) {
    _oneBlue(
      "Preflight's Guide step$name",
      main,
      quiet,
      (w) async {
        await w.open('preflight');
        while (w.shell.read(simplePreflightProvider) !=
            SimplePreflightStep.guide) {
          await w.tap('preflight-skip');
        }
      },
      rig: rig,
      plan: _queue(),
    );
  }

  // Polar Align: the next step is the blue one, and what else is there is quiet.
  final single = {
    '/api/v1/profile/polar-align': {
      ...rigDefaults['polar-align']!,
      'loop_mode': 'single',
    },
  };
  for (final (name, rig, main, quiet, steps) in [
    (
      'with single frames',
      single,
      'simple-polar-done',
      'simple-polar-capture',
      _turnTheBolts,
    ),
    (
      'after the mount shifted',
      single,
      'polar-align-measure-again',
      'simple-polar-done',
      (_Walk w) async {
        await _turnTheBolts(w);
        await _reading(w, caution: 'mount_shifted');
      },
    ),
    (
      'after its motors were stopped',
      _aligner(),
      'polar-aligner-resume',
      'simple-polar-done',
      (_Walk w) async {
        await _turnTheBolts(w);
        w.link.send('polar_align.correction', {
          'state': 'stopped',
          'cause': 'stopped_by_user',
          'axis': 'azimuth',
          'arcmin': 3.8,
          'moves': 1,
        });
        await settle(w.tester);
      },
    ),
  ]) {
    _oneBlue('Polar Align $name', main, quiet, (w) async {
      await w.open('polarAlign');
      await steps(w);
    }, rig: rig);
  }

  final red =
      'fill ${_name(AraColors.emergencyStop)}, '
      'words ${_name(AraColors.onEmergencyStop)}, outline none';
  testWidgets('what takes a device away is red, upright and sideways', (
    tester,
  ) async {
    for (final size in [_phone.$1, _phone.$2]) {
      final shell = await showLook(
        tester,
        Look.phone,
        FakeRig({..._quiet, ..._lostCamera}),
        size: size,
      );
      final w = _Walk(tester, shell, RigLink(), sideways: size == _phone.$2);
      await _askRemove(w);
      expect(
        _drawn(_key('simple-gear-camera-remove-confirm').evaluate().single),
        red,
        reason: '$size',
      );
      await closeLook(tester, shell);
    }
  });

  for (final look in [Look.phone, Look.full]) {
    // Simple's are the card that they are sideways; Standard's keep an outline.
    testWidgets('${look.title}: the colours of a tile of Monitor', (
      tester,
    ) async {
      final shell = await showLook(
        tester,
        look,
        FakeRig(),
        size: look == Look.phone ? _phone.$1 : null,
      );
      if (look == Look.full) {
        await tester.tap(find.text('Monitor').hitTestable());
        await settle(tester);
      } else {
        await tapInPhoneMenu(tester, 'companion-section-monitor');
      }
      for (final tile in ['now', 'target']) {
        final p = _paint(_key('simple-monitor-$tile').evaluate().single);
        expect(
          (p.fill, p.outline),
          look == Look.full
              ? (AraColors.tileFill, AraColors.border)
              : (AraColors.bgPanel, null),
          reason: tile,
        );
      }
      await closeLook(tester, shell);
    });
  }

  testWidgets('the segments of a choice stand on the same grey everywhere', (
    tester,
  ) async {
    const options = [(1, 'One', 'one'), (2, 'Two', 'two')];
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SimpleSegments<int>(
              keyPrefix: 'a',
              options: options,
              selected: 1,
              onPick: (_) {},
            ),
            PhonePick<int>(
              keyPrefix: 'b',
              options: options,
              selected: 1,
              onPick: (_) {},
            ),
            PhonePick<int>.header(
              keyPrefix: 'c',
              options: options,
              selected: 1,
              onPick: (_) {},
            ),
            SideChoice<int>(
              id: 'd',
              label: 'Pick',
              options: options,
              selected: 1,
              onPick: (_) {},
            ),
          ],
        ),
      ),
    );
    for (final type in [SimpleSegments<int>, PhonePick<int>, SideChoice<int>]) {
      for (final e in find.byType(type).evaluate()) {
        expect(
          tester
              .widgetList<DecoratedBox>(
                find.descendant(
                  of: find.byWidget(e.widget),
                  matching: find.byType(DecoratedBox),
                ),
              )
              .map((d) => (d.decoration as BoxDecoration).color),
          contains(AraColors.tileFill),
          reason: '$type',
        );
      }
    }
  });

  testWidgets('a list to choose from has the colours of a choice of segments', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Material(
          child: Column(
            children: [
              PhoneRow(key: Key('on'), label: 'One', picked: true),
              PhoneRow(key: Key('off'), label: 'Two', picked: false),
            ],
          ),
        ),
      ),
    );
    final on = _paint(tester.element(find.byKey(const Key('on'))));
    expect((on.fill, on.ink), (AraColors.selectionBg, AraColors.selectionFg));
    final off = _paint(tester.element(find.byKey(const Key('off'))));
    expect((off.fill, off.ink), (null, AraColors.textSecondary));
  });

  for (final size in [_phone.$1, _phone.$2]) {
    testWidgets("the Guiding step's Stop is red on its card at $size", (
      tester,
    ) async {
      final shell = await showLook(
        tester,
        Look.phone,
        FakeRig({
          ..._quiet,
          ..._tuning({'state': 'calibrating', 'part': 2}),
        }),
        size: size,
      );
      final w = _Walk(tester, shell, RigLink(), sideways: size == _phone.$2);
      await w.open('guide');
      expect(_drawn(_key('guiding-step-stop').evaluate().single), red);
      await closeLook(tester, shell);
    });
  }

  // A frame has to say how far there is to turn before Done can check it.
  const start = 'rotation-assist-start';
  const frame = 'rotation-assist-take-frame';
  const done = 'rotation-assist-done';
  for (final (name, rig, main, quiet) in [
    ('before its first loop', _rotate('idle'), start, done),
    (
      'before its first single frame',
      _rotate('stopped', mode: 'single'),
      frame,
      done,
    ),
    (
      'while it loops',
      _rotate('running', solved: true),
      done,
      'rotation-assist-stop',
    ),
    ('after a loop', _rotate('stopped', solved: true), done, start),
    (
      'after a single frame',
      _rotate('stopped', solved: true, mode: 'single'),
      done,
      frame,
    ),
  ]) {
    _oneBlue(
      'Rotate camera $name',
      main,
      quiet,
      (w) => w.rotateCamera(),
      rig: rig,
    );
  }
}
