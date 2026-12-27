/// A single §60.9 server event as delivered over the WebSocket stream
/// (`GET /api/v1/ws`). The wire envelope is `{type, ts, seq, payload}`
/// (snake_case); see `WsEventEnvelopeDto` on the server.
///
/// [seq] is a per-connection monotonic sequence number — the client tracks the
/// highest seen so it can resume after a reconnect (see [WsEventStream]).
class WsEvent {
  /// Event-type token, e.g. `guider.dark_library.complete` or
  /// `diagnostics.health_changed`. Routing is by this string.
  final String type;

  /// Server-assigned timestamp (RFC 3339 / ISO 8601, UTC).
  final DateTime ts;

  /// Monotonic per-connection sequence number.
  final int seq;

  /// Event-specific data. Always a JSON object on the wire; an empty map when
  /// the event carries no payload.
  final Map<String, dynamic> payload;

  /// Sent again after a reconnect: it tells what was true when the link was
  /// down, not now. A count of seconds in it has run on since.
  final bool replayed;

  const WsEvent({
    required this.type,
    required this.ts,
    required this.seq,
    this.payload = const <String, dynamic>{},
    this.replayed = false,
  });

  /// Parse one decoded envelope frame. Throws [FormatException] when the frame
  /// is missing the required `type`/`seq` fields or they are the wrong type, so
  /// a malformed frame fails loudly at the boundary rather than silently.
  factory WsEvent.fromJson(Map<String, dynamic> json, {bool replayed = false}) {
    final type = json['type'];
    final seq = json['seq'];
    if (type is! String || seq is! int) {
      throw FormatException('WsEvent frame missing string "type" / int "seq"', json);
    }
    return WsEvent(
      type: type,
      seq: seq,
      replayed: replayed,
      // A missing or unparseable timestamp falls back to the epoch rather than
      // throwing — ts is cosmetic, so a bad one shouldn't drop an otherwise-valid
      // event (only a missing type/seq, above, is fatal).
      ts: _parseTs(json['ts']),
      payload: json['payload'] is Map<String, dynamic>
          ? json['payload'] as Map<String, dynamic>
          : const <String, dynamic>{},
    );
  }

  /// The typed payload, read by the generated class's `fromJson` (ws_event_types.dart),
  /// or null when a field is missing or has the wrong type. Most listeners then ignore the
  /// event. The Stop button of a moving mount does not: it goes by the event's name alone.
  T? payloadAs<T extends Object>(T Function(Map<String, dynamic>) fromJson) {
    try {
      return fromJson(payload);
    } on TypeError {
      return null;
    }
  }

  static DateTime _parseTs(dynamic ts) {
    if (ts is String) {
      return DateTime.tryParse(ts) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    }
    return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }

  @override
  String toString() => 'WsEvent($type, seq=$seq, ts=$ts)';
}
