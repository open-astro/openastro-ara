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
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Telescope {

    [JsonObject(MemberSerialization.OptIn)]
    public class SlewScopeToRaDec : SequenceItem, IValidatable, IGoToTargetStep {

        public SlewScopeToRaDec(ITelescopeMediator telescopeMediator, IGuiderRole guider,
                IProfileService? profileService = null, ICenteringExecutor? centeringExecutor = null, IAutofocusExecutor? autofocusExecutor = null) {
            this.telescopeMediator = telescopeMediator;
            this.guider = guider;
            this.profileService = profileService;
            this.centeringExecutor = centeringExecutor;
            this.autofocusExecutor = autofocusExecutor;
            Coordinates = new InputCoordinates();
        }

        private SlewScopeToRaDec(SlewScopeToRaDec cloneMe)
            : this(cloneMe.telescopeMediator, cloneMe.guider, cloneMe.profileService, cloneMe.centeringExecutor, cloneMe.autofocusExecutor) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new SlewScopeToRaDec(this) {
                Coordinates = Coordinates.Clone(),
                Center = Center
            };
        }

        private ITelescopeMediator telescopeMediator;
        private IGuiderRole guider;
        private IProfileService? profileService;
        private ICenteringExecutor? centeringExecutor;
        private readonly IAutofocusExecutor? autofocusExecutor;

        private bool inherited;

        [JsonProperty]
        public bool Inherited {
            get => inherited;
            set {
                inherited = value;
                RaisePropertyChanged();
            }
        }

        [JsonProperty]
        public InputCoordinates Coordinates { get; set; }

        /// <summary>Whether to centre on the target after the slew: null follows Settings → Plate
        /// Solving → "Center target after slew"; false slews blind (a plan's first slew, before it
        /// focuses); true always centres (Simple Mode's plans).</summary>
        [JsonProperty]
        public bool? Center { get; set; }

        /// <summary>#1573 — Center resolved against the profile default, the one rule Execute and the
        /// status label share.</summary>
        public bool CentersAfterSlew => Center ?? profileService?.ActiveProfile.PlateSolveSettings.SlewToTarget == true;

        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        // #2406 — kept when a pause stops this step in the middle: it runs again after Resume, finds the guider stopped, and
        // still owes the restart.
        private bool stoppedGuiding;

        public override void SequenceBlockInitialize() {
            stoppedGuiding = false;
            base.SequenceBlockInitialize();
        }

        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (Inherited) {
                var contextCoordinates = ItemUtility.RetrieveContextCoordinates(this.Parent);
                if (contextCoordinates != null) {
                    Coordinates.Coordinates = contextCoordinates.Coordinates;
                }
            }

            await GoToOrPause.RunAsync(this, async atTarget => {
                if (telescopeMediator.GetInfo().AtPark) {
                    throw new SequenceEntityFailedException(Loc.Instance["LblTelescopeParkedWarning"]);
                }
                stoppedGuiding |= await Guider.StopGuiding.BeforeMountMoveAsync(guider, token);
                await GoToTarget(atTarget, progress, token);
            }, progress, token, autofocusExecutor);
            if (stoppedGuiding) {
                await Guider.StartGuiding.RestartAfterSlew(guider, Parent, progress, token);
                stoppedGuiding = false;
            }
        }

        private async Task GoToTarget(bool atTarget, IProgress<ApplicationStatus> progress, CancellationToken token) {
            // #1446 — Settings → Plate Solving → "Center target after slew" makes the step centre on its
            // target (slew, plate-solve, sync, re-slew) instead of trusting the mount's pointing model.
            // Prototype construction has no executor and keeps the blind slew.
            if (centeringExecutor is not null && CentersAfterSlew) {
                var centered = atTarget
                    ? await centeringExecutor.CenterAgainAsync(Coordinates.Coordinates, null, progress, token)
                    : await centeringExecutor.CenterAsync(Coordinates.Coordinates, progress, token);
                if (!centered.Success) {
                    // Same rule as Center and Rotate: an off-target field would quietly ruin every frame after it.
                    throw CenteringFailedException.For(centered);
                }
            } else if (!await telescopeMediator.SlewToCoordinatesAsync(Coordinates.Coordinates, MoveAsker.Session, token)) {
                throw new SequenceEntityFailedException("The mount did not make the slew. Check that it is connected and not parked.");
            }
        }

        public override void AfterParentChanged() {
            var coordinates = ItemUtility.RetrieveContextCoordinates(this.Parent);
            if (coordinates != null) {
                Coordinates.Coordinates = coordinates.Coordinates;
                Inherited = true;
            } else {
                Inherited = false;
            }
            Validate();
        }

        public bool Validate() {
            var i = new List<string>();
            var info = telescopeMediator.GetInfo();
            if (!info.Connected) {
                i.Add(Loc.Instance["LblTelescopeNotConnected"]);
            }
            Issues = i;
            return i.Count == 0;
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(SlewScopeToRaDec)}, Coordinates: {Coordinates}";
        }
    }
}