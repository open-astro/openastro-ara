import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale, visibleForTesting;
import 'package:geolocator/geolocator.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../state/client_gps_state.dart';
import '../state/time_sync_state.dart';

/// The outcome of a "Fill from GPS" attempt: where it succeeded (or exactly why
/// it didn't), plus a human message the caller shows in its own status row.
class GpsSiteFill {
  final bool success;
  final double lat;
  final double lng;
  final double? alt;

  /// On success, a describe-the-source label, e.g.
  /// "the GPS dongle on this Mac" or "the rig's last known position".
  final String sourceLabel;

  /// On failure, a ready-to-show explanation.
  final String message;

  const GpsSiteFill.success({
    required this.lat,
    required this.lng,
    required this.alt,
    required this.sourceLabel,
  }) : success = true,
       message = '';

  const GpsSiteFill.failed(this.message)
    : success = false,
      lat = 0,
      lng = 0,
      alt = null,
      sourceLabel = '';
}

typedef DeviceLocationResult = ({double lat, double lng, double? alt});
typedef DeviceLocationProvider = Future<DeviceLocationResult?> Function();

/// Test seam — replace to force a deterministic device-location outcome in
/// widget tests (real geolocator platform channels aren't available there).
/// Leave null in production.
@visibleForTesting
DeviceLocationProvider? debugMacLocationProvider;

/// The platforms the client ships on, for user-facing copy. Detected from
/// `dart:io`; the copy helpers below are pure functions of it so tests can
/// pin any platform without a process-wide override.
enum ClientPlatform { macOS, windows, linux, android, iOS }

/// The platform this client is running on, as the copy helpers see it.
ClientPlatform get clientPlatform {
  if (Platform.isMacOS) return ClientPlatform.macOS;
  if (Platform.isWindows) return ClientPlatform.windows;
  if (Platform.isAndroid) return ClientPlatform.android;
  if (Platform.isIOS) return ClientPlatform.iOS;
  return ClientPlatform.linux;
}

/// Touch-first platforms: no wheel or trackpad, so on-screen zoom controls
/// stand in (an overshot pinch otherwise strands the view at the widest FOV).
bool isTouchPlatform(ClientPlatform p) =>
    p == ClientPlatform.android || p == ClientPlatform.iOS;

/// What to call the machine running the client, in user-facing copy. The app
/// ships on macOS, Windows, Linux, Android and iOS, so "this Mac" is wrong
/// most of the time. Shared with friendly_error.dart's "same network as …".
String thisDeviceLabel(AppLocalizations l, ClientPlatform p) => switch (p) {
  ClientPlatform.macOS => l.thisDeviceMac,
  ClientPlatform.windows => l.thisDevicePc,
  ClientPlatform.linux => l.thisDeviceComputer,
  ClientPlatform.android => l.thisDeviceAndroid,
  ClientPlatform.iOS => l.thisDeviceApple,
};

/// For this file's own messages, which are still in English only.
String get _thisDevice => thisDeviceLabel(lookupAppLocalizations(const Locale('en')), clientPlatform);

/// Where the user goes to grant location access, per platform. On Linux
/// geolocator 14 resolves to `geolocator_linux`, a Dart-only plugin that talks
/// GeoClue over D-Bus (it never appears in the native plugin registrant).
/// GeoClue is optional on desktops and nothing here has validated it against a
/// real Linux box, so the Linux hint still sends users to a GPS dongle rather
/// than a settings path that may not exist.
@visibleForTesting
String permissionHint(ClientPlatform p) => switch (p) {
  ClientPlatform.macOS =>
    'Open System Settings → Privacy & Security → Location Services and '
        'allow OpenAstro Ara, then click Fill from GPS again.',
  ClientPlatform.windows =>
    'Open Settings → Privacy & security → Location and allow desktop '
        'apps to access your location, then click Fill from GPS again.',
  ClientPlatform.linux =>
    'On Linux there is no system location service to fall back on — '
        'plug a USB GPS dongle into this computer (Settings → Site → GPS on '
        'this computer).',
  ClientPlatform.android =>
    'Open Settings → Apps → OpenAstro Ara → Permissions → Location and '
        'allow it while using the app, then tap Fill from GPS again.',
  ClientPlatform.iOS =>
    'Open Settings → Privacy & Security → Location Services → OpenAstro '
        'Ara and allow While Using the App, then tap Fill from GPS again.',
};

/// Why a fix may be missing or stale, per platform: desktops position by
/// network, phones and tablets carry a real GPS receiver.
@visibleForTesting
String noFixHint(ClientPlatform p) => switch (p) {
  ClientPlatform.android || ClientPlatform.iOS =>
    'Make sure Location is on and try again with a clear view of the '
        'sky.',
  _ =>
    'Desktop location needs a network connection — connect to one, or '
        'plug a USB GPS dongle into this computer (Settings → Site → GPS on '
        'this computer).',
};

String get _noFixHint => noFixHint(clientPlatform);

String get _permissionHint => permissionHint(clientPlatform);

/// Try to fill an observing site from GPS, in this order: (0) a fresh fix from
/// a USB GPS dongle on THIS computer when "GPS on this computer" is enabled;
/// (1) the position the rig already holds (§31.3 time-sync state, pushed by
/// an earlier client or phone sync); (2) the
/// client dongle read fresh when it had no recent fix; (3) **the client machine's own
/// location** (macOS/Windows/Android/iOS; Linux has no registered geolocator
/// backend), accepting only a fix less than ten minutes old. This one routine
/// is shared by the wizard (profile creation) and the Safety → Site panel
/// (editing), so every "Fill from GPS" behaves the same everywhere.
Future<GpsSiteFill> fillSiteFromGps(WidgetRef ref) async {
  // 0) A fresh fix from a dongle on THIS computer beats asking the server: once the
  // loop has pushed, the server would only echo that same fix back (rounded to 2 dp)
  // labelled as its own.
  ClientGpsStatus? clientGps;
  try {
    clientGps = await ref
        .read(clientGpsProvider.future)
        .then<ClientGpsStatus?>((v) => v)
        .timeout(const Duration(seconds: 3), onTimeout: () => null);
  } catch (_) {
    clientGps = null; // prefs unreadable → treat as disabled
  }
  if (clientGps != null && clientGps.enabled && clientGps.freshFix(DateTime.now().toUtc())) {
    final fix = clientGps.lastFix!;
    return GpsSiteFill.success(
      lat: fix.latitudeDeg!,
      lng: fix.longitudeDeg!,
      alt: fix.altitudeM,
      sourceLabel: 'the GPS dongle on $_thisDevice',
    );
  }

  // 1) The position the rig already holds from an earlier push.
  final api = ref.read(timeSyncApiProvider);
  var rigStateUnavailable = false;
  if (api != null) {
    try {
      final state = await api.getState();
      final loc = state.location;
      if (loc != null) {
        return GpsSiteFill.success(
          lat: loc.lat,
          lng: loc.lng,
          alt: loc.alt,
          sourceLabel: "the rig's last known position (source: ${state.source})",
        );
      }
    } catch (_) {
      // The rig can't be asked (unreachable, error) — distinct from "no fix
      // yet", so the user isn't told to wait under open sky.
      rigStateUnavailable = true;
    }
  }

  // 2) A USB GPS dongle on THIS computer with no fresh fix yet: read one now.
  // Ahead of the device-location fallback because a receiver fix is better
  // than a Wi-Fi geolocation guess. (The provider was awaited, not `.value`-read,
  // above: it builds lazily from a prefs file, so the first Fill from GPS of a
  // session would otherwise see "loading" and skip.)
  if (clientGps != null && clientGps.enabled) {
    final fix = await ref.read(clientGpsProvider.notifier).syncNow();
    if (fix != null && fix.hasPosition) {
      return GpsSiteFill.success(
        lat: fix.latitudeDeg!,
        lng: fix.longitudeDeg!,
        alt: fix.altitudeM,
        sourceLabel: 'the GPS dongle on $_thisDevice',
      );
    }
  } else if (clientGps != null && clientGps.supported) {
    // Not configured (first run, the profile wizard): try the ports a dongle
    // appears on. A fix adopts that port — the setting is switched on for them.
    final fix = await ref.read(clientGpsProvider.notifier).probeAndAdopt();
    if (fix != null && fix.hasPosition) {
      return GpsSiteFill.success(
        lat: fix.latitudeDeg!,
        lng: fix.longitudeDeg!,
        alt: fix.altitudeM,
        sourceLabel: 'the GPS dongle on $_thisDevice (now enabled in Settings → Site → Time sync)',
      );
    }
  }

  // 3) Fallback: this machine's own location (a fresh fix is required).
  final baseNote = api == null
      ? 'No server connected, '
      : rigStateUnavailable
      ? "Couldn't read the rig's position, "
      : 'The rig has no position yet, ';

  try {
    // Deterministic test seam first (real platform channels aren't in tests).
    if (debugMacLocationProvider != null) {
      final r = await debugMacLocationProvider!();
      if (r == null) {
        return GpsSiteFill.failed(
          '$baseNote $_thisDevice couldn\'t provide a location. '
          '$_permissionHint',
        );
      }
      return GpsSiteFill.success(
        lat: r.lat,
        lng: r.lng,
        alt: r.alt,
        sourceLabel: '$_thisDevice\'s own location',
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return GpsSiteFill.failed(
        '$baseNote $_thisDevice\'s location permission is blocked. '
        '$_permissionHint',
      );
    }

    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.medium,
        timeLimit: Duration(seconds: 12),
      ),
    ).timeout(const Duration(seconds: 20));
    final age = DateTime.now().difference(pos.timestamp);
    if (age > const Duration(minutes: 10)) {
      return GpsSiteFill.failed(
        '$baseNote $_thisDevice\'s location is stale (${age.inMinutes} min '
        'old), so it was not filled. $_noFixHint',
      );
    }
    // A desktop (Wi-Fi/GPS-less) fix often reports altitude 0.0 or an
    // uncalibrated value — only keep it when the fix carries a decent,
    // VALID accuracy (>= 0; Apple reports negative accuracy when altitude is
    // invalid). Mirrors the dongle path's "unknown altitude → don't
    // overwrite" guard. (A previously-entered real elevation stays put.)
    final altitude = pos.altitudeAccuracy >= 0 && pos.altitudeAccuracy < 100.0
        ? pos.altitude
        : null;
    return GpsSiteFill.success(
      lat: pos.latitude,
      lng: pos.longitude,
      alt: altitude,
      sourceLabel: '$_thisDevice\'s own location',
    );
  } on TimeoutException {
    // Permission was already granted by this point, so blaming permissions
    // here sends the user to the wrong settings pane. Desktop location is
    // network-positioned (no network, no fix); a phone or tablet needs sky.
    return GpsSiteFill.failed(
      '$baseNote $_thisDevice couldn\'t fix a position in time. $_noFixHint',
    );
  } catch (_) {
    // Any other platform failure (e.g. no registered geolocator backend, as on
    // Linux) → a clear message that tells the user exactly how to make this
    // machine's location available.
    return GpsSiteFill.failed(
      '$baseNote $_thisDevice couldn\'t provide a location. $_permissionHint',
    );
  }
}
