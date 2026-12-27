#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Alpaca.Clients;
using ASCOM.Common.DeviceInterfaces;
using ASCOM.Common.DeviceStateClasses;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.IO;
using System.Net.Http;
using System.Net.Sockets;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

// ADR 0011 rule 4 — the Alpaca adapter of the Telescope. It holds the Alpaca client, sends the calls the
// service used to send, and is the only place that builds one (ADR 0003). Tests hand the service a fake.

internal interface ITelescopeDevice : IDeviceAdapter {
    bool Slewing { get; }
    double RightAscension { get; }
    double Declination { get; }
    double TargetRightAscension { get; }
    double TargetDeclination { get; }
    DriveRate TrackingRate { get; set; }
    bool Tracking { get; set; }
    bool AtPark { get; }
    bool AtHome { get; }
    bool IsPulseGuiding { get; }
    PointingState SideOfPier { get; set; }
    EquatorialCoordinateType EquatorialSystem { get; }
    AlignmentMode AlignmentMode { get; }
    bool CanSlewAsync { get; }
    bool CanSlew { get; }
    bool CanSync { get; }
    bool CanPark { get; }
    bool CanUnpark { get; }
    bool CanSetTracking { get; }
    bool CanPulseGuide { get; }
    bool CanFindHome { get; }
    bool CanSetPierSide { get; }
    double FocalLength { get; }
    double ApertureDiameter { get; }
    ITrackingRates TrackingRates { get; }
    IList<string> SupportedActions { get; }
    double SiteLatitude { get; set; }
    double SiteLongitude { get; set; }
    double SiteElevation { get; set; }
    /// <summary>The mount's clock (#2071). Read as UTC whatever Kind the client hands back; written as UTC.</summary>
    DateTime UTCDate { get; set; }
    /// <summary>The mount's local sidereal time in hours, from its own clock and longitude (#2071).</summary>
    double SiderealTime { get; }
    bool CanMoveAxis(TelescopeAxis axis);
    IAxisRates AxisRates(TelescopeAxis axis);
    string Action(string name, string parameters);
    PointingState DestinationSideOfPier(double raHours, double decDegrees);
    void MoveAxis(TelescopeAxis axis, double rate);
    void AbortSlew();
    void Park();
    void Unpark();
    void FindHome();
    void SlewToCoordinatesAsync(double raHours, double decDegrees);
    void SyncToCoordinates(double raHours, double decDegrees);
    /// <summary>#2067 — the mount's state in one answer, with the driver's own time stamp on it (ASCOM Platform 7
    /// DeviceState); null, or with no <c>TimeStamp</c>, from a driver that has none.</summary>
    TelescopeState? ReadState() => null;
    /// <summary>The mount's guide rates, degrees per second (ASCOM GuideRateRightAscension / GuideRateDeclination).
    /// A test double that does not know them throws, which reads as "the mount does not say".</summary>
    double GuideRateRightAscension { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
    double GuideRateDeclination { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
    bool CanSetGuideRates => false;
}

internal sealed class AlpacaTelescopeDevice : ITelescopeDevice {
    private readonly AlpacaTelescope client;
    // #2067 — MoveAxis and AbortSlew go out on a client of their own: the library gives both 100 s and then sends them
    // again, so one that hung could reach the mount minutes after the move or the stop it belonged to.
    private readonly AlpacaTelescope motion;
    // A start has one too, with the library's 100 s: a driver carries it out however long its link takes (AlpacaBridge: 12 s
    // and more), and only its answer says that the motor runs from now on.
    private readonly AlpacaTelescope starts;
    private volatile bool _disconnected; // by Ara
    private readonly Connections _connections;
    private int _connected; // 1: counted in _connections

    /// <summary>How many of Ara's connections to one mount are open: sessions, and short ones for a late stop. The driver knows
    /// only connected or not, so only the last one to end disconnects it.</summary>
    private sealed class Connections {
        public int Open;
    }

    private static readonly ConcurrentDictionary<string, Connections> _connectionsTo = new(StringComparer.OrdinalIgnoreCase);

    private AlpacaTelescopeDevice(AlpacaTelescope client, AlpacaTelescope motion, AlpacaTelescope starts, Connections connections) {
        _connections = connections;
        this.client = client;
        this.motion = motion;
        this.starts = starts;
    }

    public static ITelescopeDevice Create(DiscoveredDeviceDto device) => Create(device, MotionTimeoutSeconds);

    /// <summary>How long the driver gets to answer a MoveAxis 0 or an AbortSlew: longer than the stalls seen on the rig (4 s).
    /// It is sent once (<see cref="SendMotion"/>); the caller decides what comes next.</summary>
    internal const int MotionTimeoutSeconds = 8;

    [SuppressMessage("Reliability", "CA2000:Dispose objects before losing scope",
        Justification = "The adapter owns the AlpacaTelescope; the lifecycle disposes the adapter.")]
    internal static ITelescopeDevice Create(DiscoveredDeviceDto device, int motionTimeoutSeconds) {
        var host = AlpacaDeviceAddress.Host(device);
        var client = new AlpacaTelescope(AlpacaDeviceAddress.Scheme(device),
            host, device.IpPort, device.AlpacaDeviceNumber, strictCasing: false, logger: null);
        // The same client number: a driver sees one client (AlpacaBridge ties a motor to the client that started it).
        var motion = new AlpacaTelescope(AlpacaDeviceAddress.Scheme(device), host, device.IpPort, device.AlpacaDeviceNumber,
            longDeviceResponseTimeout: motionTimeoutSeconds, clientNumber: client.ClientConfiguration.ClientNumber,
            strictCasing: false, logger: null, numberOfRetries: 0);
        var starts = new AlpacaTelescope(AlpacaDeviceAddress.Scheme(device), host, device.IpPort, device.AlpacaDeviceNumber,
            clientNumber: client.ClientConfiguration.ClientNumber, strictCasing: false, logger: null, numberOfRetries: 0);
        return new AlpacaTelescopeDevice(client, motion, starts,
            _connectionsTo.GetOrAdd($"{host}:{device.IpPort}/{device.AlpacaDeviceNumber}", _ => new Connections()));
    }

    /// <summary>The wait before the second try of a motor command whose connection was refused.</summary>
    internal static readonly TimeSpan RefusedRetryAfter = TimeSpan.FromMilliseconds(100);

    /// <summary>Sends a motor command: once, or a second time when the box refused the connection (its driver restarts), since
    /// nothing was sent then. Any other failure may have reached the mount, and is the caller's.</summary>
    internal static void SendMotion(Action send) {
        try {
            send();
        } catch (SocketException ex) when (ex.SocketErrorCode == SocketError.ConnectionRefused) {
            Thread.Sleep(RefusedRetryAfter);
            send();
        }
    }

    /// <summary>The driver gave no answer: the command, or the read, may have reached it.</summary>
    internal static bool IsNoAnswer(Exception? ex) => ex is TimeoutException or HttpRequestException or SocketException or IOException;

    public void Connect() {
        if (Interlocked.Exchange(ref _connected, 1) == 0) {
            OpenOne();
        }
        AlpacaConnect.Connect(client);
        // Asked once and kept by the library, which takes a failed answer for an old driver (ReadState then has no stamp):
        // asked here, while the driver has just answered, not in the middle of a stall.
        _ = client.InterfaceVersion;
        // The library tests the connection on a client's first use, for up to 1 s: here, not on a stop. It does not throw.
        _ = motion.InterfaceVersion;
        _ = starts.InterfaceVersion;
        _asksTheMountForEachValue = AsksTheMountForEachValue();
    }
    public bool Connected => client.Connected;
    public void Stop() => AbortSlew();
    public void Disconnect() {
        _disconnected = true;
        CloseOne(Interlocked.Exchange(ref _connected, 0), client);
    }

    private void OpenOne() {
        lock (_connections) { // waits for a disconnect on its way
            _connections.Open++;
        }
    }

    private void CloseOne(int counted, AlpacaTelescope? on) {
        lock (_connections) {
            _connections.Open -= counted;
            if (_connections.Open == 0 && on is not null) {
                on.Connected = false;
            }
        }
    }

    /// <summary>#2067 — the motor commands' clients are left to the garbage collector: disposing them cuts a start short that is
    /// on its way to the mount, and then nobody knows when the motor runs, nor has a client to stop it with.</summary>
    public void Dispose() {
        CloseOne(Interlocked.Exchange(ref _connected, 0), on: null);
        client.Dispose();
    }
    public bool Slewing => client.Slewing;
    public double RightAscension => client.RightAscension;
    public double Declination => client.Declination;
    public double TargetRightAscension => client.TargetRightAscension;
    public double TargetDeclination => client.TargetDeclination;
    public DriveRate TrackingRate { get => client.TrackingRate; set => client.TrackingRate = value; }
    public bool Tracking { get => client.Tracking; set => client.Tracking = value; }
    public bool AtPark => client.AtPark;
    public bool AtHome => client.AtHome;
    public bool IsPulseGuiding => client.IsPulseGuiding;
    public PointingState SideOfPier { get => client.SideOfPier; set => client.SideOfPier = value; }
    public EquatorialCoordinateType EquatorialSystem => client.EquatorialSystem;
    public AlignmentMode AlignmentMode => client.AlignmentMode;
    public bool CanSlewAsync => client.CanSlewAsync;
    public bool CanSlew => client.CanSlew;
    public bool CanSync => client.CanSync;
    public bool CanPark => client.CanPark;
    public bool CanUnpark => client.CanUnpark;
    public bool CanSetTracking => client.CanSetTracking;
    public bool CanPulseGuide => client.CanPulseGuide;
    public bool CanFindHome => client.CanFindHome;
    public bool CanSetPierSide => client.CanSetPierSide;
    public double FocalLength => client.FocalLength;
    public double ApertureDiameter => client.ApertureDiameter;
    public ITrackingRates TrackingRates => client.TrackingRates;
    public IList<string> SupportedActions => client.SupportedActions;
    public double SiteLatitude { get => client.SiteLatitude; set => client.SiteLatitude = value; }
    public double SiteLongitude { get => client.SiteLongitude; set => client.SiteLongitude = value; }
    public double SiteElevation { get => client.SiteElevation; set => client.SiteElevation = value; }
    // #2071 — the wire carries no offset, so a Local value read back or written would be off by the Pi's
    // UTC offset: a read is normalised to UTC (Unspecified means UTC), and a write always sends UTC.
    public DateTime UTCDate {
        get => AsUtc(client.UTCDate);
        set => client.UTCDate = AsUtc(value);
    }
    public double SiderealTime => client.SiderealTime;
    public bool CanMoveAxis(TelescopeAxis axis) => client.CanMoveAxis(axis);
    public IAxisRates AxisRates(TelescopeAxis axis) => client.AxisRates(axis);
    public string Action(string name, string parameters) => client.Action(name, parameters);
    public PointingState DestinationSideOfPier(double raHours, double decDegrees) => client.DestinationSideOfPier(raHours, decDegrees);
    public void MoveAxis(TelescopeAxis axis, double rate) {
        try {
            SendMotion(() => (rate == 0 ? motion : starts).MoveAxis(axis, rate));
        } catch (ASCOM.NotConnectedException) when (rate == 0 && _disconnected) {
            // #2067 — AlpacaBridge 5.0.2 carries out a start that was on its way when Ara disconnected, and then refuses its stop.
            OpenOne();
            try {
                lock (starts) { // a connect changes the client's time limit while it lasts
                    AlpacaConnect.Connect(starts);
                }
                SendMotion(() => motion.MoveAxis(axis, 0));
            } finally {
                CloseOne(1, starts);
            }
        }
    }
    public void AbortSlew() => SendMotion(motion.AbortSlew);

    private bool _asksTheMountForEachValue;
    private volatile bool _stateIsSlow;

    /// <summary>A whole state that takes longer than this is slow: one takes 2 to 3 s where the mount answers in 0.3 s.</summary>
    internal TimeSpan SlowStateAfter { get; set; } = TimeSpan.FromSeconds(3);

    /// <summary>#2067 — the iOptron driver of AlpacaBridge before 7.0 asks the mount about ten times, one after the other, for one
    /// state: 8 to 15 s where each reply takes 1 s, and the stops wait in the same line. Once a state was slow, only the position
    /// and Slewing are asked for, two or three questions. Ara stamps them as that driver stamps a state: with the time they were
    /// in. Any other driver is asked for its state however long it takes: its stamp may say that an answer is an old one, and the
    /// single values do not.</summary>
    public TelescopeState? ReadState() {
        if (!_asksTheMountForEachValue) {
            return client.TelescopeState;
        }
        if (_stateIsSlow) {
            return ReadPositionAndSlewing();
        }
        var state = Task.Run(() => client.TelescopeState);
        if (Task.WaitAny([state], SlowStateAfter) == 0) {
            return state.GetAwaiter().GetResult();
        }
        // That state is on its way and cannot be called back. Whichever is in first is this reading.
        _stateIsSlow = true;
        var values = Task.Run(ReadPositionAndSlewing);
        var first = Task.WhenAny(state, values).GetAwaiter().GetResult();
        var other = first == state ? values : state;
        _ = other.ContinueWith(t => t.Exception, CancellationToken.None, TaskContinuationOptions.OnlyOnFaulted, TaskScheduler.Default);
        return (first.IsFaulted ? other : first).GetAwaiter().GetResult();
    }

    /// <summary>All at once: on a slow network they would take a multiple of the time one after the other. The pier side costs the
    /// mount nothing: that driver works it out from the position.</summary>
    private TelescopeState ReadPositionAndSlewing() {
        var ra = Task.Run(() => client.RightAscension);
        var dec = Task.Run(() => client.Declination);
        var slewing = Task.Run(() => ValueOrNull(() => client.Slewing));
        var side = Task.Run(() => ValueOrNull(() => client.SideOfPier));
        Task.WhenAll(ra, dec, slewing, side).GetAwaiter().GetResult();
        return new TelescopeState {
            RightAscension = ra.Result, Declination = dec.Result, Slewing = slewing.Result, SideOfPier = side.Result, TimeStamp = DateTime.UtcNow,
        };
    }

    /// <summary>Null for a value the driver refuses: it leaves such a one out of its state.</summary>
    private static T? ValueOrNull<T>(Func<T> read) where T : struct {
        try {
            return read();
        } catch (Exception ex) when (!IsNoAnswer(ex)) {
            return null;
        }
    }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A driver that does not say what it is is read as any other: by its whole state.")]
    private bool AsksTheMountForEachValue() {
        try {
            return client.DriverInfo.Contains("AlpacaCore iOptron", StringComparison.OrdinalIgnoreCase)
                && int.TryParse(client.DriverVersion.Split('.')[0], NumberStyles.None, CultureInfo.InvariantCulture, out var major) && major < 7;
        } catch (Exception) {
            return false;
        }
    }

    public void Park() => client.Park();
    public void Unpark() => client.Unpark();
    public void FindHome() => client.FindHome();
    public void SlewToCoordinatesAsync(double raHours, double decDegrees) => client.SlewToCoordinatesAsync(raHours, decDegrees);
    public void SyncToCoordinates(double raHours, double decDegrees) => client.SyncToCoordinates(raHours, decDegrees);
    public double GuideRateRightAscension { get => client.GuideRateRightAscension; set => client.GuideRateRightAscension = value; }
    public double GuideRateDeclination { get => client.GuideRateDeclination; set => client.GuideRateDeclination = value; }
    public bool CanSetGuideRates => client.CanSetGuideRates;

    internal static DateTime AsUtc(DateTime value) => value.Kind switch {
        DateTimeKind.Local => value.ToUniversalTime(),
        DateTimeKind.Unspecified => DateTime.SpecifyKind(value, DateTimeKind.Utc),
        _ => value,
    };
}