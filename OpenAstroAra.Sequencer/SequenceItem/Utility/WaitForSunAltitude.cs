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
using Nito.AsyncEx;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Astrometry.RiseAndSet;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer.Utility;
using OpenAstroAra.Sequencer.Validations;
using System;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.SequenceItem.Utility {

    [JsonObject(MemberSerialization.OptIn)]
    public class WaitForSunAltitude : WaitForAltitudeBase, IValidatable {

        public WaitForSunAltitude(IProfileService profileService) : base(profileService, useCustomHorizon: false) {
        }

        private WaitForSunAltitude(WaitForSunAltitude cloneMe) : this(cloneMe.ProfileService) {
            CopyMetaData(cloneMe);
        }

        public override object Clone() {
            return new WaitForSunAltitude(this) {
                Data = Data.Clone()
            };
        }

        public override async Task Execute(IProgress<ApplicationStatus> progress, CancellationToken token) {
            // With no site the sun's place says nothing: the go-to after this wait refuses for that.
            var nextDawnOnly = NextDawnOnly.Applies(this) && ObserverInfo.HasSite(Data.Observer.Latitude, Data.Observer.Longitude);
            do {
                CalculateExpectedTime();

                if (nextDawnOnly && Data.CurrentAltitude > -AstroUtil.SunUpperLimbApparentHorizonAltitude) {
                    NextDawnOnly.End(this);
                }
                // The evening twilight is as bright as the dawn: until the sun has passed its lowest point this waits too.
                // That holds also where the sun stays above the altitude asked for all night.
                if (MustWait() || (nextDawnOnly && AstroUtil.GetSunAltitude(DateTime.Now.AddMinutes(1), Data.Observer) < Data.CurrentAltitude)) {
                    progress.Report(new ApplicationStatus() {
                        Status = nextDawnOnly ? "Waiting for the next dawn" : string.Format(CultureInfo.CurrentCulture, Loc.Instance["Lbl_SequenceItem_Utility_WaitForSunAltitude_Progress"],
                            Data.CurrentAltitude,
                            AttributeHelper.GetDescription(Data.Comparator),
                            Data.TargetAltitude)
                    });

                    await CoreUtil.Delay(TimeSpan.FromSeconds(1), token);
                } else {
                    break;
                }
            } while (true);
        }

        private bool MustWait() {
            switch (Data.Comparator) {
                case ComparisonOperator.GreaterThan:
                    return Data.CurrentAltitude > GetDataOffset();

                default:
                    return Data.CurrentAltitude <= GetDataOffset();
            }
        }

        private DateTimeOffset lastCalculation = DateTimeOffset.MinValue;
        private double lastCalculationOffset = double.NaN;
        private ComparisonOperator lastCalculationComparator = ComparisonOperator.EQUALS;

        public override void CalculateExpectedTime() {
            // Refraction correction is omitted here. The altitude would otherwise jump when going below the horizon, as refraction modeling breaks down below the horizon.
            Data.CurrentAltitude = AstroUtil.GetSunAltitude(DateTime.Now, Data.Observer);

            if (!MustWait()) {
                Data.ExpectedDateTime = DateTime.Now;
                Data.ExpectedTime = Loc.Instance["LblNow"];
                lastCalculation = DateTimeOffset.MinValue;
            } else {
                var referenceDate = NighttimeCalculator.GetReferenceDate(DateTime.Now);
                // Only calculate every day or when the parameters have changed
                if (Data.ExpectedDateTime == DateTime.MinValue || lastCalculation < referenceDate || lastCalculationOffset != GetDataOffset() || lastCalculationComparator != Data.Comparator) {
                    Data.ExpectedDateTime = CalculateExpectedDateTime(referenceDate);
                    if (Data.ExpectedDateTime < DateTime.Now) {
                        Data.ExpectedDateTime = CalculateExpectedDateTime(referenceDate.AddDays(1));
                    }

                    if (Data.ExpectedDateTime == DateTime.MaxValue) {
                        Data.ExpectedTime = "--";
                    }
                    lastCalculation = referenceDate;
                    lastCalculationOffset = GetDataOffset();
                    lastCalculationComparator = Data.Comparator;
                }
            }
        }

        private DateTime CalculateExpectedDateTime(DateTime time) {
            var customRiseAndSet = new SunCustomRiseAndSet(NighttimeCalculator.GetReferenceDate(time), Data.Observer.Latitude, Data.Observer.Longitude, Data.Observer.Elevation, GetDataOffset());
            AsyncContext.Run(customRiseAndSet.Calculate);
            return (Data.Comparator == ComparisonOperator.GreaterThan ? customRiseAndSet.SetTime : customRiseAndSet.Rise) ?? DateTime.MaxValue;
        }

        public override string ToString() {
            return $"Category: {Category}, Item: {nameof(WaitForSunAltitude)}, TargetAltitude: {Data.TargetAltitude}, Comparator: {Data.Comparator}, CurrentSunAltitude: {Data.CurrentAltitude}";
        }

        public bool Validate() {
            CalculateExpectedTime();
            return true;
        }

        private double GetDataOffset() {
            // Sunrise/Sunset calculations are a special case where we adjust for the upper limp of the Sun touching the horizon including atmospheric refraction.
            return Data.Offset != 0 ? Data.Offset : -AstroUtil.SunUpperLimbApparentHorizonAltitude;
        }
    }
}