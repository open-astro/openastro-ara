#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using NUnit.Framework;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Services;
using Serilog.Events;
using Serilog.Formatting.Compact;
using Serilog.Parsing;
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace OpenAstroAra.Test {

    /// <summary>§54.4 — what each sharing mode scrubs from a bundle's text and profile.</summary>
    [TestFixture]
    public class BugReportRedactorTest {

        private const string Profile = """
            {
              "site": { "name": "Backyard", "latitude_deg": 30.2672, "longitude_deg": -97.7431, "elevation_m": 149.5 },
              "notifications": { "pushover_token": "azGDORePK8gMaC0QOYAMyEEuzJnyUi", "pushover_user_key": "uQiRzpo4DXghDmr9QzzfQu27cmVRsG", "telegram_bot_token": "", "telegram_chat_id": "123456789", "email": "" },
              "guider_alpaca_host": "observatory",
              "equipment": [ { "name": "ASI2600MM", "serial_number": "1a2b3c4d", "host_name": "pi-observatory.local", "usb_serial": 12345 } ],
              "guide_site": { "latitude_deg": "30.27", "longitude_deg": "-97.74" },
              "storage": { "save_directory": "/home/joey/captures", "note": "see /Users/joey/notes" },
              "guider": { "endpoint": "192.168.1.118:4400", "pulse_ms": 500 }
            }
            """;

        [Test]
        public void Full_leaves_everything_alone_except_credential_shapes() {
            var node = JsonNode.Parse(BugReportRedactor.RedactProfileJson(Profile, BugReportSharingMode.Full))!;
            Assert.Multiple(() => {
                Assert.That(node["site"]!["latitude_deg"]!.GetValue<double>(), Is.EqualTo(30.2672));
                Assert.That(node["site"]!["elevation_m"]!.GetValue<double>(), Is.EqualTo(149.5));
                Assert.That(node["notifications"]!["pushover_token"]!.GetValue<string>(), Is.EqualTo("azGDORePK8gMaC0QOYAMyEEuzJnyUi"), "a token under a token key is not a §54.6 shape; full keeps it");
                Assert.That(node["storage"]!["save_directory"]!.GetValue<string>(), Is.EqualTo("/home/joey/captures"));
                Assert.That(node["guider"]!["endpoint"]!.GetValue<string>(), Is.EqualTo("192.168.1.118:4400"));
            });
            Assert.That(BugReportRedactor.RedactText("at /home/joey on 192.168.1.5", BugReportSharingMode.Full), Is.EqualTo("at /home/joey on 192.168.1.5"));
            var withPat = JsonNode.Parse(BugReportRedactor.RedactProfileJson("{\"note\":\"pat ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123 here\"}", BugReportSharingMode.Full))!;
            Assert.That(withPat["note"]!.GetValue<string>(), Is.EqualTo("pat [REDACTED] here"), "§54.6 applies inside the profile in full mode");
        }

        [Test]
        public void A_string_elevation_is_zeroed_too() {
            var node = JsonNode.Parse(BugReportRedactor.RedactProfileJson("{\"site\":{\"elevation_m\":\"149.5\"}}", BugReportSharingMode.CoarseGps))!;
            Assert.That(node["site"]!["elevation_m"]!.GetValue<double>(), Is.EqualTo(0.0));
        }

        [Test]
        public void Credential_shapes_are_stripped_in_every_mode() {
            // §54.6 — not user-toggleable.
            const string line = "hdr X-OpenAstroAra-Token: abcdefghijklmnopqrstuvwxyz0123 auth Bearer eyJhbGciOiJIUzI1NiJ9.payload+sig/x== pat ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123 slack xoxb-1234567890-abcdef key -----BEGIN RSA PRIVATE KEY-----\nMIIE\n-----END RSA PRIVATE KEY----- short Bearer abc";
            foreach (var mode in new[] { BugReportSharingMode.Full, BugReportSharingMode.CoarseGps, BugReportSharingMode.Redacted }) {
                var s = BugReportRedactor.RedactText(line, mode);
                Assert.That(s, Does.Not.Contain("abcdefghijklmnopqrstuvwxyz0123").And.Not.Contain("eyJhbGci").And.Not.Contain("ghp_ABC").And.Not.Contain("xoxb-").And.Not.Contain("MIIE"), mode.ToString());
                Assert.That(s, Does.Contain("X-OpenAstroAra-Token: [REDACTED]").And.Contain("Bearer [REDACTED] pat").And.Contain("short Bearer abc"), "the header name stays; a padded base64 token leaves no tail; a short bearer is not a token");
            }
        }

        [Test]
        public void Coarse_gps_rounds_coordinates_to_whole_degrees_and_drops_elevation_only() {
            var node = JsonNode.Parse(BugReportRedactor.RedactProfileJson(Profile, BugReportSharingMode.CoarseGps))!;
            Assert.Multiple(() => {
                Assert.That(node["site"]!["latitude_deg"]!.GetValue<double>(), Is.EqualTo(30.0));
                Assert.That(node["site"]!["longitude_deg"]!.GetValue<double>(), Is.EqualTo(-98.0), "nearest whole degree, ~111 km");
                Assert.That(node["site"]!["elevation_m"]!.GetValue<double>(), Is.EqualTo(0.0));
                Assert.That(node["notifications"]!["pushover_token"]!.GetValue<string>(), Is.EqualTo("azGDORePK8gMaC0QOYAMyEEuzJnyUi"), "coarse GPS keeps everything else");
                Assert.That(node["storage"]!["save_directory"]!.GetValue<string>(), Is.EqualTo("/home/joey/captures"));
            });
        }

        [Test]
        public void Redacted_scrubs_coordinates_secrets_serials_hosts_and_user_paths() {
            var node = JsonNode.Parse(BugReportRedactor.RedactProfileJson(Profile, BugReportSharingMode.Redacted))!;
            Assert.Multiple(() => {
                Assert.That(node["site"]!["latitude_deg"]!.GetValue<double>(), Is.EqualTo(0.0));
                Assert.That(node["site"]!["longitude_deg"]!.GetValue<double>(), Is.EqualTo(0.0));
                Assert.That(node["site"]!["elevation_m"]!.GetValue<double>(), Is.EqualTo(0.0));
                Assert.That(node["site"]!["name"]!.GetValue<string>(), Is.EqualTo("Backyard"), "a plain name key stays; the profile's own site name is site_name");
                Assert.That(node["notifications"]!["pushover_token"]!.GetValue<string>(), Is.EqualTo(BugReportRedactor.RedactedValue));
                Assert.That(node["notifications"]!["telegram_bot_token"]!.GetValue<string>(), Is.EqualTo(""), "an empty secret stays empty: the reader learns it is unset");
                Assert.That(node["notifications"]!["pushover_user_key"]!.GetValue<string>(), Is.EqualTo(BugReportRedactor.RedactedValue), "both halves of a channel");
                Assert.That(node["notifications"]!["telegram_chat_id"]!.GetValue<string>(), Is.EqualTo(BugReportRedactor.RedactedValue));
                Assert.That(node["guider_alpaca_host"]!.GetValue<string>(), Is.EqualTo(BugReportRedactor.RedactedHost), "a bare host name under a *_host key");
                Assert.That(node["equipment"]![0]!["serial_number"]!.GetValue<string>(), Is.EqualTo(BugReportRedactor.RedactedSerial));
                Assert.That(node["equipment"]![0]!["host_name"]!.GetValue<string>(), Is.EqualTo(BugReportRedactor.RedactedHost));
                Assert.That(node["equipment"]![0]!["usb_serial"]!.GetValue<string>(), Is.EqualTo(BugReportRedactor.RedactedSerial), "a numeric serial is a serial");
                Assert.That(node["equipment"]![0]!["name"]!.GetValue<string>(), Is.EqualTo("ASI2600MM"), "a model name is diagnostic, not sensitive");
                Assert.That(node["guide_site"]!["latitude_deg"]!.GetValue<double>(), Is.EqualTo(0.0), "a coordinate stored as a string is still a coordinate");
                Assert.That(node["storage"]!["save_directory"]!.GetValue<string>(), Is.EqualTo("/home/[REDACTED-USER]/captures"));
                Assert.That(node["storage"]!["note"]!.GetValue<string>(), Is.EqualTo("see /Users/[REDACTED-USER]/notes"));
                Assert.That(node["guider"]!["endpoint"]!.GetValue<string>(), Is.EqualTo(BugReportRedactor.RedactedHost));
                Assert.That(node["guider"]!["pulse_ms"]!.GetValue<int>(), Is.EqualTo(500), "numbers that are not coordinates are untouched");
            });
        }

        [Test]
        public void Redacted_text_scrubs_user_paths_private_ips_and_mdns_names_but_not_public_addresses() {
            var line = "profile at /home/joey/.local/share, C:\\Users\\Joey\\AppData, bridge 192.168.1.118:11111, sim 10.0.0.7, vpn 172.16.4.2, api 8.8.8.8, host pi-observatory.local, mount astro.pi.lan, sesame cds.unistra.fr";
            var scrubbed = BugReportRedactor.RedactText(line, BugReportSharingMode.Redacted);
            Assert.That(scrubbed, Is.EqualTo("profile at /home/[REDACTED-USER]/.local/share, C:\\Users\\[REDACTED-USER]\\AppData, bridge [REDACTED-IP]:11111, sim [REDACTED-IP], vpn [REDACTED-IP], api 8.8.8.8, host [REDACTED-HOST].local, mount [REDACTED-HOST].lan, sesame cds.unistra.fr"));
            // Inside serialized JSON the backslashes are doubled.
            Assert.That(BugReportRedactor.RedactText("{\"path\":\"C:\\\\Users\\\\Joey\\\\x\"}", BugReportSharingMode.Redacted), Is.EqualTo("{\"path\":\"C:\\\\Users\\\\[REDACTED-USER]\\\\x\"}"));
        }

        [Test]
        public void Unparseable_profile_falls_back_to_text_scrubbing() {
            var scrubbed = BugReportRedactor.RedactProfileJson("not json, path /home/joey/x", BugReportSharingMode.Redacted);
            Assert.That(scrubbed, Is.EqualTo("not json, path /home/[REDACTED-USER]/x"));
        }

        [Test]
        public void Redacted_removes_the_observer_and_site_names() {
            // The profile as the daemon writes it, so a renamed field cannot slip past the rule.
            var defaults = ProfileSections.Defaults;
            var profile = defaults with {
                Site = defaults.Site with {
                    SiteName = "Hilltop Observatory", ObserverName = "Sam Example", TimeZone = "Antarctica/Troll",
                    LatitudeDeg = 12.3456, LongitudeDeg = -65.4321, ElevationM = 789.5, BortleClass = 4,
                },
            };
            var json = JsonSerializer.Serialize(profile, AraJsonSerializerContext.Default.ProfileSnapshotDto);
            string[] personal = ["Hilltop", "Sam Example", "Antarctica/Troll", "12.3456", "65.4321", "789.5"];
            Assert.Multiple(() => {
                foreach (var text in personal) {
                    Assert.That(json, Does.Contain(text), "the fixture holds what the test looks for");
                }
            });

            var scrubbed = BugReportRedactor.RedactProfileJson(json, BugReportSharingMode.Redacted);
            var site = JsonNode.Parse(scrubbed)!["site"]!.AsObject();
            var fields = site.ToDictionary(kv => kv.Key.Replace("_", "", System.StringComparison.Ordinal).ToUpperInvariant(), kv => kv.Value!);
            Assert.Multiple(() => {
                foreach (var text in personal) {
                    Assert.That(scrubbed, Does.Not.Contain(text));
                }
                // Every field a shared profile drops goes from the report too, whatever the list holds later.
                foreach (var field in ProfileSections.Site.Stripped) {
                    var value = fields[field.ToUpperInvariant()];
                    Assert.That(value.ToJsonString(), Is.EqualTo("\"[REDACTED]\"").Or.EqualTo("0"), field);
                }
                Assert.That(site["bortle_class"]!.GetValue<int>(), Is.EqualTo(4), "the sky quality is not personal");
            });

            var coarse = JsonNode.Parse(BugReportRedactor.RedactProfileJson(json, BugReportSharingMode.CoarseGps))!["site"]!;
            Assert.That(coarse["site_name"]!.GetValue<string>(), Is.EqualTo("Hilltop Observatory"), "coarse GPS changes the position only");
        }

        [Test]
        public void An_empty_observer_name_stays_empty() {
            var node = JsonNode.Parse(BugReportRedactor.RedactProfileJson("{\"site\":{\"observer_name\":\"\"}}", BugReportSharingMode.Redacted))!;
            Assert.That(node["site"]!["observer_name"]!.GetValue<string>(), Is.EqualTo(""), "the reader learns that no name is set");
        }

        [Test]
        public void Text_in_a_list_or_group_under_a_secret_or_serial_key_is_scrubbed() {
            const string json = """
                {
                  "webhook_tokens": ["first-secret", ["second-secret"], ""],
                  "camera_serials": [ "SN-0001", 420042 ],
                  "known_hosts": { "alpaca_address": ["observatory"], "note": "at /home/sam/x" },
                  "bot_token": { "value": "third-secret", "enabled": true },
                  "filters": ["L", "R"]
                }
                """;
            var node = JsonNode.Parse(BugReportRedactor.RedactProfileJson(json, BugReportSharingMode.Redacted))!;
            Assert.Multiple(() => {
                Assert.That(node["webhook_tokens"]!.ToJsonString(), Is.EqualTo("[\"[REDACTED]\",[\"[REDACTED]\"],\"\"]"));
                Assert.That(node["camera_serials"]!.ToJsonString(), Is.EqualTo("[\"[REDACTED-SN]\",\"[REDACTED-SN]\"]"));
                Assert.That(node["known_hosts"]!["alpaca_address"]!.ToJsonString(), Is.EqualTo("[\"[REDACTED-HOST]\"]"));
                Assert.That(node["known_hosts"]!["note"]!.GetValue<string>(), Is.EqualTo("at /home/[REDACTED-USER]/x"));
                Assert.That(node["bot_token"]!.ToJsonString(), Is.EqualTo("{\"value\":\"[REDACTED]\",\"enabled\":true}"));
                Assert.That(node["filters"]!.ToJsonString(), Is.EqualTo("[\"L\",\"R\"]"), "an ordinary list is untouched");
            });
            var full = JsonNode.Parse(BugReportRedactor.RedactProfileJson(json, BugReportSharingMode.Full))!;
            Assert.That(full["camera_serials"]!.ToJsonString(), Is.EqualTo("[\"SN-0001\",420042]"), "full keeps them");
        }

        // The same lines as the app's own log_redaction_test.dart: both sides scrub alike.
        [TestCase("HOME=/home/sam", "HOME=/home/[REDACTED-USER]")]
        [TestCase("sudo: PWD=/home/sam ; USER=root", "sudo: PWD=/home/[REDACTED-USER] ; USER=root")]
        [TestCase("no write access to '/Users/sam', using /tmp", "no write access to '/Users/[REDACTED-USER]', using /tmp")]
        [TestCase("at main (file:///home/sam/ara/lib/main.dart:12:3)", "at main (file:///home/[REDACTED-USER]/ara/lib/main.dart:12:3)")]
        [TestCase(@"profile C:\Users\Sam", @"profile C:\Users\[REDACTED-USER]")]
        [TestCase(@"open C:\Users\Sam Example\AppData\ara.log", @"open C:\Users\[REDACTED-USER]\AppData\ara.log")]
        [TestCase(@"path = 'C:\Users\Sam Example', errno = 5", @"path = 'C:\Users\[REDACTED-USER]', errno = 5")]
        [TestCase(@"path = 'C:\Users\Sam O'Example'", @"path = 'C:\Users\[REDACTED-USER]'")]
        [TestCase(@"{""path"":""C:\\Users\\Sam Example"",""size"":5}", @"{""path"":""C:\\Users\\[REDACTED-USER]"",""size"":5}")]
        [TestCase("file:///C:/Users/Sam%20Example/ara/main.dart", "file:///C:/Users/[REDACTED-USER]/ara/main.dart")]
        [TestCase("GET /api/v1/telescope/home 200", "GET /api/v1/telescope/home 200")]
        public void A_home_path_loses_the_user_name(string line, string expected) {
            Assert.That(BugReportRedactor.RedactText(line, BugReportSharingMode.Redacted), Is.EqualTo(expected));
        }

        [Test]
        public void A_home_path_inside_json_text_leaves_the_json_whole() {
            // A quote or a line break is an escape there: it ends the name and may stand before the path.
            var json = new JsonObject { ["note"] = "path '/home/sam' is \"/home/sam\"\n/home/sam/x" }.ToJsonString();
            var scrubbed = BugReportRedactor.RedactText(json, BugReportSharingMode.Redacted);
            Assert.That(JsonNode.Parse(scrubbed)!["note"]!.GetValue<string>(),
                Is.EqualTo("path '/home/[REDACTED-USER]' is \"/home/[REDACTED-USER]\"\n/home/[REDACTED-USER]/x"));
        }

        [TestCase("driver version 10.1.2.3 loaded")]
        [TestCase("could not load 'Example.Driver, Version=10.0.0.0, Culture=neutral'")]
        [TestCase("{\"driver_version\":\"10.1.2.3\"}")]
        [TestCase("firmware v10.1.2.3")]
        [TestCase("firmware ver. 10.1.2.3")]
        [TestCase("build 3.10.2.1.4")]
        [TestCase("range 10.300.2.1")]
        [TestCase("range 192.168.0.256")]
        [TestCase("{\"DriverVersion\":\"10.1.2.3\"}")]
        public void A_version_number_is_not_a_private_address(string line) {
            Assert.That(BugReportRedactor.RedactText(line, BugReportSharingMode.Redacted), Is.EqualTo(line));
        }

        [TestCase("version check at 10.0.0.7.", "version check at [REDACTED-IP].")]
        [TestCase("bridge version 192.168.0.10", "bridge version [REDACTED-IP]")]
        [TestCase("connecting to...10.0.0.7:11111", "connecting to...[REDACTED-IP]:11111")]
        [TestCase("rig_10.0.0.255", "rig_[REDACTED-IP]")]
        [TestCase("server version: 10.0.0.7:5555", "server version: [REDACTED-IP]:5555")]
        [TestCase("curl -v 10.0.0.7", "curl -v [REDACTED-IP]")]
        [TestCase("conversion 10.0.0.7", "conversion [REDACTED-IP]")]
        [TestCase("IP 192.168.0.10.5555 > 172.16.4.2.80", "IP [REDACTED-IP].5555 > [REDACTED-IP].80")]
        public void A_private_address_near_a_version_word_is_still_scrubbed(string line, string expected) {
            Assert.That(BugReportRedactor.RedactText(line, BugReportSharingMode.Redacted), Is.EqualTo(expected));
        }

        [TestCase("GET http://observatory:11111/api/v1/camera/0/connected", "GET http://[REDACTED-HOST]:11111/api/v1/camera/0/connected")]
        [TestCase("Connection refused (observatory:11111)", "Connection refused ([REDACTED-HOST]:11111)")]
        [TestCase("Connection refused (observatory:80)", "Connection refused ([REDACTED-HOST]:80)")]
        [TestCase("Bad value (line:42)", "Bad value (line:42)")]
        [TestCase("ws://observatory/api/v1/ws closed", "ws://[REDACTED-HOST]/api/v1/ws closed")]
        [TestCase("Connection refused (localhost:4400), http://localhost:5555/", "Connection refused (localhost:4400), http://localhost:5555/")]
        [TestCase("GET https://example.org/x", "GET https://example.org/x")]
        [TestCase("GET http://observatory.fritz.box:11111/", "GET http://[REDACTED-HOST].fritz.box:11111/")]
        [TestCase("Lost the link to the guider at observatory:4400. It runs on another machine", "Lost the link to the guider at [REDACTED-HOST]:4400. It runs on another machine")]
        [TestCase("done at 22:00:01, guider at localhost:4400, api at 8.8.8.8:443", "done at 22:00:01, guider at localhost:4400, api at 8.8.8.8:443")]
        [TestCase("reached by 2026-rig:4400, by usb-box:4400 and by observatory.cc:4400", "reached by [REDACTED-HOST]:4400, by [REDACTED-HOST]:4400 and by [REDACTED-HOST]:4400")]
        [TestCase("Telescope 'Mount' (7) was saved under 192.168.0.10, which no longer serves it", "Telescope 'Mount' (7) was saved under [REDACTED-IP], which no longer serves it")]
        [TestCase("systemd[1]: Hostname set to <observatory>.", "systemd[1]: Hostname set to <[REDACTED-HOST]>.")]
        [TestCase("Requested-By: sam (1000)", "Requested-By: [REDACTED-USER] (1000)")]
        public void A_bare_computer_or_login_name_is_scrubbed_where_its_place_is_known(string line, string expected) {
            Assert.That(BugReportRedactor.RedactText(line, BugReportSharingMode.Redacted), Is.EqualTo(expected));
        }

        [TestCase("rtc_cmos PNP0B00:00: setting system clock to 2026-10-28T20:00:01 UTC (1793217601)")]
        [TestCase("GPS fix taken at 2026-10-28T20:00+00:00")]
        [TestCase("handler threw at alpaca_server.cpp:1234")]
        [TestCase("at stellarium.js:1234:5")]
        [TestCase("input,hidraw0: USB HID v1.10 Device [Example] on usb-0000:01:00.0-1.2/input0")]
        public void A_time_a_source_line_or_a_usb_port_is_not_a_computer_name(string line) {
            Assert.That(BugReportRedactor.RedactText(line, BugReportSharingMode.Redacted), Is.EqualTo(line));
        }

        [Test]
        public void A_journal_line_loses_the_computer_name_in_redacted_mode_only() {
            const string line = "2026-10-28T22:00:01+00:00 observatory openastroara-server[812]: started";
            Assert.Multiple(() => {
                Assert.That(BugReportRedactor.RedactJournalLine(line, BugReportSharingMode.Redacted), Is.EqualTo("2026-10-28T22:00:01+00:00 [REDACTED-HOST] openastroara-server[812]: started"));
                Assert.That(BugReportRedactor.RedactJournalLine("2026-10-28T22:00:01+0000 observatory kernel: usb 1-1", BugReportSharingMode.Redacted), Is.EqualTo("2026-10-28T22:00:01+0000 [REDACTED-HOST] kernel: usb 1-1"));
                Assert.That(BugReportRedactor.RedactJournalLine("-- No entries --", BugReportSharingMode.Redacted), Is.EqualTo("-- No entries --"));
                Assert.That(BugReportRedactor.RedactJournalLine(line, BugReportSharingMode.Full), Is.EqualTo(line));
            });
        }

        // Every message of the daemon with a field that by its name holds a computer, as each log holds it: the log file
        // (compact JSON, with the properties) and the journal (the console's text). A new one that no pattern knows fails here.
        [Test]
        public void Every_log_message_that_names_a_computer_is_scrubbed_in_both_logs() {
            string[] yesOrNo = ["ShutDownHost", "RestartHost"];
            bool NamesAComputer(string field) =>
                Regex.IsMatch(field, "Host|Address|Endpoint|Instance|Machine|Computer|Server", RegexOptions.CultureInvariant) && !yesOrNo.Contains(field);
            var messages = typeof(BugReportRedactor).Assembly.GetTypes()
                .SelectMany(t => t.GetMethods(BindingFlags.Static | BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly))
                .Select(m => m.GetCustomAttribute<LoggerMessageAttribute>()?.Message)
                .OfType<string>()
                .Select(m => new MessageTemplateParser().Parse(m))
                .Where(t => t.Tokens.OfType<PropertyToken>().Any(p => NamesAComputer(p.PropertyName)))
                .ToList();
            Assert.That(messages, Has.Count.GreaterThanOrEqualTo(20), "the messages were found");

            Assert.Multiple(() => {
                foreach (var template in messages) {
                    var properties = template.Tokens.OfType<PropertyToken>().Select(p => p.PropertyName).Distinct()
                        .Select((name, i) => new LogEventProperty(name, new ScalarValue(name switch {
                            "Port" => 11111,
                            "Endpoint" => "SAMS-LAPTOP:11111/0",
                            _ when NamesAComputer(name) || name == "Holder" => i == 0 ? "SAMS-LAPTOP" : "SAMS-TABLET",
                            _ => "7",
                        })));
                    var logged = new LogEvent(new DateTimeOffset(2026, 10, 28, 22, 0, 1, TimeSpan.Zero), LogEventLevel.Information, null, template, properties);
                    using var file = new StringWriter(CultureInfo.InvariantCulture);
                    new RenderedCompactJsonFormatter().Format(logged, file);
                    var journal = "2026-10-28T22:00:01+00:00 observatory openastroara-server[812]: [22:00:01 INF] "
                        + string.Concat(template.Tokens.Select(t => t is PropertyToken p ? ((ScalarValue)logged.Properties[p.PropertyName]).Value : t.ToString()));

                    foreach (var line in new[] { file.ToString().TrimEnd(), journal }) {
                        Assert.That(line, Does.Contain("SAMS-"), "the line holds what the test looks for");
                        var scrubbed = BugReportRedactor.RedactJournalLine(line, BugReportSharingMode.Redacted);
                        Assert.That(scrubbed, Does.Not.Contain("SAMS-").And.Contain(BugReportRedactor.RedactedHost), line);
                        if (line[0] == '{') {
                            Assert.That(JsonNode.Parse(scrubbed)!["@m"]!.GetValue<string>(), Does.Contain(BugReportRedactor.RedactedHost), "still JSON");
                        }
                    }
                }
            });
            const string camera = "{\"@m\":\"Guide Camera: \\\"Guiding\\\" lease release failed\",\"Holder\":\"Guiding\"}";
            Assert.That(BugReportRedactor.RedactText(camera, BugReportSharingMode.Redacted), Is.EqualTo(camera), "a Holder that is not a computer stays");
        }

        [TestCase("observatory", "beacon from Observatory, unit observatory-helper", "beacon from [REDACTED-HOST], unit observatory-helper")]
        [TestCase("observatory.example.org", "observatory.example.org, observatory-example-org and observatory", "[REDACTED-HOST], [REDACTED-HOST] and [REDACTED-HOST]")]
        [TestCase("observatory", "{\"note\":\"on \\u0027observatory\\u0027\\nobservatory\"}", "{\"note\":\"on \\u0027[REDACTED-HOST]\\u0027\\n[REDACTED-HOST]\"}")]
        [TestCase("localhost", "guider at localhost", "guider at localhost")]
        [TestCase("7", "frame 7", "frame 7")]
        [TestCase("", "frame 7", "frame 7")]
        public void The_rigs_own_name_goes_as_a_whole_word(string machine, string line, string expected) {
            Assert.That(BugReportRedactor.OwnNameRemover(machine)(line), Is.EqualTo(expected));
        }

        [Test]
        public void A_broken_profile_still_loses_its_names_secrets_and_position() {
            const string broken = "{\"site\":{\"site_name\":\"Hilltop \\\"North\\\"\",\"latitude_deg\":12.3456,\"elevation_m\":789.5,\"bortle_class\":4},"
                + "\"notifications\":{\"pushover_token\":\"first-secret\"},\"other\":{\"observer_name\":\"Sam Exa";
            var scrubbed = BugReportRedactor.RedactProfileJson(broken, BugReportSharingMode.Redacted);
            Assert.That(scrubbed, Is.EqualTo("{\"site\":{\"site_name\":\"[REDACTED]\",\"latitude_deg\":0,\"elevation_m\":0,\"bortle_class\":4},"
                + "\"notifications\":{\"pushover_token\":\"[REDACTED]\"},\"other\":{\"observer_name\":\"[REDACTED]\""));

            var coarse = BugReportRedactor.RedactProfileJson(broken, BugReportSharingMode.CoarseGps);
            Assert.That(coarse, Does.Contain("\"latitude_deg\":12,").And.Contain("\"elevation_m\":0,").And.Contain("Hilltop"));
            Assert.That(BugReportRedactor.RedactProfileJson(broken, BugReportSharingMode.Full), Is.EqualTo(broken));
        }

        [TestCase(null, BugReportSharingMode.Full)]
        [TestCase("", BugReportSharingMode.Full)]
        [TestCase("full", BugReportSharingMode.Full)]
        [TestCase("Coarse_GPS", BugReportSharingMode.CoarseGps)]
        [TestCase(" redacted ", BugReportSharingMode.Redacted)]
        public void Wire_values_parse(string? wire, BugReportSharingMode expected) {
            Assert.That(BugReportRedactor.Parse(wire), Is.EqualTo(expected));
            Assert.That(BugReportRedactor.Parse(BugReportRedactor.ToWire(expected)), Is.EqualTo(expected));
        }

        [Test]
        public void An_unknown_wire_value_is_null() {
            Assert.That(BugReportRedactor.Parse("everything"), Is.Null);
        }
    }
}
