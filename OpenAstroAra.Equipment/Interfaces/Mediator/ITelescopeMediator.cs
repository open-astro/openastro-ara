#region "copyright"

/*
    Copyright � 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyTelescope;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Equipment.Interfaces.Mediator {

    public interface ITelescopeMediator : IDeviceMediator<object, ITelescopeConsumer, TelescopeInfo> {

        void MoveAxis(TelescopeAxes axis, double rate);

        void PulseGuide(GuideDirections direction, int duration);

        Task<bool> Sync(Coordinates coordinates);

        /// <summary>#1222 — <see cref="Sync(Coordinates)"/> observing the caller's token. Mediators that
        /// cannot cancel their sync keep the parameterless behaviour.</summary>
        Task<bool> Sync(Coordinates coordinates, System.Threading.CancellationToken token) => Sync(coordinates);

        /// <summary>#2139 — a GoTo for <paramref name="asker"/>: Move Admission checks it for that asker's rules (record 0026).</summary>
        Task<bool> SlewToCoordinatesAsync(Coordinates coords, MoveAsker asker, CancellationToken token);

        [Obsolete("Use SlewToTopocentricCoordinates instead.")]
        Task<bool> SlewToCoordinatesAsync(TopocentricCoordinates coords, MoveAsker asker, CancellationToken token);

        Task<bool> SlewToTopocentricCoordinates(TopocentricCoordinates coords, MoveAsker asker, CancellationToken token);

        Task<bool> MeridianFlip(Coordinates targetCoordinates, CancellationToken token);

        bool SetTrackingEnabled(bool trackingEnabled);

        /// <summary>How many tracking writes callers have asked for through <see cref="SetTrackingEnabled"/>,
        /// <see cref="SetTrackingMode"/> or the telescope service's REST tracking write; a routine that hands
        /// tracking back compares it with its own last write. A mediator write refused because the mount is
        /// disconnected or the mode is Custom still counts. The tracking a slew, park or sync turns on by
        /// itself is not counted, so a routine's own seed slew never reads as another caller's write.</summary>
        long TrackingWriteCount { get; }

        /// <summary>When the mount's driver last answered a tracking write; null when this mediator does not know.
        /// <see cref="SetTrackingEnabled"/> itself returns later: it reads the mount again first.</summary>
        DateTimeOffset? TrackingWrittenAt => null;

        bool SetTrackingMode(TrackingMode trackingMode);

        bool SetCustomTrackingRate(SiderealShiftTrackingRate rate);

        bool SendToSnapPort(bool start);

        Coordinates GetCurrentPosition();

        /// <summary>#2139 — a park for <paramref name="asker"/> (record 0026).</summary>
        Task<bool> ParkTelescope(IProgress<ApplicationStatus> progress, MoveAsker asker, CancellationToken token);

        Task<bool> UnparkTelescope(IProgress<ApplicationStatus> progress, CancellationToken token);

        Task WaitForSlew(CancellationToken token);

        /// <summary>#2139 — a Find Home for <paramref name="asker"/> (record 0026).</summary>
        Task<bool> FindHome(IProgress<ApplicationStatus> progress, MoveAsker asker, CancellationToken token);

        void StopSlew();

        PierSide DestinationSideOfPier(Coordinates coordinates);

        event Func<object, BeforeMeridianFlipEventArgs, Task> MeridianFlipping;
        Task RaiseMeridianFlipping(BeforeMeridianFlipEventArgs e);

        event Func<object, AfterMeridianFlipEventArgs, Task> MeridianFlipped;
        Task RaiseMeridianFlipped(AfterMeridianFlipEventArgs e);

        event Func<object, EventArgs, Task> Parked;
        event Func<object, EventArgs, Task> Homed;
        event Func<object, EventArgs, Task> Unparked;
        event Func<object, MountSlewedEventArgs, Task> Slewed;
    }

    public class BeforeMeridianFlipEventArgs : EventArgs {
        public BeforeMeridianFlipEventArgs(Coordinates target) {
            this.Target = target;
        }
        public Coordinates Target { get; }
    }

    public class AfterMeridianFlipEventArgs : EventArgs {
        public AfterMeridianFlipEventArgs(bool success, Coordinates target) {
            this.Success = success;
            this.Target = target;
        }

        public bool Success { get; }
        public Coordinates Target { get; }
    }

    public class MountSlewedEventArgs : EventArgs {
        public MountSlewedEventArgs(Coordinates from, Coordinates to) {
            From = from;
            To = to;
        }

        public Coordinates From { get; }
        public Coordinates To { get; }
    }
}