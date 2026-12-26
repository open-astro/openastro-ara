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

namespace OpenAstroAra.Server.Contracts;

/// <summary>#1874 — one guide log of the guider on the rig. <c>Name</c> is the file's name
/// (<c>PHD2_GuideLog_2026-12-24_190412.txt</c>: the rig's local time when the guider started) and the key to read it
/// with. <c>ModifiedUtc</c>: the guider wrote to it last then; it writes each guide frame at once.</summary>
public sealed record GuiderLogDto(string Name, long SizeBytes, DateTimeOffset ModifiedUtc);
