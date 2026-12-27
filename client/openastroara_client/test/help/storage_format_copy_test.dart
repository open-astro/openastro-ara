import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/help/registry.dart';
import 'package:openastroara/settings/registry.dart';

/// #1148 — the storage copy states what the daemon actually does.
void main() {
  test('compression help quotes the measured CM4 cost of the shipped codec',
      () {
    final body = helpRegistry['session.storage.compression']!.body;
    expect(body, contains('0.5 s'));
    expect(body, contains('22.5 MB'));
    expect(body, isNot(contains('1.4 s')),
        reason: 'the level-3 figure; the writer runs level 1 now');
  });

  test('backup-folder copy names both frame extensions', () {
    final help = helpRegistry['session.storage.backup_stream_folder']!.body;
    final setting = settingsRegistry
        .singleWhere((s) => s.id == 'session.storage.backup_stream_folder')
        .description;
    for (final text in [help, setting]) {
      expect(text, contains('.fits'));
      expect(text, contains('.xisf'));
      expect(text, isNot(contains('profile')),
          reason: 'the extension follows each frame, not the profile');
    }
  });

  test('low-disk help sends you to the limit and names no Ara version', () {
    final help = helpRegistry['session.notifications.on_disk_space_low']!;
    expect(help.body, contains('Warn below (GB free)'));
    expect(help.body, isNot(matches(RegExp(r'v\d+\.\d+'))));
    expect(help.relatedSettings,
        contains('session.storage.min_free_disk_warn_gb'));
  });

  test('file-format copy names the stackers that need FITS', () {
    final help = helpRegistry['session.storage.file_format']!.body;
    final setting = settingsRegistry
        .singleWhere((s) => s.id == 'session.storage.file_format')
        .description;
    for (final text in [help, setting]) {
      for (final app in [
        'Astro Pixel Processor',
        'DeepSkyStacker',
        'StackingWizard',
      ]) {
        expect(text, contains(app));
      }
    }
  });
}
