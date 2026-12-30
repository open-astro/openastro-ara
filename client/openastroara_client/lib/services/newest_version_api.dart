import 'dart:convert';
import 'dart:io';

import '../version/ara_version.dart';

/// The address that says which version of the app is the newest (#2399). Never
/// change it: old apps ask the same address for as long as they are in use. A
/// maintainer updates the file there after each release (docs/RELEASES.md).
const String kNewestVersionAddress = 'https://updates.openastro.net/ara.json';

/// Where a person gets a newer version (docs/INSTALL_APP.md). Fixed here: the
/// answer of [kNewestVersionAddress] can not send anybody to another page.
const String kDownloadPage =
    'https://github.com/open-astro/openastro-ara/releases';

/// The longest answer that is read.
const int kNewestVersionMaxBytes = 4096;

/// Asks [address] for the newest versions: `{"stable": "0.9.0", "beta":
/// "0.10.0-beta.1"}`, either may be missing. Empty without internet, after
/// [limit], and for an answer it does not understand: never an error.
///
/// The request says nothing about the person or the rig, not even which app
/// asks: no User-Agent, no query, no cookie. It goes to [address] alone, so a
/// redirect is not followed.
Future<Set<AraVersion>> askNewestVersions(
  Uri address, {
  Duration limit = const Duration(seconds: 10),
}) async {
  final client = HttpClient()
    ..userAgent = null
    // A packed answer could be far longer than what comes over the line.
    ..autoUncompress = false;
  try {
    return await _ask(client, address).timeout(limit);
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return const {};
  } finally {
    client.close(force: true);
  }
}

Future<Set<AraVersion>> _ask(HttpClient client, Uri address) async {
  final request = await client.getUrl(address);
  request
    ..followRedirects = false
    ..headers.removeAll(HttpHeaders.acceptEncodingHeader);
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) return const {};
  final bytes = <int>[];
  await for (final part in response) {
    bytes.addAll(part);
    if (bytes.length > kNewestVersionMaxBytes) return const {};
  }
  final answer = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  return {
    for (final key in ['stable', 'beta'])
      if (answer[key] case final String version)
        ?AraVersion.tryParse(version),
  };
}
