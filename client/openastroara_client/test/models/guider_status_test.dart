import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:openastroara/l10n/l10n.dart';

final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  group('GuiderStatus.fromJson', () {
    test('parses a connected, guiding descriptor with RMS', () {
      final s = GuiderStatus.fromJson(<String, dynamic>{
        'device_id': 'phd2',
        'name': 'OpenAstro Guider',
        'state': 'connected',
        'runtime': <String, dynamic>{
          'state': 'guiding',
          'rms_total': 0.42,
          'rms_ra': 0.31,
          'rms_dec': 0.28,
          'current_profile': 'ara-c14-cem120-a3f8',
        },
      });
      expect(s.connectionState, GuiderConnectionState.connected);
      expect(s.isConnected, isTrue);
      expect(s.runtimeState, GuiderRuntimeState.guiding);
      expect(s.rmsTotal, 0.42);
      expect(s.rmsRa, 0.31);
      expect(s.rmsDec, 0.28);
      expect(s.currentProfile, 'ara-c14-cem120-a3f8');
      // No arcsec figures on this payload → null, never a guessed conversion.
      expect(s.rmsTotalArcsec, isNull);
    });

    group('a guider without its camera (#1871)', () {
      GuiderStatus says(String? lost, {String state = 'connected', String runtime = 'calibrating'}) => GuiderStatus.fromJson({
            'name': 'PHD2',
            'state': state,
            'runtime': {'state': runtime, 'calibration_direction': 'North', 'guide_camera_lost': lost},
          });

      test('each reason of the rig has its own sentence, in English and in Portuguese', () {
        const tokens = ['not_connected', 'no_pictures', 'bridge_silent', 'keeps_dropping', 'unknown'];
        for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
          final l = lookupAppLocalizations(locale);
          final said = [for (final t in tokens) guideCameraLostText(l, says(t))!];
          expect(said.toSet(), hasLength(tokens.length), reason: '$locale');
        }
        expect(guideCameraLostText(_en, says('no_pictures')),
            'The guide camera stopped sending pictures. Check its USB cable and its power.');
      });

      test('only the screen adds what happens next', () {
        expect(guideCameraLostText(_en, says('no_pictures')), isNot(contains('by itself')));
        expect(guideCameraLostText(_en, says('no_pictures'), next: 'Next.'),
            'The guide camera stopped sending pictures. Check its USB cable and its power. Next.');
        expect(guideCameraLostText(_en, says(null), next: 'Next.'), isNull);
      });

      test('a reason of a newer rig reads as disconnected', () {
        expect(guideCameraLostText(_en, says('eaten_by_a_fox')), 'The guide camera is disconnected.');
      });

      test('it stands in place of the phase, its calibration leg included', () {
        expect(says('not_connected').runtimeSummary(_en), 'Guide camera disconnected');
        expect(says(null).runtimeSummary(_en), 'Calibrating · North');
      });

      test('nothing is said with the camera there, or with no guider at all', () {
        expect(guideCameraLostText(_en, says(null)), isNull);
        expect(guideCameraLostText(_en, null), isNull);
        expect(guideCameraLostText(_en, says('not_connected', state: 'disconnected')), isNull);
        expect(says('not_connected', state: 'disconnected').runtimeSummary(_en), 'Not connected');
      });

      test("the guider's own pages say what becomes of what it ended, and guiding also once the camera is back", () {
        GuiderStatus after(String? what, {String? lost, String runtime = 'stopped', String state = 'connected'}) => GuiderStatus.fromJson({
              'name': 'PHD2',
              'state': state,
              'runtime': {'state': runtime, 'guide_camera_lost': lost, 'after_camera_drop': what},
            });
        final lost = _en.guideCameraLostNotConnected;
        expect(guideCameraNote(_en, after('live_view_waits', lost: 'not_connected')), '$lost ${_en.guideCameraLostLiveViewWaits}');
        expect(guideCameraNote(_en, after('guiding_ended', lost: 'not_connected')), '$lost ${_en.guideCameraLostGuidingEnded}');
        expect(guideCameraNote(_en, after(null, lost: 'not_connected')), lost);
        expect(guideCameraNote(_en, after('guiding_ended')), _en.guideCameraBackGuidingEnded);
        expect(guideCameraNote(_en, after('guiding_ended', runtime: 'calibrating')), isNull);
        expect(guideCameraNote(_en, after('live_view_waits')), isNull, reason: 'it is about to start');
        expect(guideCameraNote(_en, after('guiding_ended', state: 'disconnected')), isNull);
        expect(guideCameraNote(_en, null), isNull);
        expect(after('live_view_waits').liveViewWaits, isTrue);
        expect(after('live_view_waits', state: 'disconnected').liveViewWaits, isFalse);
        expect(after('live_view_waits') == after(null), isFalse);
      });

      test('a camera that goes makes a new status', () {
        expect(says('not_connected'), isNot(says(null)));
        expect(says('not_connected'), says('not_connected'));
      });
    });

    test('parses the guider profile list for the Settings picker', () {
      final s = GuiderStatus.fromJson({
        'device_id': 'PHD2_Single',
        'name': 'PHD2',
        'state': 'connected',
        'runtime': {
          'state': 'stopped',
          'profiles': [
            {'id': 1, 'name': 'Default'},
            {'id': 4, 'name': 'ara-main'},
            {'name': 'no id is dropped'},
          ],
        },
      });
      expect(s.profiles, {1: 'Default', 4: 'ara-main'});
      expect(
        GuiderStatus.fromJson(const {'name': 'PHD2', 'state': 'disconnected'})
            .profiles,
        isEmpty,
      );
    });

    test('parses the daemon arcsec RMS alongside the pixel figures', () {
      final s = GuiderStatus.fromJson(<String, dynamic>{
        'name': 'PHD2',
        'state': 'connected',
        'runtime': <String, dynamic>{
          'state': 'guiding',
          'rms_total': 0.42,
          'rms_ra': 0.31,
          'rms_dec': 0.28,
          'rms_total_arcsec': 0.84,
          'rms_ra_arcsec': 0.62,
          'rms_dec_arcsec': 0.56,
        },
      });
      expect(s.rmsTotal, 0.42);
      expect(s.rmsTotalArcsec, 0.84);
      expect(s.rmsRaArcsec, 0.62);
      expect(s.rmsDecArcsec, 0.56);
    });

    test('star_lost runtime token maps to the camelCase enum', () {
      final s = GuiderStatus.fromJson(<String, dynamic>{
        'device_id': 'phd2',
        'name': 'OpenAstro Guider',
        'state': 'connected',
        'runtime': <String, dynamic>{'state': 'star_lost'},
      });
      expect(s.runtimeState, GuiderRuntimeState.starLost);
    });

    test('the out-of-step reason makes a different status, so listeners rebuild (#1665)', () {
      GuiderStatus at(String? reason) =>
          GuiderStatus.fromJson(<String, dynamic>{
            'state': 'connected',
            'runtime': <String, dynamic>{
              'state': 'stopped',
              'out_of_step_reason': reason,
            },
          });
      expect(at('refused'), isNot(at(null)));
      expect(at('refused'), at('refused'));
    });

    test('a calibrating guider carries the leg, step and distance', () {
      final s = GuiderStatus.fromJson(<String, dynamic>{
        'device_id': 'phd2',
        'name': 'PHD2',
        'state': 'connected',
        'runtime': <String, dynamic>{
          'state': 'calibrating',
          'calibration_direction': 'North',
          'calibration_step': 7,
          'calibration_distance_px': 11.9,
        },
      });
      expect(s.runtimeState, GuiderRuntimeState.calibrating);
      expect(s.calibrationText(_en), 'North step 7 · 11.9 px');
      final bare = GuiderStatus.fromJson(<String, dynamic>{
        'state': 'connected',
        'runtime': <String, dynamic>{'state': 'calibrating'},
      });
      expect(bare.calibrationText(_en), isNull, reason: 'no leg reported yet');
    });

    test('the leg reads "of <target> px" when the guider reports its calibration distance, else today\'s text', () {
      GuiderStatus leg(Map<String, dynamic> extra) =>
          GuiderStatus.fromJson(<String, dynamic>{
            'state': 'connected',
            'runtime': <String, dynamic>{
              'state': 'calibrating',
              'calibration_direction': 'West',
              'calibration_step': 3,
              'calibration_distance_px': 11.94,
              ...extra,
            },
          });
      expect(leg({'calibration_target_px': 25}).calibrationTargetPx, 25.0);
      expect(
        leg({'calibration_target_px': 25}).calibrationText(_en),
        'West step 3 · 11.9 of 25 px',
      );
      expect(
        leg({'calibration_target_px': 25}).runtimeSummary(_en),
        'Calibrating · West step 3 · 11.9 of 25 px',
      );
      expect(
        leg({'calibration_target_px': 12.5}).calibrationText(_en),
        'West step 3 · 11.9 of 12.5 px',
      );
      expect(
        leg({}).calibrationTargetPx,
        isNull,
        reason: 'an older daemon sends no target',
      );
      expect(leg({}).calibrationText(_en), 'West step 3 · 11.9 px');
      expect(
        leg({'calibration_target_px': null}).calibrationText(_en),
        'West step 3 · 11.9 px',
      );
      expect(
        leg({'calibration_target_px': 'junk'}).calibrationText(_en),
        'West step 3 · 11.9 px',
      );
    });

    test('looping, a selected star and settling are their own phases', () {
      GuiderStatus withState(String token) =>
          GuiderStatus.fromJson(<String, dynamic>{
            'state': 'connected',
            'runtime': <String, dynamic>{'state': token},
          });
      expect(withState('looping').runtimeState, GuiderRuntimeState.looping);
      expect(
        withState('star_selected').runtimeState,
        GuiderRuntimeState.starSelected,
      );
      expect(withState('settling').runtimeState, GuiderRuntimeState.settling);
      expect(withState('assistant').runtimeState, GuiderRuntimeState.assistant);
      expect(withState('assistant').runtimeSummary(_en), 'Guiding Assistant');
      expect(withState('looping').runtimeSummary(_en), 'Looping');
      expect(withState('settling').runtimeSummary(_en), 'Settling');
    });

    test(
      'the summary carries the calibration leg and says when not connected',
      () {
        final cal = GuiderStatus.fromJson(<String, dynamic>{
          'state': 'connected',
          'runtime': <String, dynamic>{
            'state': 'calibrating',
            'calibration_direction': 'West',
            'calibration_step': 3,
            'calibration_distance_px': 4.2,
          },
        });
        expect(cal.runtimeSummary(_en), 'Calibrating · West step 3 · 4.2 px');
        expect(
          GuiderStatus.fromJson(<String, dynamic>{'state': 'disconnected'})
              .runtimeSummary(_en),
          'Not connected',
        );
        for (final s in GuiderRuntimeState.values) {
          expect(guiderRuntimeText(_en, s), isNotEmpty);
        }
      },
    );

    test('a disconnected guider has null RMS and stopped/unknown runtime', () {
      final s = GuiderStatus.fromJson(<String, dynamic>{
        'device_id': 'phd2',
        'name': 'OpenAstro Guider',
        'state': 'disconnected',
        'runtime': <String, dynamic>{'state': 'stopped'},
      });
      expect(s.connectionState, GuiderConnectionState.disconnected);
      expect(s.isConnected, isFalse);
      expect(s.runtimeState, GuiderRuntimeState.stopped);
      expect(s.rmsTotal, isNull);
    });

    test('unrecognised tokens degrade to unknown rather than throwing', () {
      final s = GuiderStatus.fromJson(<String, dynamic>{
        'state': 'reticulating',
        'runtime': <String, dynamic>{'state': 'splining'},
      });
      expect(s.connectionState, GuiderConnectionState.unknown);
      expect(s.runtimeState, GuiderRuntimeState.unknown);
      expect(s.name, 'Guider', reason: 'defaults when name absent');
    });

    test(
      'a missing runtime object degrades to unknown runtime, not a throw',
      () {
        final s = GuiderStatus.fromJson(<String, dynamic>{
          'device_id': 'phd2',
          'name': 'OpenAstro Guider',
          'state': 'connecting',
        });
        expect(s.connectionState, GuiderConnectionState.connecting);
        expect(s.runtimeState, GuiderRuntimeState.unknown);
        expect(s.rmsTotal, isNull);
      },
    );

    test('integer RMS values coerce to double', () {
      final s = GuiderStatus.fromJson(<String, dynamic>{
        'state': 'connected',
        'runtime': <String, dynamic>{'state': 'guiding', 'rms_total': 1},
      });
      expect(s.rmsTotal, 1.0);
    });

    test(
      'wrong-typed string fields degrade to null/default rather than throwing',
      () {
        final s = GuiderStatus.fromJson(<String, dynamic>{
          'device_id': 42, // not a String
          'name': 7, // not a String
          'state': <String, dynamic>{}, // not a String
          'runtime': <String, dynamic>{'state': 99, 'current_profile': true},
        });
        expect(s.deviceId, isNull);
        expect(s.name, 'Guider');
        expect(s.connectionState, GuiderConnectionState.unknown);
        expect(s.runtimeState, GuiderRuntimeState.unknown);
        expect(s.currentProfile, isNull);
      },
    );

    test('string-encoded RMS values are coerced to double', () {
      final s = GuiderStatus.fromJson(<String, dynamic>{
        'state': 'connected',
        'runtime': <String, dynamic>{
          'state': 'guiding',
          'rms_total': '0.42',
          'rms_ra': 'nope',
        },
      });
      expect(s.rmsTotal, 0.42);
      expect(s.rmsRa, isNull, reason: 'unparseable string → null');
    });

    test('non-finite RMS values are filtered to null', () {
      final s = GuiderStatus.fromJson(<String, dynamic>{
        'state': 'connected',
        'runtime': <String, dynamic>{
          'state': 'guiding',
          'rms_total': 'NaN',
          'rms_ra': 'Infinity',
          'rms_dec': double.nan,
        },
      });
      expect(s.rmsTotal, isNull);
      expect(s.rmsRa, isNull);
      expect(s.rmsDec, isNull);
    });

    test(
      'value equality — equal-content parses compare equal (no rebuild churn)',
      () {
        Map<String, dynamic> frame() => <String, dynamic>{
          'device_id': 'phd2',
          'name': 'OpenAstro Guider',
          'state': 'connected',
          'runtime': <String, dynamic>{'state': 'guiding', 'rms_total': 0.4},
        };
        final a = GuiderStatus.fromJson(frame());
        final b = GuiderStatus.fromJson(frame());
        expect(a, equals(b));
        expect(a.hashCode, b.hashCode);

        final c = GuiderStatus.fromJson(frame()..['state'] = 'disconnected');
        expect(a, isNot(equals(c)));
      },
    );
  });

  group('the three guider questions', () {
    // Which phases answer yes, connected; disconnected answers no to all.
    const correcting = {GuiderRuntimeState.guiding, GuiderRuntimeState.settling, GuiderRuntimeState.dithering};
    const notBusy = {GuiderRuntimeState.stopped, GuiderRuntimeState.unknown};
    const stopEnds = {
      GuiderRuntimeState.calibrating,
      GuiderRuntimeState.guiding,
      GuiderRuntimeState.settling,
      GuiderRuntimeState.dithering,
      GuiderRuntimeState.paused,
    };
    GuiderStatus at(GuiderConnectionState c, GuiderRuntimeState r) =>
        GuiderStatus(name: 'Guider', connectionState: c, runtimeState: r);

    for (final r in GuiderRuntimeState.values) {
      test('connected, ${r.name}', () {
        final g = at(GuiderConnectionState.connected, r);
        expect(g.isCorrecting, correcting.contains(r), reason: 'isCorrecting');
        expect(g.isBusy, !notBusy.contains(r), reason: 'isBusy');
        expect(g.stopEndsPhase, stopEnds.contains(r), reason: 'stopEndsPhase');
      });
    }

    test('a guider not connected answers no, whatever phase it last reported', () {
      for (final c in GuiderConnectionState.values.where((c) => c != GuiderConnectionState.connected)) {
        for (final r in GuiderRuntimeState.values) {
          final g = at(c, r);
          expect([g.isCorrecting, g.isBusy, g.stopEndsPhase], [false, false, false], reason: '$c $r');
        }
      }
    });
  });
}
