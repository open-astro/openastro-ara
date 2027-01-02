/// Every feature of the app, with its way in for each look.
///
/// Ara is one app with two looks, Simple and Full (ADR 0027). Whoever adds or
/// changes a feature makes it work in both looks in the same pull request and
/// keeps its line here. `test/both_looks/` presses through every [Way] in the
/// real app, and fails when a screen, tab, panel, window, dialog or settings
/// page exists that no feature here [Feature.covers].
///
/// A feature is something a person would ask for by name ("where do I set the
/// alarm sound?"). A button inside a listed feature needs no line of its own,
/// as long as both looks have it.
library;

/// How one look reaches a feature: a [Way], [ByItself], a [Gap] or [Allowed].
sealed class Entry {
  const Entry();
}

/// What to press, in order, and what must then be on the screen.
///
/// [presses] and [shows] are written the same way:
///  * `Plan tonight`        a text, exactly as the app shows it in English
///  * `tip:Night mode`      a button, by the start of its tooltip
///  * `#simple-library`     a widget, by its key
///  * `section:focus`       a mode or a page of Simple, in the menu of its bar.
///                          The tests open that menu first, and also for
///                          `#simple-library` and `#simple-info`, which are in it
///  * `fold:#simple-run-options`  a line that opens the rest, which only one
///                          shape of Simple needs, upright or sideways: not
///                          pressed where what the way shows is there already
///  * `type:M 31`           types into the text field on the screen
///  * `sky:f-add`           a control drawn by the sky page itself, by its id
///                          in `assets/stellarium/index.html`
///
/// Full opens on its Sequence tab; Simple on its main screen.
class Way extends Entry {
  const Way(this.presses, {required this.shows});
  final List<String> presses;
  final String shows;
}

/// Opens without a press from the main screen, [when] something happens.
/// [provenBy] is the test file that makes it happen, [test] the whole name of
/// that test as it stands in the file, without its group. Read the test: it must
/// do what the feature's name says in this look.
class ByItself extends Entry {
  const ByItself(this.when, {required this.provenBy, required this.test});
  final String when;
  final String provenBy;
  final String test;
}

/// A known hole: this look does not have the feature yet. [why] says what it
/// has or does in its place.
///
/// This list only gets shorter: `scripts/check-feature-gaps.py` fails a pull
/// request that adds a gap.
class Gap extends Entry {
  const Gap(this.why);
  final String why;
}

/// One look goes without, on purpose. Only the maintainer allows this;
/// [decidedIn] is the issue, pull request or decision record that says so.
class Allowed extends Entry {
  const Allowed(this.why, {required this.decidedIn});
  final String why;
  final String decidedIn;
}

class Feature {
  const Feature(
    this.name, {
    required this.simple,
    Entry? phone,
    required this.full,
    this.covers = const [],
  }) : phone = phone ?? simple;

  final String name;
  final Entry simple;

  /// Simple on a phone. Simple has one layout for every device, so leave it out:
  /// it differs only where a phone goes without on purpose.
  final Entry phone;
  final Entry full;

  /// The widget classes (`SolvePanel`) and settings pages (`img.polar`) that
  /// belong to this feature.
  final List<String> covers;
}

/// Widget classes whose name looks like a page but which only hold others.
const pageHolders = {
  'AppShell',
  'SimpleShell',
  'SettingsShell',
  'OptionsTab',
  'SimplePanel',
  'PhoneSheet',
  'PhonePageSheet',
  '_GearPanel',
  'FitPane',
  'GenericPlaceholderPanel',
  '_StepTab',
  '_TabPage',
  '_SettingsSheet',
  '_SettingsPage',
};

/// A feature never just leaves this list. One that has another name now goes
/// here as old name: new name, and takes its gaps along.
const renamedFeatures = <String, String>{
  'Switch between Simple and Full': 'Switch between Simple and Standard',
  'STOP MOUNT banner, then resume, skip, end or verify position':
      'After a stop of the mount: resume, skip, end or verify position',
  'Extra logging': 'When something breaks',
};

/// One the app no longer has goes here as name: reason.
const removedFeatures = <String, String>{
  'Stats charts and export':
      'The maintainer chose the totals for both looks (ADR 0027).',
};

const features = <Feature>[
  // ---------------------------------------------------------- The whole app
  Feature(
    'Switch between Simple and Standard',
    simple: Way([], shows: '#switch-look'),
    phone: Allowed('A phone always shows Simple.', decidedIn: 'ADR 0027'),
    full: Way([], shows: '#switch-look'),
  ),
  Feature(
    'Come back to the same place after a switch',
    simple: ByItself(
      'you press Switch look',
      provenBy: 'test/both_looks/last_place_test.dart',
      test: 'a switch opens the matching place, and the way back leads home',
    ),
    phone: Allowed('A phone always shows Simple.', decidedIn: 'ADR 0027'),
    full: ByItself(
      'you press Switch look',
      provenBy: 'test/both_looks/last_place_test.dart',
      test: 'a switch opens the matching place, and the way back leads home',
    ),
  ),
  Feature(
    'Be asked before unsaved work is lost',
    simple: ByItself(
      'you leave a target you were editing',
      provenBy: 'test/screens/simple/simple_shell_test.dart',
      test: 'with a changed row, the tap asks first and the sheet stays; Keep editing keeps the edited rows',
    ),
    full: ByItself(
      'you leave Standard, or open another sequence, with unsaved changes',
      provenBy: 'test/both_looks/unsaved_work_test.dart',
      test: 'the other design asks about unsaved edits first',
    ),
  ),
  Feature(
    'Connect to a rig',
    simple: ByItself(
      'the app starts with no rig',
      provenBy: 'test/screens/first_run_screen_test.dart',
      test: 'a rig found is listed and waits for the user to pick it',
    ),
    full: ByItself(
      'the app starts with no rig',
      provenBy: 'test/screens/first_run_screen_test.dart',
      test: 'a rig found is listed and waits for the user to pick it',
    ),
    covers: ['FirstRunScreen', '_HandshakePanel'],
  ),
  Feature(
    'Set up a new SBC',
    simple: ByItself(
      'the app finds an SBC with no Ara Server where you pick a rig',
      provenBy: 'test/both_looks/new_sbc_test.dart',
      test: 'a new SBC is offered where you pick a rig, is set up, and becomes your rig',
    ),
    phone: ByItself(
      'the app finds an SBC with no Ara Server where you pick a rig',
      provenBy: 'test/both_looks/new_sbc_test.dart',
      test: 'a new SBC is offered where you pick a rig, is set up, and becomes your rig',
    ),
    full: ByItself(
      'the app finds an SBC with no Ara Server where you pick a rig',
      provenBy: 'test/both_looks/new_sbc_test.dart',
      test: 'a new SBC is offered where you pick a rig, is set up, and becomes your rig',
    ),
    covers: ['SetupBoxScreen'],
  ),
  Feature(
    'Pick a profile when the app starts',
    simple: ByItself(
      'the app starts',
      provenBy: 'test/screens/launch_profile_screen_test.dart',
      test: 'shows the active profile pre-selected with an Image button',
    ),
    full: ByItself(
      'the app starts',
      provenBy: 'test/screens/launch_profile_screen_test.dart',
      test: 'shows the active profile pre-selected with an Image button',
    ),
    covers: ['LaunchProfileScreen'],
  ),
  Feature(
    'Start with no rig in reach',
    simple: ByItself(
      'the last rig does not answer',
      provenBy: 'test/screens/offline_launch_screen_test.dart',
      test: 'cached profiles: pre-selects the active one; Plan seeds gear + passes the gate',
    ),
    full: ByItself(
      'the last rig does not answer',
      provenBy: 'test/screens/offline_launch_screen_test.dart',
      test: 'cached profiles: pre-selects the active one; Plan seeds gear + passes the gate',
    ),
    covers: ['OfflineLaunchScreen'],
  ),
  Feature(
    'Stay where you are when the rig link drops',
    simple: ByItself(
      'the link drops',
      provenBy: 'test/screens/simple/simple_rig_card_test.dart',
      test: '#1559: Reconnect on the session rig keeps the launch gate open',
    ),
    full: ByItself(
      'the link drops',
      provenBy: 'test/both_looks/rig_link_drop_test.dart',
      test: 'Standard keeps its page under the Connect card while the link is down, and the card goes when it is back',
    ),
  ),
  Feature(
    'See that the rig waits for a device after it started',
    simple: ByItself(
      'a device does not answer yet when the rig starts',
      provenBy: 'test/both_looks/waiting_device_test.dart',
      test: 'the app says that it waits for the mount, through every try, and then shows the mount',
    ),
    full: ByItself(
      'a device does not answer yet when the rig starts',
      provenBy: 'test/both_looks/waiting_device_test.dart',
      test: 'the app says that it waits for the mount, through every try, and then shows the mount',
    ),
  ),
  Feature(
    'Night mode (red screen)',
    simple: Way([], shows: 'tip:Night mode'),
    full: Way([], shows: 'tip:Night mode'),
  ),
  Feature(
    'App language',
    simple: Way([
      'tip:Settings',
      'fold:#simple-menu-nav-Rig',
      'fold:#simple-rig-row-language',
    ], shows: '#simple-menu-language-pt'),
    full: Way(['tip:Settings', 'Language / Idioma'], shows: '#app-language'),
    covers: ['app.language', 'AppLanguagePanel'],
  ),
  Feature(
    'Search the app',
    simple: Way(['tip:Search'], shows: '#simple-search-field'),
    full: Way(['tip:Search settings'], shows: 'Search settings and actions'),
    covers: ['SimpleSearchPanel', '_CommandPaletteDialog'],
  ),
  Feature(
    'Help and how to report a bug',
    simple: Way([
      'tip:Settings',
      'fold:#simple-menu-nav-Rig',
      '#simple-help',
    ], shows: 'Copy diagnostics'),
    full: Way(['tip:Help'], shows: 'Copy diagnostics'),
    covers: ['_HelpDialog'],
  ),
  Feature(
    'Bug report and the app log',
    simple: Way([
      'tip:Settings',
      'fold:#simple-menu-nav-Rig',
      'fold:#simple-rig-row-logs',
    ], shows: 'Send me a bug report'),
    full: Way([
      'tip:Settings',
      'Logs & bug report',
    ], shows: 'Send me a bug report'),
    covers: ['support.logs', 'SupportTab'],
  ),
  Feature(
    'Live server log and server restart',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Logs & bug report',
    ], shows: 'Restart now…'),
    full: Way(['tip:Settings', 'Logs & bug report'], shows: 'Restart now…'),
  ),
  Feature(
    'When something breaks',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'When something breaks',
    ], shows: 'Notify only (default)'),
    full: Way([
      'tip:Settings',
      'When something breaks',
    ], shows: 'Notify only (default)'),
    covers: ['safety.diagnostics', 'DiagnosticsModePanel'],
  ),
  Feature(
    'Software and updates',
    simple: Way(['tip:Settings', '#simple-software'], shows: '#software-versions'),
    full: Way(['tip:Settings', 'Software & updates'], shows: '#software-versions'),
    covers: ['app.updates', 'SoftwarePanel'],
  ),
  Feature(
    'Remote access through Tailscale',
    simple: Way(['tip:Settings', '#simple-remote'], shows: '#remote-page'),
    full: Way(['tip:Settings', 'Remote access'], shows: '#remote-page'),
    covers: ['app.remote', 'RemoteAccessPanel'],
  ),
  Feature(
    'Hear of a newer version of the app',
    simple: ByItself(
      'a newer version is out',
      provenBy: 'test/both_looks/newer_version_test.dart',
      test: 'a newer version is told once, with a link, and closed for good',
    ),
    full: ByItself(
      'a newer version is out',
      provenBy: 'test/both_looks/newer_version_test.dart',
      test: 'a newer version is told once, with a link, and closed for good',
    ),
  ),
  Feature(
    'Version and licences',
    simple: Way(['#simple-ara-mark'], shows: '#simple-ara-licenses'),
    full: Way(['tip:Settings', 'About'], shows: 'Open-source licenses'),
    covers: ['app.changelog', 'AboutPanel', '_AraPhoneSheet'],
  ),

  // ----------------------------------------------------------------- Safety
  Feature(
    'Emergency Stop',
    simple: Way([], shows: 'STOP'),
    full: Way([], shows: 'Emergency Stop'),
  ),
  Feature(
    "Shut down or restart the rig's computer",
    simple: Way(['tip:Shut down'], shows: '#shutdown-go'),
    full: Way(['tip:Shut down'], shows: '#shutdown-go'),
    covers: ['ShutdownWindow'],
  ),
  Feature(
    "End the night and keep the rig's computer on",
    simple: Way([
      'tip:Shut down',
      '#shutdown-instead-keepOn',
    ], shows: 'End the night'),
    full: Way([
      'tip:Shut down',
      '#shutdown-instead-keepOn',
    ], shows: 'End the night'),
  ),
  Feature(
    'Emergency Stop on the pages that cover the main screen',
    simple: ByItself(
      'you open one of them',
      provenBy: 'test/both_looks/stop_on_pages_test.dart',
      test: r'${look.title}: Emergency Stop on $page',
    ),
    full: ByItself(
      'you open one of them',
      provenBy: 'test/both_looks/stop_on_pages_test.dart',
      test: r'${look.title}: Emergency Stop on $page',
    ),
  ),
  Feature(
    'Safety alarm',
    simple: ByItself(
      'conditions turn unsafe',
      provenBy: 'test/screens/simple/simple_shell_test.dart',
      test: r'at $size: the safety alarm covers the whole screen, no dialog, a red circled "!"; Silence closes it',
    ),
    full: ByItself(
      'conditions turn unsafe',
      provenBy: 'test/widgets/safety_alarm_test.dart',
      test: 'Silence closes the alarm and nothing else',
    ),
  ),
  Feature(
    'Safety alarm for what happened while the app was closed or offline',
    simple: ByItself(
      'the app opens, comes back or gets its link again',
      provenBy: 'test/both_looks/alarm_after_a_gap_test.dart',
      test: r'${look.title}: a gap with no replay starts the alarm that was missed, and ends the one that is over',
    ),
    full: ByItself(
      'the app opens, comes back or gets its link again',
      provenBy: 'test/both_looks/alarm_after_a_gap_test.dart',
      test: r'${look.title}: a gap with no replay starts the alarm that was missed, and ends the one that is over',
    ),
  ),
  Feature(
    'Message for an Emergency Stop that was pressed while the app had no link',
    simple: ByItself(
      'the link to the rig comes back by itself after such a stop',
      provenBy: 'test/both_looks/missed_emergency_stop_test.dart',
      test: r'${look.title}: an Emergency Stop the app missed is a message with its time and no alarm, and a live one still rings',
    ),
    full: ByItself(
      'the link to the rig comes back by itself after such a stop',
      provenBy: 'test/both_looks/missed_emergency_stop_test.dart',
      test: r'${look.title}: an Emergency Stop the app missed is a message with its time and no alarm, and a live one still rings',
    ),
  ),
  Feature(
    'What happened on the rig while the app was away or offline',
    simple: ByItself(
      'the app opens, comes back or gets its link again',
      provenBy: 'test/both_looks/read_again_on_return_test.dart',
      test: r'${look.title}: a link that comes back with nothing sent again shows what a fresh start shows',
    ),
    full: ByItself(
      'the app opens, comes back or gets its link again',
      provenBy: 'test/both_looks/read_again_on_return_test.dart',
      test: r'${look.title}: a link that comes back with nothing sent again shows what a fresh start shows',
    ),
  ),
  Feature(
    'Countdown on any page before a meridian flip you have not confirmed yet',
    simple: ByItself(
      'such a flip is coming',
      provenBy: 'test/widgets/flip_alert_layer_test.dart',
      test: r'the flip alert covers a pushed page and counts down, in $look mode',
    ),
    full: ByItself(
      'such a flip is coming',
      provenBy: 'test/widgets/flip_alert_layer_test.dart',
      test: r'the flip alert covers a pushed page and counts down, in $look mode',
    ),
  ),
  Feature(
    'Stop run, Stop tracking and Park on that countdown',
    simple: ByItself(
      'such a flip is coming',
      provenBy: 'test/widgets/flip_alert_layer_test.dart',
      test: r'Stop run stops the run, then says the mount tracks and offers the mount, in $look mode',
    ),
    full: ByItself(
      'such a flip is coming',
      provenBy: 'test/widgets/flip_alert_layer_test.dart',
      test: r'Stop run stops the run, then says the mount tracks and offers the mount, in $look mode',
    ),
  ),
  Feature(
    'Silence the alarm from any page, also after the rig link drops',
    simple: ByItself(
      'conditions turn unsafe',
      provenBy: 'test/screens/simple/simple_shell_test.dart',
      test: 'the safety alarm shows over a screen pushed over Simple Mode (the Image Library, full Settings)',
    ),
    full: ByItself(
      'conditions turn unsafe',
      provenBy: 'test/both_looks/alarm_test.dart',
      test: 'Full: Silence works after the rig link dropped for 15 s',
    ),
  ),
  Feature(
    'Emergency Stop on the alarm itself',
    simple: ByItself(
      'conditions turn unsafe',
      provenBy: 'test/both_looks/alarm_test.dart',
      test: r'${look.title}: the alarm has an Emergency Stop of its own',
    ),
    full: ByItself(
      'conditions turn unsafe',
      provenBy: 'test/both_looks/alarm_test.dart',
      test: r'${look.title}: the alarm has an Emergency Stop of its own',
    ),
  ),
  Feature(
    'No alarm for an Emergency Stop you pressed yourself',
    simple: ByItself(
      'you press Emergency Stop on this device',
      provenBy: 'test/state/alarm/safety_alarm_state_test.dart',
      test: 'an Emergency Stop pressed on this device raises no alarm, the weather still does',
    ),
    full: ByItself(
      'you press Emergency Stop on this device',
      provenBy: 'test/state/alarm/safety_alarm_state_test.dart',
      test: 'an Emergency Stop pressed on this device raises no alarm, the weather still does',
    ),
  ),
  Feature(
    'Alarm sound, alarm delay and phone push alerts',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Notifications',
    ], shows: 'Alarm tone'),
    full: Way(['tip:Settings', 'Notifications'], shows: 'Alarm tone'),
    covers: ['session.notifications', 'SessionNotificationsPanel'],
  ),
  Feature(
    'What Ara does when it is unsafe, and the rules for an unattended night',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'When to stop',
    ], shows: 'On unsafe weather'),
    full: Way(['tip:Settings', 'When to stop'], shows: 'On unsafe weather'),
    covers: ['safety.policies', 'SafetyPoliciesPanel'],
  ),
  Feature(
    'Warnings and critical notices from the rig',
    simple: ByItself(
      'the rig posts one',
      provenBy: 'test/both_looks/rig_notices_test.dart',
      test: r"${look.title}: the rig's warnings and critical notices show, and × reads them",
    ),
    full: Way(['tip:Notifications'], shows: 'Notifications'),
  ),
  Feature(
    'List of past notices',
    simple: Way(['tip:Notifications'], shows: 'Notifications'),
    full: Way(['tip:Notifications'], shows: 'Notifications'),
    covers: ['_NotificationCenter'],
  ),
  Feature(
    'Why the mount stopped at the meridian limit',
    simple: ByItself(
      'the mount stops at the limit',
      provenBy: 'test/state/simple_mount_limit_state_test.dart',
      test: 'a meridian stop that paused the plan is an error pill and the run reason',
    ),
    full: ByItself(
      'the mount stops at the limit',
      provenBy: 'test/widgets/notifications/notification_center_test.dart',
      test: 'the list says why the mount stopped at the meridian limit',
    ),
  ),
  Feature(
    'Pop-up warnings for dew, the cooler, a failed device or calibration',
    simple: ByItself(
      'the rig reports the trouble',
      provenBy: 'test/screens/simple/simple_shell_test.dart',
      test: 'a cooler that does not respond shows one amber camera pill, and responding takes it away (#2076)',
    ),
    full: ByItself(
      'the rig reports the trouble',
      provenBy: 'test/widgets/rig_prompts_listener_test.dart',
      test: 'every kind has its sentence in one dialog, the waiting run first',
    ),
    covers: ['_RigPromptsDialog'],
  ),
  Feature(
    'Be told on any screen that the plan waits for you',
    simple: ByItself(
      'the plan waits',
      provenBy: 'test/screens/simple/simple_shell_test.dart',
      test: "a calibration run waiting for the lens cap asks in a pill with Resume; the Plan's own pause does not (#1563)",
    ),
    full: ByItself(
      'the plan waits',
      provenBy: 'test/both_looks/rig_prompts_test.dart',
      test: 'Full: a plan that waits asks on the Live tab, though another sequence is open',
    ),
  ),
  Feature(
    'Stop a mount that moves by itself with one tap, from every screen',
    simple: ByItself(
      'the mount moves',
      provenBy: 'test/both_looks/stop_from_every_screen_test.dart',
      test: r'Simple on $shape: over $screen, a mount that moves has a Stop mount that works with one tap',
    ),
    full: ByItself(
      'the mount moves',
      provenBy: 'test/both_looks/stop_from_every_screen_test.dart',
      test: 'Standard: a mount that moves has its Stop Mount button, and no second one',
    ),
  ),
  Feature(
    'After a stop of the mount: resume, skip, end or verify position',
    simple: ByItself(
      'a stop pauses the plan',
      provenBy: 'test/screens/simple/simple_plan_panel_test.dart',
      test: 'after a mount stop, Verify position shows where the mount points and moves nothing',
    ),
    full: ByItself(
      'a stop pauses the plan',
      provenBy: 'test/widgets/stop_mount_overlay_test.dart',
      test: 'slew_aborted closes the overlay and opens the modal',
    ),
    covers: ['_MountStoppedDialog'],
  ),
  Feature(
    'A question before gear moves while a plan runs',
    simple: ByItself(
      'a plan runs and you press Park, Turn or a light',
      provenBy: 'test/screens/simple/simple_rotator_window_test.dart',
      test: 'while a plan runs, Rotate asks first, in the window',
    ),
    full: ByItself(
      'a plan runs and you press Park, Home, Slew, Move or a light',
      provenBy: 'test/both_looks/gear_question_test.dart',
      test: r'Full: the dome asks first during a plan: $button',
    ),
  ),
  Feature(
    'Another device wants control',
    simple: ByItself(
      'a second device asks',
      provenBy: 'test/widgets/connection_policy_listener_test.dart',
      test: 'a takeover request is a question pill and Allow answers allow',
    ),
    full: ByItself(
      'a second device asks',
      provenBy: 'test/widgets/connection_policy_listener_test.dart',
      test: 'connection.request shows the takeover modal; Allow answers allow',
    ),
    covers: ['_TakeoverRequestDialog'],
  ),
  Feature(
    'Before you sleep check',
    simple: Way([
      'tip:Settings',
      'fold:#simple-menu-nav-Rig',
      '#simple-pre-sleep',
    ], shows: '#pre-sleep-refresh'),
    full: Way(['Checklist', 'Before you sleep'], shows: 'Refresh'),
    covers: ['_PreSleepPane', 'PreflightChecklistDialog'],
  ),

  // --------------------------------------------------- Rig, profile, set-up
  Feature(
    'Switch rig',
    simple: Way([
      'tip:Settings',
      'fold:#simple-menu-nav-Rig',
    ], shows: '#simple-rig-change-rig'),
    full: Way(['Launchpad'], shows: 'Back to the launchpad?'),
  ),
  Feature(
    'Switch, add or import a profile',
    simple: Way([
      'tip:Settings',
      'fold:#simple-menu-nav-Rig',
    ], shows: '#simple-rig-change-profile'),
    full: Way([
      'tip:Settings',
      'Active profile',
      'Manage profiles…',
    ], shows: 'Add profile'),
    covers: [
      'profile.active',
      'ProfileActivePanel',
      'ProfileManagementScreen',
      'DeleteProfileDialog',
      '_ProfileListView',
    ],
  ),
  Feature(
    'Rename or export a profile',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Active profile',
      'Manage profiles…',
      'tip:Show menu',
    ], shows: 'Rename'),
    full: Way([
      'tip:Settings',
      'Active profile',
      'Manage profiles…',
      'tip:Show menu',
    ], shows: 'Rename'),
  ),
  Feature(
    'Edit a saved profile',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Active profile',
      'Manage profiles…',
      'tip:Edit ',
    ], shows: 'Save changes'),
    full: Way([
      'tip:Settings',
      'Active profile',
      'Manage profiles…',
      'tip:Edit ',
    ], shows: 'Save changes'),
  ),
  Feature(
    'Guided set-up of a rig',
    simple: ByItself(
      'you add a profile on the start screen',
      provenBy: 'test/screens/launch_profile_screen_test.dart',
      test: 'no profiles: dropdown + Image hidden, Add / Import remain',
    ),
    full: Way(['Run profile wizard'], shows: 'Stage 1 — Welcome'),
    covers: [
      'profile.wizard',
      'ProfileWizardPanel',
      'WizardShell',
      'DiscoverySheet',
      'WizardDoneView',
    ],
  ),
  Feature(
    'What a new rig still needs before its first night',
    simple: ByItself(
      'the rig has something missing',
      provenBy: 'test/screens/simple/simple_shell_test.dart',
      test: 'gaps and not dismissed: the sheet opens by itself, with the rails and Stop still up',
    ),
    full: ByItself(
      'the rig has something missing',
      provenBy: 'test/widgets/rig_setup_window_test.dart',
      test: 'Standard: the Rig setup window opens by itself while something is missing, and a fix opens its page',
    ),
    covers: ['RigSetupWindow'],
  ),
  Feature(
    'Telescope and camera numbers',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Optics',
    ], shows: '#simple-rig-focal'),
    full: Way(['tip:Settings', 'Optics (FOV)'], shows: 'Focal length (mm)'),
    covers: ['img.optics', 'OpticsPanel'],
  ),
  Feature(
    'Where you observe',
    simple: Way([
      'tip:Settings',
      'fold:#simple-menu-nav-Rig',
      'fold:#simple-rig-row-site',
    ], shows: '#simple-rig-lat'),
    full: Way([
      'tip:Settings',
      'Where you observe',
    ], shows: '#site_fill_from_gps'),
    covers: ['safety.site', 'SafetySitePanel'],
  ),
  Feature(
    'Site details: horizon, time zone, sky brightness, the rig clock',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Where you observe',
    ], shows: 'Horizon'),
    full: Way(['tip:Settings', 'Where you observe'], shows: 'Horizon'),
    covers: ['_TimeSyncManualDialog'],
  ),
  Feature(
    'Camera and capture defaults',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'fold:Defaults',
    ], shows: 'Default exposure (s)'),
    full: Way(['tip:Settings'], shows: 'Default exposure (s)'),
    covers: ['img.defaults', 'ImagingDefaultsPanel'],
  ),
  Feature(
    'Camera electronics values',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Camera electronics',
    ], shows: 'Read noise (e⁻ RMS)'),
    full: Way([
      'tip:Settings',
      'Camera electronics',
    ], shows: 'Read noise (e⁻ RMS)'),
    covers: ['img.electronics', 'CameraElectronicsPanel'],
  ),
  Feature(
    'Settle time after a slew, rotator limits and the AlpacaBridge address',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Rig limits & bridge',
    ], shows: 'Settle time after a slew (s)'),
    full: Way([
      'tip:Settings',
      'Rig limits & bridge',
    ], shows: 'Settle time after a slew (s)'),
    covers: ['profile.rig', 'ProfileRigPanel'],
  ),
  Feature(
    'Plate-solving settings',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Plate Solving',
    ], shows: 'Solving parameters'),
    full: Way(['tip:Settings', 'Plate Solving'], shows: 'Solving parameters'),
    covers: ['img.platesolve', 'ImagingPlateSolvePanel'],
  ),
  Feature(
    'Exposure guard for a rig without a guider',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Unguided',
    ], shows: 'Unguided exposure guard'),
    full: Way(['tip:Settings', 'Unguided'], shows: 'Unguided exposure guard'),
    covers: ['img.unguided', 'ImagingUnguidedPanel'],
  ),
  Feature(
    'Sky catalogue downloads',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Sky data',
    ], shows: 'Data Manager'),
    full: Way(['tip:Settings', 'Sky data'], shows: 'Data Manager'),
    covers: ['sky.data', 'SkyDataPanel', 'DataManagerModal', 'DataManagerView'],
  ),

  // ---------------------------------------------------------------- Storage
  Feature(
    'Choose the drive for frames, check it and eject it',
    simple: Way([
      'tip:Settings',
      'fold:#simple-menu-nav-Rig',
      'fold:#simple-rig-row-storage',
    ], shows: '#simple-storage-choose'),
    full: Way(['tip:Settings', 'Storage'], shows: 'Change…'),
    covers: ['session.storage', 'StoragePanel', 'StorageDriveChooser'],
  ),
  Feature(
    'Storage extras: copy, backup, folders, low-space limits',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Storage',
    ], shows: 'Warn below (GB free)'),
    full: Way(['tip:Settings', 'Storage'], shows: 'Warn below (GB free)'),
    covers: [
      '_CopyDialog',
      'BackupRestoreModal',
      '_RestoreDialog',
      '_ServerFolderPickerDialog',
      '_NewFolderNameDialog',
    ],
  ),
  Feature(
    'File names and file headers',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Files & headers',
    ], shows: 'Observer'),
    full: Way(['tip:Settings', 'Files & headers'], shows: 'Observer'),
    covers: ['session.filenames', 'SessionFilenamesPanel', '_ReferenceDialog'],
  ),

  // ---------------------------------------------------------------- Devices
  Feature(
    'Connect and disconnect a device',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Devices',
    ], shows: '#simple-gear-camera-disconnect'),
    full: Way(['tip:Camera'], shows: 'tip:Disconnect'),
    covers: [
      '_AddGearPanel',
      'AlpacaDeviceChooser',
      'AlpacaBridgeSetupPanel',
      'AlpacaBridgeDriverForm',
      '_ConnectPane',
    ],
  ),
  Feature(
    'Cancel a stuck connection, forget a device, connect it at start',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Devices',
      '#simple-gear-camera-more',
    ], shows: 'Connect at start'),
    full: Way(['tip:Camera'], shows: 'Auto-connect on boot'),
  ),
  Feature(
    'Driver, firmware and serial number of a device',
    simple: Way(['tip:Settings', '#simple-menu-nav-Camera'], shows: 'Driver'),
    full: Way(['tip:Camera'], shows: 'Driver'),
  ),
  Feature(
    'Camera cooler',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Camera',
    ], shows: '#simple-camera-cooler-switch'),
    full: Way(['tip:Camera'], shows: 'Target temperature (°C)'),
    covers: ['eq.camera', 'EquipmentCameraPanel', 'SimpleCameraWindow'],
  ),
  Feature(
    'Mount tracking, park and home',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Mount',
    ], shows: '#simple-mount-park-parked'),
    full: Way(['tip:Mount'], shows: '#mount_tracking_switch'),
    covers: ['eq.mount', 'EquipmentMountPanel', 'SimpleMountWindow'],
  ),
  Feature(
    'Be asked if the mount is at Home, and stop it while it goes there',
    simple: ByItself(
      'you move the mount while Ara is not sure where it points',
      provenBy: 'test/both_looks/mount_home_ask_test.dart',
      test:
          r'${look.title}: Stop stops the mount that ${ask.name} sent Home, and Cancel only closes the question',
    ),
    full: ByItself(
      'you move the mount while Ara is not sure where it points',
      provenBy: 'test/both_looks/mount_home_ask_test.dart',
      test:
          r'${look.title}: Stop stops the mount that ${ask.name} sent Home, and Cancel only closes the question',
    ),
  ),
  Feature(
    'Move the mount by hand',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Mount',
    ], shows: '#simple-mount-pad-home'),
    full: Way(['tip:Mount'], shows: 'Speed'),
  ),
  Feature(
    'Mount arrows that stop by themselves and lock during a plan',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Mount',
    ], shows: '#simple-mount-pad-why'),
    full: Way(['tip:Mount'], shows: 'Stop guiding to move the mount'),
  ),
  Feature(
    'Check where the mount points with a fresh photo, then centre or sync',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Mount',
    ], shows: '#simple-mount-check'),
    full: Way(['tip:Mount'], shows: '#mount-check'),
  ),
  Feature(
    'Plate-solve the last frame',
    simple: Way(['#simple-info'], shows: '#simple-solve-frame'),
    full: Way(['Live'], shows: 'Solve frame'),
    covers: ['SolvePanel', 'SimpleSolvePanel'],
  ),
  Feature(
    'Lowest altitude',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Mount',
      'fold:#simple-mount-limits-open',
    ], shows: '#simple-mount-lowest-up'),
    full: Way([
      'tip:Settings',
      'Where you observe',
    ], shows: 'Default horizon altitude (°)'),
  ),
  Feature(
    'What the mount does at the meridian: stop or flip',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Mount',
      'fold:#simple-mount-limits-open',
    ], shows: 'At the meridian'),
    full: Way(['tip:Settings', 'When to stop'], shows: 'On meridian flip'),
  ),
  Feature(
    'Clearance limit and the finer flip options',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Mount',
      'fold:#simple-mount-limits-open',
      '#simple-mount-clearance-change',
    ], shows: 'Re-center after flip'),
    full: Way(['tip:Settings', 'When to stop'], shows: 'Clearance limit'),
  ),
  Feature(
    'Move the focuser',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Focuser',
    ], shows: '#simple-focuser-coarse'),
    full: Way(['tip:Focuser'], shows: 'Target'),
    covers: ['eq.focuser', 'EquipmentFocuserPanel', 'SimpleFocuserWindow'],
  ),
  Feature(
    'Stop the focuser while it moves',
    simple: ByItself(
      'the focuser moves',
      provenBy: 'test/screens/simple/simple_focuser_window_test.dart',
      test: 'Stop shows while the focuser moves or finds its travel, and nothing in the window shifts',
    ),
    full: Way(['tip:Focuser'], shows: '#focuser-stop'),
  ),
  Feature(
    'Temperature-compensated focuser move',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Focuser',
    ], shows: 'Use temperature compensation for this move'),
    full: Way([
      'tip:Focuser',
    ], shows: 'Use temperature compensation for this move'),
  ),
  Feature(
    'Change the filter',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Filter wheel',
    ], shows: '#simple-filterwheel-slot-1'),
    full: Way(['tip:Filter Wheel'], shows: 'Ha'),
    covers: [
      'eq.filterwheel',
      'EquipmentFilterWheelPanel',
      'SimpleFilterWheelWindow',
    ],
  ),
  Feature(
    'Swap a filter by hand',
    simple: ByItself(
      'the run wants another filter',
      provenBy: 'test/both_looks/rig_prompts_test.dart',
      test: 'Simple: a filter to swap by hand is asked in a pill until it is in',
    ),
    phone: ByItself(
      'the run wants another filter',
      provenBy: 'test/both_looks/rig_prompts_test.dart',
      test: 'Simple on an upright phone: a filter to swap by hand is asked in a pill until it is in',
    ),
    full: ByItself(
      'the run wants another filter',
      provenBy: 'test/both_looks/rig_prompts_test.dart',
      test: 'Full: a filter to swap by hand is asked in a window until it is in',
    ),
  ),
  Feature(
    'Name the filters',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Filter set',
    ], shows: 'Add filter'),
    full: Way(['tip:Settings', 'Filter set'], shows: 'Add filter'),
    covers: ['img.filterset', 'FilterSetPanel'],
  ),
  Feature(
    'Turn the rotator',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Rotator',
    ], shows: '#simple-rotator-dial'),
    full: Way(['tip:Rotator'], shows: 'Angle (°)'),
    covers: ['eq.rotator', 'EquipmentRotatorPanel', 'SimpleRotatorWindow'],
  ),
  Feature(
    'Stop the rotator while it turns',
    simple: ByItself(
      'the rotator turns',
      provenBy: 'test/screens/simple/simple_rotator_window_test.dart',
      test: 'while it moves the window says where to; the middle is a red stop that halts it',
    ),
    full: Way(['tip:Rotator'], shows: '#rotator-stop'),
  ),
  Feature(
    'Reverse the rotator',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Rotator',
    ], shows: 'Reverse direction'),
    full: Way(['tip:Rotator'], shows: 'Reverse direction'),
  ),
  Feature(
    'Flat panel cover and light',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Flat panel',
    ], shows: '#simple-flat-light-on'),
    full: Way(['tip:Flat Panel'], shows: '#flat-light-switch'),
    covers: ['eq.flat', 'EquipmentFlatPanel', 'SimpleFlatPanelWindow'],
  ),
  Feature(
    'Stop the flat panel cover while it moves',
    simple: ByItself(
      'the cover moves',
      provenBy: 'test/screens/simple/simple_flat_panel_window_test.dart',
      test: 'Stop stands where the segments were while the cover moves, and halts it',
    ),
    full: Way(['tip:Flat Panel'], shows: '#flat-cover-stop'),
  ),
  Feature(
    'Power and dew switches',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Switches',
    ], shows: '#simple-switch-d-0-on'),
    full: Way(['tip:Switch'], shows: 'Dew A'),
    covers: ['eq.switch', 'EquipmentSwitchPanel', 'SimpleSwitchesWindow'],
  ),
  Feature(
    'Weather readings',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Weather',
    ], shows: 'Dew point'),
    full: Way(['tip:Weather'], shows: 'Dew point'),
    covers: ['eq.weather', 'EquipmentWeatherPanel', 'SimpleWeatherWindow'],
  ),
  Feature(
    'Safety monitor',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Safety monitor',
    ], shows: 'Safe'),
    full: Way(['tip:Safety'], shows: 'Safe'),
    covers: [
      'eq.safety',
      'EquipmentSafetyMonitorPanel',
      'SimpleSafetyMonitorWindow',
    ],
  ),
  Feature(
    'Why it is unsafe right now',
    simple: ByItself(
      'a weather reading passes its limit',
      provenBy: 'test/screens/simple/simple_safety_monitor_window_test.dart',
      test: 'a weather reading past its limit is a reason too, while weather triggers safety',
    ),
    full: ByItself(
      'the safety monitor reads Unsafe or a weather reading passes its limit',
      provenBy: 'test/both_looks/unsafe_reason_test.dart',
      test: 'Full: an unsafe monitor says since when, and weather past its limit is a reason too',
    ),
  ),
  Feature(
    'Dome',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Dome',
    ], shows: '#simple-dome-home'),
    full: Way(['tip:Dome'], shows: 'Open shutter'),
    covers: ['eq.dome', 'EquipmentDomePanel', 'SimpleDomeWindow'],
  ),
  Feature(
    'Dome set-up: geometry, park position, sync',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Dome',
    ], shows: 'Geometry'),
    full: Way(['tip:Dome'], shows: 'Geometry'),
  ),

  // --------------------------------------------------------- Taking pictures
  Feature(
    'Take a test frame, once or in a loop',
    simple: Way([], shows: '#simple-shutter'),
    full: Way(['Live'], shows: 'Take One'),
    covers: ['ImagingTab', 'ExposureControlsPanel', '_LiveView'],
  ),
  Feature(
    'Exposure, gain and filter of a test frame',
    simple: Way(['#simple-settings'], shows: '#simple-exposure'),
    full: Way(['Live'], shows: 'Exposure (s)'),
    covers: ['SimpleSettingsPopover', 'SimpleSystemPanel'],
  ),
  Feature(
    'Offset and binning of a test frame',
    simple: Way([
      '#simple-settings',
      '#simple-offset-binning',
    ], shows: '#simple-offset'),
    full: Way(['Live'], shows: 'Offset'),
  ),
  Feature(
    'Numbers of the last frame',
    simple: Way(['#simple-info'], shows: '#info'),
    full: Way(['Live'], shows: 'Median'),
    covers: ['SimpleInfoPanel', '_StatisticsPanel'],
  ),
  Feature(
    'Histogram curve of the last frame',
    simple: ByItself(
      'a frame arrives',
      provenBy: 'test/screens/simple/simple_shell_test.dart',
      test: 'the histogram alone fills the row',
    ),
    full: Way(['Live'], shows: '#live-histogram'),
  ),
  Feature(
    'Hide the controls and see only the picture',
    simple: ByItself(
      'you tap the picture',
      provenBy: 'test/screens/simple/simple_shell_test.dart',
      test: 'a tap on the image hides everything but Stop; the status stays and drops into the corner',
    ),
    full: ByItself(
      'you tap the picture',
      provenBy: 'test/screens/tabs/imaging_tab_test.dart',
      test: 'Standard: a tap on the picture hides the rail, the header and the guiding strip; the status stays in the corner, and another tap brings them back',
    ),
  ),
  Feature(
    'Live Stack',
    simple: ByItself(
      'a plan saves lights',
      provenBy: 'test/screens/simple/simple_live_stack_row_test.dart',
      test: 'the switch starts the stack; Reset then resets it, the stack stays on',
    ),
    full: Way(['Live'], shows: '#live-stack-switch'),
    covers: ['LiveStackPanel'],
  ),
  Feature(
    'Live list of warnings and device faults',
    simple: Way(['tip:Notifications'], shows: 'Diagnostics: nominal'),
    full: Way(['Live'], shows: 'Diagnostics: nominal'),
    covers: ['DiagnosticPanel', 'FaultPanel'],
  ),

  // ------------------------------------------------------------------ Focus
  Feature(
    'Autofocus',
    simple: Way(['section:focus'], shows: '#simple-focus-af-exposure-5'),
    full: Way(['Checklist', 'Smart Focus'], shows: 'Run autofocus'),
    covers: ['SimpleFocusPanel', 'FocusingPane', 'SetupTab', 'FocusFrameView'],
  ),
  Feature(
    'Autofocus during a plan',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Focuser',
    ], shows: '#simple-focuser-plans-switch'),
    full: Way(['tip:Settings', 'Autofocus'], shows: 'Autofocus during plans'),
  ),
  Feature(
    'Fine-tune autofocus',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Autofocus',
    ], shows: 'Automatic step size'),
    full: Way(['tip:Settings', 'Autofocus'], shows: 'Automatic step size'),
    covers: ['img.autofocus', 'ImagingAutofocusPanel'],
  ),
  Feature(
    'Focus with a Bahtinov mask',
    simple: Way([
      'section:focus',
      'fold:#simple-focus-tools',
      '#simple-focus-tool-manual',
    ], shows: '#simple-bahtinov-exposure-2'),
    full: Way([
      'Checklist',
      'Smart Focus',
      'Bahtinov mask',
    ], shows: 'Fit the mask, then Start'),
    covers: ['BahtinovFrameView'],
  ),
  Feature(
    'Pick the star for the mask, and zoom the focus picture',
    simple: ByItself(
      'a mask frame arrives on Focus, Manual',
      provenBy: 'test/both_looks/mask_star_test.dart',
      test:
          r'${look.title}: a tap on the mask picture picks the star, zoomed or '
          'not, and Whole frame lets it go',
    ),
    full: ByItself(
      'a mask frame arrives',
      provenBy: 'test/widgets/focus/bahtinov_frame_pick_test.dart',
      test: 'a zoomed crop maps taps through the magnified picture, wide boxes included',
    ),
  ),
  Feature(
    'Focus the guide camera',
    simple: Way([
      'section:focus',
      '#simple-focus-scope-guide',
    ], shows: '#simple-guide-exposure-2'),
    full: Way([
      'Checklist',
      'Smart Focus',
      'Guide camera',
    ], shows: 'Start live focus'),
  ),
  Feature(
    'Measure the focus offsets of the filters',
    simple: Way([
      'section:focus',
      'fold:#simple-focus-tools',
      '#simple-focus-tool-offsets',
    ], shows: '#simple-offsets-pick-1'),
    full: Way(['tip:Filter Wheel'], shows: 'Calibrate focus offsets'),
  ),

  // ------------------------------------------------------------ Polar align
  Feature(
    'Polar align',
    simple: Way(['section:polarAlign'], shows: '#polar-align-home'),
    full: Way(['Checklist', 'Polar align'], shows: '#polar-align-home'),
    covers: [
      'SimplePolarPanel',
      'PolarAlignPanel',
      '_PolarAlignPane',
      'PolarVerdictView',
      'PolarPrecisionView',
      'PolarDriftCheckView',
    ],
  ),
  Feature(
    'Polar align from where the scope points, with no view of the pole',
    simple: Way([
      'section:polarAlign',
      '#polar-align-home',
    ], shows: '#simple-pole-star-no'),
    full: Way(['Checklist', 'Polar align'], shows: '#polar-align-start-mode'),
  ),
  Feature(
    'Be told that the mount shifted during polar align, and measure again',
    simple: ByItself(
      'the photos show that more than the bolts moved',
      provenBy: 'test/both_looks/polar_live_test.dart',
      test:
          r'${look.title}: a mount that shifted under the bolts is said once, '
          'and one tap measures again',
    ),
    full: ByItself(
      'the photos show that more than the bolts moved',
      provenBy: 'test/both_looks/polar_live_test.dart',
      test:
          r'${look.title}: a mount that shifted under the bolts is said once, '
          'and one tap measures again',
    ),
  ),
  Feature(
    'Get guiding ready for the night',
    simple: Way([
      'section:guide',
      'fold:#simple-guider-get-ready',
    ], shows: '#guiding-step-start'),
    full: Way(['Checklist', 'Guiding'], shows: '#guiding-step-card'),
    covers: ['_GuidingPane'],
  ),
  Feature(
    'Polar align settings',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Polar align',
    ], shows: '#polar-knob-camera'),
    full: Way(['tip:Settings', 'Polar align'], shows: '#polar-knob-camera'),
    covers: ['img.polar', 'ImagingPolarPanel'],
  ),
  Feature(
    'Polar align and guiding wait for a busy camera',
    simple: ByItself(
      'the camera takes a frame',
      provenBy: 'test/screens/simple/simple_polar_panel_test.dart',
      test: 'the main camera busy: off, and a tap says why (user, 2026-11-04: it turns the mount)',
    ),
    full: ByItself(
      'the camera takes a frame',
      provenBy: 'test/both_looks/pointing_test.dart',
      test: 'polar alignment waits for a frame of it',
    ),
  ),

  // ---------------------------------------------------------------- Guiding
  Feature(
    'Start, stop and watch guiding',
    simple: Way(['section:guide'], shows: '#simple-guide-panel'),
    full: Way(['Live'], shows: '#guide-toggle-button'),
    covers: ['SimpleGuidePanel', 'SimpleGuiderWindow'],
  ),
  Feature(
    'Guiding graph controls: scale, units, old logs',
    simple: Way(['#simple-guide-bar'], shows: '#simple-guide-graph-load'),
    full: Way(['Live'], shows: 'Load log…'),
    covers: ['SimpleGuideGraphPanel'],
  ),
  Feature(
    'Guide Stats: the numbers and graphs of a guiding session, from the log on the rig',
    // Simple's guiding graph has it too, but only while the guider is busy.
    simple: Way([
      'section:stats',
      '#stats-guide-stats',
    ], shows: '#guide-stats-numbers'),
    full: Way(['Live', '#guide-graph-stats'], shows: '#guide-stats-numbers'),
    covers: ['GuideStatsScreen'],
  ),
  Feature(
    'Tune guiding',
    // Simple has no guiding sliders: Ara sets them in the Guiding step, and
    // an expert's way in is a link to Standard's guider page (ADR 0027).
    simple: Way([
      'section:guide',
      '#simple-guide-expert-settings',
    ], shows: 'RA aggressiveness (0–1)'),
    full: Way(['Live', 'tip:Tune guiding'], shows: 'RA aggressiveness'),
    covers: ['GuidingTuneDialog'],
  ),
  Feature(
    'Advanced guider settings',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Guider',
      '#simple-guider-advanced',
    ], shows: 'Guider settings'),
    full: Way([
      'Live',
      '#guide-camera-button',
      '#guide-camera-settings',
    ], shows: 'Guider settings'),
    covers: ['GuiderAdvancedPanel'],
  ),
  Feature(
    'See the guide camera and pick the guide star',
    simple: ByItself(
      'Preview is on the guide camera and it loops',
      provenBy: 'test/both_looks/guide_star_test.dart',
      test: r'${look.title}: a tap on the guide picture picks the star, a tap on it clears it',
    ),
    full: Way(['Live', '#guide-camera-button'], shows: 'Deselect star'),
    covers: ['GuideCameraPanel', 'GuideCameraView'],
  ),
  Feature(
    'Guiding Assistant and guider calibration',
    simple: Way([
      'section:guide',
      '#simple-guider-tab-tools',
    ], shows: '#simple-guider-assistant'),
    full: Way([
      'Live',
      '#guide-camera-button',
    ], shows: '#guide-camera-assistant'),
    covers: ['GuidingAssistantPanel', 'GuideCalibrationPanel'],
  ),
  Feature(
    'Guide camera dark library and bad-pixel map',
    simple: Way([
      'section:calibration',
      '#simple-calibration-tab-guide',
    ], shows: '#simple-calibration-guide-build-darks'),
    full: Way(['tip:Guider'], shows: 'Dark library'),
    covers: ['_GuideCameraTab'],
  ),
  Feature(
    'Choose the guide camera and guide mount',
    simple: Way([
      'tip:Settings',
      '#simple-menu-nav-Devices',
      '#simple-gear-guider-choose',
    ], shows: '#guider_profile_picker'),
    full: Way(['tip:Guider'], shows: '#guider_profile_picker'),
    covers: ['eq.guider', 'EquipmentGuiderPanel', 'GuiderSetupWizard'],
  ),

  // --------------------------------------------------------- Sky and targets
  Feature(
    'Sky map',
    simple: Way(['#simple-sky'], shows: '#sky'),
    full: Way(['Planning'], shows: 'tip:Go'),
    covers: ['PlanningTab', 'StellariumView'],
  ),
  Feature(
    'Search an object',
    simple: Way(['tip:Search', 'type:M 31'], shows: '#simple-search-sky-0'),
    full: Way(['Planning'], shows: 'tip:Go'),
  ),
  Feature(
    'Sky layers and catalogues on the map',
    simple: Way(['#simple-sky'], shows: 'sky:l-bare'),
    full: Way(['Planning'], shows: 'sky:display-btn'),
  ),
  Feature(
    'Move the map in time',
    simple: Way(['#simple-sky'], shows: 'sky:t-1h'),
    full: Way(['Planning'], shows: 'sky:t-1h'),
  ),
  Feature(
    'Frame a target on the map',
    simple: Way(['#simple-sky'], shows: 'sky:f-bare'),
    full: Way(['Planning'], shows: 'sky:frame-btn'),
  ),
  Feature(
    'Turn the camera by hand with a live angle',
    simple: ByItself(
      'Plan offers Rotate camera for a framed target, on a rig without a '
      'rotator',
      provenBy: 'test/both_looks/rotate_camera_test.dart',
      test:
          r'${look.title}: the camera of a framed target is turned by hand '
          'with a live angle',
    ),
    full: Way([
      'Planning',
      '#planning-rotate-toggle',
    ], shows: '#rotation-assist-panel'),
    covers: ['RotationAssistPanel', 'RotationFrameView', 'CameraTurnPage'],
  ),
  Feature(
    'A target from typed coordinates',
    simple: Way([
      'section:plan',
      '#simple-run-coordinates',
    ], shows: '#custom-target-ra'),
    full: Way([
      'Planning',
      'tip:Target by coordinates',
    ], shows: '#custom-target-ra'),
    covers: ['CustomTargetDialog'],
  ),
  Feature(
    'Send the mount to a point without a plan',
    simple: ByItself(
      'an object is picked on the sky map',
      provenBy: 'test/both_looks/sky_goto_test.dart',
      test: r'${look.title}: Go to on the picked object asks once, then moves the mount',
    ),
    full: Way(['Planning'], shows: 'sky:i-goto'),
  ),
  Feature(
    'Mosaics',
    simple: Way(['#simple-sky'], shows: 'sky:f-col+'),
    full: Way(['Planning'], shows: 'sky:f-col+'),
  ),
  Feature(
    "Tonight's best targets",
    simple: Way(['section:best'], shows: '#best-screen'),
    full: Way(["Planning", "Tonight's Sky"], shows: 'Plan my night'),
    covers: ['TonightsBestScreen', 'PhoneBestPage', 'TonightSkyPanel'],
  ),
  Feature(
    'Sort and filter the best targets',
    simple: Way(['section:best', '#best-sort'], shows: '#best-sort-score'),
    full: Way([
      'Planning',
      "Tonight's Sky",
      '#best-controls-toggle',
    ], shows: '#best-sort-score'),
  ),
  Feature(
    'Why a target is suggested, and the sub length calculator',
    simple: Way([
      'section:best',
      '#best-sub-calculator',
    ], shows: 'Read noise (e⁻)'),
    full: Way([
      "Planning",
      "Tonight's Sky",
      'tip:Optimal Sub',
    ], shows: 'Optimal Sub calculator'),
    covers: ['OptimalSubCalculatorForm'],
  ),
  Feature(
    'Plan my night across several targets',
    simple: Way([
      'section:plan',
      '#simple-night-plan-open',
    ], shows: '#simple-night-plan'),
    full: Way(['Plan tonight'], shows: 'Plan it'),
    covers: ['SessionPlanDialog', 'SimpleNightPlanForm'],
  ),

  // ------------------------------------------------------- Running the night
  Feature(
    'Plan a target and start it',
    simple: Way(['section:plan'], shows: '#simple-run-frames-0'),
    full: ByItself(
      'you add a target from the sky',
      provenBy: 'test/widgets/sequencer/target_plan_dialog_test.dart',
      test: 'SHO pick returns a 3-step plan with guiding',
    ),
    covers: ['SimpleRunPanel', 'SimpleRunSheet', '_TargetPlanDialog'],
  ),
  Feature(
    'Be asked before a run starts with polar alignment not done',
    simple: ByItself(
      'you press the Plan shutter',
      provenBy: 'test/both_looks/polar_question_test.dart',
      test:
          r'${look.title}: the Plan shutter asks before an unaligned start, and each answer does what it says',
    ),
    full: ByItself(
      'you press Run',
      provenBy: 'test/widgets/sequencer/sequencer_run_controls_test.dart',
      test: 'pressing Run starts the sequence',
    ),
  ),
  Feature(
    'Start now, at dark or at a set time, stop at dawn, park at the end',
    simple: Way(['section:plan'], shows: '#simple-run-starts'),
    full: Way(['Load', 'Horsehead', 'Run', 'Run anyway'], shows: 'Park the mount at the end'),
    covers: ['RunStartDialog'],
  ),
  Feature(
    'The list of the night comes back after a restart',
    simple: ByItself(
      'Simple opens, or another device changes the list',
      provenBy: 'test/both_looks/night_list_test.dart',
      test: r'${look.title}: the list of the night is there when it opens',
    ),
    full: Way(['Load'], shows: 'Horsehead'),
  ),
  Feature(
    'Image a target without guiding',
    simple: Way([
      '#simple-library',
      'tip:Session actions',
      'Resume Target',
      'fold:#simple-run-options',
    ], shows: '#simple-run-guiding-off'),
    full: ByItself(
      'you add a target from the sky and turn the guide switch off',
      provenBy: 'test/widgets/sequencer/target_plan_dialog_test.dart',
      test: 'the guide switch off gives a plan without guiding',
    ),
  ),
  Feature(
    'Pause, resume and stop the run',
    simple: ByItself(
      'a plan runs',
      provenBy: 'test/screens/simple/simple_plan_panel_test.dart',
      test: 'imaging: a tap pauses (Pausing… until it lands), paused a tap resumes',
    ),
    full: Way([], shows: 'Pause after this frame'),
  ),
  Feature(
    'Skip the target being imaged',
    simple: ByItself(
      'a plan runs',
      provenBy: 'test/screens/simple/simple_plan_panel_test.dart',
      test: 'it asks in place, then ends the target in hand',
    ),
    full: ByItself(
      'a sequence runs',
      provenBy: 'test/widgets/sequencer/sequencer_run_controls_test.dart',
      test: 'Skip this target ends the target, and is there only while one is in hand',
    ),
  ),
  Feature(
    'Build, load, save, import and export sequences',
    simple: Allowed('Simple plans targets, not steps.', decidedIn: 'ADR 0027'),
    full: Way(['Load'], shows: 'Load sequence'),
    covers: [
      'SequencerTab',
      'SequencerPalette',
      'SequenceLoadDialog',
      'SequenceNewDialog',
    ],
  ),
  Feature(
    'Guided steps before the night',
    simple: Way(['section:preflight'], shows: '#preflight-strip'),
    full: Way(['Checklist'], shows: 'Connect equipment'),
  ),
  Feature(
    'Monitor: one page that stays awake all night',
    simple: Way(['section:monitor'], shows: '#simple-monitor'),
    full: Way(['Monitor'], shows: '#simple-monitor'),
    covers: ['SimpleMonitorScreen'],
  ),
  Feature(
    'Morning summary',
    simple: ByItself(
      'the run ends',
      provenBy: 'test/widgets/session_ended_summary_listener_test.dart',
      test: 'in Simple Mode the morning card is a pill that stays until OK, and leaves nothing for the full UI',
    ),
    full: ByItself(
      'the run ends',
      provenBy: 'test/widgets/session_ended_summary_listener_test.dart',
      test:
          '#1138 the morning card names the run, the frames and the incidents',
    ),
    covers: ['SessionEndedSummaryDialog', 'RunCompletionSheet'],
  ),
  Feature(
    'Review what went wrong from the morning summary',
    simple: ByItself(
      'the run ends',
      provenBy: 'test/widgets/session_ended_summary_listener_test.dart',
      test: 'in Simple Mode the morning message names what went wrong, and Review asks for the list',
    ),
    full: ByItself(
      'the run ends',
      provenBy: 'test/widgets/session_ended_summary_listener_test.dart',
      test: '#1138 Got it just acknowledges; Review details opens the notification centre',
    ),
  ),

  // ------------------------------------------------------------ Calibration
  Feature(
    'Take flats',
    simple: Way([
      'section:calibration',
    ], shows: '#simple-calibration-tab-flats'),
    full: Way(['Calibration'], shows: 'Sessions'),
    covers: [
      'SimpleCalibrationPanel',
      '_FlatsTab',
      'CalibrationScreen',
      '_SessionsTab',
      '_CalibrationPane',
      'MatchingFlatsDialog',
    ],
  ),
  Feature(
    'Twilight sky or a panel, when you take flats now',
    simple: ByItself(
      'a night in Calibration still needs flats',
      provenBy: 'test/screens/simple/simple_calibration_test.dart',
      test: 'with the twilight sky picked, the flats wait for it and nothing is asked',
    ),
    full: ByItself(
      'a night in Calibration still needs flats',
      provenBy: 'test/screens/calibration/calibration_screen_test.dart',
      test: 'Standard flats: Twilight sky sends sky flats, says when twilight starts, and the button says Shoot at twilight',
    ),
  ),
  Feature(
    'Build darks and bias',
    simple: Way([
      'section:calibration',
      '#simple-calibration-tab-darks',
      'fold:#simple-calibration-build',
    ], shows: '#simple-calibration-exposure-60'),
    full: Way([
      'Calibration',
      'Dark Library',
    ], shows: 'Generate build sequence'),
    covers: ['_DarksTab', '_DarkLibraryTab', 'DarkBuildForm'],
  ),
  Feature(
    'Shoot bias again when some are on file',
    simple: Way([
      'section:calibration',
      '#simple-calibration-tab-darks',
      'fold:#simple-calibration-build',
    ], shows: '#simple-calibration-bias'),
    full: Way([
      'Calibration',
      'Re-shoot flats or bias',
      'Bias',
    ], shows: 'Capture Bias'),
  ),
  Feature(
    'Flats at the end of the night',
    simple: ByItself(
      'you pick a target',
      provenBy: 'test/screens/simple/simple_plan_panel_test.dart',
      test: '#1757 End of night: one Flats block after the targets, for every filter set to it',
    ),
    full: ByItself(
      'a run starts',
      provenBy: 'test/widgets/auto_flats_prompt_listener_test.dart',
      test: 'the prompt event shows the dialog; a remembered panel choice posts the decision',
    ),
    covers: ['_AutoFlatsPromptDialog'],
  ),
  Feature(
    'Calibration defaults',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Calibration',
    ], shows: 'Flat sets'),
    full: Way(['tip:Settings', 'Calibration'], shows: 'Flat sets'),
    covers: ['session.calibration', 'SessionCalibrationPanel'],
  ),

  // ------------------------------------------------------------ Your images
  Feature(
    'Image Library',
    simple: Way(['#simple-library'], shows: 'tip:Session actions'),
    full: Way(['Image Library'], shows: 'Horsehead'),
    covers: [
      'ImageLibraryScreen',
      'LiveFrameViewerScreen',
      '_AddTagDialog',
      '_DeleteConfirmDialog',
      '_RatePickerDialog',
      '_SessionPickerDialog',
      '_TagDialog',
    ],
  ),
  Feature(
    'From the library: take matching calibration frames, or resume a target',
    simple: Way([
      '#simple-library',
      'tip:Session actions',
      'Resume Target',
    ], shows: '#simple-run-target-card'),
    full: Way(['Image Library', 'tip:Session actions'], shows: 'Resume Target'),
  ),
  Feature(
    'Delete all files of a session, after a question',
    simple: Way([
      '#simple-library',
      'tip:Session actions',
      'Delete all files',
    ], shows: 'Delete the 1 file of Horsehead?'),
    full: Way([
      'Image Library',
      'tip:Session actions',
      'Delete all files',
    ], shows: 'Delete the 1 file of Horsehead?'),
  ),
  Feature(
    'Sky Album',
    simple: Way(['section:album'], shows: '#album-catalogs'),
    full: Way(['Sky Album'], shows: 'Collected'),
    covers: ['SkyAlbumScreen'],
  ),
  Feature(
    'Stats',
    simple: Way(['section:stats'], shows: 'Achievements'),
    full: Way(['Stats'], shows: 'Achievements'),
    covers: ['StatsDashboardScreen'],
  ),
  Feature(
    'Clear and rebuild the stats',
    simple: Way([
      'tip:Settings',
      '#simple-all-settings',
      'Stats',
    ], shows: 'Clear & rebuild stats…'),
    full: Way(['tip:Settings', 'Stats'], shows: 'Clear & rebuild stats…'),
    covers: ['session.stats', 'SessionStatsPanel', '_ConfirmRebuildDialog'],
  ),
];
