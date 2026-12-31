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
using OpenAstroAra.Core.Utility.Notification;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Collections.ObjectModel;
using System.Linq;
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

        public SwitchFilter(IProfileService profileservice, IFilterWheelRole filterWheel, IEquipmentConnections connections) {
            this.profileService = profileservice;
            this.filterWheel = filterWheel;
            this.connections = connections;
        }

        private SwitchFilter(SwitchFilter cloneMe) : this(cloneMe.profileService, cloneMe.filterWheel, cloneMe.connections) {
            CopyMetaData(cloneMe);
            filter = cloneMe.filter;
        }

        public override object Clone() {
            return new SwitchFilter(this);
        }

        private IProfileService profileService;
        private readonly IFilterWheelRole filterWheel;
        private readonly IEquipmentConnections connections;

        /// <summary>The wait for a lost wheel. It goes on until the filter has changed, the run is paused or the step is reset: a wheel
        /// that is lost at each change does not start it again.</summary>
        public LostDeviceWait LostWheel { get; set; } = new();
        private int pausesSeen;

        private IList<string> issues = new List<string>();

        public IList<string> Issues {
            get => issues;
            set {
                issues = value;
                RaisePropertyChanged();
            }
        }

        private FilterInfo? filter;

        /// <summary>The filter that the plan asks for, as the plan names it. The profile may have no such filter.</summary>
        [JsonProperty]
        public FilterInfo? Filter {
            get => filter;
            set {
                filter = value;
                RaisePropertyChanged();
            }
        }

        /// <summary>The profile's own filter for <see cref="Filter"/>, by its name or else by its position. Null: it has none now, also
        /// while the wheel has not told its filters yet. Thus a change does not use it: the wheel finds the filter itself.</summary>
        public FilterInfo? ProfileFilter {
            get {
                if (Filter is null) {
                    return null;
                }
                FilterInfo[] filters = [.. profileService.ActiveProfile.FilterWheelSettings.FilterWheelFilters];
                return filters.FirstOrDefault(x => x.Name == Filter.Name)
                    ?? (Filter.Position >= 0 ? filters.FirstOrDefault(x => x.Position == Filter.Position) : null);
            }
        }

        // With no wheel, a filter that the profile does not have either is nothing to change to.
        private bool HasChange => Filter is not null && (RigHasWheel || ProfileFilter is not null);

        private bool RigHasWheel => connections.IsKnown(EquipmentRole.FilterWheel);

        private bool IsLost => filterWheel.GetReading() is { Connected: false, MayComeBack: true };

        /// <summary>The gate that a filter that did not change pauses. Null: the step fails, and its error behavior applies.</summary>
        private PauseGate? FailureGate =>
            ErrorBehavior == InstructionErrorBehavior.ContinueOnError ? ItemUtility.GetPauseGate(Parent) : null;

        /// <summary>Only waits. A wheel that stays away is one more reason why the change fails, and <see cref="Execute"/> answers them all.</summary>
        public async Task<bool> WaitUntilReady(IProgress<ApplicationStatus> progress, CancellationToken token) =>
            Filter is null || !IsLost || !await LookAgainAsync(progress, token);

        /// <summary>A wheel can be lost at any moment, so the change itself finds out. Only a rig with no wheel fails here.</summary>
        protected override bool MayStart() => RigHasWheel || base.MayStart();

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Whatever kept the filter from changing, the run must not image through the old one: it pauses with the reason. The run's own cancellation is rethrown.")]
        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            if (!HasChange) {
                throw new SequenceItemSkippedException("Skipping SwitchFilter - No Filter was selected");
            }
            for (var attempt = 1; ; attempt++) {
                try {
                    await ChangeAsync(progress, token);
                    LostWheel.End();
                    return;
                } catch (Exception ex) when (!token.IsCancellationRequested) {
                    // Not connected any more, or already again: the change went to a connection that is over.
                    var lost = ex is EquipmentRefusedException { Cause: EquipmentRefusalCause.NotConnected }
                        && filterWheel.GetReading() is { Connected: true } or { MayComeBack: true };
                    if (lost && await LookAgainAsync(progress, token)) {
                        throw new SequenceItemNotReadyException("the filter wheel was lost during the change", ex);
                    }
                    if (FailureGate is not { } gate) {
                        throw; // the wait stays over: another attempt does not begin a new one
                    }
                    Logger.Error($"{this} - attempt {attempt} of {Attempts}", ex);
                    if (attempt >= Attempts) {
                        await PauseAsync(gate, lost ? NotChanged("the connection to the filter wheel was lost — check its cable and its power")
                            : ex is EquipmentRefusedException ? ex.Message // it names the filter already
                            : NotChanged(ex.Message.TrimEnd('.')), progress, token);
                        throw new SequenceItemNotReadyException("the run was paused", ex);
                    }
                }
            }
        }

        private async Task ChangeAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
            progress?.Report(new ApplicationStatus { Status = $"Switching to the {AskedName} filter" }); // no longer that it waits
            await filterWheel.ChangeFilter(Filter!, progress, token);
            TellOfAnotherName();
        }

        /// <summary>The wheel has no filter with the plan's name and took the one in the plan's position. The names may only differ, or
        /// the frames may go through the wrong filter: only the person knows, and the status line is gone in seconds.</summary>
        private void TellOfAnotherName() {
            if (string.IsNullOrWhiteSpace(Filter?.Name) || filterWheel.GetReading().Filter?.Name is not { Length: > 0 } name || name == Filter.Name.Trim()) {
                return;
            }
            var notice = $"The filter wheel has no filter with the name {AskedName}. The plan uses {name}, which is in the position that the plan gives for {AskedName}.";
            if (ItemUtility.GetPauseGate(Parent)?.IsNew(notice) ?? true) {
                Notifier.ShowWarning(notice);
            }
        }

        private Task<bool> LookAgainAsync(IProgress<ApplicationStatus> progress, CancellationToken token) {
            var pauses = ItemUtility.GetPauseGate(Parent)?.Pauses ?? 0;
            if (pauses != pausesSeen) {
                LostWheel.End(); // after each pause the wheel has its full time again
                pausesSeen = pauses;
            }
            return LostWheel.LookAgainAsync(() => {
                Logger.Warning($"{this} - The filter wheel is away. Waiting for it to come back");
                progress?.Report(new ApplicationStatus { Status = $"Waiting for the filter wheel to come back, to change to the {AskedName} filter" });
            }, token);
        }

        private static Task PauseAsync(PauseGate gate, string why, IProgress<ApplicationStatus> progress, CancellationToken token) =>
            UserFixablePause.WaitAsync(gate, "Switch filter", why, $"{why} Press Resume to try again", progress, token);

        private string NotChanged(string why) => $"The filter did not change to {AskedName}: {why}.";

        private string AskedName => string.IsNullOrWhiteSpace(Filter?.Name) ? $"position {Filter?.Position + 1}" : Filter.Name;

        public bool Validate() {
            var i = new List<string>();
            if (HasChange && !filterWheel.GetReading().Connected) {
                i.Add(Loc.Instance["LblFilterWheelNotConnected"]);
            }
            Issues = i;
            return i.Count == 0;
        }

        public override void AfterParentChanged() {
            Validate();
        }

        public override void ResetProgress() {
            LostWheel.End();
            base.ResetProgress();
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(SwitchFilter)}, Filter: {Filter?.Name}";
        }
    }
}