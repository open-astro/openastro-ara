#region "copyright"

/*
    Copyright (c) 2026 - present Open Astro contributors

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using AscomShutter = ASCOM.Common.DeviceInterfaces.ShutterState;

namespace OpenAstroAra.Test {

    /// <summary>A dome driver whose shutter takes a moment to move, and that writes down whether the mount was in its park
    /// when a command came.</summary>
    internal sealed class SlowDome(Func<bool> mountIsParked) : FakeDeviceAdapter, IDomeDevice {
        private AscomShutter _shutter = AscomShutter.Open;
        private AscomShutter _target = AscomShutter.Open;
        private int _readsLeft;
        private readonly List<string> _commands = new();
        /// <summary>Every shutter command the driver got.</summary>
        public IReadOnlyList<string> Commands { get { lock (_commands) { return [.. _commands]; } } }

        /// <summary>A person, or a wall switch, brings the shutter there: Ara sees only the reading.</summary>
        public void ByHand(AscomShutter shutter) {
            lock (_commands) {
                (_shutter, _target) = (shutter, shutter);
            }
        }

        private void Move(string command, AscomShutter onTheWay, AscomShutter target) {
            lock (_commands) {
                _commands.Add(command + (mountIsParked() ? ", mount parked" : ", mount NOT parked"));
                (_shutter, _target, _readsLeft) = (onTheWay, target, 5);
            }
        }

        public AscomShutter ShutterStatus {
            get {
                ThrowIfPassFails();
                lock (_commands) {
                    if (_shutter != _target && --_readsLeft <= 0) {
                        _shutter = _target;
                    }
                    return _shutter;
                }
            }
        }
        public void OpenShutter() => Move("open", AscomShutter.Opening, AscomShutter.Open);
        public void CloseShutter() => Move("close", AscomShutter.Closing, AscomShutter.Closed);
        /// <summary>The dome no longer answers at all.</summary>
        public void Goes() => (ReadFails, Answers) = (true, false);
        public void ComesBack() => (ReadFails, Answers) = (false, true);
        public bool Slewing { get { ThrowIfReadFails(); return false; } }
        public double Azimuth => 10;
        public bool AtHome => false;
        public bool AtPark => false;
        public bool CanSetShutter => true;
        public bool CanSetAzimuth => false;
        public bool CanSyncAzimuth => false;
        public bool CanPark => false;
        public bool CanFindHome => false;
        public bool CanSetPark => false;
        public void SlewToAzimuth(double azimuth) { }
        public void SyncToAzimuth(double azimuth) { }
        public void Park() { }
        public void SetPark() { }
        public void FindHome() { }
        public void AbortSlew() { }
    }

    /// <summary>The mount driver: Park starts a slew that ends in the park a moment later.</summary>
    internal sealed class ParkingMount {
        private long _parkedAt = long.MaxValue;
        private int _parks, _unparks, _trackingOn;
        /// <summary>The driver takes the unpark and stays in its park.</summary>
        public volatile bool StaysParked;
        /// <summary>How long the way to its park takes.</summary>
        public volatile int ParkTakesMs = 300;
        public Action OnUnpark { get; set; } = () => { };
        /// <summary>The unpark it took before is done now.</summary>
        public void IsUnparked() => Volatile.Write(ref _parkedAt, long.MaxValue);
        public void Attach(FakeTelescopeDevice fake) {
            fake.AtParkScript = () => Parked;
            fake.SlewingScript = () => Volatile.Read(ref _parkedAt) is var at && at != long.MaxValue && Environment.TickCount64 < at;
            fake.OnCommand = () => {
                // Park counts itself before this runs; an Unpark does not.
                var parks = fake.Parks;
                if (parks > _parks) {
                    _parks = parks;
                    Volatile.Write(ref _parkedAt, Environment.TickCount64 + ParkTakesMs);
                    return;
                }
                Interlocked.Increment(ref _unparks);
                if (!StaysParked) {
                    Volatile.Write(ref _parkedAt, long.MaxValue);
                }
                OnUnpark();
            };
            fake.OnTrackingWrite = on => {
                if (on) {
                    Interlocked.Increment(ref _trackingOn);
                }
            };
        }
        public bool Parked => Environment.TickCount64 >= Volatile.Read(ref _parkedAt);
        /// <summary>How often it was told to leave its park, and to track.</summary>
        public (int Unparks, int TrackingOn) Moves => (Volatile.Read(ref _unparks), Volatile.Read(ref _trackingOn));
    }

    /// <summary>The real mount service and the real dome service, connected to those two drivers.</summary>
    internal sealed class RealMountAndDome : IDisposable {
        public ParkingMount Driver { get; } = new();
        public FakeMountRig Mount { get; private set; } = null!;
        public SlowDome Shutter { get; private set; } = null!;
        public DomeService Dome { get; private set; } = null!;
        /// <summary>Null = not connected.</summary>
        public DomeShutter? Reads => Dome.GetReading() is { Connected: true } dome ? dome.Shutter : null;

        public static async Task<RealMountAndDome> ConnectAsync() {
            var gear = new RealMountAndDome();
            gear.Mount = await FakeMountRig.ConnectAsync(configure: gear.Driver.Attach);
            gear.Shutter = new SlowDome(() => gear.Driver.Parked);
            gear.Dome = new DomeService {
                RefreshPeriod = TimeSpan.FromMilliseconds(20),
                DeviceFactory = _ => gear.Shutter,
                CommandPolicy = DomeService.DomePolicy with { HardTimeout = TimeSpan.FromSeconds(5), PollInterval = TimeSpan.FromMilliseconds(5), MaxPolls = 60 },
            };
            await gear.ConnectTheDomeAsync();
            return gear;
        }

        public async Task ConnectTheDomeAsync() {
            Shutter.ComesBack();
            await Dome.ConnectAsync(new ConnectRequestDto(new DiscoveredDeviceDto("dome", "Roll-off", OpenAstroAra.Server.Contracts.DeviceType.Dome, "127.0.0.1", "127.0.0.1", 1, 0, false)),
                null, CancellationToken.None);
            await FakeMountRig.WaitForAsync(() => Dome.GetStatus() is { CanSetShutter: true, Shutter: not (DomeShutter.Unknown or DomeShutter.Error) }, "the dome");
        }

        public async Task ByHandAsync(AscomShutter shutter, DomeShutter reads) {
            Shutter.ByHand(shutter);
            await DomeReadsAsync(reads);
        }

        public Task DomeReadsAsync(DomeShutter? shutter) => FakeMountRig.WaitForAsync(() => Reads == shutter, "the dome to read " + (shutter?.ToString() ?? "not connected"));

        public void Dispose() {
            Mount.Dispose();
            Dome.Dispose();
            Shutter.Dispose();
        }
    }
}
