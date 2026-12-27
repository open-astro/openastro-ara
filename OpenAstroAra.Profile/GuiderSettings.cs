#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Enums;
using OpenAstroAra.Profile.Interfaces;
using System;
using System.IO;
using System.Runtime.Serialization;

namespace OpenAstroAra.Profile {

    [Serializable()]
    [DataContract]
    public sealed class GuiderSettings : Settings, IGuiderSettings {

        public GuiderSettings() {
            SetDefaultValues();
        }

        [OnDeserializing]
        public void OnDeserializing(StreamingContext context) {
            SetDefaultValues();
        }

        protected override void SetDefaultValues() {
            lastDeviceName = string.Empty;
            ditherMainPx = 5;
            ditherRAOnly = false;
            settleTime = 10;
            pHD2ServerUrl = "localhost";
            pHD2ServerPort = 4400;
            pHD2InstanceNumber = 1;
            pHD2LargeHistorySize = 100;
            pHD2GuiderScale = GuiderScale.PIXELS;
            phd2ROIPct = 100;
            settleArcsec = 1.5;
            settleTimeout = 60;
            autoRetryStartGuiding = false;
            autoRetryStartGuidingTimeoutSeconds = 300;
            maxY = 4;
            metaGuideUseIpAddressAny = false;
            metaGuidePort = 1277;
            metaGuideMinIntensity = 100;
            metaGuideLockWhenGuiding = false;
            skyGuardServerUrl = "localhost";
            skyGuardServerPort = 18700;
            skyGuardCallbackPort = 8000;
            skyGuardTimeLapsChecked = false;
            skyGuardValueMaxGuiding = 1;
            skyGuardTimeLapsGuiding = 60;
            skyGuardTimeLapsDitherChecked = false;
            skyGuardValueMaxDithering = 1;
            skyGuardTimeLapsDithering = 60;
            skyGuardTimeOutGuiding = 5;

            var defaultPHD2Path = Environment.ExpandEnvironmentVariables(@"%programfiles(x86)%\PHDGuiding2\phd2.exe");

            phd2Path =
                File.Exists(defaultPHD2Path)
                ? defaultPHD2Path
                : string.Empty;
            guiderName = "PHD2";
            mgenFocalLength = 1000;
            mgenPixelMargin = 10;
            metaGuideDitherSettleSeconds = 30;

            var defaultSkyGuardPath = Environment.ExpandEnvironmentVariables(@"%PROGRAMFILES%\SkyGuard\SkyGuard.exe");
            skyGuardPath = File.Exists(defaultSkyGuardPath) ? defaultSkyGuardPath : string.Empty;

            guideChartRightAscensionColor = "#FF0000FF";
            guideChartDeclinationColor = "#FFFF0000";
            guideChartShowCorrections = true;

            // §63.5 guider-engine config defaults (PHD2 hysteresis defaults; 0 = unset for focal/pixel).
            guideFocalLength = 0;
            guidePixelSize = 0;
            raAggressiveness = 0.7;
            decAggressiveness = 1.0; // PHD2's Resist Switch, its default Dec algorithm
            minimumMove = 0.15;
            decGuideMode = "auto";
            guideExposureMs = 0;
            guideCameraGain = DefaultGuideCameraGain;
        }

        private string lastDeviceName = string.Empty;

        [DataMember]
        public string LastDeviceName {
            get => lastDeviceName;
            set {
                if (lastDeviceName != value) {
                    lastDeviceName = value;
                    RaisePropertyChanged();
                }
            }
        }

        private double ditherMainPx;

        [DataMember]
        public double DitherMainPx {
            get => ditherMainPx;
            set {
                if (ditherMainPx != value) {
                    ditherMainPx = value;
                    RaisePropertyChanged();
                }
            }
        }

        private bool ditherRAOnly;

        [DataMember]
        public bool DitherRAOnly {
            get => ditherRAOnly;
            set {
                if (ditherRAOnly != value) {
                    ditherRAOnly = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int settleTime;

        [DataMember]
        public int SettleTime {
            get => settleTime;
            set {
                if (settleTime != value) {
                    settleTime = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int pHD2InstanceNumber;

        [DataMember]
        public int PHD2InstanceNumber {
            get => pHD2InstanceNumber;
            set {
                if (pHD2InstanceNumber != value) {
                    pHD2InstanceNumber = value;
                    RaisePropertyChanged();
                }
            }
        }

        private string pHD2ServerUrl = string.Empty;

        [DataMember(Name = "PHD2ServerUrl")]
        public string PHD2ServerHost {
            get => pHD2ServerUrl;
            set {
                if (pHD2ServerUrl != value) {
                    pHD2ServerUrl = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int pHD2ServerPort;

        [DataMember]
        public int PHD2ServerPort {
            get => pHD2ServerPort;
            set {
                if (pHD2ServerPort != value) {
                    pHD2ServerPort = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int pHD2LargeHistorySize;

        [DataMember]
        public int PHD2HistorySize {
            get => pHD2LargeHistorySize;
            set {
                if (pHD2LargeHistorySize != value) {
                    pHD2LargeHistorySize = value;
                    RaisePropertyChanged();
                }
            }
        }

        private string phd2Path = string.Empty;

        [DataMember]
        public string PHD2Path {
            get => phd2Path;
            set {
                if (phd2Path != value) {
                    phd2Path = value;
                    RaisePropertyChanged();
                }
            }
        }

        private GuiderScale pHD2GuiderScale;

        [DataMember]
        public GuiderScale PHD2GuiderScale {
            get => pHD2GuiderScale;
            set {
                if (pHD2GuiderScale != value) {
                    pHD2GuiderScale = value;
                    RaisePropertyChanged();
                }
            }
        }

        private double settleArcsec;

        [DataMember]
        public double SettleArcsec {
            get => settleArcsec;

            set {
                if (settleArcsec != value) {
                    settleArcsec = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int settleTimeout;

        [DataMember]
        public int SettleTimeout {
            get => settleTimeout;

            set {
                if (settleTimeout != value) {
                    settleTimeout = value;
                    RaisePropertyChanged();
                }
            }
        }

        private string guiderName = string.Empty;

        [DataMember]
        public string GuiderName {
            get => guiderName;
            set {
                if (guiderName != value) {
                    guiderName = value;
                    RaisePropertyChanged();
                }
            }
        }

        private bool autoRetryStartGuiding;

        [DataMember]
        public bool AutoRetryStartGuiding {
            get => autoRetryStartGuiding;
            set {
                if (autoRetryStartGuiding == value) return;
                autoRetryStartGuiding = value;
                RaisePropertyChanged();
            }
        }

        private int autoRetryStartGuidingTimeoutSeconds;

        [DataMember]
        public int AutoRetryStartGuidingTimeoutSeconds {
            get => autoRetryStartGuidingTimeoutSeconds;
            set {
                if (autoRetryStartGuidingTimeoutSeconds == value) return;
                autoRetryStartGuidingTimeoutSeconds = value;
                RaisePropertyChanged();
            }
        }

        private double maxY;

        [DataMember]
        public double MaxY {
            get => maxY;
            set {
                if (maxY != value) {
                    maxY = value;
                    RaisePropertyChanged();
                }
            }
        }

        private bool metaGuideUseIpAddressAny;

        [DataMember]
        public bool MetaGuideUseIpAddressAny {
            get => metaGuideUseIpAddressAny;
            set {
                if (metaGuideUseIpAddressAny != value) {
                    metaGuideUseIpAddressAny = value;
                    RaisePropertyChanged();
                }
            }

        }

        private int metaGuidePort;

        [DataMember]
        public int MetaGuidePort {
            get => metaGuidePort;
            set {
                if (metaGuidePort != value) {
                    metaGuidePort = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int mgenFocalLength;

        [DataMember]
        public int MGENFocalLength {
            get => mgenFocalLength;
            set {
                if (mgenFocalLength != value) {
                    mgenFocalLength = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int mgenPixelMargin;

        [DataMember]
        public int MGENPixelMargin {
            get => mgenPixelMargin;
            set {
                if (mgenPixelMargin != value) {
                    mgenPixelMargin = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int metaGuideMinIntensity;

        [DataMember]
        public int MetaGuideMinIntensity {
            get => metaGuideMinIntensity;
            set {
                if (metaGuideMinIntensity != value) {
                    metaGuideMinIntensity = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int metaGuideDitherSettleSeconds;

        [DataMember]
        public int MetaGuideDitherSettleSeconds {
            get => metaGuideDitherSettleSeconds;
            set {
                if (metaGuideDitherSettleSeconds != value) {
                    metaGuideDitherSettleSeconds = value;
                    RaisePropertyChanged();
                }
            }
        }

        private bool metaGuideLockWhenGuiding;

        [DataMember]
        public bool MetaGuideLockWhenGuiding {
            get => metaGuideLockWhenGuiding;
            set {
                if (metaGuideLockWhenGuiding != value) {
                    metaGuideLockWhenGuiding = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int phd2ROIPct;

        [DataMember]
        public int PHD2ROIPct {
            get => phd2ROIPct;
            set {
                if (phd2ROIPct != value) {
                    phd2ROIPct = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int? phd2ProfileId;

        [DataMember]
        public int? PHD2ProfileId {
            get => phd2ProfileId;
            set {
                if (phd2ProfileId != value) {
                    phd2ProfileId = value;
                    RaisePropertyChanged();
                }
            }
        }

        #region SkyGuard settings
        string skyGuardServerUrl = string.Empty;
        int skyGuardServerPort;
        string skyGuardPath = string.Empty;
        int skyGuardCallbackPort;
        bool skyGuardTimeLapsChecked;
        double skyGuardValueMaxGuiding;
        double skyGuardTimeLapsGuiding;
        bool skyGuardTimeLapsDitherChecked;
        double skyGuardValueMaxDithering;
        double skyGuardTimeLapsDithering;
        double skyGuardTimeOutGuiding;

        /// <summary>
        /// Property allowing to set the endpoint URL for SkyGuard software
        /// </summary>
        [DataMember(Name = "SkyGuardServerUrl")]
        public string SkyGuardServerHost {
            get => skyGuardServerUrl;
            set {
                if (skyGuardServerUrl != value) {
                    skyGuardServerUrl = value;
                    RaisePropertyChanged();
                }
            }
        }

        /// <summary>
        /// Property to set endpoint URL port for SkyGuard software
        /// </summary>
        [DataMember]
        public int SkyGuardServerPort {
            get => skyGuardServerPort;
            set {
                if (skyGuardServerPort != value) {
                    skyGuardServerPort = value;
                    RaisePropertyChanged();
                }
            }
        }

        /// <summary>
        /// Property allowing to set SkyGuard.exe file path
        /// </summary>
        [DataMember]
        public string SkyGuardPath {
            get => skyGuardPath;
            set {
                if (skyGuardPath != value) {
                    skyGuardPath = value;
                    RaisePropertyChanged();
                }
            }
        }

        /// <summary>
        /// Property to set callback port
        /// </summary>
        [DataMember]
        public int SkyGuardCallbackPort {
            get => skyGuardCallbackPort;
            set {
                if (skyGuardCallbackPort != value) {
                    skyGuardCallbackPort = value;
                    RaisePropertyChanged();
                }
            }
        }

        /// <summary>
        /// Property to set callback port
        /// </summary>
        [DataMember]
        public bool SkyGuardTimeLapsChecked {
            get => skyGuardTimeLapsChecked;
            set {
                if (skyGuardTimeLapsChecked != value) {
                    skyGuardTimeLapsChecked = value;
                    RaisePropertyChanged();
                }
            }
        }

        [DataMember]
        public double SkyGuardValueMaxGuiding {
            get => skyGuardValueMaxGuiding;
            set {
                if (skyGuardValueMaxGuiding != value) {
                    skyGuardValueMaxGuiding = value;
                    RaisePropertyChanged();
                }
            }
        }

        [DataMember]
        public double SkyGuardTimeLapsGuiding {
            get => skyGuardTimeLapsGuiding;
            set {
                if (skyGuardTimeLapsGuiding != value) {
                    skyGuardTimeLapsGuiding = value;
                    RaisePropertyChanged();
                }
            }
        }

        [DataMember]
        public bool SkyGuardTimeLapsDitherChecked {
            get => skyGuardTimeLapsDitherChecked;
            set {
                if (skyGuardTimeLapsDitherChecked != value) {
                    skyGuardTimeLapsDitherChecked = value;
                    RaisePropertyChanged();
                }
            }
        }

        [DataMember]
        public double SkyGuardValueMaxDithering {
            get => skyGuardValueMaxDithering;
            set {
                if (skyGuardValueMaxDithering != value) {
                    skyGuardValueMaxDithering = value;
                    RaisePropertyChanged();
                }
            }
        }

        [DataMember]
        public double SkyGuardTimeLapsDithering {
            get => skyGuardTimeLapsDithering;
            set {
                if (skyGuardTimeLapsDithering != value) {
                    skyGuardTimeLapsDithering = value;
                    RaisePropertyChanged();
                }
            }
        }

        [DataMember]
        public double SkyGuardTimeOutGuiding {
            get => skyGuardTimeOutGuiding;
            set {
                if (skyGuardTimeOutGuiding != value) {
                    skyGuardTimeOutGuiding = value;
                    RaisePropertyChanged();
                }
            }
        }
        #endregion


        private string guideChartRightAscensionColor = string.Empty;
        [DataMember]
        public string GuideChartRightAscensionColor {
            get => guideChartRightAscensionColor;
            set {
                if (guideChartRightAscensionColor != value) {
                    guideChartRightAscensionColor = value;
                    RaisePropertyChanged();
                }
            }
        }

        private string guideChartDeclinationColor = string.Empty;
        [DataMember]
        public string GuideChartDeclinationColor {
            get => guideChartDeclinationColor;
            set {
                if (guideChartDeclinationColor != value) {
                    guideChartDeclinationColor = value;
                    RaisePropertyChanged();
                }
            }
        }

        private bool guideChartShowCorrections;
        [DataMember]
        public bool GuideChartShowCorrections {
            get => guideChartShowCorrections;
            set {
                if (guideChartShowCorrections != value) {
                    guideChartShowCorrections = value;
                    RaisePropertyChanged();
                }
            }

        }

        // §63.5 guider-engine config (pushed to the guider daemon on connect).

        private int guideFocalLength;
        [DataMember]
        public int GuideFocalLength {
            get => guideFocalLength;
            set {
                if (guideFocalLength != value) {
                    guideFocalLength = value;
                    RaisePropertyChanged();
                }
            }
        }

        private double guidePixelSize;
        [DataMember]
        public double GuidePixelSize {
            get => guidePixelSize;
            set {
                if (guidePixelSize != value) {
                    guidePixelSize = value;
                    RaisePropertyChanged();
                }
            }
        }

        private double raAggressiveness;
        [DataMember]
        public double RAAggressiveness {
            get => raAggressiveness;
            set {
                if (raAggressiveness != value) {
                    raAggressiveness = value;
                    RaisePropertyChanged();
                }
            }
        }

        private double decAggressiveness;
        [DataMember]
        public double DecAggressiveness {
            get => decAggressiveness;
            set {
                if (decAggressiveness != value) {
                    decAggressiveness = value;
                    RaisePropertyChanged();
                }
            }
        }

        private double minimumMove;
        [DataMember]
        public double MinimumMove {
            get => minimumMove;
            set {
                if (minimumMove != value) {
                    minimumMove = value;
                    RaisePropertyChanged();
                }
            }
        }

        private double decMinimumMove;
        [DataMember]
        public double DecMinimumMove {
            get => decMinimumMove;
            set {
                if (decMinimumMove != value) {
                    decMinimumMove = value;
                    RaisePropertyChanged();
                }
            }
        }

        private string decGuideMode = "auto";
        [DataMember]
        public string DecGuideMode {
            get => decGuideMode;
            set {
                if (decGuideMode != value) {
                    decGuideMode = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int guideExposureMs;
        [DataMember]
        public int GuideExposureMs {
            get => guideExposureMs;
            set {
                if (guideExposureMs != value) {
                    guideExposureMs = value;
                    RaisePropertyChanged();
                }
            }
        }

        /// <summary>The guider's own default (95%) runs a ZWO ASI290MM at gain 570 of 600, where read
        /// noise buries every star; half of the range suits the usual guide cameras.</summary>
        public const int DefaultGuideCameraGain = 50;

        private int guideCameraGain = DefaultGuideCameraGain;
        [DataMember]
        public int GuideCameraGain {
            get => guideCameraGain;
            set {
                if (guideCameraGain != value) {
                    guideCameraGain = value;
                    RaisePropertyChanged();
                }
            }
        }

        // §63.17 guider equipment selection (pushed inside the §63.5 disconnected window; "" / 0 = unset).

        private string guiderCamera = string.Empty;
        [DataMember]
        public string GuiderCamera {
            get => guiderCamera;
            set {
                if (guiderCamera != value) {
                    guiderCamera = value;
                    RaisePropertyChanged();
                }
            }
        }

        private string guiderCameraId = string.Empty;
        [DataMember]
        public string GuiderCameraId {
            get => guiderCameraId;
            set {
                if (guiderCameraId != value) {
                    guiderCameraId = value;
                    RaisePropertyChanged();
                }
            }
        }

        private string guiderCameraAlpacaUniqueId = string.Empty;
        [DataMember]
        public string GuiderCameraAlpacaUniqueId {
            get => guiderCameraAlpacaUniqueId;
            set {
                if (guiderCameraAlpacaUniqueId != value) {
                    guiderCameraAlpacaUniqueId = value;
                    RaisePropertyChanged();
                }
            }
        }

        private string guiderMount = string.Empty;
        [DataMember]
        public string GuiderMount {
            get => guiderMount;
            set {
                if (guiderMount != value) {
                    guiderMount = value;
                    RaisePropertyChanged();
                }
            }
        }

        private string guiderAuxMount = string.Empty;
        [DataMember]
        public string GuiderAuxMount {
            get => guiderAuxMount;
            set {
                if (guiderAuxMount != value) {
                    guiderAuxMount = value;
                    RaisePropertyChanged();
                }
            }
        }

        private string guiderRotator = string.Empty;
        [DataMember]
        public string GuiderRotator {
            get => guiderRotator;
            set {
                if (guiderRotator != value) {
                    guiderRotator = value;
                    RaisePropertyChanged();
                }
            }
        }

        /// <summary>§63.19 guide-train tokens. Only an off-axis guider turns with the imaging rotator.</summary>
        public const string GuideScopeSetupType = "guide_scope";
        public const string OagSetupType = "oag";

        /// <summary>Write-boundary normalization shared by the profile endpoint and the store hydrator:
        /// only the two enum tokens pass (case/whitespace-insensitive); anything else is the guide-scope
        /// default, matching the client's read-side coercion.</summary>
        public static string NormalizeSetupType(string? setupType) =>
            string.Equals(setupType?.Trim(), OagSetupType, StringComparison.OrdinalIgnoreCase) ? OagSetupType : GuideScopeSetupType;

        /// <summary>True when the guide camera rides behind the imaging rotator (off-axis guider), i.e. the
        /// only train where PHD2's rotator-angle calibration compensation is correct. A separate guide
        /// scope never turns with the CAA, so handing PHD2 that rotator makes it rotate a perfectly good
        /// calibration (night of 2026-10-16: a 49° Center-and-Rotate turned every dither into a spiral).</summary>
        public static bool UsesGuideCameraRotator(string? setupType) =>
            NormalizeSetupType(setupType) == OagSetupType;

        private string guiderSetupType = GuideScopeSetupType;
        [DataMember]
        public string GuiderSetupType {
            get => guiderSetupType;
            set {
                var normalized = NormalizeSetupType(value);
                if (guiderSetupType != normalized) {
                    guiderSetupType = normalized;
                    RaisePropertyChanged();
                }
            }
        }

        private string guiderAlpacaHost = string.Empty;
        [DataMember]
        public string GuiderAlpacaHost {
            get => guiderAlpacaHost;
            set {
                if (guiderAlpacaHost != value) {
                    guiderAlpacaHost = value;
                    RaisePropertyChanged();
                }
            }
        }

        private int guiderAlpacaPort;
        [DataMember]
        public int GuiderAlpacaPort {
            get => guiderAlpacaPort;
            set {
                if (guiderAlpacaPort != value) {
                    guiderAlpacaPort = value;
                    RaisePropertyChanged();
                }
            }
        }
    }
}
