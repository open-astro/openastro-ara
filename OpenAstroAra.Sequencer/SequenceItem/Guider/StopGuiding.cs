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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Guider {

    [JsonObject(MemberSerialization.OptIn)]
    public class StopGuiding : SequenceItem, IValidatable {
        private IGuiderMediator guiderMediator;

        public StopGuiding(IGuiderMediator guiderMediator) {
            this.guiderMediator = guiderMediator;
        }

        private StopGuiding(StopGuiding cloneMe) : this(cloneMe.guiderMediator) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new StopGuiding(this);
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
            //todo missing progress
            return guiderMediator.GetInfo().Connected ? guiderMediator.StopGuiding(token) : Task.CompletedTask;
        }

        /// <summary>Always fine: with no guider connected there is nothing to stop. A target imaged without
        /// guiding opens with this step, on plans made before the guider is connected too.</summary>
        public bool Validate() {
            Issues = new List<string>();
            return true;
        }

        public override void AfterParentChanged() {
            Validate();
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(StopGuiding)}";
        }
    }
}