import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../screens/setup/setup_box_screen.dart';
import '../screens/simple/companion_portrait_shell.dart' show simpleSideways;
import '../screens/simple/phone_sheet.dart' show PhoneGroup;
import '../state/box_state.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';
import 'page_with_stop.dart' show AraPageRoute;

/// Where a person picks or adds a rig: a row for each new SBC on the network,
/// with Set up, and for each whose set-up runs. Under them the quiet way to
/// another one ([quiet]), which searches the whole network.
class NewBoxRows extends ConsumerWidget {
  const NewBoxRows({
    super.key,
    this.overShell = false,
    this.quiet = true,
    this.beside,
    this.onPick,
  });

  /// The set-up page covers a shell, so it brings that look's Emergency Stop.
  final bool overShell;
  final bool quiet;

  /// Another quiet button, on the same line as this one where there is room.
  final Widget? beside;

  /// Null: opens the set-up page.
  final ValueChanged<FoundBox>? onPick;

  void _open(BuildContext context, [FoundBox? box]) {
    if (box != null && onPick != null) return onPick!(box);
    Widget page(BuildContext _) => SetupBoxScreen(box: box);
    Navigator.of(context).push<void>(
      overShell
          ? AraPageRoute(builder: page)
          : MaterialPageRoute(builder: page),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final running = {
      for (final s in ref.watch(boxSetupsProvider).values)
        if (s.running && !s.update) s.box.host: s.box,
    };
    final boxes = [
      ...running.values,
      for (final box in ref.watch(newBoxesProvider))
        if (!running.containsKey(box.host)) box,
    ];

    Widget row(FoundBox box) {
      final runs = running.containsKey(box.host);
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          AraSpace.s12,
          AraSpace.s8,
          AraSpace.s8,
          AraSpace.s8,
        ),
        // The button goes under the words where large text leaves no room.
        child: Wrap(
          key: Key('new-box-${box.host}'),
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AraSpace.s12,
          runSpacing: AraSpace.s4,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                runs ? l10n.boxSettingUp(box.label) : l10n.boxFound(box.label),
                style: kSimpleText.copyWith(fontWeight: FontWeight.w500),
              ),
            ),
            FilledButton(
              key: Key('new-box-set-up-${box.host}'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => _open(context, box),
              child: Text(runs ? l10n.boxShow : l10n.boxSetUp),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        if (boxes.isNotEmpty && simpleSideways(context, ref))
          PhoneGroup(rows: [for (final box in boxes) row(box)])
        else
          for (final box in boxes)
            DecoratedBox(
              decoration: BoxDecoration(
                color: AraColors.tileFill,
                borderRadius: BorderRadius.circular(AraRadius.simplePanel),
              ),
              child: row(box),
            ),
        if (quiet)
          Wrap(
            children: [
              TextButton(
                key: const Key('new-box-open'),
                onPressed: () => _open(context),
                child: Text(l10n.boxSetUpNew),
              ),
              ?beside,
            ],
          ),
      ],
    );
  }
}
