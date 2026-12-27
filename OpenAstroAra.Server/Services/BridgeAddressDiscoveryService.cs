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
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Discovery that also asks one AlpacaBridge by its address: the one the caller names, else the one in the active
/// profile. The network search is a broadcast, which does not cross a router or a guest Wi-Fi, so a typed address is
/// the only way to such a bridge. The search's own answers come first; the bridge only adds devices the search
/// did not find. No address = the search alone.
/// </summary>
public sealed class BridgeAddressDiscoveryService : IEquipmentDiscoveryService {

    private readonly IEquipmentDiscoveryService _search;
    private readonly IAlpacaManagementClient _alpaca;
    private readonly Func<string?> _profileAddress;

    public BridgeAddressDiscoveryService(IEquipmentDiscoveryService search, IAlpacaManagementClient alpaca, Func<string?> profileAddress) {
        _search = search ?? throw new ArgumentNullException(nameof(search));
        _alpaca = alpaca ?? throw new ArgumentNullException(nameof(alpaca));
        _profileAddress = profileAddress ?? throw new ArgumentNullException(nameof(profileAddress));
    }

    // The wiring test reads it.
    internal string? ProfileAddress => _profileAddress();

    public Task<IReadOnlyList<DiscoveredDeviceDto>> DiscoverAsync(DeviceType type, bool forceRefresh, CancellationToken ct) =>
        DiscoverAsync(type, forceRefresh, bridge: null, ct);

    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A search that fails (no network to broadcast on) must not hide the devices the typed address answered with; with none of those it is rethrown.")]
    public async Task<IReadOnlyList<DiscoveredDeviceDto>> DiscoverAsync(DeviceType type, bool forceRefresh, string? bridge, CancellationToken ct) {
        if ((bridge ?? _profileAddress()) is not { } address || !AlpacaBridgeAddress.TryParse(address, out var host, out var port)) {
            return await _search.DiscoverAsync(type, forceRefresh, ct).ConfigureAwait(false);
        }
        // Both at once: the bridge's answer is bounded by the management client (3 s) and an unreachable one is empty.
        var search = _search.DiscoverAsync(type, forceRefresh, ct);
        var atAddress = await AskAsync(type, host, port, ct).ConfigureAwait(false);
        IReadOnlyList<DiscoveredDeviceDto> found;
        try {
            found = await search.ConfigureAwait(false);
        } catch (Exception ex) when (ex is not OperationCanceledException && atAddress.Count > 0) {
            return atAddress;
        }
        var all = new List<DiscoveredDeviceDto>(found);
        var known = new HashSet<string>(StringComparer.Ordinal);
        foreach (var d in found) {
            known.Add(IdentityOf(d));
        }
        foreach (var d in atAddress) {
            if (known.Add(IdentityOf(d))) {
                all.Add(d);
            }
        }
        return all;
    }

    private async Task<IReadOnlyList<DiscoveredDeviceDto>> AskAsync(DeviceType type, string host, int port, CancellationToken ct) {
        var devices = await _alpaca.GetConfiguredDevicesAsync(host, port, ct).ConfigureAwait(false);
        // The device adapters put the host into a URL as it is, so an IPv6 address needs its brackets there.
        var dialled = host.Contains(':', StringComparison.Ordinal) ? $"[{host}]" : host;
        var rows = new List<DiscoveredDeviceDto>();
        foreach (var (key, device) in devices) {
            var slash = key.LastIndexOf('/');
            if (slash > 0 && int.TryParse(key[(slash + 1)..], System.Globalization.NumberStyles.None,
                    System.Globalization.CultureInfo.InvariantCulture, out var number)
                    && key == EquipmentIdentityReconcile.DeviceKey(type, number)) {
                rows.Add(new DiscoveredDeviceDto(device.UniqueId, device.Name, type, HostName: dialled, IpAddress: dialled,
                    IpPort: port, AlpacaDeviceNumber: number, UseHttps: false));
            }
        }
        return rows;
    }

    // As the network search tells devices apart: by UniqueID, or by where they are when the server reports none.
    private static string IdentityOf(DiscoveredDeviceDto d) =>
        string.IsNullOrEmpty(d.UniqueId) ? DiscoveredDeviceEndpoint.KeyOf(d) : d.UniqueId;
}
