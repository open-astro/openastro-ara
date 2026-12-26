import 'package:openastroara/state/software_state.dart';

class _Idle extends SoftwareNotifier {
  @override
  Software build() => const Software();
}

/// For a widget on its own whose rig is on no SBC that a test plays: no update
/// waits or runs there, and no lost link waits for that answer.
List<Object> noUpdate() => [
  softwareProvider.overrideWith(_Idle.new),
  rigAwayProvider.overrideWithValue(null),
];
