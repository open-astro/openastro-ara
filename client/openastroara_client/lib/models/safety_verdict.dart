/// What the safety monitor and the weather limits say together.
enum SafetyVerdictState {
  /// A source that watches gives no reading: it changes no alarm.
  unknown,
  safe,
  unsafe,

  /// The person took away the safety monitor and the weather limits.
  notWatched,
}

/// The rig's own verdict (`SafetyVerdictDto`), as of its last safety poll.
class SafetyVerdict {
  const SafetyVerdict(this.state, {this.reasons = const [], this.since});

  /// A state this app doesn't know is [SafetyVerdictState.unknown].
  factory SafetyVerdict.fromJson(Map<String, dynamic> json) => SafetyVerdict(
    switch (json['state']) {
      'safe' => SafetyVerdictState.safe,
      'unsafe' => SafetyVerdictState.unsafe,
      'notwatched' => SafetyVerdictState.notWatched,
      _ => SafetyVerdictState.unknown,
    },
    reasons: reasonsOf(json),
    since: sinceOf(json),
  );

  final SafetyVerdictState state;
  final List<String> reasons;

  /// When it turned unsafe, on the rig's clock. It names the spell of unsafe
  /// conditions: another time is another spell.
  final DateTime? since;

  /// Also in the payload of `safety.unsafe`.
  static List<String> reasonsOf(Map<String, dynamic> json) =>
      switch (json['reasons']) {
        final List<dynamic> reasons => [...reasons.whereType<String>()],
        _ => const [],
      };

  /// Also in the payload of `safety.unsafe`.
  static DateTime? sinceOf(Map<String, dynamic> json) =>
      switch (json['since']) {
        final String since => DateTime.tryParse(since)?.toUtc(),
        _ => null,
      };
}
