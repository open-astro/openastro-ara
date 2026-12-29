#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Microsoft.Extensions.Logging;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Contracts.WsEvents;
using System;
using System.Linq;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Services;

/// <summary>#2344 — a run that waits for a person to turn the camera (a rig without a connected rotator).</summary>
public sealed partial class SequencerService {

    private readonly Func<IRotationAssistService?>? _rotationAssistResolver;

    private static RefusalException CameraTurnNotAsked() => new(RefusalCatalog.CameraTurnNotAsked,
        "The plan does not wait for the camera to be turned, so there is no angle to keep.");

    /// <summary>A run waits for the camera, also while bad weather holds that run on top of its question.</summary>
    internal bool WaitsForTheCamera => _runs.Values.Any(r => IsAbortableRun(r.State) && r.Gate.CameraTurns.Pending is not null);

    private static bool IsPaused(SequenceRunState state) => state is SequenceRunState.Paused or SequenceRunState.PausedAwaitingUser;

    internal const string CameraQuestionOverDescription = "Paused. Press Resume to go on with the plan";

    /// <summary>The run still waits, but the step or the target that asked for the camera is over (a Skip, a target that set,
    /// dawn). Its words must not ask a person to turn the camera for it: Resume does not look at the angle any more.</summary>
    private void SayTheCameraQuestionIsOver(Guid id, RunState run) {
        if (!run.AskedForTheCamera || run.Gate.CameraTurns.Pending is not null) {
            return;
        }
        run.AskedForTheCamera = false;
        run.SetDescription(CameraQuestionOverDescription);
        _ = EmitAsync(WsEventCatalog.SequencePaused, id, run);
        WriteCheckpointIfOwner(run, id);
    }

    /// <summary>The readout and the plan's own centering both take pictures with the main camera.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "A readout that will not stop must not keep the run paused: logged, and the plan's go-to pauses again if the camera is busy. Log-and-recover boundary.")]
    private async Task StopTheRotationReadoutAsync(Guid id) {
        try {
            if (_rotationAssistResolver?.Invoke() is { IsBusy: true } readout) {
                await readout.StopAsync().ConfigureAwait(false);
            }
        } catch (Exception ex) {
            LogRotationReadoutNotStopped(ex, id);
        }
    }

    /// <summary>The app opens the readout for this question: it must not say "on target" from an earlier target or night.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "An old reading on the screen must not fail the pause: logged. Log-and-recover boundary.")]
    private void ForgetTheLastRotationReadout(Guid id) {
        try {
            _rotationAssistResolver?.Invoke()?.Forget();
        } catch (Exception ex) {
            LogRotationReadoutNotForgotten(ex, id);
        }
    }

    [LoggerMessage(Level = LogLevel.Warning, Message = "Sequence {SequenceId} asks for the camera to be turned; the last rotation readout is still shown")]
    private partial void LogRotationReadoutNotForgotten(Exception ex, Guid sequenceId);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Resume of sequence {SequenceId}: the rotation readout did not stop; going on")]
    private partial void LogRotationReadoutNotStopped(Exception ex, Guid sequenceId);
}
