import '../../l10n/l10n.dart';
import '../../state/planning/suggested_sub.dart';
import '../../util/optimal_sub.dart' show PlannedSubLimit;
import '../../util/optimal_sub_local.dart' show OptimalSubGap;

/// One row of a plan: the sub it takes, and what is suggested for it.
typedef SubLengthRow = ({
  String filterName,
  double seconds,
  SuggestedSub suggested,
});

/// "30 s", "2 min": a sub length in words.
String subLengthText(double seconds) {
  if (seconds >= 60 && seconds % 60 == 0) return '${seconds ~/ 60} min';
  return seconds == seconds.roundToDouble()
      ? '${seconds.round()} s'
      : '$seconds s';
}

/// A line about the subs of a plan, in a few words ([short]) where it has no
/// room; [fit] when it says that they are outside the useful range.
typedef SubLengthNote = ({String text, String short, SubLengthFit? fit});

/// What there is to say about the subs of a plan (#1532), a line for each
/// thing with its filters in front: a limit that changed the suggested length,
/// the default exposure in place of a recommendation and why, and a length
/// outside the useful range. Nothing for a length that is simply fine.
List<SubLengthNote> subLengthNotes(
  AppLocalizations l10n,
  Iterable<SubLengthRow> rows,
) {
  final notes = <Object, ({SubLengthRow row, List<String> filters})>{};
  for (final row in rows) {
    final say = _about(row);
    if (say == null) continue;
    final note = notes.putIfAbsent(
      (say, row.seconds),
      () => (row: row, filters: []),
    );
    if (!note.filters.contains(row.filterName)) {
      note.filters.add(row.filterName);
    }
  }
  return [
    for (final (:row, :filters) in notes.values)
      (
        text: switch (filters.where((f) => f.isNotEmpty).join(', ')) {
          '' => _text(l10n, row, 1),
          final names => l10n.subNoteFor(
            names,
            _text(l10n, row, filters.length),
          ),
        },
        short: switch (_about(row)) {
          SubLengthFit.tooShort => l10n.subFootShort,
          SubLengthFit.tooLong => l10n.subFootLong,
          PlannedSubLimit() => l10n.subFootLimit,
          OptimalSubGap.notLoaded => l10n.subFootDefaultNotLoaded,
          OptimalSubGap.filter => l10n.subFootDefaultFilter,
          _ => l10n.subFootDefaultOptics,
        },
        fit: row.suggested.fitOf(row.seconds),
      ),
  ];
}

/// The line that the lengths suggested for [rows] are for a typical camera, and
/// what gives better ones; null when they are for the rig's own.
SubLengthNote? typicalCameraNote(
  AppLocalizations l10n,
  Iterable<SubLengthRow> rows,
) => rows.any((r) => r.suggested.typicalCamera)
    ? (text: l10n.subNoteTypicalCamera, short: l10n.subFootTypical, fit: null)
    : null;

/// What [row]'s length calls for a line about: its fit, else the limit or the
/// gap behind it when it is still the suggested one.
Object? _about(SubLengthRow row) {
  final (:filterName, :seconds, :suggested) = row;
  return suggested.fitOf(seconds) ??
      (suggested.isFallback(seconds)
          ? suggested.missing!.gap
          : seconds == suggested.seconds
          ? suggested.limit
          : null);
}

String _text(AppLocalizations l10n, SubLengthRow row, int filters) {
  final sub = subLengthText(row.seconds);
  return switch (_about(row)) {
    SubLengthFit.tooShort => l10n.subNoteShort(sub),
    SubLengthFit.tooLong => l10n.subNoteLong(sub),
    PlannedSubLimit.shortest => l10n.subNoteShortest(sub),
    PlannedSubLimit.longest => l10n.subNoteLongest(sub),
    PlannedSubLimit.saturation => l10n.subNoteBrightSky(sub),
    OptimalSubGap.notLoaded => l10n.subNoteDefaultNotLoaded(sub),
    OptimalSubGap.filter => l10n.subNoteDefaultFilter(filters, sub),
    _ => l10n.subNoteDefaultOptics(sub),
  };
}
