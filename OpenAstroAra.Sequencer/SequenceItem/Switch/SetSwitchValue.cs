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
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Switch {

    [JsonObject(MemberSerialization.OptIn)]
    public class SetSwitchValue : SequenceItem, IValidatable {
        private readonly ISwitchRole switches;

        public SetSwitchValue(ISwitchRole switches) {
            this.switches = switches;
        }

        private SetSwitchValue(SetSwitchValue cloneMe) : this(cloneMe.switches) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new SetSwitchValue(this) {
                SwitchIndex = SwitchIndex,
                Value = Value,
                AlpacaDeviceNumber = AlpacaDeviceNumber
            };
        }

        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        private double value;

        [JsonProperty]
        public double Value {
            get => value;
            set {
                this.value = value;
                Validate();
                RaisePropertyChanged();
            }
        }

        private short switchIndex;

        /// <summary>The port's place among the writable ports of the switch, counted from 0.</summary>
        [JsonProperty]
        public short SwitchIndex {
            get => switchIndex;
            set {
                if (value > -1) {
                    switchIndex = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int alpacaDeviceNumber = -1;

        /// <summary>ARA §10.6 (Switch multi-instance PR3) — which switch device this instruction
        /// targets when several are known. <c>-1</c> (the default, and the value every
        /// pre-PR3 / NINA-imported sequence deserializes to since the property is absent from
        /// their JSON) = the first (lowest-numbered) device. Values below -1 normalize to -1.</summary>
        [JsonProperty]
        public int AlpacaDeviceNumber {
            get => alpacaDeviceNumber;
            set {
                alpacaDeviceNumber = Math.Max(-1, value);
                Validate();
                RaisePropertyChanged();
            }
        }

        public override Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) =>
            switches.SetPortAsync(alpacaDeviceNumber, switchIndex, Value, token);

        public bool Validate() {
            var i = new List<string>();
            try {
                var port = switches.GetPortRange(alpacaDeviceNumber, switchIndex);
                if (Value < port.Minimum || Value > port.Maximum) {
                    i.Add(string.Format(CultureInfo.CurrentCulture, Loc.Instance["Lbl_SequenceItem_Validation_InvalidSwitchValue"], port.Minimum, port.Maximum, port.StepSize));
                }
            } catch (EquipmentRefusedException ex) {
                i.Add(ex.Message);
            }

            Issues = i;
            return i.Count == 0;
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(SetSwitchValue)}, Device: {AlpacaDeviceNumber}, SwitchIndex {SwitchIndex}, Value: {Value}";
        }
    }
}
