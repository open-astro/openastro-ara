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

// ADR 0014 step 2, family frame.*: the typed payloads of the three frame events, tied to their tokens in
// WsEventCatalog.Payloads. Property names serialize snake_case through AraJsonSerializerContext; the wire JSON is the
// one SqliteFrameRepository built by hand before (FrameEventWireTest compares the two).

/// <summary>Payload of <c>frame.complete</c>. <c>frame_type</c> is the lower-cased frame type; <c>filter_name</c> is
/// null for a frame taken with no filter.</summary>
public sealed record FrameCompletePayload(string FrameId, string SessionId, string FrameType, string? FilterName);

/// <summary>Payload of <c>frame.analyzed</c>; <c>hfr</c> has at most four decimals.</summary>
public sealed record FrameAnalyzedPayload(string FrameId, double Hfr, int StarCount);

/// <summary>Payload of <c>frame.preview.variant.evicted</c>. <c>frame_path</c> is the FITS the preview was rendered
/// from; <c>reason</c> is <c>lru_eviction</c> or <c>storage_pressure</c>.</summary>
public sealed record FramePreviewVariantEvictedPayload(string FramePath, string StretchId, string Reason);
