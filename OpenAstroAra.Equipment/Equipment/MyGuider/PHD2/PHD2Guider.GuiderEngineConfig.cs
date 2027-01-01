#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Newtonsoft.Json.Linq;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Profile;
using OpenAstroAra.Profile.Interfaces;
using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Equipment.Equipment.MyGuider.PHD2 {

    /// <summary>
    /// §63.5 (guider-e-2) — pushes ARA's guider-engine config to the PHD2 daemon on connect, mapping the
    /// profile's <see cref="IGuiderSettings"/> onto the named-object RPCs (<c>set_profile_setup</c> /
    /// <c>set_algo_param</c> / <c>set_dec_guide_mode</c>). ARA owns these values (§63.5); this is where they
    /// reach the guider so a fresh PHD2 profile picks up the user's scope/camera + guiding aggressiveness.
    /// </summary>
    public sealed partial class PHD2Guider {

        /// <summary>
        /// Push the §63.5 guider-engine config. <c>set_profile_setup</c> requires the PHD2 equipment to be
        /// disconnected, so this runs in the disconnected window <em>before</em> the connect path's
        /// <c>EnsurePHD2EquipmentConnected</c> reconnects it. Every message is best-effort: a rejected RPC
        /// (e.g. an algo-param name a given PHD2 build doesn't expose) is logged and skipped so the push can
        /// never block — or fail — the connect itself.
        /// <para>#2074 — the guider's state is read first, and selections or setup that already match are
        /// left out (<see cref="PlanEngineConfigPush"/>). Each of <c>set_alpaca_server</c>,
        /// <c>set_selected_camera</c>, <c>set_selected_mount</c> and <c>set_selected_rotator</c> rebuilds the
        /// guider's device object even for the choice it already holds (guider event_server.cpp
        /// <c>apply_selection_to_control</c> → <c>GearDialog::OnChoiceScope</c> / <c>OnChoiceCamera</c>), and
        /// the new mount object has no calibration. <c>set_profile_setup</c> alone rebuilds nothing. Returns
        /// the plan that was sent; the caller restores the calibration after its reconnect when
        /// <see cref="GuiderEnginePushPlan.RestoreCalibrationAfterReconnect"/> is set. Call it after
        /// <c>EnsureAraGuiderProfileAsync</c>: a profile switch changes what the guider holds.</para>
        /// </summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Best-effort §63.5 push boundary: each setter RPC may throw (socket drop, a PHD2 build that doesn't expose a param) — it's logged and skipped so a config push can never fail or block the guider connect itself.")]
        private async Task<GuiderEnginePushPlan> PushGuiderEngineConfigAsync(CancellationToken ct) {
            var guider = profileService.ActiveProfile.GuiderSettings;
            // Never empty: the Dec mode rides every push (#1448), so the summary line always reports the run.
            var built = BuildGuiderEngineConfigMessages(guider, AdvancedSettingsQuietly());

            // #2074 — ask the guider what it holds only when something in the push would need the equipment
            // off; a push of runtime-safe messages alone never opens the window anyway.
            GuiderEquipmentState? state = null;
            if (built.Any(RequiresDisconnectedEquipment)) {
                try {
                    state = await ReadGuiderEquipmentStateAsync(ct);
                } catch (OperationCanceledException) {
                    throw;
                } catch (Exception ex) {
                    // No state means every comparison reads "changed": the full push goes out, as before.
                    Logger.Warning($"PHD2 §63.5 push - reading the guider's equipment state failed, sending every setting: {ex.Message}");
                }
            }
            var plan = PlanEngineConfigPush(built, state);
            var messages = plan.Messages;

            // Only set_profile_setup and the §63.17 selection setters need the equipment off, so only pay the
            // disconnect → reconnect cost when one is actually being sent — otherwise the algo-param /
            // dec-mode pushes apply at runtime and we leave an already-connected (possibly calibrated)
            // session alone.
            var disconnectedForSetup = plan.OpensDisconnectWindow;
            if (disconnectedForSetup) {
                // Best-effort like the sends: a socket drop here must not propagate into Connect's catch
                // (user-visible error + aborted connect). Log + proceed — set_profile_setup will then just fail
                // its own best-effort send if the equipment is still connected.
                try {
                    await DisconnectPHD2Equipment(ct);
                } catch (OperationCanceledException) {
                    throw;
                } catch (Exception ex) {
                    Logger.Warning($"PHD2 §63.5 push - equipment disconnect for set_profile_setup failed: {ex.Message}");
                }
            }

            var setup = (disconnectedForSetup, plan.SelectionsSkipped, plan.SetupSkipped) switch {
                (true, true, _) => " (equipment disconnected for set_profile_setup; selections unchanged)",
                (true, false, _) => " (equipment disconnected for set_profile_setup)",
                (false, true, true) => " (equipment left connected: selections and setup unchanged)",
                (false, true, false) => " (equipment left connected: selections unchanged)",
                (false, false, true) => " (equipment left connected: setup unchanged)",
                _ => string.Empty,
            };
            return plan with { CameraRefused = !await SendEngineConfigMessagesAsync(messages, setup, ct) };
        }

        /// <summary>What the latest push did not land (#1748): a skipped setting, a value left out, or a refused
        /// message. Each push replaces it.</summary>
        public IReadOnlyList<GuiderSettingNotApplied> LastPushNotApplied => _lastPushNotApplied;

        private volatile IReadOnlyList<GuiderSettingNotApplied> _lastPushNotApplied = [];

        /// <summary>Best-effort send of a built §63.5 message list: a rejected or failed RPC is logged with the
        /// guider's reason, recorded in <see cref="LastPushNotApplied"/> and skipped, never raised as a
        /// notification (#1748); then one summary line reports applied-vs-attempted (the per-message lines only
        /// appear on failure, so without it a successful push is silent). Shared by the connect-time push and
        /// the tuning-only repush. False when a message that picks the guide camera did not land.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Best-effort §63.5 push boundary: each setter RPC may throw (socket drop, a PHD2 build that doesn't expose a param) — it's logged and skipped so a config push can never fail or block the caller.")]
        private async Task<bool> SendEngineConfigMessagesAsync(IReadOnlyList<Phd2Method> messages, string summarySuffix, CancellationToken ct,
                bool nearestExposure = true) {
            var applied = 0;
            var skipped = 0;
            var cameraTaken = true;
            var notApplied = GuiderAdvancedLimits.Apply(AdvancedSettingsQuietly()).Violations
                .Select(v => new GuiderSettingNotApplied(v.Setting, v.Reason)).ToList();
            foreach (var left in notApplied) {
                Logger.Warning($"PHD2 §63.5 push - {left.Setting}: {left.Reason}");
            }
            var paramNames = new Dictionary<string, IReadOnlyList<string>?>();
            foreach (var queued in messages) {
                ct.ThrowIfCancellationRequested();
                var msg = queued;
                try {
                    if (msg is Phd2SetAlgoParam { Parameters: { Name: LogicalAggressiveness } p }) {
                        // Asked here, not in the builder: an earlier set_algo in this push changes the answer.
                        if (!paramNames.TryGetValue(p.Axis, out var names)) {
                            paramNames[p.Axis] = names = await GetAlgoParamNamesAsync(p.Axis);
                        }
                        if (ResolveAggressiveness(names, p.Value) is not { } wire) {
                            skipped++;
                            notApplied.Add(new(DescribeSetting(msg), "The current guide algorithm has no aggressiveness setting."));
                            Logger.Info($"PHD2 §63.5 push - {p.Axis} aggressiveness skipped: the algorithm has no such parameter.");
                            continue;
                        }
                        msg = AlgoParam(p.Axis, wire.Name, wire.Value);
                    }
                    var resp = msg is Phd2SetDecGuideMode
                        ? await SendProfileDecModeAsync(ct)
                        : await SendMessage<GenericPhdMethodResponse>(msg, notifyOnError: false);
                    if (nearestExposure && msg is Phd2SetExposure { Parameters: int[] and [var asked] } && resp?.error is { code: not NoAnswerCode }
                            && await SetNearestExposureAsync(asked, ct) is int used) {
                        applied++;
                        notApplied.Add(new(DescribeSetting(msg), $"The Guider has no {Seconds(asked)} s exposure. Ara uses {Seconds(used)} s."));
                        continue;
                    }
                    if (resp?.error != null) {
                        // SendMessage synthesizes an error on socket failure too (code -1), so this covers both
                        // a true PHD2 rejection and a transport failure — "not applied" reads correctly for both.
                        Logger.Warning($"PHD2 §63.5 push - {msg.Method} not applied: {resp.error.message}");
                        notApplied.Add(new(DescribeSetting(msg), resp.error.message ?? "The Guider refused it."));
                        cameraTaken &= !PicksCamera(msg);
                    } else {
                        applied++;
                    }
                } catch (OperationCanceledException) {
                    throw; // a cancelled Connect must stop the push, not swallow it as a per-message failure
                } catch (Exception ex) {
                    Logger.Warning($"PHD2 §63.5 push - {msg.Method} failed: {ex.Message}");
                    notApplied.Add(new(DescribeSetting(msg), ex.Message));
                    cameraTaken &= !PicksCamera(msg);
                }
            }
            _lastPushNotApplied = notApplied;

            // Report applied-vs-attempted (not just the count) so a partial failure is visible at Info level
            // without scanning for the Warning lines, and escalate to Warning when any message didn't land.
            var attempted = messages.Count - skipped;
            if (applied == attempted) {
                Logger.Info($"PHD2 §63.5 push - applied all {attempted} guider-engine setting message(s){summarySuffix}.");
            } else {
                Logger.Warning($"PHD2 §63.5 push - applied {applied} of {attempted} guider-engine setting message(s); {attempted - applied} did not land (see warnings above){summarySuffix}.");
            }
            return cameraTaken;
        }

        private static bool PicksCamera(Phd2Method message) => message is Phd2SetAlpacaServer or Phd2SetSelectedCamera or Phd2SetSelectedCameraId;

        /// <summary>Told when a push set another guide exposure than the profile's (asked, used; ms), because the guider does not
        /// offer that one. The profile then has to say what is used.</summary>
        public Action<int, int>? GuideExposureReplaced { get; set; }

        /// <summary>#2321 — the guider takes only the exposures it lists, and keeps the one it had for any other. Sets the listed
        /// exposure closest to <paramref name="askedMs"/> and returns it; null when the guider offers that one and refused it for
        /// another reason, does not say what it offers, or refuses the closest one too.</summary>
        private async Task<int?> SetNearestExposureAsync(int askedMs, CancellationToken ct) {
            var offered = await GetExposureDurationsAsync(ct);
            if (offered.Count == 0 || offered.Contains(askedMs)) {
                return null;
            }
            var nearest = NearestExposureMs(offered, askedMs);
            var resp = await SendMessage<GenericPhdMethodResponse>(new Phd2SetExposure { Parameters = new int[] { nearest } }, notifyOnError: false);
            if (resp?.error != null) {
                return null;
            }
            Logger.Warning($"PHD2 §63.5 push - the guider has no {askedMs} ms exposure: {nearest} ms is set.");
            GuideExposureReplaced?.Invoke(askedMs, nearest);
            return nearest;
        }

        /// <summary>The offered exposure closest to the one asked for; of two as close, the longer one. Pure.</summary>
        private static int NearestExposureMs(IEnumerable<int> offered, int askedMs) =>
            offered.OrderBy(ms => Math.Abs(ms - askedMs)).ThenByDescending(ms => ms).First();

        private static string Seconds(int ms) => (ms / 1000.0).ToString("0.###", CultureInfo.InvariantCulture);

        /// <summary>The builder's name for an axis's aggressiveness; the send step resolves it per algorithm.</summary>
        internal const string LogicalAggressiveness = "aggression";

        /// <summary>#1748 — the wire name and value of Ara's 0..1 aggressiveness for an axis, from the names the
        /// guider reports for its current algorithm. Null when the algorithm has none. A question that failed,
        /// or came back with only <c>algorithmName</c>, goes out as <c>aggression</c>. Pure.</summary>
        public static (string Name, double Value)? ResolveAggressiveness(IReadOnlyList<string>? names, double fraction) {
            if (names is null || names.All(n => n == "algorithmName") || names.Contains("aggression")) {
                return ("aggression", fraction);
            }
            if (names.Contains("reactiveWeight")) {
                return ("reactiveWeight", fraction);
            }
            // Lowpass2's parameter is a percentage: the guider divides it by 100 itself.
            return names.Contains("aggressiveness") ? ("aggressiveness", fraction * 100) : null;
        }

        private async Task<IReadOnlyList<string>?> GetAlgoParamNamesAsync(string axis) {
            var resp = await SendMessage<GenericPhdMethodResponse>(
                new Phd2NamedGetter("get_algo_param_names", new() { ["axis"] = axis }), LiveRpcTimeoutMs, notifyOnError: false);
            return resp.error == null && resp.result is not null && JToken.FromObject(resp.result) is JArray names
                ? names.Values<string>().OfType<string>().ToList()
                : null;
        }

        // The name the imager sees for what a message carries.
        private static string DescribeSetting(Phd2Method msg) => msg switch {
            Phd2SetAlgoParam { Parameters: { } p } => $"{AxisName(p.Axis)} {p.Name switch {
                "minMove" => "minimum move",
                LogicalAggressiveness or "reactiveWeight" or "aggressiveness" => "aggressiveness",
                _ => p.Name,
            }}",
            Phd2NamedSetter { Method: "set_algo", Parameters: { } p } => $"{AxisName(p["axis"] as string)} algorithm",
            _ => Humanize(msg.Method),
        };

        private static string AxisName(string? axis) => axis == "ra" ? "RA" : "Dec";

        private static string Humanize(string method) {
            var words = (method.StartsWith("set_", StringComparison.Ordinal) ? method[4..] : method).Replace('_', ' ').Replace(" comp", " compensation", StringComparison.Ordinal);
            return char.ToUpperInvariant(words[0]) + words[1..];
        }

        /// <summary>
        /// Tuning-only repush (POST /guider/profile/push?scope=tuning): sends just the runtime-safe messages
        /// (<see cref="BuildGuiderTuningMessages"/>) to whatever profile the daemon is guiding with — no
        /// profile switch, no equipment disconnect, so a running guide session (and its calibration) is left
        /// alone. The full repush opens the disconnect window because the §63.17 selections are always part
        /// of a configured profile; using it for an aggressiveness change stopped guiding mid-run
        /// (2026-10-04 07:09 BST: stop_capture + set_connected(false) right after Tune Guiding → Apply).
        /// Returns the RPC method names attempted. Requires a connected guider.
        /// </summary>
        /// <param name="keepNotApplied">#2518 — this push only follows one that nobody has read yet: what that one did not
        /// land stays in <see cref="LastPushNotApplied"/>.</param>
        public async Task<IReadOnlyList<string>> RepushGuiderTuningAsync(CancellationToken ct, bool keepNotApplied = false) {
            if (!Connected) {
                throw new InvalidOperationException("guider is not connected");
            }
            // The gain always goes: a profile with every other tuning value unset can still change it.
            await PushCameraGainAsync(ct);
            // Never empty: the Dec mode is always among the runtime-safe messages (#1448).
            var messages = BuildGuiderTuningMessages(profileService.ActiveProfile.GuiderSettings, AdvancedSettingsQuietly());
            var before = _lastPushNotApplied;
            await SendEngineConfigMessagesAsync(messages, " (tuning only, equipment left connected)", ct);
            if (keepNotApplied) {
                var now = _lastPushNotApplied;
                _lastPushNotApplied = [.. now, .. before.Where(b => now.All(n => n.Setting != b.Setting))];
            }
            return messages.Select(m => m.Method).Append(CameraGainSetter).Distinct().ToList();
        }

        private const string CameraGainSetter = "set_camera_gain";

        /// <summary>The <see cref="GuiderRpcException.RpcMethod"/> of a push after which the guider's equipment did not connect.</summary>
        public const string EquipmentConnectSetter = "set_connected";

        /// <summary>Ara's guiding self-tuning between frames: RA and Dec aggressiveness (0..1) and the guide exposure
        /// (ms), sent with the runtime-safe RPCs only (set_algo_param, set_exposure), so guiding and its calibration
        /// carry on and nothing moves the mount. True when every message landed. The profile is not changed, and the
        /// last full push's "not applied" list is left as the user saw it.</summary>
        public async Task<bool> ApplyLiveTuningAsync(double raAggressiveness, double decAggressiveness, int exposureMs, CancellationToken ct) {
            if (!Connected) {
                return false;
            }
            var messages = new List<Phd2Method> {
                AlgoParam("ra", LogicalAggressiveness, raAggressiveness),
                AlgoParam("dec", LogicalAggressiveness, decAggressiveness),
            };
            if (exposureMs > 0) {
                messages.Add(new Phd2SetExposure { Parameters = new int[] { exposureMs } });
            }
            var userFacing = _lastPushNotApplied;
            await SendEngineConfigMessagesAsync(messages, " (Ara tunes guiding)", ct, nearestExposure: false);
            var landed = _lastPushNotApplied.Count == 0;
            _lastPushNotApplied = userFacing;
            return landed;
        }

        /// <summary>The guide camera gain as the guider's <c>set_camera_gain</c> expects it (percent of the
        /// camera's range, clamped to 0..100). Sent apart from the engine-config list: the daemon only knows
        /// whether the camera has gain control once it is connected, so the gain goes out after the equipment
        /// reconnects, never inside the disconnected window. Pure — unit-tested.</summary>
        public static Phd2SetCameraGain BuildCameraGainMessage(IGuiderSettings guider) =>
            new() { Parameters = new int[] { CameraGainPercent(guider) } };

        private static int CameraGainPercent(IGuiderSettings guider) => Math.Clamp(guider.GuideCameraGain, 0, 100);

        /// <summary>A camera with no gain (a simulator, some guide cameras) refuses the push by design.</summary>
        public static bool CameraHasNoGainControl(string? message) =>
            message?.Contains("no gain control", StringComparison.OrdinalIgnoreCase) == true;

        /// <summary>Best-effort push of the profile's guide camera gain to a connected camera. A camera with
        /// no gain control (or none connected) refuses it; that is logged, never raised to the inbox, and
        /// never fails the caller. Without this the guider runs its stock 95% gain, which buried every star
        /// on an ASI290MM (gain 570 of 600, 2026-10-17).</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Best-effort push boundary: a socket drop or daemon refusal is logged and skipped so the gain can never fail a connect or a profile push.")]
        private async Task PushCameraGainAsync(CancellationToken ct) {
            var guider = profileService.ActiveProfile.GuiderSettings;
            var msg = BuildCameraGainMessage(guider);
            var gain = CameraGainPercent(guider);
            try {
                var resp = await SendMessage<GenericPhdMethodResponse>(msg, EquipmentRpcTimeoutMs, notifyOnError: false);
                if (resp?.error != null) {
                    if (CameraHasNoGainControl(resp.error.message)) {
                        Logger.Info($"PHD2 - guide camera has no gain control; {gain}% not applied.");
                    } else {
                        Logger.Warning($"PHD2 - {CameraGainSetter} {gain}% not applied: {resp.error.message}");
                    }
                } else {
                    Logger.Info($"PHD2 - guide camera gain set to {gain}%.");
                }
            } catch (OperationCanceledException) {
                throw;
            } catch (Exception ex) {
                Logger.Warning($"PHD2 - {CameraGainSetter} failed: {ex.Message}");
            }
            ct.ThrowIfCancellationRequested();
        }

        /// <summary>§63.20 — the <c>[host:port/N]</c> endpoint a daemon Alpaca choice string embeds
        /// (e.g. <c>"Alpaca Camera [rc91.lan:6800/1]"</c>), or null for non-Alpaca / unset selections.
        /// Pure — unit-testable; mirrors the client wizard's parser.</summary>
        public static (string Host, int Port, int Device)? ParseAlpacaSelectionEndpoint(string? selection) {
            if (string.IsNullOrWhiteSpace(selection)) {
                return null;
            }
            var m = System.Text.RegularExpressions.Regex.Match(
                selection, @"\[([^\[\]:]+):(\d+)/(\d+)\]\s*$");
            if (!m.Success
                || !int.TryParse(m.Groups[2].Value, out var port) || port is < 1 or > 65535
                || !int.TryParse(m.Groups[3].Value, out var device)) {
                return null;
            }
            return (m.Groups[1].Value, port, device);
        }

        /// <summary>§63.20 / #1306 — an Alpaca selection is only pushable when a server is known: the guide
        /// camera's <c>[host:port/N]</c> suffix, or the stored Alpaca host AND port. Without one the push never
        /// sends <c>set_alpaca_server</c>, the daemon stays on <c>localhost:0</c> and every connect fails with
        /// "equipment failed to connect". That covers the daemon's bare generic <c>"Alpaca Camera"</c> as well
        /// as a suffixed mount/rotator beside a non-Alpaca camera (review r4: the camera alone carries the
        /// server). Returns a one-line reason naming the slot, or null when pushable. Pure.</summary>
        public static string? DescribeUnservedAlpacaSelection(IGuiderSettings guider) {
            ArgumentNullException.ThrowIfNull(guider);
            var cameraEp = ParseAlpacaSelectionEndpoint(guider.GuiderCamera);
            var hasHost = cameraEp is not null || !string.IsNullOrWhiteSpace(guider.GuiderAlpacaHost);
            var hasPort = cameraEp is not null || guider.GuiderAlpacaPort > 0;
            if (hasHost && hasPort) {
                return null;
            }
            var missing = !hasHost && !hasPort ? "host and port" : !hasHost ? "host" : "port";
            foreach (var (slot, selection) in new[] {
                ("guide camera", guider.GuiderCamera), ("guide mount", guider.GuiderMount),
                ("aux mount", guider.GuiderAuxMount), ("rotator", guider.GuiderRotator) }) {
                if (!IsAlpacaSelection(selection)) {
                    continue;
                }
                var name = selection!.Trim();
                if (ParseAlpacaSelectionEndpoint(name) is { } ep) {
                    return $"The {slot} '{name}' is on Alpaca server {ep.Host}:{ep.Port} but the guider's Alpaca {missing} "
                        + $"{(missing.Contains(' ', StringComparison.Ordinal) ? "are" : "is")} unset: pick the guide camera on that server or set the Alpaca host and port to it.";
                }
                return $"The {slot} '{name}' names an Alpaca driver but no server: pick a device "
                    + $"such as '{name} [host:port/N]' or set the guider's Alpaca {missing}.";
            }
            return null;
        }

        /// <summary>True for the daemon's <c>"Alpaca …"</c> choice strings, bare or suffixed.</summary>
        public static bool IsAlpacaSelection(string? selection) =>
            !string.IsNullOrWhiteSpace(selection)
            && selection.TrimStart().StartsWith("Alpaca ", StringComparison.OrdinalIgnoreCase);

        /// <summary>True for the daemon's generic <c>"Alpaca …"</c> choice string with no endpoint suffix.</summary>
        public static bool IsBareAlpacaSelection(string? selection) =>
            IsAlpacaSelection(selection) && ParseAlpacaSelectionEndpoint(selection) is null;

        /// <summary>
        /// Pure mapping from <see cref="IGuiderSettings"/> to the ordered PHD2 setter messages. Focal length /
        /// pixel size are only pushed when configured (&gt; 0). Aggressiveness is sent as the 0..1 fraction
        /// <c>set_algo_param</c> expects (ARA already stores it that way); minimum-move goes to both axes.
        /// Socket-free, so the mapping is unit-testable without a live PHD2.
        /// </summary>
        private const string AlgorithmSetter = "set_algo";

        /// <summary>The guider's "no rotator" choice (first entry of its <c>Rotator::RotatorList</c>, matched
        /// verbatim by <c>set_selected_rotator</c>). Pushed on every guide-scope connect so a rotator the
        /// guider stored earlier — from its own UI or a pre-§63.19 Ara profile — stops steering calibration.</summary>
        public const string NoRotatorChoice = "None";

        public static IReadOnlyList<Phd2Method> BuildGuiderEngineConfigMessages(IGuiderSettings guider, GuiderAdvancedSettings? advanced = null) {
            var messages = new List<Phd2Method>();

            // §63.17 equipment selection — ordered FIRST (the daemon's own integration flow selects devices
            // before profile setup). Every selection treats ""/whitespace as "unset, keep the daemon's own"
            // (same sentinel convention as the numeric 0s below); values are the daemon's choice strings
            // verbatim. All of these are blocked while equipment is connected, so they ride the same
            // disconnected window as set_profile_setup (see RequiresDisconnectedEquipment).
            //
            // §63.20 — the daemon offers exactly ONE Alpaca choice per slot, generated from ITS stored
            // /alpaca/{host,port,*_device} config. So a selection naming a different server or device
            // number (the wizard's cross-server pickers, e.g. a guide camera on AlpacaBridge) can only
            // land if set_alpaca_server retargets that config FIRST — then the daemon's regenerated
            // choice string matches the selection exactly. The [host:port/N] suffix embedded in the
            // selection strings carries everything needed: the camera's endpoint wins for host/port
            // (guiding is camera-centric; the daemon has a single Alpaca server), and each slot
            // contributes its own device number when it lives on that same server.
            var cameraEp = ParseAlpacaSelectionEndpoint(guider.GuiderCamera);
            var mountEp = ParseAlpacaSelectionEndpoint(guider.GuiderMount);
            // §63.19 — PHD2 rotates its calibration by every move of the rotator it is given, on the
            // assumption that the GUIDE camera turns with it. That holds for an off-axis guider only. On a
            // separate guide scope the imaging CAA turns and the guide camera doesn't, so the rotator is
            // withheld and the guider's stored choice is reset to "None" (2026-10-16: a 49° Center-and-Rotate
            // turned a good calibration into dither spirals, and every frame after it trailed).
            var usesRotator = GuiderSettings.UsesGuideCameraRotator(guider.GuiderSetupType);
            var rotatorEp = usesRotator ? ParseAlpacaSelectionEndpoint(guider.GuiderRotator) : null;
            var host = cameraEp?.Host
                ?? (string.IsNullOrWhiteSpace(guider.GuiderAlpacaHost) ? null : guider.GuiderAlpacaHost.Trim());
            var port = cameraEp?.Port ?? (guider.GuiderAlpacaPort > 0 ? guider.GuiderAlpacaPort : (int?) null);
            static int? DeviceOn((string Host, int Port, int Device)? ep, string? host, int? port) =>
                ep is { } e && string.Equals(e.Host, host, StringComparison.OrdinalIgnoreCase) && e.Port == port
                    ? e.Device : null;
            if (host is not null || port is not null) {
                messages.Add(new Phd2SetAlpacaServer {
                    Parameters = new Phd2SetAlpacaServerParameter {
                        Host = host,
                        Port = port,
                        CameraDevice = DeviceOn(cameraEp, host, port),
                        TelescopeDevice = DeviceOn(mountEp, host, port),
                        RotatorDevice = DeviceOn(rotatorEp, host, port),
                    },
                });
            }
            if (!string.IsNullOrWhiteSpace(guider.GuiderCamera)) {
                messages.Add(new Phd2SetSelectedCamera { Parameters = new() { Camera = guider.GuiderCamera.Trim() } });
            }
            if (!string.IsNullOrWhiteSpace(guider.GuiderCameraId)) {
                messages.Add(new Phd2SetSelectedCameraId { Parameters = new() { CameraId = guider.GuiderCameraId.Trim() } });
            }
            if (!string.IsNullOrWhiteSpace(guider.GuiderMount)) {
                messages.Add(new Phd2SetSelectedMount { Parameters = new() { Mount = guider.GuiderMount.Trim() } });
            }
            if (!string.IsNullOrWhiteSpace(guider.GuiderAuxMount)) {
                messages.Add(new Phd2SetSelectedAuxMount { Parameters = new() { AuxMount = guider.GuiderAuxMount.Trim() } });
            }
            // The reset rides only when Ara owns the guider's equipment (a guide camera is picked): a profile
            // with nothing selected leaves the guider's own setup alone, as every other slot does.
            if (!usesRotator) {
                if (!string.IsNullOrWhiteSpace(guider.GuiderCamera)) {
                    messages.Add(new Phd2SetSelectedRotator { Parameters = new() { Rotator = NoRotatorChoice } });
                }
            } else if (!string.IsNullOrWhiteSpace(guider.GuiderRotator)) {
                messages.Add(new Phd2SetSelectedRotator { Parameters = new() { Rotator = guider.GuiderRotator.Trim() } });
            }

            var setup = new Phd2ProfileSetupParameter();
            if (guider.GuideFocalLength > 0) {
                setup.FocalLength = guider.GuideFocalLength;
            }
            if (guider.GuidePixelSize > 0) {
                setup.PixelSize = guider.GuidePixelSize;
            }
            // #1364 — multi-star is a profile-setup key, so it rides the same disconnected window.
            if (advanced?.MultiStarEnabled is bool multiStar) {
                setup.MultiStarEnabled = multiStar;
            }
            if (setup.FocalLength != null || setup.PixelSize != null || setup.MultiStarEnabled != null) {
                messages.Add(new Phd2SetProfileSetup { Parameters = setup });
            }

            // Every numeric param treats 0 as "unset" and is skipped: pushing 0 would overwrite PHD2's own
            // sensible value with a harmful one — aggressiveness 0 disables corrections, minMove 0 makes the
            // mount chase noise (PHD2 defaults ~0.2px). Profiles default to non-zero (0.7 / 0.15), so this only
            // skips an explicit/leaked 0, leaving PHD2's value in that edge case.
            // Hysteresis and Resist Switch name the parameter "aggression" (get_algo_param_names → algorithmName,
            // minMove, hysteresis|fastSwitch, aggression — verified against openastro-guider 2.1.0); other
            // algorithms differ or have none. This is the logical name: the send step resolves it per algorithm
            // (#1748), or set_algo_param answers "could not set param" and the value never lands (#1093).
            // #1364 — an algorithm change goes BEFORE the aggression / minimum-move params: set_algo replaces
            // the axis's algorithm instance, so params sent first would land on the old one and the new
            // algorithm would run with the guider's stored values instead of Ara's.
            var advancedMessages = BuildAdvancedSettingsMessages(advanced);
            messages.AddRange(advancedMessages.Where(m => m.Method == AlgorithmSetter));
            if (guider.RAAggressiveness > 0) {
                messages.Add(AlgoParam("ra", LogicalAggressiveness, guider.RAAggressiveness));
            }
            if (guider.DecAggressiveness > 0) {
                messages.Add(AlgoParam("dec", LogicalAggressiveness, guider.DecAggressiveness));
            }
            // #1156 — per-axis minimum move; each is pushed only when set.
            if (guider.MinimumMove > 0) {
                messages.Add(AlgoParam("ra", "minMove", guider.MinimumMove));
            }
            if (guider.DecMinimumMove > 0) {
                messages.Add(AlgoParam("dec", "minMove", guider.DecMinimumMove));
            }

            // Guide exposure — set_exposure is runtime-safe (PHD2 applies it on the next frame, guiding
            // continues). 0 = unset: never push it, the guider keeps its own duration.
            if (guider.GuideExposureMs > 0) {
                messages.Add(new Phd2SetExposure { Parameters = new int[] { guider.GuideExposureMs } });
            }

            // dec-guide-mode is always pushed, Auto included: Ara owns it (§63.5). Auto used to be skipped as
            // an "unset" sentinel, so a North the guider's profile picked up (Guiding Assistant Apply) outlived
            // the user's Auto in Ara and Dec drift that needed a South pulse was never corrected (#1448).
            messages.Add(DecModeMessage(guider));
            // #1364 — the rest of the advanced settings Ara keeps; all runtime-safe.
            messages.AddRange(advancedMessages.Where(m => m.Method != AlgorithmSetter));
            return messages;
        }

        /// <summary>§63.17 — the daemon blocks these RPCs while equipment is connected (doc/jsonrpc_api.md),
        /// so their presence in a push forces the disconnect → reconnect window. Single source of truth for
        /// the push's disconnect decision; unit-tested so a new selection setter can't silently skip it.
        /// #2074: the Alpaca server and the camera, mount and rotator setters also rebuild the guider's device
        /// object, even for the same choice, and that drops the calibration; so the push leaves them out when
        /// the guider already holds them. <c>set_profile_setup</c> rebuilds nothing, and
        /// <c>set_selected_camera_id</c> neither rebuilds nor (on this guider) needs the equipment off: it
        /// rides the selection group so the camera and its id always go together.</summary>
        public static bool RequiresDisconnectedEquipment(Phd2Method message) => message
            is Phd2SetProfileSetup
            or Phd2SetAlpacaServer
            or Phd2SetSelectedCamera
            or Phd2SetSelectedCameraId
            or Phd2SetSelectedMount
            or Phd2SetSelectedAuxMount
            or Phd2SetSelectedRotator;

        /// <summary>The tuning subset of the §63.5 push: every message that applies while the guider's
        /// equipment stays connected (set_algo_param, set_dec_guide_mode, set_exposure). This is what
        /// Imaging → Guiding → Tune Guiding sends, so an aggressiveness or exposure change never stops a
        /// running guide session. Pure — unit-tested.</summary>
        public static IReadOnlyList<Phd2Method> BuildGuiderTuningMessages(IGuiderSettings guider, GuiderAdvancedSettings? advanced = null) =>
            BuildGuiderEngineConfigMessages(guider, advanced).Where(m => !RequiresDisconnectedEquipment(m)).ToList();

        /// <summary>Select or create the active ARA profile's twin, sending no equipment selection. Same
        /// select-or-create-or-migrate as the connect path; best-effort like there — a profile RPC fault must
        /// not fail the caller. The profile list is refreshed first so the ensure decides against current
        /// daemon state.</summary>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Best-effort §63.4 boundary: a failed profile refresh must not fail the caller; logged, and the ensure decides on the list it has.")]
        public async Task SelectActiveAraProfileTwinAsync(CancellationToken ct) {
            try {
                await GetProfiles();
            } catch (OperationCanceledException) {
                throw;
            } catch (Exception ex) {
                Logger.Warning($"PHD2 §63.4 - profile refresh before push failed (ensure decides on a stale list): {ex.Message}");
            }
            await EnsureAraGuiderProfileAsync(ct);
        }

        /// <summary>
        /// §63.17 — on-demand re-push of the §63.5 engine config + equipment selections (the connect path
        /// pushes automatically; this serves POST /guider/profile/push so a settings edit takes effect without
        /// a full reconnect). Runs the same best-effort push — including its disconnect window when a
        /// selection/setup message is queued — then re-ensures the daemon's equipment is connected. Returns
        /// the RPC method names attempted, for the <c>guider.profile_pushed</c> event's fields-changed payload:
        /// a selection or setup message the guider already held is not sent, so it is not listed (#2074).
        /// Requires a connected guider (throws <see cref="InvalidOperationException"/>).
        /// </summary>
        /// <param name="again">#2439 — a try that Ara makes by itself after a push that failed. The person is not told again that
        /// the equipment does not connect, and a guider that kept another profile or refused the guide camera is a failure too:
        /// it would guide with another profile's camera.</param>
        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Catch-and-rethrow-typed boundary: a post-push equipment reconnect failure (transport drop, daemon contract break) is converted to GuiderRpcException so the service layer maps it to an actionable 422 instead of a raw 500. OperationCanceledException is rethrown untouched.")]
        public async Task<IReadOnlyList<string>> RepushGuiderEngineConfigAsync(CancellationToken ct, bool again = false) {
            if (!Connected) {
                throw new InvalidOperationException("guider is not connected");
            }
            // §63.4 — land the push in the ARA profile's TWIN, not whatever profile the daemon happens
            // to be sitting on (a web-UI switch or a fresh daemon selects some other profile, and a push
            // there silently configures the wrong rig).
            await SelectActiveAraProfileTwinAsync(ct);
            if (again && !HoldsActiveAraProfileTwin()) {
                throw new GuiderRpcException("set_profile_by_name", -1, "the guider did not select the active profile's own guider profile");
            }
            var plan = await PushGuiderEngineConfigAsync(ct);
            if (again && plan.CameraRefused) {
                throw new GuiderRpcException("set_selected_camera", -1, "the guider refused the active profile's guide camera");
            }
            var pushed = plan.Messages.Select(m => m.Method).Append(CameraGainSetter).Distinct().ToList();
            // The push only reconnects equipment when it opened the disconnect window; make the post-push
            // state deterministic for the caller either way. A reconnect failure here is a real, actionable
            // fault — the realistic case being a just-pushed selection the daemon can't connect (wrong
            // camera/mount choice) — and the push must NOT read as success while the daemon's equipment is
            // left off. EnsurePHD2EquipmentConnected reports failure by RETURNING FALSE (SendMessage swallows
            // transport errors into synthetic error responses, so it effectively never throws): check the
            // bool and surface a typed RPC error (→ 422 at the endpoint). The catch stays as a belt for a
            // daemon contract break (e.g. a non-boolean get_connected result throws InvalidCastException).
            bool equipmentConnected;
            try {
                equipmentConnected = await EnsurePHD2EquipmentConnected(notifyOnError: !again);
            } catch (OperationCanceledException) {
                throw;
            } catch (Exception ex) {
                throw new GuiderRpcException(EquipmentConnectSetter, -1,
                    $"profile pushed, but reconnecting the guider's equipment failed: {ex.Message}");
            }
            if (!equipmentConnected) {
                throw new GuiderRpcException(EquipmentConnectSetter, -1,
                    "profile pushed, but the daemon could not reconnect its equipment — check that the "
                    + "selected camera/mount/rotator are reachable (get_connected/set_connected failed).");
            }
            if (plan.RestoreCalibrationAfterReconnect) {
                await RestoreCalibrationAfterPushAsync(ct);
            }
            await PushCameraGainAsync(ct);
            return pushed;
        }

        private static Phd2SetAlgoParam AlgoParam(string axis, string name, double value) =>
            new() { Parameters = new Phd2SetAlgoParamParameter { Axis = axis, Name = name, Value = value } };

        /// <summary>
        /// ARA stores the dec-guide-mode lowercase ({auto,north,south,off}); PHD2's <c>set_dec_guide_mode</c>
        /// expects the capitalized {Auto,North,South,Off} (per the guider API reference). Unknown ⇒ Auto.
        /// </summary>
        public static string MapDecGuideMode(string? araMode) => araMode?.ToUpperInvariant() switch {
            "NORTH" => "North",
            "SOUTH" => "South",
            "OFF" => "Off",
            _ => "Auto",
        };
    }
}
