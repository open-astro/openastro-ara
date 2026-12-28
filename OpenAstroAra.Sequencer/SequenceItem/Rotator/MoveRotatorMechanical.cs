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
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Equipment.MyRotator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Rotator {

    [JsonObject(MemberSerialization.OptIn)]
    public class MoveRotatorMechanical : SequenceItem, IValidatable {

        public MoveRotatorMechanical(IRotatorRole rotator) {
            this.rotator = rotator;
        }

        private MoveRotatorMechanical(MoveRotatorMechanical cloneMe) : this(cloneMe.rotator) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new MoveRotatorMechanical(this) {
                MechanicalPosition = MechanicalPosition
            };
        }

        private readonly IRotatorRole rotator;

        private float mechanicalPosition;

        [JsonProperty]
        public float MechanicalPosition {
            get => mechanicalPosition;
            set {
                mechanicalPosition = value;
                RaisePropertyChanged();
            }
        }

        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            while (true) {
                try {
                    await rotator.MoveToMechanicalAsync(MechanicalPosition, token);
                    return;
                } catch (RotatorRangeException ex) when (ErrorBehavior == InstructionErrorBehavior.ContinueOnError
                        && ItemUtility.GetPauseGate(Parent) is not null) {
                    // The profile's limits keep the rotator from the angle the next frames need (flats at the lights' angle):
                    // going on would take them at another one. A step set to stop or skip on an error keeps that.
                    Logger.Error($"Move rotator: {ex.Message} — pausing the run awaiting the user");
                    progress?.Report(new ApplicationStatus() {
                        Status = $"The rotator did not turn. {ex.Message} Press Resume to try again"
                    });
                    var gate = ItemUtility.GetPauseGate(Parent)!;
                    gate.RequestPause(PauseKind.AwaitingUser);
                    await gate.WaitWhilePausedAsync(token);
                }
            }
        }

        public bool Validate() {
            var i = new List<string>();
            if (!rotator.IsConnected) {
                i.Add(Loc.Instance["LblRotatorNotConnected"]);
            }
            Issues = i;
            return i.Count == 0;
        }

        public override void AfterParentChanged() {
            Validate();
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(MoveRotatorMechanical)}, Mechanical Position: {MechanicalPosition}";
        }
    }
}