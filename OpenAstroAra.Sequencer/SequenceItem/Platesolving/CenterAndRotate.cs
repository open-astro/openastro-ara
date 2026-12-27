#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Newtonsoft.Json;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.Utility;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Platesolving {

    /// <summary>
    /// NINA's "Center and Rotate" — slew to the target, plate-solve, sync + re-slew to centre, then
    /// rotate the camera to <see cref="PositionAngle"/>. Common in real plans (one per target).
    ///
    /// Ported as a first-class type so NINA exports round-trip (Coordinates / PositionAngle /
    /// Inherited survive import) instead of degrading to an <see cref="UnknownSequenceItem"/>.
    ///
    /// EXECUTION: the centre half runs for real through <see cref="ICenteringExecutor"/> (the §28
    /// capture → plate-solve → sync → re-slew loop). With a rotator connected the ROTATE half
    /// runs first (§38 rotation fidelity, NINA's order — solve → sync rotator → folded relative
    /// move until within the profile's rotation tolerance) and then the centre. With no rotator
    /// — the common case — a person turns the camera (#2344): the solve that centred the target also
    /// says how the camera stands, and when that is not the plan's angle the run waits before the
    /// first frame (<see cref="CameraTurns"/>). Resume centres and looks again.
    /// </summary>
    [JsonObject(MemberSerialization.OptIn)]
    public class CenterAndRotate : SequenceItem, IGoToTargetStep {

        public CenterAndRotate(ICenteringExecutor? centeringExecutor = null, IRotatorMediator? rotatorMediator = null, IAutofocusExecutor? autofocusExecutor = null,
                IEquipmentConnections? connections = null, IGuiderMediator? guiderMediator = null) {
            this.centeringExecutor = centeringExecutor;
            this.rotatorMediator = rotatorMediator;
            this.autofocusExecutor = autofocusExecutor;
            this.connections = connections;
            this.guiderMediator = guiderMediator;
            Coordinates = new InputCoordinates();
        }

        private readonly ICenteringExecutor? centeringExecutor;
        private readonly IRotatorMediator? rotatorMediator;
        private readonly IAutofocusExecutor? autofocusExecutor;
        private readonly IEquipmentConnections? connections;
        private readonly IGuiderMediator? guiderMediator;

        private bool inherited;

        [JsonProperty]
        public bool Inherited {
            get => inherited;
            set {
                inherited = value;
                RaisePropertyChanged();
            }
        }

        private InputCoordinates coordinates = null!;

        [JsonProperty]
        public InputCoordinates Coordinates {
            get => coordinates;
            set {
                coordinates = value;
                RaisePropertyChanged();
            }
        }

        private double positionAngle;

        [JsonProperty]
        public double PositionAngle {
            get => positionAngle;
            set {
                positionAngle = value;
                RaisePropertyChanged();
            }
        }

        /// <summary>Not a NINA field: false on a target that Simple Mode framed without touching the angle, so that a
        /// <see cref="PositionAngle"/> of 0° is where the dial stands and not what somebody asked for. Null = chosen.</summary>
        [JsonProperty(NullValueHandling = NullValueHandling.Ignore)]
        public bool? AngleChosen { get; set; }

        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (centeringExecutor is null) {
                // Prototype-only construction (no executor wired into the run engine) —
                // fail loudly rather than silently skipping the centre.
                throw new SequenceEntityFailedException("Center-and-rotate is not wired for sequence execution on this daemon.");
            }
            var gate = ItemUtility.GetPauseGate(Parent);
            var stoppedGuiding = false;
            while (true) {
                var target = Coordinates?.Coordinates
                    ?? throw new SequenceEntityFailedException("Center-and-rotate has no target coordinates.");
                CameraAngle? camera = null;
                await GoToOrPause.RunAsync(this, async atTarget => camera = await GoToTarget(centeringExecutor, target, atTarget, progress, token),
                    progress, token, autofocusExecutor);
                // A rotator that came back during the wait turned the camera to the plan's angle. Without an angle nobody knows.
                var stands = camera?.PositionAngleDeg ?? (RotatorIsConnected ? PositionAngle : (double?)null);
                if (stands is { } seen) {
                    guiderMediator?.CameraAngleSeen(seen);
                }
                if (gate is null || camera is not { } angle || !HasFramingAngle
                        || gate.CameraTurns.Check(ItemUtility.ResolveTargetName(this), target, PositionAngle, angle, RotatorIsMissing()) is not { } turn) {
                    break;
                }
                if (guiderMediator?.GetInfo()?.Connected == true) {
                    stoppedGuiding |= await guiderMediator.StopGuiding(token);
                }
                guiderMediator?.CameraTurnAsked(angle.PositionAngleDeg);
                await WaitForTheCameraTurn(gate, turn, progress, token);
            }
            if (stoppedGuiding) {
                await Guider.StartGuiding.RestartAfterSlew(guiderMediator!, Parent, progress, token);
            }
        }

        /// <summary>NINA writes 0° on every Center and Rotate that takes the angle of its target, and its target has 0° until
        /// somebody turns the frame. So an inherited 0° is an angle nobody chose, as is one that Simple Mode marks so.</summary>
        private bool HasFramingAngle => PositionAngle != 0 || !(Inherited || AngleChosen == false);

        private bool RotatorIsConnected => rotatorMediator?.GetInfo()?.Connected == true;

        /// <summary>The rig has a rotator that should be there: not one the user disconnected.</summary>
        private bool RotatorIsMissing() =>
            connections?.IsKnown(EquipmentRole.Rotator) == true && !connections.IsDisconnectedByUser(EquipmentRole.Rotator);

        private static async Task WaitForTheCameraTurn(PauseGate gate, CameraTurn turn, IProgress<ApplicationStatus> progress, CancellationToken token) {
            Logger.Warning($"Center-and-rotate: {turn.Text} (plan {turn.PositionAngleDeg:0.##}°, camera {turn.CameraAngleDeg:0.##}°, tolerance {turn.ToleranceDeg:0.##}°)");
            progress?.Report(new ApplicationStatus() { Status = turn.Text });
            gate.CameraTurns.Ask(turn);
            try {
                gate.RequestPause(PauseKind.AwaitingUser);
                await gate.WaitWhilePausedAsync(token);
            } catch (OperationCanceledException) when (!gate.InterruptToken.IsCancellationRequested) {
                gate.CameraTurns.Withdraw(); // the target was skipped, or the run ended
                throw;
            } // a pause on top of this one (unsafe weather) runs the step again after Resume: until then the question stands
        }

        private async Task<CameraAngle?> GoToTarget(ICenteringExecutor centeringExecutor, Coordinates target, bool atTarget, IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (RotatorIsConnected) {
                // §38 rotation fidelity — the executor rotates to the plan's position angle
                // (solve → sync → folded relative move, rotate-first like NINA) then centres.
                Logger.Info($"Center-and-rotate: rotating to position angle {PositionAngle}° then centering on {target}");
                var result = atTarget
                    ? await centeringExecutor.CenterAgainAsync(target, PositionAngle, progress, token)
                    : await centeringExecutor.CenterAndRotateAsync(target, PositionAngle, progress, token);
                if (!result.Success) {
                    // A mis-rotated or un-centred target would quietly ruin every subsequent frame.
                    throw CenteringFailedException.For(result);
                }
                return null; // the rotator turned the camera
            }
            Logger.Info($"Center-and-rotate: centering on {target}; no rotator connected, so the camera's angle is only compared with the plan's {PositionAngle}°");
            var centred = atTarget
                ? await centeringExecutor.CenterAgainAsync(target, null, progress, token)
                : await centeringExecutor.CenterAsync(target, progress, token);
            if (!centred.Success) {
                // An un-centred target would quietly ruin every subsequent frame.
                throw CenteringFailedException.For(centred);
            }
            return centred.Camera;
        }

        public override object Clone() {
            return new CenterAndRotate(centeringExecutor, rotatorMediator, autofocusExecutor, connections, guiderMediator) {
                Icon = Icon,
                Name = Name,
                Category = Category,
                Description = Description,
                Inherited = Inherited,
                // Null-safe: a malformed/partial import could deserialize Coordinates as null
                // (the [JsonProperty] setter would overwrite the ctor's instance), so don't NPE.
                Coordinates = Coordinates?.Clone() ?? new InputCoordinates(),
                PositionAngle = PositionAngle,
                AngleChosen = AngleChosen,
            };
        }
    }
}