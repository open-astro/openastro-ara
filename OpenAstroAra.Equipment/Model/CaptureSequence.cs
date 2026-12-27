#region "copyright"

/*
    Copyright � 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.Core.Utility;
using System;
using System.Globalization;
using System.Xml;
using System.Xml.Serialization;

namespace OpenAstroAra.Equipment.Model {

    [Serializable()]
    [XmlRoot(ElementName = "CaptureSequence")]
    public static class ImageTypes {
        public const string LIGHT = "LIGHT";
        public const string FLAT = "FLAT";
        public const string DARK = "DARK";
        public const string BIAS = "BIAS";
        public const string SNAPSHOT = "SNAPSHOT";
    }

    public class CaptureSequence : BaseINPC {

        public CaptureSequence() {
            ExposureTime = 1;
            ImageType = ImageTypes.LIGHT;
            TotalExposureCount = 1;
            Dither = false;
            DitherAmount = 1;
            Gain = -1;
            Offset = -1;
        }

        public override string ToString() {
            return TotalExposureCount.ToString(CultureInfo.InvariantCulture) + "x" + ExposureTime.ToString(CultureInfo.InvariantCulture) + " " + ImageType;
        }

        public CaptureSequence(double exposureTime, string imageType, FilterInfo? filterType, BinningMode binning, int exposureCount) {
            ExposureTime = exposureTime;
            ImageType = imageType;
            FilterType = filterType;
            Binning = binning;
            TotalExposureCount = exposureCount;
            DitherAmount = 1;
            Gain = -1;
            Offset = -1;
            Enabled = true;
        }

        public CaptureSequence Clone() {
            CaptureSequence clone = new CaptureSequence(ExposureTime, ImageType, FilterType, Binning, TotalExposureCount);
            clone.Gain = Gain;
            clone.Dither = Dither;
            clone.DitherAmount = DitherAmount;
            clone.Offset = Offset;
            clone.Night = Night;
            clone.WaitsInPlan = WaitsInPlan;
            return clone;
        }

        public bool IsLightSequence() {
            return ImageType == ImageTypes.SNAPSHOT || ImageType == ImageTypes.LIGHT;
        }

        public bool IsFlatSequence() {
            return ImageType == ImageTypes.FLAT;
        }

        public bool IsDarkSequence() {
            return ImageType == ImageTypes.BIAS || ImageType == ImageTypes.DARK;
        }

        private double _exposureTime;
        private string _imageType = string.Empty;
        private FilterInfo? _filterType;
        private BinningMode? _binning;
        private int _progressExposureCount;

        [XmlElement(nameof(Enabled))]
        public bool Enabled {
            get => _enabled;
            set {
                _enabled = value;
                RaisePropertyChanged();
            }
        }

        [XmlElement(nameof(ExposureTime))]
        public double ExposureTime {
            get => _exposureTime;

            set {
                _exposureTime = value;
                RaisePropertyChanged();
            }
        }

        [XmlElement(nameof(ImageType))]
        public string ImageType {
            get => _imageType;

            set {
                _imageType = value;
                RaisePropertyChanged();
            }
        }

        [XmlElement(nameof(FilterType))]
        public FilterInfo? FilterType {
            get => _filterType;

            set {
                _filterType = value;
                RaisePropertyChanged();
            }
        }

        [XmlElement(nameof(Binning))]
        public BinningMode Binning {
            get {
                if (_binning == null) {
                    _binning = new BinningMode(1, 1);
                }
                return _binning;
            }

            set {
                _binning = value;
                RaisePropertyChanged();
            }
        }

        private int _gain;

        [XmlElement(nameof(Gain))]
        public int Gain {
            get => _gain;
            set {
                _gain = value;
                RaisePropertyChanged();
            }
        }

        private int _offset;

        [XmlElement(nameof(Offset))]
        public int Offset {
            get => _offset;
            set {
                _offset = value;
                RaisePropertyChanged();
            }
        }

        /// <summary>
        /// The observing night the frame is filed under, instead of the night it was taken. Set
        /// for calibration frames shot for an earlier night's lights, so the flats, darks and bias
        /// land in the same night folder as those lights. Null = the night it was taken.
        /// </summary>
        [XmlIgnore]
        public DateOnly? Night { get; set; }

        /// <summary>A plan's exposure that waits for a cold sensor before it starts
        /// (<see cref="OpenAstroAra.Equipment.Interfaces.Mediator.IImagingMediator.WaitForColdSensor"/>): the capture does not
        /// wait itself but throws <see cref="OpenAstroAra.Core.Model.SequenceItemNotReadyException"/>.</summary>
        [XmlIgnore]
        public bool WaitsInPlan { get; set; }

        private bool _enableSubSample;

        [XmlIgnore]
        public bool EnableSubSample {
            get => _enableSubSample;
            set {
                _enableSubSample = value;
                RaisePropertyChanged();
            }
        }

        [XmlIgnore]
        [NonSerialized]
        private ObservableRectangle? subSampleRectangle;

        public ObservableRectangle? SubSambleRectangle {
            get => subSampleRectangle;
            set {
                subSampleRectangle = value;
                RaisePropertyChanged();
            }
        }

        private int _totalExposureCount;

        /// <summary>
        /// Total exposures of a sequence
        /// </summary>
        [XmlElement(nameof(TotalExposureCount))]
        public int TotalExposureCount {
            get => _totalExposureCount;
            set {
                _totalExposureCount = value;
                if (_totalExposureCount < ProgressExposureCount && _totalExposureCount >= 0) {
                    ProgressExposureCount = _totalExposureCount;
                }
                RaisePropertyChanged();
            }
        }

        /// <summary>
        /// Number of exposures already taken
        /// </summary>
        [XmlElement(nameof(ProgressExposureCount))]
        public int ProgressExposureCount {
            get => _progressExposureCount;
            set {
                _progressExposureCount = value;
                if (ProgressExposureCount > TotalExposureCount) {
                    TotalExposureCount = ProgressExposureCount;
                }
                RaisePropertyChanged();
            }
        }

        private bool _dither;

        [XmlElement(nameof(Dither))]
        public bool Dither {
            get => _dither;
            set {
                _dither = value;
                RaisePropertyChanged();
            }
        }

        private int _ditherAmount;
        private bool _enabled = true;

        [XmlElement(nameof(DitherAmount))]
        public int DitherAmount {
            get => _ditherAmount;
            set {
                _ditherAmount = value;
                RaisePropertyChanged();
            }
        }
    }
}