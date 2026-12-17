#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Common.DeviceInterfaces;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;

namespace OpenAstroAra.Test {

    /// <summary>ADR 0011 rule 4 — the test adapter a device lifecycle runs against instead of a port.
    /// <see cref="Answers"/> drives the §42.3 probe (<see cref="ProbePermits"/> gates its failures);
    /// <see cref="ReadFails"/> makes the essential read throw; <see cref="HoldReads"/> holds it.</summary>
    internal class FakeDeviceAdapter : IDeviceAdapter {
        private int _connects;
        public volatile bool Answers = true;
        public volatile bool ReadFails;
        // When set, the essential read throws this instead of the generic failure (ASCOM.NotImplementedException: the driver lacks the read).
        public volatile Exception? ReadThrows;
        // When set, the essential read waits for it: a refresh tick stays in flight.
        public ManualResetEventSlim? HoldReads;
        // When set, each failed essential read first waits for a permit, so a test lets exactly N of them through.
        public SemaphoreSlim? ReadPermits;
        // When set, each failed probe first waits for a permit, so a test lets exactly N of them through.
        public SemaphoreSlim? ProbePermits;
        private int _failedProbes;
        public int FailedProbes => Volatile.Read(ref _failedProbes);
        private int _failedReads;
        public int FailedReads => Volatile.Read(ref _failedReads);
        public int Connects => Volatile.Read(ref _connects);
        private int _disconnects;
        public int Disconnects => Volatile.Read(ref _disconnects);
        public bool Disposed { get; private set; }

        // When set, records "connect" / "disconnect" in call order, so a test can assert which came first.
        public Action<string>? Trace;

        public void Connect() { Trace?.Invoke("connect"); Interlocked.Increment(ref _connects); }
        public bool Connected {
            get {
                if (Answers) {
                    return true;
                }
                ProbePermits?.Wait(TimeSpan.FromSeconds(10));
                Interlocked.Increment(ref _failedProbes);
                return false;
            }
        }
        public virtual void Stop() { }
        public void Disconnect() { Trace?.Invoke("disconnect"); Interlocked.Increment(ref _disconnects); }
        public void Dispose() => Disposed = true;

        protected void ThrowIfReadFails() {
            HoldReads?.Wait(TimeSpan.FromSeconds(10));
            if (ReadThrows is { } thrown) {
                Interlocked.Increment(ref _failedReads);
                throw thrown;
            }
            if (ReadFails) {
                ReadPermits?.Wait(TimeSpan.FromSeconds(10));
                Interlocked.Increment(ref _failedReads);
                throw new InvalidOperationException("CAA not responding");
            }
        }

        // The rest of a failing read pass: the same failure, without a second permit or count.
        protected void ThrowIfPassFails() {
            if (ReadFails) {
                throw new InvalidOperationException("CAA not responding");
            }
        }
    }

    internal sealed class FakeRotatorDevice : FakeDeviceAdapter, IRotatorDevice {
        // Scripts: IsMovingScript answers (or throws) each IsMoving read; OnMove runs inside a move call
        // (block it, or throw from it).
        public Func<bool>? IsMovingScript;
        public Action<float>? OnMove;
        public bool IsMoving => IsMovingScript?.Invoke() ?? false;
        public float MechanicalPosition => 10f;
        public float Position { get { ThrowIfReadFails(); return 10f; } }
        public bool Reverse { get; set; }
        public bool CanReverse => true;
        public float StepSize => 0.1f;
        public void MoveAbsolute(float position) => OnMove?.Invoke(position);
        public void MoveMechanical(float position) => OnMove?.Invoke(position);
        public void Sync(float position) { }
        public void Halt() { }
    }

    internal sealed class FakeDomeDevice : FakeDeviceAdapter, IDomeDevice {
        // Scripts: SlewingScript answers (or throws) each Slewing read; OnCommand runs inside a park / home /
        // slew / shutter call (block it, or throw from it).
        public Func<bool>? SlewingScript;
        public Action? OnCommand;
        public bool Slewing { get { ThrowIfReadFails(); return SlewingScript?.Invoke() ?? false; } }
        public double Azimuth => 180;
        public ShutterState ShutterStatus => ShutterState.Closed;
        public bool AtHome => false;
        public bool AtPark => true;
        public bool CanSetShutter => true;
        public bool CanSetAzimuth => true;
        public bool CanSyncAzimuth => true;
        public bool CanPark => true;
        public bool CanFindHome => true;
        public bool CanSetPark => true;
        public void SlewToAzimuth(double azimuth) => OnCommand?.Invoke();
        public void SyncToAzimuth(double azimuth) { }
        public void Park() => OnCommand?.Invoke();
        public void SetPark() { }
        public void FindHome() => OnCommand?.Invoke();
        public void OpenShutter() => OnCommand?.Invoke();
        public void CloseShutter() => OnCommand?.Invoke();
        public void AbortSlew() { }
    }

    internal sealed class FakeFlatDevice : FakeDeviceAdapter, IFlatDeviceDevice {
        public CoverStatus CoverState { get { ThrowIfReadFails(); return CoverStatus.Closed; } }
        public CalibratorStatus CalibratorState => CalibratorStatus.Off;
        public int Brightness => 0;
        public int MaxBrightness => 255;
        public void OpenCover() { }
        public void CloseCover() { }
        public void CalibratorOn(int brightness) { }
        public void CalibratorOff() { }
    }

    internal sealed class FakeObservingConditionsDevice : FakeDeviceAdapter, IObservingConditionsDevice {
        // The first sensor is the gated read of a pass; the others fail with it.
        public double Temperature { get { ThrowIfReadFails(); return 12.5; } }
        public double Humidity { get { ThrowIfPassFails(); return 40; } }
        public double DewPoint { get { ThrowIfPassFails(); return 1; } }
        public double Pressure { get { ThrowIfPassFails(); return 1010; } }
        public double CloudCover { get { ThrowIfPassFails(); return 5; } }
        public double WindSpeed { get { ThrowIfPassFails(); return 2; } }
        public double WindGust { get { ThrowIfPassFails(); return 3; } }
        public double WindDirection { get { ThrowIfPassFails(); return 90; } }
        public double RainRate { get { ThrowIfPassFails(); return 0; } }
        public double SkyQuality { get { ThrowIfPassFails(); return 21; } }
        public double SkyTemperature { get { ThrowIfPassFails(); return -20; } }
    }

    internal sealed class FakeSwitchDevice : FakeDeviceAdapter, ISwitchDevice {
        public short MaxSwitch { get { ThrowIfReadFails(); return 2; } }
        public string GetSwitchName(short id) => $"Port {id}";
        public string GetSwitchDescription(short id) => $"Port {id} description";
        public double GetSwitchValue(short id) => 1;
        public double MinSwitchValue(short id) => 0;
        public double MaxSwitchValue(short id) => 1;
        public double SwitchStep(short id) => 1;
        public bool CanWrite(short id) => true;
        // Runs inside a write (block it, or throw from it).
        public volatile Action<short, double>? OnSet;
        public void SetSwitchValue(short id, double value) => OnSet?.Invoke(id, value);
        // The driver's actions: set the list before the connect reads it; ActionResponder answers each
        // call (null = NotImplemented, as a driver without actions does). Every call is recorded.
        public List<string> Actions { get; } = [];
        public System.Collections.Concurrent.ConcurrentQueue<(string Name, string Parameters)> ActionCalls { get; } = new();
        public volatile Func<string, string, string>? ActionResponder;
        public IList<string> SupportedActions => Actions;
        public string Action(string name, string parameters) {
            ActionCalls.Enqueue((name, parameters));
            return ActionResponder is { } respond ? respond(name, parameters) : throw new ASCOM.NotImplementedException(name);
        }
    }

    internal sealed class FakeSafetyMonitorDevice : FakeDeviceAdapter, ISafetyMonitorDevice {
        public volatile bool Safe = true;
        public bool IsSafe { get { ThrowIfReadFails(); return Safe; } }
    }

    internal sealed class FakeFilterWheelDevice : FakeDeviceAdapter, IFilterWheelDevice {
        // Scripts: PositionScript answers (or throws) each Position read once set; OnSetPosition runs inside the
        // Position write (block it, or throw from it).
        public volatile Func<short>? PositionScript;
        public volatile Action<short>? OnSetPosition;
        public short Position {
            get { ThrowIfReadFails(); return PositionScript is { } script ? script() : (short)1; }
            set { OnSetPosition?.Invoke(value); }
        }
        public string[] Names => ["L", "R"];
        public int[] FocusOffsets => [0, 0];
    }

    internal sealed class FakeFocuserDevice : FakeDeviceAdapter, IFocuserDevice {
        private int _position = 500;
        // Scripts: IsMovingScript answers (or throws) each IsMoving read; OnMove runs inside a move call
        // (block it, or throw from it).
        public Func<bool>? IsMovingScript;
        public Action<int>? OnMove;
        public bool IsMoving => IsMovingScript?.Invoke() ?? false;
        public int Position { get { ThrowIfReadFails(); return Volatile.Read(ref _position); } }
        public double Temperature => 8;
        public bool TempComp { get; set; }
        public int MaxStep => 1000;
        public double StepSize => 5;
        public bool TempCompAvailable => true;
        public bool Absolute => true;
        /// <summary>When true a move lands at once; by default it changes nothing.</summary>
        public bool MoveLands { get; set; }
        public void Move(int position) { OnMove?.Invoke(position); if (MoveLands) { Volatile.Write(ref _position, position); } }
        public void Halt() { }
        public List<string> Actions { get; } = [];
        public System.Collections.Concurrent.ConcurrentQueue<string> ActionCalls { get; } = new();
        public volatile string CalibrationStatus = "NotCalibrated";
        public IList<string> SupportedActions => Actions;
        public string Action(string actionName, string actionParameters) {
            if (actionName != FocuserService.CalibrationStatusAction) {
                ActionCalls.Enqueue(actionName);
            }
            if (actionName == FocuserService.SetZeroAction) {
                Volatile.Write(ref _position, 0);
            }
            return actionName == FocuserService.CalibrationStatusAction ? CalibrationStatus : string.Empty;
        }
    }
    /// <summary>ADR 0011 rule 4 — a camera for the lifecycle tests. The essential read is <c>CameraState</c>
    /// (<see cref="FakeDeviceAdapter.ReadFails"/> and <see cref="FakeDeviceAdapter.ReadThrows"/> fail it);
    /// <see cref="Aborts"/> counts <c>AbortExposure</c> calls, which a teardown makes only on request.
    /// <see cref="ExposureFails"/> makes <c>StartExposure</c> throw, so a Live View frame fails fast.</summary>
    internal sealed class FakeCameraDevice : FakeDeviceAdapter, ICameraDevice {
        public volatile bool ExposureFails;
        public volatile bool Cooling;
        private int _aborts;
        public int Aborts => Volatile.Read(ref _aborts);
        public CameraState CameraState { get { ThrowIfReadFails(); return CameraState.Idle; } }
        public double CCDTemperature => -10;
        public bool CoolerOn { get => Cooling; set => Cooling = value; }
        public double CoolerPower => 30;
        public double SetCCDTemperature { get; set; } = -10;
        public double HeatSinkTemperature => throw new ASCOM.NotImplementedException(nameof(HeatSinkTemperature));
        public short PercentCompleted => 0;
        public IList<string> ReadoutModes => ["Normal"];
        public short ReadoutMode { get; set; }
        public IList<string> Gains => [];
        public IList<string> Offsets => [];
        public short Gain { get; set; }
        public int Offset { get; set; }
        public short BinX { get; set; } = 1;
        public short BinY { get; set; } = 1;
        public int NumX { get; set; } = 100;
        public int NumY { get; set; } = 100;
        public int StartX { get; set; }
        public int StartY { get; set; }
        public bool ImageReady => false;
        public object ImageArray => throw new InvalidOperationException("the fake camera holds no image");
        public SensorType SensorType => SensorType.Monochrome;
        public int CameraXSize => 100;
        public int CameraYSize => 100;
        public double PixelSizeX => 3.76;
        public double PixelSizeY => 3.76;
        public bool CanSetCCDTemperature => true;
        public bool CanAbortExposure => true;
        public int GainMin => 0;
        public int GainMax => 100;
        public int OffsetMin => 0;
        public int OffsetMax => 50;
        public int MaxBinX => 4;
        public int MaxBinY => 4;
        public double ExposureMin => 0.001;
        public double ExposureMax => 600;
        public double ExposureResolution => 0.001;
        public int MaxADU => 65535;
        public double ElectronsPerADU => 1;
        public double FullWellCapacity => 50000;
        public bool HasShutter => true;
        public string SensorName => "Fake sensor";
        public int BayerOffsetX => 0;
        public int BayerOffsetY => 0;
        public void StartExposure(double durationSec, bool light) {
            if (ExposureFails) {
                throw new InvalidOperationException("the fake camera cannot expose");
            }
        }
        public void AbortExposure() => Interlocked.Increment(ref _aborts);
        public override void Stop() => AbortExposure();
        public System.Threading.Tasks.Task<(ushort[] Pixels, int Width, int Height)?> DownloadImageBytesAsync(CancellationToken ct) =>
            System.Threading.Tasks.Task.FromResult<(ushort[] Pixels, int Width, int Height)?>(null);
    }

    /// <summary>ADR 0011 rule 4 — a mount for the lifecycle tests. <see cref="Latched"/> is AlpacaBridge's
    /// "Mount communications compromised": it keeps answering <c>Connected</c> while every read fails.
    /// <see cref="ReadFails"/> fails the position read the generic way.</summary>
    internal sealed class FakeTelescopeDevice : FakeDeviceAdapter, ITelescopeDevice {
        public const string LatchMessage = "Mount communications compromised";

        public volatile bool Latched;
        public volatile bool IsSlewing;
        // Scripts for the command tests: SlewingScript answers (or throws) each Slewing read, AtParkScript each
        // AtPark read; OnCommand runs inside a park / unpark / find-home / goto call (block it, or throw from
        // it), OnSync inside a sync, OnSideOfPierWrite inside the pier-side hint's write.
        public Func<bool>? SlewingScript;
        public Func<bool>? AtParkScript { get; set; }
        public Action? OnCommand;
        public Action? OnSync;
        public Action? OnSideOfPierWrite;
        public volatile bool CanSetPierSideValue;
        private int _aborts;
        public int Aborts => Volatile.Read(ref _aborts);
        private int _moveAxisStops;
        public int MoveAxisStops => Volatile.Read(ref _moveAxisStops);
        public bool TrackingOn { get; set; } = true;
        // #2070 — what the mount reports: AtHome and Dec (a false zero after a power loss reads AtHome, Dec 90).
        public volatile bool ReportsAtHome;
        public double Dec { get => Volatile.Read(ref _dec); set => Volatile.Write(ref _dec, value); }
        private double _dec = 30.0;
        private int _parks;
        public int Parks => Volatile.Read(ref _parks);
        private int _homes;
        public int Homes => Volatile.Read(ref _homes);
        private int _slews;
        public int Slews => Volatile.Read(ref _slews);
        public int Gotos => Slews;
        private int _syncs;
        public int Syncs => Volatile.Read(ref _syncs);
        private int _moveAxisStarts;
        public int MoveAxisStarts => Volatile.Read(ref _moveAxisStarts);
        private int _pierSideWrites;
        public int PierSideWrites => Volatile.Read(ref _pierSideWrites);
        public bool PierSideSettable { get => CanSetPierSideValue; set => CanSetPierSideValue = value; }

        private void ThrowIfLatched() {
            if (Latched) {
                throw new InvalidOperationException(LatchMessage);
            }
        }

        public bool Slewing {
            get {
                OnRead?.Invoke("slewing");
                ThrowIfLatched();
                if (SlewingReadFails) {
                    throw new InvalidOperationException("Slewing read timed out");
                }
                return SlewingScript?.Invoke() ?? IsSlewing;
            }
        }
        /// <summary>#2067 — runs on each read of RA, Dec, Slewing, Tracking and the pier side (<c>ra</c>, <c>dec</c>,
        /// <c>slewing</c>, <c>tracking</c>, <c>pier</c>), before it answers: a test holds the answer back.</summary>
        public volatile Action<string>? OnRead;
        /// <summary>#2173 — the Slewing read throws (a slow link mid-slew), while every other read answers.</summary>
        public volatile bool SlewingReadFails;
        /// <summary>#2173 — runs on each GoTo with its target (RA hours, Dec degrees), after it is counted.</summary>
        public volatile Action<double, double>? OnSlew;
        public double RightAscension { get { OnRead?.Invoke("ra"); ThrowIfLatched(); ThrowIfReadFails(); return Ra; } }
        /// <summary>The RA the mount reports (5 h unless a test points it elsewhere).</summary>
        public double Ra { get => Volatile.Read(ref _ra); set => Volatile.Write(ref _ra, value); }
        private double _ra = 5.0;
        public double Declination { get { OnRead?.Invoke("dec"); ThrowIfLatched(); return DecReads.TryDequeue(out var once) ? once : Dec; } }
        /// <summary>#2173 — Dec values the next reads answer once each (a bad read), before <see cref="Dec"/> again.</summary>
        public System.Collections.Concurrent.ConcurrentQueue<double> DecReads { get; } = new();
        public double TargetRightAscension => throw new InvalidOperationException("no target set");
        public double TargetDeclination => throw new InvalidOperationException("no target set");
        public DriveRate TrackingRate { get => DriveRate.Sidereal; set { } }
        public bool Tracking { get { OnRead?.Invoke("tracking"); ThrowIfLatched(); return TrackingOn; } set { TrackingOn = value; OnTrackingWrite?.Invoke(value); } }
        /// <summary>#2173 review — runs on each Tracking write, after it lands (a stop that races the GoTo's enable).</summary>
        public volatile Action<bool>? OnTrackingWrite;
        public bool AtPark { get { ThrowIfLatched(); return AtParkScript?.Invoke() ?? (ReportsArrival && _atPark); } }
        public bool AtHome {
            get {
                ThrowIfLatched();
                if (AtHomeReadFails) {
                    throw new InvalidOperationException("AtHome read timed out");
                }
                return ReportsAtHome || (ReportsArrival && _atHome);
            }
        }
        /// <summary>#2173 review — the AtHome read throws (a slow link, or a mount that lost power), while the others answer.</summary>
        public volatile bool AtHomeReadFails;
        // #2071 — opt-in: Park and FindHome report arriving, so a sequencer park or home completes.
        public volatile bool ReportsArrival;
        private volatile bool _atPark, _atHome;
        public bool IsPulseGuiding => false;
        public PointingState SideOfPier { get { OnRead?.Invoke("pier"); return Side; } set { Interlocked.Increment(ref _pierSideWrites); OnSideOfPierWrite?.Invoke(); } }
        /// <summary>#2173 — the pier side the mount reports (Normal = pierEast unless a test turns it).</summary>
        public volatile PointingState Side = PointingState.Normal;
        public EquatorialCoordinateType EquatorialSystem => CoordinateSystem;
        /// <summary>#2173 — the coordinate system the mount reports (topocentric, JNOW, unless a test sets another before connect).</summary>
        public volatile EquatorialCoordinateType CoordinateSystem = EquatorialCoordinateType.Topocentric;
        /// <summary>#2073 — the mount type; null makes the read throw, as a driver that does not implement it.</summary>
        public AlignmentMode? Alignment { get; set; } = AlignmentMode.GermanPolar;
        public AlignmentMode AlignmentMode => Alignment ?? throw new ASCOM.NotImplementedException("AlignmentMode");
        public bool CanSlewAsync => true;
        public bool CanSlew => true;
        public bool CanSync => SyncCapable;
        /// <summary>#2173 — the mount's Alpaca CanSync (true unless a test turns it off).</summary>
        public volatile bool SyncCapable = true;
        public bool CanPark => true;
        public bool CanUnpark => true;
        public bool CanSetTracking => true;
        public bool CanPulseGuide => true;
        public bool CanFindHome {
            get {
                if (CanFindHomeReadFails) {
                    throw new InvalidOperationException("CanFindHome read failed");
                }
                CanFindHomeHold?.Wait();
                return FindHomeCapable;
            }
        }
        /// <summary>#2173 review — the CanFindHome read throws (a driver or link fault), or blocks until the test sets the
        /// event (a slow link: the read times out).</summary>
        public volatile bool CanFindHomeReadFails;
        public volatile ManualResetEventSlim? CanFindHomeHold;
        /// <summary>#2173 — the mount's Alpaca CanFindHome (true unless a test turns it off).</summary>
        public volatile bool FindHomeCapable = true;
        public bool CanSetPierSide { get => PierSideSettable; set => PierSideSettable = value; }
        public double FocalLength => 0.5;
        public double ApertureDiameter => 0.1;
        public ITrackingRates TrackingRates => new FakeTrackingRates();
        public double SiteLatitude { get; set; }
        public double SiteLongitude { get; set; }
        public double SiteElevation { get; set; }
        public DateTime UTCDate { get; set; } = DateTime.UtcNow;
        public double SiderealTime => 0.0;
        public string DriverVersion { get; set; } = string.Empty;
        public string DriverInfo { get; set; } = string.Empty;
        public bool CanMoveAxis(TelescopeAxis axis) => true;
        public IAxisRates AxisRates(TelescopeAxis axis) => new FakeAxisRates();
        // The driver's actions: set the list before the connect reads it; ActionResponder answers each
        // call (null = NotImplemented, as a driver without actions does). Every call is recorded.
        public List<string> Actions { get; } = [];
        public System.Collections.Concurrent.ConcurrentQueue<(string Name, string Parameters)> ActionCalls { get; } = new();
        public volatile Func<string, string, string>? ActionResponder;
        public IList<string> SupportedActions => SupportedActionsReadFails
            ? throw new InvalidOperationException("SupportedActions read failed")
            : Actions;
        /// <summary>#2173 — the SupportedActions read throws (a driver or link fault).</summary>
        public volatile bool SupportedActionsReadFails;
        public string Action(string name, string parameters) {
            ActionCalls.Enqueue((name, parameters));
            return ActionResponder is { } respond ? respond(name, parameters) : throw new ASCOM.NotImplementedException(name);
        }
        /// <summary>#2173 — the driver says its FindHome is a real home-sensor search: it lists the capability's action and
        /// answers it with <paramref name="reply"/> (AlpacaBridge's shape by default).</summary>
        public void SaysHomeIsSensorSearch(string reply = "{\"sensor_search\": true, \"method\": \"zero_sensor_search\", \"model\": \"0036\"}") {
            Actions.Add(TelescopeService.HomeIsSensorSearchAction);
            ActionResponder = (name, _) => string.Equals(name, TelescopeService.HomeIsSensorSearchAction, StringComparison.OrdinalIgnoreCase)
                ? reply
                : throw new ASCOM.NotImplementedException(name);
        }
        public PointingState DestinationSideOfPier(double raHours, double decDegrees) => PointingState.Normal;
        /// <summary>#2067 — a MoveAxis that starts an axis throws this, after it is counted (the driver refused it, or its answer never came).</summary>
        public volatile Exception? MoveAxisThrows;
        /// <summary>#2067 — runs on each MoveAxis with its axis and rate, after it is counted: a test holds the answer back, or
        /// throws what the driver answers.</summary>
        public volatile Action<int, double>? OnMoveAxis;
        /// <summary>#2067 — runs on each AbortSlew, after it is counted; it may throw.</summary>
        public volatile Action? OnAbort;
        public void MoveAxis(TelescopeAxis axis, double rate) {
            CountMoveAxis(rate);
            OnMoveAxis?.Invoke((int)axis, rate);
            if (rate != 0 && MoveAxisThrows is { } thrown) {
                throw thrown;
            }
        }
        private void CountMoveAxis(double rate) { if (rate == 0) { Interlocked.Increment(ref _moveAxisStops); } else { Interlocked.Increment(ref _moveAxisStarts); } }
        public override void Stop() => AbortSlew();
        public void AbortSlew() {
            Interlocked.Increment(ref _aborts);
            OnAbort?.Invoke();
        }
        public void Park() {
            Interlocked.Increment(ref _parks);
            OnPark?.Invoke();
            if (ParkThrows is { } thrown) {
                throw thrown;
            }
            _atPark = true;
            OnCommand?.Invoke();
        }
        /// <summary>#2067 — runs on each Park and each FindHome, after it is counted: a test holds the answer back.</summary>
        public volatile Action? OnPark, OnFindHome;
        /// <summary>#2067 — Park throws this (counted first).</summary>
        public volatile Exception? ParkThrows;
        public void Unpark() => OnCommand?.Invoke();
        public void FindHome() {
            Interlocked.Increment(ref _homes);
            OnFindHome?.Invoke();
            if (FindHomeThrows is { } thrown) {
                throw thrown; // #2173 — the driver's FindHome failed: the mount did not home
            }
            _atHome = true;
            OnCommand?.Invoke();
        }
        /// <summary>#2173 — FindHome throws this (counted first, as a call that reached the driver).</summary>
        public volatile Exception? FindHomeThrows;
        // What the mount was told to do (#2071: a refused GoTo or Sync sends nothing; Park and Home always go).
        public void SlewToCoordinatesAsync(double raHours, double decDegrees) {
            Interlocked.Increment(ref _slews);
            OnSlew?.Invoke(raHours, decDegrees);
            if (ArrivesAtTarget) { Ra = raHours; Dec = decDegrees; }
            OnCommand?.Invoke();
        }
        /// <summary>#2139 — a GoTo lands at once on its target, so a mediator GoTo (which waits for arrival) returns.</summary>
        public volatile bool ArrivesAtTarget;
        public void SyncToCoordinates(double raHours, double decDegrees) {
            Interlocked.Increment(ref _syncs);
            if (SyncMovesReading) {
                Ra = raHours;
                Dec = decDegrees;
            }
            OnSync?.Invoke();
        }
        /// <summary>#2173 — a Sync the mount takes: its reported RA and Dec become the sync target (off: the mount ignores it).</summary>
        public volatile bool SyncMovesReading;

        private sealed class FakeTrackingRates : ITrackingRates {
            private readonly DriveRate[] _rates = [DriveRate.Sidereal];
            public int Count => _rates.Length;
            public DriveRate this[int index] => _rates[index];
            public System.Collections.IEnumerator GetEnumerator() => _rates.GetEnumerator();
            public void Dispose() { }
        }

        private sealed class FakeAxisRates : IAxisRates {
            private readonly IRate[] _rates = [new FakeRate(0.1, 4.0)];
            public int Count => _rates.Length;
            public IRate this[int index] => _rates[index];
            public System.Collections.IEnumerator GetEnumerator() => _rates.GetEnumerator();
            public void Dispose() { }
        }

        private sealed class FakeRate(double min, double max) : IRate {
            public double Minimum { get; set; } = min;
            public double Maximum { get; set; } = max;
            public void Dispose() { }
        }
    }
}
