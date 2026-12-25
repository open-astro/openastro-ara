#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using ASCOM.Common.DeviceInterfaces;
using Moq;
using NUnit.Framework;
using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>
    /// #1185 — the go-to to an altitude and azimuth that aims twilight sky flats. It was a stub that answered "did not move",
    /// so the flats were taken wherever the telescope pointed. Through the real Telescope service on the in-memory fake
    /// mount: it goes out as an ordinary GoTo, so the rules and limits of a Session's GoTo bind it.
    /// </summary>
    [TestFixture]
    public class TelescopeAltAzSlewTest {

        private const double Latitude = 40.0;

        private static IProfileStore Site(double lowestAltitudeDeg = 20) {
            var store = new Mock<IProfileStore>();
            store.Setup(p => p.GetSiteSettings()).Returns(new SiteSettingsDto("site", Latitude, 0, 0, "UTC", false, lowestAltitudeDeg, 4, 2.0, "astronomical"));
            store.Setup(p => p.GetCustomHorizon()).Returns(new CustomHorizonDto(Array.Empty<CustomHorizonPointDto>()));
            return store.Object;
        }

        private static TopocentricCoordinates At(double azimuth, double altitude, double latitude = Latitude) =>
            new(Angle.ByDegree(azimuth), Angle.ByDegree(altitude), Angle.ByDegree(latitude), Angle.ByDegree(0), 0);

        /// <summary>The conversion runs in the SOFA library, which a box with no C compiler does not have.</summary>
        internal static void RequireAstrometryNatives() {
            try {
                _ = At(azimuth: 90, altitude: 75).Transform(Epoch.JNOW);
            } catch (Exception ex) when (ex is DllNotFoundException or EntryPointNotFoundException or BadImageFormatException or TypeInitializationException) {
                Assert.Ignore("SOFA/NOVAS natives not present/loadable — install a C compiler (cc) and build again; dotnet build stages them.");
            }
        }

        [TestCase(EquatorialCoordinateType.Topocentric)]
        [TestCase(EquatorialCoordinateType.J2000)]
        public async Task The_mount_gets_the_RA_and_Dec_of_that_altitude_and_azimuth_now(EquatorialCoordinateType mountSystem) {
            RequireAstrometryNatives();
            using var rig = await FakeMountRig.ConnectAsync(Site(), configure: f => f.CoordinateSystem = mountSystem);

            var arrived = await ((ITelescopeMediator)rig.Service).SlewToTopocentricCoordinates(At(azimuth: 90, altitude: 75), MoveAsker.Session, CancellationToken.None);

            Assert.That(arrived, Is.True);
            Assert.That(rig.Fake.Slews, Is.EqualTo(1));
            var sent = new Coordinates(Angle.ByHours(rig.Fake.Ra), Angle.ByDegree(rig.Fake.Dec),
                mountSystem == EquatorialCoordinateType.J2000 ? Epoch.J2000 : Epoch.JNOW).Transform(Epoch.JNOW);
            var hourAngle = SiteAstrometry.LocalSiderealTimeDeg(DateTimeOffset.UtcNow, 0) - sent.RADegrees;
            Assert.Multiple(() => {
                Assert.That(SiteAstrometry.AltitudeFromHourAngleDeg(sent.Dec, Latitude, hourAngle), Is.EqualTo(75).Within(0.1));
                Assert.That(SiteAstrometry.AzimuthFromHourAngleDeg(sent.Dec, Latitude, hourAngle), Is.EqualTo(90).Within(0.3));
            });
        }

        [Test]
        public async Task An_altitude_under_the_horizon_limit_is_refused_and_nothing_moves() {
            RequireAstrometryNatives();
            using var rig = await FakeMountRig.ConnectAsync(Site(lowestAltitudeDeg: 20));

            await Assert.ThrowsAsync<TargetBelowHorizonException>(() =>
                ((ITelescopeMediator)rig.Service).SlewToTopocentricCoordinates(At(azimuth: 90, altitude: 10), MoveAsker.Session, CancellationToken.None));

            Assert.That(rig.Fake.Slews, Is.Zero, "nothing reached the mount");
        }

        [Test]
        public async Task With_no_site_there_is_no_place_to_point_at_and_nothing_moves() {
            using var rig = await FakeMountRig.ConnectAsync();

            var refused = await Assert.ThrowsAsync<SequenceEntityFailedException>(() =>
                ((ITelescopeMediator)rig.Service).SlewToTopocentricCoordinates(At(azimuth: 90, altitude: 75, latitude: 0), MoveAsker.Session, CancellationToken.None));

            Assert.That(refused!.Message, Does.Contain("location"));
            Assert.That(rig.Fake.Slews, Is.Zero, "the default 0°, 0° is not where the telescope stands");
        }

        [Test]
        public async Task Without_the_astronomy_library_nothing_moves_to_a_guessed_place() {
            using var rig = await FakeMountRig.ConnectAsync(Site());
            rig.Service.ToEquatorial = _ => throw new DllNotFoundException("SOFA");

            var refused = await Assert.ThrowsAsync<SequenceEntityFailedException>(() =>
                ((ITelescopeMediator)rig.Service).SlewToTopocentricCoordinates(At(azimuth: 90, altitude: 75), MoveAsker.Session, CancellationToken.None));

            Assert.That(refused!.Message, Does.Contain("astronomy library"));
            Assert.That(rig.Fake.Slews, Is.Zero);
        }
    }
}
