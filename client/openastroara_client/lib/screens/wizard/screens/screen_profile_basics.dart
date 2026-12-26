import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lat_lng_to_timezone/lat_lng_to_timezone.dart' as tz_map;

import '../../../l10n/l10n.dart';
import '../../../models/profile_draft.dart';
import '../../../util/optimal_sub.dart';
import '../../../state/settings/site_settings_state.dart';
import '../../../state/wizard_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../util/gps_site_fill.dart';
import '../wizard_form_kit.dart';
import '../../../widgets/adaptive_controls.dart';

/// §37.1 Screen 1 — Profile name + location.
class ScreenProfileBasics extends ConsumerStatefulWidget {
  const ScreenProfileBasics({super.key});

  @override
  ConsumerState<ScreenProfileBasics> createState() =>
      _ScreenProfileBasicsState();
}

class _ScreenProfileBasicsState extends ConsumerState<ScreenProfileBasics> {
  late final ProfileDraft _draft;

  /// A saved profile, not a new one.
  late final bool _editing;

  /// Bumped when a GPS fix fills the location fields: the text fields seed
  /// their controllers from initialValue on mount, so re-keying them is how a
  /// programmatic fill becomes visible.
  int _gpsFill = 0;
  bool _gpsBusy = false;
  String? _gpsStatus;

  @override
  void initState() {
    super.initState();
    final wizard = ref.read(wizardControllerProvider);
    _draft = wizard.draft;
    _editing = wizard.edit != null;
    if (_editing) _tzUserEdited = _zoneIsAChoice();
    _sqmMode = _sky()?.isSqm ?? false;
  }

  /// Fill the observing site from GPS (§31.3) — a USB GPS dongle on this
  /// computer preferred, then the position the rig already holds, then the
  /// client machine's own location. Shared logic in [fillSiteFromGps], so
  /// profile creation behaves like the Safety → Site panel. Works with no
  /// mount connected at all.
  Future<void> _fillFromGps() async {
    if (_gpsBusy) return;
    // A lookup can take up to ~20 s — snapshot the site so a fetched fix can't
    // silently overwrite lat/long/elevation/timezone the user typed meanwhile.
    final beforeLat = _draft.latitudeDeg;
    final beforeLng = _draft.longitudeDeg;
    final beforeAlt = _draft.altitudeMeters;
    final beforeTz = _draft.timezone;
    final l = context.l10n;
    setState(() {
      _gpsBusy = true;
      _gpsStatus = null;
    });
    try {
      final result = await fillSiteFromGps(ref);
      if (!mounted) return;
      if (result.success) {
        if (beforeLat != _draft.latitudeDeg ||
            beforeLng != _draft.longitudeDeg ||
            beforeAlt != _draft.altitudeMeters ||
            beforeTz != _draft.timezone) {
          setState(() => _gpsStatus = l.wizardBasicsGpsEdited);
          return;
        }
        setState(() {
          // 2-decimal (~1 km) site precision: enough for ephemerides/safety
          // limits without publishing the observer's exact backyard position.
          _draft.latitudeDeg = _round2(result.lat);
          _draft.longitudeDeg = _round2(result.lng);
          if (result.alt != null) _draft.altitudeMeters = result.alt;
          // GPS transmits UTC + position, never a timezone — derive the IANA
          // zone from the coordinates (worldwide polygon lookup, offline). The
          // NAME stays valid through DST-policy changes (the OS tz database
          // carries the rules); only boundary redraws would need a package bump.
          _draft.timezone = tz_map.latLngToTimezoneString(result.lat, result.lng);
          _tzUserEdited = false; // a fresh fix re-arms coordinate derivation
          _gpsFill++; // remount the fields so the fill is visible
          _badPlace.clear();
          _publishValid();
          _gpsStatus = l.wizardBasicsGpsFilled(result.sourceLabel);
        });
      } else {
        setState(() => _gpsStatus = result.message);
      }
    } finally {
      if (mounted) setState(() => _gpsBusy = false);
    }
  }

  static double _round2(double v) => (v * 100).roundToDouble() / 100;

  /// Bumped when a coordinate edit re-derives the timezone, so ONLY the tz
  /// field remounts with the new value (remounting via _gpsFill would reset
  /// the lat/lng field mid-typing).
  int _tzFill = 0;

  String? _bortleError;
  String? _sqmError;

  /// The mode in use: taken from the draft once on mount, then only the
  /// selector changes it. An invalid entry nulls the draft, which must not
  /// flip the mode to the saved settings' one.
  late bool _sqmMode;

  /// The sky in effect: what the draft holds, else the saved site settings;
  /// null when neither has one (the site not loaded, ADR 0015: the fields
  /// start empty rather than at a client default).
  SkyState? _sky() {
    final saved = ref.read(siteSettingsProvider).value;
    final bortle = _draft.site.bortleClass ?? saved?.bortleClass;
    if (bortle == null) return null;
    return SkyState(
      bortleClass: bortle,
      sqmMagPerArcsec2:
          _draft.site.sqmMagPerArcsec2 ?? saved?.sqmMagPerArcsec2 ?? 0,
    );
  }

  /// One sky brightness input (#1529): the draft always carries the pair, so
  /// switching mode leaves no hidden value (Bortle mode sqm 0, SQM mode the
  /// class derived from the reading).
  void _setSkyMode(bool sqm) => setState(() {
    final sky = _sky();
    _sqmMode = sqm;
    _bortleError = null;
    _sqmError = null;
    if (sky == null) return;
    if (sqm) {
      _draft.site.sqmMagPerArcsec2 = sky.skyMag;
      _draft.site.bortleClass = bortleFromSkyMag(sky.skyMag);
    } else {
      _draft.site.bortleClass = sky.bortle;
      _draft.site.sqmMagPerArcsec2 = 0;
    }
  });

  Widget _skyInput() {
    final sky = _sky();
    final isSqm = _sqmMode;
    final l10n = context.l10n;
    final modeKey = isSqm ? 'sqm' : 'bortle';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SegmentedButton<bool>(
            key: const ValueKey('wiz-sky-mode'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: false,
                label: Text(l10n.wizardBasicsSkyBortle),
              ),
              ButtonSegment(value: true, label: Text(l10n.wizardBasicsSkySqm)),
            ],
            selected: {isSqm},
            onSelectionChanged: (sel) => _setSkyMode(sel.first),
          ),
        ),
        if (isSqm)
          WizardTextField(
            key: ValueKey('wiz-sqm-$modeKey'),
            label: l10n.wizardBasicsSqm,
            initialValue: sky?.skyMag.toString() ?? '',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: WizardInput.unsignedDecimal,
            errorText: _sqmError,
            helperText: sky == null
                ? null
                : l10n.wizardBasicsSqmHelper(sky.bortle),
            onChanged: (v) => setState(() {
              final n = context.l10n.readNumber(v);
              _sqmError = n == null || !isSqmReading(n)
                  ? l10n.wizardBasicsSqmError
                  : null;
              // Blank or out-of-range is never saved (null keeps the base).
              _draft.site.sqmMagPerArcsec2 = _sqmError == null ? n : null;
              _draft.site.bortleClass = _sqmError == null
                  ? bortleFromSkyMag(n!)
                  : null;
            }),
          )
        else
          WizardTextField(
            key: ValueKey('wiz-bortle-$modeKey'),
            label: l10n.wizardBasicsBortle,
            initialValue: sky?.bortle.toString() ?? '',
            keyboardType: TextInputType.number,
            inputFormatters: WizardInput.unsignedInt,
            errorText: _bortleError,
            helperText: l10n.wizardBasicsBortleHelper,
            onChanged: (v) => setState(() {
              final n = l10n.readWhole(v);
              _bortleError = n == null || !SiteSettingsNotifier.isValidBortle(n)
                  ? l10n.wizardBasicsBortleError
                  : null;
              _draft.site.bortleClass = _bortleError == null ? n : null;
              _draft.site.sqmMagPerArcsec2 = _bortleError == null ? 0 : null;
            }),
          ),
      ],
    );
  }

  /// True once the user types in the timezone field themselves — manual
  /// coordinate edits then stop overwriting their choice (a remote-hosted rig
  /// deliberately shown in home time). A GPS fill re-arms the derivation.
  bool _tzUserEdited = false;

  /// A saved zone that is not the site's own was chosen (a remote rig shown in
  /// home time), so new coordinates leave it alone. No place yet: no choice.
  bool _zoneIsAChoice() {
    final lat = _draft.latitudeDeg ?? 0;
    final lng = _draft.longitudeDeg ?? 0;
    if (_draft.timezone == null || (lat == 0 && lng == 0)) return false;
    return lat.abs() <= 90 &&
        tz_map.latLngToTimezoneString(lat, lng) != _draft.timezone;
  }

  /// #2 of the timezone plan: the zone is knowable from typed coordinates —
  /// same offline lat/lng → IANA lookup the GPS fill uses.
  void _deriveTimezoneFromCoords() {
    if (_tzUserEdited) return;
    final lat = _draft.latitudeDeg;
    final lng = _draft.longitudeDeg;
    if (lat == null || lng == null || lat < -90 || lat > 90) return;
    final zone = tz_map.latLngToTimezoneString(lat, lng);
    if (zone == _draft.timezone) return;
    setState(() {
      _draft.timezone = zone;
      _tzFill++;
    });
  }

  /// The place fields whose text is no number in range; the step waits for
  /// them.
  final _badPlace = <String>{};

  /// The number fields, of the sky too, whose text cannot be read.
  final _badFields = <Object>{};

  // A field that goes away reports from its dispose, where no provider may
  // change.
  void _fieldError(Object field, bool bad) => scheduleMicrotask(() {
    if (!mounted) return;
    bad ? _badFields.add(field) : _badFields.remove(field);
    _publishValid();
  });

  void _publishValid() => ref
      .read(wizardStepValidProvider.notifier)
      .setValid(_badPlace.isEmpty && _badFields.isEmpty);

  /// One number of the place, in the range Settings takes. Anything else is an
  /// error and leaves the draft without the number.
  Widget _placeField(
    String field, {
    required String label,
    required double? value,
    required int min,
    required int max,
    required void Function(double?) onChanged,
    String? helperText,
  }) => WizardTextField(
    key: ValueKey('wiz-$field-$_gpsFill'),
    label: label,
    initialValue: value?.toString(),
    keyboardType: const TextInputType.numberWithOptions(
      signed: true,
      decimal: true,
    ),
    inputFormatters: WizardInput.signedDecimal,
    helperText: helperText,
    errorText: _badPlace.contains(field)
        ? context.l10n.wizardBasicsRange(min, max)
        : null,
    onChanged: (v) => setState(() {
      final n = context.l10n.readNumber(v, thousands: max >= 1000);
      final good = n != null && n >= min && n <= max;
      good || v.trim().isEmpty ? _badPlace.remove(field) : _badPlace.add(field);
      _publishValid();
      onChanged(good ? n : null);
    }),
  );

  @override
  Widget build(BuildContext context) {
    return WizardScreenScaffold(
      step: 1,
      onUnreadable: _fieldError,
      intro: _editing
          ? context.l10n.wizardEditBasicsIntro
          : context.l10n.wizardBasicsIntro,
      children: [
        // Equipment discovery (steps 2–3) probes the rig over Alpaca — gear
        // that's off or on another network simply won't show up, which reads
        // as "the wizard is broken" without this heads-up.
        if (!_editing) Container(
          padding: const EdgeInsets.all(12),
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(
            color: AraColors.bgPanel,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AraColors.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.power_settings_new,
                  size: 20, color: AraColors.accentInfo),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.l10n.wizardBasicsBefore,
                  style: const TextStyle(color: AraColors.textSecondary),
                ),
              ),
            ],
          ),
        ),
        WizardTextField(
          label: context.l10n.wizardBasicsProfileName,
          required: true,
          initialValue: _draft.profileName,
          hint: context.l10n.wizardBasicsProfileNameHint,
          onChanged: (v) => _draft.profileName = v.trim().isEmpty ? null : v.trim(),
        ),
        WizardTextField(
          label: context.l10n.wizardBasicsSiteName,
          initialValue: _draft.siteName,
          hint: context.l10n.wizardBasicsSiteNameHint,
          onChanged: (v) => _draft.siteName = v.trim().isEmpty ? null : v.trim(),
        ),
        WizardSectionHeader(context.l10n.wizardBasicsLocation),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OutlinedButton.icon(
                onPressed: _gpsBusy ? null : () => _fillFromGps(),
                icon: _gpsBusy
                    ? const SizedBox(
                        width: 16, height: 16,
                        child: AdaptiveProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.gps_fixed, size: 18),
                label: Text(context.l10n.wizardBasicsFillGps),
              ),
              const SizedBox(height: 4),
              Text(
                _gpsStatus ??
                    context.l10n.wizardBasicsGpsTip,
                style:
                    const TextStyle(color: AraColors.textSecondary, fontSize: 12),
              ),
            ],
          ),
        ),
        _placeField(
          'lat',
          label: context.l10n.wizardBasicsLatitude,
          value: _draft.latitudeDeg,
          min: -90,
          max: 90,
          helperText: context.l10n.wizardBasicsNorthPositive,
          onChanged: (d) {
            _draft.latitudeDeg = d;
            _deriveTimezoneFromCoords();
          },
        ),
        _placeField(
          'lng',
          label: context.l10n.wizardBasicsLongitude,
          value: _draft.longitudeDeg,
          min: -180,
          max: 180,
          helperText: context.l10n.wizardBasicsEastPositive,
          onChanged: (d) {
            _draft.longitudeDeg = d;
            _deriveTimezoneFromCoords();
          },
        ),
        _placeField(
          'alt',
          label: context.l10n.wizardBasicsAltitude,
          value: _draft.altitudeMeters,
          min: -500,
          max: 9000,
          onChanged: (d) => _draft.altitudeMeters = d,
        ),
        _skyInput(),
        WizardTextField(
          key: ValueKey('wiz-tz-$_gpsFill-$_tzFill'),
          label: context.l10n.wizardBasicsTimezone,
          initialValue: _draft.timezone,
          hint: context.l10n.wizardBasicsTimezoneHint,
          helperText: context.l10n.wizardBasicsTimezoneHelper,
          onChanged: (v) {
            final t = v.trim();
            // Clearing the field re-arms derivation; typing a zone pins it.
            _tzUserEdited = t.isNotEmpty;
            _draft.timezone = t.isEmpty ? null : t;
          },
        ),
      ],
    );
  }
}
