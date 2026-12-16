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
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Alpaca;
using OpenAstroAra.TestHarness.Polling;
using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>§42.2 slice 4a — the state-channel fault watches: a mount silently dropping
    /// tracking and a camera cooler failing to hold set-point. Pure-class coverage for every
    /// decision, plus one end-to-end proof through a real TelescopeService.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    public class StateChannelFaultWatchTest {

        // #1265 — the service refreshes every 100 ms here instead of the production 2 s, so a
        // "several ticks" wait is a few hundred milliseconds. Scale every tick-counted wait by it.
        private static readonly TimeSpan Tick = TimeSpan.FromMilliseconds(100);
        private static TimeSpan Ticks(int n) => Tick * n;

        // ── MountTrackingWatch (pure) ──

        [Test]
        public void An_armed_watch_fires_after_the_drop_streak_and_only_once() {
            var w = new MountTrackingWatch();
            Assert.That(w.Observe(tracking: true, slewing: false, parked: false), Is.EqualTo(TrackingWatchVerdict.Idle), "arms");
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Degraded));
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Degraded));
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Lost));
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Idle), "latched — no re-fire while still off");
        }

        [Test]
        public void A_watch_that_never_saw_tracking_never_accuses() {
            var w = new MountTrackingWatch();
            for (var i = 0; i < 10; i++) {
                Assert.That(w.Observe(tracking: false, slewing: false, parked: false), Is.EqualTo(TrackingWatchVerdict.Idle),
                    "a mount that was never tracking (e.g. connected parked-off) has nothing to lose");
            }
        }

        [Test]
        public void Flapping_reads_never_accumulate() {
            var w = new MountTrackingWatch();
            w.Observe(true, false, false);
            for (var i = 0; i < 5; i++) {
                Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Degraded));
                Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Degraded));
                Assert.That(w.Observe(true, false, false), Is.EqualTo(TrackingWatchVerdict.Idle), "a good read clears the streak");
            }
        }

        [Test]
        public void A_slewing_or_parked_mount_is_never_a_drop() {
            var w = new MountTrackingWatch();
            w.Observe(true, false, false); // armed
            for (var i = 0; i < 5; i++) {
                Assert.That(w.Observe(tracking: false, slewing: true, parked: false), Is.EqualTo(TrackingWatchVerdict.Idle));
            }
            // Parked also drops the expectation: tracking-off after a park is the normal end state.
            Assert.That(w.Observe(tracking: false, slewing: false, parked: true), Is.EqualTo(TrackingWatchVerdict.Idle));
            for (var i = 0; i < 5; i++) {
                Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Idle),
                    "unparked with tracking off — expectation was cleared by the observed park");
            }
        }

        [Test]
        public void The_command_grace_window_suppresses_and_syncs_expectations() {
            var w = new MountTrackingWatch();
            w.Observe(true, false, false); // armed
            w.NoteMotionCommanded();
            for (var i = 0; i < MountTrackingWatch.DefaultCommandGraceTicks; i++) {
                Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Suppressed),
                    "post-command reads inform, never accuse");
            }
            // Grace over, tracking still expected (nothing during grace said otherwise) — now it counts.
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Degraded));
        }

        [Test]
        public void A_park_command_makes_tracking_off_expected() {
            var w = new MountTrackingWatch();
            w.Observe(true, false, false); // armed
            w.NoteParkCommanded();
            // Moving to park (grace), then parked, then later unparked-idle: tracking stays
            // off the whole way and must never fire.
            for (var i = 0; i < 20; i++) {
                var parked = i is >= 5 and < 10;
                Assert.That(w.Observe(tracking: false, slewing: false, parked: parked), Is.Not.EqualTo(TrackingWatchVerdict.Lost));
            }
        }

        [Test]
        public void A_deliberate_tracking_off_never_fires_and_reenabling_arms_fresh() {
            var w = new MountTrackingWatch();
            w.Observe(true, false, false);
            w.NoteTrackingCommanded(false);
            for (var i = 0; i < 10; i++) {
                Assert.That(w.Observe(false, false, false), Is.Not.EqualTo(TrackingWatchVerdict.Lost));
            }
            w.NoteTrackingCommanded(true);
            for (var i = 0; i < MountTrackingWatch.DefaultCommandGraceTicks; i++) {
                w.Observe(false, false, false); // grace
            }
            w.Observe(true, false, false); // the enable landed
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Degraded), "armed again");
        }

        [Test]
        public void A_stale_read_racing_a_deliberate_tracking_off_cannot_poison_the_expectation() {
            var w = new MountTrackingWatch();
            w.Observe(true, false, false); // armed
            w.NoteTrackingCommanded(false);
            // The refresh tick's GET raced the command's PUT and still reads the PRE-write
            // tracking=true mid-grace (review finding): it must not resurrect the expectation
            // the off-command just cleared.
            Assert.That(w.Observe(true, false, false), Is.EqualTo(TrackingWatchVerdict.Suppressed));
            // The command lands; every later read is a legitimate off — never a drop.
            for (var i = 0; i < MountTrackingWatch.DefaultCommandGraceTicks + 10; i++) {
                Assert.That(w.Observe(false, false, false), Is.Not.EqualTo(TrackingWatchVerdict.Lost),
                    "the daemon must not fight the user's own tracking-off command");
            }
            // A genuine tracking-on observed AFTER the grace re-arms normally.
            w.Observe(true, false, false);
            w.Observe(false, false, false);
            w.Observe(false, false, false);
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Lost), "still a working watch");
        }

        [Test]
        public void A_rejected_reenable_does_not_refire_but_an_observed_recovery_rearms() {
            var w = new MountTrackingWatch();
            w.Observe(true, false, false);
            w.Observe(false, false, false);
            w.Observe(false, false, false);
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Lost));

            // §42.3 reaction re-enables; the mount rejects it (tracking stays off).
            w.NoteTrackingCommanded(true);
            for (var i = 0; i < MountTrackingWatch.DefaultCommandGraceTicks + 5; i++) {
                Assert.That(w.Observe(false, false, false), Is.Not.EqualTo(TrackingWatchVerdict.Lost),
                    "a rejected re-enable must not re-fire and loop the reaction service");
            }

            // The user fixes it → observed recovery re-arms for a genuine new episode.
            Assert.That(w.Observe(true, false, false), Is.EqualTo(TrackingWatchVerdict.Recovered));
            w.Observe(false, false, false);
            w.Observe(false, false, false);
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Lost), "fresh episode fires");
        }

        [Test]
        public void Reset_clears_expectations_and_episodes() {
            var w = new MountTrackingWatch();
            w.Observe(true, false, false);
            w.Observe(false, false, false);
            w.Reset();
            for (var i = 0; i < 10; i++) {
                Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Idle),
                    "no expectations carry across sessions");
            }
        }

        private static void FireEpisode(MountTrackingWatch w) {
            w.Observe(true, false, false);
            for (var i = 0; i < MountTrackingWatch.DefaultDropThreshold; i++) {
                w.Observe(false, false, false);
            }
        }

        [Test]
        public void Tracking_reads_inside_the_grace_window_never_confirm_a_reenable() {
            var w = new MountTrackingWatch();
            FireEpisode(w);

            // 2026-12-03 rig — for 2 s after a tracking write the bridge answers with the value it was just
            // given, so the reads right after a re-enable say "tracking" whatever the mount does.
            w.NoteTrackingCommanded(true);
            for (var i = 0; i < MountTrackingWatch.DefaultCommandGraceTicks; i++) {
                w.Observe(true, false, false);
            }
            Assert.That(w.ConfirmedOnTicks, Is.Zero, "an echo inside the grace window is not the mount tracking");

            w.Observe(true, false, false);
            w.Observe(true, false, false);
            Assert.That(w.ConfirmedOnTicks, Is.EqualTo(2), "fresh reads after the grace window count");
            w.Observe(false, false, false);
            Assert.That(w.ConfirmedOnTicks, Is.Zero, "an off read starts the count again");
        }

        [Test]
        public void Rearm_lets_a_fired_episode_fire_again_while_tracking_stays_off() {
            var w = new MountTrackingWatch();
            FireEpisode(w);
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Idle), "latched");

            w.Rearm(); // the user's Resume

            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Degraded));
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Degraded));
            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Lost),
                "a mount still stopped after the user's Resume is caught again");
        }

        [Test]
        public void Rearm_after_the_mount_was_seen_parked_never_accuses() {
            var w = new MountTrackingWatch();
            FireEpisode(w);
            w.Observe(tracking: false, slewing: false, parked: true); // parked from the hand box while held

            w.Rearm();

            for (var i = 0; i < 10; i++) {
                Assert.That(w.Observe(false, false, false), Is.Not.EqualTo(TrackingWatchVerdict.Lost),
                    "a mount that was parked is not expected to track");
            }
        }

        // 2026-12-03 review — a Tracking read that threw is a link blip, not a stop.
        [Test]
        public void Failed_tracking_reads_never_add_up_to_a_loss() {
            var w = new MountTrackingWatch();
            w.Observe(true, false, false);

            for (var i = 0; i < 10; i++) {
                Assert.That(w.Observe(false, false, false, trackingKnown: false), Is.Not.EqualTo(TrackingWatchVerdict.Lost),
                    "a read that threw says nothing about tracking");
            }
            Assert.That(w.ConfirmedOffTicks, Is.Zero);
            Assert.That(w.Observe(true, false, false), Is.EqualTo(TrackingWatchVerdict.Idle), "the mount never stopped");
        }

        [Test]
        public void A_park_after_a_reported_loss_reports_recovered_once() {
            var w = new MountTrackingWatch();
            FireEpisode(w);

            w.NoteParkCommanded(); // the user parks the stopped mount

            Assert.That(w.Observe(false, false, true), Is.EqualTo(TrackingWatchVerdict.Recovered),
                "the tracking_lost fault is cleared, so the mount chip is not left red");
            Assert.That(w.Observe(false, false, true), Is.Not.EqualTo(TrackingWatchVerdict.Recovered), "only once");
        }

        [Test]
        public void Tracking_off_after_a_reported_loss_reports_recovered_once() {
            var w = new MountTrackingWatch();
            FireEpisode(w);

            w.NoteTrackingCommanded(false); // the user turns tracking off

            Assert.That(w.Observe(false, false, false), Is.EqualTo(TrackingWatchVerdict.Recovered));
            Assert.That(w.Observe(false, false, false), Is.Not.EqualTo(TrackingWatchVerdict.Recovered), "only once");
        }

        [Test]
        public void A_guide_pulse_read_of_tracking_off_is_not_a_fresh_off_read() {
            var w = new MountTrackingWatch();
            w.Observe(true, false, false);

            w.Observe(false, false, false, pulseGuiding: true); // an iOptron reads off for the length of a pulse

            Assert.That(w.ConfirmedOffTicks, Is.Zero, "the stop's recheck must not take a pulse read for a real stop");
            w.Observe(false, false, false);
            Assert.That(w.ConfirmedOffTicks, Is.EqualTo(1));
        }

        [Test]
        public void A_rearmed_episode_reports_recovered_on_the_first_tracking_read() {
            var w = new MountTrackingWatch();
            FireEpisode(w);

            w.Rearm(); // the user's Resume after the hold

            Assert.That(w.Observe(true, false, false), Is.EqualTo(TrackingWatchVerdict.Recovered),
                "the tracking_lost fault is cleared once the mount tracks again");
        }

        [Test]
        public void Every_mount_command_moves_the_command_generation() {
            var w = new MountTrackingWatch();
            var before = w.CommandGeneration;

            w.NoteTrackingCommanded(true);
            w.NoteParkCommanded();
            w.NoteStopCommanded();

            Assert.That(w.CommandGeneration, Is.EqualTo(before + 3), "a recovery sees the user's own commands");
        }

        // ── CoolingDriftMonitor (pure) ──

        private static readonly DateTimeOffset T0 = new(2026, 7, 10, 4, 0, 0, TimeSpan.Zero);

        [Test]
        public void Sustained_drift_fires_once_after_the_window() {
            var m = new CoolingDriftMonitor();
            Assert.That(m.Observe(true, -10, -2, T0), Is.EqualTo(CoolingDriftVerdict.Drifting), "8°C off — accumulating");
            Assert.That(m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(3)), Is.EqualTo(CoolingDriftVerdict.Drifting));
            Assert.That(m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(5)), Is.EqualTo(CoolingDriftVerdict.Drifted));
            Assert.That(m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(9)), Is.EqualTo(CoolingDriftVerdict.Idle), "latched");
        }

        [Test]
        public void The_window_is_wall_clock_so_download_gaps_count() {
            var m = new CoolingDriftMonitor();
            m.Observe(true, -10, -2, T0);
            // Only ONE more observation, 6 minutes later (a long download starved the ticks).
            Assert.That(m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(6)), Is.EqualTo(CoolingDriftVerdict.Drifted));
        }

        [Test]
        public void A_brief_excursion_that_returns_in_band_never_fires() {
            var m = new CoolingDriftMonitor();
            m.Observe(true, -10, -2, T0);
            Assert.That(m.Observe(true, -10, -9, T0 + TimeSpan.FromMinutes(2)), Is.EqualTo(CoolingDriftVerdict.Idle), "back in band clears");
            Assert.That(m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(3)), Is.EqualTo(CoolingDriftVerdict.Drifting), "window restarts");
            Assert.That(m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(7)), Is.EqualTo(CoolingDriftVerdict.Drifting), "4 min into the NEW window");
        }

        [Test]
        public void Disarmed_states_stop_accumulation_but_keep_a_fired_episode_latched() {
            var m = new CoolingDriftMonitor();
            m.Observe(true, -10, -2, T0);
            // Cooler reads off for a tick at minute 4 — the accumulation clears...
            Assert.That(m.Observe(false, -10, -2, T0 + TimeSpan.FromMinutes(4)), Is.EqualTo(CoolingDriftVerdict.Idle));
            Assert.That(m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(5)), Is.EqualTo(CoolingDriftVerdict.Drifting),
                "...so the window restarted rather than firing at minute 5");

            // Fire an episode, then flap the temperature sensor: the episode must stay latched.
            var fired = new CoolingDriftMonitor();
            fired.Observe(true, -10, -2, T0);
            fired.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(5));
            Assert.That(fired.Observe(true, -10, null, T0 + TimeSpan.FromMinutes(6)), Is.EqualTo(CoolingDriftVerdict.Idle));
            Assert.That(fired.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(12)), Is.EqualTo(CoolingDriftVerdict.Idle),
                "a flapping sensor must not clear-and-refire the episode");
        }

        [Test]
        public void Recovery_needs_the_hysteresis_band_and_rearms() {
            var m = new CoolingDriftMonitor();
            m.Observe(true, -10, -2, T0);
            Assert.That(m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(5)), Is.EqualTo(CoolingDriftVerdict.Drifted));
            Assert.That(m.Observe(true, -10, -5.5, T0 + TimeSpan.FromMinutes(6)), Is.EqualTo(CoolingDriftVerdict.Idle),
                "4.5°C off is inside threshold but outside the clear band — still latched");
            Assert.That(m.Observe(true, -10, -6.5, T0 + TimeSpan.FromMinutes(7)), Is.EqualTo(CoolingDriftVerdict.Recovered),
                "3.5°C off clears");
            m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(8));
            Assert.That(m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(13)), Is.EqualTo(CoolingDriftVerdict.Drifted),
                "fresh episode fires");
        }

        [Test]
        public void An_active_descent_restarts_the_window_and_never_fires() {
            // #1210 — a +20 → −20 cool commanded in one write (dark-library CoolCamera, Duration 0)
            // sits more than 5 °C off its set-point for well over 5 minutes while the TEC pulls it down.
            var m = new CoolingDriftMonitor();
            Assert.That(m.Observe(true, -20, 20, T0), Is.EqualTo(CoolingDriftVerdict.Drifting));
            Assert.That(m.Observe(true, -20, 12, T0 + TimeSpan.FromMinutes(2)), Is.EqualTo(CoolingDriftVerdict.Drifting));
            Assert.That(m.Observe(true, -20, 4, T0 + TimeSpan.FromMinutes(4)), Is.EqualTo(CoolingDriftVerdict.Drifting));
            Assert.That(m.Observe(true, -20, -4, T0 + TimeSpan.FromMinutes(6)), Is.EqualTo(CoolingDriftVerdict.Drifting), "still closing: no fault at 6 min");
            Assert.That(m.Observe(true, -20, -11, T0 + TimeSpan.FromMinutes(8)), Is.EqualTo(CoolingDriftVerdict.Drifting));
            Assert.That(m.Observe(true, -20, -16, T0 + TimeSpan.FromMinutes(10)), Is.EqualTo(CoolingDriftVerdict.Idle), "in band");
        }

        [Test]
        public void A_descent_that_stops_closing_fires_from_where_it_stalled() {
            var m = new CoolingDriftMonitor();
            m.Observe(true, -20, 20, T0);
            m.Observe(true, -20, 10, T0 + TimeSpan.FromMinutes(2)); // closing: window restarts here
            Assert.That(m.Observe(true, -20, 10.2, T0 + TimeSpan.FromMinutes(5)), Is.EqualTo(CoolingDriftVerdict.Drifting), "3 min into the restarted window; noise under 0.5 °C is not progress");
            Assert.That(m.Observe(true, -20, 10, T0 + TimeSpan.FromMinutes(7)), Is.EqualTo(CoolingDriftVerdict.Drifted), "stalled 5 min after it last closed");
        }

        [Test]
        public void Reset_clears_the_latch_and_the_accumulation() {
            var m = new CoolingDriftMonitor();
            m.Observe(true, -10, -2, T0);
            m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(5)); // fired
            m.Reset(); // commanded cooler change
            Assert.That(m.Observe(true, -10, -2, T0 + TimeSpan.FromMinutes(6)), Is.EqualTo(CoolingDriftVerdict.Drifting),
                "fresh baseline — accumulating toward a new window, not latched");
        }

        // ── End-to-end: a real TelescopeService against a scripted mount ──

        private static (EquipmentFaultHub Hub, List<EquipmentFaultEvent> Faults) Hub() {
            var ws = new Mock<IWsBroadcaster>();
            ws.Setup(w => w.PublishAsync(It.IsAny<OpenAstroAra.Server.Contracts.WsEvents.WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Returns(Task.CompletedTask);
            var hub = new EquipmentFaultHub(ws.Object);
            var faults = new List<EquipmentFaultEvent>();
            hub.Subscribe(f => { lock (faults) { faults.Add(f); } });
            return (hub, faults);
        }

        [Test]
        [Category("bench")] // §42.2 virtual-observatory bench — loopback-only, runs in the default job too
        public async Task A_mount_that_silently_drops_tracking_publishes_one_tracking_lost_fault() {
            var trackingValue = "true";
            await using var mount = ScriptedAlpacaDevice.Start(path =>
                path.EndsWith("/tracking", StringComparison.Ordinal) ? Volatile.Read(ref trackingValue)
                : path.EndsWith("/slewing", StringComparison.Ordinal) ? "false"
                : path.EndsWith("/atpark", StringComparison.Ordinal) ? "false"
                : path.EndsWith("/athome", StringComparison.Ordinal) ? "false"
                // RA/Dec is the mount's essential read: a mount that cannot answer it is degraded (ADR 0011 rule 2).
                : path.EndsWith("/rightascension", StringComparison.Ordinal) ? "1.0"
                : path.EndsWith("/declination", StringComparison.Ordinal) ? "-40.0"
                : null);
            var (hub, faults) = Hub();

            using var svc = new TelescopeService(faults: hub) { RefreshPeriod = Tick };
            var device = new DiscoveredDeviceDto(
                UniqueId: "mount-under-test", Name: "Bench Mount", Type: DeviceType.Telescope,
                HostName: mount.BaseUri.Host, IpAddress: mount.BaseUri.Host, IpPort: mount.BaseUri.Port,
                AlpacaDeviceNumber: 0, UseHttps: false);
            await svc.ConnectAsync(new ConnectRequestDto(device), idempotencyKey: null, CancellationToken.None);
            await WaitForAsync(async () => (await svc.GetAsync(CancellationToken.None))?.State == EquipmentConnectionState.Connected,
                TimeSpan.FromSeconds(15), "the mount to connect");
            // Let at least one refresh observe tracking=on so the watch arms.
            await WaitForAsync(async () => (await svc.GetAsync(CancellationToken.None))?.Runtime.Tracking == true,
                TimeSpan.FromSeconds(10), "tracking to be observed on");

            // The mount silently drops tracking — no daemon command.
            Volatile.Write(ref trackingValue, "false");
            await WaitForAsync(() => { lock (faults) { return Task.FromResult(faults.Count > 0); } },
                TimeSpan.FromSeconds(20), "the tracking-lost fault to be published");

            // Several more ticks with tracking still off: the episode must not re-fire.
            await Task.Delay(Ticks(10));
            lock (faults) {
                Assert.That(faults, Has.Count.EqualTo(1), "exactly one fault per episode");
                Assert.That(faults[0].Kind, Is.EqualTo(EquipmentFaultKind.TrackingLost));
                Assert.That(faults[0].DeviceType, Is.EqualTo(DeviceType.Telescope));
                Assert.That(faults[0].DeviceName, Is.EqualTo("Bench Mount"));
            }
        }

        [Test]
        [Category("bench")] // §42.2 op-failure enforcement — loopback-only, runs in the default job too
        public async Task A_failed_slew_publishes_a_fault_AND_fails_the_instruction() {
            // The scripted mount answers the state reads but rejects the slew write with a
            // driver error, so the mediator op's blocking call throws — before the §42.2
            // enforcement this read as a completed slew to the instruction. (#1265: the device
            // used to accept the write and never move, which only failed after the settle bound's
            // ten minutes; the rejection exercises the same op boundary in milliseconds.)
            await using var mount = ScriptedAlpacaDevice.Start(path =>
                path.EndsWith("/tracking", StringComparison.Ordinal) ? "true"
                : path.EndsWith("/slewing", StringComparison.Ordinal) ? "false"
                : path.EndsWith("/atpark", StringComparison.Ordinal) ? "false"
                : path.EndsWith("/athome", StringComparison.Ordinal) ? "false"
                : path.EndsWith("/equatorialsystem", StringComparison.Ordinal) ? "1" // Topocentric: a JNOW mount (#1124 refuses an unknown one)
                : path.EndsWith("/rightascension", StringComparison.Ordinal) ? "1.0" // the essential read: no degraded fault ahead of the OpError
                : path.EndsWith("/declination", StringComparison.Ordinal) ? "-40.0"
                : null,
                putResponder: path => path.EndsWith("/slewtocoordinatesasync", StringComparison.Ordinal)
                    ? ScriptedAlpacaDevice.Error("simulated: the mount refused the goto") : null);
            var (hub, faults) = Hub();

            using var svc = new TelescopeService(faults: hub);
            var device = new DiscoveredDeviceDto(
                UniqueId: "mount-under-test", Name: "Bench Mount", Type: DeviceType.Telescope,
                HostName: mount.BaseUri.Host, IpAddress: mount.BaseUri.Host, IpPort: mount.BaseUri.Port,
                AlpacaDeviceNumber: 0, UseHttps: false);
            await svc.ConnectAsync(new ConnectRequestDto(device), idempotencyKey: null, CancellationToken.None);
            await WaitForAsync(async () => (await svc.GetAsync(CancellationToken.None))?.State == EquipmentConnectionState.Connected,
                TimeSpan.FromSeconds(15), "the mount to connect");

            var target = new Coordinates(Angle.ByHours(5.5), Angle.ByDegree(20.0), Epoch.JNOW);
            await Assert.ThrowsAsync<SequenceEntityFailedException>(() =>
                ((ITelescopeMediator)svc).SlewToCoordinatesAsync(target, MoveAsker.Session, CancellationToken.None));

            lock (faults) {
                Assert.That(faults, Has.Count.GreaterThanOrEqualTo(1), "the failed slew published a fault");
                Assert.That(faults[0].Kind, Is.EqualTo(EquipmentFaultKind.OpError));
                Assert.That(faults[0].DeviceType, Is.EqualTo(DeviceType.Telescope));
            }
        }

        [Test]
        [Category("bench")] // §42.4 stalled op — loopback-only, runs in the default job too
        public async Task A_slew_the_mount_accepts_but_never_completes_publishes_a_stall_fault_AND_fails_the_instruction() {
            // The device takes the goto (PUT answers success) but Slewing stays false and the
            // position never approaches the target, so the settle poll exhausts its bound. Five
            // polls here instead of the production 6000 (#1265): same code path, half a second.
            await using var mount = ScriptedAlpacaDevice.Start(path =>
                path.EndsWith("/tracking", StringComparison.Ordinal) ? "true"
                : path.EndsWith("/slewing", StringComparison.Ordinal) ? "false"
                : path.EndsWith("/atpark", StringComparison.Ordinal) ? "false"
                : path.EndsWith("/athome", StringComparison.Ordinal) ? "false"
                : path.EndsWith("/rightascension", StringComparison.Ordinal) ? "1.0"
                : path.EndsWith("/declination", StringComparison.Ordinal) ? "-40.0"
                : path.EndsWith("/equatorialsystem", StringComparison.Ordinal) ? "1"
                : null);
            var (hub, faults) = Hub();

            using var svc = new TelescopeService(faults: hub) { RefreshPeriod = Tick, SlewSettleMaxPolls = 5 };
            var device = new DiscoveredDeviceDto(
                UniqueId: "mount-under-test", Name: "Bench Mount", Type: DeviceType.Telescope,
                HostName: mount.BaseUri.Host, IpAddress: mount.BaseUri.Host, IpPort: mount.BaseUri.Port,
                AlpacaDeviceNumber: 0, UseHttps: false);
            await svc.ConnectAsync(new ConnectRequestDto(device), idempotencyKey: null, CancellationToken.None);
            await WaitForAsync(async () => (await svc.GetAsync(CancellationToken.None))?.State == EquipmentConnectionState.Connected,
                TimeSpan.FromSeconds(15), "the mount to connect");

            var target = new Coordinates(Angle.ByHours(5.5), Angle.ByDegree(20.0), Epoch.JNOW);
            var ex = await Assert.ThrowsAsync<SequenceEntityFailedException>(() =>
                ((ITelescopeMediator)svc).SlewToCoordinatesAsync(target, MoveAsker.Session, CancellationToken.None));
            Assert.That(ex!.Message, Does.Contain("was not confirmed settled within the"));

            lock (faults) {
                Assert.That(faults, Has.Count.EqualTo(1), "the stalled slew published exactly one fault");
                Assert.That(faults[0].Kind, Is.EqualTo(EquipmentFaultKind.StallTimeout));
                Assert.That(faults[0].DeviceType, Is.EqualTo(DeviceType.Telescope));
            }
        }

        // `description` completes "timed out after 10s waiting for …", so it
        // names the condition being awaited, not the failure.
        private static Task WaitForAsync(Func<Task<bool>> condition, TimeSpan timeout, string description) =>
            Poll.UntilAsync(condition, timeout, description);
    }
}