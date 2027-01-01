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
using System.Threading.Tasks;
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
        // Every essential read so far, a held one included.
        private int _reads;
        public int Reads => Volatile.Read(ref _reads);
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
            var hold = HoldReads; // before the count: a test that saw the read may stop holding the next ones
            Interlocked.Increment(ref _reads);
            hold?.Wait(TimeSpan.FromSeconds(10));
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

    /// <summary>Tells when the background task that made a device call is over, with all it does after the call.
    /// <see cref="Mark"/> is called inside the device call: the value it sets leaves the thread together with the task.</summary>
    internal sealed class BackgroundTaskEnd {
        private readonly TaskCompletionSource _ended = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly AsyncLocal<bool> _inside;
        public BackgroundTaskEnd() => _inside = new(change => {
            if (change is { ThreadContextChanged: true, PreviousValue: true, CurrentValue: false }) {
                _ended.TrySetResult();
            }
        });
        public void Mark() => _inside.Value = true;
        public Task Ended => _ended.Task;
    }

    internal sealed class FakeRotatorDevice : FakeDeviceAdapter, IRotatorDevice {
        // Scripts: IsMovingScript answers (or throws) each IsMoving read; OnMove runs inside a move call
        // (block it, or throw from it); OnCommand inside a Reverse write or a Sync.
        public Func<bool>? IsMovingScript;
        public Action<float>? OnMove;
        public Action? OnCommand;
        private bool _reverse;
        public bool IsMoving => IsMovingScript?.Invoke() ?? false;
        /// <summary>Both angles.</summary>
        public float StandsAt { get; init; } = 10f;
        public float MechanicalPosition => StandsAt;
        public float Position { get { ThrowIfReadFails(); return StandsAt; } }
        public bool Reverse { get => _reverse; set { OnCommand?.Invoke(); _reverse = value; } }
        public bool CanReverse => true;
        public float StepSize => 0.1f;
        public void MoveAbsolute(float position) => OnMove?.Invoke(position);
        public void MoveMechanical(float position) => OnMove?.Invoke(position);
        public void Sync(float position) => OnCommand?.Invoke();
        public void Halt() { }
    }

    /// <summary>What Reverse does to the angles a driver reports: nothing (the simplest fake), the sky angle only (ZWO CAA,
    /// iOptron iFR) or both (PrimaLuceLab, OnStepX).</summary>
    internal enum ReverseMirrors { Nothing, Sky, Both }

    /// <summary>A rotator that really is somewhere: a move turns it, the short way round as most drivers do, and
    /// <see cref="Passed"/> keeps each whole degree it went through. At once, or <see cref="DegreesPerTick"/> each
    /// millisecond. <see cref="Moving"/> holds IsMoving up.</summary>
    internal sealed class SimRotatorDevice(double mechanicalDeg, double skyOffsetDeg = 0) : FakeDeviceAdapter, IRotatorDevice {
        private readonly object _gate = new();
        private readonly List<string> _calls = new();
        private readonly List<double> _passed = new();
        private double _mechanical = mechanicalDeg;
        private double _offset = skyOffsetDeg;
        private double _left; // still to turn, signed
        private bool _turning;
        public volatile bool Moving;
        public volatile bool MechanicalFails;
        /// <summary>This many reads of the mechanical angle fail, then they work again.</summary>
        public int LostReads;
        public ReverseMirrors Mirrors { get; init; }
        /// <summary>An end stop at 180: the rotator turns within -180..180 and never through it (PrimaLuceLab ARCO).</summary>
        public bool StopsAt180 { get; init; }
        public double DegreesPerTick { get; init; }
        /// <summary>Runs inside a move call, before the rotator turns.</summary>
        public Action<float>? OnMove;
        /// <summary>True: a move is accepted and nothing turns.</summary>
        public volatile bool Stuck;
        /// <summary>Every command in order: "mech 90", "sky 90", "halt".</summary>
        public string[] Calls { get { lock (_gate) { return _calls.ToArray(); } } }
        public double[] Passed { get { lock (_gate) { return _passed.ToArray(); } } }
        /// <summary>Where it really is, whatever Reverse makes of it.</summary>
        public double Mechanical { get { lock (_gate) { return _mechanical; } } set { lock (_gate) { _mechanical = value; } } }

        public bool IsMoving { get { lock (_gate) { return Moving || _turning; } } }
        public float MechanicalPosition {
            get {
                if (MechanicalFails || Interlocked.Decrement(ref LostReads) >= 0) { throw new InvalidOperationException("no angle"); }
                lock (_gate) { return (float)MechanicalOf(_mechanical); }
            }
        }
        public float Position { get { ThrowIfReadFails(); lock (_gate) { return (float)Wrap(SkyOf(_mechanical) + _offset); } } }
        public bool Reverse { get; set; }
        public bool CanReverse => true;
        public float StepSize => 0.1f;
        public void MoveAbsolute(float position) { Note($"sky {position:0.##}"); OnMove?.Invoke(position); double offset; lock (_gate) { offset = _offset; } Turn(SkyOf(position - offset)); }
        public void MoveMechanical(float position) { Note($"mech {position:0.##}"); OnMove?.Invoke(position); Turn(MechanicalOf(position)); }
        public void Sync(float position) { lock (_gate) { _offset = position - SkyOf(_mechanical); } }
        public void Halt() { Note("halt"); lock (_gate) { _left = 0; } }

        // A mirror is its own inverse, so these go both ways.
        private double SkyOf(double a) => Reverse && Mirrors != ReverseMirrors.Nothing ? Wrap(-a) : Wrap(a);
        private double MechanicalOf(double a) => Reverse && Mirrors == ReverseMirrors.Both ? Wrap(-a) : Wrap(a);

        private void Note(string call) { lock (_gate) { _calls.Add(call); } }
        private void Turn(double to) {
            if (Stuck) { return; }
            lock (_gate) {
                _left = StopsAt180 ? Signed(to) - Signed(_mechanical) : Signed(to - _mechanical);
                if (DegreesPerTick <= 0) {
                    while (_left != 0) { Step(1); }
                    return;
                }
                if (!_turning) {
                    _turning = true;
                    _ = Task.Run(TurnSlowly);
                }
            }
        }
        private async Task TurnSlowly() {
            while (true) {
                await Task.Delay(1);
                lock (_gate) {
                    if (_left == 0) { _turning = false; return; }
                    Step(DegreesPerTick);
                }
            }
        }
        private void Step(double by) {
            var step = Math.Abs(_left) <= by ? _left : Math.Sign(_left) * by;
            _passed.Add(_mechanical);
            _mechanical = Wrap(_mechanical + step);
            _left = Math.Abs(_left) <= by ? 0 : _left - step;
            _passed.Add(_mechanical);
        }
        private static double Wrap(double a) => ((a % 360) + 360) % 360;
        // Into (-180, 180].
        private static double Signed(double a) { var w = Wrap(a); return w > 180 ? w - 360 : w; }
    }

    internal sealed class FakeDomeDevice : FakeDeviceAdapter, IDomeDevice {
        // Scripts: SlewingScript answers (or throws) each Slewing read; OnCommand runs inside a park / home /
        // slew / shutter call (block it, or throw from it).
        public Func<bool>? SlewingScript;
        public Action? OnCommand;
        public bool Slewing { get { ThrowIfReadFails(); return SlewingScript?.Invoke() ?? false; } }
        /// <summary>Where the dome stands, whatever it was told.</summary>
        public double StandsAt { get; init; } = 180;
        public double Azimuth => StandsAt;
        /// <summary>Answers (or throws) each ShutterStatus read.</summary>
        public Func<ShutterState> ShutterScript { get; init; } = () => ShutterState.Closed;
        public ShutterState ShutterStatus => ShutterScript();
        public bool AtHome => false;
        public bool AtPark { get; init; } = true;
        /// <summary>Answers (or throws) each CanSetShutter read.</summary>
        public Func<bool> CanSetShutterScript { get; init; } = () => true;
        public bool CanSetShutter => CanSetShutterScript();
        public bool CanSetAzimuth { get; init; } = true;
        /// <summary>False: the dome says that it can neither park nor find its home position.</summary>
        public bool CanRest { get; init; } = true;
        public bool CanSyncAzimuth => true;
        public bool CanPark => CanRest;
        public bool CanFindHome => CanRest;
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
        // Runs inside an OpenCover call.
        public Action? OnCommand;
        public void OpenCover() => OnCommand?.Invoke();
        public void CloseCover() { }
        public void HaltCover() { }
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
        /// <summary>Port 1 is a camera's own dew heater, as AlpacaBridge lists it; null: an ordinary port.</summary>
        public (double Min, double Max, bool CanWrite)? Heater { get; init; }
        private (double Min, double Max, bool CanWrite)? HeaterAt(short id) => id == 1 ? Heater : null;
        public string GetSwitchName(short id) => HeaterAt(id) is null ? $"Port {id}" : "DewHeater";
        public string GetSwitchDescription(short id) => $"Port {id} description";
        public double GetSwitchValue(short id) => 1;
        public double MinSwitchValue(short id) => HeaterAt(id)?.Min ?? 0;
        public double MaxSwitchValue(short id) => HeaterAt(id)?.Max ?? 1;
        public double SwitchStep(short id) => 1;
        public bool CanWrite(short id) => HeaterAt(id)?.CanWrite ?? true;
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
        /// <summary>The list of filters cannot be read.</summary>
        public volatile bool NamesFail;
        public string[] Names { get => NamesFail ? throw new InvalidOperationException("no names") : _names; init => _names = value; }
        private readonly string[] _names = ["L", "R"];
        public int[] FocusOffsets { get; init; } = [0, 0];
    }

    internal sealed class FakeFocuserDevice : FakeDeviceAdapter, IFocuserDevice {
        private int _position = 500;
        // Scripts: IsMovingScript answers (or throws) each IsMoving read; OnMove runs inside a move call
        // (block it, or throw from it).
        public Func<bool>? IsMovingScript;
        public Action<int>? OnMove;
        public bool IsMoving => IsMovingScript?.Invoke() ?? false;
        public int Position { get { ThrowIfReadFails(); return Volatile.Read(ref _position); } }
        /// <summary>Null: the focuser has no temperature sensor, and the read throws.</summary>
        public double? SensorC { get; init; } = 8;
        public double Temperature => SensorC ?? throw new ASCOM.NotImplementedException();
        public bool TempComp { get; set; }
        public int MaxStep => 1000;
        public double StepSize => 5;
        public bool TempCompAvailable => true;
        public bool Absolute { get; init; } = true;
        /// <summary>When true a move lands at once; by default it changes nothing.</summary>
        public bool MoveLands { get; set; }
        /// <summary>What the last move asked for: a position, or steps when <see cref="Absolute"/> is false.</summary>
        public int LastTarget => Volatile.Read(ref _lastTarget);
        private int _lastTarget;
        public void Move(int position) { Volatile.Write(ref _lastTarget, position); OnMove?.Invoke(position); if (MoveLands) { Volatile.Write(ref _position, position); } }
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
        /// <summary>Runs inside a status read, which a capture never makes (block it to hold the watch still).</summary>
        public volatile Action? OnStatusRead;
        public CameraState CameraState { get { OnStatusRead?.Invoke(); ThrowIfReadFails(); return CameraState.Idle; } }
        private double _sensorC = -10;
        public double SensorC { get => Volatile.Read(ref _sensorC); set => Volatile.Write(ref _sensorC, value); }
        private double _powerPct = 30;
        public double PowerPct { get => Volatile.Read(ref _powerPct); set => Volatile.Write(ref _powerPct, value); }
        /// <summary>Every CoolerOn write, in order; <see cref="OnCoolerWrite"/> runs inside it (or throws from it).</summary>
        public System.Collections.Concurrent.ConcurrentQueue<bool> CoolerWrites { get; } = new();
        public volatile Action<bool>? OnCoolerWrite;
        /// <summary>Runs inside an abort (a ToupTek camera drops its TEC there).</summary>
        public volatile Action? OnAbort;
        private int _runtimeReads;
        public int RuntimeReads => Volatile.Read(ref _runtimeReads);
        private int _exposures;
        public int Exposures => Volatile.Read(ref _exposures);
        /// <summary>The camera finishes its exposures and hands over a 2x2 frame.</summary>
        public volatile bool HoldsImage;
        public double CCDTemperature { get { Interlocked.Increment(ref _runtimeReads); return SensorC; } }
        /// <summary>The camera accepts a cooler-on and keeps reading it as off.</summary>
        public volatile bool No12V;
        public bool CoolerOn { get => Cooling && !No12V; set { CoolerWrites.Enqueue(value); OnCoolerWrite?.Invoke(value); Cooling = value; } }
        public volatile bool PowerUnreadable;
        public double CoolerPower => PowerUnreadable ? throw new InvalidOperationException("no cooler power") : PowerPct;
        public double SetCCDTemperature { get; set; } = -10;
        public double HeatSinkTemperature => throw new ASCOM.NotImplementedException(nameof(HeatSinkTemperature));
        public short PercentCompleted => 0;
        /// <summary>The driver's readout modes; null: a driver without the list.</summary>
        public IList<string>? Modes { get; init; } = ["Normal"];
        public IList<string> ReadoutModes => Modes ?? throw new ASCOM.NotImplementedException(nameof(ReadoutModes));
        private int _readoutMode;
        /// <summary>Every readout-mode write, in order; <see cref="OnReadoutModeWrite"/> runs inside it first (or throws from it).</summary>
        public System.Collections.Concurrent.ConcurrentQueue<short> ReadoutModeWrites { get; } = new();
        public volatile Action<short>? OnReadoutModeWrite;
        public short ReadoutMode {
            get => (short)Volatile.Read(ref _readoutMode);
            set { OnReadoutModeWrite?.Invoke(value); Volatile.Write(ref _readoutMode, value); ReadoutModeWrites.Enqueue(value); }
        }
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
        public bool ImageReady => HoldsImage;
        public object ImageArray => throw new InvalidOperationException("the fake camera holds no image");
        /// <summary>Runs inside a read of the sensor type (or throws from it).</summary>
        public volatile Action? OnSensorTypeRead;
        public SensorType SensorType { get { OnSensorTypeRead?.Invoke(); return SensorType.Monochrome; } }
        public int CameraXSize { get; set; } = 100;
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
        /// <summary>1 in readout mode 0, 2 in mode 1, and so on: the electronics belong to the mode.</summary>
        public double ElectronsPerADU => 1 + ReadoutMode;
        public double FullWellCapacity => 50000;
        public bool HasShutter => true;
        public string SensorName => "Fake sensor";
        public int BayerOffsetX => 0;
        public int BayerOffsetY => 0;
        public void StartExposure(double durationSec, bool light) {
            if (ExposureFails) {
                throw new InvalidOperationException("the fake camera cannot expose");
            }
            Interlocked.Increment(ref _exposures);
        }
        public void AbortExposure() { Interlocked.Increment(ref _aborts); OnAbort?.Invoke(); }
        public override void Stop() => AbortExposure();
        public System.Threading.Tasks.Task<(ushort[] Pixels, int Width, int Height)?> DownloadImageBytesAsync(CancellationToken ct) =>
            System.Threading.Tasks.Task.FromResult<(ushort[] Pixels, int Width, int Height)?>(HoldsImage ? (new ushort[] { 100, 200, 300, 400 }, 2, 2) : null);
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
        /// <c>slewing</c>, <c>tracking</c>, <c>pier</c>), before it answers: a test holds the answer back. Tracking answers
        /// what it was when it was asked.</summary>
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
        public bool Tracking { get { var on = TrackingOn; OnRead?.Invoke("tracking"); ThrowIfLatched(); return TrackingReadThrows is { } thrown ? throw thrown : on; } set { TrackingOn = value; OnTrackingWrite?.Invoke(value); } }
        /// <summary>The Tracking read throws this, while every other read answers.</summary>
        public volatile Exception? TrackingReadThrows;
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
        /// <summary>#2067 — reads this mount's state, as the Alpaca adapter does; null: a driver that has none.</summary>
        public MountStateReader? States { get; set; }
        public ASCOM.Common.DeviceStateClasses.TelescopeState? ReadState(out bool valuesAlone) {
            valuesAlone = false;
            return States?.Read(out valuesAlone);
        }
        public void RefreshTook(TimeSpan took) => States?.RefreshTook(took);
        // #2071 — opt-in: Park and FindHome report arriving, so a sequencer park or home completes.
        public volatile bool ReportsArrival;
        private volatile bool _atPark, _atHome;
        public bool IsPulseGuiding => false;
        public PointingState SideOfPier { get { OnRead?.Invoke("pier"); return Side; } set { Interlocked.Increment(ref _pierSideWrites); OnSideOfPierWrite?.Invoke(); } }
        /// <summary>#2173 — the pier side the mount reports (Normal = pierEast unless a test turns it).</summary>
        public volatile PointingState Side = PointingState.Normal;
        public EquatorialCoordinateType EquatorialSystem => FrameRead?.Invoke() ?? CoordinateSystem;
        /// <summary>#2367 — answers each EquatorialSystem read instead of <see cref="CoordinateSystem"/>: a test holds the answer back,
        /// or throws.</summary>
        public volatile Func<EquatorialCoordinateType>? FrameRead;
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
            public DriveRate this[int index] => _rates[index - 1]; // from 1, as ASCOM has it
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
