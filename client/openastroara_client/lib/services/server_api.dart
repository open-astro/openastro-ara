import 'package:dio/dio.dart';

import '../models/server.dart';
import 'server_discovery_service.dart' show ServerDiscoveryService;

/// Thin wrapper around `dio` for the handshake portion of the first-run flow.
/// The full typed API client lands in a Phase 11 follow-up (openapi-generator
/// fed by `OpenAstroAra.Server/openapi.yaml`); for now we only need the
/// /healthz + /api/v1/server/info endpoints to confirm a server is reachable
/// and on a compatible API version (playbook §30.2 + §33).
class ServerApi {
  final Dio _dio;

  ServerApi(AraServer server, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: server.baseUrl,
              connectTimeout: const Duration(seconds: 3),
              receiveTimeout: const Duration(seconds: 5),
            ),
          );

  /// Returns the server's reported version + name from /api/v1/server/info.
  /// Throws DioException on connect/HTTP failure — caller handles UI surfacing.
  Future<ServerInfo> getInfo() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/v1/server/info');
    final data = res.data ?? <String, dynamic>{};
    // The daemon's ServerInfoDto sends nickname/api; name and api_version are
    // older spellings kept as fallbacks.
    final nickname = data['nickname'] as String?;
    return ServerInfo(
      name: (nickname != null && nickname.isNotEmpty ? nickname : data['name'] as String?) ?? 'OpenAstro Ara',
      version: data['version'] as String? ?? 'unknown',
      apiVersion: data['api'] as String? ?? data['api_version'] as String? ?? 'unknown',
      uuid: data['server_uuid_saved'] == true ? data['server_uuid'] as String? : null,
      safetyLoops: data['safety_loops'] == true,
      cameraTurns: data['camera_turns'] == true,
    );
  }

  /// Whether the rig may be updated now (`GET /api/v1/server/busy`, record
  /// 0025). Never throws: whatever is no clear yes or no is an answer too.
  Future<RigUse> use() async {
    try {
      final res = await _dio.get<dynamic>(
        '/api/v1/server/busy',
        options: Options(validateStatus: (_) => true),
      );
      return switch (res.data) {
        {'busy': false} when res.statusCode == 200 => RigUse.free,
        {'busy': true, 'reason': 'tracking'} when res.statusCode == 200 =>
          RigUse.tracking,
        // Also the first minute after AlpacaBridge started again: Ara Server
        // can't tell yet what its equipment does.
        {'busy': true, 'reason': 'other'} when res.statusCode == 200 =>
          RigUse.busyOther,
        {'busy': true} when res.statusCode == 200 => RigUse.busy,
        _ => RigUse.unclear,
      };
    } on DioException catch (e) {
      return ServerDiscoveryService.isRefused(e.error)
          ? RigUse.nobody
          : RigUse.unclear;
    }
  }

  /// §27 — claim the single-client control slot (`POST /api/v1/server/connect`).
  /// [sessionId] is this client's previous session id, if any: a matching id is
  /// an idempotent re-claim after a WS blip (same session back, no takeover
  /// modal at the holder). A 409 (slot held / holder unresponsive / dance in
  /// progress) maps to a denied [SessionClaim] with the server's human-readable
  /// detail; anything else (older daemon without §27 → 404, network fault)
  /// throws for the caller to degrade on.
  ///
  /// The receive timeout is raised well above this API's default: on a live
  /// holder the server legitimately blocks up to ~30 s waiting for the holder's
  /// modal answer.
  Future<SessionClaim> connectClient({
    required String hostname,
    String? sessionId,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/server/connect',
        data: {'hostname': hostname, 'session_id': ?sessionId},
        options: Options(receiveTimeout: const Duration(seconds: 40)),
      );
      final data = res.data ?? <String, dynamic>{};
      final grantedId = data['session_id'] as String?;
      if (grantedId == null || grantedId.trim().isEmpty) {
        // A 200 without a session id is server misbehavior; treating it as
        // granted would bind the WS with an empty X-Ara-Session and later
        // "release" an empty id. Degrade to denied instead.
        return const SessionClaim.denied(
          'The server accepted the connection but returned no session id.',
        );
      }
      return SessionClaim.granted(grantedId);
    } on DioException catch (e) {
      final res = e.response;
      if (res?.statusCode == 409) {
        final body = res?.data;
        final detail = body is Map<String, dynamic>
            ? body['detail'] as String?
            : null;
        return SessionClaim.denied(
          detail ?? 'The server is in use by another client.',
        );
      }
      rethrow;
    }
  }

  /// §35.3 — trigger the daemon's emergency stop (abort runs → stop
  /// mount → abort exposure → stop guiding → flat panel light off). Synchronous on
  /// the server: the response reports honestly what each rung did. The
  /// receive timeout outlasts the ladder's worst case, 250 s: 13 rungs and 12
  /// routines of 10 s each (EmergencyStopService's RungTimeout, #1911).
  Future<EmergencyStopResult> emergencyStop() async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/server/emergency-stop',
      options: Options(receiveTimeout: const Duration(seconds: 300)),
    );
    return EmergencyStopResult.fromJson(res.data ?? const {});
  }

  /// §27 — gracefully release the control slot. Best-effort: true when the
  /// server accepted the release, false when the session was already gone
  /// (taken over / released) — both mean "this client no longer holds it".
  Future<bool> disconnectClient(String sessionId) async {
    try {
      await _dio.post<void>(
        '/api/v1/server/disconnect',
        data: {'session_id': sessionId},
      );
      return true;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return false;
      rethrow;
    }
  }
}

/// What Ara Server says to "may this rig be updated now?" ([ServerApi.use]).
enum RigUse {
  free,
  tracking,

  /// [busyOther]: for a reason without a name of its own.
  busy,
  busyOther,

  /// Nobody listens on its port: no Ara Server, or one that is still starting.
  nobody,

  /// No answer, or one that is neither yes nor no.
  unclear,
}

/// Outcome of a §27 [ServerApi.connectClient] claim.
class SessionClaim {
  /// Session id when granted; null when denied.
  final String? sessionId;

  /// Server's human-readable denial reason; null when granted.
  final String? deniedReason;

  const SessionClaim.granted(this.sessionId) : deniedReason = null;
  const SessionClaim.denied(this.deniedReason) : sessionId = null;

  bool get granted => sessionId != null;
}

/// §35.3 — what the daemon's emergency stop actually did, rung by rung.
/// Booleans are honest: false means the rung failed or the device wasn't
/// available. Tolerant parsing per the client convention.
class EmergencyStopResult {
  final bool alreadyInProgress;
  final int runsAborted;
  final bool exposureAborted;
  final bool guidingStopped;
  final bool mountStopped;
  final bool flatPanelLightOff;

  /// Rungs that were ATTEMPTED and faulted (wire tokens: abort_runs,
  /// halt_rotator, halt_focuser, halt_flat_cover, abort_exposure, stop_guide_focus, stop_bahtinov,
  /// cancel_autofocus, stop_polar_align, stop_polar_aligner, stop_guiding, stop_mount, stop_dome,
  /// close_dome_shutter, read_dome_shutter, roof_left_open, flat_panel_light_off,
  /// cooler_off). A device
  /// that isn't connected reads false above but is NOT listed here.
  final List<String> failedRungs;

  /// The camera's cooler was on and was switched off.
  final bool coolerOff;

  /// The dome was turning, or its shutter was opening, and took the stop.
  final bool domeStopped;

  /// The dome's shutter, or the roof over a parked mount, was closing and
  /// finishes (#2500).
  final bool domeShutterCloses;

  /// The focuser, or the flat panel's cover, moved and took the stop (#2500).
  final bool focuserStopped;
  final bool flatCoverStopped;

  const EmergencyStopResult({
    required this.alreadyInProgress,
    required this.runsAborted,
    required this.exposureAborted,
    required this.guidingStopped,
    required this.mountStopped,
    required this.flatPanelLightOff,
    this.failedRungs = const [],
    this.coolerOff = false,
    this.domeStopped = false,
    this.domeShutterCloses = false,
    this.focuserStopped = false,
    this.flatCoverStopped = false,
  });

  factory EmergencyStopResult.fromJson(Map<String, dynamic> json) =>
      EmergencyStopResult(
        alreadyInProgress: json['already_in_progress'] == true,
        runsAborted: json['runs_aborted'] is int ? json['runs_aborted'] as int : 0,
        exposureAborted: json['exposure_aborted'] == true,
        guidingStopped: json['guiding_stopped'] == true,
        mountStopped: json['mount_stopped'] == true,
        flatPanelLightOff: json['flat_panel_light_off'] == true,
        failedRungs: json['failed_rungs'] is List
            ? (json['failed_rungs'] as List).whereType<String>().toList(growable: false)
            : const [],
        coolerOff: json['cooler_off'] == true,
        domeStopped: json['dome_stopped'] == true,
        domeShutterCloses: json['dome_shutter_closes'] == true,
        focuserStopped: json['focuser_stopped'] == true,
        flatCoverStopped: json['flat_cover_stopped'] == true,
      );
}

class ServerInfo {
  final String name;
  final String version;
  final String apiVersion;

  /// The daemon's server_uuid; null from a daemon that doesn't keep it across
  /// restarts (an older one made a new id at every start).
  final String? uuid;

  /// Its plans run Loop While Safe and Loop While Unsafe; an older rig leaves
  /// out the block of such a loop without a word.
  final bool safetyLoops;

  /// Without a rotator its plans wait for a person to turn the camera (#2344);
  /// an older rig images at any angle without a word.
  final bool cameraTurns;

  const ServerInfo({
    required this.name,
    required this.version,
    required this.apiVersion,
    this.uuid,
    this.safetyLoops = false,
    this.cameraTurns = false,
  });
}
