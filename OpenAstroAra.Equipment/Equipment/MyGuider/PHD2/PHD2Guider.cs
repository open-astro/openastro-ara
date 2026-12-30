#region "copyright"

/*
    Copyright (c) 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Core.Utility.Notification;
using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using OpenAstroAra.Core.Interfaces;
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Equipment.MyGuider.PHD2.PhdEvents;
using OpenAstroAra.Astrometry;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using System.Net;
using ASCOM.Common.Helpers;

// Recovered inherited PHD2 client (deleted in #242, restored from 840893eb8^). Nullable-reference
// WARNINGS are disabled file-locally to preserve NINA's original, battle-tested null-handling on the
// JSON-RPC/connection path rather than introduce ~37 speculative annotations that risk a runtime NRE.
// The annotation context stays on (the connect-time field/property `?` annotations above are real).
// TODO(§63): replace with proper per-site annotations once the live PHD2 path is exercised.
#nullable disable warnings

// CA1031: the JSON-RPC listener + connection/command methods catch-and-log broadly on purpose — a
// socket/parse/PHD2-protocol fault must never crash the background listener, and narrowing risks
// missing an exception type and tearing down guiding. This mirrors NINA's original handling; the
// top-level boundaries log and recover. TODO(§63): revisit per-method narrowing if the live path
// surfaces specific recoverable types.
#pragma warning disable CA1031 // Do not catch general exception types

namespace OpenAstroAra.Equipment.Equipment.MyGuider.PHD2 {

    public sealed partial class PHD2Guider : BaseINPC, IGuider, IDisposable {

        public PHD2Guider(IProfileService profileService) {
            this.profileService = profileService;
        }

        public void Dispose() {
            // Cancel the background listener and unhook subscribers before releasing the CTS, so a
            // disposed guider doesn't leave the event-stream task running against a dead instance.
            Disconnect();
            _clientCTS?.Dispose();
            GC.SuppressFinalize(this);
        }

        private readonly IProfileService profileService;

        private PhdEventVersion? _version;

        public string Name => "PHD2";
        public string DisplayName => Name;

        public string Id => "PHD2_Single";

        public PhdEventVersion? Version {
            get => _version;
            set {
                _version = value;
                RaisePropertyChanged();
            }
        }

        private PhdEventAppState? _appState;

        public PhdEventAppState? AppState {
            get => _appState;
            set {
                _appState = value;
                RaisePropertyChanged();
                RaisePropertyChanged(nameof(State));
            }
        }

        private PhdEventCalibrating? _calibration;
        private readonly List<PhdEventCalibrating> _calibrationSteps = [];
        private string _calibrationRunState = "none";
        private string? _calibrationError;

        /// <summary>The latest calibration step while the guider calibrates (direction, step, distance);
        /// null otherwise. What the Live tab shows instead of a bare "calibrating".</summary>
        public PhdEventCalibrating? Calibration {
            get {
                lock (lockobj) {
                    return _calibration;
                }
            }
            private set {
                lock (lockobj) {
                    _calibration = value;
                    if (value is null) {
                        _calibrationTargetPx = null;
                    }
                }
            }
        }

        /// <summary>The distance in guide-camera pixels the guider moves on each leg of this calibration run
        /// (its <c>calibration_distance</c>); null when unknown and outside a run.</summary>
        public double? CalibrationTargetPx {
            get {
                lock (lockobj) {
                    return _calibrationTargetPx;
                }
            }
        }

        private double? _calibrationTargetPx;
        private int _calibrationRunId;

        /// <summary>#1895 — once per calibration run, reads the guider's <c>calibration_distance</c> for the
        /// leg text's "of N px". Best-effort and silent: a refusal, a missing key or a dropped link leaves the
        /// target null and the leg still shows. A read that lands after its run ended is dropped.</summary>
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Best-effort #1895 read of the leg's target: any fault leaves it unknown; the calibration must never fail, nor an inbox error appear, because a number could not be read.")]
        private async Task ReadCalibrationTargetAsync(int runId) {
            try {
                var token = (await ReadProfileSetupAsync().ConfigureAwait(false))?["calibration_distance"];
                if (token is not { Type: JTokenType.Integer or JTokenType.Float } || token.Value<double>() <= 0) {
                    return;
                }
                lock (lockobj) {
                    if (_calibrationRunState == "running" && _calibrationRunId == runId) {
                        _calibrationTargetPx = token.Value<double>();
                    }
                }
            } catch (Exception ex) {
                Logger.Debug($"PHD2 - the calibration distance could not be read: {ex.Message}");
            }
        }

        /// <summary>#1364 — this session's calibration run: every step the guider reported (the plot PHD2
        /// draws), whether it is <c>none</c> | <c>running</c> | <c>complete</c> | <c>failed</c>, and the
        /// failure reason. Kept after completion so the result can be reviewed; cleared when the next
        /// calibration starts.</summary>
        public (string State, IReadOnlyList<PhdEventCalibrating> Steps, string? Error) CalibrationRun {
            get {
                lock (lockobj) {
                    return (_calibrationRunState, _calibrationSteps.ToArray(), _calibrationError);
                }
            }
        }

        private void BeginCalibrationRun() {
            int runId;
            lock (lockobj) {
                _calibrationSteps.Clear();
                _calibrationRunState = "running";
                _calibrationError = null;
                runId = ++_calibrationRunId;
            }
            _ = ReadCalibrationTargetAsync(runId);
        }

        private void RecordCalibrationStep(PhdEventCalibrating? step) {
            if (step is null) {
                return;
            }
            int? startedRun = null;
            lock (lockobj) {
                if (_calibrationRunState != "running") {
                    // A step without a StartCalibration event (daemon connected mid-calibration).
                    _calibrationSteps.Clear();
                    _calibrationRunState = "running";
                    _calibrationError = null;
                    startedRun = ++_calibrationRunId;
                }
                _calibrationSteps.Add(step);
            }
            if (startedRun is int runId) {
                _ = ReadCalibrationTargetAsync(runId);
            }
        }

        /// <summary>A run still in progress ends as failed with <paramref name="reason"/>: the guider
        /// sends no CalibrationFailed when the loop is stopped, guiding stops or the link drops mid-run,
        /// so without this the run would read "running" for the rest of the session.</summary>
        private void AbandonCalibrationRun(string reason) {
            lock (lockobj) {
                if (_calibrationRunState == "running") {
                    _calibrationRunState = "failed";
                    _calibrationError = reason;
                }
            }
        }

        /// <summary>After a successful clear there is no calibration to show the run of: the plot and the
        /// verdict start over together.</summary>
        private void ResetCalibrationRun() {
            lock (lockobj) {
                _calibrationSteps.Clear();
                _calibrationRunState = "none";
                _calibrationError = null;
            }
        }

        private void EndCalibrationRun(string state, string? error) {
            lock (lockobj) {
                _calibrationRunState = state;
                _calibrationError = error;
            }
        }

        private bool settling;

        public bool Settling {
            get {
                lock (lockobj) {
                    return settling;
                }
            }
            private set {
                lock (lockobj) {
                    settling = value;
                }
            }
        }

        private volatile string? _lastSettleError;

        /// <summary>
        /// #1156 — what the last dither's settle reported. Null before any settle, and after a
        /// clean SettleDone; the daemon's error text when SettleDone carried one; a timeout
        /// sentence when the failsafe gave up waiting. <see cref="Dither"/> keeps its boolean
        /// contract (false = not sent), so a caller that needs the settle outcome reads this
        /// after the await.
        /// </summary>
        public string? LastSettleError => _lastSettleError;

        public const string SettleTimedOutError = "settle timed out — no SettleDone from the guider";

        private volatile string? _lastStartError;
        // #1589 field report — one start at a time. Two overlapping starts shared the armed flag, the give-up
        // callback and the error, so the second start's failure was reported against the first.
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Usage", "CA2213:Disposable fields should be disposed",
            Justification = "Never disposed on purpose: a start still running at Dispose releases it in its finally, and a disposed gate would throw there. It holds no wait handle (AvailableWaitHandle is never read).")]
        private readonly SemaphoreSlim _startGate = new(1, 1);
        // The running start's reason; published to _lastStartError only when that start ends.
        private volatile string? _runStartError;
        // #1664 — set while a start runs; a SettleDone error after the guide RPC, or a calibration that failed, calls
        // it with the reason.
        private volatile Action<string, GuiderStartFailure>? _startGivenUp;
        private volatile bool _startArmed;

        /// <summary>
        /// #1664 — why the last start failed: the guider's refusal of the guide RPC, or the error its
        /// SettleDone carried while the start waited for a star, calibration or settling. Null after a
        /// start that worked or failed without a reason. Read after <see cref="StartGuiding"/> returns false.
        /// </summary>
        public string? LastStartError => _lastStartError;

        private PhdEventGuidingDithered? _guidingDithered;

        public PhdEventGuidingDithered GuidingDithered {
            get => _guidingDithered;
            set {
                _guidingDithered = value;
                RaisePropertyChanged();
            }
        }

        private CancellationTokenSource? _clientCTS;

        private static object lockobj = new object();

        private bool _connected;

        public bool Connected {
            get => _connected;
            private set {
                lock (lockobj) {
                    _connected = value;
                    RaisePropertyChanged();
                }
            }
        }

        private double _pixelScale;

        public double PixelScale {
            get => _pixelScale;
            set {
                _pixelScale = value;
                RaisePropertyChanged();
            }
        }

        public string State => AppState?.State ?? string.Empty;

        // A star chosen while looping (StarSelected, or an AppState of Selected): LoopingExposures keeps
        // reporting Selected until the star is lost, deselected, guiding starts or the loop stops.
        private volatile bool _starSelectedWhileLooping;

        public bool HasSetupDialog => !Connected;

        public string Category => "Guiders";

        public string Description => "PHD2 Guider";

        public string DriverInfo => "PHD2 Guider";

        public string DriverVersion => "1.0";

        // _activeProfile represents whatever GetProfile last returned
        private Phd2ProfileResponse? _activeProfile;

        private Phd2Profile? _selectedProfile;

        public Phd2Profile? SelectedProfile {
            get => _selectedProfile;
            set {
                if (value != _selectedProfile) {
                    _selectedProfile = value;
                    RaisePropertyChanged();
                }
            }
        }

        public AsyncObservableCollection<Phd2Profile> AvailableProfiles { get; private set; } = new AsyncObservableCollection<Phd2Profile>();

        /// <summary>The same profiles as an immutable list, swapped in whole after each refresh: safe to read from
        /// another thread (a status GET) while <see cref="AvailableProfiles"/> is being cleared and refilled.</summary>
        public IReadOnlyList<Phd2Profile> ProfilesSnapshot { get; private set; } = Array.Empty<Phd2Profile>();

        private TaskCompletionSource<bool>? _tcs;

        private bool initialized;

        /// <summary>§45 capture-fetch — the resolved host/RPC port of the last SUCCESSFUL connect
        /// (set only after the socket handshake; reset to null/0 by a failed attempt). The daemon's
        /// HTTP capture endpoint lives on the same host at rpc+<see cref="HttpPortOffsetFromRpc"/>.</summary>
        public string? ConnectedHost { get; private set; }
        public int ConnectedRpcPort { get; private set; }

        public async Task<bool> Connect(CancellationToken token) {
            bool connected = false;
            IPHostEntry hostEntry;
            _tcs = new TaskCompletionSource<bool>();

            var serverHost = profileService.ActiveProfile.GuiderSettings.PHD2ServerHost;
            var serverPort = profileService.ActiveProfile.GuiderSettings.PHD2ServerPort;

            if (string.IsNullOrEmpty(serverHost)) {
                Notifier.ShowError(Loc.Instance["LblPhd2ServerHostNotSet"]);
                return connected;
            }

            try {
                hostEntry = DnsHelper.GetIPHostEntryByName(serverHost);
                phd2Ip = hostEntry.AddressList.First();
            } catch (Exception ex) {
                if (ex is SocketException se) {
                    // Error Code 11001 WSAHOST_NOT_FOUND - https://learn.microsoft.com/en-us/windows/win32/winsock/windows-sockets-error-codes-2
                    if (se.ErrorCode == 11001 && IPAddress.TryParse(profileService.ActiveProfile.GuiderSettings.PHD2ServerHost, out var address)) {
                        phd2Ip = address;
                    }
                }
                Logger.Error($"Failed to resolve PHD2 server {serverHost}: {ex.Message}");
                Notifier.ShowError(string.Format(CultureInfo.InvariantCulture, Loc.Instance["LblPhd2ServerHostNotResolved"], serverHost));
                return connected;
            }

            Logger.Info($"Connecting to PHD2 server at {phd2Ip}:{serverPort}");

            // §63: the guider (openastro-guider / PHD2) runs as its own systemd/docker
            // service and is already listening before ARA connects (the Pi boots PHD2,
            // ARA core, ASTAP, and the Alpaca bridge in parallel at power-on). ARA is a
            // pure client — it never spawns the guider. Ensuring the service is up if it
            // isn't is the daemon's job (GuiderService asks the systemd supervisor to
            // start it before connecting); here we just open the event-stream connection.
            // (The legacy NINA-desktop StartPHD2Process — which called WaitForInputIdle,
            // a GUI-only Win32 call — has been retired for the headless port.)
            _ = Task.Run(RunListener, token);

            connected = await _tcs.Task;

            // §45 capture-fetch invariant (review r5): these fields describe a LIVE connection only.
            // Set after the socket handshake succeeds — never before — so a failed attempt can't
            // leave a never-live (or stale prior) endpoint for the capture-frame URL builder; on
            // failure they reset to the never-connected state.
            ConnectedHost = connected ? phd2Ip.ToString() : null;
            ConnectedRpcPort = connected ? serverPort : 0;

            try {
                if (connected) {
                    // Phase 3 (PORT_PLAYBOOK.md §7): log PHD2 version + identify openastro-phd2.
                    // RunListener resolves _tcs as soon as the TCP socket is up; the "Version"
                    // event from PHD2 may not have arrived yet, so we briefly wait for it
                    // (bounded by token + a 2-second cap) before logging identification.
                    await WaitForVersionAsync(maxWaitMs: 2000, token).ConfigureAwait(false);

                    // §63.9: the authoritative "connect → check version → decide" handshake. Ask
                    // get_version synchronously (the fork added the RPC in #57); a pre-#57 daemon returns
                    // an error, and IdentifyGuiderFork falls back to the catch-up "Version" event, then the
                    // legacy version/subver substring. Note the daemon reports fork "openastro-guider" (the
                    // post-rename name) — the old substring-only check for "openastro-phd2" mis-flagged it.
                    Phd2GetVersionResult? versionRpc = null;
                    var versionResponse = await SendMessage<Phd2GetVersionResponse>(new Phd2GetVersion(), 5000).ConfigureAwait(false);
                    if (versionResponse.error == null) {
                        versionRpc = versionResponse.result;
                    }

                    var forkIdentity = IdentifyGuiderFork(
                        versionRpc?.Fork, versionRpc?.OverlapSupport, versionRpc?.PhdVersion, versionRpc?.PhdSubver,
                        Version?.Fork, Version?.OverlapSupport, Version?.PHDVersion, Version?.PHDSubver);
                    GuiderFork = forkIdentity.ForkName;
                    OverlapSupport = forkIdentity.OverlapSupport;

                    GuiderVersion = versionRpc?.Version ?? Version?.PHDVersion;
                    var reportedVersion = GuiderVersion ?? "(unknown)";
                    if (Version == null && versionRpc == null) {
                        Logger.Warning("PHD2 version handshake produced neither a get_version result nor a Version event within 2s; cannot identify openastro-guider vs upstream. Some §63 features may behave unexpectedly.");
                    } else if (forkIdentity.IsOpenAstroGuider) {
                        Logger.Info($"Connected to openastro-guider v{reportedVersion} (fork \"{forkIdentity.ForkName}\", overlap_support {forkIdentity.OverlapSupport}).");
                    } else {
                        Logger.Warning($"Connected to upstream PHD2 v{reportedVersion}. OpenAstro Ara is designed against openastro-guider; some §63 / §63.2 features may not be available.");
                    }

                    // #1156 — each post-handshake step is best-effort on its own: a getter that
                    // fails or times out logs and the next one still runs, so a daemon that
                    // answers the socket but not one optional RPC still comes up with what it
                    // could read. The profile steps stay ordered (twin before push) and gate
                    // `initialized`; the rest never does.
                    var profilesOk = await TryInitStepAsync("get_profiles", GetProfiles).ConfigureAwait(false);
                    var restoreCalibration = false;
                    if (profilesOk) {
                        if (BeforeAraProfileEnsureAsync is { } drain) {
                            await TryInitStepAsync("drain_twin_deletes", () => drain(token)).ConfigureAwait(false);
                        }
                        await TryInitStepAsync("ensure_ara_profile", () => EnsureAraGuiderProfileAsync(token)).ConfigureAwait(false);
                        await TryInitStepAsync("push_engine_config", async () => {
                            var plan = await PushGuiderEngineConfigAsync(token).ConfigureAwait(false);
                            restoreCalibration = plan.RestoreCalibrationAfterReconnect;
                        }).ConfigureAwait(false);
                    }
                    var equipmentConnected = false;
                    await TryInitStepAsync("set_connected", async () => { equipmentConnected = await EnsurePHD2EquipmentConnected().ConfigureAwait(false); }).ConfigureAwait(false);
                    // #2074 — a push that had to open the disconnect window over unchanged gear and optics
                    // must not cost the guider its calibration.
                    if (restoreCalibration && equipmentConnected) {
                        await TryInitStepAsync("restore_calibration", () => RestoreCalibrationAfterPushAsync(token)).ConfigureAwait(false);
                    }
                    // The gain belongs to the Ara profile's twin, and the daemon only accepts it from a
                    // connected camera: both must hold or it would land on the wrong profile or be refused.
                    if (profilesOk && equipmentConnected) {
                        await TryInitStepAsync("camera_gain", () => PushCameraGainAsync(token)).ConfigureAwait(false);
                    }
                    await TryInitStepAsync("shift_lock_params", TryRefreshShiftLockParams).ConfigureAwait(false);
                    await TryInitStepAsync("pixel_scale", SetPixelScale).ConfigureAwait(false);
                    initialized = profilesOk;
                }

            } catch (OperationCanceledException) {
                // Post-connect init was cancelled. The event-stream socket is up (connected == true);
                // `initialized` stays false to record that init did not complete. We deliberately do
                // NOT flip connected to false here: callers/consumers treat `connected` as the socket
                // liveness signal and `initialized` as the readiness signal (see field docs), and a
                // guider that answers the socket but not every optional init RPC is still connected.
            } catch (Exception ex) {
                Logger.Error(ex);
                Notifier.ShowError(ex.Message);
                // Init RPC threw after the socket came up — log/notify but leave `connected` as-is
                // (socket liveness); `initialized` remains false to signal the half-ready state.
            }

            return connected;
        }

        public Task SetPixelScale() {
            return Task.Run(async () => {
                try {
                    var msg = new Phd2GetPixelScale();
                    var resp = await SendMessage(msg);
                    if (resp.result != null) {
                        PixelScale = double.Parse(resp.result.ToString().Replace(",", ".", StringComparison.Ordinal), CultureInfo.InvariantCulture);
                    }
                } catch (Exception ex) {
                    Logger.Error(ex);
                }
            });
        }

        /// <summary>
        /// #1311 — the mount calibration's Dec guide rate in guide-camera pixels per second
        /// (<c>get_calibration_data</c> yRate; PHD2 reports px/ms × 1000). Null when the guider is
        /// not calibrated, answers without a rate, or the call fails.
        /// </summary>
        public async Task<double?> GetDecGuideRateAsync() {
            try {
                var resp = await SendMessage(new Phd2GetCalibrationData(), 10000).ConfigureAwait(false);
                if (resp?.error == null && resp?.result is JObject calibration
                        && calibration["yRate"] is JToken token
                        && token.Type is JTokenType.Float or JTokenType.Integer) {
                    var rate = token.Value<double>();
                    return double.IsFinite(rate) && rate > 0 ? rate : null;
                }
            } catch (Exception ex) {
                Logger.Error(ex);
            }
            return null;
        }

        /// <summary>
        /// #1311 — whether the guider has an adaptive-optics unit connected (<c>get_current_equipment</c>
        /// lists it as <c>AO</c>). With an AO the guide step's Dec correction is an AO step, not a mount
        /// pulse, so mount drift cannot be rebuilt from it. Null when the call fails.
        /// </summary>
        public async Task<bool?> HasConnectedAoAsync() {
            try {
                var resp = await SendMessage(new Phd2GetCurrentEquipment(), 10000).ConfigureAwait(false);
                if (resp?.error == null && resp?.result is JObject equipment) {
                    return equipment["AO"] is JObject ao && ao["connected"]?.Type == JTokenType.Boolean && ao.Value<bool>("connected");
                }
            } catch (Exception ex) {
                Logger.Error(ex);
            }
            return null;
        }

        /// <summary>The guide camera the guider has open (<c>get_current_equipment</c>), or null when none is
        /// connected or the call fails.</summary>
        public async Task<string?> GetConnectedCameraNameAsync() {
            try {
                var resp = await SendMessage(new Phd2GetCurrentEquipment(), 10000).ConfigureAwait(false);
                if (resp?.error == null && resp?.result is JObject equipment && equipment["camera"] is JObject camera
                    && camera["connected"]?.Type == JTokenType.Boolean && camera.Value<bool>("connected")) {
                    return camera.Value<string>("name");
                }
            } catch (Exception ex) {
                Logger.Error(ex);
            }
            return null;
        }

        private async Task<bool> ProfileSelectionChanged() {
            if (SelectedProfile == null) {
                Logger.Error("No profile selected");
                return false;
            }

            if (SelectedProfile.Id == _activeProfile?.id) {
                return true;
            }

            return await ChangeProfile(SelectedProfile.Id);
        }

        private async Task<bool> ChangeProfile(int id) {
            // Trigger a GetProfiles operation in the background after either a success or failure, which will refresh the profile list and
            // set both SelectedProfile and _activeProfile to their latest values
            var targetProfile = AvailableProfiles.FirstOrDefault(x => x.Id == id);
            if (targetProfile == null) {
                Logger.Error($"PHD2 profile {id} could not be found");
                await GetProfiles();
                Notifier.ShowWarning(String.Format(CultureInfo.InvariantCulture, Loc.Instance["LblPhd2ProfileNotFound"], id, _activeProfile?.name));
                // Clear the saved id so we don't try and restore the missing profile next time
                profileService.ActiveProfile.GuiderSettings.PHD2ProfileId = null;
                return false;
            }

            await DisconnectPHD2Equipment();
            var setProfile = new Phd2SetProfile() { Parameters = new int[] { id } };
            var setProfileResponse = await SendMessage(setProfile);
            if (setProfileResponse.error != null) {
                Logger.Error($"Failed SetProfile({id}): {setProfileResponse.error}");
                Notifier.ShowWarning(Loc.Instance["LblPhd2ProfileChangeFailed"]);
                await GetProfiles();
                return false;
            }

            profileService.ActiveProfile.GuiderSettings.PHD2ProfileId = id;
            await EnsurePHD2EquipmentConnected();
            await GetProfiles();
            return true;
        }

        public async Task<bool> Dither(IProgress<ApplicationStatus> progress, CancellationToken ct) {
            // Every dither starts with a clean verdict: a refusal below must not inherit the
            // previous dither's settle error (#1156 r1).
            _lastSettleError = null;
            LastDitherFailure = GuiderDitherFailure.None;
            if (Connected) {
                var state = await GetAppState();
                if (state == PhdAppState.LOSTLOCK) {
                    // A star lost for a frame or two (a cloud wisp, a seeing dip, the guider's own
                    // min-HFD) is back before the dither would have settled; PHD2 re-acquires it on
                    // its own. Waiting here keeps a 2-frame loss from parking the run (2026-10-18,
                    // 21:54: "No star found" twice, the dither refused, the run paused for the user).
                    state = await WaitForStarBackAsync(progress, ct);
                }
                if (state != PhdAppState.GUIDING) {
                    if (state == PhdAppState.LOSTLOCK) {
                        Notifier.ShowWarning(Loc.Instance["LblDitherSkippedBecauseNotLostLock"]);
                    } else {
                        Notifier.ShowWarning(Loc.Instance["LblDitherSkippedBecauseNotGuiding"]);
                    }
                    // A calibration in progress or a pause someone asked for is not a stopped guider:
                    // the sequencer must not restart guiding over it. The verdict names the state, so
                    // the Dither item parks the run with that reason instead of sending `guide`.
                    if (state == PhdAppState.CALIBRATING) {
                        _lastSettleError = "the guider is calibrating";
                    } else if (state == PhdAppState.PAUSED) {
                        _lastSettleError = "the guider is paused";
                    }
                    LastDitherFailure = _lastSettleError is not null ? GuiderDitherFailure.Busy
                        : string.IsNullOrEmpty(state) ? GuiderDitherFailure.StateNotKnown : GuiderDitherFailure.NotGuiding;
                    return false;
                }

                await WaitForSettling(progress, ct);

                var settings = profileService.ActiveProfile.GuiderSettings;
                var (amountPx, settleArcsec, settlePx) = DitherInGuidePixels();
                LastDitherSettleArcsec = settleArcsec;
                Logger.Info($"Phd2 - dither {settings.DitherMainPx:0.##} main px = {amountPx:0.##} guide px; settle inside {settleArcsec:0.##}″ = {settlePx:0.##} guide px");
                var ditherMsg = new Phd2Dither() {
                    Parameters = new Phd2DitherParameter() {
                        Amount = amountPx,
                        RaOnly = settings.DitherRAOnly,
                        Settle = new Phd2Settle() {
                            Pixels = settlePx,
                            Time = settings.SettleTime,
                            Timeout = settings.SettleTimeout
                        }
                    }
                };

                // Arm Settling BEFORE sending the dither RPC: PHD2 can emit the "Settling"/"SettleDone"
                // events before SendMessage returns, and if we only set Settling=true afterwards a fast
                // SettleDone would be missed and WaitForSettling would never see a settle in progress.
                Settling = true;
                _stoppedByAra = false;
                var ditherMsgResponse = await SendMessage(ditherMsg);
                if (IsRefusedByOpenRequest(ditherMsgResponse.error?.message)) {
                    // The guider still settles after a guide or dither request that Ara did not see settling (its first
                    // "Settling" had not come yet). That is no fault: the dither goes out when that request has ended.
                    Logger.Info($"Phd2 - {ditherMsgResponse.error!.message}; dithering when it has settled");
                    await WaitForSettling(progress, ct);
                    if (ct.IsCancellationRequested || await GetAppState() != PhdAppState.GUIDING) {
                        // Stopped meanwhile: nothing to dither. A verdict here is the one of the request before.
                        LastDitherFailure = _lastSettleError is null ? GuiderDitherFailure.NotGuiding : GuiderDitherFailure.Rejected;
                        return false;
                    }
                    _lastSettleError = null; // that request's verdict, not this dither's
                    Settling = true;
                    ditherMsgResponse = await SendMessage(ditherMsg);
                }
                if (ditherMsgResponse.error != null) {
                    /* Dither failed */
                    Settling = false;
                    // The guider's own words (ToString() was the PhdError type name — the verdict the
                    // Dither instruction shows the user must be the message).
                    _lastSettleError = string.IsNullOrWhiteSpace(ditherMsgResponse.error.message)
                        ? $"dither refused by the guider (code {ditherMsgResponse.error.code})"
                        : ditherMsgResponse.error.message;
                    LastDitherFailure = GuiderDitherFailure.Rejected;
                    return false;
                }
                await WaitForSettling(progress, ct);
                return true;
            }
            LastDitherFailure = GuiderDitherFailure.NotConnected;
            return false;
        }

        /// <summary>The guiding RMS (arc-seconds) just before a dither, set by the daemon's guider service; a
        /// dither widens its settle tolerance to twice this (at most 4″). Null = unknown, the setting stands.</summary>
        public double? RecentGuideRmsArcsec { get; set; }

        /// <summary>The settle tolerance (arc-seconds) the latest dither asked the guider for.</summary>
        public double LastDitherSettleArcsec { get; private set; }

        /// <summary>The guide image scale: the guider's own reported scale, else the profile's guide optics.</summary>
        public double? GuideImageScale() {
            var settings = profileService.ActiveProfile.GuiderSettings;
            return PixelScale > 0 ? PixelScale : GuidingUnits.ImageScale(settings.GuidePixelSize, settings.GuideFocalLength);
        }

        /// <summary>The profile's dither (main-camera pixels) and settle tolerance (arc-seconds) as the guide-camera
        /// pixels the dither RPC wants, with the tolerance the dither uses in arc-seconds.</summary>
        public (double AmountPx, double SettleArcsec, double SettlePx) DitherInGuidePixels() {
            var profile = profileService.ActiveProfile;
            var settings = profile.GuiderSettings;
            var guideScale = GuideImageScale();
            var mainScale = GuidingUnits.ImageScale(profile.CameraSettings.PixelSize, profile.TelescopeSettings.FocalLength);
            var tolerance = GuidingUnits.SettleToleranceArcsec(settings.SettleArcsec, RecentGuideRmsArcsec);
            return (GuidingUnits.DitherGuidePx(settings.DitherMainPx, mainScale, guideScale), tolerance,
                GuidingUnits.SettleGuidePx(tolerance, guideScale));
        }

        /// <summary>How long a dither waits for a lost guide star to come back before refusing. Static
        /// so tests can shorten it; the default covers the few frames PHD2 needs to re-acquire.</summary>
        public static TimeSpan LostStarDitherWait { get; set; } = TimeSpan.FromSeconds(20);

        /// <summary>Polls the guider while it reports LostLock, up to <see cref="LostStarDitherWait"/>;
        /// returns the state it ended in (Guiding when the star came back).</summary>
        private async Task<string> WaitForStarBackAsync(IProgress<ApplicationStatus> progress, CancellationToken ct) {
            var deadline = DateTime.UtcNow + LostStarDitherWait;
            var state = PhdAppState.LOSTLOCK;
            Logger.Info($"Phd2 - the guide star is lost; waiting up to {LostStarDitherWait.TotalSeconds:F0} s for it before dithering");
            try {
                while (state == PhdAppState.LOSTLOCK && DateTime.UtcNow < deadline) {
                    progress?.Report(new ApplicationStatus { Status = "Guide star lost — waiting for the guider to find it again" });
                    await CoreUtil.Delay(500, ct);
                    state = await GetAppState();
                }
            } finally {
                progress?.Report(new ApplicationStatus { Status = string.Empty });
            }
            Logger.Info(state == PhdAppState.GUIDING ? "Phd2 - the guide star is back; dithering" : $"Phd2 - the guide star did not come back (state {(string.IsNullOrEmpty(state) ? "unknown: the guider did not answer" : state)})");
            return state;
        }

        private async Task WaitForSettling(IProgress<ApplicationStatus> progress, CancellationToken ct) {
            try {
                await Task.Run<bool>(async () => {
                    var elapsed = new TimeSpan();
                    while (Settling == true) {
                        progress?.Report(new ApplicationStatus { Status = Loc.Instance["LblPHD2Settling"] });
                        NoteStartAlive();
                        elapsed += await CoreUtil.Delay(500, ct);

                        var timeout = profileService.ActiveProfile.GuiderSettings.SettleTimeout;
                        if (elapsed.TotalSeconds > (timeout + 10)) {
                            //Failsafe when phd is not sending settlingdone message
                            Notifier.ShowWarning(string.Format(CultureInfo.InvariantCulture, Loc.Instance["LblGuiderNoSettleDone"], timeout));
                            Logger.Warning($"Phd2 - Guider did not send SettleDone message in expected time  ({timeout}s + 10s). Skipping.");
                            _lastSettleError = SettleTimedOutError;
                            Settling = false;
                        }
                    }
                    return true;
                });
            } catch (OperationCanceledException) {
                Settling = false;
            } finally {
                progress?.Report(new ApplicationStatus { Status = string.Empty });
            }
        }

        public async Task<bool> Pause(bool pause, CancellationToken ct) {
            if (Connected) {
                // Send the actual requested state — previously this always sent true, so a resume
                // (pause == false) request never un-paused the guider.
                var msg = new Phd2Pause() { Parameters = new bool[] { pause } };
                await SendMessage(msg);

                if (pause) {
                    var elapsed = new TimeSpan();
                    while (!(AppState?.State == PhdAppState.PAUSED)) {
                        elapsed += await CoreUtil.Delay(500, ct);
                        if (elapsed.TotalSeconds > 60) {
                            //Failsafe when phd is not sending paused message
                            Logger.Warning("Phd2 - Guider did not report PAUSED within 60s. Skipping.");
                            break;
                        }
                    }
                } else {
                    var elapsed = new TimeSpan();
                    while ((AppState?.State == PhdAppState.PAUSED)) {
                        elapsed += await CoreUtil.Delay(500, ct);
                        if (elapsed.TotalSeconds > 60) {
                            //Failsafe when phd is not sending resume message
                            Notifier.ShowWarning(Loc.Instance["LblGuiderNoResume"]/*, ToastNotifications.NotificationsSource.NeverEndingNotification*/);
                            break;
                        }
                    }
                }
            }
            return true;
        }

        private static void CheckPhdError(PhdMethodResponse m) {
            if (IsRefusedByOpenRequest(m.error?.message) || IsRefusedByActiveCapture(m.error?.message)) {
                // Ara asks again when that request or picture has ended, and the caller tells if it is refused then too.
                Logger.Info("PHD2 - " + m.error!.message);
            } else if (m.error != null) {
                Notifier.ShowError(String.Format(CultureInfo.InvariantCulture, Loc.Instance["LblPHDError"], m.error.message, m.error.code));
                Logger.Warning("PHDError: " + m.error.message + " CODE: " + m.error.code);
            }
        }

        public async Task<bool> AutoSelectGuideStar() => await PickGuideStarAsync() is null;

        /// <summary>The guider picks a guide star itself. Null = it did; otherwise why it did not.</summary>
        public async Task<string?> PickGuideStarAsync() {
            if (Connected) {
                var state = await GetAppState();
                if (state != PhdAppState.LOOPING) {
                    var loopMsg = new Phd2Loop();
                    await SendMessage(loopMsg);
                    await Task.Delay(TimeSpan.FromSeconds(5));
                }

                // Wait for at least one exposure to finish
                var exposureDurationResponse = await SendMessage<GetExposureResponse>(new Phd2GetExposure());
                var durationMs = exposureDurationResponse.result;
                await Task.Delay(TimeSpan.FromMilliseconds((durationMs ?? 0) + 1000));

                var findStarMsg = new Phd2FindStar() {
                    Parameters = new Phd2FindStarParameter() {
                        Roi = await GetROI()
                    }
                };

                return ReasonOf(await SendMessage(findStarMsg));
            }
            return NotConnectedText;
        }

        private async Task<int[]> GetROI() {
            if (profileService.ActiveProfile.GuiderSettings.PHD2ROIPct < 100) {
                var cameraSize = new Phd2GetCameraFrameSize();
                var size = await SendMessage<GetCameraFrameSizeResponse>(cameraSize);
                if (size.result.Count == 2) {
                    int width = size.result[0];
                    int height = size.result[1];
                    double pct = profileService.ActiveProfile.GuiderSettings.PHD2ROIPct / 100d;

                    int halfWidth = width / 2;
                    int halfHeight = height / 2;

                    int roiX = (int)(halfWidth - halfWidth * pct);
                    int roiY = (int)(halfHeight - halfHeight * pct);
                    int roiWidth = (int)(width * pct);
                    int roiHeight = (int)(height * pct);

                    return [roiX, roiY, roiWidth, roiHeight];
                }
            }
            return null;
        }

        public async Task<LockPosition> GetLockPosition() {
            return await GetLockPositionInternal(5000);
        }

        private async Task<LockPosition> GetLockPositionInternal(
            int receiveTimeout = 0) {
            var msg = new Phd2GetLockPosition();
            var lockPositionResponse = await SendMessage<GetLockPositionResponse>(
                msg,
                receiveTimeout);
            if (lockPositionResponse?.result != null && lockPositionResponse.result.Count == 2) {
                return new LockPosition(lockPositionResponse.result[0], lockPositionResponse.result[1]);
            }
            return null;
        }

        /// <summary>
        /// Phase 3 (§7) helper: PHD2's listener emits the "Version" event right after the
        /// TCP socket opens, but it's not necessarily available the instant <c>_tcs.Task</c>
        /// completes. This polls <see cref="Version"/> with a short cap so the connect path
        /// has a useful value to log without blocking the user indefinitely if the event
        /// never arrives (network issues, broken upstream impl, etc.).
        /// </summary>
        private async Task WaitForVersionAsync(int maxWaitMs, CancellationToken token) {
            const int pollIntervalMs = 50;
            var elapsed = 0;
            while (Version == null && elapsed < maxWaitMs && !token.IsCancellationRequested) {
                try {
                    await Task.Delay(pollIntervalMs, token).ConfigureAwait(false);
                } catch (TaskCanceledException) {
                    return;
                }
                elapsed += pollIntervalMs;
            }
        }

        private async Task<string> GetAppState(
            int receiveTimeout = 0) {
            var msg = new Phd2GetAppState();
            var appStateResponse = await SendMessage(
                msg,
                receiveTimeout);
            var state = appStateResponse?.result?.ToString();
            // The guider's own answer wins over the event-fed state: some transitions send no event
            // that sets it (a stop while settling with the star lost sends only SettleDone, and the
            // state said LostLock for good, rig 2026-11-04). The liveness ping asks every few seconds.
            if (!string.IsNullOrEmpty(state) && state != AppState?.State) {
                if (state == PhdAppState.STOPPED) {
                    _starSelectedWhileLooping = false;
                }
                AppState = new PhdEventAppState() { State = state };
            }
            return state;
        }

        /// <summary>
        /// §63.3 liveness probe — a bounded <c>get_app_state</c> round-trip on a fresh
        /// per-call RPC connection (independent of the event-stream socket, so a daemon
        /// whose event socket is still open but whose RPC dispatch is wedged fails this).
        /// True = the daemon answered within the timeout; false = any failure.
        /// </summary>
        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "A liveness probe's only job is to answer up-or-down; any transport/protocol fault (socket, IO, timeout, malformed reply) means down, never a throw into the poll loop.")]
        public async Task<bool> PingAsync(int receiveTimeout = 5000) {
            try {
                var state = await GetAppState(receiveTimeout).ConfigureAwait(false);
                return state != null;
            } catch (Exception) {
                return false;
            }
        }

        private Task<bool> WaitForAppState(
            string targetState,
            CancellationToken ct,
            int receiveTimeout = 0) {
            return Task.Run(async () => {
                // Honor receiveTimeout as an overall deadline so a guider that never reaches targetState
                // (e.g. StopCapture's wait for STOPPED) can't hang the abort path forever. A linked CTS
                // trips on either the caller's cancellation or the deadline.
                using var deadlineCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                if (receiveTimeout > 0) {
                    deadlineCts.CancelAfter(receiveTimeout);
                }
                var token = deadlineCts.Token;
                try {
                    var state = await GetAppState(receiveTimeout);
                    while (state != targetState) {
                        await Task.Delay(1000, token);
                        state = await GetAppState(receiveTimeout);
                    }
                    return true;
                } catch (OperationCanceledException) {
                    return false;
                }
            });
        }

        public Task<bool> StartGuiding(bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken ct) {
            return StartGuiding(forceCalibration, StartsEnded, progress, ct);
        }

        /// <param name="startsEnded"><see cref="StartsEnded"/> from when the start was asked for, before any preparation.</param>
        /// <param name="leaveGuidingAlone">A guider that guides goes on, also when a new calibration is wanted.</param>
        public Task<bool> StartGuiding(bool forceCalibration, int startsEnded, IProgress<ApplicationStatus> progress, CancellationToken ct,
                bool leaveGuidingAlone = false) {
            return StartGuidingPrivate(forceCalibration && !leaveGuidingAlone, forceCalibration, true, startsEnded, progress, ct);
        }

        private async Task<bool> StartGuidingPrivate(bool stopGuidingToCalibrate, bool forceCalibration, bool waitForSettle, int startsEnded, IProgress<ApplicationStatus> progress, CancellationToken ct) {
            var calibrations = Volatile.Read(ref _calibrationsCompleted);
            // A second start waits for the first; it then finds the guider guiding (or tries again with its own error).
            if (!await EnterStartGateAsync(ct)) {
                _lastStartFailure = GuiderStartFailure.Other;
                _lastStartError = "an earlier start of guiding is still running";
                Logger.Warning($"Phd2 - Start guiding failed: {_lastStartError}");
                return false;
            }
            string? error = null;
            bool ok;
            try {
                _runStartError = null;
                _runStartFailure = GuiderStartFailure.None;
                LastStartFoundItGuiding = false;
                using var givenUp = CancellationTokenSource.CreateLinkedTokenSource(ct);
                _startGivenUp = (reason, failure) => {
                    if (_runStartError is not null) {
                        return; // the first reason is the real one; what follows comes from ending the request
                    }
                    _runStartFailure = failure;
                    _runStartError = reason;
                    try { givenUp.Cancel(); } catch (ObjectDisposedException) { }
                };
                if (startsEnded != StartsEnded) {
                    GiveUpStart(GuidingWasStopped, GuiderStartFailure.Stopped); // ended while it waited for its turn
                }
                try {
                    // The guider gave up (e.g. "Stopped capturing", its camera not connected): stop at once
                    // instead of waiting out the 30 s guide-star timeout.
                    ok = await StartGuidingCore(stopGuidingToCalibrate, forceCalibration, calibrations, waitForSettle, progress, givenUp.Token) && _runStartError is null;
                } catch (OperationCanceledException) when (!ct.IsCancellationRequested && _runStartError is not null) {
                    ok = false;
                } finally {
                    _startArmed = false;
                    _startGivenUp = null;
                }
                if (!ok && !ct.IsCancellationRequested) {
                    await EndOpenGuideRequestAsync();
                }
                error = ok ? null : _runStartError;
                _lastStartFailure = ok ? GuiderStartFailure.None : _runStartError is null ? GuiderStartFailure.Other : _runStartFailure;
                _lastStartError = error;
            } finally {
                _startGate.Release();
            }
            if (!ok && error is not null) {
                Logger.Warning($"Phd2 - Start guiding failed: {error}");
            }
            return ok;
        }

        /// <param name="stopGuidingToCalibrate">A guider that guides is stopped for the new calibration.</param>
        /// <param name="calibrations"><see cref="_calibrationsCompleted"/> from when the start was asked for.</param>
        private async Task<bool> StartGuidingCore(bool stopGuidingToCalibrate, bool forceCalibration, int calibrations, bool waitForSettle, IProgress<ApplicationStatus> progress, CancellationToken ct) {
            if (!Connected) {
                _runStartError ??= NotConnectedText;
                return false;
            }

            string state = await GetAppState();
            if (state == PhdAppState.GUIDING) {
                // A calibration that completed while this start waited for its turn is the new one it wants.
                if (!stopGuidingToCalibrate || calibrations != Volatile.Read(ref _calibrationsCompleted)) {
                    Logger.Info("Phd2 - App is already guiding. Skipping start guiding");
                    LastStartFoundItGuiding = true;
                    return true;
                }
                Logger.Info("Phd2 - App is guiding, and a new calibration is wanted: stopping it first");
                await StopGuiding(ct);
                state = await GetAppState();
                if (state == PhdAppState.GUIDING) {
                    _runStartError ??= "guiding did not stop for the new calibration";
                    return false;
                }
            }

            if (state == PhdAppState.LOSTLOCK) {
                Logger.Info("Phd2 - App has lost guide star and needs to stop before starting guiding again");
                await StopGuiding(ct);
            }

            if (state == PhdAppState.CALIBRATING) {
                // Nobody in this daemon waits for it (one start at a time): the daemon or the link came back during it.
                Logger.Info("Phd2 - App is already calibrating. Waiting for calibration to finish");
                _guideRequestOpen = true;
                _startArmed = true;
                NoteCalibrationProgress();
                state = await WaitForCalibrationFinished(progress, ct);
                _startArmed = false;
                if (state == PhdAppState.CALIBRATING) {
                    return false; // it made no progress; the reason is set
                }
                if (state == PhdAppState.GUIDING) {
                    if (waitForSettle) {
                        // The guider's first "Settling" event comes a guide frame after "Guiding", so mark it here. Marked
                        // first and checked second: a SettleDone in between clears the open request before the mark.
                        Settling = true;
                        if (!_guideRequestOpen) {
                            Settling = false;
                        }
                        await WaitForSettling(progress, ct);
                    }
                    return true; // on a calibration made just now, so a wanted calibration is there too
                }
            }

            int retries = 1;
            int maxRetries = profileService.ActiveProfile.GuiderSettings.AutoRetryStartGuiding ? 3 : 1;
            var retryAfterSeconds = TimeSpan.FromSeconds(profileService.ActiveProfile.GuiderSettings.AutoRetryStartGuidingTimeoutSeconds);
            while (!ct.IsCancellationRequested) {
                if (!await TryStartGuideCommand(forceCalibration, progress, ct)) {
                    return false;
                }

                var starSelected = await WaitForStarSelected(progress, ct);
                if (starSelected) {
                    if (await WaitForGuidingStarted(progress, retryAfterSeconds, ct)) {
                        // Guiding has been started successfully in time
                        // Disarm: only errors before this point (star pick, calibration, the guider giving up) fail the
                        // start; a settle timeout from here on is the settle verdict, the guider is still guiding.
                        _startArmed = false;
                        // Wait for phd2 to settle and exit
                        if (waitForSettle) {
                            await WaitForSettling(progress, ct);
                        }
                        return true;
                    }
                    if (_runStartError is not null) {
                        return false; // the calibration made no progress
                    }
                }
                retries += 1;

                if (retries > maxRetries) {
                    // Max number of unsuccessful retries exceeded. Exit.
                    Logger.Warning($"Phd2 - Start guiding has failed after {maxRetries} retries");
                    _runStartError ??= starSelected
                        ? string.Create(CultureInfo.InvariantCulture, $"guiding did not begin in {retryAfterSeconds.TotalSeconds:0} s")
                        : "the guider found no guide star";
                    return false;
                }

                Logger.Warning($"Phd2 - Start guiding has timed out after {retryAfterSeconds.TotalSeconds}s. Retrying to start guiding. Attempt {retries} / {maxRetries}");
                progress?.Report(new ApplicationStatus { Status = Loc.Instance["LblStartGuiding"], Status2 = Loc.Instance["LblPHD2StartGuidingTimeoutRetry"], Progress2 = retries, MaxProgress2 = maxRetries, ProgressType2 = ApplicationStatus.StatusProgressType.ValueOfMaxValue });

                await Task.Delay(1000, ct); // 1000ms sleep between retries

                // Our own stop makes PHD2 answer with a SettleDone "Stopped capturing": not the guider giving up.
                await EndOpenGuideRequestAsync(); // the guider refuses the next guide until this one is ended

                await Task.Delay(5000, ct); // 5000ms sleep between retries
            }
            return false;
        }

        private Task RestartForLostShiftLock() {
            return Task.Run(async () => {
                await this.StopGuiding(CancellationToken.None);

                // Don't wait for settling when restarting due to lost lock shift, which should minimize downtime
                if (!await StartGuidingPrivate(false, false, false, StartsEnded, null, CancellationToken.None)) {
                    Notifier.ShowError(Loc.Instance["LblRestartGuidingAfterLostShiftLockFailed"]);
                    Logger.Error("Failed to restart guiding after lost shift lock");
                    return;
                }

                if (!await SetShiftRate(ShiftRate, CancellationToken.None)) {
                    Notifier.ShowError(Loc.Instance["LblPhd2GuiderRestartShiftLockFailed"]);
                    Logger.Error("Failed to set shift rate after lost shift lock");
                } else {
                    Notifier.ShowInformation(Loc.Instance["LblPhd2GuiderRestartShiftLockSuccess"]);
                    Logger.Info("Successfully restarted shift lock after losing it");
                }
            });
        }

        private async Task<bool> WaitForStarSelected(IProgress<ApplicationStatus> progress, CancellationToken ct) {
            var lockPos = await GetLockPositionInternal(5000);
            if (lockPos == null) {
                using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                var timeoutTime = TimeSpan.FromSeconds(30);
                timeoutCts.CancelAfter(timeoutTime);
                try {
                    while (lockPos == null) {
                        NoteStartAlive();
                        await Task.Delay(1000, timeoutCts.Token);
                        lockPos = await GetLockPositionInternal(5000);
                    }
                    return true;
                } catch (OperationCanceledException) {
                    if (ct.IsCancellationRequested) {
                        throw;
                    } else {
                        //After {timeoutTime.TotalSeconds} the state is still in looping or stopped state, so selecting a guide star has failed
                        Logger.Error($"Failed to select guide star after {timeoutTime.TotalSeconds} seconds");
                        return false;
                    }
                }
            }
            return true;
        }

        private async Task<bool> TryStartGuideCommand(bool forceCalibration, IProgress<ApplicationStatus> progress, CancellationToken ct) {
            await WaitForSettling(progress, ct);
            ct.ThrowIfCancellationRequested(); // the wait above ends quietly when cancelled

            // The guider refuses "guide" with "all equipment must be connected first" when its camera or mount
            // dropped (#1875, 2026-11-13: three pauses). Connect it here; a failure shows in the guide reply.
            await EnsurePHD2EquipmentConnected().ConfigureAwait(false);

            var guideMsg = new Phd2Guide() {
                Parameters = new Phd2GuideParameter() {
                    Settle = new Phd2Settle() {
                        Pixels = GuidingUnits.SettleGuidePx(profileService.ActiveProfile.GuiderSettings.SettleArcsec, GuideImageScale()),
                        Time = profileService.ActiveProfile.GuiderSettings.SettleTime,
                        Timeout = profileService.ActiveProfile.GuiderSettings.SettleTimeout
                    },
                    Recalibrate = forceCalibration,
                    Roi = await GetROI()
                }
            };

            Logger.Info($"Phd2 - Requesting to start guiding. Recalibrate: {forceCalibration}");

            // Armed after the wait above, so an earlier dither's failed settle is not taken for this start's.
            _stoppedByAra = false;
            NoteCalibrationProgress();
            _guideRequestOpen = true;
            _startArmed = true;
            var guideMsgResponse = await SendMessage(guideMsg);
            if (IsRefusedByOpenRequest(guideMsgResponse.error?.message)) {
                // A calibration that failed while nobody waited for it (a daemon restart) left its request open in the
                // guider, which then refuses every start until it is stopped.
                Logger.Warning("Phd2 - the guider still holds an earlier guide request; stopping it and asking again");
                _startArmed = false;
                await EndOpenGuideRequestAsync();
                ct.ThrowIfCancellationRequested();
                _stoppedByAra = false;
                _guideRequestOpen = true;
                _startArmed = true;
                guideMsgResponse = await SendMessage(guideMsg);
            }
            if (guideMsgResponse.error == null) {
                await TryRefreshShiftLockParams();
                return true;
            }
            _guideRequestOpen = false; // refused: there is no request to end
            _runStartError ??= string.IsNullOrWhiteSpace(guideMsgResponse.error.message) ? null : guideMsgResponse.error.message;
            return false;
        }

        private async Task<bool> TryRefreshShiftLockParams() {
            var getShiftLockParamsMsg = new Phd2GetLockShiftParams();
            Logger.Trace($"Phd2 - Requesting shift lock params");

            try {
                var getShiftLockParamsResponse = await SendMessage<GetLockShiftParamsResponse>(getShiftLockParamsMsg);
                if (getShiftLockParamsResponse.error != null) {
                    Logger.Error($"Failed to get shift lock params. Code={getShiftLockParamsResponse.error.code}, Message={getShiftLockParamsResponse.error.message}");
                    return false;
                }

                var result = getShiftLockParamsResponse.result;
                if (result.Enabled) {
                    if (result.Units == "pixels/hr") {
                        var raShiftRate = result.Rate[0] * PixelScale / 3600.0d;
                        var decShiftRate = result.Rate[1] * PixelScale / 3600.0d;
                        ShiftRate = SiderealShiftTrackingRate.Create(raShiftRate, decShiftRate);
                    } else {
                        // already arcsec/hr, convert to deg/hr
                        var raShiftRate = result.Rate[0] / 3600.0d;
                        var decShiftRate = result.Rate[1] / 3600.0d;
                        ShiftRate = SiderealShiftTrackingRate.Create(raShiftRate, decShiftRate);
                    }
                    ShiftRateAxis = result.Axes;
                    ShiftEnabled = true;
                } else {
                    ShiftEnabled = false;
                }
                return true;
            } catch (Exception e) {
                ShiftEnabled = false;
                Logger.Error("Failed to get shift lock parameters", e);
                return false;
            }
        }

        public async Task<bool> StopGuiding(CancellationToken ct) => (await StopGuidingAsync(ct)).Outcome == GuiderStopOutcome.Stopped;

        /// <summary><see cref="StopGuiding"/>, and why it did not stop anything. A cancel ends the wait only: the stop was sent.</summary>
        public async Task<GuiderStop> StopGuidingAsync(CancellationToken ct) {
            if (!Connected) {
                return new(GuiderStopOutcome.NotConnected, NotConnectedText);
            }
            try {
                string state = await GetAppState(3000);
                if (state != PhdAppState.GUIDING && state != PhdAppState.CALIBRATING && state != PhdAppState.LOSTLOCK) {
                    if (string.IsNullOrEmpty(state)) {
                        Logger.Warning("Phd2 - Stop Guiding skipped, as the guider did not say its state");
                        return new(GuiderStopOutcome.StateNotKnown, "the guider did not say whether it is guiding");
                    }
                    Logger.Info($"Phd2 - Stop Guiding skipped, as the app is already in state {state}");
                    return new(GuiderStopOutcome.WasNotGuiding);
                }
                return await StopCaptureForReason(ct) is { } reason ? new(GuiderStopOutcome.Failed, reason) : new(GuiderStopOutcome.Stopped);
            } catch (IOException ee) // communication error with phd2
              {
                Logger.Error(ee);
                return new(GuiderStopOutcome.Failed, ee.Message);
            }
        }

        private async Task<bool> StopCapture(CancellationToken token, bool notifyOnError = true) =>
            await StopCaptureForReason(token, notifyOnError) is null;

        /// <summary>Null = the guider says that it stopped; otherwise why not.</summary>
        private async Task<string?> StopCaptureForReason(CancellationToken token, bool notifyOnError = true) {
            if (!Connected) {
                return NotConnectedText;
            }
            _stoppedByAra = true;
            var stopCapture = new Phd2StopCapture();
            var stopCaptureResult = await SendMessage<GenericPhdMethodResponse>(
                stopCapture,
                10000, notifyOnError); // triage: reported deadlock hanging of phd2+nina - 10s timeout

            if (stopCaptureResult == null || stopCaptureResult.error != null) {
                return ReasonOf(stopCaptureResult);
            }

            return await WaitForAppState(
                PhdAppState.STOPPED,
                token,
                10000)  // triage: reported deadlock hanging of phd2+nina - 10s timeout
                ? null : "the guider did not say in 10 s that it stopped";
        }

        public bool CanClearCalibration => true;

        public bool CanSetShiftRate => true;

        public bool CanGetLockPosition => true;

        private bool shiftEnabled;
        public bool ShiftEnabled {
            get => shiftEnabled;
            private set {
                shiftEnabled = value;
                RaisePropertyChanged();
            }
        }

        private SiderealShiftTrackingRate shiftRate = SiderealShiftTrackingRate.Disabled;
        public SiderealShiftTrackingRate ShiftRate {
            get => shiftRate;
            private set {
                shiftRate = value;
                RaisePropertyChanged();
            }
        }

        private string? shiftRateAxis;
        private IPAddress? phd2Ip;

        public string? ShiftRateAxis {
            get => shiftRateAxis;
            private set {
                shiftRateAxis = value;
                RaisePropertyChanged();
            }
        }

        public async Task<bool> ClearCalibration(CancellationToken ct) {
            if (Connected) {
                var clearMessage = new Phd2ClearCalibration() {
                    Parameters = new string[] { "Both" }
                };
                var clearGuidance = await SendMessage<GenericPhdMethodResponse>(clearMessage, LiveRpcTimeoutMs, notifyOnError: false);

                if (clearGuidance == null || clearGuidance.error != null) {
                    return false;
                }

                await Task.Delay(100, ct); // give time for PHD2 to clear the guidance
                return true;
            }
            return false;
        }

        /// <summary>#1156 — connect-time and equipment RPCs wait this long, not the 60 s default:
        /// a daemon that does not answer `get_connected` or `set_connected` in 15 s is not
        /// going to, and the connect handshake should fail that step, not hang the connect.</summary>
        public const int EquipmentRpcTimeoutMs = 15000;

        /// <summary>One connect-time init step. Cancellation propagates (the connect was
        /// abandoned); any other fault is logged with the step name and reported as false.</summary>
        private static async Task<bool> TryInitStepAsync(string step, Func<Task> run) {
            try {
                await run().ConfigureAwait(false);
                return true;
            } catch (OperationCanceledException) {
                throw;
            } catch (Exception ex) {
                Logger.Warning($"PHD2 connect — init step '{step}' failed, continuing with the rest: {ex.Message}");
                return false;
            }
        }

        private static Task<bool> TryInitStepAsync(string step, Func<Task<bool>> run) =>
            TryInitStepAsync(step, async () => { await run().ConfigureAwait(false); });

        public Task<GenericPhdMethodResponse> SendMessage(Phd2Method msg, int receiveTimeout = 60000) {
            return SendMessage<GenericPhdMethodResponse>(msg, receiveTimeout);
        }

        /// <param name="notifyOnError">false for a read whose refusal is expected and handled by the caller
        /// (#1364's live view polls fields the guider refuses while it has no camera or image): the
        /// refusal is returned in <c>error</c> without raising <see cref="Notifier.ShowError"/>, which
        /// would post an inbox Error on every poll.</param>
        public async Task<T> SendMessage<T>(Phd2Method msg, int receiveTimeout = 60000, bool notifyOnError = true) where T : PhdMethodResponse {
            try {
                var serializedMessage = JsonConvert.SerializeObject(msg, new JsonSerializerSettings() { NullValueHandling = NullValueHandling.Ignore });
                Logger.Debug($"Phd2 - Sending message '{serializedMessage}'");

                using var client = new TcpClient() {
                    ReceiveTimeout = receiveTimeout,
                    SendTimeout = receiveTimeout,
                    NoDelay = true,
                };

                await client.ConnectAsync(phd2Ip, profileService.ActiveProfile.GuiderSettings.PHD2ServerPort);
                var stream = client.GetStream();
                var data = Encoding.ASCII.GetBytes(serializedMessage + Environment.NewLine);

                await stream.WriteAsync(data);

                using var reader = new StreamReader(stream, Encoding.UTF8);
                string line;

                // TcpClient.ReceiveTimeout only governs *synchronous* reads — it does nothing for
                // ReadLineAsync. Without an explicit token a guider that never returns a matching
                // response (wrong id, or silent) would hang this call — and the connect handshake —
                // forever. Bound the wait so a non-responsive guider fails the call instead.
                using var cts = new CancellationTokenSource(receiveTimeout > 0 ? receiveTimeout : 60000);

                while ((line = await reader.ReadLineAsync(cts.Token).ConfigureAwait(false)) != null) {
                    var o = ParseGuiderLine(line);
                    string phdevent = "";
                    var t = o.GetValue("id", StringComparison.Ordinal);
                    if (t != null) {
                        phdevent = t.ToString();
                    }
                    if (phdevent == msg.Id) {
                        Logger.Debug($"Phd2 - Received message answer '{line}'");
                        var response = o.ToObject<T>();
                        if (notifyOnError) {
                            CheckPhdError(response);
                        } else if (response?.error != null) {
                            Logger.Debug($"Phd2 - {msg.Method} refused (expected, not notified): {response.error.message}");
                        }
                        return response!;
                    }
                }
            } catch (Exception ex) {
                Logger.Error("Phd2 error while sending messge", ex);
            }

            var genericError = Activator.CreateInstance<T>();
            genericError.id = msg.Id.ToString();
            genericError.error = new PhdError() { code = NoAnswerCode, message = "Unable to get response from phd2" };
            return genericError;
        }

        /// <summary>A reply line as JSON, repairing the one malformation a shipped guider is known to
        /// produce: openastro-guider 2.1.0 answers <c>guiding_assistant_apply</c> with bare names in the
        /// array (<c>{"applied":[exposure,min_move_ra]}</c>). Left alone, the parse failed and Ara
        /// reported "Unable to get response from phd2" although the guider had applied every value
        /// (2026-10-18), so the profile fell out of step with the guider. The repair runs only after a
        /// strict parse has failed.</summary>
        private static JObject ParseGuiderLine(string line) {
            try {
                return JObject.Parse(line);
            } catch (Newtonsoft.Json.JsonReaderException) {
                var repaired = QuoteBareNames(line);
                if (repaired == line) {
                    throw;
                }
                Logger.Warning("Phd2 - reply was not valid JSON; parsed after quoting bare names: " + line);
                return JObject.Parse(repaired);
            }
        }

        private static readonly System.Text.RegularExpressions.Regex BareName = new(
            @"(?<=[\[,]\s*)(?!(?:true|false|null)\b)([A-Za-z_][A-Za-z0-9_]*)(?=\s*[,\]])",
            System.Text.RegularExpressions.RegexOptions.CultureInvariant | System.Text.RegularExpressions.RegexOptions.Compiled);

        /// <summary>Quotes bare identifiers that stand as array elements. Pure — unit-tested.</summary>
        public static string QuoteBareNames(string line) => BareName.Replace(line, "\"$1\"");

        public async Task<bool> SetShiftRate(SiderealShiftTrackingRate shiftTrackingRate, CancellationToken ct) {
            if (!shiftTrackingRate.Enabled) {
                return await StopShifting(ct);
            }

            ShiftRate = shiftTrackingRate;
            double raArcsecPerHour = shiftTrackingRate.RAArcsecsPerHour;
            double decArcsecPerHour = shiftTrackingRate.DecArcsecsPerHour;
            Logger.Info($"Setting shift rate to RA={raArcsecPerHour}, Dec={decArcsecPerHour}");
            try {
                var setLockShiftMsg = new Phd2SetLockShiftParams() {
                    Parameters = new Phd2SetLockShiftParamsParameter() {
                        Axes = "RA/Dec",
                        Units = "arcsec/hr",
                        Rate = [raArcsecPerHour, decArcsecPerHour]
                    }
                };
                var lockShiftResponse = await SendMessage(setLockShiftMsg);
                if (lockShiftResponse.error != null) {
                    Logger.Error($"Failed to set shift rate to RA={raArcsecPerHour}, Dec={decArcsecPerHour}. Code={lockShiftResponse.error.code}, Message={lockShiftResponse.error.message}");
                    return false;
                }

                var setLockShiftEnabledMsg = new Phd2SetLockShiftEnabled() {
                    Parameters = new bool[] { true }
                };
                var setLockShiftEnabledResponse = await SendMessage(setLockShiftEnabledMsg);
                if (setLockShiftEnabledResponse.error != null) {
                    Logger.Error($"Failed to enable lock shift. Code={lockShiftResponse.error.code}, Message={lockShiftResponse.error.message}");
                    return false;
                }

                _ = TryRefreshShiftLockParams();
                return true;
            } catch (Exception e) {
                Logger.Error("Failed to set shift rate", e);
                return false;
            }
        }

        public async Task<bool> StopShifting(CancellationToken ct) {
            Logger.Info($"Stop shifting");
            try {
                if (!Connected || !ShiftEnabled) {
                    return true;
                }

                var setLockShiftEnabledMsg = new Phd2SetLockShiftEnabled() {
                    Parameters = new bool[] { false }
                };
                var setLockShiftEnabledResponse = await SendMessage(setLockShiftEnabledMsg);
                if (setLockShiftEnabledResponse.error != null) {
                    Logger.Error($"Failed to disable lock shift. Code={setLockShiftEnabledResponse.error.code}, Message={setLockShiftEnabledResponse.error.message}");
                    return false;
                }

                _ = TryRefreshShiftLockParams();
                return true;
            } catch (Exception e) {
                Logger.Error("Failed to disable shift", e);
                return false;
            }
        }

        public void Disconnect() {
            initialized = false;
            phd2Ip = null;
            GuidingAssistantActive = false;
            try { _clientCTS?.Cancel(); } catch { }
        }

        private async Task ProcessEvent(string phdevent, JObject message) {
            switch (phdevent) {
                case "Resumed": {
                        RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "resumed" });
                        break;
                    }
                case "Version": {
                        Version = message.ToObject<PhdEventVersion>();
                        break;
                    }
                case "AppState": {
                        AppState = message.ToObject<PhdEventAppState>();
                        if (AppState?.State == PhdAppState.STOPPED) {
                            GuidingAssistantActive = false;
                        }
                        _starSelectedWhileLooping = AppState?.State == PhdAppState.SELECTED;
                        break;
                    }
                case "GuideStep": {
                        _starSelectedWhileLooping = false;
                        _cameraDropped = false;
                        AppState = new PhdEventAppState() { State = "Guiding" };
                        var step = message.ToObject<PhdEventGuideStep>();
                        GuideEvent?.Invoke(this, step);
                        break;
                    }
                case "GuidingDithered": {
                        GuidingDithered = message.ToObject<PhdEventGuidingDithered>();
                        RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "dithered", Dx = GuidingDithered?.dx, Dy = GuidingDithered?.dy });
                        break;
                    }
                case "SettleBegin": {
                        // #2072: sent once when a guide or dither settle starts. For a guiding start it follows
                        // StartGuiding before the run's first GuideStep, so the PA residual knows the settle is on.
                        RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "settle_begin" });
                        break;
                    }
                case "Settling": {
                        var settleInfo = message.ToObject<PhdEventSettling>();
                        Settling = true;
                        Logger.Debug($"PHD2 settling started. Time: {settleInfo.Time}, Distance: {settleInfo.Distance}");
                        RaiseMarker(new PhdGuiderMarkerEventArgs {
                            Kind = "settling", Distance = settleInfo?.Distance, TimeSec = settleInfo?.Time, SettleTimeSec = settleInfo?.SettleTime,
                        });
                        break;
                    }
                case "SettleDone": {
                        GuidingDithered = null;
                        var settleDone = message.ToObject<PhdEventSettleDone>();
                        // Record the outcome BEFORE clearing Settling: Dither() reads it as soon
                        // as WaitForSettling sees the flag drop.
                        _lastSettleError = string.IsNullOrEmpty(settleDone?.Error) ? null : settleDone!.Error;
                        _guideRequestOpen = false; // every guide and dither request ends with exactly one SettleDone
                        var ownStop = _lastSettleError is not null && IsAnswerToOwnStop(_lastSettleError);
                        if (_lastSettleError is not null && _startArmed) {
                            if (ownStop) {
                                GiveUpStart(GuidingWasStopped, GuiderStartFailure.Stopped);
                            } else {
                                GiveUpStart(_lastSettleError, GuiderStartFailure.Other);
                            }
                        }
                        Settling = false;
                        // A successful SettleDone carries Error "" from the guider, not null: the night of
                        // 2026-10-16 logged 46 empty "PHD2 error:" lines, each escalated to a warning.
                        if (ownStop) {
                            Logger.Info($"PHD2 - the guide request ended because Ara stopped the guider: {settleDone!.Error}");
                        } else if (_cameraDropped && !string.IsNullOrEmpty(settleDone?.Error)) {
                            // The request ended with the camera (#1871): the drop is told once, as the camera's fault.
                            Logger.Warning("PHD2 - the guide request ended with the guide camera: " + settleDone.Error);
                        } else if (!string.IsNullOrEmpty(settleDone.Error)) {
                            Logger.Error("PHD2 error:" + settleDone.Error);
                            Notifier.ShowExternalWarning(settleDone.Error, Loc.Instance["LblPhd2Warning"]);
                        } else {
                            Logger.Debug("PHD2 settle completed");
                        }
                        RaiseMarker(new PhdGuiderMarkerEventArgs {
                            Kind = "settle_done", Status = settleDone?.Status,
                            Error = string.IsNullOrEmpty(settleDone?.Error) ? null : settleDone!.Error,
                        });
                        break;
                    }
                case "Paused": {
                        AppState = new PhdEventAppState() { State = "Paused" };
                        RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "paused" });
                        break;
                    }
                case "GuidingAssistantProgress":
                case "GuidingAssistantDone": {
                        // #1364 item 4 — the headless Guiding Assistant (openastro-guider #83): one
                        // Progress per unguided sample / backlash step, then Done. Both carry the status
                        // object; the marker relays only state and error, so the payload stays small.
                        // The figures are read with guiding_assistant_get_status (the client's dialog
                        // polls it; a WS subscriber can use these kinds as its cue to re-read).
                        var state = message["state"]?.ToString();
                        var error = message["error"]?.ToString();
                        // The guider's own events keep the run flag honest when nothing polls get_status
                        // (the dialog closed mid-run, or a run started from the guider's page): Progress
                        // means running, Done means over, whatever the RPCs last said.
                        GuidingAssistantActive = phdevent == "GuidingAssistantProgress"
                            && (string.IsNullOrEmpty(state) || IsGuidingAssistantRunning(state));
                        RaiseMarker(new PhdGuiderMarkerEventArgs {
                            Kind = phdevent == "GuidingAssistantDone" ? "guiding_assistant_done" : "guiding_assistant_progress",
                            State = string.IsNullOrEmpty(state) ? null : state,
                            Error = string.IsNullOrEmpty(error) ? null : error,
                        });
                        break;
                    }
                case "StartCalibration": {
                        AppState = new PhdEventAppState() { State = "Calibrating" };
                        Calibration = null;
                        NoteCalibrationProgress();
                        BeginCalibrationRun();
                        RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "calibration_started" });
                        break;
                    }
                case "Calibrating": {
                        // One step of a leg; the Live tab shows "North step 7 · 11.9 px" while the
                        // guider's own page only says "guiding" (2026-10-16).
                        var step = message.ToObject<PhdEventCalibrating>();
                        Calibration = step;
                        NoteCalibrationProgress(step: true);
                        RecordCalibrationStep(step);
                        if (AppState?.State != "Calibrating") {
                            AppState = new PhdEventAppState() { State = "Calibrating" };
                        }
                        RaiseMarker(new PhdGuiderMarkerEventArgs {
                            Kind = "calibrating", Direction = step?.Direction, Distance = step?.Distance, Frame = step?.Step,
                            Dx = step?.Dx, Dy = step?.Dy,
                        });
                        FrameArrived?.Invoke(this, new GuiderFrameEventArgs(null));
                        break;
                    }
                case "LoopingExposures": {
                        // PHD2's own get_app_state says "Selected" while looping with a star chosen; its
                        // per-frame LoopingExposures event carries no such distinction, so without the flag
                        // every frame put the state back to "Looping" and a tap never read "Star selected"
                        // (#1364 tap item, 2026-10-18).
                        AppState = new PhdEventAppState() { State = _starSelectedWhileLooping ? PhdAppState.SELECTED : PhdAppState.LOOPING };
                        if (message.ToObject<PhdEventLoopingExposures>() is { } loop) {
                            FrameArrived?.Invoke(this, new GuiderFrameEventArgs(loop.Frame));
                        }
                        break;
                    }
                case "LoopingExposuresStopped": {
                        _starSelectedWhileLooping = false;
                        AppState = new PhdEventAppState() { State = "Stopped" };
                        // Nothing runs with the loop stopped: an assistant run that ended without its Done
                        // event (a link blip, a guider-side abort) must not keep the flag for the night.
                        GuidingAssistantActive = false;
                        // A calibration abandoned by stopping the loop sends no CalibrationFailed.
                        Calibration = null;
                        AbandonCalibrationRun(CalibrationStoppedText);
                        LoopStopped?.Invoke(this, EventArgs.Empty);
                        break;
                    }
                case "CalibrationComplete": {
                        Interlocked.Increment(ref _calibrationsCompleted);
                        Calibration = null;
                        EndCalibrationRun("complete", null);
                        RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "calibration_complete" });
                        break;
                    }
                case "CalibrationFailed": {
                        Calibration = null;
                        var reason = message["Reason"]?.ToString();
                        if (IsCalibrationStoppedOnPurpose(reason)) {
                            // Sent for every stop during a calibration. It is not a failure: the GuidingStopped and
                            // SettleDone that follow end the run and the request.
                            AbandonCalibrationRun(CalibrationStoppedText);
                            break;
                        }
                        EndCalibrationRun("failed", reason);
                        if (_startArmed) {
                            // The guider's request stays open after a failed calibration and no SettleDone comes, so
                            // this is the only word of it (rig night 2026-12-15: 301 s of silence).
                            GiveUpStart(string.IsNullOrWhiteSpace(reason) ? "calibration failed" : reason,
                                IsCalibrationsOwnFailure(reason) ? GuiderStartFailure.CalibrationFailed : GuiderStartFailure.Other);
                        }
                        RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "calibration_failed", Error = reason });
                        break;
                    }
                case "GuidingStopped": {
                        Calibration = null;
                        AbandonCalibrationRun(CalibrationStoppedText);
                        RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "guiding_stopped" });
                        break;
                    }
                case "StarSelected": {
                        Logger.Debug($"PHD2 - Star selected");
                        // Only a looping (or just-lost) guider becomes "Selected": PHD2 also sends StarSelected
                        // when it re-picks a star mid-guiding or during a calibration, and those phases stay
                        // what they are until their own events say otherwise.
                        if (AppState?.State is null or "" || AppState.State == PhdAppState.LOOPING || AppState.State == PhdAppState.SELECTED || AppState.State == PhdAppState.LOSTLOCK) {
                            _starSelectedWhileLooping = true;
                            AppState = new PhdEventAppState() { State = PhdAppState.SELECTED };
                        }
                        break;
                    }
                case "StarLost": {
                        var starlost = message.ToObject<PhdEventStarLost>();
                        Logger.Debug($"PHD2 - Star lost! Status: {starlost.Status}");
                        _starLostSinceCalibrationStep = true;
                        _starSelectedWhileLooping = false;
                        AppState = new PhdEventAppState() { State = "LostLock" };
                        RaiseMarker(new PhdGuiderMarkerEventArgs {
                            Kind = "star_lost", Frame = starlost?.Frame, StarMass = starlost?.StarMass, Snr = starlost?.SNR,
                            Distance = starlost?.AvgDist, Status = starlost?.ErrorCode,
                            Error = string.IsNullOrEmpty(starlost?.Status) ? null : starlost!.Status,
                        });
                        break;
                    }
                case "StartGuiding": {
                        RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "guiding_started" });
                        break;
                    }
                case "LockPositionSet": {
                        var lockPosition = message.ToObject<PhdEventLockPositionSet>();
                        Logger.Debug($"PHD2 - Lock position set at x:{lockPosition.X} y:{lockPosition.Y}");
                        break;
                    }
                case "LockPositionLost": {
                        Logger.Debug($"PHD2 - Lock position lost!");
                        // A deselect made on the guider's own page sends this and no StarLost: the chosen
                        // star is gone, so the next loop frame must read Looping, not Selected.
                        _starSelectedWhileLooping = false;
                        if (AppState?.State != PhdAppState.STOPPED) { // the last word of a capture that ended (a camera drop): nothing runs
                            AppState = new PhdEventAppState() { State = "LostLock" };
                        }
                        RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "lock_position_lost" });
                        break;
                    }
                case "LockPositionShiftLimitReached": {
                        Logger.Debug($"PHD2 - LockPositionShiftLimitReached!");
                        _ = RestartForLostShiftLock();
                        break;
                    }
                case "ConfigurationChange": {
                        if(initialized) {
                            Logger.Debug($"PHD2 - ConfigurationChange!");
                            _ = SetPixelScale();
                        }
                        break;
                    }
                case "EquipmentDisconnected": {
                        // §42.2: the daemon lost a device (guide camera) but its own link is still up —
                        // a guiding-degraded fault, not a link drop. Surface it as a push event so the
                        // service can run the on_guider_lost policy while staying Connected.
                        if (message.ToObject<PhdEventEquipmentDisconnected>() is { } disconnect) {
                            Logger.Warning($"PHD2 - equipment disconnected: {disconnect.DeviceType} " +
                                $"(reason: {disconnect.Reason}; reconnecting: {disconnect.Reconnecting})");
                            _cameraDropped |= IsCamera(disconnect.DeviceType);
                            RaiseEquipmentFault(disconnect.DeviceType, disconnect.Reason, disconnect.Reconnecting);
                        }
                        break;
                    }
                case "EquipmentReconnected": {
                        // #1191: the guider says a device from an earlier EquipmentDisconnected is back. #2169: only
                        // a hint — the service closes that fault's row once real guide frames come. The fault reaction stays one-shot
                        // per connect episode and is not re-armed here (a flapping device must not
                        // re-trigger skip/abort per cycle).
                        if (message.ToObject<PhdEventEquipmentReconnected>() is { } reconnect) {
                            Logger.Info($"PHD2 - equipment reconnected: {reconnect.DeviceType}");
                            _cameraDropped &= !IsCamera(reconnect.DeviceType);
                            RaiseEquipmentReconnected(reconnect.DeviceType);
                        }
                        break;
                    }
                case "EquipmentReconnectFailed": {
                        // #1871: the quick reconnect ended without the camera. The fault its EquipmentDisconnected opened
                        // goes on; the marker makes the apps read the new reason.
                        if (message.ToObject<PhdEventEquipmentReconnectFailed>() is { } failed) {
                            Logger.Warning($"PHD2 - equipment not reconnected: {failed.DeviceType} " +
                                $"(attempts: {failed.Attempts}; reason: {failed.Reason})");
                            RaiseEquipmentReconnectFailed(failed.DeviceType, failed.Attempts, failed.Reason);
                            if (IsCamera(failed.DeviceType)) {
                                RaiseMarker(new PhdGuiderMarkerEventArgs { Kind = "camera_reconnect_failed", Error = failed.Reason });
                            }
                        }
                        break;
                    }
                case "SingleFrameComplete": {
                        // §45: a fire-and-forget capture_single_frame finished. The RPC already acked 0; this
                        // carries the outcome + saved-FITS path the PolarAlignService hands to its solver.
                        if (message.ToObject<PhdEventSingleFrameComplete>() is { } frame) {
                            Logger.Debug($"PHD2 - single frame complete (success: {frame.Success}; path: {frame.Path})");
                            RaiseSingleFrameComplete(frame.Success, frame.Error, frame.Path, frame.Filename);
                        }
                        break;
                    }
                default: {
                        break;
                    }
            }
        }

        private async Task GetProfiles() {
            var getProfile = new Phd2GetProfile();
            var getProfileResponse = await SendMessage<GetProfileResponse>(getProfile);
            if (getProfileResponse.error != null) {
                Logger.Error($"Failed GetProfile: {getProfileResponse.error}");
                throw new InvalidOperationException(Loc.Instance["LblPhd2FailedGetProfiles"]);
            }

            var getProfiles = new Phd2GetProfiles();
            var getProfilesResponse = await SendMessage<GetProfilesResponse>(getProfiles);
            if (getProfilesResponse.error != null) {
                Logger.Error($"Failed GetProfiles: {getProfilesResponse.error}");
                throw new InvalidOperationException(Loc.Instance["LblPhd2FailedGetProfiles"]);
            }

            _activeProfile = getProfileResponse.result;
            AvailableProfiles.Clear();
            foreach (var profile in getProfilesResponse.result) {
                AvailableProfiles.Add(new Phd2Profile { Name = profile.name, Id = profile.id ?? 0 });
            }
            ProfilesSnapshot = AvailableProfiles.ToArray();
            SelectedProfile = AvailableProfiles.FirstOrDefault(x => x.Id == _activeProfile?.id);
        }

        private async Task<bool> EnsurePHD2EquipmentConnected(bool notifyOnError = true) => await ConnectPHD2Equipment(notifyOnError) is null;

        /// <summary>Connects the guider's equipment when it is not; null once it is, else the error.</summary>
        /// <param name="notifyOnError">false for a try that is made again and again: the person heard of the first one.</param>
        private async Task<PhdError?> ConnectPHD2Equipment(bool notifyOnError = true) {
            var getConnected = new Phd2GetConnected();
            var getConnectedResult = await SendMessage<GenericPhdMethodResponse>(getConnected, EquipmentRpcTimeoutMs, notifyOnError);
            if (getConnectedResult.error != null) {
                if (notifyOnError) {
                    Notifier.ShowWarning(Loc.Instance["LblPhd2FailedEquipmentConnection"]);
                }
                return getConnectedResult.error;
            }

            if (!(bool)getConnectedResult.result) {
                var setConnected = new Phd2SetConnected() {
                    Parameters = new bool[] { true }
                };
                var setConnectedResult = await SendMessage<GenericPhdMethodResponse>(setConnected, EquipmentRpcTimeoutMs, notifyOnError);
                if (setConnectedResult.error != null) {
                    if (notifyOnError) {
                        Notifier.ShowWarning(Loc.Instance["LblPhd2FailedEquipmentConnection"]);
                    }
                    return setConnectedResult.error;
                }
            }

            return null;
        }

        private Task<PhdError?> DisconnectPHD2Equipment(CancellationToken ct = default) => DisconnectPHD2Equipment(notifyOnError: true, ct);

        /// <summary>Returns the error when the guider did not say that its equipment is disconnected.</summary>
        private async Task<PhdError?> DisconnectPHD2Equipment(bool notifyOnError, CancellationToken ct) {
            await StopCapture(ct, notifyOnError);
            ct.ThrowIfCancellationRequested();
            var setDisconnected = new Phd2SetConnected() {
                Parameters = new bool[] { false }
            };
            var setDisconnectedResult = await SendMessage<GenericPhdMethodResponse>(setDisconnected, EquipmentRpcTimeoutMs, notifyOnError);
            if (setDisconnectedResult.error != null) {
                Logger.Error($"Failed to disconnect PHD2equipment: {setDisconnectedResult.error}");
            }
            return setDisconnectedResult.error;
        }

        // Enable TCP keepalive so a half-open connection (cable pull / host crash with no FIN, where
        // the OS keeps the socket "Established") is detected and breaks the read loop into recovery,
        // rather than blocking ReadLineAsync forever. Best-effort: the per-probe tuning options aren't
        // supported on every platform, so each is guarded independently.
        private static void EnableTcpKeepAlive(Socket socket) {
            try {
                socket.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.KeepAlive, true);
            } catch (SocketException) {
                return; // platform without keepalive support — nothing more to tune
            }
            TrySetTcpOption(socket, SocketOptionName.TcpKeepAliveTime, 30);     // start probing after 30s idle
            TrySetTcpOption(socket, SocketOptionName.TcpKeepAliveInterval, 5);  // 5s between probes
            TrySetTcpOption(socket, SocketOptionName.TcpKeepAliveRetryCount, 3); // 3 missed probes → dead
        }

        private static void TrySetTcpOption(Socket socket, SocketOptionName name, int value) {
            try {
                socket.SetSocketOption(SocketOptionLevel.Tcp, name, value);
            } catch (Exception ex) when (ex is SocketException or PlatformNotSupportedException) {
                // This particular keepalive knob isn't available on this OS — leave the OS default.
            }
        }

        private async Task RunListener() {
            var jls = new JsonLoadSettings() { LineInfoHandling = LineInfoHandling.Ignore, CommentHandling = CommentHandling.Ignore };
            _clientCTS?.Dispose();
            // Independent session-scoped source: the listener must outlive the connect *operation* and
            // is torn down only by Disconnect()/Dispose(). (Linking it to the caller's connect token
            // would kill the live session the moment a connect-timeout token fired.)
            _clientCTS = new CancellationTokenSource();

            try {
                using var client = new TcpClient(AddressFamily.InterNetwork) {
                    NoDelay = true,
                };

                await client.ConnectAsync(phd2Ip, profileService.ActiveProfile.GuiderSettings.PHD2ServerPort);
                EnableTcpKeepAlive(client.Client);
                Connected = true;
                _tcs.TrySetResult(true);

                using NetworkStream s = client.GetStream();
                // leaveOpen: true — the `using NetworkStream s` (and the TcpClient) own the stream's
                // lifetime; without this the StreamReader would dispose it too (a redundant double-dispose).
                using var reader = new StreamReader(s, Encoding.ASCII, detectEncodingFromByteOrderMarks: false, bufferSize: 4096, leaveOpen: true);

                // Read the PHD2 event stream line-by-line. ReadLineAsync blocks until a full line
                // arrives, returns null at EOF (the guider closed the socket), or throws on a reset —
                // so the read itself IS the liveness signal. This replaces the previous
                // GetActiveTcpConnections()/DataAvailable + 500ms poll, which was a busy-loop and
                // crashed on macOS (the TCP-table enumeration returns null/duplicate endpoints).
                // Reaching the end (null) or an exception falls through to the finally, which fires
                // PHD2ConnectionLost — the §63.3 recovery trigger.
                string line;
                while ((line = await reader.ReadLineAsync(_clientCTS.Token).ConfigureAwait(false)) != null) {
                    if (line.Length == 0 || line[0] != '{') {
                        continue;
                    }
                    JObject o;
                    try {
                        o = JObject.Parse(line, jls);
                    } catch (Newtonsoft.Json.JsonReaderException ex) {
                        // A malformed/partial frame (e.g. mid-reset) shouldn't kill the whole listener —
                        // skip the bad line and keep reading. A true close still surfaces as EOF below.
                        // Concatenate (not interpolate into a template position) so the exception text
                        // can't be re-parsed as a log format string.
                        Logger.Warning("Skipping unparseable PHD2 event line: " + ex.Message);
                        continue;
                    }
                    JToken t = o.GetValue("Event", StringComparison.Ordinal);
                    if (t != null) {
                        var phdevent = t.ToString();
                        Logger.Trace($"PHD2 event received - {o}");
                        await ProcessEvent(phdevent, o).ConfigureAwait(false);
                    }
                }

                // EOF (ReadLineAsync == null): the guider closed the connection — a clean shutdown or
                // a crash, indistinguishable at this layer. Either way it's a normal disconnect, not a
                // user-facing error: just log it and fall out of the try so the finally fires
                // PHD2ConnectionLost and §63.3 recovery decides whether to restart. (Only a reset /
                // unexpected read exception below takes the error-notification path.)
                Logger.Info("PHD2 closed the event-stream connection (EOF).");
            } catch (OperationCanceledException) {
            } catch (Exception ex) {
                Logger.Error(ex);
                Notifier.ShowError(String.Format(CultureInfo.InvariantCulture, Loc.Instance["LblPHDErrorMsg"], ex.Message));
                // No rethrow: this runs on a discarded fire-and-forget Task, so a rethrow becomes an
                // unobserved exception. The finally below fires PHD2ConnectionLost for §63.3 recovery.
            } finally {
                if (Settling) {
                    // No SettleDone can come any more: whoever waits for this settle must not read it as settled.
                    _lastSettleError = LinkLostWhileSettlingError;
                }
                Settling = false;
                // A calibration in progress when the link dropped is over as far as this client knows.
                Calibration = null;
                AbandonCalibrationRun("guider connection lost during calibration");
                AppState = new PhdEventAppState() { State = "" };
                _starSelectedWhileLooping = false; // a reconnect starts from what the guider then says
                PixelScale = 0.0d;
                Connected = false;
                _tcs.TrySetResult(false);
                PHD2ConnectionLost?.Invoke(this, EventArgs.Empty);
            }
        }

        // Headless: no setup dialog. PHD2 host/port/profile come from profile.json (§63).
        public void SetupDialog() { }

        public event EventHandler? PHD2ConnectionLost;

        public event EventHandler<IGuideStep>? GuideEvent;

        /// <summary>The guider worked on a frame, in its loop or for a calibration step.</summary>
        public event EventHandler<GuiderFrameEventArgs>? FrameArrived;

        /// <summary>#1871 — the guider ended its exposures (<c>LoopingExposuresStopped</c>), after a stop or an error.</summary>
        public event EventHandler? LoopStopped;

        /// <summary>
        /// §63.18 — PHD2's session events other than guide steps (dither, settling, settle done,
        /// star lost, calibration and guiding transitions), one per PHD2 message, so the daemon
        /// can relay the markers PHD2's own graph draws. Raised on the socket listener thread;
        /// subscribers must not block.
        /// </summary>
        public event EventHandler<PhdGuiderMarkerEventArgs>? MarkerEvent;

        private void RaiseMarker(PhdGuiderMarkerEventArgs marker) {
            try {
                MarkerEvent?.Invoke(this, marker);
            } catch (Exception ex) {
                Logger.Warning($"PHD2 - marker subscriber threw for {marker.Kind}: {ex.Message}");
            }
        }

        public IList<string> SupportedActions => [];

        public string Action(string actionName, string actionParameters) {
            throw new NotImplementedException();
        }

        public string SendCommandString(string command, bool raw) {
            throw new NotImplementedException();
        }

        public bool SendCommandBool(string command, bool raw) {
            throw new NotImplementedException();
        }

        public void SendCommandBlind(string command, bool raw) {
            throw new NotImplementedException();
        }
    }
}
