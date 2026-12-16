import 'package:material_ui/material_ui.dart';

/// [top] with a [list] that fills the rest of the page and scrolls on its own.
/// Where [top] would leave the list no room (a phone), the page scrolls as a
/// whole and the list takes nearly a screen of it.
class TopOverList extends StatelessWidget {
  const TopOverList({super.key, required this.top, required this.list});

  final List<Widget> top;
  final Widget list;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) =>
        box.maxWidth < 600 ||
            box.maxHeight < MediaQuery.textScalerOf(context).scale(440)
        ? ListView(
            children: [
              ...top,
              SizedBox(height: box.maxHeight * 0.9, child: list),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...top,
              Expanded(child: list),
            ],
          ),
  );
}
