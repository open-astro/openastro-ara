import 'package:dio/dio.dart';

/// What the APIs throw when the rig does not answer in time.
final rigNoAnswer = DioException.connectionTimeout(
  timeout: const Duration(seconds: 3),
  requestOptions: RequestOptions(),
);

/// What they throw when the rig answers with the error [status].
DioException rigAnswers(int status) => DioException.badResponse(
  statusCode: status,
  requestOptions: RequestOptions(),
  response: Response(requestOptions: RequestOptions(), statusCode: status),
);
