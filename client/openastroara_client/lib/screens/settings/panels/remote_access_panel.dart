import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../../../l10n/l10n.dart';
import '../../../services/box_api.dart';
import '../../../services/remote_rig_service.dart';
import '../../../state/app_shell_state.dart' show selectedTabIndexProvider;
import '../../../state/box_state.dart' show newRigInfoProvider;
import '../../../state/remote_access_state.dart';
import '../../../state/remote_rig_state.dart';
import '../../../state/saved_server_state.dart';
import '../../../state/settings/settings_nav.dart'
    show kOptionsTabIndex, selectedSettingsPanelProvider;
import '../../../state/simple_mode_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../theme/ara_metrics.dart';
import '../../../util/open_in_browser.dart';
import '../../../widgets/box_parts.dart';
import '../../../widgets/status_indicator.dart';

/// Settings › Remote access: turns Tailscale on and off on the rig's SBC, and
/// says who the rig is linked to (#2552). The one page for both looks.
class RemoteAccessPanel extends ConsumerWidget {
  const RemoteAccessPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final simple = ref.watch(simpleModeActiveProvider);
    // Standard keeps this page alive under its other tabs: nothing is asked
    // then.
    if (!simple && ref.watch(selectedTabIndexProvider) != kOptionsTabIndex) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final look = BoxLook(simple: simple);
    if (ref.watch(activeServerProvider) == null) {
      return BoxHalves(
        key: const Key('remote-page'),
        alignment: Alignment.topLeft,
        left: [
          Text(
            l10n.remoteNoRig,
            key: const Key('remote-no-rig'),
            style: look.quiet,
          ),
        ],
      );
    }
    final access = ref.watch(remoteAccessProvider);
    final (left, right) = _parts(context, ref, look, access);
    return BoxHalves(
      key: const Key('remote-page'),
      alignment: Alignment.topLeft,
      left: left,
      right: right,
    );
  }

  (List<Widget>, List<Widget>) _parts(
    BuildContext context,
    WidgetRef ref,
    BoxLook look,
    RemoteAccess access,
  ) {
    final l10n = context.l10n;
    final status = access.status;
    if (access.tooOld) {
      return (
        [
          BoxTitle(
            key: const Key('remote-title'),
            look: look,
            icon: Icons.system_update_alt,
            text: l10n.remoteTooOld,
          ),
          Text(l10n.remoteTooOldHint, style: look.body),
          FilledButton(
            key: const Key('remote-updates'),
            style: look.button,
            // This page is in the settings already, in every look.
            onPressed: () => ref
                .read(selectedSettingsPanelProvider.notifier)
                .select('app.updates'),
            child: Text(l10n.softwareTitle),
          ),
        ],
        const [],
      );
    }
    final silent = access.silent
        ? BoxHint(
            key: const Key('remote-silent'),
            look: look,
            icon: Icons.warning_amber_rounded,
            text: (status?.viaTailscale ?? false)
                ? l10n.remoteCutOff
                : l10n.boxProblemNoAnswer,
          )
        : null;
    final trouble = access.refusal ?? status?.failure;
    final problem = trouble == null
        ? null
        : BoxHint(
            key: const Key('remote-problem'),
            look: look,
            icon: Icons.warning_amber_rounded,
            text: _problemWords(l10n, trouble),
          );
    if (status == null) {
      return (
        [silent ?? problem ?? Text(l10n.remoteAsking, style: look.quiet)],
        const [],
      );
    }
    final notifier = ref.read(remoteAccessProvider.notifier);
    // A silent SBC is asked nothing more, and what it does now ends first.
    final free = !access.silent && !access.asking && status.action == null;

    final (
      IconData icon,
      StatusLevel? level,
      String title,
      String? words,
    ) = switch (status.state) {
      TailscaleState.unavailable => (
        Icons.block,
        null,
        l10n.remoteUnavailable,
        l10n.remoteUnavailableHint,
      ),
      TailscaleState.notInstalled || TailscaleState.off => (
        Icons.public_off,
        null,
        l10n.remoteOff,
        l10n.remoteOffHint,
      ),
      TailscaleState.installing => (
        Icons.downloading,
        StatusLevel.changing,
        l10n.remoteInstalling,
        l10n.remoteInstallingHint,
      ),
      TailscaleState.connecting => (
        Icons.sync,
        StatusLevel.changing,
        l10n.remoteConnecting,
        status.linked ? l10n.remoteConnectingHint : null,
      ),
      TailscaleState.needsLogin => (
        Icons.login,
        StatusLevel.changing,
        l10n.remoteSignIn,
        status.loginUrl == null
            ? l10n.remoteSignInHidden
            : l10n.remoteSignInHint,
      ),
      TailscaleState.needsApproval => (
        Icons.hourglass_top,
        StatusLevel.changing,
        l10n.remoteApproval,
        l10n.remoteApprovalHint,
      ),
      TailscaleState.connected => (
        Icons.public,
        StatusLevel.connected,
        l10n.remoteOn,
        l10n.remoteOnHint,
      ),
      TailscaleState.expired => (
        Icons.warning_amber_rounded,
        StatusLevel.busy,
        l10n.remoteExpired,
        l10n.remoteExpiredHint,
      ),
      TailscaleState.notAnswering => (
        Icons.warning_amber_rounded,
        StatusLevel.busy,
        l10n.remoteNotAnswering,
        l10n.remoteNotAnsweringHint,
      ),
      TailscaleState.unknown => (
        Icons.help_outline,
        null,
        l10n.remoteUnknown,
        l10n.remoteUnknownHint,
      ),
    };

    final login = status.state == TailscaleState.needsLogin
        ? status.loginUrl
        : null;
    final canTurnOn =
        // A sign-in that the SBC keeps to itself: this gives one to use.
        (status.state == TailscaleState.needsLogin && login == null) ||
        const {
          TailscaleState.notInstalled,
          TailscaleState.off,
          TailscaleState.notAnswering,
          TailscaleState.expired,
        }.contains(status.state);
    final canTurnOff = const {
      TailscaleState.connecting,
      TailscaleState.needsLogin,
      TailscaleState.needsApproval,
      TailscaleState.connected,
      TailscaleState.notAnswering,
      TailscaleState.expired,
    }.contains(status.state);
    final linked = status.linked || status.account != null;

    return (
      [
        BoxTitle(
          key: const Key('remote-title'),
          look: look,
          icon: icon,
          level: level,
          text: title,
        ),
        ?silent,
        ?problem,
        if (words != null) Text(words, style: look.body),
        if (canTurnOn)
          FilledButton(
            key: const Key('remote-turn-on'),
            style: look.button,
            onPressed: free ? () => unawaited(notifier.turnOn()) : null,
            child: Text(l10n.remoteTurnOn),
          ),
        if (login != null)
          FilledButton.icon(
            key: const Key('remote-sign-in'),
            style: look.button,
            icon: const Icon(Icons.open_in_new, size: 18),
            onPressed: free ? () => unawaited(_open(context, login)) : null,
            label: Text(l10n.remoteOpenSignIn),
          ),
        if (canTurnOff)
          OutlinedButton(
            key: const Key('remote-turn-off'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AraColors.linkText,
              minimumSize: look.button.minimumSize?.resolve({}),
            ),
            onPressed: free
                ? () => unawaited(_turnOff(context, notifier, status))
                : null,
            child: Text(
              // On its way for the first time there is nothing to turn off.
              status.moving && !status.linked
                  ? l10n.deviceCancel
                  : l10n.remoteTurnOff,
            ),
          ),
      ],
      [
        if (login != null) ...[
          Text(l10n.remoteScan, style: look.quiet),
          Align(
            alignment: Alignment.centerLeft,
            child: _QrCode(key: const Key('remote-qr'), text: '$login'),
          ),
        ],
        // Always there while it is linked, also when it is off.
        if (linked)
          _Link(
            look: look,
            status: status,
            onUnlink: free
                ? () => unawaited(_unlink(context, notifier, status))
                : null,
          ),
        // It may be linked, and nobody can tell to whom.
        if (status.state == TailscaleState.notAnswering && !linked)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('remote-unlink'),
              onPressed: free
                  ? () => unawaited(_unlink(context, notifier, status))
                  : null,
              child: Text(l10n.remoteUnlink),
            ),
          ),
        if (canTurnOn || status.state == TailscaleState.connected)
          BoxHint(
            look: look,
            icon: Icons.phone_iphone,
            text: l10n.remoteOtherDevice,
          ),
        if (status.state != TailscaleState.unavailable)
          BoxHint(
            key: const Key('remote-who'),
            look: look,
            icon: Icons.shield_outlined,
            text: l10n.remoteWho,
          ),
      ],
    );
  }

  Future<void> _open(BuildContext context, Uri login) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final words = context.l10n.remoteNoBrowser;
    if (await openInBrowser(login)) return;
    messenger?.showSnackBar(SnackBar(content: Text(words)));
  }

  Future<void> _turnOff(
    BuildContext context,
    RemoteAccessNotifier notifier,
    TailscaleStatus status,
  ) async {
    final l10n = context.l10n;
    if (status.viaTailscale &&
        !await _sure(
          context,
          l10n.remoteTurnOffAsk,
          l10n.remoteCutsOff,
          l10n.remoteTurnOff,
        )) {
      return;
    }
    await notifier.turnOff();
  }

  Future<void> _unlink(
    BuildContext context,
    RemoteAccessNotifier notifier,
    TailscaleStatus status,
  ) async {
    final l10n = context.l10n;
    final words = [
      l10n.remoteUnlinkHint,
      if (status.viaTailscale) l10n.remoteCutsOff,
    ].join(' ');
    if (!await _sure(context, l10n.remoteUnlinkAsk, words, l10n.remoteUnlink)) {
      return;
    }
    await notifier.unlink();
  }

  Future<bool> _sure(
    BuildContext context,
    String question,
    String words,
    String yes,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(question),
          content: Text(words),
          scrollable: true,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.l10n.deviceCancel),
            ),
            FilledButton(
              key: const Key('remote-sure'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;
}

/// The words of Software & updates speak of Ara and of installing; here it is
/// Tailscale that did not work.
String _problemWords(AppLocalizations l10n, BoxTrouble trouble) =>
    switch (trouble.problem) {
      BoxProblem.startFailed => l10n.remoteProblemStart,
      BoxProblem.serverUnreachable => l10n.remoteProblemServer,
      BoxProblem.clockWrong => l10n.remoteProblemClock,
      BoxProblem.otherUpdateRunning => l10n.remoteProblemOther,
      BoxProblem.interrupted => l10n.remoteProblemInterrupted,
      BoxProblem.cannotInstall => l10n.remoteUnavailableHint,
      _ => boxProblemWords(l10n, trouble),
    };

/// Who the rig is linked to, and how to reach it from another network.
class _Link extends ConsumerWidget {
  const _Link({required this.look, required this.status, this.onUnlink});

  final BoxLook look;
  final TailscaleStatus status;
  final VoidCallback? onUnlink;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = status.name;
    final saved = name == null
        ? null
        : (ref.watch(remoteRigsProvider).value ?? const <RemoteRig>[])
              .where((r) => r.isAt(name))
              .firstOrNull;
    Widget row(String label, String value, {String? copy}) => MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: look.caption),
                Text(value, style: look.body),
              ],
            ),
          ),
          if (copy != null)
            IconButton(
              icon: const Icon(Icons.copy, size: 20),
              tooltip: l10n.remoteCopy(copy),
              onPressed: () => unawaited(_copy(context, copy)),
            ),
        ],
      ),
    );
    final expires = status.expiresAt;
    return Column(
      key: const Key('remote-link'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        row(l10n.remoteAccount, status.account ?? l10n.remoteAccountUnknown),
        if (name != null) row(l10n.remoteName, name, copy: name),
        if (status.addresses.firstOrNull case final address?)
          row(l10n.remoteAddress, address, copy: address),
        if (status.neverExpires)
          row(l10n.remoteExpiry, l10n.remoteExpiryNever)
        else if (expires != null) ...[
          row(
            l10n.remoteExpiry,
            DateFormat.yMMMd(l10n.localeName).format(expires.toLocal()),
          ),
          Text(l10n.remoteExpiryHint, style: look.quiet),
        ],
        Wrap(
          spacing: AraSpace.s8,
          children: [
            if (name != null && isTailscaleName(name))
              TextButton(
                key: const Key('remote-remember'),
                onPressed: () => unawaited(
                  saved == null
                      ? _remember(ref, name)
                      : ref.read(remoteRigsProvider.notifier).forget(saved),
                ),
                child: Text(
                  saved == null
                      ? l10n.firstRunRememberRemote
                      : l10n.remoteForget,
                ),
              ),
            TextButton(
              key: const Key('remote-unlink'),
              onPressed: onUnlink,
              child: Text(l10n.remoteUnlink),
            ),
          ],
        ),
      ],
    );
  }

  /// With the rig's own id, so the connect screen can tell another rig that
  /// answers at this name one day.
  static Future<void> _remember(WidgetRef ref, String name) async {
    final rig = ref.read(activeServerProvider);
    if (rig == null) return;
    final remote = ref.read(remoteRigsProvider.notifier);
    final ask = ref.read(newRigInfoProvider);
    var (label, uuid) = (rig.mdnsName ?? name, rig.uuid);
    try {
      final info = await ask(rig);
      (label, uuid) = (info.name, info.uuid);
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      // Ara Server is silent now: the name alone is worth keeping.
    }
    await remote.remember(
      RemoteRig(host: name, port: rig.port, name: label, uuid: uuid),
    );
  }

  static Future<void> _copy(BuildContext context, String text) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final words = context.l10n.remoteCopied;
    await Clipboard.setData(ClipboardData(text: text));
    messenger?.showSnackBar(SnackBar(content: Text(words)));
  }
}

/// [text] as a QR code for the camera of another device: dark on white in every
/// theme, with the quiet border that a camera needs.
class _QrCode extends StatelessWidget {
  const _QrCode({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: context.l10n.remoteQrLabel,
    child: Container(
      color: AraColors.qrPaper,
      padding: const EdgeInsets.all(AraSpace.s16),
      child: CustomPaint(
        size: const Size.square(168),
        painter: _QrPainter(
          QrImage(QrCode(payload: QrPayload.fromString(text))),
        ),
      ),
    ),
  );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.width / image.moduleCount;
    final dark = Paint()
      ..color = AraColors.qrInk
      ..isAntiAlias = false;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var column = 0; column < image.moduleCount; column++) {
        if (image.isDark(row, column)) {
          canvas.drawRect(
            Rect.fromLTWH(column * side, row * side, side, side),
            dark,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
