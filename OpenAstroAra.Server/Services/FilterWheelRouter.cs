#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

// The device-event members satisfy the equipment mediator interface but are never raised server-side.
#pragma warning disable CS0067

using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Model.Equipment;
using OpenAstroAra.PlateSolving.Interfaces;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Server.Contracts;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// #1298 — the one filter wheel the daemon serves, in front of two implementations: the Alpaca
/// <see cref="FilterWheelService"/> and the driverless <see cref="ManualFilterWheelService"/>. It is
/// what DI hands out as <see cref="IFilterWheelService"/>, <see cref="IFilterWheelRole"/> and <see cref="IFilterWheelPort"/>, so
/// the endpoints, the reconnector and <c>SwitchFilter</c> need no knowledge of which is selected.
///
/// <para>The selected one is whichever was connected last. Connecting the other kind first
/// disconnects and forgets the current one, so the card never shows two wheels and the sequencer
/// never resolves filters against a wheel the user moved away from.</para>
/// </summary>
public sealed class FilterWheelRouter : IFilterWheelService, IFilterWheelPort, IPlateSolveFilterWheel, IRetainedDeviceSource, IBootConnectSource, IDisposable {

    private readonly FilterWheelService _alpaca;
    private readonly ManualFilterWheelService _manual;
    private readonly SemaphoreSlim _switch = new(1, 1);
    // In memory only: false (Alpaca) on every boot. The boot reconnect restores the manual wheel by
    // connecting the remembered selection through ConnectAsync, which sets it; with nothing
    // remembered, RetainedDevice is the Alpaca wheel's.
    private volatile bool _manualSelected;

    public FilterWheelRouter(FilterWheelService alpaca, ManualFilterWheelService manual) {
        _alpaca = alpaca ?? throw new ArgumentNullException(nameof(alpaca));
        _manual = manual ?? throw new ArgumentNullException(nameof(manual));
    }

    /// <summary>The manual wheel, for its own endpoints (installed / cancel).</summary>
    public ManualFilterWheelService Manual => _manual;

    /// <summary>Whether the manual wheel is the selected one.</summary>
    public bool ManualSelected => _manualSelected;

    private IFilterWheelService Rest => _manualSelected ? _manual : _alpaca;
    private IFilterWheelPort Wheel => _manualSelected ? _manual : _alpaca;

    public DiscoveredDeviceDto? RetainedDevice =>
        _manualSelected ? _manual.RetainedDevice : _alpaca.RetainedDevice;

    // The manual wheel connects at once, and an Alpaca wheel is not waited for behind a selected manual one.
    IBootConnect? IBootConnectSource.BootConnectFor(DiscoveredDeviceDto device) =>
        _manualSelected || ManualFilterWheelService.IsManual(device) ? null : ((IBootConnectSource)_alpaca).BootConnectFor(device);

    public Task<FilterWheelDto?> GetAsync(CancellationToken ct) => Rest.GetAsync(ct);

    public async Task<OperationAcceptedDto> ConnectAsync(ConnectRequestDto request, string? idempotencyKey, CancellationToken ct) {
        ArgumentNullException.ThrowIfNull(request);
        var wantManual = ManualFilterWheelService.IsManual(request.Device);
        await _switch.WaitAsync(ct).ConfigureAwait(false);
        try {
            if (wantManual != _manualSelected) {
                // Leave the other kind cleanly: disconnect, then drop its retained device so a GET
                // and the reconnector only ever see the selected wheel.
                IFilterWheelService previous = _manualSelected ? _manual : _alpaca;
                await previous.DisconnectAsync(null, ct).ConfigureAwait(false);
                try {
                    await previous.ForgetAsync(ct).ConfigureAwait(false);
                } catch (InvalidOperationException) {
                    // A connect raced back in on the old kind; the switch still proceeds.
                }
                _manualSelected = wantManual;
            }
            return await Rest.ConnectAsync(request, idempotencyKey, ct).ConfigureAwait(false);
        } finally {
            _switch.Release();
        }
    }

    public Task<OperationAcceptedDto> DisconnectAsync(string? idempotencyKey, CancellationToken ct) => Rest.DisconnectAsync(idempotencyKey, ct);

    public Task<bool> ForgetAsync(CancellationToken ct) => Rest.ForgetAsync(ct);

    public Task<OperationAcceptedDto> ChangeFilterAsync(FilterChangeRequestDto request, string? idempotencyKey, CancellationToken ct) =>
        Rest.ChangeFilterAsync(request, idempotencyKey, ct);

    // ─── The Sequencer's role, the daemon's port and the plate solvers' ───

    public FilterWheelReading GetReading() => Wheel.GetReading();

    public string? GetInstalledFilter() => Wheel.GetInstalledFilter();

    FilterInfo? IPlateSolveFilterWheel.SelectedFilter => Wheel.GetReading().Filter;

    public Task<FilterInfo?> ChangeFilter(FilterInfo filter, IProgress<ApplicationStatus>? progress = null, CancellationToken token = default) =>
        Wheel.ChangeFilter(filter, progress, token);

    // #2450 — without the name: a plate solve means the slot, and only the plan's step looks for a name. Another slot can have it by now.
    Task IPlateSolveFilterWheel.ChangeFilter(FilterInfo filter, IProgress<ApplicationStatus>? progress, CancellationToken token) =>
        Wheel.ChangeFilter(new FilterInfo(string.Empty, filter.FocusOffset, filter.Position), progress, token);

    // The two wheels are DI singletons the container disposes; only the switch lock is ours.
    public void Dispose() => _switch.Dispose();
}