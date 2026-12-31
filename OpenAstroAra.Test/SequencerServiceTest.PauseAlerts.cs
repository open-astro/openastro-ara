#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using Moq;
using NUnit.Framework;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Concurrent;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Test {

    /// <summary>#2466 — what a run that waits for the person posts: the texts of the alert switches in the client say it.</summary>
    public partial class SequencerServiceTest {

        [TestCase("autofocus", true)]
        [TestCase("autofocus", false)]
        [TestCase("guiding", true)]
        [TestCase("guiding", false)]
        [TestCase("prompt", true)]
        public async Task A_run_that_waits_for_the_person_posts_only_the_unattended_shutdown_notice(string step, bool shutdownOn) {
            var posted = new ConcurrentQueue<NotificationDto>();
            var notifications = new Mock<INotificationService>();
            notifications.Setup(n => n.CreateAsync(It.IsAny<NotificationDto>(), It.IsAny<CancellationToken>()))
                .Callback<NotificationDto, CancellationToken>((n, _) => posted.Enqueue(n)).Returns(Task.CompletedTask);
            var profiles = new InMemoryProfileStore();
            profiles.PutSafetyPolicies(profiles.GetSafetyPolicies() with { UnattendedShutdownEnabled = shutdownOn });
            var focuser = new Mock<IFocuserRole>();
            focuser.Setup(f => f.GetReading()).Returns(new FocuserReading(true, null));
            var guider = new Mock<IGuiderRole>();
            guider.Setup(g => g.GetReading()).Returns(new GuiderReading(true));
            guider.Setup(g => g.StartGuidingAsync(It.IsAny<bool>(), It.IsAny<IProgress<ApplicationStatus>>(), It.IsAny<CancellationToken>()))
                .ThrowsAsync(new InvalidOperationException("no star found"));
            var autofocus = new Mock<IAutofocusExecutor>(); // its RunAutofocusAsync answers false
            var factory = HeadlessSequencerFactory.WithDefaults(focuser: focuser.Object, guider: guider.Object, autofocusExecutor: autofocus.Object);
            var id = Guid.NewGuid();
            SequencerService? svc = null;
            using var shutdown = new UnattendedShutdownService(profiles, () => svc, notifications: notifications.Object);
            ISequenceItem item = step switch {
                "autofocus" => new RunAutofocus(autofocus.Object),
                "guiding" => new StartGuiding(guider.Object),
                _ => new WaitForUser { Text = "Swap the filter" },
            };
            var body = BuildBody(c => {
                c.Items.Add(item);
                c.Items.Add(new WaitForTimeSpan { Time = 3600 });
            }, factory);
            svc = BuildService(id, body, factory: factory, unattendedShutdown: shutdown, profileStore: profiles, notifications: notifications.Object);

            await svc.StartAsync(id, StartReq, null, CancellationToken.None);
            await WaitForStateAsync(svc, id, SequenceRunState.PausedAwaitingUser);

            var tells = shutdownOn && step != "prompt";
            Assert.That(() => shutdown.IsCountingDown, Is.EqualTo(tells).After(5000, 20));
            await svc.AbortAsync(id, null, CancellationToken.None);
            await WaitForTerminalAsync(svc, id);
            Assert.That(posted.Select(n => (n.Category, n.Severity, n.Title)), Is.EqualTo(tells
                ? new[] { (NotificationCategory.Safety, NotificationSeverity.Warning, "Unattended shutdown scheduled") }
                : []));
        }
    }
}
