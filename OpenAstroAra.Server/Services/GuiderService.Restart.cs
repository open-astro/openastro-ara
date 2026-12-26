#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Contracts;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

// §63.17 (PR 6) — manual restart: POST /guider/restart surfaces the §63.3 supervisor's systemctl restart
// for the "guider is wedged and I want to kick it myself" case the §63.12 table planned. Deliberately NOT
// gated on a connected guider: a manual restart is most useful precisely when the daemon is hung or the
// RPC connection is down. Recovery/auto-reconnect then proceeds through the existing §63.3 machinery
// (the guider connection status reports the outcome), so the 202 does not wait for systemd. A restart that
// systemd refused changes nothing in that status, so it is told in a notification (#1185).
public sealed partial class GuiderService {

    /// <summary>§63.17 — request a systemd restart of the guider unit (idempotent per §60.5: repeating the
    /// request while a restart is in flight just re-requests the same unit restart, which systemd coalesces).
    /// No-op on hosts without systemd (dev machines) — the supervisor swallows it by contract — and, since
    /// the unit is the local one, a logged no-op when the profile's guider host is another machine (#1192).</summary>
    public async Task<OperationAcceptedDto> RestartGuiderAsync(string? idempotencyKey, CancellationToken ct) {
        ct.ThrowIfCancellationRequested();
        // #1192: the unit is the LOCAL openastro-guider. When the profile's guider lives on another
        // machine, restarting it here would kick a daemon nobody is using — log and do nothing.
        var settings = _profileService.ActiveProfile.GuiderSettings;
        var (host, port) = (settings.PHD2ServerHost ?? string.Empty, settings.PHD2ServerPort);
        if (!await IsLocalGuiderHostDecision(host, ct).ConfigureAwait(false)) {
            LogRemoteHostNoLocalRestart(host, port);
        } else {
            _ = RestartLocalUnitAsync();
        }
        return Accepted("guider.restart", idempotencyKey);
    }

    private async Task RestartLocalUnitAsync() {
        var answer = await _supervisor.RequestRestartAsync(CancellationToken.None).ConfigureAwait(false);
        if (answer.RestartRefusedText is { } refused) {
            // No condition: this is about the restart, not the link. Under guider.link it would take the place
            // of an open "Guider failed to recover", and over a good link nothing would ever take it back.
            // A restart of the computer starts a guider Ara may not touch. It does not bring back one that is not
            // installed or does not start: there systemd's words say more.
            await NotifyQuietlyAsync(NotificationSeverity.Warning, "Guider not restarted",
                refused + (answer.Refusal == GuiderUnitRefusal.NotAllowed ? " Restart the rig's computer instead." : $" systemd said: {answer.Detail}")).ConfigureAwait(false);
        }
    }
}
