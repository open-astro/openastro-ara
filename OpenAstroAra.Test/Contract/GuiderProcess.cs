#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Contract {

    /// <summary>#1134 — the real guider program (openastro-guider), started by the test in a home folder of its own
    /// and on ports of its own, and stopped with it. It is only ever this process: a guider that somebody else runs is
    /// never asked, stopped or started.
    ///
    /// It also stands in for systemd, which the daemon asks about its guider (<see cref="IGuiderProcessSupervisor"/>).
    /// As on a rig (the guider's unit has <c>Restart=on-failure</c>, <c>RestartSec=3</c>) a killed guider comes back by
    /// itself after 3 s, and one that ended cleanly stays down until the daemon asks for a start or a restart.</summary>
    internal sealed class GuiderProcess : IGuiderProcessSupervisor, IDisposable {

        /// <summary>The program to test: a built <c>phd2.bin</c>, or <c>openastro-guider</c> out of an unpacked .deb.</summary>
        internal const string BinVar = "ARA_GUIDER_BIN";
        internal const string Host = "127.0.0.1";

        // Instance n listens on 4400+n-1 (JSON-RPC, what Ara talks to) and 4300+n-1. From 200 up neither port
        // is one that a guider in normal use (instance 1 to 99) could want.
        private const int FirstInstance = 200;
        private const int LastInstance = 599;
        private static readonly TimeSpan StartTimeout = TimeSpan.FromSeconds(30);
        private static readonly TimeSpan SystemdRestartDelay = TimeSpan.FromSeconds(3);

        private readonly string bin;
        private readonly int instance;
        private readonly string home = Path.Combine(Path.GetTempPath(), $"oara-guider-{Guid.NewGuid():N}");
        private readonly object gate = new();
        private readonly List<string> output = new();
        private Process? process;       // guarded by gate
        private bool comingBack;        // guarded by gate: systemd is about to start it again
        private bool disposed;          // guarded by gate
        private int starts;

        private GuiderProcess(string bin) {
            this.bin = bin;
            instance = FreeInstance();
            Directory.CreateDirectory(home);
            AppDomain.CurrentDomain.ProcessExit += OnTestHostExit;
        }

        /// <summary>The port Ara connects to.</summary>
        public int Port => 4400 + instance - 1;

        /// <summary>How often the program was started.</summary>
        public int Starts => Volatile.Read(ref starts);

        /// <summary>How often the daemon asked for a restart or a start.</summary>
        public int Asked { get; private set; }

        /// <summary>False: nothing brings the guider back but <see cref="Start"/>, and the daemon's restart is refused.</summary>
        public bool ComesBack { get; set; } = true;

        /// <summary>Null when the environment names no guider: the tests then skip.</summary>
        public static GuiderProcess? FromEnvironment(Func<string, string?> env) {
            var bin = env(BinVar)?.Trim();
            if (string.IsNullOrEmpty(bin)) {
                return null;
            }
            // A typo fails loudly instead of skipping.
            return File.Exists(bin) ? new GuiderProcess(Path.GetFullPath(bin))
                : throw new ArgumentException($"{BinVar}='{bin}' is not a file");
        }

        [SuppressMessage("Security", "CA5394:Do not use insecure randomness", Justification = "Picks a port, nothing secret.")]
        private static int FreeInstance() {
            for (var i = 0; i < 50; i++) {
                var candidate = Random.Shared.Next(FirstInstance, LastInstance + 1);
                if (IsFree(4400 + candidate - 1) && IsFree(4300 + candidate - 1)) {
                    return candidate;
                }
            }
            throw new InvalidOperationException("no free pair of ports for the guider");
        }

        private static bool IsFree(int port) {
            try {
                using var listener = new TcpListener(IPAddress.Any, port);
                listener.Start();
                return true;
            } catch (SocketException) {
                return false;
            }
        }

        public void Start() {
            lock (gate) {
                comingBack = false;
                if (disposed || process is { HasExited: false }) {
                    return;
                }
                process?.Dispose();
                var info = new ProcessStartInfo(bin) {
                    WorkingDirectory = home, UseShellExecute = false, RedirectStandardOutput = true, RedirectStandardError = true,
                };
                info.ArgumentList.Add("--auto-connect"); // as its unit starts it
                info.ArgumentList.Add("-i");
                info.ArgumentList.Add(instance.ToString(CultureInfo.InvariantCulture));
                // Settings, logs, darks and the instance lock all go under this home.
                info.Environment["HOME"] = home;
                foreach (var name in new[] { "RUNTIME_DIRECTORY", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "DISPLAY", "WAYLAND_DISPLAY" }) {
                    info.Environment.Remove(name);
                }
                process = Process.Start(info) ?? throw new InvalidOperationException($"could not start {bin}");
                process.OutputDataReceived += (_, e) => Keep(e.Data);
                process.ErrorDataReceived += (_, e) => Keep(e.Data);
                process.BeginOutputReadLine();
                process.BeginErrorReadLine();
                Interlocked.Increment(ref starts);
            }
        }

        private void Keep(string? line) {
            if (line is not null) {
                lock (output) {
                    output.Add(line);
                }
            }
        }

        public async Task StartAndWaitAsync() {
            Start();
            var since = Stopwatch.StartNew();
            while (!await AnswersAsync().ConfigureAwait(false)) {
                if (!IsRunning || since.Elapsed > StartTimeout) {
                    throw new InvalidOperationException($"{bin} did not open port {Port} (running: {IsRunning}).{Environment.NewLine}{LogTail()}");
                }
                await Task.Delay(100).ConfigureAwait(false);
            }
        }

        private async Task<bool> AnswersAsync() {
            using var probe = new TcpClient();
            try {
                await probe.ConnectAsync(Host, Port).ConfigureAwait(false);
                return true;
            } catch (SocketException) {
                return false;
            }
        }

        public bool IsRunning {
            get {
                lock (gate) {
                    return process is { HasExited: false };
                }
            }
        }

        /// <summary>SIGKILL, as a crash. systemd starts it again after 3 s (unless <see cref="ComesBack"/> is false).</summary>
        public async Task KillAsync() {
            Process? killed;
            lock (gate) {
                killed = process;
                comingBack = ComesBack;
            }
            if (killed is null) {
                return;
            }
            killed.Kill(entireProcessTree: true);
            await killed.WaitForExitAsync().ConfigureAwait(false);
            if (ComesBack) {
                _ = StartLaterAsync();
            }
        }

        private async Task StartLaterAsync() {
            await Task.Delay(SystemdRestartDelay).ConfigureAwait(false);
            lock (gate) {
                if (comingBack) {
                    Start();
                }
            }
        }

        /// <summary>SIGTERM, as <c>systemctl stop</c>: the guider ends by itself, and systemd leaves it down.
        /// Returns its exit code.</summary>
        public async Task<int> StopAsync() {
            Process stopped;
            lock (gate) {
                stopped = process ?? throw new InvalidOperationException("the guider was never started");
            }
            using (var kill = Process.Start("kill", ["-TERM", stopped.Id.ToString(CultureInfo.InvariantCulture)])) {
                await kill.WaitForExitAsync().ConfigureAwait(false);
            }
            await stopped.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(20)).ConfigureAwait(false);
            return stopped.ExitCode;
        }

        /// <summary>The end of what the guider printed and of its newest debug log, for a test that failed.</summary>
        public string LogTail(int lines = 60) {
            string printed;
            lock (output) {
                printed = string.Join(Environment.NewLine, output.TakeLast(lines));
            }
            var log = Directory.EnumerateFiles(home, "*DebugLog*", SearchOption.AllDirectories)
                .OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
            var logged = log is null ? "(no debug log)" : string.Join(Environment.NewLine, ReadShared(log).Where(IsTelling).TakeLast(lines));
            return $"--- guider output ---{Environment.NewLine}{printed}{Environment.NewLine}--- {Path.GetFileName(log)} ---{Environment.NewLine}{logged}";
        }

        // Ara asks for the state many times a second, and a star search logs every candidate: left out.
        private static bool IsTelling(string line) =>
            !Chatter.Any(noise => line.Contains(noise, StringComparison.Ordinal))
            && !(line.Contains("evsrv: ", StringComparison.Ordinal) && !line.Contains(" request: ", StringComparison.Ordinal) && !line.Contains("\"error\"", StringComparison.Ordinal));

        private static readonly string[] Chatter = ["case statement mapped", "Star::Find", "AutoFind", "\"method\":\"get_", "returns ", "AlpacaClient ", "/profile/",
            "orker thread", "CameraToMount", "UpdateGuideState", "Alpaca Camera: "];

        // The guider still has it open.
        private static List<string> ReadShared(string path) {
            using var reader = new StreamReader(new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete));
            var read = new List<string>();
            while (reader.ReadLine() is { } line) {
                read.Add(line);
            }
            return read;
        }

        // ── systemd's side ──

        public Task<GuiderProcessStatus> QueryStatusAsync(CancellationToken ct) {
            lock (gate) {
                return Task.FromResult(process is { HasExited: false } ? GuiderProcessStatus.Active
                    : comingBack ? GuiderProcessStatus.Activating
                    : GuiderProcessStatus.Inactive);
            }
        }

        public async Task<GuiderUnitAnswer> RequestRestartAsync(CancellationToken ct) {
            Asked++;
            if (!ComesBack) {
                return new GuiderUnitAnswer(GuiderUnitRefusal.Failed, "the test keeps the guider down");
            }
            if (IsRunning) {
                await StopAsync().ConfigureAwait(false);
            }
            Start();
            return default;
        }

        public Task<GuiderUnitAnswer> RequestStartAsync(CancellationToken ct) {
            Asked++;
            if (!ComesBack) {
                return Task.FromResult(new GuiderUnitAnswer(GuiderUnitRefusal.Failed, "the test keeps the guider down"));
            }
            Start();
            return Task.FromResult(default(GuiderUnitAnswer));
        }

        private void OnTestHostExit(object? sender, EventArgs e) => Dispose();

        public void Dispose() {
            AppDomain.CurrentDomain.ProcessExit -= OnTestHostExit;
            lock (gate) {
                if (disposed) {
                    return;
                }
                disposed = true;
                comingBack = false;
                if (process is { HasExited: false }) {
                    process.Kill(entireProcessTree: true);
                    process.WaitForExit(10_000);
                }
                process?.Dispose();
                process = null;
            }
            try {
                Directory.Delete(home, recursive: true);
            } catch (IOException) {
                // best effort: a temp folder is not worth failing a teardown for
            }
        }
    }
}
