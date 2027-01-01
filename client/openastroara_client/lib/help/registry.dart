/// §69 help registry. Single source of truth for all in-app contextual help.
/// Parallel to §61 settings registry.
library;

class Help {
  final String key;
  final String title;
  final String body;
  final String? learnMoreUrl;
  final List<String> relatedHelpKeys;
  final List<String> relatedSettings;

  /// §61/§68.4 — user-intent search words beyond the title ("equipment hub
  /// down" → the AlpacaBridge troubleshoot entry). Help entries are indexed
  /// into the command palette alongside settings; most entries need none
  /// (their titles already match), so this defaults empty.
  final List<String> keywords;

  /// §69 hardware-aware notes: vendor substring (matched case-insensitively
  /// against the CONNECTED device's name, e.g. "ZWO" in "ZWO ASI2600MM Pro")
  /// → an addendum the help sheet shows as "For your hardware". Keep the
  /// vendor keys in sync with the AlpacaBridge supported-drivers list
  /// (https://www.openastro.net/docs/supported-drivers) — the
  /// hardware-help-sync skill audits this on gear changes.
  final Map<String, String> driverNotes;

  const Help({
    required this.key,
    required this.title,
    required this.body,
    this.learnMoreUrl,
    this.relatedHelpKeys = const <String>[],
    this.relatedSettings = const <String>[],
    this.keywords = const <String>[],
    this.driverNotes = const <String, String>{},
  });

  /// The first driver note whose vendor key appears in [deviceName].
  String? noteFor(String? deviceName) {
    if (deviceName == null || deviceName.isEmpty) return null;
    final lower = deviceName.toLowerCase();
    for (final e in driverNotes.entries) {
      if (lower.contains(e.key.toLowerCase())) return e.value;
    }
    return null;
  }
}

const Map<String, Help> helpRegistry = {
  // §68.4 — the AlpacaBridge troubleshoot pointer (searchable via the palette;
  // the wizard's §68.2 Screen-2 panel carries the same guidance in-flow). The
  // companion `equipment.alpacabridge.version` entry from the playbook is MOOT:
  // the §68.1 version gate was removed (Alpaca has no version endpoint by
  // design — user decision 2026-06-21), so there is no version to explain.
  'session.notifications.alarm_delay': Help(
    key: 'session.notifications.alarm_delay',
    title: 'Safety alarm delay',
    body:
        'When Ara reports UNSAFE (safety monitor, weather threshold, or an '
        'emergency stop), the app pops the safety modal immediately but waits this many '
        'seconds before the tone starts looping at full volume — if you are at the screen '
        'you can silence it before it ever rings; if you are asleep, it rings. The server '
        'fires the event BEFORE its reaction runs, so the alarm and the park happen in '
        'parallel. Conditions clearing (safety.safe) auto-silences.',
    relatedSettings: ['session.notifications.alarm_tone'],
    keywords: ['alarm', 'delay', 'safety', 'unsafe', 'siren'],
  ),
  'session.notifications.alarm_tone': Help(
    key: 'session.notifications.alarm_tone',
    title: 'Safety alarm tone',
    body:
        'The bundled tone the safety alarm loops until silenced: a two-tone siren '
        '(default, hardest to sleep through), urgent triple beeps, or a gentler rising '
        'chime. Device-local — the desktop in your bedroom and the one in the observatory '
        'can each pick their own. Volume is forced to maximum while the alarm rings; a '
        'muted safety alarm defeats its purpose.',
    relatedSettings: ['session.notifications.alarm_delay'],
    keywords: ['alarm', 'tone', 'siren', 'beeps', 'chime'],
  ),
  'session.calibration.capture_default': Help(
    key: 'session.calibration.capture_default',
    title: 'End-of-night calibration capture',
    body:
        'When a sequence completes, Ara can generate matching flats from that night\'s own '
        'session — one flat set per filter, replaying the night\'s focus position, gain, and '
        'offset, so the flats actually match the lights they calibrate. "Ask at each sequence '
        'start" shows a prompt when you start a run (answering with "remember my choice" '
        'updates this setting); "Panel flats at end" starts the flats automatically when the '
        'run completes and sends a notification to light your panel; "Sky flats at twilight" '
        'starts the flats by itself at the next dawn: the telescope moves to the sky '
        'position set below, so unpark a parked mount first (Ara does not). When the run ends '
        'after sunrise it is too late: Ara says so and moves nothing, and you can start the '
        'flats from Calibration in the evening; "Never" '
        'stays quiet. Aborted or stopped runs never trigger flats — only a run that completes '
        'on its own.',
    relatedSettings: [],
    keywords: [
      'calibration',
      'flats',
      'auto',
      'panel',
      'sky',
      'twilight',
      'prompt',
      'matching',
    ],
  ),
  'session.calibration.flat_target_adu': Help(
    key: 'session.calibration.flat_target_adu',
    title: 'Flat target brightness',
    body:
        'Generated flat sets expose themselves. Each filter takes two short test frames, fits '
        'the straight line a sensor follows (the camera\'s offset plus light × time), and '
        'solves the exposure that lands the centre of the frame on this share of the camera\'s '
        'own range, then confirms it with one more frame. When that exposure would be under a '
        'second (LED flicker) or past the limit, it solves the panel brightness instead. 50% is '
        'the standard target: plenty of signal, well clear of the sensor\'s non-linear top end. '
        'The answer is remembered per filter, so the next night starts there.',
    relatedSettings: [
      'session.calibration.flat_target_adu_tolerance_pct',
      'session.calibration.flat_frames_per_filter',
    ],
    keywords: ['flats', 'adu', 'target', 'brightness', 'auto exposure', 'percent', 'histogram'],
  ),
  'session.calibration.flat_target_adu_tolerance_pct': Help(
    key: 'session.calibration.flat_target_adu_tolerance_pct',
    title: 'Flat target tolerance',
    body:
        'How close a test frame\'s level must be to the target before the set starts '
        'capturing, as a percentage of the target. The level is the median of the frame\'s '
        'central area (on a colour camera, its brightest colour channel). Two test frames '
        'work out the exposure and a third checks it, or one when the remembered exposure '
        'still lands on target. Tighten it for more consistent flats between filters; loosen '
        'it if your panel flickers and the check frame keeps missing.',
    relatedSettings: ['session.calibration.flat_target_adu'],
    keywords: ['flats', 'tolerance', 'percent', 'probe'],
  ),
  'session.calibration.flat_frames_per_filter': Help(
    key: 'session.calibration.flat_frames_per_filter',
    title: 'Flat frames per filter',
    body:
        'How many FLAT frames each generated per-filter set captures once its exposure has '
        'converged. Stacking 20-30 flats averages away photon noise in the master flat on '
        'most cameras; more helps narrowband filters with dim panels.',
    relatedSettings: ['session.calibration.flat_target_adu'],
    keywords: ['flats', 'frames', 'count', 'stack', 'master flat'],
  ),
  'session.calibration.post_flat_park_mount': Help(
    key: 'session.calibration.post_flat_park_mount',
    title: 'Park after flats',
    body:
        'For the flats Ara starts on its own when a night\'s run finishes: appends a park step, '
        'so the mount parks itself after the last flat set. Off by default, because a park '
        'swings the mount; only turn it on if the mount always has a clear path to park. Flats '
        'you start from Calibration ask each time instead.',
    relatedSettings: ['session.calibration.capture_default'],
    keywords: ['park', 'mount', 'flats', 'end of night'],
  ),
  'session.calibration.sky_flat_target_adu': Help(
    key: 'session.calibration.sky_flat_target_adu',
    title: 'Sky flat target brightness',
    body:
        'Twilight sky flats expose against the blank sky instead of a panel. Each set aims '
        'for this mean ADU, re-probing the exposure before every frame because the twilight '
        'sky brightens (or darkens) minute to minute. Keep the target comfortably between the '
        'stop-below and stop-above bounds so Ara has room to chase the changing sky.',
    relatedSettings: [
      'session.calibration.sky_flat_stop_at_max_adu',
      'session.calibration.sky_flat_stop_at_min_adu',
    ],
    keywords: ['sky flats', 'twilight', 'adu', 'target', 'brightness'],
  ),
  'session.calibration.sky_flat_frames_per_filter': Help(
    key: 'session.calibration.sky_flat_frames_per_filter',
    title: 'Sky flat frames per filter',
    body:
        'How many FLAT frames each twilight set captures per filter. Because the usable '
        'twilight window is short, keep this modest (15-25) so the whole filter set finishes '
        'before the sky leaves the brightness window — Ara stops early and honestly if '
        'it does.',
    relatedSettings: ['session.calibration.sky_flat_target_adu'],
    keywords: ['sky flats', 'twilight', 'frames', 'count'],
  ),
  'session.calibration.sky_flat_target_azimuth': Help(
    key: 'session.calibration.sky_flat_target_azimuth',
    title: 'Sky flat patch azimuth',
    body:
        'The compass bearing the mount slews to for twilight flats (0 = north, 90 = east, '
        '180 = south, 270 = west). The evenest twilight sky is the anti-solar patch — opposite '
        'the sunset at dusk, opposite the sunrise at dawn — so point away from where the sun '
        'sits on the horizon.',
    relatedSettings: ['session.calibration.sky_flat_target_altitude'],
    keywords: ['sky flats', 'twilight', 'azimuth', 'pointing', 'anti-solar'],
  ),
  'session.calibration.sky_flat_target_altitude': Help(
    key: 'session.calibration.sky_flat_target_altitude',
    title: 'Sky flat patch altitude',
    body:
        'The height above the horizon the mount slews to for twilight flats. Around 75 '
        'degrees keeps you clear of horizon brightness gradients and local obstructions while '
        'staying off the exact zenith (where a German mount can foul the pier).',
    relatedSettings: ['session.calibration.sky_flat_target_azimuth'],
    keywords: ['sky flats', 'twilight', 'altitude', 'elevation', 'pointing'],
  ),
  'session.calibration.sky_flat_stop_at_max_adu': Help(
    key: 'session.calibration.sky_flat_stop_at_max_adu',
    title: 'Sky flat stop-above',
    body:
        'The upper brightness guard. When the sky reads brighter than this even at the '
        'shortest exposure, dawn has grown too bright to flat against — Ara stops the '
        'set rather than saving blown frames. Keep it above the target with room to spare.',
    relatedSettings: [
      'session.calibration.sky_flat_stop_at_min_adu',
      'session.calibration.sky_flat_target_adu',
    ],
    keywords: ['sky flats', 'twilight', 'stop', 'too bright', 'ceiling'],
  ),
  'session.calibration.sky_flat_stop_at_min_adu': Help(
    key: 'session.calibration.sky_flat_stop_at_min_adu',
    title: 'Sky flat stop-below',
    body:
        'The lower brightness guard. When the sky reads darker than this even at the longest '
        'exposure, the sky has gone too dark to flat against — Ara stops the set. Keep '
        'it below the target with room to spare.',
    relatedSettings: [
      'session.calibration.sky_flat_stop_at_max_adu',
      'session.calibration.sky_flat_target_adu',
    ],
    keywords: ['sky flats', 'twilight', 'stop', 'too dark', 'floor'],
  ),
  'session.calibration.sky_flat_sun_altitude': Help(
    key: 'session.calibration.sky_flat_sun_altitude',
    title: 'Sky flat wait-for sun altitude',
    body:
        'The generated sky-flat sequence begins with a wait for the sun to reach this '
        'altitude below the horizon, so you can start the run early and let it park on the '
        'wait until twilight arrives. Around -9 degrees (nautical twilight) the sky is dim '
        'enough that stars are gone yet bright enough to reach the target within the exposure '
        'bounds. Dawn flats fire as the sun rises up through the same altitude. The highest '
        'value is -1, just before sunrise: Ara does not turn the telescope for sky flats '
        'while the sun is up.',
    relatedSettings: ['session.calibration.sky_flat_target_adu'],
    keywords: ['sky flats', 'twilight', 'sun', 'altitude', 'nautical', 'wait'],
  ),
  'session.storage.backup_stream': Help(
    key: 'session.storage.backup_stream',
    title: 'Real-time frame backup',
    body:
        'When enabled, this desktop pulls every newly-captured FITS from Ara as the '
        'night runs: it claims the single backup-stream slot, downloads each frame, verifies '
        'its SHA-256 checksum, stores it under your backup folder, and confirms back to the '
        'server. If your imaging drive dies overnight, everything already streamed is safe '
        'here — the worst case is losing the one frame being captured at the moment of '
        'failure. Only one desktop can stream from a server at a time; enabling it here '
        'while another desktop holds the slot shows who has it. Transfers pause while an '
        'exposure is downloading from the camera so they never compete for Ara\'s '
        'bandwidth at the wrong moment.',
    relatedSettings: [
      'session.storage.backup_stream_folder',
      'session.storage.backup_retention_count',
    ],
    keywords: [
      'backup',
      'stream',
      'mirror',
      'sync',
      'drive',
      'failure',
      'fits',
      'sha256',
    ],
  ),
  'session.storage.backup_stream_folder': Help(
    key: 'session.storage.backup_stream_folder',
    title: 'Backup folder',
    body:
        'Streamed frames land here, organized by server and imaging session: '
        '<folder>/<server>/<session-id>/<frame-id>.fits, or .xisf for an XISF frame. The extension follows each frame\'s own '
        'format, so frames taken before a format switch keep theirs. Pick a drive with room for a full '
        'night of frames; if it fills, the stream surfaces the problem and stops pulling '
        '(Ara keeps the queue, so re-enabling resumes where it left off).',
    relatedSettings: ['session.storage.backup_stream'],
    keywords: ['backup', 'folder', 'path', 'destination', 'storage'],
  ),
  'session.storage.backup_stream_mbps': Help(
    key: 'session.storage.backup_stream_mbps',
    title: 'Backup bandwidth cap',
    body:
        'Caps the backup stream\'s AVERAGE download rate in megabits per second; 0 means '
        'unlimited. Each frame still transfers at full link speed — the puller then waits '
        'before fetching the next one until the session average is back under your cap. '
        'This rides on top of the capture-aware pause (transfers already hold while an '
        'exposure is downloading from the camera), so a cap is mainly useful on shared or '
        'metered links. The status line above shows the link speed measured on the '
        'session\'s first pull to help you pick a sensible number.',
    relatedSettings: ['session.storage.backup_stream'],
    keywords: ['bandwidth', 'cap', 'mbps', 'throttle', 'network'],
  ),
  'equipment.alpacabridge.troubleshoot': Help(
    key: 'equipment.alpacabridge.troubleshoot',
    title: 'AlpacaBridge not detected?',
    body:
        "AlpacaBridge is ARA's equipment hub — every camera, mount, focuser "
        "and other ASCOM Alpaca device connects through it. If equipment "
        "discovery finds nothing or the profile wizard reports the bridge "
        "missing:\n\n"
        "1. It should have been installed alongside ARA Core via apt. If it "
        "wasn't, install it on the daemon host:\n\n"
        "    sudo apt install alpacabridge\n\n"
        "2. Check the service is running on the daemon host:\n\n"
        "    systemctl status alpacabridge\n\n"
        "3. Devices are discovered over UDP port 32227 on the DAEMON's subnet "
        "— gear on a different network segment won't be found. A non-standard "
        "bridge, on a different host or port, can be entered as an address "
        "override on the wizard's AlpacaBridge screen.\n\n"
        "INDI/INDIGO users: connect through an Alpaca bridge such as AlpacaPi "
        "or INDIGO Sky's -A Alpaca server.",
    keywords: [
      'alpaca bridge missing',
      'equipment not found',
      'alpaca bridge not detected',
      'install alpaca bridge',
      'equipment hub down',
      'no devices',
      'discovery',
    ],
  ),
  // (Old `guider.dither_pixels` starter entry retired in 12h.4 — superseded
  // by the proper `eq.guider.*` namespace below.)
  'safety.policies.on_unsafe': Help(
    key: 'safety.policies.on_unsafe',
    title: 'Unsafe Weather Actions',
    body:
        'Determines what the system does when the safety monitor reports '
        'unsafe conditions (rain, high wind, clouds). "Pause + park + close dome" is the '
        'safest default for unattended imaging: Ara pauses the plan, parks the mount and, '
        'once the mount reports that it is parked, closes the dome. If the mount does not '
        'park, the dome stays open and Ara tells you to go to the rig. Ara never opens the '
        'dome: you open it. The other choices leave the dome alone.',
    relatedSettings: ['safety.policies.on_unsafe'],
  ),
  'safety.policies.weather_triggers': Help(
    key: 'safety.policies.weather_triggers',
    title: 'Weather-station thresholds',
    body:
        'With an ObservingConditions weather station connected, Ara can react to the '
        'numbers, not just a boolean safety monitor: wind (sustained or gust) over your '
        'km/h limit, humidity over your % limit, or ambient temperature closing to within '
        'your dew-delta of the dew point each make conditions UNSAFE — the same reaction '
        'as the safety monitor ("When conditions turn unsafe" runs, and the alert names '
        'exactly which threshold tripped). A sensor your station does not report simply '
        'skips its check; one that went over its limit and then gives no reading still '
        'counts as unsafe. Auto-resume waits for the weather to clear too: conditions must '
        'read safe on every source before the countdown starts. Off by default.',
    relatedSettings: [
      'safety.policies.max_wind_kmh',
      'safety.policies.max_humidity_pct',
      'safety.policies.min_dew_delta_c',
      'safety.policies.on_unsafe',
    ],
    keywords: [
      'weather',
      'thresholds',
      'wind',
      'humidity',
      'dew',
      'station',
      'unsafe',
    ],
  ),
  'safety.policies.max_wind_kmh': Help(
    key: 'safety.policies.max_wind_kmh',
    title: 'Maximum wind',
    body:
        'Wind above this — sustained speed or gust, whichever reads worse — is a breach. '
        'Guiding usually degrades well before gear is at risk; 36 km/h (10 m/s) is a '
        'conservative default for a covered rig, lower it for long focal lengths.',
    relatedSettings: ['safety.policies.weather_triggers'],
    keywords: ['wind', 'gust', 'speed', 'threshold'],
  ),
  'safety.policies.max_humidity_pct': Help(
    key: 'safety.policies.max_humidity_pct',
    title: 'Maximum humidity',
    body:
        'Relative humidity above this is a breach — sustained high humidity is '
        'condensation territory for optics and electronics even before fog forms.',
    relatedSettings: [
      'safety.policies.weather_triggers',
      'safety.policies.min_dew_delta_c',
    ],
    keywords: ['humidity', 'moisture', 'condensation', 'threshold'],
  ),
  'safety.policies.min_dew_delta_c': Help(
    key: 'safety.policies.min_dew_delta_c',
    title: 'Minimum dew delta',
    body:
        'When the ambient temperature drops to within this many °C of the dew point, '
        'dew is about to form on your optics. 2 °C is a sensible floor; raise it if your '
        'corrector plate fogs early. Needs a station reporting both temperature and dew '
        'point — otherwise the check is skipped.',
    relatedSettings: ['safety.policies.weather_triggers'],
    keywords: ['dew', 'dew point', 'fog', 'delta', 'condensation'],
  ),
  'timesync.client_gps.enabled': Help(
    key: 'timesync.client_gps.enabled',
    title: 'GPS on this computer',
    body:
        'Plug a cheap USB GPS dongle into the computer running this app (the '
        'Pi\'s USB ports stay free for equipment), and the app reads the satellite fix and sends the '
        'receiver\'s exact UTC time plus your latitude, longitude and elevation '
        'to the rig. It counts as a high-trust time sync and fills the site coordinates that polar alignment and '
        'plate solving need. The app keeps re-reading while it is open: every '
        'couple of minutes until the first fix has been sent, then about hourly. '
        'You are next to the mount during setup and polar alignment, so the '
        'fix is the rig\'s position for every purpose that matters. Desktop '
        'only; phones and tablets use their built-in GPS through Fill from GPS.',
    relatedSettings: ['timesync.client_gps.enabled', 'timesync.client_gps.port'],
    keywords: ['gps', 'dongle', 'time sync', 'site'],
  ),
  'timesync.client_gps.port': Help(
    key: 'timesync.client_gps.port',
    title: 'GPS serial port',
    body:
        'Which serial port the dongle is on. Most dongles show up as '
        '/dev/cu.usbserial-… or /dev/cu.usbmodem… on a Mac, COM3 (or similar) on '
        'Windows and /dev/ttyUSB0 or /dev/ttyACM0 on Linux; the list puts those '
        'first. The dongle speaks NMEA at 9600 baud, which is what nearly every '
        'receiver ships with. "No fix yet" with the port right just means the '
        'receiver has not found enough satellites — give it a clear view of the '
        'sky; a cold receiver can take a few minutes.',
    relatedSettings: ['timesync.client_gps.port', 'timesync.client_gps.enabled'],
    keywords: ['gps', 'serial', 'port', 'nmea'],
  ),
  'safety.policies.auto_resume': Help(
    key: 'safety.policies.auto_resume',
    title: 'Auto-resume',
    body:
        'If enabled, the sequence resumes by itself when conditions have read '
        '"Safe" for the resume delay. If disabled, the sequence '
        'stays paused until you manually resume it. With a dome, Ara resumes by itself '
        'only if the dome reads fully open. Ara closes the dome in bad weather and never '
        'opens it, so it tells you when it is safe: open the dome, then press Resume.',
    relatedSettings: ['safety.policies.auto_resume'],
  ),
  'safety.policies.resume_delay': Help(
    key: 'safety.policies.resume_delay',
    title: 'Resume Delay',
    body:
        'The number of minutes to wait after a "Safe" signal before '
        'actually resuming. Useful to ensure that a passing cloud bank '
        'has fully cleared before starting the next exposure.',
    relatedSettings: ['safety.policies.auto_resume'],
  ),
  'safety.policies.meridian_flip_auto': Help(
    key: 'safety.policies.meridian_flip_auto',
    title: 'Auto meridian flip',
    body:
        'A meridian flip is when a German Equatorial Mount (GEM) swaps sides of the pier to keep tracking a target that crossed the meridian (south line at culmination).\n\n'
        '* **On** (recommended): the mount flips automatically when the target reaches the configured meridian-limit (set per-mount by the mount-safety policy). Exposure pauses, mount flips, plate-solve re-centers, guider re-calibrates, exposure resumes.\n'
        '* **Off**: the run does not flip and does not pause at the meridian-limit. It keeps imaging, so on a German mount set Stop before meridian, flip off (min), or stop the run yourself before the scope reaches the pier.\n\n'
        'Fork-mounted scopes (CGEM-DX, alt-az without wedge) don\'t need a meridian flip — turn this off and the meridian-limit policy is ignored.\n\n'
        'Some mounts have their own meridian limit: iOptron, ZWO AM, and AlpacaBridge\'s Sky-Watcher limit. Set it to stop at least 5° past the meridian (20 minutes; AlpacaBridge\'s Sky-Watcher limit is in minutes, so enter 20 or more), later than Ara\'s flip. A mount that stops first stops tracking before Ara can flip: Ara then pauses the run and sounds the alarm. The other fix is a longer Stop before meridian, so Ara pauses before the mount\'s limit. A mount set to flip by itself at its limit should flip later than Ara too.',
    relatedSettings: [
      'safety.policies.meridian_pause_min',
      'safety.policies.stop_before_meridian_min',
      'safety.policies.meridian_use_side_of_pier',
      'safety.policies.meridian_recenter',
      'safety.policies.meridian_guider_recal',
    ],
  ),
  'safety.policies.meridian_refocus': Help(
    key: 'safety.policies.meridian_refocus',
    title: 'Re-focus after the flip',
    body:
        'After the pier-side swap and the re-centre, Ara can run autofocus before imaging resumes.\n\n'
        '* **Only if the focuser temperature drifted** (recommended): re-focus when the focuser\'s temperature moved more than the threshold since this session\'s last autofocus — or when there has been none. A focuser without a temperature probe keeps its focus.\n'
        '* **Always**: every flip costs one autofocus run (one to five minutes).\n'
        '* **Never**: the focus set before the flip stands.\n\n'
        'A failed re-focus never aborts the night: the focuser is put back where it was and imaging continues with a warning.',
    relatedSettings: [
      'safety.policies.meridian_refocus_temp_threshold_c',
      'safety.policies.meridian_recenter',
    ],
  ),
  'safety.policies.meridian_refocus_temp_threshold_c': Help(
    key: 'safety.policies.meridian_refocus_temp_threshold_c',
    title: 'Re-focus drift threshold',
    body:
        'How much the focuser temperature may move since the last autofocus before the flip re-focuses. 2 °C suits most refractors; a fast Newtonian or a carbon tube can go tighter, a long aluminium tube looser.',
    relatedSettings: ['safety.policies.meridian_refocus'],
  ),
  'safety.policies.meridian_guider_recal': Help(
    key: 'safety.policies.meridian_guider_recal',
    title: 'Guiding after the flip',
    body:
        'Guide directions reverse on the new pier side.\n\n'
        '* **Restore calibration** (recommended): the guider reuses its calibration with the reverse-Dec flag — about 30 seconds.\n'
        '* **Full recalibration**: a fresh calibration on the new side — five to ten minutes, for a mount whose Dec backlash differs between sides.\n'
        '* **Do not resume guiding**: the run continues unguided after the flip (an unguided rig, or you will restart guiding by hand).',
    relatedSettings: ['safety.policies.meridian_recenter'],
  ),
  'safety.policies.unattended_window': Help(
    key: 'safety.policies.unattended_window',
    title: 'Unattended hours',
    body:
        'When "Louder alerts overnight" is on, equipment-impacting alerts ride one severity higher during the unattended window.\n\n'
        'Blank (default): the window is astronomical darkness at the site, computed from the sun.\n\n'
        'Set both times (site-local, 24-hour HH:mm; the window may wrap past midnight, e.g. 22:00 to 06:00) when the sun does not describe your schedule — a remote observatory in another time zone, or an operator who sleeps by day.',
    relatedSettings: ['safety.policies.unattended_escalation'],
  ),
  'safety.policies.meridian_pause_min': Help(
    key: 'safety.policies.meridian_pause_min',
    title: 'Stop before meridian',
    body:
        'Ara stops tracking this long before the meridian so it can flip before the mount stops on its own.\n\n'
        'Pick 5, 10, 15, 20 or 30 minutes. At that moment imaging stops, the run waits for the target to cross the meridian, and then flips. There is no off setting. '
        'If your mount stops tracking on its own near the meridian, or the scope or camera can touch the pier, pick a longer time.\n\n'
        'It also holds while a plan waits for you: after your Pause, at a Wait for User step, or when something failed and needs you. Ara then stops tracking and guiding, tells you, and the plan stays paused. '
        'Press Resume: tracking goes on again, and a flip that is due comes before the next frame. '
        'A pause that Ara ends by itself, such as for a lost guide star or a device that Ara connects again, is not covered. Nor is a plan that waits for you to change the filter on a manual filter wheel. The mount then tracks on. Turn on the clearance limit if the camera can reach the mount.',
    relatedSettings: ['safety.policies.meridian_flip_auto'],
  ),
  'safety.policies.minutes_after_meridian': Help(
    key: 'safety.policies.minutes_after_meridian',
    title: 'Flip after the meridian',
    body:
        'How many minutes past the meridian the automatic flip runs. Tracking has already stopped, at Stop before meridian (min), so the mount stands still from then until the flip. '
        'A mount that only turns over once the target is well past the meridian needs a few minutes here. Simple Mode sets it from Mount › At the meridian (5 to 30 minutes).',
    relatedSettings: [
      'safety.policies.max_minutes_after_meridian',
      'safety.policies.meridian_pause_min',
    ],
  ),
  'safety.policies.max_minutes_after_meridian': Help(
    key: 'safety.policies.max_minutes_after_meridian',
    title: 'Latest flip after the meridian',
    body:
        'The end of the flip window: the latest Ara counts the automatic flip as due, in minutes past the meridian. It is never below Flip after the meridian (min). Simple Mode sets it 5 min after that value.',
    relatedSettings: ['safety.policies.minutes_after_meridian'],
  ),
  'safety.policies.stop_before_meridian_min': Help(
    key: 'safety.policies.stop_before_meridian_min',
    title: 'Stop before meridian, flip off',
    body:
        'Only with Auto flip off. That many minutes before the meridian, Ara stops tracking and pauses the plan, and says why. It never moves the mount. 0 is off: the mount tracks through the meridian, and only the clearance limit, when it is on, or its own firmware limit stops it. '
        'With Auto flip on, Stop before meridian (min) does the early stop instead.',
    relatedSettings: [
      'safety.policies.meridian_flip_auto',
      'safety.policies.meridian_pause_min',
    ],
  ),
  'safety.policies.meridian_use_side_of_pier': Help(
    key: 'safety.policies.meridian_use_side_of_pier',
    title: 'Use telescope side of pier',
    body:
        'A German mount tells Ara which side of the pier the scope is on. With this on, Ara trusts that: it skips a flip the mount says is already done, and after a flip it checks that the side changed.\n\n'
        '* **On** (leave it on normally): right for a mount that reports its side of pier correctly.\n'
        '* **Off**: Ara ignores the side the mount reports. It flips by time alone and does not check the side after the flip, so watch one flip by eye. The other flip checks stay on. In the first 10 minutes after the target crosses the meridian the flip routine can run once more: when a run starts or is stopped and started again, when the same target is queued twice, when a run made before this version changes filter, or when mosaic panels sit very close together. The mount stays on its side; if the re-center fails, the run pauses.\n\n'
        'Turn it off when the mount reports the wrong side, or when the flip never starts after the target crosses the meridian. Some mount drivers work the side out from where the scope points, so the mount reads as already flipped the moment the target crosses, and Ara puts the flip off.\n\n'
        'A mount that reports no side at all needs no change. Ara treats it as if this were off: it flips once for each target by time alone and cannot check the side after the flip, so watch one flip by eye. If the mount stays on its old side, Ara cannot tell and does not try again. The flip routine can run once more in the same cases as with this off.',
    relatedSettings: ['safety.policies.meridian_flip_auto'],
    keywords: ['side of pier', 'pier side', 'flip never starts', 'no flip'],
  ),
  'safety.policies.clearance_limit_enabled': Help(
    key: 'safety.policies.clearance_limit_enabled',
    title: 'Clearance limit',
    body:
        'A per-rig limit for where the camera, rotator or tube can reach the pier or tripod, most often near the zenith. It is off until you turn it on.\n\n'
        'While it is on:\n\n'
        '* A GoTo (from the app or a plan, a Center step or a meridian flip) to a target at or above the highest safe altitude is refused, and nothing moves.\n'
        '* When the mount tracks up to it, Ara stops tracking and guiding, pauses the run and tells you why. It never slews, parks or unparks the mount.\n\n'
        'One value covers the whole profile: it does not follow the rotator angle, so set it for the angle where the camera comes closest.',
    relatedSettings: [
      'safety.policies.clearance_max_altitude_deg',
      'safety.policies.meridian_pause_min',
    ],
  ),
  'safety.policies.clearance_max_altitude_deg': Help(
    key: 'safety.policies.clearance_max_altitude_deg',
    title: 'Highest safe altitude',
    body:
        'The altitude, in degrees, at which Ara stops: above 0 and under 90. To measure it, point the scope higher by hand with the stop controls ready, using the rotator angle and imaging train you image with, until the camera comes close to the pier or tripod. Read the altitude there and set a few degrees less.',
    relatedSettings: ['safety.policies.clearance_limit_enabled'],
  ),
  'safety.policies.park_if_no_more_targets': Help(
    key: 'safety.policies.park_if_no_more_targets',
    title: 'Park the mount at the end',
    body:
        'What the mount does when a plan is over.\n\n'
        '* **On**: the mount parks after the last step of a plan with targets. Simple Mode always adds that park when you start the plan. In Standard Mode the box **Park the mount at the end** in the Run window starts ticked, and you can untick it for one run.\n'
        '* **Off**: Simple Mode does not park the mount. In Standard Mode the mount parks only when the plan has its own park step or when you tick the box. A mount that is not parked keeps tracking after the plan ends: stop or park it yourself before it can reach the pier.\n\n'
        'A plan that is running keeps its own steps, and darks, bias or flats alone get no park.\n\n'
        'In Standard Mode the setting does not tick the box when:\n\n'
        '* the rig has no mount, or the mount cannot park\n'
        '* the plan has no **Unpark Scope** step before its first target (the templates that come with Ara have none): its next run would begin with a parked mount\n'
        '* the whole plan repeats\n'
        '* the plan has no go-to, and the position of the mount is not verified',
    relatedSettings: ['safety.policies.on_unsafe'],
    keywords: ['park', 'no more targets', 'end of plan'],
  ),
  'safety.policies.on_guider_lost': Help(
    key: 'safety.policies.on_guider_lost',
    title: 'On guider lost',
    body:
        'Action when OpenAstro Guider reports lost lock — typically caused by clouds rolling in, a star drifting off the guide chip, or a calibration glitch.\n\n'
        '* **Pause + retry**: pause exposure, restart guider, retry until `Guider retry timeout` expires. Recommended for clear-but-occasional-cloud nights.\n'
        '* **Skip target**: skip this target immediately and move on.\n'
        '* **Abort sequence**: stop the whole session.',
    relatedSettings: [
      'safety.policies.guider_retry_timeout',
      'safety.policies.skip_target_if_recovery_fails',
    ],
  ),
  'safety.policies.on_disk_space_critical': Help(
    key: 'safety.policies.on_disk_space_critical',
    title: 'On critically-low disk',
    body:
        'What the disk-space monitor does when free space on your image save volume **drops to** the **critical** threshold (set under Settings → Session → Storage).\n\n'
        '* **Warn only** (default): raise a red diagnostic and, if enabled, a *Low disk space* notification — but keep capturing. You decide what to do.\n'
        '* **Pause the running sequence**: suspend any in-progress sequence at its next step and refuse new frames; free some space, then resume the run from the Sequence tab. A critical notification records that it paused the run.\n'
        '* **Abort the running sequence**: also halt any in-progress sequence, so you don\'t keep filling the disk with frames that may not even save. A critical notification records that it stopped the run.\n\n'
        'This fires on the *transition* into critical (when free space crosses the threshold going down), so it halts a sequence that\'s already running. With Pause or Abort set, a brand-new sequence on an already-critical disk is refused frame by frame: the pre-capture check stops each exposure before the shutter opens until space is freed. Either way the monitor never deletes anything.',
    relatedSettings: [
      'session.storage.min_free_disk_critical_gb',
      'session.notifications.on_disk_space_low',
    ],
  ),
  'safety.policies.guider_retry_timeout': Help(
    key: 'safety.policies.guider_retry_timeout',
    title: 'Guider retry timeout',
    body:
        'How long to keep retrying guider re-acquisition before giving up. When the timeout expires, the plate-solve-failed notification fires and the `Skip target if recovery fails` policy decides next.\n\n'
        '60s is a good default — long enough to ride out a passing cloud but short enough to skip a target if guiding is genuinely broken.',
    relatedSettings: [
      'safety.policies.on_guider_lost',
      'session.notifications.on_plate_solve_failed',
    ],
  ),
  'diagnostics.mode': Help(
    key: 'diagnostics.mode',
    title: 'Diagnostics mode',
    body:
        'Controls how Ara responds to critical-severity diagnostic events (sensor temp out of range, mount drift > 30″, guider RMS triple, autofocus position lost, etc).\n\n'
        '* **Notify only** (default): events surface in the Diagnostic Panel + as notifications, but sequence execution is never auto-paused by diagnostics alone.\n'
        '* **Pause on critical**: critical-severity events auto-pause the running sequence and ring the alarm. You decide whether to resume.\n'
        '* **Abort on critical**: critical-severity events trigger Abort + Park instead of pause. Use only for unattended observatory automation where you trust the safety policies to recover safely.\n\n'
        'Lower-severity diagnostic events (warnings, infos) never trigger automated action regardless of this setting.',
    relatedSettings: ['session.notifications.on_critical_diagnostic'],
  ),
  // §37.9 Imaging Defaults — help only on the non-obvious controls (per
  // §69.1 default-is-no-tooltip). Exposure / target temp / frame type are
  // self-explanatory by their labels.
  'imaging.defaults.gain': Help(
    key: 'imaging.defaults.gain',
    title: 'Default gain',
    body:
        'CMOS sensor gain (amplification before the ADC). Higher gain = more sensitivity per photon, but also more read noise floor. '
        'For deep-sky targets most CMOS cameras have a "unity gain" sweet spot listed in their datasheet — start there.',
    relatedSettings: ['imaging.defaults.gain'],
  ),
  'imaging.defaults.offset': Help(
    key: 'imaging.defaults.offset',
    title: 'Default offset',
    body:
        'A small DC pedestal added to every pixel before readout. Prevents the black level from clipping at zero, which would '
        'break dark-frame and bias subtraction. Camera-specific — your camera\'s manual usually recommends a value.',
    relatedSettings: ['imaging.defaults.offset'],
  ),
  'imaging.defaults.bin': Help(
    key: 'imaging.defaults.bin',
    title: 'Default binning',
    body:
        'Pixel binning combines a NxN grid of pixels into one larger virtual pixel. 2x2 quadruples sensitivity per pixel but halves resolution. '
        'On CMOS cameras binning is typically done in software (post-readout) and equivalent to downsampling — the gain in SNR is smaller than on CCD.',
    relatedSettings: ['imaging.defaults.bin'],
  ),
  'imaging.defaults.cooler_ramp_c_per_min': Help(
    key: 'imaging.defaults.cooler_ramp_c_per_min',
    title: 'Cooler ramp rate',
    body:
        'How fast the sensor cools toward the target temperature. Faster ramps stress the TEC and risk condensation on the sensor cover '
        'as the temperature crosses the dew point. 1°C/min is a safe default; some sensors handle 2-3°C/min fine.',
    relatedSettings: ['imaging.defaults.cooler_ramp_c_per_min'],
  ),
  'imaging.defaults.warmup_at_session_end': Help(
    key: 'imaging.defaults.warmup_at_session_end',
    title: 'Warm up at session end',
    body:
        'CCD sensors can crack under repeated thermal shock if disconnected cold. CMOS sensors are tolerant — most users leave this off. '
        'When enabled, the cooler ramps the sensor back to within ~5°C of ambient before disconnecting at session end.',
    relatedSettings: ['imaging.defaults.warmup_at_session_end'],
  ),

  // §29 Storage — help on the non-obvious controls (format, compression,
  // filename template, plus a brief save-directory note because the default
  // `/media/openastroara` mount point isn't obvious to novices).
  'session.storage.save_directory': Help(
    key: 'session.storage.save_directory',
    title: 'Save directory',
    body:
        'Base path where captured frames are written. Must be a mounted writable directory. '
        'By default this is the external drive you chose in Settings → Session → Storage.'
        'Capturing to the SD card is fine for testing but will wear the card out over a single all-night session — use external storage for real sessions.',
    relatedSettings: ['session.storage.save_directory'],
  ),
  'session.storage.sky_photo_cache': Help(
    key: 'session.storage.sky_photo_cache',
    title: 'Sky photo cache',
    body:
        'The planetarium shows real DSS2 sky photographs as you zoom into a target. Each tile is '
        'downloaded once while you are online and kept on this computer (in the app\'s support folder, '
        'under stellarium-dss2) so the same areas still show at a dark site with no internet. The cache '
        'caps itself at about 512 MB: past that, the tiles fetched longest ago are removed first, except '
        'the survey\'s index and overview images, which every session needs. '
        'Cleaning it frees the space and clears a corrupted backdrop; the photos simply download again '
        'the next time you look at that part of the sky while online. The rig is never involved.',
  ),
  'session.storage.preview_cache': Help(
    key: 'session.storage.preview_cache',
    title: 'Preview cache',
    body:
        'To show thumbnails and previews instantly, the server keeps small JPEG copies of every frame '
        'next to the FITS files on the capture drive (named *.thumb.jpg and *.preview.*.jpg). '
        'Cleaning the cache deletes those JPEGs and frees the space — your FITS data is never touched. '
        'It is always safe: the server re-creates thumbnails and default previews automatically in the '
        'background after its next restart, and anything else the moment you view it. The library will '
        'just load at its slower, uncached pace until the rebuild finishes.',
    relatedSettings: ['session.storage.save_directory'],
  ),
  'session.storage.file_format': Help(
    key: 'session.storage.file_format',
    title: 'File format',
    body:
        'FITS is the historical standard for astronomy and the safest choice for downstream tools (DSS, Siril, PixInsight, AstroPixelProcessor — all read FITS). '
        'Ara always writes FITS uncompressed: PixInsight cannot open tile-compressed FITS.\n\n'
        'XISF is PixInsight\'s native format and its author\'s recommended raw format. Siril 1.2 and newer and KStars read it too, '
        'but Astro Pixel Processor, DeepSkyStacker and StackingWizard do not: if you stack in one of those, keep FITS. '
        'XISF frames can be compressed losslessly (see Compression).\n\n'
        'Profiles that used the old FITS + RICE or FITS + gzip formats now write plain FITS.',
    relatedSettings: ['session.storage.file_format'],
  ),
  'session.storage.compression': Help(
    key: 'session.storage.compression',
    title: 'Compression',
    body:
        'Lossless compression applied as each XISF frame is written to disk. Shown only when the file format is XISF — FITS is always written uncompressed.\n\n'
        '* **Off**: No compression — biggest files.\n'
        '* **Lossless (Zstandard)**: Zstandard with byte shuffling. Pixels come back bit-for-bit. A 52 MB frame takes about 0.5 s and comes out at 22.5 MB on a Raspberry Pi CM4. Recommended.\n\n'
        'PixInsight reads compressed XISF directly. If another tool cannot open a compressed frame, turn compression off.',
    relatedSettings: ['session.storage.compression'],
  ),
  'session.storage.filename_template': Help(
    key: 'session.storage.filename_template',
    title: 'Naming template',
    body:
        'Plain words in curly braces, `/` between folders — for example '
        '`{night}/{type}/{datetime}_{filter}_{exposure}s`. Folders are '
        'created automatically, and a part with no value (no filter wheel, '
        'no target) simply vanishes from the name.\n\n'
        '**Words you can use:**\n'
        '* `{night}` — the night the frame belongs to (a 2 AM frame files under yesterday evening)\n'
        '* `{datetime}`, `{date}`, `{time}` — when the exposure started\n'
        '* `{type}` — Light / Dark / Bias / Flat\n'
        '* `{target}` — what you were shooting\n'
        '* `{filter}`, `{exposure}`, `{gain}`, `{offset}`, `{binning}`\n'
        '* `{temp}` — sensor temperature, `{camera}` — camera name\n'
        '* `{n}` — frame number\n\n'
        'Templates imported from NINA (the `\$\$TOKEN\$\$` style) keep working as-is.',
    relatedSettings: ['session.storage.filename_template'],
  ),
  'session.storage.backup_retention_count': Help(
    key: 'session.storage.backup_retention_count',
    title: 'Backup snapshot retention',
    body:
        'How many configuration backups (profile + sequences) Ara keeps under its backups folder. After every new backup, the oldest snapshots beyond this count are deleted automatically — so routine backups can\u2019t slowly fill the disk.\n\n'
        'Backups are small (kilobytes), so the default of 20 costs almost nothing while keeping weeks of history. Set **0** to keep every backup forever and manage the folder yourself.',
    relatedSettings: [
      'session.storage.backup_retention_count',
      'session.storage.min_free_disk_warn_gb',
    ],
  ),
  'session.storage.fault_log_retention_days': Help(
    key: 'session.storage.fault_log_retention_days',
    title: 'Fault history retention',
    body:
        'How many days of equipment fault history (disconnects, tracking loss, guider drops, and what Ara did about each) are kept in the fault log. Once a day Ara deletes rows detected longer ago than this.\n\n'
        'Rows are tiny, so the default of 90 days keeps a season of nights for the Stats and fault views at no real cost. Set **0** to keep every fault forever.',
    relatedSettings: [
      'session.storage.fault_log_retention_days',
      'session.storage.backup_retention_count',
    ],
  ),
  'session.storage.min_free_disk_warn_gb': Help(
    key: 'session.storage.min_free_disk_warn_gb',
    title: 'Low-disk warning threshold',
    body:
        'When free space on your image save volume drops below this many GB, Ara raises a **warning** (a yellow diagnostic and, if enabled, a *Low disk space* notification) so you can free space before a session stalls.\n\n'
        'It only warns — captures are never blocked and nothing is deleted — and the warning clears itself once space frees up. '
        'Set this comfortably above one night of frames (large OSC/mono subs add up fast). Must be above the critical threshold.',
    relatedSettings: [
      'session.storage.min_free_disk_warn_gb',
      'session.storage.min_free_disk_critical_gb',
    ],
  ),
  'session.storage.min_free_disk_critical_gb': Help(
    key: 'session.storage.min_free_disk_critical_gb',
    title: 'Critical-disk threshold',
    body:
        'When free space drops below this many GB, Ara escalates to a **critical** alert (a red diagnostic and, if enabled, a critical notification) — the disk is nearly full and the next frames may not fit.\n\n'
        'Like the warning, this is advisory: ARA never blocks a capture or deletes data. Must be below the warning threshold. '
        'If the warn/critical pair is left non-positive or inverted, Ara falls back to its built-in 10 GB / 2 GB defaults.',
    relatedSettings: [
      'session.storage.min_free_disk_critical_gb',
      'session.storage.min_free_disk_warn_gb',
    ],
  ),

  // §54 Notifications — help on the genuinely non-obvious controls (token
  // setup + the events with hidden semantics like retry budgets / thresholds).
  // The plain "trigger on X" channel + event toggles are self-explanatory.
  'session.notifications.pushover_token': Help(
    key: 'session.notifications.pushover_token',
    title: 'Pushover token',
    body:
        'Pushover is a paid (one-time \$5) push-notification service that delivers messages to your phone or desktop. '
        'To use: sign up at pushover.net, then copy the User Key from your dashboard into this field.\n\n'
        'Leave empty to disable Pushover delivery entirely. The sound alert works independently.',
    learnMoreUrl: 'https://pushover.net/',
    relatedSettings: ['session.notifications.telegram_bot_token'],
  ),
  'session.notifications.telegram_bot_token': Help(
    key: 'session.notifications.telegram_bot_token',
    title: 'Telegram bot token',
    body:
        'Telegram bots are free and deliver messages to a Telegram chat you control. '
        'To use: message @BotFather in Telegram, send `/newbot`, follow the prompts, then paste the bot token here.\n\n'
        'You\'ll also need to send `/start` to your new bot once so it can DM you. Leave empty to disable Telegram delivery.',
    learnMoreUrl: 'https://core.telegram.org/bots#how-do-i-create-a-bot',
    relatedSettings: ['session.notifications.pushover_token'],
  ),
  'session.notifications.on_critical_diagnostic': Help(
    key: 'session.notifications.on_critical_diagnostic',
    title: 'Critical diagnostic events',
    body:
        '"Critical" is the most serious level — events that indicate something is actively wrong inside Ara and may require intervention.'
        'Examples: sensor cooler runaway, mount tracking deviation > 30″, guider RMS suddenly tripled, autofocus position drifted past the backlash budget.\n\n'
        'Distinct from "Safety event" — safety events are environmental conditions (weather, altitude limits, guider loss) that already trigger automated park/pause actions.'
        'Critical diagnostics surface in-app problems that don\'t themselves trigger safety actions.',
    relatedSettings: [
      'session.notifications.on_safety_event',
      'diagnostics.mode',
    ],
  ),
  'session.notifications.on_safety_event': Help(
    key: 'session.notifications.on_safety_event',
    title: 'Safety event',
    body:
        'Fires when the safety monitor reports a condition that triggers a safety action. Three classes of events qualify:\n\n'
        '* **Unsafe weather** — rain, clouds, high wind, humidity past dew point\n'
        '* **Altitude limit** — target is below the minimum-altitude policy\n'
        '* **Guider lost** — guider stops reporting valid frames\n\n'
        'These events trigger pause/park/abort actions configured per the safety policies. This toggle controls only whether you also get a notification when one fires; the underlying action runs regardless.',
    relatedSettings: [
      'session.notifications.on_critical_diagnostic',
      'safety.policies.on_unsafe',
    ],
  ),
  'session.notifications.on_plate_solve_failed': Help(
    key: 'session.notifications.on_plate_solve_failed',
    title: 'Plate solve failed (×N)',
    body:
        'Fires after N consecutive plate-solve failures — single-try failures are common (clouds, blooming, framing issue) and not worth alerting on. '
        'The retry count N is set by the guider-retry-timeout in Safety Policies; the default is 3 tries before giving up.',
    relatedSettings: [
      'session.notifications.on_plate_solve_failed',
      'safety.policies.guider_retry_timeout',
    ],
  ),
  'session.notifications.on_disk_space_low': Help(
    key: 'session.notifications.on_disk_space_low',
    title: 'Disk space low',
    body:
        'Fires when free space on the save directory drops below your limit. The default is 10 GB — about one hour of LRGB capture at 4096x4096 16-bit FITS.\n\n'
        'Change the limit in Settings → Your night → Storage, under **Warn below (GB free)**.',
    relatedSettings: [
      'session.storage.min_free_disk_warn_gb',
      'session.storage.save_directory',
    ],
  ),

  // §37.12 Site — help on the genuinely non-obvious controls. Site name,
  // lat/lon, elevation, time zone are self-explanatory by label.
  'safety.site.use_custom_horizon': Help(
    key: 'safety.site.use_custom_horizon',
    title: 'Custom horizon polygon',
    body:
        'A measured azimuth/altitude polygon describing actual obstructions at your site (trees, roof line, neighbor\'s house). '
        'When on, target visibility checks use this polygon instead of the flat default-altitude floor — much more accurate for low-altitude targets.\n\n'
        'Type the points in here, with "Add vertex": one point for each obstruction. '
        'Until there is a point, the flat horizon is used.',
    relatedSettings: [
      'safety.site.use_custom_horizon',
      'safety.site.default_horizon_altitude_deg',
    ],
  ),
  'safety.site.default_horizon_altitude_deg': Help(
    key: 'safety.site.default_horizon_altitude_deg',
    title: 'Default horizon altitude',
    body:
        'Flat altitude floor used for visibility checks when no custom horizon polygon is loaded. '
        'Targets transiting below this altitude are flagged as below-horizon by the framing assistant and skipped by the altitude-limit safety policy.\n\n'
        '20° is a sensible default for backyard sites (covers most trees + suburban roof lines); 0° turns the floor off; 30° is conservative for low-precision tracking.',
    relatedSettings: ['safety.site.use_custom_horizon'],
  ),
  'safety.site.bortle_class': Help(
    key: 'safety.site.bortle_class',
    title: 'Bortle dark-sky class',
    body:
        'A 1-9 scale rating your site\'s sky darkness, where 1 is an excellent dark site and 9 is inner-city light pollution (Milky Way invisible). Enter either a Bortle class or an SQM reading, never both: the class sets the sky brightness at 22.0 − 0.5 × (class − 1) mag/arcsec² (Bortle 1 = 22.0, Bortle 6 = 19.5, Bortle 9 = 18.0).\n\n'
        '* **1-2**: Excellent / true dark site\n'
        '* **3-4**: Rural / rural-suburban transition\n'
        '* **5-6**: Suburban / bright suburban (most backyard astrophotographers)\n'
        '* **7-8**: Suburban-urban transition / urban\n'
        '* **9**: Inner city — narrowband filters required\n\n'
        'Used by quality-score estimation + suggested exposure ranges. Don\'t know your class? lightpollutionmap.info or darkskies.org.',
    learnMoreUrl: 'https://en.wikipedia.org/wiki/Bortle_scale',
    relatedSettings: ['safety.site.typical_seeing_arcsec'],
  ),
  'safety.site.sqm_mag_per_arcsec2': Help(
    key: 'safety.site.sqm_mag_per_arcsec2',
    title: 'Sky brightness (SQM)',
    body:
        'A MEASURED zenith sky brightness in mag/arcsec² — from an SQM meter, '
        'an all-sky sensor, or lightpollutionmap.info for your location.\n\n'
        'Choose SQM instead of a Bortle class when you have a reading: exposure '
        'planning (the Optimal Sub advisor, Tonight\'s Sky and filter advice) '
        'then runs on it directly. One Bortle class spans about half a '
        'magnitude and sky flux is exponential in magnitude, so a real reading '
        'tightens suggested exposures by up to ±30%.\n\n'
        'The Bortle class shown is derived from the reading on the same ladder '
        'the Bortle setting uses (22.0 − 0.5 × (class − 1)), rounded to the '
        'nearest class: SQM 22.0 = Bortle 1, 19.5 = Bortle 6, 18.0 = Bortle 9. '
        'Valid readings run from 16 to 22.5.\n\n'
        '* **~16-18**: city / inner suburbs\n'
        '* **~19-20**: suburban\n'
        '* **~21-21.7**: rural (Bortle 3-4)\n'
        '* **~21.8-22.2**: pristine dark site',
    learnMoreUrl: 'https://www.lightpollutionmap.info',
    relatedSettings: ['safety.site.bortle_class'],
  ),
  'safety.site.typical_seeing_arcsec': Help(
    key: 'safety.site.typical_seeing_arcsec',
    title: 'Typical seeing',
    body:
        'The median FWHM of star images at your site, in arcseconds — a measure of atmospheric turbulence.\n\n'
        '* **<1.0″**: Excellent (high-altitude observatory class)\n'
        '* **1.0-2.0″**: Very good\n'
        '* **2.0-3.0″**: Typical backyard\n'
        '* **3.0-4.0″**: Poor / windy / heat-cell turbulence\n'
        '* **>4.0″**: Severe — usually rules out planetary or short-FL imaging\n\n'
        'Used as the baseline for quality scoring (frames worse than 2x typical seeing get auto-rated down) and for autofocus convergence thresholds.',
    relatedSettings: ['safety.site.bortle_class'],
  ),
  'safety.site.twilight_definition': Help(
    key: 'safety.site.twilight_definition',
    title: 'Twilight definition',
    body:
        'Determines when "night" begins/ends for sequence scheduling.\n\n'
        '* **Civil (−6°)**: Sun 6° below horizon — sky is still bright; brightest planets visible. Used by sequence-start with skip-twilight off.\n'
        '* **Nautical (−12°)**: Sun 12° below — horizon visible to the eye, bright stars + globulars OK for testing or wide-field.\n'
        '* **Astronomical (−18°)**: Sun 18° below — sky is fully dark, deep-sky imaging window. Recommended default.',
  ),
  'safety.site.soft_warning_altitude_deg': Help(
    key: 'safety.site.soft_warning_altitude_deg',
    title: 'Soft warning altitude',
    body:
        'An advisory mark, distinct from the hard horizon floor. Targets below the '
        'hard floor are never scheduled; targets that never CLIMB above this soft '
        'mark tonight are still listed in Tonight\'s Sky, but tagged — at low '
        'elevation you look through more atmosphere, so seeing and extinction '
        'soften detail and colour.\n\n'
        '**Default 30°; 0 disables the advisory.** It never hides or down-ranks a '
        'target (advise, don\'t dictate).',
  ),
  'safety.site.max_sequence_runtime_min': Help(
    key: 'safety.site.max_sequence_runtime_min',
    title: 'Max sequence runtime',
    body:
        'A safety ceiling on how long one sequence run may execute, in minutes. '
        'A run still going past the ceiling is stopped gracefully — same as stopping it yourself — '
        'and a notification explains why.\n\n'
        '**0 (the default) means no limit.** Useful as unattended-rig insurance: a stuck loop '
        'or an over-ambitious plan can\'t keep the mount tracking into the morning.',
  ),

  // §29.2 Filenames — both fields are non-obvious so both get help.
  'session.filenames.date_separator': Help(
    key: 'session.filenames.date_separator',
    title: 'Date separator',
    body:
        'Determines how `\$\$DATETIME\$\$` and `\$\$DATEMINUS12\$\$` tokens render in output paths.\n\n'
        '* **`/` forward slash**: dates like `2026-05-29` become actual subdirectories. Cleanest organization, plays well with file managers.\n'
        '* **`_` underscore**: dates stay inline (`2026-05-29_M31_L_60s.fits`). Flat output; good if you sort + organize externally later.\n'
        '* **`-` dash**: same as underscore, but uses `-` between date components. Maximally Windows-safe (no characters reserved by NTFS).',
    relatedSettings: ['session.storage.filename_template'],
  ),
  'session.filenames.observer': Help(
    key: 'session.filenames.observer',
    title: 'Observer',
    body:
        'Your name, written into every frame as the OBSERVER header. '
        'Archives, stacking reports and shared data keep the credit with the '
        'image. Leave it empty and the header is simply omitted.',
    relatedSettings: ['session.filenames.telescope'],
  ),
  'session.filenames.telescope': Help(
    key: 'session.filenames.telescope',
    title: 'Telescope',
    body:
        'What you shoot through — "RedCat 51", "EdgeHD 8" — written into '
        'every frame as the TELESCOP header. The focal length and aperture '
        'numbers come from Optics; this is the human name. Leave it empty '
        'and the header is simply omitted.',
    relatedSettings: ['imaging.optics.focal_length_mm'],
  ),
  'session.filenames.folders': Help(
    key: 'session.filenames.folders',
    title: 'Folders',
    body:
        'How frames are organized on the disk.\n\n'
        '* **By night, then frame type** — one folder per night, lights and '
        'calibration separated. The default.\n'
        '* **By night, then target** — nights first, then what you shot.\n'
        '* **By target, then night** — a folder per project, nights inside.\n'
        '* **No folders** — everything flat in the save folder.\n\n'
        'A frame taken after midnight files under the evening its night '
        'started, so one session never splits across two folders.',
    relatedSettings: ['session.storage.filename_template'],
  ),
  'session.filenames.header_identity': Help(
    key: 'session.filenames.header_identity',
    title: 'Header: who took it',
    body:
        'Writes the observer and telescope names into every frame '
        '(OBSERVER, TELESCOP). Off, and shared frames carry no name.',
    relatedSettings: [
      'session.filenames.observer',
      'session.filenames.telescope',
    ],
  ),
  'session.filenames.header_site': Help(
    key: 'session.filenames.header_site',
    title: 'Header: your site',
    body:
        'Writes your observing location into every frame (SITELAT, '
        'SITELONG, SITEELEV). Useful for archives and airmass math — but a '
        'frame you post publicly then carries your exact coordinates. Turn '
        'this off if that matters to you; everything else keeps working.',
    relatedSettings: ['safety.site.latitude_deg'],
    keywords: ['privacy', 'location', 'coordinates', 'share'],
  ),
  'session.filenames.header_optics': Help(
    key: 'session.filenames.header_optics',
    title: 'Header: optics',
    body:
        'Writes focal length, aperture and pixel size into every frame '
        '(FOCALLEN, APTDIA, XPIXSZ/YPIXSZ). Plate solvers and stacking '
        'reports read these — leave it on unless you have a reason not to.',
    relatedSettings: ['session.filenames.telescope'],
  ),
  'session.filenames.header_temperature': Help(
    key: 'session.filenames.header_temperature',
    title: 'Header: sensor temperature',
    body:
        'Writes the sensor temperature and cooler set point into every '
        'frame (CCD-TEMP, SET-TEMP) — what lets calibration match darks to '
        'lights by temperature.',
    relatedSettings: [],
  ),
  'session.filenames.header_weather': Help(
    key: 'session.filenames.header_weather',
    title: 'Header: sky & weather',
    body:
        'Writes the sky the frame was taken under (SQM sky quality, '
        'ambient temperature, humidity, dew point) whenever a weather '
        'station is connected. Great for judging nights against each other '
        'later.',
    relatedSettings: [],
  ),
  'session.filenames.header_ephemeris': Help(
    key: 'session.filenames.header_ephemeris',
    title: 'Header: sun & moon',
    body:
        'Writes where the sun and moon were at the moment of capture '
        '(SUNALT, MOONALT, MOONILL, MOONPHSE) — the two numbers that explain '
        'a bright background or a gradient better than any note. Computed '
        'from your site coordinates, so if you turn off the Site header for '
        'privacy, consider this one too: celestial geometry at a timestamp '
        'narrows down where a frame was taken.',
    relatedSettings: ['session.filenames.header_site'],
    keywords: ['moon', 'sun', 'phase', 'illumination', 'altitude', 'gradient'],
  ),
  'session.filenames.compress_darks_and_bias': Help(
    key: 'session.filenames.compress_darks_and_bias',
    title: 'Compress bias + dark frames',
    body:
        'Applies to XISF. Bias and dark frames are dominated by sensor noise (mostly zero in bias, slowly-varying in darks) and compress losslessly very well. '
        'When on, bias and dark frames are compressed with lossless Zstandard even if compression is off in Storage. '
        'When off, they follow the Storage compression setting.\n\n'
        'No effect on FITS, which is always written uncompressed.\n\n'
        'Recommended on — calibration frames are bulky (one library can take 5+ GB) and benefit far more from compression than light frames.',
    relatedSettings: ['session.storage.compression'],
  ),

  // §52.1 connection lifecycle — one shared help entry covers all 10 device-
  // type auto-connect toggles. Per-device side effects are listed in the body.
  'eq.auto_connect_on_boot': Help(
    key: 'eq.auto_connect_on_boot',
    title: 'Auto-connect on boot',
    body:
        'Whether to automatically open the Alpaca connection to this device when Ara starts. A device that does not answer yet, such as a mount that joins the Wi-Fi late, is tried again until it does.\n\n'
        '**Defaults split by side-effect risk:**\n\n'
        '*Connect-by-default* (minor or no actuation):\n'
        '* Camera — USB link power-up only\n'
        '* Mount — sidereal tracking comes on\n'
        '* Focuser, rotator — position read on connect, no movement\n'
        '* Filter wheel — the first time the wheel connects after Ara starts up on the rig (auto or manual) Ara itself parks it on slot 0, conventionally L, unless a filter change is requested first or "Park on slot 0 on first connect" is off; a later reconnect leaves the wheel where it is. Drivers may also reposition on connect (driver-dependent).\n'
        '* Flat panel (CoverCalibrator) — does not change cover position\n'
        '* Safety monitor — recommended on for unattended observatories\n\n'
        '*Manual-connect by default* (driver may actuate hardware on connect):\n'
        '* Guider — starts the OpenAstro Guider client process\n'
        '* Dome — some drivers move shutter or rotate to home on connect\n'
        '* Weather station — keeps the polling loop quiet until you opt in\n\n'
        'Override per device based on your hardware\'s behaviour.',
  ),

  // #1075 — the first-connect home as a profile policy.
  'eq.filterwheel.home_on_first_connect': Help(
    key: 'eq.filterwheel.home_on_first_connect',
    title: 'Park on slot 0 on first connect',
    body:
        'The first time your filter wheel connects after Ara starts up on the rig — whether it auto-connected on boot or you connected it by hand — Ara parks it on slot 0 (its first position, conventionally your luminance filter) so a session always starts from a known filter.\n\n'
        'It happens once per rig start: a reconnect after a link blip leaves the wheel where it is, and a filter change you or a sequence request first always wins.\n\n'
        'Turn this off if you want the wheel left exactly where the driver reports it, for example a mono rig that lives on Hα. Turning it back on takes effect the next time Ara starts on the rig: a wheel that already connected this session is not parked by the change.',
  ),

  'eq.filterwheel.use_focus_offsets': Help(
    key: 'eq.filterwheel.use_focus_offsets',
    title: 'Move the focuser by each filter\'s offset',
    body:
        'After a filter change, Ara moves the focuser by the difference between the two filters\' focus offsets, once the wheel has landed (or, on a manual wheel, when you confirm the swap).\n\n'
        'Off, the focuser stays where it is. A filter change still succeeds when no focuser is connected or the move fails; Ara logs a warning.',
  ),

  'eq.switch.readings': Help(
    key: 'eq.switch.readings',
    title: 'Switch readings',
    body:
        'The read-only ports your switch device reports — everything it measures but you can\'t set.\n\n'
        'On a power box that usually means **input voltage**, **output current** and **power draw** (a good early warning: a rail browning out under dew-heater load shows here first), plus any environmental probes — **ambient temperature/humidity**, **dew point**, and a **lens/optics temperature** from a probe taped to the tube.\n\n'
        'Ara reads the unit from the port\'s name, because ASCOM\'s Switch interface carries no units of its own — a port your device names something unexpected shows its raw number instead of a wrong unit.\n\n'
        'These update while the Switch panel is open, not continuously in the background.',
  ),
  'eq.switch.dew_mode': Help(
    key: 'eq.switch.dew_mode',
    title: 'Dew heater mode',
    body:
        'How a dew-heater channel decides its own power level.\n\n'
        '* **Auto** — the device regulates itself, holding the optics a set margin above the measured dew point using its own ambient and lens probes. The output slider becomes a readout of what the controller chose. Best for unattended runs.\n'
        '* **Manual** — you set the duty cycle with the slider (0-100%) and the device holds it. Use when you know the heat your optics need, or when a probe is missing/unreliable.\n'
        '* **Switch** — the channel stops being a heater and behaves as a plain on/off 12 V output, so you can hang a non-heater accessory off it.\n\n'
        '**Too much heat is not free:** over-driving a heater warms the air in front of the objective and can soften your stars. Auto, or the lowest manual setting that keeps the glass clear, beats running at 100%.\n\n'
        'In **Auto** the output is the controller\'s to set, so Ara shows it as a reading rather than a slider — switch to Manual to drive it yourself.\n\n'
        'Not every device names its modes this way — Ara shows these labels for the common 0/1/2 convention and falls back to raw numbers otherwise.',
  ),

  // §37.11 Autofocus — help on the genuinely non-obvious controls.
  'setup.focusing.main': Help(
    key: 'setup.focusing.main',
    title: 'Focusing the main telescope',
    body:
        'Runs Ara\'s autofocus with your autofocus settings and shows the run as it happens.\n\n'
        '* **Coarse search** first: software-binned probes walk toward smaller stars until the sweep is centred on focus (small grey dots).\n'
        '* **V-curve**: each fine probe is a dot (hollow = too few stars to trust); the line is the curve Ara fitted; the dashed marker is the fitted best, the solid one the position it moved to.\n'
        '* **HFR at focus (measured)** comes from one confirmation frame taken *at* best focus — the picture shown — so it is a measurement, not the fit\'s prediction.\n'
        '* **Smart Focus** (after one good sweep) usually needs two or three shots: it reads how far off focus the stars are and moves there. If the first shot already reads in focus it still takes one shot either side as a check; both must read worse, one of them clearly, or it runs the full sweep instead of trusting the number. The V through those three shots then says where the bottom really is: if that is off the centre, a fourth shot goes there to check, and a fifth confirms the final position.\n'
        '* **Cancel** stops the run and puts the focuser back where it started when the profile says so. It also cancels a run a sequence started.\n\n'
        'A sequence\'s own refocus leaves the same record here, so you can check last night\'s run in the morning.',
    relatedSettings: ['img.autofocus.method', 'img.autofocus.step_size_auto', 'img.autofocus.steps', 'img.autofocus.step_size'],
    keywords: ['autofocus', 'v-curve', 'hfr', 'focus', 'sweep', 'cancel'],
  ),
  'setup.focusing.bahtinov': Help(
    key: 'setup.focusing.bahtinov',
    title: 'Focusing with a Bahtinov mask',
    body:
        'For a focuser you turn by hand, or when you would rather see focus than sweep for it. A Bahtinov mask over the front of the telescope turns a bright star into three spikes: two cross in an X, and the third runs between them. It passes through the centre of the X only at best focus.\n\n'
        '* **Start** takes one frame after another with the main camera. Ara finds the brightest star, fits a line to each spike, and draws them over the star: the X dashed, the middle spike solid.\n'
        '* **Pick a star and zoom.** Tap a star on the picture to measure that one instead of the brightest, and Ara stays on it. **1× / 2× / 4×** enlarges the star; **Whole frame** goes back to the brightest star.\n'
        '* **The big number** is how far the middle spike sits from the centre of the X, in pixels — the median of the last five measured frames of that star, so seeing does not make it jump. Each frame\'s own value is on the picture and in the trend. It is zero at focus and changes sign as you pass through, so you can see which side you are on. With the optics set, it also shows roughly how many micrometres of focuser travel that is.\n'
        '* **The advice follows your last move.** Ara cannot know which way your knob turns the focuser, so it says *Keep going*, *Go back*, or *You passed focus*. The number changes in step with the focuser, so the advice also says how big the next move should be compared with the last one.\n'
        '* **In focus** means the offset sits inside the critical focus zone. The zone comes from your focal ratio and pixel size (Settings → Imaging → Optics). Without them, in focus means within half a pixel.\n'
        '* **Finish** asks you to take the mask off, and marks the telescope focused when the big number (the median of the last measured frames) was in the zone — one lucky or seeing-blown frame does not decide it. Autofocus and sequences will not start while the readout runs, so the mask can never end up on your images.\n'
        '* **Exposure**: well under a second for a bright star; lengthen it if the spikes are faint.',
    relatedSettings: [],
    keywords: ['bahtinov', 'mask', 'focus', 'spikes', 'manual focuser', 'critical focus zone'],
  ),
  'setup.polar_align.flow': Help(
    key: 'setup.polar_align.flow',
    title: 'Polar alignment: Home, Start, adjust, Done',
    body:
        '* **Home** — every run starts from the mount\'s Home position (tube at the pole, counterweights down). On a mount that can find Home by itself, tap Home and wait until it gets there; on any other mount, put it in its home position yourself. A parked mount is unparked first.\n'
        '* **Start Polar Alignment** — the camera solves a frame at each of three stops while the RA motor makes two turns, each half of the *Measurement spread* setting (60° in all by default), the way the *Polar align turn direction* setting says (east in the north, west in the south unless you change it). The circle through the three points is where the mount\'s axis really points (a camera not square to the axis adds nothing false). Keep a hand on the mount\'s power switch the first time you run this on a mount.\n'
        '* **Adjust** — every solve then shows your knob adjustments live. Lower/Raise and Move east/west name the knob to turn. Press Done whenever you are happy with it: nothing holds it back.\n'
        '* **Measure again** — comes up when the photos show that more than the knobs moved: the mount slipped, the tripod leans or the camera turned in its holder. The numbers then go grey, because they no longer count. Nothing moves until you tap it: take your hands off the mount first. It goes back to where the run began and measures afresh. A shift too small to matter is not mentioned.\n'
        '* **Done** — the mount goes Home, a new measurement over the same turn gives the result with nothing taken from the live readout, and the mount goes Home again. It takes a fourth point where there is time and room for it, so that a mount that does not turn cleanly shows: its ± grows, and the result says so. The result says how good the alignment really is. Adjust again starts a new run from Home.\n'
        '* **Frames per point** — each point averages several frames (3 by default). A point that stays scattered over 3″ after one retake marks the result *noisy*.\n'
        '* Every measuring turn is the RA motor alone, never a GoTo or a Dec move, as NINA\'s three-point polar alignment. The mount\'s own limits still apply.\n'
        '* **Stop** stops the mount where it is, in every step and while it goes Home.\n'
        '* **Azimuth** is a true arc on the sky (cos alt applied). NINA shows the angle itself, about 1/cos(latitude) larger (1.5× at 48°); the Standard look shows NINA\'s figure beside Ara\'s.\n'
        '* A measurement that starts more than 2° from the pole warns that the correction is less reliable: get closer, then run again. Over 10°, check the site location and that the mount turned only in RA.',
    relatedHelpKeys: [
      'img.polar.turn_spread_deg',
      'img.polar.coarse_exposure_seconds',
      'img.polar.camera',
      'img.polar.frames_per_point',
      'img.polar.east_direction',
    ],
    relatedSettings: ['eq.guider.guide_focal_length', 'eq.guider.guide_pixel_size'],
    keywords: ['polar', 'alignment', 'home', 'parked', 'three point', 'done', 'verify', 'pole', 'east', 'west', 'nina', 'azimuth'],
  ),
  'setup.focusing.guide': Help(
    key: 'setup.focusing.guide',
    title: 'Focusing the guide camera',
    body:
        'A live readout for the hand-turned helical focuser on a guide scope or off-axis guider — there is no motor to sweep, so this is not an autofocus.\n\n'
        '* **Start live focus** asks the *guider* for one frame after another and measures each here: HFR (the median of the brightest stars, so it holds steady while you are not moving), star count, peak and FWHM. Turn the focuser slowly until the HFR stops falling; the dashed line on the trend is the best HFR seen so far.\n'
        '* **In focus ≤ N px** is what a star should read on this guide camera, worked out from the guide focal length, pixel size and (for an OAG) the main telescope\'s aperture, with typical seeing. At or under it the card says *In focus*: stars are as small as the camera can show, and chasing a lower number only chases noise.\n'
        '* The loop **stops by itself** once the median of the last 10 frames is under that line (a median, so seeing spikes do not reset it). Press *Start live focus* again for a fresh run: the frame count, the trend and the picture start over, so frames from before a refocus never linger in the chart.\n'
        '* The frames come **through the guider** (the same path polar alignment uses), so the guider must be connected and stopped — not looping, guiding, calibrating or paused (Stop it in the Guide camera dialog first). Ara never opens the guide camera itself: two programs on one sensor is how guiding breaks.\n'
        '* **Off-axis guider**: the OAG sees the same focal plane as the main camera, so its HFR only means something once the main telescope is focused. The card waits for that, or tick *Already in focus*.\n'
        '* **Exposure**: 1–3 s suits most guide cameras; lengthen it when few stars show.',
    relatedSettings: ['eq.guider.setup_type'],
    keywords: ['guide camera', 'oag', 'guide scope', 'helical', 'focus', 'hfr', 'live'],
  ),
  'session.rotate_by_hand': Help(
    key: 'session.rotate_by_hand',
    title: 'Rotating the camera by hand',
    body:
        'A rig without a motorised rotator still gets the framing you planned. On the Plan screen, frame your target on the sky and dial the angle, '
        'slew the mount there (GoTo), then open **Rotate camera** — from the toolbar or the Framing card.\n\n'
        '* Set an **exposure** and a **binning**. Readout frames run binned by default, in Single and Loop alike (the camera\'s largest, up to 4×4): a protractor needs no resolution, and binned frames download and solve several times faster on a much shorter exposure. **Single** takes one frame per press of *Take frame*: shoot, turn, shoot again. **Loop** solves frame after frame while you turn, until you stop it.\n'
        '* Each solve shows how far the camera angle is from the planned one. Loosen the camera, turn it by about that much, then watch the next solve. **Keep going** means the same way, **Go back** means you turned past it.\n'
        '* Within the rotation tolerance reads **On target**. Press **Done**: Ara takes one 1×1 frame at the full plate-solve exposure and judges that — **Framing approved** means tighten the camera and you are done; **Not quite** says how far off the full-resolution solve is, so keep adjusting. The picture is the solved frame with north marked and the planned framing drawn over it, and the amber scope box on the sky shows where the camera really points beside the planned (blue) framing.\n'
        '* A 180° turn gives the same framing, so the readout always shows the shorter way round.\n\n'
        'Rigs that cannot plate-solve (no solver installed or no optics in the profile) cannot use the readout; the run\'s *Center and Rotate* still centres the target.',
    relatedSettings: ['img.platesolve.engine', 'img.platesolve.solver_path'],
    keywords: ['rotation', 'rotate', 'position angle', 'framing', 'rotator', 'by hand', 'plate solve', 'single', 'loop'],
  ),
  'img.autofocus.method': Help(
    key: 'img.autofocus.method',
    title: 'Autofocus method',
    body:
        '* **HFR V-curve** (recommended): samples N positions across the focuser range, computes Half-Flux Radius at each, fits a V-shaped parabola, and picks the position at the V\'s minimum. Robust for CMOS + small refractors.\n'
        '* **Brightest-star HFR**: same algorithm but uses only the single brightest star in the frame (vs the median across all detected stars). Faster on sparse fields but noise-sensitive.\n'
        '* **FWHM (Gaussian fit)**: fits a 2D Gaussian to star profiles. More accurate at the focus point but slower; benefits from longer exposures.',
    relatedSettings: ['img.autofocus.steps', 'img.autofocus.step_size'],
  ),
  'img.autofocus.telescope_type': Help(
    key: 'img.autofocus.telescope_type',
    title: 'Telescope type',
    body:
        'Out-of-focus stars look different per optical design, and Smart Focus exploits that:\n'
        '* **Refractor** — no central obstruction; defocus broadens the star (FWHM, peak brightness).\n'
        '* **SCT / Maksutov / RC** — defocus makes donuts: a bright ring around the secondary-mirror shadow. The donut\'s diameter grows linearly with defocus — a very direct distance ruler.\n'
        '* **Newtonian** — donuts too (plus spider-vane spikes).\n'
        '* **Other / unknown** — assume nothing: the universal HFR behaviour, no per-design upgrades.\n\n'
        'With a declared design, autofocus can also learn which *side* of focus you\'re on from a single frame (your rig\'s aberration signature, learned during calibration) — often saving an exposure per run. A wrong or missing choice never breaks focusing; it only skips these upgrades.',
    relatedSettings: ['img.autofocus.method', 'img.autofocus.steps'],
  ),
  'img.autofocus.steps': Help(
    key: 'img.autofocus.steps',
    title: 'Number of AF steps',
    body:
        'How many focuser positions to sample around the current position. The V-curve fit needs at least 3 points to be meaningful; 7-9 is the sweet spot for most setups (good fit + reasonable run time, ~5-10 min total).\n\n'
        'More steps catch a flatter HFR-vs-position curve more accurately but multiply the AF run time. Use 11-15 only if your CFZ is very small (long focal length + fast f-ratio) or you\'re tuning the routine.',
    relatedSettings: [
      'img.autofocus.step_size',
      'img.autofocus.exposure_seconds',
    ],
  ),
  'img.autofocus.step_size_auto': Help(
    key: 'img.autofocus.step_size_auto',
    title: 'Automatic step size',
    body:
        'On (the default), Ara sizes each sweep itself. The first sweep is deliberately wide — it uses the step size under Advanced — and measures how far from focus the star size doubles. Later sweeps put their outer probes at 1.5× that distance, so every probe sits on the slope of the V instead of on the flat wings, and the curve fit is worth trusting.\n\n'
        'If your focuser reports its step size in µm (many do not — the ZWO EAF reports 0), the first sweep is seeded from the critical focus zone of your optics instead.\n\n'
        'Turn it off to use the step size under Advanced as typed, every run. The Smart Focus step\'s Details show which step size a run used and why.',
    relatedSettings: ['img.autofocus.step_size', 'img.autofocus.steps'],
  ),
  'img.autofocus.step_size': Help(
    key: 'img.autofocus.step_size',
    title: 'AF step size',
    body:
        'Distance between sample positions, in focuser native steps. With **Automatic step size** on, this is the first sweep\'s (deliberately wide) step — unless your focuser reports its step size in µm, when the first sweep is seeded from the critical focus zone instead — and later sweeps are sized from the measured V-curve. With it off, every sweep uses this value.\n\n'
        'Should span **3-5x the critical focus zone (CFZ)** total range — too small and the V-curve doesn\'t have enough vertical range to fit; too large and you sample outside the regime where the curve is parabolic.\n\n'
        'CFZ ≈ 2 × λ × N² where λ is wavelength (~0.55µm for green) and N is the f-ratio. f/4 → CFZ ~17µm; f/8 → CFZ ~70µm. Convert µm to focuser steps via your focuser\'s steps-per-µm.\n\n'
        'When in doubt: leave **Automatic step size** on — Ara measures the V\'s width from each sweep and sizes the next one from it. With it off: start with the default (50), run a focus, look at the V-curve. Flat curve → increase step size; sharp narrow V → decrease.',
    relatedSettings: ['img.autofocus.step_size_auto', 'img.autofocus.steps'],
  ),
  'img.autofocus.trigger_temp_delta_c': Help(
    key: 'img.autofocus.trigger_temp_delta_c',
    title: 'Temperature-trigger threshold',
    body:
        'Most focuser tubes expand/contract with temperature — a 5°C overnight drop can move best-focus by 50-100 focuser steps. This setting triggers an AF run when the focuser-reported temperature has changed by this many °C since the last run.\n\n'
        '2.0°C is a sensible default for most aluminum/carbon-fiber tubes; tune lower (1.0-1.5°C) for very thermally sensitive setups (fast newts, big aperture refractors). 0 disables the temperature trigger.',
    relatedSettings: [
      'img.autofocus.trigger_hfr_drift_pct',
      'img.autofocus.every_n_hours',
    ],
  ),
  'img.autofocus.trigger_hfr_drift_pct': Help(
    key: 'img.autofocus.trigger_hfr_drift_pct',
    title: 'HFR-drift trigger',
    body:
        'Triggers an AF run when the median HFR of recent light frames has worsened by this percentage compared to the post-AF baseline. Catches focus drift between scheduled AF runs — temperature changes are the usual cause but seeing degradation or mechanical shifts also bump HFR.\n\n'
        '15% is a balanced default — clear enough to detect real drift, loose enough to ignore single bad frames. Lower the threshold (5-10%) for narrowband / long exposures where bad frames are expensive.',
    relatedSettings: [
      'img.autofocus.trigger_temp_delta_c',
      'img.autofocus.every_n_hours',
    ],
  ),
  'img.autofocus.every_n_hours': Help(
    key: 'img.autofocus.every_n_hours',
    title: 'Periodic AF trigger',
    body:
        'Force an AF run every N hours regardless of temperature or HFR. Catches slow drift that doesn\'t cross either of the other triggers (e.g. a gradual mechanical settling on first-night-out setups).\n\n'
        '2 hours is a safe interval for most sessions. Set to 0 to disable the time-based trigger and rely purely on temperature + HFR triggers.',
    relatedSettings: [
      'img.autofocus.trigger_temp_delta_c',
      'img.autofocus.trigger_hfr_drift_pct',
    ],
  ),

  // §37.10 Plate Solving — help on the non-obvious controls.
  'img.platesolve.engine': Help(
    key: 'img.platesolve.engine',
    title: 'Plate-solving engine',
    body:
        '* **ASTAP** — the only supported engine: fast, accurate, local, installed alongside Ara plus a star index.\n'
        '* A profile still carrying **astrometry.net** or **PlateSolve 2** (e.g. imported from NINA) solves with ASTAP — Ara ships local solvers only and logs the substitution once per run. Switch the setting to ASTAP to clear the notice.',
    relatedSettings: [
      'img.platesolve.path_or_endpoint',
      'img.platesolve.search_radius_deg',
    ],
  ),
  'img.platesolve.search_radius_deg': Help(
    key: 'img.platesolve.search_radius_deg',
    title: 'Search radius',
    body:
        'How far from the hinted RA/Dec position the solver searches for a match.\n\n'
        '* **Small radius (5-15°)**: fast, but solve fails if your mount pointing is off or polar alignment is wrong.\n'
        '* **30° (default)**: tolerant of typical mount-pointing error.\n'
        '* **>90°**: effectively blind — slow but always finds a solution.\n\n'
        'Combine with `Use blind solve as fallback` for a fast-then-slow strategy.',
    relatedSettings: ['img.platesolve.use_blind_fallback'],
  ),
  'img.platesolve.downsample_factor': Help(
    key: 'img.platesolve.downsample_factor',
    title: 'Downsample factor',
    body:
        'Plate solvers don\'t need full resolution to find a match — they only need enough pixels to detect stars. Downsampling 2x quarters the input area and is roughly 4x faster, with negligible accuracy hit on most setups.\n\n'
        '0 (the default) is automatic: the rig server picks the factor for each frame from its image scale (focal length and pixel size) and size, so a short lens solves at full resolution, a long scope at 2-4x, and any frame over 3000 px high at 2x or more. Set 1-8 to override; bump to 3-4 for very large sensors (>30 MP), drop to 1 if you have a small sensor (<5 MP) and solves are unreliable.',
    relatedSettings: ['img.platesolve.timeout_seconds'],
  ),
  'img.platesolve.use_blind_fallback': Help(
    key: 'img.platesolve.use_blind_fallback',
    title: 'Blind-solve fallback',
    body:
        'If a hint-based solve fails (mount pointing way off, polar alignment wrong, hint coordinates stale), the rig server first tries the cheaper rescues on the same frame: the last position it solved this session, then the hint with the image scale searched (for a wrong focal length), then a 30° and a 90° search around the hint. With this on, a frame none of those solve is retried with no hint at all — the solver searches the entire sky.\n\n'
        'Blind solves are slower (often 30-60s; the 90° stage gets 2x the timeout, a blind solve 5x) but rescue most bad-pointing situations. Recommended on except for very large sensors where blind solves can run out of timeout.',
    relatedSettings: ['img.platesolve.search_radius_deg'],
  ),
  'img.platesolve.max_iterations': Help(
    key: 'img.platesolve.max_iterations',
    title: 'Solve tries',
    body:
        'How many times Ara takes a picture and tries to plate solve it before centering gives up.\n\n'
        '5 is enough for most nights. Raise it if thin cloud often spoils a frame; lower it to give up sooner.\n\n'
        'After a meridian flip with Extra care on flips when you are away turned on, Ara always makes 5 tries, whatever this says.',
    relatedSettings: [
      'img.platesolve.retry_delay_sec',
      'img.platesolve.convergence_tolerance_arcsec',
    ],
  ),
  'img.platesolve.retry_delay_sec': Help(
    key: 'img.platesolve.retry_delay_sec',
    title: 'Wait between tries',
    body:
        'How long Ara waits before trying a failed plate solve again. 0 tries again right away.\n\n'
        'Set a wait (in seconds, up to 600) if passing cloud often spoils a frame and you would rather give it time to clear.',
    relatedSettings: ['img.platesolve.max_iterations'],
  ),
  'img.platesolve.convergence_tolerance_arcsec': Help(
    key: 'img.platesolve.convergence_tolerance_arcsec',
    title: 'Convergence tolerance',
    body:
        'How close to dead-center the target must be before centering stops. 60″ (1 arc-minute) is a good default for typical setups — tighter than the guider can correct, looser than the human eye can notice.\n\n'
        'Tighten to 30″ for narrowband mosaics where panel alignment matters; loosen to 120″ for wide-field RGB where 2′ is well within frame.',
    relatedSettings: ['img.platesolve.max_iterations'],
  ),

  // §63 OpenAstro Guider — help on the genuinely non-obvious controls. Host/port/profile
  // are self-explanatory; settle-time + force-calibration get help because
  // their behaviour interacts with §35 + §38 in non-obvious ways.
  'eq.guider.dither_main_px': Help(
    key: 'eq.guider.dither_main_px',
    title: 'Dither amplitude',
    body:
        'How far to shift the picture between exposures, in **main-camera pixels** (what moves in your frames). Ara turns it into guide-camera pixels with both image scales when it dithers, as PHD2 does. Larger amplitudes randomize fixed-pattern noise more but take longer to settle.\n\n'
        '* **3-5 px**: conservative. Settles fast on most mounts. 5 is the default.\n'
        '* **5-10 px**: aggressive. Better noise reduction in stacks; needs a stable mount + good RMS.\n'
        '* **>10 px**: usually overkill.',
    relatedSettings: [
      'eq.guider.dither_every_n_frames',
      'eq.guider.settle_arcsec',
    ],
  ),
  'eq.guider.settle_arcsec': Help(
    key: 'eq.guider.settle_arcsec',
    title: 'Settle threshold',
    body:
        'Once a dither completes, the guider is settled when the guide error stays inside this many **arc-seconds** for `settle_time` seconds. Arc-seconds mean the same on any guide scope; Ara turns them into guide-camera pixels when it dithers.\n\n'
        '1.5″ is the default. On a night of poor seeing a dither uses twice the recent guiding RMS instead when that is larger (up to 4″), so it can still settle.',
    relatedSettings: [
      'eq.guider.settle_time_sec',
      'eq.guider.settle_timeout_sec',
    ],
  ),
  'eq.guider.settle_timeout_sec': Help(
    key: 'eq.guider.settle_timeout_sec',
    title: 'Settle timeout',
    body:
        'How long to wait for the settle. If the guider has not settled by then, Ara waits once more while it guides; still unsettled, the next exposure starts and is marked "started unsettled". The plate-solve-failed notification (and guider-lost retry budget) take over from here if guide quality stays bad.\n\n'
        '60s is the default. Bump to 120-180s on slow mounts; drop to 30s if you\'d rather skip frames than burn time on a stuck guider.',
    relatedSettings: [
      'eq.guider.settle_arcsec',
      'safety.policies.guider_retry_timeout',
    ],
  ),
  // §63.5 guider-engine config — pushed to the guider daemon on connect.
  'eq.guider.guide_focal_length': Help(
    key: 'eq.guider.guide_focal_length',
    title: 'Guide focal length',
    body:
        'Focal length of the guide scope (mm). Combined with the guide-camera pixel size it sets the guider\'s arcsec/pixel scale, which OpenAstro Guider uses for star-mass thresholds and the guiding graph.\n\n'
        'Leave **0** to keep whatever the OpenAstro Guider guide profile already has. Set it to push your value on connect.',
    relatedSettings: ['eq.guider.guide_pixel_size'],
  ),
  'eq.guider.guide_pixel_size': Help(
    key: 'eq.guider.guide_pixel_size',
    title: 'Guide pixel size',
    body:
        'Pixel size of the guide camera (µm). With the guide focal length this gives the guider\'s arcsec/pixel scale.\n\n'
        'Leave **0** to keep the OpenAstro Guider guide profile default.',
    relatedSettings: ['eq.guider.guide_focal_length'],
  ),
  'eq.guider.ra_aggressiveness': Help(
    key: 'eq.guider.ra_aggressiveness',
    title: 'RA aggressiveness',
    body:
        'Fraction (0–1) of each measured RA error that OpenAstro Guider corrects per cycle. Lower values guide more gently (less prone to oscillation / chasing seeing); higher values track real drift faster.\n\n'
        '**0.7** is a good default. Drop toward 0.5 if guiding oscillates; raise toward 0.9 only on a stiff, well-behaved mount.',
    relatedSettings: ['eq.guider.dec_aggressiveness', 'eq.guider.minimum_move'],
  ),
  'eq.guider.dec_aggressiveness': Help(
    key: 'eq.guider.dec_aggressiveness',
    title: 'Dec aggressiveness',
    body:
        'Fraction (0–1) of each measured Dec error OpenAstro Guider corrects per cycle. Same idea as RA aggressiveness; Dec is often run a touch lower because of backlash near direction reversals.',
    relatedSettings: [
      'eq.guider.ra_aggressiveness',
      'eq.guider.dec_guide_mode',
    ],
  ),
  'eq.guider.minimum_move': Help(
    key: 'eq.guider.minimum_move',
    title: 'RA minimum move',
    body:
        'Smallest RA error (in guide pixels) OpenAstro Guider will react to. Errors below this are ignored, so the mount doesn\'t chase seeing noise.\n\n'
        '**~0.15 px** is typical. Raise it in poor seeing to calm the corrections; lower it only with a very stable mount + sky.',
    relatedSettings: ['eq.guider.ra_aggressiveness', 'eq.guider.dec_minimum_move'],
  ),
  'eq.guider.dec_minimum_move': Help(
    key: 'eq.guider.dec_minimum_move',
    title: 'Dec minimum move',
    body:
        'Smallest Dec error (in guide pixels) OpenAstro Guider will react to. Dec drifts slowly and most mounts have Dec backlash, so a dead band a little wider than RA\'s keeps the guider from reversing the worm for nothing.\n\n'
        '**0.15–0.3 px** is typical. If Dec corrections oscillate (overshoot, then correct back), raise it before lowering Dec aggressiveness.',
    relatedSettings: ['eq.guider.minimum_move', 'eq.guider.dec_aggressiveness', 'eq.guider.dec_guide_mode'],
  ),
  'eq.guider.dec_guide_mode': Help(
    key: 'eq.guider.dec_guide_mode',
    title: 'Dec guide mode',
    body:
        'How OpenAstro Guider corrects declination:\n\n'
        '* **Auto**: correct in whichever direction the error appears.\n'
        '* **North / South**: only ever push that direction. Useful on mounts with bad Dec backlash — pick the uphill side so backlash is always taken up.\n'
        '* **Off**: no Dec guiding (RA only).\n\n'
        '**After a meridian flip** the same drift can need the other direction, and a North or South mode then no longer corrects it. '
        'If the mode came from a measurement (**Get guiding ready** or the Guiding Assistant sets it when the backlash is too large to compensate), Ara sets it back to Auto before the mount flips and tells you. '
        'If you picked it in the settings, it stays and Ara warns you. With another mount it always goes back to Auto.\n\n'
        'Ara sends the mode to OpenAstro Guider, Auto too.',
    relatedSettings: ['eq.guider.dec_aggressiveness'],
  ),

  // #1298 — manual filter wheel: the labels ARE its filters.
  'eq.filterwheel.manual_filters': Help(
    key: 'eq.filterwheel.manual_filters',
    title: 'Manual filter wheel filters',
    body:
        'The **manual filter wheel** is for a filter drawer, slider or hand-turned wheel: there is no '
        'driver, so these names are its filters, in slot order. Blank slots at the end are ignored; a '
        'blank slot in the middle is shown as "Filter N" so the positions stay put.\n\n'
        '**How a change works.** When a run, the Imaging tab or a plate solve needs a different filter, '
        'Ara asks you to install it (a prompt on screen and a notification) and waits. Swap the filter, '
        'then press **"<name> is in"**. A run waits for as long as it takes; it does not fail. '
        '**Cancel swap** fails that one step instead, and its retries apply.\n\n'
        '**Which filter is in.** Ara remembers the last filter you confirmed, across restarts. If you '
        'swap by hand without being asked, tap the filter on the card so focus offsets and the FITS `FILTER` header '
        '(Imaging tab captures) stay right.\n\n'
        'Focus offsets and per-filter autofocus settings carry over from the profile\'s filter list.',
    relatedSettings: ['eq.filterwheel.slot_labels'],
  ),

  // §37.4 Filter Wheel slot labels.
  'eq.filterwheel.slot_labels': Help(
    key: 'eq.filterwheel.slot_labels',
    title: 'Filter wheel slot labels',
    body:
        'The name of each physical filter slot. When an Alpaca filter wheel connects, the names it '
        'reports replace these labels, so the wheel is the source of truth: to use your own names, '
        'set them in AlpacaBridge (`filterNames`). A slot the wheel leaves unnamed keeps its label '
        'here. With no wheel connected, these labels are what sequences and planning use. '
        'They flow through to several places:\n\n'
        '* **`\$\$FILTER\$\$` filename token** — e.g. `M31_L_60s.fits` uses the active slot\'s label.\n'
        '* **FITS-header `FILTER` keyword** — read by downstream stacking tools (DSS, Siril, PixInsight) to group frames per filter.\n'
        '* **Sequence per-filter exposure blocks** — sequences reference filters by label, so labels here must match the labels used in your sequence templates.\n'
        '* **calibration-set indexing** — matching darks and flats are found by filter.\n\n'
        '**Conventions** (not enforced):\n'
        '* Mono LRGB: `L`, `R`, `G`, `B`\n'
        '* Narrowband: `Hα` (or `Ha`), `OIII`, `SII`\n'
        '* Photometric: `U`, `B`, `V`, `R`, `I` (Johnson) or `u`, `g`, `r`, `i`, `z` (SDSS)\n\n'
        'Leave a slot blank if it\'s unused or unloaded.',
    relatedSettings: ['session.storage.filename_template'],
  ),

  // ── Camera electronics (img.electronics) — §50 sensor model ─────────────
  'img.electronics.sensor_name': Help(
    key: 'img.electronics.sensor_name',
    title: 'Sensor name',
    body:
        'The sensor model inside your camera (e.g. IMX571, IMX533). Purely a label — it does not change behavior — '
        'but it helps you confirm the electronic numbers below match the sensor they were measured for, '
        'since read noise and full-well figures published by manufacturers are always quoted per sensor model.',
  ),
  'img.electronics.read_noise': Help(
    key: 'img.electronics.read_noise',
    title: 'Read noise',
    body:
        'How much random noise (in electrons RMS) the camera adds every time it reads out a frame, at the gain below. '
        'Used by the exposure planner: with high read noise you need longer subs so sky background swamps the readout noise; '
        'with low read noise (modern CMOS at high gain) short subs cost almost nothing. '
        'Find it on the manufacturer\'s gain chart — read it off at the gain you actually image with.',
  ),
  'img.electronics.full_well': Help(
    key: 'img.electronics.full_well',
    title: 'Full-well capacity',
    body:
        'How many electrons one pixel can hold before it saturates (clips to pure white), at the gain below. '
        'Determines how bright a star can get before it burns out: higher full-well = more dynamic range in one sub. '
        'From the manufacturer\'s chart — it drops as gain rises, which is the trade-off against read noise.',
  ),
  'img.electronics.conversion_gain': Help(
    key: 'img.electronics.conversion_gain',
    title: 'Conversion gain',
    body:
        'How many electrons one ADU (one count in the image file) represents, at the gain setting below. '
        'This is the bridge between pixel values in your FITS files and real photon counts — the planner needs it '
        'to convert measured sky background into electrons per second. On the manufacturer\'s chart it\'s usually labeled "gain (e-/ADU)".',
  ),
  'img.electronics.gain_reference': Help(
    key: 'img.electronics.gain_reference',
    title: 'Gain these values apply at',
    body:
        'The camera gain setting the three numbers above were measured at. Sensor electronics change with gain — '
        'read noise falls, full-well shrinks, conversion gain scales — so the numbers are only valid as a set. '
        'Enter the gain you normally image with, and read all three values off the manufacturer\'s charts at that same gain.',
  ),
  'img.electronics.peak_qe': Help(
    key: 'img.electronics.peak_qe',
    title: 'Peak quantum efficiency',
    body:
        'The fraction of photons hitting the sensor that actually get detected, at the sensor\'s best wavelength (0–1, so 0.8 = 80%). '
        'Used when estimating how much signal a target will deliver in a given exposure. '
        'Manufacturers quote it as a percentage — a modern back-illuminated CMOS is typically 0.8–0.9.',
  ),

  // ── Flat panel (eq.flat) ────────────────────────────────────────────────
  'eq.flat.cover': Help(
    key: 'eq.flat.cover',
    title: 'Cover open / close',
    body:
        'Drives the panel\'s motorised cover (ASCOM OpenCover / CloseCover). Closed with the light on is how flats are '
        'taken; closed with the light off is your dark/bias position and how the scope is parked between sessions. '
        'Open it before imaging — a closed cover means every frame is blank. '
        'Both buttons disable while the cover is travelling, since it is a single motor and reversing mid-travel is '
        'how covers get jammed; Stop halts it where it is, and from there it can open or close. Some covers have no '
        'stop, and the page says so once you have tried it. Panels with no motorised cover (a bare light panel) do not show this row.',
  ),
  'eq.flat.light': Help(
    key: 'eq.flat.light',
    title: 'Calibrator light',
    body:
        'Turns the panel\'s illumination on or off (ASCOM CalibratorOn / CalibratorOff). Turning it on uses the current '
        'brightness, or full brightness if none has been set yet. Leave it off for darks and bias frames — stray light '
        'from the panel contaminates them. A dust cover with no light in it does not show this row.',
  ),
  'eq.flat.brightness': Help(
    key: 'eq.flat.brightness',
    title: 'Panel brightness',
    body:
        'Sets the illumination level, from 0 (off) to the panel\'s own maximum, which varies wildly between models — '
        'some go to 255, some to 100, some to tens of thousands. Brightness is what you tune to land the flat\'s '
        'average level on the auto-brightness target with a sane exposure time: too bright and short exposures hit '
        'shutter/rolling-shutter artefacts, too dim and flats take forever. The level is applied when you release the '
        'slider, not while dragging, because each change is a round-trip to the device. The control stays disabled '
        'until Ara has read the panel\'s maximum brightness (a second or two after connecting).',
  ),
  'eq.flat.auto_brightness_target': Help(
    key: 'eq.flat.auto_brightness_target',
    title: 'Auto-brightness target',
    body:
        'How bright the flat-capture routine makes each flat, as a share of the camera\'s full range, when it '
        'solves the panel brightness and exposure time. Half of the range keeps flats well-exposed: bright enough '
        'to have low noise, far enough from saturation to stay linear. '
        'This value is shared with the calibration system — edit it under Settings → Your night → Calibration.',
  ),
  'eq.flat.target_tolerance': Help(
    key: 'eq.flat.target_tolerance',
    title: 'Target tolerance',
    body:
        'How far (in percent) a flat\'s average level may drift from the target before the routine re-adjusts brightness '
        'or exposure. Tighter tolerance = more consistent flats but more adjustment iterations before capture starts. '
        'Shared with the calibration system — edit under Settings → Safety → Policies.',
  ),
  'eq.flat.frames_per_filter': Help(
    key: 'eq.flat.frames_per_filter',
    title: 'Frames per filter',
    body:
        'How many flat frames to capture for each filter. Flats are averaged (or median-stacked) into a master flat, '
        'and more frames means less noise injected by calibration — 20–50 is typical. '
        'Shared with the calibration system — edit under Settings → Safety → Policies.',
  ),

  // ── Guider (eq.guider) additions ────────────────────────────────────────
  'eq.guider.host': Help(
    key: 'eq.guider.host',
    title: 'Guider host',
    body:
        'Where the guiding software (PHD2 or the built-in OpenAstro Guider) is running. '
        '"localhost" means it runs on the rig computer itself — the normal setup. '
        'Only change this if you deliberately run the guider on a different machine on your network.',
  ),
  'eq.guider.port': Help(
    key: 'eq.guider.port',
    title: 'Guider port',
    body:
        'The TCP port of the guider\'s control interface. PHD2 and OpenAstro Guider both listen on 4400 by default. '
        'Only change it if you changed the port in the guider itself.',
  ),
  'eq.guider.profile': Help(
    key: 'eq.guider.profile',
    title: 'Guider profile',
    body:
        'Which equipment profile the guider should load when Ara connects it. Automatic uses the guider profile '
        'Ara names after the active Ara profile; pick one of the guider\'s own profiles (listed while the guider '
        'is connected) to pin it instead. Profiles in the guider hold its camera + mount selection and calibration '
        'data, so pointing at the wrong one connects the wrong hardware.',
  ),
  'eq.guider.dither_every_n': Help(
    key: 'eq.guider.dither_every_n',
    title: 'Dither every N frames',
    body:
        'After every N captured light frames, the guider nudges the telescope a few pixels in a random direction '
        'before the next exposure. When you later stack the frames, hot pixels and fixed-pattern noise land in different '
        'places on every sub and average away — dithering is the single cheapest quality upgrade in stacking. '
        '1 dithers after every frame (best quality, slowest); 3–5 is a good balance; 0 disables dithering.',
  ),
  'eq.guider.settle_time': Help(
    key: 'eq.guider.settle_time',
    title: 'Settle time',
    body:
        'After a dither or a new guide start, guiding must stay below the settle threshold for this many seconds '
        'before the next exposure begins. This stops a frame from starting while the mount is still recovering from the nudge. '
        'Too short risks trailed stars at the top of a frame; too long wastes imaging time.',
  ),
  'eq.guider.recal_on_flip': Help(
    key: 'eq.guider.recal_on_flip',
    title: 'Re-calibrate on meridian flip',
    body:
        'After a meridian flip the telescope is on the other side of the mount, so the guide camera\'s sense of '
        '"which way is west" is mirrored. Most modern setups can just flip the calibration data automatically, but some '
        'mount/guider combinations guide badly after a flip unless the guider re-runs a full calibration. '
        'Enable this if your first post-flip frames show guiding running away in Dec.',
  ),
  'eq.guider.setup_type': Help(
    key: 'eq.guider.setup_type',
    title: 'Guide setup',
    body:
        'How your guide camera sees the sky: through a separate guide scope riding on the main telescope, '
        'or through an off-axis guider (OAG) that picks off a corner of the main telescope\'s light path. '
        'This determines which focal length applies to guide pixels: a guide scope uses its own short focal length, '
        'an OAG uses the main telescope\'s. Getting it wrong makes every guiding error number meaningless. '
        'It also decides whether the guider is given the imaging rotator: only an OAG\'s guide camera turns with it.',
  ),
  'eq.guider.guide_camera': Help(
    key: 'eq.guider.guide_camera',
    title: 'Guide camera',
    body:
        'Which camera the guider uses to watch a guide star — pick your small guide camera here, never the main '
        'imaging camera. The list holds the guider\'s own detected drivers plus every camera found on an Alpaca '
        'server: the one in Alpaca host/port below and any that Discover Alpaca turns up, read through the rig. '
        'An Alpaca entry reads "Name (host:port/N)"; picking one also fills the Alpaca host and port so the guider '
        'is pointed at that server when you Apply. A plain "Alpaca Camera" with no host and port cannot be applied.',
  ),
  'eq.guider.guide_camera_id': Help(
    key: 'eq.guider.guide_camera_id',
    title: 'Guide camera ID',
    body:
        'The device identifier the guider uses to tell apart multiple cameras of the same model (e.g. two ZWO cameras '
        'on one rig). Usually filled automatically when you pick the camera; only edit it by hand if the guider keeps '
        'grabbing the wrong one of two identical cameras.',
  ),
  'eq.guider.guide_mount': Help(
    key: 'eq.guider.guide_mount',
    title: 'Guide mount',
    body:
        'The connection the guider uses to send correction pulses to the mount. "On-camera" means pulses travel through '
        'the ST-4 cable from guide camera to mount; an ASCOM/INDI/Alpaca mount entry means pulses go over the mount\'s own '
        'driver connection (generally more reliable and lets the guider know the pointing position). Alpaca mounts are '
        'listed only from the guide camera\'s server (or the Alpaca host/port below), because the guider talks to one '
        'Alpaca server per profile.',
  ),
  'eq.guider.aux_mount': Help(
    key: 'eq.guider.aux_mount',
    title: 'Aux mount',
    body:
        'An optional second mount connection used only to READ pointing information (where the telescope is aimed), '
        'while guide pulses still go through the guide-mount connection above. Useful with ST-4 guiding, where the pulse '
        'cable carries no position data: the aux connection lets the guider auto-flip calibration after a meridian flip.',
  ),
  'eq.guider.rotator': Help(
    key: 'eq.guider.rotator',
    title: 'Rotator',
    body:
        'Only for an off-axis guider. The guider assumes the rotator you give it turns the GUIDE camera, and rotates '
        'its calibration by every move so guiding keeps the right direction. With an OAG that is true, so pick the '
        'imaging rotator here. With a separate guide scope it is false: the guide camera never turns, and handing the '
        'guider the imaging rotator makes it rotate a good calibration — every dither then spirals and frames trail. '
        'Ara therefore only offers this on an OAG and tells the guider "None" otherwise.',
  ),
  'eq.guider.alpaca_host': Help(
    key: 'eq.guider.alpaca_host',
    title: 'Alpaca host',
    body:
        'The address of the Alpaca bridge the guider uses to reach cameras and mounts over the network. '
        'On a standard rig this is the rig computer itself (127.0.0.1). Filled for you when you pick an Alpaca guide '
        'camera from the list; type it only when your devices are served by an Alpaca server the list does not show.',
  ),
  'eq.guider.alpaca_port': Help(
    key: 'eq.guider.alpaca_port',
    title: 'Alpaca port',
    body:
        'The port of the Alpaca bridge (default 6800 on an OpenAstro rig, 11111 for a stock ASCOM Remote server). '
        'Must match what the bridge actually listens on — see its own web setup page.',
  ),

  // ── Safety monitor (eq.safety) ──────────────────────────────────────────
  'eq.safety.on_unsafe': Help(
    key: 'eq.safety.on_unsafe',
    title: 'On unsafe',
    body:
        'What happens the moment the safety monitor reports UNSAFE (rain, clouds, power problem — whatever the device '
        'watches): typically pause the sequence, park the mount and close the dome. This is the reaction '
        'chain that protects the equipment when you\'re asleep — configure the details under Settings → Safety → Policies.',
  ),
  'eq.safety.auto_resume': Help(
    key: 'eq.safety.auto_resume',
    title: 'Auto-resume when safe',
    body:
        'Whether the sequence starts back up on its own after the safety monitor returns to SAFE (e.g. the clouds pass). '
        'With this off, an unsafe event ends your night until you intervene. With it on, the resume delay below is honored '
        'first so a flickering sensor can\'t start and stop the plan. With a dome, the plan starts back up only if the dome reads '
        'fully open: Ara never opens it. Open it yourself, then press Resume.',
  ),
  'eq.safety.resume_delay': Help(
    key: 'eq.safety.resume_delay',
    title: 'Resume delay',
    body:
        'How many minutes of continuous SAFE the monitor must report before an auto-resume actually happens. '
        'Weather rarely clears instantly — a passing gap in clouds can read SAFE for a minute and then rain again. '
        '10–15 minutes is a sensible floor for rain sensors.',
  ),

  // ── Weather (eq.weather) ────────────────────────────────────────────────
  'eq.weather.triggers_safety': Help(
    key: 'eq.weather.triggers_safety',
    title: 'Weather triggers safety',
    body:
        'When enabled, bad weather readings (wind, humidity, dew point below) are treated exactly like a safety-monitor '
        'UNSAFE: the sequence pauses and the protective reactions run. When disabled, weather is displayed for your '
        'information only and never interrupts a session.',
  ),
  'eq.weather.wind_max': Help(
    key: 'eq.weather.wind_max',
    title: 'Wind speed max',
    body:
        'Above this wind speed the conditions count as unsafe (if weather triggers safety). Wind shakes the telescope '
        'and ruins subexposures long before it endangers equipment — typical limits are 20–40 km/h depending on how '
        'sheltered the site is and how big a sail your telescope tube is.',
  ),
  'eq.weather.humidity_max': Help(
    key: 'eq.weather.humidity_max',
    title: 'Humidity max',
    body:
        'Above this relative humidity the conditions count as unsafe (if weather triggers safety). Very high humidity '
        'means imminent dew on optics and electronics; 85–95% is a common threshold, lower if you have no dew heaters.',
  ),
  'eq.weather.dewpoint_margin': Help(
    key: 'eq.weather.dewpoint_margin',
    title: 'Dew-point margin',
    body:
        'The minimum gap between air temperature and dew point before conditions count as unsafe. When the two meet, '
        'water condenses on everything — corrector plates first. A 2–3 °C margin gives dew heaters time to keep up; '
        'increase it if your optics dew over regularly.',
  ),

  // ── Filter set (eq.filterset) ───────────────────────────────────────────
  'eq.filterset.name': Help(
    key: 'eq.filterset.name',
    title: 'Filter name',
    body:
        'The display name for this filter wheel slot (L, R, G, B, Ha, OIII, SII…). Used everywhere a frame is labeled: '
        'file names, the library, planning. Keep it short and consistent — the name is written into every FITS header, '
        'and stacking software groups frames by it.',
  ),
  'eq.filterset.kind': Help(
    key: 'eq.filterset.kind',
    title: 'Filter kind',
    body:
        'What type of filter this is: broadband (L/R/G/B — passes wide swaths of the spectrum) or narrowband '
        '(Ha/OIII/SII — passes a few nanometers around one emission line). The planner uses the kind to model how '
        'moonlight affects each filter: narrowband shrugs off moonlight that would wash out broadband completely.',
  ),
  'eq.filterset.bandwidth': Help(
    key: 'eq.filterset.bandwidth',
    title: 'Bandwidth',
    body:
        'For narrowband filters: how wide the passband is, in nanometers (a "7nm Ha" filter → 7). Tighter bandwidth '
        'means darker sky background and better moon resistance, at the cost of needing longer exposures. '
        'Leave 0 to use a sensible default for the filter\'s kind.',
  ),

  // ── Autofocus additions (img.autofocus) ─────────────────────────────────
  'img.autofocus.exposure': Help(
    key: 'img.autofocus.exposure',
    title: 'AF exposure time',
    body:
        'The exposure length for each autofocus test frame. It needs enough stars for a reliable HFR measurement but '
        'no longer — the whole focus run takes number-of-steps × this. 2–5 s works for most broadband setups; '
        'narrowband filters may need 5–15 s to show enough stars.',
  ),
  'img.autofocus.binning': Help(
    key: 'img.autofocus.binning',
    title: 'AF binning',
    body:
        'Pixel binning for autofocus frames. Binning 2 combines each 2×2 block of pixels, quadrupling sensitivity and '
        'quartering download time — focus doesn\'t need full resolution, it needs star brightness, so 2 is a good default.',
  ),
  'img.autofocus.filter': Help(
    key: 'img.autofocus.filter',
    title: 'Filter for AF',
    body:
        'Which filter to autofocus through. Focusing through a bright broadband filter (typically L) is faster and more '
        'reliable than through narrowband, and per-filter focus offsets then adjust for the others. '
        'Leave empty to focus through whatever filter is currently in place.',
  ),

  // ── Imaging defaults additions (imaging.defaults) ───────────────────────
  'imaging.defaults.exposure': Help(
    key: 'imaging.defaults.exposure',
    title: 'Default exposure',
    body:
        'The exposure length a plain capture starts at, and the fallback for plans. A plan takes the length recommended '
        'for your telescope, camera, filter and sky. It uses this one when the Optics are not set, or when you pick Basic.',
  ),
  'imaging.defaults.frame_type': Help(
    key: 'imaging.defaults.frame_type',
    title: 'Default frame type',
    body:
        'What kind of frame a plain capture takes by default: LIGHT (the actual image of the sky), DARK (shutter closed, '
        'for calibrating sensor noise), FLAT (evenly lit, for calibrating dust and vignetting) or BIAS (shortest possible '
        'exposure, for readout signature). The type is stamped into the FITS header and drives how the library and '
        'stacking software treat the frame.',
  ),
  'imaging.defaults.cooling_target': Help(
    key: 'imaging.defaults.cooling_target',
    title: 'Cooling target temperature',
    body:
        'The sensor temperature the camera cooler drives to at session start. Colder = less thermal noise, but the '
        'cooler must be able to HOLD it all night — pick a target ~25–30 °C below your warmest ambient, and keep it '
        'consistent across nights so your dark library matches your lights.',
  ),

  // ── Plate solving additions (img.platesolve) ────────────────────────────
  'img.platesolve.solver_path': Help(
    key: 'img.platesolve.solver_path',
    title: 'Where to find the solver',
    body:
        'The path to the astrometry solver executable on the rig computer. The default is where the OpenAstro Ara '
        'installer puts it — only change this if you installed a different solver (e.g. a system astrometry.net) '
        'and want Ara to use that instead.',
  ),
  'img.platesolve.index_path': Help(
    key: 'img.platesolve.index_path',
    title: 'Index download path',
    body:
        'Where the solver\'s star index files live. Indexes are the star catalogs the solver matches your image against '
        '— without the right index scale for your field of view, solving fails. They are downloaded once and can be '
        'several GB, so on a Pi keep them on the external drive.',
  ),
  'img.platesolve.timeout': Help(
    key: 'img.platesolve.timeout',
    title: 'Solver timeout',
    body:
        'How long one solve attempt may run before it\'s abandoned. A healthy solve with a good position hint finishes '
        'in seconds; a blind solve of an unknown field can legitimately take much longer. If centering keeps timing out, '
        'check the search radius and that the right index files are installed before raising this.',
  ),

  // ── Optics (imaging.optics) ─────────────────────────────────────────────
  'imaging.optics.focal_length': Help(
    key: 'imaging.optics.focal_length',
    title: 'Focal length',
    body:
        'Your telescope\'s native focal length in millimeters (before any reducer or barlow — that factor is entered '
        'separately below). Together with the pixel size this sets the image scale (arcsec/pixel) that framing, '
        'plate solving and guiding math all depend on. It\'s printed on the telescope or in its manual.',
  ),
  'imaging.optics.reducer': Help(
    key: 'imaging.optics.reducer',
    title: 'Reducer / barlow factor',
    body:
        'The magnification factor of anything between telescope and camera: 0.8 for a 0.8× focal reducer, 2 for a 2× '
        'barlow, 1 for nothing. Effective focal length = native focal length × this factor — get it wrong and every '
        'field-of-view preview and image-scale number is wrong with it.',
  ),
  'imaging.optics.aperture': Help(
    key: 'imaging.optics.aperture',
    title: 'Aperture',
    body:
        'The diameter of your telescope\'s objective in millimeters. With focal length it gives the focal ratio (f/number), '
        'which drives exposure planning: an f/5 system collects light 4× faster than f/10. '
        'Also printed on the telescope (e.g. "80/480" = 80 mm aperture, 480 mm focal length).',
  ),
  'imaging.optics.sensor_width': Help(
    key: 'imaging.optics.sensor_width',
    title: 'Sensor width',
    body:
        'Your camera sensor\'s width in pixels (e.g. 6248 for an IMX571 camera). Used with pixel size and focal length '
        'to compute your true field of view for framing and mosaic planning. Usually filled automatically when the '
        'camera connects; enter it manually only for planning without the camera attached.',
  ),
  'imaging.optics.sensor_height': Help(
    key: 'imaging.optics.sensor_height',
    title: 'Sensor height',
    body:
        'Your camera sensor\'s height in pixels (e.g. 4176 for an IMX571 camera). Used with pixel size and focal length '
        'to compute your true field of view for framing and mosaic planning.',
  ),
  'imaging.optics.pixel_size': Help(
    key: 'imaging.optics.pixel_size',
    title: 'Pixel size',
    body:
        'The physical size of one sensor pixel in micrometers (µm) — e.g. 3.76 for an IMX571. With focal length this '
        'sets the image scale: scale(″/px) = 206.265 × pixel size ÷ focal length. Aim for roughly 1–2″/px for deep-sky '
        'work; the number is in your camera\'s spec sheet.',
  ),

  // ── Active profile (profile.active) ─────────────────────────────────────
  'profile.active.name': Help(
    key: 'profile.active.name',
    title: 'Profile name',
    body:
        'The name of the equipment profile currently active on the server. A profile bundles everything about one rig '
        'configuration — equipment selection, optics, storage, safety policies — so you can keep separate profiles for '
        'different telescopes or cameras and switch between them.',
  ),
  'profile.active.available': Help(
    key: 'profile.active.available',
    title: 'Profiles on this server',
    body:
        'All equipment profiles stored on the connected server. Only one is active at a time; switching profiles '
        'reconfigures the whole rig (equipment, optics, storage paths) to that profile\'s settings. '
        'Create a new profile per distinct hardware combination rather than editing one back and forth.',
  ),
  'profile.active.metadata': Help(
    key: 'profile.active.metadata',
    title: 'Profile details',
    body:
        'Bookkeeping for the active profile: when it was created, when any setting in it last changed, and its unique ID. '
        'The ID is what backups and logs reference — useful when reporting a problem or restoring a snapshot.',
  ),

  // ── Site additions (safety.site) ────────────────────────────────────────
  'safety.site.site_name': Help(
    key: 'safety.site.site_name',
    title: 'Site name',
    body:
        'A label for this observing location ("Backyard", "Dark-site field"). Written into FITS headers and shown in '
        'session logs, so frames from different locations stay distinguishable in your archive.',
  ),
  'safety.site.latitude': Help(
    key: 'safety.site.latitude',
    title: 'Latitude',
    body:
        'Your observing site\'s latitude in decimal degrees (north positive, e.g. 33.45; south negative). Everything '
        'that computes where objects are in YOUR sky flows from this: target altitude curves, meridian flip timing, '
        'polar alignment. A phone GPS reading is plenty accurate.',
  ),
  'safety.site.longitude': Help(
    key: 'safety.site.longitude',
    title: 'Longitude',
    body:
        'Your observing site\'s longitude in decimal degrees (east positive, west negative — most of the Americas is '
        'negative). With latitude it anchors all sky calculations; errors shift the whole night\'s timing (transit times, '
        'twilight) rather than breaking anything obvious, so double-check the sign.',
  ),
  'safety.site.elevation': Help(
    key: 'safety.site.elevation',
    title: 'Elevation',
    body:
        'Height above sea level in meters. Used in atmospheric refraction corrections near the horizon — a small '
        'effect, so an estimate from a map is fine.',
  ),
  'safety.site.time_zone': Help(
    key: 'safety.site.time_zone',
    title: 'Time zone',
    body:
        'The IANA time zone of the site (e.g. America/Denver). Determines how "tonight" is defined and how local clock '
        'times are shown; using the region name (not a fixed UTC offset) keeps daylight-saving transitions correct.',
  ),
  'safety.site.permanent_pier': Help(
    key: 'safety.site.permanent_pier',
    title: 'Permanent pier',
    body:
        'Turn this on when the mount stays on a fixed pier and keeps its polar alignment from night to night. '
        'Simple Mode\'s Preflight then skips the polar alignment step. It is saved in the rig\'s site profile, '
        'so every device connected to the rig agrees, and Simple Mode\'s own switch is the same setting.',
  ),
  'safety.site.horizon_azimuth': Help(
    key: 'safety.site.horizon_azimuth',
    title: 'Horizon point — azimuth',
    body:
        'The compass direction of one point on your custom horizon (0° = north, 90° = east, 180° = south, 270° = west). '
        'Add a point wherever a tree, roof or hill blocks the sky; the planner will not schedule targets behind it.',
  ),
  'safety.site.horizon_altitude': Help(
    key: 'safety.site.horizon_altitude',
    title: 'Horizon point — altitude',
    body:
        'How high (in degrees above the ideal horizon) the obstruction reaches at this azimuth. The planner treats '
        'everything below this line as unobservable from your site — e.g. a 25° tall tree line to the east means eastern '
        'targets only become schedulable once they climb above 25°.',
  ),

  // ── Notifications additions (session.notifications) ─────────────────────
  'session.notifications.pushover_user_key': Help(
    key: 'session.notifications.pushover_user_key',
    title: 'Pushover user key',
    body:
        'Your personal user key from pushover.net (shown on the dashboard after you log in) — it identifies which '
        'phone/account receives the notifications. Pair it with an application API token created for OpenAstro Ara. '
        'The key stays on your rig server and is only ever sent to Pushover itself.',
  ),
  'session.notifications.telegram_chat_id': Help(
    key: 'session.notifications.telegram_chat_id',
    title: 'Telegram chat ID',
    body:
        'The numeric ID of the Telegram chat that should receive alerts. Easiest way to find it: message your bot, '
        'then open https://api.telegram.org/bot<token>/getUpdates in a browser and read "chat":{"id":…} from the reply. '
        'Group chats have negative IDs — include the minus sign.',
  ),

  'safety.policies.expected_flip_slew_s': Help(
    key: 'safety.policies.expected_flip_slew_s',
    title: 'Expected flip-slew duration',
    body:
        'How long your mount typically takes to perform the meridian-flip slew itself. The scheduler blocks out this '
        'window when planning exposures around the flip, so a frame never starts that the flip would interrupt. '
        'Time one real flip with a stopwatch and add a few seconds of margin.',
  ),
  'safety.policies.unattended_shutdown_wait_min': Help(
    key: 'safety.policies.unattended_shutdown_wait_min',
    title: 'Unattended shutdown wait',
    body:
        'When a failure pauses a run and it waits for you, Ara waits this many minutes for a sign of you, then puts '
        'the rig to bed: it stops the guider, parks the mount, warms the camera and disconnects the equipment. Opening '
        'the app, closing the alert or any command starts the full wait again for as long as the run still waits for '
        'you. Resume or Stop ends it. A notice comes 5 minutes before the shutdown.\n\n'
        'After the shutdown nothing counts down until a run pauses for a new failure. A pause of your own, a step that '
        'waits for you on purpose, and Stop Mount start no countdown.',
  ),
  'session.filenames.datetime_token': Help(
    key: 'session.filenames.datetime_token',
    title: 'Date & time in filenames',
    body:
        'Every filename always includes the capture timestamp. It\'s what keeps names unique (two frames can never '
        'collide) and makes an alphabetical file listing also a chronological one — which stacking tools and your own '
        'sanity both rely on. That\'s why it can\'t be removed from the template.',
  ),
  'session.filenames.always_written': Help(
    key: 'session.filenames.always_written',
    title: 'Always written',
    body:
        'Regardless of your filename template, the essentials are always recorded WITH each frame: frame type, '
        'exposure, gain, filter, binning, capture time and temperature all go into the FITS header itself. '
        'The filename is for humans browsing folders; the header is what software actually reads — so a minimal '
        'filename template never loses data.',
  ),

  // ── Live gear controls (§25.5.5 device panels) ──────────────────────────
  'eq.camera.cooler': Help(
    key: 'eq.camera.cooler',
    title: 'Camera cooler',
    body:
        'Cooled astronomy cameras have a thermoelectric cooler (TEC) behind the sensor. Turning it on drives the '
        'sensor down to the target temperature, which dramatically reduces thermal noise — hot pixels and background '
        'glow roughly halve for every 5–6 °C of cooling. Turn it on well before imaging (it takes a few minutes to '
        'reach target), and let the camera WARM UP gradually before powering off on humid nights so dew doesn\'t '
        'condense on the cold sensor window.',

    driverNotes: {
      'ZWO':
          'Cooled ZWO models ("Pro" suffix, e.g. ASI2600MC/MM Pro) regulate to a set-point and also '
          'report cooler power. The Mini-series guide cameras (120/174/290 Mini) have no cooler — '
          'this switch will not appear for them.',
      'ToupTek':
          'The ATR2600M is a cooled deep-sky camera; the GPCMOS guide camera is uncooled. ToupTek '
          'coolers report power draw — a cooler pinned at 100% cannot hold the target; raise it.',
      'QHY':
          'The QHY268C is cooled with set-point regulation. The miniCam8M runs a compact cooler — '
          'expect a smaller delta below ambient than a full-size cooled camera.',
      'Player One':
          'The Ceres 462M and Uranus-C PRO are planetary/guide-class cameras without TEC cooling — '
          'cooling controls will not appear.',
      'SVBONY': 'The SV905C2 has no cooler — cooling controls will not appear.',
    },
  ),
  'eq.camera.cooler_target': Help(
    key: 'eq.camera.cooler_target',
    title: 'Cooler target temperature',
    body:
        'The sensor temperature the cooler drives to and holds. Colder is quieter, but the cooler can only remove '
        '~30–35 °C below ambient — set a target it can hold ALL night at your warmest expected temperature, or the '
        'noise level will drift between frames. Just as important: use the SAME target every night, so your dark '
        'calibration frames match your lights. −10 °C is a common year-round choice in temperate climates.',

    driverNotes: {
      'ZWO':
          'ZWO Pro coolers manage ~30–35 °C below ambient. A year-round −10 °C target is the common '
          'choice; the driver ramps gently on its own, so no manual stepping is needed.',
      'ToupTek':
          'ToupTek cooled cameras hold ~30 °C below ambient. Watch the reported cooler power: '
          'sustained 100% means the target is too ambitious for tonight\'s ambient temperature.',
      'QHY':
          'QHY recommends conservative set-points and gradual warm-up; the driver handles ramping. '
          'Keep the same target across nights so your dark library stays valid.',
    },
  ),
  'eq.camera.readout_mode': Help(
    key: 'eq.camera.readout_mode',
    title: 'Readout mode',
    body:
        'Many cameras offer several ways to read the sensor out, trading noise against dynamic range or speed. '
        'The mode names in this list come straight from your camera\'s driver, so they differ by brand — ZWO, '
        'ToupTek, QHY and others each use their own labels ("Normal", "Low noise", "High DR", "HCG", …). '
        'Whatever the name, the right choice for deep-sky imaging is usually the lowest-read-noise mode; '
        'planetary/lucky imaging favors a fast mode. IMPORTANT: the mode changes the sensor\'s noise signature, so '
        'darks, flats and lights must all be captured in the SAME readout mode.',

    driverNotes: {
      'ZWO':
          'ZWO cameras typically expose "Normal" plus low-noise/high-DR variants; the 2600-class '
          'sensors are effectively zero-glow in any mode. Deep-sky: pick the lowest-read-noise mode '
          'and keep gain at the HCG threshold (100 on the 2600 series).',
      'ToupTek':
          'ToupTek drivers commonly list modes like "CMS" (low conversion noise) and "HDR". '
          'For deep-sky the low-noise mode is the usual choice; note ToupTek mode changes can also '
          'alter the usable gain range shown below.',
      'QHY':
          'QHY exposes readout modes prominently (e.g. "PhotoGraphic", "High Gain", "Extend Full Well" '
          'on the 268-class). These change read noise AND full-well substantially — re-check your '
          'camera-electronics numbers after switching, and rebuild darks.',
      'Player One':
          'Player One planetary/guide cameras usually run a single fast readout path — if only one '
          'mode is listed, there is nothing to choose.',
      'SVBONY':
          'The SV905C2 is a guide camera with a single readout path — if only one mode is listed, '
          'there is nothing to choose.',
    },
  ),
  'eq.mount.tracking': Help(
    key: 'eq.mount.tracking',
    title: 'Tracking',
    body:
        'When on, the mount continuously turns at sidereal rate to counteract Earth\'s rotation, keeping stars '
        'stationary in the frame — without it every exposure longer than a second trails. Tracking is normally '
        'managed automatically (on after a slew, off when parked); this switch is the manual override. '
        'A mount left tracking unattended will eventually point at the ground or hit the pier — that\'s what the '
        'safety-policy limits are for.',

    driverNotes: {
      'ZWO':
          'The AM-series are harmonic-drive mounts: no counterweights and high torque, but harmonic '
          'gears have larger fast-moving periodic error than worm drives — guiding is effectively '
          'mandatory for imaging, with short (0.5–1 s) guide exposures working best.',
      'iOptron':
          'iOptron HEM/HAE harmonic mounts behave like the AM series: no counterweight, guide with '
          'short exposures. The HAE29C\'s encoders (EC models) largely remove periodic error.',
      'Celestron':
          'The CGX-L is a worm-drive mount: smooth long-period error that guides out easily, but it '
          'needs proper balancing (slightly east-heavy) for best tracking.',
      'Sky-Watcher':
          'The HEQ5 PRO tracks well once belt-modded and balanced; SynScan connections can be over '
          'USB/serial or Wi-Fi — the wired path is more reliable for all-night sessions.',
    },
  ),
  'eq.mount.goto': Help(
    key: 'eq.mount.goto',
    title: 'GoTo coordinates',
    body:
        'Slews the mount to the entered right ascension (in hours, 0–24) and declination (in degrees, −90 to +90). '
        'Both are JNow: the coordinates of today\'s sky. A catalogue usually gives J2000, and those numbers land about '
        'a third of a degree off here; type them in the Planning flow instead. Ara converts the target to the '
        'coordinates your mount uses, so the position shown above can differ a little from what you typed.\n\n'
        'This is a raw coordinate slew — no plate-solve verification afterward, so the target lands only as accurately '
        'as your alignment. For framing a target for imaging, prefer the Planning flow, which slews AND centers with '
        'plate solving. Never GoTo blindly with the telescope near obstructions.',

    driverNotes: {
      'ZWO':
          'AM-series harmonic mounts slew fast and hard — make especially sure the imaging train '
          'clears the tripod/pier before a large GoTo, as there is no counterweight to remind you '
          'of the swing envelope.',
      'Sky-Watcher':
          'Over SynScan the GoTo accuracy depends on the hand-controller/app alignment model; a '
          'plate-solved centering pass after the slew is strongly recommended.',
    },
  ),
  'eq.mount.manual_move': Help(
    key: 'eq.mount.manual_move',
    title: 'Manual movement',
    body:
        'Nudges the mount in the chosen direction at the selected speed while you hold the button — for centering a '
        'star by eye or testing that the mount responds. The speed chips are in degrees per second, taken from the '
        'rates the mount itself reports: a mount that accepts any speed up to its maximum gets percentage presets of '
        'that maximum (low ones for fine centering, 100% for crossing the sky), while a mount with fixed steps shows '
        'exactly those steps. Speeds are limited to what both axes accept wherever the mount allows it, so a diagonal '
        'press moves both axes. The '
        'center button is an immediate all-stop. If this app or its connection to the rig drops while you hold an '
        'arrow, the mount stops by itself within about a second. The arrows are off while a plan runs, while guiding '
        'and during polar alignment; the center button always works.',
  ),
  'eq.dome.shutter': Help(
    key: 'eq.dome.shutter',
    title: 'Dome shutter',
    body:
        'Opens or closes the dome\'s shutter (or the roof on a roll-off). The shutter is the weather barrier: '
        'with "Pause + park + close dome", Ara closes it in unsafe conditions once the mount is parked. Ara never opens it '
        'after bad weather, and End Night leaves it as it is. '
        'Opening manually is fine for setup — just remember an open shutter with safety monitoring disabled means '
        'nothing will protect the telescope if weather turns.',
  ),
  'eq.dome.follow': Help(
    key: 'eq.dome.follow',
    title: 'Follow the mount',
    body:
        'Ara turns the dome so the slit stays in front of the telescope: after a mount slew, after a meridian flip, '
        'and while tracking whenever the slit falls behind by more than the tolerance. Turning the dome by hand, '
        'parking it, sending it home, stopping it or disconnecting it turns following off, and so do an emergency '
        'stop, an unsafe-weather reaction and a geometry that puts the telescope outside the dome. A dropped connection '
        'leaves it on, and following resumes when the dome reconnects. It needs a dome that can turn to an azimuth and a '
        'dome radius in the geometry below. Roll-off roofs and clamshells have nothing to turn.',
  ),
  'eq.dome.geometry': Help(
    key: 'eq.dome.geometry',
    title: 'Dome geometry',
    body:
        'Where the slit has to be depends on the radius of the dome, where the telescope sits inside it, and (on a '
        'German equatorial mount) the mount axis offsets, because the telescope swings to a different spot on each '
        'side of the pier. Measure from the center of the dome: north, east and up are positive. A telescope placed '
        'outside the radius of the dome is refused.',
  ),
  'eq.dome.tolerance': Help(
    key: 'eq.dome.tolerance',
    title: 'Dome tolerance',
    body:
        'How far the slit may fall behind the telescope before the dome turns again, in degrees. A larger value turns '
        'the dome less often. With Turn during mount slews on, the dome starts turning while the mount is still '
        'slewing; otherwise it turns once the mount has finished.',
  ),
  'eq.rotator.reverse': Help(
    key: 'eq.rotator.reverse',
    title: 'Reverse direction',
    body:
        'Flips which way the rotator turns for a positive angle change. Needed when the rotator is mounted mirrored '
        '(e.g. on the far side of an off-axis guider) so that "rotate to 30°" turns the camera the way the software '
        'expects. If plate-solved rotation angles keep moving AWAY from the requested angle, this is the fix.',
  ),
  'eq.rotator.move': Help(
    key: 'eq.rotator.move',
    title: 'Move / Sync',
    body:
        'Move turns the rotator to the entered angle. Sync does NOT move anything — it tells the rotator "your '
        'current position IS this angle", re-zeroing its scale, typically after a plate solve measured the true sky '
        'angle. Use Sync to calibrate, Move to actually rotate the camera for framing. Stop halts it where it is; it '
        'always works, also while a plan runs.',

    driverNotes: {
      'ZWO':
          'The ZWO CAA reports mechanical angle only — always Sync after a plate solve so sky-angle '
          'moves land correctly.',
      'WandererAstro':
          'The WandererRotator Mini is gear-driven with some backlash; approaching the target angle '
          'from the same direction each time gives the most repeatable framing.',
    },
  ),
  'eq.rotator.sky_angle': Help(
    key: 'eq.rotator.sky_angle',
    title: 'Sky angle vs mechanical',
    body:
        'With this checked, the angle you enter is a SKY position angle (0° = north up in the image, as used by '
        'framing tools and plate solvers) and the software translates it to the right mechanical position. Unchecked, '
        'the angle goes to the rotator hardware raw. Use sky angle for framing targets; mechanical only for testing '
        'the device itself.',
  ),
  'eq.focuser.move': Help(
    key: 'eq.focuser.move',
    title: 'Move focuser',
    body:
        'Drives the focuser to the entered position (absolute focusers, in motor steps) or by a signed step count '
        '(relative focusers, negative = inward). Moving changes focus — mid-sequence this ruins the current frame, so '
        'it\'s a setup/testing control; during sessions the autofocus routine owns the focuser. If you don\'t know '
        'your rough focus position, move in big steps toward smaller star donuts, then let autofocus finish the job.',

    driverNotes: {
      'ZWO':
          'The ZWO EAF is an absolute focuser (positions 0–60000 by default). If positions seem '
          'mirrored, reverse direction in the driver rather than remembering "backwards" offsets.',
      'ToupTek':
          'The ToupTek AAF is absolute with a configurable max step; check its backlash setting — '
          'a few tens of steps of backlash compensation noticeably improves autofocus V-curves.',
      'Gemini':
          'The Gemini Automatic Astro Focuser Pro is absolute; its high step resolution means '
          'autofocus step sizes need to be larger than you might expect.',
      'Astroasis':
          'The Oasis Focuser reports temperature from its probe — useful for temperature-triggered '
          'refocus without a separate sensor.',
    },
  ),

  // ─── Display ───
  'app.night_mode': Help(
    key: 'app.night_mode',
    title: 'Night mode',
    body:
        'Turns the whole app red so it doesn\'t wreck your dark adaptation at the eyepiece.\n\n'
        'Your eyes take 20–30 minutes to fully dark-adapt, and one look at a white screen '
        'resets that. Deep red light is the one colour your night vision barely responds to, '
        'so a red display lets you drive the rig between subs without starting the clock over.\n\n'
        '**Toggling it:** this switch, the moon button beside the equipment chips in the top '
        'bar, or **Ctrl+N** (**⌘N** on a Mac) from anywhere in the app. The choice is '
        'remembered for next launch.\n\n'
        'The sky map is a native browser view that Ara can\'t paint over, so it gets a matching '
        'red tint applied inside the map itself.\n\n'
        'For the deepest red, also turn your monitor\'s brightness right down — a dim red screen '
        'beats a bright one, and no software filter can undo a backlight at full blast.',
  ),

  'app.newer_version': Help(
    key: 'app.newer_version',
    title: 'Newer versions of the app',
    body:
        'At most once a day the app asks one internet address whether a newer version of the app is out. '
        'If there is one, a short message with a link to the download page shows while no plan runs. Close '
        'the message, and that version is not shown again. The app downloads and installs nothing itself.\n\n'
        'With a beta you hear of newer betas and of the final version. With a final version you never hear '
        'of a beta.\n\n'
        'The request says nothing about you or your rig. Without internet the app says nothing and works as '
        'usual. This switch is kept on this device.',
    relatedSettings: ['app.updates.newer_version'],
    keywords: ['update', 'newer version', 'beta', 'release'],
  ),

  // ── Rig limits & bridge (profile.rig) ───────────────────────────────────
  'profile.rig.settle': Help(
    key: 'profile.rig.settle',
    title: 'Settle time after a slew',
    body:
        'After a slew the mount still shakes a little. Ara waits this long before it goes on. '
        'Leave it empty for the default of 5 seconds; 0 does not wait at all.\n\n'
        'After a meridian flip Ara uses the time set for the flip.',
    keywords: ['settle', 'shake', 'vibration', 'slew'],
  ),
  'profile.rig.rotator_limits': Help(
    key: 'profile.rig.rotator_limits',
    title: 'Rotator limits',
    body:
        'The camera\'s cables turn with the rotator. With both angles set, Ara turns it inside them, says so when a '
        'target needs an angle outside, and stops a rotator that turns the other way round.\n\n'
        'They are the rotator\'s own (mechanical) angles, not the sky angle. The range runs up from the minimum to '
        'the maximum: -170 to 170 is almost a full turn, 350 to 10 is 20 degrees across zero.\n\n'
        'Ara cannot see a cable that is already wound, so start with the cables free. Changing Reverse changes what '
        'the angles mean: set the limits again after it.',
    relatedHelpKeys: ['eq.rotator.reverse', 'eq.rotator.sky_angle'],
    keywords: ['cable wrap', 'rotator limit', 'mechanical angle'],
  ),
  'profile.rig.bridge': Help(
    key: 'profile.rig.bridge',
    title: 'AlpacaBridge address',
    body:
        'Ara finds AlpacaBridge by itself on the rig and on its network. Give an address only when it does not, for '
        'example when AlpacaBridge runs on another network. Write a host or host:port; without a port Ara uses '
        '6800.\n\n'
        'Ara asks this address next to the ones it finds, so nothing it found before goes away.',
    keywords: ['alpacabridge', 'not found', 'address', 'port'],
  ),

  // ── Unguided (img.unguided, #1264) ─────────────────────────────────────
  'img.unguided.ceiling': Help(
    key: 'img.unguided.ceiling',
    title: 'Unguided exposure ceiling',
    body:
        'How long a sub your mount holds without a guider before stars trail. Ara measures it: on a rig with no '
        'guider every run starts with a Tracking Probe at the target, and the imaging loops are shortened to the '
        'ceiling it finds (the frame count is re-derived so the planned integration holds). The planner shows it '
        'next to the sky-limited exposure as "Unguided: about N s" and the run uses the lower of the two.\n\n'
        'The stored figure becomes the next run\'s starting point. Recalibrate forgets it — after re-balancing, '
        'a worm adjustment or a new polar alignment — so the next ladder starts from scratch.',
    relatedHelpKeys: ['img.unguided.probe', 'img.unguided.guard'],
    keywords: ['trailing', 'periodic error', 'unguided'],
  ),
  'img.unguided.probe': Help(
    key: 'img.unguided.probe',
    title: 'Tracking probe',
    body:
        'A ladder of exposures at the target — your Imaging → Unguided ladder (10, 30, 60 and 120 s as shipped), '
        'then the planned sub or twice the prior (whichever is lower) as a final rung; nothing longer than that '
        'cap is tried. Each frame is judged by the same star analysis autofocus uses: a rung passes when the '
        'median eccentricity stays at or under your trailed bar (0.5 as shipped) '
        'and the FWHM within 1.2× the first usable rung\'s. Too few stars makes a rung unusable, not a fail. '
        'The ceiling is the longest passing rung, moved halfway toward the first failing one. When even the '
        'first usable rung trails, that rung IS the ceiling (nothing shorter was tried; the guard can still step '
        'down from there). Only a ladder with fewer than two usable rungs and no failure is inconclusive — then '
        'the prior is kept and the summary says so. A result more than 2× off the prior raises a notification: '
        'check balance, clutch and the worm — or the prior is wrong.\n\n'
        'Alt-az mounts also suffer field rotation, a different ceiling the probe does not measure yet.',
    relatedHelpKeys: ['img.unguided.ceiling', 'img.unguided.guard'],
  ),
  'img.unguided.guard': Help(
    key: 'img.unguided.guard',
    title: 'Unguided exposure guard',
    body:
        'Watches each unguided imaging loop. A run of trailed lights (over your trailed bar; two as shipped) steps '
        'the exposure down one rung — those frames are tagged "trailed" and you get one notification — and a run '
        'of round ones (at or under your round bar; ten at 0.3 as shipped) below the sky-limited length steps it '
        'back up. On the same rigs Center After Drift plate-solves every Nth saved light and re-centres the target '
        'once it has drifted past your threshold (10 arcminutes as shipped) — a run that drifts less is left alone. '
        'All of these are set on Imaging → Unguided.',
    relatedHelpKeys: ['img.unguided.ceiling', 'img.unguided.probe'],
  ),

  // ── Optimal Sub calculator (NEXTGEN §5, #1140) ───────────────────────────
  'plan.optimal_sub_calculator': Help(
    key: 'plan.optimal_sub_calculator',
    title: 'Optimal Sub calculator',
    body:
        'The same maths Tonight\'s Sky, the plan dialog and the sequence editor\'s advisor use, as a scratch pad: '
        'change any input and watch the sub length and the hours move. Glover\'s floor is the exposure past which '
        'the camera\'s read noise adds less than your tolerance ε to the stack\'s noise (t = C(ε) · R² / P with '
        'C = 1 / ((1 + ε)² − 1), about 10 · R² / P at 5 %, '
        'with P the sky flux per pixel from aperture, pixel scale, QE, passband and sky brightness); the ceiling is '
        'where the sky alone fills the well. Add a target\'s surface brightness and the Integration Budget tiers '
        'appear with their inputs.\n\n'
        'It opens seeded from your profile and your rig\'s fitted sky-model k for the first filter\'s kind; '
        'picking another kind swaps in your profile\'s passband for that kind (else its default) and its k. Nothing here writes back to the profile.',
    relatedHelpKeys: ['img.defaults.noise_tolerance_pct', 'img.defaults.sky_model_calibration'],
  ),
  'img.defaults.sky_model_calibration': Help(
    key: 'img.defaults.sky_model_calibration',
    title: 'Sky model calibration',
    body:
        'The planner\'s hours figures rest on a modelled sky flux from spec-sheet numbers: aperture, pixel scale, '
        'quantum efficiency, the filter\'s passband and your site\'s sky brightness. Real rigs lose light the '
        'spec sheets miss (transmission, a QE curve that is not its peak), so Ara fits one factor k per filter '
        'kind from your own library: every recent light frame\'s sky background (the darkest 5 % of its pixels) '
        'against its exposure. With two or more exposure lengths the fit\'s intercept is the camera\'s pedestal '
        'and no bias frame is needed; with one length a bias frame pins it. k is measured sky rate over modelled '
        'sky rate; a kind passes when k lands in 0.4–1.5 and the scatter stays under 30 % over at least three '
        'frames. A kind that fails keeps its figures with the reason, and is not applied.\n\n'
        'Recalibrate refits from the last 90 days whenever you like. A kind that passes is applied: Tonight\'s Sky\'s '
        'hours (scaled by 1/k, since a loss dims target and sky alike), the plan dialog\'s and the sub advisor\'s '
        'sub length all use it, and each row\'s budget popover names the k it used.',
    relatedSettings: ['img.defaults.noise_tolerance_pct'],
  ),
  // ── Planning knobs (img.defaults, #1140) ────────────────────────────────
  'img.defaults.noise_tolerance_pct': Help(
    key: 'img.defaults.noise_tolerance_pct',
    title: 'Optimal-sub noise tolerance',
    body:
        'The Glover sub-exposure criterion asks: how long must a sub be before the sky\'s own shot noise '
        'swamps the camera\'s read noise? This knob is the "swamped enough" line — the percent of the '
        'stack\'s total noise the read noise is allowed to add. 5 % is the figure popularised by Dr. Robin '
        'Glover (SharpCap). Lower it (2–3 %) for longer subs and fewer files at the cost of more lost per '
        'ruined frame; raise it (8–10 %) when guiding or wind limit your subs and you accept a little more '
        'read noise in the stack.\n\n'
        'It is a planning preference on this device, not a profile setting: Tonight\'s Sky, the plan dialog '
        'and the sequence editor\'s advisor all read it. The integration budget\'s hours do not depend on it: '
        'they come from the sky and target fluxes alone.',
    relatedSettings: ['img.defaults.noise_tolerance_pct'],
    keywords: ['glover', 'sub length', 'read noise'],
  ),

  // ── Collimation health (§59.10, #1139) ─────────────────────────────────
  'focus.collimation': Help(
    key: 'focus.collimation',
    title: 'Collimation health',
    body:
        'A free byproduct of autofocus on an obstructed scope (SCT, Maksutov, RC, Newtonian): a defocused star '
        'images as a donut, and a tilted mirror shifts the central-obstruction shadow off the ring\'s centre. '
        'After each sweep Ara vector-averages that shift over the near-centre donut stars and reports it as a '
        'percent of the donut diameter: under 5 % looks good, 5–15 % is slight, over 15 % is significant and '
        'worth collimating before you continue. Random seeing offsets cancel in the average; a real tilt adds up.\n\n'
        'The picture and the clock position are in the IMAGE as displayed — your optical train\'s mirror flips '
        'and camera angle decide what that is at the eyepiece, so use it as a magnitude and a consistency check, '
        'and follow your scope\'s own collimation procedure for the adjustment. A shadow that sits off center changes '
        'sides when the focuser crosses focus, so the card names the focuser position of the picture it measured.\n\n'
        'A tilted mirror also makes one side of the rings brighter. In small donuts Ara reads the offset from that. When '
        'Ara sees a tilted mirror, the card says "at least", because the real offset can be larger.\n\n'
        'No verdict does not mean good: Ara says nothing when there are fewer than five clear donuts near the center, '
        'or when they do not agree. A telescope that is very far off can leave no clear donuts. '
        'Refractors and in-focus fields produce no donut and get no verdict.',
    keywords: ['collimation', 'donut', 'secondary mirror', 'tilt', 'sct', 'newtonian'],
  ),

  // ── Unguided knobs (img.unguided, #1264) ───────────────────────────────
  'img.unguided.guard_enabled': Help(
    key: 'img.unguided.guard_enabled',
    title: 'Unguided exposure guard',
    body:
        'On a rig without a guider the guard watches each imaging loop: after the configured run of trailed '
        'lights it shortens the exposure one rung (and tags those frames "trailed", with one notification); '
        'after a run of round lights it steps back up, never past the planned sub. Turn it off to keep the '
        'Tracking Probe\'s ceiling for the whole loop — the probe and the re-centre stay.',
    relatedSettings: ['img.unguided.guard_enabled', 'img.unguided.step_down_after', 'img.unguided.step_up_after'],
  ),
  'img.polar.target_tolerance_arcmin': Help(
    key: 'img.polar.target_tolerance_arcmin',
    title: 'Polar align tolerance',
    body:
        'How close to the pole counts as aligned. A Polar Aligner\'s motors stop once the error is inside it, and the readout says when a measurement inside it is too uncertain to confirm. Done does not wait for it: that is your call.',
    relatedSettings: ['img.polar.target_tolerance_arcmin'],
  ),
  'img.polar.polar_aligner_auto': Help(
    key: 'img.polar.polar_aligner_auto',
    title: "Correct with the Polar Aligner's motors",
    body:
        'Only matters on a rig with a Polar Aligner. On, Polar align turns its motors after each measurement. Off, it shows the turns and you make them by hand.',
    relatedSettings: ['img.polar.polar_aligner_auto'],
  ),
  'img.polar.turn_spread_deg': Help(
    key: 'img.polar.turn_spread_deg',
    title: 'Measurement spread',
    body:
        'How far the mount turns in RA, in all, while it measures the axis: from 20° to 90°, 60° by default. It makes two turns of half of it. The check after Done makes three turns of a third where it takes a fourth point. Neither goes further than the spread. A wider spread measures the axis more accurately: three frames close together leave the axis poorly fixed. If the full spread could lift the counterweight above level, Ara turns less and says so. The mount turns with its RA motor, never a GoTo.',
    relatedSettings: ['img.polar.turn_spread_deg'],
  ),
  'img.polar.coarse_exposure_seconds': Help(
    key: 'img.polar.coarse_exposure_seconds',
    title: 'Main camera exposure',
    body:
        'The main camera\'s exposure, from 0.1 to 60 seconds, in every measurement when Polar align\'s camera is the main camera. The pole field is sparse, so use a longer one for a slow camera.',
    relatedSettings: ['img.polar.coarse_exposure_seconds'],
  ),
  'img.polar.camera': Help(
    key: 'img.polar.camera',
    title: 'Polar align camera',
    body:
        'Which camera measures the RA axis, shows your knob turns live and takes the solves after Done.\n\n'
        '* **Guide camera** (the default): a frame about every second through the guider, solved with the guide optics.\n'
        '* **Main camera**: its own plate solver and optics, at the main camera exposure. Slower, but it sees more stars; use it when the guide camera cannot solve the pole field. Start refuses while the main camera is not connected.',
    relatedSettings: ['img.polar.camera', 'img.polar.coarse_exposure_seconds'],
  ),
  'img.polar.east_direction': Help(
    key: 'img.polar.east_direction',
    title: 'Polar align turn direction',
    body:
        'Which way the RA axis turns in a Polar align run. NINA\'s three-point polar alignment turns east by default.\n\n'
        '* **Automatic** (the default): east in the northern hemisphere, west in the southern.\n'
        '* **East** or **West**: always that way.\n\n'
        'Every run starts from Home, where two turns either way are safe. If your mount turns the other way than the setting says, the measurement still works: the solved frames say where it went.',
    relatedSettings: ['img.polar.east_direction'],
  ),
  'img.polar.frames_per_point': Help(
    key: 'img.polar.frames_per_point',
    title: 'Frames per point',
    body:
        'A measurement solves three points around two RA turns; the check after Done takes a fourth where there is time and room for it. At each point Polar align takes this many frames with the mount still (1 to 5, 3 by default) and averages them, so one noisy solve does not move the axis. The scatter of the solves is in the log.\n\n'
        'A point whose solves scatter more than 3″ is retaken once. If it is still scattered, the run goes on, but the readout or the result says the measurement is noisy: check focus and seeing, or take more frames per point.',
    relatedSettings: ['img.polar.frames_per_point'],
  ),
  'img.unguided.eccentricity': Help(
    key: 'img.unguided.eccentricity',
    title: 'Trailed and round',
    body:
        'Star eccentricity is 0 for a perfect disc and rises as stars stretch into lines. Ara reads the median '
        'over a frame\'s stars. A light above the trailed bar counts against the exposure (the probe fails the '
        'rung, the guard counts a trailed light); one at or under the round bar counts for it (the guard may '
        'step up). Keep the round bar below the trailed bar; 0.5 / 0.3 are the shipped figures, 0.6 / 0.35 is '
        'lenient for a long focal length in poor seeing.',
    relatedSettings: ['img.unguided.eccentricity_tolerance', 'img.unguided.good_eccentricity'],
  ),
  'img.unguided.probe_rungs': Help(
    key: 'img.unguided.probe_rungs',
    title: 'Probe ladder',
    body:
        'The exposures the Tracking Probe tries at the target, shortest first, as a comma-separated list in '
        'seconds. The planned sub or twice the prior caps the ladder and becomes its final rung; the guard '
        'steps along the same rungs during the run. Fewer, wider rungs make a faster probe with a coarser '
        'ceiling; more rungs cost a frame each at run start.',
    relatedSettings: ['img.unguided.probe_rungs'],
  ),
  'img.unguided.recentre': Help(
    key: 'img.unguided.recentre',
    title: 'Re-centre after drift',
    body:
        'Unguided runs drift off the framing over the hours. Center After Drift plate-solves every Nth saved '
        'light and, once the field has drifted further than the threshold, slews and centres before the next '
        'one. A tighter threshold keeps the framing but costs the occasional re-centre; raise it for a wide '
        'field where a few arcminutes do not matter.',
    relatedSettings: ['img.unguided.recentre_drift_arcmin', 'img.unguided.recentre_solve_every_n'],
  ),
  'img.unguided.prior_tolerance': Help(
    key: 'img.unguided.prior_tolerance',
    title: 'Spec-sheet prior tolerance',
    body:
        'Before the first probe has measured anything, the mount\'s spec sheet (periodic error over its worm '
        'period, plus your latest polar-align residual) gives a starting ceiling: the time until the drift '
        'exceeds a tolerance. "Larger of one pixel or half the seeing" is the shipped basis; "One pixel" is '
        'strict on well-sampled rigs; "Half the seeing disc" is strict on undersampled ones. The probe measures the real figure on the night either way.',
    relatedSettings: ['img.unguided.prior_tolerance_basis'],
  ),
  // ── Pre-sleep checklist (§58.14, #1138) ──────────────────────────────────
  'setup.presleep': Help(
    key: 'setup.presleep',
    title: 'Before you sleep',
    body:
        'A one-shot self-test of the rig as it stands, read fresh from Ara each time: the mount and '
        'camera connected (other selected devices and unresolved faults from tonight are warnings), free space against your '
        'storage thresholds, the plate solver binary and star database present (a presence check, not a test '
        'solve), the cooler within a degree of its setpoint, the mount tracking and unparked, and the running '
        'sequence. Below that: when the active target crosses the flip point tonight and how high it will be, '
        'graded against the site\'s soft warning and hard floor (a flip below the hard floor will be refused by '
        'the flight check), the unattended hours (your explicit window or astronomical darkness), and the device '
        'that will sound the alarm — the connected client — with whether its alarm sound is on.\n\n'
        'After dark, with a sequence running, Ara shows this once per night; "All good" or "Adjust" answers it '
        'on this device, and it stays here with Refresh. Failures veto "all good"; warnings are your call.',
    relatedSettings: ['safety.policies.unattended_window_start', 'session.notifications.alarm_tone'],
  ),
};
