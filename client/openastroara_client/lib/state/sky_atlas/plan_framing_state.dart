import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../simple_mode_state.dart';

/// §36 — the planetarium page's framing box as Flutter last heard it: the
/// page owns the geometry (the dial, the frame centre that follows the view)
/// and posts a `framing` event over the loopback channel whenever it changes.
/// The Rotate camera panel reads the planned position angle from here.
class PlanFraming {
  /// The framing overlay is switched on in the page.
  final bool on;
  final double? raDeg;
  final double? decDeg;

  /// The dialed position angle, degrees east of north, in [0, 360).
  final double rotationDeg;
  final String name;

  /// J2000 degrees of the target the box was opened on, wherever the box is
  /// now; null when the page did not say.
  final double? targetRaDeg;
  final double? targetDecDeg;

  const PlanFraming({
    this.on = false,
    this.raDeg,
    this.decDeg,
    this.rotationDeg = 0,
    this.name = '',
    this.targetRaDeg,
    this.targetDecDeg,
  });

  static const none = PlanFraming();

  /// A target the readout can be aimed at: framing on, with a centre.
  bool get hasTarget => on && raDeg != null && decDeg != null;

  /// Parse the page's `framing` / `rotateCamera` event payload. Pure.
  static PlanFraming fromEvent(Map<String, Object?> event) {
    final rot = (event['rotationDeg'] as num?)?.toDouble() ?? 0;
    return PlanFraming(
      on: event['on'] as bool? ?? true,
      raDeg: (event['raDeg'] as num?)?.toDouble(),
      decDeg: (event['decDeg'] as num?)?.toDouble(),
      rotationDeg: rot.isFinite ? ((rot % 360) + 360) % 360 : 0,
      name: ((event['name'] as String?) ?? '').trim(),
      targetRaDeg: (event['targetRaDeg'] as num?)?.toDouble(),
      targetDecDeg: (event['targetDecDeg'] as num?)?.toDouble(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PlanFraming &&
      other.on == on &&
      other.raDeg == raDeg &&
      other.decDeg == decDeg &&
      other.rotationDeg == rotationDeg &&
      other.name == name &&
      other.targetRaDeg == targetRaDeg &&
      other.targetDecDeg == targetDecDeg;

  @override
  int get hashCode => Object.hash(
    on,
    raDeg,
    decDeg,
    rotationDeg,
    name,
    targetRaDeg,
    targetDecDeg,
  );
}

class PlanFramingNotifier extends Notifier<PlanFraming> {
  @override
  PlanFraming build() {
    // Switch look puts the box away, on the page too (setLook): until the page
    // has said so, the other look must not plan with it.
    ref.watch(simpleModeActiveProvider);
    return PlanFraming.none;
  }
  void set(PlanFraming f) => state = f;
}

final planFramingProvider = NotifierProvider<PlanFramingNotifier, PlanFraming>(
  PlanFramingNotifier.new,
);

/// The card the sky page has open ('frame', 'layers' or 'time'), null for none.
/// On an upright phone it stands where the app's own sheets do.
class SkyPageCardNotifier extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(simpleModeActiveProvider);
    return null;
  }

  void set(String? card) => state = card;
}

final skyPageCardProvider = NotifierProvider<SkyPageCardNotifier, String?>(
  SkyPageCardNotifier.new,
);

/// Counts the presses of the Framing card's Image this (an upright phone's): a
/// count, so a second press on the same target is a change the shell hears.
class SkyImageThisNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void press() => state++;
}

final skyImageThisProvider = NotifierProvider<SkyImageThisNotifier, int>(
  SkyImageThisNotifier.new,
);
