#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Makaretu.Dns;
using NUnit.Framework;
using OpenAstroAra.Server.Services;
using System.Linq;
using System.Net;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>Rig night 2026-12-15: after a boot the rig was <c>openastro-2.local</c>. Avahi claims the
    /// name of each of its addresses (the reverse record) together with the host name, so an answer from Ara
    /// for the same address cost the rig its name. Ara answers for its service only.</summary>
    [TestFixture]
    public class MdnsAdvertiserTest {

        private static readonly IPAddress[] Addresses = [
            IPAddress.Parse("192.168.1.50"), IPAddress.Parse("172.24.1.1"), IPAddress.Parse("fe80::5054:ff:fe12:3456"),
        ];

        private static async Task<Message> Ask(string name, DnsType type) {
            using var mdns = new MulticastService(); // never started: no socket is bound
            using var discovery = new ServiceDiscovery(mdns);
            MdnsAdvertiser.AdvertiseService(discovery,
                new ServiceProfile("openastro", "_openastroara._tcp", 5555, Addresses));
            var query = new Message { QR = false };
            query.Questions.Add(new Question { Name = name, Type = type });
            return await discovery.NameServer.ResolveAsync(query);
        }

        // Avahi asks for ANY record of the name when it claims it.
        [Test]
        public async Task An_address_of_the_rig_is_not_answered_for(
                [Values("50.1.168.192.in-addr.arpa", "1.1.24.172.in-addr.arpa",
                    "6.5.4.3.2.1.e.f.f.f.0.0.4.5.0.5.0.0.0.0.0.0.0.0.0.0.0.0.0.8.e.f.ip6.arpa")] string name,
                [Values(DnsType.ANY, DnsType.PTR)] DnsType type) {
            var answer = await Ask(name, type);
            Assert.That(answer.Answers, Is.Empty, string.Join('\n', answer.Answers));
        }

        [Test]
        public async Task The_service_is_still_found_with_its_port_and_addresses() {
            var answer = await Ask("_openastroara._tcp.local", DnsType.PTR);
            Assert.That(answer.Answers.OfType<PTRRecord>().Single().DomainName.ToString(),
                Is.EqualTo("openastro._openastroara._tcp.local"));
            Assert.That(answer.AdditionalRecords.OfType<SRVRecord>().Single().Port, Is.EqualTo(5555));
            Assert.That(answer.AdditionalRecords.OfType<AddressRecord>().Select(a => a.Address),
                Is.EquivalentTo(Addresses));
        }
    }
}
