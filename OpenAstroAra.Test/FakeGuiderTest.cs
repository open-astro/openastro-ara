#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using NUnit.Framework;
using OpenAstroAra.TestHarness.Guider;
using OpenAstroAra.TestHarness.Net;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// Protocol-level coverage for the bench's <see cref="FakeGuider"/> — drives it with
    /// a raw TCP client exactly as the real PHD2 client does (line-framed JSON, event
    /// stream + per-id RPC responses), so the bench-3 scenarios can rely on the wire
    /// contract.
    /// </summary>
    [TestFixture]
    [Category("IO")] // #1265 — real disk, loopback HTTP or a simulator: not part of the quick unit run
    [Category("bench")] // §42.2 virtual-observatory bench — selected by bench/ (TestCategory=bench)
    public class FakeGuiderTest {

        // Each wait ends as soon as the message or the connection is there; only a real failure lasts this long.
        private static readonly TimeSpan Limit = TimeSpan.FromSeconds(30);

        [Test]
        public async Task On_connect_it_greets_with_Version_then_AppState() {
            await using var guider = FakeGuider.Start();
            using var client = await ConnectAsync(guider.Port).ConfigureAwait(false);

            var first = await client.ReadEventAsync().ConfigureAwait(false);
            var second = await client.ReadEventAsync().ConfigureAwait(false);

            Assert.That((string?)first["Event"], Is.EqualTo("Version"));
            Assert.That((string?)second["Event"], Is.EqualTo("AppState"));
            Assert.That((string?)second["State"], Is.EqualTo("Stopped"));
        }

        [Test]
        public async Task A_FakeGuider_that_comes_up_later_listens_on_the_port_that_was_held_for_it() {
            using var port = new HeldPort();
            var refused = await Assert.ThrowsAsync<SocketException>(() => ConnectAsync(port.Port), "nothing listens yet");
            Assert.That(refused!.SocketErrorCode, Is.EqualTo(SocketError.ConnectionRefused));

            await using var guider = FakeGuider.Start(port);

            Assert.That(guider.Port, Is.EqualTo(port.Port));
            using var client = await ConnectAsync(port.Port).ConfigureAwait(false);
            Assert.That((string?)(await client.ReadEventAsync().ConfigureAwait(false))["Event"], Is.EqualTo("Version"));
        }

        [Test]
        public void A_TestHarness_LoopbackListener_that_was_stopped_first_does_not_bind_its_port_again_to_close() {
            var (listener, port) = LoopbackListener.Bind();
            listener.Stop();
            using var stranger = new TcpListener(IPAddress.Loopback, port);
            stranger.Start(); // the port is somebody else's by now

            Assert.DoesNotThrow(() => LoopbackListener.Close(listener));
        }

        [Test]
        public async Task A_TestHarness_LoopbackListener_accept_that_the_listener_never_ends_is_over_when_the_fake_closes() {
            var (listener, _) = LoopbackListener.Bind();
            using var closing = new CancellationTokenSource(TimeSpan.FromMilliseconds(50));

            // Nobody dials and the listener stays open: only the token can end the accept.
            var context = await LoopbackListener.AcceptAsync(listener, closing.Token).WaitAsync(TimeSpan.FromSeconds(30)).ConfigureAwait(false);

            Assert.That(context, Is.Null);
            LoopbackListener.Close(listener);
        }

        // An open connection on a port keeps the system from giving it to anybody who asks for a free one.
        private static bool IsHeld(int port) => IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpConnections()
            .Any(c => c is { State: TcpState.Established } && c.LocalEndPoint.Port == port);

        [Test]
        public async Task A_FakeGuider_that_goes_away_ends_its_connections_and_keeps_its_port_until_it_is_disposed() {
            await using var guider = FakeGuider.Start();
            using var client = await ConnectAsync(guider.Port).ConfigureAwait(false);
            await client.ReadEventAsync().ConfigureAwait(false);

            await guider.GoAwayAsync().ConfigureAwait(false);

            Assert.That(guider.ConnectionCount, Is.Zero);
            var refused = await Assert.ThrowsAsync<SocketException>(() => ConnectAsync(guider.Port));
            Assert.That(refused!.SocketErrorCode, Is.EqualTo(SocketError.ConnectionRefused));
            Assert.That(IsHeld(guider.Port), Is.True);
        }

        [Test]
        public async Task An_rpc_request_gets_a_response_with_the_matching_id() {
            await using var guider = FakeGuider.Start();
            using var client = await ConnectAsync(guider.Port).ConfigureAwait(false);

            await client.SendAsync("""{"method":"get_connected","id":"7"}""").ConfigureAwait(false);
            var response = await client.ReadResponseAsync("7").ConfigureAwait(false);

            Assert.That((string?)response["id"], Is.EqualTo("7"));
            Assert.That((int?)response["result"], Is.EqualTo(0), "an un-overridden method defaults to result:0");
            Assert.That(guider.ReceivedMethods, Does.Contain("get_connected"));
        }

        [Test]
        public async Task OnRpc_override_supplies_the_result_value() {
            await using var guider = FakeGuider.Start();
            guider.OnRpc("get_pixel_scale", JsonValue.Create(1.5));
            using var client = await ConnectAsync(guider.Port).ConfigureAwait(false);

            await client.SendAsync("""{"method":"get_pixel_scale","id":"3"}""").ConfigureAwait(false);
            var response = await client.ReadResponseAsync("3").ConfigureAwait(false);

            Assert.That((double?)response["result"], Is.EqualTo(1.5));
        }

        [Test]
        public async Task A_factory_override_can_read_the_request_params() {
            await using var guider = FakeGuider.Start();
            // Echo back whatever connected flag was set, like a real set_connected→get_connected pair.
            guider.OnRpc("set_connected", req => {
                var p = req["params"]?.AsArray();
                return JsonValue.Create(p is { Count: > 0 } ? (bool?)p[0] : false);
            });
            using var client = await ConnectAsync(guider.Port).ConfigureAwait(false);

            await client.SendAsync("""{"method":"set_connected","params":[true],"id":"9"}""").ConfigureAwait(false);
            var response = await client.ReadResponseAsync("9").ConfigureAwait(false);

            Assert.That((bool?)response["result"], Is.True);
        }

        [Test]
        public async Task A_throwing_factory_returns_a_jsonrpc_error_not_a_dropped_connection() {
            await using var guider = FakeGuider.Start();
            guider.OnRpc("get_pixel_scale", _ => throw new InvalidOperationException("boom"));
            using var client = await ConnectAsync(guider.Port).ConfigureAwait(false);

            await client.SendAsync("""{"method":"get_pixel_scale","id":"4"}""").ConfigureAwait(false);
            var response = await client.ReadResponseAsync("4").ConfigureAwait(false);

            Assert.That(response["error"], Is.Not.Null, "a factory exception must come back as an RPC error");
            Assert.That((string?)response["error"]!["message"], Is.EqualTo("boom"));
        }

        [Test]
        public async Task BroadcastAsync_pushes_an_event_to_a_connected_client() {
            await using var guider = FakeGuider.Start();
            using var client = await ConnectAsync(guider.Port).ConfigureAwait(false);
            // Drain the greeting first.
            await client.ReadEventAsync().ConfigureAwait(false);
            await client.ReadEventAsync().ConfigureAwait(false);

            await guider.BroadcastAsync(PhdEvents.StarLost()).ConfigureAwait(false);
            var evt = await client.ReadEventAsync().ConfigureAwait(false);

            Assert.That((string?)evt["Event"], Is.EqualTo("StarLost"));
        }

        [Test]
        public async Task SetOnConnectEvents_replaces_the_greeting() {
            await using var guider = FakeGuider.Start();
            guider.SetOnConnectEvents(PhdEvents.Version(), PhdEvents.AppState("Guiding"));
            using var client = await ConnectAsync(guider.Port).ConfigureAwait(false);

            await client.ReadEventAsync().ConfigureAwait(false); // Version
            var state = await client.ReadEventAsync().ConfigureAwait(false);

            Assert.That((string?)state["State"], Is.EqualTo("Guiding"));
        }

        [Test]
        public async Task Two_clients_each_get_the_greeting_and_a_broadcast() {
            await using var guider = FakeGuider.Start();
            using var a = await ConnectAsync(guider.Port).ConfigureAwait(false);
            using var b = await ConnectAsync(guider.Port).ConfigureAwait(false);
            foreach (var c in new[] { a, b }) {
                await c.ReadEventAsync().ConfigureAwait(false);
                await c.ReadEventAsync().ConfigureAwait(false);
            }

            await guider.BroadcastAsync(PhdEvents.SettleDone()).ConfigureAwait(false);

            Assert.That((string?)(await a.ReadEventAsync().ConfigureAwait(false))["Event"], Is.EqualTo("SettleDone"));
            Assert.That((string?)(await b.ReadEventAsync().ConfigureAwait(false))["Event"], Is.EqualTo("SettleDone"));
        }

        [Test]
        public async Task BroadcastAsync_does_not_throw_when_a_connection_has_just_closed() {
            await using var guider = FakeGuider.Start();
            using var client = await ConnectAsync(guider.Port).ConfigureAwait(false);
            await client.ReadEventAsync().ConfigureAwait(false);
            await client.ReadEventAsync().ConfigureAwait(false);
            // Deterministically wait until the server has registered the connection, so
            // we know we're exercising the broadcast-to-a-live-then-closed path.
            await WaitForConnectionsAsync(guider, 1).ConfigureAwait(false);

            // Drop the client; the server-side connection is still in _connections until
            // its read faults. A broadcast must tolerate the closing connection (the
            // write fails silently) rather than throwing out of BroadcastAsync. The
            // explicit Dispose triggers the close now; the `using` (idempotent) covers
            // the remaining paths for the analyzer.
            client.Dispose();

            await Assert.DoesNotThrowAsync(() => guider.BroadcastAsync(PhdEvents.StarLost()));
        }

        private static readonly string[] HeardInOrder = { """guide {"recalibrate":true}""", "reply to guide", "flip_calibration " };

        [Test]
        public async Task OnAnyRequest_tells_a_listener_of_every_request_in_order_before_its_reply_is_worked_out() {
            await using var guider = FakeGuider.Start();
            var heard = new List<string>();
            guider.OnAnyRequest(request => {
                lock (heard) {
                    heard.Add($"{(string?)request["method"]} {request["params"]?.ToJsonString()}");
                }
            });
            guider.OnAnyRequest(_ => throw new InvalidOperationException("a faulty listener"));
            guider.OnRpc("guide", _ => {
                lock (heard) {
                    heard.Add("reply to guide");
                }
                return JsonValue.Create(0);
            });
            using var client = await ConnectAsync(guider.Port).ConfigureAwait(false);

            await client.SendAsync("""{"method":"guide","params":{"recalibrate":true},"id":"1"}""").ConfigureAwait(false);
            var first = await client.ReadResponseAsync("1").ConfigureAwait(false);
            // A method with no scripted reply is heard too.
            await client.SendAsync("""{"method":"flip_calibration","id":"2"}""").ConfigureAwait(false);
            var second = await client.ReadResponseAsync("2").ConfigureAwait(false);

            Assert.That((int?)first["result"], Is.EqualTo(0), "a throwing listener does not cost the client its reply");
            Assert.That((int?)second["result"], Is.EqualTo(0));
            lock (heard) {
                Assert.That(heard, Is.EqualTo(HeardInOrder));
            }
        }

        private static async Task WaitForConnectionsAsync(FakeGuider guider, int expected) {
            using var cts = new CancellationTokenSource(Limit);
            while (guider.ConnectionCount != expected) {
                cts.Token.ThrowIfCancellationRequested();
                await Task.Delay(10, cts.Token).ConfigureAwait(false);
            }
        }

        private static async Task<TestClient> ConnectAsync(int port) {
            var tcp = new TcpClient();
            await tcp.ConnectAsync(IPAddress.Loopback, port).ConfigureAwait(false);
            return new TestClient(tcp);
        }

        /// <summary>A minimal PHD2-style line client: writes requests, reads framed JSON messages.</summary>
        private sealed class TestClient : IDisposable {
            private readonly TcpClient _tcp;
            private readonly StreamReader _reader;
            private readonly NetworkStream _stream;

            public TestClient(TcpClient tcp) {
                _tcp = tcp;
                _stream = tcp.GetStream();
                _reader = new StreamReader(_stream, Encoding.ASCII);
            }

            public async Task SendAsync(string json) {
                var bytes = Encoding.ASCII.GetBytes(json + Environment.NewLine);
                await _stream.WriteAsync(bytes).ConfigureAwait(false);
                await _stream.FlushAsync().ConfigureAwait(false);
            }

            /// <summary>Reads the next framed JSON message (event or response).</summary>
            public async Task<JsonObject> ReadEventAsync() {
                using var cts = new CancellationTokenSource(Limit);
                var line = await _reader.ReadLineAsync(cts.Token).ConfigureAwait(false)
                    ?? throw new InvalidOperationException("connection closed before a message arrived");
                return (JsonObject)JsonNode.Parse(line)!;
            }

            /// <summary>Reads messages until one carries the given RPC id, skipping interleaved events.</summary>
            public async Task<JsonObject> ReadResponseAsync(string id) {
                using var cts = new CancellationTokenSource(Limit);
                string? line;
                while ((line = await _reader.ReadLineAsync(cts.Token).ConfigureAwait(false)) is not null) {
                    var obj = (JsonObject)JsonNode.Parse(line)!;
                    if ((string?)obj["id"] == id) {
                        return obj;
                    }
                }
                throw new InvalidOperationException($"no response with id={id}");
            }

            public void Dispose() {
                _reader.Dispose();
                _stream.Dispose();
                _tcp.Dispose();
            }
        }
    }
}
