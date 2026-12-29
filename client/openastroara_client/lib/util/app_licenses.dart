import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Flutter's licenses page over LicenseRegistry. The build tooling registers
/// every bundled package's LICENSE; [registerBundledAssetLicenses] adds the
/// bundled files that are not packages.
void showAppLicenses(BuildContext context, String? version) {
  showLicensePage(
    context: context,
    applicationName: 'OpenAstro Ara',
    applicationVersion: version,
    applicationLegalese:
        'Client: AGPL-3.0 · Ara: MPL-2.0\nForked from N.I.N.A. (MPL-2.0)',
  );
}

/// The credits of the planetarium, the sky catalogs and the fonts. The wording
/// follows NOTICE.md and the notes beside the files. A file whose licence those
/// do not state gets its source only: never guess a licence here.
const Map<String, List<String>> _assetCredits = {
  'Stellarium Web Engine': [
    'Copyright (c) 2022 Stellarium Labs SRL. Licensed under the GNU Affero General Public License, version 3. The full text is below.',
    'OpenAstro Ara ships a changed build. Its complete source, with the libraries built into it (folder ext_src): https://github.com/open-astro/stellarium-web-engine (tag ara-v2)',
    'Original project: https://github.com/Stellarium/stellarium-web-engine',
  ],
  'Libraries in the Stellarium Web Engine': [
    'ERFA, inih, json-parser, libtess2, MD4C, NanoVG, SGP4, stb, uthash, WebP, zlib and the Noto Sans font are built into the engine. Their notices are below.',
  ],
  'Stellarium sky data': [
    'The stars, deep-sky objects, comets, minor planets, satellites and pictures of the planetarium are the test data of the Stellarium Web Engine: https://github.com/Stellarium/stellarium-web-engine',
    'Comet and minor planet orbits: Minor Planet Center.',
    'Moon picture: Oleg Pluton a.k.a. Helleformer, CC BY 4.0, https://creativecommons.org/licenses/by/4.0/. Made from NASA data in the public domain.',
    'Sun picture: Stellarium.',
    'Milky Way picture: based on the Milky Way texture of Stellarium.',
    'Horizon picture: the Guéreins landscape of Stellarium, made darker and less colorful for OpenAstro Ara.',
  ],
  'Stellarium Western sky culture': [
    "By Stellarium's team. Text and data: CC BY-SA, https://creativecommons.org/licenses/by-sa/",
    'Constellation illustrations by Johan Meuris: Free Art License, https://artlibre.org/licence/lal/en/',
  ],
  'OpenNGC': [
    'The NGC and IC catalog by Mattia Verga: https://github.com/mattiaverga/OpenNGC',
    'Licensed under CC BY-SA 4.0: https://creativecommons.org/licenses/by-sa/4.0/',
    "Changed for OpenAstro Ara: M 40, M 45, C 41 and C 99 are added from OpenNGC's addendum, and the rows of NGC 869 and NGC 5866 are edited. The changed catalog has the same licence.",
  ],
  'Deep-sky catalogs from VizieR': [
    'These catalogs come from VizieR (CDS, Strasbourg Observatory, France) and are converted to the OpenNGC columns.',
    'Source: CDS/VizieR. Terms: https://cds.unistra.fr/legals/',
    'Sharpless (Sh2): Sharpless 1959, ApJS 4, 257. The row of Sh2-155 is edited.',
    'RCW: Rodgers, Campbell & Whiteoak 1960, MNRAS 121, 103 (VizieR VII/216), with the constellation boundaries of Roman 1987 (VizieR VI/42) and names from SIMBAD, operated at CDS, Strasbourg, France.',
    'Lynds dark nebulae (LDN): Lynds 1962, ApJS 7, 1.',
    'Barnard dark objects: Barnard 1927, via Dobek 2011.',
    'van den Bergh reflection nebulae (vdB): van den Bergh 1966, AJ 71, 990.',
    'Abell planetary nebulae: Acker et al. 1992, SECGPN.',
    'Arp peculiar galaxies: Arp 1966, ApJS 14, 1; Webb 1996.',
  ],
  'Galactic Wolf-Rayet Catalogue': [
    'By P. Crowther, University of Sheffield: http://pacrowther.staff.shef.ac.uk/WRcat/',
    'Rosslowe & Crowther 2015, MNRAS 447, 2322, and the references of each row. Converted to the OpenNGC columns.',
  ],
  'Roboto font': [
    'Copyright 2011 Google Inc. All Rights Reserved. Designed by Christian Robertson. Licensed under the Apache License, Version 2.0. The full text is below.',
  ],
  'Material Icons font': [
    'Copyright 2019 Google LLC. All Rights Reserved. The font comes with Flutter.',
  ],
};

/// The full licence texts that ship beside the files they cover.
const Map<String, String> _licenceTexts = {
  'Stellarium Web Engine': 'assets/stellarium/LICENSE-AGPL-3.0.txt',
  'Libraries in the Stellarium Web Engine': 'assets/stellarium/LICENSES-engine-libraries.txt',
  'Roboto font': 'assets/stellarium/static/fonts/LICENSE-Apache-2.0.txt',
};

/// Lists the bundled files that are not packages on the licenses page.
void registerBundledAssetLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final MapEntry(key: name, value: credits) in _assetCredits.entries) {
      yield LicenseEntryWithLineBreaks([name], credits.join('\n\n'));
      if (_licenceTexts[name] case final asset?) {
        final String text;
        try {
          text = await rootBundle.loadString(asset);
        } catch (e) {
          debugPrint('The licence text $asset is missing: $e');
          continue; // The credit above still names the licence.
        }
        yield LicenseEntryWithLineBreaks([name], text);
      }
    }
  });
}
