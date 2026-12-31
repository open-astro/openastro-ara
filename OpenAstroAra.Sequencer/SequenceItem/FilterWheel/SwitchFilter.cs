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
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Collections.ObjectModel;
using System.Linq;
using System.Runtime.Serialization;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;

namespace OpenAstroAra.Sequencer.SequenceItem.FilterWheel {

    /// <summary>
    /// Changes the filter before the frames that need it. When the filter does not change, those frames would go through the old
    /// one (#2450), so the step waits for a wheel that was lost and may come back, and then pauses the run and tries again on
    /// Resume. A step that is set to stop or to skip on an error does that instead, and on a rig with no filter wheel the step
    /// fails and the plan goes on.
    /// </summary>
    [JsonObject(MemberSerialization.OptIn)]
    public class SwitchFilter : SequenceItem, IValidatable, IStartsWhenReady {

        [OnDeserialized]
        public void OnDeserialized(StreamingContext context) {
            MatchFilter();
        }

        public SwitchFilter(IProfileService profileservice, IFilterWheelRole filterWheel, IEquipmentConnections connections) {
            this.profileService = profileservice;
            this.filterWheel = filterWheel;
            this.connections = connections;

            // WeakEventManager dropped per playbook line 1533 — direct event
            // subscription. In the headless server SwitchFilter instances are
            // short-lived (per-instruction) so a strong handler is fine.
            profileService.ProfileChanged += ProfileService_ProfileChanged;
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Profile-changed event boundary: re-resolving the selected filter against the freshly-loaded profile may transiently fault while the profile is being swapped. The failure is logged and ignored so a profile change cannot crash; the filter is simply left unresolved. CA1031 sanctions general catches at such event-driven defensive boundaries.")]
        private void MatchFilter() {
            try {
                if (asked is null) {
                    return;
                }
                var filters = this.profileService.ActiveProfile.FilterWheelSettings.FilterWheelFilters;
                var match = filters?.FirstOrDefault(x => x.Name == asked.Name)
                    ?? (asked.Position >= 0 ? filters?.FirstOrDefault(x => x.Position == asked.Position) : null);
                filter = match;
                asked = match ?? asked;
                RaisePropertyChanged(nameof(Filter));
            } catch (Exception ex) {
                Logger.Error(ex);
            }
        }

        private void ProfileService_ProfileChanged(object? sender, EventArgs e) {
            MatchFilter();
        }

        private SwitchFilter(SwitchFilter cloneMe) : this(cloneMe.profileService, cloneMe.filterWheel, cloneMe.connections) {
            CopyMetaData(cloneMe);
            filter = cloneMe.filter;
            asked = cloneMe.asked;
        }

        public override object Clone() {
            return new SwitchFilter(this);
        }

        private IProfileService profileService;
        private readonly IFilterWheelRole filterWheel;
        private readonly IEquipmentConnections connections;

        /// <summary>The wait for a lost wheel. It goes on until the filter has changed, the run paused or the step is reset: a wheel
        /// that is lost at each change does not start it again.</summary>
        public LostDeviceWait LostWheel { get; set; } = new();

        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        private FilterInfo? filter;

        // The filter that the plan names. It stays when the profile has no such filter, and Filter is null then.
        private FilterInfo? asked;

        [JsonProperty]
        public FilterInfo? Filter {
            get => filter;
            set {
                filter = value;
                asked = value;
                RaisePropertyChanged();
            }
        }

        private bool RigHasWheel => connections.IsKnown(EquipmentRole.FilterWheel);

        private bool IsLost => filterWheel.GetReading() is { Connected: false, MayComeBack: true };

        /// <summary>The gate that a filter that did not change pauses. Null: the step fails, and its error behavior applies.</summary>
        private PauseGate? FailureGate =>
            ErrorBehavior == InstructionErrorBehavior.ContinueOnError ? ItemUtility.GetPauseGate(Parent) : null;

        /// <summary>Only waits. A wheel that stays away is one more reason why the change fails, and <see cref="Execute"/> answers them all.</summary>
        public async Task<bool> WaitUntilReady(IProgress<ApplicationStatus> progress, CancellationToken token) =>
            asked is null || !IsLost || !await LookAgainAsync(progress, token);

        /// <summary>A wheel can be lost at any moment, so the change itself finds out. Only a rig with no wheel fails here.</summary>
        protected override bool MayStart() => RigHasWheel || base.MayStart();

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Whatever kept the filter from changing, the run must not image through the old one: it pauses with the reason. The run's own cancellation is rethrown.")]
        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (asked is null || (Filter is null && !RigHasWheel)) {
                throw new SequenceItemSkippedException("Skipping SwitchFilter - No Filter was selected");
            }
            for (var attempt = 1; ; attempt++) {
                try {
                    await ChangeAsync(progress, token);
                    LostWheel.End();
                    return;
                } catch (Exception ex) when (!token.IsCancellationRequested) {
                    var lost = IsLost;
                    if (lost && await LookAgainAsync(progress, token)) {
                        throw new SequenceItemNotReadyException("the filter wheel was lost during the change", ex);
                    }
                    if (FailureGate is not { } gate) {
                        throw; // the wait stays over: another attempt does not begin a new one
                    }
                    Logger.Error($"{this} - attempt {attempt} of {Attempts}", ex);
                    if (attempt >= Attempts) {
                        await PauseAsync(gate, lost ? NotChanged("the filter wheel was lost and did not come back — check its cable and its power")
                            : ex is EquipmentRefusedException ? ex.Message // it names the filter already
                            : NotChanged(ex.Message.TrimEnd('.')), progress, token);
                        throw new SequenceItemNotReadyException("the run was paused", ex);
                    }
                }
            }
        }

        private Task ChangeAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (Filter is null) {
                MatchFilter(); // the wheel can have told its filters since the plan was opened
            }
            if (Filter is null) {
                throw new EquipmentRefusedException(EquipmentRefusalCause.NotSupported, NotChanged("the filter wheel has no such filter"));
            }
            progress?.Report(new ApplicationStatus { Status = $"Switching to the {AskedName} filter" }); // no longer that it waits
            return filterWheel.ChangeFilter(Filter, progress, token);
        }

        private Task<bool> LookAgainAsync(IProgress<ApplicationStatus> progress, CancellationToken token) =>
            LostWheel.LookAgainAsync(() => {
                Logger.Warning($"{this} - The filter wheel is away. Waiting for it to come back");
                progress?.Report(new ApplicationStatus { Status = $"Waiting for the filter wheel to come back, to change to the {AskedName} filter" });
            }, token);

        private Task PauseAsync(PauseGate gate, string why, IProgress<ApplicationStatus> progress, CancellationToken token) {
            LostWheel.End();
            return UserFixablePause.WaitAsync(gate, "Switch filter", why, $"{why} Press Resume to try again", progress, token);
        }

        private string NotChanged(string why) => $"The filter did not change to {AskedName}: {why}.";

        private string AskedName => string.IsNullOrWhiteSpace(asked?.Name) ? $"position {asked?.Position + 1}" : asked.Name;

        public bool Validate() {
            var i = new List<string>();
            if (filter != null && !filterWheel.GetReading().Connected) {
                i.Add(Loc.Instance["LblFilterWheelNotConnected"]);
            }
            Issues = i;
            return i.Count == 0;
        }

        public override void AfterParentChanged() {
            if (Parent == null) {
                // Detached from the tree — drop the strong ProfileChanged handler so this instance can
                // be collected instead of leaking on the profile service.
                profileService.ProfileChanged -= ProfileService_ProfileChanged;
            }
            Validate();
        }

        public override void ResetProgress() {
            LostWheel.End();
            base.ResetProgress();
        }

        public override void Teardown() {
            profileService.ProfileChanged -= ProfileService_ProfileChanged;
            base.Teardown();
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(SwitchFilter)}, Filter: {Filter?.Name}";
        }
    }
}