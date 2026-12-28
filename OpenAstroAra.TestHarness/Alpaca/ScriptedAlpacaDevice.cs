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
using System.Collections.Concurrent;
using System.Diagnostics.CodeAnalysis;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.TestHarness.Alpaca;

/// <summary>
/// A minimal loopback Alpaca device whose per-property GET answers are scripted: the responder
/// receives the lower-cased request path (e.g. <c>/api/v1/telescope/0/tracking</c>) and returns
/// the JSON literal to put in the Alpaca envelope's <c>Value</c> (e.g. <c>"true"</c>,
/// <c>"false"</c>, <c>"3.5"</c>), or null for the default <c>true</c>. A value of the form
/// <c>"!error:&lt;message&gt;"</c> answers an Alpaca DRIVER error envelope instead (ErrorNumber
/// 0x500, the message verbatim), which the client raises as a DriverException — how a bridge
/// reports a latched mount fault (#1193). Every PUT answers success unless a <c>putResponder</c>
/// scripts that path (same contract: a JSON literal for <c>Value</c>, or the error forms above),
/// which is how a test makes a command — not just a read — fail at the device.
/// <see cref="StartWithPutBodies"/> hands the PUT script the form body too, for a stateful device
/// whose reads follow what it was told (a mount that goes where its GoTo says).
/// Swap the responder at runtime (<see cref="Respond"/>) to script a state change mid-test —
/// e.g. a mount silently dropping <c>Tracking</c>. Type-mismatched reads (a bool where the
/// client expects an int) throw client-side and fall back to that field's default, exactly like
/// the fixed-value stub the §42.3 disconnect E2E uses.
/// </summary>
public sealed class ScriptedAlpacaDevice : IAsyncDisposable {

    /// <summary>Script-value prefix that turns the answer into a driver error envelope.</summary>
    public const string ErrorPrefix = "!error:";
    /// <summary>Script-value prefix for ASCOM's not-implemented error (0x400): how a driver
    /// declines an optional property for good (the client raises NotImplementedException).</summary>
    public const string NotImplementedPrefix = "!notimpl:";

    /// <summary>Script-value prefix for an error with a chosen ASCOM number (<c>!errno:1035:msg</c>).</summary>
    public const string ErrorNumberPrefix = "!errno:";

    /// <summary>The script value for a driver error carrying <paramref name="message"/>.</summary>
    public static string Error(string message) => ErrorPrefix + message;

    /// <summary>The script value for an error envelope with ASCOM error number <paramref name="errorNumber"/>
    /// (e.g. 0x40B InvalidOperation).</summary>
    public static string Error(int errorNumber, string message) =>
        $"{ErrorNumberPrefix}{errorNumber.ToString(System.Globalization.CultureInfo.InvariantCulture)}:{message}";

    /// <summary>The script value for a not-implemented answer carrying <paramref name="message"/>.</summary>
    public static string NotImplemented(string message) => NotImplementedPrefix + message;

    /// <summary>Every GET path answered, in order (lower-cased, like the responder sees it).</summary>
    public ConcurrentQueue<string> Gets { get; } = new();

    private readonly HttpListener _listener;
    private readonly CancellationTokenSource _cts = new();
    private readonly Task _loop;
    private volatile Func<string, string?>? _responder;
    private volatile Func<string, string, string?>? _queryResponder;
    private readonly Func<string, string?>? _putResponder;
    private readonly Func<string, string, string?>? _putBodyResponder;
    // A script that holds its answer back blocks its thread. Several at once would hold the thread pool's few threads on a
    // small machine, and the client under test, which needs the same pool, would wait seconds for one.
    private readonly bool _ownThreads;

    /// <summary>Every PUT the device received, as (lower-cased path, form body) — for tests that
    /// assert a write reached the device (the scripted GETs never reflect a write).</summary>
    public ConcurrentQueue<(string Path, string Body)> Puts { get; } = new();

    private ScriptedAlpacaDevice(HttpListener listener, int port, Func<string, string?>? responder, Func<string, string?>? putResponder,
            Func<string, string, string?>? putBodyResponder = null, int atOnce = 1) {
        BaseUri = new Uri($"http://127.0.0.1:{port}/");
        _listener = listener;
        _responder = responder;
        _putResponder = putResponder;
        _putBodyResponder = putBodyResponder;
        _ownThreads = atOnce > 1;
        _loop = Task.WhenAll(Enumerable.Range(0, atOnce).Select(_ => Task.Run(LoopAsync)));
    }

    public Uri BaseUri { get; }

    private volatile string _doing = "not started";

    /// <summary>What the device does now, for a failure message: it waits for a request, it answers one, or its loop has
    /// ended.</summary>
    public string Doing => _loop.IsCompleted ? $"ended ({_loop.Status}, {_loop.Exception?.GetBaseException().ToString() ?? "no error"}) after: {_doing}" : _doing;

    /// <param name="atOnce">How many requests it answers side by side; 1: a slow answer holds up the next.</param>
    public static ScriptedAlpacaDevice Start(Func<string, string?>? responder = null, Func<string, string?>? putResponder = null, int atOnce = 1) {
        var (listener, port) = LoopbackListener.Bind();
        return new ScriptedAlpacaDevice(listener, port, responder, putResponder, atOnce: atOnce);
    }

    /// <summary>A device whose PUT script sees the form body: <paramref name="putResponder"/> gets the
    /// lower-cased path and the body as sent (<c>Tracking=False&amp;ClientID=1…</c>), after the PUT is in
    /// <see cref="Puts"/>, and answers like every other script (null = success). Requests are served one
    /// at a time (unless <paramref name="atOnce"/> says otherwise), so state it changes is seen by the next GET. A PUT whose body could not be read (the
    /// client aborted mid-send) skips this script: the device's state is left as it was, yet the PUT is
    /// still answered as a success.</summary>
    /// <param name="atOnce">How many requests it answers side by side; 1: one at a time.</param>
    public static ScriptedAlpacaDevice StartWithPutBodies(Func<string, string?>? responder, Func<string, string, string?> putResponder, int atOnce = 1) {
        ArgumentNullException.ThrowIfNull(putResponder);
        var (listener, port) = LoopbackListener.Bind();
        return new ScriptedAlpacaDevice(listener, port, responder, putResponder: null, putResponder, atOnce);
    }

    /// <summary>Replace the responder (thread-safe) — subsequent GETs answer with the new script.</summary>
    public void Respond(Func<string, string?> responder) => _responder = responder;

    /// <summary>A responder that also sees the lower-cased query string (<c>axis=1</c>): consulted
    /// first; a null answer falls through to <see cref="Respond"/>'s path-only script (#1230).</summary>
    public void RespondWithQuery(Func<string, string, string?> responder) => _queryResponder = responder;

    [SuppressMessage("Globalization", "CA1308:Normalize strings to uppercase",
        Justification = "Not a round-trip normalization: Alpaca URL paths are lower-case on the wire, and the responder contract documents receiving the lower-cased path — upper-casing would fight the ecosystem's own convention.")]
    [SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Test-harness serve loop: a client aborting mid-PUT must never fault the loop and silently stop the scripted device for the rest of the test.")]
    private async Task LoopAsync() {
        while (!_cts.IsCancellationRequested) {
            _doing = "waiting for a request after " + _doing.Replace("waiting for a request after ", "", StringComparison.Ordinal);
            if (await LoopbackListener.AcceptAsync(_listener, _cts.Token).ConfigureAwait(false) is not { } ctx) {
                return;
            }
            _doing = ctx.Request.HttpMethod + " " + ctx.Request.Url?.AbsolutePath;
            var value = "true";
            if (ctx.Request.HttpMethod == "GET") {
                var getPath = ctx.Request.Url?.AbsolutePath.ToLowerInvariant() ?? "";
                Gets.Enqueue(getPath);
                var query = ctx.Request.Url?.Query.TrimStart('?').ToLowerInvariant() ?? "";
                string? Script() => _queryResponder?.Invoke(getPath, query) ?? _responder?.Invoke(getPath);
                var scripted = _ownThreads
                    ? await Task.Factory.StartNew(Script, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default).ConfigureAwait(false)
                    : Script();
                if (scripted is not null) {
                    value = scripted;
                }
            } else if (ctx.Request.HttpMethod == "PUT") {
                var putPath = ctx.Request.Url?.AbsolutePath.ToLowerInvariant() ?? "";
                var scripted = _putResponder?.Invoke(putPath);
                if (scripted is not null) {
                    value = scripted;
                }
                string? putBody = null;
                try {
                    using var reader = new StreamReader(ctx.Request.InputStream, ctx.Request.ContentEncoding);
                    putBody = await reader.ReadToEndAsync().ConfigureAwait(false);
                    Puts.Enqueue((putPath, putBody));
                } catch (Exception) {
                    // client aborted mid-PUT (HttpListenerException, an IOException from a half-read
                    // body, ObjectDisposedException) — irrelevant to the test; the loop must keep
                    // serving, or the device silently stops answering for the rest of the test.
                }
                if (putBody is not null && _putBodyResponder?.Invoke(putPath, putBody) is { } scriptedWithBody) {
                    value = scriptedWithBody;
                }
            }
            var body = value.StartsWith(ErrorNumberPrefix, StringComparison.Ordinal)
                ? ErrorEnvelope(value[ErrorNumberPrefix.Length..])
                : value.StartsWith(ErrorPrefix, StringComparison.Ordinal)
                ? Encoding.UTF8.GetBytes(
                    $$"""{"Value":null,"ClientTransactionID":0,"ServerTransactionID":0,"ErrorNumber":1280,"ErrorMessage":{{JsonSerializer.Serialize(value[ErrorPrefix.Length..])}}}""")
                : value.StartsWith(NotImplementedPrefix, StringComparison.Ordinal)
                ? Encoding.UTF8.GetBytes(
                    $$"""{"Value":null,"ClientTransactionID":0,"ServerTransactionID":0,"ErrorNumber":1024,"ErrorMessage":{{JsonSerializer.Serialize(value[NotImplementedPrefix.Length..])}}}""")
                : Encoding.UTF8.GetBytes(
                    $$"""{"Value":{{value}},"ClientTransactionID":0,"ServerTransactionID":0,"ErrorNumber":0,"ErrorMessage":""}""");
            try {
                ctx.Response.ContentType = "application/json";
                ctx.Response.ContentLength64 = body.Length;
                await ctx.Response.OutputStream.WriteAsync(body).ConfigureAwait(false);
                ctx.Response.Close();
            } catch (HttpListenerException) {
                // client went away mid-write — irrelevant to the test
            } catch (ObjectDisposedException) {
                // listener torn down mid-write — irrelevant to the test
            } catch (InvalidOperationException) when (_cts.IsCancellationRequested) {
                // listener closed under a pending response (Linux's managed listener marks it
                // submitted): teardown, not a device answer. Escaping here ended the loop and
                // failed the test at DisposeAsync (CI, A_rotator_disconnect_mid_settle…, #1269).
            }
        }
    }

    // "<number>:<message>" → an Alpaca error envelope with that ErrorNumber.
    private static byte[] ErrorEnvelope(string numberAndMessage) {
        var colon = numberAndMessage.IndexOf(':', StringComparison.Ordinal);
        return Encoding.UTF8.GetBytes(
            $$"""{"Value":null,"ClientTransactionID":0,"ServerTransactionID":0,"ErrorNumber":{{numberAndMessage[..colon]}},"ErrorMessage":{{JsonSerializer.Serialize(numberAndMessage[(colon + 1)..])}}}""");
    }

    public async ValueTask DisposeAsync() {
        await _cts.CancelAsync().ConfigureAwait(false);
        LoopbackListener.Close(_listener);
        try {
            await _loop.ConfigureAwait(false);
        } catch (HttpListenerException) {
        } catch (ObjectDisposedException) {
        }
        _cts.Dispose();
    }
}
