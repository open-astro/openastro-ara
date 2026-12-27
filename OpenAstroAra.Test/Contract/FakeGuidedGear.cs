#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.TestHarness.Net;
using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.Diagnostics;
using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test.Contract {

    /// <summary>One exposure a simulated camera took. <c>Ended</c> is null while it runs and when it was cut short.</summary>
    internal sealed record SimulatedExposure(TimeSpan Started, double Seconds, bool Light) {
        public TimeSpan? Ended { get; set; }
        public bool Aborted { get; set; }
        public bool Complete => Ended is not null && !Aborted;
    }

    /// <summary>
    /// #1134 — the gear of a guided night on one loopback Alpaca server: a guide camera (camera/0), a main camera
    /// (camera/1) and a mount that takes guide pulses (telescope/0). The guider program has no simulated gear of its
    /// own (it speaks Alpaca only), so this is what it calibrates and guides on.
    ///
    /// The sky is a fixed field of stars that moves over the guide camera as the mount does: every guide pulse moves it
    /// at the sidereal guide rate and the mount drifts slowly in both axes, all in real time. An exposure lasts as long
    /// as it says. Not simulated: seeing, periodic error, backlash, slews, the sides of the pier.
    /// </summary>
    internal sealed class FakeGuidedGear : IDisposable {

        public const int GuideCamera = 0;
        public const int MainCamera = 1;
        public const double GuidePixelMicrons = 3.75;
        public const int GuideFocalLengthMm = 400;
        private const int Width = 640;
        private const int Height = 480;
        private const double SiderealRateDegPerSec = 15.0 / 3600;
        private const double ArcsecPerPixel = 206.265 * GuidePixelMicrons / GuideFocalLengthMm;
        private const double RaDriftPxPerSec = 0.02;
        private const double DecDriftPxPerSec = 0.01;
        private const int NotConnected = 0x407;
        private const int NotImplemented = 0x400;

        private static readonly (double X, double Y, double Peak)[] Stars = [
            (80, 60, 30000), (200, 120, 25000), (320, 240, 40000), (500, 100, 20000), (120, 350, 35000), (420, 380, 28000),
            (560, 300, 22000), (250, 420, 18000), (380, 60, 26000), (60, 250, 32000), (520, 430, 24000), (300, 160, 15000),
        ];

        private sealed class Camera {
            public bool Connected;
            public bool Unplugged;
            public int Gain = 50;
            public readonly List<SimulatedExposure> Exposures = [];
        }

        private readonly HttpListener listener;
        private readonly CancellationTokenSource closing = new();
        private readonly Task loop;
        private readonly Stopwatch clock = Stopwatch.StartNew();
        private readonly object gate = new();
        private readonly Camera[] cameras = [new(), new()];       // guarded by gate
        private bool mountConnected;                              // guarded by gate
        private double pulsedRa, pulsedDec;                       // guarded by gate: px the pulses moved the field
        private int pulses;
        private readonly ushort[] sky = Noise();                  // the background, made once

        public FakeGuidedGear() {
            (listener, Port) = LoopbackListener.Bind();
            loop = Task.Run(ServeAsync);
        }

        public int Port { get; }

        /// <summary>The guide pulses the mount received.</summary>
        public int Pulses => Volatile.Read(ref pulses);

        /// <summary>Everything a camera exposed so far, oldest first.</summary>
        public IReadOnlyList<SimulatedExposure> Exposures(int camera) {
            lock (gate) {
                foreach (var exposure in cameras[camera].Exposures) {
                    Finish(exposure);
                }
                return cameras[camera].Exposures.Select(e => e with { }).ToArray();
            }
        }

        /// <summary>The cap is on the guide scope: no stars. The guider's darks ask for it, as its cameras have no shutter.</summary>
        public bool Capped { get; set; }

        /// <summary>Pulls the guide camera's cable, or puts it back.</summary>
        public void Unplug(bool unplugged) {
            lock (gate) {
                cameras[GuideCamera].Unplugged = unplugged;
                if (unplugged) {
                    cameras[GuideCamera].Connected = false;
                }
            }
        }

        private void Finish(SimulatedExposure exposure) {
            var end = exposure.Started + TimeSpan.FromSeconds(exposure.Seconds);
            if (exposure.Ended is null && !exposure.Aborted && clock.Elapsed >= end) {
                exposure.Ended = end;
            }
        }

        [SuppressMessage("Design", "CA1031:Do not catch general exception types",
            Justification = "One request that ends badly (a client killed in the middle of it) must not end the server.")]
        private async Task ServeAsync() {
            while (await LoopbackListener.AcceptAsync(listener, closing.Token).ConfigureAwait(false) is { } context) {
                _ = Task.Run(async () => {
                    try {
                        await AnswerAsync(context).ConfigureAwait(false);
                    } catch (Exception) {
                        // the client went away: a killed guider does
                    }
                });
            }
        }

        [SuppressMessage("Globalization", "CA1308:Normalize strings to uppercase", Justification = "Alpaca paths are lower case.")]
        private async Task AnswerAsync(HttpListenerContext context) {
            var path = context.Request.Url!.AbsolutePath.ToLowerInvariant();
            var parts = path.Split('/', StringSplitOptions.RemoveEmptyEntries);
            byte[] body;
            var type = "application/json";
            try {
                var form = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                if (context.Request.HttpMethod == "PUT") {
                    using var reader = new StreamReader(context.Request.InputStream, Encoding.UTF8);
                    foreach (var pair in (await reader.ReadToEndAsync().ConfigureAwait(false)).Split('&', StringSplitOptions.RemoveEmptyEntries)) {
                        var split = pair.Split('=', 2);
                        form[WebUtility.UrlDecode(split[0])] = split.Length > 1 ? WebUtility.UrlDecode(split[1]) : "";
                    }
                }
                var put = context.Request.HttpMethod == "PUT";
                if (parts is ["management", .., var what]) {
                    body = Envelope(Management(what));
                } else if (parts is ["api", "v1", "camera", var number, "imagearray"] && !put) {
                    body = ImageBytes(DrawFrame(Camera_(number)));
                    type = "application/imagebytes";
                } else if (parts is ["api", "v1", "camera", var camera, var property]) {
                    var it = Camera_(camera);
                    lock (gate) {
                        body = Envelope(put ? PutCamera(cameras[it], property, form) : GetCamera(it, property));
                    }
                } else if (parts is ["api", "v1", "telescope", "0", var mountProperty]) {
                    lock (gate) {
                        body = Envelope(put ? PutMount(mountProperty, form) : GetMount(mountProperty));
                    }
                } else {
                    throw new AlpacaError(NotImplemented, path);
                }
            } catch (AlpacaError e) {
                type = "application/json";
                body = JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string, object?> {
                    ["Value"] = null, ["ErrorNumber"] = e.Number, ["ErrorMessage"] = e.Message, ["ClientTransactionID"] = 0, ["ServerTransactionID"] = 0,
                });
            }
            context.Response.ContentType = type;
            context.Response.ContentLength64 = body.Length;
            await context.Response.OutputStream.WriteAsync(body).ConfigureAwait(false);
            context.Response.Close();
        }

        private static int Camera_(string number) => number switch {
            "0" => GuideCamera,
            "1" => MainCamera,
            _ => throw new AlpacaError(NotConnected, $"no camera {number}"),
        };

        private static byte[] Envelope(object? value) => JsonSerializer.SerializeToUtf8Bytes(new Dictionary<string, object?> {
            ["Value"] = value, ["ErrorNumber"] = 0, ["ErrorMessage"] = "", ["ClientTransactionID"] = 0, ["ServerTransactionID"] = 0,
        });

        private static object Management(string what) => what switch {
            "apiversions" => new[] { 1 },
            "description" => new { ServerName = "Simulated gear", Manufacturer = "OpenAstro", ManufacturerVersion = "1", Location = "" },
            "configureddevices" => new[] {
                new { DeviceName = "Simulated guide camera", DeviceType = "Camera", DeviceNumber = 0, UniqueID = "sim-guide-camera" },
                new { DeviceName = "Simulated main camera", DeviceType = "Camera", DeviceNumber = 1, UniqueID = "sim-main-camera" },
                new { DeviceName = "Simulated mount", DeviceType = "Telescope", DeviceNumber = 0, UniqueID = "sim-mount" },
            },
            _ => throw new AlpacaError(NotImplemented, what),
        };

        // Caller holds gate.
        private object GetCamera(int number, string property) {
            var camera = cameras[number];
            if (property == "connected") {
                return camera.Connected;
            }
            if (camera.Unplugged) {
                throw new AlpacaError(NotConnected, "camera removed from USB");
            }
            var current = camera.Exposures.LastOrDefault();
            if (current is not null) {
                Finish(current);
            }
            return property switch {
                "name" => number == GuideCamera ? "Simulated guide camera" : "Simulated main camera",
                "description" or "driverinfo" or "sensorname" => "Simulated camera",
                "driverversion" => "1.0",
                "interfaceversion" => 3,
                "supportedactions" => Array.Empty<string>(),
                "camerastate" => current is { Ended: null, Aborted: false } ? 2 : 0,
                "imageready" => current is { Complete: true },
                "percentcompleted" => current is null || current.Complete ? 100 : 50,
                "cameraxsize" or "numx" => Width,
                "cameraysize" or "numy" => Height,
                "startx" or "starty" => 0,
                "binx" or "biny" or "maxbinx" or "maxbiny" => 1,
                "pixelsizex" or "pixelsizey" => GuidePixelMicrons,
                "sensortype" or "bayeroffsetx" or "bayeroffsety" or "readoutmode" => 0,
                "readoutmodes" => new[] { "Normal" },
                "maxadu" => 65535,
                "gain" => camera.Gain,
                "gainmin" => 0,
                "gainmax" => 100,
                "electronsperadu" => 1.0,
                "fullwellcapacity" => 65535.0,
                "exposuremin" => 0.001,
                "exposuremax" => 3600.0,
                "exposureresolution" => 0.001,
                "ccdtemperature" => 10.0,
                "canabortexposure" or "canstopexposure" => true,
                "hasshutter" or "canpulseguide" or "cangetcoolerpower" or "cansetccdtemperature" or "canfastreadout"
                    or "canasymmetricbin" or "ispulseguiding" or "cooleron" => false,
                _ => throw new AlpacaError(NotImplemented, property),
            };
        }

        // Caller holds gate.
        private object? PutCamera(Camera camera, string property, Dictionary<string, string> form) {
            if (camera.Unplugged) {
                throw new AlpacaError(NotConnected, "camera removed from USB");
            }
            switch (property) {
                case "connected":
                    camera.Connected = IsTrue(form["Connected"]);
                    return null;
                case "startexposure":
                    camera.Exposures.Add(new SimulatedExposure(clock.Elapsed, Number(form["Duration"]), IsTrue(form.GetValueOrDefault("Light", "true"))));
                    return null;
                case "abortexposure" or "stopexposure":
                    if (camera.Exposures.LastOrDefault() is { } current) {
                        Finish(current);
                        current.Aborted |= current.Ended is null;
                    }
                    return null;
                case "gain":
                    camera.Gain = (int)Number(form["Gain"]);
                    return null;
                case "binx" or "biny" or "numx" or "numy" or "startx" or "starty" or "readoutmode":
                    return null;
                default:
                    throw new AlpacaError(NotImplemented, property);
            }
        }

        // Caller holds gate.
        private object GetMount(string property) => property switch {
            "connected" => mountConnected,
            "name" or "description" or "driverinfo" => "Simulated mount",
            "driverversion" => "1.0",
            "interfaceversion" => 3,
            "supportedactions" => Array.Empty<string>(),
            "canpulseguide" or "canslew" or "canslewasync" or "cansettracking" or "tracking" => true,
            "ispulseguiding" or "slewing" or "atpark" or "athome" => false,
            "guideraterightascension" or "guideratedeclination" => SiderealRateDegPerSec,
            "rightascension" => 6.0,
            "declination" => 0.0,
            "siderealtime" => (5.0 + clock.Elapsed.TotalHours) % 24,
            "sitelatitude" => 45.0,
            "sitelongitude" => 0.0,
            "siteelevation" => 0.0,
            "sideofpier" => 1,
            "equatorialsystem" => 1,
            _ => throw new AlpacaError(NotImplemented, property),
        };

        // Caller holds gate.
        private object? PutMount(string property, Dictionary<string, string> form) {
            switch (property) {
                case "connected":
                    mountConnected = IsTrue(form["Connected"]);
                    return null;
                case "pulseguide":
                    var px = Number(form["Duration"]) / 1000 * SiderealRateDegPerSec * 3600 / ArcsecPerPixel;
                    Interlocked.Increment(ref pulses);
                    // Alpaca's GuideDirections: north, south, east, west.
                    switch ((int)Number(form["Direction"])) {
                        case 0: pulsedDec += px; break;
                        case 1: pulsedDec -= px; break;
                        case 2: pulsedRa -= px; break;
                        case 3: pulsedRa += px; break;
                        default: throw new AlpacaError(0x401, "Direction");
                    }
                    return null;
                default:
                    throw new AlpacaError(NotImplemented, property);
            }
        }

        private static bool IsTrue(string value) => value.Equals("true", StringComparison.OrdinalIgnoreCase);

        private static double Number(string value) => double.Parse(value, NumberStyles.Float, CultureInfo.InvariantCulture);

        // The frame as Alpaca sends it: x-major.
        [SuppressMessage("Security", "CA5394:Do not use insecure randomness", Justification = "Simulated camera noise.")]
        private ushort[] DrawFrame(int number) {
            double dx, dy;
            bool light;
            lock (gate) {
                if (cameras[number].Unplugged) {
                    throw new AlpacaError(NotConnected, "camera removed from USB");
                }
                light = cameras[number].Exposures.LastOrDefault()?.Light != false && !(Capped && number == GuideCamera);
                dx = pulsedRa + RaDriftPxPerSec * clock.Elapsed.TotalSeconds;
                dy = pulsedDec + DecDriftPxPerSec * clock.Elapsed.TotalSeconds;
            }
            // The same noise from another place in it, so that no two frames are alike.
            var frame = new ushort[Width * Height];
            var from = Random.Shared.Next(frame.Length);
            sky.AsSpan(from).CopyTo(frame);
            sky.AsSpan(0, from).CopyTo(frame.AsSpan(frame.Length - from));
            foreach (var (starX, starY, peak) in light ? Stars : []) {
                var (cx, cy) = (starX + dx, starY + dy);
                for (var x = Math.Max(0, (int)cx - 12); x < Math.Min(Width, (int)cx + 13); x++) {
                    for (var y = Math.Max(0, (int)cy - 12); y < Math.Min(Height, (int)cy + 13); y++) {
                        var square = (x - cx) * (x - cx) + (y - cy) * (y - cy);
                        ref var pixel = ref frame[x * Height + y];
                        pixel = (ushort)Math.Min(65535, pixel + peak * Math.Exp(-square / 8));
                    }
                }
            }
            return frame;
        }

        // 800 ADU with a noise of about 15.
        [SuppressMessage("Security", "CA5394:Do not use insecure randomness", Justification = "Simulated camera noise.")]
        private static ushort[] Noise() {
            var random = new Random(1134);
            var noise = new ushort[Width * Height];
            for (var i = 0; i < noise.Length; i++) {
                var sum = 0.0;
                for (var n = 0; n < 12; n++) {
                    sum += random.NextDouble();
                }
                noise[i] = (ushort)(800 + 15 * (sum - 6));
            }
            return noise;
        }

        // ASCOM ImageBytes: eleven 32-bit header fields, then the pixels as UInt16.
        private static byte[] ImageBytes(ushort[] frame) {
            const int header = 44;
            var bytes = new byte[header + frame.Length * 2];
            int[] fields = [1, 0, 0, 0, header, 2, 8, 2, Width, Height, 0];
            for (var i = 0; i < fields.Length; i++) {
                BinaryPrimitives.WriteInt32LittleEndian(bytes.AsSpan(i * 4), fields[i]);
            }
            Buffer.BlockCopy(frame, 0, bytes, header, frame.Length * 2);
            return bytes;
        }

        public void Dispose() {
            closing.Cancel();
            LoopbackListener.Close(listener);
            loop.Wait(TimeSpan.FromSeconds(10));
            closing.Dispose();
        }

        [SuppressMessage("Design", "CA1032:Implement standard exception constructors", Justification = "Never leaves this class.")]
        [SuppressMessage("Design", "CA1064:Exceptions should be public", Justification = "Never leaves this class.")]
        private sealed class AlpacaError(int number, string message) : Exception(message) {
            public int Number { get; } = number;
        }
    }
}
