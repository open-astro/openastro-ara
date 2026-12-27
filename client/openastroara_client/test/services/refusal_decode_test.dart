import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/center_api.dart';
import 'package:openastroara/services/plate_solve_api.dart';
import 'package:openastroara/services/mount_pose_reason.dart';
import 'package:openastroara/services/refusal.dart';

/// ADR 0022 — the app decodes a Refusal once, in its API layer: a 4xx problem
/// body becomes a typed [Refusal] (cause + parameters). An unknown `reason`
/// or none keeps the daemon's `detail`, so an endpoint not yet moved reads as
/// it does today.
class _Daemon implements HttpClientAdapter {
  _Daemon(this.status, this.body);
  final int status;
  final Object body;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/problem+json'],
    },
  );
}

const _server = AraServer(hostname: 'x', port: 80);

PlateSolveApi _solver(_Daemon d) =>
    PlateSolveApi(_server, dio: Dio()..httpClientAdapter = d);

Matcher _refusal(
  RefusalCause? cause, {
  String? reason,
  String? detail,
  Map<String, Object?> parameters = const {},
}) => isA<Refusal>()
    .having((r) => r.cause, 'cause', cause)
    .having((r) => r.reason, 'reason', reason ?? cause?.token)
    .having((r) => r.detail, 'detail', detail)
    .having((r) => r.parameters, 'parameters', parameters);

void main() {
  test("a refused plan edit's answer, whose sentence is under error, keeps that sentence", () {
    final options = RequestOptions(path: '/run/fields');
    final refusal = Refusal.fromDio(DioException(
      requestOptions: options,
      response: Response(
        requestOptions: options,
        statusCode: 422,
        data: {'error': 'ExposureTime not changed: it must be above 0'},
      ),
    ));
    expect(refusal?.detail, 'ExposureTime not changed: it must be above 0');
  });

  test(
    'Check refused because the camera is busy decodes to the camera-busy cause',
    () async {
      final d = _Daemon(409, {
        'title': 'The camera is busy',
        'status': 409,
        'detail': 'The camera is busy with an exposure.',
        'reason': 'camera-busy',
      });
      await expectLater(
        _solver(d).verifyPosition(),
        throwsA(
          _refusal(
            RefusalCause.cameraBusy,
            detail: 'The camera is busy with an exposure.',
          ),
        ),
      );
    },
  );

  test(
    'a solve refused for unset optics decodes the cause and the missing values',
    () async {
      final d = _Daemon(422, {
        'title': 'Optics not set',
        'status': 422,
        'detail': 'Cannot plate-solve: telescope focal length (NaN) must be configured.',
        'reason': 'optics-not-set',
        'missing': ['focal_length'],
      });
      await expectLater(
        _solver(d).solve('frame-1'),
        throwsA(
          _refusal(
            RefusalCause.opticsNotSet,
            detail: 'Cannot plate-solve: telescope focal length (NaN) must be configured.',
            parameters: {
              'missing': ['focal_length'],
            },
          ),
        ),
      );
    },
  );

  test('Center refused while another centring runs decodes the cause and the running job', () async {
    final d = _Daemon(409, {
      'title': 'Another centring is running',
      'status': 409,
      'detail': 'A centering job for another target is already running.',
      'reason': 'center-in-progress',
      'job_id': '0b6c0e8e-4c1f-4d43-9b9a-2f7d1c4e5a10',
    });
    final api = CenterApi(_server, dio: Dio()..httpClientAdapter = d);
    await expectLater(
      api.start(5.5, 20),
      throwsA(
        _refusal(
          RefusalCause.centerInProgress,
          detail: 'A centering job for another target is already running.',
          parameters: {'job_id': '0b6c0e8e-4c1f-4d43-9b9a-2f7d1c4e5a10'},
        ),
      ),
    );
  });

  test(
    'a Center that fails on the daemon stays a server error, not a Refusal',
    () async {
      final d = _Daemon(500, {
        'title': 'Internal Server Error',
        'status': 500,
        'detail': 'boom',
      });
      final api = CenterApi(_server, dio: Dio()..httpClientAdapter = d);
      await expectLater(api.start(5.5, 20), throwsA(isA<DioException>()));
    },
  );

  test('a reason this app does not know keeps the daemon detail', () async {
    final d = _Daemon(409, {
      'title': 'Refused',
      'status': 409,
      'detail': 'The dome is closed.',
      'reason': 'dome-closed',
    });
    await expectLater(
      _solver(d).verifyPosition(),
      throwsA(
        _refusal(null, reason: 'dome-closed', detail: 'The dome is closed.'),
      ),
    );
  });

  test('an answer with no reason keeps the daemon detail', () async {
    final d = _Daemon(422, {
      'title': 'Unprocessable Entity',
      'status': 422,
      'detail': 'Plate-solver executable not found.',
    });
    await expectLater(
      _solver(d).verifyPosition(),
      throwsA(_refusal(null, detail: 'Plate-solver executable not found.')),
    );
  });

  test('a Start refused for another plan says which plan that is, and whether it stops already', () {
    final request = RequestOptions(path: '/start');
    DioException answer(Map<String, Object?> body) => DioException.badResponse(
      statusCode: 409,
      requestOptions: request,
      response: Response(requestOptions: request, statusCode: 409, data: body),
    );
    final r = Refusal.anotherPlanOf(
      answer({
        'reason': 'another-plan-running',
        'running_sequence_id': 'plan-a',
        'running_sequence_name': 'Plan A',
        'running_state': 'running',
      }),
    );
    expect(r?.runningPlanId, 'plan-a');
    expect(r?.runningPlanName, 'Plan A');
    expect(r?.runningPlanStops, isFalse);

    final stops = Refusal.anotherPlanOf(
      answer({
        'reason': 'another-plan-running',
        'running_sequence_id': 'plan-a',
        'running_sequence_name': null,
        'running_state': 'aborting',
      }),
    );
    expect(stops?.runningPlanName, isNull);
    expect(stops?.runningPlanStops, isTrue);
    expect(
      Refusal.anotherPlanOf(
        answer({'reason': 'camera-busy', 'running_sequence_id': 'plan-a'}),
      ),
      isNull,
    );
    expect(Refusal.anotherPlanOf(StateError('no')), isNull);
  });

  // Item L — a raw 409 from a mount command reads as the mount-position-
  // unverified refusal with its reason; any other answer is not one.
  test('a raw 409 decodes as the unverified-position refusal with its reason', () {
    final request = RequestOptions(path: '/slew');
    DioException answer(Map<String, Object?> body) => DioException.badResponse(
      statusCode: 409,
      requestOptions: request,
      response: Response(requestOptions: request, statusCode: 409, data: body),
    );
    final r = Refusal.mountPoseOf(
      answer({
        'reason': 'mount-position-unverified',
        'detail': 'x',
        'position_unverified_reason': 'pose_jump_on_reconnect',
        'home_is_sensor_search': true,
      }),
    );
    expect(r?.mountPoseReason, MountPoseReason.poseJumpOnReconnect);
    expect(r?.homeIsSensorSearch, isTrue);
    expect(Refusal.mountPoseOf(answer({'reason': 'camera-busy'})), isNull);
    expect(Refusal.mountPoseOf(StateError('no')), isNull);
  });

  test('nowhere to save frames is read from the reason, and from the old title of a rig from before it', () {
    final request = RequestOptions(path: '/start');
    bool of(Map<String, Object?> body, {int status = 409}) =>
        Refusal.of(
          DioException.badResponse(
            statusCode: status,
            requestOptions: request,
            response: Response(requestOptions: request, statusCode: status, data: body),
          ),
        )?.nowhereToSave ??
        false;
    expect(of({'title': 'The storage disk is missing', 'reason': 'storage-unavailable'}), isTrue);
    expect(of({'title': 'The storage disk is full', 'reason': 'storage-full', 'free_gb': 0.4}), isTrue);
    // An older rig has no reason.
    expect(of({'title': 'store_unavailable', 'detail': 'No storage disk'}), isTrue);
    expect(of({'title': 'bahtinov_focus_active', 'detail': 'The mask is on.'}), isFalse);
    expect(of({'title': 'The Bahtinov focus readout is running', 'reason': 'bahtinov-focus-active'}), isFalse);
    expect(of({'detail': 'The run is being stopped.'}), isFalse);
    expect(of({'title': 'store_unavailable'}, status: 500), isFalse);
  });
}
