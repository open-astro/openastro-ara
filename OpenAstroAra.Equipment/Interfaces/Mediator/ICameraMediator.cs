#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Equipment.Equipment.MyCamera;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Image.Interfaces;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Equipment.Interfaces.Mediator {

    public interface ICameraMediator : IDeviceMediator<object, ICameraConsumer, CameraInfo> {

        Task Capture(CaptureSequence sequence, CancellationToken token,
            IProgress<ApplicationStatus> progress);

        IAsyncEnumerable<IExposureData> LiveView(CancellationToken token);

        IAsyncEnumerable<IExposureData> LiveView(CaptureSequence sequence, CancellationToken token);

        Task<IExposureData> Download(CancellationToken token);

        void AbortExposure();

        /// <summary>Sets the camera's readout mode for every frame from now on. Waits for a running exposure.
        /// Throws when the camera is not connected, has no such mode, or does not take it.</summary>
        Task SetReadoutMode(short mode, CancellationToken ct);

        void SetBinning(short x, short y);

        /// <summary>Switches the camera's own dew heater (<see cref="CameraInfo.HasDewHeater"/>) fully on or off.
        /// Throws when there is none, or when it does not take the write.</summary>
        Task SetDewHeater(bool onOff, CancellationToken ct);

        bool AtTargetTemp { get; }

        double TargetTemp { get; }

        Task<bool> CoolCamera(double temperature, TimeSpan duration, IProgress<ApplicationStatus> progress, CancellationToken ct);

        /// <summary>Writes the cooler target and switches the cooler on, without waiting for the
        /// sensor. False when the camera can't take it.</summary>
        Task<bool> StartCooling(double temperature, CancellationToken ct);

        Task<bool> WarmCamera(TimeSpan duration, IProgress<ApplicationStatus> progress, CancellationToken ct);

        void RegisterCaptureBlock(ICameraConsumer cameraConsumer);

        void ReleaseCaptureBlock(ICameraConsumer cameraConsumer);

        bool IsFreeToCapture(ICameraConsumer cameraConsumer);

        void RegisterCaptureBlock(object cameraConsumer);

        void ReleaseCaptureBlock(object cameraConsumer);

        bool IsFreeToCapture(object cameraConsumer);

        void SetSubSambleRectangle(ObservableRectangle observableRectangle);

        event Func<object, EventArgs, Task> DownloadTimeout;
    }
}