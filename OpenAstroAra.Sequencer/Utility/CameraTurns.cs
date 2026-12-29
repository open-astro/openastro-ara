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
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace OpenAstroAra.Sequencer.Utility {

    /// <summary>The camera's angle in the picture that ended a centering, and how far from the plan's angle it may be.</summary>
    /// <param name="PositionAngleDeg">The plate solve's position angle, degrees from north through east.</param>
    /// <param name="ToleranceDeg">The profile's rotation tolerance.</param>
    public readonly record struct CameraAngle(double PositionAngleDeg, double ToleranceDeg);

    /// <summary>The run waits for a person to turn the camera (#2344).</summary>
    /// <param name="TurnDeg">Plan minus camera, in (-90°, +90°]: 180° is the same framing.</param>
    /// <param name="RotatorNotConnected">The rig has a rotator, and it is not connected.</param>
    public sealed record CameraTurn(string? TargetName, Coordinates Target, double PositionAngleDeg, double CameraAngleDeg,
            double TurnDeg, double ToleranceDeg, bool RotatorNotConnected) {

        /// <summary>What the run says while it waits, for an app that has no words of its own for it.</summary>
        public string Text {
            get {
                var off = string.Create(CultureInfo.InvariantCulture, $"the camera is {Math.Abs(TurnDeg):0.#}° off the angle in the plan.");
                var where = string.IsNullOrWhiteSpace(TargetName) ? string.Concat("T", off.AsSpan(1)) : $"{TargetName}: {off}";
                return RotatorNotConnected
                    ? $"{where} The rotator is not connected. Connect it or turn the camera by hand, then press Resume"
                    : $"{where} Turn it by hand, then press Resume";
            }
        }
    }

    /// <summary>
    /// #2344 — the camera angles of one run on a rig without a connected rotator: which question the run waits with, and
    /// which angles the person settled for. It hangs off the run's <see cref="PauseGate"/>, so it lives as long as the run.
    /// Thread-safe: the engine asks, a request thread answers.
    /// </summary>
    public sealed class CameraTurns {

        private sealed class Kept(Coordinates target, double positionAngleDeg) {
            public Coordinates Target { get; } = target;
            public double PositionAngleDeg { get; } = positionAngleDeg;
            /// <summary>The camera at the first look after the answer: it may have been turned a part of the way.</summary>
            public double? CameraAngleDeg { get; set; }
        }

        private const double SameAngleDeg = 0.05;
        private const double SameTargetDeg = 1.0 / 60;

        private readonly object _lock = new();
        private readonly List<Kept> _kept = [];
        private CameraTurn? _pending;
        private Func<bool>? _isOver;

        /// <summary>What the run asks now; null = nothing.</summary>
        public CameraTurn? Pending {
            get { lock (_lock) { return _pending; } }
        }

        /// <summary>Degrees the camera still has to turn, rounded as they are shown, in (-90°, +90°]: a frame turned by 180°
        /// is the same framing.</summary>
        public static double DegreesLeft(double positionAngleDeg, double cameraAngleDeg) =>
            Math.Round(Fold(positionAngleDeg, cameraAngleDeg), 2);

        /// <summary>The signed shortest rotation from the solved to the target position angle, in (-90°, +90°].</summary>
        public static double Fold(double targetPositionAngleDeg, double solvedPositionAngleDeg) {
            var delta = AstroUtil.EuclidianModulus(targetPositionAngleDeg - solvedPositionAngleDeg, 180);
            return delta > 90 ? delta - 180 : delta;
        }

        /// <summary>What to ask for <paramref name="target"/>; null when the camera is right, or the person settled for its angle.
        /// They settle for a target. Another target with the same angle in the plan (the panels of a mosaic) is not asked
        /// about either while the camera stays as it was then.</summary>
        public CameraTurn? Check(string? targetName, Coordinates target, double positionAngleDeg, CameraAngle camera, bool rotatorNotConnected) {
            ArgumentNullException.ThrowIfNull(target);
            var tolerance = double.IsFinite(camera.ToleranceDeg) && camera.ToleranceDeg > 0 ? camera.ToleranceDeg : 1.0;
            var turn = DegreesLeft(positionAngleDeg, camera.PositionAngleDeg);
            if (!double.IsFinite(turn) || Math.Abs(turn) <= tolerance) {
                return null;
            }
            lock (_lock) {
                foreach (var kept in _kept.Where(k => Math.Abs(Fold(k.PositionAngleDeg, positionAngleDeg)) <= SameAngleDeg)) {
                    if (IsSame(kept.Target, target)) {
                        kept.CameraAngleDeg ??= camera.PositionAngleDeg;
                        return null;
                    }
                    if (kept.CameraAngleDeg is { } then && Math.Abs(DegreesLeft(then, camera.PositionAngleDeg)) <= tolerance) {
                        return null;
                    }
                }
            }
            return new CameraTurn(targetName, target, AstroUtil.EuclidianModulus(positionAngleDeg, 360),
                Math.Round(AstroUtil.EuclidianModulus(camera.PositionAngleDeg, 360), 2), turn, tolerance, rotatorNotConnected);
        }

        /// <summary>The run waits with <paramref name="turn"/> from now on. <paramref name="isOver"/>: whether the target that asks
        /// has ended.</summary>
        internal void Ask(CameraTurn turn, Func<bool> isOver) {
            lock (_lock) { (_pending, _isOver) = (turn, isOver); }
        }

        /// <summary>Takes the question back when its target ended while another pause held the run: the step that asked was not in
        /// hand then, and could not do it.</summary>
        public void WithdrawIfOver() {
            lock (_lock) {
                if (_pending is not null && _isOver?.Invoke() == true) {
                    (_pending, _isOver) = (null, null);
                }
            }
        }

        /// <summary>The question is over: the run goes on, or its target ended.</summary>
        internal void Withdraw() {
            lock (_lock) { (_pending, _isOver) = (null, null); }
        }

        /// <summary>The person images this target at the angle the camera has now. False when nothing is asked.</summary>
        public bool KeepAngle() {
            lock (_lock) {
                if (_pending is not { } asked) {
                    return false;
                }
                _kept.Add(new Kept(asked.Target, asked.PositionAngleDeg));
                (_pending, _isOver) = (null, null);
                return true;
            }
        }

        private static bool IsSame(Coordinates a, Coordinates b) {
            var (from, to) = (a.Dec * Math.PI / 180, b.Dec * Math.PI / 180);
            var cos = Math.Sin(from) * Math.Sin(to) + Math.Cos(from) * Math.Cos(to) * Math.Cos((a.RADegrees - b.RADegrees) * Math.PI / 180);
            return Math.Acos(Math.Clamp(cos, -1, 1)) * 180 / Math.PI <= SameTargetDeg;
        }
    }
}
