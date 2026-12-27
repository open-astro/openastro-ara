#region "copyright"

/*
    Copyright © 2016 - 2024 Stefan Berg <isbeorn86+NINA@googlemail.com> and the N.I.N.A. contributors

    This file is part of N.I.N.A. - Nighttime Imaging 'N' Astronomy.

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Core.Model;
using OpenAstroAra.Sequencer.SequenceItem;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Sequencer.Trigger {

    public interface ITriggerable {
        IList<ISequenceTrigger> Triggers { get; }

        void Add(ISequenceTrigger trigger);

        ICollection<ISequenceTrigger> GetTriggersSnapshot();

        bool Remove(ISequenceTrigger trigger);

        /// <summary>Ask every trigger before <paramref name="nextItem"/>. With <paramref name="ran"/> the triggers that ran are
        /// noted there, and one noted before is passed over: while an item waits to start, an autofocus that failed
        /// must not run at every ask. A meridian flip trigger is always asked.</summary>
        Task RunTriggers(ISequenceItem? previousItem, ISequenceItem? nextItem, IProgress<ApplicationStatus> progress, CancellationToken token, ISet<ISequenceTrigger>? ran = null);

        Task RunTriggersAfter(ISequenceItem? previousItem, ISequenceItem? nextItem, IProgress<ApplicationStatus> progress, CancellationToken token);
    }
}