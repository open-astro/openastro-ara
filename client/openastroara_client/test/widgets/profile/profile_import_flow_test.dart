import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/profile_share_import_preview.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/widgets/profile/profile_import_flow.dart';

/// §70 / #1150 — every branch of the picked-file size gate, and the import
/// flow's picker seam (cancel, picker failure, oversized pick) without the real
/// FilePicker plugin.
final class _File extends PlatformFile {
  _File({required this.uri, required this.reportedLength});
  final int? reportedLength;
  @override
  final Uri uri;
  @override
  String get name => uri.pathSegments.isEmpty ? 'share' : uri.pathSegments.last;
  // The flow never touches the XFile view; readProfileShare reads by path.
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => reportedLength;
  @override
  Future<int?> length() async => reportedLength;
  @override
  Future<Uint8List> readAsBytes() async => Uint8List(0);
  @override
  Stream<Uint8List> readAsByteStream() => const Stream.empty();
}

class _NoopApi extends ProfileApi {
  _NoopApi() : super(const AraServer(hostname: 'test', port: 1));
}

/// A rig that takes every share.
class _ShareApi extends _NoopApi {
  @override
  Future<ProfileShareImportPreview> importPreview(Map<String, dynamic> manifest) async => ProfileShareImportPreview(
    importToken: 't',
    profileName: 'Setup B',
    droppedFields: [if (manifest['short'] != true) 'site'],
    expiresUtc: manifest['short'] == true ? null : DateTime.utc(2000),
  );
  @override
  Future<String> importCommit(String importToken) async => 'id';
}

void main() {
  group('readProfileShare', () {
    final small = List<int>.filled(16, 1);

    test('reads a small share from its path', () async {
      final r = await readProfileShare(
        _File(uri: Uri.file('/tmp/share.json'), reportedLength: 16),
        readBytes: (path) async {
          expect(path, endsWith('share.json')); // Windows gives \tmp\share.json
          return small;
        },
      );
      expect(
        r,
        isA<ProfileShareReadOk>().having((o) => o.bytes, 'bytes', small),
      );
    });

    test('a length the picker could not determine is unreadable, not "small enough"', () async {
      final r = await readProfileShare(
        _File(uri: Uri.file('/tmp/share.json'), reportedLength: null),
        readBytes: (_) async => fail('must not read'),
      );
      expect(r, isA<ProfileShareUnreadable>());
    });

    test('a file over the ceiling is refused before it is read', () async {
      final r = await readProfileShare(
        _File(
          uri: Uri.file('/tmp/big.bin'),
          reportedLength: maxProfileShareBytes + 1,
        ),
        readBytes: (_) async => fail('must not read'),
      );
      expect(r, isA<ProfileShareTooLarge>());
    });

    test('a pick with no file path is unreadable', () async {
      final r = await readProfileShare(
        _File(
          uri: Uri.parse('content://downloads/share.json'),
          reportedLength: 16,
        ),
        readBytes: (_) async => small,
      );
      expect(r, isA<ProfileShareUnreadable>());
    });

    test('a read failure is unreadable', () async {
      final r = await readProfileShare(
        _File(uri: Uri.file('/tmp/share.json'), reportedLength: 16),
        readBytes: (_) async => throw const FileSystemException('gone'),
      );
      expect(r, isA<ProfileShareUnreadable>());
    });

    test(
      'a file that grew past the ceiling after the length check is refused',
      () async {
        final r = await readProfileShare(
          _File(uri: Uri.file('/tmp/share.json'), reportedLength: 16),
          readBytes: (_) async => List<int>.filled(maxProfileShareBytes + 1, 0),
        );
        expect(r, isA<ProfileShareTooLarge>());
      },
    );
  });

  group('runProfileImportFlow picker seam', () {
    Future<void> pump(
      WidgetTester tester,
      Future<PlatformFile?> Function(String title) picker, {
      ProfileApi? api,
      bool noRig = false,
      Locale? locale,
    }) async {
      final original = profileSharePicker;
      profileSharePicker = picker;
      addTearDown(() => profileSharePicker = original);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [profileApiProvider.overrideWithValue(noRig ? null : api ?? _NoopApi())],
          child: MaterialApp(
            locale: locale,
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => ElevatedButton(
                  onPressed: () => runProfileImportFlow(context, ref),
                  child: const Text('import'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('import'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('cancelling the picker does nothing', (tester) async {
      await pump(tester, (_) async => null);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a picker failure is a snackbar, not an unhandled error', (
      tester,
    ) async {
      await pump(tester, (_) async => throw Exception('sandbox denied'));
      expect(
        find.textContaining("Couldn't open the file picker"),
        findsOneWidget,
      );
    });

    testWidgets('an oversized pick is refused with the size message', (
      tester,
    ) async {
      await pump(
        tester,
        (_) async => _File(
          uri: Uri.file('/tmp/big'),
          reportedLength: maxProfileShareBytes + 1,
        ),
      );
      expect(
        find.text('That file is too large to be a profile share.'),
        findsOneWidget,
      );
    });

    testWidgets('the import is in Brazilian Portuguese, from the file picker to the end (#1751)', (tester) async {
      const pt = Locale('pt', 'BR');
      final dir = Directory.systemTemp.createTempSync('share');
      addTearDown(() => dir.deleteSync(recursive: true));
      _File share(String text) {
        final file = File('${dir.path}/share.json')..writeAsStringSync(text);
        return _File(uri: file.uri, reportedLength: text.length);
      }

      // The picked file is read from the disk in real time: wait for what comes of it, however slow the machine is.
      Future<void> shows(Finder words) async {
        for (var i = 0; i < 500 && words.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        await tester.pump(const Duration(milliseconds: 500));
        expect(words, findsOneWidget);
      }

      Future<void> said(
        String words,
        Future<PlatformFile?> Function(String title) picker, {
        bool noRig = false,
        ProfileApi? api,
      }) async {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => pump(tester, picker, noRig: noRig, api: api, locale: pt));
        await shows(find.textContaining(words));
      }

      String? title;
      await said('Conecte-se ao seu setup primeiro para importar um perfil.', (_) async => null, noRig: true);
      await said('Não foi possível abrir o seletor de arquivos', (t) async {
        title = t;
        throw Exception('sandbox denied');
      });
      expect(title, 'Escolha um arquivo de perfil compartilhado');
      await said(
        'Esse arquivo é grande demais para ser um perfil compartilhado.',
        (_) async => _File(uri: Uri.file('/tmp/big'), reportedLength: maxProfileShareBytes + 1),
      );
      await said(
        'Não foi possível ler o arquivo escolhido.',
        (_) async => _File(uri: Uri.file('/tmp/x'), reportedLength: null),
      );
      await said('Esse arquivo não é um perfil compartilhado.', (_) async => share('not json'));

      await said('Importar este perfil compartilhado como um novo modelo?', (_) async => share('{"short": true}'),
          api: _ShareApi());
      await said('Esta prévia expirou', (_) async => share('{}'), api: _ShareApi());
      expect(find.text('Importar "Setup B"?'), findsOneWidget);
      expect(find.text('Você configura estes itens depois de importar:'), findsOneWidget);
      expect(find.text('Cancelar'), findsOneWidget);
      await tester.tap(find.text('Importar'));
      await shows(find.text('"Setup B" importado — ative-o e depois configure seus dispositivos no assistente.'));
    });

    testWidgets('an unreadable pick says so', (tester) async {
      await pump(
        tester,
        (_) async => _File(uri: Uri.file('/tmp/x'), reportedLength: null),
      );
      expect(find.text("Couldn't read the selected file."), findsOneWidget);
    });
  });
}
