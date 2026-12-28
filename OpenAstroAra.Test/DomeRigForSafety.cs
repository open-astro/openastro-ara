#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Equipment.Equipment.MyDome;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.WsEvents;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1901 — a rig with a dome for the safety reaction: the reaction is real, the mount, the dome and the safety monitor
    /// are stand-ins. <see cref="Log"/> holds what was sent to the mount and the dome, in order.
    /// </summary>
    internal sealed class DomeRigForSafety : IDisposable {

        private static readonly OperationAcceptedDto Accepted = new(Guid.NewGuid(), "test", DateTimeOffset.UtcNow, null);

        private readonly Mock<IDomeMediator> _dome = new();
        private readonly List<string> _log = new();
        private readonly List<NotificationDto> _notices = new();
        private int _parkedReads;

        public Mock<ITelescopeService> Telescope { get; } = new();
        public Mock<ISequencerService> Sequencer { get; } = new();
        public SafetyReactionService Safety { get; private set; } = null!;
        public HostGoingDown Host { get; } = new();
        /// <summary>End Night or the unattended shutdown puts the rig to bed.</summary>
        public volatile bool LadderRuns;

        // The weather and the policy.
        public volatile string OnUnsafe = "pause_and_park";
        public volatile bool AutoResume = true;
        private bool? _safe = true;
        /// <summary>The state of a monitor that gives no reading: null = there is none. Error = it is lost, and the person did
        /// not disconnect it.</summary>
        public EquipmentConnectionState? MonitorState { get; set; }
        public bool MonitorLost { set => MonitorState = value ? EquipmentConnectionState.Error : null; }
        /// <summary>Null = on as soon as the rig has a station.</summary>
        public bool? WeatherLimits { get; set; }
        public volatile bool ProfileFails;
        /// <summary>What the weather station answers; null = the rig has none, and the weather limits are switched off.</summary>
        public ObservingConditionsDto? Station { get; set; }

        // The mount.
        public volatile bool MountParked;
        /// <summary>The mount does not answer when it is asked whether it is parked.</summary>
        public volatile bool MountSilent;
        /// <summary>A park reaches its position after this many fresh reads; int.MaxValue = never.</summary>
        public volatile int ReadsUntilParked = 1;
        public Func<Exception>? ParkThrows { get; set; }
        /// <summary>What the mount waits for before it answers a park.</summary>
        public Func<Task> ParkAnswers { get; set; } = () => Task.CompletedTask;
        public Action OnUnpark { get; set; } = () => { };
        /// <summary>What the word "safe again" to the apps waits for.</summary>
        public Func<Task> SafeIsSent { get; set; } = () => Task.CompletedTask;
        /// <summary>Who stopped the mount after the park was asked for.</summary>
        public volatile string? MountStoppedBy;

        // The dome.
        public volatile bool DomeConnected = true;
        /// <summary>Not connected because it stopped answering, not because the person disconnected it.</summary>
        public volatile bool DomeLost;
        public volatile bool DomeHasShutter = true;
        public volatile string DomeId = "dome-1";
        private int _shutter = (int)ShutterState.ShutterOpen;
        public ShutterState Shutter { get => (ShutterState)Volatile.Read(ref _shutter); set => Volatile.Write(ref _shutter, (int)value); }
        /// <summary>What a command to the shutter waits for before the shutter arrives.</summary>
        public Func<Task> Moving { get; set; } = () => Task.CompletedTask;
        /// <summary>Asked for each command: not null = the shutter does not arrive, and why.</summary>
        public Func<string, Exception?> ShutterFails { get; set; } = _ => null;

        private long _emergencyStops;
        public void EmergencyStop() => Interlocked.Increment(ref _emergencyStops);

        /// <summary>The runs the reaction pauses; the stand-in sequencer keeps them paused until they are released.</summary>
        public Guid Run { get; } = Guid.NewGuid();
        public volatile bool RunIsActive = true;

        public DomeRigForSafety() {
            var monitor = new Mock<ISafetyMonitorService>();
            monitor.Setup(m => m.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => _safe is { } safe
                ? new SafetyMonitorDto("sm1", "Cloudwatcher", EquipmentConnectionState.Connected, safe, DateTimeOffset.UtcNow.ToString("O"))
                : MonitorState is { } state ? new SafetyMonitorDto("sm1", "Cloudwatcher", state, false, DateTimeOffset.UtcNow.ToString("O")) : null);
            var profiles = new Mock<IProfileStore>();
            _station.Setup(w => w.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => Station);
            profiles.Setup(p => p.GetSafetyPolicies()).Returns(() => ProfileFails ? throw new InvalidOperationException("no profile") : new SafetyPoliciesDto(
                OnUnsafe: OnUnsafe, AutoResumeWhenSafe: AutoResume, ResumeDelayMin: 1,
                MeridianFlipAuto: true, MeridianPauseMin: 2, MeridianRecenter: true, MeridianRecalGuider: false,
                OnAltitudeLimit: "pause", ParkIfNoMoreTargets: true, OnGuiderLost: "pause",
                GuiderRetryTimeoutSec: 60, SkipTargetIfRecoveryFails: false, WeatherTriggersEnabled: WeatherLimits ?? (Station is not null || _realStation)));

            Telescope.Setup(t => t.ParkAsync(It.IsAny<ParkRequestDto>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Returns(() => {
                    if (ParkThrows?.Invoke() is { } refused) {
                        throw refused;
                    }
                    Note("park");
                    Interlocked.Exchange(ref _parkedReads, 0);
                    return ParkAnswersAsync();
                });
            Telescope.Setup(t => t.ReadParkedNowAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => {
                if (MountSilent) {
                    return null;
                }
                if (!MountParked && Interlocked.Increment(ref _parkedReads) >= ReadsUntilParked) {
                    MountParked = true;
                    Note("mount reads parked");
                }
                return MountParked;
            });
            Telescope.Setup(t => t.AbortReasonsSince(It.IsAny<long>()))
                .Returns(() => MountStoppedBy is { } by ? [MountStopReasons.Park, by] : [MountStopReasons.Park]);
            Telescope.Setup(t => t.UnparkAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Returns(() => {
                    Note("unpark");
                    MountParked = false;
                    OnUnpark();
                    return Task.FromResult(Accepted);
                });
            Telescope.Setup(t => t.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() =>
                new TelescopeDto("t1", "Mount", EquipmentConnectionState.Connected, null,
                    new TelescopeStateDto("idle", null, null, Tracking: false, Parked: MountParked, AtHome: false)));

            _dome.Setup(d => d.GetInfo()).Returns(() => new DomeInfo {
                Connected = DomeConnected, DeviceId = DomeId, CanSetShutter = DomeConnected && DomeHasShutter,
                ShutterStatus = DomeConnected ? Shutter : ShutterState.ShutterNone,
            });
            _dome.Setup(d => d.CloseShutter(It.IsAny<CancellationToken>())).Returns((CancellationToken ct) => MoveAsync("close", ShutterState.ShutterClosing, ShutterState.ShutterClosed, ct));
            _dome.Setup(d => d.OpenShutter(It.IsAny<CancellationToken>())).Returns((CancellationToken ct) => MoveAsync("open", ShutterState.ShutterOpening, ShutterState.ShutterOpen, ct));
            _dome.As<IDomeService>().Setup(d => d.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => new DomeDto(DomeId, "Dome",
                DomeConnected ? EquipmentConnectionState.Connected : DomeLost ? EquipmentConnectionState.Error : EquipmentConnectionState.Disconnected,
                DomeConnected ? new DomeCapabilitiesDto(DomeHasShutter, false, false, false, false) : null, new DomeStateDto("idle", null, false, false, false)));
            _dome.As<IDomeService>().Setup(d => d.AbortSlewAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>()))
                .Returns(() => {
                    Note("dome stop");
                    return Task.FromResult(Accepted);
                });

            Sequencer.Setup(s => s.PauseActiveRunsAsync(It.IsAny<CancellationToken>())).ReturnsAsync(() => RunIsActive ? [Run] : []);
            Sequencer.Setup(s => s.GetRunStateAsync(It.IsAny<Guid>(), It.IsAny<CancellationToken>())).ReturnsAsync((Guid id, CancellationToken _) =>
                new SequenceRunStateDto(id, Guid.NewGuid(), RunIsActive ? SequenceRunState.Paused : SequenceRunState.Stopped, null, null, DateTimeOffset.UtcNow, null, 0, 1, null));
            Sequencer.Setup(s => s.DaemonPausedRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), It.IsAny<CancellationToken>())).ReturnsAsync((IReadOnlyCollection<Guid> ids, CancellationToken _) => RunIsActive ? [.. ids] : []);
            Sequencer.Setup(s => s.ResumeRunsAsync(It.IsAny<IReadOnlyCollection<Guid>>(), true, It.IsAny<CancellationToken>()))
                .ReturnsAsync((IReadOnlyCollection<Guid> ids, bool _, CancellationToken _) => {
                    Note("resume");
                    return ids.Count;
                });

            _monitor = monitor;
            _profiles = profiles;
            Restart();
        }

        private readonly Mock<ISafetyMonitorService> _monitor;
        private readonly Mock<IProfileStore> _profiles;
        private readonly Mock<IObservingConditionsService> _station = new();
        private bool _realStation;

        /// <summary>The daemon starts again: a new reaction that knows nothing of the old one.</summary>
        public void Restart(Func<ISequencerService?>? sequencer = null, Func<IDomeMediator?>? dome = null, ITelescopeService? telescope = null,
                IObservingConditionsService? station = null, Func<ICenteringService?>? centering = null) {
            Safety?.Dispose();
            _realStation = station is not null;
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => {
                    lock (_log) {
                        _notices.Add(n);
                        _log.Add("told: " + n.Title);
                    }
                })
                .Returns(Task.CompletedTask);
            var apps = new Mock<IWsBroadcaster>();
            apps.Setup(a => a.PublishAsync(It.IsAny<WsEvent>(), It.IsAny<JsonElement>(), It.IsAny<CancellationToken>()))
                .Returns(async (WsEvent sent, JsonElement _, CancellationToken _) => {
                    if (sent == WsEventCatalog.SafetySafe) {
                        await SafeIsSent();
                    }
                });
            Safety = new SafetyReactionService(_monitor.Object, station ?? _station.Object, profiles: _profiles.Object, sequencerResolver: sequencer ?? (() => Sequencer.Object),
                telescope: telescope ?? Telescope.Object, notifications: notifications.Object, ws: apps.Object, centeringResolver: centering, goingDown: Host,
                dome: dome ?? (() => _dome.Object), emergencyStops: () => Interlocked.Read(ref _emergencyStops),
                shutdownLadderRuns: () => LadderRuns) {
                ResumeDelayFromMinutes = _ => TimeSpan.FromMilliseconds(30),
                UnparkPollInterval = TimeSpan.FromMilliseconds(5),
                UnparkTimeout = TimeSpan.FromMilliseconds(500),
                ParkedLimit = TimeSpan.FromSeconds(10),
                DomePollInterval = TimeSpan.FromMilliseconds(10),
                EmergencyStopPollInterval = TimeSpan.FromMilliseconds(5),
            };
        }

        private async Task<bool> MoveAsync(string command, ShutterState onTheWay, ShutterState arrived, CancellationToken ct) {
            Note(command);
            if (ShutterFails(command) is { } failure) {
                throw failure;
            }
            Shutter = onTheWay;
            await Moving().WaitAsync(ct);
            Shutter = arrived;
            return true;
        }

        private async Task<OperationAcceptedDto> ParkAnswersAsync() {
            await ParkAnswers();
            return Accepted;
        }

        public void Note(string what) {
            lock (_log) {
                _log.Add(what);
            }
        }

        /// <summary>Everything in order: commands, and "told: (title)" for each notice.</summary>
        public IReadOnlyList<string> Log {
            get {
                lock (_log) {
                    return [.. _log];
                }
            }
        }

        /// <summary>The commands alone.</summary>
        public IReadOnlyList<string> Commands => [.. Log.Where(line => !line.StartsWith("told: ", StringComparison.Ordinal) && line != "mount reads parked")];

        public IReadOnlyList<string> Titles => [.. Notices.Select(n => n.Title)];

        /// <summary>The commands to the dome.</summary>
        public IReadOnlyList<string> DomeCommands => [.. Commands.Where(line => line is "close" or "open" or "dome stop")];

        public IReadOnlyList<NotificationDto> Notices {
            get {
                lock (_log) {
                    return [.. _notices];
                }
            }
        }

        /// <summary>One poll that reads the weather as safe, unsafe or unknown (null: the monitor is gone).</summary>
        public Task WeatherAsync(bool? safe) {
            _safe = safe;
            return Safety.TickAsync();
        }

        /// <summary>One poll with these numbers from the weather station; the monitor stays as it is.</summary>
        public Task StationAsync(ObservingConditionsDto reads) {
            Station = reads;
            return Safety.TickAsync();
        }

        /// <summary>Unsafe, and everything that follows up to the closed dome.</summary>
        public async Task CloseForTheWeatherAsync() {
            await WeatherAsync(safe: false);
            await ToldAsync(SafetyReactionService.DomeClosedTitle);
        }

        /// <summary>Unsafe, with a mount that does not answer the park yet: the reaction is still at work. The result lets the
        /// mount answer and waits for the reaction's end.</summary>
        public async Task<Func<Task>> UnsafeWithASlowParkAsync() {
            var answer = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            ParkAnswers = () => answer.Task;
            var parks = Commands.Count(c => c == "park");
            var reaction = WeatherAsync(safe: false);
            await UntilAsync(() => Commands.Count(c => c == "park") > parks, "the park");
            return () => {
                ParkAnswers = () => Task.CompletedTask;
                answer.SetResult();
                return reaction;
            };
        }

        public Task ToldAsync(string title) => UntilAsync(() => Notices.Any(n => n.Title == title), "the notice \"" + title + "\"");

        public static async Task UntilAsync(Func<bool> condition, string what) {
            var sw = Stopwatch.StartNew();
            while (!condition()) {
                if (sw.Elapsed > TimeSpan.FromSeconds(10)) {
                    Assert.Fail("timed out waiting for " + what);
                }
                await Task.Delay(5);
            }
        }

        /// <summary>Long enough for the background work to do what it must not do: many polls.</summary>
        public static Task AWhileAsync() => Task.Delay(300);

        public void Dispose() {
            Safety.Dispose();
            Host.Dispose();
        }
    }
}
