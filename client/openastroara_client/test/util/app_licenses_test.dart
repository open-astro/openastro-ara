import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/util/app_licenses.dart';

/// The licenses page lists the bundled files that are not packages.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final listed = <String, String>{};

  setUpAll(() async {
    registerBundledAssetLicenses();
    await for (final e in LicenseRegistry.licenses) {
      final text = e.paragraphs.map((p) => p.text).join('\n');
      for (final name in e.packages) {
        listed[name] = '${listed[name] ?? ''}\n$text';
      }
    }
  });

  void expectCredits(String name, List<String> parts) {
    expect(listed, contains(name));
    for (final part in parts) {
      expect(listed[name], contains(part));
    }
  }

  test('the licenses page has the Stellarium engine, its source and the full AGPL text', () {
    expectCredits('Stellarium Web Engine', [
      'Stellarium Labs SRL',
      'https://github.com/open-astro/stellarium-web-engine (tag ara-v2)',
      'GNU AFFERO GENERAL PUBLIC LICENSE',
      'END OF TERMS AND CONDITIONS',
    ]);
  });

  test('the licenses page has the notices of the libraries inside the engine', () {
    expectCredits('Libraries in the Stellarium Web Engine', [
      'NumFOCUS Foundation',
      'Ben Hoyt',
      'James McLaughlin',
      'SGI FREE SOFTWARE LICENSE B',
      'Martin Mitáš',
      'Mikko Mononen',
      'Sean Barrett',
      'Troy D. Hanson',
      'Copyright (c) 2010, Google Inc.',
      'Jean-loup Gailly and Mark Adler',
      'SIL OPEN FONT LICENSE',
      'David Vallado',
    ]);
  });

  test('the licenses page has the planetarium sky data and the Moon picture licence', () {
    expectCredits('Stellarium sky data', [
      'Minor Planet Center',
      'Oleg Pluton a.k.a. Helleformer, CC BY 4.0, https://creativecommons.org/licenses/by/4.0/',
      'Milky Way picture',
      'Guéreins',
    ]);
  });

  test('the licenses page has both licences of the Western sky culture', () {
    expectCredits('Stellarium Western sky culture', [
      'CC BY-SA',
      'Johan Meuris: Free Art License',
    ]);
  });

  test('the licenses page has OpenNGC, its licence and our changes', () {
    expectCredits('OpenNGC', [
      'Mattia Verga',
      'https://creativecommons.org/licenses/by-sa/4.0/',
      'Changed for OpenAstro Ara',
    ]);
  });

  test('the licenses page has every other bundled sky catalog', () {
    expectCredits('Deep-sky catalogs from VizieR', [
      'CDS, Strasbourg',
      'Source: CDS/VizieR',
      'Sharpless 1959',
      'Rodgers, Campbell & Whiteoak 1960',
      'Lynds 1962',
      'Barnard 1927',
      'van den Bergh 1966',
      'Acker et al. 1992',
      'Arp 1966',
    ]);
    expectCredits('Galactic Wolf-Rayet Catalogue', ['P. Crowther', 'Rosslowe & Crowther 2015']);
  });

  test('the licenses page has the bundled fonts and the full Apache text', () {
    expectCredits('Roboto font', ['Copyright 2011 Google Inc.', 'END OF TERMS AND CONDITIONS']);
    expectCredits('Material Icons font', ['Copyright 2019 Google LLC']);
  });

  test('the app adds the bundled credits when it starts', () {
    expect(File('lib/main.dart').readAsStringSync(), contains('\n  registerBundledAssetLicenses();'));
  });
}
