#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using OpenAstroAra.Astrometry;
using OpenAstroAra.Core.Model;
using OpenAstroAra.Equipment.Interfaces;
using OpenAstroAra.Equipment.Interfaces.Mediator;
using OpenAstroAra.Equipment.Model;
using OpenAstroAra.Profile.Interfaces;
using OpenAstroAra.Sequencer;
using OpenAstroAra.Sequencer.Conditions;
using OpenAstroAra.Sequencer.Connections;
using OpenAstroAra.Sequencer.Container;
using OpenAstroAra.Sequencer.Format;
using OpenAstroAra.Sequencer.Interfaces;
using OpenAstroAra.Sequencer.SequenceItem;
using OpenAstroAra.Sequencer.SequenceItem.Autofocus;
using OpenAstroAra.Sequencer.SequenceItem.Camera;
using OpenAstroAra.Sequencer.SequenceItem.Connect;
using OpenAstroAra.Sequencer.SequenceItem.Dome;
using OpenAstroAra.Sequencer.SequenceItem.FilterWheel;
using OpenAstroAra.Sequencer.SequenceItem.FlatDevice;
using OpenAstroAra.Sequencer.SequenceItem.Focuser;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Sequencer.SequenceItem.Imaging;
using OpenAstroAra.Sequencer.SequenceItem.Platesolving;
using OpenAstroAra.Sequencer.SequenceItem.Rotator;
using OpenAstroAra.Sequencer.SequenceItem.SafetyMonitor;
using OpenAstroAra.Sequencer.SequenceItem.Switch;
using OpenAstroAra.Sequencer.SequenceItem.Telescope;
using OpenAstroAra.Sequencer.SequenceItem.Utility;
using OpenAstroAra.Sequencer.Trigger;
using OpenAstroAra.Sequencer.Trigger.Autofocus;
using OpenAstroAra.Sequencer.Trigger.Connect;
using OpenAstroAra.Sequencer.Trigger.Guider;
using OpenAstroAra.Sequencer.Trigger.MeridianFlip;
using OpenAstroAra.Sequencer.Utility.DateTimeProvider;
using OpenAstroAra.Server.Services.Equipment;
using System;
using System.Windows.Data;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Headless implementation of <see cref="ISequencerFactory"/> for the
/// OpenAstroAra daemon. Flutter drives the sidebar via REST + WS.
/// This implementation provides just enough surface to satisfy the
/// JSON converters: prototype lookup via <see cref="GetItem{T}"/>
/// /etc., plus the <c>DateTimeProviders</c> list the
/// <c>SequenceDateTimeProviderCreationConverter</c> reads.
///
/// Items / Conditions / Triggers / Container start empty; per-type
/// registrations land in subsequent §38k sub-PRs as we wire equipment-
/// bound instruction prototypes (TakeExposure, SetFilter, Slew, etc.)
/// into the DI tree.
/// </summary>
public sealed class HeadlessSequencerFactory : ISequencerFactory {

    public IList<ISequenceItem> Items { get; }
    public IList<ISequenceCondition> Conditions { get; }
    public IList<ISequenceContainer> Containers { get; }
    public IList<ISequenceTrigger> Triggers { get; }
    public IList<IDateTimeProvider> DateTimeProviders { get; }

    // The four View properties are WPF state for the legacy sidebar.
    // Headless callers don't read them, but the interface requires them.
    // CollectionViewSource is shimmed in OpenAstroAra.Sequencer/Compat;
    // GetDefaultView returns a working CollectionViewSource over the
    // backing list.
    public ICollectionView ItemsView { get; }
    public ICollectionView InstructionsView { get; }
    public ICollectionView ConditionsView { get; }
    public ICollectionView TriggersView { get; }

    public string ViewFilter { get; set; } = string.Empty;

    public HeadlessSequencerFactory(
            IList<ISequenceItem>? items = null,
            IList<ISequenceCondition>? conditions = null,
            IList<ISequenceContainer>? container = null,
            IList<ISequenceTrigger>? triggers = null,
            IList<IDateTimeProvider>? dateTimeProviders = null) {
        Items = items ?? new List<ISequenceItem>();
        Conditions = conditions ?? new List<ISequenceCondition>();
        Containers = container ?? new List<ISequenceContainer>();
        Triggers = triggers ?? new List<ISequenceTrigger>();
        DateTimeProviders = dateTimeProviders ?? new List<IDateTimeProvider>();

        // Headless views are best-effort over the backing lists. Sidebar
        // grouping / sorting / filtering are client-side concerns.
        ItemsView = CollectionViewSource.GetDefaultView(Items);
        InstructionsView = CollectionViewSource.GetDefaultView(Items);
        ConditionsView = CollectionViewSource.GetDefaultView(Conditions);
        TriggersView = CollectionViewSource.GetDefaultView(Triggers);
    }

    // Clone-prototype-or-default. Returning null when no prototype matches
    // lets the JSON converters fall back to UnknownSequenceContainer /
    // UnknownSequenceItem.

    public T GetContainer<T>() where T : ISequenceContainer =>
        (T)(Containers.FirstOrDefault(x => x.GetType() == typeof(T))?.Clone() ?? default(T)!);

    public T GetItem<T>() where T : ISequenceItem =>
        (T)(Items.FirstOrDefault(x => x.GetType() == typeof(T))?.Clone() ?? default(T)!);

    public T GetCondition<T>() where T : ISequenceCondition =>
        (T)(Conditions.FirstOrDefault(x => x.GetType() == typeof(T))?.Clone() ?? default(T)!);

    public T GetTrigger<T>() where T : ISequenceTrigger =>
        (T)(Triggers.FirstOrDefault(x => x.GetType() == typeof(T))?.Clone() ?? default(T)!);

    /// <summary>
    /// Builds one prototype per entry, in entry order, with the constructor registered for the entry's engine
    /// class. §38k-7 / §38.10a: every client-generated target block carries an AboveHorizonCondition and the
    /// editor offers AltitudeCondition; unregistered, both degraded to UnknownSequenceCondition, whose failed
    /// check skipped the whole target block. AboveHorizonCondition's constructor seeds its offset, which runs a
    /// NOVAS transform (WaitLoopData.Offset → SetTargetAltitudeWithHorizon). On a daemon without the
    /// astrometry natives that throws, and the prototype is built at DI time, so the whole daemon failed to
    /// start (CI's runtime smoke, Docker). An entry flagged <see cref="SequenceKindEntry.NeedsAstrometryNatives"/>
    /// whose constructor faults that way is skipped instead: Program.cs already warns at boot that altitude
    /// conditions will fail until the natives are installed, and a sequence carrying one degrades to
    /// UnknownSequenceCondition as it did before §38.10a. Any other fault, the same fault on an unflagged
    /// entry, and an entry with no constructor propagate.
    /// </summary>
    internal static List<object> Instantiate(IEnumerable<SequenceKindEntry> entries, IReadOnlyDictionary<Type, Func<object>> constructors) {
        var built = new List<object>();
        foreach (var entry in entries) {
            if (!constructors.TryGetValue(entry.EngineClass, out var make)) {
                throw new InvalidOperationException("The kind table lists '" + entry.Kind + "' but the factory has no constructor for " + entry.EngineClass.Name + ".");
            }
            try {
                built.Add(make());
            } catch (Exception ex) when (entry.NeedsAstrometryNatives && IsMissingNativeLibrary(ex)) {
                // skipped, see above
            }
        }
        return built;
    }

    /// <summary>True for a fault from constructing a prototype that needs a native library that is missing or
    /// mismatched (absent, wrong architecture, or missing an entry point).</summary>
    internal static bool IsMissingNativeLibrary(Exception ex) =>
        ex is TypeInitializationException or DllNotFoundException or EntryPointNotFoundException or BadImageFormatException;

    /// <summary>
    /// Build a factory pre-populated with the equipment-independent
    /// container prototypes — <see cref="SequenceRootContainer"/>,
    /// <see cref="SequentialContainer"/>, <see cref="ParallelContainer"/>.
    /// These are the structural containers a NINA sequence root needs to
    /// resolve before any equipment-bound instructions land; registering
    /// them unblocks the JSON converter on the most common $type values
    /// at the top of a saved sequence body.
    ///
    /// Per-instruction prototypes (TakeExposure, SetFilter, etc.) wire in
    /// subsequent §38k sub-PRs as each instruction's equipment-service
    /// dependency tree gets DI-wired.
    /// </summary>
    public static HeadlessSequencerFactory WithDefaults(
            ISafetyMonitorRole? safetyMonitor = null,
            ITelescopeMediator? telescopeMediator = null,
            IGuiderRole? guider = null,
            IFocuserRole? focuser = null,
            ICameraRole? camera = null,
            IRotatorRole? rotator = null,
            ISwitchRole? switches = null,
            IDomeRole? dome = null,
            IDomeFollower? domeFollower = null,
            IFilterWheelRole? filterWheel = null,
            IProfileService? profileService = null,
            IImagingRole? imaging = null,
            IMeridianFlipExecutor? meridianFlipExecutor = null,
            ICenteringExecutor? centeringExecutor = null,
            IAutofocusExecutor? autofocusExecutor = null,
            IImageHistory? imageHistory = null,
            IAutofocusConditionGate? autofocusConditionGate = null,
            IFlatCaptureExecutor? flatCaptureExecutor = null,
            OpenAstroAra.Sequencer.SequenceItem.Telescope.ITrackingProbeExecutor? trackingProbeExecutor = null,
            OpenAstroAra.Sequencer.Interfaces.IFrameQualityFeed? frameQualityFeed = null,
            OpenAstroAra.Sequencer.Interfaces.IFrameSolveFeed? frameSolveFeed = null,
            OpenAstroAra.Sequencer.Interfaces.IGuidingRestartRecenter? guidingRestartRecenter = null,
            IEquipmentConnections? equipmentConnections = null) =>
        Build(safetyMonitor, telescopeMediator, guider, focuser, camera, rotator,
            switches, dome, domeFollower, filterWheel,
            profileService, imaging, meridianFlipExecutor, centeringExecutor, autofocusExecutor, imageHistory,
            autofocusConditionGate, flatCaptureExecutor, trackingProbeExecutor, frameQualityFeed, frameSolveFeed,
            guidingRestartRecenter, equipmentConnections, constructorOverrides: null);

    /// <summary>The same build with some constructors replaced, for a test that makes one prototype fault. Not for production code.</summary>
    internal static HeadlessSequencerFactory WithDefaults(IReadOnlyDictionary<Type, Func<object>> constructorOverrides) =>
        Build(constructorOverrides: constructorOverrides);

    [System.Diagnostics.CodeAnalysis.SuppressMessage("Reliability", "CA2000:Dispose objects before losing scope",
        Justification = "The NighttimeCalculator behind the time sources lives as long as the factory, a daemon singleton; its only resource is a 10-minute reference-date timer.")]
    private static HeadlessSequencerFactory Build(
            ISafetyMonitorRole? safetyMonitor = null,
            ITelescopeMediator? telescopeMediator = null,
            IGuiderRole? guider = null,
            IFocuserRole? focuser = null,
            ICameraRole? camera = null,
            IRotatorRole? rotator = null,
            ISwitchRole? switches = null,
            IDomeRole? dome = null,
            IDomeFollower? domeFollower = null,
            IFilterWheelRole? filterWheel = null,
            IProfileService? profileService = null,
            IImagingRole? imaging = null,
            IMeridianFlipExecutor? meridianFlipExecutor = null,
            ICenteringExecutor? centeringExecutor = null,
            IAutofocusExecutor? autofocusExecutor = null,
            IImageHistory? imageHistory = null,
            IAutofocusConditionGate? autofocusConditionGate = null,
            IFlatCaptureExecutor? flatCaptureExecutor = null,
            OpenAstroAra.Sequencer.SequenceItem.Telescope.ITrackingProbeExecutor? trackingProbeExecutor = null,
            OpenAstroAra.Sequencer.Interfaces.IFrameQualityFeed? frameQualityFeed = null,
            OpenAstroAra.Sequencer.Interfaces.IFrameSolveFeed? frameSolveFeed = null,
            OpenAstroAra.Sequencer.Interfaces.IGuidingRestartRecenter? guidingRestartRecenter = null,
            IEquipmentConnections? equipmentConnections = null,
            IReadOnlyDictionary<Type, Func<object>>? constructorOverrides = null) {
        // §38k-9 … §38k-22 — equipment-mediator stubs default to no-op headless
        // impls so call sites that don't yet have real Alpaca-backed mediators
        // still get a usable prototype set. As real drivers land (§14e Alpaca
        // simulator pinning gates this), Program.cs's DI can hand in real
        // mediators here instead.
        //
        // §38k-22 — profileService is a HeadlessProfileService stub: it exists
        // only so the profile-bound instructions (Dither / SwitchFilter / the
        // Connect dir except ConnectEquipment) can be *constructed* as JSON-resolvable prototypes.
        // Prototypes never execute, so a default ActiveProfile + no-op events
        // suffice; reconciling the real user-edited profile (IProfileStore /
        // profile.json) is an execution-engine concern decided later.
        safetyMonitor ??= new NoSafetyMonitor();
        telescopeMediator ??= new HeadlessTelescopeMediator();
        guider ??= new NoGuider();
        focuser ??= new NoFocuser();
        camera ??= new NoCamera();
        imaging ??= new NoImaging();
        rotator ??= new NoRotator();
        switches ??= new UnwiredSwitches();
        dome ??= new NoDome();
        // §38k-21 — the one non-mediator dependency a dome instruction needs.
        domeFollower ??= new HeadlessDomeFollower();
        // §38k-22 — the filter wheel (SwitchFilter and the autofocus triggers take it) and the profile stub.
        filterWheel ??= new NoFilterWheel();
        profileService ??= new HeadlessProfileService();
        // §58 — the meridian-flip trigger needs an IMeridianFlipExecutor to construct. The throwing
        // placeholder keeps the prototype JSON-resolvable for clone/validate; Program.cs hands in the real
        // §58.4 MeridianFlipExecutor so an executed flip actually runs the recovery sequence.
        meridianFlipExecutor ??= new PlaceholderMeridianFlipExecutor();
        // The Connect and Disconnect items and the Reconnect trigger go through the rig's connections; Program.cs
        // hands in the EquipmentReconnector. This placeholder keeps the prototypes constructible and refuses a run.
        equipmentConnections ??= new UnwiredEquipmentConnections();
        // Wait (until time) and Until a time need their time sources: the clock (the default, which
        // rolls over at the site's dawn, so an evening plan's 01:30 means tonight's 01:30) and the
        // sky events the full UI's editor offers.
        var night = new NighttimeCalculator(profileService);
        var clockTime = new OpenAstroAra.Sequencer.Utility.DateTimeProvider.TimeProvider(night);
        var timeSources = new List<IDateTimeProvider> {
            clockTime,
            new SunsetProvider(night), new SunriseProvider(night),
            new CivilDuskProvider(night), new CivilDawnProvider(night),
            new NauticalDuskProvider(night), new NauticalDawnProvider(night),
            new DuskProvider(night), new DawnProvider(night),
            new MeridianProvider(profileService),
        };

        // One constructor per engine class; the kind table (SequenceKinds.All) says which are built and in what order.
        var constructors = new Dictionary<Type, Func<object>> {
            // §38k-4 — utility instructions with no equipment deps.
            [typeof(Annotation)] = () => new Annotation(),
            // §58.12-b — pause-for-a-human step (manual filter swap on an
            // OSC rig, etc.); arms the root's pause gate as Prompt.
            [typeof(WaitForUser)] = () => new WaitForUser(),
            [typeof(WaitForTimeSpan)] = () => new WaitForTimeSpan(),
            [typeof(WaitForTime)] = () => new WaitForTime(timeSources, clockTime),
            // §48.4 — WaitForSunAltitude gates the sky-flat generator's body (waits for the sun
            // to drop through the twilight altitude); profile-only dep for the observer site.
            [typeof(WaitForSunAltitude)] = () => new WaitForSunAltitude(profileService),
            // §38k-9 — first equipment-bound instruction prototype.
            // WaitUntilSafe polls ISafetyMonitorRole.GetReading() until
            // it reads Safe.
            [typeof(WaitUntilSafe)] = () => new WaitUntilSafe(safetyMonitor),
            // §38k-10 — second equipment-mediator + telescope-bound
            // instruction. SetTracking calls telescopeMediator.SetTrackingMode
            // at Execute time; the headless stub no-ops.
            [typeof(SetTracking)] = () => new SetTracking(telescopeMediator),
            // §38k-11 — telescope+guider-bound instructions. ParkScope
            // stops guiding before parking; FindHome + SlewScopeToRaDec
            // also coordinate the guider. UnparkScope is telescope-only
            // but registered alongside for completeness of the telescope
            // instruction surface.
            [typeof(UnparkScope)] = () => new UnparkScope(telescopeMediator),
            [typeof(ParkScope)] = () => new ParkScope(telescopeMediator, guider),
            [typeof(FindHome)] = () => new FindHome(telescopeMediator, guider),
            // #1446 — with "Center target after slew" on, the slew centres through the §28
            // CenteringService (the same executor as Center and Rotate below).
            [typeof(SlewScopeToRaDec)] = () => new SlewScopeToRaDec(telescopeMediator, guider, profileService, centeringExecutor, autofocusExecutor),
            // §48.4 — the §39.5 sky-flat generator emits SlewScopeToAltAz (point the mount at
            // the twilight sky patch) wrapped by a WaitForSunAltitude gate; both must resolve
            // through the factory or those generated bodies fail to load.
            [typeof(SlewScopeToAltAz)] = () => new SlewScopeToAltAz(profileService, telescopeMediator, guider),
            // §38k-12 — focuser-bound instructions. All three take only
            // IFocuserRole; without a focuser they construct, and a run refuses.
            [typeof(MoveFocuserAbsolute)] = () => new MoveFocuserAbsolute(focuser),
            [typeof(MoveFocuserRelative)] = () => new MoveFocuserRelative(focuser),
            [typeof(MoveFocuserByTemperature)] = () => new MoveFocuserByTemperature(focuser),
            // §38k-13 — camera-control instructions. They take only ICameraRole;
            // without a camera they construct, and a run refuses. SetUSBLimit
            // takes no camera: Alpaca has no such setting (ADR 0003).
            // §14e PRb — the capture instruction itself; NINA-imported bodies + the §38.7
            // starter templates resolve to it via the §38k-6 namespace remap.
            [typeof(OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure)] = () => new OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure(camera, imaging),
            [typeof(CoolCamera)] = () => new CoolCamera(camera),
            [typeof(WarmCamera)] = () => new WarmCamera(camera),
            [typeof(SetUSBLimit)] = () => new SetUSBLimit(),
            [typeof(SetReadoutMode)] = () => new SetReadoutMode(camera),
            [typeof(DewHeater)] = () => new DewHeater(camera),
            // §38k-14 — guider instructions on the existing guider stub.
            // StartGuiding / StopGuiding depend only on IGuiderRole.
            [typeof(StartGuiding)] = () => new StartGuiding(guider),
            [typeof(StopGuiding)] = () => new StopGuiding(guider),
            // §38k-22 — Dither additionally needs IProfileService (settings);
            // satisfied by the HeadlessProfileService stub.
            // §42.2 — a restart after a long guiding gap re-centers the target first.
            [typeof(Dither)] = () => new Dither(guider, profileService, guidingRestartRecenter),
            [typeof(MoveRotatorMechanical)] = () => new MoveRotatorMechanical(rotator),
            // §38k-17 — switch instruction. SetSwitchValue depends only on
            // ISwitchRole.
            [typeof(SetSwitchValue)] = () => new SetSwitchValue(switches),
            // §38k-18 — dome instructions. Five depend only on IDomeRole;
            // Enable/DisableDomeSynchronization also take the telescope stub.
            // (SynchronizeDome follows below: it also needs an IDomeFollower.)
            [typeof(OpenDomeShutter)] = () => new OpenDomeShutter(dome),
            [typeof(CloseDomeShutter)] = () => new CloseDomeShutter(dome),
            [typeof(ParkDome)] = () => new ParkDome(dome),
            [typeof(FindHomeDome)] = () => new FindHomeDome(dome),
            [typeof(SlewDomeAzimuth)] = () => new SlewDomeAzimuth(dome),
            [typeof(EnableDomeSynchronization)] = () => new EnableDomeSynchronization(dome, telescopeMediator),
            [typeof(DisableDomeSynchronization)] = () => new DisableDomeSynchronization(dome, telescopeMediator),
            // §38k-21 — SynchronizeDome needs an IDomeFollower; the daemon passes the real
            // DomeFollower (#1689), the factory default is the headless stub.
            [typeof(SynchronizeDome)] = () => new SynchronizeDome(dome, domeFollower, telescopeMediator),
            // §38k-22 — filter-wheel instruction. SwitchFilter needs
            // IProfileService (filter list) + IFilterWheelRole + the connections port (does the rig have a wheel).
            [typeof(SwitchFilter)] = () => new SwitchFilter(profileService, filterWheel, equipmentConnections),
            // §38 NINA import fidelity — autofocus + center-and-rotate steps (one per target in
            // real plans). Execution goes through the §59 AutofocusSweepService and the §28
            // CenteringService (Program.cs wires both); a null executor keeps the prototype
            // JSON-resolvable and its Execute fails loudly rather than skipping focus/centering.
            [typeof(RunAutofocus)] = () => new RunAutofocus(autofocusExecutor, telescopeMediator),
            [typeof(CenterAndRotate)] = () => new CenterAndRotate(centeringExecutor, rotator, autofocusExecutor, equipmentConnections, guider),
            // #1264 — the unguided tracking probe (run builder emits it only without a guider).
            // Executes through ITrackingProbeExecutor (TrackingProbeService in Program.cs DI); a
            // null executor keeps the prototype JSON-resolvable and its Execute fails loudly.
            [typeof(OpenAstroAra.Sequencer.SequenceItem.Telescope.TrackingProbe)] = () => new OpenAstroAra.Sequencer.SequenceItem.Telescope.TrackingProbe(trackingProbeExecutor),
            // §48.3 — the auto-exposure flat set. Executes through IFlatCaptureExecutor
            // (FlatCaptureService in Program.cs DI); a null executor keeps the prototype
            // JSON-resolvable and its Execute fails loudly rather than skipping flats.
            [typeof(FlatPanelFlats)] = () => new FlatPanelFlats(flatCaptureExecutor),
            // §48.4 — the twilight sky-flat set. Reuses the same IFlatCaptureExecutor seam
            // (CaptureSkyFlatSetAsync); the generated sky sequence carries its own
            // WaitForSunAltitude + SlewScopeToAltAz around this leaf, so the leaf only owns
            // the drift-reprobe capture. Null executor keeps the prototype JSON-resolvable.
            [typeof(SkyFlats)] = () => new SkyFlats(flatCaptureExecutor),
            // Opens the panel's cover before a lens-cap pause (bias/darks after the flats).
            [typeof(OpenFlatPanelCover)] = () => new OpenFlatPanelCover(flatCaptureExecutor),
            // #1757 — closes the cover for unattended bias/darks; fails (never skips) without a motorised cover.
            [typeof(CloseFlatPanelCover)] = () => new CloseFlatPanelCover(flatCaptureExecutor),
            // §38k-22 — Connect dir. ConnectEquipment, ConnectAll, DisconnectEquipment and DisconnectAll take
            // the connections port (#1545); ConnectAll also reads the profile's guider type. SwitchProfile
            // takes only the profile service and always refuses (ADR 0023). Real connect/disconnect
            // orchestration runs at execution time; these register so saved bodies resolve.
            [typeof(ConnectAllEquipment)] = () => new ConnectAllEquipment(equipmentConnections, profileService),
            [typeof(ConnectEquipment)] = () => new ConnectEquipment(equipmentConnections),
            [typeof(DisconnectAllEquipment)] = () => new DisconnectAllEquipment(equipmentConnections),
            [typeof(DisconnectEquipment)] = () => new DisconnectEquipment(equipmentConnections),
            [typeof(SwitchProfile)] = () => new SwitchProfile(profileService),

            // §38k-7 / §38.10a — the condition prototypes. LoopCondition and TimeSpanCondition are
            // parameterless; the two astrometry conditions read the site (and custom horizon) from the
            // store-backed profile and are skipped without the natives (Instantiate). TimeCondition needs the time sources.
            [typeof(LoopCondition)] = () => new LoopCondition(),
            [typeof(TimeSpanCondition)] = () => new TimeSpanCondition(),
            [typeof(AboveHorizonCondition)] = () => new AboveHorizonCondition(profileService),
            [typeof(AltitudeCondition)] = () => new AltitudeCondition(profileService),
            [typeof(TimeCondition)] = () => new TimeCondition(timeSources, clockTime),
            [typeof(SafetyMonitorCondition)] = () => new SafetyMonitorCondition(safetyMonitor),
            [typeof(LoopWhileUnsafe)] = () => new LoopWhileUnsafe(safetyMonitor),
            [typeof(SequenceRootContainer)] = () => new SequenceRootContainer(),
            [typeof(SequentialContainer)] = () => new SequentialContainer(),
            [typeof(ParallelContainer)] = () => new ParallelContainer(),
            // §38 NINA import fidelity — the per-target block and the dominant imaging
            // block in real NINA exports. Both are SequentialContainer subclasses (they
            // carry a Strategy.$type, so the item converter routes them here). Registering
            // the prototypes lets DeepSkyObjectContainer / SmartExposure resolve to the
            // real types instead of degrading to UnknownSequenceContainer (which gutted
            // the bulk of every imported plan).
            [typeof(DeepSkyObjectContainer)] = () => new DeepSkyObjectContainer(profileService),
            [typeof(SmartExposure)] = () => new SmartExposure(),
            // §58 — the meridian-flip trigger. Decision logic (#362) depends only on the telescope mediator
            // + profile; the §58.4 orchestration runs through the injected executor. Registering the
            // prototype lets a saved sequence body with a MeridianFlipTrigger resolve to the real trigger
            // (rather than falling back to UnknownSequenceTrigger).
            [typeof(MeridianFlipTrigger)] = () => new MeridianFlipTrigger(profileService, telescopeMediator, meridianFlipExecutor),
            // §38 NINA import fidelity — the most common trigger in real plans (one per
            // Smart Exposure). Carries AfterExposures + a TriggerRunner holding a Dither.
            [typeof(DitherAfterExposures)] = () => new DitherAfterExposures(),
            // §38 NINA import fidelity — the autofocus sibling: run autofocus every N exposures.
            [typeof(AutofocusAfterExposures)] = () => new AutofocusAfterExposures(autofocusConditionGate, imageHistory),
            // #1264 — the unguided exposure guard: steps the imaging loop's exposure down/up a rung
            // from the §59.5 analysis of each light (through IFrameQualityFeed).
            [typeof(OpenAstroAra.Sequencer.Trigger.Telescope.UnguidedExposureGuard)] = () => new OpenAstroAra.Sequencer.Trigger.Telescope.UnguidedExposureGuard(frameQualityFeed),
            // #1195 — NINA's Center After Drift: solve every Nth saved light from disk, re-centre through the
            // §28 centering seam when the field has drifted past the threshold. Removed in #242, re-ported
            // so imported plans no longer load it as UnknownSequenceTrigger.
            [typeof(OpenAstroAra.Sequencer.Trigger.Platesolving.CenterAfterDriftTrigger)] = () => new OpenAstroAra.Sequencer.Trigger.Platesolving.CenterAfterDriftTrigger(
                frameSolveFeed, centeringExecutor, telescopeMediator, camera, autofocusExecutor, guider),
            // §59.5 — the remaining autofocus trigger family: time interval, focuser-temp
            // delta, HFR drift, first-use-of-a-filter. Each reads the daemon's session
            // image history (plus the equipment it observes) and consults the §59.9
            // conditions gate before firing; the RunAutofocus inside a deserialized
            // TriggerRunner resolves through the item prototype above, which carries the
            // §59 sweep executor.
            [typeof(AutofocusAfterTimeTrigger)] = () => new AutofocusAfterTimeTrigger(imageHistory, autofocusConditionGate),
            [typeof(AutofocusAfterTemperatureChangeTrigger)] = () => new AutofocusAfterTemperatureChangeTrigger(focuser, imageHistory, autofocusConditionGate),
            [typeof(AutofocusAfterHFRIncreaseTrigger)] = () => new AutofocusAfterHFRIncreaseTrigger(imageHistory, filterWheel, autofocusConditionGate),
            [typeof(AutofocusAfterFilterChange)] = () => new AutofocusAfterFilterChange(filterWheel, imageHistory, profileService, autofocusConditionGate),
            // Previously unregistered: a WILMA-added or NINA-imported ReconnectTrigger
            // degraded to UnknownSequenceTrigger (never fired). Its ConnectEquipment item
            // prototype was already registered above; the trigger itself was missed.
            [typeof(ReconnectTrigger)] = () => new ReconnectTrigger(equipmentConnections),
        };
        if (constructorOverrides != null) {
            foreach (var (type, make) in constructorOverrides) constructors[type] = make;
        }

        return new HeadlessSequencerFactory(
            items: Instantiate(SequenceKinds.All.Where(e => e.Role == SequenceNodeRole.Instruction), constructors).Cast<ISequenceItem>().ToList(),
            conditions: Instantiate(SequenceKinds.All.Where(e => e.Role == SequenceNodeRole.Condition), constructors).Cast<ISequenceCondition>().ToList(),
            container: Instantiate(SequenceKinds.All.Where(e => e.Role == SequenceNodeRole.Container), constructors).Cast<ISequenceContainer>().ToList(),
            triggers: Instantiate(SequenceKinds.All.Where(e => e.Role == SequenceNodeRole.Trigger), constructors).Cast<ISequenceTrigger>().ToList(),
            // A body naming a provider (the full UI's editor does) resolves through this list.
            dateTimeProviders: timeSources);
    }

    // The default when no safety monitor is handed in: the prototype constructs, and nothing reads safe.
    private sealed class NoSafetyMonitor : ISafetyMonitorRole {
        public SafetyReading GetReading() => SafetyReading.NotConnected;
    }

    // The default when no switches are handed in: the prototype constructs, and a run refuses.
    private sealed class UnwiredSwitches : ISwitchRole {
        public SwitchPortRange GetPortRange(int deviceNumber, short writableIndex) => throw Unwired();
        public Task SetPortAsync(int deviceNumber, short writableIndex, double value, CancellationToken ct) => throw Unwired();
        private static EquipmentRefusedException Unwired() =>
            new(EquipmentRefusalCause.NotSupported, "This sequencer was built without switches");
    }

    // The default when no guider is handed in: the prototypes construct, and a run refuses. A step that only stops guiding
    // before it moves the mount goes on: there is nothing to stop.
    private sealed class NoGuider : IGuiderRole {
        public GuiderReading GetReading() => default;
        public Task StartGuidingAsync(bool forceCalibration, IProgress<OpenAstroAra.Core.Model.ApplicationStatus> progress, CancellationToken ct) => throw Unwired();
        public Task StartGuidingCalibratedTonightAsync(IProgress<OpenAstroAra.Core.Model.ApplicationStatus> progress, CancellationToken ct) => throw Unwired();
        public Task<bool> StopGuidingAsync(CancellationToken ct) => throw Unwired();
        public Task<DitherResult> DitherAsync(CancellationToken ct) => throw Unwired();
        public string? WhyCalibrationNoLongerFits => null;
        public void CameraTurnAsked(double positionAngleDeg) { }
        private static EquipmentRefusedException Unwired() =>
            new(EquipmentRefusalCause.NotSupported, "This sequencer was built without a guider");
    }

    // The default when no focuser is handed in: the prototypes construct, and a run refuses.
    private sealed class NoFocuser : IFocuserRole {
        public FocuserReading GetReading() => default;
        public Task MoveToAsync(int position, CancellationToken ct) => throw Unwired();
        public Task MoveByAsync(int steps, CancellationToken ct) => throw Unwired();
        private static EquipmentRefusedException Unwired() =>
            new(EquipmentRefusalCause.NotSupported, "This sequencer was built without a focuser");
    }

    // The default when no rotator is handed in: the prototype constructs, and a run refuses.
    private sealed class NoRotator : IRotatorRole {
        public bool IsConnected => false;
        public Task MoveToMechanicalAsync(float angleDeg, CancellationToken ct) =>
            throw new EquipmentRefusedException(EquipmentRefusalCause.NotSupported, "This sequencer was built without a rotator");
    }

    // The default when no dome is handed in: the prototypes construct, and a run refuses.
    private sealed class NoDome : IDomeRole {
        public DomeReading GetReading() => default;
        public Task OpenShutterAsync(CancellationToken ct) => throw Unwired();
        public Task CloseShutterAsync(CancellationToken ct) => throw Unwired();
        public Task ParkAsync(CancellationToken ct) => throw Unwired();
        public Task FindHomeAsync(CancellationToken ct) => throw Unwired();
        public Task SlewToAzimuthAsync(double azimuthDeg, CancellationToken ct) => throw Unwired();
        public Task EnableFollowingAsync(CancellationToken ct) => throw Unwired();
        public Task DisableFollowingAsync(CancellationToken ct) => throw Unwired();
        private static EquipmentRefusedException Unwired() =>
            new(EquipmentRefusalCause.NotSupported, "This sequencer was built without a dome");
    }

    // The default when no imaging is handed in: the prototypes construct, and a run refuses.
    private sealed class NoImaging : IImagingRole {
        public Task CaptureImage(CaptureSequence sequence, CancellationToken token, IProgress<ApplicationStatus>? progress, string targetName = "") => throw Unwired();
        public Task<bool> WaitForColdSensor(string imageType, CancellationToken token, IProgress<ApplicationStatus>? progress) => throw Unwired();
        private static EquipmentRefusedException Unwired() =>
            new(EquipmentRefusalCause.NotSupported, "This sequencer was built without a camera that takes frames");
    }

    // The default when no camera is handed in: the prototypes construct, and a run refuses.
    private sealed class NoCamera : ICameraRole {
        public CameraReading GetReading() => default;
        public Task CoolAsync(double temperatureC, TimeSpan duration, IProgress<ApplicationStatus>? progress, CancellationToken ct) => throw Unwired();
        public Task StartCoolingAsync(double temperatureC, CancellationToken ct) => throw Unwired();
        public Task WarmAsync(TimeSpan duration, IProgress<ApplicationStatus>? progress, CancellationToken ct) => throw Unwired();
        public Task SetReadoutModeAsync(short mode, CancellationToken ct) => throw Unwired();
        public Task SetDewHeaterAsync(bool onOff, CancellationToken ct) => throw Unwired();
        private static EquipmentRefusedException Unwired() =>
            new(EquipmentRefusalCause.NotSupported, "This sequencer was built without a camera");
    }

    // The default when no filter wheel is handed in: the prototypes construct, and a run refuses.
    private sealed class NoFilterWheel : IFilterWheelRole {
        public FilterWheelReading GetReading() => default;
        public Task<OpenAstroAra.Core.Model.Equipment.FilterInfo?> ChangeFilter(OpenAstroAra.Core.Model.Equipment.FilterInfo filter, IProgress<ApplicationStatus>? progress = null, CancellationToken token = default) =>
            throw new EquipmentRefusedException(EquipmentRefusalCause.NotSupported, "This sequencer was built without a filter wheel");
    }

    // The default when no connections are handed in: the prototypes construct, and a run refuses.
    private sealed class UnwiredEquipmentConnections : IEquipmentConnections {
        public bool IsConnected(EquipmentRole role) => false;
        public bool IsDisconnectedByUser(EquipmentRole role) => false;
        public Task ConnectAsync(EquipmentRole role, CancellationToken ct) => throw Unwired();
        public Task RecoverAsync(EquipmentRole role, CancellationToken ct) => throw Unwired();
        public Task DisconnectAsync(EquipmentRole role, CancellationToken ct) => throw Unwired();
        private static EquipmentRefusedException Unwired() =>
            new(EquipmentRefusalCause.NotSupported, "This sequencer was built without equipment connections");
    }
}