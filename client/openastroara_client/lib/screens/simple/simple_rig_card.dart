import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/server.dart';
import '../../services/box_api.dart' show PutBack;
import '../../services/last_rig_service.dart';
import '../../services/multicast_lock.dart';
import '../../state/box_state.dart';
import '../../state/launch_gate_state.dart';
import '../../state/saved_server_state.dart';
import '../../state/server_state.dart';
import '../../state/settings/settings_nav.dart';
import '../../state/simple_mode_state.dart';
import '../../state/software_state.dart';
import '../../state/ws/ws_providers.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/new_box_rows.dart';
import 'companion_portrait_shell.dart' show simpleSideways;
import 'phone_sheet.dart';
import 'simple_shell.dart'
    show SimplePanel, openSimpleSettingsPage, simpleRailScale;

/// #1559 — a typed rig address: "astro-pi.local" or "192.0.2.24:5555"; the
/// port defaults to 5555. Null when there is nothing to try.
AraServer? parseRigAddress(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final colon = t.lastIndexOf(':');
  if (colon > 0 && !t.substring(0, colon).contains(':')) {
    final port = int.tryParse(t.substring(colon + 1));
    if (port == null || port <= 0 || port > 65535) return null;
    return AraServer(hostname: t.substring(0, colon), port: port);
  }
  return AraServer(hostname: t, port: 5555);
}

/// #1559 — Simple Mode's Connect to your rig card, over the wallpaper while
/// the rig link is down (a dropped link or offline planning). One list
/// (mock `design/preview/simple-no-rig-card-mock.html` B, user 2026-11-11):
/// the session's rig first with Reconnect, then every other rig found on the
/// network or saved, then Add by address. The session's rig comes back in
/// place; another rig goes through its profile box, as Change rig does.
/// A rig row narrower than this at 1x text (the address, then the button)
/// puts its button under the name; it scales with the user's text size.
const double _kRowBesideWidth = 260;

class SimpleRigCard extends ConsumerStatefulWidget {
  const SimpleRigCard({super.key, this.onClose, this.address});

  /// Folds the card back into its bar (a narrow window); null hides ×.
  final VoidCallback? onClose;

  /// The address being typed, where it outlives the card (a phone turned, a
  /// panel opened over it); else the card's own.
  final TextEditingController? address;

  @override
  ConsumerState<SimpleRigCard> createState() => _SimpleRigCardState();
}

class _SimpleRigCardState extends ConsumerState<SimpleRigCard> {
  /// Each rig found, with the scan that last saw it: "Found" means seen within
  /// the last two rescans, not once while the card was up.
  final _seen = <AraServer, int>{};
  int _scan = 0;
  late final _address = widget.address ?? TextEditingController();
  Timer? _rescan;
  late bool _addressOpen = _address.text.isNotEmpty;

  /// The keyboard comes by itself only for a field that was just asked for.
  bool _addressAsked = false;

  /// The rig being connected, while its handshake runs.
  AraServer? _connecting;

  /// That rig came from the typed address: its Connect says so.
  bool _connectingAddress = false;

  /// The rig that did not answer, for the line under the list.
  AraServer? _failed;

  /// The typed address could not be read (empty, or a bad port).
  bool _badAddress = false;

  /// Opened from the bar, whose Connect is gone: focus lands on ×.
  final _closeFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    if (widget.onClose != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _closeFocus.requestFocus();
      });
    }
    // As the first-run screen: mDNS is one-shot, so scan again while shown.
    unawaited(MulticastLock.acquire());
    _rescan = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted) return;
      setState(() => _scan++);
      ref.invalidate(discoveredServersProvider);
    });
  }

  @override
  void dispose() {
    unawaited(MulticastLock.release());
    _rescan?.cancel();
    if (widget.address == null) _address.dispose();
    _closeFocus.dispose();
    super.dispose();
  }

  Future<void> _connect(AraServer server, {required bool session}) async {
    setState(() {
      _connecting = server;
      _failed = null;
    });
    final selected = ref.read(selectedServerProvider.notifier)..select(server);
    // The first-run screen's handshake, kept alive for the await.
    final hold = ref.listenManual(serverHandshakeProvider, (_, _) {});
    try {
      final info = await ref.read(serverHandshakeProvider.future);
      if (info != null) {
        unawaited(ref.read(lastRigServiceProvider).save(LastRig(info.name, uuid: info.uuid)));
      }
      final offline = ref.read(offlineModeProvider);
      await ref.read(savedServersProvider.notifier).add(server);
      if (session && !offline) {
        // The same rig: no launch gate, just dial the link again now.
        ref.invalidate(wsEventStreamProvider);
      } else {
        // Another rig (or going online): its profile box, as Change rig.
        ref.read(offlineModeProvider.notifier).exit();
        ref.read(profileGatePassedProvider.notifier).reset();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = server);
    } finally {
      hold.close();
      selected.select(null);
      if (mounted) {
        setState(() {
          _connecting = null;
          _connectingAddress = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_updates(ref)) return const _UpdateBar();
    ref.listen(discoveredServersProvider, (_, next) {
      // AsyncData only: a rescan's loading state still carries the last rig, which is no new sighting.
      if (next case AsyncData(:final value, isLoading: false)) setState(() => _seen[value] = _scan);
    });
    final found = {
      for (final e in _seen.entries)
        if (_scan - e.value <= 2) e.key,
    };
    final l10n = context.l10n;
    final offline = ref.watch(offlineModeProvider);
    final saved = ref.watch(savedServersProvider).value ?? const <AraServer>[];
    final session = offline ? null : ref.watch(activeServerProvider);
    final others = [
      ...found.where((s) => s != session),
      ...saved.reversed.where((s) => s != session && !found.contains(s)),
    ];
    String name(AraServer s) => s.mdnsName ?? s.hostname;

    final side = simpleSideways(context, ref);
    Widget row(AraServer s, {required bool isSession}) {
      final isFound = found.contains(s);
      final busy = _connecting != null;
      return Container(
        key: Key('simple-rig-card-row-${s.hostname}:${s.port}'),
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.fromLTRB(AraSpace.s12, AraSpace.s4, AraSpace.s4, AraSpace.s4),
        // Sideways the rows are on one card.
        decoration: side ? null : BoxDecoration(
          color: AraColors.tileFill,
          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
        ),
        // The button goes under the words once beside them they'd have too
        // little room (a phone at large text), so an address never breaks
        // mid-number.
        child: LayoutBuilder(
          builder: (context, box) {
            final words = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name(s), style: kSimpleText.copyWith(fontWeight: FontWeight.w500)),
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                      text: isFound ? l10n.simpleRigFound : l10n.simpleRigSavedNotSeen,
                      style: TextStyle(color: isFound ? AraColors.linkText : AraColors.accentWarning),
                    ),
                    TextSpan(text: ' · ${s.hostname}:${s.port}'),
                  ]),
                  style: kSimpleCaption.copyWith(color: AraColors.textSecondary),
                ),
              ],
            );
            final button = isSession
                ? FilledButton(
                    key: const Key('simple-rig-card-reconnect'),
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: busy ? null : () => _connect(s, session: true),
                    child: Text(_connecting == s ? l10n.simpleRigConnecting : l10n.shellReconnect),
                  )
                : OutlinedButton(
                    key: Key('simple-rig-card-connect-${s.hostname}:${s.port}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: busy ? null : () => _connect(s, session: false),
                    child: Text(_connecting == s ? l10n.simpleRigConnecting : l10n.simpleRigConnect),
                  );
            if (box.maxWidth >= MediaQuery.textScalerOf(context).scale(_kRowBesideWidth)) {
              return Row(spacing: AraSpace.s12, children: [Expanded(child: words), button]);
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AraSpace.s4,
              children: [
                Padding(padding: const EdgeInsets.only(right: AraSpace.s8), child: words),
                Align(alignment: Alignment.centerRight, child: button),
              ],
            );
          },
        ),
      );
    }

    // No spinner: the scan never ends while the card shows, and "Looking
    // for rigs…" says it when nothing is found.
    Widget heading(String text) => Semantics(header: true, child: Text(text.toUpperCase(), style: AraText.section));

    final addAddress = TextButton(
      key: const Key('simple-rig-card-address-open'),
      onPressed: () => setState(() => _addressOpen = _addressAsked = true),
      child: Text(l10n.simpleRigAddByAddress),
    );

    final failed = _failed;
    final rows = [
      if (session != null) row(session, isSession: true),
      for (final s in others) row(s, isSession: false),
    ];
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: side ? 440 * simpleRailScale(context) : 440,
      ),
      child: SimplePanel(
        key: const Key('simple-rig-card'),
        padding: EdgeInsets.all(side ? AraSpace.s12 : AraSpace.s16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: side ? AraSpace.s8 : AraSpace.s12,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        offline ? l10n.simpleRigGoOnline : l10n.simpleRigConnectTitle,
                        style: side
                            ? PhoneSheetHeader.titleStyle
                            : kSimpleReading,
                      ),
                    ),
                  ),
                  if (widget.onClose != null)
                    IconButton(
                      key: const Key('simple-rig-card-close'),
                      focusNode: _closeFocus,
                      tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: widget.onClose,
                    ),
                ],
              ),
              if (_updateWords(ref, l10n) case final words?)
                _UpdateNote(words)
              else
              Text(
                offline || session == null ? l10n.simpleRigOfflineHint : l10n.simpleRigDropped(name(session)),
                style: side
                    ? kSimpleUnit
                    : kSimpleText.copyWith(color: AraColors.textSecondary),
              ),
              if (side)
                PhoneGroup(
                  rows: [
                    ...rows,
                    if (others.isEmpty)
                      PhoneCell(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AraSpace.s12,
                          vertical: AraSpace.s12,
                        ),
                        child: Text(l10n.simpleRigLooking, style: kSimpleUnit),
                      ),
                  ],
                )
              else ...[
              if (session != null) ...[
                heading(l10n.simpleRigThisSession),
                row(session, isSession: true),
              ],
              heading(session == null ? l10n.simpleRigRigs : l10n.simpleRigOthers),
              if (others.isEmpty)
                Text(l10n.simpleRigLooking, style: kSimpleText.copyWith(color: AraColors.textSecondary))
              else
                for (final s in others) row(s, isSession: false),
              ],
              // Sideways the two quiet buttons share a line: the card is as
              // high as the phone allows.
              NewBoxRows(
                overShell: true,
                beside: side && !_addressOpen ? addAddress : null,
              ),
              if (failed != null)
                // Announced as it appears, as the message pills are.
                Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.simpleRigNoAnswer('${failed.hostname}:${failed.port}'),
                    key: const Key('simple-rig-card-error'),
                    style: kSimpleText.copyWith(color: AraColors.errorText),
                  ),
                ),
              if (!_addressOpen) ...[
                if (!side)
                  Align(alignment: Alignment.centerLeft, child: addAddress),
              ] else
                Row(
                  spacing: AraSpace.s8,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('simple-rig-card-address'),
                        controller: _address,
                        autofocus: _addressAsked,
                        style: kSimpleText,
                        decoration: InputDecoration(
                          labelText: l10n.simpleRigAddByAddress,
                          hintText: l10n.simpleRigAddressHint,
                          errorText: _badAddress ? l10n.simpleRigAddressInvalid : null,
                          errorMaxLines: 3,
                        ),
                        onChanged: (_) {
                          if (_badAddress) setState(() => _badAddress = false);
                        },
                        onSubmitted: (_) => _connectAddress(),
                      ),
                    ),
                    OutlinedButton(
                      key: const Key('simple-rig-card-address-connect'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                      onPressed: _connecting != null ? null : _connectAddress,
                      child: Text(_connectingAddress ? l10n.simpleRigConnecting : l10n.simpleRigConnect),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _connectAddress() {
    final server = parseRigAddress(_address.text);
    setState(() => _badAddress = server == null);
    if (server == null) return;
    final session = ref.read(offlineModeProvider) ? null : ref.read(activeServerProvider);
    _connectingAddress = true;
    unawaited(_connect(server, session: server == session));
  }
}

/// #1559 — the card folded into one line beside Stop: the deck or the bar stays
/// usable, and Connect opens it.
class SimpleRigBar extends ConsumerWidget {
  const SimpleRigBar({super.key, required this.onOpen, this.focusNode});

  final VoidCallback onOpen;

  /// Connect's focus, for the shell to give back when the card closes.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (_updates(ref)) return const _UpdateBar();
    final l10n = context.l10n;
    return SimplePanel(
      key: const Key('simple-rig-bar'),
      padding: const EdgeInsets.fromLTRB(AraSpace.s12, AraSpace.s4, AraSpace.s4, AraSpace.s4),
      // Connect drops under the words when large text leaves no room beside them.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AraSpace.s8,
        runSpacing: AraSpace.s4,
        children: [
          Text(
            ref.watch(offlineModeProvider) ? l10n.simpleRigGoOnline : l10n.shellRigNotConnected,
            style: kSimpleText.copyWith(color: AraColors.accentWarning),
          ),
          FilledButton(
            key: const Key('simple-rig-bar-connect'),
            focusNode: focusNode,
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: onOpen,
            child: Text(l10n.simpleRigConnect),
          ),
        ],
      ),
    );
  }
}

/// The rig is away because its SBC gets new software: nothing to connect to, and
/// nothing to warn of.
bool _updates(WidgetRef ref) => ref.watch(rigAwayProvider) == RigAway.updates;

/// Opens Software & updates, in the look on the screen.
class _ShowUpdate extends ConsumerWidget {
  const _ShowUpdate();

  @override
  Widget build(BuildContext context, WidgetRef ref) => OutlinedButton(
    key: const Key('rig-update-show'),
    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
    onPressed: () => ref.read(simpleModeActiveProvider)
        ? openSimpleSettingsPage(context, 'app.updates')
        : openSettingsPanel(ref, 'app.updates'),
    child: Text(context.l10n.boxShow),
  );
}

/// In the place of the Connect card and of its bar while the SBC is being
/// updated: the rig comes back by itself.
class _UpdateBar extends StatelessWidget {
  const _UpdateBar();

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 440),
    child: SimplePanel(
      key: const Key('rig-update-bar'),
      padding: const EdgeInsets.fromLTRB(
        AraSpace.s12,
        AraSpace.s4,
        AraSpace.s4,
        AraSpace.s4,
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AraSpace.s12,
        runSpacing: AraSpace.s4,
        children: [
          Text(context.l10n.softwareUpdating, style: kSimpleText),
          const _ShowUpdate(),
        ],
      ),
    ),
  );
}

/// Why an update is the reason that the rig does not answer, or null: it went
/// back to the old versions, or the SBC fell silent in the middle of it.
String? _updateWords(WidgetRef ref, AppLocalizations l10n) {
  if (ref.watch(offlineModeProvider)) return null;
  final host = ref.watch(activeServerProvider)?.hostname;
  if (ref.watch(
    boxSetupsProvider.select((all) => all[host]?.lost ?? false),
  )) {
    return l10n.softwareLost;
  }
  return switch (ref.watch(softwareProvider.select((s) => s.putBack))) {
    PutBack.done => '${l10n.softwareFailed}. ${l10n.softwareBack}',
    PutBack.failed => '${l10n.softwareFailed}. ${l10n.softwareNotBack}',
    _ => null,
  };
}

/// [_updateWords] on the Connect card, with the way to the page.
class _UpdateNote extends StatelessWidget {
  const _UpdateNote(this.words);

  final String words;

  @override
  Widget build(BuildContext context) => Row(
    key: const Key('rig-update-note'),
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AraSpace.s12,
    children: [
      Expanded(child: Text(words, style: kSimpleText)),
      const _ShowUpdate(),
    ],
  );
}
