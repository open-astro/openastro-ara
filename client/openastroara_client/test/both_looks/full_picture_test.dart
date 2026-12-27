import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A tap on the picture leaves the picture, the messages and STOP. Held upright
/// too STOP does not move, and a hold of it outlasts the controls that go and
/// come around it (#1775). It does not fade with them.

const _phone = Size(390, 844);
const _stopRoute = '/api/v1/server/emergency-stop';

/// A night whose flats are missing: the shutter of Calibration has a caption.
const _noFlats = {
  'id': 'night',
  'target_name': 'Horsehead',
  'matching_flats_available': false,
  'matching_darks_available': true,
  'matching_bias_available': true,
};

/// Three lights in the Live Stack, which has a line at the foot of its picture.
const _stack = '/api/v1/equipment/camera/live-stack';
const _stacked = {
  'enabled': true,
  'stack_seq': 3,
  'lights_stacked': 3,
  'lights_unregistered': 1,
  'target_name': 'M31',
};

Finder _key(String key) => find.byKey(Key(key));

final _stop = find.byType(EmergencyStopButton).hitTestable();
final _hint = _key('simple-show-controls');

/// What only the controls have.
const _controls = [
  'companion-menu-button',
  'simple-sky',
  'simple-shutter',
  'simple-settings',
  'simple-bell',
];

/// How solid STOP is drawn: 0 when what stands around it has faded out.
double _solid(WidgetTester tester) => tester
    .widgetList<FadeTransition>(
      find.ancestor(of: _stop, matching: find.byType(FadeTransition)),
    )
    .fold(1.0, (seen, w) => seen * w.opacity.value);

/// STOP at [place], but for what doubles lose.
Matcher _isAt(Rect place) => rectMoreOrLessEquals(place, epsilon: 0.01);

String _at(Size s) => '${s.width.toInt()}x${s.height.toInt()}';

Future<ProviderContainer> _show(
  WidgetTester tester, {
  Size size = _phone,
  double text = 1,
  Locale locale = const Locale('en'),
  FakeRig? rig,
  RigLink? link,
}) async {
  final platform = tester.platformDispatcher
    ..textScaleFactorTestValue = text
    ..localesTestValue = [locale];
  addTearDown(platform.clearTextScaleFactorTestValue);
  addTearDown(platform.clearLocalesTestValue);
  final shell = await showLook(
    tester,
    Look.phone,
    rig ?? FakeRig(),
    size: size,
    socket: (link ?? RigLink()).call,
  );
  for (final m in shell.read(simpleMessagesProvider)) {
    shell.read(simpleMessagesProvider.notifier).dismiss(m.id);
  }
  await settle(tester);
  return shell;
}

/// A tap on the picture, clear of everything that may stand over it.
Future<void> _tapPicture(WidgetTester tester) async {
  await tester.tap(_key('simple-frame'));
  await settle(tester);
}

/// Opens [mode] from the menu and closes the panel it opens with.
Future<void> _mode(WidgetTester tester, String mode) async {
  await tapInPhoneMenu(tester, 'companion-section-$mode');
  if (_key('phone-sheet-close').hitTestable().evaluate().isNotEmpty) {
    await tester.tap(_key('phone-sheet-close').hitTestable());
    await settle(tester);
  }
}

/// STOP is held for as long as a stop takes; [then] happens under the finger.
/// The rig hears of it once.
Future<void> _hold(
  WidgetTester tester,
  FakeRig rig, [
  Future<void> Function()? then,
]) async {
  final finger = await tester.startGesture(tester.getCenter(_stop), pointer: 7);
  await tester.pump(const Duration(milliseconds: 300));
  await then?.call();
  expect(rig.told, isNot(contains(_stopRoute)), reason: 'not before its time');
  for (var i = 0; i < 25; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(rig.told.where((p) => p == _stopRoute), hasLength(1));
  await finger.up();
  await settle(tester);
}

/// The link drops, and an address is typed in the card that says so, over a
/// [keyboard] of that height.
Future<void> _typeAddress(WidgetTester tester, RigLink link, {required double keyboard}) async {
  link.drop();
  await settle(tester);
  await tester.pump(const Duration(seconds: 3));
  await settle(tester);
  final open = _key('simple-rig-card-address-open');
  await tester.ensureVisible(open);
  await settle(tester);
  await tester.tap(open);
  await settle(tester);
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard * tester.view.devicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  await settle(tester);
  await tester.enterText(_key('simple-rig-card-address'), '192.0.2.24');
  await settle(tester);
}

/// Whether [button] can be pressed, now or once its card is scrolled.
Future<bool> _inReach(WidgetTester tester, Finder button) async {
  final scroll = Scrollable.of(tester.element(button)).position;
  for (var at = 0.0; ; at += 10) {
    scroll.jumpTo(at.clamp(0, scroll.maxScrollExtent));
    await tester.pump();
    if (button.hitTestable().evaluate().isNotEmpty) return true;
    if (at >= scroll.maxScrollExtent) return false;
  }
}

void main() {
  setUpAll(prepareLooks);

  for (final size in const [Size(360, 780), _phone, Size(820, 1180)]) {
    for (final text in [1.0, 2.0]) {
      testWidgets(
        'upright at ${_at(size)} and text ${text}x the full picture keeps STOP in its place, and a 2 s hold sends one stop',
        (tester) async {
          final rig = FakeRig();
          final shell = await _show(tester, size: size, text: text, rig: rig);
          final before = tester.getRect(_stop);
          await _tapPicture(tester);
          expect(_hint, findsOneWidget, reason: 'the picture is full');
          expect(_stop, findsOneWidget);
          expect(tester.getRect(_stop), _isAt(before));
          await _hold(tester, rig);
          expect(tester.takeException(), isNull);
          await closeLook(tester, shell);
        },
      );
    }
  }

  testWidgets('upright a tap on the full picture brings the deck back, with STOP where it was', (tester) async {
    final shell = await _show(tester);
    final before = tester.getRect(_stop);
    await _tapPicture(tester);
    for (final key in _controls) {
      expect(_key(key).hitTestable(), findsNothing, reason: key);
    }
    expect(find.text('Tap the picture for the controls'), findsOneWidget);
    await _tapPicture(tester);
    for (final key in _controls) {
      expect(_key(key).hitTestable(), findsOneWidget, reason: key);
    }
    expect(_hint, findsNothing);
    expect(_stop, findsOneWidget);
    expect(tester.getRect(_stop), _isAt(before));
    await closeLook(tester, shell);
  });

  for (final (what, full) in [('come back over', true), ('leave for', false)]) {
    testWidgets('upright a hold of STOP goes on when the controls $what the full picture', (tester) async {
      final rig = FakeRig();
      final shell = await _show(tester, rig: rig);
      if (full) await _tapPicture(tester);
      expect(_hint, full ? findsOneWidget : findsNothing);
      await _hold(tester, rig, () async {
        // A second finger, on the picture, which waits for a second tap first.
        await tester.tapAt(const Offset(195, 400), pointer: 9);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(_hint, full ? findsNothing : findsOneWidget);
        expect(find.text('HOLD'), findsOneWidget);
      });
      await closeLook(tester, shell);
    });
  }

  for (final size in [_phone, _phone.flipped]) {
    testWidgets('at ${_at(size)} STOP is never faded while the controls go and come', (tester) async {
      final shell = await _show(tester, size: size);
      final deck = _key(size == _phone ? 'companion-deck' : 'companion-side-bar');
      double controls() => tester
          .widgetList<FadeTransition>(find.ancestor(of: deck, matching: find.byType(FadeTransition)))
          .fold(1.0, (seen, w) => seen * w.opacity.value);
      for (final goes in [true, false]) {
        await tester.tap(_key('simple-frame'));
        final seen = <double>[];
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 40));
          seen.add(controls());
          expect(_stop, findsOneWidget);
          expect(_solid(tester), 1, reason: 'the controls ${goes ? 'go' : 'come'}: $seen');
        }
        expect(seen.any((o) => o > 0.1 && o < 0.9), isTrue, reason: 'the controls fade: $seen');
        expect(seen.last, goes ? 0 : 1);
      }
      await closeLook(tester, shell);
    });
  }

  for (final text in [1.0, 2.0]) {
    testWidgets('upright at text ${text}x the caption under the shutter of Calibration does not move STOP', (tester) async {
      final shell = await _show(
        tester,
        text: text,
        rig: FakeRig({
          '/api/v1/calibration/sessions': {
            'items': [_noFlats],
            'has_more': false,
          },
          '/api/v1/calibration/sessions/night': _noFlats,
        }),
      );
      final before = tester.getRect(_stop);
      await _mode(tester, 'calibration');
      expect(
        _key('simple-calibration-shutter-caption').hitTestable(),
        findsOneWidget,
        reason: 'the deck is higher here',
      );
      expect(tester.getRect(_stop), _isAt(before), reason: 'on the deck');
      await _tapPicture(tester);
      expect(_hint, findsOneWidget);
      expect(tester.getRect(_stop), _isAt(before), reason: 'over the full picture');
      await closeLook(tester, shell);
    });
  }

  for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
    for (final text in [1.0, 2.0]) {
      testWidgets('in $locale at text ${text}x what stands over the full picture keeps clear of STOP and of each other', (tester) async {
        for (final size in const [
          Size(360, 640),
          _phone,
          Size(820, 1180),
          Size(667, 375),
          Size(844, 390),
        ]) {
          final link = RigLink();
          final shell = await _show(
            tester,
            size: size,
            text: text,
            locale: locale,
            link: link,
            rig: FakeRig({_stack: _stacked, '$_stack/frame': onePixel}),
          );
          Rect clear(Finder what, String why) {
            expect(what, findsOneWidget, reason: '$why at ${_at(size)}');
            final at = tester.getRect(what);
            expect(
              at.overlaps(tester.getRect(_stop)),
              isFalse,
              reason: '$why at ${_at(size)}: $at, ${tester.getRect(_stop)}',
            );
            expect((Offset.zero & size).contains(at.topLeft), isTrue, reason: '$why at ${_at(size)}: $at');
            expect(at.right <= size.width && at.bottom <= size.height, isTrue, reason: '$why at ${_at(size)}: $at');
            return at;
          }

          await _mode(tester, 'plan');
          await _tapPicture(tester);
          final hint = clear(_hint, 'the hint');
          final stack = clear(_key('simple-live-stack-readout'), "the Live Stack's line");
          expect(stack.overlaps(hint), isFalse, reason: '${_at(size)}: $stack, $hint');

          shell.read(simpleMessagesProvider.notifier).show(
            SimpleMessageKind.error,
            'The guide star was lost and the run is paused until it is back',
            detail: 'Clouds or a loose cable can do this. Look at the guide camera.',
          );
          await settle(tester);
          final said = clear(find.textContaining('The guide star was lost'), 'a message');
          expect(said.overlaps(hint), isFalse, reason: _at(size));
          for (final m in shell.read(simpleMessagesProvider)) {
            shell.read(simpleMessagesProvider.notifier).dismiss(m.id);
          }

          link.drop();
          await settle(tester);
          await tester.pump(const Duration(seconds: 3));
          await settle(tester);
          final card = clear(_key('simple-rig-card'), 'the card of a lost rig');
          expect(card.overlaps(clear(_hint, 'the hint')), isFalse, reason: _at(size));

          // An address typed in it: the keyboard leaves a phone no room for the
          // words at the foot too. They are back when it has gone.
          final open = _key('simple-rig-card-address-open');
          await tester.ensureVisible(open);
          await settle(tester);
          await tester.tap(open);
          await settle(tester);
          tester.view.viewInsets = FakeViewPadding(bottom: 200 * tester.view.devicePixelRatio);
          addTearDown(tester.view.resetViewInsets);
          await settle(tester);
          await tester.enterText(_key('simple-rig-card-address'), '192.0.2.24');
          await settle(tester);
          final typed = clear(_key('simple-rig-card'), 'the card that is typed in');
          for (final foot in [_hint, _key('simple-live-stack-readout')]) {
            if (foot.evaluate().isEmpty) continue;
            final at = tester.getRect(foot);
            expect(at.overlaps(typed), isFalse, reason: 'typing at ${_at(size)}: $at over $typed');
          }
          tester.view.resetViewInsets();
          await settle(tester);
          clear(_hint, 'the hint after the keyboard');
          expect(tester.takeException(), isNull);
          await closeLook(tester, shell);
        }
      });
    }
  }

  for (final text in [1.0, 2.0]) {
    testWidgets('at text ${text}x a message over the full picture does not cover the card of a lost rig', (tester) async {
      for (final size in const [
        Size(360, 640),
        _phone,
        Size(667, 375),
        Size(844, 390),
        Size(1024, 768),
      ]) {
        final link = RigLink();
        final shell = await _show(tester, size: size, text: text, link: link);
        await _tapPicture(tester);
        final messages = shell.read(simpleMessagesProvider.notifier)
          ..show(SimpleMessageKind.error, 'The disk is almost full');
        link.drop();
        await settle(tester);
        await tester.pump(const Duration(seconds: 3));
        await settle(tester);
        expect(_hint, findsOneWidget, reason: 'the picture is full');
        final said = tester.getRect(_key('simple-message-${shell.read(simpleMessagesProvider).single.id}'));
        final card = tester.getRect(_key('simple-rig-card'));
        expect(said.overlaps(card), isFalse, reason: '${_at(size)}: $said, $card');

        // Three can be more than the screen has room for: the card keeps some,
        // and its Reconnect is a scroll away at most.
        messages
          ..show(SimpleMessageKind.error, 'The camera does not answer')
          ..show(SimpleMessageKind.error, 'The mount does not answer');
        await settle(tester);
        final small = tester.getRect(_key('simple-rig-card'));
        expect(small.height, greaterThan(140), reason: '${_at(size)}: $small');
        expect(small.overlaps(tester.getRect(_hint)), isFalse, reason: _at(size));
        expect(small.overlaps(tester.getRect(_stop)), isFalse, reason: _at(size));
        expect(
          await _inReach(tester, _key('simple-rig-card-reconnect')),
          isTrue,
          reason: 'Reconnect at ${_at(size)}',
        );
        expect(tester.takeException(), isNull);
        await closeLook(tester, shell);
      }
    });

    testWidgets('at text ${text}x four messages over the full picture leave the buttons of a lost rig in reach', (tester) async {
      for (final size in const [Size(360, 640), _phone, Size(667, 375), Size(844, 390)]) {
        final link = RigLink();
        final shell = await _show(tester, size: size, text: text, link: link);
        await _tapPicture(tester);
        link.drop();
        await settle(tester);
        await tester.pump(const Duration(seconds: 3));
        await settle(tester);
        final messages = shell.read(simpleMessagesProvider.notifier);
        for (final device in ['camera', 'mount', 'focuser', 'guider']) {
          messages.show(SimpleMessageKind.error, 'The $device does not answer');
        }
        await settle(tester);
        expect(_hint, findsOneWidget, reason: 'the picture is full');
        for (final button in ['simple-rig-card-reconnect', 'simple-rig-card-address-open']) {
          expect(await _inReach(tester, _key(button)), isTrue, reason: '$button at ${_at(size)}');
        }
        // The first of them is a scroll away at most.
        for (final m in shell.read(simpleMessagesProvider)) {
          expect(await _inReach(tester, _key('simple-message-${m.id}')), isTrue, reason: '${m.title} at ${_at(size)}');
        }
        expect(tester.takeException(), isNull);
        await closeLook(tester, shell);
      }
    });

    testWidgets("at text ${text}x a message on a tablet leaves a rig's address that is typed over the full picture in reach", (tester) async {
      for (final (size, keyboard) in const [
        (Size(1024, 768), 398.0),
        (Size(1133, 744), 390.0),
        (Size(820, 1180), 337.0),
      ]) {
        final link = RigLink();
        final shell = await _show(tester, size: size, text: text, link: link);
        await _tapPicture(tester);
        await _typeAddress(tester, link, keyboard: keyboard);
        final typed = tester.getRect(_key('simple-rig-card'));

        final messages = shell.read(simpleMessagesProvider.notifier);
        for (final say in [
          () {},
          () => messages.show(SimpleMessageKind.error, 'The disk is almost full'),
          () => messages.show(
            SimpleMessageKind.error,
            'The guide star was lost and the run is paused until it is back',
            detail: 'Clouds or a loose cable can do this. Look at the guide camera.',
          ),
        ]) {
          say();
          await settle(tester);
          final why = '${_at(size)} with ${shell.read(simpleMessagesProvider).length} messages';
          // At once: nobody scrolls to what they type in.
          for (final key in ['simple-rig-card-address', 'simple-rig-card-address-connect']) {
            expect(_key(key).hitTestable(), findsOneWidget, reason: '$key at $why');
          }
          expect(tester.getRect(_key('simple-rig-card')), _isAt(typed), reason: why);
          expect(typed.overlaps(tester.getRect(_stop)), isFalse, reason: why);
        }
        expect(_hint, findsNothing, reason: 'its room is for the card at ${_at(size)}');

        tester.view.resetViewInsets();
        await settle(tester);
        expect(_hint, findsOneWidget, reason: 'the keyboard has gone at ${_at(size)}');
        expect(find.text('192.0.2.24'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await closeLook(tester, shell);
      }
    });
  }

  // A panel that the full picture hides is no panel in the card's way.
  for (final size in const [_phone, Size(1024, 768)]) {
    testWidgets("at ${_at(size)} a rig's address can be typed over the full picture after a mode was picked by its key", (tester) async {
      final link = RigLink();
      final shell = await _show(tester, size: size, link: link);
      await _tapPicture(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
      await settle(tester);
      expect(_hint, findsOneWidget, reason: 'the picture is still full');
      await _typeAddress(tester, link, keyboard: 300);
      for (final key in ['simple-rig-card-address', 'simple-rig-card-address-connect']) {
        expect(_key(key).hitTestable(), findsOneWidget, reason: key);
      }
      expect(find.text('192.0.2.24'), findsOneWidget);
      tester.view.resetViewInsets();
      await settle(tester);
      await closeLook(tester, shell);
    });
  }
}
