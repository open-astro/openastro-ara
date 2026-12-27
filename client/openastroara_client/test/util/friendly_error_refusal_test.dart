import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/services/refusal.dart';
import 'package:openastroara/util/friendly_error.dart';

/// ADR 0022 rule 6 — each known Refusal cause is worded by the app, in
/// English and in pt-BR, from the arb files; the daemon's English `detail`
/// shows only for a cause the app does not know or an answer with no reason.
final _en = lookupAppLocalizations(const Locale('en'));
final _pt = lookupAppLocalizations(const Locale('pt', 'BR'));

const _detail = 'DAEMON DETAIL SENTENCE';

Refusal _known(RefusalCause cause) => Refusal(
  cause: cause,
  reason: cause.token,
  detail: _detail,
  parameters: cause == RefusalCause.opticsNotSet
      ? const {
          'missing': ['focal_length'],
        }
      : cause == RefusalCause.centerInProgress
      ? const {'job_id': '0b6c0e8e-4c1f-4d43-9b9a-2f7d1c4e5a10'}
      : cause == RefusalCause.belowHorizonLimit
      ? const {'altitude_deg': 14.2, 'limit_deg': 20}
      : cause == RefusalCause.aboveClearanceLimit
      ? const {'altitude_deg': 84.6, 'limit_deg': 80}
      : cause == RefusalCause.counterweightLimit
      ? const {
          'hour_angle_hours': -11.13,
          'counterweight_angle_deg': 77.0,
          'limit_deg': 60,
        }
      : cause == RefusalCause.storageFull
      ? const {'free_gb': 0.4}
      : const {},
);

/// The same refusal as most API files pass it on: the raw answer of the rig.
DioException _raw(Map<String, Object?> body, {int status = 409}) {
  final request = RequestOptions(path: '/refused');
  return DioException(
    requestOptions: request,
    type: DioExceptionType.badResponse,
    response: Response(requestOptions: request, statusCode: status, data: body),
  );
}

void main() {
  for (final cause in RefusalCause.values) {
    test(
      '${cause.token} is worded by the app in English and in pt-BR, not with the daemon detail',
      () {
        final en = failureReason(_en, _known(cause));
        final pt = failureReason(_pt, _known(cause));
        expect(en, isNot(contains(_detail)));
        expect(pt, isNot(contains(_detail)));
        expect(
          en,
          isNot(failureReason(_en, Exception('x'))),
          reason: 'its own sentence, not the generic one',
        );
        expect(
          pt,
          isNot(failureReason(_pt, Exception('x'))),
          reason: 'its own sentence, not the generic one',
        );
        expect(pt, isNot(en), reason: 'the pt-BR sentence is its own');
        expect(
          friendlyError(_en, _known(cause), action: 'check the position'),
          en,
        );
      },
    );
  }

  test('each cause has a sentence of its own', () {
    final en = {
      for (final c in RefusalCause.values) failureReason(_en, _known(c)),
    };
    final pt = {
      for (final c in RefusalCause.values) failureReason(_pt, _known(c)),
    };
    expect(en, hasLength(RefusalCause.values.length));
    expect(pt, hasLength(RefusalCause.values.length));
  });

  test('a turn past the rotator limits says the angles', () {
    const refused = Refusal(
      cause: RefusalCause.rotatorOutOfRange,
      reason: 'rotator-out-of-range',
      detail: _detail,
      parameters: {'target_deg': 200.25, 'min_deg': -90, 'max_deg': 90.0},
    );
    expect(
      failureReason(_en, refused),
      allOf(contains('200.3°'), contains('-90.0° to 90.0°'), contains('Rig limits & bridge')),
    );
  });

  test('a start refused as not safe from here says what its turn would break and where to point', () {
    String words(Object? risks) => failureReason(
      _en,
      Refusal(
        cause: RefusalCause.polarAlignNotSafeHere,
        reason: 'polar-align-not-safe-here',
        detail: _detail,
        parameters: {'risks': risks},
      ),
    );
    expect(words('horizon,counterweight'), contains('under your horizon'));
    expect(words('horizon'), contains('Point higher in the east'));
    expect(words('counterweight'), contains('lift the counterweight'));
    expect(words('clearance'), contains('Point lower in the sky'));
    expect(words('counterweight_up_now'), contains('other side of the meridian'));
    expect(words('unread'), contains("didn't say where it points"));
    expect(words(null), isNot(contains(_detail)));
  });

  test('the optics sentence names the missing value', () {
    String words(List<String> missing) => failureReason(
      _en,
      Refusal(
        cause: RefusalCause.opticsNotSet,
        reason: 'optics-not-set',
        detail: _detail,
        parameters: {'missing': missing},
      ),
    );
    expect(words(['focal_length']), isNot(words(['pixel_size'])));
  });

  test('a full disk says how much is free, and not that the disk is missing', () {
    for (final l in [_en, _pt]) {
      final words = failureReason(l, _known(RefusalCause.storageFull));
      expect(words, contains(l == _en ? '0.4 GB' : '0,4 GB'));
      expect(words, isNot(l.refusalStorageUnavailable));
    }
    expect(failureReason(_en, _known(RefusalCause.storageFull)), isNot(contains('missing')));
  });

  // A drive that was never chosen on the Storage page is "missing" too, and so is a new one after a full
  // one: plugging it in does not help before it is chosen there. Take One has no button that goes there.
  test('a missing and a full disk both say to choose a disk in the Storage settings', () {
    for (final cause in [RefusalCause.storageUnavailable, RefusalCause.storageFull]) {
      expect(failureReason(_en, _known(cause)), contains('in Storage settings'));
      expect(failureReason(_pt, _known(cause)), contains('em Configurações de armazenamento'));
    }
    expect(failureReason(_en, _known(RefusalCause.storageUnavailable)), isNot(contains('back in')));
  });

  test('a refused focus offset calibration says what it needs', () {
    for (final (cause, needs) in [
      (RefusalCause.noCamera, 'camera'),
      (RefusalCause.focuserNotConnected, 'No focuser'),
      (RefusalCause.filterWheelNotConnected, 'No filter wheel'),
      (RefusalCause.offsetCalibrationManualWheel, 'motorised filter wheel'),
      (RefusalCause.offsetCalibrationRelativeFocuser, 'absolute focuser'),
      (RefusalCause.offsetCalibrationNoFilter, 'at least one filter'),
      (RefusalCause.anotherRoutineRunning, 'another routine'),
      (RefusalCause.offsetCalibrationActive, 'calibration is running'),
    ]) {
      expect(failureReason(_en, _known(cause)), contains(needs));
    }
  });

  // As most API files pass it on: the raw 409.
  test('a refused filter wheel, main camera or cancel says what is wrong and what to do, in both languages', () {
    const words = {
      'filter-wheel-not-connected': ('No filter wheel is connected. Connect it', 'Nenhuma roda de filtros está conectada. Conecte-a'),
      'not-manual-filter-wheel': ('manual filter wheel is not in use', 'roda de filtros manual não está em uso'),
      'manual-wheel-no-filters': ('Name them in Filter wheel settings', 'Dê nome a eles em Configurações da roda de filtros'),
      'guide-camera-in-use': ('disconnect the guider first', 'desconecte o Guia primeiro'),
      'offset-calibration-not-running': ('nothing to stop', 'nada para parar'),
      'offset-calibration-no-results': ('to save or discard', 'para salvar ou descartar'),
      'autofocus-not-running': ('nothing to cancel', 'nada para cancelar'),
    };
    for (final MapEntry(key: reason, value: (en, pt)) in words.entries) {
      final refused = _raw({'reason': reason, 'title': 'A human title', 'detail': _detail});
      expect(failureReason(_en, refused), contains(en));
      expect(failureReason(_pt, refused), contains(pt));
    }
  });

  // Every `routine` the daemon sends (CompositionRootSmokeTest, ComposedRoutines).
  test('a start refused for another routine names that routine, in both languages', () {
    String words(AppLocalizations l, String? routine) => failureReason(
      l,
      Refusal(
        cause: RefusalCause.anotherRoutineRunning,
        reason: 'another-routine-running',
        detail: _detail,
        parameters: {'routine': ?routine},
      ),
    );
    const names = {
      'plan': ('A plan', 'Um plano'),
      'polar_align': ('Polar alignment', 'alinhamento polar'),
      'center': ('Centering', 'centramento'),
      'end_night': ('End Night', 'Encerrar noite'),
      'guiding_step': ('Guiding step', 'etapa de Guiagem'),
      // Not a routine of the rig's: guide darks are refused while it guides.
      'guiding': ('Guiding is running', 'A guiagem está em andamento'),
      'position_check': ("mount's position", 'posição da montagem'),
      'offset_calibration': ('focus offset calibration', 'calibração dos offsets de foco'),
      'autofocus': ('Autofocus', 'foco automático'),
      'bahtinov': ('Bahtinov readout', 'leitura de Bahtinov'),
      'guide_focus': ("guide camera's live focus", 'foco ao vivo da câmera de guiagem'),
      'guide_darks': ('guide dark build', 'darks de guiagem'),
      'rotation': ('Rotate camera', 'Girar câmera'),
      'live_view': ('Live View', 'Live View'),
    };
    for (final MapEntry(key: routine, value: (en, pt)) in names.entries) {
      expect(words(_en, routine), contains(en));
      expect(words(_pt, routine), contains(pt));
    }
    // A routine this app does not know yet, and a rig that names none.
    for (final l in [_en, _pt]) {
      expect(words(l, 'dome_sync'), words(l, null));
      expect(words(l, null), isNot(contains(_detail)));
    }
    expect(words(_en, null), contains('A plan or another routine'));
  });

  // No build runs then, so nothing can be stopped.
  test('a start refused while Ara puts the guide camera back says so, in both languages', () {
    const refusal = Refusal(
      cause: RefusalCause.anotherRoutineRunning,
      reason: 'another-routine-running',
      detail: _detail,
      parameters: {'routine': 'guide_darks_put_back'},
    );
    expect(failureReason(_en, refusal), "Ara is putting the guide camera's settings back. Try again in a moment.");
    expect(
      failureReason(_pt, refusal),
      'O Ara está restaurando as configurações da câmera de guiagem. Tente de novo em instantes.',
    );
  });

  test('more than one device that is not connected: the sentence names them all, in both languages', () {
    String words(AppLocalizations l, RefusalCause cause, List<String> missing) => failureReason(
      l,
      Refusal(cause: cause, reason: cause.token, detail: _detail, parameters: {'missing': missing}),
    );
    const names = {
      'camera': ('camera', 'câmera'),
      'focuser': ('focuser', 'focalizador'),
      'filter_wheel': ('filter wheel', 'roda de filtros'),
    };
    for (final missing in [
      ['camera', 'focuser'],
      ['camera', 'filter_wheel'],
      ['focuser', 'filter_wheel'],
      ['camera', 'focuser', 'filter_wheel'],
    ]) {
      final cause = missing.first == 'camera' ? RefusalCause.noCamera : RefusalCause.focuserNotConnected;
      for (final MapEntry(key: device, value: (en, pt)) in names.entries) {
        final named = missing.contains(device);
        expect(words(_en, cause, missing).contains(en), named, reason: '$device in $missing');
        expect(words(_pt, cause, missing).contains(pt), named, reason: '$device in $missing');
      }
    }
    // One device alone keeps the sentence of its cause.
    expect(words(_en, RefusalCause.noCamera, ['camera']), _en.refusalNoCamera);
    expect(words(_en, RefusalCause.focuserNotConnected, ['focuser']), _en.refusalFocuserNotConnected);
  });

  test('the below-horizon sentence names the altitude and the limit', () {
    for (final l in [_en, _pt]) {
      final words = failureReason(l, _known(RefusalCause.belowHorizonLimit));
      expect(words, contains('14'));
      expect(words, contains('20'));
    }
  });

  test('the clearance sentence names the altitude and the limit, in both languages (#1589)', () {
    for (final l in [_en, _pt]) {
      final words = failureReason(l, _known(RefusalCause.aboveClearanceLimit));
      expect(words, contains(l == _en ? '84.6°' : '84,6°'));
      expect(words, contains(l == _en ? '80.0°' : '80,0°'));
    }
  });

  test('a polar-align start away from Home says to send the mount Home first, in both languages', () {
    const refusal = Refusal(
      cause: RefusalCause.polarAlignNotHome,
      reason: 'polar-align-not-home',
      detail: _detail,
    );
    expect(
      failureReason(_en, refusal),
      'The mount is not at Home. Send it Home first, then start polar alignment.',
    );
    expect(failureReason(_pt, refusal), _pt.refusalPolarAlignNotHome);
    expect(_pt.refusalPolarAlignNotHome, isNot(_en.refusalPolarAlignNotHome));
  });

  test('an unverified mount position read too early says to try again (#2070)', () {
    for (final l in [_en, _pt]) {
      const early = Refusal(
        cause: RefusalCause.mountPositionUnverified,
        reason: 'mount-position-unverified',
        detail: 'The daemon detail.',
        parameters: {'position_unverified_reason': 'not_read_yet'},
      );
      expect(failureReason(l, early), l.refusalMountPositionNotReadYet);
      expect(failureReason(l, _known(RefusalCause.mountPositionUnverified)),
          l.refusalMountPositionUnverified);
    }
  });

  test('a position left unverified by an unconfirmed stop says so, in both languages (#2066)', () {
    for (final l in [_en, _pt]) {
      const stop = Refusal(
        cause: RefusalCause.mountPositionUnverified,
        reason: 'mount-position-unverified',
        detail: 'The daemon detail.',
        parameters: {'position_unverified_reason': 'stop_unconfirmed'},
      );
      expect(failureReason(l, stop), l.refusalMountPositionStopUnconfirmed);
    }
    expect(_pt.refusalMountPositionStopUnconfirmed, isNot(_en.refusalMountPositionStopUnconfirmed));
  });
  // #2173 — on a mount whose driver says its Home is a sensor search, Home
  // clears the warning by itself, after a power loss too: no eye check.
  test('a refusal on a sensor-search mount says Home clears it by itself, in both languages (#2173)', () {
    for (final l in [_en, _pt]) {
      const sensor = Refusal(
        cause: RefusalCause.mountPositionUnverified,
        reason: 'mount-position-unverified',
        detail: 'The daemon detail.',
        parameters: {
          'position_unverified_reason': 'at_home_on_connect',
          'home_is_sensor_search': true,
        },
      );
      const model = Refusal(
        cause: RefusalCause.mountPositionUnverified,
        reason: 'mount-position-unverified',
        detail: 'The daemon detail.',
        parameters: {
          'position_unverified_reason': 'at_home_on_connect',
          'home_is_sensor_search': false,
        },
      );
      expect(failureReason(l, sensor), l.refusalMountPositionSensorSearch);
      expect(failureReason(l, model), l.refusalMountPositionUnverified);
    }
    expect(_pt.refusalMountPositionSensorSearch, isNot(_en.refusalMountPositionSensorSearch));
  });
  test(
    'the counterweight sentence names the hour angle, the angle and the limit',
    () {
      for (final l in [_en, _pt]) {
        final words = failureReason(l, _known(RefusalCause.counterweightLimit));
        expect(words, contains(l == _en ? '-11.1' : '-11,1'));
        expect(words, contains('77'));
        expect(words, contains('60'));
      }
    },
  );
  test('a Start refused for another plan names it, and says to stop it or to wait', () {
    Refusal refused(String? name, String state) => Refusal(
      cause: RefusalCause.anotherPlanRunning,
      reason: 'another-plan-running',
      detail: _detail,
      parameters: {
        'running_sequence_id': 'plan-a',
        'running_sequence_name': name,
        'running_state': state,
      },
    );
    List<String?> words(Refusal r) => [
      failureReason(_en, r),
      failureReason(_pt, r),
    ];
    expect(words(refused('M31 night', 'paused')), [
      'Not started: the plan "M31 night" is not over yet. Stop it first.',
      'Não iniciado: o plano "M31 night" ainda não terminou. Pare-o primeiro.',
    ]);
    expect(words(refused('M31 night', 'aborting')), [
      'Not started: the plan "M31 night" is still stopping. Try again in a moment.',
      'Não iniciado: o plano "M31 night" ainda está parando. Tente de novo em instantes.',
    ]);
    expect(words(refused(null, 'running')), [
      'Not started: another plan is not over yet. Stop it first.',
      'Não iniciado: outro plano ainda não terminou. Pare-o primeiro.',
    ]);
    expect(words(refused(null, 'aborting')), [
      'Not started: another plan is still stopping. Try again in a moment.',
      'Não iniciado: outro plano ainda está parando. Tente de novo em instantes.',
    ]);
  });

  test('a cause the app does not know shows the daemon detail', () {
    const r = Refusal(
      cause: null,
      reason: 'dome-closed',
      detail: 'The dome is closed.',
    );
    expect(
      friendlyError(_en, r, action: 'check the position'),
      'The dome is closed.',
    );
    expect(failureReason(_pt, r), 'The dome is closed.');
  });

  test('an answer with no reason shows the daemon detail', () {
    const r = Refusal(
      cause: null,
      reason: null,
      detail: 'Plate-solver executable not found.',
    );
    expect(failureReason(_en, r), 'Plate-solver executable not found.');
  });

  test('a raw answer with a declared reason is worded by the app, not with the daemon detail', () {
    for (final cause in RefusalCause.values) {
      final known = _known(cause);
      final raw = _raw({
        'title': 'A title',
        'detail': _detail,
        'reason': cause.token,
        ...known.parameters,
      });
      for (final l in [_en, _pt]) {
        final words = failureReason(l, known);
        expect(failureReason(l, raw), words, reason: cause.token);
        expect(friendlyError(l, raw, action: 'go to M 42'), words, reason: cause.token);
      }
    }
  });

  test('a raw answer with a reason the app does not know, or none, still shows the daemon detail', () {
    for (final l in [_en, _pt]) {
      expect(
        failureReason(l, _raw({'reason': 'dome-closed', 'detail': 'The dome is closed.'})),
        'The dome is closed.',
      );
      expect(
        friendlyError(l, _raw({'title': 'run_in_progress', 'detail': 'A sequence is running.'})),
        'A sequence is running.',
      );
    }
  });
}
