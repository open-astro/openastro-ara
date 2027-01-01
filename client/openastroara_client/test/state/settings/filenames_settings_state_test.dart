import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/section_load.dart';

import 'package:openastroara/state/settings/filenames_settings_state.dart';

void main() {
  group('FilenamesSettingsNotifier', () {
    late ProviderContainer container;
    setUp(() async {
      container = ProviderContainer();
      await loadSection(container, filenamesSettingsProvider, 'filenames');
    });
    tearDown(() => container.dispose());

    test('defaults', () {
      final s = container.read(filenamesSettingsProvider).value!;
      expect(s.dateSeparator, DateSeparator.forwardSlash);
      expect(s.compressDarksAndBias, isTrue);
    });

    test('setCompressDarksAndBias toggles independently', () {
      final n = container.read(filenamesSettingsProvider.notifier);
      n.setCompressDarksAndBias(false);
      expect(
        container.read(filenamesSettingsProvider).value!.compressDarksAndBias,
        isFalse,
      );
      // dateSeparator unchanged.
      expect(
        container.read(filenamesSettingsProvider).value!.dateSeparator,
        DateSeparator.forwardSlash,
      );
    });
  });
}
