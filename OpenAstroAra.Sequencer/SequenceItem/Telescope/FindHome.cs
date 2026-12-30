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
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Telescope {

    [JsonObject(MemberSerialization.OptIn)]
    public class FindHome : SequenceItem, IValidatable {

        public FindHome(ITelescopeMediator telescopeMediator, IGuiderRole guider) {
            this.telescopeMediator = telescopeMediator;
            this.guider = guider;
        }

        private FindHome(FindHome cloneMe) : this(cloneMe.telescopeMediator, cloneMe.guider) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new FindHome(this);
        }

        private ITelescopeMediator telescopeMediator;
        private IGuiderRole guider;
        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            OwedGuiding.Forget(Parent);
            await Guider.StopGuiding.BeforeMountMoveAsync(guider, token);
            if (!await telescopeMediator.FindHome(progress, MoveAsker.Session, token)) {
                throw EquipmentRefusedException.NotDone("The mount did not go to its home position", "mount", telescopeMediator.GetInfo().Connected);
            }
        }

        public bool Validate() {
            var i = new List<string>();
            var telescopeInfo = telescopeMediator.GetInfo();

            if (!telescopeInfo.Connected) {
                i.Add(Loc.Instance["LblTelescopeNotConnected"]);
            }

            if (telescopeInfo.Connected && !telescopeInfo.CanFindHome) {
                i.Add(Loc.Instance["LblTelescopeCannotFindHome"]);
            }

            Issues = i;
            return i.Count == 0;
        }

        public override void AfterParentChanged() {
            Validate();
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(FindHome)}";
        }
    }
}