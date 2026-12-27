import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/util/polar_align_error_text.dart';

// #2067 the daemon's AlignerCutPowerSentence (PolarAlignService.Aligner.cs),
// the whole message of every aligner_did_not_stop.
const alignerCutPower =
    'Ara could not confirm that the Polar Aligner stopped. Cut the Polar '
    "Aligner's power if it still moves; Ara sends it Stop again before it "
    'moves it next.';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final pt = lookupAppLocalizations(const Locale('pt', 'BR'));

  PolarAlignLive stopped(
    String? by, {
    String? message,
    bool stopUnconfirmed = false,
  }) => PolarAlignLive(
    phase: PolarAlignStates.failed,
    errorReason: polarAlignSlewAbortedExternally,
    errorMessage: message ?? 'the daemon sentence',
    errorStoppedBy: by,
    errorStopUnconfirmed: stopUnconfirmed,
  );

  // #2107 the pad stop's end had only the daemon's English; it reads in pt-BR now.
  test('a pad stop reads in pt-BR', () {
    final words = polarAlignErrorText(pt, stopped('pad_stop'));
    expect(words, pt.polarAlignStoppedFromOutside('pad_stop'));
    expect(words, contains('direcional'));
  });

  test('each named stop has its own sentence in both languages', () {
    const reasons = [
      'user_request',
      'emergency_stop',
      'watchdog',
      'park',
      'findhome',
      'pad_stop',
      'fault_reaction',
      'pose_unverified',
    ];
    for (final l in [en, pt]) {
      final sentences = reasons
          .map((r) => polarAlignErrorText(l, stopped(r)))
          .toSet();
      expect(
        sentences,
        hasLength(reasons.length),
        reason: 'no two stops share a sentence',
      );
      expect(
        sentences,
        isNot(contains(l.polarAlignStoppedFromOutside('something_new'))),
      );
    }
    expect(
      polarAlignErrorText(en, stopped('fault_reaction')),
      isNot(contains('Stop Mount')),
    );
  });

  // #2066 the daemon's sentence for a named stop whose run could not confirm
  // its stop ends in "cut the mount's power", and no mount_did_not_stop
  // follows: the app's own wording keeps that warning.
  test('a named stop the run could not confirm keeps the cut-power warning, in both languages', () {
    for (final l in [en, pt]) {
      final words = polarAlignErrorText(
        l,
        stopped('pad_stop', stopUnconfirmed: true),
      )!;
      expect(words, startsWith(l.polarAlignStoppedFromOutside('pad_stop')));
      expect(words, endsWith(l.polarAlignStopNotConfirmed));
    }
    expect(en.polarAlignStopNotConfirmed, contains("Cut the mount's power"));
    expect(
      polarAlignErrorText(en, stopped('pad_stop')),
      isNot(contains(en.polarAlignStopNotConfirmed)),
      reason: 'a confirmed stop has no warning',
    );
  });

  test('a stop the daemon did not name, or another failure, shows the daemon sentence', () {
    expect(
      polarAlignErrorText(en, stopped(null, message: 'stopped (Stop Mount)')),
      'stopped (Stop Mount)',
    );
    const other = PolarAlignLive(
      phase: PolarAlignStates.failed,
      errorReason: 'seed_solve_failed',
      errorMessage: 'check focus',
      errorStoppedBy: 'pad_stop',
    );
    expect(polarAlignErrorText(en, other), 'check focus');
  });

  // #2067 the guards' reasons had only the daemon's English.
  PolarAlignLive failed(
    String reason, {
    String message = 'the daemon sentence',
    bool stopUnconfirmed = false,
    String? cause,
  }) => PolarAlignLive(
    phase: PolarAlignStates.failed,
    errorReason: reason,
    errorMessage: message,
    errorStopUnconfirmed: stopUnconfirmed,
    errorCause: cause,
  );

  // The tokens of PolarAlignService.Turn.cs (CauseKeptTurning, …).
  test('each cause of a turn that failed reads in the app language, in en and pt-BR', () {
    final cases = <String, (String, String)>{
      'kept_turning': ('kept turning', 'continuou girando'),
      'not_seen_still': ('could not see the mount stand still', 'ficou parada'),
      'connection_lost': ('connection to the mount was lost', 'conexão com a montagem caiu'),
      'motor_no_answer': ('did not answer when Ara started its motor', 'não respondeu quando o Ara ligou o motor'),
      'mount_not_answering': ('did not answer an earlier command', 'não respondeu a um comando anterior'),
      'mount_reconnecting': ('connection to the mount dropped again and again', 'conexão com a montagem caiu várias vezes'),
    };
    for (final MapEntry(key: cause, value: (inEn, inPt)) in cases.entries) {
      for (final (l, words) in [(en, inEn), (pt, inPt)]) {
        final said = polarAlignErrorText(l, failed('slew_failed', cause: cause))!;
        expect(said, contains(words), reason: '$cause in ${l.localeName}');
        expect(
          polarAlignErrorText(l, failed('slew_failed', cause: cause, stopUnconfirmed: true)),
          '$said ${l.polarAlignStopNotConfirmed}',
          reason: 'the cut-power warning stays',
        );
      }
    }
  });

  test('a cause the app does not know shows the daemon sentence', () {
    expect(polarAlignErrorText(pt, failed('slew_failed', cause: 'brand_new')), 'the daemon sentence');
  });

  test('each guard reason reads in the app language, in en and pt-BR', () {
    final cases = <String, String Function(AppLocalizations)>{
      'tracking_off': (l) => l.polarAlignErrorTrackingOff,
      'mount_parked': (l) => l.refusalPolarAlignMountParked,
      'guide_camera_lost': (l) => l.polarAlignErrorCameraLost,
      'mount_moved': (l) => l.polarAlignErrorMountMoved,
      'mount_did_not_stop': (l) => l.polarAlignStopNotConfirmed,
      'aligner_did_not_stop': (l) => l.polarAlignerStopNotConfirmed,
    };
    for (final MapEntry(key: reason, value: sentence) in cases.entries) {
      for (final l in [en, pt]) {
        expect(
          polarAlignErrorText(
            l,
            failed(
              reason,
              message: reason == 'aligner_did_not_stop'
                  ? alignerCutPower
                  : 'the daemon sentence',
            ),
          ),
          sentence(l),
          reason: '$reason in ${l.localeName}',
        );
      }
      expect(sentence(pt), isNot(sentence(en)), reason: '$reason pt-BR');
    }
  });

  test('a mount that did not go Home after Done reads in the app language, in en and pt-BR', () {
    final live = failed('home_failed', message: 'FindHome was refused by the driver');
    expect(
      polarAlignErrorText(en, live),
      'The mount did not go Home. Check the mount, send it Home, then start again.',
    );
    expect(
      polarAlignErrorText(pt, live),
      'A montagem não foi para Home. Verifique a montagem, envie-a para Home e comece de novo.',
    );
  });

  test('a mount that did not turn as told, or stood still on its way Home, has a sentence of its own in en and pt-BR', () {
    const starts = {
      'home_stalled': ('The mount stood still on its way Home', 'A montagem ficou parada a caminho de Home'),
      'turn_wrong_way': ('The mount turned the other way', 'A montagem girou para o lado contrário'),
      'turn_not_as_told': ('The mount did not turn as far as Ara told it', 'A montagem não girou tanto quanto o Ara pediu'),
      'turn_off_axis': ("The scope did not turn on the mount's RA axis alone", 'O telescópio não girou só no eixo RA'),
    };
    for (final MapEntry(key: reason, value: (inEnglish, inPortuguese)) in starts.entries) {
      expect(polarAlignErrorText(en, failed(reason)), allOf(startsWith(inEnglish), contains('start again')), reason: reason);
      expect(polarAlignErrorText(pt, failed(reason)), allOf(startsWith(inPortuguese), endsWith('.')), reason: '$reason pt-BR');
    }
  });

  test('a run from Home with no room for another turn sends the mount Home, in en and pt-BR', () {
    PolarAlignLive end({String? cause}) => failed('not_safe_here', cause: cause);
    expect(
      polarAlignErrorText(en, end(cause: 'no_turn_left_from_home')),
      allOf(startsWith('A turn ran too far'), contains('counterweight above level'), contains('back to its Home position')),
    );
    expect(
      polarAlignErrorText(pt, end(cause: 'no_turn_left_from_home')),
      allOf(startsWith('Um giro foi longe demais'), contains('contrapeso acima do nível'), contains('de volta à posição Home')),
    );
    expect(polarAlignErrorText(pt, end()), 'the daemon sentence', reason: 'from here only the daemon knows which limit it was');
  });

  test('a guard reason keeps the cut-power warnings the daemon sent, in both languages', () {
    for (final l in [en, pt]) {
      expect(
        polarAlignErrorText(l, failed('tracking_off', stopUnconfirmed: true)),
        '${l.polarAlignErrorTrackingOff} ${l.polarAlignStopNotConfirmed}',
      );
      expect(
        polarAlignErrorText(
          l,
          failed(
            'mount_parked',
            message: 'the mount is parked. $alignerCutPower',
          ),
        ),
        '${l.refusalPolarAlignMountParked} ${l.polarAlignerStopNotConfirmed}',
      );
      expect(
        polarAlignErrorText(
          l,
          failed('mount_did_not_stop', stopUnconfirmed: true),
        ),
        l.polarAlignStopNotConfirmed,
        reason: 'the warning is not said twice',
      );
    }
  });

  test('an aligner_did_not_stop says the Polar Aligner warning once, in both languages', () {
    for (final l in [en, pt]) {
      final words = polarAlignErrorText(
        l,
        failed('aligner_did_not_stop', message: alignerCutPower),
      )!;
      expect(words, l.polarAlignerStopNotConfirmed);
      expect(
        l.polarAlignerStopNotConfirmed.allMatches(words),
        hasLength(1),
        reason: 'the warning is not said twice in ${l.localeName}',
      );
    }
  });

  test('a reason the app cannot word still shows the daemon sentence', () {
    for (final reason in ['slew_failed', 'axis_fit_failed', 'solver_configuration', 'brand_new']) {
      expect(polarAlignErrorText(pt, failed(reason)), 'the daemon sentence');
    }
  });
}
