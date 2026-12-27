<?xml version="1.0" encoding="utf-8"?>
<Profile xmlns:i="http://www.w3.org/2001/XMLSchema-instance" xmlns="http://schemas.datacontract.org/2004/07/OpenAstroAra.Profile">
  <AlpacaSettings i:type="AlpacaSettings">
    <DiscoveryDuration>2</DiscoveryDuration>
    <DiscoveryPort>32227</DiscoveryPort>
    <NumberOfPolls>1</NumberOfPolls>
    <PollInterval>100</PollInterval>
    <ResolveDnsName>false</ResolveDnsName>
    <UseHttps>false</UseHttps>
    <UseIPv4>true</UseIPv4>
    <UseIPv6>false</UseIPv6>
  </AlpacaSettings>
  <ApplicationSettings i:type="ApplicationSettings">
    <Culture></Culture>
    <DevicePollingInterval>2</DevicePollingInterval>
    <LogLevel>INFO</LogLevel>
    <PageSize>50</PageSize>
    <SelectedPluggableBehaviors xmlns:d3p1="http://schemas.datacontract.org/2004/07/System.Collections.Generic" />
    <SkyAtlasImageRepository>old SkyAtlasImageRepository</SkyAtlasImageRepository>
    <SkySurveyCacheDirectory>old SkySurveyCacheDirectory</SkySurveyCacheDirectory>
  </ApplicationSettings>
  <AstrometrySettings i:type="AstrometrySettings">
    <Elevation>0</Elevation>
    <HorizonFilePath>old HorizonFilePath</HorizonFilePath>
    <Latitude>12.5</Latitude>
    <Longitude>-45.25</Longitude>
    <Observatory>old Observatory</Observatory>
    <Observer>old Observer</Observer>
    <Site>old Site</Site>
  </AstrometrySettings>
  <CameraSettings i:type="CameraSettings">
    <ASCOMAllowUnevenPixelDimension>true</ASCOMAllowUnevenPixelDimension>
    <ASCOMCreate32BitData>false</ASCOMCreate32BitData>
    <AtikExposureSpeed>0</AtikExposureSpeed>
    <AtikGainPreset>0</AtikGainPreset>
    <AtikWindowHeaterPowerLevel>0</AtikWindowHeaterPowerLevel>
    <BadPixelCorrection>true</BadPixelCorrection>
    <BadPixelCorrectionThreshold>60</BadPixelCorrectionThreshold>
    <BayerPattern>Auto</BayerPattern>
    <BinAverageEnabled>false</BinAverageEnabled>
    <BinningX i:nil="true" />
    <BinningY i:nil="true" />
    <BitDepth>16</BitDepth>
    <BitScaling>true</BitScaling>
    <BulbMode>NATIVE</BulbMode>
    <CoolingDuration>0</CoolingDuration>
    <DewHeaterOn>false</DewHeaterOn>
    <FLIEnableFloodFlush>false</FLIEnableFloodFlush>
    <FLIEnableSnapshotFloodFlush>false</FLIEnableSnapshotFloodFlush>
    <FLIFloodBin xmlns:d3p1="http://schemas.datacontract.org/2004/07/OpenAstroAra.Core.Model.Equipment">
      <d3p1:_x>1</d3p1:_x>
      <d3p1:_y>1</d3p1:_y>
    </FLIFloodBin>
    <FLIFloodDuration>1</FLIFloodDuration>
    <FLIFlushCount>2</FLIFlushCount>
    <FileCameraAlwaysListen>false</FileCameraAlwaysListen>
    <FileCameraDownloadDelay>0</FileCameraDownloadDelay>
    <FileCameraExtension>old FileCameraExtension</FileCameraExtension>
    <FileCameraFolder>old FileCameraFolder</FileCameraFolder>
    <FileCameraIsBayered>false</FileCameraIsBayered>
    <FileCameraUseBulbMode>false</FileCameraUseBulbMode>
    <Gain i:nil="true" />
    <GenericCameraDewHeaterStrength>10</GenericCameraDewHeaterStrength>
    <GenericCameraFanSpeed>70</GenericCameraFanSpeed>
    <Id>old Id</Id>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
    <MaxFlatExposureTime>20</MaxFlatExposureTime>
    <MinFlatExposureTime>0.2</MinFlatExposureTime>
    <MirrorLockupDelay>0</MirrorLockupDelay>
    <Offset i:nil="true" />
    <PixelSize>3.8</PixelSize>
    <QhyIncludeOverscan>false</QhyIncludeOverscan>
    <ReadoutMode i:nil="true" />
    <ReadoutModeForNormalImages i:nil="true" />
    <ReadoutModeForSnapImages i:nil="true" />
    <SBIGUseExternalCcdTracker>false</SBIGUseExternalCcdTracker>
    <SerialPort>old SerialPort</SerialPort>
    <Temperature i:nil="true" />
    <Timeout>60</Timeout>
    <TouptekAlikeDewHeaterStrength>-1</TouptekAlikeDewHeaterStrength>
    <TouptekAlikeHighFullwell>false</TouptekAlikeHighFullwell>
    <TouptekAlikeLEDLights>true</TouptekAlikeLEDLights>
    <TouptekAlikeUltraMode>true</TouptekAlikeUltraMode>
    <TrackingCameraASCOMServerEnabled>false</TrackingCameraASCOMServerEnabled>
    <TrackingCameraASCOMServerLoggingEnabled>false</TrackingCameraASCOMServerLoggingEnabled>
    <TrackingCameraASCOMServerPipeName>old TrackingCameraASCOMServerPipeName</TrackingCameraASCOMServerPipeName>
    <USBLimit i:nil="true" />
    <WarmingDuration>0</WarmingDuration>
    <ZwoAsiMonoBinMode>false</ZwoAsiMonoBinMode>
  </CameraSettings>
  <Description>Written before the sections went</Description>
  <DockPanelSettings i:type="DockPanelSettings">
    <CameraInfoOnly>false</CameraInfoOnly>
    <FilterWheelInfoOnly>false</FilterWheelInfoOnly>
    <FlatDeviceInfoOnly>false</FlatDeviceInfoOnly>
    <FocuserInfoOnly>false</FocuserInfoOnly>
    <IsLocked>false</IsLocked>
    <RotatorInfoOnly>false</RotatorInfoOnly>
    <ShowImagingHistogram>true</ShowImagingHistogram>
    <SwitchInfoOnly>false</SwitchInfoOnly>
  </DockPanelSettings>
  <DomeSettings i:type="DomeSettings">
    <AzimuthTolerance_degrees>2</AzimuthTolerance_degrees>
    <CloseOnUnsafe>false</CloseOnUnsafe>
    <DecOffsetHorizontal_mm>0</DecOffsetHorizontal_mm>
    <DomeRadius_mm>0</DomeRadius_mm>
    <DomeSyncTimeoutSeconds>120</DomeSyncTimeoutSeconds>
    <FindHomeBeforePark>false</FindHomeBeforePark>
    <GemAxis_mm>0</GemAxis_mm>
    <Id>old Id</Id>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
    <LateralAxis_mm>0</LateralAxis_mm>
    <MountType>EQUATORIAL</MountType>
    <ParkDomeBeforeShutterMove>false</ParkDomeBeforeShutterMove>
    <ParkMountBeforeShutterMove>false</ParkMountBeforeShutterMove>
    <RefuseUnparkWithoutShutterOpen>false</RefuseUnparkWithoutShutterOpen>
    <RefuseUnsafeShutterMove>false</RefuseUnsafeShutterMove>
    <RefuseUnsafeShutterOpenSansSafetyDevice>false</RefuseUnsafeShutterOpenSansSafetyDevice>
    <RotateDegrees>10</RotateDegrees>
    <ScopePositionEastWest_mm>0</ScopePositionEastWest_mm>
    <ScopePositionNorthSouth_mm>0</ScopePositionNorthSouth_mm>
    <ScopePositionUpDown_mm>0</ScopePositionUpDown_mm>
    <SettleTimeSeconds>1</SettleTimeSeconds>
    <SyncSlewDomeWhenMountSlews>false</SyncSlewDomeWhenMountSlews>
    <SynchronizeDuringMountSlew>false</SynchronizeDuringMountSlew>
  </DomeSettings>
  <FilterWheelSettings i:type="FilterWheelSettings">
    <DisableGuidingOnFilterChange>false</DisableGuidingOnFilterChange>
    <FilterWheelFilters xmlns:d3p1="http://schemas.datacontract.org/2004/07/OpenAstroAra.Core.Model.Equipment">
      <d3p1:FilterInfo>
        <d3p1:FlatWizardFilterSettings>
          <d3p1:Binning>
            <d3p1:_x>1</d3p1:_x>
            <d3p1:_y>1</d3p1:_y>
          </d3p1:Binning>
          <d3p1:FlatWizardMode>DYNAMICEXPOSURE</d3p1:FlatWizardMode>
          <d3p1:Gain>-1</d3p1:Gain>
          <d3p1:HistogramMeanTarget>0.5</d3p1:HistogramMeanTarget>
          <d3p1:HistogramTolerance>0.1</d3p1:HistogramTolerance>
          <d3p1:MaxAbsoluteFlatDeviceBrightness>32767</d3p1:MaxAbsoluteFlatDeviceBrightness>
          <d3p1:MaxFlatExposureTime>30</d3p1:MaxFlatExposureTime>
          <d3p1:MinAbsoluteFlatDeviceBrightness>0</d3p1:MinAbsoluteFlatDeviceBrightness>
          <d3p1:MinFlatExposureTime>0.01</d3p1:MinFlatExposureTime>
          <d3p1:Offset>-1</d3p1:Offset>
        </d3p1:FlatWizardFilterSettings>
        <d3p1:_autoFocusBinning>
          <d3p1:_x>1</d3p1:_x>
          <d3p1:_y>1</d3p1:_y>
        </d3p1:_autoFocusBinning>
        <d3p1:_autoFocusExposureTime>-1</d3p1:_autoFocusExposureTime>
        <d3p1:_autoFocusFilter>false</d3p1:_autoFocusFilter>
        <d3p1:_autoFocusGain>-1</d3p1:_autoFocusGain>
        <d3p1:_autoFocusOffset>-1</d3p1:_autoFocusOffset>
        <d3p1:_focusOffset>7</d3p1:_focusOffset>
        <d3p1:_name>Ha</d3p1:_name>
        <d3p1:_position>0</d3p1:_position>
      </d3p1:FilterInfo>
    </FilterWheelFilters>
    <Id>old Id</Id>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
    <Unidirectional>false</Unidirectional>
  </FilterWheelSettings>
  <FlatDeviceSettings i:type="FlatDeviceSettings">
    <FilterSettings xmlns:d3p1="http://schemas.microsoft.com/2003/10/Serialization/Arrays" />
    <Id>old Id</Id>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
    <Name>old Name</Name>
    <PortName>old PortName</PortName>
    <SettleTime>0</SettleTime>
    <TrainedFlatExposureSettings>
      <TrainedFlatExposureSetting>
        <Binning xmlns:d5p1="http://schemas.datacontract.org/2004/07/OpenAstroAra.Core.Model.Equipment">
          <d5p1:_x>1</d5p1:_x>
          <d5p1:_y>1</d5p1:_y>
        </Binning>
        <Brightness>50</Brightness>
        <Filter>0</Filter>
        <Gain>100</Gain>
        <Offset>10</Offset>
        <Time>1.5</Time>
      </TrainedFlatExposureSetting>
    </TrainedFlatExposureSettings>
  </FlatDeviceSettings>
  <FlatWizardSettings i:type="FlatWizardSettings">
    <AltitudeSite>EAST</AltitudeSite>
    <DarkFlatCount>0</DarkFlatCount>
    <FlatCount>10</FlatCount>
    <FlatWizardMode>DYNAMICEXPOSURE</FlatWizardMode>
    <HistogramMeanTarget>0.5</HistogramMeanTarget>
    <HistogramTolerance>0.1</HistogramTolerance>
    <OpenForDarkFlats>false</OpenForDarkFlats>
    <OpenWhenDone>true</OpenWhenDone>
  </FlatWizardSettings>
  <FocuserSettings i:type="FocuserSettings">
    <AutoFocusBinning>1</AutoFocusBinning>
    <AutoFocusCurveFitting>HYPERBOLIC</AutoFocusCurveFitting>
    <AutoFocusDisableGuiding>false</AutoFocusDisableGuiding>
    <AutoFocusExposureTime>4</AutoFocusExposureTime>
    <AutoFocusInitialOffsetSteps>4</AutoFocusInitialOffsetSteps>
    <AutoFocusInnerCropRatio>1</AutoFocusInnerCropRatio>
    <AutoFocusMethod>STARHFR</AutoFocusMethod>
    <AutoFocusNumberOfFramesPerPoint>1</AutoFocusNumberOfFramesPerPoint>
    <AutoFocusOuterCropRatio>1</AutoFocusOuterCropRatio>
    <AutoFocusStepSize>37</AutoFocusStepSize>
    <AutoFocusTimeoutSeconds>600</AutoFocusTimeoutSeconds>
    <AutoFocusTotalNumberOfAttempts>1</AutoFocusTotalNumberOfAttempts>
    <AutoFocusUseBrightestStars>0</AutoFocusUseBrightestStars>
    <BacklashCompensationModel>OVERSHOOT</BacklashCompensationModel>
    <BacklashIn>0</BacklashIn>
    <BacklashOut>0</BacklashOut>
    <ContrastDetectionMethod>Statistics</ContrastDetectionMethod>
    <FocuserSettleTime>0</FocuserSettleTime>
    <Id>old Id</Id>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
    <RSquaredThreshold>0.7</RSquaredThreshold>
    <UseFilterWheelOffsets>false</UseFilterWheelOffsets>
  </FocuserSettings>
  <FramingAssistantSettings i:type="FramingAssistantSettings">
    <AnnotateConstellationBoundaries>false</AnnotateConstellationBoundaries>
    <AnnotateConstellations>false</AnnotateConstellations>
    <AnnotateDSO>true</AnnotateDSO>
    <AnnotateGrid>true</AnnotateGrid>
    <CameraHeight>3500</CameraHeight>
    <CameraWidth>4500</CameraWidth>
    <FieldOfView>3</FieldOfView>
    <LastRotationAngle>0</LastRotationAngle>
    <LastSelectedImageSource>HIPS2FITS</LastSelectedImageSource>
    <Opacity>0.2</Opacity>
    <SaveImageInOfflineCache>false</SaveImageInOfflineCache>
  </FramingAssistantSettings>
  <GnssSettings i:type="GnssSettings">
    <GnssSource>NmeaSerial</GnssSource>
    <GpsdHost>old GpsdHost</GpsdHost>
    <GpsdPort>2947</GpsdPort>
  </GnssSettings>
  <GuiderSettings i:type="GuiderSettings">
    <AutoRetryStartGuiding>false</AutoRetryStartGuiding>
    <AutoRetryStartGuidingTimeoutSeconds>300</AutoRetryStartGuidingTimeoutSeconds>
    <DecAggressiveness>1</DecAggressiveness>
    <DecGuideMode>old DecGuideMode</DecGuideMode>
    <DecMinimumMove>0</DecMinimumMove>
    <DitherMainPx>5</DitherMainPx>
    <DitherRAOnly>false</DitherRAOnly>
    <GuideCameraGain>50</GuideCameraGain>
    <GuideChartDeclinationColor>old GuideChartDeclinationColor</GuideChartDeclinationColor>
    <GuideChartRightAscensionColor>old GuideChartRightAscensionColor</GuideChartRightAscensionColor>
    <GuideChartShowCorrections>true</GuideChartShowCorrections>
    <GuideExposureMs>0</GuideExposureMs>
    <GuideFocalLength>0</GuideFocalLength>
    <GuidePixelSize>0</GuidePixelSize>
    <GuiderAlpacaHost>old GuiderAlpacaHost</GuiderAlpacaHost>
    <GuiderAlpacaPort>0</GuiderAlpacaPort>
    <GuiderAuxMount>old GuiderAuxMount</GuiderAuxMount>
    <GuiderCamera>old GuiderCamera</GuiderCamera>
    <GuiderCameraAlpacaUniqueId>old GuiderCameraAlpacaUniqueId</GuiderCameraAlpacaUniqueId>
    <GuiderCameraId>old GuiderCameraId</GuiderCameraId>
    <GuiderMount>old GuiderMount</GuiderMount>
    <GuiderName>old GuiderName</GuiderName>
    <GuiderRotator>old GuiderRotator</GuiderRotator>
    <GuiderSetupType>guide_scope</GuiderSetupType>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
    <MGENFocalLength>1000</MGENFocalLength>
    <MGENPixelMargin>10</MGENPixelMargin>
    <MaxY>4</MaxY>
    <MetaGuideDitherSettleSeconds>30</MetaGuideDitherSettleSeconds>
    <MetaGuideLockWhenGuiding>false</MetaGuideLockWhenGuiding>
    <MetaGuideMinIntensity>100</MetaGuideMinIntensity>
    <MetaGuidePort>1277</MetaGuidePort>
    <MetaGuideUseIpAddressAny>false</MetaGuideUseIpAddressAny>
    <MinimumMove>0.15</MinimumMove>
    <PHD2GuiderScale>PIXELS</PHD2GuiderScale>
    <PHD2HistorySize>100</PHD2HistorySize>
    <PHD2InstanceNumber>1</PHD2InstanceNumber>
    <PHD2Path>old PHD2Path</PHD2Path>
    <PHD2ProfileId i:nil="true" />
    <PHD2ROIPct>100</PHD2ROIPct>
    <PHD2ServerPort>4400</PHD2ServerPort>
    <PHD2ServerUrl>old PHD2ServerHost</PHD2ServerUrl>
    <RAAggressiveness>0.7</RAAggressiveness>
    <SettleArcsec>1.5</SettleArcsec>
    <SettleTime>10</SettleTime>
    <SettleTimeout>60</SettleTimeout>
    <SkyGuardCallbackPort>8000</SkyGuardCallbackPort>
    <SkyGuardPath>old SkyGuardPath</SkyGuardPath>
    <SkyGuardServerPort>18700</SkyGuardServerPort>
    <SkyGuardServerUrl>old SkyGuardServerHost</SkyGuardServerUrl>
    <SkyGuardTimeLapsChecked>false</SkyGuardTimeLapsChecked>
    <SkyGuardTimeLapsDitherChecked>false</SkyGuardTimeLapsDitherChecked>
    <SkyGuardTimeLapsDithering>60</SkyGuardTimeLapsDithering>
    <SkyGuardTimeLapsGuiding>60</SkyGuardTimeLapsGuiding>
    <SkyGuardTimeOutGuiding>5</SkyGuardTimeOutGuiding>
    <SkyGuardValueMaxDithering>1</SkyGuardValueMaxDithering>
    <SkyGuardValueMaxGuiding>1</SkyGuardValueMaxGuiding>
  </GuiderSettings>
  <Id>0f8fad5b-d9cb-469f-a165-70867728950e</Id>
  <ImageFileSettings i:type="ImageFileSettings">
    <FITSAddFzExtension>true</FITSAddFzExtension>
    <FITSCompressionType>NONE</FITSCompressionType>
    <FITSUseLegacyWriter>true</FITSUseLegacyWriter>
    <FilePath>old FilePath</FilePath>
    <FilePattern>old FilePattern</FilePattern>
    <FilePatternBIAS>old FilePatternBIAS</FilePatternBIAS>
    <FilePatternDARK>old FilePatternDARK</FilePatternDARK>
    <FilePatternFLAT>old FilePatternFLAT</FilePatternFLAT>
    <FileType>FITS</FileType>
    <TIFFCompressionType>NONE</TIFFCompressionType>
    <XISFByteShuffling>false</XISFByteShuffling>
    <XISFChecksumType>SHA256</XISFChecksumType>
    <XISFCompressionType>NONE</XISFCompressionType>
  </ImageFileSettings>
  <ImageHistorySettings i:type="ImageHistorySettings">
    <ImageHistoryLeftSelected>HFR</ImageHistoryLeftSelected>
    <ImageHistoryRightSelected>Stars</ImageHistoryRightSelected>
  </ImageHistorySettings>
  <ImageSettings i:type="ImageSettings">
    <AnnotateImage>false</AnnotateImage>
    <AnnotateUnlimitedStars>false</AnnotateUnlimitedStars>
    <AutoStretch>true</AutoStretch>
    <AutoStretchFactor>0.2</AutoStretchFactor>
    <BlackClipping>-2.8</BlackClipping>
    <DebayerImage>true</DebayerImage>
    <DebayeredHFR>true</DebayeredHFR>
    <DetectStars>true</DetectStars>
    <NoiseReduction>None</NoiseReduction>
    <SharpCapSensorAnalysisFolder>old SharpCapSensorAnalysisFolder</SharpCapSensorAnalysisFolder>
    <StarSensitivity>High</StarSensitivity>
    <UnlinkedStretch>true</UnlinkedStretch>
  </ImageSettings>
  <LastUsed>2026-01-02T03:04:05Z</LastUsed>
  <MeridianFlipSettings i:type="MeridianFlipSettings">
    <AutoFlip>true</AutoFlip>
    <AutoFocusAfterFlip>false</AutoFocusAfterFlip>
    <MaxMinutesAfterMeridian>10</MaxMinutesAfterMeridian>
    <MinutesAfterMeridian>5</MinutesAfterMeridian>
    <PauseTimeBeforeMeridian>0</PauseTimeBeforeMeridian>
    <Recenter>true</Recenter>
    <RotateImageAfterFlip>false</RotateImageAfterFlip>
    <SettleTime>30</SettleTime>
    <UseSideOfPier>true</UseSideOfPier>
  </MeridianFlipSettings>
  <Name>Old rig</Name>
  <PlanetariumSettings i:type="PlanetariumSettings">
    <C2AHost>old C2AHost</C2AHost>
    <C2APort>5876</C2APort>
    <CdCHost>old CdCHost</CdCHost>
    <CdCPort>3292</CdCPort>
    <HNSKYHost>old HNSKYHost</HNSKYHost>
    <HNSKYPort>7700</HNSKYPort>
    <PreferredPlanetarium>CDC</PreferredPlanetarium>
    <SkytechXHost>old SkytechXHost</SkytechXHost>
    <SkytechXPort>2055</SkytechXPort>
    <StellariumHost>old StellariumHost</StellariumHost>
    <StellariumPort>8090</StellariumPort>
    <TSXHost>old TSXHost</TSXHost>
    <TSXPort>3040</TSXPort>
    <TSXUseSelectedObject>false</TSXUseSelectedObject>
  </PlanetariumSettings>
  <PlateSolveSettings i:type="PlateSolveSettings">
    <ASTAPDatabaseLocation>old ASTAPDatabaseLocation</ASTAPDatabaseLocation>
    <ASTAPLocation>old ASTAPLocation</ASTAPLocation>
    <AspsLocation>old AspsLocation</AspsLocation>
    <AstrometryAPIKey>oldAstrometryAPIKey</AstrometryAPIKey>
    <AstrometryURL>http://nova.astrometry.net/</AstrometryURL>
    <Binning>1</Binning>
    <BlindFailoverEnabled>true</BlindFailoverEnabled>
    <BlindSolverType>ASTAP</BlindSolverType>
    <CygwinLocation>old CygwinLocation</CygwinLocation>
    <DownSampleFactor>0</DownSampleFactor>
    <ExposureTime>2</ExposureTime>
    <Filter xmlns:d3p1="http://schemas.datacontract.org/2004/07/OpenAstroAra.Core.Model.Equipment" i:nil="true" />
    <Gain>-1</Gain>
    <MaxObjects>500</MaxObjects>
    <NumberOfAttempts>10</NumberOfAttempts>
    <PS2Location>old PS2Location</PS2Location>
    <PS3Location>old PS3Location</PS3Location>
    <PinPointAllSkyApiHost>old PinPointAllSkyApiHost</PinPointAllSkyApiHost>
    <PinPointAllSkyApiKey>oldPinPointAllSkyApiKey</PinPointAllSkyApiKey>
    <PinPointCatalogRoot>old PinPointCatalogRoot</PinPointCatalogRoot>
    <PinPointCatalogType>ppGSCACT</PinPointCatalogType>
    <PinPointExpansion>40</PinPointExpansion>
    <PinPointMaxMagnitude>20</PinPointMaxMagnitude>
    <PlateSolverType>ASTAP</PlateSolverType>
    <ReattemptDelay>0</ReattemptDelay>
    <Regions>5000</Regions>
    <RotationTolerance>1</RotationTolerance>
    <SearchRadius>30</SearchRadius>
    <SlewToTarget>false</SlewToTarget>
    <SolveTimeoutSeconds>0</SolveTimeoutSeconds>
    <Sync>false</Sync>
    <TheSkyXHost>old TheSkyXHost</TheSkyXHost>
    <TheSkyXPort>3040</TheSkyXPort>
    <Threshold>1</Threshold>
  </PlateSolveSettings>
  <PluginSettings i:type="PluginSettings">
    <pluginStorage xmlns:d3p1="http://schemas.microsoft.com/2003/10/Serialization/Arrays">
      <d3p1:KeyValueOfguidArrayOfKeyValueOfstringanyTypeox8ieOcg>
        <d3p1:Key>7c9e6679-7425-40de-944b-e07fc1f90ae7</d3p1:Key>
        <d3p1:Value>
          <d3p1:KeyValueOfstringanyType>
            <d3p1:Key>Speed</d3p1:Key>
            <d3p1:Value xmlns:d7p1="http://www.w3.org/2001/XMLSchema" i:type="d7p1:int">4</d3p1:Value>
          </d3p1:KeyValueOfstringanyType>
          <d3p1:KeyValueOfstringanyType>
            <d3p1:Key>Label</d3p1:Key>
            <d3p1:Value xmlns:d7p1="http://www.w3.org/2001/XMLSchema" i:type="d7p1:string">x</d3p1:Value>
          </d3p1:KeyValueOfstringanyType>
        </d3p1:Value>
      </d3p1:KeyValueOfguidArrayOfKeyValueOfstringanyTypeox8ieOcg>
    </pluginStorage>
  </PluginSettings>
  <RotatorSettings i:type="RotatorSettings">
    <Id>old Id</Id>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
    <RangeStartMechanicalPosition>0</RangeStartMechanicalPosition>
    <RangeType>FULL</RangeType>
    <Reverse>true</Reverse>
    <Reverse2>false</Reverse2>
  </RotatorSettings>
  <SafetyMonitorSettings i:type="SafetyMonitorSettings">
    <Id>old Id</Id>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
  </SafetyMonitorSettings>
  <SequenceSettings i:type="SequenceSettings">
    <CloseDomeShutterAtSequenceEnd>true</CloseDomeShutterAtSequenceEnd>
    <CollapseSequencerTemplatesByDefault>false</CollapseSequencerTemplatesByDefault>
    <CoolCameraAtSequenceStart>false</CoolCameraAtSequenceStart>
    <DefaultSequenceFolder>old DefaultSequenceFolder</DefaultSequenceFolder>
    <DisableSimpleSequencer>false</DisableSimpleSequencer>
    <DoMeridianFlip>false</DoMeridianFlip>
    <OpenDomeShutterAtSequenceStart>false</OpenDomeShutterAtSequenceStart>
    <ParkDomeAtSequenceEnd>true</ParkDomeAtSequenceEnd>
    <ParkMountAtSequenceEnd>false</ParkMountAtSequenceEnd>
    <SequenceCompleteCommand>old SequenceCompleteCommand</SequenceCompleteCommand>
    <SequencerTargetsFolder>old SequencerTargetsFolder</SequencerTargetsFolder>
    <SequencerTemplatesFolder>old SequencerTemplatesFolder</SequencerTemplatesFolder>
    <StartupSequenceTemplate>old StartupSequenceTemplate</StartupSequenceTemplate>
    <TemplatePath>old TemplatePath</TemplatePath>
    <TimeSpanInTicks>0</TimeSpanInTicks>
    <UnparMountAtSequenceStart>true</UnparMountAtSequenceStart>
    <WarmCamAtSequenceEnd>false</WarmCamAtSequenceEnd>
  </SequenceSettings>
  <SnapShotControlSettings i:type="SnapShotControlSettings">
    <ExposureDuration>1</ExposureDuration>
    <Filter xmlns:d3p1="http://schemas.datacontract.org/2004/07/OpenAstroAra.Core.Model.Equipment" i:nil="true" />
    <Gain>-1</Gain>
    <LoopExposures>false</LoopExposures>
    <Save>false</Save>
  </SnapShotControlSettings>
  <SwitchSettings i:type="SwitchSettings">
    <Id>old Id</Id>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
  </SwitchSettings>
  <TelescopeSettings i:type="TelescopeSettings">
    <FocalLength>NaN</FocalLength>
    <FocalRatio>NaN</FocalRatio>
    <Id>old Id</Id>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
    <MountName>old MountName</MountName>
    <Name>old Name</Name>
    <NoSync>false</NoSync>
    <PrimaryReversed>false</PrimaryReversed>
    <SecondaryReversed>false</SecondaryReversed>
    <SettleTime>9</SettleTime>
    <SnapPortStart>old SnapPortStart</SnapPortStart>
    <SnapPortStop>old SnapPortStop</SnapPortStop>
    <TelescopeLocationSyncDirection>PROMPT</TelescopeLocationSyncDirection>
    <TimeSync>true</TimeSync>
  </TelescopeSettings>
  <WeatherDataSettings i:type="WeatherDataSettings">
    <Id>old Id</Id>
    <LastDeviceName>old LastDeviceName</LastDeviceName>
    <OpenWeatherMapAPIKey>old OpenWeatherMapAPIKey</OpenWeatherMapAPIKey>
    <TheWeatherCompanyAPIKey>old TheWeatherCompanyAPIKey</TheWeatherCompanyAPIKey>
    <WeatherUndergroundAPIKey>old WeatherUndergroundAPIKey</WeatherUndergroundAPIKey>
    <WeatherUndergroundStation>old WeatherUndergroundStation</WeatherUndergroundStation>
  </WeatherDataSettings>
</Profile>
