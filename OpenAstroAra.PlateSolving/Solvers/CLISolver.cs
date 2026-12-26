#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Enums;
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Core.Utility.Extensions;
using OpenAstroAra.Image.FileFormat;
using OpenAstroAra.Image.Interfaces;
using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.PlateSolving.Solvers {

    internal abstract class CLISolver : BaseSolver {
        protected string executableLocation;

        public CLISolver(string executableLocation) {
            this.executableLocation = executableLocation;
        }

        protected abstract string GetLocalizedPlateSolverName();

        protected abstract string GetArguments(
            string imageFilePath,
            string outputFilePath,
            PlateSolveParameter parameter,
            PlateSolveImageProperties imageProperties);

        protected abstract PlateSolveResult ReadResult(
            string outputFilePath,
            PlateSolveParameter parameter,
            PlateSolveImageProperties imageProperties);

        protected override async Task<PlateSolveResult> SolveAsyncImpl(
            IImageData source,
            PlateSolveParameter parameter,
            PlateSolveImageProperties imageProperties,
            IProgress<ApplicationStatus>? progress,
            CancellationToken cancelToken) {
            var result = new PlateSolveResult() { Success = false };
            string? imagePath = null, outputPath = null;
            // #1136 — per-stage timing, so the Pi benchmark can tell "writing the frame" from "the
            // solver" from "reading the result" without a profiler.
            var total = System.Diagnostics.Stopwatch.StartNew();
            long saveMs = 0, solverMs = 0;
            var timeout = parameter.Timeout ?? DefaultTimeout;
            LastExitCode = null; // instance state: a throw before the solver runs must not report the previous run's code
            try {
                // Update target coordinates
                if (source.MetaData.Target.Coordinates == null || double.IsNaN(source.MetaData.Target.Coordinates.RA))
                    source.MetaData.Target.Coordinates = source.MetaData.Telescope.Coordinates;
                // Copy Image to the solver's working directory (tmpfs when the host has one, see BaseSolver)
                imagePath = await PrepareAndSaveImage(source, cancelToken);
                saveMs = total.ElapsedMilliseconds;

                progress?.Report(new ApplicationStatus() { Status = Loc.Instance["LblSolving"] });

                outputPath = GetOutputPath(imagePath);

                using (var cts = CancellationTokenSource.CreateLinkedTokenSource(cancelToken)) {
                    cts.CancelAfter(timeout);
                    try {
                        // Pass the linked token so the timeout actually cancels the solve.
                        await StartCLI(imagePath, outputPath, parameter, imageProperties, progress, cts.Token);
                    } finally {
                        solverMs = total.ElapsedMilliseconds - saveMs;
                    }
                }

                //Extract solution coordinates
                result = ReadResult(outputPath, parameter, imageProperties);
            } catch (OperationCanceledException) {
                if (!cancelToken.IsCancellationRequested) {
                    Logger.Error($"Platesolver timed out after {timeout.TotalSeconds.ToString("0", System.Globalization.CultureInfo.InvariantCulture)} s (search radius {parameter.SearchRadius}°)");
                }
            } finally {
                Logger.Info($"Plate solve timing - {(result.Success ? "solved" : "no solution")} in {total.ElapsedMilliseconds} ms: write frame {saveMs} ms, solver {solverMs} ms, exit {LastExitCode?.ToString(System.Globalization.CultureInfo.InvariantCulture) ?? "n/a"}, radius {parameter.SearchRadius}°, scale {(parameter.SearchScale ? "searched" : "known")}");
                progress?.Report(new ApplicationStatus() { Status = string.Empty });

                var filePrefix = FAILED_FILENAME;
                if (!string.IsNullOrWhiteSpace(source?.MetaData?.Target?.Name)) {
                    filePrefix += $".{CoreUtil.ReplaceAllInvalidFilenameChars(source.MetaData.Target.Name)}";
                }
                if (parameter.Coordinates == null) {
                    filePrefix += ".blind";
                }

                // A non-final stage of the staged search (#1136) never keeps its failed frame: the move
                // from /dev/shm to the on-disk Failed/ directory is a 50 MB copy per stage that would
                // cancel the tmpfs gain, and each copy overwrote the last (same prefix). Only the
                // final failure is kept, which is the one worth looking at.
                var keep = result.Success || parameter.KeepFailedFrame ? result : new PlateSolveResult { Success = true };
                if (imagePath != null && File.Exists(imagePath)) {
                    MoveOrDeleteFile(keep, imagePath, filePrefix, cancelToken);
                }

                if (outputPath != null && File.Exists(outputPath)) {
                    MoveOrDeleteFile(keep, outputPath, filePrefix, cancelToken);
                }

                foreach (var file in GetSideCarFilePaths(imagePath ?? string.Empty)) {
                    MoveOrDeleteFile(keep, file, filePrefix, cancelToken);
                }
            }
            return result;
        }

        private static void MoveOrDeleteFile(PlateSolveResult result, string file, string movedFilePrefix, CancellationToken cancelToken) {
            try {
                if (!result.Success && !cancelToken.IsCancellationRequested) {
                    if (File.Exists(file)) {
                        var destination = Path.Combine(FAILED_DIRECTORY, $"{movedFilePrefix}.{Path.GetExtension(file)}");
                        if (File.Exists(destination)) {
                            File.Delete(destination);
                        }
                        File.Move(file, destination);
                    }
                } else {
                    File.Delete(file);
                }
            } catch (IOException ex) {
                Logger.Error(ex);
            } catch (UnauthorizedAccessException ex) {
                Logger.Error(ex);
            }
        }

        /// <summary>Where the frame for the solver goes. Overridden by a test: any other process that starts to solve
        /// sweeps the shared working directory.</summary>
        protected virtual string FrameDirectory => WORKING_DIRECTORY;

        protected async Task<string> PrepareAndSaveImage(IImageData source, CancellationToken cancelToken) {
            FileSaveInfo fileSaveInfo = new FileSaveInfo {
                FilePath = FrameDirectory,
                FilePattern = Path.GetRandomFileName(),
                FileType = FileType.FITS
            };

            return await source.SaveToDisk(fileSaveInfo, cancelToken: cancelToken);
        }

        protected abstract string GetOutputPath(string imageFilePath);

        /// <summary>
        /// Some solvers create more files than the result output path.
        /// Return a list of paths to those sidecar files be deleted.
        /// </summary>
        /// <param name="imageFilePath"></param>
        /// <returns></returns>
        protected virtual List<string> GetSideCarFilePaths(string imageFilePath) {
            return new List<string>();
        }

        protected async Task StartCLI(string imageFilePath, string outputFilePath, PlateSolveParameter parameter, PlateSolveImageProperties imageProperties, IProgress<ApplicationStatus>? progress, CancellationToken ct) {
            if (executableLocation != "cmd.exe" && !File.Exists(executableLocation)) {
                throw new FileNotFoundException("Platesolver executable not found. Please point to the correct platesolver executable in platsolving options.", executableLocation);
            }

            using var process = new System.Diagnostics.Process();
            System.Diagnostics.ProcessStartInfo startInfo = new System.Diagnostics.ProcessStartInfo();

            startInfo.WindowStyle = System.Diagnostics.ProcessWindowStyle.Normal;
            startInfo.FileName = executableLocation;
            startInfo.UseShellExecute = false;
            // #1188 — both streams are redirected and read asynchronously. Before, stdout was
            // redirected but never read (no BeginOutputReadLine), so the handlers below never fired
            // and a solver writing more than the pipe buffer (64 KB) blocked on write until the solve
            // timeout killed it.
            startInfo.RedirectStandardOutput = true;
            startInfo.RedirectStandardError = true;
            startInfo.CreateNoWindow = true;
            startInfo.Arguments = GetArguments(imageFilePath, outputFilePath, parameter, imageProperties);
            process.StartInfo = startInfo;
            process.EnableRaisingEvents = true;

            // A null line is end-of-stream; the solve result is only read once both have closed.
            var stdoutClosed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var stderrClosed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var tail = new Queue<string>();

            process.OutputDataReceived += (object sender, System.Diagnostics.DataReceivedEventArgs e) =>
                ReceiveOutputLine(e.Data, false, stdoutClosed, tail, progress);
            process.ErrorDataReceived += (object sender, System.Diagnostics.DataReceivedEventArgs e) =>
                ReceiveOutputLine(e.Data, true, stderrClosed, tail, progress);
            Logger.Debug($"Starting process '{executableLocation}' with args '{startInfo.Arguments}'");
            process.Start();
            process.BeginOutputReadLine();
            process.BeginErrorReadLine();
            try {
                await process.WaitForExitAsync(ct);
                // WaitForExitAsync already waits for the async readers to hit end-of-stream; waiting
                // on our own markers as well keeps "every line was handled before the result is read"
                // explicit rather than an implementation detail of Process.
                await Task.WhenAll(stdoutClosed.Task, stderrClosed.Task).WaitAsync(ct);
            } catch (OperationCanceledException) {
                // Timeout or caller cancellation: kill the solver and its still-attached children before
                // propagating. Unconditional (#1219) so a root that exits between the OCE and the kill
                // cannot skip its descendants — but no stronger than that: on Unix the tree walk finds
                // children by parent PID, so a grandchild that outlived an already-reaped solver has been
                // reparented and is NOT reached (that needs a process group, which .NET cannot create for
                // a child). What is guaranteed is that the readers below are stopped, so such a
                // grandchild's later output never reaches the progress sink after the solve is over.
                try {
                    process.Kill(entireProcessTree: true);
                } catch (Exception ex) when (ex is InvalidOperationException or System.ComponentModel.Win32Exception or NotSupportedException) {
                    Logger.Error(ex);
                }
                throw;
            } finally {
                // Stop the async readers before the process is disposed (#1219): a reader still
                // attached to a pipe a grandchild holds would otherwise keep delivering that
                // grandchild's output to the progress sink after the solve has ended.
                CancelReadQuietly(process.CancelOutputRead);
                CancelReadQuietly(process.CancelErrorRead);
            }
            // §42.2 row 14 — a solver crash used to be indistinguishable from a clean no-solution
            // (success was inferred solely from the sidecar file). Surface the exit code so the
            // generic solve-retry loop's failures are diagnosable; solver subclasses map their
            // documented codes (ASTAP: 1 = clean no-solution, 32/33 = missing star database, ...).
            // The last lines the solver printed go with it, since per-line output is Debug only.
            var exitCode = process.ExitCode;
            LastExitCode = exitCode;
            if (exitCode != 0) {
                string lastOutput;
                lock (tail) {
                    LastExitTail = tail.ToArray();
                    lastOutput = tail.Count == 0 ? string.Empty : $"; last output:{Environment.NewLine}{string.Join(Environment.NewLine, tail)}";
                }
                Logger.Warning($"Plate solver '{Path.GetFileName(executableLocation)}' exited with code {exitCode}{DescribeExitCode(exitCode)}{lastOutput}");
            }
        }

        /// <summary>The last <see cref="OutputTailLines"/> lines the solver printed before a non-zero
        /// exit (stderr lines prefixed <c>[stderr]</c>), as carried by the exit warning; null until a
        /// run ends that way. Exposed for subclasses and tests (#1219).</summary>
        protected IReadOnlyList<string>? LastExitTail { get; private set; }

        /// <summary>Exit code of the last solver run, for the timing line; null before the first run.</summary>
        protected int? LastExitCode { get; private set; }

        /// <summary>The solve budget when the parameter sets none (the pre-#1136 cap).</summary>
        internal static readonly TimeSpan DefaultTimeout = TimeSpan.FromMinutes(10);

        // CancelOutputRead/CancelErrorRead throw InvalidOperationException when the matching
        // Begin*ReadLine never ran (a Start that failed); nothing to stop then.
        private static void CancelReadQuietly(Action cancel) {
            try {
                cancel();
            } catch (InvalidOperationException) {
                // reader was never started
            }
        }

        /// <summary>How many of the solver's last output lines the non-zero-exit warning carries.</summary>
        private const int OutputTailLines = 20;

        [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "Process output callback on a thread-pool reader thread: an exception escaping it (a failing progress sink) is unhandled and process-fatal, so it is logged and the solve carries on.")]
        private void ReceiveOutputLine(string? line, bool stdErr, TaskCompletionSource closed, Queue<string> tail, IProgress<ApplicationStatus>? progress) {
            if (line == null) {
                closed.TrySetResult();
                return;
            }
            if (string.IsNullOrWhiteSpace(line)) {
                return;
            }
            lock (tail) {
                tail.Enqueue(stdErr ? $"[stderr] {line}" : line);
                while (tail.Count > OutputTailLines) {
                    tail.Dequeue();
                }
            }
            try {
                OnSolverOutput(line, stdErr, progress);
            } catch (Exception ex) {
                Logger.Error(ex);
            }
        }

        /// <summary>Solver-specific meaning of a non-zero exit code, appended to the exit-code
        /// warning (e.g. ASTAP's documented codes). Empty when the code isn't recognized.</summary>
        protected virtual string DescribeExitCode(int exitCode) => string.Empty;

        /// <summary>One non-blank line of solver output, stdout or stderr, called on a reader thread
        /// (the two streams can call concurrently). The line becomes the solve's progress status and
        /// is logged at Debug. stderr used to be logged at Error, but CLI solvers print routine
        /// progress and diagnostics there, so a successful solve would have filled the log with
        /// errors; a failing solve surfaces the last lines at Warning with its exit code instead.
        /// Note (#1219): with the file sink at Debug every line is a synchronous log write on the
        /// pipe-drain thread; a verbose solver under DEBUG logging is slowed by its own output.</summary>
        protected virtual void OnSolverOutput(string line, bool stdErr, IProgress<ApplicationStatus>? progress) {
            progress?.Report(new ApplicationStatus() { Status = line });
            Logger.Debug(stdErr ? $"[stderr] {line}" : line);
        }
    }
}