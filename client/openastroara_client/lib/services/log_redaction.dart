/// §54.6 always-blacklisted patterns, applied to the client log on export.
///
/// The daemon's bug-report bundle is downloaded from the daemon, so anything
/// the daemon strips never sees `client-errors.log`: the client writes that
/// file itself, beside the ZIP (#1112). The same blacklist therefore runs
/// here, on the way out. It is not user-toggleable and it is deliberately
/// narrow — credentials only. Hostnames, paths and coordinates stay in the
/// file, as §54.1 wants: the user reviews the export before sharing it.
///
/// `everything: true` is for the log beside a bundle the user asked to redact
/// (§54.5): user names in paths, private addresses and computer names go too,
/// by the same patterns and placeholders as the daemon's `BugReportRedactor`
/// (which has more, for what only the rig's own logs hold), so the ZIP and the
/// file beside it keep the same promise. Change both.
class LogRedaction {
  LogRedaction._();

  static const tokenPlaceholder = '[REDACTED-TOKEN]';
  static const keyPlaceholder = '[REDACTED-KEY]';
  static const userPlaceholder = '[REDACTED-USER]';
  static const ipPlaceholder = '[REDACTED-IP]';
  static const hostPlaceholder = '[REDACTED-HOST]';

  /// Line-local patterns. Order matters only for readability: each is
  /// applied to the whole line, so an overlap just redacts twice.
  static final List<RegExp> _lineRules = [
    // Our own header, in any casing, with or without a colon-space, and in
    // the `x-ara-token: [value]` form Dio's Headers.toString() prints.
    RegExp(
      r'(x-ara-token\s*[:=]\s*\[?)[A-Za-z0-9_\-.]{8,}',
      caseSensitive: false,
    ),
    RegExp(
      r'(x-openastroara-token\s*[:=]\s*\[?)[A-Za-z0-9_\-.]{8,}',
      caseSensitive: false,
    ),
    // Authorization: Bearer <jwt or opaque>
    RegExp(r'(\bBearer\s+)[A-Za-z0-9_\-.+/=]{20,}'),
    // Query-string token=… (the DSS route cannot set a header, #1143).
    RegExp(r'([?&]token=)[A-Za-z0-9_\-.]{8,}', caseSensitive: false),
    // Vendor key prefixes that someone may have in their environment.
    RegExp(r'(?<![A-Za-z0-9])(sk_(?:live|test)?_?)[A-Za-z0-9]{8,}'),
    RegExp(r'(?<![A-Za-z0-9])(gh[pousr]_)[A-Za-z0-9]{20,}'),
    RegExp(r'(?<![A-Za-z0-9])(github_pat_)[A-Za-z0-9_]{20,}'),
    RegExp(r'(?<![A-Za-z0-9])(xox[bapors]-)[A-Za-z0-9\-]{10,}'),
    RegExp(r'(?<![A-Za-z0-9])(AKIA)[A-Z0-9]{16}'),
  ];

  /// A base64-looking run of 32+ characters ending in `=` padding, in the
  /// standard or the URL-safe alphabet (§54.6 writes the latter). Kept
  /// separate because it has no prefix to preserve.
  static final RegExp _base64Rule = RegExp(
    r'(?<![A-Za-z0-9+/_-])[A-Za-z0-9+/_-]{32,}={1,2}(?![A-Za-z0-9+/_=-])',
  );

  /// `/home/<user>`, `/Users/<user>`, whether or not the path goes on after
  /// the name; also after `file://` as in a stack trace, and after an escape
  /// (`\n`, `\u0027`) as in a JSON answer of the daemon.
  static final RegExp _posixUser = RegExp(
    r'''((?<=^|[\s"'=:(\[,]|file://|\\(?:[nrt]|u[0-9A-Fa-f]{4}))/(?:home|Users)/)[^/\\\s"'<>|,;:()\[\]{}]+''',
  );

  /// `C:\Users\<user>`. A name may hold spaces, which only show as part of it
  /// when the path goes on or stands in quotes.
  static final RegExp _windowsUser = RegExp(
    r'''([A-Z]:\\{1,2}Users\\{1,2})(?:[^\\/:*?"<>|\r\n]+(?=\\)|(?<=["'][A-Z]:\\{1,2}Users\\{1,2})[^\\/:*?"<>|\r\n]+?(?=["'](?!\w))|[^\\/:*?"<>|\s',;()\[\]{}]+)''',
    caseSensitive: false,
  );

  static const _octet = r'(?:25[0-5]|2[0-4]\d|[01]?\d?\d)';

  static const _versionWord =
      r'(?:(?<!\b(?:con|di|in|re))versions?|(?<!-)\bv(?:er)?\.?)';

  /// The RFC 1918 ranges; a public address is one the user chose to publish.
  /// Only `10.x` can be a version instead: with a fifth part, or right after a
  /// version word (not "conversion", not the option in `curl -v`) unless a
  /// port follows it.
  static final RegExp _privateIp = RegExp(
    r'(?<!\d)(?:(?<!\d\.)(?:(?<!'
    '$_versionWord'
    r'''["'\s:=]{0,4})|(?=[\d.]+:\d))10(?:\.'''
    '$_octet'
    r'){3}(?!\.?\d)|(?:192\.168|172\.(?:1[6-9]|2\d|3[01]))(?:\.'
    '$_octet'
    r'){2}(?!\d))',
    caseSensitive: false,
  );

  /// Every label of a LAN name (`.local`, `.lan`, …); the suffix stays.
  static final RegExp _lanHost = RegExp(
    r'\b(?:[a-z0-9][a-z0-9-]{0,62}\.)+(local|lan|localdomain|home\.arpa|fritz\.box)\b',
    caseSensitive: false,
  );

  /// A name without a dot is a LAN name too, but reads like any other word:
  /// only where a host must stand, in a URL, in Dart's socket errors
  /// (`Failed host lookup: 'name'`, `address = name, port = 5555`,
  /// `host: name, port: 5555`) and in the daemon's (`Connection refused
  /// (name:port)`, `the guider at name:port`). The last also fits a time (`at
  /// 2026-10-28T20:00`), a source line (`at main.cpp:42`) and a USB port (`on
  /// usb-0000:01:00.0`): those stay.
  static final RegExp _bareHost = RegExp(
    r'''((?:https?|wss?)://|Failed host lookup: '|\baddress = |\bhost: (?=[\w-]+(?:, port: |:\d)))(?!localhost\b)[\w-]+(?=[:/\s"'\\?#,;)\]]|\.?(?:\s|$))|(\()(?!localhost\b)[a-z][\w-]*(?=:(?:80|\d{3,5})\))|(\b(?:at|to|from|on|by|host|server|camera|started:|skipped:) )(?!localhost\b|'''
    '$_notAHost'
    r')(?=[\d.-]*[a-z_])[\w.-]+(?=:\d{2,5}\b)',
    caseSensitive: false,
  );

  static const _notAHost =
      r'\d{4}-\d\d-\d\dT\d\d:|(?:usb|pci)-?\d{4}:|[\w.-]+\.(?:c|cpp|cs|dart|h|hpp|js):';

  static final RegExp _beginKey = RegExp(
    r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----',
  );
  static final RegExp _endKey = RegExp(r'-----END [A-Z0-9 ]*PRIVATE KEY-----');

  /// Redacts the credential-shaped substrings of one line. Pure; the
  /// multi-line private-key rule lives in [LineRedactor]. With [everything]
  /// the names and addresses go as well.
  static String redactLine(String line, {bool everything = false}) {
    var out = line;
    for (final rule in _lineRules) {
      out = out.replaceAllMapped(rule, (m) => '${m[1]}$tokenPlaceholder');
    }
    out = out.replaceAll(_base64Rule, tokenPlaceholder);
    if (!everything) return out;
    return out
        .replaceAllMapped(_posixUser, (m) => '${m[1]}$userPlaceholder')
        .replaceAllMapped(_windowsUser, (m) => '${m[1]}$userPlaceholder')
        .replaceAll(_privateIp, ipPlaceholder)
        .replaceAllMapped(_lanHost, (m) => '$hostPlaceholder.${m[1]}')
        .replaceAllMapped(_bareHost, (m) => '${m[1] ?? m[2] ?? m[3]}$hostPlaceholder');
  }

  /// Redacts a whole text, including private-key blocks that span lines.
  /// Newlines are preserved as `\n`.
  static String redactText(String text, {bool everything = false}) {
    final r = LineRedactor(everything: everything);
    final lines = text.split('\n');
    final out = <String>[];
    for (final line in lines) {
      final kept = r.push(line);
      if (kept != null) out.add(kept);
    }
    return out.join('\n');
  }
}

/// Stateful line filter: swallows the inside of a PEM private-key block and
/// replaces the whole block with one placeholder line. Everything else goes
/// through [LogRedaction.redactLine]. Returns null for a line that is dropped.
class LineRedactor {
  LineRedactor({this.everything = false});

  /// See [LogRedaction.redactLine].
  final bool everything;
  bool _inKey = false;

  /// A line that starts a new log entry ([ClientErrorLog.entryMarker]) ends
  /// an unterminated key block: a key cut by the entry byte cap would
  /// otherwise hide every later entry in the export.
  static bool _isEntryStart(String line) => line.startsWith('=== ');

  String? push(String line) {
    if (_inKey) {
      if (LogRedaction._endKey.hasMatch(line)) {
        _inKey = false;
        return null;
      }
      if (!_isEntryStart(line)) return null;
      _inKey = false;
      // fall through: the marker line itself is kept
    }
    if (LogRedaction._beginKey.hasMatch(line)) {
      // A one-line key (BEGIN … END on the same line) closes immediately.
      _inKey = !LogRedaction._endKey.hasMatch(line);
      return LogRedaction.keyPlaceholder;
    }
    return LogRedaction.redactLine(line, everything: everything);
  }
}
