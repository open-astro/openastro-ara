import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../screens/simple/phone_sheet.dart' show PhoneLook;
import '../../services/custom_targets_service.dart';
import '../../services/target_resolve_api.dart';
import '../../theme/ara_colors.dart';
import '../../util/apparent_place.dart';
import '../../util/coord_format.dart';
import '../../util/coord_parse.dart';

/// A target typed or pasted as RA and Dec (#1267 item 1), behind
/// [TargetCoordinatesFields]: the Full UI's dialog and Simple Mode's plan
/// sheet both fill one in.
///
/// A JNow entry is converted to J2000 here, client-side ([apparentToJ2000]),
/// because every stored coordinate in Ara is J2000 and planning compute lives
/// in the client (offline-first). The preview line shows both so the user can
/// check the conversion against where they copied the numbers from.
class TargetCoordinates extends ChangeNotifier {
  /// [text]: what was typed elsewhere, when it looked like coordinates.
  /// [resolved]: a name the daemon looked up; it fills the fields.
  TargetCoordinates({String? text, this.resolved}) {
    final t = text?.trim();
    if (t != null && t.isNotEmpty) fillFromLine(t);
    final r = resolved;
    if (r != null && r.resolved) {
      // Decimal degrees keep the resolver's precision (the sexagesimal
      // formatter rounds to whole seconds) and parse unambiguously as
      // degrees, the chooser's default.
      name.text = r.mainId!;
      ra.text = r.raDeg!.toStringAsFixed(5);
      _lastRa = ra.text;
      dec.text = r.decDeg!.toStringAsFixed(5);
    }
    name.addListener(notifyListeners);
    ra.addListener(_onRaChanged);
    dec.addListener(notifyListeners);
  }

  final TargetResolution? resolved;
  final name = TextEditingController();
  final ra = TextEditingController();
  final dec = TextEditingController();

  bool get jnow => _jnow;
  bool _jnow = false;
  set jnow(bool v) {
    _jnow = v;
    notifyListeners();
  }

  /// What a single decimal RA is in.
  RaUnit get raUnit => _raUnit;
  RaUnit _raUnit = RaUnit.degrees;
  set raUnit(RaUnit v) {
    _raUnit = v;
    notifyListeners();
  }

  String _lastRa = '';

  @override
  void dispose() {
    name.dispose();
    ra.dispose();
    dec.dispose();
    super.dispose();
  }

  /// A whole "RA Dec" line pasted into the RA box splits across both fields.
  /// Only a PASTE (the text grew by more than one character at once) or
  /// Enter triggers the split: typing "02 37 31.5 +71 18 16" key by key
  /// passes through "02 3", which also reads as a pair, and splitting there
  /// would strand the rest of the keystrokes in the wrong field.
  void _onRaChanged() {
    final text = ra.text;
    final pasted = text.length - _lastRa.length > 1;
    _lastRa = text;
    if (pasted) splitPair();
    notifyListeners();
  }

  /// A pair in the RA box goes over both fields, if Dec is still empty.
  void splitPair() {
    if (dec.text.trim().isEmpty && parseRaDec(ra.text) != null) {
      fillFromLine(ra.text);
    }
  }

  void fillFromLine(String line) {
    final halves = splitRaDec(line);
    if (halves != null) _fill(halves.$1, halves.$2);
  }

  void fillFromRecent(CustomTarget t) {
    name.text = t.name;
    _jnow = false;
    _fill(formatRaHms(t.raDeg / 15), formatDecDms(t.decDeg));
  }

  void _fill(String raText, String decText) {
    // Before the field, so its listener sees no paste.
    _lastRa = raText;
    ra.text = raText;
    dec.text = decText;
  }

  bool get raReads => parseRa(ra.text, decimalUnit: raUnit) != null;
  bool get decReads => parseDec(dec.text) != null;

  /// The typed position as entered (in the chosen epoch), or null.
  ParsedCoordinates? get typed {
    final r = parseRa(ra.text, decimalUnit: raUnit);
    final d = parseDec(dec.text);
    return r == null || d == null ? null : ParsedCoordinates(r, d);
  }

  /// The J2000 position the run will carry.
  ParsedCoordinates? get j2000 {
    final t = typed;
    if (t == null || !jnow) return t;
    final c = apparentToJ2000(t.raDeg, t.decDeg, atUtc: DateTime.now().toUtc());
    return ParsedCoordinates(c.raDeg, c.decDeg);
  }

  /// The target at [c], which is [j2000]: named by its position when no name
  /// was typed.
  CustomTarget targetAt(ParsedCoordinates c) {
    final typedName = name.text.trim();
    final called = typedName.isNotEmpty
        ? typedName
        : '${formatRaHms(c.raDeg / 15)} ${formatDecDms(c.decDeg)}';
    // A resolved target keeps its other names and where it came from, as
    // long as the name is still the resolver's (an edited name is the
    // user's own target). #1267 item 5.
    final r = resolved;
    final own = r == null || !r.resolved || called != r.mainId;
    return CustomTarget(
      name: called,
      raDeg: c.raDeg,
      decDeg: c.decDeg,
      typedAsJNow: jnow,
      savedUtc: DateTime.now().toUtc(),
      aliases: own ? const [] : r.aliases,
      source: own || r.source.isEmpty ? 'typed' : r.source,
    );
  }
}

/// One of the form's two choices: [pick] is called with the index pressed.
typedef TargetCoordinatesChoice =
    Widget Function(
      String id,
      List<String> labels,
      int selected,
      ValueChanged<int> pick,
    );

Widget _segmentedButton(
  String id,
  List<String> labels,
  int selected,
  ValueChanged<int> pick,
) => SegmentedButton<int>(
  showSelectedIcon: false,
  style: const ButtonStyle(visualDensity: VisualDensity.compact),
  segments: [
    for (final (i, label) in labels.indexed)
      ButtonSegment(value: i, label: Text(label)),
  ],
  selected: {selected},
  onSelectionChanged: (s) => pick(s.first),
);

/// The fields of [TargetCoordinates]: name, RA and Dec, the epoch, the unit
/// of a decimal RA, and the position read back. The buttons are the caller's.
class TargetCoordinatesFields extends StatelessWidget {
  const TargetCoordinatesFields({
    super.key,
    required this.form,
    required this.onSubmitted,
    this.autofocus = true,
    this.choice = _segmentedButton,
  });

  final TargetCoordinates form;

  /// Enter in the last field.
  final VoidCallback onSubmitted;
  final bool autofocus;
  final TargetCoordinatesChoice choice;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: form,
    builder: (context, _) {
      final l10n = context.l10n;
      final text = Theme.of(context).textTheme;
      final hint = text.bodySmall?.copyWith(color: AraColors.textSecondary);
      final typed = form.typed;
      final j2000 = form.j2000;
      final resolved = form.resolved;
      // The frame of the field too, in the little a phone held sideways has
      // over its keyboard.
      final around = EdgeInsets.all(PhoneLook.sidewaysOf(context) ? 28 : 20);
      String at(ParsedCoordinates c) =>
          '${formatRaHms(c.raDeg / 15)}  ${formatDecDms(c.decDeg)}';
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('custom-target-name'),
            controller: form.name,
            scrollPadding: around,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              isDense: true,
              labelText: l10n.coordName,
              hintText: l10n.coordNameHint,
            ),
          ),
          if (resolved != null && resolved.resolved) ...[
            const SizedBox(height: 4),
            Text(
              resolved.provenance,
              key: const Key('custom-target-provenance'),
              style: hint,
            ),
          ],
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const Key('custom-target-ra'),
                  controller: form.ra,
                  scrollPadding: around,
                  autofocus: autofocus,
                  textInputAction: TextInputAction.next,
                  onSubmitted: (_) => form.splitPair(),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l10n.shellRa,
                    hintText: '05 35 17.3 · 5h35m17s · 83.822', // l10n-ok
                    errorText: form.ra.text.trim().isEmpty || form.raReads
                        ? null
                        : l10n.coordRaUnreadable,
                    errorMaxLines: 3,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('custom-target-dec'),
                  controller: form.dec,
                  scrollPadding: around,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => onSubmitted(),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l10n.shellDec,
                    hintText: '-05 23 28 · -5.391', // l10n-ok
                    errorText: form.dec.text.trim().isEmpty || form.decReads
                        ? null
                        : l10n.coordDecUnreadable,
                    errorMaxLines: 3,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Tooltip(
                message: l10n.coordEpochHelp,
                child: choice(
                  'custom-target-epoch',
                  const ['J2000', 'JNow'],
                  form.jnow ? 1 : 0,
                  (i) => form.jnow = i == 1,
                ),
              ),
              if (raUnitIsAmbiguous(form.ra.text))
                Tooltip(
                  message: l10n.coordRaUnitHelp,
                  child: choice(
                    'custom-target-ra-unit',
                    [l10n.coordRaInDegrees, l10n.coordRaInHours],
                    form.raUnit == RaUnit.hours ? 1 : 0,
                    (i) => form.raUnit = i == 1 ? RaUnit.hours : RaUnit.degrees,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Live read-back: what the run will carry (J2000), and for a
          // JNow entry the typed position too, so a wrong epoch choice
          // is visible before anything is slewed.
          if (j2000 != null && typed != null) ...[
            Text(
              'J2000  ${at(j2000)}', // l10n-ok
              key: const Key('custom-target-preview'),
              style: text.bodyMedium,
            ),
            if (form.jnow)
              Text(l10n.coordFromJNow(at(typed)), style: hint),
          ] else
            Text(l10n.coordHelp, style: hint),
        ],
      );
    },
  );
}
