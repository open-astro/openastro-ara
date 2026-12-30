#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using OpenAstroAra.TestHarness.Alpaca;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// The night's clock, owned by the test. It stands still until <see cref="Run"/>, so the sky is
    /// exactly where the test put it however long the daemon takes to get there; a frame or a stall
    /// moves it with <see cref="Advance"/>; between <see cref="Run"/> and <see cref="Stop"/> it follows
    /// real time, for the one part of a flip that waits in real seconds.
    /// </summary>
    internal sealed class FakeNightClock {

        private readonly object _gate = new();
        private DateTimeOffset _at;
        private Stopwatch? _running;

        public FakeNightClock(DateTimeOffset start) {
            _at = start;
        }

        public DateTimeOffset Now {
            get {
                lock (_gate) {
                    return _at + (_running?.Elapsed ?? TimeSpan.Zero);
                }
            }
        }

        public bool Running {
            get {
                lock (_gate) {
                    return _running is not null;
                }
            }
        }

        public void Advance(TimeSpan by) {
            lock (_gate) {
                _at += by;
            }
        }

        public void AdvanceTo(DateTimeOffset instant) {
            lock (_gate) {
                var now = _at + (_running?.Elapsed ?? TimeSpan.Zero);
                if (instant < now) {
                    throw new ArgumentOutOfRangeException(nameof(instant), "the night only moves forward");
                }
                _at += instant - now;
            }
        }

        /// <summary>Follow real time from here on. A call while it runs changes nothing.</summary>
        public void Run() {
            lock (_gate) {
                _running ??= Stopwatch.StartNew();
            }
        }

        /// <summary>Stand still again, at the time it has reached. A call while it stands still changes nothing.</summary>
        public void Stop() {
            lock (_gate) {
                if (_running is not null) {
                    _at += _running.Elapsed;
                    _running = null;
                }
            }
        }
    }

    /// <summary>What the fake mount does with a GoTo, and what it answers for its pier side. Every
    /// mount has a mechanical side (<see cref="FakeFlippingGemMount.MechanicalSide"/>): it changes only
    /// when a GoTo is sent while its target is past the meridian by at least the mount's own flip limit.
    /// The behaviours differ in what the mount reports, and in whether a GoTo can change the side at all.</summary>
    internal enum FakeGemBehaviour {

        /// <summary>The mount reports its mechanical side (Sky-Watcher).</summary>
        Physical,

        /// <summary>The mount reports the sign of the hour angle at every read, whatever it has done
        /// (AlpacaBridge's iOptron and ZWO drivers): west before the meridian, east from it on. Its
        /// mechanical side follows the same rule as <see cref="Physical"/> and is never reported.</summary>
        HourAngle,

        /// <summary>The mount did not flip: it goes to the target and stays on its mechanical side, and
        /// reports that side.</summary>
        NeverSwaps,

        /// <summary>The driver misreports: the mount flips like <see cref="Physical"/> and keeps reporting
        /// the side it started on.</summary>
        MisreportsSide,

        /// <summary>A GoTo starts a slew that never ends: Slewing stays true and the position stays put
        /// until AbortSlew.</summary>
        NeverArrives,

        /// <summary>The mount goes where it is told, flips like <see cref="Physical"/> and answers
        /// "unknown" for its pier side.</summary>
        Unknown,
    }

    /// <summary>What the fake mount is doing when the night starts.</summary>
    internal enum FakeGemStart {

        /// <summary>Unparked and tracking.</summary>
        Tracking,

        /// <summary>Parked where it points, tracking off, until Unpark.</summary>
        Parked,

        /// <summary>Standing where it points with tracking off and AtHome true. AtHome ends when the mount
        /// is told to track (it takes no GoTo before that): from then on only its position says where it is.</summary>
        AtHome,
    }

    /// <summary>One GoTo the fake mount received. <c>TargetPastMeridian</c> is the target's hour angle
    /// when the GoTo arrived: negative while the target is still east of the meridian.</summary>
    internal sealed record FakeGemGoTo(double RaHours, double DecDeg, TimeSpan TargetPastMeridian, PierSide SideBefore);

    /// <summary>
    /// #1589 — a German equatorial mount on loopback Alpaca that keeps its own state, for tests that
    /// drive the real <see cref="TelescopeService"/> through a meridian flip. It follows what it is told
    /// (Tracking, GoTo, the pier-side write, Park, Unpark, AbortSlew) and records every such command in
    /// arrival order (<see cref="Commands"/>). The sky is the test's: local sidereal time comes from the
    /// clock it is given and the site longitude through <see cref="SiteAstrometry"/>, as the daemon
    /// computes it. With tracking on the mount keeps its right ascension; with tracking off it keeps its
    /// hour angle and the right ascension drifts at the sidereal rate, like a real stopped mount. A GoTo
    /// reads Slewing true <see cref="SlewReads"/> times with the position unchanged, then the mount is on
    /// the target (off it by the pointing error it was built with). A GoTo is refused while parked or
    /// with tracking off, as ASCOM asks. The side the mount is really on (<see cref="MechanicalSide"/>)
    /// is kept apart from the side it reports (<see cref="SideOfPier"/>). It can start the night parked or
    /// at Home instead of tracking (<see cref="FakeGemStart"/>).
    /// </summary>
    internal sealed class FakeFlippingGemMount : IAsyncDisposable {

        /// <summary>How many Slewing reads answer true after a GoTo.</summary>
        public const int SlewReads = 3;

        private const int InvalidOperation = 0x40B;

        // Connect-time writes that move nothing: left out of Commands.
        private static readonly HashSet<string> Housekeeping = new(StringComparer.Ordinal) {
            "connected", "connect", "disconnect", "sitelatitude", "sitelongitude", "siteelevation", "utcdate",
        };

        private readonly object _gate = new();
        private readonly ScriptedAlpacaDevice _box;
        private readonly FakeGemBehaviour _behaviour;
        private readonly Func<DateTimeOffset> _clock;
        private readonly double _longitudeDeg;
        private readonly double _ownFlipLimitHours;
        private readonly bool _canSetPierSide;
        private readonly double _pointingErrorRaHours;
        private readonly PierSide _startedOn;
        private readonly bool _listsTrackingRates;
        private readonly List<string> _commands = new();
        private readonly List<FakeGemGoTo> _goTos = new();

        private bool _tracking = true;
        private bool _atPark;
        private bool _atHome;
        private bool _slewing;
        private int _slewReadsLeft;
        private double _raHours;        // kept while tracking
        private double _heldHourAngle;  // kept while not tracking
        private double _decDeg;
        private PierSide _side; // the mechanical side
        private PierSide _oldSide;
        private Stopwatch? _sinceArrival;
        private (double Ra, double Dec, PierSide Side, bool GoTo)? _arrival;
        private (double Ra, double Dec)? _target;

        /// <param name="clock">The night's clock (UTC).</param>
        /// <param name="startsOn">The mechanical side the mount is on when the night starts.</param>
        /// <param name="ownFlipLimit">How far past the meridian a GoTo target must be for the mount to
        /// change its mechanical side. Zero = at the meridian.</param>
        /// <param name="canSetPierSide">Null = only a <see cref="FakeGemBehaviour.Physical"/> mount takes
        /// the pier-side write.</param>
        /// <param name="pointingError">How far east of a GoTo's target, in right ascension, the mount
        /// lands (a mount with no pointing model). Zero = on the target.</param>
        /// <param name="starts">What the mount is doing when the night starts, at the position given.</param>
        /// <param name="listsTrackingRates">True = the mount answers TrackingRates with a list (sidereal
        /// only), which a plan's Set Tracking needs.</param>
        /// <param name="answersAtOnce">How many requests it answers side by side; 1: a slow answer holds up the next.</param>
        public FakeFlippingGemMount(FakeGemBehaviour behaviour, Func<DateTimeOffset> clock, double siteLongitudeDeg,
                double raHours, double decDeg, PierSide startsOn = PierSide.pierWest, TimeSpan? ownFlipLimit = null,
                bool? canSetPierSide = null, TimeSpan? pointingError = null, FakeGemStart starts = FakeGemStart.Tracking,
                bool listsTrackingRates = false, int answersAtOnce = 1) {
            _behaviour = behaviour;
            _clock = clock;
            _longitudeDeg = siteLongitudeDeg;
            _raHours = raHours;
            _decDeg = decDeg;
            _side = startsOn;
            _startedOn = startsOn;
            _pointingErrorRaHours = (pointingError ?? TimeSpan.Zero).TotalHours;
            _ownFlipLimitHours = (ownFlipLimit ?? TimeSpan.Zero).TotalHours;
            _canSetPierSide = canSetPierSide ?? behaviour == FakeGemBehaviour.Physical;
            _listsTrackingRates = listsTrackingRates;
            if (starts != FakeGemStart.Tracking) {
                // A mount that stands still keeps its hour angle, not its right ascension.
                _heldHourAngle = HourAngleHours();
                _tracking = false;
                _atPark = starts == FakeGemStart.Parked;
                _atHome = starts == FakeGemStart.AtHome;
            }
            _box = ScriptedAlpacaDevice.StartWithPutBodies(Get, Put, answersAtOnce);
        }

        public Uri BaseUri => _box.BaseUri;

        public DiscoveredDeviceDto Device => new(
            UniqueId: "fake-flipping-gem", Name: "Fake flipping GEM", Type: DeviceType.Telescope,
            HostName: BaseUri.Host, IpAddress: BaseUri.Host, IpPort: BaseUri.Port,
            AlpacaDeviceNumber: 0, UseHttps: false);

        /// <summary>Raised on the serving thread after a command was applied, with its
        /// <see cref="Commands"/> entry.</summary>
        public event Action<string>? CommandReceived;

        /// <summary>Every command received, in arrival order: <c>tracking=false</c>, <c>tracking=true</c>,
        /// <c>goto</c>, <c>sideofpier=0</c>, <c>park</c>, <c>unpark</c>, <c>abortslew</c>, and any other
        /// PUT by its Alpaca name. One the mount refused ends in <c>" (refused)"</c>.</summary>
        public IReadOnlyList<string> Commands {
            get {
                lock (_gate) {
                    return _commands.ToArray();
                }
            }
        }

        public IReadOnlyList<FakeGemGoTo> GoTos {
            get {
                lock (_gate) {
                    return _goTos.ToArray();
                }
            }
        }

        /// <summary>For how long after a slew, in real time, the mount still answers the pier side from before it (a driver
        /// that serves its last poll).</summary>
        public TimeSpan OldSideAfterSlew { get; set; }

        /// <summary>The pier side the mount answers right now.</summary>
        public PierSide SideOfPier {
            get {
                lock (_gate) {
                    return ReportedSide();
                }
            }
        }

        /// <summary>The side the mount is really on, whatever it answers: what a flip has to change.</summary>
        public PierSide MechanicalSide {
            get {
                lock (_gate) {
                    return _side;
                }
            }
        }

        public bool Tracking {
            get {
                lock (_gate) {
                    return _tracking;
                }
            }
        }

        public bool AtPark {
            get {
                lock (_gate) {
                    return _atPark;
                }
            }
        }

        public bool AtHome {
            get {
                lock (_gate) {
                    return _atHome;
                }
            }
        }

        public bool Slewing {
            get {
                lock (_gate) {
                    return _slewing;
                }
            }
        }

        /// <summary>From now on a slew goes on until it is stopped, or until this is false again.</summary>
        public volatile bool SlewsGoOn;

        /// <summary>#2436 — while this is set, a slew looks for the mount's home switches first: Slewing stays true, and the
        /// position and the pier side answer an error, as on a Celestron CGX.</summary>
        public volatile bool SlewsLookForHome;

        /// <summary>Runs before the mount does or answers a request ("get slewing", "put sideofpier"): a test holds it back.</summary>
        public volatile Action<string>? OnRequest;

        /// <summary>A slew is under way and somebody read that: the GoTo that started it has its answer.</summary>
        public bool SlewWasSeen {
            get {
                lock (_gate) {
                    return _slewing && _slewReadsLeft < SlewReads;
                }
            }
        }

        public double RightAscensionHours {
            get {
                lock (_gate) {
                    return RaHours();
                }
            }
        }

        public double DeclinationDeg {
            get {
                lock (_gate) {
                    return _decDeg;
                }
            }
        }

        /// <summary>Where the mount points from the meridian: negative east of it, positive past it.</summary>
        public TimeSpan PastMeridian {
            get {
                lock (_gate) {
                    return TimeSpan.FromHours(HourAngleHours());
                }
            }
        }

        /// <summary>What the mount's Alpaca server does now, for a failure message.</summary>
        public string Doing => _box.Doing;

        public ValueTask DisposeAsync() => _box.DisposeAsync();

        private double LstHours() => SiteAstrometry.LocalSiderealTimeDeg(_clock(), _longitudeDeg) / 15.0;

        // -12 h .. +12 h.
        private static double WrapHourAngle(double hours) => AstroUtil.EuclidianModulus(hours + 12.0, 24.0) - 12.0;

        private double HourAngleHours() => _tracking ? WrapHourAngle(LstHours() - _raHours) : _heldHourAngle;

        private double RaHours() => _tracking ? _raHours : AstroUtil.EuclidianModulus(LstHours() - _heldHourAngle, 24.0);

        private PierSide ReportedSide() => _behaviour switch {
            FakeGemBehaviour.HourAngle => HourAngleHours() >= 0 ? PierSide.pierEast : PierSide.pierWest,
            FakeGemBehaviour.Unknown => PierSide.pierUnknown,
            FakeGemBehaviour.MisreportsSide => _startedOn,
            _ => _side,
        };

        // The mechanical side the mount ends on for a target at this hour angle: east of the meridian it
        // points from the west side, past its own limit from the east side, and in between it stays.
        private PierSide SideFor(double hourAngleHours) =>
            _behaviour is FakeGemBehaviour.NeverSwaps or FakeGemBehaviour.NeverArrives ? _side
            : hourAngleHours < 0 ? PierSide.pierWest
            : hourAngleHours >= _ownFlipLimitHours ? PierSide.pierEast
            : _side;

        private static string Number(double value) => value.ToString("R", CultureInfo.InvariantCulture);

        private static string Bool(bool value) => value ? "true" : "false";

        // ASCOM PointingState on the wire: 0 = Normal (pierEast), 1 = ThroughThePole (pierWest), -1 = unknown.
        private static string PointingState(PierSide side) => side switch {
            PierSide.pierEast => "0",
            PierSide.pierWest => "1",
            _ => "-1",
        };

        private string? Get(string path) {
            var name = path[(path.LastIndexOf('/') + 1)..];
            OnRequest?.Invoke("get " + name);
            lock (_gate) {
                if (_slewing && SlewsLookForHome && name is "rightascension" or "declination" or "sideofpier") {
                    return ScriptedAlpacaDevice.Error(InvalidOperation, "encoder reference is unknown");
                }
                switch (name) {
                    case "slewing":
                        if (!_slewing) {
                            return "false";
                        }
                        if (_behaviour == FakeGemBehaviour.NeverArrives || SlewsGoOn || SlewsLookForHome || _slewReadsLeft > 0) {
                            _slewReadsLeft--;
                            return "true";
                        }
                        Arrive();
                        return "false";
                    case "rightascension": return Number(RaHours());
                    case "declination": return Number(_decDeg);
                    case "tracking": return Bool(_tracking);
                    case "atpark": return Bool(_atPark);
                    case "athome": return Bool(_atHome);
                    case "ispulseguiding": return "false";
                    case "sideofpier":
                        return PointingState(_sinceArrival?.Elapsed < OldSideAfterSlew ? _oldSide : ReportedSide());
                    case "cansetpierside": return Bool(_canSetPierSide);
                    case "equatorialsystem": return "1"; // topocentric (JNOW): no precession natives needed
                    case "alignmentmode": return "2"; // German polar
                    case "trackingrates": return _listsTrackingRates ? "[0]" : null; // sidereal only
                    case "trackingrate": return _listsTrackingRates ? "0" : null;
                    case "siderealtime": return Number(LstHours());
                    case "sitelongitude": return Number(_longitudeDeg);
                    case "utcdate": return "\"" + _clock().UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffffffZ", CultureInfo.InvariantCulture) + "\"";
                    case "targetrightascension":
                        return _target is { } ra ? Number(ra.Ra) : ScriptedAlpacaDevice.Error(InvalidOperation, "no target set");
                    case "targetdeclination":
                        return _target is { } dec ? Number(dec.Dec) : ScriptedAlpacaDevice.Error(InvalidOperation, "no target set");
                    default: return null; // every capability reads true
                }
            }
        }

        private void Arrive() {
            _sinceArrival = Stopwatch.StartNew();
            _slewing = false;
            if (_arrival is { } arrival) {
                // A GoTo is only taken with tracking on, so the right ascension is what is kept.
                _raHours = arrival.GoTo ? AstroUtil.EuclidianModulus(arrival.Ra + _pointingErrorRaHours, 24.0) : arrival.Ra;
                _decDeg = arrival.Dec;
                _side = arrival.Side;
                _arrival = null;
            }
        }

        private string? Put(string path, string body) {
            var name = path[(path.LastIndexOf('/') + 1)..];
            if (Housekeeping.Contains(name)) {
                return null;
            }
            OnRequest?.Invoke("put " + name);
            string command;
            string? refusal;
            lock (_gate) {
                try {
                    (command, refusal) = Apply(name, body);
                } catch (FormatException ex) {
                    // A body the fake cannot read must show in Commands, not stop the serving loop.
                    (command, refusal) = (name, ex.Message);
                }
                if (refusal is not null) {
                    command += " (refused)";
                }
                _commands.Add(command);
            }
            CommandReceived?.Invoke(command);
            return refusal is null ? null : ScriptedAlpacaDevice.Error(InvalidOperation, refusal);
        }

        // Caller holds the gate. Returns the Commands entry and, for a refused command, why.
        private (string Command, string? Refusal) Apply(string name, string body) {
            switch (name) {
                case "tracking": {
                        var on = bool.Parse(Form(body, "Tracking"));
                        var command = on ? "tracking=true" : "tracking=false";
                        if (on && _atPark) {
                            return (command, "the mount is parked");
                        }
                        if (on && !_tracking) {
                            _raHours = RaHours();
                            _atHome = false;
                        } else if (!on && _tracking) {
                            _heldHourAngle = HourAngleHours();
                        }
                        _tracking = on;
                        return (command, null);
                    }
                case "slewtocoordinatesasync": {
                        var ra = double.Parse(Form(body, "RightAscension"), CultureInfo.InvariantCulture);
                        var dec = double.Parse(Form(body, "Declination"), CultureInfo.InvariantCulture);
                        if (_atPark) {
                            return ("goto", "the mount is parked");
                        }
                        if (!_tracking) {
                            return ("goto", "the mount is not tracking");
                        }
                        var targetHourAngle = WrapHourAngle(LstHours() - ra);
                        _goTos.Add(new FakeGemGoTo(ra, dec, TimeSpan.FromHours(targetHourAngle), ReportedSide()));
                        _target = (ra, dec);
                        StartSlew((ra, dec, SideFor(targetHourAngle), GoTo: true));
                        return ("goto", null);
                    }
                case "sideofpier": {
                        var value = int.Parse(Form(body, "SideOfPier"), CultureInfo.InvariantCulture);
                        var command = string.Create(CultureInfo.InvariantCulture, $"sideofpier={value}");
                        if (!_canSetPierSide) {
                            return (command, "this mount cannot set its pier side");
                        }
                        var wanted = value == 0 ? PierSide.pierEast : PierSide.pierWest;
                        if (wanted == _side) {
                            return (command, null);
                        }
                        // The write is a GoTo to where the mount points, on the other side: taken only
                        // where a GoTo would end on that side.
                        if (_atPark || !_tracking || SideFor(HourAngleHours()) != wanted) {
                            return (command, "the mount cannot reach that pointing state from here");
                        }
                        StartSlew((_raHours, _decDeg, wanted, GoTo: false));
                        return (command, null);
                    }
                case "park":
                    _heldHourAngle = HourAngleHours();
                    _tracking = false;
                    _slewing = false;
                    _arrival = null;
                    _atPark = true;
                    return ("park", null);
                case "unpark":
                    _atPark = false;
                    return ("unpark", null);
                case "abortslew":
                    _slewing = false;
                    _arrival = null;
                    return ("abortslew", null);
                default:
                    return (name, null);
            }
        }

        private void StartSlew((double Ra, double Dec, PierSide Side, bool GoTo) arrival) {
            _arrival = arrival;
            (_oldSide, _sinceArrival) = (ReportedSide(), null);
            _slewing = true;
            _slewReadsLeft = SlewReads;
        }

        private static string Form(string body, string key) {
            foreach (var pair in body.Split('&')) {
                var kv = pair.Split('=', 2);
                if (kv.Length == 2 && string.Equals(Uri.UnescapeDataString(kv[0]), key, StringComparison.OrdinalIgnoreCase)) {
                    return Uri.UnescapeDataString(kv[1]);
                }
            }
            throw new FormatException($"'{key}' missing from PUT body '{body}'");
        }
    }
}
