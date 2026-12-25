#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Locale;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Core.Utility.Notification;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;

namespace OpenAstroAra.PlateSolving.Solvers {

    internal sealed class ASTAPSolver : CLISolver, OpenAstroAra.PlateSolving.Interfaces.IScaleSearchSolver {

        public sealed class ASTAPValidationFailedException : OpenAstroAra.PlateSolving.PlateSolverConfigurationException {

            internal ASTAPValidationFailedException(string reason) : base($"ASTAP validation failed: {reason}") {
            }

            public ASTAPValidationFailedException() {
            }

            public ASTAPValidationFailedException(string message, Exception innerException) : base(message, innerException) {
            }
        }

        public ASTAPSolver(string executableLocation)
            : this(executableLocation, databaseLocation: null) {
        }

        /// <param name="databaseLocation">Directory of the star database files, passed to
        /// <c>astap_cli</c> as <c>-d</c>. Null/empty leaves ASTAP to its own default lookup (the
        /// executable's directory and a couple of fixed system paths) — which on the Pi package is
        /// nowhere, since the daemon ships the database under the profile's index path.</param>
        public ASTAPSolver(string executableLocation, string? databaseLocation)
            : base(executableLocation) {
            this.databaseLocation = string.IsNullOrWhiteSpace(databaseLocation) ? null : databaseLocation.Trim();
        }

        private readonly string? databaseLocation;
        // Process-wide: the factory builds a new solver per solve, so an instance flag would warn on
        // every attempt of every centering loop.
        private static int databaseMissingWarned;
        private static int partialDatabaseWarned;

        /// <summary>The <c>-d</c> directory this solver will pass, or null when unset, absent on disk,
        /// or empty (the .deb's tmpfiles entry creates the directory before any database is downloaded
        /// into it, so "exists" alone would hand ASTAP an empty dir and exit 32). Touches the file
        /// system on every read — fine per solve; a polled UI check should cache it.</summary>
        public string? EffectiveDatabaseLocation => AstapStarDatabase.EffectiveLocation(databaseLocation);

        /// <summary>Test seam: the exact argument string a solve would run with (the class is sealed,
        /// so the protected builder cannot be reached by subclassing from the test project).</summary>
        internal string ArgumentsFor(string imageFilePath, string outputFilePath, PlateSolveParameter parameter,
                PlateSolveImageProperties imageProperties) =>
            GetArguments(imageFilePath, outputFilePath, parameter, imageProperties);

        // ASTAP's documented command-line exit codes — lets the §42.2 exit-code warning
        // distinguish a clean no-solution (1) from an environment problem (16/32/33, which no
        // amount of per-solve retrying fixes) and from an outright crash (anything else).
        protected override string DescribeExitCode(int exitCode) => exitCode switch {
            1 => " (no solution found)",
            2 => " (not enough stars detected)",
            16 => " (error reading the image file)",
            32 => " (no star database found — check the ASTAP star database installation)",
            33 => " (error reading the star database)",
            _ => " (undocumented code — possible solver crash)",
        };

        /// <summary>The picture did not match the sky, or had too few stars for it: nothing is wrong with the solver. Its
        /// warning does not count: ASTAP adds advice about the image size to every photo of many cameras.</summary>
        private static bool IsPlainlyUnsolved(string? solved, string? error) =>
            solved?.Trim() == "F" && (string.IsNullOrWhiteSpace(error) || error.Trim() == "Not enough stars.");

        protected override PlateSolveResult ReadResult(
            string outputFilePath,
            PlateSolveParameter parameter,
            PlateSolveImageProperties imageProperties) {
            var result = new PlateSolveResult() { Success = false };
            if (!File.Exists(outputFilePath)) {
                Logger.Error("ASTAP - Plate solve failed. No output file found.");
                if (!parameter.DisableNotifications) {
                    Notifier.ShowError(Loc.Instance["LblASTAPNoOutputFile"]);
                }
                return result;
            }

            var dict = File.ReadLines(outputFilePath)
                .Where(line => !string.IsNullOrWhiteSpace(line))
                .Select(line => line.Split('=', 2, StringSplitOptions.None))
                .ToDictionary(parts => parts[0], parts => parts[1]);

            dict.TryGetValue("WARNING", out var warning);

            if (!dict.TryGetValue("PLTSOLVD", out var solved) || solved != "T") {
                dict.TryGetValue("ERROR", out var error);
                Logger.Error($"ASTAP - Plate solve failed.{Environment.NewLine}{warning}{Environment.NewLine}{error}");
                // ASTAP's advice ("increase downsampling!!") is for its own window: it stays in the log.
                if (!parameter.DisableNotifications) {
                    if (!IsPlainlyUnsolved(solved, error)) {
                        Notifier.ShowError(String.Format(CultureInfo.CurrentCulture, Loc.Instance["LblASTAPSolveFailed"], error, "").TrimEnd());
                    } else if (!parameter.QuietWhenUnsolved) {
                        // A picture that does not match the sky is no equipment fault.
                        Notifier.ShowExternalWarning("A picture could not be matched to the sky. The stars may be blurred, or there may be too few of them.", "Plate solving");
                    }
                }
                return result;
            }

            if (!string.IsNullOrWhiteSpace(warning)) {
                Logger.Warning($"ASTAP - {warning}");
                if (!parameter.DisableNotifications) {
                    Notifier.ShowExternalWarning($"{warning}", Loc.Instance["LblASTAPWarning"]);
                }
            }

            var wcs = new WorldCoordinateSystem(
                double.Parse(dict["CRVAL1"], CultureInfo.InvariantCulture),
                double.Parse(dict["CRVAL2"], CultureInfo.InvariantCulture),
                double.Parse(dict["CRPIX1"], CultureInfo.InvariantCulture),
                double.Parse(dict["CRPIX2"], CultureInfo.InvariantCulture),
                double.Parse(dict["CD1_1"], CultureInfo.InvariantCulture),
                double.Parse(dict["CD1_2"], CultureInfo.InvariantCulture),
                double.Parse(dict["CD2_1"], CultureInfo.InvariantCulture),
                double.Parse(dict["CD2_2"], CultureInfo.InvariantCulture)
            );

            result.Success = true;
            result.Coordinates = new Coordinates(
                double.Parse(dict["CRVAL1"], CultureInfo.InvariantCulture),
                double.Parse(dict["CRVAL2"], CultureInfo.InvariantCulture),
                Epoch.J2000,
                Coordinates.RAType.Degrees
            );

            // result.PositionAngle = 360 - double.Parse(dict["CROTA2"], CultureInfo.InvariantCulture);

            /*
             * CDELT1 and CDELT2 are obsolete.
             * To calculate pixel scale, we should add the squares of CD1_2 and CD2_2 and take the square root to get degrees.
             */
            if (dict.ContainsKey("CD1_2") && dict.ContainsKey("CD2_2")) {
                double.TryParse(dict["CD1_2"], NumberStyles.Any, CultureInfo.InvariantCulture, out double cr1y);
                double.TryParse(dict["CD2_2"], NumberStyles.Any, CultureInfo.InvariantCulture, out double cr2y);

                result.Pixscale = AstroUtil.DegreeToArcsec(Math.Sqrt(Math.Pow(cr1y, 2) + Math.Pow(cr2y, 2)));
            }
            if (!double.IsNaN(result.Pixscale)) {
                result.Radius = AstroUtil.ArcsecToDegree(Math.Sqrt(Math.Pow(imageProperties.ImageWidth * result.Pixscale, 2) + Math.Pow(imageProperties.ImageHeight * result.Pixscale, 2)) / 2d);
            }
            result.PositionAngle = 360 - (wcs.Rotation - 180);
            result.Flipped = !wcs.Flipped;

            return result;
        }

        protected override string GetLocalizedPlateSolverName() {
            return Loc.Instance["LblASTAPNotFound"];
        }

        /// <summary>
        /// Creates the arguments to launch ASTAP process
        /// </summary>
        /// <returns></returns>
        /// <remarks>http://www.hnsky.org/astap.htm#astap_command_line</remarks>
        protected override string GetArguments(
            string imageFilePath,
            string outputFilePath,
            PlateSolveParameter parameter,
            PlateSolveImageProperties imageProperties) {
            var args = new List<string>();

            //File location to solve
            args.Add($"-f \"{imageFilePath}\"");

            // Star database directory. Without -d, astap_cli only looks next to itself and in a few
            // fixed paths, none of which the daemon populates; a configured directory that is missing
            // or empty falls back to that default lookup (logged once per process) rather than
            // forcing exit 32.
            if (EffectiveDatabaseLocation is string db) {
                // #1121 — with several databases installed ASTAP picks one itself; name it instead,
                // from the field of view (AstapStarDatabase.Select has the rule).
                var installed = AstapStarDatabase.Databases(db);
                var partial = AstapStarDatabase.PartialDatabases(db);
                if (partial.Count > 0 && System.Threading.Interlocked.CompareExchange(ref partialDatabaseWarned, 1, 0) == 0) {
                    Logger.Warning($"Plate solve - ASTAP star database(s) {string.Join(", ", partial)} under '{db}' (or one of its package subdirectories) are incomplete (fewer than {AstapStarDatabase.MinTileFiles} tiles — an interrupted download?) and will not be used; finish or remove them (#1215).");
                }
                var database = AstapStarDatabase.Select(installed, imageProperties.FoVH);
                // #1136 — a Data Manager package sits in its own subdirectory of the configured path;
                // ASTAP reads one directory, so -d points at where the chosen (or only) database is.
                var only = installed.Count == 1 ? installed[0] : null;
                var dbDir = AstapStarDatabase.DirectoryFor(db, database ?? only) ?? db;
                args.Add($"-d \"{dbDir}\"");
                if (database is not null) {
                    Logger.Debug($"Plate solve - ASTAP star databases {string.Join(", ", installed)} installed; using {database} in '{dbDir}' for a {imageProperties.FoVH.ToString("0.###", CultureInfo.InvariantCulture)}° field");
                    args.Add($"-D {database}");
                }
            } else if (databaseLocation is not null
                    && System.Threading.Interlocked.CompareExchange(ref databaseMissingWarned, 1, 0) == 0) {
                Logger.Warning($"Plate solve - ASTAP star database directory '{databaseLocation}' is missing or empty; leaving ASTAP to its default lookup. Download a database from Settings → Sky data (it installs there) or fix Options → Plate solving.");
            }

            //Field height of image. -fov 0 asks ASTAP to search the scale itself: the staged search's
            //"the profile's optics are wrong" stage (#1136).
            var fov = parameter.SearchScale ? 0 : Math.Round(imageProperties.FoVH, 6);
            args.Add($"-fov {fov.ToString(CultureInfo.InvariantCulture)}");

            //Downsample factor; 0 in the parameter = from the pixel scale (#1136)
            var downsample = parameter.DownSampleFactor > 0
                ? parameter.DownSampleFactor
                : SolveTuning.DownsampleFor(imageProperties.ArcSecPerPixel, imageProperties.ImageHeight);
            if (parameter.DownSampleFactor <= 0) {
                Logger.Debug($"Plate solve - downsample {downsample} from {imageProperties.ArcSecPerPixel.ToString("0.00", CultureInfo.InvariantCulture)}\"/px native scale, {imageProperties.ImageHeight} px high");
            }
            args.Add($"-z {downsample}");

            //Max number of stars
            args.Add($"-s {parameter.MaxObjects}");

            if (parameter.SearchRadius > 0 && parameter.Coordinates != null) {
                //Search field radius
                args.Add($"-r {parameter.SearchRadius}");

                var ra = Math.Round(parameter.Coordinates.RA, 6);
                //Right Ascension in hours. ASTAP's -ra expects hours (0..24), and Coordinates.RA is in hours - do NOT
                //"correct" this to RADegrees.
                args.Add($"-ra {ra.ToString(CultureInfo.InvariantCulture)}");

                var spd = Math.Round(parameter.Coordinates.Dec + 90.0, 6);
                //South pole distance in degrees
                args.Add($"-spd {spd.ToString(CultureInfo.InvariantCulture)}");
            } else {
                //Search field radius
                args.Add($"-r {180}");
            }

            return string.Join(" ", args);
        }

        protected override void EnsureSolverValid(PlateSolveParameter parameter) {
            if (string.IsNullOrWhiteSpace(this.executableLocation)) {
                throw new ASTAPValidationFailedException($"ASTAP executable location missing! Please enter the location in the platesolver options!");
            }
            if (!File.Exists(this.executableLocation)) {
                throw new ASTAPValidationFailedException($"ASTAP executable not found at {this.executableLocation}");
            }
            // The N.I.N.A. port refused DownSampleFactor 0 when the executable carried no Windows file
            // version (ASTAP < 0.9.1.0 had no auto downsample). A Linux ELF never has one, so on the Pi
            // that check rejected every solve with the automatic default (#1136, caught on the CM4 rig).
            // The builder never hands ASTAP a 0 anyway: it derives the factor from the pixel scale.
        }

        protected override string GetOutputPath(string imageFilePath) {
            return Path.Combine(Path.GetDirectoryName(imageFilePath) ?? string.Empty, Path.GetFileNameWithoutExtension(imageFilePath)) + ".ini";
        }

        protected override List<string> GetSideCarFilePaths(string imageFilePath) {
            return new List<string>() {
                Path.Combine(Path.GetDirectoryName(imageFilePath) ?? string.Empty, Path.GetFileNameWithoutExtension(imageFilePath)) + ".wcs"
            };
        }
    }
}