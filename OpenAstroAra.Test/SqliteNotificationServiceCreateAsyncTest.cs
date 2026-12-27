#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// §38j-8 — verifies the new <see cref="INotificationService.CreateAsync"/>
    /// surface lands a row in the SQLite catalog and surfaces in subsequent
    /// list queries. Used by the §28.2 startup reconciler to emit the
    /// "previous sequence ended unexpectedly" inbox entry.
    /// </summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    public class SqliteNotificationServiceCreateAsyncTest {

        private string _profileDir = string.Empty;
        private SqliteAraDatabase _db = null!;
        private SqliteNotificationService _svc = null!;

        [SetUp]
        public async Task SetUp() {
            _profileDir = Path.Combine(Path.GetTempPath(), $"oara-notif-{Guid.NewGuid():N}");
            Directory.CreateDirectory(_profileDir);
            _db = new SqliteAraDatabase(_profileDir, logger: null);
            await _db.InitializeAsync(CancellationToken.None);
            _svc = new SqliteNotificationService(_db, logger: null);
        }

        [TearDown]
        public void TearDown() {
            try { Directory.Delete(_profileDir, recursive: true); } catch (System.IO.IOException) { } catch (System.UnauthorizedAccessException) { }
        }

        private static NotificationDto Sample(Guid id, NotificationSeverity sev, string title) => new(
            Id: id,
            PostedUtc: DateTimeOffset.UtcNow,
            Severity: sev,
            Category: NotificationCategory.Sequence,
            Title: title,
            Message: $"Body of {title}",
            Read: false,
            Dismissed: false,
            DismissedUtc: null,
            Payload: null,
            RelatedEntityType: "sequence",
            RelatedEntityId: Guid.NewGuid().ToString());

        [Test]
        public async Task CreateAsync_inserts_a_row_that_ListAsync_returns() {
            var id = Guid.NewGuid();
            await _svc.CreateAsync(Sample(id, NotificationSeverity.Warning, "Test warning"), CancellationToken.None);

            var page = await _svc.ListAsync(50, cursor: null, unreadOnly: null, CancellationToken.None);
            var hit = page.Items.FirstOrDefault(x => x.Id == id);
            Assert.That(hit, Is.Not.Null);
            Assert.That(hit!.Title, Is.EqualTo("Test warning"));
            Assert.That(hit.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(hit.Read, Is.False);
            Assert.That(hit.Dismissed, Is.False);
        }

        [Test]
        public async Task CreateAsync_round_trips_RelatedEntity_columns() {
            var id = Guid.NewGuid();
            var seqId = Guid.NewGuid().ToString();
            var n = Sample(id, NotificationSeverity.Critical, "Checkpoint corrupt") with {
                RelatedEntityType = "sequence",
                RelatedEntityId = seqId,
            };
            await _svc.CreateAsync(n, CancellationToken.None);

            var page = await _svc.ListAsync(50, null, null, CancellationToken.None);
            var hit = page.Items.First(x => x.Id == id);
            Assert.That(hit.RelatedEntityType, Is.EqualTo("sequence"));
            Assert.That(hit.RelatedEntityId, Is.EqualTo(seqId));
        }

        [Test]
        public async Task CreateAsync_then_unreadOnly_filter_returns_new_row() {
            // Seed the table with the 3 sample notifications (one is read).
            await _svc.EnsureSeededAsync(CancellationToken.None);
            var id = Guid.NewGuid();
            await _svc.CreateAsync(Sample(id, NotificationSeverity.Warning, "Just emitted"), CancellationToken.None);

            var unread = await _svc.ListAsync(50, null, unreadOnly: true, CancellationToken.None);
            Assert.That(unread.Items.Any(x => x.Id == id), Is.True);
        }

        [Test]
        public async Task CreateAsync_tells_connected_apps_once_the_row_can_be_read() {
            var ws = new Mock<IWsBroadcaster>();
            var svc = new SqliteNotificationService(_db, logger: null, ws: ws.Object);
            var id = Guid.NewGuid();
            var sent = new List<(string Token, JsonElement Payload, bool InList)>();
            ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Returns<WsEvent, JsonElement, CancellationToken>(async (e, p, ct) => {
                    var page = await svc.ListAsync(50, null, null, ct);
                    sent.Add((e.Token, p, page.Items.Any(n => n.Id == id)));
                });

            await svc.CreateAsync(Sample(id, NotificationSeverity.Critical, "Mount NOT parked"), CancellationToken.None);

            Assert.That(sent, Has.Count.EqualTo(1));
            Assert.That(sent[0].Token, Is.EqualTo("notification.posted"));
            Assert.That(sent[0].Payload.GetProperty("id").GetString(), Is.EqualTo(id.ToString()));
            Assert.That(sent[0].Payload.GetProperty("severity").GetString(), Is.EqualTo("critical"));
            Assert.That(sent[0].InList, Is.True, "an app that reads the list on the event finds it there");
        }

        [Test]
        public async Task A_broadcast_that_fails_does_not_lose_the_notification() {
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("no sockets"));
            var svc = new SqliteNotificationService(_db, logger: null, ws: ws.Object);
            var id = Guid.NewGuid();

            await svc.CreateAsync(Sample(id, NotificationSeverity.Warning, "Low disk space"), CancellationToken.None);

            var page = await svc.ListAsync(50, null, null, CancellationToken.None);
            Assert.That(page.Items.Any(n => n.Id == id), Is.True);
        }

        // ─── §58.10 — unattended-hours severity escalation at the CreateAsync chokepoint ───

        // Winter solstice at lat 40 N, lon 0: local midnight has the sun ~73° below the horizon
        // (deep astronomical darkness); local noon has it ~26° up. Both far from the −18° edge,
        // so the tests never depend on almanac precision.
        private static readonly DateTimeOffset WinterMidnightUtc = new(2026, 12, 21, 0, 0, 0, TimeSpan.Zero);
        private static readonly DateTimeOffset WinterNoonUtc = new(2026, 12, 21, 12, 0, 0, TimeSpan.Zero);

        private SqliteNotificationService UnattendedAwareService(DateTimeOffset now, bool escalationEnabled = true) {
            var profiles = new InMemoryProfileStore();
            profiles.PutSiteSettings(profiles.GetSiteSettings() with { LatitudeDeg = 40, LongitudeDeg = 0 });
            profiles.PutSafetyPolicies(profiles.GetSafetyPolicies() with { UnattendedEscalation = escalationEnabled });
            return new SqliteNotificationService(_db, logger: null, profiles) { UtcNow = () => now };
        }

        [Test]
        public async Task At_night_an_equipment_impacting_warning_lands_as_error_and_says_why() {
            var svc = UnattendedAwareService(WinterMidnightUtc);
            var id = Guid.NewGuid();
            await svc.CreateAsync(Sample(id, NotificationSeverity.Warning, "Dew heater dropout"), CancellationToken.None);

            var hit = (await svc.ListAsync(50, null, null, CancellationToken.None)).Items.First(x => x.Id == id);
            Assert.That(hit.Severity, Is.EqualTo(NotificationSeverity.Error), "Warning bumps one level unattended");
            Assert.That(hit.Message, Does.Contain("unattended hours"),
                "morning triage must see WHY the severity is higher than the event usually carries");
        }

        // #1185 — the person has just pressed Start.
        [Test]
        public async Task At_night_the_notice_that_a_plan_ended_the_sky_flats_stays_a_warning() {
            var svc = UnattendedAwareService(WinterMidnightUtc);
            var id = Guid.NewGuid();
            await svc.CreateAsync(Sample(id, NotificationSeverity.Warning, "Twilight flats canceled: another plan is running") with {
                RelatedEntityType = "condition", RelatedEntityId = "flats.sky_other_plan",
            }, CancellationToken.None);

            var hit = (await svc.ListAsync(50, null, null, CancellationToken.None)).Items.First(x => x.Id == id);
            Assert.That(hit.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(hit.Message, Does.Not.Contain("unattended hours"));
        }

        // #2321 — Ara has already done the right thing, and guiding goes on.
        [Test]
        public async Task At_night_the_notice_of_a_replaced_guide_exposure_stays_a_warning_and_keeps_its_values() {
            var svc = UnattendedAwareService(WinterMidnightUtc);
            var id = Guid.NewGuid();
            await svc.CreateAsync(Sample(id, NotificationSeverity.Warning, "Guide exposure changed") with {
                RelatedEntityType = "condition", RelatedEntityId = "guider.exposure_replaced",
                Payload = System.Text.Json.JsonElement.Parse("""{"asked_ms":250,"used_ms":200}"""),
            }, CancellationToken.None);

            var hit = (await svc.ListAsync(50, null, null, CancellationToken.None)).Items.First(x => x.Id == id);
            Assert.That(hit.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(hit.Payload?.GetProperty("used_ms").GetInt32(), Is.EqualTo(200));
        }

        [Test]
        public async Task At_noon_the_same_warning_lands_untouched() {
            var svc = UnattendedAwareService(WinterNoonUtc);
            var id = Guid.NewGuid();
            await svc.CreateAsync(Sample(id, NotificationSeverity.Warning, "Dew heater dropout"), CancellationToken.None);

            var hit = (await svc.ListAsync(50, null, null, CancellationToken.None)).Items.First(x => x.Id == id);
            Assert.That(hit.Severity, Is.EqualTo(NotificationSeverity.Warning));
            Assert.That(hit.Message, Does.Not.Contain("unattended hours"));
        }

        // #1138 — the explicit window reaches the gate: a 10:00–14:00 site-local (UTC here) window
        // escalates at noon although the sun is up, and not at midnight although the sun is down.
        private SqliteNotificationService WindowedService(DateTimeOffset now, string start, string end) {
            var profiles = new InMemoryProfileStore();
            profiles.PutSiteSettings(profiles.GetSiteSettings() with { LatitudeDeg = 40, LongitudeDeg = 0, TimeZone = "UTC" });
            profiles.PutSafetyPolicies(profiles.GetSafetyPolicies() with { UnattendedEscalation = true, UnattendedWindowStart = start, UnattendedWindowEnd = end });
            return new SqliteNotificationService(_db, logger: null, profiles) { UtcNow = () => now };
        }

        [Test]
        public async Task An_explicit_window_decides_the_escalation_not_the_sun() {
            var daytimeWindow = WindowedService(WinterNoonUtc, "10:00", "14:00");
            var noonId = Guid.NewGuid();
            await daytimeWindow.CreateAsync(Sample(noonId, NotificationSeverity.Warning, "Dew heater dropout"), CancellationToken.None);
            var noon = (await daytimeWindow.ListAsync(50, null, null, CancellationToken.None)).Items.First(x => x.Id == noonId);
            Assert.That(noon.Severity, Is.EqualTo(NotificationSeverity.Error), "inside the explicit window at noon: escalated although the sun is up");

            var atMidnight = WindowedService(WinterMidnightUtc, "10:00", "14:00");
            var midnightId = Guid.NewGuid();
            await atMidnight.CreateAsync(Sample(midnightId, NotificationSeverity.Warning, "Dew heater dropout"), CancellationToken.None);
            var midnight = (await atMidnight.ListAsync(50, null, null, CancellationToken.None)).Items.First(x => x.Id == midnightId);
            Assert.That(midnight.Severity, Is.EqualTo(NotificationSeverity.Warning), "outside the explicit window at midnight: untouched although the sun is down");
        }

        [Test]
        public async Task Critical_is_already_the_ceiling_and_gains_no_suffix() {
            var svc = UnattendedAwareService(WinterMidnightUtc);
            var id = Guid.NewGuid();
            await svc.CreateAsync(Sample(id, NotificationSeverity.Critical, "Flip failed"), CancellationToken.None);

            var hit = (await svc.ListAsync(50, null, null, CancellationToken.None)).Items.First(x => x.Id == id);
            Assert.That(hit.Severity, Is.EqualTo(NotificationSeverity.Critical));
            Assert.That(hit.Message, Does.Not.Contain("unattended hours"),
                "an unchanged severity must not claim it was raised");
        }

        [Test]
        public async Task Software_chatter_is_not_equipment_impacting_and_stays_put_at_night() {
            var svc = UnattendedAwareService(WinterMidnightUtc);
            var id = Guid.NewGuid();
            var n = Sample(id, NotificationSeverity.Warning, "Update available") with {
                Category = NotificationCategory.Software,
            };
            await svc.CreateAsync(n, CancellationToken.None);

            var hit = (await svc.ListAsync(50, null, null, CancellationToken.None)).Items.First(x => x.Id == id);
            Assert.That(hit.Severity, Is.EqualTo(NotificationSeverity.Warning));
        }

        [Test]
        public async Task The_profile_toggle_disables_the_escalation() {
            var svc = UnattendedAwareService(WinterMidnightUtc, escalationEnabled: false);
            var id = Guid.NewGuid();
            await svc.CreateAsync(Sample(id, NotificationSeverity.Warning, "Dew heater dropout"), CancellationToken.None);

            var hit = (await svc.ListAsync(50, null, null, CancellationToken.None)).Items.First(x => x.Id == id);
            Assert.That(hit.Severity, Is.EqualTo(NotificationSeverity.Warning));
        }

        [Test]
        public async Task Without_a_profile_store_the_shim_is_inert() {
            // The default fixture service has no profile store — a Warning at ANY hour lands as-is.
            var id = Guid.NewGuid();
            await _svc.CreateAsync(Sample(id, NotificationSeverity.Warning, "No profiles wired"), CancellationToken.None);
            var hit = (await _svc.ListAsync(50, null, null, CancellationToken.None)).Items.First(x => x.Id == id);
            Assert.That(hit.Severity, Is.EqualTo(NotificationSeverity.Warning));
        }

        [Test]
        public async Task CreateAsync_after_seed_does_not_re_trigger_seed() {
            // EnsureSeededAsync should be no-op once any row exists, even one
            // inserted via CreateAsync. Otherwise the reconciler's emit would
            // accidentally re-seed the inbox on every startup.
            var id = Guid.NewGuid();
            await _svc.CreateAsync(Sample(id, NotificationSeverity.Info, "First"), CancellationToken.None);
            await _svc.EnsureSeededAsync(CancellationToken.None);

            var page = await _svc.ListAsync(50, null, null, CancellationToken.None);
            // Exactly one row — seed bailed out because we had one already.
            Assert.That(page.Items, Has.Count.EqualTo(1));
            Assert.That(page.Items[0].Id, Is.EqualTo(id));
        }
    }
}