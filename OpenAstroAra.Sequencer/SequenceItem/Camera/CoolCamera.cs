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
using System.Collections.ObjectModel;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Camera {

    [JsonObject(MemberSerialization.OptIn)]
    public class CoolCamera : SequenceItem, IValidatable, IEstimatesOwnDuration {

        public CoolCamera(ICameraRole camera) {
            this.camera = camera;
        }

        private CoolCamera(CoolCamera cloneMe) : this(cloneMe.camera) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new CoolCamera(this) {
                Temperature = Temperature,
                Duration = Duration,
                WaitForTemperature = WaitForTemperature
            };
        }

        private readonly ICameraRole camera;

        private double temperature;

        [JsonProperty]
        public double Temperature {
            get => temperature;
            set {
                temperature = value;
                RaisePropertyChanged();
            }
        }

        [JsonProperty]
        public double Duration { get; set; } = 0;

        /// <summary>Off: write the target, switch the cooler on and let the plan move on (it slews
        /// and focuses meanwhile); a later Cool Camera waits for the sensor before the first light.</summary>
        [JsonProperty]
        public bool WaitForTemperature { get; set; } = true;

        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (!WaitForTemperature) {
                // Start it and move on; nothing runs past this step (Stop has nothing to cancel).
                // A later Cool Camera waits for the sensor.
                try {
                    await camera.StartCoolingAsync(Temperature, token);
                } catch (SequenceEntityFailedException ex) {
                    Logger.Warning($"Cool Camera: {ex.Message} The plan goes on");
                }
                return;
            }
            await camera.CoolAsync(Temperature, TimeSpan.FromMinutes(Duration), progress, token);
        }

        /// <summary>Why the camera cannot be set to a temperature now, or null.</summary>
        internal static string? WhyNoTemperature(CameraReading reading) => reading switch {
            { Connected: false } => Loc.Instance["LblCameraNotConnected"],
            { CanSetTemperature: false } => Loc.Instance["Lbl_SequenceItem_Validation_CameraCannotSetTemperature"],
            { CanSetTemperature: null } => "The camera has not said yet whether its cooler takes a temperature",
            _ => null,
        };

        public bool Validate() {
            var i = new List<string>();
            if (WhyNoTemperature(camera.GetReading()) is { } reason) {
                i.Add(reason);
            }

            Issues = i;
            return i.Count == 0;
        }

        public override void AfterParentChanged() {
            Validate();
        }

        public override TimeSpan GetEstimatedDuration() {
            if (!WaitForTemperature) return TimeSpan.Zero;
            return Duration > 0 ? TimeSpan.FromMinutes(Duration) : TimeSpan.FromMinutes(1);
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(CoolCamera)}, Temperature: {Temperature}, Duration: {Duration}";
        }
    }
}