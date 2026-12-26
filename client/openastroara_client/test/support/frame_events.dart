/// Payloads of the frame events, with every field the daemon sends
/// (FrameEventWireTest pins the same fields on the C# side).
Map<String, dynamic> frameComplete(String id, {String? filter}) => {
      'frame_id': id,
      'session_id': 'night-1',
      'frame_type': 'light',
      'filter_name': filter,
    };

Map<String, dynamic> frameAnalyzed(String id) =>
    {'frame_id': id, 'hfr': 2, 'star_count': 128};
