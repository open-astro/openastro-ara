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
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Alpaca;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>2026-12-03 — a mount that stops tracking mid-run now holds the run and sounds the alarm, so
    /// every stop Ara asked for must stay quiet: a plan's own "tracking off" step (darks, flats) and Stop
    /// Mount on a mount whose abort also stops tracking.</summary>
    [TestFixture]
    [Category("IO")] // loopback scripted Alpaca device
    public class TelescopeTrackingStopTest {

        private static readonly TimeSpan Tick = TimeSpan.FromMilliseconds(100);

        private static DiscoveredDeviceDto Device(ScriptedAlpacaDevice box) => new(
            UniqueId: "mount-under-test", Name: "Bench mount", Type: OpenAstroAra.Server.Contracts.DeviceType.Telescope,
            HostName: box.BaseUri.Host, IpAddress: box.BaseUri.Host, IpPort: box.BaseUri.Port,
            AlpacaDeviceNumber: 0, UseHttps: false);

        private static Func<string, string?> Mount(Func<string> tracking) => path =>
            path.EndsWith("/connected", StringComparison.Ordinal) ? "true"
            : path.EndsWith("/slewing", StringComparison.Ordinal) ? "false"
            : path.EndsWith("/tracking", StringComparison.Ordinal) ? tracking()
            : path.EndsWith("/ispulseguiding", StringComparison.Ordinal) ? "false"
            : path.EndsWith("/atpark", StringComparison.Ordinal) ? "false"
            : path.EndsWith("/athome", StringComparison.Ordinal) ? "false"
            : path.EndsWith("/rightascension", StringComparison.Ordinal) ? "6.0"
            : path.EndsWith("/declination", StringComparison.Ordinal) ? "6.0"
            : null;

        private static int Reads(ScriptedAlpacaDevice box, string field) =>
            box.Gets.Count(p => p.EndsWith("/" + field, StringComparison.Ordinal));

        private static async Task WaitForAsync(Func<bool> condition, string failure) {
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(15);
            while (DateTime.UtcNow < deadline) {
                if (condition()) {
                    return;
                }
                await Task.Delay(50);
            }
            Assert.Fail(failure);
        }

        private static async Task<(TelescopeService Svc, List<EquipmentFaultEvent> Faults)> ArmedAsync(ScriptedAlpacaDevice box,
                List<EquipmentFaultEvent>? recovered = null) {
            var hub = new EquipmentFaultHub(Mock.Of<IWsBroadcaster>());
            var faults = new List<EquipmentFaultEvent>();
            hub.Subscribe(f => { lock (faults) { faults.Add(f); } });
            if (recovered is not null) {
                hub.SubscribeRecovered(f => { lock (recovered) { recovered.Add(f); } });
            }
            var svc = new TelescopeService(faults: hub) { RefreshPeriod = Tick };
            await svc.ConnectAsync(new ConnectRequestDto(Device(box)), null, CancellationToken.None);
            await WaitForAsync(() => svc.GetAsync(CancellationToken.None).Result?.Runtime.Tracking == true, "tracking never read on");
            return (svc, faults);
        }

        private static bool Lost(List<EquipmentFaultEvent> faults) {
            lock (faults) {
                return faults.Any(f => f.Kind == EquipmentFaultKind.TrackingLost);
            }
        }

        // Long enough for the grace window to end and a full drop streak to be counted after it.
        private static Task WaitPastGraceAndStreakAsync(ScriptedAlpacaDevice box) {
            var since = Reads(box, "tracking");
            return WaitForAsync(() => Reads(box, "tracking")
                    >= since + MountTrackingWatch.DefaultCommandGraceTicks + MountTrackingWatch.DefaultDropThreshold + 3,
                "the refresh stopped");
        }

        [Test]
        public async Task A_SetTracking_Stopped_step_is_not_a_tracking_loss() {
            var tracking = "true";
            await using var box = ScriptedAlpacaDevice.Start(Mount(() => Volatile.Read(ref tracking)), put => {
                if (put.EndsWith("/tracking", StringComparison.Ordinal)) {
                    Volatile.Write(ref tracking, "false"); // the only tracking write here is the Stopped step's
                }
                return null;
            });
            var (svc, faults) = await ArmedAsync(box);
            using var _ = svc;

            Assert.That(svc.SetTrackingMode(TrackingMode.Stopped), Is.True);
            await WaitPastGraceAndStreakAsync(box);

            Assert.That(Lost(faults), Is.False, "the plan asked for tracking off (darks, flats)");
        }

        [Test]
        public async Task Stop_Mount_on_a_mount_that_also_stops_tracking_is_not_a_tracking_loss() {
            var tracking = "true";
            await using var box = ScriptedAlpacaDevice.Start(Mount(() => Volatile.Read(ref tracking)), put => {
                if (put.EndsWith("/abortslew", StringComparison.Ordinal)) {
                    Volatile.Write(ref tracking, "false"); // some mounts stop tracking on an abort
                }
                return null;
            });
            var (svc, faults) = await ArmedAsync(box);
            using var _ = svc;

            await svc.AbortSlewAsync(CancellationToken.None);
            await WaitPastGraceAndStreakAsync(box);

            Assert.That(Lost(faults), Is.False, "the user stopped the mount");
        }

        // 2026-12-03 review — on the HAE29C over Wi-Fi a blip makes every read fail for a few seconds.
        [Test]
        public async Task A_tracking_read_that_fails_is_not_a_tracking_loss() {
            var tracking = "true";
            await using var box = ScriptedAlpacaDevice.Start(Mount(() => Volatile.Read(ref tracking)));
            var (svc, faults) = await ArmedAsync(box);
            using var _ = svc;

            Volatile.Write(ref tracking, ScriptedAlpacaDevice.Error("link blip"));
            await WaitPastGraceAndStreakAsync(box);

            Assert.That(Lost(faults), Is.False, "a read that threw is no answer about tracking");
        }

        [Test]
        public async Task Tracking_read_on_after_a_loss_clears_the_tracking_lost_fault() {
            var tracking = "true";
            await using var box = ScriptedAlpacaDevice.Start(Mount(() => Volatile.Read(ref tracking)));
            var recovered = new List<EquipmentFaultEvent>();
            var (svc, faults) = await ArmedAsync(box, recovered);
            using var _ = svc;
            Volatile.Write(ref tracking, "false"); // the mount stops at its own limit
            await WaitForAsync(() => Lost(faults), "the stop was never seen");

            svc.RearmTrackingWatch(); // the user's Resume
            Volatile.Write(ref tracking, "true"); // the limit was fixed

            await WaitForAsync(() => { lock (recovered) { return recovered.Any(f => f.Kind == EquipmentFaultKind.TrackingLost); } },
                "the mount chip stays red for the rest of the night");
        }
    }
}
