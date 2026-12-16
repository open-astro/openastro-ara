#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.TestHarness.Guider;
using System;
using System.Collections.Generic;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1589 — a guider program for one night, on top of <see cref="FakeGuider"/>: it keeps the state a
    /// guider keeps (stopped, looping, star selected, guiding; calibrated or not; a calibration saved in
    /// its profile or not) and answers the real guider client from it, over the PHD2 wire protocol on
    /// loopback. It records every message that is not a read (<c>get_*</c>), in arrival order.
    ///
    /// What it does not do: take frames, find stars, move a mount or read a pier side. A calibration
    /// always succeeds, and nothing here says whether guiding would work after a flip.
    ///
    /// The calibration: at once, unless the test holds it (<see cref="HoldCalibration"/>): then an
    /// accepted <c>guide</c> that calibrates leaves the guider in <c>Calibrating</c>, uncalibrated, until
    /// <see cref="CompleteCalibration"/>.
    ///
    /// The settle: a guider reports "settled" once, some seconds after guiding began, and the client
    /// only listens for it from the moment its own poll has seen the guiding state. This fake has no
    /// seconds to spend, so it repeats "settled" from the moment guiding begins until it is stopped or
    /// the test calls <see cref="Settled"/>. With <see cref="HoldSettle"/> it says nothing until the test
    /// calls <see cref="ReleaseSettle"/>, and repeats it from then.
    /// </summary>
    internal sealed class FakeNightGuider : IAsyncDisposable {

        public const string Stopped = "Stopped";
        public const string Looping = "Looping";
        public const string Selected = "Selected";
        public const string Calibrating = "Calibrating";
        public const string GuidingState = "Guiding";

        /// <summary>The recorded form of an accepted or refused <c>guide</c> message.</summary>
        public static string Guide(bool recalibrate, bool refused = false) =>
            $"guide recalibrate={(recalibrate ? "true" : "false")}{(refused ? " (refused)" : string.Empty)}";

        private readonly object _gate = new();
        private readonly List<string> _commands = new();
        private readonly Queue<string> _guideRefusals = new();
        private string _state = Stopped;
        private bool _calibrated;
        private bool _savedCalibration;
        private bool _starLocked;
        private bool _settleOwed; // guiding began and "settled" has not been said yet
        private int _settleRound; // changes when a settle starts or ends; a pump stops when it is no longer its own
        private Task _settlePump = Task.CompletedTask;

        public FakeGuider Server { get; }

        public int Port => Server.Port;

        /// <summary>Raised for every recorded message, on the connection's thread, before the reply.</summary>
        public event Action<string>? CommandReceived;

        /// <param name="calibrated">Whether the guider holds a calibration when the night starts.</param>
        /// <param name="savedCalibration">Whether <c>restore_calibration</c> has an earlier calibration to
        /// put back once a recalibration has erased the one in use. Null = the same as
        /// <paramref name="calibrated"/>. False with a calibrated guider is a guider too old to know the
        /// call, or one whose saved copy is gone.</param>
        public FakeNightGuider(bool calibrated = true, bool? savedCalibration = null) {
            _calibrated = calibrated;
            _savedCalibration = savedCalibration ?? calibrated;
            Server = FakeGuider.Start();
            Server.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState(Stopped));
            Server.OnAnyRequest(Record);

            // What the connect handshake reads.
            Server.OnRpc("get_pixel_scale", JsonValue.Create(1.5));
            Server.OnRpc("get_profile", _ => new JsonObject { ["id"] = 1, ["name"] = "My Equipment" });
            Server.OnRpc("get_profiles", _ => new JsonArray(new JsonObject { ["id"] = 1, ["name"] = "My Equipment" }));
            Server.OnRpc("create_profile", _ => new JsonObject { ["id"] = 5, ["name"] = "Ara", ["selected"] = true });
            Server.OnRpc("get_connected", JsonValue.Create(true));
            Server.OnRpc("get_pa_session", _ => new JsonObject { ["active"] = false });
            Server.OnRpc("get_lock_shift_params", _ => new JsonObject {
                ["enabled"] = false, ["rate"] = new JsonArray(0.0, 0.0), ["units"] = "arcsec/hr", ["axes"] = "RA/Dec",
            });

            // The guiding session.
            Server.OnRpc("get_app_state", _ => JsonValue.Create(State));
            Server.OnRpc("get_calibrated", _ => JsonValue.Create(Calibrated));
            Server.OnRpc("get_exposure", JsonValue.Create(100));
            Server.OnRpc("get_lock_position", _ => StarLocked ? new JsonArray(320.0, 240.0) : null);
            Server.OnRpc("stop_capture", _ => StopCapture());
            Server.OnRpc("loop", _ => Loop());
            Server.OnRpc("find_star", _ => FindStar());
            Server.OnRpc("guide", StartGuide);
            Server.OnRpc("clear_calibration", _ => {
                lock (_gate) {
                    _calibrated = false;
                }
                return JsonValue.Create(0);
            });
            Server.OnRpc("restore_calibration", _ => {
                lock (_gate) {
                    if (_savedCalibration) {
                        _calibrated = true;
                    }
                    return JsonValue.Create(_savedCalibration);
                }
            });
        }

        public string State {
            get {
                lock (_gate) {
                    return _state;
                }
            }
        }

        public bool IsGuiding => State == GuidingState;

        /// <summary>True = an accepted <c>guide</c> that calibrates stays in <see cref="Calibrating"/>
        /// until <see cref="CompleteCalibration"/>. Set it before the message it is to hold.</summary>
        public bool HoldCalibration { get; set; }

        /// <summary>True = no "settled" after guiding begins until <see cref="ReleaseSettle"/>. Set it
        /// before the message it is to hold.</summary>
        public bool HoldSettle { get; set; }

        /// <summary>Guiding began and the guider has not said "settled" yet (the test holds it).</summary>
        public bool SettleOwed {
            get {
                lock (_gate) {
                    return _settleOwed;
                }
            }
        }

        public bool Calibrated {
            get {
                lock (_gate) {
                    return _calibrated;
                }
            }
        }

        public bool StarLocked {
            get {
                lock (_gate) {
                    return _starLocked;
                }
            }
        }

        /// <summary>Every message that is not a read, in arrival order: the method name, and for
        /// <c>guide</c> its recalibrate flag (<see cref="Guide"/>).</summary>
        public IReadOnlyList<string> Commands {
            get {
                lock (_gate) {
                    return _commands.ToArray();
                }
            }
        }

        public void ClearCommands() {
            lock (_gate) {
                _commands.Clear();
            }
        }

        /// <summary>The next <paramref name="times"/> <c>guide</c> messages are refused with this error.</summary>
        public void RefuseGuide(string message, int times = 1) {
            lock (_gate) {
                for (var i = 0; i < times; i++) {
                    _guideRefusals.Enqueue(message);
                }
            }
        }

        /// <summary>The client is done listening for the last "settled": stop repeating it.</summary>
        public void Settled() => Interlocked.Increment(ref _settleRound);

        /// <summary>The calibration held by <see cref="HoldCalibration"/> succeeds: the guider is
        /// calibrated and guiding. Does nothing when the guider is not calibrating.</summary>
        public void CompleteCalibration() {
            lock (_gate) {
                if (_state != Calibrating) {
                    return;
                }
                _calibrated = true;
                _savedCalibration = true; // a calibration that completes is saved in the profile
                _state = GuidingState;
                _settleOwed = true;
            }
            _ = Server.BroadcastAsync(PhdEvents.CalibrationComplete());
            BeginGuiding();
        }

        /// <summary>The settle held by <see cref="HoldSettle"/> is over: say "settled", and repeat it.
        /// Does nothing when no settle is owed.</summary>
        public void ReleaseSettle() {
            lock (_gate) {
                if (!_settleOwed || _state != GuidingState) {
                    return;
                }
                _settleOwed = false;
            }
            BeginSettle();
        }

        private void Record(JsonObject request) {
            var method = (string?)request["method"] ?? string.Empty;
            if (method.StartsWith("get_", StringComparison.Ordinal)) {
                return;
            }
            string command;
            lock (_gate) {
                command = method == "guide"
                    ? Guide(Recalibrate(request), refused: _guideRefusals.Count > 0)
                    : method;
                _commands.Add(command);
            }
            CommandReceived?.Invoke(command);
        }

        private static bool Recalibrate(JsonObject request) => request["params"]?["recalibrate"]?.GetValue<bool>() ?? false;

        private JsonValue StopCapture() {
            bool wasGuiding;
            lock (_gate) {
                wasGuiding = _state is GuidingState or Calibrating;
                _state = Stopped;
                _starLocked = false;
                _settleOwed = false;
            }
            Settled();
            Greet(Stopped);
            if (wasGuiding) {
                _ = Server.BroadcastAsync(PhdEvents.GuidingStopped());
            }
            _ = Server.BroadcastAsync(PhdEvents.LoopingExposuresStopped());
            return JsonValue.Create(0);
        }

        private JsonValue Loop() {
            lock (_gate) {
                if (_state != Stopped) {
                    return JsonValue.Create(0);
                }
                _state = Looping;
            }
            Greet(Looping);
            _ = Server.BroadcastAsync(PhdEvents.LoopingExposures());
            return JsonValue.Create(0);
        }

        private JsonArray FindStar() {
            string state;
            lock (_gate) {
                _starLocked = true;
                if (_state == Looping) {
                    _state = Selected;
                }
                state = _state;
            }
            Greet(state);
            _ = Server.BroadcastAsync(PhdEvents.StarSelected(320, 240));
            return new JsonArray(320.0, 240.0);
        }

        private JsonValue StartGuide(JsonObject request) {
            bool calibrates;
            bool held;
            lock (_gate) {
                if (_guideRefusals.TryDequeue(out var refusal)) {
                    // A guider that recalibrates erases its calibration before it tries.
                    if (Recalibrate(request)) {
                        _calibrated = false;
                    }
                    throw new InvalidOperationException(refusal);
                }
                calibrates = Recalibrate(request) || !_calibrated;
                held = calibrates && HoldCalibration;
                _starLocked = true; // "guide" picks a star when none is chosen
                if (held) {
                    _calibrated = false; // erased, and not there again until the calibration completes
                    _state = Calibrating;
                } else {
                    _calibrated = true;
                    if (calibrates) {
                        _savedCalibration = true; // a calibration that completes is saved in the profile
                    }
                    _state = GuidingState;
                    _settleOwed = true;
                }
            }
            if (calibrates) {
                _ = Server.BroadcastAsync(PhdEvents.StartCalibration());
            }
            if (held) {
                Greet(Calibrating);
                return JsonValue.Create(0);
            }
            if (calibrates) {
                _ = Server.BroadcastAsync(PhdEvents.CalibrationComplete());
            }
            BeginGuiding();
            return JsonValue.Create(0);
        }

        // Caller has put the guider in the guiding state with a settle owed.
        private void BeginGuiding() {
            Greet(GuidingState);
            _ = Server.BroadcastAsync(PhdEvents.StartGuiding());
            _ = Server.BroadcastAsync(PhdEvents.SettleBegin());
            if (!HoldSettle) {
                ReleaseSettle();
            }
        }

        // A new connection is told the state the guider is in now.
        private void Greet(string state) =>
            Server.SetOnConnectEvents(PhdEvents.Version(subver: "openastroara-fake"), PhdEvents.AppState(state));

        private void BeginSettle() {
            var round = Interlocked.Increment(ref _settleRound);
            lock (_gate) {
                _settlePump = Task.Run(async () => {
                    while (Volatile.Read(ref _settleRound) == round) {
                        await Server.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);
                        await Task.Delay(150).ConfigureAwait(false);
                    }
                });
            }
        }

        public async ValueTask DisposeAsync() {
            Settled();
            Task pump;
            lock (_gate) {
                pump = _settlePump;
            }
            await pump.ConfigureAwait(false);
            await Server.DisposeAsync().ConfigureAwait(false);
        }
    }
}
