const _day = Duration(days: 1);

/// How long something that was done at [last] and is done once a day still
/// waits at [now]; zero when a day is over. By the distance alone, so a clock
/// that was set back does not stop it for longer.
Duration untilNextDay(DateTime? last, DateTime now) {
  if (last == null) return Duration.zero;
  final wait = _day - now.difference(last).abs();
  return wait.isNegative ? Duration.zero : wait;
}
