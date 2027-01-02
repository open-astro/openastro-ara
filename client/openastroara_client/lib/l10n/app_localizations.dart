import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('pt'),
    Locale('pt', 'BR'),
  ];

  /// Simple Mode message pills: the pill under the visible messages that unfolds the hidden ones; count is how many are hidden
  ///
  /// In en, this message translates to:
  /// **'+{count} more'**
  String pillsMore(int count);

  /// Simple Mode message pills: the pill that folds the extra messages away again
  ///
  /// In en, this message translates to:
  /// **'Show fewer'**
  String get pillsShowFewer;

  /// Simple Mode message pills: short count of hidden messages at the end of the newest pill when there is no room below it
  ///
  /// In en, this message translates to:
  /// **'+{count}'**
  String pillsMoreShort(int count);

  /// Simple Mode message pills: screen reader label for the short +N count button
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 more message} other{{count} more messages}}'**
  String pillsMoreSemantics(int count);

  /// Simple Mode message pills: tooltip of the close button on an error message
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get pillsDismiss;

  /// Simple Mode safety alarm: screen reader label for the full-screen warning
  ///
  /// In en, this message translates to:
  /// **'Safety alert'**
  String get safetyAlertSemantics;

  /// Simple Mode safety alarm: big heading of the full-screen warning (all caps)
  ///
  /// In en, this message translates to:
  /// **'SAFETY ALERT'**
  String get safetyAlertTitle;

  /// Simple Mode safety alarm: shown when the alarm gives no reason of its own
  ///
  /// In en, this message translates to:
  /// **'Conditions are UNSAFE.'**
  String get safetyUnsafe;

  /// Simple Mode safety alarm: status line while the alarm tone is sounding
  ///
  /// In en, this message translates to:
  /// **'Alarm ringing'**
  String get safetyRinging;

  /// Simple Mode safety alarm: status line during the silent delay before the tone starts
  ///
  /// In en, this message translates to:
  /// **'Silence it before it sounds'**
  String get safetySilenceBefore;

  /// Simple Mode safety alarm: the button that stops the sound and closes the warning
  ///
  /// In en, this message translates to:
  /// **'Silence alarm'**
  String get safetySilence;

  /// Camera window title, before the camera's name
  ///
  /// In en, this message translates to:
  /// **'Camera (Main)'**
  String get deviceCamera;

  /// Mount window title, before the mount's name
  ///
  /// In en, this message translates to:
  /// **'Mount'**
  String get deviceMount;

  /// Focuser window title, before the focuser's name
  ///
  /// In en, this message translates to:
  /// **'Focuser'**
  String get deviceFocuser;

  /// Guider window title, before the guide camera's name
  ///
  /// In en, this message translates to:
  /// **'Guider'**
  String get deviceGuider;

  /// Device window caption while the device connects
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get deviceConnecting;

  /// In a device's window, status line and list row: the app went to another rig and reads this device for the first time, or the guider connects or disconnects.
  ///
  /// In en, this message translates to:
  /// **'Reading…'**
  String get deviceReading;

  /// Device window caption when the device is not connected
  ///
  /// In en, this message translates to:
  /// **'Not connected'**
  String get deviceNotConnected;

  /// Camera window row: what the sensor reads now
  ///
  /// In en, this message translates to:
  /// **'Sensor temperature'**
  String get deviceCurrentTemperature;

  /// Camera window row: the cooler's On / Off
  ///
  /// In en, this message translates to:
  /// **'Cooler'**
  String get deviceCooler;

  /// Camera window: shown in the Cooler row when the camera has no cooler
  ///
  /// In en, this message translates to:
  /// **'No cooler'**
  String get deviceNoCooler;

  /// Camera window row: the cooler's target temperature
  ///
  /// In en, this message translates to:
  /// **'Target temperature'**
  String get deviceTarget;

  /// Error message when the cooler target could not be saved to the profile
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the target'**
  String get deviceCouldntSaveTarget;

  /// Camera window: the row that switches the camera's own anti-dew heater; also the name in its error pill and for a screen reader
  ///
  /// In en, this message translates to:
  /// **'Dew heater'**
  String get deviceDewHeater;

  /// Error message when the camera refused a cooler change
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t change the cooler'**
  String get deviceCouldntChangeCooler;

  /// Versions table in a device's Settings page: the vendor SDK version
  ///
  /// In en, this message translates to:
  /// **'SDK'**
  String get deviceSdk;

  /// Versions table in a device's Settings page: the driver version
  ///
  /// In en, this message translates to:
  /// **'Driver'**
  String get deviceDriver;

  /// Versions table in a device's Settings page: the firmware version
  ///
  /// In en, this message translates to:
  /// **'Firmware'**
  String get deviceFirmware;

  /// Versions table in a device's Settings page: the device's serial number
  ///
  /// In en, this message translates to:
  /// **'Serial number'**
  String get deviceSerialNumber;

  /// Screen-reader label of the minus button of a device window's stepper
  ///
  /// In en, this message translates to:
  /// **'Less'**
  String get deviceLess;

  /// Screen-reader label of the plus button of a device window's stepper
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get deviceMore;

  /// Device window segment: turns a feature on
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get deviceOn;

  /// Device window segment or value: a feature is off
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get deviceOff;

  /// Title of the versions table in Settings (Rig, and a device's page)
  ///
  /// In en, this message translates to:
  /// **'Versions'**
  String get deviceVersions;

  /// Mount window row: tracking On / Off
  ///
  /// In en, this message translates to:
  /// **'Tracking'**
  String get deviceTracking;

  /// Mount window row: Parked / Unparked
  ///
  /// In en, this message translates to:
  /// **'Park'**
  String get devicePark;

  /// Mount window: shown in the Park row while the mount parks
  ///
  /// In en, this message translates to:
  /// **'Parking…'**
  String get deviceParking;

  /// Mount window: shown in the Park row while the mount unparks
  ///
  /// In en, this message translates to:
  /// **'Unparking…'**
  String get deviceUnparking;

  /// Message pill when a park Simple Mode asked for stopped short (aborted, faulted, or the mount disconnected)
  ///
  /// In en, this message translates to:
  /// **'The mount didn\'t finish parking'**
  String get deviceParkUnfinished;

  /// Message pill when an unpark Simple Mode asked for stopped short
  ///
  /// In en, this message translates to:
  /// **'The mount didn\'t finish unparking'**
  String get deviceUnparkUnfinished;

  /// Mount window segment in the Park row: the mount is parked
  ///
  /// In en, this message translates to:
  /// **'Parked'**
  String get deviceParked;

  /// Mount window segment in the Park row: the mount is unparked
  ///
  /// In en, this message translates to:
  /// **'Unparked'**
  String get deviceUnparked;

  /// Mount window: asked when Parked is tapped while a plan runs
  ///
  /// In en, this message translates to:
  /// **'A plan is running. Park the mount anyway?'**
  String get devicePlanRunningParkAnyway;

  /// Mount window button: don't park while a plan runs
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get deviceCancel;

  /// Mount window button: park even though a plan runs
  ///
  /// In en, this message translates to:
  /// **'Park anyway'**
  String get deviceParkAnyway;

  /// Mount window row: the automatic meridian flip
  ///
  /// In en, this message translates to:
  /// **'Meridian flip'**
  String get deviceMeridianFlip;

  /// Simple Mode Mount window: the row that picks how long before the meridian Ara stops tracking for the flip (#1589)
  ///
  /// In en, this message translates to:
  /// **'Stop before meridian'**
  String get deviceStopBeforeMeridian;

  /// Simple Mode Mount window: the line under Stop before meridian (#1589)
  ///
  /// In en, this message translates to:
  /// **'Ara stops tracking this long before the meridian so it can flip before the mount stops on its own.'**
  String get deviceStopBeforeMeridianHint;

  /// Simple Mode Mount window: error when the Stop before meridian choice could not be saved (#1589)
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save Stop before meridian'**
  String get deviceCouldntSaveStopBeforeMeridian;

  /// Simple Mode Mount window: one Stop before meridian choice, in minutes (#1589)
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String deviceMinutesShort(int minutes);

  /// Simple Mode Mount window: the row that shows the profile's clearance limit (#1589)
  ///
  /// In en, this message translates to:
  /// **'Clearance limit'**
  String get deviceClearanceLimit;

  /// Simple Mode Mount window: the clearance limit is on; limit is in degrees, whole or with one decimal rounded down (#1589)
  ///
  /// In en, this message translates to:
  /// **'Stops at {limit}°'**
  String deviceClearanceLimitAt(String limit);

  /// Simple Mode Mount window: where the clearance limit is set (#1589)
  ///
  /// In en, this message translates to:
  /// **'Set in All settings › When to stop.'**
  String get deviceClearanceLimitHint;

  /// Mount window segment in the Meridian flip row: flip automatically
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get deviceAuto;

  /// Error message when the meridian flip setting could not be saved
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the meridian flip'**
  String get deviceCouldntSaveMeridianFlip;

  /// Error message when the mount refused to track, park or unpark
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t move the mount'**
  String get deviceCouldntMoveMount;

  /// Camera and guider window row: the camera's gain
  ///
  /// In en, this message translates to:
  /// **'Gain'**
  String get deviceGain;

  /// Pill title when a device tap was dropped because its last command hasn't finished
  ///
  /// In en, this message translates to:
  /// **'Still busy'**
  String get deviceBusy;

  /// Pill detail under deviceBusy
  ///
  /// In en, this message translates to:
  /// **'The last command hasn\'t finished. Try again in a moment.'**
  String get deviceBusyDetail;

  /// Error message when the focuser refused a move
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t move the focuser'**
  String get deviceCouldntMoveFocuser;

  /// Filter wheel window row: the filter in place
  ///
  /// In en, this message translates to:
  /// **'Filter'**
  String get deviceFilter;

  /// Filter wheel window: a slot the wheel gives no name, by its number
  ///
  /// In en, this message translates to:
  /// **'Slot {position}'**
  String deviceSlot(int position);

  /// Filter wheel window: a filter's segment, its slot number then its name (e.g. 1 · Ha)
  ///
  /// In en, this message translates to:
  /// **'{position} · {filter}'**
  String deviceSlotFilter(int position, String filter);

  /// Filter wheel window: the wheel reports no slots
  ///
  /// In en, this message translates to:
  /// **'This wheel reports no filters.'**
  String get deviceNoFilters;

  /// Standard, the filter wheel page: switch
  ///
  /// In en, this message translates to:
  /// **'Park on slot 0 on first connect'**
  String get wheelPanelHomeOnConnect;

  /// Standard, the filter wheel page: switch
  ///
  /// In en, this message translates to:
  /// **'Move the focuser by each filter\'s offset'**
  String get wheelPanelUseOffsets;

  /// Standard, the filter wheel page: header, the filters that the person swaps by hand
  ///
  /// In en, this message translates to:
  /// **'Filters (manual filter wheel)'**
  String get wheelPanelManualFilters;

  /// Standard, the filter wheel page: header
  ///
  /// In en, this message translates to:
  /// **'Slot labels (for sequences)'**
  String get wheelPanelSlotLabels;

  /// Standard, the filter wheel page: under the name of a slot
  ///
  /// In en, this message translates to:
  /// **'Empty = unused'**
  String get wheelPanelEmptyUnused;

  /// Standard, the filter wheel page: the wheel turns to another filter
  ///
  /// In en, this message translates to:
  /// **'Changing…'**
  String get wheelPanelChanging;

  /// Standard, the filter wheel page: the filter in the light path and its slot
  ///
  /// In en, this message translates to:
  /// **'{filter} (slot {position})'**
  String wheelPanelCurrentSlot(String filter, int position);

  /// Standard, the filter wheel page: row
  ///
  /// In en, this message translates to:
  /// **'Current filter'**
  String get wheelPanelCurrentFilter;

  /// Standard, the filter wheel page
  ///
  /// In en, this message translates to:
  /// **'This filter wheel reports no slots.'**
  String get wheelPanelNoSlots;

  /// Standard, the filter wheel page: beside a filter, in focuser steps
  ///
  /// In en, this message translates to:
  /// **'focus offset {steps}'**
  String wheelPanelFocusOffset(int steps);

  /// Error message when the filter wheel refused a change
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t change the filter'**
  String get deviceCouldntChangeFilter;

  /// Switches window: a device's section title, with how many ports it lists
  ///
  /// In en, this message translates to:
  /// **'{device} · {count, plural, =1{1 port} other{{count} ports}}'**
  String deviceSwitchPorts(String device, int count);

  /// Settings › Switches: the title over a switch device's readings (ports that can't be set: voltage, temperature, a cover state)
  ///
  /// In en, this message translates to:
  /// **'Sensors'**
  String get deviceSensors;

  /// Switches window: the connected switch devices have no port that can be set (only readings, which Simple Mode leaves out)
  ///
  /// In en, this message translates to:
  /// **'Nothing to switch'**
  String get deviceNothingToSwitch;

  /// Switches window: a dew channel's mode segment, the duty set by hand
  ///
  /// In en, this message translates to:
  /// **'Manual'**
  String get deviceModeManual;

  /// Switches window: a dew channel's mode segment, plain on/off
  ///
  /// In en, this message translates to:
  /// **'Switch'**
  String get deviceModeSwitch;

  /// Switches window: a dew output its controller regulates (mode Auto)
  ///
  /// In en, this message translates to:
  /// **'Set automatically'**
  String get deviceSetAutomatically;

  /// Switches status pill: a port named with its device, when two devices have a port of that name
  ///
  /// In en, this message translates to:
  /// **'{port} ({device})'**
  String deviceSwitchPortOnDevice(String port, String device);

  /// Error message when a switch device refused a port change
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t set {port}'**
  String deviceCouldntSetPort(String port);

  /// Simple Mode status pill: a switch port change on its way to the rig
  ///
  /// In en, this message translates to:
  /// **'Setting {port}…'**
  String deviceSettingPort(String port);

  /// Filter wheel window: asked when a filter is tapped while a plan runs
  ///
  /// In en, this message translates to:
  /// **'A plan is running. Change the filter anyway?'**
  String get devicePlanRunningChangeFilter;

  /// Filter wheel window button: change the filter even though a plan runs
  ///
  /// In en, this message translates to:
  /// **'Change anyway'**
  String get deviceChangeAnyway;

  /// Filter wheel window, manual wheel: asks the user to put the chosen filter in by hand
  ///
  /// In en, this message translates to:
  /// **'Swap in {filter}, then confirm.'**
  String deviceSwapIn(String filter);

  /// Filter wheel window, manual wheel button: the chosen filter is now in
  ///
  /// In en, this message translates to:
  /// **'{filter} is in'**
  String deviceFilterIsIn(String filter);

  /// Filter wheel window, manual wheel button: drop the swap asked for
  ///
  /// In en, this message translates to:
  /// **'Cancel swap'**
  String get deviceCancelSwap;

  /// Flat panel window: the cover row's label
  ///
  /// In en, this message translates to:
  /// **'Cover'**
  String get deviceCover;

  /// Flat panel window: the cover's open segment
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get deviceOpen;

  /// Flat panel window: the cover's closed segment
  ///
  /// In en, this message translates to:
  /// **'Closed'**
  String get deviceClosed;

  /// Flat panel window: the light row's label
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get deviceLight;

  /// Flat panel window: the brightness slider's label
  ///
  /// In en, this message translates to:
  /// **'Brightness'**
  String get deviceBrightness;

  /// Flat panel window: the light row while the panel's light warms up
  ///
  /// In en, this message translates to:
  /// **'Warming up…'**
  String get deviceWarmingUp;

  /// Status pill detail while the flat panel's cover moves
  ///
  /// In en, this message translates to:
  /// **'Cover moving…'**
  String get deviceCoverMoving;

  /// Standard, the flat panel page: header
  ///
  /// In en, this message translates to:
  /// **'Flat capture'**
  String get flatPanelCapture;

  /// Standard, the flat panel page: row
  ///
  /// In en, this message translates to:
  /// **'Auto-brightness target'**
  String get flatPanelBrightnessTarget;

  /// Standard, the flat panel page: value of flatPanelBrightnessTarget
  ///
  /// In en, this message translates to:
  /// **'{percent}% of the camera\'s range'**
  String flatPanelOfCameraRange(String percent);

  /// Standard, the flat panel page: row
  ///
  /// In en, this message translates to:
  /// **'Target tolerance (%)'**
  String get flatPanelTolerance;

  /// Standard, the flat panel page: row
  ///
  /// In en, this message translates to:
  /// **'Frames per filter'**
  String get flatPanelFramesPerFilter;

  /// Standard, the flat panel page: where the cover is
  ///
  /// In en, this message translates to:
  /// **'Cover open'**
  String get flatPanelCoverOpen;

  /// Standard, the flat panel page: where the cover is
  ///
  /// In en, this message translates to:
  /// **'Cover closed'**
  String get flatPanelCoverClosed;

  /// A Stop left the flat panel cover between open and closed.
  ///
  /// In en, this message translates to:
  /// **'Cover stopped part way'**
  String get flatPanelCoverStopped;

  /// Standard, the flat panel page: button that opens the cover
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get flatPanelOpen;

  /// Standard, the flat panel page: the light switch was pressed while the cover moves
  ///
  /// In en, this message translates to:
  /// **'Waiting for the cover, then turning the light on…'**
  String get flatPanelLightOnAfterCover;

  /// Standard, the flat panel page: the light switch was pressed while the cover moves
  ///
  /// In en, this message translates to:
  /// **'Waiting for the cover, then turning the light off…'**
  String get flatPanelLightOffAfterCover;

  /// Standard, the flat panel page
  ///
  /// In en, this message translates to:
  /// **'Light warming up…'**
  String get flatPanelLightWarming;

  /// Standard, the flat panel page
  ///
  /// In en, this message translates to:
  /// **'Turning the light on…'**
  String get flatPanelTurningOn;

  /// Standard, the flat panel page
  ///
  /// In en, this message translates to:
  /// **'Turning the light off…'**
  String get flatPanelTurningOff;

  /// Standard, the flat panel page; level is the panel's own number
  ///
  /// In en, this message translates to:
  /// **'Light on · brightness {level}'**
  String flatPanelLightOn(int level);

  /// Standard, the flat panel page
  ///
  /// In en, this message translates to:
  /// **'Light off'**
  String get flatPanelLightOff;

  /// Standard, the flat panel page: until then the brightness slider is off
  ///
  /// In en, this message translates to:
  /// **'Reading the panel\'s brightness range…'**
  String get flatPanelReadingRange;

  /// Status pill detail while the flat panel's light warms up
  ///
  /// In en, this message translates to:
  /// **'Light warming up…'**
  String get deviceLightWarmingUp;

  /// Flat panel window: asked before a cover, light or brightness change while a plan runs
  ///
  /// In en, this message translates to:
  /// **'A plan is running. Change the flat panel anyway?'**
  String get devicePlanRunningChangeFlatPanel;

  /// Error message when the flat panel refused a command
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t change the flat panel'**
  String get deviceCouldntChangeFlatPanel;

  /// Simple Mode Settings › Devices row and window title: the safety monitor
  ///
  /// In en, this message translates to:
  /// **'Safety monitor'**
  String get shellSafetyMonitor;

  /// Dome window: the shutter's row
  ///
  /// In en, this message translates to:
  /// **'Shutter'**
  String get deviceShutter;

  /// Dome window and status pill: the dome's shutter is opening or closing
  ///
  /// In en, this message translates to:
  /// **'Shutter moving…'**
  String get deviceShutterMoving;

  /// Dome window: the caption under the dome's azimuth
  ///
  /// In en, this message translates to:
  /// **'Azimuth'**
  String get deviceAzimuth;

  /// Dome window: the dome sits at its home position
  ///
  /// In en, this message translates to:
  /// **'At home'**
  String get deviceAtHome;

  /// Dome window: button that sends the dome to find its home position
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get deviceHome;

  /// Dome window: button that stops the dome
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get deviceStop;

  /// Dome window: screen reader label of the stop square in the dome's middle
  ///
  /// In en, this message translates to:
  /// **'Stop the dome'**
  String get deviceStopDome;

  /// Dome window: asked before a shutter change, Park or Home while a plan runs
  ///
  /// In en, this message translates to:
  /// **'A plan is running. Change the dome anyway?'**
  String get devicePlanRunningChangeDome;

  /// Error message when the dome refused a shutter change, Park or Home
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t move the dome'**
  String get deviceCouldntMoveDome;

  /// Error message when the dome refused Stop
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t stop the dome'**
  String get deviceCouldntStopDome;

  /// Dome window: the On / Off row that makes the dome keep its slit in front of the telescope
  ///
  /// In en, this message translates to:
  /// **'Follows the mount'**
  String get deviceFollowsMount;

  /// Dome window: the moving line while the dome turns to follow the mount
  ///
  /// In en, this message translates to:
  /// **'Following the mount…'**
  String get deviceFollowingMount;

  /// Message pill: a dial turn, Park, Home or Stop turned following the mount off
  ///
  /// In en, this message translates to:
  /// **'The dome no longer follows the mount'**
  String get deviceStoppedFollowingMount;

  /// Error message when the daemon refused the Follows the mount On / Off
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t change whether the dome follows the mount'**
  String get deviceCouldntFollowMount;

  /// Full UI Dome panel: the section header above the Follow the mount switch and its note
  ///
  /// In en, this message translates to:
  /// **'Following the mount'**
  String get domePanelFollowingHeader;

  /// Full UI Dome panel: shown while the dome settings load
  ///
  /// In en, this message translates to:
  /// **'Reading…'**
  String get domePanelReadingSettings;

  /// Full UI Dome panel: error lead when the daemon refused a geometry change (the reason follows after a colon)
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the dome'**
  String get domePanelCouldntSave;

  /// Full UI Dome panel: the note under Following the mount; names what turns the dome and what turns following off
  ///
  /// In en, this message translates to:
  /// **'With this on, Ara turns the dome so its slit stays in front of the telescope: after a mount slew, after a meridian flip, and while tracking whenever the slit falls behind by more than the tolerance. Turning the dome by hand, parking it, sending it home, stopping it or disconnecting it turns this off, and so do an emergency stop, an unsafe-weather reaction and a geometry that puts the telescope outside the dome. The dome must be able to turn to an azimuth.'**
  String get domePanelFollowNote;

  /// Full UI Dome panel: the switch that makes the dome keep its slit in front of the telescope
  ///
  /// In en, this message translates to:
  /// **'Follow the mount'**
  String get domePanelFollowMount;

  /// Full UI Dome panel: hint under Follow the mount when the connected dome cannot turn to an azimuth
  ///
  /// In en, this message translates to:
  /// **'Connect a dome that can turn to an azimuth first'**
  String get domePanelFollowNeedsAzimuth;

  /// Full UI Dome panel: the section header above the dome and mount measurements
  ///
  /// In en, this message translates to:
  /// **'Geometry'**
  String get domePanelGeometryHeader;

  /// Full UI Dome panel: the mount type picker in the dome geometry
  ///
  /// In en, this message translates to:
  /// **'Mount type'**
  String get domePanelMountType;

  /// Full UI Dome panel: mount type choice; a German equatorial mount adds its axis offsets to the slit math
  ///
  /// In en, this message translates to:
  /// **'German equatorial'**
  String get domePanelMountGermanEquatorial;

  /// Full UI Dome panel: mount type choice for a fork or alt-az mount on an equatorial wedge
  ///
  /// In en, this message translates to:
  /// **'Fork or alt-az (on a wedge)'**
  String get domePanelMountForkOnWedge;

  /// Full UI Dome panel: dome geometry field, in millimeters
  ///
  /// In en, this message translates to:
  /// **'Dome radius (mm)'**
  String get domePanelDomeRadius;

  /// Full UI Dome panel: dome geometry field, in millimeters; negative is south
  ///
  /// In en, this message translates to:
  /// **'Scope north of dome center (mm)'**
  String get domePanelScopeNorth;

  /// Full UI Dome panel: dome geometry field, in millimeters; negative is west
  ///
  /// In en, this message translates to:
  /// **'Scope east of dome center (mm)'**
  String get domePanelScopeEast;

  /// Full UI Dome panel: dome geometry field, in millimeters; negative is below
  ///
  /// In en, this message translates to:
  /// **'Scope above dome center (mm)'**
  String get domePanelScopeAbove;

  /// Full UI Dome panel: German equatorial mount geometry field, in millimeters
  ///
  /// In en, this message translates to:
  /// **'Mount axis length (mm)'**
  String get domePanelMountAxisLength;

  /// Full UI Dome panel: German equatorial mount geometry field, in millimeters
  ///
  /// In en, this message translates to:
  /// **'Mount lateral offset (mm)'**
  String get domePanelMountLateralOffset;

  /// Full UI Dome panel: German equatorial mount geometry field, in millimeters
  ///
  /// In en, this message translates to:
  /// **'Dec axis horizontal offset (mm)'**
  String get domePanelDecAxisOffset;

  /// Full UI Dome panel: how far the slit may fall behind before the dome turns again, in degrees
  ///
  /// In en, this message translates to:
  /// **'Azimuth tolerance (°)'**
  String get domePanelAzimuthTolerance;

  /// Full UI Dome panel: switch; the dome starts turning while the mount is still slewing
  ///
  /// In en, this message translates to:
  /// **'Turn during mount slews'**
  String get domePanelTurnDuringSlews;

  /// Full UI Dome panel: hint under Turn during mount slews
  ///
  /// In en, this message translates to:
  /// **'Off: the dome turns when the mount has finished slewing'**
  String get domePanelTurnDuringSlewsHint;

  /// Full UI Dome panel: the moving line while the dome turns on its own (not following the mount)
  ///
  /// In en, this message translates to:
  /// **'Slewing…'**
  String get domePanelSlewing;

  /// Standard, the guider page: under equipmentAutoConnect
  ///
  /// In en, this message translates to:
  /// **'On by default. Ara connects to the guider when it starts.'**
  String get guiderPanelAutoConnectHint;

  /// Standard, the dome page: under equipmentAutoConnect
  ///
  /// In en, this message translates to:
  /// **'On by default, for a dome that was connected before. Connecting sends no shutter command. If \"Follow the mount\" is on, Ara can then turn the dome.'**
  String get domePanelAutoConnectHint;

  /// Standard, the dome page: button
  ///
  /// In en, this message translates to:
  /// **'Open shutter'**
  String get domePanelOpenShutter;

  /// Standard, the dome page: button
  ///
  /// In en, this message translates to:
  /// **'Close shutter'**
  String get domePanelCloseShutter;

  /// Standard, the dome page: button, the dome parks where it stands now
  ///
  /// In en, this message translates to:
  /// **'Set park here'**
  String get domePanelSetParkHere;

  /// Standard, the dome page: button
  ///
  /// In en, this message translates to:
  /// **'Find home'**
  String get domePanelFindHome;

  /// Standard, the dome page: field
  ///
  /// In en, this message translates to:
  /// **'Azimuth (°)'**
  String get domePanelAzimuthField;

  /// Standard, the dome page: under domePanelAzimuthField
  ///
  /// In en, this message translates to:
  /// **'0 to <360'**
  String get domePanelAzimuthRange;

  /// Standard, the dome page: button, turn the dome to the azimuth in the field
  ///
  /// In en, this message translates to:
  /// **'Slew'**
  String get domePanelSlew;

  /// Standard, the dome page: Slew or Sync with no such number in the field
  ///
  /// In en, this message translates to:
  /// **'Enter an azimuth from 0 up to (not including) 360.'**
  String get domePanelEnterAzimuth;

  /// Dome window: the daemon couldn't read the dome
  ///
  /// In en, this message translates to:
  /// **'Dome read failed — check the device.'**
  String get deviceDomeReadFailed;

  /// Safety monitor window: the monitor reads safe
  ///
  /// In en, this message translates to:
  /// **'Safe'**
  String get deviceSafe;

  /// Safety monitor window: the monitor reads unsafe
  ///
  /// In en, this message translates to:
  /// **'Unsafe'**
  String get deviceUnsafe;

  /// Safety monitor window: when the reading last changed (local 24 h time) and how long ago
  ///
  /// In en, this message translates to:
  /// **'since {time} · {duration}'**
  String deviceSafetySince(String time, String duration);

  /// Full UI, Safety Monitor page: when the monitor last went from safe to unsafe or back
  ///
  /// In en, this message translates to:
  /// **'Last change: {time}'**
  String deviceSafetyLastChange(String time);

  /// Status pill detail while the safety monitor reads unsafe (local 24 h time)
  ///
  /// In en, this message translates to:
  /// **'Unsafe since {time}'**
  String deviceUnsafeSince(String time);

  /// Safety monitor window while unsafe: the safety policy resumes the plan this long after the monitor reads safe again
  ///
  /// In en, this message translates to:
  /// **'Resumes {minutes} min after Safe'**
  String deviceResumesAfterSafe(int minutes);

  /// Safety monitor window while unsafe, on a rig with a dome: Ara closed the dome and never opens it
  ///
  /// In en, this message translates to:
  /// **'When it is safe again, open the dome and press Resume'**
  String get deviceOpenDomeAfterSafe;

  /// Safety monitor window while unsafe: the safety policy does not resume the plan by itself
  ///
  /// In en, this message translates to:
  /// **'Stays paused until you resume'**
  String get deviceStaysPaused;

  /// Dome window and status pill: the shutter is opening
  ///
  /// In en, this message translates to:
  /// **'Opening…'**
  String get deviceOpening;

  /// Dome window and status pill: the shutter is closing
  ///
  /// In en, this message translates to:
  /// **'Closing…'**
  String get deviceClosing;

  /// Dome window: screen reader label of the dial's middle with no target yet
  ///
  /// In en, this message translates to:
  /// **'Turn'**
  String get deviceTurn;

  /// Dome window: screen reader label of the dial's middle, turning the dome to the target
  ///
  /// In en, this message translates to:
  /// **'Turn to {angle}'**
  String deviceTurnTo(String angle);

  /// Dome window: the daemon reads the dome's shutter as faulted (ASCOM ShutterState.Error)
  ///
  /// In en, this message translates to:
  /// **'Shutter fault: open or close again.'**
  String get deviceShutterFault;

  /// Dome window and status pill: the dome is finding its home position
  ///
  /// In en, this message translates to:
  /// **'Finding home…'**
  String get deviceFindingHome;

  /// Dome window and status pill: the dome is turning to the dial's target
  ///
  /// In en, this message translates to:
  /// **'Turning to {angle}…'**
  String deviceTurningTo(String angle);

  /// Safety monitor window: a weather reason as a sentence in the Why list (the same words are a status pill's detail without the full stop)
  ///
  /// In en, this message translates to:
  /// **'{reason}.'**
  String deviceReasonSentence(String reason);

  /// Safety monitor window: heading over the reasons the rig is unsafe
  ///
  /// In en, this message translates to:
  /// **'Why'**
  String get deviceWhy;

  /// Safety monitor window: heading over what the safety policy does while unsafe
  ///
  /// In en, this message translates to:
  /// **'What Ara does'**
  String get deviceWhatAraDoes;

  /// Safety monitor window: an ASCOM safety monitor reports only safe or unsafe, never a reason
  ///
  /// In en, this message translates to:
  /// **'{name} says unsafe. It doesn\'t say why: check the device.'**
  String deviceMonitorNoReason(String name);

  /// Safety monitor window and status pill: the wind (worse of speed and gust) past the safety limit; no full stop, it is a pill detail too
  ///
  /// In en, this message translates to:
  /// **'Wind {value} km/h, over the {limit} km/h limit'**
  String deviceWindOverLimit(String value, int limit);

  /// Safety monitor window: the humidity past the safety limit
  ///
  /// In en, this message translates to:
  /// **'Humidity {value} %, over the {limit} % limit'**
  String deviceHumidityOverLimit(String value, int limit);

  /// Safety monitor window: the air too close to the dew point
  ///
  /// In en, this message translates to:
  /// **'Dew point {value} °C below the air, under the {limit} °C margin'**
  String deviceDewUnderMargin(String value, String limit);

  /// Safety monitor window: under Unsafe when the weather, not the monitor, makes the rig unsafe
  ///
  /// In en, this message translates to:
  /// **'{name} reads Safe'**
  String deviceMonitorReadsSafe(String name);

  /// Safety monitor window: the On unsafe policy Pause + park + close dome
  ///
  /// In en, this message translates to:
  /// **'On unsafe, Ara pauses the plan, parks and closes the dome.'**
  String get deviceOnUnsafePause;

  /// Safety monitor window: the On unsafe policy Park only
  ///
  /// In en, this message translates to:
  /// **'On unsafe, Ara parks; the plan carries on.'**
  String get deviceOnUnsafePark;

  /// Safety monitor window: the On unsafe policy Abort sequence + park
  ///
  /// In en, this message translates to:
  /// **'On unsafe, Ara stops the plan and parks.'**
  String get deviceOnUnsafeAbort;

  /// Safety monitor window: the On unsafe policy Ignore
  ///
  /// In en, this message translates to:
  /// **'On unsafe, Ara does nothing; imaging carries on.'**
  String get deviceOnUnsafeIgnore;

  /// Error message when the flat panel took a command but never showed it
  ///
  /// In en, this message translates to:
  /// **'The flat panel didn\'t make that change'**
  String get deviceFlatPanelUnconfirmed;

  /// Detail under the flat panel's unconfirmed-change message
  ///
  /// In en, this message translates to:
  /// **'Check the cover isn\'t jammed and the panel isn\'t busy.'**
  String get deviceFlatPanelUnconfirmedDetail;

  /// Weather window: the station's last read failed, so no readings show
  ///
  /// In en, this message translates to:
  /// **'Sensor read failed — check the device.'**
  String get deviceSensorReadFailed;

  /// Standard, the safety monitor page: header
  ///
  /// In en, this message translates to:
  /// **'Behavior'**
  String get safetyPanelBehavior;

  /// Standard, the safety monitor page: row, what the rig does then
  ///
  /// In en, this message translates to:
  /// **'On unsafe'**
  String get safetyPanelOnUnsafe;

  /// Standard, the safety monitor page: row, on or off
  ///
  /// In en, this message translates to:
  /// **'Auto-resume when safe'**
  String get safetyPanelAutoResume;

  /// Standard, the safety monitor page: row, in minutes
  ///
  /// In en, this message translates to:
  /// **'Resume delay (min)'**
  String get safetyPanelResumeDelay;

  /// Standard, the safety monitor page: value of safetyPanelOnUnsafe
  ///
  /// In en, this message translates to:
  /// **'Pause + park + close dome'**
  String get safetyPanelPauseAndPark;

  /// Standard, the safety monitor page: value of safetyPanelOnUnsafe
  ///
  /// In en, this message translates to:
  /// **'Park only'**
  String get safetyPanelParkOnly;

  /// Standard, the safety monitor page: value of safetyPanelOnUnsafe
  ///
  /// In en, this message translates to:
  /// **'Abort sequence + park'**
  String get safetyPanelAbortAndPark;

  /// Standard, the safety monitor page: value of safetyPanelOnUnsafe
  ///
  /// In en, this message translates to:
  /// **'Ignore (not recommended)'**
  String get safetyPanelIgnore;

  /// Weather window tile: cloud cover in %
  ///
  /// In en, this message translates to:
  /// **'Cloud cover'**
  String get deviceCloudCover;

  /// Standard, the weather page: header over the values that stop a run
  ///
  /// In en, this message translates to:
  /// **'Thresholds'**
  String get weatherPanelThresholds;

  /// Standard, the weather page: row, on or off
  ///
  /// In en, this message translates to:
  /// **'Weather triggers safety'**
  String get weatherPanelTriggers;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Wind speed max (km/h)'**
  String get weatherPanelWindMax;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Humidity max (%)'**
  String get weatherPanelHumidityMax;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Dew-point margin (°C)'**
  String get weatherPanelDewMargin;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Pressure'**
  String get weatherPanelPressure;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Wind speed'**
  String get weatherPanelWindSpeed;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Wind gust'**
  String get weatherPanelWindGust;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Wind direction'**
  String get weatherPanelWindDirection;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Rain rate'**
  String get weatherPanelRainRate;

  /// Standard, the weather page: row; SQM is the name of the meter
  ///
  /// In en, this message translates to:
  /// **'Sky quality (SQM)'**
  String get weatherPanelSkyQuality;

  /// Standard, the weather page: row; temp is temperature
  ///
  /// In en, this message translates to:
  /// **'SQM sensor temp'**
  String get weatherPanelSqmTemperature;

  /// Standard, the weather page: row, the faintest star the eye sees
  ///
  /// In en, this message translates to:
  /// **'Limiting magnitude (NELM)'**
  String get weatherPanelNelm;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Sky luminance'**
  String get weatherPanelLuminance;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Night sky units (NSU)'**
  String get weatherPanelNsu;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Sun altitude'**
  String get weatherPanelSunAltitude;

  /// Standard, the weather page: row
  ///
  /// In en, this message translates to:
  /// **'Moon altitude'**
  String get weatherPanelMoonAltitude;

  /// Standard, the weather page: value of the row Moon; phase is deviceMoonPhase in lower case
  ///
  /// In en, this message translates to:
  /// **'{percent}% lit — {phase}'**
  String weatherPanelMoonLit(int percent, String phase);

  /// Standard, the weather page
  ///
  /// In en, this message translates to:
  /// **'This weather station reports no sensors — showing computed sky data only.'**
  String get weatherPanelNoSensors;

  /// Weather window tile: sky quality (SQM) in mag/arcsec²
  ///
  /// In en, this message translates to:
  /// **'Sky quality'**
  String get deviceSkyQuality;

  /// Weather window tile: dew point
  ///
  /// In en, this message translates to:
  /// **'Dew point'**
  String get deviceDewPoint;

  /// Weather window tile: relative humidity
  ///
  /// In en, this message translates to:
  /// **'Humidity'**
  String get deviceHumidity;

  /// Weather window tile: rain rate
  ///
  /// In en, this message translates to:
  /// **'Rain'**
  String get deviceRain;

  /// Weather window tile: wind speed
  ///
  /// In en, this message translates to:
  /// **'Wind'**
  String get deviceWind;

  /// Weather window wind tile caption: the gust speed, same unit as the tile's number
  ///
  /// In en, this message translates to:
  /// **'gusts {speed}'**
  String deviceGusts(String speed);

  /// Weather window wind tile caption: the wind's compass point (8 points)
  ///
  /// In en, this message translates to:
  /// **'{point, select, n{N} ne{NE} e{E} se{SE} s{S} sw{SW} w{W} other{NW}}'**
  String deviceCompass(String point);

  /// Weather window tile caption when the reading is past the rig's safety limit, e.g. 'limit 85 %'
  ///
  /// In en, this message translates to:
  /// **'limit {value}'**
  String deviceLimit(String value);

  /// Weather window dew point caption when the air is closer to the dew point than the safety margin, e.g. 'margin 2 °C'
  ///
  /// In en, this message translates to:
  /// **'margin {value}'**
  String deviceMargin(String value);

  /// Screen reader text after a weather reading past the rig's safety limit
  ///
  /// In en, this message translates to:
  /// **'past the safety limit'**
  String get devicePastLimit;

  /// Weather window: how old the readings are, e.g. 'Updated 8 s ago'
  ///
  /// In en, this message translates to:
  /// **'Updated {age} ago'**
  String deviceUpdatedAgo(String age);

  /// Weather window, amber: the readings are over a minute old, e.g. 'Last reading 4 min ago'
  ///
  /// In en, this message translates to:
  /// **'Last reading {age} ago'**
  String deviceLastReadingAgo(String age);

  /// Weather window tile: the moon's lit fraction, computed (not a station reading)
  ///
  /// In en, this message translates to:
  /// **'Moon'**
  String get deviceMoon;

  /// Weather window moon tile caption: the moon's phase
  ///
  /// In en, this message translates to:
  /// **'{phase, select, newMoon{New moon} waxingCrescent{Waxing crescent} firstQuarter{First quarter} waxingGibbous{Waxing gibbous} fullMoon{Full moon} waningGibbous{Waning gibbous} lastQuarter{Last quarter} other{Waning crescent}}'**
  String deviceMoonPhase(String phase);

  /// Weather window, amber, under the tiles: the rig's safety limits could not be read, so no reading is marked past them
  ///
  /// In en, this message translates to:
  /// **'Safety limits not loaded: nothing is marked.'**
  String get deviceSafetyLimitsNotLoaded;

  /// Error message when a focuser or guider setting could not be saved
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save that'**
  String get deviceCouldntSaveThat;

  /// Focuser window row (on or off): whether a running plan refocuses by itself
  ///
  /// In en, this message translates to:
  /// **'Autofocus during plans'**
  String get deviceAutofocusDuringPlans;

  /// Focuser window: under Autofocus during plans when it is on
  ///
  /// In en, this message translates to:
  /// **'Ara refocuses on its own while a plan runs.'**
  String get deviceAutofocusOnHint;

  /// Focuser window: under Autofocus during plans when it is off
  ///
  /// In en, this message translates to:
  /// **'Plans never refocus by themselves. The Autofocus button still works.'**
  String get deviceAutofocusOffHint;

  /// Focuser window row: how readily a plan refocuses (Relaxed, Normal or Tight)
  ///
  /// In en, this message translates to:
  /// **'Keep focus sharp'**
  String get deviceKeepFocusSharp;

  /// Focuser window, Keep focus sharp: refocus rarely
  ///
  /// In en, this message translates to:
  /// **'Relaxed'**
  String get deviceKeepSharpRelaxed;

  /// Focuser window, Keep focus sharp: today's defaults
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get deviceKeepSharpNormal;

  /// Focuser window, Keep focus sharp: refocus often
  ///
  /// In en, this message translates to:
  /// **'Tight'**
  String get deviceKeepSharpTight;

  /// Focuser window, Keep focus sharp: the refocus triggers were changed in Advanced Mode and match no preset (shown picked, cannot be tapped)
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get deviceKeepSharpCustom;

  /// Focuser window: what the picked Keep focus sharp preset does
  ///
  /// In en, this message translates to:
  /// **'Refocus when the temperature changes by {temp}, when stars grow {hfr} %, or every {hours} h.'**
  String deviceKeepSharpHint(String temp, String hfr, String hours);

  /// Focuser window: under Keep focus sharp when the triggers match no preset
  ///
  /// In en, this message translates to:
  /// **'Set in All settings › Autofocus. Pick a preset to replace those values.'**
  String get deviceKeepSharpCustomHint;

  /// Settings header switch, on by default: on shows every setting; off shows only the Autofocus panel's Simple tier and hides the derived step size in Equipment › Focuser
  ///
  /// In en, this message translates to:
  /// **'Advanced'**
  String get settingsAdvancedToggle;

  /// Autofocus settings, under the step size: the step size the next sweep uses and where it comes from
  ///
  /// In en, this message translates to:
  /// **'Derived: {steps} steps, {source}'**
  String autofocusStepSizeDerived(int steps, String source);

  /// Where the derived autofocus step size comes from: automatic sizing is off
  ///
  /// In en, this message translates to:
  /// **'set by you'**
  String get autofocusStepSourceManual;

  /// Where the derived autofocus step size comes from: the last sweep's curve
  ///
  /// In en, this message translates to:
  /// **'from the V width of the last sweep'**
  String get autofocusStepSourceMeasured;

  /// Where the derived autofocus step size comes from: the focuser step size and the optics
  ///
  /// In en, this message translates to:
  /// **'from half the critical focus zone'**
  String get autofocusStepSourceCfz;

  /// Where the derived autofocus step size comes from: no sweep yet and no focuser step size
  ///
  /// In en, this message translates to:
  /// **'the stored first-sweep step'**
  String get autofocusStepSourceDefault;

  /// Autofocus settings, under a trigger: the Keep focus sharp preset these three triggers currently match
  ///
  /// In en, this message translates to:
  /// **'Keep focus sharp: {preset}'**
  String autofocusTriggerSetBy(String preset);

  /// Focuser window row: the reference filter for focus offsets, one chip per filter in the wheel
  ///
  /// In en, this message translates to:
  /// **'AF filter'**
  String get deviceAfFilter;

  /// Focuser window: under the AF filter chips
  ///
  /// In en, this message translates to:
  /// **'Ara measures focus offsets against this filter. Autofocus does not switch to it.'**
  String get deviceAfFilterHint;

  /// Focuser window row: the focuser's position in steps
  ///
  /// In en, this message translates to:
  /// **'Position'**
  String get devicePosition;

  /// Focuser window row: the focuser's temperature
  ///
  /// In en, this message translates to:
  /// **'Temperature'**
  String get deviceTemperature;

  /// Focuser window caption while the focuser moves
  ///
  /// In en, this message translates to:
  /// **'Moving…'**
  String get deviceMoving;

  /// Simple Mode camera pill: the main camera is exposing a frame nothing in this app started (#1755)
  ///
  /// In en, this message translates to:
  /// **'Exposing'**
  String get deviceExposing;

  /// Simple Mode camera pill: the main camera is downloading a frame nothing in this app started (#1755)
  ///
  /// In en, this message translates to:
  /// **'Downloading'**
  String get deviceDownloading;

  /// Full-width button under the focuser knobs: runs autofocus
  ///
  /// In en, this message translates to:
  /// **'Autofocus'**
  String get deviceAutofocus;

  /// The focuser's Autofocus button while autofocus runs: stops it
  ///
  /// In en, this message translates to:
  /// **'Cancel autofocus'**
  String get deviceCancelAutofocus;

  /// Focuser window, above the knobs: rolling a knob up moves the focuser in
  ///
  /// In en, this message translates to:
  /// **'In'**
  String get deviceIn;

  /// Focuser window, under the knobs: rolling a knob down moves the focuser out
  ///
  /// In en, this message translates to:
  /// **'Out'**
  String get deviceOut;

  /// The focuser window's big knob, which moves in large clicks
  ///
  /// In en, this message translates to:
  /// **'Coarse'**
  String get deviceCoarse;

  /// The focuser window's small knob, which moves in small clicks
  ///
  /// In en, this message translates to:
  /// **'Fine'**
  String get deviceFine;

  /// Screen-reader label of the focuser's coarse knob
  ///
  /// In en, this message translates to:
  /// **'Coarse focus'**
  String get deviceCoarseFocus;

  /// Screen-reader label of the focuser's fine knob
  ///
  /// In en, this message translates to:
  /// **'Fine focus'**
  String get deviceFineFocus;

  /// Rotator window button with no target set on the dial (disabled)
  ///
  /// In en, this message translates to:
  /// **'Rotate'**
  String get deviceRotate;

  /// Rotator window button: move the rotator to the angle set on the dial, e.g. 'Rotate to 75°'
  ///
  /// In en, this message translates to:
  /// **'Rotate to {angle}'**
  String deviceRotateTo(String angle);

  /// Rotator window button with no target set on the dial (disabled)
  ///
  /// In en, this message translates to:
  /// **'Sync'**
  String get deviceSync;

  /// Rotator window button: tell the rotator it is at the angle set on the dial, without moving it, e.g. 'Sync to 75°'
  ///
  /// In en, this message translates to:
  /// **'Sync to {angle}'**
  String deviceSyncTo(String angle);

  /// Error pill when the rotator refused or failed a sync
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t sync the rotator'**
  String get deviceCouldntSyncRotator;

  /// Rotator window: asked before a sync while a plan runs
  ///
  /// In en, this message translates to:
  /// **'A plan is running. Sync anyway?'**
  String get devicePlanRunningSync;

  /// Rotator window: confirms a sync while a plan runs
  ///
  /// In en, this message translates to:
  /// **'Sync anyway'**
  String get deviceSyncAnyway;

  /// Rotator window: the camera's angle on the sky (position angle), and the dial's screen-reader label
  ///
  /// In en, this message translates to:
  /// **'Sky angle'**
  String get deviceSkyAngle;

  /// Standard, the rotator page: under the header Framing
  ///
  /// In en, this message translates to:
  /// **'Rotator angle is set by the center-and-rotate step whenever a target carries a position angle; there is no separate toggle.'**
  String get rotatorPanelFramingNote;

  /// Standard, the rotator page: field
  ///
  /// In en, this message translates to:
  /// **'Angle (°)'**
  String get rotatorPanelAngleField;

  /// Standard, the rotator page: checkbox
  ///
  /// In en, this message translates to:
  /// **'Move to sky angle (off = mechanical)'**
  String get rotatorPanelSkyAngleBox;

  /// Standard, the rotator page: Move or Sync with no such number in the field
  ///
  /// In en, this message translates to:
  /// **'Enter an angle in 0–360.'**
  String get rotatorPanelEnterAngle;

  /// Rotator window: the rotator's own angle, shown when it differs from the sky angle
  ///
  /// In en, this message translates to:
  /// **'Mechanical angle'**
  String get deviceMechanicalAngle;

  /// Error pill when the rotator refused or failed a move
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t move the rotator'**
  String get deviceCouldntMoveRotator;

  /// Screen-reader label of the red stop square in the middle of the rotator dial
  ///
  /// In en, this message translates to:
  /// **'Stop the rotator'**
  String get deviceStopRotator;

  /// What a screen reader hears for the Stop of the focuser.
  ///
  /// In en, this message translates to:
  /// **'Stop the focuser'**
  String get deviceStopFocuser;

  /// What a screen reader hears for the Stop of the flat panel cover.
  ///
  /// In en, this message translates to:
  /// **'Stop the cover'**
  String get deviceStopCover;

  /// Beside the word Cover: a Stop left the flat panel cover between open and closed.
  ///
  /// In en, this message translates to:
  /// **'Stopped part way'**
  String get deviceCoverStopped;

  /// Rotator window: asked before a move while a plan runs
  ///
  /// In en, this message translates to:
  /// **'A plan is running. Rotate anyway?'**
  String get devicePlanRunningRotate;

  /// Rotator window: confirms a move while a plan runs
  ///
  /// In en, this message translates to:
  /// **'Rotate anyway'**
  String get deviceRotateAnyway;

  /// Screen-reader hint on the focuser's knobs: increase (the bigger number) moves the focuser out, though rolling the knob up or the Up key moves it in
  ///
  /// In en, this message translates to:
  /// **'Increase moves out, decrease moves in'**
  String get deviceKnobHint;

  /// Guider window row: what the guider is doing
  ///
  /// In en, this message translates to:
  /// **'State'**
  String get deviceState;

  /// Guider window row: the guiding error (root mean square)
  ///
  /// In en, this message translates to:
  /// **'RMS'**
  String get deviceRms;

  /// Guider window row: how often a plan dithers
  ///
  /// In en, this message translates to:
  /// **'Dither'**
  String get deviceDither;

  /// Guider window row: how far a dither moves, in pixels
  ///
  /// In en, this message translates to:
  /// **'Dither by'**
  String get deviceDitherBy;

  /// Camera window, Current temperature row: the cooler's power
  ///
  /// In en, this message translates to:
  /// **'{percent} % power'**
  String devicePowerPercent(int percent);

  /// Focuser window caption while a knob rolls; position is a step count like 12 000
  ///
  /// In en, this message translates to:
  /// **'Let go to move to {position}'**
  String deviceLetGoToMoveTo(String position);

  /// Focuser window caption while the focuser moves to a position (a step count like 12 000)
  ///
  /// In en, this message translates to:
  /// **'Moving to {position}…'**
  String deviceMovingTo(String position);

  /// Guider window, Dither row: a plan dithers every this many frames
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Every frame} other{{count} frames}}'**
  String deviceDitherEveryFrames(int count);

  /// Simple Mode System tile: free space on the save drive; size is a number in gigabytes
  ///
  /// In en, this message translates to:
  /// **'{size} GB free'**
  String previewFree(String size);

  /// Simple Mode System tile: the save drive can't be read
  ///
  /// In en, this message translates to:
  /// **'Unplugged'**
  String get previewUnplugged;

  /// Simple Mode System tile label: storage free on the server
  ///
  /// In en, this message translates to:
  /// **'Storage'**
  String get previewStorage;

  /// Simple Mode System tile label: server CPU use
  ///
  /// In en, this message translates to:
  /// **'CPU'**
  String get previewCpu;

  /// Simple Mode System tile label: server memory in use
  ///
  /// In en, this message translates to:
  /// **'Memory'**
  String get previewMemory;

  /// Simple Mode System tile label: server uptime (short, tile is 72 px wide)
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get previewUp;

  /// Simple Mode Info tile label: half-flux radius of the last frame's stars
  ///
  /// In en, this message translates to:
  /// **'HFR'**
  String get previewHfr;

  /// Simple Mode Info tile label: number of stars detected in the last frame
  ///
  /// In en, this message translates to:
  /// **'Stars'**
  String get previewStars;

  /// Why the Main row in Preview's Camera field is locked while the guide camera loops
  ///
  /// In en, this message translates to:
  /// **'Stop the guide camera\'s frames first.'**
  String get previewStopGuideFrames;

  /// Empty screen in Preview with the guide camera picked and no guide frame yet
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter for the guide camera\'s frames'**
  String get previewGuideEmpty;

  /// Simple Mode: label above the list of connected cameras in Preview's settings.
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get previewCamera;

  /// Simple Mode: exposure length, as an Info tile label and the Preview settings picker label
  ///
  /// In en, this message translates to:
  /// **'Exposure'**
  String get previewExposure;

  /// Simple Mode Info tile label: share of saturated (clipped) highlight pixels
  ///
  /// In en, this message translates to:
  /// **'Clipped'**
  String get previewClipped;

  /// Row in Preview's settings that folds out the two rarely used settings of a test frame
  ///
  /// In en, this message translates to:
  /// **'Offset and binning'**
  String get previewOffsetBinning;

  /// Label of the camera offset field, a number the camera adds to every pixel
  ///
  /// In en, this message translates to:
  /// **'Offset'**
  String get previewOffset;

  /// Label of the binning choice: 1×1, 2×2, …
  ///
  /// In en, this message translates to:
  /// **'Binning'**
  String get previewBinning;

  /// Simple Mode Preview settings: segment for continuous live view (frames not saved)
  ///
  /// In en, this message translates to:
  /// **'Loop'**
  String get previewLoop;

  /// Simple Mode Preview settings: segment for taking one saved frame
  ///
  /// In en, this message translates to:
  /// **'Single'**
  String get previewSingle;

  /// Simple Mode: button closing a wheel picker and applying the pick
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get previewDone;

  /// Simple Mode shutter button, screen-reader label while something runs
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get previewStop;

  /// Simple Mode shutter button, screen-reader label at rest
  ///
  /// In en, this message translates to:
  /// **'Take a frame'**
  String get previewTakeFrame;

  /// Simple Mode status pill: a scheduled plan's start time (HH:MM)
  ///
  /// In en, this message translates to:
  /// **'Starts at {time}'**
  String previewStartsAt(String time);

  /// Simple Mode status pill: the shot is being cancelled
  ///
  /// In en, this message translates to:
  /// **'Stopping…'**
  String get previewStopping;

  /// Simple Mode status pill: the camera is exposing
  ///
  /// In en, this message translates to:
  /// **'Taking a frame'**
  String get previewTakingFrame;

  /// Simple Mode status pill detail: the exposure is about to start
  ///
  /// In en, this message translates to:
  /// **'Starting…'**
  String get previewStarting;

  /// Simple Mode status pill detail: whole seconds left in the exposure (s = seconds)
  ///
  /// In en, this message translates to:
  /// **'{seconds} s left'**
  String previewSecondsLeft(int seconds);

  /// Simple Mode status pill: the frame is downloading from the camera
  ///
  /// In en, this message translates to:
  /// **'Downloading…'**
  String get previewDownloading;

  /// Simple Mode status pill: the frame has arrived
  ///
  /// In en, this message translates to:
  /// **'Frame ready'**
  String get previewFrameReady;

  /// Simple Mode status pill: the capture failed (the reason follows)
  ///
  /// In en, this message translates to:
  /// **'Capture failed'**
  String get previewCaptureFailed;

  /// Simple Mode status pill: live view is running
  ///
  /// In en, this message translates to:
  /// **'Looping'**
  String get previewLooping;

  /// Simple Mode status pill: the imaging plan is paused (its step follows)
  ///
  /// In en, this message translates to:
  /// **'Plan paused'**
  String get previewPlanPaused;

  /// Simple Mode status pill, a running plan whose Start guiding step has the Guider calibrating and no leg reported yet
  ///
  /// In en, this message translates to:
  /// **'Start guiding · Guider calibrating'**
  String get previewPlanGuiderCalibrating;

  /// Simple Mode status pill, a running plan whose Start guiding step has the Guider calibrating; leg is the calibration leg, e.g. 'West step 3 · 11.9 px'
  ///
  /// In en, this message translates to:
  /// **'Start guiding · Guider calibrating · {leg}'**
  String previewPlanGuiderCalibratingLeg(String leg);

  /// Simple Mode status pill: the imaging plan is running (its step follows)
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get previewPlan;

  /// Simple Mode status pill: a finished plan imaged nothing because its target never started (#1596). Keep it short: the pill is one line, max 300 px, after the 'Plan' label, and the cause must survive the ellipsis.
  ///
  /// In en, this message translates to:
  /// **'Skipped: conditions not met'**
  String get previewPlanSkipped;

  /// Simple Mode Plan pill while the plan waits out the meridian, with the time left (mm:ss or h:mm:ss) (#1747)
  ///
  /// In en, this message translates to:
  /// **'Waiting for the meridian flip · {countdown}'**
  String previewWaitingForFlip(String countdown);

  /// Simple Mode status pill: the mount is parking
  ///
  /// In en, this message translates to:
  /// **'Parking'**
  String get previewParking;

  /// Simple Mode status pill: the mount is unparking
  ///
  /// In en, this message translates to:
  /// **'Unparking'**
  String get previewUnparking;

  /// Simple Mode status pill: the camera sensor is cooling to its target (temperatures follow)
  ///
  /// In en, this message translates to:
  /// **'Cooling'**
  String get previewCooling;

  /// Simple Mode status pill: the camera's cooler went off and the sensor is warming back up (its temperature follows)
  ///
  /// In en, this message translates to:
  /// **'Warming'**
  String get previewWarming;

  /// Simple Mode status pill, screen-reader text: the status and its detail
  ///
  /// In en, this message translates to:
  /// **'{label}, {detail}'**
  String previewStatusSpoken(String label, String detail);

  /// Simple Mode Focus: rail chip caption when focus runs by autofocus
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get focusAuto;

  /// Simple Mode Focus: rail chip caption when focusing by hand
  ///
  /// In en, this message translates to:
  /// **'Manual'**
  String get focusManual;

  /// Simple Mode Focus shutter, screen-reader label: start autofocus
  ///
  /// In en, this message translates to:
  /// **'Autofocus'**
  String get focusAutofocus;

  /// Simple Mode Focus shutter, screen-reader label while autofocus runs
  ///
  /// In en, this message translates to:
  /// **'Cancel autofocus'**
  String get focusCancelAutofocus;

  /// Simple Mode Focus panel: shown when no focuser is connected
  ///
  /// In en, this message translates to:
  /// **'No focuser connected'**
  String get focusNoFocuser;

  /// Simple Mode Polar align panel: loop mode segment (shoots frames on its own); also the rail chip caption
  ///
  /// In en, this message translates to:
  /// **'Loop'**
  String get polarLoop;

  /// Simple Mode Polar align panel: single mode segment (waits for a tap before each frame); also the rail chip caption
  ///
  /// In en, this message translates to:
  /// **'Single'**
  String get polarSingle;

  /// Polar align shutter button's spoken label when idle
  ///
  /// In en, this message translates to:
  /// **'Start Polar Alignment'**
  String get polarStart;

  /// Polar align: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to start Polar align'**
  String get polarTapShutter;

  /// Polar align shutter button's spoken label while the routine runs
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get polarStop;

  /// Simple Mode Polar align panel: error message tail after "Couldn't " when starting the routine fails; lower-case, no period
  ///
  /// In en, this message translates to:
  /// **'start polar alignment'**
  String get polarActionStart;

  /// Simple Mode Polar align panel: error message tail after "Couldn't " when saving its settings fails; lower-case, no period
  ///
  /// In en, this message translates to:
  /// **'save the polar-align settings'**
  String get polarActionSave;

  /// Simple Mode Polar align panel: error message tail after "Couldn't " when taking a frame fails; lower-case, no period
  ///
  /// In en, this message translates to:
  /// **'take a frame'**
  String get polarActionCapture;

  /// Simple Mode Polar align panel: error message tail after "Couldn't " when finishing the routine fails; lower-case, no period
  ///
  /// In en, this message translates to:
  /// **'complete polar alignment'**
  String get polarActionComplete;

  /// Simple Mode Polar align panel: routine phase: the user turns the mount bolts
  ///
  /// In en, this message translates to:
  /// **'Adjusting'**
  String get polarPhaseAdjusting;

  /// Simple Mode Polar align panel: routine phase: paused
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get polarPhasePaused;

  /// Simple Mode Polar align panel: routine phase: failed
  ///
  /// In en, this message translates to:
  /// **'Polar alignment failed'**
  String get polarPhaseFailed;

  /// Polar align: the calm line while the mount goes Home (the Home button, and after Done)
  ///
  /// In en, this message translates to:
  /// **'Going Home…'**
  String get polarPhaseHoming;

  /// Polar align: the calm line while the solves after Done run: the solve being taken of the daemon's total
  ///
  /// In en, this message translates to:
  /// **'Checking the alignment — {point} of {total}'**
  String polarPhaseChecking(int point, int total);

  /// Simple Mode Polar align panel: the daemon's check verdict 'excellent' (1 arcminute or better)
  ///
  /// In en, this message translates to:
  /// **'Excellent'**
  String get polarVerdictExcellent;

  /// Simple Mode Polar align panel: the daemon's check verdict 'very_good' (3 arcminutes or better)
  ///
  /// In en, this message translates to:
  /// **'Very good'**
  String get polarVerdictVeryGood;

  /// Simple Mode Polar align panel: the daemon's check verdict 'good' (10 arcminutes or better)
  ///
  /// In en, this message translates to:
  /// **'Good'**
  String get polarVerdictGood;

  /// Simple Mode Polar align panel: the daemon's check verdict 'rough' (30 arcminutes or better)
  ///
  /// In en, this message translates to:
  /// **'Rough'**
  String get polarVerdictRough;

  /// Simple Mode Polar align panel: the daemon's check verdict 'far_off' (worse than 30 arcminutes)
  ///
  /// In en, this message translates to:
  /// **'Far off'**
  String get polarVerdictFarOff;

  /// Simple Mode Polar align panel: altitude axis row label (bolt to turn)
  ///
  /// In en, this message translates to:
  /// **'Altitude'**
  String get polarAltitude;

  /// Simple Mode Polar align panel: azimuth axis row label (bolt to turn)
  ///
  /// In en, this message translates to:
  /// **'Azimuth'**
  String get polarAzimuth;

  /// Polar align: the unit under the distance in ″
  ///
  /// In en, this message translates to:
  /// **'arcseconds from the pole'**
  String get polarOffsetArcseconds;

  /// Polar align: the unit under the distance in ′
  ///
  /// In en, this message translates to:
  /// **'arcminutes from the pole'**
  String get polarOffsetArcminutes;

  /// Polar align: the unit under the distance in °
  ///
  /// In en, this message translates to:
  /// **'degrees from the pole'**
  String get polarOffsetDegrees;

  /// Polar align while the person turns the knobs: what Good means
  ///
  /// In en, this message translates to:
  /// **'Fine with guiding; keep unguided exposures short.'**
  String get polarRatingGoodMeaning;

  /// Polar align while the person turns the knobs: what Rough means
  ///
  /// In en, this message translates to:
  /// **'Keep adjusting — stars will drift in longer exposures.'**
  String get polarRatingRoughMeaning;

  /// Polar align while the person turns the knobs: what Far off means
  ///
  /// In en, this message translates to:
  /// **'Keep turning the knobs toward the arrows.'**
  String get polarRatingFarOffMeaning;

  /// Polar align: the error compared with the Moon
  ///
  /// In en, this message translates to:
  /// **'0 × the Moon\'s width'**
  String get polarMoonNone;

  /// Polar align: the error compared with the Moon, larger than it
  ///
  /// In en, this message translates to:
  /// **'{times}× the Moon\'s width'**
  String polarMoonTimes(String times);

  /// Polar align: the error compared with the Moon, smaller than it
  ///
  /// In en, this message translates to:
  /// **'1/{part} of the Moon\'s width'**
  String polarMoonPart(int part);

  /// Standard, polar align: a number was typed that cannot be used
  ///
  /// In en, this message translates to:
  /// **'Exposure must be more than 0 and at most 60 seconds.'**
  String get polarExposureRange;

  /// Standard, polar align: the app has no rig
  ///
  /// In en, this message translates to:
  /// **'Connect to your rig first.'**
  String get polarConnectFirst;

  /// Standard, polar align: the last frames gave no position
  ///
  /// In en, this message translates to:
  /// **'No solve — check sky and focus. Retrying…'**
  String get polarNoSolveRetrying;

  /// Standard, polar align: count frames in a row gave no position
  ///
  /// In en, this message translates to:
  /// **'No solve ({count}) — check sky and focus.'**
  String polarNoSolveCount(int count);

  /// Standard, polar align: the scale of the target drawing close to the pole
  ///
  /// In en, this message translates to:
  /// **'Reticle {size}′ · rings 30″'**
  String polarReticle(String size);

  /// Standard, polar align: the scale of the target drawing, such as 30′ or 5°
  ///
  /// In en, this message translates to:
  /// **'Ring {size}'**
  String polarRing(String size);

  /// Standard, polar align: header, shown in capitals
  ///
  /// In en, this message translates to:
  /// **'Alignment'**
  String get polarAlignmentHeader;

  /// Standard, polar align: header, shown in capitals
  ///
  /// In en, this message translates to:
  /// **'Total error'**
  String get polarTotalError;

  /// Standard, polar align: header, shown in capitals
  ///
  /// In en, this message translates to:
  /// **'Alignment quality'**
  String get polarQualityHeader;

  /// Standard, polar align: in place of the distance
  ///
  /// In en, this message translates to:
  /// **'waiting for a solve'**
  String get polarWaitingSolve;

  /// Standard, polar align
  ///
  /// In en, this message translates to:
  /// **'Star drift in a 5-min exposure'**
  String get polarStarDrift;

  /// Standard, polar align: value of polarStarDrift, such as 1.6″
  ///
  /// In en, this message translates to:
  /// **'up to {drift}'**
  String polarDriftUpTo(String drift);

  /// Standard, polar align: over polarMoonTimes
  ///
  /// In en, this message translates to:
  /// **'Compared with the Moon'**
  String get polarMoonCompare;

  /// Standard, polar align: small print
  ///
  /// In en, this message translates to:
  /// **'1° = 60′ (arcminutes)  ·  1′ = 60″ (arcseconds)  ·  the Moon is about 30′ across'**
  String get polarUnitsNote;

  /// Standard, polar align: beside the picture
  ///
  /// In en, this message translates to:
  /// **'Tap to enlarge'**
  String get polarTapEnlarge;

  /// Standard, polar align: the picture being taken
  ///
  /// In en, this message translates to:
  /// **'Exposing {elapsed} / {total} s…'**
  String polarFrameExposing(String elapsed, String total);

  /// Standard, polar align: the picture being read
  ///
  /// In en, this message translates to:
  /// **'Downloading and solving… {elapsed} s'**
  String polarFrameSolving(String elapsed);

  /// Standard, polar align: how long the last picture took
  ///
  /// In en, this message translates to:
  /// **'{exposure} · capture {capture} · solve {solve}'**
  String polarFrameTimes(String exposure, String capture, String solve);

  /// Standard, polar align: how long the last picture took
  ///
  /// In en, this message translates to:
  /// **'Last frame: {exposure} exposure · capture {capture} · solve {solve}'**
  String polarLastFrame(String exposure, String capture, String solve);

  /// Standard, polar align: where the last picture points
  ///
  /// In en, this message translates to:
  /// **'RA {ra}  Dec {dec}'**
  String polarFramePointing(String ra, String dec);

  /// Standard, polar align: after polarFrameTimes
  ///
  /// In en, this message translates to:
  /// **'did not solve'**
  String get polarFrameNotSolved;

  /// Standard, polar align: the last picture gave no position
  ///
  /// In en, this message translates to:
  /// **'Did not solve'**
  String get polarDidNotSolve;

  /// Standard, polar align: pointing is polarFramePointing
  ///
  /// In en, this message translates to:
  /// **'Solved: {pointing}'**
  String polarSolvedAt(String pointing);

  /// Simple Mode Polar align panel: warning after a bolt turn made the error worse
  ///
  /// In en, this message translates to:
  /// **'{axis} got worse. Turn that bolt back past where you started.'**
  String polarBoltWorse(String axis);

  /// Simple Mode Polar align panel: warning when frames fail to plate-solve
  ///
  /// In en, this message translates to:
  /// **'No solve ({count} in a row). Check the sky.'**
  String polarNoSolve(int count);

  /// Simple Mode Polar align panel: exposure picker tile label
  ///
  /// In en, this message translates to:
  /// **'Exposure'**
  String get polarExposure;

  /// Simple Mode Polar align panel: button that shoots the next frame in Single mode
  ///
  /// In en, this message translates to:
  /// **'Take frame'**
  String get polarTakeFrame;

  /// Simple Mode Polar align panel: button that finishes polar alignment
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get polarDone;

  /// Simple Mode search panel: search field placeholder
  ///
  /// In en, this message translates to:
  /// **'Objects, settings, modes, images'**
  String get searchHint;

  /// Simple Mode search panel: heading over the results found in sky
  ///
  /// In en, this message translates to:
  /// **'Sky'**
  String get searchGroupSky;

  /// Simple Mode search panel: heading over the results found in settings
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get searchGroupSettings;

  /// Simple Mode search panel: heading over the results found in modes
  ///
  /// In en, this message translates to:
  /// **'Modes'**
  String get searchGroupModes;

  /// Simple Mode search panel: heading over the results found in images
  ///
  /// In en, this message translates to:
  /// **'Images'**
  String get searchGroupImages;

  /// Simple Mode search panel: detail beside an imaged target result, where it opens
  ///
  /// In en, this message translates to:
  /// **'Image Library'**
  String get searchImageLibrary;

  /// Simple Mode search panel: shown when nothing matches what was typed
  ///
  /// In en, this message translates to:
  /// **'Nothing in Simple Mode matches \"{query}\".'**
  String searchNoMatch(String query);

  /// Simple Mode search panel: what screen readers hear after each keystroke, the number of results shown
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 match} other{{count} matches}}'**
  String searchMatches(int count);

  /// Simple Mode search panel: name of the Settings sheet's Rig section, shown beside a setting result (and the result for the section itself)
  ///
  /// In en, this message translates to:
  /// **'Rig'**
  String get searchSectionRig;

  /// Simple Mode search panel: name of the Settings sheet's Devices section, shown beside a setting result (and the result for the section itself)
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get searchSectionDevices;

  /// Simple Mode search panel: name of the Settings sheet's Camera section, shown beside a setting result (and the result for the section itself)
  ///
  /// In en, this message translates to:
  /// **'Camera (Main)'**
  String get searchSectionCamera;

  /// Simple Mode search panel: name of the Settings sheet's Mount section, shown beside a setting result (and the result for the section itself)
  ///
  /// In en, this message translates to:
  /// **'Mount'**
  String get searchSectionMount;

  /// Simple Mode search panel: name of the Settings sheet's Focuser section, shown beside a setting result (and the result for the section itself)
  ///
  /// In en, this message translates to:
  /// **'Focuser'**
  String get searchSectionFocuser;

  /// Simple Mode search panel: name of the Settings sheet's Guide Camera section, shown beside a setting result (and the result for the section itself)
  ///
  /// In en, this message translates to:
  /// **'Camera (Guide)'**
  String get searchSectionGuider;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Main scope aperture'**
  String get searchSettingAperture;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Main scope focal length'**
  String get searchSettingFocalLength;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Latitude'**
  String get searchSettingLatitude;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Longitude'**
  String get searchSettingLongitude;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Elevation'**
  String get searchSettingElevation;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Location and time'**
  String get searchSettingLocationTime;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Permanent pier'**
  String get searchSettingPermanentPier;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Change profile'**
  String get searchSettingChangeProfile;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Change rig'**
  String get searchSettingChangeRig;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Versions'**
  String get searchSettingVersions;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Logs & bug report'**
  String get searchSettingLogs;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get searchSettingConnect;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get searchSettingDisconnect;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Reconnect'**
  String get searchSettingReconnect;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Cooler'**
  String get searchSettingCooler;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Cooler target'**
  String get searchSettingCoolerTarget;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Gain'**
  String get searchSettingGain;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Tracking'**
  String get searchSettingTracking;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Park'**
  String get searchSettingPark;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Meridian flip'**
  String get searchSettingMeridianFlip;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Stop before meridian'**
  String get searchSettingStopBeforeMeridian;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Focuser step'**
  String get searchSettingFocuserStep;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Dither'**
  String get searchSettingDither;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'system profile'**
  String get searchWordsRig;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'telescope diameter'**
  String get searchWordsAperture;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'telescope'**
  String get searchWordsFocalLength;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'site location coordinates'**
  String get searchWordsSite;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'site altitude height'**
  String get searchWordsElevation;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'gps clock time zone site'**
  String get searchWordsLocationTime;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'polar alignment observatory'**
  String get searchWordsPermanentPier;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'profile'**
  String get searchWordsChangeProfile;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'server'**
  String get searchWordsChangeRig;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'version about firmware driver'**
  String get searchWordsVersions;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'support logs'**
  String get searchWordsLogs;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'equipment gear'**
  String get searchWordsDevices;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'camera temperature cooling'**
  String get searchWordsCooler;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'camera iso hcg'**
  String get searchWordsGain;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'mount sidereal'**
  String get searchWordsTracking;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'mount unpark'**
  String get searchWordsPark;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'mount pier side'**
  String get searchWordsMeridianFlip;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'meridian flip pause wait minutes'**
  String get searchWordsStopBeforeMeridian;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'focus position knob move'**
  String get searchWordsFocuser;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'focus move'**
  String get searchWordsFocuserStep;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'guiding rms phd2'**
  String get searchWordsGuider;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find this setting; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'guiding dithering'**
  String get searchWordsDither;

  /// Simple Mode Preflight strip: step name: autofocus
  ///
  /// In en, this message translates to:
  /// **'Focus'**
  String get simplePreflightStepFocus;

  /// Simple Mode Preflight strip: step name: polar alignment
  ///
  /// In en, this message translates to:
  /// **'Polar align'**
  String get simplePreflightStepPolarAlign;

  /// Simple Mode Preflight strip: step name: the imaging plan
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get simplePreflightStepPlan;

  /// Preflight's step that gets guiding ready; the plan starts it
  ///
  /// In en, this message translates to:
  /// **'Guide'**
  String get simplePreflightStepGuide;

  /// Simple Mode Preflight strip: screen-reader label of a step done tonight
  ///
  /// In en, this message translates to:
  /// **'{step}, done'**
  String simplePreflightStepDone(String step);

  /// Simple Mode Preflight strip: screen-reader label of a skipped step
  ///
  /// In en, this message translates to:
  /// **'{step}, skipped'**
  String simplePreflightStepSkipped(String step);

  /// Simple Mode Preflight strip: screen-reader label of the current step
  ///
  /// In en, this message translates to:
  /// **'{step}, current step'**
  String simplePreflightStepCurrent(String step);

  /// Simple Mode Preflight strip: screen-reader label of a step still ahead
  ///
  /// In en, this message translates to:
  /// **'{step}, next'**
  String simplePreflightStepNext(String step);

  /// Simple Mode Preflight strip: button that goes back one step
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get simplePreflightBack;

  /// Simple Mode Preflight strip: button that skips the current step
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get simplePreflightSkip;

  /// Simple Mode mode name (mode grid, Mode: label for screen readers)
  ///
  /// In en, this message translates to:
  /// **'Preflight'**
  String get shellModePreflight;

  /// Simple Mode mode name
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get shellModePreview;

  /// Simple Mode mode name
  ///
  /// In en, this message translates to:
  /// **'Polar align'**
  String get shellModePolarAlign;

  /// Simple Mode mode name
  ///
  /// In en, this message translates to:
  /// **'Focus'**
  String get shellModeFocus;

  /// Simple Mode mode name
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get shellModePlan;

  /// Simple Mode bar: short name of Polar align (60 px wide button, keep very short)
  ///
  /// In en, this message translates to:
  /// **'P.A.'**
  String get shellRailPolarAlign;

  /// Simple Mode: the full name of Preflight
  ///
  /// In en, this message translates to:
  /// **'Preflight'**
  String get shellRailPreflight;

  /// Simple Mode message after the stop keyboard shortcut once; shortcut is the key combo (⌘. or Ctrl+.)
  ///
  /// In en, this message translates to:
  /// **'Press {shortcut} again to stop the run'**
  String shellStopAgain(String shortcut);

  /// Simple Mode question pill when a rail or image tap would drop the unsaved rows of a queued target being edited
  ///
  /// In en, this message translates to:
  /// **'Discard changes to {name}?'**
  String shellDiscardEditQuestion(String name);

  /// Discard-changes question: leave the edit sheet open
  ///
  /// In en, this message translates to:
  /// **'Keep editing'**
  String get shellKeepEditing;

  /// Discard-changes question: drop the edit and carry on with the tap
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get shellDiscard;

  /// Over the full picture, whose controls are hidden
  ///
  /// In en, this message translates to:
  /// **'Tap the picture for the controls'**
  String get shellTapForControls;

  /// Simple Mode screen reader label of the image when the controls are hidden
  ///
  /// In en, this message translates to:
  /// **'Show controls'**
  String get shellShowControls;

  /// Simple Mode screen reader label of the image when the controls are shown
  ///
  /// In en, this message translates to:
  /// **'Hide controls'**
  String get shellHideControls;

  /// Standard's Live tab with the controls hidden: frames the run has taken, in the status line in the corner
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 frame} other{{count} frames}}'**
  String liveCleanFrames(int count);

  /// Standard's Live tab with the controls hidden: the guiding RMS in the status line in the corner (0.62″)
  ///
  /// In en, this message translates to:
  /// **'Guiding {rms}'**
  String liveCleanGuiding(String rms);

  /// Standard's Live tab with the controls hidden: how to bring them back
  ///
  /// In en, this message translates to:
  /// **'Tap the picture to bring the controls back'**
  String get liveCleanHint;

  /// Simple Mode hint in the middle of the screen before the first frame
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to take a frame'**
  String get shellTapShutter;

  /// Simple Mode button on a picked sky object: start imaging it
  ///
  /// In en, this message translates to:
  /// **'Image this'**
  String get shellImageThis;

  /// Simple Mode top bar: search button tooltip
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get shellSearch;

  /// Simple Mode top bar: night mode button tooltip while night mode is on
  ///
  /// In en, this message translates to:
  /// **'Night mode on'**
  String get shellNightModeOn;

  /// Simple Mode top bar: night mode button tooltip while night mode is off
  ///
  /// In en, this message translates to:
  /// **'Night mode'**
  String get shellNightMode;

  /// Simple Mode top bar: Settings button tooltip; title of the Settings page
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get shellSettings;

  /// Simple Mode bar button: show the sky (planetarium)
  ///
  /// In en, this message translates to:
  /// **'Sky Map'**
  String get shellSky;

  /// Simple Mode menu tile: open the Stats page
  ///
  /// In en, this message translates to:
  /// **'Stats'**
  String get shellStats;

  /// Simple Mode menu tile: show the last frame's facts
  ///
  /// In en, this message translates to:
  /// **'Info'**
  String get shellInfo;

  /// Simple Mode menu tile: open the image library
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get shellLibrary;

  /// Simple Mode menu: the heading over the tiles of the modes
  ///
  /// In en, this message translates to:
  /// **'Modes'**
  String get shellRailTabs;

  /// Simple Mode screen reader label of a menu tile whose step is done tonight; mode is the mode name
  ///
  /// In en, this message translates to:
  /// **'{mode}, done tonight'**
  String shellRailTabDone(String mode);

  /// Simple Mode screen reader label of the menu tile of the mode that runs now; mode is the mode name
  ///
  /// In en, this message translates to:
  /// **'{mode}, running'**
  String shellRailTabRunning(String mode);

  /// Phone app, top bar: the button that shows every connected device, and the title of what it opens. Short: about 40 px
  ///
  /// In en, this message translates to:
  /// **'Gear'**
  String get shellGear;

  /// Phone app, Settings: the line under Rig; what is behind it
  ///
  /// In en, this message translates to:
  /// **'Name, place, storage and help'**
  String get shellSettingsRigHint;

  /// Phone app, Settings: the row to the telescope's and the cameras' figures
  ///
  /// In en, this message translates to:
  /// **'Telescope and cameras'**
  String get shellSettingsOptics;

  /// Phone app, Settings: the line under All devices
  ///
  /// In en, this message translates to:
  /// **'Connect, add or remove'**
  String get shellSettingsDevicesHint;

  /// Title of the panel with the devices that do not fit on the sideways phone's banner
  ///
  /// In en, this message translates to:
  /// **'More devices'**
  String get shellGearMore;

  /// Row under those devices: opens the settings of every device
  ///
  /// In en, this message translates to:
  /// **'Device settings'**
  String get shellGearSettings;

  /// Phone app, Gear panel: the last tile, which opens Settings at the list of devices to add or connect one
  ///
  /// In en, this message translates to:
  /// **'All devices'**
  String get shellGearAll;

  /// Phone app, bottom bar of a page that is none of the menu's own: the button that opens the menu
  ///
  /// In en, this message translates to:
  /// **'Menu'**
  String get shellMenu;

  /// Phone app, Polar align: the first of four steps in a row over its panel; 12 px, about 75 px each
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get polarStepHome;

  /// No description provided for @polarStepMeasure.
  ///
  /// In en, this message translates to:
  /// **'Measure'**
  String get polarStepMeasure;

  /// No description provided for @polarStepAdjust.
  ///
  /// In en, this message translates to:
  /// **'Adjust'**
  String get polarStepAdjust;

  /// No description provided for @polarStepCheck.
  ///
  /// In en, this message translates to:
  /// **'Check'**
  String get polarStepCheck;

  /// Heading in the phone app's menu, over Library, Stats, Sky Album, Monitor, Best and Info
  ///
  /// In en, this message translates to:
  /// **'Pages'**
  String get shellMenuPages;

  /// Calibration on the phone's 58 px menu button, where the whole word doesn't fit; the menu itself writes it whole
  ///
  /// In en, this message translates to:
  /// **'Calib.'**
  String get shellDeckCalibration;

  /// Simple Mode screen reader label of the menu button on the bar; mode is the mode name
  ///
  /// In en, this message translates to:
  /// **'Mode: {mode}'**
  String shellModeSemantics(String mode);

  /// Simple Mode info strip title: the guiding graph
  ///
  /// In en, this message translates to:
  /// **'Guiding'**
  String get shellGuiding;

  /// Simple Mode guiding strip: total RMS guiding error; rms is the formatted value with its unit
  ///
  /// In en, this message translates to:
  /// **'RMS {rms}'**
  String shellGuidingRms(String rms);

  /// Simple Mode guiding strip legend: right ascension line (abbreviation)
  ///
  /// In en, this message translates to:
  /// **'RA'**
  String get shellRa;

  /// Simple Mode guiding strip legend: declination line (abbreviation)
  ///
  /// In en, this message translates to:
  /// **'Dec'**
  String get shellDec;

  /// Simple Mode info strip title: the frame histogram
  ///
  /// In en, this message translates to:
  /// **'Histogram'**
  String get shellHistogram;

  /// Simple Mode histogram strip: the frame's median pixel value
  ///
  /// In en, this message translates to:
  /// **'Median {median}'**
  String shellHistogramMedian(int median);

  /// Simple Mode Settings section: the rig (site, telescope, versions)
  ///
  /// In en, this message translates to:
  /// **'Rig'**
  String get shellSectionRig;

  /// Simple Mode Settings section: the list of devices
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get shellSectionDevices;

  /// Simple Mode Settings section and device row: the camera
  ///
  /// In en, this message translates to:
  /// **'Camera (Main)'**
  String get shellSectionCamera;

  /// Simple Mode Settings section and device row: the mount
  ///
  /// In en, this message translates to:
  /// **'Mount'**
  String get shellSectionMount;

  /// Simple Mode Settings section and device row: the focuser
  ///
  /// In en, this message translates to:
  /// **'Focuser'**
  String get shellSectionFocuser;

  /// Simple Mode Settings section and device row: the guide camera
  ///
  /// In en, this message translates to:
  /// **'Camera (Guide)'**
  String get shellSectionGuider;

  /// Simple Mode Settings › Devices, and a full UI settings panel whose values are on the rig (Storage, File naming), when the app has no link to the rig
  ///
  /// In en, this message translates to:
  /// **'Rig not connected'**
  String get shellRigNotConnected;

  /// Simple Mode Settings › Devices row: the filter wheel
  ///
  /// In en, this message translates to:
  /// **'Filter wheel'**
  String get shellFilterWheel;

  /// Simple Mode: the switch devices (power boxes, dew outputs): their window's title, Settings section and status pill
  ///
  /// In en, this message translates to:
  /// **'Switches'**
  String get shellSwitches;

  /// Simple Mode Settings › Devices row: the rotator
  ///
  /// In en, this message translates to:
  /// **'Rotator'**
  String get shellRotator;

  /// Simple Mode Settings › Devices row: the flat panel
  ///
  /// In en, this message translates to:
  /// **'Flat panel'**
  String get shellFlatPanel;

  /// Simple Mode Settings › Devices row: the dome
  ///
  /// In en, this message translates to:
  /// **'Dome'**
  String get shellDome;

  /// Simple Mode Settings › Devices row: the weather station
  ///
  /// In en, this message translates to:
  /// **'Weather'**
  String get shellWeather;

  /// Simple Mode Settings › Devices row title: device type and its name
  ///
  /// In en, this message translates to:
  /// **'{type} · {name}'**
  String shellGearTitle(String type, String name);

  /// Message pill: a Connect / Disconnect / Reconnect in Settings › Devices failed; action is the button's label, device the row's title
  ///
  /// In en, this message translates to:
  /// **'{action} failed · {device}'**
  String shellGearActionFailed(String action, String device);

  /// Message pill button that only closes it (Simple Mode's morning summary)
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get shellOk;

  /// Morning summary (the full UI's card and Simple Mode's message): title after a run that went through to its end with no errors
  ///
  /// In en, this message translates to:
  /// **'Session finished overnight'**
  String get morningTitleFinished;

  /// Morning summary: title after a run with a failed step
  ///
  /// In en, this message translates to:
  /// **'Session ended with errors'**
  String get morningTitleErrors;

  /// Morning summary: title for a run that paused itself and waits for somebody
  ///
  /// In en, this message translates to:
  /// **'Session paused — the rig needs you'**
  String get morningTitleNeedsYou;

  /// Morning summary: title after a run that was stopped or failed
  ///
  /// In en, this message translates to:
  /// **'Session ended overnight'**
  String get morningTitleEnded;

  /// Morning summary: stands for {name} in the sentences below when the sequence has no name
  ///
  /// In en, this message translates to:
  /// **'Your sequence'**
  String get morningUnnamed;

  /// Morning summary: name is the sequence and its target, e.g. M81 night (M81); time is e.g. 03:24
  ///
  /// In en, this message translates to:
  /// **'{name} ran to completion at {time}.'**
  String morningCompletedAt(String name, String time);

  /// Morning summary, end time not known
  ///
  /// In en, this message translates to:
  /// **'{name} ran to completion.'**
  String morningCompleted(String name);

  /// Morning summary: a step failed; the rig's own reason follows as a sentence of its own
  ///
  /// In en, this message translates to:
  /// **'{name} ended with errors at {time}.'**
  String morningErrorsAt(String name, String time);

  /// Morning summary, end time not known
  ///
  /// In en, this message translates to:
  /// **'{name} ended with errors.'**
  String morningErrors(String name);

  /// Morning summary: the run stopped on an error; the rig's own reason follows as a sentence of its own
  ///
  /// In en, this message translates to:
  /// **'{name} failed at {time}.'**
  String morningFailedAt(String name, String time);

  /// Morning summary, end time not known
  ///
  /// In en, this message translates to:
  /// **'{name} failed.'**
  String morningFailed(String name);

  /// Morning summary: somebody or a rule stopped the run
  ///
  /// In en, this message translates to:
  /// **'{name} was stopped at {time}.'**
  String morningStoppedAt(String name, String time);

  /// Morning summary, end time not known
  ///
  /// In en, this message translates to:
  /// **'{name} was stopped.'**
  String morningStopped(String name);

  /// Morning summary: the run paused itself; at that time Ara put the rig in a safe state (parked, cooler warmed)
  ///
  /// In en, this message translates to:
  /// **'{name} paused and is waiting for you; the rig was dealt with at {time}. Resume it or stop it.'**
  String morningPausedAt(String name, String time);

  /// Morning summary: the run paused itself
  ///
  /// In en, this message translates to:
  /// **'{name} paused and is waiting for you — resume it or stop it.'**
  String morningPaused(String name);

  /// Morning summary, any other end of a run
  ///
  /// In en, this message translates to:
  /// **'{name} ended at {time}.'**
  String morningEndedAt(String name, String time);

  /// Morning summary, any other end of a run, end time not known
  ///
  /// In en, this message translates to:
  /// **'{name} ended.'**
  String morningEnded(String name);

  /// Morning summary: frames the run took
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 frame captured} other{{count} frames captured}}'**
  String morningFrames(int count);

  /// Morning card (full UI): heading over the rig's warnings of that night
  ///
  /// In en, this message translates to:
  /// **'What happened'**
  String get morningWhatHappened;

  /// Morning card (full UI) with no warnings to list
  ///
  /// In en, this message translates to:
  /// **'No warnings were raised during the run.'**
  String get morningNoWarnings;

  /// Morning card (full UI): button that opens the list of the rig's notifications
  ///
  /// In en, this message translates to:
  /// **'Review details'**
  String get morningReview;

  /// Morning card (full UI): button that opens the run on the Run tab
  ///
  /// In en, this message translates to:
  /// **'Open the run'**
  String get morningOpenRun;

  /// Morning card (full UI): button that closes it
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get morningGotIt;

  /// Simple Mode message pill: the once-a-night pre-sleep checklist
  ///
  /// In en, this message translates to:
  /// **'Before you sleep'**
  String get shellBedtimeTitle;

  /// Pre-sleep pill when nothing needs a look
  ///
  /// In en, this message translates to:
  /// **'Ready for the night.'**
  String get shellBedtimeAllGood;

  /// Pre-sleep pill's one button: answers the checklist for tonight
  ///
  /// In en, this message translates to:
  /// **'Got it — let me go to bed'**
  String get shellBedtimeAnswer;

  /// Simple Mode Settings › Devices row: device state
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get shellConnected;

  /// Simple Mode Settings › Devices row: device state
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get shellConnecting;

  /// Simple Mode Settings › Devices row: device state after a failed connect
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get shellFailed;

  /// Simple Mode Settings › Devices row: device state
  ///
  /// In en, this message translates to:
  /// **'Not connected'**
  String get shellNotConnected;

  /// Simple Mode Settings › Devices row button
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get shellDisconnect;

  /// Simple Mode Settings › Devices row button after a failure
  ///
  /// In en, this message translates to:
  /// **'Reconnect'**
  String get shellReconnect;

  /// Simple Mode Settings › Devices row and dialog title: pick a device this rig has none of yet
  ///
  /// In en, this message translates to:
  /// **'Add a device'**
  String get shellAddDevice;

  /// Settings › Devices, under a device's ⋯: On / Off, whether the rig connects this device by itself when the rig starts
  ///
  /// In en, this message translates to:
  /// **'Connect at start'**
  String get gearConnectAtStart;

  /// Settings › Devices, under the ⋯ of a device that is not connected: asks in place, then the rig forgets it
  ///
  /// In en, this message translates to:
  /// **'Remove this device'**
  String get gearRemove;

  /// Settings › Devices: the in-place question after Remove this device
  ///
  /// In en, this message translates to:
  /// **'Remove {name}? The rig forgets it and no longer connects it. Add a device brings it back.'**
  String gearRemoveAsk(String name);

  /// Settings › Devices: the tooltip of a device row's ⋯ button
  ///
  /// In en, this message translates to:
  /// **'More for {title}'**
  String gearMore(String title);

  /// Simple Mode Settings › Devices row button: open the device chooser
  ///
  /// In en, this message translates to:
  /// **'Choose…'**
  String get shellChooseDevice;

  /// Simple Mode Settings › Devices row button
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get shellConnect;

  /// Simple Mode Settings › Rig: message when a changed value failed to save
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save that'**
  String get shellCouldntSave;

  /// Simple Mode Settings › Rig: message when sending this device's time to the rig failed
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t set the rig\'s clock'**
  String get shellCouldntSetClock;

  /// Simple Mode Settings › Rig: message when no location could be found
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t get a location'**
  String get shellCouldntGetLocation;

  /// Simple Mode Settings › Rig: message when saving the location failed
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the site'**
  String get shellCouldntSaveSite;

  /// Simple Mode Settings › Rig: message after the location was set; source names where it came from (e.g. this iPad's GPS)
  ///
  /// In en, this message translates to:
  /// **'Site from {source}'**
  String shellSiteFrom(String source);

  /// Simple Mode Settings › Rig: button beside the rig name or the profile
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get shellChange;

  /// Simple Mode Settings › Rig: the rig's name
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get shellName;

  /// Simple Mode Settings › Rig: screen reader label of the row that shows the rig and changes it
  ///
  /// In en, this message translates to:
  /// **'Change rig'**
  String get shellChangeRig;

  /// Simple Mode Settings › Rig: the active profile
  ///
  /// In en, this message translates to:
  /// **'Profile'**
  String get shellProfile;

  /// Simple Mode Settings › Rig: screen reader label of the row that shows the profile and changes it
  ///
  /// In en, this message translates to:
  /// **'Change profile'**
  String get shellChangeProfile;

  /// Simple Mode Settings › Rig: note under the profile while a plan runs
  ///
  /// In en, this message translates to:
  /// **'A plan is running. It keeps running on the rig; pick this profile again to come back to it.'**
  String get shellPlanRunning;

  /// Simple Mode Settings › Rig: the telescope's aperture
  ///
  /// In en, this message translates to:
  /// **'Main scope aperture'**
  String get shellAperture;

  /// Simple Mode Settings › Rig: the telescope's focal length
  ///
  /// In en, this message translates to:
  /// **'Main scope focal length'**
  String get shellFocalLength;

  /// Simple Mode Settings › Rig: the site's latitude
  ///
  /// In en, this message translates to:
  /// **'Latitude'**
  String get shellLatitude;

  /// Simple Mode Settings › Rig: the site's longitude
  ///
  /// In en, this message translates to:
  /// **'Longitude'**
  String get shellLongitude;

  /// Simple Mode Settings › Rig: the site's elevation
  ///
  /// In en, this message translates to:
  /// **'Elevation'**
  String get shellElevation;

  /// Simple Mode Settings › Rig button; device names this device (e.g. this iPad)
  ///
  /// In en, this message translates to:
  /// **'Use {device}\'s location and time'**
  String shellUseLocation(String device);

  /// Simple Mode Settings › Rig switch: the mount stays on a permanent pier
  ///
  /// In en, this message translates to:
  /// **'Permanent pier'**
  String get shellPermanentPier;

  /// Simple Mode Settings › Rig: hint under the Permanent pier switch
  ///
  /// In en, this message translates to:
  /// **'Skips polar alignment'**
  String get shellPermanentPierHint;

  /// Simple Mode status pill: a Preflight step with nothing running
  ///
  /// In en, this message translates to:
  /// **'{step}: waiting for you'**
  String previewPreflightWaiting(Object step);

  /// OpenAstro Ara sheet: screen-reader name of the link to the licenses page
  ///
  /// In en, this message translates to:
  /// **'Open-source licenses'**
  String get shellOpenSourceLicenses;

  /// Simple Mode Settings › Rig switch: turn Simple Mode off to go to the full app
  ///
  /// In en, this message translates to:
  /// **'Simple Mode'**
  String get shellSimpleMode;

  /// Simple Mode Settings › Rig versions list: this app's version
  ///
  /// In en, this message translates to:
  /// **'This app'**
  String get shellThisApp;

  /// Simple Mode Settings › Rig versions list: the rig's server (OpenAstro Ara is the product name)
  ///
  /// In en, this message translates to:
  /// **'Ara server'**
  String get shellAraServer;

  /// Simple Mode Settings › Rig versions list: the plate solving star databases
  ///
  /// In en, this message translates to:
  /// **'Star database'**
  String get shellStarDatabase;

  /// Simple Mode Settings › Rig versions list: the rig's operating system and board
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get shellSystem;

  /// Simple Mode Settings › Rig button: open the logs and send a bug report
  ///
  /// In en, this message translates to:
  /// **'Logs & bug report'**
  String get shellLogs;

  /// Simple Mode Settings › Rig: an aperture or focal length not set yet
  ///
  /// In en, this message translates to:
  /// **'Not set'**
  String get shellNotSet;

  /// Simple Mode Settings › Rig: latitude hemisphere, north (one letter)
  ///
  /// In en, this message translates to:
  /// **'N'**
  String get shellHemiNorth;

  /// Simple Mode Settings › Rig: latitude hemisphere, south (one letter)
  ///
  /// In en, this message translates to:
  /// **'S'**
  String get shellHemiSouth;

  /// Simple Mode Settings › Rig: longitude hemisphere, east (one letter)
  ///
  /// In en, this message translates to:
  /// **'E'**
  String get shellHemiEast;

  /// Simple Mode Settings › Rig: longitude hemisphere, west (one letter)
  ///
  /// In en, this message translates to:
  /// **'W'**
  String get shellHemiWest;

  /// Simple Mode Settings › Rig: screen reader label of one digit wheel; label is the value's name
  ///
  /// In en, this message translates to:
  /// **'{label}, wheel {index} of {count}'**
  String shellWheelSemantics(String label, int index, int count);

  /// Simple Mode Settings › Rig: screen reader label of the + button (elevation)
  ///
  /// In en, this message translates to:
  /// **'Raise'**
  String get shellRaise;

  /// Simple Mode Settings › Rig: screen reader label of the − button (elevation)
  ///
  /// In en, this message translates to:
  /// **'Lower'**
  String get shellLower;

  /// Plan sheet, under the picked target: it never rises at this site
  ///
  /// In en, this message translates to:
  /// **'Never rises here'**
  String get planNeverRises;

  /// Plan sheet, under the picked target: it is below the horizon, no rise time known
  ///
  /// In en, this message translates to:
  /// **'Below your horizon'**
  String get planBelowHorizon;

  /// Plan sheet, under the picked target: below the horizon, with its rise time (HH:MM)
  ///
  /// In en, this message translates to:
  /// **'Below your horizon · rises {time}'**
  String planBelowHorizonRises(String time);

  /// Plan sheet, under the picked target: altitude now and highest tonight, in degrees
  ///
  /// In en, this message translates to:
  /// **'{alt}° up · max {max}°'**
  String planAltitudeUpMax(int alt, int max);

  /// Tonight's best suggestion line: altitude now in degrees
  ///
  /// In en, this message translates to:
  /// **'{alt}° up'**
  String planAltitudeUp(int alt);

  /// Tonight's best suggestion line, lowercase: below the horizon
  ///
  /// In en, this message translates to:
  /// **'below the horizon'**
  String get planBelowTheHorizon;

  /// Lowercase: when a target rises (HH:MM); suggestion line and plan square
  ///
  /// In en, this message translates to:
  /// **'rises {time}'**
  String planRisesAt(String time);

  /// Shutter screen-reader label while the plan waits for the target to rise (HH:MM)
  ///
  /// In en, this message translates to:
  /// **'Rises {time}'**
  String planRisesAtCap(String time);

  /// Plan square and pill: a Pause is on its way (the frame in hand stops; a flat set or meridian flip finishes first)
  ///
  /// In en, this message translates to:
  /// **'Pausing…'**
  String get planPausing;

  /// Plan square: the run is paused
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get planPaused;

  /// Plan square state word while the plan waits out the meridian before the flip (#1747)
  ///
  /// In en, this message translates to:
  /// **'Waiting for flip'**
  String get planWaitingForFlip;

  /// Plan square: the target or run is finished
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get planDone;

  /// Plan square state word: the run ended with a failed step and this target did not take all its frames (a go-to refused, say). One short word: the square has 60 px for it.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get planSquareFailed;

  /// Screen-reader label of the +N plan square: targets not shown
  ///
  /// In en, this message translates to:
  /// **'{count, plural, other{{count} more in the queue}}'**
  String planMoreInQueue(int count);

  /// Plan square for the hidden rest of the queue, lowercase
  ///
  /// In en, this message translates to:
  /// **'queued'**
  String get planQueued;

  /// Screen-reader label of a plan square, with the target name
  ///
  /// In en, this message translates to:
  /// **'Plan: {name}'**
  String planSquareLabel(String name);

  /// Shutter screen-reader label: nothing to start yet
  ///
  /// In en, this message translates to:
  /// **'Pick a target first'**
  String get planPickTargetFirst;

  /// Plan with a target: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to start the plan'**
  String get planTapShutter;

  /// planTapShutter when the plan has a start hour that is still ahead (HH:MM): the tap starts it on the rig, which waits
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter. The plan waits until {time}, then starts'**
  String planTapShutterAt(String time);

  /// The plan would start at dark, but the rig has not given its site. In the middle of the screen in place of planTapShutter, on the Plan sheet in place of planStartsNow, on the shutter for a screen reader, and as the error of a start. Now is planStartNowShort
  ///
  /// In en, this message translates to:
  /// **'Not known yet when it gets dark. Pick Now or a time in Plan.'**
  String get planDarkNotKnown;

  /// Plan whose target is still down: hint in the middle of the screen before the first picture, in place of planTapShutter (HH:MM). The plan does not start by itself
  ///
  /// In en, this message translates to:
  /// **'The target rises at {time}. You can start the plan then.'**
  String planWaitsForRise(String time);

  /// Shutter screen-reader label: start the run
  ///
  /// In en, this message translates to:
  /// **'Start imaging'**
  String get planStartImaging;

  /// Progress panel button while imaging: the frame in hand finishes and is saved, then the run pauses (#2172)
  ///
  /// In en, this message translates to:
  /// **'Pause after this frame'**
  String get planPauseAfterFrame;

  /// Shutter screen-reader label while imaging: pauses now, the frame in hand stops and is taken again on Resume (#2172)
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get planPauseNow;

  /// Shutter screen-reader label while pausing
  ///
  /// In en, this message translates to:
  /// **'Pausing'**
  String get planPausingLabel;

  /// Plan pill and run tracker while a Pause after this frame waits for the frame in hand to finish (the shutter stays live; a tap pauses now)
  ///
  /// In en, this message translates to:
  /// **'Pausing after this frame'**
  String get planPausingAfterFrame;

  /// Shutter screen-reader label while the plan waits out the meridian before the flip (#1747)
  ///
  /// In en, this message translates to:
  /// **'Pause after the flip'**
  String get planPauseAfterFlip;

  /// Shutter screen-reader label while paused
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get planResume;

  /// Plan sheet caption above tonight's suggested targets (uppercase)
  ///
  /// In en, this message translates to:
  /// **'TONIGHT\'S BEST'**
  String get planTonightsBest;

  /// Plan sheet heading when editing a queued target
  ///
  /// In en, this message translates to:
  /// **'Edit {name}'**
  String planEditTarget(String name);

  /// Phone app, the Plan sheet: opens the search and the lists of targets
  ///
  /// In en, this message translates to:
  /// **'Find a target'**
  String get planFindTarget;

  /// Plan sheet search field hint
  ///
  /// In en, this message translates to:
  /// **'Search objects'**
  String get planSearchObjects;

  /// Tooltip of the plan sheet's search button
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get planSearch;

  /// Title of the form that takes a target as typed RA and Dec; also the search row that opens it
  ///
  /// In en, this message translates to:
  /// **'Target by coordinates'**
  String get coordTitle;

  /// Button: opens the form that takes a target as typed RA and Dec
  ///
  /// In en, this message translates to:
  /// **'Target by coordinates (RA/Dec)'**
  String get coordOpen;

  /// Title of the same form when the rig looked the name up
  ///
  /// In en, this message translates to:
  /// **'Resolved target'**
  String get coordResolvedTitle;

  /// Field: what to call the typed target
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get coordName;

  /// Example names in the empty Name field
  ///
  /// In en, this message translates to:
  /// **'AB Cas, TOI-700 field, …'**
  String get coordNameHint;

  /// Under the RA field when the text is no right ascension
  ///
  /// In en, this message translates to:
  /// **'Can\'t read this RA'**
  String get coordRaUnreadable;

  /// Under the Dec field when the text is no declination
  ///
  /// In en, this message translates to:
  /// **'Can\'t read this Dec'**
  String get coordDecUnreadable;

  /// Help on the choice between the J2000 and JNow epochs; keep J2000 and JNow
  ///
  /// In en, this message translates to:
  /// **'J2000: catalogs, SIMBAD, Gaia, plate solves. JNow: a hand controller or planetarium readout for tonight — converted to J2000 for the run.'**
  String get coordEpochHelp;

  /// Help on the choice between hours and degrees for a typed decimal RA
  ///
  /// In en, this message translates to:
  /// **'A single decimal RA below 24 could be hours or degrees — pick which.'**
  String get coordRaUnitHelp;

  /// Choice: the typed decimal RA is in degrees
  ///
  /// In en, this message translates to:
  /// **'RA in °'**
  String get coordRaInDegrees;

  /// Choice: the typed decimal RA is in hours
  ///
  /// In en, this message translates to:
  /// **'RA in h'**
  String get coordRaInHours;

  /// Under the J2000 position: the JNow position it was converted from; {position} is a formatted RA and Dec
  ///
  /// In en, this message translates to:
  /// **'from JNow {position} (today)'**
  String coordFromJNow(String position);

  /// What the empty form takes
  ///
  /// In en, this message translates to:
  /// **'Paste a position from SIMBAD, Gaia or your mount — sexagesimal or decimal.'**
  String get coordHelp;

  /// Heading over the targets typed lately
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get coordRecent;

  /// Button: takes a target out of the recent ones
  ///
  /// In en, this message translates to:
  /// **'Forget'**
  String get coordForget;

  /// Where a recent target's position came from: the rig's own list of objects
  ///
  /// In en, this message translates to:
  /// **'Offline index'**
  String get coordOfflineIndex;

  /// A recent target's other names, after where it came from
  ///
  /// In en, this message translates to:
  /// **'also {names}'**
  String coordAlso(String names);

  /// Button: points the sky map at the typed position
  ///
  /// In en, this message translates to:
  /// **'Show on sky'**
  String get coordShowOnSky;

  /// Button: makes an imaging run of the typed position
  ///
  /// In en, this message translates to:
  /// **'Add to plan'**
  String get coordAddToPlan;

  /// Simple Mode button: plans the typed position
  ///
  /// In en, this message translates to:
  /// **'Use as target'**
  String get coordUse;

  /// Plan sheet row: the picked target is framed at this camera angle; {angle} is whole degrees
  ///
  /// In en, this message translates to:
  /// **'Framing {angle}°'**
  String planFraming(String angle);

  /// Plan sheet row: as planFraming, and the frame is not centered on the target
  ///
  /// In en, this message translates to:
  /// **'Framing {angle}° · off center'**
  String planFramingOffCenter(String angle);

  /// Plan sheet button: plans the target centered, at any camera angle
  ///
  /// In en, this message translates to:
  /// **'Clear framing'**
  String get planFramingClear;

  /// Standard's Planning tab: the button that opens the list of the best targets for tonight, and the title of that list. Help texts name it
  ///
  /// In en, this message translates to:
  /// **'Tonight\'s Sky'**
  String get tonightSkyTitle;

  /// Plan sheet button, and a button above the sky in Standard's Planning tab: opens the live readout for turning the camera to the planned angle by hand
  ///
  /// In en, this message translates to:
  /// **'Rotate camera'**
  String get planRotateCamera;

  /// Title of the readout for turning the camera by hand; the full UI shows it in capitals
  ///
  /// In en, this message translates to:
  /// **'Rotate camera by hand'**
  String get rotateTitle;

  /// Closes the readout for turning the camera by hand
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get rotateClose;

  /// Button while one full-resolution frame checks the camera angle
  ///
  /// In en, this message translates to:
  /// **'Checking at 1×1…'**
  String get rotateChecking;

  /// Button while a frame is taken and plate-solved
  ///
  /// In en, this message translates to:
  /// **'Exposing & solving…'**
  String get rotateExposing;

  /// Button: takes one frame to read the camera angle
  ///
  /// In en, this message translates to:
  /// **'Take frame'**
  String get rotateTakeFrame;

  /// Button: stops taking frames
  ///
  /// In en, this message translates to:
  /// **'Stop loop'**
  String get rotateStopLoop;

  /// Button: takes frames one after the other to read the camera angle
  ///
  /// In en, this message translates to:
  /// **'Start loop'**
  String get rotateStartLoop;

  /// Button: the camera is turned; checks the angle with one full-resolution frame
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get rotateDone;

  /// Shown when nothing is framed on the sky map
  ///
  /// In en, this message translates to:
  /// **'Switch on Framing on the sky and put the box on your target — the dial\'s angle is what the camera is measured against.'**
  String get rotateNoFraming;

  /// The planned angle changed after the readout started; whole degrees
  ///
  /// In en, this message translates to:
  /// **'Plan angle changed — this readout measured against {old}°. Start again to measure against {now}°.'**
  String rotateStale(String old, String now);

  /// The typed exposure is out of range
  ///
  /// In en, this message translates to:
  /// **'Exposure must be between 0.01 and 60 seconds.'**
  String get rotateExposureRange;

  /// Stands in for the name of a framed target without one
  ///
  /// In en, this message translates to:
  /// **'Framed target'**
  String get rotateTargetFallback;

  /// In place of the target's name when nothing is framed
  ///
  /// In en, this message translates to:
  /// **'No framing on the sky'**
  String get rotateNoFramingTitle;

  /// Under the target's name: where the planned angle comes from
  ///
  /// In en, this message translates to:
  /// **'Planned framing from the dial'**
  String get rotateFromDial;

  /// Under rotateNoFramingTitle
  ///
  /// In en, this message translates to:
  /// **'Framing is off'**
  String get rotateFramingOff;

  /// Under the planned camera angle, a number of degrees
  ///
  /// In en, this message translates to:
  /// **'planned angle'**
  String get rotatePlannedAngle;

  /// Label of the exposure field
  ///
  /// In en, this message translates to:
  /// **'Exposure'**
  String get rotateExposure;

  /// After the exposure field
  ///
  /// In en, this message translates to:
  /// **'per frame; the solve follows'**
  String get rotatePerFrame;

  /// Choice: frame after frame
  ///
  /// In en, this message translates to:
  /// **'Loop'**
  String get rotateLoop;

  /// Choice: one frame at a time
  ///
  /// In en, this message translates to:
  /// **'Single'**
  String get rotateSingle;

  /// Label of the binning choice
  ///
  /// In en, this message translates to:
  /// **'Binning for the readout'**
  String get rotateBinning;

  /// Choice: the binning Ara picks; {bin} is 1, 2 or 4
  ///
  /// In en, this message translates to:
  /// **'Auto ({bin}×)'**
  String rotateBinAuto(String bin);

  /// Full UI: how to turn the camera by hand, before the first frame
  ///
  /// In en, this message translates to:
  /// **'Point the mount at the target first (GoTo on the sky), loosen the camera, then take a frame. Each solve shows how far to turn and draws where the camera really points on the sky.'**
  String get rotateIntro;

  /// Simple Mode: how to turn the camera by hand, before the first frame; 'Start loop' is the button rotateStartLoop
  ///
  /// In en, this message translates to:
  /// **'Point the telescope at any clear patch of stars away from the pole, loosen the camera, then press Start loop. Ara only reads the angle: it never moves the mount. Each frame shows how far to turn.'**
  String get rotateIntroSimple;

  /// After the number of degrees left to turn; the placeholders are angles with their degree sign
  ///
  /// In en, this message translates to:
  /// **'to go · target {target} · solved {solved} · ±{tolerance}'**
  String rotateToGo(String target, String solved, String tolerance);

  /// Under the picture, when the angle matches; {frame} is its number, e.g. '3 (2×2)'
  ///
  /// In en, this message translates to:
  /// **'Frame {frame} · the arrow is north in this picture; turn the camera until the picture\'s edges line up with the green rectangle. On the sky, the amber scope box shows where the camera points right now beside the planned framing.'**
  String rotateFrameNoteMatch(String frame);

  /// Under the picture, when the angle is off; {frame} is its number, e.g. '3 (2×2)'
  ///
  /// In en, this message translates to:
  /// **'Frame {frame} · the arrow is north in this picture; turn the camera until the picture\'s edges line up with the amber rectangle. On the sky, the amber scope box shows where the camera points right now beside the planned framing.'**
  String rotateFrameNoteOff(String frame);

  /// The number of the frame that checked the angle at full resolution
  ///
  /// In en, this message translates to:
  /// **'{frame} (1×1 check)'**
  String rotateFrameCheck(String frame);

  /// Written small on the picture while turning the camera by hand: its edges line up with the planned framing
  ///
  /// In en, this message translates to:
  /// **'framing matches'**
  String get rotateOverlayMatch;

  /// Written small on the picture while turning the camera by hand, beside the rectangle of the planned framing
  ///
  /// In en, this message translates to:
  /// **'planned framing · {angle}°'**
  String rotateOverlayPlanned(String angle);

  /// Readout for turning the camera: what happens now
  ///
  /// In en, this message translates to:
  /// **'Checking at full resolution'**
  String get rotateHintChecking;

  /// Under rotateHintChecking
  ///
  /// In en, this message translates to:
  /// **'One 1×1 frame at the full plate-solve exposure — hold the camera still.'**
  String get rotateHintCheckingDetail;

  /// Readout: the camera is at the planned angle
  ///
  /// In en, this message translates to:
  /// **'Framing approved'**
  String get rotateHintApproved;

  /// Under rotateHintApproved
  ///
  /// In en, this message translates to:
  /// **'The full-resolution solve reads {angle}°, within ±{tolerance}° of the plan. Tighten the camera — you are done.'**
  String rotateHintApprovedDetail(String angle, String tolerance);

  /// Readout: the check found the camera off the planned angle
  ///
  /// In en, this message translates to:
  /// **'Not quite'**
  String get rotateHintNotQuite;

  /// Under rotateHintNotQuite; 'Done' is the button rotateDone
  ///
  /// In en, this message translates to:
  /// **'At full resolution the camera is {angle}° off the plan. Keep adjusting, then press Done again.'**
  String rotateHintNotQuiteDetail(String angle);

  /// Readout: the camera stopped answering
  ///
  /// In en, this message translates to:
  /// **'Camera unavailable'**
  String get rotateHintNoCamera;

  /// Under rotateHintNoCamera
  ///
  /// In en, this message translates to:
  /// **'The camera stopped responding. Check its USB cable and power, then try again.'**
  String get rotateHintNoCameraDetail;

  /// Readout: the frame could not be plate-solved
  ///
  /// In en, this message translates to:
  /// **'No solve'**
  String get rotateHintNoSolve;

  /// Under rotateHintNoSolve
  ///
  /// In en, this message translates to:
  /// **'The field would not solve. Check the sky and the exposure, then try again.'**
  String get rotateHintNoSolveDetail;

  /// Under rotateHintNoSolve while the loop goes on: the advice of an earlier frame is old; count is 2 or more
  ///
  /// In en, this message translates to:
  /// **'{count} frames in a row did not solve. Hold the camera still until one does, and check the sky and the exposure.'**
  String rotateHintUnsolvedDetail(int count);

  /// Readout: waiting for the first frame
  ///
  /// In en, this message translates to:
  /// **'Solving'**
  String get rotateHintSolving;

  /// Under rotateHintSolving
  ///
  /// In en, this message translates to:
  /// **'The first frame is on its way.'**
  String get rotateHintSolvingDetail;

  /// Readout: the camera is at the planned angle, before the check
  ///
  /// In en, this message translates to:
  /// **'On target'**
  String get rotateHintOnTarget;

  /// Under rotateHintOnTarget
  ///
  /// In en, this message translates to:
  /// **'Tighten the camera here — the framing matches the plan.'**
  String get rotateHintOnTargetDetail;

  /// Readout: turn the camera a little to see which way is right
  ///
  /// In en, this message translates to:
  /// **'Make a move'**
  String get rotateHintMove;

  /// Under rotateHintMove; {angle} has its degree sign
  ///
  /// In en, this message translates to:
  /// **'Turn the camera about {angle} either way, then watch which way the number goes.'**
  String rotateHintMoveDetail(String angle);

  /// Readout: the last turn went the wrong way or too far
  ///
  /// In en, this message translates to:
  /// **'Go back'**
  String get rotateHintBack;

  /// Under rotateHintBack, when the turn went too far
  ///
  /// In en, this message translates to:
  /// **'You went past it — back the other way, about {angle}.'**
  String rotateHintPastDetail(String angle);

  /// Under rotateHintBack, when the turn went the wrong way
  ///
  /// In en, this message translates to:
  /// **'The other way from your last turn — about {angle}.'**
  String rotateHintWrongWayDetail(String angle);

  /// Readout: the last turn was the right way
  ///
  /// In en, this message translates to:
  /// **'Keep going'**
  String get rotateHintKeep;

  /// Under rotateHintKeep
  ///
  /// In en, this message translates to:
  /// **'Same way you just turned — about {angle} more.'**
  String rotateHintKeepDetail(String angle);

  /// Plan sheet hint when no target is picked
  ///
  /// In en, this message translates to:
  /// **'Search, or pick in the sky.'**
  String get planSearchOrPick;

  /// Plan sheet button: pick the target in the planetarium
  ///
  /// In en, this message translates to:
  /// **'Pick in Sky'**
  String get planPickInSky;

  /// Plan sheet row tile label: sub-exposure length
  ///
  /// In en, this message translates to:
  /// **'Exposure'**
  String get planExposure;

  /// Exposure option marked as the suggested length; exposure is e.g. 2 min
  ///
  /// In en, this message translates to:
  /// **'{exposure} · suggested'**
  String planExposureSuggested(String exposure);

  /// Plan sheet row tile label: frame count; Night done row label for an unfiltered row
  ///
  /// In en, this message translates to:
  /// **'Frames'**
  String get planFrames;

  /// Plan sheet line with the suggested sub lengths, e.g. L 2 min · GB 3 min
  ///
  /// In en, this message translates to:
  /// **'Suggested: {hint}'**
  String planSuggested(String hint);

  /// Plan sheet button: apply all suggested sub lengths
  ///
  /// In en, this message translates to:
  /// **'Use all'**
  String get planUseAll;

  /// A line about sub lengths on a plan, with the filters it is about in front, e.g. "L, R, G: 30 s is Ara's shortest sub, and your sky needs less."
  ///
  /// In en, this message translates to:
  /// **'{filters}: {note}'**
  String subNoteFor(String filters, String note);

  /// On a plan: the recommended exposure of one frame was under Ara's own lower limit (30 s), so the limit is used. A sub is one exposure of many.
  ///
  /// In en, this message translates to:
  /// **'{sub} is Ara\'s shortest sub, and your sky needs less.'**
  String subNoteShortest(String sub);

  /// On a plan: the recommended exposure of one frame was over Ara's own upper limit (10 min), so the limit is used
  ///
  /// In en, this message translates to:
  /// **'{sub} is Ara\'s longest sub, and a longer one would have less noise.'**
  String subNoteLongest(String sub);

  /// On a plan: the sky is so bright that a frame of Ara's shortest usual length would be overexposed, so a shorter one is used
  ///
  /// In en, this message translates to:
  /// **'{sub}, because longer subs overexpose under your bright sky.'**
  String subNoteBrightSky(String sub);

  /// On a plan: no exposure length can be recommended because the aperture, the focal length or the pixel size is not set
  ///
  /// In en, this message translates to:
  /// **'{sub} is your default exposure. Set your telescope and camera in Settings to get a recommended length.'**
  String subNoteDefaultOptics(String sub);

  /// On a plan: no exposure length can be recommended because the site or the telescope and camera settings have not come from the rig
  ///
  /// In en, this message translates to:
  /// **'{sub} is your default exposure: the settings are not loaded from the rig.'**
  String subNoteDefaultNotLoaded(String sub);

  /// On a plan: no exposure length can be recommended for the filters named in front of this line, because the filter set in Settings does not have them
  ///
  /// In en, this message translates to:
  /// **'{sub} is your default exposure: {count, plural, =1{this filter is} other{these filters are}} not in your filter set.'**
  String subNoteDefaultFilter(int count, String sub);

  /// On a plan: the exposure of one frame is under the useful range for this filter and sky
  ///
  /// In en, this message translates to:
  /// **'{sub} is short for this sky and adds noise.'**
  String subNoteShort(String sub);

  /// On a plan: the exposure of one frame is over the useful range for this filter and sky
  ///
  /// In en, this message translates to:
  /// **'{sub} is long for this sky and can overexpose.'**
  String subNoteLong(String sub);

  /// Plan on a phone held sideways, a warning in the foot where there is no room for subNoteShort
  ///
  /// In en, this message translates to:
  /// **'Subs too short'**
  String get subFootShort;

  /// Plan on a phone held sideways, a warning in the foot where there is no room for subNoteLong
  ///
  /// In en, this message translates to:
  /// **'Subs too long'**
  String get subFootLong;

  /// Plan held sideways, in the foot where there is no room for subNoteDefaultOptics: the default exposure is used, because the telescope's numbers or the pixel size are not set
  ///
  /// In en, this message translates to:
  /// **'Default exposure: optics not set'**
  String get subFootDefaultOptics;

  /// Plan held sideways, in the foot where there is no room for subNoteDefaultNotLoaded
  ///
  /// In en, this message translates to:
  /// **'Default exposure: settings not loaded'**
  String get subFootDefaultNotLoaded;

  /// Plan held sideways, in the foot where there is no room for subNoteDefaultFilter
  ///
  /// In en, this message translates to:
  /// **'Default exposure: unknown filter'**
  String get subFootDefaultFilter;

  /// Plan held sideways, in the foot where there is no room for subNoteShortest, subNoteLongest or subNoteBrightSky: a limit changed the recommended exposure of one frame
  ///
  /// In en, this message translates to:
  /// **'Sub length limited'**
  String get subFootLimit;

  /// On a plan: the exposure lengths Ara suggests are worked out with the read noise of a typical camera, because the user has not entered that of their own
  ///
  /// In en, this message translates to:
  /// **'Suggested lengths are for a typical camera. Set your camera\'s read noise in Settings for better ones.'**
  String get subNoteTypicalCamera;

  /// Plan held sideways, in the foot where there is no room for subNoteTypicalCamera
  ///
  /// In en, this message translates to:
  /// **'Typical camera: read noise not set'**
  String get subFootTypical;

  /// Full UI, Run tab: button beside a line about a sub outside the useful range; selects that step in the sequence
  ///
  /// In en, this message translates to:
  /// **'Show'**
  String get subNoteShow;

  /// Plan sheet: total frames in the plan; progress panel frame count
  ///
  /// In en, this message translates to:
  /// **'{count, plural, other{{count} frames}}'**
  String planFrameCount(int count);

  /// Plan sheet warning: polar alignment not done tonight
  ///
  /// In en, this message translates to:
  /// **'Not polar aligned tonight'**
  String get planNotPolarAligned;

  /// Plan sheet: the run starts right away
  ///
  /// In en, this message translates to:
  /// **'Starts now'**
  String get planStartsNow;

  /// Plan sheet: the run waits for dark (HH:MM)
  ///
  /// In en, this message translates to:
  /// **'Starts at dark ({time})'**
  String planStartsAtDark(String time);

  /// Plan sheet: imaging stops at dawn (HH:MM, the site's twilight definition); on a night without full dark it names the lighter dawn
  ///
  /// In en, this message translates to:
  /// **'Stops at {dawn, select, nautical{nautical dawn} civil{civil dawn} other{dawn}} · {time}'**
  String planStopsAtDawn(String dawn, String time);

  /// Plan sheet and run dialog, after nightNoFullDark or nightAlwaysDark: nothing ends the plan at dawn
  ///
  /// In en, this message translates to:
  /// **'No dawn stop'**
  String get planNoDawnStop;

  /// Plan, run dialog, Monitor and the target lists: the sun does not go below the site's twilight line this night
  ///
  /// In en, this message translates to:
  /// **'It does not get fully dark tonight'**
  String get nightNoFullDark;

  /// Plan, run dialog and Monitor: polar night, no dawn comes
  ///
  /// In en, this message translates to:
  /// **'It stays dark all day'**
  String get nightAlwaysDark;

  /// Plan square caption on the queue's last target: the mount parks once the queue ends. One short word: the square has 60 px for it at 11.5 px
  ///
  /// In en, this message translates to:
  /// **'Parks'**
  String get planSquareParks;

  /// A start hour of the next day, after this night. It takes the place of {time} in planStartsAt, planStartAt and planTapShutterAt: 'Starts at 20:00 tomorrow'
  ///
  /// In en, this message translates to:
  /// **'{time} tomorrow'**
  String planTimeTomorrow(String time);

  /// Plan my night, above its suggestion: the person pressed Add on a suggestion whose first slot was over, so Ara made a new one and added nothing
  ///
  /// In en, this message translates to:
  /// **'The time of that suggestion has passed. This is a new one. Nothing was added yet.'**
  String get nightPlanRenewed;

  /// Plan my night, above its suggestion: the hours From and To are over for tonight, so the plan is for the next day
  ///
  /// In en, this message translates to:
  /// **'This window is tomorrow.'**
  String get nightPlanTomorrow;

  /// Plan sheet: the run starts at a picked time (HH:MM)
  ///
  /// In en, this message translates to:
  /// **'Starts at {time}'**
  String planStartsAt(String time);

  /// Plan sheet button: choose a start time
  ///
  /// In en, this message translates to:
  /// **'Pick a time'**
  String get planPickATime;

  /// Plan sheet button: leave the edit without saving
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get planCancel;

  /// Plan sheet save button while saving
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get planSaving;

  /// Message: another device took the target being edited off the list of the night, so the edit closed
  ///
  /// In en, this message translates to:
  /// **'{name} is no longer on the list'**
  String planEditedTargetGone(String name);

  /// Plan sheet button: save the edited target
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get planSave;

  /// Plan sheet confirmation after adding a target to the queue
  ///
  /// In en, this message translates to:
  /// **'{name} added · {count} in the queue'**
  String planTargetAdded(String name, int count);

  /// Plan sheet button: queue the picked target
  ///
  /// In en, this message translates to:
  /// **'Add to queue'**
  String get planAddToQueue;

  /// Plan sheet start button while starting
  ///
  /// In en, this message translates to:
  /// **'Starting…'**
  String get planStarting;

  /// Plan sheet start button with a scheduled start (HH:MM)
  ///
  /// In en, this message translates to:
  /// **'Start at {time}'**
  String planStartAt(String time);

  /// Plan sheet start button when a queue exists: start this target now
  ///
  /// In en, this message translates to:
  /// **'Start now'**
  String get planStartNow;

  /// Plan sheet start button when a queue exists and the hour of dark is not known yet
  ///
  /// In en, this message translates to:
  /// **'Start at dark'**
  String get planStartAtDark;

  /// Simple Mode: Emergency Stop was pressed on this device while the plan was being started
  ///
  /// In en, this message translates to:
  /// **'Not started: Emergency Stop was pressed. Check the mount, then start again.'**
  String get planStoppedMeanwhile;

  /// Plan sheet start button: create the plan and start it
  ///
  /// In en, this message translates to:
  /// **'Create and start'**
  String get planCreateAndStart;

  /// Message after a target is removed from the queue
  ///
  /// In en, this message translates to:
  /// **'{name} removed'**
  String planTargetRemoved(String name);

  /// Message action: put the removed target back
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get planUndo;

  /// Screen-reader label of a queue row's drag handle
  ///
  /// In en, this message translates to:
  /// **'Move {name}'**
  String planMoveTarget(String name);

  /// Tooltip of a queue row's remove button
  ///
  /// In en, this message translates to:
  /// **'Remove {name} from the queue'**
  String planRemoveFromQueue(String name);

  /// Shown behind a queue row swiped to remove it
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get planRemove;

  /// Queue caption (uppercase): target count and total time, e.g. 6 h 20 min
  ///
  /// In en, this message translates to:
  /// **'QUEUE · {count} {count, plural, =1{target} other{targets}} · {duration}'**
  String planQueueHeader(int count, String duration);

  /// Button under a run error: open storage settings
  ///
  /// In en, this message translates to:
  /// **'Open Storage'**
  String get planOpenStorage;

  /// Night done heading after the run ends
  ///
  /// In en, this message translates to:
  /// **'Night done'**
  String get planNightDone;

  /// Night done summary, lowercase: dawn ended the run before its frames ran out
  ///
  /// In en, this message translates to:
  /// **'stopped at dawn'**
  String get planStoppedAtDawn;

  /// Night done summary, lowercase: the run was stopped
  ///
  /// In en, this message translates to:
  /// **'stopped'**
  String get planStopped;

  /// Night done summary, lowercase: the run failed
  ///
  /// In en, this message translates to:
  /// **'failed'**
  String get planFailed;

  /// Night done and the Plan error pill: a step of the run failed (a go-to refused, say), so part of the plan did not run. The daemon's reason follows on its own line.
  ///
  /// In en, this message translates to:
  /// **'Something failed, so not all of the plan ran.'**
  String get planSomeStepsFailed;

  /// The Plan error pill and Monitor's top line: the plan gave up before its first step, because the run before it did not let go of the gear in time. The daemon's reason follows on its own line; the list stays and can be started again.
  ///
  /// In en, this message translates to:
  /// **'The rig was not free in time, so the plan did not start.'**
  String get planNeverBegan;

  /// Night done: the step where the run stopped
  ///
  /// In en, this message translates to:
  /// **'Stopped at: {step}'**
  String planStoppedAt(String step);

  /// Night done button: start a new plan
  ///
  /// In en, this message translates to:
  /// **'New plan'**
  String get planNewPlan;

  /// Progress panel caption (uppercase) with the target name
  ///
  /// In en, this message translates to:
  /// **'IMAGING {name}'**
  String planImagingTarget(String name);

  /// Progress panel: a panic stop paused the run
  ///
  /// In en, this message translates to:
  /// **'Mount stopped'**
  String get planMountStopped;

  /// Progress panel: when the queue ends (HH:MM) and the time left, e.g. 1 h 5 min
  ///
  /// In en, this message translates to:
  /// **'Ends {time} · {duration} left'**
  String planEndsLeft(String time, String duration);

  /// Progress panel hint while paused
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to resume and re-center.'**
  String get planHintResume;

  /// Progress panel button while paused
  ///
  /// In en, this message translates to:
  /// **'Resume without re-centering'**
  String get planResumeWithoutRecenter;

  /// Progress panel button while paused: resume after re-centering and refocusing
  ///
  /// In en, this message translates to:
  /// **'Re-center and refocus'**
  String get planRecenterAndRefocus;

  /// Progress panel hint while imaging
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to pause now.'**
  String get planHintPause;

  /// Plan's panel button while a plan runs: asks in place before it stops the plan (the shutter pauses; a 2 s hold is Emergency Stop)
  ///
  /// In en, this message translates to:
  /// **'Stop plan…'**
  String get planStopPlan;

  /// Plan's panel: the in-place question after Stop plan…; count is every frame the run took, across all its targets
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{Stop the plan? The mount keeps tracking.} =1{Stop the plan? The 1 frame taken is kept; the mount keeps tracking.} other{Stop the plan? The {count} frames taken are kept; the mount keeps tracking.}}'**
  String planStopPlanAsk(int count);

  /// Plan's panel: confirms stopping the plan (not an Emergency Stop)
  ///
  /// In en, this message translates to:
  /// **'Stop plan'**
  String get planStopPlanConfirm;

  /// Button while a plan runs, in Plan's panel (asks in place first) and on the Sequence tab: ends the target being imaged and goes on with the next entry
  ///
  /// In en, this message translates to:
  /// **'Skip this target'**
  String get planSkipTarget;

  /// Plan's panel: the in-place question after Skip this target
  ///
  /// In en, this message translates to:
  /// **'Skip {name}? Its frames so far are kept. The plan goes on with the next target, or ends if this is the last.'**
  String planSkipTargetAsk(String name);

  /// Plan's panel: confirms skipping the target
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get planSkipTargetConfirm;

  /// The action in a could-not message, e.g. Could not skip the target
  ///
  /// In en, this message translates to:
  /// **'skip the target'**
  String get planActionSkipTarget;

  /// Skip this target, refused: the software on the rig is from before it. The whole message; nothing was skipped or resumed
  ///
  /// In en, this message translates to:
  /// **'This rig cannot skip a whole target yet. Update the rig.'**
  String get skipTargetUnsupported;

  /// Plan's panel after a mount stop: takes one 2 s picture and solves it, to show where the mount points. Nothing moves
  ///
  /// In en, this message translates to:
  /// **'Verify position'**
  String get planVerifyPosition;

  /// Plan's panel: Verify position is at work (the picture, then the solve)
  ///
  /// In en, this message translates to:
  /// **'Taking a 2 s picture…'**
  String get planVerifyingPosition;

  /// Position check after a mount stop (both looks): where the picture says the telescope points, e.g. RA 9.93h, Dec +69.07°
  ///
  /// In en, this message translates to:
  /// **'Image solved: {position}'**
  String verifySolved(String position);

  /// Position check after a mount stop: the plate solve failed
  ///
  /// In en, this message translates to:
  /// **'Image did not solve.'**
  String get verifyNotSolved;

  /// Position check after a mount stop: where the mount says it points
  ///
  /// In en, this message translates to:
  /// **'Mount reports: {position}'**
  String verifyMountReports(String position);

  /// Position check after a mount stop: where the interrupted slew was going
  ///
  /// In en, this message translates to:
  /// **'Slew was aimed at: {position}'**
  String verifyAimedAt(String position);

  /// Position check after a mount stop: a position and how far the picture is from it, e.g. 30.0′
  ///
  /// In en, this message translates to:
  /// **'{position} ({amount} off)'**
  String verifyOffset(String position, String amount);

  /// Position check after a mount stop: stands for a position the rig did not give
  ///
  /// In en, this message translates to:
  /// **'unknown'**
  String get verifyUnknown;

  /// Plan's panel: answers the stop question with no stop
  ///
  /// In en, this message translates to:
  /// **'Keep imaging'**
  String get planKeepImaging;

  /// Progress panel button: queue another target
  ///
  /// In en, this message translates to:
  /// **'Add target'**
  String get planAddTarget;

  /// Search suggestion: the object's magnitude, e.g. mag 8.4
  ///
  /// In en, this message translates to:
  /// **'mag {value}'**
  String planMagnitude(String value);

  /// Plan sheet: Add to queue on a target the queue already holds
  ///
  /// In en, this message translates to:
  /// **'{name} is already in the queue.'**
  String planAlreadyQueued(String name);

  /// Plan sheet / Preflight: Add to queue got no answer from the rig (saved nothing); shown as a pill
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach the rig. Check the connection and try again.'**
  String get planRigUnreachable;

  /// Simple Mode queue, after Couldn't: Add to queue failed
  ///
  /// In en, this message translates to:
  /// **'create the plan'**
  String get planActionCreate;

  /// Simple Mode queue, after Couldn't: saving an edited target failed
  ///
  /// In en, this message translates to:
  /// **'save the edit'**
  String get planActionSaveEdit;

  /// Simple Mode queue, after Couldn't: Undo of a removed target failed
  ///
  /// In en, this message translates to:
  /// **'put it back'**
  String get planActionPutBack;

  /// Simple Mode queue, after Couldn't: Undo put the target back, but its end-of-night flats did not get on the rig
  ///
  /// In en, this message translates to:
  /// **'add the end-of-night flats'**
  String get planActionEndFlats;

  /// Simple Mode queue, after Couldn't
  ///
  /// In en, this message translates to:
  /// **'reorder the queue'**
  String get planActionReorder;

  /// Simple Mode queue, after Couldn't
  ///
  /// In en, this message translates to:
  /// **'remove it from the queue'**
  String get planActionRemove;

  /// Simple Mode queue, after Couldn't: writing the start time failed
  ///
  /// In en, this message translates to:
  /// **'schedule the start'**
  String get planActionSchedule;

  /// Simple Mode shutter, after Couldn't
  ///
  /// In en, this message translates to:
  /// **'start imaging'**
  String get planActionStart;

  /// Simple Mode shutter, after Couldn't
  ///
  /// In en, this message translates to:
  /// **'pause'**
  String get planActionPause;

  /// Simple Mode shutter, after Couldn't
  ///
  /// In en, this message translates to:
  /// **'resume'**
  String get planActionResume;

  /// Simple Mode shutter, after Couldn't
  ///
  /// In en, this message translates to:
  /// **'stop the run'**
  String get planActionStop;

  /// Both looks: a target added after the blocks that close the night have started (the rig refused it)
  ///
  /// In en, this message translates to:
  /// **'The run is ending; this target can\'t join it. To image again, stop the run, then start a new plan.'**
  String get planRunEnding;

  /// Message pill: Start (Preflight's last Done) while an edit or reorder of the queue is still on its way
  ///
  /// In en, this message translates to:
  /// **'The queue is still updating on the rig. Try again in a moment.'**
  String get planQueueBusy;

  /// Settings › Rig: the app language row (this device only)
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get shellLanguage;

  /// Settings › Rig language picker: follow the device's language
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get shellLanguageSystem;

  /// Full UI Settings, Language page: the line under the language choice
  ///
  /// In en, this message translates to:
  /// **'System follows this device. Only on this device, until Ara is closed. Much of the Standard look is still in English only.'**
  String get settingsLanguageHint;

  /// Emergency Stop button (Simple Mode bar and full UI status bar): the compact square's label at rest; keep it short (60 px)
  ///
  /// In en, this message translates to:
  /// **'STOP'**
  String get estopCompactStop;

  /// Emergency Stop button (Simple Mode bar and full UI status bar): the compact square's label while held
  ///
  /// In en, this message translates to:
  /// **'HOLD'**
  String get estopCompactHold;

  /// Emergency Stop button (Simple Mode bar and full UI status bar): the compact square's label after one keyboard/screen-reader press; two short lines (60 px)
  ///
  /// In en, this message translates to:
  /// **'PRESS\nAGAIN'**
  String get estopCompactPressAgain;

  /// Emergency Stop button (Simple Mode bar and full UI status bar): label while the stop request is in flight
  ///
  /// In en, this message translates to:
  /// **'Stopping…'**
  String get estopStopping;

  /// Emergency Stop button (Simple Mode bar and full UI status bar): label while the press is held
  ///
  /// In en, this message translates to:
  /// **'Hold to confirm'**
  String get estopHoldToConfirm;

  /// Emergency Stop button (Simple Mode bar and full UI status bar): label after one keyboard/screen-reader press
  ///
  /// In en, this message translates to:
  /// **'Press again'**
  String get estopPressAgain;

  /// Emergency Stop button (Simple Mode bar and full UI status bar): label at rest
  ///
  /// In en, this message translates to:
  /// **'Emergency Stop'**
  String get estopLabel;

  /// Emergency Stop button (Simple Mode bar and full UI status bar): screen-reader announcement after the first press
  ///
  /// In en, this message translates to:
  /// **'Press again within 3 seconds to stop everything'**
  String get estopPressAgainAnnouncement;

  /// Emergency Stop confirm dialog (keyboard/screen reader, full UI): title
  ///
  /// In en, this message translates to:
  /// **'Stop everything now?'**
  String get estopConfirmTitle;

  /// Emergency Stop confirm dialog: what the stop does
  ///
  /// In en, this message translates to:
  /// **'This aborts the running sequence, stops the mount where it is with tracking off, halts the rotator where it is, stops the dome if it is turning and its shutter if it is opening (a shutter that is closing finishes closing, and so does a roof if the mount is parked; if not, the roof stops), stops the focuser and the flat panel cover where they are (one that has no stop finishes its move), aborts the in-flight exposure, stops the guide-camera focus loop, the Bahtinov readout, autofocus and polar alignment, stops guiding, and switches the flat panel light and the camera cooler off. It cannot be undone — the sequence does not resume.'**
  String get estopConfirmBody;

  /// Emergency Stop confirm dialog: cancel button
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get estopCancel;

  /// Emergency Stop confirm dialog: the confirm button
  ///
  /// In en, this message translates to:
  /// **'EMERGENCY STOP'**
  String get estopConfirm;

  /// Emergency Stop message when no rig is connected
  ///
  /// In en, this message translates to:
  /// **'No server connected — nothing to stop.'**
  String get estopNoServer;

  /// Emergency Stop message when the request itself failed; error is a full sentence saying why
  ///
  /// In en, this message translates to:
  /// **'EMERGENCY STOP FAILED — {error} Check your rig manually.'**
  String estopFailed(String error);

  /// Why an Emergency Stop failed (the error in estopFailed): Ara has just started, or planning offline, and only knows the name of its last rig
  ///
  /// In en, this message translates to:
  /// **'The stop did not reach {rig}: Ara is not connected to it.'**
  String estopNotReached(String rig);

  /// Button of an Emergency Stop message when the stop never reached the rig or a step failed: sends one more Emergency Stop
  ///
  /// In en, this message translates to:
  /// **'Send again'**
  String get estopSendAgain;

  /// After 'Emergency Stop' in Simple's status card, and under it on Monitor's top line, while the rig carries the stop out
  ///
  /// In en, this message translates to:
  /// **'Stopping the mount and the camera…'**
  String get estopUnderWay;

  /// Emergency Stop: error message tail after "Couldn't " when the rig can't be reached; lower-case, no period
  ///
  /// In en, this message translates to:
  /// **'reach the rig'**
  String get estopActionReach;

  /// Emergency Stop result when a stop was already in progress
  ///
  /// In en, this message translates to:
  /// **'An emergency stop is already running — no second volley sent.'**
  String get estopAlreadyRunning;

  /// Emergency Stop result, one item of the comma-separated list: running sequences aborted
  ///
  /// In en, this message translates to:
  /// **'{count, plural, other{{count} sequence run(s) aborted}}'**
  String estopRunsAborted(int count);

  /// Emergency Stop result list item
  ///
  /// In en, this message translates to:
  /// **'no sequence was running'**
  String get estopNoSequence;

  /// Emergency Stop result list item
  ///
  /// In en, this message translates to:
  /// **'exposure aborted'**
  String get estopExposureAborted;

  /// Emergency Stop result list item
  ///
  /// In en, this message translates to:
  /// **'guiding stopped'**
  String get estopGuidingStopped;

  /// Emergency Stop result list item
  ///
  /// In en, this message translates to:
  /// **'mount stopped'**
  String get estopMountStopped;

  /// Emergency Stop result list item
  ///
  /// In en, this message translates to:
  /// **'flat panel light off'**
  String get estopFlatPanelOff;

  /// Emergency Stop result list item
  ///
  /// In en, this message translates to:
  /// **'camera cooler off'**
  String get estopCoolerOff;

  /// Emergency Stop result list item
  ///
  /// In en, this message translates to:
  /// **'dome stopped'**
  String get estopDomeStopped;

  /// Part of the summary of an Emergency Stop.
  ///
  /// In en, this message translates to:
  /// **'focuser stopped'**
  String get estopFocuserStopped;

  /// Part of the summary of an Emergency Stop.
  ///
  /// In en, this message translates to:
  /// **'flat panel cover stopped'**
  String get estopFlatCoverStopped;

  /// Emergency Stop result list item: a dome shutter, or a roof over a parked mount, that was closing is not stopped and finishes
  ///
  /// In en, this message translates to:
  /// **'dome shutter still closing'**
  String get estopDomeShutterCloses;

  /// Message after a reconnect: an Emergency Stop that this app missed. It is over, so no alarm rings. time is 24 h, with the day when it is not today
  ///
  /// In en, this message translates to:
  /// **'Emergency Stop, {time}: pressed while this app had no link to the rig.'**
  String estopMissed(String time);

  /// Emergency Stop result; parts is the comma-separated list of what each step did
  ///
  /// In en, this message translates to:
  /// **'Emergency stop executed: {parts}.'**
  String estopSummary(String parts);

  /// Emergency Stop result when a step failed; failures is the semicolon-separated list
  ///
  /// In en, this message translates to:
  /// **'CHECK THE RIG: {failures}.'**
  String estopCheckRig(String failures);

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'SEQUENCE ABORT FAILED (the run may still be executing)'**
  String get estopFailAbortRuns;

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'EXPOSURE ABORT FAILED'**
  String get estopFailAbortExposure;

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'GUIDING MAY STILL BE ACTIVE (stop failed)'**
  String get estopFailStopGuiding;

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'MOUNT STOP FAILED — verify it manually'**
  String get estopFailStopMount;

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'ROTATOR HALT FAILED — it may still be turning'**
  String get estopFailRotator;

  /// A failed step of an Emergency Stop.
  ///
  /// In en, this message translates to:
  /// **'FOCUSER STOP FAILED — it may still be moving'**
  String get estopFailFocuser;

  /// A failed step of an Emergency Stop.
  ///
  /// In en, this message translates to:
  /// **'FLAT PANEL COVER STOP FAILED — it may still be moving'**
  String get estopFailFlatCover;

  /// Emergency Stop failed step: the dome was turning or its shutter was opening
  ///
  /// In en, this message translates to:
  /// **'DOME STOP FAILED — it may still be moving'**
  String get estopFailDome;

  /// Emergency Stop failed step: the dome turned while its shutter closed, both were stopped, and the close that was sent again did not work
  ///
  /// In en, this message translates to:
  /// **'DOME SHUTTER DID NOT START TO CLOSE AGAIN — it may be open'**
  String get estopFailDomeShutterClose;

  /// Emergency Stop failed step: the dome's shutter could not be read
  ///
  /// In en, this message translates to:
  /// **'DOME SHUTTER MAY BE OPEN (the dome does not say)'**
  String get estopFailDomeShutterUnknown;

  /// Emergency Stop: a roof that was closing was stopped, because it could hit a mount that is not known to be parked. It stays open until a person closes it.
  ///
  /// In en, this message translates to:
  /// **'ROOF STOPPED PART WAY: the mount may not be parked. Close the roof when the telescope is clear'**
  String get estopFailRoofLeftOpen;

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'FLAT PANEL LIGHT-OFF FAILED'**
  String get estopFailFlatPanel;

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'CAMERA COOLER STILL ON (switching it off failed)'**
  String get estopFailCooler;

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'GUIDE-CAMERA FOCUS LOOP MAY STILL BE RUNNING (stop failed)'**
  String get estopFailGuideFocus;

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'BAHTINOV READOUT MAY STILL BE RUNNING (stop failed)'**
  String get estopFailBahtinov;

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'AUTOFOCUS MAY STILL BE RUNNING (cancel failed)'**
  String get estopFailAutofocus;

  /// Emergency Stop failed step
  ///
  /// In en, this message translates to:
  /// **'POLAR ALIGNMENT MAY STILL BE RUNNING (stop failed)'**
  String get estopFailPolarAlign;

  /// Emergency Stop failed step the app has no wording for; step is the daemon's token
  ///
  /// In en, this message translates to:
  /// **'{step} FAILED'**
  String estopFailOther(String step);

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): headline after a run
  ///
  /// In en, this message translates to:
  /// **'In focus'**
  String get focusCardInFocus;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): headline after a run, with the final HFR
  ///
  /// In en, this message translates to:
  /// **'In focus · HFR {hfr}'**
  String focusCardInFocusHfr(String hfr);

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): headline after a failed run
  ///
  /// In en, this message translates to:
  /// **'Autofocus failed'**
  String get focusCardFailed;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): headline/phase after a cancelled run
  ///
  /// In en, this message translates to:
  /// **'Canceled'**
  String get focusCardCancelled;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): headline before any run
  ///
  /// In en, this message translates to:
  /// **'Not focused yet'**
  String get focusCardNotFocused;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): failure banner when the daemon gave no reason
  ///
  /// In en, this message translates to:
  /// **'Autofocus failed — see Support → Logs'**
  String get focusCardFailedSeeLogs;

  /// Standard, Focuser page: the Run autofocus button while a run goes on
  ///
  /// In en, this message translates to:
  /// **'Autofocusing…'**
  String get focuserAutofocusing;

  /// Standard, Focuser page: the Run autofocus button while a run goes on; frames taken of all frames
  ///
  /// In en, this message translates to:
  /// **'Autofocusing… ({done}/{total})'**
  String focuserAutofocusingAt(int done, int total);

  /// Standard, Focuser page: under Run autofocus
  ///
  /// In en, this message translates to:
  /// **'Lost contact with the server while autofocusing — autofocus may still be running. Check the Focuser panel.'**
  String get focuserAutofocusLostContact;

  /// Standard, Focuser page: under Run autofocus
  ///
  /// In en, this message translates to:
  /// **'Lost track of the sweep — the server may have restarted mid-autofocus. Check the focuser position before imaging.'**
  String get focuserAutofocusLostTrack;

  /// Standard, Focuser page: under Run autofocus
  ///
  /// In en, this message translates to:
  /// **'Autofocus complete — focuser is at the fitted best position.'**
  String get focuserAutofocusComplete;

  /// Standard, Focuser page: under Run autofocus, for an end the app does not know
  ///
  /// In en, this message translates to:
  /// **'Autofocus finished.'**
  String get focuserAutofocusFinished;

  /// Standard, Focuser page: under the greyed Run autofocus
  ///
  /// In en, this message translates to:
  /// **'Connect a focuser to run autofocus.'**
  String get focuserAutofocusConnect;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): failure banner tail; position is the focuser step
  ///
  /// In en, this message translates to:
  /// **'The focuser is back at {position}.'**
  String focusCardBackAt(String position);

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase while Smart Focus runs
  ///
  /// In en, this message translates to:
  /// **'Smart Focus — shot {shot} of {total}'**
  String focusCardSmart(String shot, String total);

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase
  ///
  /// In en, this message translates to:
  /// **'Finding rough focus…'**
  String get focusCardCoarse;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase during the V-curve sweep
  ///
  /// In en, this message translates to:
  /// **'Sweeping — probe {done} of {total}'**
  String focusCardSweeping(String done, String total);

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): after the sweep phase when it is not the first sweep
  ///
  /// In en, this message translates to:
  /// **'(pass {pass})'**
  String focusCardPass(String pass);

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase
  ///
  /// In en, this message translates to:
  /// **'Fitting the curve…'**
  String get focusCardFitting;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase
  ///
  /// In en, this message translates to:
  /// **'Moving to best focus…'**
  String get focusCardMoving;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase
  ///
  /// In en, this message translates to:
  /// **'Confirming focus…'**
  String get focusCardConfirming;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase
  ///
  /// In en, this message translates to:
  /// **'Measuring focuser backlash…'**
  String get focusCardBacklash;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase the app has no wording for
  ///
  /// In en, this message translates to:
  /// **'Autofocus running…'**
  String get focusCardRunning;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase line after a run; position is the focuser step
  ///
  /// In en, this message translates to:
  /// **'In focus at {position}'**
  String focusCardInFocusAt(String position);

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): after the In focus phase line; duration like 2m 00s
  ///
  /// In en, this message translates to:
  /// **'in {duration}'**
  String focusCardTook(String duration);

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase line after a failed run; reason is the daemon's text
  ///
  /// In en, this message translates to:
  /// **'Failed: {reason}'**
  String focusCardFailedReason(String reason);

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): failed phase line when the daemon gave no reason
  ///
  /// In en, this message translates to:
  /// **'see Support → Logs'**
  String get focusCardSeeLogs;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): after a failed/cancelled phase line, following a dash
  ///
  /// In en, this message translates to:
  /// **'focuser restored to {position}'**
  String focusCardRestoredPosition(String position);

  /// Autofocus running, no camera picture yet; shown where the picture will be
  ///
  /// In en, this message translates to:
  /// **'The first picture appears here.'**
  String get focusFrameWaiting;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): phase line before any run
  ///
  /// In en, this message translates to:
  /// **'No autofocus yet this session.'**
  String get focusCardNoRunYet;

  /// Filter picker (Simple Mode camera window and full UI): field label
  ///
  /// In en, this message translates to:
  /// **'Filter'**
  String get filterDropdownLabel;

  /// Filter picker: message when the wheel never moved
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t change the filter - the wheel didn\'t start moving.'**
  String get filterDropdownDidntMove;

  /// Filter picker: the picked name matches no slot on the wheel
  ///
  /// In en, this message translates to:
  /// **'Filter \'{name}\' isn\'t a slot on the connected wheel.'**
  String filterDropdownNotASlot(String name);

  /// Filter picker: the rig is busy with another action
  ///
  /// In en, this message translates to:
  /// **'Another action is still in progress.'**
  String get filterDropdownBusy;

  /// Filter picker: error message tail after "Couldn't "; lower-case, no period
  ///
  /// In en, this message translates to:
  /// **'change the filter'**
  String get filterDropdownActionChange;

  /// Polar align (Simple Mode panel and full UI): an axis within tolerance
  ///
  /// In en, this message translates to:
  /// **'On target'**
  String get polarHintOnTarget;

  /// Polar align (Simple Mode panel and full UI): altitude bolt direction
  ///
  /// In en, this message translates to:
  /// **'Lower'**
  String get polarHintLower;

  /// Polar align (Simple Mode panel and full UI): altitude bolt direction
  ///
  /// In en, this message translates to:
  /// **'Raise'**
  String get polarHintRaise;

  /// Polar align (Simple Mode panel and full UI): azimuth bolt direction
  ///
  /// In en, this message translates to:
  /// **'Move west'**
  String get polarHintMoveWest;

  /// Polar align (Simple Mode panel and full UI): azimuth bolt direction
  ///
  /// In en, this message translates to:
  /// **'Move east'**
  String get polarHintMoveEast;

  /// Polar align (Simple Mode panel and full UI) full UI: warning after an altitude bolt turn made the error worse
  ///
  /// In en, this message translates to:
  /// **'Altitude got worse after that turn — the altitude bolt moves the axis the other way on this mount. Turn it back past where you started.'**
  String get polarHintAltitudeWorse;

  /// Polar align (Simple Mode panel and full UI) full UI: warning after an azimuth bolt turn made the error worse
  ///
  /// In en, this message translates to:
  /// **'Azimuth got worse after that turn — the azimuth bolt moves the axis the other way on this mount. Turn it back past where you started.'**
  String get polarHintAzimuthWorse;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Not guiding'**
  String get guiderStateNotGuiding;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Looping'**
  String get guiderStateLooping;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Star selected'**
  String get guiderStateStarSelected;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Calibrating'**
  String get guiderStateCalibrating;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Guiding'**
  String get guiderStateGuiding;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Settling'**
  String get guiderStateSettling;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get guiderStatePaused;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Star lost'**
  String get guiderStateStarLost;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Dithering'**
  String get guiderStateDithering;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Guiding Assistant'**
  String get guiderStateAssistant;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Unknown'**
  String get guiderStateUnknown;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab)
  ///
  /// In en, this message translates to:
  /// **'Not connected'**
  String get guiderStateNotConnected;

  /// Guider state in place of the phase while the guider has no camera; short
  ///
  /// In en, this message translates to:
  /// **'Guide camera disconnected'**
  String get guiderStateCameraGone;

  /// Guider without its guide camera (Simple and Standard): AlpacaBridge does not see the camera; what happens next can follow (guideCameraLostGoesOn, guideCameraLostLiveViewWaits, guideCameraLostGuidingEnded)
  ///
  /// In en, this message translates to:
  /// **'The guide camera is disconnected. Check its USB cable and its power.'**
  String get guideCameraLostNotConnected;

  /// Guider without its guide camera (Simple and Standard): its pictures failed; what happens next can follow (guideCameraLostGoesOn, guideCameraLostLiveViewWaits, guideCameraLostGuidingEnded)
  ///
  /// In en, this message translates to:
  /// **'The guide camera stopped sending pictures. Check its USB cable and its power.'**
  String get guideCameraLostNoPictures;

  /// Guider without its guide camera (Simple and Standard): its server did not answer; what happens next can follow (guideCameraLostGoesOn, guideCameraLostLiveViewWaits, guideCameraLostGuidingEnded)
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge did not answer, so the guide camera was lost.'**
  String get guideCameraLostBridgeSilent;

  /// Guider without its guide camera (Simple and Standard): several drops in a minute; what happens next can follow (guideCameraLostGoesOn, guideCameraLostLiveViewWaits, guideCameraLostGuidingEnded)
  ///
  /// In en, this message translates to:
  /// **'The guide camera disconnects again and again. Check its USB cable, the hub and the power.'**
  String get guideCameraLostKeepsDropping;

  /// Guider without its guide camera (Simple and Standard): no known reason; what happens next can follow (guideCameraLostGoesOn, guideCameraLostLiveViewWaits, guideCameraLostGuidingEnded)
  ///
  /// In en, this message translates to:
  /// **'The guide camera is disconnected.'**
  String get guideCameraLostUnknown;

  /// Guider without its guide camera (Simple and Standard): the last sentence, after the reason, where a Polar Align or a guide focus waits for it
  ///
  /// In en, this message translates to:
  /// **'Ara goes on by itself when it is back.'**
  String get guideCameraLostGoesOn;

  /// Guider without its guide camera (Simple and Standard): the last sentence, after the reason, or alone in Standard's guide camera window. A person had the guide camera's looping pictures on
  ///
  /// In en, this message translates to:
  /// **'The live view starts again by itself when the camera is back.'**
  String get guideCameraLostLiveViewWaits;

  /// Guider without its guide camera (Simple and Standard): the last sentence, after the reason. A person started guiding without a plan
  ///
  /// In en, this message translates to:
  /// **'Guiding has stopped. When the camera is back, start it again yourself, because it moves the mount.'**
  String get guideCameraLostGuidingEnded;

  /// The guider's own pages (Simple and Standard), once the guide camera is back, until somebody guides again
  ///
  /// In en, this message translates to:
  /// **'Guiding stopped when the guide camera was lost. The camera is back: start guiding again when you are ready.'**
  String get guideCameraBackGuidingEnded;

  /// Standard, the guider page: the card of the connection
  ///
  /// In en, this message translates to:
  /// **'Could not reach the guider. Check the connection and try again.'**
  String get guiderCardUnreachable;

  /// Standard, the guider page: the card of the connection
  ///
  /// In en, this message translates to:
  /// **'No guider configured on this server.'**
  String get guiderCardNone;

  /// Standard, the guider page: row, what the guider does now
  ///
  /// In en, this message translates to:
  /// **'State'**
  String get guiderCardState;

  /// Standard, the guider page: row, the profile the guider uses
  ///
  /// In en, this message translates to:
  /// **'Profile'**
  String get guiderCardProfile;

  /// Guider state (Simple Mode guider window, guiding strip, full UI guider page and Run tab): the calibration leg; direction is the guider's own word (North, West)
  ///
  /// In en, this message translates to:
  /// **'{direction} step {step}'**
  String guiderStateCalibrationStep(String direction, String step);

  /// Guider state (Simple Mode guider pill, plan pill, guiding strip, run dashboard): how far the star has moved on this calibration leg, of the distance the guider is set to move, in guide-camera pixels; both are numbers
  ///
  /// In en, this message translates to:
  /// **'{moved} of {target} px'**
  String guiderStateCalibrationDistanceOf(String moved, String target);

  /// Find star failed; reason is a full sentence
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t find a star: {reason}'**
  String guideFindStarFailed(String reason);

  /// Error message lead (every screen); action is a lower-case phrase like "save that"
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t {action}'**
  String errorCouldnt(String action);

  /// Error message: the action when the screen names none, after "Couldn't "
  ///
  /// In en, this message translates to:
  /// **'do that'**
  String get errorActionDefault;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start; device names this device (e.g. this iPhone or iPad)
  ///
  /// In en, this message translates to:
  /// **'your rig didn\'t answer. Check it\'s powered on and on the same network as {device}.'**
  String errorNoAnswer(String device);

  /// The machine the app runs on, inside a sentence (errorNoAnswer, shellUseLocation)
  ///
  /// In en, this message translates to:
  /// **'this Mac'**
  String get thisDeviceMac;

  /// The Windows machine the app runs on, inside a sentence (errorNoAnswer, shellUseLocation)
  ///
  /// In en, this message translates to:
  /// **'this PC'**
  String get thisDevicePc;

  /// The Linux machine the app runs on, inside a sentence (errorNoAnswer, shellUseLocation)
  ///
  /// In en, this message translates to:
  /// **'this computer'**
  String get thisDeviceComputer;

  /// The phone or tablet the app runs on, inside a sentence (errorNoAnswer, shellUseLocation)
  ///
  /// In en, this message translates to:
  /// **'this Android device'**
  String get thisDeviceAndroid;

  /// The phone or tablet the app runs on, inside a sentence (errorNoAnswer, shellUseLocation)
  ///
  /// In en, this message translates to:
  /// **'this iPhone or iPad'**
  String get thisDeviceApple;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start
  ///
  /// In en, this message translates to:
  /// **'your rig took too long to answer. It may be busy; try again in a moment.'**
  String get errorTooSlow;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start
  ///
  /// In en, this message translates to:
  /// **'the connection wasn\'t trusted.'**
  String get errorUntrusted;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start
  ///
  /// In en, this message translates to:
  /// **'the request was canceled.'**
  String get errorCancelled;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start
  ///
  /// In en, this message translates to:
  /// **'your rig doesn\'t have that. It may be running an older version of Ara.'**
  String get errorNotFound;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start
  ///
  /// In en, this message translates to:
  /// **'something else is using it right now.'**
  String get errorBusy;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start
  ///
  /// In en, this message translates to:
  /// **'your rig refused those values.'**
  String get errorRefusedValues;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start
  ///
  /// In en, this message translates to:
  /// **'your rig hit an error. Support → Logs has the details.'**
  String get errorServer;

  /// Error message: the failure said nothing about itself
  ///
  /// In en, this message translates to:
  /// **'Unknown error'**
  String get errorUnknown;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start
  ///
  /// In en, this message translates to:
  /// **'your rig refused the request.'**
  String get errorRefused;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start
  ///
  /// In en, this message translates to:
  /// **'the connection failed. Check your rig is reachable.'**
  String get errorConnectionFailed;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start; followed by a period or by ": <reason>."
  ///
  /// In en, this message translates to:
  /// **'a file problem got in the way'**
  String get errorFile;

  /// Error message (every screen), after "Couldn't <action> — "; lower-case start
  ///
  /// In en, this message translates to:
  /// **'your rig sent something Ara didn\'t understand. It may be running a different version.'**
  String get errorUnreadable;

  /// A finished autofocus whose curve fit was weak; r2 is the fit's R² (e.g. 0.55)
  ///
  /// In en, this message translates to:
  /// **'The curve fit was weak (R² {r2}) — passing cloud, a slew during the sweep, or probes that straddle the V unevenly. The focus here comes from the measured frame, not the fit; run again if the sky has settled.'**
  String focusCardWeakFit(String r2);

  /// Weak autofocus fit whose outer probes sit on a plateau, manual step size
  ///
  /// In en, this message translates to:
  /// **'The curve fit was weak (R² {r2}): the outer probes sit on a plateau, so the sweep is wider than the V. A smaller step size would put more probes on the slope. The focus here comes from the measured frame, not the fit.'**
  String focusCardWeakFitPlateau(String r2);

  /// Weak autofocus fit on a plateau, automatic step size
  ///
  /// In en, this message translates to:
  /// **'The curve fit was weak (R² {r2}): the outer probes sit on a plateau, so this sweep was wider than the V. With automatic step size on, Ara sizes the next sweep from the V\'s width where a run lets it be measured, so running again should put more probes on the slope. The focus here comes from the measured frame, not the fit.'**
  String focusCardWeakFitPlateauAuto(String r2);

  /// Simple Focus panel stat: the focuser position autofocus settled on
  ///
  /// In en, this message translates to:
  /// **'Best position'**
  String get focusBestPosition;

  /// Simple Focus panel stat: stars measured in the focused frame
  ///
  /// In en, this message translates to:
  /// **'Stars'**
  String get focusStars;

  /// Simple Focus panel stat: how well the V-curve fit the probes (0-1)
  ///
  /// In en, this message translates to:
  /// **'Fit R²'**
  String get focusFitR2;

  /// Simple Focus panel: the focuser's position, first part of the line under the headline
  ///
  /// In en, this message translates to:
  /// **'Focuser at {position}'**
  String focusFocuserAt(String position);

  /// Full UI Smart Focus: the first tab, and the title of its card
  ///
  /// In en, this message translates to:
  /// **'Main telescope'**
  String get focusMainTelescope;

  /// Full UI Smart Focus: the second tab, and the title of its card
  ///
  /// In en, this message translates to:
  /// **'Guide camera'**
  String get focusGuideCamera;

  /// Full UI Smart Focus: under the page title, the order of work
  ///
  /// In en, this message translates to:
  /// **'Main telescope first, then the guide camera.'**
  String get focusMainThenGuide;

  /// Full UI Smart Focus: the way to focus beside Autofocus, in the picker and in the line under the headline
  ///
  /// In en, this message translates to:
  /// **'Bahtinov mask'**
  String get focusMethodBahtinov;

  /// Full UI Smart Focus: tooltip of the Autofocus / Bahtinov mask picker while one of them runs
  ///
  /// In en, this message translates to:
  /// **'Stop the running focus first'**
  String get focusMethodLocked;

  /// Full UI Smart Focus: button that starts a run
  ///
  /// In en, this message translates to:
  /// **'Run autofocus'**
  String get focusRunAutofocus;

  /// Full UI Smart Focus: the same button after a finished run
  ///
  /// In en, this message translates to:
  /// **'Run again'**
  String get focusRunAgain;

  /// Full UI Smart Focus, Bahtinov mask and guide camera: button that starts the readout once more
  ///
  /// In en, this message translates to:
  /// **'Start again'**
  String get focusStartAgain;

  /// Full UI Smart Focus: tooltip of the button that opens the settings panel
  ///
  /// In en, this message translates to:
  /// **'Autofocus settings'**
  String get focusAutofocusSettings;

  /// Standard, the focuser page: button that opens the page of that name
  ///
  /// In en, this message translates to:
  /// **'Autofocus settings (Imaging → Autofocus)'**
  String get focuserPanelAutofocusLink;

  /// Standard, the focuser page: row, on or off; temp. is temperature
  ///
  /// In en, this message translates to:
  /// **'Temp. compensation'**
  String get focuserPanelTempComp;

  /// Standard, the focuser page: field of a focuser that only knows steps from where it stands
  ///
  /// In en, this message translates to:
  /// **'Steps (±)'**
  String get focuserPanelSteps;

  /// Standard, the focuser page: the positions the focuser can go to
  ///
  /// In en, this message translates to:
  /// **'Range {min}–{max}'**
  String focuserPanelRange(int min, int max);

  /// Standard, the focuser page: under focuserPanelSteps
  ///
  /// In en, this message translates to:
  /// **'Relative move (− inward)'**
  String get focuserPanelRelative;

  /// Standard, the focuser page: checkbox
  ///
  /// In en, this message translates to:
  /// **'Use temperature compensation for this move'**
  String get focuserPanelUseTempComp;

  /// Standard, the focuser page: Move was pressed with no number in the field
  ///
  /// In en, this message translates to:
  /// **'Enter a target position.'**
  String get focuserPanelEnterTarget;

  /// Full UI Smart Focus: notice after a canceled run; focusCardBackAt may follow it
  ///
  /// In en, this message translates to:
  /// **'Autofocus was canceled.'**
  String get focusAutofocusCancelled;

  /// Full UI Smart Focus: title in place of the V-curve when no probe had enough stars
  ///
  /// In en, this message translates to:
  /// **'Nothing measured'**
  String get focusNothingMeasured;

  /// Full UI Smart Focus: what to do when no probe had enough stars
  ///
  /// In en, this message translates to:
  /// **'No probe found enough stars to plot. Check the sky and the exposure, rough-focus by hand, then run again.'**
  String get focusNothingMeasuredDetail;

  /// Full UI Smart Focus: title of the empty card before the first run
  ///
  /// In en, this message translates to:
  /// **'No autofocus yet'**
  String get focusNoRunYet;

  /// Full UI Smart Focus: the empty card, a focuser connected
  ///
  /// In en, this message translates to:
  /// **'Run autofocus to see the V-curve, the statistics and the focused field.'**
  String get focusNoRunYetDetail;

  /// Full UI Smart Focus: the empty card, no focuser connected
  ///
  /// In en, this message translates to:
  /// **'Connect a focuser, then run autofocus to see the V-curve, the statistics and the focused field.'**
  String get focusNoRunYetConnect;

  /// Full UI Smart Focus: tag on the picture taken at the final focus. One or two short words, capitals.
  ///
  /// In en, this message translates to:
  /// **'FOCUSED'**
  String get focusBadgeFocused;

  /// Full UI Smart Focus: tag on a picture taken while autofocus still measures. One short word, capitals.
  ///
  /// In en, this message translates to:
  /// **'PROBE'**
  String get focusBadgeProbe;

  /// Full UI Smart Focus, Bahtinov mask and guide camera: tag on the picture while the camera works. Capitals.
  ///
  /// In en, this message translates to:
  /// **'LIVE'**
  String get focusBadgeLive;

  /// Imaging, both looks: title of a message; the reason follows
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start Live View'**
  String get liveViewFailed;

  /// Both looks: the rig ended Live View by itself; a pill in Simple, a passing message in Standard. refusalNoCamera follows when the camera is not there
  ///
  /// In en, this message translates to:
  /// **'Live View stopped.'**
  String get liveViewStopped;

  /// Both looks, over the last live picture, as the reason in liveViewError: the rig has not answered for some seconds
  ///
  /// In en, this message translates to:
  /// **'Your rig does not answer.'**
  String get liveViewNoAnswer;

  /// Standard, Imaging tab, middle of the screen: before the first live picture
  ///
  /// In en, this message translates to:
  /// **'Starting Live View…'**
  String get liveViewStarting;

  /// Both looks, over the last live picture: why no new one comes
  ///
  /// In en, this message translates to:
  /// **'Live View: {reason}'**
  String liveViewError(String reason);

  /// Take One without a rig, both looks
  ///
  /// In en, this message translates to:
  /// **'Not connected to a server.'**
  String get captureNoServer;

  /// Take One: the picture did not come in time
  ///
  /// In en, this message translates to:
  /// **'Capture timed out.'**
  String get captureTimedOut;

  /// Standard, Imaging tab, middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'No frame yet'**
  String get viewerNoFrame;

  /// Standard, Imaging tab, under viewerNoFrame
  ///
  /// In en, this message translates to:
  /// **'Take One to capture, or start a sequence in the Sequence tab'**
  String get viewerNoFrameHint;

  /// Standard, Imaging tab, the exposure timer; subject is the kind of the picture and its filter
  ///
  /// In en, this message translates to:
  /// **'Exposing · {subject}'**
  String exposureExposing(String subject);

  /// Standard, Imaging tab, the exposure timer; subject is the kind of the picture and its filter
  ///
  /// In en, this message translates to:
  /// **'Downloading · {subject}'**
  String exposureDownloading(String subject);

  /// Standard, Imaging tab, the exposure timer: the shutter has closed
  ///
  /// In en, this message translates to:
  /// **'Reading out the sensor…'**
  String get exposureReadingOut;

  /// The exposure timer: kind of a picture taken by autofocus
  ///
  /// In en, this message translates to:
  /// **'Focus probe'**
  String get exposureFocusProbe;

  /// The exposure timer: kind of a picture taken to find where the telescope points
  ///
  /// In en, this message translates to:
  /// **'Plate solve'**
  String get exposurePlateSolve;

  /// Standard, Imaging tab, label of a field for seconds
  ///
  /// In en, this message translates to:
  /// **'Exposure (s)'**
  String get exposureSeconds;

  /// Standard, Imaging tab, button: takes one picture
  ///
  /// In en, this message translates to:
  /// **'Take One'**
  String get captureTakeOne;

  /// Standard, Imaging tab, label of the choice 1x1, 2x2 and so on; narrow
  ///
  /// In en, this message translates to:
  /// **'Bin'**
  String get captureBin;

  /// Standard, Imaging tab, the card of a picture on its way
  ///
  /// In en, this message translates to:
  /// **'Downloading frame…'**
  String get captureDownloading;

  /// Standard, Imaging tab, the card of a picture on its way: it is there
  ///
  /// In en, this message translates to:
  /// **'Frame ready'**
  String get captureReady;

  /// Standard, Imaging tab, the card of a picture on its way; percent of the exposure time
  ///
  /// In en, this message translates to:
  /// **'Exposing {seconds}s… {percent}%'**
  String captureExposing(String seconds, String percent);

  /// Standard, Imaging tab, the card of a picture on its way: exposure time left
  ///
  /// In en, this message translates to:
  /// **'~{seconds} s left'**
  String captureLeft(String seconds);

  /// Standard, Imaging tab, the card of a picture on its way, after captureLeft or captureSoFar: when the picture shows
  ///
  /// In en, this message translates to:
  /// **'ready in ~{seconds} s'**
  String captureReadyIn(String seconds);

  /// Standard, Imaging tab, the card of a picture on its way: the shutter has closed
  ///
  /// In en, this message translates to:
  /// **'Writing the FITS and registering…'**
  String get captureWriting;

  /// Standard, Imaging tab, the card of a picture on its way: how long the download takes already
  ///
  /// In en, this message translates to:
  /// **'{seconds} s so far'**
  String captureSoFar(String seconds);

  /// Smart Focus, Bahtinov mask, guide camera and Live View: tag on the last picture (quadro) after a stop. Capitals.
  ///
  /// In en, this message translates to:
  /// **'LAST'**
  String get focusBadgeLast;

  /// Full UI Smart Focus: on the picture, the focuser position it was taken at
  ///
  /// In en, this message translates to:
  /// **'at {position}'**
  String focusFrameAt(String position);

  /// Full UI Smart Focus: on the picture, the focuser position it was taken at and its star size
  ///
  /// In en, this message translates to:
  /// **'at {position} · HFR {hfr}'**
  String focusFrameAtHfr(String position, String hfr);

  /// Full UI Smart Focus, Bahtinov mask and guide camera: on the picture, its number since the start
  ///
  /// In en, this message translates to:
  /// **'frame {number}'**
  String focusFrameNumber(String number);

  /// Full UI Smart Focus: in place of the picture when a finished run left none
  ///
  /// In en, this message translates to:
  /// **'No frame from this run.'**
  String get focusNoFrameFromRun;

  /// Full UI Smart Focus tile while autofocus runs: star size in the last probe
  ///
  /// In en, this message translates to:
  /// **'Latest HFR'**
  String get focusLatestHfr;

  /// Full UI Smart Focus tile while autofocus runs: the focuser position of the last probe
  ///
  /// In en, this message translates to:
  /// **'Probe position'**
  String get focusProbePosition;

  /// Full UI Smart Focus tile while autofocus runs: probes done of all
  ///
  /// In en, this message translates to:
  /// **'Progress'**
  String get focusProgress;

  /// Full UI Smart Focus tile after a run: star size measured at the final position
  ///
  /// In en, this message translates to:
  /// **'HFR at focus'**
  String get focusHfrAtFocus;

  /// Full UI Smart Focus tile after a run that did not measure it: star size read from the fitted curve
  ///
  /// In en, this message translates to:
  /// **'HFR at focus (predicted)'**
  String get focusHfrAtFocusPredicted;

  /// Full UI Smart Focus, Details row: how many probes the curve uses
  ///
  /// In en, this message translates to:
  /// **'Probes kept'**
  String get focusProbesKept;

  /// Full UI Smart Focus, Details row Probes kept: its value
  ///
  /// In en, this message translates to:
  /// **'{kept} of {total}'**
  String focusProbesKeptOf(int kept, int total);

  /// Full UI Smart Focus, Details row Probes kept: its value; coarse counts the probes of the search for rough focus before the sweep
  ///
  /// In en, this message translates to:
  /// **'{kept} of {total} (+{coarse} coarse)'**
  String focusProbesKeptOfCoarse(int kept, int total, int coarse);

  /// Full UI Smart Focus, Details row Step size: where the number came from
  ///
  /// In en, this message translates to:
  /// **'auto, from the last V-curve'**
  String get focusStepSizeMeasured;

  /// Full UI Smart Focus, Details row Step size: where the number came from
  ///
  /// In en, this message translates to:
  /// **'auto, from the focuser step size and optics'**
  String get focusStepSizeOptics;

  /// Full UI Smart Focus, Details row Step size: where the number came from
  ///
  /// In en, this message translates to:
  /// **'auto, first sweep at the profile value'**
  String get focusStepSizeDefault;

  /// Full UI Smart Focus, Details row Step size: the number is the user's own
  ///
  /// In en, this message translates to:
  /// **'manual'**
  String get focusStepSizeManual;

  /// Full UI Smart Focus, Details row: the kind of curve fitted to the probes
  ///
  /// In en, this message translates to:
  /// **'Fit'**
  String get focusFit;

  /// Full UI Smart Focus, Details row Fit: its value
  ///
  /// In en, this message translates to:
  /// **'parabolic'**
  String get focusFitParabolic;

  /// Full UI Smart Focus, Details row Fit: its value
  ///
  /// In en, this message translates to:
  /// **'hyperbolic'**
  String get focusFitHyperbolic;

  /// Full UI Smart Focus, Details row Fit: its value, the curve measured by an earlier run
  ///
  /// In en, this message translates to:
  /// **'calibration'**
  String get focusFitCalibration;

  /// Full UI Smart Focus, Details row Fit, after its value: the best position lies beyond the probes
  ///
  /// In en, this message translates to:
  /// **'outside the sweep'**
  String get focusFitOutside;

  /// Full UI Smart Focus, Details row: star size at the lowest point of the fitted curve
  ///
  /// In en, this message translates to:
  /// **'Predicted HFR'**
  String get focusPredictedHfr;

  /// Full UI Smart Focus, Details row: focuser position before and after the run
  ///
  /// In en, this message translates to:
  /// **'Start → final'**
  String get focusStartToFinal;

  /// Full UI Smart Focus, Details row
  ///
  /// In en, this message translates to:
  /// **'Focuser temperature'**
  String get focusFocuserTemperature;

  /// Full UI Smart Focus, Details row: how the run focused, and what started it
  ///
  /// In en, this message translates to:
  /// **'Mode · trigger'**
  String get focusModeTrigger;

  /// Full UI Smart Focus, Details row Mode: a full sweep, not Smart Focus
  ///
  /// In en, this message translates to:
  /// **'classic'**
  String get focusModeClassic;

  /// Full UI Smart Focus, Details row, what started the run: a running sequence
  ///
  /// In en, this message translates to:
  /// **'sequence'**
  String get focusTriggerSequence;

  /// Full UI Smart Focus, Details row, what started the run: measuring the focus offsets of the filters
  ///
  /// In en, this message translates to:
  /// **'offset calibration'**
  String get focusTriggerOffsets;

  /// Full UI Smart Focus, Details row: how long the run took
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get focusDuration;

  /// Focus panel, main telescope card (Simple Mode Focus and full UI): how long a run took, from 90 seconds up; seconds has two digits
  ///
  /// In en, this message translates to:
  /// **'{minutes}m {seconds}s'**
  String focusDurationMinutes(String minutes, String seconds);

  /// Full UI Smart Focus, Details row: the time the run began
  ///
  /// In en, this message translates to:
  /// **'Started'**
  String get focusStarted;

  /// Simple Focus panel row: show the focus run's frame with its measured stars circled, full screen
  ///
  /// In en, this message translates to:
  /// **'Measured stars'**
  String get focusMeasuredStars;

  /// Simple Focus tool row and its open view's title: the Bahtinov mask readout
  ///
  /// In en, this message translates to:
  /// **'Focus by hand'**
  String get focusToolManual;

  /// Simple Focus tool row and its open view's title: the filter offsets measurement
  ///
  /// In en, this message translates to:
  /// **'Filter offsets'**
  String get focusToolOffsets;

  /// Simple Focus: heading of the Tools rows under Autofocus
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get focusToolsHeading;

  /// Simple Focus tool row status: focus by hand is not open
  ///
  /// In en, this message translates to:
  /// **'Not started'**
  String get focusToolManualStatus;

  /// Simple Focus tool row status: filters whose focus offset is still 0
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 to measure} other{{count} to measure}}'**
  String focusToolOffsetsToMeasure(int count);

  /// Simple Focus tool row status: every filter has a focus offset
  ///
  /// In en, this message translates to:
  /// **'All measured'**
  String get focusToolOffsetsAllMeasured;

  /// Simple Focus tool row status: no filter wheel is connected, so there are no offsets to measure. Short, one line.
  ///
  /// In en, this message translates to:
  /// **'No filter wheel'**
  String get focusToolOffsetsNoWheel;

  /// Spoken name of the back arrow in Simple Focus's tool views
  ///
  /// In en, this message translates to:
  /// **'Back to Autofocus'**
  String get focusBackToAutofocus;

  /// Bahtinov focusing finished in focus, mask taken off
  ///
  /// In en, this message translates to:
  /// **'In focus · mask off'**
  String get bahtinovInFocusMaskOff;

  /// Bahtinov focusing finished (not confirmed in focus), mask off
  ///
  /// In en, this message translates to:
  /// **'Mask off'**
  String get bahtinovMaskOff;

  /// Bahtinov readout stopped by a camera error
  ///
  /// In en, this message translates to:
  /// **'Stopped by a camera error'**
  String get bahtinovCameraError;

  /// Bahtinov readout running, no frame yet
  ///
  /// In en, this message translates to:
  /// **'Waiting for the first frame'**
  String get bahtinovWaitingFirst;

  /// Bahtinov headline in focus; px is the spike offset
  ///
  /// In en, this message translates to:
  /// **'In focus · {px} px'**
  String bahtinovInFocusPx(String px);

  /// Bahtinov headline: the turn advice and the offset
  ///
  /// In en, this message translates to:
  /// **'{hint} · {px} px from focus'**
  String bahtinovHintPx(String hint, String px);

  /// Bahtinov readout stopped; the last offset
  ///
  /// In en, this message translates to:
  /// **'Stopped · last {px} px from focus'**
  String bahtinovStoppedLast(String px);

  /// Bahtinov before starting
  ///
  /// In en, this message translates to:
  /// **'Fit the mask, then Start'**
  String get bahtinovFitMask;

  /// Simple Focus Manual, before starting: what to do
  ///
  /// In en, this message translates to:
  /// **'Put the Bahtinov mask over the front of the telescope and point at a bright star. Ara uses the brightest star in the frame.'**
  String get bahtinovFitMaskDetail;

  /// Bahtinov turn advice: no frame yet
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get bahtinovWaiting;

  /// Bahtinov turn advice detail
  ///
  /// In en, this message translates to:
  /// **'The first frame is on its way.'**
  String get bahtinovWaitingDetail;

  /// Bahtinov: no star found
  ///
  /// In en, this message translates to:
  /// **'No star'**
  String get bahtinovNoStar;

  /// Bahtinov: no star found, what to do
  ///
  /// In en, this message translates to:
  /// **'Point at a bright star, or lengthen the exposure.'**
  String get bahtinovNoStarDetail;

  /// Bahtinov: the star is too close to the frame edge
  ///
  /// In en, this message translates to:
  /// **'Star at the edge'**
  String get bahtinovNearEdge;

  /// Bahtinov: star at the edge, what to do
  ///
  /// In en, this message translates to:
  /// **'Center the star so its spikes fit in the frame.'**
  String get bahtinovNearEdgeDetail;

  /// Bahtinov: no diffraction spikes found
  ///
  /// In en, this message translates to:
  /// **'No spikes'**
  String get bahtinovNoSpikes;

  /// Bahtinov: no spikes, what to do
  ///
  /// In en, this message translates to:
  /// **'Fit the mask over the front of the telescope. Far out of focus? Turn until the star shrinks and spikes appear.'**
  String get bahtinovNoSpikesDetail;

  /// Bahtinov turn advice: in focus
  ///
  /// In en, this message translates to:
  /// **'In focus'**
  String get bahtinovInFocus;

  /// Bahtinov in focus with the optics' zone in µm
  ///
  /// In en, this message translates to:
  /// **'The middle spike is centered, inside the ±{um} µm focus zone. Lock the focuser, then Finish.'**
  String bahtinovInFocusZoneDetail(String um);

  /// Bahtinov in focus
  ///
  /// In en, this message translates to:
  /// **'The middle spike is centered. Lock the focuser, then Finish.'**
  String get bahtinovInFocusDetail;

  /// Bahtinov turn advice: no move seen yet
  ///
  /// In en, this message translates to:
  /// **'Make a move'**
  String get bahtinovMakeMove;

  /// Bahtinov: first move
  ///
  /// In en, this message translates to:
  /// **'Turn the focuser a little either way, then watch the number.'**
  String get bahtinovMakeMoveDetail;

  /// Bahtinov turn advice: turn back
  ///
  /// In en, this message translates to:
  /// **'Go back'**
  String get bahtinovGoBack;

  /// Bahtinov: passed focus; size is how far (e.g. 'half', 'a third of')
  ///
  /// In en, this message translates to:
  /// **'You passed focus. Turn back about {size} your last move.'**
  String bahtinovPassedDetail(String size);

  /// Bahtinov turn advice: same way
  ///
  /// In en, this message translates to:
  /// **'Keep going'**
  String get bahtinovKeepGoing;

  /// Bahtinov: keep going; size is how far
  ///
  /// In en, this message translates to:
  /// **'Same way — about {size} your last move again.'**
  String bahtinovKeepGoingDetail(String size);

  /// Bahtinov: turned the wrong way
  ///
  /// In en, this message translates to:
  /// **'Wrong way — turn back past where you started.'**
  String get bahtinovWrongWayDetail;

  /// Move size word placed in 'about {size} your last move'
  ///
  /// In en, this message translates to:
  /// **'a quarter of'**
  String get bahtinovMoveQuarter;

  /// Move size word
  ///
  /// In en, this message translates to:
  /// **'a third of'**
  String get bahtinovMoveThird;

  /// Move size word
  ///
  /// In en, this message translates to:
  /// **'half'**
  String get bahtinovMoveHalf;

  /// Move size word
  ///
  /// In en, this message translates to:
  /// **'three quarters of'**
  String get bahtinovMoveThreeQuarters;

  /// Move size word
  ///
  /// In en, this message translates to:
  /// **'the same as'**
  String get bahtinovMoveSame;

  /// Move size word
  ///
  /// In en, this message translates to:
  /// **'1½×'**
  String get bahtinovMoveOneAndHalf;

  /// Move size word
  ///
  /// In en, this message translates to:
  /// **'twice'**
  String get bahtinovMoveTwice;

  /// Move size word
  ///
  /// In en, this message translates to:
  /// **'several times'**
  String get bahtinovMoveSeveral;

  /// Simple Focus Manual: unit under the big offset number
  ///
  /// In en, this message translates to:
  /// **'px from focus'**
  String get bahtinovPxFromFocus;

  /// Over the whole picture of the Bahtinov mask readout: a tap picks the star to measure
  ///
  /// In en, this message translates to:
  /// **'Tap a star to zoom in on it'**
  String get bahtinovTapStar;

  /// Button: drops the picked star and shows the whole picture again
  ///
  /// In en, this message translates to:
  /// **'Whole frame'**
  String get bahtinovWholeFrame;

  /// Label of the choice between 1×, 2× and 4× for the Bahtinov mask picture
  ///
  /// In en, this message translates to:
  /// **'Zoom'**
  String get bahtinovZoom;

  /// Simple Focus Manual: finish focusing (then asks to take the mask off)
  ///
  /// In en, this message translates to:
  /// **'Finish'**
  String get bahtinovFinish;

  /// Simple Focus Manual: the mask-off question, inside the panel
  ///
  /// In en, this message translates to:
  /// **'Take the Bahtinov mask off'**
  String get bahtinovMaskQuestion;

  /// Simple Focus Manual: why the mask must come off
  ///
  /// In en, this message translates to:
  /// **'Take the mask off the front of the telescope before you image. Left on, it puts spikes on every star and costs light.'**
  String get bahtinovMaskQuestionDetail;

  /// Mask-off question: keep the mask on for now
  ///
  /// In en, this message translates to:
  /// **'Not yet'**
  String get bahtinovNotYet;

  /// Mask-off question: the mask is off
  ///
  /// In en, this message translates to:
  /// **'Mask removed'**
  String get bahtinovMaskRemoved;

  /// Full UI Smart Focus, Bahtinov mask: title of the window that asks to take the mask off
  ///
  /// In en, this message translates to:
  /// **'Remove the Bahtinov mask'**
  String get bahtinovRemoveMask;

  /// Full UI Smart Focus, Bahtinov mask: under the headline, no focuser is connected, so it is turned by hand
  ///
  /// In en, this message translates to:
  /// **'Manual focuser'**
  String get bahtinovManualFocuser;

  /// Full UI Smart Focus, Bahtinov mask: under the headline, the exposure of each frame ("2 s frames")
  ///
  /// In en, this message translates to:
  /// **'{exposure} frames'**
  String bahtinovFrameLength(String exposure);

  /// Full UI Smart Focus, Bahtinov mask: why Start is off; Autofocus is the other choice of the picker
  ///
  /// In en, this message translates to:
  /// **'An autofocus run has the camera. Wait for it to finish, or cancel it on the Autofocus side.'**
  String get bahtinovAutofocusRunning;

  /// Full UI Smart Focus, Bahtinov mask: notice after Finish, in focus
  ///
  /// In en, this message translates to:
  /// **'Focused with the Bahtinov mask, and the mask is off. Lock the focuser.'**
  String get bahtinovFinishedInFocus;

  /// Full UI Smart Focus, Bahtinov mask: notice after Finish, not in focus
  ///
  /// In en, this message translates to:
  /// **'The mask is off. The readout never reached the focus zone — start again to check focus.'**
  String get bahtinovFinishedNotInFocus;

  /// Full UI Smart Focus, Bahtinov mask: notice while the focal ratio is not known; one line on a laptop screen. Imaging and Optics are names in the Settings list, which are still English in every language.
  ///
  /// In en, this message translates to:
  /// **'Until the optics are set (Settings → Imaging → Optics), in focus means within {px} px.'**
  String bahtinovZoneNoOptics(String px);

  /// Full UI Smart Focus, Bahtinov mask, before starting: what to do
  ///
  /// In en, this message translates to:
  /// **'Put the Bahtinov mask over the front of the telescope and point at a bright star. Ara uses the brightest star in the frame and shows how far the middle spike sits from the center of the X.'**
  String get bahtinovStartDetail;

  /// Full UI Smart Focus, Bahtinov mask: on the picture, the brightest pixel of the star ("peak 21.0k")
  ///
  /// In en, this message translates to:
  /// **'peak {peak}'**
  String bahtinovPeakAdu(String peak);

  /// Full UI Smart Focus, Bahtinov mask: over the big number, how far the middle spike sits from the center of the X. Capitals.
  ///
  /// In en, this message translates to:
  /// **'SPIKE OFFSET'**
  String get bahtinovSpikeOffset;

  /// Full UI Smart Focus, Bahtinov mask: under the big number, the same distance at the camera
  ///
  /// In en, this message translates to:
  /// **'≈ {um} µm from focus'**
  String bahtinovUmFromFocus(String um);

  /// Full UI Smart Focus, Bahtinov mask, under the number: the smallest offset (desvio) so far
  ///
  /// In en, this message translates to:
  /// **'Best'**
  String get bahtinovBest;

  /// Full UI Smart Focus, Bahtinov mask, under the number: the size of the critical focus zone
  ///
  /// In en, this message translates to:
  /// **'Zone'**
  String get bahtinovZone;

  /// Full UI Smart Focus, Bahtinov mask: in place of the picture until it arrives
  ///
  /// In en, this message translates to:
  /// **'Waiting for the first frame…'**
  String get bahtinovFrameWaiting;

  /// Full UI Smart Focus, Bahtinov mask: legend on the picture, the two spikes that cross
  ///
  /// In en, this message translates to:
  /// **'X spikes'**
  String get bahtinovXSpikes;

  /// Full UI Smart Focus, Bahtinov mask: legend on the picture, the spike that moves with focus
  ///
  /// In en, this message translates to:
  /// **'Center spike'**
  String get bahtinovCenterSpike;

  /// Full UI Smart Focus, Bahtinov mask: in place of the chart until two frames are measured
  ///
  /// In en, this message translates to:
  /// **'The offset trend appears after the first measured frames.'**
  String get bahtinovTrendEmpty;

  /// Full UI Smart Focus, Bahtinov mask chart: left axis name
  ///
  /// In en, this message translates to:
  /// **'offset (px)'**
  String get bahtinovTrendOffset;

  /// Full UI Smart Focus, Bahtinov mask chart: bottom axis name and what the band means
  ///
  /// In en, this message translates to:
  /// **'frames · green band = critical focus zone'**
  String get bahtinovTrendFrames;

  /// Simple Focus Manual: Bahtinov frame exposure
  ///
  /// In en, this message translates to:
  /// **'Exposure'**
  String get bahtinovExposure;

  /// Screen reader label of Focus's shutter on Manual
  ///
  /// In en, this message translates to:
  /// **'Start the Bahtinov readout'**
  String get focusStartBahtinov;

  /// Screen reader label of Focus's shutter on Manual while it reads
  ///
  /// In en, this message translates to:
  /// **'Stop the Bahtinov readout'**
  String get focusStopBahtinov;

  /// Focus on Auto: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to start Autofocus'**
  String get focusTapShutter;

  /// Focus on Manual: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to start the Bahtinov readout'**
  String get focusTapShutterBahtinov;

  /// Focus on Offsets: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to calibrate the focus offsets'**
  String get focusTapShutterOffsets;

  /// Focus on the guide camera: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to start the guide camera\'s live focus'**
  String get focusTapShutterGuide;

  /// Simple Focus panel: a finished autofocus whose curve fit was weak, short form
  ///
  /// In en, this message translates to:
  /// **'Weak curve fit (R² {r2}): run again if the sky has settled.'**
  String focusWeakFitShort(String r2);

  /// Guide camera live focus: starting
  ///
  /// In en, this message translates to:
  /// **'Starting…'**
  String get guideFocusStarting;

  /// Guide camera live focus headline: no stars
  ///
  /// In en, this message translates to:
  /// **'Live · no stars measured'**
  String get guideFocusNoStarsMeasured;

  /// Guide camera live focus headline
  ///
  /// In en, this message translates to:
  /// **'Live · HFR {hfr}'**
  String guideFocusLive(String hfr);

  /// Guide camera live focus headline, in focus
  ///
  /// In en, this message translates to:
  /// **'Live · HFR {hfr} — in focus'**
  String guideFocusLiveInFocus(String hfr);

  /// Guide camera live focus headline, the best so far
  ///
  /// In en, this message translates to:
  /// **'Live · HFR {hfr} — best so far'**
  String guideFocusLiveBest(String hfr);

  /// Guide camera live focus stopped on an error
  ///
  /// In en, this message translates to:
  /// **'Stopped on an error'**
  String get guideFocusStoppedError;

  /// Guide focus stopped on its own once held in focus
  ///
  /// In en, this message translates to:
  /// **'In focus — held, stopped'**
  String get guideFocusHeld;

  /// Same, with the best HFR
  ///
  /// In en, this message translates to:
  /// **'In focus — held, stopped · best HFR {hfr}'**
  String guideFocusHeldBest(String hfr);

  /// Guide focus stopped, in focus
  ///
  /// In en, this message translates to:
  /// **'In focus · best HFR {hfr}'**
  String guideFocusInFocusBest(String hfr);

  /// Guide focus stopped
  ///
  /// In en, this message translates to:
  /// **'Stopped'**
  String get guideFocusStopped;

  /// Guide focus stopped with the best HFR
  ///
  /// In en, this message translates to:
  /// **'Stopped · best HFR {hfr}'**
  String guideFocusStoppedBest(String hfr);

  /// Off-axis guider: the main telescope must be focused first
  ///
  /// In en, this message translates to:
  /// **'Waiting for the main telescope'**
  String get guideFocusWaitingMain;

  /// Guide focus can't start yet
  ///
  /// In en, this message translates to:
  /// **'Not ready'**
  String get guideFocusNotReady;

  /// Guide focus can start
  ///
  /// In en, this message translates to:
  /// **'Ready to focus'**
  String get guideFocusReady;

  /// Guide focus blocker
  ///
  /// In en, this message translates to:
  /// **'Connect the guider first — the frames come through it.'**
  String get guideFocusConnectGuider;

  /// Guide focus blocker
  ///
  /// In en, this message translates to:
  /// **'Stop the guider first; it owns its camera while it is looping, guiding, calibrating or paused.'**
  String get guideFocusStopGuider;

  /// Guide focus advice: no stars
  ///
  /// In en, this message translates to:
  /// **'No stars'**
  String get guideFocusNoStars;

  /// Guide focus advice detail: no stars
  ///
  /// In en, this message translates to:
  /// **'Point at a star field or lengthen the exposure. Far out of focus? Make big moves until stars appear.'**
  String get guideFocusNoStarsDetail;

  /// Move size inside the guide focus advice
  ///
  /// In en, this message translates to:
  /// **'big moves'**
  String get guideFocusBigMoves;

  /// Move size inside the guide focus advice
  ///
  /// In en, this message translates to:
  /// **'small moves'**
  String get guideFocusSmallMoves;

  /// Guide focus in focus
  ///
  /// In en, this message translates to:
  /// **'Stars are as tight as this camera resolves (in focus ≤ {target} px). Lock the focuser.'**
  String guideFocusInFocusDetail(String target);

  /// Guide focus advice: at the best HFR seen
  ///
  /// In en, this message translates to:
  /// **'Sharpest so far'**
  String get guideFocusSharpest;

  /// Guide focus advice detail
  ///
  /// In en, this message translates to:
  /// **'Hold here, or nudge a touch either way to confirm.'**
  String get guideFocusSharpestDetail;

  /// Guide focus first move; size is 'small moves'/'big moves'
  ///
  /// In en, this message translates to:
  /// **'In or out, {size} — then watch which way the number goes.'**
  String guideFocusMakeMoveDetail(String size);

  /// Guide focus keep going
  ///
  /// In en, this message translates to:
  /// **'Same way you just moved — {size}.'**
  String guideFocusKeepGoingDetail(String size);

  /// Guide focus go back
  ///
  /// In en, this message translates to:
  /// **'The other way from your last move — {size}.'**
  String guideFocusGoBackDetail(String size);

  /// Guide focus advice: no change seen
  ///
  /// In en, this message translates to:
  /// **'Holding'**
  String get guideFocusHolding;

  /// Guide focus holding, far
  ///
  /// In en, this message translates to:
  /// **'Still well off focus — make a bigger move and watch the number.'**
  String get guideFocusHoldingFar;

  /// Guide focus holding, near
  ///
  /// In en, this message translates to:
  /// **'Try a small move either way.'**
  String get guideFocusHoldingNear;

  /// Focus mode rail chip: focusing the guide camera
  ///
  /// In en, this message translates to:
  /// **'Guide'**
  String get focusGuide;

  /// Focus panel, guide camera: what to turn (guide scope)
  ///
  /// In en, this message translates to:
  /// **'Guide scope: turn its focuser, or slide the camera in the draw tube, in small moves and watch the number fall.'**
  String get focusGuideScope;

  /// Focus panel, guide camera: what to turn (off-axis guider)
  ///
  /// In en, this message translates to:
  /// **'Off-axis guider: it shares the main scope\'s focus. Turn the OAG\'s helical focuser in small moves and watch the number fall.'**
  String get focusGuideOag;

  /// Focus panel, guide camera, off-axis guider gate
  ///
  /// In en, this message translates to:
  /// **'Focus the main telescope first: an off-axis guider sees the same focal plane, so its HFR only means something once the main scope is in focus.'**
  String get focusGuideMainFirst;

  /// Focus panel: the main telescope was focused by hand
  ///
  /// In en, this message translates to:
  /// **'Already in focus'**
  String get focusAlreadyInFocus;

  /// Full UI Smart Focus, guide camera: button that starts the readout
  ///
  /// In en, this message translates to:
  /// **'Start live focus'**
  String get guideFocusStart;

  /// Full UI Smart Focus, guide camera: under the headline, what to turn (guide scope)
  ///
  /// In en, this message translates to:
  /// **'Guide scope — slide the camera in its draw tube, or turn the focuser, in small moves and watch the number fall.'**
  String get guideFocusScope;

  /// Full UI Smart Focus, guide camera: under the headline, what to turn (off-axis guider)
  ///
  /// In en, this message translates to:
  /// **'Off-axis guider — it shares the main scope\'s focus. Turn the OAG\'s helical focuser in small moves and watch the number fall.'**
  String get guideFocusOag;

  /// Full UI Smart Focus, guide camera: why an off-axis guider waits
  ///
  /// In en, this message translates to:
  /// **'Focus the main telescope first — an off-axis guider sees the same focal plane, so its HFR only means something once the main scope is in focus.'**
  String get guideFocusMainFirst;

  /// Full UI Smart Focus, guide camera: button that opens the Guiding Assistant
  ///
  /// In en, this message translates to:
  /// **'Guiding Assistant…'**
  String get guideFocusAssistant;

  /// Full UI Smart Focus, guide camera: title of the empty card before the first start
  ///
  /// In en, this message translates to:
  /// **'No live focus yet'**
  String get guideFocusNoneYet;

  /// Full UI Smart Focus, guide camera: the empty card
  ///
  /// In en, this message translates to:
  /// **'Start live focus to see the guide camera, its HFR and the trend while you turn the focuser.'**
  String get guideFocusNoneYetDetail;

  /// Full UI Smart Focus, guide camera: in place of the picture until it arrives
  ///
  /// In en, this message translates to:
  /// **'Waiting for the first guide frame…'**
  String get guideFocusFrameWaiting;

  /// Full UI Smart Focus, guide camera: under the big HFR number, its unit and the smallest value so far
  ///
  /// In en, this message translates to:
  /// **'px · best so far {hfr}'**
  String guideFocusBestSoFar(String hfr);

  /// Full UI Smart Focus, Bahtinov mask and guide camera: under the big number, the value that counts as in focus
  ///
  /// In en, this message translates to:
  /// **'in focus ≤ {limit}'**
  String focusInFocusWithin(String limit);

  /// Full UI Smart Focus, Bahtinov mask and guide camera, under the number: the brightest pixel
  ///
  /// In en, this message translates to:
  /// **'Peak'**
  String get focusPeak;

  /// Focus panel, guide camera: frames taken
  ///
  /// In en, this message translates to:
  /// **'Frames'**
  String get focusFrames;

  /// Screen reader label of Focus's shutter, guide camera
  ///
  /// In en, this message translates to:
  /// **'Start the guide camera\'s live focus'**
  String get focusStartGuide;

  /// Screen reader label of Focus's shutter, guide camera, while it reads
  ///
  /// In en, this message translates to:
  /// **'Stop the guide camera\'s live focus'**
  String get focusStopGuide;

  /// Screen reader label of Preview's shutter on the guide camera: starts the guider's plain looping frames
  ///
  /// In en, this message translates to:
  /// **'Loop the guide camera\'s frames'**
  String get previewGuideLoopStart;

  /// Screen reader label of Preview's shutter on the guide camera while its frames loop
  ///
  /// In en, this message translates to:
  /// **'Stop the guide camera\'s frames'**
  String get previewGuideLoopStop;

  /// Focus panel: focus the main telescope (short, shares a line with Guide)
  ///
  /// In en, this message translates to:
  /// **'Main'**
  String get focusScopeMain;

  /// Focus panel: focus the guide camera (short)
  ///
  /// In en, this message translates to:
  /// **'Guide'**
  String get focusScopeGuide;

  /// Preflight plan step: main button, on to focusing
  ///
  /// In en, this message translates to:
  /// **'Next: Focus'**
  String get preflightNextFocus;

  /// Preflight plan step: main button, on to polar alignment
  ///
  /// In en, this message translates to:
  /// **'Next: Polar align'**
  String get preflightNextPolarAlign;

  /// Preflight plan step: main button when focus and polar alignment are done already
  ///
  /// In en, this message translates to:
  /// **'Start imaging'**
  String get preflightStartImaging;

  /// Preflight plan step: line above the buttons
  ///
  /// In en, this message translates to:
  /// **'Imaging starts after focus and polar alignment.'**
  String get preflightImagingStartsAfter;

  /// Preflight: the last setup step's Done, which starts imaging
  ///
  /// In en, this message translates to:
  /// **'Done · Start imaging'**
  String get preflightDoneStartImaging;

  /// Settings › Rig: the guide scope's focal length (mm), read from the guider when unset
  ///
  /// In en, this message translates to:
  /// **'Guide scope focal length'**
  String get shellGuideFocalLength;

  /// Settings › Rig: the guide camera's pixel size (µm), read from AlpacaBridge through the guider
  ///
  /// In en, this message translates to:
  /// **'Guide camera pixel size'**
  String get shellGuidePixelSize;

  /// Settings › Rig: the main camera's sensor size in pixels, read only (#2041)
  ///
  /// In en, this message translates to:
  /// **'Main camera sensor'**
  String get shellMainSensor;

  /// Settings › Rig: the main camera's pixel size (µm), read only (#2041)
  ///
  /// In en, this message translates to:
  /// **'Main camera pixel size'**
  String get shellMainPixelSize;

  /// Settings › Rig: the hint under the main camera sensor row; the rig reads it from the camera
  ///
  /// In en, this message translates to:
  /// **'Filled in when the main camera connects'**
  String get shellFromMainCamera;

  /// Simple search: other words that find the guide scope rows (not shown)
  ///
  /// In en, this message translates to:
  /// **'guide scope guider camera pixel focal polar'**
  String get searchWordsGuideScope;

  /// Guider mode: the guider's settings and guiding with the guide camera, started by the shutter
  ///
  /// In en, this message translates to:
  /// **'Guider'**
  String get shellModeGuide;

  /// Preflight's Guide step, while the guider is idle: nothing guides before Preflight is done
  ///
  /// In en, this message translates to:
  /// **'Guiding starts by itself when imaging starts.'**
  String get preflightGuidingWithImaging;

  /// Preflight button moving on to the Guide step
  ///
  /// In en, this message translates to:
  /// **'Next: Guide'**
  String get preflightNextGuide;

  /// Shutter label in Guide mode: starts the guider's routine (calibrating when needed)
  ///
  /// In en, this message translates to:
  /// **'Start guiding'**
  String get guideStart;

  /// Shutter label in Guide mode while the guider runs
  ///
  /// In en, this message translates to:
  /// **'Stop guiding'**
  String get guideStop;

  /// Action named in an error: the guider refused to start
  ///
  /// In en, this message translates to:
  /// **'start guiding'**
  String get guideActionStart;

  /// Guide panel hint while idle
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to start guiding. It calibrates first when needed.'**
  String get guideTapShutter;

  /// Guider: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to start guiding'**
  String get guideTapShutterShort;

  /// Guide panel hint with no guider: the Camera (Guide) row connects it
  ///
  /// In en, this message translates to:
  /// **'Connect Camera (Guide) in Settings › Devices.'**
  String get guideConnectFirst;

  /// The guide camera's device window title
  ///
  /// In en, this message translates to:
  /// **'Camera (Guide)'**
  String get deviceGuiderCamera;

  /// Top bar note when no device is connected; opens Settings › Devices
  ///
  /// In en, this message translates to:
  /// **'No devices connected'**
  String get shellNoDevices;

  /// Guide panel, pill and shutter while a start is on its way to the guider
  ///
  /// In en, this message translates to:
  /// **'Starting…'**
  String get guideStarting;

  /// While a stop is on its way (the guider finishes its frame first)
  ///
  /// In en, this message translates to:
  /// **'Stopping…'**
  String get guideStopping;

  /// Simple Mode pill: a guider Stop the rig accepted but did not act on; {state} is the guider phase.
  ///
  /// In en, this message translates to:
  /// **'The guider didn\'t stop: it is still {state}. Try Stop again.'**
  String guideStopRefused(String state);

  /// Simple Mode pill: the guider accepted a Start and then gave up; {reason} is the guider's own words, e.g. Stopped capturing (#1664).
  ///
  /// In en, this message translates to:
  /// **'Guiding didn\'t start: {reason}.'**
  String guideStartFailed(String reason);

  /// Simple Mode pill: the guider gave up on a Start without saying why (#1664).
  ///
  /// In en, this message translates to:
  /// **'Guiding didn\'t start. See the Guider log for why.'**
  String get guideStartFailedNoReason;

  /// No description provided for @guideAggressiveness.
  ///
  /// In en, this message translates to:
  /// **'Aggressiveness'**
  String get guideAggressiveness;

  /// Right ascension, the short axis name beside its slider
  ///
  /// In en, this message translates to:
  /// **'RA'**
  String get guideAxisRa;

  /// Declination, the short axis name beside its slider
  ///
  /// In en, this message translates to:
  /// **'Dec'**
  String get guideAxisDec;

  /// No description provided for @guideRaAggressiveness.
  ///
  /// In en, this message translates to:
  /// **'RA aggressiveness'**
  String get guideRaAggressiveness;

  /// No description provided for @guideDecAggressiveness.
  ///
  /// In en, this message translates to:
  /// **'Dec aggressiveness'**
  String get guideDecAggressiveness;

  /// Button on the guiding strip of Standard's Live tab that starts guiding
  ///
  /// In en, this message translates to:
  /// **'Guide'**
  String get guidingStripGuide;

  /// The rig did not take the start of guiding from the guiding strip
  ///
  /// In en, this message translates to:
  /// **'Guide failed: {reason}'**
  String guidingStripGuideFailed(String reason);

  /// No description provided for @guideTabGuide.
  ///
  /// In en, this message translates to:
  /// **'Guide'**
  String get guideTabGuide;

  /// No description provided for @guideTabTuning.
  ///
  /// In en, this message translates to:
  /// **'Tuning'**
  String get guideTabTuning;

  /// No description provided for @guideTabTools.
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get guideTabTools;

  /// No description provided for @guideMinimumMove.
  ///
  /// In en, this message translates to:
  /// **'Minimum move · goes to the Guider now'**
  String get guideMinimumMove;

  /// No description provided for @guideSettle.
  ///
  /// In en, this message translates to:
  /// **'Settle after each dither'**
  String get guideSettle;

  /// No description provided for @guideSettleWithin.
  ///
  /// In en, this message translates to:
  /// **'Within'**
  String get guideSettleWithin;

  /// No description provided for @guideSettleFor.
  ///
  /// In en, this message translates to:
  /// **'For'**
  String get guideSettleFor;

  /// No description provided for @guideSettleGiveUp.
  ///
  /// In en, this message translates to:
  /// **'Give up after'**
  String get guideSettleGiveUp;

  /// No description provided for @guideRecalibrateNow.
  ///
  /// In en, this message translates to:
  /// **'Recalibrate now'**
  String get guideRecalibrateNow;

  /// No description provided for @guideRunAssistant.
  ///
  /// In en, this message translates to:
  /// **'Run Guiding Assistant'**
  String get guideRunAssistant;

  /// No description provided for @guideStopAssistant.
  ///
  /// In en, this message translates to:
  /// **'Stop Guiding Assistant'**
  String get guideStopAssistant;

  /// No description provided for @guideAssistantApply.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Apply 1 suggestion} other{Apply {count} suggestions}}'**
  String guideAssistantApply(int count);

  /// No description provided for @guideStopPlanFirst.
  ///
  /// In en, this message translates to:
  /// **'Stop the plan to use these.'**
  String get guideStopPlanFirst;

  /// No description provided for @guideStopGuidingFirst.
  ///
  /// In en, this message translates to:
  /// **'Stop guiding to use these.'**
  String get guideStopGuidingFirst;

  /// No description provided for @guideTabsGroup.
  ///
  /// In en, this message translates to:
  /// **'Guider page'**
  String get guideTabsGroup;

  /// No description provided for @guideMinimumMoveName.
  ///
  /// In en, this message translates to:
  /// **'Minimum move'**
  String get guideMinimumMoveName;

  /// No description provided for @guideStopLoopFirst.
  ///
  /// In en, this message translates to:
  /// **'Stop the guide loop to recalibrate.'**
  String get guideStopLoopFirst;

  /// No description provided for @guideAssistantCalibrateFirst.
  ///
  /// In en, this message translates to:
  /// **'Calibrate first: press Recalibrate, then run the Guiding Assistant.'**
  String get guideAssistantCalibrateFirst;

  /// No description provided for @guideAssistantNoStar.
  ///
  /// In en, this message translates to:
  /// **'The guider found no star to measure. Check the guide camera, then try again.'**
  String get guideAssistantNoStar;

  /// No description provided for @focusNudgePlanRunning.
  ///
  /// In en, this message translates to:
  /// **'Stop the plan to move the focuser.'**
  String get focusNudgePlanRunning;

  /// No description provided for @focusNudgeAutofocusRunning.
  ///
  /// In en, this message translates to:
  /// **'Autofocus has the focuser. Wait for it to finish, or cancel it.'**
  String get focusNudgeAutofocusRunning;

  /// No description provided for @guideAssistantFailedNoReason.
  ///
  /// In en, this message translates to:
  /// **'the guider gave no reason'**
  String get guideAssistantFailedNoReason;

  /// No description provided for @guideToolRecalibrate.
  ///
  /// In en, this message translates to:
  /// **'Recalibrate'**
  String get guideToolRecalibrate;

  /// No description provided for @guideToolCalibration.
  ///
  /// In en, this message translates to:
  /// **'Calibration'**
  String get guideToolCalibration;

  /// No description provided for @guideToolCalibrationWhat.
  ///
  /// In en, this message translates to:
  /// **'Measures again how the mount moves the guide star. Redo it after turning the camera or moving far in Dec.'**
  String get guideToolCalibrationWhat;

  /// No description provided for @guideToolCalibratedAt.
  ///
  /// In en, this message translates to:
  /// **'Calibrated at Dec {dec}'**
  String guideToolCalibratedAt(String dec);

  /// No description provided for @guideToolCalibrated.
  ///
  /// In en, this message translates to:
  /// **'Calibrated'**
  String get guideToolCalibrated;

  /// No description provided for @guideToolNotCalibrated.
  ///
  /// In en, this message translates to:
  /// **'Not calibrated. The next start calibrates first.'**
  String get guideToolNotCalibrated;

  /// No description provided for @guideToolAssistant.
  ///
  /// In en, this message translates to:
  /// **'Guiding Assistant'**
  String get guideToolAssistant;

  /// No description provided for @guideToolAssistantWhat.
  ///
  /// In en, this message translates to:
  /// **'Watches the star drift with guiding off, then suggests settings for this mount and sky.'**
  String get guideToolAssistantWhat;

  /// No description provided for @guideToolRun.
  ///
  /// In en, this message translates to:
  /// **'Run'**
  String get guideToolRun;

  /// No description provided for @guideToolRunAgain.
  ///
  /// In en, this message translates to:
  /// **'Run again'**
  String get guideToolRunAgain;

  /// No description provided for @guideToolStop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get guideToolStop;

  /// No description provided for @guideToolNotRun.
  ///
  /// In en, this message translates to:
  /// **'Not run yet'**
  String get guideToolNotRun;

  /// No description provided for @guideToolMeasuring.
  ///
  /// In en, this message translates to:
  /// **'Measuring drift…'**
  String get guideToolMeasuring;

  /// Simple Mode Guider panel, the calibration plot before the guider reports its first step
  ///
  /// In en, this message translates to:
  /// **'Waiting for the first step…'**
  String get guideCalibrationWaiting;

  /// Screen reader label of the Simple Mode Guider panel's calibration plot
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Calibration plot, 1 step} other{Calibration plot, {count} steps}}'**
  String guideCalibrationPlot(int count);

  /// Colour key of the calibration plot: the RA legs, West and East
  ///
  /// In en, this message translates to:
  /// **'RA (W/E)'**
  String get guideCalibrationKeyRa;

  /// Colour key of the calibration plot: the Dec legs, North and South
  ///
  /// In en, this message translates to:
  /// **'Dec (N/S)'**
  String get guideCalibrationKeyDec;

  /// Simple Mode status pill, the Guiding Assistant measuring; time is a countdown such as 01:30
  ///
  /// In en, this message translates to:
  /// **'{time} left'**
  String guideAssistantLeft(String time);

  /// No description provided for @guideToolDone.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{Done. Nothing to apply.} =1{Done. 1 suggestion to apply.} other{Done. {count} suggestions to apply.}}'**
  String guideToolDone(int count);

  /// A Guiding Assistant tip (not an alert): the guide star is wide, so the guide scope needs focusing by hand.
  ///
  /// In en, this message translates to:
  /// **'Guide camera looks out of focus: adjust the guide scope\'s focus for smaller stars.'**
  String get guideTipFocusGuideCamera;

  /// No description provided for @guideTipBrighterStar.
  ///
  /// In en, this message translates to:
  /// **'Guide star was faint: pick a brighter star or use a longer guide exposure.'**
  String get guideTipBrighterStar;

  /// No description provided for @guideTipPolarAlign.
  ///
  /// In en, this message translates to:
  /// **'Polar alignment could be better: run Polar Align for steadier guiding.'**
  String get guideTipPolarAlign;

  /// Guiding Assistant tip; measured is guideTipPolarAtLeast or guideTipPolarAbout
  ///
  /// In en, this message translates to:
  /// **'Guiding measured a polar error of {measured}: run Polar Align for steadier guiding.'**
  String guideTipPolarAlignMeasured(String measured);

  /// Guiding Assistant tip (#2519) when guiding measured over twice what Polar Align did; measured is guideTipPolarAtLeast or guideTipPolarAbout
  ///
  /// In en, this message translates to:
  /// **'Guiding measured a polar error of {measured}, but Polar Align said {align}. Check that the guide scope, the camera and their cables are tight, then run Polar Align again.'**
  String guideTipPolarAlignMuchMore(String measured, String align);

  /// Goes into the two tips above, for an error the guider gives as a lower bound
  ///
  /// In en, this message translates to:
  /// **'at least {value}'**
  String guideTipPolarAtLeast(String value);

  /// Goes into the two tips above
  ///
  /// In en, this message translates to:
  /// **'about {value}'**
  String guideTipPolarAbout(String value);

  /// No description provided for @guideTipRecalibrate.
  ///
  /// In en, this message translates to:
  /// **'The last guider calibration had a problem: recalibrate the guider.'**
  String get guideTipRecalibrate;

  /// No description provided for @guideTipBinGuideCamera.
  ///
  /// In en, this message translates to:
  /// **'Guide camera pixels are very small for this guide scope: try binning the guide camera.'**
  String get guideTipBinGuideCamera;

  /// No description provided for @guideToolFailed.
  ///
  /// In en, this message translates to:
  /// **'Last run failed: {reason}'**
  String guideToolFailed(String reason);

  /// No description provided for @guideToolCalibrateFirst.
  ///
  /// In en, this message translates to:
  /// **'Calibrate first: it needs a calibration to measure against.'**
  String get guideToolCalibrateFirst;

  /// No description provided for @guideSuggestExposure.
  ///
  /// In en, this message translates to:
  /// **'Guide exposure'**
  String get guideSuggestExposure;

  /// No description provided for @guideSuggestMinMoveRa.
  ///
  /// In en, this message translates to:
  /// **'RA minimum move'**
  String get guideSuggestMinMoveRa;

  /// No description provided for @guideSuggestMinMoveDec.
  ///
  /// In en, this message translates to:
  /// **'Dec minimum move'**
  String get guideSuggestMinMoveDec;

  /// No description provided for @guideSuggestDecBacklash.
  ///
  /// In en, this message translates to:
  /// **'Dec backlash compensation'**
  String get guideSuggestDecBacklash;

  /// No description provided for @guideSuggestDecAlgorithm.
  ///
  /// In en, this message translates to:
  /// **'Dec algorithm'**
  String get guideSuggestDecAlgorithm;

  /// No description provided for @focusNudgeIn.
  ///
  /// In en, this message translates to:
  /// **'Nudge in'**
  String get focusNudgeIn;

  /// No description provided for @focusNudgeOut.
  ///
  /// In en, this message translates to:
  /// **'Nudge out'**
  String get focusNudgeOut;

  /// No description provided for @focusNudgeStop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get focusNudgeStop;

  /// No description provided for @focusNudgeSteps.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 step} other{{count} steps}}'**
  String focusNudgeSteps(int count);

  /// No description provided for @focusMoveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t move the focuser'**
  String get focusMoveFailed;

  /// No description provided for @focusCalibrationSection.
  ///
  /// In en, this message translates to:
  /// **'Calibration'**
  String get focusCalibrationSection;

  /// No description provided for @focusCalibrationReset.
  ///
  /// In en, this message translates to:
  /// **'Reset focus calibration'**
  String get focusCalibrationReset;

  /// No description provided for @focusCalibrationResetHint.
  ///
  /// In en, this message translates to:
  /// **'The next autofocus runs a full sweep and calibrates again.'**
  String get focusCalibrationResetHint;

  /// No description provided for @focusCalibrationResetAsk.
  ///
  /// In en, this message translates to:
  /// **'Reset the focus calibration?'**
  String get focusCalibrationResetAsk;

  /// No description provided for @focusCalibrationResetCancel.
  ///
  /// In en, this message translates to:
  /// **'Keep it'**
  String get focusCalibrationResetCancel;

  /// No description provided for @focusCalibrationResetConfirm.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get focusCalibrationResetConfirm;

  /// No description provided for @focusCalibrationResetDone.
  ///
  /// In en, this message translates to:
  /// **'Focus calibration reset.'**
  String get focusCalibrationResetDone;

  /// No description provided for @focusCalibrationResetAction.
  ///
  /// In en, this message translates to:
  /// **'reset the focus calibration'**
  String get focusCalibrationResetAction;

  /// No description provided for @guideDecMode.
  ///
  /// In en, this message translates to:
  /// **'Dec guide mode'**
  String get guideDecMode;

  /// No description provided for @guideDecAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get guideDecAuto;

  /// No description provided for @guideDecNorth.
  ///
  /// In en, this message translates to:
  /// **'North'**
  String get guideDecNorth;

  /// No description provided for @guideDecSouth.
  ///
  /// In en, this message translates to:
  /// **'South'**
  String get guideDecSouth;

  /// Guide exposure picker value when the profile leaves it to the guider
  ///
  /// In en, this message translates to:
  /// **'The guider\'s own'**
  String get guideExposureOwn;

  /// Why Focus's shutter is greyed out on Auto with no focuser
  ///
  /// In en, this message translates to:
  /// **'Connect a focuser to autofocus, or focus by hand on Manual.'**
  String get focusNeedsFocuser;

  /// Why a greyed shutter can't start autofocus, the Bahtinov readout or polar alignment
  ///
  /// In en, this message translates to:
  /// **'The main camera is busy: wait for its frame, or stop it.'**
  String get shellMainCameraBusy;

  /// Sky Album screen: app bar title
  ///
  /// In en, this message translates to:
  /// **'Sky Album'**
  String get albumTitle;

  /// Sky Album: Book switch segment for the Messier catalog
  ///
  /// In en, this message translates to:
  /// **'Messier'**
  String get albumBookMessier;

  /// Sky Album: Book switch segment for the Caldwell catalog
  ///
  /// In en, this message translates to:
  /// **'Caldwell'**
  String get albumBookCaldwell;

  /// Sky Album: Book switch segment for the RCW catalog of southern emission nebulae (Rodgers, Campbell and Whiteoak); the abbreviation is the name in every language
  ///
  /// In en, this message translates to:
  /// **'RCW'**
  String get albumBookRcw;

  /// Sky Album: Book switch segment for the NGC catalog (New General Catalogue); the name is the same in every language
  ///
  /// In en, this message translates to:
  /// **'NGC'**
  String get albumBookNgc;

  /// Sky Album: Book switch segment for the IC catalog (Index Catalogue); the name is the same in every language
  ///
  /// In en, this message translates to:
  /// **'IC'**
  String get albumBookIc;

  /// Sky Album: Book switch segment for the Sharpless Sh2 catalog of HII regions; the name is the same in every language
  ///
  /// In en, this message translates to:
  /// **'Sharpless (Sh2)'**
  String get albumBookSharpless;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Galaxy'**
  String get dsoTypeGalaxy;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Galaxy pair'**
  String get dsoTypeGalaxyPair;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Galaxy triplet'**
  String get dsoTypeGalaxyTriplet;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Galaxy group'**
  String get dsoTypeGalaxyGroup;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Nebula'**
  String get dsoTypeNebula;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Emission nebula'**
  String get dsoTypeEmissionNebula;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Reflection nebula'**
  String get dsoTypeReflectionNebula;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Planetary nebula'**
  String get dsoTypePlanetaryNebula;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Supernova remnant'**
  String get dsoTypeSupernovaRemnant;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Cluster'**
  String get dsoTypeCluster;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Open cluster'**
  String get dsoTypeOpenCluster;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Globular cluster'**
  String get dsoTypeGlobularCluster;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Cluster + nebula'**
  String get dsoTypeClusterNebula;

  /// Deep-sky object type on a Sky Album card back's bio line
  ///
  /// In en, this message translates to:
  /// **'Object'**
  String get dsoTypeObject;

  /// Sky Album: label before the catalog filter chips (none selected shows every catalog)
  ///
  /// In en, this message translates to:
  /// **'Catalogs'**
  String get albumCatalogs;

  /// Sky Album: a catalog filter chip, the catalog's name and how many of its cards are collected, so a card in an unselected catalog still shows
  ///
  /// In en, this message translates to:
  /// **'{book} · {collected}'**
  String albumBookCount(String book, int collected);

  /// Sky Album header: cards collected (bronze or better) out of the Book's cards
  ///
  /// In en, this message translates to:
  /// **'{collected} / {total} collected'**
  String albumCollected(int collected, int total);

  /// Sky Album: bronze tier name (at least 15 min of lights)
  ///
  /// In en, this message translates to:
  /// **'Bronze'**
  String get albumTierBronze;

  /// Sky Album: silver tier name (1 h or more)
  ///
  /// In en, this message translates to:
  /// **'Silver'**
  String get albumTierSilver;

  /// Sky Album: gold tier name (5 h or more)
  ///
  /// In en, this message translates to:
  /// **'Gold'**
  String get albumTierGold;

  /// Sky Album header: per-tier count, e.g. 'Gold 3'
  ///
  /// In en, this message translates to:
  /// **'{tier} {count}'**
  String albumTierCount(String tier, int count);

  /// Sky Album: caption over the all-grey grid when no lights exist yet
  ///
  /// In en, this message translates to:
  /// **'Image a target to collect your first card'**
  String get albumEmpty;

  /// Sky Album: title of the shelf of missing cards Tonight's Sky ranks well tonight
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 missing card well placed tonight} other{{count} missing cards well placed tonight}}'**
  String albumShelfTitle(int count);

  /// Sky Album card back: shown instead of figures on a missing card
  ///
  /// In en, this message translates to:
  /// **'Not collected yet'**
  String get albumNotCollected;

  /// Sky Album card back: the card's catalog number over the Book's size, as on a trading card
  ///
  /// In en, this message translates to:
  /// **'{number} / {total}'**
  String albumSetNumber(int number, int total);

  /// Sky Album card back: stats table column, the observing night (evening date)
  ///
  /// In en, this message translates to:
  /// **'Night'**
  String get albumNight;

  /// Sky Album card back: stats table column, light frames that night
  ///
  /// In en, this message translates to:
  /// **'Lights'**
  String get albumLights;

  /// Sky Album card back: stats table column, the most common exposure length that night
  ///
  /// In en, this message translates to:
  /// **'Sub'**
  String get albumSub;

  /// Sky Album card back: stats table column, hours of exposure
  ///
  /// In en, this message translates to:
  /// **'Hours'**
  String get albumHours;

  /// Sky Album card back: the totals row's label with the full number of nights
  ///
  /// In en, this message translates to:
  /// **'Total · {nights, plural, =1{1 night} other{{nights} nights}}'**
  String albumNightsTotal(int nights);

  /// Sky Album card back: heading of the one-line fact about the object
  ///
  /// In en, this message translates to:
  /// **'Did you know?'**
  String get albumDidYouKnow;

  /// Sky Album card back: who made the card's picture; the licence name follows as a link. (cropped) marks it as changed, as CC BY asks
  ///
  /// In en, this message translates to:
  /// **'Art (cropped): {credit}'**
  String albumArtCredit(String credit);

  /// Sky Album card back: snackbar when the Art credit's licence link cannot be opened in a browser
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the license page'**
  String get albumArtCreditOpenFailed;

  /// Simple Mode menu tile: opens the Sky Album
  ///
  /// In en, this message translates to:
  /// **'Sky Album'**
  String get shellAlbum;

  /// Sky Album card back: action on a card with no lights; hands the object to the planner
  ///
  /// In en, this message translates to:
  /// **'Image this target'**
  String get albumImageThis;

  /// Sky Album card back: action on a card with lights, collected or not; hands the object to the planner
  ///
  /// In en, this message translates to:
  /// **'Add more time'**
  String get albumAddTime;

  /// Sky Album: error pill when the album rows fail to load
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the album: {reason}'**
  String albumLoadFailed(String reason);

  /// Sky Album: pill when no rig is saved, so no frames can be read
  ///
  /// In en, this message translates to:
  /// **'Connect to a rig to fill the album'**
  String get albumNoServer;

  /// Sky Album: screen-reader label of a card: catalog label, object name and its tier or 'Not collected yet'
  ///
  /// In en, this message translates to:
  /// **'{label} {name}, {state}'**
  String albumCardSemantics(String label, String name, String state);

  /// Sky Album: filter segment showing every card of the Book
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get albumFilterAll;

  /// Sky Album: filter segment showing only collected cards (bronze or better)
  ///
  /// In en, this message translates to:
  /// **'Collected'**
  String get albumFilterCollected;

  /// Sky Album: filter segment showing only cards not collected yet
  ///
  /// In en, this message translates to:
  /// **'Missing'**
  String get albumFilterMissing;

  /// Sky Album header: cards collected since the album was last opened
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 new card} other{{count} new cards}}'**
  String albumNewCards(int count);

  /// Sky Album header: cards that moved up a tier since the album was last opened
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 tier up} other{{count} tiers up}}'**
  String albumTiersUp(int count);

  /// Sky Album: said by screen readers after a new-shelf card's tier, for a card collected since the last open
  ///
  /// In en, this message translates to:
  /// **'new'**
  String get albumCardNew;

  /// Sky Album: said by screen readers after a new-shelf card's tier, for a card that moved up a tier since the last open
  ///
  /// In en, this message translates to:
  /// **'up a tier'**
  String get albumCardTierUp;

  /// Sky Album header after a sync brought cards; {changes} is albumNewCards and/or albumTiersUp joined by ' · '
  ///
  /// In en, this message translates to:
  /// **'{changes} since your last visit'**
  String albumSinceLastVisit(String changes);

  /// Setup wizard, Guiding step: shown under the Guide Camera picker (and holds Next) when it resolves to the same Alpaca device as the Main Camera
  ///
  /// In en, this message translates to:
  /// **'The Main Camera can\'t also be the Guide Camera. Guiding needs a separate Guide Camera, because two programs on one sensor break guiding. Pick another camera, or choose None.'**
  String get wizardGuideCameraIsMainCamera;

  /// Setup wizard (Guiding step), the guider setup dialog and Settings › Guider: shown while the profile has no guide camera. "None" is an entry of the list above it; two of the three lists show it in English
  ///
  /// In en, this message translates to:
  /// **'No guide camera picked. A new guider has no camera of its own, so guiding, guide-camera focus and polar alignment fail until you pick one. Pick \"None\" if this rig has no guide camera.'**
  String get guiderNoCameraWarning;

  /// Setup wizard finish note: the guider profile push failed, so the dark-library build was not started
  ///
  /// In en, this message translates to:
  /// **'Dark-library build skipped: the guider didn\'t take the new profile. Build it from the Guider panel once the profile push succeeds.'**
  String get wizardDarksSkippedPushFailed;

  /// Simple Mode Settings › Rig › Storage block: label above the disk's name
  ///
  /// In en, this message translates to:
  /// **'Frames are saved to'**
  String get shellStorageSavedTo;

  /// Storage page and disk chooser: name when no external disk is the store, and of a partition of the server's own disk that has no label
  ///
  /// In en, this message translates to:
  /// **'Internal storage'**
  String get shellStorageInternal;

  /// Simple Mode Settings › Rig › Storage block: free and total space
  ///
  /// In en, this message translates to:
  /// **'{free} free of {total}'**
  String shellStorageFreeOf(String free, String total);

  /// Simple Mode Settings › Rig › Storage block: red line, no space figures
  ///
  /// In en, this message translates to:
  /// **'No disk is plugged in. Frames can\'t be saved.'**
  String get shellStorageNotPlugged;

  /// Simple Mode Settings › Rig › Storage block: red line, the read failed
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the rig\'s storage. Frames can\'t be saved.'**
  String get shellStorageUnreadable;

  /// Simple Mode Settings › Rig › Storage block: red line, no free space
  ///
  /// In en, this message translates to:
  /// **'The disk is full. Frames can\'t be saved.'**
  String get shellStorageFull;

  /// Simple Mode Settings › Rig › Storage block: button, pick the disk frames are saved to
  ///
  /// In en, this message translates to:
  /// **'Choose disk'**
  String get shellStorageChoose;

  /// Simple Mode Settings › Rig › Storage block: button, safely remove the disk
  ///
  /// In en, this message translates to:
  /// **'Eject'**
  String get shellStorageEject;

  /// Simple Mode Settings › Rig › Storage block: button, check the disk's filesystem
  ///
  /// In en, this message translates to:
  /// **'Check disk'**
  String get shellStorageCheck;

  /// Simple Mode search panel: a setting's name as a result; should match its name in Settings
  ///
  /// In en, this message translates to:
  /// **'Storage'**
  String get searchSettingStorage;

  /// Simple Mode search panel: other words for Storage
  ///
  /// In en, this message translates to:
  /// **'disk drive frames save space eject usb'**
  String get searchWordsStorage;

  /// Camera window: the heading of the cooling fan choice (#1700)
  ///
  /// In en, this message translates to:
  /// **'Cooling fan'**
  String get coolingFan;

  /// Cooling fan choice: no fan is chosen
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get coolingFanNone;

  /// Cooling fan choice: the chosen switch isn't connected right now
  ///
  /// In en, this message translates to:
  /// **'Chosen fan (not connected)'**
  String get coolingFanNotConnected;

  /// Cooling fan caption when a fan is chosen
  ///
  /// In en, this message translates to:
  /// **'This fan starts with the cooler and cannot be turned off while the camera is cooling.'**
  String get coolingFanChosenNote;

  /// Cooling fan caption when no fan is chosen
  ///
  /// In en, this message translates to:
  /// **'No fan is chosen, so Ara does not run a fan with the cooler.'**
  String get coolingFanNoneNote;

  /// Error when the daemon didn't store the cooling fan choice
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the cooling fan'**
  String get coolingFanCouldntSave;

  /// Simple Mode pill asking once for the cooling fan
  ///
  /// In en, this message translates to:
  /// **'Choose your camera\'s cooling fan so it runs with the cooler.'**
  String get coolingFanAsk;

  /// Full UI one-time prompt for the cooling fan
  ///
  /// In en, this message translates to:
  /// **'Choose your camera\'s cooling fan in Settings › Camera so it runs with the cooler.'**
  String get coolingFanAskFullUi;

  /// Standard, the camera page: row
  ///
  /// In en, this message translates to:
  /// **'Sensor type'**
  String get cameraPanelSensorType;

  /// Standard, the camera page: a color sensor and its Bayer pattern, such as RGGB
  ///
  /// In en, this message translates to:
  /// **'Color ({pattern})'**
  String cameraPanelColor(String pattern);

  /// Standard, the camera page: a sensor without colors
  ///
  /// In en, this message translates to:
  /// **'Mono'**
  String get cameraPanelMono;

  /// Standard, the camera page: row
  ///
  /// In en, this message translates to:
  /// **'Gain range'**
  String get cameraPanelGainRange;

  /// Standard, the camera page: row
  ///
  /// In en, this message translates to:
  /// **'Offset range'**
  String get cameraPanelOffsetRange;

  /// Standard, the camera page: row
  ///
  /// In en, this message translates to:
  /// **'Max binning'**
  String get cameraPanelMaxBinning;

  /// Standard, the camera page: over the choices of the driver
  ///
  /// In en, this message translates to:
  /// **'Readout mode'**
  String get cameraPanelReadoutMode;

  /// Standard, the camera page: a camera without a cooler
  ///
  /// In en, this message translates to:
  /// **'Does not support cooling'**
  String get coolerNotSupported;

  /// Standard: header over the target temperatures
  ///
  /// In en, this message translates to:
  /// **'Cooling target'**
  String get coolerTargetHeader;

  /// Standard: over the choices of a target temperature
  ///
  /// In en, this message translates to:
  /// **'Target temperature (°C)'**
  String get coolerTargetLabel;

  /// Standard: field for a target temperature that is not among the choices
  ///
  /// In en, this message translates to:
  /// **'Custom (°C)'**
  String get coolerCustom;

  /// Standard: button beside coolerCustom
  ///
  /// In en, this message translates to:
  /// **'Set'**
  String get coolerSet;

  /// Standard, the camera page: header
  ///
  /// In en, this message translates to:
  /// **'Cooling'**
  String get coolerHeader;

  /// Standard, the camera page: row, in percent
  ///
  /// In en, this message translates to:
  /// **'Cooler power'**
  String get coolerPower;

  /// Standard, the camera page: row, the temperature the cooler goes to
  ///
  /// In en, this message translates to:
  /// **'Cooling to'**
  String get coolerCoolingTo;

  /// Standard: Set was pressed with no number in coolerCustom
  ///
  /// In en, this message translates to:
  /// **'Enter a target temperature.'**
  String get coolerEnterTarget;

  /// Standard, the camera page: the switch while the camera cools
  ///
  /// In en, this message translates to:
  /// **'Cooling fan (needed while cooling)'**
  String get coolingFanNeeded;

  /// Standard, the camera page: the fan was switched while another port changes
  ///
  /// In en, this message translates to:
  /// **'Another switch action is in progress.'**
  String get coolingFanBusy;

  /// Cooling fan pill's action: opens the Camera window
  ///
  /// In en, this message translates to:
  /// **'Choose'**
  String get coolingFanChoose;

  /// Cooling fan pill's dismiss action
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get coolingFanNotNow;

  /// Plan sheet: the flats choice for a profile set to ask
  ///
  /// In en, this message translates to:
  /// **'Flats'**
  String get planFlats;

  /// Plan sheet flats choice: no flats this run
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get planFlatsNone;

  /// Simple Mode Storage block: heading while the first read is out
  ///
  /// In en, this message translates to:
  /// **'Checking the disk…'**
  String get shellStorageReading;

  /// Simple Mode Storage block: heading when the read failed and no store is known
  ///
  /// In en, this message translates to:
  /// **'Unknown disk'**
  String get shellStorageUnknownDisk;

  /// Disk chooser title
  ///
  /// In en, this message translates to:
  /// **'Choose a disk for your frames'**
  String get storageDiskChooseTitle;

  /// Disk chooser: look for disks again
  ///
  /// In en, this message translates to:
  /// **'Rescan'**
  String get storageDiskRescan;

  /// Disk chooser: confirm the selected disk
  ///
  /// In en, this message translates to:
  /// **'Use Disk'**
  String get storageDiskUse;

  /// Disk chooser: confirm, erasing the disk
  ///
  /// In en, this message translates to:
  /// **'Erase and Use Disk'**
  String get storageDiskEraseUse;

  /// Disk chooser with no disks
  ///
  /// In en, this message translates to:
  /// **'No external disks found.\n\nConnect a USB drive or SSD to the server, then Rescan.'**
  String get storageDiskNoneFound;

  /// Disk chooser: the disk frames go to now
  ///
  /// In en, this message translates to:
  /// **'In use'**
  String get storageDiskInUse;

  /// Disk chooser: switch to reformat a working disk
  ///
  /// In en, this message translates to:
  /// **'Erase and change format'**
  String get storageDiskEraseChange;

  /// Disk chooser: under the reformat switch
  ///
  /// In en, this message translates to:
  /// **'This disk already works as a store ({fileSystem}). Turn this on only to reformat it — everything on it will be lost.'**
  String storageDiskEraseChangeNote(String fileSystem);

  /// Disk chooser: warning heading
  ///
  /// In en, this message translates to:
  /// **'This disk must be erased'**
  String get storageDiskMustErase;

  /// Disk chooser: why the disk must be erased
  ///
  /// In en, this message translates to:
  /// **'ARA saves frames in a format this disk doesn\'t use, so it has to be erased first. Everything on it will be lost.'**
  String get storageDiskMustEraseNote;

  /// Disk chooser: format option
  ///
  /// In en, this message translates to:
  /// **'exFAT — take the drive with you'**
  String get storageDiskExfat;

  /// Disk chooser: exFAT detail
  ///
  /// In en, this message translates to:
  /// **'Plugs straight into Windows and Mac at home. After a power cut, run Check disk.'**
  String get storageDiskExfatNote;

  /// Disk chooser: format option
  ///
  /// In en, this message translates to:
  /// **'ext4 — drive lives on the rig'**
  String get storageDiskExt4;

  /// Disk chooser: ext4 detail
  ///
  /// In en, this message translates to:
  /// **'Journaled (self-healing after power cuts). Readable on Linux computers; Windows and Mac can\'t read it — frames arrive there via the backup mirror.'**
  String get storageDiskExt4Note;

  /// Disk chooser: type the disk name before erasing
  ///
  /// In en, this message translates to:
  /// **'Type “{label}” to confirm:'**
  String storageDiskTypeLabel(String label);

  /// Disk chooser: the word ERASE is typed literally, keep it in English
  ///
  /// In en, this message translates to:
  /// **'This disk has no label — type ERASE to confirm:'**
  String get storageDiskTypeErase;

  /// Disk chooser: in progress
  ///
  /// In en, this message translates to:
  /// **'Erasing and connecting the disk…'**
  String get storageDiskErasing;

  /// Disk chooser: in progress
  ///
  /// In en, this message translates to:
  /// **'Connecting the disk…'**
  String get storageDiskConnecting;

  /// Disk chooser: done
  ///
  /// In en, this message translates to:
  /// **'{name} is now used for frames.'**
  String storageDiskNowUsed(String name);

  /// Disk chooser: after Couldn't
  ///
  /// In en, this message translates to:
  /// **'read the server\'s disks'**
  String get storageDiskReadAction;

  /// Use Disk failed
  ///
  /// In en, this message translates to:
  /// **'This disk needs to be erased before ARA can use it.'**
  String get storageConfigureNotExt4;

  /// Use Disk failed
  ///
  /// In en, this message translates to:
  /// **'The disk changed since the list was loaded. Rescan and try again.'**
  String get storageConfigureLabelMismatch;

  /// Use Disk failed
  ///
  /// In en, this message translates to:
  /// **'The disk frames are saved to now is in use, so ARA can\'t switch away from it. Close anything reading it, then try again.'**
  String get storageConfigurePreviousBusy;

  /// Use Disk failed
  ///
  /// In en, this message translates to:
  /// **'The disk is in use. Close anything reading it, then try again.'**
  String get storageConfigureBusy;

  /// Use Disk failed
  ///
  /// In en, this message translates to:
  /// **'That disk holds the server\'s operating system and can\'t be used.'**
  String get storageConfigureSystemDisk;

  /// Use Disk failed
  ///
  /// In en, this message translates to:
  /// **'The disk disconnected. Reconnect it and rescan.'**
  String get storageConfigureDisconnected;

  /// Use Disk failed
  ///
  /// In en, this message translates to:
  /// **'The server is missing part of its installation. Reinstall openastroara-server.'**
  String get storageConfigureHelperMissing;

  /// Use Disk failed
  ///
  /// In en, this message translates to:
  /// **'Erasing the disk failed. See the server log for details.'**
  String get storageConfigureMkfsFailed;

  /// Use Disk failed
  ///
  /// In en, this message translates to:
  /// **'The disk was prepared but could not be connected.'**
  String get storageConfigureMountFailed;

  /// Erase step: the frame count is loading
  ///
  /// In en, this message translates to:
  /// **'Checking what is on this disk…'**
  String get storageDiskContentsChecking;

  /// Erase step: what erasing would lose
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{This disk holds 1 frame, from {date}.} other{This disk holds {count} frames. The newest is from {date}.}}'**
  String storageDiskContentsFrames(int count, String date);

  /// Erase step: frames whose date the rig did not give
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{This disk holds 1 frame.} other{This disk holds {count} frames.}}'**
  String storageDiskContentsFramesUndated(int count);

  /// Erase step: the request for the disk's contents failed
  ///
  /// In en, this message translates to:
  /// **'ARA couldn\'t read what is on this disk. Erasing it loses everything on it.'**
  String get storageDiskContentsReadFailed;

  /// Erase step: a readable disk with no frames
  ///
  /// In en, this message translates to:
  /// **'There are no frames on this disk.'**
  String get storageDiskContentsNone;

  /// Erase step warning
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 frame has not been copied to another disk by ARA.} other{{count} frames have not been copied to another disk by ARA.}}'**
  String storageDiskContentsNotCopied(int count);

  /// Erase step: the disk's contents can't be read
  ///
  /// In en, this message translates to:
  /// **'ARA can\'t see what is on this disk while it isn\'t connected. Erasing it loses everything on it.'**
  String get storageDiskContentsUnknown;

  /// Use Disk or Erase failed: the server's kernel cannot mount exFAT
  ///
  /// In en, this message translates to:
  /// **'This server can\'t read exFAT drives. Erase the drive as ext4 and ARA can use it.'**
  String get storageConfigureExfatUnsupported;

  /// Disk detail line: a partition of the disk the server runs from
  ///
  /// In en, this message translates to:
  /// **'internal disk'**
  String get storageInternalBit;

  /// Disk detail line: a partition of the disk the server runs from, in a format Ara does not write; the reason is that format ("ntfs") or "not formatted"
  ///
  /// In en, this message translates to:
  /// **'can\'t be used ({reason}): Ara never erases the internal disk'**
  String storageInternalUnusable(String reason);

  /// Disk chooser: under the list when an eMMC or NVMe partition of the disk the server runs from is picked
  ///
  /// In en, this message translates to:
  /// **'This is the server\'s internal disk. Ara never erases it.'**
  String get storageInternalNote;

  /// Disk chooser: the question before frames go to a partition of the disk the server runs from, when that is an SD card or of unknown kind
  ///
  /// In en, this message translates to:
  /// **'Save frames to internal storage?'**
  String get storageInternalAskTitle;

  /// Disk chooser, that question's first sentence
  ///
  /// In en, this message translates to:
  /// **'The server runs from this disk, so saving frames to it all night is unusual.'**
  String get storageInternalAskBody;

  /// Disk chooser, that question's second sentence when the kind of disk is unknown; storageInternalWear follows
  ///
  /// In en, this message translates to:
  /// **'Ara can\'t tell what kind of disk this is, so it treats it as an SD card.'**
  String get storageInternalAskUnknown;

  /// Disk chooser, that question's yes
  ///
  /// In en, this message translates to:
  /// **'Use Anyway'**
  String get storageInternalUse;

  /// Storage page: frames are saved to the disk the server runs from; storageInternalWear follows
  ///
  /// In en, this message translates to:
  /// **'Frames are going to the server\'s internal storage.'**
  String get storageInternalNow;

  /// Storage page and disk chooser: why the disk the server runs from is no place for frames when it is an SD card
  ///
  /// In en, this message translates to:
  /// **'Sustained imaging wears out SD cards — choose an external drive and it will be reconnected automatically after every restart.'**
  String get storageInternalWear;

  /// Use Disk failed
  ///
  /// In en, this message translates to:
  /// **'Could not use {name}.'**
  String storageConfigureFailed(String name);

  /// Check disk question
  ///
  /// In en, this message translates to:
  /// **'Check the store drive?'**
  String get storageCheckTitle;

  /// Check disk question
  ///
  /// In en, this message translates to:
  /// **'The drive is briefly taken offline while its filesystem is verified and repaired if needed. Takes seconds to a couple of minutes; capture must be idle.'**
  String get storageCheckBody;

  /// Eject refused
  ///
  /// In en, this message translates to:
  /// **'No store drive to eject.'**
  String get storageNoDriveEject;

  /// Check disk refused
  ///
  /// In en, this message translates to:
  /// **'No store drive to check — connect one first.'**
  String get storageNoDriveCheck;

  /// Device chooser title
  ///
  /// In en, this message translates to:
  /// **'Choose {type}'**
  String deviceChooserTitle(String type);

  /// Device chooser: tooltip
  ///
  /// In en, this message translates to:
  /// **'Re-scan'**
  String get deviceChooserRescan;

  /// Device chooser: the manual filter wheel row
  ///
  /// In en, this message translates to:
  /// **'No driver: you swap filters by hand and Ara asks for each one'**
  String get deviceChooserManualWheel;

  /// Device chooser: empty
  ///
  /// In en, this message translates to:
  /// **'No devices found'**
  String get deviceChooserNoneTitle;

  /// Device chooser: empty
  ///
  /// In en, this message translates to:
  /// **'No Alpaca responder answered on Ara\'s subnet — most often AlpacaBridge (ARA\'s equipment hub) is not installed or its service is stopped. On Ara host, check:'**
  String get deviceChooserNoneBody;

  /// Device chooser: empty
  ///
  /// In en, this message translates to:
  /// **'A driver on another host must be reachable from Ara\'s subnet (UDP 32227).'**
  String get deviceChooserOtherHost;

  /// Device chooser: error
  ///
  /// In en, this message translates to:
  /// **'Discovery failed'**
  String get deviceChooserFailed;

  /// Device chooser: error
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get deviceChooserRetry;

  /// Standard, Devices pages: state chip of a device that connects
  ///
  /// In en, this message translates to:
  /// **'Connecting'**
  String get equipmentConnectingChip;

  /// Standard, Devices pages: state chip of a device in error
  ///
  /// In en, this message translates to:
  /// **'Error'**
  String get equipmentErrorChip;

  /// Standard, Devices pages: a tap on Connect, Disconnect or Remove was dropped
  ///
  /// In en, this message translates to:
  /// **'Another connect/disconnect is still in progress.'**
  String get equipmentBusy;

  /// Standard, Devices pages; device is the English name of its type
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the {device}: {reason}'**
  String equipmentUnread(String device, String reason);

  /// Standard, Devices pages
  ///
  /// In en, this message translates to:
  /// **'Server disconnected — device status is unavailable until the connection is restored.'**
  String get equipmentOffline;

  /// Standard, Devices pages: Reconnect on a rig that knows no device of the type; device is the English name of its type
  ///
  /// In en, this message translates to:
  /// **'No previous {device} to reconnect — use Connect… first.'**
  String equipmentNonePrevious(String device);

  /// Standard, Devices pages: tooltip while a device connects
  ///
  /// In en, this message translates to:
  /// **'Cancel connecting'**
  String get equipmentCancelConnecting;

  /// Standard, Devices pages: tooltip; device is the English name of its type
  ///
  /// In en, this message translates to:
  /// **'Remove this {device}'**
  String equipmentRemoveTip(String device);

  /// Standard, Devices pages: a known device that is not connected
  ///
  /// In en, this message translates to:
  /// **'Not connected.'**
  String get equipmentNotConnected;

  /// Standard, Devices pages: the question before a known device is dropped; device is the English name of its type
  ///
  /// In en, this message translates to:
  /// **'The {device} is dropped and will no longer auto-connect on boot. Connect it again any time via Connect….'**
  String equipmentRemoveBody(String device);

  /// Standard, Devices pages; device is the English name of its type
  ///
  /// In en, this message translates to:
  /// **'The server could not remove this {device} — it may need updating.'**
  String equipmentRemoveOld(String device);

  /// Follows errorCouldnt: Couldn't reconnect
  ///
  /// In en, this message translates to:
  /// **'reconnect'**
  String get equipmentActionReconnect;

  /// Follows errorCouldnt: Couldn't disconnect
  ///
  /// In en, this message translates to:
  /// **'disconnect'**
  String get equipmentActionDisconnect;

  /// Follows errorCouldnt: Couldn't remove
  ///
  /// In en, this message translates to:
  /// **'remove'**
  String get equipmentActionRemove;

  /// Standard, Switch page: title of the list
  ///
  /// In en, this message translates to:
  /// **'Connected switches'**
  String get switchesTitle;

  /// Standard, Switch page
  ///
  /// In en, this message translates to:
  /// **'Server disconnected — switch status is unavailable until the connection is restored.'**
  String get switchesOffline;

  /// Standard, Switch page
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the switch list: {reason}'**
  String switchesUnread(String reason);

  /// Standard, Switch page: Reconnect on a rig that knows no switch
  ///
  /// In en, this message translates to:
  /// **'No previous switches to reconnect — use “Add switch” first.'**
  String get switchesNonePrevious;

  /// Follows errorCouldnt: Couldn't reconnect switches
  ///
  /// In en, this message translates to:
  /// **'reconnect switches'**
  String get switchesActionReconnect;

  /// Follows errorCouldnt: Couldn't connect PowerBox
  ///
  /// In en, this message translates to:
  /// **'connect {name}'**
  String switchesActionConnectOne(String name);

  /// Standard, Switch page: a switch without a name, by its Alpaca device number
  ///
  /// In en, this message translates to:
  /// **'Switch {number}'**
  String switchUnnamed(int number);

  /// Standard, Switch page: a switch's Alpaca device number
  ///
  /// In en, this message translates to:
  /// **'device #{number}'**
  String switchNumber(int number);

  /// Standard, the Switch page: header, shown in capitals, over ports that cannot be set
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get switchUnavailable;

  /// Standard, the Switch page: header, shown in capitals, over volts, amps and the like
  ///
  /// In en, this message translates to:
  /// **'Readings'**
  String get switchReadings;

  /// Standard, the Switch page: beside the name of a sensor that is plugged in
  ///
  /// In en, this message translates to:
  /// **'Attached'**
  String get switchAttached;

  /// Standard, the Switch page: beside the name of a sensor that is not plugged in
  ///
  /// In en, this message translates to:
  /// **'Absent'**
  String get switchAbsent;

  /// Standard, the Switch page: beside an output that cannot be switched off
  ///
  /// In en, this message translates to:
  /// **'Always on'**
  String get switchAlwaysOn;

  /// Standard, the Switch page: over a slider
  ///
  /// In en, this message translates to:
  /// **'Output'**
  String get switchOutput;

  /// Standard, the Switch page: before the choices Auto, Manual and Switch
  ///
  /// In en, this message translates to:
  /// **'Mode'**
  String get switchMode;

  /// Standard, Switch page: tooltip
  ///
  /// In en, this message translates to:
  /// **'Remove this switch'**
  String get switchRemoveTip;

  /// Standard, Switch page
  ///
  /// In en, this message translates to:
  /// **'No ports reported by this switch.'**
  String get switchNoPorts;

  /// Standard, Switch page
  ///
  /// In en, this message translates to:
  /// **'Ports appear once the switch is connected.'**
  String get switchPortsLater;

  /// Standard, Switch page
  ///
  /// In en, this message translates to:
  /// **'The switch change wasn\'t sent — try again.'**
  String get switchNotSent;

  /// Follows errorCouldnt: Couldn't set Dew A
  ///
  /// In en, this message translates to:
  /// **'set {port}'**
  String switchActionSet(String port);

  /// Standard, Devices pages: title of the question before a known device is dropped
  ///
  /// In en, this message translates to:
  /// **'Remove {name}?'**
  String equipmentRemoveTitle(String name);

  /// Standard, a device card: button that opens the list of devices to pick one
  ///
  /// In en, this message translates to:
  /// **'Connect…'**
  String get equipmentConnect;

  /// A type of device inside a sentence, lower case; device is the type. Also the title of a card whose device has no name
  ///
  /// In en, this message translates to:
  /// **'{device, select, camera{camera} mount{mount} focuser{focuser} filterWheel{filter wheel} rotator{rotator} flatPanel{flat panel} dome{dome} weather{weather station} safetyMonitor{safety monitor} switchDevice{switch} other{device}}'**
  String equipmentTypeWord(String device);

  /// Both looks, the row of device icons at the top: name of the device; device is the type
  ///
  /// In en, this message translates to:
  /// **'{device, select, camera{Camera} mount{Mount} guider{Guider} focuser{Focuser} filterWheel{Filter Wheel} rotator{Rotator} flatPanel{Flat Panel} switchDevice{Switch} weather{Weather} safetyMonitor{Safety} dome{Dome} other{Device}}'**
  String equipmentChipName(String device);

  /// Standard, a device page: the card while no device of that type is connected; device is the type
  ///
  /// In en, this message translates to:
  /// **'{device, select, camera{No camera connected.} mount{No mount connected.} focuser{No focuser connected.} filterWheel{No filter wheel connected.} rotator{No rotator connected.} flatPanel{No flat panel connected.} dome{No dome connected.} weather{No weather station connected.} safetyMonitor{No safety monitor connected.} other{No device connected.}}'**
  String equipmentNone(String device);

  /// Standard, a device page: the rig could not read the connected device; device is the type
  ///
  /// In en, this message translates to:
  /// **'{device, select, camera{Camera read failed} mount{Mount read failed} focuser{Focuser read failed} filterWheel{Filter wheel read failed} rotator{Rotator read failed} flatPanel{Flat panel read failed} other{Device read failed}} — check the device.'**
  String equipmentReadFailed(String device);

  /// Standard, a device page: switch, the rig connects the device when it starts
  ///
  /// In en, this message translates to:
  /// **'Auto-connect on boot'**
  String get equipmentAutoConnect;

  /// Standard, a device page: under a value that is changed on another page. The names of the pages are the ones on the screen
  ///
  /// In en, this message translates to:
  /// **'Edit in Settings → Unattended running → When to stop'**
  String get equipmentEditStopRules;

  /// Standard, the flat panel page: under a value that is changed on another page. The names of the pages are the ones on the screen
  ///
  /// In en, this message translates to:
  /// **'Edit in Settings → Your night → Calibration'**
  String get equipmentEditCalibration;

  /// Standard, the weather page: when the station was read, in UTC
  ///
  /// In en, this message translates to:
  /// **'Updated: {time}'**
  String equipmentUpdatedAt(String time);

  /// Standard, the focuser and rotator pages: button beside the position to go to
  ///
  /// In en, this message translates to:
  /// **'Move'**
  String get equipmentMove;

  /// Standard, Switch page: the question before a switch is dropped
  ///
  /// In en, this message translates to:
  /// **'The switch is dropped from the list and will no longer auto-connect on boot. Reconnect it any time via Add switch.'**
  String get switchRemoveBody;

  /// Standard, Switch page: Connect on a switch the rig no longer knows
  ///
  /// In en, this message translates to:
  /// **'The server could not reconnect this switch — it may need updating; otherwise use Add switch.'**
  String get switchReconnectOld;

  /// Standard, Switch page: empty list
  ///
  /// In en, this message translates to:
  /// **'No switches connected'**
  String get switchesNone;

  /// Standard, Switch page: empty list
  ///
  /// In en, this message translates to:
  /// **'Use “Add switch” to discover and connect a power/relay box.'**
  String get switchesNoneHint;

  /// Device chooser: no rig
  ///
  /// In en, this message translates to:
  /// **'Not connected — connect to your rig to save this.'**
  String get deviceChooserNotConnected;

  /// Bug report review title
  ///
  /// In en, this message translates to:
  /// **'Before you share this bug report'**
  String get bugReviewTitle;

  /// Bug report review confirm
  ///
  /// In en, this message translates to:
  /// **'Download anyway'**
  String get bugReviewDownload;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'The bundle contains:'**
  String get bugReviewContains;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'• Ara\'s recent log files'**
  String get bugReviewNoSources;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'• your profile with coordinates, serial numbers, hostnames, usernames in paths, private network addresses and tokens scrubbed'**
  String get bugReviewProfileRedacted;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'• your profile with the site rounded to ~111 km — it may still include equipment credentials, API / notification tokens and network addresses'**
  String get bugReviewProfileCoarse;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'• your full profile — which may include equipment credentials, API / notification tokens, precise observatory coordinates, and network addresses'**
  String get bugReviewProfileFull;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'• system info, with this device\'s username scrubbed from its path'**
  String get bugReviewSystemRedacted;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'• system info, including this device\'s filesystem path'**
  String get bugReviewSystemFull;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'• this app\'s own error log, saved as a separate file beside the ZIP'**
  String get bugReviewClientLog;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'Approximate size: {size}.'**
  String bugReviewSize(String size);

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'Only share it with people you trust (e.g. the developers) — treat it like a password.'**
  String get bugReviewTrust;

  /// Bug report review: a source with no files
  ///
  /// In en, this message translates to:
  /// **'none'**
  String get bugReviewNone;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'1 file'**
  String get bugReviewOneFile;

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **'{count} files'**
  String bugReviewFiles(String count);

  /// Bug report review
  ///
  /// In en, this message translates to:
  /// **', the largest cut to their newest part'**
  String get bugReviewCut;

  /// Bug report source
  ///
  /// In en, this message translates to:
  /// **'Ara\'s own logs'**
  String get bugSourceAra;

  /// Bug report source
  ///
  /// In en, this message translates to:
  /// **'Ara\'s NINA-layer logs'**
  String get bugSourceAraNina;

  /// Bug report source
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge logs (camera, mount, focuser, wheel)'**
  String get bugSourceAlpacaBridge;

  /// Bug report source
  ///
  /// In en, this message translates to:
  /// **'guider (PHD2) debug and guide logs'**
  String get bugSourceGuider;

  /// Bug report source
  ///
  /// In en, this message translates to:
  /// **'package install history'**
  String get bugSourceSystem;

  /// Bug report source
  ///
  /// In en, this message translates to:
  /// **'system journal (Ara, AlpacaBridge, the guider, the kernel)'**
  String get bugSourceJournal;

  /// Takeover request title
  ///
  /// In en, this message translates to:
  /// **'{name} wants to connect'**
  String takeoverWants(String name);

  /// Takeover request
  ///
  /// In en, this message translates to:
  /// **'Only one client can control the observatory at a time. Allowing hands control to the other client and disconnects this one; the running sequence continues either way.'**
  String get takeoverDetail;

  /// Takeover request answer
  ///
  /// In en, this message translates to:
  /// **'Keep me connected'**
  String get takeoverKeep;

  /// Takeover request answer
  ///
  /// In en, this message translates to:
  /// **'Allow'**
  String get takeoverAllow;

  /// Manual filter swap title
  ///
  /// In en, this message translates to:
  /// **'Install the {target} filter'**
  String filterSwapInstall(String target);

  /// Manual filter swap
  ///
  /// In en, this message translates to:
  /// **'Swap in {target}, then confirm. A run waiting on it continues when you do.'**
  String filterSwapDetail(String target);

  /// Manual filter swap
  ///
  /// In en, this message translates to:
  /// **'Take out {current} and swap in {target}, then confirm. A run waiting on it continues when you do.'**
  String filterSwapDetailFrom(String current, String target);

  /// Manual filter swap answer
  ///
  /// In en, this message translates to:
  /// **'Cancel swap'**
  String get filterSwapCancel;

  /// Manual filter swap answer
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get filterSwapLater;

  /// Manual filter swap answer
  ///
  /// In en, this message translates to:
  /// **'{target} is in'**
  String filterSwapIsIn(String target);

  /// Manual filter swap failure
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t confirm the filter'**
  String get filterSwapCouldntConfirm;

  /// Standard, Filter wheel page of a wheel changed by hand: label of the filter that is in
  ///
  /// In en, this message translates to:
  /// **'Installed filter'**
  String get manualWheelInstalled;

  /// Standard, Filter wheel page of a wheel changed by hand
  ///
  /// In en, this message translates to:
  /// **'No filters yet. Name them under Filters below.'**
  String get manualWheelNoFilters;

  /// Standard, Filter wheel page of a wheel changed by hand: nobody said which filter is in
  ///
  /// In en, this message translates to:
  /// **'Tap the filter that is in the train now.'**
  String get manualWheelTap;

  /// Standard, Filter wheel page of a wheel changed by hand
  ///
  /// In en, this message translates to:
  /// **'Swapped by hand? Tap the filter that is in now.'**
  String get manualWheelSwapped;

  /// Manual filter swap failure
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t cancel the swap'**
  String get filterSwapCouldntCancel;

  /// Bug report card title
  ///
  /// In en, this message translates to:
  /// **'Send me a bug report'**
  String get bugCardTitle;

  /// Bug report card
  ///
  /// In en, this message translates to:
  /// **'Bundles the rig\'s logs (Ara, AlpacaBridge, the guider, the system journal) + your profile + system info into a ZIP you can attach to a report.'**
  String get bugCardBody;

  /// Bug report card: progress
  ///
  /// In en, this message translates to:
  /// **'Packing the logs on the rig… {size} read'**
  String bugCardPacking(String size);

  /// Bug report card: label before the range
  ///
  /// In en, this message translates to:
  /// **'Covers: '**
  String get bugCardCovers;

  /// Bug report card: label before the sharing mode
  ///
  /// In en, this message translates to:
  /// **'Sharing: '**
  String get bugCardSharing;

  /// Bug report card: sharing option
  ///
  /// In en, this message translates to:
  /// **'This app\'s error log'**
  String get bugCardAppLog;

  /// Bug report card: action
  ///
  /// In en, this message translates to:
  /// **'Prepare & download'**
  String get bugCardPrepare;

  /// Bug report card: action
  ///
  /// In en, this message translates to:
  /// **'Save client log'**
  String get bugCardSaveLog;

  /// Bug report range
  ///
  /// In en, this message translates to:
  /// **'Last night (whole rig)'**
  String get bugRangeNight;

  /// Bug report range
  ///
  /// In en, this message translates to:
  /// **'Last 3 days (whole rig)'**
  String get bugRange3Days;

  /// Bug report range
  ///
  /// In en, this message translates to:
  /// **'Last 7 days (whole rig)'**
  String get bugRange7Days;

  /// Bug report range
  ///
  /// In en, this message translates to:
  /// **'Ara logs only'**
  String get bugRangeAraOnly;

  /// Bug report sharing mode
  ///
  /// In en, this message translates to:
  /// **'Include everything'**
  String get bugModeFull;

  /// Bug report sharing mode
  ///
  /// In en, this message translates to:
  /// **'best for debugging'**
  String get bugModeFullNote;

  /// Bug report sharing mode
  ///
  /// In en, this message translates to:
  /// **'Coarse GPS only'**
  String get bugModeCoarse;

  /// Bug report sharing mode
  ///
  /// In en, this message translates to:
  /// **'site rounded to ~111 km'**
  String get bugModeCoarseNote;

  /// Bug report sharing mode
  ///
  /// In en, this message translates to:
  /// **'Redact all sensitive items'**
  String get bugModeRedacted;

  /// Bug report sharing mode
  ///
  /// In en, this message translates to:
  /// **'coordinates, serials, hostnames, usernames in paths, private IPs, tokens'**
  String get bugModeRedactedNote;

  /// Bug report: file dialog title
  ///
  /// In en, this message translates to:
  /// **'Choose where to save the bug report'**
  String get bugPickTitle;

  /// Bug report saved
  ///
  /// In en, this message translates to:
  /// **'Saved {name}'**
  String bugSaved(String name);

  /// Bug report and client log saved
  ///
  /// In en, this message translates to:
  /// **'Saved {name} and {log}'**
  String bugSavedBoth(String name, String log);

  /// Bug report failed
  ///
  /// In en, this message translates to:
  /// **'Bug report failed: {reason}'**
  String bugFailed(String reason);

  /// Bug report failure reason
  ///
  /// In en, this message translates to:
  /// **'the rig is still packing the logs; try again in a moment'**
  String get bugFailStillPacking;

  /// Bug report failure reason
  ///
  /// In en, this message translates to:
  /// **'the rig could not pack the logs'**
  String get bugFailCouldNotPack;

  /// Bug report failure reason
  ///
  /// In en, this message translates to:
  /// **'Ara took too long to respond.'**
  String get bugFailTimeout;

  /// Bug report failure reason
  ///
  /// In en, this message translates to:
  /// **'could not reach Ara.'**
  String get bugFailUnreachable;

  /// Bug report failure reason
  ///
  /// In en, this message translates to:
  /// **'Ara returned an error ({status}).'**
  String bugFailStatus(String status);

  /// Bug report failure reason
  ///
  /// In en, this message translates to:
  /// **'something went wrong talking to Ara.'**
  String get bugFailTalking;

  /// Bug report failure reason
  ///
  /// In en, this message translates to:
  /// **'an unexpected error occurred.'**
  String get bugFailUnexpected;

  /// Client log: file dialog title
  ///
  /// In en, this message translates to:
  /// **'Choose where to save the client log'**
  String get clientLogPickTitle;

  /// Client log saved
  ///
  /// In en, this message translates to:
  /// **'Saved {path}'**
  String clientLogSaved(String path);

  /// After Couldn't
  ///
  /// In en, this message translates to:
  /// **'save the log'**
  String get clientLogSaveAction;

  /// Eject result
  ///
  /// In en, this message translates to:
  /// **'Ejected — safe to unplug the drive.'**
  String get storageEjected;

  /// Eject result for a partition of the disk the server runs from: nobody unplugs that one
  ///
  /// In en, this message translates to:
  /// **'Ejected. Choose a disk before you save more frames.'**
  String get storageEjectedInternal;

  /// Eject result
  ///
  /// In en, this message translates to:
  /// **'The drive is busy — wait for writes to finish and try again.'**
  String get storageEjectBusy;

  /// Eject result
  ///
  /// In en, this message translates to:
  /// **'Eject failed: {reason}'**
  String storageEjectFailed(String reason);

  /// After Couldn't
  ///
  /// In en, this message translates to:
  /// **'eject the drive'**
  String get storageEjectAction;

  /// Check disk result; the quoted name is a full UI button
  ///
  /// In en, this message translates to:
  /// **'Disk checked — repairs were made. Worth re-running \"Find frames on disk\".'**
  String get storageCheckRepaired;

  /// Check disk result
  ///
  /// In en, this message translates to:
  /// **'Disk checked — clean.'**
  String get storageCheckClean;

  /// Check disk result
  ///
  /// In en, this message translates to:
  /// **'Check failed: {reason}'**
  String storageCheckFailed(String reason);

  /// After Couldn't
  ///
  /// In en, this message translates to:
  /// **'check the disk'**
  String get storageCheckAction;

  /// Another client took control
  ///
  /// In en, this message translates to:
  /// **'Session transferred'**
  String get sessionTransferredTitle;

  /// Another client took control
  ///
  /// In en, this message translates to:
  /// **'Another client took control of the observatory, so this client was disconnected. The running sequence is unaffected — it continues on Ara.'**
  String get sessionTransferredDetail;

  /// Check disk result in Simple Mode, which has no Find frames on disk button
  ///
  /// In en, this message translates to:
  /// **'Disk checked — repairs were made.'**
  String get storageCheckRepairedSimple;

  /// Disk detail line
  ///
  /// In en, this message translates to:
  /// **'not formatted'**
  String get storageDiskNotFormatted;

  /// Disk detail line
  ///
  /// In en, this message translates to:
  /// **'needs erasing ({fileSystem})'**
  String storageDiskNeedsErasing(String fileSystem);

  /// Disk detail line
  ///
  /// In en, this message translates to:
  /// **'in use at {path}'**
  String storageDiskInUseAt(String path);

  /// After Couldn't
  ///
  /// In en, this message translates to:
  /// **'find devices'**
  String get deviceChooserFindAction;

  /// Full UI: banner over the Stop Mount button while the mount moves, target not known
  ///
  /// In en, this message translates to:
  /// **'Mount is slewing'**
  String get stopMountSlewing;

  /// Full UI: banner over the Stop Mount button while the mount moves; position is e.g. RA 9.92h, Dec +69.1°
  ///
  /// In en, this message translates to:
  /// **'Mount is slewing to {position}'**
  String stopMountSlewingTo(String position);

  /// Full UI: the big red button while the mount moves; one press stops it
  ///
  /// In en, this message translates to:
  /// **'⛔ STOP MOUNT'**
  String get stopMountButton;

  /// Full UI: the big red button after the press, until the mount says it stopped
  ///
  /// In en, this message translates to:
  /// **'STOPPING…'**
  String get stopMountStopping;

  /// Full UI: Resume, Skip or End pressed in the mount-stopped window with no paused run
  ///
  /// In en, this message translates to:
  /// **'No paused run to act on — nothing was running, or the pause has not landed yet. Use the Sequence tab for sequence control.'**
  String get stopMountNoPausedRun;

  /// Mount-stopped window (full UI, after Stop Mount): title
  ///
  /// In en, this message translates to:
  /// **'Mount stopped at user request'**
  String get stopMountTitle;

  /// Mount-stopped window: where the mount halted, e.g. RA 9.57h, Dec +61.0°
  ///
  /// In en, this message translates to:
  /// **'Current position: {position}'**
  String stopMountPosition(String position);

  /// Mount-stopped window: the mount did not say where it halted
  ///
  /// In en, this message translates to:
  /// **'Current position: unknown'**
  String get stopMountPositionUnknown;

  /// Mount-stopped window: what goes on and what to check
  ///
  /// In en, this message translates to:
  /// **'Any running sequence pauses; a frame or flat set in progress finishes first. Cooler, guider, and other equipment are still running. Verify the mount is in a safe position before resuming.'**
  String get stopMountBody;

  /// Mount-stopped window: button that takes one 2 s picture and solves it. Nothing moves
  ///
  /// In en, this message translates to:
  /// **'Verify Position — show me an image'**
  String get stopMountVerify;

  /// Mount-stopped window: the Verify Position button while it works
  ///
  /// In en, this message translates to:
  /// **'Taking a 2 s image and solving…'**
  String get stopMountVerifying;

  /// Mount-stopped window: Verify Position with no rig connected
  ///
  /// In en, this message translates to:
  /// **'No server connection — cannot take a verification image.'**
  String get stopMountVerifyNoServer;

  /// Mount-stopped window: button
  ///
  /// In en, this message translates to:
  /// **'Resume sequence'**
  String get stopMountResume;

  /// Mount-stopped window: button that stops the paused run
  ///
  /// In en, this message translates to:
  /// **'End session'**
  String get stopMountEndSession;

  /// Mount-stopped window: button that closes it; the run stays paused
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get stopMountClose;

  /// V-curve chart: autofocus is running, no probe yet
  ///
  /// In en, this message translates to:
  /// **'Waiting for the first probe…'**
  String get focusChartFirstProbe;

  /// V-curve chart: nothing measured yet
  ///
  /// In en, this message translates to:
  /// **'Run autofocus to see the V-curve.'**
  String get focusChartEmpty;

  /// V-curve chart: bottom axis name
  ///
  /// In en, this message translates to:
  /// **'Focuser position'**
  String get focusChartPosition;

  /// V-curve chart: marker at the fitted best position
  ///
  /// In en, this message translates to:
  /// **'fit {position}'**
  String focusChartFit(int position);

  /// V-curve chart: marker at the calibrated best position
  ///
  /// In en, this message translates to:
  /// **'calibrated {position}'**
  String focusChartCalibrated(int position);

  /// V-curve chart: marker at the final focus position
  ///
  /// In en, this message translates to:
  /// **'focus {position}'**
  String focusChartFocus(int position);

  /// V-curve chart: in the tooltip of a probe, the light of its stars at the rim against the core; the sign says the side of focus
  ///
  /// In en, this message translates to:
  /// **'rim/core {asymmetry}'**
  String focusChartRimCore(String asymmetry);

  /// Guide camera focus chart: bottom axis name
  ///
  /// In en, this message translates to:
  /// **'frames'**
  String get focusChartFrames;

  /// Guide camera focus chart: marker at the smallest HFR so far
  ///
  /// In en, this message translates to:
  /// **'best {hfr}'**
  String focusChartBest(String hfr);

  /// Guide camera focus chart: nothing measured yet
  ///
  /// In en, this message translates to:
  /// **'The HFR trend appears after the first frames.'**
  String get guideFocusTrendEmpty;

  /// Guide camera focus chart: frames arrived without stars
  ///
  /// In en, this message translates to:
  /// **'No stars measured yet — point at a star field or lengthen the exposure.'**
  String get guideFocusTrendNoStars;

  /// Collimation card after autofocus: headline
  ///
  /// In en, this message translates to:
  /// **'Collimation looks good'**
  String get collimationGood;

  /// Collimation card after autofocus: headline
  ///
  /// In en, this message translates to:
  /// **'Slight miscollimation detected'**
  String get collimationSlight;

  /// Collimation card after autofocus: headline when the measured size is only a lower limit
  ///
  /// In en, this message translates to:
  /// **'Miscollimation detected, slight or more'**
  String get collimationSlightOrMore;

  /// Collimation card after autofocus: headline
  ///
  /// In en, this message translates to:
  /// **'Significant miscollimation — collimate before continuing'**
  String get collimationSignificant;

  /// Collimation card after autofocus: the measurement. An out-of-focus star is a ring with the dark shadow of the secondary mirror in its middle; hour is a clock position
  ///
  /// In en, this message translates to:
  /// **'The dark middle of the out-of-focus stars is {offset} % of the star\'s width off center, toward {hour} o\'clock in the picture ({count, plural, =1{1 star} other{{count} stars}}).'**
  String collimationDetail(String offset, int hour, int count);

  /// Collimation card after autofocus: takes the place of the number in collimationDetail and collimationSemantics when the measured size is only a lower limit
  ///
  /// In en, this message translates to:
  /// **'at least {offset}'**
  String collimationAtLeast(String offset);

  /// Collimation card after autofocus: under the headline collimationSlightOrMore
  ///
  /// In en, this message translates to:
  /// **'It can be more than slight: check the collimation before you continue.'**
  String get collimationCanBeMore;

  /// Collimation card after autofocus: which picture the clock position belongs to
  ///
  /// In en, this message translates to:
  /// **'Measured in the picture taken at focuser position {position}. On the other side of focus it can point the other way.'**
  String collimationPicture(int position);

  /// Collimation card after autofocus: spoken name of the drawing; hour is a clock position
  ///
  /// In en, this message translates to:
  /// **'Out-of-focus star with its dark middle {offset} percent off center, toward {hour} o\'clock'**
  String collimationSemantics(String offset, int hour);

  /// Collimation card after autofocus: advice
  ///
  /// In en, this message translates to:
  /// **'Nothing to do.'**
  String get collimationHintGood;

  /// Collimation card after autofocus: advice for these telescopes
  ///
  /// In en, this message translates to:
  /// **'On a Schmidt-Cassegrain, Maksutov or Ritchey-Chrétien this usually means the secondary mirror is tilted. Consult your scope\'s collimation procedure.'**
  String get collimationHintFolded;

  /// Collimation card after autofocus: advice for a Newtonian
  ///
  /// In en, this message translates to:
  /// **'On a Newtonian this usually means primary and/or secondary tilt. Consult your scope\'s collimation procedure.'**
  String get collimationHintNewtonian;

  /// Collimation card after autofocus: advice for a refractor
  ///
  /// In en, this message translates to:
  /// **'A refractor rarely shows a decentered donut; check for a tilted camera or a loose focuser before anything else.'**
  String get collimationHintRefractor;

  /// Collimation card after autofocus: advice for any other telescope
  ///
  /// In en, this message translates to:
  /// **'Consult your scope\'s collimation procedure.'**
  String get collimationHintOther;

  /// Simple Mode warning pill while the daemon's guider.calibration.failed diagnostic is open
  ///
  /// In en, this message translates to:
  /// **'The guider could not calibrate, so it is guiding on its earlier calibration. Guiding may be less accurate tonight.'**
  String get simpleGuiderCalibrationFailed;

  /// Simple Mode warning pill and camera-window caption while a cooler the daemon switched on does not respond (#2076)
  ///
  /// In en, this message translates to:
  /// **'Cooler not responding: is the camera\'s 12 V connected?'**
  String get simpleCoolerNotResponding;

  /// Simple Mode warning pill while the daemon's dew_formation diagnostic is open
  ///
  /// In en, this message translates to:
  /// **'Dew may be forming: stars are swelling at high humidity. Wipe the optics or turn on the dew heaters. Scheduled autofocus waits until it clears.'**
  String get simpleDewWarning;

  /// Simple Mode warning pill when a profile device goes into an error state (#1559); device is its type, e.g. Mount
  ///
  /// In en, this message translates to:
  /// **'{device} didn\'t connect. Check it\'s powered and plugged in, then Reconnect.'**
  String simpleDeviceDidNotConnect(String device);

  /// Title of Simple Mode's card while the rig link is down (#1559)
  ///
  /// In en, this message translates to:
  /// **'Connect to your rig'**
  String get simpleRigConnectTitle;

  /// Title of the same card during offline planning
  ///
  /// In en, this message translates to:
  /// **'Go online'**
  String get simpleRigGoOnline;

  /// Under the card title; rig is the session's rig name
  ///
  /// In en, this message translates to:
  /// **'The link to {rig} dropped. A running plan keeps going on the rig.'**
  String simpleRigDropped(String rig);

  /// Under the card title during offline planning
  ///
  /// In en, this message translates to:
  /// **'You are planning offline. Connect a rig to image.'**
  String get simpleRigOfflineHint;

  /// Card heading over the session's rig
  ///
  /// In en, this message translates to:
  /// **'This session'**
  String get simpleRigThisSession;

  /// Card heading over the other rigs
  ///
  /// In en, this message translates to:
  /// **'Other rigs'**
  String get simpleRigOthers;

  /// Card heading over the rigs when there is no session rig
  ///
  /// In en, this message translates to:
  /// **'Rigs'**
  String get simpleRigRigs;

  /// A rig row: found on the network now
  ///
  /// In en, this message translates to:
  /// **'Found'**
  String get simpleRigFound;

  /// A rig row: saved this session but not found on the network now
  ///
  /// In en, this message translates to:
  /// **'Saved, not seen now'**
  String get simpleRigSavedNotSeen;

  /// A rig row's button while its handshake runs
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get simpleRigConnecting;

  /// A rig row's button
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get simpleRigConnect;

  /// The card while discovery has found nothing
  ///
  /// In en, this message translates to:
  /// **'Looking for rigs on this network…'**
  String get simpleRigLooking;

  /// The card when a rig did not answer; address is host:port
  ///
  /// In en, this message translates to:
  /// **'No rig answered at {address}. Check the rig is on and on this network, or try its name.'**
  String simpleRigNoAnswer(String address);

  /// The card's button and field label for a rig discovery cannot see
  ///
  /// In en, this message translates to:
  /// **'Add by address'**
  String get simpleRigAddByAddress;

  /// Hint in the card's address field; made-up example address
  ///
  /// In en, this message translates to:
  /// **'astro-pi.local or 192.0.2.24'**
  String get simpleRigAddressHint;

  /// Error under the card's address field when the typed address cannot be read (#1559); made-up example address
  ///
  /// In en, this message translates to:
  /// **'Type the rig\'s name or address, for example astro-pi.local or 192.0.2.24:5555.'**
  String get simpleRigAddressInvalid;

  /// Mount window row: Parked / Unparked / Home (#1649)
  ///
  /// In en, this message translates to:
  /// **'Position'**
  String get deviceMountPosition;

  /// Mount window row: the mount's drive rate (#1649)
  ///
  /// In en, this message translates to:
  /// **'Tracking speed'**
  String get deviceTrackingSpeed;

  /// Standard, the mount page: header over the fields of a go-to
  ///
  /// In en, this message translates to:
  /// **'Manual control'**
  String get mountPanelManualControl;

  /// Standard, the mount page: row
  ///
  /// In en, this message translates to:
  /// **'RA (Right Ascension)'**
  String get mountPanelRa;

  /// Standard, the mount page: row
  ///
  /// In en, this message translates to:
  /// **'Dec (Declination)'**
  String get mountPanelDec;

  /// Standard, the mount page: row, where the last go-to was aimed; RA is right ascension
  ///
  /// In en, this message translates to:
  /// **'Target RA'**
  String get mountPanelTargetRa;

  /// Standard, the mount page: row, where the last go-to was aimed; Dec is declination
  ///
  /// In en, this message translates to:
  /// **'Target Dec'**
  String get mountPanelTargetDec;

  /// Standard, the mount page: the mount is on its way
  ///
  /// In en, this message translates to:
  /// **'Slewing…'**
  String get mountPanelSlewing;

  /// Standard, the mount page: field, right ascension in hours, in JNow: coordinates of today's sky
  ///
  /// In en, this message translates to:
  /// **'RA (h, JNow)'**
  String get mountPanelRaField;

  /// Standard, the mount page: field, declination in degrees, in JNow: coordinates of today's sky
  ///
  /// In en, this message translates to:
  /// **'Dec (°, JNow)'**
  String get mountPanelDecField;

  /// Standard, the mount page: button, the mount goes to the numbers in the fields
  ///
  /// In en, this message translates to:
  /// **'GoTo'**
  String get mountPanelGoTo;

  /// Standard, the mount page: GoTo with no such numbers in the fields
  ///
  /// In en, this message translates to:
  /// **'Enter RA 0–24 h and Dec −90 to 90°.'**
  String get mountPanelEnterRaDec;

  /// Standard, the mount page: title of the question before a go-to that stops a run
  ///
  /// In en, this message translates to:
  /// **'A run is in progress'**
  String get mountPanelRunTitle;

  /// Standard, the mount page: the question under mountPanelRunTitle
  ///
  /// In en, this message translates to:
  /// **'Slewing now stops guiding and pauses the run; it waits for you to resume it afterwards.'**
  String get mountPanelRunBody;

  /// Standard, the mount page: button that keeps the run as it is, no go-to
  ///
  /// In en, this message translates to:
  /// **'Leave the run'**
  String get mountPanelLeaveRun;

  /// Standard, the mount page: button that goes there and pauses the run
  ///
  /// In en, this message translates to:
  /// **'Slew anyway'**
  String get mountPanelSlewAnyway;

  /// Standard, the mount page: in place of the speeds
  ///
  /// In en, this message translates to:
  /// **'This mount reports no manual slew rates.'**
  String get mountPanelNoRates;

  /// Standard, the mount page: under the arrows
  ///
  /// In en, this message translates to:
  /// **'Hold a direction to move; release to stop. Center stops all motion.'**
  String get mountPanelPadHint;

  /// Tracking speed segment: the stars' rate
  ///
  /// In en, this message translates to:
  /// **'Sidereal'**
  String get trackingRateSidereal;

  /// Tracking speed segment: the Moon's rate
  ///
  /// In en, this message translates to:
  /// **'Lunar'**
  String get trackingRateLunar;

  /// Tracking speed segment: the Sun's rate
  ///
  /// In en, this message translates to:
  /// **'Solar'**
  String get trackingRateSolar;

  /// Tracking speed segment: the King rate (sidereal corrected for refraction)
  ///
  /// In en, this message translates to:
  /// **'King'**
  String get trackingRateKing;

  /// Mount window caption under Tracking speed when it is not Sidereal; rate is lower case (lunar, solar, King)
  ///
  /// In en, this message translates to:
  /// **'Tracking at the {rate} rate. Back to Sidereal for stars and galaxies.'**
  String deviceTrackingOffSidereal(String rate);

  /// Message pill when the mount refused a tracking speed
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t change the tracking speed'**
  String get deviceCouldntSetTrackingSpeed;

  /// Direction pad speed: 5 % of the mount's top speed
  ///
  /// In en, this message translates to:
  /// **'Slow'**
  String get padSlow;

  /// Direction pad speed: 25 % of the mount's top speed
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get padMedium;

  /// Direction pad speed: the mount's top speed
  ///
  /// In en, this message translates to:
  /// **'Fast'**
  String get padFast;

  /// Direction pad: what the speed segments choose (screen readers)
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get padSpeed;

  /// Direction pad button: north
  ///
  /// In en, this message translates to:
  /// **'N'**
  String get padNorth;

  /// Direction pad button: south
  ///
  /// In en, this message translates to:
  /// **'S'**
  String get padSouth;

  /// Direction pad button: east
  ///
  /// In en, this message translates to:
  /// **'E'**
  String get padEast;

  /// Direction pad button: west
  ///
  /// In en, this message translates to:
  /// **'W'**
  String get padWest;

  /// Direction pad button (screen readers)
  ///
  /// In en, this message translates to:
  /// **'Move north'**
  String get padMoveNorth;

  /// Direction pad button (screen readers)
  ///
  /// In en, this message translates to:
  /// **'Move south'**
  String get padMoveSouth;

  /// Direction pad button (screen readers)
  ///
  /// In en, this message translates to:
  /// **'Move east'**
  String get padMoveEast;

  /// Direction pad button (screen readers)
  ///
  /// In en, this message translates to:
  /// **'Move west'**
  String get padMoveWest;

  /// Direction pad button (screen readers)
  ///
  /// In en, this message translates to:
  /// **'Move north-east'**
  String get padMoveNorthEast;

  /// Direction pad button (screen readers)
  ///
  /// In en, this message translates to:
  /// **'Move north-west'**
  String get padMoveNorthWest;

  /// Direction pad button (screen readers)
  ///
  /// In en, this message translates to:
  /// **'Move south-east'**
  String get padMoveSouthEast;

  /// Direction pad button (screen readers)
  ///
  /// In en, this message translates to:
  /// **'Move south-west'**
  String get padMoveSouthWest;

  /// Direction pad centre button (screen readers)
  ///
  /// In en, this message translates to:
  /// **'Stop the mount'**
  String get padStopMount;

  /// Direction pad: why it is off while the mount is parked
  ///
  /// In en, this message translates to:
  /// **'Unpark to move the mount'**
  String get padUnparkToMove;

  /// Direction pad: why it is off while the plan is imaging
  ///
  /// In en, this message translates to:
  /// **'Pause the plan to move the mount'**
  String get padPausePlan;

  /// Direction pad: why it is off until the rig has said whether a plan runs
  ///
  /// In en, this message translates to:
  /// **'Checking for a running plan'**
  String get padCheckingPlan;

  /// Direction pad and Check: why they are off while polar alignment runs
  ///
  /// In en, this message translates to:
  /// **'Polar alignment is running'**
  String get padPolarRunning;

  /// Direction pad: why it is off while the Guider guides
  ///
  /// In en, this message translates to:
  /// **'Stop guiding to move the mount'**
  String get padStopGuiding;

  /// Direction pad: directions are off during a GoTo, Stop still works
  ///
  /// In en, this message translates to:
  /// **'Moving to a target: Stop ends it'**
  String get padSlewing;

  /// Mount window: the mount reports no manual rates
  ///
  /// In en, this message translates to:
  /// **'This mount can\'t be moved by hand'**
  String get padNoRates;

  /// Mount window: caption over the mount's RA/Dec (#1650)
  ///
  /// In en, this message translates to:
  /// **'Pointing'**
  String get pointingLabel;

  /// Mount window: caption over the solved RA/Dec after Check
  ///
  /// In en, this message translates to:
  /// **'Pointing (solved)'**
  String get pointingSolved;

  /// Mount window button: take a quick frame and plate-solve it
  ///
  /// In en, this message translates to:
  /// **'Check'**
  String get pointingCheck;

  /// Screen-reader hint of the Check button
  ///
  /// In en, this message translates to:
  /// **'Take a quick frame and plate-solve it'**
  String get pointingCheckHint;

  /// Mount window: while Check runs
  ///
  /// In en, this message translates to:
  /// **'Taking a frame and solving…'**
  String get pointingSolving;

  /// Mount window: how far the solve is from the Target ("2.4′ from M 31")
  ///
  /// In en, this message translates to:
  /// **'{separation} from {target}'**
  String pointingFrom(String separation, String target);

  /// Mount window: how far the solve is from where the mount was sent, no Target matched
  ///
  /// In en, this message translates to:
  /// **'{separation} from the last go-to'**
  String pointingFromLastGoto(String separation);

  /// Mount window: the solve is within 1′ of the Target
  ///
  /// In en, this message translates to:
  /// **'On target'**
  String get pointingOnTarget;

  /// Mount window caption: the solve against the mount's own position
  ///
  /// In en, this message translates to:
  /// **'Mount reports {separation} off'**
  String pointingMountOff(String separation);

  /// Mount window caption: Check synced the rotator's sky angle
  ///
  /// In en, this message translates to:
  /// **'Rotator synced to {angle}'**
  String pointingRotatorSynced(String angle);

  /// Mount window: Check's solve failed
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t solve this frame'**
  String get pointingCouldntSolve;

  /// Mount window button: slew and center on the Target by repeated solves
  ///
  /// In en, this message translates to:
  /// **'Center'**
  String get pointingCentre;

  /// Mount window: while Center runs
  ///
  /// In en, this message translates to:
  /// **'Centering…'**
  String get pointingCentring;

  /// Mount window button: sync the mount to the solved position
  ///
  /// In en, this message translates to:
  /// **'Sync'**
  String get pointingSync;

  /// Mount window: Sync done, until the next Check
  ///
  /// In en, this message translates to:
  /// **'Synced'**
  String get pointingSynced;

  /// Result pill after Sync
  ///
  /// In en, this message translates to:
  /// **'The mount is synced to the solved position'**
  String get pointingSyncedPill;

  /// Error pill when Sync was refused
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t sync the mount'**
  String get pointingCouldntSync;

  /// Mount window: Center failed
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t center'**
  String get pointingCouldntCentre;

  /// Mount window button after a solver error
  ///
  /// In en, this message translates to:
  /// **'Plate solving settings'**
  String get pointingOpenPlateSolving;

  /// Mount window button after an optics error
  ///
  /// In en, this message translates to:
  /// **'Optics settings'**
  String get pointingOpenOptics;

  /// Mount window button when no camera can take the frame
  ///
  /// In en, this message translates to:
  /// **'Camera settings'**
  String get pointingOpenCamera;

  /// Mount window Check failure: the main camera is busy with an exposure; no settings fix it, so no button
  ///
  /// In en, this message translates to:
  /// **'The camera is taking another frame. Check again once it finishes.'**
  String get pointingCameraBusy;

  /// Mount window: asked when Home is tapped while a plan runs
  ///
  /// In en, this message translates to:
  /// **'A plan is running. Send the mount home anyway?'**
  String get devicePlanRunningHomeAnyway;

  /// Mount window button: send the mount home even though a plan runs
  ///
  /// In en, this message translates to:
  /// **'Home anyway'**
  String get deviceHomeAnyway;

  /// Mount window: why Check is off with no main camera
  ///
  /// In en, this message translates to:
  /// **'Connect the main camera to check where it points'**
  String get pointingNoCamera;

  /// Simple Mode's full-screen read-only view of the Session (#1724); menu tile
  ///
  /// In en, this message translates to:
  /// **'Monitor'**
  String get monitorTitle;

  /// Monitor: screen-reader label of this device's battery
  ///
  /// In en, this message translates to:
  /// **'This device\'s battery: {level} %'**
  String monitorBattery(int level);

  /// Monitor tile status word while the link to the rig is lost
  ///
  /// In en, this message translates to:
  /// **'Last known'**
  String get monitorLastKnown;

  /// Monitor top line: the link to the rig is lost, with how long ago
  ///
  /// In en, this message translates to:
  /// **'Lost contact with the rig · {age} ago'**
  String monitorLinkLost(String age);

  /// Monitor top line reason while the link is lost
  ///
  /// In en, this message translates to:
  /// **'A running plan carries on by itself on the rig.'**
  String get monitorLinkLostReason;

  /// Monitor top line: a device in the profile has dropped
  ///
  /// In en, this message translates to:
  /// **'{device} disconnected'**
  String monitorDeviceDropped(String device);

  /// Monitor top line reason: a device dropped
  ///
  /// In en, this message translates to:
  /// **'Reconnect it from its window. Tap its tile to open it.'**
  String get monitorDeviceDroppedReason;

  /// Monitor top line: the reads of a device in the profile fail, so its tile says Last known
  ///
  /// In en, this message translates to:
  /// **'{device} does not answer'**
  String monitorDeviceSilent(String device);

  /// Monitor top line reason: the reads of a device fail
  ///
  /// In en, this message translates to:
  /// **'Its tile shows the last known reading. Check the device.'**
  String get monitorDeviceSilentReason;

  /// Monitor's top line, under '{device} does not answer' when the app never got a reading of it, so there is no tile.
  ///
  /// In en, this message translates to:
  /// **'Check the device.'**
  String get monitorDeviceNeverReadReason;

  /// Monitor top line reason while Unsafe
  ///
  /// In en, this message translates to:
  /// **'The rig reacts as your safety settings say.'**
  String get monitorUnsafeReason;

  /// Monitor top line: the guide star is lost
  ///
  /// In en, this message translates to:
  /// **'Guide star lost'**
  String get monitorStarLost;

  /// Monitor top line reason: guide star lost
  ///
  /// In en, this message translates to:
  /// **'Often clouds passing. Ara holds the next frame until guiding is back.'**
  String get monitorStarLostReason;

  /// Monitor Guider tile status word
  ///
  /// In en, this message translates to:
  /// **'Star lost'**
  String get monitorStarLostWord;

  /// Monitor top line: the Queue won't fit on the disk
  ///
  /// In en, this message translates to:
  /// **'Low disk space · {free} free'**
  String monitorLowDisk(String free);

  /// Monitor top line reason: low disk
  ///
  /// In en, this message translates to:
  /// **'The queue\'s frames won\'t all fit. Free space or shorten the queue.'**
  String get monitorLowDiskReason;

  /// Monitor top line: the cooler can't hold its target
  ///
  /// In en, this message translates to:
  /// **'Cooler can\'t reach {target} · sensor at {sensor}'**
  String monitorCooler(String target, String sensor);

  /// Monitor top line reason: cooler
  ///
  /// In en, this message translates to:
  /// **'Frames still save, but they won\'t match your darks.'**
  String get monitorCoolerReason;

  /// Monitor top line reason during a meridian flip
  ///
  /// In en, this message translates to:
  /// **'Imaging carries on by itself when it is done.'**
  String get monitorFlippingReason;

  /// Monitor top line reason while waiting for the meridian flip
  ///
  /// In en, this message translates to:
  /// **'No frames until the mount flips.'**
  String get monitorWaitingForFlipReason;

  /// Monitor: the plan is paused (by the user or by Ara; the run state does not say which)
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get monitorPaused;

  /// Monitor top line: the plan is paused until the user acts
  ///
  /// In en, this message translates to:
  /// **'Plan paused · waiting for you'**
  String get monitorWaitingForYou;

  /// Monitor Now tile status word: paused until the user acts
  ///
  /// In en, this message translates to:
  /// **'Waiting for you'**
  String get monitorWaitingForYouWord;

  /// Monitor top line: a scheduled plan waits for its start
  ///
  /// In en, this message translates to:
  /// **'Waiting for dark · plan starts at {time}'**
  String monitorWaitingForDark(String time);

  /// Monitor top line reason: waiting for dark
  ///
  /// In en, this message translates to:
  /// **'Imaging starts on its own.'**
  String get monitorWaitingForDarkReason;

  /// Monitor top line: no plan
  ///
  /// In en, this message translates to:
  /// **'Rig ready · no plan running'**
  String get monitorNoPlan;

  /// Monitor top line reason: no plan
  ///
  /// In en, this message translates to:
  /// **'Start a plan and this screen fills in.'**
  String get monitorNoPlanReason;

  /// Monitor Now tile: no plan, in place of a countdown
  ///
  /// In en, this message translates to:
  /// **'No plan'**
  String get monitorNoPlanBig;

  /// Monitor Meridian flip tile with no active run
  ///
  /// In en, this message translates to:
  /// **'No plan running'**
  String get monitorNoPlanRunning;

  /// Monitor top line: all well
  ///
  /// In en, this message translates to:
  /// **'All good · imaging {target}'**
  String monitorAllGood(String target);

  /// Monitor top line reason: all well
  ///
  /// In en, this message translates to:
  /// **'Nothing needs you.'**
  String get monitorAllGoodReason;

  /// Monitor top line reason: all well, with the park time
  ///
  /// In en, this message translates to:
  /// **'Nothing needs you. The plan ends at {time}, then the mount parks.'**
  String monitorAllGoodParks(String time);

  /// Monitor tile: what the rig is doing
  ///
  /// In en, this message translates to:
  /// **'Now'**
  String get monitorNow;

  /// Monitor status word: working normally, not exposing
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get monitorRunning;

  /// Monitor Now tile status word during a meridian flip
  ///
  /// In en, this message translates to:
  /// **'Flipping'**
  String get monitorFlipping;

  /// Monitor Now tile status word: waiting to start
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get monitorWaiting;

  /// Monitor status word: nothing running
  ///
  /// In en, this message translates to:
  /// **'Idle'**
  String get monitorIdle;

  /// Monitor Now tile with no plan
  ///
  /// In en, this message translates to:
  /// **'Nothing running'**
  String get monitorNothingRunning;

  /// Monitor Now tile caption under the frame countdown
  ///
  /// In en, this message translates to:
  /// **'left in this frame'**
  String get monitorLeftInFrame;

  /// Monitor Now tile caption under a countdown to the plan's start
  ///
  /// In en, this message translates to:
  /// **'until the plan starts'**
  String get monitorUntilStart;

  /// Monitor Now tile caption under the meridian wait countdown
  ///
  /// In en, this message translates to:
  /// **'until the flip'**
  String get monitorUntilFlip;

  /// Monitor Now tile: progress on the Target
  ///
  /// In en, this message translates to:
  /// **'Frame {frame} of {frames} · about {left} left'**
  String monitorFrameOf(int frame, int frames, String left);

  /// Monitor Now tile: the upcoming steps
  ///
  /// In en, this message translates to:
  /// **'Up next'**
  String get monitorUpNext;

  /// Monitor Up next row: the next frame (the filter follows when the camera has one)
  ///
  /// In en, this message translates to:
  /// **'Frame {frame}'**
  String monitorUpFrame(int frame);

  /// Monitor Up next row: the park at the end
  ///
  /// In en, this message translates to:
  /// **'Mount parks'**
  String get monitorUpPark;

  /// Monitor Up next row whose time isn't known
  ///
  /// In en, this message translates to:
  /// **'then'**
  String get monitorThen;

  /// Monitor tile: the Target
  ///
  /// In en, this message translates to:
  /// **'Target'**
  String get monitorTarget;

  /// Monitor Target tile with no Target
  ///
  /// In en, this message translates to:
  /// **'No target picked'**
  String get monitorNoTarget;

  /// Monitor Target tile: when imaging this Target ends
  ///
  /// In en, this message translates to:
  /// **'Imaging to {time}'**
  String monitorImagingTo(String time);

  /// Monitor Target tile: maximum altitude tonight
  ///
  /// In en, this message translates to:
  /// **'max {alt}°'**
  String monitorMaxAltitude(String alt);

  /// Monitor Target tile: transit time
  ///
  /// In en, this message translates to:
  /// **'Transits {time}'**
  String monitorTransits(String time);

  /// Monitor Target tile: the Moon's illumination
  ///
  /// In en, this message translates to:
  /// **'Moon {pct} %'**
  String monitorMoon(int pct);

  /// Monitor Target tile status word
  ///
  /// In en, this message translates to:
  /// **'Tracking'**
  String get monitorTracking;

  /// Monitor Target tile status word
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get monitorQueued;

  /// Monitor Target tile status word
  ///
  /// In en, this message translates to:
  /// **'Parked'**
  String get monitorParked;

  /// Monitor Meridian flip tile status word: a flip is due
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get monitorFlipAutomatic;

  /// Monitor Meridian flip tile status word: waiting for the frame
  ///
  /// In en, this message translates to:
  /// **'Coming up'**
  String get monitorFlipComingUp;

  /// Monitor Meridian flip tile: when the flip is due
  ///
  /// In en, this message translates to:
  /// **'At {time}'**
  String monitorFlipAt(String time);

  /// Monitor Meridian flip tile: waiting for the exposure
  ///
  /// In en, this message translates to:
  /// **'Waits for the frame in hand, then flips'**
  String get monitorFlipWaitsForFrame;

  /// Monitor Meridian flip tile: auto flip off
  ///
  /// In en, this message translates to:
  /// **'Automatic flip is off'**
  String get monitorFlipOff;

  /// Monitor Meridian flip tile: none due tonight
  ///
  /// In en, this message translates to:
  /// **'No flip tonight'**
  String get monitorFlipNone;

  /// Monitor tile status word: the device dropped
  ///
  /// In en, this message translates to:
  /// **'Disconnected'**
  String get monitorDisconnected;

  /// Monitor Safety strip: since when, and for how long
  ///
  /// In en, this message translates to:
  /// **'Since {time} · {duration}'**
  String monitorSince(String time, String duration);

  /// Monitor Conditions tile status word
  ///
  /// In en, this message translates to:
  /// **'Past limit'**
  String get monitorPastLimit;

  /// Monitor Weather cell
  ///
  /// In en, this message translates to:
  /// **'Cloud'**
  String get monitorCloud;

  /// Monitor Weather cell
  ///
  /// In en, this message translates to:
  /// **'Sky quality'**
  String get monitorSkyQuality;

  /// Monitor Weather cell: air temperature
  ///
  /// In en, this message translates to:
  /// **'Air'**
  String get monitorAir;

  /// Monitor Weather cell: the margin over the dew point
  ///
  /// In en, this message translates to:
  /// **'Above dew point'**
  String get monitorDewMargin;

  /// Monitor Weather cell
  ///
  /// In en, this message translates to:
  /// **'Humidity'**
  String get monitorHumidity;

  /// Monitor Weather cell
  ///
  /// In en, this message translates to:
  /// **'Rain'**
  String get monitorRain;

  /// Monitor Weather cell
  ///
  /// In en, this message translates to:
  /// **'Wind'**
  String get monitorWind;

  /// Monitor Weather wind cell: the gusts
  ///
  /// In en, this message translates to:
  /// **'gusts {kmh}'**
  String monitorGusts(String kmh);

  /// Monitor Weather cell past its limit: the limit
  ///
  /// In en, this message translates to:
  /// **'limit {value}'**
  String monitorLimit(String value);

  /// Monitor Guider tile: the last dither's time
  ///
  /// In en, this message translates to:
  /// **'Last dither {time}'**
  String monitorLastDither(String time);

  /// Monitor Last frame reading
  ///
  /// In en, this message translates to:
  /// **'HFR'**
  String get monitorHfr;

  /// Monitor Last frame reading
  ///
  /// In en, this message translates to:
  /// **'Stars'**
  String get monitorStars;

  /// Monitor Last frame reading: the frame's median in ADU
  ///
  /// In en, this message translates to:
  /// **'Sky background'**
  String get monitorSkyBackground;

  /// Monitor Last frame reading: the share of clipped stars
  ///
  /// In en, this message translates to:
  /// **'Clipped stars'**
  String get monitorClippedStars;

  /// Monitor Conditions: label under the focuser's signed temperature change since the last autofocus, which ran at the given clock time
  ///
  /// In en, this message translates to:
  /// **'Autofocus {time}'**
  String monitorAutofocusAt(String time);

  /// Monitor Now tile: frames saved so far
  ///
  /// In en, this message translates to:
  /// **'{n} saved'**
  String monitorSaved(int n);

  /// Monitor tile, screen reader action (the long press): opens the window the tile belongs to
  ///
  /// In en, this message translates to:
  /// **'Open {window}'**
  String monitorOpenWindow(String window);

  /// Monitor tile, screen reader action (the tap): fills the grid with the tile
  ///
  /// In en, this message translates to:
  /// **'Enlarge'**
  String get monitorEnlarge;

  /// Monitor tile, screen reader action (the tap on the enlarged tile): back to the grid
  ///
  /// In en, this message translates to:
  /// **'Shrink'**
  String get monitorShrink;

  /// Monitor tile, screen reader state: the tile fills the grid
  ///
  /// In en, this message translates to:
  /// **'enlarged'**
  String get monitorEnlarged;

  /// Monitor graph tile: the reading the session started at
  ///
  /// In en, this message translates to:
  /// **'session start {value}'**
  String monitorStartedAt(String value);

  /// Monitor deviation flag: a reading's change against the session's own start
  ///
  /// In en, this message translates to:
  /// **'{metric} {pct} % since session start'**
  String monitorChangeSinceStart(String metric, String pct);

  /// Monitor graph tile status word: a reading moved 15 % or more the wrong way since session start
  ///
  /// In en, this message translates to:
  /// **'Drifting'**
  String get monitorDrifting;

  /// Monitor tile: weather with the camera and focuser temperatures
  ///
  /// In en, this message translates to:
  /// **'Conditions'**
  String get monitorConditions;

  /// Monitor Conditions tile: section heading
  ///
  /// In en, this message translates to:
  /// **'Camera and focuser'**
  String get monitorCameraAndFocuser;

  /// Monitor Conditions tile: the camera sensor's temperature
  ///
  /// In en, this message translates to:
  /// **'Sensor'**
  String get monitorSensor;

  /// Monitor Conditions tile: the cooler's power
  ///
  /// In en, this message translates to:
  /// **'Cooler power'**
  String get monitorCoolerPower;

  /// Monitor Conditions tile: the focuser's temperature
  ///
  /// In en, this message translates to:
  /// **'Focuser'**
  String get monitorFocuserTemp;

  /// Monitor altitude graph key: the plan's imaging span
  ///
  /// In en, this message translates to:
  /// **'Imaging {start} to {end}'**
  String monitorImagingSpan(String start, String end);

  /// Monitor tile: stars and sky background per saved frame
  ///
  /// In en, this message translates to:
  /// **'Stars · sky background'**
  String get monitorStarsAndSky;

  /// Monitor stars graph key: the sky background line has its own scale
  ///
  /// In en, this message translates to:
  /// **'Sky (own scale)'**
  String get monitorSkyOwnScale;

  /// Monitor guider tile: the session's guiding RMS graph
  ///
  /// In en, this message translates to:
  /// **'RMS per saved frame'**
  String get monitorRmsPerFrame;

  /// Monitor guider tile key: the live trace's fixed scale
  ///
  /// In en, this message translates to:
  /// **'fixed ±2.5″'**
  String get monitorFixedScale;

  /// Monitor Tonight timeline: the meridian flip's label
  ///
  /// In en, this message translates to:
  /// **'flip {time}'**
  String monitorFlipPin(String time);

  /// Monitor Tonight timeline: the mount park's label
  ///
  /// In en, this message translates to:
  /// **'park {time}'**
  String monitorParkPin(String time);

  /// Monitor tile: tonight's timeline
  ///
  /// In en, this message translates to:
  /// **'Tonight'**
  String get monitorTonight;

  /// Monitor Tonight tile: the dark and the time imaged so far
  ///
  /// In en, this message translates to:
  /// **'Dark {start} to {end} · {imaged} imaged'**
  String monitorDarkSpan(String start, String end, String imaged);

  /// Monitor Tonight tile with no site set
  ///
  /// In en, this message translates to:
  /// **'Set the site to see tonight\'s dark'**
  String get monitorNoDark;

  /// Monitor: what a screen reader announces when the link to the rig is lost (no age)
  ///
  /// In en, this message translates to:
  /// **'Lost contact with the rig'**
  String get monitorLinkLostShort;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'abort the capture'**
  String get actionAbortCapture;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'apply that to the selected frames'**
  String get actionApplyToFrames;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'build the calibration'**
  String get actionBuildCalibration;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'cancel the copy'**
  String get actionCancelCopy;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'check the disk for frames'**
  String get actionCheckDisk;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'clean the preview cache'**
  String get actionCleanPreviewCache;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'clean the sky photo cache'**
  String get actionCleanSkyPhotoCache;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'clear the ceiling'**
  String get actionClearCeiling;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'confirm the frame arrived'**
  String get actionConfirmFrame;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'connect'**
  String get actionConnect;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'download that'**
  String get actionDownload;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'export those frames'**
  String get actionExportFrames;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'generate the calibration'**
  String get actionGenerateCalibration;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'list the folders'**
  String get actionListFolders;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'load the dark library'**
  String get actionLoadDarkLibrary;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'load the fault history'**
  String get actionLoadFaults;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'load the frames'**
  String get actionLoadFrames;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'load your library'**
  String get actionLoadLibrary;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'load the logs'**
  String get actionLoadLogs;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'load your notifications'**
  String get actionLoadNotifications;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'load older logs'**
  String get actionLoadOlderLogs;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'load the preview'**
  String get actionLoadPreview;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'load the sessions'**
  String get actionLoadSessions;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'load your saved settings'**
  String get actionLoadSettings;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'look for equipment'**
  String get actionLookForEquipment;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'push the guider profile'**
  String get actionPushGuiderProfile;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'push the time'**
  String get actionPushTime;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'rate the frame'**
  String get actionRateFrame;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'read the camera'**
  String get actionReadCamera;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'read the server clock state'**
  String get actionReadClock;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'read the server\'s disks'**
  String get actionReadServerDisks;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'re-arm safety'**
  String get actionRearmSafety;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'refit the sky model'**
  String get actionRefitSkyModel;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'restart your rig'**
  String get actionRestartRig;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'cancel the restart'**
  String get actionCancelRestart;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'check whether a restart is waiting'**
  String get actionReadPendingRestart;

  /// Heading of the card on Logs & bug report that restarts Ara Server
  ///
  /// In en, this message translates to:
  /// **'Server maintenance'**
  String get serverRestartHeading;

  /// Button: Ara Server restarts as soon as nothing runs on the rig
  ///
  /// In en, this message translates to:
  /// **'Restart when idle'**
  String get serverRestartWhenIdle;

  /// In place of the Restart when idle button, beside Cancel, while such a restart waits
  ///
  /// In en, this message translates to:
  /// **'Restarts when the rig is idle'**
  String get serverRestartWaits;

  /// Message after Restart when idle, when something still runs on the rig
  ///
  /// In en, this message translates to:
  /// **'Queued — the server restarts when the rig is idle.'**
  String get serverRestartQueued;

  /// Message after Restart now, and after Restart when idle when nothing runs on the rig
  ///
  /// In en, this message translates to:
  /// **'Restart requested — reconnecting…'**
  String get serverRestartRequested;

  /// Button: asks, then restarts Ara Server at once
  ///
  /// In en, this message translates to:
  /// **'Restart now…'**
  String get serverRestartNow;

  /// Title of the question after Restart now…
  ///
  /// In en, this message translates to:
  /// **'Restart the server now?'**
  String get serverRestartNowTitle;

  /// The question after Restart now…
  ///
  /// In en, this message translates to:
  /// **'Any running sequence, capture or guiding session stops immediately. Ara reconnects on its own once the server is back (usually a few seconds).'**
  String get serverRestartNowBody;

  /// Button of the question that restarts Ara Server at once
  ///
  /// In en, this message translates to:
  /// **'Restart now'**
  String get serverRestartNowConfirm;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'resume the sequence'**
  String get actionResumeSequence;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'change the running plan'**
  String get actionChangeRunningPlan;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'save that'**
  String get actionSave;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'change that'**
  String get actionChangeThat;

  /// A device page: error message tail after "Couldn't "; lower-case verb, no period
  ///
  /// In en, this message translates to:
  /// **'move'**
  String get actionMoveIt;

  /// A device page: error message tail after "Couldn't "; lower-case verb, no period
  ///
  /// In en, this message translates to:
  /// **'sync'**
  String get actionSyncIt;

  /// A device page: error message tail after "Couldn't "; lower-case verb, no period
  ///
  /// In en, this message translates to:
  /// **'stop'**
  String get actionStopIt;

  /// The mount page: error message tail after "Couldn't "; lower-case verb, no period
  ///
  /// In en, this message translates to:
  /// **'park'**
  String get actionParkIt;

  /// The mount page: error message tail after "Couldn't "; lower-case verb, no period
  ///
  /// In en, this message translates to:
  /// **'unpark'**
  String get actionUnparkIt;

  /// The mount page: error message tail after "Couldn't "; lower-case verb, no period
  ///
  /// In en, this message translates to:
  /// **'home'**
  String get actionHomeIt;

  /// The mount page: error message tail after "Couldn't "; lower-case verb, no period
  ///
  /// In en, this message translates to:
  /// **'slew'**
  String get actionSlewIt;

  /// The mount page, an arrow held: error message tail after "Couldn't "; lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'nudge the mount'**
  String get actionNudgeMount;

  /// The mount page: error message tail after "Couldn't "; lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'set tracking'**
  String get actionSetTracking;

  /// The mount page: error message tail after "Couldn't "; lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'set the tracking speed'**
  String get actionSetTrackingSpeed;

  /// The dome page: error message tail after "Couldn't "; lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'set park position'**
  String get actionSetParkPosition;

  /// The rotator page: error message tail after "Couldn't "; lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'set reverse'**
  String get actionSetReverse;

  /// The camera page: error message tail after "Couldn't "; lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'set the fan'**
  String get actionSetFan;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'save the horizon skyline'**
  String get actionSaveHorizon;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'save the slot labels'**
  String get actionSaveSlotLabels;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'send the calibration choice'**
  String get actionSendCalibrationChoice;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'do that sequence action'**
  String get actionSequenceAction;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'solve the frame'**
  String get actionSolveFrame;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'work out which star database this rig needs'**
  String get actionStarDatabase;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'start the copy'**
  String get actionStartCopy;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'take that exposure'**
  String get actionTakeExposure;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'take the verification image'**
  String get actionTakeVerification;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'update the tag'**
  String get actionUpdateTag;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'back up that entry'**
  String get actionBackUpEntry;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'keep the backup stream going'**
  String get actionKeepBackupGoing;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'push the GPS fix'**
  String get actionPushGpsFix;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'rebuild the stats catalog'**
  String get actionRebuildStats;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'start copying frames'**
  String get actionStartCopyingFrames;

  /// Backup stream panel: transient transport trouble; reason is the already-readable error sentence
  ///
  /// In en, this message translates to:
  /// **'Backup stream hiccup: {reason}'**
  String backupStreamHiccup(String reason);

  /// Backup stream panel: one frame keeps failing; id is the frame id, reason the readable cause
  ///
  /// In en, this message translates to:
  /// **'Backup of {id} failing: {reason}'**
  String backupEntryFailing(String id, String reason);

  /// GPS on this computer: the receiver gave a fix but the rig rejected the push; reason is the readable error sentence
  ///
  /// In en, this message translates to:
  /// **'Fix read, but the rig refused it: {reason}'**
  String gpsFixRefused(String reason);

  /// GPS on this computer: appended to the refused-push message when the rig answers 422 (daemon too old); starts with a dash and a space
  ///
  /// In en, this message translates to:
  /// **' — update Ara Server on the rig; this version predates GPS on this computer.'**
  String get gpsDaemonTooOld;

  /// Night done / Calibration: dark frames are missing
  ///
  /// In en, this message translates to:
  /// **'Darks'**
  String get calibrationDarks;

  /// Night done / Calibration: bias frames are missing
  ///
  /// In en, this message translates to:
  /// **'Bias'**
  String get calibrationBias;

  /// Night done button: shoot the missing flats
  ///
  /// In en, this message translates to:
  /// **'Take flats'**
  String get calibrationTakeFlats;

  /// Night done button: shoot the missing darks and bias (asks for the lens cap first)
  ///
  /// In en, this message translates to:
  /// **'Take darks'**
  String get calibrationTakeDarks;

  /// Night done: the calibration run in progress, frames taken of planned
  ///
  /// In en, this message translates to:
  /// **'Calibration frames · {done} of {total}'**
  String calibrationTaking(int done, int total);

  /// Night done: the calibration run was stopped part-way, frames taken of planned
  ///
  /// In en, this message translates to:
  /// **'Stopped · {done} of {total}'**
  String calibrationStopped(int done, int total);

  /// Night done: the calibration run finished
  ///
  /// In en, this message translates to:
  /// **'Calibration frames done'**
  String get calibrationDone;

  /// Simple Mode, after Couldn't: generating or starting the calibration run failed
  ///
  /// In en, this message translates to:
  /// **'start the calibration frames'**
  String get calibrationActionShoot;

  /// Calibration mode (#1757): flats, darks and bias for the main camera and the Guide Camera's dark library; the mode grid's tile and the rail's name
  ///
  /// In en, this message translates to:
  /// **'Calibration'**
  String get shellModeCalibration;

  /// Calibration panel: the screen reader's name for the row of tabs
  ///
  /// In en, this message translates to:
  /// **'Calibration tabs'**
  String get calibrationTabsGroup;

  /// Calibration panel tab: flats per filter
  ///
  /// In en, this message translates to:
  /// **'Flats'**
  String get calibrationTabFlats;

  /// Calibration panel tab: darks and bias (no filters)
  ///
  /// In en, this message translates to:
  /// **'Darks & bias'**
  String get calibrationTabDarks;

  /// Calibration panel tab: the Guider's dark library and bad-pixel map
  ///
  /// In en, this message translates to:
  /// **'Guide Camera'**
  String get calibrationTabGuide;

  /// Calibration settings chip: how many calibration sets the latest plan's lights lack
  ///
  /// In en, this message translates to:
  /// **'{count} missing'**
  String calibrationChipMissing(int count);

  /// Calibration settings chip: the latest plan's lights have every calibration set
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get calibrationChipReady;

  /// Calibration settings chip: no plan has taken lights yet
  ///
  /// In en, this message translates to:
  /// **'No lights'**
  String get calibrationChipNoLights;

  /// Calibration panel: no plan has taken lights, so there is nothing to match; Darks & bias builds a dark library instead
  ///
  /// In en, this message translates to:
  /// **'No plan lights yet. Build a dark library to reuse for weeks.'**
  String get calibrationNoLightsYet;

  /// Calibration panel: this set has matching calibration frames
  ///
  /// In en, this message translates to:
  /// **'Covered'**
  String get calibrationCovered;

  /// Calibration panel: this set has no matching calibration frames
  ///
  /// In en, this message translates to:
  /// **'Missing'**
  String get calibrationMissing;

  /// Calibration panel, Flats: when the flats that count for this filter were shot
  ///
  /// In en, this message translates to:
  /// **'Flats from {date}'**
  String calibrationFlatsFrom(String date);

  /// Calibration: put the darks and bias in the Queue as one Calibration block after the last target
  ///
  /// In en, this message translates to:
  /// **'Add to queue'**
  String get calibrationAddToQueue;

  /// The dark library run's first step: the question its pill asks
  ///
  /// In en, this message translates to:
  /// **'Put the lens cap on the scope, then press Resume to take the darks.'**
  String get calibrationLensCapPrompt;

  /// Calibration: shooting asked while the Plan's run is going; the rig runs one at a time
  ///
  /// In en, this message translates to:
  /// **'A plan is running. Calibration would have to wait for it: add the darks and bias to the queue instead?'**
  String get calibrationPlanRunning;

  /// Calibration panel: shown while the Plan's run is going
  ///
  /// In en, this message translates to:
  /// **'A plan is running: calibration frames go in the queue.'**
  String get calibrationPlanRunningNote;

  /// Calibration question pill: leave it
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get calibrationNotNow;

  /// Calibration shutter: why it is off with no main camera
  ///
  /// In en, this message translates to:
  /// **'Connect the camera first.'**
  String get calibrationConnectCamera;

  /// Calibration shutter's spoken label while its run goes
  ///
  /// In en, this message translates to:
  /// **'Stop calibration'**
  String get calibrationShutterStop;

  /// Calibration, Flats: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to take the flats'**
  String get calibrationTapShutterFlats;

  /// Calibration, Darks & bias: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to take the darks and bias you need'**
  String get calibrationTapShutterDarks;

  /// Calibration, Guide Camera: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to take the guide camera\'s darks'**
  String get calibrationTapShutterGuideDarks;

  /// Calibration, Guide Camera with its darks built: hint in the middle of the screen before the first picture
  ///
  /// In en, this message translates to:
  /// **'Tap the shutter to map the guide camera\'s bad pixels'**
  String get calibrationTapShutterGuideDefects;

  /// Calibration shutter: why it is off when every set is covered
  ///
  /// In en, this message translates to:
  /// **'Nothing missing.'**
  String get calibrationNothingMissing;

  /// Calibration panel, Guide Camera: the Guider isn't connected
  ///
  /// In en, this message translates to:
  /// **'Connect Camera (Guide) in Settings › Devices to build its dark library and bad-pixel map.'**
  String get calibrationGuideNoGuider;

  /// Calibration panel, Guide Camera: the Guider's dark library
  ///
  /// In en, this message translates to:
  /// **'Dark library'**
  String get calibrationGuideDarks;

  /// Calibration panel, Guide Camera: the guide exposures the loaded dark library covers
  ///
  /// In en, this message translates to:
  /// **'Covers {min} to {max}'**
  String calibrationGuideCovers(String min, String max);

  /// Calibration panel, Guide Camera: no dark library or bad-pixel map yet
  ///
  /// In en, this message translates to:
  /// **'Not built'**
  String get calibrationGuideNotBuilt;

  /// Calibration › Guide Camera: the Guider's file status is being read
  ///
  /// In en, this message translates to:
  /// **'Checking the Guider\'s files…'**
  String get calibrationGuideChecking;

  /// Calibration › Guide Camera: the rig could not read the Guider's dark library and bad-pixel map status
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the Guider\'s files'**
  String get calibrationGuideUnread;

  /// Calibration › Guide Camera: under the unread line, why and what happens next
  ///
  /// In en, this message translates to:
  /// **'The Guider may be restarting. Ara reads them again when it is back.'**
  String get calibrationGuideUnreadNote;

  /// Calibration › Guide Camera: reads the Guider's file status again
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get calibrationGuideRetry;

  /// Calibration panel, Guide Camera: the Guider subtracts the darks / skips the bad pixels
  ///
  /// In en, this message translates to:
  /// **'Use while guiding'**
  String get calibrationGuideUse;

  /// Calibration panel, Guide Camera: build it again (after a gain or temperature change)
  ///
  /// In en, this message translates to:
  /// **'Rebuild'**
  String get calibrationGuideRebuild;

  /// Calibration panel, Guide Camera: delete the dark library
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get calibrationGuideDelete;

  /// Calibration, Guide Camera: the inline question before Delete removes the guider's dark library
  ///
  /// In en, this message translates to:
  /// **'Delete the dark library?'**
  String get calibrationGuideDeleteDarksTitle;

  /// Calibration, Guide Camera: the inline question before Delete removes the guider's bad-pixel map
  ///
  /// In en, this message translates to:
  /// **'Delete the bad-pixel map?'**
  String get calibrationGuideDeleteDefectsTitle;

  /// Calibration, Guide Camera: why Delete asks first
  ///
  /// In en, this message translates to:
  /// **'Building it again takes several minutes of frames with the guide scope covered.'**
  String get calibrationGuideDeleteBody;

  /// Calibration panel, Guide Camera: the Guider's defect map, so hot pixels aren't picked as guide stars
  ///
  /// In en, this message translates to:
  /// **'Bad-pixel map'**
  String get calibrationGuideDefect;

  /// Standard, Guider page, calibration files: a build was refused
  ///
  /// In en, this message translates to:
  /// **'Another calibration build is already running — wait for it to finish.'**
  String get guiderCalBuildRunning;

  /// Standard, Guider page, calibration files: a request was refused
  ///
  /// In en, this message translates to:
  /// **'The guider is not connected — connect it and try again.'**
  String get guiderCalNotConnected;

  /// Standard, Guider page, calibration files: a build was refused. “Apply to guider” is the button on the same page, which is not translated
  ///
  /// In en, this message translates to:
  /// **'The guider does not hold this profile\'s settings. Check the guider equipment and press “Apply to guider”, or reconnect the guider. Then try again.'**
  String get guiderCalOutOfStep;

  /// Standard, Guider page, calibration files: a request was refused without a reason
  ///
  /// In en, this message translates to:
  /// **'The guider server rejected the request — stop any active capture and try again.'**
  String get guiderCalRefused;

  /// Standard, Guider page, calibration files
  ///
  /// In en, this message translates to:
  /// **'The last guider request failed. Tap Refresh to recheck.'**
  String get guiderCalFailed;

  /// Standard, Guider page, calibration files: no guider
  ///
  /// In en, this message translates to:
  /// **'Connect the guider to manage calibration.'**
  String get guiderCalConnectFirst;

  /// Standard, Guider page, calibration files
  ///
  /// In en, this message translates to:
  /// **'Calibration status unavailable — tap Refresh.'**
  String get guiderCalUnavailable;

  /// Standard, Guider page, calibration files: the guide camera's bad-pixel map
  ///
  /// In en, this message translates to:
  /// **'Defect map'**
  String get guiderCalDefectMap;

  /// Standard, Guider page: title of the question before guide darks or a defect map are taken
  ///
  /// In en, this message translates to:
  /// **'Cover the scope'**
  String get guiderCalCoverTitle;

  /// Standard, Guider page: the question before guide darks or a defect map are taken
  ///
  /// In en, this message translates to:
  /// **'{what, select, defects{Building the defect map} other{Building the dark library}} captures dark frames — cap the guide scope (or close the flip-flat) first. Any light reaching the sensor silently corrupts every frame in the build.'**
  String guiderCalCoverBody(String what);

  /// Standard, Guider page: the button that starts the build
  ///
  /// In en, this message translates to:
  /// **'It\'s covered — build'**
  String get guiderCalCovered;

  /// Standard, Guider page: title of the question before a calibration file is deleted
  ///
  /// In en, this message translates to:
  /// **'{what, select, defects{Delete the defect map?} other{Delete the dark library?}}'**
  String guiderCalDeleteTitle(String what);

  /// Standard, Guider page: the question before a calibration file is deleted
  ///
  /// In en, this message translates to:
  /// **'This removes the stored {what, select, defects{defect map} other{dark library}} from the guider profile. Rebuilding it needs a covered scope and several minutes of capture.'**
  String guiderCalDeleteBody(String what);

  /// Standard, Guider page: how many darks the guider has loaded
  ///
  /// In en, this message translates to:
  /// **'{count} darks'**
  String guiderCalDarks(int count);

  /// Standard, Guider page: banner over the calibration files
  ///
  /// In en, this message translates to:
  /// **'Guide camera changed — the dark library may be stale. Rebuild recommended.'**
  String get guiderCalCameraChanged;

  /// Standard, Guider page: state of the dark library or the defect map
  ///
  /// In en, this message translates to:
  /// **'Not built'**
  String get guiderCalNotBuilt;

  /// Standard, Guider page: state of the dark library or the defect map
  ///
  /// In en, this message translates to:
  /// **'Loaded'**
  String get guiderCalLoaded;

  /// Standard, Guider page: state of the dark library or the defect map
  ///
  /// In en, this message translates to:
  /// **'Built (not loaded)'**
  String get guiderCalBuiltNotLoaded;

  /// Standard, Guider page: the switch beside the dark library or the defect map, for screen readers
  ///
  /// In en, this message translates to:
  /// **'{what} auto-load'**
  String guiderCalAutoLoad(String what);

  /// Standard, Guider page: under the bar of a build that runs
  ///
  /// In en, this message translates to:
  /// **'Building — keep the scope covered.'**
  String get guiderCalKeepCovered;

  /// Standard, Guider page: a build that failed; the guider's reason can follow after a colon
  ///
  /// In en, this message translates to:
  /// **'Build failed'**
  String get guiderCalBuildFailed;

  /// Standard, Guider page: the button that builds the dark library or the defect map
  ///
  /// In en, this message translates to:
  /// **'Build'**
  String get guiderCalBuild;

  /// Standard, Guider page: the Delete button, for screen readers
  ///
  /// In en, this message translates to:
  /// **'{what, select, defects{Delete defect map} other{Delete dark library}}'**
  String guiderCalDeleteLabel(String what);

  /// Calibration, Guide Camera: the question before a build (the frames must be dark)
  ///
  /// In en, this message translates to:
  /// **'Cover the guide scope, then build.'**
  String get calibrationGuideCover;

  /// Calibration, Guide Camera question: the guide scope is covered; build
  ///
  /// In en, this message translates to:
  /// **'Covered, build'**
  String get calibrationGuideCovered;

  /// Calibration panel, Guide Camera: builds are refused while guiding
  ///
  /// In en, this message translates to:
  /// **'Stop guiding to build: a plan would lose its guide star.'**
  String get calibrationGuideStopFirst;

  /// Calibration, Add to queue with no queue
  ///
  /// In en, this message translates to:
  /// **'Queue a target first: the darks and bias run after it.'**
  String get calibrationNoQueue;

  /// Calibration, Add to queue: the queue holds one Calibration block
  ///
  /// In en, this message translates to:
  /// **'The queue already has its calibration frames.'**
  String get calibrationAlreadyQueued;

  /// Simple Mode, after Couldn't: queuing the Calibration block failed
  ///
  /// In en, this message translates to:
  /// **'add the calibration frames to the queue'**
  String get calibrationActionQueue;

  /// Simple Mode, after Couldn't: building the dark library failed
  ///
  /// In en, this message translates to:
  /// **'build the dark library'**
  String get calibrationActionBuildLibrary;

  /// Simple Mode, after Couldn't: a Guide Camera tab action failed
  ///
  /// In en, this message translates to:
  /// **'change the guide camera\'s calibration'**
  String get calibrationActionGuide;

  /// Simple Mode search: words (never shown) that find the Calibration mode; space-separated, lower case
  ///
  /// In en, this message translates to:
  /// **'flats darks bias calibration frames dark library'**
  String get searchCalibrationWords;

  /// Simple Focus panel: the third routine beside Auto and Manual, which measures each filter's focus offset (keep it short, it shares a row)
  ///
  /// In en, this message translates to:
  /// **'Offsets'**
  String get focusOffsets;

  /// Simple Mode: the offset calibration routine's name, on its status pill and its search result
  ///
  /// In en, this message translates to:
  /// **'Focus offsets'**
  String get focusOffsetsTitle;

  /// Simple Mode status pill, Focus offsets: the filter being measured and which autofocus run of how many (e.g. OIII · 4 of 7)
  ///
  /// In en, this message translates to:
  /// **'{filter} · {index} of {count}'**
  String focusOffsetsProgress(String filter, int index, int count);

  /// Simple Focus panel, Offsets: what the routine does, before it starts
  ///
  /// In en, this message translates to:
  /// **'Point at a star field, pick the filters, then Start. Each filter is focused once, the reference before and after.'**
  String get focusOffsetsIntro;

  /// Simple Focus panel, Offsets: which filter the offsets are measured from, before the run
  ///
  /// In en, this message translates to:
  /// **'Offsets are measured from {filter}, the reference.'**
  String focusOffsetsReference(String filter);

  /// Simple Focus panel, Offsets filter picker: the reference filter's chip, always measured
  ///
  /// In en, this message translates to:
  /// **'{filter} · reference'**
  String focusOffsetsReferenceChip(String filter);

  /// Simple Focus panel, Offsets: the filter picker's caption
  ///
  /// In en, this message translates to:
  /// **'Filters to measure'**
  String get focusOffsetsPicker;

  /// Simple Mode shutter in Focus, Offsets: starts the calibration (screen-reader label)
  ///
  /// In en, this message translates to:
  /// **'Calibrate focus offsets'**
  String get focusOffsetsStart;

  /// Simple Mode shutter in Focus, Offsets while it runs: the red square stops it (screen-reader label)
  ///
  /// In en, this message translates to:
  /// **'Stop calibrating focus offsets'**
  String get focusOffsetsCancel;

  /// Simple Focus panel, Offsets: the run's headline while it measures a filter
  ///
  /// In en, this message translates to:
  /// **'Measuring {filter} · {index} of {count}'**
  String focusOffsetsMeasuring(String filter, int index, int count);

  /// Simple Focus panel, Offsets: the headline before the first measurement starts
  ///
  /// In en, this message translates to:
  /// **'Starting…'**
  String get focusOffsetsStarting;

  /// Simple Focus panel, Offsets: why it can't start while a plan runs
  ///
  /// In en, this message translates to:
  /// **'Wait for the plan to finish: calibrating changes filters and focus.'**
  String get focusOffsetsPlanRunning;

  /// Simple Focus panel, Offsets: why it can't start while autofocus, the Bahtinov readout or guide-camera focus runs
  ///
  /// In en, this message translates to:
  /// **'Wait for the other focus routine to finish.'**
  String get focusOffsetsFocusBusy;

  /// Simple Focus panel, Offsets: why it can't start, no camera connected
  ///
  /// In en, this message translates to:
  /// **'Connect the camera to calibrate focus offsets.'**
  String get focusOffsetsNeedsCamera;

  /// Simple Focus panel, Offsets: why it can't start, no focuser connected
  ///
  /// In en, this message translates to:
  /// **'Connect the focuser to calibrate focus offsets.'**
  String get focusOffsetsNeedsFocuser;

  /// Simple Focus panel, Offsets: why it can't start, no filter wheel connected
  ///
  /// In en, this message translates to:
  /// **'Connect the filter wheel to calibrate focus offsets.'**
  String get focusOffsetsNeedsWheel;

  /// Simple Focus panel, Offsets: why it can't start with the manual filter wheel
  ///
  /// In en, this message translates to:
  /// **'Calibrating needs a motorised filter wheel: a manual one can\'t change filters by itself.'**
  String get focusOffsetsNeedsMotorisedWheel;

  /// Simple Focus panel, Offsets: why it can't start with a relative focuser
  ///
  /// In en, this message translates to:
  /// **'Calibrating needs an absolute focuser: a relative one has no positions to compare.'**
  String get focusOffsetsNeedsAbsoluteFocuser;

  /// Simple Focus panel, Offsets: why it can't start with only the reference picked
  ///
  /// In en, this message translates to:
  /// **'Pick at least one filter besides the reference.'**
  String get focusOffsetsPickOne;

  /// Simple Focus panel, Offsets: the finished run's headline
  ///
  /// In en, this message translates to:
  /// **'Offsets measured'**
  String get focusOffsetsResults;

  /// Simple Focus panel, Offsets: the headline after the run was stopped
  ///
  /// In en, this message translates to:
  /// **'Stopped. Your saved offsets are unchanged.'**
  String get focusOffsetsStopped;

  /// Simple Focus panel, Offsets: the headline after the run failed (the reason follows)
  ///
  /// In en, this message translates to:
  /// **'The calibration failed. Your saved offsets are unchanged.'**
  String get focusOffsetsFailed;

  /// Simple Focus panel, Offsets results table: the filter column
  ///
  /// In en, this message translates to:
  /// **'Filter'**
  String get focusOffsetsColFilter;

  /// Simple Focus panel, Offsets results table: the offset column, in focuser steps
  ///
  /// In en, this message translates to:
  /// **'Offset'**
  String get focusOffsetsColOffset;

  /// Simple Focus panel, Offsets results table: the offset saved before this run
  ///
  /// In en, this message translates to:
  /// **'Before'**
  String get focusOffsetsColPrevious;

  /// Simple Focus panel, Offsets results table: a filter whose autofocus failed (the reason follows)
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get focusOffsetsRowFailed;

  /// Simple Focus panel, Offsets results table: a filter the run ended before
  ///
  /// In en, this message translates to:
  /// **'Not measured'**
  String get focusOffsetsRowSkipped;

  /// Simple Focus panel, Offsets results table: a filter not reached yet
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get focusOffsetsRowPending;

  /// Simple Focus panel, Offsets results table: a filter whose fit was weak, in the full UI's weak-fit words
  ///
  /// In en, this message translates to:
  /// **'Weak curve fit (R² {r2}): run again if the sky has settled.'**
  String focusOffsetsWeakFit(String r2);

  /// Simple Focus panel, Offsets results: the drift warning
  ///
  /// In en, this message translates to:
  /// **'The reference moved {steps} steps between its two runs, more than its critical focus zone ({cfz} steps). Run it again for steadier numbers.'**
  String focusOffsetsDrift(int steps, int cfz);

  /// Simple Focus panel, Offsets results: the reference's second run failed, so drift was not checked
  ///
  /// In en, this message translates to:
  /// **'Drift not checked: the reference\'s second run didn\'t measure.'**
  String get focusOffsetsDriftNotChecked;

  /// Simple Focus panel, Offsets results: keeps the measured offsets
  ///
  /// In en, this message translates to:
  /// **'Save offsets'**
  String get focusOffsetsSave;

  /// Simple Focus panel, Offsets results: throws the results away, the saved offsets stay
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get focusOffsetsDiscard;

  /// Simple Focus panel, Offsets: the hint after Save
  ///
  /// In en, this message translates to:
  /// **'Offsets saved. Ara uses them while \"Move the focuser by each filter\'s offset\" is on.'**
  String get focusOffsetsSaved;

  /// Simple Filter wheel window: the filter in place's saved focus offset, signed (e.g. Offset +42 steps)
  ///
  /// In en, this message translates to:
  /// **'Offset {offset} steps'**
  String deviceFocusOffset(String offset);

  /// Simple Mode search: words (never shown) that find the Focus offsets routine; space-separated, lower case
  ///
  /// In en, this message translates to:
  /// **'focus offsets filter offsets calibrate'**
  String get searchFocusOffsetsWords;

  /// Calibration panel, Flats: where the flats' light comes from (screen reader name of the two segments)
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get calibrationLightGroup;

  /// Calibration panel, Flats: an even light in front of the scope: a flat panel, a tablet screen or a light box
  ///
  /// In en, this message translates to:
  /// **'Panel or screen'**
  String get calibrationLightFront;

  /// Calibration panel, Flats: the flats wait for twilight and use the sky
  ///
  /// In en, this message translates to:
  /// **'Twilight sky'**
  String get calibrationLightSky;

  /// Calibration panel, Flats: a flat panel is connected, so the run turns it on
  ///
  /// In en, this message translates to:
  /// **'The flat panel lights itself.'**
  String get calibrationLightPanelNote;

  /// Calibration panel, Flats: no panel device, so a hand-held light (a tablet, a light box) is asked for before the flats
  ///
  /// In en, this message translates to:
  /// **'No flat panel connected: the run asks you to put a screen or light box over the scope first.'**
  String get calibrationLightScreenNote;

  /// Calibration panel, Flats: twilight sky flats
  ///
  /// In en, this message translates to:
  /// **'The flats wait for twilight and use the sky.'**
  String get calibrationLightSkyNote;

  /// At every place that offers twilight sky flats, after a sentence that says when they start: the telescope will move, and where it will point. {direction} is a whole word from compassWord. Ara never unparks the mount for flats
  ///
  /// In en, this message translates to:
  /// **'The telescope moves then: it points {altitude}° up, toward the {direction}. If the mount is parked, unpark it first.'**
  String calibrationSkyMoves(int altitude, String direction);

  /// As calibrationSkyMoves, while the place in the settings is not read from the rig yet
  ///
  /// In en, this message translates to:
  /// **'The telescope moves then. If the mount is parked, unpark it first.'**
  String get calibrationSkyMovesUnread;

  /// Standard's question at the start of a run, 'Capture calibration frames tonight?'. calibrationSkyMoves follows it
  ///
  /// In en, this message translates to:
  /// **'When this sequence completes, Ara can take matching flats from tonight\'s session: every filter at tonight\'s focus, gain and offset. Panel flats start by themselves at the end (light your panel when notified). When the run ends after sunrise, it is too late for sky flats and Ara does not take them. Otherwise they start by themselves at the next dawn.'**
  String get calibrationAfterRunQuestion;

  /// Settings, Calibration: what the setting 'Capture calibration after a sequence' does. calibrationSkyMoves follows it
  ///
  /// In en, this message translates to:
  /// **'When a sequence completes, Ara can take matching flats from that night\'s own session: every filter at the night\'s focus, gain and offset. \"Ask\" asks once at each sequence start. Panel flats start by themselves when the run ends (light your panel when notified). When the run ends after sunrise, it is too late for sky flats and Ara does not take them. Otherwise they start by themselves at the next dawn.'**
  String get calibrationAfterRunAbout;

  /// The calibration run's first step with no flat panel: the question its pill asks before the flats
  ///
  /// In en, this message translates to:
  /// **'Put the screen or light box over the scope, then press Resume to take the flats.'**
  String get calibrationLightPrompt;

  /// Build dark library: label of the list of exposures. A language that writes 0,5 with a comma asks for a semicolon between the numbers
  ///
  /// In en, this message translates to:
  /// **'Exposures (s, comma-separated)'**
  String get calibrationDarkExposures;

  /// Build dark library: the list of exposures cannot be read. The sign between the numbers is the one calibrationDarkExposures asks for
  ///
  /// In en, this message translates to:
  /// **'Exposures: comma-separated seconds, e.g. 60, 300'**
  String get calibrationDarkExposuresBad;

  /// Build dark library: label of the list of sensor temperatures. The sign between the numbers is the one calibrationDarkExposures asks for
  ///
  /// In en, this message translates to:
  /// **'Sensor temperatures (°C, comma-separated)'**
  String get calibrationDarkTemperatures;

  /// Standard's flats window, Twilight sky picked: when the next twilight starts, at dusk (HH:MM, local)
  ///
  /// In en, this message translates to:
  /// **'Next twilight: dusk, from {time}.'**
  String calibrationNextTwilightDusk(String time);

  /// Standard's flats window, Twilight sky picked: when the next twilight starts, at dawn (HH:MM, local)
  ///
  /// In en, this message translates to:
  /// **'Next twilight: dawn, from {time}.'**
  String calibrationNextTwilightDawn(String time);

  /// Standard's flats window, Twilight sky picked: the sun is in twilight now
  ///
  /// In en, this message translates to:
  /// **'It is twilight now.'**
  String get calibrationTwilightNow;

  /// Standard's flats window: the main button with Twilight sky picked
  ///
  /// In en, this message translates to:
  /// **'Shoot at twilight'**
  String get calibrationShootAtTwilight;

  /// Calibration status pill: frames taken of planned in the calibration run
  ///
  /// In en, this message translates to:
  /// **'{done} of {total}'**
  String calibrationPillProgress(int done, int total);

  /// Status pill: the Guide Camera's dark library or bad-pixel map is being built, before the rig reports frames
  ///
  /// In en, this message translates to:
  /// **'Building…'**
  String get calibrationGuideBuilding;

  /// Status pill: the Guide Camera's dark library or bad-pixel map build, frames taken of planned
  ///
  /// In en, this message translates to:
  /// **'Building · {done} of {total}'**
  String calibrationGuideBuildProgress(int done, int total);

  /// Error pill: a Guide Camera build failed on the rig; the guider's reason follows. {what} is the Dark library or the Bad-pixel map
  ///
  /// In en, this message translates to:
  /// **'{what} wasn\'t built'**
  String calibrationGuideBuildFailed(String what);

  /// Result pill: a Guide Camera build finished on the rig
  ///
  /// In en, this message translates to:
  /// **'{what} built'**
  String calibrationGuideBuilt(String what);

  /// Calibration panel, Flats: the section heading over the filter rows of an earlier night, picked in the Image Library
  ///
  /// In en, this message translates to:
  /// **'Filters of {date} · {target}'**
  String calibrationFlatsForNight(String date, String target);

  /// Message after Resume Target in the Image Library, when the target's name is in no catalog and was never searched
  ///
  /// In en, this message translates to:
  /// **'Ara does not know where {name} is in the sky. Search for it, or pick it on the sky.'**
  String libraryTargetUnknown(String name);

  /// Calibration panel, Flats: the section heading over the filter rows, naming the latest plan's target
  ///
  /// In en, this message translates to:
  /// **'Tonight\'s filters · {target}'**
  String calibrationFlatsForSession(String target);

  /// Calibration panel, Guide Camera: the outlined pill of a dark library or bad-pixel map that exists
  ///
  /// In en, this message translates to:
  /// **'On file'**
  String get calibrationOnFileTag;

  /// Calibration panel, Guide Camera: build the Guider's dark library
  ///
  /// In en, this message translates to:
  /// **'Build dark library'**
  String get calibrationGuideBuildDarks;

  /// Calibration panel, Guide Camera: build the Guider's bad-pixel map
  ///
  /// In en, this message translates to:
  /// **'Build bad-pixel map'**
  String get calibrationGuideBuildDefects;

  /// Calibration panel, Guide Camera: the line under the build buttons
  ///
  /// In en, this message translates to:
  /// **'Building asks you to cover the guide scope first.'**
  String get calibrationGuideCoverNote;

  /// Calibration panel, Guide Camera: the dark library or bad-pixel map exists (its row, beside the On file pill)
  ///
  /// In en, this message translates to:
  /// **'Built'**
  String get calibrationGuideReady;

  /// Night done: tonight's lights lack flats; the filters follow under it
  ///
  /// In en, this message translates to:
  /// **'Flats missing'**
  String get calibrationFlatsMissing;

  /// Night done: every filter of tonight's lights has flats
  ///
  /// In en, this message translates to:
  /// **'Flats on file'**
  String get calibrationFlatsOnFile;

  /// Night done: the camera's library has no darks (or bias) matching tonight's lights, e.g. a new exposure, gain or temperature
  ///
  /// In en, this message translates to:
  /// **'Darks missing from the library'**
  String get calibrationDarksMissingFromLibrary;

  /// Calibration chip on Darks & bias: no plan rows to say which darks are needed
  ///
  /// In en, this message translates to:
  /// **'No plan'**
  String get calibrationChipNoPlan;

  /// Calibration chip on Darks & bias: dark sets the plan needs that are older than six months
  ///
  /// In en, this message translates to:
  /// **'{count} old'**
  String calibrationChipOld(int count);

  /// Calibration chip on Guide Camera: the Guider isn't connected
  ///
  /// In en, this message translates to:
  /// **'No guider'**
  String get calibrationChipNoGuider;

  /// Calibration shutter caption on Flats: what the shutter does
  ///
  /// In en, this message translates to:
  /// **'Shoot flats'**
  String get calibrationCapShootFlats;

  /// Calibration shutter caption and button on Darks & bias: builds the darks (by exposure) and/or bias the plan needs
  ///
  /// In en, this message translates to:
  /// **'Build {what}'**
  String calibrationCapBuild(String what);

  /// Calibration shutter caption and button on Darks & bias: shoots old dark sets again
  ///
  /// In en, this message translates to:
  /// **'Refresh {what}'**
  String calibrationCapRefresh(String what);

  /// Calibration panel, Darks & bias: no plan rows, so coverage can't be judged
  ///
  /// In en, this message translates to:
  /// **'Queue a target to see which darks its plan needs.'**
  String get calibrationLibraryNoPlan;

  /// Calibration panel, Flats: shoot the filters that have no flats
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Shoot 1 missing flat set} other{Shoot {count} missing flat sets}}'**
  String calibrationShootMissingFlats(int count);

  /// Calibration panel, Flats: every filter is covered; shoot all of them again
  ///
  /// In en, this message translates to:
  /// **'Reshoot all'**
  String get calibrationReshootAll;

  /// Calibration panel, Flats: the line under Reshoot all
  ///
  /// In en, this message translates to:
  /// **'Reshoot all keeps what you have and shoots every filter again.'**
  String get calibrationReshootAllNote;

  /// Calibration library: how old a set is, in days, with 'old' (or 'taken today')
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{taken today} =1{1 day old} other{{count} days old}}'**
  String calibrationAgeDays(int count);

  /// Calibration library: how old a set is, in weeks
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 week old} other{{count} weeks old}}'**
  String calibrationAgeWeeks(int count);

  /// Calibration library: how old a set is, in months
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 month old} other{{count} months old}}'**
  String calibrationAgeMonths(int count);

  /// Calibration library: a set's camera gain
  ///
  /// In en, this message translates to:
  /// **'gain {gain}'**
  String calibrationGain(int gain);

  /// Calibration library: a bias set's camera offset
  ///
  /// In en, this message translates to:
  /// **'offset {offset}'**
  String calibrationOffset(int offset);

  /// Calibration panel, Darks & bias: the heading naming the camera the library belongs to
  ///
  /// In en, this message translates to:
  /// **'{camera} · reused for months'**
  String calibrationLibraryCamera(String camera);

  /// Calibration panel, Darks & bias: the library has darks and bias for every exposure the queued plan uses
  ///
  /// In en, this message translates to:
  /// **'Covers your plan'**
  String get calibrationLibraryCovers;

  /// Calibration panel, Darks & bias: the darks (by exposure) and/or bias the library lacks for the queued plan
  ///
  /// In en, this message translates to:
  /// **'Your plan needs {what}'**
  String calibrationLibraryNeeds(String what);

  /// Calibration panel, Darks & bias: the plan is covered by dark sets older than six months
  ///
  /// In en, this message translates to:
  /// **'Covers your plan, but the {what} darks are old'**
  String calibrationLibraryOld(String what);

  /// Calibration panel, Darks & bias: under the old-darks line
  ///
  /// In en, this message translates to:
  /// **'Darks drift as a sensor ages. Refresh them when you can.'**
  String get calibrationLibraryOldNote;

  /// Calibration panel, Darks & bias: the camera's library is empty
  ///
  /// In en, this message translates to:
  /// **'No darks or bias for this camera yet'**
  String get calibrationLibraryEmpty;

  /// Calibration panel, Darks & bias: under the empty-library line
  ///
  /// In en, this message translates to:
  /// **'Build them once on a cloudy night; they last months.'**
  String get calibrationLibraryEmptyNote;

  /// Calibration panel, Darks & bias: no darks (or no bias) in the library
  ///
  /// In en, this message translates to:
  /// **'None yet.'**
  String get calibrationLibraryNone;

  /// Calibration › Darks & bias: how many darks a gain and temperature group holds
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 exposure} other{{count} exposures}}'**
  String calibrationDarkGroupCount(int count);

  /// Calibration library row: how old the set is and how many frames it holds
  ///
  /// In en, this message translates to:
  /// **'{age} · {frames, plural, =1{1 frame} other{{frames} frames}}'**
  String calibrationLibraryAge(String age, int frames);

  /// Calibration library: the outlined pill of a dark set older than six months
  ///
  /// In en, this message translates to:
  /// **'Old'**
  String get calibrationOld;

  /// Calibration panel, Darks & bias: the heading over the exposure chips
  ///
  /// In en, this message translates to:
  /// **'Build or refresh'**
  String get calibrationLibraryBuildSection;

  /// Calibration panel, Darks & bias: the settings the library build uses
  ///
  /// In en, this message translates to:
  /// **'At {settings}, from the plan. Bias at the same gain. The run asks for the lens cap first.'**
  String calibrationLibraryNote(String settings);

  /// Calibration panel, Darks & bias: build darks for the exposures picked by hand
  ///
  /// In en, this message translates to:
  /// **'Build picked'**
  String get calibrationBuildPicked;

  /// Plan sheet, Flats row: the target's filters the flats are for
  ///
  /// In en, this message translates to:
  /// **'For {filters}'**
  String planFlatsFor(String filters);

  /// Plan sheet, Flats row: flats for this target's filters right after its last frame (#1757)
  ///
  /// In en, this message translates to:
  /// **'After target'**
  String get planFlatsAfterTarget;

  /// Plan sheet, Flats row: flats for this target's filters after the queue's last target (#1757)
  ///
  /// In en, this message translates to:
  /// **'End of night'**
  String get planFlatsEndOfNight;

  /// Simple Mode, over the foot of the guide camera's looping picture: no guide star is picked
  ///
  /// In en, this message translates to:
  /// **'Tap a star to guide on it'**
  String get previewStarPick;

  /// Simple Mode, over the foot of the guide camera's looping picture: a guide star is picked
  ///
  /// In en, this message translates to:
  /// **'Guide star picked. Tap it again to clear it'**
  String get previewStarPicked;

  /// Simple Mode, the guider's window: opens the page with every guider setting
  ///
  /// In en, this message translates to:
  /// **'Advanced guider settings…'**
  String get guideAdvancedSettings;

  /// Simple Mode's plan sheet: On / Off, whether this target is imaged with guiding
  ///
  /// In en, this message translates to:
  /// **'Guiding'**
  String get planGuiding;

  /// Simple Mode's plan sheet, under Guiding when it is Off
  ///
  /// In en, this message translates to:
  /// **'Imaged without guiding: it is stopped before the mount goes there. Keep the exposures short.'**
  String get planGuidingOffHint;

  /// Simple Mode's list of the night: ends the line of a target imaged without guiding, after its frames and time
  ///
  /// In en, this message translates to:
  /// **'not guided'**
  String get planNotGuided;

  /// Plan sheet, Flats row: what the two choices do
  ///
  /// In en, this message translates to:
  /// **'After target: right after its last frame, at its rotator angle. End of night: after the last target. With no panel the run asks for a screen first.'**
  String get planFlatsHint;

  /// Calibration library row: a set from before the rig recorded which camera took it; it counts for any camera
  ///
  /// In en, this message translates to:
  /// **'camera not recorded'**
  String get calibrationLibraryNoCamera;

  /// Question pill: calibration was added to a queue whose targets haven't started
  ///
  /// In en, this message translates to:
  /// **'The calibration frames are in the queue after your targets. Start the queue now?'**
  String get calibrationStartQueue;

  /// Question pill action: start the queue (targets first, then the calibration frames)
  ///
  /// In en, this message translates to:
  /// **'Start queue'**
  String get calibrationStartQueueNow;

  /// Result pill (#1185): calibration was added to a queue whose targets haven't started, while another plan is not over; the rig runs one plan at a time
  ///
  /// In en, this message translates to:
  /// **'The calibration frames are in the queue after your targets. Start the queue when the plan that runs now is over.'**
  String get calibrationQueueWaits;

  /// Settings, Imaging defaults: caption above the two Tonight's Sky mosaic size rows; min and max are the allowed tiles per side
  ///
  /// In en, this message translates to:
  /// **'Ranks Tonight\'s Sky framing for a mosaic of this many tiles ({min}–{max} each way). 1×1 is a single frame.'**
  String imagingMosaicHelp(int min, int max);

  /// Settings, Imaging defaults: row label, how many mosaic tiles wide Tonight's Sky ranks the framing for
  ///
  /// In en, this message translates to:
  /// **'Tonight\'s Sky mosaic tiles across'**
  String get imagingMosaicTilesAcross;

  /// Settings, Imaging defaults: row label, how many mosaic tiles tall Tonight's Sky ranks the framing for
  ///
  /// In en, this message translates to:
  /// **'Tonight\'s Sky mosaic tiles down'**
  String get imagingMosaicTilesDown;

  /// Tonight's Sky panel: line under the header when the ranking assumes a mosaic, e.g. Framing for a 2×3 mosaic
  ///
  /// In en, this message translates to:
  /// **'Framing for a {across}×{down} mosaic'**
  String tonightSkyMosaicFraming(int across, int down);

  /// Image library, Tag selected frames dialog: helper text under the Add tags and Remove tags fields (type several tags separated by commas)
  ///
  /// In en, this message translates to:
  /// **'Comma-separated'**
  String get libraryTagsCommaSeparated;

  /// Image library: what a screen reader says for the spinner in a session's header, in place of its menu, while its files are counted or deleted
  ///
  /// In en, this message translates to:
  /// **'Working on the files of this session'**
  String get librarySessionWorking;

  /// Image library, the ⋯ menu of a session: deletes every file of that session, after a question
  ///
  /// In en, this message translates to:
  /// **'Delete all files'**
  String get libraryDeleteAllFiles;

  /// Image library: title of the question before every file of a session is deleted. target is the name of the object in the sky
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Delete the 1 file of {target}?} other{Delete all {count} files of {target}?}}'**
  String libraryDeleteAllTitle(int count, String target);

  /// Image library: stands for the target in libraryDeleteAllTitle and libraryDeleteAllDone when a session has several targets (Delete all 250 files of this session?)
  ///
  /// In en, this message translates to:
  /// **'this session'**
  String get libraryThisSession;

  /// Image library: first sentence of the question before every file of a session is deleted
  ///
  /// In en, this message translates to:
  /// **'The session started on {date}.'**
  String libraryDeleteAllStarted(String date);

  /// Image library: second sentence of that question, only when the session has several targets. targets is a list of object names
  ///
  /// In en, this message translates to:
  /// **'It holds {targets}.'**
  String libraryDeleteAllTargets(String targets);

  /// Image library: the rest of the question before every file of a session is deleted. A filter is the Library's own list filter, not a camera filter
  ///
  /// In en, this message translates to:
  /// **'Its pictures and calibration frames are deleted from the rig\'s disk for good, also the ones a filter hides. This can\'t be undone. Files on a drive that is not connected stay on it.'**
  String get libraryDeleteAllBody;

  /// Image library: button that keeps every file
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get libraryDeleteAllCancel;

  /// Image library: button that deletes every file of the session
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Delete 1 file} other{Delete {count} files}}'**
  String libraryDeleteAllConfirm(int count);

  /// Image library: message after every file of a session was deleted
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Removed 1 file of {target} from the Library.} other{Removed {count} files of {target} from the Library.}}'**
  String libraryDeleteAllDone(int count, String target);

  /// Image library: message when deleting the files of a session failed part way. why is a whole sentence
  ///
  /// In en, this message translates to:
  /// **'Deleting stopped. At least {deleted} of {count} files are gone. {why}'**
  String libraryDeleteAllStopped(int deleted, int count, String why);

  /// Simple Mode: title of the first-time Rig setup sheet and of the Rig setup header in Settings › Rig
  ///
  /// In en, this message translates to:
  /// **'Rig setup'**
  String get rigSetupTitle;

  /// Simple Mode: one line under the Rig setup title
  ///
  /// In en, this message translates to:
  /// **'Before a first night, Ara needs a few facts about this rig.'**
  String get rigSetupIntro;

  /// Rig setup line: where the rig stands
  ///
  /// In en, this message translates to:
  /// **'Site'**
  String get rigSetupSite;

  /// Rig setup line: what is missing for the site
  ///
  /// In en, this message translates to:
  /// **'Latitude and longitude are not set.'**
  String get rigSetupSiteMissing;

  /// Rig setup: button that opens the place where latitude and longitude are set
  ///
  /// In en, this message translates to:
  /// **'Set site'**
  String get rigSetupSiteAction;

  /// Rig setup line: the sensor and the focal length
  ///
  /// In en, this message translates to:
  /// **'Main camera and telescope'**
  String get rigSetupOptics;

  /// Rig setup line: what is missing for the main camera and telescope
  ///
  /// In en, this message translates to:
  /// **'The sensor or the focal length is not set.'**
  String get rigSetupOpticsMissing;

  /// Rig setup: button that opens Simple Mode's Settings › Rig at the telescope rows
  ///
  /// In en, this message translates to:
  /// **'Set up optics'**
  String get rigSetupOpticsAction;

  /// Rig setup line: the guide focal length and the Guide Camera's pixel size
  ///
  /// In en, this message translates to:
  /// **'Guide scope'**
  String get rigSetupGuideScope;

  /// Rig setup line: what is missing for the guide scope
  ///
  /// In en, this message translates to:
  /// **'The guide focal length or the Guide Camera\'s pixel size is not set.'**
  String get rigSetupGuideScopeMissing;

  /// Rig setup: button that opens the guide focal length and pixel size
  ///
  /// In en, this message translates to:
  /// **'Set guide scope'**
  String get rigSetupGuideScopeAction;

  /// Rig setup line: the Guider's calibration
  ///
  /// In en, this message translates to:
  /// **'Guider calibration'**
  String get rigSetupCalibration;

  /// Rig setup line: what is missing for the Guider calibration
  ///
  /// In en, this message translates to:
  /// **'Not calibrated yet, or Ara says to calibrate again.'**
  String get rigSetupCalibrationMissing;

  /// Rig setup line: the Guider is not connected, so its calibration cannot be checked
  ///
  /// In en, this message translates to:
  /// **'Connect Camera (Guide) in Settings › Devices to check the guider calibration.'**
  String get rigSetupCalibrationConnect;

  /// Rig setup: button that closes the sheet and shows Guider mode
  ///
  /// In en, this message translates to:
  /// **'Open Guider mode'**
  String get rigSetupCalibrationAction;

  /// Rig setup: what a screen reader says for a line with a tick
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get rigSetupItemDone;

  /// Rig setup: closes the sheet and keeps it closed for this rig on this device
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get rigSetupNotNow;

  /// Rig setup sheet footer and Settings › Rig header: how many of the items are done
  ///
  /// In en, this message translates to:
  /// **'{done} of {total} done'**
  String rigSetupProgress(int done, int total);

  /// Settings › Rig header: the next missing Rig setup item, by its line's name (Site, Guide scope)
  ///
  /// In en, this message translates to:
  /// **'Next: {item}'**
  String rigSetupNext(String item);

  /// Simple Mode result pill when the last Rig setup item is done
  ///
  /// In en, this message translates to:
  /// **'Rig set up'**
  String get rigSetupDonePill;

  /// Standard's Rig setup window and Checklist: button that opens the guider's settings page, where the calibration is made
  ///
  /// In en, this message translates to:
  /// **'Open the guider'**
  String get rigSetupGuiderAction;

  /// Standard's Rig setup window: the list also stays at the top of the Checklist tab until every item is done. The list has two items (no guider) or four
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =2{Also at the top of Checklist until both are done.} other{Also at the top of Checklist until all four are done.}}'**
  String rigSetupAlsoInChecklist(int count);

  /// Standard, Checklist: row title of the step that connects the devices
  ///
  /// In en, this message translates to:
  /// **'Connect equipment'**
  String get checklistConnect;

  /// Standard, the Checklist: under the title checklistConnect
  ///
  /// In en, this message translates to:
  /// **'A session needs at least the mount and the main camera. Use the equipment chips along the top bar to connect; each row below jumps to that device\'s settings.'**
  String get checklistConnectAbout;

  /// Standard, the Checklist: over checklistGuiderSetUp
  ///
  /// In en, this message translates to:
  /// **'The guider hasn\'t been set up yet — polar alignment and guiding both need it. The wizard walks through camera, optics, mount and darks in a couple of minutes.'**
  String get checklistGuiderNotSetUp;

  /// Standard, the Checklist: over checklistGuiderAgain
  ///
  /// In en, this message translates to:
  /// **'Polar alignment also needs the guide camera (through the guider).'**
  String get checklistGuiderNeeded;

  /// Standard, the Checklist: button that opens the wizard of the guider
  ///
  /// In en, this message translates to:
  /// **'Set up the guider…'**
  String get checklistGuiderSetUp;

  /// Standard, the Checklist: button that opens the wizard of the guider once more
  ///
  /// In en, this message translates to:
  /// **'Re-run guider wizard…'**
  String get checklistGuiderAgain;

  /// Standard, the Checklist: button that opens the settings page of the guider
  ///
  /// In en, this message translates to:
  /// **'All guider settings…'**
  String get checklistGuiderSettings;

  /// Standard, the Checklist: beside a device
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get checklistConnecting;

  /// Standard, the Checklist: button beside a device that opens its settings page
  ///
  /// In en, this message translates to:
  /// **'Configure…'**
  String get checklistConfigure;

  /// Standard, the Checklist: under the title checklistCalibration
  ///
  /// In en, this message translates to:
  /// **'Darks, flats and the dark library live in the calibration screen. A good library is reusable across nights — capture when your optical train or camera settings change.'**
  String get checklistCalibrationPane;

  /// Standard, the Checklist: button that opens the calibration screen
  ///
  /// In en, this message translates to:
  /// **'Open Calibration'**
  String get checklistOpenCalibration;

  /// Standard, Checklist: status line under Connect equipment
  ///
  /// In en, this message translates to:
  /// **'Mount and camera connected'**
  String get checklistMountCameraConnected;

  /// Standard, Checklist: status line under Connect equipment
  ///
  /// In en, this message translates to:
  /// **'Mount and camera not connected'**
  String get checklistMountCameraNotConnected;

  /// Standard, Checklist: status line under Connect equipment
  ///
  /// In en, this message translates to:
  /// **'Camera not connected'**
  String get checklistCameraNotConnected;

  /// Standard, Checklist: status line under Connect equipment
  ///
  /// In en, this message translates to:
  /// **'Mount not connected'**
  String get checklistMountNotConnected;

  /// Standard, Checklist: status line under Smart Focus; position is the focuser's step
  ///
  /// In en, this message translates to:
  /// **'In focus — HFR {hfr} at {position}'**
  String checklistInFocusAt(String hfr, String position);

  /// Standard, Checklist: status line under Smart Focus
  ///
  /// In en, this message translates to:
  /// **'Autofocus failed — see the panel'**
  String get checklistFocusFailed;

  /// Standard, Checklist: status line under Smart Focus before a run
  ///
  /// In en, this message translates to:
  /// **'Main scope and guide camera'**
  String get checklistFocusPending;

  /// Standard, Checklist: status line under Polar align; error in arcminutes
  ///
  /// In en, this message translates to:
  /// **'Aligned — {error}′ from the pole'**
  String checklistAlignedAt(String error);

  /// Standard, Checklist: status line under Polar align
  ///
  /// In en, this message translates to:
  /// **'Aligned'**
  String get checklistAligned;

  /// Standard, Checklist: status line under Polar align
  ///
  /// In en, this message translates to:
  /// **'Alignment in progress…'**
  String get checklistAligning;

  /// Standard, Checklist: status line under Polar align
  ///
  /// In en, this message translates to:
  /// **'Alignment failed — see the panel'**
  String get checklistAlignFailed;

  /// Standard, Checklist: status line under Polar align
  ///
  /// In en, this message translates to:
  /// **'Not aligned this session'**
  String get checklistNotAligned;

  /// Standard, Checklist: row title of the darks, flats and bias step
  ///
  /// In en, this message translates to:
  /// **'Calibration frames'**
  String get checklistCalibration;

  /// Standard, Checklist: line under Calibration frames
  ///
  /// In en, this message translates to:
  /// **'Optional — darks, flats & the dark library'**
  String get checklistCalibrationAbout;

  /// Standard, Checklist: status line under Before you sleep
  ///
  /// In en, this message translates to:
  /// **'Could not read the checklist'**
  String get checklistSleepUnread;

  /// Standard, Checklist: status line under Before you sleep
  ///
  /// In en, this message translates to:
  /// **'The pre-flight check, once before bed'**
  String get checklistSleepPending;

  /// Standard, Checklist: status line under Before you sleep
  ///
  /// In en, this message translates to:
  /// **'Something needs attention — see the panel'**
  String get checklistSleepFailure;

  /// Standard, Checklist: status line under Before you sleep
  ///
  /// In en, this message translates to:
  /// **'Answered tonight, with warnings'**
  String get checklistSleepAnsweredWarnings;

  /// Standard, Checklist: status line under Before you sleep, once answered
  ///
  /// In en, this message translates to:
  /// **'All good tonight'**
  String get checklistSleepGood;

  /// Standard, Checklist: status line under Before you sleep
  ///
  /// In en, this message translates to:
  /// **'Warnings to look at before bed'**
  String get checklistSleepWarnings;

  /// Standard, Checklist: status line under Before you sleep, not answered yet
  ///
  /// In en, this message translates to:
  /// **'Everything checks out'**
  String get checklistSleepOk;

  /// Fault log: how many times one device dropped within one run of faults, shown on the collapsed row
  ///
  /// In en, this message translates to:
  /// **'{count} times'**
  String faultGroupCount(int count);

  /// Fault log: first and last time (clock strings) of the collapsed row
  ///
  /// In en, this message translates to:
  /// **'First {first} · last {last}'**
  String faultGroupSpan(String first, String last);

  /// Fault log: how many rows of the collapsed row are not resolved yet
  ///
  /// In en, this message translates to:
  /// **'{count} unresolved'**
  String faultGroupUnresolved(int count);

  /// Fault log: every row of the collapsed row is resolved and the newest one recovered
  ///
  /// In en, this message translates to:
  /// **'recovered'**
  String get faultGroupRecovered;

  /// Fault log: every row of the collapsed row is resolved and the newest one was released because the user disconnected the device by hand, so it is not recovered
  ///
  /// In en, this message translates to:
  /// **'released — disconnected by hand'**
  String get faultGroupReleased;

  /// Settings › Focuser: title of the section with Set zero and Calibrate travel
  ///
  /// In en, this message translates to:
  /// **'Position'**
  String get focuserPosition;

  /// Settings › Focuser: the row and confirm button that make the focuser's current position 0
  ///
  /// In en, this message translates to:
  /// **'Set zero'**
  String get focuserSetZero;

  /// Settings › Focuser: button that asks before making the current position 0
  ///
  /// In en, this message translates to:
  /// **'Set zero…'**
  String get focuserSetZeroButton;

  /// Settings › Focuser: what Set zero does
  ///
  /// In en, this message translates to:
  /// **'Make where it is now 0. The focuser doesn\'t move.'**
  String get focuserSetZeroHint;

  /// Settings › Focuser: the question before Set zero
  ///
  /// In en, this message translates to:
  /// **'Make {position} the new 0? The last autofocus position and plan steps that move to a set position will be off by {position} steps until the next autofocus. Filter offsets stay as they are.'**
  String focuserSetZeroAsk(String position);

  /// Settings › Focuser: the row that runs the focuser to both stops to find its travel
  ///
  /// In en, this message translates to:
  /// **'Calibrate travel'**
  String get focuserCalibrate;

  /// Settings › Focuser: button that starts a travel calibration
  ///
  /// In en, this message translates to:
  /// **'Calibrate'**
  String get focuserCalibrateButton;

  /// Settings › Focuser: what Calibrate travel does, before it runs
  ///
  /// In en, this message translates to:
  /// **'The focuser runs to both stops and sets 0 at the inner one. Take off anything that could touch first.'**
  String get focuserCalibrateHint;

  /// Settings › Focuser: a travel calibration is running
  ///
  /// In en, this message translates to:
  /// **'Running to both stops…'**
  String get focuserCalibrating;

  /// Settings › Focuser: the focuser's travel is calibrated
  ///
  /// In en, this message translates to:
  /// **'Calibrated'**
  String get focuserCalibrated;

  /// Error when the focuser refused Set zero
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t set the focuser\'s zero'**
  String get focuserCouldntSetZero;

  /// Error when the focuser refused to start or stop a calibration
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t calibrate the focuser'**
  String get focuserCouldntCalibrate;

  /// Simple Mode: shown while the Sky Map draws its first sky after it was asked for
  ///
  /// In en, this message translates to:
  /// **'Loading the sky…'**
  String get shellLoadingSky;

  /// Stats dashboard: under the total integration
  ///
  /// In en, this message translates to:
  /// **'{lights} light frames in {sessions} sessions'**
  String statsIntegrationCaption(int lights, int sessions);

  /// Stats: targets counted from frames that recorded a target name
  ///
  /// In en, this message translates to:
  /// **'Named targets'**
  String get statsNamedTargets;

  /// Stats page: over the total of all light frame exposures, in hours
  ///
  /// In en, this message translates to:
  /// **'Total integration'**
  String get statsTotalIntegration;

  /// Stats: caption under a badge the user has earned
  ///
  /// In en, this message translates to:
  /// **'Earned'**
  String get statsBadgeEarned;

  /// Settings panel: a rig-held section (ADR 0015) is still loading
  ///
  /// In en, this message translates to:
  /// **'Loading these settings from your rig…'**
  String get settingsSectionLoading;

  /// Settings panel: a rig-held section failed to load; a friendlyError sentence follows
  ///
  /// In en, this message translates to:
  /// **'Not loaded — these settings are on your rig and it did not answer.'**
  String get settingsSectionNotLoaded;

  /// Settings panel: button that loads a rig-held section again
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get settingsSectionRetry;

  /// Settings panel: a save was refused because another device saved a newer copy
  ///
  /// In en, this message translates to:
  /// **'These settings were changed on another device. Nothing was saved. Reload to see the new values (your edits here will be replaced).'**
  String get settingsSectionConflict;

  /// Settings panel: button that replaces local edits with the rig's newer copy
  ///
  /// In en, this message translates to:
  /// **'Reload'**
  String get settingsSectionReload;

  /// Companion Mode question pill: offers the phone's location and time to a rig with no recent time sync
  ///
  /// In en, this message translates to:
  /// **'The rig has no clock or site yet. Send this phone\'s location and time?'**
  String get companionTimeOfferQuestion;

  /// Companion Mode time offer pill: decline until the next session
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get companionTimeOfferNotNow;

  /// Companion Mode time offer pill: send the phone's location and time
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get companionTimeOfferSend;

  /// Companion Mode result pill: the phone's location and time reached the rig
  ///
  /// In en, this message translates to:
  /// **'Sent this phone\'s location and time'**
  String get companionTimeOfferSent;

  /// Companion Mode result pill title: no location permission or fix on the phone; the detail says why
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t get this phone\'s location'**
  String get companionTimeOfferNoGps;

  /// Safety alarm on a phone: says the alarm uses sound and vibration
  ///
  /// In en, this message translates to:
  /// **'This phone sounds and vibrates. Keep the app open, the screen on and the volume up.'**
  String get safetyAlarmPhoneNote;

  /// In place of safetyAlarmPhoneNote when the sound failed; alarmSoundFailed stands above it
  ///
  /// In en, this message translates to:
  /// **'This phone vibrates. Keep the app open and the screen on.'**
  String get safetyAlarmPhoneNoteSilent;

  /// On an alarm, and on the page with the alarm tone, on Linux: why the alarm is silent. plugins is base or good, as in the package name gst-plugins-base
  ///
  /// In en, this message translates to:
  /// **'No alarm sound. Install GStreamer\'s {plugins} plugins on this computer.'**
  String alarmSoundNoPlugins(String plugins);

  /// Same place as alarmSoundNoPlugins: nothing to play the sound on
  ///
  /// In en, this message translates to:
  /// **'No alarm sound. This computer has no speaker or other sound output.'**
  String get alarmSoundNoOutput;

  /// Same place as alarmSoundNoPlugins, on any device: any other error of the player
  ///
  /// In en, this message translates to:
  /// **'No alarm sound. This device could not play it.'**
  String get alarmSoundFailed;

  /// Safety alarm on a phone: the hold-to-confirm abort button, same hold and fill as STOP
  ///
  /// In en, this message translates to:
  /// **'Emergency Abort'**
  String get safetyAlarmEmergencyAbort;

  /// First-run screen: app bar title
  ///
  /// In en, this message translates to:
  /// **'Connect to OpenAstro Ara'**
  String get firstRunTitle;

  /// First-run screen: tooltip of the refresh button
  ///
  /// In en, this message translates to:
  /// **'Rescan for servers'**
  String get firstRunRescanTooltip;

  /// First-run screen: heading above the discovered servers
  ///
  /// In en, this message translates to:
  /// **'Rigs found on your network'**
  String get firstRunRigsFound;

  /// First-run screen: shown while no server is discovered yet
  ///
  /// In en, this message translates to:
  /// **'Looking for servers… rescanning every few seconds.\nIf yours doesn’t appear, pull down, tap ⟳ (top right) or add it manually below.'**
  String get firstRunLooking;

  /// First-run screen: heading above the manual host and port fields
  ///
  /// In en, this message translates to:
  /// **'Or add manually:'**
  String get firstRunAddManually;

  /// First-run screen: manual host field label
  ///
  /// In en, this message translates to:
  /// **'Hostname or IP'**
  String get firstRunHostLabel;

  /// First-run screen: manual port field label
  ///
  /// In en, this message translates to:
  /// **'Port'**
  String get firstRunPortLabel;

  /// First-run screen: button that picks the manually typed server
  ///
  /// In en, this message translates to:
  /// **'Use'**
  String get firstRunUse;

  /// First-run screen: button that enters the app without a server
  ///
  /// In en, this message translates to:
  /// **'Plan offline — set up your night without a server'**
  String get firstRunPlanOffline;

  /// First-run screen: server handshake succeeded
  ///
  /// In en, this message translates to:
  /// **'Connected to {name}'**
  String firstRunConnectedTo(String name);

  /// First-run screen: server version line
  ///
  /// In en, this message translates to:
  /// **'Server version: {version}'**
  String firstRunServerVersion(String version);

  /// First-run screen: API version line
  ///
  /// In en, this message translates to:
  /// **'API version: {version}'**
  String firstRunApiVersion(String version);

  /// First-run screen: server address line
  ///
  /// In en, this message translates to:
  /// **'Address: {address}'**
  String firstRunAddress(String address);

  /// First-run screen: button that confirms the connected server
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get firstRunContinue;

  /// First-run screen: handshake in progress
  ///
  /// In en, this message translates to:
  /// **'Connecting to {address}…'**
  String firstRunConnecting(String address);

  /// First-run screen: heading over the rigs remembered by their Tailscale name (#2552)
  ///
  /// In en, this message translates to:
  /// **'Your rigs through Tailscale'**
  String get firstRunRemoteRigs;

  /// First-run screen: tooltip of the button that removes a remembered Tailscale name
  ///
  /// In en, this message translates to:
  /// **'Forget {host}'**
  String firstRunForgetRemote(String host);

  /// First-run screen: checkbox, off at first; the app then lists the rig at the next start
  ///
  /// In en, this message translates to:
  /// **'Remember this Tailscale name on this device'**
  String get firstRunRememberRemote;

  /// First-run screen: the rig that answers at a remembered Tailscale name has another id
  ///
  /// In en, this message translates to:
  /// **'This is not the rig you saved here as {name}. It was set up again, or the name belongs to another computer now. Continue only if it is yours.'**
  String firstRunRemoteAnotherRig(String name);

  /// First-run screen: hint under a failed connection to a Tailscale name
  ///
  /// In en, this message translates to:
  /// **'Check that Tailscale is on, here and on the rig, and that both are in the same Tailscale network.'**
  String get firstRunRemoteNoAnswer;

  /// First-run screen: handshake failed
  ///
  /// In en, this message translates to:
  /// **'Connection failed: {address}'**
  String firstRunConnectionFailed(String address);

  /// Launch profile screen: heading (product name)
  ///
  /// In en, this message translates to:
  /// **'OpenAstro Ara'**
  String get launchTitle;

  /// Launch profile screen: names the chosen rig
  ///
  /// In en, this message translates to:
  /// **'Rig: {name}'**
  String launchRig(String name);

  /// Launch profile screen: button back to the server chooser
  ///
  /// In en, this message translates to:
  /// **'Choose a different rig'**
  String get launchChooseRig;

  /// Launch profile screen: reload the profile list
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get launchRetry;

  /// Launch profile screen: divider between the profile list and Add / Import
  ///
  /// In en, this message translates to:
  /// **'or'**
  String get launchOr;

  /// Launch profile screen: opens the setup wizard
  ///
  /// In en, this message translates to:
  /// **'Add a Profile'**
  String get launchAddProfile;

  /// Launch profile screen: imports a profile file
  ///
  /// In en, this message translates to:
  /// **'Import Profile'**
  String get launchImportProfile;

  /// Launch profile screen: shown when the rig has no profile
  ///
  /// In en, this message translates to:
  /// **'No profiles yet — add or import one to get started.'**
  String get launchNoProfiles;

  /// Launch profile screen: label above the profile dropdown
  ///
  /// In en, this message translates to:
  /// **'Active profile:'**
  String get launchActiveProfile;

  /// Launch profile screen: tooltip of the delete button
  ///
  /// In en, this message translates to:
  /// **'Delete \"{name}\"'**
  String launchDeleteProfile(String name);

  /// Launch profile screen: button that opens the shell with the picked profile
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get launchImage;

  /// Offline launch screen: heading (product name)
  ///
  /// In en, this message translates to:
  /// **'OpenAstro Ara'**
  String get offlineTitle;

  /// Offline launch screen: subtitle
  ///
  /// In en, this message translates to:
  /// **'Planning offline — no server connected'**
  String get offlineSubtitle;

  /// Offline launch screen: shown when no profile is cached
  ///
  /// In en, this message translates to:
  /// **'No profiles are cached on this device — offline planning needs one. Connect to your server once and set up a profile first.'**
  String get offlineNoProfiles;

  /// Offline launch screen: button that leaves offline mode
  ///
  /// In en, this message translates to:
  /// **'Back to server setup'**
  String get offlineBackToSetup;

  /// Offline launch screen: label above the profile dropdown
  ///
  /// In en, this message translates to:
  /// **'Plan with profile:'**
  String get offlinePlanWithProfile;

  /// Offline launch screen: dropdown entry for a profile with an empty name
  ///
  /// In en, this message translates to:
  /// **'(unnamed profile)'**
  String get offlineUnnamedProfile;

  /// Offline launch screen: the picked profile has no cached gear sections
  ///
  /// In en, this message translates to:
  /// **'This profile\'s gear settings haven\'t been cached yet (it was never active while connected) — planning will use defaults.'**
  String get offlineNotCached;

  /// Offline launch screen: when the gear settings were cached; age is one of the offlineAge* phrases
  ///
  /// In en, this message translates to:
  /// **'Gear cached {age} — reconnect to refresh if your setup changed.'**
  String offlineGearCached(String age);

  /// Offline launch screen: cache age under an hour, fills {age}
  ///
  /// In en, this message translates to:
  /// **'just now'**
  String get offlineAgeJustNow;

  /// Offline launch screen: cache age in hours, fills {age}
  ///
  /// In en, this message translates to:
  /// **'{hours} h ago'**
  String offlineAgeHours(int hours);

  /// Offline launch screen: cache age in days, fills {age}
  ///
  /// In en, this message translates to:
  /// **'{days} days ago'**
  String offlineAgeDays(int days);

  /// Offline launch screen: button that enters the shell with the picked profile
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get offlinePlan;

  /// App shell: navigation tab
  ///
  /// In en, this message translates to:
  /// **'Planning'**
  String get appShellTabPlanning;

  /// App shell: navigation tab
  ///
  /// In en, this message translates to:
  /// **'Checklist'**
  String get appShellTabChecklist;

  /// App shell: navigation tab
  ///
  /// In en, this message translates to:
  /// **'Sequence'**
  String get appShellTabSequence;

  /// App shell: navigation tab
  ///
  /// In en, this message translates to:
  /// **'Live'**
  String get appShellTabLive;

  /// App shell: navigation tab and the top-bar gear
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get appShellTabSettings;

  /// App shell: tooltip of the search button; shortcut is the key combination
  ///
  /// In en, this message translates to:
  /// **'Search settings ({shortcut})'**
  String appShellSearchSettings(String shortcut);

  /// App shell: tooltip of the night mode button while on
  ///
  /// In en, this message translates to:
  /// **'Night mode on ({shortcut})'**
  String appShellNightModeOnTip(String shortcut);

  /// App shell: tooltip of the night mode button while off
  ///
  /// In en, this message translates to:
  /// **'Night mode ({shortcut})'**
  String appShellNightModeTip(String shortcut);

  /// App shell: tooltip of the help button
  ///
  /// In en, this message translates to:
  /// **'Help & report a bug'**
  String get appShellHelp;

  /// App shell: status bar launcher
  ///
  /// In en, this message translates to:
  /// **'Image Library'**
  String get appShellLauncherLibrary;

  /// App shell: status bar launcher
  ///
  /// In en, this message translates to:
  /// **'Calibration'**
  String get appShellLauncherCalibration;

  /// App shell: status bar launcher that returns to the launch screen
  ///
  /// In en, this message translates to:
  /// **'Launchpad'**
  String get appShellLauncherLaunchpad;

  /// App shell: status bar launcher that opens the profile wizard
  ///
  /// In en, this message translates to:
  /// **'Run profile wizard'**
  String get appShellLauncherWizard;

  /// Wizard: developer fallback when a step has no screen
  ///
  /// In en, this message translates to:
  /// **'Missing screen builder for step {step}'**
  String wizardMissingScreen(int step);

  /// Wizard: app bar title
  ///
  /// In en, this message translates to:
  /// **'Set up profile · Step {step} of {total}'**
  String wizardTitle(int step, int total);

  /// Wizard: app bar button that saves a partial profile and leaves
  ///
  /// In en, this message translates to:
  /// **'Save & Exit'**
  String get wizardSaveExit;

  /// Wizard: snack bar after saving when some follow-ups degraded; notes are the joined follow-up sentences
  ///
  /// In en, this message translates to:
  /// **'Profile saved. {notes}'**
  String wizardSavedWithNotes(String notes);

  /// One of the notes of wizardSavedWithNotes; device is a kind of device, for example Filter wheel
  ///
  /// In en, this message translates to:
  /// **'{device}: assigned device is no longer on the Alpaca bridge.'**
  String wizardNoteDeviceGone(String device);

  /// One of the notes of wizardSavedWithNotes: the guider did not answer when Ara sent it the new profile
  ///
  /// In en, this message translates to:
  /// **'The guider profile push didn\'t complete — push it from Settings → OpenAstro Guider (the top-bar Guider button) when the guider is reachable.'**
  String get wizardNoteGuiderNotPushed;

  /// Wizard: snack bar after saving a profile offline
  ///
  /// In en, this message translates to:
  /// **'\"{name}\" is saved on this device. It will be applied to your rig the next time you connect.'**
  String wizardSavedLocally(String name);

  /// Follows errorCouldnt: Couldn't save the profile
  ///
  /// In en, this message translates to:
  /// **'save the profile'**
  String get wizardActionSaveProfile;

  /// Setup wizard: Save failed for a reason the app does not know
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the profile. Please try again.'**
  String get wizardSaveFailed;

  /// Setup wizard: Save without a rig failed
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the profile on this device. Please try again.'**
  String get wizardSaveLocallyFailed;

  /// Wizard: last-step button
  ///
  /// In en, this message translates to:
  /// **'Save Profile'**
  String get wizardSaveProfile;

  /// Wizard: next-step button
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get wizardNext;

  /// Wizard: previous-step button
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get wizardBack;

  /// Wizard: button that skips a step and keeps defaults
  ///
  /// In en, this message translates to:
  /// **'Skip — use defaults'**
  String get wizardSkipDefaults;

  /// Wizard: tooltip on the disabled Skip button
  ///
  /// In en, this message translates to:
  /// **'Resolve the issue on this screen to continue.'**
  String get wizardSkipBlocked;

  /// Wizard: tooltip on the disabled Next button
  ///
  /// In en, this message translates to:
  /// **'Fix the highlighted field to continue.'**
  String get wizardNextBlocked;

  /// Wizard done view: app bar title
  ///
  /// In en, this message translates to:
  /// **'Profile saved'**
  String get wizardDoneTitle;

  /// Wizard done view: heading
  ///
  /// In en, this message translates to:
  /// **'You\'re all set'**
  String get wizardDoneHeading;

  /// Wizard done view: explains the dark library build
  ///
  /// In en, this message translates to:
  /// **'Your profile is saved and active. The dark library is shooting in the background — it finishes on the server even if you leave now.'**
  String get wizardDoneBody;

  /// Wizard done view: closes the wizard
  ///
  /// In en, this message translates to:
  /// **'Finish'**
  String get wizardDoneFinish;

  /// Wizard: stage name of step 1
  ///
  /// In en, this message translates to:
  /// **'Welcome'**
  String get wizardStageWelcome;

  /// Wizard: stage name of step 2
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get wizardStageConnect;

  /// Wizard: stage name and title of step 3
  ///
  /// In en, this message translates to:
  /// **'Your equipment'**
  String get wizardStageEquipment;

  /// Wizard: stage name of step 4
  ///
  /// In en, this message translates to:
  /// **'Guiding'**
  String get wizardStageGuiding;

  /// Wizard: stage name of step 5, the review
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get wizardStageDone;

  /// Wizard: title of step 1
  ///
  /// In en, this message translates to:
  /// **'Profile name + location'**
  String get wizardTitleBasics;

  /// Wizard: title of step 2
  ///
  /// In en, this message translates to:
  /// **'Connect to AlpacaBridge'**
  String get wizardTitleConnect;

  /// Wizard: title of step 5
  ///
  /// In en, this message translates to:
  /// **'Review + Save'**
  String get wizardTitleReview;

  /// Wizard: stage line above each step; label is the stage name
  ///
  /// In en, this message translates to:
  /// **'Stage {stage} — {label}'**
  String wizardKitStage(int stage, String label);

  /// Wizard: banner on a skipped step
  ///
  /// In en, this message translates to:
  /// **'This screen was skipped — defaults will fill in until you review it in Settings.'**
  String get wizardKitSkipped;

  /// Wizard: tooltip of the clear button on an optional field
  ///
  /// In en, this message translates to:
  /// **'Reset to default on Save'**
  String get wizardKitResetOnSave;

  /// Under a number field whose text is no number
  ///
  /// In en, this message translates to:
  /// **'Enter a number.'**
  String get numberUnreadable;

  /// Under a field for whole numbers whose text is none, for example 1.5
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number.'**
  String get numberNotWhole;

  /// Wizard step 1: introduction
  ///
  /// In en, this message translates to:
  /// **'Name this profile and (optionally) set your observing site. Everything here can be changed later in Settings.'**
  String get wizardBasicsIntro;

  /// Wizard step 1: heads-up about powering on and configuring gear first
  ///
  /// In en, this message translates to:
  /// **'Before you begin: power on your mount and the rest of your gear, make sure they\'re reachable on the same local network as the server, and that every device is already configured in AlpacaBridge — the wizard discovers equipment live in the next steps and can only find what AlpacaBridge exposes.'**
  String get wizardBasicsBefore;

  /// Wizard step 1: field label
  ///
  /// In en, this message translates to:
  /// **'Profile name'**
  String get wizardBasicsProfileName;

  /// Wizard step 1: example for the profile name field
  ///
  /// In en, this message translates to:
  /// **'e.g. Backyard New Mexico'**
  String get wizardBasicsProfileNameHint;

  /// Wizard step 1: field label
  ///
  /// In en, this message translates to:
  /// **'Site name'**
  String get wizardBasicsSiteName;

  /// Wizard step 1: example for the site name field
  ///
  /// In en, this message translates to:
  /// **'e.g. New Mexico USA'**
  String get wizardBasicsSiteNameHint;

  /// Wizard step 1: section header
  ///
  /// In en, this message translates to:
  /// **'Location (optional)'**
  String get wizardBasicsLocation;

  /// Wizard step 1: button that fills the site from a GPS
  ///
  /// In en, this message translates to:
  /// **'Fill from GPS'**
  String get wizardBasicsFillGps;

  /// Wizard step 1: how to get a GPS fix
  ///
  /// In en, this message translates to:
  /// **'Tip: plug a USB GPS dongle into this computer and turn on Settings → Where you observe → GPS on this computer. No mount GPS needed.'**
  String get wizardBasicsGpsTip;

  /// Wizard step 1: GPS result discarded because the user typed meanwhile
  ///
  /// In en, this message translates to:
  /// **'A location was found, but you edited the site fields while it was being looked up — not overwritten. Press Fill from GPS again to apply it.'**
  String get wizardBasicsGpsEdited;

  /// Wizard step 1: GPS fill done; source names where the fix came from
  ///
  /// In en, this message translates to:
  /// **'Filled from {source}.'**
  String wizardBasicsGpsFilled(String source);

  /// Fill from GPS: where the position came from, after wizardBasicsGpsFilled or shellSiteFrom; device is thisDeviceMac or its like
  ///
  /// In en, this message translates to:
  /// **'the GPS dongle on {device}'**
  String gpsFillDongle(String device);

  /// Fill from GPS: as gpsFillDongle, and the switch for that receiver was turned on. The names of the pages are the ones on the screen
  ///
  /// In en, this message translates to:
  /// **'the GPS dongle on {device} (now enabled in Settings → Where you observe → Time sync)'**
  String gpsFillDongleEnabled(String device);

  /// Fill from GPS: where the position came from; source is the rig's own word
  ///
  /// In en, this message translates to:
  /// **'the rig\'s last known position (source: {source})'**
  String gpsFillRigPosition(String source);

  /// Fill from GPS: where the position came from; device is thisDeviceMac or its like
  ///
  /// In en, this message translates to:
  /// **'{device}\'s own location'**
  String gpsFillOwnLocation(String device);

  /// Fill from GPS failed: the app has no rig; what is gpsFillNoLocation or its like
  ///
  /// In en, this message translates to:
  /// **'No server connected, {what}'**
  String gpsFillNoServer(String what);

  /// Fill from GPS failed: the rig did not answer; what is gpsFillNoLocation or its like
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the rig\'s position, {what}'**
  String gpsFillRigUnread(String what);

  /// Fill from GPS failed: the rig knows no position; what is gpsFillNoLocation or its like
  ///
  /// In en, this message translates to:
  /// **'The rig has no position yet, {what}'**
  String gpsFillRigNone(String what);

  /// Fill from GPS failed, second half of the sentence; device is thisDeviceMac or its like
  ///
  /// In en, this message translates to:
  /// **'{device} couldn\'t provide a location.'**
  String gpsFillNoLocation(String device);

  /// Fill from GPS failed, second half of the sentence; device is thisDeviceMac or its like
  ///
  /// In en, this message translates to:
  /// **'{device}\'s location permission is blocked.'**
  String gpsFillBlocked(String device);

  /// Fill from GPS failed, second half of the sentence; minutes is 11 or more
  ///
  /// In en, this message translates to:
  /// **'{device}\'s location is stale ({minutes} min old), so it was not filled.'**
  String gpsFillStale(String device, int minutes);

  /// Fill from GPS failed, second half of the sentence; device is thisDeviceMac or its like
  ///
  /// In en, this message translates to:
  /// **'{device} couldn\'t fix a position in time.'**
  String gpsFillTooSlow(String device);

  /// Fill from GPS failed on a Mac: what to do. The quoted button is wizardBasicsFillGps
  ///
  /// In en, this message translates to:
  /// **'Open System Settings → Privacy & Security → Location Services and allow OpenAstro Ara, then click Fill from GPS again.'**
  String get gpsFillAllowMac;

  /// Fill from GPS failed on Windows: what to do. The quoted button is wizardBasicsFillGps
  ///
  /// In en, this message translates to:
  /// **'Open Settings → Privacy & security → Location and allow desktop apps to access your location, then click Fill from GPS again.'**
  String get gpsFillAllowWindows;

  /// Fill from GPS failed on Linux: what to do. The names of the pages are the ones on the screen
  ///
  /// In en, this message translates to:
  /// **'On Linux there is no system location service to fall back on — plug a USB GPS dongle into this computer (Settings → Where you observe → GPS on this computer).'**
  String get gpsFillAllowLinux;

  /// Fill from GPS failed on Android: what to do. The quoted button is wizardBasicsFillGps
  ///
  /// In en, this message translates to:
  /// **'Open Settings → Apps → OpenAstro Ara → Permissions → Location and allow it while using the app, then tap Fill from GPS again.'**
  String get gpsFillAllowAndroid;

  /// Fill from GPS failed on an iPhone or iPad: what to do. The quoted button is wizardBasicsFillGps
  ///
  /// In en, this message translates to:
  /// **'Open Settings → Privacy & Security → Location Services → OpenAstro Ara and allow While Using the App, then tap Fill from GPS again.'**
  String get gpsFillAllowApple;

  /// Fill from GPS failed on a phone or tablet: what to do
  ///
  /// In en, this message translates to:
  /// **'Make sure Location is on and try again with a clear view of the sky.'**
  String get gpsFillNoFixPhone;

  /// Fill from GPS failed on a computer: what to do. The names of the pages are the ones on the screen
  ///
  /// In en, this message translates to:
  /// **'Desktop location needs a network connection — connect to one, or plug a USB GPS dongle into this computer (Settings → Where you observe → GPS on this computer).'**
  String get gpsFillNoFixDesktop;

  /// Standard, the page Where you observe, after wizardBasicsGpsFilled: the position is in the fields, not yet on the rig
  ///
  /// In en, this message translates to:
  /// **'Press Save to persist.'**
  String get gpsFillSave;

  /// Wizard step 1: field label
  ///
  /// In en, this message translates to:
  /// **'Latitude (°)'**
  String get wizardBasicsLatitude;

  /// Wizard step 1: the latitude, longitude or altitude is no number in its range
  ///
  /// In en, this message translates to:
  /// **'Enter {min} to {max}.'**
  String wizardBasicsRange(int min, int max);

  /// Wizard step 1: latitude helper
  ///
  /// In en, this message translates to:
  /// **'North positive.'**
  String get wizardBasicsNorthPositive;

  /// Wizard step 1: field label
  ///
  /// In en, this message translates to:
  /// **'Longitude (°)'**
  String get wizardBasicsLongitude;

  /// Wizard step 1: longitude helper
  ///
  /// In en, this message translates to:
  /// **'East positive.'**
  String get wizardBasicsEastPositive;

  /// Wizard step 1: field label
  ///
  /// In en, this message translates to:
  /// **'Altitude (m)'**
  String get wizardBasicsAltitude;

  /// Wizard step 1: field label
  ///
  /// In en, this message translates to:
  /// **'Bortle class (1-9)'**
  String get wizardBasicsBortle;

  /// Wizard step 1: Bortle helper
  ///
  /// In en, this message translates to:
  /// **'Sky darkness: 1 darkest, 9 inner city. Used as the sky brightness.'**
  String get wizardBasicsBortleHelper;

  /// Wizard step 1: Bortle validation error
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number from 1 to 9.'**
  String get wizardBasicsBortleError;

  /// Wizard step 1: field label
  ///
  /// In en, this message translates to:
  /// **'SQM reading (mag/arcsec²)'**
  String get wizardBasicsSqm;

  /// Wizard step 1: SQM helper
  ///
  /// In en, this message translates to:
  /// **'Sky brightness from a meter or lightpollutionmap, 16 to 22.5. Derived Bortle class: {bortle}.'**
  String wizardBasicsSqmHelper(int bortle);

  /// Wizard step 1 and Settings › Safety › Site: sky brightness mode selector, Bortle
  ///
  /// In en, this message translates to:
  /// **'Bortle class'**
  String get wizardBasicsSkyBortle;

  /// Wizard step 1 and Settings › Safety › Site: sky brightness mode selector, SQM
  ///
  /// In en, this message translates to:
  /// **'SQM reading'**
  String get wizardBasicsSkySqm;

  /// Settings › Safety › Site: the Bortle class derived from the SQM reading, on a line under the SQM field
  ///
  /// In en, this message translates to:
  /// **'Derived Bortle class: {bortle}'**
  String sitePanelDerivedBortle(int bortle);

  /// Wizard step 1: SQM validation error
  ///
  /// In en, this message translates to:
  /// **'Enter a value from 16 to 22.5.'**
  String get wizardBasicsSqmError;

  /// Wizard step 1: field label
  ///
  /// In en, this message translates to:
  /// **'Timezone'**
  String get wizardBasicsTimezone;

  /// Wizard step 1: example for the timezone field
  ///
  /// In en, this message translates to:
  /// **'e.g. America/Denver'**
  String get wizardBasicsTimezoneHint;

  /// Wizard step 1: timezone helper
  ///
  /// In en, this message translates to:
  /// **'Filled in automatically from the coordinates — only change it to view a remote rig in another zone.'**
  String get wizardBasicsTimezoneHelper;

  /// Wizard step 5: introduction
  ///
  /// In en, this message translates to:
  /// **'Check your new profile. Tap Edit to go back and change a section, then choose Save Profile. You can also change these settings later.'**
  String get wizardReviewIntro;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Profile basics'**
  String get wizardReviewSecBasics;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Connection'**
  String get wizardReviewSecConnection;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Equipment'**
  String get wizardReviewSecEquipment;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Telescope'**
  String get wizardReviewSecTelescope;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get wizardReviewSecCamera;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Filter wheel'**
  String get wizardReviewSecFilterWheel;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Focuser'**
  String get wizardReviewSecFocuser;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Mount'**
  String get wizardReviewSecMount;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Rotator'**
  String get wizardReviewSecRotator;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'OpenAstro Guider'**
  String get wizardReviewSecGuider;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Plate solving'**
  String get wizardReviewSecPlateSolving;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Autofocus'**
  String get wizardReviewSecAutofocus;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'File saving'**
  String get wizardReviewSecFileSaving;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Imaging defaults'**
  String get wizardReviewSecImaging;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Safety'**
  String get wizardReviewSecSafety;

  /// Wizard step 5: review section title
  ///
  /// In en, this message translates to:
  /// **'Site preferences'**
  String get wizardReviewSecSite;

  /// Wizard step 5: button that jumps back to a section
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get wizardReviewEdit;

  /// Wizard step 5: shown instead of Edit for sections with no wizard screen
  ///
  /// In en, this message translates to:
  /// **'Change later in Settings'**
  String get wizardReviewDefaultsLater;

  /// Wizard step 5: a skipped section
  ///
  /// In en, this message translates to:
  /// **'You skipped this step.'**
  String get wizardReviewSkipped;

  /// Wizard step 5 (review): note above the summary when no rig is connected
  ///
  /// In en, this message translates to:
  /// **'No rig is connected, so Ara shows only what you entered. Your rig fills in the rest when it connects.'**
  String get wizardReviewNoRig;

  /// Wizard step 5 (review): note above the summary when reading the rig's settings failed; a Try again button follows
  ///
  /// In en, this message translates to:
  /// **'Ara couldn\'t read your rig\'s settings, so some values below aren\'t known yet. You can still save.'**
  String get wizardReviewReadFailed;

  /// Wizard step 5 (review): button that reads the rig's settings again
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get wizardReviewTryAgain;

  /// Wizard step 5 (review): value the user did not choose, while the rig's own value is not known
  ///
  /// In en, this message translates to:
  /// **'Ara\'s default'**
  String get wizardReviewAraDefault;

  /// Wizard step 5 (review): an optics fact (focal length, aperture, pixel size) that no device reported and nobody entered, or a latitude or longitude the rig could not be asked for
  ///
  /// In en, this message translates to:
  /// **'Not known yet'**
  String get wizardReviewNotKnown;

  /// Wizard step 5 (review): value of a yes/no row
  ///
  /// In en, this message translates to:
  /// **'Yes'**
  String get wizardReviewYes;

  /// Wizard step 5 (review): value of a yes/no row
  ///
  /// In en, this message translates to:
  /// **'No'**
  String get wizardReviewNo;

  /// Wizard step 5 (review): value: no reducer
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get wizardReviewNone;

  /// Wizard step 5 (review): value: Ara works it out by itself
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get wizardReviewAutomatic;

  /// Wizard step 5 (review): value: a blank save folder or file name pattern, which the rig fills in
  ///
  /// In en, this message translates to:
  /// **'Chosen by Ara'**
  String get wizardReviewAraPicks;

  /// Wizard step 5 (review): row label: profile, telescope or mount name
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get wizardReviewRowName;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Site name'**
  String get wizardReviewRowSiteName;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Latitude'**
  String get wizardReviewRowLatitude;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Longitude'**
  String get wizardReviewRowLongitude;

  /// Wizard step 5 (review): row label: height of the site above sea level
  ///
  /// In en, this message translates to:
  /// **'Altitude'**
  String get wizardReviewRowAltitude;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Time zone'**
  String get wizardReviewRowTimeZone;

  /// Wizard step 5 (review): AlpacaBridge row: step 2 found it by itself
  ///
  /// In en, this message translates to:
  /// **'Found automatically'**
  String get wizardReviewBridgeFound;

  /// Wizard step 5 (review): AlpacaBridge row: no address typed and step 2 did not find it
  ///
  /// In en, this message translates to:
  /// **'Ara will look for it when it connects'**
  String get wizardReviewBridgeLater;

  /// Wizard step 5 (review): row label: the devices assigned in step 3
  ///
  /// In en, this message translates to:
  /// **'Assigned'**
  String get wizardReviewRowAssigned;

  /// Wizard step 5 (review): value: no device assigned in step 3
  ///
  /// In en, this message translates to:
  /// **'None assigned'**
  String get wizardReviewNoneAssigned;

  /// Wizard step 5 (review): a device in the list of assigned equipment
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get wizardReviewSlotCamera;

  /// Wizard step 5 (review): a device in the list of assigned equipment
  ///
  /// In en, this message translates to:
  /// **'Filter wheel'**
  String get wizardReviewSlotFilterWheel;

  /// Wizard step 5 (review): a device in the list of assigned equipment
  ///
  /// In en, this message translates to:
  /// **'Focuser'**
  String get wizardReviewSlotFocuser;

  /// Wizard step 5 (review): a device in the list of assigned equipment
  ///
  /// In en, this message translates to:
  /// **'Mount'**
  String get wizardReviewSlotMount;

  /// Wizard step 5 (review): a device in the list of assigned equipment
  ///
  /// In en, this message translates to:
  /// **'Rotator'**
  String get wizardReviewSlotRotator;

  /// Wizard step 5 (review): a device in the list of assigned equipment
  ///
  /// In en, this message translates to:
  /// **'Dome'**
  String get wizardReviewSlotDome;

  /// Wizard step 5 (review): a device in the list of assigned equipment
  ///
  /// In en, this message translates to:
  /// **'Weather station'**
  String get wizardReviewSlotWeather;

  /// Wizard step 5 (review): a device in the list of assigned equipment; count is how many switches
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Switch} other{Switches ×{count}}}'**
  String wizardReviewSlotSwitches(int count);

  /// Wizard step 5 (review): a device in the list of assigned equipment
  ///
  /// In en, this message translates to:
  /// **'Safety monitor'**
  String get wizardReviewSlotSafety;

  /// Wizard step 5 (review): a device in the list of assigned equipment
  ///
  /// In en, this message translates to:
  /// **'Flat panel'**
  String get wizardReviewSlotFlatPanel;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Focal length'**
  String get wizardReviewRowFocalLength;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Aperture'**
  String get wizardReviewRowAperture;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Reducer / Barlow'**
  String get wizardReviewRowReducer;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Focal ratio'**
  String get wizardReviewRowFocalRatio;

  /// Wizard step 5 (review): row label: the camera cooler's target temperature
  ///
  /// In en, this message translates to:
  /// **'Cooling target'**
  String get wizardReviewRowCooling;

  /// Wizard step 5 (review): row label: whether the camera warms up slowly when the night ends
  ///
  /// In en, this message translates to:
  /// **'Warm up at the end'**
  String get wizardReviewRowWarmup;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Gain'**
  String get wizardReviewRowGain;

  /// Wizard step 5 (review): the gain or offset the camera has itself; Ara does not set one
  ///
  /// In en, this message translates to:
  /// **'The camera\'s own'**
  String get wizardReviewCameraOwn;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Offset'**
  String get wizardReviewRowOffset;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Binning'**
  String get wizardReviewRowBinning;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Pixel size'**
  String get wizardReviewRowPixelSize;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Read noise'**
  String get wizardReviewRowReadNoise;

  /// Wizard step 5 (review): row label: peak quantum efficiency
  ///
  /// In en, this message translates to:
  /// **'Peak QE'**
  String get wizardReviewRowPeakQe;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Filters'**
  String get wizardReviewRowFilters;

  /// Wizard step 5 (review): Filters row: no filter has a name
  ///
  /// In en, this message translates to:
  /// **'None named yet'**
  String get wizardReviewFiltersNone;

  /// Wizard step 5 (review): row label: focuser or rotator step size, or the focuser move between autofocus frames
  ///
  /// In en, this message translates to:
  /// **'Step size'**
  String get wizardReviewRowStepSize;

  /// Wizard step 5 (review): focuser Step size row
  ///
  /// In en, this message translates to:
  /// **'Not reported by the focuser'**
  String get wizardReviewStepSizeNotReported;

  /// Wizard step 5 (review): row label: focuser backlash moving in
  ///
  /// In en, this message translates to:
  /// **'Backlash inward'**
  String get wizardReviewRowBacklashIn;

  /// Wizard step 5 (review): row label: focuser backlash moving out
  ///
  /// In en, this message translates to:
  /// **'Backlash outward'**
  String get wizardReviewRowBacklashOut;

  /// Wizard step 5 (review): focuser backlash row: zero
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get wizardReviewBacklashNone;

  /// Wizard step 5 (review): value: a number of focuser steps
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 step} other{{count} steps}}'**
  String wizardReviewSteps(int count);

  /// Wizard step 5 (review): row label: the mount's top speed
  ///
  /// In en, this message translates to:
  /// **'Slew speed'**
  String get wizardReviewRowSlewRate;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Meridian flip'**
  String get wizardReviewRowFlip;

  /// Wizard step 5 (review): Meridian flip row
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get wizardReviewFlipAuto;

  /// Wizard step 5 (review): Meridian flip row, and the choice in step 3: stop and alert me
  ///
  /// In en, this message translates to:
  /// **'Prompt me'**
  String get wizardReviewFlipPrompt;

  /// Wizard step 5 (review): Meridian flip row
  ///
  /// In en, this message translates to:
  /// **'Never'**
  String get wizardReviewFlipNever;

  /// Wizard step 5 (review): row label: wait after a slew
  ///
  /// In en, this message translates to:
  /// **'Settle time'**
  String get wizardReviewRowSettle;

  /// Wizard step 5 (review): row label: the rotator's angle limits
  ///
  /// In en, this message translates to:
  /// **'Range'**
  String get wizardReviewRowRange;

  /// Wizard step 5 (review): row label: the rotator turns the other way
  ///
  /// In en, this message translates to:
  /// **'Reversed'**
  String get wizardReviewRowReversed;

  /// Wizard step 5 (review): row label: the guider's host and port
  ///
  /// In en, this message translates to:
  /// **'Address'**
  String get wizardReviewRowGuiderAddress;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Dither'**
  String get wizardReviewRowDither;

  /// Wizard step 5 (review): Dither row
  ///
  /// In en, this message translates to:
  /// **'{pixels} main-camera pixels'**
  String wizardReviewDitherPx(String pixels);

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Settle tolerance'**
  String get wizardReviewRowSettleTolerance;

  /// Wizard step 5 (review): row label: the plate-solving program
  ///
  /// In en, this message translates to:
  /// **'Solver'**
  String get wizardReviewRowSolver;

  /// Wizard step 5 (review): Solver row: the one that comes with Ara
  ///
  /// In en, this message translates to:
  /// **'Built in'**
  String get wizardReviewBuiltIn;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Star database'**
  String get wizardReviewRowStarDatabase;

  /// Wizard step 5 (review): Star database row
  ///
  /// In en, this message translates to:
  /// **'Standard folder on the rig'**
  String get wizardReviewStandardFolder;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Search radius'**
  String get wizardReviewRowSearchRadius;

  /// Wizard step 5 (review): row label: how much a frame is shrunk before solving
  ///
  /// In en, this message translates to:
  /// **'Downsample'**
  String get wizardReviewRowDownsample;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Exposure'**
  String get wizardReviewRowExposure;

  /// Wizard step 5 (review): row label: how many focus points autofocus takes
  ///
  /// In en, this message translates to:
  /// **'Steps'**
  String get wizardReviewRowFocusSteps;

  /// Wizard step 5 (review): autofocus Steps row
  ///
  /// In en, this message translates to:
  /// **'{count} on each side of focus'**
  String wizardReviewStepsEachSide(int count);

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Folder'**
  String get wizardReviewRowFolder;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Format'**
  String get wizardReviewRowFormat;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Compression'**
  String get wizardReviewRowCompression;

  /// Wizard step 5 (review): Compression row for XISF
  ///
  /// In en, this message translates to:
  /// **'On, without quality loss'**
  String get wizardReviewCompressionOn;

  /// Wizard step 5 (review): Compression row for XISF
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get wizardReviewCompressionOff;

  /// Wizard step 5 (review): Compression row for FITS
  ///
  /// In en, this message translates to:
  /// **'Not compressed (FITS files never are)'**
  String get wizardReviewCompressionFits;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'File names'**
  String get wizardReviewRowFileNames;

  /// Wizard step 5 (review): File names row; path is an example of folders and file name
  ///
  /// In en, this message translates to:
  /// **'For example: {path}'**
  String wizardReviewFileNameExample(String path);

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'Frame type'**
  String get wizardReviewRowFrameType;

  /// Wizard step 5 (review): Frame type row
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get wizardReviewFrameLight;

  /// Wizard step 5 (review): Frame type row
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get wizardReviewFrameDark;

  /// Wizard step 5 (review): Frame type row
  ///
  /// In en, this message translates to:
  /// **'Bias'**
  String get wizardReviewFrameBias;

  /// Wizard step 5 (review): Frame type row
  ///
  /// In en, this message translates to:
  /// **'Flat'**
  String get wizardReviewFrameFlat;

  /// Wizard step 5 (review): row label: what Ara does when the weather or safety monitor says unsafe
  ///
  /// In en, this message translates to:
  /// **'When it turns unsafe'**
  String get wizardReviewRowUnsafe;

  /// Wizard step 5 (review): row value
  ///
  /// In en, this message translates to:
  /// **'Pause the plan, park and close the dome'**
  String get wizardReviewUnsafePause;

  /// Wizard step 5 (review): row value
  ///
  /// In en, this message translates to:
  /// **'Park; the plan carries on'**
  String get wizardReviewUnsafePark;

  /// Wizard step 5 (review): row value
  ///
  /// In en, this message translates to:
  /// **'Stop the plan and park'**
  String get wizardReviewUnsafeAbort;

  /// Wizard step 5 (review): row value
  ///
  /// In en, this message translates to:
  /// **'Nothing; imaging carries on'**
  String get wizardReviewUnsafeIgnore;

  /// Wizard step 5 (review): row label
  ///
  /// In en, this message translates to:
  /// **'When it is safe again'**
  String get wizardReviewRowSafeAgain;

  /// Wizard step 5 (review): row value
  ///
  /// In en, this message translates to:
  /// **'Carry on after {minutes} min; with a dome, only if it is open'**
  String wizardReviewResumeAfter(int minutes);

  /// Wizard step 5 (review): row value
  ///
  /// In en, this message translates to:
  /// **'Stay paused until you resume'**
  String get wizardReviewStayPaused;

  /// Wizard step 5 (review): row label: Ara images nothing below this height in the sky
  ///
  /// In en, this message translates to:
  /// **'Lowest target altitude'**
  String get wizardReviewRowHorizon;

  /// Wizard step 5 (review): Lowest target altitude row
  ///
  /// In en, this message translates to:
  /// **'Your measured horizon'**
  String get wizardReviewOwnHorizon;

  /// Wizard step 5 (review): row label: which twilight must be over before imaging
  ///
  /// In en, this message translates to:
  /// **'Dark enough at'**
  String get wizardReviewRowTwilight;

  /// Wizard step 5 (review): row value
  ///
  /// In en, this message translates to:
  /// **'Civil twilight (sun 6° below the horizon)'**
  String get wizardReviewTwilightCivil;

  /// Wizard step 5 (review): row value
  ///
  /// In en, this message translates to:
  /// **'Nautical twilight (sun 12° below the horizon)'**
  String get wizardReviewTwilightNautical;

  /// Wizard step 5 (review): row value
  ///
  /// In en, this message translates to:
  /// **'Astronomical twilight (sun 18° below the horizon)'**
  String get wizardReviewTwilightAstronomical;

  /// Wizard step 5: solver database block title
  ///
  /// In en, this message translates to:
  /// **'Plate-solver star database'**
  String get wizardReviewSolverTitle;

  /// Wizard step 5: reloads the solver database recommendation
  ///
  /// In en, this message translates to:
  /// **'Recheck'**
  String get wizardReviewRecheck;

  /// Wizard step 5: solver database block with no rig connected
  ///
  /// In en, this message translates to:
  /// **'No rig in reach: the database is chosen when the profile reaches a rig.'**
  String get wizardReviewSolverNoRig;

  /// Wizard step 5: solver database loading
  ///
  /// In en, this message translates to:
  /// **'Working out the field of view…'**
  String get wizardReviewSolverWorking;

  /// Wizard step 5: checkbox to queue the solver database download
  ///
  /// In en, this message translates to:
  /// **'Download after setup ({size}, the rig needs internet once)'**
  String wizardReviewSolverDownload(String size);

  /// Wizard step 5: explains the solver database download
  ///
  /// In en, this message translates to:
  /// **'Runs on the rig in the background; progress in Settings → Sky data.'**
  String get wizardReviewSolverDownloadNote;

  /// Wizard step 5: a camera whose field is too narrow; field is the field-of-view phrase, reason comes from the server
  ///
  /// In en, this message translates to:
  /// **'{field} — cannot plate-solve. {reason}'**
  String wizardReviewSolverTooNarrow(String field, String reason);

  /// Wizard step 5: solver database row role
  ///
  /// In en, this message translates to:
  /// **'Guide camera'**
  String get wizardReviewRoleGuideCamera;

  /// Wizard step 5: solver database row role
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get wizardReviewRoleCamera;

  /// Wizard step 5: solver database row field of view; band is the server's band name
  ///
  /// In en, this message translates to:
  /// **'{role}: {fov}° field ({band})'**
  String wizardReviewSolverField(String role, String fov, String band);

  /// Wizard step 5: the solver database package is installed
  ///
  /// In en, this message translates to:
  /// **'already on the rig'**
  String get wizardReviewAlreadyOnRig;

  /// Wizard step 2: introduction
  ///
  /// In en, this message translates to:
  /// **'ARA speaks ASCOM Alpaca only. INDI/INDIGO users connect through a bridge (AlpacaPi, INDIGO Sky\'s -A Alpaca server). Leave the address blank to let Ara auto-discover devices over UDP.'**
  String get wizardDiscoveryIntro;

  /// Wizard step 2: field label
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge address'**
  String get wizardDiscoveryAddressLabel;

  /// Wizard step 2: hint of the address field
  ///
  /// In en, this message translates to:
  /// **'auto-discover (UDP 32227) — or host:port to override'**
  String get wizardDiscoveryAddressHint;

  /// Wizard step 2: button label while detecting
  ///
  /// In en, this message translates to:
  /// **'Detecting…'**
  String get wizardDiscoveryDetecting;

  /// Wizard step 2: button that runs the detection again
  ///
  /// In en, this message translates to:
  /// **'Retry detection'**
  String get wizardDiscoveryRetryDetection;

  /// Wizard step 2: failure heading
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge not detected.'**
  String get wizardDiscoveryNotDetected;

  /// Wizard step 2: failure explanation, followed by an install command
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge is ARA\'s equipment hub. It should have been installed alongside ARA Core via apt. If it wasn\'t, install it on Ara host, then retry:'**
  String get wizardDiscoveryNotDetectedBody;

  /// Setup wizard, AlpacaBridge step: one entry of the list in wizardDiscoveryFound
  ///
  /// In en, this message translates to:
  /// **'{device, select, camera{{count, plural, =1{1 camera} other{{count} cameras}}} mount{{count, plural, =1{1 mount} other{{count} mounts}}} focuser{{count, plural, =1{1 focuser} other{{count} focusers}}} filterWheel{{count, plural, =1{1 filter wheel} other{{count} filter wheels}}} rotator{{count, plural, =1{1 rotator} other{{count} rotators}}} flatPanel{{count, plural, =1{1 flat panel} other{{count} flat panels}}} dome{{count, plural, =1{1 dome} other{{count} domes}}} weather{{count, plural, =1{1 weather device} other{{count} weather devices}}} safetyMonitor{{count, plural, =1{1 safety monitor} other{{count} safety monitors}}} switchDevice{{count, plural, =1{1 switch} other{{count} switches}}} other{{count, plural, =1{1 device} other{{count} devices}}}}'**
  String wizardDiscoveryGear(String device, int count);

  /// Setup wizard, AlpacaBridge step: joins the last two entries of the list in wizardDiscoveryFound
  ///
  /// In en, this message translates to:
  /// **'{first} and {last}'**
  String wizardDiscoveryAnd(String first, String last);

  /// Setup wizard, AlpacaBridge step; list is e.g. 2 cameras, 1 mount and 1 focuser
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge found — offering {list}. Each one is checked when you connect it on the next steps.'**
  String wizardDiscoveryFound(String list);

  /// Setup wizard, AlpacaBridge step
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge found — no devices yet. Plug in your gear and press Retry detection, or continue and add it later.'**
  String get wizardDiscoveryFoundNone;

  /// Wizard step 2: raw detection result
  ///
  /// In en, this message translates to:
  /// **'Details: {details}'**
  String wizardDiscoveryDetails(String details);

  /// Wizard step 2: tooltip of the skip button when an address is typed
  ///
  /// In en, this message translates to:
  /// **'Continue with the address above; detection is skipped.'**
  String get wizardDiscoverySkipTipOn;

  /// Wizard step 2: tooltip of the skip button when no address is typed
  ///
  /// In en, this message translates to:
  /// **'Enter your bridge\'s host:port above to enable.'**
  String get wizardDiscoverySkipTipOff;

  /// Wizard step 2: skip button label after the skip
  ///
  /// In en, this message translates to:
  /// **'Continuing with the address override.'**
  String get wizardDiscoverySkipped;

  /// Wizard step 2: skip button label
  ///
  /// In en, this message translates to:
  /// **'Skip — I\'m using a non-standard bridge address'**
  String get wizardDiscoverySkip;

  /// Device sheet: title; slot is the device type name
  ///
  /// In en, this message translates to:
  /// **'Choose {slot}'**
  String wizardDiscoveryChoose(String slot);

  /// Device sheet: refresh button
  ///
  /// In en, this message translates to:
  /// **'Re-scan'**
  String get wizardDiscoveryRescan;

  /// Device sheet: entry that clears the device
  ///
  /// In en, this message translates to:
  /// **'— None'**
  String get wizardDiscoveryNone;

  /// Device sheet: explains the None entry
  ///
  /// In en, this message translates to:
  /// **'Don\'t use this device type'**
  String get wizardDiscoveryNoneNote;

  /// Device sheet: error title
  ///
  /// In en, this message translates to:
  /// **'Discovery failed'**
  String get wizardDiscoveryFailed;

  /// Device sheet: opened with no rig connected
  ///
  /// In en, this message translates to:
  /// **'Connect to your rig to look for equipment.'**
  String get wizardDiscoveryNoRig;

  /// Device sheet: empty title
  ///
  /// In en, this message translates to:
  /// **'No devices found'**
  String get wizardDiscoveryNoDevices;

  /// Device sheet: empty explanation
  ///
  /// In en, this message translates to:
  /// **'Make sure the driver is running and reachable on Ara\'s subnet, then re-scan.'**
  String get wizardDiscoveryNoDevicesDetail;

  /// Device sheet: second line of a discovered device; address is scheme://host:port
  ///
  /// In en, this message translates to:
  /// **'{address} ·  device #{number}\nAdvertised — connectivity is verified when you connect'**
  String wizardDiscoveryDeviceLine(String address, int number);

  /// Wizard step 3 (your equipment): the line under the title. Recheck is the button wizardReviewRecheck
  ///
  /// In en, this message translates to:
  /// **'ARA read your gear straight from AlpacaBridge — confirm it, don\'t re-type it. Anything marked ⚠ is fixed at the source: open the device in AlpacaBridge, correct it, then Recheck.'**
  String get wizardEquipmentIntro;

  /// Wizard step 3 (your equipment): a kind of device
  ///
  /// In en, this message translates to:
  /// **'Mount (Telescope)'**
  String get wizardEquipmentMount;

  /// Wizard step 3 (your equipment): a kind of device (a weather station)
  ///
  /// In en, this message translates to:
  /// **'Observing conditions'**
  String get wizardEquipmentConditions;

  /// Wizard step 3 (your equipment): heading above dome, weather, safety monitor, flat panel and switches
  ///
  /// In en, this message translates to:
  /// **'Other equipment'**
  String get wizardEquipmentOther;

  /// Wizard step 3 (your equipment): no device is chosen for this kind
  ///
  /// In en, this message translates to:
  /// **'{device} — none'**
  String wizardEquipmentNone(String device);

  /// Wizard step 3 (your equipment): no switch is chosen
  ///
  /// In en, this message translates to:
  /// **'Switches — none (add every switch hub your rig uses)'**
  String get wizardEquipmentSwitchesNone;

  /// Wizard step 3 (your equipment): how many switches are chosen
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Switches — 1 assigned} other{Switches — {count} assigned}}'**
  String wizardEquipmentSwitches(int count);

  /// Wizard step 3 (your equipment): button
  ///
  /// In en, this message translates to:
  /// **'Add switch'**
  String get wizardEquipmentAddSwitch;

  /// Wizard step 3 (your equipment): button to the device's own settings page
  ///
  /// In en, this message translates to:
  /// **'Open in AlpacaBridge'**
  String get wizardEquipmentOpenBridge;

  /// Wizard step 3 (your equipment): the device's settings page did not open
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open {address} — browse to it manually.'**
  String wizardEquipmentOpenFailed(String address);

  /// Wizard step 3 (your equipment): reason is a whole sentence; Re-scan is the button beside it
  ///
  /// In en, this message translates to:
  /// **'Discovery failed: {reason} Check the bridge, then Re-scan.'**
  String wizardEquipmentSearchFailed(String reason);

  /// Wizard step 3 (your equipment), what a device reported: the largest binning, for example 4×4
  ///
  /// In en, this message translates to:
  /// **'up to {binning}'**
  String wizardFactBinning(String binning);

  /// Wizard step 3 (your equipment), what a device reported: label
  ///
  /// In en, this message translates to:
  /// **'Max slew rate'**
  String get wizardFactSlewRate;

  /// Wizard step 3 (your equipment), what a device reported: label of the mount's published tracking figures
  ///
  /// In en, this message translates to:
  /// **'Spec sheet'**
  String get wizardFactSpecSheet;

  /// Wizard step 3 (your equipment), what a device reported: label of the longest exposure without guiding
  ///
  /// In en, this message translates to:
  /// **'Unguided ceiling'**
  String get wizardFactCeiling;

  /// Wizard step 3 (your equipment), what a device reported: the unguided ceiling came from a measurement
  ///
  /// In en, this message translates to:
  /// **'{exposure} · measured {date}'**
  String wizardFactCeilingMeasured(String exposure, String date);

  /// Wizard step 3 (your equipment), what a device reported: the measurement was not good enough, so the earlier value stayed
  ///
  /// In en, this message translates to:
  /// **'{exposure} · prior kept {date}'**
  String wizardFactCeilingPrior(String exposure, String date);

  /// Wizard step 3 (your equipment), what a device reported: value of Focus offsets
  ///
  /// In en, this message translates to:
  /// **'read from the wheel'**
  String get wizardFactOffsetsRead;

  /// Wizard step 3 (your equipment), what a device reported: the focuser's step size
  ///
  /// In en, this message translates to:
  /// **'{size} µm/step'**
  String wizardFactStepMicrons(String size);

  /// Wizard step 3 (your equipment), what a device reported: label (focuser)
  ///
  /// In en, this message translates to:
  /// **'Temperature compensation'**
  String get wizardFactTempComp;

  /// Wizard step 3 (your equipment), what a device reported: value of Temperature compensation
  ///
  /// In en, this message translates to:
  /// **'available'**
  String get wizardFactAvailable;

  /// Wizard step 3 (your equipment), what a device reported: value of Temperature compensation
  ///
  /// In en, this message translates to:
  /// **'not available'**
  String get wizardFactNotAvailable;

  /// Wizard step 3 (your equipment), what a device reported: value of Reverse (rotator)
  ///
  /// In en, this message translates to:
  /// **'on'**
  String get wizardFactOn;

  /// Wizard step 3 (your equipment), what a device reported: value of Reverse (rotator)
  ///
  /// In en, this message translates to:
  /// **'off'**
  String get wizardFactOff;

  /// Spec sheet of a mount: it has encoders
  ///
  /// In en, this message translates to:
  /// **'Encoders (no periodic error)'**
  String get mountSpecEncoders;

  /// Spec sheet of a mount: no figure
  ///
  /// In en, this message translates to:
  /// **'Periodic error unknown'**
  String get mountSpecErrorUnknown;

  /// Spec sheet of a mount: peak to peak, in arcseconds
  ///
  /// In en, this message translates to:
  /// **'Periodic error {arcsec}″ p-p'**
  String mountSpecError(String arcsec);

  /// Spec sheet of a mount: peak to peak, over one turn of the worm
  ///
  /// In en, this message translates to:
  /// **'Periodic error {arcsec}″ p-p over {seconds} s'**
  String mountSpecErrorOver(String arcsec, String seconds);

  /// Spec sheet of a mount: where the figures come from
  ///
  /// In en, this message translates to:
  /// **'{source, select, manufacturer{manufacturer} measured{measured} community{community} other{{source}}}'**
  String mountSpecSource(String source);

  /// Settings → Imaging → Unguided: label of the row with the mount's published tracking figures
  ///
  /// In en, this message translates to:
  /// **'Mount spec sheet'**
  String get mountSpecRow;

  /// Settings → Imaging → Unguided, end of the value of Mount spec sheet: the mount can correct its periodic error itself
  ///
  /// In en, this message translates to:
  /// **'PEC available'**
  String get mountSpecPec;

  /// Settings → Imaging → Unguided, value of Mount spec sheet: in place of a model the sheet does not name
  ///
  /// In en, this message translates to:
  /// **'This mount'**
  String get mountSpecThisMount;

  /// Settings → Imaging → Unguided, value of Mount spec sheet: the ladder is a row of longer and longer exposures; the ceiling is the longest one with round stars
  ///
  /// In en, this message translates to:
  /// **'No spec sheet for this mount — the first unguided run measures the ceiling from the ladder.'**
  String get mountSpecNone;

  /// Settings → Imaging → Unguided, value of Mount spec sheet
  ///
  /// In en, this message translates to:
  /// **'Mount not connected.'**
  String get mountSpecNoMount;

  /// Settings → Imaging → Unguided, value of Mount spec sheet
  ///
  /// In en, this message translates to:
  /// **'Reading the mount…'**
  String get mountSpecReading;

  /// Settings → Imaging → Unguided, value of Mount spec sheet
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the mount — check its connection.'**
  String get mountSpecUnreadable;

  /// Wizard step 3 (your equipment), a value the device did not give: label
  ///
  /// In en, this message translates to:
  /// **'Pixel size + sensor geometry'**
  String get wizardGapSensor;

  /// Wizard step 3 (your equipment), a value the device did not give: Recheck is the button wizardReviewRecheck
  ///
  /// In en, this message translates to:
  /// **'The camera did not report a usable sensor. Set it in AlpacaBridge, then Recheck.'**
  String get wizardGapSensorHint;

  /// Wizard step 3 (your equipment), a value the device did not give: after "Focal length — " or "Aperture — "
  ///
  /// In en, this message translates to:
  /// **'The driver does not report it. Set it in AlpacaBridge, then Recheck.'**
  String get wizardGapOpticsHint;

  /// Wizard step 3 (your equipment), a value the device did not give: after "Filter names — "
  ///
  /// In en, this message translates to:
  /// **'The wheel reported no slots. Set it in AlpacaBridge, then Recheck.'**
  String get wizardGapNoSlots;

  /// Wizard step 3 (your equipment), a value the device did not give: after "Filter names — "
  ///
  /// In en, this message translates to:
  /// **'No slot has a name. Set it in AlpacaBridge, then Recheck.'**
  String get wizardGapNoNames;

  /// Wizard step 3 (your equipment), a value the device did not give: after "Step size — "
  ///
  /// In en, this message translates to:
  /// **'Not reported (common — e.g. ZWO EAF). Autofocus works in steps.'**
  String get wizardGapFocuserStep;

  /// Wizard step 3 (your equipment), a value the device did not give: after "Step size — "
  ///
  /// In en, this message translates to:
  /// **'Not reported (common — e.g. ZWO CAA).'**
  String get wizardGapRotatorStep;

  /// Wizard step 3 (your equipment), a value the device did not give: label when the device itself is missing
  ///
  /// In en, this message translates to:
  /// **'Device'**
  String get wizardGapDevice;

  /// Wizard step 3 (your equipment), a value the device did not give: after "Device — "
  ///
  /// In en, this message translates to:
  /// **'The assigned device is not on the bridge right now. Check power + USB, then Recheck.'**
  String get wizardGapDeviceHint;

  /// Wizard step 3 (your equipment), a value the device did not give: after "Connection — "
  ///
  /// In en, this message translates to:
  /// **'The device never finished connecting. Check it in AlpacaBridge, then Recheck.'**
  String get wizardGapConnectHint;

  /// Wizard step 3 (your equipment), a value the device did not give: after "Connection — "; reason is a whole sentence
  ///
  /// In en, this message translates to:
  /// **'Reading the device failed: {reason} Recheck to retry.'**
  String wizardGapReadFailed(String reason);

  /// Wizard step 3 (your equipment), Details of a device: field for a value the camera did not give
  ///
  /// In en, this message translates to:
  /// **'Pixel size (µm) — manual fallback'**
  String get wizardManualPixelSize;

  /// Wizard step 3 (your equipment), Details of a device: under the pixel size field
  ///
  /// In en, this message translates to:
  /// **'Only needed because the camera didn\'t report it.'**
  String get wizardManualPixelSizeNote;

  /// Wizard step 3 (your equipment), Details of a device: field for a value the driver did not give
  ///
  /// In en, this message translates to:
  /// **'Focal length (mm) — manual fallback'**
  String get wizardManualFocalLength;

  /// Wizard step 3 (your equipment), Details of a device: under the focal length field
  ///
  /// In en, this message translates to:
  /// **'Only needed because the driver didn\'t report it.'**
  String get wizardManualFocalLengthNote;

  /// Wizard step 3 (your equipment), Details of a device: field for a value the driver did not give
  ///
  /// In en, this message translates to:
  /// **'Aperture (mm) — manual fallback'**
  String get wizardManualAperture;

  /// Wizard step 3 (your equipment), Details of a device: field for names the wheel did not give
  ///
  /// In en, this message translates to:
  /// **'Filter names — manual fallback'**
  String get wizardManualFilterNames;

  /// Wizard step 3 (your equipment), Details of a device: under the filter names field
  ///
  /// In en, this message translates to:
  /// **'Only needed because the wheel didn\'t report its slots. Comma-separated, in slot order.'**
  String get wizardManualFilterNamesNote;

  /// Wizard step 3 (your equipment), Details of a device: camera field
  ///
  /// In en, this message translates to:
  /// **'Cooling target (°C)'**
  String get wizardCameraCooling;

  /// Wizard step 3 (your equipment), Details of a device: example in the empty cooling field
  ///
  /// In en, this message translates to:
  /// **'e.g. -10'**
  String get wizardCameraCoolingHint;

  /// Wizard step 3 (your equipment), Details of a device: camera field
  ///
  /// In en, this message translates to:
  /// **'Default gain'**
  String get wizardCameraGain;

  /// Wizard step 3 (your equipment), Details of a device: camera field
  ///
  /// In en, this message translates to:
  /// **'Default offset'**
  String get wizardCameraOffset;

  /// Wizard step 3 (your equipment), Details of a device: camera field
  ///
  /// In en, this message translates to:
  /// **'Read noise (e⁻)'**
  String get wizardCameraReadNoise;

  /// Wizard step 3 (your equipment), Details of a device: under the read noise field
  ///
  /// In en, this message translates to:
  /// **'Spec-sheet value — Alpaca doesn\'t report it. Feeds exposure planning; leave blank to set later in Settings.'**
  String get wizardCameraReadNoiseNote;

  /// Wizard step 3 (your equipment), Details of a device: camera field: peak quantum efficiency
  ///
  /// In en, this message translates to:
  /// **'Peak QE (%)'**
  String get wizardCameraPeakQe;

  /// Wizard step 3 (your equipment), Details of a device: focuser field
  ///
  /// In en, this message translates to:
  /// **'Step size (µm/step) — optional'**
  String get wizardFocuserStep;

  /// Wizard step 3 (your equipment), Details of a device: under the step size field
  ///
  /// In en, this message translates to:
  /// **'Refines autofocus seeding; fine to leave blank.'**
  String get wizardFocuserStepNote;

  /// Wizard step 3 (your equipment), Details of a device: focuser field
  ///
  /// In en, this message translates to:
  /// **'Backlash in (steps)'**
  String get wizardFocuserBacklashIn;

  /// Wizard step 3 (your equipment), Details of a device: focuser field
  ///
  /// In en, this message translates to:
  /// **'Backlash out (steps)'**
  String get wizardFocuserBacklashOut;

  /// Wizard step 3 (your equipment), Details of a device: telescope field
  ///
  /// In en, this message translates to:
  /// **'Reducer or Barlow factor'**
  String get wizardReducer;

  /// Wizard step 3 (your equipment), Details of a device: example in the empty reducer field
  ///
  /// In en, this message translates to:
  /// **'1 = none'**
  String get wizardReducerHint;

  /// Wizard step 3 (your equipment), Details of a device: under the reducer field while the focal length is not known. {example} is written as the field takes it, with a point
  ///
  /// In en, this message translates to:
  /// **'Scales the focal length: {example} for a Celestron reducer, 2 for a 2× Barlow. 1 = none.'**
  String wizardReducerNote(String example);

  /// Wizard step 3 (your equipment), Details of a device: under the reducer field
  ///
  /// In en, this message translates to:
  /// **'Effective focal length {mm} mm · field {width}° × {height}°.'**
  String wizardReducerField(int mm, String width, String height);

  /// Wizard step 3 (your equipment), Details of a device: under the reducer field
  ///
  /// In en, this message translates to:
  /// **'Effective focal length {mm} mm · field known once the camera reports its sensor.'**
  String wizardReducerNoField(int mm);

  /// Wizard step 3 (your equipment), Details of a device: the reducer factor is out of range; one line on a phone. The figures are written as the field takes them, with a point
  ///
  /// In en, this message translates to:
  /// **'Enter a factor between {min} and {max}× (kept {kept}×).'**
  String wizardReducerRange(String min, String max, String kept);

  /// Wizard step 4 (guiding): the line under the title. Advanced is settingsAdvancedToggle
  ///
  /// In en, this message translates to:
  /// **'Three decisions: how you guide, your exposure range, and whether to shoot the dark library now (the scope is covered anyway — perfect darks weather). Everything else is defaulted under Advanced.'**
  String get wizardGuidingIntro;

  /// Wizard step 4 (guiding): address field
  ///
  /// In en, this message translates to:
  /// **'OpenAstro Guider host:port'**
  String get wizardGuidingAddress;

  /// Wizard step 4 (guiding): button
  ///
  /// In en, this message translates to:
  /// **'Test connection'**
  String get wizardGuidingTest;

  /// Wizard step 4 (guiding): answer of Test connection with no rig
  ///
  /// In en, this message translates to:
  /// **'Not connected to a server — the server is what talks to OpenAstro Guider.'**
  String get wizardGuidingTestNoRig;

  /// Wizard step 4 (guiding): answer of Test connection; name is the guider's own
  ///
  /// In en, this message translates to:
  /// **'Connected to {name} at {address}.'**
  String wizardGuidingTestOk(String name, String address);

  /// Wizard step 4 (guiding): answer of Test connection
  ///
  /// In en, this message translates to:
  /// **'No OpenAstro Guider answered at {address} within 10 s. Check that OpenAstro Guider is running on that machine.'**
  String wizardGuidingTestNoAnswer(String address);

  /// Wizard step 4 (guiding): after "Couldn't ": Test connection failed
  ///
  /// In en, this message translates to:
  /// **'reach OpenAstro Guider at {address}'**
  String wizardGuidingActionReach(String address);

  /// Wizard step 4 (guiding): the guide camera list while nothing is picked
  ///
  /// In en, this message translates to:
  /// **'Pick a guide camera'**
  String get wizardGuidingPickCamera;

  /// Wizard step 4 (guiding): list entry: stay with the device the profile has
  ///
  /// In en, this message translates to:
  /// **'(keep {device})'**
  String wizardGuidingKeep(String device);

  /// Wizard step 4 (guiding): list entry: stay with what the guider has
  ///
  /// In en, this message translates to:
  /// **'(keep guider\'s current)'**
  String get wizardGuidingKeepCurrent;

  /// Wizard step 4 (guiding): list entry: no camera or no mount
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get wizardGuidingNone;

  /// Wizard step 4 (guiding): list: the mount that gets the guide pulses
  ///
  /// In en, this message translates to:
  /// **'Guide mount (pulse target)'**
  String get wizardGuidingMount;

  /// Wizard step 4 (guiding): list
  ///
  /// In en, this message translates to:
  /// **'Aux mount (optional)'**
  String get wizardGuidingAuxMount;

  /// Wizard step 4 (guiding): list
  ///
  /// In en, this message translates to:
  /// **'Rotator (optional)'**
  String get wizardGuidingRotator;

  /// Wizard step 4 (guiding): button: read the lists again
  ///
  /// In en, this message translates to:
  /// **'Refresh choices'**
  String get wizardGuidingRefresh;

  /// Wizard step 4 (guiding): beside Refresh choices
  ///
  /// In en, this message translates to:
  /// **'Pixel size: {size} µm — read from the camera driver.'**
  String wizardGuidingPixelSizeRead(String size);

  /// Wizard step 4 (guiding): list: guide scope or off-axis guider
  ///
  /// In en, this message translates to:
  /// **'Guide setup'**
  String get wizardGuidingSetup;

  /// Wizard step 4 (guiding): entry of Guide setup
  ///
  /// In en, this message translates to:
  /// **'Off-axis guider (OAG)'**
  String get wizardGuidingOag;

  /// Wizard step 4 (guiding): with an off-axis guider, while the telescope has no focal length. The screen is wizardStageEquipment
  ///
  /// In en, this message translates to:
  /// **'Guide focal length: derived from the main optics — fix the telescope focal length on the equipment screen first.'**
  String get wizardGuidingOagNoFocal;

  /// Wizard step 4 (guiding): with an off-axis guider
  ///
  /// In en, this message translates to:
  /// **'Guide focal length: {mm} mm (derived from the main optics).'**
  String wizardGuidingOagFocal(int mm);

  /// Wizard step 4 (guiding): field
  ///
  /// In en, this message translates to:
  /// **'Guide scope focal length (mm)'**
  String get wizardGuidingScopeFocal;

  /// Wizard step 4 (guiding): heading above Shortest and Longest
  ///
  /// In en, this message translates to:
  /// **'Guide exposure range'**
  String get wizardGuidingRange;

  /// Wizard step 4 (guiding): list: the shortest guide exposure
  ///
  /// In en, this message translates to:
  /// **'Shortest'**
  String get wizardGuidingShortest;

  /// Wizard step 4 (guiding): list: the longest guide exposure
  ///
  /// In en, this message translates to:
  /// **'Longest'**
  String get wizardGuidingLongest;

  /// Wizard step 4 (guiding): under the exposure range
  ///
  /// In en, this message translates to:
  /// **'Shortest exposure must not exceed the longest.'**
  String get wizardGuidingRangeBad;

  /// Wizard step 4 (guiding): under the exposure range
  ///
  /// In en, this message translates to:
  /// **'One choice, two consumers: the dark library covers exactly this range, and guiding stays within it — they can never disagree. Fast mounts (iOptron-class) often guide best short (0.5–2 s); slower mounts may want 2–4 s.'**
  String get wizardGuidingRangeNote;

  /// Wizard step 4 (guiding): field under Advanced
  ///
  /// In en, this message translates to:
  /// **'Guide pixel size (µm)'**
  String get wizardGuidingPixelSize;

  /// Wizard step 4 (guiding): under the guide pixel size field
  ///
  /// In en, this message translates to:
  /// **'Normally read from the camera driver — only needed for a non-Alpaca guide camera.'**
  String get wizardGuidingPixelSizeNote;

  /// Wizard step 4 (guiding): field under Advanced
  ///
  /// In en, this message translates to:
  /// **'Dither (main-camera pixels)'**
  String get wizardGuidingDither;

  /// Wizard step 4 (guiding): field under Advanced
  ///
  /// In en, this message translates to:
  /// **'Settle tolerance (arc-seconds)'**
  String get wizardGuidingSettleTolerance;

  /// Wizard step 4 (guiding): field under Advanced
  ///
  /// In en, this message translates to:
  /// **'Settle time (s)'**
  String get wizardGuidingSettleTime;

  /// Plan sheet caption above the last targets imaged or searched (uppercase)
  ///
  /// In en, this message translates to:
  /// **'RECENT'**
  String get planRecent;

  /// Recent target that never clears 30° tonight (second line, lower case)
  ///
  /// In en, this message translates to:
  /// **'not up tonight'**
  String get planNotUpTonight;

  /// Picked target card: the target never reaches 30° before dawn
  ///
  /// In en, this message translates to:
  /// **'Not above 30° tonight'**
  String get planNotAbove30;

  /// Picked target card: hours from now to dawn the target is above 30°
  ///
  /// In en, this message translates to:
  /// **'{hours} h left above 30°'**
  String planHoursLeft(String hours);

  /// Plan warning: only this many of the typed frames fit before the target drops below 30° or dawn
  ///
  /// In en, this message translates to:
  /// **'Fits {fits} of them before 30°/dawn'**
  String planFramesFit(int fits);

  /// Polar align (#2082): caution under the readout or the check's verdict when a point's frames stayed scattered after their retake
  ///
  /// In en, this message translates to:
  /// **'Noisy measurement: the solves at one point scattered more than 3″, even after a retake. Check focus and seeing, or take more frames per point.'**
  String get polarNoisyMeasurement;

  /// Polar align, while the bolts are turned: heading of the notice that the live numbers count no more, because more than the bolts moved. The cause is not known: a slipped mount, a leaning tripod or a camera that turned in its holder
  ///
  /// In en, this message translates to:
  /// **'The mount or the camera shifted while the bolts were turned'**
  String get polarShiftTitle;

  /// Polar align: what may have happened and what to do, under polarShiftTitle, over the Measure again button
  ///
  /// In en, this message translates to:
  /// **'The mount may have slipped, the tripod may lean, or the camera may have turned in its holder. These numbers no longer count. Take your hands off the mount, then measure again. The mount will move.'**
  String get polarShiftBody;

  /// Polar align: button under polarShiftBody; the mount goes back to where the run began and measures the axis afresh
  ///
  /// In en, this message translates to:
  /// **'Measure again'**
  String get polarMeasureAgain;

  /// Polar align: error message tail after "Couldn't " when Measure again fails; lower-case, no period
  ///
  /// In en, this message translates to:
  /// **'measure again'**
  String get polarActionMeasureAgain;

  /// Polar align result: the four points of the check do not lie on one circle. Names the button polarAdjustAgain
  ///
  /// In en, this message translates to:
  /// **'The mount did not turn cleanly during this check, so its result is less sure. Check that nothing is loose, then tap Adjust again to measure again.'**
  String get polarTurnNotClean;

  /// Polar align (#2519): caution under the live numbers while the bolts are turned, when the photos show that the camera bends in its mounting as the mount turns
  ///
  /// In en, this message translates to:
  /// **'The guide scope or the camera moves while the mount turns, so these numbers are only rough. Tighten both, and their cables, then start again.'**
  String get polarCameraMovesReadout;

  /// Polar align result (#2519): in place of Excellent, Good and so on, when the guide scope or the camera moved while the mount turned
  ///
  /// In en, this message translates to:
  /// **'Not rated'**
  String get polarVerdictNotRated;

  /// Polar align result: what Not rated means and what to do. Names the button polarAdjustAgain
  ///
  /// In en, this message translates to:
  /// **'The guide scope or the camera moves while the mount turns, so this error is only rough. Tighten both, and their cables, then tap Adjust again.'**
  String get polarVerdictNotRatedMeaning;

  /// Polar Aligner stop cause mount_shifted. Names the button polarMeasureAgain
  ///
  /// In en, this message translates to:
  /// **'The mount or the camera shifted, so Ara stopped the motors. They start again after Measure again.'**
  String get polarAlignerStopMountShifted;

  /// Polar align readout (#2072): an error with its 1σ uncertainty, e.g. '+0.2′ ± 1.1′'
  ///
  /// In en, this message translates to:
  /// **'{value} ± {sigma}'**
  String polarErrorWithSigma(String value, String sigma);

  /// Polar align (#2072): the error is inside the tolerance but the error plus twice its 1σ is not, so the alignment is not confirmed (Done stays available)
  ///
  /// In en, this message translates to:
  /// **'Inside your {tolerance}′ tolerance, but at ± {sigma} this measurement can\'t confirm the alignment. Larger turns help most: 20° in place of 10° cuts the uncertainty about four times (Polar align turn in Settings).'**
  String polarUnconfirmedBySigma(String tolerance, String sigma);

  /// Polar Aligner block (#2072): the motors converged inside the tolerance, but the error plus twice its 1σ is outside it, so the alignment is not confirmed
  ///
  /// In en, this message translates to:
  /// **'The motors stopped inside your {tolerance}′ tolerance, but at ± {sigma} this measurement can\'t confirm the alignment. More moves cannot help; larger turns do (20° in place of 10° cuts the uncertainty about four times), so start again with a larger turn.'**
  String polarAlignerConvergedUnconfirmed(String tolerance, String sigma);

  /// Guiding residual tooltip (#2072): the residual is above Polar Align's figure by more than their combined 1σ; both figures with their uncertainty, both causes and how to tell them apart
  ///
  /// In en, this message translates to:
  /// **'Polar Align and guiding disagree ({align} ± {alignSigma} vs at least {guiding} ± {guidingSigma}), by more than their combined uncertainty. The mount shifted since the alignment, the guide scope bends as the mount turns, or the Polar Align figure is too low. Run Polar Align again.'**
  String paResidualDetailDisagreeSigma(
    String align,
    String alignSigma,
    String guiding,
    String guidingSigma,
  );

  /// Settings > Imaging > Polar align (#2082): which camera measures the axis and runs the live loop
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get polarKnobCamera;

  /// Settings > Imaging > Polar align (#2082): camera choice, the guide camera (the default)
  ///
  /// In en, this message translates to:
  /// **'Guide camera'**
  String get polarKnobCameraGuide;

  /// Settings > Imaging > Polar align (#2082): camera choice, the main camera with its own solver
  ///
  /// In en, this message translates to:
  /// **'Main camera'**
  String get polarKnobCameraMain;

  /// Settings > Imaging > Polar align (#2082): how many frames are averaged at each point of a measurement, with its accepted range
  ///
  /// In en, this message translates to:
  /// **'Frames per point (1 to 5)'**
  String get polarKnobFramesPerPoint;

  /// Settings > Imaging > Polar align (#2082): hint under frames per point
  ///
  /// In en, this message translates to:
  /// **'Averaged; a point scattered over 3″ is retaken once'**
  String get polarKnobFramesPerPointHint;

  /// Settings → Imaging → Polar align: section heading over the routine's knobs
  ///
  /// In en, this message translates to:
  /// **'Polar align'**
  String get polarKnobSection;

  /// Settings → Imaging → Polar align: tolerance field label with its accepted range
  ///
  /// In en, this message translates to:
  /// **'Tolerance (arcmin, 0.1 to 10)'**
  String get polarKnobTolerance;

  /// Settings → Imaging → Polar align: main camera exposure field label with its accepted range
  ///
  /// In en, this message translates to:
  /// **'Main camera exposure (s, 0.1 to 60)'**
  String get polarKnobMainExposure;

  /// Imaging > Polar align settings panel hint
  ///
  /// In en, this message translates to:
  /// **'A Polar Aligner\'s motors stop once the error is inside it'**
  String get polarKnobToleranceHint;

  /// The Polar Aligner (glossary term): a motorised device that turns the mount's polar axis. Block heading in Polar align, row in Settings > Devices, status line
  ///
  /// In en, this message translates to:
  /// **'Polar Aligner'**
  String get polarAligner;

  /// Polar Aligner block before the routine starts
  ///
  /// In en, this message translates to:
  /// **'After Start, Ara measures, makes a small test move on each axis, then turns the motors until the error is inside your {tolerance}′ tolerance.'**
  String polarAlignerIdle(String tolerance);

  /// Polar Aligner block when Turned by is By hand
  ///
  /// In en, this message translates to:
  /// **'Motors off. Turn the bolts by hand.'**
  String get polarAlignerByHand;

  /// Polar Aligner block and status line: the test move, e.g. 'Test move · azimuth 2.0′ east'
  ///
  /// In en, this message translates to:
  /// **'Test move · {axis} {amount}′ {direction}'**
  String polarAlignerTestMove(String axis, String amount, String direction);

  /// Polar Aligner block and status line: a correction, e.g. 'Moving azimuth 6.1′ east'
  ///
  /// In en, this message translates to:
  /// **'Moving {axis} {amount}′ {direction}'**
  String polarAlignerMoving(String axis, String amount, String direction);

  /// Polar Aligner block and status line: waiting the device's settle time
  ///
  /// In en, this message translates to:
  /// **'Letting the mount settle · {seconds} s'**
  String polarAlignerSettling(String seconds);

  /// Polar Aligner block and status line: the frame after a move
  ///
  /// In en, this message translates to:
  /// **'Measuring the new error…'**
  String get polarAlignerMeasuring;

  /// Polar Aligner block: the device is going home
  ///
  /// In en, this message translates to:
  /// **'Going back to its zero…'**
  String get polarAlignerHoming;

  /// Polar Aligner block: the motors rest inside the tolerance
  ///
  /// In en, this message translates to:
  /// **'{moves, plural, =1{Inside your {tolerance}′ tolerance after 1 move.} other{Inside your {tolerance}′ tolerance after {moves} moves.}} Finish with Done. If the error drifts out, the motors correct again.'**
  String polarAlignerConverged(int moves, String tolerance);

  /// Polar Aligner block: the motors rest inside the tolerance, while the polar-align settings (and so the tolerance in arcminutes) are not loaded from the rig
  ///
  /// In en, this message translates to:
  /// **'{moves, plural, =1{Inside your tolerance after 1 move.} other{Inside your tolerance after {moves} moves.}} If the error drifts out, the motors correct again.'**
  String polarAlignerConvergedPlain(int moves);

  /// Fills polarAlignerTestMove / polarAlignerMoving and the stop sentences: the azimuth axis, lower case
  ///
  /// In en, this message translates to:
  /// **'azimuth'**
  String get polarAlignerAxisAzimuth;

  /// Fills polarAlignerTestMove / polarAlignerMoving and the stop sentences: the altitude axis, lower case
  ///
  /// In en, this message translates to:
  /// **'altitude'**
  String get polarAlignerAxisAltitude;

  /// Fills polarAlignerTestMove / polarAlignerMoving: an azimuth move toward east
  ///
  /// In en, this message translates to:
  /// **'east'**
  String get polarAlignerEast;

  /// Fills polarAlignerTestMove / polarAlignerMoving: an azimuth move toward west
  ///
  /// In en, this message translates to:
  /// **'west'**
  String get polarAlignerWest;

  /// Fills polarAlignerTestMove / polarAlignerMoving: an altitude move up
  ///
  /// In en, this message translates to:
  /// **'up'**
  String get polarAlignerUp;

  /// Fills polarAlignerTestMove / polarAlignerMoving: an altitude move down
  ///
  /// In en, this message translates to:
  /// **'down'**
  String get polarAlignerDown;

  /// Polar Aligner block: the device's position on each axis, signed arcminutes such as +12.4′ (— for an axis it does not report)
  ///
  /// In en, this message translates to:
  /// **'From its zero: azimuth {azimuth} · altitude {altitude}'**
  String polarAlignerPosition(String azimuth, String altitude);

  /// Polar Aligner block: the device reports no position
  ///
  /// In en, this message translates to:
  /// **'This device doesn\'t report its position.'**
  String get polarAlignerNoPosition;

  /// Polar Aligner block after the motors stopped
  ///
  /// In en, this message translates to:
  /// **'Carry on by hand: the arrows show which bolt to turn.'**
  String get polarAlignerCarryOn;

  /// Polar Aligner block: red button that stops the motors
  ///
  /// In en, this message translates to:
  /// **'Stop motors'**
  String get polarAlignerStopMotors;

  /// Polar Aligner block: button that sends the device to its zero
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get polarAlignerHome;

  /// Polar Aligner block: main button that corrects with the motors again after a stop
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get polarAlignerResume;

  /// Polar Aligner block: why Resume and Home are off after the link was lost
  ///
  /// In en, this message translates to:
  /// **'Resume once it answers again. Home comes back then.'**
  String get polarAlignerLinkLostCaption;

  /// Polar Aligner block and Settings > Devices: the device only offers its own loop
  ///
  /// In en, this message translates to:
  /// **'Ara can\'t move this Polar Aligner yet: it only runs its own alignment.'**
  String get polarAlignerNotDrivableLoop;

  /// Polar Aligner block and Settings > Devices: the device's Info could not be read
  ///
  /// In en, this message translates to:
  /// **'Ara couldn\'t read what this Polar Aligner can do, so it won\'t move it.'**
  String get polarAlignerNotDrivableInfo;

  /// Polar Aligner block: follows a not-drivable sentence
  ///
  /// In en, this message translates to:
  /// **'Turn the bolts by hand.'**
  String get polarAlignerTurnByHand;

  /// Polar Aligner stop cause wrong_direction
  ///
  /// In en, this message translates to:
  /// **'A move on {axis} went the wrong way, so Ara stopped the motors. The Polar Aligner may be set up reversed on that axis.'**
  String polarAlignerStopWrongDirection(String axis);

  /// Polar Aligner stop cause wrong_scale
  ///
  /// In en, this message translates to:
  /// **'A move on {axis} didn\'t go the distance asked, so Ara stopped the motors. Check the Polar Aligner\'s step setting.'**
  String polarAlignerStopWrongScale(String axis);

  /// Polar Aligner stop cause device_fault, with the device's own text
  ///
  /// In en, this message translates to:
  /// **'The Polar Aligner reported a fault: “{text}”.'**
  String polarAlignerStopDeviceFault(String text);

  /// Polar Aligner stop cause not_calibrated, with the device's own text
  ///
  /// In en, this message translates to:
  /// **'The Polar Aligner isn\'t calibrated, so it refused to move: “{text}”. Calibrate it in its own app, then Resume.'**
  String polarAlignerStopNotCalibrated(String text);

  /// Polar Aligner stop cause device_refused, with the device's own text
  ///
  /// In en, this message translates to:
  /// **'The Polar Aligner refused the move: “{text}”.'**
  String polarAlignerStopDeviceRefused(String text);

  /// Polar Aligner stop cause diverging
  ///
  /// In en, this message translates to:
  /// **'The error grew after two corrections in a row, so Ara stopped the motors.'**
  String get polarAlignerStopDiverging;

  /// Polar Aligner stop cause timeout
  ///
  /// In en, this message translates to:
  /// **'The Polar Aligner was still moving after 60 s, so Ara stopped it.'**
  String get polarAlignerStopTimeout;

  /// Polar Aligner stop cause link_lost
  ///
  /// In en, this message translates to:
  /// **'Lost the link to the Polar Aligner. Ara stops its motors as soon as it answers again.'**
  String get polarAlignerStopLinkLost;

  /// Polar Aligner stop cause mount_tracking
  ///
  /// In en, this message translates to:
  /// **'The Polar Aligner can\'t move while the mount tracks. Turn tracking off in the Mount window, then Resume.'**
  String get polarAlignerStopMountTracking;

  /// Polar Aligner stop cause mount_slewing
  ///
  /// In en, this message translates to:
  /// **'The Polar Aligner can\'t move while the mount slews. Resume once the mount stops.'**
  String get polarAlignerStopMountSlewing;

  /// Polar Aligner stop cause stopped_by_user
  ///
  /// In en, this message translates to:
  /// **'You stopped the motors.'**
  String get polarAlignerStopByUser;

  /// Polar Aligner stop cause stop_not_confirmed (#2069): the device did not report both axes still after three Stops in 3 s
  ///
  /// In en, this message translates to:
  /// **'Ara sent Stop, but the Polar Aligner didn\'t confirm its motors stopped. Cut its power if it still moves. Ara sends Stop again at each measurement.'**
  String get polarAlignerStopNotConfirmed;

  /// Polar Aligner stop cause stop_confirmed (#2069): a Stop owed from before the run was confirmed at a later measurement; the run waits for the person's Resume
  ///
  /// In en, this message translates to:
  /// **'The Polar Aligner has now confirmed its motors stopped. Ara won\'t move them again until you Resume.'**
  String get polarAlignerStopConfirmed;

  /// Polar Aligner stop cause travel_limit (#2069): the next move would take an axis past the run's travel cap
  ///
  /// In en, this message translates to:
  /// **'The Polar Aligner has moved as far as one run allows, so Ara stopped the motors. Check the alignment by hand.'**
  String get polarAlignerStopTravelLimit;

  /// Polar Aligner stop cause move_limit (#2069): a run sends 40 moves at most
  ///
  /// In en, this message translates to:
  /// **'The Polar Aligner made 40 moves without reaching your tolerance, so Ara stopped the motors.'**
  String get polarAlignerStopMoveLimit;

  /// Polar Aligner stop with a cause this app does not know
  ///
  /// In en, this message translates to:
  /// **'Ara stopped the motors.'**
  String get polarAlignerStopUnknown;

  /// Polar Aligner stop with a cause this app does not know, with the device's own text
  ///
  /// In en, this message translates to:
  /// **'Ara stopped the motors: “{text}”.'**
  String polarAlignerStopUnknownText(String text);

  /// Status line: the Polar Aligner's motors stopped
  ///
  /// In en, this message translates to:
  /// **'Stopped'**
  String get polarAlignerStopped;

  /// Settings > Devices: the Polar Aligner can be driven and is still
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get polarAlignerReady;

  /// Settings > Devices: a Polar Aligner Ara cannot drive yet
  ///
  /// In en, this message translates to:
  /// **'Can\'t drive yet'**
  String get polarAlignerCantDrive;

  /// Settings > Devices: a Polar Aligner whose Info could not be read
  ///
  /// In en, this message translates to:
  /// **'Can\'t read it'**
  String get polarAlignerCantRead;

  /// Settings > Devices: no Polar Aligner found
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get polarAlignerNone;

  /// Settings > Devices: caption with no Polar Aligner
  ///
  /// In en, this message translates to:
  /// **'No connected device offers polar-alignment moves. Polar align shows the turns and you make them.'**
  String get polarAlignerFoundNone;

  /// Settings > Devices: caption when the mount carries the Polar Aligner
  ///
  /// In en, this message translates to:
  /// **'Found on the mount: its motors are built in.'**
  String get polarAlignerFoundMount;

  /// Settings > Devices: caption when a separate base (a Switch) carries the Polar Aligner
  ///
  /// In en, this message translates to:
  /// **'Found on the polar base.'**
  String get polarAlignerFoundBase;

  /// Settings > Devices, under the Polar Aligner: Motors or By hand
  ///
  /// In en, this message translates to:
  /// **'Turned by'**
  String get polarAlignerTurnedBy;

  /// Settings > Devices, Turned by: the routine turns the motors
  ///
  /// In en, this message translates to:
  /// **'Motors'**
  String get polarAlignerMotors;

  /// Settings > Devices, Turned by: the person turns the bolts
  ///
  /// In en, this message translates to:
  /// **'By hand'**
  String get polarAlignerByHandOption;

  /// Settings > Devices, Turned by Motors: caption
  ///
  /// In en, this message translates to:
  /// **'Polar align turns the motors after each measurement.'**
  String get polarAlignerMotorsCaption;

  /// Settings > Devices, Turned by By hand: caption
  ///
  /// In en, this message translates to:
  /// **'Polar align shows the turns and you make them.'**
  String get polarAlignerHandCaption;

  /// Completes 'Couldn't …': Resume failed
  ///
  /// In en, this message translates to:
  /// **'resume the motors'**
  String get polarAlignerActionResume;

  /// Completes 'Couldn't …': Home failed
  ///
  /// In en, this message translates to:
  /// **'send the Polar Aligner home'**
  String get polarAlignerActionHome;

  /// Imaging > Polar align settings panel: switch for the profile's polar_aligner_auto
  ///
  /// In en, this message translates to:
  /// **'Correct with the Polar Aligner\'s motors'**
  String get polarKnobAlignerAuto;

  /// Imaging > Polar align settings panel hint
  ///
  /// In en, this message translates to:
  /// **'On a rig with a Polar Aligner, Polar align turns its motors after each measurement'**
  String get polarKnobAlignerAutoOn;

  /// Imaging > Polar align settings panel hint
  ///
  /// In en, this message translates to:
  /// **'Off: Polar align shows the turns and you make them'**
  String get polarKnobAlignerAutoOff;

  /// Advanced Mode Polar Align Start card: the row that opens the routine's four knobs
  ///
  /// In en, this message translates to:
  /// **'Advanced'**
  String get polarAdvancedTitle;

  /// Advanced Mode Polar Align Start card: the range a knob accepts, as it follows 'Use '
  ///
  /// In en, this message translates to:
  /// **'{min} to {max}'**
  String polarAdvancedRange(String min, String max);

  /// Advanced Mode Polar Align Start card: under a knob field that holds a value the rig would refuse; range is the accepted range
  ///
  /// In en, this message translates to:
  /// **'Out of range: use {range}'**
  String polarAdvancedOutOfRange(String range);

  /// Advanced Mode Polar Align Start card: a knob save failed; reason is the sentence saying why
  ///
  /// In en, this message translates to:
  /// **'{reason} The field is back to the rig\'s value.'**
  String polarAdvancedSaveFailed(String reason);

  /// Emergency stop: the Polar Aligner's stop failed
  ///
  /// In en, this message translates to:
  /// **'POLAR ALIGNER MAY STILL BE MOVING (stop failed)'**
  String get estopFailPolarAligner;

  /// Rail and deck word for Tonight's Best
  ///
  /// In en, this message translates to:
  /// **'Best'**
  String get bestNav;

  /// Tonight's Best screen title
  ///
  /// In en, this message translates to:
  /// **'Tonight\'s Best'**
  String get bestTitle;

  /// Subtitle: when the list was ranked (HH:MM)
  ///
  /// In en, this message translates to:
  /// **'for the rest of tonight · updated {time}'**
  String bestSubtitle(String time);

  /// Phone app: a page's button in the bottom bar; 12 px, about 70 px wide
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get phoneSearch;

  /// Phone app, Library: the bar's button (and its sheet) to group and filter the sessions; 12 px, about 70 px wide
  ///
  /// In en, this message translates to:
  /// **'Sessions'**
  String get phoneSessions;

  /// Phone app, Sky Album: the bar's button (and its sheet) for the catalogs shown; 12 px, about 70 px wide
  ///
  /// In en, this message translates to:
  /// **'Catalogs'**
  String get phoneCatalogs;

  /// Phone app, Sky Map: the title over the Go to question
  ///
  /// In en, this message translates to:
  /// **'Move the mount?'**
  String get phoneMoveMount;

  /// Phone app, Tonight's Best: the bar's button and its sheet; 12 px, about 70 px wide
  ///
  /// In en, this message translates to:
  /// **'Filter'**
  String get phoneFilter;

  /// Phone app, Tonight's Best: the same button with how many filters are on
  ///
  /// In en, this message translates to:
  /// **'Filter · {count}'**
  String phoneFilterCount(int count);

  /// Phone app, over the list: how it is sorted; the filters follow
  ///
  /// In en, this message translates to:
  /// **'Sort: {sort}'**
  String bestSortedBy(String sort);

  /// Phone app, Sort sheet: under Best
  ///
  /// In en, this message translates to:
  /// **'Height, time left, moon and fit together'**
  String get bestSortScoreHint;

  /// Under Most hours
  ///
  /// In en, this message translates to:
  /// **'Most time left before dawn'**
  String get bestSortHoursHint;

  /// Under Transit
  ///
  /// In en, this message translates to:
  /// **'Reaches its highest point first'**
  String get bestSortTransitHint;

  /// Under Altitude now
  ///
  /// In en, this message translates to:
  /// **'Highest in the sky right now'**
  String get bestSortAltitudeHint;

  /// Phone app, over the list: the peak altitude filter
  ///
  /// In en, this message translates to:
  /// **'above {deg}°'**
  String bestAbove(int deg);

  /// Phone app, Filter sheet: closes it over the list
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Show 1 target} other{Show {count} targets}}'**
  String bestShowTargets(int count);

  /// Phone app, a target's row: how long it can still be imaged tonight
  ///
  /// In en, this message translates to:
  /// **'{hours} h left'**
  String bestHoursLeft(String hours);

  /// A target's card: hours left, over 'left tonight'
  ///
  /// In en, this message translates to:
  /// **'{hours} h'**
  String bestHoursShort(String hours);

  /// Phone app, a target's row: it is not up yet
  ///
  /// In en, this message translates to:
  /// **'from {time}'**
  String bestFrom(String time);

  /// A target's card, under the hours
  ///
  /// In en, this message translates to:
  /// **'left tonight'**
  String get bestFactLeft;

  /// A target's card, under the time it stands highest
  ///
  /// In en, this message translates to:
  /// **'highest'**
  String get bestFactHighest;

  /// A target's card, under its greatest altitude
  ///
  /// In en, this message translates to:
  /// **'at its best'**
  String get bestFactPeak;

  /// A target's card: beside the hours, from–to
  ///
  /// In en, this message translates to:
  /// **'Can be imaged'**
  String get bestFactWindow;

  /// A target's card: over the reasons
  ///
  /// In en, this message translates to:
  /// **'Why it is on the list'**
  String get bestWhyHead;

  /// A target's card: closes the page over the sky
  ///
  /// In en, this message translates to:
  /// **'Show on the Sky Map'**
  String get bestShowSky;

  /// Plan sheet button that opens Tonight's Best
  ///
  /// In en, this message translates to:
  /// **'See all'**
  String get bestSeeAll;

  /// Tonight's Best: rank again
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get bestRefresh;

  /// Sort control label
  ///
  /// In en, this message translates to:
  /// **'Sort'**
  String get bestSort;

  /// Sort: the ranking itself, best first
  ///
  /// In en, this message translates to:
  /// **'Best'**
  String get bestSortScore;

  /// Sort by transit time; also the transit label
  ///
  /// In en, this message translates to:
  /// **'Transit'**
  String get bestSortTransit;

  /// Sort by altitude now
  ///
  /// In en, this message translates to:
  /// **'Altitude now'**
  String get bestSortAltitude;

  /// Type chips label
  ///
  /// In en, this message translates to:
  /// **'Type'**
  String get bestType;

  /// Type chip: every type
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get bestTypeAll;

  /// Type chip
  ///
  /// In en, this message translates to:
  /// **'Galaxy'**
  String get bestTypeGalaxy;

  /// Type chip
  ///
  /// In en, this message translates to:
  /// **'Nebula'**
  String get bestTypeNebula;

  /// Type chip
  ///
  /// In en, this message translates to:
  /// **'Cluster'**
  String get bestTypeCluster;

  /// Type chip
  ///
  /// In en, this message translates to:
  /// **'Planetary nebula'**
  String get bestTypePlanetary;

  /// Type chip
  ///
  /// In en, this message translates to:
  /// **'Other'**
  String get bestTypeOther;

  /// Show control label
  ///
  /// In en, this message translates to:
  /// **'Show'**
  String get bestShow;

  /// Show: the whole night
  ///
  /// In en, this message translates to:
  /// **'All night'**
  String get bestShowAll;

  /// Show: only Targets up now
  ///
  /// In en, this message translates to:
  /// **'Up now'**
  String get bestShowUp;

  /// Peak altitude control label
  ///
  /// In en, this message translates to:
  /// **'Peak altitude (at transit)'**
  String get bestPeak;

  /// Peak altitude: no minimum
  ///
  /// In en, this message translates to:
  /// **'Any'**
  String get bestPeakAny;

  /// Peak altitude minimum
  ///
  /// In en, this message translates to:
  /// **'{deg}°'**
  String bestPeakDeg(int deg);

  /// Time range control label: keep Targets whose dark window overlaps these local hours
  ///
  /// In en, this message translates to:
  /// **'Imaging hours'**
  String get bestHours;

  /// Imaging hours: no range
  ///
  /// In en, this message translates to:
  /// **'Any time'**
  String get bestHoursAny;

  /// Imaging hours: opens the time pickers
  ///
  /// In en, this message translates to:
  /// **'Pick hours'**
  String get bestHoursPick;

  /// Imaging hours as set, 24-hour local times
  ///
  /// In en, this message translates to:
  /// **'{from}-{to}'**
  String bestHoursRange(String from, String to);

  /// Time picker title for the start of the imaging hours
  ///
  /// In en, this message translates to:
  /// **'Imaging starts'**
  String get bestHoursFromHelp;

  /// Time picker title for the end of the imaging hours
  ///
  /// In en, this message translates to:
  /// **'Imaging ends'**
  String get bestHoursToHelp;

  /// Fits my field control label
  ///
  /// In en, this message translates to:
  /// **'Field'**
  String get bestField;

  /// Only Targets that fit the field
  ///
  /// In en, this message translates to:
  /// **'Fits my field'**
  String get bestFitsOn;

  /// Every Target, whatever its fit
  ///
  /// In en, this message translates to:
  /// **'All fields'**
  String get bestFitsOff;

  /// Why Fits my field is off
  ///
  /// In en, this message translates to:
  /// **'Field not known. Set your camera and telescope in Settings.'**
  String get bestFieldUnknown;

  /// Count line
  ///
  /// In en, this message translates to:
  /// **'{shown} of {total} Targets'**
  String bestCount(int shown, int total);

  /// Filter control label: the sides of the sky a Target must stand on tonight, picked as chips N to NW
  ///
  /// In en, this message translates to:
  /// **'Direction'**
  String get bestDirection;

  /// Under the direction chips: which Targets a picked direction keeps. now = Up now is on, hours = Imaging hours are set, both = both, other = neither
  ///
  /// In en, this message translates to:
  /// **'{counted, select, now{Stands there for an hour or more from now on.} hours{Stands there for an hour or more in your imaging hours.} both{Stands there for an hour or more from now on, in your imaging hours.} other{Stands there for an hour or more of the whole night.}}'**
  String bestDirectionNote(String counted);

  /// Screen reader words for a Target's small height curve; direction is a compassWord
  ///
  /// In en, this message translates to:
  /// **'Highest tonight at {time}: {deg}°, {direction}'**
  String bestCurve(String time, int deg, String direction);

  /// Screen reader words after bestCurve: the Target climbs at this moment
  ///
  /// In en, this message translates to:
  /// **'Rising now'**
  String get bestCurveRising;

  /// Screen reader words after bestCurve: the Target goes down at this moment
  ///
  /// In en, this message translates to:
  /// **'Sinking now'**
  String get bestCurveSinking;

  /// A compass point as a whole word, for a screen reader (deviceCompass has the letters)
  ///
  /// In en, this message translates to:
  /// **'{point, select, n{north} ne{northeast} e{east} se{southeast} s{south} sw{southwest} w{west} other{northwest}}'**
  String compassWord(String point);

  /// Note under the controls
  ///
  /// In en, this message translates to:
  /// **'Sort and filters are kept on this device.'**
  String get bestKept;

  /// Framing fit
  ///
  /// In en, this message translates to:
  /// **'Too small'**
  String get bestFitTooSmall;

  /// Framing fit
  ///
  /// In en, this message translates to:
  /// **'Fills the frame'**
  String get bestFitFills;

  /// Framing fit
  ///
  /// In en, this message translates to:
  /// **'Needs a mosaic'**
  String get bestFitMosaic;

  /// Best dark window, e.g. 20:40-03:20
  ///
  /// In en, this message translates to:
  /// **'Best {range}'**
  String bestWindow(String range);

  /// Peak altitude of the Target
  ///
  /// In en, this message translates to:
  /// **'Highest {deg}°'**
  String bestHighest(int deg);

  /// Altitude line of a Target under the horizon
  ///
  /// In en, this message translates to:
  /// **'Now: below the horizon'**
  String get bestNowBelow;

  /// Moon distance on a Target the Moon affects
  ///
  /// In en, this message translates to:
  /// **'Moon {deg}° away: brighter sky'**
  String bestMoon(int deg);

  /// Marker and disabled button
  ///
  /// In en, this message translates to:
  /// **'In Queue'**
  String get bestInQueue;

  /// Marker: already imaged
  ///
  /// In en, this message translates to:
  /// **'Collected'**
  String get bestCollected;

  /// Opens the plan sheet on the Target
  ///
  /// In en, this message translates to:
  /// **'Image this'**
  String get bestImage;

  /// Adds the Target while a plan runs
  ///
  /// In en, this message translates to:
  /// **'Add to Queue'**
  String get bestAddToQueue;

  /// Pill after the add
  ///
  /// In en, this message translates to:
  /// **'{name} added to the Queue'**
  String bestAdded(String name);

  /// Empty state
  ///
  /// In en, this message translates to:
  /// **'Nothing well placed tonight'**
  String get bestNoneTitle;

  /// Empty state text
  ///
  /// In en, this message translates to:
  /// **'No Target stays above 30° long enough for this rig tonight. Try again tomorrow, or search for a Target by name.'**
  String get bestNoneBody;

  /// Empty target list, after nightNoFullDark
  ///
  /// In en, this message translates to:
  /// **'Ara lists Targets only for hours of full dark. You can still search for a Target by name.'**
  String get bestNoFullDarkBody;

  /// Empty state action
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get bestSearch;

  /// Empty state
  ///
  /// In en, this message translates to:
  /// **'Set your site'**
  String get bestNoSiteTitle;

  /// Empty state text
  ///
  /// In en, this message translates to:
  /// **'Tonight\'s Best ranks by where you are. Add your site and the list fills in.'**
  String get bestNoSiteBody;

  /// Empty state action
  ///
  /// In en, this message translates to:
  /// **'Set site'**
  String get bestSetSite;

  /// Filters hide every Target
  ///
  /// In en, this message translates to:
  /// **'No Targets match'**
  String get bestNoMatchTitle;

  /// Empty state text
  ///
  /// In en, this message translates to:
  /// **'Your filters hide every Target.'**
  String get bestNoMatchBody;

  /// Resets the four filters
  ///
  /// In en, this message translates to:
  /// **'Clear filters'**
  String get bestClearFilters;

  /// Strip text
  ///
  /// In en, this message translates to:
  /// **'Rig not connected'**
  String get bestRigOff;

  /// Note when the rig is not connected
  ///
  /// In en, this message translates to:
  /// **'Planning offline: ranked from your saved site and telescope. Image this plans now; the rig runs it later.'**
  String get bestOffline;

  /// Error text
  ///
  /// In en, this message translates to:
  /// **'Could not rank tonight\'s Targets.'**
  String get bestLoadFailed;

  /// Error action
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get bestRetry;

  /// Refusal (no-camera): the daemon has no camera to take the frame with, to stop the exposure of, or to cool
  ///
  /// In en, this message translates to:
  /// **'No camera is connected. Connect one in Camera settings, then try again.'**
  String get refusalNoCamera;

  /// Refusal (camera-busy): another exposure holds the camera
  ///
  /// In en, this message translates to:
  /// **'The camera is busy with an exposure. Try again once it has read out.'**
  String get refusalCameraBusy;

  /// Refusal (gate-stuck): the camera's in-flight gate never released
  ///
  /// In en, this message translates to:
  /// **'The camera is stuck mid-capture. Restart Ara on your rig to clear it.'**
  String get refusalGateStuck;

  /// Refusal (center-in-progress): a centring job for another target is running
  ///
  /// In en, this message translates to:
  /// **'Another centering is already running. Wait for it, or cancel it, before centering on a different target.'**
  String get refusalCenterInProgress;

  /// Refusal (optics-not-set): the optics a plate solve needs; missing is focal_length, pixel_size or anything else for both
  ///
  /// In en, this message translates to:
  /// **'{missing, select, focal_length{The telescope focal length is not set. Set it in Optics.} pixel_size{The camera pixel size is not set. Set it in Optics.} other{The telescope focal length and camera pixel size are not set. Set them in Optics.}}'**
  String refusalOpticsNotSet(String missing);

  /// Refusal (solver-not-set): the plate solver is missing, wrong or too old
  ///
  /// In en, this message translates to:
  /// **'The plate solver is not set up. Check its path in Plate solving settings.'**
  String get refusalSolverNotSet;

  /// Refusal (capture-settings-unsupported): the exposure or binning is outside the camera's range
  ///
  /// In en, this message translates to:
  /// **'The camera cannot take that exposure or binning. Try a different one.'**
  String get refusalCaptureSettingsUnsupported;

  /// Refusal (storage-unavailable): the disk frames are saved to is unplugged or ejected, or none was ever chosen on the Storage page. Not every screen that shows it has an Open Storage button
  ///
  /// In en, this message translates to:
  /// **'There is no storage disk. Plug in your disk, or choose one in Storage settings, then try again.'**
  String get refusalStorageUnavailable;

  /// Refusal (storage-full): a plan or Take One was refused because the disk that frames are saved to is there, but critically full; free is the free space left, e.g. 0.4
  ///
  /// In en, this message translates to:
  /// **'The storage disk is full: {free} GB free. Free some space, or choose another disk in Storage settings, then try again.'**
  String refusalStorageFull(String free);

  /// Refusal (bahtinov-focus-active): a plan, autofocus or a second readout was started while the Bahtinov mask readout runs, so the mask is still on the telescope
  ///
  /// In en, this message translates to:
  /// **'The Bahtinov readout is running. Finish it and take the mask off, then try again.'**
  String get refusalBahtinovFocusActive;

  /// Refusal (dome-not-open): Resume of a plan that bad weather paused, while the dome does not read fully open; dome is what the rig reads, or still_unsafe while the weather is still bad
  ///
  /// In en, this message translates to:
  /// **'{dome, select, closed{The dome is closed. Open it, then press Resume.} not_seen{Ara cannot see whether the dome is open. Open it fully and connect it again, then press Resume.} still_unsafe{It is still unsafe. When it is safe again, open the dome and press Resume.} other{The dome is not fully open. Open it fully, then press Resume.}}'**
  String refusalDomeNotOpen(String dome);

  /// Settings, Unattended running: under Auto-resume when safe
  ///
  /// In en, this message translates to:
  /// **'With a dome, the plan goes on by itself only if the dome reads fully open. Ara never opens it: open it yourself, then press Resume.'**
  String get safetyAutoResumeDomeHint;

  /// Settings, Unattended running: under Put the rig to bed if nobody responds (#2409)
  ///
  /// In en, this message translates to:
  /// **'If a run pauses awaiting your attention and nobody responds within the wait window, Ara parks the mount, warms the cooler and disconnects the equipment. Any command, or simply opening the app, starts the wait again for as long as the run still waits for you. Resume or Stop ends it.'**
  String get safetyUnattendedShutdownHint;

  /// Refusal (no-target-in-hand): Skip this target was pressed while the plan is in its start or end steps, between two targets, or not running
  ///
  /// In en, this message translates to:
  /// **'The plan is not on a target right now, so there is none to skip.'**
  String get refusalNoTargetInHand;

  /// Refusal (frame-catalog-unavailable): a frame was asked for while the daemon runs without the catalog that lists its frames
  ///
  /// In en, this message translates to:
  /// **'Ara on your rig cannot add frames to its library right now. Restart Ara on your rig, then try again.'**
  String get refusalFrameCatalogUnavailable;

  /// Refusal (offset-calibration-active): autofocus, guide-camera focus, the Bahtinov readout or a second calibration was started while the filters' focus offsets are being calibrated
  ///
  /// In en, this message translates to:
  /// **'A focus offset calibration is running. Stop it, or let it finish, then try again.'**
  String get refusalOffsetCalibrationActive;

  /// Refusal (another-routine-running): the focus offset calibration or the Bahtinov readout was started while a plan or another routine holds a camera or the focuser, or guiding was started while the Guiding step runs; routine is the rig's name for it
  ///
  /// In en, this message translates to:
  /// **'{routine, select, plan{A plan is running.} polar_align{Polar alignment is running.} center{Centering is running.} end_night{End Night is running.} guiding_step{The Guiding step is running.} guiding{Guiding is running.} position_check{The check of the mount\'s position is running.} offset_calibration{A focus offset calibration is running.} autofocus{Autofocus is running.} bahtinov{The Bahtinov readout is running.} guide_focus{The guide camera\'s live focus is running.} guide_darks{The guide dark build is running.} rotation{The Rotate camera readout is running.} live_view{Live View is running.} other{A plan or another routine is using a camera or the focuser.}} Stop it, or let it finish, then try again.'**
  String refusalAnotherRoutineRunning(String routine);

  /// Refusal (another-routine-running, routine guide_darks_put_back): a plan, guiding or another use of the guide camera was started in the seconds in which Ara puts back what an earlier guide dark build changed (the binning, the darks). No build runs, so there is nothing to stop
  ///
  /// In en, this message translates to:
  /// **'Ara is putting the guide camera\'s settings back. Try again in a moment.'**
  String get refusalGuideCameraPutBack;

  /// Refusal (no-camera or focuser-not-connected, with more than one device missing): the focus offset calibration was started without them; missing is the devices joined by _, and anything else is all three
  ///
  /// In en, this message translates to:
  /// **'{missing, select, camera_focuser{The camera and the focuser are not connected.} camera_filter_wheel{The camera and the filter wheel are not connected.} focuser_filter_wheel{The focuser and the filter wheel are not connected.} other{The camera, the focuser and the filter wheel are not connected.}} Connect them, then try again.'**
  String refusalDevicesNotConnected(String missing);

  /// Refusal (focuser-not-connected): the focus offset calibration was started, or the focuser was to move, stop, set its zero or calibrate, with no focuser connected
  ///
  /// In en, this message translates to:
  /// **'No focuser is connected. Connect it, then try again.'**
  String get refusalFocuserNotConnected;

  /// Refusal (filter-wheel-not-connected): the focus offset calibration was started, or a filter picked, with no filter wheel connected
  ///
  /// In en, this message translates to:
  /// **'No filter wheel is connected. Connect it, then try again.'**
  String get refusalFilterWheelNotConnected;

  /// Refusal (not-manual-filter-wheel): a filter swapped by hand was confirmed or cancelled, but another filter wheel, or none, is the selected one
  ///
  /// In en, this message translates to:
  /// **'The manual filter wheel is not in use, so there is no hand swap to confirm or cancel.'**
  String get refusalNotManualFilterWheel;

  /// Refusal (manual-wheel-no-filters): a filter was picked on a filter wheel turned by hand, and no filter names are saved for it
  ///
  /// In en, this message translates to:
  /// **'The manual filter wheel has no filters yet. Name them in Filter wheel settings, then try again.'**
  String get refusalManualWheelNoFilters;

  /// Refusal (guide-camera-in-use): the camera picked as the main camera is the one the connected guider uses
  ///
  /// In en, this message translates to:
  /// **'That is the guide camera, and the guider is using it. Two programs on one camera break guiding. Pick another camera, or disconnect the guider first. To focus the guide camera, use its live focus instead.'**
  String get refusalGuideCameraInUse;

  /// Refusal (guide-binning-unknown, #2321): a guide dark build while the guider gives no answer about the guide camera's binning, or its camera is not connected
  ///
  /// In en, this message translates to:
  /// **'The guider does not say which binning the guide camera uses, so Ara builds no darks. Check that the guide camera is connected, then try again.'**
  String get refusalGuideBinningUnknown;

  /// Refusal (offset-calibration-not-running): a cancel of the focus offset calibration while none runs
  ///
  /// In en, this message translates to:
  /// **'No focus offset calibration is running, so there is nothing to stop.'**
  String get refusalOffsetCalibrationNotRunning;

  /// Refusal (offset-calibration-no-results): a save or discard of the focus offset calibration's results while none has finished, or they were saved or discarded already
  ///
  /// In en, this message translates to:
  /// **'There are no newly measured focus offsets to save or discard.'**
  String get refusalOffsetCalibrationNoResults;

  /// Refusal (autofocus-not-running): a cancel of autofocus while none runs
  ///
  /// In en, this message translates to:
  /// **'No autofocus is running, so there is nothing to cancel.'**
  String get refusalAutofocusNotRunning;

  /// Title of the dialog when Run is refused because the storage disk is missing or full; the text under it says which
  ///
  /// In en, this message translates to:
  /// **'Can\'t save frames'**
  String get runNowhereToSaveTitle;

  /// Command palette (⌘K): what failed, lower case, inside "Couldn't {action}"
  ///
  /// In en, this message translates to:
  /// **'start tracking'**
  String get paletteActionStartTracking;

  /// Command palette (⌘K): what failed, lower case, inside "Couldn't {action}"
  ///
  /// In en, this message translates to:
  /// **'switch the cooler off'**
  String get paletteActionCoolerOff;

  /// Command palette (⌘K): why, after "Couldn't park the mount — ", when the command was not sent
  ///
  /// In en, this message translates to:
  /// **'the device is not connected, or busy with another command.'**
  String get paletteDeviceNotReady;

  /// Refusal (below-horizon-limit): a GoTo to a target under the profile's horizon; altitude and limit are degrees with one decimal
  ///
  /// In en, this message translates to:
  /// **'That target is at {altitude}°, below your {limit}° horizon limit. Pick a higher target, or lower the horizon limit.'**
  String refusalBelowHorizonLimit(String altitude, String limit);

  /// Refusal (counterweight-limit): a GoTo to a target below the pole that would turn the counterweight past the limit; hourAngle is hours with one decimal, angle and limit are whole degrees
  ///
  /// In en, this message translates to:
  /// **'That target is below the pole, at hour angle {hourAngle} h: the counterweight would swing {angle}° up from hanging straight down, past the {limit}° limit. Pick another target, or wait until this one is higher.'**
  String refusalCounterweightLimit(
    String hourAngle,
    String angle,
    String limit,
  );

  /// Refusal (above-clearance-limit, #1589): a GoTo to a target at or above the profile's clearance limit; altitude and limit are degrees with one decimal
  ///
  /// In en, this message translates to:
  /// **'That target is at {altitude}°, at or above your {limit}° clearance limit, where the camera can reach the mount. Pick a lower target, or try again when it is lower.'**
  String refusalAboveClearanceLimit(String altitude, String limit);

  /// Refusal (end-night-in-progress): End Night was started while it is already running
  ///
  /// In en, this message translates to:
  /// **'End Night is already running. Wait for it to finish, or cancel it, before starting it again.'**
  String get refusalEndNightInProgress;

  /// Refusal (another-plan-running, #1185): a plan was started while another one runs, is paused or waits for the person; which is named, or other when the rig could not say the plan's name
  ///
  /// In en, this message translates to:
  /// **'{which, select, named{Not started: the plan \"{name}\" is not over yet. Stop it first.} other{Not started: another plan is not over yet. Stop it first.}}'**
  String refusalAnotherPlanRunning(String which, String name);

  /// Refusal (another-plan-running, #1185): a plan was started while another one was stopped but its last step has not ended; which is named, or other when the rig could not say the plan's name
  ///
  /// In en, this message translates to:
  /// **'{which, select, named{Not started: the plan \"{name}\" is still stopping. Try again in a moment.} other{Not started: another plan is still stopping. Try again in a moment.}}'**
  String refusalAnotherPlanStopping(String which, String name);

  /// Refusal (mount-position-unverified): GoTo, Park and Polar Align are blocked (and Home on a mount that cannot find Home) because the mount's reported position is not trusted after a power loss
  ///
  /// In en, this message translates to:
  /// **'The mount\'s position is unverified: it may have lost power, and it reports Home wherever it points. Press Home (stop a running or paused plan first), then, after Home, confirm by eye that the mount is really at Home: its own position may be wrong, so a Home alone does not trust it. If the mount has no Home in Ara, run its zero search from its hand controller or app, then confirm Home.'**
  String get refusalMountPositionUnverified;

  /// Refusal (mount-position-unverified, not yet read): a move right after the mount connected, before its first position read, or while one reading waits for the next to agree (#2173)
  ///
  /// In en, this message translates to:
  /// **'The mount\'s position is not confirmed yet: it was just connected, or a reading is being checked against the next one. Try again in a few seconds.'**
  String get refusalMountPositionNotReadYet;

  /// Refusal (mount-position-unverified, home_is_sensor_search true, #2173): GoTo, Park and Polar Align are blocked after a power loss or a jump, on a mount whose driver says its Find Home is a real home-sensor search, so a completed Home clears it by itself with no eye check
  ///
  /// In en, this message translates to:
  /// **'The mount\'s position is unverified: it may have lost power, or its position jumped. Press Home (stop a running or paused plan first): this mount searches for its home sensor, so the position is trusted again once the mount is seen to move and then reports Home.'**
  String get refusalMountPositionSensorSearch;

  /// Refusal (mount-position-unverified, reason stop_unconfirmed, #2066): GoTo, Park and Polar Align are blocked (and Home on a mount that cannot find Home) because a polar alignment's stop of the mount was not confirmed, or the mount reconnected during it
  ///
  /// In en, this message translates to:
  /// **'The mount\'s position is unverified: Ara could not confirm that the mount stopped after polar alignment moved it, or the mount reconnected while polar alignment ran. Press Home (stop a running or paused plan first): the position is trusted again once the mount is seen to move and then reports Home. If the mount has no Home in Ara, run its zero search from its hand controller or app, then confirm Home.'**
  String get refusalMountPositionStopUnconfirmed;

  /// Mount window: heading of the warning shown when the rig does not trust the mount's reported position (it may have lost power)
  ///
  /// In en, this message translates to:
  /// **'Mount position unverified'**
  String get mountPositionUnverifiedTitle;

  /// Mount window: what the unverified-position warning means and what still works
  ///
  /// In en, this message translates to:
  /// **'The mount may have lost power: it reports Home wherever it points. GoTo, Park and Polar Align are blocked. Home, Stop, the direction pad and tracking still work.'**
  String get mountPositionUnverifiedBody;

  /// Mount window: the unverified-position fix on a mount that cannot find Home (CanFindHome false) while it does not report Home (the confirm button shows once it does)
  ///
  /// In en, this message translates to:
  /// **'This mount cannot find Home from Ara: run its zero search from its hand controller or app. When it reports Home, confirm it here.'**
  String get mountPositionUnverifiedRunZeroSearch;

  /// Mount window: the unverified-position fix on a mount that can find Home, while it does not report Home, after a power loss or a position jump (#2173): Home is allowed, then the user confirms Home by eye
  ///
  /// In en, this message translates to:
  /// **'Press Home (stop a running or paused plan first). After Home, confirm by eye that the mount is really at Home: its own position may be wrong, so a Home alone does not trust it.'**
  String get mountPositionUnverifiedPressHome;

  /// Mount window: the unverified-position fix on a mount that can find Home, while it does not report Home, after polar alignment's stop was not confirmed (reason stop_unconfirmed, #2173): a completed Home trusts the position by itself
  ///
  /// In en, this message translates to:
  /// **'Press Home (stop a running or paused plan first): the position is trusted again once the mount is seen to move and then reports Home.'**
  String get mountPositionStopUnconfirmedPressHome;

  /// Mount window: the unverified-position fix on a mount that can find Home and whose driver says its Find Home is a real home-sensor search (#2173), while it does not report Home: a completed Home trusts the position by itself, for any reason
  ///
  /// In en, this message translates to:
  /// **'Press Home (stop a running or paused plan first): this mount searches for its home sensor, so the position is trusted again once the mount is seen to move and then reports Home.'**
  String get mountPositionSensorSearchPressHome;

  /// Mount window: what the unverified-position warning means when polar alignment's stop was not confirmed (reason stop_unconfirmed, #2066), and what still works
  ///
  /// In en, this message translates to:
  /// **'Ara could not confirm that the mount stopped after polar alignment moved it, or the mount reconnected while polar alignment ran, so it may have moved on. GoTo, Park and Polar Align are blocked. Home, Stop, the direction pad and tracking still work.'**
  String get mountPositionStopUnconfirmedBody;

  /// Mount window: button that confirms the mount is physically at Home, so its position is trusted again
  ///
  /// In en, this message translates to:
  /// **'The mount IS at Home'**
  String get mountConfirmAtHome;

  /// Mount window: the question asked before confirming Home
  ///
  /// In en, this message translates to:
  /// **'Is the mount physically at Home, counterweights down and the tube along the polar axis? Confirm only if you checked it by eye.'**
  String get mountConfirmAtHomeQuestion;

  /// Mount window: the confirm button of the Home question
  ///
  /// In en, this message translates to:
  /// **'Yes, it is at Home'**
  String get mountConfirmAtHomeYes;

  /// Mount window: notice when the rig refused the Home confirmation
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t confirm Home'**
  String get mountCouldntConfirmHome;

  /// Refusal (polar-align-mount-parked): polar alignment was started on a parked mount; it never unparks the mount itself
  ///
  /// In en, this message translates to:
  /// **'The mount is parked. Unpark it and send it Home first.'**
  String get refusalPolarAlignMountParked;

  /// Refusal (polar-align-not-home): polar alignment was started on a mount that can find Home by itself and does not report being at Home; every run starts from Home
  ///
  /// In en, this message translates to:
  /// **'The mount is not at Home. Send it Home first, then start polar alignment.'**
  String get refusalPolarAlignNotHome;

  /// Refusal (polar-align-moving-mount, #2066): a GoTo, Center, Home or Park was refused because polar alignment holds the mount for its whole run (its turns, solves and adjust loop); a direction-pad move only while it turns the RA motor; Stop Mount ends polar alignment too
  ///
  /// In en, this message translates to:
  /// **'Polar alignment is using the mount. Stop polar alignment first. While the mount moves, you can also tap Stop Mount.'**
  String get refusalPolarAlignMovingMount;

  /// Polar Align card (both modes): why the run ended when a stop it did not send ended it (polar_align.error slew_aborted_externally, #2066, #2107); {by} is the stop's stopped_by token
  ///
  /// In en, this message translates to:
  /// **'{by, select, user_request{The mount was stopped from outside polar alignment (Stop Mount). Polar alignment ended. Start again when ready.} emergency_stop{Emergency Stop stopped the mount. Polar alignment ended. Start again when ready.} watchdog{The meridian-flip watchdog stopped the mount. Polar alignment ended. Check the mount, then start again.} park{The mount was parked from outside polar alignment. Polar alignment ended. Unpark it and start again when ready.} findhome{The mount was sent Home from outside polar alignment. Polar alignment ended. Start again when ready.} pad_stop{The mount was stopped from the direction pad. Polar alignment ended. Start again when ready.} fault_reaction{The equipment-fault reaction stopped the mount (its park was refused because the mount\'s position is unverified). Polar alignment ended. Check the rig before you start again.} pose_unverified{The safety reaction stopped the mount (conditions turned unsafe, and the park was refused because the mount\'s position is unverified). Polar alignment ended. Check the rig before you start again.} other{The mount was stopped from outside polar alignment. Polar alignment ended. Start again when ready.}}'**
  String polarAlignStoppedFromOutside(String by);

  /// Polar Align card (both modes): added after the polarAlignStoppedFromOutside sentence when the run could not confirm its own stop afterwards (polar_align.error stop_unconfirmed, #2066); the mount may still be moving
  ///
  /// In en, this message translates to:
  /// **'Ara could not confirm that the mount stopped. Cut the mount\'s power now, and check the mount before you start again.'**
  String get polarAlignStopNotConfirmed;

  /// Polar Align card (both modes): why the run ended, polar_align.error tracking_off: the mount was not tracking and refused to start before a turn (#2067)
  ///
  /// In en, this message translates to:
  /// **'The mount is not tracking and did not start tracking when Ara asked. Turn tracking on from the mount controls, then start again.'**
  String get polarAlignErrorTrackingOff;

  /// Polar Align card (both modes): why the run ended, polar_align.error slew_failed with cause kept_turning: the mount still turned after three stops at the end of a turn; the end of the run then stopped it (#2067)
  ///
  /// In en, this message translates to:
  /// **'The mount kept turning after Ara told it to stop. Check the mount, send it Home, then start again.'**
  String get polarAlignErrorKeptTurning;

  /// Polar Align card (both modes): why the run ended, polar_align.error slew_failed with cause not_seen_still: no reading showed within 25 s that the mount had stopped after a turn (#2067)
  ///
  /// In en, this message translates to:
  /// **'Ara could not see the mount stand still after a turn. Check the mount and its connection, send it Home, then start again.'**
  String get polarAlignErrorNotSeenStill;

  /// Polar Align card (both modes): why the run ended, polar_align.error slew_failed with cause connection_lost: the link to the mount dropped as a turn ended (#2067)
  ///
  /// In en, this message translates to:
  /// **'The connection to the mount was lost while it turned, so it may have turned too far. Check the mount and its connection, send it Home, then start again.'**
  String get polarAlignErrorConnectionLost;

  /// Polar Align card (both modes): why the run ended, polar_align.error slew_failed with cause motor_no_answer: a motor start or its renewal got no answer within 10 s (#2067)
  ///
  /// In en, this message translates to:
  /// **'The mount did not answer when Ara started its motor, so Ara sent it a stop. Check the mount and its connection, send it Home, then start again.'**
  String get polarAlignErrorMotorNoAnswer;

  /// Polar Align card (both modes): why the run ended, polar_align.error slew_failed with cause mount_not_answering: an earlier command is still unanswered when the next turn or Find Home is due (#2067)
  ///
  /// In en, this message translates to:
  /// **'The mount did not answer an earlier command, so Ara did not move it. Check the mount and its connection, then start again.'**
  String get polarAlignErrorMountNotAnswering;

  /// Polar Align card (both modes): why the run ended, polar_align.error slew_failed with cause mount_reconnecting: for 2 minutes the mount connected anew before the next turn or Find Home could start (#2067)
  ///
  /// In en, this message translates to:
  /// **'The connection to the mount dropped again and again, so Ara did not move it. Check the mount and its connection, then start again.'**
  String get polarAlignErrorMountReconnecting;

  /// Refusal (polar-align-mount-busy, #2066): polar alignment was started while something else moves the mount (a GoTo, Park or Home in progress), or while the guider guides or calibrates; it would turn the mount beside another motion
  ///
  /// In en, this message translates to:
  /// **'The mount is moving or the guider is guiding. Let the slew finish or stop guiding, then start polar alignment again.'**
  String get refusalPolarAlignMountBusy;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'confirm the meridian flip'**
  String get actionConfirmFlip;

  /// Settings → Unattended running → When to stop, first-flip row (#1589): the user confirmed a completed flip
  ///
  /// In en, this message translates to:
  /// **'Meridian flip confirmed: later flips run without the alert. Re-arm after re-balancing or a rig change.'**
  String get safetyFirstFlipConfirmedStatus;

  /// Settings > Unattended running > When to stop: the switch of the profile's clearance limit (#1589)
  ///
  /// In en, this message translates to:
  /// **'Clearance limit'**
  String get safetyClearanceLimitLabel;

  /// Settings: the hint under the clearance limit switch (#1589)
  ///
  /// In en, this message translates to:
  /// **'Stops the mount before the camera or rotator can reach the pier or tripod. While on, Ara refuses a GoTo or a flip to a target at or above the highest safe altitude, and stops tracking and guiding and pauses the run when the mount tracks up to it. It never moves the mount.'**
  String get safetyClearanceLimitHint;

  /// Settings: the clearance limit's altitude in degrees, above 0 and under 90 (#1589)
  ///
  /// In en, this message translates to:
  /// **'Highest safe altitude (°)'**
  String get safetyClearanceMaxAltitudeLabel;

  /// Settings, under a row or a choice that cannot be changed because the rig only stores it (#2466). {instead} is one of the settingInstead sentences
  ///
  /// In en, this message translates to:
  /// **'Ara does not act on this yet. {instead}'**
  String settingNotActedOn(String instead);

  /// Settings > Unattended running > When to stop, Skip target if recovery fails: after settingNotActedOn. The quoted names are English on the page
  ///
  /// In en, this message translates to:
  /// **'To skip a target when the guider is lost, choose \"Skip target\" under \"On guider lost\".'**
  String get settingInsteadSkipTarget;

  /// Settings > Your night > Notifications, Sequence complete, Autofocus failed and Plate solve failed: after settingNotActedOn
  ///
  /// In en, this message translates to:
  /// **'This switch sends no message.'**
  String get settingInsteadNoMessage;

  /// Settings > Imaging > Autofocus, Method: after settingNotActedOn
  ///
  /// In en, this message translates to:
  /// **'Ara picks the curve itself.'**
  String get settingInsteadFocusMethod;

  /// Settings > Imaging > Autofocus, Triggers, After filter change: after settingNotActedOn. The three triggers are temperature, HFR drift and hours
  ///
  /// In en, this message translates to:
  /// **'In a plan, the three triggers below refocus.'**
  String get settingInsteadFilterChange;

  /// Settings > Imaging > Autofocus, Abort sequence if AF fails: after settingNotActedOn
  ///
  /// In en, this message translates to:
  /// **'When autofocus fails again and again, Ara pauses the plan and waits for you.'**
  String get settingInsteadFocusFailure;

  /// Settings > Your night > Files & headers, Date separator: after settingNotActedOn
  ///
  /// In en, this message translates to:
  /// **'The file name template decides where the date goes.'**
  String get settingInsteadDateSeparator;

  /// Settings > Unattended running > When something breaks, criticalPause and criticalAbort: after settingNotActedOn. When to stop is English in the list of pages
  ///
  /// In en, this message translates to:
  /// **'What Ara does when the guider is lost or the drive is nearly full is set in \"When to stop\".'**
  String get settingInsteadCritical;

  /// Settings > Unattended running: the page with the choice of what Ara does on a critical fault
  ///
  /// In en, this message translates to:
  /// **'When something breaks'**
  String get settingsWhenSomethingBreaks;

  /// Settings > Unattended running > When something breaks: first choice
  ///
  /// In en, this message translates to:
  /// **'Notify only (default)'**
  String get criticalNotifyOnly;

  /// Under criticalNotifyOnly
  ///
  /// In en, this message translates to:
  /// **'Ara tells you what went wrong. It does not pause or stop a plan because of this choice.'**
  String get criticalNotifyOnlyHint;

  /// Settings > Unattended running > When something breaks: second choice
  ///
  /// In en, this message translates to:
  /// **'Pause on critical'**
  String get criticalPause;

  /// Settings > Unattended running > When something breaks: third choice
  ///
  /// In en, this message translates to:
  /// **'Abort on critical'**
  String get criticalAbort;

  /// Settings > Unattended running > When to stop: the heading over the switch Park the mount at the end (runStartPark), #2456
  ///
  /// In en, this message translates to:
  /// **'At the end of a plan'**
  String get safetyPlanEndHeader;

  /// Settings > Unattended running > When to stop, On meridian flip: the switch that makes Ara trust the pier side the mount reports (NINA's Use Telescope Side Of Pier, #1589)
  ///
  /// In en, this message translates to:
  /// **'Use telescope side of pier'**
  String get safetyUseSideOfPierLabel;

  /// Settings: the hint under the Use telescope side of pier switch (#1589)
  ///
  /// In en, this message translates to:
  /// **'Ara trusts the pier side the mount reports. Turn off if the mount reports the wrong side or the flip never starts: Ara then flips by time alone.'**
  String get safetyUseSideOfPierHint;

  /// Settings → Unattended running → When to stop, first-flip row (#1589): no flip confirmed and none completed since the last re-arm
  ///
  /// In en, this message translates to:
  /// **'Meridian flip not confirmed yet: every flip alerts you at least 60 s before the mount moves. Watch one flip from start to end, then confirm it here.'**
  String get safetyFirstFlipUnconfirmedStatus;

  /// Settings → Unattended running → When to stop, first-flip row (#1589): a flip ran to the end and waits for the user's confirm; the mount reported a new pier side. {when} is a local date and time like 2026-11-20 23:15
  ///
  /// In en, this message translates to:
  /// **'A flip completed at {when}: the mount reported its pier side changed. Confirm if the scope cleared the mount and the tripod, and frames and guiding came back.'**
  String safetyFirstFlipCompletedPierChanged(String when);

  /// Settings → Unattended running → When to stop, first-flip row (#1589): a flip ran to the end and waits for the user's confirm; the mount reported no pier side or the same one, or Use telescope side of pier is off so Ara did not look. {when} is a local date and time like 2026-11-20 23:15
  ///
  /// In en, this message translates to:
  /// **'A flip completed at {when}: Ara saw no pier side change, so check by eye. Confirm if the scope cleared the mount and the tripod, and frames and guiding came back.'**
  String safetyFirstFlipCompletedCheckByEye(String when);

  /// Settings → Unattended running → When to stop, first-flip row (#1589): button that confirms the completed flip
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get safetyFirstFlipConfirmButton;

  /// Settings → Unattended running → When to stop, first-flip row (#1589): snackbar after Confirm succeeds
  ///
  /// In en, this message translates to:
  /// **'Meridian flip confirmed. Later flips run without the alert.'**
  String get safetyFirstFlipConfirmedSnack;

  /// Settings → Unattended running → When to stop, first-flip row (#1589): snackbar after Re-arm succeeds; the confirmation and any completed-flip record are cleared
  ///
  /// In en, this message translates to:
  /// **'Re-armed. Until you confirm a flip, each one alerts you at least 60 s before the mount moves.'**
  String get safetyFirstFlipRearmedSnack;

  /// Refusal (first-flip-not-completed, #1589): the user pressed Confirm for the profile's meridian flip, but no flip has run to the end since the last re-arm or optics change
  ///
  /// In en, this message translates to:
  /// **'No meridian flip has completed on this profile yet. Watch one flip from start to end, then confirm it.'**
  String get refusalFirstFlipNotCompleted;

  /// Refusal (mount-frame-unknown, #2367): a GoTo, or a Sync that names its epoch, while the mount's coordinate system cannot be read
  ///
  /// In en, this message translates to:
  /// **'The mount has not said which coordinates it uses (J2000 or JNow), so nothing was sent to it. Check the mount\'s connection and try again.'**
  String get refusalMountFrameUnknown;

  /// Refusal (mount-clock-not-verified): a GoTo, Sync, Center or polar alignment before the mount's clock was set from the synced rig clock and checked
  ///
  /// In en, this message translates to:
  /// **'The mount\'s clock is not verified yet. Ara sets it from the synced rig clock: wait a moment and try again, or sync the time in Settings.'**
  String get refusalMountClockNotVerified;

  /// Polar align readout (#2083): the azimuth error's convention, an arc on the sky (NINA shows the unscaled angle, larger by 1/cos(latitude))
  ///
  /// In en, this message translates to:
  /// **'true arc (cos alt)'**
  String get polarAzimuthArc;

  /// Polar align readout (#2083): the same azimuth error as NINA would show it; value is a signed arcminute figure like +1.5′
  ///
  /// In en, this message translates to:
  /// **'NINA {value}'**
  String polarAzimuthNina(String value);

  /// Polar align readout (#2083): NINA's large-error warning, the stage started more than 2° from the pole
  ///
  /// In en, this message translates to:
  /// **'The error at the start was over 2°: get closer, then run again. The readout is less reliable this far out.'**
  String get polarInitialErrorLarge;

  /// Polar align readout (#2083): NINA's huge-error warning, the stage started more than 10° from the pole
  ///
  /// In en, this message translates to:
  /// **'The error at the start was over 10°: check the site location, and that the mount turned only in RA.'**
  String get polarInitialErrorHuge;

  /// Add your devices: heading above the detected devices
  ///
  /// In en, this message translates to:
  /// **'Found on this rig'**
  String get bridgeSetupFoundTitle;

  /// Add your devices: button that adds every ticked device; count is how many are ticked
  ///
  /// In en, this message translates to:
  /// **'Add selected ({count})'**
  String bridgeSetupAddSelected(int count);

  /// Add your devices: status of the row being added, and the label of the Add selected button while it runs
  ///
  /// In en, this message translates to:
  /// **'Adding…'**
  String get bridgeSetupAdding;

  /// Add your devices: status of a ticked row not yet reached
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get bridgeSetupWaiting;

  /// Add your devices: status of a row the bridge registered
  ///
  /// In en, this message translates to:
  /// **'Added'**
  String get bridgeSetupAdded;

  /// Add your devices: status of a row the bridge refused or did not confirm
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get bridgeSetupFailed;

  /// Add your devices: button that sends a failed row again
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get bridgeSetupRetry;

  /// Add your devices: button that opens a row's details
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get bridgeSetupEdit;

  /// Add your devices: status of a row that needs a value before it can be added
  ///
  /// In en, this message translates to:
  /// **'Needs details'**
  String get bridgeSetupNeedsDetails;

  /// Add your devices: note on a row whose add got no answer
  ///
  /// In en, this message translates to:
  /// **'No answer from the bridge: it may already exist. Retry checks first.'**
  String get bridgeSetupMayExist;

  /// Add your devices: shown while the bridge is read
  ///
  /// In en, this message translates to:
  /// **'Looking for devices'**
  String get bridgeSetupLooking;

  /// Add your devices: button that saves a row's details and goes on
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get bridgeSetupContinue;

  /// Add your devices: button that leaves a form with nothing sent
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get bridgeSetupBack;

  /// Add your devices: button that adds a device chosen by hand
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get bridgeSetupAdd;

  /// Add your devices: button that opens the list of device types
  ///
  /// In en, this message translates to:
  /// **'Add a device by hand'**
  String get bridgeSetupByHand;

  /// Add your devices: heading above the attached cameras of a vendor
  ///
  /// In en, this message translates to:
  /// **'Which camera?'**
  String get bridgeSetupWhichCamera;

  /// Add your devices: nothing detected
  ///
  /// In en, this message translates to:
  /// **'No devices found on this rig. Plug in your gear and retry, or add one by hand.'**
  String get bridgeSetupNothingFound;

  /// Add your devices: a form field that must have a value
  ///
  /// In en, this message translates to:
  /// **'Required'**
  String get bridgeSetupRequired;

  /// Add your devices: a number outside the range the bridge accepts
  ///
  /// In en, this message translates to:
  /// **'Out of range'**
  String get bridgeSetupOutOfRange;

  /// Add your devices: a value not in the list the bridge accepts
  ///
  /// In en, this message translates to:
  /// **'Not an allowed value'**
  String get bridgeSetupNotAllowed;

  /// Add your devices: button that adds a row to a list field
  ///
  /// In en, this message translates to:
  /// **'Add a row'**
  String get bridgeSetupAddRow;

  /// Add your devices: button that removes a row from a list field
  ///
  /// In en, this message translates to:
  /// **'Remove this row'**
  String get bridgeSetupRemoveRow;

  /// Add your devices: an add was refused and no reason came with it
  ///
  /// In en, this message translates to:
  /// **'Ara refused this device.'**
  String get bridgeSetupRefused;

  /// Start question: the rig's clock could not be set and runs behind; {amount} is like '2 min'
  ///
  /// In en, this message translates to:
  /// **'The rig\'s clock is {amount} slow, so times and targets will be off. Start anyway?'**
  String clockWrongSlow(String amount);

  /// Start question: the rig's clock could not be set and runs ahead; {amount} is like '2 min'
  ///
  /// In en, this message translates to:
  /// **'The rig\'s clock is {amount} fast, so times and targets will be off. Start anyway?'**
  String clockWrongFast(String amount);

  /// Notice on connect: the rig's clock could not be set and runs behind; {amount} is like '2 min'
  ///
  /// In en, this message translates to:
  /// **'The rig\'s clock is {amount} slow and could not be set. Times and targets will be off.'**
  String clockNoticeSlow(String amount);

  /// Notice on connect: the rig's clock could not be set and runs ahead; {amount} is like '2 min'
  ///
  /// In en, this message translates to:
  /// **'The rig\'s clock is {amount} fast and could not be set. Times and targets will be off.'**
  String clockNoticeFast(String amount);

  /// Advanced Mode Run dialog title when the rig's clock could not be set
  ///
  /// In en, this message translates to:
  /// **'The rig\'s clock is wrong'**
  String get clockWrongTitle;

  /// Button: start the run although the rig's clock is wrong
  ///
  /// In en, this message translates to:
  /// **'Start anyway'**
  String get clockWrongStartAnyway;

  /// Run panel: the row whose On / Off stacks the session's lights into one growing picture
  ///
  /// In en, this message translates to:
  /// **'Live Stack'**
  String get simpleLiveStackTitle;

  /// Run panel, Live Stack: empties the stack; the next light starts it again
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get simpleLiveStackReset;

  /// Run panel, Live Stack: show the stacked picture on the screen
  ///
  /// In en, this message translates to:
  /// **'Live Stack'**
  String get simpleLiveStackViewStack;

  /// Run panel, Live Stack: show the last single light on the screen
  ///
  /// In en, this message translates to:
  /// **'Last light'**
  String get simpleLiveStackViewLastLight;

  /// Readout on the stacked picture: how many lights are stacked
  ///
  /// In en, this message translates to:
  /// **'Live Stack · {count, plural, =1{1 light} other{{count} lights}}'**
  String simpleLiveStackLights(int count);

  /// Readout, appended after a ' · ': lights the stack could not add (not aligned, or the stacker was busy)
  ///
  /// In en, this message translates to:
  /// **'{count} left out'**
  String simpleLiveStackLeftOut(int count);

  /// Run panel, Live Stack row: why it is unavailable with a mono camera, or with a binned one
  ///
  /// In en, this message translates to:
  /// **'Needs a color camera'**
  String get simpleLiveStackNotColour;

  /// Run panel, Live Stack row: why it is unavailable when the sensor frame is above the stack's size limit
  ///
  /// In en, this message translates to:
  /// **'Frame too large to stack'**
  String get simpleLiveStackTooLarge;

  /// Error pill title when the rig refuses or fails to turn Live Stack on
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start Live Stack'**
  String get simpleLiveStackCouldntStart;

  /// Error pill title when the rig refuses or fails to turn Live Stack off
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t stop Live Stack'**
  String get simpleLiveStackCouldntStop;

  /// Error pill title when the rig refuses or fails to empty the Live Stack
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reset Live Stack'**
  String get simpleLiveStackCouldntReset;

  /// Simple Mode Mount window: the heading of the Limits group under the Meridian flip switch
  ///
  /// In en, this message translates to:
  /// **'Limits'**
  String get limitsTitle;

  /// Simple Mode Mount window, Limits: the row for the lowest altitude Ara points at (the profile's flat horizon)
  ///
  /// In en, this message translates to:
  /// **'Lowest altitude'**
  String get limitsLowestAltitude;

  /// Screen-reader label of the + button of the Lowest altitude stepper
  ///
  /// In en, this message translates to:
  /// **'Raise lowest altitude'**
  String get limitsLowestRaise;

  /// Screen-reader label of the - button of the Lowest altitude stepper
  ///
  /// In en, this message translates to:
  /// **'Lower lowest altitude'**
  String get limitsLowestLower;

  /// Simple Mode Mount window, Limits: an altitude in whole degrees, like '20°'
  ///
  /// In en, this message translates to:
  /// **'{deg}°'**
  String limitsDegrees(int deg);

  /// Simple Mode Mount window, Limits: the read-only Lowest altitude when the profile uses a measured (custom) horizon
  ///
  /// In en, this message translates to:
  /// **'Your measured horizon'**
  String get limitsMeasuredHorizon;

  /// Caption under 'Your measured horizon': where the measured horizon is edited
  ///
  /// In en, this message translates to:
  /// **'Change it in All settings › Where you observe.'**
  String get limitsMeasuredHorizonCaption;

  /// Simple Mode Mount window, Limits (flip Auto): the row for how long after the meridian the flip runs; Stop before meridian is the row above it
  ///
  /// In en, this message translates to:
  /// **'At the meridian'**
  String get limitsAtMeridian;

  /// Screen-reader label of the + button of the At the meridian stepper (moves the flip later)
  ///
  /// In en, this message translates to:
  /// **'Later at the meridian'**
  String get limitsAtMeridianLater;

  /// Screen-reader label of the - button of the At the meridian stepper (moves the flip earlier)
  ///
  /// In en, this message translates to:
  /// **'Earlier at the meridian'**
  String get limitsAtMeridianEarlier;

  /// At the meridian value: flip as the target crosses the meridian
  ///
  /// In en, this message translates to:
  /// **'On it'**
  String get limitsOnMeridian;

  /// At the meridian value: flip n minutes after the meridian
  ///
  /// In en, this message translates to:
  /// **'{n} min after'**
  String limitsMinAfter(int n);

  /// Caption under At the meridian when it is on the meridian
  ///
  /// In en, this message translates to:
  /// **'Flips as soon as the target crosses the meridian.'**
  String get limitsCaptionOn;

  /// Caption under At the meridian: the mount stands still from Stop before meridian until then
  ///
  /// In en, this message translates to:
  /// **'The mount waits until {n} min after the meridian, then flips.'**
  String limitsCaptionAfter(int n);

  /// Simple Mode Mount window, Limits (flip Off): minutes before the meridian at which Ara stops tracking and pauses the plan
  ///
  /// In en, this message translates to:
  /// **'Stop before meridian'**
  String get limitsStopBefore;

  /// Screen-reader label of the + button of the Stop before meridian stepper
  ///
  /// In en, this message translates to:
  /// **'Raise stop before meridian'**
  String get limitsStopBeforeRaise;

  /// Screen-reader label of the - button of the Stop before meridian stepper
  ///
  /// In en, this message translates to:
  /// **'Lower stop before meridian'**
  String get limitsStopBeforeLower;

  /// Stop before meridian value: a number of minutes
  ///
  /// In en, this message translates to:
  /// **'{n} min'**
  String limitsMinutes(int n);

  /// Caption under Stop before meridian when it is set
  ///
  /// In en, this message translates to:
  /// **'Stops tracking and pauses the plan {n} min before the meridian.'**
  String limitsStopCaption(int n);

  /// Caption under Stop before meridian when it is Off
  ///
  /// In en, this message translates to:
  /// **'The mount tracks through the meridian. Only the clearance limit, when it is on, or its own firmware limit stops it.'**
  String get limitsStopCaptionOff;

  /// Pill after the Lowest altitude was saved
  ///
  /// In en, this message translates to:
  /// **'Lowest altitude {deg}°'**
  String limitsPillLowest(int deg);

  /// Pill after Stop before meridian was saved with the flip Auto
  ///
  /// In en, this message translates to:
  /// **'Stops tracking {n} min before the meridian, flips after it'**
  String limitsPillBefore(int n);

  /// Pill after At the meridian was saved
  ///
  /// In en, this message translates to:
  /// **'Flips {n} min after the meridian'**
  String limitsPillAfter(int n);

  /// Pill after Stop before meridian was saved
  ///
  /// In en, this message translates to:
  /// **'Stop before meridian {n} min'**
  String limitsPillStop(int n);

  /// Pill after Stop before meridian was turned off
  ///
  /// In en, this message translates to:
  /// **'Stop before meridian off'**
  String get limitsPillStopOff;

  /// Error pill when a Limits row could not be saved; the old value is back
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the limit'**
  String get limitsCouldntSave;

  /// Screen-reader label of the Limits sky arc
  ///
  /// In en, this message translates to:
  /// **'Allowed sky from {deg}° to the zenith'**
  String limitsArcLabel(int deg);

  /// Screen-reader label of the Limits sky arc while the clearance limit is on; {high} is that limit
  ///
  /// In en, this message translates to:
  /// **'Allowed sky from {deg}° to {high}°'**
  String limitsArcLabelTo(int deg, int high);

  /// Sky arc label: the band under the lowest altitude
  ///
  /// In en, this message translates to:
  /// **'too low'**
  String get limitsArcTooLow;

  /// Sky arc label: the band where the mount may point
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get limitsArcOk;

  /// Sky arc label: the horizon line
  ///
  /// In en, this message translates to:
  /// **'horizon'**
  String get limitsArcHorizon;

  /// Error pill: the rig stopped tracking n minutes before the meridian (meridian flip off, Stop before meridian set)
  ///
  /// In en, this message translates to:
  /// **'Tracking stopped {n} min before the meridian.'**
  String limitStoppedMeridian(int n);

  /// Error pill: the rig asked the mount to stop tracking before the meridian and the mount did not
  ///
  /// In en, this message translates to:
  /// **'The mount didn\'t stop tracking {n} min before the meridian. Stop it by hand.'**
  String limitNotStoppedMeridian(int n);

  /// Error pill and notification (#2406): the meridian flip is on, the plan waits for the person, and the rig stopped tracking before the meridian. Resume is the button
  ///
  /// In en, this message translates to:
  /// **'Tracking stopped before the meridian. The plan still waits for you. Press Resume to go on: Ara turns tracking on again, and a meridian flip that is due comes before the next frame.'**
  String get limitStoppedPlanWaits;

  /// Error pill and notification (#2355): Ara did not see how the mount got past the meridian, so it stopped the tracking and asks the person. Resume is the button
  ///
  /// In en, this message translates to:
  /// **'The target is past the meridian, and Ara can\'t tell if the mount made its flip. The plan is paused and tracking is stopped. Check that the mount can move freely, then press Resume: Ara turns tracking on again and flips the mount before the next frame.'**
  String get limitStoppedSideUnknown;

  /// As limitStoppedSideUnknown, when the mount did not take the stop
  ///
  /// In en, this message translates to:
  /// **'The target is past the meridian, and Ara can\'t tell if the mount made its flip. The plan is paused, but the mount didn\'t stop tracking. Stop it by hand.'**
  String get limitNotStoppedSideUnknown;

  /// As limitStoppedPlanWaits, when the mount did not take the stop
  ///
  /// In en, this message translates to:
  /// **'The mount didn\'t stop tracking before the meridian while the plan waits for you. Stop it by hand.'**
  String get limitNotStoppedPlanWaits;

  /// Added to the meridian stop pill when the plan was paused
  ///
  /// In en, this message translates to:
  /// **'Plan paused.'**
  String get limitPlanPaused;

  /// Ends the meridian stop pill: Ara never slews or parks for a limit
  ///
  /// In en, this message translates to:
  /// **'Ara didn\'t move the mount.'**
  String get limitDidntMove;

  /// Simple Mode search: the Limits group of the Mount window
  ///
  /// In en, this message translates to:
  /// **'Mount limits'**
  String get searchSettingMountLimits;

  /// Simple Mode search keywords for Mount limits, space-separated
  ///
  /// In en, this message translates to:
  /// **'limit horizon altitude lowest meridian stop flip'**
  String get searchWordsMountLimits;

  /// Sequencer, Import NINA: the picked file is over the 32 MiB cap
  ///
  /// In en, this message translates to:
  /// **'That sequence file is too large to import (32 MiB limit).'**
  String get sequenceImportTooLarge;

  /// Sequencer, Import NINA: the picked file could not be read (missing, no access)
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read that file — check it still exists and you have access.'**
  String get sequenceImportReadError;

  /// Sequencer, Import NINA: the file is not JSON, or is JSON that is not a NINA sequence (a schemaVersion the server does not store, no type, a root that is not a container); the sentence docs/specs/sequence-v2.md words
  ///
  /// In en, this message translates to:
  /// **'This file is not a NINA sequence.'**
  String get sequenceImportNotNina;

  /// Sequencer, Import NINA: the file shares one node between two places ($ref), which the importer refuses
  ///
  /// In en, this message translates to:
  /// **'This sequence has a shared node, which OpenAstro Ara cannot import.'**
  String get sequenceImportSharedNode;

  /// Sequencer, Import NINA: the create or the draft save failed after the file was accepted
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t import the sequence. Check the file and connection.'**
  String get sequenceImportFailed;

  /// Sequencer, Import NINA: SnackBar after the import; name is the sequence name
  ///
  /// In en, this message translates to:
  /// **'Imported \"{name}\".'**
  String sequenceImportDone(String name);

  /// Sequencer, Import NINA: title of the dialog that lists what will not run, before anything is uploaded; name is the sequence name
  ///
  /// In en, this message translates to:
  /// **'Import \"{name}\" with warnings?'**
  String sequenceImportConfirmTitle(String name);

  /// Sequencer, Import NINA: line above the warnings in the confirm dialog
  ///
  /// In en, this message translates to:
  /// **'Check these before you import:'**
  String get sequenceImportConfirmBody;

  /// Sequencer, Import NINA: a warning; Ara has no step of the NINA type named
  ///
  /// In en, this message translates to:
  /// **'\"{type}\" is not supported by OpenAstro Ara and was not imported. It stays in the sequence as a placeholder that is skipped when the sequence runs.'**
  String sequenceImportStep(String type);

  /// Sequencer, Import NINA: a warning; Ara has no loop condition of the NINA type named; set is the name of the instruction set that has it
  ///
  /// In en, this message translates to:
  /// **'Ara does not know the loop condition \"{type}\", so \"{set}\" does not run: everything in it is skipped. Remove the condition in the editor, or use another one.'**
  String sequenceImportLoop(String type, String set);

  /// Sequencer, Import NINA: a warning; the instruction set named has a loop on the safety monitor, and the rig is older, not connected or does not answer
  ///
  /// In en, this message translates to:
  /// **'\"{set}\" follows your safety monitor. If the rig\'s software is too old for that, it skips everything in \"{set}\". Update the rig\'s software before you run this sequence.'**
  String sequenceImportSafetyLoop(String set);

  /// Sequencer, Import NINA: a warning; a step names a device that is not on this rig
  ///
  /// In en, this message translates to:
  /// **'The device \"{device}\" of \"{step}\" is not one of this rig\'s equipment roles. It was kept as found; assign it in the editor.'**
  String sequenceImportDevice(String device, String step);

  /// Sequencer editor, Conditions: the loop condition that repeats a set while the safety monitor reads safe
  ///
  /// In en, this message translates to:
  /// **'Loop While Safe'**
  String get sequenceLoopWhileSafe;

  /// Sequencer editor, Conditions: the loop condition that repeats a set while the safety monitor reads unsafe
  ///
  /// In en, this message translates to:
  /// **'Loop While Unsafe'**
  String get sequenceLoopWhileUnsafe;

  /// Sequence editor: the label of the field with the name of a set or a block of steps
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get sequenceContainerName;

  /// Sequence editor, a Deep Sky Object block: the label of the field with the name of its target
  ///
  /// In en, this message translates to:
  /// **'Target name'**
  String get sequenceBlockTargetName;

  /// Sequence editor, a Deep Sky Object block: a warning under its target while the coordinates are empty
  ///
  /// In en, this message translates to:
  /// **'No target yet. A step that goes to the target of this block fails until you fill in the coordinates.'**
  String get sequenceBlockHasNoTarget;

  /// Sequence editor, a slew or a centering step in a Deep Sky Object block: a note under its coordinates
  ///
  /// In en, this message translates to:
  /// **'Goes to the target of this block, {name}. Change the coordinates to send it somewhere else.'**
  String sequenceStepGoesToBlockTarget(String name);

  /// Sequence editor, a slew or a centering step in a Deep Sky Object block without a target: a warning under its coordinates
  ///
  /// In en, this message translates to:
  /// **'This block has no target, so this step fails. Fill in the target of the block, or coordinates here.'**
  String get sequenceStepBlockHasNoTarget;

  /// Sequence editor, a slew or a centering step in a Deep Sky Object block: a note under its coordinates
  ///
  /// In en, this message translates to:
  /// **'Goes to its own coordinates, not to the target of this block.'**
  String get sequenceStepHasOwnCoordinates;

  /// Sequence editor, a slew or a centering step with its own coordinates: the button that sends it to the target of its block
  ///
  /// In en, this message translates to:
  /// **'Go to {name} instead'**
  String sequenceStepUseBlockTarget(String name);

  /// Sequence editor, a loop condition in a Deep Sky Object block: stands in place of its coordinates
  ///
  /// In en, this message translates to:
  /// **'Uses the target of this block, {name}.'**
  String sequenceUsesBlockTarget(String name);

  /// Sequence editor, a slew or a centering step outside a Deep Sky Object block: a warning under its empty coordinates
  ///
  /// In en, this message translates to:
  /// **'No coordinates yet. This step sends the mount to RA 0h Dec 0° until you fill them in.'**
  String get sequenceStepHasNoCoordinates;

  /// Sequence editor, the trigger Center After Drift in a Deep Sky Object block: stands in place of its coordinates
  ///
  /// In en, this message translates to:
  /// **'Keeps the mount where the last slew or centering step sent it. Without one, on the target of this block, {name}.'**
  String sequenceDriftStaysInBlock(String name);

  /// Sequence editor, the trigger Center After Drift: a note under its coordinates
  ///
  /// In en, this message translates to:
  /// **'Keeps the mount where the last slew or centering step sent it. These coordinates count only without one.'**
  String get sequenceDriftStays;

  /// Sequencer, Import NINA: the button that uploads after the warnings
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get sequenceImportConfirm;

  /// Sequencer, Import NINA: the button that closes the warnings and uploads nothing
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get sequenceImportCancel;

  /// Guiding strip chip: the polar-alignment residual is being measured (elapsed / target, m:ss)
  ///
  /// In en, this message translates to:
  /// **'PA residual · measuring {elapsed} / {target}'**
  String paResidualChipMeasuring(String elapsed, String target);

  /// Guiding strip chip tooltip while the polar-alignment residual is measured
  ///
  /// In en, this message translates to:
  /// **'Guiding\'s figure for polar alignment: measuring the error left after Align from the guide star\'s Dec drift while no Dec correction is sent, in the first {target} of clean guiding (dithers and settling are left out).'**
  String paResidualTipMeasuring(String target);

  /// Guiding strip chip: no polar-alignment residual for this guiding run
  ///
  /// In en, this message translates to:
  /// **'PA residual n/a'**
  String get paResidualChipUnavailable;

  /// Guiding strip chip tooltip: no residual, with the reason sentence
  ///
  /// In en, this message translates to:
  /// **'No polar alignment residual for this guiding run. {reason}'**
  String paResidualTipUnavailable(String reason);

  /// Guiding strip chip: the residual (a lower bound) and its rating word
  ///
  /// In en, this message translates to:
  /// **'PA ≥ {value} · {rating}'**
  String paResidualChipRated(String value, String rating);

  /// Guiding strip chip: the residual is well above what Polar Align measured (#2072)
  ///
  /// In en, this message translates to:
  /// **'PA ≥ {value} · disagrees with Polar Align'**
  String paResidualChipDisagrees(String value);

  /// Guiding strip chip: the star did not answer the Dec guide pulses (Dec backlash), so the figure is not a polar-alignment measurement (#2072)
  ///
  /// In en, this message translates to:
  /// **'PA ≥ {value} · backlash'**
  String paResidualChipBacklash(String value);

  /// Guiding strip chip: the residual is too uncertain for a firm figure
  ///
  /// In en, this message translates to:
  /// **'PA ≥ {value} · noisy'**
  String paResidualChipNoisy(String value);

  /// Why a guiding run has no polar-alignment residual
  ///
  /// In en, this message translates to:
  /// **'Lock-position shift (comet tracking) is on, so the guide star drifts in Dec on purpose.'**
  String get paResidualReasonLockShift;

  /// Why a guiding run has no polar-alignment residual
  ///
  /// In en, this message translates to:
  /// **'An adaptive optics unit makes the Dec corrections, so the mount drift cannot be read from them.'**
  String get paResidualReasonAo;

  /// Why a guiding run has no polar-alignment residual
  ///
  /// In en, this message translates to:
  /// **'Guiding was not holding the star (the guide pulses were at their maximum and the star kept drifting), so the drift is not a polar alignment signal.'**
  String get paResidualReasonGuidingNotHolding;

  /// Why a guiding run has no polar-alignment residual
  ///
  /// In en, this message translates to:
  /// **'A settle failed during this run, so guiding was not holding the star.'**
  String get paResidualReasonSettleFailed;

  /// Why a guiding run has no polar-alignment residual
  ///
  /// In en, this message translates to:
  /// **'The mount was not tracking when guiding started, so the star drift is not a polar alignment signal.'**
  String get paResidualReasonMountNotTracking;

  /// Guiding strip tooltip: why this guiding run gives no polar alignment figure (reason dec_pulses, #2524). Get guiding ready is the title of the Checklist step (gsCardTitle)
  ///
  /// In en, this message translates to:
  /// **'Guiding sent Dec corrections too often to see the star drift by itself, and the mount\'s gears can swallow part of each one. This is normal when the mount is some way off the pole. “Get guiding ready” measures the drift with guiding off.'**
  String get paResidualReasonDecPulses;

  /// Why a guiding run has no polar-alignment residual
  ///
  /// In en, this message translates to:
  /// **'The guider\'s calibration data could not be read.'**
  String get paResidualReasonNoCalibration;

  /// Why a guiding run has no polar-alignment residual
  ///
  /// In en, this message translates to:
  /// **'The guider has not reported its pixel scale.'**
  String get paResidualReasonNoPixelScale;

  /// Why a guiding run has no polar-alignment residual
  ///
  /// In en, this message translates to:
  /// **'Not enough clean guiding to fit the drift.'**
  String get paResidualReasonNoFit;

  /// Guiding residual tooltip, first line: what the figure measures and its value (a lower bound)
  ///
  /// In en, this message translates to:
  /// **'Guiding\'s figure: the polar alignment left after Align, read from the guide star\'s Dec drift over {duration} without a Dec correction: at least {value}.'**
  String paResidualDetailFigure(String duration, String value);

  /// Guiding residual tooltip, first line with the 1-sigma uncertainty
  ///
  /// In en, this message translates to:
  /// **'Guiding\'s figure: the polar alignment left after Align, read from the guide star\'s Dec drift over {duration} without a Dec correction: at least {value} (± {sigma}).'**
  String paResidualDetailFigureSigma(
    String duration,
    String value,
    String sigma,
  );

  /// Guiding residual tooltip: the Dec drift the figure came from
  ///
  /// In en, this message translates to:
  /// **'Dec drift {drift}″/min'**
  String paResidualDetailDrift(String drift);

  /// Guiding residual tooltip: the hour angle the figure came from
  ///
  /// In en, this message translates to:
  /// **'hour angle {hours} h'**
  String paResidualDetailHourAngle(String hours);

  /// Guiding residual tooltip: the Dec drift and the hour angle the figure came from
  ///
  /// In en, this message translates to:
  /// **'Dec drift {drift}″/min at hour angle {hours} h'**
  String paResidualDetailDriftAtHourAngle(String drift, String hours);

  /// Guiding residual tooltip: why the figure is a lower bound
  ///
  /// In en, this message translates to:
  /// **'Guiding at one hour angle sees only part of the error, so the total can be larger.'**
  String get paResidualDetailLowerBound;

  /// Guiding residual tooltip: the residual is well above Polar Align's figure; names both causes and how to tell them apart (#2072)
  ///
  /// In en, this message translates to:
  /// **'Polar Align and guiding disagree ({align} vs at least {guiding}). The mount shifted since the alignment, the guide scope bends as the mount turns, or the Polar Align figure is too low. Run Polar Align again.'**
  String paResidualDetailDisagree(String align, String guiding);

  /// Guiding residual tooltip: the star did not answer the Dec guide pulses (#2072)
  ///
  /// In en, this message translates to:
  /// **'Dec backlash ate the guide pulses, so this window can\'t measure polar alignment.'**
  String get paResidualDetailBacklash;

  /// Guiding residual tooltip: the figure is too uncertain
  ///
  /// In en, this message translates to:
  /// **'Guiding was too noisy for a firm figure.'**
  String get paResidualDetailNoisy;

  /// Guiding residual tooltip: tonight's last Polar Align result for comparison
  ///
  /// In en, this message translates to:
  /// **'Polar Align\'s figure: {value}, from plate solves at the time of the run.'**
  String paResidualDetailAlign(String value);

  /// Guiding residual tooltip: tonight's last Polar Align result has an uncertainty above half of itself (#2525)
  ///
  /// In en, this message translates to:
  /// **'Polar Align\'s last figure, {value} ± {sigma}, is too rough to compare with. Run Polar Align again.'**
  String paResidualDetailAlignRough(String value, String sigma);

  /// Guiding residual tooltip: tonight's last Polar Align result and when it was measured
  ///
  /// In en, this message translates to:
  /// **'Polar Align\'s figure: {value}, from plate solves at {time}.'**
  String paResidualDetailAlignAt(String value, String time);

  /// Polar align full UI: what the live readout measures, and the azimuth convention (#2072)
  ///
  /// In en, this message translates to:
  /// **'Polar Align\'s figure: the RA axis against the refracted pole, from plate solves, live as you turn the bolts. Azimuth is the true arc on the sky (cos alt applied).'**
  String get polarReadoutMeasures;

  /// Polar align (Simple Mode panel and full UI): the live readout is weak in altitude for this camera position (#2072)
  ///
  /// In en, this message translates to:
  /// **'The camera points nearly due east or west of the pole, where this readout reads the altitude bolt poorly. Trust the result after Done, or start again with the scope nearer the pole.'**
  String get polarReadoutCautionAltitudeWeak;

  /// Settings › Imaging › Polar align (#2081): the way the RA axis turns in a run (NINA's East direction)
  ///
  /// In en, this message translates to:
  /// **'Turn direction'**
  String get polarKnobEastDirection;

  /// Polar align turn direction choice (#2081): no setting, the site's hemisphere picks
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get polarKnobEastDirectionAuto;

  /// Polar align turn direction choice (#2081): the RA reading rises
  ///
  /// In en, this message translates to:
  /// **'East'**
  String get polarKnobEastDirectionEast;

  /// Polar align turn direction choice (#2081): the RA reading falls
  ///
  /// In en, this message translates to:
  /// **'West'**
  String get polarKnobEastDirectionWest;

  /// Polar align turn direction (#2081): what Automatic means; every run turns the chosen way
  ///
  /// In en, this message translates to:
  /// **'Automatic is east in the north and west in the south. Every run turns this way'**
  String get polarKnobEastDirectionHint;

  /// Mount window (#2173): button on the unverified-position row that takes one short exposure, plate-solves it and compares it with the mount; it sends the mount no motion
  ///
  /// In en, this message translates to:
  /// **'Check position with a plate solve'**
  String get poseCheckButton;

  /// Mount window (#2173): shown while the plate-solve check runs
  ///
  /// In en, this message translates to:
  /// **'Checking the position with a plate solve…'**
  String get poseCheckRunning;

  /// Mount window (#2173): the camera the plate-solve check used, inside a sentence
  ///
  /// In en, this message translates to:
  /// **'main camera'**
  String get poseCheckCameraMain;

  /// Mount window (#2173): the camera the plate-solve check used (only when there is no main camera), inside a sentence
  ///
  /// In en, this message translates to:
  /// **'guide camera'**
  String get poseCheckCameraGuide;

  /// One position on the sky: in the Mount window's plate-solve result (#2173), and while and after Stop Mount; {ra} and {dec} are formatted coordinates
  ///
  /// In en, this message translates to:
  /// **'RA {ra}, Dec {dec}'**
  String poseCheckPosition(String ra, String dec);

  /// Mount window (#2173): the plate solve matched the mount and its pier side; the unverified flag cleared
  ///
  /// In en, this message translates to:
  /// **'The sky agrees with the mount (checked with the {camera}): its position is trusted again.'**
  String poseCheckTrusted(String camera);

  /// Mount window (#2173): the plate solve found the sky elsewhere; {mount} and {sky} are positions, {delta} the angle between them in degrees
  ///
  /// In en, this message translates to:
  /// **'The mount reads {mount}, the sky says {sky} (Δ {delta}°). Checked with the {camera}.'**
  String poseCheckMismatch(
    String mount,
    String sky,
    String delta,
    String camera,
  );

  /// Mount window (#2173): the one-tap Sync offered after a plate-solve mismatch; the rig then checks again with a second solve
  ///
  /// In en, this message translates to:
  /// **'Sync the mount to the sky'**
  String get poseCheckSync;

  /// Mount window (#2173): the pier side the mount reports disagrees with the plate solve; no trust and no Sync
  ///
  /// In en, this message translates to:
  /// **'The pier side does not match the sky (checked with the {camera}): the mount may be a meridian flip off. No Sync is offered; use Home.'**
  String poseCheckPierSideDisagrees(String camera);

  /// Mount window (#2173): the mount does not report its pier side (or the scope is too near the pole) and no earlier solve tells it
  ///
  /// In en, this message translates to:
  /// **'The pier side could not be checked (with the {camera}), so the position is not trusted. Use Home.'**
  String poseCheckPierSideUnknown(String camera);

  /// Mount window (#2173): the plate-solve check's frame did not solve
  ///
  /// In en, this message translates to:
  /// **'The frame from the {camera} did not solve: clouds, a closed cover or too few stars. The position stays unverified.'**
  String poseCheckSolveFailed(String camera);

  /// Mount window (#2173): the mount moved, was commanded or reconnected while the plate-solve check ran
  ///
  /// In en, this message translates to:
  /// **'The mount moved during the check, so nothing was decided. Check again.'**
  String get poseCheckMountMoved;

  /// Mount window (#2173): the Sync after a plate-solve mismatch was refused
  ///
  /// In en, this message translates to:
  /// **'The mount refused the Sync. The position stays unverified; use Home.'**
  String get poseCheckSyncRefused;

  /// Mount window (#2173): after the Sync the mount's reading or a second plate solve still disagrees
  ///
  /// In en, this message translates to:
  /// **'After the Sync the mount still disagrees with the sky. The position stays unverified; use Home.'**
  String get poseCheckSyncNotTaken;

  /// Mount window (#2173): notice when the rig refused or failed the plate-solve check
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t check the position'**
  String get poseCheckCouldnt;

  /// Refusal (pose-check-not-needed, #2173): the plate-solve check while the mount's position is trusted or not read yet
  ///
  /// In en, this message translates to:
  /// **'The mount\'s position is trusted, or still being read: there is nothing to check.'**
  String get refusalPoseCheckNotNeeded;

  /// Refusal (pose-sync-not-offered, #2173): the plate-solve Sync with no current mismatch offer
  ///
  /// In en, this message translates to:
  /// **'That Sync is no longer on offer. Check the position again, then tap Sync.'**
  String get refusalPoseSyncNotOffered;

  /// Refusal (mount-not-connected, #2173): the plate-solve check with no mount connected
  ///
  /// In en, this message translates to:
  /// **'No mount is connected.'**
  String get refusalMountNotConnected;

  /// Sequencer Run (#2168): the daemon refused the save of unsaved edits made before Run; {reason} is its sentence
  ///
  /// In en, this message translates to:
  /// **'Your changes couldn\'t be saved, so the run didn\'t start: {reason}'**
  String sequencerRunSaveRefused(String reason);

  /// Sequencer Run (#2168): the reason when the daemon's refusal had no sentence
  ///
  /// In en, this message translates to:
  /// **'the sequence is invalid.'**
  String get sequencerRunSaveInvalid;

  /// Sequencer Run (#2168): saving unsaved edits before Run failed to reach the rig
  ///
  /// In en, this message translates to:
  /// **'Your changes couldn\'t be saved, so the run didn\'t start. Check the connection and try again.'**
  String get sequencerRunSaveFailed;

  /// Polar align: the one button while the mount is not at Home; sends the mount Home
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get polarHome;

  /// Polar align: the quiet line under the Home button
  ///
  /// In en, this message translates to:
  /// **'Polar alignment starts with the mount at Home.'**
  String get polarHomeHint;

  /// Polar align: why Start is off while the mount moves for something else
  ///
  /// In en, this message translates to:
  /// **'The mount is moving. Wait for it to stop.'**
  String get polarMountMoving;

  /// Polar align: the one button while the mount is parked
  ///
  /// In en, this message translates to:
  /// **'Unpark'**
  String get polarUnpark;

  /// Completes "Couldn't …": the Polar align Home button failed
  ///
  /// In en, this message translates to:
  /// **'send the mount Home'**
  String get polarActionHome;

  /// Completes "Couldn't …": Stop while the mount goes Home failed
  ///
  /// In en, this message translates to:
  /// **'stop the mount'**
  String get polarActionStopMount;

  /// Completes "Couldn't …": the Polar align Unpark button failed
  ///
  /// In en, this message translates to:
  /// **'unpark the mount'**
  String get polarActionUnpark;

  /// Completes "Couldn't …": the mount's state could not be read for the Polar align screen
  ///
  /// In en, this message translates to:
  /// **'read the mount'**
  String get polarActionReadMount;

  /// Polar align: the calm line during the three-point measurement when the rig has not said which point
  ///
  /// In en, this message translates to:
  /// **'Measuring the mount\'s axis…'**
  String get polarMeasuring;

  /// Polar Align, instead of the step's line: the mount connected less than 35 s ago and its driver may still answer with an old position, so the run waits before it moves the mount
  ///
  /// In en, this message translates to:
  /// **'Mount just connected: waiting half a minute…'**
  String get polarWaitingForMount;

  /// Polar align: the calm line during the three-point measurement
  ///
  /// In en, this message translates to:
  /// **'Measuring — point {point} of {total}'**
  String polarMeasuringPoint(int point, int total);

  /// Polar align: the quiet line under the verdict while the mount goes back Home
  ///
  /// In en, this message translates to:
  /// **'Returning Home…'**
  String get polarReturningHome;

  /// Polar align: the one sentence on the Ready screen after a Stop
  ///
  /// In en, this message translates to:
  /// **'Polar alignment stopped.'**
  String get polarStoppedLine;

  /// Polar align: the quiet line on the Ready screen after the user left a result with Done
  ///
  /// In en, this message translates to:
  /// **'Last result: {verdict}, {error} from the pole.'**
  String polarLastResult(String verdict, String error);

  /// Polar align result: the measured total error, e.g. '0.5′ ± 0.6′ from the pole'
  ///
  /// In en, this message translates to:
  /// **'{error} from the pole'**
  String polarVerdictTotal(String error);

  /// Polar align result: the two axes' signed errors in arcminutes
  ///
  /// In en, this message translates to:
  /// **'Altitude {altitude} · Azimuth {azimuth}'**
  String polarVerdictAxes(String altitude, String azimuth);

  /// Polar align result: what Excellent means
  ///
  /// In en, this message translates to:
  /// **'Polar alignment won\'t limit your exposures.'**
  String get polarVerdictExcellentMeaning;

  /// Polar align result: what Very good means
  ///
  /// In en, this message translates to:
  /// **'Plenty for guided imaging.'**
  String get polarVerdictVeryGoodMeaning;

  /// Polar align result: what Good means
  ///
  /// In en, this message translates to:
  /// **'Fine with guiding. Keep unguided exposures short.'**
  String get polarVerdictGoodMeaning;

  /// Polar align result: what Rough means
  ///
  /// In en, this message translates to:
  /// **'Stars will drift in longer exposures. Adjust again to get closer.'**
  String get polarVerdictRoughMeaning;

  /// Polar align result: what Far off means
  ///
  /// In en, this message translates to:
  /// **'The mount is far from the pole. Adjust again.'**
  String get polarVerdictFarOffMeaning;

  /// Polar align result: the secondary button; starts a new run from Home
  ///
  /// In en, this message translates to:
  /// **'Adjust again'**
  String get polarAdjustAgain;

  /// polar_align.error reason home_failed: the mount refused or did not finish going Home after Done
  ///
  /// In en, this message translates to:
  /// **'The mount did not go Home. Check the mount, send it Home, then start again.'**
  String get polarAlignErrorHomeFailed;

  /// polar_align.error reason home_stalled: the mount took Find Home and then did not move
  ///
  /// In en, this message translates to:
  /// **'The mount stood still on its way Home, so Ara stopped it. Check its power and that nothing blocks it. Send it Home, then start again.'**
  String get polarAlignErrorHomeStalled;

  /// polar_align.error reason turn_wrong_way: on a start from here, the photo after a turn shows it went the other way
  ///
  /// In en, this message translates to:
  /// **'The mount turned the other way than Ara told it, so Ara stopped. Look where the scope points and point it back at open sky. Then start again: Ara now knows which way this mount turns.'**
  String get polarAlignErrorTurnWrongWay;

  /// polar_align.error reason turn_not_as_told: the photo after a turn shows a turn far shorter or longer than told
  ///
  /// In en, this message translates to:
  /// **'The mount did not turn as far as Ara told it, or much too far, so Ara stopped. Check that the clutches are tight and nothing blocks the mount. Then start again.'**
  String get polarAlignErrorTurnNotAsTold;

  /// polar_align.error reason turn_off_axis: the photo after a turn shows that the Dec axis or the camera moved too
  ///
  /// In en, this message translates to:
  /// **'The scope did not turn on the mount\'s RA axis alone, so Ara stopped. Check the Dec clutch and that the camera sits tight. Then start again.'**
  String get polarAlignErrorTurnOffAxis;

  /// polar_align.error reason not_safe_here with cause no_turn_left_from_home (#2067): in a run from Home a turn ran so far that no other turn long enough to measure fits under the counterweight's level
  ///
  /// In en, this message translates to:
  /// **'A turn ran too far, and one more that is long enough to measure would lift the counterweight above level, so Ara stopped. Bring the mount back to its Home position, then start again. If it happens again, check the mount\'s connection.'**
  String get polarAlignErrorNoTurnLeft;

  /// polar_align.error reason guide_camera_lost: the measurement ended because the guide camera stayed away for minutes, or dropped again and again
  ///
  /// In en, this message translates to:
  /// **'The guide camera was gone, so Polar Align ended its measurement. Check the camera\'s USB cable and its power. Start again when it is back.'**
  String get polarAlignErrorCameraLost;

  /// polar_align.error reason mount_moved: before a turn the mount was not where the run last saw it (at Home at the start, or before a wait for the guide camera or for a mount that had just connected), or did not say where it is; nothing turned
  ///
  /// In en, this message translates to:
  /// **'The mount may have been moved, so Ara did not turn it. Start Polar Align again.'**
  String get polarAlignErrorMountMoved;

  /// Live tab flip timer: countdown to the moment imaging stops for the meridian flip; the mount moves later, after the wait at the meridian
  ///
  /// In en, this message translates to:
  /// **'Imaging stops for the flip in {time}'**
  String liveFlipImagingStops(String time);

  /// Live tab flip timer: the mount stands still until the target is past the meridian, then moves
  ///
  /// In en, this message translates to:
  /// **'Waiting for the meridian, mount moves in {time}'**
  String liveFlipMountMoves(String time);

  /// Live tab flip timer: the flip has started and no wait is counting down
  ///
  /// In en, this message translates to:
  /// **'Meridian flip in progress'**
  String get liveFlipInProgress;

  /// Simple Mode message when the rig has more than three warnings to read; the worst one's own title follows
  ///
  /// In en, this message translates to:
  /// **'{count} warnings from the rig'**
  String rigNoticesSeveral(int count);

  /// Notifications list: its title, and the tooltip of the bell with nothing unread
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get noticesTitle;

  /// Tooltip of the notifications bell
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 unread notification} other{{count} unread notifications}}'**
  String noticesUnread(int count);

  /// Notifications list: tooltip of its close button
  ///
  /// In en, this message translates to:
  /// **'Close notifications'**
  String get noticesClose;

  /// Notifications list: button
  ///
  /// In en, this message translates to:
  /// **'Mark all read'**
  String get noticesMarkAllRead;

  /// Notifications list with no rig connected
  ///
  /// In en, this message translates to:
  /// **'Connect to your rig to see its notifications.'**
  String get noticesNoRig;

  /// Notifications list with nothing in it
  ///
  /// In en, this message translates to:
  /// **'You\'re all caught up.'**
  String get noticesNone;

  /// Notifications list with nothing in it: the line under the title
  ///
  /// In en, this message translates to:
  /// **'Anything Ara decides on its own — a guider that gave up, a run that stopped early — waits for you here.'**
  String get noticesNoneDetail;

  /// Foot of a notifications list that is too long to show whole
  ///
  /// In en, this message translates to:
  /// **'Showing the newest {count}. Older ones are still on your rig.'**
  String noticesTruncated(int count);

  /// Notifications list: heading over a day
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get noticesToday;

  /// Notifications list: heading over a day
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get noticesYesterday;

  /// Notifications list: how long ago
  ///
  /// In en, this message translates to:
  /// **'just now'**
  String get noticesJustNow;

  /// Notifications list: how long ago
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{less than 1 minute ago} =1{1 minute ago} other{{count} minutes ago}}'**
  String noticesMinutesAgo(int count);

  /// Notifications list: how long ago
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 hour ago} other{{count} hours ago}}'**
  String noticesHoursAgo(int count);

  /// Notifications list: how long ago, up to a week
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{yesterday} other{{count} days ago}}'**
  String noticesDaysAgo(int count);

  /// Notifications list: what a notification is about
  ///
  /// In en, this message translates to:
  /// **'Equipment'**
  String get noticesCategoryEquipment;

  /// Notifications list: what a notification is about (a sequence run)
  ///
  /// In en, this message translates to:
  /// **'Run'**
  String get noticesCategoryRun;

  /// Notifications list: what a notification is about
  ///
  /// In en, this message translates to:
  /// **'Storage'**
  String get noticesCategoryStorage;

  /// Notifications list: what a notification is about
  ///
  /// In en, this message translates to:
  /// **'Safety'**
  String get noticesCategorySafety;

  /// Notifications list: what a notification is about
  ///
  /// In en, this message translates to:
  /// **'Alarm'**
  String get noticesCategoryAlarm;

  /// Notification: the guider does not have the guide exposure in the profile, so Ara set the closest one it has and saved that in the profile
  ///
  /// In en, this message translates to:
  /// **'Guide exposure changed'**
  String get noticeGuideExposureReplaced;

  /// The text under noticeGuideExposureReplaced; both are seconds, such as 0.25
  ///
  /// In en, this message translates to:
  /// **'The guider has no {asked} s guide exposure. Ara uses {used} s.'**
  String noticeGuideExposureReplacedDetail(String asked, String used);

  /// Notification: the run ended after sunrise, or a paused sky-flats run was resumed then. Ara starts such flats by itself only at dawn
  ///
  /// In en, this message translates to:
  /// **'Too late for twilight flats this morning'**
  String get noticeSkyFlatsTooLate;

  /// The text under noticeSkyFlatsTooLate
  ///
  /// In en, this message translates to:
  /// **'The sun is up, so Ara did not take them and the telescope did not move. You can start them from Calibration in the evening.'**
  String get noticeSkyFlatsTooLateDetail;

  /// Notification: in a polar night the sun does not get high enough for twilight flats within a day, so Ara did not start them
  ///
  /// In en, this message translates to:
  /// **'No dawn for sky flats today'**
  String get noticeSkyFlatsNoDawn;

  /// The text under noticeSkyFlatsNoDawn
  ///
  /// In en, this message translates to:
  /// **'The sun stays too low here today, so Ara did not take them and the telescope did not move. You can take flats with a panel or screen from Calibration.'**
  String get noticeSkyFlatsNoDawnDetail;

  /// Notification: flats that Ara starts by itself after a night (twilight sky or panel) were not started, or were ended, because another plan runs
  ///
  /// In en, this message translates to:
  /// **'Flats canceled: another plan is running'**
  String get noticeSkyFlatsOtherPlan;

  /// The text under noticeSkyFlatsOtherPlan
  ///
  /// In en, this message translates to:
  /// **'You can start them from Calibration when the other plan is over.'**
  String get noticeSkyFlatsOtherPlanDetail;

  /// Title of the notification with limitStoppedPlanWaits under it
  ///
  /// In en, this message translates to:
  /// **'Tracking stopped before the meridian: the plan waits for you'**
  String get noticeMeridianPlanWaits;

  /// Title of the notification with limitStoppedSideUnknown under it
  ///
  /// In en, this message translates to:
  /// **'Check the mount: Ara can\'t tell if it made its meridian flip'**
  String get noticeSideUnknown;

  /// Title of the notification with limitNotStoppedSideUnknown under it
  ///
  /// In en, this message translates to:
  /// **'The mount did NOT stop tracking, and Ara can\'t tell if it made its meridian flip'**
  String get noticeSideUnknownNotStopped;

  /// Title of the notification with limitNotStoppedPlanWaits under it
  ///
  /// In en, this message translates to:
  /// **'The mount did NOT stop tracking before the meridian'**
  String get noticeMeridianNotStopped;

  /// Button on a message: opens the list of the rig's notifications
  ///
  /// In en, this message translates to:
  /// **'Review'**
  String get rigNoticesReview;

  /// Simple Mode Plan target card and Sky Map pick card: credit shown on a tap on the survey picture that stands in for missing Album Art (#1958)
  ///
  /// In en, this message translates to:
  /// **'DSS2 color survey (CDS hips2fits)'**
  String get surveyPictureCredit;

  /// Question before the app goes where unsaved changes would be lost (the other design, the launchpad, another sequence or profile)
  ///
  /// In en, this message translates to:
  /// **'Discard your changes?'**
  String get unsavedAsk;

  /// Under unsavedAsk: the sequence editor holds unsaved changes
  ///
  /// In en, this message translates to:
  /// **'Your changes to the sequence are not saved.'**
  String get unsavedSequence;

  /// Under unsavedAsk: a Settings page holds unsaved changes
  ///
  /// In en, this message translates to:
  /// **'Your changes in Settings are not saved.'**
  String get unsavedSettings;

  /// Full UI question before leaving for the rig and profile screens
  ///
  /// In en, this message translates to:
  /// **'Back to the launchpad?'**
  String get launchpadAsk;

  /// Under launchpadAsk
  ///
  /// In en, this message translates to:
  /// **'You go back to choosing a rig and a profile. Nothing running on the rig is affected.'**
  String get launchpadAskHint;

  /// Tooltip of the button between Night mode and Settings, and its search hit, while Simple Mode shows: it goes to the full UI. The first words are the same as in switchLookToSimple
  ///
  /// In en, this message translates to:
  /// **'Switch look: Standard'**
  String get switchLookToFull;

  /// Tooltip of the button between Night mode and Settings while the full UI shows: it goes to Simple Mode. The first words are the same as in switchLookToFull
  ///
  /// In en, this message translates to:
  /// **'Switch look: Simple'**
  String get switchLookToSimple;

  /// Question before the app goes to the other look while the polar alignment that Preflight started still runs
  ///
  /// In en, this message translates to:
  /// **'Switching stops the polar alignment'**
  String get switchLookStopsPolar;

  /// Under switchLookStopsPolar
  ///
  /// In en, this message translates to:
  /// **'Preflight started it and it moves the mount. Stay here to finish it.'**
  String get switchLookStopsPolarHint;

  /// Answer to switchLookStopsPolar
  ///
  /// In en, this message translates to:
  /// **'Stop it and switch'**
  String get switchLookStopPolar;

  /// Answer before switching to the other look: do not switch
  ///
  /// In en, this message translates to:
  /// **'Stay'**
  String get switchLookStay;

  /// Answer to the Bahtinov mask question before switching to the other look: the mask stays on, switch
  ///
  /// In en, this message translates to:
  /// **'Switch anyway'**
  String get switchLookAnyway;

  /// Simple Mode: the link at the foot of Settings, and its search hit, to every settings page Ara has (the full UI's pages); title of that page, and tooltip of the button from a page back to the list. Other strings name it in a path: 'Set in All settings › When to stop.'
  ///
  /// In en, this message translates to:
  /// **'All settings'**
  String get settingsAll;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find All settings; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'advanced safety unsafe weather limits unattended clearance notifications alerts alarm sound push plate solve autofocus polar filter names file names calibration dome backup server restart live log stats software updates versions'**
  String get searchWordsSettingsAll;

  /// Simple Mode search panel: never shown: space-separated lower-case words that also find Switch look; translate as search words people might type
  ///
  /// In en, this message translates to:
  /// **'standard full ui advanced simple mode design layout'**
  String get searchWordsSwitchLook;

  /// Diagnostics row (bell's list in Simple Mode, Live tab): the app has no link to the rig
  ///
  /// In en, this message translates to:
  /// **'Diagnostics: not connected'**
  String get diagnosticsNotConnected;

  /// Diagnostics row (bell's list in Simple Mode, Live tab): no open issue
  ///
  /// In en, this message translates to:
  /// **'Diagnostics: nominal'**
  String get diagnosticsNominal;

  /// Diagnostics row: how many issues are open; the word after the dash names the worst one
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Diagnostics: 1 issue — critical} other{Diagnostics: {count} issues — critical}}'**
  String diagnosticsCritical(int count);

  /// Diagnostics row: how many issues are open; the word after the dash names the worst one
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Diagnostics: 1 issue — warning} other{Diagnostics: {count} issues — warning}}'**
  String diagnosticsWarning(int count);

  /// Diagnostics row: how many issues are open; the word after the dash names the worst one
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Diagnostics: 1 issue — info} other{Diagnostics: {count} issues — info}}'**
  String diagnosticsInfo(int count);

  /// Diagnostics row: how many issues are open, none of them a warning
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Diagnostics: 1 open issue} other{Diagnostics: {count} open issues}}'**
  String diagnosticsOpen(int count);

  /// Diagnostics row, at its end: how many entries the log under it holds
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 event} other{{count} events}}'**
  String diagnosticsEvents(int count);

  /// Faults row (bell's list in Simple Mode, Live tab): no device has a fault now
  ///
  /// In en, this message translates to:
  /// **'Faults: none standing'**
  String get faultsNoneStanding;

  /// Faults row: how many devices have a fault now; at least one is serious
  ///
  /// In en, this message translates to:
  /// **'Faults: {count} standing — critical'**
  String faultsCritical(int count);

  /// Faults row: how many devices have a fault now; none is serious
  ///
  /// In en, this message translates to:
  /// **'Faults: {count} standing — advisory'**
  String faultsAdvisory(int count);

  /// Faults row, opened: tooltip of the button that reads the list again
  ///
  /// In en, this message translates to:
  /// **'Refresh fault history'**
  String get faultsRefresh;

  /// Faults row, opened: the app has no link to the rig
  ///
  /// In en, this message translates to:
  /// **'No server connected'**
  String get faultsNoServer;

  /// Faults row, opened: the rig's fault history is empty
  ///
  /// In en, this message translates to:
  /// **'No faults recorded'**
  String get faultsNoneRecorded;

  /// Faults row, opened: last line of the list, reads older faults
  ///
  /// In en, this message translates to:
  /// **'Load more…'**
  String get faultsLoadMore;

  /// Fault history: one fault that is not over yet and has no action of Ara's to name
  ///
  /// In en, this message translates to:
  /// **'unresolved'**
  String get faultUnresolved;

  /// Run in the Sequence tab: title of the dialog that asks when to start
  ///
  /// In en, this message translates to:
  /// **'Start the run'**
  String get runStartTitle;

  /// Run dialog, when to start: at once
  ///
  /// In en, this message translates to:
  /// **'Now'**
  String get runStartNow;

  /// Run dialog, when to start: when it gets dark (HH:MM)
  ///
  /// In en, this message translates to:
  /// **'At dark ({time})'**
  String runStartAtDark(String time);

  /// Run dialog, when to start: at a time the user picks; a button beside it opens the clock
  ///
  /// In en, this message translates to:
  /// **'At a time'**
  String get runStartAtTime;

  /// Run window, with Now chosen: the sequence starts with a wait until this time (HH:MM), which goes out of the saved sequence when the run starts
  ///
  /// In en, this message translates to:
  /// **'The sequence\'s own wait until {time} is taken out.'**
  String runStartWaitRemoved(String time);

  /// Run dialog, tick box: the light frames end at dawn
  ///
  /// In en, this message translates to:
  /// **'Stop at dawn'**
  String get runStartStopAtDawn;

  /// Run dialog, tick box: the light frames end at {dawn} (runStartDawnName), at {time} (HH:MM)
  ///
  /// In en, this message translates to:
  /// **'Stop at {dawn} ({time})'**
  String runStartStopAtDawnAt(String dawn, String time);

  /// Run dialog, under the greyed Stop at dawn: the site is not set
  ///
  /// In en, this message translates to:
  /// **'Set where you observe in Settings, so Ara knows when dawn is.'**
  String get runStartNoSite;

  /// Run dialog, under the greyed Stop at dawn: the run would start by day
  ///
  /// In en, this message translates to:
  /// **'It is not dark at that start, so there is no dawn to stop at yet.'**
  String get runStartNotDark;

  /// Run dialog, after nightNoFullDark and planNoDawnStop: the run would start by day, and a dawn to stop at comes later that night
  ///
  /// In en, this message translates to:
  /// **'It is not dark yet at that start. A start at night can stop at dawn.'**
  String get runStartLaterStart;

  /// Run dialog, a dawn inside runStartStopAtDawnAt and runStartDawnMoved. {offset} is empty or minutes before or after it, such as ' +40 min'
  ///
  /// In en, this message translates to:
  /// **'{dawn, select, astronomical{astronomical dawn} nautical{nautical dawn} civil{civil dawn} other{dawn}}{offset}'**
  String runStartDawnName(String dawn, String offset);

  /// Run dialog, under Stop at dawn: a stop of the sequence cannot come after this start. {dawn} is runStartDawnName, {time} is HH:MM. {dropped} is true when the old stop was some minutes before or after its dawn (Offset in the editor)
  ///
  /// In en, this message translates to:
  /// **'A dawn stop that cannot come moves to {dawn} ({time}){dropped, select, true{, without its offset} other{}}.'**
  String runStartDawnMoved(String dawn, String time, String dropped);

  /// Run dialog, beside the buttons: Start was pressed after a dawn passed, so the dialog shows the new dawn stop and did not start yet
  ///
  /// In en, this message translates to:
  /// **'The dawn stop changed just now. Check it, then start again.'**
  String get runStartDawnChanged;

  /// Run dialog, under Stop at dawn: part of the sequence cannot be stopped. A block is a container in the sequence tree
  ///
  /// In en, this message translates to:
  /// **'Light frames outside a block go on after dawn.'**
  String get runStartLooseLights;

  /// Run dialog, tick box, and the setting it starts from: the mount parks after the last step
  ///
  /// In en, this message translates to:
  /// **'Park the mount at the end'**
  String get runStartPark;

  /// Run dialog, under the greyed Park the mount at the end
  ///
  /// In en, this message translates to:
  /// **'A step of the sequence already does this.'**
  String get runStartParkInPlan;

  /// Run dialog, last line
  ///
  /// In en, this message translates to:
  /// **'Ara saves these choices as steps of the sequence.'**
  String get runStartSaved;

  /// Run dialog, main button when the run starts at once
  ///
  /// In en, this message translates to:
  /// **'Start run'**
  String get runStartGo;

  /// Run in the Sequence tab: the rig did not answer
  ///
  /// In en, this message translates to:
  /// **'The sequence couldn\'t be read, so the run didn\'t start. Check the connection and try again.'**
  String get runStartReadFailed;

  /// Run in the Sequence tab with unsaved edits, while the copy on the rig is newer than the one they were made on: title of the question
  ///
  /// In en, this message translates to:
  /// **'Which version do you want?'**
  String get runStartWhichVersion;

  /// Under runStartWhichVersion
  ///
  /// In en, this message translates to:
  /// **'This sequence was changed on another device, and you have changes here that are not saved. Only one version can stay. The other one is lost.'**
  String get runStartChangedElsewhere;

  /// Answer to runStartWhichVersion: save the version of this device over the rig's
  ///
  /// In en, this message translates to:
  /// **'Keep mine'**
  String get runStartKeepMine;

  /// Answer to runStartWhichVersion: drop the unsaved changes and load the copy on the rig
  ///
  /// In en, this message translates to:
  /// **'Take the rig\'s version'**
  String get runStartTakeTheirs;

  /// Run in the Sequence tab: that dawn passed while another question was open
  ///
  /// In en, this message translates to:
  /// **'The dawn to stop at has passed, so the run didn\'t start. Press Run to start without a stop at dawn.'**
  String get runStartDawnOver;

  /// Run dialog answered with a later start, but the rig's time zone is not known
  ///
  /// In en, this message translates to:
  /// **'The rig\'s clock couldn\'t be read, so the start time wasn\'t set and the run didn\'t start. Try again, or start now.'**
  String get runStartClockFailed;

  /// Full UI: title of the dialog that lists what the rig asks or warns of right now
  ///
  /// In en, this message translates to:
  /// **'The rig needs you'**
  String get rigPromptsTitle;

  /// A run needs somebody to press Resume. In the full UI what the rig says about it follows on the next line; in Simple Mode it shows only when the rig says nothing
  ///
  /// In en, this message translates to:
  /// **'The run is paused and waits for you.'**
  String get rigPromptRunWaits;

  /// Full UI: puts the rig's dialog away
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get rigPromptsClose;

  /// Tonight's Best row: opens the reasons this target is suggested
  ///
  /// In en, this message translates to:
  /// **'Why?'**
  String get bestWhy;

  /// Tonight's Best row: folds the reasons away again
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get bestWhyHide;

  /// Full UI, Planning panel: opens the sort and filter controls of Tonight's Best
  ///
  /// In en, this message translates to:
  /// **'Sort and filter'**
  String get bestSortAndFilter;

  /// Title and button of the calculator for the best sub-exposure length
  ///
  /// In en, this message translates to:
  /// **'Optimal Sub calculator'**
  String get subCalculatorTitle;

  /// Why a target is suggested: hours per depth tier, e.g. core ~2 h · full ~9 h
  ///
  /// In en, this message translates to:
  /// **'Hours needed: {tiers}'**
  String whyHoursNeeded(String tiers);

  /// Why a target is suggested: hours already in the library
  ///
  /// In en, this message translates to:
  /// **'You have {hours} h captured on this target so far.'**
  String whyCaptured(String hours);

  /// Why a target is suggested: the best sub length, e.g. 90 s
  ///
  /// In en, this message translates to:
  /// **'Optimal sub ≈ {length}'**
  String whySubLength(String length);

  /// Credit under the optimal sub length; required
  ///
  /// In en, this message translates to:
  /// **'Sub-exposure criterion popularised by Dr. Robin Glover (SharpCap)'**
  String get whySubCredit;

  /// Tonight's Best, Up now: every target rises later tonight
  ///
  /// In en, this message translates to:
  /// **'Nothing on the list is up right now'**
  String get bestNotUpTitle;

  /// Tonight's Best, Up now with no rows: when the next target's dark window opens
  ///
  /// In en, this message translates to:
  /// **'The next one opens at {time}.'**
  String bestNotUpBody(String time);

  /// Tonight's Best, Up now with no rows: shows the whole night instead
  ///
  /// In en, this message translates to:
  /// **'Show the whole night'**
  String get bestShowAllNight;

  /// Tonight's Best sort: the targets that stay above 30 degrees longest for the rest of tonight
  ///
  /// In en, this message translates to:
  /// **'Most hours'**
  String get bestSortHours;

  /// Title of the pre-flight check in both looks
  ///
  /// In en, this message translates to:
  /// **'Before you sleep'**
  String get preSleepTitle;

  /// Under the title of the pre-flight check
  ///
  /// In en, this message translates to:
  /// **'A one-shot self-test of the rig as it stands: equipment, storage, the plate solver, the cooler, the mount, the running sequence\'s meridian crossings tonight, the unattended hours and the device that will sound the alarm. After dark, with a sequence running, Ara shows it once; it stays here with a refresh.'**
  String get preSleepHint;

  /// Pre-flight check with no answer from the rig
  ///
  /// In en, this message translates to:
  /// **'No checklist: not connected, or Ara predates the pre-sleep check.'**
  String get preSleepNone;

  /// Pre-flight check that could not be read
  ///
  /// In en, this message translates to:
  /// **'Could not read the checklist: {reason}'**
  String preSleepFailed(String reason);

  /// Button that runs the pre-flight check again
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get preSleepRefresh;

  /// Pre-flight check button once it was answered
  ///
  /// In en, this message translates to:
  /// **'Answered for tonight'**
  String get preSleepAnswered;

  /// Pre-flight check button that answers it for the night
  ///
  /// In en, this message translates to:
  /// **'All good for tonight'**
  String get preSleepAllGood;

  /// Pre-flight check: heading over its lines
  ///
  /// In en, this message translates to:
  /// **'Tonight\'s sequence — pre-flight check'**
  String get preSleepCardTitle;

  /// Pre-flight check: heading over the flips
  ///
  /// In en, this message translates to:
  /// **'Planned meridian flips tonight:'**
  String get preSleepFlips;

  /// Pre-flight check: no flip tonight, and later targets are not forecast
  ///
  /// In en, this message translates to:
  /// **'None for the active target before dawn.'**
  String get preSleepFlipsNoneActive;

  /// Pre-flight check: no flip tonight
  ///
  /// In en, this message translates to:
  /// **'None forecast — nothing is running, or the active target has already crossed.'**
  String get preSleepFlipsNone;

  /// Pre-flight check: one flip. standing is the rig's own word for its altitude: below the hard floor Ara refuses the flip, below the soft warning it only warns
  ///
  /// In en, this message translates to:
  /// **'• {time} — {target} (alt {altitude}° at flip, {standing, select, below_floor{BELOW the hard floor — the flip will be refused} soft_warning{below the soft warning, above the hard floor} other{OK}})'**
  String preSleepFlip(
    String time,
    String target,
    int altitude,
    String standing,
  );

  /// Pre-flight check, under the flips: targets whose flip is not worked out
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 more target in the sequence is not forecast (only the active target is).} other{{count} more targets in the sequence are not forecast (only the active target is).}}'**
  String preSleepUnforecast(int count);

  /// Pre-flight check: the hours the user set, e.g. 23:00 — 06:30
  ///
  /// In en, this message translates to:
  /// **'Unattended hours: {start} — {end}'**
  String preSleepHours(String start, String end);

  /// Pre-flight check: no hours set, so they follow the sun
  ///
  /// In en, this message translates to:
  /// **'Unattended hours: astronomical darkness (the sun decides)'**
  String get preSleepHoursSun;

  /// Pre-flight check: the phone or computer that will sound the alarm; none is connected
  ///
  /// In en, this message translates to:
  /// **'Alarm device: no client connected'**
  String get preSleepAlarmNone;

  /// Pre-flight check: the phone or computer that will sound the alarm, and what it needs. The rig knows its name only, so both kinds are named
  ///
  /// In en, this message translates to:
  /// **'Alarm device: {device} (alarm sound on). Keep the app open on it, with the volume up. A phone or tablet must keep the screen on; a computer must stay awake.'**
  String preSleepAlarmOn(String device);

  /// Pre-flight check: the phone or computer that would sound the alarm, with its sound off
  ///
  /// In en, this message translates to:
  /// **'Alarm device: {device} — alarm sound is OFF. Turn it on in Settings → Your night → Notifications.'**
  String preSleepAlarmOff(String device);

  /// preSleepAlarmOff in Simple Mode: 'All settings' is settingsAll
  ///
  /// In en, this message translates to:
  /// **'Alarm device: {device} — alarm sound is OFF. Turn it on in All settings › Notifications.'**
  String preSleepAlarmOffSimple(String device);

  /// Simple Mode's bedtime pill: preSleepAlarmOn, short. Short, because the message scrolls on a small phone
  ///
  /// In en, this message translates to:
  /// **'Alarm: {device}. App open, screen on, volume up.'**
  String bedtimeAlarmOn(String device);

  /// Simple Mode's bedtime pill: preSleepAlarmOff, short
  ///
  /// In en, this message translates to:
  /// **'Alarm sound is OFF. Turn it on in All settings › Notifications.'**
  String get bedtimeAlarmOff;

  /// Pre-flight check: when it was made and what it does not cover
  ///
  /// In en, this message translates to:
  /// **'Checked at {time}. The solver is checked for presence, not test-solved; the slew rate is not verified.'**
  String preSleepCheckedAt(String time);

  /// Bedtime window (full UI): button that opens the check on the Checklist tab
  ///
  /// In en, this message translates to:
  /// **'Adjust'**
  String get preSleepAdjust;

  /// Bedtime window (full UI): button that answers the check for the night
  ///
  /// In en, this message translates to:
  /// **'All good — let me go to bed'**
  String get preSleepBed;

  /// Bedtime window (full UI): the same button when something failed the check
  ///
  /// In en, this message translates to:
  /// **'I know — let me go to bed'**
  String get preSleepBedAnyway;

  /// Title of the help window and of Simple Mode's help page, and the link to it
  ///
  /// In en, this message translates to:
  /// **'Help / Report a bug'**
  String get helpTitle;

  /// Help window text
  ///
  /// In en, this message translates to:
  /// **'Found a bug or have a question? Open an issue on GitHub. The Copy diagnostics button below puts the build info on your clipboard — paste it into the issue body so we have context.'**
  String get helpBody;

  /// Help window row
  ///
  /// In en, this message translates to:
  /// **'App version'**
  String get helpAppVersion;

  /// Help window row: the rig in use
  ///
  /// In en, this message translates to:
  /// **'Active server'**
  String get helpActiveServer;

  /// Help window row: how many rigs were seen since the app started
  ///
  /// In en, this message translates to:
  /// **'Rigs this session'**
  String get helpRigsThisSession;

  /// Help window row: the app's own error log
  ///
  /// In en, this message translates to:
  /// **'Client log'**
  String get helpClientLog;

  /// Help window heading
  ///
  /// In en, this message translates to:
  /// **'Useful links'**
  String get helpLinks;

  /// Help window link
  ///
  /// In en, this message translates to:
  /// **'{url} (file a new issue)'**
  String helpLinkIssues(String url);

  /// Help window link
  ///
  /// In en, this message translates to:
  /// **'{url} (docs + troubleshooting)'**
  String helpLinkWiki(String url);

  /// Help window button
  ///
  /// In en, this message translates to:
  /// **'Copy diagnostics'**
  String get helpCopy;

  /// After Copy diagnostics
  ///
  /// In en, this message translates to:
  /// **'Diagnostics copied to clipboard.'**
  String get helpCopied;

  /// After Copy diagnostics failed
  ///
  /// In en, this message translates to:
  /// **'Failed to copy diagnostics to clipboard.'**
  String get helpCopyFailed;

  /// A help link that did not open
  ///
  /// In en, this message translates to:
  /// **'Could not open {url}'**
  String helpLinkFailed(String url);

  /// Flats dialog of the full UI: the Bias box when bias is on file
  ///
  /// In en, this message translates to:
  /// **'The lights already have matching bias frames. Tick it to shoot them again.'**
  String get calibrationBiasAgain;

  /// A press in the sky page that was not carried out: the person switched between Simple Mode and the full UI before it was sent. what is the button's own English caption and the object, such as GoTo M 31, Home or Create Run M 31
  ///
  /// In en, this message translates to:
  /// **'{what} was not sent, because you switched look first.'**
  String skyNotSentLook(String what);

  /// A press in the sky page that was not carried out: the app went to another rig, or to none, before it was sent. what is the button's own English caption and the object, such as GoTo M 31, Home or Create Run M 31
  ///
  /// In en, this message translates to:
  /// **'{what} was not sent, because the rig changed first.'**
  String skyNotSentRig(String what);

  /// A press in the sky page that was not carried out: the observing site changed (an edit, another profile) before it was sent. what is the button's own English caption and the object, such as GoTo M 31 or Home
  ///
  /// In en, this message translates to:
  /// **'{what} was not sent, because the site changed first.'**
  String skyNotSentSite(String what);

  /// A press in the sky page that was not carried out: the rig did not answer within half a minute, or the device slept meanwhile. what is the button's own English caption and the object, such as GoTo M 31 or Home
  ///
  /// In en, this message translates to:
  /// **'{what} was not sent, because it waited too long for an answer.'**
  String skyNotSentLate(String what);

  /// A press in the sky page that was not carried out: the page asks the app first, and the app did not answer. what is the button's own English caption and the object, such as GoTo M 31 or Home
  ///
  /// In en, this message translates to:
  /// **'{what} was not sent, because the app did not answer.'**
  String skyNotSentNoAnswer(String what);

  /// A press in the sky page that was not carried out: the sky page failed before it was sent. what is the button's own English caption and the object, such as GoTo M 31, Home or Create Run M 31
  ///
  /// In en, this message translates to:
  /// **'{what} was not sent, because the sky had to load again.'**
  String skyNotSentPage(String what);

  /// Refusal (host-action-unavailable): a shutdown or restart of the rig's computer was asked for, and the package's helper for it is not installed there
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer cannot do that from the app: a part of its software is missing. Update the rig\'s software, or install it again.'**
  String get refusalHostActionUnavailable;

  /// Refusal (host-busy): a shutdown or restart of the rig's computer was asked for while an update installs, or a drive is formatted or checked
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer is installing an update or working on a drive. Wait until that is done, then try again.'**
  String get refusalHostBusy;

  /// Tooltip of the power button, right of the settings gear, in both looks
  ///
  /// In en, this message translates to:
  /// **'Shut down'**
  String get shutdownTip;

  /// Tooltip of the power button while no rig is connected; the button is disabled
  ///
  /// In en, this message translates to:
  /// **'Shut down: connect to a rig first'**
  String get shutdownTipNoRig;

  /// Tooltip of the power button while the rig's computer is being shut down
  ///
  /// In en, this message translates to:
  /// **'Shutting down: press to see how far it is'**
  String get shutdownTipGoing;

  /// Tooltip of the power button while the rig's computer is being restarted
  ///
  /// In en, this message translates to:
  /// **'Restarting: press to see how far it is'**
  String get shutdownTipRestarting;

  /// Title of the shutdown window before anything starts
  ///
  /// In en, this message translates to:
  /// **'Shut down the rig\'s computer'**
  String get shutdownTitle;

  /// Title of the shutdown window when the person chose Restart, before anything starts
  ///
  /// In en, this message translates to:
  /// **'Restart the rig\'s computer'**
  String get shutdownRestartTitle;

  /// Warning in the shutdown window: a plan runs, its name is not known
  ///
  /// In en, this message translates to:
  /// **'A plan is running. It stops now, and the rest of it is lost.'**
  String get shutdownPlanRuns;

  /// Warning in the shutdown window: the named plan runs
  ///
  /// In en, this message translates to:
  /// **'The plan “{name}” is running. It stops now, and the rest of it is lost.'**
  String shutdownNamedPlanRuns(String name);

  /// Warning in the shutdown window while the rig has not said whether a plan runs
  ///
  /// In en, this message translates to:
  /// **'If a plan is running, it stops now, and the rest of it is lost.'**
  String get shutdownPlanUnknown;

  /// Heads the list of steps in the shutdown window
  ///
  /// In en, this message translates to:
  /// **'This happens, in this order:'**
  String get shutdownWhatHappens;

  /// A step in the shutdown window's list
  ///
  /// In en, this message translates to:
  /// **'Guiding stops, and so does everything else on the rig.'**
  String get shutdownWillStop;

  /// A step in the shutdown window's list: the mount is left where it is
  ///
  /// In en, this message translates to:
  /// **'The mount stays where it is. Its tracking goes off.'**
  String get shutdownWillStay;

  /// A step in the shutdown window's list: the mount is sent Home
  ///
  /// In en, this message translates to:
  /// **'The mount moves to Home. Its tracking goes off.'**
  String get shutdownWillHome;

  /// A step in the shutdown window's list: the mount is parked
  ///
  /// In en, this message translates to:
  /// **'The mount moves to its park position. Its tracking goes off.'**
  String get shutdownWillPark;

  /// A step in the shutdown window's list: the mount is parked already
  ///
  /// In en, this message translates to:
  /// **'The mount is parked and stays parked.'**
  String get shutdownStaysParked;

  /// A step in the shutdown window's list: no mount is connected
  ///
  /// In en, this message translates to:
  /// **'Ara is not connected to the mount, so it cannot switch its tracking off. Check the mount yourself.'**
  String get shutdownNoMount;

  /// In the shutdown window in place of everything else: Ara lost the mount, or is still connecting to it, so no shutdown can start
  ///
  /// In en, this message translates to:
  /// **'Ara has no contact with the mount now, so it cannot see that its tracking is off. Nothing can start here until the mount is back. If the mount has no power, disconnect it in Ara first.'**
  String get shutdownMountLost;

  /// A step in the shutdown window's list: the camera's cooler is on
  ///
  /// In en, this message translates to:
  /// **'The camera warms up and its cooler goes off. This can take up to 30 minutes.'**
  String get shutdownWillWarm;

  /// A step in the shutdown window's list, for a restart: the camera's cooler is on
  ///
  /// In en, this message translates to:
  /// **'The camera is not warmed up before a restart.'**
  String get shutdownWontWarm;

  /// A step in the shutdown window's list: Ara lost the camera, or is still connecting to it
  ///
  /// In en, this message translates to:
  /// **'Ara has no contact with the camera now, so it cannot warm it up. The camera may still be cold.'**
  String get shutdownCameraLost;

  /// The last step in the shutdown window's list
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer shuts down.'**
  String get shutdownWillGoOff;

  /// The last step in the shutdown window's list, for a restart
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer restarts, and Ara connects to it again.'**
  String get shutdownWillRestart;

  /// Heads the three mount choices in the shutdown window
  ///
  /// In en, this message translates to:
  /// **'The mount'**
  String get shutdownMount;

  /// Mount choice in the shutdown window
  ///
  /// In en, this message translates to:
  /// **'Leave it where it is'**
  String get shutdownMountLeave;

  /// Mount choice in the shutdown window
  ///
  /// In en, this message translates to:
  /// **'Send it Home'**
  String get shutdownMountHome;

  /// Mount choice in the shutdown window
  ///
  /// In en, this message translates to:
  /// **'Park it'**
  String get shutdownMountPark;

  /// Note under the mount choices when Home or Park is chosen
  ///
  /// In en, this message translates to:
  /// **'The mount moves. Make sure that nothing is in its way.'**
  String get shutdownMountMoves;

  /// Under a mount choice that the connected mount does not support
  ///
  /// In en, this message translates to:
  /// **'This mount cannot do that.'**
  String get shutdownMountCannot;

  /// The button that starts the shutdown
  ///
  /// In en, this message translates to:
  /// **'Shut down'**
  String get shutdownGo;

  /// The button that starts the restart
  ///
  /// In en, this message translates to:
  /// **'Restart'**
  String get shutdownGoRestart;

  /// Turns the shutdown window into the restart window; nothing is sent
  ///
  /// In en, this message translates to:
  /// **'Restart instead'**
  String get shutdownRestartInstead;

  /// Turns the restart window back into the shutdown window; nothing is sent
  ///
  /// In en, this message translates to:
  /// **'Shut down instead'**
  String get shutdownInstead;

  /// Closes the shutdown window; what goes on goes on
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get shutdownClose;

  /// In the shutdown window until the rig has said what it can do
  ///
  /// In en, this message translates to:
  /// **'Asking the rig…'**
  String get shutdownAsking;

  /// In the shutdown window: the rig runs an older version, so nothing can be started
  ///
  /// In en, this message translates to:
  /// **'The rig\'s software is too old for this button. It would move the mount without asking you. Update the rig\'s software, then try again.'**
  String get shutdownOldRig;

  /// In the shutdown window: the rig's computer has neither helper
  ///
  /// In en, this message translates to:
  /// **'This rig\'s computer cannot be shut down from the app: a part of its software is missing. Update the rig\'s software, or install it again.'**
  String get shutdownNoHelper;

  /// Title of the shutdown window while the rig takes its steps
  ///
  /// In en, this message translates to:
  /// **'Shutting down'**
  String get shutdownGoing;

  /// Title of the shutdown window while the rig takes its steps before a restart
  ///
  /// In en, this message translates to:
  /// **'Restarting'**
  String get shutdownRestarting;

  /// Under the steps in the shutdown window
  ///
  /// In en, this message translates to:
  /// **'You may close this window. The rig goes on by itself.'**
  String get shutdownMayClose;

  /// Button while the steps run
  ///
  /// In en, this message translates to:
  /// **'Cancel the shutdown'**
  String get shutdownCancel;

  /// Button while the steps run, for a restart
  ///
  /// In en, this message translates to:
  /// **'Cancel the restart'**
  String get shutdownCancelRestart;

  /// After a press on Cancel: the rig finishes the step in hand
  ///
  /// In en, this message translates to:
  /// **'It stops after the step it is at.'**
  String get shutdownCancelling;

  /// In the shutdown window when the link is lost while the rig still takes its steps
  ///
  /// In en, this message translates to:
  /// **'Ara has no contact with the rig now. The rig goes on by itself, but Ara cannot see when it is done. Look at the rig\'s computer before you switch the power off.'**
  String get shutdownLinkLost;

  /// Step of the shutdown
  ///
  /// In en, this message translates to:
  /// **'Stop the plan'**
  String get shutdownStepPlan;

  /// Step of the shutdown
  ///
  /// In en, this message translates to:
  /// **'Stop guiding'**
  String get shutdownStepGuiding;

  /// Step of the shutdown
  ///
  /// In en, this message translates to:
  /// **'Send the mount Home'**
  String get shutdownStepHome;

  /// Step of the shutdown
  ///
  /// In en, this message translates to:
  /// **'Park the mount'**
  String get shutdownStepPark;

  /// Step of the shutdown
  ///
  /// In en, this message translates to:
  /// **'Switch tracking off'**
  String get shutdownStepTracking;

  /// Step of the shutdown
  ///
  /// In en, this message translates to:
  /// **'Disconnect the devices'**
  String get shutdownStepDevices;

  /// Step of the shutdown
  ///
  /// In en, this message translates to:
  /// **'Warm the camera'**
  String get shutdownStepWarm;

  /// Step of the shutdown
  ///
  /// In en, this message translates to:
  /// **'Disconnect the camera'**
  String get shutdownStepCamera;

  /// Step of the shutdown: the summary goes into the bell's list
  ///
  /// In en, this message translates to:
  /// **'Write a notice'**
  String get shutdownStepNotify;

  /// Step of the shutdown
  ///
  /// In en, this message translates to:
  /// **'Shut down the computer'**
  String get shutdownStepOff;

  /// Step of the restart
  ///
  /// In en, this message translates to:
  /// **'Restart the computer'**
  String get shutdownStepRestart;

  /// A step that has not begun; also read by a screen reader
  ///
  /// In en, this message translates to:
  /// **'waits'**
  String get shutdownStepWaits;

  /// The step the rig is at
  ///
  /// In en, this message translates to:
  /// **'now'**
  String get shutdownStepNow;

  /// In place of shutdownStepNow while the camera warms: the temperature of its sensor, with its unit, and the minutes that are left
  ///
  /// In en, this message translates to:
  /// **'now {temperature}, about {minutes} min'**
  String shutdownStepWarming(String temperature, int minutes);

  /// Like shutdownStepWarming, when the rig does not say how long it still takes
  ///
  /// In en, this message translates to:
  /// **'now {temperature}'**
  String shutdownStepWarmingNow(String temperature);

  /// A step that is done
  ///
  /// In en, this message translates to:
  /// **'done'**
  String get shutdownStepDone;

  /// A step with nothing to do, such as warming a camera whose cooler is off
  ///
  /// In en, this message translates to:
  /// **'not needed'**
  String get shutdownStepSkipped;

  /// A step that did not run because the shutdown ended before it
  ///
  /// In en, this message translates to:
  /// **'not done'**
  String get shutdownStepNotRun;

  /// A step that failed
  ///
  /// In en, this message translates to:
  /// **'failed'**
  String get shutdownStepFailed;

  /// Title of the shutdown window after a cancel or an Emergency Stop
  ///
  /// In en, this message translates to:
  /// **'Canceled'**
  String get shutdownCancelledTitle;

  /// In the shutdown window after a cancel or an Emergency Stop
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer stays on. The steps marked “done” are not taken back.'**
  String get shutdownCancelled;

  /// Title of the shutdown window when the rig ended the shutdown by itself
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer stays on'**
  String get shutdownStoppedTitle;

  /// Why the rig ended the shutdown
  ///
  /// In en, this message translates to:
  /// **'The mount did not get Home.'**
  String get shutdownNoHome;

  /// Why the rig ended the shutdown
  ///
  /// In en, this message translates to:
  /// **'The mount did not park.'**
  String get shutdownNoPark;

  /// Why the rig ended the shutdown
  ///
  /// In en, this message translates to:
  /// **'The mount did not confirm that its tracking is off.'**
  String get shutdownTracks;

  /// What to do after the mount kept the rig's computer on
  ///
  /// In en, this message translates to:
  /// **'Check the mount, then try again. If it has no power, disconnect it in Ara first.'**
  String get shutdownCheckMount;

  /// The shutdown ended before the warm-up, and the camera's cooler is on
  ///
  /// In en, this message translates to:
  /// **'The camera still cools.'**
  String get shutdownStillCold;

  /// The rig's computer refused to go down, a plan was started meanwhile, or a safety reaction of the rig ended the shutdown
  ///
  /// In en, this message translates to:
  /// **'Something ended it before the last step was done. The list behind the bell says why.'**
  String get shutdownHostRefused;

  /// In the shutdown window while the computer goes down
  ///
  /// In en, this message translates to:
  /// **'Do not switch the power off yet.'**
  String get shutdownDoNotCut;

  /// In the shutdown window after the last step, the rig still answers
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer is shutting down now.'**
  String get shutdownGoingDown;

  /// In the shutdown window after the link is gone, before it is safe to cut the power
  ///
  /// In en, this message translates to:
  /// **'The rig has left the network, but its computer may still be busy. Wait a minute and a half more.'**
  String get shutdownGone;

  /// Title of the shutdown window once the computer counts as halted
  ///
  /// In en, this message translates to:
  /// **'You can switch the power off'**
  String get shutdownSafeTitle;

  /// In the shutdown window once the computer counts as halted; Ara cannot see it, so it says should
  ///
  /// In en, this message translates to:
  /// **'The rig has been off the network for a minute and a half, so its computer should be off. If a light on the computer still flickers, wait until it stops.'**
  String get shutdownSafe;

  /// In the shutdown window while the rig's computer halts and after it: the warm-up of the camera failed
  ///
  /// In en, this message translates to:
  /// **'The camera did not warm up as it should. It may still be cold.'**
  String get shutdownMaybeCold;

  /// In the shutdown window while the rig restarts
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer is restarting. Ara connects to it again by itself. This takes a minute or two.'**
  String get shutdownRestartGoing;

  /// Title of the shutdown window after a restart
  ///
  /// In en, this message translates to:
  /// **'The rig is back'**
  String get shutdownBackTitle;

  /// In the shutdown window after a restart
  ///
  /// In en, this message translates to:
  /// **'Its computer has restarted, and Ara is connected to it.'**
  String get shutdownBack;

  /// Title of the shutdown window when a restart takes too long
  ///
  /// In en, this message translates to:
  /// **'The rig is not back yet'**
  String get shutdownOverdueTitle;

  /// In the shutdown window when a restart takes too long
  ///
  /// In en, this message translates to:
  /// **'It has been off the network for five minutes. Check that its computer has power and that this device is on the same network. Ara keeps trying.'**
  String get shutdownOverdue;

  /// Title of the shutdown window when the rig still answers, or is on again
  ///
  /// In en, this message translates to:
  /// **'The rig did not shut down'**
  String get shutdownNotDownTitle;

  /// Title of the shutdown window when the rig still answers after a restart
  ///
  /// In en, this message translates to:
  /// **'The rig did not restart'**
  String get shutdownNotRestartedTitle;

  /// In the shutdown window when the rig still answers
  ///
  /// In en, this message translates to:
  /// **'Its computer still answers. Do not switch the power off. Close this window and try again.'**
  String get shutdownStillUp;

  /// In the shutdown window when the rig came back although it should be off
  ///
  /// In en, this message translates to:
  /// **'It is on again. Do not switch the power off. If you switched it on yourself, all is well; if not, close this window and shut it down again.'**
  String get shutdownCameBack;

  /// In the shutdown window when a start, a cancel or a read failed. why is a whole sentence
  ///
  /// In en, this message translates to:
  /// **'That did not work: {why}'**
  String shutdownFailed(String why);

  /// Tooltip of the power button while the rig takes the steps of the end of the night and its computer stays on
  ///
  /// In en, this message translates to:
  /// **'Ending the night: press to see how far it is'**
  String get shutdownTipEnding;

  /// Title of the shutdown window when the person chose to keep the rig's computer on, before anything starts
  ///
  /// In en, this message translates to:
  /// **'End the night'**
  String get shutdownKeepOnTitle;

  /// The last step in the shutdown window's list, when the person chose to keep the computer on
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer stays on.'**
  String get shutdownWillStayOn;

  /// The button that starts the steps of the end of the night; the rig's computer stays on
  ///
  /// In en, this message translates to:
  /// **'End the night'**
  String get shutdownGoKeepOn;

  /// Turns the shutdown window into the one that leaves the rig's computer on; nothing is sent
  ///
  /// In en, this message translates to:
  /// **'Keep the computer on'**
  String get shutdownKeepOnInstead;

  /// Title of the shutdown window while the rig takes its steps and its computer stays on
  ///
  /// In en, this message translates to:
  /// **'Ending the night'**
  String get shutdownEnding;

  /// Button while the steps run, when the rig's computer stays on
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get shutdownCancelKeepOn;

  /// In the shutdown window when the link is lost while the rig still takes its steps and its computer stays on
  ///
  /// In en, this message translates to:
  /// **'Ara has no contact with the rig now. The rig goes on by itself, and its computer stays on. When Ara has contact again, this window says how it ended.'**
  String get shutdownLinkLostKeepOn;

  /// Title of the shutdown window when the rig ended the steps by itself and its computer was to stay on anyway
  ///
  /// In en, this message translates to:
  /// **'Not every step was done'**
  String get shutdownUnfinishedTitle;

  /// Title of the shutdown window when the rig restarted before Ara heard how the steps ended; its computer was to stay on
  ///
  /// In en, this message translates to:
  /// **'The rig started again'**
  String get shutdownAnewTitle;

  /// Under shutdownAnewTitle
  ///
  /// In en, this message translates to:
  /// **'Ara cannot see whether every step was done. Check the mount and the camera.'**
  String get shutdownAnew;

  /// Title of the shutdown window when every step ran and the rig's computer stays on, as chosen
  ///
  /// In en, this message translates to:
  /// **'The rig is done for the night'**
  String get shutdownDoneTitle;

  /// Under shutdownDoneTitle. Ara's power button is the one in the app that opens this window, not one on the computer
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer is still on. Before you cut its power, shut it down with Ara\'s power button.'**
  String get shutdownDone;

  /// Under shutdownDoneTitle, in place of shutdownDone, on a rig whose computer cannot be shut down from the app
  ///
  /// In en, this message translates to:
  /// **'The rig\'s computer is still on, and Ara cannot shut it down: a part of its software is missing. Do not cut its power while it runs. Update the rig\'s software, or install it again. Then you can shut the computer down with Ara\'s power button.'**
  String get shutdownDoneNoHelper;

  /// Reminder in the shutdown window when the rig is done, or the power may go
  ///
  /// In en, this message translates to:
  /// **'Put the cover on the telescope and switch the mount off.'**
  String get shutdownCover;

  /// Both looks: the rig tries this device again by itself until it answers, usually after its computer started. device is the device's type
  ///
  /// In en, this message translates to:
  /// **'{device, select, camera{Waiting for the camera} mount{Waiting for the mount} guider{Waiting for the guider} focuser{Waiting for the focuser} filterWheel{Waiting for the filter wheel} rotator{Waiting for the rotator} flatPanel{Waiting for the flat panel} dome{Waiting for the dome} weather{Waiting for the weather station} safetyMonitor{Waiting for the safety monitor} switchDevice{Waiting for the switch box} other{Waiting for the device}}'**
  String equipmentWaiting(String device);

  /// Both looks, under equipmentWaiting in the device's window or panel
  ///
  /// In en, this message translates to:
  /// **'It has not answered yet. Ara keeps trying and connects it by itself.'**
  String get equipmentWaitingDetail;

  /// Standard: the state pill beside a device's name while the rig waits for it
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get equipmentWaitingChip;

  /// Both looks: button that ends the wait for a device that does not answer; it then reads Not connected
  ///
  /// In en, this message translates to:
  /// **'Stop waiting'**
  String get equipmentStopWaiting;

  /// In the shutdown window in place of everything else: the mount has not answered since the rig's computer started, so no shutdown can start. The quoted words are equipmentStopWaiting
  ///
  /// In en, this message translates to:
  /// **'Ara is still waiting for the mount, so it cannot see that its tracking is off. Nothing can start here until the mount answers. If it will not answer, press “Stop waiting” at the mount in Settings first.'**
  String get shutdownMountWaiting;

  /// Simple Mode, beside the last frame's numbers (Info): plate-solves the frame on screen
  ///
  /// In en, this message translates to:
  /// **'Solve frame'**
  String get solveFrameButton;

  /// Simple Mode Solve frame button once a solve came back
  ///
  /// In en, this message translates to:
  /// **'Solve again'**
  String get solveFrameAgain;

  /// Simple Mode Solve frame: while the rig solves the frame
  ///
  /// In en, this message translates to:
  /// **'Solving…'**
  String get solveFrameSolving;

  /// Simple Mode Solve frame: the solve worked (no time known)
  ///
  /// In en, this message translates to:
  /// **'Solved'**
  String get solveFrameSolved;

  /// Simple Mode Solve frame: the solve worked, and how long it took. seconds has one decimal
  ///
  /// In en, this message translates to:
  /// **'Solved in {seconds} s'**
  String solveFrameSolvedIn(String seconds);

  /// Simple Mode Solve frame: the camera's angle on the sky
  ///
  /// In en, this message translates to:
  /// **'Angle'**
  String get solveFrameAngle;

  /// Simple Mode Solve frame: arc-seconds per pixel
  ///
  /// In en, this message translates to:
  /// **'Scale'**
  String get solveFrameScale;

  /// Simple Mode Solve frame: how far the solved centre is from the plan's target ("2.1′ from M 42, the plan's target.")
  ///
  /// In en, this message translates to:
  /// **'{separation} from {target}, the plan\'s target.'**
  String solveFrameFromTarget(String separation, String target);

  /// Simple Mode Solve frame: the solver ran but found no solution
  ///
  /// In en, this message translates to:
  /// **'No solution: too few stars or the wrong part of the sky. Try a longer exposure.'**
  String get solveFrameNoSolution;

  /// Simple Mode Solve frame pressed with no frame (or no rig) to solve
  ///
  /// In en, this message translates to:
  /// **'Take a frame first, then solve it.'**
  String get solveFrameNoFrame;

  /// Simple Mode on a phone: heading of the card with the last frame's numbers and Solve frame
  ///
  /// In en, this message translates to:
  /// **'LAST FRAME'**
  String get solveFrameLastFrame;

  /// Standard, Imaging tab, the Solve panel
  ///
  /// In en, this message translates to:
  /// **'Solving with ASTAP…'**
  String get solvePanelSolving;

  /// Standard, Imaging tab, the Solve panel: a frame is there, not solved yet
  ///
  /// In en, this message translates to:
  /// **'Solve the captured frame for its sky coordinates.'**
  String get solvePanelReady;

  /// Standard, Imaging tab, the Solve panel: no frame yet
  ///
  /// In en, this message translates to:
  /// **'Capture a frame, then solve it.'**
  String get solvePanelNoFrame;

  /// Standard, Imaging tab, the Solve panel
  ///
  /// In en, this message translates to:
  /// **'No solution — too few stars or wrong field. Try a longer exposure.'**
  String get solvePanelNoSolution;

  /// Standard, Imaging tab, the Solve panel: where the frame points, one line
  ///
  /// In en, this message translates to:
  /// **'RA {ra} Dec {dec} Rot {angle} Scale {scale}'**
  String solvePanelResult(String ra, String dec, String angle, String scale);

  /// Simple Mode: screen-reader name of the Guider strip along the bottom; a tap opens the bigger guiding graph
  ///
  /// In en, this message translates to:
  /// **'Guiding graph'**
  String get guideGraphOpen;

  /// Simple Mode guiding graph: RMS error in right ascension
  ///
  /// In en, this message translates to:
  /// **'RMS RA'**
  String get guideGraphRmsRa;

  /// Simple Mode guiding graph: RMS error in declination
  ///
  /// In en, this message translates to:
  /// **'RMS Dec'**
  String get guideGraphRmsDec;

  /// Simple Mode guiding graph: largest error in right ascension
  ///
  /// In en, this message translates to:
  /// **'Peak RA'**
  String get guideGraphPeakRa;

  /// Simple Mode guiding graph: largest error in declination
  ///
  /// In en, this message translates to:
  /// **'Peak Dec'**
  String get guideGraphPeakDec;

  /// Simple Mode guiding graph: frames counted in the figures, of the frames kept
  ///
  /// In en, this message translates to:
  /// **'{shown} of {total} frames'**
  String guideGraphFramesShown(int shown, int total);

  /// Simple Mode guiding graph: how many guide frames the graph shows (50, 100, 200)
  ///
  /// In en, this message translates to:
  /// **'Frames shown'**
  String get guideGraphShow;

  /// Simple Mode guiding graph: the graph's vertical range (Auto, ±1″, ±2″, ±4″)
  ///
  /// In en, this message translates to:
  /// **'Height'**
  String get guideGraphHeight;

  /// Simple Mode guiding graph: arc-seconds or pixels
  ///
  /// In en, this message translates to:
  /// **'Units'**
  String get guideGraphUnits;

  /// Simple Mode guiding graph: units choice, arc-seconds
  ///
  /// In en, this message translates to:
  /// **'Arc-sec'**
  String get guideGraphArcsec;

  /// Simple Mode guiding graph: units choice, pixels
  ///
  /// In en, this message translates to:
  /// **'Pixels'**
  String get guideGraphPixels;

  /// Simple Mode guiding graph: show the guide pulses as bars
  ///
  /// In en, this message translates to:
  /// **'Corrections'**
  String get guideGraphCorrections;

  /// Simple Mode guiding graph: empty the graph (also ends a log replay)
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get guideGraphClear;

  /// Simple Mode guiding graph: play a saved PHD2 guide log through the graph (desktop only)
  ///
  /// In en, this message translates to:
  /// **'Load log…'**
  String get guideGraphLoadLog;

  /// Simple Mode: under planNotPolarAligned in the question asked when the plan starts and polar alignment is not done tonight
  ///
  /// In en, this message translates to:
  /// **'On a mount you set up tonight, pointing and long frames suffer without it. If the mount is already aligned, on a permanent pier, just start.'**
  String get planNotPolarAlignedDetail;

  /// Simple Mode: answer to the not-polar-aligned question; opens Polar align
  ///
  /// In en, this message translates to:
  /// **'Polar align first'**
  String get planPolarAlignFirst;

  /// Simple Mode: answer to the not-polar-aligned question; starts the plan
  ///
  /// In en, this message translates to:
  /// **'Start anyway'**
  String get planStartAnyway;

  /// Simple Mode Plan sheet: button under Tonight's best, and the title of what it opens: plan the hours you can image across the best targets
  ///
  /// In en, this message translates to:
  /// **'Plan my night'**
  String get planMyNight;

  /// Simple Mode Plan my night: under its title
  ///
  /// In en, this message translates to:
  /// **'Pick the hours you can image. Ara shares them between the best targets for your gear.'**
  String get nightPlanIntro;

  /// Simple Mode Plan my night: when the window starts; a tap folds out a time wheel
  ///
  /// In en, this message translates to:
  /// **'From {time}'**
  String nightPlanFrom(String time);

  /// Simple Mode Plan my night: when the window ends; a tap folds out a time wheel
  ///
  /// In en, this message translates to:
  /// **'To {time}'**
  String nightPlanTo(String time);

  /// Simple Mode Plan my night: how many targets to share the window between (1 to 4)
  ///
  /// In en, this message translates to:
  /// **'Targets'**
  String get nightPlanTargets;

  /// Simple Mode Plan my night: while Ara works out the suggestion
  ///
  /// In en, this message translates to:
  /// **'Planning…'**
  String get nightPlanPlanning;

  /// Simple Mode Plan my night: heading over the suggested time slots
  ///
  /// In en, this message translates to:
  /// **'ARA SUGGESTS'**
  String get nightPlanSuggests;

  /// Simple Mode Plan my night: frames and sub length of a slot ("30 × 5 min")
  ///
  /// In en, this message translates to:
  /// **'{count} × {sub}'**
  String nightPlanFrames(int count, String sub);

  /// Simple Mode Plan my night: adds the suggested targets to Simple's plan
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Add it to the plan} =2{Add both to the plan} other{Add all {count} to the plan}}'**
  String nightPlanAdd(int count);

  /// Simple Mode Plan my night: while the targets are added to the plan
  ///
  /// In en, this message translates to:
  /// **'Adding…'**
  String get nightPlanAdding;

  /// Simple Mode, the sky's object card: moves the mount to the picked object after one question (ADR 0027 gap 8)
  ///
  /// In en, this message translates to:
  /// **'Go to'**
  String get skyGoTo;

  /// Simple Mode, Go to's question: how far the mount turns, when its place is known
  ///
  /// In en, this message translates to:
  /// **'The mount turns about {degrees}° and tracks {name} when it gets there. Nothing is taken or saved.'**
  String skyGoToTurns(int degrees, String name);

  /// Simple Mode, Go to's question when the mount's place is not known
  ///
  /// In en, this message translates to:
  /// **'The mount tracks {name} when it gets there. Nothing is taken or saved.'**
  String skyGoToTracks(String name);

  /// Simple Mode, Go to's question while a plan runs on the rig: the same rule as the full UI's Slew anyway
  ///
  /// In en, this message translates to:
  /// **'A plan is running. Moving the mount stops guiding and pauses the plan until you resume it.'**
  String get skyGoToPlanPauses;

  /// Simple Mode, Go to's question: the button that sends the mount
  ///
  /// In en, this message translates to:
  /// **'Move the mount'**
  String get skyGoToMove;

  /// Simple Mode, the progress card while the mount moves to the picked object
  ///
  /// In en, this message translates to:
  /// **'Going to {name}'**
  String skyGoToGoing(String name);

  /// Simple Mode, Go to's progress card: how far the mount still has to turn
  ///
  /// In en, this message translates to:
  /// **'{degrees}° to go'**
  String skyGoToLeft(int degrees);

  /// Simple Mode, Go to's progress card
  ///
  /// In en, this message translates to:
  /// **'It tracks {name} when it gets there.'**
  String skyGoToTracksThere(String name);

  /// Simple Mode, Go to's progress card: stops the mount, as the big STOP does
  ///
  /// In en, this message translates to:
  /// **'Stop the mount'**
  String get skyGoToStop;

  /// Simple Mode, Go to refused: the object never rises at the site
  ///
  /// In en, this message translates to:
  /// **'{name} never rises above your horizon here.'**
  String skyGoToNeverRises(String name);

  /// Simple Mode, Go to refused: the object is below the horizon now, whatever hour the map shows
  ///
  /// In en, this message translates to:
  /// **'{name} is below your horizon now.'**
  String skyGoToBelowHorizon(String name);

  /// Simple Mode, Go to refused: another mount command is still in flight
  ///
  /// In en, this message translates to:
  /// **'The mount is busy with another move. Try again when it has stopped.'**
  String get skyGoToBusy;

  /// Simple Mode, a result pill: Go to has brought the mount to the object
  ///
  /// In en, this message translates to:
  /// **'The mount is at {name}.'**
  String skyGoToArrived(String name);

  /// Simple Mode, a result pill: the Framing card's Add panels to the plan worked
  ///
  /// In en, this message translates to:
  /// **'{count} panels of {name} are in the plan.'**
  String skyMosaicAdded(int count, String name);

  /// Simple Mode, what was pressed when a mosaic's panels did not reach the plan (the look or rig changed): the button's short name
  ///
  /// In en, this message translates to:
  /// **'Add panels'**
  String get skyMosaicAddPanels;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Guiding'**
  String get gsTitle;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Get guiding ready'**
  String get gsCardTitle;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Gets guiding ready for the whole night: one calibration that every target reuses, and settings Ara works out itself. About 21 minutes on a first night, 3 after.'**
  String get gsIntro;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Once a night, after Polar align. Every target tonight uses this calibration.'**
  String get gsCardIntro;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Move to the tuning spot'**
  String get gsPart1;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Near the meridian: Dec {dec}, {alt} up.'**
  String gsPart1What(String dec, String alt);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Calibrate'**
  String get gsPart2;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Every night. About 2 minutes.'**
  String get gsPart2What;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Every night. About 2 minutes. Last: {date}, at Dec {dec}.'**
  String gsPart2Last(String date, String dec);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Guiding Assistant'**
  String get gsPart3;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Not run yet for this rig, so it runs tonight. Measures drift for 10 minutes, then backlash, and sets guiding up from what it finds. About 12 minutes.'**
  String get gsPart3Needed;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Last run {date}. Skipped tonight, as nothing on the rig changed.'**
  String gsPart3Skipped(String date);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get gsStart;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Running…'**
  String get gsRunning;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get gsStop;

  /// Checklist Guiding step: opens the guide camera window, as Live's guide camera button does
  ///
  /// In en, this message translates to:
  /// **'Guide camera…'**
  String get gsGuideCamera;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Move the mount to the tuning spot? It is near the meridian, high in the {side, select, north{north} other{south}}: Dec {dec}, {alt} up. Guiding is off while it moves.'**
  String gsAsk(String side, String dec, String alt);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Move the mount'**
  String get gsMoveTheMount;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Moving to the tuning spot…'**
  String get gsMoving;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Moved to the tuning spot'**
  String get gsMoved;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Dec {dec}, {alt} up, near the meridian'**
  String gsMovedAt(String dec, String alt);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Calibrating… about 2 minutes'**
  String get gsCalibrating;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Calibrated'**
  String get gsCalibrated;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Calibrated at Dec {dec}'**
  String gsCalibratedAt(String dec);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Measuring drift… {left} left'**
  String gsMeasuring(String left);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Measuring drift…'**
  String get gsMeasuringStart;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Then it checks backlash, which nudges the mount north and back a little.'**
  String get gsBacklashNext;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Checking backlash…'**
  String get gsMeasuringBacklash;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Guiding ready for tonight'**
  String get gsReadyTitle;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Calibrated at {time} at Dec {dec}. Every target tonight uses it.'**
  String gsReadyCalibrated(String time, String dec);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Guiding Assistant: last run {date}. Skipped tonight, as nothing on the rig changed.'**
  String gsReadyAssistantSkipped(String date);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Guiding Assistant: run tonight.'**
  String get gsReadyAssistantTonight;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Then start your plan or pick a target.'**
  String get gsThen;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Calibrate again'**
  String get gsCalibrateAgain;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Run assistant'**
  String get gsRunAssistant;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Stopped. The mount stays where it is.'**
  String get gsStopped;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Did not finish: {reason}'**
  String gsFailed(String reason);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Connect the guider first.'**
  String get gsConnectGuider;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Part {part} of 3: running'**
  String gsRowRunning(int part);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Ready for tonight'**
  String get gsRowReady;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Calibrate and tune once tonight'**
  String get gsRowNotReady;

  /// Guiding Assistant suggestion or Dec mode hint
  ///
  /// In en, this message translates to:
  /// **'Dither'**
  String get guideSuggestDither;

  /// Guiding Assistant suggestion or Dec mode hint
  ///
  /// In en, this message translates to:
  /// **'RA only'**
  String get guideDitherRaOnly;

  /// Guiding Assistant suggestion or Dec mode hint
  ///
  /// In en, this message translates to:
  /// **'With one-way Dec, dithering in RA only is recommended. Leave it off if your camera has strong fixed-pattern noise.'**
  String get guideDecOneWayDitherHint;

  /// Simple Guide panel: guiding numbers are set by Ara, not by sliders
  ///
  /// In en, this message translates to:
  /// **'Ara sets guiding itself in the Guiding step.'**
  String get simpleGuideSetsItself;

  /// Simple Guide panel: link to Standard's guider settings page
  ///
  /// In en, this message translates to:
  /// **'Expert settings'**
  String get simpleGuideExpertSettings;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Guiding tuned for this rig: {items}.'**
  String stepTuned(String items);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Guiding Assistant done: nothing needed changing.'**
  String get stepTunedNothing;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'{seconds} s exposures'**
  String stepExposure(String seconds);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Dec north only'**
  String get stepDecNorth;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Dec south only'**
  String get stepDecSouth;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Dec both ways'**
  String get stepDecBoth;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Dec guiding off'**
  String get stepDecOff;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'backlash {ms} ms'**
  String stepBacklash(String ms);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'backlash compensation off'**
  String get stepBacklashOff;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'dither in RA only'**
  String get stepDitherRaOnly;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'dither in RA and Dec'**
  String get stepDitherBothAxes;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Put back the guider settings from before.'**
  String get stepUndone;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get stepUndo;

  /// Standard, Sequence tab, screen reader: state of the row of the plan that runs now, spoken after its name
  ///
  /// In en, this message translates to:
  /// **'running'**
  String get sequencerRowRunning;

  /// Standard, Sequence tab, screen reader: state of the row at which the plan is paused, spoken after its name
  ///
  /// In en, this message translates to:
  /// **'paused'**
  String get sequencerRowPaused;

  /// Standard, Sequence tab, screen reader: state of a row of the plan that is done, spoken after its name
  ///
  /// In en, this message translates to:
  /// **'done'**
  String get sequencerRowDone;

  /// Standard, Run tab: message after Delete, with an Undo button; label is the name of the item
  ///
  /// In en, this message translates to:
  /// **'Deleted {label}'**
  String sequencerDeleted(String label);

  /// Editing a plan that runs, Standard, Run tab: the item, or the place for it, is not after the current one
  ///
  /// In en, this message translates to:
  /// **'Items at or before the running one are locked while it runs.'**
  String get liveEditLocked;

  /// Editing a plan that runs, Standard, Run tab: the change went to the rig
  ///
  /// In en, this message translates to:
  /// **'Saved. Frames that start now use the new settings.'**
  String get liveEditSaved;

  /// Editing a plan that runs, Standard, Run tab: keys is one or more names of settings, as the plan file has them
  ///
  /// In en, this message translates to:
  /// **'The plan changed on the rig and an item you edited is gone, so your change to {keys} was not kept.'**
  String liveEditItemGone(String keys);

  /// Editing a plan that runs, Standard, Run tab: a second change too soon
  ///
  /// In en, this message translates to:
  /// **'Hold on — the previous change is still being applied.'**
  String get liveEditBusy;

  /// Editing a plan that runs, Standard, Run tab: key is the name of a setting, as the plan file has it
  ///
  /// In en, this message translates to:
  /// **'{key} can\'t be changed while the run is going. Stop the run to change it.'**
  String liveEditFixedValue(String key);

  /// Editing a plan that runs, Standard, Run tab: edits from before the run started
  ///
  /// In en, this message translates to:
  /// **'Your unsaved changes add, remove or move items, and the running plan can\'t take them. Undo them, then try again.'**
  String get liveEditUnsavedLayout;

  /// Editing a plan that runs, Standard, Run tab: a change of the structure is refused
  ///
  /// In en, this message translates to:
  /// **'While the run is going you can change settings and add, remove or reorder upcoming items. Adding or removing a loop rule or trigger needs the run to finish.'**
  String get liveEditStructure;

  /// Editing a plan that runs, Standard, Run tab: the place for a new item is in the past
  ///
  /// In en, this message translates to:
  /// **'That spot has already run — add after the current item.'**
  String get liveEditSpotPassed;

  /// Editing a plan that runs, Standard, Run tab: the item cannot be removed. Skip is the name of the button on the screen, in English
  ///
  /// In en, this message translates to:
  /// **'That item has already started — use Skip to drop the current one, or wait for it to finish.'**
  String get liveEditItemStarted;

  /// Editing a plan that runs, Standard, Run tab: an item was dragged to another group
  ///
  /// In en, this message translates to:
  /// **'While running, items can be reordered within their group — moving into a different group needs the run to finish.'**
  String get liveEditOtherGroup;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get stepDetails;

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'The mount\'s guide rate was {rate}× sidereal, so Ara set it to 0.5× before calibrating.'**
  String stepCheckGuideRateSet(String rate);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'The mount\'s guide rate is {rate}× sidereal. Set it between 0.5× and 1× on the mount\'s hand controller or app, then press Calibrate again.'**
  String stepCheckGuideRate(String rate);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'The guide camera now bins {bin}×{bin}: its pixels are finer than guiding needs.'**
  String stepCheckBinningSet(String bin);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Binning the guide camera {bin}×{bin} would suit this rig. Take guide darks at {bin}×{bin} first.'**
  String stepCheckBinningNoDarks(String bin);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Calibration step set to {ms} ms, for about 12 steps each way.'**
  String stepCheckCalStepSet(String ms);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Calibration took only {steps} steps each way; 8 to 14 is best. Use a shorter calibration step.'**
  String stepCheckCalFew(String steps);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Calibration took {steps} steps each way; 8 to 14 is best. Use a longer calibration step.'**
  String stepCheckCalMany(String steps);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'About {ms} ms suits this mount.'**
  String stepCheckCalStep(String ms);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'The guide star is faint (SNR {snr}; 10 or more is best). Try a longer guide exposure or a brighter star.'**
  String stepCheckSnr(String snr);

  /// Checklist Guiding step: what it set on its own, and what it found
  ///
  /// In en, this message translates to:
  /// **'Turn off the mount\'s own backlash compensation; the guider handles it.'**
  String get stepTipMountBacklash;

  /// Polar align setting: the total RA turn across the measurement
  ///
  /// In en, this message translates to:
  /// **'Measurement spread (°, 20 to 90)'**
  String get paKnobSpread;

  /// Polar align setting hint
  ///
  /// In en, this message translates to:
  /// **'Wider measures the axis more accurately; this is all the turns together'**
  String get paKnobSpreadHint;

  /// Polar align Advanced row summary when collapsed
  ///
  /// In en, this message translates to:
  /// **'{spread}° spread · {exposure} s'**
  String paAdvancedSummary(String spread, String exposure);

  /// Polar align: the quiet line under Start, with the profile's measurement spread in whole degrees
  ///
  /// In en, this message translates to:
  /// **'The mount turns {spread}° in all from Home, in two halves, and measures its axis.'**
  String paStartHint(String spread);

  /// Polar align: an error the rig gave no uncertainty for, so it is not shown as exact
  ///
  /// In en, this message translates to:
  /// **'{value} (accuracy unknown)'**
  String paAccuracyUnknown(String value);

  /// Polar align: short note under a number with no uncertainty
  ///
  /// In en, this message translates to:
  /// **'accuracy unknown'**
  String get paAccuracyUnknownShort;

  /// Polar align live readout: the smoothed readings agree and the knobs are still
  ///
  /// In en, this message translates to:
  /// **'Steady'**
  String get paSteady;

  /// Polar align live readout: the readings still move (knob just turned, or seeing)
  ///
  /// In en, this message translates to:
  /// **'Settling…'**
  String get paSettling;

  /// Polar align live readout: no smoothed reading yet
  ///
  /// In en, this message translates to:
  /// **'Waiting for readings…'**
  String get paReading;

  /// Polar align live readout in Single: the rig waits for the user. Take frame is the button polarTakeFrame
  ///
  /// In en, this message translates to:
  /// **'Turn a knob, then tap Take frame'**
  String get paSingleHint;

  /// Polar align in Single, after the Polar Aligner's motors turned: the rig waits for a tap. Take frame is the button polarTakeFrame
  ///
  /// In en, this message translates to:
  /// **'Tap Take frame to measure again'**
  String get paSingleTapHint;

  /// Polar align with the main camera: where the guide camera's live picture would be
  ///
  /// In en, this message translates to:
  /// **'No preview with the main camera'**
  String get paNoPreview;

  /// Polar align: the rig measured with a smaller spread than the setting, for safety
  ///
  /// In en, this message translates to:
  /// **'Turned {used}° in all, not the {setting}° set: a wider turn could lift the counterweight above level.'**
  String paSpreadCut(String used, String setting);

  /// Polar align: button that repeats the verify measurement to show the real precision
  ///
  /// In en, this message translates to:
  /// **'Measure precision'**
  String get paPrecisionMeasure;

  /// Polar align: tooltip of Measure precision
  ///
  /// In en, this message translates to:
  /// **'Measures the alignment again three times from Home without adjusting, to show how far the results really spread.'**
  String get paPrecisionMeasureHint;

  /// Polar align: the verb in "Couldn't …" when Measure precision fails
  ///
  /// In en, this message translates to:
  /// **'measure precision'**
  String get paActionPrecision;

  /// Polar align: which repeat measurement is being taken
  ///
  /// In en, this message translates to:
  /// **'Measuring precision: {current} of {count}'**
  String paPrecisionMeasuring(int current, int count);

  /// Polar align: heading of the repeat-test result
  ///
  /// In en, this message translates to:
  /// **'Repeat test'**
  String get paPrecisionTitle;

  /// Polar align repeat test: the real spread next to the stated uncertainty
  ///
  /// In en, this message translates to:
  /// **'The results spread ± {spread}; each measurement said ± {stated}.'**
  String paPrecisionResult(String spread, String stated);

  /// Polar align repeat test: the real spread, with no stated uncertainty to compare
  ///
  /// In en, this message translates to:
  /// **'The results spread ± {spread}.'**
  String paPrecisionResultNoStated(String spread);

  /// Polar align repeat test: the average error with the spread
  ///
  /// In en, this message translates to:
  /// **'Average error {value}'**
  String paPrecisionMean(String value);

  /// Polar align repeat test: the spread is within what each measurement claimed
  ///
  /// In en, this message translates to:
  /// **'Each measurement\'s ± was honest.'**
  String get paPrecisionHonest;

  /// Polar align repeat test: the real spread is larger than the stated uncertainty
  ///
  /// In en, this message translates to:
  /// **'The results scatter more than each measurement said: trust the spread, not the single ±.'**
  String get paPrecisionOverclaimed;

  /// Polar align repeat test (#2519): the camera moved in its mounting while the mount turned; replaces the line on whether each measurement's uncertainty was honest
  ///
  /// In en, this message translates to:
  /// **'The guide scope or the camera moved the same way each time, so results that agree do not prove that they are right.'**
  String get paPrecisionCameraMoves;

  /// Polar align: the previous repeat test, for before/after comparison
  ///
  /// In en, this message translates to:
  /// **'Earlier test ({date}): spread ± {spread}, average {mean}.'**
  String paPrecisionPrevious(String date, String spread, String mean);

  /// Polar align: the previous repeat test without a spread
  ///
  /// In en, this message translates to:
  /// **'Earlier test ({date}): average {mean}.'**
  String paPrecisionPreviousNoSpread(String date, String mean);

  /// Polar align: the polar error measured from unguided drift in the Guiding step
  ///
  /// In en, this message translates to:
  /// **'Guiding drift (10-minute test): about {value} ± {sigma} (rough)'**
  String paDriftAbout(String value, String sigma);

  /// Polar align: the drift polar error with no uncertainty
  ///
  /// In en, this message translates to:
  /// **'Guiding drift (10-minute test): about {value} (rough)'**
  String paDriftAboutRough(String value);

  /// Polar align: the drift polar error when the guider can only give a lower bound
  ///
  /// In en, this message translates to:
  /// **'Guiding drift (10-minute test): at least {value}'**
  String paDriftAtLeast(String value);

  /// Polar align: drift and Polar Align agree
  ///
  /// In en, this message translates to:
  /// **'It agrees with Polar Align.'**
  String get paDriftAgrees;

  /// Polar align: the drift result is higher than Polar Align's. Stands under the line with the drift's own number
  ///
  /// In en, this message translates to:
  /// **'That is much more than the {align} of Polar Align, so the mount may be further off the pole than Polar Align says. Check that the guide scope, the camera and their cables are tight, then run Polar Align again.'**
  String paDriftHigher(String align);

  /// Polar align: paDriftHigher when Polar Align's own number is not known
  ///
  /// In en, this message translates to:
  /// **'That is much more than Polar Align says. Check that the guide scope, the camera and their cables are tight, then run Polar Align again.'**
  String get paDriftHigherNoAlign;

  /// Polar align: the drift result is lower than Polar Align's
  ///
  /// In en, this message translates to:
  /// **'Drift reads less than Polar Align. A drift test sees only part of the error where the mount pointed; Polar Align\'s check measures the whole axis.'**
  String get paDriftLower;

  /// Polar align: the drift result describes an older alignment
  ///
  /// In en, this message translates to:
  /// **'Measured before this alignment: run the Guiding step\'s assistant again to check it.'**
  String get paDriftOlder;

  /// The dither size in other units under the main-camera pixels field; arcsec and guidePx are numbers
  ///
  /// In en, this message translates to:
  /// **'= {arcsec}″ on the sky, {guidePx} guide-camera px'**
  String unitsDitherHint(String arcsec, String guidePx);

  /// The settle tolerance in guide-camera pixels under the arc-seconds field
  ///
  /// In en, this message translates to:
  /// **'= {guidePx} guide-camera px'**
  String unitsSettleHint(String guidePx);

  /// Shown under the dither and settle fields while an image scale is unknown
  ///
  /// In en, this message translates to:
  /// **'Enter the main and guide optics to see this in guide-camera pixels'**
  String get unitsNeedOptics;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Guiding'**
  String get frameGuidingTitle;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Guiding {total}″ (RA {ra}″, Dec {dec}″), peak {peak}″'**
  String frameGuidingRms(String total, String ra, String dec, String peak);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Nothing was guided during this frame'**
  String get frameGuidingNone;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Stars stretched along RA: RA guiding {rms}″ during this frame'**
  String frameStretchRa(String rms);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Stars stretched along Dec: Dec guiding {rms}″ during this frame'**
  String frameStretchDec(String rms);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Stars stretched between RA and Dec: guiding {rms}″ during this frame'**
  String frameStretchBetween(String rms);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Stars stretched at {angle}° in the picture (no plate solve yet to tell RA from Dec)'**
  String frameStretchPicture(String angle);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Guiding far worse than tonight\'s usual {median}″'**
  String frameGuidingHigh(String median);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Stars far more stretched than tonight\'s usual'**
  String get frameStretchHigh;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Started before guiding settled'**
  String get frameStartedUnsettled;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Guiding tonight'**
  String get frameNightTitle;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Ara tunes guiding is off.'**
  String get frameNightTuningOff;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Ara has not changed guiding tonight.'**
  String get frameNightNoChanges;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'RA'**
  String get frameNightAxisRa;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'Dec'**
  String get frameNightAxisDec;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'{axis} correction raised to {pct}%'**
  String frameNightRaised(String axis, String pct);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'{axis} correction lowered to {pct}%'**
  String frameNightLowered(String axis, String pct);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'guide exposure changed to {sec} s'**
  String frameNightExposure(String sec);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'{time} guiding: {change}{outcome}'**
  String frameNightLine(String time, String change, String outcome);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **', stars rounder after'**
  String get frameNightRounder;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **', guiding better after'**
  String get frameNightBetter;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **', no worse after'**
  String get frameNightNoWorse;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **', put back: frames got worse'**
  String get frameNightReverted;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **', checking the next frames'**
  String get frameNightChecking;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'No frame stood out tonight.'**
  String get frameNightNoneFlagged;

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'{count} of {total} frames stood out'**
  String frameNightFlaggedCount(String count, String total);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'{time} {target}: {reason}'**
  String frameNightFlaggedLine(String time, String target, String reason);

  /// Per-frame guiding grade or tonight's guiding record
  ///
  /// In en, this message translates to:
  /// **'No guided frames tonight yet.'**
  String get frameNightNoFrames;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Guide darks'**
  String get darksTitle;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Guide darks: none yet'**
  String get darksLineNone;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Guide darks: {binnings}, {range}, built {date}'**
  String darksLine(String binnings, String range, String date);

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'{first} and {second}'**
  String darksTwoBinnings(String first, String second);

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'about {n} min'**
  String darksMinutes(int n);

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'{n} s'**
  String darksSeconds(int n);

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Ara takes darks for {binnings}, {range}, so guide frames match what it guides with. It takes {time}.'**
  String darksIntro(String binnings, String range, String time);

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Ara closes the cover for this, and leaves it as it was after.'**
  String get darksCoverAuto;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Ara asks you to cap the guide scope first.'**
  String get darksCapNote;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Put the cap on the guide scope, then press Continue.'**
  String get darksCapAsk;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Build guide darks'**
  String get darksBuild;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get darksContinue;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get darksStop;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get darksLater;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get darksClose;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get darksTryAgain;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Closing the cover…'**
  String get darksClosingCover;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Checking that no light gets in…'**
  String get darksChecking;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Opening the cover…'**
  String get darksOpeningCover;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Taking darks ({what})…'**
  String darksBuilding(String what);

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'{time} left'**
  String darksTimeLeft(String time);

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Guide darks are ready.'**
  String get darksDone;

  /// The cap on the guide scope after the guide darks (#2438)
  ///
  /// In en, this message translates to:
  /// **'Take the cap off the guide scope.'**
  String get capTakeOff;

  /// The cap on the guide scope after the guide darks (#2438)
  ///
  /// In en, this message translates to:
  /// **'Is the cap still on the guide scope? The guide camera sees only black.'**
  String get capStillOn;

  /// The cap on the guide scope after the guide darks (#2438)
  ///
  /// In en, this message translates to:
  /// **'Is the cap still on?'**
  String get capStillOnShort;

  /// The cap on the guide scope after the guide darks (#2438)
  ///
  /// In en, this message translates to:
  /// **'The guide camera sees only black. Take the cap off the guide scope.'**
  String get capStillOnDetail;

  /// The cap on the guide scope after the guide darks (#2438)
  ///
  /// In en, this message translates to:
  /// **'The cap is off'**
  String get capIsOff;

  /// The cap on the guide scope after the guide darks (#2438)
  ///
  /// In en, this message translates to:
  /// **'The guider said: {words}'**
  String capGuiderSaid(String words);

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Stopped. No new guide darks were kept.'**
  String get darksStopped;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Guide darks are missing for what Ara may guide with.'**
  String get darksMissingLine;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Not built yet. Cap the guide scope and build them.'**
  String get darksRigSetupMissing;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Build guide darks now'**
  String get darksWizardToggle;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'After Save, Ara asks you to cap the guide scope (or closes its cover), then takes darks for every binning it may guide with. You can skip it.'**
  String get darksWizardToggleHint;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Guide darks were not built. Connect the guider, then build them from Rig setup or the Guiding step.'**
  String get darksWizardNotStarted;

  /// Guide darks (guide camera dark frames per binning)
  ///
  /// In en, this message translates to:
  /// **'Your profile is saved and active. Now the guide darks: once started, they finish on the server even if you leave.'**
  String get darksWizardDoneBody;

  /// Guide darks: the button on the quiet line that says what a build covers: opens the exposure and binning choices
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get darksChange;

  /// Guide darks: the shortest guide exposure a build takes darks for
  ///
  /// In en, this message translates to:
  /// **'Shortest exposure'**
  String get darksShortest;

  /// Guide darks: the longest guide exposure a build takes darks for
  ///
  /// In en, this message translates to:
  /// **'Longest exposure'**
  String get darksLongest;

  /// Guide darks: the binning a build takes darks for
  ///
  /// In en, this message translates to:
  /// **'Binning'**
  String get darksBinning;

  /// Guide darks: both binnings, 1×1 and 2×2
  ///
  /// In en, this message translates to:
  /// **'Both'**
  String get darksBothBinnings;

  /// Guide darks: under the binning choice
  ///
  /// In en, this message translates to:
  /// **'The guider keeps darks for one binning at a time. Ara guides with the one you choose.'**
  String get darksOneBinningNote;

  /// Guide darks: the person chose fewer exposures or binnings than Ara may use
  ///
  /// In en, this message translates to:
  /// **'Ara then guides only with what these darks cover.'**
  String get darksNarrowNote;

  /// Guide darks: after a build that is done
  ///
  /// In en, this message translates to:
  /// **'Build again'**
  String get darksBuildAgain;

  /// Guide darks: the exposure a build takes now, which one of how many
  ///
  /// In en, this message translates to:
  /// **'Taking darks: {binning}, {exposure} ({n} of {count})…'**
  String darksProgress(String binning, String exposure, int n, int count);

  /// Guide darks: the person pressed Stop
  ///
  /// In en, this message translates to:
  /// **'Stopping…'**
  String get darksStopping;

  /// Guide darks: the person pressed Stop on a guider that first ends the frames of its current exposure
  ///
  /// In en, this message translates to:
  /// **'Stopping after this frame set…'**
  String get darksStoppingAfterSet;

  /// Guide darks: why Ara asks for guide darks
  ///
  /// In en, this message translates to:
  /// **'There are no guide darks yet.'**
  String get darksReasonNone;

  /// Guide darks: why Ara asks for guide darks
  ///
  /// In en, this message translates to:
  /// **'The guide darks are from another guide camera.'**
  String get darksReasonCamera;

  /// Guide darks: why Ara asks for guide darks
  ///
  /// In en, this message translates to:
  /// **'The guide darks were taken with another camera gain.'**
  String get darksReasonGain;

  /// Guide darks: why Ara asks for guide darks
  ///
  /// In en, this message translates to:
  /// **'The guide darks were taken at another camera temperature.'**
  String get darksReasonTemperature;

  /// Guide darks: why Ara asks for guide darks
  ///
  /// In en, this message translates to:
  /// **'The guide darks are for another binning.'**
  String get darksReasonBinning;

  /// Guide darks: why Ara asks for guide darks
  ///
  /// In en, this message translates to:
  /// **'The guide darks do not cover the exposures Ara guides with.'**
  String get darksReasonExposure;

  /// Guide darks: why Ara asks for guide darks
  ///
  /// In en, this message translates to:
  /// **'The guide darks are more than 90 days old.'**
  String get darksReasonOld;

  /// Guide darks: why Ara asks for guide darks
  ///
  /// In en, this message translates to:
  /// **'Ara wants to guide with a binning or exposure that has no darks yet.'**
  String get darksReasonPending;

  /// Guide darks: why Ara asks for guide darks
  ///
  /// In en, this message translates to:
  /// **'The guider has darks that Ara did not build. Ara can\'t tell if they match.'**
  String get darksReasonUnrecorded;

  /// Guide darks: why Ara asks for guide darks; {range} as 0.5–4 s
  ///
  /// In en, this message translates to:
  /// **'The guider has darks for {range} that Ara did not build. Ara can\'t tell if they match.'**
  String darksReasonUnrecordedRange(String range);

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'The cover did not close. Close it, or cap the guide scope, then try again.'**
  String get darksMsgCoverNotClosed;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'The guide camera sees stars. Cover the guide scope fully, then try again.'**
  String get darksMsgStars;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'The guide camera sees light. Cover the guide scope fully, then try again.'**
  String get darksMsgLight;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'Ara could not keep a copy of the darks that the guider has. Check the free space on the rig, then try again.'**
  String get darksMsgNoCopy;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'The build ended early, and the darks from before are not back yet. Ara kept a copy, and puts it back when the guider and its camera are connected and the rig has free space.'**
  String get darksMsgNotBack;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'The build ended early, and the darks from before may be gone. Ara can\'t keep a copy of them on this rig.'**
  String get darksMsgMayBeGone;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'The guide camera\'s binning is not back to what it was. If the guider or its camera is not connected, connect it, and Ara tries again.'**
  String get darksMsgBinningNotRestored;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'The guide camera can\'t bin 2×2. The darks are for the binning in use.'**
  String get darksMsgNoBinTwo;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'The guider still takes the darks of an earlier build. Try again in a few minutes.'**
  String get darksMsgEarlierBuild;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'It was too late to stop: the darks are built.'**
  String get darksMsgFinishedAnyway;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'Another profile was opened during the build, so Ara did not note these darks for it.'**
  String get darksMsgProfileChanged;

  /// Guide darks: how a build ended
  ///
  /// In en, this message translates to:
  /// **'The cover did not open again. Open it before you image.'**
  String get darksMsgCoverNotOpened;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Guided check'**
  String get gsPart4;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'After the assistant: guides for 3 minutes, then sets settle, aggressiveness and dither from what it sees.'**
  String get gsPart4What;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Guiding for 3 minutes…'**
  String get gsChecking;

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'guided RMS {rms}″'**
  String stepGuidedRms(String rms);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'settle {arcsec}″'**
  String stepSettle(String arcsec);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'RA aggressiveness {pct}%'**
  String stepRaAggressiveness(String pct);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'Dec aggressiveness {pct}%'**
  String stepDecAggressiveness(String pct);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'dither {px} px'**
  String stepDitherPx(String px);

  /// Checklist Guiding step / Get guiding ready card
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{dither every frame} other{dither every {n} frames}}'**
  String stepDitherEvery(int n);

  /// Item L: the "Is the mount at Home?" question: title
  ///
  /// In en, this message translates to:
  /// **'Is the mount at Home?'**
  String get homeAskTitle;

  /// Item L: the "Is the mount at Home?" question: title after the photo check
  ///
  /// In en, this message translates to:
  /// **'Mount position checked'**
  String get homeAskCheckedTitle;

  /// Item L: the "Is the mount at Home?" question: why, reason at_home_on_connect
  ///
  /// In en, this message translates to:
  /// **'It said Home as soon as it connected. It also does that after a power cut, wherever it really points, so Ara checks with you before it moves.'**
  String get homeAskWhyAtHomeOnConnect;

  /// Item L: the "Is the mount at Home?" question: why, reason pose_jump_on_reconnect
  ///
  /// In en, this message translates to:
  /// **'Its position moved while it was disconnected, as after a power cut, so Ara checks with you before it moves.'**
  String get homeAskWhyPoseJumpOnReconnect;

  /// Item L: the "Is the mount at Home?" question: why, reason at_home_without_command
  ///
  /// In en, this message translates to:
  /// **'It started saying Home with nothing asked of it, as after a power blip, so Ara checks with you before it moves.'**
  String get homeAskWhyAtHomeWithoutCommand;

  /// Item L: the "Is the mount at Home?" question: why, reason pose_jump_in_session (and any reason this app does not know)
  ///
  /// In en, this message translates to:
  /// **'Its position jumped with nothing asked of it, as after a power blip, so Ara checks with you before it moves.'**
  String get homeAskWhyPoseJumpInSession;

  /// Item L: the "Is the mount at Home?" question: why, reason stop_unconfirmed
  ///
  /// In en, this message translates to:
  /// **'Ara could not confirm the mount stopped after Polar Align moved it, so it may have moved on. Ara checks with you before it moves.'**
  String get homeAskWhyStopUnconfirmed;

  /// Item L: the "Is the mount at Home?" question: why, reason not_read_yet
  ///
  /// In en, this message translates to:
  /// **'It was just connected and Ara is still reading where it points. Try again in a few seconds.'**
  String get homeAskWhyNotReadYet;

  /// Item L: the "Is the mount at Home?" question: heading of the live position box
  ///
  /// In en, this message translates to:
  /// **'Where the mount says it points'**
  String get homeAskWhere;

  /// Item L: the "Is the mount at Home?" question: heading of the live position box on a phone
  ///
  /// In en, this message translates to:
  /// **'The mount says'**
  String get homeAskWhereShort;

  /// Item L: the "Is the mount at Home?" question: the live position box's note
  ///
  /// In en, this message translates to:
  /// **'● live from the mount'**
  String get homeAskLive;

  /// Item L: the "Is the mount at Home?" question: label, right ascension
  ///
  /// In en, this message translates to:
  /// **'RA'**
  String get homeAskRa;

  /// Item L: the "Is the mount at Home?" question: label, declination
  ///
  /// In en, this message translates to:
  /// **'Dec'**
  String get homeAskDec;

  /// Item L: the "Is the mount at Home?" question: label, altitude
  ///
  /// In en, this message translates to:
  /// **'Alt'**
  String get homeAskAlt;

  /// Item L: the "Is the mount at Home?" question: label, azimuth
  ///
  /// In en, this message translates to:
  /// **'Az'**
  String get homeAskAz;

  /// Item L: the "Is the mount at Home?" question: label, the mount's pier side
  ///
  /// In en, this message translates to:
  /// **'Pier side'**
  String get homeAskPierSide;

  /// Item L: the "Is the mount at Home?" question: pier side east
  ///
  /// In en, this message translates to:
  /// **'East'**
  String get homeAskEast;

  /// Item L: the "Is the mount at Home?" question: pier side west
  ///
  /// In en, this message translates to:
  /// **'West'**
  String get homeAskWest;

  /// Item L: the "Is the mount at Home?" question: chip, the mount reports Home
  ///
  /// In en, this message translates to:
  /// **'At Home'**
  String get homeAskAtHome;

  /// Item L: the "Is the mount at Home?" question: chip, the mount does not report Home
  ///
  /// In en, this message translates to:
  /// **'Not at Home'**
  String get homeAskNotAtHome;

  /// Item L: the "Is the mount at Home?" question: chip, tracking on
  ///
  /// In en, this message translates to:
  /// **'Tracking'**
  String get homeAskTracking;

  /// Item L: the "Is the mount at Home?" question: chip, tracking off
  ///
  /// In en, this message translates to:
  /// **'Not tracking'**
  String get homeAskNotTracking;

  /// Item L: the "Is the mount at Home?" question: what Home looks like at this site (dec is +90° north, -90° south)
  ///
  /// In en, this message translates to:
  /// **'Home is the pole: Dec {dec}, Alt {alt} (your latitude), counterweights down.'**
  String homeAskPole(String dec, String alt);

  /// Item L: the "Is the mount at Home?" question: what Home looks like, no site set
  ///
  /// In en, this message translates to:
  /// **'Home is the pole: Dec {dec}, counterweights down.'**
  String homeAskPoleNoSite(String dec);

  /// Item L: the "Is the mount at Home?" question: button, confirms Home then does the refused action
  ///
  /// In en, this message translates to:
  /// **'Yes, it\'s at Home'**
  String get homeAskYes;

  /// Item L: the "Is the mount at Home?" question: button, one plate solve compared with the mount
  ///
  /// In en, this message translates to:
  /// **'Check with a photo'**
  String get homeAskPhoto;

  /// Item L: the "Is the mount at Home?" question: button, the mount's Find Home
  ///
  /// In en, this message translates to:
  /// **'Send it Home'**
  String get homeAskSendHome;

  /// Item L: the "Is the mount at Home?" question: button
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get homeAskCancel;

  /// Item L: the "Is the mount at Home?" question: button, reason not_read_yet
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get homeAskTryAgain;

  /// Item L: the "Is the mount at Home?" question: the mount can find Home but does not report Home
  ///
  /// In en, this message translates to:
  /// **'It does not say Home now: send it Home first, then answer.'**
  String get homeAskSayNotHome;

  /// Item L: the "Is the mount at Home?" question: after Send it Home
  ///
  /// In en, this message translates to:
  /// **'Going Home…'**
  String get homeAskGoingHome;

  /// Item L: the "Is the mount at Home?" question: after Send it Home, when a Home alone does not trust the position
  ///
  /// In en, this message translates to:
  /// **'It says Home now. Is it really at the pole?'**
  String get homeAskAtHomeNow;

  /// Item L: the "Is the mount at Home?" question: photo check running
  ///
  /// In en, this message translates to:
  /// **'Taking a photo to see where it points…'**
  String get homeAskPhotoRunning;

  /// Item L: the "Is the mount at Home?" question: photo check done
  ///
  /// In en, this message translates to:
  /// **'Ara took one photo and found where it points.'**
  String get homeAskPhotoTook;

  /// Item L: the "Is the mount at Home?" question: photo check, trusted
  ///
  /// In en, this message translates to:
  /// **'The photo agrees with where the mount says it points.'**
  String get homeAskPhotoAgrees;

  /// Item L: the "Is the mount at Home?" question: photo check, mismatch or another pier side
  ///
  /// In en, this message translates to:
  /// **'The photo disagrees'**
  String get homeAskPhotoDisagrees;

  /// Item L: the "Is the mount at Home?" question: photo check, both positions and the angle between
  ///
  /// In en, this message translates to:
  /// **'Photo: Dec {photo} · Mount: Dec {mount} · {apart} apart'**
  String homeAskCompare(String photo, String mount, String apart);

  /// Item L: the "Is the mount at Home?" question: photo disagrees, a mount that can find Home
  ///
  /// In en, this message translates to:
  /// **'The mount lost track of where it is. Send it Home, then check again.'**
  String get homeAskLostTrackHome;

  /// Item L: the "Is the mount at Home?" question: photo disagrees, a mount that cannot find Home from Ara
  ///
  /// In en, this message translates to:
  /// **'The mount lost track of where it is. Send it Home with its hand controller, or turn it to the pole by hand, then check again.'**
  String get homeAskLostTrackHand;

  /// Item L: the "Is the mount at Home?" question: button after a photo that disagrees
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get homeAskCheckAgain;

  /// Item L: the "Is the mount at Home?" question: button after a photo that agrees; action is one of the homeAskAction* words
  ///
  /// In en, this message translates to:
  /// **'Carry on with {action}'**
  String homeAskCarryOn(String action);

  /// Item L: the "Is the mount at Home?" question: the refused action
  ///
  /// In en, this message translates to:
  /// **'Polar Align'**
  String get homeAskActionPolarAlign;

  /// Item L: the "Is the mount at Home?" question: the refused action
  ///
  /// In en, this message translates to:
  /// **'the repeat test'**
  String get homeAskActionRepeatTest;

  /// Item L: the "Is the mount at Home?" question: the refused action
  ///
  /// In en, this message translates to:
  /// **'the Guiding step'**
  String get homeAskActionGuiding;

  /// Item L: the "Is the mount at Home?" question: the refused action
  ///
  /// In en, this message translates to:
  /// **'the GoTo'**
  String get homeAskActionGoTo;

  /// Item L: the "Is the mount at Home?" question: the refused action
  ///
  /// In en, this message translates to:
  /// **'Park'**
  String get homeAskActionPark;

  /// Item L: the "Is the mount at Home?" question: the refused action
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get homeAskActionHome;

  /// Item L: the "Is the mount at Home?" question: the refused action
  ///
  /// In en, this message translates to:
  /// **'Center'**
  String get homeAskActionCenter;

  /// Item L: the "Is the mount at Home?" question: the refused action
  ///
  /// In en, this message translates to:
  /// **'the plan'**
  String get homeAskActionPlan;

  /// Item L: the banner right after the mount connects: title
  ///
  /// In en, this message translates to:
  /// **'Mount connected. Is it at Home?'**
  String get homeAskConnectTitle;

  /// Item L: the banner right after the mount connects: where it says it points
  ///
  /// In en, this message translates to:
  /// **'It says Dec {dec}, Alt {alt}. Answer now and Polar Align won\'t need to ask.'**
  String homeAskConnectBody(String dec, String alt);

  /// Item L: the banner right after the mount connects: where it says it points, no site set
  ///
  /// In en, this message translates to:
  /// **'It says Dec {dec}. Answer now and Polar Align won\'t need to ask.'**
  String homeAskConnectBodyNoAlt(String dec);

  /// Item L: the banner right after the mount connects: button, closes the banner for this connection
  ///
  /// In en, this message translates to:
  /// **'Not sure'**
  String get homeAskNotSure;

  /// Refusal (polar-align-not-safe-here, risks counterweight_up_now): a Polar Align start from where the mount points, refused because the counterweight is already above level
  ///
  /// In en, this message translates to:
  /// **'Polar Align can\'t start from here: the counterweight is above level where the scope points now. Point the scope on the other side of the meridian, with the counterweight down, then start again.'**
  String get paHereRefusalCounterweightUp;

  /// Refusal (polar-align-not-safe-here, risks horizon): even the smallest Polar Align turn from here would go under the horizon
  ///
  /// In en, this message translates to:
  /// **'Polar Align can\'t turn the mount safely from here: its turns would take the scope under your horizon. Point higher in the east or nearer the meridian, then start again.'**
  String get paHereRefusalHorizon;

  /// Refusal (polar-align-not-safe-here, risks counterweight): even the smallest Polar Align turn from here would lift the counterweight above level
  ///
  /// In en, this message translates to:
  /// **'Polar Align can\'t turn the mount safely from here: its turns would lift the counterweight above level. Point higher in the east or nearer the meridian, then start again.'**
  String get paHereRefusalCounterweight;

  /// Refusal (polar-align-not-safe-here, risks clearance): even the smallest Polar Align turn from here would pass the clearance (zenith) limit
  ///
  /// In en, this message translates to:
  /// **'Polar Align can\'t turn the mount safely from here: its turns would take the scope past the clearance limit. Point lower in the sky, nearer the meridian, then start again.'**
  String get paHereRefusalClearance;

  /// Refusal (polar-align-not-safe-here, risks unread): the mount's pointing could not be read for a start from here
  ///
  /// In en, this message translates to:
  /// **'Polar Align can\'t start from here: the mount didn\'t say where it points. Check the mount\'s connection, then start again.'**
  String get paHereRefusalUnread;

  /// Refusal (polar-align-not-safe-here) with no reason given
  ///
  /// In en, this message translates to:
  /// **'Polar Align can\'t turn the mount safely from here. Point higher in the east or nearer the meridian, then start again.'**
  String get paHereRefusalGeneric;

  /// Simple Polar Align: question before Start, northern hemisphere
  ///
  /// In en, this message translates to:
  /// **'Can you see Polaris from the scope?'**
  String get paHerePoleTitleNorth;

  /// Simple Polar Align: question before Start, southern hemisphere (the southern pole star)
  ///
  /// In en, this message translates to:
  /// **'Can you see Sigma Octantis from the scope?'**
  String get paHerePoleTitleSouth;

  /// Simple Polar Align: the pole star question's explanation
  ///
  /// In en, this message translates to:
  /// **'Polar Align works best from Home, pointing at the pole. If trees or a house are in the way, it can start from any clear patch of sky instead.'**
  String get paHerePoleBody;

  /// Simple Polar Align: answer Yes to the pole star question
  ///
  /// In en, this message translates to:
  /// **'Yes, start from Home'**
  String get paHerePoleYes;

  /// Simple Polar Align: second line under the Yes answer
  ///
  /// In en, this message translates to:
  /// **'The usual way. Nothing to aim.'**
  String get paHerePoleYesSub;

  /// Simple Polar Align: answer No to the pole star question
  ///
  /// In en, this message translates to:
  /// **'No, start from where it points'**
  String get paHerePoleNo;

  /// Simple Polar Align: second line under the No answer, northern hemisphere
  ///
  /// In en, this message translates to:
  /// **'Point at clear sky, ideally south and high, then Start.'**
  String get paHerePoleNoSubNorth;

  /// Simple Polar Align: second line under the No answer, southern hemisphere
  ///
  /// In en, this message translates to:
  /// **'Point at clear sky, ideally north and high, then Start.'**
  String get paHerePoleNoSubSouth;

  /// Simple Polar Align: title of the step after answering No
  ///
  /// In en, this message translates to:
  /// **'Start from where it points'**
  String get paHerePointTitle;

  /// Polar Align from here: where to point first, northern hemisphere
  ///
  /// In en, this message translates to:
  /// **'Point the scope at clear sky, ideally high in the south, then press Start.'**
  String get paHerePointNorth;

  /// Polar Align from here: where to point first, southern hemisphere
  ///
  /// In en, this message translates to:
  /// **'Point the scope at clear sky, ideally high in the north, then press Start.'**
  String get paHerePointSouth;

  /// Simple Polar Align: closes the pole star question without starting
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get paHereCancel;

  /// Polar Align panel (Standard): label of the From Home / From here choice
  ///
  /// In en, this message translates to:
  /// **'Start from'**
  String get paHereModeLabel;

  /// Polar Align panel (Standard): start from Home, pointing at the pole
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get paHereModeHome;

  /// Polar Align panel (Standard): start from where the mount points now
  ///
  /// In en, this message translates to:
  /// **'Here'**
  String get paHereModeHere;

  /// Meridian flip alert (#1589), over every screen in both modes: title. Shown only while the profile has no confirmed meridian flip
  ///
  /// In en, this message translates to:
  /// **'The mount is about to flip'**
  String get flipAlertTitle;

  /// Meridian flip alert (#1589), over every screen in both modes: countdown to the moment the mount really moves; time is like 10:36
  ///
  /// In en, this message translates to:
  /// **'The mount moves in {time}'**
  String flipAlertMovesIn(String time);

  /// Meridian flip alert (#1589), over every screen in both modes: in place of the countdown while the rig has not said when
  ///
  /// In en, this message translates to:
  /// **'The mount moves soon'**
  String get flipAlertMovesSoon;

  /// Meridian flip alert (#1589), over every screen in both modes: the flip began before Stop run got through
  ///
  /// In en, this message translates to:
  /// **'The mount is moving now'**
  String get flipAlertMoving;

  /// Meridian flip alert (#1589), over every screen in both modes: why it warns and what to do
  ///
  /// In en, this message translates to:
  /// **'No meridian flip is confirmed on this profile yet. Stop the run if the scope could hit the mount.'**
  String get flipAlertWhy;

  /// Meridian flip alert (#1589), over every screen in both modes: red button that stops the run, so the mount does not flip
  ///
  /// In en, this message translates to:
  /// **'Stop run'**
  String get flipAlertStopRun;

  /// Meridian flip alert (#1589), over every screen in both modes: button that closes the alert and its sound; the flip goes on
  ///
  /// In en, this message translates to:
  /// **'OK, keep going'**
  String get flipAlertKeepGoing;

  /// Meridian flip alert (#1589), over every screen in both modes: after Stop run, until the run has ended
  ///
  /// In en, this message translates to:
  /// **'Stopping the run…'**
  String get flipAlertStopping;

  /// Meridian flip alert (#1589), over every screen in both modes: title after Stop run worked
  ///
  /// In en, this message translates to:
  /// **'The run is stopped'**
  String get flipAlertStopped;

  /// Meridian flip alert (#1589), over every screen in both modes: after the run was stopped
  ///
  /// In en, this message translates to:
  /// **'The mount is tracking again, so the scope keeps moving with the sky. Stop tracking or park the mount if the scope could hit it.'**
  String get flipAlertTrackingAgain;

  /// Meridian flip alert (#1589), over every screen in both modes: after Stop tracking worked
  ///
  /// In en, this message translates to:
  /// **'The mount has stopped tracking.'**
  String get flipAlertTrackingStopped;

  /// Meridian flip alert (#1589), over every screen in both modes: after the mount took Park
  ///
  /// In en, this message translates to:
  /// **'The mount is parking.'**
  String get flipAlertParking;

  /// Meridian flip alert (#1589), over every screen in both modes: button after the run was stopped
  ///
  /// In en, this message translates to:
  /// **'Stop tracking'**
  String get flipAlertStopTracking;

  /// Meridian flip alert (#1589), over every screen in both modes: what failed, lower case, inside "Couldn't {action}"
  ///
  /// In en, this message translates to:
  /// **'stop tracking'**
  String get flipAlertActionStopTracking;

  /// Meridian flip alert (#1589), over every screen in both modes: what failed, lower case, inside "Couldn't {action}"
  ///
  /// In en, this message translates to:
  /// **'park the mount'**
  String get flipAlertActionPark;

  /// Guider panels in both modes (#1589): shown beside a Resume button while a run is paused, also while the guider guides
  ///
  /// In en, this message translates to:
  /// **'The run is paused. Press Resume to carry on.'**
  String get guidePausedRun;

  /// Wizard, editing a saved profile: app bar title; also the tooltip of the button that opens it
  ///
  /// In en, this message translates to:
  /// **'Edit {name}'**
  String wizardEditTitle(String name);

  /// Wizard, editing a saved profile: introduction of the review page it opens on
  ///
  /// In en, this message translates to:
  /// **'These are the saved settings. Tap Edit to change a section, then choose Save changes. Everything else stays as it is.'**
  String get wizardEditReviewIntro;

  /// Editing a saved profile: the line at the top of the review page once something was changed
  ///
  /// In en, this message translates to:
  /// **'You have changes that are not saved yet. Choose Save changes to keep them.'**
  String get wizardEditChangedIntro;

  /// Editing a saved profile: the line at the top of step 1
  ///
  /// In en, this message translates to:
  /// **'The name of this profile and your observing site.'**
  String get wizardEditBasicsIntro;

  /// Editing a saved profile: beside a review section that has no wizard step
  ///
  /// In en, this message translates to:
  /// **'Change in Settings'**
  String get wizardEditInSettings;

  /// Wizard, editing a saved profile: button on every step but the review page
  ///
  /// In en, this message translates to:
  /// **'Back to review'**
  String get wizardEditBackToReview;

  /// Wizard, editing a saved profile: button on the review page
  ///
  /// In en, this message translates to:
  /// **'Save changes'**
  String get wizardEditSave;

  /// Wizard, editing a saved profile: message after Save
  ///
  /// In en, this message translates to:
  /// **'Saved: {name}'**
  String wizardEditSaved(String name);

  /// Editing a saved profile: said after Save changes when nothing was changed
  ///
  /// In en, this message translates to:
  /// **'Nothing was changed.'**
  String get wizardEditNothing;

  /// Wizard, editing a saved profile: under the question Discard your changes?
  ///
  /// In en, this message translates to:
  /// **'Your changes to {name} are not saved.'**
  String wizardEditUnsaved(String name);

  /// Wizard, editing a saved profile: Save failed, the rig is out of reach
  ///
  /// In en, this message translates to:
  /// **'Your rig did not answer. Your changes are still here: try again when it is back.'**
  String get wizardEditNoAnswer;

  /// Wizard, editing a saved profile: another device switched the profile meanwhile
  ///
  /// In en, this message translates to:
  /// **'{name} is no longer the active profile on your rig, so Ara did not save it. Make it active, then open Edit again.'**
  String wizardEditNotActive(String name);

  /// Wizard, editing a saved profile: Save waits, the running work uses these settings
  ///
  /// In en, this message translates to:
  /// **'A plan or guiding is running. Stop it, then save. Your changes are still here.'**
  String get wizardEditBusy;

  /// Wizard, editing a saved profile: the rig holds a newer copy
  ///
  /// In en, this message translates to:
  /// **'These settings were changed on your rig or on another device. Ara did not write over them. Close this page and open Edit again to see them.'**
  String get wizardEditChangedElsewhere;

  /// Wizard, editing a saved profile: after the reason why Save stopped halfway
  ///
  /// In en, this message translates to:
  /// **'Some of your changes were saved before that.'**
  String get wizardEditSavedSome;

  /// Editing a profile that is not the active one: question title
  ///
  /// In en, this message translates to:
  /// **'Switch to {name}?'**
  String wizardEditAskTitle(String name);

  /// Editing a profile that is not the active one: what happens. The title names the profile
  ///
  /// In en, this message translates to:
  /// **'Ara can only edit the active profile, so it makes this one active first and connects its devices.'**
  String get wizardEditAskBody;

  /// Editing a profile that is not the active one: the yes button
  ///
  /// In en, this message translates to:
  /// **'Switch and edit'**
  String get wizardEditAskYes;

  /// Editing a profile that is not the active one: refused while the rig works
  ///
  /// In en, this message translates to:
  /// **'A plan or guiding is running. Stop it before you switch to another profile.'**
  String get wizardEditSwitchBusy;

  /// Profile list page: its title
  ///
  /// In en, this message translates to:
  /// **'Profiles'**
  String get profilesTitle;

  /// Profile list page: button that reads a shared profile from a file
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get profilesImport;

  /// Profiles: Import was tapped without a rig
  ///
  /// In en, this message translates to:
  /// **'Connect to your rig first to import a profile.'**
  String get profileImportNoRig;

  /// Profiles: title of the file picker that Import opens
  ///
  /// In en, this message translates to:
  /// **'Choose a shared profile file'**
  String get profileImportPick;

  /// Follows errorCouldnt: Couldn't open the file picker
  ///
  /// In en, this message translates to:
  /// **'open the file picker'**
  String get profileImportActionPick;

  /// Profiles: the file picked for Import
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the selected file.'**
  String get profileImportUnreadable;

  /// Profiles: the file picked for Import
  ///
  /// In en, this message translates to:
  /// **'That file is too large to be a profile share.'**
  String get profileImportTooLarge;

  /// Profiles: the file picked for Import
  ///
  /// In en, this message translates to:
  /// **'That file isn\'t a profile share.'**
  String get profileImportNotShare;

  /// Follows errorCouldnt: Couldn't read that share file
  ///
  /// In en, this message translates to:
  /// **'read that share file'**
  String get profileImportActionRead;

  /// Follows errorCouldnt: Couldn't import that profile
  ///
  /// In en, this message translates to:
  /// **'import that profile'**
  String get profileImportActionImport;

  /// Profiles: message after an import
  ///
  /// In en, this message translates to:
  /// **'Imported \"{name}\" — make it active, then set up your equipment in the wizard.'**
  String profileImportDone(String name);

  /// Profiles: title of the question before an import
  ///
  /// In en, this message translates to:
  /// **'Import \"{name}\"?'**
  String profileImportTitle(String name);

  /// Profiles: the question before an import, when the rig has nothing to warn about
  ///
  /// In en, this message translates to:
  /// **'Import this shared profile as a new template?'**
  String get profileImportAsk;

  /// Profiles: over the list of what a shared profile leaves out
  ///
  /// In en, this message translates to:
  /// **'You\'ll set these up yourself after importing:'**
  String get profileImportYouSetUp;

  /// Profiles: under the question before an import
  ///
  /// In en, this message translates to:
  /// **'This preview has expired — pick the file again to import.'**
  String get profileImportExpired;

  /// Profiles: under the question before an import
  ///
  /// In en, this message translates to:
  /// **'Import within {minutes, plural, =0{less than a minute} =1{about a minute} other{about {minutes} minutes}} — this preview expires after that.'**
  String profileImportExpires(int minutes);

  /// Profile list page: button that starts the setup of a new profile
  ///
  /// In en, this message translates to:
  /// **'Add profile'**
  String get profilesAdd;

  /// Profile list page: shown while the rig has no profile
  ///
  /// In en, this message translates to:
  /// **'No profiles yet. Choose Add profile to create one.'**
  String get profilesNone;

  /// Profile list page: under the profile the rig uses now
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get profilesActive;

  /// Profile list page, menu of a profile: the rig uses it from now on
  ///
  /// In en, this message translates to:
  /// **'Make active'**
  String get profilesMakeActive;

  /// Profile list page, menu of a profile, and the button of its dialog
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get profilesRename;

  /// Profile list page: title of the dialog that renames a profile
  ///
  /// In en, this message translates to:
  /// **'Rename profile'**
  String get profilesRenameTitle;

  /// Profile list page, menu of a profile: write it to a file to share
  ///
  /// In en, this message translates to:
  /// **'Export…'**
  String get profilesExport;

  /// Profile list page, menu of a profile
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get profilesDelete;

  /// Wizard, editing a saved profile: introduction of the equipment step
  ///
  /// In en, this message translates to:
  /// **'The gear this profile uses. A device that is switched off stays in the profile. A new choice is connected when you save.'**
  String get wizardEditEquipmentIntro;

  /// Wizard, editing a saved profile: the rig could not list the remembered devices
  ///
  /// In en, this message translates to:
  /// **'Ara could not read which devices this profile uses, so they stay as they are. You can change everything else.'**
  String get wizardEditGearUnknown;

  /// Wizard, editing a saved profile, review page: the devices row when they could not be read
  ///
  /// In en, this message translates to:
  /// **'They stay as they are'**
  String get wizardEditGearKept;

  /// Wizard, editing a saved profile, review page: devices were replaced or added; their names
  ///
  /// In en, this message translates to:
  /// **'New gear: {names}. Ara connects it when you save. What Ara learned for the old one, such as its focus or guiding, starts over.'**
  String wizardEditNewGear(String names);

  /// Wizard, editing a saved profile: introduction of the guiding step
  ///
  /// In en, this message translates to:
  /// **'How you guide and your exposure range. Saving takes no new darks.'**
  String get wizardEditGuidingIntro;

  /// Wizard, editing a saved profile: input label
  ///
  /// In en, this message translates to:
  /// **'Focal length (mm)'**
  String get wizardEditFocalLength;

  /// Wizard, editing a saved profile: input label
  ///
  /// In en, this message translates to:
  /// **'Aperture (mm)'**
  String get wizardEditAperture;

  /// Wizard, editing a saved profile: input label
  ///
  /// In en, this message translates to:
  /// **'Pixel size (µm)'**
  String get wizardEditPixelSize;

  /// Wizard, editing a saved profile: under the pixel size input
  ///
  /// In en, this message translates to:
  /// **'The camera sets this again each time it connects, if it reports it.'**
  String get wizardEditPixelSizeNote;

  /// Wizard, editing a saved profile: input label
  ///
  /// In en, this message translates to:
  /// **'Filter names'**
  String get wizardEditFilterNames;

  /// Wizard, editing a saved profile: under the filter names input
  ///
  /// In en, this message translates to:
  /// **'In slot order, with a comma between them.'**
  String get wizardEditFilterNamesNote;

  /// Wizard, editing a saved profile: note after Save
  ///
  /// In en, this message translates to:
  /// **'The guider did not get its new settings. Send them from Settings → OpenAstro Guider.'**
  String get wizardEditGuiderNotTold;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'read this profile'**
  String get actionReadProfile;

  /// Error message tail after "Couldn't " (friendlyError action); lower-case verb phrase, no period
  ///
  /// In en, this message translates to:
  /// **'save your changes'**
  String get actionSaveProfileChanges;

  /// Wizard step 5 (review): Meridian flip row: the user is asked, so the mount stops and nothing flips
  ///
  /// In en, this message translates to:
  /// **'Ara stops the mount {minutes} min before the meridian and alerts you'**
  String wizardReviewFlipStops(int minutes);

  /// Wizard step 5 (review): Meridian flip row: no flip and no stop
  ///
  /// In en, this message translates to:
  /// **'Never. The mount tracks past the meridian'**
  String get wizardReviewFlipPast;

  /// Wizard step 3: under the Meridian flip choice while the rig's own setting is not known
  ///
  /// In en, this message translates to:
  /// **'Until you choose, your rig keeps the setting it has.'**
  String get wizardFlipUnknownNote;

  /// Wizard step 3: under the Meridian flip choice Auto
  ///
  /// In en, this message translates to:
  /// **'Ara flips the mount by itself and carries on with the plan.'**
  String get wizardFlipAutoNote;

  /// Wizard step 3: under the Meridian flip choice Prompt me
  ///
  /// In en, this message translates to:
  /// **'Ara stops the mount before the meridian, pauses the plan and alerts you. It does not flip.'**
  String get wizardFlipPromptNote;

  /// Wizard step 3: warning under the Meridian flip choice Never
  ///
  /// In en, this message translates to:
  /// **'Careful: Ara neither flips nor stops the mount at the meridian, so the telescope can hit the tripod.'**
  String get wizardFlipNeverNote;

  /// Wizard step 3 and Settings > Rig limits & bridge: input label
  ///
  /// In en, this message translates to:
  /// **'Settle time after a slew (s)'**
  String get rigSettleLabel;

  /// Under the settle time input
  ///
  /// In en, this message translates to:
  /// **'How long Ara waits before it goes on. Empty: 5 s. A flip has its own time.'**
  String get rigSettleNote;

  /// Error under the settle time input
  ///
  /// In en, this message translates to:
  /// **'Enter 0 to {max}, or leave it empty.'**
  String rigSettleRange(int max);

  /// Wizard step 5 (review): the settle time
  ///
  /// In en, this message translates to:
  /// **'{seconds, plural, =0{No wait} other{{seconds} s}}'**
  String rigSettleSeconds(int seconds);

  /// Wizard step 5 (review): the profile has no settle time of its own
  ///
  /// In en, this message translates to:
  /// **'Chosen by Ara (5 s)'**
  String get rigSettleDefault;

  /// Wizard step 3 and Settings > Rig limits & bridge: input label, the rotator's lower limit
  ///
  /// In en, this message translates to:
  /// **'Minimum angle (°)'**
  String get rigRotatorMin;

  /// Wizard step 3 and Settings > Rig limits & bridge: input label, the rotator's upper limit
  ///
  /// In en, this message translates to:
  /// **'Maximum angle (°)'**
  String get rigRotatorMax;

  /// Above the two rotator limit inputs
  ///
  /// In en, this message translates to:
  /// **'How far your cables let the rotator turn, in its own (mechanical) angles. The range runs up from the minimum to the maximum, so 350 to 10 is 20° wide. Leave both empty for no limits. Set them again if you change Reverse.'**
  String get rigRotatorNote;

  /// Error under the rotator limits
  ///
  /// In en, this message translates to:
  /// **'Fill in both angles, or leave both empty.'**
  String get rigRotatorOneMissing;

  /// Error under the rotator limits
  ///
  /// In en, this message translates to:
  /// **'Use angles from -360 to 360.'**
  String get rigRotatorOutOfBounds;

  /// Error under the rotator limits
  ///
  /// In en, this message translates to:
  /// **'The two angles are the same, so the rotator could not turn.'**
  String get rigRotatorSameAngle;

  /// Error under the rotator limits
  ///
  /// In en, this message translates to:
  /// **'That is a full turn. Leave out at least 2°, or leave both empty for no limits.'**
  String get rigRotatorFullTurn;

  /// Wizard step 5 (review): the rotator may turn all the way round
  ///
  /// In en, this message translates to:
  /// **'No limits'**
  String get rigRotatorNoLimits;

  /// Error under the AlpacaBridge address
  ///
  /// In en, this message translates to:
  /// **'Use host or host:port, for example 192.168.1.50:6800.'**
  String get rigBridgeBad;

  /// Under the AlpacaBridge address in Settings > Rig limits & bridge
  ///
  /// In en, this message translates to:
  /// **'Empty: Ara looks for it by itself. With an address, Ara asks that one too.'**
  String get rigBridgeNote;

  /// Shown in place of these inputs (wizard, Settings) when the rig's software is too old for them
  ///
  /// In en, this message translates to:
  /// **'Your rig needs newer software to keep a settle time, rotator limits or an AlpacaBridge address.'**
  String get rigSetupTooOld;

  /// Refusal (rotator-out-of-range): a move or a plan needs an angle outside the profile's rotator limits; the angles are mechanical
  ///
  /// In en, this message translates to:
  /// **'The rotator may not turn to {target}°. Your limits allow {min}° to {max}°. Change them in Settings → Rig limits & bridge, or use another rotation.'**
  String refusalRotatorOutOfRange(String target, String min, String max);

  /// Refusal (rotator-angle-unreadable): the profile limits the rotator, and it reports no angle
  ///
  /// In en, this message translates to:
  /// **'The rotator does not say where it points, so Ara cannot keep it inside your limits. Connect it again, then try again.'**
  String get refusalRotatorAngleUnreadable;

  /// Refusal (rotator-not-connected, #2366): the rotator was to turn, stop, sync or reverse, with no rotator connected
  ///
  /// In en, this message translates to:
  /// **'No rotator is connected. Connect it, then try again.'**
  String get refusalRotatorNotConnected;

  /// Refusal (flat-panel-not-connected, #2366): the cover, the light or the brightness was to change, with no flat panel connected
  ///
  /// In en, this message translates to:
  /// **'No flat panel is connected. Connect it, then try again.'**
  String get refusalFlatPanelNotConnected;

  /// The focuser driver has no stop: why a Stop failed, and in place of the Stop button from then on.
  ///
  /// In en, this message translates to:
  /// **'This focuser cannot be stopped.'**
  String get refusalFocuserCannotStop;

  /// The flat panel cover driver has no stop: why a Stop failed, and in place of the Stop button from then on.
  ///
  /// In en, this message translates to:
  /// **'This cover cannot be stopped.'**
  String get refusalFlatCoverCannotStop;

  /// Refusal (dome-not-connected, #2366): the dome was to move, stop, sync, store its park position or start to follow the mount, with no dome connected
  ///
  /// In en, this message translates to:
  /// **'No dome is connected. Connect it, then try again.'**
  String get refusalDomeNotConnected;

  /// Camera panel on a sideways phone: the cooler's target temperature, beside its slider
  ///
  /// In en, this message translates to:
  /// **'Target'**
  String get deviceTargetShort;

  /// Focuser panel on a sideways phone: switches autofocus during plans on or off
  ///
  /// In en, this message translates to:
  /// **'Refocus in plans'**
  String get deviceRefocusInPlans;

  /// Focuser panel on a sideways phone: how sharp to keep focus (Relaxed, Normal, Tight)
  ///
  /// In en, this message translates to:
  /// **'Keep sharp'**
  String get deviceKeepSharp;

  /// Dome and rotator panels on a sideways phone: names the slider that sets the angle to turn to
  ///
  /// In en, this message translates to:
  /// **'Turn to'**
  String get deviceTurnToLabel;

  /// Rotator panel on a sideways phone: switches the rotator's direction round
  ///
  /// In en, this message translates to:
  /// **'Reverse'**
  String get deviceReverse;

  /// Rotator page in Settings: the switch that turns the rotator's direction round. The help of the rotator limits names it
  ///
  /// In en, this message translates to:
  /// **'Reverse direction'**
  String get rotatorReverseDirection;

  /// Mount pad on a sideways phone, in place of the speeds: why the pad is off
  ///
  /// In en, this message translates to:
  /// **'Stop guiding to move'**
  String get padStopGuidingShort;

  /// Mount panel on a sideways phone, the Limits line: the lowest altitude the mount points at
  ///
  /// In en, this message translates to:
  /// **'{deg}° and up'**
  String limitsAndUp(int deg);

  /// Mount panel on a sideways phone, the Limits line: the lowest and highest altitude the mount points at
  ///
  /// In en, this message translates to:
  /// **'{low}° to {high}°'**
  String limitsBetween(int low, int high);

  /// Dome panel on a sideways phone: switches following the mount on or off; short, a switch stands beside it
  ///
  /// In en, this message translates to:
  /// **'Follow mount'**
  String get deviceFollowMount;

  /// Focuser panel on a sideways phone: the reference filter for focus offsets
  ///
  /// In en, this message translates to:
  /// **'Autofocus filter'**
  String get deviceAutofocusFilter;

  /// Preview settings on a phone held sideways: names the choice between Single and Loop
  ///
  /// In en, this message translates to:
  /// **'Shots'**
  String get previewShots;

  /// Calibration panel on a phone held sideways, Flats: how many flats this filter has, over its name
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 flat} other{{count} flats}}'**
  String calibrationFlatsCount(int count);

  /// Row in the Guider panel on a phone held sideways, before a stepper with a number of frames
  ///
  /// In en, this message translates to:
  /// **'Dither every'**
  String get guiderDitherEvery;

  /// On a phone held sideways, the row in Focus that opens Focus by hand and Filter offsets
  ///
  /// In en, this message translates to:
  /// **'Focus tools'**
  String get focusToolsRow;

  /// Beside Focus tools: what the row holds, in two or three words
  ///
  /// In en, this message translates to:
  /// **'By hand, offsets'**
  String get focusToolsRowHint;

  /// Main button of Polar align on a phone held sideways while the mount is not at Home: sends it there
  ///
  /// In en, this message translates to:
  /// **'Go to Home'**
  String get polarGoHome;

  /// Button of Polar align on a phone held sideways, while the bolts are turned: ends the run and goes back to its first step
  ///
  /// In en, this message translates to:
  /// **'Start over'**
  String get polarStartOver;

  /// Button of Polar align on a phone held sideways, once the bolts are turned: the mount goes Home and measures again
  ///
  /// In en, this message translates to:
  /// **'Done, check it'**
  String get polarDoneCheck;

  /// Under the guiding graph on a phone held sideways: which line is which
  ///
  /// In en, this message translates to:
  /// **'RA solid · Dec dashed'**
  String get guideGraphLines;

  /// In the title of the Guider panel on a phone held sideways, while guiding is not ready tonight
  ///
  /// In en, this message translates to:
  /// **'Once a night'**
  String get gsOnceANight;

  /// Plan on a phone held sideways: the row that opens the queue, and the queue's title
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get planQueue;

  /// Plan on a phone held sideways: how many targets the queue has
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 target} other{{count} targets}}'**
  String planQueueTargets(int count);

  /// Plan on a phone held sideways: the Queue row's value while nothing is in it
  ///
  /// In en, this message translates to:
  /// **'Empty'**
  String get planQueueEmpty;

  /// Plan on a phone held sideways: the queue without a target
  ///
  /// In en, this message translates to:
  /// **'Nothing in the queue yet. Pick a target, then Add to queue.'**
  String get planQueueNothing;

  /// Plan on a phone held sideways, the queue: shows the handles to move targets and the crosses to remove them
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get planQueueEdit;

  /// Plan on a phone held sideways, the queue: under the time of the target the plan starts with
  ///
  /// In en, this message translates to:
  /// **'first'**
  String get planQueueFirst;

  /// Plan on a phone held sideways, the queue: under the time left of the target being imaged
  ///
  /// In en, this message translates to:
  /// **'now'**
  String get planQueueNow;

  /// Plan on a phone held sideways, the queue: under the time of a later target
  ///
  /// In en, this message translates to:
  /// **'then'**
  String get planQueueThen;

  /// Plan on a phone held sideways: the row that opens the plan's options
  ///
  /// In en, this message translates to:
  /// **'Guiding, flats'**
  String get planGuidingFlats;

  /// Plan on a phone held sideways: the title of the start time, guiding, flats and framing
  ///
  /// In en, this message translates to:
  /// **'Plan options'**
  String get planOptions;

  /// Plan on a phone held sideways: the sub length, its values beside it are numbers of seconds
  ///
  /// In en, this message translates to:
  /// **'Seconds'**
  String get planSeconds;

  /// Plan on a phone held sideways: the row that opens every exposure length, on a rig without a choice of filters
  ///
  /// In en, this message translates to:
  /// **'Other lengths'**
  String get planOtherLengths;

  /// Plan on a phone held sideways: the frames of every filter, the same for all
  ///
  /// In en, this message translates to:
  /// **'Frames each'**
  String get planFramesEach;

  /// Plan on a phone held sideways: the row that opens each filter's exposure and frames, and its title
  ///
  /// In en, this message translates to:
  /// **'Filters'**
  String get planFilters;

  /// Plan on a phone held sideways: when the plan starts; its values are Now, Dark and a time
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get planStartWhen;

  /// Plan on a phone held sideways: start the plan now
  ///
  /// In en, this message translates to:
  /// **'Now'**
  String get planStartNowShort;

  /// Plan on a phone held sideways: start the plan when it gets dark
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get planStartDarkShort;

  /// Plan on a phone held sideways: start the plan at a time to pick
  ///
  /// In en, this message translates to:
  /// **'Time'**
  String get planStartTimeShort;

  /// Plan on a phone held sideways: flats right after this target's last frame
  ///
  /// In en, this message translates to:
  /// **'Target'**
  String get planFlatsTargetShort;

  /// Plan on a phone held sideways: flats at the end of the night
  ///
  /// In en, this message translates to:
  /// **'End'**
  String get planFlatsEndShort;

  /// Plan on a phone held sideways: the row that opens the Sky Map to frame the target
  ///
  /// In en, this message translates to:
  /// **'Framing'**
  String get planFramingRow;

  /// Plan on a phone held sideways: the target is in the middle of the frame, at any camera angle
  ///
  /// In en, this message translates to:
  /// **'Centered'**
  String get planFramingCentered;

  /// Plan on a phone held sideways: how long the plan takes, and that it starts at once
  ///
  /// In en, this message translates to:
  /// **'{duration} · starts now'**
  String planFootNow(String duration);

  /// Plan on a phone held sideways, a warning under how long the plan takes: only this many of its frames fit before the target drops below 30° or dawn
  ///
  /// In en, this message translates to:
  /// **'{fits} of {total} frames fit tonight'**
  String planFootFit(int fits, int total);

  /// planFootFit where the buttons leave little room: only this many of the plan's frames fit tonight
  ///
  /// In en, this message translates to:
  /// **'Fits {fits} of {total}'**
  String planFootFitShort(int fits, int total);

  /// Plan on a phone held sideways: how long the plan takes, and that it waits for dark
  ///
  /// In en, this message translates to:
  /// **'{duration} · starts at dark'**
  String planFootDark(String duration);

  /// Plan on a phone held sideways: how long the plan takes, and the time it starts
  ///
  /// In en, this message translates to:
  /// **'{duration} · starts {time}'**
  String planFootAt(String duration, String time);

  /// Plan on a phone held sideways: frames done of a target's frames, or Preflight's step of its steps, on the settings button
  ///
  /// In en, this message translates to:
  /// **'{done} of {total}'**
  String planCountOf(int done, int total);

  /// Plan on a phone held sideways, while imaging: frames done of the target's frames
  ///
  /// In en, this message translates to:
  /// **'{done} of {total} done'**
  String planFramesDone(int done, int total);

  /// Plan on a phone held sideways, while imaging: how long the plan still takes
  ///
  /// In en, this message translates to:
  /// **'{duration} to go'**
  String planToGo(String duration);

  /// Plan on a phone held sideways, while imaging: when the plan ends
  ///
  /// In en, this message translates to:
  /// **'ends {time}'**
  String planEndsAt(String time);

  /// Plan on a phone held sideways, while imaging: the row of the target that comes after this one
  ///
  /// In en, this message translates to:
  /// **'Next: {name}'**
  String planNextTarget(String name);

  /// Plan on a phone held sideways, while imaging: opens the Monitor page
  ///
  /// In en, this message translates to:
  /// **'Open Monitor'**
  String get planOpenMonitor;

  /// Plan on a phone held sideways, while imaging: the plan's state and the guiding error; rms has its unit
  ///
  /// In en, this message translates to:
  /// **'{state} · guiding {rms}'**
  String planRunningGuiding(String state, String rms);

  /// Tonight's Best on a phone held sideways, Filter: the row that picks the least peak altitude (Any, 30, 45, 60 degrees)
  ///
  /// In en, this message translates to:
  /// **'Above'**
  String get bestAboveShort;

  /// Monitor on a phone held sideways: the frame in hand of the target's plan
  ///
  /// In en, this message translates to:
  /// **'Frame {frame} of {frames}'**
  String monitorFrameCount(int frame, int frames);

  /// Monitor on a phone held sideways: the label of the target's progress bar
  ///
  /// In en, this message translates to:
  /// **'This target'**
  String get monitorThisTarget;

  /// Monitor on a phone held sideways: frames of this target taken and the time that is left, e.g. 42 done, 1 h 34 min to go
  ///
  /// In en, this message translates to:
  /// **'{done} done, {left} to go'**
  String monitorDoneToGo(String done, String left);

  /// Monitor on a phone held sideways, under a number: the guiding error
  ///
  /// In en, this message translates to:
  /// **'guiding'**
  String get monitorFactGuiding;

  /// Monitor on a phone held sideways, under a number: the star size (HFR) of the last frame
  ///
  /// In en, this message translates to:
  /// **'star size'**
  String get monitorFactStarSize;

  /// Monitor on a phone held sideways, under a number: the stars counted in the last frame
  ///
  /// In en, this message translates to:
  /// **'stars'**
  String get monitorFactStars;

  /// Monitor on a phone held sideways, under a number: how high the target stands now
  ///
  /// In en, this message translates to:
  /// **'altitude'**
  String get monitorFactAltitude;

  /// Monitor on a phone held sideways, under a number: the camera's temperature
  ///
  /// In en, this message translates to:
  /// **'camera'**
  String get monitorFactCamera;

  /// Monitor on a phone held sideways, under a time: how long until the meridian flip
  ///
  /// In en, this message translates to:
  /// **'to the flip'**
  String get monitorFactFlip;

  /// Monitor on a phone held sideways: which line of the guiding graph is which
  ///
  /// In en, this message translates to:
  /// **'RA solid · Dec dashed'**
  String get monitorTraceKey;

  /// Monitor on a phone held sideways, tonight's line: under the current time
  ///
  /// In en, this message translates to:
  /// **'now'**
  String get monitorMarkNow;

  /// Monitor on a phone held sideways, tonight's line: under the time of the meridian flip
  ///
  /// In en, this message translates to:
  /// **'flip'**
  String get monitorMarkFlip;

  /// Monitor on a phone held sideways, tonight's line: under the time the mount parks
  ///
  /// In en, this message translates to:
  /// **'park'**
  String get monitorMarkPark;

  /// Monitor on a phone held sideways, tonight's line: under the time the sky gets dark
  ///
  /// In en, this message translates to:
  /// **'dark from'**
  String get monitorMarkDark;

  /// Monitor on a phone held sideways, tonight's line: under the time the sky gets light
  ///
  /// In en, this message translates to:
  /// **'dark until'**
  String get monitorMarkDawn;

  /// Library on a phone held sideways: the button at a session's title that shows every frame of it, not only the first row
  ///
  /// In en, this message translates to:
  /// **'All {count}'**
  String libraryAll(int count);

  /// Library on a phone held sideways: the button at a session's title that shows its first row of frames only
  ///
  /// In en, this message translates to:
  /// **'Fewer'**
  String get libraryFewer;

  /// Stats on a phone held sideways: over one square a day, brighter with more imaging time
  ///
  /// In en, this message translates to:
  /// **'Last {weeks} weeks, brighter is more hours'**
  String statsHeatHead(int weeks);

  /// Stats on a phone held sideways, under a number
  ///
  /// In en, this message translates to:
  /// **'Light frames'**
  String get statsLightFrames;

  /// Stats on a phone held sideways, under a number
  ///
  /// In en, this message translates to:
  /// **'Sessions'**
  String get statsSessions;

  /// Stats on a phone held sideways, under a number: every frame, calibration frames too
  ///
  /// In en, this message translates to:
  /// **'Frames in all'**
  String get statsAllFrames;

  /// Stats on a phone held sideways, under a date
  ///
  /// In en, this message translates to:
  /// **'Last imaged'**
  String get statsLastImaged;

  /// Stats on a phone held sideways: the heading of the best scored frames
  ///
  /// In en, this message translates to:
  /// **'Best frames'**
  String get statsBestFrames;

  /// Stats on a phone held sideways, under a best frame's number
  ///
  /// In en, this message translates to:
  /// **'score'**
  String get statsScore;

  /// Stats on a phone held sideways: a best frame without a target name
  ///
  /// In en, this message translates to:
  /// **'No name'**
  String get statsUnnamedTarget;

  /// Stats on a phone held sideways: the row that opens the records and badges
  ///
  /// In en, this message translates to:
  /// **'Achievements'**
  String get statsAchievements;

  /// Stats on a phone held sideways: how many badges are earned
  ///
  /// In en, this message translates to:
  /// **'{count} earned'**
  String statsEarnedCount(int count);

  /// Stats on a phone held sideways, under a number: the night's usual (median) guiding error
  ///
  /// In en, this message translates to:
  /// **'error'**
  String get statsGuidingError;

  /// Stats on a phone held sideways, under a number
  ///
  /// In en, this message translates to:
  /// **'frames'**
  String get statsGuidedFrames;

  /// Stats on a phone held sideways, under a number: frames whose guiding was worse than the night's
  ///
  /// In en, this message translates to:
  /// **'stood out'**
  String get statsStoodOut;

  /// Stats on a phone held sideways: the imaging time of the longest night in the squares, e.g. most 5h 20m
  ///
  /// In en, this message translates to:
  /// **'most {hours}'**
  String statsHeatMost(String hours);

  /// Settings > Rig on a phone held sideways: the row that opens the latitude, the longitude, the elevation and the permanent pier.
  ///
  /// In en, this message translates to:
  /// **'Site and time'**
  String get settingsSiteTime;

  /// Settings > Rig on a phone held sideways: the row that opens the disk and the state of the rig's computer.
  ///
  /// In en, this message translates to:
  /// **'Storage and health'**
  String get settingsStorageHealth;

  /// Settings on a phone held sideways: the section with the telescope's and the cameras' numbers. One short word.
  ///
  /// In en, this message translates to:
  /// **'Optics'**
  String get settingsOpticsShort;

  /// Beside the name More devices: how many of the devices in it are connected.
  ///
  /// In en, this message translates to:
  /// **'{count} connected'**
  String shellGearConnected(int count);

  /// Shutdown window on a phone held sideways, after the word Mount: the mount stays where it is. Short.
  ///
  /// In en, this message translates to:
  /// **'Leave it'**
  String get shutdownMountLeaveShort;

  /// Simple Mode on a phone held sideways, Go to's question under the object's name: how far the mount turns
  ///
  /// In en, this message translates to:
  /// **'It turns about {degrees}° and tracks it. Nothing is taken.'**
  String skyGoToTurnsShort(int degrees);

  /// Simple Mode on a phone held sideways, Go to's question under the object's name when the mount's place is not known
  ///
  /// In en, this message translates to:
  /// **'It goes there and tracks it. Nothing is taken.'**
  String get skyGoToTracksShort;

  /// Go to's progress card sideways, under the degrees that the mount still has to turn ("38°")
  ///
  /// In en, this message translates to:
  /// **'to go'**
  String get skyGoToLeftFact;

  /// Go to's progress card sideways, under the degrees that the mount has turned so far ("24°")
  ///
  /// In en, this message translates to:
  /// **'done'**
  String get skyGoToDoneFact;

  /// Phone held sideways, the title of the sky's card once Go to has brought the mount to the object
  ///
  /// In en, this message translates to:
  /// **'On {name}'**
  String skyThereTitle(String name);

  /// Phone held sideways: the mount is at the picked object and follows it
  ///
  /// In en, this message translates to:
  /// **'There, and tracking'**
  String get skyThereTracking;

  /// Phone held sideways: the mount is at the picked object but does not follow it
  ///
  /// In en, this message translates to:
  /// **'There, not tracking'**
  String get skyThereNotTracking;

  /// Phone held sideways: how far from the object the mount says it is, in arcminutes; no photo has checked it
  ///
  /// In en, this message translates to:
  /// **'Mount says {distance}′ off'**
  String skyThereOff(String distance);

  /// Phone held sideways, in small letters under how high the picked object stands ("37° up")
  ///
  /// In en, this message translates to:
  /// **'now'**
  String get skyHeightNow;

  /// The page with the numbers and graphs of a guiding session, and the buttons in the guiding graph and on the Stats page that open it
  ///
  /// In en, this message translates to:
  /// **'Guide Stats'**
  String get guideStatsTitle;

  /// After a guiding session's day and start time: it runs now
  ///
  /// In en, this message translates to:
  /// **'running'**
  String get guideStatsRunning;

  /// Heads the list of the guider's logs on the rig, one for each start of the guider
  ///
  /// In en, this message translates to:
  /// **'Guide logs'**
  String get guideStatsLogs;

  /// Names the menu that picks one of the guider's logs
  ///
  /// In en, this message translates to:
  /// **'Guide log'**
  String get guideStatsLog;

  /// Names the menu that picks one guiding session of the log
  ///
  /// In en, this message translates to:
  /// **'Session'**
  String get guideStatsSession;

  /// How many guide frames a session has
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 frame} other{{count} frames}}'**
  String guideStatsFrames(int count);

  /// The guiding error of both axes together
  ///
  /// In en, this message translates to:
  /// **'RMS total'**
  String get guideStatsRmsTotal;

  /// Under the Dec drift: RA's drift for each minute
  ///
  /// In en, this message translates to:
  /// **'RA {drift}'**
  String guideStatsRaDrift(String drift);

  /// How far Dec moves away in a minute, on average
  ///
  /// In en, this message translates to:
  /// **'Dec drift'**
  String get guideStatsDecDrift;

  /// The share of RA errors that change sides from one guide frame to the next
  ///
  /// In en, this message translates to:
  /// **'RA oscillation'**
  String get guideStatsRaOscillation;

  /// Under RA oscillation: more than usual
  ///
  /// In en, this message translates to:
  /// **'high'**
  String get guideStatsOscHigh;

  /// Under RA oscillation: less than usual
  ///
  /// In en, this message translates to:
  /// **'low'**
  String get guideStatsOscLow;

  /// Under RA oscillation: as it should be
  ///
  /// In en, this message translates to:
  /// **'in range'**
  String get guideStatsOscUsual;

  /// The verdict on a session: RA's error is clearly larger than Dec's
  ///
  /// In en, this message translates to:
  /// **'RA is the weaker axis.'**
  String get guideStatsWeakerRa;

  /// The verdict on a session: Dec's error is clearly larger than RA's
  ///
  /// In en, this message translates to:
  /// **'Dec is the weaker axis.'**
  String get guideStatsWeakerDec;

  /// The verdict on a session: neither axis is clearly worse
  ///
  /// In en, this message translates to:
  /// **'RA and Dec are about even.'**
  String get guideStatsEven;

  /// The verdict on a session
  ///
  /// In en, this message translates to:
  /// **'Dec drifts steadily, which usually points at polar alignment.'**
  String get guideStatsSteadyDec;

  /// The verdict on a session
  ///
  /// In en, this message translates to:
  /// **'RA drifts steadily.'**
  String get guideStatsSteadyRa;

  /// The verdict on a session
  ///
  /// In en, this message translates to:
  /// **'No steady drift.'**
  String get guideStatsNoDrift;

  /// The verdict on a session: the RA oscillation is high
  ///
  /// In en, this message translates to:
  /// **'RA swings from side to side: its corrections may be too strong.'**
  String get guideStatsOscHighWhy;

  /// The verdict on a session: the RA oscillation is low
  ///
  /// In en, this message translates to:
  /// **'RA is slow to come back: its corrections may be too weak.'**
  String get guideStatsOscLowWhy;

  /// Heads the graph of a whole guiding session
  ///
  /// In en, this message translates to:
  /// **'Timeline'**
  String get guideStatsTimeline;

  /// What a screen reader says for the graph of a session
  ///
  /// In en, this message translates to:
  /// **'The RA and Dec errors over the session'**
  String get guideStatsTimelineLabel;

  /// Shows the numbers of the whole session again, not of a part of it
  ///
  /// In en, this message translates to:
  /// **'Whole session'**
  String get guideStatsWhole;

  /// From one time of the night to another
  ///
  /// In en, this message translates to:
  /// **'{from} to {to}'**
  String guideStatsSpan(String from, String to);

  /// Under the graph of a session
  ///
  /// In en, this message translates to:
  /// **'Drag across the graph for the numbers of a part of the session.'**
  String get guideStatsDragHint;

  /// Where the part of the session begins; before a time
  ///
  /// In en, this message translates to:
  /// **'From'**
  String get guideStatsFrom;

  /// Where the part of the session ends; before a time
  ///
  /// In en, this message translates to:
  /// **'To'**
  String get guideStatsTo;

  /// Names the line in the graph where the guider moved the star on purpose
  ///
  /// In en, this message translates to:
  /// **'Dither'**
  String get guideStatsDither;

  /// Switch: the frames after a dither, while the mount settles, count in the numbers too
  ///
  /// In en, this message translates to:
  /// **'Include settling'**
  String get guideStatsIncludeSettling;

  /// Under Include settling
  ///
  /// In en, this message translates to:
  /// **'Frames while the mount settles after a dither'**
  String get guideStatsIncludeSettlingWhat;

  /// Heads the graph with a dot for each guide frame
  ///
  /// In en, this message translates to:
  /// **'RA against Dec'**
  String get guideStatsScatter;

  /// What a screen reader says for the graph with the dots
  ///
  /// In en, this message translates to:
  /// **'A dot for each guide frame: its RA error across and its Dec error up'**
  String get guideStatsScatterLabel;

  /// Under the graph with the dots
  ///
  /// In en, this message translates to:
  /// **'Rings at 1″ and 2″'**
  String get guideStatsRings;

  /// Under the graph with the dots, when the log has no pixel scale
  ///
  /// In en, this message translates to:
  /// **'Ring at 0.5 px'**
  String get guideStatsRingPx;

  /// Heads the table of a session's numbers
  ///
  /// In en, this message translates to:
  /// **'Numbers'**
  String get guideStatsNumbers;

  /// The largest error of an axis
  ///
  /// In en, this message translates to:
  /// **'Peak'**
  String get guideStatsPeak;

  /// How far an axis moves away in a minute, on average
  ///
  /// In en, this message translates to:
  /// **'Drift per minute'**
  String get guideStatsDriftPerMin;

  /// The share of RA errors that change sides from one guide frame to the next, from 0 to 1
  ///
  /// In en, this message translates to:
  /// **'Oscillation index'**
  String get guideStatsOscIndex;

  /// The table's column for both axes together
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get guideStatsTotal;

  /// How many guide frames the numbers are from
  ///
  /// In en, this message translates to:
  /// **'{used} of {total} frames used'**
  String guideStatsUsed(String used, String total);

  /// How the numbers of the Guide Stats page are worked out
  ///
  /// In en, this message translates to:
  /// **'RMS is the spread around the average error, as PHD2 has it. The guiding strip counts from zero, so the two can differ a little. Drift is a straight line fitted to each axis. The oscillation index is the share of RA errors that change sides from one frame to the next: 0.5 is random. Dithers and frames with a lost star never count. The times are your rig\'s.'**
  String get guideStatsHow;

  /// The guider did not know the guide scope's focal length
  ///
  /// In en, this message translates to:
  /// **'This log has no pixel scale, so the numbers are in pixels.'**
  String get guideStatsNoScale;

  /// The Guide Stats page before the rig has guided
  ///
  /// In en, this message translates to:
  /// **'No guide logs on your rig yet. The guider writes one as it guides.'**
  String get guideStatsNone;

  /// The Guide Stats page when the rig has guide logs, but only of calibrations so far
  ///
  /// In en, this message translates to:
  /// **'No guiding session in your guide logs yet.'**
  String get guideStatsNoSessions;

  /// The picked log has no guiding session in it
  ///
  /// In en, this message translates to:
  /// **'The guider did not guide in this log.'**
  String get guideStatsNoSession;

  /// In place of the verdict: the picked part has only dithers, settling or lost stars
  ///
  /// In en, this message translates to:
  /// **'No guide frames count in this part of the session.'**
  String get guideStatsNoFrames;

  /// Completes "Couldn't {action}"
  ///
  /// In en, this message translates to:
  /// **'read the guide logs'**
  String get guideStatsActionRead;

  /// The rig refused to read the guider's log folder
  ///
  /// In en, this message translates to:
  /// **'Ara on your rig is not allowed to read the guider\'s logs.'**
  String get guideLogsUnreadable;

  /// Where a rig is picked: an SBC (the small computer on the telescope) that has no Ara Server yet, by the name of its own Wi-Fi or its address
  ///
  /// In en, this message translates to:
  /// **'New SBC found. {name}'**
  String boxFound(String name);

  /// Button beside a new SBC: opens its set-up page
  ///
  /// In en, this message translates to:
  /// **'Set up'**
  String get boxSetUp;

  /// Where a rig is picked: the set-up of this SBC runs
  ///
  /// In en, this message translates to:
  /// **'Setting up {name}…'**
  String boxSettingUp(String name);

  /// Button beside an SBC whose set-up runs: opens its set-up page
  ///
  /// In en, this message translates to:
  /// **'Show'**
  String get boxShow;

  /// Quiet button where a rig is picked, and the title of the page it opens
  ///
  /// In en, this message translates to:
  /// **'Set up a new SBC'**
  String get boxSetUpNew;

  /// Set-up page, before an SBC is found
  ///
  /// In en, this message translates to:
  /// **'Looking for a new SBC on this network…'**
  String get boxLooking;

  /// Set-up page, before an SBC is found
  ///
  /// In en, this message translates to:
  /// **'Connect the SBC to your router with a network cable, and switch it on. It shows up here about a minute later.'**
  String get boxLookingCable;

  /// Set-up page, before an SBC is found
  ///
  /// In en, this message translates to:
  /// **'No cable? Connect this device to the SBC’s own Wi-Fi. Its name starts with OpenAstro.'**
  String get boxLookingWifi;

  /// Set-up page, while it reads what the SBC has
  ///
  /// In en, this message translates to:
  /// **'Asking {name}…'**
  String boxAsking(String name);

  /// Set-up page, over the two parts
  ///
  /// In en, this message translates to:
  /// **'Ara installs on this SBC:'**
  String get boxInstalls;

  /// Set-up page: the first part that is installed. Product names
  ///
  /// In en, this message translates to:
  /// **'Ara Server with Ara Solver'**
  String get boxServerPart;

  /// Set-up page, under Ara Server with Ara Solver
  ///
  /// In en, this message translates to:
  /// **'Runs your night on the SBC, and finds where the telescope points.'**
  String get boxServerHint;

  /// Set-up page: the second part that is installed. Product name
  ///
  /// In en, this message translates to:
  /// **'Ara Guider'**
  String get boxGuiderPart;

  /// Set-up page, under Ara Guider
  ///
  /// In en, this message translates to:
  /// **'Keeps the mount on its star.'**
  String get boxGuiderHint;

  /// Set-up page: the SBC needs a newer AlpacaBridge before Ara can be installed
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge on this SBC is updated first. It restarts, so equipment connected to it is disconnected. Don’t start this during an exposure or a slew.'**
  String get boxBridgeFirst;

  /// Set-up page, before Start
  ///
  /// In en, this message translates to:
  /// **'The SBC needs the internet for this. Connect it to your router with a network cable.'**
  String get boxCable;

  /// Set-up page: opens the SBC's own web page, where it joins a Wi-Fi
  ///
  /// In en, this message translates to:
  /// **'Use Wi-Fi instead'**
  String get boxUseWifi;

  /// Set-up page: starts the installation
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get boxStart;

  /// Set-up page, title while the first of two steps runs
  ///
  /// In en, this message translates to:
  /// **'Step 1 of 2: updating AlpacaBridge'**
  String get boxPartOne;

  /// Set-up page, title while the second of two steps runs. parts: what is missing on the SBC; none: all of it is there already
  ///
  /// In en, this message translates to:
  /// **'{parts, select, server{Step 2 of 2: installing Ara Server with Ara Solver} guider{Step 2 of 2: installing Ara Guider} none{Step 2 of 2: waiting for Ara to answer} other{Step 2 of 2: installing Ara Server with Ara Solver, and Ara Guider}}'**
  String boxPartTwo(String parts);

  /// Set-up page, title while the only step runs. parts: what is missing on the SBC; none: all of it is there already
  ///
  /// In en, this message translates to:
  /// **'{parts, select, server{Installing Ara Server with Ara Solver} guider{Installing Ara Guider} none{Ara is installed. Waiting for it to answer} other{Installing Ara Server with Ara Solver, and Ara Guider}}'**
  String boxInstalling(String parts);

  /// Set-up page, one line of the list of steps
  ///
  /// In en, this message translates to:
  /// **'Update AlpacaBridge'**
  String get boxStepBridge;

  /// Set-up page, one line of the list of steps
  ///
  /// In en, this message translates to:
  /// **'Check the SBC'**
  String get boxStepCheck;

  /// Set-up page, one line of the list of steps
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get boxStepDownload;

  /// Set-up page, one line of the list of steps
  ///
  /// In en, this message translates to:
  /// **'Get ready'**
  String get boxStepPrepare;

  /// Set-up page, one line of the list of steps
  ///
  /// In en, this message translates to:
  /// **'Install'**
  String get boxStepInstall;

  /// Set-up page, one line of the list of steps
  ///
  /// In en, this message translates to:
  /// **'Start Ara'**
  String get boxStepStart;

  /// Set-up page, one line of the list of steps
  ///
  /// In en, this message translates to:
  /// **'Test that Ara answers'**
  String get boxStepVerify;

  /// Screen readers: this line of the list of steps is done
  ///
  /// In en, this message translates to:
  /// **'done'**
  String get boxStepDone;

  /// Screen readers: this line of the list of steps runs now
  ///
  /// In en, this message translates to:
  /// **'running'**
  String get boxStepNow;

  /// Set-up page, while the installation runs
  ///
  /// In en, this message translates to:
  /// **'Leave the SBC switched on. You can leave this page and come back.'**
  String get boxLeaveOn;

  /// Set-up page, while the installation runs and the SBC is silent
  ///
  /// In en, this message translates to:
  /// **'The SBC does not answer right now. It may be starting again.'**
  String get boxSilent;

  /// Set-up page: everything is installed, the app goes to the new rig by itself
  ///
  /// In en, this message translates to:
  /// **'Done. Connecting…'**
  String get boxDoneConnecting;

  /// Set-up page: everything is installed, and a Connect button goes to the new rig
  ///
  /// In en, this message translates to:
  /// **'Done. {name} is ready.'**
  String boxDone(String name);

  /// Set-up page, title over the reason why the SBC does not install
  ///
  /// In en, this message translates to:
  /// **'Ara is not installed yet'**
  String get boxNotInstalled;

  /// Set-up page, title over the reason why the installation broke off
  ///
  /// In en, this message translates to:
  /// **'The set-up did not finish'**
  String get boxNotFinished;

  /// Set-up page, under the reason
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get boxTryAgain;

  /// Set-up page, after Use Wi-Fi instead
  ///
  /// In en, this message translates to:
  /// **'Could not open the browser. Open {address} yourself.'**
  String boxPageFailed(String address);

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The SBC is working with your equipment. Wait until it has finished, then try again.'**
  String get boxProblemBusy;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The mount is tracking. Stop its tracking or park it, then try again.'**
  String get boxProblemTracking;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The SBC is installing another update. Wait a few minutes, then try again.'**
  String get boxProblemOtherUpdate;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The download server does not have Ara for this SBC yet. Try again later.'**
  String get boxProblemNotOnServer;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The SBC has no internet. Connect it to your router with a network cable, then try again.'**
  String get boxProblemNoInternet;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The SBC can’t reach the download server. Check its internet connection, then try again.'**
  String get boxProblemUnreachable;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The SBC’s clock is wrong, and Ara could not set it. Connect the SBC to the internet, wait a minute, then try again.'**
  String get boxProblemClock;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The SBC has too little free space. Free some space or use a larger card, then try again.'**
  String get boxProblemSpace;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The SBC could not install the packages.'**
  String get boxProblemApt;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'Ara is installed, but it did not start. Restart the SBC, then try again.'**
  String get boxProblemStart;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The installation was interrupted, perhaps by a power cut. Try again.'**
  String get boxProblemInterrupted;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'Something went wrong on the SBC. Restart it, then try again.'**
  String get boxProblemInternal;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'The SBC does not answer. Check its power and its network, then try again.'**
  String get boxProblemNoAnswer;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge on this SBC can’t install Ara yet, and there is no newer one to download. Try again later.'**
  String get boxProblemBridgeOld;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge could not be updated. Restart the SBC, then try again.'**
  String get boxProblemBridgeUpdate;

  /// Set-up page, the reason: AlpacaBridge refuses its own update for now
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge can’t be updated right now. The SBC is working with your equipment, or with another update. Wait until it has finished, stop the mount’s tracking, then try again.'**
  String get boxProblemBridgeRefused;

  /// Set-up page, the reason: AlpacaBridge was not installed as a package
  ///
  /// In en, this message translates to:
  /// **'This SBC can’t install Ara from the app. Set it up with an OpenAstro image.'**
  String get boxProblemCannot;

  /// Set-up page, the reason
  ///
  /// In en, this message translates to:
  /// **'Ara is installed, but it does not answer yet. Restart the SBC, then try again.'**
  String get boxProblemSilent;

  /// Set-up page, the reason in the SBC's own English words, where only it knows more
  ///
  /// In en, this message translates to:
  /// **'The SBC says: {words}'**
  String boxProblemUnknown(String words);

  /// The page's name in the list of settings and over the page (#2552)
  ///
  /// In en, this message translates to:
  /// **'Remote access'**
  String get remoteTitle;

  /// Remote access: no rig is connected
  ///
  /// In en, this message translates to:
  /// **'Connect to your rig to set up remote access.'**
  String get remoteNoRig;

  /// Remote access: before the first answer
  ///
  /// In en, this message translates to:
  /// **'Asking the SBC…'**
  String get remoteAsking;

  /// Remote access: title, this AlpacaBridge has no remote access yet
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge is too old'**
  String get remoteTooOld;

  /// Remote access: under remoteTooOld, over a button to Software & updates
  ///
  /// In en, this message translates to:
  /// **'Remote access needs a newer AlpacaBridge on the SBC. Update it, then come back here.'**
  String get remoteTooOldHint;

  /// Remote access: title, no helper on this SBC
  ///
  /// In en, this message translates to:
  /// **'Not possible on this SBC'**
  String get remoteUnavailable;

  /// Remote access: under remoteUnavailable
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge was not installed as a package here, so it can’t set up Tailscale.'**
  String get remoteUnavailableHint;

  /// Remote access: the Tailscale service did not start
  ///
  /// In en, this message translates to:
  /// **'Tailscale did not start. Restart the SBC, then try again.'**
  String get remoteProblemStart;

  /// Remote access: no answer from Tailscale or its download server
  ///
  /// In en, this message translates to:
  /// **'The SBC can’t reach Tailscale. Check its internet connection, then try again.'**
  String get remoteProblemServer;

  /// Remote access: the clock of the SBC is wrong
  ///
  /// In en, this message translates to:
  /// **'The SBC’s clock is wrong. Connect the SBC to the internet, wait a minute, then try again.'**
  String get remoteProblemClock;

  /// Remote access: another action or an update runs
  ///
  /// In en, this message translates to:
  /// **'The SBC is busy with another change or an update. Wait a few minutes, then try again.'**
  String get remoteProblemOther;

  /// Remote access: turning on, turning off or unlinking broke off
  ///
  /// In en, this message translates to:
  /// **'The change was interrupted, perhaps by a power cut. Try again.'**
  String get remoteProblemInterrupted;

  /// Remote access: the package installation failed
  ///
  /// In en, this message translates to:
  /// **'The SBC could not install Tailscale. Try again.'**
  String get remoteProblemApt;

  /// Remote access: title, Tailscale is installed but silent
  ///
  /// In en, this message translates to:
  /// **'Tailscale does not answer'**
  String get remoteNotAnswering;

  /// Remote access: under remoteNotAnswering
  ///
  /// In en, this message translates to:
  /// **'The SBC can’t tell whether it is connected, or to whose account. Turn it on, turn it off or unlink it: each starts Tailscale again first.'**
  String get remoteNotAnsweringHint;

  /// Remote access: under remoteSignIn, when the SBC gives no address of a sign-in page
  ///
  /// In en, this message translates to:
  /// **'A sign-in was started on the SBC itself, so its page is not shown here. Turn it on to get a new sign-in page.'**
  String get remoteSignInHidden;

  /// Remote access: under remoteConnecting, for a linked rig
  ///
  /// In en, this message translates to:
  /// **'The rig is linked. It connects by itself as soon as the SBC has internet.'**
  String get remoteConnectingHint;

  /// Remote access: the SBC or its system does not support Tailscale
  ///
  /// In en, this message translates to:
  /// **'This SBC can’t run Tailscale.'**
  String get remoteNotSupported;

  /// Remote access: title
  ///
  /// In en, this message translates to:
  /// **'Remote access is off'**
  String get remoteOff;

  /// Remote access: under remoteOff
  ///
  /// In en, this message translates to:
  /// **'Turn it on to reach your rig from another network through Tailscale, a private network between your own devices. You need a Tailscale account.'**
  String get remoteOffHint;

  /// Remote access: title while it installs
  ///
  /// In en, this message translates to:
  /// **'Installing Tailscale…'**
  String get remoteInstalling;

  /// Remote access: under remoteInstalling
  ///
  /// In en, this message translates to:
  /// **'This can take a few minutes. Leave the SBC on.'**
  String get remoteInstallingHint;

  /// Remote access: title while it connects
  ///
  /// In en, this message translates to:
  /// **'Connecting to Tailscale…'**
  String get remoteConnecting;

  /// Remote access: title, the SBC waits for a person to sign in
  ///
  /// In en, this message translates to:
  /// **'Sign in to Tailscale'**
  String get remoteSignIn;

  /// Remote access: under remoteSignIn
  ///
  /// In en, this message translates to:
  /// **'Open the sign-in page and choose the account that this rig should belong to. This page then goes on by itself.'**
  String get remoteSignInHint;

  /// Remote access: button, opens the browser
  ///
  /// In en, this message translates to:
  /// **'Open the sign-in page'**
  String get remoteOpenSignIn;

  /// Remote access: over the QR code of the sign-in page
  ///
  /// In en, this message translates to:
  /// **'Or scan this with another device:'**
  String get remoteScan;

  /// Remote access: what a screen reader says for the QR code
  ///
  /// In en, this message translates to:
  /// **'QR code of the sign-in page'**
  String get remoteQrLabel;

  /// Remote access: the sign-in page could not be opened
  ///
  /// In en, this message translates to:
  /// **'The browser did not open. Scan the code with another device.'**
  String get remoteNoBrowser;

  /// Remote access: title, the owner of the Tailscale network must let the SBC in
  ///
  /// In en, this message translates to:
  /// **'Waiting for approval'**
  String get remoteApproval;

  /// Remote access: under remoteApproval
  ///
  /// In en, this message translates to:
  /// **'The owner of this Tailscale network has to approve the rig on Tailscale’s admin page.'**
  String get remoteApprovalHint;

  /// Remote access: title
  ///
  /// In en, this message translates to:
  /// **'Remote access is on'**
  String get remoteOn;

  /// Remote access: under remoteOn
  ///
  /// In en, this message translates to:
  /// **'On another network, open Ara and enter the Tailscale name of the rig.'**
  String get remoteOnHint;

  /// Remote access: title, the Tailscale sign-in of the SBC ran out
  ///
  /// In en, this message translates to:
  /// **'The sign-in has expired'**
  String get remoteExpired;

  /// Remote access: under remoteExpired
  ///
  /// In en, this message translates to:
  /// **'Turn it on again to get a new sign-in page.'**
  String get remoteExpiredHint;

  /// Remote access: title, AlpacaBridge says something that this app does not know
  ///
  /// In en, this message translates to:
  /// **'This app is too old'**
  String get remoteUnknown;

  /// Remote access: under remoteUnknown
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge reports something that this version of the app does not know. Update the app.'**
  String get remoteUnknownHint;

  /// Remote access: button
  ///
  /// In en, this message translates to:
  /// **'Turn on'**
  String get remoteTurnOn;

  /// Remote access: button; the SBC stays linked
  ///
  /// In en, this message translates to:
  /// **'Turn off'**
  String get remoteTurnOff;

  /// Remote access: question, only when this app is connected through Tailscale
  ///
  /// In en, this message translates to:
  /// **'Turn off remote access?'**
  String get remoteTurnOffAsk;

  /// Remote access: warning before turning off or unlinking through Tailscale
  ///
  /// In en, this message translates to:
  /// **'This app is connected through Tailscale, so it will lose the rig. You can turn remote access on again only from the rig’s own network.'**
  String get remoteCutsOff;

  /// Remote access: the app came through Tailscale and lost the SBC
  ///
  /// In en, this message translates to:
  /// **'The SBC does not answer through Tailscale any more. Connect from the rig’s own network.'**
  String get remoteCutOff;

  /// Remote access: button, takes the SBC out of the Tailscale account
  ///
  /// In en, this message translates to:
  /// **'Unlink'**
  String get remoteUnlink;

  /// Remote access: question
  ///
  /// In en, this message translates to:
  /// **'Unlink this rig from Tailscale?'**
  String get remoteUnlinkAsk;

  /// Remote access: under remoteUnlinkAsk
  ///
  /// In en, this message translates to:
  /// **'The rig leaves this Tailscale account. To use remote access again, somebody has to sign in again.'**
  String get remoteUnlinkHint;

  /// Remote access: label over the account
  ///
  /// In en, this message translates to:
  /// **'Linked to this Tailscale account'**
  String get remoteAccount;

  /// Remote access: linked, but the SBC can’t name the account now
  ///
  /// In en, this message translates to:
  /// **'Not known. Turn it on to see it.'**
  String get remoteAccountUnknown;

  /// Remote access: label over the full Tailscale name of the rig
  ///
  /// In en, this message translates to:
  /// **'Tailscale name'**
  String get remoteName;

  /// Remote access: label over the address
  ///
  /// In en, this message translates to:
  /// **'Tailscale address'**
  String get remoteAddress;

  /// Remote access: label over the date on which the Tailscale sign-in runs out
  ///
  /// In en, this message translates to:
  /// **'Sign-in valid until'**
  String get remoteExpiry;

  /// Remote access: value under remoteExpiry
  ///
  /// In en, this message translates to:
  /// **'It does not expire'**
  String get remoteExpiryNever;

  /// Remote access: under the date. Disable key expiry is the English name of the menu item in Tailscale
  ///
  /// In en, this message translates to:
  /// **'After this date the rig can’t be reached until somebody signs in again on its own network. You can switch this off for the rig on Tailscale’s admin page (“Disable key expiry”).'**
  String get remoteExpiryHint;

  /// Remote access: tooltip of the copy button
  ///
  /// In en, this message translates to:
  /// **'Copy {text}'**
  String remoteCopy(String text);

  /// Remote access: after a press on copy
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get remoteCopied;

  /// Remote access: button, when this device remembers the Tailscale name
  ///
  /// In en, this message translates to:
  /// **'Forget this name on this device'**
  String get remoteForget;

  /// Remote access: hint
  ///
  /// In en, this message translates to:
  /// **'The phone or computer that you use away from home needs the Tailscale app too, signed in to an account that can reach this rig.'**
  String get remoteOtherDevice;

  /// Remote access: who gets access. Always shown
  ///
  /// In en, this message translates to:
  /// **'Anyone on the rig’s Wi-Fi or in its Tailscale account can control the rig, so keep both private.'**
  String get remoteWho;

  /// The page's name in the list of settings and over the page. versionServerOlder names it too: keep the two the same
  ///
  /// In en, this message translates to:
  /// **'Software & updates'**
  String get softwareTitle;

  /// Software & updates page, beside a part that the SBC lacks
  ///
  /// In en, this message translates to:
  /// **'not installed'**
  String get softwareNotInstalled;

  /// Software & updates page, under a part that has a newer version
  ///
  /// In en, this message translates to:
  /// **'New: {version}'**
  String softwareNew(String version);

  /// Software & updates page, a hand-built part
  ///
  /// In en, this message translates to:
  /// **'{part} is newer than the released version. It stays as it is.'**
  String softwareAhead(String part);

  /// Software & updates page, after a good check
  ///
  /// In en, this message translates to:
  /// **'The download server does not have {part} for this SBC.'**
  String softwareNotOnServer(String part);

  /// Software & updates page, the headline
  ///
  /// In en, this message translates to:
  /// **'Everything is up to date'**
  String get softwareUpToDate;

  /// Software & updates page, the headline; also the tooltip of the Settings button, after a full stop
  ///
  /// In en, this message translates to:
  /// **'An update is ready'**
  String get softwareReady;

  /// Software & updates page, the headline when the SBC lacks a part of Ara
  ///
  /// In en, this message translates to:
  /// **'A part of Ara is missing'**
  String get softwareMissing;

  /// Software & updates page, before Update now
  ///
  /// In en, this message translates to:
  /// **'Your settings are saved first. The rig can’t be used until the update is done. If it does not work, the old versions come back by themselves where possible.'**
  String get softwareReadyHint;

  /// Software & updates page, the button
  ///
  /// In en, this message translates to:
  /// **'Update now'**
  String get softwareUpdateNow;

  /// Software & updates page, the quiet button
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get softwareCheckAgain;

  /// Software & updates page
  ///
  /// In en, this message translates to:
  /// **'Looking for updates…'**
  String get softwareChecking;

  /// Software & updates page, a grey line: this is normal at a dark site
  ///
  /// In en, this message translates to:
  /// **'The SBC has no internet for updates. Ara works without it.'**
  String get softwareNoInternet;

  /// Software & updates page, a grey line
  ///
  /// In en, this message translates to:
  /// **'The SBC’s clock is wrong, so it can’t look for updates. Connect it to the internet, wait a minute, then check again.'**
  String get softwareClockWrong;

  /// Software & updates page, a grey line
  ///
  /// In en, this message translates to:
  /// **'This SBC does not look for updates. That is switched off in AlpacaBridge.'**
  String get softwareChecksOff;

  /// Software & updates page, a grey line
  ///
  /// In en, this message translates to:
  /// **'The app can’t look for updates, because AlpacaBridge does not answer on this SBC.'**
  String get softwareNoAnswer;

  /// Software & updates page, without a rig
  ///
  /// In en, this message translates to:
  /// **'Connect to your rig to see what is installed on it.'**
  String get softwareNoRig;

  /// Software & updates page
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge on this SBC is too old to update Ara, and there is no newer one to download.'**
  String get softwareTooOld;

  /// Software & updates page, the headline when only AlpacaBridge itself could be updated
  ///
  /// In en, this message translates to:
  /// **'AlpacaBridge is updated'**
  String get softwareBridgeDone;

  /// Software & updates page, under the headline that AlpacaBridge is updated
  ///
  /// In en, this message translates to:
  /// **'It can’t update Ara from the app yet. Check again later.'**
  String get softwareBridgeOnly;

  /// Software & updates page
  ///
  /// In en, this message translates to:
  /// **'This SBC can’t be updated from the app, because AlpacaBridge was not installed as a package.'**
  String get softwareCannot;

  /// Software & updates page, right after Update now
  ///
  /// In en, this message translates to:
  /// **'Asking whether the rig is free…'**
  String get softwareAsking;

  /// The SBC gets new software: the page, the card over a page, Monitor and the status bar
  ///
  /// In en, this message translates to:
  /// **'The SBC is being updated'**
  String get softwareUpdating;

  /// The status strip of Simple while the SBC is updated, in place of "Rig not connected"
  ///
  /// In en, this message translates to:
  /// **'Updating'**
  String get softwareUpdatingShort;

  /// Software & updates page, after AlpacaBridge was updated first
  ///
  /// In en, this message translates to:
  /// **'Step 2 of 2: updating the rest'**
  String get softwarePartTwo;

  /// Software & updates page, a step
  ///
  /// In en, this message translates to:
  /// **'Save your settings'**
  String get softwareStepSave;

  /// Software & updates page
  ///
  /// In en, this message translates to:
  /// **'The update did not work. The old versions are coming back.'**
  String get softwarePuttingBack;

  /// Set-up page, Software & updates page and the Connect card, when a run went silent for minutes
  ///
  /// In en, this message translates to:
  /// **'The SBC has not answered for a long time. Check its power and its network.'**
  String get softwareLost;

  /// Software & updates page, the headline
  ///
  /// In en, this message translates to:
  /// **'The update is done'**
  String get softwareDone;

  /// Software & updates page, the headline when nothing was changed
  ///
  /// In en, this message translates to:
  /// **'The update did not start'**
  String get softwareRefused;

  /// Software & updates page, the headline
  ///
  /// In en, this message translates to:
  /// **'The update did not work'**
  String get softwareFailed;

  /// Software & updates page and the Connect card
  ///
  /// In en, this message translates to:
  /// **'The old versions and your settings are back.'**
  String get softwareBack;

  /// Software & updates page and the Connect card
  ///
  /// In en, this message translates to:
  /// **'Not every old version came back, so the rig may not work. Update again to repair it.'**
  String get softwareNotBack;

  /// Software & updates page, why the update failed
  ///
  /// In en, this message translates to:
  /// **'A new version did not start.'**
  String get softwareStartFailed;

  /// Software & updates page, the headline when everything else is installed and runs
  ///
  /// In en, this message translates to:
  /// **'A part does not answer'**
  String get softwarePartSilent;

  /// Software & updates page, under the headline that a part does not answer
  ///
  /// In en, this message translates to:
  /// **'{part} does not answer. Restart the SBC, then try again.'**
  String softwarePartSilentHint(String part);

  /// Software & updates page, why the update failed
  ///
  /// In en, this message translates to:
  /// **'The update was interrupted, perhaps by a power cut.'**
  String get softwareInterrupted;

  /// Quiet message in both looks, with the button newerVersionPage
  ///
  /// In en, this message translates to:
  /// **'A newer version of the app is out: {version}'**
  String newerVersionOut(String version);

  /// Button of newerVersionOut: opens the page in the browser
  ///
  /// In en, this message translates to:
  /// **'Download page'**
  String get newerVersionPage;

  /// Switch on the page Software & updates
  ///
  /// In en, this message translates to:
  /// **'Tell me about newer versions of the app'**
  String get newerVersionSwitch;

  /// Set-up page and Software & updates page, the reason
  ///
  /// In en, this message translates to:
  /// **'Ara Server does not say clearly whether the rig is free. Switching the SBC off and on may help.'**
  String get boxProblemRigUnclear;

  /// Set-up page and Software & updates page, the reason
  ///
  /// In en, this message translates to:
  /// **'The SBC did not hear the start. Try again.'**
  String get boxProblemNotStarted;

  /// App and SBC come from different release lines
  ///
  /// In en, this message translates to:
  /// **'This app ({app}) is older than Ara on the SBC ({server}). Update the app.'**
  String versionAppOlder(String app, String server);

  /// App and SBC come from different release lines
  ///
  /// In en, this message translates to:
  /// **'Ara on the SBC ({server}) is older than this app ({app}). Update the SBC in Settings, under Software & updates.'**
  String versionServerOlder(String server, String app);

  /// App and SBC come from different release lines, and the number of one of them is that of a test build
  ///
  /// In en, this message translates to:
  /// **'Ara on the SBC ({server}) and this app ({app}) have different versions, and one of them is a test build.'**
  String versionTestBuild(String server, String app);

  /// Search, beside a hit that opens a help text
  ///
  /// In en, this message translates to:
  /// **'Help'**
  String get helpGroup;

  /// Help sheet, over the note about the connected device; device is its name, such as ZWO EAF
  ///
  /// In en, this message translates to:
  /// **'For your {device}'**
  String helpForDevice(String device);

  /// Help sheet, over the buttons that open a setting
  ///
  /// In en, this message translates to:
  /// **'Related settings:'**
  String get helpRelatedSettings;

  /// The question of a run that waits before the first frame of a target: the camera is not at the angle in the plan, and there is no rotator. {degrees} has one decimal
  ///
  /// In en, this message translates to:
  /// **'Turn the camera {degrees}° for {target}'**
  String cameraTurnAsk(String degrees, String target);

  /// As cameraTurnAsk, for a target without a name
  ///
  /// In en, this message translates to:
  /// **'Turn the camera {degrees}°'**
  String cameraTurnAskNoName(String degrees);

  /// Under cameraTurnAsk. Resume is the button planResume
  ///
  /// In en, this message translates to:
  /// **'The plan has {plan}°, the camera is at {now}°. Turn it, then press Resume.'**
  String cameraTurnDetail(String plan, String now);

  /// Under cameraTurnAsk, on a rig whose rotator is not connected. Resume is the button planResume
  ///
  /// In en, this message translates to:
  /// **'The rotator is not connected. Connect it or turn the camera by hand, then press Resume.'**
  String get cameraTurnDetailRotator;

  /// Button of cameraTurnAsk: the target is imaged at the angle the camera has now
  ///
  /// In en, this message translates to:
  /// **'Use this angle'**
  String get cameraTurnKeep;

  /// On the Rotate camera page of a waiting run, over the button cameraTurnKeep
  ///
  /// In en, this message translates to:
  /// **'Use this angle takes this target as the camera is now, and does not ask again for it.'**
  String get cameraTurnKeepHint;

  /// Where the app says what the plan does now, while cameraTurnAsk is open
  ///
  /// In en, this message translates to:
  /// **'Waiting for the camera to be turned'**
  String get cameraTurnWaits;

  /// Rotate camera page of a waiting run, under the name of the target
  ///
  /// In en, this message translates to:
  /// **'Angle in the plan'**
  String get cameraTurnFromPlan;

  /// Rotate camera page of a waiting run, before the first frame. Start loop is the button rotateStartLoop
  ///
  /// In en, this message translates to:
  /// **'The telescope is on the target. Loosen the camera, then press Start loop: each frame shows how far to turn. The mount does not move.'**
  String get cameraTurnIntro;

  /// Simple Mode's list of the night: ends the line of a target for which the camera must be turned by hand; {angle} is whole degrees
  ///
  /// In en, this message translates to:
  /// **'turn camera to {angle}°'**
  String planTurnTo(String angle);

  /// Plan sheet row on a rig without a rotator; {framing} is planFraming or planFramingOffCenter
  ///
  /// In en, this message translates to:
  /// **'{framing} · turn by hand'**
  String planFramingByHand(String framing);

  /// Start dialog of Standard; {targets} is a list such as M 31 (35°), M 33 (120°)
  ///
  /// In en, this message translates to:
  /// **'No rotator is connected. Ara pauses at these targets if the camera is at another angle: {targets}.'**
  String runStartTurns(String targets);

  /// The person pressed cameraTurnKeep, and the run had gone on
  ///
  /// In en, this message translates to:
  /// **'The plan no longer waits for the camera to be turned.'**
  String get refusalCameraTurnNotAsked;

  /// Under the sky picture of a target in Plan it, after its width; also the hint for a screen reader. A finger aims the camera frame with a long press, then a drag
  ///
  /// In en, this message translates to:
  /// **'hold, then drag to aim'**
  String get targetPreviewHoldToAim;

  /// Title of the message that a stop of the mount failed, was refused, got lost or was not sent; the reason stands under it, the button estopSendAgain beside it
  ///
  /// In en, this message translates to:
  /// **'The stop failed. The mount may still move.'**
  String get stopFailedMount;

  /// As stopFailedMount, for Stop plan and for Abort of the Sequence tab
  ///
  /// In en, this message translates to:
  /// **'The stop failed. The plan may still run and move the mount.'**
  String get stopFailedPlan;

  /// As stopFailedMount, for Stop calibration (flats, darks, bias)
  ///
  /// In en, this message translates to:
  /// **'The stop failed. The calibration frames may still go on.'**
  String get stopFailedCalibration;

  /// As stopFailedMount, for the Stop of polar alignment
  ///
  /// In en, this message translates to:
  /// **'The stop failed. Polar alignment may still move the mount.'**
  String get stopFailedPolarAlign;

  /// As stopFailedMount, for Stop motors of the Polar Aligner
  ///
  /// In en, this message translates to:
  /// **'The stop failed. The Polar Aligner may still move.'**
  String get stopFailedPolarAligner;

  /// As stopFailedMount, for Stop guiding
  ///
  /// In en, this message translates to:
  /// **'The stop failed. Guiding may still move the mount.'**
  String get stopFailedGuiding;

  /// As stopFailedMount, for the Stop of the Guiding step (the check that slews, calibrates and measures)
  ///
  /// In en, this message translates to:
  /// **'The stop failed. The Guiding step may still move the mount.'**
  String get stopFailedGuidingStep;

  /// As stopFailedMount, for the Stop of the rotator
  ///
  /// In en, this message translates to:
  /// **'The stop failed. The rotator may still turn.'**
  String get stopFailedRotator;

  /// A Stop of the focuser that failed; the message stays until a later one works.
  ///
  /// In en, this message translates to:
  /// **'The stop failed. The focuser may still move.'**
  String get stopFailedFocuser;

  /// A Cancel of autofocus that failed; the message stays until a later one works.
  ///
  /// In en, this message translates to:
  /// **'The stop failed. Autofocus may still move the focuser.'**
  String get stopFailedAutofocus;

  /// A Stop of the flat panel cover that failed; the message stays until a later one works.
  ///
  /// In en, this message translates to:
  /// **'The stop failed. The cover may still move.'**
  String get stopFailedFlatCover;

  /// As stopFailedMount, for the Stop of the Guiding Assistant, whose backlash test moves the mount
  ///
  /// In en, this message translates to:
  /// **'The stop failed. The Guiding Assistant may still move the mount.'**
  String get stopFailedGuidingAssistant;

  /// Simple Mode message while the mount slews by itself (a plan, a park), with the button mountMovingStop
  ///
  /// In en, this message translates to:
  /// **'The mount is moving'**
  String get mountMovingPill;

  /// Simple Mode, button of mountMovingPill: one press stops the mount. Other texts name it Stop Mount, as Standard Mode's stopMountButton
  ///
  /// In en, this message translates to:
  /// **'Stop mount'**
  String get mountMovingStop;

  /// Why a stop failed (under stopFailedMount and its like), when Ara knows no rig; with a known rig it is estopNotReached
  ///
  /// In en, this message translates to:
  /// **'It was not sent: Ara is not connected to a rig.'**
  String get stopNotSent;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'pt'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when language+country codes are specified.
  switch (locale.languageCode) {
    case 'pt':
      {
        switch (locale.countryCode) {
          case 'BR':
            return AppLocalizationsPtBr();
        }
        break;
      }
  }

  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'pt':
      return AppLocalizationsPt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
