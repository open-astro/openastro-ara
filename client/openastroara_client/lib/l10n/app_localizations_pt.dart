// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppLocalizationsPt extends AppLocalizations {
  AppLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String pillsMore(int count) {
    return '+$count more';
  }

  @override
  String get pillsShowFewer => 'Show fewer';

  @override
  String pillsMoreShort(int count) {
    return '+$count';
  }

  @override
  String pillsMoreSemantics(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count more messages',
      one: '1 more message',
    );
    return '$_temp0';
  }

  @override
  String get pillsDismiss => 'Dismiss';

  @override
  String get safetyAlertSemantics => 'Safety alert';

  @override
  String get safetyAlertTitle => 'SAFETY ALERT';

  @override
  String get safetyUnsafe => 'Conditions are UNSAFE.';

  @override
  String get safetyRinging => 'Alarm ringing';

  @override
  String get safetySilenceBefore => 'Silence it before it sounds';

  @override
  String get safetySilence => 'Silence alarm';

  @override
  String get deviceCamera => 'Camera (Main)';

  @override
  String get deviceMount => 'Mount';

  @override
  String get deviceFocuser => 'Focuser';

  @override
  String get deviceGuider => 'Guider';

  @override
  String get deviceConnecting => 'Connecting…';

  @override
  String get deviceReading => 'Reading…';

  @override
  String get deviceNotConnected => 'Not connected';

  @override
  String get deviceCurrentTemperature => 'Sensor temperature';

  @override
  String get deviceCooler => 'Cooler';

  @override
  String get deviceNoCooler => 'No cooler';

  @override
  String get deviceTarget => 'Target temperature';

  @override
  String get deviceCouldntSaveTarget => 'Couldn\'t save the target';

  @override
  String get deviceDewHeater => 'Dew heater';

  @override
  String get deviceCouldntChangeCooler => 'Couldn\'t change the cooler';

  @override
  String get deviceSdk => 'SDK';

  @override
  String get deviceDriver => 'Driver';

  @override
  String get deviceFirmware => 'Firmware';

  @override
  String get deviceSerialNumber => 'Serial number';

  @override
  String get deviceLess => 'Less';

  @override
  String get deviceMore => 'More';

  @override
  String get deviceOn => 'On';

  @override
  String get deviceOff => 'Off';

  @override
  String get deviceVersions => 'Versions';

  @override
  String get deviceTracking => 'Tracking';

  @override
  String get devicePark => 'Park';

  @override
  String get deviceParking => 'Parking…';

  @override
  String get deviceUnparking => 'Unparking…';

  @override
  String get deviceParkUnfinished => 'The mount didn\'t finish parking';

  @override
  String get deviceUnparkUnfinished => 'The mount didn\'t finish unparking';

  @override
  String get deviceParked => 'Parked';

  @override
  String get deviceUnparked => 'Unparked';

  @override
  String get devicePlanRunningParkAnyway =>
      'A plan is running. Park the mount anyway?';

  @override
  String get deviceCancel => 'Cancel';

  @override
  String get deviceParkAnyway => 'Park anyway';

  @override
  String get deviceMeridianFlip => 'Meridian flip';

  @override
  String get deviceStopBeforeMeridian => 'Stop before meridian';

  @override
  String get deviceStopBeforeMeridianHint =>
      'Ara stops tracking this long before the meridian so it can flip before the mount stops on its own.';

  @override
  String get deviceCouldntSaveStopBeforeMeridian =>
      'Couldn\'t save Stop before meridian';

  @override
  String deviceMinutesShort(int minutes) {
    return '$minutes min';
  }

  @override
  String get deviceClearanceLimit => 'Clearance limit';

  @override
  String deviceClearanceLimitAt(String limit) {
    return 'Stops at $limit°';
  }

  @override
  String get deviceClearanceLimitHint => 'Set in All settings › When to stop.';

  @override
  String get deviceAuto => 'Auto';

  @override
  String get deviceCouldntSaveMeridianFlip =>
      'Couldn\'t save the meridian flip';

  @override
  String get deviceCouldntMoveMount => 'Couldn\'t move the mount';

  @override
  String get deviceGain => 'Gain';

  @override
  String get deviceBusy => 'Still busy';

  @override
  String get deviceBusyDetail =>
      'The last command hasn\'t finished. Try again in a moment.';

  @override
  String get deviceCouldntMoveFocuser => 'Couldn\'t move the focuser';

  @override
  String get deviceFilter => 'Filter';

  @override
  String deviceSlot(int position) {
    return 'Slot $position';
  }

  @override
  String deviceSlotFilter(int position, String filter) {
    return '$position · $filter';
  }

  @override
  String get deviceNoFilters => 'This wheel reports no filters.';

  @override
  String get wheelPanelHomeOnConnect => 'Park on slot 0 on first connect';

  @override
  String get wheelPanelUseOffsets =>
      'Move the focuser by each filter\'s offset';

  @override
  String get wheelPanelManualFilters => 'Filters (manual filter wheel)';

  @override
  String get wheelPanelSlotLabels => 'Slot labels (for sequences)';

  @override
  String get wheelPanelEmptyUnused => 'Empty = unused';

  @override
  String get wheelPanelChanging => 'Changing…';

  @override
  String wheelPanelCurrentSlot(String filter, int position) {
    return '$filter (slot $position)';
  }

  @override
  String get wheelPanelCurrentFilter => 'Current filter';

  @override
  String get wheelPanelNoSlots => 'This filter wheel reports no slots.';

  @override
  String wheelPanelFocusOffset(int steps) {
    return 'focus offset $steps';
  }

  @override
  String get deviceCouldntChangeFilter => 'Couldn\'t change the filter';

  @override
  String deviceSwitchPorts(String device, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ports',
      one: '1 port',
    );
    return '$device · $_temp0';
  }

  @override
  String get deviceSensors => 'Sensors';

  @override
  String get deviceNothingToSwitch => 'Nothing to switch';

  @override
  String get deviceModeManual => 'Manual';

  @override
  String get deviceModeSwitch => 'Switch';

  @override
  String get deviceSetAutomatically => 'Set automatically';

  @override
  String deviceSwitchPortOnDevice(String port, String device) {
    return '$port ($device)';
  }

  @override
  String deviceCouldntSetPort(String port) {
    return 'Couldn\'t set $port';
  }

  @override
  String deviceSettingPort(String port) {
    return 'Setting $port…';
  }

  @override
  String get devicePlanRunningChangeFilter =>
      'A plan is running. Change the filter anyway?';

  @override
  String get deviceChangeAnyway => 'Change anyway';

  @override
  String deviceSwapIn(String filter) {
    return 'Swap in $filter, then confirm.';
  }

  @override
  String deviceFilterIsIn(String filter) {
    return '$filter is in';
  }

  @override
  String get deviceCancelSwap => 'Cancel swap';

  @override
  String get deviceCover => 'Cover';

  @override
  String get deviceOpen => 'Open';

  @override
  String get deviceClosed => 'Closed';

  @override
  String get deviceLight => 'Light';

  @override
  String get deviceBrightness => 'Brightness';

  @override
  String get deviceWarmingUp => 'Warming up…';

  @override
  String get deviceCoverMoving => 'Cover moving…';

  @override
  String get flatPanelCapture => 'Flat capture';

  @override
  String get flatPanelBrightnessTarget => 'Auto-brightness target';

  @override
  String flatPanelOfCameraRange(String percent) {
    return '$percent% of the camera\'s range';
  }

  @override
  String get flatPanelTolerance => 'Target tolerance (%)';

  @override
  String get flatPanelFramesPerFilter => 'Frames per filter';

  @override
  String get flatPanelCoverOpen => 'Cover open';

  @override
  String get flatPanelCoverClosed => 'Cover closed';

  @override
  String get flatPanelCoverStopped => 'Cover stopped part way';

  @override
  String get flatPanelOpen => 'Open';

  @override
  String get flatPanelLightOnAfterCover =>
      'Waiting for the cover, then turning the light on…';

  @override
  String get flatPanelLightOffAfterCover =>
      'Waiting for the cover, then turning the light off…';

  @override
  String get flatPanelLightWarming => 'Light warming up…';

  @override
  String get flatPanelTurningOn => 'Turning the light on…';

  @override
  String get flatPanelTurningOff => 'Turning the light off…';

  @override
  String flatPanelLightOn(int level) {
    return 'Light on · brightness $level';
  }

  @override
  String get flatPanelLightOff => 'Light off';

  @override
  String get flatPanelReadingRange => 'Reading the panel\'s brightness range…';

  @override
  String get deviceLightWarmingUp => 'Light warming up…';

  @override
  String get devicePlanRunningChangeFlatPanel =>
      'A plan is running. Change the flat panel anyway?';

  @override
  String get deviceCouldntChangeFlatPanel => 'Couldn\'t change the flat panel';

  @override
  String get shellSafetyMonitor => 'Safety monitor';

  @override
  String get deviceShutter => 'Shutter';

  @override
  String get deviceShutterMoving => 'Shutter moving…';

  @override
  String get deviceAzimuth => 'Azimuth';

  @override
  String get deviceAtHome => 'At home';

  @override
  String get deviceHome => 'Home';

  @override
  String get deviceStop => 'Stop';

  @override
  String get deviceStopDome => 'Stop the dome';

  @override
  String get devicePlanRunningChangeDome =>
      'A plan is running. Change the dome anyway?';

  @override
  String get deviceCouldntMoveDome => 'Couldn\'t move the dome';

  @override
  String get deviceCouldntStopDome => 'Couldn\'t stop the dome';

  @override
  String get deviceFollowsMount => 'Follows the mount';

  @override
  String get deviceFollowingMount => 'Following the mount…';

  @override
  String get deviceStoppedFollowingMount =>
      'The dome no longer follows the mount';

  @override
  String get deviceCouldntFollowMount =>
      'Couldn\'t change whether the dome follows the mount';

  @override
  String get domePanelFollowingHeader => 'Following the mount';

  @override
  String get domePanelReadingSettings => 'Reading…';

  @override
  String get domePanelCouldntSave => 'Couldn\'t save the dome';

  @override
  String get domePanelFollowNote =>
      'With this on, Ara turns the dome so its slit stays in front of the telescope: after a mount slew, after a meridian flip, and while tracking whenever the slit falls behind by more than the tolerance. Turning the dome by hand, parking it, sending it home, stopping it or disconnecting it turns this off, and so do an emergency stop, an unsafe-weather reaction and a geometry that puts the telescope outside the dome. The dome must be able to turn to an azimuth.';

  @override
  String get domePanelFollowMount => 'Follow the mount';

  @override
  String get domePanelFollowNeedsAzimuth =>
      'Connect a dome that can turn to an azimuth first';

  @override
  String get domePanelGeometryHeader => 'Geometry';

  @override
  String get domePanelMountType => 'Mount type';

  @override
  String get domePanelMountGermanEquatorial => 'German equatorial';

  @override
  String get domePanelMountForkOnWedge => 'Fork or alt-az (on a wedge)';

  @override
  String get domePanelDomeRadius => 'Dome radius (mm)';

  @override
  String get domePanelScopeNorth => 'Scope north of dome center (mm)';

  @override
  String get domePanelScopeEast => 'Scope east of dome center (mm)';

  @override
  String get domePanelScopeAbove => 'Scope above dome center (mm)';

  @override
  String get domePanelMountAxisLength => 'Mount axis length (mm)';

  @override
  String get domePanelMountLateralOffset => 'Mount lateral offset (mm)';

  @override
  String get domePanelDecAxisOffset => 'Dec axis horizontal offset (mm)';

  @override
  String get domePanelAzimuthTolerance => 'Azimuth tolerance (°)';

  @override
  String get domePanelTurnDuringSlews => 'Turn during mount slews';

  @override
  String get domePanelTurnDuringSlewsHint =>
      'Off: the dome turns when the mount has finished slewing';

  @override
  String get domePanelSlewing => 'Slewing…';

  @override
  String get guiderPanelAutoConnectHint =>
      'On by default. Ara connects to the guider when it starts.';

  @override
  String get domePanelAutoConnectHint =>
      'On by default, for a dome that was connected before. Connecting sends no shutter command. If \"Follow the mount\" is on, Ara can then turn the dome.';

  @override
  String get domePanelOpenShutter => 'Open shutter';

  @override
  String get domePanelCloseShutter => 'Close shutter';

  @override
  String get domePanelSetParkHere => 'Set park here';

  @override
  String get domePanelFindHome => 'Find home';

  @override
  String get domePanelAzimuthField => 'Azimuth (°)';

  @override
  String get domePanelAzimuthRange => '0 to <360';

  @override
  String get domePanelSlew => 'Slew';

  @override
  String get domePanelEnterAzimuth =>
      'Enter an azimuth from 0 up to (not including) 360.';

  @override
  String get deviceDomeReadFailed => 'Dome read failed — check the device.';

  @override
  String get deviceSafe => 'Safe';

  @override
  String get deviceUnsafe => 'Unsafe';

  @override
  String deviceSafetySince(String time, String duration) {
    return 'since $time · $duration';
  }

  @override
  String deviceSafetyLastChange(String time) {
    return 'Last change: $time';
  }

  @override
  String deviceUnsafeSince(String time) {
    return 'Unsafe since $time';
  }

  @override
  String deviceResumesAfterSafe(int minutes) {
    return 'Resumes $minutes min after Safe';
  }

  @override
  String get deviceOpenDomeAfterSafe =>
      'When it is safe again, open the dome and press Resume';

  @override
  String get deviceStaysPaused => 'Stays paused until you resume';

  @override
  String get deviceOpening => 'Opening…';

  @override
  String get deviceClosing => 'Closing…';

  @override
  String get deviceTurn => 'Turn';

  @override
  String deviceTurnTo(String angle) {
    return 'Turn to $angle';
  }

  @override
  String get deviceShutterFault => 'Shutter fault: open or close again.';

  @override
  String get deviceFindingHome => 'Finding home…';

  @override
  String deviceTurningTo(String angle) {
    return 'Turning to $angle…';
  }

  @override
  String deviceReasonSentence(String reason) {
    return '$reason.';
  }

  @override
  String get deviceWhy => 'Why';

  @override
  String get deviceWhatAraDoes => 'What Ara does';

  @override
  String deviceMonitorNoReason(String name) {
    return '$name says unsafe. It doesn\'t say why: check the device.';
  }

  @override
  String deviceWindOverLimit(String value, int limit) {
    return 'Wind $value km/h, over the $limit km/h limit';
  }

  @override
  String deviceHumidityOverLimit(String value, int limit) {
    return 'Humidity $value %, over the $limit % limit';
  }

  @override
  String deviceDewUnderMargin(String value, String limit) {
    return 'Dew point $value °C below the air, under the $limit °C margin';
  }

  @override
  String deviceMonitorReadsSafe(String name) {
    return '$name reads Safe';
  }

  @override
  String get deviceOnUnsafePause =>
      'On unsafe, Ara pauses the plan, parks and closes the dome.';

  @override
  String get deviceOnUnsafePark => 'On unsafe, Ara parks; the plan carries on.';

  @override
  String get deviceOnUnsafeAbort => 'On unsafe, Ara stops the plan and parks.';

  @override
  String get deviceOnUnsafeIgnore =>
      'On unsafe, Ara does nothing; imaging carries on.';

  @override
  String get deviceFlatPanelUnconfirmed =>
      'The flat panel didn\'t make that change';

  @override
  String get deviceFlatPanelUnconfirmedDetail =>
      'Check the cover isn\'t jammed and the panel isn\'t busy.';

  @override
  String get deviceSensorReadFailed => 'Sensor read failed — check the device.';

  @override
  String get safetyPanelBehavior => 'Behavior';

  @override
  String get safetyPanelOnUnsafe => 'On unsafe';

  @override
  String get safetyPanelAutoResume => 'Auto-resume when safe';

  @override
  String get safetyPanelResumeDelay => 'Resume delay (min)';

  @override
  String get safetyPanelPauseAndPark => 'Pause + park + close dome';

  @override
  String get safetyPanelParkOnly => 'Park only';

  @override
  String get safetyPanelAbortAndPark => 'Abort sequence + park';

  @override
  String get safetyPanelIgnore => 'Ignore (not recommended)';

  @override
  String get deviceCloudCover => 'Cloud cover';

  @override
  String get weatherPanelThresholds => 'Thresholds';

  @override
  String get weatherPanelTriggers => 'Weather triggers safety';

  @override
  String get weatherPanelWindMax => 'Wind speed max (km/h)';

  @override
  String get weatherPanelHumidityMax => 'Humidity max (%)';

  @override
  String get weatherPanelDewMargin => 'Dew-point margin (°C)';

  @override
  String get weatherPanelPressure => 'Pressure';

  @override
  String get weatherPanelWindSpeed => 'Wind speed';

  @override
  String get weatherPanelWindGust => 'Wind gust';

  @override
  String get weatherPanelWindDirection => 'Wind direction';

  @override
  String get weatherPanelRainRate => 'Rain rate';

  @override
  String get weatherPanelSkyQuality => 'Sky quality (SQM)';

  @override
  String get weatherPanelSqmTemperature => 'SQM sensor temp';

  @override
  String get weatherPanelNelm => 'Limiting magnitude (NELM)';

  @override
  String get weatherPanelLuminance => 'Sky luminance';

  @override
  String get weatherPanelNsu => 'Night sky units (NSU)';

  @override
  String get weatherPanelSunAltitude => 'Sun altitude';

  @override
  String get weatherPanelMoonAltitude => 'Moon altitude';

  @override
  String weatherPanelMoonLit(int percent, String phase) {
    return '$percent% lit — $phase';
  }

  @override
  String get weatherPanelNoSensors =>
      'This weather station reports no sensors — showing computed sky data only.';

  @override
  String get deviceSkyQuality => 'Sky quality';

  @override
  String get deviceDewPoint => 'Dew point';

  @override
  String get deviceHumidity => 'Humidity';

  @override
  String get deviceRain => 'Rain';

  @override
  String get deviceWind => 'Wind';

  @override
  String deviceGusts(String speed) {
    return 'gusts $speed';
  }

  @override
  String deviceCompass(String point) {
    String _temp0 = intl.Intl.selectLogic(point, {
      'n': 'N',
      'ne': 'NE',
      'e': 'E',
      'se': 'SE',
      's': 'S',
      'sw': 'SW',
      'w': 'W',
      'other': 'NW',
    });
    return '$_temp0';
  }

  @override
  String deviceLimit(String value) {
    return 'limit $value';
  }

  @override
  String deviceMargin(String value) {
    return 'margin $value';
  }

  @override
  String get devicePastLimit => 'past the safety limit';

  @override
  String deviceUpdatedAgo(String age) {
    return 'Updated $age ago';
  }

  @override
  String deviceLastReadingAgo(String age) {
    return 'Last reading $age ago';
  }

  @override
  String get deviceMoon => 'Moon';

  @override
  String deviceMoonPhase(String phase) {
    String _temp0 = intl.Intl.selectLogic(phase, {
      'newMoon': 'New moon',
      'waxingCrescent': 'Waxing crescent',
      'firstQuarter': 'First quarter',
      'waxingGibbous': 'Waxing gibbous',
      'fullMoon': 'Full moon',
      'waningGibbous': 'Waning gibbous',
      'lastQuarter': 'Last quarter',
      'other': 'Waning crescent',
    });
    return '$_temp0';
  }

  @override
  String get deviceSafetyLimitsNotLoaded =>
      'Safety limits not loaded: nothing is marked.';

  @override
  String get deviceCouldntSaveThat => 'Couldn\'t save that';

  @override
  String get deviceAutofocusDuringPlans => 'Autofocus during plans';

  @override
  String get deviceAutofocusOnHint =>
      'Ara refocuses on its own while a plan runs.';

  @override
  String get deviceAutofocusOffHint =>
      'Plans never refocus by themselves. The Autofocus button still works.';

  @override
  String get deviceKeepFocusSharp => 'Keep focus sharp';

  @override
  String get deviceKeepSharpRelaxed => 'Relaxed';

  @override
  String get deviceKeepSharpNormal => 'Normal';

  @override
  String get deviceKeepSharpTight => 'Tight';

  @override
  String get deviceKeepSharpCustom => 'Custom';

  @override
  String deviceKeepSharpHint(String temp, String hfr, String hours) {
    return 'Refocus when the temperature changes by $temp, when stars grow $hfr %, or every $hours h.';
  }

  @override
  String get deviceKeepSharpCustomHint =>
      'Set in All settings › Autofocus. Pick a preset to replace those values.';

  @override
  String get settingsAdvancedToggle => 'Advanced';

  @override
  String autofocusStepSizeDerived(int steps, String source) {
    return 'Derived: $steps steps, $source';
  }

  @override
  String get autofocusStepSourceManual => 'set by you';

  @override
  String get autofocusStepSourceMeasured =>
      'from the V width of the last sweep';

  @override
  String get autofocusStepSourceCfz => 'from half the critical focus zone';

  @override
  String get autofocusStepSourceDefault => 'the stored first-sweep step';

  @override
  String autofocusTriggerSetBy(String preset) {
    return 'Keep focus sharp: $preset';
  }

  @override
  String get deviceAfFilter => 'AF filter';

  @override
  String get deviceAfFilterHint =>
      'Ara measures focus offsets against this filter. Autofocus does not switch to it.';

  @override
  String get devicePosition => 'Position';

  @override
  String get deviceTemperature => 'Temperature';

  @override
  String get deviceMoving => 'Moving…';

  @override
  String get deviceExposing => 'Exposing';

  @override
  String get deviceDownloading => 'Downloading';

  @override
  String get deviceAutofocus => 'Autofocus';

  @override
  String get deviceCancelAutofocus => 'Cancel autofocus';

  @override
  String get deviceIn => 'In';

  @override
  String get deviceOut => 'Out';

  @override
  String get deviceCoarse => 'Coarse';

  @override
  String get deviceFine => 'Fine';

  @override
  String get deviceCoarseFocus => 'Coarse focus';

  @override
  String get deviceFineFocus => 'Fine focus';

  @override
  String get deviceRotate => 'Rotate';

  @override
  String deviceRotateTo(String angle) {
    return 'Rotate to $angle';
  }

  @override
  String get deviceSync => 'Sync';

  @override
  String deviceSyncTo(String angle) {
    return 'Sync to $angle';
  }

  @override
  String get deviceCouldntSyncRotator => 'Couldn\'t sync the rotator';

  @override
  String get devicePlanRunningSync => 'A plan is running. Sync anyway?';

  @override
  String get deviceSyncAnyway => 'Sync anyway';

  @override
  String get deviceSkyAngle => 'Sky angle';

  @override
  String get rotatorPanelFramingNote =>
      'Rotator angle is set by the center-and-rotate step whenever a target carries a position angle; there is no separate toggle.';

  @override
  String get rotatorPanelAngleField => 'Angle (°)';

  @override
  String get rotatorPanelSkyAngleBox => 'Move to sky angle (off = mechanical)';

  @override
  String get rotatorPanelEnterAngle => 'Enter an angle in 0–360.';

  @override
  String get deviceMechanicalAngle => 'Mechanical angle';

  @override
  String get deviceCouldntMoveRotator => 'Couldn\'t move the rotator';

  @override
  String get deviceStopRotator => 'Stop the rotator';

  @override
  String get deviceStopFocuser => 'Stop the focuser';

  @override
  String get deviceStopCover => 'Stop the cover';

  @override
  String get deviceCoverStopped => 'Stopped part way';

  @override
  String get devicePlanRunningRotate => 'A plan is running. Rotate anyway?';

  @override
  String get deviceRotateAnyway => 'Rotate anyway';

  @override
  String get deviceKnobHint => 'Increase moves out, decrease moves in';

  @override
  String get deviceState => 'State';

  @override
  String get deviceRms => 'RMS';

  @override
  String get deviceDither => 'Dither';

  @override
  String get deviceDitherBy => 'Dither by';

  @override
  String devicePowerPercent(int percent) {
    return '$percent % power';
  }

  @override
  String deviceLetGoToMoveTo(String position) {
    return 'Let go to move to $position';
  }

  @override
  String deviceMovingTo(String position) {
    return 'Moving to $position…';
  }

  @override
  String deviceDitherEveryFrames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count frames',
      one: 'Every frame',
    );
    return '$_temp0';
  }

  @override
  String previewFree(String size) {
    return '$size GB free';
  }

  @override
  String get previewUnplugged => 'Unplugged';

  @override
  String get previewStorage => 'Storage';

  @override
  String get previewCpu => 'CPU';

  @override
  String get previewMemory => 'Memory';

  @override
  String get previewUp => 'Up';

  @override
  String get previewHfr => 'HFR';

  @override
  String get previewStars => 'Stars';

  @override
  String get previewStopGuideFrames => 'Stop the guide camera\'s frames first.';

  @override
  String get previewGuideEmpty =>
      'Tap the shutter for the guide camera\'s frames';

  @override
  String get previewCamera => 'Camera';

  @override
  String get previewExposure => 'Exposure';

  @override
  String get previewClipped => 'Clipped';

  @override
  String get previewOffsetBinning => 'Offset and binning';

  @override
  String get previewOffset => 'Offset';

  @override
  String get previewBinning => 'Binning';

  @override
  String get previewLoop => 'Loop';

  @override
  String get previewSingle => 'Single';

  @override
  String get previewDone => 'Done';

  @override
  String get previewStop => 'Stop';

  @override
  String get previewTakeFrame => 'Take a frame';

  @override
  String previewStartsAt(String time) {
    return 'Starts at $time';
  }

  @override
  String get previewStopping => 'Stopping…';

  @override
  String get previewTakingFrame => 'Taking a frame';

  @override
  String get previewStarting => 'Starting…';

  @override
  String previewSecondsLeft(int seconds) {
    return '$seconds s left';
  }

  @override
  String get previewDownloading => 'Downloading…';

  @override
  String get previewFrameReady => 'Frame ready';

  @override
  String get previewCaptureFailed => 'Capture failed';

  @override
  String get previewLooping => 'Looping';

  @override
  String get previewPlanPaused => 'Plan paused';

  @override
  String get previewPlanGuiderCalibrating =>
      'Start guiding · Guider calibrating';

  @override
  String previewPlanGuiderCalibratingLeg(String leg) {
    return 'Start guiding · Guider calibrating · $leg';
  }

  @override
  String get previewPlan => 'Plan';

  @override
  String get previewPlanSkipped => 'Skipped: conditions not met';

  @override
  String previewWaitingForFlip(String countdown) {
    return 'Waiting for the meridian flip · $countdown';
  }

  @override
  String get previewParking => 'Parking';

  @override
  String get previewUnparking => 'Unparking';

  @override
  String get previewCooling => 'Cooling';

  @override
  String get previewWarming => 'Warming';

  @override
  String previewStatusSpoken(String label, String detail) {
    return '$label, $detail';
  }

  @override
  String get focusAuto => 'Auto';

  @override
  String get focusManual => 'Manual';

  @override
  String get focusAutofocus => 'Autofocus';

  @override
  String get focusCancelAutofocus => 'Cancel autofocus';

  @override
  String get focusNoFocuser => 'No focuser connected';

  @override
  String get polarLoop => 'Loop';

  @override
  String get polarSingle => 'Single';

  @override
  String get polarStart => 'Start Polar Alignment';

  @override
  String get polarTapShutter => 'Tap the shutter to start Polar align';

  @override
  String get polarStop => 'Stop';

  @override
  String get polarActionStart => 'start polar alignment';

  @override
  String get polarActionSave => 'save the polar-align settings';

  @override
  String get polarActionCapture => 'take a frame';

  @override
  String get polarActionComplete => 'complete polar alignment';

  @override
  String get polarPhaseAdjusting => 'Adjusting';

  @override
  String get polarPhasePaused => 'Paused';

  @override
  String get polarPhaseFailed => 'Polar alignment failed';

  @override
  String get polarPhaseHoming => 'Going Home…';

  @override
  String polarPhaseChecking(int point, int total) {
    return 'Checking the alignment — $point of $total';
  }

  @override
  String get polarVerdictExcellent => 'Excellent';

  @override
  String get polarVerdictVeryGood => 'Very good';

  @override
  String get polarVerdictGood => 'Good';

  @override
  String get polarVerdictRough => 'Rough';

  @override
  String get polarVerdictFarOff => 'Far off';

  @override
  String get polarAltitude => 'Altitude';

  @override
  String get polarAzimuth => 'Azimuth';

  @override
  String get polarOffsetArcseconds => 'arcseconds from the pole';

  @override
  String get polarOffsetArcminutes => 'arcminutes from the pole';

  @override
  String get polarOffsetDegrees => 'degrees from the pole';

  @override
  String get polarRatingGoodMeaning =>
      'Fine with guiding; keep unguided exposures short.';

  @override
  String get polarRatingRoughMeaning =>
      'Keep adjusting — stars will drift in longer exposures.';

  @override
  String get polarRatingFarOffMeaning =>
      'Keep turning the knobs toward the arrows.';

  @override
  String get polarMoonNone => '0 × the Moon\'s width';

  @override
  String polarMoonTimes(String times) {
    return '$times× the Moon\'s width';
  }

  @override
  String polarMoonPart(int part) {
    return '1/$part of the Moon\'s width';
  }

  @override
  String get polarExposureRange =>
      'Exposure must be more than 0 and at most 60 seconds.';

  @override
  String get polarConnectFirst => 'Connect to your rig first.';

  @override
  String get polarNoSolveRetrying =>
      'No solve — check sky and focus. Retrying…';

  @override
  String polarNoSolveCount(int count) {
    return 'No solve ($count) — check sky and focus.';
  }

  @override
  String polarReticle(String size) {
    return 'Reticle $size′ · rings 30″';
  }

  @override
  String polarRing(String size) {
    return 'Ring $size';
  }

  @override
  String get polarAlignmentHeader => 'Alignment';

  @override
  String get polarTotalError => 'Total error';

  @override
  String get polarQualityHeader => 'Alignment quality';

  @override
  String get polarWaitingSolve => 'waiting for a solve';

  @override
  String get polarStarDrift => 'Star drift in a 5-min exposure';

  @override
  String polarDriftUpTo(String drift) {
    return 'up to $drift';
  }

  @override
  String get polarMoonCompare => 'Compared with the Moon';

  @override
  String get polarUnitsNote =>
      '1° = 60′ (arcminutes)  ·  1′ = 60″ (arcseconds)  ·  the Moon is about 30′ across';

  @override
  String get polarTapEnlarge => 'Tap to enlarge';

  @override
  String polarFrameExposing(String elapsed, String total) {
    return 'Exposing $elapsed / $total s…';
  }

  @override
  String polarFrameSolving(String elapsed) {
    return 'Downloading and solving… $elapsed s';
  }

  @override
  String polarFrameTimes(String exposure, String capture, String solve) {
    return '$exposure · capture $capture · solve $solve';
  }

  @override
  String polarLastFrame(String exposure, String capture, String solve) {
    return 'Last frame: $exposure exposure · capture $capture · solve $solve';
  }

  @override
  String polarFramePointing(String ra, String dec) {
    return 'RA $ra  Dec $dec';
  }

  @override
  String get polarFrameNotSolved => 'did not solve';

  @override
  String get polarDidNotSolve => 'Did not solve';

  @override
  String polarSolvedAt(String pointing) {
    return 'Solved: $pointing';
  }

  @override
  String polarBoltWorse(String axis) {
    return '$axis got worse. Turn that bolt back past where you started.';
  }

  @override
  String polarNoSolve(int count) {
    return 'No solve ($count in a row). Check the sky.';
  }

  @override
  String get polarExposure => 'Exposure';

  @override
  String get polarTakeFrame => 'Take frame';

  @override
  String get polarDone => 'Done';

  @override
  String get searchHint => 'Objects, settings, modes, images';

  @override
  String get searchGroupSky => 'Sky';

  @override
  String get searchGroupSettings => 'Settings';

  @override
  String get searchGroupModes => 'Modes';

  @override
  String get searchGroupImages => 'Images';

  @override
  String get searchImageLibrary => 'Image Library';

  @override
  String searchNoMatch(String query) {
    return 'Nothing in Simple Mode matches \"$query\".';
  }

  @override
  String searchMatches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count matches',
      one: '1 match',
    );
    return '$_temp0';
  }

  @override
  String get searchSectionRig => 'Rig';

  @override
  String get searchSectionDevices => 'Devices';

  @override
  String get searchSectionCamera => 'Camera (Main)';

  @override
  String get searchSectionMount => 'Mount';

  @override
  String get searchSectionFocuser => 'Focuser';

  @override
  String get searchSectionGuider => 'Camera (Guide)';

  @override
  String get searchSettingAperture => 'Main scope aperture';

  @override
  String get searchSettingFocalLength => 'Main scope focal length';

  @override
  String get searchSettingLatitude => 'Latitude';

  @override
  String get searchSettingLongitude => 'Longitude';

  @override
  String get searchSettingElevation => 'Elevation';

  @override
  String get searchSettingLocationTime => 'Location and time';

  @override
  String get searchSettingPermanentPier => 'Permanent pier';

  @override
  String get searchSettingChangeProfile => 'Change profile';

  @override
  String get searchSettingChangeRig => 'Change rig';

  @override
  String get searchSettingVersions => 'Versions';

  @override
  String get searchSettingLogs => 'Logs & bug report';

  @override
  String get searchSettingConnect => 'Connect';

  @override
  String get searchSettingDisconnect => 'Disconnect';

  @override
  String get searchSettingReconnect => 'Reconnect';

  @override
  String get searchSettingCooler => 'Cooler';

  @override
  String get searchSettingCoolerTarget => 'Cooler target';

  @override
  String get searchSettingGain => 'Gain';

  @override
  String get searchSettingTracking => 'Tracking';

  @override
  String get searchSettingPark => 'Park';

  @override
  String get searchSettingMeridianFlip => 'Meridian flip';

  @override
  String get searchSettingStopBeforeMeridian => 'Stop before meridian';

  @override
  String get searchSettingFocuserStep => 'Focuser step';

  @override
  String get searchSettingDither => 'Dither';

  @override
  String get searchWordsRig => 'system profile';

  @override
  String get searchWordsAperture => 'telescope diameter';

  @override
  String get searchWordsFocalLength => 'telescope';

  @override
  String get searchWordsSite => 'site location coordinates';

  @override
  String get searchWordsElevation => 'site altitude height';

  @override
  String get searchWordsLocationTime => 'gps clock time zone site';

  @override
  String get searchWordsPermanentPier => 'polar alignment observatory';

  @override
  String get searchWordsChangeProfile => 'profile';

  @override
  String get searchWordsChangeRig => 'server';

  @override
  String get searchWordsVersions => 'version about firmware driver';

  @override
  String get searchWordsLogs => 'support logs';

  @override
  String get searchWordsDevices => 'equipment gear';

  @override
  String get searchWordsCooler => 'camera temperature cooling';

  @override
  String get searchWordsGain => 'camera iso hcg';

  @override
  String get searchWordsTracking => 'mount sidereal';

  @override
  String get searchWordsPark => 'mount unpark';

  @override
  String get searchWordsMeridianFlip => 'mount pier side';

  @override
  String get searchWordsStopBeforeMeridian =>
      'meridian flip pause wait minutes';

  @override
  String get searchWordsFocuser => 'focus position knob move';

  @override
  String get searchWordsFocuserStep => 'focus move';

  @override
  String get searchWordsGuider => 'guiding rms phd2';

  @override
  String get searchWordsDither => 'guiding dithering';

  @override
  String get simplePreflightStepFocus => 'Focus';

  @override
  String get simplePreflightStepPolarAlign => 'Polar align';

  @override
  String get simplePreflightStepPlan => 'Plan';

  @override
  String get simplePreflightStepGuide => 'Guide';

  @override
  String simplePreflightStepDone(String step) {
    return '$step, done';
  }

  @override
  String simplePreflightStepSkipped(String step) {
    return '$step, skipped';
  }

  @override
  String simplePreflightStepCurrent(String step) {
    return '$step, current step';
  }

  @override
  String simplePreflightStepNext(String step) {
    return '$step, next';
  }

  @override
  String get simplePreflightBack => 'Back';

  @override
  String get simplePreflightSkip => 'Skip';

  @override
  String get shellModePreflight => 'Preflight';

  @override
  String get shellModePreview => 'Preview';

  @override
  String get shellModePolarAlign => 'Polar align';

  @override
  String get shellModeFocus => 'Focus';

  @override
  String get shellModePlan => 'Plan';

  @override
  String get shellRailPolarAlign => 'P.A.';

  @override
  String get shellRailPreflight => 'Preflight';

  @override
  String shellStopAgain(String shortcut) {
    return 'Press $shortcut again to stop the run';
  }

  @override
  String shellDiscardEditQuestion(String name) {
    return 'Discard changes to $name?';
  }

  @override
  String get shellKeepEditing => 'Keep editing';

  @override
  String get shellDiscard => 'Discard';

  @override
  String get shellTapForControls => 'Tap the picture for the controls';

  @override
  String get shellShowControls => 'Show controls';

  @override
  String get shellHideControls => 'Hide controls';

  @override
  String liveCleanFrames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count frames',
      one: '1 frame',
    );
    return '$_temp0';
  }

  @override
  String liveCleanGuiding(String rms) {
    return 'Guiding $rms';
  }

  @override
  String get liveCleanHint => 'Tap the picture to bring the controls back';

  @override
  String get shellTapShutter => 'Tap the shutter to take a frame';

  @override
  String get shellImageThis => 'Image this';

  @override
  String get shellSearch => 'Search';

  @override
  String get shellNightModeOn => 'Night mode on';

  @override
  String get shellNightMode => 'Night mode';

  @override
  String get shellSettings => 'Settings';

  @override
  String get shellSky => 'Sky Map';

  @override
  String get shellStats => 'Stats';

  @override
  String get shellInfo => 'Info';

  @override
  String get shellLibrary => 'Library';

  @override
  String get shellRailTabs => 'Modes';

  @override
  String shellRailTabDone(String mode) {
    return '$mode, done tonight';
  }

  @override
  String shellRailTabRunning(String mode) {
    return '$mode, running';
  }

  @override
  String get shellGear => 'Gear';

  @override
  String get shellSettingsRigHint => 'Name, place, storage and help';

  @override
  String get shellSettingsOptics => 'Telescope and cameras';

  @override
  String get shellSettingsDevicesHint => 'Connect, add or remove';

  @override
  String get shellGearMore => 'More devices';

  @override
  String get shellGearSettings => 'Device settings';

  @override
  String get shellGearAll => 'All devices';

  @override
  String get shellMenu => 'Menu';

  @override
  String get polarStepHome => 'Home';

  @override
  String get polarStepMeasure => 'Measure';

  @override
  String get polarStepAdjust => 'Adjust';

  @override
  String get polarStepCheck => 'Check';

  @override
  String get shellMenuPages => 'Pages';

  @override
  String get shellDeckCalibration => 'Calib.';

  @override
  String shellModeSemantics(String mode) {
    return 'Mode: $mode';
  }

  @override
  String get shellGuiding => 'Guiding';

  @override
  String shellGuidingRms(String rms) {
    return 'RMS $rms';
  }

  @override
  String get shellRa => 'RA';

  @override
  String get shellDec => 'Dec';

  @override
  String get shellHistogram => 'Histogram';

  @override
  String shellHistogramMedian(int median) {
    return 'Median $median';
  }

  @override
  String get shellSectionRig => 'Rig';

  @override
  String get shellSectionDevices => 'Devices';

  @override
  String get shellSectionCamera => 'Camera (Main)';

  @override
  String get shellSectionMount => 'Mount';

  @override
  String get shellSectionFocuser => 'Focuser';

  @override
  String get shellSectionGuider => 'Camera (Guide)';

  @override
  String get shellRigNotConnected => 'Rig not connected';

  @override
  String get shellFilterWheel => 'Filter wheel';

  @override
  String get shellSwitches => 'Switches';

  @override
  String get shellRotator => 'Rotator';

  @override
  String get shellFlatPanel => 'Flat panel';

  @override
  String get shellDome => 'Dome';

  @override
  String get shellWeather => 'Weather';

  @override
  String shellGearTitle(String type, String name) {
    return '$type · $name';
  }

  @override
  String shellGearActionFailed(String action, String device) {
    return '$action failed · $device';
  }

  @override
  String get shellOk => 'OK';

  @override
  String get morningTitleFinished => 'Session finished overnight';

  @override
  String get morningTitleErrors => 'Session ended with errors';

  @override
  String get morningTitleNeedsYou => 'Session paused — the rig needs you';

  @override
  String get morningTitleEnded => 'Session ended overnight';

  @override
  String get morningUnnamed => 'Your sequence';

  @override
  String morningCompletedAt(String name, String time) {
    return '$name ran to completion at $time.';
  }

  @override
  String morningCompleted(String name) {
    return '$name ran to completion.';
  }

  @override
  String morningErrorsAt(String name, String time) {
    return '$name ended with errors at $time.';
  }

  @override
  String morningErrors(String name) {
    return '$name ended with errors.';
  }

  @override
  String morningFailedAt(String name, String time) {
    return '$name failed at $time.';
  }

  @override
  String morningFailed(String name) {
    return '$name failed.';
  }

  @override
  String morningStoppedAt(String name, String time) {
    return '$name was stopped at $time.';
  }

  @override
  String morningStopped(String name) {
    return '$name was stopped.';
  }

  @override
  String morningPausedAt(String name, String time) {
    return '$name paused and is waiting for you; the rig was dealt with at $time. Resume it or stop it.';
  }

  @override
  String morningPaused(String name) {
    return '$name paused and is waiting for you — resume it or stop it.';
  }

  @override
  String morningEndedAt(String name, String time) {
    return '$name ended at $time.';
  }

  @override
  String morningEnded(String name) {
    return '$name ended.';
  }

  @override
  String morningFrames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count frames captured',
      one: '1 frame captured',
    );
    return '$_temp0';
  }

  @override
  String get morningWhatHappened => 'What happened';

  @override
  String get morningNoWarnings => 'No warnings were raised during the run.';

  @override
  String get morningReview => 'Review details';

  @override
  String get morningOpenRun => 'Open the run';

  @override
  String get morningGotIt => 'Got it';

  @override
  String get shellBedtimeTitle => 'Before you sleep';

  @override
  String get shellBedtimeAllGood => 'Ready for the night.';

  @override
  String get shellBedtimeAnswer => 'Got it — let me go to bed';

  @override
  String get shellConnected => 'Connected';

  @override
  String get shellConnecting => 'Connecting…';

  @override
  String get shellFailed => 'Failed';

  @override
  String get shellNotConnected => 'Not connected';

  @override
  String get shellDisconnect => 'Disconnect';

  @override
  String get shellReconnect => 'Reconnect';

  @override
  String get shellAddDevice => 'Add a device';

  @override
  String get gearConnectAtStart => 'Connect at start';

  @override
  String get gearRemove => 'Remove this device';

  @override
  String gearRemoveAsk(String name) {
    return 'Remove $name? The rig forgets it and no longer connects it. Add a device brings it back.';
  }

  @override
  String gearMore(String title) {
    return 'More for $title';
  }

  @override
  String get shellChooseDevice => 'Choose…';

  @override
  String get shellConnect => 'Connect';

  @override
  String get shellCouldntSave => 'Couldn\'t save that';

  @override
  String get shellCouldntSetClock => 'Couldn\'t set the rig\'s clock';

  @override
  String get shellCouldntGetLocation => 'Couldn\'t get a location';

  @override
  String get shellCouldntSaveSite => 'Couldn\'t save the site';

  @override
  String shellSiteFrom(String source) {
    return 'Site from $source';
  }

  @override
  String get shellChange => 'Change';

  @override
  String get shellName => 'Name';

  @override
  String get shellChangeRig => 'Change rig';

  @override
  String get shellProfile => 'Profile';

  @override
  String get shellChangeProfile => 'Change profile';

  @override
  String get shellPlanRunning =>
      'A plan is running. It keeps running on the rig; pick this profile again to come back to it.';

  @override
  String get shellAperture => 'Main scope aperture';

  @override
  String get shellFocalLength => 'Main scope focal length';

  @override
  String get shellLatitude => 'Latitude';

  @override
  String get shellLongitude => 'Longitude';

  @override
  String get shellElevation => 'Elevation';

  @override
  String shellUseLocation(String device) {
    return 'Use $device\'s location and time';
  }

  @override
  String get shellPermanentPier => 'Permanent pier';

  @override
  String get shellPermanentPierHint => 'Skips polar alignment';

  @override
  String previewPreflightWaiting(Object step) {
    return '$step: waiting for you';
  }

  @override
  String get shellOpenSourceLicenses => 'Open-source licenses';

  @override
  String get shellSimpleMode => 'Simple Mode';

  @override
  String get shellThisApp => 'This app';

  @override
  String get shellAraServer => 'Ara server';

  @override
  String get shellStarDatabase => 'Star database';

  @override
  String get shellSystem => 'System';

  @override
  String get shellLogs => 'Logs & bug report';

  @override
  String get shellNotSet => 'Not set';

  @override
  String get shellHemiNorth => 'N';

  @override
  String get shellHemiSouth => 'S';

  @override
  String get shellHemiEast => 'E';

  @override
  String get shellHemiWest => 'W';

  @override
  String shellWheelSemantics(String label, int index, int count) {
    return '$label, wheel $index of $count';
  }

  @override
  String get shellRaise => 'Raise';

  @override
  String get shellLower => 'Lower';

  @override
  String get planNeverRises => 'Never rises here';

  @override
  String get planBelowHorizon => 'Below your horizon';

  @override
  String planBelowHorizonRises(String time) {
    return 'Below your horizon · rises $time';
  }

  @override
  String planAltitudeUpMax(int alt, int max) {
    return '$alt° up · max $max°';
  }

  @override
  String planAltitudeUp(int alt) {
    return '$alt° up';
  }

  @override
  String get planBelowTheHorizon => 'below the horizon';

  @override
  String planRisesAt(String time) {
    return 'rises $time';
  }

  @override
  String planRisesAtCap(String time) {
    return 'Rises $time';
  }

  @override
  String get planPausing => 'Pausing…';

  @override
  String get planPaused => 'Paused';

  @override
  String get planWaitingForFlip => 'Waiting for flip';

  @override
  String get planDone => 'Done';

  @override
  String get planSquareFailed => 'Failed';

  @override
  String planMoreInQueue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count more in the queue',
    );
    return '$_temp0';
  }

  @override
  String get planQueued => 'queued';

  @override
  String planSquareLabel(String name) {
    return 'Plan: $name';
  }

  @override
  String get planPickTargetFirst => 'Pick a target first';

  @override
  String get planTapShutter => 'Tap the shutter to start the plan';

  @override
  String planTapShutterAt(String time) {
    return 'Tap the shutter. The plan waits until $time, then starts';
  }

  @override
  String get planDarkNotKnown =>
      'Not known yet when it gets dark. Pick Now or a time in Plan.';

  @override
  String planWaitsForRise(String time) {
    return 'The target rises at $time. You can start the plan then.';
  }

  @override
  String get planStartImaging => 'Start imaging';

  @override
  String get planPauseAfterFrame => 'Pause after this frame';

  @override
  String get planPauseNow => 'Pause';

  @override
  String get planPausingLabel => 'Pausing';

  @override
  String get planPausingAfterFrame => 'Pausing after this frame';

  @override
  String get planPauseAfterFlip => 'Pause after the flip';

  @override
  String get planResume => 'Resume';

  @override
  String get planTonightsBest => 'TONIGHT\'S BEST';

  @override
  String planEditTarget(String name) {
    return 'Edit $name';
  }

  @override
  String get planFindTarget => 'Find a target';

  @override
  String get planSearchObjects => 'Search objects';

  @override
  String get planSearch => 'Search';

  @override
  String get coordTitle => 'Target by coordinates';

  @override
  String get coordOpen => 'Target by coordinates (RA/Dec)';

  @override
  String get coordResolvedTitle => 'Resolved target';

  @override
  String get coordName => 'Name';

  @override
  String get coordNameHint => 'AB Cas, TOI-700 field, …';

  @override
  String get coordRaUnreadable => 'Can\'t read this RA';

  @override
  String get coordDecUnreadable => 'Can\'t read this Dec';

  @override
  String get coordEpochHelp =>
      'J2000: catalogs, SIMBAD, Gaia, plate solves. JNow: a hand controller or planetarium readout for tonight — converted to J2000 for the run.';

  @override
  String get coordRaUnitHelp =>
      'A single decimal RA below 24 could be hours or degrees — pick which.';

  @override
  String get coordRaInDegrees => 'RA in °';

  @override
  String get coordRaInHours => 'RA in h';

  @override
  String coordFromJNow(String position) {
    return 'from JNow $position (today)';
  }

  @override
  String get coordHelp =>
      'Paste a position from SIMBAD, Gaia or your mount — sexagesimal or decimal.';

  @override
  String get coordRecent => 'Recent';

  @override
  String get coordForget => 'Forget';

  @override
  String get coordOfflineIndex => 'Offline index';

  @override
  String coordAlso(String names) {
    return 'also $names';
  }

  @override
  String get coordShowOnSky => 'Show on sky';

  @override
  String get coordAddToPlan => 'Add to plan';

  @override
  String get coordUse => 'Use as target';

  @override
  String planFraming(String angle) {
    return 'Framing $angle°';
  }

  @override
  String planFramingOffCenter(String angle) {
    return 'Framing $angle° · off center';
  }

  @override
  String get planFramingClear => 'Clear framing';

  @override
  String get tonightSkyTitle => 'Tonight\'s Sky';

  @override
  String get planRotateCamera => 'Rotate camera';

  @override
  String get rotateTitle => 'Rotate camera by hand';

  @override
  String get rotateClose => 'Close';

  @override
  String get rotateChecking => 'Checking at 1×1…';

  @override
  String get rotateExposing => 'Exposing & solving…';

  @override
  String get rotateTakeFrame => 'Take frame';

  @override
  String get rotateStopLoop => 'Stop loop';

  @override
  String get rotateStartLoop => 'Start loop';

  @override
  String get rotateDone => 'Done';

  @override
  String get rotateNoFraming =>
      'Switch on Framing on the sky and put the box on your target — the dial\'s angle is what the camera is measured against.';

  @override
  String rotateStale(String old, String now) {
    return 'Plan angle changed — this readout measured against $old°. Start again to measure against $now°.';
  }

  @override
  String get rotateExposureRange =>
      'Exposure must be between 0.01 and 60 seconds.';

  @override
  String get rotateTargetFallback => 'Framed target';

  @override
  String get rotateNoFramingTitle => 'No framing on the sky';

  @override
  String get rotateFromDial => 'Planned framing from the dial';

  @override
  String get rotateFramingOff => 'Framing is off';

  @override
  String get rotatePlannedAngle => 'planned angle';

  @override
  String get rotateExposure => 'Exposure';

  @override
  String get rotatePerFrame => 'per frame; the solve follows';

  @override
  String get rotateLoop => 'Loop';

  @override
  String get rotateSingle => 'Single';

  @override
  String get rotateBinning => 'Binning for the readout';

  @override
  String rotateBinAuto(String bin) {
    return 'Auto ($bin×)';
  }

  @override
  String get rotateIntro =>
      'Point the mount at the target first (GoTo on the sky), loosen the camera, then take a frame. Each solve shows how far to turn and draws where the camera really points on the sky.';

  @override
  String get rotateIntroSimple =>
      'Point the telescope at any clear patch of stars away from the pole, loosen the camera, then press Start loop. Ara only reads the angle: it never moves the mount. Each frame shows how far to turn.';

  @override
  String rotateToGo(String target, String solved, String tolerance) {
    return 'to go · target $target · solved $solved · ±$tolerance';
  }

  @override
  String rotateFrameNoteMatch(String frame) {
    return 'Frame $frame · the arrow is north in this picture; turn the camera until the picture\'s edges line up with the green rectangle. On the sky, the amber scope box shows where the camera points right now beside the planned framing.';
  }

  @override
  String rotateFrameNoteOff(String frame) {
    return 'Frame $frame · the arrow is north in this picture; turn the camera until the picture\'s edges line up with the amber rectangle. On the sky, the amber scope box shows where the camera points right now beside the planned framing.';
  }

  @override
  String rotateFrameCheck(String frame) {
    return '$frame (1×1 check)';
  }

  @override
  String get rotateOverlayMatch => 'framing matches';

  @override
  String rotateOverlayPlanned(String angle) {
    return 'planned framing · $angle°';
  }

  @override
  String get rotateHintChecking => 'Checking at full resolution';

  @override
  String get rotateHintCheckingDetail =>
      'One 1×1 frame at the full plate-solve exposure — hold the camera still.';

  @override
  String get rotateHintApproved => 'Framing approved';

  @override
  String rotateHintApprovedDetail(String angle, String tolerance) {
    return 'The full-resolution solve reads $angle°, within ±$tolerance° of the plan. Tighten the camera — you are done.';
  }

  @override
  String get rotateHintNotQuite => 'Not quite';

  @override
  String rotateHintNotQuiteDetail(String angle) {
    return 'At full resolution the camera is $angle° off the plan. Keep adjusting, then press Done again.';
  }

  @override
  String get rotateHintNoCamera => 'Camera unavailable';

  @override
  String get rotateHintNoCameraDetail =>
      'The camera stopped responding. Check its USB cable and power, then try again.';

  @override
  String get rotateHintNoSolve => 'No solve';

  @override
  String get rotateHintNoSolveDetail =>
      'The field would not solve. Check the sky and the exposure, then try again.';

  @override
  String rotateHintUnsolvedDetail(int count) {
    return '$count frames in a row did not solve. Hold the camera still until one does, and check the sky and the exposure.';
  }

  @override
  String get rotateHintSolving => 'Solving';

  @override
  String get rotateHintSolvingDetail => 'The first frame is on its way.';

  @override
  String get rotateHintOnTarget => 'On target';

  @override
  String get rotateHintOnTargetDetail =>
      'Tighten the camera here — the framing matches the plan.';

  @override
  String get rotateHintMove => 'Make a move';

  @override
  String rotateHintMoveDetail(String angle) {
    return 'Turn the camera about $angle either way, then watch which way the number goes.';
  }

  @override
  String get rotateHintBack => 'Go back';

  @override
  String rotateHintPastDetail(String angle) {
    return 'You went past it — back the other way, about $angle.';
  }

  @override
  String rotateHintWrongWayDetail(String angle) {
    return 'The other way from your last turn — about $angle.';
  }

  @override
  String get rotateHintKeep => 'Keep going';

  @override
  String rotateHintKeepDetail(String angle) {
    return 'Same way you just turned — about $angle more.';
  }

  @override
  String get planSearchOrPick => 'Search, or pick in the sky.';

  @override
  String get planPickInSky => 'Pick in Sky';

  @override
  String get planExposure => 'Exposure';

  @override
  String planExposureSuggested(String exposure) {
    return '$exposure · suggested';
  }

  @override
  String get planFrames => 'Frames';

  @override
  String planSuggested(String hint) {
    return 'Suggested: $hint';
  }

  @override
  String get planUseAll => 'Use all';

  @override
  String subNoteFor(String filters, String note) {
    return '$filters: $note';
  }

  @override
  String subNoteShortest(String sub) {
    return '$sub is Ara\'s shortest sub, and your sky needs less.';
  }

  @override
  String subNoteLongest(String sub) {
    return '$sub is Ara\'s longest sub, and a longer one would have less noise.';
  }

  @override
  String subNoteBrightSky(String sub) {
    return '$sub, because longer subs overexpose under your bright sky.';
  }

  @override
  String subNoteDefaultOptics(String sub) {
    return '$sub is your default exposure. Set your telescope and camera in Settings to get a recommended length.';
  }

  @override
  String subNoteDefaultNotLoaded(String sub) {
    return '$sub is your default exposure: the settings are not loaded from the rig.';
  }

  @override
  String subNoteDefaultFilter(int count, String sub) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'these filters are',
      one: 'this filter is',
    );
    return '$sub is your default exposure: $_temp0 not in your filter set.';
  }

  @override
  String subNoteShort(String sub) {
    return '$sub is short for this sky and adds noise.';
  }

  @override
  String subNoteLong(String sub) {
    return '$sub is long for this sky and can overexpose.';
  }

  @override
  String get subFootShort => 'Subs too short';

  @override
  String get subFootLong => 'Subs too long';

  @override
  String get subFootDefaultOptics => 'Default exposure: optics not set';

  @override
  String get subFootDefaultNotLoaded => 'Default exposure: settings not loaded';

  @override
  String get subFootDefaultFilter => 'Default exposure: unknown filter';

  @override
  String get subFootLimit => 'Sub length limited';

  @override
  String get subNoteTypicalCamera =>
      'Suggested lengths are for a typical camera. Set your camera\'s read noise in Settings for better ones.';

  @override
  String get subFootTypical => 'Typical camera: read noise not set';

  @override
  String get subNoteShow => 'Show';

  @override
  String planFrameCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count frames',
    );
    return '$_temp0';
  }

  @override
  String get planNotPolarAligned => 'Not polar aligned tonight';

  @override
  String get planStartsNow => 'Starts now';

  @override
  String planStartsAtDark(String time) {
    return 'Starts at dark ($time)';
  }

  @override
  String planStopsAtDawn(String dawn, String time) {
    String _temp0 = intl.Intl.selectLogic(dawn, {
      'nautical': 'nautical dawn',
      'civil': 'civil dawn',
      'other': 'dawn',
    });
    return 'Stops at $_temp0 · $time';
  }

  @override
  String get planNoDawnStop => 'No dawn stop';

  @override
  String get nightNoFullDark => 'It does not get fully dark tonight';

  @override
  String get nightAlwaysDark => 'It stays dark all day';

  @override
  String get planSquareParks => 'Parks';

  @override
  String planTimeTomorrow(String time) {
    return '$time tomorrow';
  }

  @override
  String get nightPlanRenewed =>
      'The time of that suggestion has passed. This is a new one. Nothing was added yet.';

  @override
  String get nightPlanTomorrow => 'This window is tomorrow.';

  @override
  String planStartsAt(String time) {
    return 'Starts at $time';
  }

  @override
  String get planPickATime => 'Pick a time';

  @override
  String get planCancel => 'Cancel';

  @override
  String get planSaving => 'Saving…';

  @override
  String planEditedTargetGone(String name) {
    return '$name is no longer on the list';
  }

  @override
  String get planSave => 'Save';

  @override
  String planTargetAdded(String name, int count) {
    return '$name added · $count in the queue';
  }

  @override
  String get planAddToQueue => 'Add to queue';

  @override
  String get planStarting => 'Starting…';

  @override
  String planStartAt(String time) {
    return 'Start at $time';
  }

  @override
  String get planStartNow => 'Start now';

  @override
  String get planStartAtDark => 'Start at dark';

  @override
  String get planStoppedMeanwhile =>
      'Not started: Emergency Stop was pressed. Check the mount, then start again.';

  @override
  String get planCreateAndStart => 'Create and start';

  @override
  String planTargetRemoved(String name) {
    return '$name removed';
  }

  @override
  String get planUndo => 'Undo';

  @override
  String planMoveTarget(String name) {
    return 'Move $name';
  }

  @override
  String planRemoveFromQueue(String name) {
    return 'Remove $name from the queue';
  }

  @override
  String get planRemove => 'Remove';

  @override
  String planQueueHeader(int count, String duration) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'targets',
      one: 'target',
    );
    return 'QUEUE · $count $_temp0 · $duration';
  }

  @override
  String get planOpenStorage => 'Open Storage';

  @override
  String get planNightDone => 'Night done';

  @override
  String get planStoppedAtDawn => 'stopped at dawn';

  @override
  String get planStopped => 'stopped';

  @override
  String get planFailed => 'failed';

  @override
  String get planSomeStepsFailed =>
      'Something failed, so not all of the plan ran.';

  @override
  String get planNeverBegan =>
      'The rig was not free in time, so the plan did not start.';

  @override
  String planStoppedAt(String step) {
    return 'Stopped at: $step';
  }

  @override
  String get planNewPlan => 'New plan';

  @override
  String planImagingTarget(String name) {
    return 'IMAGING $name';
  }

  @override
  String get planMountStopped => 'Mount stopped';

  @override
  String planEndsLeft(String time, String duration) {
    return 'Ends $time · $duration left';
  }

  @override
  String get planHintResume => 'Tap the shutter to resume and re-center.';

  @override
  String get planResumeWithoutRecenter => 'Resume without re-centering';

  @override
  String get planRecenterAndRefocus => 'Re-center and refocus';

  @override
  String get planHintPause => 'Tap the shutter to pause now.';

  @override
  String get planStopPlan => 'Stop plan…';

  @override
  String planStopPlanAsk(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Stop the plan? The $count frames taken are kept; the mount keeps tracking.',
      one:
          'Stop the plan? The 1 frame taken is kept; the mount keeps tracking.',
      zero: 'Stop the plan? The mount keeps tracking.',
    );
    return '$_temp0';
  }

  @override
  String get planStopPlanConfirm => 'Stop plan';

  @override
  String get planSkipTarget => 'Skip this target';

  @override
  String planSkipTargetAsk(String name) {
    return 'Skip $name? Its frames so far are kept. The plan goes on with the next target, or ends if this is the last.';
  }

  @override
  String get planSkipTargetConfirm => 'Skip';

  @override
  String get planActionSkipTarget => 'skip the target';

  @override
  String get skipTargetUnsupported =>
      'This rig cannot skip a whole target yet. Update the rig.';

  @override
  String get planVerifyPosition => 'Verify position';

  @override
  String get planVerifyingPosition => 'Taking a 2 s picture…';

  @override
  String verifySolved(String position) {
    return 'Image solved: $position';
  }

  @override
  String get verifyNotSolved => 'Image did not solve.';

  @override
  String verifyMountReports(String position) {
    return 'Mount reports: $position';
  }

  @override
  String verifyAimedAt(String position) {
    return 'Slew was aimed at: $position';
  }

  @override
  String verifyOffset(String position, String amount) {
    return '$position ($amount off)';
  }

  @override
  String get verifyUnknown => 'unknown';

  @override
  String get planKeepImaging => 'Keep imaging';

  @override
  String get planAddTarget => 'Add target';

  @override
  String planMagnitude(String value) {
    return 'mag $value';
  }

  @override
  String planAlreadyQueued(String name) {
    return '$name is already in the queue.';
  }

  @override
  String get planRigUnreachable =>
      'Couldn\'t reach the rig. Check the connection and try again.';

  @override
  String get planActionCreate => 'create the plan';

  @override
  String get planActionSaveEdit => 'save the edit';

  @override
  String get planActionPutBack => 'put it back';

  @override
  String get planActionEndFlats => 'add the end-of-night flats';

  @override
  String get planActionReorder => 'reorder the queue';

  @override
  String get planActionRemove => 'remove it from the queue';

  @override
  String get planActionSchedule => 'schedule the start';

  @override
  String get planActionStart => 'start imaging';

  @override
  String get planActionPause => 'pause';

  @override
  String get planActionResume => 'resume';

  @override
  String get planActionStop => 'stop the run';

  @override
  String get planRunEnding =>
      'The run is ending; this target can\'t join it. To image again, stop the run, then start a new plan.';

  @override
  String get planQueueBusy =>
      'The queue is still updating on the rig. Try again in a moment.';

  @override
  String get shellLanguage => 'Language';

  @override
  String get shellLanguageSystem => 'System';

  @override
  String get settingsLanguageHint =>
      'System follows this device. Only on this device, until Ara is closed. Much of the Standard look is still in English only.';

  @override
  String get estopCompactStop => 'STOP';

  @override
  String get estopCompactHold => 'HOLD';

  @override
  String get estopCompactPressAgain => 'PRESS\nAGAIN';

  @override
  String get estopStopping => 'Stopping…';

  @override
  String get estopHoldToConfirm => 'Hold to confirm';

  @override
  String get estopPressAgain => 'Press again';

  @override
  String get estopLabel => 'Emergency Stop';

  @override
  String get estopPressAgainAnnouncement =>
      'Press again within 3 seconds to stop everything';

  @override
  String get estopConfirmTitle => 'Stop everything now?';

  @override
  String get estopConfirmBody =>
      'This aborts the running sequence, stops the mount where it is with tracking off, halts the rotator where it is, stops the dome if it is turning and its shutter if it is opening (a shutter that is closing finishes closing, and so does a roof if the mount is parked; if not, the roof stops), stops the focuser and the flat panel cover where they are (one that has no stop finishes its move), aborts the in-flight exposure, stops the guide-camera focus loop, the Bahtinov readout, autofocus and polar alignment, stops guiding, and switches the flat panel light and the camera cooler off. It cannot be undone — the sequence does not resume.';

  @override
  String get estopCancel => 'Cancel';

  @override
  String get estopConfirm => 'EMERGENCY STOP';

  @override
  String get estopNoServer => 'No server connected — nothing to stop.';

  @override
  String estopFailed(String error) {
    return 'EMERGENCY STOP FAILED — $error Check your rig manually.';
  }

  @override
  String estopNotReached(String rig) {
    return 'The stop did not reach $rig: Ara is not connected to it.';
  }

  @override
  String get estopSendAgain => 'Send again';

  @override
  String get estopUnderWay => 'Stopping the mount and the camera…';

  @override
  String get estopActionReach => 'reach the rig';

  @override
  String get estopAlreadyRunning =>
      'An emergency stop is already running — no second volley sent.';

  @override
  String estopRunsAborted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sequence run(s) aborted',
    );
    return '$_temp0';
  }

  @override
  String get estopNoSequence => 'no sequence was running';

  @override
  String get estopExposureAborted => 'exposure aborted';

  @override
  String get estopGuidingStopped => 'guiding stopped';

  @override
  String get estopMountStopped => 'mount stopped';

  @override
  String get estopFlatPanelOff => 'flat panel light off';

  @override
  String get estopCoolerOff => 'camera cooler off';

  @override
  String get estopDomeStopped => 'dome stopped';

  @override
  String get estopFocuserStopped => 'focuser stopped';

  @override
  String get estopFlatCoverStopped => 'flat panel cover stopped';

  @override
  String get estopDomeShutterCloses => 'dome shutter still closing';

  @override
  String estopMissed(String time) {
    return 'Emergency Stop, $time: pressed while this app had no link to the rig.';
  }

  @override
  String estopSummary(String parts) {
    return 'Emergency stop executed: $parts.';
  }

  @override
  String estopCheckRig(String failures) {
    return 'CHECK THE RIG: $failures.';
  }

  @override
  String get estopFailAbortRuns =>
      'SEQUENCE ABORT FAILED (the run may still be executing)';

  @override
  String get estopFailAbortExposure => 'EXPOSURE ABORT FAILED';

  @override
  String get estopFailStopGuiding =>
      'GUIDING MAY STILL BE ACTIVE (stop failed)';

  @override
  String get estopFailStopMount => 'MOUNT STOP FAILED — verify it manually';

  @override
  String get estopFailRotator =>
      'ROTATOR HALT FAILED — it may still be turning';

  @override
  String get estopFailFocuser => 'FOCUSER STOP FAILED — it may still be moving';

  @override
  String get estopFailFlatCover =>
      'FLAT PANEL COVER STOP FAILED — it may still be moving';

  @override
  String get estopFailDome => 'DOME STOP FAILED — it may still be moving';

  @override
  String get estopFailDomeShutterClose =>
      'DOME SHUTTER DID NOT START TO CLOSE AGAIN — it may be open';

  @override
  String get estopFailDomeShutterUnknown =>
      'DOME SHUTTER MAY BE OPEN (the dome does not say)';

  @override
  String get estopFailRoofLeftOpen =>
      'ROOF STOPPED PART WAY: the mount may not be parked. Close the roof when the telescope is clear';

  @override
  String get estopFailFlatPanel => 'FLAT PANEL LIGHT-OFF FAILED';

  @override
  String get estopFailCooler =>
      'CAMERA COOLER STILL ON (switching it off failed)';

  @override
  String get estopFailGuideFocus =>
      'GUIDE-CAMERA FOCUS LOOP MAY STILL BE RUNNING (stop failed)';

  @override
  String get estopFailBahtinov =>
      'BAHTINOV READOUT MAY STILL BE RUNNING (stop failed)';

  @override
  String get estopFailAutofocus =>
      'AUTOFOCUS MAY STILL BE RUNNING (cancel failed)';

  @override
  String get estopFailPolarAlign =>
      'POLAR ALIGNMENT MAY STILL BE RUNNING (stop failed)';

  @override
  String estopFailOther(String step) {
    return '$step FAILED';
  }

  @override
  String get focusCardInFocus => 'In focus';

  @override
  String focusCardInFocusHfr(String hfr) {
    return 'In focus · HFR $hfr';
  }

  @override
  String get focusCardFailed => 'Autofocus failed';

  @override
  String get focusCardCancelled => 'Canceled';

  @override
  String get focusCardNotFocused => 'Not focused yet';

  @override
  String get focusCardFailedSeeLogs => 'Autofocus failed — see Support → Logs';

  @override
  String get focuserAutofocusing => 'Autofocusing…';

  @override
  String focuserAutofocusingAt(int done, int total) {
    return 'Autofocusing… ($done/$total)';
  }

  @override
  String get focuserAutofocusLostContact =>
      'Lost contact with the server while autofocusing — autofocus may still be running. Check the Focuser panel.';

  @override
  String get focuserAutofocusLostTrack =>
      'Lost track of the sweep — the server may have restarted mid-autofocus. Check the focuser position before imaging.';

  @override
  String get focuserAutofocusComplete =>
      'Autofocus complete — focuser is at the fitted best position.';

  @override
  String get focuserAutofocusFinished => 'Autofocus finished.';

  @override
  String get focuserAutofocusConnect => 'Connect a focuser to run autofocus.';

  @override
  String focusCardBackAt(String position) {
    return 'The focuser is back at $position.';
  }

  @override
  String focusCardSmart(String shot, String total) {
    return 'Smart Focus — shot $shot of $total';
  }

  @override
  String get focusCardCoarse => 'Finding rough focus…';

  @override
  String focusCardSweeping(String done, String total) {
    return 'Sweeping — probe $done of $total';
  }

  @override
  String focusCardPass(String pass) {
    return '(pass $pass)';
  }

  @override
  String get focusCardFitting => 'Fitting the curve…';

  @override
  String get focusCardMoving => 'Moving to best focus…';

  @override
  String get focusCardConfirming => 'Confirming focus…';

  @override
  String get focusCardBacklash => 'Measuring focuser backlash…';

  @override
  String get focusCardRunning => 'Autofocus running…';

  @override
  String focusCardInFocusAt(String position) {
    return 'In focus at $position';
  }

  @override
  String focusCardTook(String duration) {
    return 'in $duration';
  }

  @override
  String focusCardFailedReason(String reason) {
    return 'Failed: $reason';
  }

  @override
  String get focusCardSeeLogs => 'see Support → Logs';

  @override
  String focusCardRestoredPosition(String position) {
    return 'focuser restored to $position';
  }

  @override
  String get focusFrameWaiting => 'The first picture appears here.';

  @override
  String get focusCardNoRunYet => 'No autofocus yet this session.';

  @override
  String get filterDropdownLabel => 'Filter';

  @override
  String get filterDropdownDidntMove =>
      'Couldn\'t change the filter - the wheel didn\'t start moving.';

  @override
  String filterDropdownNotASlot(String name) {
    return 'Filter \'$name\' isn\'t a slot on the connected wheel.';
  }

  @override
  String get filterDropdownBusy => 'Another action is still in progress.';

  @override
  String get filterDropdownActionChange => 'change the filter';

  @override
  String get polarHintOnTarget => 'On target';

  @override
  String get polarHintLower => 'Lower';

  @override
  String get polarHintRaise => 'Raise';

  @override
  String get polarHintMoveWest => 'Move west';

  @override
  String get polarHintMoveEast => 'Move east';

  @override
  String get polarHintAltitudeWorse =>
      'Altitude got worse after that turn — the altitude bolt moves the axis the other way on this mount. Turn it back past where you started.';

  @override
  String get polarHintAzimuthWorse =>
      'Azimuth got worse after that turn — the azimuth bolt moves the axis the other way on this mount. Turn it back past where you started.';

  @override
  String get guiderStateNotGuiding => 'Not guiding';

  @override
  String get guiderStateLooping => 'Looping';

  @override
  String get guiderStateStarSelected => 'Star selected';

  @override
  String get guiderStateCalibrating => 'Calibrating';

  @override
  String get guiderStateGuiding => 'Guiding';

  @override
  String get guiderStateSettling => 'Settling';

  @override
  String get guiderStatePaused => 'Paused';

  @override
  String get guiderStateStarLost => 'Star lost';

  @override
  String get guiderStateDithering => 'Dithering';

  @override
  String get guiderStateAssistant => 'Guiding Assistant';

  @override
  String get guiderStateUnknown => 'Unknown';

  @override
  String get guiderStateNotConnected => 'Not connected';

  @override
  String get guiderStateCameraGone => 'Guide camera disconnected';

  @override
  String get guideCameraLostNotConnected =>
      'The guide camera is disconnected. Check its USB cable and its power.';

  @override
  String get guideCameraLostNoPictures =>
      'The guide camera stopped sending pictures. Check its USB cable and its power.';

  @override
  String get guideCameraLostBridgeSilent =>
      'AlpacaBridge did not answer, so the guide camera was lost.';

  @override
  String get guideCameraLostKeepsDropping =>
      'The guide camera disconnects again and again. Check its USB cable, the hub and the power.';

  @override
  String get guideCameraLostUnknown => 'The guide camera is disconnected.';

  @override
  String get guideCameraLostGoesOn => 'Ara goes on by itself when it is back.';

  @override
  String get guideCameraLostLiveViewWaits =>
      'The live view starts again by itself when the camera is back.';

  @override
  String get guideCameraLostGuidingEnded =>
      'Guiding has stopped. When the camera is back, start it again yourself, because it moves the mount.';

  @override
  String get guideCameraBackGuidingEnded =>
      'Guiding stopped when the guide camera was lost. The camera is back: start guiding again when you are ready.';

  @override
  String get guiderCardUnreachable =>
      'Could not reach the guider. Check the connection and try again.';

  @override
  String get guiderCardNone => 'No guider configured on this server.';

  @override
  String get guiderCardState => 'State';

  @override
  String get guiderCardProfile => 'Profile';

  @override
  String guiderStateCalibrationStep(String direction, String step) {
    return '$direction step $step';
  }

  @override
  String guiderStateCalibrationDistanceOf(String moved, String target) {
    return '$moved of $target px';
  }

  @override
  String guideFindStarFailed(String reason) {
    return 'Couldn\'t find a star: $reason';
  }

  @override
  String errorCouldnt(String action) {
    return 'Couldn\'t $action';
  }

  @override
  String get errorActionDefault => 'do that';

  @override
  String errorNoAnswer(String device) {
    return 'your rig didn\'t answer. Check it\'s powered on and on the same network as $device.';
  }

  @override
  String get thisDeviceMac => 'this Mac';

  @override
  String get thisDevicePc => 'this PC';

  @override
  String get thisDeviceComputer => 'this computer';

  @override
  String get thisDeviceAndroid => 'this Android device';

  @override
  String get thisDeviceApple => 'this iPhone or iPad';

  @override
  String get errorTooSlow =>
      'your rig took too long to answer. It may be busy; try again in a moment.';

  @override
  String get errorUntrusted => 'the connection wasn\'t trusted.';

  @override
  String get errorCancelled => 'the request was canceled.';

  @override
  String get errorNotFound =>
      'your rig doesn\'t have that. It may be running an older version of Ara.';

  @override
  String get errorBusy => 'something else is using it right now.';

  @override
  String get errorRefusedValues => 'your rig refused those values.';

  @override
  String get errorServer =>
      'your rig hit an error. Support → Logs has the details.';

  @override
  String get errorUnknown => 'Unknown error';

  @override
  String get errorRefused => 'your rig refused the request.';

  @override
  String get errorConnectionFailed =>
      'the connection failed. Check your rig is reachable.';

  @override
  String get errorFile => 'a file problem got in the way';

  @override
  String get errorUnreadable =>
      'your rig sent something Ara didn\'t understand. It may be running a different version.';

  @override
  String focusCardWeakFit(String r2) {
    return 'The curve fit was weak (R² $r2) — passing cloud, a slew during the sweep, or probes that straddle the V unevenly. The focus here comes from the measured frame, not the fit; run again if the sky has settled.';
  }

  @override
  String focusCardWeakFitPlateau(String r2) {
    return 'The curve fit was weak (R² $r2): the outer probes sit on a plateau, so the sweep is wider than the V. A smaller step size would put more probes on the slope. The focus here comes from the measured frame, not the fit.';
  }

  @override
  String focusCardWeakFitPlateauAuto(String r2) {
    return 'The curve fit was weak (R² $r2): the outer probes sit on a plateau, so this sweep was wider than the V. With automatic step size on, Ara sizes the next sweep from the V\'s width where a run lets it be measured, so running again should put more probes on the slope. The focus here comes from the measured frame, not the fit.';
  }

  @override
  String get focusBestPosition => 'Best position';

  @override
  String get focusStars => 'Stars';

  @override
  String get focusFitR2 => 'Fit R²';

  @override
  String focusFocuserAt(String position) {
    return 'Focuser at $position';
  }

  @override
  String get focusMainTelescope => 'Main telescope';

  @override
  String get focusGuideCamera => 'Guide camera';

  @override
  String get focusMainThenGuide =>
      'Main telescope first, then the guide camera.';

  @override
  String get focusMethodBahtinov => 'Bahtinov mask';

  @override
  String get focusMethodLocked => 'Stop the running focus first';

  @override
  String get focusRunAutofocus => 'Run autofocus';

  @override
  String get focusRunAgain => 'Run again';

  @override
  String get focusStartAgain => 'Start again';

  @override
  String get focusAutofocusSettings => 'Autofocus settings';

  @override
  String get focuserPanelAutofocusLink =>
      'Autofocus settings (Imaging → Autofocus)';

  @override
  String get focuserPanelTempComp => 'Temp. compensation';

  @override
  String get focuserPanelSteps => 'Steps (±)';

  @override
  String focuserPanelRange(int min, int max) {
    return 'Range $min–$max';
  }

  @override
  String get focuserPanelRelative => 'Relative move (− inward)';

  @override
  String get focuserPanelUseTempComp =>
      'Use temperature compensation for this move';

  @override
  String get focuserPanelEnterTarget => 'Enter a target position.';

  @override
  String get focusAutofocusCancelled => 'Autofocus was canceled.';

  @override
  String get focusNothingMeasured => 'Nothing measured';

  @override
  String get focusNothingMeasuredDetail =>
      'No probe found enough stars to plot. Check the sky and the exposure, rough-focus by hand, then run again.';

  @override
  String get focusNoRunYet => 'No autofocus yet';

  @override
  String get focusNoRunYetDetail =>
      'Run autofocus to see the V-curve, the statistics and the focused field.';

  @override
  String get focusNoRunYetConnect =>
      'Connect a focuser, then run autofocus to see the V-curve, the statistics and the focused field.';

  @override
  String get focusBadgeFocused => 'FOCUSED';

  @override
  String get focusBadgeProbe => 'PROBE';

  @override
  String get focusBadgeLive => 'LIVE';

  @override
  String get liveViewFailed => 'Couldn\'t start Live View';

  @override
  String get liveViewStopped => 'Live View stopped.';

  @override
  String get liveViewNoAnswer => 'Your rig does not answer.';

  @override
  String get liveViewStarting => 'Starting Live View…';

  @override
  String liveViewError(String reason) {
    return 'Live View: $reason';
  }

  @override
  String get captureNoServer => 'Not connected to a server.';

  @override
  String get captureTimedOut => 'Capture timed out.';

  @override
  String get viewerNoFrame => 'No frame yet';

  @override
  String get viewerNoFrameHint =>
      'Take One to capture, or start a sequence in the Sequence tab';

  @override
  String exposureExposing(String subject) {
    return 'Exposing · $subject';
  }

  @override
  String exposureDownloading(String subject) {
    return 'Downloading · $subject';
  }

  @override
  String get exposureReadingOut => 'Reading out the sensor…';

  @override
  String get exposureFocusProbe => 'Focus probe';

  @override
  String get exposurePlateSolve => 'Plate solve';

  @override
  String get exposureSeconds => 'Exposure (s)';

  @override
  String get captureTakeOne => 'Take One';

  @override
  String get captureBin => 'Bin';

  @override
  String get captureDownloading => 'Downloading frame…';

  @override
  String get captureReady => 'Frame ready';

  @override
  String captureExposing(String seconds, String percent) {
    return 'Exposing ${seconds}s… $percent%';
  }

  @override
  String captureLeft(String seconds) {
    return '~$seconds s left';
  }

  @override
  String captureReadyIn(String seconds) {
    return 'ready in ~$seconds s';
  }

  @override
  String get captureWriting => 'Writing the FITS and registering…';

  @override
  String captureSoFar(String seconds) {
    return '$seconds s so far';
  }

  @override
  String get focusBadgeLast => 'LAST';

  @override
  String focusFrameAt(String position) {
    return 'at $position';
  }

  @override
  String focusFrameAtHfr(String position, String hfr) {
    return 'at $position · HFR $hfr';
  }

  @override
  String focusFrameNumber(String number) {
    return 'frame $number';
  }

  @override
  String get focusNoFrameFromRun => 'No frame from this run.';

  @override
  String get focusLatestHfr => 'Latest HFR';

  @override
  String get focusProbePosition => 'Probe position';

  @override
  String get focusProgress => 'Progress';

  @override
  String get focusHfrAtFocus => 'HFR at focus';

  @override
  String get focusHfrAtFocusPredicted => 'HFR at focus (predicted)';

  @override
  String get focusProbesKept => 'Probes kept';

  @override
  String focusProbesKeptOf(int kept, int total) {
    return '$kept of $total';
  }

  @override
  String focusProbesKeptOfCoarse(int kept, int total, int coarse) {
    return '$kept of $total (+$coarse coarse)';
  }

  @override
  String get focusStepSizeMeasured => 'auto, from the last V-curve';

  @override
  String get focusStepSizeOptics =>
      'auto, from the focuser step size and optics';

  @override
  String get focusStepSizeDefault => 'auto, first sweep at the profile value';

  @override
  String get focusStepSizeManual => 'manual';

  @override
  String get focusFit => 'Fit';

  @override
  String get focusFitParabolic => 'parabolic';

  @override
  String get focusFitHyperbolic => 'hyperbolic';

  @override
  String get focusFitCalibration => 'calibration';

  @override
  String get focusFitOutside => 'outside the sweep';

  @override
  String get focusPredictedHfr => 'Predicted HFR';

  @override
  String get focusStartToFinal => 'Start → final';

  @override
  String get focusFocuserTemperature => 'Focuser temperature';

  @override
  String get focusModeTrigger => 'Mode · trigger';

  @override
  String get focusModeClassic => 'classic';

  @override
  String get focusTriggerSequence => 'sequence';

  @override
  String get focusTriggerOffsets => 'offset calibration';

  @override
  String get focusDuration => 'Duration';

  @override
  String focusDurationMinutes(String minutes, String seconds) {
    return '${minutes}m ${seconds}s';
  }

  @override
  String get focusStarted => 'Started';

  @override
  String get focusMeasuredStars => 'Measured stars';

  @override
  String get focusToolManual => 'Focus by hand';

  @override
  String get focusToolOffsets => 'Filter offsets';

  @override
  String get focusToolsHeading => 'Tools';

  @override
  String get focusToolManualStatus => 'Not started';

  @override
  String focusToolOffsetsToMeasure(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count to measure',
      one: '1 to measure',
    );
    return '$_temp0';
  }

  @override
  String get focusToolOffsetsAllMeasured => 'All measured';

  @override
  String get focusToolOffsetsNoWheel => 'No filter wheel';

  @override
  String get focusBackToAutofocus => 'Back to Autofocus';

  @override
  String get bahtinovInFocusMaskOff => 'In focus · mask off';

  @override
  String get bahtinovMaskOff => 'Mask off';

  @override
  String get bahtinovCameraError => 'Stopped by a camera error';

  @override
  String get bahtinovWaitingFirst => 'Waiting for the first frame';

  @override
  String bahtinovInFocusPx(String px) {
    return 'In focus · $px px';
  }

  @override
  String bahtinovHintPx(String hint, String px) {
    return '$hint · $px px from focus';
  }

  @override
  String bahtinovStoppedLast(String px) {
    return 'Stopped · last $px px from focus';
  }

  @override
  String get bahtinovFitMask => 'Fit the mask, then Start';

  @override
  String get bahtinovFitMaskDetail =>
      'Put the Bahtinov mask over the front of the telescope and point at a bright star. Ara uses the brightest star in the frame.';

  @override
  String get bahtinovWaiting => 'Waiting';

  @override
  String get bahtinovWaitingDetail => 'The first frame is on its way.';

  @override
  String get bahtinovNoStar => 'No star';

  @override
  String get bahtinovNoStarDetail =>
      'Point at a bright star, or lengthen the exposure.';

  @override
  String get bahtinovNearEdge => 'Star at the edge';

  @override
  String get bahtinovNearEdgeDetail =>
      'Center the star so its spikes fit in the frame.';

  @override
  String get bahtinovNoSpikes => 'No spikes';

  @override
  String get bahtinovNoSpikesDetail =>
      'Fit the mask over the front of the telescope. Far out of focus? Turn until the star shrinks and spikes appear.';

  @override
  String get bahtinovInFocus => 'In focus';

  @override
  String bahtinovInFocusZoneDetail(String um) {
    return 'The middle spike is centered, inside the ±$um µm focus zone. Lock the focuser, then Finish.';
  }

  @override
  String get bahtinovInFocusDetail =>
      'The middle spike is centered. Lock the focuser, then Finish.';

  @override
  String get bahtinovMakeMove => 'Make a move';

  @override
  String get bahtinovMakeMoveDetail =>
      'Turn the focuser a little either way, then watch the number.';

  @override
  String get bahtinovGoBack => 'Go back';

  @override
  String bahtinovPassedDetail(String size) {
    return 'You passed focus. Turn back about $size your last move.';
  }

  @override
  String get bahtinovKeepGoing => 'Keep going';

  @override
  String bahtinovKeepGoingDetail(String size) {
    return 'Same way — about $size your last move again.';
  }

  @override
  String get bahtinovWrongWayDetail =>
      'Wrong way — turn back past where you started.';

  @override
  String get bahtinovMoveQuarter => 'a quarter of';

  @override
  String get bahtinovMoveThird => 'a third of';

  @override
  String get bahtinovMoveHalf => 'half';

  @override
  String get bahtinovMoveThreeQuarters => 'three quarters of';

  @override
  String get bahtinovMoveSame => 'the same as';

  @override
  String get bahtinovMoveOneAndHalf => '1½×';

  @override
  String get bahtinovMoveTwice => 'twice';

  @override
  String get bahtinovMoveSeveral => 'several times';

  @override
  String get bahtinovPxFromFocus => 'px from focus';

  @override
  String get bahtinovTapStar => 'Tap a star to zoom in on it';

  @override
  String get bahtinovWholeFrame => 'Whole frame';

  @override
  String get bahtinovZoom => 'Zoom';

  @override
  String get bahtinovFinish => 'Finish';

  @override
  String get bahtinovMaskQuestion => 'Take the Bahtinov mask off';

  @override
  String get bahtinovMaskQuestionDetail =>
      'Take the mask off the front of the telescope before you image. Left on, it puts spikes on every star and costs light.';

  @override
  String get bahtinovNotYet => 'Not yet';

  @override
  String get bahtinovMaskRemoved => 'Mask removed';

  @override
  String get bahtinovRemoveMask => 'Remove the Bahtinov mask';

  @override
  String get bahtinovManualFocuser => 'Manual focuser';

  @override
  String bahtinovFrameLength(String exposure) {
    return '$exposure frames';
  }

  @override
  String get bahtinovAutofocusRunning =>
      'An autofocus run has the camera. Wait for it to finish, or cancel it on the Autofocus side.';

  @override
  String get bahtinovFinishedInFocus =>
      'Focused with the Bahtinov mask, and the mask is off. Lock the focuser.';

  @override
  String get bahtinovFinishedNotInFocus =>
      'The mask is off. The readout never reached the focus zone — start again to check focus.';

  @override
  String bahtinovZoneNoOptics(String px) {
    return 'Until the optics are set (Settings → Imaging → Optics), in focus means within $px px.';
  }

  @override
  String get bahtinovStartDetail =>
      'Put the Bahtinov mask over the front of the telescope and point at a bright star. Ara uses the brightest star in the frame and shows how far the middle spike sits from the center of the X.';

  @override
  String bahtinovPeakAdu(String peak) {
    return 'peak $peak';
  }

  @override
  String get bahtinovSpikeOffset => 'SPIKE OFFSET';

  @override
  String bahtinovUmFromFocus(String um) {
    return '≈ $um µm from focus';
  }

  @override
  String get bahtinovBest => 'Best';

  @override
  String get bahtinovZone => 'Zone';

  @override
  String get bahtinovFrameWaiting => 'Waiting for the first frame…';

  @override
  String get bahtinovXSpikes => 'X spikes';

  @override
  String get bahtinovCenterSpike => 'Center spike';

  @override
  String get bahtinovTrendEmpty =>
      'The offset trend appears after the first measured frames.';

  @override
  String get bahtinovTrendOffset => 'offset (px)';

  @override
  String get bahtinovTrendFrames => 'frames · green band = critical focus zone';

  @override
  String get bahtinovExposure => 'Exposure';

  @override
  String get focusStartBahtinov => 'Start the Bahtinov readout';

  @override
  String get focusStopBahtinov => 'Stop the Bahtinov readout';

  @override
  String get focusTapShutter => 'Tap the shutter to start Autofocus';

  @override
  String get focusTapShutterBahtinov =>
      'Tap the shutter to start the Bahtinov readout';

  @override
  String get focusTapShutterOffsets =>
      'Tap the shutter to calibrate the focus offsets';

  @override
  String get focusTapShutterGuide =>
      'Tap the shutter to start the guide camera\'s live focus';

  @override
  String focusWeakFitShort(String r2) {
    return 'Weak curve fit (R² $r2): run again if the sky has settled.';
  }

  @override
  String get guideFocusStarting => 'Starting…';

  @override
  String get guideFocusNoStarsMeasured => 'Live · no stars measured';

  @override
  String guideFocusLive(String hfr) {
    return 'Live · HFR $hfr';
  }

  @override
  String guideFocusLiveInFocus(String hfr) {
    return 'Live · HFR $hfr — in focus';
  }

  @override
  String guideFocusLiveBest(String hfr) {
    return 'Live · HFR $hfr — best so far';
  }

  @override
  String get guideFocusStoppedError => 'Stopped on an error';

  @override
  String get guideFocusHeld => 'In focus — held, stopped';

  @override
  String guideFocusHeldBest(String hfr) {
    return 'In focus — held, stopped · best HFR $hfr';
  }

  @override
  String guideFocusInFocusBest(String hfr) {
    return 'In focus · best HFR $hfr';
  }

  @override
  String get guideFocusStopped => 'Stopped';

  @override
  String guideFocusStoppedBest(String hfr) {
    return 'Stopped · best HFR $hfr';
  }

  @override
  String get guideFocusWaitingMain => 'Waiting for the main telescope';

  @override
  String get guideFocusNotReady => 'Not ready';

  @override
  String get guideFocusReady => 'Ready to focus';

  @override
  String get guideFocusConnectGuider =>
      'Connect the guider first — the frames come through it.';

  @override
  String get guideFocusStopGuider =>
      'Stop the guider first; it owns its camera while it is looping, guiding, calibrating or paused.';

  @override
  String get guideFocusNoStars => 'No stars';

  @override
  String get guideFocusNoStarsDetail =>
      'Point at a star field or lengthen the exposure. Far out of focus? Make big moves until stars appear.';

  @override
  String get guideFocusBigMoves => 'big moves';

  @override
  String get guideFocusSmallMoves => 'small moves';

  @override
  String guideFocusInFocusDetail(String target) {
    return 'Stars are as tight as this camera resolves (in focus ≤ $target px). Lock the focuser.';
  }

  @override
  String get guideFocusSharpest => 'Sharpest so far';

  @override
  String get guideFocusSharpestDetail =>
      'Hold here, or nudge a touch either way to confirm.';

  @override
  String guideFocusMakeMoveDetail(String size) {
    return 'In or out, $size — then watch which way the number goes.';
  }

  @override
  String guideFocusKeepGoingDetail(String size) {
    return 'Same way you just moved — $size.';
  }

  @override
  String guideFocusGoBackDetail(String size) {
    return 'The other way from your last move — $size.';
  }

  @override
  String get guideFocusHolding => 'Holding';

  @override
  String get guideFocusHoldingFar =>
      'Still well off focus — make a bigger move and watch the number.';

  @override
  String get guideFocusHoldingNear => 'Try a small move either way.';

  @override
  String get focusGuide => 'Guide';

  @override
  String get focusGuideScope =>
      'Guide scope: turn its focuser, or slide the camera in the draw tube, in small moves and watch the number fall.';

  @override
  String get focusGuideOag =>
      'Off-axis guider: it shares the main scope\'s focus. Turn the OAG\'s helical focuser in small moves and watch the number fall.';

  @override
  String get focusGuideMainFirst =>
      'Focus the main telescope first: an off-axis guider sees the same focal plane, so its HFR only means something once the main scope is in focus.';

  @override
  String get focusAlreadyInFocus => 'Already in focus';

  @override
  String get guideFocusStart => 'Start live focus';

  @override
  String get guideFocusScope =>
      'Guide scope — slide the camera in its draw tube, or turn the focuser, in small moves and watch the number fall.';

  @override
  String get guideFocusOag =>
      'Off-axis guider — it shares the main scope\'s focus. Turn the OAG\'s helical focuser in small moves and watch the number fall.';

  @override
  String get guideFocusMainFirst =>
      'Focus the main telescope first — an off-axis guider sees the same focal plane, so its HFR only means something once the main scope is in focus.';

  @override
  String get guideFocusAssistant => 'Guiding Assistant…';

  @override
  String get guideFocusNoneYet => 'No live focus yet';

  @override
  String get guideFocusNoneYetDetail =>
      'Start live focus to see the guide camera, its HFR and the trend while you turn the focuser.';

  @override
  String get guideFocusFrameWaiting => 'Waiting for the first guide frame…';

  @override
  String guideFocusBestSoFar(String hfr) {
    return 'px · best so far $hfr';
  }

  @override
  String focusInFocusWithin(String limit) {
    return 'in focus ≤ $limit';
  }

  @override
  String get focusPeak => 'Peak';

  @override
  String get focusFrames => 'Frames';

  @override
  String get focusStartGuide => 'Start the guide camera\'s live focus';

  @override
  String get focusStopGuide => 'Stop the guide camera\'s live focus';

  @override
  String get previewGuideLoopStart => 'Loop the guide camera\'s frames';

  @override
  String get previewGuideLoopStop => 'Stop the guide camera\'s frames';

  @override
  String get focusScopeMain => 'Main';

  @override
  String get focusScopeGuide => 'Guide';

  @override
  String get preflightNextFocus => 'Next: Focus';

  @override
  String get preflightNextPolarAlign => 'Next: Polar align';

  @override
  String get preflightStartImaging => 'Start imaging';

  @override
  String get preflightImagingStartsAfter =>
      'Imaging starts after focus and polar alignment.';

  @override
  String get preflightDoneStartImaging => 'Done · Start imaging';

  @override
  String get shellGuideFocalLength => 'Guide scope focal length';

  @override
  String get shellGuidePixelSize => 'Guide camera pixel size';

  @override
  String get shellMainSensor => 'Main camera sensor';

  @override
  String get shellMainPixelSize => 'Main camera pixel size';

  @override
  String get shellFromMainCamera => 'Filled in when the main camera connects';

  @override
  String get searchWordsGuideScope =>
      'guide scope guider camera pixel focal polar';

  @override
  String get shellModeGuide => 'Guider';

  @override
  String get preflightGuidingWithImaging =>
      'Guiding starts by itself when imaging starts.';

  @override
  String get preflightNextGuide => 'Next: Guide';

  @override
  String get guideStart => 'Start guiding';

  @override
  String get guideStop => 'Stop guiding';

  @override
  String get guideActionStart => 'start guiding';

  @override
  String get guideTapShutter =>
      'Tap the shutter to start guiding. It calibrates first when needed.';

  @override
  String get guideTapShutterShort => 'Tap the shutter to start guiding';

  @override
  String get guideConnectFirst =>
      'Connect Camera (Guide) in Settings › Devices.';

  @override
  String get deviceGuiderCamera => 'Camera (Guide)';

  @override
  String get shellNoDevices => 'No devices connected';

  @override
  String get guideStarting => 'Starting…';

  @override
  String get guideStopping => 'Stopping…';

  @override
  String guideStopRefused(String state) {
    return 'The guider didn\'t stop: it is still $state. Try Stop again.';
  }

  @override
  String guideStartFailed(String reason) {
    return 'Guiding didn\'t start: $reason.';
  }

  @override
  String get guideStartFailedNoReason =>
      'Guiding didn\'t start. See the Guider log for why.';

  @override
  String get guideAggressiveness => 'Aggressiveness';

  @override
  String get guideAxisRa => 'RA';

  @override
  String get guideAxisDec => 'Dec';

  @override
  String get guideRaAggressiveness => 'RA aggressiveness';

  @override
  String get guideDecAggressiveness => 'Dec aggressiveness';

  @override
  String get guidingStripGuide => 'Guide';

  @override
  String guidingStripGuideFailed(String reason) {
    return 'Guide failed: $reason';
  }

  @override
  String get guideTabGuide => 'Guide';

  @override
  String get guideTabTuning => 'Tuning';

  @override
  String get guideTabTools => 'Tools';

  @override
  String get guideMinimumMove => 'Minimum move · goes to the Guider now';

  @override
  String get guideSettle => 'Settle after each dither';

  @override
  String get guideSettleWithin => 'Within';

  @override
  String get guideSettleFor => 'For';

  @override
  String get guideSettleGiveUp => 'Give up after';

  @override
  String get guideRecalibrateNow => 'Recalibrate now';

  @override
  String get guideRunAssistant => 'Run Guiding Assistant';

  @override
  String get guideStopAssistant => 'Stop Guiding Assistant';

  @override
  String guideAssistantApply(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Apply $count suggestions',
      one: 'Apply 1 suggestion',
    );
    return '$_temp0';
  }

  @override
  String get guideStopPlanFirst => 'Stop the plan to use these.';

  @override
  String get guideStopGuidingFirst => 'Stop guiding to use these.';

  @override
  String get guideTabsGroup => 'Guider page';

  @override
  String get guideMinimumMoveName => 'Minimum move';

  @override
  String get guideStopLoopFirst => 'Stop the guide loop to recalibrate.';

  @override
  String get guideAssistantCalibrateFirst =>
      'Calibrate first: press Recalibrate, then run the Guiding Assistant.';

  @override
  String get guideAssistantNoStar =>
      'The guider found no star to measure. Check the guide camera, then try again.';

  @override
  String get focusNudgePlanRunning => 'Stop the plan to move the focuser.';

  @override
  String get focusNudgeAutofocusRunning =>
      'Autofocus has the focuser. Wait for it to finish, or cancel it.';

  @override
  String get guideAssistantFailedNoReason => 'the guider gave no reason';

  @override
  String get guideToolRecalibrate => 'Recalibrate';

  @override
  String get guideToolCalibration => 'Calibration';

  @override
  String get guideToolCalibrationWhat =>
      'Measures again how the mount moves the guide star. Redo it after turning the camera or moving far in Dec.';

  @override
  String guideToolCalibratedAt(String dec) {
    return 'Calibrated at Dec $dec';
  }

  @override
  String get guideToolCalibrated => 'Calibrated';

  @override
  String get guideToolNotCalibrated =>
      'Not calibrated. The next start calibrates first.';

  @override
  String get guideToolAssistant => 'Guiding Assistant';

  @override
  String get guideToolAssistantWhat =>
      'Watches the star drift with guiding off, then suggests settings for this mount and sky.';

  @override
  String get guideToolRun => 'Run';

  @override
  String get guideToolRunAgain => 'Run again';

  @override
  String get guideToolStop => 'Stop';

  @override
  String get guideToolNotRun => 'Not run yet';

  @override
  String get guideToolMeasuring => 'Measuring drift…';

  @override
  String get guideCalibrationWaiting => 'Waiting for the first step…';

  @override
  String guideCalibrationPlot(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Calibration plot, $count steps',
      one: 'Calibration plot, 1 step',
    );
    return '$_temp0';
  }

  @override
  String get guideCalibrationKeyRa => 'RA (W/E)';

  @override
  String get guideCalibrationKeyDec => 'Dec (N/S)';

  @override
  String guideAssistantLeft(String time) {
    return '$time left';
  }

  @override
  String guideToolDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Done. $count suggestions to apply.',
      one: 'Done. 1 suggestion to apply.',
      zero: 'Done. Nothing to apply.',
    );
    return '$_temp0';
  }

  @override
  String get guideTipFocusGuideCamera =>
      'Guide camera looks out of focus: adjust the guide scope\'s focus for smaller stars.';

  @override
  String get guideTipBrighterStar =>
      'Guide star was faint: pick a brighter star or use a longer guide exposure.';

  @override
  String get guideTipPolarAlign =>
      'Polar alignment could be better: run Polar Align for steadier guiding.';

  @override
  String guideTipPolarAlignMeasured(String measured) {
    return 'Guiding measured a polar error of $measured: run Polar Align for steadier guiding.';
  }

  @override
  String guideTipPolarAlignMuchMore(String measured, String align) {
    return 'Guiding measured a polar error of $measured, but Polar Align said $align. Check that the guide scope, the camera and their cables are tight, then run Polar Align again.';
  }

  @override
  String guideTipPolarAtLeast(String value) {
    return 'at least $value';
  }

  @override
  String guideTipPolarAbout(String value) {
    return 'about $value';
  }

  @override
  String get guideTipRecalibrate =>
      'The last guider calibration had a problem: recalibrate the guider.';

  @override
  String get guideTipBinGuideCamera =>
      'Guide camera pixels are very small for this guide scope: try binning the guide camera.';

  @override
  String guideToolFailed(String reason) {
    return 'Last run failed: $reason';
  }

  @override
  String get guideToolCalibrateFirst =>
      'Calibrate first: it needs a calibration to measure against.';

  @override
  String get guideSuggestExposure => 'Guide exposure';

  @override
  String get guideSuggestMinMoveRa => 'RA minimum move';

  @override
  String get guideSuggestMinMoveDec => 'Dec minimum move';

  @override
  String get guideSuggestDecBacklash => 'Dec backlash compensation';

  @override
  String get guideSuggestDecAlgorithm => 'Dec algorithm';

  @override
  String get focusNudgeIn => 'Nudge in';

  @override
  String get focusNudgeOut => 'Nudge out';

  @override
  String get focusNudgeStop => 'Stop';

  @override
  String focusNudgeSteps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count steps',
      one: '1 step',
    );
    return '$_temp0';
  }

  @override
  String get focusMoveFailed => 'Couldn\'t move the focuser';

  @override
  String get focusCalibrationSection => 'Calibration';

  @override
  String get focusCalibrationReset => 'Reset focus calibration';

  @override
  String get focusCalibrationResetHint =>
      'The next autofocus runs a full sweep and calibrates again.';

  @override
  String get focusCalibrationResetAsk => 'Reset the focus calibration?';

  @override
  String get focusCalibrationResetCancel => 'Keep it';

  @override
  String get focusCalibrationResetConfirm => 'Reset';

  @override
  String get focusCalibrationResetDone => 'Focus calibration reset.';

  @override
  String get focusCalibrationResetAction => 'reset the focus calibration';

  @override
  String get guideDecMode => 'Dec guide mode';

  @override
  String get guideDecAuto => 'Auto';

  @override
  String get guideDecNorth => 'North';

  @override
  String get guideDecSouth => 'South';

  @override
  String get guideExposureOwn => 'The guider\'s own';

  @override
  String get focusNeedsFocuser =>
      'Connect a focuser to autofocus, or focus by hand on Manual.';

  @override
  String get shellMainCameraBusy =>
      'The main camera is busy: wait for its frame, or stop it.';

  @override
  String get albumTitle => 'Sky Album';

  @override
  String get albumBookMessier => 'Messier';

  @override
  String get albumBookCaldwell => 'Caldwell';

  @override
  String get albumBookRcw => 'RCW';

  @override
  String get albumBookNgc => 'NGC';

  @override
  String get albumBookIc => 'IC';

  @override
  String get albumBookSharpless => 'Sharpless (Sh2)';

  @override
  String get dsoTypeGalaxy => 'Galaxy';

  @override
  String get dsoTypeGalaxyPair => 'Galaxy pair';

  @override
  String get dsoTypeGalaxyTriplet => 'Galaxy triplet';

  @override
  String get dsoTypeGalaxyGroup => 'Galaxy group';

  @override
  String get dsoTypeNebula => 'Nebula';

  @override
  String get dsoTypeEmissionNebula => 'Emission nebula';

  @override
  String get dsoTypeReflectionNebula => 'Reflection nebula';

  @override
  String get dsoTypePlanetaryNebula => 'Planetary nebula';

  @override
  String get dsoTypeSupernovaRemnant => 'Supernova remnant';

  @override
  String get dsoTypeCluster => 'Cluster';

  @override
  String get dsoTypeOpenCluster => 'Open cluster';

  @override
  String get dsoTypeGlobularCluster => 'Globular cluster';

  @override
  String get dsoTypeClusterNebula => 'Cluster + nebula';

  @override
  String get dsoTypeObject => 'Object';

  @override
  String get albumCatalogs => 'Catalogs';

  @override
  String albumBookCount(String book, int collected) {
    return '$book · $collected';
  }

  @override
  String albumCollected(int collected, int total) {
    return '$collected / $total collected';
  }

  @override
  String get albumTierBronze => 'Bronze';

  @override
  String get albumTierSilver => 'Silver';

  @override
  String get albumTierGold => 'Gold';

  @override
  String albumTierCount(String tier, int count) {
    return '$tier $count';
  }

  @override
  String get albumEmpty => 'Image a target to collect your first card';

  @override
  String albumShelfTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count missing cards well placed tonight',
      one: '1 missing card well placed tonight',
    );
    return '$_temp0';
  }

  @override
  String get albumNotCollected => 'Not collected yet';

  @override
  String albumSetNumber(int number, int total) {
    return '$number / $total';
  }

  @override
  String get albumNight => 'Night';

  @override
  String get albumLights => 'Lights';

  @override
  String get albumSub => 'Sub';

  @override
  String get albumHours => 'Hours';

  @override
  String albumNightsTotal(int nights) {
    String _temp0 = intl.Intl.pluralLogic(
      nights,
      locale: localeName,
      other: '$nights nights',
      one: '1 night',
    );
    return 'Total · $_temp0';
  }

  @override
  String get albumDidYouKnow => 'Did you know?';

  @override
  String albumArtCredit(String credit) {
    return 'Art (cropped): $credit';
  }

  @override
  String get albumArtCreditOpenFailed => 'Couldn\'t open the license page';

  @override
  String get shellAlbum => 'Sky Album';

  @override
  String get albumImageThis => 'Image this target';

  @override
  String get albumAddTime => 'Add more time';

  @override
  String albumLoadFailed(String reason) {
    return 'Couldn\'t load the album: $reason';
  }

  @override
  String get albumNoServer => 'Connect to a rig to fill the album';

  @override
  String albumCardSemantics(String label, String name, String state) {
    return '$label $name, $state';
  }

  @override
  String get albumFilterAll => 'All';

  @override
  String get albumFilterCollected => 'Collected';

  @override
  String get albumFilterMissing => 'Missing';

  @override
  String albumNewCards(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count new cards',
      one: '1 new card',
    );
    return '$_temp0';
  }

  @override
  String albumTiersUp(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tiers up',
      one: '1 tier up',
    );
    return '$_temp0';
  }

  @override
  String get albumCardNew => 'new';

  @override
  String get albumCardTierUp => 'up a tier';

  @override
  String albumSinceLastVisit(String changes) {
    return '$changes since your last visit';
  }

  @override
  String get wizardGuideCameraIsMainCamera =>
      'The Main Camera can\'t also be the Guide Camera. Guiding needs a separate Guide Camera, because two programs on one sensor break guiding. Pick another camera, or choose None.';

  @override
  String get guiderNoCameraWarning =>
      'No guide camera picked. A new guider has no camera of its own, so guiding, guide-camera focus and polar alignment fail until you pick one. Pick \"None\" if this rig has no guide camera.';

  @override
  String get wizardDarksSkippedPushFailed =>
      'Dark-library build skipped: the guider didn\'t take the new profile. Build it from the Guider panel once the profile push succeeds.';

  @override
  String get shellStorageSavedTo => 'Frames are saved to';

  @override
  String get shellStorageInternal => 'Internal storage';

  @override
  String shellStorageFreeOf(String free, String total) {
    return '$free free of $total';
  }

  @override
  String get shellStorageNotPlugged =>
      'No disk is plugged in. Frames can\'t be saved.';

  @override
  String get shellStorageUnreadable =>
      'Couldn\'t read the rig\'s storage. Frames can\'t be saved.';

  @override
  String get shellStorageFull => 'The disk is full. Frames can\'t be saved.';

  @override
  String get shellStorageChoose => 'Choose disk';

  @override
  String get shellStorageEject => 'Eject';

  @override
  String get shellStorageCheck => 'Check disk';

  @override
  String get searchSettingStorage => 'Storage';

  @override
  String get searchWordsStorage => 'disk drive frames save space eject usb';

  @override
  String get coolingFan => 'Cooling fan';

  @override
  String get coolingFanNone => 'None';

  @override
  String get coolingFanNotConnected => 'Chosen fan (not connected)';

  @override
  String get coolingFanChosenNote =>
      'This fan starts with the cooler and cannot be turned off while the camera is cooling.';

  @override
  String get coolingFanNoneNote =>
      'No fan is chosen, so Ara does not run a fan with the cooler.';

  @override
  String get coolingFanCouldntSave => 'Couldn\'t save the cooling fan';

  @override
  String get coolingFanAsk =>
      'Choose your camera\'s cooling fan so it runs with the cooler.';

  @override
  String get coolingFanAskFullUi =>
      'Choose your camera\'s cooling fan in Settings › Camera so it runs with the cooler.';

  @override
  String get cameraPanelSensorType => 'Sensor type';

  @override
  String cameraPanelColor(String pattern) {
    return 'Color ($pattern)';
  }

  @override
  String get cameraPanelMono => 'Mono';

  @override
  String get cameraPanelGainRange => 'Gain range';

  @override
  String get cameraPanelOffsetRange => 'Offset range';

  @override
  String get cameraPanelMaxBinning => 'Max binning';

  @override
  String get cameraPanelReadoutMode => 'Readout mode';

  @override
  String get coolerNotSupported => 'Does not support cooling';

  @override
  String get coolerTargetHeader => 'Cooling target';

  @override
  String get coolerTargetLabel => 'Target temperature (°C)';

  @override
  String get coolerCustom => 'Custom (°C)';

  @override
  String get coolerSet => 'Set';

  @override
  String get coolerHeader => 'Cooling';

  @override
  String get coolerPower => 'Cooler power';

  @override
  String get coolerCoolingTo => 'Cooling to';

  @override
  String get coolerEnterTarget => 'Enter a target temperature.';

  @override
  String get coolingFanNeeded => 'Cooling fan (needed while cooling)';

  @override
  String get coolingFanBusy => 'Another switch action is in progress.';

  @override
  String get coolingFanChoose => 'Choose';

  @override
  String get coolingFanNotNow => 'Not now';

  @override
  String get planFlats => 'Flats';

  @override
  String get planFlatsNone => 'None';

  @override
  String get shellStorageReading => 'Checking the disk…';

  @override
  String get shellStorageUnknownDisk => 'Unknown disk';

  @override
  String get storageDiskChooseTitle => 'Choose a disk for your frames';

  @override
  String get storageDiskRescan => 'Rescan';

  @override
  String get storageDiskUse => 'Use Disk';

  @override
  String get storageDiskEraseUse => 'Erase and Use Disk';

  @override
  String get storageDiskNoneFound =>
      'No external disks found.\n\nConnect a USB drive or SSD to the server, then Rescan.';

  @override
  String get storageDiskInUse => 'In use';

  @override
  String get storageDiskEraseChange => 'Erase and change format';

  @override
  String storageDiskEraseChangeNote(String fileSystem) {
    return 'This disk already works as a store ($fileSystem). Turn this on only to reformat it — everything on it will be lost.';
  }

  @override
  String get storageDiskMustErase => 'This disk must be erased';

  @override
  String get storageDiskMustEraseNote =>
      'ARA saves frames in a format this disk doesn\'t use, so it has to be erased first. Everything on it will be lost.';

  @override
  String get storageDiskExfat => 'exFAT — take the drive with you';

  @override
  String get storageDiskExfatNote =>
      'Plugs straight into Windows and Mac at home. After a power cut, run Check disk.';

  @override
  String get storageDiskExt4 => 'ext4 — drive lives on the rig';

  @override
  String get storageDiskExt4Note =>
      'Journaled (self-healing after power cuts). Readable on Linux computers; Windows and Mac can\'t read it — frames arrive there via the backup mirror.';

  @override
  String storageDiskTypeLabel(String label) {
    return 'Type “$label” to confirm:';
  }

  @override
  String get storageDiskTypeErase =>
      'This disk has no label — type ERASE to confirm:';

  @override
  String get storageDiskErasing => 'Erasing and connecting the disk…';

  @override
  String get storageDiskConnecting => 'Connecting the disk…';

  @override
  String storageDiskNowUsed(String name) {
    return '$name is now used for frames.';
  }

  @override
  String get storageDiskReadAction => 'read the server\'s disks';

  @override
  String get storageConfigureNotExt4 =>
      'This disk needs to be erased before ARA can use it.';

  @override
  String get storageConfigureLabelMismatch =>
      'The disk changed since the list was loaded. Rescan and try again.';

  @override
  String get storageConfigurePreviousBusy =>
      'The disk frames are saved to now is in use, so ARA can\'t switch away from it. Close anything reading it, then try again.';

  @override
  String get storageConfigureBusy =>
      'The disk is in use. Close anything reading it, then try again.';

  @override
  String get storageConfigureSystemDisk =>
      'That disk holds the server\'s operating system and can\'t be used.';

  @override
  String get storageConfigureDisconnected =>
      'The disk disconnected. Reconnect it and rescan.';

  @override
  String get storageConfigureHelperMissing =>
      'The server is missing part of its installation. Reinstall openastroara-server.';

  @override
  String get storageConfigureMkfsFailed =>
      'Erasing the disk failed. See the server log for details.';

  @override
  String get storageConfigureMountFailed =>
      'The disk was prepared but could not be connected.';

  @override
  String get storageDiskContentsChecking => 'Checking what is on this disk…';

  @override
  String storageDiskContentsFrames(int count, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'This disk holds $count frames. The newest is from $date.',
      one: 'This disk holds 1 frame, from $date.',
    );
    return '$_temp0';
  }

  @override
  String storageDiskContentsFramesUndated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'This disk holds $count frames.',
      one: 'This disk holds 1 frame.',
    );
    return '$_temp0';
  }

  @override
  String get storageDiskContentsReadFailed =>
      'ARA couldn\'t read what is on this disk. Erasing it loses everything on it.';

  @override
  String get storageDiskContentsNone => 'There are no frames on this disk.';

  @override
  String storageDiskContentsNotCopied(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count frames have not been copied to another disk by ARA.',
      one: '1 frame has not been copied to another disk by ARA.',
    );
    return '$_temp0';
  }

  @override
  String get storageDiskContentsUnknown =>
      'ARA can\'t see what is on this disk while it isn\'t connected. Erasing it loses everything on it.';

  @override
  String get storageConfigureExfatUnsupported =>
      'This server can\'t read exFAT drives. Erase the drive as ext4 and ARA can use it.';

  @override
  String get storageInternalBit => 'internal disk';

  @override
  String storageInternalUnusable(String reason) {
    return 'can\'t be used ($reason): Ara never erases the internal disk';
  }

  @override
  String get storageInternalNote =>
      'This is the server\'s internal disk. Ara never erases it.';

  @override
  String get storageInternalAskTitle => 'Save frames to internal storage?';

  @override
  String get storageInternalAskBody =>
      'The server runs from this disk, so saving frames to it all night is unusual.';

  @override
  String get storageInternalAskUnknown =>
      'Ara can\'t tell what kind of disk this is, so it treats it as an SD card.';

  @override
  String get storageInternalUse => 'Use Anyway';

  @override
  String get storageInternalNow =>
      'Frames are going to the server\'s internal storage.';

  @override
  String get storageInternalWear =>
      'Sustained imaging wears out SD cards — choose an external drive and it will be reconnected automatically after every restart.';

  @override
  String storageConfigureFailed(String name) {
    return 'Could not use $name.';
  }

  @override
  String get storageCheckTitle => 'Check the store drive?';

  @override
  String get storageCheckBody =>
      'The drive is briefly taken offline while its filesystem is verified and repaired if needed. Takes seconds to a couple of minutes; capture must be idle.';

  @override
  String get storageNoDriveEject => 'No store drive to eject.';

  @override
  String get storageNoDriveCheck =>
      'No store drive to check — connect one first.';

  @override
  String deviceChooserTitle(String type) {
    return 'Choose $type';
  }

  @override
  String get deviceChooserRescan => 'Re-scan';

  @override
  String get deviceChooserManualWheel =>
      'No driver: you swap filters by hand and Ara asks for each one';

  @override
  String get deviceChooserNoneTitle => 'No devices found';

  @override
  String get deviceChooserNoneBody =>
      'No Alpaca responder answered on Ara\'s subnet — most often AlpacaBridge (ARA\'s equipment hub) is not installed or its service is stopped. On Ara host, check:';

  @override
  String get deviceChooserOtherHost =>
      'A driver on another host must be reachable from Ara\'s subnet (UDP 32227).';

  @override
  String get deviceChooserFailed => 'Discovery failed';

  @override
  String get deviceChooserRetry => 'Retry';

  @override
  String get equipmentConnectingChip => 'Connecting';

  @override
  String get equipmentErrorChip => 'Error';

  @override
  String get equipmentBusy =>
      'Another connect/disconnect is still in progress.';

  @override
  String equipmentUnread(String device, String reason) {
    return 'Couldn\'t read the $device: $reason';
  }

  @override
  String get equipmentOffline =>
      'Server disconnected — device status is unavailable until the connection is restored.';

  @override
  String equipmentNonePrevious(String device) {
    return 'No previous $device to reconnect — use Connect… first.';
  }

  @override
  String get equipmentCancelConnecting => 'Cancel connecting';

  @override
  String equipmentRemoveTip(String device) {
    return 'Remove this $device';
  }

  @override
  String get equipmentNotConnected => 'Not connected.';

  @override
  String equipmentRemoveBody(String device) {
    return 'The $device is dropped and will no longer auto-connect on boot. Connect it again any time via Connect….';
  }

  @override
  String equipmentRemoveOld(String device) {
    return 'The server could not remove this $device — it may need updating.';
  }

  @override
  String get equipmentActionReconnect => 'reconnect';

  @override
  String get equipmentActionDisconnect => 'disconnect';

  @override
  String get equipmentActionRemove => 'remove';

  @override
  String get switchesTitle => 'Connected switches';

  @override
  String get switchesOffline =>
      'Server disconnected — switch status is unavailable until the connection is restored.';

  @override
  String switchesUnread(String reason) {
    return 'Couldn\'t read the switch list: $reason';
  }

  @override
  String get switchesNonePrevious =>
      'No previous switches to reconnect — use “Add switch” first.';

  @override
  String get switchesActionReconnect => 'reconnect switches';

  @override
  String switchesActionConnectOne(String name) {
    return 'connect $name';
  }

  @override
  String switchUnnamed(int number) {
    return 'Switch $number';
  }

  @override
  String switchNumber(int number) {
    return 'device #$number';
  }

  @override
  String get switchUnavailable => 'Unavailable';

  @override
  String get switchReadings => 'Readings';

  @override
  String get switchAttached => 'Attached';

  @override
  String get switchAbsent => 'Absent';

  @override
  String get switchAlwaysOn => 'Always on';

  @override
  String get switchOutput => 'Output';

  @override
  String get switchMode => 'Mode';

  @override
  String get switchRemoveTip => 'Remove this switch';

  @override
  String get switchNoPorts => 'No ports reported by this switch.';

  @override
  String get switchPortsLater => 'Ports appear once the switch is connected.';

  @override
  String get switchNotSent => 'The switch change wasn\'t sent — try again.';

  @override
  String switchActionSet(String port) {
    return 'set $port';
  }

  @override
  String equipmentRemoveTitle(String name) {
    return 'Remove $name?';
  }

  @override
  String get equipmentConnect => 'Connect…';

  @override
  String equipmentTypeWord(String device) {
    String _temp0 = intl.Intl.selectLogic(device, {
      'camera': 'camera',
      'mount': 'mount',
      'focuser': 'focuser',
      'filterWheel': 'filter wheel',
      'rotator': 'rotator',
      'flatPanel': 'flat panel',
      'dome': 'dome',
      'weather': 'weather station',
      'safetyMonitor': 'safety monitor',
      'switchDevice': 'switch',
      'other': 'device',
    });
    return '$_temp0';
  }

  @override
  String equipmentChipName(String device) {
    String _temp0 = intl.Intl.selectLogic(device, {
      'camera': 'Camera',
      'mount': 'Mount',
      'guider': 'Guider',
      'focuser': 'Focuser',
      'filterWheel': 'Filter Wheel',
      'rotator': 'Rotator',
      'flatPanel': 'Flat Panel',
      'switchDevice': 'Switch',
      'weather': 'Weather',
      'safetyMonitor': 'Safety',
      'dome': 'Dome',
      'other': 'Device',
    });
    return '$_temp0';
  }

  @override
  String equipmentNone(String device) {
    String _temp0 = intl.Intl.selectLogic(device, {
      'camera': 'No camera connected.',
      'mount': 'No mount connected.',
      'focuser': 'No focuser connected.',
      'filterWheel': 'No filter wheel connected.',
      'rotator': 'No rotator connected.',
      'flatPanel': 'No flat panel connected.',
      'dome': 'No dome connected.',
      'weather': 'No weather station connected.',
      'safetyMonitor': 'No safety monitor connected.',
      'other': 'No device connected.',
    });
    return '$_temp0';
  }

  @override
  String equipmentReadFailed(String device) {
    String _temp0 = intl.Intl.selectLogic(device, {
      'camera': 'Camera read failed',
      'mount': 'Mount read failed',
      'focuser': 'Focuser read failed',
      'filterWheel': 'Filter wheel read failed',
      'rotator': 'Rotator read failed',
      'flatPanel': 'Flat panel read failed',
      'other': 'Device read failed',
    });
    return '$_temp0 — check the device.';
  }

  @override
  String get equipmentAutoConnect => 'Auto-connect on boot';

  @override
  String get equipmentEditStopRules =>
      'Edit in Settings → Unattended running → When to stop';

  @override
  String get equipmentEditCalibration =>
      'Edit in Settings → Your night → Calibration';

  @override
  String equipmentUpdatedAt(String time) {
    return 'Updated: $time';
  }

  @override
  String get equipmentMove => 'Move';

  @override
  String get switchRemoveBody =>
      'The switch is dropped from the list and will no longer auto-connect on boot. Reconnect it any time via Add switch.';

  @override
  String get switchReconnectOld =>
      'The server could not reconnect this switch — it may need updating; otherwise use Add switch.';

  @override
  String get switchesNone => 'No switches connected';

  @override
  String get switchesNoneHint =>
      'Use “Add switch” to discover and connect a power/relay box.';

  @override
  String get deviceChooserNotConnected =>
      'Not connected — connect to your rig to save this.';

  @override
  String get bugReviewTitle => 'Before you share this bug report';

  @override
  String get bugReviewDownload => 'Download anyway';

  @override
  String get bugReviewContains => 'The bundle contains:';

  @override
  String get bugReviewNoSources => '• Ara\'s recent log files';

  @override
  String get bugReviewProfileRedacted =>
      '• your profile with coordinates, serial numbers, hostnames, usernames in paths, private network addresses and tokens scrubbed';

  @override
  String get bugReviewProfileCoarse =>
      '• your profile with the site rounded to ~111 km — it may still include equipment credentials, API / notification tokens and network addresses';

  @override
  String get bugReviewProfileFull =>
      '• your full profile — which may include equipment credentials, API / notification tokens, precise observatory coordinates, and network addresses';

  @override
  String get bugReviewSystemRedacted =>
      '• system info, with this device\'s username scrubbed from its path';

  @override
  String get bugReviewSystemFull =>
      '• system info, including this device\'s filesystem path';

  @override
  String get bugReviewClientLog =>
      '• this app\'s own error log, saved as a separate file beside the ZIP';

  @override
  String bugReviewSize(String size) {
    return 'Approximate size: $size.';
  }

  @override
  String get bugReviewTrust =>
      'Only share it with people you trust (e.g. the developers) — treat it like a password.';

  @override
  String get bugReviewNone => 'none';

  @override
  String get bugReviewOneFile => '1 file';

  @override
  String bugReviewFiles(String count) {
    return '$count files';
  }

  @override
  String get bugReviewCut => ', the largest cut to their newest part';

  @override
  String get bugSourceAra => 'Ara\'s own logs';

  @override
  String get bugSourceAraNina => 'Ara\'s NINA-layer logs';

  @override
  String get bugSourceAlpacaBridge =>
      'AlpacaBridge logs (camera, mount, focuser, wheel)';

  @override
  String get bugSourceGuider => 'guider (PHD2) debug and guide logs';

  @override
  String get bugSourceSystem => 'package install history';

  @override
  String get bugSourceJournal =>
      'system journal (Ara, AlpacaBridge, the guider, the kernel)';

  @override
  String takeoverWants(String name) {
    return '$name wants to connect';
  }

  @override
  String get takeoverDetail =>
      'Only one client can control the observatory at a time. Allowing hands control to the other client and disconnects this one; the running sequence continues either way.';

  @override
  String get takeoverKeep => 'Keep me connected';

  @override
  String get takeoverAllow => 'Allow';

  @override
  String filterSwapInstall(String target) {
    return 'Install the $target filter';
  }

  @override
  String filterSwapDetail(String target) {
    return 'Swap in $target, then confirm. A run waiting on it continues when you do.';
  }

  @override
  String filterSwapDetailFrom(String current, String target) {
    return 'Take out $current and swap in $target, then confirm. A run waiting on it continues when you do.';
  }

  @override
  String get filterSwapCancel => 'Cancel swap';

  @override
  String get filterSwapLater => 'Later';

  @override
  String filterSwapIsIn(String target) {
    return '$target is in';
  }

  @override
  String get filterSwapCouldntConfirm => 'Couldn\'t confirm the filter';

  @override
  String get manualWheelInstalled => 'Installed filter';

  @override
  String get manualWheelNoFilters =>
      'No filters yet. Name them under Filters below.';

  @override
  String get manualWheelTap => 'Tap the filter that is in the train now.';

  @override
  String get manualWheelSwapped =>
      'Swapped by hand? Tap the filter that is in now.';

  @override
  String get filterSwapCouldntCancel => 'Couldn\'t cancel the swap';

  @override
  String get bugCardTitle => 'Send me a bug report';

  @override
  String get bugCardBody =>
      'Bundles the rig\'s logs (Ara, AlpacaBridge, the guider, the system journal) + your profile + system info into a ZIP you can attach to a report.';

  @override
  String bugCardPacking(String size) {
    return 'Packing the logs on the rig… $size read';
  }

  @override
  String get bugCardCovers => 'Covers: ';

  @override
  String get bugCardSharing => 'Sharing: ';

  @override
  String get bugCardAppLog => 'This app\'s error log';

  @override
  String get bugCardPrepare => 'Prepare & download';

  @override
  String get bugCardSaveLog => 'Save client log';

  @override
  String get bugRangeNight => 'Last night (whole rig)';

  @override
  String get bugRange3Days => 'Last 3 days (whole rig)';

  @override
  String get bugRange7Days => 'Last 7 days (whole rig)';

  @override
  String get bugRangeAraOnly => 'Ara logs only';

  @override
  String get bugModeFull => 'Include everything';

  @override
  String get bugModeFullNote => 'best for debugging';

  @override
  String get bugModeCoarse => 'Coarse GPS only';

  @override
  String get bugModeCoarseNote => 'site rounded to ~111 km';

  @override
  String get bugModeRedacted => 'Redact all sensitive items';

  @override
  String get bugModeRedactedNote =>
      'coordinates, serials, hostnames, usernames in paths, private IPs, tokens';

  @override
  String get bugPickTitle => 'Choose where to save the bug report';

  @override
  String bugSaved(String name) {
    return 'Saved $name';
  }

  @override
  String bugSavedBoth(String name, String log) {
    return 'Saved $name and $log';
  }

  @override
  String bugFailed(String reason) {
    return 'Bug report failed: $reason';
  }

  @override
  String get bugFailStillPacking =>
      'the rig is still packing the logs; try again in a moment';

  @override
  String get bugFailCouldNotPack => 'the rig could not pack the logs';

  @override
  String get bugFailTimeout => 'Ara took too long to respond.';

  @override
  String get bugFailUnreachable => 'could not reach Ara.';

  @override
  String bugFailStatus(String status) {
    return 'Ara returned an error ($status).';
  }

  @override
  String get bugFailTalking => 'something went wrong talking to Ara.';

  @override
  String get bugFailUnexpected => 'an unexpected error occurred.';

  @override
  String get clientLogPickTitle => 'Choose where to save the client log';

  @override
  String clientLogSaved(String path) {
    return 'Saved $path';
  }

  @override
  String get clientLogSaveAction => 'save the log';

  @override
  String get storageEjected => 'Ejected — safe to unplug the drive.';

  @override
  String get storageEjectedInternal =>
      'Ejected. Choose a disk before you save more frames.';

  @override
  String get storageEjectBusy =>
      'The drive is busy — wait for writes to finish and try again.';

  @override
  String storageEjectFailed(String reason) {
    return 'Eject failed: $reason';
  }

  @override
  String get storageEjectAction => 'eject the drive';

  @override
  String get storageCheckRepaired =>
      'Disk checked — repairs were made. Worth re-running \"Find frames on disk\".';

  @override
  String get storageCheckClean => 'Disk checked — clean.';

  @override
  String storageCheckFailed(String reason) {
    return 'Check failed: $reason';
  }

  @override
  String get storageCheckAction => 'check the disk';

  @override
  String get sessionTransferredTitle => 'Session transferred';

  @override
  String get sessionTransferredDetail =>
      'Another client took control of the observatory, so this client was disconnected. The running sequence is unaffected — it continues on Ara.';

  @override
  String get storageCheckRepairedSimple => 'Disk checked — repairs were made.';

  @override
  String get storageDiskNotFormatted => 'not formatted';

  @override
  String storageDiskNeedsErasing(String fileSystem) {
    return 'needs erasing ($fileSystem)';
  }

  @override
  String storageDiskInUseAt(String path) {
    return 'in use at $path';
  }

  @override
  String get deviceChooserFindAction => 'find devices';

  @override
  String get stopMountSlewing => 'Mount is slewing';

  @override
  String stopMountSlewingTo(String position) {
    return 'Mount is slewing to $position';
  }

  @override
  String get stopMountButton => '⛔ STOP MOUNT';

  @override
  String get stopMountStopping => 'STOPPING…';

  @override
  String get stopMountNoPausedRun =>
      'No paused run to act on — nothing was running, or the pause has not landed yet. Use the Sequence tab for sequence control.';

  @override
  String get stopMountTitle => 'Mount stopped at user request';

  @override
  String stopMountPosition(String position) {
    return 'Current position: $position';
  }

  @override
  String get stopMountPositionUnknown => 'Current position: unknown';

  @override
  String get stopMountBody =>
      'Any running sequence pauses; a frame or flat set in progress finishes first. Cooler, guider, and other equipment are still running. Verify the mount is in a safe position before resuming.';

  @override
  String get stopMountVerify => 'Verify Position — show me an image';

  @override
  String get stopMountVerifying => 'Taking a 2 s image and solving…';

  @override
  String get stopMountVerifyNoServer =>
      'No server connection — cannot take a verification image.';

  @override
  String get stopMountResume => 'Resume sequence';

  @override
  String get stopMountEndSession => 'End session';

  @override
  String get stopMountClose => 'Close';

  @override
  String get focusChartFirstProbe => 'Waiting for the first probe…';

  @override
  String get focusChartEmpty => 'Run autofocus to see the V-curve.';

  @override
  String get focusChartPosition => 'Focuser position';

  @override
  String focusChartFit(int position) {
    return 'fit $position';
  }

  @override
  String focusChartCalibrated(int position) {
    return 'calibrated $position';
  }

  @override
  String focusChartFocus(int position) {
    return 'focus $position';
  }

  @override
  String focusChartRimCore(String asymmetry) {
    return 'rim/core $asymmetry';
  }

  @override
  String get focusChartFrames => 'frames';

  @override
  String focusChartBest(String hfr) {
    return 'best $hfr';
  }

  @override
  String get guideFocusTrendEmpty =>
      'The HFR trend appears after the first frames.';

  @override
  String get guideFocusTrendNoStars =>
      'No stars measured yet — point at a star field or lengthen the exposure.';

  @override
  String get collimationGood => 'Collimation looks good';

  @override
  String get collimationSlight => 'Slight miscollimation detected';

  @override
  String get collimationSlightOrMore =>
      'Miscollimation detected, slight or more';

  @override
  String get collimationSignificant =>
      'Significant miscollimation — collimate before continuing';

  @override
  String collimationDetail(String offset, int hour, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count stars',
      one: '1 star',
    );
    return 'The dark middle of the out-of-focus stars is $offset % of the star\'s width off center, toward $hour o\'clock in the picture ($_temp0).';
  }

  @override
  String collimationAtLeast(String offset) {
    return 'at least $offset';
  }

  @override
  String get collimationCanBeMore =>
      'It can be more than slight: check the collimation before you continue.';

  @override
  String collimationPicture(int position) {
    return 'Measured in the picture taken at focuser position $position. On the other side of focus it can point the other way.';
  }

  @override
  String collimationSemantics(String offset, int hour) {
    return 'Out-of-focus star with its dark middle $offset percent off center, toward $hour o\'clock';
  }

  @override
  String get collimationHintGood => 'Nothing to do.';

  @override
  String get collimationHintFolded =>
      'On a Schmidt-Cassegrain, Maksutov or Ritchey-Chrétien this usually means the secondary mirror is tilted. Consult your scope\'s collimation procedure.';

  @override
  String get collimationHintNewtonian =>
      'On a Newtonian this usually means primary and/or secondary tilt. Consult your scope\'s collimation procedure.';

  @override
  String get collimationHintRefractor =>
      'A refractor rarely shows a decentered donut; check for a tilted camera or a loose focuser before anything else.';

  @override
  String get collimationHintOther =>
      'Consult your scope\'s collimation procedure.';

  @override
  String get simpleGuiderCalibrationFailed =>
      'The guider could not calibrate, so it is guiding on its earlier calibration. Guiding may be less accurate tonight.';

  @override
  String get simpleCoolerNotResponding =>
      'Cooler not responding: is the camera\'s 12 V connected?';

  @override
  String get simpleDewWarning =>
      'Dew may be forming: stars are swelling at high humidity. Wipe the optics or turn on the dew heaters. Scheduled autofocus waits until it clears.';

  @override
  String simpleDeviceDidNotConnect(String device) {
    return '$device didn\'t connect. Check it\'s powered and plugged in, then Reconnect.';
  }

  @override
  String get simpleRigConnectTitle => 'Connect to your rig';

  @override
  String get simpleRigGoOnline => 'Go online';

  @override
  String simpleRigDropped(String rig) {
    return 'The link to $rig dropped. A running plan keeps going on the rig.';
  }

  @override
  String get simpleRigOfflineHint =>
      'You are planning offline. Connect a rig to image.';

  @override
  String get simpleRigThisSession => 'This session';

  @override
  String get simpleRigOthers => 'Other rigs';

  @override
  String get simpleRigRigs => 'Rigs';

  @override
  String get simpleRigFound => 'Found';

  @override
  String get simpleRigSavedNotSeen => 'Saved, not seen now';

  @override
  String get simpleRigConnecting => 'Connecting…';

  @override
  String get simpleRigConnect => 'Connect';

  @override
  String get simpleRigLooking => 'Looking for rigs on this network…';

  @override
  String simpleRigNoAnswer(String address) {
    return 'No rig answered at $address. Check the rig is on and on this network, or try its name.';
  }

  @override
  String get simpleRigAddByAddress => 'Add by address';

  @override
  String get simpleRigAddressHint => 'astro-pi.local or 192.0.2.24';

  @override
  String get simpleRigAddressInvalid =>
      'Type the rig\'s name or address, for example astro-pi.local or 192.0.2.24:5555.';

  @override
  String get deviceMountPosition => 'Position';

  @override
  String get deviceTrackingSpeed => 'Tracking speed';

  @override
  String get mountPanelManualControl => 'Manual control';

  @override
  String get mountPanelRa => 'RA (Right Ascension)';

  @override
  String get mountPanelDec => 'Dec (Declination)';

  @override
  String get mountPanelTargetRa => 'Target RA';

  @override
  String get mountPanelTargetDec => 'Target Dec';

  @override
  String get mountPanelSlewing => 'Slewing…';

  @override
  String get mountPanelRaField => 'RA (h, JNow)';

  @override
  String get mountPanelDecField => 'Dec (°, JNow)';

  @override
  String get mountPanelGoTo => 'GoTo';

  @override
  String get mountPanelEnterRaDec => 'Enter RA 0–24 h and Dec −90 to 90°.';

  @override
  String get mountPanelRunTitle => 'A run is in progress';

  @override
  String get mountPanelRunBody =>
      'Slewing now stops guiding and pauses the run; it waits for you to resume it afterwards.';

  @override
  String get mountPanelLeaveRun => 'Leave the run';

  @override
  String get mountPanelSlewAnyway => 'Slew anyway';

  @override
  String get mountPanelNoRates => 'This mount reports no manual slew rates.';

  @override
  String get mountPanelPadHint =>
      'Hold a direction to move; release to stop. Center stops all motion.';

  @override
  String get trackingRateSidereal => 'Sidereal';

  @override
  String get trackingRateLunar => 'Lunar';

  @override
  String get trackingRateSolar => 'Solar';

  @override
  String get trackingRateKing => 'King';

  @override
  String deviceTrackingOffSidereal(String rate) {
    return 'Tracking at the $rate rate. Back to Sidereal for stars and galaxies.';
  }

  @override
  String get deviceCouldntSetTrackingSpeed =>
      'Couldn\'t change the tracking speed';

  @override
  String get padSlow => 'Slow';

  @override
  String get padMedium => 'Medium';

  @override
  String get padFast => 'Fast';

  @override
  String get padSpeed => 'Speed';

  @override
  String get padNorth => 'N';

  @override
  String get padSouth => 'S';

  @override
  String get padEast => 'E';

  @override
  String get padWest => 'W';

  @override
  String get padMoveNorth => 'Move north';

  @override
  String get padMoveSouth => 'Move south';

  @override
  String get padMoveEast => 'Move east';

  @override
  String get padMoveWest => 'Move west';

  @override
  String get padMoveNorthEast => 'Move north-east';

  @override
  String get padMoveNorthWest => 'Move north-west';

  @override
  String get padMoveSouthEast => 'Move south-east';

  @override
  String get padMoveSouthWest => 'Move south-west';

  @override
  String get padStopMount => 'Stop the mount';

  @override
  String get padUnparkToMove => 'Unpark to move the mount';

  @override
  String get padPausePlan => 'Pause the plan to move the mount';

  @override
  String get padCheckingPlan => 'Checking for a running plan';

  @override
  String get padPolarRunning => 'Polar alignment is running';

  @override
  String get padStopGuiding => 'Stop guiding to move the mount';

  @override
  String get padSlewing => 'Moving to a target: Stop ends it';

  @override
  String get padNoRates => 'This mount can\'t be moved by hand';

  @override
  String get pointingLabel => 'Pointing';

  @override
  String get pointingSolved => 'Pointing (solved)';

  @override
  String get pointingCheck => 'Check';

  @override
  String get pointingCheckHint => 'Take a quick frame and plate-solve it';

  @override
  String get pointingSolving => 'Taking a frame and solving…';

  @override
  String pointingFrom(String separation, String target) {
    return '$separation from $target';
  }

  @override
  String pointingFromLastGoto(String separation) {
    return '$separation from the last go-to';
  }

  @override
  String get pointingOnTarget => 'On target';

  @override
  String pointingMountOff(String separation) {
    return 'Mount reports $separation off';
  }

  @override
  String pointingRotatorSynced(String angle) {
    return 'Rotator synced to $angle';
  }

  @override
  String get pointingCouldntSolve => 'Couldn\'t solve this frame';

  @override
  String get pointingCentre => 'Center';

  @override
  String get pointingCentring => 'Centering…';

  @override
  String get pointingSync => 'Sync';

  @override
  String get pointingSynced => 'Synced';

  @override
  String get pointingSyncedPill => 'The mount is synced to the solved position';

  @override
  String get pointingCouldntSync => 'Couldn\'t sync the mount';

  @override
  String get pointingCouldntCentre => 'Couldn\'t center';

  @override
  String get pointingOpenPlateSolving => 'Plate solving settings';

  @override
  String get pointingOpenOptics => 'Optics settings';

  @override
  String get pointingOpenCamera => 'Camera settings';

  @override
  String get pointingCameraBusy =>
      'The camera is taking another frame. Check again once it finishes.';

  @override
  String get devicePlanRunningHomeAnyway =>
      'A plan is running. Send the mount home anyway?';

  @override
  String get deviceHomeAnyway => 'Home anyway';

  @override
  String get pointingNoCamera =>
      'Connect the main camera to check where it points';

  @override
  String get monitorTitle => 'Monitor';

  @override
  String monitorBattery(int level) {
    return 'This device\'s battery: $level %';
  }

  @override
  String get monitorLastKnown => 'Last known';

  @override
  String monitorLinkLost(String age) {
    return 'Lost contact with the rig · $age ago';
  }

  @override
  String get monitorLinkLostReason =>
      'A running plan carries on by itself on the rig.';

  @override
  String monitorDeviceDropped(String device) {
    return '$device disconnected';
  }

  @override
  String get monitorDeviceDroppedReason =>
      'Reconnect it from its window. Tap its tile to open it.';

  @override
  String monitorDeviceSilent(String device) {
    return '$device does not answer';
  }

  @override
  String get monitorDeviceSilentReason =>
      'Its tile shows the last known reading. Check the device.';

  @override
  String get monitorDeviceNeverReadReason => 'Check the device.';

  @override
  String get monitorUnsafeReason =>
      'The rig reacts as your safety settings say.';

  @override
  String get monitorStarLost => 'Guide star lost';

  @override
  String get monitorStarLostReason =>
      'Often clouds passing. Ara holds the next frame until guiding is back.';

  @override
  String get monitorStarLostWord => 'Star lost';

  @override
  String monitorLowDisk(String free) {
    return 'Low disk space · $free free';
  }

  @override
  String get monitorLowDiskReason =>
      'The queue\'s frames won\'t all fit. Free space or shorten the queue.';

  @override
  String monitorCooler(String target, String sensor) {
    return 'Cooler can\'t reach $target · sensor at $sensor';
  }

  @override
  String get monitorCoolerReason =>
      'Frames still save, but they won\'t match your darks.';

  @override
  String get monitorFlippingReason =>
      'Imaging carries on by itself when it is done.';

  @override
  String get monitorWaitingForFlipReason => 'No frames until the mount flips.';

  @override
  String get monitorPaused => 'Paused';

  @override
  String get monitorWaitingForYou => 'Plan paused · waiting for you';

  @override
  String get monitorWaitingForYouWord => 'Waiting for you';

  @override
  String monitorWaitingForDark(String time) {
    return 'Waiting for dark · plan starts at $time';
  }

  @override
  String get monitorWaitingForDarkReason => 'Imaging starts on its own.';

  @override
  String get monitorNoPlan => 'Rig ready · no plan running';

  @override
  String get monitorNoPlanReason => 'Start a plan and this screen fills in.';

  @override
  String get monitorNoPlanBig => 'No plan';

  @override
  String get monitorNoPlanRunning => 'No plan running';

  @override
  String monitorAllGood(String target) {
    return 'All good · imaging $target';
  }

  @override
  String get monitorAllGoodReason => 'Nothing needs you.';

  @override
  String monitorAllGoodParks(String time) {
    return 'Nothing needs you. The plan ends at $time, then the mount parks.';
  }

  @override
  String get monitorNow => 'Now';

  @override
  String get monitorRunning => 'Running';

  @override
  String get monitorFlipping => 'Flipping';

  @override
  String get monitorWaiting => 'Waiting';

  @override
  String get monitorIdle => 'Idle';

  @override
  String get monitorNothingRunning => 'Nothing running';

  @override
  String get monitorLeftInFrame => 'left in this frame';

  @override
  String get monitorUntilStart => 'until the plan starts';

  @override
  String get monitorUntilFlip => 'until the flip';

  @override
  String monitorFrameOf(int frame, int frames, String left) {
    return 'Frame $frame of $frames · about $left left';
  }

  @override
  String get monitorUpNext => 'Up next';

  @override
  String monitorUpFrame(int frame) {
    return 'Frame $frame';
  }

  @override
  String get monitorUpPark => 'Mount parks';

  @override
  String get monitorThen => 'then';

  @override
  String get monitorTarget => 'Target';

  @override
  String get monitorNoTarget => 'No target picked';

  @override
  String monitorImagingTo(String time) {
    return 'Imaging to $time';
  }

  @override
  String monitorMaxAltitude(String alt) {
    return 'max $alt°';
  }

  @override
  String monitorTransits(String time) {
    return 'Transits $time';
  }

  @override
  String monitorMoon(int pct) {
    return 'Moon $pct %';
  }

  @override
  String get monitorTracking => 'Tracking';

  @override
  String get monitorQueued => 'Queued';

  @override
  String get monitorParked => 'Parked';

  @override
  String get monitorFlipAutomatic => 'Automatic';

  @override
  String get monitorFlipComingUp => 'Coming up';

  @override
  String monitorFlipAt(String time) {
    return 'At $time';
  }

  @override
  String get monitorFlipWaitsForFrame =>
      'Waits for the frame in hand, then flips';

  @override
  String get monitorFlipOff => 'Automatic flip is off';

  @override
  String get monitorFlipNone => 'No flip tonight';

  @override
  String get monitorDisconnected => 'Disconnected';

  @override
  String monitorSince(String time, String duration) {
    return 'Since $time · $duration';
  }

  @override
  String get monitorPastLimit => 'Past limit';

  @override
  String get monitorCloud => 'Cloud';

  @override
  String get monitorSkyQuality => 'Sky quality';

  @override
  String get monitorAir => 'Air';

  @override
  String get monitorDewMargin => 'Above dew point';

  @override
  String get monitorHumidity => 'Humidity';

  @override
  String get monitorRain => 'Rain';

  @override
  String get monitorWind => 'Wind';

  @override
  String monitorGusts(String kmh) {
    return 'gusts $kmh';
  }

  @override
  String monitorLimit(String value) {
    return 'limit $value';
  }

  @override
  String monitorLastDither(String time) {
    return 'Last dither $time';
  }

  @override
  String get monitorHfr => 'HFR';

  @override
  String get monitorStars => 'Stars';

  @override
  String get monitorSkyBackground => 'Sky background';

  @override
  String get monitorClippedStars => 'Clipped stars';

  @override
  String monitorAutofocusAt(String time) {
    return 'Autofocus $time';
  }

  @override
  String monitorSaved(int n) {
    return '$n saved';
  }

  @override
  String monitorOpenWindow(String window) {
    return 'Open $window';
  }

  @override
  String get monitorEnlarge => 'Enlarge';

  @override
  String get monitorShrink => 'Shrink';

  @override
  String get monitorEnlarged => 'enlarged';

  @override
  String monitorStartedAt(String value) {
    return 'session start $value';
  }

  @override
  String monitorChangeSinceStart(String metric, String pct) {
    return '$metric $pct % since session start';
  }

  @override
  String get monitorDrifting => 'Drifting';

  @override
  String get monitorConditions => 'Conditions';

  @override
  String get monitorCameraAndFocuser => 'Camera and focuser';

  @override
  String get monitorSensor => 'Sensor';

  @override
  String get monitorCoolerPower => 'Cooler power';

  @override
  String get monitorFocuserTemp => 'Focuser';

  @override
  String monitorImagingSpan(String start, String end) {
    return 'Imaging $start to $end';
  }

  @override
  String get monitorStarsAndSky => 'Stars · sky background';

  @override
  String get monitorSkyOwnScale => 'Sky (own scale)';

  @override
  String get monitorRmsPerFrame => 'RMS per saved frame';

  @override
  String get monitorFixedScale => 'fixed ±2.5″';

  @override
  String monitorFlipPin(String time) {
    return 'flip $time';
  }

  @override
  String monitorParkPin(String time) {
    return 'park $time';
  }

  @override
  String get monitorTonight => 'Tonight';

  @override
  String monitorDarkSpan(String start, String end, String imaged) {
    return 'Dark $start to $end · $imaged imaged';
  }

  @override
  String get monitorNoDark => 'Set the site to see tonight\'s dark';

  @override
  String get monitorLinkLostShort => 'Lost contact with the rig';

  @override
  String get actionAbortCapture => 'abort the capture';

  @override
  String get actionApplyToFrames => 'apply that to the selected frames';

  @override
  String get actionBuildCalibration => 'build the calibration';

  @override
  String get actionCancelCopy => 'cancel the copy';

  @override
  String get actionCheckDisk => 'check the disk for frames';

  @override
  String get actionCleanPreviewCache => 'clean the preview cache';

  @override
  String get actionCleanSkyPhotoCache => 'clean the sky photo cache';

  @override
  String get actionClearCeiling => 'clear the ceiling';

  @override
  String get actionConfirmFrame => 'confirm the frame arrived';

  @override
  String get actionConnect => 'connect';

  @override
  String get actionDownload => 'download that';

  @override
  String get actionExportFrames => 'export those frames';

  @override
  String get actionGenerateCalibration => 'generate the calibration';

  @override
  String get actionListFolders => 'list the folders';

  @override
  String get actionLoadDarkLibrary => 'load the dark library';

  @override
  String get actionLoadFaults => 'load the fault history';

  @override
  String get actionLoadFrames => 'load the frames';

  @override
  String get actionLoadLibrary => 'load your library';

  @override
  String get actionLoadLogs => 'load the logs';

  @override
  String get actionLoadNotifications => 'load your notifications';

  @override
  String get actionLoadOlderLogs => 'load older logs';

  @override
  String get actionLoadPreview => 'load the preview';

  @override
  String get actionLoadSessions => 'load the sessions';

  @override
  String get actionLoadSettings => 'load your saved settings';

  @override
  String get actionLookForEquipment => 'look for equipment';

  @override
  String get actionPushGuiderProfile => 'push the guider profile';

  @override
  String get actionPushTime => 'push the time';

  @override
  String get actionRateFrame => 'rate the frame';

  @override
  String get actionReadCamera => 'read the camera';

  @override
  String get actionReadClock => 'read the server clock state';

  @override
  String get actionReadServerDisks => 'read the server\'s disks';

  @override
  String get actionRearmSafety => 're-arm safety';

  @override
  String get actionRefitSkyModel => 'refit the sky model';

  @override
  String get actionRestartRig => 'restart your rig';

  @override
  String get actionCancelRestart => 'cancel the restart';

  @override
  String get actionReadPendingRestart => 'check whether a restart is waiting';

  @override
  String get serverRestartHeading => 'Server maintenance';

  @override
  String get serverRestartWhenIdle => 'Restart when idle';

  @override
  String get serverRestartWaits => 'Restarts when the rig is idle';

  @override
  String get serverRestartQueued =>
      'Queued — the server restarts when the rig is idle.';

  @override
  String get serverRestartRequested => 'Restart requested — reconnecting…';

  @override
  String get serverRestartNow => 'Restart now…';

  @override
  String get serverRestartNowTitle => 'Restart the server now?';

  @override
  String get serverRestartNowBody =>
      'Any running sequence, capture or guiding session stops immediately. Ara reconnects on its own once the server is back (usually a few seconds).';

  @override
  String get serverRestartNowConfirm => 'Restart now';

  @override
  String get actionResumeSequence => 'resume the sequence';

  @override
  String get actionChangeRunningPlan => 'change the running plan';

  @override
  String get actionSave => 'save that';

  @override
  String get actionChangeThat => 'change that';

  @override
  String get actionMoveIt => 'move';

  @override
  String get actionSyncIt => 'sync';

  @override
  String get actionStopIt => 'stop';

  @override
  String get actionParkIt => 'park';

  @override
  String get actionUnparkIt => 'unpark';

  @override
  String get actionHomeIt => 'home';

  @override
  String get actionSlewIt => 'slew';

  @override
  String get actionNudgeMount => 'nudge the mount';

  @override
  String get actionSetTracking => 'set tracking';

  @override
  String get actionSetTrackingSpeed => 'set the tracking speed';

  @override
  String get actionSetParkPosition => 'set park position';

  @override
  String get actionSetReverse => 'set reverse';

  @override
  String get actionSetFan => 'set the fan';

  @override
  String get actionSaveHorizon => 'save the horizon skyline';

  @override
  String get actionSaveSlotLabels => 'save the slot labels';

  @override
  String get actionSendCalibrationChoice => 'send the calibration choice';

  @override
  String get actionSequenceAction => 'do that sequence action';

  @override
  String get actionSolveFrame => 'solve the frame';

  @override
  String get actionStarDatabase =>
      'work out which star database this rig needs';

  @override
  String get actionStartCopy => 'start the copy';

  @override
  String get actionTakeExposure => 'take that exposure';

  @override
  String get actionTakeVerification => 'take the verification image';

  @override
  String get actionUpdateTag => 'update the tag';

  @override
  String get actionBackUpEntry => 'back up that entry';

  @override
  String get actionKeepBackupGoing => 'keep the backup stream going';

  @override
  String get actionPushGpsFix => 'push the GPS fix';

  @override
  String get actionRebuildStats => 'rebuild the stats catalog';

  @override
  String get actionStartCopyingFrames => 'start copying frames';

  @override
  String backupStreamHiccup(String reason) {
    return 'Backup stream hiccup: $reason';
  }

  @override
  String backupEntryFailing(String id, String reason) {
    return 'Backup of $id failing: $reason';
  }

  @override
  String gpsFixRefused(String reason) {
    return 'Fix read, but the rig refused it: $reason';
  }

  @override
  String get gpsDaemonTooOld =>
      ' — update Ara Server on the rig; this version predates GPS on this computer.';

  @override
  String get calibrationDarks => 'Darks';

  @override
  String get calibrationBias => 'Bias';

  @override
  String get calibrationTakeFlats => 'Take flats';

  @override
  String get calibrationTakeDarks => 'Take darks';

  @override
  String calibrationTaking(int done, int total) {
    return 'Calibration frames · $done of $total';
  }

  @override
  String calibrationStopped(int done, int total) {
    return 'Stopped · $done of $total';
  }

  @override
  String get calibrationDone => 'Calibration frames done';

  @override
  String get calibrationActionShoot => 'start the calibration frames';

  @override
  String get shellModeCalibration => 'Calibration';

  @override
  String get calibrationTabsGroup => 'Calibration tabs';

  @override
  String get calibrationTabFlats => 'Flats';

  @override
  String get calibrationTabDarks => 'Darks & bias';

  @override
  String get calibrationTabGuide => 'Guide Camera';

  @override
  String calibrationChipMissing(int count) {
    return '$count missing';
  }

  @override
  String get calibrationChipReady => 'Ready';

  @override
  String get calibrationChipNoLights => 'No lights';

  @override
  String get calibrationNoLightsYet =>
      'No plan lights yet. Build a dark library to reuse for weeks.';

  @override
  String get calibrationCovered => 'Covered';

  @override
  String get calibrationMissing => 'Missing';

  @override
  String calibrationFlatsFrom(String date) {
    return 'Flats from $date';
  }

  @override
  String get calibrationAddToQueue => 'Add to queue';

  @override
  String get calibrationLensCapPrompt =>
      'Put the lens cap on the scope, then press Resume to take the darks.';

  @override
  String get calibrationPlanRunning =>
      'A plan is running. Calibration would have to wait for it: add the darks and bias to the queue instead?';

  @override
  String get calibrationPlanRunningNote =>
      'A plan is running: calibration frames go in the queue.';

  @override
  String get calibrationNotNow => 'Not now';

  @override
  String get calibrationConnectCamera => 'Connect the camera first.';

  @override
  String get calibrationShutterStop => 'Stop calibration';

  @override
  String get calibrationTapShutterFlats => 'Tap the shutter to take the flats';

  @override
  String get calibrationTapShutterDarks =>
      'Tap the shutter to take the darks and bias you need';

  @override
  String get calibrationTapShutterGuideDarks =>
      'Tap the shutter to take the guide camera\'s darks';

  @override
  String get calibrationTapShutterGuideDefects =>
      'Tap the shutter to map the guide camera\'s bad pixels';

  @override
  String get calibrationNothingMissing => 'Nothing missing.';

  @override
  String get calibrationGuideNoGuider =>
      'Connect Camera (Guide) in Settings › Devices to build its dark library and bad-pixel map.';

  @override
  String get calibrationGuideDarks => 'Dark library';

  @override
  String calibrationGuideCovers(String min, String max) {
    return 'Covers $min to $max';
  }

  @override
  String get calibrationGuideNotBuilt => 'Not built';

  @override
  String get calibrationGuideChecking => 'Checking the Guider\'s files…';

  @override
  String get calibrationGuideUnread => 'Couldn\'t read the Guider\'s files';

  @override
  String get calibrationGuideUnreadNote =>
      'The Guider may be restarting. Ara reads them again when it is back.';

  @override
  String get calibrationGuideRetry => 'Try again';

  @override
  String get calibrationGuideUse => 'Use while guiding';

  @override
  String get calibrationGuideRebuild => 'Rebuild';

  @override
  String get calibrationGuideDelete => 'Delete';

  @override
  String get calibrationGuideDeleteDarksTitle => 'Delete the dark library?';

  @override
  String get calibrationGuideDeleteDefectsTitle => 'Delete the bad-pixel map?';

  @override
  String get calibrationGuideDeleteBody =>
      'Building it again takes several minutes of frames with the guide scope covered.';

  @override
  String get calibrationGuideDefect => 'Bad-pixel map';

  @override
  String get guiderCalBuildRunning =>
      'Another calibration build is already running — wait for it to finish.';

  @override
  String get guiderCalNotConnected =>
      'The guider is not connected — connect it and try again.';

  @override
  String get guiderCalOutOfStep =>
      'The guider does not hold this profile\'s settings. Check the guider equipment and press “Apply to guider”, or reconnect the guider. Then try again.';

  @override
  String get guiderCalRefused =>
      'The guider server rejected the request — stop any active capture and try again.';

  @override
  String get guiderCalFailed =>
      'The last guider request failed. Tap Refresh to recheck.';

  @override
  String get guiderCalConnectFirst =>
      'Connect the guider to manage calibration.';

  @override
  String get guiderCalUnavailable =>
      'Calibration status unavailable — tap Refresh.';

  @override
  String get guiderCalDefectMap => 'Defect map';

  @override
  String get guiderCalCoverTitle => 'Cover the scope';

  @override
  String guiderCalCoverBody(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'defects': 'Building the defect map',
      'other': 'Building the dark library',
    });
    return '$_temp0 captures dark frames — cap the guide scope (or close the flip-flat) first. Any light reaching the sensor silently corrupts every frame in the build.';
  }

  @override
  String get guiderCalCovered => 'It\'s covered — build';

  @override
  String guiderCalDeleteTitle(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'defects': 'Delete the defect map?',
      'other': 'Delete the dark library?',
    });
    return '$_temp0';
  }

  @override
  String guiderCalDeleteBody(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'defects': 'defect map',
      'other': 'dark library',
    });
    return 'This removes the stored $_temp0 from the guider profile. Rebuilding it needs a covered scope and several minutes of capture.';
  }

  @override
  String guiderCalDarks(int count) {
    return '$count darks';
  }

  @override
  String get guiderCalCameraChanged =>
      'Guide camera changed — the dark library may be stale. Rebuild recommended.';

  @override
  String get guiderCalNotBuilt => 'Not built';

  @override
  String get guiderCalLoaded => 'Loaded';

  @override
  String get guiderCalBuiltNotLoaded => 'Built (not loaded)';

  @override
  String guiderCalAutoLoad(String what) {
    return '$what auto-load';
  }

  @override
  String get guiderCalKeepCovered => 'Building — keep the scope covered.';

  @override
  String get guiderCalBuildFailed => 'Build failed';

  @override
  String get guiderCalBuild => 'Build';

  @override
  String guiderCalDeleteLabel(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'defects': 'Delete defect map',
      'other': 'Delete dark library',
    });
    return '$_temp0';
  }

  @override
  String get calibrationGuideCover => 'Cover the guide scope, then build.';

  @override
  String get calibrationGuideCovered => 'Covered, build';

  @override
  String get calibrationGuideStopFirst =>
      'Stop guiding to build: a plan would lose its guide star.';

  @override
  String get calibrationNoQueue =>
      'Queue a target first: the darks and bias run after it.';

  @override
  String get calibrationAlreadyQueued =>
      'The queue already has its calibration frames.';

  @override
  String get calibrationActionQueue =>
      'add the calibration frames to the queue';

  @override
  String get calibrationActionBuildLibrary => 'build the dark library';

  @override
  String get calibrationActionGuide => 'change the guide camera\'s calibration';

  @override
  String get searchCalibrationWords =>
      'flats darks bias calibration frames dark library';

  @override
  String get focusOffsets => 'Offsets';

  @override
  String get focusOffsetsTitle => 'Focus offsets';

  @override
  String focusOffsetsProgress(String filter, int index, int count) {
    return '$filter · $index of $count';
  }

  @override
  String get focusOffsetsIntro =>
      'Point at a star field, pick the filters, then Start. Each filter is focused once, the reference before and after.';

  @override
  String focusOffsetsReference(String filter) {
    return 'Offsets are measured from $filter, the reference.';
  }

  @override
  String focusOffsetsReferenceChip(String filter) {
    return '$filter · reference';
  }

  @override
  String get focusOffsetsPicker => 'Filters to measure';

  @override
  String get focusOffsetsStart => 'Calibrate focus offsets';

  @override
  String get focusOffsetsCancel => 'Stop calibrating focus offsets';

  @override
  String focusOffsetsMeasuring(String filter, int index, int count) {
    return 'Measuring $filter · $index of $count';
  }

  @override
  String get focusOffsetsStarting => 'Starting…';

  @override
  String get focusOffsetsPlanRunning =>
      'Wait for the plan to finish: calibrating changes filters and focus.';

  @override
  String get focusOffsetsFocusBusy =>
      'Wait for the other focus routine to finish.';

  @override
  String get focusOffsetsNeedsCamera =>
      'Connect the camera to calibrate focus offsets.';

  @override
  String get focusOffsetsNeedsFocuser =>
      'Connect the focuser to calibrate focus offsets.';

  @override
  String get focusOffsetsNeedsWheel =>
      'Connect the filter wheel to calibrate focus offsets.';

  @override
  String get focusOffsetsNeedsMotorisedWheel =>
      'Calibrating needs a motorised filter wheel: a manual one can\'t change filters by itself.';

  @override
  String get focusOffsetsNeedsAbsoluteFocuser =>
      'Calibrating needs an absolute focuser: a relative one has no positions to compare.';

  @override
  String get focusOffsetsPickOne =>
      'Pick at least one filter besides the reference.';

  @override
  String get focusOffsetsResults => 'Offsets measured';

  @override
  String get focusOffsetsStopped =>
      'Stopped. Your saved offsets are unchanged.';

  @override
  String get focusOffsetsFailed =>
      'The calibration failed. Your saved offsets are unchanged.';

  @override
  String get focusOffsetsColFilter => 'Filter';

  @override
  String get focusOffsetsColOffset => 'Offset';

  @override
  String get focusOffsetsColPrevious => 'Before';

  @override
  String get focusOffsetsRowFailed => 'Failed';

  @override
  String get focusOffsetsRowSkipped => 'Not measured';

  @override
  String get focusOffsetsRowPending => 'Waiting';

  @override
  String focusOffsetsWeakFit(String r2) {
    return 'Weak curve fit (R² $r2): run again if the sky has settled.';
  }

  @override
  String focusOffsetsDrift(int steps, int cfz) {
    return 'The reference moved $steps steps between its two runs, more than its critical focus zone ($cfz steps). Run it again for steadier numbers.';
  }

  @override
  String get focusOffsetsDriftNotChecked =>
      'Drift not checked: the reference\'s second run didn\'t measure.';

  @override
  String get focusOffsetsSave => 'Save offsets';

  @override
  String get focusOffsetsDiscard => 'Discard';

  @override
  String get focusOffsetsSaved =>
      'Offsets saved. Ara uses them while \"Move the focuser by each filter\'s offset\" is on.';

  @override
  String deviceFocusOffset(String offset) {
    return 'Offset $offset steps';
  }

  @override
  String get searchFocusOffsetsWords =>
      'focus offsets filter offsets calibrate';

  @override
  String get calibrationLightGroup => 'Light';

  @override
  String get calibrationLightFront => 'Panel or screen';

  @override
  String get calibrationLightSky => 'Twilight sky';

  @override
  String get calibrationLightPanelNote => 'The flat panel lights itself.';

  @override
  String get calibrationLightScreenNote =>
      'No flat panel connected: the run asks you to put a screen or light box over the scope first.';

  @override
  String get calibrationLightSkyNote =>
      'The flats wait for twilight and use the sky.';

  @override
  String calibrationSkyMoves(int altitude, String direction) {
    return 'The telescope moves then: it points $altitude° up, toward the $direction. If the mount is parked, unpark it first.';
  }

  @override
  String get calibrationSkyMovesUnread =>
      'The telescope moves then. If the mount is parked, unpark it first.';

  @override
  String get calibrationAfterRunQuestion =>
      'When this sequence completes, Ara can take matching flats from tonight\'s session: every filter at tonight\'s focus, gain and offset. Panel flats start by themselves at the end (light your panel when notified). When the run ends after sunrise, it is too late for sky flats and Ara does not take them. Otherwise they start by themselves at the next dawn.';

  @override
  String get calibrationAfterRunAbout =>
      'When a sequence completes, Ara can take matching flats from that night\'s own session: every filter at the night\'s focus, gain and offset. \"Ask\" asks once at each sequence start. Panel flats start by themselves when the run ends (light your panel when notified). When the run ends after sunrise, it is too late for sky flats and Ara does not take them. Otherwise they start by themselves at the next dawn.';

  @override
  String get calibrationLightPrompt =>
      'Put the screen or light box over the scope, then press Resume to take the flats.';

  @override
  String get calibrationDarkExposures => 'Exposures (s, comma-separated)';

  @override
  String get calibrationDarkExposuresBad =>
      'Exposures: comma-separated seconds, e.g. 60, 300';

  @override
  String get calibrationDarkTemperatures =>
      'Sensor temperatures (°C, comma-separated)';

  @override
  String calibrationNextTwilightDusk(String time) {
    return 'Next twilight: dusk, from $time.';
  }

  @override
  String calibrationNextTwilightDawn(String time) {
    return 'Next twilight: dawn, from $time.';
  }

  @override
  String get calibrationTwilightNow => 'It is twilight now.';

  @override
  String get calibrationShootAtTwilight => 'Shoot at twilight';

  @override
  String calibrationPillProgress(int done, int total) {
    return '$done of $total';
  }

  @override
  String get calibrationGuideBuilding => 'Building…';

  @override
  String calibrationGuideBuildProgress(int done, int total) {
    return 'Building · $done of $total';
  }

  @override
  String calibrationGuideBuildFailed(String what) {
    return '$what wasn\'t built';
  }

  @override
  String calibrationGuideBuilt(String what) {
    return '$what built';
  }

  @override
  String calibrationFlatsForNight(String date, String target) {
    return 'Filters of $date · $target';
  }

  @override
  String libraryTargetUnknown(String name) {
    return 'Ara does not know where $name is in the sky. Search for it, or pick it on the sky.';
  }

  @override
  String calibrationFlatsForSession(String target) {
    return 'Tonight\'s filters · $target';
  }

  @override
  String get calibrationOnFileTag => 'On file';

  @override
  String get calibrationGuideBuildDarks => 'Build dark library';

  @override
  String get calibrationGuideBuildDefects => 'Build bad-pixel map';

  @override
  String get calibrationGuideCoverNote =>
      'Building asks you to cover the guide scope first.';

  @override
  String get calibrationGuideReady => 'Built';

  @override
  String get calibrationFlatsMissing => 'Flats missing';

  @override
  String get calibrationFlatsOnFile => 'Flats on file';

  @override
  String get calibrationDarksMissingFromLibrary =>
      'Darks missing from the library';

  @override
  String get calibrationChipNoPlan => 'No plan';

  @override
  String calibrationChipOld(int count) {
    return '$count old';
  }

  @override
  String get calibrationChipNoGuider => 'No guider';

  @override
  String get calibrationCapShootFlats => 'Shoot flats';

  @override
  String calibrationCapBuild(String what) {
    return 'Build $what';
  }

  @override
  String calibrationCapRefresh(String what) {
    return 'Refresh $what';
  }

  @override
  String get calibrationLibraryNoPlan =>
      'Queue a target to see which darks its plan needs.';

  @override
  String calibrationShootMissingFlats(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Shoot $count missing flat sets',
      one: 'Shoot 1 missing flat set',
    );
    return '$_temp0';
  }

  @override
  String get calibrationReshootAll => 'Reshoot all';

  @override
  String get calibrationReshootAllNote =>
      'Reshoot all keeps what you have and shoots every filter again.';

  @override
  String calibrationAgeDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days old',
      one: '1 day old',
      zero: 'taken today',
    );
    return '$_temp0';
  }

  @override
  String calibrationAgeWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count weeks old',
      one: '1 week old',
    );
    return '$_temp0';
  }

  @override
  String calibrationAgeMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count months old',
      one: '1 month old',
    );
    return '$_temp0';
  }

  @override
  String calibrationGain(int gain) {
    return 'gain $gain';
  }

  @override
  String calibrationOffset(int offset) {
    return 'offset $offset';
  }

  @override
  String calibrationLibraryCamera(String camera) {
    return '$camera · reused for months';
  }

  @override
  String get calibrationLibraryCovers => 'Covers your plan';

  @override
  String calibrationLibraryNeeds(String what) {
    return 'Your plan needs $what';
  }

  @override
  String calibrationLibraryOld(String what) {
    return 'Covers your plan, but the $what darks are old';
  }

  @override
  String get calibrationLibraryOldNote =>
      'Darks drift as a sensor ages. Refresh them when you can.';

  @override
  String get calibrationLibraryEmpty => 'No darks or bias for this camera yet';

  @override
  String get calibrationLibraryEmptyNote =>
      'Build them once on a cloudy night; they last months.';

  @override
  String get calibrationLibraryNone => 'None yet.';

  @override
  String calibrationDarkGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count exposures',
      one: '1 exposure',
    );
    return '$_temp0';
  }

  @override
  String calibrationLibraryAge(String age, int frames) {
    String _temp0 = intl.Intl.pluralLogic(
      frames,
      locale: localeName,
      other: '$frames frames',
      one: '1 frame',
    );
    return '$age · $_temp0';
  }

  @override
  String get calibrationOld => 'Old';

  @override
  String get calibrationLibraryBuildSection => 'Build or refresh';

  @override
  String calibrationLibraryNote(String settings) {
    return 'At $settings, from the plan. Bias at the same gain. The run asks for the lens cap first.';
  }

  @override
  String get calibrationBuildPicked => 'Build picked';

  @override
  String planFlatsFor(String filters) {
    return 'For $filters';
  }

  @override
  String get planFlatsAfterTarget => 'After target';

  @override
  String get planFlatsEndOfNight => 'End of night';

  @override
  String get previewStarPick => 'Tap a star to guide on it';

  @override
  String get previewStarPicked => 'Guide star picked. Tap it again to clear it';

  @override
  String get guideAdvancedSettings => 'Advanced guider settings…';

  @override
  String get planGuiding => 'Guiding';

  @override
  String get planGuidingOffHint =>
      'Imaged without guiding: it is stopped before the mount goes there. Keep the exposures short.';

  @override
  String get planNotGuided => 'not guided';

  @override
  String get planFlatsHint =>
      'After target: right after its last frame, at its rotator angle. End of night: after the last target. With no panel the run asks for a screen first.';

  @override
  String get calibrationLibraryNoCamera => 'camera not recorded';

  @override
  String get calibrationStartQueue =>
      'The calibration frames are in the queue after your targets. Start the queue now?';

  @override
  String get calibrationStartQueueNow => 'Start queue';

  @override
  String get calibrationQueueWaits =>
      'The calibration frames are in the queue after your targets. Start the queue when the plan that runs now is over.';

  @override
  String imagingMosaicHelp(int min, int max) {
    return 'Ranks Tonight\'s Sky framing for a mosaic of this many tiles ($min–$max each way). 1×1 is a single frame.';
  }

  @override
  String get imagingMosaicTilesAcross => 'Tonight\'s Sky mosaic tiles across';

  @override
  String get imagingMosaicTilesDown => 'Tonight\'s Sky mosaic tiles down';

  @override
  String tonightSkyMosaicFraming(int across, int down) {
    return 'Framing for a $across×$down mosaic';
  }

  @override
  String get libraryTagsCommaSeparated => 'Comma-separated';

  @override
  String get librarySessionWorking => 'Working on the files of this session';

  @override
  String get libraryDeleteAllFiles => 'Delete all files';

  @override
  String libraryDeleteAllTitle(int count, String target) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Delete all $count files of $target?',
      one: 'Delete the 1 file of $target?',
    );
    return '$_temp0';
  }

  @override
  String get libraryThisSession => 'this session';

  @override
  String libraryDeleteAllStarted(String date) {
    return 'The session started on $date.';
  }

  @override
  String libraryDeleteAllTargets(String targets) {
    return 'It holds $targets.';
  }

  @override
  String get libraryDeleteAllBody =>
      'Its pictures and calibration frames are deleted from the rig\'s disk for good, also the ones a filter hides. This can\'t be undone. Files on a drive that is not connected stay on it.';

  @override
  String get libraryDeleteAllCancel => 'Cancel';

  @override
  String libraryDeleteAllConfirm(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Delete $count files',
      one: 'Delete 1 file',
    );
    return '$_temp0';
  }

  @override
  String libraryDeleteAllDone(int count, String target) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Removed $count files of $target from the Library.',
      one: 'Removed 1 file of $target from the Library.',
    );
    return '$_temp0';
  }

  @override
  String libraryDeleteAllStopped(int deleted, int count, String why) {
    return 'Deleting stopped. At least $deleted of $count files are gone. $why';
  }

  @override
  String get rigSetupTitle => 'Rig setup';

  @override
  String get rigSetupIntro =>
      'Before a first night, Ara needs a few facts about this rig.';

  @override
  String get rigSetupSite => 'Site';

  @override
  String get rigSetupSiteMissing => 'Latitude and longitude are not set.';

  @override
  String get rigSetupSiteAction => 'Set site';

  @override
  String get rigSetupOptics => 'Main camera and telescope';

  @override
  String get rigSetupOpticsMissing =>
      'The sensor or the focal length is not set.';

  @override
  String get rigSetupOpticsAction => 'Set up optics';

  @override
  String get rigSetupGuideScope => 'Guide scope';

  @override
  String get rigSetupGuideScopeMissing =>
      'The guide focal length or the Guide Camera\'s pixel size is not set.';

  @override
  String get rigSetupGuideScopeAction => 'Set guide scope';

  @override
  String get rigSetupCalibration => 'Guider calibration';

  @override
  String get rigSetupCalibrationMissing =>
      'Not calibrated yet, or Ara says to calibrate again.';

  @override
  String get rigSetupCalibrationConnect =>
      'Connect Camera (Guide) in Settings › Devices to check the guider calibration.';

  @override
  String get rigSetupCalibrationAction => 'Open Guider mode';

  @override
  String get rigSetupItemDone => 'Done';

  @override
  String get rigSetupNotNow => 'Not now';

  @override
  String rigSetupProgress(int done, int total) {
    return '$done of $total done';
  }

  @override
  String rigSetupNext(String item) {
    return 'Next: $item';
  }

  @override
  String get rigSetupDonePill => 'Rig set up';

  @override
  String get rigSetupGuiderAction => 'Open the guider';

  @override
  String rigSetupAlsoInChecklist(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Also at the top of Checklist until all four are done.',
      two: 'Also at the top of Checklist until both are done.',
    );
    return '$_temp0';
  }

  @override
  String get checklistConnect => 'Connect equipment';

  @override
  String get checklistConnectAbout =>
      'A session needs at least the mount and the main camera. Use the equipment chips along the top bar to connect; each row below jumps to that device\'s settings.';

  @override
  String get checklistGuiderNotSetUp =>
      'The guider hasn\'t been set up yet — polar alignment and guiding both need it. The wizard walks through camera, optics, mount and darks in a couple of minutes.';

  @override
  String get checklistGuiderNeeded =>
      'Polar alignment also needs the guide camera (through the guider).';

  @override
  String get checklistGuiderSetUp => 'Set up the guider…';

  @override
  String get checklistGuiderAgain => 'Re-run guider wizard…';

  @override
  String get checklistGuiderSettings => 'All guider settings…';

  @override
  String get checklistConnecting => 'Connecting…';

  @override
  String get checklistConfigure => 'Configure…';

  @override
  String get checklistCalibrationPane =>
      'Darks, flats and the dark library live in the calibration screen. A good library is reusable across nights — capture when your optical train or camera settings change.';

  @override
  String get checklistOpenCalibration => 'Open Calibration';

  @override
  String get checklistMountCameraConnected => 'Mount and camera connected';

  @override
  String get checklistMountCameraNotConnected =>
      'Mount and camera not connected';

  @override
  String get checklistCameraNotConnected => 'Camera not connected';

  @override
  String get checklistMountNotConnected => 'Mount not connected';

  @override
  String checklistInFocusAt(String hfr, String position) {
    return 'In focus — HFR $hfr at $position';
  }

  @override
  String get checklistFocusFailed => 'Autofocus failed — see the panel';

  @override
  String get checklistFocusPending => 'Main scope and guide camera';

  @override
  String checklistAlignedAt(String error) {
    return 'Aligned — $error′ from the pole';
  }

  @override
  String get checklistAligned => 'Aligned';

  @override
  String get checklistAligning => 'Alignment in progress…';

  @override
  String get checklistAlignFailed => 'Alignment failed — see the panel';

  @override
  String get checklistNotAligned => 'Not aligned this session';

  @override
  String get checklistCalibration => 'Calibration frames';

  @override
  String get checklistCalibrationAbout =>
      'Optional — darks, flats & the dark library';

  @override
  String get checklistSleepUnread => 'Could not read the checklist';

  @override
  String get checklistSleepPending => 'The pre-flight check, once before bed';

  @override
  String get checklistSleepFailure =>
      'Something needs attention — see the panel';

  @override
  String get checklistSleepAnsweredWarnings =>
      'Answered tonight, with warnings';

  @override
  String get checklistSleepGood => 'All good tonight';

  @override
  String get checklistSleepWarnings => 'Warnings to look at before bed';

  @override
  String get checklistSleepOk => 'Everything checks out';

  @override
  String faultGroupCount(int count) {
    return '$count times';
  }

  @override
  String faultGroupSpan(String first, String last) {
    return 'First $first · last $last';
  }

  @override
  String faultGroupUnresolved(int count) {
    return '$count unresolved';
  }

  @override
  String get faultGroupRecovered => 'recovered';

  @override
  String get faultGroupReleased => 'released — disconnected by hand';

  @override
  String get focuserPosition => 'Position';

  @override
  String get focuserSetZero => 'Set zero';

  @override
  String get focuserSetZeroButton => 'Set zero…';

  @override
  String get focuserSetZeroHint =>
      'Make where it is now 0. The focuser doesn\'t move.';

  @override
  String focuserSetZeroAsk(String position) {
    return 'Make $position the new 0? The last autofocus position and plan steps that move to a set position will be off by $position steps until the next autofocus. Filter offsets stay as they are.';
  }

  @override
  String get focuserCalibrate => 'Calibrate travel';

  @override
  String get focuserCalibrateButton => 'Calibrate';

  @override
  String get focuserCalibrateHint =>
      'The focuser runs to both stops and sets 0 at the inner one. Take off anything that could touch first.';

  @override
  String get focuserCalibrating => 'Running to both stops…';

  @override
  String get focuserCalibrated => 'Calibrated';

  @override
  String get focuserCouldntSetZero => 'Couldn\'t set the focuser\'s zero';

  @override
  String get focuserCouldntCalibrate => 'Couldn\'t calibrate the focuser';

  @override
  String get shellLoadingSky => 'Loading the sky…';

  @override
  String statsIntegrationCaption(int lights, int sessions) {
    return '$lights light frames in $sessions sessions';
  }

  @override
  String get statsNamedTargets => 'Named targets';

  @override
  String get statsTotalIntegration => 'Total integration';

  @override
  String get statsBadgeEarned => 'Earned';

  @override
  String get settingsSectionLoading => 'Loading these settings from your rig…';

  @override
  String get settingsSectionNotLoaded =>
      'Not loaded — these settings are on your rig and it did not answer.';

  @override
  String get settingsSectionRetry => 'Retry';

  @override
  String get settingsSectionConflict =>
      'These settings were changed on another device. Nothing was saved. Reload to see the new values (your edits here will be replaced).';

  @override
  String get settingsSectionReload => 'Reload';

  @override
  String get companionTimeOfferQuestion =>
      'The rig has no clock or site yet. Send this phone\'s location and time?';

  @override
  String get companionTimeOfferNotNow => 'Not now';

  @override
  String get companionTimeOfferSend => 'Send';

  @override
  String get companionTimeOfferSent => 'Sent this phone\'s location and time';

  @override
  String get companionTimeOfferNoGps => 'Couldn\'t get this phone\'s location';

  @override
  String get safetyAlarmPhoneNote =>
      'This phone sounds and vibrates. Keep the app open, the screen on and the volume up.';

  @override
  String get safetyAlarmPhoneNoteSilent =>
      'This phone vibrates. Keep the app open and the screen on.';

  @override
  String alarmSoundNoPlugins(String plugins) {
    return 'No alarm sound. Install GStreamer\'s $plugins plugins on this computer.';
  }

  @override
  String get alarmSoundNoOutput =>
      'No alarm sound. This computer has no speaker or other sound output.';

  @override
  String get alarmSoundFailed =>
      'No alarm sound. This device could not play it.';

  @override
  String get safetyAlarmEmergencyAbort => 'Emergency Abort';

  @override
  String get firstRunTitle => 'Connect to OpenAstro Ara';

  @override
  String get firstRunRescanTooltip => 'Rescan for servers';

  @override
  String get firstRunRigsFound => 'Rigs found on your network';

  @override
  String get firstRunLooking =>
      'Looking for servers… rescanning every few seconds.\nIf yours doesn’t appear, pull down, tap ⟳ (top right) or add it manually below.';

  @override
  String get firstRunAddManually => 'Or add manually:';

  @override
  String get firstRunHostLabel => 'Hostname or IP';

  @override
  String get firstRunPortLabel => 'Port';

  @override
  String get firstRunUse => 'Use';

  @override
  String get firstRunPlanOffline =>
      'Plan offline — set up your night without a server';

  @override
  String firstRunConnectedTo(String name) {
    return 'Connected to $name';
  }

  @override
  String firstRunServerVersion(String version) {
    return 'Server version: $version';
  }

  @override
  String firstRunApiVersion(String version) {
    return 'API version: $version';
  }

  @override
  String firstRunAddress(String address) {
    return 'Address: $address';
  }

  @override
  String get firstRunContinue => 'Continue';

  @override
  String firstRunConnecting(String address) {
    return 'Connecting to $address…';
  }

  @override
  String get firstRunRemoteRigs => 'Your rigs through Tailscale';

  @override
  String firstRunForgetRemote(String host) {
    return 'Forget $host';
  }

  @override
  String get firstRunRememberRemote =>
      'Remember this Tailscale name on this device';

  @override
  String firstRunRemoteAnotherRig(String name) {
    return 'This is not the rig you saved here as $name. It was set up again, or the name belongs to another computer now. Continue only if it is yours.';
  }

  @override
  String get firstRunRemoteNoAnswer =>
      'Check that Tailscale is on, here and on the rig, and that both are in the same Tailscale network.';

  @override
  String firstRunConnectionFailed(String address) {
    return 'Connection failed: $address';
  }

  @override
  String get launchTitle => 'OpenAstro Ara';

  @override
  String launchRig(String name) {
    return 'Rig: $name';
  }

  @override
  String get launchChooseRig => 'Choose a different rig';

  @override
  String get launchRetry => 'Retry';

  @override
  String get launchOr => 'or';

  @override
  String get launchAddProfile => 'Add a Profile';

  @override
  String get launchImportProfile => 'Import Profile';

  @override
  String get launchNoProfiles =>
      'No profiles yet — add or import one to get started.';

  @override
  String get launchActiveProfile => 'Active profile:';

  @override
  String launchDeleteProfile(String name) {
    return 'Delete \"$name\"';
  }

  @override
  String get launchImage => 'Image';

  @override
  String get offlineTitle => 'OpenAstro Ara';

  @override
  String get offlineSubtitle => 'Planning offline — no server connected';

  @override
  String get offlineNoProfiles =>
      'No profiles are cached on this device — offline planning needs one. Connect to your server once and set up a profile first.';

  @override
  String get offlineBackToSetup => 'Back to server setup';

  @override
  String get offlinePlanWithProfile => 'Plan with profile:';

  @override
  String get offlineUnnamedProfile => '(unnamed profile)';

  @override
  String get offlineNotCached =>
      'This profile\'s gear settings haven\'t been cached yet (it was never active while connected) — planning will use defaults.';

  @override
  String offlineGearCached(String age) {
    return 'Gear cached $age — reconnect to refresh if your setup changed.';
  }

  @override
  String get offlineAgeJustNow => 'just now';

  @override
  String offlineAgeHours(int hours) {
    return '$hours h ago';
  }

  @override
  String offlineAgeDays(int days) {
    return '$days days ago';
  }

  @override
  String get offlinePlan => 'Plan';

  @override
  String get appShellTabPlanning => 'Planning';

  @override
  String get appShellTabChecklist => 'Checklist';

  @override
  String get appShellTabSequence => 'Sequence';

  @override
  String get appShellTabLive => 'Live';

  @override
  String get appShellTabSettings => 'Settings';

  @override
  String appShellSearchSettings(String shortcut) {
    return 'Search settings ($shortcut)';
  }

  @override
  String appShellNightModeOnTip(String shortcut) {
    return 'Night mode on ($shortcut)';
  }

  @override
  String appShellNightModeTip(String shortcut) {
    return 'Night mode ($shortcut)';
  }

  @override
  String get appShellHelp => 'Help & report a bug';

  @override
  String get appShellLauncherLibrary => 'Image Library';

  @override
  String get appShellLauncherCalibration => 'Calibration';

  @override
  String get appShellLauncherLaunchpad => 'Launchpad';

  @override
  String get appShellLauncherWizard => 'Run profile wizard';

  @override
  String wizardMissingScreen(int step) {
    return 'Missing screen builder for step $step';
  }

  @override
  String wizardTitle(int step, int total) {
    return 'Set up profile · Step $step of $total';
  }

  @override
  String get wizardSaveExit => 'Save & Exit';

  @override
  String wizardSavedWithNotes(String notes) {
    return 'Profile saved. $notes';
  }

  @override
  String wizardNoteDeviceGone(String device) {
    return '$device: assigned device is no longer on the Alpaca bridge.';
  }

  @override
  String get wizardNoteGuiderNotPushed =>
      'The guider profile push didn\'t complete — push it from Settings → OpenAstro Guider (the top-bar Guider button) when the guider is reachable.';

  @override
  String wizardSavedLocally(String name) {
    return '\"$name\" is saved on this device. It will be applied to your rig the next time you connect.';
  }

  @override
  String get wizardActionSaveProfile => 'save the profile';

  @override
  String get wizardSaveFailed =>
      'Couldn\'t save the profile. Please try again.';

  @override
  String get wizardSaveLocallyFailed =>
      'Couldn\'t save the profile on this device. Please try again.';

  @override
  String get wizardSaveProfile => 'Save Profile';

  @override
  String get wizardNext => 'Next';

  @override
  String get wizardBack => 'Back';

  @override
  String get wizardSkipDefaults => 'Skip — use defaults';

  @override
  String get wizardSkipBlocked =>
      'Resolve the issue on this screen to continue.';

  @override
  String get wizardNextBlocked => 'Fix the highlighted field to continue.';

  @override
  String get wizardDoneTitle => 'Profile saved';

  @override
  String get wizardDoneHeading => 'You\'re all set';

  @override
  String get wizardDoneBody =>
      'Your profile is saved and active. The dark library is shooting in the background — it finishes on the server even if you leave now.';

  @override
  String get wizardDoneFinish => 'Finish';

  @override
  String get wizardStageWelcome => 'Welcome';

  @override
  String get wizardStageConnect => 'Connect';

  @override
  String get wizardStageEquipment => 'Your equipment';

  @override
  String get wizardStageGuiding => 'Guiding';

  @override
  String get wizardStageDone => 'Done';

  @override
  String get wizardTitleBasics => 'Profile name + location';

  @override
  String get wizardTitleConnect => 'Connect to AlpacaBridge';

  @override
  String get wizardTitleReview => 'Review + Save';

  @override
  String wizardKitStage(int stage, String label) {
    return 'Stage $stage — $label';
  }

  @override
  String get wizardKitSkipped =>
      'This screen was skipped — defaults will fill in until you review it in Settings.';

  @override
  String get wizardKitResetOnSave => 'Reset to default on Save';

  @override
  String get numberUnreadable => 'Enter a number.';

  @override
  String get numberNotWhole => 'Enter a whole number.';

  @override
  String get wizardBasicsIntro =>
      'Name this profile and (optionally) set your observing site. Everything here can be changed later in Settings.';

  @override
  String get wizardBasicsBefore =>
      'Before you begin: power on your mount and the rest of your gear, make sure they\'re reachable on the same local network as the server, and that every device is already configured in AlpacaBridge — the wizard discovers equipment live in the next steps and can only find what AlpacaBridge exposes.';

  @override
  String get wizardBasicsProfileName => 'Profile name';

  @override
  String get wizardBasicsProfileNameHint => 'e.g. Backyard New Mexico';

  @override
  String get wizardBasicsSiteName => 'Site name';

  @override
  String get wizardBasicsSiteNameHint => 'e.g. New Mexico USA';

  @override
  String get wizardBasicsLocation => 'Location (optional)';

  @override
  String get wizardBasicsFillGps => 'Fill from GPS';

  @override
  String get wizardBasicsGpsTip =>
      'Tip: plug a USB GPS dongle into this computer and turn on Settings → Where you observe → GPS on this computer. No mount GPS needed.';

  @override
  String get wizardBasicsGpsEdited =>
      'A location was found, but you edited the site fields while it was being looked up — not overwritten. Press Fill from GPS again to apply it.';

  @override
  String wizardBasicsGpsFilled(String source) {
    return 'Filled from $source.';
  }

  @override
  String gpsFillDongle(String device) {
    return 'the GPS dongle on $device';
  }

  @override
  String gpsFillDongleEnabled(String device) {
    return 'the GPS dongle on $device (now enabled in Settings → Where you observe → Time sync)';
  }

  @override
  String gpsFillRigPosition(String source) {
    return 'the rig\'s last known position (source: $source)';
  }

  @override
  String gpsFillOwnLocation(String device) {
    return '$device\'s own location';
  }

  @override
  String gpsFillNoServer(String what) {
    return 'No server connected, $what';
  }

  @override
  String gpsFillRigUnread(String what) {
    return 'Couldn\'t read the rig\'s position, $what';
  }

  @override
  String gpsFillRigNone(String what) {
    return 'The rig has no position yet, $what';
  }

  @override
  String gpsFillNoLocation(String device) {
    return '$device couldn\'t provide a location.';
  }

  @override
  String gpsFillBlocked(String device) {
    return '$device\'s location permission is blocked.';
  }

  @override
  String gpsFillStale(String device, int minutes) {
    return '$device\'s location is stale ($minutes min old), so it was not filled.';
  }

  @override
  String gpsFillTooSlow(String device) {
    return '$device couldn\'t fix a position in time.';
  }

  @override
  String get gpsFillAllowMac =>
      'Open System Settings → Privacy & Security → Location Services and allow OpenAstro Ara, then click Fill from GPS again.';

  @override
  String get gpsFillAllowWindows =>
      'Open Settings → Privacy & security → Location and allow desktop apps to access your location, then click Fill from GPS again.';

  @override
  String get gpsFillAllowLinux =>
      'On Linux there is no system location service to fall back on — plug a USB GPS dongle into this computer (Settings → Where you observe → GPS on this computer).';

  @override
  String get gpsFillAllowAndroid =>
      'Open Settings → Apps → OpenAstro Ara → Permissions → Location and allow it while using the app, then tap Fill from GPS again.';

  @override
  String get gpsFillAllowApple =>
      'Open Settings → Privacy & Security → Location Services → OpenAstro Ara and allow While Using the App, then tap Fill from GPS again.';

  @override
  String get gpsFillNoFixPhone =>
      'Make sure Location is on and try again with a clear view of the sky.';

  @override
  String get gpsFillNoFixDesktop =>
      'Desktop location needs a network connection — connect to one, or plug a USB GPS dongle into this computer (Settings → Where you observe → GPS on this computer).';

  @override
  String get gpsFillSave => 'Press Save to persist.';

  @override
  String get wizardBasicsLatitude => 'Latitude (°)';

  @override
  String wizardBasicsRange(int min, int max) {
    return 'Enter $min to $max.';
  }

  @override
  String get wizardBasicsNorthPositive => 'North positive.';

  @override
  String get wizardBasicsLongitude => 'Longitude (°)';

  @override
  String get wizardBasicsEastPositive => 'East positive.';

  @override
  String get wizardBasicsAltitude => 'Altitude (m)';

  @override
  String get wizardBasicsBortle => 'Bortle class (1-9)';

  @override
  String get wizardBasicsBortleHelper =>
      'Sky darkness: 1 darkest, 9 inner city. Used as the sky brightness.';

  @override
  String get wizardBasicsBortleError => 'Enter a whole number from 1 to 9.';

  @override
  String get wizardBasicsSqm => 'SQM reading (mag/arcsec²)';

  @override
  String wizardBasicsSqmHelper(int bortle) {
    return 'Sky brightness from a meter or lightpollutionmap, 16 to 22.5. Derived Bortle class: $bortle.';
  }

  @override
  String get wizardBasicsSkyBortle => 'Bortle class';

  @override
  String get wizardBasicsSkySqm => 'SQM reading';

  @override
  String sitePanelDerivedBortle(int bortle) {
    return 'Derived Bortle class: $bortle';
  }

  @override
  String get wizardBasicsSqmError => 'Enter a value from 16 to 22.5.';

  @override
  String get wizardBasicsTimezone => 'Timezone';

  @override
  String get wizardBasicsTimezoneHint => 'e.g. America/Denver';

  @override
  String get wizardBasicsTimezoneHelper =>
      'Filled in automatically from the coordinates — only change it to view a remote rig in another zone.';

  @override
  String get wizardReviewIntro =>
      'Check your new profile. Tap Edit to go back and change a section, then choose Save Profile. You can also change these settings later.';

  @override
  String get wizardReviewSecBasics => 'Profile basics';

  @override
  String get wizardReviewSecConnection => 'Connection';

  @override
  String get wizardReviewSecEquipment => 'Equipment';

  @override
  String get wizardReviewSecTelescope => 'Telescope';

  @override
  String get wizardReviewSecCamera => 'Camera';

  @override
  String get wizardReviewSecFilterWheel => 'Filter wheel';

  @override
  String get wizardReviewSecFocuser => 'Focuser';

  @override
  String get wizardReviewSecMount => 'Mount';

  @override
  String get wizardReviewSecRotator => 'Rotator';

  @override
  String get wizardReviewSecGuider => 'OpenAstro Guider';

  @override
  String get wizardReviewSecPlateSolving => 'Plate solving';

  @override
  String get wizardReviewSecAutofocus => 'Autofocus';

  @override
  String get wizardReviewSecFileSaving => 'File saving';

  @override
  String get wizardReviewSecImaging => 'Imaging defaults';

  @override
  String get wizardReviewSecSafety => 'Safety';

  @override
  String get wizardReviewSecSite => 'Site preferences';

  @override
  String get wizardReviewEdit => 'Edit';

  @override
  String get wizardReviewDefaultsLater => 'Change later in Settings';

  @override
  String get wizardReviewSkipped => 'You skipped this step.';

  @override
  String get wizardReviewNoRig =>
      'No rig is connected, so Ara shows only what you entered. Your rig fills in the rest when it connects.';

  @override
  String get wizardReviewReadFailed =>
      'Ara couldn\'t read your rig\'s settings, so some values below aren\'t known yet. You can still save.';

  @override
  String get wizardReviewTryAgain => 'Try again';

  @override
  String get wizardReviewAraDefault => 'Ara\'s default';

  @override
  String get wizardReviewNotKnown => 'Not known yet';

  @override
  String get wizardReviewYes => 'Yes';

  @override
  String get wizardReviewNo => 'No';

  @override
  String get wizardReviewNone => 'None';

  @override
  String get wizardReviewAutomatic => 'Automatic';

  @override
  String get wizardReviewAraPicks => 'Chosen by Ara';

  @override
  String get wizardReviewRowName => 'Name';

  @override
  String get wizardReviewRowSiteName => 'Site name';

  @override
  String get wizardReviewRowLatitude => 'Latitude';

  @override
  String get wizardReviewRowLongitude => 'Longitude';

  @override
  String get wizardReviewRowAltitude => 'Altitude';

  @override
  String get wizardReviewRowTimeZone => 'Time zone';

  @override
  String get wizardReviewBridgeFound => 'Found automatically';

  @override
  String get wizardReviewBridgeLater => 'Ara will look for it when it connects';

  @override
  String get wizardReviewRowAssigned => 'Assigned';

  @override
  String get wizardReviewNoneAssigned => 'None assigned';

  @override
  String get wizardReviewSlotCamera => 'Camera';

  @override
  String get wizardReviewSlotFilterWheel => 'Filter wheel';

  @override
  String get wizardReviewSlotFocuser => 'Focuser';

  @override
  String get wizardReviewSlotMount => 'Mount';

  @override
  String get wizardReviewSlotRotator => 'Rotator';

  @override
  String get wizardReviewSlotDome => 'Dome';

  @override
  String get wizardReviewSlotWeather => 'Weather station';

  @override
  String wizardReviewSlotSwitches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Switches ×$count',
      one: 'Switch',
    );
    return '$_temp0';
  }

  @override
  String get wizardReviewSlotSafety => 'Safety monitor';

  @override
  String get wizardReviewSlotFlatPanel => 'Flat panel';

  @override
  String get wizardReviewRowFocalLength => 'Focal length';

  @override
  String get wizardReviewRowAperture => 'Aperture';

  @override
  String get wizardReviewRowReducer => 'Reducer / Barlow';

  @override
  String get wizardReviewRowFocalRatio => 'Focal ratio';

  @override
  String get wizardReviewRowCooling => 'Cooling target';

  @override
  String get wizardReviewRowWarmup => 'Warm up at the end';

  @override
  String get wizardReviewRowGain => 'Gain';

  @override
  String get wizardReviewCameraOwn => 'The camera\'s own';

  @override
  String get wizardReviewRowOffset => 'Offset';

  @override
  String get wizardReviewRowBinning => 'Binning';

  @override
  String get wizardReviewRowPixelSize => 'Pixel size';

  @override
  String get wizardReviewRowReadNoise => 'Read noise';

  @override
  String get wizardReviewRowPeakQe => 'Peak QE';

  @override
  String get wizardReviewRowFilters => 'Filters';

  @override
  String get wizardReviewFiltersNone => 'None named yet';

  @override
  String get wizardReviewRowStepSize => 'Step size';

  @override
  String get wizardReviewStepSizeNotReported => 'Not reported by the focuser';

  @override
  String get wizardReviewRowBacklashIn => 'Backlash inward';

  @override
  String get wizardReviewRowBacklashOut => 'Backlash outward';

  @override
  String get wizardReviewBacklashNone => 'None';

  @override
  String wizardReviewSteps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count steps',
      one: '1 step',
    );
    return '$_temp0';
  }

  @override
  String get wizardReviewRowSlewRate => 'Slew speed';

  @override
  String get wizardReviewRowFlip => 'Meridian flip';

  @override
  String get wizardReviewFlipAuto => 'Auto';

  @override
  String get wizardReviewFlipPrompt => 'Prompt me';

  @override
  String get wizardReviewFlipNever => 'Never';

  @override
  String get wizardReviewRowSettle => 'Settle time';

  @override
  String get wizardReviewRowRange => 'Range';

  @override
  String get wizardReviewRowReversed => 'Reversed';

  @override
  String get wizardReviewRowGuiderAddress => 'Address';

  @override
  String get wizardReviewRowDither => 'Dither';

  @override
  String wizardReviewDitherPx(String pixels) {
    return '$pixels main-camera pixels';
  }

  @override
  String get wizardReviewRowSettleTolerance => 'Settle tolerance';

  @override
  String get wizardReviewRowSolver => 'Solver';

  @override
  String get wizardReviewBuiltIn => 'Built in';

  @override
  String get wizardReviewRowStarDatabase => 'Star database';

  @override
  String get wizardReviewStandardFolder => 'Standard folder on the rig';

  @override
  String get wizardReviewRowSearchRadius => 'Search radius';

  @override
  String get wizardReviewRowDownsample => 'Downsample';

  @override
  String get wizardReviewRowExposure => 'Exposure';

  @override
  String get wizardReviewRowFocusSteps => 'Steps';

  @override
  String wizardReviewStepsEachSide(int count) {
    return '$count on each side of focus';
  }

  @override
  String get wizardReviewRowFolder => 'Folder';

  @override
  String get wizardReviewRowFormat => 'Format';

  @override
  String get wizardReviewRowCompression => 'Compression';

  @override
  String get wizardReviewCompressionOn => 'On, without quality loss';

  @override
  String get wizardReviewCompressionOff => 'Off';

  @override
  String get wizardReviewCompressionFits =>
      'Not compressed (FITS files never are)';

  @override
  String get wizardReviewRowFileNames => 'File names';

  @override
  String wizardReviewFileNameExample(String path) {
    return 'For example: $path';
  }

  @override
  String get wizardReviewRowFrameType => 'Frame type';

  @override
  String get wizardReviewFrameLight => 'Light';

  @override
  String get wizardReviewFrameDark => 'Dark';

  @override
  String get wizardReviewFrameBias => 'Bias';

  @override
  String get wizardReviewFrameFlat => 'Flat';

  @override
  String get wizardReviewRowUnsafe => 'When it turns unsafe';

  @override
  String get wizardReviewUnsafePause =>
      'Pause the plan, park and close the dome';

  @override
  String get wizardReviewUnsafePark => 'Park; the plan carries on';

  @override
  String get wizardReviewUnsafeAbort => 'Stop the plan and park';

  @override
  String get wizardReviewUnsafeIgnore => 'Nothing; imaging carries on';

  @override
  String get wizardReviewRowSafeAgain => 'When it is safe again';

  @override
  String wizardReviewResumeAfter(int minutes) {
    return 'Carry on after $minutes min; with a dome, only if it is open';
  }

  @override
  String get wizardReviewStayPaused => 'Stay paused until you resume';

  @override
  String get wizardReviewRowHorizon => 'Lowest target altitude';

  @override
  String get wizardReviewOwnHorizon => 'Your measured horizon';

  @override
  String get wizardReviewRowTwilight => 'Dark enough at';

  @override
  String get wizardReviewTwilightCivil =>
      'Civil twilight (sun 6° below the horizon)';

  @override
  String get wizardReviewTwilightNautical =>
      'Nautical twilight (sun 12° below the horizon)';

  @override
  String get wizardReviewTwilightAstronomical =>
      'Astronomical twilight (sun 18° below the horizon)';

  @override
  String get wizardReviewSolverTitle => 'Plate-solver star database';

  @override
  String get wizardReviewRecheck => 'Recheck';

  @override
  String get wizardReviewSolverNoRig =>
      'No rig in reach: the database is chosen when the profile reaches a rig.';

  @override
  String get wizardReviewSolverWorking => 'Working out the field of view…';

  @override
  String wizardReviewSolverDownload(String size) {
    return 'Download after setup ($size, the rig needs internet once)';
  }

  @override
  String get wizardReviewSolverDownloadNote =>
      'Runs on the rig in the background; progress in Settings → Sky data.';

  @override
  String wizardReviewSolverTooNarrow(String field, String reason) {
    return '$field — cannot plate-solve. $reason';
  }

  @override
  String get wizardReviewRoleGuideCamera => 'Guide camera';

  @override
  String get wizardReviewRoleCamera => 'Camera';

  @override
  String wizardReviewSolverField(String role, String fov, String band) {
    return '$role: $fov° field ($band)';
  }

  @override
  String get wizardReviewAlreadyOnRig => 'already on the rig';

  @override
  String get wizardDiscoveryIntro =>
      'ARA speaks ASCOM Alpaca only. INDI/INDIGO users connect through a bridge (AlpacaPi, INDIGO Sky\'s -A Alpaca server). Leave the address blank to let Ara auto-discover devices over UDP.';

  @override
  String get wizardDiscoveryAddressLabel => 'AlpacaBridge address';

  @override
  String get wizardDiscoveryAddressHint =>
      'auto-discover (UDP 32227) — or host:port to override';

  @override
  String get wizardDiscoveryDetecting => 'Detecting…';

  @override
  String get wizardDiscoveryRetryDetection => 'Retry detection';

  @override
  String get wizardDiscoveryNotDetected => 'AlpacaBridge not detected.';

  @override
  String get wizardDiscoveryNotDetectedBody =>
      'AlpacaBridge is ARA\'s equipment hub. It should have been installed alongside ARA Core via apt. If it wasn\'t, install it on Ara host, then retry:';

  @override
  String wizardDiscoveryGear(String device, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count cameras',
      one: '1 camera',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count mounts',
      one: '1 mount',
    );
    String _temp2 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count focusers',
      one: '1 focuser',
    );
    String _temp3 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count filter wheels',
      one: '1 filter wheel',
    );
    String _temp4 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count rotators',
      one: '1 rotator',
    );
    String _temp5 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count flat panels',
      one: '1 flat panel',
    );
    String _temp6 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count domes',
      one: '1 dome',
    );
    String _temp7 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count weather devices',
      one: '1 weather device',
    );
    String _temp8 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count safety monitors',
      one: '1 safety monitor',
    );
    String _temp9 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count switches',
      one: '1 switch',
    );
    String _temp10 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count devices',
      one: '1 device',
    );
    String _temp11 = intl.Intl.selectLogic(device, {
      'camera': '$_temp0',
      'mount': '$_temp1',
      'focuser': '$_temp2',
      'filterWheel': '$_temp3',
      'rotator': '$_temp4',
      'flatPanel': '$_temp5',
      'dome': '$_temp6',
      'weather': '$_temp7',
      'safetyMonitor': '$_temp8',
      'switchDevice': '$_temp9',
      'other': '$_temp10',
    });
    return '$_temp11';
  }

  @override
  String wizardDiscoveryAnd(String first, String last) {
    return '$first and $last';
  }

  @override
  String wizardDiscoveryFound(String list) {
    return 'AlpacaBridge found — offering $list. Each one is checked when you connect it on the next steps.';
  }

  @override
  String get wizardDiscoveryFoundNone =>
      'AlpacaBridge found — no devices yet. Plug in your gear and press Retry detection, or continue and add it later.';

  @override
  String wizardDiscoveryDetails(String details) {
    return 'Details: $details';
  }

  @override
  String get wizardDiscoverySkipTipOn =>
      'Continue with the address above; detection is skipped.';

  @override
  String get wizardDiscoverySkipTipOff =>
      'Enter your bridge\'s host:port above to enable.';

  @override
  String get wizardDiscoverySkipped => 'Continuing with the address override.';

  @override
  String get wizardDiscoverySkip =>
      'Skip — I\'m using a non-standard bridge address';

  @override
  String wizardDiscoveryChoose(String slot) {
    return 'Choose $slot';
  }

  @override
  String get wizardDiscoveryRescan => 'Re-scan';

  @override
  String get wizardDiscoveryNone => '— None';

  @override
  String get wizardDiscoveryNoneNote => 'Don\'t use this device type';

  @override
  String get wizardDiscoveryFailed => 'Discovery failed';

  @override
  String get wizardDiscoveryNoRig =>
      'Connect to your rig to look for equipment.';

  @override
  String get wizardDiscoveryNoDevices => 'No devices found';

  @override
  String get wizardDiscoveryNoDevicesDetail =>
      'Make sure the driver is running and reachable on Ara\'s subnet, then re-scan.';

  @override
  String wizardDiscoveryDeviceLine(String address, int number) {
    return '$address ·  device #$number\nAdvertised — connectivity is verified when you connect';
  }

  @override
  String get wizardEquipmentIntro =>
      'ARA read your gear straight from AlpacaBridge — confirm it, don\'t re-type it. Anything marked ⚠ is fixed at the source: open the device in AlpacaBridge, correct it, then Recheck.';

  @override
  String get wizardEquipmentMount => 'Mount (Telescope)';

  @override
  String get wizardEquipmentConditions => 'Observing conditions';

  @override
  String get wizardEquipmentOther => 'Other equipment';

  @override
  String wizardEquipmentNone(String device) {
    return '$device — none';
  }

  @override
  String get wizardEquipmentSwitchesNone =>
      'Switches — none (add every switch hub your rig uses)';

  @override
  String wizardEquipmentSwitches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Switches — $count assigned',
      one: 'Switches — 1 assigned',
    );
    return '$_temp0';
  }

  @override
  String get wizardEquipmentAddSwitch => 'Add switch';

  @override
  String get wizardEquipmentOpenBridge => 'Open in AlpacaBridge';

  @override
  String wizardEquipmentOpenFailed(String address) {
    return 'Couldn\'t open $address — browse to it manually.';
  }

  @override
  String wizardEquipmentSearchFailed(String reason) {
    return 'Discovery failed: $reason Check the bridge, then Re-scan.';
  }

  @override
  String wizardFactBinning(String binning) {
    return 'up to $binning';
  }

  @override
  String get wizardFactSlewRate => 'Max slew rate';

  @override
  String get wizardFactSpecSheet => 'Spec sheet';

  @override
  String get wizardFactCeiling => 'Unguided ceiling';

  @override
  String wizardFactCeilingMeasured(String exposure, String date) {
    return '$exposure · measured $date';
  }

  @override
  String wizardFactCeilingPrior(String exposure, String date) {
    return '$exposure · prior kept $date';
  }

  @override
  String get wizardFactOffsetsRead => 'read from the wheel';

  @override
  String wizardFactStepMicrons(String size) {
    return '$size µm/step';
  }

  @override
  String get wizardFactTempComp => 'Temperature compensation';

  @override
  String get wizardFactAvailable => 'available';

  @override
  String get wizardFactNotAvailable => 'not available';

  @override
  String get wizardFactOn => 'on';

  @override
  String get wizardFactOff => 'off';

  @override
  String get mountSpecEncoders => 'Encoders (no periodic error)';

  @override
  String get mountSpecErrorUnknown => 'Periodic error unknown';

  @override
  String mountSpecError(String arcsec) {
    return 'Periodic error $arcsec″ p-p';
  }

  @override
  String mountSpecErrorOver(String arcsec, String seconds) {
    return 'Periodic error $arcsec″ p-p over $seconds s';
  }

  @override
  String mountSpecSource(String source) {
    String _temp0 = intl.Intl.selectLogic(source, {
      'manufacturer': 'manufacturer',
      'measured': 'measured',
      'community': 'community',
      'other': '$source',
    });
    return '$_temp0';
  }

  @override
  String get mountSpecRow => 'Mount spec sheet';

  @override
  String get mountSpecPec => 'PEC available';

  @override
  String get mountSpecThisMount => 'This mount';

  @override
  String get mountSpecNone =>
      'No spec sheet for this mount — the first unguided run measures the ceiling from the ladder.';

  @override
  String get mountSpecNoMount => 'Mount not connected.';

  @override
  String get mountSpecReading => 'Reading the mount…';

  @override
  String get mountSpecUnreadable =>
      'Couldn\'t read the mount — check its connection.';

  @override
  String get wizardGapSensor => 'Pixel size + sensor geometry';

  @override
  String get wizardGapSensorHint =>
      'The camera did not report a usable sensor. Set it in AlpacaBridge, then Recheck.';

  @override
  String get wizardGapOpticsHint =>
      'The driver does not report it. Set it in AlpacaBridge, then Recheck.';

  @override
  String get wizardGapNoSlots =>
      'The wheel reported no slots. Set it in AlpacaBridge, then Recheck.';

  @override
  String get wizardGapNoNames =>
      'No slot has a name. Set it in AlpacaBridge, then Recheck.';

  @override
  String get wizardGapFocuserStep =>
      'Not reported (common — e.g. ZWO EAF). Autofocus works in steps.';

  @override
  String get wizardGapRotatorStep => 'Not reported (common — e.g. ZWO CAA).';

  @override
  String get wizardGapDevice => 'Device';

  @override
  String get wizardGapDeviceHint =>
      'The assigned device is not on the bridge right now. Check power + USB, then Recheck.';

  @override
  String get wizardGapConnectHint =>
      'The device never finished connecting. Check it in AlpacaBridge, then Recheck.';

  @override
  String wizardGapReadFailed(String reason) {
    return 'Reading the device failed: $reason Recheck to retry.';
  }

  @override
  String get wizardManualPixelSize => 'Pixel size (µm) — manual fallback';

  @override
  String get wizardManualPixelSizeNote =>
      'Only needed because the camera didn\'t report it.';

  @override
  String get wizardManualFocalLength => 'Focal length (mm) — manual fallback';

  @override
  String get wizardManualFocalLengthNote =>
      'Only needed because the driver didn\'t report it.';

  @override
  String get wizardManualAperture => 'Aperture (mm) — manual fallback';

  @override
  String get wizardManualFilterNames => 'Filter names — manual fallback';

  @override
  String get wizardManualFilterNamesNote =>
      'Only needed because the wheel didn\'t report its slots. Comma-separated, in slot order.';

  @override
  String get wizardCameraCooling => 'Cooling target (°C)';

  @override
  String get wizardCameraCoolingHint => 'e.g. -10';

  @override
  String get wizardCameraGain => 'Default gain';

  @override
  String get wizardCameraOffset => 'Default offset';

  @override
  String get wizardCameraReadNoise => 'Read noise (e⁻)';

  @override
  String get wizardCameraReadNoiseNote =>
      'Spec-sheet value — Alpaca doesn\'t report it. Feeds exposure planning; leave blank to set later in Settings.';

  @override
  String get wizardCameraPeakQe => 'Peak QE (%)';

  @override
  String get wizardFocuserStep => 'Step size (µm/step) — optional';

  @override
  String get wizardFocuserStepNote =>
      'Refines autofocus seeding; fine to leave blank.';

  @override
  String get wizardFocuserBacklashIn => 'Backlash in (steps)';

  @override
  String get wizardFocuserBacklashOut => 'Backlash out (steps)';

  @override
  String get wizardReducer => 'Reducer or Barlow factor';

  @override
  String get wizardReducerHint => '1 = none';

  @override
  String wizardReducerNote(String example) {
    return 'Scales the focal length: $example for a Celestron reducer, 2 for a 2× Barlow. 1 = none.';
  }

  @override
  String wizardReducerField(int mm, String width, String height) {
    return 'Effective focal length $mm mm · field $width° × $height°.';
  }

  @override
  String wizardReducerNoField(int mm) {
    return 'Effective focal length $mm mm · field known once the camera reports its sensor.';
  }

  @override
  String wizardReducerRange(String min, String max, String kept) {
    return 'Enter a factor between $min and $max× (kept $kept×).';
  }

  @override
  String get wizardGuidingIntro =>
      'Three decisions: how you guide, your exposure range, and whether to shoot the dark library now (the scope is covered anyway — perfect darks weather). Everything else is defaulted under Advanced.';

  @override
  String get wizardGuidingAddress => 'OpenAstro Guider host:port';

  @override
  String get wizardGuidingTest => 'Test connection';

  @override
  String get wizardGuidingTestNoRig =>
      'Not connected to a server — the server is what talks to OpenAstro Guider.';

  @override
  String wizardGuidingTestOk(String name, String address) {
    return 'Connected to $name at $address.';
  }

  @override
  String wizardGuidingTestNoAnswer(String address) {
    return 'No OpenAstro Guider answered at $address within 10 s. Check that OpenAstro Guider is running on that machine.';
  }

  @override
  String wizardGuidingActionReach(String address) {
    return 'reach OpenAstro Guider at $address';
  }

  @override
  String get wizardGuidingPickCamera => 'Pick a guide camera';

  @override
  String wizardGuidingKeep(String device) {
    return '(keep $device)';
  }

  @override
  String get wizardGuidingKeepCurrent => '(keep guider\'s current)';

  @override
  String get wizardGuidingNone => 'None';

  @override
  String get wizardGuidingMount => 'Guide mount (pulse target)';

  @override
  String get wizardGuidingAuxMount => 'Aux mount (optional)';

  @override
  String get wizardGuidingRotator => 'Rotator (optional)';

  @override
  String get wizardGuidingRefresh => 'Refresh choices';

  @override
  String wizardGuidingPixelSizeRead(String size) {
    return 'Pixel size: $size µm — read from the camera driver.';
  }

  @override
  String get wizardGuidingSetup => 'Guide setup';

  @override
  String get wizardGuidingOag => 'Off-axis guider (OAG)';

  @override
  String get wizardGuidingOagNoFocal =>
      'Guide focal length: derived from the main optics — fix the telescope focal length on the equipment screen first.';

  @override
  String wizardGuidingOagFocal(int mm) {
    return 'Guide focal length: $mm mm (derived from the main optics).';
  }

  @override
  String get wizardGuidingScopeFocal => 'Guide scope focal length (mm)';

  @override
  String get wizardGuidingRange => 'Guide exposure range';

  @override
  String get wizardGuidingShortest => 'Shortest';

  @override
  String get wizardGuidingLongest => 'Longest';

  @override
  String get wizardGuidingRangeBad =>
      'Shortest exposure must not exceed the longest.';

  @override
  String get wizardGuidingRangeNote =>
      'One choice, two consumers: the dark library covers exactly this range, and guiding stays within it — they can never disagree. Fast mounts (iOptron-class) often guide best short (0.5–2 s); slower mounts may want 2–4 s.';

  @override
  String get wizardGuidingPixelSize => 'Guide pixel size (µm)';

  @override
  String get wizardGuidingPixelSizeNote =>
      'Normally read from the camera driver — only needed for a non-Alpaca guide camera.';

  @override
  String get wizardGuidingDither => 'Dither (main-camera pixels)';

  @override
  String get wizardGuidingSettleTolerance => 'Settle tolerance (arc-seconds)';

  @override
  String get wizardGuidingSettleTime => 'Settle time (s)';

  @override
  String get planRecent => 'RECENT';

  @override
  String get planNotUpTonight => 'not up tonight';

  @override
  String get planNotAbove30 => 'Not above 30° tonight';

  @override
  String planHoursLeft(String hours) {
    return '$hours h left above 30°';
  }

  @override
  String planFramesFit(int fits) {
    return 'Fits $fits of them before 30°/dawn';
  }

  @override
  String get polarNoisyMeasurement =>
      'Noisy measurement: the solves at one point scattered more than 3″, even after a retake. Check focus and seeing, or take more frames per point.';

  @override
  String get polarShiftTitle =>
      'The mount or the camera shifted while the bolts were turned';

  @override
  String get polarShiftBody =>
      'The mount may have slipped, the tripod may lean, or the camera may have turned in its holder. These numbers no longer count. Take your hands off the mount, then measure again. The mount will move.';

  @override
  String get polarMeasureAgain => 'Measure again';

  @override
  String get polarActionMeasureAgain => 'measure again';

  @override
  String get polarTurnNotClean =>
      'The mount did not turn cleanly during this check, so its result is less sure. Check that nothing is loose, then tap Adjust again to measure again.';

  @override
  String get polarCameraMovesReadout =>
      'The guide scope or the camera moves while the mount turns, so these numbers are only rough. Tighten both, and their cables, then start again.';

  @override
  String get polarVerdictNotRated => 'Not rated';

  @override
  String get polarVerdictNotRatedMeaning =>
      'The guide scope or the camera moves while the mount turns, so this error is only rough. Tighten both, and their cables, then tap Adjust again.';

  @override
  String get polarAlignerStopMountShifted =>
      'The mount or the camera shifted, so Ara stopped the motors. They start again after Measure again.';

  @override
  String polarErrorWithSigma(String value, String sigma) {
    return '$value ± $sigma';
  }

  @override
  String polarUnconfirmedBySigma(String tolerance, String sigma) {
    return 'Inside your $tolerance′ tolerance, but at ± $sigma this measurement can\'t confirm the alignment. Larger turns help most: 20° in place of 10° cuts the uncertainty about four times (Polar align turn in Settings).';
  }

  @override
  String polarAlignerConvergedUnconfirmed(String tolerance, String sigma) {
    return 'The motors stopped inside your $tolerance′ tolerance, but at ± $sigma this measurement can\'t confirm the alignment. More moves cannot help; larger turns do (20° in place of 10° cuts the uncertainty about four times), so start again with a larger turn.';
  }

  @override
  String paResidualDetailDisagreeSigma(
    String align,
    String alignSigma,
    String guiding,
    String guidingSigma,
  ) {
    return 'Polar Align and guiding disagree ($align ± $alignSigma vs at least $guiding ± $guidingSigma), by more than their combined uncertainty. The mount shifted since the alignment, the guide scope bends as the mount turns, or the Polar Align figure is too low. Run Polar Align again.';
  }

  @override
  String get polarKnobCamera => 'Camera';

  @override
  String get polarKnobCameraGuide => 'Guide camera';

  @override
  String get polarKnobCameraMain => 'Main camera';

  @override
  String get polarKnobFramesPerPoint => 'Frames per point (1 to 5)';

  @override
  String get polarKnobFramesPerPointHint =>
      'Averaged; a point scattered over 3″ is retaken once';

  @override
  String get polarKnobSection => 'Polar align';

  @override
  String get polarKnobTolerance => 'Tolerance (arcmin, 0.1 to 10)';

  @override
  String get polarKnobMainExposure => 'Main camera exposure (s, 0.1 to 60)';

  @override
  String get polarKnobToleranceHint =>
      'A Polar Aligner\'s motors stop once the error is inside it';

  @override
  String get polarAligner => 'Polar Aligner';

  @override
  String polarAlignerIdle(String tolerance) {
    return 'After Start, Ara measures, makes a small test move on each axis, then turns the motors until the error is inside your $tolerance′ tolerance.';
  }

  @override
  String get polarAlignerByHand => 'Motors off. Turn the bolts by hand.';

  @override
  String polarAlignerTestMove(String axis, String amount, String direction) {
    return 'Test move · $axis $amount′ $direction';
  }

  @override
  String polarAlignerMoving(String axis, String amount, String direction) {
    return 'Moving $axis $amount′ $direction';
  }

  @override
  String polarAlignerSettling(String seconds) {
    return 'Letting the mount settle · $seconds s';
  }

  @override
  String get polarAlignerMeasuring => 'Measuring the new error…';

  @override
  String get polarAlignerHoming => 'Going back to its zero…';

  @override
  String polarAlignerConverged(int moves, String tolerance) {
    String _temp0 = intl.Intl.pluralLogic(
      moves,
      locale: localeName,
      other: 'Inside your $tolerance′ tolerance after $moves moves.',
      one: 'Inside your $tolerance′ tolerance after 1 move.',
    );
    return '$_temp0 Finish with Done. If the error drifts out, the motors correct again.';
  }

  @override
  String polarAlignerConvergedPlain(int moves) {
    String _temp0 = intl.Intl.pluralLogic(
      moves,
      locale: localeName,
      other: 'Inside your tolerance after $moves moves.',
      one: 'Inside your tolerance after 1 move.',
    );
    return '$_temp0 If the error drifts out, the motors correct again.';
  }

  @override
  String get polarAlignerAxisAzimuth => 'azimuth';

  @override
  String get polarAlignerAxisAltitude => 'altitude';

  @override
  String get polarAlignerEast => 'east';

  @override
  String get polarAlignerWest => 'west';

  @override
  String get polarAlignerUp => 'up';

  @override
  String get polarAlignerDown => 'down';

  @override
  String polarAlignerPosition(String azimuth, String altitude) {
    return 'From its zero: azimuth $azimuth · altitude $altitude';
  }

  @override
  String get polarAlignerNoPosition =>
      'This device doesn\'t report its position.';

  @override
  String get polarAlignerCarryOn =>
      'Carry on by hand: the arrows show which bolt to turn.';

  @override
  String get polarAlignerStopMotors => 'Stop motors';

  @override
  String get polarAlignerHome => 'Home';

  @override
  String get polarAlignerResume => 'Resume';

  @override
  String get polarAlignerLinkLostCaption =>
      'Resume once it answers again. Home comes back then.';

  @override
  String get polarAlignerNotDrivableLoop =>
      'Ara can\'t move this Polar Aligner yet: it only runs its own alignment.';

  @override
  String get polarAlignerNotDrivableInfo =>
      'Ara couldn\'t read what this Polar Aligner can do, so it won\'t move it.';

  @override
  String get polarAlignerTurnByHand => 'Turn the bolts by hand.';

  @override
  String polarAlignerStopWrongDirection(String axis) {
    return 'A move on $axis went the wrong way, so Ara stopped the motors. The Polar Aligner may be set up reversed on that axis.';
  }

  @override
  String polarAlignerStopWrongScale(String axis) {
    return 'A move on $axis didn\'t go the distance asked, so Ara stopped the motors. Check the Polar Aligner\'s step setting.';
  }

  @override
  String polarAlignerStopDeviceFault(String text) {
    return 'The Polar Aligner reported a fault: “$text”.';
  }

  @override
  String polarAlignerStopNotCalibrated(String text) {
    return 'The Polar Aligner isn\'t calibrated, so it refused to move: “$text”. Calibrate it in its own app, then Resume.';
  }

  @override
  String polarAlignerStopDeviceRefused(String text) {
    return 'The Polar Aligner refused the move: “$text”.';
  }

  @override
  String get polarAlignerStopDiverging =>
      'The error grew after two corrections in a row, so Ara stopped the motors.';

  @override
  String get polarAlignerStopTimeout =>
      'The Polar Aligner was still moving after 60 s, so Ara stopped it.';

  @override
  String get polarAlignerStopLinkLost =>
      'Lost the link to the Polar Aligner. Ara stops its motors as soon as it answers again.';

  @override
  String get polarAlignerStopMountTracking =>
      'The Polar Aligner can\'t move while the mount tracks. Turn tracking off in the Mount window, then Resume.';

  @override
  String get polarAlignerStopMountSlewing =>
      'The Polar Aligner can\'t move while the mount slews. Resume once the mount stops.';

  @override
  String get polarAlignerStopByUser => 'You stopped the motors.';

  @override
  String get polarAlignerStopNotConfirmed =>
      'Ara sent Stop, but the Polar Aligner didn\'t confirm its motors stopped. Cut its power if it still moves. Ara sends Stop again at each measurement.';

  @override
  String get polarAlignerStopConfirmed =>
      'The Polar Aligner has now confirmed its motors stopped. Ara won\'t move them again until you Resume.';

  @override
  String get polarAlignerStopTravelLimit =>
      'The Polar Aligner has moved as far as one run allows, so Ara stopped the motors. Check the alignment by hand.';

  @override
  String get polarAlignerStopMoveLimit =>
      'The Polar Aligner made 40 moves without reaching your tolerance, so Ara stopped the motors.';

  @override
  String get polarAlignerStopUnknown => 'Ara stopped the motors.';

  @override
  String polarAlignerStopUnknownText(String text) {
    return 'Ara stopped the motors: “$text”.';
  }

  @override
  String get polarAlignerStopped => 'Stopped';

  @override
  String get polarAlignerReady => 'Ready';

  @override
  String get polarAlignerCantDrive => 'Can\'t drive yet';

  @override
  String get polarAlignerCantRead => 'Can\'t read it';

  @override
  String get polarAlignerNone => 'None';

  @override
  String get polarAlignerFoundNone =>
      'No connected device offers polar-alignment moves. Polar align shows the turns and you make them.';

  @override
  String get polarAlignerFoundMount =>
      'Found on the mount: its motors are built in.';

  @override
  String get polarAlignerFoundBase => 'Found on the polar base.';

  @override
  String get polarAlignerTurnedBy => 'Turned by';

  @override
  String get polarAlignerMotors => 'Motors';

  @override
  String get polarAlignerByHandOption => 'By hand';

  @override
  String get polarAlignerMotorsCaption =>
      'Polar align turns the motors after each measurement.';

  @override
  String get polarAlignerHandCaption =>
      'Polar align shows the turns and you make them.';

  @override
  String get polarAlignerActionResume => 'resume the motors';

  @override
  String get polarAlignerActionHome => 'send the Polar Aligner home';

  @override
  String get polarKnobAlignerAuto => 'Correct with the Polar Aligner\'s motors';

  @override
  String get polarKnobAlignerAutoOn =>
      'On a rig with a Polar Aligner, Polar align turns its motors after each measurement';

  @override
  String get polarKnobAlignerAutoOff =>
      'Off: Polar align shows the turns and you make them';

  @override
  String get polarAdvancedTitle => 'Advanced';

  @override
  String polarAdvancedRange(String min, String max) {
    return '$min to $max';
  }

  @override
  String polarAdvancedOutOfRange(String range) {
    return 'Out of range: use $range';
  }

  @override
  String polarAdvancedSaveFailed(String reason) {
    return '$reason The field is back to the rig\'s value.';
  }

  @override
  String get estopFailPolarAligner =>
      'POLAR ALIGNER MAY STILL BE MOVING (stop failed)';

  @override
  String get bestNav => 'Best';

  @override
  String get bestTitle => 'Tonight\'s Best';

  @override
  String bestSubtitle(String time) {
    return 'for the rest of tonight · updated $time';
  }

  @override
  String get phoneSearch => 'Search';

  @override
  String get phoneSessions => 'Sessions';

  @override
  String get phoneCatalogs => 'Catalogs';

  @override
  String get phoneMoveMount => 'Move the mount?';

  @override
  String get phoneFilter => 'Filter';

  @override
  String phoneFilterCount(int count) {
    return 'Filter · $count';
  }

  @override
  String bestSortedBy(String sort) {
    return 'Sort: $sort';
  }

  @override
  String get bestSortScoreHint => 'Height, time left, moon and fit together';

  @override
  String get bestSortHoursHint => 'Most time left before dawn';

  @override
  String get bestSortTransitHint => 'Reaches its highest point first';

  @override
  String get bestSortAltitudeHint => 'Highest in the sky right now';

  @override
  String bestAbove(int deg) {
    return 'above $deg°';
  }

  @override
  String bestShowTargets(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Show $count targets',
      one: 'Show 1 target',
    );
    return '$_temp0';
  }

  @override
  String bestHoursLeft(String hours) {
    return '$hours h left';
  }

  @override
  String bestHoursShort(String hours) {
    return '$hours h';
  }

  @override
  String bestFrom(String time) {
    return 'from $time';
  }

  @override
  String get bestFactLeft => 'left tonight';

  @override
  String get bestFactHighest => 'highest';

  @override
  String get bestFactPeak => 'at its best';

  @override
  String get bestFactWindow => 'Can be imaged';

  @override
  String get bestWhyHead => 'Why it is on the list';

  @override
  String get bestShowSky => 'Show on the Sky Map';

  @override
  String get bestSeeAll => 'See all';

  @override
  String get bestRefresh => 'Refresh';

  @override
  String get bestSort => 'Sort';

  @override
  String get bestSortScore => 'Best';

  @override
  String get bestSortTransit => 'Transit';

  @override
  String get bestSortAltitude => 'Altitude now';

  @override
  String get bestType => 'Type';

  @override
  String get bestTypeAll => 'All';

  @override
  String get bestTypeGalaxy => 'Galaxy';

  @override
  String get bestTypeNebula => 'Nebula';

  @override
  String get bestTypeCluster => 'Cluster';

  @override
  String get bestTypePlanetary => 'Planetary nebula';

  @override
  String get bestTypeOther => 'Other';

  @override
  String get bestShow => 'Show';

  @override
  String get bestShowAll => 'All night';

  @override
  String get bestShowUp => 'Up now';

  @override
  String get bestPeak => 'Peak altitude (at transit)';

  @override
  String get bestPeakAny => 'Any';

  @override
  String bestPeakDeg(int deg) {
    return '$deg°';
  }

  @override
  String get bestHours => 'Imaging hours';

  @override
  String get bestHoursAny => 'Any time';

  @override
  String get bestHoursPick => 'Pick hours';

  @override
  String bestHoursRange(String from, String to) {
    return '$from-$to';
  }

  @override
  String get bestHoursFromHelp => 'Imaging starts';

  @override
  String get bestHoursToHelp => 'Imaging ends';

  @override
  String get bestField => 'Field';

  @override
  String get bestFitsOn => 'Fits my field';

  @override
  String get bestFitsOff => 'All fields';

  @override
  String get bestFieldUnknown =>
      'Field not known. Set your camera and telescope in Settings.';

  @override
  String bestCount(int shown, int total) {
    return '$shown of $total Targets';
  }

  @override
  String get bestDirection => 'Direction';

  @override
  String bestDirectionNote(String counted) {
    String _temp0 = intl.Intl.selectLogic(counted, {
      'now': 'Stands there for an hour or more from now on.',
      'hours': 'Stands there for an hour or more in your imaging hours.',
      'both': 'Stands there for an hour or more from now on, in your imaging hours.',
      'other': 'Stands there for an hour or more of the whole night.',
    });
    return '$_temp0';
  }

  @override
  String bestCurve(String time, int deg, String direction) {
    return 'Highest tonight at $time: $deg°, $direction';
  }

  @override
  String get bestCurveRising => 'Rising now';

  @override
  String get bestCurveSinking => 'Sinking now';

  @override
  String compassWord(String point) {
    String _temp0 = intl.Intl.selectLogic(point, {
      'n': 'north',
      'ne': 'northeast',
      'e': 'east',
      'se': 'southeast',
      's': 'south',
      'sw': 'southwest',
      'w': 'west',
      'other': 'northwest',
    });
    return '$_temp0';
  }

  @override
  String get bestKept => 'Sort and filters are kept on this device.';

  @override
  String get bestFitTooSmall => 'Too small';

  @override
  String get bestFitFills => 'Fills the frame';

  @override
  String get bestFitMosaic => 'Needs a mosaic';

  @override
  String bestWindow(String range) {
    return 'Best $range';
  }

  @override
  String bestHighest(int deg) {
    return 'Highest $deg°';
  }

  @override
  String get bestNowBelow => 'Now: below the horizon';

  @override
  String bestMoon(int deg) {
    return 'Moon $deg° away: brighter sky';
  }

  @override
  String get bestInQueue => 'In Queue';

  @override
  String get bestCollected => 'Collected';

  @override
  String get bestImage => 'Image this';

  @override
  String get bestAddToQueue => 'Add to Queue';

  @override
  String bestAdded(String name) {
    return '$name added to the Queue';
  }

  @override
  String get bestNoneTitle => 'Nothing well placed tonight';

  @override
  String get bestNoneBody =>
      'No Target stays above 30° long enough for this rig tonight. Try again tomorrow, or search for a Target by name.';

  @override
  String get bestNoFullDarkBody =>
      'Ara lists Targets only for hours of full dark. You can still search for a Target by name.';

  @override
  String get bestSearch => 'Search';

  @override
  String get bestNoSiteTitle => 'Set your site';

  @override
  String get bestNoSiteBody =>
      'Tonight\'s Best ranks by where you are. Add your site and the list fills in.';

  @override
  String get bestSetSite => 'Set site';

  @override
  String get bestNoMatchTitle => 'No Targets match';

  @override
  String get bestNoMatchBody => 'Your filters hide every Target.';

  @override
  String get bestClearFilters => 'Clear filters';

  @override
  String get bestRigOff => 'Rig not connected';

  @override
  String get bestOffline =>
      'Planning offline: ranked from your saved site and telescope. Image this plans now; the rig runs it later.';

  @override
  String get bestLoadFailed => 'Could not rank tonight\'s Targets.';

  @override
  String get bestRetry => 'Try again';

  @override
  String get refusalNoCamera =>
      'No camera is connected. Connect one in Camera settings, then try again.';

  @override
  String get refusalCameraBusy =>
      'The camera is busy with an exposure. Try again once it has read out.';

  @override
  String get refusalGateStuck =>
      'The camera is stuck mid-capture. Restart Ara on your rig to clear it.';

  @override
  String get refusalCenterInProgress =>
      'Another centering is already running. Wait for it, or cancel it, before centering on a different target.';

  @override
  String refusalOpticsNotSet(String missing) {
    String _temp0 = intl.Intl.selectLogic(missing, {
      'focal_length':
          'The telescope focal length is not set. Set it in Optics.',
      'pixel_size': 'The camera pixel size is not set. Set it in Optics.',
      'other': 'The telescope focal length and camera pixel size are not set. Set them in Optics.',
    });
    return '$_temp0';
  }

  @override
  String get refusalSolverNotSet =>
      'The plate solver is not set up. Check its path in Plate solving settings.';

  @override
  String get refusalCaptureSettingsUnsupported =>
      'The camera cannot take that exposure or binning. Try a different one.';

  @override
  String get refusalStorageUnavailable =>
      'There is no storage disk. Plug in your disk, or choose one in Storage settings, then try again.';

  @override
  String refusalStorageFull(String free) {
    return 'The storage disk is full: $free GB free. Free some space, or choose another disk in Storage settings, then try again.';
  }

  @override
  String get refusalBahtinovFocusActive =>
      'The Bahtinov readout is running. Finish it and take the mask off, then try again.';

  @override
  String refusalDomeNotOpen(String dome) {
    String _temp0 = intl.Intl.selectLogic(dome, {
      'closed': 'The dome is closed. Open it, then press Resume.',
      'not_seen': 'Ara cannot see whether the dome is open. Open it fully and connect it again, then press Resume.',
      'still_unsafe': 'It is still unsafe. When it is safe again, open the dome and press Resume.',
      'other': 'The dome is not fully open. Open it fully, then press Resume.',
    });
    return '$_temp0';
  }

  @override
  String get safetyAutoResumeDomeHint =>
      'With a dome, the plan goes on by itself only if the dome reads fully open. Ara never opens it: open it yourself, then press Resume.';

  @override
  String get safetyUnattendedShutdownHint =>
      'If a run pauses awaiting your attention and nobody responds within the wait window, Ara parks the mount, warms the cooler and disconnects the equipment. Any command, or simply opening the app, starts the wait again for as long as the run still waits for you. Resume or Stop ends it.';

  @override
  String get refusalNoTargetInHand =>
      'The plan is not on a target right now, so there is none to skip.';

  @override
  String get refusalFrameCatalogUnavailable =>
      'Ara on your rig cannot add frames to its library right now. Restart Ara on your rig, then try again.';

  @override
  String get refusalOffsetCalibrationActive =>
      'A focus offset calibration is running. Stop it, or let it finish, then try again.';

  @override
  String refusalAnotherRoutineRunning(String routine) {
    String _temp0 = intl.Intl.selectLogic(routine, {
      'plan': 'A plan is running.',
      'polar_align': 'Polar alignment is running.',
      'center': 'Centering is running.',
      'end_night': 'End Night is running.',
      'guiding_step': 'The Guiding step is running.',
      'guiding': 'Guiding is running.',
      'position_check': 'The check of the mount\'s position is running.',
      'offset_calibration': 'A focus offset calibration is running.',
      'autofocus': 'Autofocus is running.',
      'bahtinov': 'The Bahtinov readout is running.',
      'guide_focus': 'The guide camera\'s live focus is running.',
      'guide_darks': 'The guide dark build is running.',
      'rotation': 'The Rotate camera readout is running.',
      'live_view': 'Live View is running.',
      'other': 'A plan or another routine is using a camera or the focuser.',
    });
    return '$_temp0 Stop it, or let it finish, then try again.';
  }

  @override
  String get refusalGuideCameraPutBack =>
      'Ara is putting the guide camera\'s settings back. Try again in a moment.';

  @override
  String refusalDevicesNotConnected(String missing) {
    String _temp0 = intl.Intl.selectLogic(missing, {
      'camera_focuser': 'The camera and the focuser are not connected.',
      'camera_filter_wheel':
          'The camera and the filter wheel are not connected.',
      'focuser_filter_wheel':
          'The focuser and the filter wheel are not connected.',
      'other':
          'The camera, the focuser and the filter wheel are not connected.',
    });
    return '$_temp0 Connect them, then try again.';
  }

  @override
  String get refusalFocuserNotConnected =>
      'No focuser is connected. Connect it, then try again.';

  @override
  String get refusalFilterWheelNotConnected =>
      'No filter wheel is connected. Connect it, then try again.';

  @override
  String get refusalNotManualFilterWheel =>
      'The manual filter wheel is not in use, so there is no hand swap to confirm or cancel.';

  @override
  String get refusalManualWheelNoFilters =>
      'The manual filter wheel has no filters yet. Name them in Filter wheel settings, then try again.';

  @override
  String get refusalGuideCameraInUse =>
      'That is the guide camera, and the guider is using it. Two programs on one camera break guiding. Pick another camera, or disconnect the guider first. To focus the guide camera, use its live focus instead.';

  @override
  String get refusalGuideBinningUnknown =>
      'The guider does not say which binning the guide camera uses, so Ara builds no darks. Check that the guide camera is connected, then try again.';

  @override
  String get refusalOffsetCalibrationNotRunning =>
      'No focus offset calibration is running, so there is nothing to stop.';

  @override
  String get refusalOffsetCalibrationNoResults =>
      'There are no newly measured focus offsets to save or discard.';

  @override
  String get refusalAutofocusNotRunning =>
      'No autofocus is running, so there is nothing to cancel.';

  @override
  String get runNowhereToSaveTitle => 'Can\'t save frames';

  @override
  String get paletteActionStartTracking => 'start tracking';

  @override
  String get paletteActionCoolerOff => 'switch the cooler off';

  @override
  String get paletteDeviceNotReady =>
      'the device is not connected, or busy with another command.';

  @override
  String refusalBelowHorizonLimit(String altitude, String limit) {
    return 'That target is at $altitude°, below your $limit° horizon limit. Pick a higher target, or lower the horizon limit.';
  }

  @override
  String refusalCounterweightLimit(
    String hourAngle,
    String angle,
    String limit,
  ) {
    return 'That target is below the pole, at hour angle $hourAngle h: the counterweight would swing $angle° up from hanging straight down, past the $limit° limit. Pick another target, or wait until this one is higher.';
  }

  @override
  String refusalAboveClearanceLimit(String altitude, String limit) {
    return 'That target is at $altitude°, at or above your $limit° clearance limit, where the camera can reach the mount. Pick a lower target, or try again when it is lower.';
  }

  @override
  String get refusalEndNightInProgress =>
      'End Night is already running. Wait for it to finish, or cancel it, before starting it again.';

  @override
  String refusalAnotherPlanRunning(String which, String name) {
    String _temp0 = intl.Intl.selectLogic(which, {
      'named':
          'Not started: the plan \"$name\" is not over yet. Stop it first.',
      'other': 'Not started: another plan is not over yet. Stop it first.',
    });
    return '$_temp0';
  }

  @override
  String refusalAnotherPlanStopping(String which, String name) {
    String _temp0 = intl.Intl.selectLogic(which, {
      'named':
          'Not started: the plan \"$name\" is still stopping. Try again in a moment.',
      'other':
          'Not started: another plan is still stopping. Try again in a moment.',
    });
    return '$_temp0';
  }

  @override
  String get refusalMountPositionUnverified =>
      'The mount\'s position is unverified: it may have lost power, and it reports Home wherever it points. Press Home (stop a running or paused plan first), then, after Home, confirm by eye that the mount is really at Home: its own position may be wrong, so a Home alone does not trust it. If the mount has no Home in Ara, run its zero search from its hand controller or app, then confirm Home.';

  @override
  String get refusalMountPositionNotReadYet =>
      'The mount\'s position is not confirmed yet: it was just connected, or a reading is being checked against the next one. Try again in a few seconds.';

  @override
  String get refusalMountPositionSensorSearch =>
      'The mount\'s position is unverified: it may have lost power, or its position jumped. Press Home (stop a running or paused plan first): this mount searches for its home sensor, so the position is trusted again once the mount is seen to move and then reports Home.';

  @override
  String get refusalMountPositionStopUnconfirmed =>
      'The mount\'s position is unverified: Ara could not confirm that the mount stopped after polar alignment moved it, or the mount reconnected while polar alignment ran. Press Home (stop a running or paused plan first): the position is trusted again once the mount is seen to move and then reports Home. If the mount has no Home in Ara, run its zero search from its hand controller or app, then confirm Home.';

  @override
  String get mountPositionUnverifiedTitle => 'Mount position unverified';

  @override
  String get mountPositionUnverifiedBody =>
      'The mount may have lost power: it reports Home wherever it points. GoTo, Park and Polar Align are blocked. Home, Stop, the direction pad and tracking still work.';

  @override
  String get mountPositionUnverifiedRunZeroSearch =>
      'This mount cannot find Home from Ara: run its zero search from its hand controller or app. When it reports Home, confirm it here.';

  @override
  String get mountPositionUnverifiedPressHome =>
      'Press Home (stop a running or paused plan first). After Home, confirm by eye that the mount is really at Home: its own position may be wrong, so a Home alone does not trust it.';

  @override
  String get mountPositionStopUnconfirmedPressHome =>
      'Press Home (stop a running or paused plan first): the position is trusted again once the mount is seen to move and then reports Home.';

  @override
  String get mountPositionSensorSearchPressHome =>
      'Press Home (stop a running or paused plan first): this mount searches for its home sensor, so the position is trusted again once the mount is seen to move and then reports Home.';

  @override
  String get mountPositionStopUnconfirmedBody =>
      'Ara could not confirm that the mount stopped after polar alignment moved it, or the mount reconnected while polar alignment ran, so it may have moved on. GoTo, Park and Polar Align are blocked. Home, Stop, the direction pad and tracking still work.';

  @override
  String get mountConfirmAtHome => 'The mount IS at Home';

  @override
  String get mountConfirmAtHomeQuestion =>
      'Is the mount physically at Home, counterweights down and the tube along the polar axis? Confirm only if you checked it by eye.';

  @override
  String get mountConfirmAtHomeYes => 'Yes, it is at Home';

  @override
  String get mountCouldntConfirmHome => 'Couldn\'t confirm Home';

  @override
  String get refusalPolarAlignMountParked =>
      'The mount is parked. Unpark it and send it Home first.';

  @override
  String get refusalPolarAlignNotHome =>
      'The mount is not at Home. Send it Home first, then start polar alignment.';

  @override
  String get refusalPolarAlignMovingMount =>
      'Polar alignment is using the mount. Stop polar alignment first. While the mount moves, you can also tap Stop Mount.';

  @override
  String polarAlignStoppedFromOutside(String by) {
    String _temp0 = intl.Intl.selectLogic(by, {
      'user_request': 'The mount was stopped from outside polar alignment (Stop Mount). Polar alignment ended. Start again when ready.',
      'emergency_stop': 'Emergency Stop stopped the mount. Polar alignment ended. Start again when ready.',
      'watchdog': 'The meridian-flip watchdog stopped the mount. Polar alignment ended. Check the mount, then start again.',
      'park': 'The mount was parked from outside polar alignment. Polar alignment ended. Unpark it and start again when ready.',
      'findhome': 'The mount was sent Home from outside polar alignment. Polar alignment ended. Start again when ready.',
      'pad_stop': 'The mount was stopped from the direction pad. Polar alignment ended. Start again when ready.',
      'fault_reaction': 'The equipment-fault reaction stopped the mount (its park was refused because the mount\'s position is unverified). Polar alignment ended. Check the rig before you start again.',
      'pose_unverified': 'The safety reaction stopped the mount (conditions turned unsafe, and the park was refused because the mount\'s position is unverified). Polar alignment ended. Check the rig before you start again.',
      'other': 'The mount was stopped from outside polar alignment. Polar alignment ended. Start again when ready.',
    });
    return '$_temp0';
  }

  @override
  String get polarAlignStopNotConfirmed =>
      'Ara could not confirm that the mount stopped. Cut the mount\'s power now, and check the mount before you start again.';

  @override
  String get polarAlignErrorTrackingOff =>
      'The mount is not tracking and did not start tracking when Ara asked. Turn tracking on from the mount controls, then start again.';

  @override
  String get polarAlignErrorKeptTurning =>
      'The mount kept turning after Ara told it to stop. Check the mount, send it Home, then start again.';

  @override
  String get polarAlignErrorNotSeenStill =>
      'Ara could not see the mount stand still after a turn. Check the mount and its connection, send it Home, then start again.';

  @override
  String get polarAlignErrorConnectionLost =>
      'The connection to the mount was lost while it turned, so it may have turned too far. Check the mount and its connection, send it Home, then start again.';

  @override
  String get polarAlignErrorMotorNoAnswer =>
      'The mount did not answer when Ara started its motor, so Ara sent it a stop. Check the mount and its connection, send it Home, then start again.';

  @override
  String get polarAlignErrorMountNotAnswering =>
      'The mount did not answer an earlier command, so Ara did not move it. Check the mount and its connection, then start again.';

  @override
  String get polarAlignErrorMountReconnecting =>
      'The connection to the mount dropped again and again, so Ara did not move it. Check the mount and its connection, then start again.';

  @override
  String get refusalPolarAlignMountBusy =>
      'The mount is moving or the guider is guiding. Let the slew finish or stop guiding, then start polar alignment again.';

  @override
  String get actionConfirmFlip => 'confirm the meridian flip';

  @override
  String get safetyFirstFlipConfirmedStatus =>
      'Meridian flip confirmed: later flips run without the alert. Re-arm after re-balancing or a rig change.';

  @override
  String get safetyClearanceLimitLabel => 'Clearance limit';

  @override
  String get safetyClearanceLimitHint =>
      'Stops the mount before the camera or rotator can reach the pier or tripod. While on, Ara refuses a GoTo or a flip to a target at or above the highest safe altitude, and stops tracking and guiding and pauses the run when the mount tracks up to it. It never moves the mount.';

  @override
  String get safetyClearanceMaxAltitudeLabel => 'Highest safe altitude (°)';

  @override
  String settingNotActedOn(String instead) {
    return 'Ara does not act on this yet. $instead';
  }

  @override
  String get settingInsteadSkipTarget =>
      'To skip a target when the guider is lost, choose \"Skip target\" under \"On guider lost\".';

  @override
  String get settingInsteadNoMessage => 'This switch sends no message.';

  @override
  String get settingInsteadFocusMethod => 'Ara picks the curve itself.';

  @override
  String get settingInsteadFilterChange =>
      'In a plan, the three triggers below refocus.';

  @override
  String get settingInsteadFocusFailure =>
      'When autofocus fails again and again, Ara pauses the plan and waits for you.';

  @override
  String get settingInsteadDateSeparator =>
      'The file name template decides where the date goes.';

  @override
  String get settingInsteadCritical =>
      'What Ara does when the guider is lost or the drive is nearly full is set in \"When to stop\".';

  @override
  String get settingsWhenSomethingBreaks => 'When something breaks';

  @override
  String get criticalNotifyOnly => 'Notify only (default)';

  @override
  String get criticalNotifyOnlyHint =>
      'Ara tells you what went wrong. It does not pause or stop a plan because of this choice.';

  @override
  String get criticalPause => 'Pause on critical';

  @override
  String get criticalAbort => 'Abort on critical';

  @override
  String get safetyPlanEndHeader => 'At the end of a plan';

  @override
  String get safetyUseSideOfPierLabel => 'Use telescope side of pier';

  @override
  String get safetyUseSideOfPierHint =>
      'Ara trusts the pier side the mount reports. Turn off if the mount reports the wrong side or the flip never starts: Ara then flips by time alone.';

  @override
  String get safetyFirstFlipUnconfirmedStatus =>
      'Meridian flip not confirmed yet: every flip alerts you at least 60 s before the mount moves. Watch one flip from start to end, then confirm it here.';

  @override
  String safetyFirstFlipCompletedPierChanged(String when) {
    return 'A flip completed at $when: the mount reported its pier side changed. Confirm if the scope cleared the mount and the tripod, and frames and guiding came back.';
  }

  @override
  String safetyFirstFlipCompletedCheckByEye(String when) {
    return 'A flip completed at $when: Ara saw no pier side change, so check by eye. Confirm if the scope cleared the mount and the tripod, and frames and guiding came back.';
  }

  @override
  String get safetyFirstFlipConfirmButton => 'Confirm';

  @override
  String get safetyFirstFlipConfirmedSnack =>
      'Meridian flip confirmed. Later flips run without the alert.';

  @override
  String get safetyFirstFlipRearmedSnack =>
      'Re-armed. Until you confirm a flip, each one alerts you at least 60 s before the mount moves.';

  @override
  String get refusalFirstFlipNotCompleted =>
      'No meridian flip has completed on this profile yet. Watch one flip from start to end, then confirm it.';

  @override
  String get refusalMountFrameUnknown =>
      'The mount has not said which coordinates it uses (J2000 or JNow), so nothing was sent to it. Check the mount\'s connection and try again.';

  @override
  String get refusalMountClockNotVerified =>
      'The mount\'s clock is not verified yet. Ara sets it from the synced rig clock: wait a moment and try again, or sync the time in Settings.';

  @override
  String get polarAzimuthArc => 'true arc (cos alt)';

  @override
  String polarAzimuthNina(String value) {
    return 'NINA $value';
  }

  @override
  String get polarInitialErrorLarge =>
      'The error at the start was over 2°: get closer, then run again. The readout is less reliable this far out.';

  @override
  String get polarInitialErrorHuge =>
      'The error at the start was over 10°: check the site location, and that the mount turned only in RA.';

  @override
  String get bridgeSetupFoundTitle => 'Found on this rig';

  @override
  String bridgeSetupAddSelected(int count) {
    return 'Add selected ($count)';
  }

  @override
  String get bridgeSetupAdding => 'Adding…';

  @override
  String get bridgeSetupWaiting => 'Waiting';

  @override
  String get bridgeSetupAdded => 'Added';

  @override
  String get bridgeSetupFailed => 'Failed';

  @override
  String get bridgeSetupRetry => 'Retry';

  @override
  String get bridgeSetupEdit => 'Edit';

  @override
  String get bridgeSetupNeedsDetails => 'Needs details';

  @override
  String get bridgeSetupMayExist =>
      'No answer from the bridge: it may already exist. Retry checks first.';

  @override
  String get bridgeSetupLooking => 'Looking for devices';

  @override
  String get bridgeSetupContinue => 'Continue';

  @override
  String get bridgeSetupBack => 'Back';

  @override
  String get bridgeSetupAdd => 'Add';

  @override
  String get bridgeSetupByHand => 'Add a device by hand';

  @override
  String get bridgeSetupWhichCamera => 'Which camera?';

  @override
  String get bridgeSetupNothingFound =>
      'No devices found on this rig. Plug in your gear and retry, or add one by hand.';

  @override
  String get bridgeSetupRequired => 'Required';

  @override
  String get bridgeSetupOutOfRange => 'Out of range';

  @override
  String get bridgeSetupNotAllowed => 'Not an allowed value';

  @override
  String get bridgeSetupAddRow => 'Add a row';

  @override
  String get bridgeSetupRemoveRow => 'Remove this row';

  @override
  String get bridgeSetupRefused => 'Ara refused this device.';

  @override
  String clockWrongSlow(String amount) {
    return 'The rig\'s clock is $amount slow, so times and targets will be off. Start anyway?';
  }

  @override
  String clockWrongFast(String amount) {
    return 'The rig\'s clock is $amount fast, so times and targets will be off. Start anyway?';
  }

  @override
  String clockNoticeSlow(String amount) {
    return 'The rig\'s clock is $amount slow and could not be set. Times and targets will be off.';
  }

  @override
  String clockNoticeFast(String amount) {
    return 'The rig\'s clock is $amount fast and could not be set. Times and targets will be off.';
  }

  @override
  String get clockWrongTitle => 'The rig\'s clock is wrong';

  @override
  String get clockWrongStartAnyway => 'Start anyway';

  @override
  String get simpleLiveStackTitle => 'Live Stack';

  @override
  String get simpleLiveStackReset => 'Reset';

  @override
  String get simpleLiveStackViewStack => 'Live Stack';

  @override
  String get simpleLiveStackViewLastLight => 'Last light';

  @override
  String simpleLiveStackLights(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count lights',
      one: '1 light',
    );
    return 'Live Stack · $_temp0';
  }

  @override
  String simpleLiveStackLeftOut(int count) {
    return '$count left out';
  }

  @override
  String get simpleLiveStackNotColour => 'Needs a color camera';

  @override
  String get simpleLiveStackTooLarge => 'Frame too large to stack';

  @override
  String get simpleLiveStackCouldntStart => 'Couldn\'t start Live Stack';

  @override
  String get simpleLiveStackCouldntStop => 'Couldn\'t stop Live Stack';

  @override
  String get simpleLiveStackCouldntReset => 'Couldn\'t reset Live Stack';

  @override
  String get limitsTitle => 'Limits';

  @override
  String get limitsLowestAltitude => 'Lowest altitude';

  @override
  String get limitsLowestRaise => 'Raise lowest altitude';

  @override
  String get limitsLowestLower => 'Lower lowest altitude';

  @override
  String limitsDegrees(int deg) {
    return '$deg°';
  }

  @override
  String get limitsMeasuredHorizon => 'Your measured horizon';

  @override
  String get limitsMeasuredHorizonCaption =>
      'Change it in All settings › Where you observe.';

  @override
  String get limitsAtMeridian => 'At the meridian';

  @override
  String get limitsAtMeridianLater => 'Later at the meridian';

  @override
  String get limitsAtMeridianEarlier => 'Earlier at the meridian';

  @override
  String get limitsOnMeridian => 'On it';

  @override
  String limitsMinAfter(int n) {
    return '$n min after';
  }

  @override
  String get limitsCaptionOn =>
      'Flips as soon as the target crosses the meridian.';

  @override
  String limitsCaptionAfter(int n) {
    return 'The mount waits until $n min after the meridian, then flips.';
  }

  @override
  String get limitsStopBefore => 'Stop before meridian';

  @override
  String get limitsStopBeforeRaise => 'Raise stop before meridian';

  @override
  String get limitsStopBeforeLower => 'Lower stop before meridian';

  @override
  String limitsMinutes(int n) {
    return '$n min';
  }

  @override
  String limitsStopCaption(int n) {
    return 'Stops tracking and pauses the plan $n min before the meridian.';
  }

  @override
  String get limitsStopCaptionOff =>
      'The mount tracks through the meridian. Only the clearance limit, when it is on, or its own firmware limit stops it.';

  @override
  String limitsPillLowest(int deg) {
    return 'Lowest altitude $deg°';
  }

  @override
  String limitsPillBefore(int n) {
    return 'Stops tracking $n min before the meridian, flips after it';
  }

  @override
  String limitsPillAfter(int n) {
    return 'Flips $n min after the meridian';
  }

  @override
  String limitsPillStop(int n) {
    return 'Stop before meridian $n min';
  }

  @override
  String get limitsPillStopOff => 'Stop before meridian off';

  @override
  String get limitsCouldntSave => 'Couldn\'t save the limit';

  @override
  String limitsArcLabel(int deg) {
    return 'Allowed sky from $deg° to the zenith';
  }

  @override
  String limitsArcLabelTo(int deg, int high) {
    return 'Allowed sky from $deg° to $high°';
  }

  @override
  String get limitsArcTooLow => 'too low';

  @override
  String get limitsArcOk => 'OK';

  @override
  String get limitsArcHorizon => 'horizon';

  @override
  String limitStoppedMeridian(int n) {
    return 'Tracking stopped $n min before the meridian.';
  }

  @override
  String limitNotStoppedMeridian(int n) {
    return 'The mount didn\'t stop tracking $n min before the meridian. Stop it by hand.';
  }

  @override
  String get limitStoppedPlanWaits =>
      'Tracking stopped before the meridian. The plan still waits for you. Press Resume to go on: Ara turns tracking on again, and a meridian flip that is due comes before the next frame.';

  @override
  String get limitStoppedSideUnknown =>
      'The target is past the meridian, and Ara can\'t tell if the mount made its flip. The plan is paused and tracking is stopped. Check that the mount can move freely, then press Resume: Ara turns tracking on again and flips the mount before the next frame.';

  @override
  String get limitNotStoppedSideUnknown =>
      'The target is past the meridian, and Ara can\'t tell if the mount made its flip. The plan is paused, but the mount didn\'t stop tracking. Stop it by hand.';

  @override
  String get limitNotStoppedPlanWaits =>
      'The mount didn\'t stop tracking before the meridian while the plan waits for you. Stop it by hand.';

  @override
  String get limitPlanPaused => 'Plan paused.';

  @override
  String get limitDidntMove => 'Ara didn\'t move the mount.';

  @override
  String get searchSettingMountLimits => 'Mount limits';

  @override
  String get searchWordsMountLimits =>
      'limit horizon altitude lowest meridian stop flip';

  @override
  String get sequenceImportTooLarge =>
      'That sequence file is too large to import (32 MiB limit).';

  @override
  String get sequenceImportReadError =>
      'Couldn\'t read that file — check it still exists and you have access.';

  @override
  String get sequenceImportNotNina => 'This file is not a NINA sequence.';

  @override
  String get sequenceImportSharedNode =>
      'This sequence has a shared node, which OpenAstro Ara cannot import.';

  @override
  String get sequenceImportFailed =>
      'Couldn\'t import the sequence. Check the file and connection.';

  @override
  String sequenceImportDone(String name) {
    return 'Imported \"$name\".';
  }

  @override
  String sequenceImportConfirmTitle(String name) {
    return 'Import \"$name\" with warnings?';
  }

  @override
  String get sequenceImportConfirmBody => 'Check these before you import:';

  @override
  String sequenceImportStep(String type) {
    return '\"$type\" is not supported by OpenAstro Ara and was not imported. It stays in the sequence as a placeholder that is skipped when the sequence runs.';
  }

  @override
  String sequenceImportLoop(String type, String set) {
    return 'Ara does not know the loop condition \"$type\", so \"$set\" does not run: everything in it is skipped. Remove the condition in the editor, or use another one.';
  }

  @override
  String sequenceImportSafetyLoop(String set) {
    return '\"$set\" follows your safety monitor. If the rig\'s software is too old for that, it skips everything in \"$set\". Update the rig\'s software before you run this sequence.';
  }

  @override
  String sequenceImportDevice(String device, String step) {
    return 'The device \"$device\" of \"$step\" is not one of this rig\'s equipment roles. It was kept as found; assign it in the editor.';
  }

  @override
  String get sequenceLoopWhileSafe => 'Loop While Safe';

  @override
  String get sequenceLoopWhileUnsafe => 'Loop While Unsafe';

  @override
  String get sequenceContainerName => 'Name';

  @override
  String get sequenceBlockTargetName => 'Target name';

  @override
  String get sequenceBlockHasNoTarget =>
      'No target yet. A step that goes to the target of this block fails until you fill in the coordinates.';

  @override
  String sequenceStepGoesToBlockTarget(String name) {
    return 'Goes to the target of this block, $name. Change the coordinates to send it somewhere else.';
  }

  @override
  String get sequenceStepBlockHasNoTarget =>
      'This block has no target, so this step fails. Fill in the target of the block, or coordinates here.';

  @override
  String get sequenceStepHasOwnCoordinates =>
      'Goes to its own coordinates, not to the target of this block.';

  @override
  String sequenceStepUseBlockTarget(String name) {
    return 'Go to $name instead';
  }

  @override
  String sequenceUsesBlockTarget(String name) {
    return 'Uses the target of this block, $name.';
  }

  @override
  String get sequenceStepHasNoCoordinates =>
      'No coordinates yet. This step sends the mount to RA 0h Dec 0° until you fill them in.';

  @override
  String sequenceDriftStaysInBlock(String name) {
    return 'Keeps the mount where the last slew or centering step sent it. Without one, on the target of this block, $name.';
  }

  @override
  String get sequenceDriftStays =>
      'Keeps the mount where the last slew or centering step sent it. These coordinates count only without one.';

  @override
  String get sequenceImportConfirm => 'Import';

  @override
  String get sequenceImportCancel => 'Cancel';

  @override
  String paResidualChipMeasuring(String elapsed, String target) {
    return 'PA residual · measuring $elapsed / $target';
  }

  @override
  String paResidualTipMeasuring(String target) {
    return 'Guiding\'s figure for polar alignment: measuring the error left after Align from the guide star\'s Dec drift while no Dec correction is sent, in the first $target of clean guiding (dithers and settling are left out).';
  }

  @override
  String get paResidualChipUnavailable => 'PA residual n/a';

  @override
  String paResidualTipUnavailable(String reason) {
    return 'No polar alignment residual for this guiding run. $reason';
  }

  @override
  String paResidualChipRated(String value, String rating) {
    return 'PA ≥ $value · $rating';
  }

  @override
  String paResidualChipDisagrees(String value) {
    return 'PA ≥ $value · disagrees with Polar Align';
  }

  @override
  String paResidualChipBacklash(String value) {
    return 'PA ≥ $value · backlash';
  }

  @override
  String paResidualChipNoisy(String value) {
    return 'PA ≥ $value · noisy';
  }

  @override
  String get paResidualReasonLockShift =>
      'Lock-position shift (comet tracking) is on, so the guide star drifts in Dec on purpose.';

  @override
  String get paResidualReasonAo =>
      'An adaptive optics unit makes the Dec corrections, so the mount drift cannot be read from them.';

  @override
  String get paResidualReasonGuidingNotHolding =>
      'Guiding was not holding the star (the guide pulses were at their maximum and the star kept drifting), so the drift is not a polar alignment signal.';

  @override
  String get paResidualReasonSettleFailed =>
      'A settle failed during this run, so guiding was not holding the star.';

  @override
  String get paResidualReasonMountNotTracking =>
      'The mount was not tracking when guiding started, so the star drift is not a polar alignment signal.';

  @override
  String get paResidualReasonDecPulses =>
      'Guiding sent Dec corrections too often to see the star drift by itself, and the mount\'s gears can swallow part of each one. This is normal when the mount is some way off the pole. “Get guiding ready” measures the drift with guiding off.';

  @override
  String get paResidualReasonNoCalibration =>
      'The guider\'s calibration data could not be read.';

  @override
  String get paResidualReasonNoPixelScale =>
      'The guider has not reported its pixel scale.';

  @override
  String get paResidualReasonNoFit =>
      'Not enough clean guiding to fit the drift.';

  @override
  String paResidualDetailFigure(String duration, String value) {
    return 'Guiding\'s figure: the polar alignment left after Align, read from the guide star\'s Dec drift over $duration without a Dec correction: at least $value.';
  }

  @override
  String paResidualDetailFigureSigma(
    String duration,
    String value,
    String sigma,
  ) {
    return 'Guiding\'s figure: the polar alignment left after Align, read from the guide star\'s Dec drift over $duration without a Dec correction: at least $value (± $sigma).';
  }

  @override
  String paResidualDetailDrift(String drift) {
    return 'Dec drift $drift″/min';
  }

  @override
  String paResidualDetailHourAngle(String hours) {
    return 'hour angle $hours h';
  }

  @override
  String paResidualDetailDriftAtHourAngle(String drift, String hours) {
    return 'Dec drift $drift″/min at hour angle $hours h';
  }

  @override
  String get paResidualDetailLowerBound =>
      'Guiding at one hour angle sees only part of the error, so the total can be larger.';

  @override
  String paResidualDetailDisagree(String align, String guiding) {
    return 'Polar Align and guiding disagree ($align vs at least $guiding). The mount shifted since the alignment, the guide scope bends as the mount turns, or the Polar Align figure is too low. Run Polar Align again.';
  }

  @override
  String get paResidualDetailBacklash =>
      'Dec backlash ate the guide pulses, so this window can\'t measure polar alignment.';

  @override
  String get paResidualDetailNoisy =>
      'Guiding was too noisy for a firm figure.';

  @override
  String paResidualDetailAlign(String value) {
    return 'Polar Align\'s figure: $value, from plate solves at the time of the run.';
  }

  @override
  String paResidualDetailAlignRough(String value, String sigma) {
    return 'Polar Align\'s last figure, $value ± $sigma, is too rough to compare with. Run Polar Align again.';
  }

  @override
  String paResidualDetailAlignAt(String value, String time) {
    return 'Polar Align\'s figure: $value, from plate solves at $time.';
  }

  @override
  String get polarReadoutMeasures =>
      'Polar Align\'s figure: the RA axis against the refracted pole, from plate solves, live as you turn the bolts. Azimuth is the true arc on the sky (cos alt applied).';

  @override
  String get polarReadoutCautionAltitudeWeak =>
      'The camera points nearly due east or west of the pole, where this readout reads the altitude bolt poorly. Trust the result after Done, or start again with the scope nearer the pole.';

  @override
  String get polarKnobEastDirection => 'Turn direction';

  @override
  String get polarKnobEastDirectionAuto => 'Automatic';

  @override
  String get polarKnobEastDirectionEast => 'East';

  @override
  String get polarKnobEastDirectionWest => 'West';

  @override
  String get polarKnobEastDirectionHint =>
      'Automatic is east in the north and west in the south. Every run turns this way';

  @override
  String get poseCheckButton => 'Check position with a plate solve';

  @override
  String get poseCheckRunning => 'Checking the position with a plate solve…';

  @override
  String get poseCheckCameraMain => 'main camera';

  @override
  String get poseCheckCameraGuide => 'guide camera';

  @override
  String poseCheckPosition(String ra, String dec) {
    return 'RA $ra, Dec $dec';
  }

  @override
  String poseCheckTrusted(String camera) {
    return 'The sky agrees with the mount (checked with the $camera): its position is trusted again.';
  }

  @override
  String poseCheckMismatch(
    String mount,
    String sky,
    String delta,
    String camera,
  ) {
    return 'The mount reads $mount, the sky says $sky (Δ $delta°). Checked with the $camera.';
  }

  @override
  String get poseCheckSync => 'Sync the mount to the sky';

  @override
  String poseCheckPierSideDisagrees(String camera) {
    return 'The pier side does not match the sky (checked with the $camera): the mount may be a meridian flip off. No Sync is offered; use Home.';
  }

  @override
  String poseCheckPierSideUnknown(String camera) {
    return 'The pier side could not be checked (with the $camera), so the position is not trusted. Use Home.';
  }

  @override
  String poseCheckSolveFailed(String camera) {
    return 'The frame from the $camera did not solve: clouds, a closed cover or too few stars. The position stays unverified.';
  }

  @override
  String get poseCheckMountMoved =>
      'The mount moved during the check, so nothing was decided. Check again.';

  @override
  String get poseCheckSyncRefused =>
      'The mount refused the Sync. The position stays unverified; use Home.';

  @override
  String get poseCheckSyncNotTaken =>
      'After the Sync the mount still disagrees with the sky. The position stays unverified; use Home.';

  @override
  String get poseCheckCouldnt => 'Couldn\'t check the position';

  @override
  String get refusalPoseCheckNotNeeded =>
      'The mount\'s position is trusted, or still being read: there is nothing to check.';

  @override
  String get refusalPoseSyncNotOffered =>
      'That Sync is no longer on offer. Check the position again, then tap Sync.';

  @override
  String get refusalMountNotConnected => 'No mount is connected.';

  @override
  String sequencerRunSaveRefused(String reason) {
    return 'Your changes couldn\'t be saved, so the run didn\'t start: $reason';
  }

  @override
  String get sequencerRunSaveInvalid => 'the sequence is invalid.';

  @override
  String get sequencerRunSaveFailed =>
      'Your changes couldn\'t be saved, so the run didn\'t start. Check the connection and try again.';

  @override
  String get polarHome => 'Home';

  @override
  String get polarHomeHint => 'Polar alignment starts with the mount at Home.';

  @override
  String get polarMountMoving => 'The mount is moving. Wait for it to stop.';

  @override
  String get polarUnpark => 'Unpark';

  @override
  String get polarActionHome => 'send the mount Home';

  @override
  String get polarActionStopMount => 'stop the mount';

  @override
  String get polarActionUnpark => 'unpark the mount';

  @override
  String get polarActionReadMount => 'read the mount';

  @override
  String get polarMeasuring => 'Measuring the mount\'s axis…';

  @override
  String get polarWaitingForMount =>
      'Mount just connected: waiting half a minute…';

  @override
  String polarMeasuringPoint(int point, int total) {
    return 'Measuring — point $point of $total';
  }

  @override
  String get polarReturningHome => 'Returning Home…';

  @override
  String get polarStoppedLine => 'Polar alignment stopped.';

  @override
  String polarLastResult(String verdict, String error) {
    return 'Last result: $verdict, $error from the pole.';
  }

  @override
  String polarVerdictTotal(String error) {
    return '$error from the pole';
  }

  @override
  String polarVerdictAxes(String altitude, String azimuth) {
    return 'Altitude $altitude · Azimuth $azimuth';
  }

  @override
  String get polarVerdictExcellentMeaning =>
      'Polar alignment won\'t limit your exposures.';

  @override
  String get polarVerdictVeryGoodMeaning => 'Plenty for guided imaging.';

  @override
  String get polarVerdictGoodMeaning =>
      'Fine with guiding. Keep unguided exposures short.';

  @override
  String get polarVerdictRoughMeaning =>
      'Stars will drift in longer exposures. Adjust again to get closer.';

  @override
  String get polarVerdictFarOffMeaning =>
      'The mount is far from the pole. Adjust again.';

  @override
  String get polarAdjustAgain => 'Adjust again';

  @override
  String get polarAlignErrorHomeFailed =>
      'The mount did not go Home. Check the mount, send it Home, then start again.';

  @override
  String get polarAlignErrorHomeStalled =>
      'The mount stood still on its way Home, so Ara stopped it. Check its power and that nothing blocks it. Send it Home, then start again.';

  @override
  String get polarAlignErrorTurnWrongWay =>
      'The mount turned the other way than Ara told it, so Ara stopped. Look where the scope points and point it back at open sky. Then start again: Ara now knows which way this mount turns.';

  @override
  String get polarAlignErrorTurnNotAsTold =>
      'The mount did not turn as far as Ara told it, or much too far, so Ara stopped. Check that the clutches are tight and nothing blocks the mount. Then start again.';

  @override
  String get polarAlignErrorTurnOffAxis =>
      'The scope did not turn on the mount\'s RA axis alone, so Ara stopped. Check the Dec clutch and that the camera sits tight. Then start again.';

  @override
  String get polarAlignErrorNoTurnLeft =>
      'A turn ran too far, and one more that is long enough to measure would lift the counterweight above level, so Ara stopped. Bring the mount back to its Home position, then start again. If it happens again, check the mount\'s connection.';

  @override
  String get polarAlignErrorCameraLost =>
      'The guide camera was gone, so Polar Align ended its measurement. Check the camera\'s USB cable and its power. Start again when it is back.';

  @override
  String get polarAlignErrorMountMoved =>
      'The mount may have been moved, so Ara did not turn it. Start Polar Align again.';

  @override
  String liveFlipImagingStops(String time) {
    return 'Imaging stops for the flip in $time';
  }

  @override
  String liveFlipMountMoves(String time) {
    return 'Waiting for the meridian, mount moves in $time';
  }

  @override
  String get liveFlipInProgress => 'Meridian flip in progress';

  @override
  String rigNoticesSeveral(int count) {
    return '$count warnings from the rig';
  }

  @override
  String get noticesTitle => 'Notifications';

  @override
  String noticesUnread(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count unread notifications',
      one: '1 unread notification',
    );
    return '$_temp0';
  }

  @override
  String get noticesClose => 'Close notifications';

  @override
  String get noticesMarkAllRead => 'Mark all read';

  @override
  String get noticesNoRig => 'Connect to your rig to see its notifications.';

  @override
  String get noticesNone => 'You\'re all caught up.';

  @override
  String get noticesNoneDetail =>
      'Anything Ara decides on its own — a guider that gave up, a run that stopped early — waits for you here.';

  @override
  String noticesTruncated(int count) {
    return 'Showing the newest $count. Older ones are still on your rig.';
  }

  @override
  String get noticesToday => 'Today';

  @override
  String get noticesYesterday => 'Yesterday';

  @override
  String get noticesJustNow => 'just now';

  @override
  String noticesMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count minutes ago',
      one: '1 minute ago',
      zero: 'less than 1 minute ago',
    );
    return '$_temp0';
  }

  @override
  String noticesHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hours ago',
      one: '1 hour ago',
    );
    return '$_temp0';
  }

  @override
  String noticesDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days ago',
      one: 'yesterday',
    );
    return '$_temp0';
  }

  @override
  String get noticesCategoryEquipment => 'Equipment';

  @override
  String get noticesCategoryRun => 'Run';

  @override
  String get noticesCategoryStorage => 'Storage';

  @override
  String get noticesCategorySafety => 'Safety';

  @override
  String get noticesCategoryAlarm => 'Alarm';

  @override
  String get noticeGuideExposureReplaced => 'Guide exposure changed';

  @override
  String noticeGuideExposureReplacedDetail(String asked, String used) {
    return 'The guider has no $asked s guide exposure. Ara uses $used s.';
  }

  @override
  String get noticeSkyFlatsTooLate =>
      'Too late for twilight flats this morning';

  @override
  String get noticeSkyFlatsTooLateDetail =>
      'The sun is up, so Ara did not take them and the telescope did not move. You can start them from Calibration in the evening.';

  @override
  String get noticeSkyFlatsNoDawn => 'No dawn for sky flats today';

  @override
  String get noticeSkyFlatsNoDawnDetail =>
      'The sun stays too low here today, so Ara did not take them and the telescope did not move. You can take flats with a panel or screen from Calibration.';

  @override
  String get noticeSkyFlatsOtherPlan =>
      'Flats canceled: another plan is running';

  @override
  String get noticeSkyFlatsOtherPlanDetail =>
      'You can start them from Calibration when the other plan is over.';

  @override
  String get noticeMeridianPlanWaits =>
      'Tracking stopped before the meridian: the plan waits for you';

  @override
  String get noticeSideUnknown =>
      'Check the mount: Ara can\'t tell if it made its meridian flip';

  @override
  String get noticeSideUnknownNotStopped =>
      'The mount did NOT stop tracking, and Ara can\'t tell if it made its meridian flip';

  @override
  String get noticeMeridianNotStopped =>
      'The mount did NOT stop tracking before the meridian';

  @override
  String get rigNoticesReview => 'Review';

  @override
  String get surveyPictureCredit => 'DSS2 color survey (CDS hips2fits)';

  @override
  String get unsavedAsk => 'Discard your changes?';

  @override
  String get unsavedSequence => 'Your changes to the sequence are not saved.';

  @override
  String get unsavedSettings => 'Your changes in Settings are not saved.';

  @override
  String get launchpadAsk => 'Back to the launchpad?';

  @override
  String get launchpadAskHint =>
      'You go back to choosing a rig and a profile. Nothing running on the rig is affected.';

  @override
  String get switchLookToFull => 'Switch look: Standard';

  @override
  String get switchLookToSimple => 'Switch look: Simple';

  @override
  String get switchLookStopsPolar => 'Switching stops the polar alignment';

  @override
  String get switchLookStopsPolarHint =>
      'Preflight started it and it moves the mount. Stay here to finish it.';

  @override
  String get switchLookStopPolar => 'Stop it and switch';

  @override
  String get switchLookStay => 'Stay';

  @override
  String get switchLookAnyway => 'Switch anyway';

  @override
  String get settingsAll => 'All settings';

  @override
  String get searchWordsSettingsAll =>
      'advanced safety unsafe weather limits unattended clearance notifications alerts alarm sound push plate solve autofocus polar filter names file names calibration dome backup server restart live log stats software updates versions';

  @override
  String get searchWordsSwitchLook =>
      'standard full ui advanced simple mode design layout';

  @override
  String get diagnosticsNotConnected => 'Diagnostics: not connected';

  @override
  String get diagnosticsNominal => 'Diagnostics: nominal';

  @override
  String diagnosticsCritical(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Diagnostics: $count issues — critical',
      one: 'Diagnostics: 1 issue — critical',
    );
    return '$_temp0';
  }

  @override
  String diagnosticsWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Diagnostics: $count issues — warning',
      one: 'Diagnostics: 1 issue — warning',
    );
    return '$_temp0';
  }

  @override
  String diagnosticsInfo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Diagnostics: $count issues — info',
      one: 'Diagnostics: 1 issue — info',
    );
    return '$_temp0';
  }

  @override
  String diagnosticsOpen(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Diagnostics: $count open issues',
      one: 'Diagnostics: 1 open issue',
    );
    return '$_temp0';
  }

  @override
  String diagnosticsEvents(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count events',
      one: '1 event',
    );
    return '$_temp0';
  }

  @override
  String get faultsNoneStanding => 'Faults: none standing';

  @override
  String faultsCritical(int count) {
    return 'Faults: $count standing — critical';
  }

  @override
  String faultsAdvisory(int count) {
    return 'Faults: $count standing — advisory';
  }

  @override
  String get faultsRefresh => 'Refresh fault history';

  @override
  String get faultsNoServer => 'No server connected';

  @override
  String get faultsNoneRecorded => 'No faults recorded';

  @override
  String get faultsLoadMore => 'Load more…';

  @override
  String get faultUnresolved => 'unresolved';

  @override
  String get runStartTitle => 'Start the run';

  @override
  String get runStartNow => 'Now';

  @override
  String runStartAtDark(String time) {
    return 'At dark ($time)';
  }

  @override
  String get runStartAtTime => 'At a time';

  @override
  String runStartWaitRemoved(String time) {
    return 'The sequence\'s own wait until $time is taken out.';
  }

  @override
  String get runStartStopAtDawn => 'Stop at dawn';

  @override
  String runStartStopAtDawnAt(String dawn, String time) {
    return 'Stop at $dawn ($time)';
  }

  @override
  String get runStartNoSite =>
      'Set where you observe in Settings, so Ara knows when dawn is.';

  @override
  String get runStartNotDark =>
      'It is not dark at that start, so there is no dawn to stop at yet.';

  @override
  String get runStartLaterStart =>
      'It is not dark yet at that start. A start at night can stop at dawn.';

  @override
  String runStartDawnName(String dawn, String offset) {
    String _temp0 = intl.Intl.selectLogic(dawn, {
      'astronomical': 'astronomical dawn',
      'nautical': 'nautical dawn',
      'civil': 'civil dawn',
      'other': 'dawn',
    });
    return '$_temp0$offset';
  }

  @override
  String runStartDawnMoved(String dawn, String time, String dropped) {
    String _temp0 = intl.Intl.selectLogic(dropped, {
      'true': ', without its offset',
      'other': '',
    });
    return 'A dawn stop that cannot come moves to $dawn ($time)$_temp0.';
  }

  @override
  String get runStartDawnChanged =>
      'The dawn stop changed just now. Check it, then start again.';

  @override
  String get runStartLooseLights =>
      'Light frames outside a block go on after dawn.';

  @override
  String get runStartPark => 'Park the mount at the end';

  @override
  String get runStartParkInPlan => 'A step of the sequence already does this.';

  @override
  String get runStartSaved =>
      'Ara saves these choices as steps of the sequence.';

  @override
  String get runStartGo => 'Start run';

  @override
  String get runStartReadFailed =>
      'The sequence couldn\'t be read, so the run didn\'t start. Check the connection and try again.';

  @override
  String get runStartWhichVersion => 'Which version do you want?';

  @override
  String get runStartChangedElsewhere =>
      'This sequence was changed on another device, and you have changes here that are not saved. Only one version can stay. The other one is lost.';

  @override
  String get runStartKeepMine => 'Keep mine';

  @override
  String get runStartTakeTheirs => 'Take the rig\'s version';

  @override
  String get runStartDawnOver =>
      'The dawn to stop at has passed, so the run didn\'t start. Press Run to start without a stop at dawn.';

  @override
  String get runStartClockFailed =>
      'The rig\'s clock couldn\'t be read, so the start time wasn\'t set and the run didn\'t start. Try again, or start now.';

  @override
  String get rigPromptsTitle => 'The rig needs you';

  @override
  String get rigPromptRunWaits => 'The run is paused and waits for you.';

  @override
  String get rigPromptsClose => 'Close';

  @override
  String get bestWhy => 'Why?';

  @override
  String get bestWhyHide => 'Hide';

  @override
  String get bestSortAndFilter => 'Sort and filter';

  @override
  String get subCalculatorTitle => 'Optimal Sub calculator';

  @override
  String whyHoursNeeded(String tiers) {
    return 'Hours needed: $tiers';
  }

  @override
  String whyCaptured(String hours) {
    return 'You have $hours h captured on this target so far.';
  }

  @override
  String whySubLength(String length) {
    return 'Optimal sub ≈ $length';
  }

  @override
  String get whySubCredit =>
      'Sub-exposure criterion popularised by Dr. Robin Glover (SharpCap)';

  @override
  String get bestNotUpTitle => 'Nothing on the list is up right now';

  @override
  String bestNotUpBody(String time) {
    return 'The next one opens at $time.';
  }

  @override
  String get bestShowAllNight => 'Show the whole night';

  @override
  String get bestSortHours => 'Most hours';

  @override
  String get preSleepTitle => 'Before you sleep';

  @override
  String get preSleepHint =>
      'A one-shot self-test of the rig as it stands: equipment, storage, the plate solver, the cooler, the mount, the running sequence\'s meridian crossings tonight, the unattended hours and the device that will sound the alarm. After dark, with a sequence running, Ara shows it once; it stays here with a refresh.';

  @override
  String get preSleepNone =>
      'No checklist: not connected, or Ara predates the pre-sleep check.';

  @override
  String preSleepFailed(String reason) {
    return 'Could not read the checklist: $reason';
  }

  @override
  String get preSleepRefresh => 'Refresh';

  @override
  String get preSleepAnswered => 'Answered for tonight';

  @override
  String get preSleepAllGood => 'All good for tonight';

  @override
  String get preSleepCardTitle => 'Tonight\'s sequence — pre-flight check';

  @override
  String get preSleepFlips => 'Planned meridian flips tonight:';

  @override
  String get preSleepFlipsNoneActive =>
      'None for the active target before dawn.';

  @override
  String get preSleepFlipsNone =>
      'None forecast — nothing is running, or the active target has already crossed.';

  @override
  String preSleepFlip(
    String time,
    String target,
    int altitude,
    String standing,
  ) {
    String _temp0 = intl.Intl.selectLogic(standing, {
      'below_floor': 'BELOW the hard floor — the flip will be refused',
      'soft_warning': 'below the soft warning, above the hard floor',
      'other': 'OK',
    });
    return '• $time — $target (alt $altitude° at flip, $_temp0)';
  }

  @override
  String preSleepUnforecast(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count more targets in the sequence are not forecast (only the active target is).',
      one: '1 more target in the sequence is not forecast (only the active target is).',
    );
    return '$_temp0';
  }

  @override
  String preSleepHours(String start, String end) {
    return 'Unattended hours: $start — $end';
  }

  @override
  String get preSleepHoursSun =>
      'Unattended hours: astronomical darkness (the sun decides)';

  @override
  String get preSleepAlarmNone => 'Alarm device: no client connected';

  @override
  String preSleepAlarmOn(String device) {
    return 'Alarm device: $device (alarm sound on). Keep the app open on it, with the volume up. A phone or tablet must keep the screen on; a computer must stay awake.';
  }

  @override
  String preSleepAlarmOff(String device) {
    return 'Alarm device: $device — alarm sound is OFF. Turn it on in Settings → Your night → Notifications.';
  }

  @override
  String preSleepAlarmOffSimple(String device) {
    return 'Alarm device: $device — alarm sound is OFF. Turn it on in All settings › Notifications.';
  }

  @override
  String bedtimeAlarmOn(String device) {
    return 'Alarm: $device. App open, screen on, volume up.';
  }

  @override
  String get bedtimeAlarmOff =>
      'Alarm sound is OFF. Turn it on in All settings › Notifications.';

  @override
  String preSleepCheckedAt(String time) {
    return 'Checked at $time. The solver is checked for presence, not test-solved; the slew rate is not verified.';
  }

  @override
  String get preSleepAdjust => 'Adjust';

  @override
  String get preSleepBed => 'All good — let me go to bed';

  @override
  String get preSleepBedAnyway => 'I know — let me go to bed';

  @override
  String get helpTitle => 'Help / Report a bug';

  @override
  String get helpBody =>
      'Found a bug or have a question? Open an issue on GitHub. The Copy diagnostics button below puts the build info on your clipboard — paste it into the issue body so we have context.';

  @override
  String get helpAppVersion => 'App version';

  @override
  String get helpActiveServer => 'Active server';

  @override
  String get helpRigsThisSession => 'Rigs this session';

  @override
  String get helpClientLog => 'Client log';

  @override
  String get helpLinks => 'Useful links';

  @override
  String helpLinkIssues(String url) {
    return '$url (file a new issue)';
  }

  @override
  String helpLinkWiki(String url) {
    return '$url (docs + troubleshooting)';
  }

  @override
  String get helpCopy => 'Copy diagnostics';

  @override
  String get helpCopied => 'Diagnostics copied to clipboard.';

  @override
  String get helpCopyFailed => 'Failed to copy diagnostics to clipboard.';

  @override
  String helpLinkFailed(String url) {
    return 'Could not open $url';
  }

  @override
  String get calibrationBiasAgain =>
      'The lights already have matching bias frames. Tick it to shoot them again.';

  @override
  String skyNotSentLook(String what) {
    return '$what was not sent, because you switched look first.';
  }

  @override
  String skyNotSentRig(String what) {
    return '$what was not sent, because the rig changed first.';
  }

  @override
  String skyNotSentSite(String what) {
    return '$what was not sent, because the site changed first.';
  }

  @override
  String skyNotSentLate(String what) {
    return '$what was not sent, because it waited too long for an answer.';
  }

  @override
  String skyNotSentNoAnswer(String what) {
    return '$what was not sent, because the app did not answer.';
  }

  @override
  String skyNotSentPage(String what) {
    return '$what was not sent, because the sky had to load again.';
  }

  @override
  String get refusalHostActionUnavailable =>
      'The rig\'s computer cannot do that from the app: a part of its software is missing. Update the rig\'s software, or install it again.';

  @override
  String get refusalHostBusy =>
      'The rig\'s computer is installing an update or working on a drive. Wait until that is done, then try again.';

  @override
  String get shutdownTip => 'Shut down';

  @override
  String get shutdownTipNoRig => 'Shut down: connect to a rig first';

  @override
  String get shutdownTipGoing => 'Shutting down: press to see how far it is';

  @override
  String get shutdownTipRestarting => 'Restarting: press to see how far it is';

  @override
  String get shutdownTitle => 'Shut down the rig\'s computer';

  @override
  String get shutdownRestartTitle => 'Restart the rig\'s computer';

  @override
  String get shutdownPlanRuns =>
      'A plan is running. It stops now, and the rest of it is lost.';

  @override
  String shutdownNamedPlanRuns(String name) {
    return 'The plan “$name” is running. It stops now, and the rest of it is lost.';
  }

  @override
  String get shutdownPlanUnknown =>
      'If a plan is running, it stops now, and the rest of it is lost.';

  @override
  String get shutdownWhatHappens => 'This happens, in this order:';

  @override
  String get shutdownWillStop =>
      'Guiding stops, and so does everything else on the rig.';

  @override
  String get shutdownWillStay =>
      'The mount stays where it is. Its tracking goes off.';

  @override
  String get shutdownWillHome =>
      'The mount moves to Home. Its tracking goes off.';

  @override
  String get shutdownWillPark =>
      'The mount moves to its park position. Its tracking goes off.';

  @override
  String get shutdownStaysParked => 'The mount is parked and stays parked.';

  @override
  String get shutdownNoMount =>
      'Ara is not connected to the mount, so it cannot switch its tracking off. Check the mount yourself.';

  @override
  String get shutdownMountLost =>
      'Ara has no contact with the mount now, so it cannot see that its tracking is off. Nothing can start here until the mount is back. If the mount has no power, disconnect it in Ara first.';

  @override
  String get shutdownWillWarm =>
      'The camera warms up and its cooler goes off. This can take up to 30 minutes.';

  @override
  String get shutdownWontWarm =>
      'The camera is not warmed up before a restart.';

  @override
  String get shutdownCameraLost =>
      'Ara has no contact with the camera now, so it cannot warm it up. The camera may still be cold.';

  @override
  String get shutdownWillGoOff => 'The rig\'s computer shuts down.';

  @override
  String get shutdownWillRestart =>
      'The rig\'s computer restarts, and Ara connects to it again.';

  @override
  String get shutdownMount => 'The mount';

  @override
  String get shutdownMountLeave => 'Leave it where it is';

  @override
  String get shutdownMountHome => 'Send it Home';

  @override
  String get shutdownMountPark => 'Park it';

  @override
  String get shutdownMountMoves =>
      'The mount moves. Make sure that nothing is in its way.';

  @override
  String get shutdownMountCannot => 'This mount cannot do that.';

  @override
  String get shutdownGo => 'Shut down';

  @override
  String get shutdownGoRestart => 'Restart';

  @override
  String get shutdownRestartInstead => 'Restart instead';

  @override
  String get shutdownInstead => 'Shut down instead';

  @override
  String get shutdownClose => 'Close';

  @override
  String get shutdownAsking => 'Asking the rig…';

  @override
  String get shutdownOldRig =>
      'The rig\'s software is too old for this button. It would move the mount without asking you. Update the rig\'s software, then try again.';

  @override
  String get shutdownNoHelper =>
      'This rig\'s computer cannot be shut down from the app: a part of its software is missing. Update the rig\'s software, or install it again.';

  @override
  String get shutdownGoing => 'Shutting down';

  @override
  String get shutdownRestarting => 'Restarting';

  @override
  String get shutdownMayClose =>
      'You may close this window. The rig goes on by itself.';

  @override
  String get shutdownCancel => 'Cancel the shutdown';

  @override
  String get shutdownCancelRestart => 'Cancel the restart';

  @override
  String get shutdownCancelling => 'It stops after the step it is at.';

  @override
  String get shutdownLinkLost =>
      'Ara has no contact with the rig now. The rig goes on by itself, but Ara cannot see when it is done. Look at the rig\'s computer before you switch the power off.';

  @override
  String get shutdownStepPlan => 'Stop the plan';

  @override
  String get shutdownStepGuiding => 'Stop guiding';

  @override
  String get shutdownStepHome => 'Send the mount Home';

  @override
  String get shutdownStepPark => 'Park the mount';

  @override
  String get shutdownStepTracking => 'Switch tracking off';

  @override
  String get shutdownStepDevices => 'Disconnect the devices';

  @override
  String get shutdownStepWarm => 'Warm the camera';

  @override
  String get shutdownStepCamera => 'Disconnect the camera';

  @override
  String get shutdownStepNotify => 'Write a notice';

  @override
  String get shutdownStepOff => 'Shut down the computer';

  @override
  String get shutdownStepRestart => 'Restart the computer';

  @override
  String get shutdownStepWaits => 'waits';

  @override
  String get shutdownStepNow => 'now';

  @override
  String shutdownStepWarming(String temperature, int minutes) {
    return 'now $temperature, about $minutes min';
  }

  @override
  String shutdownStepWarmingNow(String temperature) {
    return 'now $temperature';
  }

  @override
  String get shutdownStepDone => 'done';

  @override
  String get shutdownStepSkipped => 'not needed';

  @override
  String get shutdownStepNotRun => 'not done';

  @override
  String get shutdownStepFailed => 'failed';

  @override
  String get shutdownCancelledTitle => 'Canceled';

  @override
  String get shutdownCancelled =>
      'The rig\'s computer stays on. The steps marked “done” are not taken back.';

  @override
  String get shutdownStoppedTitle => 'The rig\'s computer stays on';

  @override
  String get shutdownNoHome => 'The mount did not get Home.';

  @override
  String get shutdownNoPark => 'The mount did not park.';

  @override
  String get shutdownTracks =>
      'The mount did not confirm that its tracking is off.';

  @override
  String get shutdownCheckMount =>
      'Check the mount, then try again. If it has no power, disconnect it in Ara first.';

  @override
  String get shutdownStillCold => 'The camera still cools.';

  @override
  String get shutdownHostRefused =>
      'Something ended it before the last step was done. The list behind the bell says why.';

  @override
  String get shutdownDoNotCut => 'Do not switch the power off yet.';

  @override
  String get shutdownGoingDown => 'The rig\'s computer is shutting down now.';

  @override
  String get shutdownGone =>
      'The rig has left the network, but its computer may still be busy. Wait a minute and a half more.';

  @override
  String get shutdownSafeTitle => 'You can switch the power off';

  @override
  String get shutdownSafe =>
      'The rig has been off the network for a minute and a half, so its computer should be off. If a light on the computer still flickers, wait until it stops.';

  @override
  String get shutdownMaybeCold =>
      'The camera did not warm up as it should. It may still be cold.';

  @override
  String get shutdownRestartGoing =>
      'The rig\'s computer is restarting. Ara connects to it again by itself. This takes a minute or two.';

  @override
  String get shutdownBackTitle => 'The rig is back';

  @override
  String get shutdownBack =>
      'Its computer has restarted, and Ara is connected to it.';

  @override
  String get shutdownOverdueTitle => 'The rig is not back yet';

  @override
  String get shutdownOverdue =>
      'It has been off the network for five minutes. Check that its computer has power and that this device is on the same network. Ara keeps trying.';

  @override
  String get shutdownNotDownTitle => 'The rig did not shut down';

  @override
  String get shutdownNotRestartedTitle => 'The rig did not restart';

  @override
  String get shutdownStillUp =>
      'Its computer still answers. Do not switch the power off. Close this window and try again.';

  @override
  String get shutdownCameBack =>
      'It is on again. Do not switch the power off. If you switched it on yourself, all is well; if not, close this window and shut it down again.';

  @override
  String shutdownFailed(String why) {
    return 'That did not work: $why';
  }

  @override
  String get shutdownTipEnding =>
      'Ending the night: press to see how far it is';

  @override
  String get shutdownKeepOnTitle => 'End the night';

  @override
  String get shutdownWillStayOn => 'The rig\'s computer stays on.';

  @override
  String get shutdownGoKeepOn => 'End the night';

  @override
  String get shutdownKeepOnInstead => 'Keep the computer on';

  @override
  String get shutdownEnding => 'Ending the night';

  @override
  String get shutdownCancelKeepOn => 'Cancel';

  @override
  String get shutdownLinkLostKeepOn =>
      'Ara has no contact with the rig now. The rig goes on by itself, and its computer stays on. When Ara has contact again, this window says how it ended.';

  @override
  String get shutdownUnfinishedTitle => 'Not every step was done';

  @override
  String get shutdownAnewTitle => 'The rig started again';

  @override
  String get shutdownAnew =>
      'Ara cannot see whether every step was done. Check the mount and the camera.';

  @override
  String get shutdownDoneTitle => 'The rig is done for the night';

  @override
  String get shutdownDone =>
      'The rig\'s computer is still on. Before you cut its power, shut it down with Ara\'s power button.';

  @override
  String get shutdownDoneNoHelper =>
      'The rig\'s computer is still on, and Ara cannot shut it down: a part of its software is missing. Do not cut its power while it runs. Update the rig\'s software, or install it again. Then you can shut the computer down with Ara\'s power button.';

  @override
  String get shutdownCover =>
      'Put the cover on the telescope and switch the mount off.';

  @override
  String equipmentWaiting(String device) {
    String _temp0 = intl.Intl.selectLogic(device, {
      'camera': 'Waiting for the camera',
      'mount': 'Waiting for the mount',
      'guider': 'Waiting for the guider',
      'focuser': 'Waiting for the focuser',
      'filterWheel': 'Waiting for the filter wheel',
      'rotator': 'Waiting for the rotator',
      'flatPanel': 'Waiting for the flat panel',
      'dome': 'Waiting for the dome',
      'weather': 'Waiting for the weather station',
      'safetyMonitor': 'Waiting for the safety monitor',
      'switchDevice': 'Waiting for the switch box',
      'other': 'Waiting for the device',
    });
    return '$_temp0';
  }

  @override
  String get equipmentWaitingDetail =>
      'It has not answered yet. Ara keeps trying and connects it by itself.';

  @override
  String get equipmentWaitingChip => 'Waiting';

  @override
  String get equipmentStopWaiting => 'Stop waiting';

  @override
  String get shutdownMountWaiting =>
      'Ara is still waiting for the mount, so it cannot see that its tracking is off. Nothing can start here until the mount answers. If it will not answer, press “Stop waiting” at the mount in Settings first.';

  @override
  String get solveFrameButton => 'Solve frame';

  @override
  String get solveFrameAgain => 'Solve again';

  @override
  String get solveFrameSolving => 'Solving…';

  @override
  String get solveFrameSolved => 'Solved';

  @override
  String solveFrameSolvedIn(String seconds) {
    return 'Solved in $seconds s';
  }

  @override
  String get solveFrameAngle => 'Angle';

  @override
  String get solveFrameScale => 'Scale';

  @override
  String solveFrameFromTarget(String separation, String target) {
    return '$separation from $target, the plan\'s target.';
  }

  @override
  String get solveFrameNoSolution =>
      'No solution: too few stars or the wrong part of the sky. Try a longer exposure.';

  @override
  String get solveFrameNoFrame => 'Take a frame first, then solve it.';

  @override
  String get solveFrameLastFrame => 'LAST FRAME';

  @override
  String get solvePanelSolving => 'Solving with ASTAP…';

  @override
  String get solvePanelReady =>
      'Solve the captured frame for its sky coordinates.';

  @override
  String get solvePanelNoFrame => 'Capture a frame, then solve it.';

  @override
  String get solvePanelNoSolution =>
      'No solution — too few stars or wrong field. Try a longer exposure.';

  @override
  String solvePanelResult(String ra, String dec, String angle, String scale) {
    return 'RA $ra Dec $dec Rot $angle Scale $scale';
  }

  @override
  String get guideGraphOpen => 'Guiding graph';

  @override
  String get guideGraphRmsRa => 'RMS RA';

  @override
  String get guideGraphRmsDec => 'RMS Dec';

  @override
  String get guideGraphPeakRa => 'Peak RA';

  @override
  String get guideGraphPeakDec => 'Peak Dec';

  @override
  String guideGraphFramesShown(int shown, int total) {
    return '$shown of $total frames';
  }

  @override
  String get guideGraphShow => 'Frames shown';

  @override
  String get guideGraphHeight => 'Height';

  @override
  String get guideGraphUnits => 'Units';

  @override
  String get guideGraphArcsec => 'Arc-sec';

  @override
  String get guideGraphPixels => 'Pixels';

  @override
  String get guideGraphCorrections => 'Corrections';

  @override
  String get guideGraphClear => 'Clear';

  @override
  String get guideGraphLoadLog => 'Load log…';

  @override
  String get planNotPolarAlignedDetail =>
      'On a mount you set up tonight, pointing and long frames suffer without it. If the mount is already aligned, on a permanent pier, just start.';

  @override
  String get planPolarAlignFirst => 'Polar align first';

  @override
  String get planStartAnyway => 'Start anyway';

  @override
  String get planMyNight => 'Plan my night';

  @override
  String get nightPlanIntro =>
      'Pick the hours you can image. Ara shares them between the best targets for your gear.';

  @override
  String nightPlanFrom(String time) {
    return 'From $time';
  }

  @override
  String nightPlanTo(String time) {
    return 'To $time';
  }

  @override
  String get nightPlanTargets => 'Targets';

  @override
  String get nightPlanPlanning => 'Planning…';

  @override
  String get nightPlanSuggests => 'ARA SUGGESTS';

  @override
  String nightPlanFrames(int count, String sub) {
    return '$count × $sub';
  }

  @override
  String nightPlanAdd(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Add all $count to the plan',
      two: 'Add both to the plan',
      one: 'Add it to the plan',
    );
    return '$_temp0';
  }

  @override
  String get nightPlanAdding => 'Adding…';

  @override
  String get skyGoTo => 'Go to';

  @override
  String skyGoToTurns(int degrees, String name) {
    return 'The mount turns about $degrees° and tracks $name when it gets there. Nothing is taken or saved.';
  }

  @override
  String skyGoToTracks(String name) {
    return 'The mount tracks $name when it gets there. Nothing is taken or saved.';
  }

  @override
  String get skyGoToPlanPauses =>
      'A plan is running. Moving the mount stops guiding and pauses the plan until you resume it.';

  @override
  String get skyGoToMove => 'Move the mount';

  @override
  String skyGoToGoing(String name) {
    return 'Going to $name';
  }

  @override
  String skyGoToLeft(int degrees) {
    return '$degrees° to go';
  }

  @override
  String skyGoToTracksThere(String name) {
    return 'It tracks $name when it gets there.';
  }

  @override
  String get skyGoToStop => 'Stop the mount';

  @override
  String skyGoToNeverRises(String name) {
    return '$name never rises above your horizon here.';
  }

  @override
  String skyGoToBelowHorizon(String name) {
    return '$name is below your horizon now.';
  }

  @override
  String get skyGoToBusy =>
      'The mount is busy with another move. Try again when it has stopped.';

  @override
  String skyGoToArrived(String name) {
    return 'The mount is at $name.';
  }

  @override
  String skyMosaicAdded(int count, String name) {
    return '$count panels of $name are in the plan.';
  }

  @override
  String get skyMosaicAddPanels => 'Add panels';

  @override
  String get gsTitle => 'Guiding';

  @override
  String get gsCardTitle => 'Get guiding ready';

  @override
  String get gsIntro =>
      'Gets guiding ready for the whole night: one calibration that every target reuses, and settings Ara works out itself. About 21 minutes on a first night, 3 after.';

  @override
  String get gsCardIntro =>
      'Once a night, after Polar align. Every target tonight uses this calibration.';

  @override
  String get gsPart1 => 'Move to the tuning spot';

  @override
  String gsPart1What(String dec, String alt) {
    return 'Near the meridian: Dec $dec, $alt up.';
  }

  @override
  String get gsPart2 => 'Calibrate';

  @override
  String get gsPart2What => 'Every night. About 2 minutes.';

  @override
  String gsPart2Last(String date, String dec) {
    return 'Every night. About 2 minutes. Last: $date, at Dec $dec.';
  }

  @override
  String get gsPart3 => 'Guiding Assistant';

  @override
  String get gsPart3Needed =>
      'Not run yet for this rig, so it runs tonight. Measures drift for 10 minutes, then backlash, and sets guiding up from what it finds. About 12 minutes.';

  @override
  String gsPart3Skipped(String date) {
    return 'Last run $date. Skipped tonight, as nothing on the rig changed.';
  }

  @override
  String get gsStart => 'Start';

  @override
  String get gsRunning => 'Running…';

  @override
  String get gsStop => 'Stop';

  @override
  String get gsGuideCamera => 'Guide camera…';

  @override
  String gsAsk(String side, String dec, String alt) {
    String _temp0 = intl.Intl.selectLogic(side, {
      'north': 'north',
      'other': 'south',
    });
    return 'Move the mount to the tuning spot? It is near the meridian, high in the $_temp0: Dec $dec, $alt up. Guiding is off while it moves.';
  }

  @override
  String get gsMoveTheMount => 'Move the mount';

  @override
  String get gsMoving => 'Moving to the tuning spot…';

  @override
  String get gsMoved => 'Moved to the tuning spot';

  @override
  String gsMovedAt(String dec, String alt) {
    return 'Dec $dec, $alt up, near the meridian';
  }

  @override
  String get gsCalibrating => 'Calibrating… about 2 minutes';

  @override
  String get gsCalibrated => 'Calibrated';

  @override
  String gsCalibratedAt(String dec) {
    return 'Calibrated at Dec $dec';
  }

  @override
  String gsMeasuring(String left) {
    return 'Measuring drift… $left left';
  }

  @override
  String get gsMeasuringStart => 'Measuring drift…';

  @override
  String get gsBacklashNext =>
      'Then it checks backlash, which nudges the mount north and back a little.';

  @override
  String get gsMeasuringBacklash => 'Checking backlash…';

  @override
  String get gsReadyTitle => 'Guiding ready for tonight';

  @override
  String gsReadyCalibrated(String time, String dec) {
    return 'Calibrated at $time at Dec $dec. Every target tonight uses it.';
  }

  @override
  String gsReadyAssistantSkipped(String date) {
    return 'Guiding Assistant: last run $date. Skipped tonight, as nothing on the rig changed.';
  }

  @override
  String get gsReadyAssistantTonight => 'Guiding Assistant: run tonight.';

  @override
  String get gsThen => 'Then start your plan or pick a target.';

  @override
  String get gsCalibrateAgain => 'Calibrate again';

  @override
  String get gsRunAssistant => 'Run assistant';

  @override
  String get gsStopped => 'Stopped. The mount stays where it is.';

  @override
  String gsFailed(String reason) {
    return 'Did not finish: $reason';
  }

  @override
  String get gsConnectGuider => 'Connect the guider first.';

  @override
  String gsRowRunning(int part) {
    return 'Part $part of 3: running';
  }

  @override
  String get gsRowReady => 'Ready for tonight';

  @override
  String get gsRowNotReady => 'Calibrate and tune once tonight';

  @override
  String get guideSuggestDither => 'Dither';

  @override
  String get guideDitherRaOnly => 'RA only';

  @override
  String get guideDecOneWayDitherHint =>
      'With one-way Dec, dithering in RA only is recommended. Leave it off if your camera has strong fixed-pattern noise.';

  @override
  String get simpleGuideSetsItself =>
      'Ara sets guiding itself in the Guiding step.';

  @override
  String get simpleGuideExpertSettings => 'Expert settings';

  @override
  String stepTuned(String items) {
    return 'Guiding tuned for this rig: $items.';
  }

  @override
  String get stepTunedNothing =>
      'Guiding Assistant done: nothing needed changing.';

  @override
  String stepExposure(String seconds) {
    return '$seconds s exposures';
  }

  @override
  String get stepDecNorth => 'Dec north only';

  @override
  String get stepDecSouth => 'Dec south only';

  @override
  String get stepDecBoth => 'Dec both ways';

  @override
  String get stepDecOff => 'Dec guiding off';

  @override
  String stepBacklash(String ms) {
    return 'backlash $ms ms';
  }

  @override
  String get stepBacklashOff => 'backlash compensation off';

  @override
  String get stepDitherRaOnly => 'dither in RA only';

  @override
  String get stepDitherBothAxes => 'dither in RA and Dec';

  @override
  String get stepUndone => 'Put back the guider settings from before.';

  @override
  String get stepUndo => 'Undo';

  @override
  String get sequencerRowRunning => 'running';

  @override
  String get sequencerRowPaused => 'paused';

  @override
  String get sequencerRowDone => 'done';

  @override
  String sequencerDeleted(String label) {
    return 'Deleted $label';
  }

  @override
  String get liveEditLocked =>
      'Items at or before the running one are locked while it runs.';

  @override
  String get liveEditSaved =>
      'Saved. Frames that start now use the new settings.';

  @override
  String liveEditItemGone(String keys) {
    return 'The plan changed on the rig and an item you edited is gone, so your change to $keys was not kept.';
  }

  @override
  String get liveEditBusy =>
      'Hold on — the previous change is still being applied.';

  @override
  String liveEditFixedValue(String key) {
    return '$key can\'t be changed while the run is going. Stop the run to change it.';
  }

  @override
  String get liveEditUnsavedLayout =>
      'Your unsaved changes add, remove or move items, and the running plan can\'t take them. Undo them, then try again.';

  @override
  String get liveEditStructure =>
      'While the run is going you can change settings and add, remove or reorder upcoming items. Adding or removing a loop rule or trigger needs the run to finish.';

  @override
  String get liveEditSpotPassed =>
      'That spot has already run — add after the current item.';

  @override
  String get liveEditItemStarted =>
      'That item has already started — use Skip to drop the current one, or wait for it to finish.';

  @override
  String get liveEditOtherGroup =>
      'While running, items can be reordered within their group — moving into a different group needs the run to finish.';

  @override
  String get stepDetails => 'Details';

  @override
  String stepCheckGuideRateSet(String rate) {
    return 'The mount\'s guide rate was $rate× sidereal, so Ara set it to 0.5× before calibrating.';
  }

  @override
  String stepCheckGuideRate(String rate) {
    return 'The mount\'s guide rate is $rate× sidereal. Set it between 0.5× and 1× on the mount\'s hand controller or app, then press Calibrate again.';
  }

  @override
  String stepCheckBinningSet(String bin) {
    return 'The guide camera now bins $bin×$bin: its pixels are finer than guiding needs.';
  }

  @override
  String stepCheckBinningNoDarks(String bin) {
    return 'Binning the guide camera $bin×$bin would suit this rig. Take guide darks at $bin×$bin first.';
  }

  @override
  String stepCheckCalStepSet(String ms) {
    return 'Calibration step set to $ms ms, for about 12 steps each way.';
  }

  @override
  String stepCheckCalFew(String steps) {
    return 'Calibration took only $steps steps each way; 8 to 14 is best. Use a shorter calibration step.';
  }

  @override
  String stepCheckCalMany(String steps) {
    return 'Calibration took $steps steps each way; 8 to 14 is best. Use a longer calibration step.';
  }

  @override
  String stepCheckCalStep(String ms) {
    return 'About $ms ms suits this mount.';
  }

  @override
  String stepCheckSnr(String snr) {
    return 'The guide star is faint (SNR $snr; 10 or more is best). Try a longer guide exposure or a brighter star.';
  }

  @override
  String get stepTipMountBacklash =>
      'Turn off the mount\'s own backlash compensation; the guider handles it.';

  @override
  String get paKnobSpread => 'Measurement spread (°, 20 to 90)';

  @override
  String get paKnobSpreadHint =>
      'Wider measures the axis more accurately; this is all the turns together';

  @override
  String paAdvancedSummary(String spread, String exposure) {
    return '$spread° spread · $exposure s';
  }

  @override
  String paStartHint(String spread) {
    return 'The mount turns $spread° in all from Home, in two halves, and measures its axis.';
  }

  @override
  String paAccuracyUnknown(String value) {
    return '$value (accuracy unknown)';
  }

  @override
  String get paAccuracyUnknownShort => 'accuracy unknown';

  @override
  String get paSteady => 'Steady';

  @override
  String get paSettling => 'Settling…';

  @override
  String get paReading => 'Waiting for readings…';

  @override
  String get paSingleHint => 'Turn a knob, then tap Take frame';

  @override
  String get paSingleTapHint => 'Tap Take frame to measure again';

  @override
  String get paNoPreview => 'No preview with the main camera';

  @override
  String paSpreadCut(String used, String setting) {
    return 'Turned $used° in all, not the $setting° set: a wider turn could lift the counterweight above level.';
  }

  @override
  String get paPrecisionMeasure => 'Measure precision';

  @override
  String get paPrecisionMeasureHint =>
      'Measures the alignment again three times from Home without adjusting, to show how far the results really spread.';

  @override
  String get paActionPrecision => 'measure precision';

  @override
  String paPrecisionMeasuring(int current, int count) {
    return 'Measuring precision: $current of $count';
  }

  @override
  String get paPrecisionTitle => 'Repeat test';

  @override
  String paPrecisionResult(String spread, String stated) {
    return 'The results spread ± $spread; each measurement said ± $stated.';
  }

  @override
  String paPrecisionResultNoStated(String spread) {
    return 'The results spread ± $spread.';
  }

  @override
  String paPrecisionMean(String value) {
    return 'Average error $value';
  }

  @override
  String get paPrecisionHonest => 'Each measurement\'s ± was honest.';

  @override
  String get paPrecisionOverclaimed =>
      'The results scatter more than each measurement said: trust the spread, not the single ±.';

  @override
  String get paPrecisionCameraMoves =>
      'The guide scope or the camera moved the same way each time, so results that agree do not prove that they are right.';

  @override
  String paPrecisionPrevious(String date, String spread, String mean) {
    return 'Earlier test ($date): spread ± $spread, average $mean.';
  }

  @override
  String paPrecisionPreviousNoSpread(String date, String mean) {
    return 'Earlier test ($date): average $mean.';
  }

  @override
  String paDriftAbout(String value, String sigma) {
    return 'Guiding drift (10-minute test): about $value ± $sigma (rough)';
  }

  @override
  String paDriftAboutRough(String value) {
    return 'Guiding drift (10-minute test): about $value (rough)';
  }

  @override
  String paDriftAtLeast(String value) {
    return 'Guiding drift (10-minute test): at least $value';
  }

  @override
  String get paDriftAgrees => 'It agrees with Polar Align.';

  @override
  String paDriftHigher(String align) {
    return 'That is much more than the $align of Polar Align, so the mount may be further off the pole than Polar Align says. Check that the guide scope, the camera and their cables are tight, then run Polar Align again.';
  }

  @override
  String get paDriftHigherNoAlign =>
      'That is much more than Polar Align says. Check that the guide scope, the camera and their cables are tight, then run Polar Align again.';

  @override
  String get paDriftLower =>
      'Drift reads less than Polar Align. A drift test sees only part of the error where the mount pointed; Polar Align\'s check measures the whole axis.';

  @override
  String get paDriftOlder =>
      'Measured before this alignment: run the Guiding step\'s assistant again to check it.';

  @override
  String unitsDitherHint(String arcsec, String guidePx) {
    return '= $arcsec″ on the sky, $guidePx guide-camera px';
  }

  @override
  String unitsSettleHint(String guidePx) {
    return '= $guidePx guide-camera px';
  }

  @override
  String get unitsNeedOptics =>
      'Enter the main and guide optics to see this in guide-camera pixels';

  @override
  String get frameGuidingTitle => 'Guiding';

  @override
  String frameGuidingRms(String total, String ra, String dec, String peak) {
    return 'Guiding $total″ (RA $ra″, Dec $dec″), peak $peak″';
  }

  @override
  String get frameGuidingNone => 'Nothing was guided during this frame';

  @override
  String frameStretchRa(String rms) {
    return 'Stars stretched along RA: RA guiding $rms″ during this frame';
  }

  @override
  String frameStretchDec(String rms) {
    return 'Stars stretched along Dec: Dec guiding $rms″ during this frame';
  }

  @override
  String frameStretchBetween(String rms) {
    return 'Stars stretched between RA and Dec: guiding $rms″ during this frame';
  }

  @override
  String frameStretchPicture(String angle) {
    return 'Stars stretched at $angle° in the picture (no plate solve yet to tell RA from Dec)';
  }

  @override
  String frameGuidingHigh(String median) {
    return 'Guiding far worse than tonight\'s usual $median″';
  }

  @override
  String get frameStretchHigh =>
      'Stars far more stretched than tonight\'s usual';

  @override
  String get frameStartedUnsettled => 'Started before guiding settled';

  @override
  String get frameNightTitle => 'Guiding tonight';

  @override
  String get frameNightTuningOff => 'Ara tunes guiding is off.';

  @override
  String get frameNightNoChanges => 'Ara has not changed guiding tonight.';

  @override
  String get frameNightAxisRa => 'RA';

  @override
  String get frameNightAxisDec => 'Dec';

  @override
  String frameNightRaised(String axis, String pct) {
    return '$axis correction raised to $pct%';
  }

  @override
  String frameNightLowered(String axis, String pct) {
    return '$axis correction lowered to $pct%';
  }

  @override
  String frameNightExposure(String sec) {
    return 'guide exposure changed to $sec s';
  }

  @override
  String frameNightLine(String time, String change, String outcome) {
    return '$time guiding: $change$outcome';
  }

  @override
  String get frameNightRounder => ', stars rounder after';

  @override
  String get frameNightBetter => ', guiding better after';

  @override
  String get frameNightNoWorse => ', no worse after';

  @override
  String get frameNightReverted => ', put back: frames got worse';

  @override
  String get frameNightChecking => ', checking the next frames';

  @override
  String get frameNightNoneFlagged => 'No frame stood out tonight.';

  @override
  String frameNightFlaggedCount(String count, String total) {
    return '$count of $total frames stood out';
  }

  @override
  String frameNightFlaggedLine(String time, String target, String reason) {
    return '$time $target: $reason';
  }

  @override
  String get frameNightNoFrames => 'No guided frames tonight yet.';

  @override
  String get darksTitle => 'Guide darks';

  @override
  String get darksLineNone => 'Guide darks: none yet';

  @override
  String darksLine(String binnings, String range, String date) {
    return 'Guide darks: $binnings, $range, built $date';
  }

  @override
  String darksTwoBinnings(String first, String second) {
    return '$first and $second';
  }

  @override
  String darksMinutes(int n) {
    return 'about $n min';
  }

  @override
  String darksSeconds(int n) {
    return '$n s';
  }

  @override
  String darksIntro(String binnings, String range, String time) {
    return 'Ara takes darks for $binnings, $range, so guide frames match what it guides with. It takes $time.';
  }

  @override
  String get darksCoverAuto =>
      'Ara closes the cover for this, and leaves it as it was after.';

  @override
  String get darksCapNote => 'Ara asks you to cap the guide scope first.';

  @override
  String get darksCapAsk =>
      'Put the cap on the guide scope, then press Continue.';

  @override
  String get darksBuild => 'Build guide darks';

  @override
  String get darksContinue => 'Continue';

  @override
  String get darksStop => 'Stop';

  @override
  String get darksLater => 'Later';

  @override
  String get darksClose => 'Close';

  @override
  String get darksTryAgain => 'Try again';

  @override
  String get darksClosingCover => 'Closing the cover…';

  @override
  String get darksChecking => 'Checking that no light gets in…';

  @override
  String get darksOpeningCover => 'Opening the cover…';

  @override
  String darksBuilding(String what) {
    return 'Taking darks ($what)…';
  }

  @override
  String darksTimeLeft(String time) {
    return '$time left';
  }

  @override
  String get darksDone => 'Guide darks are ready.';

  @override
  String get capTakeOff => 'Take the cap off the guide scope.';

  @override
  String get capStillOn =>
      'Is the cap still on the guide scope? The guide camera sees only black.';

  @override
  String get capStillOnShort => 'Is the cap still on?';

  @override
  String get capStillOnDetail =>
      'The guide camera sees only black. Take the cap off the guide scope.';

  @override
  String get capIsOff => 'The cap is off';

  @override
  String capGuiderSaid(String words) {
    return 'The guider said: $words';
  }

  @override
  String get darksStopped => 'Stopped. No new guide darks were kept.';

  @override
  String get darksMissingLine =>
      'Guide darks are missing for what Ara may guide with.';

  @override
  String get darksRigSetupMissing =>
      'Not built yet. Cap the guide scope and build them.';

  @override
  String get darksWizardToggle => 'Build guide darks now';

  @override
  String get darksWizardToggleHint =>
      'After Save, Ara asks you to cap the guide scope (or closes its cover), then takes darks for every binning it may guide with. You can skip it.';

  @override
  String get darksWizardNotStarted =>
      'Guide darks were not built. Connect the guider, then build them from Rig setup or the Guiding step.';

  @override
  String get darksWizardDoneBody =>
      'Your profile is saved and active. Now the guide darks: once started, they finish on the server even if you leave.';

  @override
  String get darksChange => 'Change';

  @override
  String get darksShortest => 'Shortest exposure';

  @override
  String get darksLongest => 'Longest exposure';

  @override
  String get darksBinning => 'Binning';

  @override
  String get darksBothBinnings => 'Both';

  @override
  String get darksOneBinningNote =>
      'The guider keeps darks for one binning at a time. Ara guides with the one you choose.';

  @override
  String get darksNarrowNote =>
      'Ara then guides only with what these darks cover.';

  @override
  String get darksBuildAgain => 'Build again';

  @override
  String darksProgress(String binning, String exposure, int n, int count) {
    return 'Taking darks: $binning, $exposure ($n of $count)…';
  }

  @override
  String get darksStopping => 'Stopping…';

  @override
  String get darksStoppingAfterSet => 'Stopping after this frame set…';

  @override
  String get darksReasonNone => 'There are no guide darks yet.';

  @override
  String get darksReasonCamera =>
      'The guide darks are from another guide camera.';

  @override
  String get darksReasonGain =>
      'The guide darks were taken with another camera gain.';

  @override
  String get darksReasonTemperature =>
      'The guide darks were taken at another camera temperature.';

  @override
  String get darksReasonBinning => 'The guide darks are for another binning.';

  @override
  String get darksReasonExposure =>
      'The guide darks do not cover the exposures Ara guides with.';

  @override
  String get darksReasonOld => 'The guide darks are more than 90 days old.';

  @override
  String get darksReasonPending =>
      'Ara wants to guide with a binning or exposure that has no darks yet.';

  @override
  String get darksReasonUnrecorded =>
      'The guider has darks that Ara did not build. Ara can\'t tell if they match.';

  @override
  String darksReasonUnrecordedRange(String range) {
    return 'The guider has darks for $range that Ara did not build. Ara can\'t tell if they match.';
  }

  @override
  String get darksMsgCoverNotClosed =>
      'The cover did not close. Close it, or cap the guide scope, then try again.';

  @override
  String get darksMsgStars =>
      'The guide camera sees stars. Cover the guide scope fully, then try again.';

  @override
  String get darksMsgLight =>
      'The guide camera sees light. Cover the guide scope fully, then try again.';

  @override
  String get darksMsgNoCopy =>
      'Ara could not keep a copy of the darks that the guider has. Check the free space on the rig, then try again.';

  @override
  String get darksMsgNotBack =>
      'The build ended early, and the darks from before are not back yet. Ara kept a copy, and puts it back when the guider and its camera are connected and the rig has free space.';

  @override
  String get darksMsgMayBeGone =>
      'The build ended early, and the darks from before may be gone. Ara can\'t keep a copy of them on this rig.';

  @override
  String get darksMsgBinningNotRestored =>
      'The guide camera\'s binning is not back to what it was. If the guider or its camera is not connected, connect it, and Ara tries again.';

  @override
  String get darksMsgNoBinTwo =>
      'The guide camera can\'t bin 2×2. The darks are for the binning in use.';

  @override
  String get darksMsgEarlierBuild =>
      'The guider still takes the darks of an earlier build. Try again in a few minutes.';

  @override
  String get darksMsgFinishedAnyway =>
      'It was too late to stop: the darks are built.';

  @override
  String get darksMsgProfileChanged =>
      'Another profile was opened during the build, so Ara did not note these darks for it.';

  @override
  String get darksMsgCoverNotOpened =>
      'The cover did not open again. Open it before you image.';

  @override
  String get gsPart4 => 'Guided check';

  @override
  String get gsPart4What =>
      'After the assistant: guides for 3 minutes, then sets settle, aggressiveness and dither from what it sees.';

  @override
  String get gsChecking => 'Guiding for 3 minutes…';

  @override
  String stepGuidedRms(String rms) {
    return 'guided RMS $rms″';
  }

  @override
  String stepSettle(String arcsec) {
    return 'settle $arcsec″';
  }

  @override
  String stepRaAggressiveness(String pct) {
    return 'RA aggressiveness $pct%';
  }

  @override
  String stepDecAggressiveness(String pct) {
    return 'Dec aggressiveness $pct%';
  }

  @override
  String stepDitherPx(String px) {
    return 'dither $px px';
  }

  @override
  String stepDitherEvery(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'dither every $n frames',
      one: 'dither every frame',
    );
    return '$_temp0';
  }

  @override
  String get homeAskTitle => 'Is the mount at Home?';

  @override
  String get homeAskCheckedTitle => 'Mount position checked';

  @override
  String get homeAskWhyAtHomeOnConnect =>
      'It said Home as soon as it connected. It also does that after a power cut, wherever it really points, so Ara checks with you before it moves.';

  @override
  String get homeAskWhyPoseJumpOnReconnect =>
      'Its position moved while it was disconnected, as after a power cut, so Ara checks with you before it moves.';

  @override
  String get homeAskWhyAtHomeWithoutCommand =>
      'It started saying Home with nothing asked of it, as after a power blip, so Ara checks with you before it moves.';

  @override
  String get homeAskWhyPoseJumpInSession =>
      'Its position jumped with nothing asked of it, as after a power blip, so Ara checks with you before it moves.';

  @override
  String get homeAskWhyStopUnconfirmed =>
      'Ara could not confirm the mount stopped after Polar Align moved it, so it may have moved on. Ara checks with you before it moves.';

  @override
  String get homeAskWhyNotReadYet =>
      'It was just connected and Ara is still reading where it points. Try again in a few seconds.';

  @override
  String get homeAskWhere => 'Where the mount says it points';

  @override
  String get homeAskWhereShort => 'The mount says';

  @override
  String get homeAskLive => '● live from the mount';

  @override
  String get homeAskRa => 'RA';

  @override
  String get homeAskDec => 'Dec';

  @override
  String get homeAskAlt => 'Alt';

  @override
  String get homeAskAz => 'Az';

  @override
  String get homeAskPierSide => 'Pier side';

  @override
  String get homeAskEast => 'East';

  @override
  String get homeAskWest => 'West';

  @override
  String get homeAskAtHome => 'At Home';

  @override
  String get homeAskNotAtHome => 'Not at Home';

  @override
  String get homeAskTracking => 'Tracking';

  @override
  String get homeAskNotTracking => 'Not tracking';

  @override
  String homeAskPole(String dec, String alt) {
    return 'Home is the pole: Dec $dec, Alt $alt (your latitude), counterweights down.';
  }

  @override
  String homeAskPoleNoSite(String dec) {
    return 'Home is the pole: Dec $dec, counterweights down.';
  }

  @override
  String get homeAskYes => 'Yes, it\'s at Home';

  @override
  String get homeAskPhoto => 'Check with a photo';

  @override
  String get homeAskSendHome => 'Send it Home';

  @override
  String get homeAskCancel => 'Cancel';

  @override
  String get homeAskTryAgain => 'Try again';

  @override
  String get homeAskSayNotHome =>
      'It does not say Home now: send it Home first, then answer.';

  @override
  String get homeAskGoingHome => 'Going Home…';

  @override
  String get homeAskAtHomeNow => 'It says Home now. Is it really at the pole?';

  @override
  String get homeAskPhotoRunning => 'Taking a photo to see where it points…';

  @override
  String get homeAskPhotoTook =>
      'Ara took one photo and found where it points.';

  @override
  String get homeAskPhotoAgrees =>
      'The photo agrees with where the mount says it points.';

  @override
  String get homeAskPhotoDisagrees => 'The photo disagrees';

  @override
  String homeAskCompare(String photo, String mount, String apart) {
    return 'Photo: Dec $photo · Mount: Dec $mount · $apart apart';
  }

  @override
  String get homeAskLostTrackHome =>
      'The mount lost track of where it is. Send it Home, then check again.';

  @override
  String get homeAskLostTrackHand =>
      'The mount lost track of where it is. Send it Home with its hand controller, or turn it to the pole by hand, then check again.';

  @override
  String get homeAskCheckAgain => 'Check again';

  @override
  String homeAskCarryOn(String action) {
    return 'Carry on with $action';
  }

  @override
  String get homeAskActionPolarAlign => 'Polar Align';

  @override
  String get homeAskActionRepeatTest => 'the repeat test';

  @override
  String get homeAskActionGuiding => 'the Guiding step';

  @override
  String get homeAskActionGoTo => 'the GoTo';

  @override
  String get homeAskActionPark => 'Park';

  @override
  String get homeAskActionHome => 'Home';

  @override
  String get homeAskActionCenter => 'Center';

  @override
  String get homeAskActionPlan => 'the plan';

  @override
  String get homeAskConnectTitle => 'Mount connected. Is it at Home?';

  @override
  String homeAskConnectBody(String dec, String alt) {
    return 'It says Dec $dec, Alt $alt. Answer now and Polar Align won\'t need to ask.';
  }

  @override
  String homeAskConnectBodyNoAlt(String dec) {
    return 'It says Dec $dec. Answer now and Polar Align won\'t need to ask.';
  }

  @override
  String get homeAskNotSure => 'Not sure';

  @override
  String get paHereRefusalCounterweightUp =>
      'Polar Align can\'t start from here: the counterweight is above level where the scope points now. Point the scope on the other side of the meridian, with the counterweight down, then start again.';

  @override
  String get paHereRefusalHorizon =>
      'Polar Align can\'t turn the mount safely from here: its turns would take the scope under your horizon. Point higher in the east or nearer the meridian, then start again.';

  @override
  String get paHereRefusalCounterweight =>
      'Polar Align can\'t turn the mount safely from here: its turns would lift the counterweight above level. Point higher in the east or nearer the meridian, then start again.';

  @override
  String get paHereRefusalClearance =>
      'Polar Align can\'t turn the mount safely from here: its turns would take the scope past the clearance limit. Point lower in the sky, nearer the meridian, then start again.';

  @override
  String get paHereRefusalUnread =>
      'Polar Align can\'t start from here: the mount didn\'t say where it points. Check the mount\'s connection, then start again.';

  @override
  String get paHereRefusalGeneric =>
      'Polar Align can\'t turn the mount safely from here. Point higher in the east or nearer the meridian, then start again.';

  @override
  String get paHerePoleTitleNorth => 'Can you see Polaris from the scope?';

  @override
  String get paHerePoleTitleSouth =>
      'Can you see Sigma Octantis from the scope?';

  @override
  String get paHerePoleBody =>
      'Polar Align works best from Home, pointing at the pole. If trees or a house are in the way, it can start from any clear patch of sky instead.';

  @override
  String get paHerePoleYes => 'Yes, start from Home';

  @override
  String get paHerePoleYesSub => 'The usual way. Nothing to aim.';

  @override
  String get paHerePoleNo => 'No, start from where it points';

  @override
  String get paHerePoleNoSubNorth =>
      'Point at clear sky, ideally south and high, then Start.';

  @override
  String get paHerePoleNoSubSouth =>
      'Point at clear sky, ideally north and high, then Start.';

  @override
  String get paHerePointTitle => 'Start from where it points';

  @override
  String get paHerePointNorth =>
      'Point the scope at clear sky, ideally high in the south, then press Start.';

  @override
  String get paHerePointSouth =>
      'Point the scope at clear sky, ideally high in the north, then press Start.';

  @override
  String get paHereCancel => 'Cancel';

  @override
  String get paHereModeLabel => 'Start from';

  @override
  String get paHereModeHome => 'Home';

  @override
  String get paHereModeHere => 'Here';

  @override
  String get flipAlertTitle => 'The mount is about to flip';

  @override
  String flipAlertMovesIn(String time) {
    return 'The mount moves in $time';
  }

  @override
  String get flipAlertMovesSoon => 'The mount moves soon';

  @override
  String get flipAlertMoving => 'The mount is moving now';

  @override
  String get flipAlertWhy =>
      'No meridian flip is confirmed on this profile yet. Stop the run if the scope could hit the mount.';

  @override
  String get flipAlertStopRun => 'Stop run';

  @override
  String get flipAlertKeepGoing => 'OK, keep going';

  @override
  String get flipAlertStopping => 'Stopping the run…';

  @override
  String get flipAlertStopped => 'The run is stopped';

  @override
  String get flipAlertTrackingAgain =>
      'The mount is tracking again, so the scope keeps moving with the sky. Stop tracking or park the mount if the scope could hit it.';

  @override
  String get flipAlertTrackingStopped => 'The mount has stopped tracking.';

  @override
  String get flipAlertParking => 'The mount is parking.';

  @override
  String get flipAlertStopTracking => 'Stop tracking';

  @override
  String get flipAlertActionStopTracking => 'stop tracking';

  @override
  String get flipAlertActionPark => 'park the mount';

  @override
  String get guidePausedRun => 'The run is paused. Press Resume to carry on.';

  @override
  String wizardEditTitle(String name) {
    return 'Edit $name';
  }

  @override
  String get wizardEditReviewIntro =>
      'These are the saved settings. Tap Edit to change a section, then choose Save changes. Everything else stays as it is.';

  @override
  String get wizardEditChangedIntro =>
      'You have changes that are not saved yet. Choose Save changes to keep them.';

  @override
  String get wizardEditBasicsIntro =>
      'The name of this profile and your observing site.';

  @override
  String get wizardEditInSettings => 'Change in Settings';

  @override
  String get wizardEditBackToReview => 'Back to review';

  @override
  String get wizardEditSave => 'Save changes';

  @override
  String wizardEditSaved(String name) {
    return 'Saved: $name';
  }

  @override
  String get wizardEditNothing => 'Nothing was changed.';

  @override
  String wizardEditUnsaved(String name) {
    return 'Your changes to $name are not saved.';
  }

  @override
  String get wizardEditNoAnswer =>
      'Your rig did not answer. Your changes are still here: try again when it is back.';

  @override
  String wizardEditNotActive(String name) {
    return '$name is no longer the active profile on your rig, so Ara did not save it. Make it active, then open Edit again.';
  }

  @override
  String get wizardEditBusy =>
      'A plan or guiding is running. Stop it, then save. Your changes are still here.';

  @override
  String get wizardEditChangedElsewhere =>
      'These settings were changed on your rig or on another device. Ara did not write over them. Close this page and open Edit again to see them.';

  @override
  String get wizardEditSavedSome =>
      'Some of your changes were saved before that.';

  @override
  String wizardEditAskTitle(String name) {
    return 'Switch to $name?';
  }

  @override
  String get wizardEditAskBody =>
      'Ara can only edit the active profile, so it makes this one active first and connects its devices.';

  @override
  String get wizardEditAskYes => 'Switch and edit';

  @override
  String get wizardEditSwitchBusy =>
      'A plan or guiding is running. Stop it before you switch to another profile.';

  @override
  String get profilesTitle => 'Profiles';

  @override
  String get profilesImport => 'Import';

  @override
  String get profileImportNoRig =>
      'Connect to your rig first to import a profile.';

  @override
  String get profileImportPick => 'Choose a shared profile file';

  @override
  String get profileImportActionPick => 'open the file picker';

  @override
  String get profileImportUnreadable => 'Couldn\'t read the selected file.';

  @override
  String get profileImportTooLarge =>
      'That file is too large to be a profile share.';

  @override
  String get profileImportNotShare => 'That file isn\'t a profile share.';

  @override
  String get profileImportActionRead => 'read that share file';

  @override
  String get profileImportActionImport => 'import that profile';

  @override
  String profileImportDone(String name) {
    return 'Imported \"$name\" — make it active, then set up your equipment in the wizard.';
  }

  @override
  String profileImportTitle(String name) {
    return 'Import \"$name\"?';
  }

  @override
  String get profileImportAsk =>
      'Import this shared profile as a new template?';

  @override
  String get profileImportYouSetUp =>
      'You\'ll set these up yourself after importing:';

  @override
  String get profileImportExpired =>
      'This preview has expired — pick the file again to import.';

  @override
  String profileImportExpires(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: 'about $minutes minutes',
      one: 'about a minute',
      zero: 'less than a minute',
    );
    return 'Import within $_temp0 — this preview expires after that.';
  }

  @override
  String get profilesAdd => 'Add profile';

  @override
  String get profilesNone =>
      'No profiles yet. Choose Add profile to create one.';

  @override
  String get profilesActive => 'Active';

  @override
  String get profilesMakeActive => 'Make active';

  @override
  String get profilesRename => 'Rename';

  @override
  String get profilesRenameTitle => 'Rename profile';

  @override
  String get profilesExport => 'Export…';

  @override
  String get profilesDelete => 'Delete';

  @override
  String get wizardEditEquipmentIntro =>
      'The gear this profile uses. A device that is switched off stays in the profile. A new choice is connected when you save.';

  @override
  String get wizardEditGearUnknown =>
      'Ara could not read which devices this profile uses, so they stay as they are. You can change everything else.';

  @override
  String get wizardEditGearKept => 'They stay as they are';

  @override
  String wizardEditNewGear(String names) {
    return 'New gear: $names. Ara connects it when you save. What Ara learned for the old one, such as its focus or guiding, starts over.';
  }

  @override
  String get wizardEditGuidingIntro =>
      'How you guide and your exposure range. Saving takes no new darks.';

  @override
  String get wizardEditFocalLength => 'Focal length (mm)';

  @override
  String get wizardEditAperture => 'Aperture (mm)';

  @override
  String get wizardEditPixelSize => 'Pixel size (µm)';

  @override
  String get wizardEditPixelSizeNote =>
      'The camera sets this again each time it connects, if it reports it.';

  @override
  String get wizardEditFilterNames => 'Filter names';

  @override
  String get wizardEditFilterNamesNote =>
      'In slot order, with a comma between them.';

  @override
  String get wizardEditGuiderNotTold =>
      'The guider did not get its new settings. Send them from Settings → OpenAstro Guider.';

  @override
  String get actionReadProfile => 'read this profile';

  @override
  String get actionSaveProfileChanges => 'save your changes';

  @override
  String wizardReviewFlipStops(int minutes) {
    return 'Ara stops the mount $minutes min before the meridian and alerts you';
  }

  @override
  String get wizardReviewFlipPast =>
      'Never. The mount tracks past the meridian';

  @override
  String get wizardFlipUnknownNote =>
      'Until you choose, your rig keeps the setting it has.';

  @override
  String get wizardFlipAutoNote =>
      'Ara flips the mount by itself and carries on with the plan.';

  @override
  String get wizardFlipPromptNote =>
      'Ara stops the mount before the meridian, pauses the plan and alerts you. It does not flip.';

  @override
  String get wizardFlipNeverNote =>
      'Careful: Ara neither flips nor stops the mount at the meridian, so the telescope can hit the tripod.';

  @override
  String get rigSettleLabel => 'Settle time after a slew (s)';

  @override
  String get rigSettleNote =>
      'How long Ara waits before it goes on. Empty: 5 s. A flip has its own time.';

  @override
  String rigSettleRange(int max) {
    return 'Enter 0 to $max, or leave it empty.';
  }

  @override
  String rigSettleSeconds(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds s',
      zero: 'No wait',
    );
    return '$_temp0';
  }

  @override
  String get rigSettleDefault => 'Chosen by Ara (5 s)';

  @override
  String get rigRotatorMin => 'Minimum angle (°)';

  @override
  String get rigRotatorMax => 'Maximum angle (°)';

  @override
  String get rigRotatorNote =>
      'How far your cables let the rotator turn, in its own (mechanical) angles. The range runs up from the minimum to the maximum, so 350 to 10 is 20° wide. Leave both empty for no limits. Set them again if you change Reverse.';

  @override
  String get rigRotatorOneMissing =>
      'Fill in both angles, or leave both empty.';

  @override
  String get rigRotatorOutOfBounds => 'Use angles from -360 to 360.';

  @override
  String get rigRotatorSameAngle =>
      'The two angles are the same, so the rotator could not turn.';

  @override
  String get rigRotatorFullTurn =>
      'That is a full turn. Leave out at least 2°, or leave both empty for no limits.';

  @override
  String get rigRotatorNoLimits => 'No limits';

  @override
  String get rigBridgeBad =>
      'Use host or host:port, for example 192.168.1.50:6800.';

  @override
  String get rigBridgeNote =>
      'Empty: Ara looks for it by itself. With an address, Ara asks that one too.';

  @override
  String get rigSetupTooOld =>
      'Your rig needs newer software to keep a settle time, rotator limits or an AlpacaBridge address.';

  @override
  String refusalRotatorOutOfRange(String target, String min, String max) {
    return 'The rotator may not turn to $target°. Your limits allow $min° to $max°. Change them in Settings → Rig limits & bridge, or use another rotation.';
  }

  @override
  String get refusalRotatorAngleUnreadable =>
      'The rotator does not say where it points, so Ara cannot keep it inside your limits. Connect it again, then try again.';

  @override
  String get refusalRotatorNotConnected =>
      'No rotator is connected. Connect it, then try again.';

  @override
  String get refusalFlatPanelNotConnected =>
      'No flat panel is connected. Connect it, then try again.';

  @override
  String get refusalFocuserCannotStop => 'This focuser cannot be stopped.';

  @override
  String get refusalFlatCoverCannotStop => 'This cover cannot be stopped.';

  @override
  String get refusalDomeNotConnected =>
      'No dome is connected. Connect it, then try again.';

  @override
  String get deviceTargetShort => 'Target';

  @override
  String get deviceRefocusInPlans => 'Refocus in plans';

  @override
  String get deviceKeepSharp => 'Keep sharp';

  @override
  String get deviceTurnToLabel => 'Turn to';

  @override
  String get deviceReverse => 'Reverse';

  @override
  String get rotatorReverseDirection => 'Reverse direction';

  @override
  String get padStopGuidingShort => 'Stop guiding to move';

  @override
  String limitsAndUp(int deg) {
    return '$deg° and up';
  }

  @override
  String limitsBetween(int low, int high) {
    return '$low° to $high°';
  }

  @override
  String get deviceFollowMount => 'Follow mount';

  @override
  String get deviceAutofocusFilter => 'Autofocus filter';

  @override
  String get previewShots => 'Shots';

  @override
  String calibrationFlatsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count flats',
      one: '1 flat',
    );
    return '$_temp0';
  }

  @override
  String get guiderDitherEvery => 'Dither every';

  @override
  String get focusToolsRow => 'Focus tools';

  @override
  String get focusToolsRowHint => 'By hand, offsets';

  @override
  String get polarGoHome => 'Go to Home';

  @override
  String get polarStartOver => 'Start over';

  @override
  String get polarDoneCheck => 'Done, check it';

  @override
  String get guideGraphLines => 'RA solid · Dec dashed';

  @override
  String get gsOnceANight => 'Once a night';

  @override
  String get planQueue => 'Queue';

  @override
  String planQueueTargets(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count targets',
      one: '1 target',
    );
    return '$_temp0';
  }

  @override
  String get planQueueEmpty => 'Empty';

  @override
  String get planQueueNothing =>
      'Nothing in the queue yet. Pick a target, then Add to queue.';

  @override
  String get planQueueEdit => 'Edit';

  @override
  String get planQueueFirst => 'first';

  @override
  String get planQueueNow => 'now';

  @override
  String get planQueueThen => 'then';

  @override
  String get planGuidingFlats => 'Guiding, flats';

  @override
  String get planOptions => 'Plan options';

  @override
  String get planSeconds => 'Seconds';

  @override
  String get planOtherLengths => 'Other lengths';

  @override
  String get planFramesEach => 'Frames each';

  @override
  String get planFilters => 'Filters';

  @override
  String get planStartWhen => 'Start';

  @override
  String get planStartNowShort => 'Now';

  @override
  String get planStartDarkShort => 'Dark';

  @override
  String get planStartTimeShort => 'Time';

  @override
  String get planFlatsTargetShort => 'Target';

  @override
  String get planFlatsEndShort => 'End';

  @override
  String get planFramingRow => 'Framing';

  @override
  String get planFramingCentered => 'Centered';

  @override
  String planFootNow(String duration) {
    return '$duration · starts now';
  }

  @override
  String planFootFit(int fits, int total) {
    return '$fits of $total frames fit tonight';
  }

  @override
  String planFootFitShort(int fits, int total) {
    return 'Fits $fits of $total';
  }

  @override
  String planFootDark(String duration) {
    return '$duration · starts at dark';
  }

  @override
  String planFootAt(String duration, String time) {
    return '$duration · starts $time';
  }

  @override
  String planCountOf(int done, int total) {
    return '$done of $total';
  }

  @override
  String planFramesDone(int done, int total) {
    return '$done of $total done';
  }

  @override
  String planToGo(String duration) {
    return '$duration to go';
  }

  @override
  String planEndsAt(String time) {
    return 'ends $time';
  }

  @override
  String planNextTarget(String name) {
    return 'Next: $name';
  }

  @override
  String get planOpenMonitor => 'Open Monitor';

  @override
  String planRunningGuiding(String state, String rms) {
    return '$state · guiding $rms';
  }

  @override
  String get bestAboveShort => 'Above';

  @override
  String monitorFrameCount(int frame, int frames) {
    return 'Frame $frame of $frames';
  }

  @override
  String get monitorThisTarget => 'This target';

  @override
  String monitorDoneToGo(String done, String left) {
    return '$done done, $left to go';
  }

  @override
  String get monitorFactGuiding => 'guiding';

  @override
  String get monitorFactStarSize => 'star size';

  @override
  String get monitorFactStars => 'stars';

  @override
  String get monitorFactAltitude => 'altitude';

  @override
  String get monitorFactCamera => 'camera';

  @override
  String get monitorFactFlip => 'to the flip';

  @override
  String get monitorTraceKey => 'RA solid · Dec dashed';

  @override
  String get monitorMarkNow => 'now';

  @override
  String get monitorMarkFlip => 'flip';

  @override
  String get monitorMarkPark => 'park';

  @override
  String get monitorMarkDark => 'dark from';

  @override
  String get monitorMarkDawn => 'dark until';

  @override
  String libraryAll(int count) {
    return 'All $count';
  }

  @override
  String get libraryFewer => 'Fewer';

  @override
  String statsHeatHead(int weeks) {
    return 'Last $weeks weeks, brighter is more hours';
  }

  @override
  String get statsLightFrames => 'Light frames';

  @override
  String get statsSessions => 'Sessions';

  @override
  String get statsAllFrames => 'Frames in all';

  @override
  String get statsLastImaged => 'Last imaged';

  @override
  String get statsBestFrames => 'Best frames';

  @override
  String get statsScore => 'score';

  @override
  String get statsUnnamedTarget => 'No name';

  @override
  String get statsAchievements => 'Achievements';

  @override
  String statsEarnedCount(int count) {
    return '$count earned';
  }

  @override
  String get statsGuidingError => 'error';

  @override
  String get statsGuidedFrames => 'frames';

  @override
  String get statsStoodOut => 'stood out';

  @override
  String statsHeatMost(String hours) {
    return 'most $hours';
  }

  @override
  String get settingsSiteTime => 'Site and time';

  @override
  String get settingsStorageHealth => 'Storage and health';

  @override
  String get settingsOpticsShort => 'Optics';

  @override
  String shellGearConnected(int count) {
    return '$count connected';
  }

  @override
  String get shutdownMountLeaveShort => 'Leave it';

  @override
  String skyGoToTurnsShort(int degrees) {
    return 'It turns about $degrees° and tracks it. Nothing is taken.';
  }

  @override
  String get skyGoToTracksShort =>
      'It goes there and tracks it. Nothing is taken.';

  @override
  String get skyGoToLeftFact => 'to go';

  @override
  String get skyGoToDoneFact => 'done';

  @override
  String skyThereTitle(String name) {
    return 'On $name';
  }

  @override
  String get skyThereTracking => 'There, and tracking';

  @override
  String get skyThereNotTracking => 'There, not tracking';

  @override
  String skyThereOff(String distance) {
    return 'Mount says $distance′ off';
  }

  @override
  String get skyHeightNow => 'now';

  @override
  String get guideStatsTitle => 'Guide Stats';

  @override
  String get guideStatsRunning => 'running';

  @override
  String get guideStatsLogs => 'Guide logs';

  @override
  String get guideStatsLog => 'Guide log';

  @override
  String get guideStatsSession => 'Session';

  @override
  String guideStatsFrames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count frames',
      one: '1 frame',
    );
    return '$_temp0';
  }

  @override
  String get guideStatsRmsTotal => 'RMS total';

  @override
  String guideStatsRaDrift(String drift) {
    return 'RA $drift';
  }

  @override
  String get guideStatsDecDrift => 'Dec drift';

  @override
  String get guideStatsRaOscillation => 'RA oscillation';

  @override
  String get guideStatsOscHigh => 'high';

  @override
  String get guideStatsOscLow => 'low';

  @override
  String get guideStatsOscUsual => 'in range';

  @override
  String get guideStatsWeakerRa => 'RA is the weaker axis.';

  @override
  String get guideStatsWeakerDec => 'Dec is the weaker axis.';

  @override
  String get guideStatsEven => 'RA and Dec are about even.';

  @override
  String get guideStatsSteadyDec =>
      'Dec drifts steadily, which usually points at polar alignment.';

  @override
  String get guideStatsSteadyRa => 'RA drifts steadily.';

  @override
  String get guideStatsNoDrift => 'No steady drift.';

  @override
  String get guideStatsOscHighWhy =>
      'RA swings from side to side: its corrections may be too strong.';

  @override
  String get guideStatsOscLowWhy =>
      'RA is slow to come back: its corrections may be too weak.';

  @override
  String get guideStatsTimeline => 'Timeline';

  @override
  String get guideStatsTimelineLabel =>
      'The RA and Dec errors over the session';

  @override
  String get guideStatsWhole => 'Whole session';

  @override
  String guideStatsSpan(String from, String to) {
    return '$from to $to';
  }

  @override
  String get guideStatsDragHint =>
      'Drag across the graph for the numbers of a part of the session.';

  @override
  String get guideStatsFrom => 'From';

  @override
  String get guideStatsTo => 'To';

  @override
  String get guideStatsDither => 'Dither';

  @override
  String get guideStatsIncludeSettling => 'Include settling';

  @override
  String get guideStatsIncludeSettlingWhat =>
      'Frames while the mount settles after a dither';

  @override
  String get guideStatsScatter => 'RA against Dec';

  @override
  String get guideStatsScatterLabel =>
      'A dot for each guide frame: its RA error across and its Dec error up';

  @override
  String get guideStatsRings => 'Rings at 1″ and 2″';

  @override
  String get guideStatsRingPx => 'Ring at 0.5 px';

  @override
  String get guideStatsNumbers => 'Numbers';

  @override
  String get guideStatsPeak => 'Peak';

  @override
  String get guideStatsDriftPerMin => 'Drift per minute';

  @override
  String get guideStatsOscIndex => 'Oscillation index';

  @override
  String get guideStatsTotal => 'Total';

  @override
  String guideStatsUsed(String used, String total) {
    return '$used of $total frames used';
  }

  @override
  String get guideStatsHow =>
      'RMS is the spread around the average error, as PHD2 has it. The guiding strip counts from zero, so the two can differ a little. Drift is a straight line fitted to each axis. The oscillation index is the share of RA errors that change sides from one frame to the next: 0.5 is random. Dithers and frames with a lost star never count. The times are your rig\'s.';

  @override
  String get guideStatsNoScale =>
      'This log has no pixel scale, so the numbers are in pixels.';

  @override
  String get guideStatsNone =>
      'No guide logs on your rig yet. The guider writes one as it guides.';

  @override
  String get guideStatsNoSessions =>
      'No guiding session in your guide logs yet.';

  @override
  String get guideStatsNoSession => 'The guider did not guide in this log.';

  @override
  String get guideStatsNoFrames =>
      'No guide frames count in this part of the session.';

  @override
  String get guideStatsActionRead => 'read the guide logs';

  @override
  String get guideLogsUnreadable =>
      'Ara on your rig is not allowed to read the guider\'s logs.';

  @override
  String boxFound(String name) {
    return 'New SBC found. $name';
  }

  @override
  String get boxSetUp => 'Set up';

  @override
  String boxSettingUp(String name) {
    return 'Setting up $name…';
  }

  @override
  String get boxShow => 'Show';

  @override
  String get boxSetUpNew => 'Set up a new SBC';

  @override
  String get boxLooking => 'Looking for a new SBC on this network…';

  @override
  String get boxLookingCable =>
      'Connect the SBC to your router with a network cable, and switch it on. It shows up here about a minute later.';

  @override
  String get boxLookingWifi =>
      'No cable? Connect this device to the SBC’s own Wi-Fi. Its name starts with OpenAstro.';

  @override
  String boxAsking(String name) {
    return 'Asking $name…';
  }

  @override
  String get boxInstalls => 'Ara installs on this SBC:';

  @override
  String get boxServerPart => 'Ara Server with Ara Solver';

  @override
  String get boxServerHint =>
      'Runs your night on the SBC, and finds where the telescope points.';

  @override
  String get boxGuiderPart => 'Ara Guider';

  @override
  String get boxGuiderHint => 'Keeps the mount on its star.';

  @override
  String get boxBridgeFirst =>
      'AlpacaBridge on this SBC is updated first. It restarts, so equipment connected to it is disconnected. Don’t start this during an exposure or a slew.';

  @override
  String get boxCable =>
      'The SBC needs the internet for this. Connect it to your router with a network cable.';

  @override
  String get boxUseWifi => 'Use Wi-Fi instead';

  @override
  String get boxStart => 'Start';

  @override
  String get boxPartOne => 'Step 1 of 2: updating AlpacaBridge';

  @override
  String boxPartTwo(String parts) {
    String _temp0 = intl.Intl.selectLogic(parts, {
      'server': 'Step 2 of 2: installing Ara Server with Ara Solver',
      'guider': 'Step 2 of 2: installing Ara Guider',
      'none': 'Step 2 of 2: waiting for Ara to answer',
      'other':
          'Step 2 of 2: installing Ara Server with Ara Solver, and Ara Guider',
    });
    return '$_temp0';
  }

  @override
  String boxInstalling(String parts) {
    String _temp0 = intl.Intl.selectLogic(parts, {
      'server': 'Installing Ara Server with Ara Solver',
      'guider': 'Installing Ara Guider',
      'none': 'Ara is installed. Waiting for it to answer',
      'other': 'Installing Ara Server with Ara Solver, and Ara Guider',
    });
    return '$_temp0';
  }

  @override
  String get boxStepBridge => 'Update AlpacaBridge';

  @override
  String get boxStepCheck => 'Check the SBC';

  @override
  String get boxStepDownload => 'Download';

  @override
  String get boxStepPrepare => 'Get ready';

  @override
  String get boxStepInstall => 'Install';

  @override
  String get boxStepStart => 'Start Ara';

  @override
  String get boxStepVerify => 'Test that Ara answers';

  @override
  String get boxStepDone => 'done';

  @override
  String get boxStepNow => 'running';

  @override
  String get boxLeaveOn =>
      'Leave the SBC switched on. You can leave this page and come back.';

  @override
  String get boxSilent =>
      'The SBC does not answer right now. It may be starting again.';

  @override
  String get boxDoneConnecting => 'Done. Connecting…';

  @override
  String boxDone(String name) {
    return 'Done. $name is ready.';
  }

  @override
  String get boxNotInstalled => 'Ara is not installed yet';

  @override
  String get boxNotFinished => 'The set-up did not finish';

  @override
  String get boxTryAgain => 'Try again';

  @override
  String boxPageFailed(String address) {
    return 'Could not open the browser. Open $address yourself.';
  }

  @override
  String get boxProblemBusy =>
      'The SBC is working with your equipment. Wait until it has finished, then try again.';

  @override
  String get boxProblemTracking =>
      'The mount is tracking. Stop its tracking or park it, then try again.';

  @override
  String get boxProblemOtherUpdate =>
      'The SBC is installing another update. Wait a few minutes, then try again.';

  @override
  String get boxProblemNotOnServer =>
      'The download server does not have Ara for this SBC yet. Try again later.';

  @override
  String get boxProblemNoInternet =>
      'The SBC has no internet. Connect it to your router with a network cable, then try again.';

  @override
  String get boxProblemUnreachable =>
      'The SBC can’t reach the download server. Check its internet connection, then try again.';

  @override
  String get boxProblemClock =>
      'The SBC’s clock is wrong, and Ara could not set it. Connect the SBC to the internet, wait a minute, then try again.';

  @override
  String get boxProblemSpace =>
      'The SBC has too little free space. Free some space or use a larger card, then try again.';

  @override
  String get boxProblemApt => 'The SBC could not install the packages.';

  @override
  String get boxProblemStart =>
      'Ara is installed, but it did not start. Restart the SBC, then try again.';

  @override
  String get boxProblemInterrupted =>
      'The installation was interrupted, perhaps by a power cut. Try again.';

  @override
  String get boxProblemInternal =>
      'Something went wrong on the SBC. Restart it, then try again.';

  @override
  String get boxProblemNoAnswer =>
      'The SBC does not answer. Check its power and its network, then try again.';

  @override
  String get boxProblemBridgeOld =>
      'AlpacaBridge on this SBC can’t install Ara yet, and there is no newer one to download. Try again later.';

  @override
  String get boxProblemBridgeUpdate =>
      'AlpacaBridge could not be updated. Restart the SBC, then try again.';

  @override
  String get boxProblemBridgeRefused =>
      'AlpacaBridge can’t be updated right now. The SBC is working with your equipment, or with another update. Wait until it has finished, stop the mount’s tracking, then try again.';

  @override
  String get boxProblemCannot =>
      'This SBC can’t install Ara from the app. Set it up with an OpenAstro image.';

  @override
  String get boxProblemSilent =>
      'Ara is installed, but it does not answer yet. Restart the SBC, then try again.';

  @override
  String boxProblemUnknown(String words) {
    return 'The SBC says: $words';
  }

  @override
  String get remoteTitle => 'Remote access';

  @override
  String get remoteNoRig => 'Connect to your rig to set up remote access.';

  @override
  String get remoteAsking => 'Asking the SBC…';

  @override
  String get remoteTooOld => 'AlpacaBridge is too old';

  @override
  String get remoteTooOldHint =>
      'Remote access needs a newer AlpacaBridge on the SBC. Update it, then come back here.';

  @override
  String get remoteUnavailable => 'Not possible on this SBC';

  @override
  String get remoteUnavailableHint =>
      'AlpacaBridge was not installed as a package here, so it can’t set up Tailscale.';

  @override
  String get remoteProblemStart =>
      'Tailscale did not start. Restart the SBC, then try again.';

  @override
  String get remoteProblemServer =>
      'The SBC can’t reach Tailscale. Check its internet connection, then try again.';

  @override
  String get remoteProblemClock =>
      'The SBC’s clock is wrong. Connect the SBC to the internet, wait a minute, then try again.';

  @override
  String get remoteProblemOther =>
      'The SBC is busy with another change or an update. Wait a few minutes, then try again.';

  @override
  String get remoteProblemInterrupted =>
      'The change was interrupted, perhaps by a power cut. Try again.';

  @override
  String get remoteProblemApt =>
      'The SBC could not install Tailscale. Try again.';

  @override
  String get remoteNotAnswering => 'Tailscale does not answer';

  @override
  String get remoteNotAnsweringHint =>
      'The SBC can’t tell whether it is connected, or to whose account. Turn it on, turn it off or unlink it: each starts Tailscale again first.';

  @override
  String get remoteSignInHidden =>
      'A sign-in was started on the SBC itself, so its page is not shown here. Turn it on to get a new sign-in page.';

  @override
  String get remoteConnectingHint =>
      'The rig is linked. It connects by itself as soon as the SBC has internet.';

  @override
  String get remoteNotSupported => 'This SBC can’t run Tailscale.';

  @override
  String get remoteOff => 'Remote access is off';

  @override
  String get remoteOffHint =>
      'Turn it on to reach your rig from another network through Tailscale, a private network between your own devices. You need a Tailscale account.';

  @override
  String get remoteInstalling => 'Installing Tailscale…';

  @override
  String get remoteInstallingHint =>
      'This can take a few minutes. Leave the SBC on.';

  @override
  String get remoteConnecting => 'Connecting to Tailscale…';

  @override
  String get remoteSignIn => 'Sign in to Tailscale';

  @override
  String get remoteSignInHint =>
      'Open the sign-in page and choose the account that this rig should belong to. This page then goes on by itself.';

  @override
  String get remoteOpenSignIn => 'Open the sign-in page';

  @override
  String get remoteScan => 'Or scan this with another device:';

  @override
  String get remoteQrLabel => 'QR code of the sign-in page';

  @override
  String get remoteNoBrowser =>
      'The browser did not open. Scan the code with another device.';

  @override
  String get remoteApproval => 'Waiting for approval';

  @override
  String get remoteApprovalHint =>
      'The owner of this Tailscale network has to approve the rig on Tailscale’s admin page.';

  @override
  String get remoteOn => 'Remote access is on';

  @override
  String get remoteOnHint =>
      'On another network, open Ara and enter the Tailscale name of the rig.';

  @override
  String get remoteExpired => 'The sign-in has expired';

  @override
  String get remoteExpiredHint => 'Turn it on again to get a new sign-in page.';

  @override
  String get remoteUnknown => 'This app is too old';

  @override
  String get remoteUnknownHint =>
      'AlpacaBridge reports something that this version of the app does not know. Update the app.';

  @override
  String get remoteTurnOn => 'Turn on';

  @override
  String get remoteTurnOff => 'Turn off';

  @override
  String get remoteTurnOffAsk => 'Turn off remote access?';

  @override
  String get remoteCutsOff =>
      'This app is connected through Tailscale, so it will lose the rig. You can turn remote access on again only from the rig’s own network.';

  @override
  String get remoteCutOff =>
      'The SBC does not answer through Tailscale any more. Connect from the rig’s own network.';

  @override
  String get remoteUnlink => 'Unlink';

  @override
  String get remoteUnlinkAsk => 'Unlink this rig from Tailscale?';

  @override
  String get remoteUnlinkHint =>
      'The rig leaves this Tailscale account. To use remote access again, somebody has to sign in again.';

  @override
  String get remoteAccount => 'Linked to this Tailscale account';

  @override
  String get remoteAccountUnknown => 'Not known. Turn it on to see it.';

  @override
  String get remoteName => 'Tailscale name';

  @override
  String get remoteAddress => 'Tailscale address';

  @override
  String get remoteExpiry => 'Sign-in valid until';

  @override
  String get remoteExpiryNever => 'It does not expire';

  @override
  String get remoteExpiryHint =>
      'After this date the rig can’t be reached until somebody signs in again on its own network. You can switch this off for the rig on Tailscale’s admin page (“Disable key expiry”).';

  @override
  String remoteCopy(String text) {
    return 'Copy $text';
  }

  @override
  String get remoteCopied => 'Copied';

  @override
  String get remoteForget => 'Forget this name on this device';

  @override
  String get remoteOtherDevice =>
      'The phone or computer that you use away from home needs the Tailscale app too, signed in to an account that can reach this rig.';

  @override
  String get remoteWho =>
      'Anyone on the rig’s Wi-Fi or in its Tailscale account can control the rig, so keep both private.';

  @override
  String get softwareTitle => 'Software & updates';

  @override
  String get softwareNotInstalled => 'not installed';

  @override
  String softwareNew(String version) {
    return 'New: $version';
  }

  @override
  String softwareAhead(String part) {
    return '$part is newer than the released version. It stays as it is.';
  }

  @override
  String softwareNotOnServer(String part) {
    return 'The download server does not have $part for this SBC.';
  }

  @override
  String get softwareUpToDate => 'Everything is up to date';

  @override
  String get softwareReady => 'An update is ready';

  @override
  String get softwareMissing => 'A part of Ara is missing';

  @override
  String get softwareReadyHint =>
      'Your settings are saved first. The rig can’t be used until the update is done. If it does not work, the old versions come back by themselves where possible.';

  @override
  String get softwareUpdateNow => 'Update now';

  @override
  String get softwareCheckAgain => 'Check again';

  @override
  String get softwareChecking => 'Looking for updates…';

  @override
  String get softwareNoInternet =>
      'The SBC has no internet for updates. Ara works without it.';

  @override
  String get softwareClockWrong =>
      'The SBC’s clock is wrong, so it can’t look for updates. Connect it to the internet, wait a minute, then check again.';

  @override
  String get softwareChecksOff =>
      'This SBC does not look for updates. That is switched off in AlpacaBridge.';

  @override
  String get softwareNoAnswer =>
      'The app can’t look for updates, because AlpacaBridge does not answer on this SBC.';

  @override
  String get softwareNoRig =>
      'Connect to your rig to see what is installed on it.';

  @override
  String get softwareTooOld =>
      'AlpacaBridge on this SBC is too old to update Ara, and there is no newer one to download.';

  @override
  String get softwareBridgeDone => 'AlpacaBridge is updated';

  @override
  String get softwareBridgeOnly =>
      'It can’t update Ara from the app yet. Check again later.';

  @override
  String get softwareCannot =>
      'This SBC can’t be updated from the app, because AlpacaBridge was not installed as a package.';

  @override
  String get softwareAsking => 'Asking whether the rig is free…';

  @override
  String get softwareUpdating => 'The SBC is being updated';

  @override
  String get softwareUpdatingShort => 'Updating';

  @override
  String get softwarePartTwo => 'Step 2 of 2: updating the rest';

  @override
  String get softwareStepSave => 'Save your settings';

  @override
  String get softwarePuttingBack =>
      'The update did not work. The old versions are coming back.';

  @override
  String get softwareLost =>
      'The SBC has not answered for a long time. Check its power and its network.';

  @override
  String get softwareDone => 'The update is done';

  @override
  String get softwareRefused => 'The update did not start';

  @override
  String get softwareFailed => 'The update did not work';

  @override
  String get softwareBack => 'The old versions and your settings are back.';

  @override
  String get softwareNotBack =>
      'Not every old version came back, so the rig may not work. Update again to repair it.';

  @override
  String get softwareStartFailed => 'A new version did not start.';

  @override
  String get softwarePartSilent => 'A part does not answer';

  @override
  String softwarePartSilentHint(String part) {
    return '$part does not answer. Restart the SBC, then try again.';
  }

  @override
  String get softwareInterrupted =>
      'The update was interrupted, perhaps by a power cut.';

  @override
  String newerVersionOut(String version) {
    return 'A newer version of the app is out: $version';
  }

  @override
  String get newerVersionPage => 'Download page';

  @override
  String get newerVersionSwitch => 'Tell me about newer versions of the app';

  @override
  String get boxProblemRigUnclear =>
      'Ara Server does not say clearly whether the rig is free. Switching the SBC off and on may help.';

  @override
  String get boxProblemNotStarted =>
      'The SBC did not hear the start. Try again.';

  @override
  String versionAppOlder(String app, String server) {
    return 'This app ($app) is older than Ara on the SBC ($server). Update the app.';
  }

  @override
  String versionServerOlder(String server, String app) {
    return 'Ara on the SBC ($server) is older than this app ($app). Update the SBC in Settings, under Software & updates.';
  }

  @override
  String versionTestBuild(String server, String app) {
    return 'Ara on the SBC ($server) and this app ($app) have different versions, and one of them is a test build.';
  }

  @override
  String get helpGroup => 'Help';

  @override
  String helpForDevice(String device) {
    return 'For your $device';
  }

  @override
  String get helpRelatedSettings => 'Related settings:';

  @override
  String cameraTurnAsk(String degrees, String target) {
    return 'Turn the camera $degrees° for $target';
  }

  @override
  String cameraTurnAskNoName(String degrees) {
    return 'Turn the camera $degrees°';
  }

  @override
  String cameraTurnDetail(String plan, String now) {
    return 'The plan has $plan°, the camera is at $now°. Turn it, then press Resume.';
  }

  @override
  String get cameraTurnDetailRotator =>
      'The rotator is not connected. Connect it or turn the camera by hand, then press Resume.';

  @override
  String get cameraTurnKeep => 'Use this angle';

  @override
  String get cameraTurnKeepHint =>
      'Use this angle takes this target as the camera is now, and does not ask again for it.';

  @override
  String get cameraTurnWaits => 'Waiting for the camera to be turned';

  @override
  String get cameraTurnFromPlan => 'Angle in the plan';

  @override
  String get cameraTurnIntro =>
      'The telescope is on the target. Loosen the camera, then press Start loop: each frame shows how far to turn. The mount does not move.';

  @override
  String planTurnTo(String angle) {
    return 'turn camera to $angle°';
  }

  @override
  String planFramingByHand(String framing) {
    return '$framing · turn by hand';
  }

  @override
  String runStartTurns(String targets) {
    return 'No rotator is connected. Ara pauses at these targets if the camera is at another angle: $targets.';
  }

  @override
  String get refusalCameraTurnNotAsked =>
      'The plan no longer waits for the camera to be turned.';

  @override
  String get targetPreviewHoldToAim => 'hold, then drag to aim';

  @override
  String get stopFailedMount => 'The stop failed. The mount may still move.';

  @override
  String get stopFailedPlan =>
      'The stop failed. The plan may still run and move the mount.';

  @override
  String get stopFailedCalibration =>
      'The stop failed. The calibration frames may still go on.';

  @override
  String get stopFailedPolarAlign =>
      'The stop failed. Polar alignment may still move the mount.';

  @override
  String get stopFailedPolarAligner =>
      'The stop failed. The Polar Aligner may still move.';

  @override
  String get stopFailedGuiding =>
      'The stop failed. Guiding may still move the mount.';

  @override
  String get stopFailedGuidingStep =>
      'The stop failed. The Guiding step may still move the mount.';

  @override
  String get stopFailedRotator =>
      'The stop failed. The rotator may still turn.';

  @override
  String get stopFailedFocuser =>
      'The stop failed. The focuser may still move.';

  @override
  String get stopFailedAutofocus =>
      'The stop failed. Autofocus may still move the focuser.';

  @override
  String get stopFailedFlatCover =>
      'The stop failed. The cover may still move.';

  @override
  String get stopFailedGuidingAssistant =>
      'The stop failed. The Guiding Assistant may still move the mount.';

  @override
  String get mountMovingPill => 'The mount is moving';

  @override
  String get mountMovingStop => 'Stop mount';

  @override
  String get stopNotSent => 'It was not sent: Ara is not connected to a rig.';
}

/// The translations for Portuguese, as used in Brazil (`pt_BR`).
class AppLocalizationsPtBr extends AppLocalizationsPt {
  AppLocalizationsPtBr() : super('pt_BR');

  @override
  String pillsMore(int count) {
    return '+$count mais';
  }

  @override
  String get pillsShowFewer => 'Mostrar menos';

  @override
  String pillsMoreShort(int count) {
    return '+$count';
  }

  @override
  String pillsMoreSemantics(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Mais $count mensagens',
      one: 'Mais 1 mensagem',
    );
    return '$_temp0';
  }

  @override
  String get pillsDismiss => 'Dispensar';

  @override
  String get safetyAlertSemantics => 'Alerta de segurança';

  @override
  String get safetyAlertTitle => 'ALERTA DE SEGURANÇA';

  @override
  String get safetyUnsafe => 'Condições INSEGURAS.';

  @override
  String get safetyRinging => 'Alarme tocando';

  @override
  String get safetySilenceBefore => 'Silencie antes que toque';

  @override
  String get safetySilence => 'Silenciar alarme';

  @override
  String get deviceCamera => 'Câmera (principal)';

  @override
  String get deviceMount => 'Montagem';

  @override
  String get deviceFocuser => 'Focalizador';

  @override
  String get deviceGuider => 'Guia';

  @override
  String get deviceConnecting => 'Conectando…';

  @override
  String get deviceReading => 'Lendo…';

  @override
  String get deviceNotConnected => 'Não conectado';

  @override
  String get deviceCurrentTemperature => 'Temperatura do sensor';

  @override
  String get deviceCooler => 'Refrigeração';

  @override
  String get deviceNoCooler => 'Sem refrigeração';

  @override
  String get deviceTarget => 'Temperatura alvo';

  @override
  String get deviceCouldntSaveTarget => 'Não foi possível salvar o alvo';

  @override
  String get deviceDewHeater => 'Aquecedor anti-orvalho';

  @override
  String get deviceCouldntChangeCooler =>
      'Não foi possível alterar a refrigeração';

  @override
  String get deviceSdk => 'SDK';

  @override
  String get deviceDriver => 'Driver';

  @override
  String get deviceFirmware => 'Firmware';

  @override
  String get deviceSerialNumber => 'Número de série';

  @override
  String get deviceLess => 'Menos';

  @override
  String get deviceMore => 'Mais';

  @override
  String get deviceOn => 'Ligado';

  @override
  String get deviceOff => 'Desligado';

  @override
  String get deviceVersions => 'Versões';

  @override
  String get deviceTracking => 'Rastreamento';

  @override
  String get devicePark => 'Estacionar';

  @override
  String get deviceParking => 'Estacionando…';

  @override
  String get deviceUnparking => 'Desestacionando…';

  @override
  String get deviceParkUnfinished => 'A montagem não terminou de estacionar';

  @override
  String get deviceUnparkUnfinished =>
      'A montagem não terminou de desestacionar';

  @override
  String get deviceParked => 'Estacionada';

  @override
  String get deviceUnparked => 'Livre';

  @override
  String get devicePlanRunningParkAnyway =>
      'Há um plano em andamento. Estacionar a montagem mesmo assim?';

  @override
  String get deviceCancel => 'Cancelar';

  @override
  String get deviceParkAnyway => 'Estacionar mesmo assim';

  @override
  String get deviceMeridianFlip => 'Virada de meridiano';

  @override
  String get deviceStopBeforeMeridian => 'Parar antes do meridiano';

  @override
  String get deviceStopBeforeMeridianHint =>
      'O Ara para o acompanhamento este tempo antes do meridiano, para virar antes que a montagem pare sozinha.';

  @override
  String get deviceCouldntSaveStopBeforeMeridian =>
      'Não foi possível salvar Parar antes do meridiano';

  @override
  String deviceMinutesShort(int minutes) {
    return '$minutes min';
  }

  @override
  String get deviceClearanceLimit => 'Limite de folga';

  @override
  String deviceClearanceLimitAt(String limit) {
    return 'Para em $limit°';
  }

  @override
  String get deviceClearanceLimitHint =>
      'Defina em Todos os ajustes › When to stop.';

  @override
  String get deviceAuto => 'Auto';

  @override
  String get deviceCouldntSaveMeridianFlip =>
      'Não foi possível salvar a virada de meridiano';

  @override
  String get deviceCouldntMoveMount => 'Não foi possível mover a montagem';

  @override
  String get deviceGain => 'Ganho';

  @override
  String get deviceBusy => 'Ainda ocupado';

  @override
  String get deviceBusyDetail =>
      'O último comando ainda não terminou. Tente de novo em instantes.';

  @override
  String get deviceCouldntMoveFocuser => 'Não foi possível mover o focalizador';

  @override
  String get deviceFilter => 'Filtro';

  @override
  String deviceSlot(int position) {
    return 'Posição $position';
  }

  @override
  String deviceSlotFilter(int position, String filter) {
    return '$position · $filter';
  }

  @override
  String get deviceNoFilters => 'Esta roda não informa filtros.';

  @override
  String get wheelPanelHomeOnConnect =>
      'Ir para a posição 0 na primeira conexão';

  @override
  String get wheelPanelUseOffsets =>
      'Mover o focalizador pelo offset de cada filtro';

  @override
  String get wheelPanelManualFilters => 'Filtros (roda de filtros manual)';

  @override
  String get wheelPanelSlotLabels => 'Nomes das posições (para sequências)';

  @override
  String get wheelPanelEmptyUnused => 'Vazio = não usada';

  @override
  String get wheelPanelChanging => 'Trocando…';

  @override
  String wheelPanelCurrentSlot(String filter, int position) {
    return '$filter (posição $position)';
  }

  @override
  String get wheelPanelCurrentFilter => 'Filtro atual';

  @override
  String get wheelPanelNoSlots => 'Esta roda de filtros não informa posições.';

  @override
  String wheelPanelFocusOffset(int steps) {
    return 'offset de foco $steps';
  }

  @override
  String get deviceCouldntChangeFilter => 'Não foi possível trocar o filtro';

  @override
  String deviceSwitchPorts(String device, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count portas',
      one: '1 porta',
    );
    return '$device · $_temp0';
  }

  @override
  String get deviceSensors => 'Sensores';

  @override
  String get deviceNothingToSwitch => 'Nada para ligar ou desligar';

  @override
  String get deviceModeManual => 'Manual';

  @override
  String get deviceModeSwitch => 'Liga/desliga';

  @override
  String get deviceSetAutomatically => 'Ajustado automaticamente';

  @override
  String deviceSwitchPortOnDevice(String port, String device) {
    return '$port ($device)';
  }

  @override
  String deviceCouldntSetPort(String port) {
    return 'Não foi possível ajustar $port';
  }

  @override
  String deviceSettingPort(String port) {
    return 'Ajustando $port…';
  }

  @override
  String get devicePlanRunningChangeFilter =>
      'Há um plano em andamento. Trocar o filtro mesmo assim?';

  @override
  String get deviceChangeAnyway => 'Trocar mesmo assim';

  @override
  String deviceSwapIn(String filter) {
    return 'Coloque o filtro $filter e confirme.';
  }

  @override
  String deviceFilterIsIn(String filter) {
    return '$filter está colocado';
  }

  @override
  String get deviceCancelSwap => 'Cancelar troca';

  @override
  String get deviceCover => 'Tampa';

  @override
  String get deviceOpen => 'Aberta';

  @override
  String get deviceClosed => 'Fechada';

  @override
  String get deviceLight => 'Luz';

  @override
  String get deviceBrightness => 'Brilho';

  @override
  String get deviceWarmingUp => 'Aquecendo…';

  @override
  String get deviceCoverMoving => 'Tampa em movimento…';

  @override
  String get flatPanelCapture => 'Captura de flats';

  @override
  String get flatPanelBrightnessTarget => 'Alvo do brilho automático';

  @override
  String flatPanelOfCameraRange(String percent) {
    return '$percent% da faixa da câmera';
  }

  @override
  String get flatPanelTolerance => 'Tolerância do alvo (%)';

  @override
  String get flatPanelFramesPerFilter => 'Quadros por filtro';

  @override
  String get flatPanelCoverOpen => 'Tampa aberta';

  @override
  String get flatPanelCoverClosed => 'Tampa fechada';

  @override
  String get flatPanelCoverStopped => 'A tampa parou no meio do caminho';

  @override
  String get flatPanelOpen => 'Abrir';

  @override
  String get flatPanelLightOnAfterCover =>
      'Aguardando a tampa para depois ligar a luz…';

  @override
  String get flatPanelLightOffAfterCover =>
      'Aguardando a tampa para depois desligar a luz…';

  @override
  String get flatPanelLightWarming => 'Luz aquecendo…';

  @override
  String get flatPanelTurningOn => 'Ligando a luz…';

  @override
  String get flatPanelTurningOff => 'Desligando a luz…';

  @override
  String flatPanelLightOn(int level) {
    return 'Luz ligada · brilho $level';
  }

  @override
  String get flatPanelLightOff => 'Luz desligada';

  @override
  String get flatPanelReadingRange => 'Lendo a faixa de brilho do painel…';

  @override
  String get deviceLightWarmingUp => 'Luz aquecendo…';

  @override
  String get devicePlanRunningChangeFlatPanel =>
      'Há um plano em andamento. Alterar o painel de flat mesmo assim?';

  @override
  String get deviceCouldntChangeFlatPanel =>
      'Não foi possível alterar o painel de flat';

  @override
  String get shellSafetyMonitor => 'Monitor de segurança';

  @override
  String get deviceShutter => 'Janela';

  @override
  String get deviceShutterMoving => 'Janela em movimento…';

  @override
  String get deviceAzimuth => 'Azimute';

  @override
  String get deviceAtHome => 'Na posição inicial';

  @override
  String get deviceHome => 'Início';

  @override
  String get deviceStop => 'Parar';

  @override
  String get deviceStopDome => 'Parar a cúpula';

  @override
  String get devicePlanRunningChangeDome =>
      'Há um plano em andamento. Alterar a cúpula mesmo assim?';

  @override
  String get deviceCouldntMoveDome => 'Não foi possível mover a cúpula';

  @override
  String get deviceCouldntStopDome => 'Não foi possível parar a cúpula';

  @override
  String get deviceFollowsMount => 'Segue a montagem';

  @override
  String get deviceFollowingMount => 'Seguindo a montagem…';

  @override
  String get deviceStoppedFollowingMount =>
      'A cúpula deixou de seguir a montagem';

  @override
  String get deviceCouldntFollowMount =>
      'Não foi possível alterar se a cúpula segue a montagem';

  @override
  String get domePanelFollowingHeader => 'Seguindo a montagem';

  @override
  String get domePanelReadingSettings => 'Lendo…';

  @override
  String get domePanelCouldntSave =>
      'Não foi possível salvar os ajustes da cúpula';

  @override
  String get domePanelFollowNote =>
      'Com isto ligado, o Ara gira a cúpula para manter a janela na frente do telescópio: depois de um movimento da montagem, depois de uma virada de meridiano e, durante o rastreamento, sempre que a janela ficar para trás mais do que a tolerância. Girar a cúpula manualmente, estacioná-la, mandá-la para o Início, pará-la ou desconectá-la desliga isto, assim como uma parada de emergência, uma reação a clima inseguro e uma geometria que coloque o telescópio fora da cúpula. A cúpula precisa conseguir girar até um azimute.';

  @override
  String get domePanelFollowMount => 'Seguir a montagem';

  @override
  String get domePanelFollowNeedsAzimuth =>
      'Conecte primeiro uma cúpula que consiga girar até um azimute';

  @override
  String get domePanelGeometryHeader => 'Geometria';

  @override
  String get domePanelMountType => 'Tipo de montagem';

  @override
  String get domePanelMountGermanEquatorial => 'Equatorial alemã';

  @override
  String get domePanelMountForkOnWedge => 'Garfo ou alt-az (numa cunha)';

  @override
  String get domePanelDomeRadius => 'Raio da cúpula (mm)';

  @override
  String get domePanelScopeNorth =>
      'Telescópio ao norte do centro da cúpula (mm)';

  @override
  String get domePanelScopeEast =>
      'Telescópio a leste do centro da cúpula (mm)';

  @override
  String get domePanelScopeAbove => 'Telescópio acima do centro da cúpula (mm)';

  @override
  String get domePanelMountAxisLength => 'Comprimento do eixo da montagem (mm)';

  @override
  String get domePanelMountLateralOffset =>
      'Deslocamento lateral da montagem (mm)';

  @override
  String get domePanelDecAxisOffset =>
      'Deslocamento horizontal do eixo de declinação (mm)';

  @override
  String get domePanelAzimuthTolerance => 'Tolerância de azimute (°)';

  @override
  String get domePanelTurnDuringSlews => 'Girar enquanto a montagem se move';

  @override
  String get domePanelTurnDuringSlewsHint =>
      'Desligado: a cúpula gira quando a montagem termina de se mover';

  @override
  String get domePanelSlewing => 'Girando…';

  @override
  String get guiderPanelAutoConnectHint =>
      'Ligado por padrão. O Ara se conecta ao guia quando inicia.';

  @override
  String get domePanelAutoConnectHint =>
      'Ligado por padrão, para uma cúpula que já foi conectada antes. Conectar não manda nenhum comando para a janela. Se \"Seguir a montagem\" estiver ligado, o Ara pode girar a cúpula em seguida.';

  @override
  String get domePanelOpenShutter => 'Abrir a janela';

  @override
  String get domePanelCloseShutter => 'Fechar a janela';

  @override
  String get domePanelSetParkHere => 'Definir estacionamento aqui';

  @override
  String get domePanelFindHome => 'Buscar posição inicial';

  @override
  String get domePanelAzimuthField => 'Azimute (°)';

  @override
  String get domePanelAzimuthRange => '0 a <360';

  @override
  String get domePanelSlew => 'Girar';

  @override
  String get domePanelEnterAzimuth =>
      'Digite um azimute de 0 até 360 (360 não incluído).';

  @override
  String get deviceDomeReadFailed =>
      'Falha ao ler a cúpula — verifique o dispositivo.';

  @override
  String get deviceSafe => 'Seguro';

  @override
  String get deviceUnsafe => 'Inseguro';

  @override
  String deviceSafetySince(String time, String duration) {
    return 'desde $time · $duration';
  }

  @override
  String deviceSafetyLastChange(String time) {
    return 'Última mudança: $time';
  }

  @override
  String deviceUnsafeSince(String time) {
    return 'Inseguro desde $time';
  }

  @override
  String deviceResumesAfterSafe(int minutes) {
    return 'Retoma $minutes min após Seguro';
  }

  @override
  String get deviceOpenDomeAfterSafe =>
      'Quando voltar a ser seguro, abra a cúpula e toque em Retomar';

  @override
  String get deviceStaysPaused => 'Fica pausado até você retomar';

  @override
  String get deviceOpening => 'Abrindo…';

  @override
  String get deviceClosing => 'Fechando…';

  @override
  String get deviceTurn => 'Girar';

  @override
  String deviceTurnTo(String angle) {
    return 'Girar para $angle';
  }

  @override
  String get deviceShutterFault => 'Falha na janela: abra ou feche de novo.';

  @override
  String get deviceFindingHome => 'Buscando a posição inicial…';

  @override
  String deviceTurningTo(String angle) {
    return 'Girando para $angle…';
  }

  @override
  String deviceReasonSentence(String reason) {
    return '$reason.';
  }

  @override
  String get deviceWhy => 'Por quê';

  @override
  String get deviceWhatAraDoes => 'O que o Ara faz';

  @override
  String deviceMonitorNoReason(String name) {
    return '$name indica inseguro. Ele não diz o motivo: verifique o dispositivo.';
  }

  @override
  String deviceWindOverLimit(String value, int limit) {
    return 'Vento $value km/h, acima do limite de $limit km/h';
  }

  @override
  String deviceHumidityOverLimit(String value, int limit) {
    return 'Umidade $value %, acima do limite de $limit %';
  }

  @override
  String deviceDewUnderMargin(String value, String limit) {
    return 'Ponto de orvalho $value °C abaixo do ar, menos que a margem de $limit °C';
  }

  @override
  String deviceMonitorReadsSafe(String name) {
    return '$name indica Seguro';
  }

  @override
  String get deviceOnUnsafePause =>
      'Se inseguro, o Ara pausa o plano, estaciona e fecha a cúpula.';

  @override
  String get deviceOnUnsafePark =>
      'Se inseguro, o Ara estaciona; o plano continua.';

  @override
  String get deviceOnUnsafeAbort =>
      'Se inseguro, o Ara interrompe o plano e estaciona.';

  @override
  String get deviceOnUnsafeIgnore =>
      'Se inseguro, o Ara não faz nada; a captura continua.';

  @override
  String get deviceFlatPanelUnconfirmed =>
      'O painel de flat não fez essa alteração';

  @override
  String get deviceFlatPanelUnconfirmedDetail =>
      'Verifique se a tampa não está travada e se o painel não está ocupado.';

  @override
  String get deviceSensorReadFailed =>
      'Falha ao ler os sensores — verifique o dispositivo.';

  @override
  String get safetyPanelBehavior => 'Comportamento';

  @override
  String get safetyPanelOnUnsafe => 'Ao ficar inseguro';

  @override
  String get safetyPanelAutoResume => 'Retomar sozinho quando seguro';

  @override
  String get safetyPanelResumeDelay => 'Espera para retomar (min)';

  @override
  String get safetyPanelPauseAndPark => 'Pausar + estacionar + fechar a cúpula';

  @override
  String get safetyPanelParkOnly => 'Só estacionar';

  @override
  String get safetyPanelAbortAndPark => 'Abortar a sequência + estacionar';

  @override
  String get safetyPanelIgnore => 'Ignorar (não recomendado)';

  @override
  String get deviceCloudCover => 'Nebulosidade';

  @override
  String get weatherPanelThresholds => 'Limites';

  @override
  String get weatherPanelTriggers => 'O clima aciona a segurança';

  @override
  String get weatherPanelWindMax => 'Vento máximo (km/h)';

  @override
  String get weatherPanelHumidityMax => 'Umidade máxima (%)';

  @override
  String get weatherPanelDewMargin => 'Margem do ponto de orvalho (°C)';

  @override
  String get weatherPanelPressure => 'Pressão';

  @override
  String get weatherPanelWindSpeed => 'Velocidade do vento';

  @override
  String get weatherPanelWindGust => 'Rajada de vento';

  @override
  String get weatherPanelWindDirection => 'Direção do vento';

  @override
  String get weatherPanelRainRate => 'Intensidade da chuva';

  @override
  String get weatherPanelSkyQuality => 'Qualidade do céu (SQM)';

  @override
  String get weatherPanelSqmTemperature => 'Temp. do sensor SQM';

  @override
  String get weatherPanelNelm => 'Magnitude limite (NELM)';

  @override
  String get weatherPanelLuminance => 'Luminância do céu';

  @override
  String get weatherPanelNsu => 'Unidades de céu noturno (NSU)';

  @override
  String get weatherPanelSunAltitude => 'Altitude do Sol';

  @override
  String get weatherPanelMoonAltitude => 'Altitude da Lua';

  @override
  String weatherPanelMoonLit(int percent, String phase) {
    return '$percent% iluminada — $phase';
  }

  @override
  String get weatherPanelNoSensors =>
      'Esta estação do clima não informa sensores — mostrando só dados do céu calculados.';

  @override
  String get deviceSkyQuality => 'Qualidade do céu';

  @override
  String get deviceDewPoint => 'Ponto de orvalho';

  @override
  String get deviceHumidity => 'Umidade';

  @override
  String get deviceRain => 'Chuva';

  @override
  String get deviceWind => 'Vento';

  @override
  String deviceGusts(String speed) {
    return 'rajadas $speed';
  }

  @override
  String deviceCompass(String point) {
    String _temp0 = intl.Intl.selectLogic(point, {
      'n': 'N',
      'ne': 'NE',
      'e': 'L',
      'se': 'SE',
      's': 'S',
      'sw': 'SO',
      'w': 'O',
      'other': 'NO',
    });
    return '$_temp0';
  }

  @override
  String deviceLimit(String value) {
    return 'limite $value';
  }

  @override
  String deviceMargin(String value) {
    return 'margem $value';
  }

  @override
  String get devicePastLimit => 'além do limite de segurança';

  @override
  String deviceUpdatedAgo(String age) {
    return 'Atualizado há $age';
  }

  @override
  String deviceLastReadingAgo(String age) {
    return 'Última leitura há $age';
  }

  @override
  String get deviceMoon => 'Lua';

  @override
  String deviceMoonPhase(String phase) {
    String _temp0 = intl.Intl.selectLogic(phase, {
      'newMoon': 'Lua nova',
      'waxingCrescent': 'Crescente',
      'firstQuarter': 'Quarto crescente',
      'waxingGibbous': 'Crescente gibosa',
      'fullMoon': 'Lua cheia',
      'waningGibbous': 'Minguante gibosa',
      'lastQuarter': 'Quarto minguante',
      'other': 'Minguante',
    });
    return '$_temp0';
  }

  @override
  String get deviceSafetyLimitsNotLoaded =>
      'Limites de segurança não carregados: nada é marcado.';

  @override
  String get deviceCouldntSaveThat => 'Não foi possível salvar';

  @override
  String get deviceAutofocusDuringPlans => 'Autofoco durante os planos';

  @override
  String get deviceAutofocusOnHint =>
      'O Ara refoca sozinho enquanto um plano roda.';

  @override
  String get deviceAutofocusOffHint =>
      'Os planos nunca refocam sozinhos. O botão Autofoco continua funcionando.';

  @override
  String get deviceKeepFocusSharp => 'Manter o foco nítido';

  @override
  String get deviceKeepSharpRelaxed => 'Folgado';

  @override
  String get deviceKeepSharpNormal => 'Normal';

  @override
  String get deviceKeepSharpTight => 'Rigoroso';

  @override
  String get deviceKeepSharpCustom => 'Personalizado';

  @override
  String deviceKeepSharpHint(String temp, String hfr, String hours) {
    return 'Refocar quando a temperatura varia $temp, quando as estrelas crescem $hfr % ou a cada $hours h.';
  }

  @override
  String get deviceKeepSharpCustomHint =>
      'Definido em Todos os ajustes › Autofocus. Escolha um ajuste para substituir esses valores.';

  @override
  String get settingsAdvancedToggle => 'Avançado';

  @override
  String autofocusStepSizeDerived(int steps, String source) {
    return 'Derivado: $steps passos, $source';
  }

  @override
  String get autofocusStepSourceManual => 'definido por você';

  @override
  String get autofocusStepSourceMeasured =>
      'da largura do V da última varredura';

  @override
  String get autofocusStepSourceCfz => 'da metade da zona de foco crítico';

  @override
  String get autofocusStepSourceDefault =>
      'o passo guardado da primeira varredura';

  @override
  String autofocusTriggerSetBy(String preset) {
    return 'Manter o foco nítido: $preset';
  }

  @override
  String get deviceAfFilter => 'Filtro do AF';

  @override
  String get deviceAfFilterHint =>
      'O Ara mede os offsets de foco em relação a este filtro. O autofoco não troca para ele.';

  @override
  String get devicePosition => 'Posição';

  @override
  String get deviceTemperature => 'Temperatura';

  @override
  String get deviceMoving => 'Movendo…';

  @override
  String get deviceExposing => 'Expondo';

  @override
  String get deviceDownloading => 'Baixando';

  @override
  String get deviceAutofocus => 'Foco automático';

  @override
  String get deviceCancelAutofocus => 'Cancelar foco automático';

  @override
  String get deviceIn => 'Para dentro';

  @override
  String get deviceOut => 'Para fora';

  @override
  String get deviceCoarse => 'Grosso';

  @override
  String get deviceFine => 'Fino';

  @override
  String get deviceCoarseFocus => 'Foco grosso';

  @override
  String get deviceFineFocus => 'Foco fino';

  @override
  String get deviceRotate => 'Girar';

  @override
  String deviceRotateTo(String angle) {
    return 'Girar para $angle';
  }

  @override
  String get deviceSync => 'Sincronizar';

  @override
  String deviceSyncTo(String angle) {
    return 'Sincronizar em $angle';
  }

  @override
  String get deviceCouldntSyncRotator =>
      'Não foi possível sincronizar o rotador';

  @override
  String get devicePlanRunningSync =>
      'Há um plano em andamento. Sincronizar mesmo assim?';

  @override
  String get deviceSyncAnyway => 'Sincronizar mesmo assim';

  @override
  String get deviceSkyAngle => 'Ângulo no céu';

  @override
  String get rotatorPanelFramingNote =>
      'O ângulo do rotador é definido pela etapa que centraliza e gira, sempre que um alvo tem um ângulo de posição; não há uma opção separada.';

  @override
  String get rotatorPanelAngleField => 'Ângulo (°)';

  @override
  String get rotatorPanelSkyAngleBox =>
      'Mover para o ângulo no céu (desmarcado = mecânico)';

  @override
  String get rotatorPanelEnterAngle => 'Digite um ângulo de 0 a 360.';

  @override
  String get deviceMechanicalAngle => 'Ângulo mecânico';

  @override
  String get deviceCouldntMoveRotator => 'Não foi possível mover o rotador';

  @override
  String get deviceStopRotator => 'Parar o rotador';

  @override
  String get deviceStopFocuser => 'Parar o focalizador';

  @override
  String get deviceStopCover => 'Parar a tampa';

  @override
  String get deviceCoverStopped => 'Parou no meio do caminho';

  @override
  String get devicePlanRunningRotate =>
      'Há um plano em andamento. Girar mesmo assim?';

  @override
  String get deviceRotateAnyway => 'Girar mesmo assim';

  @override
  String get deviceKnobHint =>
      'Aumentar move para fora, diminuir move para dentro';

  @override
  String get deviceState => 'Estado';

  @override
  String get deviceRms => 'RMS';

  @override
  String get deviceDither => 'Dithering';

  @override
  String get deviceDitherBy => 'Dithering de';

  @override
  String devicePowerPercent(int percent) {
    return '$percent % de potência';
  }

  @override
  String deviceLetGoToMoveTo(String position) {
    return 'Solte para ir a $position';
  }

  @override
  String deviceMovingTo(String position) {
    return 'Indo para $position…';
  }

  @override
  String deviceDitherEveryFrames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'A cada $count quadros',
      one: 'A cada quadro',
    );
    return '$_temp0';
  }

  @override
  String previewFree(String size) {
    return '$size GB livres';
  }

  @override
  String get previewUnplugged => 'Desconectado';

  @override
  String get previewStorage => 'Armazenamento';

  @override
  String get previewCpu => 'CPU';

  @override
  String get previewMemory => 'Memória';

  @override
  String get previewUp => 'Ativo';

  @override
  String get previewHfr => 'HFR';

  @override
  String get previewStars => 'Estrelas';

  @override
  String get previewStopGuideFrames =>
      'Pare os quadros da câmera de guiagem primeiro.';

  @override
  String get previewGuideEmpty =>
      'Toque no obturador para ver os quadros da câmera de guiagem';

  @override
  String get previewCamera => 'Câmera';

  @override
  String get previewExposure => 'Exposição';

  @override
  String get previewClipped => 'Saturado';

  @override
  String get previewOffsetBinning => 'Offset e binning';

  @override
  String get previewOffset => 'Offset';

  @override
  String get previewBinning => 'Binning';

  @override
  String get previewLoop => 'Contínuo';

  @override
  String get previewSingle => 'Único';

  @override
  String get previewDone => 'OK';

  @override
  String get previewStop => 'Parar';

  @override
  String get previewTakeFrame => 'Fazer um quadro';

  @override
  String previewStartsAt(String time) {
    return 'Começa às $time';
  }

  @override
  String get previewStopping => 'Parando…';

  @override
  String get previewTakingFrame => 'Fazendo um quadro';

  @override
  String get previewStarting => 'Iniciando…';

  @override
  String previewSecondsLeft(int seconds) {
    return 'faltam $seconds s';
  }

  @override
  String get previewDownloading => 'Baixando…';

  @override
  String get previewFrameReady => 'Quadro pronto';

  @override
  String get previewCaptureFailed => 'Falha na captura';

  @override
  String get previewLooping => 'Em contínuo';

  @override
  String get previewPlanPaused => 'Plano pausado';

  @override
  String get previewPlanGuiderCalibrating =>
      'Iniciar guiagem · Guia calibrando';

  @override
  String previewPlanGuiderCalibratingLeg(String leg) {
    return 'Iniciar guiagem · Guia calibrando · $leg';
  }

  @override
  String get previewPlan => 'Plano';

  @override
  String get previewPlanSkipped => 'Pulado: fora das condições';

  @override
  String previewWaitingForFlip(String countdown) {
    return 'Aguardando a virada de meridiano · $countdown';
  }

  @override
  String get previewParking => 'Estacionando';

  @override
  String get previewUnparking => 'Desestacionando';

  @override
  String get previewCooling => 'Resfriando';

  @override
  String get previewWarming => 'Aquecendo';

  @override
  String previewStatusSpoken(String label, String detail) {
    return '$label, $detail';
  }

  @override
  String get focusAuto => 'Auto';

  @override
  String get focusManual => 'Manual';

  @override
  String get focusAutofocus => 'Foco automático';

  @override
  String get focusCancelAutofocus => 'Cancelar foco automático';

  @override
  String get focusNoFocuser => 'Nenhum focalizador conectado';

  @override
  String get polarLoop => 'Contínuo';

  @override
  String get polarSingle => 'Único';

  @override
  String get polarStart => 'Iniciar alinhamento polar';

  @override
  String get polarTapShutter =>
      'Toque no obturador para iniciar o alinhamento polar';

  @override
  String get polarStop => 'Parar';

  @override
  String get polarActionStart => 'iniciar o alinhamento polar';

  @override
  String get polarActionSave => 'salvar os ajustes do alinhamento polar';

  @override
  String get polarActionCapture => 'fazer um quadro';

  @override
  String get polarActionComplete => 'concluir o alinhamento polar';

  @override
  String get polarPhaseAdjusting => 'Ajustando';

  @override
  String get polarPhasePaused => 'Pausado';

  @override
  String get polarPhaseFailed => 'Falha no alinhamento polar';

  @override
  String get polarPhaseHoming => 'Indo para Home…';

  @override
  String polarPhaseChecking(int point, int total) {
    return 'Verificando o alinhamento — $point de $total';
  }

  @override
  String get polarVerdictExcellent => 'Excelente';

  @override
  String get polarVerdictVeryGood => 'Muito bom';

  @override
  String get polarVerdictGood => 'Bom';

  @override
  String get polarVerdictRough => 'Grosseiro';

  @override
  String get polarVerdictFarOff => 'Muito fora';

  @override
  String get polarAltitude => 'Altitude';

  @override
  String get polarAzimuth => 'Azimute';

  @override
  String get polarOffsetArcseconds => 'segundos de arco do polo';

  @override
  String get polarOffsetArcminutes => 'minutos de arco do polo';

  @override
  String get polarOffsetDegrees => 'graus do polo';

  @override
  String get polarRatingGoodMeaning =>
      'Bom com guiagem; mantenha curtas as exposições sem guiagem.';

  @override
  String get polarRatingRoughMeaning =>
      'Continue ajustando — as estrelas vão derivar em exposições longas.';

  @override
  String get polarRatingFarOffMeaning =>
      'Continue girando os parafusos no sentido das setas.';

  @override
  String get polarMoonNone => '0 × a largura da Lua';

  @override
  String polarMoonTimes(String times) {
    return '$times× a largura da Lua';
  }

  @override
  String polarMoonPart(int part) {
    return '1/$part da largura da Lua';
  }

  @override
  String get polarExposureRange =>
      'A exposição deve ser maior que 0 e de no máximo 60 segundos.';

  @override
  String get polarConnectFirst => 'Conecte-se ao seu setup primeiro.';

  @override
  String get polarNoSolveRetrying =>
      'Sem plate solve — verifique o céu e o foco. Tentando de novo…';

  @override
  String polarNoSolveCount(int count) {
    return 'Sem plate solve ($count) — verifique o céu e o foco.';
  }

  @override
  String polarReticle(String size) {
    return 'Retículo $size′ · anéis de 30″';
  }

  @override
  String polarRing(String size) {
    return 'Anel $size';
  }

  @override
  String get polarAlignmentHeader => 'Alinhamento';

  @override
  String get polarTotalError => 'Erro total';

  @override
  String get polarQualityHeader => 'Qualidade do alinhamento';

  @override
  String get polarWaitingSolve => 'aguardando um plate solve';

  @override
  String get polarStarDrift => 'Deriva das estrelas em uma exposição de 5 min';

  @override
  String polarDriftUpTo(String drift) {
    return 'até $drift';
  }

  @override
  String get polarMoonCompare => 'Comparado com a Lua';

  @override
  String get polarUnitsNote =>
      '1° = 60′ (minutos de arco)  ·  1′ = 60″ (segundos de arco)  ·  a Lua tem cerca de 30′ de largura';

  @override
  String get polarTapEnlarge => 'Toque para ampliar';

  @override
  String polarFrameExposing(String elapsed, String total) {
    return 'Expondo $elapsed / $total s…';
  }

  @override
  String polarFrameSolving(String elapsed) {
    return 'Baixando e fazendo o plate solve… $elapsed s';
  }

  @override
  String polarFrameTimes(String exposure, String capture, String solve) {
    return '$exposure · captura $capture · plate solve $solve';
  }

  @override
  String polarLastFrame(String exposure, String capture, String solve) {
    return 'Último quadro: exposição de $exposure · captura $capture · plate solve $solve';
  }

  @override
  String polarFramePointing(String ra, String dec) {
    return 'AR $ra  Dec $dec';
  }

  @override
  String get polarFrameNotSolved => 'sem plate solve';

  @override
  String get polarDidNotSolve => 'Sem plate solve';

  @override
  String polarSolvedAt(String pointing) {
    return 'Resolvido: $pointing';
  }

  @override
  String polarBoltWorse(String axis) {
    return '$axis piorou. Volte esse parafuso além do ponto de partida.';
  }

  @override
  String polarNoSolve(int count) {
    return 'Sem plate solve ($count seguidos). Verifique o céu.';
  }

  @override
  String get polarExposure => 'Exposição';

  @override
  String get polarTakeFrame => 'Fazer quadro';

  @override
  String get polarDone => 'Concluir';

  @override
  String get searchHint => 'Objetos, ajustes, modos, imagens';

  @override
  String get searchGroupSky => 'Céu';

  @override
  String get searchGroupSettings => 'Ajustes';

  @override
  String get searchGroupModes => 'Modos';

  @override
  String get searchGroupImages => 'Imagens';

  @override
  String get searchImageLibrary => 'Biblioteca de imagens';

  @override
  String searchNoMatch(String query) {
    return 'Nada no Modo Simples corresponde a \"$query\".';
  }

  @override
  String searchMatches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count resultados',
      one: '1 resultado',
    );
    return '$_temp0';
  }

  @override
  String get searchSectionRig => 'Setup';

  @override
  String get searchSectionDevices => 'Dispositivos';

  @override
  String get searchSectionCamera => 'Câmera (principal)';

  @override
  String get searchSectionMount => 'Montagem';

  @override
  String get searchSectionFocuser => 'Focalizador';

  @override
  String get searchSectionGuider => 'Câmera (guiagem)';

  @override
  String get searchSettingAperture => 'Abertura do telescópio principal';

  @override
  String get searchSettingFocalLength =>
      'Distância focal do telescópio principal';

  @override
  String get searchSettingLatitude => 'Latitude';

  @override
  String get searchSettingLongitude => 'Longitude';

  @override
  String get searchSettingElevation => 'Elevação';

  @override
  String get searchSettingLocationTime => 'Local e hora';

  @override
  String get searchSettingPermanentPier => 'Pilar fixo';

  @override
  String get searchSettingChangeProfile => 'Alterar perfil';

  @override
  String get searchSettingChangeRig => 'Alterar setup';

  @override
  String get searchSettingVersions => 'Versões';

  @override
  String get searchSettingLogs => 'Logs e relatório de erro';

  @override
  String get searchSettingConnect => 'Conectar';

  @override
  String get searchSettingDisconnect => 'Desconectar';

  @override
  String get searchSettingReconnect => 'Reconectar';

  @override
  String get searchSettingCooler => 'Refrigeração';

  @override
  String get searchSettingCoolerTarget => 'Alvo da refrigeração';

  @override
  String get searchSettingGain => 'Ganho';

  @override
  String get searchSettingTracking => 'Rastreamento';

  @override
  String get searchSettingPark => 'Estacionar';

  @override
  String get searchSettingMeridianFlip => 'Virada de meridiano';

  @override
  String get searchSettingStopBeforeMeridian => 'Parar antes do meridiano';

  @override
  String get searchSettingFocuserStep => 'Passo do focalizador';

  @override
  String get searchSettingDither => 'Dithering';

  @override
  String get searchWordsRig => 'sistema perfil setup';

  @override
  String get searchWordsAperture => 'telescópio diâmetro';

  @override
  String get searchWordsFocalLength => 'telescópio';

  @override
  String get searchWordsSite => 'local localização coordenadas';

  @override
  String get searchWordsElevation => 'local altitude altura elevação';

  @override
  String get searchWordsLocationTime => 'gps relógio fuso horário local';

  @override
  String get searchWordsPermanentPier => 'alinhamento polar observatório pier';

  @override
  String get searchWordsChangeProfile => 'perfil';

  @override
  String get searchWordsChangeRig => 'servidor';

  @override
  String get searchWordsVersions => 'versão sobre firmware driver';

  @override
  String get searchWordsLogs => 'suporte logs bug erro';

  @override
  String get searchWordsDevices => 'equipamento dispositivos';

  @override
  String get searchWordsCooler =>
      'câmera temperatura resfriamento resfriador cooler';

  @override
  String get searchWordsGain => 'câmera iso hcg';

  @override
  String get searchWordsTracking => 'montagem sideral';

  @override
  String get searchWordsPark => 'montagem desestacionar park';

  @override
  String get searchWordsMeridianFlip => 'montagem lado do pilar flip';

  @override
  String get searchWordsStopBeforeMeridian =>
      'meridiano virada pausa espera minutos';

  @override
  String get searchWordsFocuser => 'foco posição botão mover';

  @override
  String get searchWordsFocuserStep => 'foco mover';

  @override
  String get searchWordsGuider => 'guiagem rms phd2';

  @override
  String get searchWordsDither => 'guiagem dithering';

  @override
  String get simplePreflightStepFocus => 'Foco';

  @override
  String get simplePreflightStepPolarAlign => 'Alinh. polar';

  @override
  String get simplePreflightStepPlan => 'Plano';

  @override
  String get simplePreflightStepGuide => 'Guiagem';

  @override
  String simplePreflightStepDone(String step) {
    return '$step, concluído';
  }

  @override
  String simplePreflightStepSkipped(String step) {
    return '$step, pulado';
  }

  @override
  String simplePreflightStepCurrent(String step) {
    return '$step, etapa atual';
  }

  @override
  String simplePreflightStepNext(String step) {
    return '$step, próximo';
  }

  @override
  String get simplePreflightBack => 'Voltar';

  @override
  String get simplePreflightSkip => 'Pular';

  @override
  String get shellModePreflight => 'Pré-voo';

  @override
  String get shellModePreview => 'Prévia';

  @override
  String get shellModePolarAlign => 'Alinh. polar';

  @override
  String get shellModeFocus => 'Foco';

  @override
  String get shellModePlan => 'Plano';

  @override
  String get shellRailPolarAlign => 'A.P.';

  @override
  String get shellRailPreflight => 'Pré-voo';

  @override
  String shellStopAgain(String shortcut) {
    return 'Pressione $shortcut de novo para parar a sessão';
  }

  @override
  String shellDiscardEditQuestion(String name) {
    return 'Descartar as alterações em $name?';
  }

  @override
  String get shellKeepEditing => 'Continuar editando';

  @override
  String get shellDiscard => 'Descartar';

  @override
  String get shellTapForControls => 'Toque na imagem para ver os controles';

  @override
  String get shellShowControls => 'Mostrar controles';

  @override
  String get shellHideControls => 'Ocultar controles';

  @override
  String liveCleanFrames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count quadros',
      one: '1 quadro',
      zero: '0 quadros',
    );
    return '$_temp0';
  }

  @override
  String liveCleanGuiding(String rms) {
    return 'Guiagem $rms';
  }

  @override
  String get liveCleanHint =>
      'Toque na imagem para trazer os controles de volta';

  @override
  String get shellTapShutter => 'Toque no obturador para fazer um quadro';

  @override
  String get shellImageThis => 'Fotografar';

  @override
  String get shellSearch => 'Buscar';

  @override
  String get shellNightModeOn => 'Modo noturno ligado';

  @override
  String get shellNightMode => 'Modo noturno';

  @override
  String get shellSettings => 'Ajustes';

  @override
  String get shellSky => 'Mapa do céu';

  @override
  String get shellStats => 'Números';

  @override
  String get shellInfo => 'Info';

  @override
  String get shellLibrary => 'Biblioteca';

  @override
  String get shellRailTabs => 'Modos';

  @override
  String shellRailTabDone(String mode) {
    return '$mode, feito esta noite';
  }

  @override
  String shellRailTabRunning(String mode) {
    return '$mode, em andamento';
  }

  @override
  String get shellGear => 'Equip.';

  @override
  String get shellSettingsRigHint => 'Nome, local, armazenamento e ajuda';

  @override
  String get shellSettingsOptics => 'Telescópio e câmeras';

  @override
  String get shellSettingsDevicesHint => 'Conectar, adicionar ou remover';

  @override
  String get shellGearMore => 'Mais dispositivos';

  @override
  String get shellGearSettings => 'Configurações dos dispositivos';

  @override
  String get shellGearAll => 'Todos';

  @override
  String get shellMenu => 'Menu';

  @override
  String get polarStepHome => 'Home';

  @override
  String get polarStepMeasure => 'Medir';

  @override
  String get polarStepAdjust => 'Ajustar';

  @override
  String get polarStepCheck => 'Verificar';

  @override
  String get shellMenuPages => 'Páginas';

  @override
  String get shellDeckCalibration => 'Calib.';

  @override
  String shellModeSemantics(String mode) {
    return 'Modo: $mode';
  }

  @override
  String get shellGuiding => 'Guiagem';

  @override
  String shellGuidingRms(String rms) {
    return 'RMS $rms';
  }

  @override
  String get shellRa => 'AR';

  @override
  String get shellDec => 'Dec';

  @override
  String get shellHistogram => 'Histograma';

  @override
  String shellHistogramMedian(int median) {
    return 'Mediana $median';
  }

  @override
  String get shellSectionRig => 'Setup';

  @override
  String get shellSectionDevices => 'Dispositivos';

  @override
  String get shellSectionCamera => 'Câmera (principal)';

  @override
  String get shellSectionMount => 'Montagem';

  @override
  String get shellSectionFocuser => 'Focalizador';

  @override
  String get shellSectionGuider => 'Câmera (guiagem)';

  @override
  String get shellRigNotConnected => 'Setup não conectado';

  @override
  String get shellFilterWheel => 'Roda de filtros';

  @override
  String get shellSwitches => 'Interruptores';

  @override
  String get shellRotator => 'Rotador';

  @override
  String get shellFlatPanel => 'Painel de flat';

  @override
  String get shellDome => 'Cúpula';

  @override
  String get shellWeather => 'Clima';

  @override
  String shellGearTitle(String type, String name) {
    return '$type · $name';
  }

  @override
  String shellGearActionFailed(String action, String device) {
    return '$action falhou · $device';
  }

  @override
  String get shellOk => 'OK';

  @override
  String get morningTitleFinished => 'Sessão concluída durante a noite';

  @override
  String get morningTitleErrors => 'A sessão terminou com erros';

  @override
  String get morningTitleNeedsYou => 'Sessão pausada — o setup precisa de você';

  @override
  String get morningTitleEnded => 'A sessão terminou durante a noite';

  @override
  String get morningUnnamed => 'Sua sequência';

  @override
  String morningCompletedAt(String name, String time) {
    return '$name foi concluída às $time.';
  }

  @override
  String morningCompleted(String name) {
    return '$name foi concluída.';
  }

  @override
  String morningErrorsAt(String name, String time) {
    return '$name terminou com erros às $time.';
  }

  @override
  String morningErrors(String name) {
    return '$name terminou com erros.';
  }

  @override
  String morningFailedAt(String name, String time) {
    return '$name falhou às $time.';
  }

  @override
  String morningFailed(String name) {
    return '$name falhou.';
  }

  @override
  String morningStoppedAt(String name, String time) {
    return '$name foi parada às $time.';
  }

  @override
  String morningStopped(String name) {
    return '$name foi parada.';
  }

  @override
  String morningPausedAt(String name, String time) {
    return '$name pausou e está à sua espera; o Ara cuidou do setup às $time. Retome ou pare.';
  }

  @override
  String morningPaused(String name) {
    return '$name pausou e está à sua espera — retome ou pare.';
  }

  @override
  String morningEndedAt(String name, String time) {
    return '$name terminou às $time.';
  }

  @override
  String morningEnded(String name) {
    return '$name terminou.';
  }

  @override
  String morningFrames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count quadros capturados',
      one: '1 quadro capturado',
      zero: 'Nenhum quadro capturado',
    );
    return '$_temp0';
  }

  @override
  String get morningWhatHappened => 'O que aconteceu';

  @override
  String get morningNoWarnings =>
      'Nenhum aviso foi emitido durante a execução.';

  @override
  String get morningReview => 'Ver detalhes';

  @override
  String get morningOpenRun => 'Abrir a execução';

  @override
  String get morningGotIt => 'Entendi';

  @override
  String get shellBedtimeTitle => 'Antes de dormir';

  @override
  String get shellBedtimeAllGood => 'Tudo pronto.';

  @override
  String get shellBedtimeAnswer => 'Entendi — vou dormir';

  @override
  String get shellConnected => 'Conectado';

  @override
  String get shellConnecting => 'Conectando…';

  @override
  String get shellFailed => 'Falhou';

  @override
  String get shellNotConnected => 'Não conectado';

  @override
  String get shellDisconnect => 'Desconectar';

  @override
  String get shellReconnect => 'Reconectar';

  @override
  String get shellAddDevice => 'Adicionar um dispositivo';

  @override
  String get gearConnectAtStart => 'Conectar ao iniciar';

  @override
  String get gearRemove => 'Remover este dispositivo';

  @override
  String gearRemoveAsk(String name) {
    return 'Remover $name? O setup o esquece e não o conecta mais. Adicionar um dispositivo o traz de volta.';
  }

  @override
  String gearMore(String title) {
    return 'Mais opções de $title';
  }

  @override
  String get shellChooseDevice => 'Escolher…';

  @override
  String get shellConnect => 'Conectar';

  @override
  String get shellCouldntSave => 'Não foi possível salvar';

  @override
  String get shellCouldntSetClock =>
      'Não foi possível acertar o relógio do setup';

  @override
  String get shellCouldntGetLocation => 'Não foi possível obter a localização';

  @override
  String get shellCouldntSaveSite => 'Não foi possível salvar o local';

  @override
  String shellSiteFrom(String source) {
    return 'Local obtido com $source';
  }

  @override
  String get shellChange => 'Alterar';

  @override
  String get shellName => 'Nome';

  @override
  String get shellChangeRig => 'Alterar setup';

  @override
  String get shellProfile => 'Perfil';

  @override
  String get shellChangeProfile => 'Alterar perfil';

  @override
  String get shellPlanRunning =>
      'Há um plano em andamento. Ele continua rodando no setup; escolha este perfil de novo para voltar a ele.';

  @override
  String get shellAperture => 'Abertura do telescópio principal';

  @override
  String get shellFocalLength => 'Distância focal do telescópio principal';

  @override
  String get shellLatitude => 'Latitude';

  @override
  String get shellLongitude => 'Longitude';

  @override
  String get shellElevation => 'Elevação';

  @override
  String shellUseLocation(String device) {
    return 'Obter local e hora com $device';
  }

  @override
  String get shellPermanentPier => 'Pilar fixo';

  @override
  String get shellPermanentPierHint => 'Pula o alinhamento polar';

  @override
  String previewPreflightWaiting(Object step) {
    return '$step: aguardando você';
  }

  @override
  String get shellOpenSourceLicenses => 'Licenças de código aberto';

  @override
  String get shellSimpleMode => 'Modo Simples';

  @override
  String get shellThisApp => 'Este app';

  @override
  String get shellAraServer => 'Servidor Ara';

  @override
  String get shellStarDatabase => 'Banco de estrelas';

  @override
  String get shellSystem => 'Sistema';

  @override
  String get shellLogs => 'Logs e relatório de erro';

  @override
  String get shellNotSet => 'Não definido';

  @override
  String get shellHemiNorth => 'N';

  @override
  String get shellHemiSouth => 'S';

  @override
  String get shellHemiEast => 'L';

  @override
  String get shellHemiWest => 'O';

  @override
  String shellWheelSemantics(String label, int index, int count) {
    return '$label, roda $index de $count';
  }

  @override
  String get shellRaise => 'Aumentar';

  @override
  String get shellLower => 'Diminuir';

  @override
  String get planNeverRises => 'Nunca nasce aqui';

  @override
  String get planBelowHorizon => 'Abaixo do seu horizonte';

  @override
  String planBelowHorizonRises(String time) {
    return 'Abaixo do seu horizonte · nasce às $time';
  }

  @override
  String planAltitudeUpMax(int alt, int max) {
    return '$alt° de altura · máx. $max°';
  }

  @override
  String planAltitudeUp(int alt) {
    return '$alt° de altura';
  }

  @override
  String get planBelowTheHorizon => 'abaixo do horizonte';

  @override
  String planRisesAt(String time) {
    return 'nasce às $time';
  }

  @override
  String planRisesAtCap(String time) {
    return 'Nasce às $time';
  }

  @override
  String get planPausing => 'Pausando…';

  @override
  String get planPaused => 'Pausado';

  @override
  String get planWaitingForFlip => 'Aguardando a virada';

  @override
  String get planDone => 'Concluído';

  @override
  String get planSquareFailed => 'Falhou';

  @override
  String planMoreInQueue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Mais $count na fila',
      one: 'Mais 1 na fila',
    );
    return '$_temp0';
  }

  @override
  String get planQueued => 'na fila';

  @override
  String planSquareLabel(String name) {
    return 'Plano: $name';
  }

  @override
  String get planPickTargetFirst => 'Escolha um alvo primeiro';

  @override
  String get planTapShutter => 'Toque no obturador para iniciar o plano';

  @override
  String planTapShutterAt(String time) {
    return 'Toque no obturador. O plano espera até $time e então começa';
  }

  @override
  String get planDarkNotKnown =>
      'Ainda não se sabe quando escurece. Escolha Agora ou um horário no Plano.';

  @override
  String planWaitsForRise(String time) {
    return 'O alvo nasce às $time. Você pode iniciar o plano nessa hora.';
  }

  @override
  String get planStartImaging => 'Começar a fotografar';

  @override
  String get planPauseAfterFrame => 'Pausar após este quadro';

  @override
  String get planPauseNow => 'Pausar';

  @override
  String get planPausingLabel => 'Pausando';

  @override
  String get planPausingAfterFrame => 'Pausando após este quadro';

  @override
  String get planPauseAfterFlip => 'Pausar após a virada';

  @override
  String get planResume => 'Retomar';

  @override
  String get planTonightsBest => 'MELHORES DA NOITE';

  @override
  String planEditTarget(String name) {
    return 'Editar $name';
  }

  @override
  String get planFindTarget => 'Buscar um alvo';

  @override
  String get planSearchObjects => 'Buscar objetos';

  @override
  String get planSearch => 'Buscar';

  @override
  String get coordTitle => 'Alvo por coordenadas';

  @override
  String get coordOpen => 'Alvo por coordenadas (AR/Dec)';

  @override
  String get coordResolvedTitle => 'Alvo encontrado';

  @override
  String get coordName => 'Nome';

  @override
  String get coordNameHint => 'AB Cas, campo de TOI-700, …';

  @override
  String get coordRaUnreadable => 'Não dá para ler esta AR';

  @override
  String get coordDecUnreadable => 'Não dá para ler esta Dec';

  @override
  String get coordEpochHelp =>
      'J2000: catálogos, SIMBAD, Gaia, plate solve. JNow: o que o controle de mão ou um planetário mostra esta noite — convertido para J2000 na execução.';

  @override
  String get coordRaUnitHelp =>
      'Uma AR decimal abaixo de 24 pode ser em horas ou em graus — escolha qual.';

  @override
  String get coordRaInDegrees => 'AR em °';

  @override
  String get coordRaInHours => 'AR em h';

  @override
  String coordFromJNow(String position) {
    return 'de JNow $position (hoje)';
  }

  @override
  String get coordHelp =>
      'Cole uma posição do SIMBAD, do Gaia ou da montagem — sexagesimal ou decimal.';

  @override
  String get coordRecent => 'Recentes';

  @override
  String get coordForget => 'Esquecer';

  @override
  String get coordOfflineIndex => 'Índice offline';

  @override
  String coordAlso(String names) {
    return 'também $names';
  }

  @override
  String get coordShowOnSky => 'Mostrar no céu';

  @override
  String get coordAddToPlan => 'Adicionar ao plano';

  @override
  String get coordUse => 'Usar como alvo';

  @override
  String planFraming(String angle) {
    return 'Enquadramento $angle°';
  }

  @override
  String planFramingOffCenter(String angle) {
    return 'Enquadramento $angle° · fora do centro';
  }

  @override
  String get planFramingClear => 'Remover enquadramento';

  @override
  String get tonightSkyTitle => 'Céu desta noite';

  @override
  String get planRotateCamera => 'Girar câmera';

  @override
  String get rotateTitle => 'Girar a câmera à mão';

  @override
  String get rotateClose => 'Fechar';

  @override
  String get rotateChecking => 'Conferindo em 1×1…';

  @override
  String get rotateExposing => 'Expondo e resolvendo…';

  @override
  String get rotateTakeFrame => 'Tirar quadro';

  @override
  String get rotateStopLoop => 'Parar contínuo';

  @override
  String get rotateStartLoop => 'Iniciar contínuo';

  @override
  String get rotateDone => 'Concluir';

  @override
  String get rotateNoFraming =>
      'Ligue o Enquadramento no céu e coloque a caixa no alvo — a câmera é medida contra o ângulo do seletor.';

  @override
  String rotateStale(String old, String now) {
    return 'O ângulo do plano mudou — esta leitura foi medida contra $old°. Inicie de novo para medir contra $now°.';
  }

  @override
  String get rotateExposureRange =>
      'A exposição deve ficar entre 0,01 e 60 segundos.';

  @override
  String get rotateTargetFallback => 'Alvo enquadrado';

  @override
  String get rotateNoFramingTitle => 'Nenhum enquadramento no céu';

  @override
  String get rotateFromDial => 'Enquadramento planejado no seletor';

  @override
  String get rotateFramingOff => 'O enquadramento está desligado';

  @override
  String get rotatePlannedAngle => 'ângulo planejado';

  @override
  String get rotateExposure => 'Exposição';

  @override
  String get rotatePerFrame => 'por quadro; o plate solve vem depois';

  @override
  String get rotateLoop => 'Contínuo';

  @override
  String get rotateSingle => 'Único';

  @override
  String get rotateBinning => 'Binning da leitura';

  @override
  String rotateBinAuto(String bin) {
    return 'Auto ($bin×)';
  }

  @override
  String get rotateIntro =>
      'Primeiro aponte a montagem para o alvo (GoTo no céu), solte a câmera e tire um quadro. Cada plate solve mostra quanto girar e desenha no céu para onde a câmera aponta de verdade.';

  @override
  String get rotateIntroSimple =>
      'Aponte o telescópio para qualquer trecho limpo de estrelas longe do polo, solte a câmera e toque em Iniciar contínuo. O Ara só lê o ângulo: nunca move a montagem. Cada quadro mostra quanto girar.';

  @override
  String rotateToGo(String target, String solved, String tolerance) {
    return 'faltam · alvo $target · medido $solved · ±$tolerance';
  }

  @override
  String rotateFrameNoteMatch(String frame) {
    return 'Quadro $frame · a seta é o norte nesta imagem; gire a câmera até as bordas da imagem se alinharem com o retângulo verde. No céu, a caixa âmbar mostra para onde a câmera aponta agora, ao lado do enquadramento planejado.';
  }

  @override
  String rotateFrameNoteOff(String frame) {
    return 'Quadro $frame · a seta é o norte nesta imagem; gire a câmera até as bordas da imagem se alinharem com o retângulo âmbar. No céu, a caixa âmbar mostra para onde a câmera aponta agora, ao lado do enquadramento planejado.';
  }

  @override
  String rotateFrameCheck(String frame) {
    return '$frame (conferência 1×1)';
  }

  @override
  String get rotateOverlayMatch => 'o enquadramento bate';

  @override
  String rotateOverlayPlanned(String angle) {
    return 'enquadramento planejado · $angle°';
  }

  @override
  String get rotateHintChecking => 'Conferindo em resolução total';

  @override
  String get rotateHintCheckingDetail =>
      'Um quadro 1×1 com a exposição completa do plate solve — não mexa na câmera.';

  @override
  String get rotateHintApproved => 'Enquadramento aprovado';

  @override
  String rotateHintApprovedDetail(String angle, String tolerance) {
    return 'O plate solve em resolução total lê $angle°, a ±$tolerance° do plano. Aperte a câmera — está pronto.';
  }

  @override
  String get rotateHintNotQuite => 'Ainda não';

  @override
  String rotateHintNotQuiteDetail(String angle) {
    return 'Em resolução total a câmera está a $angle° do plano. Continue ajustando e toque em Concluir de novo.';
  }

  @override
  String get rotateHintNoCamera => 'Câmera indisponível';

  @override
  String get rotateHintNoCameraDetail =>
      'A câmera parou de responder. Confira o cabo USB e a alimentação e tente de novo.';

  @override
  String get rotateHintNoSolve => 'Sem solução';

  @override
  String get rotateHintNoSolveDetail =>
      'Não foi possível resolver o campo. Confira o céu e a exposição e tente de novo.';

  @override
  String rotateHintUnsolvedDetail(int count) {
    return '$count quadros seguidos sem solução. Mantenha a câmera parada até que um seja resolvido e confira o céu e a exposição.';
  }

  @override
  String get rotateHintSolving => 'Resolvendo';

  @override
  String get rotateHintSolvingDetail => 'O primeiro quadro está a caminho.';

  @override
  String get rotateHintOnTarget => 'No ângulo';

  @override
  String get rotateHintOnTargetDetail =>
      'Aperte a câmera aqui — o enquadramento bate com o plano.';

  @override
  String get rotateHintMove => 'Faça um movimento';

  @override
  String rotateHintMoveDetail(String angle) {
    return 'Gire a câmera cerca de $angle para qualquer lado e veja para onde o número vai.';
  }

  @override
  String get rotateHintBack => 'Volte';

  @override
  String rotateHintPastDetail(String angle) {
    return 'Você passou do ponto — volte para o outro lado, cerca de $angle.';
  }

  @override
  String rotateHintWrongWayDetail(String angle) {
    return 'Para o outro lado do último giro — cerca de $angle.';
  }

  @override
  String get rotateHintKeep => 'Continue';

  @override
  String rotateHintKeepDetail(String angle) {
    return 'Para o mesmo lado que você acabou de girar — mais cerca de $angle.';
  }

  @override
  String get planSearchOrPick => 'Busque ou escolha no céu.';

  @override
  String get planPickInSky => 'Escolher no céu';

  @override
  String get planExposure => 'Exposição';

  @override
  String planExposureSuggested(String exposure) {
    return '$exposure · sugerido';
  }

  @override
  String get planFrames => 'Quadros';

  @override
  String planSuggested(String hint) {
    return 'Sugerido: $hint';
  }

  @override
  String get planUseAll => 'Usar todos';

  @override
  String subNoteFor(String filters, String note) {
    return '$filters: $note';
  }

  @override
  String subNoteShortest(String sub) {
    return '$sub é a exposição mais curta do Ara, e o seu céu pede menos.';
  }

  @override
  String subNoteLongest(String sub) {
    return '$sub é a exposição mais longa do Ara; uma mais longa teria menos ruído.';
  }

  @override
  String subNoteBrightSky(String sub) {
    return '$sub, porque exposições mais longas estouram com o seu céu claro.';
  }

  @override
  String subNoteDefaultOptics(String sub) {
    return '$sub é a sua exposição padrão. Defina o telescópio e a câmera em Configurações para receber uma duração recomendada.';
  }

  @override
  String subNoteDefaultNotLoaded(String sub) {
    return '$sub é a sua exposição padrão: as configurações não foram carregadas do setup.';
  }

  @override
  String subNoteDefaultFilter(int count, String sub) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'estes filtros não estão',
      one: 'este filtro não está',
    );
    return '$sub é a sua exposição padrão: $_temp0 no seu conjunto de filtros.';
  }

  @override
  String subNoteShort(String sub) {
    return '$sub é pouco para este céu e aumenta o ruído.';
  }

  @override
  String subNoteLong(String sub) {
    return '$sub é muito para este céu e pode estourar.';
  }

  @override
  String get subFootShort => 'Exposições curtas demais';

  @override
  String get subFootLong => 'Exposições longas demais';

  @override
  String get subFootDefaultOptics => 'Exposição padrão: óptica não definida';

  @override
  String get subFootDefaultNotLoaded =>
      'Exposição padrão: configurações não carregadas';

  @override
  String get subFootDefaultFilter => 'Exposição padrão: filtro desconhecido';

  @override
  String get subFootLimit => 'Duração limitada';

  @override
  String get subNoteTypicalCamera =>
      'As durações sugeridas são para uma câmera típica. Defina o ruído de leitura da sua câmera em Configurações para ter durações melhores.';

  @override
  String get subFootTypical => 'Câmera típica: ruído de leitura não definido';

  @override
  String get subNoteShow => 'Mostrar';

  @override
  String planFrameCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count quadros',
      one: '1 quadro',
      zero: '0 quadros',
    );
    return '$_temp0';
  }

  @override
  String get planNotPolarAligned => 'Sem alinhamento polar esta noite';

  @override
  String get planStartsNow => 'Começa agora';

  @override
  String planStartsAtDark(String time) {
    return 'Começa ao escurecer ($time)';
  }

  @override
  String planStopsAtDawn(String dawn, String time) {
    String _temp0 = intl.Intl.selectLogic(dawn, {
      'nautical': 'amanhecer náutico',
      'civil': 'amanhecer civil',
      'other': 'amanhecer',
    });
    return 'Para ao $_temp0 · $time';
  }

  @override
  String get planNoDawnStop => 'Sem parada ao amanhecer';

  @override
  String get nightNoFullDark => 'Esta noite não escurece por completo';

  @override
  String get nightAlwaysDark => 'Fica escuro o dia todo';

  @override
  String get planSquareParks => 'Estaciona';

  @override
  String planTimeTomorrow(String time) {
    return '$time de amanhã';
  }

  @override
  String get nightPlanRenewed =>
      'O horário daquela sugestão já passou. Esta é uma nova. Nada foi adicionado ainda.';

  @override
  String get nightPlanTomorrow => 'Este horário é de amanhã.';

  @override
  String planStartsAt(String time) {
    return 'Começa às $time';
  }

  @override
  String get planPickATime => 'Escolher horário';

  @override
  String get planCancel => 'Cancelar';

  @override
  String get planSaving => 'Salvando…';

  @override
  String planEditedTargetGone(String name) {
    return '$name não está mais na lista';
  }

  @override
  String get planSave => 'Salvar';

  @override
  String planTargetAdded(String name, int count) {
    return '$name adicionado · $count na fila';
  }

  @override
  String get planAddToQueue => 'Adicionar à fila';

  @override
  String get planStarting => 'Iniciando…';

  @override
  String planStartAt(String time) {
    return 'Começar às $time';
  }

  @override
  String get planStartNow => 'Começar agora';

  @override
  String get planStartAtDark => 'Começar ao escurecer';

  @override
  String get planStoppedMeanwhile =>
      'Não começou: a Parada de emergência foi pressionada. Verifique a montagem e comece de novo.';

  @override
  String get planCreateAndStart => 'Criar e começar';

  @override
  String planTargetRemoved(String name) {
    return '$name removido';
  }

  @override
  String get planUndo => 'Desfazer';

  @override
  String planMoveTarget(String name) {
    return 'Mover $name';
  }

  @override
  String planRemoveFromQueue(String name) {
    return 'Remover $name da fila';
  }

  @override
  String get planRemove => 'Remover';

  @override
  String planQueueHeader(int count, String duration) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'alvos',
      one: 'alvo',
      zero: 'alvos',
    );
    return 'FILA · $count $_temp0 · $duration';
  }

  @override
  String get planOpenStorage => 'Abrir armazenamento';

  @override
  String get planNightDone => 'Noite concluída';

  @override
  String get planStoppedAtDawn => 'parada ao amanhecer';

  @override
  String get planStopped => 'parada';

  @override
  String get planFailed => 'falhou';

  @override
  String get planSomeStepsFailed =>
      'Algo falhou, então nem todo o plano rodou.';

  @override
  String get planNeverBegan =>
      'O setup não ficou livre a tempo, então o plano não começou.';

  @override
  String planStoppedAt(String step) {
    return 'Parou em: $step';
  }

  @override
  String get planNewPlan => 'Novo plano';

  @override
  String planImagingTarget(String name) {
    return 'FOTOGRAFANDO $name';
  }

  @override
  String get planMountStopped => 'Montagem parada';

  @override
  String planEndsLeft(String time, String duration) {
    return 'Termina às $time · faltam $duration';
  }

  @override
  String get planHintResume =>
      'Toque no obturador para retomar e recentralizar.';

  @override
  String get planResumeWithoutRecenter => 'Retomar sem recentralizar';

  @override
  String get planRecenterAndRefocus => 'Recentralizar e refocar';

  @override
  String get planHintPause => 'Toque no obturador para pausar agora.';

  @override
  String get planStopPlan => 'Parar a sessão…';

  @override
  String planStopPlanAsk(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Parar a sessão? Os $count quadros feitos são mantidos; a montagem continua rastreando.',
      one: 'Parar a sessão? O 1 quadro feito é mantido; a montagem continua rastreando.',
      zero: 'Parar a sessão? A montagem continua rastreando.',
    );
    return '$_temp0';
  }

  @override
  String get planStopPlanConfirm => 'Parar a sessão';

  @override
  String get planSkipTarget => 'Pular este alvo';

  @override
  String planSkipTargetAsk(String name) {
    return 'Pular $name? Os quadros feitos até agora são mantidos. A sessão segue com o próximo alvo, ou termina se este for o último.';
  }

  @override
  String get planSkipTargetConfirm => 'Pular';

  @override
  String get planActionSkipTarget => 'pular o alvo';

  @override
  String get skipTargetUnsupported =>
      'Este setup ainda não pula um alvo inteiro. Atualize o setup.';

  @override
  String get planVerifyPosition => 'Verificar posição';

  @override
  String get planVerifyingPosition => 'Fazendo uma imagem de 2 s…';

  @override
  String verifySolved(String position) {
    return 'Imagem resolvida: $position';
  }

  @override
  String get verifyNotSolved => 'A imagem não foi resolvida.';

  @override
  String verifyMountReports(String position) {
    return 'A montagem indica: $position';
  }

  @override
  String verifyAimedAt(String position) {
    return 'O movimento ia para: $position';
  }

  @override
  String verifyOffset(String position, String amount) {
    return '$position (diferença de $amount)';
  }

  @override
  String get verifyUnknown => 'posição desconhecida';

  @override
  String get planKeepImaging => 'Continuar fotografando';

  @override
  String get planAddTarget => 'Adicionar alvo';

  @override
  String planMagnitude(String value) {
    return 'mag $value';
  }

  @override
  String planAlreadyQueued(String name) {
    return '$name já está na fila.';
  }

  @override
  String get planRigUnreachable =>
      'Não foi possível falar com o setup. Verifique a conexão e tente de novo.';

  @override
  String get planActionCreate => 'criar o plano';

  @override
  String get planActionSaveEdit => 'salvar a edição';

  @override
  String get planActionPutBack => 'colocá-lo de volta';

  @override
  String get planActionEndFlats => 'adicionar os flats do fim da noite';

  @override
  String get planActionReorder => 'reordenar a fila';

  @override
  String get planActionRemove => 'removê-lo da fila';

  @override
  String get planActionSchedule => 'agendar o início';

  @override
  String get planActionStart => 'iniciar a captura';

  @override
  String get planActionPause => 'pausar';

  @override
  String get planActionResume => 'retomar';

  @override
  String get planActionStop => 'parar a sessão';

  @override
  String get planRunEnding =>
      'A sessão está terminando; este alvo não pode entrar nela. Para fotografar de novo, pare a sessão e depois comece um novo plano.';

  @override
  String get planQueueBusy =>
      'A fila ainda está sendo atualizada no setup. Tente de novo em instantes.';

  @override
  String get shellLanguage => 'Idioma';

  @override
  String get shellLanguageSystem => 'Sistema';

  @override
  String get settingsLanguageHint =>
      'Sistema segue este aparelho. Só neste aparelho, até fechar o Ara. Boa parte do visual Padrão ainda está só em inglês.';

  @override
  String get estopCompactStop => 'PARAR';

  @override
  String get estopCompactHold => 'SEGURE';

  @override
  String get estopCompactPressAgain => 'OUTRA\nVEZ';

  @override
  String get estopStopping => 'Parando…';

  @override
  String get estopHoldToConfirm => 'Segure para confirmar';

  @override
  String get estopPressAgain => 'Pressione de novo';

  @override
  String get estopLabel => 'Parada de emergência';

  @override
  String get estopPressAgainAnnouncement =>
      'Pressione de novo em até 3 segundos para parar tudo';

  @override
  String get estopConfirmTitle => 'Parar tudo agora?';

  @override
  String get estopConfirmBody =>
      'Isto aborta a sequência em andamento, para a montagem onde ela está, com o rastreamento desligado, para o rotador onde ele está, para a cúpula se ela estiver girando e a janela dela se estiver abrindo (uma janela que está fechando termina de fechar, e um teto também, se a montagem estiver estacionada; se não, o teto para), para o focalizador e a tampa do painel de flat onde eles estão (o que não tiver parada termina o movimento), aborta a exposição atual, para o foco da câmera de guiagem, a leitura de Bahtinov, o autofoco e o alinhamento polar, para a guiagem, e desliga a luz do painel de flat e a refrigeração da câmera. Não pode ser desfeito — a sequência não é retomada.';

  @override
  String get estopCancel => 'Cancelar';

  @override
  String get estopConfirm => 'PARADA DE EMERGÊNCIA';

  @override
  String get estopNoServer => 'Nenhum servidor conectado — nada para parar.';

  @override
  String estopFailed(String error) {
    return 'FALHA NA PARADA DE EMERGÊNCIA — $error Verifique seu setup manualmente.';
  }

  @override
  String estopNotReached(String rig) {
    return 'A parada não chegou a $rig: o Ara não está conectado.';
  }

  @override
  String get estopSendAgain => 'Enviar de novo';

  @override
  String get estopUnderWay => 'Parando a montagem e a câmera…';

  @override
  String get estopActionReach => 'contatar o setup';

  @override
  String get estopAlreadyRunning =>
      'Uma parada de emergência já está em andamento — nenhum segundo comando enviado.';

  @override
  String estopRunsAborted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sequências abortadas',
      one: '1 sequência abortada',
    );
    return '$_temp0';
  }

  @override
  String get estopNoSequence => 'nenhuma sequência em andamento';

  @override
  String get estopExposureAborted => 'exposição abortada';

  @override
  String get estopGuidingStopped => 'guiagem parada';

  @override
  String get estopMountStopped => 'montagem parada';

  @override
  String get estopFlatPanelOff => 'luz do painel de flat desligada';

  @override
  String get estopCoolerOff => 'refrigeração da câmera desligada';

  @override
  String get estopDomeStopped => 'cúpula parada';

  @override
  String get estopFocuserStopped => 'focalizador parado';

  @override
  String get estopFlatCoverStopped => 'tampa do painel de flat parada';

  @override
  String get estopDomeShutterCloses => 'janela da cúpula ainda fechando';

  @override
  String estopMissed(String time) {
    return 'Parada de emergência, $time: acionada enquanto este app estava sem conexão com o setup.';
  }

  @override
  String estopSummary(String parts) {
    return 'Parada de emergência executada: $parts.';
  }

  @override
  String estopCheckRig(String failures) {
    return 'VERIFIQUE O SETUP: $failures.';
  }

  @override
  String get estopFailAbortRuns =>
      'FALHA AO ABORTAR A SEQUÊNCIA (ela pode ainda estar rodando)';

  @override
  String get estopFailAbortExposure => 'FALHA AO ABORTAR A EXPOSIÇÃO';

  @override
  String get estopFailStopGuiding =>
      'A GUIAGEM PODE AINDA ESTAR ATIVA (falha ao parar)';

  @override
  String get estopFailStopMount =>
      'FALHA AO PARAR A MONTAGEM — verifique manualmente';

  @override
  String get estopFailRotator =>
      'FALHA AO PARAR O ROTADOR — ele pode ainda estar girando';

  @override
  String get estopFailFocuser =>
      'FALHA AO PARAR O FOCALIZADOR — ele pode ainda estar se movendo';

  @override
  String get estopFailFlatCover =>
      'FALHA AO PARAR A TAMPA DO PAINEL DE FLAT — ela pode ainda estar se movendo';

  @override
  String get estopFailDome =>
      'FALHA AO PARAR A CÚPULA — ela pode ainda estar se movendo';

  @override
  String get estopFailDomeShutterClose =>
      'A JANELA DA CÚPULA NÃO VOLTOU A FECHAR — ela pode estar aberta';

  @override
  String get estopFailDomeShutterUnknown =>
      'A JANELA DA CÚPULA PODE ESTAR ABERTA (a cúpula não informa)';

  @override
  String get estopFailRoofLeftOpen =>
      'O TETO PAROU NO MEIO DO CAMINHO: a montagem pode não estar estacionada. Feche o teto quando o telescópio estiver livre';

  @override
  String get estopFailFlatPanel => 'FALHA AO DESLIGAR A LUZ DO PAINEL DE FLAT';

  @override
  String get estopFailCooler =>
      'REFRIGERAÇÃO DA CÂMERA AINDA LIGADA (falha ao desligar)';

  @override
  String get estopFailGuideFocus =>
      'O LOOP DE FOCO DA CÂMERA DE GUIAGEM PODE AINDA ESTAR RODANDO (falha ao parar)';

  @override
  String get estopFailBahtinov =>
      'A LEITURA BAHTINOV PODE AINDA ESTAR RODANDO (falha ao parar)';

  @override
  String get estopFailAutofocus =>
      'O AUTOFOCO PODE AINDA ESTAR RODANDO (falha ao cancelar)';

  @override
  String get estopFailPolarAlign =>
      'O ALINHAMENTO POLAR PODE AINDA ESTAR RODANDO (falha ao parar)';

  @override
  String estopFailOther(String step) {
    return '$step FALHOU';
  }

  @override
  String get focusCardInFocus => 'Em foco';

  @override
  String focusCardInFocusHfr(String hfr) {
    return 'Em foco · HFR $hfr';
  }

  @override
  String get focusCardFailed => 'Foco automático falhou';

  @override
  String get focusCardCancelled => 'Cancelado';

  @override
  String get focusCardNotFocused => 'Ainda sem foco';

  @override
  String get focusCardFailedSeeLogs =>
      'O foco automático falhou — veja Suporte → Logs';

  @override
  String get focuserAutofocusing => 'Foco automático em andamento…';

  @override
  String focuserAutofocusingAt(int done, int total) {
    return 'Foco automático em andamento… ($done/$total)';
  }

  @override
  String get focuserAutofocusLostContact =>
      'Contato com o servidor perdido durante o foco automático — ele pode ainda estar em andamento. Verifique o painel do Focalizador.';

  @override
  String get focuserAutofocusLostTrack =>
      'O Ara perdeu a varredura de vista — o servidor pode ter reiniciado durante o foco automático. Verifique a posição do focalizador antes de fotografar.';

  @override
  String get focuserAutofocusComplete =>
      'Foco automático concluído — o focalizador está na melhor posição calculada.';

  @override
  String get focuserAutofocusFinished => 'O foco automático terminou.';

  @override
  String get focuserAutofocusConnect =>
      'Conecte um focalizador para executar o foco automático.';

  @override
  String focusCardBackAt(String position) {
    return 'O focalizador voltou para $position.';
  }

  @override
  String focusCardSmart(String shot, String total) {
    return 'Smart Focus — imagem $shot de $total';
  }

  @override
  String get focusCardCoarse => 'Buscando o foco aproximado…';

  @override
  String focusCardSweeping(String done, String total) {
    return 'Varrendo — ponto $done de $total';
  }

  @override
  String focusCardPass(String pass) {
    return '(passada $pass)';
  }

  @override
  String get focusCardFitting => 'Ajustando a curva…';

  @override
  String get focusCardMoving => 'Indo para o melhor foco…';

  @override
  String get focusCardConfirming => 'Confirmando o foco…';

  @override
  String get focusCardBacklash => 'Medindo a folga do focalizador…';

  @override
  String get focusCardRunning => 'Foco automático em andamento…';

  @override
  String focusCardInFocusAt(String position) {
    return 'Em foco em $position';
  }

  @override
  String focusCardTook(String duration) {
    return 'em $duration';
  }

  @override
  String focusCardFailedReason(String reason) {
    return 'Falhou: $reason';
  }

  @override
  String get focusCardSeeLogs => 'veja Suporte → Logs';

  @override
  String focusCardRestoredPosition(String position) {
    return 'focalizador de volta em $position';
  }

  @override
  String get focusFrameWaiting => 'A primeira imagem aparece aqui.';

  @override
  String get focusCardNoRunYet => 'Nenhum foco automático nesta sessão ainda.';

  @override
  String get filterDropdownLabel => 'Filtro';

  @override
  String get filterDropdownDidntMove =>
      'Não foi possível trocar o filtro - a roda não começou a se mover.';

  @override
  String filterDropdownNotASlot(String name) {
    return 'O filtro \'$name\' não é uma posição da roda conectada.';
  }

  @override
  String get filterDropdownBusy => 'Outra ação ainda está em andamento.';

  @override
  String get filterDropdownActionChange => 'trocar o filtro';

  @override
  String get polarHintOnTarget => 'No alvo';

  @override
  String get polarHintLower => 'Abaixar';

  @override
  String get polarHintRaise => 'Levantar';

  @override
  String get polarHintMoveWest => 'Mover para oeste';

  @override
  String get polarHintMoveEast => 'Mover para leste';

  @override
  String get polarHintAltitudeWorse =>
      'A altitude piorou depois desse giro — nesta montagem o parafuso de altitude move o eixo no sentido oposto. Volte-o além de onde você começou.';

  @override
  String get polarHintAzimuthWorse =>
      'O azimute piorou depois desse giro — nesta montagem o parafuso de azimute move o eixo no sentido oposto. Volte-o além de onde você começou.';

  @override
  String get guiderStateNotGuiding => 'Sem guiagem';

  @override
  String get guiderStateLooping => 'Em contínuo';

  @override
  String get guiderStateStarSelected => 'Estrela selecionada';

  @override
  String get guiderStateCalibrating => 'Calibrando';

  @override
  String get guiderStateGuiding => 'Guiando';

  @override
  String get guiderStateSettling => 'Estabilizando';

  @override
  String get guiderStatePaused => 'Pausado';

  @override
  String get guiderStateStarLost => 'Estrela perdida';

  @override
  String get guiderStateDithering => 'Fazendo dither';

  @override
  String get guiderStateAssistant => 'Assistente de guiagem';

  @override
  String get guiderStateUnknown => 'Desconhecido';

  @override
  String get guiderStateNotConnected => 'Não conectado';

  @override
  String get guiderStateCameraGone => 'Câmera de guiagem desconectada';

  @override
  String get guideCameraLostNotConnected =>
      'A câmera de guiagem está desconectada. Verifique o cabo USB e a alimentação dela.';

  @override
  String get guideCameraLostNoPictures =>
      'A câmera de guiagem parou de enviar imagens. Verifique o cabo USB e a alimentação dela.';

  @override
  String get guideCameraLostBridgeSilent =>
      'O AlpacaBridge não respondeu, por isso a câmera de guiagem foi perdida.';

  @override
  String get guideCameraLostKeepsDropping =>
      'A câmera de guiagem se desconecta repetidamente. Verifique o cabo USB, o hub e a alimentação.';

  @override
  String get guideCameraLostUnknown => 'A câmera de guiagem está desconectada.';

  @override
  String get guideCameraLostGoesOn =>
      'O Ara continua sozinho quando ela voltar.';

  @override
  String get guideCameraLostLiveViewWaits =>
      'A visualização ao vivo recomeça sozinha quando a câmera voltar.';

  @override
  String get guideCameraLostGuidingEnded =>
      'A guiagem parou. Quando a câmera voltar, inicie-a de novo manualmente, porque ela move a montagem.';

  @override
  String get guideCameraBackGuidingEnded =>
      'A guiagem parou quando a câmera de guiagem foi perdida. A câmera voltou: inicie a guiagem de novo quando quiser.';

  @override
  String get guiderCardUnreachable =>
      'Não foi possível falar com o guia. Verifique a conexão e tente de novo.';

  @override
  String get guiderCardNone => 'Nenhum guia configurado neste servidor.';

  @override
  String get guiderCardState => 'Estado';

  @override
  String get guiderCardProfile => 'Perfil';

  @override
  String guiderStateCalibrationStep(String direction, String step) {
    return '$direction passo $step';
  }

  @override
  String guiderStateCalibrationDistanceOf(String moved, String target) {
    return '$moved de $target px';
  }

  @override
  String guideFindStarFailed(String reason) {
    return 'Não foi possível encontrar uma estrela: $reason';
  }

  @override
  String errorCouldnt(String action) {
    return 'Não foi possível $action';
  }

  @override
  String get errorActionDefault => 'fazer isso';

  @override
  String errorNoAnswer(String device) {
    return 'seu setup não respondeu. Verifique se ele está ligado e na mesma rede que $device.';
  }

  @override
  String get thisDeviceMac => 'este Mac';

  @override
  String get thisDevicePc => 'este PC';

  @override
  String get thisDeviceComputer => 'este computador';

  @override
  String get thisDeviceAndroid => 'este dispositivo Android';

  @override
  String get thisDeviceApple => 'este iPhone ou iPad';

  @override
  String get errorTooSlow =>
      'seu setup demorou demais para responder. Ele pode estar ocupado; tente de novo em instantes.';

  @override
  String get errorUntrusted => 'a conexão não era confiável.';

  @override
  String get errorCancelled => 'a solicitação foi cancelada.';

  @override
  String get errorNotFound =>
      'seu setup não tem isso. Ele pode estar com uma versão mais antiga do Ara.';

  @override
  String get errorBusy => 'outra coisa está usando isso agora.';

  @override
  String get errorRefusedValues => 'seu setup recusou esses valores.';

  @override
  String get errorServer =>
      'seu setup teve um erro. Suporte → Logs tem os detalhes.';

  @override
  String get errorUnknown => 'Erro desconhecido';

  @override
  String get errorRefused => 'seu setup recusou a solicitação.';

  @override
  String get errorConnectionFailed =>
      'a conexão falhou. Verifique se o setup está acessível.';

  @override
  String get errorFile => 'um problema de arquivo atrapalhou';

  @override
  String get errorUnreadable =>
      'seu setup enviou algo que o Ara não entendeu. Ele pode estar com outra versão.';

  @override
  String focusCardWeakFit(String r2) {
    return 'O ajuste da curva foi fraco (R² $r2) — nuvem passando, um movimento durante a varredura ou sondas desiguais dos dois lados do V. O foco aqui vem do quadro medido, não do ajuste; rode de novo se o céu estabilizou.';
  }

  @override
  String focusCardWeakFitPlateau(String r2) {
    return 'O ajuste da curva foi fraco (R² $r2): as sondas das pontas ficaram num platô, então a varredura é mais larga que o V. Um passo menor colocaria mais sondas na rampa. O foco aqui vem do quadro medido, não do ajuste.';
  }

  @override
  String focusCardWeakFitPlateauAuto(String r2) {
    return 'O ajuste da curva foi fraco (R² $r2): as sondas das pontas ficaram num platô, então esta varredura foi mais larga que o V. Com o passo automático ligado, o Ara dimensiona a próxima varredura pela largura do V quando dá para medi-la, então rodar de novo deve pôr mais sondas na rampa. O foco aqui vem do quadro medido, não do ajuste.';
  }

  @override
  String get focusBestPosition => 'Melhor posição';

  @override
  String get focusStars => 'Estrelas';

  @override
  String get focusFitR2 => 'R² do ajuste';

  @override
  String focusFocuserAt(String position) {
    return 'Focalizador em $position';
  }

  @override
  String get focusMainTelescope => 'Telescópio principal';

  @override
  String get focusGuideCamera => 'Câmera de guiagem';

  @override
  String get focusMainThenGuide =>
      'Primeiro o telescópio principal, depois a câmera de guiagem.';

  @override
  String get focusMethodBahtinov => 'Máscara de Bahtinov';

  @override
  String get focusMethodLocked => 'Pare primeiro o foco em andamento';

  @override
  String get focusRunAutofocus => 'Executar foco automático';

  @override
  String get focusRunAgain => 'Executar de novo';

  @override
  String get focusStartAgain => 'Iniciar de novo';

  @override
  String get focusAutofocusSettings => 'Configurações do foco automático';

  @override
  String get focuserPanelAutofocusLink =>
      'Configurações do foco automático (Imaging → Autofocus)';

  @override
  String get focuserPanelTempComp => 'Compensação de temp.';

  @override
  String get focuserPanelSteps => 'Passos (±)';

  @override
  String focuserPanelRange(int min, int max) {
    return 'Faixa $min–$max';
  }

  @override
  String get focuserPanelRelative => 'Movimento relativo (− para dentro)';

  @override
  String get focuserPanelUseTempComp =>
      'Usar compensação de temperatura neste movimento';

  @override
  String get focuserPanelEnterTarget => 'Digite uma posição alvo.';

  @override
  String get focusAutofocusCancelled => 'O foco automático foi cancelado.';

  @override
  String get focusNothingMeasured => 'Nada medido';

  @override
  String get focusNothingMeasuredDetail =>
      'Nenhum ponto teve estrelas suficientes para o gráfico. Confira o céu e a exposição, aproxime o foco à mão e execute de novo.';

  @override
  String get focusNoRunYet => 'Nenhum foco automático ainda';

  @override
  String get focusNoRunYetDetail =>
      'Execute o foco automático para ver a curva em V, as estatísticas e o campo em foco.';

  @override
  String get focusNoRunYetConnect =>
      'Conecte um focalizador e execute o foco automático para ver a curva em V, as estatísticas e o campo em foco.';

  @override
  String get focusBadgeFocused => 'EM FOCO';

  @override
  String get focusBadgeProbe => 'MEDIÇÃO';

  @override
  String get focusBadgeLive => 'AO VIVO';

  @override
  String get liveViewFailed => 'Não foi possível iniciar o Live View';

  @override
  String get liveViewStopped => 'O Live View parou.';

  @override
  String get liveViewNoAnswer => 'Seu setup não responde.';

  @override
  String get liveViewStarting => 'Iniciando o Live View…';

  @override
  String liveViewError(String reason) {
    return 'Live View: $reason';
  }

  @override
  String get captureNoServer => 'Sem conexão com um servidor.';

  @override
  String get captureTimedOut => 'A captura não terminou a tempo.';

  @override
  String get viewerNoFrame => 'Nenhum quadro ainda';

  @override
  String get viewerNoFrameHint =>
      'Use Fazer um quadro para capturar ou inicie uma sequência na aba Sequência';

  @override
  String exposureExposing(String subject) {
    return 'Expondo · $subject';
  }

  @override
  String exposureDownloading(String subject) {
    return 'Baixando · $subject';
  }

  @override
  String get exposureReadingOut => 'Lendo o sensor…';

  @override
  String get exposureFocusProbe => 'Teste de foco';

  @override
  String get exposurePlateSolve => 'Plate solve';

  @override
  String get exposureSeconds => 'Exposição (s)';

  @override
  String get captureTakeOne => 'Fazer um quadro';

  @override
  String get captureBin => 'Bin';

  @override
  String get captureDownloading => 'Baixando o quadro…';

  @override
  String get captureReady => 'Quadro pronto';

  @override
  String captureExposing(String seconds, String percent) {
    return 'Expondo $seconds s… $percent%';
  }

  @override
  String captureLeft(String seconds) {
    return 'faltam ~$seconds s';
  }

  @override
  String captureReadyIn(String seconds) {
    return 'pronto em ~$seconds s';
  }

  @override
  String get captureWriting => 'Gravando o FITS e registrando…';

  @override
  String captureSoFar(String seconds) {
    return '$seconds s até agora';
  }

  @override
  String get focusBadgeLast => 'ÚLTIMO';

  @override
  String focusFrameAt(String position) {
    return 'em $position';
  }

  @override
  String focusFrameAtHfr(String position, String hfr) {
    return 'em $position · HFR $hfr';
  }

  @override
  String focusFrameNumber(String number) {
    return 'quadro $number';
  }

  @override
  String get focusNoFrameFromRun => 'Nenhum quadro desta execução.';

  @override
  String get focusLatestHfr => 'HFR mais recente';

  @override
  String get focusProbePosition => 'Posição do ponto';

  @override
  String get focusProgress => 'Progresso';

  @override
  String get focusHfrAtFocus => 'HFR no foco';

  @override
  String get focusHfrAtFocusPredicted => 'HFR no foco (previsto)';

  @override
  String get focusProbesKept => 'Pontos usados';

  @override
  String focusProbesKeptOf(int kept, int total) {
    return '$kept de $total';
  }

  @override
  String focusProbesKeptOfCoarse(int kept, int total, int coarse) {
    return '$kept de $total (+$coarse de foco aproximado)';
  }

  @override
  String get focusStepSizeMeasured => 'auto, pela última curva em V';

  @override
  String get focusStepSizeOptics =>
      'auto, pelo passo do focalizador e pela óptica';

  @override
  String get focusStepSizeDefault =>
      'auto, primeira varredura com o valor do perfil';

  @override
  String get focusStepSizeManual => 'manual';

  @override
  String get focusFit => 'Ajuste';

  @override
  String get focusFitParabolic => 'parabólico';

  @override
  String get focusFitHyperbolic => 'hiperbólico';

  @override
  String get focusFitCalibration => 'calibração';

  @override
  String get focusFitOutside => 'fora da varredura';

  @override
  String get focusPredictedHfr => 'HFR previsto';

  @override
  String get focusStartToFinal => 'Posição inicial → final';

  @override
  String get focusFocuserTemperature => 'Temperatura do focalizador';

  @override
  String get focusModeTrigger => 'Modo · acionamento';

  @override
  String get focusModeClassic => 'clássico';

  @override
  String get focusTriggerSequence => 'sequência';

  @override
  String get focusTriggerOffsets => 'calibração de offsets';

  @override
  String get focusDuration => 'Duração';

  @override
  String focusDurationMinutes(String minutes, String seconds) {
    return '$minutes min $seconds s';
  }

  @override
  String get focusStarted => 'Início';

  @override
  String get focusMeasuredStars => 'Estrelas medidas';

  @override
  String get focusToolManual => 'Focar à mão';

  @override
  String get focusToolOffsets => 'Offsets de filtro';

  @override
  String get focusToolsHeading => 'Ferramentas';

  @override
  String get focusToolManualStatus => 'Não iniciado';

  @override
  String focusToolOffsetsToMeasure(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count para medir',
      one: '1 para medir',
    );
    return '$_temp0';
  }

  @override
  String get focusToolOffsetsAllMeasured => 'Todos medidos';

  @override
  String get focusToolOffsetsNoWheel => 'Sem roda de filtros';

  @override
  String get focusBackToAutofocus => 'Voltar ao autofoco';

  @override
  String get bahtinovInFocusMaskOff => 'Em foco · sem máscara';

  @override
  String get bahtinovMaskOff => 'Sem máscara';

  @override
  String get bahtinovCameraError => 'Parado por um erro da câmera';

  @override
  String get bahtinovWaitingFirst => 'Aguardando o primeiro quadro';

  @override
  String bahtinovInFocusPx(String px) {
    return 'Em foco · $px px';
  }

  @override
  String bahtinovHintPx(String hint, String px) {
    return '$hint · $px px do foco';
  }

  @override
  String bahtinovStoppedLast(String px) {
    return 'Parado · último $px px do foco';
  }

  @override
  String get bahtinovFitMask => 'Coloque a máscara e toque em Iniciar';

  @override
  String get bahtinovFitMaskDetail =>
      'Coloque a máscara de Bahtinov na frente do telescópio e aponte para uma estrela brilhante. O Ara usa a estrela mais brilhante do quadro.';

  @override
  String get bahtinovWaiting => 'Aguardando';

  @override
  String get bahtinovWaitingDetail => 'O primeiro quadro está a caminho.';

  @override
  String get bahtinovNoStar => 'Sem estrela';

  @override
  String get bahtinovNoStarDetail =>
      'Aponte para uma estrela brilhante ou aumente a exposição.';

  @override
  String get bahtinovNearEdge => 'Estrela na borda';

  @override
  String get bahtinovNearEdgeDetail =>
      'Centralize a estrela para as espículas caberem no quadro.';

  @override
  String get bahtinovNoSpikes => 'Sem espículas';

  @override
  String get bahtinovNoSpikesDetail =>
      'Coloque a máscara na frente do telescópio. Muito fora de foco? Gire até a estrela diminuir e as espículas aparecerem.';

  @override
  String get bahtinovInFocus => 'Em foco';

  @override
  String bahtinovInFocusZoneDetail(String um) {
    return 'A espícula do meio está centrada, dentro da zona de foco de ±$um µm. Trave o focalizador e toque em Concluir.';
  }

  @override
  String get bahtinovInFocusDetail =>
      'A espícula do meio está centrada. Trave o focalizador e toque em Concluir.';

  @override
  String get bahtinovMakeMove => 'Faça um movimento';

  @override
  String get bahtinovMakeMoveDetail =>
      'Gire o focalizador um pouco para qualquer lado e observe o número.';

  @override
  String get bahtinovGoBack => 'Volte';

  @override
  String bahtinovPassedDetail(String size) {
    return 'Você passou do foco. Volte cerca de $size do último movimento.';
  }

  @override
  String get bahtinovKeepGoing => 'Continue';

  @override
  String bahtinovKeepGoingDetail(String size) {
    return 'Mesmo sentido — cerca de $size do último movimento de novo.';
  }

  @override
  String get bahtinovWrongWayDetail =>
      'Sentido errado — volte além de onde começou.';

  @override
  String get bahtinovMoveQuarter => 'um quarto';

  @override
  String get bahtinovMoveThird => 'um terço';

  @override
  String get bahtinovMoveHalf => 'metade';

  @override
  String get bahtinovMoveThreeQuarters => 'três quartos';

  @override
  String get bahtinovMoveSame => 'o mesmo';

  @override
  String get bahtinovMoveOneAndHalf => '1½×';

  @override
  String get bahtinovMoveTwice => 'o dobro';

  @override
  String get bahtinovMoveSeveral => 'várias vezes';

  @override
  String get bahtinovPxFromFocus => 'px do foco';

  @override
  String get bahtinovTapStar => 'Toque em uma estrela para ampliá-la';

  @override
  String get bahtinovWholeFrame => 'Quadro inteiro';

  @override
  String get bahtinovZoom => 'Zoom';

  @override
  String get bahtinovFinish => 'Concluir';

  @override
  String get bahtinovMaskQuestion => 'Tire a máscara de Bahtinov';

  @override
  String get bahtinovMaskQuestionDetail =>
      'Tire a máscara da frente do telescópio antes de fotografar. Se ficar, ela põe espículas em todas as estrelas e rouba luz.';

  @override
  String get bahtinovNotYet => 'Ainda não';

  @override
  String get bahtinovMaskRemoved => 'Máscara retirada';

  @override
  String get bahtinovRemoveMask => 'Retire a máscara de Bahtinov';

  @override
  String get bahtinovManualFocuser => 'Focalizador manual';

  @override
  String bahtinovFrameLength(String exposure) {
    return 'quadros de $exposure';
  }

  @override
  String get bahtinovAutofocusRunning =>
      'O foco automático está usando a câmera. Espere terminar ou cancele em Foco automático.';

  @override
  String get bahtinovFinishedInFocus =>
      'Focado com a máscara de Bahtinov, já sem a máscara. Trave o focalizador.';

  @override
  String get bahtinovFinishedNotInFocus =>
      'A máscara foi retirada. A leitura não chegou à zona de foco — inicie de novo para conferir o foco.';

  @override
  String bahtinovZoneNoOptics(String px) {
    return 'Até você definir a óptica (Configurações → Imaging → Optics), em foco quer dizer a até $px px.';
  }

  @override
  String get bahtinovStartDetail =>
      'Coloque a máscara de Bahtinov na frente do telescópio e aponte para uma estrela brilhante. O Ara usa a estrela mais brilhante do quadro e mostra a que distância a espícula do meio está do centro do X.';

  @override
  String bahtinovPeakAdu(String peak) {
    return 'pico $peak';
  }

  @override
  String get bahtinovSpikeOffset => 'DESVIO DA ESPÍCULA';

  @override
  String bahtinovUmFromFocus(String um) {
    return '≈ $um µm do foco';
  }

  @override
  String get bahtinovBest => 'Melhor';

  @override
  String get bahtinovZone => 'Zona';

  @override
  String get bahtinovFrameWaiting => 'Aguardando o primeiro quadro…';

  @override
  String get bahtinovXSpikes => 'Espículas do X';

  @override
  String get bahtinovCenterSpike => 'Espícula do meio';

  @override
  String get bahtinovTrendEmpty =>
      'O gráfico do desvio aparece depois dos primeiros quadros medidos.';

  @override
  String get bahtinovTrendOffset => 'desvio (px)';

  @override
  String get bahtinovTrendFrames =>
      'quadros · faixa verde = zona de foco crítico';

  @override
  String get bahtinovExposure => 'Exposição';

  @override
  String get focusStartBahtinov => 'Iniciar a leitura de Bahtinov';

  @override
  String get focusStopBahtinov => 'Parar a leitura de Bahtinov';

  @override
  String get focusTapShutter =>
      'Toque no obturador para iniciar o foco automático';

  @override
  String get focusTapShutterBahtinov =>
      'Toque no obturador para iniciar a leitura de Bahtinov';

  @override
  String get focusTapShutterOffsets =>
      'Toque no obturador para calibrar os offsets de foco';

  @override
  String get focusTapShutterGuide =>
      'Toque no obturador para iniciar o foco ao vivo da câmera de guiagem';

  @override
  String focusWeakFitShort(String r2) {
    return 'Ajuste da curva fraco (R² $r2): rode de novo se o céu estabilizou.';
  }

  @override
  String get guideFocusStarting => 'Iniciando…';

  @override
  String get guideFocusNoStarsMeasured => 'Ao vivo · nenhuma estrela medida';

  @override
  String guideFocusLive(String hfr) {
    return 'Ao vivo · HFR $hfr';
  }

  @override
  String guideFocusLiveInFocus(String hfr) {
    return 'Ao vivo · HFR $hfr — em foco';
  }

  @override
  String guideFocusLiveBest(String hfr) {
    return 'Ao vivo · HFR $hfr — o melhor até agora';
  }

  @override
  String get guideFocusStoppedError => 'Parado por um erro';

  @override
  String get guideFocusHeld => 'Em foco — mantido, parado';

  @override
  String guideFocusHeldBest(String hfr) {
    return 'Em foco — mantido, parado · melhor HFR $hfr';
  }

  @override
  String guideFocusInFocusBest(String hfr) {
    return 'Em foco · melhor HFR $hfr';
  }

  @override
  String get guideFocusStopped => 'Parado';

  @override
  String guideFocusStoppedBest(String hfr) {
    return 'Parado · melhor HFR $hfr';
  }

  @override
  String get guideFocusWaitingMain => 'Aguardando o telescópio principal';

  @override
  String get guideFocusNotReady => 'Não está pronto';

  @override
  String get guideFocusReady => 'Pronto para focar';

  @override
  String get guideFocusConnectGuider =>
      'Conecte o guia primeiro — os quadros vêm por ele.';

  @override
  String get guideFocusStopGuider =>
      'Pare o guia primeiro; ele usa a câmera enquanto faz loop, guia, calibra ou está pausado.';

  @override
  String get guideFocusNoStars => 'Sem estrelas';

  @override
  String get guideFocusNoStarsDetail =>
      'Aponte para um campo de estrelas ou aumente a exposição. Muito fora de foco? Faça movimentos grandes até as estrelas aparecerem.';

  @override
  String get guideFocusBigMoves => 'movimentos grandes';

  @override
  String get guideFocusSmallMoves => 'movimentos pequenos';

  @override
  String guideFocusInFocusDetail(String target) {
    return 'As estrelas estão tão finas quanto esta câmera resolve (em foco ≤ $target px). Trave o focalizador.';
  }

  @override
  String get guideFocusSharpest => 'O mais nítido até agora';

  @override
  String get guideFocusSharpestDetail =>
      'Fique aqui, ou mexa um pouquinho para qualquer lado para confirmar.';

  @override
  String guideFocusMakeMoveDetail(String size) {
    return 'Para dentro ou para fora, $size — e veja para onde o número vai.';
  }

  @override
  String guideFocusKeepGoingDetail(String size) {
    return 'Mesmo sentido do último movimento — $size.';
  }

  @override
  String guideFocusGoBackDetail(String size) {
    return 'O sentido contrário ao último movimento — $size.';
  }

  @override
  String get guideFocusHolding => 'Parado no lugar';

  @override
  String get guideFocusHoldingFar =>
      'Ainda bem fora de foco — faça um movimento maior e observe o número.';

  @override
  String get guideFocusHoldingNear =>
      'Tente um movimento pequeno para qualquer lado.';

  @override
  String get focusGuide => 'Guia';

  @override
  String get focusGuideScope =>
      'Luneta guia: gire o focalizador, ou deslize a câmera no tubo, em movimentos pequenos e veja o número cair.';

  @override
  String get focusGuideOag =>
      'Guia fora do eixo: compartilha o foco do telescópio principal. Gire o focalizador helicoidal do OAG em movimentos pequenos e veja o número cair.';

  @override
  String get focusGuideMainFirst =>
      'Foque o telescópio principal primeiro: um guia fora do eixo vê o mesmo plano focal, então o HFR dele só vale depois que o principal estiver em foco.';

  @override
  String get focusAlreadyInFocus => 'Já está em foco';

  @override
  String get guideFocusStart => 'Iniciar foco ao vivo';

  @override
  String get guideFocusScope =>
      'Luneta guia — deslize a câmera no tubo, ou gire o focalizador, em movimentos pequenos e veja o número cair.';

  @override
  String get guideFocusOag =>
      'Guia fora do eixo — compartilha o foco do telescópio principal. Gire o focalizador helicoidal do OAG em movimentos pequenos e veja o número cair.';

  @override
  String get guideFocusMainFirst =>
      'Foque o telescópio principal primeiro — um guia fora do eixo vê o mesmo plano focal, então o HFR dele só vale depois que o principal estiver em foco.';

  @override
  String get guideFocusAssistant => 'Assistente de Guiagem…';

  @override
  String get guideFocusNoneYet => 'Nenhum foco ao vivo ainda';

  @override
  String get guideFocusNoneYetDetail =>
      'Inicie o foco ao vivo para ver a câmera de guiagem, o HFR e o gráfico enquanto você gira o focalizador.';

  @override
  String get guideFocusFrameWaiting =>
      'Aguardando o primeiro quadro de guiagem…';

  @override
  String guideFocusBestSoFar(String hfr) {
    return 'px · melhor até agora $hfr';
  }

  @override
  String focusInFocusWithin(String limit) {
    return 'em foco ≤ $limit';
  }

  @override
  String get focusPeak => 'Pico';

  @override
  String get focusFrames => 'Quadros';

  @override
  String get focusStartGuide => 'Iniciar o foco ao vivo da câmera de guiagem';

  @override
  String get focusStopGuide => 'Parar o foco ao vivo da câmera de guiagem';

  @override
  String get previewGuideLoopStart => 'Repetir os quadros da câmera de guiagem';

  @override
  String get previewGuideLoopStop => 'Parar os quadros da câmera de guiagem';

  @override
  String get focusScopeMain => 'Principal';

  @override
  String get focusScopeGuide => 'Guia';

  @override
  String get preflightNextFocus => 'Próximo: Foco';

  @override
  String get preflightNextPolarAlign => 'Próximo: Alinhamento polar';

  @override
  String get preflightStartImaging => 'Iniciar a captura';

  @override
  String get preflightImagingStartsAfter =>
      'A captura começa depois do foco e do alinhamento polar.';

  @override
  String get preflightDoneStartImaging => 'Pronto · Iniciar a captura';

  @override
  String get shellGuideFocalLength => 'Distância focal da luneta guia';

  @override
  String get shellGuidePixelSize => 'Pixel da câmera de guiagem';

  @override
  String get shellMainSensor => 'Sensor da câmera principal';

  @override
  String get shellMainPixelSize => 'Pixel da câmera principal';

  @override
  String get shellFromMainCamera =>
      'Preenchido quando a câmera principal conecta';

  @override
  String get searchWordsGuideScope =>
      'luneta guia guiagem câmera pixel distância focal polar guide scope';

  @override
  String get shellModeGuide => 'Guia';

  @override
  String get preflightGuidingWithImaging =>
      'A guiagem começa sozinha quando a captura começar.';

  @override
  String get preflightNextGuide => 'Próximo: Guiagem';

  @override
  String get guideStart => 'Iniciar guiagem';

  @override
  String get guideStop => 'Parar guiagem';

  @override
  String get guideActionStart => 'iniciar a guiagem';

  @override
  String get guideTapShutter =>
      'Toque no obturador para iniciar a guiagem. Ele calibra antes, quando preciso.';

  @override
  String get guideTapShutterShort =>
      'Toque no obturador para iniciar a guiagem';

  @override
  String get guideConnectFirst =>
      'Conecte a Câmera (guiagem) em Ajustes › Dispositivos.';

  @override
  String get deviceGuiderCamera => 'Câmera (guiagem)';

  @override
  String get shellNoDevices => 'Nenhum dispositivo conectado';

  @override
  String get guideStarting => 'Iniciando…';

  @override
  String get guideStopping => 'Parando…';

  @override
  String guideStopRefused(String state) {
    return 'O guia não parou: continua $state. Tente Parar de novo.';
  }

  @override
  String guideStartFailed(String reason) {
    return 'A guiagem não começou: $reason.';
  }

  @override
  String get guideStartFailedNoReason =>
      'A guiagem não começou. Veja o log do guia para saber por quê.';

  @override
  String get guideAggressiveness => 'Agressividade';

  @override
  String get guideAxisRa => 'AR';

  @override
  String get guideAxisDec => 'Dec';

  @override
  String get guideRaAggressiveness => 'Agressividade em AR';

  @override
  String get guideDecAggressiveness => 'Agressividade em Dec';

  @override
  String get guidingStripGuide => 'Guiar';

  @override
  String guidingStripGuideFailed(String reason) {
    return 'Não foi possível iniciar a guiagem: $reason';
  }

  @override
  String get guideTabGuide => 'Guiar';

  @override
  String get guideTabTuning => 'Ajustes';

  @override
  String get guideTabTools => 'Ferramentas';

  @override
  String get guideMinimumMove => 'Movimento mínimo · vai para o Guia agora';

  @override
  String get guideSettle => 'Estabilizar após cada dither';

  @override
  String get guideSettleWithin => 'Dentro de';

  @override
  String get guideSettleFor => 'Por';

  @override
  String get guideSettleGiveUp => 'Desistir após';

  @override
  String get guideRecalibrateNow => 'Recalibrar agora';

  @override
  String get guideRunAssistant => 'Executar o Assistente de Guiagem';

  @override
  String get guideStopAssistant => 'Parar o Assistente de Guiagem';

  @override
  String guideAssistantApply(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Aplicar $count sugestões',
      one: 'Aplicar 1 sugestão',
      zero: 'Aplicar 0 sugestões',
    );
    return '$_temp0';
  }

  @override
  String get guideStopPlanFirst => 'Pare o plano para usar estas opções.';

  @override
  String get guideStopGuidingFirst => 'Pare a guiagem para usar estas opções.';

  @override
  String get guideTabsGroup => 'Página do Guia';

  @override
  String get guideMinimumMoveName => 'Movimento mínimo';

  @override
  String get guideStopLoopFirst => 'Pare o loop de guiagem para recalibrar.';

  @override
  String get guideAssistantCalibrateFirst =>
      'Calibre primeiro: toque em Recalibrar e depois execute o Assistente de Guiagem.';

  @override
  String get guideAssistantNoStar =>
      'O Guia não encontrou estrela para medir. Verifique a câmera de guiagem e tente de novo.';

  @override
  String get focusNudgePlanRunning => 'Pare o plano para mover o focalizador.';

  @override
  String get focusNudgeAutofocusRunning =>
      'O autofoco está usando o focalizador. Espere terminar ou cancele.';

  @override
  String get guideAssistantFailedNoReason => 'o Guia não informou o motivo';

  @override
  String get guideToolRecalibrate => 'Recalibrar';

  @override
  String get guideToolCalibration => 'Calibração';

  @override
  String get guideToolCalibrationWhat =>
      'Mede de novo como a montagem move a estrela de guiagem. Refaça depois de girar a câmera ou de mover-se muito em Dec.';

  @override
  String guideToolCalibratedAt(String dec) {
    return 'Calibrado em Dec $dec';
  }

  @override
  String get guideToolCalibrated => 'Calibrado';

  @override
  String get guideToolNotCalibrated =>
      'Sem calibração. A próxima partida calibra primeiro.';

  @override
  String get guideToolAssistant => 'Assistente de Guiagem';

  @override
  String get guideToolAssistantWhat =>
      'Observa a deriva da estrela com a guiagem desligada e sugere ajustes para esta montagem e este céu.';

  @override
  String get guideToolRun => 'Executar';

  @override
  String get guideToolRunAgain => 'Executar de novo';

  @override
  String get guideToolStop => 'Parar';

  @override
  String get guideToolNotRun => 'Ainda não executado';

  @override
  String get guideToolMeasuring => 'Medindo a deriva…';

  @override
  String get guideCalibrationWaiting => 'Aguardando o primeiro passo…';

  @override
  String guideCalibrationPlot(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Gráfico de calibração, $count passos',
      one: 'Gráfico de calibração, 1 passo',
      zero: 'Gráfico de calibração, 0 passos',
    );
    return '$_temp0';
  }

  @override
  String get guideCalibrationKeyRa => 'AR (O/L)';

  @override
  String get guideCalibrationKeyDec => 'Dec (N/S)';

  @override
  String guideAssistantLeft(String time) {
    return 'faltam $time';
  }

  @override
  String guideToolDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Pronto. $count sugestões para aplicar.',
      one: 'Pronto. 1 sugestão para aplicar.',
      zero: 'Pronto. Nada a aplicar.',
    );
    return '$_temp0';
  }

  @override
  String get guideTipFocusGuideCamera =>
      'A câmera de guiagem parece fora de foco: ajuste o foco da luneta guia para estrelas menores.';

  @override
  String get guideTipBrighterStar =>
      'A estrela de guiagem estava fraca: escolha uma estrela mais brilhante ou use uma exposição de guiagem mais longa.';

  @override
  String get guideTipPolarAlign =>
      'O alinhamento polar pode melhorar: rode o Alinhamento Polar para uma guiagem mais estável.';

  @override
  String guideTipPolarAlignMeasured(String measured) {
    return 'A guiagem mediu um erro polar de $measured: rode o Alinhamento Polar para uma guiagem mais estável.';
  }

  @override
  String guideTipPolarAlignMuchMore(String measured, String align) {
    return 'A guiagem mediu um erro polar de $measured, mas o Alinhamento Polar disse $align. Verifique se a luneta guia, a câmera e os cabos delas estão firmes e rode o Alinhamento Polar de novo.';
  }

  @override
  String guideTipPolarAtLeast(String value) {
    return 'pelo menos $value';
  }

  @override
  String guideTipPolarAbout(String value) {
    return 'cerca de $value';
  }

  @override
  String get guideTipRecalibrate =>
      'A última calibração do guia teve um problema: recalibre o guia.';

  @override
  String get guideTipBinGuideCamera =>
      'Os pixels da câmera de guiagem são muito pequenos para esta luneta guia: experimente usar binning na câmera de guiagem.';

  @override
  String guideToolFailed(String reason) {
    return 'Última execução falhou: $reason';
  }

  @override
  String get guideToolCalibrateFirst =>
      'Calibre primeiro: ele precisa de uma calibração como referência.';

  @override
  String get guideSuggestExposure => 'Exposição de guiagem';

  @override
  String get guideSuggestMinMoveRa => 'Movimento mínimo em AR';

  @override
  String get guideSuggestMinMoveDec => 'Movimento mínimo em Dec';

  @override
  String get guideSuggestDecBacklash => 'Compensação de folga em Dec';

  @override
  String get guideSuggestDecAlgorithm => 'Algoritmo de Dec';

  @override
  String get focusNudgeIn => 'Mover para dentro';

  @override
  String get focusNudgeOut => 'Mover para fora';

  @override
  String get focusNudgeStop => 'Parar';

  @override
  String focusNudgeSteps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count passos',
      one: '1 passo',
    );
    return '$_temp0';
  }

  @override
  String get focusMoveFailed => 'Não foi possível mover o focalizador';

  @override
  String get focusCalibrationSection => 'Calibração';

  @override
  String get focusCalibrationReset => 'Redefinir a calibração de foco';

  @override
  String get focusCalibrationResetHint =>
      'O próximo autofoco faz uma varredura completa e calibra de novo.';

  @override
  String get focusCalibrationResetAsk => 'Redefinir a calibração de foco?';

  @override
  String get focusCalibrationResetCancel => 'Manter';

  @override
  String get focusCalibrationResetConfirm => 'Redefinir';

  @override
  String get focusCalibrationResetDone => 'Calibração de foco redefinida.';

  @override
  String get focusCalibrationResetAction => 'redefinir a calibração de foco';

  @override
  String get guideDecMode => 'Modo de guiagem em Dec';

  @override
  String get guideDecAuto => 'Auto';

  @override
  String get guideDecNorth => 'Norte';

  @override
  String get guideDecSouth => 'Sul';

  @override
  String get guideExposureOwn => 'O do guia';

  @override
  String get focusNeedsFocuser =>
      'Conecte um focalizador para o foco automático, ou foque à mão no Manual.';

  @override
  String get shellMainCameraBusy =>
      'A câmera principal está ocupada: espere o quadro terminar, ou pare-o.';

  @override
  String get albumTitle => 'Álbum do Céu';

  @override
  String get albumBookMessier => 'Messier';

  @override
  String get albumBookCaldwell => 'Caldwell';

  @override
  String get albumBookRcw => 'RCW';

  @override
  String get albumBookNgc => 'NGC';

  @override
  String get albumBookIc => 'IC';

  @override
  String get albumBookSharpless => 'Sharpless (Sh2)';

  @override
  String get dsoTypeGalaxy => 'Galáxia';

  @override
  String get dsoTypeGalaxyPair => 'Par de galáxias';

  @override
  String get dsoTypeGalaxyTriplet => 'Trio de galáxias';

  @override
  String get dsoTypeGalaxyGroup => 'Grupo de galáxias';

  @override
  String get dsoTypeNebula => 'Nebulosa';

  @override
  String get dsoTypeEmissionNebula => 'Nebulosa de emissão';

  @override
  String get dsoTypeReflectionNebula => 'Nebulosa de reflexão';

  @override
  String get dsoTypePlanetaryNebula => 'Nebulosa planetária';

  @override
  String get dsoTypeSupernovaRemnant => 'Remanescente de supernova';

  @override
  String get dsoTypeCluster => 'Aglomerado';

  @override
  String get dsoTypeOpenCluster => 'Aglomerado aberto';

  @override
  String get dsoTypeGlobularCluster => 'Aglomerado globular';

  @override
  String get dsoTypeClusterNebula => 'Aglomerado + nebulosa';

  @override
  String get dsoTypeObject => 'Objeto';

  @override
  String get albumCatalogs => 'Catálogos';

  @override
  String albumBookCount(String book, int collected) {
    return '$book · $collected';
  }

  @override
  String albumCollected(int collected, int total) {
    return '$collected / $total coletados';
  }

  @override
  String get albumTierBronze => 'Bronze';

  @override
  String get albumTierSilver => 'Prata';

  @override
  String get albumTierGold => 'Ouro';

  @override
  String albumTierCount(String tier, int count) {
    return '$tier $count';
  }

  @override
  String get albumEmpty => 'Fotografe um alvo para coletar seu primeiro cartão';

  @override
  String albumShelfTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count cartões faltando bem posicionados esta noite',
      one: '1 cartão faltando bem posicionado esta noite',
    );
    return '$_temp0';
  }

  @override
  String get albumNotCollected => 'Ainda não coletado';

  @override
  String albumSetNumber(int number, int total) {
    return '$number / $total';
  }

  @override
  String get albumNight => 'Noite';

  @override
  String get albumLights => 'Quadros';

  @override
  String get albumSub => 'Sub';

  @override
  String get albumHours => 'Horas';

  @override
  String albumNightsTotal(int nights) {
    String _temp0 = intl.Intl.pluralLogic(
      nights,
      locale: localeName,
      other: '$nights noites',
      one: '1 noite',
    );
    return 'Total · $_temp0';
  }

  @override
  String get albumDidYouKnow => 'Você sabia?';

  @override
  String albumArtCredit(String credit) {
    return 'Arte (recortada): $credit';
  }

  @override
  String get albumArtCreditOpenFailed =>
      'Não foi possível abrir a página da licença';

  @override
  String get shellAlbum => 'Álbum do Céu';

  @override
  String get albumImageThis => 'Fotografar este alvo';

  @override
  String get albumAddTime => 'Adicionar mais tempo';

  @override
  String albumLoadFailed(String reason) {
    return 'Não foi possível carregar o álbum: $reason';
  }

  @override
  String get albumNoServer => 'Conecte-se a um setup para preencher o álbum';

  @override
  String albumCardSemantics(String label, String name, String state) {
    return '$label $name, $state';
  }

  @override
  String get albumFilterAll => 'Todos';

  @override
  String get albumFilterCollected => 'Coletados';

  @override
  String get albumFilterMissing => 'Faltando';

  @override
  String albumNewCards(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count cartas novas',
      one: '1 carta nova',
    );
    return '$_temp0';
  }

  @override
  String albumTiersUp(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count níveis acima',
      one: '1 nível acima',
    );
    return '$_temp0';
  }

  @override
  String get albumCardNew => 'nova';

  @override
  String get albumCardTierUp => 'subiu de nível';

  @override
  String albumSinceLastVisit(String changes) {
    return '$changes desde a última visita';
  }

  @override
  String get wizardGuideCameraIsMainCamera =>
      'A câmera principal não pode ser também a câmera de guiagem. A guiagem precisa de uma câmera de guiagem separada, porque dois programas no mesmo sensor quebram a guiagem. Escolha outra câmera ou selecione Nenhuma.';

  @override
  String get guiderNoCameraWarning =>
      'Nenhuma câmera de guiagem escolhida. Um guia novo não tem câmera própria; por isso, a guiagem, o foco da câmera de guiagem e o alinhamento polar falham até você escolher uma. Escolha \"Nenhuma\" (\"None\") se este setup não tem câmera de guiagem.';

  @override
  String get wizardDarksSkippedPushFailed =>
      'Biblioteca de darks não iniciada: o guia não aceitou o novo perfil. Crie-a no painel do Guia depois que o envio do perfil funcionar.';

  @override
  String get shellStorageSavedTo => 'Os quadros são salvos em';

  @override
  String get shellStorageInternal => 'Armazenamento interno';

  @override
  String shellStorageFreeOf(String free, String total) {
    return '$free livres de $total';
  }

  @override
  String get shellStorageNotPlugged =>
      'Nenhum disco conectado. Não é possível salvar os quadros.';

  @override
  String get shellStorageUnreadable =>
      'Não foi possível ler o armazenamento do setup. Não é possível salvar os quadros.';

  @override
  String get shellStorageFull =>
      'O disco está cheio. Não é possível salvar os quadros.';

  @override
  String get shellStorageChoose => 'Escolher disco';

  @override
  String get shellStorageEject => 'Ejetar';

  @override
  String get shellStorageCheck => 'Verificar disco';

  @override
  String get searchSettingStorage => 'Armazenamento';

  @override
  String get searchWordsStorage =>
      'disco hd ssd quadros salvar espaço ejetar usb';

  @override
  String get coolingFan => 'Ventoinha de refrigeração';

  @override
  String get coolingFanNone => 'Nenhuma';

  @override
  String get coolingFanNotConnected => 'Ventoinha escolhida (não conectada)';

  @override
  String get coolingFanChosenNote =>
      'Esta ventoinha liga com a refrigeração e não pode ser desligada enquanto a câmera estiver refrigerando.';

  @override
  String get coolingFanNoneNote =>
      'Nenhuma ventoinha foi escolhida, então o Ara não aciona uma ventoinha com a refrigeração.';

  @override
  String get coolingFanCouldntSave =>
      'Não foi possível salvar a ventoinha de refrigeração';

  @override
  String get coolingFanAsk =>
      'Escolha a ventoinha de refrigeração da sua câmera para que ela funcione com a refrigeração.';

  @override
  String get coolingFanAskFullUi =>
      'Escolha a ventoinha de refrigeração da sua câmera em Ajustes › Câmera para que ela funcione com a refrigeração.';

  @override
  String get cameraPanelSensorType => 'Tipo de sensor';

  @override
  String cameraPanelColor(String pattern) {
    return 'Colorido ($pattern)';
  }

  @override
  String get cameraPanelMono => 'Mono';

  @override
  String get cameraPanelGainRange => 'Faixa de ganho';

  @override
  String get cameraPanelOffsetRange => 'Faixa de offset';

  @override
  String get cameraPanelMaxBinning => 'Binning máximo';

  @override
  String get cameraPanelReadoutMode => 'Modo de leitura';

  @override
  String get coolerNotSupported => 'Não tem refrigeração';

  @override
  String get coolerTargetHeader => 'Alvo da refrigeração';

  @override
  String get coolerTargetLabel => 'Temperatura alvo (°C)';

  @override
  String get coolerCustom => 'Outra (°C)';

  @override
  String get coolerSet => 'Definir';

  @override
  String get coolerHeader => 'Refrigeração';

  @override
  String get coolerPower => 'Potência da refrigeração';

  @override
  String get coolerCoolingTo => 'Resfriando até';

  @override
  String get coolerEnterTarget => 'Digite uma temperatura alvo.';

  @override
  String get coolingFanNeeded =>
      'Ventoinha de refrigeração (necessária ao refrigerar)';

  @override
  String get coolingFanBusy => 'Outra ação no switch está em andamento.';

  @override
  String get coolingFanChoose => 'Escolher';

  @override
  String get coolingFanNotNow => 'Agora não';

  @override
  String get planFlats => 'Flats';

  @override
  String get planFlatsNone => 'Nenhum';

  @override
  String get shellStorageReading => 'Verificando o disco…';

  @override
  String get shellStorageUnknownDisk => 'Disco desconhecido';

  @override
  String get storageDiskChooseTitle => 'Escolha um disco para os seus quadros';

  @override
  String get storageDiskRescan => 'Procurar de novo';

  @override
  String get storageDiskUse => 'Usar disco';

  @override
  String get storageDiskEraseUse => 'Apagar e usar disco';

  @override
  String get storageDiskNoneFound =>
      'Nenhum disco externo encontrado.\n\nConecte um pen drive ou SSD ao servidor e toque em Procurar de novo.';

  @override
  String get storageDiskInUse => 'Em uso';

  @override
  String get storageDiskEraseChange => 'Apagar e mudar o formato';

  @override
  String storageDiskEraseChangeNote(String fileSystem) {
    return 'Este disco já funciona para salvar quadros ($fileSystem). Ative somente para reformatá-lo: tudo o que estiver nele será perdido.';
  }

  @override
  String get storageDiskMustErase => 'Este disco precisa ser apagado';

  @override
  String get storageDiskMustEraseNote =>
      'O ARA salva quadros em um formato que este disco não usa, então ele precisa ser apagado primeiro. Tudo o que estiver nele será perdido.';

  @override
  String get storageDiskExfat => 'exFAT — leve o disco com você';

  @override
  String get storageDiskExfatNote =>
      'Conecta direto no Windows e no Mac em casa. Depois de uma queda de energia, use Verificar disco.';

  @override
  String get storageDiskExt4 => 'ext4 — o disco fica no setup';

  @override
  String get storageDiskExt4Note =>
      'Com journaling (se recupera sozinho após quedas de energia). Legível em computadores Linux; Windows e Mac não leem este formato, e os quadros chegam a eles pelo espelho de backup.';

  @override
  String storageDiskTypeLabel(String label) {
    return 'Digite “$label” para confirmar:';
  }

  @override
  String get storageDiskTypeErase =>
      'Este disco não tem rótulo. Digite ERASE para confirmar:';

  @override
  String get storageDiskErasing => 'Apagando e conectando o disco…';

  @override
  String get storageDiskConnecting => 'Conectando o disco…';

  @override
  String storageDiskNowUsed(String name) {
    return '$name agora é usado para os quadros.';
  }

  @override
  String get storageDiskReadAction => 'ler os discos do servidor';

  @override
  String get storageConfigureNotExt4 =>
      'Este disco precisa ser apagado antes que o ARA possa usá-lo.';

  @override
  String get storageConfigureLabelMismatch =>
      'O disco mudou desde que a lista foi carregada. Procure de novo e tente outra vez.';

  @override
  String get storageConfigurePreviousBusy =>
      'O disco onde os quadros são salvos agora está em uso, então o ARA não consegue trocá-lo. Feche o que estiver lendo esse disco e tente de novo.';

  @override
  String get storageConfigureBusy =>
      'O disco está em uso. Feche o que estiver lendo esse disco e tente de novo.';

  @override
  String get storageConfigureSystemDisk =>
      'Esse disco contém o sistema operacional do servidor e não pode ser usado.';

  @override
  String get storageConfigureDisconnected =>
      'O disco foi desconectado. Conecte-o de novo e procure outra vez.';

  @override
  String get storageConfigureHelperMissing =>
      'Falta parte da instalação do servidor. Reinstale o openastroara-server.';

  @override
  String get storageConfigureMkfsFailed =>
      'Não foi possível apagar o disco. Veja o log do servidor para mais detalhes.';

  @override
  String get storageConfigureMountFailed =>
      'O disco foi preparado, mas não pôde ser conectado.';

  @override
  String get storageDiskContentsChecking => 'Verificando o que há neste disco…';

  @override
  String storageDiskContentsFrames(int count, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Este disco tem $count quadros. O mais recente é de $date.',
      one: 'Este disco tem 1 quadro, de $date.',
    );
    return '$_temp0';
  }

  @override
  String storageDiskContentsFramesUndated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Este disco tem $count quadros.',
      one: 'Este disco tem 1 quadro.',
    );
    return '$_temp0';
  }

  @override
  String get storageDiskContentsReadFailed =>
      'O ARA não conseguiu ler o que há neste disco. Apagar o disco perde tudo o que há nele.';

  @override
  String get storageDiskContentsNone => 'Não há quadros neste disco.';

  @override
  String storageDiskContentsNotCopied(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count quadros não foram copiados para outro disco pelo ARA.',
      one: '1 quadro não foi copiado para outro disco pelo ARA.',
    );
    return '$_temp0';
  }

  @override
  String get storageDiskContentsUnknown =>
      'O ARA não consegue ver o que há neste disco enquanto ele não está conectado. Apagar o disco perde tudo o que há nele.';

  @override
  String get storageConfigureExfatUnsupported =>
      'Este servidor não consegue ler discos exFAT. Apague o disco como ext4 para o ARA poder usá-lo.';

  @override
  String get storageInternalBit => 'disco interno';

  @override
  String storageInternalUnusable(String reason) {
    return 'não pode ser usado ($reason): o Ara nunca apaga o disco interno';
  }

  @override
  String get storageInternalNote =>
      'Este é o disco interno do servidor. O Ara nunca o apaga.';

  @override
  String get storageInternalAskTitle =>
      'Salvar os quadros no armazenamento interno?';

  @override
  String get storageInternalAskBody =>
      'O servidor roda a partir deste disco, então não é comum salvar quadros nele a noite toda.';

  @override
  String get storageInternalAskUnknown =>
      'O Ara não consegue saber que tipo de disco é este, então o trata como um cartão SD.';

  @override
  String get storageInternalUse => 'Usar mesmo assim';

  @override
  String get storageInternalNow =>
      'Os quadros estão indo para o armazenamento interno do servidor.';

  @override
  String get storageInternalWear =>
      'Fotografar por muito tempo desgasta cartões SD. Escolha um disco externo: ele será reconectado automaticamente depois de cada reinício.';

  @override
  String storageConfigureFailed(String name) {
    return 'Não foi possível usar $name.';
  }

  @override
  String get storageCheckTitle => 'Verificar o disco de armazenamento?';

  @override
  String get storageCheckBody =>
      'O disco fica offline por um momento enquanto o sistema de arquivos é verificado e, se preciso, reparado. Leva de alguns segundos a uns dois minutos; a captura precisa estar parada.';

  @override
  String get storageNoDriveEject =>
      'Não há disco de armazenamento para ejetar.';

  @override
  String get storageNoDriveCheck =>
      'Não há disco de armazenamento para verificar. Conecte um primeiro.';

  @override
  String deviceChooserTitle(String type) {
    return 'Escolher $type';
  }

  @override
  String get deviceChooserRescan => 'Procurar de novo';

  @override
  String get deviceChooserManualWheel =>
      'Sem driver: você troca os filtros à mão e o Ara pede cada um';

  @override
  String get deviceChooserNoneTitle => 'Nenhum dispositivo encontrado';

  @override
  String get deviceChooserNoneBody =>
      'Nenhum dispositivo Alpaca respondeu na sub-rede do Ara. Na maioria das vezes, o AlpacaBridge (o hub de equipamentos do ARA) não está instalado ou o serviço está parado. No host do Ara, verifique:';

  @override
  String get deviceChooserOtherHost =>
      'Um driver em outro host precisa estar acessível a partir da sub-rede do Ara (UDP 32227).';

  @override
  String get deviceChooserFailed => 'Falha na busca';

  @override
  String get deviceChooserRetry => 'Tentar de novo';

  @override
  String get equipmentConnectingChip => 'Conectando';

  @override
  String get equipmentErrorChip => 'Erro';

  @override
  String get equipmentBusy =>
      'Outra conexão ou desconexão ainda está em andamento.';

  @override
  String equipmentUnread(String device, String reason) {
    return 'Não foi possível ler este dispositivo: $reason';
  }

  @override
  String get equipmentOffline =>
      'Servidor desconectado — o estado do dispositivo fica indisponível até a conexão voltar.';

  @override
  String equipmentNonePrevious(String device) {
    return 'Nenhum dispositivo anterior para reconectar — conecte um primeiro.';
  }

  @override
  String get equipmentCancelConnecting => 'Cancelar conexão';

  @override
  String equipmentRemoveTip(String device) {
    return 'Remover este dispositivo';
  }

  @override
  String get equipmentNotConnected => 'Não conectado.';

  @override
  String equipmentRemoveBody(String device) {
    return 'O dispositivo sai do setup e não se conecta mais sozinho ao ligar. Conecte-o de novo quando quiser.';
  }

  @override
  String equipmentRemoveOld(String device) {
    return 'O servidor não conseguiu remover este dispositivo — ele pode precisar de atualização.';
  }

  @override
  String get equipmentActionReconnect => 'reconectar';

  @override
  String get equipmentActionDisconnect => 'desconectar';

  @override
  String get equipmentActionRemove => 'remover';

  @override
  String get switchesTitle => 'Switches conectados';

  @override
  String get switchesOffline =>
      'Servidor desconectado — o estado dos switches fica indisponível até a conexão voltar.';

  @override
  String switchesUnread(String reason) {
    return 'Não foi possível ler a lista de switches: $reason';
  }

  @override
  String get switchesNonePrevious =>
      'Nenhum switch anterior para reconectar — use “Adicionar switch” primeiro.';

  @override
  String get switchesActionReconnect => 'reconectar os switches';

  @override
  String switchesActionConnectOne(String name) {
    return 'conectar $name';
  }

  @override
  String switchUnnamed(int number) {
    return 'Switch $number';
  }

  @override
  String switchNumber(int number) {
    return 'dispositivo nº $number';
  }

  @override
  String get switchUnavailable => 'Indisponível';

  @override
  String get switchReadings => 'Leituras';

  @override
  String get switchAttached => 'Conectado';

  @override
  String get switchAbsent => 'Ausente';

  @override
  String get switchAlwaysOn => 'Sempre ligado';

  @override
  String get switchOutput => 'Saída';

  @override
  String get switchMode => 'Modo';

  @override
  String get switchRemoveTip => 'Remover este switch';

  @override
  String get switchNoPorts => 'Este switch não informou nenhuma porta.';

  @override
  String get switchPortsLater =>
      'As portas aparecem quando o switch se conecta.';

  @override
  String get switchNotSent =>
      'A mudança no switch não foi enviada — tente de novo.';

  @override
  String switchActionSet(String port) {
    return 'ajustar $port';
  }

  @override
  String equipmentRemoveTitle(String name) {
    return 'Remover $name?';
  }

  @override
  String get equipmentConnect => 'Conectar…';

  @override
  String equipmentTypeWord(String device) {
    String _temp0 = intl.Intl.selectLogic(device, {
      'camera': 'câmera',
      'mount': 'montagem',
      'focuser': 'focalizador',
      'filterWheel': 'roda de filtros',
      'rotator': 'rotador',
      'flatPanel': 'painel de flat',
      'dome': 'cúpula',
      'weather': 'estação do clima',
      'safetyMonitor': 'monitor de segurança',
      'switchDevice': 'switch',
      'other': 'dispositivo',
    });
    return '$_temp0';
  }

  @override
  String equipmentChipName(String device) {
    String _temp0 = intl.Intl.selectLogic(device, {
      'camera': 'Câmera',
      'mount': 'Montagem',
      'guider': 'Guia',
      'focuser': 'Focalizador',
      'filterWheel': 'Roda de filtros',
      'rotator': 'Rotador',
      'flatPanel': 'Painel de flat',
      'switchDevice': 'Switch',
      'weather': 'Clima',
      'safetyMonitor': 'Segurança',
      'dome': 'Cúpula',
      'other': 'Dispositivo',
    });
    return '$_temp0';
  }

  @override
  String equipmentNone(String device) {
    String _temp0 = intl.Intl.selectLogic(device, {
      'camera': 'Nenhuma câmera conectada.',
      'mount': 'Nenhuma montagem conectada.',
      'focuser': 'Nenhum focalizador conectado.',
      'filterWheel': 'Nenhuma roda de filtros conectada.',
      'rotator': 'Nenhum rotador conectado.',
      'flatPanel': 'Nenhum painel de flat conectado.',
      'dome': 'Nenhuma cúpula conectada.',
      'weather': 'Nenhuma estação do clima conectada.',
      'safetyMonitor': 'Nenhum monitor de segurança conectado.',
      'other': 'Nenhum dispositivo conectado.',
    });
    return '$_temp0';
  }

  @override
  String equipmentReadFailed(String device) {
    String _temp0 = intl.Intl.selectLogic(device, {
      'camera': 'Falha ao ler a câmera',
      'mount': 'Falha ao ler a montagem',
      'focuser': 'Falha ao ler o focalizador',
      'filterWheel': 'Falha ao ler a roda de filtros',
      'rotator': 'Falha ao ler o rotador',
      'flatPanel': 'Falha ao ler o painel de flat',
      'other': 'Falha ao ler o dispositivo',
    });
    return '$_temp0 — verifique o dispositivo.';
  }

  @override
  String get equipmentAutoConnect => 'Conectar automaticamente ao ligar';

  @override
  String get equipmentEditStopRules =>
      'Edite em Configurações → Unattended running → When to stop';

  @override
  String get equipmentEditCalibration =>
      'Edite em Configurações → Your night → Calibration';

  @override
  String equipmentUpdatedAt(String time) {
    return 'Atualizado: $time';
  }

  @override
  String get equipmentMove => 'Mover';

  @override
  String get switchRemoveBody =>
      'O switch sai da lista e não se conecta mais sozinho ao ligar o setup. Reconecte-o quando quiser em Adicionar switch.';

  @override
  String get switchReconnectOld =>
      'O servidor não conseguiu reconectar este switch — ele pode precisar de atualização; se não for isso, use Adicionar switch.';

  @override
  String get switchesNone => 'Nenhum switch conectado';

  @override
  String get switchesNoneHint =>
      'Use “Adicionar switch” para encontrar e conectar uma caixa de energia ou de relés.';

  @override
  String get deviceChooserNotConnected =>
      'Não conectado — conecte-se ao seu setup para salvar.';

  @override
  String get bugReviewTitle => 'Antes de compartilhar este relatório de erro';

  @override
  String get bugReviewDownload => 'Baixar mesmo assim';

  @override
  String get bugReviewContains => 'O pacote contém:';

  @override
  String get bugReviewNoSources => '• os arquivos de log recentes do Ara';

  @override
  String get bugReviewProfileRedacted =>
      '• seu perfil com coordenadas, números de série, nomes de host, nomes de usuário em caminhos, endereços de rede privada e tokens removidos';

  @override
  String get bugReviewProfileCoarse =>
      '• seu perfil com o local arredondado para ~111 km; ainda pode incluir credenciais de equipamentos, tokens de API / notificação e endereços de rede';

  @override
  String get bugReviewProfileFull =>
      '• seu perfil completo, que pode incluir credenciais de equipamentos, tokens de API / notificação, coordenadas precisas do observatório e endereços de rede';

  @override
  String get bugReviewSystemRedacted =>
      '• informações do sistema, sem o nome de usuário deste dispositivo no caminho';

  @override
  String get bugReviewSystemFull =>
      '• informações do sistema, incluindo o caminho deste dispositivo no sistema de arquivos';

  @override
  String get bugReviewClientLog =>
      '• o log de erros deste aplicativo, salvo em um arquivo separado ao lado do ZIP';

  @override
  String bugReviewSize(String size) {
    return 'Tamanho aproximado: $size.';
  }

  @override
  String get bugReviewTrust =>
      'Compartilhe somente com pessoas de confiança (por exemplo, os desenvolvedores) e trate-o como uma senha.';

  @override
  String get bugReviewNone => 'nenhum';

  @override
  String get bugReviewOneFile => '1 arquivo';

  @override
  String bugReviewFiles(String count) {
    return '$count arquivos';
  }

  @override
  String get bugReviewCut => ', os maiores cortados na parte mais recente';

  @override
  String get bugSourceAra => 'logs do próprio Ara';

  @override
  String get bugSourceAraNina => 'logs da camada NINA do Ara';

  @override
  String get bugSourceAlpacaBridge =>
      'logs do AlpacaBridge (câmera, montagem, focalizador, roda de filtros)';

  @override
  String get bugSourceGuider => 'logs de depuração e de guiagem do guia (PHD2)';

  @override
  String get bugSourceSystem => 'histórico de instalação de pacotes';

  @override
  String get bugSourceJournal =>
      'journal do sistema (Ara, AlpacaBridge, guia, kernel)';

  @override
  String takeoverWants(String name) {
    return '$name quer se conectar';
  }

  @override
  String get takeoverDetail =>
      'Apenas um cliente pode controlar o observatório por vez. Permitir passa o controle para o outro cliente e desconecta este; a sequência em andamento continua de qualquer forma.';

  @override
  String get takeoverKeep => 'Manter conectado';

  @override
  String get takeoverAllow => 'Permitir';

  @override
  String filterSwapInstall(String target) {
    return 'Coloque o filtro $target';
  }

  @override
  String filterSwapDetail(String target) {
    return 'Coloque $target e confirme. Uma sequência à espera continua quando você confirmar.';
  }

  @override
  String filterSwapDetailFrom(String current, String target) {
    return 'Retire $current, coloque $target e confirme. Uma sequência à espera continua quando você confirmar.';
  }

  @override
  String get filterSwapCancel => 'Cancelar troca';

  @override
  String get filterSwapLater => 'Depois';

  @override
  String filterSwapIsIn(String target) {
    return '$target colocado';
  }

  @override
  String get filterSwapCouldntConfirm => 'Não foi possível confirmar o filtro';

  @override
  String get manualWheelInstalled => 'Filtro colocado';

  @override
  String get manualWheelNoFilters =>
      'Nenhum filtro ainda. Dê nome a eles em Filtros, abaixo.';

  @override
  String get manualWheelTap => 'Toque no filtro que está no trem óptico agora.';

  @override
  String get manualWheelSwapped =>
      'Trocou à mão? Toque no filtro que está colocado agora.';

  @override
  String get filterSwapCouldntCancel => 'Não foi possível cancelar a troca';

  @override
  String get bugCardTitle => 'Enviar um relatório de erro';

  @override
  String get bugCardBody =>
      'Reúne os logs do setup (Ara, AlpacaBridge, guia, journal do sistema), seu perfil e informações do sistema em um ZIP que você pode anexar a um relatório.';

  @override
  String bugCardPacking(String size) {
    return 'Empacotando os logs no setup… $size lidos';
  }

  @override
  String get bugCardCovers => 'Abrange: ';

  @override
  String get bugCardSharing => 'Compartilhar: ';

  @override
  String get bugCardAppLog => 'Log de erros deste aplicativo';

  @override
  String get bugCardPrepare => 'Preparar e baixar';

  @override
  String get bugCardSaveLog => 'Salvar log do cliente';

  @override
  String get bugRangeNight => 'Última noite (setup inteiro)';

  @override
  String get bugRange3Days => 'Últimos 3 dias (setup inteiro)';

  @override
  String get bugRange7Days => 'Últimos 7 dias (setup inteiro)';

  @override
  String get bugRangeAraOnly => 'Somente logs do Ara';

  @override
  String get bugModeFull => 'Incluir tudo';

  @override
  String get bugModeFullNote => 'melhor para depuração';

  @override
  String get bugModeCoarse => 'Somente GPS aproximado';

  @override
  String get bugModeCoarseNote => 'local arredondado para ~111 km';

  @override
  String get bugModeRedacted => 'Remover todos os itens sensíveis';

  @override
  String get bugModeRedactedNote =>
      'coordenadas, números de série, nomes de host, nomes de usuário em caminhos, IPs privados, tokens';

  @override
  String get bugPickTitle => 'Escolha onde salvar o relatório de erro';

  @override
  String bugSaved(String name) {
    return '$name salvo';
  }

  @override
  String bugSavedBoth(String name, String log) {
    return '$name e $log salvos';
  }

  @override
  String bugFailed(String reason) {
    return 'Falha no relatório de erro: $reason';
  }

  @override
  String get bugFailStillPacking =>
      'o setup ainda está empacotando os logs; tente de novo em instantes';

  @override
  String get bugFailCouldNotPack => 'o setup não conseguiu empacotar os logs';

  @override
  String get bugFailTimeout => 'o Ara demorou demais para responder.';

  @override
  String get bugFailUnreachable => 'não foi possível acessar o Ara.';

  @override
  String bugFailStatus(String status) {
    return 'o Ara retornou um erro ($status).';
  }

  @override
  String get bugFailTalking => 'algo deu errado na comunicação com o Ara.';

  @override
  String get bugFailUnexpected => 'ocorreu um erro inesperado.';

  @override
  String get clientLogPickTitle => 'Escolha onde salvar o log do cliente';

  @override
  String clientLogSaved(String path) {
    return '$path salvo';
  }

  @override
  String get clientLogSaveAction => 'salvar o log';

  @override
  String get storageEjected => 'Ejetado. Já pode desconectar o disco.';

  @override
  String get storageEjectedInternal =>
      'Ejetado. Escolha um disco antes de salvar mais quadros.';

  @override
  String get storageEjectBusy =>
      'O disco está ocupado. Aguarde o fim das gravações e tente de novo.';

  @override
  String storageEjectFailed(String reason) {
    return 'Falha ao ejetar: $reason';
  }

  @override
  String get storageEjectAction => 'ejetar o disco';

  @override
  String get storageCheckRepaired =>
      'Disco verificado, com reparos. Vale a pena executar \"Find frames on disk\" de novo.';

  @override
  String get storageCheckClean => 'Disco verificado: sem problemas.';

  @override
  String storageCheckFailed(String reason) {
    return 'Falha na verificação: $reason';
  }

  @override
  String get storageCheckAction => 'verificar o disco';

  @override
  String get sessionTransferredTitle => 'Sessão transferida';

  @override
  String get sessionTransferredDetail =>
      'Outro cliente assumiu o controle do observatório, então este cliente foi desconectado. A sequência em andamento não é afetada e continua no Ara.';

  @override
  String get storageCheckRepairedSimple => 'Disco verificado, com reparos.';

  @override
  String get storageDiskNotFormatted => 'não formatado';

  @override
  String storageDiskNeedsErasing(String fileSystem) {
    return 'precisa ser apagado ($fileSystem)';
  }

  @override
  String storageDiskInUseAt(String path) {
    return 'em uso em $path';
  }

  @override
  String get deviceChooserFindAction => 'buscar dispositivos';

  @override
  String get stopMountSlewing => 'A montagem está se movendo';

  @override
  String stopMountSlewingTo(String position) {
    return 'A montagem está indo para $position';
  }

  @override
  String get stopMountButton => '⛔ PARAR MONTAGEM';

  @override
  String get stopMountStopping => 'PARANDO…';

  @override
  String get stopMountNoPausedRun =>
      'Nenhuma execução pausada para controlar — nada estava em execução, ou a pausa ainda não entrou em vigor. Use a aba Sequência para controlar a sequência.';

  @override
  String get stopMountTitle => 'Montagem parada a pedido do usuário';

  @override
  String stopMountPosition(String position) {
    return 'Posição atual: $position';
  }

  @override
  String get stopMountPositionUnknown => 'Posição atual: desconhecida';

  @override
  String get stopMountBody =>
      'Qualquer sequência em execução pausa; um quadro ou conjunto de flats em andamento termina antes. A refrigeração, o guia e os outros dispositivos continuam ligados. Confirme que a montagem está em uma posição segura antes de retomar.';

  @override
  String get stopMountVerify => 'Verificar posição — quero ver uma imagem';

  @override
  String get stopMountVerifying => 'Fazendo uma imagem de 2 s e resolvendo…';

  @override
  String get stopMountVerifyNoServer =>
      'Sem conexão com o servidor — não é possível tirar a imagem de verificação.';

  @override
  String get stopMountResume => 'Retomar a sequência';

  @override
  String get stopMountEndSession => 'Encerrar a sessão';

  @override
  String get stopMountClose => 'Fechar';

  @override
  String get focusChartFirstProbe => 'Aguardando a primeira medição…';

  @override
  String get focusChartEmpty => 'Execute o autofoco para ver a curva em V.';

  @override
  String get focusChartPosition => 'Posição do focalizador';

  @override
  String focusChartFit(int position) {
    return 'ajuste $position';
  }

  @override
  String focusChartCalibrated(int position) {
    return 'calibrado $position';
  }

  @override
  String focusChartFocus(int position) {
    return 'foco $position';
  }

  @override
  String focusChartRimCore(String asymmetry) {
    return 'borda/centro $asymmetry';
  }

  @override
  String get focusChartFrames => 'quadros';

  @override
  String focusChartBest(String hfr) {
    return 'melhor $hfr';
  }

  @override
  String get guideFocusTrendEmpty =>
      'O gráfico do HFR aparece depois dos primeiros quadros.';

  @override
  String get guideFocusTrendNoStars =>
      'Nenhuma estrela medida ainda — aponte para um campo de estrelas ou aumente a exposição.';

  @override
  String get collimationGood => 'A colimação parece boa';

  @override
  String get collimationSlight => 'Leve descolimação detectada';

  @override
  String get collimationSlightOrMore => 'Descolimação detectada, leve ou maior';

  @override
  String get collimationSignificant =>
      'Descolimação significativa — colime antes de continuar';

  @override
  String collimationDetail(String offset, int hour, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      hour,
      locale: localeName,
      other: 'das $hour horas',
      one: 'da 1 hora',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count estrelas',
      one: '1 estrela',
      zero: '0 estrelas',
    );
    return 'O meio escuro das estrelas fora de foco está deslocado $offset % da largura da estrela na direção $_temp0 na imagem ($_temp1).';
  }

  @override
  String collimationAtLeast(String offset) {
    return 'pelo menos $offset';
  }

  @override
  String get collimationCanBeMore =>
      'Pode ser mais do que leve: confira a colimação antes de continuar.';

  @override
  String collimationPicture(int position) {
    return 'Medido na imagem tirada na posição $position do focalizador. Do outro lado do foco, ele pode apontar para o lado oposto.';
  }

  @override
  String collimationSemantics(String offset, int hour) {
    String _temp0 = intl.Intl.pluralLogic(
      hour,
      locale: localeName,
      other: 'das $hour horas',
      one: 'da 1 hora',
    );
    return 'Estrela fora de foco com o meio escuro deslocado $offset por cento na direção $_temp0';
  }

  @override
  String get collimationHintGood => 'Nada a fazer.';

  @override
  String get collimationHintFolded =>
      'Em um Schmidt-Cassegrain, Maksutov ou Ritchey-Chrétien, isso geralmente quer dizer que o espelho secundário está inclinado. Consulte o procedimento de colimação do seu telescópio.';

  @override
  String get collimationHintNewtonian =>
      'Em um newtoniano, isso geralmente quer dizer que o espelho primário, o secundário ou os dois estão inclinados. Consulte o procedimento de colimação do seu telescópio.';

  @override
  String get collimationHintRefractor =>
      'Um refrator raramente mostra um donut descentralizado; procure uma câmera inclinada ou um focalizador frouxo antes de qualquer outra coisa.';

  @override
  String get collimationHintOther =>
      'Consulte o procedimento de colimação do seu telescópio.';

  @override
  String get simpleGuiderCalibrationFailed =>
      'O guia não conseguiu calibrar, então está guiando com a calibração anterior. A guiagem pode ficar menos precisa esta noite.';

  @override
  String get simpleCoolerNotResponding =>
      'O resfriador não está respondendo: os 12 V da câmera estão conectados?';

  @override
  String get simpleDewWarning =>
      'Pode estar se formando orvalho: as estrelas estão inchando com a umidade alta. Limpe a óptica ou ligue os aquecedores de orvalho. O autofoco programado espera até passar.';

  @override
  String simpleDeviceDidNotConnect(String device) {
    return '$device não conectou. Verifique se está ligado e com o cabo conectado, depois toque em Reconectar.';
  }

  @override
  String get simpleRigConnectTitle => 'Conecte-se ao seu setup';

  @override
  String get simpleRigGoOnline => 'Ficar online';

  @override
  String simpleRigDropped(String rig) {
    return 'A conexão com $rig caiu. Um plano em andamento continua no setup.';
  }

  @override
  String get simpleRigOfflineHint =>
      'Você está planejando offline. Conecte um setup para fotografar.';

  @override
  String get simpleRigThisSession => 'Esta sessão';

  @override
  String get simpleRigOthers => 'Outros setups';

  @override
  String get simpleRigRigs => 'Setups';

  @override
  String get simpleRigFound => 'Encontrado';

  @override
  String get simpleRigSavedNotSeen => 'Salvo, não visto agora';

  @override
  String get simpleRigConnecting => 'Conectando…';

  @override
  String get simpleRigConnect => 'Conectar';

  @override
  String get simpleRigLooking => 'Procurando setups nesta rede…';

  @override
  String simpleRigNoAnswer(String address) {
    return 'Nenhum setup respondeu em $address. Verifique se o setup está ligado e nesta rede, ou tente o nome dele.';
  }

  @override
  String get simpleRigAddByAddress => 'Adicionar pelo endereço';

  @override
  String get simpleRigAddressHint => 'astro-pi.local ou 192.0.2.24';

  @override
  String get simpleRigAddressInvalid =>
      'Digite o nome ou o endereço do setup, por exemplo astro-pi.local ou 192.0.2.24:5555.';

  @override
  String get deviceMountPosition => 'Posição';

  @override
  String get deviceTrackingSpeed => 'Velocidade de rastreio';

  @override
  String get mountPanelManualControl => 'Controle manual';

  @override
  String get mountPanelRa => 'AR (ascensão reta)';

  @override
  String get mountPanelDec => 'Dec (declinação)';

  @override
  String get mountPanelTargetRa => 'AR do alvo';

  @override
  String get mountPanelTargetDec => 'Dec do alvo';

  @override
  String get mountPanelSlewing => 'Movendo…';

  @override
  String get mountPanelRaField => 'AR (h, JNow)';

  @override
  String get mountPanelDecField => 'Dec (°, JNow)';

  @override
  String get mountPanelGoTo => 'Ir até';

  @override
  String get mountPanelEnterRaDec =>
      'Digite AR de 0 a 24 h e Dec de −90 a 90°.';

  @override
  String get mountPanelRunTitle => 'Uma sequência está em andamento';

  @override
  String get mountPanelRunBody =>
      'Mover agora para a guiagem e pausa a sequência; depois ela espera você retomar.';

  @override
  String get mountPanelLeaveRun => 'Não interromper';

  @override
  String get mountPanelSlewAnyway => 'Mover mesmo assim';

  @override
  String get mountPanelNoRates =>
      'Esta montagem não informa velocidades de movimento manual.';

  @override
  String get mountPanelPadHint =>
      'Segure uma direção para mover; solte para parar. O centro para todo movimento.';

  @override
  String get trackingRateSidereal => 'Sideral';

  @override
  String get trackingRateLunar => 'Lunar';

  @override
  String get trackingRateSolar => 'Solar';

  @override
  String get trackingRateKing => 'King';

  @override
  String deviceTrackingOffSidereal(String rate) {
    return 'Rastreando na velocidade $rate. Volte para Sideral para estrelas e galáxias.';
  }

  @override
  String get deviceCouldntSetTrackingSpeed =>
      'Não foi possível mudar a velocidade de rastreio';

  @override
  String get padSlow => 'Lenta';

  @override
  String get padMedium => 'Média';

  @override
  String get padFast => 'Rápida';

  @override
  String get padSpeed => 'Velocidade';

  @override
  String get padNorth => 'N';

  @override
  String get padSouth => 'S';

  @override
  String get padEast => 'L';

  @override
  String get padWest => 'O';

  @override
  String get padMoveNorth => 'Mover para o norte';

  @override
  String get padMoveSouth => 'Mover para o sul';

  @override
  String get padMoveEast => 'Mover para o leste';

  @override
  String get padMoveWest => 'Mover para o oeste';

  @override
  String get padMoveNorthEast => 'Mover para o nordeste';

  @override
  String get padMoveNorthWest => 'Mover para o noroeste';

  @override
  String get padMoveSouthEast => 'Mover para o sudeste';

  @override
  String get padMoveSouthWest => 'Mover para o sudoeste';

  @override
  String get padStopMount => 'Parar a montagem';

  @override
  String get padUnparkToMove => 'Libere a montagem para movê-la';

  @override
  String get padPausePlan => 'Pause o plano para mover a montagem';

  @override
  String get padCheckingPlan => 'Verificando se há um plano em andamento';

  @override
  String get padPolarRunning => 'O alinhamento polar está em andamento';

  @override
  String get padStopGuiding => 'Pare o guiamento para mover a montagem';

  @override
  String get padSlewing => 'Indo para um alvo: Parar encerra';

  @override
  String get padNoRates => 'Esta montagem não pode ser movida à mão';

  @override
  String get pointingLabel => 'Apontando';

  @override
  String get pointingSolved => 'Apontando (resolvido)';

  @override
  String get pointingCheck => 'Verificar';

  @override
  String get pointingCheckHint => 'Fazer um quadro rápido e resolvê-lo';

  @override
  String get pointingSolving => 'Fazendo um quadro e resolvendo…';

  @override
  String pointingFrom(String separation, String target) {
    return '$separation de $target';
  }

  @override
  String pointingFromLastGoto(String separation) {
    return '$separation do último go-to';
  }

  @override
  String get pointingOnTarget => 'No alvo';

  @override
  String pointingMountOff(String separation) {
    return 'A montagem indica $separation de diferença';
  }

  @override
  String pointingRotatorSynced(String angle) {
    return 'Rotador sincronizado em $angle';
  }

  @override
  String get pointingCouldntSolve => 'Não foi possível resolver este quadro';

  @override
  String get pointingCentre => 'Centralizar';

  @override
  String get pointingCentring => 'Centralizando…';

  @override
  String get pointingSync => 'Sincronizar';

  @override
  String get pointingSynced => 'Sincronizada';

  @override
  String get pointingSyncedPill =>
      'A montagem está sincronizada com a posição resolvida';

  @override
  String get pointingCouldntSync => 'Não foi possível sincronizar a montagem';

  @override
  String get pointingCouldntCentre => 'Não foi possível centralizar';

  @override
  String get pointingOpenPlateSolving => 'Configurações de plate solving';

  @override
  String get pointingOpenOptics => 'Configurações de óptica';

  @override
  String get pointingOpenCamera => 'Configurações da câmera';

  @override
  String get pointingCameraBusy =>
      'A câmera está fazendo outra captura. Verifique de novo quando terminar.';

  @override
  String get devicePlanRunningHomeAnyway =>
      'Um plano está em andamento. Enviar a montagem para a posição inicial mesmo assim?';

  @override
  String get deviceHomeAnyway => 'Ir mesmo assim';

  @override
  String get pointingNoCamera =>
      'Conecte a câmera principal para verificar para onde aponta';

  @override
  String get monitorTitle => 'Monitor';

  @override
  String monitorBattery(int level) {
    return 'Bateria deste aparelho: $level %';
  }

  @override
  String get monitorLastKnown => 'Último conhecido';

  @override
  String monitorLinkLost(String age) {
    return 'Sem contato com o setup · há $age';
  }

  @override
  String get monitorLinkLostReason =>
      'Um plano em andamento continua sozinho no setup.';

  @override
  String monitorDeviceDropped(String device) {
    return '$device desconectado';
  }

  @override
  String get monitorDeviceDroppedReason =>
      'Reconecte pela janela dele. Toque no bloco para abrir.';

  @override
  String monitorDeviceSilent(String device) {
    return '$device não responde';
  }

  @override
  String get monitorDeviceSilentReason =>
      'O bloco mostra a última leitura conhecida. Verifique o equipamento.';

  @override
  String get monitorDeviceNeverReadReason => 'Verifique o equipamento.';

  @override
  String get monitorUnsafeReason =>
      'O setup reage conforme suas configurações de segurança.';

  @override
  String get monitorStarLost => 'Estrela-guia perdida';

  @override
  String get monitorStarLostReason =>
      'Muitas vezes são nuvens passando. O Ara segura o próximo quadro até a guiagem voltar.';

  @override
  String get monitorStarLostWord => 'Estrela perdida';

  @override
  String monitorLowDisk(String free) {
    return 'Pouco espaço em disco · $free livres';
  }

  @override
  String get monitorLowDiskReason =>
      'Os quadros da fila não vão caber. Libere espaço ou encurte a fila.';

  @override
  String monitorCooler(String target, String sensor) {
    return 'O resfriador não chega a $target · sensor a $sensor';
  }

  @override
  String get monitorCoolerReason =>
      'Os quadros continuam salvando, mas não vão combinar com seus darks.';

  @override
  String get monitorFlippingReason =>
      'A captura continua sozinha quando terminar.';

  @override
  String get monitorWaitingForFlipReason =>
      'Nenhum quadro até a montagem virar.';

  @override
  String get monitorPaused => 'Pausado';

  @override
  String get monitorWaitingForYou => 'Plano pausado · aguardando você';

  @override
  String get monitorWaitingForYouWord => 'Aguardando você';

  @override
  String monitorWaitingForDark(String time) {
    return 'Aguardando o escuro · o plano começa às $time';
  }

  @override
  String get monitorWaitingForDarkReason => 'A captura começa sozinha.';

  @override
  String get monitorNoPlan => 'Setup pronto · nenhum plano em andamento';

  @override
  String get monitorNoPlanReason => 'Inicie um plano e esta tela se preenche.';

  @override
  String get monitorNoPlanBig => 'Sem plano';

  @override
  String get monitorNoPlanRunning => 'Nenhum plano em andamento';

  @override
  String monitorAllGood(String target) {
    return 'Tudo certo · capturando $target';
  }

  @override
  String get monitorAllGoodReason => 'Nada precisa de você.';

  @override
  String monitorAllGoodParks(String time) {
    return 'Nada precisa de você. O plano termina às $time e a montagem estaciona.';
  }

  @override
  String get monitorNow => 'Agora';

  @override
  String get monitorRunning => 'Em andamento';

  @override
  String get monitorFlipping => 'Virando';

  @override
  String get monitorWaiting => 'Aguardando';

  @override
  String get monitorIdle => 'Ocioso';

  @override
  String get monitorNothingRunning => 'Nada em andamento';

  @override
  String get monitorLeftInFrame => 'restantes neste quadro';

  @override
  String get monitorUntilStart => 'até o plano começar';

  @override
  String get monitorUntilFlip => 'até a virada';

  @override
  String monitorFrameOf(int frame, int frames, String left) {
    return 'Quadro $frame de $frames · cerca de $left restantes';
  }

  @override
  String get monitorUpNext => 'A seguir';

  @override
  String monitorUpFrame(int frame) {
    return 'Quadro $frame';
  }

  @override
  String get monitorUpPark => 'A montagem estaciona';

  @override
  String get monitorThen => 'depois';

  @override
  String get monitorTarget => 'Alvo';

  @override
  String get monitorNoTarget => 'Nenhum alvo escolhido';

  @override
  String monitorImagingTo(String time) {
    return 'Capturando até $time';
  }

  @override
  String monitorMaxAltitude(String alt) {
    return 'máx. $alt°';
  }

  @override
  String monitorTransits(String time) {
    return 'Trânsito $time';
  }

  @override
  String monitorMoon(int pct) {
    return 'Lua $pct %';
  }

  @override
  String get monitorTracking => 'Rastreando';

  @override
  String get monitorQueued => 'Na fila';

  @override
  String get monitorParked => 'Estacionada';

  @override
  String get monitorFlipAutomatic => 'Automática';

  @override
  String get monitorFlipComingUp => 'Em breve';

  @override
  String monitorFlipAt(String time) {
    return 'Às $time';
  }

  @override
  String get monitorFlipWaitsForFrame => 'Espera o quadro atual e então vira';

  @override
  String get monitorFlipOff => 'A virada automática está desligada';

  @override
  String get monitorFlipNone => 'Sem virada hoje';

  @override
  String get monitorDisconnected => 'Desconectado';

  @override
  String monitorSince(String time, String duration) {
    return 'Desde $time · $duration';
  }

  @override
  String get monitorPastLimit => 'Acima do limite';

  @override
  String get monitorCloud => 'Nuvens';

  @override
  String get monitorSkyQuality => 'Qualidade do céu';

  @override
  String get monitorAir => 'Ar';

  @override
  String get monitorDewMargin => 'Acima do orvalho';

  @override
  String get monitorHumidity => 'Umidade';

  @override
  String get monitorRain => 'Chuva';

  @override
  String get monitorWind => 'Vento';

  @override
  String monitorGusts(String kmh) {
    return 'rajadas $kmh';
  }

  @override
  String monitorLimit(String value) {
    return 'limite $value';
  }

  @override
  String monitorLastDither(String time) {
    return 'Último dither $time';
  }

  @override
  String get monitorHfr => 'HFR';

  @override
  String get monitorStars => 'Estrelas';

  @override
  String get monitorSkyBackground => 'Fundo do céu';

  @override
  String get monitorClippedStars => 'Estrelas saturadas';

  @override
  String monitorAutofocusAt(String time) {
    return 'Autofoco $time';
  }

  @override
  String monitorSaved(int n) {
    return '$n salvos';
  }

  @override
  String monitorOpenWindow(String window) {
    return 'Abrir $window';
  }

  @override
  String get monitorEnlarge => 'Ampliar';

  @override
  String get monitorShrink => 'Reduzir';

  @override
  String get monitorEnlarged => 'ampliado';

  @override
  String monitorStartedAt(String value) {
    return 'início da sessão $value';
  }

  @override
  String monitorChangeSinceStart(String metric, String pct) {
    return '$metric $pct % desde o início da sessão';
  }

  @override
  String get monitorDrifting => 'Variando';

  @override
  String get monitorConditions => 'Condições';

  @override
  String get monitorCameraAndFocuser => 'Câmera e focalizador';

  @override
  String get monitorSensor => 'Sensor';

  @override
  String get monitorCoolerPower => 'Resfriador';

  @override
  String get monitorFocuserTemp => 'Focalizador';

  @override
  String monitorImagingSpan(String start, String end) {
    return 'Captura $start a $end';
  }

  @override
  String get monitorStarsAndSky => 'Estrelas · fundo do céu';

  @override
  String get monitorSkyOwnScale => 'Céu (escala própria)';

  @override
  String get monitorRmsPerFrame => 'RMS por quadro salvo';

  @override
  String get monitorFixedScale => 'escala fixa ±2,5″';

  @override
  String monitorFlipPin(String time) {
    return 'inversão $time';
  }

  @override
  String monitorParkPin(String time) {
    return 'estacionar $time';
  }

  @override
  String get monitorTonight => 'Esta noite';

  @override
  String monitorDarkSpan(String start, String end, String imaged) {
    return 'Escuro de $start a $end · $imaged capturados';
  }

  @override
  String get monitorNoDark => 'Defina o local para ver o escuro desta noite';

  @override
  String get monitorLinkLostShort => 'Sem contato com o setup';

  @override
  String get actionAbortCapture => 'abortar a captura';

  @override
  String get actionApplyToFrames => 'aplicar isso aos quadros selecionados';

  @override
  String get actionBuildCalibration => 'criar calibração';

  @override
  String get actionCancelCopy => 'cancelar a cópia';

  @override
  String get actionCheckDisk => 'verificar os quadros no disco';

  @override
  String get actionCleanPreviewCache => 'limpar o cache de prévias';

  @override
  String get actionCleanSkyPhotoCache => 'limpar o cache de fotos do céu';

  @override
  String get actionClearCeiling => 'limpar o teto';

  @override
  String get actionConfirmFrame => 'confirmar que o quadro chegou';

  @override
  String get actionConnect => 'conectar';

  @override
  String get actionDownload => 'baixar isso';

  @override
  String get actionExportFrames => 'exportar esses quadros';

  @override
  String get actionGenerateCalibration => 'gerar a calibração';

  @override
  String get actionListFolders => 'listar as pastas';

  @override
  String get actionLoadDarkLibrary => 'carregar a biblioteca de darks';

  @override
  String get actionLoadFaults => 'carregar o histórico de falhas';

  @override
  String get actionLoadFrames => 'carregar os quadros';

  @override
  String get actionLoadLibrary => 'carregar sua biblioteca';

  @override
  String get actionLoadLogs => 'carregar os logs';

  @override
  String get actionLoadNotifications => 'carregar suas notificações';

  @override
  String get actionLoadOlderLogs => 'carregar logs mais antigos';

  @override
  String get actionLoadPreview => 'carregar a prévia';

  @override
  String get actionLoadSessions => 'carregar as sessões';

  @override
  String get actionLoadSettings => 'carregar suas configurações salvas';

  @override
  String get actionLookForEquipment => 'procurar equipamentos';

  @override
  String get actionPushGuiderProfile => 'enviar o perfil do guia';

  @override
  String get actionPushTime => 'enviar a hora';

  @override
  String get actionRateFrame => 'avaliar o quadro';

  @override
  String get actionReadCamera => 'ler a câmera';

  @override
  String get actionReadClock => 'ler o estado do relógio do servidor';

  @override
  String get actionReadServerDisks => 'ler os discos do servidor';

  @override
  String get actionRearmSafety => 'rearmar a segurança';

  @override
  String get actionRefitSkyModel => 'reajustar o modelo do céu';

  @override
  String get actionRestartRig => 'reiniciar seu setup';

  @override
  String get actionCancelRestart => 'cancelar a reinicialização';

  @override
  String get actionReadPendingRestart =>
      'verificar se há uma reinicialização na fila';

  @override
  String get serverRestartHeading => 'Manutenção do servidor';

  @override
  String get serverRestartWhenIdle => 'Reiniciar quando ocioso';

  @override
  String get serverRestartWaits => 'Reinicia quando o setup estiver ocioso';

  @override
  String get serverRestartQueued =>
      'Na fila — o servidor reinicia quando o setup estiver ocioso.';

  @override
  String get serverRestartRequested =>
      'Reinicialização solicitada — reconectando…';

  @override
  String get serverRestartNow => 'Reiniciar agora…';

  @override
  String get serverRestartNowTitle => 'Reiniciar o servidor agora?';

  @override
  String get serverRestartNowBody =>
      'Qualquer sequência, captura ou guiagem em andamento para na hora. O Ara se reconecta sozinho quando o servidor volta (em geral, em alguns segundos).';

  @override
  String get serverRestartNowConfirm => 'Reiniciar agora';

  @override
  String get actionResumeSequence => 'retomar a sequência';

  @override
  String get actionChangeRunningPlan => 'alterar o plano em andamento';

  @override
  String get actionSave => 'salvar isso';

  @override
  String get actionChangeThat => 'mudar isso';

  @override
  String get actionMoveIt => 'mover';

  @override
  String get actionSyncIt => 'sincronizar';

  @override
  String get actionStopIt => 'parar';

  @override
  String get actionParkIt => 'estacionar';

  @override
  String get actionUnparkIt => 'desestacionar';

  @override
  String get actionHomeIt => 'ir para a posição inicial';

  @override
  String get actionSlewIt => 'mover a montagem';

  @override
  String get actionNudgeMount => 'mover a montagem';

  @override
  String get actionSetTracking => 'mudar o rastreamento';

  @override
  String get actionSetTrackingSpeed => 'mudar a velocidade de rastreio';

  @override
  String get actionSetParkPosition => 'definir a posição de estacionamento';

  @override
  String get actionSetReverse => 'inverter a direção';

  @override
  String get actionSetFan => 'ajustar a ventoinha';

  @override
  String get actionSaveHorizon => 'salvar o horizonte';

  @override
  String get actionSaveSlotLabels => 'salvar os nomes das posições';

  @override
  String get actionSendCalibrationChoice => 'enviar a escolha de calibração';

  @override
  String get actionSequenceAction => 'fazer essa ação da sequência';

  @override
  String get actionSolveFrame => 'resolver o quadro';

  @override
  String get actionStarDatabase =>
      'descobrir qual banco de dados de estrelas este setup precisa';

  @override
  String get actionStartCopy => 'iniciar a cópia';

  @override
  String get actionTakeExposure => 'fazer essa exposição';

  @override
  String get actionTakeVerification => 'tirar a imagem de verificação';

  @override
  String get actionUpdateTag => 'atualizar a etiqueta';

  @override
  String get actionBackUpEntry => 'fazer backup dessa entrada';

  @override
  String get actionKeepBackupGoing => 'manter o backup em andamento';

  @override
  String get actionPushGpsFix => 'enviar a posição do GPS';

  @override
  String get actionRebuildStats => 'refazer o catálogo de estatísticas';

  @override
  String get actionStartCopyingFrames => 'começar a copiar os quadros';

  @override
  String backupStreamHiccup(String reason) {
    return 'Falha momentânea no backup: $reason';
  }

  @override
  String backupEntryFailing(String id, String reason) {
    return 'Backup de $id falhando: $reason';
  }

  @override
  String gpsFixRefused(String reason) {
    return 'A posição foi lida, mas o setup a recusou: $reason';
  }

  @override
  String get gpsDaemonTooOld =>
      ' — atualize o Ara Server no setup; esta versão é anterior ao GPS deste computador.';

  @override
  String get calibrationDarks => 'Darks';

  @override
  String get calibrationBias => 'Bias';

  @override
  String get calibrationTakeFlats => 'Fazer flats';

  @override
  String get calibrationTakeDarks => 'Fazer darks';

  @override
  String calibrationTaking(int done, int total) {
    return 'Quadros de calibração · $done de $total';
  }

  @override
  String calibrationStopped(int done, int total) {
    return 'Parado · $done de $total';
  }

  @override
  String get calibrationDone => 'Quadros de calibração concluídos';

  @override
  String get calibrationActionShoot => 'iniciar os quadros de calibração';

  @override
  String get shellModeCalibration => 'Calibração';

  @override
  String get calibrationTabsGroup => 'Abas de calibração';

  @override
  String get calibrationTabFlats => 'Flats';

  @override
  String get calibrationTabDarks => 'Darks e bias';

  @override
  String get calibrationTabGuide => 'Câmera de guiagem';

  @override
  String calibrationChipMissing(int count) {
    return '$count faltando';
  }

  @override
  String get calibrationChipReady => 'Pronto';

  @override
  String get calibrationChipNoLights => 'Sem lights';

  @override
  String get calibrationNoLightsYet =>
      'Nenhum light de plano ainda. Monte uma biblioteca de darks para usar por semanas.';

  @override
  String get calibrationCovered => 'Coberto';

  @override
  String get calibrationMissing => 'Faltando';

  @override
  String calibrationFlatsFrom(String date) {
    return 'Flats de $date';
  }

  @override
  String get calibrationAddToQueue => 'Adicionar à fila';

  @override
  String get calibrationLensCapPrompt =>
      'Coloque a tampa da lente no telescópio e toque em Retomar para fazer os darks.';

  @override
  String get calibrationPlanRunning =>
      'Um plano está rodando. A calibração teria que esperar: adicionar os darks e bias à fila?';

  @override
  String get calibrationPlanRunningNote =>
      'Um plano está rodando: os quadros de calibração vão para a fila.';

  @override
  String get calibrationNotNow => 'Agora não';

  @override
  String get calibrationConnectCamera => 'Conecte a câmera antes.';

  @override
  String get calibrationShutterStop => 'Parar calibração';

  @override
  String get calibrationTapShutterFlats =>
      'Toque no obturador para fazer os flats';

  @override
  String get calibrationTapShutterDarks =>
      'Toque no obturador para fazer os darks e bias que faltam';

  @override
  String get calibrationTapShutterGuideDarks =>
      'Toque no obturador para fazer os darks da câmera de guiagem';

  @override
  String get calibrationTapShutterGuideDefects =>
      'Toque no obturador para mapear os pixels ruins';

  @override
  String get calibrationNothingMissing => 'Nada faltando.';

  @override
  String get calibrationGuideNoGuider =>
      'Conecte a Câmera (guiagem) em Ajustes › Dispositivos para montar a biblioteca de darks e o mapa de pixels ruins.';

  @override
  String get calibrationGuideDarks => 'Biblioteca de darks';

  @override
  String calibrationGuideCovers(String min, String max) {
    return 'Cobre de $min a $max';
  }

  @override
  String get calibrationGuideNotBuilt => 'Não montado';

  @override
  String get calibrationGuideChecking => 'Verificando os arquivos do guia…';

  @override
  String get calibrationGuideUnread =>
      'Não foi possível ler os arquivos do guia';

  @override
  String get calibrationGuideUnreadNote =>
      'O guia pode estar reiniciando. O Ara lê de novo quando ele voltar.';

  @override
  String get calibrationGuideRetry => 'Tentar de novo';

  @override
  String get calibrationGuideUse => 'Usar ao guiar';

  @override
  String get calibrationGuideRebuild => 'Remontar';

  @override
  String get calibrationGuideDelete => 'Apagar';

  @override
  String get calibrationGuideDeleteDarksTitle =>
      'Apagar a biblioteca de darks?';

  @override
  String get calibrationGuideDeleteDefectsTitle =>
      'Apagar o mapa de pixels ruins?';

  @override
  String get calibrationGuideDeleteBody =>
      'Montar de novo leva vários minutos de quadros com a luneta guia tampada.';

  @override
  String get calibrationGuideDefect => 'Mapa de pixels ruins';

  @override
  String get guiderCalBuildRunning =>
      'Outra criação de calibração já está em andamento — espere terminar.';

  @override
  String get guiderCalNotConnected =>
      'O guia não está conectado — conecte-o e tente de novo.';

  @override
  String get guiderCalOutOfStep =>
      'O guia não está com as configurações deste perfil. Confira o equipamento do guia e toque em “Apply to guider”, ou reconecte o guia. Depois tente de novo.';

  @override
  String get guiderCalRefused =>
      'O servidor do guia recusou o pedido — pare qualquer captura em andamento e tente de novo.';

  @override
  String get guiderCalFailed =>
      'O último pedido ao guia falhou. Toque em Atualizar para verificar de novo.';

  @override
  String get guiderCalConnectFirst =>
      'Conecte o guia para gerenciar a calibração.';

  @override
  String get guiderCalUnavailable =>
      'Estado da calibração indisponível — toque em Atualizar.';

  @override
  String get guiderCalDefectMap => 'Mapa de pixels ruins';

  @override
  String get guiderCalCoverTitle => 'Tampe a luneta guia';

  @override
  String guiderCalCoverBody(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'defects': 'Montar o mapa de pixels ruins',
      'other': 'Montar a biblioteca de darks',
    });
    return '$_temp0 captura quadros escuros — tampe antes a luneta guia (ou feche o flip-flat). Qualquer luz que chegue ao sensor estraga todos os quadros sem aviso.';
  }

  @override
  String get guiderCalCovered => 'Está tampada — montar';

  @override
  String guiderCalDeleteTitle(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'defects': 'Apagar o mapa de pixels ruins?',
      'other': 'Apagar a biblioteca de darks?',
    });
    return '$_temp0';
  }

  @override
  String guiderCalDeleteBody(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'defects': 'O mapa de pixels ruins guardado',
      'other': 'A biblioteca de darks guardada',
    });
    return '$_temp0 sai do perfil do guia. Para montar de novo é preciso tampar a luneta guia e capturar por vários minutos.';
  }

  @override
  String guiderCalDarks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count darks',
      one: '1 dark',
      zero: '0 darks',
    );
    return '$_temp0';
  }

  @override
  String get guiderCalCameraChanged =>
      'A câmera de guiagem mudou — a biblioteca de darks pode não servir mais. É melhor montar de novo.';

  @override
  String get guiderCalNotBuilt => 'Não montado';

  @override
  String get guiderCalLoaded => 'Em uso';

  @override
  String get guiderCalBuiltNotLoaded => 'Montado (sem uso agora)';

  @override
  String guiderCalAutoLoad(String what) {
    return '$what: uso automático';
  }

  @override
  String get guiderCalKeepCovered => 'Montando — deixe a luneta guia tampada.';

  @override
  String get guiderCalBuildFailed => 'Falha ao montar';

  @override
  String get guiderCalBuild => 'Montar';

  @override
  String guiderCalDeleteLabel(String what) {
    String _temp0 = intl.Intl.selectLogic(what, {
      'defects': 'Apagar o mapa de pixels ruins',
      'other': 'Apagar a biblioteca de darks',
    });
    return '$_temp0';
  }

  @override
  String get calibrationGuideCover => 'Tampe a luneta guia e depois monte.';

  @override
  String get calibrationGuideCovered => 'Tampada, montar';

  @override
  String get calibrationGuideStopFirst =>
      'Pare de guiar para montar: o plano perderia a estrela guia.';

  @override
  String get calibrationNoQueue =>
      'Coloque um alvo na fila antes: os darks e bias rodam depois dele.';

  @override
  String get calibrationAlreadyQueued =>
      'A fila já tem seus quadros de calibração.';

  @override
  String get calibrationActionQueue =>
      'adicionar os quadros de calibração à fila';

  @override
  String get calibrationActionBuildLibrary => 'montar a biblioteca de darks';

  @override
  String get calibrationActionGuide =>
      'alterar a calibração da câmera de guiagem';

  @override
  String get searchCalibrationWords =>
      'flats darks bias quadros de calibração biblioteca de darks';

  @override
  String get focusOffsets => 'Offsets';

  @override
  String get focusOffsetsTitle => 'Offsets de foco';

  @override
  String focusOffsetsProgress(String filter, int index, int count) {
    return '$filter · $index de $count';
  }

  @override
  String get focusOffsetsIntro =>
      'Aponte para um campo de estrelas, escolha os filtros e toque em Iniciar. Cada filtro é focado uma vez, a referência antes e depois.';

  @override
  String focusOffsetsReference(String filter) {
    return 'Os offsets são medidos a partir de $filter, a referência.';
  }

  @override
  String focusOffsetsReferenceChip(String filter) {
    return '$filter · referência';
  }

  @override
  String get focusOffsetsPicker => 'Filtros a medir';

  @override
  String get focusOffsetsStart => 'Calibrar offsets de foco';

  @override
  String get focusOffsetsCancel => 'Parar a calibração dos offsets de foco';

  @override
  String focusOffsetsMeasuring(String filter, int index, int count) {
    return 'Medindo $filter · $index de $count';
  }

  @override
  String get focusOffsetsStarting => 'Iniciando…';

  @override
  String get focusOffsetsPlanRunning =>
      'Espere o plano terminar: a calibração troca filtros e foco.';

  @override
  String get focusOffsetsFocusBusy => 'Espere a outra rotina de foco terminar.';

  @override
  String get focusOffsetsNeedsCamera =>
      'Conecte a câmera para calibrar os offsets de foco.';

  @override
  String get focusOffsetsNeedsFocuser =>
      'Conecte o focalizador para calibrar os offsets de foco.';

  @override
  String get focusOffsetsNeedsWheel =>
      'Conecte a roda de filtros para calibrar os offsets de foco.';

  @override
  String get focusOffsetsNeedsMotorisedWheel =>
      'A calibração precisa de uma roda de filtros motorizada: uma manual não troca filtros sozinha.';

  @override
  String get focusOffsetsNeedsAbsoluteFocuser =>
      'A calibração precisa de um focalizador absoluto: um relativo não tem posições para comparar.';

  @override
  String get focusOffsetsPickOne =>
      'Escolha pelo menos um filtro além da referência.';

  @override
  String get focusOffsetsResults => 'Offsets medidos';

  @override
  String get focusOffsetsStopped => 'Parado. Seus offsets salvos não mudaram.';

  @override
  String get focusOffsetsFailed =>
      'A calibração falhou. Seus offsets salvos não mudaram.';

  @override
  String get focusOffsetsColFilter => 'Filtro';

  @override
  String get focusOffsetsColOffset => 'Offset';

  @override
  String get focusOffsetsColPrevious => 'Antes';

  @override
  String get focusOffsetsRowFailed => 'Falhou';

  @override
  String get focusOffsetsRowSkipped => 'Não medido';

  @override
  String get focusOffsetsRowPending => 'Aguardando';

  @override
  String focusOffsetsWeakFit(String r2) {
    return 'Ajuste da curva fraco (R² $r2): rode de novo se o céu estabilizou.';
  }

  @override
  String focusOffsetsDrift(int steps, int cfz) {
    return 'A referência mudou $steps passos entre suas duas execuções, mais que sua zona crítica de foco ($cfz passos). Rode de novo para números mais estáveis.';
  }

  @override
  String get focusOffsetsDriftNotChecked =>
      'Deriva não verificada: a segunda execução da referência não mediu.';

  @override
  String get focusOffsetsSave => 'Salvar offsets';

  @override
  String get focusOffsetsDiscard => 'Descartar';

  @override
  String get focusOffsetsSaved =>
      'Offsets salvos. O Ara os usa enquanto \"Mover o focalizador pelo offset de cada filtro\" estiver ligado.';

  @override
  String deviceFocusOffset(String offset) {
    return 'Offset de $offset passos';
  }

  @override
  String get searchFocusOffsetsWords =>
      'offsets de foco offsets de filtro calibrar focus offsets filter offsets';

  @override
  String get calibrationLightGroup => 'Luz';

  @override
  String get calibrationLightFront => 'Painel ou tela';

  @override
  String get calibrationLightSky => 'Céu do crepúsculo';

  @override
  String get calibrationLightPanelNote => 'O painel de flat acende sozinho.';

  @override
  String get calibrationLightScreenNote =>
      'Nenhum painel de flat conectado: a sessão pede para colocar uma tela ou caixa de luz sobre o telescópio antes.';

  @override
  String get calibrationLightSkyNote =>
      'Os flats esperam o crepúsculo e usam o céu.';

  @override
  String calibrationSkyMoves(int altitude, String direction) {
    return 'O telescópio se move nessa hora: aponta a $altitude° de altura, para o $direction. Se a montagem estiver estacionada, desestacione-a antes.';
  }

  @override
  String get calibrationSkyMovesUnread =>
      'O telescópio se move nessa hora. Se a montagem estiver estacionada, desestacione-a antes.';

  @override
  String get calibrationAfterRunQuestion =>
      'Quando esta sequência terminar, o Ara pode fazer flats correspondentes da sessão desta noite: cada filtro com o foco, o ganho e o offset desta noite. Os flats de painel começam sozinhos no fim (acenda o painel quando for avisado). Se a sequência terminar depois do nascer do sol, já é tarde para os flats de céu e o Ara não os faz. Caso contrário, eles começam sozinhos no próximo amanhecer.';

  @override
  String get calibrationAfterRunAbout =>
      'Quando uma sequência termina, o Ara pode fazer flats correspondentes da própria sessão daquela noite: cada filtro com o foco, o ganho e o offset da noite. \"Ask\" pergunta uma vez no início de cada sequência. Os flats de painel começam sozinhos quando a sequência termina (acenda o painel quando for avisado). Se a sequência terminar depois do nascer do sol, já é tarde para os flats de céu e o Ara não os faz. Caso contrário, eles começam sozinhos no próximo amanhecer.';

  @override
  String get calibrationLightPrompt =>
      'Coloque a tela ou caixa de luz sobre o telescópio e toque em Retomar para fazer os flats.';

  @override
  String get calibrationDarkExposures =>
      'Exposições (s), separadas por ponto e vírgula';

  @override
  String get calibrationDarkExposuresBad =>
      'Exposições: segundos separados por ponto e vírgula, por exemplo 60; 300';

  @override
  String get calibrationDarkTemperatures =>
      'Temperaturas do sensor (°C), separadas por ponto e vírgula';

  @override
  String calibrationNextTwilightDusk(String time) {
    return 'Próximo crepúsculo: anoitecer, a partir das $time.';
  }

  @override
  String calibrationNextTwilightDawn(String time) {
    return 'Próximo crepúsculo: amanhecer, a partir das $time.';
  }

  @override
  String get calibrationTwilightNow => 'Agora é crepúsculo.';

  @override
  String get calibrationShootAtTwilight => 'Fotografar no crepúsculo';

  @override
  String calibrationPillProgress(int done, int total) {
    return '$done de $total';
  }

  @override
  String get calibrationGuideBuilding => 'Montando…';

  @override
  String calibrationGuideBuildProgress(int done, int total) {
    return 'Montando · $done de $total';
  }

  @override
  String calibrationGuideBuildFailed(String what) {
    return '$what: falha ao montar';
  }

  @override
  String calibrationGuideBuilt(String what) {
    return '$what: pronto';
  }

  @override
  String calibrationFlatsForNight(String date, String target) {
    return 'Filtros de $date · $target';
  }

  @override
  String libraryTargetUnknown(String name) {
    return 'O Ara não sabe onde $name fica no céu. Busque por ele ou escolha no céu.';
  }

  @override
  String calibrationFlatsForSession(String target) {
    return 'Filtros desta noite · $target';
  }

  @override
  String get calibrationOnFileTag => 'Salvo';

  @override
  String get calibrationGuideBuildDarks => 'Montar biblioteca de darks';

  @override
  String get calibrationGuideBuildDefects => 'Montar mapa de pixels ruins';

  @override
  String get calibrationGuideCoverNote =>
      'Montar pede para tampar a luneta guia antes.';

  @override
  String get calibrationGuideReady => 'Disponível';

  @override
  String get calibrationFlatsMissing => 'Flats faltando';

  @override
  String get calibrationFlatsOnFile => 'Flats salvos';

  @override
  String get calibrationDarksMissingFromLibrary =>
      'Darks faltando na biblioteca';

  @override
  String get calibrationChipNoPlan => 'Sem plano';

  @override
  String calibrationChipOld(int count) {
    return '$count antigos';
  }

  @override
  String get calibrationChipNoGuider => 'Sem guia';

  @override
  String get calibrationCapShootFlats => 'Fazer flats';

  @override
  String calibrationCapBuild(String what) {
    return 'Montar $what';
  }

  @override
  String calibrationCapRefresh(String what) {
    return 'Renovar $what';
  }

  @override
  String get calibrationLibraryNoPlan =>
      'Coloque um alvo na fila para ver quais darks o plano precisa.';

  @override
  String calibrationShootMissingFlats(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Fazer $count conjuntos de flats faltando',
      one: 'Fazer 1 conjunto de flats faltando',
    );
    return '$_temp0';
  }

  @override
  String get calibrationReshootAll => 'Refazer todos';

  @override
  String get calibrationReshootAllNote =>
      'Refazer todos mantém o que você tem e faz todos os filtros de novo.';

  @override
  String calibrationAgeDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count dias',
      one: '1 dia',
      zero: 'hoje',
    );
    return '$_temp0';
  }

  @override
  String calibrationAgeWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count semanas',
      one: '1 semana',
    );
    return '$_temp0';
  }

  @override
  String calibrationAgeMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count meses',
      one: '1 mês',
    );
    return '$_temp0';
  }

  @override
  String calibrationGain(int gain) {
    return 'ganho $gain';
  }

  @override
  String calibrationOffset(int offset) {
    return 'offset $offset';
  }

  @override
  String calibrationLibraryCamera(String camera) {
    return '$camera · usado por meses';
  }

  @override
  String get calibrationLibraryCovers => 'Cobre o seu plano';

  @override
  String calibrationLibraryNeeds(String what) {
    return 'O seu plano precisa de $what';
  }

  @override
  String calibrationLibraryOld(String what) {
    return 'Cobre o seu plano, mas os darks de $what são antigos';
  }

  @override
  String get calibrationLibraryOldNote =>
      'Darks mudam com o envelhecimento do sensor. Renove quando puder.';

  @override
  String get calibrationLibraryEmpty =>
      'Ainda sem darks ou bias para esta câmera';

  @override
  String get calibrationLibraryEmptyNote =>
      'Monte uma vez numa noite nublada; duram meses.';

  @override
  String get calibrationLibraryNone => 'Nenhum ainda.';

  @override
  String calibrationDarkGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count exposições',
      one: '1 exposição',
    );
    return '$_temp0';
  }

  @override
  String calibrationLibraryAge(String age, int frames) {
    String _temp0 = intl.Intl.pluralLogic(
      frames,
      locale: localeName,
      other: '$frames quadros',
      one: '1 quadro',
      zero: '0 quadros',
    );
    return '$age · $_temp0';
  }

  @override
  String get calibrationOld => 'Antigo';

  @override
  String get calibrationLibraryBuildSection => 'Montar ou renovar';

  @override
  String calibrationLibraryNote(String settings) {
    return 'Com $settings, do plano. Bias com o mesmo ganho. A sessão pede a tampa da lente antes.';
  }

  @override
  String get calibrationBuildPicked => 'Montar escolhidos';

  @override
  String planFlatsFor(String filters) {
    return 'Para $filters';
  }

  @override
  String get planFlatsAfterTarget => 'Após o alvo';

  @override
  String get planFlatsEndOfNight => 'Fim da noite';

  @override
  String get previewStarPick => 'Toque em uma estrela para guiar por ela';

  @override
  String get previewStarPicked =>
      'Estrela guia escolhida. Toque nela de novo para limpar';

  @override
  String get guideAdvancedSettings => 'Configurações avançadas do guia…';

  @override
  String get planGuiding => 'Guiagem';

  @override
  String get planGuidingOffHint =>
      'Sem guiagem: ela é parada antes de a montagem ir até lá. Use exposições curtas.';

  @override
  String get planNotGuided => 'sem guiagem';

  @override
  String get planFlatsHint =>
      'Após o alvo: logo após o último quadro, no ângulo do rotador. Fim da noite: após o último alvo. Sem painel a sessão pede uma tela antes.';

  @override
  String get calibrationLibraryNoCamera => 'câmera não registrada';

  @override
  String get calibrationStartQueue =>
      'Os quadros de calibração estão na fila após os seus alvos. Iniciar a fila agora?';

  @override
  String get calibrationStartQueueNow => 'Iniciar fila';

  @override
  String get calibrationQueueWaits =>
      'Os quadros de calibração estão na fila após os seus alvos. Inicie a fila quando o plano em andamento terminar.';

  @override
  String imagingMosaicHelp(int min, int max) {
    return 'Classifica o enquadramento do Céu desta noite para um mosaico com esta quantidade de painéis ($min–$max em cada direção). 1×1 é um único quadro.';
  }

  @override
  String get imagingMosaicTilesAcross =>
      'Painéis do mosaico na horizontal (Céu desta noite)';

  @override
  String get imagingMosaicTilesDown =>
      'Painéis do mosaico na vertical (Céu desta noite)';

  @override
  String tonightSkyMosaicFraming(int across, int down) {
    return 'Enquadramento para um mosaico $across×$down';
  }

  @override
  String get libraryTagsCommaSeparated => 'Separadas por vírgula';

  @override
  String get librarySessionWorking => 'Processando os arquivos desta sessão';

  @override
  String get libraryDeleteAllFiles => 'Excluir todos os arquivos';

  @override
  String libraryDeleteAllTitle(int count, String target) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Excluir todos os $count arquivos? ($target)',
      one: 'Excluir o único arquivo? ($target)',
    );
    return '$_temp0';
  }

  @override
  String get libraryThisSession => 'esta sessão';

  @override
  String libraryDeleteAllStarted(String date) {
    return 'A sessão começou em $date.';
  }

  @override
  String libraryDeleteAllTargets(String targets) {
    return 'Ela contém $targets.';
  }

  @override
  String get libraryDeleteAllBody =>
      'As fotos e os quadros de calibração dela são excluídos do disco do setup para sempre, também os que um filtro da lista esconde. Não é possível desfazer. Arquivos em um disco que não está conectado continuam nele.';

  @override
  String get libraryDeleteAllCancel => 'Cancelar';

  @override
  String libraryDeleteAllConfirm(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Excluir $count arquivos',
      one: 'Excluir 1 arquivo',
    );
    return '$_temp0';
  }

  @override
  String libraryDeleteAllDone(int count, String target) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count arquivos removidos da Biblioteca: $target.',
      one: '1 arquivo removido da Biblioteca: $target.',
      zero: 'Nenhum arquivo removido da Biblioteca: $target.',
    );
    return '$_temp0';
  }

  @override
  String libraryDeleteAllStopped(int deleted, int count, String why) {
    return 'A exclusão parou. Pelo menos $deleted de $count arquivos já foram excluídos. $why';
  }

  @override
  String get rigSetupTitle => 'Configuração do setup';

  @override
  String get rigSetupIntro =>
      'Antes da primeira noite, o Ara precisa de alguns dados deste setup.';

  @override
  String get rigSetupSite => 'Local';

  @override
  String get rigSetupSiteMissing => 'Latitude e longitude não definidas.';

  @override
  String get rigSetupSiteAction => 'Definir local';

  @override
  String get rigSetupOptics => 'Câmera principal e telescópio';

  @override
  String get rigSetupOpticsMissing =>
      'O sensor ou a distância focal não está definido.';

  @override
  String get rigSetupOpticsAction => 'Configurar ótica';

  @override
  String get rigSetupGuideScope => 'Luneta guia';

  @override
  String get rigSetupGuideScopeMissing =>
      'A distância focal da guiagem ou o tamanho do pixel da câmera de guiagem não está definido.';

  @override
  String get rigSetupGuideScopeAction => 'Definir luneta guia';

  @override
  String get rigSetupCalibration => 'Calibração do guia';

  @override
  String get rigSetupCalibrationMissing =>
      'Ainda não calibrado, ou o Ara pede para calibrar de novo.';

  @override
  String get rigSetupCalibrationConnect =>
      'Conecte a Câmera (guiagem) em Ajustes › Dispositivos para verificar a calibração do guia.';

  @override
  String get rigSetupCalibrationAction => 'Abrir modo Guia';

  @override
  String get rigSetupItemDone => 'Pronto';

  @override
  String get rigSetupNotNow => 'Agora não';

  @override
  String rigSetupProgress(int done, int total) {
    return '$done de $total prontos';
  }

  @override
  String rigSetupNext(String item) {
    return 'Próximo: $item';
  }

  @override
  String get rigSetupDonePill => 'Setup configurado';

  @override
  String get rigSetupGuiderAction => 'Abrir o guia';

  @override
  String rigSetupAlsoInChecklist(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Também no topo do Checklist até os quatro ficarem prontos.',
      two: 'Também no topo do Checklist até os dois ficarem prontos.',
    );
    return '$_temp0';
  }

  @override
  String get checklistConnect => 'Conectar os dispositivos';

  @override
  String get checklistConnectAbout =>
      'Uma sessão precisa pelo menos da montagem e da câmera principal. Use os ícones de equipamento na barra superior para conectar; cada linha abaixo leva às configurações daquele dispositivo.';

  @override
  String get checklistGuiderNotSetUp =>
      'O guia ainda não foi configurado — o alinhamento polar e a guiagem precisam dele. O assistente passa por câmera, óptica, montagem e darks em poucos minutos.';

  @override
  String get checklistGuiderNeeded =>
      'O alinhamento polar também precisa da câmera de guiagem (pelo guia).';

  @override
  String get checklistGuiderSetUp => 'Configurar o guia…';

  @override
  String get checklistGuiderAgain => 'Refazer o assistente do guia…';

  @override
  String get checklistGuiderSettings => 'Todas as configurações do guia…';

  @override
  String get checklistConnecting => 'Conectando…';

  @override
  String get checklistConfigure => 'Configurar…';

  @override
  String get checklistCalibrationPane =>
      'Os darks, os flats e a biblioteca de darks ficam na tela de calibração. Uma boa biblioteca serve para várias noites — capture quando o seu trem óptico ou as configurações da câmera mudarem.';

  @override
  String get checklistOpenCalibration => 'Abrir a calibração';

  @override
  String get checklistMountCameraConnected => 'Montagem e câmera conectadas';

  @override
  String get checklistMountCameraNotConnected =>
      'Montagem e câmera não conectadas';

  @override
  String get checklistCameraNotConnected => 'Câmera não conectada';

  @override
  String get checklistMountNotConnected => 'Montagem não conectada';

  @override
  String checklistInFocusAt(String hfr, String position) {
    return 'Em foco — HFR $hfr em $position';
  }

  @override
  String get checklistFocusFailed => 'O foco automático falhou — veja o painel';

  @override
  String get checklistFocusPending =>
      'Telescópio principal e câmera de guiagem';

  @override
  String checklistAlignedAt(String error) {
    return 'Alinhado — a $error′ do polo';
  }

  @override
  String get checklistAligned => 'Alinhado';

  @override
  String get checklistAligning => 'Alinhamento em andamento…';

  @override
  String get checklistAlignFailed => 'O alinhamento falhou — veja o painel';

  @override
  String get checklistNotAligned => 'Não alinhado nesta sessão';

  @override
  String get checklistCalibration => 'Quadros de calibração';

  @override
  String get checklistCalibrationAbout =>
      'Opcional — darks, flats e a biblioteca de darks';

  @override
  String get checklistSleepUnread => 'Não foi possível ler a verificação';

  @override
  String get checklistSleepPending =>
      'A verificação pré-voo, uma vez antes de dormir';

  @override
  String get checklistSleepFailure => 'Algo precisa de atenção — veja o painel';

  @override
  String get checklistSleepAnsweredWarnings => 'Respondida hoje, com avisos';

  @override
  String get checklistSleepGood => 'Tudo certo esta noite';

  @override
  String get checklistSleepWarnings => 'Há avisos para ver antes de dormir';

  @override
  String get checklistSleepOk => 'Nenhum problema encontrado';

  @override
  String faultGroupCount(int count) {
    return '$count vezes';
  }

  @override
  String faultGroupSpan(String first, String last) {
    return 'Primeira $first · última $last';
  }

  @override
  String faultGroupUnresolved(int count) {
    return '$count sem solução';
  }

  @override
  String get faultGroupRecovered => 'recuperado';

  @override
  String get faultGroupReleased => 'liberado — desconectado à mão';

  @override
  String get focuserPosition => 'Posição';

  @override
  String get focuserSetZero => 'Definir zero';

  @override
  String get focuserSetZeroButton => 'Definir zero…';

  @override
  String get focuserSetZeroHint =>
      'Torna a posição atual 0. O focalizador não se move.';

  @override
  String focuserSetZeroAsk(String position) {
    return 'Tornar $position o novo 0? A última posição do foco automático e os passos do plano que movem para uma posição fixa ficarão $position passos fora até o próximo foco automático. Os deslocamentos dos filtros continuam iguais.';
  }

  @override
  String get focuserCalibrate => 'Calibrar curso';

  @override
  String get focuserCalibrateButton => 'Calibrar';

  @override
  String get focuserCalibrateHint =>
      'O focalizador vai até os dois batentes e define 0 no interno. Antes, tire o que puder encostar.';

  @override
  String get focuserCalibrating => 'Indo até os dois batentes…';

  @override
  String get focuserCalibrated => 'Calibrado';

  @override
  String get focuserCouldntSetZero =>
      'Não foi possível definir o zero do focalizador';

  @override
  String get focuserCouldntCalibrate =>
      'Não foi possível calibrar o focalizador';

  @override
  String get shellLoadingSky => 'Carregando o céu…';

  @override
  String statsIntegrationCaption(int lights, int sessions) {
    return '$lights quadros de luz em $sessions sessões';
  }

  @override
  String get statsNamedTargets => 'Alvos com nome';

  @override
  String get statsTotalIntegration => 'Integração total';

  @override
  String get statsBadgeEarned => 'Conquistado';

  @override
  String get settingsSectionLoading =>
      'Carregando estas configurações do seu setup…';

  @override
  String get settingsSectionNotLoaded =>
      'Não carregado — estas configurações estão no seu setup e ele não respondeu.';

  @override
  String get settingsSectionRetry => 'Tentar de novo';

  @override
  String get settingsSectionConflict =>
      'Estas configurações foram alteradas em outro dispositivo. Nada foi salvo. Recarregue para ver os novos valores (suas alterações aqui serão substituídas).';

  @override
  String get settingsSectionReload => 'Recarregar';

  @override
  String get companionTimeOfferQuestion =>
      'O setup ainda não tem hora nem local. Enviar a localização e a hora deste celular?';

  @override
  String get companionTimeOfferNotNow => 'Agora não';

  @override
  String get companionTimeOfferSend => 'Enviar';

  @override
  String get companionTimeOfferSent =>
      'Localização e hora deste celular enviadas';

  @override
  String get companionTimeOfferNoGps =>
      'Não foi possível obter a localização deste celular';

  @override
  String get safetyAlarmPhoneNote =>
      'Este celular toca e vibra. Deixe o app aberto, a tela ligada e o volume alto.';

  @override
  String get safetyAlarmPhoneNoteSilent =>
      'Este celular vibra. Deixe o app aberto e a tela ligada.';

  @override
  String alarmSoundNoPlugins(String plugins) {
    return 'Sem som de alarme. Instale os plugins $plugins do GStreamer neste computador.';
  }

  @override
  String get alarmSoundNoOutput =>
      'Sem som de alarme. Este computador não tem alto-falante nem outra saída de som.';

  @override
  String get alarmSoundFailed =>
      'Sem som de alarme. Este aparelho não conseguiu tocar.';

  @override
  String get safetyAlarmEmergencyAbort => 'Abortar em emergência';

  @override
  String get firstRunTitle => 'Conectar ao OpenAstro Ara';

  @override
  String get firstRunRescanTooltip => 'Procurar servidores de novo';

  @override
  String get firstRunRigsFound => 'Setups encontrados na sua rede';

  @override
  String get firstRunLooking =>
      'Procurando servidores… nova busca a cada poucos segundos.\nSe o seu não aparecer, arraste para baixo, toque em ⟳ (canto superior direito) ou adicione manualmente abaixo.';

  @override
  String get firstRunAddManually => 'Ou adicione manualmente:';

  @override
  String get firstRunHostLabel => 'Host ou IP';

  @override
  String get firstRunPortLabel => 'Porta';

  @override
  String get firstRunUse => 'Usar';

  @override
  String get firstRunPlanOffline =>
      'Planejar offline — monte sua noite sem um servidor';

  @override
  String firstRunConnectedTo(String name) {
    return 'Conectado a $name';
  }

  @override
  String firstRunServerVersion(String version) {
    return 'Versão do servidor: $version';
  }

  @override
  String firstRunApiVersion(String version) {
    return 'Versão da API: $version';
  }

  @override
  String firstRunAddress(String address) {
    return 'Endereço: $address';
  }

  @override
  String get firstRunContinue => 'Continuar';

  @override
  String firstRunConnecting(String address) {
    return 'Conectando a $address…';
  }

  @override
  String get firstRunRemoteRigs => 'Seus setups pelo Tailscale';

  @override
  String firstRunForgetRemote(String host) {
    return 'Esquecer $host';
  }

  @override
  String get firstRunRememberRemote =>
      'Lembrar este nome do Tailscale neste dispositivo';

  @override
  String firstRunRemoteAnotherRig(String name) {
    return 'Este não é o setup que você salvou aqui como $name. Ele foi configurado de novo, ou o nome agora é de outro computador. Continue somente se for o seu.';
  }

  @override
  String get firstRunRemoteNoAnswer =>
      'Verifique se o Tailscale está ligado, aqui e no setup, e se os dois estão na mesma rede do Tailscale.';

  @override
  String firstRunConnectionFailed(String address) {
    return 'Falha na conexão: $address';
  }

  @override
  String get launchTitle => 'OpenAstro Ara';

  @override
  String launchRig(String name) {
    return 'Setup: $name';
  }

  @override
  String get launchChooseRig => 'Escolher outro setup';

  @override
  String get launchRetry => 'Tentar de novo';

  @override
  String get launchOr => 'ou';

  @override
  String get launchAddProfile => 'Adicionar um perfil';

  @override
  String get launchImportProfile => 'Importar perfil';

  @override
  String get launchNoProfiles =>
      'Nenhum perfil ainda — adicione ou importe um para começar.';

  @override
  String get launchActiveProfile => 'Perfil ativo:';

  @override
  String launchDeleteProfile(String name) {
    return 'Excluir \"$name\"';
  }

  @override
  String get launchImage => 'Capturar';

  @override
  String get offlineTitle => 'OpenAstro Ara';

  @override
  String get offlineSubtitle =>
      'Planejando offline — nenhum servidor conectado';

  @override
  String get offlineNoProfiles =>
      'Nenhum perfil está salvo neste dispositivo — o planejamento offline precisa de um. Conecte-se ao seu servidor uma vez e configure um perfil antes.';

  @override
  String get offlineBackToSetup => 'Voltar à configuração do servidor';

  @override
  String get offlinePlanWithProfile => 'Planejar com o perfil:';

  @override
  String get offlineUnnamedProfile => '(perfil sem nome)';

  @override
  String get offlineNotCached =>
      'As configurações de equipamento deste perfil ainda não foram salvas (ele nunca esteve ativo com a conexão) — o planejamento usará os padrões.';

  @override
  String offlineGearCached(String age) {
    return 'Equipamento salvo $age — reconecte para atualizar se o seu setup mudou.';
  }

  @override
  String get offlineAgeJustNow => 'agora há pouco';

  @override
  String offlineAgeHours(int hours) {
    return 'há $hours h';
  }

  @override
  String offlineAgeDays(int days) {
    return 'há $days dias';
  }

  @override
  String get offlinePlan => 'Planejar';

  @override
  String get appShellTabPlanning => 'Planejamento';

  @override
  String get appShellTabChecklist => 'Checklist';

  @override
  String get appShellTabSequence => 'Sequência';

  @override
  String get appShellTabLive => 'Ao vivo';

  @override
  String get appShellTabSettings => 'Configurações';

  @override
  String appShellSearchSettings(String shortcut) {
    return 'Buscar configurações ($shortcut)';
  }

  @override
  String appShellNightModeOnTip(String shortcut) {
    return 'Modo noturno ativado ($shortcut)';
  }

  @override
  String appShellNightModeTip(String shortcut) {
    return 'Modo noturno ($shortcut)';
  }

  @override
  String get appShellHelp => 'Ajuda e relatar um problema';

  @override
  String get appShellLauncherLibrary => 'Biblioteca de imagens';

  @override
  String get appShellLauncherCalibration => 'Calibração';

  @override
  String get appShellLauncherLaunchpad => 'Plataforma de lançamento';

  @override
  String get appShellLauncherWizard => 'Executar assistente de perfil';

  @override
  String wizardMissingScreen(int step) {
    return 'Falta o construtor da tela da etapa $step';
  }

  @override
  String wizardTitle(int step, int total) {
    return 'Configurar perfil · Etapa $step de $total';
  }

  @override
  String get wizardSaveExit => 'Salvar e sair';

  @override
  String wizardSavedWithNotes(String notes) {
    return 'Perfil salvo. $notes';
  }

  @override
  String wizardNoteDeviceGone(String device) {
    return '$device: o dispositivo atribuído não está mais no AlpacaBridge.';
  }

  @override
  String get wizardNoteGuiderNotPushed =>
      'O perfil não foi enviado ao guia. Quando ele responder, envie-o em Configurações → OpenAstro Guider (o botão do guia na barra superior).';

  @override
  String wizardSavedLocally(String name) {
    return '\"$name\" foi salvo neste dispositivo. Ele será aplicado ao seu setup na próxima vez que você se conectar.';
  }

  @override
  String get wizardActionSaveProfile => 'salvar o perfil';

  @override
  String get wizardSaveFailed =>
      'Não foi possível salvar o perfil. Tente de novo.';

  @override
  String get wizardSaveLocallyFailed =>
      'Não foi possível salvar o perfil neste dispositivo. Tente de novo.';

  @override
  String get wizardSaveProfile => 'Salvar perfil';

  @override
  String get wizardNext => 'Avançar';

  @override
  String get wizardBack => 'Voltar';

  @override
  String get wizardSkipDefaults => 'Pular — usar padrões';

  @override
  String get wizardSkipBlocked =>
      'Resolva o problema desta tela para continuar.';

  @override
  String get wizardNextBlocked => 'Corrija o campo destacado para continuar.';

  @override
  String get wizardDoneTitle => 'Perfil salvo';

  @override
  String get wizardDoneHeading => 'Tudo pronto';

  @override
  String get wizardDoneBody =>
      'Seu perfil foi salvo e está ativo. A biblioteca de darks está sendo capturada em segundo plano — ela termina no servidor mesmo que você saia agora.';

  @override
  String get wizardDoneFinish => 'Concluir';

  @override
  String get wizardStageWelcome => 'Boas-vindas';

  @override
  String get wizardStageConnect => 'Conexão';

  @override
  String get wizardStageEquipment => 'Seu equipamento';

  @override
  String get wizardStageGuiding => 'Guiagem';

  @override
  String get wizardStageDone => 'Pronto';

  @override
  String get wizardTitleBasics => 'Nome do perfil e local';

  @override
  String get wizardTitleConnect => 'Conectar ao AlpacaBridge';

  @override
  String get wizardTitleReview => 'Revisar e salvar';

  @override
  String wizardKitStage(int stage, String label) {
    return 'Fase $stage — $label';
  }

  @override
  String get wizardKitSkipped =>
      'Esta tela foi pulada — os padrões serão usados até você revisá-la em Configurações.';

  @override
  String get wizardKitResetOnSave => 'Restaurar o padrão ao salvar';

  @override
  String get numberUnreadable => 'Digite um número.';

  @override
  String get numberNotWhole => 'Digite um número inteiro.';

  @override
  String get wizardBasicsIntro =>
      'Dê um nome a este perfil e (opcionalmente) defina seu local de observação. Tudo aqui pode ser alterado depois em Configurações.';

  @override
  String get wizardBasicsBefore =>
      'Antes de começar: ligue sua montagem e o restante do equipamento, confirme que estão acessíveis na mesma rede local do servidor e que todos os dispositivos já estão configurados no AlpacaBridge — o assistente descobre o equipamento ao vivo nas próximas etapas e só encontra o que o AlpacaBridge expõe.';

  @override
  String get wizardBasicsProfileName => 'Nome do perfil';

  @override
  String get wizardBasicsProfileNameHint => 'ex.: Quintal Novo México';

  @override
  String get wizardBasicsSiteName => 'Nome do local';

  @override
  String get wizardBasicsSiteNameHint => 'ex.: Novo México, EUA';

  @override
  String get wizardBasicsLocation => 'Localização (opcional)';

  @override
  String get wizardBasicsFillGps => 'Preencher pelo GPS';

  @override
  String get wizardBasicsGpsTip =>
      'Dica: conecte um GPS USB a este computador e ative Configurações → Where you observe → GPS on this computer. Não precisa de GPS na montagem.';

  @override
  String get wizardBasicsGpsEdited =>
      'Uma localização foi encontrada, mas você editou os campos do local enquanto ela era buscada — nada foi sobrescrito. Toque em Preencher pelo GPS de novo para aplicá-la.';

  @override
  String wizardBasicsGpsFilled(String source) {
    return 'Preenchido com $source.';
  }

  @override
  String gpsFillDongle(String device) {
    return 'o GPS USB ligado a $device';
  }

  @override
  String gpsFillDongleEnabled(String device) {
    return 'o GPS USB ligado a $device (agora ativado em Configurações → Where you observe → Time sync)';
  }

  @override
  String gpsFillRigPosition(String source) {
    return 'a última posição conhecida do setup (fonte: $source)';
  }

  @override
  String gpsFillOwnLocation(String device) {
    return 'a localização que $device informou';
  }

  @override
  String gpsFillNoServer(String what) {
    return 'Sem servidor conectado, $what';
  }

  @override
  String gpsFillRigUnread(String what) {
    return 'Não foi possível ler a posição do setup, $what';
  }

  @override
  String gpsFillRigNone(String what) {
    return 'O setup ainda não tem posição, $what';
  }

  @override
  String gpsFillNoLocation(String device) {
    return 'e $device não informou uma localização.';
  }

  @override
  String gpsFillBlocked(String device) {
    return 'e $device está com a permissão de localização bloqueada.';
  }

  @override
  String gpsFillStale(String device, int minutes) {
    return 'e a localização que $device informou é antiga ($minutes min), então não foi preenchida.';
  }

  @override
  String gpsFillTooSlow(String device) {
    return 'e $device não obteve uma posição a tempo.';
  }

  @override
  String get gpsFillAllowMac =>
      'Abra Ajustes do Sistema → Privacidade e Segurança → Serviços de Localização e permita o OpenAstro Ara; depois clique de novo em Preencher pelo GPS.';

  @override
  String get gpsFillAllowWindows =>
      'Abra Configurações → Privacidade e segurança → Localização e permita que aplicativos da área de trabalho acessem sua localização; depois clique de novo em Preencher pelo GPS.';

  @override
  String get gpsFillAllowLinux =>
      'No Linux não há um serviço de localização do sistema para usar — conecte um GPS USB a este computador (Configurações → Where you observe → GPS on this computer).';

  @override
  String get gpsFillAllowAndroid =>
      'Abra Configurações → Apps → OpenAstro Ara → Permissões → Localização e permita durante o uso do app; depois toque de novo em Preencher pelo GPS.';

  @override
  String get gpsFillAllowApple =>
      'Abra Ajustes → Privacidade e Segurança → Serviços de Localização → OpenAstro Ara e permita Durante o Uso do App; depois toque de novo em Preencher pelo GPS.';

  @override
  String get gpsFillNoFixPhone =>
      'Verifique se a localização está ligada e tente de novo com o céu visível.';

  @override
  String get gpsFillNoFixDesktop =>
      'A localização de um computador precisa de uma rede — conecte-se a uma ou ligue um GPS USB a este computador (Configurações → Where you observe → GPS on this computer).';

  @override
  String get gpsFillSave => 'Toque em Salvar para manter.';

  @override
  String get wizardBasicsLatitude => 'Latitude (°)';

  @override
  String wizardBasicsRange(int min, int max) {
    return 'Digite de $min a $max.';
  }

  @override
  String get wizardBasicsNorthPositive => 'Norte positivo.';

  @override
  String get wizardBasicsLongitude => 'Longitude (°)';

  @override
  String get wizardBasicsEastPositive => 'Leste positivo.';

  @override
  String get wizardBasicsAltitude => 'Altitude (m)';

  @override
  String get wizardBasicsBortle => 'Classe Bortle (1-9)';

  @override
  String get wizardBasicsBortleHelper =>
      'Escuridão do céu: 1 mais escuro, 9 centro de cidade. Usada como o brilho do céu.';

  @override
  String get wizardBasicsBortleError => 'Digite um número inteiro de 1 a 9.';

  @override
  String get wizardBasicsSqm => 'Leitura SQM (mag/arcsec²)';

  @override
  String wizardBasicsSqmHelper(int bortle) {
    return 'Brilho do céu de um medidor ou do lightpollutionmap, de 16 a 22,5. Classe Bortle derivada: $bortle.';
  }

  @override
  String get wizardBasicsSkyBortle => 'Classe Bortle';

  @override
  String get wizardBasicsSkySqm => 'Leitura SQM';

  @override
  String sitePanelDerivedBortle(int bortle) {
    return 'Classe Bortle derivada: $bortle';
  }

  @override
  String get wizardBasicsSqmError => 'Digite um valor de 16 a 22,5.';

  @override
  String get wizardBasicsTimezone => 'Fuso horário';

  @override
  String get wizardBasicsTimezoneHint => 'ex.: America/Sao_Paulo';

  @override
  String get wizardBasicsTimezoneHelper =>
      'Preenchido automaticamente a partir das coordenadas — só altere para ver um setup remoto em outro fuso.';

  @override
  String get wizardReviewIntro =>
      'Confira seu novo perfil. Toque em Editar para voltar e alterar uma seção; depois escolha Salvar perfil. Você também pode mudar estas configurações depois.';

  @override
  String get wizardReviewSecBasics => 'Dados do perfil';

  @override
  String get wizardReviewSecConnection => 'Conexão';

  @override
  String get wizardReviewSecEquipment => 'Equipamento';

  @override
  String get wizardReviewSecTelescope => 'Telescópio';

  @override
  String get wizardReviewSecCamera => 'Câmera';

  @override
  String get wizardReviewSecFilterWheel => 'Roda de filtros';

  @override
  String get wizardReviewSecFocuser => 'Focalizador';

  @override
  String get wizardReviewSecMount => 'Montagem';

  @override
  String get wizardReviewSecRotator => 'Rotador';

  @override
  String get wizardReviewSecGuider => 'OpenAstro Guider';

  @override
  String get wizardReviewSecPlateSolving => 'Plate solving';

  @override
  String get wizardReviewSecAutofocus => 'Autofoco';

  @override
  String get wizardReviewSecFileSaving => 'Salvamento de arquivos';

  @override
  String get wizardReviewSecImaging => 'Padrões de captura';

  @override
  String get wizardReviewSecSafety => 'Segurança';

  @override
  String get wizardReviewSecSite => 'Preferências do local';

  @override
  String get wizardReviewEdit => 'Editar';

  @override
  String get wizardReviewDefaultsLater => 'Altere depois em Configurações';

  @override
  String get wizardReviewSkipped => 'Você pulou esta etapa.';

  @override
  String get wizardReviewNoRig =>
      'Nenhum setup conectado: o Ara mostra só o que você informou. Seu setup preenche o resto quando se conectar.';

  @override
  String get wizardReviewReadFailed =>
      'O Ara não conseguiu ler as configurações do seu setup, então alguns valores abaixo ainda não são conhecidos. Você ainda pode salvar.';

  @override
  String get wizardReviewTryAgain => 'Tentar de novo';

  @override
  String get wizardReviewAraDefault => 'Padrão do Ara';

  @override
  String get wizardReviewNotKnown => 'Ainda não se sabe';

  @override
  String get wizardReviewYes => 'Sim';

  @override
  String get wizardReviewNo => 'Não';

  @override
  String get wizardReviewNone => 'Nenhum';

  @override
  String get wizardReviewAutomatic => 'Automático';

  @override
  String get wizardReviewAraPicks => 'Escolhido pelo Ara';

  @override
  String get wizardReviewRowName => 'Nome';

  @override
  String get wizardReviewRowSiteName => 'Nome do local';

  @override
  String get wizardReviewRowLatitude => 'Latitude';

  @override
  String get wizardReviewRowLongitude => 'Longitude';

  @override
  String get wizardReviewRowAltitude => 'Altitude';

  @override
  String get wizardReviewRowTimeZone => 'Fuso horário';

  @override
  String get wizardReviewBridgeFound => 'Encontrado automaticamente';

  @override
  String get wizardReviewBridgeLater =>
      'O Ara vai procurá-lo quando se conectar';

  @override
  String get wizardReviewRowAssigned => 'Atribuídos';

  @override
  String get wizardReviewNoneAssigned => 'Nenhum atribuído';

  @override
  String get wizardReviewSlotCamera => 'Câmera';

  @override
  String get wizardReviewSlotFilterWheel => 'Roda de filtros';

  @override
  String get wizardReviewSlotFocuser => 'Focalizador';

  @override
  String get wizardReviewSlotMount => 'Montagem';

  @override
  String get wizardReviewSlotRotator => 'Rotador';

  @override
  String get wizardReviewSlotDome => 'Cúpula';

  @override
  String get wizardReviewSlotWeather => 'Estação meteorológica';

  @override
  String wizardReviewSlotSwitches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Switches ×$count',
      one: 'Switch',
    );
    return '$_temp0';
  }

  @override
  String get wizardReviewSlotSafety => 'Monitor de segurança';

  @override
  String get wizardReviewSlotFlatPanel => 'Painel de flat';

  @override
  String get wizardReviewRowFocalLength => 'Distância focal';

  @override
  String get wizardReviewRowAperture => 'Abertura';

  @override
  String get wizardReviewRowReducer => 'Redutor / Barlow';

  @override
  String get wizardReviewRowFocalRatio => 'Razão focal';

  @override
  String get wizardReviewRowCooling => 'Temperatura alvo';

  @override
  String get wizardReviewRowWarmup => 'Aquecer no final';

  @override
  String get wizardReviewRowGain => 'Ganho';

  @override
  String get wizardReviewCameraOwn => 'O da própria câmera';

  @override
  String get wizardReviewRowOffset => 'Offset';

  @override
  String get wizardReviewRowBinning => 'Binning';

  @override
  String get wizardReviewRowPixelSize => 'Tamanho do pixel';

  @override
  String get wizardReviewRowReadNoise => 'Ruído de leitura';

  @override
  String get wizardReviewRowPeakQe => 'QE de pico';

  @override
  String get wizardReviewRowFilters => 'Filtros';

  @override
  String get wizardReviewFiltersNone => 'Nenhum com nome ainda';

  @override
  String get wizardReviewRowStepSize => 'Tamanho do passo';

  @override
  String get wizardReviewStepSizeNotReported =>
      'Não informado pelo focalizador';

  @override
  String get wizardReviewRowBacklashIn => 'Folga para dentro';

  @override
  String get wizardReviewRowBacklashOut => 'Folga para fora';

  @override
  String get wizardReviewBacklashNone => 'Nenhuma';

  @override
  String wizardReviewSteps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count passos',
      one: '1 passo',
      zero: '0 passos',
    );
    return '$_temp0';
  }

  @override
  String get wizardReviewRowSlewRate => 'Velocidade de movimento';

  @override
  String get wizardReviewRowFlip => 'Virada de meridiano';

  @override
  String get wizardReviewFlipAuto => 'Auto';

  @override
  String get wizardReviewFlipPrompt => 'Avisar-me';

  @override
  String get wizardReviewFlipNever => 'Nunca';

  @override
  String get wizardReviewRowSettle => 'Tempo de estabilização';

  @override
  String get wizardReviewRowRange => 'Faixa';

  @override
  String get wizardReviewRowReversed => 'Invertido';

  @override
  String get wizardReviewRowGuiderAddress => 'Endereço';

  @override
  String get wizardReviewRowDither => 'Dithering';

  @override
  String wizardReviewDitherPx(String pixels) {
    return '$pixels pixels da câmera principal';
  }

  @override
  String get wizardReviewRowSettleTolerance => 'Tolerância de estabilização';

  @override
  String get wizardReviewRowSolver => 'Solver';

  @override
  String get wizardReviewBuiltIn => 'Já incluído';

  @override
  String get wizardReviewRowStarDatabase => 'Banco de estrelas';

  @override
  String get wizardReviewStandardFolder => 'Pasta padrão no setup';

  @override
  String get wizardReviewRowSearchRadius => 'Raio de busca';

  @override
  String get wizardReviewRowDownsample => 'Redução da imagem';

  @override
  String get wizardReviewRowExposure => 'Exposição';

  @override
  String get wizardReviewRowFocusSteps => 'Passos';

  @override
  String wizardReviewStepsEachSide(int count) {
    return '$count de cada lado do foco';
  }

  @override
  String get wizardReviewRowFolder => 'Pasta';

  @override
  String get wizardReviewRowFormat => 'Formato';

  @override
  String get wizardReviewRowCompression => 'Compressão';

  @override
  String get wizardReviewCompressionOn => 'Ativada, sem perda de qualidade';

  @override
  String get wizardReviewCompressionOff => 'Desativada';

  @override
  String get wizardReviewCompressionFits =>
      'Sem compressão (arquivos FITS nunca têm)';

  @override
  String get wizardReviewRowFileNames => 'Nomes dos arquivos';

  @override
  String wizardReviewFileNameExample(String path) {
    return 'Por exemplo: $path';
  }

  @override
  String get wizardReviewRowFrameType => 'Tipo de quadro';

  @override
  String get wizardReviewFrameLight => 'Light';

  @override
  String get wizardReviewFrameDark => 'Dark';

  @override
  String get wizardReviewFrameBias => 'Bias';

  @override
  String get wizardReviewFrameFlat => 'Flat';

  @override
  String get wizardReviewRowUnsafe => 'Quando ficar inseguro';

  @override
  String get wizardReviewUnsafePause =>
      'Pausar o plano, estacionar e fechar a cúpula';

  @override
  String get wizardReviewUnsafePark => 'Estacionar; o plano continua';

  @override
  String get wizardReviewUnsafeAbort => 'Interromper o plano e estacionar';

  @override
  String get wizardReviewUnsafeIgnore => 'Nada; a captura continua';

  @override
  String get wizardReviewRowSafeAgain => 'Quando voltar a ser seguro';

  @override
  String wizardReviewResumeAfter(int minutes) {
    return 'Continuar após $minutes min; com cúpula, só se ela estiver aberta';
  }

  @override
  String get wizardReviewStayPaused => 'Ficar pausado até você retomar';

  @override
  String get wizardReviewRowHorizon => 'Altitude mínima do alvo';

  @override
  String get wizardReviewOwnHorizon => 'Seu horizonte medido';

  @override
  String get wizardReviewRowTwilight => 'Escuro o bastante em';

  @override
  String get wizardReviewTwilightCivil =>
      'Crepúsculo civil (sol 6° abaixo do horizonte)';

  @override
  String get wizardReviewTwilightNautical =>
      'Crepúsculo náutico (sol 12° abaixo do horizonte)';

  @override
  String get wizardReviewTwilightAstronomical =>
      'Crepúsculo astronômico (sol 18° abaixo do horizonte)';

  @override
  String get wizardReviewSolverTitle => 'Banco de estrelas do plate solver';

  @override
  String get wizardReviewRecheck => 'Verificar de novo';

  @override
  String get wizardReviewSolverNoRig =>
      'Nenhum setup ao alcance: o banco de estrelas é escolhido quando o perfil chegar a um setup.';

  @override
  String get wizardReviewSolverWorking => 'Calculando o campo de visão…';

  @override
  String wizardReviewSolverDownload(String size) {
    return 'Baixar após a configuração ($size, o setup precisa de internet uma vez)';
  }

  @override
  String get wizardReviewSolverDownloadNote =>
      'Roda em segundo plano no setup; o progresso fica em Configurações → Dados do céu.';

  @override
  String wizardReviewSolverTooNarrow(String field, String reason) {
    return '$field — não é possível fazer plate solve. $reason';
  }

  @override
  String get wizardReviewRoleGuideCamera => 'Câmera de guiagem';

  @override
  String get wizardReviewRoleCamera => 'Câmera';

  @override
  String wizardReviewSolverField(String role, String fov, String band) {
    return '$role: campo de $fov° ($band)';
  }

  @override
  String get wizardReviewAlreadyOnRig => 'já no setup';

  @override
  String get wizardDiscoveryIntro =>
      'O ARA fala apenas ASCOM Alpaca. Usuários de INDI/INDIGO se conectam por uma ponte (AlpacaPi, servidor Alpaca -A do INDIGO Sky). Deixe o endereço em branco para o Ara descobrir os dispositivos automaticamente por UDP.';

  @override
  String get wizardDiscoveryAddressLabel => 'Endereço do AlpacaBridge';

  @override
  String get wizardDiscoveryAddressHint =>
      'descoberta automática (UDP 32227) — ou host:porta para substituir';

  @override
  String get wizardDiscoveryDetecting => 'Detectando…';

  @override
  String get wizardDiscoveryRetryDetection => 'Detectar de novo';

  @override
  String get wizardDiscoveryNotDetected => 'AlpacaBridge não detectado.';

  @override
  String get wizardDiscoveryNotDetectedBody =>
      'O AlpacaBridge é o hub de equipamentos do ARA. Ele deveria ter sido instalado junto com o ARA Core via apt. Se não foi, instale-o no host do Ara e tente de novo:';

  @override
  String wizardDiscoveryGear(String device, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count câmeras',
      one: '1 câmera',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count montagens',
      one: '1 montagem',
    );
    String _temp2 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count focalizadores',
      one: '1 focalizador',
    );
    String _temp3 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count rodas de filtros',
      one: '1 roda de filtros',
    );
    String _temp4 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count rotadores',
      one: '1 rotador',
    );
    String _temp5 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count painéis de flat',
      one: '1 painel de flat',
    );
    String _temp6 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count cúpulas',
      one: '1 cúpula',
    );
    String _temp7 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count estações do clima',
      one: '1 estação do clima',
    );
    String _temp8 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count monitores de segurança',
      one: '1 monitor de segurança',
    );
    String _temp9 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count switches',
      one: '1 switch',
    );
    String _temp10 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count dispositivos',
      one: '1 dispositivo',
    );
    String _temp11 = intl.Intl.selectLogic(device, {
      'camera': '$_temp0',
      'mount': '$_temp1',
      'focuser': '$_temp2',
      'filterWheel': '$_temp3',
      'rotator': '$_temp4',
      'flatPanel': '$_temp5',
      'dome': '$_temp6',
      'weather': '$_temp7',
      'safetyMonitor': '$_temp8',
      'switchDevice': '$_temp9',
      'other': '$_temp10',
    });
    return '$_temp11';
  }

  @override
  String wizardDiscoveryAnd(String first, String last) {
    return '$first e $last';
  }

  @override
  String wizardDiscoveryFound(String list) {
    return 'AlpacaBridge encontrado — oferece $list. Cada um é verificado quando você o conecta nas próximas etapas.';
  }

  @override
  String get wizardDiscoveryFoundNone =>
      'AlpacaBridge encontrado — nenhum dispositivo ainda. Conecte seu equipamento e toque em Detectar de novo, ou continue e adicione depois.';

  @override
  String wizardDiscoveryDetails(String details) {
    return 'Detalhes: $details';
  }

  @override
  String get wizardDiscoverySkipTipOn =>
      'Continuar com o endereço acima; a detecção será ignorada.';

  @override
  String get wizardDiscoverySkipTipOff =>
      'Digite o host:porta da sua ponte acima para ativar.';

  @override
  String get wizardDiscoverySkipped => 'Continuando com o endereço informado.';

  @override
  String get wizardDiscoverySkip =>
      'Pular — uso um endereço de ponte fora do padrão';

  @override
  String wizardDiscoveryChoose(String slot) {
    return 'Escolher $slot';
  }

  @override
  String get wizardDiscoveryRescan => 'Procurar de novo';

  @override
  String get wizardDiscoveryNone => '— Nenhum';

  @override
  String get wizardDiscoveryNoneNote => 'Não usar este tipo de dispositivo';

  @override
  String get wizardDiscoveryFailed => 'A descoberta falhou';

  @override
  String get wizardDiscoveryNoRig =>
      'Conecte-se ao seu setup para procurar dispositivos.';

  @override
  String get wizardDiscoveryNoDevices => 'Nenhum dispositivo encontrado';

  @override
  String get wizardDiscoveryNoDevicesDetail =>
      'Confirme que o driver está em execução e acessível na sub-rede do Ara; depois procure de novo.';

  @override
  String wizardDiscoveryDeviceLine(String address, int number) {
    return '$address ·  dispositivo nº $number\nAnunciado — a conectividade é verificada quando você se conecta';
  }

  @override
  String get wizardEquipmentIntro =>
      'O Ara leu seu equipamento direto do AlpacaBridge — confirme, não digite de novo. O que estiver marcado com ⚠ é corrigido na origem: abra o dispositivo no AlpacaBridge, corrija e toque em Verificar de novo.';

  @override
  String get wizardEquipmentMount => 'Montagem (telescópio)';

  @override
  String get wizardEquipmentConditions => 'Condições de observação';

  @override
  String get wizardEquipmentOther => 'Outros equipamentos';

  @override
  String wizardEquipmentNone(String device) {
    return '$device — sem dispositivo';
  }

  @override
  String get wizardEquipmentSwitchesNone =>
      'Switches — nenhum (adicione todos os hubs de switches que seu setup usa)';

  @override
  String wizardEquipmentSwitches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Switches — $count atribuídos',
      one: 'Switches — 1 atribuído',
    );
    return '$_temp0';
  }

  @override
  String get wizardEquipmentAddSwitch => 'Adicionar switch';

  @override
  String get wizardEquipmentOpenBridge => 'Abrir no AlpacaBridge';

  @override
  String wizardEquipmentOpenFailed(String address) {
    return 'Não foi possível abrir $address — abra este endereço no navegador.';
  }

  @override
  String wizardEquipmentSearchFailed(String reason) {
    return 'A descoberta falhou: $reason Verifique o AlpacaBridge e toque em Procurar de novo.';
  }

  @override
  String wizardFactBinning(String binning) {
    return 'até $binning';
  }

  @override
  String get wizardFactSlewRate => 'Velocidade máxima de movimento';

  @override
  String get wizardFactSpecSheet => 'Ficha técnica';

  @override
  String get wizardFactCeiling => 'Limite sem guiagem';

  @override
  String wizardFactCeilingMeasured(String exposure, String date) {
    return '$exposure · medido em $date';
  }

  @override
  String wizardFactCeilingPrior(String exposure, String date) {
    return '$exposure · valor anterior mantido em $date';
  }

  @override
  String get wizardFactOffsetsRead => 'lidos da roda de filtros';

  @override
  String wizardFactStepMicrons(String size) {
    return '$size µm/passo';
  }

  @override
  String get wizardFactTempComp => 'Compensação de temperatura';

  @override
  String get wizardFactAvailable => 'disponível';

  @override
  String get wizardFactNotAvailable => 'não disponível';

  @override
  String get wizardFactOn => 'ligado';

  @override
  String get wizardFactOff => 'desligado';

  @override
  String get mountSpecEncoders => 'Encoders (sem erro periódico)';

  @override
  String get mountSpecErrorUnknown => 'Erro periódico desconhecido';

  @override
  String mountSpecError(String arcsec) {
    return 'Erro periódico de $arcsec″ p-p';
  }

  @override
  String mountSpecErrorOver(String arcsec, String seconds) {
    return 'Erro periódico de $arcsec″ p-p em $seconds s';
  }

  @override
  String mountSpecSource(String source) {
    String _temp0 = intl.Intl.selectLogic(source, {
      'manufacturer': 'fabricante',
      'measured': 'medido',
      'community': 'comunidade',
      'other': '$source',
    });
    return '$_temp0';
  }

  @override
  String get mountSpecRow => 'Ficha técnica da montagem';

  @override
  String get mountSpecPec => 'PEC disponível';

  @override
  String get mountSpecThisMount => 'Esta montagem';

  @override
  String get mountSpecNone =>
      'Sem ficha técnica para esta montagem — a primeira execução sem guiagem mede o limite com exposições cada vez mais longas.';

  @override
  String get mountSpecNoMount => 'Montagem não conectada.';

  @override
  String get mountSpecReading => 'Lendo a montagem…';

  @override
  String get mountSpecUnreadable =>
      'Não foi possível ler a montagem — verifique a conexão dela.';

  @override
  String get wizardGapSensor => 'Tamanho do pixel + geometria do sensor';

  @override
  String get wizardGapSensorHint =>
      'A câmera não informou um sensor utilizável. Defina-o no AlpacaBridge e toque em Verificar de novo.';

  @override
  String get wizardGapOpticsHint =>
      'O driver não a informa. Defina-a no AlpacaBridge e toque em Verificar de novo.';

  @override
  String get wizardGapNoSlots =>
      'A roda não informou nenhuma posição. Defina as posições no AlpacaBridge e toque em Verificar de novo.';

  @override
  String get wizardGapNoNames =>
      'Nenhuma posição tem nome. Defina os nomes no AlpacaBridge e toque em Verificar de novo.';

  @override
  String get wizardGapFocuserStep =>
      'Não informado (é comum — ex.: ZWO EAF). O autofoco trabalha em passos.';

  @override
  String get wizardGapRotatorStep => 'Não informado (é comum — ex.: ZWO CAA).';

  @override
  String get wizardGapDevice => 'Dispositivo';

  @override
  String get wizardGapDeviceHint =>
      'O dispositivo atribuído não está no AlpacaBridge agora. Verifique a alimentação e o USB e toque em Verificar de novo.';

  @override
  String get wizardGapConnectHint =>
      'O dispositivo não terminou de se conectar. Verifique-o no AlpacaBridge e toque em Verificar de novo.';

  @override
  String wizardGapReadFailed(String reason) {
    return 'A leitura do dispositivo falhou: $reason Toque em Verificar de novo para tentar outra vez.';
  }

  @override
  String get wizardManualPixelSize => 'Tamanho do pixel (µm) — manual';

  @override
  String get wizardManualPixelSizeNote =>
      'Só é necessário porque a câmera não o informou.';

  @override
  String get wizardManualFocalLength => 'Distância focal (mm) — manual';

  @override
  String get wizardManualFocalLengthNote =>
      'Só é necessária porque o driver não a informou.';

  @override
  String get wizardManualAperture => 'Abertura (mm) — manual';

  @override
  String get wizardManualFilterNames => 'Nomes dos filtros — manual';

  @override
  String get wizardManualFilterNamesNote =>
      'Só são necessários porque a roda não informou suas posições. Separados por vírgula, na ordem das posições.';

  @override
  String get wizardCameraCooling => 'Temperatura alvo (°C)';

  @override
  String get wizardCameraCoolingHint => 'ex.: -10';

  @override
  String get wizardCameraGain => 'Ganho padrão';

  @override
  String get wizardCameraOffset => 'Offset padrão';

  @override
  String get wizardCameraReadNoise => 'Ruído de leitura (e⁻)';

  @override
  String get wizardCameraReadNoiseNote =>
      'Valor da ficha técnica — o Alpaca não o informa. Serve para planejar a exposição; deixe em branco para definir depois em Configurações.';

  @override
  String get wizardCameraPeakQe => 'QE de pico (%)';

  @override
  String get wizardFocuserStep => 'Passo (µm) — opcional';

  @override
  String get wizardFocuserStepNote =>
      'Melhora o ponto de partida do autofoco; pode ficar em branco.';

  @override
  String get wizardFocuserBacklashIn => 'Folga para dentro (passos)';

  @override
  String get wizardFocuserBacklashOut => 'Folga para fora (passos)';

  @override
  String get wizardReducer => 'Fator do redutor ou Barlow';

  @override
  String get wizardReducerHint => '1 = nenhum';

  @override
  String wizardReducerNote(String example) {
    return 'Multiplica a distância focal: $example para um redutor Celestron, 2 para uma Barlow 2×. 1 = nenhum.';
  }

  @override
  String wizardReducerField(int mm, String width, String height) {
    return 'Distância focal efetiva de $mm mm · campo de $width° × $height°.';
  }

  @override
  String wizardReducerNoField(int mm) {
    return 'Distância focal efetiva de $mm mm · o campo aparece quando a câmera informar o sensor.';
  }

  @override
  String wizardReducerRange(String min, String max, String kept) {
    return 'Digite um fator entre $min e $max× (mantido $kept×).';
  }

  @override
  String get wizardGuidingIntro =>
      'Três decisões: como você guia, sua faixa de exposição e se quer capturar a biblioteca de darks agora (o telescópio já está tampado — clima perfeito para darks). O resto já tem valores padrão em Avançado.';

  @override
  String get wizardGuidingAddress => 'host:porta do OpenAstro Guider';

  @override
  String get wizardGuidingTest => 'Testar conexão';

  @override
  String get wizardGuidingTestNoRig =>
      'Sem conexão com um servidor — é o servidor que fala com o OpenAstro Guider.';

  @override
  String wizardGuidingTestOk(String name, String address) {
    return 'Conectado ao $name em $address.';
  }

  @override
  String wizardGuidingTestNoAnswer(String address) {
    return 'Nenhum OpenAstro Guider respondeu em $address em 10 s. Verifique se o OpenAstro Guider está em execução nessa máquina.';
  }

  @override
  String wizardGuidingActionReach(String address) {
    return 'falar com o OpenAstro Guider em $address';
  }

  @override
  String get wizardGuidingPickCamera => 'Escolha uma câmera de guiagem';

  @override
  String wizardGuidingKeep(String device) {
    return '(manter $device)';
  }

  @override
  String get wizardGuidingKeepCurrent => '(manter o atual do guia)';

  @override
  String get wizardGuidingNone => 'Nenhuma';

  @override
  String get wizardGuidingMount => 'Montagem (recebe os pulsos)';

  @override
  String get wizardGuidingAuxMount => 'Montagem auxiliar (opcional)';

  @override
  String get wizardGuidingRotator => 'Rotador (opcional)';

  @override
  String get wizardGuidingRefresh => 'Atualizar opções';

  @override
  String wizardGuidingPixelSizeRead(String size) {
    return 'Tamanho do pixel: $size µm — lido do driver da câmera.';
  }

  @override
  String get wizardGuidingSetup => 'Tipo de guiagem';

  @override
  String get wizardGuidingOag => 'Guia fora do eixo (OAG)';

  @override
  String get wizardGuidingOagNoFocal =>
      'Distância focal da guiagem: vem da óptica principal — corrija antes a distância focal do telescópio na tela Seu equipamento.';

  @override
  String wizardGuidingOagFocal(int mm) {
    return 'Distância focal da guiagem: $mm mm (vem da óptica principal).';
  }

  @override
  String get wizardGuidingScopeFocal => 'Focal da luneta guia (mm)';

  @override
  String get wizardGuidingRange => 'Faixa de exposição da guiagem';

  @override
  String get wizardGuidingShortest => 'Mais curta';

  @override
  String get wizardGuidingLongest => 'Mais longa';

  @override
  String get wizardGuidingRangeBad =>
      'A exposição mais curta não pode passar da mais longa.';

  @override
  String get wizardGuidingRangeNote =>
      'Uma escolha, dois usos: a biblioteca de darks cobre exatamente esta faixa e a guiagem fica dentro dela — as duas nunca divergem. Montagens rápidas (classe iOptron) costumam guiar melhor com exposições curtas (0,5–2 s); montagens mais lentas podem pedir 2–4 s.';

  @override
  String get wizardGuidingPixelSize => 'Pixel da guiagem (µm)';

  @override
  String get wizardGuidingPixelSizeNote =>
      'Normalmente lido do driver da câmera — só é necessário para uma câmera de guiagem sem Alpaca.';

  @override
  String get wizardGuidingDither => 'Dithering (pixels da câmera principal)';

  @override
  String get wizardGuidingSettleTolerance =>
      'Tolerância de estabilização (arcsec)';

  @override
  String get wizardGuidingSettleTime => 'Tempo de estabilização (s)';

  @override
  String get planRecent => 'RECENTES';

  @override
  String get planNotUpTonight => 'não aparece esta noite';

  @override
  String get planNotAbove30 => 'Não passa dos 30° esta noite';

  @override
  String planHoursLeft(String hours) {
    return '$hours h restantes acima dos 30°';
  }

  @override
  String planFramesFit(int fits) {
    return 'Cabem $fits deles antes dos 30°/amanhecer';
  }

  @override
  String get polarNoisyMeasurement =>
      'Medição ruidosa: os plate solves de um ponto se espalharam mais de 3″, mesmo depois de refeitos. Verifique o foco e o seeing, ou use mais quadros por ponto.';

  @override
  String get polarShiftTitle =>
      'A montagem ou a câmera se deslocou enquanto os parafusos eram girados';

  @override
  String get polarShiftBody =>
      'A montagem pode ter escorregado, o tripé pode estar cedendo, ou a câmera pode ter girado no encaixe. Estes números não valem mais. Tire as mãos da montagem e meça de novo. A montagem vai se mover.';

  @override
  String get polarMeasureAgain => 'Medir de novo';

  @override
  String get polarActionMeasureAgain => 'medir de novo';

  @override
  String get polarTurnNotClean =>
      'A montagem não girou de forma limpa nesta verificação, então o resultado é menos seguro. Verifique se nada está solto e toque em Ajustar de novo para medir outra vez.';

  @override
  String get polarCameraMovesReadout =>
      'A luneta guia ou a câmera se move enquanto a montagem gira, então estes números são só aproximados. Aperte as duas e os cabos delas e comece de novo.';

  @override
  String get polarVerdictNotRated => 'Sem avaliação';

  @override
  String get polarVerdictNotRatedMeaning =>
      'A luneta guia ou a câmera se move enquanto a montagem gira, então este erro é só aproximado. Aperte as duas e os cabos delas e toque em Ajustar de novo.';

  @override
  String get polarAlignerStopMountShifted =>
      'A montagem ou a câmera se deslocou, então o Ara parou os motores. Eles voltam depois de Medir de novo.';

  @override
  String polarErrorWithSigma(String value, String sigma) {
    return '$value ± $sigma';
  }

  @override
  String polarUnconfirmedBySigma(String tolerance, String sigma) {
    return 'Dentro da sua tolerância de $tolerance′, mas com ± $sigma esta medição não consegue confirmar o alinhamento. Giros maiores ajudam mais: 20° no lugar de 10° cortam a incerteza cerca de quatro vezes (giro nas configurações do alinhamento polar).';
  }

  @override
  String polarAlignerConvergedUnconfirmed(String tolerance, String sigma) {
    return 'Os motores pararam dentro da sua tolerância de $tolerance′, mas com ± $sigma esta medição não consegue confirmar o alinhamento. Mais movimentos não ajudam; giros maiores sim (20° no lugar de 10° cortam a incerteza cerca de quatro vezes), então comece de novo com um giro maior.';
  }

  @override
  String paResidualDetailDisagreeSigma(
    String align,
    String alignSigma,
    String guiding,
    String guidingSigma,
  ) {
    return 'Polar Align e guiagem divergem ($align ± $alignSigma contra pelo menos $guiding ± $guidingSigma), mais do que a incerteza combinada dos dois. A montagem se moveu desde o alinhamento, a luneta guia flexiona quando a montagem gira, ou o número do Polar Align está baixo demais. Rode o Polar Align de novo.';
  }

  @override
  String get polarKnobCamera => 'Câmera';

  @override
  String get polarKnobCameraGuide => 'Câmera de guiagem';

  @override
  String get polarKnobCameraMain => 'Câmera principal';

  @override
  String get polarKnobFramesPerPoint => 'Quadros por ponto (1 a 5)';

  @override
  String get polarKnobFramesPerPointHint =>
      'Calculada a média; um ponto espalhado mais de 3″ é refeito uma vez';

  @override
  String get polarKnobSection => 'Alinhamento polar';

  @override
  String get polarKnobTolerance => 'Tolerância (arcmin, 0,1 a 10)';

  @override
  String get polarKnobMainExposure =>
      'Exposição da câmera principal (s, 0,1 a 60)';

  @override
  String get polarKnobToleranceHint =>
      'Os motores de um Polar Aligner param quando o erro fica dentro dela';

  @override
  String get polarAligner => 'Alinhador polar';

  @override
  String polarAlignerIdle(String tolerance) {
    return 'Depois de Iniciar, o Ara mede, faz um pequeno movimento de teste em cada eixo e depois gira os motores até o erro ficar dentro da sua tolerância de $tolerance′.';
  }

  @override
  String get polarAlignerByHand =>
      'Motores desligados. Gire os parafusos à mão.';

  @override
  String polarAlignerTestMove(String axis, String amount, String direction) {
    return 'Movimento de teste · $axis $amount′ $direction';
  }

  @override
  String polarAlignerMoving(String axis, String amount, String direction) {
    return 'Movendo $axis $amount′ $direction';
  }

  @override
  String polarAlignerSettling(String seconds) {
    return 'Deixando a montagem assentar · $seconds s';
  }

  @override
  String get polarAlignerMeasuring => 'Medindo o novo erro…';

  @override
  String get polarAlignerHoming => 'Voltando ao zero…';

  @override
  String polarAlignerConverged(int moves, String tolerance) {
    String _temp0 = intl.Intl.pluralLogic(
      moves,
      locale: localeName,
      other: 'Dentro da sua tolerância de $tolerance′ após $moves movimentos.',
      one: 'Dentro da sua tolerância de $tolerance′ após 1 movimento.',
      zero: 'Dentro da sua tolerância de $tolerance′ sem nenhum movimento.',
    );
    return '$_temp0 Termine com Concluir. Se o erro sair da tolerância, os motores corrigem de novo.';
  }

  @override
  String polarAlignerConvergedPlain(int moves) {
    String _temp0 = intl.Intl.pluralLogic(
      moves,
      locale: localeName,
      other: 'Dentro da sua tolerância após $moves movimentos.',
      one: 'Dentro da sua tolerância após 1 movimento.',
      zero: 'Dentro da sua tolerância sem nenhum movimento.',
    );
    return '$_temp0 Se o erro sair da tolerância, os motores corrigem de novo.';
  }

  @override
  String get polarAlignerAxisAzimuth => 'azimute';

  @override
  String get polarAlignerAxisAltitude => 'altitude';

  @override
  String get polarAlignerEast => 'para leste';

  @override
  String get polarAlignerWest => 'para oeste';

  @override
  String get polarAlignerUp => 'para cima';

  @override
  String get polarAlignerDown => 'para baixo';

  @override
  String polarAlignerPosition(String azimuth, String altitude) {
    return 'Desde o zero: azimute $azimuth · altitude $altitude';
  }

  @override
  String get polarAlignerNoPosition =>
      'Este dispositivo não informa a posição.';

  @override
  String get polarAlignerCarryOn =>
      'Continue à mão: as setas mostram qual parafuso girar.';

  @override
  String get polarAlignerStopMotors => 'Parar motores';

  @override
  String get polarAlignerHome => 'Início';

  @override
  String get polarAlignerResume => 'Retomar';

  @override
  String get polarAlignerLinkLostCaption =>
      'Retome quando ele voltar a responder. Início volta em seguida.';

  @override
  String get polarAlignerNotDrivableLoop =>
      'O Ara ainda não consegue mover este alinhador polar: ele só faz o próprio alinhamento.';

  @override
  String get polarAlignerNotDrivableInfo =>
      'O Ara não conseguiu ler o que este alinhador polar faz, então não vai movê-lo.';

  @override
  String get polarAlignerTurnByHand => 'Gire os parafusos à mão.';

  @override
  String polarAlignerStopWrongDirection(String axis) {
    return 'Um movimento no $axis foi para o lado errado, então o Ara parou os motores. O alinhador polar pode estar configurado invertido nesse eixo.';
  }

  @override
  String polarAlignerStopWrongScale(String axis) {
    return 'Um movimento no $axis não percorreu a distância pedida, então o Ara parou os motores. Confira o ajuste de passo do alinhador polar.';
  }

  @override
  String polarAlignerStopDeviceFault(String text) {
    return 'O alinhador polar informou uma falha: “$text”.';
  }

  @override
  String polarAlignerStopNotCalibrated(String text) {
    return 'O alinhador polar não está calibrado, então recusou o movimento: “$text”. Calibre-o no próprio app dele e depois toque em Retomar.';
  }

  @override
  String polarAlignerStopDeviceRefused(String text) {
    return 'O alinhador polar recusou o movimento: “$text”.';
  }

  @override
  String get polarAlignerStopDiverging =>
      'O erro aumentou depois de duas correções seguidas, então o Ara parou os motores.';

  @override
  String get polarAlignerStopTimeout =>
      'O alinhador polar ainda estava se movendo depois de 60 s, então o Ara o parou.';

  @override
  String get polarAlignerStopLinkLost =>
      'A conexão com o alinhador polar caiu. O Ara para os motores assim que ele responder de novo.';

  @override
  String get polarAlignerStopMountTracking =>
      'O alinhador polar não se move enquanto a montagem rastreia. Desligue o rastreamento na janela Montagem e depois toque em Retomar.';

  @override
  String get polarAlignerStopMountSlewing =>
      'O alinhador polar não se move enquanto a montagem se desloca. Retome quando a montagem parar.';

  @override
  String get polarAlignerStopByUser => 'Você parou os motores.';

  @override
  String get polarAlignerStopNotConfirmed =>
      'O Ara enviou Parar, mas o alinhador polar não confirmou que os motores pararam. Corte a energia dele se ainda estiver se movendo. O Ara envia Parar de novo a cada medição.';

  @override
  String get polarAlignerStopConfirmed =>
      'O alinhador polar agora confirmou que os motores pararam. O Ara só vai movê-los de novo quando você tocar em Retomar.';

  @override
  String get polarAlignerStopTravelLimit =>
      'O alinhador polar já se moveu o máximo permitido em uma execução, então o Ara parou os motores. Confira o alinhamento manualmente.';

  @override
  String get polarAlignerStopMoveLimit =>
      'O alinhador polar fez 40 movimentos sem chegar à sua tolerância, então o Ara parou os motores.';

  @override
  String get polarAlignerStopUnknown => 'O Ara parou os motores.';

  @override
  String polarAlignerStopUnknownText(String text) {
    return 'O Ara parou os motores: “$text”.';
  }

  @override
  String get polarAlignerStopped => 'Parado';

  @override
  String get polarAlignerReady => 'Pronto';

  @override
  String get polarAlignerCantDrive => 'Ainda não controlável';

  @override
  String get polarAlignerCantRead => 'Não foi possível ler';

  @override
  String get polarAlignerNone => 'Nenhum';

  @override
  String get polarAlignerFoundNone =>
      'Nenhum dispositivo conectado oferece movimentos de alinhamento polar. O alinhamento polar mostra os giros e você os faz.';

  @override
  String get polarAlignerFoundMount =>
      'Encontrado na montagem: os motores são embutidos.';

  @override
  String get polarAlignerFoundBase => 'Encontrado na base polar.';

  @override
  String get polarAlignerTurnedBy => 'Girado por';

  @override
  String get polarAlignerMotors => 'Motores';

  @override
  String get polarAlignerByHandOption => 'À mão';

  @override
  String get polarAlignerMotorsCaption =>
      'O alinhamento polar gira os motores depois de cada medição.';

  @override
  String get polarAlignerHandCaption =>
      'O alinhamento polar mostra os giros e você os faz.';

  @override
  String get polarAlignerActionResume => 'retomar os motores';

  @override
  String get polarAlignerActionHome => 'mandar o alinhador polar para o início';

  @override
  String get polarKnobAlignerAuto =>
      'Corrigir com os motores do alinhador polar';

  @override
  String get polarKnobAlignerAutoOn =>
      'Num setup com alinhador polar, o alinhamento polar gira os motores depois de cada medição';

  @override
  String get polarKnobAlignerAutoOff =>
      'Desligado: o alinhamento polar mostra os giros e você os faz';

  @override
  String get polarAdvancedTitle => 'Avançado';

  @override
  String polarAdvancedRange(String min, String max) {
    return '$min a $max';
  }

  @override
  String polarAdvancedOutOfRange(String range) {
    return 'Fora da faixa: use $range';
  }

  @override
  String polarAdvancedSaveFailed(String reason) {
    return '$reason O campo voltou ao valor do setup.';
  }

  @override
  String get estopFailPolarAligner =>
      'O ALINHADOR POLAR PODE AINDA ESTAR SE MOVENDO (falha ao parar)';

  @override
  String get bestNav => 'Melhores';

  @override
  String get bestTitle => 'Melhores da Noite';

  @override
  String bestSubtitle(String time) {
    return 'para o resto da noite · atualizado $time';
  }

  @override
  String get phoneSearch => 'Buscar';

  @override
  String get phoneSessions => 'Sessões';

  @override
  String get phoneCatalogs => 'Catálogos';

  @override
  String get phoneMoveMount => 'Mover a montagem?';

  @override
  String get phoneFilter => 'Filtrar';

  @override
  String phoneFilterCount(int count) {
    return 'Filtrar · $count';
  }

  @override
  String bestSortedBy(String sort) {
    return 'Ordem: $sort';
  }

  @override
  String get bestSortScoreHint =>
      'Altura, tempo restante, lua e enquadramento juntos';

  @override
  String get bestSortHoursHint => 'Mais tempo até o amanhecer';

  @override
  String get bestSortTransitHint => 'Chega primeiro ao ponto mais alto';

  @override
  String get bestSortAltitudeHint => 'Mais alto no céu agora';

  @override
  String bestAbove(int deg) {
    return 'acima de $deg°';
  }

  @override
  String bestShowTargets(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Mostrar $count alvos',
      one: 'Mostrar 1 alvo',
      zero: 'Mostrar 0 alvos',
    );
    return '$_temp0';
  }

  @override
  String bestHoursLeft(String hours) {
    return 'restam $hours h';
  }

  @override
  String bestHoursShort(String hours) {
    return '$hours h';
  }

  @override
  String bestFrom(String time) {
    return 'a partir de $time';
  }

  @override
  String get bestFactLeft => 'restam hoje';

  @override
  String get bestFactHighest => 'ponto mais alto';

  @override
  String get bestFactPeak => 'no melhor momento';

  @override
  String get bestFactWindow => 'Pode ser fotografado';

  @override
  String get bestWhyHead => 'Por que está na lista';

  @override
  String get bestShowSky => 'Mostrar no Mapa do céu';

  @override
  String get bestSeeAll => 'Ver tudo';

  @override
  String get bestRefresh => 'Atualizar';

  @override
  String get bestSort => 'Ordem';

  @override
  String get bestSortScore => 'Melhores';

  @override
  String get bestSortTransit => 'Trânsito';

  @override
  String get bestSortAltitude => 'Altura agora';

  @override
  String get bestType => 'Tipo';

  @override
  String get bestTypeAll => 'Todos';

  @override
  String get bestTypeGalaxy => 'Galáxia';

  @override
  String get bestTypeNebula => 'Nebulosa';

  @override
  String get bestTypeCluster => 'Aglomerado';

  @override
  String get bestTypePlanetary => 'Nebulosa planetária';

  @override
  String get bestTypeOther => 'Outros';

  @override
  String get bestShow => 'Mostrar';

  @override
  String get bestShowAll => 'A noite toda';

  @override
  String get bestShowUp => 'Visíveis agora';

  @override
  String get bestPeak => 'Altitude máxima (no trânsito)';

  @override
  String get bestPeakAny => 'Qualquer';

  @override
  String bestPeakDeg(int deg) {
    return '$deg°';
  }

  @override
  String get bestHours => 'Horário de imagem';

  @override
  String get bestHoursAny => 'Qualquer hora';

  @override
  String get bestHoursPick => 'Escolher horas';

  @override
  String bestHoursRange(String from, String to) {
    return '$from-$to';
  }

  @override
  String get bestHoursFromHelp => 'Início da imagem';

  @override
  String get bestHoursToHelp => 'Fim da imagem';

  @override
  String get bestField => 'Campo';

  @override
  String get bestFitsOn => 'Cabe no meu campo';

  @override
  String get bestFitsOff => 'Todos os campos';

  @override
  String get bestFieldUnknown =>
      'Campo desconhecido. Defina a câmera e o telescópio em Ajustes.';

  @override
  String bestCount(int shown, int total) {
    return '$shown de $total Alvos';
  }

  @override
  String get bestDirection => 'Direção';

  @override
  String bestDirectionNote(String counted) {
    String _temp0 = intl.Intl.selectLogic(counted, {
      'now': 'Fica ali por uma hora ou mais a partir de agora.',
      'hours': 'Fica ali por uma hora ou mais no seu horário de imagem.',
      'both': 'Fica ali por uma hora ou mais a partir de agora, no seu horário de imagem.',
      'other': 'Fica ali por uma hora ou mais ao longo da noite toda.',
    });
    return '$_temp0';
  }

  @override
  String bestCurve(String time, int deg, String direction) {
    return 'Mais alto esta noite às $time: $deg°, $direction';
  }

  @override
  String get bestCurveRising => 'Subindo agora';

  @override
  String get bestCurveSinking => 'Descendo agora';

  @override
  String compassWord(String point) {
    String _temp0 = intl.Intl.selectLogic(point, {
      'n': 'norte',
      'ne': 'nordeste',
      'e': 'leste',
      'se': 'sudeste',
      's': 'sul',
      'sw': 'sudoeste',
      'w': 'oeste',
      'other': 'noroeste',
    });
    return '$_temp0';
  }

  @override
  String get bestKept => 'Ordem e filtros ficam salvos neste aparelho.';

  @override
  String get bestFitTooSmall => 'Pequeno demais';

  @override
  String get bestFitFills => 'Preenche o quadro';

  @override
  String get bestFitMosaic => 'Precisa de mosaico';

  @override
  String bestWindow(String range) {
    return 'Melhor $range';
  }

  @override
  String bestHighest(int deg) {
    return 'Máxima $deg°';
  }

  @override
  String get bestNowBelow => 'Agora: abaixo do horizonte';

  @override
  String bestMoon(int deg) {
    return 'Lua a $deg° de distância: céu mais claro';
  }

  @override
  String get bestInQueue => 'Na Fila';

  @override
  String get bestCollected => 'Coletado';

  @override
  String get bestImage => 'Fotografar';

  @override
  String get bestAddToQueue => 'Adicionar à Fila';

  @override
  String bestAdded(String name) {
    return '$name adicionado à Fila';
  }

  @override
  String get bestNoneTitle => 'Nada bem posicionado esta noite';

  @override
  String get bestNoneBody =>
      'Nenhum Alvo fica acima de 30° por tempo suficiente para esta configuração esta noite. Tente amanhã ou busque um Alvo pelo nome.';

  @override
  String get bestNoFullDarkBody =>
      'O Ara lista Alvos só para as horas de escuro total. Você ainda pode buscar um Alvo pelo nome.';

  @override
  String get bestSearch => 'Buscar';

  @override
  String get bestNoSiteTitle => 'Defina seu local';

  @override
  String get bestNoSiteBody =>
      'Melhores da Noite classifica pelo lugar onde você está. Adicione seu local e a lista aparece.';

  @override
  String get bestSetSite => 'Definir local';

  @override
  String get bestNoMatchTitle => 'Nenhum Alvo corresponde';

  @override
  String get bestNoMatchBody => 'Seus filtros escondem todos os Alvos.';

  @override
  String get bestClearFilters => 'Limpar filtros';

  @override
  String get bestRigOff => 'Equipamento não conectado';

  @override
  String get bestOffline =>
      'Planejamento offline: classificado pelo seu local e telescópio salvos. Fotografar planeja agora; a configuração executa depois.';

  @override
  String get bestLoadFailed =>
      'Não foi possível classificar os Alvos desta noite.';

  @override
  String get bestRetry => 'Tentar de novo';

  @override
  String get refusalNoCamera =>
      'Nenhuma câmera está conectada. Conecte uma em Configurações da câmera e tente de novo.';

  @override
  String get refusalCameraBusy =>
      'A câmera está ocupada com uma exposição. Tente de novo quando terminar a leitura.';

  @override
  String get refusalGateStuck =>
      'A câmera travou no meio de uma captura. Reinicie o Ara no seu setup para liberar.';

  @override
  String get refusalCenterInProgress =>
      'Outro centramento já está em andamento. Espere por ele, ou cancele, antes de centrar em outro alvo.';

  @override
  String refusalOpticsNotSet(String missing) {
    String _temp0 = intl.Intl.selectLogic(missing, {
      'focal_length': 'A distância focal do telescópio não está definida. Defina em Óptica.',
      'pixel_size':
          'O tamanho do pixel da câmera não está definido. Defina em Óptica.',
      'other': 'A distância focal do telescópio e o tamanho do pixel da câmera não estão definidos. Defina em Óptica.',
    });
    return '$_temp0';
  }

  @override
  String get refusalSolverNotSet =>
      'O plate solver não está configurado. Verifique o caminho em Configurações de plate solving.';

  @override
  String get refusalCaptureSettingsUnsupported =>
      'A câmera não consegue fazer essa exposição ou binning. Tente outro valor.';

  @override
  String get refusalStorageUnavailable =>
      'Não há disco de armazenamento. Conecte o seu disco, ou escolha um em Configurações de armazenamento, e tente de novo.';

  @override
  String refusalStorageFull(String free) {
    return 'O disco de armazenamento está cheio: $free GB livres. Libere espaço, ou escolha outro disco em Configurações de armazenamento, e tente de novo.';
  }

  @override
  String get refusalBahtinovFocusActive =>
      'A leitura de Bahtinov está em andamento. Conclua-a, tire a máscara e tente de novo.';

  @override
  String refusalDomeNotOpen(String dome) {
    String _temp0 = intl.Intl.selectLogic(dome, {
      'closed': 'A cúpula está fechada. Abra-a e toque em Retomar.',
      'not_seen': 'O Ara não consegue ver se a cúpula está aberta. Abra-a por completo, conecte-a de novo e toque em Retomar.',
      'still_unsafe': 'Ainda está inseguro. Quando ficar seguro de novo, abra a cúpula e toque em Retomar.',
      'other': 'A cúpula não está totalmente aberta. Abra-a por completo e toque em Retomar.',
    });
    return '$_temp0';
  }

  @override
  String get safetyAutoResumeDomeHint =>
      'Com cúpula, o plano só continua sozinho se a cúpula estiver totalmente aberta. O Ara nunca a abre: abra-a você e toque em Retomar.';

  @override
  String get safetyUnattendedShutdownHint =>
      'Se uma sequência pausar à espera da sua atenção e ninguém responder dentro do tempo de espera, o Ara estaciona a montagem, aquece a câmera e desconecta o equipamento. Qualquer comando, ou simplesmente abrir o app, recomeça a espera enquanto a sequência ainda precisar de você. Retomar ou Parar encerra a espera.';

  @override
  String get refusalNoTargetInHand =>
      'O plano não está em um alvo agora, então não há nenhum para pular.';

  @override
  String get refusalFrameCatalogUnavailable =>
      'O Ara no seu setup não consegue adicionar quadros à biblioteca dele agora. Reinicie o Ara no seu setup e tente de novo.';

  @override
  String get refusalOffsetCalibrationActive =>
      'Uma calibração dos offsets de foco está em andamento. Pare-a, ou espere ela terminar, e tente de novo.';

  @override
  String refusalAnotherRoutineRunning(String routine) {
    String _temp0 = intl.Intl.selectLogic(routine, {
      'plan': 'Um plano está em andamento.',
      'polar_align': 'O alinhamento polar está em andamento.',
      'center': 'O centramento está em andamento.',
      'end_night': 'O Encerrar noite está em andamento.',
      'guiding_step': 'A etapa de Guiagem está em andamento.',
      'guiding': 'A guiagem está em andamento.',
      'position_check':
          'A verificação da posição da montagem está em andamento.',
      'offset_calibration':
          'Uma calibração dos offsets de foco está em andamento.',
      'autofocus': 'O foco automático está em andamento.',
      'bahtinov': 'A leitura de Bahtinov está em andamento.',
      'guide_focus': 'O foco ao vivo da câmera de guiagem está em andamento.',
      'guide_darks': 'A criação dos darks de guiagem está em andamento.',
      'rotation': 'A leitura de Girar câmera está em andamento.',
      'live_view': 'O Live View está em andamento.',
      'other':
          'Um plano ou outra rotina está usando uma câmera ou o focalizador.',
    });
    return '$_temp0 Espere terminar, ou cancele, e tente de novo.';
  }

  @override
  String get refusalGuideCameraPutBack =>
      'O Ara está restaurando as configurações da câmera de guiagem. Tente de novo em instantes.';

  @override
  String refusalDevicesNotConnected(String missing) {
    String _temp0 = intl.Intl.selectLogic(missing, {
      'camera_focuser': 'A câmera e o focalizador não estão conectados.',
      'camera_filter_wheel':
          'A câmera e a roda de filtros não estão conectadas.',
      'focuser_filter_wheel':
          'O focalizador e a roda de filtros não estão conectados.',
      'other':
          'A câmera, o focalizador e a roda de filtros não estão conectados.',
    });
    return '$_temp0 Conecte tudo e tente de novo.';
  }

  @override
  String get refusalFocuserNotConnected =>
      'Nenhum focalizador está conectado. Conecte-o e tente de novo.';

  @override
  String get refusalFilterWheelNotConnected =>
      'Nenhuma roda de filtros está conectada. Conecte-a e tente de novo.';

  @override
  String get refusalNotManualFilterWheel =>
      'A roda de filtros manual não está em uso, então não há troca manual para confirmar ou cancelar.';

  @override
  String get refusalManualWheelNoFilters =>
      'A roda de filtros manual ainda não tem filtros. Dê nome a eles em Configurações da roda de filtros e tente de novo.';

  @override
  String get refusalGuideCameraInUse =>
      'Essa é a câmera de guiagem, e o Guia a está usando. Dois programas na mesma câmera quebram a guiagem. Escolha outra câmera ou desconecte o Guia primeiro. Para focar a câmera de guiagem, use o foco ao vivo dela.';

  @override
  String get refusalGuideBinningUnknown =>
      'O guia não informa o binning da câmera de guiagem, então o Ara não faz darks. Verifique se a câmera de guiagem está conectada e tente de novo.';

  @override
  String get refusalOffsetCalibrationNotRunning =>
      'Nenhuma calibração dos offsets de foco está em andamento, então não há nada para parar.';

  @override
  String get refusalOffsetCalibrationNoResults =>
      'Não há offsets de foco recém-medidos para salvar ou descartar.';

  @override
  String get refusalAutofocusNotRunning =>
      'Nenhum foco automático está em andamento, então não há nada para cancelar.';

  @override
  String get runNowhereToSaveTitle => 'Não é possível salvar os quadros';

  @override
  String get paletteActionStartTracking => 'iniciar o rastreamento';

  @override
  String get paletteActionCoolerOff => 'desligar a refrigeração';

  @override
  String get paletteDeviceNotReady =>
      'o dispositivo não está conectado, ou está ocupado com outro comando.';

  @override
  String refusalBelowHorizonLimit(String altitude, String limit) {
    return 'Esse alvo está a $altitude°, abaixo do seu limite de horizonte de $limit°. Escolha um alvo mais alto ou reduza o limite de horizonte.';
  }

  @override
  String refusalCounterweightLimit(
    String hourAngle,
    String angle,
    String limit,
  ) {
    return 'Esse alvo está abaixo do polo, no ângulo horário $hourAngle h: o contrapeso subiria $angle° a partir da posição vertical para baixo, além do limite de $limit°. Escolha outro alvo ou espere este subir mais.';
  }

  @override
  String refusalAboveClearanceLimit(String altitude, String limit) {
    return 'Esse alvo está a $altitude°, no seu limite de folga de $limit° ou acima dele, onde a câmera pode alcançar a montagem. Escolha um alvo mais baixo ou tente de novo quando ele estiver mais baixo.';
  }

  @override
  String get refusalEndNightInProgress =>
      'O Encerrar noite já está em andamento. Espere terminar, ou cancele, antes de iniciar de novo.';

  @override
  String refusalAnotherPlanRunning(String which, String name) {
    String _temp0 = intl.Intl.selectLogic(which, {
      'named':
          'Não iniciado: o plano \"$name\" ainda não terminou. Pare-o primeiro.',
      'other': 'Não iniciado: outro plano ainda não terminou. Pare-o primeiro.',
    });
    return '$_temp0';
  }

  @override
  String refusalAnotherPlanStopping(String which, String name) {
    String _temp0 = intl.Intl.selectLogic(which, {
      'named':
          'Não iniciado: o plano \"$name\" ainda está parando. Tente de novo em instantes.',
      'other': 'Não iniciado: outro plano ainda está parando. Tente de novo em instantes.',
    });
    return '$_temp0';
  }

  @override
  String get refusalMountPositionUnverified =>
      'A posição da montagem não está verificada: ela pode ter perdido energia e diz estar em Home para onde quer que aponte. Toque em Home (pare antes um plano em execução ou pausado) e, depois do Home, confirme com os próprios olhos que a montagem está mesmo em Home: a posição dela pode estar errada, então só o Home não a torna confiável. Se a montagem não tiver Home no Ara, rode a busca de zero pelo controle de mão ou app dela e depois confirme Home.';

  @override
  String get refusalMountPositionNotReadYet =>
      'A posição da montagem ainda não foi confirmada: ela acabou de conectar, ou uma leitura está sendo conferida com a próxima. Tente de novo em alguns segundos.';

  @override
  String get refusalMountPositionSensorSearch =>
      'A posição da montagem não está verificada: ela pode ter perdido energia, ou a posição dela saltou. Toque em Home (pare antes um plano em execução ou pausado): esta montagem busca o sensor de Home dela, então a posição volta a ser confiável quando a montagem for vista se movendo e depois indicar Home.';

  @override
  String get refusalMountPositionStopUnconfirmed =>
      'A posição da montagem não está verificada: o Ara não conseguiu confirmar que a montagem parou depois que o alinhamento polar a moveu, ou a montagem reconectou durante o alinhamento polar. Toque em Home (pare antes um plano em execução ou pausado): a posição volta a ser confiável quando a montagem for vista se movendo e depois indicar Home. Se a montagem não tiver Home no Ara, rode a busca de zero pelo controle de mão ou app dela e depois confirme Home.';

  @override
  String get mountPositionUnverifiedTitle =>
      'Posição da montagem não verificada';

  @override
  String get mountPositionUnverifiedBody =>
      'A montagem pode ter perdido energia: ela diz estar em Home para onde quer que aponte. GoTo, Estacionar e Alinhamento polar estão bloqueados. Home, Parar, o direcional e o rastreamento continuam funcionando.';

  @override
  String get mountPositionUnverifiedRunZeroSearch =>
      'Esta montagem não consegue buscar Home pelo Ara: rode a busca de zero pelo controle de mão ou app dela. Quando ela indicar Home, confirme aqui.';

  @override
  String get mountPositionUnverifiedPressHome =>
      'Toque em Home (pare antes um plano em execução ou pausado). Depois do Home, confirme com os próprios olhos que a montagem está mesmo em Home: a posição dela pode estar errada, então só o Home não a torna confiável.';

  @override
  String get mountPositionStopUnconfirmedPressHome =>
      'Toque em Home (pare antes um plano em execução ou pausado): a posição volta a ser confiável quando a montagem for vista se movendo e depois indicar Home.';

  @override
  String get mountPositionSensorSearchPressHome =>
      'Toque em Home (pare antes um plano em execução ou pausado): esta montagem busca o sensor de Home dela, então a posição volta a ser confiável quando a montagem for vista se movendo e depois indicar Home.';

  @override
  String get mountPositionStopUnconfirmedBody =>
      'O Ara não conseguiu confirmar que a montagem parou depois que o alinhamento polar a moveu, ou a montagem reconectou durante o alinhamento polar, então ela pode ter continuado a se mover. GoTo, Estacionar e Alinhamento polar estão bloqueados. Home, Parar, o direcional e o rastreamento continuam funcionando.';

  @override
  String get mountConfirmAtHome => 'A montagem ESTÁ em Home';

  @override
  String get mountConfirmAtHomeQuestion =>
      'A montagem está fisicamente em Home, com os contrapesos para baixo e o tubo ao longo do eixo polar? Confirme só se você conferiu com os próprios olhos.';

  @override
  String get mountConfirmAtHomeYes => 'Sim, está em Home';

  @override
  String get mountCouldntConfirmHome => 'Não foi possível confirmar Home';

  @override
  String get refusalPolarAlignMountParked =>
      'A montagem está estacionada. Tire-a do estacionamento e mande-a para a posição inicial primeiro.';

  @override
  String get refusalPolarAlignNotHome =>
      'A montagem não está na posição inicial. Mande-a para a posição inicial primeiro e depois inicie o alinhamento polar.';

  @override
  String get refusalPolarAlignMovingMount =>
      'O alinhamento polar está usando a montagem. Pare o alinhamento polar primeiro. Enquanto a montagem se move, você também pode tocar em Parar montagem.';

  @override
  String polarAlignStoppedFromOutside(String by) {
    String _temp0 = intl.Intl.selectLogic(by, {
      'user_request': 'A montagem foi parada de fora do alinhamento polar (Parar montagem). O alinhamento polar terminou. Comece de novo quando estiver pronto.',
      'emergency_stop': 'A parada de emergência parou a montagem. O alinhamento polar terminou. Comece de novo quando estiver pronto.',
      'watchdog': 'O vigia da virada de meridiano parou a montagem. O alinhamento polar terminou. Verifique a montagem e comece de novo.',
      'park': 'A montagem foi estacionada de fora do alinhamento polar. O alinhamento polar terminou. Tire-a do estacionamento e comece de novo quando estiver pronto.',
      'findhome': 'A montagem foi enviada para Home de fora do alinhamento polar. O alinhamento polar terminou. Comece de novo quando estiver pronto.',
      'pad_stop': 'A montagem foi parada pelo direcional. O alinhamento polar terminou. Comece de novo quando estiver pronto.',
      'fault_reaction': 'A reação a falhas de dispositivo parou a montagem (o estacionamento foi recusado porque a posição da montagem não está verificada). O alinhamento polar terminou. Verifique o setup antes de começar de novo.',
      'pose_unverified': 'A reação de segurança parou a montagem (as condições ficaram inseguras e o estacionamento foi recusado porque a posição da montagem não está verificada). O alinhamento polar terminou. Verifique o setup antes de começar de novo.',
      'other': 'A montagem foi parada de fora do alinhamento polar. O alinhamento polar terminou. Comece de novo quando estiver pronto.',
    });
    return '$_temp0';
  }

  @override
  String get polarAlignStopNotConfirmed =>
      'O Ara não conseguiu confirmar que a montagem parou. Corte a energia da montagem agora e confira a montagem antes de começar de novo.';

  @override
  String get polarAlignErrorTrackingOff =>
      'A montagem não está rastreando e não ligou o rastreamento quando o Ara pediu. Ligue o rastreamento pelos controles da montagem e comece de novo.';

  @override
  String get polarAlignErrorKeptTurning =>
      'A montagem continuou girando depois que o Ara mandou parar. Verifique a montagem, envie-a para Home e comece de novo.';

  @override
  String get polarAlignErrorNotSeenStill =>
      'O Ara não conseguiu confirmar que a montagem ficou parada depois de um giro. Verifique a montagem e a conexão, envie-a para Home e comece de novo.';

  @override
  String get polarAlignErrorConnectionLost =>
      'A conexão com a montagem caiu enquanto ela girava, e ela pode ter girado demais. Verifique a montagem e a conexão, envie-a para Home e comece de novo.';

  @override
  String get polarAlignErrorMotorNoAnswer =>
      'A montagem não respondeu quando o Ara ligou o motor, e o Ara mandou parar. Verifique a montagem e a conexão, envie-a para Home e comece de novo.';

  @override
  String get polarAlignErrorMountNotAnswering =>
      'A montagem não respondeu a um comando anterior, e o Ara não a moveu. Verifique a montagem e a conexão e comece de novo.';

  @override
  String get polarAlignErrorMountReconnecting =>
      'A conexão com a montagem caiu várias vezes, e o Ara não a moveu. Verifique a montagem e a conexão e comece de novo.';

  @override
  String get refusalPolarAlignMountBusy =>
      'A montagem está se movendo ou o guia está guiando. Espere o movimento terminar ou pare a guiagem, e inicie o alinhamento polar de novo.';

  @override
  String get actionConfirmFlip => 'confirmar a virada de meridiano';

  @override
  String get safetyFirstFlipConfirmedStatus =>
      'Virada de meridiano confirmada: as próximas viradas rodam sem o alerta. Rearme depois de rebalancear ou mudar o setup.';

  @override
  String get safetyClearanceLimitLabel => 'Limite de folga';

  @override
  String get safetyClearanceLimitHint =>
      'Para a montagem antes que a câmera ou o rotador alcance o pilar ou o tripé. Ligado, o Ara recusa um GoTo ou uma virada para um alvo na altitude máxima segura ou acima dela, e para o rastreamento e a guiagem e pausa a sequência quando a montagem rastreia até ela. Ele nunca move a montagem.';

  @override
  String get safetyClearanceMaxAltitudeLabel => 'Altitude máxima segura (°)';

  @override
  String settingNotActedOn(String instead) {
    return 'O Ara ainda não faz nada com isto. $instead';
  }

  @override
  String get settingInsteadSkipTarget =>
      'Para pular um alvo quando o guia se perde, escolha \"Skip target\" em \"On guider lost\".';

  @override
  String get settingInsteadNoMessage =>
      'Esta opção não envia nenhuma mensagem.';

  @override
  String get settingInsteadFocusMethod => 'O Ara escolhe a curva sozinho.';

  @override
  String get settingInsteadFilterChange =>
      'Em um plano, os três gatilhos abaixo refocam.';

  @override
  String get settingInsteadFocusFailure =>
      'Quando o foco automático falha várias vezes, o Ara pausa o plano e espera por você.';

  @override
  String get settingInsteadDateSeparator =>
      'O modelo do nome do arquivo decide onde a data fica.';

  @override
  String get settingInsteadCritical =>
      'O que o Ara faz quando o guia se perde ou o disco está quase cheio é definido em \"When to stop\".';

  @override
  String get settingsWhenSomethingBreaks => 'Quando algo quebra';

  @override
  String get criticalNotifyOnly => 'Só avisar (padrão)';

  @override
  String get criticalNotifyOnlyHint =>
      'O Ara diz a você o que deu errado. Ele não pausa nem para um plano por causa desta escolha.';

  @override
  String get criticalPause => 'Pausar em falha crítica';

  @override
  String get criticalAbort => 'Abortar em falha crítica';

  @override
  String get safetyPlanEndHeader => 'No fim de um plano';

  @override
  String get safetyUseSideOfPierLabel => 'Usar lado do pilar do telescópio';

  @override
  String get safetyUseSideOfPierHint =>
      'O Ara confia no lado do pilar que a montagem informa. Desligue se a montagem informar o lado errado ou se a virada nunca começar: o Ara passa a virar só pelo horário.';

  @override
  String get safetyFirstFlipUnconfirmedStatus =>
      'Virada de meridiano ainda não confirmada: toda virada avisa você pelo menos 60 s antes de a montagem se mover. Acompanhe uma virada do início ao fim e depois confirme aqui.';

  @override
  String safetyFirstFlipCompletedPierChanged(String when) {
    return 'Uma virada terminou em $when: a montagem informou que o lado do pilar mudou. Confirme se o tubo passou livre da montagem e do tripé, e se os quadros e a guiagem voltaram.';
  }

  @override
  String safetyFirstFlipCompletedCheckByEye(String when) {
    return 'Uma virada terminou em $when: o Ara não viu mudança do lado do pilar, então confira a olho. Confirme se o tubo passou livre da montagem e do tripé, e se os quadros e a guiagem voltaram.';
  }

  @override
  String get safetyFirstFlipConfirmButton => 'Confirmar';

  @override
  String get safetyFirstFlipConfirmedSnack =>
      'Virada de meridiano confirmada. As próximas viradas rodam sem o alerta.';

  @override
  String get safetyFirstFlipRearmedSnack =>
      'Rearmado. Até você confirmar uma virada, cada uma avisa você pelo menos 60 s antes de a montagem se mover.';

  @override
  String get refusalFirstFlipNotCompleted =>
      'Nenhuma virada de meridiano terminou neste perfil ainda. Acompanhe uma virada do início ao fim e depois confirme.';

  @override
  String get refusalMountFrameUnknown =>
      'A montagem não informou quais coordenadas usa (J2000 ou JNow), então nada foi enviado a ela. Verifique a conexão da montagem e tente de novo.';

  @override
  String get refusalMountClockNotVerified =>
      'O relógio da montagem ainda não foi verificado. O Ara o ajusta pelo relógio sincronizado do setup: espere um momento e tente de novo, ou sincronize a hora em Configurações.';

  @override
  String get polarAzimuthArc => 'arco real (cos alt)';

  @override
  String polarAzimuthNina(String value) {
    return 'NINA $value';
  }

  @override
  String get polarInitialErrorLarge =>
      'O erro no início passou de 2°: chegue mais perto e rode de novo. A leitura é menos confiável tão longe.';

  @override
  String get polarInitialErrorHuge =>
      'O erro no início passou de 10°: confira a localização do site e se a montagem girou só em AR.';

  @override
  String get bridgeSetupFoundTitle => 'Encontrado neste setup';

  @override
  String bridgeSetupAddSelected(int count) {
    return 'Adicionar selecionados ($count)';
  }

  @override
  String get bridgeSetupAdding => 'Adicionando…';

  @override
  String get bridgeSetupWaiting => 'Aguardando';

  @override
  String get bridgeSetupAdded => 'Adicionado';

  @override
  String get bridgeSetupFailed => 'Falhou';

  @override
  String get bridgeSetupRetry => 'Tentar de novo';

  @override
  String get bridgeSetupEdit => 'Editar';

  @override
  String get bridgeSetupNeedsDetails => 'Precisa de detalhes';

  @override
  String get bridgeSetupMayExist =>
      'Sem resposta da ponte: ele pode já existir. Tentar de novo confere antes.';

  @override
  String get bridgeSetupLooking => 'Procurando dispositivos';

  @override
  String get bridgeSetupContinue => 'Continuar';

  @override
  String get bridgeSetupBack => 'Voltar';

  @override
  String get bridgeSetupAdd => 'Adicionar';

  @override
  String get bridgeSetupByHand => 'Adicionar um dispositivo manualmente';

  @override
  String get bridgeSetupWhichCamera => 'Qual câmera?';

  @override
  String get bridgeSetupNothingFound =>
      'Nenhum dispositivo encontrado neste setup. Conecte seus dispositivos e tente de novo, ou adicione um manualmente.';

  @override
  String get bridgeSetupRequired => 'Obrigatório';

  @override
  String get bridgeSetupOutOfRange => 'Fora da faixa';

  @override
  String get bridgeSetupNotAllowed => 'Valor não permitido';

  @override
  String get bridgeSetupAddRow => 'Adicionar uma linha';

  @override
  String get bridgeSetupRemoveRow => 'Remover esta linha';

  @override
  String get bridgeSetupRefused => 'O Ara recusou este dispositivo.';

  @override
  String clockWrongSlow(String amount) {
    return 'O relógio do setup está $amount atrasado, então horários e alvos ficarão errados. Iniciar mesmo assim?';
  }

  @override
  String clockWrongFast(String amount) {
    return 'O relógio do setup está $amount adiantado, então horários e alvos ficarão errados. Iniciar mesmo assim?';
  }

  @override
  String clockNoticeSlow(String amount) {
    return 'O relógio do setup está $amount atrasado e não pôde ser ajustado. Horários e alvos ficarão errados.';
  }

  @override
  String clockNoticeFast(String amount) {
    return 'O relógio do setup está $amount adiantado e não pôde ser ajustado. Horários e alvos ficarão errados.';
  }

  @override
  String get clockWrongTitle => 'O relógio do setup está errado';

  @override
  String get clockWrongStartAnyway => 'Iniciar mesmo assim';

  @override
  String get simpleLiveStackTitle => 'Live Stack';

  @override
  String get simpleLiveStackReset => 'Zerar';

  @override
  String get simpleLiveStackViewStack => 'Live Stack';

  @override
  String get simpleLiveStackViewLastLight => 'Último quadro';

  @override
  String simpleLiveStackLights(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count quadros',
      one: '1 quadro',
      zero: '0 quadros',
    );
    return 'Live Stack · $_temp0';
  }

  @override
  String simpleLiveStackLeftOut(int count) {
    return '$count de fora';
  }

  @override
  String get simpleLiveStackNotColour => 'Precisa de uma câmera colorida';

  @override
  String get simpleLiveStackTooLarge => 'Quadro grande demais para empilhar';

  @override
  String get simpleLiveStackCouldntStart =>
      'Não foi possível iniciar o Live Stack';

  @override
  String get simpleLiveStackCouldntStop =>
      'Não foi possível parar o Live Stack';

  @override
  String get simpleLiveStackCouldntReset =>
      'Não foi possível zerar o Live Stack';

  @override
  String get limitsTitle => 'Limites';

  @override
  String get limitsLowestAltitude => 'Altitude mínima';

  @override
  String get limitsLowestRaise => 'Aumentar altitude mínima';

  @override
  String get limitsLowestLower => 'Diminuir altitude mínima';

  @override
  String limitsDegrees(int deg) {
    return '$deg°';
  }

  @override
  String get limitsMeasuredHorizon => 'Seu horizonte medido';

  @override
  String get limitsMeasuredHorizonCaption =>
      'Altere em Todos os ajustes › Where you observe.';

  @override
  String get limitsAtMeridian => 'No meridiano';

  @override
  String get limitsAtMeridianLater => 'Mais tarde no meridiano';

  @override
  String get limitsAtMeridianEarlier => 'Mais cedo no meridiano';

  @override
  String get limitsOnMeridian => 'Nele';

  @override
  String limitsMinAfter(int n) {
    return '$n min depois';
  }

  @override
  String get limitsCaptionOn => 'Vira assim que o alvo cruza o meridiano.';

  @override
  String limitsCaptionAfter(int n) {
    return 'A montagem espera até $n min após o meridiano e então vira.';
  }

  @override
  String get limitsStopBefore => 'Parar antes do meridiano';

  @override
  String get limitsStopBeforeRaise => 'Aumentar parar antes do meridiano';

  @override
  String get limitsStopBeforeLower => 'Diminuir parar antes do meridiano';

  @override
  String limitsMinutes(int n) {
    return '$n min';
  }

  @override
  String limitsStopCaption(int n) {
    return 'Para o rastreamento e pausa o plano $n min antes do meridiano.';
  }

  @override
  String get limitsStopCaptionOff =>
      'A montagem rastreia através do meridiano. Só o limite de folga, quando ligado, ou o limite do próprio firmware a para.';

  @override
  String limitsPillLowest(int deg) {
    return 'Altitude mínima $deg°';
  }

  @override
  String limitsPillBefore(int n) {
    return 'Para o rastreamento $n min antes do meridiano, vira depois dele';
  }

  @override
  String limitsPillAfter(int n) {
    return 'Vira $n min depois do meridiano';
  }

  @override
  String limitsPillStop(int n) {
    return 'Parar antes do meridiano $n min';
  }

  @override
  String get limitsPillStopOff => 'Parar antes do meridiano desligado';

  @override
  String get limitsCouldntSave => 'Não foi possível salvar o limite';

  @override
  String limitsArcLabel(int deg) {
    return 'Céu permitido de $deg° até o zênite';
  }

  @override
  String limitsArcLabelTo(int deg, int high) {
    return 'Céu permitido de $deg° até $high°';
  }

  @override
  String get limitsArcTooLow => 'baixo demais';

  @override
  String get limitsArcOk => 'OK';

  @override
  String get limitsArcHorizon => 'horizonte';

  @override
  String limitStoppedMeridian(int n) {
    return 'Rastreamento parado $n min antes do meridiano.';
  }

  @override
  String limitNotStoppedMeridian(int n) {
    return 'A montagem não parou de rastrear $n min antes do meridiano. Pare-a manualmente.';
  }

  @override
  String get limitStoppedPlanWaits =>
      'Rastreamento parado antes do meridiano. O plano ainda espera por você. Toque em Retomar para continuar: o Ara liga o rastreamento de novo e, se for hora da virada de meridiano, ela vem antes do próximo quadro.';

  @override
  String get limitStoppedSideUnknown =>
      'O alvo já passou do meridiano, e o Ara não sabe se a montagem fez a virada. O plano está pausado e o rastreamento está parado. Confira se a montagem pode se mover livremente e toque em Retomar: o Ara liga o rastreamento de novo e vira a montagem antes do próximo quadro.';

  @override
  String get limitNotStoppedSideUnknown =>
      'O alvo já passou do meridiano, e o Ara não sabe se a montagem fez a virada. O plano está pausado, mas a montagem não parou de rastrear. Pare-a manualmente.';

  @override
  String get limitNotStoppedPlanWaits =>
      'A montagem não parou de rastrear antes do meridiano enquanto o plano espera por você. Pare-a manualmente.';

  @override
  String get limitPlanPaused => 'Plano pausado.';

  @override
  String get limitDidntMove => 'O Ara não moveu a montagem.';

  @override
  String get searchSettingMountLimits => 'Limites da montagem';

  @override
  String get searchWordsMountLimits =>
      'limite horizonte altitude mínima meridiano parar virada';

  @override
  String get sequenceImportTooLarge =>
      'Esse arquivo de sequência é grande demais para importar (limite de 32 MiB).';

  @override
  String get sequenceImportReadError =>
      'Não foi possível ler esse arquivo — confira se ele ainda existe e se você tem acesso.';

  @override
  String get sequenceImportNotNina =>
      'Este arquivo não é uma sequência do NINA.';

  @override
  String get sequenceImportSharedNode =>
      'Esta sequência tem um nó compartilhado, que o OpenAstro Ara não consegue importar.';

  @override
  String get sequenceImportFailed =>
      'Não foi possível importar a sequência. Confira o arquivo e a conexão.';

  @override
  String sequenceImportDone(String name) {
    return '\"$name\" importada.';
  }

  @override
  String sequenceImportConfirmTitle(String name) {
    return 'Importar \"$name\" com avisos?';
  }

  @override
  String get sequenceImportConfirmBody =>
      'Confira estes pontos antes de importar:';

  @override
  String sequenceImportStep(String type) {
    return 'O OpenAstro Ara não tem suporte a \"$type\", e isso não foi importado. Fica na sequência como um marcador, que é pulado quando a sequência roda.';
  }

  @override
  String sequenceImportLoop(String type, String set) {
    return 'O Ara não conhece a condição de repetição \"$type\", então \"$set\" não roda: tudo o que há ali é pulado. Remova a condição no editor ou use outra.';
  }

  @override
  String sequenceImportSafetyLoop(String set) {
    return '\"$set\" segue o seu monitor de segurança. Se o software do setup for antigo demais para isso, ele pula tudo o que há em \"$set\". Atualize o software do setup antes de rodar esta sequência.';
  }

  @override
  String sequenceImportDevice(String device, String step) {
    return 'O dispositivo \"$device\" de \"$step\" não é um dos deste setup. Ele ficou como estava; atribua-o no editor.';
  }

  @override
  String get sequenceLoopWhileSafe => 'Repetir enquanto seguro';

  @override
  String get sequenceLoopWhileUnsafe => 'Repetir enquanto inseguro';

  @override
  String get sequenceContainerName => 'Nome';

  @override
  String get sequenceBlockTargetName => 'Nome do alvo';

  @override
  String get sequenceBlockHasNoTarget =>
      'Ainda sem alvo. Uma etapa que vai ao alvo deste bloco falha até você preencher as coordenadas.';

  @override
  String sequenceStepGoesToBlockTarget(String name) {
    return 'Vai ao alvo deste bloco, $name. Altere as coordenadas para enviá-la a outro lugar.';
  }

  @override
  String get sequenceStepBlockHasNoTarget =>
      'Este bloco não tem alvo, então esta etapa falha. Preencha o alvo do bloco ou as coordenadas aqui.';

  @override
  String get sequenceStepHasOwnCoordinates =>
      'Vai às próprias coordenadas, não ao alvo deste bloco.';

  @override
  String sequenceStepUseBlockTarget(String name) {
    return 'Ir para $name';
  }

  @override
  String sequenceUsesBlockTarget(String name) {
    return 'Usa o alvo deste bloco, $name.';
  }

  @override
  String get sequenceStepHasNoCoordinates =>
      'Ainda sem coordenadas. Esta etapa envia a montagem a AR 0h Dec 0° até você preenchê-las.';

  @override
  String sequenceDriftStaysInBlock(String name) {
    return 'Mantém a montagem onde a última etapa de apontamento ou centralização a enviou. Sem uma, no alvo deste bloco, $name.';
  }

  @override
  String get sequenceDriftStays =>
      'Mantém a montagem onde a última etapa de apontamento ou centralização a enviou. Estas coordenadas só valem sem uma.';

  @override
  String get sequenceImportConfirm => 'Importar';

  @override
  String get sequenceImportCancel => 'Cancelar';

  @override
  String paResidualChipMeasuring(String elapsed, String target) {
    return 'Resíduo de PA · medindo $elapsed / $target';
  }

  @override
  String paResidualTipMeasuring(String target) {
    return 'Número da guiagem para o alinhamento polar: medindo o erro que restou após o Align pela deriva em Dec da estrela-guia enquanto nenhuma correção em Dec é enviada, nos primeiros $target de guiagem limpa (dithers e assentamento ficam de fora).';
  }

  @override
  String get paResidualChipUnavailable => 'Resíduo de PA indisponível';

  @override
  String paResidualTipUnavailable(String reason) {
    return 'Sem resíduo de alinhamento polar nesta guiagem. $reason';
  }

  @override
  String paResidualChipRated(String value, String rating) {
    return 'PA ≥ $value · $rating';
  }

  @override
  String paResidualChipDisagrees(String value) {
    return 'PA ≥ $value · diverge do Polar Align';
  }

  @override
  String paResidualChipBacklash(String value) {
    return 'PA ≥ $value · folga';
  }

  @override
  String paResidualChipNoisy(String value) {
    return 'PA ≥ $value · ruidoso';
  }

  @override
  String get paResidualReasonLockShift =>
      'O deslocamento da posição de trava (rastreio de cometa) está ligado, então a estrela-guia deriva em Dec de propósito.';

  @override
  String get paResidualReasonAo =>
      'Uma unidade de óptica adaptativa faz as correções em Dec, então a deriva da montagem não pode ser lida delas.';

  @override
  String get paResidualReasonGuidingNotHolding =>
      'A guiagem não segurava a estrela (os pulsos estavam no máximo e a estrela continuava derivando), então a deriva não é um sinal de alinhamento polar.';

  @override
  String get paResidualReasonSettleFailed =>
      'Um assentamento falhou nesta guiagem, então a guiagem não segurava a estrela.';

  @override
  String get paResidualReasonMountNotTracking =>
      'A montagem não estava rastreando quando a guiagem começou, então a deriva da estrela não é um sinal de alinhamento polar.';

  @override
  String get paResidualReasonDecPulses =>
      'A guiagem enviou correções em Dec vezes demais para se ver a deriva da própria estrela, e as engrenagens da montagem podem engolir parte de cada uma. Isso é normal quando a montagem está um pouco fora do polo. “Preparar a guiagem” mede a deriva com a guiagem desligada.';

  @override
  String get paResidualReasonNoCalibration =>
      'Não foi possível ler os dados de calibração do guia.';

  @override
  String get paResidualReasonNoPixelScale =>
      'O guia não informou sua escala de pixel.';

  @override
  String get paResidualReasonNoFit =>
      'Guiagem limpa insuficiente para ajustar a deriva.';

  @override
  String paResidualDetailFigure(String duration, String value) {
    return 'Número da guiagem: o alinhamento polar que restou após o Align, lido da deriva em Dec da estrela-guia em $duration sem correção em Dec: pelo menos $value.';
  }

  @override
  String paResidualDetailFigureSigma(
    String duration,
    String value,
    String sigma,
  ) {
    return 'Número da guiagem: o alinhamento polar que restou após o Align, lido da deriva em Dec da estrela-guia em $duration sem correção em Dec: pelo menos $value (± $sigma).';
  }

  @override
  String paResidualDetailDrift(String drift) {
    return 'Deriva em Dec de $drift″/min';
  }

  @override
  String paResidualDetailHourAngle(String hours) {
    return 'ângulo horário $hours h';
  }

  @override
  String paResidualDetailDriftAtHourAngle(String drift, String hours) {
    return 'Deriva em Dec de $drift″/min no ângulo horário $hours h';
  }

  @override
  String get paResidualDetailLowerBound =>
      'A guiagem em um só ângulo horário vê só parte do erro, então o total pode ser maior.';

  @override
  String paResidualDetailDisagree(String align, String guiding) {
    return 'Polar Align e guiagem divergem ($align contra pelo menos $guiding). A montagem se moveu desde o alinhamento, a luneta guia flexiona quando a montagem gira, ou o número do Polar Align está baixo demais. Rode o Polar Align de novo.';
  }

  @override
  String get paResidualDetailBacklash =>
      'A folga em Dec engoliu os pulsos de guiagem, então esta janela não consegue medir o alinhamento polar.';

  @override
  String get paResidualDetailNoisy =>
      'A guiagem estava ruidosa demais para um número firme.';

  @override
  String paResidualDetailAlign(String value) {
    return 'Número do Polar Align: $value, por plate solve na hora da execução.';
  }

  @override
  String paResidualDetailAlignRough(String value, String sigma) {
    return 'O último número do Polar Align, $value ± $sigma, é impreciso demais para comparar. Rode o Polar Align de novo.';
  }

  @override
  String paResidualDetailAlignAt(String value, String time) {
    return 'Número do Polar Align: $value, por plate solve às $time.';
  }

  @override
  String get polarReadoutMeasures =>
      'Número do Polar Align: o eixo de AR contra o polo refratado, por plate solve, ao vivo enquanto você gira os parafusos. O azimute é o arco real no céu (cos alt aplicado).';

  @override
  String get polarReadoutCautionAltitudeWeak =>
      'A câmera aponta quase a leste ou a oeste do polo, onde esta leitura mede mal o parafuso de altitude. Confie no resultado depois de Concluir, ou comece de novo com o telescópio mais perto do polo.';

  @override
  String get polarKnobEastDirection => 'Direção do giro';

  @override
  String get polarKnobEastDirectionAuto => 'Automática';

  @override
  String get polarKnobEastDirectionEast => 'Leste';

  @override
  String get polarKnobEastDirectionWest => 'Oeste';

  @override
  String get polarKnobEastDirectionHint =>
      'Automática é leste no norte e oeste no sul. Toda medição gira para este lado';

  @override
  String get poseCheckButton =>
      'Verificar a posição com uma resolução de placa';

  @override
  String get poseCheckRunning =>
      'Verificando a posição com uma resolução de placa…';

  @override
  String get poseCheckCameraMain => 'câmera principal';

  @override
  String get poseCheckCameraGuide => 'câmera de guiagem';

  @override
  String poseCheckPosition(String ra, String dec) {
    return 'AR $ra, Dec $dec';
  }

  @override
  String poseCheckTrusted(String camera) {
    return 'O céu concorda com a montagem (verificado com a $camera): a posição dela é confiável de novo.';
  }

  @override
  String poseCheckMismatch(
    String mount,
    String sky,
    String delta,
    String camera,
  ) {
    return 'A montagem indica $mount, o céu diz $sky (Δ $delta°). Verificado com a $camera.';
  }

  @override
  String get poseCheckSync => 'Sincronizar a montagem com o céu';

  @override
  String poseCheckPierSideDisagrees(String camera) {
    return 'O lado do pilar não corresponde ao céu (verificado com a $camera): a montagem pode estar com um flip de meridiano errado. Nenhum Sync é oferecido; use o Home.';
  }

  @override
  String poseCheckPierSideUnknown(String camera) {
    return 'Não foi possível verificar o lado do pilar (com a $camera), então a posição não é confiável. Use o Home.';
  }

  @override
  String poseCheckSolveFailed(String camera) {
    return 'O quadro da $camera não foi resolvido: nuvens, tampa fechada ou poucas estrelas. A posição continua não verificada.';
  }

  @override
  String get poseCheckMountMoved =>
      'A montagem se moveu durante a verificação, então nada foi decidido. Verifique de novo.';

  @override
  String get poseCheckSyncRefused =>
      'A montagem recusou o Sync. A posição continua não verificada; use o Home.';

  @override
  String get poseCheckSyncNotTaken =>
      'Depois do Sync a montagem ainda discorda do céu. A posição continua não verificada; use o Home.';

  @override
  String get poseCheckCouldnt => 'Não foi possível verificar a posição';

  @override
  String get refusalPoseCheckNotNeeded =>
      'A posição da montagem é confiável, ou ainda está sendo lida: não há nada para verificar.';

  @override
  String get refusalPoseSyncNotOffered =>
      'Esse Sync não está mais disponível. Verifique a posição de novo e depois toque em Sync.';

  @override
  String get refusalMountNotConnected => 'Nenhuma montagem está conectada.';

  @override
  String sequencerRunSaveRefused(String reason) {
    return 'Não foi possível salvar suas alterações, então a execução não começou: $reason';
  }

  @override
  String get sequencerRunSaveInvalid => 'a sequência é inválida.';

  @override
  String get sequencerRunSaveFailed =>
      'Não foi possível salvar suas alterações, então a execução não começou. Verifique a conexão e tente de novo.';

  @override
  String get polarHome => 'Home';

  @override
  String get polarHomeHint =>
      'O alinhamento polar começa com a montagem em Home.';

  @override
  String get polarMountMoving =>
      'A montagem está em movimento. Espere ela parar.';

  @override
  String get polarUnpark => 'Desestacionar';

  @override
  String get polarActionHome => 'enviar a montagem para Home';

  @override
  String get polarActionStopMount => 'parar a montagem';

  @override
  String get polarActionUnpark => 'desestacionar a montagem';

  @override
  String get polarActionReadMount => 'ler a montagem';

  @override
  String get polarMeasuring => 'Medindo o eixo da montagem…';

  @override
  String get polarWaitingForMount =>
      'Montagem recém-conectada: espera de meio minuto…';

  @override
  String polarMeasuringPoint(int point, int total) {
    return 'Medindo — ponto $point de $total';
  }

  @override
  String get polarReturningHome => 'Voltando para Home…';

  @override
  String get polarStoppedLine => 'Alinhamento polar interrompido.';

  @override
  String polarLastResult(String verdict, String error) {
    return 'Último resultado: $verdict, $error do polo.';
  }

  @override
  String polarVerdictTotal(String error) {
    return '$error do polo';
  }

  @override
  String polarVerdictAxes(String altitude, String azimuth) {
    return 'Altitude $altitude · Azimute $azimuth';
  }

  @override
  String get polarVerdictExcellentMeaning =>
      'O alinhamento polar não vai limitar suas exposições.';

  @override
  String get polarVerdictVeryGoodMeaning =>
      'Mais que suficiente para fotografar com guiagem.';

  @override
  String get polarVerdictGoodMeaning =>
      'Bom com guiagem. Mantenha curtas as exposições sem guiagem.';

  @override
  String get polarVerdictRoughMeaning =>
      'As estrelas vão derivar em exposições longas. Ajuste de novo para chegar mais perto.';

  @override
  String get polarVerdictFarOffMeaning =>
      'A montagem está longe do polo. Ajuste de novo.';

  @override
  String get polarAdjustAgain => 'Ajustar de novo';

  @override
  String get polarAlignErrorHomeFailed =>
      'A montagem não foi para Home. Verifique a montagem, envie-a para Home e comece de novo.';

  @override
  String get polarAlignErrorHomeStalled =>
      'A montagem ficou parada a caminho de Home, então o Ara a parou. Verifique a alimentação e se nada a bloqueia. Envie-a para Home e comece de novo.';

  @override
  String get polarAlignErrorTurnWrongWay =>
      'A montagem girou para o lado contrário ao que o Ara pediu, então o Ara parou. Veja para onde o telescópio aponta e aponte-o de volta para o céu aberto. Depois comece de novo: o Ara agora sabe para que lado esta montagem gira.';

  @override
  String get polarAlignErrorTurnNotAsTold =>
      'A montagem não girou tanto quanto o Ara pediu, ou girou demais, então o Ara parou. Verifique se as embreagens estão firmes e se nada bloqueia a montagem. Depois comece de novo.';

  @override
  String get polarAlignErrorTurnOffAxis =>
      'O telescópio não girou só no eixo RA da montagem, então o Ara parou. Verifique a embreagem de Dec e se a câmera está firme. Depois comece de novo.';

  @override
  String get polarAlignErrorNoTurnLeft =>
      'Um giro foi longe demais, e mais um giro longo o bastante para medir levantaria o contrapeso acima do nível, então o Ara parou. Leve a montagem de volta à posição Home e comece de novo. Se acontecer outra vez, verifique a conexão da montagem.';

  @override
  String get polarAlignErrorCameraLost =>
      'A câmera de guiagem sumiu, por isso o alinhamento polar encerrou a medição. Verifique o cabo USB e a alimentação da câmera. Comece de novo quando ela voltar.';

  @override
  String get polarAlignErrorMountMoved =>
      'A montagem pode ter sido movida, por isso o Ara não a girou. Inicie o alinhamento polar de novo.';

  @override
  String liveFlipImagingStops(String time) {
    return 'A captura é pausada para a virada em $time';
  }

  @override
  String liveFlipMountMoves(String time) {
    return 'Aguardando o meridiano, a montagem se move em $time';
  }

  @override
  String get liveFlipInProgress => 'Virada de meridiano em andamento';

  @override
  String rigNoticesSeveral(int count) {
    return '$count avisos do setup';
  }

  @override
  String get noticesTitle => 'Notificações';

  @override
  String noticesUnread(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count notificações não lidas',
      one: '1 notificação não lida',
    );
    return '$_temp0';
  }

  @override
  String get noticesClose => 'Fechar notificações';

  @override
  String get noticesMarkAllRead => 'Marcar como lidas';

  @override
  String get noticesNoRig =>
      'Conecte-se ao setup para ver as notificações dele.';

  @override
  String get noticesNone => 'Tudo em dia.';

  @override
  String get noticesNoneDetail =>
      'O que o Ara decide sozinho (um guia que desistiu, uma execução que parou antes) fica aqui à sua espera.';

  @override
  String noticesTruncated(int count) {
    return 'Mostrando as $count mais recentes. As mais antigas continuam no setup.';
  }

  @override
  String get noticesToday => 'Hoje';

  @override
  String get noticesYesterday => 'Ontem';

  @override
  String get noticesJustNow => 'agora mesmo';

  @override
  String noticesMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'há $count minutos',
      one: 'há 1 minuto',
      zero: 'há menos de 1 minuto',
    );
    return '$_temp0';
  }

  @override
  String noticesHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'há $count horas',
      one: 'há 1 hora',
    );
    return '$_temp0';
  }

  @override
  String noticesDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'há $count dias',
      one: 'ontem',
    );
    return '$_temp0';
  }

  @override
  String get noticesCategoryEquipment => 'Equipamento';

  @override
  String get noticesCategoryRun => 'Execução';

  @override
  String get noticesCategoryStorage => 'Armazenamento';

  @override
  String get noticesCategorySafety => 'Segurança';

  @override
  String get noticesCategoryAlarm => 'Alarme';

  @override
  String get noticeGuideExposureReplaced => 'Exposição de guiagem alterada';

  @override
  String noticeGuideExposureReplacedDetail(String asked, String used) {
    return 'O guia não tem exposição de guiagem de $asked s. O Ara usa $used s.';
  }

  @override
  String get noticeSkyFlatsTooLate =>
      'Tarde demais para os flats de crepúsculo desta manhã';

  @override
  String get noticeSkyFlatsTooLateDetail =>
      'O sol já nasceu: o Ara não fez os flats e o telescópio não se moveu. Você pode começá-los em Calibração ao anoitecer.';

  @override
  String get noticeSkyFlatsNoDawn =>
      'Hoje não há amanhecer para os flats de céu';

  @override
  String get noticeSkyFlatsNoDawnDetail =>
      'O sol fica baixo demais aqui hoje: o Ara não fez os flats e o telescópio não se moveu. Você pode fazer flats com um painel ou uma tela em Calibração.';

  @override
  String get noticeSkyFlatsOtherPlan =>
      'Flats cancelados: outro plano está em execução';

  @override
  String get noticeSkyFlatsOtherPlanDetail =>
      'Você pode começá-los em Calibração quando o outro plano terminar.';

  @override
  String get noticeMeridianPlanWaits =>
      'Rastreamento parado antes do meridiano: o plano espera por você';

  @override
  String get noticeSideUnknown =>
      'Confira a montagem: o Ara não sabe se ela fez a virada de meridiano';

  @override
  String get noticeSideUnknownNotStopped =>
      'A montagem NÃO parou de rastrear, e o Ara não sabe se ela fez a virada de meridiano';

  @override
  String get noticeMeridianNotStopped =>
      'A montagem NÃO parou de rastrear antes do meridiano';

  @override
  String get rigNoticesReview => 'Ver';

  @override
  String get surveyPictureCredit =>
      'Levantamento colorido DSS2 (CDS hips2fits)';

  @override
  String get unsavedAsk => 'Descartar suas alterações?';

  @override
  String get unsavedSequence =>
      'Suas alterações na sequência não foram salvas.';

  @override
  String get unsavedSettings =>
      'Suas alterações nas Configurações não foram salvas.';

  @override
  String get launchpadAsk => 'Voltar à plataforma de lançamento?';

  @override
  String get launchpadAskHint =>
      'Você volta a escolher o setup e o perfil. Nada do que está em execução no setup é afetado.';

  @override
  String get switchLookToFull => 'Trocar visual: Padrão';

  @override
  String get switchLookToSimple => 'Trocar visual: Simples';

  @override
  String get switchLookStopsPolar =>
      'Trocar de visual interrompe o alinhamento polar';

  @override
  String get switchLookStopsPolarHint =>
      'O Pré-voo o iniciou e ele move a montagem. Fique aqui para terminá-lo.';

  @override
  String get switchLookStopPolar => 'Parar e trocar';

  @override
  String get switchLookStay => 'Ficar';

  @override
  String get switchLookAnyway => 'Trocar mesmo assim';

  @override
  String get settingsAll => 'Todos os ajustes';

  @override
  String get searchWordsSettingsAll =>
      'avançado segurança inseguro limites clima tempo sem vigilância folga notificações alertas alarme som push plate solving autofoco foco polar nomes filtros arquivos calibração cúpula backup servidor reiniciar log estatísticas configurações software atualizações versões';

  @override
  String get searchWordsSwitchLook =>
      'padrão interface completa avançado modo simples visual layout';

  @override
  String get diagnosticsNotConnected => 'Diagnóstico: sem conexão';

  @override
  String get diagnosticsNominal => 'Diagnóstico: tudo normal';

  @override
  String diagnosticsCritical(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Diagnóstico: $count problemas — crítico',
      one: 'Diagnóstico: 1 problema — crítico',
    );
    return '$_temp0';
  }

  @override
  String diagnosticsWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Diagnóstico: $count problemas — aviso',
      one: 'Diagnóstico: 1 problema — aviso',
    );
    return '$_temp0';
  }

  @override
  String diagnosticsInfo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Diagnóstico: $count problemas — informação',
      one: 'Diagnóstico: 1 problema — informação',
    );
    return '$_temp0';
  }

  @override
  String diagnosticsOpen(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Diagnóstico: $count itens em aberto',
      one: 'Diagnóstico: 1 item em aberto',
    );
    return '$_temp0';
  }

  @override
  String diagnosticsEvents(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count eventos',
      one: '1 evento',
    );
    return '$_temp0';
  }

  @override
  String get faultsNoneStanding => 'Falhas: nenhuma ativa';

  @override
  String faultsCritical(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Falhas: $count ativas — crítico',
      one: 'Falhas: 1 ativa — crítico',
    );
    return '$_temp0';
  }

  @override
  String faultsAdvisory(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Falhas: $count ativas — atenção',
      one: 'Falhas: 1 ativa — atenção',
    );
    return '$_temp0';
  }

  @override
  String get faultsRefresh => 'Atualizar o histórico de falhas';

  @override
  String get faultsNoServer => 'Nenhum servidor conectado';

  @override
  String get faultsNoneRecorded => 'Nenhuma falha registrada';

  @override
  String get faultsLoadMore => 'Carregar mais…';

  @override
  String get faultUnresolved => 'sem solução';

  @override
  String get runStartTitle => 'Iniciar a execução';

  @override
  String get runStartNow => 'Agora';

  @override
  String runStartAtDark(String time) {
    return 'Ao escurecer ($time)';
  }

  @override
  String get runStartAtTime => 'Em um horário';

  @override
  String runStartWaitRemoved(String time) {
    return 'A espera até $time que a sequência já tinha é retirada.';
  }

  @override
  String get runStartStopAtDawn => 'Parar ao amanhecer';

  @override
  String runStartStopAtDawnAt(String dawn, String time) {
    return 'Parar ao $dawn ($time)';
  }

  @override
  String get runStartNoSite =>
      'Informe nas Configurações onde você observa, para o Ara saber quando amanhece.';

  @override
  String get runStartNotDark =>
      'Nesse início não está escuro, então ainda não há amanhecer em que parar.';

  @override
  String get runStartLaterStart =>
      'Nesse início ainda não está escuro. Um início à noite pode parar ao amanhecer.';

  @override
  String runStartDawnName(String dawn, String offset) {
    String _temp0 = intl.Intl.selectLogic(dawn, {
      'astronomical': 'amanhecer astronômico',
      'nautical': 'amanhecer náutico',
      'civil': 'amanhecer civil',
      'other': 'amanhecer',
    });
    return '$_temp0$offset';
  }

  @override
  String runStartDawnMoved(String dawn, String time, String dropped) {
    String _temp0 = intl.Intl.selectLogic(dropped, {
      'true': ', sem o deslocamento',
      'other': '',
    });
    return 'Uma parada ao amanhecer que não pode acontecer passa para o $dawn ($time)$_temp0.';
  }

  @override
  String get runStartDawnChanged =>
      'A parada ao amanhecer mudou agora. Confira e inicie de novo.';

  @override
  String get runStartLooseLights =>
      'Frames de luz fora de um bloco continuam depois do amanhecer.';

  @override
  String get runStartPark => 'Estacionar a montagem no fim';

  @override
  String get runStartParkInPlan => 'Uma etapa da sequência já faz isso.';

  @override
  String get runStartSaved =>
      'O Ara salva estas escolhas como etapas da sequência.';

  @override
  String get runStartGo => 'Iniciar execução';

  @override
  String get runStartReadFailed =>
      'Não foi possível ler a sequência, então a execução não começou. Verifique a conexão e tente de novo.';

  @override
  String get runStartWhichVersion => 'Qual versão você quer?';

  @override
  String get runStartChangedElsewhere =>
      'Esta sequência foi alterada em outro dispositivo, e aqui há alterações suas que não foram salvas. Só uma versão pode ficar. A outra se perde.';

  @override
  String get runStartKeepMine => 'Manter a minha';

  @override
  String get runStartTakeTheirs => 'Usar a versão do setup';

  @override
  String get runStartDawnOver =>
      'O amanhecer da parada já passou, então a execução não começou. Toque em Run para iniciar sem parada ao amanhecer.';

  @override
  String get runStartClockFailed =>
      'Não foi possível ler o relógio do setup, então o horário não foi definido e a execução não começou. Tente de novo ou comece agora.';

  @override
  String get rigPromptsTitle => 'O setup precisa de você';

  @override
  String get rigPromptRunWaits => 'A execução está pausada e espera por você.';

  @override
  String get rigPromptsClose => 'Fechar';

  @override
  String get bestWhy => 'Por quê?';

  @override
  String get bestWhyHide => 'Ocultar';

  @override
  String get bestSortAndFilter => 'Ordem e filtros';

  @override
  String get subCalculatorTitle => 'Calculadora de exposição ideal';

  @override
  String whyHoursNeeded(String tiers) {
    return 'Horas necessárias: $tiers';
  }

  @override
  String whyCaptured(String hours) {
    return 'Você já tem $hours h capturadas deste alvo.';
  }

  @override
  String whySubLength(String length) {
    return 'Exposição ideal ≈ $length';
  }

  @override
  String get whySubCredit =>
      'Critério de subexposição popularizado pelo Dr. Robin Glover (SharpCap)';

  @override
  String get bestNotUpTitle => 'Nada da lista está visível agora';

  @override
  String bestNotUpBody(String time) {
    return 'O próximo começa às $time.';
  }

  @override
  String get bestShowAllNight => 'Mostrar a noite toda';

  @override
  String get bestSortHours => 'Mais horas';

  @override
  String get preSleepTitle => 'Antes de dormir';

  @override
  String get preSleepHint =>
      'Um autoteste único do setup como ele está: dispositivos, armazenamento, o plate solver, o resfriamento, a montagem, as passagens pelo meridiano da sequência em execução nesta noite, as horas sem supervisão e o aparelho que vai tocar o alarme. Depois de escurecer, com uma sequência em execução, o Ara o mostra uma vez; aqui ele fica, com um botão para atualizar.';

  @override
  String get preSleepNone =>
      'Sem lista: sem conexão, ou o Ara é anterior a esta verificação.';

  @override
  String preSleepFailed(String reason) {
    return 'Não foi possível ler a lista: $reason';
  }

  @override
  String get preSleepRefresh => 'Atualizar';

  @override
  String get preSleepAnswered => 'Respondida por hoje';

  @override
  String get preSleepAllGood => 'Tudo certo por hoje';

  @override
  String get preSleepCardTitle => 'Sequência desta noite — verificação pré-voo';

  @override
  String get preSleepFlips => 'Viradas de meridiano previstas para esta noite:';

  @override
  String get preSleepFlipsNoneActive =>
      'Nenhuma para o alvo atual antes do amanhecer.';

  @override
  String get preSleepFlipsNone =>
      'Nenhuma prevista — nada está em execução, ou o alvo atual já passou do meridiano.';

  @override
  String preSleepFlip(
    String time,
    String target,
    int altitude,
    String standing,
  ) {
    String _temp0 = intl.Intl.selectLogic(standing, {
      'below_floor': 'ABAIXO do limite mínimo — a virada será recusada',
      'soft_warning': 'abaixo do nível de aviso, acima do limite mínimo',
      'other': 'OK',
    });
    return '• $time — $target (altura de $altitude° na virada, $_temp0)';
  }

  @override
  String preSleepUnforecast(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Mais $count alvos da sequência estão sem previsão (só o alvo atual tem).',
      one: 'Mais 1 alvo da sequência está sem previsão (só o alvo atual tem).',
    );
    return '$_temp0';
  }

  @override
  String preSleepHours(String start, String end) {
    return 'Horas sem supervisão: $start — $end';
  }

  @override
  String get preSleepHoursSun =>
      'Horas sem supervisão: escuridão astronômica (o sol decide)';

  @override
  String get preSleepAlarmNone =>
      'Aparelho do alarme: nenhum cliente conectado';

  @override
  String preSleepAlarmOn(String device) {
    return 'Aparelho do alarme: $device (som do alarme ligado). Deixe o app aberto nele, com o volume alto. Um celular ou tablet precisa ficar com a tela ligada; um computador não pode suspender.';
  }

  @override
  String preSleepAlarmOff(String device) {
    return 'Aparelho do alarme: $device — o som do alarme está DESLIGADO. Ligue em Configurações → Your night → Notifications.';
  }

  @override
  String preSleepAlarmOffSimple(String device) {
    return 'Aparelho do alarme: $device — o som do alarme está DESLIGADO. Ligue em Todos os ajustes › Notifications.';
  }

  @override
  String bedtimeAlarmOn(String device) {
    return 'Alarme: $device. App aberto, tela ligada, volume alto.';
  }

  @override
  String get bedtimeAlarmOff =>
      'Som do alarme DESLIGADO. Ligue em Todos os ajustes › Notifications.';

  @override
  String preSleepCheckedAt(String time) {
    return 'Verificado às $time. O Ara confere só se o plate solver está presente, sem um plate solve de teste; a velocidade de movimento da montagem não é verificada.';
  }

  @override
  String get preSleepAdjust => 'Ajustar';

  @override
  String get preSleepBed => 'Tudo certo — vou dormir';

  @override
  String get preSleepBedAnyway => 'Eu sei — vou dormir';

  @override
  String get helpTitle => 'Ajuda / Relatar um problema';

  @override
  String get helpBody =>
      'Encontrou um problema ou tem uma dúvida? Abra uma issue no GitHub. O botão Copiar diagnóstico abaixo coloca os dados da versão na área de transferência: cole-os no texto da issue para termos contexto.';

  @override
  String get helpAppVersion => 'Versão do app';

  @override
  String get helpActiveServer => 'Servidor ativo';

  @override
  String get helpRigsThisSession => 'Setups nesta sessão';

  @override
  String get helpClientLog => 'Registro do app';

  @override
  String get helpLinks => 'Links úteis';

  @override
  String helpLinkIssues(String url) {
    return '$url (abrir uma issue)';
  }

  @override
  String helpLinkWiki(String url) {
    return '$url (documentação e solução de problemas)';
  }

  @override
  String get helpCopy => 'Copiar diagnóstico';

  @override
  String get helpCopied => 'Diagnóstico copiado para a área de transferência.';

  @override
  String get helpCopyFailed => 'Não foi possível copiar o diagnóstico.';

  @override
  String helpLinkFailed(String url) {
    return 'Não foi possível abrir $url';
  }

  @override
  String get calibrationBiasAgain =>
      'Os lights já têm bias correspondentes. Marque para capturá-los de novo.';

  @override
  String skyNotSentLook(String what) {
    return '$what não foi enviado, porque você trocou de visual antes.';
  }

  @override
  String skyNotSentRig(String what) {
    return '$what não foi enviado, porque o setup mudou antes.';
  }

  @override
  String skyNotSentSite(String what) {
    return '$what não foi enviado, porque o local mudou antes.';
  }

  @override
  String skyNotSentLate(String what) {
    return '$what não foi enviado, porque esperou tempo demais por uma resposta.';
  }

  @override
  String skyNotSentNoAnswer(String what) {
    return '$what não foi enviado, porque o app não respondeu.';
  }

  @override
  String skyNotSentPage(String what) {
    return '$what não foi enviado, porque o céu precisou carregar de novo.';
  }

  @override
  String get refusalHostActionUnavailable =>
      'O computador do setup não consegue fazer isso pelo app: falta uma parte do software dele. Atualize o software do setup ou instale-o de novo.';

  @override
  String get refusalHostBusy =>
      'O computador do setup está instalando uma atualização ou trabalhando em um disco. Espere isso terminar e tente de novo.';

  @override
  String get shutdownTip => 'Desligar';

  @override
  String get shutdownTipNoRig => 'Desligar: conecte-se a um setup primeiro';

  @override
  String get shutdownTipGoing => 'Desligando: toque para ver o andamento';

  @override
  String get shutdownTipRestarting => 'Reiniciando: toque para ver o andamento';

  @override
  String get shutdownTitle => 'Desligar o computador do setup';

  @override
  String get shutdownRestartTitle => 'Reiniciar o computador do setup';

  @override
  String get shutdownPlanRuns =>
      'Há um plano em andamento. Ele para agora, e o resto dele se perde.';

  @override
  String shutdownNamedPlanRuns(String name) {
    return 'O plano “$name” está em andamento. Ele para agora, e o resto dele se perde.';
  }

  @override
  String get shutdownPlanUnknown =>
      'Se houver um plano em andamento, ele para agora, e o resto dele se perde.';

  @override
  String get shutdownWhatHappens => 'Isto acontece, nesta ordem:';

  @override
  String get shutdownWillStop =>
      'A guiagem para, e tudo o mais no setup também.';

  @override
  String get shutdownWillStay =>
      'A montagem fica onde está. O rastreamento dela é desligado.';

  @override
  String get shutdownWillHome =>
      'A montagem vai para Home. O rastreamento dela é desligado.';

  @override
  String get shutdownWillPark =>
      'A montagem vai para a posição de estacionamento. O rastreamento dela é desligado.';

  @override
  String get shutdownStaysParked =>
      'A montagem está estacionada e continua assim.';

  @override
  String get shutdownNoMount =>
      'O Ara não está conectado à montagem, então não pode desligar o rastreamento dela. Verifique a montagem você mesmo.';

  @override
  String get shutdownMountLost =>
      'O Ara está sem contato com a montagem agora, então não vê se o rastreamento dela está desligado. Nada pode ser iniciado aqui até a montagem voltar. Se a montagem estiver sem energia, desconecte-a no Ara primeiro.';

  @override
  String get shutdownWillWarm =>
      'A câmera aquece e o resfriador dela é desligado. Isso pode levar até 30 minutos.';

  @override
  String get shutdownWontWarm => 'A câmera não é aquecida antes de reiniciar.';

  @override
  String get shutdownCameraLost =>
      'O Ara está sem contato com a câmera agora, então não pode aquecê-la. A câmera ainda pode estar fria.';

  @override
  String get shutdownWillGoOff => 'O computador do setup é desligado.';

  @override
  String get shutdownWillRestart =>
      'O computador do setup reinicia, e o Ara se conecta a ele de novo.';

  @override
  String get shutdownMount => 'A montagem';

  @override
  String get shutdownMountLeave => 'Deixar onde está';

  @override
  String get shutdownMountHome => 'Mandar para Home';

  @override
  String get shutdownMountPark => 'Estacionar';

  @override
  String get shutdownMountMoves =>
      'A montagem se move. Verifique se nada está no caminho dela.';

  @override
  String get shutdownMountCannot => 'Esta montagem não faz isso.';

  @override
  String get shutdownGo => 'Desligar';

  @override
  String get shutdownGoRestart => 'Reiniciar';

  @override
  String get shutdownRestartInstead => 'Reiniciar em vez disso';

  @override
  String get shutdownInstead => 'Desligar em vez disso';

  @override
  String get shutdownClose => 'Fechar';

  @override
  String get shutdownAsking => 'Perguntando ao setup…';

  @override
  String get shutdownOldRig =>
      'O software do setup é antigo demais para este botão. Ele moveria a montagem sem perguntar a você. Atualize o software do setup e tente de novo.';

  @override
  String get shutdownNoHelper =>
      'O computador deste setup não pode ser desligado pelo app: falta uma parte do software dele. Atualize o software do setup ou instale-o de novo.';

  @override
  String get shutdownGoing => 'Desligando';

  @override
  String get shutdownRestarting => 'Reiniciando';

  @override
  String get shutdownMayClose =>
      'Você pode fechar esta janela. O setup continua sozinho.';

  @override
  String get shutdownCancel => 'Cancelar o desligamento';

  @override
  String get shutdownCancelRestart => 'Cancelar a reinicialização';

  @override
  String get shutdownCancelling => 'Para depois da etapa atual.';

  @override
  String get shutdownLinkLost =>
      'O Ara está sem contato com o setup agora. O setup continua sozinho, mas o Ara não vê quando ele termina. Olhe o computador do setup antes de cortar a energia.';

  @override
  String get shutdownStepPlan => 'Parar o plano';

  @override
  String get shutdownStepGuiding => 'Parar a guiagem';

  @override
  String get shutdownStepHome => 'Mandar a montagem para Home';

  @override
  String get shutdownStepPark => 'Estacionar a montagem';

  @override
  String get shutdownStepTracking => 'Desligar o rastreamento';

  @override
  String get shutdownStepDevices => 'Desconectar os dispositivos';

  @override
  String get shutdownStepWarm => 'Aquecer a câmera';

  @override
  String get shutdownStepCamera => 'Desconectar a câmera';

  @override
  String get shutdownStepNotify => 'Escrever um aviso';

  @override
  String get shutdownStepOff => 'Desligar o computador';

  @override
  String get shutdownStepRestart => 'Reiniciar o computador';

  @override
  String get shutdownStepWaits => 'espera';

  @override
  String get shutdownStepNow => 'agora';

  @override
  String shutdownStepWarming(String temperature, int minutes) {
    return 'agora $temperature, cerca de $minutes min';
  }

  @override
  String shutdownStepWarmingNow(String temperature) {
    return 'agora $temperature';
  }

  @override
  String get shutdownStepDone => 'feito';

  @override
  String get shutdownStepSkipped => 'não foi preciso';

  @override
  String get shutdownStepNotRun => 'não foi feito';

  @override
  String get shutdownStepFailed => 'falhou';

  @override
  String get shutdownCancelledTitle => 'Cancelado';

  @override
  String get shutdownCancelled =>
      'O computador do setup continua ligado. As etapas marcadas “feito” não são desfeitas.';

  @override
  String get shutdownStoppedTitle => 'O computador do setup continua ligado';

  @override
  String get shutdownNoHome => 'A montagem não chegou a Home.';

  @override
  String get shutdownNoPark => 'A montagem não estacionou.';

  @override
  String get shutdownTracks =>
      'A montagem não confirmou que o rastreamento está desligado.';

  @override
  String get shutdownCheckMount =>
      'Verifique a montagem e tente de novo. Se ela estiver sem energia, desconecte-a no Ara primeiro.';

  @override
  String get shutdownStillCold => 'A câmera continua resfriando.';

  @override
  String get shutdownHostRefused =>
      'Algo o encerrou antes do fim da última etapa. A lista do sino diz por quê.';

  @override
  String get shutdownDoNotCut => 'Ainda não corte a energia.';

  @override
  String get shutdownGoingDown =>
      'O computador do setup está sendo desligado agora.';

  @override
  String get shutdownGone =>
      'O setup saiu da rede, mas o computador dele ainda pode estar ocupado. Espere mais um minuto e meio.';

  @override
  String get shutdownSafeTitle => 'Você pode cortar a energia';

  @override
  String get shutdownSafe =>
      'O setup está fora da rede há um minuto e meio, então o computador dele deve estar desligado. Se uma luz no computador ainda piscar, espere ela parar.';

  @override
  String get shutdownMaybeCold =>
      'A câmera não aqueceu como deveria. Ela ainda pode estar fria.';

  @override
  String get shutdownRestartGoing =>
      'O computador do setup está reiniciando. O Ara se conecta a ele de novo sozinho. Isso leva um ou dois minutos.';

  @override
  String get shutdownBackTitle => 'O setup voltou';

  @override
  String get shutdownBack =>
      'O computador dele reiniciou, e o Ara está conectado a ele.';

  @override
  String get shutdownOverdueTitle => 'O setup ainda não voltou';

  @override
  String get shutdownOverdue =>
      'Ele está fora da rede há cinco minutos. Verifique se o computador dele tem energia e se este dispositivo está na mesma rede. O Ara continua tentando.';

  @override
  String get shutdownNotDownTitle => 'O setup não desligou';

  @override
  String get shutdownNotRestartedTitle => 'O setup não reiniciou';

  @override
  String get shutdownStillUp =>
      'O computador dele ainda responde. Não corte a energia. Feche esta janela e tente de novo.';

  @override
  String get shutdownCameBack =>
      'Ele está ligado de novo. Não corte a energia. Se foi você quem ligou, está tudo certo; se não, feche esta janela e desligue-o outra vez.';

  @override
  String shutdownFailed(String why) {
    return 'Não deu certo: $why';
  }

  @override
  String get shutdownTipEnding =>
      'Encerrando a noite: toque para ver o andamento';

  @override
  String get shutdownKeepOnTitle => 'Encerrar a noite';

  @override
  String get shutdownWillStayOn => 'O computador do setup continua ligado.';

  @override
  String get shutdownGoKeepOn => 'Encerrar a noite';

  @override
  String get shutdownKeepOnInstead => 'Manter o computador ligado';

  @override
  String get shutdownEnding => 'Encerrando a noite';

  @override
  String get shutdownCancelKeepOn => 'Cancelar';

  @override
  String get shutdownLinkLostKeepOn =>
      'O Ara está sem contato com o setup agora. O setup continua sozinho, e o computador dele fica ligado. Quando o Ara tiver contato de novo, esta janela diz como terminou.';

  @override
  String get shutdownUnfinishedTitle => 'Nem todas as etapas foram feitas';

  @override
  String get shutdownAnewTitle => 'O setup iniciou de novo';

  @override
  String get shutdownAnew =>
      'O Ara não vê se todas as etapas foram feitas. Verifique a montagem e a câmera.';

  @override
  String get shutdownDoneTitle => 'O setup encerrou a noite';

  @override
  String get shutdownDone =>
      'O computador do setup ainda está ligado. Antes de cortar a energia dele, desligue-o com o botão de energia do Ara.';

  @override
  String get shutdownDoneNoHelper =>
      'O computador do setup ainda está ligado, e o Ara não pode desligá-lo: falta uma parte do software dele. Não corte a energia dele enquanto ele estiver ligado. Atualize o software do setup ou instale-o de novo. Depois você pode desligar o computador com o botão de energia do Ara.';

  @override
  String get shutdownCover =>
      'Coloque a tampa no telescópio e desligue a montagem.';

  @override
  String equipmentWaiting(String device) {
    String _temp0 = intl.Intl.selectLogic(device, {
      'camera': 'Aguardando a câmera',
      'mount': 'Aguardando a montagem',
      'guider': 'Aguardando o guia',
      'focuser': 'Aguardando o focalizador',
      'filterWheel': 'Aguardando a roda de filtros',
      'rotator': 'Aguardando o rotador',
      'flatPanel': 'Aguardando o painel de flat',
      'dome': 'Aguardando a cúpula',
      'weather': 'Aguardando a estação do clima',
      'safetyMonitor': 'Aguardando o monitor de segurança',
      'switchDevice': 'Aguardando a caixa de interruptores',
      'other': 'Aguardando o dispositivo',
    });
    return '$_temp0';
  }

  @override
  String get equipmentWaitingDetail =>
      'Ainda não respondeu. O Ara continua tentando e conecta sozinho.';

  @override
  String get equipmentWaitingChip => 'Aguardando';

  @override
  String get equipmentStopWaiting => 'Parar de aguardar';

  @override
  String get shutdownMountWaiting =>
      'O Ara ainda está aguardando a montagem, então não vê se o rastreamento dela está desligado. Nada pode ser iniciado aqui até a montagem responder. Se ela não for responder, toque antes em “Parar de aguardar” na montagem, em Ajustes.';

  @override
  String get solveFrameButton => 'Resolver quadro';

  @override
  String get solveFrameAgain => 'Resolver de novo';

  @override
  String get solveFrameSolving => 'Resolvendo…';

  @override
  String get solveFrameSolved => 'Resolvido';

  @override
  String solveFrameSolvedIn(String seconds) {
    return 'Resolvido em $seconds s';
  }

  @override
  String get solveFrameAngle => 'Ângulo';

  @override
  String get solveFrameScale => 'Escala';

  @override
  String solveFrameFromTarget(String separation, String target) {
    return '$separation de $target, o alvo do plano.';
  }

  @override
  String get solveFrameNoSolution =>
      'Sem solução: poucas estrelas ou a parte errada do céu. Tente uma exposição mais longa.';

  @override
  String get solveFrameNoFrame => 'Faça um quadro primeiro e depois resolva.';

  @override
  String get solveFrameLastFrame => 'ÚLTIMO QUADRO';

  @override
  String get solvePanelSolving => 'Resolvendo com o ASTAP…';

  @override
  String get solvePanelReady =>
      'Resolva o quadro capturado para ver as coordenadas dele no céu.';

  @override
  String get solvePanelNoFrame => 'Capture um quadro e depois resolva.';

  @override
  String get solvePanelNoSolution =>
      'Sem solução — poucas estrelas ou campo errado. Tente uma exposição mais longa.';

  @override
  String solvePanelResult(String ra, String dec, String angle, String scale) {
    return 'AR $ra Dec $dec Rot $angle Escala $scale';
  }

  @override
  String get guideGraphOpen => 'Gráfico de guiagem';

  @override
  String get guideGraphRmsRa => 'RMS AR';

  @override
  String get guideGraphRmsDec => 'RMS Dec';

  @override
  String get guideGraphPeakRa => 'Pico AR';

  @override
  String get guideGraphPeakDec => 'Pico Dec';

  @override
  String guideGraphFramesShown(int shown, int total) {
    return '$shown de $total quadros';
  }

  @override
  String get guideGraphShow => 'Quadros exibidos';

  @override
  String get guideGraphHeight => 'Altura';

  @override
  String get guideGraphUnits => 'Unidades';

  @override
  String get guideGraphArcsec => 'Arcseg';

  @override
  String get guideGraphPixels => 'Pixels';

  @override
  String get guideGraphCorrections => 'Correções';

  @override
  String get guideGraphClear => 'Limpar';

  @override
  String get guideGraphLoadLog => 'Abrir log…';

  @override
  String get planNotPolarAlignedDetail =>
      'Numa montagem montada hoje à noite, o apontamento e as exposições longas sofrem sem ele. Se a montagem já está alinhada, num pilar fixo, é só iniciar.';

  @override
  String get planPolarAlignFirst => 'Alinhar primeiro';

  @override
  String get planStartAnyway => 'Iniciar mesmo assim';

  @override
  String get planMyNight => 'Planejar minha noite';

  @override
  String get nightPlanIntro =>
      'Escolha as horas em que pode fotografar. O Ara as divide entre os melhores alvos para o seu equipamento.';

  @override
  String nightPlanFrom(String time) {
    return 'De $time';
  }

  @override
  String nightPlanTo(String time) {
    return 'Até $time';
  }

  @override
  String get nightPlanTargets => 'Alvos';

  @override
  String get nightPlanPlanning => 'Planejando…';

  @override
  String get nightPlanSuggests => 'O ARA SUGERE';

  @override
  String nightPlanFrames(int count, String sub) {
    return '$count × $sub';
  }

  @override
  String nightPlanAdd(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Adicionar os $count ao plano',
      two: 'Adicionar os dois ao plano',
      one: 'Adicionar ao plano',
    );
    return '$_temp0';
  }

  @override
  String get nightPlanAdding => 'Adicionando…';

  @override
  String get skyGoTo => 'Ir até';

  @override
  String skyGoToTurns(int degrees, String name) {
    return 'A montagem gira cerca de $degrees° e acompanha $name quando chegar. Nada é fotografado nem salvo.';
  }

  @override
  String skyGoToTracks(String name) {
    return 'A montagem acompanha $name quando chegar. Nada é fotografado nem salvo.';
  }

  @override
  String get skyGoToPlanPauses =>
      'Um plano está em andamento. Mover a montagem para a guiagem e pausa o plano até você retomá-lo.';

  @override
  String get skyGoToMove => 'Mover a montagem';

  @override
  String skyGoToGoing(String name) {
    return 'Indo até $name';
  }

  @override
  String skyGoToLeft(int degrees) {
    return 'faltam $degrees°';
  }

  @override
  String skyGoToTracksThere(String name) {
    return 'Ela acompanha $name quando chegar.';
  }

  @override
  String get skyGoToStop => 'Parar a montagem';

  @override
  String skyGoToNeverRises(String name) {
    return '$name nunca nasce acima do seu horizonte aqui.';
  }

  @override
  String skyGoToBelowHorizon(String name) {
    return '$name está abaixo do seu horizonte agora.';
  }

  @override
  String get skyGoToBusy =>
      'A montagem está ocupada com outro movimento. Tente de novo quando ela parar.';

  @override
  String skyGoToArrived(String name) {
    return 'A montagem está em $name.';
  }

  @override
  String skyMosaicAdded(int count, String name) {
    return '$count painéis de $name estão no plano.';
  }

  @override
  String get skyMosaicAddPanels => 'Adicionar painéis';

  @override
  String get gsTitle => 'Guiagem';

  @override
  String get gsCardTitle => 'Preparar a guiagem';

  @override
  String get gsIntro =>
      'Prepara a guiagem para a noite toda: uma calibração que todos os alvos reutilizam e ajustes que o Ara calcula sozinho. Cerca de 21 minutos na primeira noite, 3 depois.';

  @override
  String get gsCardIntro =>
      'Uma vez por noite, depois do alinhamento polar. Todos os alvos desta noite usam esta calibração.';

  @override
  String get gsPart1 => 'Ir para o ponto de ajuste';

  @override
  String gsPart1What(String dec, String alt) {
    return 'Perto do meridiano: Dec $dec, $alt de altura.';
  }

  @override
  String get gsPart2 => 'Calibrar';

  @override
  String get gsPart2What => 'Toda noite. Cerca de 2 minutos.';

  @override
  String gsPart2Last(String date, String dec) {
    return 'Toda noite. Cerca de 2 minutos. Última: $date, em Dec $dec.';
  }

  @override
  String get gsPart3 => 'Assistente de guiagem';

  @override
  String get gsPart3Needed =>
      'Ainda não rodou para este setup, então roda esta noite. Mede a deriva por 10 minutos, depois a folga, e ajusta a guiagem com o que encontra. Cerca de 12 minutos.';

  @override
  String gsPart3Skipped(String date) {
    return 'Última vez em $date. Pulado esta noite, pois nada mudou no setup.';
  }

  @override
  String get gsStart => 'Iniciar';

  @override
  String get gsRunning => 'Em andamento…';

  @override
  String get gsStop => 'Parar';

  @override
  String get gsGuideCamera => 'Câmera de guiagem…';

  @override
  String gsAsk(String side, String dec, String alt) {
    String _temp0 = intl.Intl.selectLogic(side, {
      'north': 'norte',
      'other': 'sul',
    });
    return 'Mover a montagem para o ponto de ajuste? Fica perto do meridiano, alto no $_temp0: Dec $dec, $alt de altura. A guiagem fica desligada enquanto ela se move.';
  }

  @override
  String get gsMoveTheMount => 'Mover a montagem';

  @override
  String get gsMoving => 'Indo para o ponto de ajuste…';

  @override
  String get gsMoved => 'Movida para o ponto de ajuste';

  @override
  String gsMovedAt(String dec, String alt) {
    return 'Dec $dec, $alt de altura, perto do meridiano';
  }

  @override
  String get gsCalibrating => 'Calibrando… cerca de 2 minutos';

  @override
  String get gsCalibrated => 'Calibrado';

  @override
  String gsCalibratedAt(String dec) {
    return 'Calibrado em Dec $dec';
  }

  @override
  String gsMeasuring(String left) {
    return 'Medindo a deriva… faltam $left';
  }

  @override
  String get gsMeasuringStart => 'Medindo a deriva…';

  @override
  String get gsBacklashNext =>
      'Depois verifica a folga, o que move a montagem um pouco para o norte e de volta.';

  @override
  String get gsMeasuringBacklash => 'Verificando a folga…';

  @override
  String get gsReadyTitle => 'Guiagem pronta para esta noite';

  @override
  String gsReadyCalibrated(String time, String dec) {
    return 'Calibrado às $time em Dec $dec. Todos os alvos desta noite usam esta calibração.';
  }

  @override
  String gsReadyAssistantSkipped(String date) {
    return 'Assistente de guiagem: última vez em $date. Pulado esta noite, pois nada mudou no setup.';
  }

  @override
  String get gsReadyAssistantTonight =>
      'Assistente de guiagem: rodou esta noite.';

  @override
  String get gsThen => 'Depois inicie seu plano ou escolha um alvo.';

  @override
  String get gsCalibrateAgain => 'Calibrar de novo';

  @override
  String get gsRunAssistant => 'Rodar o assistente';

  @override
  String get gsStopped => 'Parado. A montagem fica onde está.';

  @override
  String gsFailed(String reason) {
    return 'Não terminou: $reason';
  }

  @override
  String get gsConnectGuider => 'Conecte o guia primeiro.';

  @override
  String gsRowRunning(int part) {
    return 'Parte $part de 3: em andamento';
  }

  @override
  String get gsRowReady => 'Pronta para esta noite';

  @override
  String get gsRowNotReady => 'Calibrar e ajustar uma vez esta noite';

  @override
  String get guideSuggestDither => 'Dither';

  @override
  String get guideDitherRaOnly => 'Só RA';

  @override
  String get guideDecOneWayDitherHint =>
      'Com Dec em um só sentido, recomenda-se dither só em RA. Deixe desligado se sua câmera tem ruído de padrão fixo forte.';

  @override
  String get simpleGuideSetsItself =>
      'O Ara ajusta a guiagem sozinho na etapa Guiagem.';

  @override
  String get simpleGuideExpertSettings => 'Ajustes avançados';

  @override
  String stepTuned(String items) {
    return 'Guiagem ajustada para este setup: $items.';
  }

  @override
  String get stepTunedNothing =>
      'Assistente de guiagem concluído: nada precisou mudar.';

  @override
  String stepExposure(String seconds) {
    return 'exposições de $seconds s';
  }

  @override
  String get stepDecNorth => 'Dec só para o norte';

  @override
  String get stepDecSouth => 'Dec só para o sul';

  @override
  String get stepDecBoth => 'Dec nos dois sentidos';

  @override
  String get stepDecOff => 'guiagem em Dec desligada';

  @override
  String stepBacklash(String ms) {
    return 'folga $ms ms';
  }

  @override
  String get stepBacklashOff => 'compensação de folga desligada';

  @override
  String get stepDitherRaOnly => 'dither só em RA';

  @override
  String get stepDitherBothAxes => 'dither em RA e Dec';

  @override
  String get stepUndone => 'Os ajustes do guia de antes foram restaurados.';

  @override
  String get stepUndo => 'Desfazer';

  @override
  String get sequencerRowRunning => 'em andamento';

  @override
  String get sequencerRowPaused => 'pausado';

  @override
  String get sequencerRowDone => 'concluído';

  @override
  String sequencerDeleted(String label) {
    return '$label: excluído';
  }

  @override
  String get liveEditLocked =>
      'Os itens até o que está em andamento ficam bloqueados enquanto ele roda.';

  @override
  String get liveEditSaved =>
      'Salvo. Os quadros que começarem agora usam os novos ajustes.';

  @override
  String liveEditItemGone(String keys) {
    return 'O plano mudou no setup e um item que você editou não existe mais, então sua alteração em $keys não foi mantida.';
  }

  @override
  String get liveEditBusy =>
      'Aguarde — a alteração anterior ainda está sendo aplicada.';

  @override
  String liveEditFixedValue(String key) {
    return '$key não pode ser alterado com o plano em andamento. Pare o plano para alterar.';
  }

  @override
  String get liveEditUnsavedLayout =>
      'Suas alterações não salvas adicionam, removem ou movem itens, e o plano em andamento não pode recebê-las. Desfaça-as e tente de novo.';

  @override
  String get liveEditStructure =>
      'Com o plano em andamento, você pode alterar ajustes e adicionar, remover ou reordenar os próximos itens. Para adicionar ou remover uma regra de repetição ou um gatilho, espere o plano terminar.';

  @override
  String get liveEditSpotPassed =>
      'Esse ponto do plano já passou — adicione depois do item atual.';

  @override
  String get liveEditItemStarted =>
      'Esse item já começou — use Skip para pular o item atual ou espere que ele termine.';

  @override
  String get liveEditOtherGroup =>
      'Com o plano em andamento, os itens podem ser reordenados dentro do grupo deles — para mover a outro grupo, espere o plano terminar.';

  @override
  String get stepDetails => 'Detalhes';

  @override
  String stepCheckGuideRateSet(String rate) {
    return 'A taxa de guiagem da montagem era $rate× sideral, então o Ara a ajustou para 0,5× antes de calibrar.';
  }

  @override
  String stepCheckGuideRate(String rate) {
    return 'A taxa de guiagem da montagem é $rate× sideral. Ajuste-a entre 0,5× e 1× no controle ou app da montagem, depois toque em Calibrar de novo.';
  }

  @override
  String stepCheckBinningSet(String bin) {
    return 'A câmera de guiagem agora usa binning $bin×$bin: seus pixels são mais finos do que a guiagem precisa.';
  }

  @override
  String stepCheckBinningNoDarks(String bin) {
    return 'Binning $bin×$bin na câmera de guiagem combinaria com este setup. Faça darks de guiagem em $bin×$bin antes.';
  }

  @override
  String stepCheckCalStepSet(String ms) {
    return 'Passo de calibração ajustado para $ms ms, para cerca de 12 passos em cada sentido.';
  }

  @override
  String stepCheckCalFew(String steps) {
    return 'A calibração levou só $steps passos em cada sentido; o melhor é de 8 a 14. Use um passo de calibração mais curto.';
  }

  @override
  String stepCheckCalMany(String steps) {
    return 'A calibração levou $steps passos em cada sentido; o melhor é de 8 a 14. Use um passo de calibração mais longo.';
  }

  @override
  String stepCheckCalStep(String ms) {
    return 'Cerca de $ms ms combina com esta montagem.';
  }

  @override
  String stepCheckSnr(String snr) {
    return 'A estrela de guia está fraca (SNR $snr; o melhor é 10 ou mais). Tente uma exposição de guia mais longa ou uma estrela mais brilhante.';
  }

  @override
  String get stepTipMountBacklash =>
      'Desligue a compensação de folga da própria montagem; o guia cuida disso.';

  @override
  String get paKnobSpread => 'Abertura da medição (°, 20 a 90)';

  @override
  String get paKnobSpreadHint =>
      'Mais aberta mede o eixo com mais precisão; é a soma de todos os giros';

  @override
  String paAdvancedSummary(String spread, String exposure) {
    return '$spread° de abertura · $exposure s';
  }

  @override
  String paStartHint(String spread) {
    return 'A montagem gira $spread° no total a partir de Home, em duas metades, e mede o eixo.';
  }

  @override
  String paAccuracyUnknown(String value) {
    return '$value (precisão desconhecida)';
  }

  @override
  String get paAccuracyUnknownShort => 'precisão desconhecida';

  @override
  String get paSteady => 'Estável';

  @override
  String get paSettling => 'Estabilizando…';

  @override
  String get paReading => 'Aguardando leituras…';

  @override
  String get paSingleHint => 'Gire um parafuso e toque em Fazer quadro';

  @override
  String get paSingleTapHint => 'Toque em Fazer quadro para medir de novo';

  @override
  String get paNoPreview => 'Sem prévia com a câmera principal';

  @override
  String paSpreadCut(String used, String setting) {
    return 'Girou $used° no total, não os $setting° definidos: um giro maior poderia erguer o contrapeso acima do nível.';
  }

  @override
  String get paPrecisionMeasure => 'Medir precisão';

  @override
  String get paPrecisionMeasureHint =>
      'Mede o alinhamento mais três vezes a partir de Home, sem ajustar, para mostrar quanto os resultados realmente variam.';

  @override
  String get paActionPrecision => 'medir a precisão';

  @override
  String paPrecisionMeasuring(int current, int count) {
    return 'Medindo a precisão: $current de $count';
  }

  @override
  String get paPrecisionTitle => 'Teste repetido';

  @override
  String paPrecisionResult(String spread, String stated) {
    return 'Os resultados variam ± $spread; cada medição dizia ± $stated.';
  }

  @override
  String paPrecisionResultNoStated(String spread) {
    return 'Os resultados variam ± $spread.';
  }

  @override
  String paPrecisionMean(String value) {
    return 'Erro médio $value';
  }

  @override
  String get paPrecisionHonest => 'O ± de cada medição foi honesto.';

  @override
  String get paPrecisionOverclaimed =>
      'Os resultados variam mais do que cada medição dizia: confie na variação, não no ± isolado.';

  @override
  String get paPrecisionCameraMoves =>
      'A luneta guia ou a câmera se moveu do mesmo jeito todas as vezes, então resultados iguais não provam que estão certos.';

  @override
  String paPrecisionPrevious(String date, String spread, String mean) {
    return 'Teste anterior ($date): variação ± $spread, média $mean.';
  }

  @override
  String paPrecisionPreviousNoSpread(String date, String mean) {
    return 'Teste anterior ($date): média $mean.';
  }

  @override
  String paDriftAbout(String value, String sigma) {
    return 'Deriva do guiamento (teste de 10 minutos): cerca de $value ± $sigma (aproximado)';
  }

  @override
  String paDriftAboutRough(String value) {
    return 'Deriva do guiamento (teste de 10 minutos): cerca de $value (aproximado)';
  }

  @override
  String paDriftAtLeast(String value) {
    return 'Deriva do guiamento (teste de 10 minutos): pelo menos $value';
  }

  @override
  String get paDriftAgrees => 'Concorda com o Alinhamento polar.';

  @override
  String paDriftHigher(String align) {
    return 'É bem mais que os $align do Alinhamento polar, então a montagem pode estar mais longe do polo do que ele diz. Verifique se a luneta guia, a câmera e os cabos delas estão firmes e rode o Alinhamento polar de novo.';
  }

  @override
  String get paDriftHigherNoAlign =>
      'É bem mais do que o Alinhamento polar diz. Verifique se a luneta guia, a câmera e os cabos delas estão firmes e rode o Alinhamento polar de novo.';

  @override
  String get paDriftLower =>
      'A deriva indica menos que o Alinhamento polar. Um teste de deriva vê só parte do erro onde a montagem apontava; a verificação do Alinhamento polar mede o eixo inteiro.';

  @override
  String get paDriftOlder =>
      'Medido antes deste alinhamento: rode o assistente da etapa Guiamento de novo para verificar.';

  @override
  String unitsDitherHint(String arcsec, String guidePx) {
    return '= $arcsec″ no céu, $guidePx px da câmera de guiagem';
  }

  @override
  String unitsSettleHint(String guidePx) {
    return '= $guidePx px da câmera de guiagem';
  }

  @override
  String get unitsNeedOptics =>
      'Informe a óptica principal e a de guia para ver isto em pixels da câmera de guiagem';

  @override
  String get frameGuidingTitle => 'Guiagem';

  @override
  String frameGuidingRms(String total, String ra, String dec, String peak) {
    return 'Guiagem $total″ (RA $ra″, Dec $dec″), pico $peak″';
  }

  @override
  String get frameGuidingNone => 'Nada foi guiado durante este quadro';

  @override
  String frameStretchRa(String rms) {
    return 'Estrelas alongadas em RA: guiagem de RA $rms″ neste quadro';
  }

  @override
  String frameStretchDec(String rms) {
    return 'Estrelas alongadas em Dec: guiagem de Dec $rms″ neste quadro';
  }

  @override
  String frameStretchBetween(String rms) {
    return 'Estrelas alongadas entre RA e Dec: guiagem $rms″ neste quadro';
  }

  @override
  String frameStretchPicture(String angle) {
    return 'Estrelas alongadas a $angle° na imagem (ainda sem plate solve para separar RA de Dec)';
  }

  @override
  String frameGuidingHigh(String median) {
    return 'Guiagem bem pior que o normal desta noite, $median″';
  }

  @override
  String get frameStretchHigh =>
      'Estrelas bem mais alongadas que o normal desta noite';

  @override
  String get frameStartedUnsettled =>
      'Começou antes de a guiagem se estabilizar';

  @override
  String get frameNightTitle => 'Guiagem desta noite';

  @override
  String get frameNightTuningOff =>
      'O ajuste automático da guiagem está desligado.';

  @override
  String get frameNightNoChanges => 'O Ara não mudou a guiagem esta noite.';

  @override
  String get frameNightAxisRa => 'RA';

  @override
  String get frameNightAxisDec => 'Dec';

  @override
  String frameNightRaised(String axis, String pct) {
    return 'correção de $axis aumentada para $pct%';
  }

  @override
  String frameNightLowered(String axis, String pct) {
    return 'correção de $axis reduzida para $pct%';
  }

  @override
  String frameNightExposure(String sec) {
    return 'exposição de guiagem mudada para $sec s';
  }

  @override
  String frameNightLine(String time, String change, String outcome) {
    return '$time guiagem: $change$outcome';
  }

  @override
  String get frameNightRounder => ', estrelas mais redondas depois';

  @override
  String get frameNightBetter => ', guiagem melhor depois';

  @override
  String get frameNightNoWorse => ', sem piora depois';

  @override
  String get frameNightReverted => ', desfeito: os quadros pioraram';

  @override
  String get frameNightChecking => ', conferindo os próximos quadros';

  @override
  String get frameNightNoneFlagged => 'Nenhum quadro se destacou esta noite.';

  @override
  String frameNightFlaggedCount(String count, String total) {
    return '$count de $total quadros se destacaram';
  }

  @override
  String frameNightFlaggedLine(String time, String target, String reason) {
    return '$time $target: $reason';
  }

  @override
  String get frameNightNoFrames => 'Ainda não há quadros guiados esta noite.';

  @override
  String get darksTitle => 'Darks de guiagem';

  @override
  String get darksLineNone => 'Darks de guiagem: nenhum ainda';

  @override
  String darksLine(String binnings, String range, String date) {
    return 'Darks de guiagem: $binnings, $range, feitos em $date';
  }

  @override
  String darksTwoBinnings(String first, String second) {
    return '$first e $second';
  }

  @override
  String darksMinutes(int n) {
    return 'cerca de $n min';
  }

  @override
  String darksSeconds(int n) {
    return '$n s';
  }

  @override
  String darksIntro(String binnings, String range, String time) {
    return 'O Ara faz darks para $binnings, $range, para que os quadros de guiagem combinem com o que ele usa. Leva $time.';
  }

  @override
  String get darksCoverAuto =>
      'O Ara fecha a tampa para isso e depois a deixa como estava.';

  @override
  String get darksCapNote => 'O Ara pede que você tampe a luneta guia antes.';

  @override
  String get darksCapAsk =>
      'Coloque a tampa na luneta guia e toque em Continuar.';

  @override
  String get darksBuild => 'Fazer darks de guiagem';

  @override
  String get darksContinue => 'Continuar';

  @override
  String get darksStop => 'Parar';

  @override
  String get darksLater => 'Depois';

  @override
  String get darksClose => 'Fechar';

  @override
  String get darksTryAgain => 'Tentar de novo';

  @override
  String get darksClosingCover => 'Fechando a tampa…';

  @override
  String get darksChecking => 'Verificando que não entra luz…';

  @override
  String get darksOpeningCover => 'Abrindo a tampa…';

  @override
  String darksBuilding(String what) {
    return 'Fazendo darks ($what)…';
  }

  @override
  String darksTimeLeft(String time) {
    return 'faltam $time';
  }

  @override
  String get darksDone => 'Os darks de guiagem estão prontos.';

  @override
  String get capTakeOff => 'Tire a tampa da luneta guia.';

  @override
  String get capStillOn =>
      'A tampa ainda está na luneta guia? A câmera de guiagem só vê preto.';

  @override
  String get capStillOnShort => 'A tampa ainda está na luneta guia?';

  @override
  String get capStillOnDetail =>
      'A câmera de guiagem só vê preto. Tire a tampa da luneta guia.';

  @override
  String get capIsOff => 'Já tirei a tampa';

  @override
  String capGuiderSaid(String words) {
    return 'O guia disse: $words';
  }

  @override
  String get darksStopped =>
      'Parado. Nenhum dark de guiagem novo foi guardado.';

  @override
  String get darksMissingLine =>
      'Faltam darks de guiagem para o que o Ara pode usar.';

  @override
  String get darksRigSetupMissing =>
      'Ainda não feitos. Tampe a luneta guia e faça-os.';

  @override
  String get darksWizardToggle => 'Fazer darks de guiagem agora';

  @override
  String get darksWizardToggleHint =>
      'Depois de Salvar, o Ara pede que você tampe a luneta guia (ou fecha a tampa dela) e faz darks para cada binning que pode usar. Você pode pular.';

  @override
  String get darksWizardNotStarted =>
      'Os darks de guiagem não foram feitos. Conecte o guia e faça-os pela Configuração do setup ou pela etapa de Guiagem.';

  @override
  String get darksWizardDoneBody =>
      'Seu perfil está salvo e ativo. Agora os darks de guiagem: depois de iniciados, terminam no servidor mesmo se você sair.';

  @override
  String get darksChange => 'Mudar';

  @override
  String get darksShortest => 'Exposição mais curta';

  @override
  String get darksLongest => 'Exposição mais longa';

  @override
  String get darksBinning => 'Binning';

  @override
  String get darksBothBinnings => 'Ambos';

  @override
  String get darksOneBinningNote =>
      'O guia guarda darks de um binning por vez. O Ara guia com o que você escolher.';

  @override
  String get darksNarrowNote =>
      'Assim o Ara guia só com o que estes darks cobrem.';

  @override
  String get darksBuildAgain => 'Fazer de novo';

  @override
  String darksProgress(String binning, String exposure, int n, int count) {
    return 'Fazendo darks: $binning, $exposure ($n de $count)…';
  }

  @override
  String get darksStopping => 'Parando…';

  @override
  String get darksStoppingAfterSet =>
      'Parando depois deste conjunto de quadros…';

  @override
  String get darksReasonNone => 'Ainda não há darks de guiagem.';

  @override
  String get darksReasonCamera =>
      'Os darks de guiagem são de outra câmera de guiagem.';

  @override
  String get darksReasonGain =>
      'Os darks de guiagem foram feitos com outro ganho da câmera.';

  @override
  String get darksReasonTemperature =>
      'Os darks de guiagem foram feitos com a câmera em outra temperatura.';

  @override
  String get darksReasonBinning => 'Os darks de guiagem são de outro binning.';

  @override
  String get darksReasonExposure =>
      'Os darks de guiagem não cobrem as exposições com que o Ara guia.';

  @override
  String get darksReasonOld => 'Os darks de guiagem têm mais de 90 dias.';

  @override
  String get darksReasonPending =>
      'O Ara quer guiar com um binning ou uma exposição que ainda não tem darks.';

  @override
  String get darksReasonUnrecorded =>
      'O guia tem darks que o Ara não fez. O Ara não sabe se eles servem.';

  @override
  String darksReasonUnrecordedRange(String range) {
    return 'O guia tem darks de $range que o Ara não fez. O Ara não sabe se eles servem.';
  }

  @override
  String get darksMsgCoverNotClosed =>
      'A tampa não fechou. Feche-a, ou tampe a luneta guia, e tente de novo.';

  @override
  String get darksMsgStars =>
      'A câmera de guiagem vê estrelas. Tampe bem a luneta guia e tente de novo.';

  @override
  String get darksMsgLight =>
      'A câmera de guiagem vê luz. Tampe bem a luneta guia e tente de novo.';

  @override
  String get darksMsgNoCopy =>
      'O Ara não conseguiu guardar uma cópia dos darks que o guia tem. Verifique o espaço livre no setup e tente de novo.';

  @override
  String get darksMsgNotBack =>
      'O processo terminou antes da hora, e os darks de antes ainda não voltaram. O Ara guardou uma cópia e a coloca de volta quando o guia e a câmera de guiagem estiverem conectados e o setup tiver espaço livre.';

  @override
  String get darksMsgMayBeGone =>
      'O processo terminou antes da hora, e os darks de antes podem ter se perdido. O Ara não consegue guardar uma cópia deles neste setup.';

  @override
  String get darksMsgBinningNotRestored =>
      'O binning da câmera de guiagem não voltou ao que era. Se o guia ou a câmera de guiagem estiver sem conexão, conecte de novo, e o Ara tenta outra vez.';

  @override
  String get darksMsgNoBinTwo =>
      'A câmera de guiagem não faz binning 2×2. Os darks são para o binning em uso.';

  @override
  String get darksMsgEarlierBuild =>
      'O guia ainda está fazendo os darks de antes. Tente de novo daqui a alguns minutos.';

  @override
  String get darksMsgFinishedAnyway =>
      'Era tarde para parar: os darks estão prontos.';

  @override
  String get darksMsgProfileChanged =>
      'Outro perfil foi aberto durante a montagem, então o Ara não anotou estes darks para ele.';

  @override
  String get darksMsgCoverNotOpened =>
      'A tampa não abriu de novo. Abra-a antes de fotografar.';

  @override
  String get gsPart4 => 'Verificação guiada';

  @override
  String get gsPart4What =>
      'Depois do assistente: guia por 3 minutos e ajusta o assentamento, a agressividade e o dither pelo que vê.';

  @override
  String get gsChecking => 'Guiando por 3 minutos…';

  @override
  String stepGuidedRms(String rms) {
    return 'RMS guiado $rms″';
  }

  @override
  String stepSettle(String arcsec) {
    return 'assentamento $arcsec″';
  }

  @override
  String stepRaAggressiveness(String pct) {
    return 'agressividade RA $pct%';
  }

  @override
  String stepDecAggressiveness(String pct) {
    return 'agressividade Dec $pct%';
  }

  @override
  String stepDitherPx(String px) {
    return 'dither $px px';
  }

  @override
  String stepDitherEvery(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'dither a cada $n quadros',
      one: 'dither a cada quadro',
    );
    return '$_temp0';
  }

  @override
  String get homeAskTitle => 'A montagem está em Home?';

  @override
  String get homeAskCheckedTitle => 'Posição da montagem verificada';

  @override
  String get homeAskWhyAtHomeOnConnect =>
      'Ela disse Home assim que conectou. Ela também faz isso depois de uma queda de energia, para onde quer que aponte, então o Ara confere com você antes de movê-la.';

  @override
  String get homeAskWhyPoseJumpOnReconnect =>
      'A posição dela mudou enquanto estava desconectada, como depois de uma queda de energia, então o Ara confere com você antes de movê-la.';

  @override
  String get homeAskWhyAtHomeWithoutCommand =>
      'Ela passou a dizer Home sem que nada fosse pedido, como depois de uma piscada de energia, então o Ara confere com você antes de movê-la.';

  @override
  String get homeAskWhyPoseJumpInSession =>
      'A posição dela pulou sem que nada fosse pedido, como depois de uma piscada de energia, então o Ara confere com você antes de movê-la.';

  @override
  String get homeAskWhyStopUnconfirmed =>
      'O Ara não conseguiu confirmar que a montagem parou depois que o Alinhamento polar a moveu, então ela pode ter continuado. O Ara confere com você antes de movê-la.';

  @override
  String get homeAskWhyNotReadYet =>
      'Ela acabou de conectar e o Ara ainda está lendo para onde aponta. Tente de novo em alguns segundos.';

  @override
  String get homeAskWhere => 'Para onde a montagem diz que aponta';

  @override
  String get homeAskWhereShort => 'A montagem diz';

  @override
  String get homeAskLive => '● ao vivo da montagem';

  @override
  String get homeAskRa => 'AR';

  @override
  String get homeAskDec => 'Dec';

  @override
  String get homeAskAlt => 'Alt';

  @override
  String get homeAskAz => 'Az';

  @override
  String get homeAskPierSide => 'Lado do pilar';

  @override
  String get homeAskEast => 'Leste';

  @override
  String get homeAskWest => 'Oeste';

  @override
  String get homeAskAtHome => 'Em Home';

  @override
  String get homeAskNotAtHome => 'Fora de Home';

  @override
  String get homeAskTracking => 'Rastreando';

  @override
  String get homeAskNotTracking => 'Sem rastrear';

  @override
  String homeAskPole(String dec, String alt) {
    return 'Home é o polo: Dec $dec, Alt $alt (sua latitude), contrapesos para baixo.';
  }

  @override
  String homeAskPoleNoSite(String dec) {
    return 'Home é o polo: Dec $dec, contrapesos para baixo.';
  }

  @override
  String get homeAskYes => 'Sim, está em Home';

  @override
  String get homeAskPhoto => 'Conferir com uma foto';

  @override
  String get homeAskSendHome => 'Mandar para Home';

  @override
  String get homeAskCancel => 'Cancelar';

  @override
  String get homeAskTryAgain => 'Tentar de novo';

  @override
  String get homeAskSayNotHome =>
      'Ela não diz Home agora: mande-a para Home primeiro e depois responda.';

  @override
  String get homeAskGoingHome => 'Indo para Home…';

  @override
  String get homeAskAtHomeNow => 'Ela diz Home agora. Está mesmo no polo?';

  @override
  String get homeAskPhotoRunning =>
      'Tirando uma foto para ver para onde aponta…';

  @override
  String get homeAskPhotoTook =>
      'O Ara tirou uma foto e achou para onde aponta.';

  @override
  String get homeAskPhotoAgrees =>
      'A foto concorda com para onde a montagem diz que aponta.';

  @override
  String get homeAskPhotoDisagrees => 'A foto discorda';

  @override
  String homeAskCompare(String photo, String mount, String apart) {
    return 'Foto: Dec $photo · Montagem: Dec $mount · $apart de diferença';
  }

  @override
  String get homeAskLostTrackHome =>
      'A montagem perdeu a noção de onde está. Mande-a para Home e confira de novo.';

  @override
  String get homeAskLostTrackHand =>
      'A montagem perdeu a noção de onde está. Mande-a para Home pelo controle de mão, ou gire-a até o polo com a mão, e confira de novo.';

  @override
  String get homeAskCheckAgain => 'Conferir de novo';

  @override
  String homeAskCarryOn(String action) {
    return 'Continuar com $action';
  }

  @override
  String get homeAskActionPolarAlign => 'Alinhamento polar';

  @override
  String get homeAskActionRepeatTest => 'o teste de repetição';

  @override
  String get homeAskActionGuiding => 'a etapa de Guiagem';

  @override
  String get homeAskActionGoTo => 'o GoTo';

  @override
  String get homeAskActionPark => 'Estacionar';

  @override
  String get homeAskActionHome => 'Home';

  @override
  String get homeAskActionCenter => 'Centralizar';

  @override
  String get homeAskActionPlan => 'o plano';

  @override
  String get homeAskConnectTitle => 'Montagem conectada. Ela está em Home?';

  @override
  String homeAskConnectBody(String dec, String alt) {
    return 'Ela diz Dec $dec, Alt $alt. Responda agora e o Alinhamento polar não vai precisar perguntar.';
  }

  @override
  String homeAskConnectBodyNoAlt(String dec) {
    return 'Ela diz Dec $dec. Responda agora e o Alinhamento polar não vai precisar perguntar.';
  }

  @override
  String get homeAskNotSure => 'Não sei';

  @override
  String get paHereRefusalCounterweightUp =>
      'O Alinhamento Polar não pode começar daqui: o contrapeso está acima do nível onde o telescópio aponta agora. Aponte o telescópio para o outro lado do meridiano, com o contrapeso para baixo, e comece de novo.';

  @override
  String get paHereRefusalHorizon =>
      'O Alinhamento Polar não pode girar a montagem com segurança daqui: os giros levariam o telescópio abaixo do seu horizonte. Aponte mais alto no leste ou mais perto do meridiano e comece de novo.';

  @override
  String get paHereRefusalCounterweight =>
      'O Alinhamento Polar não pode girar a montagem com segurança daqui: os giros levantariam o contrapeso acima do nível. Aponte mais alto no leste ou mais perto do meridiano e comece de novo.';

  @override
  String get paHereRefusalClearance =>
      'O Alinhamento Polar não pode girar a montagem com segurança daqui: os giros levariam o telescópio além do limite de folga. Aponte mais baixo no céu, mais perto do meridiano, e comece de novo.';

  @override
  String get paHereRefusalUnread =>
      'O Alinhamento Polar não pode começar daqui: a montagem não informou para onde aponta. Verifique a conexão da montagem e comece de novo.';

  @override
  String get paHereRefusalGeneric =>
      'O Alinhamento Polar não pode girar a montagem com segurança daqui. Aponte mais alto no leste ou mais perto do meridiano e comece de novo.';

  @override
  String get paHerePoleTitleNorth =>
      'Você consegue ver a Polaris pelo telescópio?';

  @override
  String get paHerePoleTitleSouth =>
      'Você consegue ver a Sigma Octantis pelo telescópio?';

  @override
  String get paHerePoleBody =>
      'O Alinhamento Polar funciona melhor a partir da posição Home, apontando para o polo. Se árvores ou uma casa estiverem no caminho, ele pode começar de qualquer trecho de céu limpo.';

  @override
  String get paHerePoleYes => 'Sim, começar da Home';

  @override
  String get paHerePoleYesSub => 'O jeito comum. Nada para apontar.';

  @override
  String get paHerePoleNo => 'Não, começar de onde ele aponta';

  @override
  String get paHerePoleNoSubNorth =>
      'Aponte para um céu limpo, de preferência alto ao sul, e depois Iniciar.';

  @override
  String get paHerePoleNoSubSouth =>
      'Aponte para um céu limpo, de preferência alto ao norte, e depois Iniciar.';

  @override
  String get paHerePointTitle => 'Começar de onde ele aponta';

  @override
  String get paHerePointNorth =>
      'Aponte o telescópio para um céu limpo, de preferência alto ao sul, e toque em Iniciar.';

  @override
  String get paHerePointSouth =>
      'Aponte o telescópio para um céu limpo, de preferência alto ao norte, e toque em Iniciar.';

  @override
  String get paHereCancel => 'Cancelar';

  @override
  String get paHereModeLabel => 'Começar de';

  @override
  String get paHereModeHome => 'Home';

  @override
  String get paHereModeHere => 'Aqui';

  @override
  String get flipAlertTitle => 'A montagem está prestes a virar';

  @override
  String flipAlertMovesIn(String time) {
    return 'A montagem se move em $time';
  }

  @override
  String get flipAlertMovesSoon => 'A montagem se move em breve';

  @override
  String get flipAlertMoving => 'A montagem está se movendo agora';

  @override
  String get flipAlertWhy =>
      'Nenhuma virada de meridiano foi confirmada neste perfil ainda. Pare a sessão se o telescópio puder bater na montagem.';

  @override
  String get flipAlertStopRun => 'Parar a sessão';

  @override
  String get flipAlertKeepGoing => 'OK, continuar';

  @override
  String get flipAlertStopping => 'Parando a sessão…';

  @override
  String get flipAlertStopped => 'A sessão foi parada';

  @override
  String get flipAlertTrackingAgain =>
      'A montagem voltou a rastrear, então o telescópio continua se movendo com o céu. Pare o rastreamento ou estacione a montagem se o telescópio puder bater nela.';

  @override
  String get flipAlertTrackingStopped => 'A montagem parou de rastrear.';

  @override
  String get flipAlertParking => 'A montagem está estacionando.';

  @override
  String get flipAlertStopTracking => 'Parar rastreamento';

  @override
  String get flipAlertActionStopTracking => 'parar o rastreamento';

  @override
  String get flipAlertActionPark => 'estacionar a montagem';

  @override
  String get guidePausedRun =>
      'A sessão está pausada. Pressione Retomar para continuar.';

  @override
  String wizardEditTitle(String name) {
    return 'Editar $name';
  }

  @override
  String get wizardEditReviewIntro =>
      'Estas são as configurações salvas. Toque em Editar para mudar uma seção; depois escolha Salvar alterações. Todo o resto fica como está.';

  @override
  String get wizardEditChangedIntro =>
      'Você tem alterações que ainda não foram salvas. Escolha Salvar alterações para mantê-las.';

  @override
  String get wizardEditBasicsIntro =>
      'O nome deste perfil e seu local de observação.';

  @override
  String get wizardEditInSettings => 'Altere em Configurações';

  @override
  String get wizardEditBackToReview => 'Voltar à revisão';

  @override
  String get wizardEditSave => 'Salvar alterações';

  @override
  String wizardEditSaved(String name) {
    return 'Salvo: $name';
  }

  @override
  String get wizardEditNothing => 'Nada foi alterado.';

  @override
  String wizardEditUnsaved(String name) {
    return 'Suas alterações em $name não foram salvas.';
  }

  @override
  String get wizardEditNoAnswer =>
      'Seu setup não respondeu. Suas alterações continuam aqui: tente de novo quando ele voltar.';

  @override
  String wizardEditNotActive(String name) {
    return '$name não é mais o perfil ativo do seu setup, então o Ara não o salvou. Ative-o e abra Editar de novo.';
  }

  @override
  String get wizardEditBusy =>
      'Um plano ou a guiagem está em andamento. Pare antes de salvar. Suas alterações continuam aqui.';

  @override
  String get wizardEditChangedElsewhere =>
      'Estas configurações foram alteradas no seu setup ou em outro dispositivo. O Ara não as substituiu. Feche esta página e abra Editar de novo para vê-las.';

  @override
  String get wizardEditSavedSome =>
      'Parte das suas alterações foi salva antes disso.';

  @override
  String wizardEditAskTitle(String name) {
    return 'Mudar para $name?';
  }

  @override
  String get wizardEditAskBody =>
      'O Ara só edita o perfil ativo. Por isso, ele ativa este primeiro e conecta os dispositivos dele.';

  @override
  String get wizardEditAskYes => 'Mudar e editar';

  @override
  String get wizardEditSwitchBusy =>
      'Um plano ou a guiagem está em andamento. Pare antes de mudar para outro perfil.';

  @override
  String get profilesTitle => 'Perfis';

  @override
  String get profilesImport => 'Importar';

  @override
  String get profileImportNoRig =>
      'Conecte-se ao seu setup primeiro para importar um perfil.';

  @override
  String get profileImportPick => 'Escolha um arquivo de perfil compartilhado';

  @override
  String get profileImportActionPick => 'abrir o seletor de arquivos';

  @override
  String get profileImportUnreadable =>
      'Não foi possível ler o arquivo escolhido.';

  @override
  String get profileImportTooLarge =>
      'Esse arquivo é grande demais para ser um perfil compartilhado.';

  @override
  String get profileImportNotShare =>
      'Esse arquivo não é um perfil compartilhado.';

  @override
  String get profileImportActionRead => 'ler esse arquivo de perfil';

  @override
  String get profileImportActionImport => 'importar esse perfil';

  @override
  String profileImportDone(String name) {
    return '\"$name\" importado — ative-o e depois configure seus dispositivos no assistente.';
  }

  @override
  String profileImportTitle(String name) {
    return 'Importar \"$name\"?';
  }

  @override
  String get profileImportAsk =>
      'Importar este perfil compartilhado como um novo modelo?';

  @override
  String get profileImportYouSetUp =>
      'Você configura estes itens depois de importar:';

  @override
  String get profileImportExpired =>
      'Esta prévia expirou — escolha o arquivo de novo para importar.';

  @override
  String profileImportExpires(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: 'cerca de $minutes minutos',
      one: 'cerca de um minuto',
      zero: 'menos de um minuto',
    );
    return 'Importe em $_temp0 — depois disso esta prévia expira.';
  }

  @override
  String get profilesAdd => 'Adicionar perfil';

  @override
  String get profilesNone =>
      'Ainda não há perfis. Escolha Adicionar perfil para criar um.';

  @override
  String get profilesActive => 'Ativo';

  @override
  String get profilesMakeActive => 'Tornar ativo';

  @override
  String get profilesRename => 'Renomear';

  @override
  String get profilesRenameTitle => 'Renomear perfil';

  @override
  String get profilesExport => 'Exportar…';

  @override
  String get profilesDelete => 'Excluir';

  @override
  String get wizardEditEquipmentIntro =>
      'O equipamento que este perfil usa. Um dispositivo desligado continua no perfil. Uma nova escolha é conectada quando você salva.';

  @override
  String get wizardEditGearUnknown =>
      'O Ara não conseguiu ler quais dispositivos este perfil usa, então eles ficam como estão. Você pode mudar todo o resto.';

  @override
  String get wizardEditGearKept => 'Ficam como estão';

  @override
  String wizardEditNewGear(String names) {
    return 'Equipamento novo: $names. O Ara o conecta quando você salva. O que o Ara aprendeu do antigo, como foco ou guiagem, começa de novo.';
  }

  @override
  String get wizardEditGuidingIntro =>
      'Como você guia e sua faixa de exposição. Salvar não tira novos darks.';

  @override
  String get wizardEditFocalLength => 'Distância focal (mm)';

  @override
  String get wizardEditAperture => 'Abertura (mm)';

  @override
  String get wizardEditPixelSize => 'Tamanho do pixel (µm)';

  @override
  String get wizardEditPixelSizeNote =>
      'A câmera define este valor de novo a cada conexão, se ela o informar.';

  @override
  String get wizardEditFilterNames => 'Nomes dos filtros';

  @override
  String get wizardEditFilterNamesNote =>
      'Na ordem das posições, separados por vírgula.';

  @override
  String get wizardEditGuiderNotTold =>
      'O guia não recebeu suas novas configurações. Envie-as em Configurações → OpenAstro Guider.';

  @override
  String get actionReadProfile => 'ler este perfil';

  @override
  String get actionSaveProfileChanges => 'salvar suas alterações';

  @override
  String wizardReviewFlipStops(int minutes) {
    return 'O Ara para a montagem $minutes min antes do meridiano e avisa você';
  }

  @override
  String get wizardReviewFlipPast =>
      'Nunca. A montagem continua rastreando depois do meridiano';

  @override
  String get wizardFlipUnknownNote =>
      'Até você escolher, o setup mantém a configuração que tem.';

  @override
  String get wizardFlipAutoNote =>
      'O Ara inverte a montagem sozinho e continua o plano.';

  @override
  String get wizardFlipPromptNote =>
      'O Ara para a montagem antes do meridiano, pausa o plano e avisa você. Ele não faz a virada.';

  @override
  String get wizardFlipNeverNote =>
      'Cuidado: o Ara não inverte nem para a montagem no meridiano, e o telescópio pode bater no tripé.';

  @override
  String get rigSettleLabel => 'Estabilização após mover (s)';

  @override
  String get rigSettleNote =>
      'Quanto o Ara espera antes de continuar. Vazio: 5 s. A virada tem seu próprio tempo.';

  @override
  String rigSettleRange(int max) {
    return 'Digite de 0 a $max ou deixe vazio.';
  }

  @override
  String rigSettleSeconds(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: '$seconds s',
      zero: 'Sem espera',
    );
    return '$_temp0';
  }

  @override
  String get rigSettleDefault => 'Escolhido pelo Ara (5 s)';

  @override
  String get rigRotatorMin => 'Ângulo mínimo (°)';

  @override
  String get rigRotatorMax => 'Ângulo máximo (°)';

  @override
  String get rigRotatorNote =>
      'Até onde os cabos deixam o rotador girar, nos ângulos dele (mecânicos). A faixa sobe do mínimo ao máximo: 350 a 10 são 20°. Deixe os dois vazios para não ter limites. Defina-os de novo se mudar a inversão de sentido.';

  @override
  String get rigRotatorOneMissing =>
      'Preencha os dois ângulos ou deixe os dois vazios.';

  @override
  String get rigRotatorOutOfBounds => 'Use ângulos de -360 a 360.';

  @override
  String get rigRotatorSameAngle =>
      'Os dois ângulos são iguais: o rotador não poderia girar.';

  @override
  String get rigRotatorFullTurn =>
      'Isso é uma volta completa. Deixe pelo menos 2° de fora ou deixe os dois vazios para não ter limites.';

  @override
  String get rigRotatorNoLimits => 'Sem limites';

  @override
  String get rigBridgeBad =>
      'Use host ou host:porta, por exemplo 192.168.1.50:6800.';

  @override
  String get rigBridgeNote =>
      'Vazio: o Ara o procura sozinho. Com um endereço, o Ara consulta esse também.';

  @override
  String get rigSetupTooOld =>
      'Seu setup precisa de um software mais novo para guardar o tempo de estabilização, os limites do rotador ou um endereço do AlpacaBridge.';

  @override
  String refusalRotatorOutOfRange(String target, String min, String max) {
    return 'O rotador não pode girar até $target°. Seus limites permitem de $min° a $max°. Mude-os em Configurações → Rig limits & bridge ou use outra rotação.';
  }

  @override
  String get refusalRotatorAngleUnreadable =>
      'O rotador não informa para onde aponta, então o Ara não consegue mantê-lo dentro dos seus limites. Conecte-o de novo e tente outra vez.';

  @override
  String get refusalRotatorNotConnected =>
      'Nenhum rotador está conectado. Conecte-o e tente de novo.';

  @override
  String get refusalFlatPanelNotConnected =>
      'Nenhum painel de flat está conectado. Conecte-o e tente de novo.';

  @override
  String get refusalFocuserCannotStop =>
      'Este focalizador não pode ser parado.';

  @override
  String get refusalFlatCoverCannotStop => 'Esta tampa não pode ser parada.';

  @override
  String get refusalDomeNotConnected =>
      'Nenhuma cúpula está conectada. Conecte-a e tente de novo.';

  @override
  String get deviceTargetShort => 'Alvo';

  @override
  String get deviceRefocusInPlans => 'Refocar nos planos';

  @override
  String get deviceKeepSharp => 'Manter nítido';

  @override
  String get deviceTurnToLabel => 'Girar até';

  @override
  String get deviceReverse => 'Inverter';

  @override
  String get rotatorReverseDirection => 'Inverter direção';

  @override
  String get padStopGuidingShort => 'Pare o guiamento para mover';

  @override
  String limitsAndUp(int deg) {
    return '$deg° para cima';
  }

  @override
  String limitsBetween(int low, int high) {
    return '$low° a $high°';
  }

  @override
  String get deviceFollowMount => 'Seguir montagem';

  @override
  String get deviceAutofocusFilter => 'Filtro do autofoco';

  @override
  String get previewShots => 'Fotos';

  @override
  String calibrationFlatsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count flats',
      one: '1 flat',
    );
    return '$_temp0';
  }

  @override
  String get guiderDitherEvery => 'Dither a cada';

  @override
  String get focusToolsRow => 'Ferramentas de foco';

  @override
  String get focusToolsRowHint => 'Manual, offsets';

  @override
  String get polarGoHome => 'Ir para Home';

  @override
  String get polarStartOver => 'Recomeçar';

  @override
  String get polarDoneCheck => 'Pronto, verificar';

  @override
  String get guideGraphLines => 'RA contínua · Dec tracejada';

  @override
  String get gsOnceANight => 'Uma vez por noite';

  @override
  String get planQueue => 'Fila';

  @override
  String planQueueTargets(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count alvos',
      one: '1 alvo',
    );
    return '$_temp0';
  }

  @override
  String get planQueueEmpty => 'Vazia';

  @override
  String get planQueueNothing =>
      'Ainda não há nada na fila. Escolha um alvo e toque em Adicionar à fila.';

  @override
  String get planQueueEdit => 'Editar';

  @override
  String get planQueueFirst => 'primeiro';

  @override
  String get planQueueNow => 'agora';

  @override
  String get planQueueThen => 'depois';

  @override
  String get planGuidingFlats => 'Guiagem, flats';

  @override
  String get planOptions => 'Opções do plano';

  @override
  String get planSeconds => 'Segundos';

  @override
  String get planOtherLengths => 'Outras durações';

  @override
  String get planFramesEach => 'Quadros cada';

  @override
  String get planFilters => 'Filtros';

  @override
  String get planStartWhen => 'Início';

  @override
  String get planStartNowShort => 'Agora';

  @override
  String get planStartDarkShort => 'Escuro';

  @override
  String get planStartTimeShort => 'Hora';

  @override
  String get planFlatsTargetShort => 'Alvo';

  @override
  String get planFlatsEndShort => 'Fim';

  @override
  String get planFramingRow => 'Enquadramento';

  @override
  String get planFramingCentered => 'Centralizado';

  @override
  String planFootNow(String duration) {
    return '$duration · começa agora';
  }

  @override
  String planFootFit(int fits, int total) {
    return 'Cabem $fits de $total quadros esta noite';
  }

  @override
  String planFootFitShort(int fits, int total) {
    return 'Cabem $fits de $total';
  }

  @override
  String planFootDark(String duration) {
    return '$duration · começa ao escurecer';
  }

  @override
  String planFootAt(String duration, String time) {
    return '$duration · começa às $time';
  }

  @override
  String planCountOf(int done, int total) {
    return '$done de $total';
  }

  @override
  String planFramesDone(int done, int total) {
    return '$done de $total prontos';
  }

  @override
  String planToGo(String duration) {
    return 'faltam $duration';
  }

  @override
  String planEndsAt(String time) {
    return 'termina $time';
  }

  @override
  String planNextTarget(String name) {
    return 'Próximo: $name';
  }

  @override
  String get planOpenMonitor => 'Abrir o Monitor';

  @override
  String planRunningGuiding(String state, String rms) {
    return '$state · guiagem $rms';
  }

  @override
  String get bestAboveShort => 'Acima de';

  @override
  String monitorFrameCount(int frame, int frames) {
    return 'Quadro $frame de $frames';
  }

  @override
  String get monitorThisTarget => 'Este alvo';

  @override
  String monitorDoneToGo(String done, String left) {
    return '$done feitos, faltam $left';
  }

  @override
  String get monitorFactGuiding => 'guiagem';

  @override
  String get monitorFactStarSize => 'tamanho das estrelas';

  @override
  String get monitorFactStars => 'estrelas';

  @override
  String get monitorFactAltitude => 'altitude';

  @override
  String get monitorFactCamera => 'câmera';

  @override
  String get monitorFactFlip => 'até a virada';

  @override
  String get monitorTraceKey => 'RA contínua · Dec tracejada';

  @override
  String get monitorMarkNow => 'agora';

  @override
  String get monitorMarkFlip => 'virada';

  @override
  String get monitorMarkPark => 'estacionar';

  @override
  String get monitorMarkDark => 'escuro de';

  @override
  String get monitorMarkDawn => 'escuro até';

  @override
  String libraryAll(int count) {
    return 'Todos os $count';
  }

  @override
  String get libraryFewer => 'Menos';

  @override
  String statsHeatHead(int weeks) {
    return 'Últimas $weeks semanas, mais claro é mais horas';
  }

  @override
  String get statsLightFrames => 'Quadros de luz';

  @override
  String get statsSessions => 'Sessões';

  @override
  String get statsAllFrames => 'Quadros no total';

  @override
  String get statsLastImaged => 'Última captura';

  @override
  String get statsBestFrames => 'Melhores quadros';

  @override
  String get statsScore => 'nota';

  @override
  String get statsUnnamedTarget => 'Sem nome';

  @override
  String get statsAchievements => 'Conquistas';

  @override
  String statsEarnedCount(int count) {
    return '$count ganhas';
  }

  @override
  String get statsGuidingError => 'erro';

  @override
  String get statsGuidedFrames => 'quadros';

  @override
  String get statsStoodOut => 'destoaram';

  @override
  String statsHeatMost(String hours) {
    return 'máximo $hours';
  }

  @override
  String get settingsSiteTime => 'Local e hora';

  @override
  String get settingsStorageHealth => 'Armazenamento e estado';

  @override
  String get settingsOpticsShort => 'Óptica';

  @override
  String shellGearConnected(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count conectados',
      one: '1 conectado',
      zero: '0 conectados',
    );
    return '$_temp0';
  }

  @override
  String get shutdownMountLeaveShort => 'Deixar';

  @override
  String skyGoToTurnsShort(int degrees) {
    return 'Ela gira cerca de $degrees° e acompanha o objeto. Nada é fotografado.';
  }

  @override
  String get skyGoToTracksShort =>
      'Ela vai até lá e acompanha o objeto. Nada é fotografado.';

  @override
  String get skyGoToLeftFact => 'faltam';

  @override
  String get skyGoToDoneFact => 'feitos';

  @override
  String skyThereTitle(String name) {
    return 'Em $name';
  }

  @override
  String get skyThereTracking => 'Chegou e acompanha';

  @override
  String get skyThereNotTracking => 'Chegou, não acompanha';

  @override
  String skyThereOff(String distance) {
    return 'Montagem: $distance′ de erro';
  }

  @override
  String get skyHeightNow => 'agora';

  @override
  String get guideStatsTitle => 'Números da guiagem';

  @override
  String get guideStatsRunning => 'em andamento';

  @override
  String get guideStatsLogs => 'Logs de guiagem';

  @override
  String get guideStatsLog => 'Log de guiagem';

  @override
  String get guideStatsSession => 'Sessão';

  @override
  String guideStatsFrames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count quadros',
      one: '1 quadro',
      zero: '0 quadros',
    );
    return '$_temp0';
  }

  @override
  String get guideStatsRmsTotal => 'RMS total';

  @override
  String guideStatsRaDrift(String drift) {
    return 'AR $drift';
  }

  @override
  String get guideStatsDecDrift => 'Deriva Dec';

  @override
  String get guideStatsRaOscillation => 'Oscilação AR';

  @override
  String get guideStatsOscHigh => 'alta';

  @override
  String get guideStatsOscLow => 'baixa';

  @override
  String get guideStatsOscUsual => 'normal';

  @override
  String get guideStatsWeakerRa => 'AR é o eixo mais fraco.';

  @override
  String get guideStatsWeakerDec => 'Dec é o eixo mais fraco.';

  @override
  String get guideStatsEven => 'AR e Dec estão parecidos.';

  @override
  String get guideStatsSteadyDec =>
      'Dec deriva de forma constante, o que costuma indicar o alinhamento polar.';

  @override
  String get guideStatsSteadyRa => 'AR deriva de forma constante.';

  @override
  String get guideStatsNoDrift => 'Sem deriva constante.';

  @override
  String get guideStatsOscHighWhy =>
      'AR oscila de um lado para o outro: as correções podem estar fortes demais.';

  @override
  String get guideStatsOscLowWhy =>
      'AR demora a voltar: as correções podem estar fracas demais.';

  @override
  String get guideStatsTimeline => 'Linha do tempo';

  @override
  String get guideStatsTimelineLabel =>
      'Os erros de AR e Dec ao longo da sessão';

  @override
  String get guideStatsWhole => 'Sessão inteira';

  @override
  String guideStatsSpan(String from, String to) {
    return '$from a $to';
  }

  @override
  String get guideStatsDragHint =>
      'Arraste sobre o gráfico para ver os números de uma parte da sessão.';

  @override
  String get guideStatsFrom => 'De';

  @override
  String get guideStatsTo => 'Até';

  @override
  String get guideStatsDither => 'Dither';

  @override
  String get guideStatsIncludeSettling => 'Incluir a estabilização';

  @override
  String get guideStatsIncludeSettlingWhat =>
      'Quadros enquanto a montagem estabiliza após um dither';

  @override
  String get guideStatsScatter => 'AR e Dec juntos';

  @override
  String get guideStatsScatterLabel =>
      'Um ponto para cada quadro de guiagem: o erro de AR na horizontal e o de Dec na vertical';

  @override
  String get guideStatsRings => 'Anéis em 1″ e 2″';

  @override
  String get guideStatsRingPx => 'Anel em 0,5 px';

  @override
  String get guideStatsNumbers => 'Números';

  @override
  String get guideStatsPeak => 'Pico';

  @override
  String get guideStatsDriftPerMin => 'Deriva por minuto';

  @override
  String get guideStatsOscIndex => 'Índice de oscilação';

  @override
  String get guideStatsTotal => 'Total';

  @override
  String guideStatsUsed(String used, String total) {
    return '$used de $total quadros usados';
  }

  @override
  String get guideStatsHow =>
      'RMS é o quanto o erro se espalha em torno da média, como no PHD2. A faixa de guiagem conta a partir de zero, então os dois podem diferir um pouco. A deriva é uma reta ajustada a cada eixo. O índice de oscilação é a parte dos erros de AR que troca de lado de um quadro para o outro: 0,5 é aleatório. Dithers e quadros com a estrela perdida nunca contam. Os horários são os do seu setup.';

  @override
  String get guideStatsNoScale =>
      'Este log não tem a escala de pixel, então os números estão em pixels.';

  @override
  String get guideStatsNone =>
      'Ainda não há logs de guiagem no seu setup. O guia grava um enquanto guia.';

  @override
  String get guideStatsNoSessions =>
      'Ainda não há nenhuma sessão de guiagem nos seus logs.';

  @override
  String get guideStatsNoSession => 'O guia não guiou neste log.';

  @override
  String get guideStatsNoFrames =>
      'Nenhum quadro de guiagem conta nesta parte da sessão.';

  @override
  String get guideStatsActionRead => 'ler os logs de guiagem';

  @override
  String get guideLogsUnreadable =>
      'O Ara no seu setup não tem permissão para ler os logs do guia.';

  @override
  String boxFound(String name) {
    return 'Novo SBC encontrado. $name';
  }

  @override
  String get boxSetUp => 'Instalar';

  @override
  String boxSettingUp(String name) {
    return 'Instalando em $name…';
  }

  @override
  String get boxShow => 'Ver';

  @override
  String get boxSetUpNew => 'Instalar em um novo SBC';

  @override
  String get boxLooking => 'Procurando um novo SBC nesta rede…';

  @override
  String get boxLookingCable =>
      'Conecte o SBC ao roteador com um cabo de rede e ligue-o. Ele aparece aqui cerca de um minuto depois.';

  @override
  String get boxLookingWifi =>
      'Sem cabo? Conecte este aparelho ao Wi-Fi do próprio SBC. O nome dele começa com OpenAstro.';

  @override
  String boxAsking(String name) {
    return 'Consultando $name…';
  }

  @override
  String get boxInstalls => 'O Ara instala neste SBC:';

  @override
  String get boxServerPart => 'Ara Server com Ara Solver';

  @override
  String get boxServerHint =>
      'Conduz sua noite no SBC e descobre para onde o telescópio aponta.';

  @override
  String get boxGuiderPart => 'Ara Guider';

  @override
  String get boxGuiderHint => 'Mantém a montagem na estrela.';

  @override
  String get boxBridgeFirst =>
      'O AlpacaBridge deste SBC é atualizado antes. Ele reinicia, e o equipamento conectado a ele é desconectado. Não comece durante uma exposição ou um movimento da montagem.';

  @override
  String get boxCable =>
      'O SBC precisa de internet para isso. Conecte-o ao roteador com um cabo de rede.';

  @override
  String get boxUseWifi => 'Usar Wi-Fi';

  @override
  String get boxStart => 'Começar';

  @override
  String get boxPartOne => 'Etapa 1 de 2: atualizando o AlpacaBridge';

  @override
  String boxPartTwo(String parts) {
    String _temp0 = intl.Intl.selectLogic(parts, {
      'server': 'Etapa 2 de 2: instalando o Ara Server com Ara Solver',
      'guider': 'Etapa 2 de 2: instalando o Ara Guider',
      'none': 'Etapa 2 de 2: esperando o Ara responder',
      'other':
          'Etapa 2 de 2: instalando o Ara Server com Ara Solver e o Ara Guider',
    });
    return '$_temp0';
  }

  @override
  String boxInstalling(String parts) {
    String _temp0 = intl.Intl.selectLogic(parts, {
      'server': 'Instalando o Ara Server com Ara Solver',
      'guider': 'Instalando o Ara Guider',
      'none': 'O Ara está instalado. Esperando ele responder',
      'other': 'Instalando o Ara Server com Ara Solver e o Ara Guider',
    });
    return '$_temp0';
  }

  @override
  String get boxStepBridge => 'Atualizar o AlpacaBridge';

  @override
  String get boxStepCheck => 'Verificar o SBC';

  @override
  String get boxStepDownload => 'Baixar';

  @override
  String get boxStepPrepare => 'Preparar';

  @override
  String get boxStepInstall => 'Instalar';

  @override
  String get boxStepStart => 'Iniciar o Ara';

  @override
  String get boxStepVerify => 'Testar se o Ara responde';

  @override
  String get boxStepDone => 'feito';

  @override
  String get boxStepNow => 'em andamento';

  @override
  String get boxLeaveOn =>
      'Deixe o SBC ligado. Você pode sair desta página e voltar.';

  @override
  String get boxSilent =>
      'O SBC não responde agora. Ele pode estar reiniciando.';

  @override
  String get boxDoneConnecting => 'Pronto. Conectando…';

  @override
  String boxDone(String name) {
    return 'Pronto. $name está preparado.';
  }

  @override
  String get boxNotInstalled => 'O Ara ainda não foi instalado';

  @override
  String get boxNotFinished => 'A instalação não terminou';

  @override
  String get boxTryAgain => 'Tentar de novo';

  @override
  String boxPageFailed(String address) {
    return 'Não foi possível abrir o navegador. Abra $address você mesmo.';
  }

  @override
  String get boxProblemBusy =>
      'O SBC está usando o seu equipamento. Espere terminar e tente de novo.';

  @override
  String get boxProblemTracking =>
      'A montagem está rastreando. Pare o rastreamento ou estacione-a e tente de novo.';

  @override
  String get boxProblemOtherUpdate =>
      'O SBC está instalando outra atualização. Espere alguns minutos e tente de novo.';

  @override
  String get boxProblemNotOnServer =>
      'O servidor de download ainda não tem o Ara para este SBC. Tente de novo mais tarde.';

  @override
  String get boxProblemNoInternet =>
      'O SBC está sem internet. Conecte-o ao roteador com um cabo de rede e tente de novo.';

  @override
  String get boxProblemUnreachable =>
      'O SBC não alcança o servidor de download. Verifique a conexão dele com a internet e tente de novo.';

  @override
  String get boxProblemClock =>
      'O relógio do SBC está errado e o Ara não conseguiu acertá-lo. Conecte o SBC à internet, espere um minuto e tente de novo.';

  @override
  String get boxProblemSpace =>
      'O SBC tem pouco espaço livre. Libere espaço ou use um cartão maior e tente de novo.';

  @override
  String get boxProblemApt => 'O SBC não conseguiu instalar os pacotes.';

  @override
  String get boxProblemStart =>
      'O Ara está instalado, mas não iniciou. Reinicie o SBC e tente de novo.';

  @override
  String get boxProblemInterrupted =>
      'A instalação foi interrompida, talvez por falta de energia. Tente de novo.';

  @override
  String get boxProblemInternal =>
      'Algo deu errado no SBC. Reinicie-o e tente de novo.';

  @override
  String get boxProblemNoAnswer =>
      'O SBC não responde. Verifique a energia e a rede dele e tente de novo.';

  @override
  String get boxProblemBridgeOld =>
      'O AlpacaBridge deste SBC ainda não consegue instalar o Ara, e não há um mais novo para baixar. Tente de novo mais tarde.';

  @override
  String get boxProblemBridgeUpdate =>
      'Não foi possível atualizar o AlpacaBridge. Reinicie o SBC e tente de novo.';

  @override
  String get boxProblemBridgeRefused =>
      'O AlpacaBridge não pode ser atualizado agora. O SBC está usando o seu equipamento ou fazendo outra atualização. Espere terminar, pare o rastreamento da montagem e tente de novo.';

  @override
  String get boxProblemCannot =>
      'Este SBC não consegue instalar o Ara pelo app. Prepare-o com uma imagem do OpenAstro.';

  @override
  String get boxProblemSilent =>
      'O Ara está instalado, mas ainda não responde. Reinicie o SBC e tente de novo.';

  @override
  String boxProblemUnknown(String words) {
    return 'O SBC diz: $words';
  }

  @override
  String get remoteTitle => 'Acesso remoto';

  @override
  String get remoteNoRig =>
      'Conecte-se ao setup para configurar o acesso remoto.';

  @override
  String get remoteAsking => 'Perguntando ao SBC…';

  @override
  String get remoteTooOld => 'O AlpacaBridge é antigo demais';

  @override
  String get remoteTooOldHint =>
      'O acesso remoto precisa de um AlpacaBridge mais novo no SBC. Atualize-o e volte aqui.';

  @override
  String get remoteUnavailable => 'Não é possível neste SBC';

  @override
  String get remoteUnavailableHint =>
      'O AlpacaBridge não foi instalado como pacote aqui, por isso não pode configurar o Tailscale.';

  @override
  String get remoteProblemStart =>
      'O Tailscale não iniciou. Reinicie o SBC e tente de novo.';

  @override
  String get remoteProblemServer =>
      'O SBC não consegue acessar o Tailscale. Verifique a conexão dele com a internet e tente de novo.';

  @override
  String get remoteProblemClock =>
      'O relógio do SBC está errado. Conecte o SBC à internet, espere um minuto e tente de novo.';

  @override
  String get remoteProblemOther =>
      'O SBC está ocupado com outra mudança ou uma atualização. Espere alguns minutos e tente de novo.';

  @override
  String get remoteProblemInterrupted =>
      'A mudança foi interrompida, talvez por falta de energia. Tente de novo.';

  @override
  String get remoteProblemApt =>
      'O SBC não conseguiu instalar o Tailscale. Tente de novo.';

  @override
  String get remoteNotAnswering => 'O Tailscale não responde';

  @override
  String get remoteNotAnsweringHint =>
      'O SBC não sabe se está conectado nem a qual conta. Ligue, desligue ou desvincule: cada opção inicia o Tailscale de novo antes.';

  @override
  String get remoteSignInHidden =>
      'Uma entrada foi iniciada no próprio SBC, por isso a página dela não aparece aqui. Ligue para receber uma nova página de entrada.';

  @override
  String get remoteConnectingHint =>
      'O setup está vinculado. Ele se conecta sozinho assim que o SBC tiver internet.';

  @override
  String get remoteNotSupported => 'Este SBC não pode usar o Tailscale.';

  @override
  String get remoteOff => 'O acesso remoto está desligado';

  @override
  String get remoteOffHint =>
      'Ligue para acessar o setup de outra rede pelo Tailscale, uma rede privada entre os seus próprios dispositivos. Você precisa de uma conta do Tailscale.';

  @override
  String get remoteInstalling => 'Instalando o Tailscale…';

  @override
  String get remoteInstallingHint =>
      'Isso pode levar alguns minutos. Deixe o SBC ligado.';

  @override
  String get remoteConnecting => 'Conectando ao Tailscale…';

  @override
  String get remoteSignIn => 'Entre no Tailscale';

  @override
  String get remoteSignInHint =>
      'Abra a página de entrada e escolha a conta à qual este setup vai pertencer. Depois disso, esta página continua sozinha.';

  @override
  String get remoteOpenSignIn => 'Abrir a página de entrada';

  @override
  String get remoteScan => 'Ou leia isto com outro dispositivo:';

  @override
  String get remoteQrLabel => 'Código QR da página de entrada';

  @override
  String get remoteNoBrowser =>
      'O navegador não abriu. Leia o código com outro dispositivo.';

  @override
  String get remoteApproval => 'Esperando aprovação';

  @override
  String get remoteApprovalHint =>
      'O dono desta rede do Tailscale precisa aprovar o setup na página de administração do Tailscale.';

  @override
  String get remoteOn => 'O acesso remoto está ligado';

  @override
  String get remoteOnHint =>
      'Em outra rede, abra o Ara e digite o nome do setup no Tailscale.';

  @override
  String get remoteExpired => 'A entrada expirou';

  @override
  String get remoteExpiredHint =>
      'Ligue de novo para receber uma nova página de entrada.';

  @override
  String get remoteUnknown => 'Este app é antigo demais';

  @override
  String get remoteUnknownHint =>
      'O AlpacaBridge informa algo que esta versão do app não conhece. Atualize o app.';

  @override
  String get remoteTurnOn => 'Ligar';

  @override
  String get remoteTurnOff => 'Desligar';

  @override
  String get remoteTurnOffAsk => 'Desligar o acesso remoto?';

  @override
  String get remoteCutsOff =>
      'Este app está conectado pelo Tailscale e vai perder o setup. Só dá para ligar o acesso remoto de novo na rede do próprio setup.';

  @override
  String get remoteCutOff =>
      'O SBC não responde mais pelo Tailscale. Conecte-se pela rede do próprio setup.';

  @override
  String get remoteUnlink => 'Desvincular';

  @override
  String get remoteUnlinkAsk => 'Desvincular este setup do Tailscale?';

  @override
  String get remoteUnlinkHint =>
      'O setup sai desta conta do Tailscale. Para usar o acesso remoto de novo, alguém precisa entrar outra vez.';

  @override
  String get remoteAccount => 'Vinculado a esta conta do Tailscale';

  @override
  String get remoteAccountUnknown => 'Não se sabe. Ligue para ver.';

  @override
  String get remoteName => 'Nome no Tailscale';

  @override
  String get remoteAddress => 'Endereço no Tailscale';

  @override
  String get remoteExpiry => 'Entrada válida até';

  @override
  String get remoteExpiryNever => 'Não expira';

  @override
  String get remoteExpiryHint =>
      'Depois desta data, não dá para acessar o setup até que alguém entre de novo na rede dele. Você pode desativar isso para o setup na página de administração do Tailscale (“Disable key expiry”).';

  @override
  String remoteCopy(String text) {
    return 'Copiar $text';
  }

  @override
  String get remoteCopied => 'Copiado';

  @override
  String get remoteForget => 'Esquecer este nome neste dispositivo';

  @override
  String get remoteOtherDevice =>
      'O celular ou computador que você usa fora de casa também precisa do app Tailscale, com uma conta que tenha acesso a este setup.';

  @override
  String get remoteWho =>
      'Quem está no Wi-Fi do setup ou na conta do Tailscale dele pode controlar o setup, então mantenha os dois privados.';

  @override
  String get softwareTitle => 'Software e atualizações';

  @override
  String get softwareNotInstalled => 'não instalado';

  @override
  String softwareNew(String version) {
    return 'Novo: $version';
  }

  @override
  String softwareAhead(String part) {
    return '$part é mais novo que a versão publicada. Ele fica como está.';
  }

  @override
  String softwareNotOnServer(String part) {
    return 'O servidor de download não tem $part para este SBC.';
  }

  @override
  String get softwareUpToDate => 'Tudo está atualizado';

  @override
  String get softwareReady => 'Há uma atualização';

  @override
  String get softwareMissing => 'Falta uma parte do Ara';

  @override
  String get softwareReadyHint =>
      'Seus ajustes são salvos antes. O setup não pode ser usado até a atualização terminar. Se ela não funcionar, as versões antigas voltam sozinhas, quando possível.';

  @override
  String get softwareUpdateNow => 'Atualizar agora';

  @override
  String get softwareCheckAgain => 'Verificar de novo';

  @override
  String get softwareChecking => 'Procurando atualizações…';

  @override
  String get softwareNoInternet =>
      'O SBC está sem internet para atualizações. O Ara funciona sem ela.';

  @override
  String get softwareClockWrong =>
      'O relógio do SBC está errado, e por isso ele não consegue procurar atualizações. Conecte-o à internet, espere um minuto e verifique de novo.';

  @override
  String get softwareChecksOff =>
      'Este SBC não procura atualizações. Isso está desligado no AlpacaBridge.';

  @override
  String get softwareNoAnswer =>
      'O app não consegue procurar atualizações, porque o AlpacaBridge não responde neste SBC.';

  @override
  String get softwareNoRig =>
      'Conecte-se ao setup para ver o que está instalado nele.';

  @override
  String get softwareTooOld =>
      'O AlpacaBridge deste SBC é antigo demais para atualizar o Ara, e não há um mais novo para baixar.';

  @override
  String get softwareBridgeDone => 'O AlpacaBridge está atualizado';

  @override
  String get softwareBridgeOnly =>
      'Ele ainda não consegue atualizar o Ara pelo app. Verifique de novo mais tarde.';

  @override
  String get softwareCannot =>
      'Este SBC não pode ser atualizado pelo app, porque o AlpacaBridge não foi instalado como pacote.';

  @override
  String get softwareAsking => 'Verificando se o setup está livre…';

  @override
  String get softwareUpdating => 'O SBC está sendo atualizado';

  @override
  String get softwareUpdatingShort => 'Atualizando';

  @override
  String get softwarePartTwo => 'Etapa 2 de 2: atualizando o resto';

  @override
  String get softwareStepSave => 'Salvar seus ajustes';

  @override
  String get softwarePuttingBack =>
      'A atualização não funcionou. As versões antigas estão voltando.';

  @override
  String get softwareLost =>
      'O SBC não responde há muito tempo. Verifique a energia e a rede dele.';

  @override
  String get softwareDone => 'A atualização terminou';

  @override
  String get softwareRefused => 'A atualização não começou';

  @override
  String get softwareFailed => 'A atualização não funcionou';

  @override
  String get softwareBack => 'As versões antigas e seus ajustes voltaram.';

  @override
  String get softwareNotBack =>
      'Nem todas as versões antigas voltaram, e o setup pode não funcionar. Atualize de novo para consertá-lo.';

  @override
  String get softwareStartFailed => 'Uma versão nova não iniciou.';

  @override
  String get softwarePartSilent => 'Uma parte não responde';

  @override
  String softwarePartSilentHint(String part) {
    return '$part não responde. Reinicie o SBC e tente de novo.';
  }

  @override
  String get softwareInterrupted =>
      'A atualização foi interrompida, talvez por falta de energia.';

  @override
  String newerVersionOut(String version) {
    return 'Saiu uma versão mais nova do app: $version';
  }

  @override
  String get newerVersionPage => 'Página de download';

  @override
  String get newerVersionSwitch => 'Avisar sobre versões mais novas do app';

  @override
  String get boxProblemRigUnclear =>
      'O Ara Server não diz com clareza se o setup está livre. Desligar e ligar o SBC pode ajudar.';

  @override
  String get boxProblemNotStarted =>
      'O SBC não recebeu o início. Tente de novo.';

  @override
  String versionAppOlder(String app, String server) {
    return 'Este app ($app) é mais antigo que o Ara no SBC ($server). Atualize o app.';
  }

  @override
  String versionServerOlder(String server, String app) {
    return 'O Ara no SBC ($server) é mais antigo que este app ($app). Atualize o SBC em Ajustes, em Software e atualizações.';
  }

  @override
  String versionTestBuild(String server, String app) {
    return 'O Ara no SBC ($server) e este app ($app) têm versões diferentes, e um deles é uma versão de teste.';
  }

  @override
  String get helpGroup => 'Ajuda';

  @override
  String helpForDevice(String device) {
    return 'Para o seu $device';
  }

  @override
  String get helpRelatedSettings => 'Configurações relacionadas:';

  @override
  String cameraTurnAsk(String degrees, String target) {
    return 'Gire a câmera $degrees° para $target';
  }

  @override
  String cameraTurnAskNoName(String degrees) {
    return 'Gire a câmera $degrees°';
  }

  @override
  String cameraTurnDetail(String plan, String now) {
    return 'O plano tem $plan°, a câmera está em $now°. Gire a câmera e toque em Retomar.';
  }

  @override
  String get cameraTurnDetailRotator =>
      'O rotador não está conectado. Conecte-o ou gire a câmera à mão e toque em Retomar.';

  @override
  String get cameraTurnKeep => 'Usar este ângulo';

  @override
  String get cameraTurnKeepHint =>
      'Usar este ângulo captura este alvo com a câmera como está agora e não pergunta de novo por ele.';

  @override
  String get cameraTurnWaits => 'Esperando a câmera ser girada';

  @override
  String get cameraTurnFromPlan => 'Ângulo do plano';

  @override
  String get cameraTurnIntro =>
      'O telescópio está no alvo. Solte a câmera e toque em Iniciar contínuo: cada quadro mostra quanto girar. A montagem não se move.';

  @override
  String planTurnTo(String angle) {
    return 'girar câmera até $angle°';
  }

  @override
  String planFramingByHand(String framing) {
    return '$framing · girar à mão';
  }

  @override
  String runStartTurns(String targets) {
    return 'Nenhum rotador está conectado. O Ara pausa nestes alvos se a câmera estiver em outro ângulo: $targets.';
  }

  @override
  String get refusalCameraTurnNotAsked =>
      'O plano não está mais esperando a câmera ser girada.';

  @override
  String get targetPreviewHoldToAim => 'segure e arraste para apontar';

  @override
  String get stopFailedMount =>
      'A parada falhou. A montagem ainda pode se mover.';

  @override
  String get stopFailedPlan =>
      'A parada falhou. A sessão pode continuar e mover a montagem.';

  @override
  String get stopFailedCalibration =>
      'A parada falhou. Os quadros de calibração podem continuar.';

  @override
  String get stopFailedPolarAlign =>
      'A parada falhou. O alinhamento polar ainda pode mover a montagem.';

  @override
  String get stopFailedPolarAligner =>
      'A parada falhou. O Alinhador polar ainda pode se mover.';

  @override
  String get stopFailedGuiding =>
      'A parada falhou. A guiagem ainda pode mover a montagem.';

  @override
  String get stopFailedGuidingStep =>
      'A parada falhou. A etapa de Guiagem ainda pode mover a montagem.';

  @override
  String get stopFailedRotator =>
      'A parada falhou. O rotador ainda pode girar.';

  @override
  String get stopFailedFocuser =>
      'A parada falhou. O focalizador ainda pode se mover.';

  @override
  String get stopFailedAutofocus =>
      'A parada falhou. O foco automático ainda pode mover o focalizador.';

  @override
  String get stopFailedFlatCover =>
      'A parada falhou. A tampa ainda pode se mover.';

  @override
  String get stopFailedGuidingAssistant =>
      'A parada falhou. O Assistente de Guiagem ainda pode mover a montagem.';

  @override
  String get mountMovingPill => 'A montagem está se movendo';

  @override
  String get mountMovingStop => 'Parar montagem';

  @override
  String get stopNotSent =>
      'Ela não foi enviada: o Ara não está conectado a um setup.';
}
