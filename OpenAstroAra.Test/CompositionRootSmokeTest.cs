#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.AspNetCore.Builder;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using NUnit.Framework;
using OpenAstroAra.Sequencer.Connections;
using System.Linq;
using System.Threading;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Server;
using OpenAstroAra.Server.Services;
using System;
using System.IO;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#1128 — builds the daemon's REAL composition root (<see cref="Program.BuildApp"/>,
    /// everything <c>Main</c> does before <c>app.Run()</c>) against a throw-away profile directory
    /// and resolves the sequencer-facing mediator aliases from it. #1089 found
    /// the guider's alias had silently reverted to the headless stub since #346 because no test
    /// ever built the Program.cs graph; this one fails the moment an alias points anywhere but the
    /// live service singleton.</summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    // Sets the process-wide profile-dir environment variable and replaces the global Serilog
    // logger (BuildApp installs the §29.9 file sink, as Main does); any future fixture that also
    // calls BuildApp needs the same isolation. Building is network-free today — Kestrel binds in
    // Run, and no singleton the startup reconciliation or boot probes resolve opens a socket or
    // starts Alpaca discovery in its constructor — but it does run the real startup side effects
    // against the temp dir (SQLite catalog, the capture scan, the orphan sweeps).
    [NonParallelizable]
    public class CompositionRootSmokeTest {

        private string profileDir = null!;
        private string? previousProfileDir;
        private WebApplication app = null!;

        private string exchangeDir = null!;
        private string? previousExchangeDir;

        [OneTimeSetUp]
        public void BuildTheDaemon() {
            profileDir = Path.Combine(Path.GetTempPath(), $"oara-composition-{Guid.NewGuid():N}");
            Directory.CreateDirectory(profileDir);
            previousProfileDir = Environment.GetEnvironmentVariable("OPENASTROARA_PROFILE_DIR");
            Environment.SetEnvironmentVariable("OPENASTROARA_PROFILE_DIR", profileDir);
            // #1248 — a stale storage result planted BEFORE the build: BuildApp's eager resolve of
            // IStorageDeviceService runs the boot sweep, and the test below asserts it is gone
            // without ever resolving the service itself.
            exchangeDir = Path.Combine(profileDir, "storage-exchange");
            Directory.CreateDirectory(exchangeDir);
            var stale = Path.Combine(exchangeDir, "cancelled.result");
            File.WriteAllText(stale, "0\n");
            File.SetLastWriteTimeUtc(stale, DateTime.UtcNow - StorageDeviceService.SweepMinimumAge - TimeSpan.FromMinutes(1));
            previousExchangeDir = Environment.GetEnvironmentVariable(StorageDeviceService.ExchangeDirEnvVar);
            Environment.SetEnvironmentVariable(StorageDeviceService.ExchangeDirEnvVar, exchangeDir);
            app = Program.BuildApp([], services => {
                // What Program.cs itself registers, read before the test seams replace it.
                productionSupervisor = services.Last(d => d.ServiceType == typeof(IGuiderProcessSupervisor)).ImplementationType;
                TestHostSeams.Replace(services);
                // #2071 — the time sync as Program.cs builds it, but with a clock setter that never touches
                // this machine's clock and a kernel probe that reports no NTP sync (a CI runner usually has
                // one), so the mount-clock test below starts with no trusted time on every host.
                services.Replace(ServiceDescriptor.Singleton<TimeSyncService>(sp => new TimeSyncService(
                    sp.GetRequiredService<Microsoft.Extensions.Logging.ILogger<TimeSyncService>>(),
                    clockSetter: new NoClockSetter(),
                    profiles: sp.GetService<IProfileStore>(),
                    kernelClock: new NoKernelSync())));
            });
        }

        private Type? productionSupervisor;

        private sealed class NoClockSetter : ISystemClockSetter {
            public bool TrySet(DateTimeOffset utc) => false;
        }

        private sealed class NoKernelSync : IKernelClockSyncProbe {
            public bool IsSynchronized() => false;
        }

        /// <summary>A mount whose sidereal time follows its own clock, at the profile's site.</summary>
        private sealed class WiredMountClock(double lat, double lng) : TelescopeService.IMountClock {
            private readonly Lock gate = new();
            private DateTime clock = DateTime.UtcNow - TimeSpan.FromHours(6.8); // RC51: hours slow
            public int Writes;
            public DateTime UtcDate { get { lock (gate) { return clock; } } }
            public void SetUtcDate(DateTime utc) { lock (gate) { clock = utc; Writes++; } }
            public double SiderealTime => SiteAstrometry.LocalSiderealTimeDeg(new DateTimeOffset(UtcDate), lng) / 15.0;
            public double Latitude => lat;
            public double Longitude => lng;
            public bool Slewing => false;
        }

        [Test]
        public void The_mount_keeps_its_pier_side_over_a_restart() =>
            Assert.That(app.Services.GetRequiredService<TelescopeService>().PierSideStore, Is.InstanceOf<FilePierSideStore>(), "#2355");

        [Test]
        public async Task A_trusted_time_sync_sets_the_mount_clock_and_opens_the_GoTo_and_polar_align_gate() {
            // #2071 — every other mount-clock test builds the services by hand. This one pins Program.cs: drop
            // the time-sync resolver from the TelescopeService factory and the gate is off (GoTo on a stale
            // mount clock again, the RC51 failure); drop FollowClock(...) and a sync never writes the mount's
            // clock; drop mountClock: from the PolarAlignService factory and polar alignment is not gated.
            var mount = app.Services.GetRequiredService<TelescopeService>();
            Assert.That(app.Services.GetRequiredService<IMountClockGate>(), Is.SameAs(mount));
            var polar = app.Services.GetRequiredService<IPolarAlignService>();
            var polarGate = typeof(PolarAlignService)
                .GetField("_mountClock", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
                .GetValue(polar);
            Assert.That(polarGate, Is.SameAs(mount), "polar alignment asks the same mount-clock gate as GoTo");

            var site = app.Services.GetRequiredService<IProfileStore>().GetSiteSettings();
            var fake = new WiredMountClock(site.LatitudeDeg, site.LongitudeDeg);
            mount.MountClockSource = () => fake;
            try {
                Assert.That(mount.MountClockMotionRefusal(), Does.StartWith("Mount clock not verified"),
                    "with no trusted time and no check the gate is closed, which it only is when Program.cs wires the time sync");
                await app.Services.GetRequiredService<ITimeSyncService>()
                    .PushAsync(new TimeSyncPushRequestDto("client", DateTimeOffset.UtcNow), CancellationToken.None);
                var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
                while ((Volatile.Read(ref fake.Writes) == 0 || mount.MountClockMotionRefusal() is not null) && DateTime.UtcNow < deadline) {
                    await Task.Delay(50);
                }
                Assert.Multiple(() => {
                    Assert.That(Volatile.Read(ref fake.Writes), Is.GreaterThanOrEqualTo(1), "a client sync writes the mount's UTCDate");
                    Assert.That(mount.MountClockMotionRefusal(), Is.Null, "the written and checked mount clock opens the gate");
                });
            } finally {
                mount.MountClockSource = null;
            }
        }

        // #2141 — Rig Occupancy as Program.cs composes it: a running Polar Align Routine holds the mount and the
        // main camera, so the composed Bahtinov busy reason names it; a held centering gate is a Center under way.
        // Drop either registration, or put the Bahtinov reason back on the run registry, and this fails.
        [Test]
        public async Task The_composed_rig_occupancy_names_polar_alignment_and_centering_and_the_bahtinov_readout_refuses() {
            const System.Reflection.BindingFlags Private = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
            var occupancy = app.Services.GetRequiredService<RigOccupancy>();
            Assert.That(occupancy.Holder(), Is.Null, "an idle rig is free");

            var polar = app.Services.GetRequiredService<IPolarAlignService>();
            var active = typeof(PolarAlignService).GetField("_active", Private)!;
            active.SetValue(polar, true);
            try {
                Assert.That(occupancy.Holder(RigHolding.Mount), Is.EqualTo("polar alignment"));
                var refused = await Assert.ThrowsAsync<RefusalException>(() => app.Services.GetRequiredService<IBahtinovFocusService>()
                    .StartAsync(new BahtinovFocusStartRequestDto(), CancellationToken.None));
                Assert.That(refused!.Message, Does.Contain("polar alignment is running"));
                Assert.That(refused.Parameters["routine"], Is.EqualTo("polar_align"));
            } finally {
                active.SetValue(polar, false);
            }

            var gate = (SemaphoreSlim)typeof(CenteringService).GetField("_centeringGate", Private)!
                .GetValue(app.Services.GetRequiredService<ICenteringService>())!;
            await gate.WaitAsync();
            try {
                Assert.That(occupancy.Holder(RigHolding.MainCamera), Is.EqualTo("centering"));
            } finally {
                gate.Release();
            }
            Assert.That(occupancy.Holder(), Is.Null);
        }

        [Test]
        public void The_composed_daemon_takes_no_pushed_update_until_it_is_switched_on() {
            Assert.That(app.Services.GetRequiredService<PushedUpdateSetting>().On, Is.False,
                "the route has no login and no signature check, and the package installs as root");
        }

        [TestCase("1", true)]
        [TestCase(" TRUE ", true)]
        [TestCase("yes", true)]
        [TestCase("0", false)]
        [TestCase("no", false)]
        [TestCase("", false)]
        public void An_environment_switch_is_on_only_for_1_true_or_yes(string value, bool on) {
            const string Name = "OPENASTROARA_TEST_SWITCH";
            Environment.SetEnvironmentVariable(Name, value);
            try {
                Assert.That(Program.IsSwitchedOn(Name), Is.EqualTo(on));
            } finally {
                Environment.SetEnvironmentVariable(Name, null);
            }
        }

        // The second name is the `routine` of an another-routine-running refusal: the app has words for each. Only the copy
        // has none, as it holds no camera and no focuser.
        private static readonly (string, string)[] ComposedRoutines = {
            (RigOccupancy.Session, "plan"), ("polar alignment", "polar_align"), ("centering", "center"), (RigOccupancy.EndNight, "end_night"),
            (RigOccupancy.GuidingStep, "guiding_step"), ("the mount position check", "position_check"), ("filter-offset calibration", "offset_calibration"),
            ("autofocus", "autofocus"), ("the Bahtinov focus readout", "bahtinov"), ("guide-camera focus", "guide_focus"), ("the guide dark build", "guide_darks"),
            ("the rotation readout", "rotation"), ("Live View", "live_view"), ("a disk-to-disk copy", "other"),
        };

        // #2143 — every routine is registered once, in this order: the Session first (it names a refusal during a run),
        // and filter-offset calibration before autofocus (a stop ends the job before it starts its next run).
        [Test]
        public void The_composed_rig_occupancy_registers_every_routine_in_order() {
            var routines = (System.Array)typeof(RigOccupancy)
                .GetField("_routines", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
                .GetValue(app.Services.GetRequiredService<RigOccupancy>())!;
            var names = routines.Cast<object>().Select(r => ((string)r.GetType().GetProperty("Name")!.GetValue(r)!, (string)r.GetType().GetProperty("Token")!.GetValue(r)!)).ToArray();

            Assert.That(names, Is.EqualTo(ComposedRoutines));
        }

        // GET /server/busy — a dark build from the calibration screens is in no routine: the composed answer asks the guider.
        [Test]
        public void The_composed_rig_busy_asks_the_guider_for_a_calibration_build() {
            var building = typeof(GuiderService).GetField("_calibrationBuildInProgress",
                System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!;
            var guider = app.Services.GetRequiredService<GuiderService>();
            var busy = app.Services.GetRequiredService<RigBusy>();
            Assert.That(busy.Read().Busy, Is.False);
            building.SetValue(guider, true);
            try {
                Assert.That(busy.Read().Reason, Is.EqualTo(RigBusyReasons.Calibration));
            } finally {
                building.SetValue(guider, false);
            }
        }

        // #1951 — it is an optional argument, so a factory in Program.cs that leaves it out still builds and never waits.
        [Test]
        public void The_composed_restart_when_idle_asks_the_one_rig_busy() {
            var held = typeof(PlaceholderServerStateService).GetField("_rigBusy",
                System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!;
            Assert.That(held.GetValue(app.Services.GetRequiredService<IServerStateService>()), Is.SameAs(app.Services.GetRequiredService<RigBusy>()));
        }

        // #2142 — every composed stop ladder ends routines through the one register: Emergency Stop, the safety and fault
        // parks, End Night's ladder and the unattended shutdown's own ladder. A ladder composed without it stops no routine.
        [Test]
        public void Everything_that_reacts_to_a_lost_device_asks_the_one_HostGoingDown() {
            // #1901 — each takes it as an optional argument, so a factory in Program.cs that leaves it out still builds.
            const System.Reflection.BindingFlags Private = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
            var one = app.Services.GetRequiredService<HostGoingDown>();
            var supervisor = ActivatorUtilities.CreateInstance<SystemctlGuiderProcessSupervisor>(app.Services); // the seams replace the registered one
            Assert.Multiple(() => {
                foreach (var owner in new object[] {
                        app.Services.GetRequiredService<EquipmentFaultHub>(), app.Services.GetRequiredService<FaultReactionService>(),
                        app.Services.GetRequiredService<SafetyReactionService>(), app.Services.GetRequiredService<GuiderRecoveryCoordinator>(),
                        app.Services.GetRequiredService<EndNightService>(), supervisor }) {
                    Assert.That(owner.GetType().GetField("_goingDown", Private)!.GetValue(owner), Is.SameAs(one), owner.GetType().Name);
                }
            });
        }

        [Test]
        public async Task Every_composed_stop_ladder_reads_the_one_rig_occupancy() {
            const System.Reflection.BindingFlags Private = System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic;
            static object? Field(object owner, string name) => owner.GetType().GetField(name, Private)!.GetValue(owner);
            var occupancy = app.Services.GetRequiredService<RigOccupancy>();
            var ladders = new Dictionary<string, object> {
                ["emergency stop"] = app.Services.GetRequiredService<EmergencyStopService>(),
                ["safety park"] = app.Services.GetRequiredService<SafetyReactionService>(),
                ["fault park"] = app.Services.GetRequiredService<FaultReactionService>(),
                ["end night"] = app.Services.GetRequiredService<ShutdownLadder>(),
                ["unattended shutdown"] = Field(app.Services.GetRequiredService<UnattendedShutdownService>(), "_ladder")!,
            };
            Assert.Multiple(() => {
                foreach (var (name, ladder) in ladders) {
                    Assert.That(Field(ladder, "_occupancy"), Is.SameAs(occupancy), name);
                }
                // #2143 — End Night's ladder runs for End Night, so its own step leaves End Night alone.
                Assert.That(Field(ladders["end night"], "_routine"), Is.EqualTo(RigOccupancy.EndNight), "end night's routine");
            });

            // The composed Center has a stop: a ladder that asks for the mount reaches it (held gate: it never ends here).
            var gate = (SemaphoreSlim)Field(app.Services.GetRequiredService<ICenteringService>(), "_centeringGate")!;
            await gate.WaitAsync();
            try {
                var stops = await occupancy.StopAsync(RigHolding.Mount, MountStopReasons.EmergencyStop, TimeSpan.FromMilliseconds(100));
                Assert.That(stops.Single().Name, Is.EqualTo("centering"));
            } finally {
                gate.Release();
            }
        }

        [Test]
        public void The_test_host_resolves_the_fake_guider_supervisor_not_systemctl() {
            // The real supervisor runs `systemctl start|restart openastro-guider`; on a Linux desktop with a
            // polkit agent every test run popped a password dialog. Program.cs keeps the real one, and every
            // test host must swap it. A registration the override cannot reach fails this test: a second
            // registration after it, or an inline `new` in the GuiderService / recovery factories (the two
            // consumers' supervisor fields are read back below).
            var consumers = new object[] {
                app.Services.GetRequiredService<GuiderService>(),
                app.Services.GetRequiredService<GuiderRecoveryCoordinator>(),
            };
            var held = consumers.SelectMany(c => c.GetType()
                    .GetFields(System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)
                    .Where(f => f.FieldType == typeof(IGuiderProcessSupervisor))
                    .Select(f => f.GetValue(c)?.GetType()))
                .ToList();
            Assert.Multiple(() => {
                Assert.That(held, Has.Count.EqualTo(2), "GuiderService and GuiderRecoveryCoordinator each hold one supervisor");
                Assert.That(held, Is.All.EqualTo(typeof(TestHostSeams.FakeGuiderProcessSupervisor)));
                Assert.That(productionSupervisor, Is.EqualTo(typeof(SystemctlGuiderProcessSupervisor)),
                    "Program.cs registers the systemctl supervisor for the rig");
                Assert.That(app.Services.GetServices<IGuiderProcessSupervisor>().Select(s => s.GetType()),
                    Is.EqualTo(new[] { typeof(TestHostSeams.FakeGuiderProcessSupervisor) }));
                Assert.That(app.Services.GetRequiredService<IHostPoweroffStarter>(), Is.TypeOf<TestHostSeams.FakeHostPoweroffStarter>());
            });
        }

        [Test]
        public async Task A_device_layer_toast_lands_in_the_notification_inbox() {
            // #1174 — the boot wiring under test: BuildApp installs the Notifier → inbox bridge, so a
            // static Notifier.ShowWarning from the ported device code becomes a §46 Equipment/Warning
            // entry. Delete the Notifier.Use(...) line in Program.cs and this is the test that fails.
            Assert.That(OpenAstroAra.Core.Utility.Notification.Notifier.Current, Is.TypeOf<NotifierInboxBridge>(),
                "BuildApp must install the inbox bridge as the Notifier sink");
            var message = $"composition smoke toast {Guid.NewGuid():N}";
            OpenAstroAra.Core.Utility.Notification.Notifier.ShowWarning(message);

            var inbox = app.Services.GetRequiredService<INotificationService>();
            NotificationDto? posted = null;
            var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(10);
            while (posted is null && DateTime.UtcNow < deadline) {
                var page = await inbox.ListAsync(50, null, null, CancellationToken.None);
                // §58.10 may append "(severity raised — unattended hours)" to the text at night.
                posted = page.Items.FirstOrDefault(n => n.Message.StartsWith(message, StringComparison.Ordinal));
                if (posted is null) {
                    await Task.Delay(50);
                }
            }
            if (posted is null) {
                var page = await inbox.ListAsync(50, null, null, CancellationToken.None);
                await TestContext.Out.WriteLineAsync("inbox holds: " + string.Join(" | ", page.Items.Select(n => $"{n.Severity}/{n.Category}: {n.Message}")));
            }
            Assert.That(posted, Is.Not.Null, "the toast never reached the inbox");
            // A Warning, or Error when §58.10 raised it for unattended hours (the site is in darkness).
            Assert.That(posted!.Severity, Is.EqualTo(NotificationSeverity.Warning).Or.EqualTo(NotificationSeverity.Error));
            Assert.That(posted.Category, Is.EqualTo(NotificationCategory.Equipment));
        }

        [Test]
        public void Storage_service_is_built_eagerly_so_the_boot_sweep_runs() {
            // #1248 — the sweep is a constructor side effect; a lazily resolved singleton would
            // leave a cancelled request's leftover in tmpfs for the whole uptime (#1135). The file
            // planted in OneTimeSetUp must already be gone, with the service never resolved here.
            Assert.That(File.Exists(Path.Combine(exchangeDir, "cancelled.result")), Is.False,
                "BuildApp must resolve IStorageDeviceService itself (Program.cs #1135 eager resolve)");
        }

        [OneTimeTearDown]
        public async Task TearDownTheDaemon() {
            // BuildApp installed the process-global Notifier → inbox sink pointing at this root (#1174).
            OpenAstroAra.Core.Utility.Notification.Notifier.Use(null);
            await app.DisposeAsync();
            // BuildApp installs the §29.9 rolling file sink under the profile dir as Main does;
            // release the file so the directory can go (Main's finally does the same after Run).
            await Serilog.Log.CloseAndFlushAsync();
            Environment.SetEnvironmentVariable("OPENASTROARA_PROFILE_DIR", previousProfileDir);
            Environment.SetEnvironmentVariable(StorageDeviceService.ExchangeDirEnvVar, previousExchangeDir);
            // The pooled SQLite handle would keep the catalog file open past DisposeAsync on
            // Windows and leave the temp dir behind.
            Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();
            try {
                Directory.Delete(profileDir, recursive: true);
            } catch (IOException) {
            } catch (UnauthorizedAccessException) {
            }
        }

        [Test]
        public void Emergency_Stop_resolves_with_all_four_routine_services_registered() {
            // #1738 — Program.cs resolves these with GetService, so a missing registration would silently
            // drop that step from the stop.
            Assert.Multiple(() => {
                Assert.That(app.Services.GetRequiredService<EmergencyStopService>().KnowsDome, Is.True, "#2500");
                Assert.That(app.Services.GetRequiredService<EmergencyStopService>().KnowsFocuser, Is.True, "#2500");
                Assert.That(app.Services.GetService<IGuideFocusService>(), Is.Not.Null);
                Assert.That(app.Services.GetService<IBahtinovFocusService>(), Is.Not.Null);
                Assert.That(app.Services.GetService<AutofocusRunTracker>(), Is.Not.Null);
                Assert.That(app.Services.GetService<IPolarAlignService>(), Is.Not.Null);
            });
        }

        [Test]
        public void The_guider_learns_from_the_sequencer_whether_a_run_waits_for_the_camera() {
            Assert.That(app.Services.GetRequiredService<GuiderService>().RunWaitsForTheCamera?.Invoke(), Is.False, "wired, and no run (#2344)");
        }

        [Test]
        public void Centering_and_Rotate_camera_tell_the_guider_how_the_camera_stands() {
            var feed = app.Services.GetRequiredService<CameraAngleFeed>();
            Assert.That((app.Services.GetRequiredService<ICenteringService>() as CenteringService)?.CameraAngles, Is.SameAs(feed));
            Assert.That((app.Services.GetRequiredService<IRotationAssistService>() as RotationAssistService)?.CameraAngles, Is.SameAs(feed));
            var store = app.Services.GetRequiredService<IProfileStore>();
            store.PutPhd2Settings(store.GetPhd2Settings() with { GuiderSetupType = "oag" });

            feed.Report(new OpenAstroAra.PlateSolving.PlateSolveResult {
                Success = true, PositionAngle = 33, Flipped = true,
                Coordinates = new(OpenAstroAra.Astrometry.Angle.ByHours(5), OpenAstroAra.Astrometry.Angle.ByDegree(20), OpenAstroAra.Astrometry.Epoch.J2000),
            });

            Assert.That(store.GetCalibrationState().CameraAngle, Is.EqualTo(new CameraAngleDto(33, 20, true)), "wired to the guider (#2361)");
        }

        [Test]
        public async Task The_server_id_the_app_reads_is_the_one_in_the_profile_folder() {
            // BuildApp reads or makes it before the host starts, so mDNS and /server/info say the same id after a restart.
            var saved = (await File.ReadAllLinesAsync(Path.Combine(profileDir, ServerIdentityFile.FileName)))[0];
            Assert.That(ServerIdentity.Uuid, Is.EqualTo(saved));

            var info = ((Microsoft.AspNetCore.Routing.IEndpointRouteBuilder)app).DataSources.SelectMany(d => d.Endpoints)
                .OfType<Microsoft.AspNetCore.Routing.RouteEndpoint>()
                .Single(e => e.RoutePattern.RawText == "/api/v1/server/info");
            using var body = new MemoryStream();
            await info.RequestDelegate!(new Microsoft.AspNetCore.Http.DefaultHttpContext { RequestServices = app.Services, Response = { Body = body } });
            using var json = System.Text.Json.JsonDocument.Parse(body.ToArray());
            Assert.That(json.RootElement.GetProperty("server_uuid").GetString(), Is.EqualTo(saved));
            Assert.That(json.RootElement.GetProperty("server_uuid_saved").GetBoolean(), Is.True, "the app remembers the id only then");
            Assert.That(json.RootElement.GetProperty("safety_loops").GetBoolean(), Is.True, "the app warns at import without it");
            Assert.That(json.RootElement.GetProperty("camera_turns").GetBoolean(), Is.True, "the app promises the pause only then (#2344)");
        }

        [Test]
        public void Offset_calibration_resolves_from_the_composition_root() {
            // #1675 — POST /equipment/focuser/autofocus takes it as a parameter, so a missing dependency would break autofocus too.
            Assert.That(app.Services.GetRequiredService<FilterOffsetCalibrationService>(), Is.Not.Null);
        }

        private void AssertLive<TMediator, TService>() where TMediator : class where TService : class {
            object mediator = app.Services.GetRequiredService<TMediator>();
            object service = app.Services.GetRequiredService<TService>();
            Assert.That(mediator, Is.SameAs(service),
                $"{typeof(TMediator).Name} must be the live {typeof(TService).Name} singleton, not a headless stub — "
                + "the sequencer would otherwise report success while nothing drives the device (#1089)");
        }

        private void AssertSame<TA, TB>() where TA : class where TB : class {
            object a = app.Services.GetRequiredService<TA>();
            object b = app.Services.GetRequiredService<TB>();
            Assert.That(a, Is.SameAs(b), $"{typeof(TA).Name} and {typeof(TB).Name} must resolve to one singleton");
        }

        // #1194 — the production capture roots include the profile-dir frames fallback that
        // CameraService.ResolveFramesDir writes to when the save directory is unavailable. Only the
        // real composition root adds it (the constructor default has the save directory and the
        // store mount), so it is asserted here, against the app Program.cs builds.
        [Test]
        public void Frame_repository_serves_the_profile_dir_frames_fallback() {
            var repo = app.Services.GetRequiredService<IFrameRepository>() as SqliteFrameRepository;
            Assert.That(repo, Is.Not.Null, "the production IFrameRepository is the SQLite repository");
            var fallback = Path.Combine(profileDir, "frames", "manual");
            Directory.CreateDirectory(fallback);
            var fits = Path.Combine(fallback, "a.fits");
            File.WriteAllText(fits, "x");
            Assert.That(repo!.ConfinedExistingPath(fits), Is.EqualTo(Path.GetFullPath(fits)), "a frame written to the fallback root stays servable");
            var elsewhere = Path.Combine(profileDir, "not-frames", "b.fits");
            Directory.CreateDirectory(Path.GetDirectoryName(elsewhere)!);
            File.WriteAllText(elsewhere, "x");
            Assert.That(repo.ConfinedExistingPath(elsewhere), Is.Null, "the profile dir itself is not a root, only its frames/ child");
        }

        [Test]
        public void The_boot_connect_reaches_the_wheel_behind_the_router_and_the_guider() {
            // #1901 — neither is found the way the other devices are: the router stands in front of two wheels, and PHD2 is
            // not on the lifecycle module. The manual wheel connects at once, so there is nothing to wait for.
            var reconnector = app.Services.GetRequiredService<IEquipmentReconnector>();
            static DiscoveredDeviceDto Record(DeviceType type) => new("x", "x", type, "localhost", "127.0.0.1", 11111, 0, false);
            Assert.That(reconnector.BootConnectFor(Record(DeviceType.FilterWheel)), Is.Not.Null);
            Assert.That(reconnector.BootConnectFor(Record(DeviceType.Guider)), Is.SameAs(app.Services.GetRequiredService<GuiderService>()));
            Assert.That(reconnector.BootConnectFor(ManualFilterWheelService.Descriptor), Is.Null);
        }

        [Test] public void The_safety_monitor_of_the_sequencer_is_the_live_service() => AssertLive<OpenAstroAra.Sequencer.Connections.ISafetyMonitorRole, SafetyMonitorService>();
        [Test]
        public void The_autofocus_gate_watches_the_live_mount() {
            var gate = app.Services.GetRequiredService<OpenAstroAra.Sequencer.Interfaces.IAutofocusConditionGate>();
            Assert.That(typeof(DiagnosticsAutofocusGate)
                .GetField("_telescope", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
                .GetValue(gate), Is.InstanceOf<TelescopeService>(), "without it a trigger focuses on a parked mount");
        }

        [Test] public void Telescope_mediator_is_the_live_service() => AssertLive<ITelescopeMediator, TelescopeService>();
        [Test] public void Guider_role_is_the_live_service() => AssertLive<OpenAstroAra.Sequencer.Connections.IGuiderRole, GuiderService>();
        [Test] public void Guider_port_is_the_live_service() => AssertLive<IGuiderPort, GuiderService>();

        [Test]
        public void Resume_after_a_failed_flip_reaches_the_live_mount_and_safety_monitor() {
            // #1589 — Program.cs hands the sequencer service these by resolver. Without them Resume after a
            // failed flip would quietly be the plain Resume: nothing held, nothing brought back.
            var sequencer = app.Services.GetRequiredService<SequencerService>();
            Assert.That(sequencer.MountForResume, Is.SameAs(app.Services.GetRequiredService<TelescopeService>()));
            Assert.That(sequencer.SafetyMonitorForResume, Is.SameAs(app.Services.GetRequiredService<SafetyMonitorService>()));
            Assert.That(sequencer.GuiderForResume, Is.SameAs(app.Services.GetRequiredService<GuiderService>()), "a Resume waits for its calibration");
        }

        [Test]
        public void Resume_after_a_failed_flip_reaches_the_live_safety_reaction() {
            // #1589 — the safety reaction holds Ara's whole unsafe verdict: the safety monitor and the
            // weather limits. Without it Resume would unpark in wind that Ara itself calls unsafe.
            var sequencer = app.Services.GetRequiredService<SequencerService>();
            Assert.That(sequencer.SafetyReactionForResume, Is.SameAs(app.Services.GetRequiredService<SafetyReactionService>()));
        }

        [Test]
        public void The_weather_reaction_reaches_the_live_dome_the_emergency_stop_count_and_the_shutdown_ladder() {
            // #1901 — without the dome "Pause + park + close dome" would close nothing and say nothing.
            var safety = app.Services.GetRequiredService<SafetyReactionService>();
            Assert.That(safety.DomeForWeather, Is.SameAs(app.Services.GetRequiredService<DomeService>()));
            Assert.That(safety.KnowsEmergencyStopAndLadder, Is.True);
        }

        [Test]
        public void The_weather_reaction_reaches_the_live_reaction_to_a_lost_device() {
            // Without it a plan the weather paused would go on with its camera, mount or guider still missing.
            var safety = app.Services.GetRequiredService<SafetyReactionService>();
            Assert.That(safety.LostDevices, Is.SameAs(app.Services.GetRequiredService<FaultReactionService>()));
        }

        [Test]
        public void The_guider_hands_the_camera_over_through_the_one_custody_module() {
            // 2026-10-16 — a run with an abandoned Polar Align step paused at "Guiding did not start". The
            // hand-over is no longer wired by functions set in Program.cs: the guider takes the one
            // registered custody module, which Polar Align, guide focus and the live view reach through it.
            var guider = app.Services.GetRequiredService<GuiderService>();
            Assert.That(guider.Custody, Is.SameAs(app.Services.GetRequiredService<GuideCameraCustody>()));
            Assert.That(guider.Custody.Holder, Is.Null, "nothing holds the camera in a fresh daemon");
        }

        [Test]
        public void The_guider_asks_the_one_rig_occupancy_before_a_panel_starts_guiding() {
            Assert.That(app.Services.GetRequiredService<GuiderService>().Occupancy?.Invoke(), Is.SameAs(app.Services.GetRequiredService<RigOccupancy>()));
        }

        [Test] public void The_focuser_of_the_sequencer_is_the_live_service() => AssertLive<OpenAstroAra.Sequencer.Connections.IFocuserRole, FocuserService>();
        [Test] public void The_focuser_of_autofocus_is_the_live_service() => AssertLive<IFocuserPort, FocuserService>();
        [Test] public void The_camera_of_the_sequencer_is_the_live_service() => AssertLive<OpenAstroAra.Sequencer.Connections.ICameraRole, CameraService>();
        [Test] public void The_imaging_of_the_sequencer_is_the_live_camera_service() => AssertLive<IImagingRole, CameraService>();

        [Test]
        public void The_camera_drives_its_dew_heater_through_the_live_switch_service() {
            // #1545 — without the argument in Program.cs every Dew Heater step says that the camera has no heater.
            var resolve = (Func<IDewHeaterSwitch?>?)typeof(CameraService)
                .GetField("_dewHeater", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)!
                .GetValue(app.Services.GetRequiredService<CameraService>());
            Assert.That(resolve?.Invoke(), Is.SameAs(app.Services.GetRequiredService<SwitchService>()));
        }
        // #1298 — the filter wheel of the sequencer is the router in front of the live Alpaca wheel and the
        // manual wheel, and it is the SAME singleton the REST endpoints use.
        [Test] public void The_filter_wheel_of_the_sequencer_is_the_live_service() => AssertLive<IFilterWheelRole, FilterWheelRouter>();

        [Test]
        public void FilterWheel_rest_service_is_the_same_router() {
            Assert.That(app.Services.GetRequiredService<IFilterWheelService>(),
                Is.SameAs(app.Services.GetRequiredService<FilterWheelRouter>()));
            Assert.That(app.Services.GetRequiredService<IEquipmentDiscoveryService>(), Is.TypeOf<ManualDeviceDiscoveryService>());
        }
        [Test] public void The_rotator_of_the_sequencer_is_the_live_service() => AssertLive<OpenAstroAra.Sequencer.Connections.IRotatorRole, RotatorService>();
        [Test] public void The_rotator_of_centering_is_the_live_service() => AssertLive<IRotatorPort, RotatorService>();

        // An off-axis guider calibrates again when the rotator turned. An angle that nobody read is not one to compare with.
        [Test]
        public async Task The_guider_asks_the_live_rotator_for_its_angle() {
            var says = OpenAstroAra.TestHarness.Alpaca.ScriptedAlpacaDevice.Error("no angle yet");
            await using var box = OpenAstroAra.TestHarness.Alpaca.ScriptedAlpacaDevice.Start(path =>
                path.EndsWith("/mechanicalposition", StringComparison.Ordinal) ? Volatile.Read(ref says)
                : path.EndsWith("/position", StringComparison.Ordinal) ? "30.0"
                : path.EndsWith("/stepsize", StringComparison.Ordinal) ? "1.0"
                : path.EndsWith("/ismoving", StringComparison.Ordinal) || path.EndsWith("reverse", StringComparison.Ordinal) ? "false"
                : null);
            var guider = app.Services.GetRequiredService<GuiderService>();
            var rotator = app.Services.GetRequiredService<RotatorService>();
            await rotator.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto("composition-rotator", "Bench rotator", DeviceType.Rotator,
                "127.0.0.1", "127.0.0.1", box.BaseUri.Port, 0, false)), null, CancellationToken.None);
            try {
                await UntilAsync(() => rotator.IsCleanlyConnected);
                Assert.That(guider.RotatorMechanicalDeg!(), Is.Null);
                Volatile.Write(ref says, "212.5");
                await UntilAsync(() => rotator.GetMechanicalAngle() is not null);
                Assert.That(guider.RotatorMechanicalDeg!(), Is.EqualTo(212.5));
            } finally {
                await rotator.DisconnectAsync(null, CancellationToken.None);
                await UntilAsync(() => !rotator.IsConnected);
                await rotator.ForgetAsync(CancellationToken.None);
            }

            static async Task UntilAsync(Func<bool> done) {
                var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(15);
                while (!done()) {
                    Assert.That(DateTime.UtcNow, Is.LessThan(deadline), "timed out waiting for the rotator");
                    await Task.Delay(20);
                }
            }
        }

        [Test]
        public void The_rotator_reads_its_limits_from_the_profile() {
            var store = app.Services.GetRequiredService<IProfileStore>();
            var rotator = app.Services.GetRequiredService<RotatorService>();
            Assert.That(rotator.Limits, Is.Null, "a profile without limits");
            store.PutRigSetup(new RigSetupDto(RotatorMinAngleDeg: -170, RotatorMaxAngleDeg: 170));
            try {
                Assert.That(rotator.Limits, Is.EqualTo(new RotatorRange(-170, 170)));
            } finally {
                store.PutRigSetup(RigSetupDto.Default);
            }
        }

        [Test]
        public void Discovery_asks_the_bridge_address_of_the_profile() {
            var store = app.Services.GetRequiredService<IProfileStore>();
            var discovery = (ManualDeviceDiscoveryService)app.Services.GetRequiredService<IEquipmentDiscoveryService>();
            store.PutRigSetup(new RigSetupDto(AlpacaBridgeAddress: "bridge:6801"));
            try {
                Assert.That((discovery.Inner as BridgeAddressDiscoveryService)?.ProfileAddress, Is.EqualTo("bridge:6801"));
            } finally {
                store.PutRigSetup(RigSetupDto.Default);
            }
        }

        [Test] public void The_switches_of_the_sequencer_are_the_live_service() => AssertLive<OpenAstroAra.Sequencer.Connections.ISwitchRole, SwitchService>();
        [Test] public void The_dome_of_the_sequencer_is_the_live_service() => AssertLive<OpenAstroAra.Sequencer.Connections.IDomeRole, DomeService>();
        [Test] public void PlateSolve_camera_is_the_live_service() => AssertLive<IPlateSolveCamera, CameraService>();
        [Test] public void PlateSolve_filter_wheel_is_the_live_service() => AssertLive<IPlateSolveFilterWheel, FilterWheelRouter>();
        [Test] public void PlateSolve_mount_is_the_live_service() => AssertLive<IPlateSolveMount, TelescopeService>();
        [Test] public void PlateSolve_dome_is_the_live_service() => AssertLive<IPlateSolveDome, DomeService>();
        [Test] public void The_mount_whose_stops_hold_a_center_is_the_live_service() => AssertLive<IMountMotionControl, TelescopeService>();

        [Test]
        public void The_REST_services_and_their_mediator_aliases_are_one_singleton() {
            // Playbook §8.1: one singleton backs both the REST service and the mediator, so a REST
            // connect is what the sequencer sees. A second registration path would split them.
            AssertSame<ISafetyMonitorService, OpenAstroAra.Sequencer.Connections.ISafetyMonitorRole>();
            AssertSame<ITelescopeService, ITelescopeMediator>();
            AssertSame<IGuiderService, OpenAstroAra.Sequencer.Connections.IGuiderRole>();
            AssertSame<IGuiderService, IGuiderPort>();
            AssertSame<IFocuserService, OpenAstroAra.Sequencer.Connections.IFocuserRole>();
            AssertSame<IFocuserService, IFocuserPort>();
            AssertSame<ICameraService, OpenAstroAra.Sequencer.Connections.ICameraRole>();
            AssertSame<ICameraService, IImagingRole>();
            AssertSame<IFilterWheelService, IFilterWheelRole>();
            AssertSame<IFilterWheelService, IFilterWheelPort>();
            AssertSame<IRotatorService, OpenAstroAra.Sequencer.Connections.IRotatorRole>();
            AssertSame<IRotatorService, IRotatorPort>();
            AssertSame<ISwitchService, OpenAstroAra.Sequencer.Connections.ISwitchRole>();
            AssertSame<IDomeService, OpenAstroAra.Sequencer.Connections.IDomeRole>();
            AssertSame<IDomeService, IDomePort>();
        }
    }
}
