import 'package:lat_lng_to_timezone/lat_lng_to_timezone.dart' as tz_map;

import 'simple_best_screen.dart';
import 'simple_monitor_screen.dart';
import 'simple_queue_screen.dart' show simpleQueueSheetProvider;
import 'simple_calibration.dart'
    show
        SimpleCalibrationShutter,
        SimpleCalibrationShutterCaption,
        SimpleCalibrationTab,
        simpleCalibrationTabProvider;
import 'simple_focus_frame.dart' show SimpleStarTaps;
import 'simple_preview_screen.dart' show SimpleGuideStarFrame;
import 'phone_page.dart';
import 'phone_sheet.dart';
import 'simple_screen.dart';
import 'companion_portrait_shell.dart';
import 'simple_search.dart';
import 'simple_guide_graph.dart';
import 'simple_rig_setup_sheet.dart';
import 'simple_focus_panel.dart' show simpleOpenFocusOffsets;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/semantics.dart' show SemanticsRole;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/library/live_library_state.dart' show libraryFilterProvider;
import '../../state/time_sync_state.dart' show timeSyncApiProvider;
import '../../state/sky_atlas/sky_page_state.dart' show skyPageProvider;
import '../../state/sky_atlas/tonight_sky_state.dart'
    show planningSettingsBootstrapProvider;
import '../../models/frame_histogram.dart';
import '../../models/guider_status.dart';
import '../../models/discovered_device.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType, equipmentConnectionProvider;
import '../../widgets/guider/guide_darks_view.dart' show showGuideDarksDialog;
import '../../widgets/equipment/alpaca_chooser_dialog.dart';
import '../../services/storage_space_api.dart' show storageSpaceProvider;
import '../../services/equipment_driver_api.dart';
import '../../services/dso_catalog_service.dart' 
    show PlanningDso, designationKey, suggestionDesignation;
import '../../state/app_shell_state.dart';
import '../../state/last_place_state.dart';
import '../../state/launch_gate_state.dart';
import '../../state/profile_management_state.dart';
import '../../state/saved_server_state.dart';
import '../../state/guider/guide_step_state.dart';
import '../../state/guider/guider_state.dart';
import '../../state/imaging/last_frame_state.dart';
import '../../state/imaging/live_view_frame_state.dart';
import '../../state/imaging/live_view_state.dart';
import '../../state/night_mode_state.dart';
import '../../state/sequencer/sequence_list_state.dart';
import '../../state/shutdown_state.dart';
import '../../state/simple_calibration_state.dart'
    show simpleCalibrationPickProvider;
import '../../state/simple_recent_state.dart' show bundledNameIndexProvider;
import '../../state/sky_atlas/custom_targets_state.dart';
import '../../state/sky_atlas/plan_framing_state.dart';
import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../state/sky_atlas/sky_goto_state.dart';
import '../../state/settings/cooling_fan_state.dart';
import '../../state/settings/settings_nav.dart';
import '../../state/simple_messages_state.dart';
import '../../state/simple_mode_state.dart';
import '../../util/app_licenses.dart';
import '../../state/simple_preflight_state.dart';
import '../../state/rig_setup_state.dart';
export '../../state/simple_preflight_state.dart' show SimpleModeScreen, SimpleModeScreenLabels, SimplePage, SimplePageLabels;

import 'dart:ui' show ImageFilter;

import '../../app_version.dart';
import '../../l10n/l10n.dart';
import '../../state/app_locale_state.dart';
import '../../services/plate_solve_database_api.dart';
import '../../services/server_maintenance_api.dart';
import '../../models/equipment_device_status.dart';
import '../../models/polar_align.dart' show PolarAligner;
import '../../state/equipment/camera_state.dart';
import '../../state/settings/polar_align_settings_state.dart';
import '../../state/polar_align/polar_align_state.dart' show polarAlignLiveProvider;
import '../../state/polar_align/polar_aligner_state.dart';
import '../../widgets/imaging/polar_aligner_block.dart' show polarAlignerMotorsBusy, polarAlignerNotDrivableText;
import '../../state/equipment/dome_state.dart';
import '../../state/equipment/equipment_device_state.dart';
import '../../state/equipment/filter_wheel_state.dart';
import '../../state/equipment/flat_panel_state.dart';
import '../../state/equipment/focuser_state.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/equipment/rotator_state.dart';
import '../../state/equipment/weather_state.dart';
import '../../state/ws/ws_providers.dart';
import '../../models/ws_event_types.dart';
import '../../services/ws_event_stream.dart' show WsConnectionState;
import '../../state/settings/loaded_section.dart';
import '../../state/settings/optics_settings_state.dart';
import '../../widgets/page_with_stop.dart';
import '../../widgets/settings/section_load_state.dart';
import '../../state/settings/site_settings_state.dart';
import '../../util/gps_site_fill.dart';
import '../../util/friendly_error.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/reduce_motion.dart';
import '../../widgets/ara_mark.dart';
import '../../widgets/emergency_stop_button.dart';
import '../../widgets/equipment/equipment_glyphs.dart';
import '../../state/equipment/safety_monitor_state.dart';
import '../../models/switch_device.dart';
import '../../state/equipment/switch_state.dart';
import '../../state/faults/faults_state.dart';
import '../../widgets/status_indicator.dart'
    show StatusBlink, StatusDot, StatusLevel;
import '../../widgets/equipment/equipment_status_chip.dart';
import '../../widgets/equipment/guider_chip.dart'
    show guiderChipLevel, guiderStatusLevel;
import '../../widgets/equipment_chip.dart'
    show BannerButton, BannerMark, EquipmentChipBanner, EquipmentChipTiles, EquipmentChipCompact, EquipmentChipHideDisconnected;
import '../../widgets/imaging/frame_viewer.dart';
import '../../widgets/imaging/guiding_strip.dart';
import '../../widgets/imaging/histogram_curve.dart';
import '../../widgets/imaging/histogram_strip.dart' show frameHistogramProvider;
import '../../widgets/sky_atlas/over_sky.dart';
import '../../widgets/sky_atlas/sky_slot.dart';
import '../../widgets/sky_atlas/stellarium_view.dart';
import '../../widgets/sky_atlas/target_preview.dart'
    show SurveyThumb, surveyPicture;
import '../../widgets/shutdown_button.dart';
import '../../widgets/switch_look.dart';
import '../../widgets/version_mismatch_warning.dart';
import '../library/image_library_screen.dart';
import '../settings/settings_shell.dart';
import '../stats/stats_dashboard_screen.dart';
import '../shell_listeners.dart';
import 'simple_preflight.dart';
import 'simple_device_windows.dart';
import 'simple_linked_pages.dart';
import 'simple_rig_storage.dart';
import 'simple_rig_notices.dart';
import 'simple_rig_prompts.dart';
import '../../state/notifications/rig_notices_state.dart';
import '../../widgets/imaging/diagnostic_panel.dart';
import '../../widgets/imaging/fault_panel.dart';
import '../../widgets/notifications/notification_center.dart';
import '../../state/focus/guide_focus_state.dart' show guideFocusProvider;
import '../../state/settings/phd2_settings_state.dart'
    show Phd2Settings, phd2SettingsProvider;
import 'simple_message_pills.dart'
    show simpleMessagesWholeWidth, SimpleMessageFold, kSimpleMessageHeight, simpleMessagesFold;
import 'simple_status_card.dart';
import '../album/sky_album_screen.dart';
import '../../state/sky_atlas/dso_catalog_state.dart'
    show bundledCatalogProvider;
import '../../state/album/album_art.dart';
import '../../state/album/album_matching.dart' show skyPickArt;
import '../../widgets/album/album_card.dart' show albumCardAspect;
import 'simple_devices_empty.dart';
import 'simple_plan_panel.dart';
import 'simple_preview_panel.dart';
import 'simple_rig_card.dart';
import 'simple_sky_goto.dart';
import 'simple_wallpaper.dart';
import '../../widgets/equipment/mount_home_question.dart';

/// Inset from the frame edge and between panels.
const double kSimpleInset = 16;

/// Height of the status strip and of the bottom stats panels.
const double kSimpleBarHeight = 56;

/// Width of the left and right rails.
const double kSimpleRailWidth = 72;

/// A device window's width (at 1x text), and the widest rail menu's (the
/// mode grid with its padding): together they say whether both fit.
const double kSimpleDeviceWindowWidth = 360;

/// The Mount window holds its rows and the direction pad side by side (#1649).
const double kSimpleMountWindowWidth = 640;
const double kSimpleWidestPopover = 316;

/// The status card's widest, and the message pills' (a page pushed over the
/// shell, the safety alarm).
const double kSimpleMessagesMaxWidth = 420;

/// The Connect to your rig card's narrowest between the rails: its width in a
/// 320 px window, where its longest words were checked (#1559).
const double kSimpleRigCardMinWidth = 288;

/// The Preflight strip's or offer's row before it is measured.
const double kSimplePreflightRowHeight = 56;

/// Side of the compact Stop at the bottom right.
const double kSimpleStopSize = 60;

/// The rail-foot Stop's height (#1911); grows with the rails.
const double kSimpleRailFootHeight = 60;

/// The modes, in the decided order.

/// The one popover open beside a rail, if any. [settings] is the chip's: the
/// current mode's options (Preview's exposure, Focus's panel).
/// [menu] is the top bar's Settings menu, [notices] its bell's list.
enum _Popover {
  none,
  modes,
  settings,
  queue,
  menu,
  search,
  notices,
  ara,

  /// An upright phone's Gear panel: every device in place of the strip's icons.
  gear;

  /// Opens in the device window's top-left corner, so the two never stay up
  /// together, at any width (#1674).
  bool get topLeft => this == search || this == ara;

  /// A mode's own panel; the others come from the banner or the menu button.
  bool get ofMode => this == settings || this == queue;
}

/// Simple Mode (ALP-4810): the latest frame fills the window and only the
/// shutter is always out. A right rail holds the mode (tap for the five
/// modes), a settings chip, the shutter and Stop; a left rail holds Info and
/// the Library; guiding and the histogram run along the bottom once they
/// have data; a small status sits top-left. Settings and modes open
/// beside the rail and close with a tap on the image. Tapping the image with
/// nothing open hides everything (the immersive view).
///
/// All five modes stay here: Settings (the gear's menu, ⌘, a device dot, Open
/// Storage) opens over Simple Mode. The way out is the strip's Full UI button.
class SimpleShell extends ConsumerStatefulWidget {
  const SimpleShell({
    super.key,
    this.planetarium = const StellariumView(bare: true),
  });

  /// Shown only when Sky is asked for, over a frame or over the wallpaper;
  /// tests pass a stand-in for the webview.
  final Widget planetarium;

  @override
  ConsumerState<SimpleShell> createState() => _SimpleShellState();
}

/// What Info keeps on a phone held sideways: its numbers and Solve frame.
const _kInfoRoom = 100.0;

class _SimpleShellState extends ConsumerState<SimpleShell> {
  bool _clean = false;

  /// The planetarium on demand (the left rail's Sky), over any frame.
  bool _sky = false;

  // The Sky Map asked for but not drawn yet: shown anyway when this runs out.
  Timer? _skyWait;
  bool _skyWaitOver = false;

  /// The wallpaper stood in for a sky that was still loading: it fades out.
  bool _skyCurtain = false;
  late bool _hadFrame;

  /// The Sky Map made way for this polar align run's picture: opened again,
  /// it stays, whatever screen is looked at meanwhile.
  late bool _polarMadeWay;
  _Popover get _popover => _open;
  _Popover _open = _Popover.none;

  // One from the banner alone keeps the panel under it: a mode's panel takes
  // that place, and closing it must not show an older one.
  set _popover(_Popover p) {
    _open = p;
    if (p == _Popover.none || p.ofMode) _under = _Popover.none;
  }

  /// On a phone held sideways, the mode's panel that one from the banner was
  /// opened over: it waits underneath and is there again when that closes.
  _Popover _under = _Popover.none;

  /// Turned upright with a device window over the mode's panel: that waits
  /// under it still, or two sheets would stand on each other.
  bool _waits = false;

  bool get _side => phoneIsSideways(context);

  /// The mode's panel is hidden by a window or by one from the banner.
  bool get _modeCovered =>
      (_device != null && (_side || _waits)) ||
      (_side && _popover != _Popover.none && !_popover.ofMode);

  /// The phone's STOP: one widget that moves between the deck, the sideways
  /// bar and the full picture, so a hold goes on through all of them.
  /// Only one of the three is built at a time: two would share the key.
  final _stopKey = GlobalKey(debugLabel: 'phone STOP');

  /// Closes a panel from the banner or the menu button.
  void _closePopover() {
    _popover = _popover.ofMode ? _Popover.none : _under;
  }

  /// Queue's sheet (its state is the Queue Screen's): open to add or edit.
  bool get _adding => ref.read(simpleQueueSheetProvider).adding;
  String? get _editing => ref.read(simpleQueueSheetProvider).editing;

  /// The queue panel's Add target and edit: the sheet over everything.
  void _openSheet({int? edit}) => setState(() {
    ref.read(simpleQueueSheetProvider.notifier).open(edit: edit);
    _popover = _Popover.none;
  });

  void _closeSheet() {
    ref.read(simpleQueueSheetProvider.notifier).close();
    // A discard question can't outlive the edit it was about: its Discard
    // would replay a stale tap.
    if (_discardAsk case final id?) {
      ref.read(simpleMessagesProvider.notifier).dismiss(id);
      _discardAsk = null;
    }
  }

  /// The rails' and the Preflight row's heights, measured after each frame:
  /// the message pills start under the Preflight row (its words wrap on a
  /// narrow window) and stop above the left rail; the right rail's panels
  /// hang from its top and stop above the plan squares.
  double _leftRailHeight = 0;
  double _rightRailHeight = 0;
  double _simplePreflightRowHeight = kSimplePreflightRowHeight;
  double _simplePreflightRowWidth = 0;
  double _statusHeight = 0;
  double _messagesHeight = 0;
  double _messagesCardWidth = 0;
  final _messagesKey = GlobalKey();
  final _messageFold = SimpleMessageFold();

  late final PhoneNav _phoneNav;

  /// The sky page was told how much of its top is covered (a phone).
  final _leftRailKey = GlobalKey();
  final _rightRailKey = GlobalKey();
  final _simplePreflightRowKey = GlobalKey();
  final _deckKey = GlobalKey();
  // #1775 — the portrait deck's height; 0 until measured.
  double _deckHeight = 0;
  // The slim row of the picked object beside the framing box; 0 without one.
  final _slimPickKey = GlobalKey();
  double _slimPickHeight = 0;

  void _measure() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final rail = _leftRailKey.currentContext?.size?.height;
    final right = _rightRailKey.currentContext?.size?.height;
    final row = _simplePreflightRowKey.currentContext?.size;
    final deckH = _deckKey.currentContext?.size?.height ?? 0;
    final slimPick = _slimPickKey.currentContext?.size?.height ?? 0;
    final messages = _messagesKey.currentContext?.size;
    if (!mounted) return;
    if ((rail != null && rail != _leftRailHeight) ||
        (right != null && right != _rightRailHeight) ||
        (row != null &&
            (row.height != _simplePreflightRowHeight ||
                row.width != _simplePreflightRowWidth)) ||
        deckH != _deckHeight ||
        slimPick != _slimPickHeight ||
        (messages?.height ?? 0) != _messagesHeight ||
        (messages?.width ?? 0) != _messagesCardWidth) {
      setState(() {
        _leftRailHeight = rail ?? _leftRailHeight;
        _rightRailHeight = right ?? _rightRailHeight;
        _simplePreflightRowHeight = row?.height ?? _simplePreflightRowHeight;
        _simplePreflightRowWidth = row?.width ?? _simplePreflightRowWidth;
        _deckHeight = deckH;
        _slimPickHeight = slimPick;
        _messagesHeight = messages?.height ?? 0;
        _messagesCardWidth = messages?.width ?? 0;
      });
    }
  });

  /// The room for a message in the header of the open sideways panel.
  double _headerRoom = 0;

  void _setHeaderRoom(double room) {
    if (room == _headerRoom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && room != _headerRoom) setState(() => _headerRoom = room);
    });
  }

  void _setStatusHeight(double height) {
    if (mounted && height != _statusHeight) {
      setState(() => _statusHeight = height);
    }
  }

  void _startSimplePreflight() {
    setState(() {
      if (_side || _waits) _device = null;
      _popover = _Popover.settings;
    });
    ref.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.preflight);
  }

  /// Ties the popovers to the right rail's top-left corner.
  final _railLink = LayerLink();

  // The system status bar (clock, battery, Wi-Fi) is hidden while Simple
  // Mode shows and comes back for the full UI; an edge swipe still reveals
  // it briefly (sticky). A no-op on desktop.
  // §61 — the shortcuts only see keys when focus is inside the shell, and
  // the root NightHotkey's autofocus wins first; take focus explicitly once
  // mounted (as AppShell does).
  final _focus = FocusNode(debugLabel: 'SimpleShell');

  /// Item L — the run's start asks "Is the mount at Home?" over this shell.
  late final SimpleRunNotifier _runAsks = ref.read(simpleRunProvider.notifier);

  @override
  void initState() {
    super.initState();
    // Typing builds the card, not the shell: noted here, a turn right after it
    // still finds the card open.
    _rigAddress.addListener(() {
      if (_rigAddress.text.isNotEmpty) _rigCardOpen = true;
    });
    _runAsks.askHome = mountHomeAsk(context, MountHomeAction.plan);
    // Coming from the other look, or after a restart: the Sky Map over a frame
    // that is there already, and the Settings page or device window.
    final place = ref.read(lastPlaceProvider).takeArrival();
    _hadFrame = _sky = place?.sky ?? false;
    _polarMadeWay =
        _sky &&
        ref.read(simpleShowingProvider) == SimpleModeScreen.polarAlign &&
        ref.read(polarAlignLiveProvider).isActive;
    final nav = _phoneNav = ref.read(phoneNavProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) nav.attach(_goFromPage);
    });
    if (place?.panel case final panel?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showSettingsPanel(panel);
      });
    }
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    // Brings the live view notifier up, so a loop the daemon still runs is
    // adopted (the Loop shows as running and its square stops it).
    ref.read(liveViewFrameProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
    ref.listenManual(coolingFanAskDueProvider, (_, due) {
      if (due) unawaited(_askCoolingFan());
    }, fireImmediately: true);
    // #2041 — the rig fills empty optics from the mount (#1994) and the
    // sensor from the main camera when one connects: read them again then.
    // Never written from here: a save sent from a read that had not landed
    // put the rig's sensor back to 0.
    // A reconnect of the same device reads again because the rig reports no
    // capabilities while it is disconnected: never cache them here.
    void readOpticsOnConnect((Object?, String?)? was, (Object?, String?)? now) {
      if (now?.$1 == null || (was?.$1 != null && was?.$2 == now?.$2)) return;
      final api = ref.read(profileApiProvider);
      if (api == null) return;
      // Never a load: that would drop an edit not saved yet. Takes the
      // rig's copy only when its tag moved; failures stay in the section.
      unawaited(ref.read(opticsSettingsProvider.notifier).syncFromServer(api));
    }
    ref.listenManual(mountProvider.select((m) => (m.value?.capabilities, m.value?.deviceId)),
        readOpticsOnConnect, fireImmediately: true);
    ref.listenManual(cameraStatusProvider.select((c) => (c.value?.capabilities, c.value?.deviceId)),
        readOpticsOnConnect, fireImmediately: true);
    // #2044 — kept alive with the shell: a meridian stop shows its pill on any screen.
    ref.listenManual(simpleMountLimitProvider, (_, _) {});
    // Record 0010 — the list of the night is the rig's: read when Simple Mode
    // opens, when the rig answers again, when Plan opens, and when another
    // device starts it or changes it.
    void readQueue() => WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(simpleRunProvider.notifier).readFromRig());
    });
    readQueue();
    ref.listenManual(wsConnectionStateProvider, (was, now) {
      if (now.value == WsConnectionState.connected &&
          was?.value != WsConnectionState.connected) {
        readQueue();
      }
    });
    ref.listenManual(activeServerProvider, (was, now) {
      if (was != null && now != null && was != now) readQueue();
    });
    ref.listenManual(simpleShowingProvider, (was, now) {
      if (now == SimpleModeScreen.plan && was != now) readQueue();
    });
    ref.listenManual(wsEventsProvider, (_, next) {
      final type = next.value?.type;
      if (type == WsEventTypes.sequenceRunItemsChanged ||
          (type == WsEventTypes.sequenceStarted &&
              next.value!.payload['sequence_id'] !=
                  ref.read(simpleRunProvider).sequenceId)) {
        readQueue();
      }
    });
    ref.listenManual(noticeListAskedProvider, (_, _) => unawaited(_openNotices()));
    // #1756 — a Guider start that failed after calibration began: the pill a quick failure shows.
    ref.listenManual(guideStartLateFailureProvider, (_, failed) {
      if (failed != null && mounted) {
        _messages.show(SimpleMessageKind.error, friendlyError(context.l10n, failed), origin: SimpleStatusOrigin.guide);
      }
    });
  }

  /// A message's Review: the bell's list, with any page over the shell closed
  /// first. A page with something unsaved asks about it and may stay.
  Future<void> _openNotices() async {
    final navigator = Navigator.of(context);
    Route<void>? top() {
      Route<void>? found;
      navigator.popUntil((r) {
        found = r;
        return true;
      });
      return found;
    }

    final shell = ModalRoute.of(context);
    for (var page = top(); page != shell; page = top()) {
      await navigator.maybePop();
      if (!mounted || top() == page) break;
    }
    if (!mounted) return;
    setState(() => _clean = false);
    if (_popover != _Popover.notices) _toggle(_Popover.notices);
  }

  /// #1559 — on a narrow window, the rig card opened from its bar.
  bool _rigCardOpen = false;

  /// Set by build: that card has Info's place on a phone.
  bool _rigCardOverInfo = false;
  final _rigCardKey = GlobalKey();

  /// What is typed in its address field, until the rig is back.
  final _rigAddress = TextEditingController();

  /// #1559 — the bar's Connect, which takes focus back when × closes the card.
  final _rigBarConnect = FocusNode();

  late final _onTop = ref.read(simpleShellOnTopProvider.notifier);
  late SimpleMessagesNotifier _messages;

  // A frame late: providers can't change while the tree builds or unmounts.
  void _publishOnTop(bool onTop) => WidgetsBinding.instance
      .addPostFrameCallback((_) => _onTop.set(onTop));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _publishOnTop(ModalRoute.isCurrentOf(context) ?? true);
    _messages = ref.read(simpleMessagesProvider.notifier);
  }

  @override
  void dispose() {
    final nav = _phoneNav;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => nav.detach(_goFromPage),
    );
    _runAsks.askHome = null;
    _skyWait?.cancel();
    _publishOnTop(false);
    WidgetsBinding.instance.addPostFrameCallback((_) => _messages.dismissQuestions());
    _focus.dispose();
    _rigBarConnect.dispose();
    _rigAddress.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  /// Every settings page (the full UI's), over Simple Mode: from its list
  /// (All settings), or on the page a link picked. Back returns to what was
  /// open here. Its search may close it for a page of Simple Mode's own.
  Future<void> _openSettings(SettingsPlace place) async {
    _settingsUp = true;
    ref.read(settingsPlaceProvider.notifier).show(place);
    final page = await Navigator.of(context).push(
      AraPageRoute<String>(
        icon: Icons.settings_outlined,
        label: (l10n) => l10n.shellSettings,
        builder: (_) => const _SettingsPage(),
      ),
    );
    _settingsUp = false;
    if (page == null || !mounted) return;
    setState(() => _popover = _Popover.none);
    switch (page) {
      case 'action.monitor':
        _openPage(SimplePage.monitor);
      case 'action.library':
        _openPage(SimplePage.library);
      case 'action.album':
        _openPage(SimplePage.album);
      case 'action.stats':
        _openPage(SimplePage.stats);
      case 'action.calibration':
        _pickTab(SimpleModeScreen.calibration);
    }
  }

  /// The settings pages are open: a link on one of them changes the page there.
  bool _settingsUp = false;

  /// The device window open (from its dot), by its Settings panel id, or
  /// null. Separate from [_popover]: it sits top-left and stays open beside a
  /// rail menu when they don't overlap.
  String? _device;

  /// The devices with a window of their own, by their Settings panel id.
  static const _deviceWindows = {
    'eq.camera': SimpleCameraWindow(),
    'eq.mount': SimpleMountWindow(),
    'eq.focuser': SimpleFocuserWindow(),
    'eq.filterwheel': SimpleFilterWheelWindow(),
    'eq.rotator': SimpleRotatorWindow(),
    'eq.switch': SimpleSwitchesWindow(),
    'eq.flat': SimpleFlatPanelWindow(),
    'eq.weather': SimpleWeatherWindow(),
    'eq.safety': SimpleSafetyMonitorWindow(),
    'eq.dome': SimpleDomeWindow(),
    'eq.guider': SimpleGuiderWindow(),
  };

  /// [mode]'s settings on a phone, in the sheet that names it.
  Widget _phoneMode(
    SimpleModeScreen mode,
    SimpleScreenHost host, {
    required bool side,
    required bool preflight,
  }) {
    final screen = SimpleScreen.of(mode);
    // Sideways Preflight's steps are in the header of the step's panel.
    final steps = side && preflight;
    final columns = steps ? 2 : screen.phoneColumns(ref);
    return _PhonePlace(
      side: side,
      width: columns > 1 ? kSidewaysWideWidth : kSidewaysPanelWidth,
      child: PhoneSheet(
        title: (steps ? SimpleModeScreen.preflight : screen.id).labelOf(
          context.l10n,
        ),
        about: screen.phoneAbout(context, ref),
        steps: steps
            ? const SimplePreflightStrip(bare: true)
            : side
            ? screen.phoneSteps(context, ref)
            : null,
        columns: columns,
        onClose: () => setState(() => _popover = _Popover.none),
        child: screen.phonePanel(host),
      ),
    );
  }

  /// The devices whose window has a drawn control beside its rows sideways.
  static const _wideWindows = {
    'eq.mount',
    'eq.focuser',
    'eq.rotator',
    'eq.dome',
  };

  static String _deviceTitle(BuildContext context, String id) {
    final l10n = context.l10n;
    return switch (id) {
      'eq.camera' => l10n.deviceCamera,
      'eq.mount' => l10n.deviceMount,
      'eq.focuser' => l10n.deviceFocuser,
      'eq.filterwheel' => l10n.shellFilterWheel,
      'eq.rotator' => l10n.shellRotator,
      'eq.switch' => l10n.shellSwitches,
      'eq.flat' => l10n.shellFlatPanel,
      'eq.weather' => l10n.shellWeather,
      'eq.safety' => l10n.shellSafetyMonitor,
      'eq.dome' => l10n.shellDome,
      _ => l10n.deviceGuider,
    };
  }

  /// A panel is open over the picture (Info and the guiding graph are not).
  bool get _anyPanel =>
      _device != null || _popover != _Popover.none || _adding;

  /// The row under the sideways banner that the open panel leaves free, from
  /// the banner's left end; null when too little is left to read in. [sky]: over
  /// the Sky Map, how wide the card in its corner is (0 without one).
  ({double left, double width})? _sideSpace(
    double room,
    double scale, {
    required bool runSheet,
    required int modeColumns,
    required bool graph,
    required bool right,
    required bool rigCard,
    double? sky,
  }) {
    final narrow = math.min(room, kSidewaysPanelWidth * scale);
    final wide = math.min(room, kSidewaysWideWidth * scale);
    ({double left, double width})? beside(double panel, {bool left = false}) {
      final width = room - panel - AraSpace.s8;
      // Beside a wide panel a narrower card would break each line in four.
      if (width < (panel == wide ? 240 : 150) * scale) return null;
      return (left: left ? panel + AraSpace.s8 : 0.0, width: width);
    }

    if (_device case final id?) {
      return beside(
        _wideWindows.contains(id)
            ? math.min(room, _kSideWindow * scale)
            : narrow,
        left: true,
      );
    }
    if (runSheet) return beside(wide);
    return switch (_popover) {
      _Popover.ara || _Popover.gear => beside(narrow, left: true),
      _Popover.notices || _Popover.queue => beside(narrow),
      _Popover.settings when modeColumns == 1 => beside(narrow),
      _Popover.settings ||
      _Popover.menu ||
      _Popover.search ||
      _Popover.modes => beside(wide),
      _Popover.none when graph && sky != null => null,
      // Beside the sky page's own buttons.
      _Popover.none when sky != null => _besideSky(
        room,
        sky > 0
            ? sky
            : right || rigCard
            ? narrow
            : 0,
        150 * scale,
      ),
      // These start under the row, or take it while no message needs it.
      _Popover.none when graph => beside(wide) ?? (left: 0.0, width: room),
      _Popover.none when rigCard => (left: 0.0, width: room),
      _Popover.none when right => beside(narrow),
      _Popover.none => (left: 0.0, width: room),
    };
  }

  static ({double left, double width})? _besideSky(
    double room,
    double card,
    double least,
  ) {
    final width =
        room - _kSkyColumn - (card > 0 ? card + AraSpace.s8 : 0);
    return width < least ? null : (left: _kSkyColumn, width: width);
  }

  /// How far left the picture moves for a panel at the right. Not in a window
  /// with height to spare, where the panel covers only its corner.
  double _pictureShift(
    double room,
    ({double left, double width})? space,
    bool graph,
    bool tall,
  ) =>
      tall || space == null || space.left > 0 || graph || space.width >= room
      ? 0
      : (room - space.width) / 2;

  /// The name in the header of the sideways panel that takes the whole row;
  /// null for one without a header.
  String? _sideTitle(SimpleModeScreen shown, bool preflight) {
    final l10n = context.l10n;
    if (_device case final id?) return _deviceTitle(context, id);
    return switch (_popover) {
      _Popover.modes || _Popover.search => null,
      _Popover.menu => l10n.shellSettings,
      _ when preflight => SimpleModeScreen.preflight.labelOf(l10n),
      _Popover.none when !_adding => null,
      _ => shown.labelOf(l10n),
    };
  }

  /// Set while a jump to the Settings tab is turned back (see build).
  bool _restoringTab = false;

  /// ⌘. / Ctrl+.: the showing Screen decides (only Queue stops its run).
  void _stopRun() =>
      SimpleScreen.of(ref.read(simpleShowingProvider)).onStopShortcut(context, ref);

  SimpleModeScreen? _lastShown;

  /// Where the Guider panel opened, so a tab or a routine never moves it.
  final _guiderTop = _HeldTop();

  /// #1700 — a cooling camera and a switch, no fan chosen: a pill asks once.
  Future<void> _askCoolingFan() async {
    if (!await claimCoolingFanAsk(ref.read) || !mounted) return;
    final l10n = context.l10n;
    ref
        .read(simpleMessagesProvider.notifier)
        .show(
          SimpleMessageKind.question,
          l10n.coolingFanAsk,
          origin: SimpleStatusOrigin.camera,
          actions: [
            SimpleMessageAction(l10n.coolingFanNotNow, () {}),
            SimpleMessageAction(
              l10n.coolingFanChoose,
              () => _openFromPill(SimpleStatusOrigin.camera),
            ),
          ],
        );
  }

  /// What the person opens now shows over the messages they had open; a new
  /// one still opens by itself. Nothing to do on a larger window.
  void _foldMessages() => _messageFold.close(
    ref.read(simpleMessagesProvider.notifier),
    ref.read(simpleMessagesProvider),
  );

  /// A tap on the status pill: what it is about, open (user, 2026-11-04).
  void _openFromPill(SimpleStatusOrigin origin) {
    final window = switch (origin) {
      SimpleStatusOrigin.mount => 'eq.mount',
      SimpleStatusOrigin.camera ||
      SimpleStatusOrigin.mainCameraExposure => 'eq.camera',
      SimpleStatusOrigin.focuser => 'eq.focuser',
      SimpleStatusOrigin.filterWheel => 'eq.filterwheel',
      SimpleStatusOrigin.rotator => 'eq.rotator',
      SimpleStatusOrigin.switches => 'eq.switch',
      SimpleStatusOrigin.flatPanel => 'eq.flat',
      SimpleStatusOrigin.dome => 'eq.dome',
      SimpleStatusOrigin.safetyMonitor => 'eq.safety',
      SimpleStatusOrigin.guiderCamera => 'eq.guider',
      _ => null,
    };
    if (window != null) return _openDevice(window);
    // The Polar Aligner's line opens the Polar align Screen, where its block is.
    final mode = SimpleScreen.showing(
        origin == SimpleStatusOrigin.polarAligner ? SimpleStatusOrigin.polar : origin);
    // A Preflight on that step keeps going; anything else switches mode.
    if (ref.read(simpleShowingProvider) != mode) _pickMode(mode);
    setState(() {
      _foldMessages();
      _clean = false;
      // A window would hide what was asked for.
      if (_side || _waits) _device = null;
      _popover = _Popover.settings;
    });
  }

  /// The guider's settings page, over Simple Mode: its camera and mount are
  /// chosen there. Selected by id, as a tap on its dot opens its window.
  void _openGuiderPage() => _openFullPage('eq.guider');

  void _openFullPage(String panel) {
    ref.read(selectedSettingsPanelProvider.notifier).select(panel);
    unawaited(_openSettings(SettingsPlace.page));
  }

  /// A device window, by its id ('eq.mount').
  void _openDevice(String window) => setState(() {
    _foldMessages();
    _clean = false;
    _device = window;
    if (_side) {
      if (!_popover.ofMode) _closePopover();
    } else {
      _popover = _Popover.none;
    }
  });

  /// A page of the left rail or the phone's menu.
  void _openPage(SimplePage page) {
    void push(Widget screen) => unawaited(
      Navigator.of(
        context,
      ).push(AraPageRoute<void>(page: page, builder: (_) => screen)),
    );
    return switch (page) {
      SimplePage.library => _openLibrary(),
      SimplePage.stats => push(const StatsDashboardScreen()),
      SimplePage.album => _openAlbum(),
      SimplePage.monitor => _openMonitor(),
      SimplePage.best => _openBest(),
    };
  }

  /// A page's menu (an upright phone): the page closes and what was picked
  /// opens, as from the deck's own menu.
  void _goFromPage(PhoneGo to) {
    final here = ModalRoute.of(context);
    Navigator.of(context).popUntil((route) => route == here || route.isFirst);
    switch (to) {
      case (:final page?, mode: _):
        _openPage(page);
      case (:final mode?, page: _):
        // Asks first while Plan's sheet holds an unsaved edit.
        _pickTab(mode);
      case _:
        _tapInfo();
    }
  }

  /// The deck's settings chip: the right rail's, in Preflight's two-line form;
  /// sideways, where Preflight's panel names the steps, how far it is.
  String _deckChipLabel(SimpleModeScreen mode, bool preflight) {
    if (preflight && simpleSideways(context, ref)) {
      if (ref.watch(simplePreflightProvider) case final step?) {
        return context.l10n.planCountOf(
          step.index + 1,
          SimplePreflightStep.values.length,
        );
      }
    }
    final label = SimpleScreen.of(mode).caption(context, ref);
    return preflight
        ? '${mode.railLabelOf(context.l10n)}\n${label.split('\n').first}'
        : label;
  }

  /// Monitor (#1724): a tile's long press closes it and opens what owns that
  /// thing. A tile tap only enlarges the tile (#2014).
  void _openMonitor() => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (monitorContext) => PhonePageFrame(
          page: SimplePage.monitor,
          child: SimpleMonitorScreen(
          onOpen: (to) {
            Navigator.of(monitorContext).pop();
            switch (to) {
              case MonitorDestination.queue:
                _openFromPill(SimpleStatusOrigin.plan);
              case MonitorDestination.guider:
                _openFromPill(SimpleStatusOrigin.guide);
              case MonitorDestination.mount:
                _openFromPill(SimpleStatusOrigin.mount);
              case MonitorDestination.safety:
                _openFromPill(SimpleStatusOrigin.safetyMonitor);
              case MonitorDestination.weather:
                _openDevice('eq.weather');
              case MonitorDestination.camera:
                _openDevice('eq.camera');
              case MonitorDestination.focuser:
                _openDevice('eq.focuser');
              case MonitorDestination.sky:
                setState(() => _sky = true);
              case MonitorDestination.frameInfo:
                setState(() => _sky = false);
                ref.read(simpleInfoShownProvider.notifier).set(true);
            }
          },
          ),
        ),
      ),
    ),
  );

  /// Tonight's Best (#1900): a page over the shell like Monitor, not a Screen.
  /// Image this closes it and opens Plan's sheet on the Target; Search and
  /// Set site close it and open what owns them.
  void _openBest() => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (bestContext) => PhonePageFrame(
          page: SimplePage.best,
          child: TonightsBestScreen(
          onBack: () => Navigator.of(bestContext).pop(),
          onImage: (_) {
            Navigator.of(bestContext).pop();
            // The screen already set the selection.
            _imagePick();
          },
          onSearch: () {
            Navigator.of(bestContext).pop();
            _toggle(_Popover.search);
          },
          onShowSky: () {
            Navigator.of(bestContext).pop();
            setState(() {
              _popover = _Popover.none;
              _device = null;
              _sky = true;
            });
          },
          onSetSite: () {
            Navigator.of(bestContext).pop();
            _openMenu(section: 'Rig');
          },
          ),
        ),
      ),
    ),
  );

  void _pickMode(SimpleModeScreen m) {
    if (m == SimpleModeScreen.preflight) return _startSimplePreflight();
    setState(() {
      _foldMessages();
      _popover = _Popover.none;
      if (_side || _waits) _device = null;
    });
    // Picking a mode leaves Preflight.
    ref.read(simpleShowingProvider.notifier).pick(m);
  }

  /// Another mode picked from the grid opens with its panel, so it takes one
  /// tap, not two (user, 2026-11-11; it only switched since 2026-11-02).
  /// Preview keeps the frame clear and Preflight opens its own step panels.
  void _pickFromGrid(SimpleModeScreen m) {
    final from = ref.read(simplePreflightProvider) != null
        ? SimpleModeScreen.preflight
        : ref.read(simpleShowingProvider);
    _pickMode(m);
    if (m != from &&
        m != SimpleModeScreen.preview &&
        m != SimpleModeScreen.preflight) {
      setState(() => _popover = _Popover.settings);
    }
  }

  /// A tab on the right rail: what opening the modes did first (the discard
  /// question, the sheet closed), then the pick itself.
  void _pickTab(SimpleModeScreen m, {bool discarded = false}) {
    if (!discarded && _askDiscard(() => _pickTab(m, discarded: true))) return;
    if (_adding) setState(_closeSheet);
    _pickFromGrid(m);
  }

  /// The Settings sheet's section to open on (a search hit names one).
  String _menuSection = 'Rig';

  /// On a phone held sideways, the row of Rig that it opens on.
  String? _menuRow;

  /// Settings opened by itself, on no section in particular.
  bool _menuList = true;

  /// Counts Open Storage jumps: the Rig page scrolls to Storage and the new
  /// key rebuilds the sheet when it is already open.
  int _revealStorage = 0;

  /// Open Storage's one scroll: only the sheet it opens jumps to Storage.
  bool _revealStoragePending = false;

  /// Keys 1 to 6 pick a mode, the arrows walk the modes (wrapping): never while
  /// a text field has focus. A key it
  /// does not take is left `ignored`, so a field still gets its digits and
  /// arrows.
  KeyEventResult _railKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      return _escape();
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    const digits = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
    ];
    final key = event.logicalKey;
    final digit = digits.indexOf(key);
    final back =
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft;
    final forward =
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowRight;
    if (digit < 0 && !back && !forward) return KeyEventResult.ignored;
    final typing =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>() !=
        null;
    if (typing) return KeyEventResult.ignored;
    // In the menu the arrows move the focus.
    if (digit < 0 && _popover == _Popover.modes) return KeyEventResult.ignored;
    final at = railOrder.indexOf(ref.read(simpleShowingProvider));
    final n = railOrder.length;
    _pickTab(
      digit >= 0
          ? railOrder[digit]
          : railOrder[((at < 0 ? 0 : at) + (back ? n - 1 : 1)) % n],
    );
    return KeyEventResult.handled;
  }

  /// Escape closes the sheet in front. The mount pad takes it first, where it
  /// stops the mount; in a field it ends the typing, in the search it closes it.
  KeyEventResult _escape() {
    final field =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>() !=
        null;
    if (field && _popover != _Popover.search) {
      _focus.requestFocus();
      return KeyEventResult.handled;
    }
    return _closeFront() ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// What is open over Plan's sheet or in its place: Escape closes it first.
  final _steps = <State<SheetStep>>[];

  /// Closes what its × would, in front of the rest: false when nothing is open.
  bool _closeFront({bool discarded = false}) {
    if (!_anyOpen) return false;
    if (_device == null && _popover == _Popover.none && !_adding) {
      final graph = ref.read(simpleGuideGraphShownProvider.notifier);
      if (_anyOverInfo) {
        graph.set(false);
      } else {
        ref.read(simpleInfoShownProvider.notifier).set(false);
      }
      return true;
    }
    // A small sheet over Plan, or a form in its place, closes alone.
    if (_device == null &&
        (_popover == _Popover.none || _popover.ofMode) &&
        SheetSteps.close(_steps)) {
      _focus.requestFocus();
      return true;
    }
    // An edit asks first, unless it only waits under what closes.
    if (!discarded &&
        _device == null &&
        _popover == _Popover.none &&
        _askDiscard(() => _closeFront(discarded: true))) {
      return true;
    }
    setState(() {
      if (_device != null) {
        _device = null;
      } else if (_popover != _Popover.none) {
        _closePopover();
      } else {
        _closeSheet();
      }
    });
    _focus.requestFocus();
    return true;
  }

  /// [section] to open on; null opens on Rig, and on an upright phone on the
  /// list of sections.
  void _openMenu({String? section, String? row}) {
    _menuSection = section ?? 'Rig';
    _menuRow = row;
    _menuList = section == null;
    _toggle(_Popover.menu);
  }

  void _showSettings() {
    if (_popover != _Popover.menu) _openMenu();
  }

  /// Settings at Devices, from a warning that may show over Settings: unlike
  /// the gear, never closes it. A new key moves a sheet that is on another page.
  void _showDevices() {
    if (_popover != _Popover.menu) return _openMenu(section: 'Devices');
    setState(() {
      _foldMessages();
      _menuSection = 'Devices';
      _menuList = false;
      _revealStorage++;
    });
  }

  /// #1562 — the rigs the Rig setup sheet already opened for, in this shell mount.
  final _rigSetupOpened = <String>{};

  /// #1562 — Settings at the Rig page, from the Rig setup sheet: opens it and
  /// never closes one that is already up.
  void _showRigPage() {
    if (_popover == _Popover.menu) {
      setState(() {
        _menuSection = 'Rig';
        _menuList = false;
      });
    } else {
      _openMenu(section: 'Rig', row: 'site');
    }
  }

  /// #2041 — Settings › Rig scrolled to the telescope rows, a frame late so
  /// the page is up.
  void _showRigOptics() {
    // Sideways they are a page of their own.
    if (_side) {
      if (_popover != _Popover.menu) return _openMenu(section: 'Optics');
      setState(() {
        _menuSection = 'Optics';
        _menuList = false;
      });
      return;
    }
    _showRigPage();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _ThisRig._reveal(_ThisRig.opticsKey, 0),
    );
  }

  /// A search hit, opened where it lives in Simple Mode.
  void _openHit(SimpleSearchHit hit, {bool discarded = false}) {
    // A page, or Settings, covers a panel that waits; the rest takes its place.
    final covers =
        (hit is SimpleSettingHit && hit.section != 'Guide') ||
        hit is SimpleAllSettingsHit ||
        hit is SimpleImageHit;
    if (_side && _adding && !covers) {
      if (!discarded && _askDiscard(() => _openHit(hit, discarded: true))) {
        return;
      }
      _closeSheet();
    }
    setState(() {
      if (covers) return _closePopover();
      _popover = _Popover.none;
    });
    switch (hit) {
      case SimpleSkyHit(:final suggestion):
        // As Plan's search: the sky, pointed at it, its card offering Image this.
        setState(() => _sky = true);
        ref
            .read(planetariumSelectionProvider.notifier)
            .set(
              simplePickDso(
                ref,
                suggestion.dso,
                designation: suggestionDesignation(suggestion),
              ),
            );
        ref.read(planetariumSearchProvider.notifier).search(suggestion.label);
      case SimpleCoordinatesHit(:final text):
        _typeTarget(text);
      case SimpleSettingHit(section: 'Guide'):
        _pickMode(SimpleModeScreen.guide);
      case SimpleSettingHit(:final section, :final title):
        final (page, row) = _side && section == 'Rig'
            ? _rigRow(title)
            : (section, null);
        _openMenu(section: page, row: row);
      case SimpleModeHit(:final mode, :final focusOffsets):
        if (focusOffsets) simpleOpenFocusOffsets(ref);
        _pickMode(mode);
      case SimpleAllSettingsHit():
        unawaited(_openSettings(SettingsPlace.list));
      case SimpleLookHit():
        _leaveForFullUi();
      case SimpleImageHit(:final target):
        ref.read(libraryFilterProvider.notifier).setQuery(target);
        _openLibrary();
    }
  }

  /// Where the setting [title] of the Rig page is on a phone held sideways,
  /// whose rows open in place: its page, and the row.
  (String, String?) _rigRow(String title) {
    final l = context.l10n;
    if ({
      l.searchSettingAperture,
      l.searchSettingFocalLength,
      l.shellGuideFocalLength,
      l.shellGuidePixelSize,
    }.contains(title)) {
      return ('Optics', null);
    }
    if ({
      l.searchSettingLatitude,
      l.searchSettingLongitude,
      l.searchSettingElevation,
      l.searchSettingLocationTime,
      l.searchSettingPermanentPier,
    }.contains(title)) {
      return ('Rig', 'site');
    }
    return (
      'Rig',
      title == l.searchSettingStorage
          ? 'storage'
          : title == l.searchSettingLogs
          ? 'logs'
          : title == l.searchSettingVersions
          ? 'versions'
          : null,
    );
  }

  /// Coordinates typed in the search: Plan's sheet on its form.
  void _typeTarget(String text, {bool discarded = false}) {
    if (!discarded && _askDiscard(() => _typeTarget(text, discarded: true))) {
      return;
    }
    ref.read(simpleTypedCoordinatesProvider.notifier).set(text);
    _imagePick();
  }

  /// The Image Library. A session's two actions open Simple Mode's own
  /// Calibration and Plan, not the full UI's Run tab.
  void _openLibrary() => unawaited(
    Navigator.of(context).push(
      AraPageRoute<void>(
        page: SimplePage.library,
        builder: (libraryContext) => ImageLibraryScreen(
          onCalibrate: (session) {
            Navigator.of(libraryContext).pop();
            _pickMode(SimpleModeScreen.calibration);
            ref
                .read(simpleCalibrationTabProvider.notifier)
                .set(SimpleCalibrationTab.flats);
            ref.read(simpleCalibrationPickProvider.notifier).pick(session.id);
            setState(() => _popover = _Popover.settings);
          },
          onResume: (session) => _planAgain(libraryContext, session.targetName),
        ),
      ),
    ),
  );

  /// Resume Target: Plan's sheet on the target [name] of an earlier night. Its
  /// place in the sky is the one searched or typed for it, else the catalog's.
  /// Nothing is queued.
  Future<void> _planAgain(BuildContext libraryContext, String name) async {
    // The Library is open over this shell, so both lists may load first.
    final saved = await ref.read(customTargetsProvider.future);
    await ref.read(bundledCatalogProvider.future);
    if (!mounted || !libraryContext.mounted) return;
    final key = designationKey(name);
    final own = saved.where((t) => designationKey(t.name) == key).firstOrNull;
    final dso = own == null
        ? ref.read(bundledNameIndexProvider).lookupOrContains(name)
        : PlanningDso(
            id: name,
            name: name,
            type: '',
            magnitude: null,
            raDeg: own.raDeg,
            decDeg: own.decDeg,
          );
    final sel = dso == null
        ? null
        : simplePickDso(
            ref,
            dso,
            designation: name,
            typed: own?.source == 'typed',
          );
    Navigator.of(libraryContext).pop();
    if (sel == null) {
      _messages.show(
        SimpleMessageKind.error,
        context.l10n.libraryTargetUnknown(name),
      );
      return;
    }
    ref.read(planetariumSelectionProvider.notifier).set(sel);
    _imagePick();
  }

  /// The Sky Album; a card's action closes it and opens Plan's sheet with
  /// the card's object picked, as Image this does from the sky, named by the
  /// card's label. Nothing is queued.
  void _openAlbum() => unawaited(
    Navigator.of(context).push(
      AraPageRoute<void>(
        page: SimplePage.album,
        builder: (albumContext) => SkyAlbumScreen(
          onImageTarget: (d, label) {
            // Read while the album still watches the ranker (it auto-disposes).
            final sel = simplePickDso(ref, d, designation: label);
            Navigator.of(albumContext).pop();
            ref.read(planetariumSelectionProvider.notifier).set(sel);
            _imagePick();
          },
        ),
      ),
    ),
  );

  /// Image this, from the sky's card or the album: Plan's sheet on the
  /// selection.
  void _imagePick() => setState(() {
    final shown = ref.read(simpleShowingProvider);
    // From the run alone (#1898): the pick lands on Plan, where build sees the run.
    final runActive =
        ref.read(sequenceRunStateProvider).value?.state?.isActive ?? false;
    // Plan shows already in Preflight's plan step; from any other screen the
    // pick goes to Plan and leaves Preflight.
    if (shown != SimpleModeScreen.plan) {
      ref.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.plan);
    }
    // An edit left open is over: the sheet plans the pick.
    _closeSheet();
    // Over a run, the sheet adds to its queue.
    _popover = runActive ? _Popover.none : _Popover.settings;
    ref.read(simpleQueueSheetProvider.notifier).pick(overRun: runActive);
    _sky = false;
  });

  int? _discardAsk;

  /// A tap that would close the sheet over an edit with unsaved rows asks
  /// first (#1572): returns true when it asked, [go] being the tap to carry
  /// on with after Discard.
  bool _askDiscard(VoidCallback go) {
    final edited = ref.read(simpleRunProvider).targetNamed(_editing);
    if (!_adding || edited == null) return false;
    final saved = edited.steps;
    final rows = ref.read(simpleRunPlanProvider);
    // Save stores the gain too: compared with what the sheet opened with.
    final gain = ref.read(simpleRunGainProvider);
    final dirty =
        gain != ref.read(simpleRunGainProvider.notifier).seeded ||
        ref.read(simpleRunUnframeProvider) ||
        rows.length != saved.length ||
        [
          for (var i = 0; i < rows.length; i++)
            rows[i].filterName != saved[i].filterName ||
                rows[i].exposureSeconds != saved[i].exposureSeconds ||
                rows[i].frameCount != saved[i].frameCount,
        ].any((d) => d);
    if (!dirty) return false;
    final messages = ref.read(simpleMessagesProvider.notifier);
    if (ref.read(simpleMessagesProvider).any((m) => m.id == _discardAsk)) {
      messages.raise(_discardAsk!);
      return true;
    }
    final l10n = context.l10n;
    _discardAsk = messages.show(
      SimpleMessageKind.question,
      l10n.shellDiscardEditQuestion(edited.name),
      urgent: true,
      // The pill fills its last action: the safe answer, not the destructive one.
      actions: [
        SimpleMessageAction(l10n.shellDiscard, go),
        SimpleMessageAction(l10n.shellKeepEditing, () {}),
      ],
    );
    return true;
  }

  void _leaveForFullUi({bool discarded = false}) {
    if (!discarded && _askDiscard(() => _leaveForFullUi(discarded: true))) {
      return;
    }
    unawaited(switchLook(context));
  }

  void _toggle(_Popover p, {bool discarded = false}) {
    // The chip brings the mode's panel, or an edit, back from under what
    // covers it. It closes one only from in front.
    if (p == _Popover.settings && _modeCovered) {
      return setState(() {
        _foldMessages();
        _device = null;
        _popover = _adding ? _Popover.none : p;
      });
    }
    // Sideways one from the banner covers the sheet and closes nothing.
    if (!discarded &&
        !(_side && !p.ofMode) &&
        _askDiscard(() => _toggle(p, discarded: true))) {
      return;
    }
    setState(() => _toggleNow(p));
  }

  void _toggleNow(_Popover p) {
    _foldMessages();
    if (_side && (!_adding || !p.ofMode)) {
      _device = null;
      if (p.ofMode) {
        _popover = _popover == p ? _Popover.none : p;
      } else if (_popover == p) {
        _closePopover();
      } else {
        if (_popover.ofMode) _under = _popover;
        _popover = p;
      }
      return;
    }
    // One sheet at a time.
    _device = null;
    // The sheet opened from the queue's Add target / edit outranks every
    // popover, so a rail tap closes it first (it used to stay up for good on
    // a touchscreen, user 2026-11-03); the chip, which opens that sheet, just
    // closes it.
    if (_adding) {
      _closeSheet();
      _popover = p == _Popover.settings ? _Popover.none : p;
      return;
    }
    _popover = _popover == p ? _Popover.none : p;
  }

  /// A jump to the Settings page [panel]: a device opens its own window and
  /// Storage opens Rig with its block in view; the other panels get the full
  /// Settings page over Simple Mode.
  void _showSettingsPanel(String panel) {
    if (_deviceWindows.containsKey(panel)) {
      // The dot again closes it; another device's dot swaps it.
      setState(() {
        _foldMessages();
        _device = _device == panel ? null : panel;
        // One sheet at a time.
        if (_side) {
          if (!_popover.ofMode) _closePopover();
        } else if (_device != null) {
          _popover = _Popover.none;
        }
      });
    } else if (panel == 'img.optics') {
      // Simple Mode's own telescope rows, on Rig.
      setState(() => _device = null);
      _showRigOptics();
    } else if (panel == 'session.storage') {
      setState(() {
        _foldMessages();
        _device = null;
        _menuSection = 'Rig';
        _menuList = false;
        _revealStorage++;
        _revealStoragePending = true;
        _popover = _Popover.menu;
      });
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _revealStoragePending = false,
      );
    } else {
      unawaited(_openSettings(SettingsPlace.page));
    }
  }

  /// A tap on the image closes what's open, or else toggles the immersive
  /// view (only once there is a frame to look at).
  /// Whether any window is open (a device window, a rail menu, Plan's sheet
  /// or the Info tiles): a tap on the background closes them all.
  /// Info that waits under the card that offers the rig is not open.
  /// Nor is what the full picture hides: a tap brings the controls back.
  bool get _anyOpen =>
      !(_clean && !_sky && _hadFrame) &&
      (_anyOverInfo ||
          (ref.read(simpleInfoShownProvider) && !_rigCardOverInfo));

  void _tapImage(bool hasFrame, {bool discarded = false}) {
    if (!discarded && _askDiscard(() => _tapImage(hasFrame, discarded: true))) {
      return;
    }
    setState(() {
      if (_anyOpen) {
        // On a phone Info waits under what this closes: it shows then.
        if (!(simpleMessagesFold(context) && _anyOverInfo)) {
          ref.read(simpleInfoShownProvider.notifier).set(false);
        }
        _closeOverInfo();
      } else if (hasFrame) {
        _clean = !_clean;
      }
    });
  }

  bool get _anyOverInfo =>
      _device != null ||
      _popover != _Popover.none ||
      _adding ||
      // Asked for, and there: it leaves by itself when guiding ends.
      (ref.read(simpleGuideGraphShownProvider) &&
          (ref.read(guiderStatusProvider).asData?.value?.isBusy ?? false));

  void _closeOverInfo() {
    _device = null;
    _popover = _Popover.none;
    _closeSheet();
    ref.read(simpleGuideGraphShownProvider.notifier).set(false);
  }

  /// The phone menu's Info: over something open it shows Info in its place.
  void _tapInfo({bool discarded = false}) {
    if (!discarded && _askDiscard(() => _tapInfo(discarded: true))) return;
    final info = ref.read(simpleInfoShownProvider.notifier);
    if (!_anyOverInfo && !_rigCardOpen) return info.toggle();
    setState(() {
      _closeOverInfo();
      _rigCardOpen = false;
    });
    info.set(true);
  }

  /// The bar's Connect: the rig card, in place of what is open.
  void _openRigCard({bool discarded = false}) {
    if (!discarded && _askDiscard(() => _openRigCard(discarded: true))) return;
    setState(() {
      _foldMessages();
      _closeOverInfo();
      // Back while Discard was being asked: nothing to offer.
      _rigCardOpen = !ref.read(serverLinkUpProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    // The profile's site and telescope (Rig, Polar align's hemisphere, plate
    // solving): otherwise only the full UI's panels load them.
    ref.watch(planningSettingsBootstrapProvider);
    // A jump to Settings (a device dot, Open Storage) opens it over Simple
    // Mode and puts the tab back, so the next jump is a change again; any
    // other tab jump still leaves for the full UI.
    ref.listen(selectedTabIndexProvider, (previous, next) {
      // Not while the switch to the full UI sets its tab.
      if (_restoringTab || !ref.read(simpleModeActiveProvider)) return;
      if (next == kOptionsTabIndex) {
        _restoringTab = true;
        ref
            .read(selectedTabIndexProvider.notifier)
            .select(previous ?? kLiveTabIndex);
        _restoringTab = false;
        if (_settingsUp) return;
        _showSettingsPanel(ref.read(selectedSettingsPanelProvider));
        return;
      }
      // Companion Mode has no full UI to leave for: stay here.
      if (ref.read(companionModeProvider)) return;
      ref.read(simpleModeProvider.notifier).set(false);
    });
    // Fetched once per rig, so the Ara sheet has its versions on its first frame.
    ref.listen(daemonVersionsProvider, (_, _) {});
    // A pill's answer opens a mode with its panel (Polar align first).
    // Framing asks for the pick's row, not for an old question or refusal of Go
    // to; a mount on its way keeps its card.
    ref.listen(skyImageThisProvider, (_, _) => _imagePick());
    ref.listen(planFramingProvider.select((f) => f.on), (_, on) {
      if (on) ref.read(skyGoToProvider.notifier).cancel();
    });
    ref.listen(simpleOpenModeProvider, (_, next) {
      switch (next?.mode) {
        case final mode?:
          _pickTab(mode);
        // Upright, a pill never shows over an open panel: close it.
        case null when next != null && simpleUpright(context, ref):
          setState(() {
            _device = null;
            _popover = _Popover.none;
            _closeSheet();
          });
        case null:
          break;
      }
    });
    // Preflight opens each step on its panel, and ends on the plan.
    ref.listen(simplePreflightProvider, (previous, next) {
      if (previous == null && next == null) return;
      final panel = next == null ? _Popover.none : _Popover.settings;
      setState(() {
        // Sideways one from the banner stays open over the step.
        if (_side && _popover != _Popover.none && !_popover.ofMode) {
          _under = panel;
        } else {
          _popover = panel;
        }
      });
    });
    for (final screen in SimpleScreen.all) {
      screen.listen(context, ref);
    }
    // Queue's sheet opening or closing reshapes the layout.
    ref.watch(simpleQueueSheetProvider);
    final pilot = ref.watch(simplePreflightProvider);
    final shown = ref.watch(simpleShowingProvider);
    ref.watch(guiderPollProvider);
    // The Screen that stopped showing tidies up (Focus: a pill asks for the mask).
    final left = _lastShown;
    if (left != null && SimpleScreen.of(left) != SimpleScreen.of(shown)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) SimpleScreen.of(left).onLeave(context, ref);
      });
    }
    _lastShown = shown;
    final screenFrame = SimpleScreen.of(shown).frame(ref);
    final frameCaption = SimpleScreen.of(shown).frameCaption(ref);
    // The guide camera's picture takes taps for its stars beside Preview's own
    // settings, where its loop is started; a focus picture takes them, and a
    // pinch, beside the readout it belongs to.
    final pickingStar =
        screenFrame != null &&
        (screenFrame is SimpleGuideStarFrame ||
            shown == SimpleModeScreen.focus) &&
        _popover == _Popover.settings &&
        _device == null &&
        !_adding &&
        // On a phone Info only waits under the settings.
        (simpleMessagesFold(context) || !ref.watch(simpleInfoShownProvider));
    // On the guide camera only its own frames count: the main camera's last
    // one would read as the guide camera's.
    final guidePreview = simpleShowsGuidePreview(ref);
    final hasFrame =
        screenFrame != null ||
        (!guidePreview &&
            (ref.watch(lastCapturedFrameIdProvider) != null ||
                ref.watch(liveViewControllerProvider)));
    // The first frame takes the screen back from a Sky opened before it.
    // So does Polar align's own, once a run, whatever was shot before it: the
    // knobs are turned by it. Only there: Plan opens the Sky to pick a target,
    // and its Live Stack must not close it.
    ref.listen(polarAlignLiveProvider.select((l) => l.isActive), (_, active) {
      if (!active) _polarMadeWay = false;
    });
    final polarPicture =
        shown == SimpleModeScreen.polarAlign && screenFrame != null;
    if (polarPicture ? !_polarMadeWay : hasFrame && !_hadFrame) _sky = false;
    _hadFrame = hasFrame;
    if (polarPicture) _polarMadeWay = true;
    ref
        .read(lastPlaceProvider)
        .simpleShows(
          sky: _sky,
          panel: () =>
              _device ??
              (_settingsUp || _popover == _Popover.menu
                  ? ref.read(selectedSettingsPanelProvider)
                  : null),
        );
    final showSky = _sky || !hasFrame;
    // No frame and no sky asked for: the wallpaper (#1602).
    final wallpaper = !_sky && !hasFrame;
    final skyAsked = showSky && !wallpaper;
    if (!skyAsked) {
      _skyWait?.cancel();
      _skyWait = null;
      _skyWaitOver = false;
    } else if (!_skyWaitOver && _skyWait == null) {
      _skyWait = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _skyWaitOver = true);
      });
    }
    final skyShown =
        skyAsked && (ref.watch(planetariumReadyProvider) || _skyWaitOver);
    if (skyAsked && !skyShown) {
      _skyCurtain = true;
    } else if (!skyAsked || reduceMotionOf(context)) {
      _skyCurtain = false;
    }
    final linkUp = ref.watch(serverLinkUpProvider);
    // Shut down or restarted by a person: nothing to connect to now, and the
    // shutdown window says how far it is.
    final noRig = !linkUp && !ref.watch(rigLeavesProvider);
    // #1559 — the next drop starts with the bar again.
    ref.listen(serverLinkUpProvider, (_, up) {
      if (up) {
        _rigCardOpen = false;
        _rigAddress.clear();
      }
    });
    final panels = !_clean || showSky;
    // Every mode reads the sequencer (the plan squares, the status pill), so
    // opening Simple Mode adopts a run in progress; only Plan acts on it.
    // Selects, not the whole run state: progress frames arrive every few
    // seconds and would rebuild the whole screen.
    final screen = SimpleScreen.of(shown);
    final screenHost = SimpleScreenHost(
      onAddTarget: () => _openSheet(),
      onEditTarget: (i) => _openSheet(edit: i),
      editing: _editing,
      onShowSky: () => setState(() => _sky = true),
      onPickInSky: () => setState(() {
        _sky = true;
        _popover = _Popover.none;
        _closeSheet();
      }),
      onSheetDone: () => setState(() {
        _popover = _Popover.none;
        _closeSheet();
      }),
      onSeeAll: _openBest,
      onMonitor: _openMonitor,
      onGuiderPage: _openGuiderPage,
    );
    final sheet = screen.overlay(screenHost);
    final runActive =
        sheet != null &&
        ref.watch(
          sequenceRunStateProvider.select(
            (s) => s.value?.state?.isActive ?? false,
          ),
        );
    final run = ref.watch(simpleRunProvider);
    final planSquares =
        ref.watch(
          sequenceRunStateProvider.select((s) => simpleRunPhase(run, s.value)),
        ) !=
        SimpleRunPhase.none;
    // #1777 — upright, the strip stays one row while devices show (the icons
    // swipe); with none, the note takes a row of its own so it shows whole at
    // any text size.
    final deck = simpleUpright(context, ref);
    // A phone held sideways: the banner, and one bar down the right.
    final side = simpleSideways(context, ref);
    final phone = deck || side;
    if (!phone && _popover == _Popover.gear) _popover = _Popover.none;
    // Turned upright nothing waits under a panel from the strip.
    if (!side) _under = _Popover.none;
    // The mode's panel, open or waiting under one from the banner.
    final modePopover = _popover.ofMode ? _popover : _under;
    _waits =
        phone &&
        _device != null &&
        (modePopover.ofMode || _adding) &&
        (side || _waits);
    final modeCovered = _modeCovered;
    final edge = side ? 0.0 : kSimpleInset;
    // Upright everything stands in one column in the middle of the window.
    final column = side ? 0.0 : simpleColumnMargin(context);
    final railTabs = simpleRailTabs(context, ref);
    final barHeight = side
        ? _kBannerHeight
        : kSimpleBarHeight + _stripSecondRow(context, ref, phone: deck);
    final railTop = side
        ? barHeight + _kBannerGap
        : kSimpleInset * 2 + barHeight;
    final railWidth =
        (side ? kSideBarWidth : kSimpleRailWidth) * simpleRailScale(context);
    // Stop grows with the rails, so its label fits at the user's text size.
    final stopSize = kSimpleStopSize * simpleRailScale(context);
    // #1911 — desktop and iPad: Stop is the foot of the right rail, so no
    // block sits in the corner and the rows beside the rail run to the inset.
    final railFoot = railTabs;
    final footHeight = kSimpleRailFootHeight * simpleRailScale(context);
    // Where the bottom row and the rig bar end on the right.
    final rowRight = phone
        ? column
        : railFoot
        ? kSimpleInset
        : kSimpleInset * 2 + (railWidth + stopSize) / 2;
    // The bottom row (guiding, histogram) grows with the text like the
    // rails, so its two lines of labels fit at the user's size.
    final bottomRow = kSimpleBarHeight * simpleRailScale(context);
    // What sits above the bottom row drops to the inset while it is empty
    // (ALP-4935). On a phone it leaves with the rig: its numbers are old then,
    // and what offers the rig needs the room.
    final small = simpleMessagesFold(context);
    final statsShown = !(small && noRig) && _statsShown(ref);
    // #1775 — a phone held upright: one deck along the bottom in place of
    // both rails and Stop; everything else sits above it.
    // Until the deck is measured, a guess keeps the first frame close: its
    // height at 1x.
    final deckTop = kSimpleInset + (_deckHeight == 0 ? 76.0 : _deckHeight);
    final rowBottom = deck
        ? deckTop + AraSpace.s8
        : side
        ? 0.0
        : kSimpleInset;
    // On a phone the bar that offers the rig has the row's place, over what is
    // open too: that stops above it. It leaves while a panel is typed in.
    final cardSide = kSimpleInset * 2 + railWidth;
    final cardNarrow = panels && !side;
    final cardOpen =
        _rigCardOpen &&
        _device == null &&
        _popover == _Popover.none &&
        !_adding;
    final rigBarInRow = small && noRig && cardNarrow && !cardOpen;
    // Sideways the graph and the histogram are at the top, under the banner.
    final aboveRow = !side && (statsShown || rigBarInRow)
        ? (deck ? rowBottom + bottomRow + AraSpace.s8 : kSimpleInset * 2 + bottomRow)
        : rowBottom;
    // What the right rail leaves clear under it: Stop's block, or the
    // bottom row when Stop is the rail's own foot.
    final railBottom = railFoot ? aboveRow : kSimpleInset * 2 + stopSize;
    // Beside the rail, the right edge the panels keep: the deck has no rail.
    final railGap = deck
        ? column
        : side
        ? railWidth + AraSpace.s8
        : kSimpleInset * 2 + railWidth;
    // What reaches the right edge stays clear of Stop, which sits over
    // everything (iPad, 2026-11-04: Settings ran under it).
    final aboveStop = phone || railFoot
        ? aboveRow
        : math.max(aboveRow, kSimpleInset * 2 + stopSize);
    final width = MediaQuery.sizeOf(context).width;
    // On the Sky Map sideways every card stands in one corner beside the bar:
    // the page's own, else the picked object's, else Info or the rig's.
    final onSky = side && skyAsked;
    final skyCorner = !onSky
        ? 0.0
        : ref.watch(planetariumSelectionProvider) != null
        ? _skyCardWidth(context, double.infinity)
        : ref.watch(skyPageCardProvider) != null
        ? _kSkyCard
        : 0.0;
    // Preflight's step strip, under the status strip; its offer sits at the
    // bottom (user, 2026-11-03).
    // Sideways it is in the header of the step's panel, and a row by itself
    // only over the picture.
    final simplePreflightRow =
        pilot != null &&
        !(side &&
            (modePopover == _Popover.settings || _anyPanel || skyCorner > 0));
    // The status card (the status lines, then the messages) sits top left,
    // under the status strip; under the Preflight strip only when the two
    // would overlap (the strip is centred, so a wide window has room beside
    // it). On a window narrower than its widest plus the insets (a phone) it
    // takes the whole row.
    // Upright it always does, in the column.
    final narrow = deck || width < kSimpleMessagesMaxWidth + kSimpleInset * 2;
    final safe = side
        ? _atLeast(MediaQuery.paddingOf(context), kSidewaysEdge)
        : MediaQuery.paddingOf(context);
    final safeWidth = width - MediaQuery.paddingOf(context).horizontal;
    // Sideways: the banner's width, and that of the widest panel under it.
    final sideRoom = width - safe.horizontal - railGap;
    final messagesWidth = side ? sideRoom : safeWidth - column * 2;
    final height = MediaQuery.sizeOf(context).height - safe.vertical;
    // Sideways with more height under the banner than any phone has: a panel
    // covers a corner of the picture, not a side of it.
    final tall = side && height - railTop > _kTallRoom;
    // #2038 — the shutter's caption slot, on every mode or none: only where
    // the tab rail at 1.0x holds it with its tabs unscrolled.
    final railRoomy =
        height >= kSimpleRailRoomyHeight &&
        MediaQuery.textScalerOf(context).scale(1) <= 1.3;
    final leftRailTop = side
        ? height
        : deck
        ? height - deckTop - kSimpleInset
        : _leftRailHeight == 0
        ? height
        : railTop + (height - railTop * 2 - _leftRailHeight) / 2;
    final runSheet =
        sheet != null &&
        ((modePopover == _Popover.settings && !runActive) || _adding);
    // While its fields are typed in, Plan's sheet has all the room the
    // on-screen keyboard leaves, over the strip and the bottom row: a phone
    // held sideways had none. Stop, beside or under it, stays in reach.
    // A tablet or a computer has the room, also over a hardware keyboard's bar:
    // there nothing gives way.
    final typing =
        MediaQuery.viewInsetsOf(context).bottom > 0 &&
        MediaQuery.sizeOf(context).shortestSide < 600;
    final typingInSheet = runSheet && typing;
    // On a phone the messages and an open panel never share the screen's top:
    // a panel leaves one line, which the messages fold into; a window takes
    // the line too, and they wait under it. Opened, they go over either.
    final messages = ref.watch(simpleMessagesProvider);
    // A narrow window that stands upright on a computer is not sideways.
    final sideways =
        small && !phone && width > MediaQuery.sizeOf(context).height;
    // So have search, a mode's settings and the rig card on a phone.
    final typingSmall = small && typing;
    final typingTop = typingSmall ? edge : null;
    final typingBottom = !typingSmall
        ? null
        : phone
        ? rowBottom
        : kSimpleInset;
    final graphShown =
        ref.watch(simpleGuideGraphShownProvider) && _guidingShown(ref);
    final takesLine =
        small &&
        (typingInSheet ||
            _device != null ||
            const {
              _Popover.menu,
              _Popover.search,
              _Popover.notices,
              _Popover.ara,
              _Popover.gear,
            }.contains(_popover));
    final opened =
        _device != null ||
        _popover != _Popover.none ||
        _adding ||
        (graphShown && panels);
    // The card that offers the rig: by itself where it fits, else from its bar.
    final rigCardShown =
        (phone || sideways) &&
        noRig &&
        panels &&
        !opened &&
        skyCorner == 0 &&
        (!cardNarrow || _rigCardOpen);
    // Turned upright with an address typed in it, it stays, from its bar.
    if ((side || sideways) && panels && !cardNarrow) {
      _rigCardOpen =
          (typing || _rigAddress.text.isNotEmpty) &&
          rigCardShown &&
          ref.read(simpleShellOnTopProvider);
    }
    _rigCardOverInfo = small && rigCardShown;
    // On a phone Info waits under a panel, a window or that card: it would
    // stick out behind them.
    final infoShown =
        ref.watch(simpleInfoShownProvider) &&
        !(small && (opened || rigCardShown)) &&
        skyCorner == 0;
    // Sideways, its card reaches up to where the messages are.
    final infoOverSky = sideways && panels && infoShown;
    // Status lines alone stay whole above it: a line shows no count of them.
    final infoOverMessages = infoOverSky && messages.isNotEmpty;
    // Sideways, the part of the row under the banner that no panel takes; null
    // under one that takes it all, or nearly.
    final sideSpace = !side
        ? null
        : _sideSpace(
            sideRoom,
            simpleRailScale(context),
            runSheet: runSheet && !modeCovered,
            modeColumns: pilot != null
                ? 2
                : SimpleScreen.of(shown).phoneColumns(ref),
            graph: graphShown && panels && !_anyPanel,
            right: infoShown,
            rigCard: rigCardShown,
            sky: onSky ? math.min(skyCorner, sideRoom - _kSkyColumn) : null,
          );
    final sideFull = side && sideSpace == null;
    // Under the banner the graph, the card that offers the rig and the Rig
    // setup sheet have the row, less one line while there is a message.
    final sideLine =
        side &&
        !_anyPanel &&
        ((graphShown && panels && (sideSpace?.width ?? sideRoom) >= sideRoom) ||
            rigCardShown ||
            (panels && rigSetupShowing(ref, _rigSetupOpened)));
    // A panel that takes the whole row has the messages in its header, after
    // its name; one with no name hides them.
    final sideTitle = sideFull ? _sideTitle(shown, pilot != null) : null;
    // There whole, nothing has to open over the panel.
    final sideWhole =
        (sideTitle != null || sideLine) &&
        simpleMessagesWholeWidth(context, messages) <=
            (sideLine ? sideRoom : _headerRoom);
    final folds = side
        ? sideFull || sideLine
        : small &&
        (opened ||
            infoOverMessages ||
            rigCardShown ||
            (panels && rigSetupShowing(ref, _rigSetupOpened)));
    final messagesOpen = _messageFold.opened(
      messages,
      folds: folds,
      foldedTo: ref.read(simpleMessagesProvider.notifier).foldedTo,
      quiet: !opened && !infoOverSky,
      side: side,
      whole: side && sideWhole,
      lineHidden: side ? sideFull && sideTitle == null : takesLine,
    );
    final messagesFolded = folds && !messagesOpen;
    // A card too tall for the room above the left rail moves beside it, when
    // the room between the rails leaves it a readable width; otherwise it
    // paints over the left rail. Either way it stops short of the right rail.
    final railShift = railWidth + kSimpleInset;
    final besideRoom = messagesWidth - railShift * 2;
    bool besideRailAt(double top) =>
        !narrow &&
        _messagesHeight > (panels ? leftRailTop - top - kSimpleInset : double.infinity) &&
        // A folded line is cut to fit, so it needs less.
        besideRoom >= (messagesFolded ? 120 : 240);
    // Beside the steps only when its real left edge (moved beside the rail
    // when it is that tall) leaves the gap. Not measured yet (0): under them,
    // so the first frame never overlaps.
    // Folding, always under them: a panel starts below the line, and must not
    // move when the card opens.
    final besideSteps =
        !folds &&
        !narrow &&
        _simplePreflightRowWidth > 0 &&
        kSimpleInset +
                (besideRailAt(railTop) ? railShift : 0) +
                _messagesCardWidth +
                AraSpace.s12 <=
            (width - _simplePreflightRowWidth) / 2;
    final sideRow = 44 * simpleRailScale(context);
    // Not in a panel's way, nor the graph's.
    final sideHistogram =
        side &&
        panels &&
        !noRig &&
        !_anyPanel &&
        !sideLine &&
        !graphShown &&
        !infoShown &&
        !skyAsked &&
        sideRoom >= 480 * simpleRailScale(context) &&
        _histogramShown(ref);
    final messagesTop = side
        ? railTop +
              (simplePreflightRow
                  ? _simplePreflightRowHeight + _kBannerGap
                  : 0)
        : simplePreflightRow && !besideSteps
        ? railTop + _simplePreflightRowHeight + AraSpace.s12
        : railTop;
    _measure();
    final rightRailTop =
        railTop + (height - railTop - railBottom - _rightRailHeight) / 2;
    // The rail's foot, where the tabs end (not drawn before the rail is
    // measured, as the plan squares are not).
    final footShown = railFoot && _rightRailHeight > 0;
    final footTop = rightRailTop + _rightRailHeight - footHeight;
    // What a sheet over the right edge leaves clear: Stop, whose foot sits
    // over every veil and sheet.
    final aboveFoot = footShown ? height - footTop + kSimpleInset : aboveStop;
    final messagesRoom = panels
        ? leftRailTop - messagesTop - kSimpleInset
        : double.infinity;
    final pillsBesideRail = !side && besideRailAt(messagesTop);
    final pillsOverRail =
        !phone &&
        panels &&
        _messagesHeight > messagesRoom &&
        !pillsBesideRail &&
        _device == null &&
        _popover == _Popover.none &&
        !_adding;
    // The rail's popovers (a mode's panel, the modes, the queue) take the room
    // from under the status pill down to the screen's inset, over the bottom
    // row while open (they sit left of the rail, clear of Stop), above the
    // plan squares. Plan's sheet and Preflight's step panels start at its
    // top, 8 pt under the status pill; the rest sit level with the rail and
    // move up only when they don't fit (user, 2026-11-04).
    // Pills grow with large text; none showing still keeps a pill's room.
    // A phone in Preflight has its line under the steps.
    final popoverTop = side
        ? railTop +
              (sideLine && messages.isNotEmpty ? sideRow + _kBannerGap : 0)
        : (folds &&
                simplePreflightRow &&
                (messages.isNotEmpty || _statusHeight > 0)
            ? messagesTop
            : railTop) +
        math.max(kSimpleStatusHeight, _statusHeight) +
        AraSpace.s8;
    // Info keeps clear of the messages' line, or of the status lines.
    final infoTop = !sideways || _messagesHeight == 0
        ? railTop
        : folds
        ? popoverTop
        : math.min(
            messagesTop + _messagesHeight + AraSpace.s8,
            // Many status lines: it covers the last of them, or none of it
            // would be left.
            math.max(railTop, height - aboveRow - _kInfoRoom),
          );
    final preflightPanel = pilot != null && modePopover == _Popover.settings;
    final guiderPanel = !preflightPanel &&
        modePopover == _Popover.settings &&
        shown == SimpleModeScreen.guide;
    // A closed Guider panel opens centred again.
    if (!guiderPanel) _guiderTop.clear();
    // Plan's sheet and Preflight's step panels: centred, content-high, in the
    // space between the status pill and the bottom row's top (the screen's
    // inset without it), at least 8 pt from each (user, 2026-11-04). A phone
    // held sideways has no room to spare: they go over the bottom row.
    final betweenBottom = side
        ? 0.0
        : deck
        ? (rigBarInRow && !typing ? aboveRow : rowBottom)
        : (rigBarInRow || (statsShown && !sideways) ? kSimpleInset + bottomRow : kSimpleInset) +
              AraSpace.s8;
    // A phone has no room for the plan squares and the pick's whole card beside
    // the framing box and the Framing card: the squares wait, and the pick is a
    // row on the bottom ones, but for a Go to of it that is still open.
    final sel = ref.watch(planetariumSelectionProvider);
    final framing =
        small &&
        skyAsked &&
        ref.watch(planFramingProvider.select((f) => f.on));
    final goingTo = ref.watch(skyGoToProvider.select((g) => g?.name));
    final goesTo = goingTo != null && goingTo == sel?.name;
    // Upright one sheet stands over the deck at a time: the page's own card,
    // but for a Go to that is still open, which goes under Framing.
    final pageCard = phone ? ref.watch(skyPageCardProvider) : null;
    final pickShown =
        _sky &&
        sel != null &&
        !runSheet &&
        !(phone && (opened || (pageCard != null && !goesTo)));
    final slimPick = !phone && framing && !goesTo;
    final pickMeasured =
        slimPick || ((side || (deck && pageCard != null)) && pickShown);
    // Sideways a phone has no room for the squares beside Info or a panel.
    // Upright they would lie over what is open.
    final squaresShown =
        planSquares &&
        !side &&
        !(deck && (opened || infoShown || rigCardShown)) &&
        !framing &&
        !infoOverSky &&
        !(sideways &&
            const {
              _Popover.modes,
              _Popover.settings,
              _Popover.queue,
            }.contains(_popover));
    final popoverBottom = squaresShown
        ? aboveStop +
              kSimplePlanSquareHeight * simpleRailScale(context) +
              kSimpleInset
        : kSimpleInset;
    // Large text or a short window: the right rail reaches down into the
    // plan squares' corner, so they sit beside it, never over its chip.
    final squaresBesideRail =
        !deck &&
        rightRailTop + _rightRailHeight + AraSpace.s8 >
        height - aboveStop - kSimplePlanSquareHeight * simpleRailScale(context);
    // Beside it they still hold one square (a rail wide): a phone at 2x text.
    final squaresLeft = squaresBesideRail
        ? math.min(width / 2, width - kSimpleInset * 2 - railWidth * 2)
        : width / 2;
    final queuePanel = SimpleScreen.of(SimpleModeScreen.plan).panel(screenHost);
    // Preflight's steps keep the screen's inset like every panel, and keep
    // between the rails where that leaves them a readable width.
    final betweenRails = kSimpleInset * 2 + railWidth;
    final stepsSide = deck
        ? column
        : !small
        ? 0.0
        : safeWidth - betweenRails * 2 >= 360
        ? betweenRails
        : kSimpleInset;
    final pickBottom = squaresShown && !preflightPanel
        ? popoverBottom
        : phone || slimPick
        ? aboveRow
        : kSimpleInset * 2 + 40;
    // On a phone the sky page's own buttons (Layers, Framing, the hours) move
    // down under the steps and the status card, which would cover them.
    // They hide while a panel or window is open: it covers only some of them.
    if (skyAsked) {
      var under = railTop;
      if (simplePreflightRow) {
        under = railTop + _simplePreflightRowHeight + AraSpace.s8;
      }
      final cardRight =
          kSimpleInset + (pillsBesideRail ? railShift : 0) + _messagesCardWidth;
      // Upright the card has the whole row; sideways only a wide one gets there.
      if (_messagesHeight > 0 && (deck || cardRight > safeWidth - _kSkyButtons)) {
        under = math.max(under, messagesTop + _messagesHeight + AraSpace.s8);
      }
      // They stay on the screen, whatever covers them.
      // Upright a stack of three; sideways two rows of them, but for a small
      // phone, which has no hours.
      final lowest =
          height - aboveRow - (deck ? 176 : safeWidth >= 760 ? 109 : 44);
      final told = side
          // Sideways the page runs under the app's controls to the screen's
          // edges, so it hears where they are, in px from each edge.
          ? {
              'type': 'cover',
              'px': 0.0,
              'foot': safe.bottom,
              'behind': opened,
              'left': safe.left,
              'top': safe.top + railTop,
              'right': safe.right + railGap,
              // The picked object's card in the corner. While it asks for or
              // follows a Go to it stays there, and the page's cards wait.
              'pick': pickShown ? _skyCardWidth(context, sideRoom) : 0.0,
              'pickHigh': pickShown ? _slimPickHeight.roundToDouble() : 0.0,
              'held': pickShown && goesTo,
              'filled': infoShown || rigCardShown
                  ? _sideNarrow(context, sideRoom)
                  : 0.0,
            }
          : {
        'type': 'cover',
        'px': !small
            ? 0.0
            : math.max(0.0, math.min(under, lowest) - _kSkyTop).roundToDouble(),
        'foot': !small
            ? 0.0
            : _slimPickHeight > 0
            ? (pickBottom + _slimPickHeight + AraSpace.s8).roundToDouble()
            : aboveRow.roundToDouble(),
        // Not under the rig card that shows by itself: it has no x, and the
        // sky is for planning without a rig too.
        'behind':
            small &&
            (opened || (rigCardShown && cardNarrow) || infoOverMessages),
      };
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref
            .read(skyPageProvider.notifier)
            .tell(told);
      });
    }
    final motion = reduceMotionOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    // Sideways the picture stands in the middle of what a panel leaves it.
    final pictureShift = side && panels && !skyAsked
        ? _pictureShift(sideRoom, sideSpace, graphShown, tall)
        : 0.0;
    // Both slots stay filled, and with one type, or the pills moving between
    // them would shift their siblings and rebuild them from scratch.
    // #1559 — the rig card keeps clear of the strip, the rails and Stop. On a
    // window too narrow to leave it a readable width between the rails (a
    // phone, a one-third Split View) it folds into a bar beside Stop, so the
    // rails stay usable; the bar's Connect opens it over them, never over an
    // open window or popover.
    final rigCard = Positioned(
      left: side
          // On the Sky Map in its corner, clear of the page's buttons.
          ? (onSky ? sideRoom - _sideNarrow(context, sideRoom) : 0)
          : panels && !cardNarrow
          ? cardSide
          : column,
      right: side ? railGap : panels && !cardNarrow ? cardSide : column,
      top:
          typingTop ??
          (rigCardShown
              ? (folds && (messages.isNotEmpty || _statusHeight > 0)
                    ? popoverTop
                    : railTop)
              : panels
              ? railTop
              : kSimpleInset),
      bottom:
          typingBottom ??
          (rigCardShown && !cardNarrow
              ? aboveRow // between the rails, so clear of Stop
              : panels
              ? aboveStop
              : kSimpleInset),
      child: Center(
        child: SimpleRigCard(
          // Keeps its open address field when typing brings it to the front.
          key: _rigCardKey,
          address: _rigAddress,
          onClose: cardNarrow
              ? () {
                  setState(() => _rigCardOpen = false);
                  // Back where the user opened it; a drop alone never takes focus.
                  WidgetsBinding.instance.addPostFrameCallback((_) => _rigBarConnect.requestFocus());
                }
              : null,
        ),
      ),
    );
    final rigBar = Positioned(
      left: column,
      right: rowRight,
      bottom: deck ? rowBottom : kSimpleInset,
      child: SimpleRigBar(focusNode: _rigBarConnect, onOpen: _openRigCard),
    );
    final pillsOnTop = pillsOverRail || messagesOpen;
    // The full picture has no status line on a phone held sideways.
    final statusHidden = side && (sideFull || sideLine || !panels);
    final inHeader =
        sideTitle != null && !messagesOpen && messages.isNotEmpty;
    final hidePills =
        (statusHidden && messages.isEmpty) ||
        (sideFull && !messagesOpen && !inHeader);
    final pillsLeft = side
        ? sideSpace?.left ?? 0.0
        : column + (pillsBesideRail ? railShift : 0);
    // Opened while the on-screen keyboard is up, they take the top of what it
    // leaves, and scroll there.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final overKeyboard = messagesOpen && keyboard > 0;
    // Opened over a sideways panel they start under its header, or under the
    // search field: its name, its steps and its x stay free.
    final pillsTop = side
        ? !panels
              ? edge
              : _popover == _Popover.search && _device == null && sideFull
              ? (tall ? railTop : 0) + 60 * simpleRailScale(context)
              : sideTitle != null
              ? (typingTop ?? railTop) + sideRow
              : messagesTop
        : panels && !overKeyboard
        ? messagesTop
        : edge;
    // At the pills' own place: the slot they move into animates from here.
    final emptyPillSlot = AnimatedPositioned(
      duration: Duration.zero,
      left: pillsLeft,
      top: pillsTop,
      child: const SizedBox.shrink(),
    );
    final sideFree =
        (sideSpace?.width ?? 0) -
        (sideHistogram ? _kSideHistogram * simpleRailScale(context) : 0);
    final statusCard = SimpleStatusCard(
      key: _messagesKey,
      onOpen: _openFromPill,
      onFirstHeight: _setStatusHeight,
      maxHeight: messagesOpen ? double.infinity : messagesRoom,
      folded: messagesFolded && !side,
      header: messagesFolded && side && messages.isNotEmpty,
      statusHidden: statusHidden,
      side: !side
          ? null
          : SimpleSideStatus(
              onGraph: _guidingShown(ref)
                  ? ref.read(simpleGuideGraphShownProvider.notifier).toggle
                  : null,
              trace:
                  sideFree >= 240 * simpleRailScale(context) &&
                      ref.watch(guideStepsProvider.select((s) => s.isNotEmpty))
                  ? const _GuideTrace()
                  : null,
              join: sideFree >= 360 * simpleRailScale(context),
            ),
      wordsFirst: !opened && !infoOverSky,
      onFold: folds
          ? () => setState(
              messagesFolded ? _messageFold.open : _foldMessages,
            )
          : null,
    );
    final messagePills = AnimatedPositioned(
      left: pillsLeft,
      top: pillsTop,
      // As wide as its widest line (up to 420 px) off a phone; on one, the row.
      width: narrow
          ? messagesWidth - (pillsOverRail ? railShift : 0)
          : null,
      duration: motion,
      curve: Curves.easeOut,
      child: NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          _measure();
          return true;
        },
        // Large text can outgrow the screen: above Stop the pills scroll.
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: side
                ? math.max(
                    0,
                    (sideSpace?.width ?? sideRoom) -
                        (sideHistogram ? _kSideHistogram * simpleRailScale(context) : 0),
                  )
                : pillsBesideRail
                ? besideRoom
                : messagesWidth - (pillsOverRail ? railShift : 0),
            maxHeight: math.max(
              kSimpleMessageHeight,
              height -
                  keyboard -
                  pillsTop -
                  (overKeyboard && !phone ? kSimpleInset : aboveStop),
            ),
          ),
          child: Offstage(
            offstage: side ? hidePills : messagesFolded && takesLine,
            child: SingleChildScrollView(
              child: SizeChangedLayoutNotifier(
                child: inHeader ? null : statusCard,
              ),
            ),
          ),
        ),
      ),
    );
    return Theme(
      data: simpleTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: AraColors.bgPrimary,
        body: Stack(
          children: [
            const SimpleRigNotices(),
            SimpleRigPrompts(
              onSwitches: () => _openFromPill(SimpleStatusOrigin.switches),
              onCamera: () => _openFromPill(SimpleStatusOrigin.camera),
              onDevices: _showDevices,
            ),
            ShellListeners(
              quiet: true,
              child: CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  // ⌘K and ⌘, are search and Settings in both looks; ⌘, on
                  // open Settings leaves them open, as in the full UI.
                  const SingleActivator(LogicalKeyboardKey.comma, meta: true):
                      _showSettings,
                  const SingleActivator(
                    LogicalKeyboardKey.comma,
                    control: true,
                  ): _showSettings,
                  const SingleActivator(
                    LogicalKeyboardKey.keyK,
                    meta: true,
                  ): () =>
                      _toggle(_Popover.search),
                  const SingleActivator(
                    LogicalKeyboardKey.keyK,
                    control: true,
                  ): () =>
                      _toggle(_Popover.search),
                  // Hold-to-stop for keyboards: ⌘. / Ctrl+. twice stops a run.
                  const SingleActivator(LogicalKeyboardKey.period, meta: true):
                      _stopRun,
                  const SingleActivator(
                    LogicalKeyboardKey.period,
                    control: true,
                  ): _stopRun,
                },
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: _railKey,
                  child: Focus(
                  focusNode: _focus,
                  // One shared blur for every frosted panel over the image
                  // (iPad 6, 2026-11-05: one filter each cost ~30 ms a frame
                  // against 4 ms with none; see simpleFrost).
                  child: BackdropGroup(
                    child: SheetSteps(
                    open: _steps,
                    child: Stack(
                      children: [
                        // Keyed: the layer between them comes and goes, and
                        // must not have the controls built from scratch.
                        Positioned.fill(
                          key: const ValueKey('picture-layer'),
                          // Sideways the picture runs to the screen's edges;
                          // only the controls keep clear of them.
                          child: SafeArea(
                          left: !side,
                          top: !side,
                          right: !side,
                          bottom: !side,
                          // Screen readers get the immersive toggle by name.
                          child: Semantics(
                            button: !showSky,
                            label: showSky
                                ? null
                                : _clean
                                ? context.l10n.shellShowControls
                                : context.l10n.shellHideControls,
                            child: GestureDetector(
                              key: const Key('simple-frame'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _tapImage(!showSky),
                              // The sky is the app's one page, loaded at the
                              // launch and kept (SkySlot): opening it, or
                              // coming from the full UI, starts nothing again.
                              // It shows only once it has drawn (or after
                              // 3 s), so the tiles are never seen filling in
                              // (user, 2026-11-13).
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  SkySlot(
                                    shown: skyShown,
                                    wanted: skyAsked,
                                    child: KeyedSubtree(
                                      key: const Key('simple-planetarium'),
                                      child: widget.planetarium,
                                    ),
                                  ),
                                  if (!showSky) ...[
                                    // Beside the sideways bar, and moved left
                                    // by half of a panel in its way.
                                    AnimatedPositioned(
                                      duration: motion,
                                      curve: Curves.easeOut,
                                      left: -pictureShift,
                                      top: 0,
                                      right: side && panels
                                          ? safe.right + railGap + pictureShift
                                          : 0,
                                      bottom: 0,
                                      child: SimpleStarTaps(
                                        on: !_clean && _device == null,
                                        child:
                                            screenFrame ?? const FrameViewer(),
                                      ),
                                    ),
                                    // A caption over the frame (the Live
                                    // Stack readout), only with a screen frame.
                                    if (screenFrame != null &&
                                        frameCaption != null)
                                      Align(
                                        alignment: Alignment.bottomCenter,
                                        child: Padding(
                                          // Above the bottom row, and above
                                          // an upright phone's deck.
                                          padding: EdgeInsets.only(
                                            bottom: _clean
                                                ? kSimpleInset
                                                : aboveRow,
                                          ),
                                          child: IgnorePointer(
                                            child: SimpleStarTaps(
                                              on: !_clean && _device == null,
                                              child: frameCaption,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ] else if (!skyShown || _skyCurtain) ...[
                                    IgnorePointer(
                                      ignoring: skyShown,
                                      child: AnimatedOpacity(
                                        opacity: skyShown ? 0 : 1,
                                        duration: const Duration(
                                          milliseconds: 220,
                                        ),
                                        onEnd: () {
                                          if (mounted && skyShown) {
                                            setState(() => _skyCurtain = false);
                                          }
                                        },
                                        child: const SimpleWallpaper(
                                          key: Key('simple-wallpaper'),
                                        ),
                                      ),
                                    ),
                                    if (!skyShown && !wallpaper)
                                      Center(
                                        child: Text(
                                          context.l10n.shellLoadingSky,
                                          key: const Key('simple-sky-loading'),
                                          style: kSimpleText.copyWith(
                                            color: AraColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          ),
                        ),
                        // The planetarium takes taps itself, so while a
                        // window is open a layer over the background closes
                        // them all instead. It paints (1/255, unseen): on
                        // macOS a click reaches the native sky view unless
                        // Flutter has drawn over that spot (iOS asks Flutter
                        // first either way).
                        if (_anyOpen && !pickingStar)
                          Positioned.fill(
                            key: const ValueKey('close-layer'),
                            child: GestureDetector(
                              key: const Key('simple-background-close'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _tapImage(!showSky),
                              child: const ColoredBox(color: AraColors.unseenPaint),
                            ),
                          ),
                        Positioned.fill(
                          key: const ValueKey('controls-layer'),
                          child: SafeArea(
                          minimum: side ? kSidewaysEdge : EdgeInsets.zero,
                          child: Stack(
                      children: [
                        // #1559 — no rig link: the card offers one, over the wallpaper.
                        if (!linkUp) ...[
                          if (noRig &&
                              !cardNarrow &&
                              !typingSmall &&
                              (rigCardShown ||
                                  !panels ||
                                  !(phone || sideways)))
                            rigCard,
                        ] else if (!hasFrame &&
                            // Not across the stars of an opened Sky Map.
                            !_sky &&
                            // #1775 — on a phone a panel opens across the middle:
                            // the hint waits for it rather than show half under it.
                            !((phone || sideways) &&
                                (_popover != _Popover.none ||
                                    _device != null ||
                                    _adding)))
                          Positioned.fill(
                            // #1775 — upright, centred in the panels' room
                            // between the strip and the deck, not under it.
                            left: column,
                            top: phone ? edge + barHeight : 0,
                            right: phone ? railGap : 0,
                            bottom: phone ? betweenBottom : 0,
                            child: IgnorePointer(
                              child: Center(
                                child: Text(
                                  !guidePreview
                                      ? context.l10n.shellTapShutter
                                      : ref.watch(
                                          guideFocusProvider.select(
                                            (g) => g.status.active,
                                          ),
                                        )
                                      ? context.l10n.guideFocusStarting
                                      : context.l10n.previewGuideEmpty,
                                  // Two lines on a small phone.
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 20,
                                    letterSpacing: 2,
                                    // Dim but solid: 8:1 on a dark sky.
                                    color: AraColors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        // The message pills, top-left under the strip (under the
                        // Preflight strip when it shows), down to the left rail;
                        // they stay in the immersive view.
                        pillsOnTop ? emptyPillSlot : messagePills,
                        PhoneHeaderSlot(
                          on: side,
                          message: inHeader ? statusCard : null,
                          typing: side && typing,
                          onRoom: _setHeaderRoom,
                          child: _Fade(
                          visible: panels,
                          child: Stack(
                            children: [
                              // Typing sideways takes the banner's room too.
                              if (!(side && typing))
                              Positioned(
                                left: column,
                                right: railGap,
                                top: edge,
                                height: barHeight,
                                child: _StatusStrip(
                                  stacked: deck,
                                  side: side,
                                  open: _popover,
                                  device: _device,
                                  onAra: () => _toggle(_Popover.ara),
                                  onNotices: () => _toggle(_Popover.notices),
                                  onSearch: () => _toggle(_Popover.search),
                                  gearOpen: _popover == _Popover.gear,
                                  onGear: () => _toggle(_Popover.gear),
                                  onSettings: () => _openMenu(),
                                  onDevices: () =>
                                      _openMenu(section: 'Devices'),
                                  onFullUi: _leaveForFullUi,
                                ),
                              ),
                              // Info: fact tiles hugging the bottom-left corner,
                              // above the bottom row.
                              if (infoShown)
                                AnimatedPositioned(
                                  // Keyed: each slides only from its own place.
                                  key: const ValueKey('info'),
                                  // On a phone the card takes the row, between
                                  // the rails sideways, and stops under the
                                  // status strip and a folded message.
                                  left: side
                                      ? null
                                      : sideways
                                      ? railGap
                                      : column,
                                  width: side
                                      ? _sideNarrow(context, sideRoom)
                                      : null,
                                  right: sideways || side
                                      ? railGap
                                      : deck || small
                                      ? column
                                      : null,
                                  bottom: aboveRow,
                                  duration: motion,
                                  curve: Curves.easeOut,
                                  child: small
                                      ? ConstrainedBox(
                                          constraints: BoxConstraints(
                                            maxHeight: math.max(
                                              0,
                                              height -
                                                  aboveRow -
                                                  // Sideways under the
                                                  // histogram, not behind it.
                                                  (side
                                                      ? math.max(
                                                          infoTop,
                                                          railTop +
                                                              sideRow +
                                                              _kBannerGap,
                                                        )
                                                      : infoTop),
                                            ),
                                          ),
                                          child: const Align(
                                            alignment: Alignment.bottomLeft,
                                            heightFactor: 1,
                                            child: SimpleInfoPanel(),
                                          ),
                                        )
                                      : const SimpleInfoPanel(),
                                ),
                              // Guiding and the histogram along the bottom, each
                              // once it has data: 16 px from the edge and from Stop.
                              if (side) ...[
                                if (sideHistogram)
                                  Positioned(
                                    key: const ValueKey('histogram'),
                                    right: railGap,
                                    top: railTop,
                                    height: sideRow,
                                    child: const _FrameHistogram(),
                                  ),
                              ] else if (!(small && noRig))
                                Positioned(
                                  // Keyed: a dropped link takes only this away.
                                  key: const ValueKey('stats'),
                                  left: column,
                                  right: rowRight,
                                  bottom: rowBottom,
                                  height: bottomRow,
                                  child: const _StatsRow(),
                                ),
                              // The bigger guiding graph, opened from the Guider
                              // strip: above the bottom row, clear of the rails
                              // (a card across the row on a phone; sideways it
                              // goes over the row, for the height).
                              // Sideways a panel hides it for a while.
                              if (graphShown && !(side && _anyPanel))
                                Positioned(
                                  left: side ? 0 : railGap,
                                  right: railGap,
                                  top: small ? popoverTop : railTop,
                                  bottom: sideways ? kSimpleInset : aboveRow,
                                  child: Align(
                                    alignment: side
                                        ? Alignment.bottomRight
                                        : Alignment.bottomCenter,
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: side
                                            ? kSidewaysWideWidth *
                                                  simpleRailScale(context)
                                            : 900,
                                      ),
                                      child: SimpleGuideGraphPanel(phone: phone),
                                    ),
                                  ),
                                ),
                              // #1775 — the deck: both rails and Stop in one.
                              if (deck)
                                Positioned(
                                  left: column,
                                  right: column,
                                  bottom: kSimpleInset,
                                  child: KeyedSubtree(
                                    key: _deckKey,
                                    child: CompanionDeck(
                                      mode: shown,
                                      preflight: pilot != null,
                                      chipLabel: _deckChipLabel(shown, pilot != null),
                                      settingsOpen: _popover == _Popover.settings && !modeCovered,
                                      stop: CompanionStop(key: _stopKey),
                                      sky: _sky,
                                      menuOpen: _popover == _Popover.modes,
                                      onMenu: () => _toggle(_Popover.modes),
                                      onSky: () => setState(() {
                                        _sky = !_sky;
                                        // The menu would hide the sky just asked for.
                                        if (_popover == _Popover.modes) {
                                          _popover = _Popover.none;
                                        }
                                      }),
                                      onSettings: () => _toggle(_Popover.settings),
                                    ),
                                  ),
                                )
                              else if (side)
                                Positioned(
                                  // Keyed: what comes and goes before it must
                                  // not rebuild it under a finger.
                                  key: const ValueKey('side-bar'),
                                  right: 0,
                                  top: 0,
                                  bottom: 0,
                                  width: railWidth,
                                  child: CompanionSideBar(
                                    mode: shown,
                                    preflight: pilot != null,
                                    chipLabel: _deckChipLabel(
                                      shown,
                                      pilot != null,
                                    ),
                                    settingsOpen:
                                        (modePopover == _Popover.settings ||
                                            _adding) &&
                                        !modeCovered,
                                    // The full picture has it meanwhile.
                                    stop: panels
                                        ? CompanionStop(key: _stopKey)
                                        : SizedBox.square(dimension: stopSize),
                                    sky: _sky,
                                    menuOpen: _popover == _Popover.modes,
                                    onMenu: () => _toggle(_Popover.modes),
                                    onSky: () => setState(() {
                                      _sky = !_sky;
                                      if (_popover == _Popover.modes) {
                                        _closePopover();
                                      }
                                    }),
                                    onSettings: () => _toggle(_Popover.settings),
                                  ),
                                )
                              else ...[
                              Positioned(
                                left: kSimpleInset,
                                top: railTop,
                                bottom: railTop,
                                width: railWidth,
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: KeyedSubtree(
                                    key: _leftRailKey,
                                    child: _LeftRail(
                                      sky: _sky,
                                      onSky: () => setState(() => _sky = !_sky),
                                      onPage: _openPage,
                                    ),
                                  ),
                                ),
                              ),
                              // The right rail: only as tall as its controls and
                              // centred between the strip and Stop. Its popover
                              // (modes or settings) follows the rail's top-left
                              // corner, so opening one never moves the rail.
                              Positioned(
                                right: kSimpleInset,
                                top: railTop,
                                bottom: railBottom,
                                width: railWidth,
                                child: Center(
                                  child: CompositedTransformTarget(
                                    link: _railLink,
                                    child: railTabs
                                        ? _RailTabs(
                                            key: _rightRailKey,
                                            mode: shown,
                                            named: pilot != null
                                                ? SimpleModeScreen.preflight
                                                : null,
                                            popover: _popover,
                                            onPick: _pickTab,
                                            onSettings: () =>
                                                _toggle(_Popover.settings),
                                            footHeight: footHeight,
                                            roomy: railRoomy,
                                          )
                                        : _RightRail(
                                            key: _rightRailKey,
                                            mode: shown,
                                            named: pilot != null
                                                ? SimpleModeScreen.preflight
                                                : null,
                                            popover: _popover,
                                            onModes: () =>
                                                _toggle(_Popover.modes),
                                            onSettings: () =>
                                                _toggle(_Popover.settings),
                                            roomy: railRoomy,
                                          ),
                                  ),
                                ),
                              ),
                              ],
                              // #1562 — the first-time Rig setup sheet, where Plan's
                              // sheet sits: each window and popover after it here
                              // draws over it, and it stays up under Settings so
                              // its ticks follow the edits.
                              Positioned(
                                // Keyed: what comes and goes before it must
                                // not rebuild it from scratch.
                                key: const ValueKey('rig-setup'),
                                left: column,
                                right: railGap,
                                top: popoverTop,
                                bottom: betweenBottom,
                                child: _PhonePlace(
                                  side: side,
                                  alignment: Alignment.topCenter,
                                  width: kSidewaysWideWidth,
                                  child: SimpleRigSetupHost(
                                  autoOpened: _rigSetupOpened,
                                  onOpenRig: _showRigPage,
                                  onOpenOptics: _showRigOptics,
                                  onOpenGuider: () => _openFromPill(SimpleStatusOrigin.guide),
                                ),
                                ),
                              ),
                              // Plan's sheet and Night done: beside the rail;
                              // while imaging, its panel sits there like any
                              // mode's.
                              // Between the status pill and the bottom row (the
                              // plan squares step aside while it shows); a tall
                              // sheet scrolls inside.
                              if (runSheet)
                                Positioned(
                                  // Keeps what was typed when the window turns.
                                  key: const ValueKey('run-sheet'),
                                  // Beside the rail like every mode's panel,
                                  // with the sheet's height (user, 2026-11-04;
                                  // it was centred over the image).
                                  left: column,
                                  right: railGap,
                                  // Centred between the status pill and the
                                  // bottom row (user, 2026-11-04).
                                  top: typingInSheet ? edge : popoverTop,
                                  bottom: typingInSheet && !phone
                                      ? kSimpleInset
                                      : betweenBottom,
                                  child: Visibility(
                                    visible: !modeCovered,
                                    maintainState: true,
                                    child: _PhonePlace(
                                    side: side,
                                    width: kSidewaysWideWidth,
                                    child: phone
                                        ? PhoneSheet(
                                            title: side && pilot != null
                                                ? SimpleModeScreen.preflight
                                                      .labelOf(context.l10n)
                                                : context.l10n.shellModePlan,
                                            steps: side && pilot != null
                                                ? const SimplePreflightStrip(
                                                    bare: true,
                                                  )
                                                : null,
                                            about: side
                                                ? const SimplePlanAbout()
                                                : null,
                                            columns: 3,
                                            onClose: () => setState(() {
                                              _popover = _Popover.none;
                                              _closeSheet();
                                            }),
                                            child: sheet,
                                          )
                                        : sheet,
                                  ),
                                  ),
                                )
                              // Upright, a mode's settings and the queue are a
                              // sheet over the deck.
                              else if (phone && modePopover.ofMode)
                                Positioned(
                                  // Keyed: turning the phone changes what
                                  // stands before it, and must not close what
                                  // is open in it.
                                  key: const ValueKey('phone-mode'),
                                  left: column,
                                  right: railGap,
                                  top: typingTop ?? popoverTop,
                                  bottom: typingBottom ?? betweenBottom,
                                  child: Visibility(
                                    visible: !modeCovered,
                                    maintainState: true,
                                    child: _phoneMode(
                                      modePopover == _Popover.queue
                                          ? SimpleModeScreen.plan
                                          : shown,
                                      screenHost,
                                      side: side,
                                      preflight: pilot != null,
                                    ),
                                  ),
                                )
                              // The rail's own popovers; Settings and Search
                              // have their places of their own.
                              else if (const {
                                    _Popover.modes,
                                    _Popover.settings,
                                    _Popover.queue,
                                  }.contains(_popover) &&
                                  !(phone && _popover == _Popover.modes))
                                Positioned(
                                  left: column,
                                  right: railGap,
                                  top: typingTop ?? popoverTop,
                                  // Plan's bottom limit; the plan squares,
                                  // which its sheet moves, stay clear.
                                  bottom: typingBottom ??
                                      (squaresShown && !preflightPanel
                                          ? popoverBottom
                                          : betweenBottom),
                                  child: CustomSingleChildLayout(
                                    delegate: _BesideRail(
                                      fitWidth: deck,
                                      centre:
                                          preflightPanel ||
                                          (_popover == _Popover.settings &&
                                              shown == SimpleModeScreen.guide),
                                      // The Guider panel keeps the top it
                                      // opened at, whatever its tab or the
                                      // guider's routine (#1884 audit).
                                      held: guiderPanel ? _guiderTop : null,
                                      preferredTop: math.max(
                                        0,
                                        rightRailTop - popoverTop,
                                      ),
                                    ),
                                    child: SingleChildScrollView(
                                        child: _popover == _Popover.queue
                                            ? queuePanel
                                            : _popover == _Popover.modes
                                            ? _ModeGrid(
                                                current: pilot != null
                                                    ? SimpleModeScreen.preflight
                                                    : shown,
                                                onPicked: _pickFromGrid,
                                              )
                                            : SimpleScreen.of(shown)
                                                  .panel(screenHost),
                                    ),
                                  ),
                                ),
                              // Preflight's steps, or the offer to start it, centred
                              // under the strip.
                              if (simplePreflightRow)
                                Positioned(
                                  left: onSky
                                      ? _kSkyColumn
                                      : side
                                      ? 0
                                      : stepsSide,
                                  right: side
                                      ? sideRoom -
                                            math.min(
                                              sideRoom,
                                              onSky ? 440 + _kSkyColumn : 440,
                                            ) +
                                            railGap
                                      : stepsSide,
                                  top: railTop,
                                  child: Center(
                                    child: KeyedSubtree(
                                      key: _simplePreflightRowKey,
                                      child: const SimplePreflightStrip(),
                                    ),
                                  ),
                                ),
                              // The plan squares hug the bottom-right corner, just
                              // above the bottom row, growing left over the right
                              // half (the Info tiles have the left); beside the
                              // rail when it reaches down that far, one square wide
                              // at least. Not before the rail is measured, so they
                              // never slide there.
                              // On a phone they leave a panel being typed in
                              // the room the keyboard leaves.
                              if (!runSheet &&
                                  !preflightPanel &&
                                  !side &&
                                  (squaresShown || !planSquares) &&
                                  !(typingSmall && _popover != _Popover.none) &&
                                  (deck || _rightRailHeight > 0))
                                AnimatedPositioned(
                                  key: const ValueKey('plan-squares'),
                                  left: squaresLeft,
                                  right: squaresBesideRail
                                      ? kSimpleInset * 2 + railWidth
                                      : column,
                                  bottom: aboveStop,
                                  duration: motion,
                                  curve: Curves.easeOut,
                                  child: Align(
                                    alignment: Alignment.bottomRight,
                                    child: SimpleRunTracker(
                                      onTap: () => _toggle(_Popover.queue),
                                    ),
                                  ),
                                ),
                              // The sky's pick, offered to Plan; above the plan
                              // squares while they show. #1778: upright, above
                              // the deck and within its insets, never over it.
                              if (pickShown)
                                Positioned(
                                  // Sideways on a phone, beside the bar.
                                  left: side
                                      ? null
                                      : deck
                                      ? column
                                      : sideways
                                      ? railGap
                                      : 0,
                                  width: side
                                      ? _skyCardWidth(context, sideRoom)
                                      : null,
                                  // Large text scrolls in it.
                                  top: side ? railTop : null,
                                  right: deck
                                      ? column
                                      : sideways || side
                                      ? railGap
                                      : 0,
                                  bottom: pickBottom,
                                  child: Align(
                                    alignment: side
                                        ? Alignment.bottomCenter
                                        : Alignment.center,
                                    child: _SkyPick(
                                      key: pickMeasured ? _slimPickKey : null,
                                      slim: slimPick,
                                      selection: sel,
                                      onImage: _imagePick,
                                      onFrame: pilot != null
                                          ? null
                                          : () {
                                              setState(() => _sky = false);
                                              _pickMode(
                                                SimpleModeScreen.preview,
                                              );
                                            },
                                    ),
                                  ),
                                ),
                              // Settings: a sheet over the dimmed image, from the
                              // strip down to the bottom row; Stop stays above
                              // the veil, within reach.
                              // A device's window: upright a sheet over the
                              // deck, else under the strip's dots.
                              if (_device != null && phone)
                                Positioned(
                                  key: const ValueKey('device-sheet'),
                                  left: column,
                                  right: railGap,
                                  top: typingTop ?? railTop,
                                  bottom: typingBottom ?? betweenBottom,
                                  child: _PhonePlace(
                                    side: side,
                                    alignment: Alignment.topLeft,
                                    width: _wideWindows.contains(_device)
                                        ? _kSideWindow
                                        : kSidewaysPanelWidth,
                                    child: PhoneSheet(
                                      columns: _wideWindows.contains(_device)
                                          ? 2
                                          : 1,
                                      title: _deviceTitle(context, _device!),
                                      about: _DeviceAbout(_device!),
                                      onClose: () =>
                                          setState(() => _device = null),
                                      child: PhoneSheetBody(
                                        key: ValueKey(_device),
                                        children: [_deviceWindows[_device]!],
                                      ),
                                    ),
                                  ),
                                )
                              else if (_device != null)
                                Positioned(
                                  left: _topLeftOverlayLeft(context),
                                  top: railTop,
                                  // Never past the bottom row: a tall window
                                  // (a many-slot filter wheel) scrolls. The
                                  // Guider window may go over the guiding bar,
                                  // so its options fit (user, 2026-11-11).
                                  bottom: _device == 'eq.guider'
                                      ? kSimpleInset
                                      : aboveRow,
                                  // Never wider than the screen beside it: a
                                  // narrow one puts the Mount pad under its rows.
                                  width: math.min(
                                    (_device == 'eq.mount'
                                            ? kSimpleMountWindowWidth
                                            : kSimpleDeviceWindowWidth) *
                                        simpleRailScale(context),
                                    // On a phone sideways, clear of the right
                                    // rail and Stop too.
                                    (sideways ? safeWidth : width) -
                                        _topLeftOverlayLeft(context) -
                                        (sideways ? railGap : kSimpleInset),
                                  ),
                                  child: Align(
                                    alignment: Alignment.topLeft,
                                    child: SimplePanel(
                                      child: SingleChildScrollView(
                                        padding: const EdgeInsets.all(
                                          AraSpace.s16,
                                        ),
                                        child: _deviceWindows[_device]!,
                                      ),
                                    ),
                                  ),
                                ),
                              // Search drops from the strip, centred.
                              if (_popover == _Popover.search)
                                Positioned(
                                  // Keyed: turning a phone keeps the words.
                                  key: const ValueKey('search'),
                                  // On a phone held sideways over the banner
                                  // too, for the height.
                                  top:
                                      typingTop ??
                                      (side && !tall ? 0 : railTop),
                                  left: 0,
                                  right: side ? railGap : 0,
                                  bottom: typingBottom ?? aboveRow,
                                  child: Align(
                                    alignment: side
                                        ? Alignment.topRight
                                        : Alignment.topCenter,
                                    child: SizedBox(
                                      width: side
                                          ? math.min(
                                              sideRoom,
                                              kSidewaysWideWidth *
                                                  simpleRailScale(context),
                                            )
                                          : deck
                                          ? safeWidth - column * 2
                                          : math.min(
                                              480.0,
                                              width - kSimpleInset * 2,
                                            ),
                                      child: SimpleSearchPanel(
                                        onHit: _openHit,
                                        onClose: () => setState(_closePopover),
                                      ),
                                    ),
                                  ),
                                ),
                              // The bell's list, under the bell and beside the
                              // rail: Stop and the shutter stay in reach.
                              if (_popover == _Popover.notices)
                                Positioned(
                                  top: railTop,
                                  left: column,
                                  right: railGap,
                                  bottom: phone ? betweenBottom : aboveRow,
                                  child: Align(
                                    alignment: deck
                                        ? Alignment.bottomCenter
                                        : Alignment.topRight,
                                    child: SizedBox(
                                      width: deck
                                          ? null
                                          : side
                                          ? _sideNarrow(context, sideRoom)
                                          : math.min(
                                              kSimpleNoticesWidth *
                                                  simpleRailScale(context),
                                              width - kSimpleInset - railGap,
                                            ),
                                      child: SimplePanel(
                                        child: NotificationList(
                                          phone: phone,
                                          key: const Key('simple-notices'),
                                          onClose: () =>
                                              setState(_closePopover),
                                          // What is wrong right now, folded.
                                          footer: const [
                                            DiagnosticPanel(),
                                            FaultPanel(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (_popover == _Popover.ara && phone)
                                Positioned(
                                  top: railTop,
                                  left: column,
                                  right: railGap,
                                  bottom: betweenBottom,
                                  child: _PhonePlace(
                                    side: side,
                                    alignment: Alignment.topLeft,
                                    width: kSidewaysPanelWidth,
                                    child: _AraPhoneSheet(
                                      onClose: () => setState(_closePopover),
                                    ),
                                  ),
                                )
                              else if (_popover == _Popover.ara)
                                Positioned(
                                  top: kSimpleInset * 2 + barHeight,
                                  left: _topLeftOverlayLeft(context),
                                  child: _AraSheet(
                                    onClose: () => setState(
                                      () => _popover = _Popover.none,
                                    ),
                                  ),
                                ),
                              // The Gear panel hangs from its button.
                              if (phone && _popover == _Popover.gear) ...[
                                if (deck)
                                Positioned(
                                  left: 0,
                                  top: kSimpleInset + barHeight,
                                  right: 0,
                                  bottom: deckTop,
                                  child: ModalBarrier(
                                    key: const Key('simple-gear-barrier'),
                                    color: AraColors.popoverShade,
                                    onDismiss: () => setState(
                                      () => _popover = _Popover.none,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: column,
                                  top: railTop,
                                  right: railGap,
                                  bottom: rowBottom,
                                  child: _PhonePlace(
                                    side: side,
                                    alignment: side
                                        ? Alignment.topLeft
                                        : Alignment.topCenter,
                                    width: kSidewaysPanelWidth,
                                    child: _GearPanel(
                                      from: side
                                          ? _bannerFits(context, ref, sideRoom)
                                          : null,
                                      onClose: () => setState(_closePopover),
                                      onAll: () => _openMenu(section: 'Devices'),
                                    ),
                                  ),
                                ),
                              ],
                              // The deck's menu: over everything but the deck,
                              // so the shutter and STOP stay in reach. A tap
                              // beside it closes it, over the sky page too.
                              if (phone && _popover == _Popover.modes) ...[
                                if (deck)
                                Positioned(
                                  left: 0,
                                  top: 0,
                                  right: 0,
                                  bottom: deckTop,
                                  child: ModalBarrier(
                                    key: const Key('companion-menu-barrier'),
                                    color: AraColors.popoverShade,
                                    onDismiss: () => setState(
                                      () => _popover = _Popover.none,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: column,
                                  top: railTop,
                                  right: railGap,
                                  bottom: rowBottom,
                                  child: _PhonePlace(
                                    side: side,
                                    alignment: side ? Alignment.topRight : null,
                                    width: kSidewaysWideWidth,
                                    child: CompanionMenu(
                                      current: pilot != null
                                          ? SimpleModeScreen.preflight
                                          : shown,
                                      info: ref.watch(simpleInfoShownProvider),
                                      // Sideways a sheet may wait under it.
                                      onSection: side ? _pickTab : _pickFromGrid,
                                      onPage: (page) {
                                        setState(_closePopover);
                                        _openPage(page);
                                      },
                                      onInfo: () {
                                        setState(
                                          () => _popover = _Popover.none,
                                        );
                                        _tapInfo();
                                      },
                                    ),
                                  ),
                                ),
                              ],
                              if (_popover == _Popover.menu) ...[
                                // Under the strip, which stays live (its
                                // gear closes Settings, the rest still work).
                                if (!side)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  top: kSimpleInset + barHeight,
                                  child: ClipPath(
                                    clipper: deck
                                        ? _AroundDeckStop(stopSize, column)
                                        : null,
                                    child: GestureDetector(
                                      key: const Key('simple-menu-veil'),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => setState(
                                        () => _popover = _Popover.none,
                                      ),
                                      child: const OverSky(
                                        child: ColoredBox(
                                          color: AraColors.popoverShade,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: column,
                                  right: railGap,
                                  top: typingTop != null && side
                                      ? typingTop
                                      : railTop,
                                  bottom: phone ? betweenBottom : aboveFoot,
                                  // Under the gear, as wide as its content
                                  // needs (user, 2026-11-04: window-wide was
                                  // mostly empty space).
                                  child: Align(
                                    alignment: Alignment.topRight,
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        // Grows with the text, like the rails.
                                        maxWidth: side
                                            ? kSidewaysWideWidth *
                                                  simpleRailScale(context)
                                            : phone
                                            ? double.infinity
                                            :
                                            kSimpleSettingsMaxWidth *
                                            simpleRailScale(context),
                                      ),
                                      child: _SettingsSheet(
                                        key: ValueKey((
                                          _menuSection,
                                          _revealStorage,
                                        )),
                                        section: _menuSection,
                                        phone: phone,
                                        list: _menuList,
                                        row: _menuRow,
                                        revealStorage: _revealStoragePending,
                                        onOpenGuider: () => _openFromPill(
                                          SimpleStatusOrigin.guide,
                                        ),
                                        onAll: () => unawaited(
                                          _openSettings(SettingsPlace.list),
                                        ),
                                        onGuiderPage: _openGuiderPage,
                                        onClose: () => setState(_closePopover),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              // Stop on its own at the bottom, under the rail (a phone
                              // held sideways; desktop and iPad have it as the foot).
                              if (footShown)
                                Positioned(
                                  right: kSimpleInset,
                                  top: footTop,
                                  width: railWidth,
                                  height: footHeight,
                                  child: const OverSky(
                                    child: EmergencyStopButton(railFoot: true),
                                  ),
                                )
                              else if (!phone && !railFoot)
                              Positioned(
                                right:
                                    kSimpleInset + (railWidth - stopSize) / 2,
                                bottom: kSimpleInset,
                                width: stopSize,
                                height: stopSize,
                                child: const OverSky(
                                  child: EmergencyStopButton(compact: true),
                                ),
                              ),
                            ],
                          ),
                          ),
                        ),
                        // #1559 — a narrow window's bar, or the card it opens over the rails.
                        if (noRig && cardNarrow && !(typingSmall && opened))
                          cardOpen ? rigCard : rigBar
                        else if (noRig && typingSmall && !opened)
                          rigCard,
                        // Above the rail only when it would cover them, and
                        // above a phone's open window or popover once opened.
                        pillsOnTop ? messagePills : emptyPillSlot,
                        // The full picture keeps STOP where the bar has it.
                        if (side && !panels) ...[
                          Positioned(
                            right: (railWidth - stopSize) / 2,
                            bottom: AraSpace.s8,
                            child: OverSky(child: CompanionStop(key: _stopKey)),
                          ),
                          Positioned(
                            left: 0,
                            right: railGap,
                            bottom: AraSpace.s8,
                            child: IgnorePointer(
                              child: Center(
                                child: SimplePanel(
                                  key: const Key('simple-show-controls'),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AraSpace.s16,
                                    vertical: AraSpace.s8,
                                  ),
                                  child: Text(
                                    context.l10n.shellTapForControls,
                                    style: kSimpleText,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    ),
                    ),
                      ],
                    ),
                    ),
                  ),
                ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [thumbnail] with an info mark in its corner that shows the Art's credit
/// on a tap; the thumbnail alone when the Art has no credit. The Sky Map's
/// pick and Plan's target card share it (CC BY asks for the credit).
Widget simpleArtCredit(
  BuildContext context,
  AlbumArt art,
  Key key,
  Widget thumbnail,
) {
  final credit = art.creditLine;
  if (credit == null) return thumbnail;
  return Tooltip(
    key: key,
    message: context.l10n.albumArtCredit(credit),
    triggerMode: TooltipTriggerMode.tap,
    showDuration: const Duration(seconds: 4),
    child: Stack(
      children: [
        thumbnail,
        const Positioned(
          right: 2,
          bottom: 2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AraColors.overlayScrim,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.info_outline,
              size: 14,
              color: AraColors.textSecondary,
            ),
          ),
        ),
      ],
    ),
  );
}


/// The object picked in the sky, over it: its Album Art and credit if any,
/// name, type and altitude, Go to (the mount, after one question), and Image
/// this, which opens Plan's sheet with it. On an upright phone the buttons take
/// a row of their own, so the name keeps its room. [slim]: the name and Image
/// this alone, in one row.
class _SkyPick extends ConsumerWidget {
  const _SkyPick({
    super.key,
    required this.selection,
    required this.onImage,
    this.onFrame,
    this.slim = false,
  });

  final bool slim;
  final PlanetariumSelection selection;
  final VoidCallback onImage;

  /// Opens Preview, once the mount is there; null in Preflight, which has it.
  final VoidCallback? onFrame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (slim) {
      return SimplePanel(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: AraSpace.s16,
          children: [
            Flexible(
              child: Text(
                selection.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            _imageThis(context),
          ],
        ),
      );
    }
    if (simpleUpright(context, ref) || simpleSideways(context, ref)) {
      return PhoneSkyPick(
        selection: selection,
        onImage: onImage,
        onFrame: onFrame,
      );
    }
    // The card renders at once; the Art joins when the manifest and catalog
    // have loaded.
    final manifest = ref.watch(albumManifestProvider).value;
    final catalog = ref.watch(bundledCatalogProvider).value;
    final art = manifest == null || catalog == null
        ? null
        : skyPickArt(selection.designations, selection.name, catalog, manifest);
    // No Art: the survey cutout stands in once it is cached or fetched.
    final survey = art == null ? surveyPicture(ref, selection) : null;
    return _card(context, art, survey);
  }

  Widget _imageThis(BuildContext context) => FilledButton(
    key: const Key('simple-sky-image-this'),
    onPressed: onImage,
    child: Text(context.l10n.shellImageThis),
  );

  Widget _card(
    BuildContext context,
    AlbumArt? art,
    Uint8List? survey,
  ) {
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: AraSpace.s16,
      children: [
        if (art != null)
          // A small portrait thumbnail at the Album's aspect, on its backdrop.
          // The credit CC BY asks for is behind the info mark: a tap (or a
          // hover) on the thumbnail shows it.
          simpleArtCredit(
            context,
            art,
            const Key('simple-sky-art-credit'),
            Semantics(
              image: true,
              label: selection.name,
              child: ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AraRadius.container),
                  child: ColoredBox(
                    color: AraColors.albumArtBackdrop,
                    child: SizedBox(
                      width: 52,
                      child: AspectRatio(
                        aspectRatio: albumCardAspect,
                        child: Image.asset(
                          art.asset!,
                          key: const Key('simple-sky-art'),
                          fit: BoxFit.cover,
                          cacheWidth: 156, // 3x of 52 px (iPad)
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (survey != null)
          SurveyThumb(
            key: const Key('simple-sky-survey'),
            bytes: survey,
            size: 52,
            radius: AraRadius.container,
          ),
        // Wraps in a narrow window (or a longer language) so Image this
        // keeps its place.
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                selection.name,
                style: kSimpleText.copyWith(fontWeight: FontWeight.w600),
              ),
              Text(
                [
                  if (selection.kind.isNotEmpty) selection.kind,
                  simpleTargetStatus(selection, context.l10n),
                ].join(' · '),
                style: kSimpleText.copyWith(
                  fontSize: AraFontSize.simpleCaption,
                  color: selection.belowHorizon
                      ? AraColors.accentBusy
                      : AraColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: AraSpace.s8,
          children: [const SimpleSkyGoToButton(), _imageThis(context)],
        ),
      ],
    );
    return SimplePanel(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          row,
          SimpleSkyGoToPart(selection: selection),
        ],
      ),
    );
  }
}

/// Fades the panels out for the immersive view (220 ms, instant with reduced
/// motion) and stops them taking taps while hidden.
class _Fade extends StatelessWidget {
  const _Fade({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotionOf(context);
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: reduce ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          child: child,
        ),
      ),
    );
  }
}

/// The sideways banner's height, and the gap under it.
const double _kBannerHeight = 50;
const double _kBannerGap = 6;

/// More height than this under the banner is no phone's.
const double _kTallRoom = 480;

/// A sideways device window with a drawn control beside its rows.
const double _kSideWindow = 560;

double _sideNarrow(BuildContext context, double room) =>
    math.min(room, kSidewaysPanelWidth * simpleRailScale(context));

EdgeInsets _atLeast(EdgeInsets a, EdgeInsets b) => EdgeInsets.fromLTRB(
  math.max(a.left, b.left),
  math.max(a.top, b.top),
  math.max(a.right, b.right),
  math.max(a.bottom, b.bottom),
);

/// Where a sideways phone's panels stand, from the screen's edges: under the
/// banner, left of the bar.
EdgeInsets simpleSidePanelInsets(BuildContext context) {
  final safe = _atLeast(MediaQuery.paddingOf(context), kSidewaysEdge);
  return safe +
      EdgeInsets.only(
        top: _kBannerHeight + _kBannerGap,
        right: kSideBarWidth * simpleRailScale(context) + AraSpace.s8,
      );
}

/// Where a sheet stands: at the foot over the deck, as wide as the room;
/// sideways at [alignment] beside the bar, [width] wide at 1x text.
class _PhonePlace extends StatelessWidget {
  const _PhonePlace({
    required this.side,
    this.alignment,
    required this.width,
    required this.child,
  });

  final bool side;

  /// Null: at the foot, sideways in the right corner.
  final Alignment? alignment;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: side
        ? alignment ?? Alignment.bottomRight
        : alignment == Alignment.topCenter
        ? Alignment.topCenter
        : Alignment.bottomCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: side ? width * simpleRailScale(context) : double.infinity,
      ),
      child: child,
    ),
  );
}

/// How many device icons the sideways banner shows, its last square being the
/// "+N" for the others; null when all of them fit.
int? _bannerFits(BuildContext context, WidgetRef ref, double room) {
  final slots = ((room - _kBannerRest - 44.0 * _stripButtons(ref)) / 44).floor();
  final shown = _bannerDevices(ref).length;
  return shown <= slots ? null : math.max(0, slots - 1);
}

/// What the banner's mark, line and margins take, without its buttons.
const double _kBannerRest = 8 + 44 + 13 + 4 + 2;

/// The devices on the banner, by their place in [TopEquipmentChips]: connected
/// or at fault; with the link down, those last known.
List<int> _bannerDevices(WidgetRef ref) => [
  for (final (i, level) in TopEquipmentChips.levels(ref).indexed)
    if (level != StatusLevel.disconnected) i,
];

/// The sideways banner's devices: as many icons as fit, then one square for the
/// rest with the state behind it that most needs a look.
class _BannerDevices extends ConsumerWidget {
  const _BannerDevices({
    required this.device,
    required this.moreOpen,
    required this.onMore,
  });

  /// The device whose window is open.
  final String? device;
  final bool moreOpen;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = _bannerDevices(ref);
    final levels = TopEquipmentChips.levels(ref);
    final offline = !ref.watch(serverLinkUpProvider);
    return EquipmentChipHideDisconnected(
      child: Builder(
        builder: (context) {
          final chips = const TopEquipmentChips().chips(context);
          return LayoutBuilder(
            builder: (context, box) {
              final slots = (box.maxWidth / 44).floor();
              final fit = devices.length <= slots
                  ? devices.length
                  : math.max(0, slots - 1);
              final rest = devices.skip(fit);
              return Row(
                children: [
                  for (final i in devices.take(fit))
                    EquipmentChipBanner(
                      selected: device == TopEquipmentChips.panels[i],
                      offline: offline,
                      child: chips[i],
                    ),
                  if (rest.isNotEmpty)
                    Semantics(
                      key: const Key('simple-gear-button'),
                      button: true,
                      expanded: moreOpen,
                      label: context.l10n.shellGearMore,
                      excludeSemantics: true,
                      onTap: onMore,
                      child: BannerButton(
                        selected:
                            moreOpen ||
                            rest.any(
                              (i) => device == TopEquipmentChips.panels[i],
                            ),
                        filled: true,
                        onTap: onMore,
                        mark: BannerMark(
                          offline: offline,
                          level: rest
                              .map((i) => levels[i])
                              .reduce(
                                (a, b) =>
                                    statusLevelRank(b) > statusLevelRank(a)
                                    ? b
                                    : a,
                              ),
                        ),
                        child: Text(
                          '+${rest.length}',
                          textScaler: TextScaler.noScaling,
                          style: kSimpleText.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// The last frame's histogram by itself, once it has data.
class _FrameHistogram extends ConsumerWidget {
  const _FrameHistogram();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = _histogramFrame(ref);
    final histogram = id == null
        ? null
        : ref.watch(frameHistogramProvider(id)).asData?.value;
    return histogram == null
        ? const SizedBox.shrink()
        : _HistogramBar(histogram, compact: true);
  }
}

/// The sideways histogram at its widest at 1x text (pt-BR), with a gap.
const double _kSideHistogram = 190;

/// Where the sky page puts its own buttons with nothing over them, and how far
/// from its right edge they and their cards reach on a phone held sideways
/// (assets/stellarium/index.html).
const double _kSkyTop = 88;
const double _kSkyButtons = 386;

/// On a phone held sideways: that page's column of buttons with the gap beside
/// it, and how wide its cards are; the picked object's grows with the text.
const double _kSkyColumn = 68;
const double _kSkyCard = 300;

double _skyCardWidth(BuildContext context, double room) =>
    math.min(room - _kSkyColumn, _kSkyCard * simpleRailScale(context));

/// The Settings veil on a phone held upright, less the deck's Stop in the
/// bottom right corner: Stop is drawn under the veil there, and stays within
/// reach all the same.
class _AroundDeckStop extends CustomClipper<Path> {
  const _AroundDeckStop(this.stop, this.column);

  final double stop;

  /// The deck's distance from the edges ([simpleColumnMargin]).
  final double column;

  @override
  Path getClip(Size size) {
    final corner = size.bottomRight(Offset.zero) -
        Offset(
          column + CompanionDeck.sidePadding,
          kSimpleInset + CompanionDeck.padding,
        );
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromPoints(corner - Offset(stop, stop), corner),
          const Radius.circular(AraRadius.simplePanel),
        ),
      );
  }

  @override
  bool shouldReclip(_AroundDeckStop old) =>
      old.stop != stop || old.column != column;
}

/// One floating panel: overlay scrim, 10 px corners, a Hairline contour.
/// Every Simple Mode panel's look: the 90 % scrim over a blur of the image
/// behind ([AraBlur.panel]), first the Settings sheet's and the device
/// windows', now every panel's, for legibility (user, 2026-11-04).
class SimplePanel extends StatelessWidget {
  const SimplePanel({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => simpleFrost(
    Container(
      key: const Key('simple-frosted-surface'),
      padding: padding,
      decoration: const BoxDecoration(color: AraColors.overlayScrim),
      // On top, not a border, so the contour takes no room from the content.
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: AraColors.border),
        borderRadius: BorderRadius.circular(AraRadius.simplePanel),
      ),
      child: child,
    ),
  );
}

/// The panel blur under [child], clipped to the panels' 10 px corners: for
/// the surfaces that draw their own scrim (pills, tiles, plan squares).
/// Grouped: the shell's [BackdropGroup] blurs the image once for all of them.
/// On Linux the sky keeps clear of each ([OverSky]).
Widget simpleFrost(Widget child) => OverSky(
  child: ClipRRect(
    borderRadius: BorderRadius.circular(AraRadius.simplePanel),
    child: AraBlur.panel == 0
        ? child
        : BackdropFilter.grouped(
            filter: ImageFilter.blur(
              sigmaX: AraBlur.panel,
              sigmaY: AraBlur.panel,
            ),
            child: child,
          ),
  ),
);

/// Device dots (connected gear only), then Night mode and the Settings menu.
/// A rail popover in its room: right-aligned, at [preferredTop] (level with
/// the rail) when it fits below, moved up as much as it needs when it doesn't;
/// or, with [centre], centred in the room (Preflight's step panels).
/// A panel's top as first placed.
class _HeldTop {
  double? top;

  void clear() => top = null;
}

class _BesideRail extends SingleChildLayoutDelegate {
  const _BesideRail({
    required this.preferredTop,
    this.centre = false,
    this.fitWidth = false,
    this.held,
  });

  final double preferredTop;
  final bool centre;

  /// The panel's first top in a room is kept here; after it, the panel keeps
  /// it and grows down, scrolling past the room's bottom (#1884 audit: the
  /// Guider's tabs moved by half of each change in its height).
  final _HeldTop? held;

  // A room that changes under it (a pill above, the guiding bar below) keeps
  // the top too, inside the room.
  double? _heldTop(double room) => held?.top?.clamp(0.0, room);

  /// The portrait deck (#1775): the panel keeps inside the room, both edges
  /// on screen.
  final bool fitWidth;

  // Otherwise height only: a panel wider than a landscape phone runs off its
  // left edge, as before.
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxHeight:
            constraints.maxHeight - (_heldTop(constraints.maxHeight) ?? 0),
        maxWidth: fitWidth ? constraints.maxWidth : double.infinity,
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final room = math.max(0.0, size.height - childSize.height);
    final top =
        _heldTop(size.height) ??
        (centre ? room / 2 : preferredTop.clamp(0, room).toDouble());
    if (held != null && held!.top == null) {
      held!.top = top;
    }
    return Offset(size.width - childSize.width, top);
  }

  @override
  bool shouldRelayout(_BesideRail old) =>
      old.preferredTop != preferredTop ||
      old.centre != centre ||
      old.fitWidth != fitWidth ||
      old.held != held;
}

/// Whether any top-bar chip shows: a device not disconnected, or a standing
/// fault (the chips' own rule).
bool _anyDeviceShown(WidgetRef ref) {
  if (!ref.watch(serverLinkUpProvider)) return false;
  if (ref.watch(activeFaultsProvider).byDeviceType.isNotEmpty) return true;
  return _deviceLevels(ref).any((l) => l != StatusLevel.disconnected);
}

/// The state that most needs a look, over every device's own and its faults.
StatusLevel _worstDevice(WidgetRef ref) => [
  ..._deviceLevels(ref),
  for (final f in ref.watch(activeFaultsProvider).byDeviceType.values) f.level,
].fold(
  StatusLevel.disconnected,
  (worst, l) => statusLevelRank(l) > statusLevelRank(worst) ? l : worst,
);

List<StatusLevel> _deviceLevels(WidgetRef ref) => [
  equipmentChipLevel(ref.watch(cameraStatusProvider)),
  equipmentChipLevel(ref.watch(mountProvider)),
  equipmentChipLevel(ref.watch(focuserProvider)),
  equipmentChipLevel(ref.watch(filterWheelProvider)),
  equipmentChipLevel(ref.watch(rotatorProvider)),
  equipmentChipLevel(ref.watch(flatPanelProvider)),
  equipmentChipLevel(ref.watch(weatherProvider)),
  equipmentChipLevel(ref.watch(safetyMonitorProvider)),
  equipmentChipLevel(ref.watch(domeProvider)),
  guiderChipLevel(ref.watch(guiderStatusProvider)),
  switchChipLevel(
    ref.watch(switchListProvider),
    acting: ref.watch(switchActingProvider),
  ),
];

/// The note that stands in for the device icons: link up, no gear shown, or
/// no rig at all.
TextStyle get _kStripNote => kSimpleText.copyWith(fontWeight: FontWeight.w600);

/// The note's vertical padding and horizontal padding as a button.
const _kNotePadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

/// The note's words: no gear, no rig, or a rig that a person shut down.
String _stripNote(AppLocalizations l10n, WidgetRef ref) {
  if (ref.watch(serverLinkUpProvider)) return l10n.shellNoDevices;
  if (!ref.watch(rigLeavesProvider)) return l10n.shellRigNotConnected;
  return ref.watch(shutdownProvider.select((s) => s.restart))
      ? l10n.shutdownRestarting
      : l10n.shutdownGoing;
}

/// What the strip's row has for the Ara mark, the device icons and the buttons.
double _stripWidth(BuildContext context) =>
    MediaQuery.sizeOf(context).width - kSimpleInset * 2 - 12;

/// The buttons at the strip's right end, 44 px each where it is narrow. A phone
/// has no Switch look.
int _stripButtons(WidgetRef ref) => ref.watch(companionModeProvider) ? 5 : 6;

/// Whether the mark stands beside the buttons; else it leads the second row.
bool _markFitsStrip(BuildContext context, WidgetRef ref) =>
    _stripWidth(context) >= 44 * (1 + _stripButtons(ref));

/// Whether the device icons swipe in the strip's one row: beside the mark and
/// the buttons there is room for most of one. A window narrower than that (under
/// 344 px on a phone, 388 px elsewhere) gives them a row of their own.
bool _iconsFitStrip(BuildContext context, WidgetRef ref) =>
    _stripWidth(context) >= 44 * (1 + _stripButtons(ref)) + 36;

/// The height a second row adds to the strip: none while the device icons swipe
/// in the first ([_iconsFitStrip]). On an upright phone (#1777) the note that
/// stands in for them always has that row, at the user's text size, as many
/// lines as it takes at the width the strip leaves it (never shrunk).
double _stripSecondRow(
  BuildContext context,
  WidgetRef ref, {
  required bool phone,
}) {
  final anyDevice = _anyDeviceShown(ref);
  if (_iconsFitStrip(context, ref) && (anyDevice || !phone)) return 0;
  if (anyDevice) return 44;
  final painter = TextPainter(
    text: TextSpan(text: _stripNote(context.l10n, ref), style: _kStripNote),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: _noteWidth(context, ref));
  final height = painter.height + _kNotePadding.vertical;
  painter.dispose();
  return math.max(44, height);
}

/// What the strip's second row leaves the note's words: the screen less the
/// insets (16 each side), the strip's 8 and 4 px, and the button's padding.
double _noteWidth(BuildContext context, WidgetRef ref) =>
    _stripWidth(context) -
    _kNotePadding.horizontal -
    (_markFitsStrip(context, ref) ? 0 : 44);


class _StatusStrip extends ConsumerWidget {
  const _StatusStrip({
    required this.stacked,
    required this.side,
    required this.open,
    required this.device,
    required this.onAra,
    required this.onNotices,
    required this.onSearch,
    required this.onSettings,
    required this.onDevices,
    required this.gearOpen,
    required this.onGear,
    required this.onFullUi,
  });

  /// #1777 — an upright phone: the device icons are 44 px targets, and the
  /// "no devices" note takes a second row of its own ([_stripSecondRow]).
  final bool stacked;

  /// A phone held sideways: one row, with what is open lit.
  final bool side;
  final _Popover open;
  final String? device;

  /// Opens Settings › Devices (the no-devices note).
  final VoidCallback onDevices;

  /// An upright phone's one button for all devices ([_GearButton]).
  final bool gearOpen;
  final VoidCallback onGear;

  /// Opens the OpenAstro Ara sheet (the mark).
  final VoidCallback onAra;

  /// Opens the rig's list of notices (the bell).
  final VoidCallback onNotices;

  final VoidCallback onSearch;
  final VoidCallback onSettings;

  /// Leaves Simple Mode, the way the Full UI's button enters it.
  final VoidCallback onFullUi;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final night = switch (ref.watch(nightModeProvider)) {
      AsyncData(:final value) => value,
      _ => false,
    };
    final leaving = ref.watch(rigLeavesProvider);
    // A rig that a person shut down is no fault: its note is not amber.
    final linkUp = ref.watch(serverLinkUpProvider) || leaving;
    final anyDevice = _anyDeviceShown(ref);
    final twoRows =
        !side &&
        (!_iconsFitStrip(context, ref) || (stacked && !anyDevice));
    // Only gear that's connected; a fault still shows. With none of it
    // showing, a note says so and opens Devices.
    // Sideways a dropped link keeps the icons, hollow: the card says the rest.
    final devices = side && _bannerDevices(ref).isNotEmpty && !leaving
        ? _BannerDevices(
            device: device,
            moreOpen: gearOpen,
            onMore: onGear,
          )
        : anyDevice && stacked
        ? _GearButton(open: gearOpen, onTap: onGear)
        : anyDevice
        ? EquipmentChipCompact(
            compact: true,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: const EquipmentChipHideDisconnected(
                child: TopEquipmentChips(),
              ),
            ),
          )
        : TextButton(
            key: const Key('simple-no-devices'),
            onPressed: leaving
                ? () => ref.read(shutdownProvider.notifier).show()
                : onDevices,
            // No rig is amber (needs a look), not the link blue, which reads
            // as connecting.
            style: twoRows
                ? TextButton.styleFrom(
                    foregroundColor: linkUp ? null : AraColors.accentWarning,
                    textStyle: _kStripNote,
                    padding: _kNotePadding,
                    alignment: Alignment.centerLeft,
                  )
                : linkUp
                ? null
                : TextButton.styleFrom(
                    foregroundColor: AraColors.accentWarning,
                  ),
            child: Text(_stripNote(context.l10n, ref)),
          );
    // Where the strip is narrow, 44 px each (the touch minimum) and no
    // hairline, so the device icons keep room.
    final narrow = stacked || MediaQuery.sizeOf(context).width < 440;
    final tight = narrow || side
        ? IconButton.styleFrom(
            padding: EdgeInsets.zero,
            minimumSize: const Size.square(44),
            fixedSize: const Size.square(44),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          )
        : null;
    // Sideways blue says "this is open", and a second tap closes it.
    final blue = IconButton.styleFrom(
      backgroundColor: AraColors.selectionBg,
      foregroundColor: AraColors.selectionFg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AraRadius.simplePanel)),
      ),
    ).merge(tight);
    ButtonStyle? lit(_Popover p) => side && open == p ? blue : tight;
    final mark = [
      // The brand is a control: it opens the OpenAstro Ara sheet (#1602).
      IconButton(
        key: const Key('simple-ara-mark'),
        icon: const AraMark(size: 30),
        style: lit(_Popover.ara),
        tooltip: kAppName,
        onPressed: onAra,
      ),
      // A hairline sets the brand apart from the device dots, which
      // otherwise read as one more device (user, 2026-11-06).
      if (!narrow) Container(
        key: const Key('simple-ara-divider'),
        width: 1,
        height: 28,
        margin: side
            ? const EdgeInsets.symmetric(horizontal: 6)
            : const EdgeInsets.only(left: AraSpace.s4, right: AraSpace.s12),
        color: AraColors.border,
      ),
    ];
    final buttons = [
      NotificationBell(
        key: const Key('simple-bell'),
        iconSize: 22,
        // Sideways the open list is under it: nothing to count.
        counts: !side || open != _Popover.notices,
        style: lit(_Popover.notices),
        onPressed: onNotices,
      ),
      // Simple Mode's own search: the sky, its settings, its modes and
      // the Image Library; nothing it finds leads out.
      IconButton(
        key: const Key('simple-search-button'),
        icon: const Icon(Icons.search, size: 22),
        style: lit(_Popover.search),
        tooltip: context.l10n.shellSearch,
        onPressed: onSearch,
      ),
      IconButton(
        icon: Icon(
          night ? Icons.nights_stay : Icons.nights_stay_outlined,
          size: 22,
          color: night ? AraColors.accentInfo : null,
        ),
        style: tight,
        tooltip: night
            ? context.l10n.shellNightModeOn
            : context.l10n.shellNightMode,
        onPressed: () => ref.read(nightModeProvider.notifier).set(!night),
      ),
      SwitchLookButton(style: tight, onPressed: onFullUi),
      IconButton(
        icon: const Icon(Icons.settings_outlined, size: 22),
        style: lit(_Popover.menu),
        tooltip: context.l10n.shellSettings,
        onPressed: onSettings,
      ),
      ShutdownButton(
        style: side && ref.watch(shutdownProvider.select((s) => s.open))
            ? blue
            : tight,
      ),
    ];
    return SimplePanel(
      padding: const EdgeInsets.only(left: 8, right: 4),
      child: twoRows
          ? Column(
              children: [
                SizedBox(
                  height: kSimpleBarHeight,
                  child: Row(
                    children: [
                      if (_markFitsStrip(context, ref)) ...mark,
                      const Spacer(),
                      ...buttons,
                    ],
                  ),
                ),
                Expanded(
                  child: Row(
                    children: [
                      if (!_markFitsStrip(context, ref)) ...mark,
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: devices,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : Row(
              children: [
                ...mark,
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: devices),
                ),
                ...buttons,
              ],
            ),
    );
  }
}

/// The connected devices in one button on an upright phone's strip: the word
/// and the worst of their states. Where the word has no room, an icon.
class _GearButton extends ConsumerWidget {
  const _GearButton({required this.open, required this.onTap});

  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = _worstDevice(ref);
    final color = open ? AraColors.selectionFg : AraColors.textPrimary;
    final style = kSimpleText.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: color,
    );
    return LayoutBuilder(
      builder: (context, room) {
        final words = TextPainter(
          text: TextSpan(text: context.l10n.shellGear, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final worded = words.width.ceil() + 6 * 2 + 10 + 18 + 4 * 2 <= room.maxWidth;
        words.dispose();
        return Semantics(
          key: const Key('simple-gear-button'),
          button: true,
          expanded: open,
          label: '${context.l10n.shellGear} (${level.name})',
          excludeSemantics: true,
          onTap: onTap,
          child: Material(
            color: open ? AraColors.selectionBg : AraColors.bgInput,
            borderRadius: BorderRadius.circular(22),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(22),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44, minWidth: 36),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: worded ? 6 : 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: worded ? 4 : 2,
                    children: [
                      StatusBlink(
                        on: level == StatusLevel.active,
                        child: StatusDot.of(level),
                      ),
                      if (worded) ...[
                        Text(context.l10n.shellGear, maxLines: 1, style: style),
                        Icon(
                          open ? Icons.expand_less : Icons.expand_more,
                          size: 18,
                          color: color,
                        ),
                      ] else
                        Icon(Icons.developer_board, size: 18, color: color),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// What [_GearButton] opens: a tile a device, connected or at fault, and one
/// to all of them in Settings.
class _GearPanel extends ConsumerWidget {
  const _GearPanel({this.from, required this.onClose, required this.onAll});

  /// Sideways: how many devices the banner shows itself; the rest are here.
  /// Null: all of them.
  final int? from;

  final VoidCallback onClose;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return SimplePanel(
      key: const Key('simple-gear-panel'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PhoneSheetHeader(
            title: from == null ? l10n.shellGear : l10n.shellGearMore,
            about: from == null
                ? null
                : Text(
                    l10n.shellGearConnected(
                      ref.watch(serverLinkUpProvider)
                          ? _bannerDevices(ref)
                                .skip(from!)
                                .map((i) => TopEquipmentChips.levels(ref)[i])
                                .where(
                                  (l) =>
                                      l == StatusLevel.active ||
                                      l == StatusLevel.connected,
                                )
                                .length
                          : 0,
                    ),
                  ),
            onClose: onClose,
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: LayoutBuilder(
                builder: (context, room) {
                  final across = scale > 1.2 ? 3 : 4;
                  // Down to a whole pixel, or the last of a row wraps.
                  final width = (room.maxWidth / across).floorToDouble();
                  return EquipmentChipTiles(
                    width: width,
                    child: EquipmentChipHideDisconnected(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (from case final from?)
                            Builder(
                              builder: (context) {
                                final chips = const TopEquipmentChips().chips(
                                  context,
                                );
                                final shown = _bannerDevices(
                                  ref,
                                ).skip(from).toList();
                                // Row by row, for tiles of one height.
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (var at = 0; at < shown.length; at += across)
                                      IntrinsicHeight(
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            for (final i
                                                in shown.skip(at).take(across))
                                              chips[i],
                                          ],
                                        ),
                                      ),
                                  ],
                                );
                              },
                            )
                          else
                            const TopEquipmentChips(),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
                            child: PhoneGroup(
                              rows: [
                                PhoneRow(
                                  key: const Key('simple-gear-all'),
                                  label: from == null
                                      ? l10n.shellGearAll
                                      : l10n.shellGearSettings,
                                  onTap: onAll,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One labelled rail button: an icon over a short caption, or (no icon) a
/// caption of up to two lines.
class _RailButton extends StatelessWidget {
  const _RailButton({
    super.key,
    this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.tall = false,
    this.glyph,
    this.twoLines = false,
  });

  final IconData? icon;

  /// A drawn glyph in place of [icon], coloured by the same state colours.
  final Widget Function(Color color)? glyph;

  /// The caption may wrap to two lines under the icon (the Sky Map button:
  /// pt-BR "Mapa do céu"); the others keep one line with an ellipsis.
  final bool twoLines;

  /// The settings chip: tall enough for the icon over two lines (P.A.'s
  /// setup, Plan's time), in every mode so the rail never changes size.
  final bool tall;
  final String label;

  /// Null: nothing to do, announced so; dim unless [selected] (Sky with no
  /// frame yet: the planetarium it opens is already open, so it shows lit).
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onTap != null,
    selected: selected,
    label: label,
    child: Material(
      color: selected ? AraColors.selectionTint : Colors.transparent,
      borderRadius: BorderRadius.circular(AraRadius.container),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AraRadius.container),
        child: SizedBox(
          width: 60 * simpleRailScale(context),
          height: (tall ? 72 : 56) * simpleRailScale(context),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null || glyph != null) ...[
                if (glyph != null)
                  glyph!(color)
                else
                  Icon(icon, size: 24, color: color),
                // Two caption lines take the 2 px gap to fit the 56 px button.
                if (!twoLines) const SizedBox(height: 2),
              ],
              Text(
                label,
                maxLines: (icon == null && glyph == null) || tall || twoLines
                    ? 2
                    : 1,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: AraText.caption.copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Color get color => onTap == null && !selected
      ? AraColors.textDisabled
      : selected
      ? AraColors.textPrimary
      : AraColors.textSecondary;
}

/// The Sky Map icon: a folded map sheet with a four-star constellation, on
/// Material's 24 px grid with its 2 px outlined stroke (Material has no
/// star-chart glyph).
class SkyChartIcon extends StatelessWidget {
  const SkyChartIcon({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size(24, 24), painter: _SkyChartPainter(color));
}

class _SkyChartPainter extends CustomPainter {
  _SkyChartPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final sheet = Path()
      ..moveTo(3, 6.2)
      ..lineTo(9, 4)
      ..lineTo(15, 6.2)
      ..lineTo(21, 4)
      ..lineTo(21, 17.8)
      ..lineTo(15, 20)
      ..lineTo(9, 17.8)
      ..lineTo(3, 20)
      ..close();
    canvas.drawPath(
      sheet,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
    const stars = [
      Offset(6, 15),
      Offset(9.5, 9),
      Offset(13, 12.5),
      Offset(17.5, 8.5),
    ];
    canvas.drawPath(
      Path()
        ..moveTo(stars[0].dx, stars[0].dy)
        ..lineTo(stars[1].dx, stars[1].dy)
        ..lineTo(stars[2].dx, stars[2].dy)
        ..lineTo(stars[3].dx, stars[3].dy),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    for (final p in stars) {
      canvas.drawCircle(p, 1.3, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_SkyChartPainter old) => old.color != color;
}

/// How much the rails grow: none up to 1.1x text, then with the text, so
/// their labels follow the user's size all the way (WCAG 1.4.4). The 60 px
/// mode label ("Preview", 14 px semibold) is full from 1.1x.
/// Every Settings › Rig value (a wheel's, the elevation stepper's, the read-only
/// pixel size) is this wide, so they line up.
const double kSimpleRigControlWidth = 160;

/// Simple Mode's Settings sheet at its widest: the section list and a section
/// whose rows are a label and a [kSimpleRigControlWidth] value.
const double kSimpleSettingsMaxWidth = 640;

/// The bell's list, at 1.0x text: as wide as the full UI's.
const double kSimpleNoticesWidth = 400;

/// The shortest room (the window inside its safe area) where the tab rail at
/// 1.0x holds the shutter's caption slot with its tabs unscrolled at its
/// fullest: the bottom row showing and Plan open while it images (#2038).
/// Top to bottom: the inset, the status strip and the inset under it (88);
/// the rail's top padding (8); five tabs of 46 and Polar align's two lines
/// (56); the open block, its name (48), Plan's figure (16), the shutter (60),
/// the slot (4 and three lines of 18), the settings chip (72) and three gaps
/// of 8; the six gaps of 4 between the seven rows; Stop at the foot (60); the
/// inset, the bottom row and the inset under it (88). 832 in all.
const double kSimpleRailRoomyHeight =
    kSimpleInset * 2 +
    kSimpleBarHeight +
    AraSpace.s8 +
    5 * 46 +
    56 +
    48 +
    16 +
    60 +
    AraSpace.s4 +
    3 * AraFontSize.simpleCaption * 1.5 +
    72 +
    3 * AraSpace.s8 +
    6 * AraSpace.s4 +
    kSimpleRailFootHeight +
    kSimpleInset * 2 +
    kSimpleBarHeight;

double simpleRailScale(BuildContext context) =>
    math.max(1, MediaQuery.textScalerOf(context).scale(1) / 1.1);

/// Names in reading order: an accent doesn't move a letter.
/// shortcut: folds en and pt-BR letters only, add a collator with a third locale.
int simpleCompareNames(String a, String b) {
  const accented = 'áàâãéêíóôõúüç';
  const plain = 'aaaaeeiooouuc';
  String key(String s) => s.toLowerCase().replaceAllMapped(
    RegExp('[$accented]'),
    (m) => plain[accented.indexOf(m[0]!)],
  );
  return key(a).compareTo(key(b));
}

/// Past 1.2x text a mode panel's side-by-side groups stack, so their labels
/// keep their full words (WCAG 1.4.4): pt-BR's "Principal" and "Contínuo"
/// were cut from 1.3x (impeccable audit, 2026-11-04).
bool simpleStackText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.2;

class _LeftRail extends StatelessWidget {
  const _LeftRail({
    required this.sky,
    required this.onSky,
    required this.onPage,
  });

  final bool sky;
  final VoidCallback? onSky;

  /// Every page is offered at every width (#2014).
  final ValueChanged<SimplePage> onPage;

  @override
  Widget build(BuildContext context) => SimplePanel(
    padding: const EdgeInsets.symmetric(vertical: AraSpace.s8, horizontal: 6),
    // Scrolls when large text makes the items taller than the room (Monitor
    // made it five).
    child: SingleChildScrollView(
      child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        _RailButton(
          key: const Key('simple-sky'),
          glyph: (c) => SkyChartIcon(color: c),
          twoLines: true,
          label: context.l10n.shellSky,
          selected: sky,
          onTap: onSky,
        ),
        // Info moved to Preview's and Focus's panels: Monitor watches the
        // night (user, 2026-11-11).
        for (final page in SimplePage.values)
          _RailButton(
            key: Key(switch (page) {
              SimplePage.monitor => 'simple-monitor-open',
              SimplePage.best => 'simple-best-open',
              _ => 'simple-${page.name}',
            }),
            icon: page.icon,
            label: page.labelOf(context.l10n),
            onTap: () => onPage(page),
          ),
      ],
      ),
    ),
  );
}

/// The mode (tap for the five) on top of the shutter, the settings chip
/// under it; Stop sits on its own below.
class _RightRail extends ConsumerWidget {
  const _RightRail({
    super.key,
    required this.mode,
    this.named,
    required this.popover,
    required this.onModes,
    required this.onSettings,
    required this.roomy,
  });

  final SimpleModeScreen mode;

  /// Overrides the mode named on the rail (Preflight shows its own).
  final SimpleModeScreen? named;
  final _Popover popover;
  final VoidCallback onModes;
  final VoidCallback onSettings;

  /// The shutter has its caption slot ([_RailShutter]).
  final bool roomy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final modesOpen = popover == _Popover.modes;
    return SimplePanel(
      padding: const EdgeInsets.symmetric(vertical: AraSpace.s8, horizontal: 6),
      // A sideways phone with a two-line chip is a little short of room.
      child: SingleChildScrollView(
       child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: AraSpace.s8,
        children: [
          // The mode on top of the shutter; the settings chip under it.
          Semantics(
            button: true,
            label: context.l10n.shellModeSemantics(
              (named ?? mode).labelOf(context.l10n),
            ),
            child: InkWell(
              key: const Key('simple-mode'),
              onTap: onModes,
              borderRadius: BorderRadius.circular(AraRadius.container),
              child: SizedBox(
                width: 60 * simpleRailScale(context),
                height: 48 * simpleRailScale(context),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // A name wider than the rail shrinks to fit, never cut.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        (named ?? mode).railLabelOf(context.l10n),
                        maxLines: 1,
                        style: kSimpleText.copyWith(
                          fontWeight: FontWeight.w600,
                          color: modesOpen ? AraColors.accentInfo : null,
                        ),
                      ),
                    ),
                    Icon(
                      modesOpen ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                      color: modesOpen
                          ? AraColors.accentInfo
                          : AraColors.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          _RailShutter(mode: mode, roomy: roomy),
          _RailButton(
            key: const Key('simple-settings'),
            icon: Icons.tune,
            tall: true,
            label: _railChipLabel(context, ref, mode, named),
            selected: popover == _Popover.settings,
            onTap: onSettings,
          ),
        ],
       ),
      ),
    );
  }
}

// In Preflight the chip names the step whose settings it shows ("Focus"
// over "Auto"), so they don't read as random.
String _railChipLabel(
  BuildContext context,
  WidgetRef ref,
  SimpleModeScreen mode,
  SimpleModeScreen? named,
) {
  final label = SimpleScreen.of(mode).caption(context, ref);
  return named == null
      ? label
      : '${mode.railLabelOf(context.l10n)}\n${label.split('\n').first}';
}

/// Whether the right rail is a tab list of the six modes: every layout but the
/// Companion portrait deck and a phone held sideways (shortest side under 600),
/// which keep the mode button and the grid (#1911, slices 1 to 4).
bool simpleRailTabs(BuildContext context, WidgetRef ref) => false;

String _railSlug(SimpleModeScreen m) => switch (m) {
  SimpleModeScreen.polarAlign => 'polar',
  SimpleModeScreen.guide => 'guider',
  _ => m.name,
};

/// The right rail as a tab list (#1911): one tap on a tab opens that mode. The
/// open mode is the selected tab, in place, with the shutter and the settings
/// chip under its name. Above 1.1x text the open block stays on top while the
/// other tabs scroll; Stop sits outside the rail either way.
class _RailTabs extends ConsumerWidget {
  const _RailTabs({
    super.key,
    required this.mode,
    this.named,
    required this.popover,
    required this.onPick,
    required this.onSettings,
    required this.footHeight,
    required this.roomy,
  });

  final SimpleModeScreen mode;
  final SimpleModeScreen? named;
  final _Popover popover;
  final ValueChanged<SimpleModeScreen> onPick;
  final VoidCallback onSettings;

  /// The rail's last row, Stop's, which the shell draws over the panel.
  final double footHeight;

  /// The shutter has its caption slot ([_RailShutter]).
  final bool roomy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pinned = simpleRailScale(context) > 1;
    final done = ref.watch(doneTonightProvider);
    final running = ref.watch(railRunningProvider);
    final open = _openBlock(context, ref, done, running);
    return SimplePanel(
      // The bottom is Stop's room: the shell draws it over the rail's foot (#1911).
      padding: EdgeInsets.fromLTRB(6, AraSpace.s8, 6, footHeight),
      // No tabBar role: it allows tab children only, and the open block holds
      // the shutter and the settings chip too.
      child: Semantics(
        container: true,
        label: context.l10n.shellRailTabs,
        child: Column(
          key: const Key('simple-rail-tabs'),
          mainAxisSize: MainAxisSize.min,
          spacing: AraSpace.s4,
          children: [
            if (pinned) open,
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  spacing: AraSpace.s4,
                  children: [
                    for (final m in railOrder)
                      if (m == mode) ...[
                        if (!pinned) open,
                      ] else
                        _RailTab(
                          key: Key('simple-rail-tab-${_railSlug(m)}'),
                          mode: m,
                          selected: false,
                          done: done.contains(m),
                          running: running.contains(m),
                          compact: pinned,
                          onTap: () => onPick(m),
                        ),
                    // Temporary: Preflight is no tab, and goes in slice 2.
                    _RailTab(
                      key: const Key('simple-mode-preflight'),
                      mode: SimpleModeScreen.preflight,
                      selected: named == SimpleModeScreen.preflight,
                      compact: pinned,
                      onTap: () => onPick(SimpleModeScreen.preflight),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _openBlock(
    BuildContext context,
    WidgetRef ref,
    Set<SimpleModeScreen> done,
    Set<SimpleModeScreen> running,
  ) {
    // The plan's frames taken, under the name of the open Plan.
    final figure = mode == SimpleModeScreen.plan
        ? ref.watch(railFigureProvider)
        : null;
    return Container(
      key: const Key('simple-rail-open'),
      decoration: BoxDecoration(
        color: AraColors.selectionTint,
        borderRadius: BorderRadius.circular(AraRadius.container),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: AraSpace.s8,
        children: [
          KeyedSubtree(
            key: const Key('simple-mode'),
            child: _RailTab(
              key: Key('simple-rail-tab-${_railSlug(mode)}'),
              mode: named ?? mode,
              selected: true,
              done: done.contains(mode),
              running: running.contains(mode),
              // In Preflight a pick of its step's mode would end it.
              onTap: named == null ? () => onPick(mode) : () {},
              name: true,
            ),
          ),
          if (figure != null)
            Text(
              figure,
              key: const Key('simple-rail-figure'),
              style: AraText.caption.copyWith(color: AraColors.selectionFg),
            ),
          _RailShutter(mode: mode, roomy: roomy),
          _RailButton(
            key: const Key('simple-settings'),
            icon: Icons.tune,
            tall: true,
            label: _railChipLabel(context, ref, mode, named),
            selected: popover == _Popover.settings,
            onTap: onSettings,
          ),
        ],
      ),
    );
  }
}

/// The shutter with the room for its caption, the same on every mode so the
/// rail keeps one size and its top stays put (#2038). Where the rail is
/// [roomy] (at least [kSimpleRailRoomyHeight] high, text up to 1.3x) the slot
/// holds three lines, and Calibration's caption shows there when it fits;
/// elsewhere no mode has a slot. Calibration's caption is always its
/// shutter's tooltip too, for when it does not show.
class _RailShutter extends StatelessWidget {
  const _RailShutter({required this.mode, required this.roomy});

  final SimpleModeScreen mode;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final calibration = mode == SimpleModeScreen.calibration;
    final scaler = MediaQuery.textScalerOf(context);
    final shutter = calibration
        ? const SimpleCalibrationShutter(captioned: false)
        : SimpleScreen.of(mode).shutter;
    if (!roomy) return shutter;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: AraSpace.s4,
      children: [
        shutter,
        SizedBox(
          height: 3 * scaler.scale(kSimpleCaption.fontSize! * 1.5),
          child: calibration
              ? const SimpleCalibrationShutterCaption(slot: true)
              : null,
        ),
      ],
    );
  }
}

/// One tab: the mode's icon over its caption. [name] is the open block's
/// header, which shows the short name alone, as the rail did. [compact] (large
/// text) drops the icon and keeps the caption to one line; the tab list
/// scrolls when the tabs outgrow the rail. [done] draws a tick (done tonight)
/// and [running] a steady dot in the corner; neither animates.
class _RailTab extends StatelessWidget {
  const _RailTab({
    super.key,
    required this.mode,
    required this.selected,
    required this.onTap,
    this.name = false,
    this.compact = false,
    this.done = false,
    this.running = false,
  });

  final SimpleModeScreen mode;
  final bool selected;
  final bool done;
  final bool running;
  final VoidCallback onTap;
  final bool name;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scale = simpleRailScale(context);
    final color = selected ? AraColors.selectionFg : AraColors.textSecondary;
    final label = name
        ? mode.railLabelOf(context.l10n)
        : mode.labelOf(context.l10n);
    final style = AraText.caption.copyWith(
      color: color,
      fontWeight: selected ? FontWeight.w600 : null,
    );
    // The longest word, so two lines wrap between words, never inside one.
    final words = TextPainter(
      text: TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final longestWord = words.minIntrinsicWidth;
    words.dispose();
    return Semantics(
      role: SemanticsRole.tab,
      selected: selected,
      enabled: true,
      label: running
          ? context.l10n.shellRailTabRunning(mode.labelOf(context.l10n))
          : done
          ? context.l10n.shellRailTabDone(mode.labelOf(context.l10n))
          : mode.labelOf(context.l10n),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AraRadius.container),
        child: ExcludeSemantics(
          child: ConstrainedBox(
            // Content-high above its minimum, so large text takes what it
            // needs and no more.
            constraints: BoxConstraints(
              minWidth: 60 * scale,
              maxWidth: 60 * scale,
              minHeight: name ? 48 : (compact ? 44 : 46),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (!name && !compact)
                      Icon(mode.icon, size: 20, color: color),
                    // "Polar align" wraps to two lines at the rail's width (or
                    // its longest word's), and FittedBox shrinks the caption to
                    // the tab, never cut. Compact keeps one line and shrinks it
                    // whole, so no fixed width there.
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(
                          width: compact
                              ? null
                              : math.max(
                                  60 * scale,
                                  longestWord.ceilToDouble(),
                                ),
                          child: Text(
                            label,
                            maxLines: compact ? 1 : 2,
                            softWrap: !compact,
                            textAlign: TextAlign.center,
                            style: style,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (done)
                  Positioned(
                    top: 2,
                    right: 4,
                    child: Icon(
                      Icons.check,
                      key: Key('simple-rail-tick-${_railSlug(mode)}'),
                      size: 12,
                      color: AraColors.accentConnected,
                    ),
                  ),
                if (running)
                  Positioned(
                    top: 4,
                    right: 6,
                    child: Container(
                      key: Key('simple-rail-dot-${_railSlug(mode)}'),
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: AraColors.accentConnected,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The modes as a grid beside the rail.
class _ModeGrid extends ConsumerWidget {
  const _ModeGrid({required this.current, required this.onPicked});

  final SimpleModeScreen current;
  final ValueChanged<SimpleModeScreen> onPicked;

  @override
  Widget build(BuildContext context, WidgetRef ref) => SimplePanel(
    padding: const EdgeInsets.all(AraSpace.s8),
    child: SizedBox(
      width: 300 * simpleRailScale(context),
      child: Wrap(
        spacing: AraSpace.s8,
        runSpacing: AraSpace.s8,
        children: [
          for (final m in SimpleModeScreen.values)
            Semantics(
              selected: m == current,
              // 138 x 52 at 1x; wider with the text, and two lines for a
              // name that still needs them.
              child: ConstrainedBox(
                constraints: BoxConstraints.tightFor(
                  width: 138 * simpleRailScale(context),
                ).copyWith(minHeight: 52),
                child: Material(
                  color: m == current
                      ? AraColors.selectionBg
                      : AraColors.tileFill,
                  borderRadius: BorderRadius.circular(AraRadius.simplePanel),
                  child: InkWell(
                    key: Key('simple-mode-${m.name}'),
                    borderRadius: BorderRadius.circular(AraRadius.simplePanel),
                    onTap: () => onPicked(m),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        spacing: AraSpace.s8,
                        children: [
                          Icon(
                            m.icon,
                            size: 20,
                            color: m == current
                                ? AraColors.selectionFg
                                : AraColors.textPrimary,
                          ),
                          Flexible(
                            child: Text(
                              m.labelOf(context.l10n),
                              // White on the blue reads at 4.6:1.
                              style: kSimpleText.copyWith(
                                color: m == current
                                    ? AraColors.selectionFg
                                    : null,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _GuidingBar extends ConsumerWidget {
  const _GuidingBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(guiderStatusProvider).asData?.value;
    final steps = ref.watch(guideStepsProvider);
    final guiding = status?.runtimeState == GuiderRuntimeState.guiding;
    // Nothing to show until the guider has produced a step or is guiding.
    if (!guiding && steps.isEmpty) return const SizedBox.shrink();
    // A tap opens the bigger graph with Standard's controls (ADR 0027).
    return Semantics(
      button: true,
      label: context.l10n.guideGraphOpen,
      child: GestureDetector(
        key: const Key('simple-guide-bar'),
        behavior: HitTestBehavior.opaque,
        onTap: () => ref.read(simpleGuideGraphShownProvider.notifier).toggle(),
        child: _guidingPanel(context, status, steps, guiding),
      ),
    );
  }

  Widget _guidingPanel(
    BuildContext context,
    GuiderStatus? status,
    List<GuideStep> steps,
    bool guiding,
  ) {
    return SimplePanel(
      padding: const EdgeInsets.symmetric(
        horizontal: AraSpace.s16,
        vertical: AraSpace.s4,
      ),
      child: LayoutBuilder(
        builder: (context, box) => Row(
        children: [
          // The labels take what they need (a third at most, and less than half
          // of a phone's half row); the graph fills
          // the rest of the panel, its whole height (iPad, 2026-11-04: it had
          // half the width and 32 pt).
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.min(
                MediaQuery.sizeOf(context).width / 3,
                box.maxWidth * 0.45,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // "Guider", not "Guiding": it shows while the guider
                // loops or calibrates too (user, 2026-11-04).
                Text(
                  context.l10n.deviceGuider,
                  style: kSimpleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  guiding
                      ? context.l10n.shellGuidingRms(
                          GuidingStrip.fmt(status?.rmsTotalArcsec, '″'),
                        )
                      : GuidingStrip.stateLabel(context.l10n, status),
                  style: AraText.caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: CustomPaint(
              key: const Key('simple-guide-trace'),
              painter: _TracePainter(steps),
              size: Size.infinite,
            ),
          ),
          const SizedBox(width: 10),
          // Named, and Dec dashed: the two lines aren't told apart by colour
          // alone (WCAG 1.4.1, the Brightness-First Rule).
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.l10n.shellRa,
                style: AraText.caption.copyWith(color: AraColors.accentInfo),
              ),
              Text(
                context.l10n.shellDec,
                style: AraText.caption.copyWith(color: AraColors.errorText),
              ),
            ],
          ),
        ],
      ),
      ),
    );
  }
}

/// The small graph in the guiding line of a phone held sideways.
class _GuideTrace extends ConsumerWidget {
  const _GuideTrace();

  @override
  Widget build(BuildContext context, WidgetRef ref) => CustomPaint(
    key: const Key('simple-guide-trace'),
    painter: _TracePainter(ref.watch(guideStepsProvider)),
    size: Size.infinite,
  );
}

/// The last minute or so of RA (blue, solid) and Dec (light red, dashed)
/// guide error, centred on zero and scaled to the largest excursion shown.
class _TracePainter extends CustomPainter {
  _TracePainter(List<GuideStep> steps)
    : _steps = steps.length > _kShown
          ? steps.sublist(steps.length - _kShown)
          : steps;

  static const _kShown = 60;
  final List<GuideStep> _steps;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    canvas.drawLine(
      Offset(0, mid),
      Offset(size.width, mid),
      Paint()..color = AraColors.border,
    );
    if (_steps.length < 2) return;
    var peak = 1.0;
    for (final s in _steps) {
      for (final v in [s.raPx, s.decPx]) {
        if (v != null && v.abs() > peak) peak = v.abs();
      }
    }
    void line(
      double? Function(GuideStep) value,
      Color color, {
      bool dashed = false,
    }) {
      final path = Path();
      var started = false;
      for (var i = 0; i < _steps.length; i++) {
        final v = value(_steps[i]);
        if (v == null) continue;
        final p = Offset(size.width * i / (_kShown - 1), mid - v / peak * mid);
        started ? path.lineTo(p.dx, p.dy) : path.moveTo(p.dx, p.dy);
        started = true;
      }
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      if (!dashed) return canvas.drawPath(path, paint);
      for (final m in path.computeMetrics()) {
        for (var d = 0.0; d < m.length; d += 7) {
          canvas.drawPath(m.extractPath(d, math.min(d + 4, m.length)), paint);
        }
      }
    }

    line((s) => s.raPx, AraColors.accentInfo);
    line((s) => s.decPx, AraColors.errorText, dashed: true);
  }

  @override
  bool shouldRepaint(_TracePainter old) => old._steps != _steps;
}

// The guiding graph shows while the guider runs, never once it is stopped,
// whatever steps are left from before (user, 2026-11-04).
bool _guidingShown(WidgetRef ref) => ref.watch(
  guiderStatusProvider.select((s) => s.asData?.value?.isBusy ?? false),
);

// The histogram is for saved frames (the daemon analyses those).
String? _histogramFrame(WidgetRef ref) =>
    ref.watch(liveViewControllerProvider) || simpleShowsGuidePreview(ref)
    ? null
    : ref.watch(lastCapturedFrameIdProvider);

/// Whether the bottom row has anything to show.
bool _statsShown(WidgetRef ref) => _guidingShown(ref) || _histogramShown(ref);

bool _histogramShown(WidgetRef ref) {
  final id = _histogramFrame(ref);
  return id != null &&
      ref.watch(
        frameHistogramProvider(id).select((h) => h.asData?.value != null),
      );
}

/// Guiding and the histogram along the bottom. Each panel waits for data, and
/// whichever shows takes the row (both: guiding gets the larger share).
class _StatsRow extends ConsumerWidget {
  const _StatsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final guiding = _guidingShown(ref);
    final id = _histogramFrame(ref);
    final histogram = id == null
        ? null
        : ref.watch(frameHistogramProvider(id)).asData?.value;
    // A lone one fills the row; both split it equally, guiding on the left.
    return Row(
      spacing: kSimpleInset,
      children: [
        if (guiding) const Expanded(child: _GuidingBar()),
        if (histogram != null) Expanded(child: _HistogramBar(histogram)),
      ],
    );
  }
}

class _HistogramBar extends StatelessWidget {
  const _HistogramBar(this.h, {this.compact = false});

  final FrameHistogram h;

  /// On a phone held sideways: no wider than its words and a small curve.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final words = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.shellHistogram,
          style: compact
              ? kSimpleText.copyWith(fontWeight: FontWeight.w600, height: 1.15)
              : kSimpleText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          context.l10n.shellHistogramMedian(h.median.round()),
          style: AraText.caption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
    final curve = HistogramCurve(
      h.bins,
      key: const Key('simple-histogram'),
      height: compact ? 30 : 36,
    );
    return SimplePanel(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? AraSpace.s12 : AraSpace.s16,
      ),
      child: Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          compact ? words : Flexible(child: words),
          SizedBox(width: compact ? 10 : 14),
          compact
              ? SizedBox(width: 60, child: curve)
              : Expanded(child: curve),
        ],
      ),
    );
  }
}

/// One segment of a Simple Mode switch (the mode switcher, Loop / Single):
/// 44 px tall (the brief's touch minimum) with square-ish corners, Selection
/// Blue when selected.
class SimpleSegment extends StatelessWidget {
  const SimpleSegment({
    super.key,
    required this.label,
    this.group,
    required this.selected,
    required this.radius,
    this.onTap,
    this.alignment = Alignment.center,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
    this.shrinkToFit = false,
  });

  final String label;

  /// A label too wide at large text shrinks instead of ending in an ellipsis:
  /// for a short fixed word, where a cut-off one reads as nothing.
  final bool shrinkToFit;

  /// What the row of segments chooses, for screen readers.
  final String? group;
  final Alignment alignment;

  /// Around the label; a list sets it to line its labels up.
  final EdgeInsetsGeometry padding;
  final bool selected;
  final double radius;
  final VoidCallback? onTap;

  Text get _text => Text(
    label,
    maxLines: 1,
    overflow: shrinkToFit ? null : TextOverflow.ellipsis,
    style: kSimpleText.copyWith(
      color: selected ? AraColors.selectionFg : AraColors.textSecondary,
    ),
  );

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: group,
    // A segment that takes no tap is read as disabled, not as a button; the
    // selected one stays enabled, read as selected (a native segmented control).
    enabled: onTap != null || selected,
    selected: selected,
    child: Material(
      color: selected ? AraColors.selectionBg : Colors.transparent,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: Container(
          height: 44,
          padding: padding,
          alignment: alignment,
          child: shrinkToFit
              ? FittedBox(fit: BoxFit.scaleDown, child: _text)
              : _text,
        ),
      ),
    ),
  );
}

/// A row of [SimpleSegment]s on one tile: [options] as (value, label, id),
/// the selected one in the selection blue. A null [onPick] locks them, and
/// the picked one takes no tap. [expand]: the segments share the width; else
/// they hug their labels. Keys read '[keyPrefix]-id'.
class SimpleSegments<T> extends StatelessWidget {
  const SimpleSegments({
    super.key,
    required this.options,
    required this.selected,
    required this.onPick,
    this.keyPrefix,
    this.expand = true,
    this.group,
    this.shrinkToFit = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
  });

  /// Around each label.
  final EdgeInsetsGeometry padding;
  final List<(T, String, String)> options;
  final T? selected;
  final ValueChanged<T>? onPick;
  final String? keyPrefix;
  final bool expand;
  final bool shrinkToFit;

  /// Read with each segment: what the row chooses.
  final String? group;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: AraColors.tileFill,
      borderRadius: BorderRadius.circular(AraRadius.container),
    ),
    child: Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      children: [
        for (final (value, label, id) in options)
          () {
            final segment = SimpleSegment(
              key: keyPrefix == null ? null : Key('$keyPrefix-$id'),
              label: label,
              group: group,
              shrinkToFit: shrinkToFit,
              padding: padding,
              selected: value == selected,
              radius: AraRadius.container,
              onTap: onPick == null || value == selected
                  ? null
                  : () => onPick!(value),
            );
            return expand ? Expanded(child: segment) : Flexible(child: segment);
          }(),
      ],
    ),
  );
}

/// Simple Mode's density (DESIGN.md "Two Densities"): 10 px corners on
/// buttons and fields instead of Material's pills, 44 px minimum targets,
/// fields as borderless tiles.
/// Simple Mode's green go buttons (Start Preflight, Done, Create and start):
/// dark text on the green, 6.3:1 (white is 2.8:1).
final kSimpleGoStyle = FilledButton.styleFrom(
  backgroundColor: AraColors.accentConnected,
  foregroundColor: AraColors.bgPrimary,
);

ThemeData simpleTheme(ThemeData base) {
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(AraRadius.simplePanel)),
  );
  final buttons = ButtonStyle(
    shape: const WidgetStatePropertyAll(shape),
    minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
  );
  // Underline-style (not outline) so the label sits inside the tile instead
  // of straddling its top edge.
  const tile = UnderlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(AraRadius.simplePanel)),
    borderSide: BorderSide.none,
  );
  return base.copyWith(
    // Desktop defaults to compact density, which takes buttons under 44 px.
    visualDensity: VisualDensity.standard,
    // A chip is 38 px on desktop, ink included (#1791): pad it to 44 here
    // rather than padding every Material control's tap target.
    chipTheme: base.chipTheme.copyWith(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: buttons.merge(base.filledButtonTheme.style),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: const ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(44, 44)),
      ).merge(base.iconButtonTheme.style),
    ),
    // The theme's primary (#1565C0) reads at 3:1 on a panel and 2:1 on a
    // tile; labels need 4.5:1 (WCAG 2.2 AA): text buttons in linkText,
    // outlined ones in white.
    textButtonTheme: TextButtonThemeData(
      style: buttons
          .merge(TextButton.styleFrom(foregroundColor: AraColors.linkText))
          .merge(base.textButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttons
          .merge(
            OutlinedButton.styleFrom(foregroundColor: AraColors.textPrimary),
          )
          .merge(base.outlinedButtonTheme.style),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      // 48 px tiles (DESIGN.md layout C), label inside.
      isDense: true,
      contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      filled: true,
      fillColor: AraColors.tileFill,
      border: tile,
      enabledBorder: tile,
      focusedBorder: tile.copyWith(
        borderSide: const BorderSide(color: AraColors.accentInfo),
      ),
    ),
  );
}

/// Simple Mode's Settings (design/briefs/simple-mode-settings.md): a sheet
/// with its sections on the left and the picked one on the right, on the
/// 90 % panel scrim over a 5 px blur of the image.
class _SettingsSheet extends ConsumerStatefulWidget {
  const _SettingsSheet({
    super.key,
    this.section = 'Rig',
    this.phone = false,
    this.list = true,
    required this.onClose,
    required this.onAll,
    required this.onGuiderPage,
    this.revealStorage = false,
    this.onOpenGuider,
    this.row,
  });

  /// Sideways, the row of Rig that is open.
  final String? row;

  /// The section it opens on.
  final String section;

  /// A phone held upright: the sections are a list by name, a page deeper each
  /// one; [list] opens on it.
  final bool phone;
  final bool list;
  final VoidCallback onClose;

  /// All settings: the pages the full UI has.
  final VoidCallback onAll;

  /// The guider's settings page, where its camera and mount are chosen.
  final VoidCallback onGuiderPage;

  /// #1562 — the Rig page's Rig setup header, for the Guider calibration:
  /// closes Settings and shows Guider mode.
  final VoidCallback? onOpenGuider;

  /// Rig opens scrolled to its Storage block (Plan's Open Storage).
  final bool revealStorage;

  @override
  ConsumerState<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends ConsumerState<_SettingsSheet> {
  late String _section = widget.section;

  /// On a phone: the list of sections, not one of them.
  late bool _list = widget.phone && widget.list;

  /// Sideways, the row of Rig that is open in place.
  late String? _row = widget.revealStorage ? 'storage' : widget.row;

  /// Sideways the list shows the section it opened on, however far down.
  final _openedOn = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_openedOn.currentContext case final row?) {
        unawaited(
          Scrollable.ensureVisible(
            row,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ),
        );
      }
    });
  }

  /// The picked section keeps its state when the phone turns.
  final _bodies = <String, GlobalKey>{};

  void _open(String section) => setState(() {
    _section = section;
    _list = false;
  });

  /// The phone's sheet: every section by its name, or the one picked with a
  /// way back to them.
  Widget _phone(
    BuildContext context,
    List<(String, String, Widget Function(Color), bool)> devices,
    Widget body,
  ) {
    final l10n = context.l10n;
    final profiles = ref.watch(profileManagementProvider).value;
    final server = ref.watch(activeServerProvider);
    Widget row(
      String name,
      String title,
      Widget icon, {
      String? sub,
      String? value,
      VoidCallback? onTap,
    }) => PhoneRow(
      key: Key('simple-menu-nav-$name'),
      leading: SizedBox(width: 24, child: Center(child: icon)),
      label: title,
      sub: sub,
      value: value,
      onTap: onTap ?? () => _open(name),
    );
    Icon glyph(IconData icon) =>
        Icon(icon, size: 20, color: AraColors.textSecondary);
    final sideways = phoneIsSideways(context);
    // Large text leaves two columns no room for their words.
    final panes =
        sideways && MediaQuery.textScalerOf(context).scale(1) <= 1.3;
    final kept = KeyedSubtree(
      key: _bodies.putIfAbsent(_section, GlobalKey.new),
      child: body,
    );
    final title = switch (_section) {
      _ when _list || panes => l10n.shellSettings,
      'Rig' => l10n.shellSectionRig,
      'Optics' => l10n.shellSettingsOptics,
      'Devices' => l10n.shellSectionDevices,
      _ =>
        devices.where((d) => d.$1 == _section).firstOrNull?.$2 ??
            l10n.shellSectionDevices,
    };
    return PopScope(
      canPop: _list || panes,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _list = true);
      },
      child: Align(
        // Sideways under its button in the banner.
        alignment: sideways ? Alignment.topCenter : Alignment.bottomCenter,
        child: PhoneSheet(
          key: const Key('simple-menu'),
          title: title,
          onBack: _list || panes ? null : () => setState(() => _list = true),
          onClose: widget.onClose,
          child: panes
              ? _panes(devices, glyph, kept)
              : _list
              ? PhoneSheetBody(
                  children: [
                    PhoneGroup(
                      rows: [
                        row(
                          'Rig',
                          l10n.shellSectionRig,
                          glyph(Icons.memory),
                          sub: l10n.shellSettingsRigHint,
                          value: server == null
                              ? null
                              : server.mdnsName ?? server.hostname,
                        ),
                        row(
                          'Optics',
                          l10n.shellSettingsOptics,
                          glyph(Icons.center_focus_weak),
                          value: switch (ref
                              .watch(opticsSettingsProvider)
                              .value
                              ?.focalLengthMm) {
                            final mm? when mm > 0 => '${mm.round()} mm',
                            _ => null,
                          },
                          onTap: sideways ? null : () {
                            _open('Rig');
                            WidgetsBinding.instance.addPostFrameCallback(
                              (_) => _ThisRig._reveal(_ThisRig.opticsKey, 0),
                            );
                          },
                        ),
                        row(
                          'Profile',
                          l10n.shellProfile,
                          glyph(Icons.folder_open_outlined),
                          value: profiles?.profiles
                              .where((p) => p.id == profiles.activeId)
                              .firstOrNull
                              ?.name,
                          onTap: () => _changeRigOrProfile(
                            ref,
                            widget.onClose,
                            rig: false,
                          ),
                        ),
                      ],
                    ),
                    PhoneGroup(
                      head: l10n.shellGear,
                      rows: [
                        for (final (name, label, icon, _) in devices)
                          row(name, label, icon(AraColors.textSecondary)),
                        row(
                          'Devices',
                          l10n.shellGearAll,
                          glyph(Icons.settings_input_component_outlined),
                          sub: l10n.shellSettingsDevicesHint,
                        ),
                      ],
                    ),
                    PhoneGroup(
                      rows: [
                        PhoneRow(
                          key: const Key('simple-all-settings'),
                          label: l10n.settingsAll,
                          onTap: widget.onAll,
                        ),
                      ],
                    ),
                  ],
                )
              : PhoneSheetBody(
                  key: ValueKey(_section),
                  children: [kept],
                ),
        ),
      ),
    );
  }

  /// Sideways: the sections on the left, the picked one on the right.
  Widget _panes(
    List<(String, String, Widget Function(Color), bool)> devices,
    Widget Function(IconData) glyph,
    Widget body,
  ) {
    final l10n = context.l10n;
    Widget row(String name, String title, Widget icon, {VoidCallback? onTap}) {
      final picked = onTap == null && _section == name;
      return Semantics(
        key: name == widget.section ? _openedOn : null,
        selected: picked,
        child: Material(
          color: picked ? AraColors.selectionTint : Colors.transparent,
          child: PhoneRow(
            key: Key(
              onTap == null ? 'simple-menu-nav-$name' : 'simple-all-settings',
            ),
            leading: SizedBox(width: 24, child: Center(child: icon)),
            label: title,
            chevron: onTap != null,
            onTap: onTap ?? () => _open(name),
          ),
        ),
      );
    }

    const pad = AraSpace.s8;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 208 * simpleRailScale(context),
          child: SingleChildScrollView(
            key: const Key('simple-menu-list'),
            padding: const EdgeInsets.fromLTRB(pad, 0, 0, pad),
            child: PhoneGroup(
              rows: [
                row('Rig', l10n.shellSectionRig, glyph(Icons.memory)),
                row(
                  'Optics',
                  l10n.settingsOpticsShort,
                  glyph(Icons.center_focus_weak),
                ),
                for (final (name, label, icon, _) in devices)
                  row(name, label, icon(AraColors.textSecondary)),
                row(
                  'Devices',
                  l10n.shellGearAll,
                  glyph(Icons.settings_input_component_outlined),
                ),
                row(
                  'All',
                  l10n.settingsAll,
                  glyph(Icons.tune),
                  onTap: widget.onAll,
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            // Another section starts at its top.
            key: ValueKey(_section),
            padding: const EdgeInsets.fromLTRB(pad, 0, pad, pad),
            child: PhoneLines(gap: pad, children: [body]),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // The devices with a window of their own, listed under Devices once the
    // rig knows them.
    // A device keeps the icon its dot has in the top bar.
    Widget glyph(IconData icon, Color c) => Icon(icon, size: 20, color: c);
    final l10n = context.l10n;
    // Only a device appearing or going rebuilds this, not each 1 s reading.
    // The id picks the section (and a search hit names it); the label shows.
    // Under Devices by name, as on the Devices page.
    final devices = <(String, String, Widget Function(Color), bool)>[
      if (ref.watch(cameraStatusProvider.select((v) => v.value != null)))
        (
          'Camera',
          l10n.shellSectionCamera,
          (c) => glyph(Icons.camera_alt, c),
          true,
        ),
      if (ref.watch(mountProvider.select((v) => v.value != null)))
        (
          'Mount',
          l10n.shellSectionMount,
          (c) => EquipmentGlyph.telescope(size: 20, color: c),
          true,
        ),
      if (ref.watch(focuserProvider.select((v) => v.value != null)))
        (
          'Focuser',
          l10n.shellSectionFocuser,
          (c) => glyph(Icons.center_focus_strong, c),
          true,
        ),
      if (ref.watch(filterWheelProvider.select((v) => v.value != null)))
        (
          'Filter wheel',
          l10n.shellFilterWheel,
          (c) => EquipmentGlyph.filterWheel(size: 20, color: c),
          true,
        ),
      if (ref.watch(rotatorProvider.select((v) => v.value != null)))
        (
          'Rotator',
          l10n.shellRotator,
          (c) => glyph(Icons.rotate_right, c),
          true,
        ),
      if (ref.watch(
        switchListProvider.select((v) => v.value?.isNotEmpty ?? false),
      ))
        ('Switches', l10n.shellSwitches, (c) => glyph(Icons.toggle_on, c), true),
      if (ref.watch(flatPanelProvider.select((v) => v.value != null)))
        (
          'Flat panel',
          l10n.shellFlatPanel,
          (c) => EquipmentGlyph.flatPanel(size: 20, color: c),
          true,
        ),
      if (ref.watch(weatherProvider.select((v) => v.value != null)))
        (
          'Weather',
          l10n.shellWeather,
          (c) => glyph(Icons.cloud_outlined, c),
          true,
        ),
      if (ref.watch(safetyMonitorProvider.select((v) => v.value != null)))
        (
          'Safety monitor',
          l10n.shellSafetyMonitor,
          (c) => glyph(Icons.verified_user_outlined, c),
          true,
        ),
      if (ref.watch(domeProvider.select((v) => v.value != null)))
        (
          'Dome',
          l10n.shellDome,
          (c) => EquipmentGlyph.dome(size: 20, color: c),
          true,
        ),
      if (ref.watch(guiderStatusProvider.select((v) => v.value != null)))
        (
          'Guider',
          l10n.shellSectionGuider,
          (c) => glyph(Icons.videocam_outlined, c),
          true,
        ),
    ]..sort((a, b) => simpleCompareNames(a.$2, b.$2));
    final sections = <(String, String, Widget Function(Color), bool)>[
      ('Rig', l10n.shellSectionRig, (c) => glyph(Icons.memory, c), false),
      (
        'Devices',
        l10n.shellSectionDevices,
        (c) => glyph(Icons.settings_input_component_outlined, c),
        false,
      ),
      ...devices,
    ];
    final body = switch (_section) {
                'Rig' || 'Optics' => _ThisRig(
                  part: _section,
                  onClose: widget.onClose,
                  onOpenGuider: widget.onOpenGuider,
                  revealStorage: widget.revealStorage,
                  openRow: _row,
                  onRow: (row, {open = false}) => setState(
                    () => _row = _row == row && !open ? null : row,
                  ),
                  onOptics: () => _open('Optics'),
                ),
                'Camera' => const SimpleCameraWindow(inSettings: true),
                'Mount' => const SimpleMountWindow(inSettings: true),
                'Focuser' => const SimpleFocuserWindow(inSettings: true),
                'Filter wheel' => const SimpleFilterWheelWindow(
                  inSettings: true,
                ),
                'Rotator' => const SimpleRotatorWindow(inSettings: true),
                'Switches' => const SimpleSwitchesWindow(inSettings: true),
                'Flat panel' => const SimpleFlatPanelWindow(inSettings: true),
                'Weather' => const SimpleWeatherWindow(inSettings: true),
                'Safety monitor' => const SimpleSafetyMonitorWindow(
                  inSettings: true,
                ),
                'Dome' => const SimpleDomeWindow(inSettings: true),
                'Guider' => const SimpleGuiderWindow(inSettings: true),
                // #1580: with nothing connected, the add-your-devices panel leads the list.
                'Devices'
                    when ref.watch(serverLinkUpProvider) &&
                        !_anyDeviceShown(ref) =>
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: AraSpace.s16,
                    children: [
                      const SimpleDevicesEmpty(),
                      _Gear(
                        onOpen: (id) => _open(id),
                        onGuiderPage: widget.onGuiderPage,
                      ),
                    ],
                  ),
                _ => _Gear(
                  onOpen: (id) => _open(id),
                  onGuiderPage: widget.onGuiderPage,
                ),
              };
    if (widget.phone) return _phone(context, devices, body);
    // A narrow window (Split View, a phone) keeps only the sections' icons.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return SimplePanel(
      key: const Key('simple-menu'),
      child: Column(
        children: [
          Expanded(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: narrow ? 60 : 200 * simpleRailScale(context),
            child: ListView(
              padding: const EdgeInsets.all(AraSpace.s8),
              children: [
                for (final (name, title, icon, device) in sections)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: 4,
                      left: device && !narrow ? AraSpace.s16 : 0,
                    ),
                    child: Material(
                      color: _section == name
                          ? AraColors.selectionTint
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(AraRadius.container),
                      child: InkWell(
                        key: Key('simple-menu-nav-$name'),
                        borderRadius: BorderRadius.circular(AraRadius.container),
                        onTap: () => setState(() => _section = name),
                        child: Semantics(
                          selected: _section == name,
                          label: narrow ? title : null,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 44),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AraSpace.s12,
                                vertical: AraSpace.s8,
                              ),
                              child: Row(
                                spacing: AraSpace.s12,
                                children: [
                                  icon(
                                    _section == name
                                        ? AraColors.linkText
                                        : AraColors.textPrimary,
                                  ),
                                  if (!narrow)
                                    Expanded(
                                      child: Text(
                                        title,
                                        style: kSimpleText.copyWith(
                                          color: _section == name
                                              ? AraColors.linkText
                                              : null,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const VerticalDivider(width: 1, color: AraColors.border),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AraSpace.s16),
              child: body,
            ),
          ),
        ],
      ),
          ),
          const Divider(height: 1, color: AraColors.border),
          // Under every section, so a phone, whose list of sections is icons
          // alone, reads it too.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AraSpace.s16),
            child: _LinkRow(
              key: const Key('simple-all-settings'),
              l10n.settingsAll,
              onTap: widget.onAll,
            ),
          ),
        ],
      ),
    );
  }
}

/// Settings › Devices: the profile's devices with their state, and the only
/// place Simple Mode connects or disconnects one (a device's own window has
/// neither). Ara connects the profile's gear on its own; Connect asks the rig
/// for the device it remembers, never a chooser.
class _Gear extends ConsumerWidget {
  const _Gear({required this.onOpen, required this.onGuiderPage});

  /// Opens a device's window (the ones that have one) in Settings.
  final ValueChanged<String> onOpen;

  /// Choose on the guider: its settings page.
  final VoidCallback onGuiderPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(serverLinkUpProvider)) {
      return Column(
        key: const Key('simple-gear'),
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AraSpace.s8,
        children: [
          Text(context.l10n.shellRigNotConnected, style: AraText.caption),
        ],
      );
    }
    final l10n = context.l10n;
    // Each row with its shown type, so the list sorts itself in any locale.
    final rows = <(String, Widget)>[
      (l10n.shellSectionCamera, _GearRow(
          id: 'camera',
          deviceType: EquipmentDeviceType.camera,
          type: l10n.shellSectionCamera,
          provider: cameraStatusProvider,
          onOpen: () => onOpen('Camera'),
        )),
      (l10n.shellSectionMount, _GearRow(
          id: 'mount',
          deviceType: EquipmentDeviceType.mount,
          type: l10n.shellSectionMount,
          provider: mountProvider,
          onOpen: () => onOpen('Mount'),
        )),
      (l10n.shellSectionFocuser, _GearRow(
          id: 'focuser',
          deviceType: EquipmentDeviceType.focuser,
          type: l10n.shellSectionFocuser,
          provider: focuserProvider,
          onOpen: () => onOpen('Focuser'),
        )),
      (l10n.shellSectionGuider, _GuiderGearRow(
        onOpen: () => onOpen('Guider'),
        onChoose: onGuiderPage,
      )),
      (l10n.shellFilterWheel, _GearRow(
          id: 'filterwheel',
          deviceType: EquipmentDeviceType.filterWheel,
          type: l10n.shellFilterWheel,
          provider: filterWheelProvider,
          onOpen: () => onOpen('Filter wheel'),
        )),
      (l10n.shellRotator, _GearRow(
          id: 'rotator',
          deviceType: EquipmentDeviceType.rotator,
          type: l10n.shellRotator,
          provider: rotatorProvider,
          onOpen: () => onOpen('Rotator'),
        )),
      (l10n.shellFlatPanel, _GearRow(
          id: 'flat',
          deviceType: EquipmentDeviceType.flatPanel,
          type: l10n.shellFlatPanel,
          provider: flatPanelProvider,
          onOpen: () => onOpen('Flat panel'),
        )),
      (l10n.shellSwitches, _SwitchGearRows(onOpen: () => onOpen('Switches'))),
      (l10n.shellDome, _GearRow(
          id: 'dome',
          deviceType: EquipmentDeviceType.dome,
          type: l10n.shellDome,
          provider: domeProvider,
          onOpen: () => onOpen('Dome'),
        )),
      (l10n.shellWeather, _GearRow(
          id: 'weather',
          deviceType: EquipmentDeviceType.weather,
          type: l10n.shellWeather,
          provider: weatherProvider,
          onOpen: () => onOpen('Weather'),
        )),
      (l10n.shellSafetyMonitor, _GearRow(
          id: 'safety',
          deviceType: EquipmentDeviceType.safetyMonitor,
          type: l10n.shellSafetyMonitor,
          provider: safetyMonitorProvider,
          onOpen: () => onOpen('Safety monitor'),
        )),
      (l10n.polarAligner, const _PolarAlignerGearRows()),
    ]..sort((a, b) => simpleCompareNames(a.$1, b.$1));
    return Column(
      key: const Key('simple-gear'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        for (final row in rows) row.$2,
        const _AddGearRow(),
      ],
    );
  }
}

/// #1971 the rig's Polar Aligner, read-only: the daemon finds it (a separate
/// base wins over the mount), so there is nothing to pick. Under it, Turned
/// by (user, 2026-11-16: here, not in the Polar align panel).
class _PolarAlignerGearRows extends ConsumerWidget {
  const _PolarAlignerGearRows();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final PolarAligner? device;
    switch (ref.watch(polarAlignerProvider)) {
      case AsyncData(:final value):
        device = value;
      // A failed read says so, as a device in error does: red dot, Failed and why.
      case AsyncError(:final error):
        return _gearRow(
          id: 'polaraligner',
          title: l10n.polarAligner,
          dot: StatusLevel.error,
          word: '${l10n.shellFailed} · ${failureReason(l10n, error)}',
          verb: null,
          label: null,
          action: null,
          onOpen: null,
          toggle: null,
        );
      // Before the first read, like the other rows.
      case AsyncLoading():
        return const SizedBox.shrink();
    }
    // No rig, a daemon that predates the Polar Aligner (404), or none found (#2042).
    if (device == null || !device.present) return const SizedBox.shrink();
    final moving = device.moving || polarAlignerMotorsBusy(ref.watch(polarAlignLiveProvider));
    final unreadable = device.notDrivableReason != 'device_runs_its_own_loop';
    final (dot, word, caption) = !device.drivable
        ? (
            StatusLevel.busy,
            unreadable ? l10n.polarAlignerCantRead : l10n.polarAlignerCantDrive,
            polarAlignerNotDrivableText(l10n, device),
          )
        : (
            moving ? StatusLevel.active : StatusLevel.connected,
            moving ? l10n.deviceMoving : l10n.polarAlignerReady,
            device.carrier == 'mount' ? l10n.polarAlignerFoundMount : l10n.polarAlignerFoundBase,
          );
    final title = device.name == null
        ? l10n.polarAligner
        : l10n.shellGearTitle(l10n.polarAligner, device.name!);
    final row = _gearRow(
      id: 'polaraligner',
      title: title,
      dot: dot,
      word: '$word · $caption',
      verb: null,
      label: null,
      action: null,
      onOpen: null,
      toggle: null,
    );
    if (!device.drivable) return row;
    final auto = ref.watch(polarAlignSettingsProvider).value?.polarAlignerAuto;
    Future<void> pick(bool next) async {
      final notify = userNotifier(context);
      try {
        // On the rig's copy (ADR 0015): not loaded, it is loaded once more and
        // nothing is sent when that fails; a 412 shows the rig's newer copy.
        await ref
            .read(polarAlignSettingsProvider.notifier)
            .changeAndSave((s) => s.copyWith(polarAlignerAuto: next));
      } catch (e) {
        notify(
          l10n.shellGearActionFailed(l10n.polarAlignerTurnedBy, l10n.polarAligner),
          detail: e is SectionNotLoadedException || e is SectionConflictException
              ? e.toString()
              : failureReason(l10n, e),
          error: true,
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        row,
        Container(
          key: const Key('simple-gear-polaraligner-turned-by'),
          padding: const EdgeInsets.symmetric(horizontal: AraSpace.s12, vertical: AraSpace.s8),
          decoration: BoxDecoration(
            color: AraColors.tileFill,
            borderRadius: BorderRadius.circular(AraRadius.simplePanel),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AraSpace.s4,
            children: [
              Text(l10n.polarAlignerTurnedBy, style: kSimpleText),
              if (auto != null)
                Text(
                  auto ? l10n.polarAlignerMotorsCaption : l10n.polarAlignerHandCaption,
                  style: AraText.caption,
                ),
              SimpleSegments<bool>(
                keyPrefix: 'simple-gear-polaraligner',
                group: l10n.polarAlignerTurnedBy,
                options: [
                  (true, l10n.polarAlignerMotors, 'motors'),
                  (false, l10n.polarAlignerByHandOption, 'hand'),
                ],
                selected: auto,
                onPick: pick,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Devices this rig has none of yet: pick one through the Full UI's chooser.
class _AddGearRow extends ConsumerWidget {
  const _AddGearRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    (EquipmentDeviceType, String, Future<bool> Function(DiscoveredDevice))
    entry<T extends EquipmentDeviceStatus>(
      EquipmentDeviceType type,
      String label,
      AsyncNotifierProvider<EquipmentDeviceNotifier<T>, T?> provider,
    ) => (type, label, ref.read(provider.notifier).connect);
    final missing = [
      if (ref.watch(cameraStatusProvider).value == null)
        entry(EquipmentDeviceType.camera, l10n.shellSectionCamera, cameraStatusProvider),
      if (ref.watch(mountProvider).value == null)
        entry(EquipmentDeviceType.mount, l10n.shellSectionMount, mountProvider),
      if (ref.watch(focuserProvider).value == null)
        entry(EquipmentDeviceType.focuser, l10n.shellSectionFocuser, focuserProvider),
      if (ref.watch(filterWheelProvider).value == null)
        entry(EquipmentDeviceType.filterWheel, l10n.shellFilterWheel, filterWheelProvider),
      if (ref.watch(rotatorProvider).value == null)
        entry(EquipmentDeviceType.rotator, l10n.shellRotator, rotatorProvider),
      if (ref.watch(flatPanelProvider).value == null)
        entry(EquipmentDeviceType.flatPanel, l10n.shellFlatPanel, flatPanelProvider),
      if (ref.watch(domeProvider).value == null)
        entry(EquipmentDeviceType.dome, l10n.shellDome, domeProvider),
      if (ref.watch(weatherProvider).value == null)
        entry(EquipmentDeviceType.weather, l10n.shellWeather, weatherProvider),
      if (ref.watch(safetyMonitorProvider).value == null)
        entry(EquipmentDeviceType.safetyMonitor, l10n.shellSafetyMonitor, safetyMonitorProvider),
      if ((ref.watch(switchListProvider).value ?? const []).isEmpty)
        (
          EquipmentDeviceType.switchDevice,
          l10n.shellSwitches,
          ref.read(switchListProvider.notifier).connect,
        ),
    ];
    if (missing.isEmpty) return const SizedBox.shrink();
    return _gearTile(
      id: 'add',
      title: l10n.shellAddDevice,
      dot: StatusLevel.disconnected,
      word: missing.map((m) => m.$2).join(', '),
      verb: null,
      label: null,
      action: null,
      choose: (context, close) => _AddGearPanel(missing: missing, close: close),
      onOpen: null,
    );
  }
}

class _GearRow<T extends EquipmentDeviceStatus> extends ConsumerWidget {
  const _GearRow({
    required this.id,
    required this.type,
    required this.provider,
    required this.deviceType,
    this.onOpen,
  });

  /// The device's window, for the ones that have one.
  final VoidCallback? onOpen;

  final String id;
  final String type;
  final EquipmentDeviceType deviceType;
  final AsyncNotifierProvider<EquipmentDeviceNotifier<T>, T?> provider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(provider).value;
    final notifier = ref.read(provider.notifier);
    final l10n = context.l10n;
    // Connect only reconnects what the rig remembers (#1710): Choose picks a
    // device, through the Full UI's chooser, in place.
    final choose = _deviceChooser(deviceType, type, notifier.connect);
    // Never set up on this rig: the Add a device row picks it.
    if (status == null) return const SizedBox.shrink();
    // The dot is the top bar chip's, so the two always agree.
    final dot = equipmentStatusLevel(status);
    final word = switch (status.connectionState) {
      EquipmentConnectionState.connected => l10n.shellConnected,
      EquipmentConnectionState.connecting => l10n.shellConnecting,
      EquipmentConnectionState.waiting => l10n.equipmentWaiting(
        deviceType.name,
      ),
      EquipmentConnectionState.error => l10n.shellFailed,
      _ => l10n.shellNotConnected,
    };
    final (verb, label, action) = switch (status.connectionState) {
      EquipmentConnectionState.connected => (
        'disconnect',
        l10n.shellDisconnect,
        notifier.disconnect,
      ),
      EquipmentConnectionState.connecting => (
        'cancel',
        l10n.deviceCancel,
        notifier.disconnect,
      ),
      EquipmentConnectionState.error => (
        'reconnect',
        l10n.shellReconnect,
        notifier.reconnect,
      ),
      _ => ('connect', l10n.shellConnect, notifier.reconnect),
    };
    return _gearTile(
      id: id,
      title: status.name.isEmpty
          ? type
          : l10n.shellGearTitle(type, status.name),
      dot: dot,
      word: word,
      verb: verb,
      label: label,
      action: action,
      choose: status.isConnected || status.isConnecting ? null : choose,
      more: _GearMore(
        id: id,
        type: deviceType,
        name: status.name.isEmpty ? type : status.name,
        onStopWaiting: status.isWaiting ? notifier.disconnect : null,
        onRemove: status.isConnected || status.isConnecting || status.isWaiting
            ? null
            : notifier.forget,
      ),
      onOpen: onOpen,
    );
  }
}

/// One row per switch device: their own state type, all opening the one
/// Switches window.
class _SwitchGearRows extends ConsumerWidget {
  const _SwitchGearRows({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(switchListProvider).value ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [for (final d in devices) _row(context, ref, d)],
    );
  }

  _GearChooser _choose(BuildContext context, WidgetRef ref) => _deviceChooser(
    EquipmentDeviceType.switchDevice,
    context.l10n.shellSwitches,
    ref.read(switchListProvider.notifier).connect,
  );

  Widget _row(BuildContext context, WidgetRef ref, SwitchDevice d) {
    final notifier = ref.read(switchListProvider.notifier);
    final l10n = context.l10n;
    Future<void> connect() => notifier.reconnectDevice(d.deviceId);
    // The dot follows the top bar chip's rule, for one device.
    final (dot, word, verb, label, action) = switch (d.connectionState) {
      SwitchConnectionState.connected => (
        StatusLevel.connected,
        l10n.shellConnected,
        'disconnect',
        l10n.shellDisconnect,
        () => notifier.disconnect(d.deviceId),
      ),
      SwitchConnectionState.connecting => (
        StatusLevel.changing,
        l10n.shellConnecting,
        'cancel',
        l10n.deviceCancel,
        () => notifier.disconnect(d.deviceId),
      ),
      SwitchConnectionState.waiting => (
        StatusLevel.waiting,
        l10n.equipmentWaiting(EquipmentDeviceType.switchDevice.name),
        'connect',
        l10n.shellConnect,
        connect,
      ),
      SwitchConnectionState.error => (
        StatusLevel.error,
        l10n.shellFailed,
        'reconnect',
        l10n.shellReconnect,
        connect,
      ),
      _ => (
        StatusLevel.disconnected,
        l10n.shellNotConnected,
        'connect',
        l10n.shellConnect,
        connect,
      ),
    };
    return _gearTile(
      id: 'switch-${d.deviceId}',
      title: d.name.isEmpty
          ? l10n.shellSwitches
          : l10n.shellGearTitle(l10n.shellSwitches, d.name),
      dot: dot,
      word: word,
      verb: verb,
      label: label,
      action: action,
      choose:
          d.connectionState == SwitchConnectionState.connected ||
              d.connectionState == SwitchConnectionState.connecting
          ? null
          : _choose(context, ref),
      more: _GearMore(
        id: 'switch-${d.deviceId}',
        type: EquipmentDeviceType.switchDevice,
        name: d.name.isEmpty ? l10n.shellSwitches : d.name,
        onStopWaiting: d.isWaiting
            ? () => notifier.disconnect(d.deviceId)
            : null,
        onRemove:
            d.connectionState == SwitchConnectionState.connected ||
                d.connectionState == SwitchConnectionState.connecting ||
                d.isWaiting
            ? null
            : () => notifier.remove(d.deviceId),
      ),
      onOpen: onOpen,
    );
  }
}

/// The guider's row: its own state type, named by its camera as its window
/// is.
class _GuiderGearRow extends ConsumerWidget {
  const _GuiderGearRow({required this.onOpen, required this.onChoose});

  final VoidCallback onOpen;

  /// The guide camera and guide mount are picked on the guider's settings page
  /// (the full UI's), and go to the guider from there.
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(guiderStatusProvider);
    if (async.isLoading && !async.hasValue) return const SizedBox.shrink();
    // The rig forgets a disconnected guider (no status at all), so it stays
    // here as Not connected: Connect is the way back.
    final status = async.value;
    final notifier = ref.read(guiderStatusProvider.notifier);
    final camera = ref.watch(deviceDriverProvider('guidecamera')).value?.name;
    final l10n = context.l10n;
    // The dot is the top bar chip's, so the two always agree.
    final dot = guiderStatusLevel(status);
    final (word, verb, label, action) = switch (status?.connectionState) {
      GuiderConnectionState.connected => (
        l10n.shellConnected,
        'disconnect',
        l10n.shellDisconnect,
        notifier.disconnect,
      ),
      // A connect that hangs has a way out (so has every device below).
      GuiderConnectionState.connecting => (
        l10n.shellConnecting,
        'cancel',
        l10n.deviceCancel,
        notifier.disconnect,
      ),
      GuiderConnectionState.waiting => (
        l10n.equipmentWaiting(EquipmentDeviceType.guider.name),
        'connect',
        l10n.shellConnect,
        notifier.connect,
      ),
      GuiderConnectionState.error => (
        l10n.shellFailed,
        'reconnect',
        l10n.shellReconnect,
        notifier.connect,
      ),
      _ => (
        l10n.shellNotConnected,
        'connect',
        l10n.shellConnect,
        notifier.connect,
      ),
    };
    return _gearTile(
      id: 'guider',
      title: camera == null
          ? l10n.shellSectionGuider
          : l10n.shellGearTitle(l10n.shellSectionGuider, camera),
      dot: dot,
      word: word,
      verb: verb,
      label: label,
      action: action,
      onChoose: onChoose,
      more: _GearMore(
        type: EquipmentDeviceType.guider,
        id: 'guider',
        name: l10n.shellSectionGuider,
        onStopWaiting:
            status?.connectionState == GuiderConnectionState.waiting
            ? () async {
                await notifier.disconnect();
                return true;
              }
            : null,
      ),
      onOpen: status == null ? null : onOpen,
    );
  }
}

/// What a device row's ⋯ folds out: Stop waiting while the rig waits for it,
/// whether the rig connects it when it starts and, while it is not connected,
/// Remove (a dead or replaced device).
class _GearMore extends ConsumerWidget {
  const _GearMore({
    required this.id,
    required this.type,
    this.name = '',
    this.onStopWaiting,
    this.onRemove,
  });

  final String id;
  final EquipmentDeviceType type;
  final String name;

  /// Null: the rig does not wait for it.
  final Future<bool> Function()? onStopWaiting;

  /// Null: nothing to remove now.
  final Future<bool> Function()? onRemove;

  Future<void> _try(
    BuildContext context,
    String action,
    Future<Object?> Function() go,
  ) async {
    final notify = userNotifier(context);
    final l10n = context.l10n;
    try {
      if (await go() == false) notify(l10n.filterDropdownBusy, error: true);
    } catch (e) {
      notify(
        l10n.shellGearActionFailed(action, name),
        detail: e is SectionNotLoadedException || e is SectionConflictException
            ? e.toString()
            : failureReason(l10n, e),
        error: true,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final section = ref.watch(equipmentConnectionProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        if (onStopWaiting case final stop?)
          TextButton(
            key: Key('simple-gear-$id-stop-waiting'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 44),
              alignment: Alignment.centerLeft,
            ),
            onPressed: () => _try(context, l10n.equipmentStopWaiting, stop),
            child: Text(l10n.equipmentStopWaiting),
          ),
        Text(l10n.gearConnectAtStart, style: kSimpleText),
        // Not loaded: no choice shown as made, and why (ADR 0015).
        if (section.value == null)
          Text(
            section.lastFailure == null
                ? l10n.settingsSectionLoading
                : l10n.settingsSectionNotLoaded,
            style: AraText.caption,
          ),
        SimpleSegments<bool>(
          keyPrefix: 'simple-gear-$id-at-start',
          group: l10n.gearConnectAtStart,
          options: [
            (true, l10n.deviceOn, 'on'),
            (false, l10n.deviceOff, 'off'),
          ],
          selected: section.value?.autoConnect(type),
          onPick: (on) => _try(
            context,
            l10n.gearConnectAtStart,
            // Not loaded, it is read once more first; a failure says so.
            () => ref
                .read(equipmentConnectionProvider.notifier)
                .setAutoConnect(type, on),
          ),
        ),
        if (onRemove case final remove?)
          SimpleAskInPlace(
            id: 'simple-gear-$id-remove',
            label: l10n.gearRemove,
            question: l10n.gearRemoveAsk(name),
            confirm: l10n.planRemove,
            keep: l10n.deviceCancel,
            onConfirm: () => _try(context, l10n.planRemove, remove),
          ),
      ],
    );
  }
}

/// What a device row's Choose opens under the row; [close] folds it again.
typedef _GearChooser = Widget Function(BuildContext context, VoidCallback close);

/// The Full UI's device chooser, in place; [connect] takes the picked device.
_GearChooser _deviceChooser(
  EquipmentDeviceType type,
  String typeLabel,
  Future<bool> Function(DiscoveredDevice device) connect,
) => (context, close) => SimpleHostedText(
  child: AlpacaDeviceChooser(
  type: type,
  deviceTypeLabel: typeLabel,
  onClose: close,
  onPick: (device) async {
    final notify = userNotifier(context);
    final l10n = context.l10n;
    try {
      await connect(device);
    } catch (e) {
      notify(
        l10n.shellGearActionFailed(l10n.shellConnect, device.name),
        detail: failureReason(l10n, e),
        error: true,
      );
    }
  },
),
);

/// Add a device, in place: the types the rig has none of, then the chooser
/// for the one tapped.
class _AddGearPanel extends StatefulWidget {
  const _AddGearPanel({required this.missing, required this.close});

  final List<
    (EquipmentDeviceType, String, Future<bool> Function(DiscoveredDevice))
  >
  missing;
  final VoidCallback close;

  @override
  State<_AddGearPanel> createState() => _AddGearPanelState();
}

class _AddGearPanelState extends State<_AddGearPanel> {
  EquipmentDeviceType? _type;

  @override
  Widget build(BuildContext context) {
    final picked = widget.missing.where((m) => m.$1 == _type).firstOrNull;
    if (picked != null) {
      return _deviceChooser(
        picked.$1,
        picked.$2,
        picked.$3,
      )(context, widget.close);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final m in widget.missing)
          TextButton(
            key: Key('simple-gear-add-${m.$1.name}'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 44),
              alignment: Alignment.centerLeft,
            ),
            onPressed: () => setState(() => _type = m.$1),
            child: Text(m.$2, style: kSimpleText),
          ),
      ],
    );
  }
}

/// A device's row, with what its Choose opens folded out under it.
class _GearTile extends StatefulWidget {
  const _GearTile({
    required this.chooser,
    required this.more,
    required this.row,
  });

  final _GearChooser? chooser;

  /// What the row's ⋯ folds out.
  final Widget? more;

  /// The row; given what its Choose and its ⋯ should call.
  final Widget Function(VoidCallback? choose, VoidCallback? more) row;

  @override
  State<_GearTile> createState() => _GearTileState();
}

class _GearTileState extends State<_GearTile> {
  // One of the two at a time.
  bool _open = false;
  bool _more = false;

  @override
  Widget build(BuildContext context) {
    final chooser = widget.chooser;
    final more = widget.more;
    final row = widget.row(
      chooser == null
          ? null
          : () => setState(() {
              _open = !_open;
              _more = false;
            }),
      more == null
          ? null
          : () => setState(() {
              _more = !_more;
              _open = false;
            }),
    );
    final fold = _more && more != null
        ? more
        : _open && chooser != null
        ? chooser(context, () => setState(() => _open = false))
        : null;
    if (fold == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        row,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AraSpace.s12),
          child: fold,
        ),
      ],
    );
  }
}

Widget _gearTile({
  required String id,
  required String title,
  required StatusLevel dot,
  required String word,
  // The button's English verb, for its key; [label] is what it shows.
  required String? verb,
  required String? label,
  required Future<Object?> Function()? action,
  required VoidCallback? onOpen,
  _GearChooser? choose,
  // Choose opens a page instead of folding a list out.
  VoidCallback? onChoose,
  Widget? more,
}) => _GearTile(
  chooser: choose,
  more: more,
  row: (toggle, toggleMore) => _gearRow(
    id: id,
    title: title,
    dot: dot,
    word: word,
    verb: verb,
    label: label,
    action: action,
    onOpen: onOpen,
    toggle: toggle ?? onChoose,
    more: toggleMore,
  ),
);

Widget _gearRow({
  required String id,
  required String title,
  required StatusLevel dot,
  required String word,
  required String? verb,
  required String? label,
  required Future<Object?> Function()? action,
  required VoidCallback? onOpen,
  required VoidCallback? toggle,
  VoidCallback? more,
}) {
  Widget buttons(BuildContext context, {required bool wrap}) {
    final children = [
      if (label != null)
        TextButton(
          key: Key('simple-gear-$id-$verb'),
          style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
          // The device notifiers throw why a command failed, and answer false
          // when another one is on its way: say so, or it looks like a dead
          // button.
          onPressed: () async {
            final notify = userNotifier(context);
            final l10n = context.l10n;
            try {
              if (await action!() == false) {
                notify(l10n.filterDropdownBusy, error: true);
              }
            } catch (e) {
              notify(
                l10n.shellGearActionFailed(label, title),
                detail: failureReason(l10n, e),
                error: true,
              );
            }
          },
          child: Text(label),
        ),
      if (toggle != null)
        TextButton(
          key: Key('simple-gear-$id-choose'),
          style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: toggle,
          child: Text(context.l10n.shellChooseDevice),
        ),
      if (more != null)
        IconButton(
          key: Key('simple-gear-$id-more'),
          tooltip: context.l10n.gearMore(title),
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          icon: const Icon(Icons.more_horiz, color: AraColors.textSecondary),
          onPressed: more,
        ),
    ];
    return wrap
        ? Wrap(alignment: WrapAlignment.end, children: children)
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AraSpace.s12,
            children: children,
          );
  }

  // Ink, so the focus and press highlight paints over the fill, not under.
  final row = Ink(
    padding: const EdgeInsets.symmetric(
      horizontal: AraSpace.s12,
      vertical: AraSpace.s8,
    ),
    decoration: BoxDecoration(
      color: AraColors.tileFill,
      borderRadius: BorderRadius.circular(AraRadius.simplePanel),
    ),
    child: LayoutBuilder(
      builder: (context, box) {
        final any = label != null || toggle != null || more != null;
        // The buttons under the name, or they leave it no room.
        final under = any && box.maxWidth < 400 * simpleRailScale(context);
        final head = Row(
          spacing: AraSpace.s12,
          children: [
            StatusDot.of(dot),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: kSimpleText),
                  Text(word, style: AraText.caption),
                ],
              ),
            ),
            if (any && !under) buttons(context, wrap: false),
            if (onOpen != null)
              const Icon(Icons.chevron_right, color: AraColors.textSecondary),
          ],
        );
        if (!under) return head;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [head, buttons(context, wrap: true)],
        );
      },
    ),
  );
  // Its own transparent Material: the fill and highlight paint here, over
  // the sheet's scrim. A device with a window opens it from its row.
  return Material(
    type: MaterialType.transparency,
    child: onOpen == null
        ? row
        : Semantics(
            button: true,
            // Focusable, so a keyboard opens the window too.
            child: InkWell(
              key: Key('simple-gear-$id'),
              borderRadius: BorderRadius.circular(AraRadius.simplePanel),
              onTap: onOpen,
              child: row,
            ),
          ),
  );
}

/// A Settings › Rig value the rig finds out itself: its button, never
/// enabled, read as text, in the same tile as the wheels above it.
class _RigReadOnlyRow extends StatelessWidget {
  const _RigReadOnlyRow({required this.id, required this.label, required this.value, this.hint});

  final String id;
  final String label;
  final String value;
  final String? hint;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: kSimpleText),
              if (hint case final hint?) Text(hint, style: AraText.caption),
            ],
          ),
        ),
        Semantics(
          excludeSemantics: true,
          label: value,
          child: TextButton(
            key: Key('simple-rig-$id'),
            style: TextButton.styleFrom(
              backgroundColor: AraColors.tileFill,
              disabledBackgroundColor: AraColors.tileFill,
              minimumSize: const Size(kSimpleRigControlWidth, 44),
            ),
            onPressed: null,
            child: Text(value, style: kSimpleText),
          ),
        ),
      ],
    ),
  );
}

/// A row of Settings that leads to a page: Sky Info Blue with a chevron.
class _LinkRow extends StatelessWidget {
  const _LinkRow(this.label, {super.key, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AraSpace.s8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: kSimpleText.copyWith(color: AraColors.linkText),
                ),
              ),
              const Icon(
                Icons.chevron_right,
                size: 20,
                color: AraColors.linkText,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Settings › Rig: what belongs to no device. The rig's figures, the rig
/// and profile with the way to change them, the one setting Ara can't find out
/// (a permanent pier, asked once), the way out of Simple Mode, the version
/// and the logs.
class _ThisRig extends ConsumerWidget {
  const _ThisRig({
    required this.onClose,
    this.onOpenGuider,
    this.revealStorage = false,
    this.part = 'Rig',
    this.openRow,
    this.onRow,
    this.onOptics,
  });

  /// 'Optics': the telescope and the cameras alone, a page of its own on a
  /// phone held sideways.
  final String part;

  /// Sideways, the row that is open in place, and a tap on one.
  final String? openRow;
  final void Function(String row, {bool open})? onRow;

  /// Sideways, for the Rig setup header's fixes.
  final VoidCallback? onOptics;

  final VoidCallback onClose;
  final VoidCallback? onOpenGuider;
  final bool revealStorage;

  /// The site rows and the guide scope, for the Rig setup header's fixes.
  /// One Rig page is up at a time, so a global key by name is safe.
  static const _siteKey = GlobalObjectKey('simple-rig-site');
  static const _guideKey = GlobalObjectKey('simple-rig-guide-scope');
  static const opticsKey = GlobalObjectKey('simple-rig-optics');

  /// A pixel size, or Not set.
  static String _micrometres(AppLocalizations l10n, double um) =>
      um > 0 ? '${um.toStringAsFixed(2)} µm' : l10n.shellNotSet;

  /// A sensor size in pixels, or null while the rig has none.
  static String? _sensor(OpticsSettings o) =>
      o.sensorWidthPx > 0 && o.sensorHeightPx > 0
      ? '${o.sensorWidthPx} × ${o.sensorHeightPx} px'
      : null;

  /// Scrolls the Rig page so [key]'s block shows: [alignment] 0 puts it at
  /// the top, 1 at the bottom.
  static void _reveal(GlobalKey key, double alignment) {
    final c = key.currentContext;
    if (c == null) return;
    Scrollable.ensureVisible(
      c,
      alignment: alignment,
      duration: MediaQuery.disableAnimationsOf(c)
          ? Duration.zero
          : const Duration(milliseconds: 300),
    );
  }

  /// Keep [change] in the profile's optics: applied to the rig's copy (loaded
  /// once more first when it isn't in) and saved whole. Not loaded, refused
  /// or stale: nothing is sent and it says why (ADR 0015).
  static Future<void> _saveOptics(
    BuildContext context,
    WidgetRef ref,
    OpticsSettings Function(OpticsSettings) change,
  ) async {
    final notify = userNotifier(context);
    final l10n = context.l10n;
    if (ref.read(profileApiProvider) == null) {
      notify(
        l10n.shellCouldntSave,
        detail: l10n.shellRigNotConnected,
        error: true,
      );
      return;
    }
    try {
      await ref.read(opticsSettingsProvider.notifier).changeAndSave(change);
    } catch (e) {
      notify(
        l10n.shellCouldntSave,
        detail: e is SectionNotLoadedException || e is SectionConflictException
            ? e.toString()
            : friendlyError(l10n, e),
        error: true,
      );
    }
  }

  /// Keep [change] in the profile's site: applied to the rig's copy (loaded
  /// once more first when it isn't in) and saved whole. Not loaded, refused
  /// or stale: nothing is sent and it says why (ADR 0015). Returns whether it
  /// was saved.
  static Future<bool> _saveSite(
    BuildContext context,
    WidgetRef ref,
    SiteSettings Function(SiteSettings) change,
  ) async {
    final notify = userNotifier(context);
    final l10n = context.l10n;
    if (ref.read(profileApiProvider) == null) {
      notify(
        l10n.shellCouldntSaveSite,
        detail: l10n.shellRigNotConnected,
        error: true,
      );
      return false;
    }
    try {
      await ref.read(siteSettingsProvider.notifier).changeAndSave(change);
      return true;
    } catch (e) {
      notify(
        l10n.shellCouldntSaveSite,
        detail: e is SectionNotLoadedException || e is SectionConflictException
            ? e.toString()
            : friendlyError(l10n, e),
        error: true,
      );
      return false;
    }
  }

  /// The site from this device (its GPS, or the rig's held fix): the same
  /// lookup as the full UI's Fill from GPS, with the time zone those
  /// coordinates fall in, saved at once; and this device's clock to the rig.
  static Future<void> _useLocation(BuildContext context, WidgetRef ref) async {
    final notify = userNotifier(context);
    final l10n = context.l10n;
    final clock = ref.read(timeSyncApiProvider);
    if (clock != null) {
      try {
        await clock.pushClientTime(DateTime.now().toUtc());
      } catch (e) {
        notify(
          l10n.shellCouldntSetClock,
          detail: friendlyError(l10n, e),
          error: true,
        );
      }
    }
    if (!context.mounted) return; // Rig closed while the clock was set
    final r = await fillSiteFromGps(ref);
    if (!context.mounted) return;
    if (!r.success) {
      notify(l10n.shellCouldntGetLocation, detail: r.message, error: true);
      return;
    }
    final saved = await _saveSite(
      context,
      ref,
      (c) => SiteSettingsNotifier.withFix(
        c,
        lat: r.lat,
        lng: r.lng,
        alt: r.alt,
        timeZone: tz_map.latLngToTimezoneString(r.lat, r.lng),
      ),
    );
    if (saved) notify(l10n.shellSiteFrom(r.sourceLabel));
  }

  /// Keep [change] in the profile's guider settings: applied to the rig's
  /// copy (loaded once more first when it isn't in) and saved whole, so a
  /// pixel size the rig filled is sent back as the rig holds it (ALP-4982).
  /// Not loaded, refused or stale: nothing is sent and it says why (ADR 0015).
  static Future<void> _saveGuider(
    BuildContext context,
    WidgetRef ref,
    Phd2Settings Function(Phd2Settings) change,
  ) async {
    final notify = userNotifier(context);
    final l10n = context.l10n;
    if (ref.read(profileApiProvider) == null) {
      notify(
        l10n.shellCouldntSave,
        detail: l10n.shellRigNotConnected,
        error: true,
      );
      return;
    }
    try {
      await ref.read(phd2SettingsProvider.notifier).changeAndSave(change);
    } catch (e) {
      notify(
        l10n.shellCouldntSave,
        detail: e is SectionNotLoadedException || e is SectionConflictException
            ? e.toString()
            : friendlyError(l10n, e),
        error: true,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(activeServerProvider);
    final profiles = ref.watch(profileManagementProvider).value;
    final profile = profiles?.profiles
        .where((p) => p.id == profiles.activeId)
        .firstOrNull
        ?.name;
    final running = ref.watch(
      sequenceRunStateProvider.select((s) => s.value?.state?.isActive ?? false),
    );
    final version = ref.watch(appDisplayVersionProvider).value;
    final rig = ref.watch(daemonVersionsProvider).value;
    final stars = ref.watch(plateSolveDatabaseStatusProvider).value?.databases;
    final servers = rig?.alpacaServers ?? const <AlpacaServerVersion>[];
    // Name and Profile, each with its change button on the same line; set
    // close together (two facts, not two settings).
    final l10n = context.l10n;
    // A list-style setting: the platform's switch (DESIGN.md: segments stay
    // for the panels over the image).
    Widget toggle(
      String id,
      String label,
      String? hint,
      bool on,
      ValueChanged<bool> set,
    ) => MergeSemantics(
      // Read as one control: "Permanent pier, switch, off".
      child: Row(
        spacing: AraSpace.s12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: kSimpleText),
                if (hint != null) Text(hint, style: AraText.caption),
              ],
            ),
          ),
          Switch.adaptive(
            key: Key('simple-menu-$id'),
            value: on,
            onChanged: set,
          ),
        ],
      ),
    );
    final optics = <Widget>[
        // Null until the profile's copy is in from the rig (ADR 0015): the
        // rows say so, with Retry, and nothing can be sent.
        if (ref.watch(opticsSettingsProvider) case final optics
            when optics.value == null)
          SectionNotLoaded(
            section: optics,
            padding: EdgeInsets.zero,
            onRetry: () {
              final api = ref.read(profileApiProvider);
              if (api != null) {
                ref.read(opticsSettingsProvider.notifier).load(api);
              }
            },
          )
        else ...[
          for (final (id, label, digits, value, change)
              in <
                (
                  String,
                  String,
                  int?,
                  double,
                  OpticsSettings Function(OpticsSettings, double),
                )
              >[
                // Aperture on one wheel of millimetres; focal length per digit.
                (
                  'aperture',
                  l10n.shellAperture,
                  null,
                  ref.watch(opticsSettingsProvider).value!.apertureMm,
                  (c, v) => c.copyWith(apertureMm: v),
                ),
                (
                  'focal',
                  l10n.shellFocalLength,
                  4,
                  ref.watch(opticsSettingsProvider).value!.focalLengthMm,
                  (c, v) => c.copyWith(focalLengthMm: v),
                ),
              ])
            _RigWheelRow.millimetres(
              l10n,
              id: id,
              label: label,
              digits: digits,
              value: value,
              onSet: (v) => _saveOptics(context, ref, (c) => change(c, v)),
            ),
          // #2041 — read only: the rig takes the sensor from the main camera
          // when it connects.
          _RigReadOnlyRow(
            id: 'sensor',
            label: l10n.shellMainSensor,
            // The hint only while the sensor is still to come.
            hint: _sensor(ref.watch(opticsSettingsProvider).value!) == null
                ? l10n.shellFromMainCamera
                : null,
            value:
                _sensor(ref.watch(opticsSettingsProvider).value!) ??
                l10n.shellNotSet,
          ),
          _RigReadOnlyRow(
            id: 'pixel',
            label: l10n.shellMainPixelSize,
            value: _micrometres(
              l10n,
              ref.watch(opticsSettingsProvider).value!.pixelSizeUm,
            ),
          ),
        ],
        // The guide scope: the rig fills it from the guider when the
        // profile left it unset (its profile.updated reloads it here), kept
        // in the profile (polar alignment solves with it).
        // Null until the profile's copy is in (ADR 0015): the row says so.
        KeyedSubtree(
          key: _guideKey,
          child: switch (ref.watch(phd2SettingsProvider).value) {
            null => SectionNotLoadedRows(
              phd2SettingsProvider,
              padding: EdgeInsets.zero,
            ),
            final phd2 => _RigWheelRow.millimetres(
              l10n,
              id: 'guidefocal',
              label: l10n.shellGuideFocalLength,
              digits: 4,
              value: phd2.guideFocalLength.toDouble(),
              onSet: (v) => _saveGuider(
                context,
                ref,
                (c) => c.copyWith(guideFocalLength: math.max(0, v.round())),
              ),
            ),
          },
        ),
        // Read only: it comes from the guider. A dash until the profile's
        // copy is in (ADR 0015).
        _RigReadOnlyRow(
          id: 'guidepixel',
          label: l10n.shellGuidePixelSize,
          value: switch (ref.watch(phd2SettingsProvider).value) {
            null => '—',
            final phd2 => _micrometres(l10n, phd2.guidePixelSize),
          },
        ),
    ];
    final siteLines = <Widget>[
        // Null until the profile's copy is in from the rig (ADR 0015): the
        // rows say so, with Retry, and nothing can be sent.
        if (ref.watch(siteSettingsProvider) case final site
            when site.value == null)
          SectionNotLoaded(
            section: site,
            padding: EdgeInsets.zero,
            onRetry: () {
              final api = ref.read(profileApiProvider);
              if (api != null) {
                ref.read(siteSettingsProvider.notifier).load(api);
              }
            },
          )
        else ...[
          for (final (id, label, value, change)
              in <
                (
                  String,
                  String,
                  double,
                  SiteSettings Function(SiteSettings, double),
                )
              >[
                (
                  'lat',
                  l10n.shellLatitude,
                  ref.watch(siteSettingsProvider).value!.latitudeDeg,
                  SiteSettingsNotifier.withLatitude,
                ),
                (
                  'lng',
                  l10n.shellLongitude,
                  ref.watch(siteSettingsProvider).value!.longitudeDeg,
                  SiteSettingsNotifier.withLongitude,
                ),
              ])
            _RigWheelRow.coordinate(
              l10n,
              id: id,
              label: label,
              value: value,
              onSet: (v) => _saveSite(context, ref, (c) => change(c, v)),
            ),
          _RigStepper(
            id: 'elevation',
            label: l10n.shellElevation,
            unit: 'm',
            value: ref.watch(siteSettingsProvider).value!.elevationM,
            onSet: (v) => _saveSite(
              context,
              ref,
              (c) => SiteSettingsNotifier.withElevation(c, v),
            ),
          ),
        ],
        Align(
          key: _siteKey,
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('simple-rig-use-location'),
            onPressed: () => _useLocation(context, ref),
            icon: const Icon(Icons.my_location, size: 18),
            label: Text(l10n.shellUseLocation(thisDeviceLabel(clientPlatform))),
          ),
        ),
    ];
    final pier =
        toggle(
          'pier',
          l10n.shellPermanentPier,
          l10n.shellPermanentPierHint,
          ref.watch(simplePermanentPierProvider).value ?? false,
          (v) async {
            final notify = userNotifier(context);
            try {
              await ref.read(simplePermanentPierProvider.notifier).set(v);
            } catch (e) {
              // A refused switch-off: the switch shows the rig's value again.
              notify(
                l10n.shellCouldntSave,
                detail: friendlyError(l10n, e),
                error: true,
              );
            }
          },
        );
    final languages =
        // Each language in its own words; System follows the device.
        Wrap(
          spacing: AraSpace.s12,
          runSpacing: AraSpace.s8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(l10n.shellLanguage, style: kSimpleText),
            DecoratedBox(
              decoration: BoxDecoration(
                color: AraColors.tileFill,
                borderRadius: BorderRadius.circular(AraRadius.container),
              ),
              // Wraps at large text sizes rather than overflow.
              child: Wrap(
                children: [
                  for (final (id, locale, name) in appLanguages)
                    SimpleSegment(
                      key: Key('simple-menu-language-$id'),
                      label: name ?? l10n.shellLanguageSystem,
                      selected: ref.watch(appLocaleProvider) == locale,
                      radius: AraRadius.container,
                      onTap: () =>
                          ref.read(appLocaleProvider.notifier).set(locale),
                    ),
                ],
              ),
            ),
          ],
        );
    final links = <Widget>[
        // Rare: the full UI's own, as pages.
        _LinkRow(
          key: const Key('simple-help'),
          l10n.helpTitle,
          onTap: () => unawaited(openHelpPage(context)),
        ),
        _LinkRow(
          key: const Key('simple-pre-sleep'),
          l10n.preSleepTitle,
          onTap: () => unawaited(openPreSleepPage(context)),
        ),
    ];
    final versions =
        // Every version on the rig, for a bug report or a support question;
        // a part the rig can't read is left out. Last, as in each device's
        // window in Settings. Under it, #2093's warning when the server is
        // from another release line (no gap when there is none).
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SimpleVersions(
              key: const Key('simple-versions'),
              rows: [
                for (final (name, v) in <(String, String?)>[
                  (l10n.shellThisApp, version),
                  (l10n.shellAraServer, rig?.daemonVersion),
                  if (rig?.guiderVersion != null)
                    (l10n.deviceGuider, rig!.guiderVersion),
                  for (final a in servers)
                    (
                      servers.length > 1
                          ? '${a.label} (${a.host}:${a.port})'
                          : a.label,
                      a.version,
                    ),
                  if (rig?.astapVersion != null) ('ASTAP', rig!.astapVersion),
                  if (stars != null && stars.isNotEmpty)
                    (
                      l10n.shellStarDatabase,
                      stars.map((d) => d.toUpperCase()).join(', '),
                    ),
                  if (rig != null && rig.osRelease.isNotEmpty)
                    (
                      l10n.shellSystem,
                      [
                        rig.osRelease,
                        if (rig.boardModel != null) rig.boardModel!,
                      ].join(' · '),
                    ),
                ])
                  (name, v ?? '—'),
              ],
            ),
            VersionMismatchWarning(serverVersion: rig?.daemonVersion),
          ],
        );
    final setup =
        // #1562 — while the rig still lacks a fact the first night needs.
        PhoneLoose(child: SimpleRigSetupHeader(
          onFix: (gap) {
            switch (gap) {
              case RigSetupGap.site when PhoneLook.sidewaysOf(context):
                onRow?.call('site', open: true);
              case RigSetupGap.guideScope || RigSetupGap.mainOptics
                  when PhoneLook.sidewaysOf(context):
                onOptics?.call();
              case RigSetupGap.site:
                // The bottom, so the latitude and longitude above show too.
                _reveal(_siteKey, 1);
              case RigSetupGap.guideScope:
                _reveal(_guideKey, 0);
              case RigSetupGap.mainOptics:
                _reveal(opticsKey, 0);
              case RigSetupGap.guiderCalibration:
                onOpenGuider?.call();
              case RigSetupGap.guideDarks:
                showGuideDarksDialog(context);
            }
          },
        ));
    if (part == 'Optics') {
      return PanelLines(spacing: AraSpace.s8, lines: optics);
    }
    if (PhoneLook.sidewaysOf(context)) {
      return _sideways(
        context,
        ref,
        setup: setup,
        name: server == null ? '—' : server.mdnsName ?? server.hostname,
        profile: profile ?? '—',
        running: running,
        site: [...siteLines, pier],
        languages: languages,
        links: links,
        versions: versions,
        version: version,
      );
    }
    return PanelLines(
      spacing: AraSpace.s8,
      lines: [
        setup,
        const PhoneLoose(child: SimpleSystemPanel(expand: true)),
        Column(
          children: [
            _ChangeRow(
              buttonKey: const Key('simple-rig-change-rig'),
              label: l10n.shellName,
              value: server == null ? '—' : server.mdnsName ?? server.hostname,
              change: l10n.shellChangeRig,
              onTap: () => _changeRigOrProfile(ref, onClose, rig: true),
            ),
            _ChangeRow(
              buttonKey: const Key('simple-rig-change-profile'),
              label: l10n.shellProfile,
              value: profile ?? '—',
              change: l10n.shellChangeProfile,
              onTap: () => _changeRigOrProfile(ref, onClose, rig: false),
            ),
          ],
        ),
        if (running)
          Text(
            l10n.shellPlanRunning,
            style: AraText.caption.copyWith(color: AraColors.accentBusy),
          ),
        // The telescope and the site: set once, kept in the profile (plate
        // solving, framing and the night's times use them).
        _RigBreak(key: opticsKey),
        ...optics,
        ...siteLines,
        const Divider(height: AraSpace.s16),
        pier,
        languages,
        const Divider(height: AraSpace.s16),
        SimpleStorageBlock(reveal: revealStorage),
        const Divider(height: AraSpace.s16),
        const SimpleLogsBlock(),
        ...links,
        const Divider(height: AraSpace.s16),
        versions,
      ],
    );
  }

  /// Sideways a row each, what it holds opening in place under it.
  Widget _sideways(
    BuildContext context,
    WidgetRef ref, {
    required Widget setup,
    required String name,
    required String profile,
    required bool running,
    required List<Widget> site,
    required Widget languages,
    required List<Widget> links,
    required Widget versions,
    required String? version,
  }) {
    final l10n = context.l10n;
    final at = ref.watch(siteSettingsProvider).value;
    final space = ref.watch(storageSpaceProvider).value?.freeBytes;
    final language = appLanguages
        .where((l) => l.$2 == ref.watch(appLocaleProvider))
        .firstOrNull;
    String degrees(double v) => '${v.toStringAsFixed(1).replaceFirst('-', '−')}°';
    Widget row(String id, String label, String? value, List<Widget> inside) =>
        _InPlaceRow(
          id: id,
          label: label,
          value: value,
          open: openRow == id,
          onTap: () => onRow?.call(id),
          children: inside,
        );
    return PhoneLines(
      gap: AraSpace.s8,
      children: [
        setup,
        PhoneGroup(
          rows: [
            PhoneRow(
              key: const Key('simple-rig-change-rig'),
              label: l10n.shellName,
              value: name,
              onTap: () => _changeRigOrProfile(ref, onClose, rig: true),
            ),
            row(
              'site',
              l10n.settingsSiteTime,
              at == null
                  ? '—'
                  : at.latitudeDeg == 0 && at.longitudeDeg == 0
                  ? l10n.shellNotSet
                  : '${degrees(at.latitudeDeg)}, ${degrees(at.longitudeDeg)}',
              site,
            ),
            PhoneRow(
              key: const Key('simple-rig-change-profile'),
              label: l10n.shellProfile,
              value: profile,
              onTap: () => _changeRigOrProfile(ref, onClose, rig: false),
            ),
            if (running)
              PhoneNote(l10n.shellPlanRunning, color: AraColors.accentBusy),
            row(
              'storage',
              l10n.settingsStorageHealth,
              space == null ? '—' : simpleFree(l10n, space),
              [
                const SimpleSystemPanel(expand: true),
                SimpleStorageBlock(reveal: revealStorage),
              ],
            ),
            row(
              'language',
              l10n.shellLanguage,
              language?.$3 ?? l10n.shellLanguageSystem,
              [languages],
            ),
          ],
        ),
        PhoneGroup(
          rows: [
            row('logs', l10n.shellLogs, null, const [SimpleLogsBlock()]),
            for (final link in links) PhoneCell(child: link),
            row('versions', l10n.searchSettingVersions, version, [versions]),
          ],
        ),
        // The warning shows with the row closed too.
        if (openRow != 'versions')
          VersionMismatchWarning(
            serverVersion: ref.watch(daemonVersionsProvider).value?.daemonVersion,
          ),
      ],
    );
  }
}

/// A row of a sideways panel whose settings open under it, in its card.
class _InPlaceRow extends StatefulWidget {
  const _InPlaceRow({
    required this.id,
    required this.label,
    this.value,
    required this.open,
    required this.onTap,
    required this.children,
  });

  final String id;
  final String label;
  final String? value;
  final bool open;
  final VoidCallback onTap;
  final List<Widget> children;

  @override
  State<_InPlaceRow> createState() => _InPlaceRowState();
}

class _InPlaceRowState extends State<_InPlaceRow> {
  @override
  void didUpdateWidget(_InPlaceRow old) {
    super.didUpdateWidget(old);
    if (!widget.open || old.open) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          context,
          duration: reduceMotionOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => PhoneLines(
    children: [
      Semantics(
        expanded: widget.open,
        child: PhoneRow(
          key: Key('simple-rig-row-${widget.id}'),
          label: widget.label,
          chevron: false,
          onTap: widget.onTap,
          trailing: Padding(
            padding: const EdgeInsets.only(right: AraSpace.s8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AraSpace.s12,
              children: [
                if (widget.value case final value?)
                  Flexible(
                    child: Text(
                      value,
                      textAlign: TextAlign.right,
                      style: kPhoneText.copyWith(
                        color: AraColors.textSecondary,
                      ),
                    ),
                  ),
                Icon(
                  widget.open ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                  color: AraColors.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
      if (widget.open)
        for (final child in widget.children)
          PhoneCell(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: child,
          ),
    ],
  );
}

/// The rule over the Rig page's telescope, which the page scrolls to; on an
/// upright phone the gap between two groups stands there.
class _RigBreak extends PhoneLoose {
  const _RigBreak({super.key})
    : super(child: const Divider(height: AraSpace.s16));

  @override
  Widget build(BuildContext context) => PhoneLook.of(context)
      ? const SizedBox(height: 1, width: double.infinity)
      : child;
}

/// Opens the full UI's own page of [panel] ('eq.rotator') over Simple Mode:
/// what a device's window links to for its rare controls (ADR 0027).
void openSimpleSettingsPage(BuildContext context, String panel) => context
    .findAncestorStateOfType<_SimpleShellState>()
    ?._openFullPage(panel);

/// Settings over Simple Mode, closed with Back. Turning Simple Mode off in
/// it closes it onto the full UI.
class _SettingsPage extends ConsumerWidget {
  const _SettingsPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(simpleModeActiveProvider, (_, on) {
      // Switch look closed this page itself, and it is on its way out: another
      // pop would take the app's first page.
      if (!on && (ModalRoute.of(context)?.isActive ?? false)) {
        Navigator.of(context).pop();
      }
    });
    return Scaffold(
      appBar: pageBar(
        context,
        title: context.l10n.settingsAll,
        AppBar(title: Text(context.l10n.settingsAll)),
      ),
      // Clear of the notch of a phone held sideways.
      body: const SafeArea(top: false, bottom: false, child: SettingsShell()),
    );
  }
}

/// A value the rig keeps, set by wheels: tap it and one wheel per digit
/// (and a hemisphere for a coordinate) opens under it; a wheel at rest sets
/// it. A second tap closes them.
class _RigWheelRow extends StatefulWidget {
  const _RigWheelRow._({
    required this.id,
    required this.label,
    required this.text,
    required this.columns,
    required this.initial,
    required this.unit,
    required this.read,
    required this.onSet,
    this.dotAfter,
  });

  /// Whole millimetres: [digits] wheels, or with none one wheel over
  /// [_kApertureMm] (an unset value starts at 80).
  factory _RigWheelRow.millimetres(
    AppLocalizations l10n, {
    required String id,
    required String label,
    required int? digits,
    required double value,
    required ValueChanged<double> onSet,
  }) {
    final text = value > 0 ? '${value.round()} mm' : l10n.shellNotSet;
    if (digits == null) {
      final (lo, hi) = _kApertureMm;
      final v = value > 0 ? value.round().clamp(lo, hi) : 80;
      return _RigWheelRow._(
        id: id,
        label: label,
        text: text,
        columns: [
          [for (var mm = lo; mm <= hi; mm++) '$mm'],
        ],
        initial: [v - lo],
        unit: 'mm',
        read: (w) => (lo + w.single).toDouble(),
        onSet: onSet,
      );
    }
    return _RigWheelRow._(
      id: id,
      label: label,
      text: text,
      columns: List.filled(digits, _kDigits),
      initial: _digitsOf(value.round(), digits),
      unit: 'mm',
      read: (w) => int.parse(w.join()).toDouble(),
      onSet: onSet,
    );
  }

  /// A small refractor to a big Dobsonian.
  static const _kApertureMm = (10, 600);

  /// Latitude or longitude: hemisphere, degrees, four decimals (about 11 m).
  factory _RigWheelRow.coordinate(
    AppLocalizations l10n, {
    required String id,
    required String label,
    required double value,
    required ValueChanged<double> onSet,
  }) {
    final lat = id == 'lat';
    final hemi = lat
        ? [l10n.shellHemiNorth, l10n.shellHemiSouth]
        : [l10n.shellHemiEast, l10n.shellHemiWest];
    final degDigits = lat ? 2 : 3;
    final deg = value.abs().floor();
    final frac = ((value.abs() - deg) * 10000).round().clamp(0, 9999);
    return _RigWheelRow._(
      id: id,
      label: label,
      text:
          '${value.abs().toStringAsFixed(4)}° ${value < 0 ? hemi[1] : hemi[0]}',
      columns: [hemi, ...List.filled(degDigits + 4, _kDigits)],
      initial: [
        value < 0 ? 1 : 0,
        ..._digitsOf(deg, degDigits),
        ..._digitsOf(frac, 4),
      ],
      unit: '°',
      dotAfter: degDigits,
      read: (w) {
        final v = math.min(
          int.parse(w.sublist(1, 1 + degDigits).join()) +
              int.parse(w.sublist(1 + degDigits).join()) / 10000,
          lat ? 90.0 : 180.0,
        );
        return w[0] == 1 ? -v : v;
      },
      onSet: onSet,
    );
  }

  static const _kDigits = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'];

  static List<int> _digitsOf(int v, int n) => [
    for (final c
        in v
            .clamp(0, math.pow(10, n).toInt() - 1)
            .toString()
            .padLeft(n, '0')
            .split(''))
      int.parse(c),
  ];

  final String id;
  final String label;
  final String text;
  final List<List<String>> columns;
  final List<int> initial;
  final String unit;

  /// The wheels' column that a '.' follows.
  final int? dotAfter;
  final double Function(List<int> wheels) read;
  final ValueChanged<double> onSet;

  @override
  State<_RigWheelRow> createState() => _RigWheelRowState();
}

class _RigWheelRowState extends State<_RigWheelRow> {
  bool _open = false;
  List<FixedExtentScrollController> _wheels = const [];

  void _toggle() => setState(() {
    _open = !_open;
    for (final w in _wheels) {
      w.dispose();
    }
    _wheels = _open
        ? [
            for (final i in widget.initial)
              FixedExtentScrollController(initialItem: i),
          ]
        : const [];
  });

  @override
  void dispose() {
    for (final w in _wheels) {
      w.dispose();
    }
    super.dispose();
  }

  // iOS's own picker: the value under the band magnified, the wheels of a
  // group sharing one band like the Clock app's timer. [k] is the user's
  // text size, so a digit keeps its slot (WCAG 1.4.4).
  Widget _wheel(
    int i,
    double k, {
    required bool first,
    required bool last,
  }) => SizedBox(
    // A digit's wheel, or wide enough for "600".
    width: (widget.columns[i].length > 10 ? 72 : 36) * k,
    height: 160 * k,
    child: Semantics(
      label: context.l10n.shellWheelSemantics(
        widget.label,
        i + 1,
        widget.columns.length,
      ),
      child: SimpleWheelKeys(
        debugLabel: 'simple-rig-${widget.id}-wheel-$i',
        onStep: SimpleWheelKeys.stepper(_wheels[i], widget.columns[i].length),
        child: CupertinoPicker(
          key: Key('simple-rig-${widget.id}-wheel-$i'),
          scrollController: _wheels[i],
          itemExtent: 36 * k,
          useMagnifier: true,
          magnification: 1.2,
          selectionOverlay: CupertinoPickerDefaultSelectionOverlay(
            capStartEdge: first,
            capEndEdge: last,
          ),
          onSelectedItemChanged: (_) {},
          children: [
            for (final o in widget.columns[i])
              Center(child: Text(o, style: kSimpleText.copyWith(fontSize: 20))),
          ],
        ),
      ),
    ),
  );

  /// Wheels [from] up to [to] on one band, then [tail].
  Widget _group(int from, int to, double k, List<Widget> tail) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = from; i < to; i++)
        _wheel(i, k, first: i == from, last: i == to - 1),
      ...tail,
    ],
  );

  @override
  Widget build(BuildContext context) {
    final k = MediaQuery.textScalerOf(context).scale(20) / 20;
    final n = widget.columns.length;
    final dot = widget.dotAfter;
    final unit = Text(widget.unit, style: AraText.caption);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            spacing: AraSpace.s12,
            children: [
              Expanded(child: Text(widget.label, style: kSimpleText)),
              TextButton(
                key: Key('simple-rig-${widget.id}'),
                style: TextButton.styleFrom(
                  backgroundColor: AraColors.tileFill,
                  minimumSize: const Size(kSimpleRigControlWidth, 44),
                  side: _open
                      ? const BorderSide(color: AraColors.selectionBg, width: 2)
                      : null,
                ),
                onPressed: _toggle,
                child: Text(widget.text, style: kSimpleText),
              ),
            ],
          ),
        ),
        if (_open)
          // Set when a wheel comes to rest, not on every digit it passes.
          NotificationListener<ScrollEndNotification>(
            onNotification: (_) {
              final v = widget.read([for (final w in _wheels) w.selectedItem]);
              widget.onSet(v);
              return false;
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AraSpace.s4),
              // A coordinate's decimals drop under its degrees when one line
              // won't fit (a narrow window, large text).
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                runSpacing: AraSpace.s4,
                children: dot == null
                    ? [
                        _group(0, n, k, [unit]),
                      ]
                    : [
                        _group(0, dot + 1, k, [
                          Text('.', style: kSimpleText.copyWith(fontSize: 20)),
                        ]),
                        _group(dot + 1, n, k, [unit]),
                      ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A whole number stepped with − and +: a tap is one, a hold runs (1, then
/// 10, then 50 at a time) and sets it on release.
class _RigStepper extends StatefulWidget {
  const _RigStepper({
    required this.id,
    required this.label,
    required this.unit,
    required this.value,
    required this.onSet,
  });

  final String id;
  final String label;
  final String unit;
  final double value;
  final ValueChanged<double> onSet;

  @override
  State<_RigStepper> createState() => _RigStepperState();
}

class _RigStepperState extends State<_RigStepper> {
  double? _held;
  Timer? _run;
  int _steps = 0;

  void _bump(int dir) => setState(() {
    final by = _steps > 25 ? 50 : (_steps > 10 ? 10 : 1);
    _held = (_held ?? widget.value) + dir * by;
    _steps++;
  });

  void _start(int dir) {
    _run?.cancel();
    _steps = 0;
    _bump(dir);
    _run = Timer.periodic(const Duration(milliseconds: 100), (_) => _bump(dir));
  }

  void _end() {
    _run?.cancel();
    final v = _held;
    setState(() => _held = null);
    if (v != null) widget.onSet(v);
  }

  /// The system took the finger mid-hold: stop and set nothing.
  void _cancel() {
    _run?.cancel();
    _run = null;
    if (_held != null) setState(() => _held = null);
  }

  @override
  void dispose() {
    _run?.cancel();
    super.dispose();
  }

  Widget _button(int dir) => GestureDetector(
    onLongPressStart: (_) => _start(dir),
    onLongPressEnd: (_) => _end(),
    onLongPressCancel: _cancel,
    // No tooltip: its own long press would take the hold.
    child: IconButton(
      key: Key('simple-rig-${widget.id}-${dir > 0 ? 'up' : 'down'}'),
      onPressed: () => widget.onSet(widget.value + dir),
      icon: Icon(
        dir > 0 ? Icons.add : Icons.remove,
        semanticLabel: dir > 0
            ? context.l10n.shellRaise
            : context.l10n.shellLower,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: Row(
      spacing: AraSpace.s12,
      children: [
        Expanded(child: Text(widget.label, style: kSimpleText)),
        // The wheels' width, so every Rig value lines up (user, 2026-11-04).
        Container(
          key: Key('simple-rig-${widget.id}'),
          width: kSimpleRigControlWidth,
          decoration: BoxDecoration(
            color: AraColors.tileFill,
            borderRadius: BorderRadius.circular(AraRadius.container),
          ),
          child: Row(
            children: [
              _button(-1),
              Expanded(
                child: Text(
                  '${(_held ?? widget.value).round()} ${widget.unit}',
                  style: kSimpleText,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                ),
              ),
              _button(1),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Where a device window and the Ara sheet start: one inset right of the left
/// rail, or at the left inset when the window can't fit beside it.
double _topLeftOverlayLeft(BuildContext context) {
  final scale = simpleRailScale(context);
  final rail = kSimpleRailWidth * scale;
  final fits =
      MediaQuery.sizeOf(context).width >=
      kSimpleDeviceWindowWidth * scale + rail + kSimpleInset * 3;
  return fits ? kSimpleInset * 2 + rail : kSimpleInset;
}

/// Back to the launch screens for another rig or profile: Settings › Rig and
/// the Ara sheet do the same thing.
void _changeRigOrProfile(
  WidgetRef ref,
  VoidCallback onClose, {
  required bool rig,
}) {
  onClose();
  ref.read(offlineModeProvider.notifier).exit();
  ref.read(profileGatePassedProvider.notifier).reset();
  // Changing rig starts at the rig list; changing profile stays on this
  // rig and opens its profile box.
  if (rig) ref.read(serverChooserRequestedProvider.notifier).request();
}

/// A fact with its change button on the same line: Rig and Profile.
class _ChangeRow extends StatelessWidget {
  const _ChangeRow({
    required this.buttonKey,
    required this.label,
    required this.value,
    required this.change,
    required this.onTap,
    this.wrapValue = false,
    this.linePlace = CrossAxisAlignment.center,
  });

  final Key buttonKey;
  final String label;
  final String value;

  /// What a screen reader hears for the button.
  final String change;
  final VoidCallback onTap;

  /// The Ara sheet wraps a long name; Settings cuts it to one line.
  final bool wrapValue;

  /// Where the line sits in the 44 pt target. The Ara sheet puts two rows'
  /// lines together and spends each target's height away from the other.
  final CrossAxisAlignment linePlace;

  @override
  Widget build(BuildContext context) => Row(
    spacing: AraSpace.s12,
    crossAxisAlignment: linePlace,
    children: [
      Text(label, style: kSimpleText),
      Expanded(
        child: Text(
          value,
          style: kSimpleText,
          textAlign: TextAlign.right,
          overflow: wrapValue ? null : TextOverflow.ellipsis,
        ),
      ),
      // A plain blue "Change"; a screen reader hears what it changes.
      TextButton(
        key: buttonKey,
        // A foreground builder turns clipping on, which cuts the tint's corners.
        clipBehavior: Clip.none,
        style: _linkStyle(
          alignment: switch (linePlace) {
            CrossAxisAlignment.end => Alignment.bottomCenter,
            CrossAxisAlignment.start => Alignment.topCenter,
            _ => Alignment.center,
          },
        ),
        onPressed: onTap,
        child: Text(
          context.l10n.shellChange,
          semanticsLabel: change,
          style: const TextStyle(fontSize: 14),
        ),
      ),
    ],
  );
}

/// A blue text link with Simple Mode's 44 pt target (user, 2026-11-03). Its
/// hover, focus and press tint fits the word: a target that reaches away from
/// its line must not light up the empty space.
ButtonStyle _linkStyle({Alignment alignment = Alignment.center}) {
  final tint = AraColors.linkText.withValues(alpha: 0.16);
  return TextButton.styleFrom(
    minimumSize: const Size(0, 44),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    alignment: alignment,
    overlayColor: Colors.transparent,
    foregroundBuilder: (context, states, child) {
      final lit =
          states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused) ||
          states.contains(WidgetState.pressed);
      return Stack(
        clipBehavior: Clip.none,
        children: [
          // Past the word's line height, without moving the word off its row.
          Positioned(
            left: 0,
            right: 0,
            top: -2,
            bottom: -2,
            child: DecoratedBox(
              key: const Key('simple-link-highlight'),
              decoration: BoxDecoration(
                color: lit ? tint : null,
                borderRadius: BorderRadius.circular(AraRadius.card),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AraSpace.s8),
            child: child,
          ),
        ],
      );
    },
  );
}

/// The OpenAstro Ara sheet under the mark (#1602): the versions a support
/// question starts with, then which rig and profile this is. Settings stays
/// on the gear.
class _AraSheet extends ConsumerWidget {
  const _AraSheet({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final rig = ref.watch(daemonVersionsProvider).value;
    final server = ref.watch(activeServerProvider);
    final profiles = ref.watch(profileManagementProvider).value;
    final profile = profiles?.profiles
        .where((p) => p.id == profiles.activeId)
        .firstOrNull
        ?.name;
    // As wide as its text, up to 420 px; past that the table shrinks the
    // value column to its longest word and the text wraps.
    final room =
        MediaQuery.sizeOf(context).width -
        _topLeftOverlayLeft(context) -
        kSimpleInset;
    // #1778: an upright phone gives the sheet the screen's width, as Settings.
    final upright = simpleUpright(context, ref);
    final maxWidth = upright ? room : math.min(420.0, room);
    final running = ref.watch(
      sequenceRunStateProvider.select((s) => s.value?.state?.isActive ?? false),
    );
    final version = ref.watch(appDisplayVersionProvider).value;
    return ConstrainedBox(
      key: const Key('simple-ara-sheet'),
      // minWidth stays <= maxWidth in a window narrower than 312 px.
      constraints: BoxConstraints(
        minWidth: upright ? maxWidth : math.min(280.0, maxWidth),
        maxWidth: maxWidth,
      ),
      child: IntrinsicWidth(
        child: SimplePanel(
        // The top and bottom 44 pt targets fill most of the usual inset.
        padding: const EdgeInsets.fromLTRB(
          AraSpace.s16,
          AraSpace.s4,
          AraSpace.s16,
          0,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SimpleVersions(
              title: kAppName,
              titleAction: TextButton(
                key: const Key('simple-ara-licenses'),
                // A foreground builder turns clipping on, which cuts the tint's corners.
                clipBehavior: Clip.none,
                style: _linkStyle(),
                onPressed: () {
                  showAppLicenses(context, version);
                  onClose();
                },
                child: Text(
                  l10n.shellLicenses,
                  semanticsLabel: l10n.shellOpenSourceLicenses,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              rows: [
                (l10n.shellThisApp, version ?? '—'),
                (l10n.shellAraServer, rig?.daemonVersion ?? '—'),
                if (rig?.guiderVersion != null)
                  (l10n.deviceGuider, rig!.guiderVersion!),
              ],
            ),
            // #2093: a server from another release line. Wraps to the sheet's
            // width rather than widening it.
            _NoIntrinsicWidth(
              child: VersionMismatchWarning(serverVersion: rig?.daemonVersion),
            ),
            // Half of the version table's 4 px line gap on each side.
            Padding(
              padding: const EdgeInsets.only(bottom: AraSpace.s4 / 2),
              child: _ChangeRow(
                buttonKey: const Key('simple-ara-change-rig'),
                label: l10n.shellSectionRig,
                value: server == null
                    ? '—'
                    : server.mdnsName ?? server.hostname,
                change: l10n.shellChangeRig,
                wrapValue: true,
                linePlace: CrossAxisAlignment.end,
                onTap: () => _changeRigOrProfile(ref, onClose, rig: true),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: AraSpace.s4 / 2),
              child: _ChangeRow(
                buttonKey: const Key('simple-ara-change-profile'),
                label: l10n.shellProfile,
                value: profile ?? '—',
                change: l10n.shellChangeProfile,
                wrapValue: true,
                linePlace: CrossAxisAlignment.start,
                onTap: () => _changeRigOrProfile(ref, onClose, rig: false),
              ),
            ),
            if (running)
              Padding(
                padding: const EdgeInsets.only(bottom: AraSpace.s16),
                // Wraps to the sheet's width rather than widening it (user,
                // 2026-11-11).
                child: _NoIntrinsicWidth(
                  child: Text(
                    l10n.shellPlanRunning,
                    style: AraText.caption.copyWith(color: AraColors.accentBusy),
                  ),
                ),
              ),
          ],
        ),
      ),
      ),
    );
  }
}

/// Lays its child out at the width it is given, but asks for none when an
/// [IntrinsicWidth] above sizes itself: a long line wraps to its siblings'
/// width instead of setting it.
class _NoIntrinsicWidth extends SingleChildRenderObjectWidget {
  const _NoIntrinsicWidth({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderNoIntrinsicWidth();
}

class _RenderNoIntrinsicWidth extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;
}

/// The device's own name and its state's dot, on its sheet beside the type.
class _DeviceAbout extends ConsumerWidget {
  const _DeviceAbout(this.id);

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final EquipmentDeviceStatus? status = switch (id) {
      'eq.camera' => ref.watch(cameraStatusProvider).value,
      'eq.mount' => ref.watch(mountProvider).value,
      'eq.focuser' => ref.watch(focuserProvider).value,
      'eq.filterwheel' => ref.watch(filterWheelProvider).value,
      'eq.rotator' => ref.watch(rotatorProvider).value,
      'eq.flat' => ref.watch(flatPanelProvider).value,
      'eq.weather' => ref.watch(weatherProvider).value,
      'eq.safety' => ref.watch(safetyMonitorProvider).value,
      'eq.dome' => ref.watch(domeProvider).value,
      _ => null,
    };
    final (dot, name) = switch (id) {
      'eq.switch' => (
        StatusDot.of(
          switchChipLevel(
            ref.watch(switchListProvider),
            acting: ref.watch(switchActingProvider),
          ),
        ),
        '',
      ),
      'eq.guider' => (
        simpleGuiderDot(ref.watch(guiderStatusProvider).value?.connectionState),
        ref.watch(deviceDriverProvider('guidecamera')).value?.name ?? '',
      ),
      _ => (simpleDeviceDot(status), status?.name ?? ''),
    };
    // Sideways the banner has the dot, and the header has the room for what
    // the device does now.
    if (PhoneLook.sidewaysOf(context) && (status?.isConnected ?? true)) {
      return Text(simpleDeviceDoing(context, status) ?? name);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: AraSpace.s8,
      children: [
        Flexible(
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        dot,
      ],
    );
  }
}

/// [_AraSheet] on an upright phone: the versions, then the rig and the profile
/// with their Change.
class _AraPhoneSheet extends ConsumerWidget {
  const _AraPhoneSheet({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final rig = ref.watch(daemonVersionsProvider).value;
    final server = ref.watch(activeServerProvider);
    final profiles = ref.watch(profileManagementProvider).value;
    final profile = profiles?.profiles
        .where((p) => p.id == profiles.activeId)
        .firstOrNull
        ?.name;
    final running = ref.watch(
      sequenceRunStateProvider.select((s) => s.value?.state?.isActive ?? false),
    );
    final version = ref.watch(appDisplayVersionProvider).value;
    return PhoneSheet(
      key: const Key('simple-ara-sheet'),
      title: kAppName,
      onClose: onClose,
      child: PhoneSheetBody(
        children: [
          PhoneGroup(
            rows: [
              PhoneRow(label: l10n.shellThisApp, value: version ?? '—'),
              PhoneRow(
                label: l10n.shellAraServer,
                value: rig?.daemonVersion ?? '—',
              ),
              if (rig?.guiderVersion case final guider?)
                PhoneRow(label: l10n.deviceGuider, value: guider),
            ],
          ),
          VersionMismatchWarning(serverVersion: rig?.daemonVersion),
          PhoneGroup(
            rows: [
              PhoneRow(
                key: const Key('simple-ara-change-rig'),
                label: l10n.shellSectionRig,
                value: server == null ? '—' : server.mdnsName ?? server.hostname,
                onTap: () => _changeRigOrProfile(ref, onClose, rig: true),
              ),
              PhoneRow(
                key: const Key('simple-ara-change-profile'),
                label: l10n.shellProfile,
                value: profile ?? '—',
                onTap: () => _changeRigOrProfile(ref, onClose, rig: false),
              ),
              if (running)
                PhoneNote(l10n.shellPlanRunning, color: AraColors.accentBusy),
            ],
          ),
          PhoneGroup(
            rows: [
              PhoneRow(
                key: const Key('simple-ara-licenses'),
                label: l10n.shellOpenSourceLicenses,
                onTap: () {
                  showAppLicenses(context, version);
                  onClose();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
