import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/guide_darks_api.dart' show GuideDarksUnsupported;
import 'package:openastroara/services/guider_api.dart' show GuideStartFailed;
import 'package:openastroara/services/guider_logs_api.dart' show GuideLogsUnreadable;
import 'package:openastroara/util/friendly_error.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:openastroara/l10n/l10n.dart';

/// Pins the user-facing error copy: a raw DioException dump ("The request
/// connection took longer than 0:00:03.000000… RequestOptions.connectTimeout…")
/// must never reach a SnackBar — timeouts and connection failures read as
/// sentences a person can act on, and the server's own problem-detail wins when
/// it sent one.
final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  test("a start the guider gave up on reads as its reason, or points at the Guider log (#1664)", () {
    expect(friendlyError(_en, const GuideStartFailed('Stopped capturing'), action: 'start guiding'),
        "Guiding didn't start: Stopped capturing.");
    expect(friendlyError(_en, const GuideStartFailed(null), action: 'start guiding'),
        "Guiding didn't start. See the Guider log for why.");
  });

  test('a guiding start that failed on a black picture asks about the cap in the language of the app (#2438)', () {
    final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
    const failed = GuideStartFailed(
        'Is the cap still on the guide scope? The guide camera sees only black. The guider said: no star found');
    expect(friendlyError(pt, failed), allOf(contains(pt.capStillOn), contains('O guia disse: no star found')));
  });

  test('guide logs that the rig may not read say so (#1874)', () {
    expect(friendlyError(_en, const GuideLogsUnreadable(), action: 'read the guide logs'),
        "Ara on your rig is not allowed to read the guider's logs.");
  });

  test('a Resume behind a dome that is not open says what to do, in both languages', () {
    for (final (dome, en, pt) in [
      ('closed', 'The dome is closed. Open it, then press Resume.',
          'A cúpula está fechada. Abra-a e toque em Retomar.'),
      ('not_fully_open', 'The dome is not fully open. Open it fully, then press Resume.',
          'A cúpula não está totalmente aberta. Abra-a por completo e toque em Retomar.'),
      ('not_seen', 'Ara cannot see whether the dome is open. Open it fully and connect it again, then press Resume.',
          'O Ara não consegue ver se a cúpula está aberta. Abra-a por completo, conecte-a de novo e toque em Retomar.'),
      ('still_unsafe', 'It is still unsafe. When it is safe again, open the dome and press Resume.',
          'Ainda está inseguro. Quando ficar seguro de novo, abra a cúpula e toque em Retomar.'),
    ]) {
      final request = RequestOptions(path: '/api/v1/sequences/s/resume');
      final e = DioException(
        requestOptions: request,
        type: DioExceptionType.badResponse,
        response: Response(requestOptions: request, statusCode: 409, data: {
          'title': 'The dome is not open',
          'reason': 'dome-not-open',
          'detail': 'THE DAEMON SENTENCE',
          'dome': dome,
        }),
      );
      expect(friendlyError(_en, e, action: 'resume'), en);
      expect(friendlyError(lookupAppLocalizations(const Locale('pt', 'BR')), e, action: 'resume'), pt);
    }
  });

  test('connection timeout reads as an actionable sentence, not raw Dio text',
      () {
    final e = DioException(
      requestOptions: RequestOptions(path: '/api/v1/equipment/camera'),
      type: DioExceptionType.connectionTimeout,
      message:
          'The request connection took longer than 0:00:03.000000 and it was '
          'aborted. To get rid of this exception, try raising the '
          'RequestOptions.connectTimeout above the duration of 0:00:03.000000',
    );
    final msg = friendlyError(_en, e, action: 'read the camera');
    expect(msg, contains("Couldn't read the camera"));
    expect(msg, contains("didn't answer"));
    expect(msg, isNot(contains('connectTimeout')));
    expect(msg, isNot(contains('0:00:03')));
    expect(msg, isNot(contains('RequestOptions')));
  });

  test('receive timeout reads as the rig being busy', () {
    final e = DioException(
      requestOptions: RequestOptions(path: '/x'),
      type: DioExceptionType.receiveTimeout,
    );
    final msg = friendlyError(_en, e, action: 'save your settings');
    expect(msg, contains("Couldn't save your settings"));
    expect(msg, contains('took too long'));
  });

  test("the server's problem detail is surfaced verbatim (it's already human)",
      () {
    final e = DioException(
      requestOptions: RequestOptions(path: '/api/v1/equipment/camera/cooler'),
      response: Response(
        requestOptions: RequestOptions(path: '/api/v1/equipment/camera/cooler'),
        statusCode: 409,
        data: {'detail': 'this camera does not support cooling'},
      ),
    );
    expect(friendlyError(_en, e, action: 'set the cooler'),
        'this camera does not support cooling');
  });

  DioException bad(int code, [Object? data]) => DioException(
        requestOptions: RequestOptions(path: '/x'),
        type: DioExceptionType.badResponse,
        response: Response(requestOptions: RequestOptions(path: '/x'), statusCode: code, data: data),
      );

  test("a 404 with the daemon's sentence reads as that sentence (#1764)", () {
    expect(friendlyError(_en, bad(404, {'detail': 'No guide camera is known.'}), action: 'start guiding'),
        'No guide camera is known.');
    expect(failureReason(_en, bad(404, {'detail': 'No switch \'box\' is known.'})), "No switch 'box' is known.");
  });

  test('a 404 with no detail still reads as the generic not-found sentence (#1764)', () {
    final msg = friendlyError(_en, bad(404), action: 'load the library');
    expect(msg, contains("Couldn't load the library"));
    expect(msg, contains(_en.errorNotFound));
  });

  test('a server from before guide darks reads as an older rig', () {
    expect(failureReason(_en, const GuideDarksUnsupported()), contains('It may be running an older version of Ara.'));
  });

  test('the 400, 409, 422 and 507 details are unchanged, and a 500 detail is not shown (#1764)', () {
    for (final code in [400, 409, 422, 507]) {
      expect(friendlyError(_en, bad(code, {'detail': 'the rig said why'})), 'the rig said why', reason: '$code');
    }
    expect(friendlyError(_en, bad(500, {'detail': 'NullReferenceException at Foo'})), isNot(contains('NullReference')));
  });

  test('badResponse 500 maps to a check-the-logs sentence', () {
    final e = DioException(
      requestOptions: RequestOptions(path: '/x'),
      type: DioExceptionType.badResponse,
      response: Response(
        requestOptions: RequestOptions(path: '/x'),
        statusCode: 500,
      ),
    );
    final msg = friendlyError(_en, e, action: 'load the library');
    expect(msg, contains("Couldn't load the library"));
    expect(msg, contains('Logs'));
  });
}
