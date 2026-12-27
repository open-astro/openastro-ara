/// Why the rig does not trust the mount's reported position (#2070, #2173):
/// the `position_unverified_reason` of the telescope runtime and of the
/// `mount-position-unverified` refusal, decoded once here so no widget or
/// state file compares the wire token (ADR 0022 rule 5).
enum MountPoseReason {
  /// It reported Home as soon as it connected, as a mount without absolute
  /// encoders also does after a power cut, wherever it points.
  atHomeOnConnect('at_home_on_connect'),

  /// Its Dec moved more than 2° while it was disconnected.
  poseJumpOnReconnect('pose_jump_on_reconnect'),

  /// It started reporting Home with no move asked of it.
  atHomeWithoutCommand('at_home_without_command'),

  /// Its Dec jumped more than 2° with no move asked of it.
  poseJumpInSession('pose_jump_in_session'),

  /// Polar Align could not confirm the mount stopped.
  stopUnconfirmed('stop_unconfirmed'),

  /// Just connected: the first readings are still being checked.
  notReadYet('not_read_yet');

  const MountPoseReason(this.token);

  /// The wire spelling.
  final String token;

  /// The reason for [token]; null for none. A token this app does not know
  /// reads as a power-loss kind ([atHomeWithoutCommand]'s family): the
  /// question still asks, with the general line.
  static MountPoseReason? fromToken(Object? token) {
    if (token is! String) return null;
    for (final r in values) {
      if (r.token == token) return r;
    }
    return poseJumpInSession;
  }

  /// A completed Home trusts the position again by itself (no eye check):
  /// only the stop was in doubt, or the driver says its Home is a real
  /// home-sensor search. Mirrors the daemon's `HomeSearchMayTrust`.
  bool homeAloneTrusts({required bool homeIsSensorSearch}) =>
      homeIsSensorSearch || this == stopUnconfirmed;
}

/// Item L — asks the person "Is the mount at Home?" about [error] when it is
/// the mount-position-unverified refusal; true when the position is trusted
/// now and the refused action may go again. A state method that catches its
/// own errors takes one, so the widget that called it can ask.
typedef MountHomeAsk = Future<bool> Function(Object error);
