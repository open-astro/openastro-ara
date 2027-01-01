/// The one rule for when failed reads make a device's status old (#2502):
/// [limit] in a row. Fewer are a blip, and the screen keeps what it has.
class MissedReads {
  static const limit = 4;

  int _count = 0;

  /// A read failed. Returns whether the status is old now: at once when no
  /// status was there to keep ([known]).
  bool missed({required bool known}) {
    _count++;
    return !known || _count >= limit;
  }

  /// A read came in, or there is nothing left to read.
  void clear() => _count = 0;
}
