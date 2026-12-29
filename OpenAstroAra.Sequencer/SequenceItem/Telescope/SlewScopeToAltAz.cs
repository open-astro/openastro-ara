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
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;

namespace OpenAstroAra.Sequencer.SequenceItem.Telescope {

    /// <summary>Points the mount at an altitude and azimuth (twilight sky flats, #1185). When the mount does not get there the
    /// run pauses and says why, for every reason the mount can have: the flats after it would be taken at the wrong place. It
    /// never unparks the mount, and never turns the telescope for sky flats while the sun is up.</summary>
    [JsonObject(MemberSerialization.OptIn)]
    public class SlewScopeToAltAz : SequenceItem, IValidatable, IGoToTargetStep {

        public SlewScopeToAltAz(IProfileService profileService, ITelescopeMediator telescopeMediator, IGuiderRole guider) {
            this.profileService = profileService;
            this.telescopeMediator = telescopeMediator;
            this.guider = guider;
            Coordinates = new InputTopocentricCoordinates(Angle.ByDegree(profileService.ActiveProfile.AstrometrySettings.Latitude), Angle.ByDegree(profileService.ActiveProfile.AstrometrySettings.Longitude), profileService.ActiveProfile.AstrometrySettings.Elevation);
            // WeakEventManager dropped per playbook line 1533 — direct subscribe.
            profileService.LocationChanged += ProfileService_LocationChanged;
        }

        private void ProfileService_LocationChanged(object? sender, EventArgs e) => TakeSiteFromProfile();

        private void TakeSiteFromProfile() {
            Coordinates?.SetPosition(Angle.ByDegree(profileService.ActiveProfile.AstrometrySettings.Latitude), Angle.ByDegree(profileService.ActiveProfile.AstrometrySettings.Longitude), profileService.ActiveProfile.AstrometrySettings.Elevation);
        }

        private SlewScopeToAltAz(SlewScopeToAltAz cloneMe) : this(cloneMe.profileService, cloneMe.telescopeMediator, cloneMe.guider) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new SlewScopeToAltAz(this) {
                Coordinates = Coordinates.Clone()
            };
        }

        private IProfileService profileService;
        private ITelescopeMediator telescopeMediator;
        private IGuiderRole guider;

        [JsonProperty]
        public InputTopocentricCoordinates Coordinates { get; set; }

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
            // A patch of sky under the horizon limit pauses too. It is no target of the night to skip to the next one from.
            var skips = ErrorBehavior == InstructionErrorBehavior.SkipInstructionSetOnError;
            var gate = skips || ErrorBehavior == InstructionErrorBehavior.ContinueOnError ? ItemUtility.GetPauseGate(Parent) : null;
            var dawnIsOver = false;
            await GoToOrPause.RunAsync(gate, endsBelowHorizon: skips, async _ => {
                TakeSiteFromProfile();
                var info = telescopeMediator.GetInfo();
                // Asked at every try and before all else: a Resume can come hours after the plan's own wait for the sun, and
                // an older plan has no such wait. An open telescope that turns by day can look at the sun.
                if (ItemUtility.IsForSkyFlats(this) && SunMayBeUp()) {
                    if (info is { Connected: true, AtPark: false, TrackingEnabled: true }) {
                        telescopeMediator.SetTrackingEnabled(false); // it would track until the evening with nobody there
                    }
                    if (NextDawnOnly.Applies(this)) {
                        dawnIsOver = true;
                        return;
                    }
                    throw new SequenceEntityFailedException("The sun is up, so the telescope stays where it is. Wait for the twilight after sunset.");
                }
                if (!info.Connected) {
                    throw new SequenceEntityFailedException(Loc.Instance["LblTelescopeNotConnected"]);
                }
                if (info.AtPark) {
                    throw new SequenceEntityFailedException(Loc.Instance["LblTelescopeParkedWarning"]);
                }
                stoppedGuiding |= await Guider.StopGuiding.BeforeMountMoveAsync(guider, token);
                if (!await telescopeMediator.SlewToTopocentricCoordinates(Coordinates.Coordinates, MoveAsker.Session, token)) {
                    throw new SequenceEntityFailedException("The mount did not make the slew. Check that it is connected and not parked.");
                }
            }, progress, token);
            if (dawnIsOver) {
                NextDawnOnly.End(this);
            }
            if (stoppedGuiding) {
                await Guider.StartGuiding.RestartAfterSlew(guider, Parent, progress, token);
                stoppedGuiding = false;
            }
        }

        /// <summary>Whether the sun is higher than at sunset, as Wait for Sun Altitude has it, or its place cannot be worked out
        /// (NaN). False with no site set: the mount service refuses the go-to for that, with that reason.</summary>
        private bool SunMayBeUp() {
            var site = profileService.ActiveProfile.AstrometrySettings;
            if (!ObserverInfo.HasSite(site.Latitude, site.Longitude)) {
                return false;
            }
            var observer = new ObserverInfo { Latitude = site.Latitude, Longitude = site.Longitude, Elevation = site.Elevation };
            return !(AstroUtil.GetSunAltitude(DateTime.Now, observer) <= -AstroUtil.SunUpperLimbApparentHorizonAltitude);
        }

        public override void AfterParentChanged() {
            if (Parent == null) {
                // Detached from the tree — drop the strong LocationChanged handler so this instance
                // (and its captured Coordinates) can be collected instead of leaking on the profile.
                profileService.LocationChanged -= ProfileService_LocationChanged;
            }
            Validate();
        }

        public override void Teardown() {
            profileService.LocationChanged -= ProfileService_LocationChanged;
            base.Teardown();
        }

        /// <summary>Says when the mount is not connected, but lets the step run: it then pauses the run with that reason. A step
        /// that fails here is passed over with no word to the user.</summary>
        public bool Validate() {
            var i = new List<string>();
            if (!telescopeMediator.GetInfo().Connected) {
                i.Add(Loc.Instance["LblTelescopeNotConnected"]);
            }
            Issues = i;
            return true;
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(SlewScopeToAltAz)}, Coordinates: {Coordinates}";
        }
    }
}