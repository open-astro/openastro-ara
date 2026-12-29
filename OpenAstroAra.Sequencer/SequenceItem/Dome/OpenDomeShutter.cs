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
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Dome {

    [JsonObject(MemberSerialization.OptIn)]
    public class OpenDomeShutter : SequenceItem, IValidatable {

        public OpenDomeShutter(IDomeRole dome) {
            this.dome = dome;
        }

        private OpenDomeShutter(OpenDomeShutter cloneMe) : this(cloneMe.dome) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new OpenDomeShutter(this);
        }

        private readonly IDomeRole dome;
        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            await dome.OpenShutterAsync(token);

            var shutter = dome.GetReading().Shutter;
            if (shutter != DomeShutter.Open) {
                throw new SequenceEntityFailedException($"Failed to open dome shutter. Current shutter state: {shutter}");
            }
        }

        public bool Validate() {
            var i = new List<string>();
            if (!dome.GetReading().Connected) {
                i.Add(Loc.Instance["LblDomeNotConnected"]);
            }
            Issues = i;
            return i.Count == 0;
        }

        public override void AfterParentChanged() {
            Validate();
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(OpenDomeShutter)}";
        }
    }
}