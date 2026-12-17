import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/library_api.dart';

/// Answers the pages of one session's frames by their cursor.
class _Daemon implements HttpClientAdapter {
  _Daemon(this.pages);
  final Map<String?, Map<String, Object?>> pages;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(pages[options.queryParameters['cursor']]),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

Map<String, Object?> _page(List<String> ids, {String? next, bool more = false}) => {
  'items': [
    for (final id in ids) {'id': id},
  ],
  'next_cursor': next,
  'has_more': more,
};

LibraryApi _api(Map<String?, Map<String, Object?>> pages) => LibraryApi(
  const AraServer(hostname: 'x', port: 80),
  dio: Dio()..httpClientAdapter = _Daemon(pages),
);

void main() {
  test('sessionFiles reads every page', () async {
    final api = _api({
      null: _page(['a', 'b'], next: '2', more: true),
      '2': _page(['b', 'c'], next: '4', more: true),
      '4': _page(['d']),
    });
    expect((await api.sessionFiles('s')).ids, ['a', 'b', 'c', 'd']);
  });

  test('sessionFiles refuses a part of a session', () async {
    final noCursor = _api({
      null: _page(['a'], more: true),
    });
    await expectLater(noCursor.sessionFiles('s'), throwsFormatException);
    final goesNowhere = _api({
      null: _page(['a'], next: '1', more: true),
      '1': _page(['a'], next: '1', more: true),
    });
    await expectLater(goesNowhere.sessionFiles('s'), throwsFormatException);
  });

  test('sessionFiles names the targets of the light frames only', () async {
    Map<String, Object?> frame(String id, String type, String target) => {
      'id': id,
      'frame_type': type,
      'target_name': target,
    };
    final api = _api({
      null: {
        'items': [frame('a', 'light', 'M42'), frame('b', 'dark', 'Dark library')],
        'next_cursor': '2',
        'has_more': true,
      },
      '2': {
        'items': [frame('c', 'light', 'M31'), frame('d', 'light', 'M42')],
        'next_cursor': null,
        'has_more': false,
      },
    });
    final files = await api.sessionFiles('s');
    expect(files.ids, hasLength(4));
    expect(files.targets, {'M42', 'M31'});
  });
}
