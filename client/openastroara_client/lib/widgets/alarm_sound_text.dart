import '../l10n/l10n.dart';
import '../state/alarm/alarm_sound_state.dart';

/// Why an alarm is silent on this device, and what to do about it.
String alarmSoundText(AppLocalizations l10n, AlarmSoundProblem problem) =>
    switch (problem) {
      AlarmSoundProblem.noBasePlugins => l10n.alarmSoundNoPlugins('base'),
      AlarmSoundProblem.noGoodPlugins => l10n.alarmSoundNoPlugins('good'),
      AlarmSoundProblem.noOutput ||
      AlarmSoundProblem.noAnswer => l10n.alarmSoundNoOutput,
      AlarmSoundProblem.failed => l10n.alarmSoundFailed,
    };
