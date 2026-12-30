import 'package:dio/dio.dart';

/// The rig's 409 for a refused command, as an API file passes it on: the cause
/// as `reason`, beside a title and a sentence the app must not show (ADR 0022).
DioException refusedAnswer(String reason) {
  final request = RequestOptions(path: '/refused');
  return DioException.badResponse(
    statusCode: 409,
    requestOptions: request,
    response: Response(
      requestOptions: request,
      statusCode: 409,
      data: {'reason': reason, 'title': 'A human title', 'detail': "The rig's English sentence."},
    ),
  );
}
