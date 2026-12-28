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
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Focuser {

    [JsonObject(MemberSerialization.OptIn)]
    public sealed class MoveFocuserByTemperature : SequenceItem, IValidatable {

        public MoveFocuserByTemperature(IFocuserRole focuser) {
            this.focuser = focuser;
        }

        private MoveFocuserByTemperature(MoveFocuserByTemperature cloneMe) : this(cloneMe.focuser) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new MoveFocuserByTemperature(this) {
                Slope = Slope,
                Intercept = Intercept,
                Absolute = Absolute
            };
        }

        private readonly IFocuserRole focuser;

        private double slope = 1;

        [JsonProperty]
        public double Slope {
            get => slope;
            set {
                slope = value;
                RaisePropertyChanged();
            }
        }

        private bool absolute = true;

        [JsonProperty]
        public bool Absolute {
            get => absolute;
            set {
                absolute = value;
                RaisePropertyChanged();
            }
        }

        private double intercept;

        [JsonProperty]
        public double Intercept {
            get => intercept;
            set {
                intercept = value;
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

        public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            var reading = focuser.GetReading();
            // Taken for a number, a missing temperature would drive the focuser to the wrong place (0 without an intercept).
            var temperature = reading.Temperature ?? throw (reading.Connected
                ? new EquipmentRefusedException(EquipmentRefusalCause.NotKnown, "The focuser was not moved: it reports no temperature.")
                : new EquipmentRefusedException(EquipmentRefusalCause.NotConnected, "The focuser was not moved: it is not connected."));

            if (absolute) {
                double position = Slope * temperature + Intercept;
                Logger.Info($"Moving Focuser By Temperature - Slope {Slope} * Temperature {temperature} °C + Intercept {Intercept} = Position {position}");
                return focuser.MoveToAsync((int)position, token);
            }
            Logger.Info($"Moving Focuser By Temperature Relative - Slope {Slope}");
            return focuser.MoveByAsync((int)Math.Round(Slope * temperature), token);
        }

        public bool Validate() {
            var i = new List<string>();
            var reading = focuser.GetReading();
            if (!reading.Connected) {
                i.Add(Loc.Instance["LblFocuserNotConnected"]);
            } else {
                if (reading.Temperature is null) {
                    i.Add(Loc.Instance["Lbl_SequenceItem_Focuser_MoveFocuserByTemperature_Validation_NoTemperature"]);
                }
            }
            Issues = i;
            return i.Count == 0;
        }

        public string MiniDescription => $"{Slope} * " + (absolute ? $"T + {Intercept}" : "DeltaT");

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(MoveFocuserByTemperature)}, Slope: {Slope}" + (absolute ? $", Intercept {Intercept}" : " (Relative mode)");
        }
    }
}