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
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;

namespace OpenAstroAra.Server.Services;

/// <summary>One pass over a device's abilities, each read on its own. A property the driver does not implement is
/// an answer (the device cannot); any other error is not: the ability keeps what an earlier pass of this connection
/// read, and the pass is asked for again.</summary>
internal sealed class CapabilityReads {
    public List<string> Failed { get; } = [];
    public string? FirstReason { get; private set; }
    /// <summary>The device answered at least one of them, so it is there and talks.</summary>
    public bool AnyAnswered { get; private set; }

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Per-field read boundary: one ability that throws must not fail the rest; it is recorded, logged once and read again. CA1031's log-and-recover boundary applies.")]
    public T Read<T>(string property, Func<T> read, T notImplemented, T lastKnown) {
        try {
            var value = read();
            AnyAnswered = true;
            return value;
        } catch (ASCOM.NotImplementedException) {
            AnyAnswered = true;
            return notImplemented;
        } catch (Exception ex) {
            Failed.Add(property);
            FirstReason ??= ex.Message;
            return lastKnown;
        }
    }
}
