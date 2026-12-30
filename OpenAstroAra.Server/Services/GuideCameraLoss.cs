#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>#1871 — why the guider has no guide camera, as a code for the apps
/// (<see cref="Contracts.GuiderStateDto.GuideCameraLost"/>) and as a sentence for the rig's own notices.</summary>
internal static class GuideCameraLoss {
    internal const string NotConnected = "not_connected", NoPictures = "no_pictures", BridgeSilent = "bridge_silent",
        KeepsDropping = "keeps_dropping", Unknown = "unknown";

    /// <summary>The code for a reason the guider gave (its <c>EquipmentDisconnected</c> or
    /// <c>EquipmentReconnectFailed</c>). A reason that says only that the camera is still gone keeps
    /// <paramref name="before"/>, what the same drop said earlier. Pure.</summary>
    internal static string Of(string? reason, string? before) {
        bool Says(string part) => reason?.Contains(part, StringComparison.OrdinalIgnoreCase) == true;
        if (Says("throttle exhausted")) {
            return KeepsDropping;
        }
        if (Says("Cannot connect to the Alpaca server")) {
            return BridgeSilent;
        }
        if (Says("reports the camera as not connected")) {
            return NotConnected;
        }
        if (Says("image acquisitions in a row") || Says("has not completed a")) {
            return NoPictures;
        }
        // An ASI camera off USB that AlpacaBridge still calls connected fails its first picture: the drop's own reason
        // says more.
        return before is null or Unknown && Says("failed its first frame") ? NoPictures : before ?? Unknown;
    }

    /// <summary>What a code means and what to look at, for a notice of the rig.</summary>
    internal static string Sentence(string code) => code switch {
        NotConnected => "The guide camera is disconnected. Check its USB cable and its power.",
        NoPictures => "The guide camera stopped sending pictures. Check its USB cable and its power.",
        BridgeSilent => "AlpacaBridge did not answer, so the guide camera was lost.",
        KeepsDropping => "The guide camera disconnects again and again. Check its USB cable, the hub and the power.",
        _ => "The guide camera is disconnected.",
    };

    internal static readonly TimeSpan Poll = TimeSpan.FromMilliseconds(250);

    /// <summary>
    /// A setup activity's way over a dropped guide camera: false at once when the camera is there. Otherwise it waits,
    /// as long as it takes, until real pictures came (the camera watch of <see cref="GuiderService"/>), and returns true:
    /// the activity takes its pictures again. The activity keeps custody but gives the guider's lease back meanwhile,
    /// because the guider does not look for its camera while the lease is held. It asks for the lease again before
    /// <paramref name="link"/> goes on with the guider that is connected now (it can have restarted meanwhile). A lease call
    /// that fails is only logged, as every renewal: the next renewal asks again.
    /// </summary>
    internal static async Task<bool> WaitOutAsync(IGuideCapture guider, IGuideCaptureLink link, GuideCameraCustody.Claim? claim, Action? whileWaiting, CancellationToken ct) {
        if (guider.CameraLost is null) {
            return false;
        }
        if (claim is not null) {
            await claim.LendLeaseAsync().ConfigureAwait(false);
        }
        while (guider.CameraLost is not null) {
            whileWaiting?.Invoke();
            await Task.Delay(Poll, ct).ConfigureAwait(false);
        }
        if (claim is not null) {
            await claim.RenewIfDueAsync(ct).ConfigureAwait(false);
        }
        link.MoveToConnectedGuider();
        return true;
    }
}
