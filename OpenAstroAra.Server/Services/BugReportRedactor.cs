#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;
using System.Collections.Frozen;
using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace OpenAstroAra.Server.Services;

/// <summary>§54.3 sharing modes for a bug-report bundle: everything, coarse GPS (~111 km), or every
/// sensitive item redacted. The wire values are the snake_case strings.</summary>
public enum BugReportSharingMode {
    Full,
    CoarseGps,
    Redacted,
}

/// <summary>
/// §54.4 — the redaction applied while a bundle is built, server-side, so the ZIP the user
/// downloads never held the sensitive items in the chosen mode. What is scrubbed (per §54.1):
/// GPS coordinates and elevation, the site, observer and time zone names, equipment serial numbers,
/// hostnames, usernames in paths, private IPv4 addresses, and notification tokens / secrets. The profile
/// is walked as JSON (so keys drive the decisions); logs and system-info are scrubbed by pattern. Nothing
/// here touches the daemon's own files: only the copies written into the bundle. The app scrubs its own
/// log beside the ZIP with the same patterns for paths, addresses and host names
/// (<c>log_redaction.dart</c>): change both.
/// </summary>
public static partial class BugReportRedactor {

    /// <summary>§54.5 placeholders. GPS is not a placeholder: coordinates stay numbers (zeroed, or rounded for
    /// coarse GPS) so the scrubbed profile.json still parses for a maintainer's tooling.</summary>
    public const string RedactedValue = "[REDACTED]";
    public const string RedactedSerial = "[REDACTED-SN]";
    public const string RedactedHost = "[REDACTED-HOST]";
    public const string RedactedUser = "[REDACTED-USER]";
    public const string RedactedIp = "[REDACTED-IP]";

    /// <summary>Parse a wire value; null/blank = <see cref="BugReportSharingMode.Full"/>; unknown = null.</summary>
    public static BugReportSharingMode? Parse(string? wire) => wire?.Trim().ToLowerInvariant() switch {
        null or "" or "full" => BugReportSharingMode.Full,
        "coarse_gps" => BugReportSharingMode.CoarseGps,
        "redacted" => BugReportSharingMode.Redacted,
        _ => null,
    };

    public static string ToWire(BugReportSharingMode mode) => mode switch {
        BugReportSharingMode.CoarseGps => "coarse_gps",
        BugReportSharingMode.Redacted => "redacted",
        _ => "full",
    };

    // Keys that hold a secret or a device identity, matched case-insensitively on the key name.
    // Both halves of every notification channel count (pushover token + user key, telegram bot token +
    // chat id), the same rule ProfileShareService applies.
    [GeneratedRegex("token|secret|password|passphrase|api_?key|webhook|user_?key|chat_?id|_key$", RegexOptions.IgnoreCase)]
    private static partial Regex SecretKey();

    [GeneratedRegex("serial", RegexOptions.IgnoreCase)]
    private static partial Regex SerialKey();

    [GeneratedRegex("^(latitude|longitude)(_deg)?$|^(lat|lon|lng)$", RegexOptions.IgnoreCase)]
    private static partial Regex CoordinateKey();

    [GeneratedRegex("^(elevation|elevation_m|altitude_m)$", RegexOptions.IgnoreCase)]
    private static partial Regex ElevationKey();

    [GeneratedRegex("host_?name|^host$|_host$|endpoint|address|_url$", RegexOptions.IgnoreCase)]
    private static partial Regex HostKey();

    // What a shared profile drops from the site (names, time zone, position), read from the section table so
    // that a field added there goes from a redacted report too. The profile writes the names in snake_case.
    private static readonly FrozenSet<string> SiteFields = ProfileSections.Site.Stripped.ToFrozenSet(StringComparer.OrdinalIgnoreCase);

    private static bool IsSiteKey(string key) => SiteFields.Contains(key.Replace("_", "", StringComparison.Ordinal));

    // /home/<user>, /Users/<user>, C:\Users\<user> — keep the shape, drop the name, whether or not the path goes
    // on after it. A path starts after a separator, a file:// or, inside serialized JSON, an escape (\n, \u0027).
    [GeneratedRegex(@"((?<=^|[\s""'=:(\[,]|file://|\\(?:[nrt]|u[0-9A-Fa-f]{4}))/(?:home|Users)/)[^/\\\s""'<>|,;:()\[\]{}]+", RegexOptions.CultureInvariant)]
    private static partial Regex PosixUserPath();

    // One or two backslashes: a Windows path inside serialized JSON (system-info, a CLEF log line) is
    // escaped as C:\\Users\\name\\. A name may hold spaces, which only show as part of it when the path goes on or
    // stands in quotes.
    [GeneratedRegex(@"([A-Za-z]:\\{1,2}Users\\{1,2})(?:[^\\/:*?""<>|\r\n]+(?=\\)|(?<=[""'][A-Za-z]:\\{1,2}Users\\{1,2})[^\\/:*?""<>|\r\n]+?(?=[""'](?!\w))|[^\\/:*?""<>|\s',;()\[\]{}]+)", RegexOptions.CultureInvariant | RegexOptions.IgnoreCase)]
    private static partial Regex WindowsUserPath();

    // RFC 1918 ranges only: a public address in a log is a deliberate remote-access config, not a LAN leak.
    // Each part is 0-255. Only 10.x can be a version instead: with a fifth part, or right after a version word
    // ("Version=10.0.0.0"; not "conversion", not the option in "curl -v") unless a port follows it.
    [GeneratedRegex(@"(?<!\d)(?:(?<!\d\.)(?:(?<!" + VersionWord + @"[""'\s:=]{0,4})|(?=[\d.]+:\d))10(?:\." + Octet + @"){3}(?!\.?\d)|(?:192\.168|172\.(?:1[6-9]|2\d|3[01]))(?:\." + Octet + @"){2}(?!\d))", RegexOptions.CultureInvariant | RegexOptions.IgnoreCase)]
    private static partial Regex PrivateIpv4();

    private const string VersionWord = @"(?:(?<!\b(?:con|di|in|re))versions?|(?<!-)\bv(?:er)?\.?)";

    private const string Octet = @"(?:25[0-5]|2[0-4]\d|[01]?\d?\d)";

    // LAN names (pi-observatory.local, astro.pi.lan): every label goes, the suffix stays so the reader sees it was a LAN name.
    [GeneratedRegex(@"\b(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,62})\.)+(local|lan|localdomain|home\.arpa|fritz\.box)\b", RegexOptions.CultureInvariant | RegexOptions.IgnoreCase)]
    private static partial Regex LanHostname();

    // A name without a dot is a LAN name too, but reads like any other word: only where a host must stand, in a
    // URL, in .NET's "Connection refused (name:port)" and in Ara's own "the guider at name:port". The last also fits a
    // time ("at 2026-10-28T20:00"), a source line ("at main.cpp:42") and a USB port ("on usb-0000:01:00.0"): those stay.
    [GeneratedRegex(@"((?:https?|wss?)://)(?!localhost\b)[\w-]+(?=[:/\s""'\\?#,;)\]]|\.?(?:\s|$))|(\()(?!localhost\b)[A-Za-z][\w-]*(?=:(?:80|\d{3,5})\))|(\b(?:at|to|from|on|by|host|server|camera|started:|skipped:) )(?!localhost\b|" + NotAHost + @")(?=[\d.-]*[A-Za-z_])[\w.-]+(?=:\d{2,5}\b)", RegexOptions.CultureInvariant)]
    private static partial Regex BareHostname();

    private const string NotAHost = @"\d{4}-\d\d-\d\dT\d\d:|(?:usb|pci)-?\d{4}:|[\w.-]+\.(?:c|cpp|cs|dart|h|hpp|js):";

    // The computers Ara's own log names (the app's in "slot granted to …", a device's or the guider's in "… at
    // {Host}:{Port}", the rig's in "mDNS advertising …"), by property in the log file, where the message holds the
    // same value once more in quotes. BugReportRedactorTest holds every message with such a field against these two patterns.
    [GeneratedRegex(@"""(?:(?:Old|New)?Hostname|Host|OldAddress|Instance|Endpoint|(?<=""Hostname"":""[^""]*"","")Holder)"":""(?!localhost["":]|[\d.:/]*"")([^""\\:\[][^""\\:]*)", RegexOptions.CultureInvariant)]
    private static partial Regex LoggedHost();

    // The same messages in the journal, which holds the console's text: no quotes, so the words around the name decide.
    [GeneratedRegex(@"slot (?:granted to|claimed by) (?<pc>" + PcName + @") \((?:dead|takeover)|takeover: (?<pc>" + PcName + @") allowed (?<pc>" + PcName + @") to take over|takeover request to (?<pc>" + PcName + @") timed out|delivered to holder (?<pc>" + PcName + @")$|claim by (?<pc>" + PcName + @") refused \S+ (?<pc>" + PcName + @") holds the slot|backup-stream slot released by (?<pc>" + PcName + @")$|frame \S+ acked by (?<pc>" + PcName + @")$|ack for frame \S+ from (?<pc>" + PcName + @") refused|mDNS advertising '(?<pc>" + PcName + @")' as |resolve PHD2 server (?<pc>" + PcName + @"): |was saved under (?!\[|[\d.]+,)(?<pc>" + PcName + @"), which no longer serves", RegexOptions.CultureInvariant)]
    private static partial Regex SpokenHost();

    private const string PcName = @"[^""\\\r\n]+?";

    // systemd's boot line, in the kernel log.
    [GeneratedRegex(@"(Hostname set to <)[^>]+", RegexOptions.CultureInvariant)]
    private static partial Regex BootHostname();

    // apt's history names the login that asked for an install.
    [GeneratedRegex(@"^(Requested-By: )[^\s(]+", RegexOptions.CultureInvariant)]
    private static partial Regex AptRequester();

    // journalctl -o short-iso: "<time> <computer> <program>[<pid>]: ...".
    [GeneratedRegex(@"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:?\d\d )\S+(?= \S)", RegexOptions.CultureInvariant)]
    private static partial Regex JournalHostname();

    // §54.6 always-blacklisted credential shapes, stripped in every mode: the daemon's own token header, bearer
    // tokens, GitHub / Stripe / Slack-style keys, and private-key blocks.
    // url-safe and standard base64 alphabets, so a padded token does not leave its tail behind the placeholder.
    [GeneratedRegex(@"(?i)(X-OpenAstroAra-Token:\s*|Bearer\s+)[A-Za-z0-9_\-.+/=]{20,}", RegexOptions.CultureInvariant)]
    private static partial Regex TokenHeader();

    [GeneratedRegex(@"\b(?:ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk_(?:live|test)_[A-Za-z0-9]{10,}|xox[abp]-[A-Za-z0-9-]{10,})\b", RegexOptions.CultureInvariant)]
    private static partial Regex KnownKeyShape();

    [GeneratedRegex(@"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----", RegexOptions.CultureInvariant)]
    private static partial Regex PrivateKeyBlock();

    /// <summary>§54.6 — credential shapes no mode may pass through; applied to every text entry in every mode.</summary>
    public static string StripCredentials(string text) {
        ArgumentNullException.ThrowIfNull(text);
        var s = TokenHeader().Replace(text, m => m.Groups[1].Value + RedactedValue);
        s = KnownKeyShape().Replace(s, RedactedValue);
        s = PrivateKeyBlock().Replace(s, RedactedValue);
        return s;
    }

    /// <summary>Scrub free text (a log file, system-info.json) for <paramref name="mode"/>. Full and
    /// coarse-GPS leave text alone: coordinates in logs are not reliably recognisable, and coarse-GPS
    /// is a profile-only promise (§54.3).</summary>
    public static string RedactText(string text, BugReportSharingMode mode) {
        ArgumentNullException.ThrowIfNull(text);
        var s = StripCredentials(text);
        if (mode != BugReportSharingMode.Redacted) {
            return s;
        }
        s = PosixUserPath().Replace(s, "$1" + RedactedUser);
        s = WindowsUserPath().Replace(s, "$1" + RedactedUser);
        s = PrivateIpv4().Replace(s, RedactedIp);
        s = LanHostname().Replace(s, RedactedHost + ".$1");
        s = BareHostname().Replace(s, "$1$2$3" + RedactedHost);
        foreach (Match logged in LoggedHost().Matches(s)) {
            s = Regex.Replace(s, "(?<=\")" + Regex.Escape(logged.Groups[1].Value) + "(?=\\\\?\"|:)", RedactedHost);
        }
        s = SpokenHost().Replace(s, HideComputers);
        s = BootHostname().Replace(s, "$1" + RedactedHost);
        s = AptRequester().Replace(s, "$1" + RedactedUser);
        return s;
    }

    // The match with every name in it replaced, last one first so that the earlier positions still hold.
    private static string HideComputers(Match sentence) => sentence.Groups["pc"].Captures.Reverse()
        .Aggregate(sentence.Value, (s, pc) => s.Remove(pc.Index - sentence.Index, pc.Length).Insert(pc.Index - sentence.Index, RedactedHost));

    /// <summary>What takes this computer's own name out of a text of a redacted bundle. Any program on the rig may
    /// log it in any place, so it goes wherever it stands as a whole word: as it is set, with the dots as dashes
    /// (the name <see cref="MdnsAdvertiser"/> gives itself) and without the domain. "openastro" leaves
    /// "openastro-guider" alone. A name that says nothing (localhost, one letter, a number) stays.</summary>
    public static Func<string, string> OwnNameRemover(string machineName) {
        ArgumentNullException.ThrowIfNull(machineName);
        var name = machineName.Trim().TrimEnd('.');
        var label = name.Split('.')[0];
        if (label.Length < 2 || !label.Any(char.IsAsciiLetter) || label.Equals(HostLocality.LocalHostName, StringComparison.OrdinalIgnoreCase)) {
            return text => text;
        }
        var forms = string.Join('|', new[] { name, name.Replace('.', '-'), label }.Select(Regex.Escape));
        // Inside serialized JSON an escape (\n, \u0027) may stand right before the name.
        var pattern = new Regex(@"(?:(?<![\w-])|(?<=\\(?:[nrt]|u[0-9A-Fa-f]{4})))(?:" + forms + @")(?![\w-])", RegexOptions.CultureInvariant | RegexOptions.IgnoreCase);
        return text => text.Contains(label, StringComparison.OrdinalIgnoreCase) ? pattern.Replace(text, RedactedHost) : text;
    }

    /// <summary>One line of the journal's <c>short-iso</c> output: <see cref="RedactText"/>, and in redacted mode
    /// the computer's name, which every such line carries after its time.</summary>
    public static string RedactJournalLine(string line, BugReportSharingMode mode) {
        var s = RedactText(line, mode);
        return mode == BugReportSharingMode.Redacted ? JournalHostname().Replace(s, "$1" + RedactedHost) : s;
    }

    /// <summary>Scrub a profile.json for <paramref name="mode"/>. Unparseable JSON is returned as text,
    /// each single "key": value pair in it scrubbed by the same rules (a list or a group under a sensitive key is
    /// not), never dropped (the bundle must still say what the profile held). Full strips §54.6 credential
    /// shapes only (and re-serializes, indented); coarse GPS also rounds latitude/longitude to whole degrees
    /// (~111 km) and zeroes elevation; Redacted zeroes them and blanks the site and observer names, secrets,
    /// serials and host-like keys too.</summary>
    public static string RedactProfileJson(string json, BugReportSharingMode mode) {
        ArgumentNullException.ThrowIfNull(json);
        // No early return for Full: §54.6 credential shapes go in every mode, which needs the walk.
        JsonNode? root;
        try {
            root = JsonNode.Parse(json);
        } catch (JsonException) {
            return RedactText(mode == BugReportSharingMode.Full ? json : JsonPair().Replace(json, m => RedactPair(m, mode)), mode);
        }
        if (root is null) {
            return json;
        }
        Walk(root, mode, null);
        return root.ToJsonString(Indented);
    }

    private static readonly JsonSerializerOptions Indented = new() { WriteIndented = true };

    // "key": "text" or "key": number in a profile that does not parse; the file may end inside the text.
    [GeneratedRegex(@"(""\w+""\s*:\s*)(?:""(?:[^""\\]|\\.)*(?:""|\\?$)|-?\d[\d.eE+-]*)", RegexOptions.CultureInvariant)]
    private static partial Regex JsonPair();

    private static string RedactPair(Match pair, BugReportSharingMode mode) {
        try {
            var alone = JsonNode.Parse("{" + pair.Value + "}")!;
            Walk(alone, mode, null);
            return alone.ToJsonString()[1..^1];
        } catch (JsonException) {
            return pair.Groups[1].Value + "\"" + RedactedValue + "\""; // cut off, so nobody can say what it is
        }
    }

    // §54.5 placeholder for a sensitive key, or null for an ordinary one.
    private static string? PlaceholderFor(string key) =>
        SerialKey().IsMatch(key) ? RedactedSerial
        : HostKey().IsMatch(key) ? RedactedHost
        : SecretKey().IsMatch(key) || IsSiteKey(key) ? RedactedValue
        : null;

    private static bool TryDouble(JsonValue value, out double d) {
        if (value.TryGetValue<double>(out d)) {
            return true;
        }
        return value.TryGetValue<string>(out var s) && double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out d);
    }

    // inherited: the placeholder of the sensitive key this node stands under ("tokens": ["…"]), or null.
    private static void Walk(JsonNode node, BugReportSharingMode mode, string? inherited) {
        switch (node) {
            case JsonObject obj:
                // Snapshot the keys: values are replaced in place while iterating.
                foreach (var key in new System.Collections.Generic.List<string>(obj.Select(kv => kv.Key))) {
                    var value = obj[key];
                    if (value is null) {
                        continue;
                    }
                    if (mode != BugReportSharingMode.Full && CoordinateKey().IsMatch(key) && value is JsonValue cv && TryDouble(cv, out var deg)) {
                        // A coordinate stays a number (a string one is rewritten as a number) so the file still parses.
                        obj[key] = mode == BugReportSharingMode.CoarseGps ? Math.Round(deg, 0, MidpointRounding.AwayFromZero) : 0.0;
                        continue;
                    }
                    if (mode != BugReportSharingMode.Full && ElevationKey().IsMatch(key) && value is JsonValue ev && TryDouble(ev, out _)) {
                        obj[key] = 0.0; // a string elevation is an elevation too
                        continue;
                    }
                    var placeholder = mode == BugReportSharingMode.Redacted ? PlaceholderFor(key) ?? inherited : null;
                    if (value is JsonValue v) {
                        if (Scrub(v, mode, placeholder) is { } scrubbed) {
                            obj[key] = scrubbed;
                        }
                    } else {
                        Walk(value, mode, placeholder);
                    }
                }
                break;
            case JsonArray arr:
                for (var i = 0; i < arr.Count; i++) {
                    if (arr[i] is JsonValue v) {
                        if (Scrub(v, mode, inherited) is { } scrubbed) {
                            arr[i] = scrubbed;
                        }
                    } else if (arr[i] is { } item) {
                        Walk(item, mode, inherited);
                    }
                }
                break;
        }
    }

    // The value to write instead, or null to leave this one as it is. An empty secret stays empty: the reader
    // learns it is unset. A serial or token stored as a number is still a serial or token.
    private static string? Scrub(JsonValue value, BugReportSharingMode mode, string? placeholder) {
        if (value.TryGetValue<string>(out var text)) {
            return placeholder is not null && text.Length > 0 ? placeholder : RedactText(text, mode); // §54.6 credentials go in every mode
        }
        return placeholder is not null && value.TryGetValue<double>(out _) ? placeholder : null;
    }
}
