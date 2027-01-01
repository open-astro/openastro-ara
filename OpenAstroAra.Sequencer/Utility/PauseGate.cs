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
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Utility {

    /// <summary>
    /// §38 — the instruction-boundary pause gate for headless sequence execution.
    /// NINA's pause was WPF-coupled and stripped in the port; this replaces it with
    /// an engine-owned suspension point the execution strategies await between
    /// instructions (see <c>SequentialStrategy</c>/<c>ParallelStrategy</c>).
    ///
    /// Semantics:
    ///  * <see cref="RequestPause"/> arms the gate. A <see cref="PauseKind.User"/>
    ///    pause also cancels <see cref="InterruptToken"/>, so the instruction or
    ///    trigger in progress stops and runs again on Resume (a frame, flat set or
    ///    container finishes first, unless the pause asked for <see cref="FrameInterruptToken"/> or <see cref="ExposureInterruptToken"/>); the strategy then suspends at that boundary.
    ///  * <see cref="PauseEntered"/> fires (on the engine thread) when a wait
    ///    actually blocks, so the owner can flip run state to Paused / notify only
    ///    for a suspension that really happened.
    ///  * <see cref="Resume"/> releases every waiter and disarms the gate.
    ///  * A cancelled run token aborts the wait with
    ///    <see cref="OperationCanceledException"/>, so abort/stop/shutdown win over
    ///    an active pause.
    /// Thread-safe: request/resume race arbitrary threads; waits happen on the
    /// engine worker.
    /// </summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1001:Types that own disposable fields should be disposable",
        Justification = "The interrupt source holds no timer or native handle (it is never created with a timeout), so it needs no disposal; a gate lives as long as its run and is shared by reference with containers that must not dispose it.")]
    public sealed class PauseGate {
        private readonly object _lock = new object();
        // Non-null while a pause is requested/active; completing it releases the
        // waiters. RunContinuationsAsynchronously so Resume() (a request thread)
        // never inlines engine continuations.
        private TaskCompletionSource? _resume;
        private PauseKind _kind = PauseKind.User;
        private CancellationTokenSource _interrupt = new();
        // Set when a user's pause has handed _interrupt to a Cancel that runs outside the lock: a
        // Resume in that gap must still swap it, or the token stays cancelled on an unarmed gate.
        private bool _interruptHandedOut;
        private CancellationTokenSource _frameInterrupt = new();
        private bool _frameInterruptHandedOut; // the same gap for a frame-interrupting pause
        private CancellationTokenSource _exposureInterrupt = new();
        private bool _exposureInterruptHandedOut; // the same gap for a pause that stops every exposure
        private bool _mountStopped;
        private OwedGuiding? _guidingOwed;

        /// <summary>#2344 — what the run asks about the camera's angle, and what the person settled for.</summary>
        public CameraTurns CameraTurns { get; } = new();

        /// <summary>#2362 — guiding that was stopped for a move of the mount and that the run still has to start again; null when none.</summary>
        public OwedGuiding? GuidingOwed {
            get { lock (_lock) { return _guidingOwed; } }
            set { lock (_lock) { _guidingOwed = value; } }
        }

        private readonly HashSet<string> _notices = [];

        /// <summary>#2450 — true the first time that the run gives this notice: a loop does not give it again in each round.</summary>
        public bool IsNew(string notice) {
            lock (_lock) { return _notices.Add(notice); }
        }

        /// <summary>Cancelled by a user's pause (a person, or the daemon's safety pause), and new
        /// again on Resume: the plan's work in progress stops with it (user, 2026-11-11). An
        /// instruction's own wait for the user (a refused dither, a prompt) leaves it alone.</summary>
        public CancellationToken InterruptToken {
            get { lock (_lock) { return _interrupt.Token; } }
        }

        /// <summary>Cancelled only by a pause that asked to interrupt frames, and new again on Resume:
        /// the LIGHT in progress stops and is taken again. The daemon's guiding-lost pauses ask for it
        /// (the star-lost watch, and a guider link loss while guiding, #2169): a light without guiding is
        /// worthless. A person's Pause asks for it too, with every other exposure (#2172).</summary>
        public CancellationToken FrameInterruptToken {
            get { lock (_lock) { return _frameInterrupt.Token; } }
        }

        /// <summary>Cancelled only by a pause that asked to stop every exposure (<see cref="FrameInterrupt.All"/>,
        /// a person's Pause, #2172), and new again on Resume: a dark, bias or other non-light frame in progress
        /// stops and is taken again. A light listens to <see cref="FrameInterruptToken"/>, which that pause also cancels.</summary>
        public CancellationToken ExposureInterruptToken {
            get { lock (_lock) { return _exposureInterrupt.Token; } }
        }

        /// <summary>
        /// Raised on the engine thread each time a strategy actually suspends at
        /// the gate. With nested containers only the innermost strategy sits at an
        /// instruction boundary, so this fires once per pause in sequential trees;
        /// parallel branches may each fire — subscribers must be idempotent.
        /// </summary>
        public event EventHandler? PauseEntered;

        /// <summary>Whether a pause is currently requested (armed or actively suspending).</summary>
        public bool IsPauseRequested {
            get { lock (_lock) { return _resume != null; } }
        }

        /// <summary>#2067 — a pause is requested, and not only by a plan's own prompt: that one starts no countdown and does not
        /// end by itself, so what needs the user beside it still has to say so (#1712).</summary>
        public bool IsPausedOtherThanByPrompt {
            get { lock (_lock) { return _resume != null && _kind != PauseKind.Prompt; } }
        }

        private Interfaces.IMeridianFlipTrigger? _flipFirst;

        /// <summary>#2406 — Resume found this trigger's flip due: the engine asks it before its next step, also when the block that
        /// carries it has not started. Until then nobody would ask it.</summary>
        public void AskFirst(Interfaces.IMeridianFlipTrigger flip) => Interlocked.Exchange(ref _flipFirst, flip);

        /// <summary>The trigger of <see cref="AskFirst"/>, given out once.</summary>
        public Interfaces.IMeridianFlipTrigger? TakeFlipToAskFirst() => Interlocked.Exchange(ref _flipFirst, null);

        private int _pauses;

        /// <summary>How many pauses there were so far, the pending one included.</summary>
        public int Pauses {
            get { lock (_lock) { return _pauses; } }
        }

        /// <summary>
        /// Why the pending pause was requested. Only meaningful while
        /// <see cref="IsPauseRequested"/>; resets to <see cref="PauseKind.User"/>
        /// when <see cref="Resume"/> disarms the gate.
        /// </summary>
        public PauseKind PendingKind {
            get { lock (_lock) { return _kind; } }
        }

        /// <summary>
        /// Arm the gate. Idempotent — a second request joins the first. The kind
        /// only ever escalates (a user pause request cannot downgrade an armed
        /// <see cref="PauseKind.AwaitingUser"/> back to an ordinary pause).
        /// </summary>
        public void RequestPause(PauseKind kind = PauseKind.User, bool interruptFrames = false) =>
            RequestPause(interruptFrames ? FrameInterrupt.Lights : FrameInterrupt.None, kind);

        /// <summary>Arm the gate, saying which frames in progress stop with it (<see cref="FrameInterrupt"/>).
        /// A later request can step a pending pause up (None to Lights to All), never down.</summary>
        public void RequestPause(FrameInterrupt frames, PauseKind kind = PauseKind.User) => RequestPause(frames, kind, onlyAfterMountStop: false);

        /// <summary>#2067 — a person stopped the mount, and nobody has pressed Resume since. <see cref="Resume"/> clears it.</summary>
        public bool MountStopped {
            get { lock (_lock) { return _mountStopped; } }
            set { lock (_lock) { _mountStopped = value; } }
        }

        /// <summary>#2067 — asked before a trigger starts, also before one that runs through a pause (the meridian flip moves the
        /// mount). True after a person's Stop Mount: nothing starts, and the gate is armed as their pause. That cancels
        /// <see cref="InterruptToken"/>, so the triggers left out are asked again after Resume. Checked and armed in one step: a
        /// Resume in between is not lost.</summary>
        public bool HoldsAfterMountStop() => RequestPause(FrameInterrupt.None, PauseKind.User, onlyAfterMountStop: true);

        private bool RequestPause(FrameInterrupt frames, PauseKind kind, bool onlyAfterMountStop) {
            CancellationTokenSource? interrupt = null;
            CancellationTokenSource? frameInterrupt = null;
            CancellationTokenSource? exposureInterrupt = null;
            lock (_lock) {
                if (onlyAfterMountStop && !_mountStopped) {
                    return false;
                }
                if (frames >= FrameInterrupt.Lights) {
                    frameInterrupt = _frameInterrupt;
                    _frameInterruptHandedOut = true;
                }
                if (frames == FrameInterrupt.All) {
                    exposureInterrupt = _exposureInterrupt;
                    _exposureInterruptHandedOut = true;
                }
                if (_resume is null) {
                    _resume = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                    _pauses++;
                }
                if (kind > _kind) {
                    _kind = kind;
                }
                if (kind == PauseKind.User) {
                    interrupt = _interrupt;
                    _interruptHandedOut = true;
                }
            }
            // Outside the lock: cancellation runs the work's callbacks inline.
            interrupt?.Cancel();
            frameInterrupt?.Cancel();
            exposureInterrupt?.Cancel();
            return true;
        }

        /// <summary>The user settled what asked for this pause, but the gate stays shut for now:
        /// <see cref="PendingKind"/> then tells only of what asks after this.</summary>
        public void SettleKind() {
            lock (_lock) { _kind = PauseKind.User; }
        }

        /// <summary>Release all waiters and disarm. Harmless when not paused.</summary>
        public void Resume() => Release(evenIfTheUserIsNeeded: true);

        /// <summary><see cref="Resume"/>, unless a step needs the user (<see cref="PendingKind"/> above
        /// <see cref="PauseKind.User"/>): then the gate stays shut and this is false.</summary>
        public bool TryResume() => Release(evenIfTheUserIsNeeded: false);

        private bool Release(bool evenIfTheUserIsNeeded) {
            TaskCompletionSource? toComplete;
            lock (_lock) {
                if (_kind > PauseKind.User && !evenIfTheUserIsNeeded) {
                    return false;
                }
                toComplete = _resume;
                _resume = null;
                _mountStopped = false;
                _kind = PauseKind.User;
                if (_frameInterruptHandedOut || _frameInterrupt.IsCancellationRequested) {
                    _frameInterrupt = new CancellationTokenSource();
                    _frameInterruptHandedOut = false;
                }
                if (_exposureInterruptHandedOut || _exposureInterrupt.IsCancellationRequested) {
                    _exposureInterrupt = new CancellationTokenSource();
                    _exposureInterruptHandedOut = false;
                }
                if (_interruptHandedOut || _interrupt.IsCancellationRequested) {
                    _interrupt = new CancellationTokenSource();
                    _interruptHandedOut = false;
                }
            }
            CameraTurns.Withdraw(); // the step looks again, and asks again if it has to
            toComplete?.TrySetResult();
            return true;
        }

        /// <summary>Completes once a pause is requested; for a long step that must not hold a pause back.</summary>
        public async Task WhenPauseRequestedAsync(CancellationToken token) {
            while (!IsPauseRequested) {
                await Task.Delay(100, token).ConfigureAwait(false);
            }
        }

        /// <summary>
        /// Suspend while a pause is requested; return immediately otherwise. Loops
        /// so a re-pause racing the resume still holds the run at this boundary.
        /// Throws <see cref="OperationCanceledException"/> when
        /// <paramref name="token"/> cancels during the suspension (abort/stop).
        /// </summary>
        public async Task WaitWhilePausedAsync(CancellationToken token) {
            while (true) {
                token.ThrowIfCancellationRequested();
                Task resumeTask;
                lock (_lock) {
                    if (_resume is null) {
                        return;
                    }
                    resumeTask = _resume.Task;
                }
                PauseEntered?.Invoke(this, EventArgs.Empty);
                await resumeTask.WaitAsync(token).ConfigureAwait(false);
            }
        }
    }

    /// <summary>Which frames in progress a pause stops. A stopped frame is not saved or counted and is
    /// taken again on Resume. A flat set and a meridian flip always finish.</summary>
    public enum FrameInterrupt {

        /// <summary>Every frame in progress finishes first (the safety pause, a "Pause after this frame").</summary>
        None = 0,

        /// <summary>A light stops; a dark or bias finishes (the guiding-lost pauses, #2169).</summary>
        Lights = 1,

        /// <summary>Every single exposure stops: light, dark, bias (a person's Pause, #2172, as NINA's Stop does).</summary>
        All = 2
    }

    /// <summary>
    /// Why a pause was requested — the gate's owner maps this to the run state the
    /// suspension lands in. Ordered by severity: <see cref="RequestPause"/> only
    /// ever escalates the pending kind, never downgrades it.
    /// </summary>
    public enum PauseKind {

        /// <summary>§38 — an operator asked the run to pause; resume at leisure.</summary>
        User = 0,

        /// <summary>
        /// A step the plan asked for on purpose (<c>WaitForUser</c>: swap a filter, remove a cap). The run
        /// lands in the awaiting-user state, but no unattended-shutdown clock starts.
        /// </summary>
        Prompt = 1,

        /// <summary>
        /// §58.12 — the engine paused itself after an urgent failure (e.g. a §58.9
        /// meridian-flip abort with the mount in safe rest) and needs a human
        /// decision before imaging may continue.
        /// </summary>
        AwaitingUser = 2
    }

    /// <summary>
    /// Implemented by root containers that can carry a <see cref="PauseGate"/>.
    /// The execution strategies resolve the gate from the tree's root (via
    /// <c>ItemUtility.GetRootContainer</c>), so attaching a gate to the root
    /// pauses every nesting level; a null gate (tests, standalone containers)
    /// means pause is simply unavailable. A trigger's runner (a SequentialContainer that
    /// hangs off nothing) hosts a copy of the root's gate, set by SequenceTrigger.Run, so
    /// the instructions it fires can pause too.
    /// </summary>
    public interface IPauseGateHost {

        /// <summary>The run's pause gate, or null when pause is not wired.</summary>
        PauseGate? PauseGate { get; set; }
    }
}