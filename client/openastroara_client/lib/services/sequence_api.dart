import 'package:dio/dio.dart';

import '../models/sequence/nina_dom.dart';
import '../models/sequence/nina_sequence_parser.dart';
import '../models/sequence/sequence_node.dart';
import '../models/sequence/sequence_share_export.dart';
import '../models/sequence/sequence_summary.dart';
import '../models/server.dart';

/// #2168 — the daemon refused a live setting edit because the plan changed
/// since the client read it (someone added, removed or moved an item): 409
/// with the `sequence-plan-changed` problem type.
bool isPlanChangedError(Object e) {
  if (e is! DioException || e.response?.statusCode != 409) return false;
  final data = e.response?.data;
  final type = data is Map ? data['type'] : null;
  return type is String && type.endsWith('/sequence-plan-changed');
}

/// The rig's daemon is from before `skip-target`. Never answered with
/// `skip-current` instead: that goes on with the same target.
class SkipTargetUnsupported implements Exception {
  const SkipTargetUnsupported();
}

/// The §38 sequencer operations the state layer depends on. An interface so
/// tests can supply a pure fake (no Dio); [SequenceApi] is the Dio-backed
/// production implementation.
///
/// Lifecycle ops (start/pause/resume/abort/stop) are 202-Accepted — the daemon
/// runs the sequence in the background and reports progress over the
/// `sequence.*` WS stream — so they return the accepted operation id, not a
/// terminal result.
abstract interface class SequenceClient {
  /// First page of the sequence list (newest-first per the daemon). Returns the
  /// full [SequencePage] (items + hasMore + nextCursor) so a long list isn't
  /// silently truncated; [limit] caps the page size. Paging further with
  /// nextCursor is a later slice.
  Future<SequencePage> list({int limit, String? cursor});

  /// List the daemon's starting-point sequence templates (§38.6/§38.7). Throws
  /// on transport failure / unexpected body.
  Future<List<SequenceTemplate>> listTemplates();

  /// Create a new sequence from the template [templateName] (§38.7), named
  /// [newName]. Returns the created sequence's id. Throws on transport failure
  /// or an unknown template (the daemon answers 404 → DioException here).
  Future<String> instantiateTemplate(String templateName, String newName);

  /// Create a new sequence directly from a raw [body] (§38.5, `POST ""`), named
  /// [name]. Used by surfaces that build a body locally (e.g. the Planning tab's
  /// "Add to sequence" → a one-slew sequence) rather than starting from a server
  /// template. The daemon schema-validates [body] and answers 422 (a
  /// DioException here) when invalid. Returns the created sequence's id.
  Future<String> create(
    String name,
    Map<String, dynamic> body, {
    String? description,
    String? idempotencyKey,
  });

  /// Fetch a sequence's full detail and parse its body into the editor tree.
  /// Returns the root [SequenceNode] (an empty named root if the body has no
  /// recognizable tree). Throws on transport failure / unknown id (404).
  Future<SequenceNode> getSequence(String id);

  /// Fetch a sequence's full detail INCLUDING the raw body JSON — the source of
  /// truth kept for Save/Export (so they round-trip faithfully). Throws on
  /// transport failure / unknown id (404).
  Future<SequenceDetail> getSequenceDetail(String id);

  /// Update a saved sequence (`PATCH /{id}`, §38.5) — only the supplied fields
  /// change. Pass [body] (the raw NINA/§38.1 DOM) to persist edits; the daemon
  /// schema-validates it and answers 422 (a DioException here) when invalid.
  /// Returns the updated detail. Throws on unknown id (404) or no fields given.
  Future<SequenceDetail> updateSequence(
    String id, {
    String? name,
    String? description,
    Map<String, dynamic>? body,
  });

  /// Delete a saved sequence (`DELETE /{id}`, §38.5). Returns true on success,
  /// false when the daemon doesn't know the id (404 — already gone, which for
  /// a delete is the same outcome the user wanted). Throws on other transport
  /// failures.
  Future<bool> deleteSequence(String id);

  /// Dry-run the raw [body] through the daemon's schema validator (§38.5)
  /// without persisting — `POST /validate`. Returns whether it's valid and the
  /// first problem reason when not. Throws on transport failure / unexpected
  /// body.
  Future<SequenceValidationResult> validate(Map<String, dynamic> body);

  /// Live run state of a sequence, or null when there's no active run (the
  /// daemon answers 404). Polled by the run controls / status line.
  Future<SequenceRunStateInfo?> getRunState(String id);

  Future<String> start(String id);
  /// #2172 — Pause now: the exposure in progress stops, is not saved or
  /// counted, and is taken again on Resume.
  Future<String> pause(String id);

  /// #2172 — "Pause after this frame": the exposure in progress finishes and
  /// is filed, then the run pauses. An older daemon ignores the body and
  /// pauses after the frame anyway.
  Future<String> pauseAfterFrame(String id);

  /// §38.10 resume with options: [recenter] plate-solves + re-centers the
  /// paused target before imaging continues (daemon skips it when the run
  /// moved past that target or no solver is configured); [refocus] also runs
  /// an autofocus sweep. Both execute BEFORE the pause gate releases.
  Future<String> resume(String id, {bool recenter = true, bool refocus = false});

  /// #2344 — the answer "image at the angle the camera has now" to a run that
  /// waits for the camera to be turned ([SequenceRunStateInfo.cameraTurn]): it
  /// goes on, and does not ask again for this target.
  Future<String> resumeAtCameraAngle(String id);

  /// §38 skip-current: cancel whatever the run is executing right now (e.g. a
  /// target that's no longer well-positioned) so the sequence advances to the
  /// next item. A no-op the daemon still 202-accepts when nothing is running.
  Future<String> skipCurrent(String id);

  /// End the target the run is on, every frame of it (or its Flats or
  /// Calibration block); [skipCurrent] ends only the step in hand. A paused run
  /// stays paused before the next entry. 409 when no target is in hand;
  /// [SkipTargetUnsupported] from a rig with an older daemon.
  Future<String> skipTarget(String id);

  /// #1875 — the frames done per row of each entry of the plan, by the entry's
  /// name: the rig's own count, so a target that ended early reads short.
  /// Null for an unknown id.
  Future<Map<String, List<int>>?> getPlanFrames(String id);
  Future<String> abort(String id);
  Future<String> stop(String id);

  /// §48 auto-flats decision: answer the daemon's "capture calibration
  /// tonight?" prompt for a running sequence. [choice] is a wire token
  /// (`panel_at_end` | `sky_at_twilight` | `later`); [remember] persists it
  /// as the profile's calibration capture default ("later" persists as
  /// "never" per §48.2).
  Future<String> decideAutoFlats(String id,
      {required String choice, required bool remember});

  /// §38.9 live mid-run edit: insert [item] (a container node in the raw body
  /// dialect) into the RUNNING sequence's plan, inside the container at
  /// [parentPath] (child-index path from the body's top container) at [index]
  /// (null = append). Positions at/above the running item are refused (422),
  /// as are edits when the run is winding down (409). Returns the updated
  /// detail — the daemon persists the edited plan in the same operation.
  Future<SequenceDetail> addRunItem(
    String id, {
    required List<int> parentPath,
    int? index,
    required Map<String, dynamic> item,
  });

  /// §38.9 live mid-run edit: remove the not-yet-started node at [path] from
  /// the RUNNING sequence's plan (409 `sequence-item-already-started` for a
  /// started node — skip-current handles the running target). Returns the
  /// updated detail.
  Future<SequenceDetail> removeRunItem(String id, List<int> path);

  /// §38.9 live mid-run edit: reorder the not-yet-started node at [path] to
  /// [newIndex] within its parent (destination must be after the running
  /// item). Returns the updated detail.
  Future<SequenceDetail> moveRunItem(String id, List<int> path, int newIndex);

  /// #2168 live mid-run edit: change settings (exposure time, a loop's count,
  /// …) on the RUNNING or paused plan. Steps that start later use the new
  /// values; the frame in hand keeps its own. All-or-nothing: a refusal
  /// (409/422 with the daemon's reason) changes nothing. Returns the updated
  /// detail. [baseModifiedUtc] is the `modified_utc` of the copy the paths
  /// came from: when the plan changed since, the daemon changes nothing and
  /// answers 409 `sequence-plan-changed` ([isPlanChangedError]).
  Future<SequenceDetail> setRunFields(String id, List<FieldChange> changes,
      {String? baseModifiedUtc});

  /// §70.5 share-export: fetch the sequence's shareable manifest
  /// (`POST /{id}/share-export`) so the client can write it to a `.araseq.json`
  /// file. Throws on transport failure / unknown id (the daemon answers 404 → a
  /// DioException here) or a manifest-less body ([FormatException]).
  Future<SequenceShareExport> exportShare(String id);

  void close();
}

/// Dio wrapper over `/api/v1/sequences/*`.
class SequenceApi implements SequenceClient {
  final Dio _dio;

  /// [receiveTimeout] is widenable by callers without forking the class — the
  /// list endpoint can be slow on a cold daemon / NFS-backed storage. It applies
  /// only to the internally-constructed Dio; when a [dio] is injected (tests),
  /// its own options govern and [receiveTimeout] is ignored.
  SequenceApi(AraServer server,
      {Dio? dio, Duration receiveTimeout = const Duration(seconds: 12)})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: server.baseUrl,
              connectTimeout: const Duration(seconds: 3),
              sendTimeout: const Duration(seconds: 5),
              receiveTimeout: receiveTimeout,
            ));

  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async {
    final res = await _dio.get<dynamic>(
      '/api/v1/sequences',
      queryParameters: <String, dynamic>{
        'limit': limit,
        'cursor': ?cursor,
      },
    );
    final data = res.data;
    // The endpoint returns a CursorPage envelope: { items: [...], next_cursor,
    // has_more }. A 2xx with a different shape means the wire contract changed —
    // throw so the AsyncNotifier surfaces an error rather than a silently-empty
    // list. (Dio already throws on 4xx/5xx.)
    if (data is! Map<String, dynamic> || data['items'] is! List) {
      throw FormatException(
          'sequences list returned an unexpected body (${data.runtimeType})');
    }
    final items = (data['items'] as List)
        .whereType<Map<String, dynamic>>()
        .map(SequenceListItem.fromJson)
        // Drop an id-less (malformed) row — id is the path segment every
        // lifecycle call needs, so an empty one is unusable.
        .where((s) => s.id.isNotEmpty)
        .toList(growable: false);
    final nextCursor = data['next_cursor'];
    return SequencePage(
      items: items,
      hasMore: data['has_more'] == true,
      nextCursor: nextCursor is String ? nextCursor : null,
    );
  }

  @override
  Future<SequenceValidationResult> validate(Map<String, dynamic> body) async {
    final res = await _dio.post<dynamic>(
      '/api/v1/sequences/validate',
      data: <String, dynamic>{'body': body},
    );
    final data = res.data;
    if (data is! Map<String, dynamic>) {
      throw FormatException(
          'sequence validate returned an unexpected body (${data.runtimeType})');
    }
    return SequenceValidationResult.fromJson(data);
  }

  @override
  Future<List<SequenceTemplate>> listTemplates() async {
    final res = await _dio.get<dynamic>('/api/v1/sequences/templates');
    final data = res.data;
    // The endpoint returns a JSON array of templates; a 2xx with a different
    // shape means the wire contract changed — throw rather than silently empty.
    if (data is! List) {
      throw FormatException(
          'sequence templates returned an unexpected body (${data.runtimeType})');
    }
    return data
        .whereType<Map<String, dynamic>>()
        .map(SequenceTemplate.fromJson)
        // Drop a name-less template — the name is the instantiate path segment.
        .where((t) => t.name.isNotEmpty)
        .toList(growable: false);
  }

  @override
  Future<String> instantiateTemplate(String templateName, String newName) async {
    if (templateName.trim().isEmpty) {
      throw ArgumentError.value(
          templateName, 'templateName', 'template name must not be empty');
    }
    if (newName.trim().isEmpty) {
      throw ArgumentError.value(
          newName, 'newName', 'new sequence name must not be empty');
    }
    final res = await _dio.post<dynamic>(
      '/api/v1/sequences/templates/${Uri.encodeComponent(templateName.trim())}/instantiate',
      data: <String, dynamic>{'new_sequence_name': newName.trim()},
    );
    final data = res.data;
    final id = data is Map<String, dynamic> ? data['id'] : null;
    if (id is! String || id.isEmpty) {
      throw FormatException(
          'template instantiate returned no sequence id (${data.runtimeType})');
    }
    return id;
  }

  @override
  Future<String> create(
    String name,
    Map<String, dynamic> body, {
    String? description,
    String? idempotencyKey,
  }) async {
    if (name.trim().isEmpty) {
      throw ArgumentError.value(name, 'name', 'sequence name must not be empty');
    }
    final res = await _dio.post<dynamic>(
      '/api/v1/sequences',
      // The daemon dedupes creates carrying the same key for 24 h — a retry
      // after a lost response (marginal rig Wi-Fi) must not duplicate a run.
      options: idempotencyKey == null
          ? null
          : Options(headers: {'Idempotency-Key': idempotencyKey}),
      data: <String, dynamic>{
        'name': name.trim(),
        'description': ?description,
        'body': body,
      },
    );
    final data = res.data;
    final id = data is Map<String, dynamic> ? data['id'] : null;
    if (id is! String || id.isEmpty) {
      throw FormatException(
          'sequence create returned no sequence id (${data.runtimeType})');
    }
    return id;
  }

  @override
  Future<SequenceNode> getSequence(String id) async {
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'sequence id must not be empty');
    }
    final res =
        await _dio.get<dynamic>('/api/v1/sequences/${Uri.encodeComponent(id)}');
    final data = res.data;
    if (data is! Map<String, dynamic>) {
      throw FormatException(
          'sequence detail returned an unexpected body (${data.runtimeType})');
    }
    final body = data['body'];
    if (body is Map<String, dynamic>) return parseNinaSequenceBody(body);
    // A detail with no usable body object → an empty root named from the DTO.
    final name = data['name'];
    return SequenceNode(
      id: 'root',
      kind: SequenceNodeKind.root,
      displayName: name is String && name.trim().isNotEmpty ? name : 'Sequence',
    );
  }

  @override
  Future<SequenceDetail> getSequenceDetail(String id) async {
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'sequence id must not be empty');
    }
    final res =
        await _dio.get<dynamic>('/api/v1/sequences/${Uri.encodeComponent(id)}');
    final data = res.data;
    if (data is! Map<String, dynamic>) {
      throw FormatException(
          'sequence detail returned an unexpected body (${data.runtimeType})');
    }
    return SequenceDetail.fromJson(data);
  }

  @override
  Future<SequenceDetail> updateSequence(
    String id, {
    String? name,
    String? description,
    Map<String, dynamic>? body,
  }) async {
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'sequence id must not be empty');
    }
    // Null-aware entries: a field omitted (null) isn't sent, so PATCH leaves it
    // unchanged — distinct from sending an explicit null.
    final payload = <String, dynamic>{
      'name': ?name,
      'description': ?description,
      'body': ?body,
    };
    if (payload.isEmpty) {
      throw ArgumentError('updateSequence needs at least one field to change');
    }
    final res = await _dio.patch<dynamic>(
      '/api/v1/sequences/${Uri.encodeComponent(id)}',
      data: payload,
    );
    final data = res.data;
    if (data is! Map<String, dynamic>) {
      throw FormatException(
          'sequence update returned an unexpected body (${data.runtimeType})');
    }
    return SequenceDetail.fromJson(data);
  }

  @override
  Future<bool> deleteSequence(String id) async {
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'sequence id must not be empty');
    }
    try {
      await _dio.delete<void>('/api/v1/sequences/${Uri.encodeComponent(id)}');
      return true;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return false; // already gone
      rethrow;
    }
  }

  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async {
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'sequence id must not be empty');
    }
    try {
      final res = await _dio.get<dynamic>(
          '/api/v1/sequences/${Uri.encodeComponent(id)}/state');
      final data = res.data;
      if (data is! Map<String, dynamic>) {
        throw FormatException(
            'sequence state returned an unexpected body (${data.runtimeType})');
      }
      return SequenceRunStateInfo.fromJson(data);
    } on DioException catch (e) {
      // 404 = no active run for this sequence (idle); not an error — return null.
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  @override
  Future<String> start(String id) => _lifecycle(id, 'start', body: const {
        // TODO(sequencer-ui-slice): promote dry_run / continue_on_recoverable_errors
        // (and start_from_instruction_index) to start() params on SequenceClient
        // when the toolbar needs a dry-run / continue-on-error / resume-from mode —
        // extend the interface rather than having callers build the request body.
        //
        // start_from_instruction_index is omitted, not sent as null: the daemon's
        // SequenceStartRequestDto field is `int?`, so a missing key deserializes
        // to null ("start from the beginning") — the intent here — without
        // relying on the server accepting an explicit JSON null for an int field.
        'dry_run': false,
        'continue_on_recoverable_errors': false,
      });

  @override
  Future<String> decideAutoFlats(String id,
          {required String choice, required bool remember}) =>
      _lifecycle(id, 'auto-flats-decision',
          body: {'choice': choice, 'remember': remember});

  @override
  Future<String> pause(String id) => _lifecycle(id, 'pause');

  @override
  Future<String> pauseAfterFrame(String id) =>
      _lifecycle(id, 'pause', body: {'after_frame': true});

  @override
  Future<String> resume(String id,
          {bool recenter = true, bool refocus = false}) =>
      _lifecycle(id, 'resume',
          body: {'recenter': recenter, 'refocus': refocus});

  @override
  Future<String> resumeAtCameraAngle(String id) => _lifecycle(id, 'resume',
      body: {'recenter': false, 'refocus': false, 'keep_camera_angle': true});

  @override
  Future<String> skipCurrent(String id) => _lifecycle(id, 'skip-current');

  @override
  Future<String> skipTarget(String id) async {
    try {
      return await _lifecycle(id, 'skip-target');
    } on DioException catch (e) {
      // The route answers an unknown run with a 409: a 404 is no route.
      if (e.response?.statusCode == 404) throw const SkipTargetUnsupported();
      rethrow;
    }
  }

  @override
  Future<Map<String, List<int>>?> getPlanFrames(String id) async {
    try {
      final res = await _dio.get<dynamic>(
          '/api/v1/sequences/${Uri.encodeComponent(id)}/plan');
      return {
        if (res.data case {'targets': final List<dynamic> targets})
          for (final t in targets)
            if (t case {'name': final String name, 'rows': final List<dynamic> rows})
              name: [
                for (final r in rows)
                  r is Map && r['frames_done'] is num
                      ? (r['frames_done'] as num).toInt()
                      : 0,
              ],
      };
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  @override
  Future<String> abort(String id) => _lifecycle(id, 'abort');

  @override
  Future<String> stop(String id) => _lifecycle(id, 'stop');

  @override
  Future<SequenceDetail> addRunItem(
    String id, {
    required List<int> parentPath,
    int? index,
    required Map<String, dynamic> item,
  }) =>
      _liveEdit(
          id,
          (url, options) => _dio.post<dynamic>(url,
              options: options,
              data: {
                'parent_path': parentPath,
                // Omitted when null: a missing key means "append" server-side.
                'index': ?index,
                'item': item,
              }));

  @override
  Future<SequenceDetail> removeRunItem(String id, List<int> path) => _liveEdit(
      id,
      // The item address rides the query string — DELETE bodies are dropped by
      // some intermediaries (mirrors the daemon's contract).
      (url, options) => _dio.delete<dynamic>(url,
          options: options, queryParameters: {'path': path.join(',')}));

  @override
  Future<SequenceDetail> moveRunItem(String id, List<int> path, int newIndex) =>
      _liveEdit(
          id,
          (url, options) => _dio.post<dynamic>('$url/move',
              options: options,
              data: {'path': path, 'new_index': newIndex}));

  @override
  Future<SequenceDetail> setRunFields(String id, List<FieldChange> changes,
          {String? baseModifiedUtc}) =>
      _liveEdit(
          id,
          (url, options) => _dio.post<dynamic>(url, options: options, data: {
                'changes': [for (final c in changes) c.toJson()],
                'base_modified_utc': ?baseModifiedUtc,
              }),
          endpoint: 'fields');

  /// Shared §38.9 live-edit plumbing: build the run-items URL, stamp a fresh
  /// Idempotency-Key (a retry after a lost response replays the original
  /// outcome daemon-side instead of double-applying against a live run), run
  /// [send], and parse the updated detail the daemon returns on 200. Refusals
  /// (409/422/500 with an RFC 7807 body) propagate as DioExceptions the caller
  /// maps to UX.
  Future<SequenceDetail> _liveEdit(
      String id,
      Future<Response<dynamic>> Function(String url, Options options)
          send,
      {String endpoint = 'items'}) async {
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'sequence id must not be empty');
    }
    final key = 'le-${DateTime.now().microsecondsSinceEpoch}-'
        '${identityHashCode(this).toRadixString(16)}';
    final url = '/api/v1/sequences/${Uri.encodeComponent(id)}/run/$endpoint';
    final options = Options(headers: {'Idempotency-Key': key});
    Response<dynamic> res;
    try {
      res = await send(url, options);
    } on DioException catch (e) {
      // Transport-level failure (no response landed): the daemon may have
      // APPLIED the edit before the connection died. Retry once with the SAME
      // key — the daemon's per-run replay cache then returns the original
      // outcome instead of double-applying against the live run. A daemon that
      // RESPONDED (4xx/5xx) rejected/refused; rethrow those untouched.
      if (e.response != null) rethrow;
      res = await send(url, options);
    }
    final data = res.data;
    if (data is! Map<String, dynamic>) {
      throw FormatException(
          'live edit returned an unexpected body (${data.runtimeType})');
    }
    return SequenceDetail.fromJson(data);
  }

  @override
  Future<SequenceShareExport> exportShare(String id) async {
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'sequence id must not be empty');
    }
    final res = await _dio.post<dynamic>(
      '/api/v1/sequences/${Uri.encodeComponent(id)}/share-export',
    );
    final data = res.data;
    if (data is! Map<String, dynamic>) {
      throw FormatException(
          'share-export returned an unexpected body (${data.runtimeType})');
    }
    return SequenceShareExport.fromJson(data);
  }

  /// POST a lifecycle transition and return the accepted operation id. The
  /// daemon answers 202 with an OperationAccepted envelope ({ operation_id, … });
  /// a 409 (illegal transition for the current state) propagates as a DioException
  /// the caller surfaces.
  Future<String> _lifecycle(String id, String action,
      {Map<String, dynamic>? body}) async {
    // Hard guard (not assert): an empty id would POST to `/api/v1/sequences//$action`
    // — a malformed path that 404s or hits the wrong route. asserts are stripped
    // in release, so a direct caller with an empty id must fail loudly here.
    if (id.isEmpty) {
      throw ArgumentError.value(id, 'id', 'sequence id must not be empty');
    }
    final res = await _dio.post<dynamic>(
      '/api/v1/sequences/${Uri.encodeComponent(id)}/$action',
      data: body,
    );
    final data = res.data;
    final opId = data is Map<String, dynamic> ? data['operation_id'] : null;
    if (opId is! String) {
      throw FormatException('$action accepted but no operation_id was returned');
    }
    return opId;
  }

  /// force: true cancels in-flight requests immediately — intentional on a
  /// server change so a stale response can't land against the switched-away
  /// server. The trade-off: a lifecycle call (start/pause/abort) in flight when
  /// the provider disposes throws a DioException with an ambiguous outcome (the
  /// daemon may or may not have received it). The UI-wiring slice handles that
  /// DioException on lifecycle calls; the operation's true state is the WS
  /// `sequence.*` stream, not this Future.
  @override
  void close() => _dio.close(force: true);
}
