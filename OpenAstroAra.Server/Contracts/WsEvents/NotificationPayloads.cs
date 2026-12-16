#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

namespace OpenAstroAra.Server.Contracts.WsEvents;

/// <summary>Payload of <c>notification.posted</c>: the new notification's id and its severity as stored (<c>info</c>,
/// <c>warning</c>, <c>error</c> or <c>critical</c>, after the unattended-hours rise).</summary>
public sealed record NotificationPostedPayload(string Id, string Severity);
