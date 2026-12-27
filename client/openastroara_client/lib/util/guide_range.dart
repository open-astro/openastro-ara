/// A stretch of a guiding session, its ends included.
typedef GuideRange = ({DateTime from, DateTime to});

/// How far one press moves an end of a [GuideRange]: a session takes no more
/// than some thirty presses from end to end.
Duration guideRangeStep(Duration session) => Duration(
  minutes: const [1, 2, 5, 10, 15, 30].firstWhere(
    (m) => session.inMinutes <= 30 * m,
    orElse: () => 60,
  ),
);

/// [now] with its start ([start]) or its end moved to the next round time of
/// the clock, one [guideRangeStep] on or back, within [whole]. The same range
/// where it can go no further.
GuideRange stepGuideRange(
  GuideRange whole,
  GuideRange now, {
  required bool start,
  required bool on,
}) {
  final step = guideRangeStep(whole.to.difference(whole.from)).inSeconds;
  final at = start ? now.from : now.to;
  final midnight = DateTime(at.year, at.month, at.day);
  final marks = at.difference(midnight).inMilliseconds / 1000 / step;
  final next = midnight.add(
    Duration(seconds: (on ? marks.floor() + 1 : marks.ceil() - 1) * step),
  );
  final to = next.isBefore(whole.from)
      ? whole.from
      : next.isAfter(whole.to)
      ? whole.to
      : next;
  if (start) return to.isBefore(now.to) ? (from: to, to: now.to) : now;
  return to.isAfter(now.from) ? (from: now.from, to: to) : now;
}
