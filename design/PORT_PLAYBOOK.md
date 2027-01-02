# NINA → OpenAstro Ara: Headless Server + Flutter Client (Port Playbook)

**Audience:** an AI agent operating in a private session with no user in the loop, running on Claude Opus via Claude Code with `--dangerously-skip-permissions`.

**Mandate:** transform NINA's WPF codebase on `master` (3.2 line) into a two-product system called **ARA** (short brand) / **OpenAstro Ara** (long brand):

1. **OpenAstroAra.Server** — a headless ASP.NET Core daemon on .NET 10, running on a Raspberry Pi 4/5 (ARM64 Linux). Owns all imaging-session state. Speaks ASCOM Alpaca to equipment (typically via AlpacaBridge on the same Pi). Exposes a REST + WebSocket API.

2. **OpenAstroAra.Client** — a Flutter + Dart application running on **WILMA** (= Windows, iOS, Linux, Mac, Android — the five client platforms, one codebase). Connects to a server when imaging; otherwise self-sufficient for planning, browsing the sky atlas, editing sequences, viewing past frames.

The product model is ASIAir-like: server runs the night, client is for planning and monitoring. Close the laptop, imaging keeps going.

**Responsibility split (important — informs all later sections):**

| WILMA owns ("plan + view") | ARA Core owns ("hardware orchestration") |
|---|---|
| Sky atlas (embedded Stellarium Web Engine + bundled catalogs) | Equipment control (Alpaca devices) |
| Sequence editor (build offline, push when ready) | Sequence execution (receives + runs) |
| Framing assistant (FOV overlay, client compute) | Plate solving (during the actual session) |
| Profile editor (drafts local, sync to Pi) | Guiding (PHD2) |
| Image library viewer (downloaded frames) | Image capture + FITS storage on disk |
| Catalog data (HYG, NGC/IC, Caldwell, comets) | Session state, telemetry, recovery |
| Settings UI + safety policy editor | Equipment-side state machine |

This split is why **WILMA is not a thin client** — it's a planning workstation that can do real work without the Pi connected. The Pi is the hardware orchestrator that runs at night.

**Naming:** all references to `NINA.X` in this document describe the *current* project layout you'll find on disk. Phase 0.5 renames everything to `OpenAstroAra.X` (server-side) or carves it out for deletion. See §17.

---

> **Status of this document (2026-09-28).** The port is feature-complete. This file is now
> the **product spec only** — the `§` coordinate system cited throughout the code, the PR reviews and
> `COMMIT-PR-RULES.md`. The status rollups that used to live beside it (`ROADMAP.md`, `PORT_TODO.md`,
> `PORT_PROGRESS.md`, the append-only `PORT_DECISIONS.md` log, the feature specs
> and the audit) were retired the same day; **open work is tracked as GitHub issues labelled
> `P1`–`P5`** (#1118–#1185 at retirement). The retired files remain in git history before that date;
> `design/README.md` explains how to resolve a citation to one. `design/API_CONTRACT.md` stays live.
> Passages below that describe those files, or a "checklist" / "roadmap" workflow, are historical
> process notes and are not maintained.

---

## Table of Contents

**Operating rules + design principles + tracking (§0–1)**
- [§0 Read this first — operating rules](#0-read-this-first--operating-rules)
- [§0.5 Design principles](#05-design-principles)
- [§1 Branch + tracking files](#1-branch--tracking-files)

**Architecture + phased plan (§2–3)**
- [§2 Target stack (locked)](#2-target-stack-locked--do-not-deviate)
- [§3 Phased plan (execute strictly in order)](#3-phased-plan-execute-strictly-in-order)

**Per-phase implementation (§4–15)**
- [§4 Phase 0.5 — Fork hygiene + project demolition](#4-phase-05--fork-hygiene--project-demolition)
- [§5 Phase 1 — Bump non-UI projects to .NET 10](#5-phase-1--bump-non-ui-projects-to-net-10)
- [§6 Phase 2 — Equipment to Alpaca-only](#6-phase-2--equipment-to-alpaca-only)
- [§7 Phase 3 — PHD2 client repoint](#7-phase-3--phd2-client-repoint)
- [§8 Phase 4 — OpenAstroAra.Server scaffold](#8-phase-4--openastroaraserver-scaffold)
- [§9 Phase 5 — API contract](#9-phase-5--api-contract)
- [§10 Phases 6–9 — Implement endpoints](#10-phases-69--implement-endpoints)
- [§11 Phase 10 — Server smoke test](#11-phase-10--server-smoke-test)
- [§12 Phases 11–13 — Flutter client](#12-phases-1113--flutter-client)
- [§13 RPi deployment](#13-rpi-deployment-phase-10--phase-15)
- [§14 Testing (Phase 14)](#14-testing-phase-14)
- [§15 Build + verification gate](#15-build--verification-gate-run-after-every-phase)

**Governance + cross-cutting (§16–24)**
- [§16 Stuck-state policy](#16-stuck-state-policy)
- [§17 Fork hygiene — naming, MPL preservation](#17-fork-hygiene--naming-identifiers-mpl-preservation)
- [§18 Feature decisions (baked-in A–I)](#18-feature-decisions-baked-in)
- [§19 Auto-approve safety rails](#19-auto-approve-safety-rails)
- [§20 Quota-resume protocol](#20-quota-resume-protocol)
- [§21 Localization](#21-localization)
- [§22 Final pass (Phase 15)](#22-final-pass-phase-15)
- [§23 Quick reference — bash one-liners](#23-quick-reference--bash-one-liners)
- [§24 What "done" looks like](#24-what-done-looks-like)

**UI + design (§25)**
- [§25 Visual design reference — cloning NINA's UX](#25-visual-design-reference--cloning-ninas-ux)

**Technical deep-dives (§26–28)**
- [§26 Image processing on Linux — OpenCvSharp4](#26-image-processing-on-linux--opencvsharp4-migration)
- [§27 Connection policy — single-client at a time](#27-connection-policy--single-client-at-a-time)
- [§28 Sequence durability & crash recovery](#28-sequence-durability--crash-recovery)

**Storage + first-run + sync (§29–31)**
- [§29 Storage / disk-space policy (USB MANDATORY)](#29-storage--disk-space-policy)
- [§30 First-run + launch flow (client)](#30-first-run--launch-flow-client)
- [§31 Time + location sync (WILMA waterfall)](#31-time--location-sync-wilma-waterfall)

**Resilience + updates + distribution (§32–34)**
- [§32 Network resilience (WILMA ↔ Pi)](#32-network-resilience-wilma--pi)
- [§33 Version compatibility + WILMA-pushed updates](#33-version-compatibility--wilma-pushed-updates-asiair-model)
- [§34 Distribution + install (apt.openastro.net)](#34-distribution--install-aptopenastronet)

**Safety + sky atlas + wizard (§35–37)**
- [§35 Safety policies (user-configurable)](#35-safety-policies-user-configurable-per-profile)
- [§36 Sky imagery + Data Manager](#36-sky-imagery--data-manager-wilma)
- [§37 Profile setup wizard](#37-profile-setup-wizard)

**Sequence + calibration + image library (§38–41)**
- [§38 Sequence file format + NINA import](#38-sequence-file-format--nina-json-import)
- [§39 Calibration frames + session-matching flats](#39-calibration-frames--session-metadata-driven-auto-flats)
- [§40 Captured-image library workflow](#40-captured-image-library-workflow)
- [§41 Mobile companion mode (iOS/Android)](#41-mobile-companion-mode-ios--android)

**Operational features (§42–44)**
- [§42 Hardware fault recovery](#42-hardware-fault-recovery-per-equipment)
- [§43 Backup + restore](#43-backup--restore)
- [§44 Real-time backup stream to desktop WILMA](#44-real-time-backup-stream-to-desktop-wilma)

**Polar alignment + notifications + mosaic + auto-cal (§45–48)**
- [§45 Polar alignment — iPolar-style loop](#45-polar-alignment--ipolar-style-continuous-loop)
- [§46 Notifications system](#46-notifications-system)
- [§47 Mosaic imaging (multi-panel)](#47-mosaic-imaging-multi-panel)
- [§48 Auto-flats and dark library](#48-auto-flats-and-dark-library-sequence-automation)

**API docs + analytics + diagnostics (§49–51)**
- [§49 API documentation serving (Swagger UI)](#49-api-documentation-serving)
- [§50 Session analytics + Stats dashboard](#50-session-analytics--stats-dashboard)
- [§51 Real-time acquisition diagnostics](#51-real-time-acquisition-diagnostics--smart-corrections)

**Hardware philosophy + a11y + privacy (§52–54)**
- [§52 Mount handling — Alpaca-only commitment](#52-mount-handling--alpaca-only-commitment--feature-detection)
- [§53 Accessibility (WCAG 2.2 AA)](#53-accessibility-wcag-22-aa-self-checked)
- [§54 Bug report submission + PII handling](#54-bug-report-submission--pii-handling)

**Forward-looking (§55–56)**
- [§55 Roadmap and permanent non-goals](#55-roadmap-and-permanent-non-goals)
- [§56 Migrating from NINA](#56-migrating-from-nina)

**API conventions (§60)**
- [§60 API conventions](#60-api-conventions)

**Mount safety + meridian flip + autofocus + dither + guider + discoverability (§57–59, §61–63)**
- [§57 Stop Mount + slew safety](#57-stop-mount--slew-safety)
- [§58 Meridian flip workflow](#58-meridian-flip-workflow)
- [§59 Autofocus — Smart Focus + Classic AF fallback](#59-autofocus--smart-focus--classic-af-fallback)
- [§61 Smart settings search](#61-smart-settings-search)
- [§62 Dither policy](#62-dither-policy)
- [§63 PHD2 lifecycle + profile/dark-library push](#63-phd2-lifecycle--profiledark-library-push)

**Live view + image stretching + concurrency + security (§64–67)**
- [§64 Live View / Loop Imaging](#64-live-view--loop-imaging)
- [§65 Image stretching pipeline + preview API](#65-image-stretching-pipeline--preview-api)
- [§66 Server concurrency model](#66-server-concurrency-model)
- [§67 Security model](#67-security-model)

---

## 0. Read this first — operating rules

1. **No questions.** If you would otherwise ask "which option do you prefer?", pick the option this document recommends. If silent, pick the option that minimizes diff size, record the call in the PR description (and in `design/API_CONTRACT.md` if it is a wire shape), and continue.
2. **No scope creep.** This is a *port + restructure*, not a redesign. The sequencer, equipment state machines, profile schema, coordinate math, plate-solver integration, PHD2 client, and image processing logic all come from NINA as-is. Do not "improve" working logic — just move it across the new boundary.
3. **No half-finished states.** Work on a per-PR feature branch cut from `master` (naming per §19.1, e.g. `phase/38k-13-focuser-mediator`); merge it back to `master` via PR. Each commit must leave the solution buildable for everything ported so far. (Workflow simplified 2026-06-02 — see §22 and PORT_DECISIONS 2026-06-02; the former `port/ara` integration branch is retired.)
4. **Cite when stuck.** When you genuinely cannot translate a construct, leave a `// TODO(port): <one sentence>` and a placeholder that compiles, open a GitHub issue with a `P1`–`P5` label for it, and move on. Sweep TODOs in Phase 15.
5. **Verify continuously.** After every phase, run the build + tests gate in §15. Do not start the next phase until the gate is green for everything completed so far.
6. **Commit cadence.** One commit per logical unit (one project converted, one endpoint implemented, one view ported). Commit messages: `port(<area>): <what>`. Never amend; always new commits. Never `--no-verify`.
7. **No upstream plugin compatibility.** ARA is a hard fork. The plugin SDK is **deferred — see the `P1`–`P5` issue backlog** — Phase 0.5 deletes the plugin loader and plugin browser UI entirely. Do not preserve any compatibility with NINA plugins.
8. **Full-auto operation.** You are running with auto-approve on. Hard git safety rails (§19) apply unconditionally — no force pushes, no `--no-verify`, no destructive ops outside the explicit deletion lists.
9. **Tag every phase boundary; open the PR; merge it; continue.** Per `design/COMMIT-PR-RULES.md`, the port ships as a sequence of PRs (each phase, plus sub-PRs within Phase 0.5 and Phase 12) cut from `master` and merged **directly back to `master`** — no integration branch. At the end of each phase or sub-phase, after the §15 gate is green: push the feature branch, open the PR, run the review poll-and-fix loop (see COMMIT-PR-RULES.md), and then, **immediately before the merge**, tag the PR's head with the tag-and-push sequence in §22.1 step 4 (the PR's head OID from `gh pr view --json headRefOid`, never `origin/<branch>` and never an unqualified `git tag`), which ends with the `git push origin <tag>` — the tag goes on last because §19.1 requires it on "the work being merged", and any review round that produces a fix commit moves that head (§22.1 step 4 already said "before merging the last PR of the phase"). A tagged PR merges with `--admin --merge`, never `--squash`, or the squash rewrites the head and strands the tag. Then **AI merges the PR** once the §19.1 merge-gate clears (all required CI checks green; review quiescent ≥3 min with no unresolved actionable findings; self-review against the phase scope clean), deleting the branch on merge. After merge, pull the updated `master` and continue to the next phase or sub-phase. Auto-continuation across sub-PRs within a phase happens automatically; between phases the same auto-continuation applies unless the user has explicitly paused.
10. **Quota interruption is normal.** When the model session hits its weekly limit and resumes, the first action is to read `git status`, the open PRs and the `P1`–`P5` issues to find out where to continue. See §20.

---

## 0.5. Design principles

Three pillars guide every UX decision in this document. Every section that follows should be re-readable through this lens — if a feature regresses against any of these principles, it's wrong even if it technically works.

1. **Better than NINA.** ARA imitates NINA's layout (§25) to make existing users feel at home, but every UX decision *beyond* layout is evaluated against "would a NINA user notice this is better?" If a decision lands merely equivalent to NINA, the bar isn't met. Areas where ARA must clearly beat NINA: settings discoverability (§61), real-time diagnostics (§51), session analytics (§50), calibration workflows (§39), mount safety (§57).

2. **AI-assisted design, native polish.** ARA's design is produced with AI collaboration, which lets us spend more time on UX coherence than NINA's solo-developer model could. We do **not** ship an AI assistant inside the initial release — we ship the *outcome* of using AI during design: better defaults, better discoverability, better wording, fewer half-finished surfaces, fewer abandoned settings panels.

3. **Robust capabilities, friendly surfaces.** All the power-user features (§35 safety policies, §39 calibration, §47 mosaics, §50 stats, §51 diagnostics, §57 mount safety, §58 meridian flip) ship in the initial release, but **finding them must be easy**. The §61 smart settings search makes every setting discoverable in under 10 seconds without prior knowledge of where it lives. PR review rule: a setting that isn't searchable doesn't merge.

The AI executing this port should reject its own work if a feature lands behind buried menus, vague labels, or "find the right tab" UX. Capability without discoverability is a regression against NINA, not an improvement.

---

## 1. Branch + tracking files

```bash
git fetch origin
git checkout master && git pull          # always branch from up-to-date master
git checkout -b phase/<N>-<short-name>   # e.g. phase/38k-13-focuser-mediator (§19.1 naming)
```

Three of the four tracking files this section created (`PORT_DECISIONS.md`, `PORT_TODO.md`, `PORT_PROGRESS.md`) served the port and were **retired on 2026-09-28** — open work is GitHub issues (`P1`–`P5` labels); the files are in git history (citation keys in `design/README.md`). The fourth, `design/API_CONTRACT.md`, is kept as the live wire-shape log. This playbook, `COMMIT-PR-RULES.md` and `design/README.md` are required by CI's Sanity job.

---

## 2. Target stack (locked — do not deviate)

### 2.1 Server (OpenAstroAra.Server)

| Concern | Value |
|---|---|
| Language | C# |
| Runtime | **.NET 10** (current LTS through Nov 2028) |
| Web framework | ASP.NET Core minimal API |
| Target frameworks | pure `net10.0` — no multi-targeting, no `-windows` anywhere |
| SDK pin | `global.json` pinning SDK 11.0.x with `rollForward: latestFeature`; the projects still target `net10.0`, so running tests or the daemon also needs the .NET 10 runtime |
| Hosting | Kestrel listening on configurable port (default **5555**), no reverse proxy. Overridable via `OPENASTROARA_PORT` env var or `appsettings.json`. mDNS advertises the actual bound port (§32.4). |
| Persistence | SQLite via `Microsoft.Data.Sqlite` 10.0.x for session/profile; FITS files on disk |
| Equipment | Decided in ADR 0003. `ASCOM.Alpaca.Components` 2.1.0+. |
| Guiding | PHD2 JSON-RPC client (existing NINA code, repointed to openastro-phd2) |
| Plate solving | ASTAP external process (cross-platform binary) |
| Image format | FITS via existing NINA codecs; preview JPEGs generated server-side via **OpenCvSharp4** (replaces `System.Drawing.Common` which doesn't work on Linux ARM64 — see §26) |
| Logging | Serilog (already in NINA) → file sink at `/var/log/openastroara/` (Linux) |
| Discovery | mDNS announce `_openastroara._tcp.local` via `Zeroconf` NuGet |
| Deployment | systemd service `openastroara-server.service`, runs as `openastroara` user |
| Target hardware | RPi 4 (4GB+) or Pi 5 (any), ARM64 Linux (Raspberry Pi OS / Debian **Trixie or newer**, see §13.1; Bookworm's glibc 2.36 is too old for the §14e natives and the .deb refuses to install there). Also runs on x64 Linux for development. |
| Inherited from NINA | `Core`, `Astrometry`, `Profile`, `Image`, `Equipment`, `Sequencer`, `Platesolving` |
| Deleted from NINA | main `NINA` (WPF host), `NINA.WPF.Base`, `NINA.CustomControlLibrary`, `NINA.MGEN`, `NINA.Plugin`, `NINA.Setup`, `NINA.SetupBundle`, `nikoncswrapper`, all vendor SDK folders, DirectShow webcam code |

### 2.2 Client (OpenAstroAra.Client)

| Concern | Value |
|---|---|
| Language | Dart |
| Framework | Flutter stable, **pinned via `client/openastroara_client/.flutter-version`** (3.27.x at port time, 2026-05-23; bumped weekly by `check-flutter.yml`, so the number is not restated here). Pin enforced by that file + `pubspec.yaml`'s `environment.flutter:` constraint. CI uses `subosito/flutter-action` with the version-from-file pattern. Auto-PR upgrade workflow per §12.1 (`.github/workflows/check-flutter.yml`) mirrors the OpenCvSharp4 + Alpaca simulator pinning pattern (weekly check; opens PR on new stable; major-version bumps need manual review). |
| Target platforms | macOS, iOS, Android, Windows, Linux desktop |
| HTTP client | `dio` (supports interceptors and progress callbacks for image downloads) |
| WebSocket | `web_socket_channel` |
| State management | Riverpod |
| API client | generated from server's OpenAPI spec via `openapi_generator` |
| mDNS discovery | `multicast_dns` plugin (cross-platform) |
| Secure storage | `flutter_secure_storage` reserved for future remote-access tokens (§67.4); not used in the initial release |
| File picker | `file_picker` plugin |
| Image rendering | Flutter's built-in `Image` widget for JPEG previews; FITS handled by a Dart FITS package (or inline parser if no suitable package exists) |
| Build outputs | macOS `.app` + `.dmg`, iOS `.ipa`, Android `.apk`/`.aab`, Windows `.exe`/`.zip`, Linux `.tar.gz` + `.deb`/`.rpm`/Arch packages (§75.4) |
| App icons | placeholder during AI port; user supplies real assets pre-release |

### 2.3 Wire protocol

| Concern | Value |
|---|---|
| Transport | HTTP/1.1 over TCP (decided in ADR 0005) |
| Encoding | JSON for ops; JPEG bytes for image previews; FITS bytes for full-frame downloads |
| Operations | REST endpoints under `/api/v1/...` |
| Live updates | WebSocket at `/api/v1/stream` — server pushes sequence progress, frame complete, log lines, equipment state changes |
| Authentication | Decided in ADR 0005. |
| Discovery | mDNS service type `_openastroara._tcp.local`; TXT records expose version, hostname, port |
| Contract | OpenAPI 3.1 spec at `OpenAstroAra.Server/openapi.yaml` — source of truth; Dart client and server-side validation both derive from it |

---

## 3. Phased plan (execute strictly in order)

```
Phase 0.5 — Fork hygiene + project demolition
            §4, §17, §18 (decisions) — rename, license headers, delete WPF/plugins/vendor SDKs/WiX/WebView2/MGEN/COM
            **Split into 16 sub-PRs (0.5a–0.5p) per `design/COMMIT-PR-RULES.md`** — DELETE before RENAME pattern, each sub-PR
            keeps each review tractable. (The original ≤200-file target was CodeRabbit's free-tier cap;
            that reviewer is gone and COMMIT-PR-RULES.md relaxed the size rule on 2026-06-09 — bundle
            related work when it reads as one logical change.) See COMMIT-PR-RULES.md for the full mapping. Order:
            0.5a (delete WPF UI) → 0.5b (delete MGEN/nikoncswrapper/WiX/Plugin) → 0.5c (delete vendor SDKs, may sub-split) →
            0.5d (delete ASCOM COM) → 0.5e (delete WebView2 refs) → 0.5f (strip Stefan branding + license headers) →
            0.5g–0.5n (project renames: Core → Astrometry → Profile → Image → Equipment → Sequencer → PlateSolving → Test) →
            0.5o (rename solution + global identifiers) → 0.5p (.NET 10 bump; may absorb Phase 1).
Phase 1   — Bump non-UI projects to .NET 10
            §5 (may be absorbed into 0.5p per COMMIT-PR-RULES.md)
Phase 2   — Equipment layer to Alpaca-only
            §6, §52 (Alpaca-only philosophy)
Phase 3   — Repoint PHD2 client at openastro-phd2
            §7
Phase 4   — Create OpenAstroAra.Server (ASP.NET Core skeleton)
            §8, §29 (storage config flow, USB-mandatory), §31 (time-sync foundation)
Phase 5   — Define API contract + OpenAPI spec + Swagger UI
            §9, §38 (sequence schema), §49 (Swagger UI)
Phase 6   — Equipment endpoints + fault detection + dew/switch handling
            §6, §42 (per-equipment fault recovery), §45 (polar alignment endpoints)
Phase 7   — Sequence endpoints + calibration + mosaic + auto-flats prompt
            §38, §39, §47, §48
Phase 8   — Image endpoints + previews + composite quality score + real-time diagnostics monitor loop
            §40 (server side), §44 (backup stream queue), §50.10 (composite score), §51 (diagnostic loop)
Phase 9   — Log/status endpoints + WebSocket stream + notifications + Stats endpoints
            §46, §50 (server-side analytics), §28 (recovery)
Phase 10  — Server smoke test on Linux x64 + ARM64
            §11, gate checks for all server-side endpoints + linux-arm64 publish
Phase 11  — Flutter client scaffold + first-run + server connect + handshake + a11y baseline
            §12, §30, §53 (a11y from the start; StatusIndicator widget)
Phase 12  — Flutter views: app shell + all main tabs (Imaging, Planning, Sequencer, Image Library, Stats, Settings)
            — Planning = merged Sky Atlas + Framing (PORT_DECISIONS §36/§25.5, 2026-06-15)
            §25, §36 (Planning: Sky Atlas on the embedded Stellarium Web Engine + Framing; its Data Manager design is historical), §37 (wizard), §40 (image library UI), §50 (Stats dashboard UI),
            §51 (Health Indicator + Diagnostic Panel UI), §41 (Companion Mode: Simple Mode on phones),
            §32 (disconnect modal), §35 (safety UI), §54 (bug report flow), §61 (smart settings search),
            §63 (PHD2 settings), §64 (Live View UI), §65 (stretch picker + manual sliders)
            **Split into 8 sub-PRs (12a–12h) per `design/COMMIT-PR-RULES.md` — see that doc for the full mapping table.**
            Order: 12a (shell) → 12b (wizard) → 12c–12g (independent feature tabs, any order) → 12h (Settings + search registry, last to consolidate).
Phase 13  — Image preview pipeline end-to-end (server JPEG gen + client display + pinch-zoom)
            §12.5, §40.2
Phase 14  — Tests + GitHub Actions CI matrix
            §14, §14.3
Phase 15  — TODO sweep + RPi smoke test + first release (now a beta: docs/RELEASES.md)
            §22, docs/DEPLOY.md + README written, .deb published, .dmg/.exe on GitHub Releases, Linux packages per §75.4 (desktop only per §18.G; mobile deferred — see the `P1`–`P5` issue backlog)
```

**Sub-PR rhythm (Phase 0.5 + Phase 12):** Each sub-PR is opened as a separate GitHub PR targeting `master`. AI runs `scripts/pre-pr-check.sh` (§14.4) → opens PR with screenshots if user-visible UI changed → review poll-and-fix loop runs (per COMMIT-PR-RULES.md) → PR merges to `master` (branch deleted) → AI pulls updated `master` and starts the next sub-PR automatically.

Do **not** start Phase N+1 until Phase N (and all its sub-PRs) passes the §15 gate AND has been merged into `master`.

**Cross-cutting work:** distribution path (§34 .deb on apt.openastro.net) is set up during Phase 14 CI. Documentation (docs/DEPLOY.md, NOTICE.md, README, MOUNT_TIPS.md) is written incrementally during the relevant phases — the AI updates docs as each feature lands, not at the end. Migration guide (§56) is written during Phase 15.

---

## 4. Phase 0.5 — Fork hygiene + project demolition

### 4.1 Project rename

1. Rename every kept `NINA.X` csproj file and directory to `OpenAstroAra.X` (mapping below).
2. `NINA.sln` → `OpenAstroAra.sln` with all new paths.
3. Global namespace rename `NINA.X` → `OpenAstroAra.X` in every `.cs` file via bulk find-replace.
4. Update assembly name, root namespace, `AssemblyTitle` in each csproj.
5. `NINA.sln.licenseheader` → `OpenAstroAra.sln.licenseheader`.

Kept-project mapping:

| Old | New |
|---|---|
| `NINA.Core` | `OpenAstroAra.Core` |
| `NINA.Astrometry` | `OpenAstroAra.Astrometry` |
| `NINA.Profile` | `OpenAstroAra.Profile` |
| `NINA.Image` | `OpenAstroAra.Image` |
| `NINA.Equipment` | `OpenAstroAra.Equipment` |
| `NINA.Sequencer` | `OpenAstroAra.Sequencer` |
| `NINA.PlateSolving` | `OpenAstroAra.PlateSolving` |
| `NINA.Test` | `OpenAstroAra.Test` |

Build must succeed after rename on Windows (`dotnet build OpenAstroAra.sln -c Debug`). WPF UI is still present at this point — only renaming.

Commit: `port(fork): rename NINA.* projects and namespaces to OpenAstroAra.*`.

### 4.2 Delete WPF UI + irrelevant projects

Delete unconditionally:

- `NINA/` (main WPF project — App.xaml, MainWindow, all Views/ViewModels, `NINA/Resources/`)
- `NINA.WPF.Base/`
- `NINA.CustomControlLibrary/`
- `NINA.Plugin/`
- `NINA.MGEN/`
- `NINA.Setup/`, `NINA.SetupBundle/` (WiX)
- `nikoncswrapper/`
- All per-vendor folders under `OpenAstroAra.Equipment/SDK/CameraSDKs/` (Canon, Nikon, ZWO/ASI, QHY, Atik, PlayerOne, Altair, Touptek, FLI, SBIG, Omegon, Meade DSI, DirectShow webcams)
- All `NINA/External/<vendor>/` folders containing bundled DLLs
- `Accord.Imaging/` — audit first; if anything kept truly references it, vendor only the specific source files needed and delete the rest. *(Audited and deleted in #1386: nothing referenced it; the three Accord.Math/Statistics calls were replaced by System.Numerics, a twelve-line interpolation and Box-Muller.)*

For each deleted equipment device class, **leave the abstraction interface** (`ICamera`, `ITelescope`, `IFocuser`, `IFilterWheel`, `IRotator`, `IFlatPanel`, `ISwitch`, `IWeatherData`, `IDome`, `ISafetyMonitor`, `IGuider`) intact in `OpenAstroAra.Equipment` — only concrete implementations are deleted. *(Superseded for `ICamera`, `ITelescope`, `IFocuser`, `IFilterWheel`, `IRotator`, `IWeatherData` and `ISafetyMonitor`: nothing used them, and #1546 deleted them. Also for `IFlatPanel` (in the code `IFlatDevice`), deleted under #1545.)*

Update `OpenAstroAra.sln` to remove deleted project references.

Commit: `port(demolish): delete WPF UI, vendor SDKs, MGEN, WiX, plugin host`.

### 4.3 Strip Stefan branding

- Any hardcoded `nighttime-imaging.eu` URLs → `github.com/open-astro/openastro-ara`
- "NINA"/"N.I.N.A." in remaining log lines, config paths, exception messages → "OpenAstro Ara"
- Patreon/donate references → delete
- `crowdin.yml` → delete; non-English `Locale.*.resx` → delete (English-only, §18.E)
- Sectigo cert thumbprint + `signtool` invocation → delete
- `AstrophotographyBuddy_TemporaryKey.pfx` → delete
- Logo files (`Logo_Nina.ico`, splashes) → delete; server has no UI

Commit: `port(fork): strip Stefan branding, swap URLs to open-astro`.

### 4.4 License headers

Per §17.3, append the Open Astro copyright line on every modified file. MPL header stays. Stefan's existing copyright line stays.

### 4.5 Phase 0.5 gate

Before tagging `phase-0.5-complete`:

- `dotnet build OpenAstroAra.sln -c Debug` succeeds (kept projects build; deleted ones gone).
- `OpenAstroAra.sln` does not reference deleted projects.
- No "NINA" / "N.I.N.A." in user-visible strings in kept projects (verify with `grep`).
- `LICENSE.txt`, `COPYING`, `AUTHORS` unchanged. `NOTICE.md` exists at repo root.
- Previously-passing tests in `OpenAstroAra.Test` still pass (tests that depended on deleted WPF code are deleted, not skipped).
- `bin/Debug/` contains no vendor SDK DLLs, `nikoncswrapper.dll`, MGEN binaries, or WPF assemblies.

### 4.6 `.gitignore` rewrite (Phase 0.5o sub-PR scope)

NINA's `.gitignore` was tailored to a Visual Studio + WiX + ClickOnce + Windows-only workflow with no Flutter. ARA's `.gitignore` adds Flutter cache paths + ARA-specific outputs + tool caches and drops the Windows-specific patterns no longer relevant.

Phase 0.5o sub-PR (rename solution + global identifiers) is the natural home — it already touches solution-level files. The complete replacement contents:

```gitignore
# === Build outputs ===
**/bin/
**/obj/
**/publish/
**/AppPackages/
**/*.dll.config
**/*.pdb
**/*.user
**/*.suo
**/.vs/
**/*.cache

# === .NET tool / SDK caches ===
.dotnet/
.nuget/
**/global.json.lock
**/project.lock.json

# === Flutter / Dart ===
client/openastroara_client/.dart_tool/
client/openastroara_client/build/
client/openastroara_client/.flutter-plugins
client/openastroara_client/.flutter-plugins-dependencies
client/openastroara_client/.packages
client/openastroara_client/pubspec.lock  # NOT ignored — keep for reproducibility (un-comment to ignore)
client/openastroara_client/ios/Pods/
client/openastroara_client/android/.gradle/
client/openastroara_client/android/local.properties
client/openastroara_client/linux/flutter/ephemeral/
client/openastroara_client/macos/Flutter/ephemeral/
client/openastroara_client/windows/flutter/ephemeral/
client/openastroara_client/web/  # not built in the initial release per §18.G

# === ARA-specific runtime + dev paths ===
/publish/
/artifacts/
/coverage/
OpenAstroAra.Server/openapi.yaml.bak
OpenAstroAra.Test/fixtures/alpaca-simulators/      # auto-downloaded per §14.5.1
OpenAstroAra.Test/TestResults/

# === Editor / IDE ===
.vscode/*
!.vscode/settings.json       # commit project-level settings
!.vscode/extensions.json     # commit recommended extensions
!.vscode/launch.json         # commit shared launch configs
.idea/                       # JetBrains Rider — wholesale ignored
*.iml
*.swp
*.swo
*~

# === macOS / Linux / Windows OS files ===
.DS_Store
Thumbs.db
desktop.ini

# === Secrets (per §19.4 safety) ===
*.pfx
*.key
*.pem
*.env
appsettings.Secrets.json
secrets.dart

# === Logs / runtime state (per §29.9) ===
*.log
*.log.*.gz
*.tmp
*.bak

# === Local dev databases ===
*.db-journal
*.db-wal
*.db-shm

# === Removed-during-port artifacts (Phase 0.5 cleanup) ===
# These directories no longer exist but ignore patterns
# remain to catch any stray reintroduction:
WiX/
**/MGEN/
**/nikoncswrapper/
**/Setup/
```

**Notes for Phase 0.5o sub-PR:**

- Replace NINA's existing `.gitignore` wholesale (don't append)
- Run `git status` after to verify no previously-tracked files become untracked (an existing tracked file matching a new pattern keeps tracking; the pattern only affects untracked-future-additions)
- If any tracked file should be removed AND ignored, do a separate explicit `git rm --cached <path>` step (don't conflate "stop tracking" with "ignore future")
- `OpenAstroAra.Test/fixtures/alpaca-simulators/` is gitignored per §14.5.1 — the simulators are CI-downloaded at job start, not committed
- `pubspec.lock` is intentionally NOT ignored — committed for reproducible Flutter builds (matches Dart's recommendation for apps; libraries differ but ARA is an app)

---

## 5. Phase 1 — Bump non-UI projects to .NET 10

1. Pin SDK with `global.json` at repo root:
   ```json
   {
     "sdk": {
       "version": "10.0.100",
       "rollForward": "latestFeature"
     }
   }
   ```
   (Use whatever 10.0.x is current — `dotnet --list-sdks`.)

2. Every kept `OpenAstroAra.*.csproj`:
   - `<TargetFramework>net8.0-windows</TargetFramework>` → `<TargetFramework>net10.0</TargetFramework>`
   - `<TargetFramework>net8.0</TargetFramework>` → `<TargetFramework>net10.0</TargetFramework>`
   - Delete `<UseWPF>`, `<UseWindowsForms>`, `<ImportWindowsDesktopTargets>`, `<EnableWindowsTargeting>`.

3. Bump every `Microsoft.Extensions.*` and `System.*` package from 8.0.x to 10.0.x (`dotnet list package --outdated` finds them):
   - `Microsoft.Extensions.DependencyInjection` 8.0.1 → 10.0.x
   - `System.Drawing.Common` 8.0.10 → 10.0.x
   - `System.Runtime.Caching` 8.0.1 → 10.0.x
   - `System.IO.Ports` 8.0.0 → 10.0.x
   - `System.ComponentModel.Composition` 8.0.0 → 10.0.x
   - `System.Management` → **delete** (WMI; not needed post-§4.2)
   - `System.Data.SQLite` → switch to `Microsoft.Data.Sqlite` 10.0.x (actively maintained, ARM64-native)

4. Verify cross-platform: `dotnet restore && dotnet build OpenAstroAra.sln -c Debug` on Windows, macOS, Linux ARM64.

5. Run tests. Fix any analyzer escalations or obsoleted APIs.

Commit: `port(net10): bump all projects to net10.0; add global.json`.

---

## 6. Phase 2 — Equipment to Alpaca-only

Decided in ADR 0003; this section is how the port did it.

### 6.1 Csproj

`OpenAstroAra.Equipment/OpenAstroAra.Equipment.csproj`:

```xml
<PropertyGroup>
  <TargetFramework>net10.0</TargetFramework>
</PropertyGroup>

<ItemGroup>
  <PackageReference Include="ASCOM.Alpaca.Components" Version="2.1.0" />
  <PackageReference Include="ASCOM.Alpaca.Device" Version="2.1.0" />
  <PackageReference Include="ASCOM.Tools" Version="2.1.0" />
</ItemGroup>
```

Remove `ASCOM.Com.Components` if present. Delete `#if WINDOWS` blocks.

### 6.2 Provider

```csharp
public interface IEquipmentProvider {
    string Id { get; }              // "alpaca"
    string DisplayName { get; }     // "ASCOM Alpaca"
    Task<IReadOnlyList<DiscoveredDevice>> DiscoverAsync(DeviceType type, CancellationToken ct);
    Task<T> ConnectAsync<T>(DiscoveredDevice device, CancellationToken ct) where T : class;
}
```

Single impl: `AlpacaEquipmentProvider`. Uses `AlpacaDiscovery` for broadcast UDP on port 32227. Hands out typed proxies from `ASCOM.Alpaca.Components`.

### 6.3 Strip COM call sites

Find and delete every `ASCOM.Com`, `ASCOM.DriverAccess` (COM path), `Marshal.GetActiveObject` reference in `OpenAstroAra.Equipment`. Replace device-instantiation paths with Alpaca equivalents.

Commit: `port(equipment): collapse to Alpaca-only`.

---

## 7. Phase 3 — PHD2 client repoint

Existing PHD2 client at `OpenAstroAra.Equipment/Equipment/MyGuider/PHD2/` speaks PHD2's JSON-RPC over TCP. openastro-phd2 preserves the protocol; minimal change:

- Default host: keep `localhost:4400`. Server runs on Pi; PHD2 typically runs on same or sibling Pi.
- On connect: call `get_app_state`, log version. If response identifies as openastro-phd2, log "Connected to openastro-phd2 vX on Linux."

Commit: `port(equipment): default PHD2 client to openastro-phd2`.

---

## 8. Phase 4 — OpenAstroAra.Server scaffold

```bash
dotnet new web -n OpenAstroAra.Server -f net10.0
```

`OpenAstroAra.Server.csproj`:

```xml
<Project Sdk="Microsoft.NET.Sdk.Web">
  <PropertyGroup>
    <TargetFramework>net10.0</TargetFramework>
    <Nullable>enable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>

  <ItemGroup>
    <ProjectReference Include="..\OpenAstroAra.Core\OpenAstroAra.Core.csproj" />
    <ProjectReference Include="..\OpenAstroAra.Astrometry\OpenAstroAra.Astrometry.csproj" />
    <ProjectReference Include="..\OpenAstroAra.Profile\OpenAstroAra.Profile.csproj" />
    <ProjectReference Include="..\OpenAstroAra.Image\OpenAstroAra.Image.csproj" />
    <ProjectReference Include="..\OpenAstroAra.Equipment\OpenAstroAra.Equipment.csproj" />
    <ProjectReference Include="..\OpenAstroAra.Sequencer\OpenAstroAra.Sequencer.csproj" />
    <ProjectReference Include="..\OpenAstroAra.PlateSolving\OpenAstroAra.PlateSolving.csproj" />
  </ItemGroup>

  <PropertyGroup>
    <!-- AOT mode per §71 -->
    <PublishAot>true</PublishAot>
    <InvariantGlobalization>true</InvariantGlobalization>
  </PropertyGroup>

  <ItemGroup>
    <PackageReference Include="Microsoft.AspNetCore.OpenApi" Version="10.0.*" />
    <PackageReference Include="Scalar.AspNetCore" Version="2.*" />  <!-- AOT-friendly Swagger UI replacement per §71.3 -->
    <PackageReference Include="Microsoft.EntityFrameworkCore.Sqlite" Version="10.0.*" />
    <PackageReference Include="Microsoft.Data.Sqlite" Version="10.0.*" />
    <PackageReference Include="Serilog.AspNetCore" Version="9.*" />
    <PackageReference Include="Zeroconf" Version="3.*" />
  </ItemGroup>
</Project>
```

`Program.cs` skeleton — translate NINA's `CompositionRoot` DI registrations per §8.1 mapping table below (NOT a verbatim port). Wires CORS (§60.7.1), WebSocket support, mDNS announce, exception middleware (§73), Serilog enrichment, AraJsonContext (§71.2). No auth middleware (per §67). Endpoints are mapped in subsequent phases.

Commit: `port(server): scaffold OpenAstroAra.Server with translated DI registrations`.

### 8.1 DI registration mapping — NINA CompositionRoot → ASP.NET Core

NINA's `CompositionRoot.cs` is deeply WPF-entangled (UI VMs, dispatcher-affinity mediators, app-lifecycle services, plugin loaders). It cannot be ported verbatim. The mapping below shows fate of each major registration. **Lifetime translation rule:** WPF singletons become ASP.NET Core singletons; WPF-thread-affinity services must be made thread-safe (typically via `Channel<T>` for event flow or `ConcurrentDictionary` for state); UI VMs are dropped wholesale; per-request scoped services are introduced only where state is genuinely request-scoped (which is rare — most ARA state is session-scoped, served by singletons).

**Equipment mediators → services (UI-thread-affinity removed):**

| NINA registration | ARA fate | ARA lifetime | Notes |
|---|---|---|---|
| `ICameraMediator` | Replace with `ICameraService` | Singleton | UI-callbacks (`OnImageReceived`, etc.) become `Channel<CameraEvent>` consumed by WS broadcaster |
| `ITelescopeMediator` | → `ITelescopeService` | Singleton | Same channel pattern; slew progress + park/unpark events |
| `IFocuserMediator` | → `IFocuserService` | Singleton | Move-complete + temp-comp events |
| `IFilterWheelMediator` | → `IFilterWheelService` | Singleton | Filter-change events |
| `IRotatorMediator` | → `IRotatorService` | Singleton | Mech-vs-sky angle events |
| `IDomeMediator` | → `IDomeService` | Singleton | Slew + park events |
| `ISwitchMediator` | → `ISwitchService` | Singleton | Value-changed + value-mismatch events (per §42.4 tolerance) |
| `IWeatherDataMediator` / `IObservingConditionsMediator` | → `IObservingConditionsService` | Singleton | Reading events + unsafe transitions for §35 safety policy |
| `ISafetyMonitorMediator` | → `ISafetyMonitorService` | Singleton | Safe/unsafe state |
| `IFlatDeviceMediator` | → `IFlatDeviceService` | Singleton | Cover + light events for §48 |
| `IGuiderMediator` | → `IGuiderService` | Singleton | Wraps PHD2 JSON-RPC per §63; calibration + guide-step + dither events (interface retired, #1545: `IGuiderRole` and `IGuiderPort`) |

**Domain services — kept (most are already thread-safe):**

| NINA registration | ARA fate | ARA lifetime | Notes |
|---|---|---|---|
| `IProfileService` | Keep | Singleton | Already thread-safe in NINA; profile load/save + change events become `Channel<ProfileEvent>` |
| `IDeepSkyObjectSearchVM` → `IDeepSkyObjectSearchService` | Rename + keep | Singleton | Drop the VM suffix; pure query logic |
| `IFramingAssistantVM` → `IFramingAssistantService` | Rename + keep core; drop UI bits | Singleton | Coordinate math kept; WPF panel painting dropped |
| `IPlateSolverFactory` | Keep | Singleton | Already a factory; just ASTAP impl per §18.I |
| `IImageDataFactory` | Keep | Singleton | OpenCvSharp4 path per §26; FITS via §72 cfitsio |
| `IExposureDataFactory` | Keep | Singleton | Pure data shaping |
| `IImageHistoryVM` → `IFrameRepository` | Rename + reimplement against EF Core | Singleton | EF Core DbContext-backed per §28.14 |
| `ISequenceMediator` | → `ISequenceService` | Singleton | Decouple from WPF threading; sequencer engine kept |
| `IApplicationStatusMediator` | → `IServerStatusService` | Singleton | Translates inherited "app status" concept to server-state per §60.4 |
| `INighttimeCalculator` | Keep | Singleton | Pure math (twilight, moon phase) |
| `IAstrometryMath` / `IDeepSkyObjectCacheService` | Keep | Singleton | Pure |
| `IFileNameRecognizer` | Keep | Singleton | Pure; used by NINA file-import for §40 library |

**Services renamed + lifetime-adjusted (WPF context removed):**

| NINA registration | ARA fate | ARA lifetime | Notes |
|---|---|---|---|
| `IImagingMediator` | → `ICaptureOrchestratorService` | Singleton | UI-coupling stripped; channel-based progress events |
| `IPlanetariumMediator` | → `IPlanetariumService` | Singleton | Tonight's Sky + planetarium integration per §36 |
| `IDeepSkyObjectSearchSyncBehavior` | Drop | — | WPF binding mechanism; replaced by API endpoint |
| `ITwoPointPolarAlignmentVM` | Drop | — | TPPA removed per §45 (replaced with iPolar-style continuous loop) |

**Dropped entirely (WPF / UI / plugin only):**

| NINA registration | Why dropped |
|---|---|
| `IApplicationMediator` | WPF app-lifecycle; no equivalent in headless server |
| `IPluginProvider` / `IPluginLoader` | Plugin SDK deferred — see the `P1`–`P5` issue backlog per §18.B |
| All `*ViewModel` / `*VM` classes | UI layer; replaced by REST + WS event API |
| `IDockManager` | AvalonDock layout; N/A (Flutter client) |
| `IInputDialogService` / `IDialogService` | UI modal services; client handles modals |
| `INotificationManager` (WPF toast) | Replaced by `INotificationService` writing to §46 in-app notification feed (Singleton) |
| `IThemeManager` | UI theming; Flutter handles per §25 |
| `ITabService` | UI tab routing; N/A |
| `IUpdateCheckService` (WPF in-app updater) | Dropped per §18.A; replaced by §33 WILMA-push + §34 apt |
| `IWebProxyService` | Dropped; ARA doesn't make outbound HTTP calls in the initial release (per §18.C local-only telemetry) |

**Added net-new for ARA (no NINA equivalent):**

| ARA registration | Lifetime | Purpose |
|---|---|---|
| `IWsBroadcaster` | Singleton | WebSocket connection registry + event fan-out per §60.9 |
| `IWsEventChannel` | Singleton | `Channel<AraWsEvent>` aggregating events from all sources |
| `IAraDbContext` (`AraDbContext`) | Scoped (per-request) | EF Core context per §28.14; AOT-friendly via compiled model |
| `IBackupStreamService` | Singleton | §44 real-time backup stream |
| `IDiagnosticsService` | Singleton | §51 real-time acquisition diagnostics |
| `IServerStateSnapshotService` | Singleton | §60.4 hydration snapshot |
| `IMigrationService` | Singleton | §28.14 EF Core migration runner + pre-migration backup pipeline |
| `IFitsImageService` | Singleton | §72 cfitsio wrapper |
| `ISmartSettingsSearchService` | Singleton | §61 settings search registry |
| `INotificationService` | Singleton | §46 in-app feed (different shape from NINA's WPF `INotificationManager`) |
| `IShareExportService` / `IShareImportService` | Singleton | §70 profile/sequence sharing |
| `IDataManagerService` | Singleton | §36.2 sky-data downloader |
| `ISdNotifyWatchdog` | Singleton | §13 systemd watchdog heartbeat hosted-service |
| `ISequenceLockService` | Singleton | §34.7 sequence.lock writer |

**Background workers (registered as `IHostedService` per §66):**

| Worker | Lifetime | Purpose |
|---|---|---|
| `ImageProcessorWorker` | HostedService | §66.1 single image-processor worker; consumes capture pipeline |
| `AltStretchWorker` | HostedService | §65 alt-stretch generation |
| `DiagnosticsWorker` | HostedService | §51 per-frame diagnostics enrichment |
| `BackupStreamWorker` | HostedService | §44 backup-stream consumer |
| `NotificationDispatchWorker` | HostedService | §46 notification dispatch + quiet-hours enforcement |
| `WsEventDispatchWorker` | HostedService | drains `IWsEventChannel` to connected `IWsBroadcaster` clients |
| `SdNotifyWatchdogWorker` | HostedService | pings `sd_notify("WATCHDOG=1")` every 30 s per §13 |
| `LogRotationPressureMonitor` | HostedService | watches /var/log/openastroara/ disk free per §29.9 |
| `StatsAggregationWorker` | HostedService | §50 materialized daily aggregates |

**AOT compatibility check:** the built-in `Microsoft.Extensions.DependencyInjection` container is AOT-friendly per §71.5. All registrations use explicit `services.AddSingleton<TInterface, TImpl>()` calls — no `services.Scan(...)` auto-discovery (would break AOT trimming). Hosted services use `services.AddHostedService<TImpl>()`.

**Lifetime mismatch detection (test gate):** §14.1 adds a unit test that builds the DI container at startup + asserts every registered type's `ServiceLifetime` matches the table above. Catches accidental scope drift during Phase 4-9 refactors.

**Commit (Phase 4):** the §8.1 mapping is implemented in `OpenAstroAra.Server/Program.cs`'s service registration block; commit message `port(server): translate CompositionRoot DI per §8.1 mapping`.

---

## 9. Phase 5 — API contract

Hand-write `OpenAstroAra.Server/openapi.yaml`. Endpoint groups:

| Group | Path prefix | Purpose |
|---|---|---|
| Server | `/api/v1/server` | Version, capabilities, handshake, current state summary |
| Equipment | `/api/v1/equipment/discover/{type}` + `/api/v1/equipment/{type}/{connect,disconnect,...}` | Discovery uses the explicit `/discover/` segment so it does not collide at depth 2 with the per-device literal-name groups (`camera`, `telescope`, etc.) used for connect/disconnect + per-device operations |
| Sequence | `/api/v1/sequence` | Load JSON, validate, start/pause/resume/abort, status |
| Image | `/api/v1/image` | List frames, download FITS, request preview JPEG |
| Log | `/api/v1/log` | Recent log lines |
| Stream | `/api/v1/stream` | Single WebSocket for live updates |

**Auth:** none in the initial release per §67 (trusted-LAN posture matching ASCOM Alpaca + ZWO ASIAir). All endpoints open. No `X-OpenAstroAra-Token` header, no rate limiting on auth attempts, no `/api/v1/server/handshake` token-validation endpoint. a planned remote-access mode (§67.4, ROADMAP) re-adds opt-in TLS + token auth for over-internet deployments.

**Versioning:** URL versioning (`/api/v1/...`). Within v0.x, breaking changes within `/api/v1/` permitted and documented in `design/API_CONTRACT.md`.

**WebSocket protocol:** client connects without auth (per §67). Server sends JSON `{ "type": "equipment.state" | "sequence.progress" | "log.line" | "frame.complete" | ..., "ts": "...", "payload": {...} }`. Client may send `{"type":"subscribe","channels":["log","frames"]}` to filter. Default: all channels.

Commit: `port(api): define OpenAPI v1 contract`.

---

## 10. Phases 6–9 — Implement endpoints

Each phase implements one endpoint group. Pattern per endpoint (universal — applies to every row in every per-phase table below):

1. Add route in the appropriate `Map*Endpoints` extension.
2. Inject the existing NINA service that owns the underlying state (e.g., `IEquipmentMediator` → rename to `IEquipmentService`, drop the UI-flavored "Mediator" naming).
3. Map request DTOs to internal types; map internal types back to response DTOs. DTOs live in `OpenAstroAra.Server/Contracts/`.
4. Register every DTO in `AraJsonContext` per §71.2 (build will fail otherwise under AOT).
5. Hook progress/state-change events into the WebSocket broadcaster per §60.9 wire protocol.
6. Write a `WebApplicationFactory`-based integration test in `OpenAstroAra.Test` (per §14.1).
7. Update `openapi.yaml` (auto-regenerated from endpoint metadata per §71.3 code-first; CI gates on no-diff).

Commit per endpoint group: `port(api): equipment endpoints`, etc.

The per-phase tables below are the **completeness reference** — each row's endpoint + DTO + WS events must be implemented + tested before the phase gate passes (§15 extended with per-phase row-counting check).

### 10.6 Phase 6 — Equipment endpoints + fault detection

Wraps every Alpaca equipment type ARA supports (per §52, §68). Cross-refs §6 (provider model), §42 (fault recovery), §45 (polar align), §57 (Stop Mount + safety-speed slews).

| NINA service | REST endpoint base | DTO type(s) | WS events | Governing §X |
|---|---|---|---|---|
| `ICameraMediator` | `/api/v1/equipment/camera/{n}` | `CameraDto`, `CameraStateDto`, `ExposureRequestDto`, `ExposureResponseDto` | `equipment.camera.{connected,disconnected,state,error}`, `capture.{started,progress,complete,aborted}` | §6, §42, §28 |
| `ITelescopeMediator` | `/api/v1/equipment/telescope/{n}` | `TelescopeDto`, `SlewRequestDto`, `ParkRequestDto` | `equipment.telescope.{connected,disconnected,state,error}`, `mount.{slewing,settled,parked,unparked,abort_requested}` | §6, §42, §57, §58 |
| `IFocuserMediator` | `/api/v1/equipment/focuser/{n}` | `FocuserDto`, `FocuserMoveRequestDto` | `equipment.focuser.{connected,disconnected,state,error}`, `focuser.{moving,settled,backlash_compensating}` | §6, §59 |
| `IFilterWheelMediator` | `/api/v1/equipment/filterwheel/{n}` | `FilterWheelDto`, `FilterChangeRequestDto` | `equipment.filterwheel.{connected,disconnected,state,error}`, `filterwheel.{rotating,settled}` | §6, §42 |
| `IRotatorMediator` | `/api/v1/equipment/rotator/{n}` | `RotatorDto`, `RotatorMoveRequestDto` | `equipment.rotator.{connected,disconnected,state,error}`, `rotator.{moving,settled}` | §6, §47 |
| `IDomeMediator` | `/api/v1/equipment/dome/{n}` | `DomeDto`, `DomeSlewRequestDto` | `equipment.dome.{connected,disconnected,state,error}`, `dome.{slewing,settled,parked}` | §6 |
| `ISwitchMediator` | `/api/v1/equipment/switch/{id}` | `SwitchDto`, `SwitchValueRequestDto` | `equipment.switch.{connected,disconnected,state,error}`, `switch.{value_changed,value_mismatch}` | §6, §42 (value tolerance) |
| `IWeatherMediator` (`IObservingConditions`) | `/api/v1/equipment/observingconditions/{n}` | `ObservingConditionsDto` | `equipment.observingconditions.{connected,disconnected,reading,unsafe}` | §6, §35 (weather safety) |
| `ISafetyMonitorMediator` | `/api/v1/equipment/safetymonitor/{n}` | `SafetyMonitorDto` | `equipment.safetymonitor.{connected,disconnected,safe,unsafe}` | §6, §35 |
| `IFlatDeviceMediator` (flat panel) | `/api/v1/equipment/flatdevice/{n}` | `FlatDeviceDto`, `FlatPanelRequestDto` | `equipment.flatdevice.{connected,disconnected,state,error}`, `flatpanel.{cover_moving,cover_settled,light_changed}` | §6, §48 |
| (PHD2 — wrapped, not Alpaca) | `/api/v1/equipment/guider` | `GuiderDto`, `GuiderConnectRequestDto` | `equipment.guider.{connected,disconnected,state,error}`, `guider.{calibrating,calibrated,guiding,paused,star_lost,settled,dither_started,dither_settled}` | §6, §63, §62 |
| (Polar alignment — uses camera) | `/api/v1/equipment/polaralign/{start,stop,status}` | `PolarAlignStateDto`, `PolarAlignFrameDto` | `polar_align.{started,frame_complete,paused,stopped,solved,unsolved}` | §45 |

**Phase 6 gate (per §15):** every row implemented + integration-tested against the §14.5 Alpaca simulators + at least one §42 fault scenario per equipment type covered + WS event payload shapes registered in `AraJsonContext`.

### 10.7 Phase 7 — Sequence endpoints + calibration + mosaic + auto-flats

Cross-refs §38 (sequence schema + NINA import), §39 (calibration + matching flats), §47 (mosaic), §48 (auto-flats/darks).

| NINA service | REST endpoint base | DTO type(s) | WS events | Governing §X |
|---|---|---|---|---|
| `ISequenceMediator` | `/api/v1/sequences` (CRUD) | `SequenceDto`, `SequenceCreateRequestDto`, `SequenceUpdateRequestDto`, `SequenceListItemDto` | `sequence.{created,updated,deleted}` | §38 |
| `ISequencer` (runtime) | `/api/v1/sequences/{id}/{start,pause,resume,abort,stop}` | `SequenceRunStateDto`, `SequenceStartRequestDto`, `InstructionProgressDto` | `sequence.{started,paused,resumed,aborted,stopped,complete,instruction_started,instruction_complete,instruction_failed,progress}` | §38, §28 (durability), §28.12 (paused semantics) |
| Sequence template management | `/api/v1/sequences/templates`, `/api/v1/sequences/templates/{name}/instantiate` | `SequenceTemplateDto`, `TemplateInstantiateRequestDto` | (none — synchronous response) | §38.6, §38.7 |
| NINA import | `/api/v1/sequences/import` | `SequenceImportRequestDto`, `SequenceImportResultDto` | `sequence.imported`, `sequence.import_warning` | §38.4 |
| Sequence sharing | `/api/v1/sequences/{id}/share-export` | `SequenceShareDto` | (none) | §70 |
| Calibration session lookup | `/api/v1/calibration/sessions`, `/api/v1/calibration/sessions/{id}/matching-flats` | `CalibrationSessionDto`, `MatchingFlatsRequestDto`, `GeneratedFlatSequenceDto` | `calibration.flats_generated` | §39 |
| Dark library | `/api/v1/calibration/dark-library/{build,status,list}` | `DarkLibraryBuildRequestDto`, `DarkLibraryStateDto`, `DarkLibraryEntryDto` | none of its own — the build runs as a sequence (`sequence.*` events) and `GET …/status` reports it (#1185 retired the never-sent `calibration.dark_library.*` names) | §39, §63 (PHD2 dark-library) |
| Auto-flats prompt | `/api/v1/sequences/{id}/auto-flats-decision` | `AutoFlatsDecisionRequestDto` | `sequence.auto_flats_prompt`, `sequence.auto_flats_decided` | §48 |
| Mosaic planning | `/api/v1/mosaics`, `/api/v1/mosaics/{id}/{panels,progress}` | `MosaicDto`, `MosaicPanelDto`, `MosaicProgressDto` | `mosaic.{created,panel_complete,complete}` | §47 |

**Phase 7 gate:** sequence lifecycle (create → start → pause → resume → complete) end-to-end against simulators; NINA import round-trips at least one real NINA sequence file; mosaic-across-RA-wrap integration test passes (§47.3).

### 10.8 Phase 8 — Image endpoints + previews + composite quality + diagnostics monitor

Cross-refs §40 (library), §44 (backup stream), §50.10 (composite score), §51 (diagnostics), §65 (stretching), §72 (FITS I/O).

| NINA service | REST endpoint base | DTO type(s) | WS events | Governing §X |
|---|---|---|---|---|
| `IImageHistoryVM` → `IFrameRepository` | `/api/v1/frames` (list/get), `/api/v1/frames/{id}/{preview,thumbnail,download}` | `FrameDto`, `FrameListItemDto`, `FramePreviewRequestDto` | `frame.{complete,recovered_orphan,preview.ready,preview.variant.ready,preview.variant.evicted}` | §40, §65 |
| Session library | `/api/v1/sessions`, `/api/v1/sessions/{id}/{frames,resume-target,restretch}` | `SessionDto`, `ResumeTargetRequestDto`, `SessionRestretchRequestDto` | `session.{started,ended,restretch.progress,restretch.complete,restretch.failed}` | §40, §65 |
| Frame bulk ops | `/api/v1/frames/bulk/{rate,tag,delete}` | `BulkRateRequestDto`, `BulkTagRequestDto`, `BulkDeleteRequestDto` | `frames.bulk_operation_complete` | §40.8 |
| HFR drift detection | `/api/v1/sessions/{id}/hfr-analysis` | `HfrAnalysisDto` | (synchronous response only) | §40.7, §51 |
| Composite quality score | (per-frame field in `FrameDto`) | `QualityScoreBreakdownDto` | `frame.quality_scored` | §50.10 |
| Backup stream | `/api/v1/backup/stream/{subscribe,claim}` | `BackupSubscriptionDto`, `BackupFrameDto` | `backup.stream.{frame_available,frame_claimed,backpressure}` | §44 |
| Diagnostics monitor loop | `/api/v1/diagnostics/{state,mode,history}` | `DiagnosticsStateDto`, `DiagnosticsModeRequestDto`, `DiagnosticEventDto` | `diagnostics.{health_changed,issue_detected,auto_action_taken,auto_action_skipped,cleared}` | §51 |
| Stretch palette + restretch | (covered above in session restretch) | (covered above) | (covered above) | §65 |

**Phase 8 gate:** capture pipeline produces FITS + preview JPEGs through full pipeline against simulators; composite quality score within ±5% of NINA's reference values on a fixture frame; diagnostics monitor emits expected events on synthetic HFR-drift fixture.

### 10.9 Phase 9 — Log/status endpoints + WebSocket stream + notifications + Stats

Cross-refs §28 (recovery + state), §46 (notifications), §50 (Stats), §60.4 (server state snapshot), §60.8 (health endpoints), §60.9 (WS protocol).

| NINA service | REST endpoint base | DTO type(s) | WS events | Governing §X |
|---|---|---|---|---|
| Server state snapshot | `/api/v1/server/state` | `ServerStateDto`, `PendingRestartDto`, `ApiVersionsDto` | (none — pure REST) | §60.4, §34.7 |
| Server lifecycle | `/api/v1/server/{restart,restart-on-idle,release-notes,info}` | `ReleaseNotesDto`, `ServerInfoDto` | `server.{pending_restart,restart_imminent,restart_pending,restart_cancelled,migrating_database,migration_complete,migration_failed}` | §33.7, §34.7, §28.14, §30.8 |
| Log endpoints + rotation | `/api/v1/server/logs/{rotate,download,tail}` | `LogTailRequestDto`, `LogEntryDto` | `storage.log_pressure` | §29.9 |
| Health (root paths, NOT /api/v1) | `/healthz`, `/readyz` | (text + JSON) | (none) | §60.8 |
| WebSocket stream root | `/api/v1/ws` | (event envelopes per §60.9) | ALL event types emitted from prior phases route through here | §60.9 |
| Notifications | `/api/v1/notifications` (list/dismiss/mark-read), `/api/v1/notifications/preferences` | `NotificationDto`, `NotificationPreferenceDto`, `QuietHoursDto` | `notification.{posted,dismissed,cleared}`, `notification.alarm.{started,stopped}` | §46, §35.5 |
| Stats — top-level | `/api/v1/stats/overview` | `StatsOverviewDto` | (synchronous) | §50 |
| Stats — sub-views | `/api/v1/stats/{targets,focus-temp,guiding,frame-quality,best-frames,calendar}` | per-view DTOs | (synchronous) | §50 |
| Stats — exports | `/api/v1/stats/export/{csv}` | (file download) | (none) | §50.16 |
| Bug report | `/api/v1/bugreport/{prepare,download}` | `BugReportPreparationDto` | `bugreport.{prepared,sharing_mode_set}` | §54 |
| Data Manager (sky data) | `/api/v1/data-manager/{packages,download,cancel,delete}`, `/api/v1/profiles/{id}/sky-data-recommendations` | `DataPackageDto`, `DownloadRequestDto`, `DataManagerStateDto` | `data_manager.download.{progress,complete,failed}` | §36.2 |
| Backup (full disk + ZIP) | `/api/v1/backup/{create-zip,restore-zip,snapshots,clone-status}` | `BackupZipDto`, `RestoreRequestDto` | `backup.{zip_created,restore_progress,restore_complete}` | §43 |
| Share export (profile-side) | `/api/v1/profiles/{id}/share-export`, `/api/v1/profiles/share-import`, `/api/v1/profiles/share-import/commit` | `ProfileShareDto`, `ProfileShareImportPreviewDto` | (synchronous) | §70 |

**Phase 9 gate:** `/api/v1/server/state` returns a fully-populated snapshot that hydrates a fresh WILMA from cold; WebSocket connect → resume protocol works end-to-end; notification feed delivers + persists for 30 d; Stats overview returns within §66.10 SLO; `/healthz` + `/readyz` operational.

### 10.10 Cross-phase: WebSocket event catalog

The consolidated `AraWsEvent` type catalog lives in `OpenAstroAra.Server/Contracts/WsEvents/` — every WS event type from Phases 6-9 (and the §-feature sections that introduce others post-Phase-9) is registered in a single `WsEventCatalog.cs` file. The catalog is the source-of-truth for OpenAPI/AsyncAPI generation (per §71.3) and for the AI to validate "is this event documented?" during Phase 12 client work.

(Per the fifth-pass gap on consolidated WS message catalog — see §60.10 once written.)

---

## 11. Phase 10 — Server smoke test

> **Superseded (2026-10-01, #1130).** The recipes below were the Phase 10 smoke test
> and are kept for history. The shipping path is the `.deb` from
> `packaging/build-deb.sh` (which refuses a publish dir without the §14e natives)
> installed per `docs/DEPLOY.md`; the Docker image is the CI end-to-end probe
> only (`Dockerfile`, `ci.yml` "Build Docker image (arm64)"), built from the
> `publish/arm64/` tree **plus** `liberfa.so`/`libsupernovas.so`. The base image is
> `runtime-deps:10.0-noble-chiseled-arm64v8`, not the `bookworm-slim` shown
> below. Do not copy `publish/arm64/` to `/opt/openastroara/` by hand on a Pi:
> the `.deb` owns that tree, the unit and the storage helpers.

### 11.1 Cross-platform publish

```bash
dotnet publish OpenAstroAra.Server -c Release -r linux-arm64 --self-contained -o ./publish/arm64
dotnet publish OpenAstroAra.Server -c Release -r linux-x64   --self-contained -o ./publish/x64
```

Both must succeed.

### 11.2 Docker

`Dockerfile` at repo root:

```dockerfile
FROM mcr.microsoft.com/dotnet/runtime-deps:10.0-noble-chiseled-arm64v8
# The daemon directory is /opt/openastroara in the image as in the .deb: the profile's default
# solver path is the absolute /opt/openastroara/astap_cli (scripts/tests/test_astap_cli_bundle_guards.py).
WORKDIR /opt/openastroara
COPY publish/arm64/ ./
EXPOSE 5555
USER 1000
ENTRYPOINT ["./OpenAstroAra.Server"]
```

The daemon listens on **5555** by default (`OpenAstroAra.Server/Program.cs`
`ResolvePort`: `OPENASTROARA_PORT` env > `OpenAstro:Port` appsettings > 5555),
so both `EXPOSE` and the published port use 5555.

```bash
docker build -t openastroara-server:arm64 .
docker run --rm -p 5555:5555 openastroara-server:arm64
curl http://localhost:5555/api/v1/server/info     # expect 200
```

### 11.3 Real Pi (if available)

Copy `publish/arm64/` to `/opt/openastroara/`, create systemd unit (§13), `systemctl enable --now openastroara-server`. Hit the same endpoint from another LAN host. Verify mDNS via `dns-sd -B _openastroara._tcp` (macOS) or `avahi-browse -t _openastroara._tcp` (Linux).

If no physical Pi: the Docker arm64 image is sufficient.

Commit: `port(server): smoke test on linux-arm64`.

---

## 12. Phases 11–13 — Flutter client

### 12.1 Scaffold

Flutter SDK pin: **whatever `client/openastroara_client/.flutter-version` says** — that file is the single source of truth, and `check-flutter.yml` bumps it weekly, so this section deliberately does not restate the number. (3.27.1 at port time, 3.44.0, then 3.47.5 — see #997.) Pinned via:

1. `client/openastroara_client/.flutter-version` — a single bare version. Read by CI, which passes it to `subosito/flutter-action` (`.github/workflows/ci.yml`). This file is the single source of truth. (FVM is *not* wired up — local dev installs the pinned version directly; see `docs/RUNNING.md`.)
2. `client/openastroara_client/pubspec.yaml` — `environment.flutter: '>=X.Y.0 <X.(Y+1).0'` matching that pin (allows patch updates within the minor; major/minor bumps need an explicit PR) and `environment.sdk`, the Dart constraint shipping with that release.

```bash
mkdir client
cd client
flutter create --org org.openastro --project-name openastroara \
    --platforms macos,windows,linux openastroara_client
# iOS + Android were added later (#1063) with `flutter create --platforms=ios,android .`;
# §18.G mobile-deferred still holds for DISTRIBUTION (store signing, CI build legs), not for
# building and side-loading the platform folders that are now checked in.
cd openastroara_client
echo "X.Y.Z" > .flutter-version    # the pinned stable; see §12.1
flutter pub add dio web_socket_channel multicast_dns riverpod flutter_riverpod \
    flutter_secure_storage file_picker
flutter pub add --dev openapi_generator build_runner
```

Configure `openapi_generator` to read `../../OpenAstroAra.Server/openapi.yaml`, generate Dart client into `lib/api/generated/`. Run via `dart run build_runner build`.

**Auto-PR upgrade workflow** (`.github/workflows/check-flutter.yml`) mirrors §14.5.1 simulator pinning + §26.2.1 OpenCvSharp4 pinning patterns. Implemented per #997; the version logic lives in `scripts/check-flutter-release.py` (`--check` / `--apply`) so it is testable outside Actions:

- Weekly cron Mondays 08:00 UTC alongside other version checks, plus `workflow_dispatch`
- Queries the Flutter stable release feed for the current stable release
- If newer than the pin **in the same major series**, applies the bump, runs `flutter pub get` + `analyze` + `test` against the new SDK, regenerates the third-party notices, and opens a PR labelled `dependencies`
- Verification runs *before* the PR opens, so a release that breaks the client fails the scheduled run rather than landing as a green-looking PR
- Major version bumps (3.x → 4.x) NOT automated — those typically include breaking API changes; the workflow reports one and stops
- Skips if a PR for that version is already open (safe to re-run); when a NEWER stable arrives while an older bump PR is still open, the workflow supersedes it: every older same-repo `ci/flutter-X.Y.Z` PR is commented and closed, its branch deleted only when it carries the single workflow commit (a branch with more commits, or one whose count cannot be read, is kept), and the new version's PR stands alone (#1017). Fork PRs of the same branch name are never touched (#1173)
- User reviews + merges if green

**Caveat:** a PR opened with `GITHUB_TOKEN` does not trigger `pull_request` CI (GitHub's recursion guard). The in-workflow verification above is the gate. Setting a `FLUTTER_BUMP_TOKEN` repo secret to a PAT makes the full matrix run automatically; otherwise close/reopen the PR once.

### 12.2 First-run flow

The first screen:
1. **Server discovery** — mDNS scan for `_openastroara._tcp.local`. List discovered servers with hostname, version. Manual "Add server by IP:port" option below.
2. **Connect** — once a server is selected, WILMA calls `/api/v1/server/info` to confirm reachability + version compatibility (§33). On 200, save server's hostname + port to local state and connect. No token, no auth (§67).
3. **Connected** — navigate to the main app shell.

### 12.3 App shell — clone NINA's layout

> **Superseded in part.** The desktop tabs and the mobile layout below are the first plan, kept as
> history: §25.5 has the tabs of today, and a phone runs Simple Mode (§41, record 0027).

The client UX deliberately mirrors NINA so existing users feel at home. **See §25 for the full visual design reference**, which the AI must read before writing any client UI code. Brief summary here:

**Desktop layout** (macOS / Windows / Linux):
- **Top equipment bar** — horizontal strip of device icons (camera, filter wheel, focuser, mount, rotator, guider, dome, switch, flat panel, weather, safety monitor). Each shows a connection indicator (gray = disconnected, green = connected, red = error). Click to open chooser; double-click to connect/disconnect.
- **Left panel** (collapsible) — profile selector + active equipment chooser dropdowns + manual control widgets per connected device.
- **Center workspace** — tabbed:
  - **Imaging** — main image viewer, live preview, exposure controls, histogram overlay, plate-solve overlay
  - **Planning** — one Stellarium Web Engine surface: find a target (browse / search / Tonight's Sky) + frame it for capture (profile-derived FOV + rotation + mosaic) → Build Sequence. Merges the old Framing Assistant + Sky Atlas (PORT_DECISIONS §36/§25.5)
  - **Sequencer** — tree-based instruction editor (Areas → Targets → Instructions)
  - **Options** — settings tree (Equipment, Imaging, Plate Solving, Astrometry, etc.)
- **Right panel** (collapsible) — histogram + image statistics, plate solve results, log tail.
- **Bottom status bar** — clock (local + sidereal), current sequence operation, progress bar, connection state to server.

**Mobile layout** (iOS / Android):
- Bottom tab bar with 5 destinations: **Status**, **Equipment**, **Sequence**, **Images**, **More** (settings, logs).
- The "Status" tab is the mobile-shaped Dashboard from §12.3's earlier description: at-a-glance state of the imaging session. Mobile is read-mostly / nudge-only — full editing UX is desktop-class.

**Theme:** dark, astro-friendly. Near-black background (`#1a1a1a`), darker panels (`#262626`), accent colors for status (green `#4caf50`, yellow `#ffb300`, red `#e53935`, blue `#42a5f5`), text in soft white (`#e0e0e0`). Exact tokens defined in §25.

**Resizable splits:** use `multi_split_view` Flutter package for resizable side panels. **Dockable/rearrangeable panels are a future feature** — for the initial release, panels are positioned fixed (left/right/bottom) and only resizable, not draggable.

**No bitmap icons from NINA.** All icons are placeholders (Flutter's `Icons.*` material set or simple SVG primitives) until the user supplies real ARA assets. Layout is the clone; pixels are original.

### 12.4 State management

Riverpod providers per section. WebSocket connection is a singleton provider streaming typed events. Each section subscribes to its slice.

### 12.5 Image preview pipeline (Phase 13)

Server side, on capture complete:
1. Sequencer writes FITS to disk (existing NINA path).
2. `IImagePreviewGenerator` produces downscaled JPEG (max 1920×1080, quality 80, stretched per user setting) saved as `<frame>.preview.jpg`.
3. WebSocket sends `{"type":"frame.complete","payload":{"id":"...","previewUrl":"/api/v1/image/{id}/preview","fitsUrl":"/api/v1/image/{id}/fits","previewBytes":N}}`.
4. Client receives event, fetches preview JPEG, displays. Full FITS pulled only on user-initiated download.

Commit per stage: `port(client): mDNS discovery + connect`, `port(client): app shell`, `port(client): equipment view`, etc.

---

## 13. RPi deployment (Phase 10 + Phase 15)

docs/DEPLOY.md is the user-facing version of this section (Phase 15 deliverable per §22). The subsections below define what docs/DEPLOY.md must cover; everything from §13.3 onward is engineering-side detail that doesn't need to surface to end users verbatim.

### 13.1 Hardware support matrix

ARA Core targets the Raspberry Pi family on **64-bit Debian Trixie or newer**. The 32-bit Raspbian line is unsupported — .NET 10 publish targets `linux-arm64` only (per §13.3 build pipeline + §71 AOT), and there is no `linux-arm` (armhf) build artifact.

| Pi model | Status | RAM | Notes |
|---|---|---|---|
| **Pi 5 (8 GB)** | ★ Ideal | 8 GB | First-class platform. USB3, PCIe 2.0 for optional NVMe HAT, faster CPU, better memory bandwidth. ASTAP solves + image processing per §66.10 SLO measure on this model. |
| **Pi 5 (4 GB)** | ★ Recommended | 4 GB | Same I/O as the 8 GB; just less headroom for future expansions (live stacking, ML diagnostics). Fine for the initial release DSO workloads. |
| **Pi 4 (8 GB)** | ✓ Excellent | 8 GB | Per §66.5 memory budget table: comfortable peak RSS ~600 MB on AOT runtime; substantial idle headroom. |
| **Pi 4 (4 GB)** | ✓ Recommended baseline | 4 GB | Reference platform for the §66.10 SLO table. All shipped features tested here. |
| **Pi 4 (2 GB)** | ⚠ Works but tight | 2 GB | Boots and runs sessions, but the §66.5 budget leaves ~1.4 GB OS headroom — tight if user also runs AlpacaBridge + openastro-phd2 + ASTAP concurrently. Recommended only for users who already own one. |
| **Pi 4 (1 GB)** | ✗ Unsupported | 1 GB | Below §66.5 working set; ASTAP + image processing will swap and crawl. Server refuses to start if it detects ≤ 1 GB total RAM (defense against accidental flash to wrong SKU). |
| **Pi 3 B / B+** | ✗ Unsupported | 1 GB | No USB3 (USB2 caps SSD throughput, breaks the §28.7 atomic-write latency budget), no 64-bit-OS officially supported across the line, half the CPU per core. Server refuses to start. |
| **Pi Zero / Zero 2 W** | ✗ Unsupported | 512 MB | Wildly under budget; ARM Cortex-A53 vs A72/A76. Server refuses to start. |
| **Pi 400** | ⚠ Works | 4 GB | Same chip as Pi 4; mechanically inconvenient (keyboard built in) for an observatory mount, but the software runs identically. |
| **Compute Module 4** (with carrier board) | ⚠ Untested | varies | Same CPU/RAM as Pi 4; should work but no Open Astro CI runs against CM4. Community-supported. |
| **Non-Pi ARM64 SBC** (Orange Pi 5, Rock Pi, etc.) | ⚠ Best-effort | varies | If it boots Debian Trixie arm64 + has USB3, the binary runs. Not CI-tested; vendor-specific quirks (camera busses, GPIO, thermals) are user-debugged. A future release may add tested SBCs based on community signal. |

**Hardware refuse logic** (server startup check, fails fast with a clear journal entry):
1. `uname -m` → must equal `aarch64` (refuses 32-bit `armv7l`)
2. `MemTotal` in `/proc/meminfo` → must be ≥ 1.5 GB (rejects Pi 3 and 1 GB Pi 4 SKUs)
3. `/sys/devices/system/cpu/cpu0/of_node/compatible` → if it begins with `brcm,bcm2835` (Pi 1) or `brcm,bcm2836` (Pi 2) or `brcm,bcm2837` without `aarch64` confirmation, refuse with model name in the error
4. CPU core count → must be ≥ 4 (Pi 3 and Pi 4 both have 4; this only fires on truly anemic boards mis-flashing the arm64 OS)

Refusal is configurable via `ARA_SKIP_HARDWARE_CHECK=1` env var for advanced users testing on exotic boards (e.g., Pi 5 with externally-attached extra RAM, or a future SBC the CI hasn't validated). Documented in docs/DEPLOY.md as "if you know what you're doing."

**Pi 5 vs Pi 4 trade-offs** (informs §66.10 SLO target picking — Pi 4 is the baseline-target column; Pi 5 numbers in parens):

| Dimension | Pi 4 | Pi 5 |
|---|---|---|
| CPU | Cortex-A72 @ 1.5 GHz | Cortex-A76 @ 2.4 GHz (~2× per core) |
| USB | 2× USB3 + 2× USB2 | Same |
| Storage | USB SSD via USB3 only | USB SSD via USB3 OR NVMe via PCIe 2.0 HAT (~3× faster fsync) |
| Networking | GigE + 2.4/5 GHz Wi-Fi | GigE + 2.4/5 GHz Wi-Fi 5 (slightly better range) |
| Power | ~6 W idle / ~9 W peak | ~6 W idle / ~12 W peak (needs 5V/5A supply officially) |
| Thermals | Heatsink usually enough | Active cooler strongly recommended; throttles aggressively above 80°C |
| GPIO | Compatible | Compatible (RP1 chip shifts some addresses; libgpiod handles transparently) |
| Best for | Field portable rig, USB SSD storage | Observatory rig, NVMe storage, faster plate-solve + image processing |

**Required peripherals**:
- USB SSD (NOT SD card; NOT USB stick) — per §28.9 ext4 enforcement + §29 mandatory-USB; minimum 256 GB, recommend 1 TB
- Official 5V/3A (Pi 4) or 5V/5A (Pi 5) power supply — under-voltage triggers throttling and corrupts in-flight fsync
- Passive heatsink (Pi 4) or active cooler (Pi 5) — sustained ASTAP solves + image processing will thermal-throttle bare boards
- Ethernet OR reliable Wi-Fi (per §32.7 advisory; Ethernet preferred for nightlong sessions)
- Optional but strongly recommended: powered USB3 hub (per §13.2)

### 13.2 USB hub + cabling advisory

Per-port USB current on the Pi 4/5 is capped at ~1.2 A total across all USB ports (1.5 A on Pi 5 with the official 5A PSU). A modern astrophotography rig easily exceeds that without a powered hub:

| Device | Typical current draw |
|---|---|
| Cooled CMOS camera (ZWO ASI2600, etc.) | 0.8–1.5 A (cooler engaged) |
| Filter wheel | 0.2–0.4 A |
| Electronic focuser (EAF) | 0.1–0.3 A |
| Mount handset (USB control + power-thru) | 0.5–1.5 A (varies wildly by mount) |
| Guide camera | 0.3–0.5 A |
| Dew heater controller (USB) | 0.2 A (heaters draw separately from 12V) |
| Flat panel (USB-controlled) | 0.5–1.0 A when lit |
| Polar-align camera (if separate per §45.14) | 0.3 A |

**Recommendation in docs/DEPLOY.md**:

1. **Use a powered USB3 hub** for any rig with ≥ 3 devices. Specs to look for: external 12V/4A+ PSU, individual port switches a plus, ≥ 4 USB3 ports.
2. **Power the Pi directly from its own PSU** — do NOT power the Pi from the hub's upstream port (back-powering causes Pi reboots when peripheral current spikes).
3. **Cable length limits** — USB3 passive cables degrade past ~2 m. Use active USB3 extenders for runs > 2 m (typical for piers/observatory mounts). Active extenders should themselves be powered, not bus-powered.
4. **12V → 5V buck converter** for marine/portable setups — running the Pi from a single 12V deep-cycle battery via a quality buck (Pololu, etc.) avoids two-supply complexity. Avoid cheap cigarette-lighter USB adapters (noisy supply, voltage sag under load).
5. **Cable quality**: anything labeled "charge only" is USB2 + power; data-rated USB3 cables are essential for cameras (full readout speed) and SSD throughput.

**Recommended hubs**: maintained as a community wiki page at `wiki.openastro.org/usb-hubs` rather than embedded here. Page is community-curated and updated as products come and go. This section just states the requirements.

**Troubleshooting cascade** (docs/DEPLOY.md):

| Symptom | Likely cause |
|---|---|
| Camera disconnects randomly mid-exposure | Insufficient USB power → §42 fault recovery picks it up; user moves camera to powered hub |
| Mount commands time out intermittently | USB voltage sag under simultaneous slew + camera readout → powered hub fixes it |
| Pi reboots when peripherals plug in | Back-powering via hub → fix wiring per #2 above |
| USB SSD throughput < 100 MB/s sustained | Bus-powered hub upstream → use powered hub OR plug SSD directly into Pi's USB3 port |
| Devices enumerate but Alpaca driver can't open them | Permissions issue per §34.3 (user not in `dialout`/`video`/`plugdev` group) — NOT a hub problem |

### 13.3 Per-Pi setup (one-time)

Per-Pi setup (one-time — AI documents in `docs/DEPLOY.md`):

```bash
sudo useradd -r -s /usr/sbin/nologin openastroara
sudo mkdir -p /opt/openastroara /etc/openastroara /var/log/openastroara
sudo chown -R openastroara:openastroara /opt/openastroara /var/log/openastroara
sudo chown root:openastroara /etc/openastroara
sudo chmod 750 /etc/openastroara
```

On a release tag, `release.yml` builds the server `.deb` as a check, installs and starts it on a clean Debian trixie, and publishes the notes and `openastro-ara-<version>-source.tar.gz` with its `.sha256`. The `.deb` that people install is built from the same tag by the apt repository and published only there (`docs/RELEASES.md`). `ci.yml` builds a dev `.deb` on every push only to prove it builds; it keeps no copy and never publishes it.

systemd unit at `/etc/systemd/system/openastroara-server.service` (installed by .deb postinst per §34.3):

```ini
[Unit]
Description=OpenAstro Ara Server
Documentation=https://github.com/open-astro/openastro-ara
After=network-online.target
Wants=network-online.target

[Service]
Type=notify
User=openastroara
Group=openastroara
ExecStart=/opt/openastroara/OpenAstroAra.Server
EnvironmentFile=/etc/openastroara/server.env
WorkingDirectory=/var/lib/openastroara

Restart=on-failure
RestartSec=3

# === Watchdog (per fourth-pass Tier 2 #8) ===
# Server's hosted-service heartbeat task pings sd_notify("WATCHDOG=1")
# every 30s; systemd auto-restarts if no ping for 60s.
WatchdogSec=60

# === Hardening per §67 (defense in depth on trusted LAN) ===

# Process restrictions
NoNewPrivileges=true
LockPersonality=true

# Filesystem isolation
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
PrivateDevices=false   # cameras + USB serial need /dev access via udev rules
ReadWritePaths=/var/log/openastroara
ReadWritePaths=/var/lib/openastroara
# #1136: the Data Manager installs the ASTAP star databases here (tmpfiles creates it).
ReadWritePaths=/var/lib/astap
ReadWritePaths=-/media/openastroara
ReadWritePaths=-/media/openastroara-copy
ReadWritePaths=/run/openastroara
ReadWritePaths=/etc/openastroara

# Network restrictions
# AF_NETLINK: .NET lists interfaces over netlink (getifaddrs); Alpaca discovery needs it (#1096)
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK

# Capability restrictions (CAP_SYS_TIME for §31 time sync; nothing else)
CapabilityBoundingSet=CAP_SYS_TIME
AmbientCapabilities=CAP_SYS_TIME

# Syscall filter (allow standard service syscalls only)
SystemCallFilter=@system-service @clock
SystemCallErrorNumber=EPERM

# Standard output to journald (Serilog also writes to /var/log/openastroara per §29.9)
StandardOutput=journal
StandardError=journal
SyslogIdentifier=openastroara

[Install]
WantedBy=multi-user.target
```

**Watchdog implementation note (Phase 4 / §66):** the server registers a background `IHostedService` that calls `Systemd.Notify("WATCHDOG=1")` every 30 seconds via the `Mono.Unix.Native` interop OR a thin P/Invoke wrapper around `sd_notify(0, "WATCHDOG=1")` from libsystemd. The heartbeat task checks that the main capture pipeline + WebSocket dispatcher are responsive (each maintains a last-tick timestamp; if any is > 45 s stale, the watchdog skips its ping — letting systemd kill + restart). Hung-daemon detection per §66.

**Test cases (added §14.1):**
- `watchdog_pings_systemd_every_30s` — verify sd_notify call rate against a mock systemd socket
- `hung_capture_pipeline_stops_watchdog_ping` — inject a hang into the capture worker, assert watchdog stops pinging within 45 s
- `systemd_unit_passes_systemd-analyze_security` — CI runs `systemd-analyze security openastroara-server.service`; gates on exposure level ≤ 3.0 (medium)

**Audit:** run `systemd-analyze security openastroara-server.service` after install — should report exposure level around 2.0-3.0 (medium safety) with the hardening above. Going lower requires the paranoid hardening set; deferred per the §13.X decision but considered if/when a security review prompts it.

---

## 14. Testing (Phase 14)

Three test layers per component, plus a pre-PR gate the AI runs before opening any PR. Coverage is soft (no hard %); equipment simulators provide all hardware fixtures.

### 14.1 Server tests — three layers

`OpenAstroAra.Test` (already exists from NINA — preserved per §17). Layers:

**Unit tests** — xUnit + NSubstitute. Per-class business logic, mocked dependencies. Fast (~ms). Inherited NINA tests stay in place; new code adds unit tests at the same time.

**Integration tests** — xUnit + `WebApplicationFactory<Program>`. Real SQLite, real file I/O, in-process Alpaca simulators per §14.5. Tests the slices that unit tests can't (e.g., §28.2 recovery flow, §28.7 FITS atomic-write, §29.1.4 configure-storage helper invocation, §39 calibration matching, §63 PHD2 lifecycle). Mid-speed (~hundreds of ms per test).

**E2E smoke tests** — actual published binary on Linux ARM64 (Docker container or Pi). Runs the full server + a real openastro-phd2 + Alpaca simulators, exercises a 2-target sequence end-to-end, verifies frames land + DB rows match + previews generate. Slow (~minutes). Runs in CI per phase (gated) and manually on a real Pi at Phase 15.

**Settings registry tests** — `scripts/check-settings-registry.mjs` invoked from `dotnet test` for any PR that touches profile schema (per COMMIT-PR-RULES.md settings-registry gate). Verifies every new setting has a registry entry with `id`, `label`, `description`, non-empty `keywords`, valid `path`.

### 14.2 Flutter tests — three layers

In `client/openastroara_client/`:

**Widget tests** — `flutter_test` + `mocktail`. Per-widget rendering + interaction. API client mocked (the generated client accepts a `Dio` — inject `MockDio`). Fast.

**Integration tests** — `integration_test` package. Full app on a Flutter test device, mocked server responses. Tests user flows: first-run → server discovery → connect → wizard → main app; sequence editor → save → run; frame viewer → stretch picker. Mid-speed.

**Manual UI verification** — for any PR touching user-visible UI (per §14.6), AI launches `flutter run -d linux`, exercises the changed flow, captures screenshots (golden path + at least one edge case), attaches to PR description before opening. Catches visual regressions widget tests miss (layout shifts, theme issues, accessibility regressions).

**Settings registry tests** — same `scripts/check-settings-registry.mjs` runs in `flutter test` for any PR touching settings UI (per COMMIT-PR-RULES.md gate).

### 14.3 CI matrix (`.github/workflows/ci.yml`)

As it is on `master` (reconciled 2026-09-19, #1026 — this table describes the live workflow, not the original plan). Job ids are `ci.yml`'s; the **Context** column is the literal check name the `master protection` ruleset matches (COMMIT-PR-RULES.md item 2). Path gating comes from the `changes` job (#1020/#1021): `docs_only` skips every build/test job; the finer `dotnet` / `client` outputs skip only jobs that are **not** required contexts. Six jobs (`alpaca-sim-smoke`, `alpaca-sim-integration`, `analyzer-gate`, `bench-arm64`, `server-build`, `registry-gate` — not the `client-test*` jobs, which never need `sanity`) also carry `needs.sanity.result == 'success'`, so a failed `Sanity (design docs)` skips them too — when attributing a skip under §19.1, check `sanity` first, then the `changes` outputs.

| Job id | Context | Runner | Steps | Gated by |
|---|---|---|---|---|
| `sanity` | `Sanity (design docs)` ✅ required | `ubuntu-latest` | verify the required design docs exist; install gojq (the engine behind `gh --jq`, #1173) so the Flutter-bump selector cross-check runs on it; Python tooling tests (`scripts/tests/`); DUT1 table freshness; lint `DESIGN.md` with `@google/design.md` (fails on errors or any contrast-ratio finding, #1600); Trojan-Source / invisible-Unicode scan; zizmor static audit of `.github/workflows/` (both were jobs of their own until 2026-11-12) | never skipped |
| `changes` | `Changed paths` | `ubuntu-latest` | classify the PR diff into `docs_only` / `dotnet` / `client` outputs (fails open: an error runs everything, and both steps are `continue-on-error` so a checkout flake or a wedged clone leaves the job green with an annotation; only the outer 5-minute job timeout can still report failure — #1024; job-level `continue-on-error` was measured on #1043 to still publish a red check) | never skipped |
| `alpaca-sim-smoke` | `Alpaca simulator harness (smoke)` | `ubuntu-latest` | download + verify the pinned Alpaca simulators; smoke-test the Alpaca API | `docs_only`, `dotnet` |
| `alpaca-sim-integration` | `Alpaca discovery integration test` | `ubuntu-latest` | simulators + `dotnet test` of the discovery integration test | `docs_only`, `dotnet` |
| `analyzer-gate` | `Analyzer gate (full solution, warnings = errors)` | `ubuntu-latest` | `dotnet build OpenAstroAra.sln -c Release` with warnings as errors; astrometry natives; `dotnet test` (non-Integration) | `docs_only`, `dotnet` |
| `bench-arm64` | `Bench (linux-arm64, native)` | `ubuntu-24.04-arm` | build the test project; `dotnet test --filter TestCategory=bench` natively on arm64 Linux (the §42.2 virtual-observatory bench on the Pi's platform, #1173; `bench/run.sh` is the same lane under QEMU from a Mac) | `docs_only`, `dotnet` |
| `server-build` | `Server (build + cross-publish + Docker)` ✅ required | `ubuntu-latest` | third-party licenses freshness gate; build Server + Fits; test Fits + Stretch; runtime smoke (`/healthz`); `dotnet publish linux-arm64`; QEMU arm64 Docker image + health probe; build the arm64 `.deb` (not uploaded; stored artifacts are billed). The qemu build of `astap_cli` is cached on the submodule commit and `scripts/build-astap-cli.sh` | `docs_only` only |
| `registry-gate` | `Settings + Help registry gate` ✅ required | `ubuntu-latest` | `node scripts/check-settings-registry.mjs`; `node scripts/check-help-registry.mjs` | `docs_only` only |
| `client-test-shard` | `Client (analyze + test) — ubuntu-latest, shard <n>/3` | `ubuntu-latest` (shard matrix 1-3) | `flutter pub get`; `flutter test` on every third test file; shard 1 also runs `flutter analyze`, the l10n freshness check and the page-logic tests | `docs_only` |
| `client-test-linux` | `Client (analyze + test) — ubuntu-latest` ✅ required | `ubuntu-latest` | passes only when every shard passed (or the shards skipped a docs-only change) | never skipped |
| `client-test-desktop-shard` | `Client (analyze + test) — <os>, shard <n>/3` | `macos-latest`, `windows-latest` (os matrix × shard matrix 1-3) | `flutter pub get`; `flutter test` on every third test file; shard 1 also runs the page-logic tests (no `flutter analyze`: `client-test-shard` 1 runs it on Linux) — on a pull request, on `master` and on a manual run, not in the merge queue | `docs_only` and the event (skipped on a merge group; `merge-gate.sh` holds the queue to their result on the PR head) |
| `client-test` | `Client (analyze + test) — <os>` ✅ required ×2 | `ubuntu-latest` (os matrix `macos-latest`, `windows-latest`) | passes only when every desktop shard passed (or the shards skipped a merge group or a docs-only change) | never skipped — the job always expands so its two required contexts report (#1025) |
| `client-build` | `Client (native build) — <target>` | `macos-latest` / `ubuntu-24.04` / `windows-latest` / `windows-11-arm` / `ubuntu-latest` / `macos-latest` (target matrix `macos` / `linux` / `windows` / `windows-arm64` / `android` / `ios`; the linux leg is pinned to 24.04, #1202) | the linux leg first installs the desktop build dependencies and the android leg caches the NDK and CMake; the windows-arm64 leg gets Flutter from a git clone of its tag, because Flutter has no archive for it (#2398); `flutter build <target> --release` (`apk` for android, up to 3 tries; `ios --no-codesign` for ios; `windows` for both Windows legs); both Windows legs then make the installer (`packaging/client/windows/build.ps1`), install it, update it, start the app and uninstall it (`try.ps1`); the linux leg then prunes `libdartjni.so`, fails if any bundle ELF needs `libjvm.so` or a `GLIBC_` version above 2.39 (`objdump -T`), and checks the launcher icons match `icon_sources/` | `docs_only`, `client`, and skipped on `merge_group` (the merge gate checks it on the PR head) |

A new push to a branch cancels the run it replaces (`concurrency`, 2026-11-12); a merge group's run is never cancelled.

Not in `ci.yml`: the `claude[bot]` review (`claude-review.yml`, `review` / `review-fork` contexts — a merge-gate item under §19.1, not a required context), CodeQL (`codeql.yml`, C# — skips prose-only PRs via a workflow-level `paths-ignore`, safe there because it is not a required context, #1022), the weekly Flutter-version check (`check-flutter.yml`), and trusted-author labelling. `release.yml` runs on a `vX.Y.Z` or `vX.Y.Z-beta.N` tag and publishes the source-only GitHub Release; `issue-labels.yml` keeps the type/priority/size reminder on issues; `stale.yml` marks and closes issues with no activity (`docs/agents/issue-tracker.md`); `close-linked-issues.yml` closes the issues a PR merged into `stable/**` names (`docs/RELEASES.md`, #2093).

The matrix reached this shape progressively through the `prep-ci` placeholder (§19.1's pre-Phase-14 exception) rather than in one `port(ci)` commit.

### 14.4 Pre-PR gate (`scripts/pre-pr-check.sh`)

The AI runs this before every `gh pr create`. Exit code 0 = green; anything else = AI fixes + reruns before opening the PR. Same checks run in CI, so a green pre-PR gate predicts a green CI run.

```bash
#!/usr/bin/env bash
# scripts/pre-pr-check.sh
# Runs the same checks CI runs, locally, before opening a PR.
# Exit non-zero on any failure.
set -euo pipefail

CHANGED_FILES="$(git diff --name-only origin/master...HEAD)"

if echo "$CHANGED_FILES" | grep -qE '\.cs$|\.csproj$|\.sln$|openapi\.yaml$'; then
  echo "→ Server changes detected; running C# gate..."
  dotnet format --verify-no-changes
  dotnet build -c Release --nologo
  dotnet test -c Release --logger "console;verbosity=minimal"
  dotnet publish OpenAstroAra.Server -c Release -r linux-arm64 --self-contained -o /tmp/pre-pr-publish
  if echo "$CHANGED_FILES" | grep -q 'openapi\.yaml$'; then
    scripts/check-openapi-lint.sh
  fi
fi

if echo "$CHANGED_FILES" | grep -qE '^client/.*\.(dart|yaml)$|pubspec\.yaml$'; then
  echo "→ Client changes detected; running Flutter gate..."
  pushd client/openastroara_client >/dev/null
  dart format --set-exit-if-changed .
  flutter analyze
  flutter test
  if find integration_test/ -name '*.dart' -newer ../../.git/HEAD 2>/dev/null | grep -q .; then
    flutter test integration_test/
  fi
  flutter build linux --release
  popd >/dev/null
fi

if echo "$CHANGED_FILES" | grep -qE 'lib/screens/settings/|lib/settings/registry\.dart$|profile\.schema\.json$'; then
  echo "→ Settings change detected; running registry gate..."
  node scripts/check-settings-registry.mjs --staged
fi

echo "✓ Pre-PR gate green"
```

**For PRs touching user-visible Flutter UI:** the AI additionally runs §14.6 manual UI verification (screenshots), which the script doesn't automate — that step happens outside `pre-pr-check.sh` and the AI attaches screenshots to the PR description manually.

**Runtime budget:** typical full run ~2–5 minutes on a modern laptop. Acceptable cost before opening a PR.

**Failure handling:** script exits non-zero with a clear message; AI fixes the failure + reruns the script; only opens the PR once green. No `--no-verify`-style bypass.

### 14.5 Equipment simulators (test fixtures)

ARA does NOT test against real hardware in CI. Three simulator sources:

**Alpaca simulators** — Camera, Mount, Focuser, FilterWheel, Rotator, Dome, Switch, ObservingConditions, SafetyMonitor. Source: [ASCOMInitiative/ASCOM.Alpaca.Simulators](https://github.com/ASCOMInitiative/ASCOM.Alpaca.Simulators) (separate repo from ASCOMPlatform — these are the Alpaca-native simulators specifically). Pre-built release artifacts downloaded from GitHub Releases; see §14.5.1 for pinning + upgrade policy.

**PHD2 simulator** — PHD2's built-in `Simulator` camera + `Simulator` mount drivers. openastro-phd2 ships with the same. Test harness launches headless openastro-phd2 (`xvfb-run -a openastro-phd2 --headless --headless-auto-connect`) per §63.2, sets the profile to use simulators, connects via JSON-RPC.

**Custom in-process fakes** — for fast unit tests where a real simulator is overkill (e.g., testing the §28 recovery state machine without actually polling Alpaca), tests use NSubstitute mocks of the Alpaca interfaces. Integration tests use the real simulators above.

Real-hardware testing is maintainer-run at release boundaries (Phase 15 manual smoke on a real Pi with at least one real ZWO camera + one real mount). Not in CI.

### 14.5.1 Alpaca simulator version pinning + auto-PR upgrade workflow

The Alpaca simulators are a load-bearing test dependency — every integration + E2E test runs against them. Pin behavior is policy, not implementation detail.

**Current pin: v0.4.0** (released by ASCOMInitiative, the most recent at the time of this section's authoring). Pinned via `OpenAstroAra.Test/fixtures/SIMULATORS_VERSION.md`:

```markdown
# Alpaca simulators — version pin

Source: https://github.com/ASCOMInitiative/ASCOM.Alpaca.Simulators
Pinned release: v0.4.0
Pinned SHA: <full commit SHA at the release tag>
Downloaded artifacts:
  - ascom.alpaca.simulators-linux-x64.zip   sha256: <...>
  - ascom.alpaca.simulators-linux-arm64.zip sha256: <...>
  - ascom.alpaca.simulators-macos-x64.zip   sha256: <...> (dev only)
  - ascom.alpaca.simulators-macos-arm64.zip sha256: <...> (dev only)
  - ascom.alpaca.simulators-win-x64.zip     sha256: <...> (dev only)
Last verified: 2026-05-23
Verified by: <committer name + commit SHA>
```

Binaries themselves are gitignored at `OpenAstroAra.Test/fixtures/alpaca-simulators/`; CI + pre-PR gate downloads them on demand using the pinned SHA-256 checksums as the integrity gate.

**Pre-PR gate behavior (§14.4):** the script checks for `fixtures/alpaca-simulators/` existence + checksum match; if missing or mismatched, auto-downloads from the pinned release URL + verifies SHA-256. Cached locally between runs.

**CI workflow:** same auto-download step at the start of every CI job. Caches the download via GitHub Actions cache keyed by the pinned SHA so subsequent runs reuse the cached binaries.

**Weekly upgrade-check workflow** (`.github/workflows/check-alpaca-simulators.yml`):

```yaml
name: Check Alpaca Simulators for updates
on:
  schedule:
    - cron: '0 8 * * 1'  # Every Monday 08:00 UTC
  workflow_dispatch:

jobs:
  check-upstream:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Query latest release
        id: latest
        run: |
          latest=$(gh api repos/ASCOMInitiative/ASCOM.Alpaca.Simulators/releases/latest --jq .tag_name)
          echo "tag=$latest" >> $GITHUB_OUTPUT
      - name: Read pinned version
        id: pinned
        run: |
          pinned=$(grep 'Pinned release:' OpenAstroAra.Test/fixtures/SIMULATORS_VERSION.md | awk '{print $3}')
          echo "tag=$pinned" >> $GITHUB_OUTPUT
      - name: Open upgrade PR if new release
        if: steps.latest.outputs.tag != steps.pinned.outputs.tag
        run: |
          # Branch: chore/bump-alpaca-simulators-<new-tag>
          # Downloads new artifacts, updates SIMULATORS_VERSION.md, runs smoke tests,
          # opens PR with regression report
          ./scripts/bump-alpaca-simulators.sh "${{ steps.latest.outputs.tag }}"
```

The script `scripts/bump-alpaca-simulators.sh`:
1. Downloads the new release artifacts
2. Updates `SIMULATORS_VERSION.md` with new tag + SHA + checksums + ISO date
3. Runs the §14.1 server integration tests against the new simulators
4. Generates a regression report (which existing test names pass/fail; new event shapes detected)
5. Opens a PR with body: "Bump Alpaca simulators v0.4.0 → vX.Y.Z. Regression test results: N passed, N failed. Upstream changelog: <link>"
6. PR follows the standard review poll-and-fix loop (COMMIT-PR-RULES.md); AI merges per the §19.1 merge-gate if green

If the upstream API has breaking changes, the PR's failing tests document exactly what changed — informs whether ARA needs adaptation code or whether the change is benign.

**Manual override:** `workflow_dispatch` lets the maintainer trigger the upgrade-check on demand (e.g., to grab a security fix without waiting for Monday).

**License clarity:** ASCOM.Alpaca.Simulators is MIT-licensed; we are NOT redistributing the binaries (they're CI-downloaded artifacts, not committed). Repository stays clean of upstream binaries.

**§14.1 test cases (added):**

- `simulator_version_pin_file_parses_and_matches_release` — CI step verifies SIMULATORS_VERSION.md is well-formed + the pinned tag exists upstream
- `simulator_checksums_match_downloaded_artifacts` — pre-PR gate + CI checksum verification
- `auto_pr_workflow_dry_run` — `workflow_dispatch` trigger with `--dry-run` exits 0 + emits a "would open PR for vX.Y.Z" log line

**§61 search registry entries:**

- `testing.simulator_pin` — keywords: `simulator version, alpaca simulator pin, fixture upgrade, simulator update workflow`
- `testing.bump_simulators` — keywords: `bump simulators, upgrade alpaca simulators, simulator pr workflow`

**Cross-references:**

- §14.1 — server integration tests use these simulators
- §14.3 — CI matrix downloads the pinned version at job start
- §14.4 — pre-PR gate auto-downloads if missing
- §14.5 — parent section (this is a subsection)
- COMMIT-PR-RULES.md — bump PRs follow the standard review poll-and-fix loop

### 14.6 Manual UI verification + screenshots

For any Flutter PR that touches user-visible UI, AI runs:

```bash
cd client/openastroara_client
flutter run -d linux &
# Exercise the changed flow + capture screenshots
# Tools: scrot, gnome-screenshot, or Flutter's built-in screenshot
```

Required screenshots:
- **Golden path** — the primary changed flow as the user would experience it
- **At least one edge case** — empty state, error state, narrow layout, or whatever's relevant

Screenshots attached to PR description in a `## Screenshots` section. AI captions each: what it shows + what was changed.

When to skip screenshots:
- PR touches only server code, only tests, only docs, only build config
- PR touches Flutter code but exclusively non-UI (e.g., model classes, generated API client, state-management plumbing)
- PR is a pure refactor with no visual change (AI must explicitly state "no visual change" in PR description)

When AI can't run the UI locally (e.g., CI environment, headless), AI states this explicitly in the PR: *"Manual UI verification could not run in this environment; flagging for human screenshot during review."* User is expected to do screenshots before merging.

### 14.7 Coverage policy

**Current: soft target.** No hard percentage. Requirements:

1. **All existing NINA tests still pass.** The inherited test suite stays green throughout the port; a passing baseline is non-negotiable.
2. **New or substantively changed code ships with tests.** "Substantively changed" means logic changed; pure renames, pure formatting, pure import-path adjustments don't require new tests.
3. **Integration tests for cross-cutting features.** §28 recovery, §28.7 FITS atomic-write, §29.1 storage configure, §39 calibration matching, §63 PHD2 lifecycle, §65 stretch palette — each gets at least one integration test exercising the happy path + one for each documented failure mode.
4. **UI flows hit by integration tests.** First-run, wizard completion, sequence start, frame capture-to-library, settings change-and-save.

**a future release may add hard coverage thresholds** once the codebase stabilizes and the inherited NINA code has been pruned. Until then, the soft target keeps friction low during the port.

### 14.8 §61 search registry entries

- `testing.run_pre_pr_gate` — keywords: `run tests, pre-pr check, test before commit, gate, verify code, check before pr`
- `testing.e2e_smoke` — keywords: `e2e test, end to end test, smoke test, integration smoke, real server real client`

### 14.9 End-to-end smoke test — headless Flutter against real server

§14.1 (server unit + integration) and §14.2 (Flutter widget + integration with mocked server) test each side independently. §14.9 closes the gap: a CI-gated test that runs the **real** server + **real** Flutter desktop client + **real** Alpaca simulators all together. Catches contract drift (DTO shape mismatches, WS event-type typos, idempotency-key collisions) before Phase 15 manual RPi smoke.

**Location:** `client/openastroara_client/integration_test/e2e_*.dart` files. Uses Flutter's `integration_test` package (already added in §12.1's `flutter pub add`).

**Test inventory (current):**

| Test | Coverage |
|---|---|
| `e2e_connect_and_idle.dart` | mDNS discovery → connect → server-state hydration → §60.4 snapshot matches WILMA's reconstructed state |
| `e2e_run_mock_sequence.dart` | Connect → wizard with simulator profile → start 2-frame sequence → preview JPEGs appear → sequence completes cleanly |
| `e2e_disconnect_reconnect_resume.dart` | Mid-sequence WS disconnect → wait 30 s → reconnect → resume protocol per §60.9 → caught-up state matches expected |
| `e2e_emergency_stop.dart` | Start sequence → trigger emergency stop per §35.3 → mount stops, camera aborts, alarm fires per §35.5 |
| `e2e_changelog_modal.dart` | Update server version mid-session simulation → reconnect → changelog modal appears per §33.7 |

**Test environment** (CI job):

```yaml
e2e-smoke:
  runs-on: ubuntu-latest    # Linux x64; mobile deferred per §18.G
  needs: [server-build, client-build]
  services:
    alpaca-sims:
      image: ghcr.io/openastro/alpaca-sims:v0.4.0    # bundled sims per §14.5.1
      ports: ["32227/udp:32227/udp", "11111-11119:11111-11119"]
  steps:
    - uses: actions/checkout@v4
    - name: Start OpenAstroAra.Server
      run: |
        ./scripts/start-server-for-e2e.sh &
        ./scripts/wait-for-server-ready.sh    # polls /healthz
    - name: Run Flutter E2E suite
      working-directory: client/openastroara_client
      run: |
        flutter test integration_test/ --device-id=linux
    - name: Stop services
      if: always()
      run: ./scripts/stop-server-for-e2e.sh
    - name: Upload screenshots on failure
      if: failure()
      uses: actions/upload-artifact@v4
      with:
        name: e2e-failure-screenshots
        path: client/openastroara_client/integration_test/screenshots/
```

**Why Linux x64 only in the initial release:**

- Mobile builds deferred — see the `P1`–`P5` issue backlog per §18.G (no iOS/Android in CI)
- macOS + Windows E2E adds runner cost without much new coverage (UI is Flutter — identical rendering across desktop platforms)
- Linux x64 is the native CI environment + matches the production Pi (Linux ARM64) closely enough that platform-specific UI bugs are caught in §14.2 widget tests + §14.6 manual UI screenshots
- A future release may expand to macOS + Windows runners if Flutter platform-specific bugs emerge

**Runtime:** ~3-5 min per E2E test; 5 tests ≈ 15-25 min total CI time. Runs in parallel with other CI jobs to keep total wall-clock within ~30 min budget.

**Cost vs. value:** real bugs caught by E2E that unit + widget tests miss:
- DTO shape changes that compile fine on both sides but mismatch at JSON boundary
- WS event-type typos (`frame.complete` vs `frame.completed`)
- Race conditions in §32 reconnect flow
- Idempotency-key collisions between sequence start retries
- Wizard → profile-load → sequence-start happy path regressions

**§14.9 gate:** Phase 14 doesn't pass until all 5 E2E tests are green on Linux x64 CI. Phase 15 manual RPi smoke (per §22.3) is unchanged — it tests real hardware including ARM64-specific behavior.

**§14.9 search registry entry:** added under §14.8 above (`testing.e2e_smoke`).

---

## 15. Build + verification gate (run after every phase)

Run `scripts/pre-pr-check.sh` (per §14.4) — same script the AI runs before every PR, exercises the full gate.

```bash
# All-in-one, exits non-zero on any failure:
scripts/pre-pr-check.sh

# Or, equivalently, run the pieces manually:

# Server
dotnet restore OpenAstroAra.sln
dotnet build OpenAstroAra.sln -c Debug --nologo
dotnet test  OpenAstroAra.Test/OpenAstroAra.Test.csproj -c Debug --nologo --logger "console;verbosity=minimal"

# Client (Phase 11 onward)
cd client/openastroara_client
flutter analyze
flutter test
cd -

# Cross-platform publish smoke (Phase 10 onward)
dotnet publish OpenAstroAra.Server -c Release -r linux-arm64 --self-contained -o /tmp/publish-test
```

Gate is green when:
1. `dotnet build` succeeds with zero errors. New warnings are noted in the PR description.
2. `dotnet test` green for every previously-passing test (unit + integration per §14.1). Tests dependent on deleted WPF UI types from §4.2 are deleted (not skipped).
3. `flutter analyze` returns no errors (warnings OK, logged).
4. `flutter test` + `flutter test integration_test/` pass (per §14.2).
5. `dotnet publish -r linux-arm64` succeeds.
6. From Phase 10: published server responds to `/api/v1/server/info`.
7. Settings-registry check passes if any PR in the phase touched profile schema or settings UI (per §14.1 + COMMIT-PR-RULES.md).
8. For PRs touching user-visible Flutter UI: manual screenshots attached to the PR (per §14.6).
7. From Phase 11: `flutter run -d macos` reaches the server-discovery screen without exceptions.

If the gate fails and you cannot fix it within ~5 attempts, revert the last commit, write up the failure in the PR (or a GitHub issue if you abandon the approach), try a different approach. **Do not push a broken commit.**

---

## 16. Stuck-state policy

- **Compile error you can't immediately solve:** comment out the smallest region with `// PORT_BLOCKED: <reason>`, make the file compile with `throw new NotImplementedException("PORT_BLOCKED: <reason>")`, open a `P1`–`P5` GitHub issue for it. Move on.
- **API design ambiguity:** pick a REST-conventional shape (nouns for resources, HTTP status codes per semantics), document in `design/API_CONTRACT.md`. Do not paralyze.
- **Flutter package missing for a need (e.g., FITS parsing):** vendor a minimal implementation in `client/openastroara_client/lib/<feature>/` rather than depending on an unmaintained package.
- **NINA logic depends on a WPF type internally (Dispatcher, RoutedEventArgs, etc.):** replace with `SynchronizationContext` or plain async/await. Patch in place.
- **Tempted to ask the user:** pick the option this document or §0 rule 1 prescribes. Write the decision down. Continue.

---

## 17. Fork hygiene — naming, identifiers, MPL preservation

### 17.1 Names and identifiers

| Identifier | Value |
|---|---|
| Brand short | **ARA** (all caps — hero, About large text, marketing) |
| Brand long / display name | **OpenAstro Ara** (window title, README hero, About publisher line) |
| Publisher / org | **Open Astro** |
| Solution file | `OpenAstroAra.sln` |
| Project namespace prefix | `OpenAstroAra.*` |
| Server executable | `OpenAstroAra.Server` |
| Client app name | `OpenAstro Ara` |
| iOS/macOS bundle ID | `org.openastro.openastroara` (`macos/Runner/Configs/AppInfo.xcconfig`, `ios/Runner.xcodeproj`) |
| Android app ID | `org.openastro.openastroara` (`android/app/build.gradle.kts` `applicationId` + `namespace`) |
| GitHub repo (monorepo) | `github.com/open-astro/openastro-ara` |
| Server log path | Linux: `/var/log/openastroara/`; macOS dev: `~/Library/Logs/OpenAstroAra/`; Windows dev: `%LOCALAPPDATA%\OpenAstroAra\Logs\` |
| Server config path | `/etc/openastroara/` (Linux); equivalents on dev OSes |
| Client local storage | platform-default app data dir, scoped to bundle ID |
| Version | One root `VERSION` file (`X.Y.Z` or `X.Y.Z~betaN`) drives the daemon, the client constant and `pubspec.yaml`; spellings in `docs/RELEASES.md` |
| Phase tags | `phase-N-complete` |
| Release tag form | `vX.Y.Z` or `vX.Y.Z-beta.N`, on `stable/X.Y` (`docs/RELEASES.md`) |
| App icon / branding assets | placeholder during AI port; `TODO(branding): replace before public release` markers wherever icons are referenced |

### 17.2 MPL 2.0 preservation

**Sacred files (do not modify, do not delete):**
- `LICENSE.txt`, `COPYING`, `AUTHORS` (append-only), `3rd-party-licenses.txt` (update as deps change)

**Add at repo root:**
- `NOTICE.md`:
  > OpenAstro Ara (ARA) is a derivative work of [N.I.N.A. (Nighttime Imaging 'N' Astronomy)](https://github.com/isbeorn/nina) by Stefan Berg and contributors, used under the Mozilla Public License 2.0. Original copyrights are preserved in every source file. ARA is not affiliated with or endorsed by the N.I.N.A. project.
- `README.md` rewrite (first paragraph mentions the lineage; links to `design/PORT_PLAYBOOK.md` for contributors curious about the port's planning)
- `docs/DEPLOY.md` (RPi server install)

**Add in `design/`** (working/design docs, not shipped):
- `design/API_CONTRACT.md` (API design log)
- (Plus `design/PORT_PLAYBOOK.md` and `design/COMMIT-PR-RULES.md`. `archive/GAPS-ARA.md` and the §1 tracking files were retired on 2026-09-28.)

### 17.3 Per-file headers

C# (modified or new files in ported projects):

```csharp
#region "copyright"
/*
    Copyright © 2016 - 2025 Stefan Berg <isbeorn@hotmail.com> and the N.I.N.A. contributors
    Copyright © 2026 - present Open Astro contributors

    This file is part of the open-source OpenAstro Ara project.

    This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
    If a copy of the MPL was not distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/
#endregion "copyright"
```

Dart (client — new code, no NINA lineage):

```dart
// Copyright (c) 2026 Open Astro contributors.
// Licensed under the Mozilla Public License, v. 2.0.
// https://mozilla.org/MPL/2.0/
```

Rules:
- File the AI does not modify → header unchanged.
- Existing NINA file the AI modifies → append Open Astro line below Stefan's existing line.
- New file in a port-touched C# project → both copyright lines, MPL header.
- New file in `OpenAstroAra.Server` or `client/` → Open Astro line only.

---

## 18. Feature decisions (baked-in)

### 18.A — Updater: **DROP**
No in-app updater. README points users to GitHub Releases. Server announces its version in `/api/v1/server/info`; client displays "Server version X — see GitHub for updates."

### 18.B — Plugin system: **DEFERRED — see the `P1`–`P5` issue backlog**
Phase 0.5 deletes `NINA.Plugin` entirely. No plugin loader, no browser UI in the client, no SDK published. Plugin design happens post-release once architecture is stable.

### 18.C — Telemetry: **LOCAL LOGS ONLY, NO NETWORK**
Server: Serilog file sink, daily rotation, 14-day retention.
Client: in-app log viewer fed by server's WebSocket log stream. Optional "Save logs to file" button.
**No network calls** for analytics, crash reporting, telemetry. Strip any pre-existing Sentry/AppInsights references.
Crash handling: server logs unhandled exceptions and continues where safe. Client shows a "Disconnected — server may have crashed; check Pi" toast.

### 18.D — Community / branding links
- README, About, Help → `github.com/open-astro/openastro-ara` and `github.com/open-astro/openastro-ara/discussions`
- No Patreon/donate/Discord links until those channels exist; `TODO(community): add links when channels exist`

### 18.E — Localization: **ENGLISH AND BRAZILIAN PORTUGUESE**
Delete `crowdin.yml`. Delete non-English `Locale.*.resx`. Hard-code `CultureInfo.InvariantCulture` where formatting was locale-influenced. The first plan was English only; since #1484 the client has a language picker with English and Brazilian Portuguese (its texts are in `lib/l10n/`).

### 18.F — Code signing: **SHIP UNSIGNED**
- Server: no signing (Linux daemons don't typically sign).
- Client: unsigned macOS/Windows desktop. README documents per-OS bypass:
  - macOS: right-click → Open, or `xattr -d com.apple.quarantine "/Applications/OpenAstro Ara.app"`
  - Windows: SmartScreen → More info → Run anyway
  - Linux: nothing to bypass; the package manager installs the package file (§75.5)
- iOS/Android out of scope for the initial release (per §18.G + §41 mobile-deferred decision (ROADMAP))
- `TODO(signing): revisit when project has funding` in release workflow

### 18.G — Distribution formats: **DESKTOP ONLY for now; mobile deferred — see the `P1`–`P5` issue backlog**
- **Server**: `.deb` for `arm64` via apt.openastro.net per §34 (primary); `.tar.gz` of self-contained publish (`linux-arm64`, `linux-x64`) as a fallback tarball for manual installs.
- **Client (desktop only for now)**:
  - macOS: `.dmg` via `create-dmg`, unsigned (per §18.F)
  - Windows: `.zip` of release build (later `.msix`), unsigned
  - Linux desktop: a tarball, a `.deb`, a `.rpm` and an Arch package, plus an AUR `-bin` recipe (#1203, §75.4). No Flatpak; the AppImage planned here first was superseded
- **Client mobile (iOS / Android): deferred — see the `P1`–`P5` issue backlog.** Mobile distribution requires:
  - Apple Developer Program account ($99/yr) for any iOS distribution including TestFlight
  - Google Play Console account ($25 one-time) for Play Store distribution
  - Per-platform review processes (App Store ~2–7 days, Play Store ~hours-to-days)
  - Ongoing signing-cert + privacy-manifest + capabilities maintenance per OS update
  - Per-platform manual QA each release (Flutter web-target isn't a substitute — different code paths trigger different bugs)
  - This effort is real but disproportionate to the initial release's "validate the architecture" goals. Deferring it lets the desktop client + server stabilize first and lets the project decide whether to fund the accounts based on early-adopter signal.
- The §41 mobile companion *spec* still informs today's API design (so future mobile builds don't require server changes) — but no mobile builds ship in the initial release.
- All built by GitHub Actions on tag push (desktop platforms only in the initial release).

### 18.H — Branding assets
Placeholders during port. Every icon/splash/logo reference carries `TODO(branding): replace with ARA asset before public release`. User supplies real assets.

### 18.J — Imaging scope: DSO + comets via Alpaca; planetary via §77 native capture
**SUPERSEDED IN PART (2026-08-02, §77):** this section originally declared planetary/lunar lucky-imaging "out of scope, permanently" because ASCOM Alpaca has no video API (the `IVideo` interface is deprecated and unsupported by Alpaca) and §52 commits ARA's *Alpaca* path to still imaging. The Alpaca-side reasoning stands unchanged — high-frame-rate capture will never go through Alpaca, and the still-imaging pipeline stays DSO + comets (30 s – 900 s exposures, where the image-grab API is the right primitive; NINA has the same protocol limitation). What changed: §77 adds planetary/SER capture as a first-class mode **outside** the Alpaca path — the daemon P/Invokes the vendor SDK `.so` directly (the one documented §52 exception), so SER output, ROI capture, and 100–500 fps workflows are now IN scope via §77's engine, mode-gated behind the §77.2 Alpaca disconnected-window. Statements elsewhere in this doc that cite §18.J for "planetary permanently out of scope" are corrected to "out of scope *for the Alpaca imaging path*; handled by §77."

### 18.I — Plate solving
- **ASTAP** (decided in ADR 0007). Cross-platform; users download per OS from astap.nl. Server config exposes ASTAP binary path + **one or more star-database paths**; per-OS binary defaults attempted on first run:
  - Linux: `/opt/openastroara/astap_cli` — the solver bundled with the daemon: OpenAstro's multi-core fork of `astap_cli` (git submodule `third_party/astap`, branch `ara` of open-astro/astap: Han Kleijn's `main` plus an OpenAstro patch, built by `scripts/build-astap-cli.sh` on every publish). Han's v2026.11.01 threads the spiral database search; the patch also spreads the FITS load, binning and star detection over every core: on a 4-core Pi a hinted solve of a 26 MP frame takes 0.63 s against Han's 1.6 s, a blind solve 2.7 s against 3.7 s; its output is identical to Han's build at any thread count. `ASTAP_THREADS` / `-threads n` cap the cores. Profiles that still name a stock binary (`/usr/bin/astap_cli` from Debian's `astap-cli`, the GUI package's `/usr/bin/astap`, the astap.nl `.deb`'s `/opt/astap/astap_cli`) are migrated to the bundled one by `SolverPathMigration`; any other path is the user's and stays
  - macOS: `/Applications/ASTAP.app/Contents/MacOS/astap`
  - Windows: `%PROGRAMFILES%\astap\astap.exe`
- **Star databases — FOV-aware, multi-database.** The solver engine is the same across the whole field-of-view span (wide nebula → tiny galaxy); what actually determines whether a frame solves is the **star-database depth matched to the rig's pixel scale / FOV**. ASTAP ships several swappable Gaia-based databases, and the config must support **more than one installed at once** rather than a single fixed path:
  - **Wide / very wide field** (short focal length, large FOV) → coarse, shallow database (e.g. `W08` / `G05`) — fast, avoids drowning in stars.
  - **General all-purpose** (1–6°, most refractors and lenses) → `D05` (500 stars/deg², 109 MB) — covers the bulk of sessions; `D50` leads the 0.5–1° sub-degree band.
  - **Narrow field / tiny galaxies** (under 0.5°: long focal length, small sensor, few bright stars in frame) → `D80` (8000 stars/deg²) — enough faint Gaia stars to get a match where shallow catalogs fail. `H17` / `H18` are the legacy deep databases ASTAP has retired: still accepted when installed, never recommended. Under 0.15° nothing solves (the wizard says so).
  - **Selection:** the server picks the appropriate installed database from the active rig's computed FOV / pixel scale (focal length + sensor + binning) and names it to ASTAP per-solve with `-D <abbrev>` alongside `-d <database_dir>` (only when more than one is installed; see Status). A lone database is used for every solve; a warning when the FOV falls outside its useful range is not built yet. Exact database names/magnitude limits track astap.nl and may evolve — config stores paths, not hard-coded catalog identifiers.
  - **Status (2026-09-22, #1094):** `ASTAPSolver` now passes `-d <database_dir>` from the profile's plate-solve index path (`ASTAPDatabaseLocation`, bridged from `PlateSolveSettingsDto.IndexDownloadPath`, default `/var/lib/astap`); a configured directory that is missing or empty logs one warning per daemon run and falls back to ASTAP's own lookup. Since #1121, when more than one database sits in that directory the daemon names one with `-D <abbrev>` (`AstapStarDatabase.Select`, five bands: under 0.5° D80 first, 0.5–1° D50 first, 1–6° D05 first, above 6° G05 first and above 20° W08 first — the 6° and 20° cut-offs are ASTAP's own auto-selection thresholds, the 0.5° and 1° ones are this project's ladder — each falling back down the installed list), a stock solver path (`/usr/bin/astap`, `/usr/bin/astap_cli`, `/opt/astap/astap_cli`) migrates to the bundled `/opt/openastroara/astap_cli` once that binary is on disk (#1136), and Settings → Plate solving shows the directory's status (`GET /api/v1/platesolve/database`). The server-side download flow shipped in #1136 (PR #1417): D80/D50/D05/G05/W08 are Data Manager packages (D05/D50 since #1423) (release assets on open-astro/sky-data), installed under the index path one subdirectory each, with the Recommended flag from the profile's field of view; docs/DEPLOY.md step 3 points at Settings → Sky data. A blank index path means the default directory on every side (`SolverPathMigration.EffectiveIndexPath`). §36.10's rig-specific recommendation shipped with the setup wizard's reducer field and database section: `AstapStarDatabase.RecommendedFor` is the ladder (W08 > 20°, G05 > 6°, D05 ≥ 1°, D50 ≥ 0.5°, D80 below, nothing under the 0.15° floor), `POST /data-manager/solver-recommendation` answers per camera (imaging + guide, OAG through the main optics), and the fifth screen downloads the picks after Save. Still open: the "Solve a test image" setup step.
- **Where ASTAP + databases live** (decided in ADR 0007): a **server-managed, Pi-side asset** — the same storage domain as FITS frames / profiles / calibration (§29, on the **mandatory USB drive**), and explicitly *not* the WILMA/client-side sky-data domain (§36's historical Data Manager design for HiPS surveys / DE440, which downloaded to the client). Consequences:
  - **Downloads execute server-side.** The wizard (running in WILMA) does not fetch databases to the client and copy them over — it calls a **server endpoint** that downloads the selected database(s) from astap.nl directly onto the Pi's USB storage, where ASTAP reads them. Client only triggers and shows progress (mirrors the §36.2 background-download UX, but the bytes land on the Pi).
  - **"Browse" = the Pi's filesystem.** Any path picker for binary/database location browses the **server's** filesystem via the server API, not WILMA's local disk.
  - **Default install location** is under the server's USB data root (per §29), e.g. `<usb-root>/astap/databases/`, so databases survive on the same drive policy as the rest of the Pi-side data and don't consume the SD card.
- **Solve robustness — hinted → blind failover (validated against a real ASTAP failure, 2026-06-02).** A hinted solve hands the mount's *reported* position to ASTAP as `-ra`/`-spd` and bounds the search to `-r <SearchRadius>` (default 30°). If that reported position is wrong — mount unsynced, parked, or still near the home/pole position — ASTAP searches the wrong patch of sky and returns `PLTSOLVD=F`, regardless of how good the frame is. Diagnosed example: RedCat 91 (448 mm f/4.9) + ASI2600MM, L frame, target at Dec −19.5°, but NINA passed `-spd 177.9` (≈ Dec +87.9°, the pole) with `-r 30` — the search circle never overlapped the real field. FOV (`-fov 2.008`), pixel scale, D80 database, and star count were all correct; only the position hint was bad. The lesson: **the thing that makes the ASIAIR "just work" is that it effectively always blind-solves and never trusts a stale mount position.** ARA's design already mirrors this:
  - **Already handled (verified present, no new code):** `ASTAPSolver.ReadResult` returns `Success=false` (not an exception) on `PLTSOLVD!=T`, so `ImageSolver.Solve`'s blind failover fires (on by default: `BlindFailoverEnabled=true`, `BlindSolverType=ASTAP`) — it drops the coordinates and retries blind via ASTAP `-r 180` whole-sky. `CenteringSolver.Center` then syncs the mount to the solved coordinates (`CenteringSolver.cs:107`) and re-slews, so a single blind solve repairs the bad mount position for every subsequent hinted solve. This is why ARA recovers from the failure above **without** astrometry.net.
  - **Done (this branch):** decoded failover logging — `ImageSolver.cs` now logs the hint coordinates + search radius at `Info` before falling back, so a bad/unsynced mount position is visible in the log instead of presenting as a silent slow retry (this is the only reason the example above was diagnosable — it required reading the `.ini` `CMDLINE`). Also corrected the misleading `-ra` comment in `ASTAPSolver.cs`: ASTAP's `-ra` is in **hours** and `Coordinates.RA` is in hours — the value is correct; do not "fix" it to `RADegrees`.
  - **Planned (needs telescope-mediator plumbing; not release-critical):** gate the hinted attempt on mount sync/park state — when the mount reports no valid sync / parked / near-home, pass `Coordinates=null` up front to skip the doomed hinted pass and go straight to blind. This is prevention rather than recovery, and avoids one wasted solve attempt per bad-position event.
  - **Explicitly NOT doing — search-radius escalation.** The binary hinted (`-r 30`) → blind (`-r 180`) path already covers the bad-hint case. A larger *hinted* radius only slows ASTAP and raises false-match risk; multi-tier escalation adds complexity for no gain over the blind retry.
  - **Dependency on the FOV-aware `-d` work above:** blind failover only *succeeds* if the Pi-side database has adequate sky coverage at the rig's FOV. Wiring `-d <database_dir>` (the Phase 8 code gap) is therefore also failover insurance, not just a wide-field nicety.
- **Astrometry.net**: **deferred — see the `P1`–`P5` issue backlog.** ASTAP covers 99% of astrophotography solving needs and is well-maintained, ARM64-native, cross-platform. Adding astrometry.net means another binary management workflow, another index-file download manager (4100 / 4200 / 5000-series catalogs, ~1-30 GB each), and another solver-tuning surface — not worth the complexity for the initial release. Phase 8 strips astrometry.net call sites from inherited NINA code; a future release may add it back if there's user demand.
- **PlateSolve2** and the other NINA solvers (local astrometry.net, PlateSolve3, All Sky Plate Solver, TheSkyX ImageLink, PinPoint): deleted entirely (#1701). A persisted profile that still names one deserializes and resolves to ASTAP, with one warning per run.

---

## 19. Auto-approve safety rails

### 19.1 Git safety

- **Branch allowlist:** AI may push per-PR feature branches matching `phase/<N>[-<letter>]-<short-name>` (slash namespace + hyphenated words, e.g., `phase/0.5a-plugin-strip`, `phase/12h-settings`, `phase/38k-13-focuser-mediator`) plus a small set of named prep branches (e.g., `prep-ci`), `rules-*` for rules/playbook upkeep branches (the namespace §22.2 has always listed as driver-created), and `chore/<short-name>` for maintenance work that is not a port phase (skill and doc upkeep, CI cleanups). Each branches from `master` and merges back to `master` via PR. AI never commits directly to `master` — it lands only via merged PRs. All other branches are off-limits without explicit user instruction. **Naming note:** the slash namespace is now valid because there is no longer a branch literally named `phase` or `port/ara` to collide with it (the old flat-name workaround was forced only while `port/ara` existed as a branch — retired 2026-06-02). See `design/COMMIT-PR-RULES.md` per-phase rhythm section for the branch diagram.
- **AI merges PRs under a strict merge-gate** (policy revised 2026-05-23 from "AI never merges" after the user granted full merge authority in PR #2; tightened later same day after user direction "wait for rabbit … we need checks and balances" in PR #9 thread). The AI merges a PR when **all** of the following hold:
  - All required CI checks are `pass` — or `skipping` **because CI's documented path gate skipped them** (`.github/workflows/ci.yml`'s `changes` job, #1020: a docs-only PR skips six jobs — six check contexts, of which two are required: `server-build` and `registry-gate`. The other four — both Alpaca jobs, `analyzer-gate`, and `client-build`, which appears once under its literal uninterpolated name `Client (native build) — ${{ matrix.target }}` because a matrix skipped at job level never expands — are not required contexts but will also read `skipping`. The three required `Client (analyze + test) — <os>` contexts come from the always-running reporting jobs `client-test-linux` and `client-test` and report `pass`, not `skipping`, because a matrix job skipped at job level never expands and its required contexts are never reported at all — see #1025. Their shard jobs read `skipping`; the desktop shards appear once under the literal name `Client (analyze + test) — ${{ matrix.os }}, shard ${{ matrix.shard }}/3`). No `pending`, no `failure`. A `skipping` that is *not* attributable to that gate — a job skipped because one of its `needs:` failed, or by an `if:` the merging agent cannot account for — is **ambiguous, not clearance**: post `Held for human review` and stop. The distinction matters because GitHub counts a skipped required context as satisfied, so "skipped" alone cannot be trusted to mean "did not need to run"; the reason has to be checked. (Amended 2026-09-19 in PR #1021, which introduced the path gate, at the user's direction after the AI flagged that editing this gate autonomously was not its call.) **Second amendment, 2026-09-19, again at the user's direction** ("I want to make sure we are thinking thoughtful with CI so we are not running things when we do not need to"): the `changes` job now also emits `dotnet` and `client`, so the four NON-REQUIRED contexts above — both Alpaca jobs, `analyzer-gate`, and `client-build` — can read `skipping` on a PR that is **not** docs-only. A client-only PR skips the three `dotnet` jobs; a PR touching neither the .NET graph nor `client/` skips all four. That is attributable and therefore clearance. The two REQUIRED contexts (`server-build`, `registry-gate`) and the three reporting `client-test` contexts are deliberately left on `docs_only` alone, because a skipped required context is counted by GitHub as satisfied and a classifier bug there would merge a broken PR with nothing red. Classification is `scripts/classify-changed-paths.py`, unit-tested in `scripts/tests/` (which the Sanity job runs), including a differential against the shell it replaced; read that script to attribute a skip, and treat a skip it does not explain as ambiguous.
  - **The reviewer has actually reviewed the current head** — a `claude[bot]` comment (or `github-actions[bot]` on the fork path) whose `updated_at` is at or after the last push, carrying a sign-off marker (`Approved` / `Issues found`). A green `review` status check **does not satisfy** this gate on its own: that check only asserts a comment was posted, never that it was clean, and a comment older than the last push is the previous round's verdict on code that has since changed. The PR must also be quiescent (no new comments, no new commits) for ≥3 minutes after the review lands.
  - All **Defects** in that review have been addressed via additional commits on the same sub-branch (per the review poll-and-fix loop in COMMIT-PR-RULES.md). **Notes never block a merge.** Disagreements have reasoned replies; out-of-scope items are tracked in the `P1`–`P5` issue backlog
  - AI self-review against the playbook scope is clean (no out-of-scope changes, no unexplained deletions, no half-finished states per §0.3)
  - At a phase boundary: verify the expected `phase-N-complete` (and applicable `phase-N-<letter>-complete`) tag has been pushed for the work being merged

  **No review, no merge.** `.github/workflows/claude-review.yml` runs automatically on `opened` and `synchronize`, so pushing a fix is what re-reviews a PR — AI never @-mentions or hand-retriggers a reviewer, and there is no self-review fallback (`/review` does not satisfy this gate). If no review has appeared the run is still in flight, and AI waits. Two cases can never produce one: a PR that edits `claude-review.yml` (the action refuses to run when the workflow differs from the default branch, and the assert step exempts it — `claude-review.yml:218-228`) and a fork PR without the `safe-to-review` label. Both are `Held for human review @<user> — <reason>`, never a merge on green CI alone. No "strict-letter" merge-on-skip — that defeats the checks-and-balances purpose of the gate.

  Merge method: `gh pr merge <PR>` hands the PR to the merge queue, which **squashes** it onto the latest `master` — **except that a PR carrying a phase or sub-phase tag bypasses the queue with `--admin --merge`**, because a squash rewrites the head the tag points at and strands the tag off `master` (§0 rule 9, §22.1 step 5). **Never pass `--delete-branch`:** `gh` rejects it on a queue branch, and the repo's delete-on-merge setting removes a same-repo head and leaves a fork head, which belongs to the contributor, alone (#1031; §22.2, `/pr-checker` Step 4). Pull `master` and continue.

  If any of the gate conditions are ambiguous or the AI is uncertain whether to merge, it posts "Held for human review @<user> — <reason>" instead of merging. The user can override either way.
- No `git push --force` or `--force-with-lease`. Plain `git push` only.
- No `--no-verify` on commits.
- No `git reset --hard` without first creating `backup-<timestamp>` tag.
- No deleting branches, remotes, or stashes on the remote.
- **Local refs (#1028):** a *local* branch may be deleted with `git branch -D <name>` only when its head is **exactly** the `headRefOid` of a PR already merged under that name (`gh pr list --head <name> --base master --state merged --limit 100 --json headRefOid` — `--base master` because the claim is about `master`, `--limit 100` because a long-lived placeholder name outgrows the default 30) — i.e. the ref is the squash-merged leftover `--delete-branch` could not reach, and every byte on it is in `master` by content. A ref carrying anything beyond that head stays a Held, and so does any name (local ref reusable, retirable or absent) whose `origin/<name>` still exists at a commit `master` does not contain (`git ls-remote --heads origin refs/heads/<name>` non-empty and not an ancestor of `origin/master` — the full ref name so a `someone/<name>` ref cannot match: an aborted PR or a hand merge without `--delete-branch`), because the eventual push would be rejected non-fast-forward and the driver may not clear the remote ref (#1047, #1057). Local only, never `push --delete`; `-D` is needed because after a squash `-d` cannot see the merge. The port-driver skill §5 step 2 is the only `-D` caller (`/pr-checker`'s end-of-run `git branch -d` is the ordinary already-merged delete, which `-d` itself refuses otherwise).
- No history rewriting (`filter-branch`, `filter-repo`, interactive rebase).
- Tags: `phase-N-complete` (or `phase-N-<letter>-complete` for sub-PRs) at boundaries, `backup-<timestamp>` before destructive ops. Push the named ref — `git push origin <tag>` — **not** `git push --tags`: `--tags` pushes every local tag, which would publish the `backup-<timestamp>` tags this same section mandates before a `reset --hard`, and this section's bias against deleting refs on the remote makes tidying them up awkward.

### 19.2 Filesystem safety

- No `rm -rf` outside `bin/`, `obj/`, `client/openastroara_client/build/`, and the explicit deletion lists in §4.2.
- No modifications outside repo root.
- No installing global tools (`dotnet tool install -g`, `brew install`, `apt install`, `npm install -g`, `flutter pub global`). Local-to-repo only.
- No modifying system state (PATH, shell config, dotfiles outside repo).
- No writing to `~/`, `/etc/`, `/usr/`, `/var/`, `~/.ssh/`, `~/.aws/`, `~/.config/git/`, `~/.gitconfig`.

### 19.3 Network safety

- No authenticated network calls except `gh` (GitHub CLI) and `git push origin`.
- No POSTing telemetry, analytics, crash reports.
- Allowed: `dotnet restore` (NuGet), `flutter pub get` (pub.dev), `gh` commands, package metadata.

### 19.4 Secrets safety

- Do not commit `.pfx`, `.key`, `.pem`, `.env`, `appsettings.Secrets.json`, `secrets.dart`, or files containing `password`/`secret`/`token`. Add patterns to `.gitignore` if found. (There is no server auth today per §67, but the rule still applies — protects against future remote-access tokens, plus any third-party API keys that may show up in dependencies or example configs.)
- Do not echo or log API keys, tokens, auth headers that may exist in third-party integrations or future remote-access mode.

### 19.5 Scope safety

- Do not edit `design/PORT_PLAYBOOK.md` rules autonomously (maintainer-authoritative); `design/API_CONTRACT.md` is append-only.
- Do not edit `.git/`, `.claude/`. Exception (PORT_DECISIONS 2026-09-24, #1101): a
  maintainer's `chore/*` PR may add or change Claude Code skills under `.claude/skills/`,
  including their helper scripts; the port driver itself still never touches `.claude/`.
- `.github/workflows/` is owned by the playbook: the full CI matrix per §14.3 lands at Phase 14. Pre-Phase-14 edits are permitted only to (a) replace the stale upstream NINA CI that would otherwise red-flag every PR (the progressive placeholder in `prep-ci`) and (b) grow that placeholder at the documented phase boundaries (Phase 0.5p, Phase 4, Phase 11) on the way to §14.3 (which, since #1036, documents the matrix as it stands rather than the target). Any other workflow change before Phase 14 requires explicit user instruction.

---

## 20. Quota-resume protocol

Historical. The protocol resumed from `design/PORT_PROGRESS.md` + `design/PORT_TODO.md`, both retired 2026-09-28 (git history). A resumed session now reads `git status`, `git log --oneline -20`, the open PRs, and the `P1`–`P5` GitHub issues.

---

## 21. Localization

NINA's languages are gone; the client has its own texts (§18.E). The English `Locale.resx` is preserved for remaining `Locale.Instance[...]` references in non-UI code. All other language files were deleted in §4.3.

When porting NINA logic into ASP.NET Core endpoints, replace `Loc.Instance[...]` in API responses with hard-coded English strings — the API does not localize. The client does: it has English and Brazilian Portuguese (#1484).

---

## 22. Direct-to-master merge model + Phase 15 final pass

### 22.0 Merge model (simplified 2026-06-02 — integration branch retired)

This is a **single-developer** port. Each PR branches from `master` and merges **directly back to `master`** once the §19.1 merge-gate clears — there is no `port/ara` integration branch and no separate promotion step. (History: an earlier two-step model branched sub-PRs into `port/ara` and periodically promoted `port/ara → master`. For a solo team that just doubled the PR count — a sub-PR *plus* a promotion PR per change — with no batching benefit, since promotions already happened every phase. Retired in favor of standard GitHub Flow; see PORT_DECISIONS 2026-06-02.) Properties this preserves:

- Visibility: `master` shows real progress continuously (it always did under periodic promotion; now with less ceremony).
- Risk: each per-feature PR is small and independently revertable — the same property the old periodic promotion bought, without the extra hop.
- Release ergonomics: `master` always reflects the most-recently-validated work; nightly snapshot tooling (future §34) publishes from `master`.

### 22.1 Per-PR procedure

For each phase or sub-PR:

1. Branch from up-to-date `master`: `git checkout master && git pull && git checkout -b phase/<N>-<short-name>` (naming per §19.1).
2. Do the work, run the §15 gate, push the branch, open the PR **targeting `master`**.
3. Run the review poll-and-fix loop (COMMIT-PR-RULES.md). The §19.1 merge-gate applies: CI green + review reviewed + no unresolved actionable findings + clean self-review.
4. At a **phase boundary**, tag the PR's head immediately before merging it — `git fetch --prune origin && git fetch origin "pull/<PR>/head" && git tag phase-N-complete "$(gh pr view <PR> --json headRefOid --jq .headRefOid)" && git push origin phase-N-complete` (sub-phase tags `phase-N-<letter>-complete` where the sub-phase is a coherent milestone — judgment call). Name the ref explicitly — an unqualified `git tag` tags whatever is checked out, which on a resumed iteration is `master`, i.e. the commit *before* this PR. Tag the **head OID the API reports**, not `origin/<branch>`: a fork-head PR has no such remote-tracking ref and `git tag` fails to resolve it, hence the explicit `pull/<PR>/head` fetch. `.claude/skills/port-driver/SKILL.md` §3b carries the same snippet with its empty-OID bail and its two pre-push verifications (`git rev-parse <tag>^{commit}` against `$HEAD_OID`, and a re-read of `headRefOid`), which are load-bearing because §19.1 bars deleting a wrong tag from origin; keep the two in step. The tag goes on last because §19.1 requires it on the work being merged, and any review round that produces a fix commit moves that head.
5. **Merge to `master`** with `gh pr merge <PR>`, which hands it to the merge queue; the queue squashes it, and the repo's delete-on-merge setting removes a same-repo head and leaves a fork head alone (#1031). **A PR carrying a phase or sub-phase tag must use `--admin --merge` instead:** a squash replaces the tagged commit with a new one and the head branch is removed, leaving the tag unreachable from `master` and invisible to `git describe master`. Pull `master` and continue.

### 22.2 Branch cleanup (continuous)

The repo's delete-on-merge setting removes merged same-repo feature branches from origin immediately (a fork head keeps its branch — `isCrossRepository` true, #1031). Locally, `git fetch --prune` removes the stale tracking refs. If a stale branch is found on origin (e.g., from an aborted PR), it can be deleted with `git push origin --delete <branch>` — but only branches AI itself created (`phase/*`, `prep-*`, `rules-*`, `chore/*`); never delete `master` or branches the user created. `chore/*` is in that list because §19.1's allowlist lets AI create it; a `chore/*` branch AI did not create is a contributor's and is never deleted from here. Because `chore/*` is also the community namespace (COMMIT-PR-RULES.md future-scope section) and git carries no authorship signal, that rule has a **mechanical probe** (#1033), run before any `git push origin --delete chore/…`:

```shell
ME=$(gh api user --jq .login); [ -n "$ME" ] || exit 1
# --limit 100 truncates silently: a full page may hide a foreign author past the cut, so Hold on it (#1050).
[ "$(gh pr list --state all --limit 100 --head "chore/<name>" --json number --jq length)" -lt 100 ] || { echo "Held for human review -- chore/<name> has 100+ PRs, listing truncated"; exit 1; }
# Cross-repo rows are a fork's branch of the same name, not this origin ref: discard them (#1040).
AUTHORS=$(gh pr list --state all --limit 100 --head "chore/<name>" --json author,isCrossRepository --jq '.[] | select(.isCrossRepository == false) | .author.login' | sort -u)
# Delete only when at least one PR exists for that head AND every one of them is ours.
[ -n "$AUTHORS" ] && [ "$AUTHORS" = "$ME" ] || { echo "Held for human review -- chore/<name> authorship inconclusive"; exit 1; }
```

`--head` matches head branch *names*, including fork heads; the `isCrossRepository == false` filter keeps only PRs whose head is this origin's ref, so a same-named fork branch cannot vouch for it (#1040). The decision table -- no rows, a foreign author, a mixed set, a full (possibly truncated) page, or an API failure all Hold; only "every same-repo PR on this head is ours" deletes -- is mirrored by `ProbeMirrors` in `scripts/tests/test_port_driver_guards.py` (#1038), and the fence itself is hash-pinned there by `MirrorPin` (#1050). Never delete on a guess. It is the mechanical form of the authorship rule the port-driver skill's scenario A states in prose ("you authored it"). The comparison is deliberately strict: if the driver's PRs are opened under a different identity from the token running the cleanup (an app/bot login vs. a maintainer PAT), it always Helds — that is the safe direction, and loosening the comparison is not the fix; align the identities instead. No merge passes `--delete-branch` any more: `gh` rejects it on a queue branch, and the repo's delete-on-merge setting leaves a fork head, which belongs to the contributor, alone.

### 22.3 Phase 15 (final release pass)

1. Sweep every `// TODO(port)` and `// PORT_BLOCKED`: each is resolved, or explicitly accepted with a `P1`–`P5` GitHub issue (#1174 tracks the remainder).
2. Run the gate one more time including `-c Release` and `flutter build` for every desktop platform (macOS / Windows / Linux per §18.G).
3. Smoke test end-to-end:
   - Bring up `OpenAstroAra.Server` on a Linux ARM64 host (Pi or Docker).
   - Launch the Mac client. Discover via mDNS. Connect (no token; see §67).
   - Verify equipment dashboard shows AlpacaBridge-exposed simulator devices.
   - Run a 2-target sequence with simulator camera + simulator mount; openastro-phd2 connects and dithers.
   - Disconnect the client mid-sequence; wait 5 minutes; reconnect; verify session continued and frames were captured.
   - Open every section of the app. Note regressions.
4. **Version, changelog and release.** The `0.0.1-ara.N` scheme is retired (#2093). The version lives in the root `VERSION` file, and releases are tags on `stable/X.Y` branches: see [docs/RELEASES.md](../docs/RELEASES.md) and `/bump-release`.

---

## 23. Quick reference — bash one-liners

```bash
# Find leftovers from deleted things
grep -rln "System\.Windows\|UseWPF\|Microsoft\.Web\.WebView2\|ASCOM\.Com\|nikoncswrapper" --include="*.cs" --include="*.csproj" .

# Bulk-rename NINA → OpenAstroAra inside a directory.
# IMPORTANT: this only renames namespace/type references in .cs files.
# Skips license headers + NOTICE files + markdown — those contain user-visible
# NINA references (attributions, lineage notes) that should be edited deliberately,
# not by find-and-replace. Always dry-run first:
DRY_RUN_PATCH=$(find $DIR \
  \( -name "*.cs" -o -name "*.csproj" \) \
  -not -path '*/LICENSE*' \
  -not -path '*/NOTICE*' \
  -not -path '*/AUTHORS*' \
  -exec grep -l 'NINA\.' {} \;)
echo "Files that would be modified:"
echo "$DRY_RUN_PATCH"
echo "---"
echo "Sample of changes (first 10 lines):"
echo "$DRY_RUN_PATCH" | head -5 | xargs -I {} sh -c 'echo "=== {} ===" && grep -n "NINA\." {} | head -2'
echo "---"
read -p "Apply renames? [y/N] " confirm
if [ "$confirm" = "y" ]; then
  echo "$DRY_RUN_PATCH" | xargs -I {} sed -i.bak 's/NINA\./OpenAstroAra\./g' {}
  echo "$DRY_RUN_PATCH" | xargs -I {} mv {}.bak {}.bak.delete
  find $DIR -name "*.bak.delete" -delete
fi

# License headers + user-visible strings (error messages, log strings, resource files)
# get edited DELIBERATELY — see §17.2 fork hygiene rules + §4.3 Stefan branding strip.
# Phase 0.5 sub-PR 0.5f covers the deliberate string sweep (per COMMIT-PR-RULES.md).

# Verify server builds for ARM64
dotnet publish OpenAstroAra.Server -c Release -r linux-arm64 --self-contained

# Tail server logs from a remote Pi
ssh pi 'sudo journalctl -u openastroara-server -f'

# Regenerate Dart client from OpenAPI spec
cd client/openastroara_client && dart run build_runner build --delete-conflicting-outputs

# Run client against a local-running server during dev
cd client/openastroara_client && OPENASTROARA_DEFAULT_HOST=localhost:5555 flutter run -d macos
```

### 23.1 Local dev run on macOS (daemon + app against a real Alpaca server)

Running the full stack on an Apple-Silicon Mac for live hardware testing (verified
2026-06-10 against a ZWO ASI290MM over Alpaca). The reference *deployment* target is
ARM64 Linux (Pi), but the daemon + client both run on macOS for dev. Three non-obvious
gotchas, all environmental — not code:

**1. `libcfitsio` placement (capture writes real FITS via CFITSIO P/Invoke — §72).**
`brew install cfitsio` drops the dylib in `/opt/homebrew/lib`, but the .NET loader does
**not** search there, and macOS SIP **strips `DYLD_*` env vars** across the `dotnet`
launcher boundary — so `DYLD_FALLBACK_LIBRARY_PATH=/opt/homebrew/lib` is silently
ignored and capture throws `DllNotFoundException: 'cfitsio'`. Fix: copy the dylib where
the loader actually probes (the app's native runtime dir):
```bash
brew install cfitsio
BIN=OpenAstroAra.Server/bin/Release/net10.0/runtimes/osx-arm64/native
mkdir -p "$BIN"
cp -L /opt/homebrew/lib/libcfitsio.dylib "$BIN/libcfitsio.dylib"
```
(`[DllImport("cfitsio")]` probes `libcfitsio.dylib` first on macOS, so the `lib`-prefixed
name alone resolves — matching what the `CopyLibCfitsioMacOS` target copies.)
A clean `dotnet build` wipes `bin/`, but the `CopyLibCfitsioMacOS` post-build target in
`OpenAstroAra.Server.csproj` re-copies it automatically on every macOS build (guarded to
macOS + the dylib existing, so it's a no-op on Linux/Windows/CI). The manual `cp` above is
only needed if you haven't built since brew-installing cfitsio.

**2. Start the daemon.**
```bash
cd OpenAstroAra.Server && OPENASTROARA_PROFILE_DIR=/tmp/ara dotnet run   # listens on :5555
curl -s localhost:5555/healthz   # -> ok ; Scalar API browser at /api/reference
```
Port 5555 (override `OPENASTROARA_PORT`). No auth (§67 trusted-LAN). JSON is snake_case.
`/tmp/ara` is seeded with demo M31 frames (fake `/media/...` paths) — ignore them; real
captures land in `/tmp/ara/frames/manual/`.

**3. Launch the Flutter app — manual connect + detached.**
An app launched with `open` is its own macOS privacy principal, so mDNS auto-discovery
is refused (`No route to host` on multicast `0.0.0.0:5353`) until you allow it under
System Settings → Privacy & Security → **Local Network** (the connect screen shows a
banner while this is the case; a terminal-launched app inherits the terminal's grant,
which is why `flutter run` never hits it — #1111). Allow it and tap ⟳, or use the
first-run screen's manual entry (host `localhost`, port `5555`). And launch the
**built `.app` detached** rather than leaving `flutter run` in the background — a
backgrounded `flutter run` exits ("Lost connection to device") and takes the app down:
```bash
cd client/openastroara_client
flutter build macos --debug    # or: flutter run -d macos  (foreground only)
open "build/macos/Build/Products/Debug/OpenAstro Ara.app"
```
Every launch scans the network (no address is stored, #1129, only a Tailscale name on request, §30.3); the app reconnects to
the last rig by name (ALP-4890), otherwise you pick the rig from the list. A connected device's state lives daemon-side, so the
app reflects it on reconnect.

---

## 24. What "done" looks like

- Server builds on Linux ARM64, x64, Windows, macOS via `dotnet build`. Linux ARM64 publish is the canonical artifact.
- Client builds on macOS (Apple Silicon), iOS, Android, Windows, Linux desktop via `flutter build`. Every platform produces a working binary.
- `OpenAstroAra.Server` runs as a systemd daemon on a Pi, discovered via mDNS, accepts **unauthenticated** client connections per the §67 trusted-LAN security model (no auth in the initial release; future remote-access mode reintroduces token + TLS on the remote interface only).
- `OpenAstro Ara` (Flutter client) on a Mac discovers the server via mDNS, connects (no auth per §67), displays equipment status, runs a sequence to completion, displays preview JPEGs as frames complete, supports clean disconnect/reconnect mid-sequence.
- Smoke test in §22 (step 3) passes end-to-end on a Mac + RPi setup with simulator equipment and openastro-phd2.
- No bundled native vendor SDKs, no WPF UI code, no plugin loader, no upstream-NINA branding (except attributions in NOTICE.md, AUTHORS, About, README per §17).
- All MPL license headers preserved per §17.3.
- Open work is captured as `P1`–`P5` GitHub issues; wire-shape decisions are in `design/API_CONTRACT.md`.
- PR description summarizes the work and links the issues it closes or opens.

Begin Phase 0.5.

---

## 25. Visual design reference — cloning NINA's UX

The Flutter client deliberately mirrors NINA's UX so existing astrophotographers feel at home. This section documents what to clone, what to substitute, and the IP boundaries.

### 25.1 IP boundary

**Free to clone (not copyrightable):**
- Layout: top bar + left panel + center tabs + right panel + bottom status bar
- UX flows: how a sequence is built, how plate solving is invoked, how the framing assistant works
- Control labels and terminology: "Exposure", "Gain", "Offset", "Filter", "Cooler Target", "Framing Assistant", "Sky Atlas", "Plate Solve", "Dither", etc.
- Color palette decisions (dark theme with status accents)
- Information density and arrangement
- Workflow patterns (equipment chooser → connect → manual control → sequence build → run)

**NOT free to copy — placeholder only:**
- Bitmap icons (`Logo_Nina.ico`, the camera/mount/focuser device icons, any custom rendered glyphs)
- Splash screen
- Specific photographs or imagery (any sample images that ship with NINA — do not include)
- The NINA wordmark or any stylized "N.I.N.A." rendering

For the initial release: every icon is a Flutter Material icon (`Icons.camera_alt`, `Icons.adjust`, etc.) or a simple SVG primitive drawn from scratch. Mark each with `// TODO(branding): replace with custom ARA icon before public release`.

### 25.2 Color tokens (Flutter theme)

```dart
class AraColors {
  // Backgrounds
  static const bgPrimary    = Color(0xFF1A1A1A);  // main app background
  static const bgPanel      = Color(0xFF262626);  // side panels
  static const bgPanelAlt   = Color(0xFF2E2E2E);  // alternate row / hover
  static const bgInput      = Color(0xFF333333);  // text fields, dropdowns
  static const border       = Color(0xFF404040);  // panel borders, dividers

  // Text
  static const textPrimary   = Color(0xFFE0E0E0);
  static const textSecondary = Color(0xFFA0A0A0);
  static const textDisabled  = Color(0xFF606060);

  // Accents (status indicators)
  static const accentConnected    = Color(0xFF4CAF50);  // green
  static const accentBusy         = Color(0xFFFFB300);  // amber
  static const accentError        = Color(0xFFE53935);  // red
  static const accentInfo         = Color(0xFF42A5F5);  // blue
  static const accentDisconnected = Color(0xFF606060);  // gray

  // Highlight
  static const selectionBg     = Color(0xFF1976D2);
  static const selectionFg     = Color(0xFFFFFFFF);
  static const buttonPrimary   = Color(0xFF1565C0);
  static const buttonSecondary = Color(0xFF424242);
}
```

Use Material 3 `ThemeData` with these tokens. Material's default dark theme is too light/colorful for an observatory app used in the dark.

### 25.3 Top equipment bar

A horizontal `Row` of equipment "chips" — one per device type. Each chip:
- Icon (Material icon; hand-drawn glyphs for Mount — a telescope — and Filter Wheel, which Material lacks)
- Device name below the icon: "Camera", "Mount", "Guider", "Focuser", "Filter Wheel", "Rotator", "Flat Panel", "Switch", "Weather", "Safety", "Dome". Every chip is the same width so the icons are evenly spaced; below 600 px wide the name is dropped (icon only) and stays as the tooltip; wherever the eleven named chips do not fit the top bar (a landscape phone, an iPad in portrait, a narrowed desktop window) they also drop to icons only, so none is pushed off screen
- Colored dot indicator (top-right of icon): gray (disconnected), green (connected + idle), blinking green (connected and working: exposing, slewing, moving), blue (changing: connecting, waiting, calibrating), amber (needs a look), red (error)
- Tap: opens that device's Settings page (connect + its settings)
- Long-press / right-click: disconnect, or open device-specific properties panel

Order (left-to-right, the most used first, then the rest in device-type order):
1. Camera
2. Mount (telescope)
3. Guider (PHD2)
4. Focuser
5. Filter Wheel
6. Rotator
7. Flat Panel
8. Switch
9. Weather
10. Safety Monitor
11. Dome

### 25.4 Left panel — profile + manual control

Two vertical sections:

**Profile selector** (top, fixed-height):
- Dropdown listing all profiles that the daemon has (`GET /api/v1/profiles`)
- "Active profile: <name>" label
- Gear icon → opens profile editor in a modal

**Manual control accordion** (below, scrollable):
- One expandable card per connected device
- Card contents = the device's relevant manual controls (camera: exposure/gain/offset/cooler; mount: slew controls + park/unpark; focuser: position + step; filter wheel: filter selector; rotator: angle + reverse; guider: connect/start/stop)
- Cards remain in the layout when disconnected, but content is disabled and shows "Not connected"

### 25.5 Center tabs — workspace

Four tabs on a rail at the left, in the order of the night: Planning, Checklist (the steps before imaging), Sequence, Live. Settings opens from the gear in the top bar.

1. **Live** (was Imaging) — the live capture workspace
   - Main area: the most-recent frame's preview JPEG, rendered with `Image.network(previewUrl)`. Zoom + pan via `InteractiveViewer`.
   - Overlay (toggle-able): plate-solve results (RA/Dec, rotation, pixel scale)
   - Right-side controls: exposure/gain/offset, "Take One" button, "Live View" toggle, sequence shortcut to start
   - Bottom: thumbnail strip of recent frames in the current session
2. **Planning** — **one embedded Stellarium Web Engine surface that merges target-finding (old Sky Atlas) + framing (old Framing Assistant)**. See §36 for full spec; PORT_DECISIONS §36/§25.5 for the merge rationale. Find a target, then frame it for capture, without leaving the tab.
   - **Explore** (default) — Stellarium equatorial mode, free pan/zoom over the bundled catalogs (`assets/stellarium`, `assets/catalogs`), universal search; an optional DSS2 sky-survey layer fetches HiPS tiles on demand (the 21-survey Data Manager of §36 is historical)
   - **Tonight's Sky** — same Stellarium instance, location-aware "best objects tonight" from the profile's site lat/long + date (ranked by altitude/visibility), zenith-centered, horizon-aware, time-controlled, Sun/Moon/planets + comets overlaid, planetarium-style. Replaces NINA's external-planetarium integration (Cartes du Ciel, Stellarium) — ARA is the planetarium.
   - **Frame (toggle)** — overlays the **profile-derived FOV** (camera sensor + pixel size + telescope effective focal length → the exact field rectangle this rig captures), plus rotation + mosaic panel grid (§47). Output: **"Add to Sequence" / "Build Mosaic Sequence."** Sensor geometry is cached in the profile on first camera connect, so framing works without the camera connected / offline (see Camera/Telescope settings + PORT_DECISIONS §36/§25.5).
   - Tap an object → details panel + Frame / Add-to-Sequence actions (no cross-tab "Set as Target" handoff — it's all here)
   - Stellarium Web Engine attribution and AGPL source offer kept per `NOTICE.md` and `assets/stellarium/README.md` (see §17 + §36.11)
3. **Sequence** (was Sequencer / Run)
   - Tree view of: Areas → Targets → Instructions (NINA's hierarchy)
   - Drag-and-drop reordering within a level
   - Per-instruction editor pane on the right when selected
   - Top toolbar: New / Load / Save / Validate / Run / Pause / Abort
   - Below toolbar: progress bar + currently-executing instruction label
4. **Settings**
   - Tree-based settings: Imaging, Plate Solving, Astrometry, File Saving, Telescope, Astronomy, Sequence, Application. The per-device Equipment pages are opened from the top-bar chips (§25.3) and ⌘K, not listed in the tree
   - Right pane: settings for selected node
   - "Save Profile" / "Save Profile As..." buttons in the toolbar

### 25.6 Right panel — analysis

Three stacked sections, each collapsible:

1. **Histogram + image statistics** — built with `fl_chart` or a custom CustomPaint. Shows the last frame's RGB or luminance histogram, plus min/median/max/mean/std-dev/stars-detected.
2. **Plate solve panel** — last plate-solve result: solved RA/Dec, rotation, pixel scale, FOV; "Solve Last Frame" button.
3. **Log tail** — last 50 log lines from the server, color-coded by level (info/warning/error). "Pause", "Clear", "Open Full Log" buttons.

### 25.7 Bottom status bar

`Row` along the bottom of the main window:
- Left end: server connection state ("Connected: pi-observatory.local — v0.0.1-ara.1"). No address is stored on the client (#1129), only the last rig's name (ALP-4890) and, on request, a Tailscale name (§30.3), so there is no "Forget this server"; the Launchpad action returns to the network scan. Then **[Emergency Stop]** (§35.3)
- Left: local time + sidereal time (computed from server's reported lat/long)
- Center: current operation ("Capturing target M42 — frame 4/20, 180s") + progress bar

### 25.8 Mobile differences

iPad: same desktop layout, slightly more compact, side panels can be drawer-style if needed.

iPhone/Android: Simple Mode, with no Standard Mode behind it (§41). The sequence editor stays off phones.

### 25.9 Reference materials

Before writing client code, the AI should:
1. Browse NINA's documentation site for layout reference: `https://nighttime-imaging.eu/docs/`
2. Look at NINA's existing screenshots in `/Users/joey/Documents/GitHub/nina/README.md` and any docs subdirectory (these will be deleted in §4.3 — capture them via `git log master --name-only` or similar before deletion if needed)
3. Capture the layout in pseudo-mockups in `client/openastroara_client/docs/mockups/` as Markdown ASCII art if useful for self-reference

The implementation does not need to be pixel-perfect to NINA — it needs to be *recognizable* to a NINA user as the same workflow. Familiar enough that a user who knows NINA can navigate ARA on day one without reading docs.

### 25.10 Decisions that diverge from NINA

These are deliberate departures, documented up front so the AI doesn't try to clone them:

- **AvalonDock panel rearrangement** — not supported in the initial release. Static layout only.
- **MGEN guider tab** — gone (NINA.MGEN deleted). Guider section is PHD2-only.
- **Plugin browser tab** — gone (plugin support deferred — see the `P1`–`P5` issue backlog).
- **Built-in updater UI** — gone (per §18.A).
- **Patreon / donate banner** — gone (per §18.D).
- **Language picker** — NINA's list of languages is gone. Ara has its own picker, with English and Brazilian Portuguese (#1484).
- **Web browser panel** (NINA's WebView2 panel for catalog access) — replaced by "Open in external browser" buttons.
- **Settings tree depth** — flatten where NINA goes deep for things that no longer exist (vendor-specific camera settings, MGEN settings, plugin settings, etc.).

---

## 26. Image processing on Linux — OpenCvSharp4 migration

This is the single biggest technical risk in the port and must be handled in Phase 5 (Image).

### 26.1 The problem

NINA's image pipeline uses `System.Drawing.Common` for `Bitmap`, `Graphics`, `ImageConverter`, etc. In .NET 6 and later, **`System.Drawing.Common` is Windows-only by default**. On Linux you get `PlatformNotSupportedException` at first use. The historical workaround `libgdiplus` is deprecated and crashes intermittently on ARM64.

NINA also uses `System.Windows.Media.Imaging` (`BitmapSource`, `WriteableBitmap`, `RenderTargetBitmap`, `FormatConvertedBitmap`, `CroppedBitmap`) — these are WPF types, not available on Linux at all.

Neither approach works for an ARM64 Linux daemon.

### 26.2 The solution — OpenCvSharp4

PI.N.S. proved this path: replace `System.Drawing` + `System.Windows.Media.Imaging` calls with **OpenCvSharp4** (`Mat`, `Cv2.ImEncode`, etc.). OpenCV is the standard image-processing library in astronomy (used by INDI, KStars, PixInsight scripts), ARM64 binaries ship in the NuGet package, license is BSD-3 (clean for MPL).

**Pinned version: `4.11.0.20250507`** (or latest stable 4.11.x at port time — see §26.2.1 for the auto-PR upgrade workflow). Latest is `4.11.x` as of 2026-05-23; pin in the csproj as a specific version (not wildcard) for reproducible AOT builds:

```xml
<!-- Main API binding (managed; AOT-compatible) -->
<PackageReference Include="OpenCvSharp4" Version="4.11.0.20250507" />

<!-- Native runtime — exactly one of these per published platform.
     RuntimeIdentifier condition ensures Pi publish only bundles arm64 native;
     dev machines bundle their own. AOT-friendly: native libs loaded via
     standard P/Invoke, no JIT involved. -->
<PackageReference Include="OpenCvSharp4.runtime.linux-arm64" Version="4.11.0.20250507"
                  Condition="'$(RuntimeIdentifier)' == 'linux-arm64'" />
<PackageReference Include="OpenCvSharp4.runtime.linux-x64"   Version="4.11.0.20250507"
                  Condition="'$(RuntimeIdentifier)' == 'linux-x64'" />
<PackageReference Include="OpenCvSharp4.runtime.win"         Version="4.11.0.20250507"
                  Condition="$([MSBuild]::IsOSPlatform('Windows'))" />
<PackageReference Include="OpenCvSharp4.runtime.osx"         Version="4.11.0.20250507"
                  Condition="$([MSBuild]::IsOSPlatform('OSX'))" />
```

**AOT compatibility** (per §71): OpenCvSharp4's managed binding uses LibraryImport-style P/Invoke under the hood; works under Native AOT without warnings. Tests under `dotnet publish -p:PublishAot=true` for Phase 5 verify zero IL2026/IL2104/IL3050 warnings on the `OpenAstroAra.Image` project.

**Failure mode:** wrong runtime package = `DllNotFoundException: Unable to load shared library 'OpenCvSharpExtern'` at first OpenCV call. The csproj `Condition` attributes guard against bundling the wrong arch; if encountered, the error message in `OpenAstroAra.Server`'s startup self-test surfaces it with the install instruction.

### 26.2.1 Auto-PR upgrade workflow

OpenCvSharp4 releases follow upstream OpenCV (≈4-8 month cadence). Same auto-PR pattern as §14.5.1 simulator pinning:

- `.github/workflows/check-opencvsharp.yml` runs weekly (Mondays alongside the sim check)
- Queries NuGet for latest `OpenCvSharp4` stable in the `4.x` series (avoids 5.x major upgrades — those need a manual decision)
- If newer than the pinned version, opens PR bumping the version in all 5 PackageReference lines + runs the §14.1 image pipeline integration tests + posts regression report
- User reviews + merges if green

Major version bumps (4.x → 5.x) intentionally NOT automated — those typically include API changes that need human review.

### 26.3 Translation cheatsheet

| WPF / System.Drawing | OpenCvSharp4 |
|---|---|
| `new Bitmap(width, height, PixelFormat.Format24bppRgb)` | `new Mat(height, width, MatType.CV_8UC3)` |
| `bitmap.Save(path, ImageFormat.Jpeg)` | `Cv2.ImWrite(path, mat)` (extension drives format) |
| `bitmap.LockBits(...)` then `Marshal.Copy` | `mat.GetArray<byte>()` / `mat.SetArray(byte[])` — direct buffer access |
| `WriteableBitmap.WritePixels(...)` | `mat.SetArray(...)` |
| `BitmapSource` parameter type | `Mat` (the OpenCV canonical type) |
| `Convert16BppTo8Bpp` (NINA helper) | `mat.ConvertTo(out8bit, MatType.CV_8U, 1.0/256.0)` |
| `FormatConvertedBitmap(source, PixelFormats.Gray8, ...)` | `Cv2.CvtColor(src, dst, ColorConversionCodes.BGR2GRAY)` (or appropriate code) |
| `CroppedBitmap(source, rect)` | `new Mat(source, new Rect(x, y, w, h))` — ROI view |
| `RenderTargetBitmap` (rendering a UI element to a bitmap) | **N/A** — no UI in server. Delete the call sites. |
| JPEG preview generation | `Cv2.ImEncode(".jpg", mat, out byte[] buf, new[] { (int)ImwriteFlags.JpegQuality, 80 })` |
| Debayering | `Cv2.CvtColor(rawMat, rgbMat, ColorConversionCodes.BayerRG2RGB)` |

### 26.4 What gets deleted vs. translated

| In NINA | Action |
|---|---|
| Anything using `RenderTargetBitmap` to capture a UI element | **Delete** — no UI |
| `ImageUtility.ConvertBitmap` (BitmapSource ↔ Bitmap conversions) | **Rewrite** — pipeline operates on `Mat` end-to-end |
| FITS reader (custom format, doesn't depend on System.Drawing) | **Keep as-is** — outputs `ushort[]` or `byte[]` buffers, fed into `Mat` |
| Stretch / histogram code (operates on raw buffers) | **Keep as-is** — just feeds Mat instead of Bitmap |
| Star detection (`HocusFocus`, `HFR`, etc.) | **Done** — replaced by Ara's own `StarDetector` (no Accord; Accord.NET itself retired in #1386). The original audit note: uses Accord.Math + raw arrays; should port cleanly. Some Accord types depend on System.Drawing; replace with OpenCV equivalents (`Cv2.HoughCircles`, `Cv2.FindContours`, etc.) where present. |

### 26.5 Phase 5 (Image) task order

1. Add OpenCvSharp4 references to `OpenAstroAra.Image.csproj`.
2. Run `grep -rn "System\.Drawing\|System\.Windows\.Media\.Imaging" --include="*.cs" OpenAstroAra.Image/` to enumerate all call sites.
3. Per call site, apply the translation cheatsheet. Commit one file at a time.
4. Delete `RenderTargetBitmap` call sites entirely (UI-only, server doesn't render visuals).
5. Verify image pipeline tests still pass on Linux: `dotnet test -c Debug --runtime linux-arm64` (cross-compile build, run in Docker emulation if no Pi available).
6. Server smoke test (Phase 10): capture from Alpaca simulator → JPEG preview generated and served → file size and dimensions sane.

### 26.6 What we don't borrow from PI.N.S.

PI.N.S.'s `System.Windows.Compat` library mocks `System.Windows.*` namespaces so NINA's WPF UI code still compiles on Linux. **We don't need that** — we delete the WPF UI entirely in §4.2. Trying to keep the compat shim would mean carrying a parallel WPF-look-alike API surface that nothing in ARA actually uses.

The OpenCvSharp4 *technique* we borrow. The compat layer we don't.

### 26.7 Lineage attribution update

`NOTICE.md` adds a paragraph crediting PI.N.S. for proving the Linux feasibility:

> The Linux image-processing approach (OpenCvSharp4 in place of System.Drawing.Common) was pioneered by [PI.N.S. (PI 'N' Stars)](https://github.com/nitr57/pins), a separate Linux fork of N.I.N.A. by nitr57. ARA uses the same library choice but does not depend on or fork the PI.N.S. codebase; we start fresh from NINA 3.2 master.

### 26.8 §61 search registry entries

- `image.processing.library` — keywords: `image processing, opencv, opencvsharp, image library, jpeg encoding, fits to jpeg, bitmap`
- `image.processing.troubleshoot_native` — keywords: `dllnotfoundexception, opencvsharpextern, native library, opencv install, image processing error`

---

## 27. Connection policy — single-client at a time

Decided in ADR 0005. New connection attempts go through a hand-off dance mediated by the currently-connected client.

### 27.1 Flow

```
new client → POST /api/v1/server/connect  (no auth per §67)
   │
   ├─ no current client      → 200 + session ID, new client takes over
   │
   ├─ current client online  → server sends current client a WebSocket event:
   │                              { "type": "connection.request",
   │                                "from": "ipad.local",
   │                                "request_id": "..." }
   │                          → current client shows modal:
   │                              "ipad.local wants to connect.
   │                               [Allow]  [Keep me connected]"
   │                          → current replies on WS:
   │                              { "type": "connection.response",
   │                                "request_id": "...",
   │                                "action": "allow" | "reject" }
   │                          → server replies to new client:
   │                              200 (allow — current gets a "disconnected" toast)
   │                              409 (reject — "Server in use by mac.local")
   │
   └─ current client unresponsive (no WS pong in 60s)
                              → server marks current as dead, accepts new client immediately
```

### 27.2 Timeouts

| Condition | Timeout | Action |
|---|---|---|
| Current client doesn't respond to `connection.request` | 30 s | 409 to new client: "Current client unresponsive, try again in 60s" |
| WS pong missing from current client | 60 s | Mark current as dead; next `connect` call succeeds |
| WS pong missing during normal operation | 60 s | Connection dropped, session ends, sequence keeps running on server |

### 27.3 Endpoints

- `POST /api/v1/server/connect` (no auth per §67; body identifies the connecting client by hostname for the takeover UX) → 200 + session, or 409 (in-use), or 503 (server starting / sequence-only mode)
- `POST /api/v1/server/disconnect` → graceful disconnect, releases the slot
- `GET /api/v1/server/session` → current session info (controller hostname, since when, idle time)

### 27.4 Out of initial scope

- Multi-client read-only spectator mode (a "watch only" connection) — future — see ROADMAP
- Persistent admin override / force-disconnect mechanism — future — see ROADMAP (paired with §67.4 remote-access mode where auth re-enters)

### 27.5 §61 search registry entries

- `connection.single_client_policy` — keywords: `single client, one client, multi client, takeover, hand off, who is connected, in use, slot, session ownership`
- `connection.disconnect` — keywords: `disconnect, log out, release, free session, force disconnect, take over`

---

## 28. Sequence durability & crash recovery

Power blips, server crashes, kernel hiccups, Wi-Fi resets — none should cost a night of imaging. ARA checkpoints sequence state to SQLite and runs a structured recovery on restart.

### 28.1 Checkpointing

- Persistence engine: SQLite at `${config}/openastroara.db`.
- `sessions` table: id, profile_id, sequence_json, started_at, ended_at, recovery_needed (bool), last_completed_instruction_id, current_target_id, frame_count
- `frames` table: id, session_id, target_id, instruction_id, fits_path, captured_at, filter, exposure_seconds, etc.
- **Write points:**
  - Session start → row inserted with `recovery_needed = true`
  - After every completed sequencer instruction → `last_completed_instruction_id` updated
  - After every FITS save → row inserted in `frames` (this is the canonical "frame succeeded" signal)
  - Graceful shutdown → `ended_at` set, `recovery_needed = false`
- **In-flight frame at crash time is lost** (that exposure was interrupted). Recovery resumes from the instruction *after* the last completed one.

### 28.2 Recovery routine (runs on server startup if `recovery_needed = true`)

1. **Reconnect equipment** — re-enumerate Alpaca devices from the saved session's profile. If any fail to connect: retry 3× with 5s spacing; log per-device status; continue without missing devices (graceful degradation).
2. **Mount home** — issue `FindHome` (if mount supports it) or slew to the configured park position. Provides a known reference; resolves meridian-flip ambiguity.
3. **Cooler setup** (if camera has cooler):
   - Set target temp from profile (e.g., −10°C)
   - Ramp at configured rate (default **1°C/min** — too fast risks condensation/thermal stress)
   - Wait for stabilization: within **±0.5°C for 60 s continuous**
   - Max wait timeout: **10 minutes**. If not stabilized (warm night, cooler failing), queue warning notification and proceed anyway.
   - Skip entirely if camera reports no cooler.
4. **Altitude check on active target:**
   - Hard floor: target's `MinAltitude` setting from profile, fallback **5°** if unset
   - If below hard floor: skip target, advance to next in sequence, repeat altitude check
   - If at or above hard floor but **< 30°**: queue soft-warning notification `{ "type": "altitude.warning", "payload": { "target": "M42", "altitude": 18.4, "actions": ["continue", "skip"] } }`; default action if no user response = **continue** (unattended operation keeps running)
   - If all remaining targets below hard floor: log "session ended early — all targets below horizon", park mount, mark session `ended_at`, stop
5. **Slew to target** at saved RA/Dec
6. **Plate solve** with rotation:
   - Position tolerance: **60 arcsec** (NINA default)
   - Rotation tolerance: **1°**
   - Retries: **3** with re-slew + re-solve between attempts
   - On failure: log + queue notification, abort recovery (await user)
7. **Filter selection** (if filter wheel connected):
   - Look ahead in the sequence to the next instruction that uses a filter
   - Switch wheel to that filter
   - If no filter wheel: skip
8. **Autofocus** (if focuser connected):
   - Run autofocus on the selected filter (correct wavelength → correct focus, since temperature may have drifted during the outage)
   - Use NINA's existing autofocus routine
   - If no focuser: skip with log warning ("focus may have drifted during outage")
9. **Resume guiding** (if guider configured + connected):
   - Start PHD2, wait for calibration / settle
   - If no guider: skip
10. **Continue sequence** from the instruction *after* `last_completed_instruction_id`

### 28.3 Total timeout

If recovery hasn't successfully reached step 10 within **15 minutes**, abort:
- Log the failure point
- Park mount
- Set session `ended_at`, clear `recovery_needed`
- Queue notification: *"Recovery failed at step X — please reconnect and review"*

User can reconnect and manually resume or skip.

### 28.4 Soft 30° altitude warning during normal operation

The same warning pattern fires during normal sequence execution, not just recovery. NINA's per-target `MinAltitude` is the hard floor (sequence will not image below it). The 30° soft warning is purely advisory:

- Before starting a target, check altitude
- If < 30° (but ≥ hard floor): queue `altitude.warning` notification with [Continue]/[Skip] actions
- Default (no response): continue imaging — the user put it in the sequence, server respects that

### 28.5 Out of initial scope

- Resume mid-instruction (e.g., picking up frame 4 of 10 when the crash happened at frame 3 of 10). For the initial release we resume at instruction granularity; the in-progress instruction restarts from its first frame.
- Multi-mount / multi-camera sessions.
- Resume across multiple nights with target re-acquisition based on actual time skew (assumes user resumes the same night).
- `durability_mode` config knob (paranoid / balanced / fast) — single fixed safe mode in the initial release; future if users ask for paranoid (synchronous=FULL) or fast (no fsync, test-only).
- Active power-loss detection (UPS GPIO signal triggers proactive checkpoint + park) — future (ROADMAP).
- Background scrubbing of FITS files against checksums — future (ROADMAP).
- Multi-disk RAID-style redundancy — out of scope entirely; §44 backup stream covers the "second copy" use case.

### 28.6 Data durability — SQLite settings

§28.1's checkpoint table assumes durable writes. ARA applies these PRAGMAs on every server startup, before any session begins:

```sql
PRAGMA journal_mode = WAL;            -- Write-Ahead Logging for concurrent reads + faster writes
PRAGMA synchronous = NORMAL;          -- fsync at critical moments; zero corruption with WAL; modern standard
PRAGMA temp_store = MEMORY;           -- temp tables in RAM
PRAGMA mmap_size = 268435456;         -- 256 MB memory-mapped I/O for perf
PRAGMA wal_autocheckpoint = 1000;     -- default 1000 pages (~4 MB) before automatic checkpoint
PRAGMA busy_timeout = 5000;           -- 5 s timeout on contended writes (instead of immediate SQLITE_BUSY)
PRAGMA foreign_keys = ON;             -- enforce FK constraints
```

**Why NORMAL not FULL:** WAL + NORMAL is the modern standard (used by Firefox, Chrome, iOS, Android, etc.). Zero corruption guarantee on power loss — the WAL ensures the database file always represents either the pre-transaction state or the committed state, never a torn write. The trade-off: the **last few seconds of committed transactions** may be lost on power loss (anything not yet WAL-checkpointed back into the main DB file). For ARA this is acceptable because:

1. Frames are checkpointed individually via §28.1, so losing the last few seconds means losing at most the last 1–2 frame metadata writes
2. The corresponding FITS files persist through §28.7's atomic-write pattern and get re-discovered by the §28.8 startup scan
3. The net "data lost" is therefore typically zero — only the DB row gap, which auto-heals

ARA explicitly manually invokes `PRAGMA wal_checkpoint(PASSIVE);` at session start, session end, and every 10 minutes during active capture — bounds the WAL replay cost on next startup.

### 28.7 Data durability — FITS atomic-write pipeline

After every captured exposure, the server writes the FITS file using an **atomic-rename pattern** so that no partially-written file ever appears under its real name:

1. Write FITS bytes to `<frame>.fits.tmp`
2. `fsync()` the file descriptor — force bytes to platter/flash
3. Atomic rename `<frame>.fits.tmp` → `<frame>.fits`
4. `fsync()` the parent directory — make the rename itself durable
5. Insert row in SQLite `frames` table (§28.1) — its own WAL fsync via `synchronous=NORMAL`

Steps 1–4 take ~5–200 ms on USB SSD (typically 10–50 ms on quality SSDs; longer on USB sticks — which §29 already warns against). Since typical exposures are 60–300 s, fsync overhead is **< 1% of exposure time** in practice — effectively free.

Sequencer frames run these steps in the background (`CameraService.Saving.cs`, NINA's async save): the frame is handed off once downloaded and the next exposure starts while it is written, at most two frames waiting in memory. A failed save holds its frame and is retried before the next exposure; a second failure throws `StoreUnavailableException`, so the run pauses awaiting the user (§29, "no disk, no run") and Resume retries. A run drains the queue before its terminal event. One-off REST captures still run the steps inline.

**Same pattern applies to**:
- Preview JPEGs (`<frame>.preview.jpg`, alt-stretch variants per §65)
- Thumbnails (`<frame>.thumb.jpg`)
- Sequence files saved by the user
- Profile JSON exports
- Calibration metadata writes

**Does NOT apply to** (lossy is acceptable):
- Diagnostic logs (rotated, append-only, lossy)
- Cache directories (preview variants regenerable from FITS, surveys re-downloadable, etc.)

### 28.8 Startup scan + orphan recovery

Before §28.2's equipment-reconnect routine runs, the server performs a quick filesystem audit:

1. **Mount + writability check** — verify the configured save path (default `/media/openastroara`) is mounted and writable. If it is not, the daemon **still starts**: it logs the case to the systemd journal (no save directory configured: `Information`; save path missing, e.g. under an unmounted store: `Debug`, below the production minimum; save path present but not writable: `Warning`), skips the rest of this audit, and serves setup, equipment and the §29.1.1 storage step as normal. A fresh install deliberately runs with no store until the user completes that step (#1186), so storage-less startup is the designed path, not a fault. Capture is where the absence bites: the §29 pre-capture gate (`CameraService.StoreEjected`) refuses every frame with the store-ejected state while a save path under the store mount point has nothing mounted there. The gate checks the mount, not writability: a store that is mounted but read-only (ext4 `errors=remount-ro`, a write-protected stick) passes it, and the frame fails at the file write instead. No startup-time notification is queued; the storage step and the capture refusal are the user-facing signals (#1208). The same scan re-runs on a storage rescan or configure, so its not-writable warning is not startup-only.
2. **Filesystem type check** — not performed at startup. The §29.1.4 helper validates the filesystem at configure time; the daemon does not refuse to start over the filesystem of a store it finds mounted.
3. **`.tmp` sweep** — `find <captures>/ -name '*.tmp' -mmin +5 -delete`. Any `.tmp` file older than 5 minutes is assumed crashed-mid-write and deleted. (Live writes finish in seconds; 5 minutes is generous slack for slow USB sticks.)
4. **Orphan FITS scan** — for every `.fits` file in `<captures>/`, check whether a corresponding `frames` row exists. If not (orphan), re-insert by parsing the FITS header:
   - Required header fields: `DATE-OBS`, `EXPTIME`, `OBJECT` (or fall back to "Unknown Target"), `FILTER` (or "—"), `IMAGETYP`
   - Optional metadata: `GAIN`, `OFFSET`, `XBINNING`, `CCD-TEMP`, `HFR`, `STARS`, etc. (recovered if present)
   - The recovered row joins the frame's existing session (looked up by parent directory) or creates a synthetic `recovered-<timestamp>` session if the session is also missing.
   - Emit WS event `frame.recovered_orphan` per recovered frame so WILMA reflects it in the library + Stats.
5. **Orphan preview/thumb regeneration** — for any recovered FITS that lacks a preview or thumbnail, generate them async in the background (low priority worker, doesn't block recovery).

Auto-recovery is **silent + notification-only** (per the bake decision): the user sees a single summary notification *"Recovered N frame(s) from previous session — added to library"* and detailed entries in the §46 notification feed. No banner; no quarantine; no per-frame prompt. The orphan-scan is bounded to the captures dir (won't recursively scan the whole drive); typical execution time on a Pi 4 with ~10k frames is under 2 seconds.

### 28.9 Filesystem + mount requirements

**ext4 is mandatory.** Two layers of enforcement:

1. **At configure time** — the §29.1.4 helper script validates `blkid` reports ext4 before mounting; non-ext4 drives are rejected with `code: not_ext4`, surfaced to WILMA as the in-app reformat flow (§29.1.3).
2. **At startup** — ARA refuses to start if the configured save path's filesystem is not ext4 (defense in depth against fstab edits, manual remounts of a different drive, or drives swapped while server was off).

Rationale: NTFS / exFAT / FAT32 have weaker durability semantics (no journaling, weaker fsync guarantees, no proper Unix permissions), and Btrfs / ZFS while excellent are out of scope for the initial release (untested + larger docs/DEPLOY.md surface area).

Detection: server queries `stat -f -c %T <save-path>` at startup; rejects anything other than `ext2/ext3` (which is the ext4 family name returned by stat). exFAT returns `msdos`, NTFS returns `fuseblk` or `ntfs`, etc.

If the FS is wrong: server logs the error, queues a critical notification for next WILMA connect ("Storage drive is formatted as exFAT — please reformat as ext4 per docs/DEPLOY.md"), and exits with non-zero status (systemd restart loop will keep retrying every `RestartSec=3` per §63's pattern, but the storage error persists until the user fixes it).

**Recommended mount options** (docs/DEPLOY.md fstab guidance):

```
UUID=<drive-uuid>  /media/openastroara  ext4  defaults,data=ordered,noatime,errors=remount-ro  0  2
```

- `data=ordered` — ext4 default; journals metadata before data
- `noatime` — skip access-time updates (reduces writes; access time isn't useful here)
- `errors=remount-ro` — if FS corruption detected mid-session, remount read-only instead of allowing further damage. Server detects this and emits `storage.error` critical notification.

### 28.10 UPS recommendation (docs/DEPLOY.md, advisory)

A USB-attached UPS keeps the Pi alive long enough on power loss to finish the in-flight FITS atomic-write, checkpoint WAL, pause the sequence, park the mount per §35's safety policy, and clean-shutdown. Without a UPS, in-flight exposures are lost (the §28.7 + §28.8 design ensures no corruption — but the active exposure is gone).

docs/DEPLOY.md adds a "Recommended hardware" section listing options (Geekworm X728, PiJuice, generic 12 V UPS HATs) with one-line summaries. ARA works fine without a UPS — this is a "for night-long unattended runs, strongly consider" recommendation, not a requirement.

Future: UPS GPIO signal pin can trigger a proactive checkpoint + park sequence ahead of battery exhaustion. Out of scope for the initial release because every UPS exposes its signal differently and ARA would need device-specific shims.

### 28.11 Scenario matrix — what's lost vs preserved

| Crash point | FITS state | DB state | Net effect after restart |
|---|---|---|---|
| Power loss during exposure | nothing written | nothing | Exposure lost (already documented §28.1). §28.2 recovery resumes from previous instruction. |
| During FITS body write | `.tmp` partial | nothing | Startup §28.8 deletes `.tmp`; user sees nothing missing. |
| Between fsync + rename | `.tmp` complete, no `.fits` | nothing | Startup §28.8 deletes `.tmp` (conservative; the rename hadn't committed). |
| Between rename + dir fsync | `.fits` may or may not be visible after fs replay | nothing | If visible → §28.8 orphan-scan re-inserts; if invisible → as-if frame never happened. |
| Between dir fsync + DB row | `.fits` visible | nothing | Orphan scan picks it up; user gets `frame.recovered_orphan` event. |
| During DB row write | `.fits` durable | WAL guarantees no corruption; row may be missing | Orphan scan picks it up. |
| After DB row inserted (steady state) | `.fits` durable | row durable | Full success. |
| Mid-WAL-checkpoint | both durable | WAL replay completes on next open | No data loss. |
| USB drive yanked mid-write | `.fits` partial in OS page cache, never reaches drive | DB write fails | The frame write fails and that frame is lost; later frames are refused by the §29 store-ejected gate while nothing is mounted. On next mount + restart (or a storage rescan), §28.8 cleans up `.tmp` and any orphans. |

**Net property of the initial release's durability design:** no partial FITS files ever appear under their real name; no orphan FITS file ever becomes invisible to the library; no SQLite corruption is possible on power loss; the maximum data loss from a power event is "the single exposure that was actively integrating when power died."

### 28.12 "Paused sequence" semantics

§28 + §35 (safety policies) + §42 (fault recovery) + §44 (backup stream) all reference "pause." This is what stays running vs holds vs aborts when a sequence pauses (whether via user action, safety event, or fault):

| Component | Behavior during pause |
|---|---|
| **Cooler** (if active) | **Keeps running** at the current target temp — preserves thermal stability so resume doesn't need a re-stabilization wait |
| **Guider** (PHD2) | **Keeps running** (`pause` RPC if user-paused; full `guiding` state if safety/fault paused) — keeps the mount settled so resume is immediate |
| **Mount tracking** | **Keeps running** — target stays centered for free; no re-acquisition needed on resume |
| **Filter wheel** | **Holds** at current position |
| **Focuser** | **Holds** at current position |
| **Rotator** | **Holds** at current position |
| **Dome** | **Holds** at current position (no auto-park during pause) |
| **In-flight exposure** | **Aborts** — the integrating frame is lost; partial bytes discarded per §28.7 atomic-write pattern (no `.tmp` ever appears as a real `.fits`) |
| **WS broadcasts** | **Continue** — state changes, telemetry, frame events for already-completed frames all still flow |
| **Diagnostics (§51)** | **Continue analyzing** completed frames but emit no auto-actions while paused (paused state is itself the user signal) |
| **Notifications (§46)** | **Continue** — pause-cause notifications + any new safety / equipment events still raise |
| **Backup stream (§44)** | **Resumes during pause** — paused = idle = backup runs at full configured bandwidth (no capture I/O competition) |
| **Stats aggregator (§50)** | **Continues** — pause time is logged separately (counts as "downtime" in session-efficiency analytics) |
| **REST API** | **Fully responsive** — user can edit safety policies, view library, change settings, etc. while paused |
| **Storage monitoring** | **Continues** — disk-full / storage-slow events still raise |
| **Equipment polling** | **Continues** at the §66 cadence — equipment-state changes still surface, just no exposures triggered |

**Resume semantics:**
- User taps **[Resume]** (or safety/fault condition clears) → server checks all "keeps running" components are still healthy → if healthy, advance sequencer to next instruction
- If guider lost calibration during pause (rare — mount slipped, star drift) → resume triggers guider re-cal automatically, ~30s
- If cooler drifted from target (warm ambient, cooler failed) → resume waits up to 60s for re-stabilization, then proceeds with warning notification

**Pause vs Abort vs Stop:**
- **Pause** — described above; everything stays connected and ready; resume restores the running state
- **Abort** — sequence ends; mount stays where it is; cooler stays on; user controls what happens next
- **Emergency Stop** (§35.3) — sequence ends; the mount stops where it is (§35.3 step 3); the cooler is switched straight off as the stop's last rung, whatever `cooler_warmup_on_session_end` says (§28.13 does not apply to it); every device stays connected

### 28.13 Cooler warmup at session end

When a sequence ends (graceful completion or user abort) or the user explicitly disconnects the camera, ARA's behavior depends on the per-profile `cooler_warmup_on_session_end` setting. Emergency Stop is the exception: it switches the cooler straight off with no ramp (§35.3 step 6):

| Value | Behavior |
|---|---|
| `off` *(current default)* | Disconnect immediately. Camera reports warm-up complete when its internal thermal mass equalizes — ARA doesn't wait. Recommended for modern ZWO / QHY CMOS cameras, which tolerate rapid temperature change. |
| `ramp` | Ramp the cooler power back toward 0% at the configured rate (default 1 °C/min, configurable via `cooler_warmup_rate_c_per_min`); when temp reaches ambient ± 1°C, disconnect. Adds ~30s–2min depending on the cold delta. Recommended for cooled CCDs and humid environments — prevents thermal-shock condensation on the sensor window. |
| `immediate` | Explicit "warm now" command (sets cooler power to 0% directly), then disconnect. Functionally similar to `off` but issues the explicit Alpaca `CoolerOn = false` before disconnect for drivers that need it. |

**Where set:** wizard Screen 5 (Camera, §37.3) defaults to `off`; user can change in Settings → Equipment → Camera. Searchable via §61 keywords.

**Sequence integration:** when `ramp` is selected, the sequencer adds a post-sequence cooldown phase. WILMA shows a banner: *"Cooling down (12°C → 22°C ambient at 1°C/min)... ~10 min remaining."* User can [Skip warmup + disconnect] to abort the ramp.

**Profile schema:**

```json
{
  "camera": {
    ...
    "cooler_warmup_on_session_end": "off",
    "cooler_warmup_rate_c_per_min": 1.0
  }
}
```

**§61 search registry:**
- `camera.cooler_warmup_on_session_end` — keywords: `warmup, ramp down, session end, cooler shutdown, thermal shock, condensation, cooldown`
- `camera.cooler_warmup_rate_c_per_min` — keywords: `warmup rate, ramp rate, cooldown speed`

**Future paths:**
- **Detect-camera-type default** — auto-pick `off` for CMOS / `ramp` for CCD via Alpaca `CameraType` property. Some cameras misreport, so override stays available.
- **Humidity-aware ramp** — if observing-conditions reports humidity > 80%, force `ramp` regardless of setting.

### 28.14 SQLite schema migrations across releases — EF Core + mandatory pre-migration backup

When a new ARA Core version ships with schema changes (new columns on `frames`, new tables for future Live Stacking, etc.), existing users' databases must migrate forward without data loss. ARA uses **EF Core migrations** as the migration framework, with a **mandatory pre-migration backup** policy that always runs before any schema change touches the database.

**Why EF Core (not hand-rolled SQL or recreate-on-mismatch):**

- Tooling generates migrations from model changes (`dotnet ef migrations add <Name>`) — code-review surface is a versioned C# file with explicit `Up()` / `Down()` methods
- Migration history table (`__EFMigrationsHistory`) is the schema-version source of truth
- Idempotent application (`Database.Migrate()` no-ops if all migrations are applied) — safe to run on every startup
- Battle-tested in production at scale; community knowledge for diagnosing failures
- Cost: ~10 MB runtime dependency (`Microsoft.EntityFrameworkCore.Sqlite` + provider) — acceptable on the Pi's 4 GB headroom

NINA's data layer is replaced wholesale during Phase 4 (server scaffold) — the OpenAstroAra.Data project is greenfield, so introducing EF Core has no migration cost from inherited code.

**Mandatory pre-migration backup — the user requirement:**

Before applying any pending migration on startup, ARA always backs up the current database. This is non-optional, not configurable, and not skippable. The backup is the safety net for: migration bugs, partially-applied transactions due to power loss mid-migration, schema regressions discovered after a version is released, and the user wanting to roll back to the prior server version.

**Backup pipeline (runs in §28.2 startup recovery routine, before EF Core's `Database.Migrate()`):**

1. **Detect pending migrations.** Server calls `db.Database.GetPendingMigrationsAsync()`. If empty, skip the entire backup + migration block; proceed to normal startup.
2. **WAL checkpoint.** Run `PRAGMA wal_checkpoint(TRUNCATE)` to flush pending writes into the main DB file. Ensures the backup captures a consistent state.
3. **Backup the DB.** Use SQLite's online backup API (`SqliteConnection.BackupDatabase()`) — safe with WAL, doesn't require closing the DB. Backup destination is on the USB drive (not SD card) at:

   ```
   /media/openastroara/.araback/migrations/data_pre-v<from>-to-v<to>_<iso8601>.db
   ```

   Example: `data_pre-v0.0.1-to-v0.0.2_20260601T142733Z.db`. Naming embeds both the source version (running ARA's reported version) and the target version (the assembly version we're about to migrate into) so rollback is unambiguous.

4. **Backup integrity check.** Run `PRAGMA integrity_check` on the backup file. If it returns anything other than `ok`, abort the migration entirely:
   - Server logs `MIGRATION_BACKUP_INTEGRITY_FAIL` (critical)
   - Server refuses to start; systemd will retry per `RestartSec=3` but the failure persists
   - WILMA on next connect sees `pending_restart` flag style state: a critical notification "Database migration aborted — backup integrity check failed. Contact support; do not retry without expert help."
   - This guards against migrating into a corrupted state if the source DB has subtle damage

5. **Retention policy.** Keep the last 5 migration backups; older backups are auto-deleted at this step. (Users wanting longer retention can copy backups out manually via WILMA's backup UI per §43.)

6. **Apply EF Core migrations.** Server calls `await db.Database.MigrateAsync()`. EF Core wraps each migration in its own transaction; if any migration throws, the partial transaction rolls back, the DB remains at the prior schema version, and an exception bubbles up to step 7.

7. **Failure handling — automatic restore.** If `MigrateAsync` throws:
   - Server logs `MIGRATION_FAILED` (critical) with the full exception + migration name
   - Server copies the backup from step 3 back over the live DB path (preserving WAL by copying `data.db` only — the WAL was already checkpointed in step 2, so the backup is self-contained)
   - Server re-checks `__EFMigrationsHistory` to confirm we're back at the source schema version
   - Server emits a startup-failure WS event (queued for next WILMA connect) with: source version, target version, failed migration name, exception summary
   - Server starts up on the **prior** schema version (old code paths still work because we haven't loaded the new binary's data-layer assumptions yet — caveat: this only works if the new binary's code is backward-compatible-readable on the old schema; see "Failure on mixed-version mismatch" below)
   - WILMA shows critical notification with [Roll back server to v<previous>] action — which kicks the user to a manual `apt install openastroara-server=<previous version>` flow via docs/DEPLOY.md

8. **Success path.** On clean migration, server logs `MIGRATION_APPLIED` per migration with timing, emits `server.migration_complete` WS event (`{from_version, to_version, migrations_applied: [...], backup_path, elapsed_ms}`), and proceeds with normal startup.

**Migration UX from the user's perspective:**

For most upgrades (small schema changes — adding a nullable column, creating a new table), the entire backup + migrate flow completes in 1–5 seconds. The user sees nothing different from a normal restart.

For larger migrations (e.g., a future backfill that touches every row in `frames`), startup time can stretch to 30–60+ seconds. To prevent the user thinking the server crashed:

- Server emits `server.migrating_database` WS events with progress (per-migration name + estimated row count + completed count) — but this is best-effort since most clients are disconnected during startup
- WILMA's connect screen detects "server unreachable for > 10 seconds after expected boot" and shows: "Server is taking longer than usual to start — it may be applying a database upgrade. Wait up to 5 minutes before troubleshooting."
- After connect, `pending_restart`-style banner shows briefly: "Database migrated from v0.0.1 to v0.0.2 — backup saved to .araback/migrations/" then auto-dismisses after 10 s

**Forward-compatibility policy (downgrade attempts):**

Server refuses to start if the DB's `__EFMigrationsHistory` contains migrations the running binary doesn't know about (i.e., user installed v0.0.3, ran it once, then downgraded to v0.0.2). Behavior:

- Server logs `DB_SCHEMA_AHEAD_OF_BINARY: db_max_migration=<name>, binary_max_migration=<name>` (critical)
- Server exits with non-zero status; systemd restart loop keeps trying but failure persists
- WILMA on next connect sees this via a `/healthz` (per Tier 2 health-check gap) or `/api/v1/server/state` 503 with `code: "schema_ahead_of_binary"`
- User's path forward: re-install the newer server version (data is intact) OR restore a pre-migration backup from `.araback/migrations/` via `/api/v1/server/restore-from-backup {path}` (deferred — see the `P1`–`P5` issue backlog; for now this is a docs/DEPLOY.md manual SSH instruction)

ARA does **not** generate down-migrations in the initial release. EF Core supports `Down()` methods but maintaining them doubles the testing surface and the realistic recovery path is "restore backup, downgrade binary" — not "run a down-migration that the dev team only partially tested." If a user needs to roll back schema, they restore the pre-migration backup. A future release may reconsider for specific high-risk migration types.

**Bundled migrations structure:**

```
src/OpenAstroAra.Data/
├── OpenAstroAra.Data.csproj  (refs Microsoft.EntityFrameworkCore.Sqlite)
├── AraDbContext.cs           (DbContext with DbSet<Frame>, DbSet<Session>, ...)
├── Entities/
│   ├── Frame.cs
│   ├── Session.cs
│   └── ...
└── Migrations/               (auto-generated, hand-reviewed)
    ├── 20260101_InitialCreate.cs        (Phase 4 baseline)
    ├── 20260101_InitialCreate.Designer.cs
    ├── 20260601_AddSessionNotes.cs      (example v0.0.2)
    └── AraDbContextModelSnapshot.cs
```

Migration files are bundled into the assembly; no external `.sql` files to ship. The .deb's `/opt/openastroara/` install path stays clean.

**Workflow for adding a migration (developer / AI during the port):**

1. Modify entity class or DbContext (e.g., add property `public string? Notes { get; set; }` to `Session`)
2. Run `dotnet ef migrations add AddSessionNotes --project src/OpenAstroAra.Data` — generates the `Up()`/`Down()` migration file
3. Hand-review the generated SQL via `dotnet ef migrations script --idempotent`
4. Run `dotnet ef database update` against a test DB to verify
5. Add an integration test in §14.1 covering: start with prior-version DB fixture → run server → assert migration applied + data preserved
6. Commit (migration file + entity change + test in same commit per the settings-registry-style discipline)

The pre-PR gate (§14.4) runs the integration tests, which exercise the migration flow against bundled prior-version DB fixtures (`OpenAstroAra.Test/fixtures/migrations/v0.0.1.db`, etc.).

**Cross-platform consideration (dev machines):**

On macOS/Windows dev machines where there's no USB drive, backups go to `~/Library/Application Support/OpenAstroAra/Backups/migrations/` (macOS) or `%LOCALAPPDATA%\OpenAstroAra\Backups\migrations\` (Windows). Same retention policy (last 5). The integration test suite (§14.1) runs migrations against ephemeral SQLite files in `/tmp` per test — no real backups created.

**API surface added:**

| Endpoint | Method | Purpose |
|---|---|---|
| `/api/v1/server/migrations/history` | GET | Returns ordered list of applied migrations + timestamps from `__EFMigrationsHistory` + paths to corresponding backups still on disk |
| `/api/v1/server/migrations/backups` | GET | Lists existing pre-migration backups in `/media/openastroara/.araback/migrations/` with size + timestamp + source/target versions |
| `/api/v1/server/restore-from-backup` | POST | Future (ROADMAP) — pointer-only endpoint today returning 501 "use manual restore procedure in docs/DEPLOY.md" |

**WebSocket events added:**

| Event | Payload | When |
|---|---|---|
| `server.migrating_database` | `{migration_name, rows_processed, rows_total, elapsed_ms}` | Per-migration progress during long migrations (best-effort; most clients disconnected during startup) |
| `server.migration_complete` | `{from_version, to_version, migrations_applied: [...], backup_path, elapsed_ms}` | Once after all pending migrations applied successfully |
| `server.migration_failed` | `{from_version, attempted_to_version, failed_migration, exception_summary, backup_path, restored: bool}` | If migration throws; queued for next WILMA connect |

**§61 search registry entries** (added in 12h Settings sub-PR):

- `server.migrations.history` — keywords: `database version, schema version, migration history, db upgrade, what migrations`
- `server.migrations.backups` — keywords: `database backup, migration backup, pre-upgrade backup, restore database, roll back schema`

**§14.1 integration test cases (added):**

- `migration_applies_on_startup` — fixture DB at v0.0.1 schema → start v0.0.2 server → assert schema upgraded + backup present + data intact
- `migration_failure_restores_backup` — inject deliberately-failing migration → assert backup restored + server exits cleanly + WS event queued
- `forward_compat_refuses_unknown_migrations` — fixture DB at v0.0.3 schema → start v0.0.2 server → assert refuses to start with `schema_ahead_of_binary` error
- `pre_migration_backup_integrity_check_fails_aborts` — corrupt the source DB → start server → assert migration aborts + no schema change + critical log line
- `backup_retention_keeps_last_5` — apply 7 sequential migrations with backups → assert 5 most-recent remain + 2 oldest deleted

**Future follow-ups (ROADMAP):**

- WILMA UI for browsing backups + one-click restore (currently docs/DEPLOY.md manual SSH path)
- Server-side downgrade flow: when user explicitly requests rollback, server stops + binary swaps + DB restores from pre-migration backup atomically
- Optional encrypted backups (`PRAGMA key`) for the future remote-access mode

### 28.15 Corrupted state recovery — beyond power loss

§28.7 (atomic FITS writes) + §28.8 (orphan scan) + §28.11 (scenario matrix) handle the clean-failure-modes path: power yanked mid-operation, the filesystem replays a partial transaction, the server recovers cleanly. This subsection covers the **dirty-failure** path — state that *is* present on disk but is malformed, inconsistent, or truncated in ways the atomic-write pattern can't prevent:

- A user (or buggy build) edited a checkpoint JSON by hand and produced invalid syntax
- A disk-level FS error left a FITS file with a truncated header
- A bug in v0.0.1-ara.N wrote a row with NULL where the schema expects non-null, exposed only after upgrading to v0.0.1-ara.N+1
- SQLite WAL recovery succeeded but `PRAGMA integrity_check` reports `*** in database main *** corruption messages`
- DB and filesystem disagree: row points at `frame-42.fits` but the file isn't there (different from §28.8 orphan — that's "file exists with no row"; this is "row exists with no file")

The unifying principle: **never lose the user's data silently, but never block startup forever waiting for them to fix it.** Each failure mode has a deterministic quarantine-and-continue path.

**Per-artifact failure matrix:**

| Artifact | Failure mode | Server action | User visibility |
|---|---|---|---|
| **Sequence checkpoint JSON** (§28.1) | Parse fails or missing required fields | Rename to `<file>.corrupt.<unix-ts>`, log `CHECKPOINT_CORRUPT` (critical), continue startup *as if* no checkpoint existed → §28.2 recovery treats it as "no sequence was running" | Critical notification: "Couldn't recover the previous sequence — checkpoint file was damaged. Old file preserved at `<path>.corrupt.<ts>` for diagnostics." Sequence does not auto-resume; user must re-start it. |
| **SQLite DB** (`data.db`) | `PRAGMA integrity_check` returns anything other than `ok` on startup | Move `data.db` to `data.db.corrupt.<unix-ts>` + WAL/SHM siblings; restore the most recent §28.14 pre-migration backup; if no backup, initialize a fresh empty DB and run §28.8 orphan scan over existing FITS to rebuild what's recoverable | Critical notification with explicit options: "Database was corrupted. Restored from backup taken <date>." OR (if no backup) "Database was corrupted with no backup available. Started fresh; <N> existing FITS files re-indexed via orphan scan. Sessions and notes from before the corruption are lost — old DB saved to `<path>.corrupt.<ts>`." |
| **Profile JSON** | Parse fails OR schema-validation fails | Move profile to `profiles/<name>.corrupt.<ts>.json`; do NOT auto-recover; mark profile slot as invalid in DB | Critical notification when WILMA loads the profile list: "Profile '<name>' could not be loaded — file was damaged. Recreate from the wizard or restore from your backup ZIP." |
| **Sequence JSON** (saved sequence file loaded by user) | Parse fails | Reject the load with HTTP 422 + `code: sequence_corrupt`; do not move the file (user may want to repair it manually) | WILMA shows error inline in sequence picker; offers [Show file location] for manual recovery |
| **FITS file with malformed header** (orphan scan §28.8) | cfitsio `fits_open_diskfile` returns non-zero | Skip the file; log `FITS_HEADER_CORRUPT` (warning) with path; do not delete (user may want to repair via external tools) | Aggregated: "Recovered <N> frames; <M> had malformed headers and were skipped — see <link to log>" |
| **DB row → missing FITS file** | Row in `frames` table, file at the row's path doesn't exist | Mark the row's `missing` boolean true; do not delete the row (preserves session metadata + stats); WILMA shows the frame greyed-out with "missing file" indicator + relocate button (per §43.8 pattern) | Subtle: greyed-out frame in library; no alarming notification (could be user-moved files). Only escalates to critical if the missing-file rate jumps suddenly (>10% of expected frames in current session). |
| **Calibration metadata JSON** (§39.3 session_meta.json) | Parse fails | Move to `<file>.corrupt.<ts>`; treat the calibration set as if it had no metadata (still usable as raw frames but won't match via §39.5 auto-match) | Notification scoped to calibration browsing UI: "<N> calibration sets have damaged metadata and won't auto-match — see Library → Calibration." |
| **Notification feed DB rows** (§46.5) | Individual row JSON payload parse fails | Skip the row at read time; never block startup; log the row ID to journal | Silent unless every single row is corrupt (then critical notification "Notification history damaged"). |
| **Settings registry-stored values** | Value type-coerce fails (e.g., string where bool expected) | Fall back to the registry's `defaultValue`; log a warning | Silent — user sees default; if they had previously set a non-default, the §61 search shows the default with a tooltip "Restored to default — previous value was invalid." |

**Quarantine directory layout:**

```
/media/openastroara/
├── .quarantine/
│   ├── checkpoints/
│   │   └── sequence-<id>.json.corrupt.<unix-ts>
│   ├── databases/
│   │   ├── data.db.corrupt.<unix-ts>
│   │   ├── data.db-wal.corrupt.<unix-ts>
│   │   └── data.db-shm.corrupt.<unix-ts>
│   ├── profiles/
│   │   └── <name>.json.corrupt.<unix-ts>
│   └── calibration-meta/
│       └── <session-id>/session_meta.json.corrupt.<unix-ts>
```

Quarantine is **append-only, never auto-pruned** in the initial release — a damaged DB is the kind of thing a user might want to ship to support 6 months later. docs/DEPLOY.md notes the user can `rm -rf /media/openastroara/.quarantine/<subdir>/` when they're done with diagnostics. A future release may add Settings → Storage → Quarantine browser with size + age + one-click delete.

**Cross-quarantine consistency check** runs at the end of every startup:
- If `data.db` was just restored from backup AND there are FITS files newer than the backup's timestamp → run an unscheduled §28.8 orphan scan over just the post-backup FITS to recover them into the restored DB
- If a sequence checkpoint was quarantined → ensure no `frames` rows reference a `session_id` from that checkpoint that no longer exists in the DB (they become §28.8-style orphans automatically)

**Distinguishing recoverable vs unrecoverable cleanly** — the key heuristic:

| Property of damage | Treatment |
|---|---|
| File parses but values are out-of-range / schema-invalid | **Recoverable** — log the violation, apply the registry default OR skip the row, continue |
| File doesn't parse at all (syntax error, truncated mid-byte) | **Quarantine + continue** — don't try to repair; the user may have backups |
| DB integrity_check fails | **Restore from backup** if available; otherwise fresh-DB + orphan scan |
| FITS body invalid but header valid | **Skip the file, preserve it** — user may want it for external recovery tools |
| FITS body valid but DB row missing it | **Recover via §28.8 orphan scan** (the normal path) |
| Both file missing AND row present | **Mark row `missing`** — don't delete; preserves stats + session continuity |

**Bug-report integration** (§54): when any quarantine action fires during startup, the bug-report log capture per §54.2 includes the quarantined file paths in the "context" section so support has the diagnostic state in-hand from the first round trip.

**§14.1 test cases (added):**

- `corrupt_checkpoint_json_quarantines_and_continues` — write garbage to a checkpoint file → start server → assert quarantine file exists, `CHECKPOINT_CORRUPT` logged, server reaches ready state
- `corrupt_db_restores_from_migration_backup` — corrupt `data.db` (zero out a page) → assert backup restored, post-backup FITS re-indexed
- `corrupt_db_no_backup_fresh_start_with_orphan_scan` — corrupt `data.db` with no backup → assert fresh DB + N orphan-scanned frames present
- `db_row_points_at_missing_fits` — insert frames row for non-existent file → assert row marked `missing=true` and not deleted
- `malformed_fits_header_skipped_not_deleted` — write a "FITS" file with truncated header → assert orphan scan skips it + file still on disk + warning logged
- `corrupt_profile_blocks_load_not_startup` — write garbage to profile JSON → assert server starts cleanly + profile load returns 422 + WILMA shows the per-profile error
- `quarantine_directory_append_only` — quarantine 3 files at different timestamps → assert all 3 still present, none auto-deleted

**§61 search registry entries:**

- `storage.troubleshoot_quarantine` — keywords: `corrupted, quarantine, damaged file, recovered, restored backup, can't open profile, sequence corrupt, db corrupt`
- `storage.quarantine_path` — keywords: `quarantine folder, damaged files location, recovery files`

**Cross-references:**

- §28.1 — sequence checkpointing (writes the JSON this section quarantines)
- §28.7 — atomic FITS writes (prevents most dirty failures; this section handles what slips through)
- §28.8 — orphan FITS scan (the partner mechanism — file exists, row missing; this section handles row exists, file missing)
- §28.11 — power-loss scenario matrix (clean-failure path; this section is the dirty-failure path)
- §28.14 — EF Core migrations + pre-migration backups (provides the backups this section restores from)
- §43.8 — what's NOT backed up (FITS aren't auto-backed-up; influences row-points-at-missing-file behavior)
- §46 — notification feed (delivery mechanism for the quarantine-fired-during-startup messages)
- §54.2 — bug-report log capture (includes quarantine state)
- §73 — exception handling strategy (the per-quarantine logging follows §73.3 structured-exception format)

---

## 29. Storage / disk-space policy

Two distinct storage domains: **Pi side** (FITS frames + session state + profiles + sequences + calibration library + logs, server-managed, **on a mandatory USB drive**) and **WILMA side** (bundled catalogs + downloaded sky imagery surveys + cached tiles + draft sequences, client-managed).

**Pi-side storage is on a USB drive — REQUIRED, not optional.** The Pi's SD card holds only the OS, the `openastroara-server` binary, the systemd unit, and `/etc/openastroara/`. All ARA persistent data (frames, DB, profiles, sequences, logs) lives on an external USB drive that the user provides and configures during first-run setup. Reasons:

- SD cards have limited write endurance (typically 1,000-10,000 P/E cycles on consumer cards). A typical astrophotography night writes 50-100+ GB of FITS data; on an SD card that's months-to-a-year of life before failure.
- SD card failure during a session = lost imaging data plus a bricked Pi.
- USB SSDs (or even quality USB 3.0 sticks) handle sustained writes orders of magnitude better.
- docs/DEPLOY.md recommends USB 3.0 SSDs or quality USB 3.0 sticks from reputable brands. Strongly discourages "free promotional" USB sticks of unknown provenance.

The server refuses to enter "ready" state without a configured USB drive (§29.1.1).

### 29.0 WILMA-side storage (Flutter client)

Goes in platform-default app data directory:
- macOS: `~/Library/Application Support/OpenAstroAra/`
- iOS: app sandbox documents
- Android: app sandbox files dir
- Windows: `%APPDATA%\OpenAstroAra\`
- Linux: `~/.local/share/org.openastro.openastroara/`

Contents:
| Sub-directory | Contents | Size budget |
|---|---|---|
| `catalogs/` | Bundled HYG, Tycho-2, NGC/IC, Caldwell, Sharpless, MPC comets, constellation art, nebula vectors | ~200 MB (bundled, immutable) |
| `hips/<survey>/` | Downloaded HiPS tile sets per §36 (DSS2, Mellinger, eROSITA, etc.) | Variable — 0 GB to TB depending on what user downloads |
| `stellarium-dss2/` | DSS2 HiPS tiles for the planetarium's optional sky-survey layer, fetched on demand through the client's loopback server (replaced `aladin-cache/`, Aladin Lite is gone) | Capped at about 512 MB: the least recently fetched tiles are evicted first (down to 90% of the cap); the index and overview images are never evicted |
| `sequences/` | Draft + saved sequence JSON files built in WILMA | Tiny (KB per file) |
| `profiles/` | Profile drafts (sync to Pi when connected) | Tiny |
| `frames-downloaded/` | FITS files the user pulled from the Pi for review | Variable, user-managed |
| `logs/` | Client-side logs | Rolling, capped at 100 MB |

Settings → Storage on WILMA shows total usage, per-survey breakdown, "Clear cache" button per category.

### 29.1 Save location (Pi side)

Server stores ALL persistent data on the configured USB drive at `/media/openastroara/`. Layout:

```
/media/openastroara/                            (mandatory USB drive)
├── captures/<session-id>/<target>/<filter>/    FITS frames
│   └── <frame>.fits + .thumb.jpg + .preview.jpg
├── calibration/                                Calibration library (§39.9)
│   ├── darks/<camera-id>/<gain>_<temp>_<exp>/
│   ├── bias/<camera-id>/<gain>_<offset>/
│   └── flats/<camera-id>/<filter>_<rot>_<focus>/
├── db/openastroara.db                          SQLite session + frames + profiles + sequences + faults DB
├── profiles/                                   Profile JSON files (canonical)
├── sequences/                                  Sequence library (§38.2)
│   ├── library/
│   ├── imported/
│   └── active/
├── templates/                                  User-customized templates
├── logs/                                       Serilog rotating output, capped 14 days
└── .araback/                                   Auto-generated backup zips (per §43)
```

The Pi's SD card holds only: OS, `openastroara-server` binary (under `/opt/openastroara/`), systemd unit, `/etc/openastroara/storage.conf`, and a tiny placeholder `/var/lib/openastroara/` (used only briefly during first-run before USB is configured).

### 29.1.1 USB drive configuration (first-run)

After `sudo apt install openastroara-server` completes:

1. Server starts in **`needs_storage`** mode. `GET /api/v1/server/info` returns `{ "status": "needs_storage", "available_usb_drives": [{...}, {...}] }`.
2. `GET /api/v1/server/storage/candidates` enumerates connected USB block devices (via `lsblk -J --output NAME,UUID,SIZE,MOUNTPOINT,LABEL,FSTYPE`) excluding the OS root + boot partitions. Drives need not be mounted yet — the helper script handles mounting.
3. WILMA prompts user: *"Select a USB drive for ARA data:"* with size + label + filesystem type + free space (if mounted) per option.
4. User picks → WILMA calls `POST /api/v1/server/storage/configure { "uuid": "..." }`.
5. Server invokes the **configure-storage helper** (§29.1.4) as root — on a packaged install through `openastroara-storage@.service` (request file + `systemctl start`, polkit-authorised; the daemon's unit has `NoNewPrivileges=true` so sudo cannot run inside it), on a dev rig via sudo:
   - Helper validates the UUID, validates the filesystem (exFAT or ext4), creates `/media/openastroara`, unmounts a *different* drive still holding it (switching stores: a busy one refuses with `device_busy previous_store` before fstab changes, and a mount that then fails puts the previous drive back), rewrites the fstab line, mounts the drive and checks it is the one on top, chowns to `openastroara:openastroara` (ext4; exFAT ownership comes from the mount options)
   - On `ERROR: not_ext4` → server responds 422 with `{ "code": "not_ext4", "fs": "exfat" }`; WILMA presents the reformat path (§29.1.3)
   - On `ERROR: uuid_not_found` → server responds 422 with `{ "code": "uuid_not_found" }`; WILMA asks user to re-plug and retry
   - On `OK` → continue
6. Server:
   - Writes UUID to `/etc/openastroara/storage.conf` (permanent pin)
   - Creates directory structure on the USB drive
   - Initializes the SQLite DB per §28.6
   - If USB already has existing ARA data (re-using a drive from another Pi): asks WILMA `"Found existing ARA data on this drive (12 profiles, 47 sessions). Use this data?"` → either continue with existing data or initialize fresh
   - Transitions to **`ready`** mode

The configured UUID is pinned. If the user replaces the USB drive, they go back through the configuration flow. The user experience is **plug drive in → pick in WILMA → done** — no SSH, no manual fstab editing, no terminal.

### 29.1.3 ext4 reformat flow (in-app)

When the user picks a non-ext4 drive in §29.1.1, WILMA presents a destructive-action confirmation:

```
┌────────────────────────────────────────────────────────────┐
│  ⚠ Drive must be reformatted as ext4                        │
│  ──────────────────────────────────────────────────────────  │
│  Drive:     "WD My Passport"  (931 GB)                       │
│  Current FS: exFAT                                            │
│                                                               │
│  ARA requires ext4 for the durability guarantees its capture │
│  pipeline depends on (§28). To use this drive with ARA, it    │
│  must be reformatted. **This will permanently erase           │
│  everything on the drive.**                                   │
│                                                               │
│  To confirm, type the drive's label below:                    │
│  ┌───────────────────────────────┐                            │
│  │                                │                            │
│  └───────────────────────────────┘                            │
│  (case-sensitive)                                             │
│                                                               │
│  [Reformat as ext4 + use this drive]    [Pick another drive] │
└────────────────────────────────────────────────────────────┘
```

The [Reformat] button is disabled until the typed label matches exactly. On click, WILMA calls `POST /api/v1/server/storage/reformat { "uuid": "...", "label_confirmation": "..." }`. Server validates the label echo, then invokes the helper with `--format`:

- Helper double-checks the label against `blkid` output (defense in depth — the server already validated, but the helper validates independently)
- Helper unmounts the drive if mounted, runs `mkfs.ext4 -L <label>` (preserves the original label), then proceeds with the §29.1.4 mount + chown flow
- On success: returns `OK`; server transitions to **`ready`** and continues with §29.1.1 step 6

If the label confirmation fails server-side OR helper-side: server returns 422 with `{ "code": "label_mismatch" }`; WILMA re-prompts. Reformat never proceeds without two layers of label validation.

**Why label-echo confirmation:** stronger than a [Yes I'm sure] checkbox. Forces the user to look at the drive (or `lsblk` output) and copy the label deliberately. Prevents the "I clicked the wrong drive in the picker" disaster.

### 29.1.4 configure-storage.sh helper (root-run via a systemd template unit)

Lives at `/opt/openastroara/scripts/configure-storage.sh`, installed by the .deb (§34.3). It always runs as root; how the daemon gets it run depends on the install:

- **Packaged install (the Pi):** `openastroara-server.service` has `NoNewPrivileges=true`, under which sudo/setuid refuses to run, so the daemon holds no privilege. `StorageDeviceService` writes `/run/openastroara/storage/<id>.request` (one helper argument per line, daemon-owned directory from tmpfiles.d), runs `systemctl start openastroara-storage@<id>.service` — a root `Type=oneshot` template unit whose `ExecStart` is `storage-request.sh <id>` — and reads `<id>.result` (line 1: helper exit code, then output). Polkit rule `50-openastroara-storage.rules` lets the service user start exactly that template (verb `start` only), the same shape as guider unit control (§63.3). The wrapper refuses non-regular request files and never opens a path in the daemon-writable exchange directory for writing: the result is built in a private root-only `mktemp -d` directory and `rename()`d into place with `mv -T` (so a symlink-to-directory at the destination is replaced, not followed), so a symlink planted in the exchange directory (the daemon user can unlink and replace any name there) cannot make root write elsewhere; the unit exits 0 once a result is written so a refused operation leaves no failed instance behind. The unit carries no mount-namespace hardening and nothing that implies one (`PrivateNetwork=` implies `PrivateMounts=` per systemd.exec(5)): inside a private mount namespace the helper's mount/umount never reach the host and a disk check would fsck a filesystem still mounted read-write there.
- **Dev rig (daemon run by hand, no packaged unit):** the sudoers drop-in below grants the daemon user passwordless invocation and the service calls `sudo -n` directly.

**Interface:**

```
sudo /opt/openastroara/scripts/configure-storage.sh <uuid-or-/dev/path>
sudo /opt/openastroara/scripts/configure-storage.sh --format [--fs exfat|ext4] <uuid-or-/dev/path> [<expected-label>]
sudo /opt/openastroara/scripts/configure-storage.sh --check <uuid>
sudo /opt/openastroara/scripts/configure-storage.sh --eject <uuid>
sudo /opt/openastroara/scripts/configure-storage.sh --mount-copy <uuid>
sudo /opt/openastroara/scripts/configure-storage.sh --unmount-copy
```

Every mode except `--unmount-copy` first resolves the device (`blkid -U`, or the `/dev/` path of a blank disk; missing → `uuid_not_found`, exit 2) and refuses the partition holding `/`, `/boot` or `/boot/firmware` and its ancestors in every mode, and any other partition on that disk when it is erased (`refused system_disk`, exit 6); a plain mount, `--check` and `--eject` also refuse such a partition while it is mounted anywhere but the store path (`device_busy mounted_elsewhere`, exit 5), and `--mount-copy` keeps its own check, which accepts only the copy path. The script header is the source of truth; this is the shape.

**Behavior (no `--format`): use a drive as the store**

1. The filesystem must be exFAT or ext4, else `ERROR: not_ext4 <fs-type>` + exit 3.
2. Ensure `/media/openastroara` exists.
3. **Switching drives:** a *different* drive mounted at the store path is unmounted first (after `sync`). A busy one refuses with `ERROR: device_busy previous_store` + exit 5, with fstab and the mount untouched.
4. Rebuild `/etc/fstab` under a lock (atomic temp + rename): drop any line for the mount point and add this drive's (exFAT: `uid`/`gid`/`fmask`/`dmask` ownership options; ext4: `data=ordered,errors=remount-ro`; both `nofail,x-systemd.device-timeout=10`).
5. Mount `/media/openastroara` unless this drive is already on top there, then check the drive on top *is* this one (`mount_failed wrong_device` otherwise).
6. ext4 only: `chown` the mount root (recursively only right after a format); exFAT ownership comes from the mount options.
7. Any failure after step 3 puts the previous drive back: its fstab line is restored and it is remounted, so frames never fall through to the SD card.
8. Echo `OK /media/openastroara` + exit 0.

**Behavior (`--format`)**

1. The drive's current label must equal `<expected-label>` (empty only for a drive with no label), else `ERROR: label_mismatch <actual-label>` + exit 4.
2. A partition is promoted to its whole disk. A *different* drive holding the store is released first (step 3 above), before anything is erased.
3. Every mounted piece of the disk is unmounted (busy → `device_busy`, exit 5), all signatures are wiped, a GPT with one partition is written (Microsoft Basic Data for exFAT, so Windows and macOS read it), and the filesystem is made with label `ARA-DISK` (`mkfs_failed`, exit 7, puts the previous store back).
4. Continue as the no-`--format` path from step 4 with the NEW uuid; echo `OK /media/openastroara <new-uuid>` + exit 0.

**Behavior (`--check`, `--eject`)**

- `--check` unmounts the drive, runs `fsck.exfat -y` / `e2fsck -f -y` (exit 1, or 2 for e2fsck, counts as repaired), and remounts it only if it was the store (mounted there, or named in fstab after an eject). It echoes `OK /media/openastroara checked clean|repaired` for the store, `OK <device> checked …` for any other drive.
- `--eject` flushes and unmounts the drive (`device_busy` when busy). The fstab line stays, so a replug automounts.

**Behavior (`--mount-copy`, `--unmount-copy`): disk-to-disk copy target**

- `--mount-copy` mounts a second drive at `/media/openastroara-copy` with no fstab line, so it is gone after a reboot. The store itself is refused (`refused is_store`, exit 6), the filesystem must be exFAT or ext4, and a drive mounted elsewhere is refused (`device_busy mounted_elsewhere`). exFAT gets the store's ownership options; for ext4 the mount root is chowned to the daemon (never recursively). Existing subfolders on an ext4 target that belong to another user stay theirs, so files copied into them fail one by one (counted, with the first reason shown) rather than the helper taking them over. The daemon's unit lists the path as an optional `ReadWritePaths=`.
- `--unmount-copy` flushes and unmounts every layer at that path (`device_busy copy_target` when busy). Nothing mounted is a success.

**Sudoers drop-in** (`/etc/sudoers.d/openastroara`, added by postinst per §34.3):

```
openastroara ALL=(root) NOPASSWD: /opt/openastroara/update.sh
openastroara ALL=(root) NOPASSWD: /opt/openastroara/scripts/configure-storage.sh
```

On a packaged install neither line is reachable (NoNewPrivileges, above); the storage line serves dev rigs and the update line is pending the same template-unit treatment (the `P1`–`P5` issue backlog). Scope is narrow: only these two scripts, only as root, only nopasswd. The `openastroara` user has no shell (system user per §34.3), isn't reachable interactively, and the scripts validate their own inputs. No direct `/usr/bin/mount` or `/sbin/mkfs.ext4` permissions are granted — all storage operations route through the helpers so their validation logic can't be bypassed.

**Helper script exit codes:**

| Code | Meaning (`ERROR:` token) |
|---|---|
| 0 | Success |
| 2 | UUID not found in `blkid` (`uuid_not_found`) |
| 3 | Filesystem is neither exFAT nor ext4 (`not_ext4`) |
| 4 | Label mismatch on `--format` (`label_mismatch`) |
| 5 | Device busy — unmount failed, or the drive is mounted elsewhere (`device_busy`, `device_busy mounted_elsewhere`) |
| 6 | Refused: the root or boot partition, or an erase on the OS disk (`refused system_disk`), or the store as a copy target (`refused is_store`) |
| 7 | mkfs failed (`mkfs_failed`) |
| 8 | mount failed, or the fstab rebuild could not run (`mount_failed`, `fstab_unreadable`, `fstab_tmp_failed`, `fstab_locked`) |
| 9 | Usage error — bad or conflicting arguments (`usage`) |
| 10 | chown failed / no resolvable owner (`chown_failed`) |
| 11 | fsck failed on `--check` (`fsck_failed`) |
| 12 | This kernel cannot mount exFAT: not listed, the module does not load, and no `mount.exfat` (`exfat_unsupported`). Erase as exFAT is refused before anything is unmounted or wiped |

The table mirrors the header of `configure-storage.sh`; the script is the source of truth (#1248 reconciled the two — 9 had been listed as the fstab write failure).

Each code maps to a structured `code` field in the server's 422 response so WILMA can surface a specific user-facing message.

### 29.1.2 USB unplug detection

Server watches the USB mount point (filesystem watcher on the parent dir). On unmount/disconnect:

- Active sequence pauses immediately at next safe point (no new exposures)
- Active capture: in-flight frame's bytes go to a tmpfs buffer, flushed once the drive returns OR discarded after 60s
- WebSocket event: `{ "type": "storage.unmounted", "severity": "critical" }`
- WILMA shows full-screen alert: *"USB drive disconnected. Sequence paused. Reconnect the drive to resume."*
- On remount (same UUID): server detects, resumes sequence; users sees "Storage reconnected" toast

If a different UUID mounts: server ignores it (not the configured drive).

### 29.2 Storage info endpoint

`GET /api/v1/server/storage` returns:

```json
{
  "save_path": "/media/usb1/captures",
  "is_usb_mount": true,
  "total_bytes": 1099511627776,
  "available_bytes": 442381533184,
  "frame_size_estimate_bytes": 52175232,
  "frames_remaining_estimate": 8479,
  "camera": {
    "name": "ZWO ASI2600MM Pro",
    "dimensions": "6248×4176",
    "bin": "1×1",
    "bit_depth": 16
  }
}
```

If no camera connected: `frame_size_estimate_bytes` defaults to 40 MB (a typical mid-sized CMOS estimate), with `camera: null`.

### 29.3 Frame-size estimation formula

```
bytes_per_pixel = 2 if camera.MaxADU > 255 else 1
frame_size_bytes = ceil(width / binX) * ceil(height / binY) * bytes_per_pixel + 16384  // FITS header overhead
```

Uses **uncompressed worst-case** for safety — real frames may compress to 30-60% via XISF Zstandard compression (FITS is always written uncompressed, #1148), but estimating high prevents surprises mid-night.

### 29.4 Sequence-start validation

When client sends "start sequence," server first checks:

- If `available_bytes < 2 GB`: include a warning in the start response
- If `is_usb_mount = false` (save path is on SD card or internal): include a USB-recommendation warning

Client displays the result as a confirmation modal before actual sequence kickoff:

> Save location: `/media/usb1/captures` — 412 GB free.
> ZWO ASI2600MM Pro at 1×1 bin produces ~52 MB per frame; room for ~8,479 frames.
>
> [Start sequence]  [Cancel]

Or if low / on SD card:

> ⚠ Save location is the Pi's SD card with 8.2 GB free (~110 frames).
> Recommended: configure a USB drive in Settings → Storage.
>
> [Start anyway]  [Cancel]

### 29.5 Mid-sequence disk full

- Capture write fails (`IOException: No space left on device`)
- Sequencer pauses at that instruction; state is checkpointed
- Queued notification: *"Capture failed — disk full at frame N. Free space or change save location, then resume."*
- No automatic deletion or rotation in the initial release. User intervenes.
- A future release may add rotation policies (delete oldest unflagged, archive to cloud, etc.)

### 29.6 Settings → Storage panel (client)

- Current USB drive: label, total / free space, throughput meter, "Healthy" indicator
- **Configured UUID** display (so user knows which drive is "the one")
- "Switch storage drive" → re-runs the §29.1.1 configuration flow (warns about migrating data)
- "Eject safely" → unmounts the drive cleanly so user can swap (sequence must not be running)
- Link to docs/DEPLOY.md USB hardware recommendations + backup instructions
- Auto-prune policy editor (per §29.5): never / monthly / weekly with rating-based rules

### 29.7 docs/DEPLOY.md content (USB drive setup)

**The default path is automatic.** Plug a USB drive in, then in WILMA: Settings → Storage → Configure → pick the drive. If the drive isn't ext4, WILMA offers in-app reformat (§29.1.3 with label-echo confirmation). If the drive is already ext4, the §29.1.4 helper mounts + chowns it and ARA starts using it. No terminal needed.

The manual fallback below is for advanced users with custom partitioning needs, immutable-distro setups where `/etc/fstab` isn't writable, or troubleshooting:

```bash
# 1. Plug in your USB drive (USB 3.0 SSD recommended; quality USB 3.0 stick acceptable).
#    DO NOT use a cheap promotional USB stick — they fail.

# 2. Find the drive's UUID:
lsblk -f
# Look for your drive (e.g., /dev/sda1) and note its UUID.

# 3. Format the drive as ext4 — REQUIRED. ARA refuses to start on non-ext4
#    filesystems per §28.9 (NTFS / exFAT / FAT32 lack the durability semantics
#    ARA's atomic-write pipeline depends on). This WIPES the drive — back up first.
sudo mkfs.ext4 -L openastroara /dev/sda1

# 4. Create the mount point + persistent mount with durability options per §28.9:
sudo mkdir -p /media/openastroara
echo 'UUID=<your-uuid> /media/openastroara ext4 defaults,data=ordered,noatime,errors=remount-ro,nofail,x-systemd.device-timeout=10 0 2' \
  | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
sudo mount -a

# 5. Set ownership so the openastroara user can write:
sudo chown -R openastroara:openastroara /media/openastroara

# 6. Tell ARA to use this drive — open WILMA, Settings → Storage → Configure,
#    pick the drive. ARA detects it's already mounted + ext4 + writable and
#    skips the helper's mount/chown steps.
```

### 29.8 §61 search registry entries

- `storage.configure` — keywords: `usb drive, storage setup, mount, configure drive, ara data location, pick drive, where data goes`
- `storage.reformat` — keywords: `reformat drive, format usb, ext4, wipe drive, erase storage, convert exfat`
- `storage.switch_drive` — keywords: `change drive, swap drive, new usb, migrate data, switch storage`
- `storage.eject` — keywords: `eject, unmount, safely remove, disconnect drive, take drive out`
- `storage.troubleshoot` — keywords: `drive disappeared, mount failed, permission denied, can't write to drive, storage error, not ext4`
- `storage.logs.location` — keywords: `log files, server logs, where are logs, /var/log, journal`
- `storage.logs.retention` — keywords: `log rotation, log retention, log cleanup, disk usage logs, clear old logs`

### 29.9 Log rotation + retention (Pi side)

Logs live at `/var/log/openastroara/` (on the Pi's SD card, not the USB drive — keeps log writes off the data-write path and survives USB unmount). Serilog file sink writes one file per startup with daily rolling; `logrotate` handles compression + retention.

**Disk budget:** worst case ~3 GB (30 daily files × 100 MB pre-compress); realistic ~200–500 MB after gzip (~10:1 on text logs). Fits comfortably on a 16 GB SD card alongside the OS + binaries.

**.deb installs `/etc/logrotate.d/openastroara`:**

```
/var/log/openastroara/*.log {
    daily
    rotate 30
    size 100M
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
    create 0640 openastroara openastroara
    sharedscripts
}
```

Key choices explained:
- `daily` — rotation cadence aligned with imaging session boundaries
- `rotate 30` — 30 days of history (enough to capture seasonal hardware quirks + bug-report context per §54)
- `size 100M` — safety cap; daily rotation usually triggers first, but a runaway-error scenario can't blow past 100 MB before rotation
- `compress` + `delaycompress` — gzip yesterday's file but keep today's uncompressed for live `tail -f` debugging
- `copytruncate` — Serilog keeps its file descriptor open; we copy + truncate instead of rename + reopen (would lose live writes during the gap)
- `create 0640 openastroara openastroara` — recreated file has correct ownership + tight read perms (bug-report zip per §54 reads via the openastroara group)
- `sharedscripts` — defensive; doesn't matter for the single-glob case but harmless

logrotate runs daily via `/etc/cron.daily/logrotate` (standard Debian — no extra unit needed).

**Pressure handling (storage approaches full):**

When `/var/log/openastroara/` free space drops below 500 MB:
- Server downgrades log level from Debug → Info (drops verbose-mode traffic)
- Emits `storage.log_pressure` WS event (severity: warning) with current free + threshold
- WILMA surfaces a non-modal notification in the §46 feed: "Server log volume low — consider checking SD card capacity"

When free space drops below 100 MB:
- Server downgrades log level further to Warning (drops Info except critical lines)
- Force-runs logrotate immediately (`logrotate -f /etc/logrotate.d/openastroara`)
- Emits `storage.log_pressure` (severity: critical)
- If post-rotation free space is still < 100 MB, server logs `LOG_VOLUME_CRITICAL_DROPPING_INFO_LOGS` once + stops writing Info entirely

At no point does log pressure block sequence operation — capture, dither, plate-solve, etc. all continue. The diagnostic value of logs is secondary to keeping the session running. The §66 backpressure model and the §28 atomic-write pipeline are unaffected; only Serilog's verbosity is throttled.

**Bug-report zip behavior (§54 cross-ref):**

The §54 bug-report zip's "logs" tier already pulls from `/var/log/openastroara/*.log*` (the `*` covers both rotated `.log.1`, `.log.2.gz`, etc. and the live `.log`). No change needed — logrotate's output is naturally bug-report-ready. Zip size estimate updated in §54 to "10–500 MB depending on retention window" (was "10–100 MB").

**Journal (systemd) coexists:**

systemd-journal captures stdout/stderr from the service unit; ARA Core writes structured logs to Serilog files for searchability + journal text logs as a backup. Journal rotation is system-managed (default `SystemMaxUse=4G` on Trixie); docs/DEPLOY.md adds an optional `/etc/systemd/journald.conf.d/openastroara.conf` recommendation:

```
[Journal]
SystemMaxUse=1G
SystemMaxFileSize=50M
```

— but not required; default journal behavior is fine for typical Pis.

**Log location summary (cross-platform):**

| Platform | Path | Set by |
|---|---|---|
| Pi (production) | `/var/log/openastroara/ara-YYYYMMDD.log` | .deb postinst + logrotate |
| Linux dev | `/var/log/openastroara/` (if running as `openastroara` user) OR `~/.local/share/openastroara/logs/` (user dev) | env var `OPENASTROARA_LOG_DIR` |
| macOS dev | `~/Library/Logs/OpenAstroAra/ara-YYYYMMDD.log` | platform default; logrotate N/A; manual cleanup |
| Windows dev | `%LOCALAPPDATA%\OpenAstroAra\Logs\ara-YYYYMMDD.log` | platform default; logrotate N/A; manual cleanup |

On dev platforms (macOS/Windows), Serilog's own `retainedFileCountLimit=30` + `fileSizeLimitBytes=100MB` enforces the same caps in-process (no logrotate available). Production Pi relies on logrotate exclusively.

**WILMA UI surface:**

Settings → Storage adds a "Logs" sub-panel showing:
- Current log volume size (`du -sh /var/log/openastroara/`)
- Retention window (read-only display: "30 days, daily rotation, 100 MB max per day")
- [Open in file manager] (on Linux/macOS desktop)
- [Force rotate now] (calls `POST /api/v1/server/logs/rotate` — runs `logrotate -f`; returns 200 + new disk usage)
- [Download current log] (streams `/var/log/openastroara/ara-<today>.log`)

No user-facing knobs for rotation cadence / size cap in the initial release — Linux logrotate defaults are battle-tested; per-user tuning has no real demand. A future release could expose them if observatory operators ask.

**§14.5 integration test cases (added):**

- `logrotate_rotates_at_size_cap` — write 100 MB of synthetic log lines, run `logrotate -f`, assert two files exist + new one is empty
- `log_pressure_event_fires_below_threshold` — fill log volume to 400 MB free, assert `storage.log_pressure` WS event emitted
- `log_pressure_does_not_block_capture` — under 100 MB free, start a 30 s exposure, assert frame completes + FITS file written

---

## 30. First-run + launch flow (client)

### 30.1 Launch sequence

1. **Splash screen** (1-2 seconds) — ARA logo placeholder. mDNS server discovery runs in background simultaneously.
2. **Server connect** — only shown when:
   - mDNS finds 0 servers (manual IP/port entry), OR
   - mDNS finds 2+ servers (user picks)
   - If the scan finds the last rig this client used (by name, ALP-4890), skip this screen and connect (no auth per §67); otherwise show the list, even with one rig (#1129)
3. **Profile box** — skipped until the first entry when the rig has an active profile (ALP-4890), including a rig picked through *Choose a different rig* before that entry; shown when the rig has no profile, its active one is missing or the rig can't be reached, and after Launchpad. Layout below
4. **Main app** — the NINA-style shell from §25

### 30.2 Profile box

```
┌──────────────────────────────────────────┐
│  OpenAstro Ara                           │
│  Connected to pi-observatory.local       │
│                                          │
│  Active profile:                         │
│    [▼ My Backyard Rig            ]       │   ← shown when ≥1 profile exists
│                                          │
│           [   Image   ]                  │   ← primary action, shown when ≥1 profile exists
│                                          │
│  ─────────  or  ─────────                │
│                                          │
│  [ + Add a Profile ]  [↗ Import Profile ]│   ← ALWAYS visible
└──────────────────────────────────────────┘
```

- **Existing profiles**: dropdown + [Image] visible; [Add] / [Import] also visible below
- **No profiles**: dropdown + [Image] hidden; [Add] / [Import] are the only actions
- Add / Import never gated behind picking an existing profile — users can experiment freely

### 30.3 Subsequent launches

Splash → network scan → the last rig connects on its own when the scan finds it (no auth per §67) → main app on the rig's active profile (the last one loaded). **No taps from cold-launch to imaging** (ALP-4890); a rig the client hasn't used before is one tap. The profile box still shows when the rig has no profile, or the active one is missing, or the profile list can't load (Retry / Plan offline); a Retry that succeeds goes straight in too. Only a session's first entry is automatic: the shell's Launchpad action shows the box, so switching profile stays one action away.

No rig address is stored on the client (#1129): its address and even its name can change between nights (backyard, remote site, a new DHCP lease), so every launch scans (mDNS plus the subnet sweep; on iOS the system's Bonjour browse via NWBrowser, then the subnet sweep if it finds nothing, since iOS refuses raw multicast without Apple's multicast entitlement). A typed address is used for that session only, except a full Tailscale name (`rig.tailnet.ts.net`), which stays the same on every network: the person can tick a box to keep it (#2552). Such a rig is then listed on the connect screen. It is never connected on its own, and one press forgets it. Versions before #1129 saved the list with addresses; the first launch of a newer client deletes it (not on Linux, where the app does not ask the password store). The scan never picks a rig on its own, even when only one answers: a site can have four or five rigs, some not up yet, so the user taps the one they mean. The one exception is the last rig this client connected to (ALP-4890): the client keeps its name (not its address) and connects when the scan finds a rig by that name. Launchpad and *Choose a different rig* always show the list. Once connected, a dropped link (Wi-Fi blip, Pi reboot) reconnects to that same rig automatically, with backoff.

### 30.4 Add a Profile

[+ Add a Profile] launches the **mandatory profile setup wizard** (§37). The wizard is the only profile-creation path in ARA — there is no quick "minimal modal" alternative. The wizard supports [Skip — use defaults] on every screen and [Save & Exit Wizard] at any point, so users in a hurry can land in the main app within a few clicks while still going through the wizard's structure. On final save → `POST /api/v1/profiles` → returns new profile, becomes selected in the dropdown.

**Rationale:** every user-facing setting needs to flow through one canonical setup path so that recommended downloads (§36.12), equipment signatures (§30.7.1), safety policies (§35), and site location all get captured consistently. A bypass modal would make ARA's §0.5 pillar 3 ("discoverable + safe by default") impossible to enforce.

### 30.5 Import a Profile

Modal with a file picker:

- Accepted formats: `.profile.xml` (NINA's existing profile format) and `.profile.json` (future ARA-native format)
- Client uploads to `POST /api/v1/profiles/import` (multipart)
- Server validates schema, returns the parsed profile or a validation error
- Imported profile becomes selected
- If the import is a NINA profile that references equipment ARA can't replicate (e.g., a vendor-specific COM driver), profile imports successfully but those equipment slots are blanked with a one-time notification: *"Imported — your camera setting referenced ASCOM.QHYCCD.Camera which ARA doesn't support; please reselect via Alpaca."*

### 30.6 Server connection management

- No saved servers (#1129): no address is kept and every launch scans again (§30.3). Only the last rig's name is remembered (`last_rig.json`, ALP-4890), so the scan can reconnect to it. The exception is a Tailscale name that the person ticked (`remote_rigs.json`, #2552)
- No auth tokens to manage per §67
- Settings → Server panel: shows current server + connection state
- **Choose a different rig** (profile box) and the shell's Launchpad action return to the scan list (Pi-side state is unaffected)
- the planned remote-access mode (§67.4, ROADMAP) is when tokens come back, scoped to remote endpoints only

§61 search registry entries (§30.2-§30.6 coverage):

- `profiles.list` — keywords: `profiles, profile list, current profile, switch profile, change profile`
- `profiles.add` — keywords: `add profile, new profile, create profile, new rig, fresh profile`
- `profiles.import` — keywords: `import profile, nina profile, .profile.xml, .profile.json, load profile`
- `profiles.duplicate` — keywords: `duplicate profile, copy profile, clone profile, branch profile`
- `connection.choose_rig` — keywords: `choose rig, change rig, different rig, switch server, rescan, find rig` (the profile box's **Choose a different rig** / Launchpad → network scan; nothing to forget since #1129)
- `connection.servers_list` — keywords: `servers, rigs, server list, available servers, rigs on network` (the scan list; detailed multi-server UX in §30.8)

### 30.7 Equipment-change check on profile load

> **Superseded (#1362).** The prompt and its banner were not built. Ara Server reads each device's
> Alpaca identity when it connects and when a sequence starts. When a device has changed, Ara says so in
> a notice and clears the calibrations that were measured through the old one. The design below is history.

Fires between profile selection (§30.2) and main app load. **Only shown on subsequent launches of a profile that has been used before** — first-time profile load skips the prompt because there's nothing to invalidate yet.

**Why this exists:** several ARA subsystems calibrate against the user's specific physical rig — Smart Focus calibration table (§59), backlash values (§59.7), dither auto-magnitude based on pixel scale (§62), §58 first-flip-confirm, filter focus offsets, PHD2 calibration. If the user changes gear between sessions and ARA doesn't know, those calibrations are silently stale. NINA has no equivalent check; users discover stale values the hard way.

**The prompt (default path — Alpaca detected no changes, no user concerns):**

```
┌──────────────────────────────────────────────────────┐
│  Welcome back to "C14 on CEM120"                      │
│  Last session: 2 days ago                             │
│  ──────────────────────────────────────────────────  │
│  Has any gear changed since then?                     │
│                                                       │
│  [ ✓ Nothing changed — continue ]   ← default action  │
│  [ Yes — let me check what changed ]                  │
└──────────────────────────────────────────────────────┘
```

Two taps in the 95% case.

**Expanded prompt (Alpaca detected a change OR user clicked "let me check"):**

```
┌──────────────────────────────────────────────────────┐
│  Welcome back to "C14 on CEM120"                      │
│  Last session: 2 days ago                             │
│  ──────────────────────────────────────────────────  │
│  ⚠ ARA detected one possible change automatically:    │
│  ☑ Focuser (was: Moonlite NiteCrawler — now:          │
│              ZWO EAF #DEF456) — pre-checked           │
│                                                       │
│  Anything else?                                       │
│  ☐ Camera (last: ZWO ASI2600MM Pro #ABC123)           │
│  ☐ Telescope / focal length / reducer                 │
│  ☐ Filter wheel / filters                             │
│  ☐ Mount (last: iOptron CEM120)                       │
│  ☐ Pier / tripod / dovetail / saddle                  │
│  ☐ Guide scope / guide camera / PHD2 setup            │
│  ☐ Something else                                     │
│                                                       │
│  [ Continue ]    [ Cancel — back to profile picker ]  │
└──────────────────────────────────────────────────────┘
```

### 30.7.1 Alpaca auto-detection

Server tracks per-profile equipment signatures via Alpaca `DriverInfo` + `Name` + `DriverVersion`. On profile load, signatures are compared to those stored in the profile. Mismatches:
- Pre-check the relevant checkbox in the prompt
- Show before/after detail line (e.g., *"was: Moonlite NiteCrawler — now: ZWO EAF #DEF456"*)
- User confirms or unchecks (in case it's a driver version bump rather than a real swap)

Alpaca catches obvious cases. The manual checkboxes catch what Alpaca can't see (pier/tripod/dovetail changes, OTA swap on the same camera+focuser, PHD2 config changes, filter swap in the wheel).

### 30.7.2 Invalidation matrix

When user confirms a gear change (checkbox ticked + [Continue]), the affected subsystems are marked stale and re-calibrate on next use:

| Gear change | Invalidates | Behavior |
|---|---|---|
| **Camera** | Pixel scale → dither auto-magnitude (§62); cooler ramp targets sanity-check | Dither magnitude recomputed lazily on next exposure; cooler config flagged "verify in Settings → Camera" |
| **Telescope / focal length / reducer** | Pixel scale (affects §62 dither + §59 AF feature sizing + framing FOV); §58 first-flip-confirm reset | All of the above; user reminded to verify focal length in Settings → Telescope |
| **Focuser** | Smart Focus calibration table (§59); backlash values (§59.7); focus-temp slope | Smart Focus recalibrates on next AF trigger (~5 min one-time cost) |
| **Filter wheel / filters** | Per-filter focus offsets (§59); filter-specific dither cadence (future); flat library matching (§39) | Per-filter AF runs on first use of each filter; flat-matching warns if filter names changed |
| **Mount** | §58 first-flip-confirm reset; meridian flip pause windows verified; polar-align result flagged stale; the guider's Dec mode, Dec backlash values and RA-only dither (#2518, whoever set them) | Every flip on the new mount fires the §58.8 60-second warning again until the user confirms one |
| **Pier / tripod / dovetail / saddle** | §58 first-flip-confirm reset; `pause_after_min` flagged for verification | Every flip fires the §58.8 warning until the user confirms one; wizard's mount screen surfaces a banner *"Verify your `pause_after_min` value still fits your physical rig"* |
| **Guide scope / guide camera / PHD2** | PHD2 calibration; dither settle params; guider RMS baseline (§50) | PHD2 recalibrates on next guiding start (full cal, not auto-restore) |
| **Something else** | Generic flag | Server adds a banner to main app: *"You indicated some gear changed but didn't specify. Calibrations may be stale. Verify before unattended use."* |

Each invalidation logged in the session DB so user can see exactly what got reset and why.

### 30.7.3 Result on the user's screen after [Continue]

If anything was invalidated, the main app shell shows a non-blocking banner across the top:

```
ℹ Equipment-change check: Focuser changed. Smart Focus will recalibrate
  on next autofocus trigger (~5 min one-time cost).        [Dismiss]
```

Auto-dismisses when the relevant calibration completes naturally. User can also force calibrations now from each subsystem's Settings panel.

The same banner shell also hosts the **sky-data-missing banner** described in §36.13 (recommended Data Manager downloads not yet completed for this profile's rig). Multiple banner variants can stack; each shows independently with its own [Dismiss] and CTA.

### 30.7.4 Profile schema additions

```json
{
  "equipment_signatures": {
    "camera":   { "driver_info": "...", "name": "...", "version": "...", "last_seen_at": "..." },
    "focuser":  { ... },
    "mount":    { ... },
    "filter_wheel": { ... },
    "guider":   { ... }
  },
  "last_session_at": "2026-05-19T03:14:15Z",
  "calibration_state": {
    "smart_focus":      { "valid": true,  "last_calibrated_at": "..." },
    "backlash":         { "valid": true,  "last_refined_at": "..." },
    "dither_magnitude": { "valid": true,  "computed_for_pixel_scale": 1.43 },
    "flip_first_confirmed": true,
    "phd2_cal":         { "valid": true,  "last_at": "..." }
  }
}
```

Invalidation = set the `valid` flag to false. The relevant subsystem checks this flag before its next use and re-calibrates if needed.

### 30.7.5 API + WebSocket

| Method | Path | Purpose |
|---|---|---|
| `POST` | `/api/v1/profiles/{id}/equipment-change-check` | User submits which gear changed; server invalidates calibrations |
| `GET` | `/api/v1/profiles/{id}/calibration-state` | Lists current validity of every calibration (for the banner UI) |

```json
{ "type": "calibration.invalidated", "payload": { "subsystem": "smart_focus", "reason": "user_reported_focuser_change", "will_recalibrate_on": "next_af_trigger" } }
```

### 30.7.6 §61 search registry

- `equipment.change_check_on_load` — keywords: `equipment changed, gear swap, recalibrate, what changed`
- `equipment.signatures` — keywords: `equipment fingerprint, driver info, camera model, mount model`

User can search "equipment changed" and jump to the equipment-change-check screen even after dismissing it.

### 30.8 Multi-server support (observatory with 2+ Pis)

ARA's typical deployment is one Pi per rig. Observatory operators sometimes run two scopes on two Pis simultaneously, controlled from a single WILMA app. ARA supports this today via **one-server-at-a-time** with explicit server switching — distinct from §27's per-server single-client policy, which governs how many WILMAs can talk to one Pi. This section governs how one WILMA tracks multiple Pis.

> **Superseded in part (#1129, 2026-10-02):** the client stores no server list. Every launch scans the network and the user picks the rig; since ALP-4890 the one exception is the last rig used, whose name (not address) is kept in `last_rig.json` and which is connected without a tap when the scan finds it. The "known/saved servers", "[Save + Connect]", default-on-launch and saved-server rows below predate that decision and describe planned multi-server UX, not current behaviour.

**Current model: one active connection at a time, chosen from the scan.**

WILMA is connected to exactly one server at any moment; switching (Launchpad / **Choose a different rig**) returns to the network scan and disconnects the current connection cleanly before establishing the new one.

**Why not concurrent connections in the initial release:**

Multi-server-concurrent introduces per-server state forking throughout WILMA (per-server notification feeds, per-server diagnostics state, per-server WS reconnect logic, per-server pending_restart banners, cross-rig dashboards, "which Pi is this safety modal coming from" disambiguation). Each addition is small; together they touch nearly every screen. The engineering payoff is real but disproportionate to the early user count. Single-active-server is shippable in Phase 12a (existing connection flow scales trivially); concurrent multi-server becomes a clean follow-on effort once the single-server baseline is proven.

**Discovery model:**

- mDNS discovery (§32.4) finds *all* ARA servers on the LAN, not just the previously-connected ones
- Discovery flow runs continuously in the background (low-frequency) so the Servers menu shows up-to-date online/offline indicators for known servers + any newly-discovered ones
- Every discovered server appears in the scan list; picking one connects for the session (no address is saved, #1129; only its name, as the last rig, ALP-4890, and a Tailscale name on request, §30.3)

**Servers menu UI (always available in WILMA app shell, top-left next to server name):**

```
┌─ Servers ───────────────────────────────────────┐
│                                                  │
│ Active                                           │
│ ✓ joey-north (192.168.1.42:5555)  v0.0.1-ara.6  │
│                                                  │
│ Known                                            │
│ ○ joey-south (offline, last seen 2h ago)        │
│ ○ joey-grab-and-go (offline, last seen 6d ago)  │
│                                                  │
│ Available on this LAN                            │
│ ⊙ ara-pi-test.local (10.0.0.55:5555) v0.0.1-ara.6│
│                                                  │
│ ─────────────────────────────────────────────    │
│ [+ Add server manually]                          │
│ [⚙ Manage servers]                               │
└──────────────────────────────────────────────────┘
```

Status glyph conventions (color + symbol, never color alone: §53.2):
- `✓` (green) — connected
- `○` (gray) — known but currently offline
- `⊙` (blue) — discovered on LAN, not yet saved
- `⚠` (yellow) — known + online but version mismatch with WILMA

**Server switching flow:**

When user clicks a non-active server:

1. **Check current server state.** If a sequence is active on the currently-connected server, show modal:
   ```
   ⚠ A sequence is running on joey-north.

   Switching servers will keep joey-north's sequence
   running (the Pi is autonomous), but you won't see
   notifications from it while connected to joey-south.

   [Cancel]  [Switch + monitor joey-north via notifications]  [Switch now]
   ```
   - **[Cancel]** — no switch
   - **[Switch + monitor]** — switches, but enables a "background watcher" (see below)
   - **[Switch now]** — switches without watcher

2. **If no active sequence,** silent switch: tear down WS, close REST connections, persist last-known state for the leaving server, connect to the new server, run §32.5 hydration (`/api/v1/server/state` snapshot + ws_resume_token replay if available).

3. **Background watcher mode** (when [Switch + monitor]):
   - WILMA opens a *minimal* WS connection to the leaving server (low-traffic — only `notification.critical` and `notification.urgent` events; no frames, no telemetry, no stats)
   - Cross-server notifications surface in a separate "Other rigs" section of the §46 notification feed with the source server prefixed (`[joey-north] Sequence completed: NGC 7000 — 47 frames`)
   - Background watcher auto-closes if WILMA's process is killed or if the user switches WILMA's primary connection a second time (only one background watcher at a time in the initial release)
   - Critical/urgent notifications from the watched server can pop a modal in the active context — the user is reminded which Pi it's from
   - This is the minimum-viable cross-rig awareness for the initial release; full concurrent multi-server is on the `P1`–`P5` issue backlog

**Settings → Servers panel (`[⚙ Manage servers]`):**

Full list with per-server metadata + actions:
- Rename (per-server nickname)
- Forget (removes from saved list; Pi-side state untouched per §30.6)
- Set as default-on-launch (WILMA auto-connects to this server on next launch)
- View last 7 days of connection history (helpful for debugging "did my Pi go offline last night?")

**Per-server WILMA state (what gets keyed by server UUID):**

- `last_seen_server_version` (per §33.7 changelog modal)
- Background-stream subscriptions (notifications + watcher mode)
- User preferences that are server-specific (Settings → Display ordering of equipment tabs, etc.)
- WS resume tokens (per §60.4)
- Bug-report draft state per-server (per §54)

WILMA preferences that are *user-global* (theme, font size, reduce-motion, ⌘K shortcut, suppress-changelog-modal, suppress-tooltips, etc.) live in a separate scope and apply across all servers.

**Conflict cases:**

| Scenario | Behavior |
|---|---|
| joey-north + joey-south both answer the scan after WILMA restarts | Connect to the one whose name matches the last rig used (ALP-4890); show the scan list when neither matches. Never auto-connect to a rig this client hasn't used. |
| Two rigs share a nickname | Treated as two rigs (different `server_uuid`); the list shows the address as discriminator. If the shared name is the last rig's, the first one the scan finds is auto-connected (ALP-4890); *Choose a different rig* reaches the other |
| A rig's hostname/IP changes (DHCP lease moved it) | Nothing to update: the next launch's scan finds it wherever it is (#1129) |
| A rig the user picked by name reports a different UUID than before (Pi was reflashed) — planned, see the superseded note above | Modal: "joey-south reports a new server identity. This usually means the Pi was reflashed. [Use as new] / [Forget old] / [Cancel]". Prevents silent association with a stranger's Pi at a star party |

**Notification scoping:**

- Active server's notifications behave per §46 (in-app feed, severity-driven UX)
- Background-watcher server's notifications go to the "Other rigs" section of the same feed, prefixed with the source server's nickname
- Quiet hours (§46.5) apply globally regardless of source server
- Emergency alarms (§35.5) from a watched server still fire the alarm modal — safety wins over context-switching cost

**Current limitations (documented in docs/DEPLOY.md):**

- One active server + one optional background watcher; no >2-server concurrent monitoring
- No cross-rig stats rollups (§50 Stats are per-server only)
- No cross-rig sequence orchestration ("alternate N frames on north, M frames on south")
- No cross-rig single-emergency-stop button (each server has its own §35.3)

**Concurrent multi-server roadmap** (see the `P1`–`P5` issue backlog):

- Concurrent WebSocket connections, one per server
- Tabbed top-level UI (one tab per server, plus a "Rigs overview" tab)
- Cross-rig stats dashboard with per-rig + aggregated views
- Aggregated notification feed with optional per-rig filtering
- Cross-rig single-emergency-stop affecting all connected rigs simultaneously
- Optional cross-rig sequence orchestration (mosaic split across rigs, alternating targets, etc.)

### 30.8.1 API + WebSocket additions

| Endpoint | Method | Purpose |
|---|---|---|
| `/api/v1/server/info` | GET | Lightweight identity probe — returns `{server_uuid, server_uuid_saved, nickname, version, mDNS_name, started_at}`. Called by the scan (the subnet sweep's identity check) and the first-run handshake |

WebSocket events from background-watcher mode use the same shapes as §46 notification events; WILMA's client-side routing distinguishes them by the connection they arrived on, not by event structure.

### 30.8.2 §61 search registry

- `app.servers.switch` — keywords: `switch server, change pi, multi-pi, multi-rig, observatory, two scopes, multiple servers`
- `app.servers.manage` — keywords: `manage servers, rename pi, server list, choose rig, rescan` (no forget/default: no address is stored, #1129, and a remembered Tailscale name is forgotten on the connect screen, §30.3; the only auto-connect is to the last rig by name, ALP-4890)
- `app.servers.watcher` — keywords: `background watcher, monitor other rig, notifications from other pi, cross-rig notifications`

### 30.8.3 §14 test cases

**§14.1 server integration tests:**
- `server_info_endpoint_returns_uuid_and_nickname`

**§14.2 widget tests:**
- `servers_menu_shows_active_known_and_discovered_servers`
- `switching_server_during_active_sequence_prompts_for_watcher_mode`
- `switching_server_with_no_active_sequence_silently_switches`
- `background_watcher_receives_critical_notifications_only`
- `reflashed_pi_uuid_mismatch_blocks_silent_reconnect`
- `default_server_auto_connects_on_launch`

### 30.8.4 Cross-references

- §27 — single-client policy (per-server; complementary to §30.8 single-active-server-per-WILMA)
- §30.6 — server connection management: session-only, scan every launch (#1129); §30.8 extends with switching UX + discovery + watcher mode
- §32.4 + §32.5 — mDNS discovery + state hydration on connect
- §35.5 — emergency alarms from watched servers still fire
- §46 — notification feed (background-watcher notifications are a section within the same feed)
- the `P1`–`P5` issue backlog — concurrent multi-server entry
- §67 — security model (no auth between WILMA and any Pi in the initial release; switching adds no new attack surface)

---

## 31. Time + location sync (WILMA waterfall)

ARA Core needs accurate UTC time and lat/long/altitude for: sidereal time, alt/az transforms, dawn/dusk schedules, plate-solve search, sequence triggers. A Pi without internet doesn't keep time (no RTC by default). WILMA helps via a waterfall of sync sources.

### 31.1 Flow

After profile selection on WILMA:

```
GET /api/v1/server/time-sync  → server reports sync state
     │
     ├─ synced & fresh (< 1h ago, trust ≥ medium) → proceed
     │
     └─ unsynced or stale → walk the waterfall:

         1. USB GPS dongle on the WILMA computer ("GPS on this computer")?
                                          client reads NMEA, pushes receiver UTC + fix
                                          POST /api/v1/server/time-sync (gps-client, high)
              │ no
              ↓
         2. WILMA has internet?           push device clock + location
                                          POST /api/v1/server/time-sync
              (modern phones/laptops on Wi-Fi or cellular are NTP-synced)
              │ no
              ↓
         3. WILMA is mobile (iOS/Android)? push device clock + GPS (Flutter geolocator)
              │ no
              ↓
         4. Prompt: "Turn on GPS on this computer with a USB GPS dongle, or push this device's clock"
              │ user skips
              ↓
         5. Manual entry modal: UTC date/time + lat/long/altitude

Where the receiver goes is decided in ADR 0008. A user who wants the Pi's clock
disciplined with no client attached runs gpsd/chrony themselves (§31.4.1).
```

### 31.2 Trust levels

| Source | Trust |
|---|---|
| USB GPS dongle on the WILMA computer (`gps-client`) | high |
| Pi clock kept right by systemd-timesyncd (internet) or the user's own gpsd/chrony | not a source: the daemon never inspects OS clock discipline and reports `none` until a client pushes (the `ntp` value in the DTO comment is reserved, nothing emits it) |
| WILMA on Wi-Fi or cellular with internet (NTP-synced device clock) | medium |
| Mobile GPS (no internet, device geo-fix only) | medium |
| Manual entry | low |

Trust is stored alongside the sync. Soft warnings fire when:
- Trust = `low` and the sequence about to run uses schedule-based instructions (`Wait until dusk`, etc.)
- Drift > 30s detected during a session

### 31.3 Endpoints

```
GET /api/v1/server/time-sync
Response:
{
  "synced": true,
  "source": "ntp|gps-external|client|manual|none",
  "trust": "high|medium|low|none",
  "current_time_utc": "2026-05-19T03:14:15.123Z",
  "system_time_offset_seconds": 0.0,
  "location": { "lat": 30.27, "lng": -97.74, "alt": 165.0 },
  "internet_available_on_pi": false
}

POST /api/v1/server/time-sync
{
  "source": "client|gps-client|gps-mobile|manual",
  "time_utc": "2026-05-19T03:14:15.123Z",
  "location": { "lat": 30.27, "lng": -97.74, "alt": 165.0 },
  "trust": "medium"
}
Response: {
  "before": { "time_utc": "...", "offset_seconds": -42.5 },
  "after":  { "time_utc": "...", "offset_seconds": 0.0 },
  "location_updated": true
}
```

### 31.4 Implementation notes

- Server sets the system clock via a CAP_SYS_TIME-granted helper. docs/DEPLOY.md adds `sudo setcap cap_sys_time+ep /opt/openastroara/OpenAstroAra.Server` post-install.
- USB GPS: the WILMA client reads the dongle (NMEA `$GPRMC` / `$GPGGA`) and relays the fix as `gps-client` (ADR 0008).
- WILMA mobile GPS: `geolocator` Flutter plugin, permission-prompts on first use. Cached for the session. **Status (2026-10-19):** the server accepts and ranks `gps-mobile` (medium), but no client sends it yet: the mobile client pushes its device clock as `client` and the dongle path (`gps-client`, high, #1095) is the only GPS source wired through. Whether the phone's own fix should be pushed as `gps-mobile` is undecided (#1152).
- All astronomy computations use **UTC internally**; client displays in user's local TZ.
- Time-sync state is cached per-session; doesn't re-prompt unless the Pi reboots or > 12 hours pass.

### 31.4.1 Background NTP daemon — ARA does nothing

ARA Core does NOT install, configure, or rely on a local NTP daemon (chrony, ntpd, systemd-timesyncd). The §31 waterfall is sufficient on its own: WILMA pushes time at session start and keeps relaying its dongle's fix while open; user can manually re-prime if needed.

systemd-timesyncd ships enabled by default on Trixie and will keep the clock within a second of pool.ntp.org *when the Pi has internet* — ARA neither depends on it nor disables it. If the user has installed chrony or another daemon for their own reasons (observatory automation, multi-Pi sync, gpsd shared-memory ref-clock), ARA's waterfall happily coexists; WILMA push just becomes one more opportunistic time source on top.

**What the user must know** (docs/DEPLOY.md addition):

> ARA's server gets its clock from (in priority order):
> 1. A USB GPS dongle plugged into the computer running the client (Settings → Site → GPS on this computer) — the receiver's own UTC and position, relayed while the app is open
> 2. WILMA pushing its clock on every connect (handles ~95% of typical sessions)
> 3. Whatever Debian's default NTP setup (systemd-timesyncd) maintains in the background when the Pi has internet
>
> Never plug the dongle into the Pi: Ara does not read it there, and the port is better spent on equipment. For long unattended sessions with no client attached (mosaic projects spanning days; remote observatory), run gpsd + chrony on the Pi yourself. Without any of these, expect FITS DATE-OBS timestamps to drift by ~1 s/hour if WILMA disconnects mid-session and the Pi has no internet.

**Why not bundle chrony or override timesyncd:**
- 95% of users image at home with internet → systemd-timesyncd default is fine
- Remote-observatory users typically already have GPS or PTP setups they prefer
- Bundling chrony would replace systemd-timesyncd (user trust + diagnostic familiarity cost)
- gpsd shared-memory ref-clock setup is a power-user workflow — wiki + docs/DEPLOY.md document the path without ARA forcing the setup
- ARA stays out of the OS-level time-sync stack; respects what the user (or distribution) chose

**Future reconsideration:** if remote-observatory users (the future §67.4 remote-access mode) report systematic clock-drift issues, revisit. Possible path: ARA optionally installs + configures chrony with gpsd ref-clock when the user opts into "observatory mode" during the wizard.

### 31.5 DST + timezone policy (explicit)

The Pi side is timezone-free; the client side handles DST automatically. Detailed policy:

| Surface | Timezone behavior |
|---|---|
| Server internal timestamps + SQLite writes + log timestamps | **UTC** always |
| FITS header `DATE-OBS` | UTC (ISO 8601 with `Z` suffix per FITS standard) |
| Filename template `$$DATE$$` / `$$DATETIME$$` | **UTC** (so file ordering is monotonic across DST transitions; users analyzing data across nights see consistent UTC timestamps) |
| Filename template `$$DATEMINUS12$$` | UTC minus 12h, then date — already TZ-correct for night-observation use (groups frames captured on either side of midnight UTC into the same observing-night folder for any longitude) |
| Astronomical twilight calculation | UTC + site lat/lng; **timezone-independent by construction** — dawn / dusk / astronomical-twilight times are computed from solar geometry, not from clock TZ |
| USB GPS time-sync (dongle on the client) | UTC (`$GPRMC` / `$GPGGA` sentences carry UTC by spec) |
| Manual time entry on WILMA | Client UI accepts local time, converts to UTC before sending |
| Client display (timestamps, schedules, "next exposure in") | **Local TZ** via Flutter `intl` package — handles DST transitions automatically |
| Pi system clock during DST transition | Not affected (Pi runs in UTC; OS-level DST is irrelevant) |

**Edge cases:**
- DST "spring forward" or "fall back" during an active sequence: server unaffected (UTC); client briefly displays the same local-time hour twice (fall back) or skips an hour (spring forward) — purely cosmetic, no sequence impact.
- User travels mid-session (laptop crosses TZ): WILMA picks up the new local TZ on relaunch; running session continues unaffected since all server math is UTC.
- Pi without RTC + no NTP + no GPS: per §31's existing waterfall, server enters `no_time_sync` mode and refuses time-dependent operations (twilight-based sequences, etc.) until a time source arrives.

No additional configuration is exposed to the user — DST + TZ are handled automatically.

---

## 32. Network resilience (WILMA ↔ Pi)

WILMA loses Wi-Fi mid-session. WebSocket dies. The sequence keeps running on the Pi regardless — disconnect ≠ pause. WILMA's job is to detect, communicate, and recover.

### 32.1 Disconnect detection

- WebSocket close event OR no pong within 60s (per §27.2)
- Client first attempts **silent reconnect for 5 seconds** (handles transient drops)
- After 5s of failed silent attempts, show the disconnect modal

### 32.2 Disconnect modal

> **Superseded (#1559, #2245).** There is no modal and no [Verify Network] flow (§32.3). While the link is
> down, both looks show the Connect to your rig card (DESIGN.md "No rig connected").

```
┌──────────────────────────────────────────┐
│  ⚠ Disconnected from Ara Core            │
│                                          │
│  Your device lost connection. Check that │
│  you're still on the Ara Core Wi-Fi      │
│  network.                                │
│                                          │
│  [ Verify Network ]    [ Try Again ]     │
└──────────────────────────────────────────┘
```

### 32.3 [Verify Network] flow

1. Spinner: *"Searching for Ara Core..."*
2. Client runs mDNS scan for `_openastroara._tcp.local` + direct probe of last-known server IP/hostname (parallel)
3. Outcomes:
   - **Found + reachable** → *"Found Ara Core. Reconnecting..."* → re-open WebSocket → fetch server state snapshot → rehydrate UI → dismiss modal
   - **Not found** → *"Ara Core not found on this network. Make sure you're connected to the 'Ara Core' Wi-Fi network, then try again."* with [Verify Again]
   - **Found but unreachable** (mDNS resolves; ping/TCP fails) → *"Ara Core is on the network but not responding — it may have crashed or rebooted. Wait a moment and try again."*

### 32.4 During disconnect (no modal yet, 5s silent retry)

- Status bar shows a yellow indicator: *"Reconnecting..."*
- All mutating actions disabled
- Read-only views show last-known state (cached from prior WebSocket events)

### 32.5 Reconnect behavior

- Server is source of truth — client fetches `GET /api/v1/server/state` snapshot on reconnect and rehydrates UI
- Client-side in-flight mutations that didn't receive an HTTP response are **dropped** (today) rather than retried — avoids double-execution risk
- Sequence keeps running on the Pi throughout — disconnect doesn't pause

### 32.6 Pi Wi-Fi mode (operational, not in scope for ARA Core .deb)

The Pi runs in one of two Wi-Fi modes, **configured outside ARA Core** per the [OpenAstro wiki](https://wiki.openastro.org):

- **AP mode (default for portable field use)** — Pi runs `hostapd`, creates network "Ara Core" (or whatever SSID user picks), WILMA devices connect to that
- **Client mode (indoor / observatory)** — Pi joins user's home Wi-Fi, accessible from any device on that network

Either way, the modal copy "Ara Core Wi-Fi network" works — it means whichever network the Pi is reachable on. ARA Core's .deb does **not** touch hostapd or Wi-Fi config — networking is user-managed per the wiki.

### 32.7 Network stack reliability advisory

Disconnect handling (§32.1–§32.5) is what WILMA does *after* the link breaks. This subsection is the **pre-failure** advisory — hardware + OS-level guidance that docs/DEPLOY.md publishes so users avoid the failure modes in the first place.

**Ethernet vs Wi-Fi for nightlong sessions:**

| Link | Recommendation | Why |
|---|---|---|
| **Gigabit Ethernet (Pi ↔ router)** | **Strongly preferred** for any unattended session | Stable latency, no PHY-level power-save, no roaming events, no random AP firmware reboots, no neighbor congestion. Cheapest way to make §32 disconnect modals essentially never fire. |
| **5 GHz Wi-Fi (Pi joined to home AP)** | Acceptable for indoor observatory if Ethernet impractical | Tune Wi-Fi power-save off (`iw dev wlan0 set power_save off` at boot via systemd unit; docs/DEPLOY.md provides the snippet). Pin the channel away from neighbors. |
| **2.4 GHz Wi-Fi (Pi joined to home AP)** | Last resort | Range OK, but congestion + Bluetooth + microwave + neighbor APs cause drops. Power-save off + channel-pin same as above. Expect more §32 modal fires. |
| **Pi AP mode (§32.6)** with WILMA on phone/laptop | Standard for field rigs | Best when there's no other network. Phone Wi-Fi power-save can drop the connection even with the Pi rock-solid — phone-side §32 reconnect is what saves it. |
| **USB tethering** (phone-to-Pi) | Untested | May work; ARA doesn't test against it; community-supported. |
| **Cellular hotspot upstream** | Not a thing for the initial release | LAN-only architecture per §67; cellular for remote-internet imaging is on the `P1`–`P5` issue backlog. |

**Wi-Fi power-save on the Pi side** (the dominant cause of "WS heartbeat missed" on Wi-Fi):

The Pi's onboard Wi-Fi chipset enters power-save by default; this delays packets up to 100 ms while waking the radio. The §60.9 WS heartbeat is 30 s with a 60 s pong timeout, so power-save alone doesn't drop the connection — but combined with AP firmware quirks or marginal RSSI it tips over. docs/DEPLOY.md ships the disable snippet:

```bash
# /etc/systemd/system/wifi-no-powersave.service
[Unit]
Description=Disable Wi-Fi power saving
After=network.target

[Service]
Type=oneshot
ExecStart=/usr/sbin/iw dev wlan0 set power_save off
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
```

This is **opt-in via docs/DEPLOY.md**, not auto-installed by ARA Core's .deb (§13.3 keeps networking out of scope). Server logs a one-time `WIFI_POWERSAVE_ON` info entry at startup if it detects power-save active and the Pi is on Wi-Fi — so users see the advisory in the journal even if they skipped docs/DEPLOY.md.

**Pi-side wake-on-LAN:**

Pi 4 / Pi 5 hardware **does not** support WoL on the onboard Ethernet (the Broadcom NICs lack the WoL magic-packet listener in firmware). Users who want "wake the Pi over the network" need either:
- An external smart plug / network-attached PDU (recommended; per §57.7 hardware kill switch advisory pairs well)
- A USB Ethernet adapter that supports WoL (some Realtek-based ones do; user's responsibility to verify)

ARA does NOT advertise WoL support. A future release may add a Settings → System → "remote wake" UI surface IF the project picks up an external-wake-device integration; deferred to community signal.

**DHCP behavior:**

Since #1129 the client stores no address (a Tailscale name on request, §30.3, does not depend on the LAN): every launch scans (mDNS plus the subnet sweep; on iOS the Bonjour browse via NWBrowser, then the subnet sweep if it finds nothing), so a new DHCP lease (router reboot, lease expiration, manual ifdown/up) needs no client-side mitigation. For SSH and other by-hand access docs/DEPLOY.md still suggests:

1. **DHCP reservation by MAC** on the home router — the Pi keeps the same IP across reboots
2. **mDNS hostname `araserver.local`** — `avahi-daemon` ships with Trixie; ARA Core publishes `_openastroara._tcp.local` per §30.7.1 + §32.3

If both fail (LAN with no mDNS support — some enterprise networks block multicast), the user re-runs §30.7.1 auto-detect to find the Pi.

**Per-WILMA-OS firewall config:**

Outbound HTTP/WS from WILMA to the Pi is normally allowed by default firewalls, but some configurations block first-launch outbound connections to local-network targets:

| OS | Default behavior | If blocked |
|---|---|---|
| **macOS** | Application Firewall prompts on first connect attempt | User clicks "Allow" — no manual config needed |
| **Windows** | Windows Defender Firewall prompts on first connect attempt | User clicks "Allow access" for "Private networks" (NOT public) |
| **Linux (ufw/firewalld)** | Outbound usually unrestricted | If `ufw status` shows outgoing restricted: `sudo ufw allow out to <pi-ip> port 5555` |

WILMA does NOT request "make me reachable from the LAN" firewall changes — it's strictly the client side of the connection. (Server-side firewall on the Pi: §67 trusted-LAN posture says no inbound restriction by default; docs/DEPLOY.md notes how to add `ufw allow 5555/tcp` if user enabled ufw.)

**Network MTU + path-MTU-discovery quirks:**

LAN imaging is uniformly 1500-byte MTU; ARA assumes this. If a VPN / WireGuard interposes (future remote-access mode), MTU drops to ~1420 and PMTU-D needs to work cleanly. Out of scope for the initial release — flagged here so a future remote-access design picks it up.

**The "midnight modem reboot" problem:**

Consumer routers reboot for firmware updates at vendor-chosen times (often 02:00–04:00 local). Mid-session reboots are a real failure mode that no Pi-side change can prevent. Mitigations docs/DEPLOY.md recommends:

- Schedule router firmware updates during the day if the router admin UI allows it
- Use a separate Pi-only switch on a UPS so router reboots don't take the Pi-WILMA path down (only the Pi-WAN path)
- Run WILMA on the same physical LAN as the Pi rather than hopping through Wi-Fi → router → Pi — keeps the disconnect surface smaller

These aren't ARA bugs; they're network reality. §32.5 reconnect-on-recovery handles them gracefully because §28 keeps the sequence running on the Pi regardless.

**§14 test cases (added):**

- `wifi_powersave_detected_at_startup_logs_advisory` — boot Pi with Wi-Fi power-save on → assert `WIFI_POWERSAVE_ON` info entry in journal
- `mdns_fallback_resolves_when_dhcp_ip_changes` — change Pi's IP via DHCP → WILMA's cached IP fails → mDNS discovery finds the new IP → reconnect succeeds
- `disconnect_60s_then_reconnect_resumes_session` — sever the link for 60 s mid-sequence → assert sequence kept running on Pi + WILMA reconnects + state snapshot rehydrates correctly

**§61 search registry entries:**

- `network.troubleshoot_wifi_drops` — keywords: `wifi disconnects, wifi unstable, drops connection, power save, wifi power, wireless drops`
- `network.troubleshoot_ip_changed` — keywords: `lost server, IP changed, can't find server, DHCP, server moved, mDNS, hostname`
- `network.troubleshoot_router_reboot` — keywords: `router rebooted, lost network, modem restart, midnight disconnect, scheduled reboot`
- `network.wake_on_lan_not_supported` — keywords: `wake on lan, WoL, remote wake, turn on pi remotely, magic packet, network wake`

**Cross-references:**

- §13.1 — Pi hardware support (Ethernet vs Wi-Fi chipset behavior baseline)
- §13.2 — USB hub advisory (related hardware-reliability theme)
- §30.3 / §30.6 — scan every launch, no stored address (#1129)
- §30.7.1 — Alpaca + ARA mDNS discovery (the fallback path)
- §32.1–§32.5 — disconnect/reconnect handling (this section is the pre-failure advisory)
- §32.6 — Pi Wi-Fi mode (AP vs client; this section adds power-save + DHCP guidance)
- §57.7 — hardware kill switch (the network-wake adjacent concern)
- §60.9 — WS heartbeat protocol (30 s heartbeat, 60 s pong timeout)
- §67 — trusted-LAN security posture (no inbound restriction by default)

---

## 33. Version compatibility + WILMA-pushed updates (ASIAir model)

Update mechanism for ARA Core that doesn't require internet on the Pi. The WILMA app embeds the server binary as an asset and pushes it to the Pi over the local network. Field-friendly.

### 33.1 Embedded binary

- WILMA app bundles `linux-arm64` self-contained .NET 10 publish of `OpenAstroAra.Server`
- Trimmed + Native AOT to ~30-50 MB
- Stored at `assets/server/openastroara-server-linux-arm64.tar.gz`
- App build pipeline embeds this from CI before each release

### 33.2 Version check on every connection

Client embeds its own version (`OpenAstroAra.Client.AppInfo.version`). After WebSocket handshake:

```
GET /api/v1/server/info → { server_version: "0.0.1", api_version: "v1", protocol_minor: 3 }
```

Compare:

| Client vs Server | Action |
|---|---|
| Equal | Proceed normally |
| **Client newer** (semver) | Modal: *"Ara Core (v0.0.1) needs to update to match your app (v0.0.2). Update now?"* → [Update Ara Core] / [Cancel] |
| **Client older** | Modal: *"Your app (v0.0.1) is older than Ara Core (v0.0.2). Update via App Store / GitHub Releases — features may misbehave until you do."* → [Continue Anyway] / [Cancel] |
| API major mismatch | Hard block: *"This app cannot talk to Ara Core v1.0.0. Update your app to continue."* |

### 33.2.1 Compatibility matrix + graceful degradation

**Superseded (#2093):** the shipped rule is simpler. The app shows a warning when the daemon comes from a different X.Y release line (`lib/version/ara_version.dart` `mismatchedVersions`, `docs/RELEASES.md` "The app and the daemon must match"). The bands below were never built and are kept as history.

The §33.2 table is the headline UX; this subsection is the full decision matrix when WILMA and server versions don't match exactly. The two main signals the server exposes:

1. **`GET /api/v1/server/info`** → `{server_version, api_version, protocol_minor}` (per §33.2)
2. **`GET /api/v1/server/state`** → includes `api_versions: ["v1"]` per §60.8.1 (the array advertises every API major the server still serves, since v1 is forever-additive and v2 may coexist during deprecation cycles)

WILMA combines both at connect time to decide whether each feature surface is available, gracefully degraded, or hard-blocked.

**Three-band semver compatibility** (assuming both client and server are on the same API major — i.e., either both v1 or both v2 once v2 ships; mismatched majors fall through to the hard-block row of §33.2):

| Band | Definition | Banner UX | Feature behavior |
|---|---|---|---|
| **Match** | `client.server_version == server.version` (exact match including pre-release `-ara.N` suffix) | None | Full functionality. No degradation. |
| **Server-ahead** (WILMA older than server) | `server.version > client.server_version` AND same API major | One-time per-version "What's new" modal (§33.7) + persistent yellow chip "Server v0.0.2 — update WILMA?" in top bar | WILMA uses only the endpoints + WS event types it was built knowing. New endpoints + new WS events the server emits get safely ignored (WILMA's WS event router has a `default: log_and_drop` arm per §60.9). Settings the new server has but WILMA's settings registry doesn't know about: silently skipped by §61 search; the server retains them but WILMA can't edit them through search. User reads release notes to know what's new. |
| **WILMA-ahead** (server older than WILMA) | `client.server_version > server.version` AND same API major | Modal per §33.2 offering [Update Ara Core] from the embedded binary (§33.1 → §33.3). User can [Cancel] and continue at reduced functionality. | If user cancels: WILMA's per-feature graceful-degradation table (below) governs which screens hide UI vs show with a "requires server v0.0.2+" disabled indicator. |

The **server-ahead** path is the normal case — apt upgrades land on Pis between WILMA releases. WILMA must continue to work; the only requirement is that the v1 contract is forever-additive (codified in §60.8.1).

The **WILMA-ahead** path is the cross-version intersection of §75 (manual WILMA updates from GitHub Releases) + §34 (server APT updates that lag if user is on no-network Pi) + §33.3 (the resolve-by-push mechanism that bridges the gap).

**Per-feature graceful-degradation table** (governs the WILMA-ahead case when the user defers the embedded-binary push):

| Feature surface | If server doesn't support | Treatment |
|---|---|---|
| Core equipment connect / sequence run / capture / preview (§30, §38, §40) | Required forever (every server has this) | Never degraded; if these fail the connection is hard-blocked per the API-major-mismatch row of §33.2 |
| §50 Stats view (per-version `/api/v1/stats/*` shapes) | Older server returns subset shape (no `composite_quality_score` field, etc.) | WILMA renders charts conditionally on field presence; missing fields collapse to "—" with no error |
| §51 diagnostics (new sub-events added in 0.0.2+) | Older server emits only the base 6 sub-event types | WILMA's §51 panel filters out the missing severities client-side; never renders an empty slot expecting more |
| §59 Smart Focus (new telescope-type heuristics may add fields per §59.4) | Older server uses old defaults | WILMA shows the older defaults in the picker; "(requires server v0.0.3+)" suffix on telescope types the older server doesn't recognize |
| §45 polar align (new tuning fields per §45.6) | Older server ignores the new fields | WILMA detects via `OPTIONS /api/v1/polaralign` introspection (returns 404 if endpoint absent in pre-v0.0.2 servers) and hides the corresponding UI inputs |
| §46 notifications (new event types added each release) | Older server doesn't emit them | Forward-compat fine (server emits subset); reverse-compat fine (WILMA's WS event router logs-and-drops unknown event types per §60.9) |
| §65 stretch palette (new variants per release) | Older server lacks new variants | Picker shows variants the server reports via `GET /api/v1/preview/stretches`; unrecognized variants WILMA was built knowing render as "(unsupported on this server version)" disabled options |
| §70 share imports targeting a newer schema | Older server rejects with 422 `code: schema_version_unsupported` | WILMA surfaces the rejection with explicit "this share file was made with v0.0.3 — update server to import" copy |
| §28.14 migration status (`/api/v1/server/migrations/*`) | Older server may return 404 on these endpoints | WILMA's Settings → Storage → Database panel detects 404 and shows "Migration history unavailable on this server version" |

**Introspection over guessing**: WILMA never branches on `server_version` directly to decide whether to call an endpoint. Instead, it calls and handles 404 + the §73 RFC 7807 error envelope. Reasons:
- Forward-compat: a backport could land a feature in an older server line
- Plugins (ROADMAP): plugins extend the endpoint surface; version number alone doesn't reflect what's actually present
- Testing: the 404 path needs coverage anyway, so making it the normal control flow eliminates a parallel "version-string-comparison" code path

**Per-API-version negotiation** (deferred to v2 — informational here): once v2 ships per §60.8.1's coexistence policy, WILMA picks the highest API version present in `state.api_versions` it was built to consume and uses that prefix (`/api/v2/...`) for the session. Endpoints not yet rev'd to v2 fall through to v1 paths. The compatibility matrix above continues to apply within each API major.

**Resolution flow** (what the user actually does):

```
WILMA connects → compatibility analyzer runs

  match? ────────────────────────────────────► full UI, no banners
     no
     │
  WILMA-ahead AND same API major? ────────────► §33.2 modal: [Update Ara Core] (preferred)
     │                                                ├─ user accepts → §33.3 push flow
     │                                                └─ user defers  → reduced UI per graceful-degradation table
     │
  server-ahead AND same API major? ───────────► soft yellow banner; full functional UI;
     │                                              §33.7 changelog modal fires once
     │
  API major mismatch? ────────────────────────► §33.2 hard-block modal; no session opens
```

**§14 test cases (added):**

- `wilma_older_server_newer_renders_unknown_ws_events_as_noop` — server emits a fictional `ws.event.future_type`; WILMA logs and drops without crash
- `wilma_newer_server_older_404s_handled_per_feature` — call each WILMA-only endpoint against an older fixture server; assert §73 RFC 7807 response + correct per-feature UX
- `api_major_mismatch_blocks_session` — server reports `api_version: "v2"`, WILMA built for v1 only → assert connect attempt produces the hard-block modal + WS not opened
- `embedded_binary_push_resolves_wilma_ahead_band` — start session with WILMA-newer modal showing → user accepts push → assert §33.3 flow completes → reconnect lands in the Match band

**§61 search registry entries:**

- `server.version_mismatch_help` — keywords: `version mismatch, server outdated, update server, compatibility, wilma newer, server newer, embedded binary push`
- `server.api_versions_supported` — keywords: `api version, what api, v1 v2, compatibility, supported versions`

**Cross-references:**

- §33.1 — embedded binary (the mechanism the WILMA-ahead band resolves through)
- §33.2 — version check + four-row table (this section expands on)
- §33.3 — update push flow (executed when user accepts the WILMA-ahead modal)
- §33.7 — release-notes modal (fires in the server-ahead band after upgrade)
- §60.8.1 — API versioning policy (v1 forever-additive; this matrix only matters within an API major)
- §60.9 — WebSocket protocol (default-drop for unknown event types)
- §68 — AlpacaBridge contract (same three-band compatibility pattern applied to ARA Core ↔ AlpacaBridge)
- §73 — exception handling (RFC 7807 error shape WILMA consumes when detecting missing features)
- §75 — client distribution (where users get newer WILMA from, creating the WILMA-ahead band)

### 33.3 Update push flow

> **Built 2026-10-01 (#1122).** The original sketch (tarball + sudo'd `update.sh` +
> `dpkg-divert`) could not work: the daemon's unit runs with `NoNewPrivileges=true`, under
> which sudo refuses to run, and swapping files under a dpkg-owned tree fights the package
> manager. What shipped pushes the **`.deb` itself** and escalates the same way the §29.1.4
> storage helper does.

```
[Update Ara Core] clicked (client holds an openastroara-server_<ver>_arm64.deb it downloaded earlier)
     ↓
POST /api/v1/server/update            raw body, Content-Type application/vnd.debian.binary-package
   optional X-Update-Sha256           checked against the received bytes (catches a truncated upload)
     ↓
Daemon (unprivileged):
  0. Refuse unless the owner switched it on — 403 pushed_updates_off (OPENASTROARA_PUSHED_UPDATE=1 in
     /etc/openastroara/server.env; off by default since 2026-12-24)
  1. Refuse unless openastroara-update@.service exists (packaged install) — 409 not_packaged
  2. Stream to /var/lib/openastroara/updates/<id>.deb, 256 MiB cap (413)
  3. dpkg-deb -f: Package must be openastroara-server, Architecture must match dpkg --print-architecture
  4. dpkg --compare-versions <new> gt <installed> — 422 not_newer otherwise
  5. 202 { id, version, installed_version, size_bytes }
     ↓
POST /api/v1/server/update/{id}/apply   (409 update_in_progress while another apply runs)
  - writes /run/openastroara/update/<id>.request (staged path, daemon port, drain seconds); the wrapper keeps
    it until <id>.result is in place, so GET reads "pending" the whole time
  - systemctl start --no-block openastroara-update@<id>.service   (polkit: 50-openastroara-update.rules)
  - only once systemd accepted: emits server.restart_imminent { reason: "update", update_id, version, in_seconds: 5 }
  - 202 { status: "pending" }
     ↓
openastroara-update@<id> (root oneshot → update-request.sh → apply-update.sh):
  - checks the staged path (directly under the stage dir, regular file, not a symlink), copies
    it into /var/lib/openastroara-rollback (root 0700, outside the daemon's tree), and
    re-validates package, architecture and version on that copy
  - keeps the running version there as <old>.deb (first push on an apt install falls back
    to /var/cache/apt/archives)
  - waits the announced drain time (5 s, passed on the request), dpkg -i (prerm stops and
    postinst starts the daemon); restarts it only if postinst left it stopped
  - polls http://127.0.0.1:<port>/healthz for 90 s
     ↓
   healthy                                   dpkg fails, or /healthz silent
     ↓                                              ↓
status=applied                               dpkg -i rollback/<old>.deb; restart
                                             status=rolled_back (or failed if no rollback copy)
     ↓
GET /api/v1/server/update/{id} on the restarted daemon reads <id>.result:
{ status: applied | rolled_back | failed | pending, from_version, to_version, rollback_available, output }
```

**Off by default (2026-12-24).** The route installs whatever package it is given, as root, for anyone on the
LAN, and no client was ever built for it. Both POST calls answer 403 `pushed_updates_off` until the owner
sets `OPENASTROARA_PUSHED_UPDATE=1` on the box; reading an outcome with GET always works. Installing with
`apt` or `dpkg` over ssh does not use the route.

### 33.4 Trust & integrity (current)

- No auth on the endpoint per §67 (trusted-LAN posture); same as every other ARA endpoint
- **SHA-256 match when the client declares one** (`X-Update-Sha256`). As built (#1122) this is a transfer-integrity check, not an authenticity gate: the uploader declares the hash, so it proves the bytes arrived intact, nothing more. Authenticity is the §33.6 Ed25519 signature work (#1167); until then the trust model is the §67 trusted LAN plus the explicit user click. In plain words: with the route switched on, **anyone who can reach the daemon on the LAN can install a package that runs as root**. That is why it is off by default (§33.3). Whoever switches it on keeps the rig off untrusted networks until #1167 lands
- WILMA's UX requires the user to click [Update Ara Core] — opportunistic API access can't trigger an update silently
- **Future addition (with remote-access mode)**: Ed25519 signature verification with Open Astro's pinned public key (so the user can't push a tampered binary to their own Pi by accident or malice; provides strong integrity even on hostile networks once remote-access mode ships)

### 33.5 Coexistence with APT updates (per §34)

`update.sh` runs `dpkg-divert --add /opt/openastroara/OpenAstroAra.Server` so APT knows the binary is locally-overridden. On subsequent `apt upgrade`, the new APT version stages as a `.dpkg-new` file but does not replace the WILMA-pushed binary. User can manually clear the divert (`dpkg-divert --remove`) to return to APT-managed state.

### 33.6 Future update scope (noted, not implemented yet)

Same push-from-WILMA mechanism extended to:
- **AlpacaBridge** — bundled binary, `/opt/alpaca-bridge/`, restart via systemd
- **openastro-phd2** — same pattern, `/opt/openastro-phd2/`
- Endpoints: `POST /api/v1/server/components/{name}/update`
- Server detects component versions via the component's own status API where one exists (PHD2 `get_app_state` JSON-RPC). AlpacaBridge serves no `/version` endpoint (§68.1, 2026-07-09), so when this section ships its version must come from the installed package (the way `ServerUpdateService` reads the daemon's own with `dpkg-query`), never from a probe

### 33.7 "What's new" — in-app changelog viewer

After any server version change (WILMA push per §33.3, apt upgrade per §34.7, or fresh install), WILMA surfaces a one-time modal showing release notes for the new version. Single discoverability surface for: new features the user might want to enable, breaking changes that affect existing workflows, safety-relevant fixes that change autonomous behavior, and the "where did X go?" questions that follow renames.

**Bundled CHANGELOG.md (Keep-a-Changelog format):**

ARA Core's repository root holds `CHANGELOG.md`. The .deb installs it at `/opt/openastroara/CHANGELOG.md` (read-only, owned by `root:openastroara`). Format follows [keepachangelog.com 1.1.0](https://keepachangelog.com/) — section headers per version, type subsections (Added / Changed / Deprecated / Removed / Fixed / Security).

Example structure:

```markdown
# Changelog

## [0.0.1-ara.6] - 2026-06-01

### Added
- Smart Focus collimation detection (§59.4)
- Health check endpoints `/healthz` and `/readyz` (§60.8)

### Fixed
- PHD2 reconnect after USB hub sleep (§63.3)
- Mosaic RA-wrap math for panels crossing 0h (§47.3)

### Security
- Bug-report bundles now strip §70 share-sensitive fields (§54.3)

<details>
<summary><strong>[0.0.1-ara.5] - 2026-05-25</strong></summary>

### Added
- Initial release of OpenAstroAra

</details>
...
```

Only the newest release is expanded; `--release` folds each older one into a `<details>` block, so the release-notes parser reads both forms.

Entry-writing discipline: every PR that ships a user-visible change adds a `changelog.d/<branch-slug>.md` fragment with `### <Type>` subsections (`changelog.d/README.md`, #1812). The release tag-cut process (Phase 15 + future releases) runs `scripts/changelog-fragments.py --release <version> --date <date>`, which writes `## [<version>] - <date>` from the fragments and deletes them.

**Server-side endpoint** (already declared in §34.7):

`GET /api/v1/server/release-notes?version=<X.Y.Z>` — parses `/opt/openastroara/CHANGELOG.md`, extracts the section matching `<X.Y.Z>`, returns Markdown:

```json
{
  "version": "0.0.1-ara.6",
  "date": "2026-06-01",
  "markdown": "### Added\n- Smart Focus collimation detection (§59.4)\n...",
  "is_current": true
}
```

Optional query: `?since=<X.Y.Z>` returns all entries between `<since>` (exclusive) and current (inclusive), useful when the user skipped versions:

```json
{
  "current_version": "0.0.1-ara.6",
  "since_version": "0.0.1-ara.3",
  "versions": [
    { "version": "0.0.1-ara.6", "date": "...", "markdown": "..." },
    { "version": "0.0.1-ara.5", "date": "...", "markdown": "..." },
    { "version": "0.0.1-ara.4", "date": "...", "markdown": "..." }
  ]
}
```

404 with `code: "unknown_version"` if the version isn't in CHANGELOG.md (typically means manual install of an unofficial build).

**WILMA-side state + trigger:**

WILMA persists `last_seen_server_version` in `flutter_secure_storage`, keyed per-server (server UUID from `/api/v1/server/state`). On every connect:

1. Fetch current server version from `/api/v1/server/state.version`
2. Read `last_seen_server_version` for this server UUID
3. If `current > last_seen` (semver compare): fetch `/api/v1/server/release-notes?since=<last_seen>`
4. Render the modal (see below)
5. On user dismiss (close, confirm, "don't show again"): write `last_seen_server_version = current`
6. If `current == last_seen`: no modal
7. If `current < last_seen` (downgrade): no modal (rare — docs/DEPLOY.md / DB schema concerns dominate)
8. If `last_seen` is unset (fresh WILMA / first connect to this server): no modal; silently set `last_seen = current` (don't dump the full history on first connect — would be overwhelming)

**Modal layout (Flutter):**

```
┌─────────────────────────────────────────────────────────┐
│ ✨ What's new in 0.0.1-ara.6                       [✕]  │
├─────────────────────────────────────────────────────────┤
│ Released June 1, 2026 — 7 days ago                      │
│                                                         │
│ ── Added ──────────────────────────────────────────     │
│ • Smart Focus collimation detection (§59.4)            │
│   → Settings → Equipment → Focuser → Collimation       │
│                                                         │
│ • Health check endpoints /healthz and /readyz (§60.8)  │
│                                                         │
│ ── Fixed ──────────────────────────────────────────     │
│ • PHD2 reconnect after USB hub sleep                    │
│                                                         │
│ ── Security ───────────────────────────────────────     │
│ • Bug-report bundles strip share-sensitive fields      │
│   → §54.3 bug-report privacy disclosure                │
│                                                         │
│                                                         │
│ [View full changelog]               [Don't show again]  │
│                                              [Close]    │
└─────────────────────────────────────────────────────────┘
```

Interactions:
- **[Close]** dismisses + writes `last_seen_server_version`. Modal won't re-appear next connect.
- **[Don't show again]** writes a permanent `suppress_changelog_modal = true` in user preferences. Future updates skip the modal entirely; the changelog remains accessible via Help → Release notes.
- **[View full changelog]** opens a scrollable side panel showing the entire CHANGELOG.md (all versions, not just the new ones).
- **§-references** in changelog markdown render as clickable deep-links into the appropriate Settings panel via §61's deep-link mechanism — clicking "§59.4" jumps to the Smart Focus collimation setting.

**Skipped-versions handling:**

If the user was on 0.0.1-ara.3 and now sees 0.0.1-ara.6 (missed .4 and .5), modal aggregates all three versions, sorted newest-first, each as a collapsible section:

```
✨ What's new — you missed 3 updates (.4 .5 .6)
[▼ 0.0.1-ara.6 — June 1] (expanded)
  ... entries ...
[▶ 0.0.1-ara.5 — May 25] (collapsed; click to expand)
[▶ 0.0.1-ara.4 — May 18] (collapsed)

[View full changelog] [Don't show again] [Close]
```

Caps at 20 versions; if user skipped more (extreme case), modal shows "Many updates skipped — see [View full changelog] for full history" and aggregates the most recent 20.

**Help → Release notes (always-available surface):**

WILMA's Help menu adds "Release notes" → opens the side panel with the full changelog. Always available regardless of update history. Selectable version dropdown + search box. Supports the [Don't show again]-pressed user who later wants to look something up.

**§61 search registry entries** (added in 12h Settings sub-PR):

- `app.changelog.view` — keywords: `changelog, release notes, what's new, version history, updates, what changed`
- `app.changelog.suppress` — keywords: `disable changelog popup, don't show what's new, stop release notes modal, hide version popup`

**§14.2 widget test cases (added):**

- `changelog_modal_shown_when_version_changes` — set last_seen=X, mock current=Y > X, assert modal renders with Y's content
- `changelog_modal_skipped_on_first_connect` — last_seen=null, current=Y, assert no modal but last_seen updated to Y
- `changelog_modal_aggregates_skipped_versions` — last_seen=A, current=D, mock release-notes?since=A returning B+C+D, assert all 3 sections rendered
- `dont_show_again_suppresses_future_modals` — set suppress flag, change version, assert no modal but Help → Release notes still works

**Release process integration:**

- A stable release adds its dated `## [X.Y.Z] - <date>` section to CHANGELOG.md with `--release` (betas do not; `docs/RELEASES.md`)
- Any PR with user-visible changes adds a `changelog.d/` fragment; the Sanity job's `scripts/changelog-fragments.py --check` validates every fragment (#1812)
- Release tags (manual, user-driven, `/bump-release`): push the tag on `stable/X.Y`, and `release.yml` tries the server package and publishes the notes, the source tarball and the Linux and Windows apps (no Mac or phone app yet, #2400); the apt repository publishes the package
- Cross-ref with COMMIT-PR-RULES "Things still to decide" — release cadence post-release entry (future-scope section) inherits the changelog discipline

**Cross-references:**

- §33.3 — WILMA-push update flow triggers the post-update changelog modal
- §34.7 — apt-upgrade-deferred restart's [View release notes] button calls the same endpoint
- §30 — first-run flow's "fresh WILMA / first connect" path silently sets last_seen without modal
- §61 — deep-links from changelog §-refs use the search registry
- §0.5 — discoverability pillar reinforced (users discover new features they didn't know to look for)

---

## 34. Distribution + install (apt.openastro.net)

### 34.1 Primary install path

```bash
# 1. User flashes Trixie (Debian 13) on RPi 4/5, Orange Pi, or RockChip SBC — see OpenAstro wiki
# 2. User configures Wi-Fi or Ethernet — see wiki
# 3. Add the OpenAstro APT repo (one-time):
curl -fsSL https://apt.openastro.net/gpg.key | sudo gpg --dearmor -o /usr/share/keyrings/openastro.gpg
echo "deb [signed-by=/usr/share/keyrings/openastro.gpg] https://apt.openastro.net stable main" \
  | sudo tee /etc/apt/sources.list.d/openastro.list
sudo apt update

# 4. Install (single command, pulls everything via Recommends):
sudo apt install openastroara-server
```

### 34.2 Package details

- Name: `openastroara-server` (lowercase, hyphens per Debian convention)
- Arch: **arm64** (RPi 4/5, Orange Pi 5, RockChip SBCs — any ARM64 Debian-family **Trixie or newer**; Bookworm's glibc 2.36 fails the `libc6` floor, #1130)
- Depends: `libc6 (>= 2.38)`, `libgcc-s1`, `libstdc++6`, `libcfitsio10`, `libfontconfig1` (SkiaSharp, for the image previews), `adduser` (postinst), `exfatprogs`, `polkitd`, `curl` (the §33 update helper's `/healthz` probe); the ASTAP solver is bundled (§18.I), not a Depends (authoritative list: `packaging/debian/DEBIAN/control.template`)
- Recommends: `alpacabridge`, `openastro-guider` (pulled in by default; opt-out with `--no-install-recommends`)
- Suggests: `gpsd` (power-user clock discipline with no client attached, §31.4.1 — Ara itself never reads a receiver on the Pi)

### 34.3 Post-install hooks (handled by .deb's postinst script)

- Creates `openastroara` user + group (system user, no shell)
- **Adds `openastroara` to standard device groups:** `usermod -aG dialout,video,plugdev openastroara`
  - `dialout` — USB serial devices (GPS receivers via gpsd per §31, FTDI dew heaters, simple USB switches)
  - `video` — V4L2 cameras + some vendor cameras that use kernel video interfaces
  - `plugdev` — USB hotplug events (cleaner device enumeration)
- Drops `/etc/systemd/system/openastroara-server.service` (hardened unit per §13)
- Drops `/usr/lib/tmpfiles.d/openastroara.conf` for `/run/openastroara/` (per §34.7 sequence lock)
- Sets `CAP_SYS_TIME` on the binary: `setcap cap_sys_time+ep /opt/openastroara/OpenAstroAra.Server`
- Installs `/opt/openastroara/scripts/configure-storage.sh` (mode 0750, owned by root:openastroara) — per §29.1.4
- Installs the root-side half of the §29.1.4 storage flow (the daemon's unit sets `NoNewPrivileges=true`, under which sudo cannot run): the template unit `/etc/systemd/system/openastroara-storage@.service`, its entry point `/opt/openastroara/scripts/storage-request.sh` (rebuilds the helper's argv from `/run/openastroara/storage/<id>.request`, writes `<id>.result`), the polkit rule `/usr/share/polkit-1/rules.d/50-openastroara-storage.rules` that lets the service user start exactly that unit, and the `/run/openastroara/storage` tmpfiles entry
- Installs `/opt/openastroara/scripts/set-usbfs-memory.sh` (mode 0750, owned by root:openastroara) — per §77.1
  capture tuning. Validates its single argument is an integer in [16, 1000], writes it to
  `/sys/module/usbcore/parameters/usbfs_memory_mb` (live), and persists it for boot via
  `/etc/modprobe.d/openastroara-usbfs.conf` (`options usbcore usbfs_memory_mb=N`). The script is the
  entire privilege surface — the daemon never gets general sysfs write access.
- Installs sudoers drop-in `/etc/sudoers.d/openastroara` (mode 0440, validated with `visudo -cf`):
  ```
  openastroara ALL=(root) NOPASSWD: /opt/openastroara/update.sh
  openastroara ALL=(root) NOPASSWD: /opt/openastroara/scripts/configure-storage.sh
  openastroara ALL=(root) NOPASSWD: /opt/openastroara/scripts/set-usbfs-memory.sh
  ```
  None of these is reachable from the packaged daemon (NoNewPrivileges); the storage line is the dev-rig fallback only, and the others are tracked in the `P1`–`P5` issue backlog "sudo helpers vs NoNewPrivileges"
- Creates data + log + config dirs at proper permissions
- Installs `/etc/logrotate.d/openastroara` per §29.9
- Enables + starts the service: `systemctl enable --now openastroara-server.service`

(No token generation per §67 — there is no auth today. The future remote-access mode adds a token-generation step at enable time.)

ARA Core's .deb does **only** these things. It does **not** touch:
- Wi-Fi or hostapd (per §32.6 — wiki handles this)
- OS install (wiki)
- Equipment driver configuration (camera-specific udev rules ship with AlpacaBridge's .deb per §68 + the vendor SDK packages it depends on; ARA Core stays vendor-agnostic)

**Device permission philosophy (per fourth-pass Tier 1 #6):** ARA Core ships NO vendor-specific udev rules in the initial release. The split of responsibilities:
- **AlpacaBridge** ships udev rules for the cameras it directly supports (or pulls them in via vendor-SDK .debs it depends on)
- **ARA Core** ensures its `openastroara` user is in the standard device groups so it inherits access to whatever AlpacaBridge or the kernel exposes
- **The user** can `sudo usermod -aG <group> openastroara` for non-standard devices; docs/DEPLOY.md troubleshooting documents this

If a camera doesn't enumerate, the troubleshooting flow in docs/DEPLOY.md (§34.6) walks the user through:
1. `apt list --installed alpaca-bridge` — confirm AlpacaBridge is installed
2. `ls -la /dev/bus/usb/*/* | grep <vendor>` — confirm device is visible
3. `groups openastroara` — confirm openastroara is in the expected groups
4. `journalctl -u openastroara-server -n 50` — check for permission errors
5. If still failing: file an issue per §54 bug report flow (includes group membership + udev rule snapshot in the zip)

### 34.4 Two update paths coexist

| Path | Internet required on Pi | Use case |
|---|---|---|
| **APT (primary)** | Yes | Home / observatory with internet — `sudo apt upgrade` |
| **WILMA push (§33)** | No | Field / offline — binary streamed from app. Off by default since 2026-12-24 (§33.3), and no app has it |

Both coexist via `dpkg-divert` (§33.5). User can flip back to APT-managed state by clearing the divert.

### 34.5 Repo layout

```
apt.openastro.net/
├── dists/
│   └── stable/
│       ├── Release  Release.gpg  InRelease
│       └── main/
│           └── binary-arm64/
│               ├── Packages
│               └── Packages.gz
└── pool/
    └── main/
        ├── o/openastroara-server/
        │   └── openastroara-server_0.0.1-ara.1_arm64.deb
        ├── a/alpaca-bridge/
        │   └── alpaca-bridge_X.Y.Z_arm64.deb
        └── o/openastro-phd2/
            └── openastro-phd2_X.Y.Z_arm64.deb
```

The .deb is published only here, never on a GitHub Release. The apt repository builds it from the release tag, betas into its beta area and stable releases into its main one; it has no Ara release yet (`docs/RELEASES.md`, "The package and the apt repository"). The tree above is the original sketch.

### 34.6 docs/DEPLOY.md becomes lean

docs/DEPLOY.md content:
1. Link to OpenAstro wiki for OS install + Wi-Fi/networking
2. The 4 commands from §34.1
3. How to connect WILMA (already covered in §30) — no token needed per §67
4. USB drive setup for FITS storage (default: automatic via WILMA per §29.7; manual fallback documented for advanced users)
5. USB GPS: plug the dongle into the client computer, not the Pi (§31)
6. Security posture summary (one paragraph linking to §67): trusted-LAN, no auth, matches Alpaca + ASIAir
7. Recommended hardware sidebar (optional UPS per §28.10, USB SSD per §29)

That's it. No tarball install, no manual systemd setup, no manual user creation — all handled by the .deb.

### 34.7 `apt upgrade` mid-session safety — lock file + deferred-restart flag

**The risk:** unlike WILMA-pushed updates (§33), which are sequence-aware (server refuses restart while integrating), an `apt upgrade openastroara-server` runs the .deb postinst directly and restarts the daemon via `deb-systemd-invoke`. If a sequence is mid-exposure (e.g., 600 s integration), the restart kills the exposure with no warning. Real-world trigger: user runs unattended-upgrades, cron job, or a manual `apt upgrade` between two frames.

**The mechanism: server-managed lock file + postinst defer + WILMA-surfaced banner.**

**Server-side (writes the lock):**

- On sequence START (or transition to `paused`): server writes `/run/openastroara/sequence.lock` (mode 0644, owned by `openastroara:openastroara`). Content is a single line: `<sequence_id> <start_iso8601> <last_heartbeat_iso8601>`. Updated every 30 s while sequence is active.
- On sequence STOP / ABORT / COMPLETE: server removes the lock atomically.
- On server graceful shutdown (SIGTERM): server removes the lock as part of cleanup.
- On server crash: lock remains stale; server's startup routine (§28.2) detects + removes any lock whose `last_heartbeat` is > 5 min old before starting recovery.

`/run/openastroara/` is a tmpfs created at boot via `/usr/lib/tmpfiles.d/openastroara.conf` (shipped by .deb postinst):

```
d /run/openastroara 0755 openastroara openastroara - -
```

**postinst-side (reads the lock, defers restart):**

The .deb postinst's restart block runs:

```bash
LOCKFILE=/run/openastroara/sequence.lock
FLAGFILE=/var/lib/openastroara/.needs-restart

if [ -e "$LOCKFILE" ]; then
  # Verify lock isn't stale (heartbeat within 5 min)
  last_hb=$(awk '{print $3}' "$LOCKFILE")
  if [ -n "$last_hb" ] && [ "$(date -d "$last_hb" +%s 2>/dev/null)" -gt "$(date -d '5 minutes ago' +%s)" ]; then
    echo "openastroara: sequence active — deferring restart of openastroara-server" | systemd-cat -t openastroara-postinst -p warning
    touch "$FLAGFILE"
    chown openastroara:openastroara "$FLAGFILE"
    exit 0    # Successful postinst; new binary on disk, restart deferred
  fi
fi

# Lock absent or stale — safe to restart
deb-systemd-invoke restart openastroara-server.service
```

Net effect of a deferred-restart:
- New binary is in place on disk (the .deb has been unpacked)
- Old binary is still running (systemd hasn't been triggered to restart)
- `.needs-restart` flag is set
- Sequence continues uninterrupted on the old binary
- The new binary will take effect on the next restart (manual via WILMA, automatic at next reboot, or systemd-prompted)

**Server-side (surfaces the flag):**

On every WS handshake + on every `GET /api/v1/server/state` (§60.4), server checks for `/var/lib/openastroara/.needs-restart` and includes:

```json
{
  ...
  "pending_restart": {
    "reason": "package_update",
    "since_iso8601": "2026-05-23T19:14:02Z",
    "current_version": "0.0.1-ara.5",
    "pending_version": "0.0.1-ara.6",
    "release_notes_url": "/api/v1/server/release-notes?version=0.0.1-ara.6"
  }
}
```

`pending_version` is read from the .deb's status file (`dpkg-query -W -f='${Version}' openastroara-server`); `current_version` is the running binary's `--version` string.

**WILMA-side (banner + restart UX):**

Reuses the §30.7.3 banner shell (same component, different content). Shown on connect when `pending_restart` is non-null:

```
┌──────────────────────────────────────────────────────────────────┐
│ ℹ Server update pending — 0.0.1-ara.5 → 0.0.1-ara.6              │
│   A new server version was installed (apt upgrade) but the      │
│   restart was deferred because a sequence was active.            │
│   [Restart now]  [Restart when sequence ends]  [View release notes] │
└──────────────────────────────────────────────────────────────────┘
```

Buttons:
- **Restart now** — calls `POST /api/v1/server/restart {reason: "user_acknowledged_pending_update"}`. Server emits WS `server.restart_imminent` with 5 s warning, then exits cleanly. systemd's `Restart=on-failure` brings the new binary up. (If a sequence is still active, this button shows a confirmation dialog: "A sequence is currently running. Restart will pause + abort the in-flight exposure. Continue?")
- **Restart when sequence ends** — server sets `auto_restart_on_idle = true` in its in-memory state. After the next sequence ends (or if no sequence is running, immediately at the next 60 s idle tick), server self-restarts gracefully.
- **View release notes** — fetches `/api/v1/server/release-notes?version=<pending>`, shows a modal with the changelog (see §X.Y for the in-app changelog viewer — TODO, separate gap).

After successful restart, server boots on the new version, deletes `.needs-restart`, and WILMA's banner clears on next state poll.

**Edge cases:**

| Case | Behavior |
|---|---|
| Multiple apt upgrades stacked while deferred | `.needs-restart` flag is idempotent (just `touch`); `pending_version` always reflects the latest installed-but-not-running version. |
| Server crashed; lock is stale; postinst sees stale lock | Stale-detection (5 min heartbeat) prevents indefinite deferral. postinst restarts normally. |
| User runs `systemctl restart openastroara-server` manually while deferred | Restart goes through; new binary loads; `.needs-restart` is cleared on startup. |
| Sequence has been active > 24 hours (very long mosaic) | Banner shows continuously; server keeps deferring. No auto-force-restart — user agency wins. |
| WILMA never connects (headless / abandoned Pi) | New binary sits in `.dpkg-new` indefinitely; will activate on next reboot. Same outcome as if user simply never logged in. |
| postinst itself fails (e.g., disk full) | Standard dpkg failure path; user sees apt error; lock file untouched; running daemon unaffected. |

**Logging:**

- Postinst writes one journal line per deferral: `openastroara-postinst: sequence active — deferring restart of openastroara-server`
- Server logs `pending_restart_flag_set` (info level) on startup if the flag exists; logs `pending_restart_cleared` (info level) on successful restart with new version
- Bug-report zip (§54) includes `journalctl -t openastroara-postinst --since=30d` to surface deferral history

**API surface added:**

| Endpoint | Method | Purpose |
|---|---|---|
| `/api/v1/server/state` | GET | Existing — now includes `pending_restart` field |
| `/api/v1/server/restart` | POST | Immediate restart (with optional `reason` for telemetry). Returns 200 immediately; server schedules restart 5 s out |
| `/api/v1/server/restart-on-idle` | POST | Sets in-memory `auto_restart_on_idle=true`. Returns 202 with `status`: `queued` while something on the rig holds the restart (all that `GET /server/busy` counts but a mount that only tracks), `restarting` when nothing does. Idempotent. |
| `/api/v1/server/restart-on-idle` | DELETE | Cancels a queued restart-on-idle; `pending_restart` goes back to null. Returns 204; a no-op when nothing is queued or the restart notice has started. |
| `/api/v1/server/release-notes` | GET | Query: `?version=<v>`. Returns bundled `CHANGELOG.md` section for that version (per the in-app changelog viewer gap — Tier 2). |

**WebSocket events added:**

| Event | Payload | When |
|---|---|---|
| `server.pending_restart` | `{current_version, pending_version, reason}` | Emitted once on WS connect if flag is set; emitted again when postinst sets the flag on an already-connected WILMA |
| `server.restart_imminent` | `{in_seconds, reason}` | 5 s before a planned graceful restart |
| `server.restart_pending` | `{reason, requested_utc}` | A "Restart when idle" request waits for work on the rig; sent again when new work starts inside the restart notice; not the update flag of `server.pending_restart` |
| `server.restart_cancelled` | `{reason, cancelled_utc}` | A queued "Restart when idle" request was cancelled (`DELETE /api/v1/server/restart-on-idle`) |

**§61 search registry entries** (added in 12h Settings sub-PR):

- `server.update.pending_restart_banner` — keywords: `pending update, restart server, deferred update, apt update, update banner`
- `server.update.restart_now` — keywords: `restart server, apply update, reboot daemon`
- `server.update.restart_on_idle` — keywords: `restart later, apply update at end, restart when sequence ends`

**§14.5 integration test cases (added):**

- `apt_upgrade_during_sequence_defers_restart` — simulate sequence active, run postinst, assert daemon PID unchanged + flag set + WS event fired
- `stale_lock_does_not_defer_restart` — lock file with old heartbeat, postinst restarts normally
- `pending_restart_clears_on_successful_restart` — flag set, user triggers restart, new binary starts, flag is gone

**Future follow-ups (ROADMAP):**

- WILMA UI for "Auto-restart at astronomical dawn" — for users who run long unattended sessions and want updates to apply between nights
- Telemetry on deferral patterns (per §67 local-only) to inform whether default behavior should change

---

## 35. Safety policies (user-configurable per profile)

ARA gives the user policy controls; the AI does not decide. Every safety reaction is set in the profile wizard or Settings → Safety. Sensible defaults pre-filled.

### 35.1 Configurable trigger → action matrix

| Trigger | Available actions | Threshold field |
|---|---|---|
| Cloud sensor unsafe (Alpaca SafetyMonitor or weather station) | Continue / Notify / Pause / Abort + park | — |
| Rain detected | Continue / Notify / Pause / Abort + park *(default abort)* | — |
| Wind speed | Continue / Notify / Pause / Abort + park | km/h or mph |
| Humidity | Continue / Notify / Pause / Abort + park | % |
| Dew point − ambient | Continue / Notify / Pause / Abort + park | °C delta |
| Generic SafetyMonitor `IsSafe = false` | Notify / Pause / Abort + park | — |
| Mount tracking error / lost guide star (>N seconds) | Continue / Pause / Abort + park | seconds |
| WILMA disconnected during a safety event | Wait for reconnect / Auto-abort after N min / Auto-abort immediately | minutes |
| Server unexpected restart | Auto-resume per §28 / Stop and wait for user | — |
| User unreachable (alarm unanswered after delay) | Loop alarm forever / Auto-abort after N min / Sequence continues | minutes |

Each trigger also has:
- **Audible alarm** toggle
- **Alarm delay** (seconds of silent popup before audio starts; default 5s)
- **Alarm sound** (pick from 3-4 bundled tones)
- **Vibration** (mobile only)

### 35.2 Sensible defaults (pre-fill in wizard)

| Event | Default |
|---|---|
| Cloud | Pause |
| Rain | Abort + park |
| Wind > 30 km/h | Pause |
| Humidity > 95% | Notify |
| Dew within 2°C | Notify |
| Generic IsSafe = false | Pause + alert |
| WILMA disconnected + unsafe condition | Auto-abort after 5 min |
| User unreachable | Continue alarm |
| Alarm | On, 5s delay, default tone |

User can override every single default.

### 35.3 User-triggered emergency abort

Persistent **[Emergency Stop]** button in WILMA's main app shell (at the left of the bottom status bar, right after the connection state). Press and hold for 2 s to abort ("Hold to confirm", a fill sweeping across; letting go early sends nothing). Keyboard and screen-reader activation can't hold, so it opens a "Stop everything now?" confirmation instead; Simple Mode's versions, which show no popups, ask for a second press within 3 s. Fires `POST /api/v1/server/emergency-stop`:

Server shutdown sequence, numbered by device. It runs in this order, so a hung step can't hold up the mount: abort runs, step 3 (mount), step 3a (the Polar Aligner), the rotator in step 4, step 1, step 1a, step 2, step 3 and step 3a again if a polar alignment was running (it can move the mount until it stops), step 5, step 6 (#1739). Step 4a (the dome) and step 4b (the focuser and the flat panel's cover) start right after step 3 and run beside the others: no other step waits for them, only the result does.

Step 0, before the `safety.emergency_stop` event and every rung (#2066): the stop is latched in the mount's stop count (`AbortEpoch`), with no command to the mount. A rung can take up to 10 s (the dome, the run abort); meanwhile a polar alignment that read the count at its Start fails at its next check (`slew_aborted_externally`) and starts no turn and turns no tracking on, a routine's leased motor renewal is refused (the lease then runs out and stops the axis), and a queued GoTo, Park or Find Home is dropped.

1. Camera: abort current exposure
1a. Every routine in Rig Occupancy (#2142, #2143, record 0025) that runs, the mount's holders first: polar alignment, Center, End Night and the Guiding step, then the plate-solve position check, filter-offset calibration, autofocus, the Bahtinov readout, guide-camera focus, the rotation readout, Live View and a storage copy. Each is named when its stop does not return within the rung's bound, or throws (failed rungs `stop_polar_align`, `stop_centering`, `stop_end_night`, `stop_guiding_step`, `stop_position_check`, `stop_filter_offset_calibration`, `cancel_autofocus`, `stop_bahtinov`, `stop_guide_focus`, `stop_rotation_assist`, `stop_live_view`, `stop_storage_copy`). A guide dark build has no stop there: the guider cannot cancel it, so the build goes on, nothing waits for it, and a cover that Ara closed opens at its end, unless step 4b stopped it part way (#2500). Center is cancelled, so its next attempt does not slew. Polar alignment is told the ladder takes the mount over (#2066): its first stop round goes out, but its exit confirms no stop of its own (that check can take 46 s, past the rung's 10 s) and writes no tracking; step 3 and step 3a run again after a routine that holds the mount
2. Guider (PHD2): stop guiding
3. Mount: abort any slew or manual move, then switch tracking off, so it stops where it is. Never a park, a home or a slew: if the slew or park code is at fault, parking would repeat the fault. A parked mount gets neither call. Reported as `mount_stopped`; a fault in either call is the failed rung `stop_mount`, and tracking off is still attempted when the abort faults
3a. Polar Aligner (#1971): stop both axes, when the rig has one. A Polar Align Routine that is moving it has its motor loop ended first, so no move follows the stop; the routine itself is stopped in step 1a. A fault is the failed rung `stop_polar_aligner`
4. Filter wheel / rotator: leave in place (no auto-move; user can intervene). A rotator that is turning is halted where it is (ASCOM `Halt`, no target; reported as the failed rung `halt_rotator` when the halt faults), run right after the mount stop, since aborting a run only stops the sequencer waiting on its move (#1671)
4a. Dome (#2500, decided 2026-12-31): a dome that turns and a shutter that opens stop where they are. A shutter that closes finishes, whoever closed it (a person, a plan, the weather), so that the gear is not left open to the rain. A roof that closes finishes only when the mount is parked. ASCOM has one stop for both (`AbortSlew`), so the shutter is read right before it:
   - Nothing moves, or only a closing shutter does: nothing is sent. ASCOM's `Slewing` is true while any part of the dome moves, so beside a closing shutter only an azimuth that changes (0.5° within 2.5 s) means that the dome turns. When the azimuth cannot be read, nothing is sent and `stop_dome` is named
   - The dome turns while its shutter closes: the stop, then the close again at once. This is the only close that Emergency Stop sends. No sign of closing within 2 s is the failed rung `close_dome_shutter`; no "closed" within 5 minutes raises a critical alert (condition `fault.dome`)
   - A shutter that cannot be read counts as it was last known. With no known state the dome is stopped and `read_dome_shutter` is named: it may be open. For 5 s after a command of Ara's own, the command counts more than an old state
   - A fault or no answer within the step's 10 s is the failed rung `stop_dome`. The step runs once more after a routine that holds the mount has ended, because Center turns the dome with the mount
   - No other move starts, following the mount stays off, and a weather closing that has not begun does not begin. The dome's own Stop still stops a closing shutter
   - A roof is a dome that says that it cannot turn (`CanSetAzimuth` false). While it closes, the mount is asked right before the stop. Parked and standing still: nothing is sent, and the roof finishes. Not parked, not connected or no answer in time: the roof stops, so that it does not hit the mount, and `roof_left_open` is named. Ara does not close it again: a person does, when the telescope is clear
   - Accepted risk: a dome with a slit that is turned by hand says the same as a roof, so its closing shutter also stops over a mount that is not parked
4b. Focuser and flat panel cover (#2500): one that moves is halted where it is (ASCOM `Halt`, `HaltCover`), and nothing sends it anywhere after:
   - Reported as `focuser_stopped` and `flat_cover_stopped`; a halt that faults, or has no answer within the step's 10 s, is the failed rung `halt_focuser` or `halt_flat_cover`
   - A device that is not connected or stands still is no failed step. Neither is one whose driver has no stop (ASCOM has no flag for that: the halt itself answers "not implemented"); it finishes its move, and the app says from then on that it cannot be stopped
   - Autofocus and the filter-offset calibration do not move the focuser back, and a filter wheel that lands after the stop moves no focuser for its offset. The focuser is halted once more after a routine that holds it has ended
   - A cover that was stopped part way counts as neither open nor closed. Its light does not come on, and flats and darks close it first
5. Flat panel: turn off (if connected, and configured to do so)
6. Camera cooler: switch off (if the camera is connected and its cooler is on; reported as `cooler_off`, a refusal as the failed rung `cooler_off`)
7. Sequence state → `aborted`
8. WebSocket event `sequence.aborted` to all connected clients

### 35.4 SafetyMonitor poll loop (server-side)

- Server polls `IsSafe` on every connected `SafetyMonitor` device every 10 seconds (configurable)
- Subscribes to weather-station Alpaca events if available (push instead of poll)
- On transition to unsafe → triggers profile-configured action
- WebSocket event: `safety.unsafe` with details, fired before action so client can display alarm modal
- `GET /api/v1/safety/verdict`: what the last poll found, for a client that was away (#2467). It only reports and starts no reaction

### 35.5 Audible alarm asset

Bundle small audio in WILMA app: `assets/audio/safety_alarm.wav` (~30s loop, ~50 KB), plus 3-4 alternative tones. Use `audioplayers` Flutter plugin. The player's own volume is at the maximum, but the app does not change the system volume: the alarm plays at the volume of the device, and the person turns it up before sleep. It rings for unsafe conditions, an emergency stop, a mount that stops tracking in a plan and a flip that is not confirmed, and only while the app is open, with the screen on (phone, tablet) or the computer awake. A phone also vibrates. The help, the bedtime check and the user guide state these limits (#2467).

An Emergency Stop from another device rings until Silence; `safety.safe` ends the weather's alarm alone. One that the rig sends again after a reconnect does not ring: the client raises the Prompt `emergencyStopMissed`, a message with its time (#2467).

### 35.6 API

Profile schema gains a `safety_policy` object:
```json
{
  "cloud":     { "action": "pause" },
  "rain":      { "action": "abort" },
  "wind":      { "action": "pause",  "threshold_kph": 30 },
  "humidity":  { "action": "notify", "threshold_pct": 95 },
  "dew_delta": { "action": "notify", "threshold_c": 2 },
  "is_safe_generic": { "action": "pause" },
  "tracking_error":  { "action": "pause", "threshold_seconds": 60 },
  "wilma_disconnect_during_unsafe": { "action": "abort", "timeout_min": 5 },
  "server_restart":  { "action": "auto_resume" },
  "user_unreachable": { "action": "alarm" },
  "alarm": { "enabled": true, "delay_sec": 5, "sound": "default", "vibrate": true }
}
```

Server reads this at session start and behaves accordingly.

---

## 36. Sky imagery + Data Manager (WILMA)

> **Historical (Aladin era), except where marked live.** The live sky atlas is the embedded **Stellarium Web Engine** (`client/openastroara_client/lib/widgets/sky_atlas/stellarium_view.dart`; `client/openastroara_client/lib/screens/tabs/planning_tab.dart`) with the catalogs bundled in `assets/stellarium` and `assets/catalogs`. Aladin Lite and the imagery side of the Data Manager (survey picker, 21 HiPS downloads, "no sky imagery" banner) were removed with the planetarium pivot (#611); the sections below are kept as the record of that design and must not steer new work. The Data Manager itself stays, in Settings > System > Sky data and the wizard, for catalog and ASTAP database packages. Still live: §36.4.5 download mechanics, §36.7 Tonight's Sky (list and recentre; its "full design" list is historical), §36.8 universal search, §36.10 and §36.12 only for the solver-database recommendation (§36.10 shipped; status in §18.I Plate solving), §36.11 licensing, §36.14 the `planning.*` search keys. Aladin mentions inside historical sections are left as written (#1550).

WILMA owns the sky atlas (per §2 responsibility split). ARA ships a **slim ~50 MB installer** and uses an in-app **Data Manager** for everything else, modeled on SkySafari's catalog-download pattern. The full feature surface ships in the initial release — Tonight's Sky planetarium, all 21 surveys, full DE440 ephemerides, comet motion trails, star-catalog supplements — but as opt-in downloads rather than bundled assets. Users complete the mandatory wizard (§37) on first run; the wizard suggests downloads keyed to the user's focal length before any imaging begins. Aladin Lite is the differentiator vs NINA — by giving users the full atlas with on-demand depth, ARA delivers a sky-data experience NINA cannot match.

### 36.1 Installer base + Data Manager pattern

**Installer base (~50 MB, shipped with WILMA):**

| Bundle | Approximate size | Purpose |
|---|---|---|
| Aladin Lite WebView + JS bundle | ~5 MB | Sky atlas renderer |
| HYG star database (~120k Hipparcos stars) | ~10 MB | Naked-eye + binocular-class stars; minimum needed for Aladin to overlay something useful |
| DSO catalogs: NGC + IC + Caldwell + Messier + Sharpless + Abell + UGC | ~30 MB | All DSO targeting; searchable + clickable in Aladin |
| Common name resolver index (~50-100k entries) | ~5-10 MB | Offline universal search |
| MPC comet snapshot (`CometEls.txt`) | ~5 MB | Bundled at app build time; user-refreshable later |
| Constellation art (Urania's Mirror or modern art) | ~5 MB | Beautiful overlay at low zoom |
| Bundled audio (safety alarms per §35) | ~200 KB | — |
| **Total installer base** | **~50-60 MB** | App opens, Aladin runs, search works, all DSO catalogs browsable; sky imagery is blank-with-grid until downloads complete |

**Data Manager downloads (opt-in, sized per content):**

| Content | Size range | Tab |
|---|---|---|
| 21 HiPS surveys (per-survey HEALPix depth controls) | 4 GB – 290 GB each | Sky Imagery |
| Tycho-2 brightest subset (~2.5M stars, packed binary) | ~30-50 MB | Star Catalogs |
| GAIA DR3 brightest subset (~10M stars, packed binary) | ~80-100 MB | Star Catalogs |
| UCAC4 / HD / HIP / Bayer + Flamsteed extensions | ~5-25 MB each | Star Catalogs |
| Pre-baked DSO target thumbnails (~500 famous targets) | ~150 MB pack or per-target | Target Thumbnails |
| Full DE440 ephemerides (sub-milliarcsec planet positions) | ~50 MB | Solar System |
| Nebula contour vectors | ~20 MB | Sky Imagery (extras) |

**Why slim+downloader instead of fat install:** Bundling everything (~1 GB) inflates the installer and forces every user to carry data they may not need (e.g., X-ray surveys for visual-only users, deep narrowband surveys for someone shooting only broadband). The Data Manager pattern matches user expectations from SkySafari, Stellarium Mobile, and modern atlases. ARA's differentiator from NINA is **letting the user customize what their atlas knows** — not pre-deciding for them. There is no truncated/lite variant of any asset; the Data Manager always offers the full version.

**Empty-download fallback:** If the user skips all downloads in the wizard, Aladin shows a blank-with-grid view + bundled DSO catalogs + working search. Framing assistant is degraded (no imagery for FOV preview) but plate-solving still works for capture. Tonight's Sky shows horizon + currently-tracked-target + sun/moon (approximate, from a minimal analytical formula); planet positions are hidden until Full DE440 is downloaded. Pure-offline first-night use is supported; quality improves as the user downloads more.

### 36.2 Data Manager UI (unified, tabbed)

Settings → Sky Atlas Data → Data Manager. Four tabs, each fronting an on-demand downloader. Also reachable from the wizard's Sky Imagery screen (§37.6) and from the §30.7-pattern sky-data-missing banner (§36.13).

```
┌─────────────────────────────────────────────────────────────┐
│  Data Manager                       412 GB used / 1.2 TB     │
│                                                              │
│  [ Sky Imagery ▼ ] [ Star Catalogs ] [ Thumbnails ] [ Solar Sys ] │
│                                                              │
│  ...contents of selected tab...                              │
└─────────────────────────────────────────────────────────────┘
```

#### 36.2.1 Tab — Sky Imagery

All 21 HiPS surveys, grouped by wavelength:

```
┌────────────────────────────────────────────────────────────┐
│  Optical (broadband)                                        │
│  ☑ DSS2 (color)             order 8, 47 GB        [Update] │
│  ☐ DSS2 blue                not downloaded, ~30 GB [Download]│
│  ☐ DSS2 red                 not downloaded, ~30 GB [Download]│
│  ☑ Mellinger (color)        order 6, 4 GB          [Update]│
│  ☐ SDSS9                    not downloaded, ~120 GB[Download]│
│  ☐ PanSTARRS DR1 color      not downloaded, ~280 GB[Download]│
│  ☐ DECaPS DR2               not downloaded, ~150 GB[Download]│
│  ☐ DESI Legacy DR10         not downloaded, ~290 GB[Download]│
│                                                             │
│  Hα                                                         │
│  ☑ Finkbeiner Hα            order 7, 8 GB          [Update]│
│  ☐ VTSS Hα                  not downloaded, ~6 GB  [Download]│
│                                                             │
│  Infrared                                                   │
│  ☑ 2MASS (J+H+K)            order 8, 38 GB         [Update]│
│  ☐ GLIMPSE360               not downloaded, ~52 GB [Download]│
│  ☐ Spitzer                  not downloaded, ~58 GB [Download]│
│  ☐ allWISE                  not downloaded, ~64 GB [Download]│
│  ☐ IRIS                     not downloaded, ~7 GB  [Download]│
│  ☐ AKARI FIS                not downloaded, ~14 GB [Download]│
│                                                             │
│  Ultraviolet                                                │
│  ☐ GALEX GR6/7              not downloaded, ~16 GB [Download]│
│                                                             │
│  X-ray                                                      │
│  ☐ eROSITA DR1              not downloaded, ~8 GB  [Download]│
│  ☐ XMM-Newton (PN)          not downloaded, ~7 GB  [Download]│
│  ☐ Chandra                  not downloaded, ~5 GB  [Download]│
│                                                             │
│  Gamma-ray                                                  │
│  ☐ Fermi                    not downloaded, ~3 GB  [Download]│
│                                                             │
│  Extras                                                     │
│  ☐ Nebula contour vectors   not downloaded, ~20 MB [Download]│
│                                                             │
│  [Download Preset ▼]  [Clear All]                          │
└────────────────────────────────────────────────────────────┘
```

#### 36.2.2 Tab — Star Catalogs

SkySafari-style on-demand catalog downloader. Bundled HYG covers the baseline (~120k Hipparcos stars); supplementary catalogs add density and naming depth:

| Catalog | Approximate size | Purpose |
|---|---|---|
| Tycho-2 brightest subset (~2.5M stars, packed binary) | ~30-50 MB | Smooth rendering at all zooms |
| GAIA DR3 brightest subset (~10M stars, packed binary) | ~80-100 MB | High-density backdrops, dim-star detail |
| UCAC4 brightest | ~15-25 MB | Astrometric reference, common for finder workflows |
| HD designation index | ~5 MB | Henry Draper number lookups + display |
| HIP designation index | ~3 MB | Hipparcos catalog cross-reference |
| Bayer + Flamsteed extensions | ~2 MB | Greek-letter + Flamsteed-number labels in constellations |

Each catalog: integrity verified post-download via SHA-256 against the build manifest, ingestion progress visible, [Remove] to free space.

#### 36.2.3 Tab — Target Thumbnails

Pre-baked Aladin-quality previews for famous DSO targets (helpful for offline framing-preview UX):

- **Famous Targets Pack** — ~500 popular DSOs (Messier + Caldwell + select NGC), one click ~150 MB. Default-recommended in the wizard for any rig.
- **Per-target download** — search for a target, [Download Preview] for that one object. Useful for niche / obscure targets the famous pack doesn't include.

When a thumbnail exists locally, framing assistant uses it. When absent, framing assistant falls back to Aladin's live HiPS render (requires Sky Imagery downloads or online CDS access).

#### 36.2.4 Tab — Solar System

| Asset | Size | Purpose |
|---|---|---|
| **Full DE440 ephemerides** | ~50 MB | Sub-milliarcsecond Sun/Moon/planet positions. Required for accurate Tonight's Sky planetarium planet rendering, comet motion-trail precision, occultation events. Without it, planetarium falls back to a minimal analytical formula for Sun/Moon only; planets are not shown. **Default-recommended in the wizard for any rig.** |
| MPC asteroid catalog (bulk) | placeholder, future | Bulk asteroid layer (~1.4M numbered) — deferred — see the `P1`–`P5` issue backlog per §36.8 |

### 36.3 Per-asset controls

Applies across all four tabs:

- Surveys: choose HEALPix resolution depth (e.g., order 4 = ~6 GB DSS2 color; order 8 = ~47 GB)
- Download / Pause / Resume / Cancel / Remove
- Verify integrity — SHA-256 against CDS manifest for HiPS tiles; SHA-256 against ARA's build manifest for star catalogs, thumbnails, and DE440
- Storage location (default app data dir; user can point at external drive on desktop)
- Download history + size accounting per tab + global "size used" header

### 36.4 Presets

- **"Famous Targets + Star Catalogs"** — Famous Targets Pack + Tycho-2 + GAIA brightest + UCAC4 + Full DE440 (~350 MB). **Default-recommended in the wizard for every rig** — small, fast, useful regardless of focal length.
- **"Optical only"** — DSS2 color + Mellinger + Finkbeiner Hα (~60 GB)
- **"All-wavelength essentials"** — one survey per band (~150 GB)
- **"Everything full resolution"** — ~2 TB. Confirmation gate. For real users with real storage.

### 36.4.5 Download mechanics (daemon-side, incremental)

Package downloads run **in the daemon** (`POST /api/v1/data-manager/download` → one worker, progress and
terminal status over `data_manager.download.{progress,complete,failed}` WS events, `GET
/api/v1/data-manager/state` for the active list). A mobile client that goes to the background loses
nothing: the transfer continues on the SBC and the client re-syncs from `state` and the WS resume
cursor when it returns — there is no client-side download to keep alive (#1171). Re-fetching an
installed package is a **conditional GET**: the install sentinel records the remote `Last-Modified`
and `ETag`, the next fetch sends `If-Modified-Since` and `If-None-Match`, and a 304 keeps the install
untouched (`ISkyDataFetcher`, `SkyDataInstaller.ReadRemoteValidator`). Downloads stream straight
into the SHA-checked extractor, so there is no partial file to resume with HTTP `Range`; with
catalog packages at tens of MB at most (the recommended `hyg-stars` is a 13.6 MB download, 33.9 MB on disk) a dropped transfer simply restarts, and resume is
deliberately not implemented until a package size makes it worth a staged temp file.

### 36.5 Politeness considerations (CDS bandwidth)

- Parallel tile fetcher with per-CDS-host rate limiting (default 8 parallel connections, user-configurable)
- README + Data Manager explainer notes: CDS infrastructure is shared by astronomers worldwide. Download "Everything full res" only when you actually need it, preferably overnight.
- Implement HTTP `If-Modified-Since` so updates only fetch changed tiles
- Star catalogs, thumbnails, and DE440 are served from ARA's own release-asset hosting (GitHub Releases or similar today; a CDN is a future option). Same politeness — parallel cap + `If-Modified-Since` — applies. These are static per-release assets, not live CDS pulls.

### 36.6 Local asset serving to Aladin Lite (historical)

Once an asset is downloaded:
- HiPS tiles stored at `<wilma data>/hips/<survey-id>/Norder<n>/Dir<m>/Npix<k>.jpg` (standard HiPS layout)
- Star catalogs stored at `<wilma data>/catalogs/<catalog-id>/...`
- Thumbnails stored at `<wilma data>/thumbnails/<target-id>.jpg`
- DE440 stored at `<wilma data>/ephemerides/de440.bsp`
- WILMA runs an embedded local HTTP server (Dart `shelf` package) on a random localhost port, serving from the data dirs via path prefixes (`/hips/...`, `/catalogs/...`, `/thumbnails/...`, `/ephemerides/...`)
- Aladin Lite's `hipsUrl` config points at the local server when WILMA is offline OR when the user prefers local
- Online + survey not downloaded → falls back to CDS

### 36.7 Tonight's Sky (planetarium mode)

The **Planning tab** (the merged Sky Atlas + Framing surface, §25.5) has a view-mode
toggle: **[Explore]** ↔ **[Tonight's Sky]** (plus the orthogonal **Frame** overlay
toggle). Tonight's Sky is the planetarium mode.

> **Implementation status.** What shipped is the **altitude-ranked
> best-objects side panel**: the server (`ITonightSkyService`, `GET
> /api/v1/planning/tonight`) ranks a curated catalog by current altitude above the
> profile's site horizon (self-contained Meeus GMST→LST→hour-angle→altitude, no
> ephemeris dependency — AOT-clean), and the client `TonightSkyPanel` lists them
> with current/transit altitude; tapping one recentres the Stellarium atlas. This
> realizes the "best transit tonight" sort (last bullet below). The full
> planetarium overlays — horizon polyline, below-horizon shading, Sun/Moon/planet
> + comet catalogs, the time slider — remain a **deferred peak-over-night
> refinement** (needs the §36.2.4 Full DE440 ephemeris + the overlay JS bridge).

**Tonight's Sky implementation (historical Aladin-era design, overlays deferred; the live atlas is the Stellarium Web Engine):**
- Aladin Lite driven by WILMA — view centered programmatically on current zenith RA/Dec, stereographic projection
- WILMA computes (Dart, using inherited Astrometry library):
  - Current zenith RA/Dec from profile lat/long + UTC
  - Alt/az for every bundled catalog object
  - Horizon great-circle in equatorial coordinates
- WILMA pushes overlays into Aladin via JS bridge:
  - **Horizon polyline** as a catalog
  - **Cardinal direction markers** (N/E/S/W) at the horizon edge
  - **Below-horizon shading** (darken half-sky via custom overlay)
  - **Solar system bodies** — Sun, Moon (with phase glyph), 8 planets, computed from Full DE440, fed as a custom Aladin catalog updated every 60s. If Full DE440 is not downloaded (Data Manager → Solar System per §36.2.4), planets are omitted; Sun/Moon fall back to a minimal analytical formula with reduced accuracy. The §36.13 banner surfaces this state until the user downloads.
  - **Comets** — visible comets from bundled MPC snapshot, with motion trails for next N days (trail precision improves with Full DE440 downloaded)
  - **Currently-tracked target** — highlighted if user has one picked
- Time slider — scrub forward/backward. Each frame recomputes. "Now" button snaps to current real time. Auto-advance every 60s by default.
- Object filtering — catalog browser shows only objects above the horizon (or user-configurable altitude limit) at the current time. "Best transit tonight" sort option.

### 36.8 Universal search

Search bar at the top of the Planning tab (Explore mode):

- **Online** (WILMA has internet): the daemon resolves the name through `GET /api/v1/targets/resolve` (bundled index, then cache, then Simbad). Type "wolf" → resolves to Wolf 359, Wolf-Rayet stars, candidate matches. Type "M31" / "NGC 6188" / "Andromeda Galaxy" / coordinates → resolves.
- **Offline**: fall back to bundled name resolver index (HYG common names + NGC/IC/M/HD/HIP/Tycho-2 designations + Bayer/Flamsteed + bundled comets). ~5-10 MB index, ~50-100k entries.
- **Coordinate parsing**: accept RA/Dec strings in multiple formats (HH:MM:SS / decimal degrees / mixed).
- **Comets**: searchable by designation (`C/2023 A3`) or common name (`Tsuchinshan-ATLAS`).
- **Asteroids** (today): targeted lookup only (type "Ceres", "(1) Ceres", "433 Eros" → WILMA fetches that single object from MPC on demand). Bulk asteroid catalog deferred — see the `P1`–`P5` issue backlog.

### 36.9 Comet support

- Bundled `CometEls.txt` snapshot at app build time (~5 MB, ~5,000 comets)
- WILMA computes positions from Keplerian elements (a, e, i, Ω, ω, M, T) in Dart — ~500 lines, well-documented math
- Fed to Aladin as a catalog with custom marker (comet glyph + name + magnitude)
- **"Refresh comet data"** button (Data Manager → Sky Imagery → Extras) pulls latest `CometEls.txt` from MPC (requires WILMA internet, ~5 MB download, seconds)
- **Motion trail** option — shows comet's path over next 7/30/90 days as polyline overlay

### 36.10 Recommended downloads based on telescope (wizard hint)

In the wizard's Telescope screen (Screen 4 per §37.3), after the user enters focal length, the wizard later assembles a recommendation set for the Sky data downloads screen (Screen 17 per §37.6).

**Always recommended** (default-checked regardless of rig):
- Famous Targets + Star Catalogs preset per §36.4 (~350 MB)

**Recommended for the rig's focal length:**
- **Short (< 500mm)**: "Optical essentials" — DSS2 color + Mellinger + Finkbeiner Hα (~60 GB)
- **Medium (500-1500mm)**: "Optical + Infrared essentials" — adds 2MASS (~110 GB)
- **Long (> 1500mm)**: "All-wavelength essentials" — one survey per band (~150 GB) + deeper PanSTARRS or DECaPS if storage allows

Recommendations are *suggestions*, not enforced. User can accept, customize, or skip entirely. All downloads are opt-in; ARA initiates nothing without user [OK]. The Data Manager (§36.2) is always reachable from Settings for adjustments later.

### 36.10.5 Linux desktop WebView fallback (Aladin, historical)

Flutter's desktop WebView story on Linux is patchy across packages (`webview_flutter`, `flutter_inappwebview`, `desktop_webview_window`). ARA uses `webview_flutter` (Google-official, best long-term support) for the embedded Sky Atlas WebView, but a fallback path exists for Linux desktops where the WebView fails to initialize.

**Phase 11 verification step:** before declaring Phase 11 complete, the AI runs `flutter build linux --release` and exercises the Planning tab (the Aladin Lite surface, §25.5/§36). If the WebView loads Aladin Lite + renders the bundled DSO catalog overlay, primary path is green. If it fails (missing system library, package incompatibility, etc.), the fallback path activates.

**Fallback UX when WebView fails on Linux desktop:**

```
┌────────────────────────────────────────────────────────────┐
│  Sky Atlas — WebView unavailable on your Linux desktop      │
│  ──────────────────────────────────────────────────────────  │
│  Your Linux desktop is missing a WebView component ARA       │
│  needs to render Aladin Lite inline. You can still use the   │
│  Sky Atlas in your browser — ARA serves it from this device.  │
│                                                              │
│  [ Open Sky Atlas in your browser ]                          │
│  [ Show URL to open manually ] (for copy-paste)              │
│                                                              │
│  [ Help: install WebView dependencies ] (links to wiki)      │
└────────────────────────────────────────────────────────────┘
```

**Technical details:**
- The same Dart `shelf` HTTP server that serves downloaded HiPS tiles (§36.6) also serves a minimal HTML wrapper that loads the bundled Aladin Lite JS + WILMA's downloaded catalogs + tiles
- URL: `http://localhost:<port>/aladin/` where `<port>` is the random localhost port WILMA allocated at startup
- [Open Sky Atlas in your browser] uses Flutter's `url_launcher` package (cross-platform) — invokes the user's default browser
- [Show URL to open manually] copies the URL to clipboard + displays it on screen (for users on minimal desktops without a default browser configured)
- **Offline behavior is unchanged** — the localhost server works with no internet as long as the Aladin Lite JS bundle is bundled (which it is, per §36.1 installer base ~5 MB) and surveys are downloaded via §36.2 Data Manager. If no surveys are downloaded AND no internet, Aladin shows the same blank-with-grid + bundled DSO catalog overlays state the embedded WebView would have shown
- Bundled Aladin Lite JS + CSS lives at `/opt/openastroara/aladin/` (or the equivalent on Mac/Windows)

**Mobile + Mac + Windows + iOS + Android:** always use the embedded WebView (those platforms have robust WebView support).  The fallback path is Linux-desktop only.

**Help-wiki entry:** the OpenAstro wiki documents the Linux WebView dependency install steps (typically `sudo apt install libwebkit2gtk-4.0-dev libgtk-3-dev` or equivalent per distro). If the user installs the missing deps + restarts WILMA, the embedded WebView typically works on the next launch.

**Future path:** a pure-Flutter Skia sky-renderer (the `P1`–`P5` issue backlog entry now largely superseded by the #611 native Stellarium atlas) eliminates this Linux-only issue entirely — but that's a substantial design pass.

### 36.11 Sky atlas license requirements (live)

- The Stellarium Web Engine is **AGPL v3** and is bundled with the client (WASM + JS with small ARA patches, `client/openastroara_client/assets/stellarium/`); the client itself is AGPL-3.0-or-later, so the licenses are compatible. The server stays MPL 2.0.
- AGPL §13: the complete corresponding source for the patched build is published at `open-astro/stellarium-web-engine` (tag `ara-v2`); `assets/stellarium/README.md` carries the disclosure and provenance. Keep that offer and the `NOTICE.md` credit.
- Historical: the Aladin Lite v3 (GPL v3) attribution rule (logo and link bottom-right, credit in `NOTICE.md`) ended when Aladin Lite was removed; `NOTICE.md` records the removal. The optional DSS2 layer is credited in `NOTICE.md` ("Digitized Sky Survey (DSS2), STScI/AURA, via CDS hips2fits").

### 36.12 Wizard integration

The mandatory wizard (§37) gates initial downloads:

- **Wizard is the only profile-creation path** — users cannot use ARA without completing it at least once. See §37 preamble + §30.4 for the no-bypass policy.
- **Stage 6 (Sky data downloads, Screen 17 per §37.6)** is where downloads are offered. The screen shows:
  - What's currently downloaded (initially: ~50 MB installer base, no downloads yet)
  - Recommended set per §36.10 (default-checked, based on the focal length entered in Screen 4)
  - "Famous Targets + Star Catalogs" preset (default-checked, always recommended)
  - Full DE440 (default-checked, always recommended)
  - Total size estimate that updates as user toggles checkboxes
  - [Open Data Manager for full control] → opens §36.2 inline (returns to wizard on close)
  - [Start downloads + continue] → kicks off background downloads, proceeds to Stage 7
  - [Skip — set up later in Data Manager] → proceeds with no downloads; §36.13 silent banner appears in main app
- **Downloads execute in the background** — wizard proceeds to Stage 7 (Review + Save) while downloads run. Progress shows in the main app shell after wizard completion.
- **Offline-at-wizard case** — if WILMA has no internet at this step, the screen switches to "Internet unavailable — we'll download when you're online." Recommended set is recorded in the profile; downloads queue silently and execute when connectivity returns. The §36.13 banner surfaces if any download is still missing after first connectivity restoration.

### 36.13 Profile-creation verification (silent banner)

On profile load, the server compares the profile's recommended download set (computed per §36.10 from focal length) against the actual Data Manager state. If recommended assets are missing, a **silent banner** appears at the top of the main app shell:

```
ℹ For your 2000mm rig, we recommend downloading PanSTARRS DR1 and the
  Famous Targets Pack for better framing-preview quality. [Open Data Manager] [Dismiss]
```

Same pattern as §30.7.3's equipment-change banner. Non-blocking. Dismissible. Reappears after a configurable cool-down (default 7 days) until the user either downloads or marks "don't suggest again for this profile."

**Triggers:**
- Profile created with skipped downloads → banner appears immediately on first main-app entry
- Profile rig changes (per §30.7) → if new focal length recommends additional assets, banner re-evaluates
- New surveys added in a future ARA release → banner alerts existing profiles if the new asset matches their rig

**Storage schema additions** (added to the profile's `calibration_state` block per §30.7.4):

```json
{
  "sky_data_state": {
    "recommended_set_for_profile": ["dss2_color_o6", "mellinger_o5", "finkbeiner_ha_o6", "famous_targets_pack", "tycho2", "gaia_dr3_brightest", "de440_full"],
    "downloaded_set": ["dss2_color_o4"],
    "last_banner_dismissed_at": "...",
    "dont_suggest_again": false
  }
}
```

**API + WebSocket:**

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/data-manager/state` | Lists all downloaded assets by tab + sizes + integrity status |
| `POST` | `/api/v1/data-manager/downloads` | Queue one or more downloads (body: `{ ids: [...] }`) |
| `DELETE` | `/api/v1/data-manager/downloads/{id}` | Cancel an active download |
| `DELETE` | `/api/v1/data-manager/assets/{id}` | Remove a downloaded asset |
| `GET` | `/api/v1/profiles/{id}/sky-data-recommendations` | Returns recommended set for the profile's rig |
| `POST` | `/api/v1/profiles/{id}/sky-data-banner/dismiss` | Marks banner dismissed; optional `dont_suggest_again` body flag |

```json
{ "type": "data_manager.download.progress", "payload": { "asset_id": "panstarrs_dr1_o6", "bytes_done": 12345678, "bytes_total": 280000000000, "eta_seconds": 3640 } }
{ "type": "data_manager.download.complete", "payload": { "asset_id": "panstarrs_dr1_o6" } }
{ "type": "data_manager.download.failed", "payload": { "asset_id": "panstarrs_dr1_o6", "error": "...", "retry_after_seconds": 60 } }
```

### 36.14 §61 search registry

- `data_manager.open` — keywords: `download surveys, sky imagery, star catalogs, hips, dss2, panstarrs, gaia, tycho, ucac, thumbnails, de440, ephemerides, data manager, downloads`
- `data_manager.recommendations` — keywords: `recommended downloads, what surveys do i need, focal length recommendations`
- `data_manager.banner_dismiss` — keywords: `sky data banner, hide download suggestions, don't suggest again`

**Planning tab (merged Sky Atlas + Framing, §25.5).** The old "Framing Assistant"
and "Sky Atlas" names still resolve as search aliases so a NINA user's vocabulary
lands on the right surface:

- `planning.open` — keywords: `planning, sky atlas, framing assistant, find a target, atlas, planetarium, stellarium`
- `planning.explore` — keywords: `explore, browse sky, hips surveys, search target, sesame, simbad`
- `planning.tonights_sky` — keywords: `tonight's sky, tonight, best objects, what's up, well placed, altitude, transit`
- `planning.frame` — keywords: `frame, framing, fov, field of view, sensor field, rotation, mosaic, panel grid, build mosaic`
- `settings.optics` — keywords: `optics, focal length, reducer, pixel scale, sensor geometry, refresh from camera` — note this routes to **Settings → Optics**, not the Planning tab; it lives in the `settings.*` namespace (so 12h's routing isn't surprised by a `planning.*` key that opens Settings). It deliberately does **not** claim `fov` / `field of view` — those resolve to `planning.frame` (where the user actually sees and adjusts the field rectangle); the optics section only *feeds* that overlay (see §30.7 invalidation), so there's no keyword overlap to disambiguate.

---

## 37. Profile setup wizard

> **SUPERSEDED by §76 (Wizard 2.0, 2026-08-02):** the 17-step structure below is historical.
> The shipped wizard is the §76.2 five-screen flow — device facts are read from Alpaca on the
> "Your equipment" screen, and the former per-device / imaging-tools / safety+site screens
> default per §37.8 and are edited in Options. §37.8 (defaults) and the §37 field semantics
> referenced by the save mappers remain authoritative.

The wizard is **mandatory and the only profile-creation path**. Users cannot use ARA without at least one profile, and the wizard is the only mechanism for creating one — there is no quick "Add a Profile" modal. Every [+ Add a Profile] action (from §30) and every "Run Wizard Again" action launches the full wizard flow described below. The wizard walks the user through every essential configuration with sensible defaults and per-screen [Skip — use defaults]. Each screen also has [< Back] and [Next >]. Progress bar at top: "Step X of N." User can [Save & Exit Wizard] at any point — profile saves with what's been configured, defaults for the rest. The "save partial state and exit" path still counts as wizard completion for the purpose of the no-bypass policy; defaults fill anything the user skipped.

This design enforces ARA's §0.5 pillar 3 (discoverable + safe by default): every user-facing setting flows through one canonical setup path, so recommended downloads (§36.12), equipment signatures (§30.7.1), safety policies (§35), and site location all get captured consistently for every profile.

### 37.1 Stage 1 — Profile basics

**Screen 1 — Profile name + location**

- Profile name (required)
- Site latitude / longitude / altitude (optional)
  - "Use device GPS" button (WILMA mobile) — `geolocator` Flutter plugin
  - Manual entry alternative
  - "Skip — set later" fallback
- Site name (optional, e.g., "Backyard Texas", "Bortle 4 site")
- Timezone (auto-detect from location, or pick from list)

### 37.2 Stage 2 — Equipment discovery

**Screen 2 — Connect to AlpacaBridge**

- Field: AlpacaBridge address (default: auto-discover via Alpaca's broadcast UDP on port 32227)
- "Test Connection" button — server pings AlpacaBridge, shows results
- Protocol is **ASCOM Alpaca only** — permanent architectural commitment per §52. INDI/INDIGO users use bridges (AlpacaPi, INDIGO Sky's `-A` Alpaca server). No "future native INDI" placeholder in the UI; the wizard screen explains the bridge path in a tooltip.

**Screen 3 — Discover + assign equipment**

Server enumerates Alpaca devices, groups by type. User assigns each device-type slot (or leaves "— None"):
- Camera
- Filter Wheel
- Focuser
- Mount (Telescope)
- Rotator
- Dome
- Observing Conditions (weather)
- Switch
- Safety Monitor
- Flat Panel
- Guider (PHD2 — server reaches out to PHD2's JSON-RPC, not Alpaca)

### 37.3 Stage 3 — Per-device setup (one screen per connected slot; skipped if "— None")

**Screen 4 — Telescope**

- Telescope name (free text, e.g., "ES ED102")
- Focal length (mm) — required
- Aperture (mm) — required
- Focal ratio — auto-computed but editable
- ~~Aladin survey recommendation~~ (historical: removed with Aladin Lite, §36 banner; the wizard recommends no survey download)

**Screen 5 — Camera**

- Cooling target temperature (°C, default −10° or "ambient minus 30°")
- Cooler ramp rate (°C/min, default 1°C/min)
- **Cooler warmup at session end** (per §28.13): [off (default)] / [ramp at 1°C/min] / [immediate]
- Default gain
- Default offset
- Default bin
- Pixel size (mm) — auto-filled from Alpaca, editable
- Image scale computed and displayed: "1.49 arcsec/pixel — wide-field DSO" (or similar)

**Screen 6 — Filter Wheel**

- For each slot detected by Alpaca:
  - Name (L / R / G / B / Hα / OIII / SII / Clear / etc.)
  - Type (broadband / narrowband / clear / luminance)
  - Wavelength (nm) — optional metadata
  - Focus offset (steps) — left blank; populated automatically by first autofocus run per §28.5

**Screen 7 — Focuser**

- Step size (microns/step) — pulled from Alpaca if reported
- Backlash compensation: in / out steps
- Temperature compensation toggle + slope (steps/°C, defaults to 0 = disabled)
- Max travel — pulled from Alpaca

**Screen 8 — Mount**

- Mount name — auto-pulled from Alpaca driver
- Slew rate (deg/sec)
- Park position: [Sync to current pointing] / [Define manually]
- Meridian flip behavior: Auto / Prompt / Never
- **Settle time after slew** — auto-pulled from Alpaca driver's `SlewSettleTime` property (per user's spec), editable

**Screen 9 — Rotator** (if connected)

- Mechanical limits (min/max angle)
- Angle step size
- Reverse direction toggle

**Screen 10 — Guider (PHD2)**

- Host:port (default `localhost:4400`)
- Dither pixels (default 5 px)
- Settle threshold (default 1.5 px for 10s)
- Calibration cadence: [Each session] / [Once, then reuse] / [Never recalibrate]

### 37.4 Stage 4 — Imaging tools

**Screen 11 — Plate solving (ASTAP)**

> ASTAP and its databases live **on the Pi (server)**, since that is where the solver runs (§18.I). Everything on this screen operates on the **server's** filesystem via the server API — binary detection, path browsing, and database downloads all target the Pi, **not** WILMA's local disk. (Contrast §36 sky-data downloads, which land on the client.) On a Pi, the binary auto-detect resolves the Linux path; the macOS/Windows paths apply only when the server runs on a desktop dev box.

- ASTAP binary path — auto-detect on the **server** per its OS (Pi/Linux: `which astap`; macOS dev: `/Applications/ASTAP.app/...`; Windows dev: `%PROGRAMFILES%\astap\astap.exe`), editable
- Star databases — **list, not a single path** (add/remove multiple; browse the **server's** filesystem, default under the §29 USB data root e.g. `<usb-root>/astap/databases/`). Each entry shows its FOV suitability (wide / general / narrow) so the user can cover the full span from wide field to tiny galaxies per §18.I. Recommended set (wide `W08`, general `V50`, narrow `H17`/`H18`) offered as **server-side downloads** — the client triggers the fetch and shows background progress while the Pi downloads from astap.nl straight onto its USB storage. At least one database is required to proceed.
- Search radius (deg, default 30)
- Downsample factor (default 0 = automatic: the daemon derives it per solve from the image scale, at least 2× for a frame over 3000 px high; 1–8 override, #1136)
- Test button: "Solve a test image" — runs **on the server**, feeding **two** bundled known images (one wide-field, one narrow-field) and verifying ASTAP solves both, confirming the installed databases cover the FOV span

**Screen 12 — Autofocus**

- Exposure time (default 5s)
- Step size (microns)
- Max retries (default 3)
- "Auto-discover filter offsets" toggle (default on — first AF run per filter populates filter wheel offset)

**Screen 13 — File saving + naming**

- Save directory (browse — USB drive recommended per §29; shows free space warning if SD card)
- File format: [FITS] / [XISF]
- Compression on/off (default on)
- Filename template — default per user's spec:
  ```
  $$DATEMINUS12$$\$$IMAGETYPE$$\$$DATETIME$$_$$FILTER$$_$$SENSORTEMP$$_$$EXPOSURETIME$$s_$$FRAMENR$$
  ```
- Template variable reference shown inline

**Screen 14 — Imaging defaults**

- Default exposure (s)
- Default gain / offset
- Default frame type: [Light] / [Dark] / [Bias] / [Flat]
- Cooling target inherited from camera screen

### 37.5 Stage 5 — Safety + site

**Screen 15 — Safety policies** (per §35)

Compact wizard layout:
```
When weather goes bad:
  Clouds: [Pause ▼]
  Wind:   [Pause ▼] above [30] km/h
  Rain:   [Abort + Park ▼]

When something's wrong and I'm not here:
  WILMA offline:        [Auto-abort after  5 ] min
  Alarm unanswered:     [Continue alarm ▼]

Alarm:
  Sound: [Default ▼]  [▶ test]
  Vibrate: ☑
```

Full editor is available later in Settings → Safety.

**Screen 16 — Site preferences**

- Hard min altitude (default 5°)
- Soft warning altitude (default 30°)
- Astronomical twilight margins (default: start at end-of-evening-astro, stop at start-of-morning-astro)
- Max sequence runtime (default: no limit)

### 37.6 Stage 6 — Sky data downloads

**Screen 17 — Sky data downloads** (per §36.12)

- Shows current Data Manager state (initially: ~50 MB installer base, nothing downloaded yet)
- Recommended download set, **default-checked**:
  - **Always recommended** (regardless of rig) — Famous Targets + Star Catalogs preset (~350 MB combined: Famous Targets Pack + Tycho-2 + GAIA brightest + UCAC4 + Full DE440)
  - **Recommended for your rig** — surveys keyed to Screen 4's focal length per §36.10
- Total size estimate updates live as user toggles checkboxes
- [Open Data Manager for full control] → opens §36.2 inline (returns to wizard on close)
- [Start downloads + continue] → kicks off background downloads, proceeds to Stage 7
- [Skip — set up later in Data Manager] → proceeds with no downloads; §36.13 silent banner appears in main app

If WILMA has no internet at this step, the screen shows "Internet unavailable — we'll download when you're online." The recommended set is recorded in the profile; downloads queue silently and execute when connectivity returns.

### 37.7 Stage 7 — Done

**Screen 18 — Review + Save**

- Single-page summary of every setting (per stage)
- [Make Changes — jump to any screen]
- [Save Profile]
- After save: navigate to main app shell

### 37.8 Wizard behavior rules

- Every screen has [Skip — use defaults] and [< Back] [Next >]
- User can [Save & Exit] at any point — profile saves partial state, defaults fill the rest
- Skipped screens are flagged in the profile: "Default — please review in Settings"
- Wizard can be re-run from Settings → Profile → "Run Wizard Again" (useful when changing rigs)
- Each "Use device GPS" / "Pull from driver" / "Auto-detect" interaction is non-blocking — wizard never hangs waiting on equipment

---

## 38. Sequence file format + NINA `.json` import

ARA adopts NINA's sequence JSON schema verbatim as the canonical storage format, adds a `schemaVersion` field for forward compatibility, exposes a validated OpenAPI schema, and imports existing NINA `.json` sequence files with equipment-remap + unsupported-instruction handling.

### 38.1 Canonical schema

- Top-level field: `"schemaVersion": "openastroara-sequence-v1"`
- All NINA container types preserved verbatim: `SequenceRootContainer`, `DeepSkyObjectContainer`, `SequentialContainer`, `ParallelContainer`, `ConditionalContainer`, etc.
- All NINA instruction types preserved verbatim where they have ARA equivalents (capture, slew, switch filter, run autofocus, plate solve, center, wait, etc.)
- Trigger system (BeforeEach, AfterEach) and condition system (ConditionalRunner, LoopCondition) preserved
- Schema documented in `OpenAstroAra.Server/openapi.yaml` (or `OpenAstroAra.Server/schemas/sequence.yaml` if pulled out for size). Used for:
  - Server-side validation on `POST`/`PUT` upload
  - IntelliSense in editors that consume OpenAPI
  - Swagger UI rendering at `/api/v1/docs`

### 38.2 Storage layout

**Pi side** (`/var/lib/openastroara/sequences/`):
```
sequences/
├── library/           user's saved/pushed sequences (canonical, served via API)
├── imported/          NINA imports, source preserved per dated subfolder
│   └── from-nina-YYYY-MM-DD/<original-name>.json
├── templates/         starter templates shipped with the .deb
│   ├── lrgb-dso.json
│   ├── narrowband-shoo.json
│   └── comet.json
└── active/            checkpoint state of currently-running sequence (per §28)
    └── current.json
```

**WILMA side** (app data `/sequences/`):
```
sequences/
├── drafts/            locally-edited sequences not yet pushed to Pi
└── synced/            read-only cache of last-fetched Pi library
```

When connected, WILMA periodically refreshes `synced/` from `GET /api/v1/sequences`. Drafts live only locally until user explicitly pushes via "Save to Server" or "Run on Pi" buttons.

### 38.3 Endpoints

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/sequences` | List saved sequences on Pi (id, name, target, last-modified, last-run) |
| `GET` | `/api/v1/sequences/{id}` | Fetch one sequence (full JSON) |
| `POST` | `/api/v1/sequences` | Upload new sequence (validates, assigns id, saves to library/) |
| `PUT` | `/api/v1/sequences/{id}` | Update existing |
| `DELETE` | `/api/v1/sequences/{id}` | Remove |
| `POST` | `/api/v1/sequences/import` | Multipart upload of a NINA `.json` file → returns parsed sequence + warnings array |
| `POST` | `/api/v1/sequences/{id}/start` | Start running (kicks off the sequence executor) |
| `GET` | `/api/v1/sequences/templates` | List bundled starter templates |
| `POST` | `/api/v1/sequences/templates/{name}/instantiate` | Copy a template into the user's library, optionally fill in target via request body |

### 38.4 NINA import flow

1. WILMA: Sequencer tab → [Import from NINA] → file picker → user selects `.json`
2. WILMA uploads via multipart to `POST /api/v1/sequences/import`
3. Server processing:
   - Parse JSON
   - Detect NINA format (no `schemaVersion`, has NINA container/instruction type names)
   - Add `"schemaVersion": "openastroara-sequence-v1"`
   - **Equipment-ID remapping**: any `CameraId`, `MountId`, `FilterId`, `FocuserId`, `RotatorId`, `DomeId`, `GuiderId` etc. referencing NINA's ASCOM ProgIDs are:
     - Fuzzy-matched to user's currently-connected Alpaca devices by name where possible
     - Otherwise set to `null` and added to the `warnings` array
   - **Unsupported instruction types** (MGEN-specific, plugin instructions, vendor-specific commands not exposed via Alpaca) are wrapped in a `SkippedInstruction { reason: "...", originalPayload: {...} }` placeholder
   - Save under `imported/from-nina-YYYY-MM-DD/<original-filename>.json`
   - Return the parsed sequence + `warnings: [...]` array shape:
     ```json
     {
       "sequence": { ... },
       "warnings": [
         { "type": "equipment_unmatched", "instruction": "...", "field": "CameraId", "originalValue": "ASCOM.QHYCCD.Camera" },
         { "type": "instruction_skipped", "originalType": "MGENGuiderInstruction", "reason": "MGEN not supported in ARA" },
         { "type": "filter_unknown", "filterName": "OIII6nm" }
       ]
     }
     ```
4. WILMA: displays sequence in editor with a warnings banner — *"3 issues need attention: 2 cameras need reassignment, 1 instruction skipped (MGEN)"* — user clicks through each warning to resolve in the editor
5. Once user resolves all warnings (or accepts them), sequence is functional and can be saved to library + run

### 38.5 Validation rules (server-side on `POST` / `PUT`)

- `schemaVersion` recognized (v1 currently; future schemas added incrementally)
- All referenced equipment IDs resolve to known Alpaca devices in the active profile, OR explicitly `null` with user acknowledgment
- All referenced filters exist in active profile's filter wheel slot configuration
- At least one capturable instruction reachable from root
- Time-based conditions reference valid astronomical events (`dusk`, `dawn`, `astronomical_twilight_start`, etc.)
- No infinite loops (a `LoopContainer` must have a terminating condition that evaluates to false reachably)
- Equipment slot uses match capability — e.g., `RunAutofocus` requires a focuser slot filled

Validation failures return 422 with detailed errors per failing instruction path.

### 38.6 Template variable system

Inherits NINA's syntax:

**Filename templates** (per §37 wizard, screen 13):
- `$$TARGETNAME$$`, `$$FILTER$$`, `$$EXPOSURETIME$$`, `$$DATE$$`, `$$DATETIME$$`, `$$DATEMINUS12$$`, `$$SENSORTEMP$$`, `$$FRAMENR$$`, `$$IMAGETYPE$$`, `$$BINNING$$`, `$$GAIN$$`, `$$OFFSET$$`

**Sequence template variables** (for `templates/` files that get instantiated against a user-picked target):
- `{{target_name}}`, `{{target_ra}}`, `{{target_dec}}`, `{{target_rotation}}`
- `{{integration_minutes}}`, `{{frames_per_filter}}`
- `{{filter_set}}` (a named filter combination from the profile, e.g., "LRGB" or "SHO")
- Substituted server-side at `POST /api/v1/sequences/templates/{name}/instantiate`

### 38.6.1 Filename template — sanitization + empty-token rules

ARA applies consistent rules to every `$$TOKEN$$` substitution to keep filenames safe across Linux/macOS/Windows filesystems + downstream tools (PixInsight, Siril) + cross-share Windows mounts.

**Illegal character handling.** The following characters are illegal on at least one common target filesystem and are unconditionally replaced with `_`:

```
/  \  :  *  ?  "  <  >  |
```

Plus: leading/trailing whitespace stripped; consecutive `_` collapsed to one; ASCII control chars (0x00–0x1F) replaced; non-printable Unicode replaced. Result is safe for ext4 (server), APFS/HFS (Mac WILMA), NTFS (Windows shares), and ZFS observatory NASes.

Examples:
- Target `"NGC 7000"` → `NGC_7000` (space kept; some users prefer underscores everywhere — see §38.6.2 user preference below)
- Target `"M27 / Dumbbell"` → `M27___Dumbbell` (slash replaced)
- Target `"C:Nebula"` → `C_Nebula` (colon replaced — would break Windows share path)
- Filter `"Hα"` → `H_` (non-ASCII alpha replaced; user can rename filter in profile to `Ha` for cleaner naming)

**Empty / null token policy.** Tokens that resolve to no value get an explicit placeholder rather than disappearing — keeps the filename structure consistent across captures and avoids accidental collisions:

| Token | Empty/null placeholder |
|---|---|
| `$$SENSORTEMP$$` (camera without cooler) | `noTemp` |
| `$$FILTER$$` (OSC camera or no filter wheel) | `noFilter` |
| `$$GAIN$$` (camera doesn't report) | `noGain` |
| `$$OFFSET$$` (camera doesn't report) | `noOffset` |
| `$$BINNING$$` (driver doesn't report) | `1x1` (sensible default; matches Alpaca spec) |
| `$$TARGETNAME$$` (no target set, e.g., Live View → Save Current) | `unnamed` |
| `$$IMAGETYPE$$` (always set by sequencer; capture-without-context = `LIGHT`) | always present |
| `$$EXPOSURETIME$$` | always present (zero exposure = bias; rendered `0s`) |
| `$$DATE$$` / `$$DATETIME$$` / `$$DATEMINUS12$$` | always present (UTC per §31.5) |
| `$$FRAMENR$$` | always present (sequencer-managed) |

Placeholder strings (`noTemp`, `noFilter`, etc.) are not localized; English ASCII for forever-stable filenames.

**Path length cap.** Total path (directory + filename + extension) capped at **200 characters**. Windows file shares historically capped at 260; staying under 200 leaves margin for share-mount prefixes (`\\server\share\path` adds ~30 chars typical). When approaching the cap, ARA truncates components in this priority order (preserving file uniqueness):

1. Frame number suffix preserved at all costs (uniqueness)
2. Date/time stamps preserved (chronological ordering)
3. Filter / exposure / temp truncated last (acquisition context)
4. `$$TARGETNAME$$` truncated FIRST when truncation needed (user-supplied; usually has fluff)

Example: a 250-char path with a verbose target name collapses to ~190 chars by truncating `$$TARGETNAME$$` from `Andromeda_Galaxy_M31_NGC224_Bortle4_Backyard_2026` to `Andromeda_Galaxy_M31_NGC224_Bortle4_...`.

Truncation emits a one-time WS event `frame.filename_truncated` (severity: warning) per session so the user knows their template is borderline.

**Validation at sequence start.** The sequencer parses the active filename template before the first capture and validates:
- All referenced tokens exist in the canonical list (unknown tokens → 422 with `code: "unknown_template_token"`, body: `{"unknown_tokens": ["$$BADTOKEN$$"]}`)
- Required tokens for uniqueness present: at least one of `$$FRAMENR$$` / `$$DATETIME$$` MUST be in the template (otherwise sequential frames overwrite each other; 422 with `code: "template_lacks_uniqueness_token"`)
- Estimated worst-case length with typical token values under 200 chars (warning, not error)

Failed validation blocks sequence start; user sees the error in the Sequencer panel with a [Fix template] link to the per-profile setting.

**Case preservation.** Token values pass through with original case (no auto-lowercasing or uppercasing). Filter names like `Ha`, `OIII`, `SII` retain their case as the user defined them in the profile.

### 38.6.2 User preference: spaces in filenames

By default, ARA preserves spaces in `$$TARGETNAME$$` (sanitization only replaces illegal chars). Users who want strictly-no-spaces (Linux command-line workflows, scripts that don't quote) can opt into a profile setting:

- `filenames.replace_spaces_with_underscores` — default `false`
- When `true`: spaces in `$$TARGETNAME$$` substitutions become `_` at the same step as illegal-char replacement

§61 search registry entry: `filenames.replace_spaces` — keywords: `underscore filenames, no spaces, replace spaces in filenames, snake case files`.

### 38.6.3 §14.1 integration test cases (added)

- `template_substitution_replaces_illegal_chars_with_underscore`
- `template_substitution_collapses_consecutive_underscores`
- `template_empty_sensortemp_emits_noTemp_placeholder`
- `template_empty_filter_emits_noFilter_placeholder`
- `template_path_over_200_chars_truncates_targetname_first`
- `template_truncation_emits_filename_truncated_ws_event_once_per_session`
- `template_with_unknown_token_returns_422_at_sequence_start`
- `template_lacking_framenr_and_datetime_returns_422`
- `template_with_targetname_containing_unicode_normalizes_to_ascii_safe`

### 38.7 Bundled starter templates (initial set)

Ship 3 templates with the `openastroara-server` .deb at `/opt/openastroara/templates/`. Templates cover the DSO + comet imaging workflows ARA supports (per §18.J):

| Template | Use case |
|---|---|
| `lrgb-dso.json` | LRGB on a DSO — luminance + RGB filters, dither cadence, auto-focus on temp change |
| `narrowband-shoo.json` | SHO narrowband — Hα, OIII, SII filters with longer exposures |
| `comet.json` | Comet capture — shorter sub-exposures (60–120 s typical) to limit comet-motion smearing, no per-frame guiding correction for comet motion yet (deferred — see the `P1`–`P5` issue backlog). User points at a comet from the §36.9 catalog. |

No lunar / planetary templates here — the still-imaging template set is DSO + comets (§18.J); planetary capture is a different engine entirely (§77), and its sequencer clip plans arrive with §77 P5, not as templates in this set. Each template uses placeholder target slots. User picks target via WILMA's "Apply Template" → "Pick Target" flow, which calls `POST /api/v1/sequences/templates/{name}/instantiate` with the target details.

### 38.8 Schema evolution policy

- ARA ships `openastroara-sequence-v1` (NINA-compatible)
- Backwards-compatible additions within v1 (new optional fields) are allowed; ARA bumps a `protocol_minor` in `/api/v1/server/info` and clients respect missing-field defaults
- Breaking changes go to `openastroara-sequence-v2` — server reads both, writes current; user-managed migration only if they want new v2-only features
- Schema version is independent from API version and from app version

### 38.9 WILMA sequence editor essentials (Phase 12)

- Tree view of: Sequence → Targets → Containers → Instructions
- Drag-drop reordering within a level
- Per-instruction editor pane on the right when selected
- Validation runs live as user edits; warnings shown inline
- "Push to Pi" button (validates + uploads + tracks server id)
- "Run Now" button (push + start; shortcut)
- "Apply Template" entry point in the sequence picker
- "Import from NINA" entry point in the same picker
- Local draft auto-save every 30 seconds to WILMA app data
- Conflict resolution: if WILMA's draft diverges from Pi's saved version, prompt user [Keep Local] / [Keep Pi] / [View Diff]

---

## 39. Calibration frames + session-metadata-driven auto-flats

ARA preserves NINA's separate `Light`/`Dark`/`Bias`/`Flat` instruction types and adds a workflow unique to ARA: **automatically generate a flat (or dark) sequence that matches the exact equipment state of a past imaging session.** Filter, focus position, rotator angle (CAA), gain, offset, cooler target — all replayed from the session's recorded metadata.

### 39.1 Frame types and instructions

Sequence instruction types (all inherited from NINA verbatim per §38):

| Instruction | Purpose |
|---|---|
| `TakeManyExposures` (light frames) | Standard imaging captures during a session |
| `TakeDarkExposures` | Dark frames at specified exposure + gain + temp |
| `TakeBiasExposures` | Bias frames (shortest possible exposure, shutter closed) |
| `TakeFlatExposures` | Flat frames at user-specified exposure |
| `FlatPanelFlats` | Coordinates with flat panel: turn on, set brightness, capture flats per filter, turn off |
| `DarkLibraryInstruction` | Builds a dark library across a matrix of (exposure × gain × temp) tuples |
| `SkyFlats` | Captures sky flats during twilight using auto-exposure to target ADU |

### 39.2 Calibration philosophy: capture-only

ARA Core captures calibration frames and writes them to disk with rich FITS headers. ARA Core does **not** apply calibration during capture (no live dark subtraction, no live flat division). Calibration is the responsibility of the user's post-processing tools (PixInsight, Siril, GraXpert, AstroPixelProcessor, etc.) which read the FITS headers to match calibration frames to lights.

Rationale: applying calibration at capture-time doubles disk usage, locks the user into a calibration strategy chosen at capture-time, slows the imaging cadence, and removes the user's ability to re-calibrate with improved master frames later. NINA does not do this either; ARA matches that behavior.

### 39.3 Session metadata (the foundation for matching flats)

Every captured frame's FITS header includes the complete equipment state at capture time:

| FITS keyword | Meaning |
|---|---|
| `DATE-OBS` | UTC capture start |
| `INSTRUME` | Camera name (Alpaca-reported) |
| `FILTER` | Filter slot name |
| `FOCUSPOS` | Focuser absolute position |
| `ROTANG` | Rotator angle (degrees) — the "CAA" |
| `SET-TEMP` | Cooler target temp (°C) |
| `CCD-TEMP` | Achieved sensor temp (°C) |
| `AMBTEMP` | Ambient temp from weather (if connected) |
| `HUMIDITY` | Ambient humidity from weather (if connected) |
| `EXPTIME` | Exposure duration (s) |
| `GAIN` | Sensor gain |
| `OFFSET` | Sensor offset |
| `XBINNING` / `YBINNING` | Binning |
| `OBJECT` | Target name (from sequence) |
| `OBJCTRA` / `OBJCTDEC` | Mount RA / Dec at readout (J2000; see `EQUINOX`) — what NINA writes too |
| `OBJCTROT` | Target rotation angle |
| `IMAGETYP` | `LIGHT` / `DARK` / `BIAS` / `FLAT` |
| `SESSIONID` | UUID linking to Pi's session database row |
| `FRAMENR` | Frame number within the session |
| `SITELAT` / `SITELON` / `SITEALT` | Observatory location |

Pi-side session database (SQLite) mirrors this data in queryable form for cross-session analytics:

```sql
CREATE TABLE sessions (
  id TEXT PRIMARY KEY,
  profile_id TEXT,
  started_at TIMESTAMP,
  ended_at TIMESTAMP,
  target_name TEXT,
  target_ra REAL,
  target_dec REAL,
  target_rotation REAL,
  rotator_angle REAL,
  total_frames INT,
  notes TEXT
);

CREATE TABLE frames (
  id TEXT PRIMARY KEY,
  session_id TEXT REFERENCES sessions(id),
  fits_path TEXT,
  captured_at TIMESTAMP,
  image_type TEXT,
  filter TEXT,
  focus_pos INT,
  rotator_angle REAL,
  set_temp REAL,
  ccd_temp REAL,
  ambient_temp REAL,
  exposure_seconds REAL,
  gain INT,
  offset INT,
  binning TEXT
);
```

### 39.4 Session library API

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/sessions` | List sessions (id, target, date, frame count, filters used) |
| `GET` | `/api/v1/sessions/{id}` | Full session metadata + summary stats |
| `GET` | `/api/v1/sessions/{id}/frames` | List frames within the session |
| `GET` | `/api/v1/sessions/{id}/calibration-suggestions` | Server analyzes session and returns a suggested calibration sequence (flats per filter, darks for the session's exposures, bias) |
| `POST` | `/api/v1/sessions/{id}/generate-flat-sequence` | Server constructs a `TakeFlatExposures` sequence matching this session's equipment state, returns the sequence JSON (user can review + push + run) |
| `POST` | `/api/v1/sessions/{id}/generate-dark-sequence` | Same, for darks |

### 39.5 "Capture matching flats from session" workflow (the killer feature)

User flow in WILMA:

1. Open the **Image Library** tab → list of past sessions, grouped by target + date
2. Pick a session → details page shows frame counts per filter, total integration, equipment used
3. Click **[Capture Matching Flats]** button
4. Server analyzes the session and returns a suggested flat sequence. **Because the server recorded the per-filter equipment state during the session, it physically commands the equipment back to those exact positions before capturing flats** — no manual reconfiguration required:

   ```
   For each filter used (L, R, G, B, Hα):
     1. Filter wheel: rotate to the same slot used during the session
     2. Focuser: move to the focus position recorded for THAT filter in
        the session (focus often differs per filter — server pulls the
        right value from the session's per-frame metadata)
     3. Rotator (CAA): slew to the same angle used during the session,
        so dust mote shadows align with the lights
     4. Cooler: set target to the session's SET-TEMP and wait for
        stabilization (subject to ambient limits — see §39.6)
     5. Camera: configure same gain, offset, binning
     6. Flat panel: turn on; two test frames solve the exposure and panel
        brightness for `flat_target_percent` (default 50%) of the camera's
        MaxADU (median of the central area), then capture 30 flat frames
     7. Flat panel: turn off
   Mount can stay parked or wherever — flats don't depend on sky position
   ```

   The result: a flat library that calibrates the original lights exactly, because every optical-train variable that affects vignetting and dust shadows (filter, rotation, focus distance) is identical between lights and flats.
5. WILMA displays the suggested sequence for review with any **warnings**:
   - "Session sensor temp was −10°C; current cooler achievable max is −3°C — flats will be captured at −3°C instead (post-processing tools may show minor calibration noise)"
   - "Rotator angle differs from current position by 47° — will rotate before flat capture"
   - "Filter wheel position for 'OIII' was slot 3; current slot 3 is 'SII' — please verify filter wheel hasn't been reconfigured since the session"
6. User confirms (or adjusts) → sequence pushed to Pi → runs
7. Captured flats are tagged with `SESSIONID` matching the original lights, plus a sidecar JSON noting "calibration-for-session: <id>"

### 39.6 Temp mismatch handling

The cooler-temp problem the user flagged is real: a session at −10°C in winter (ambient 5°C, delta 15°C) cannot be exactly replicated in summer (ambient 30°C, cooler max delta ~30°C → achievable target ~0°C).

Strategy:

- Server queries the camera's reported cooler capability (typically max delta below ambient, ~30-40°C for most CMOS cameras)
- Computes whether session's `SET-TEMP` is achievable at current ambient
- If not: warn user, offer:
  - **[Use closest achievable temp]** (recommended) — flats at the new temp; FITS header records both target and achieved
  - **[Wait until conditions allow]** — sequence scheduled for early morning when ambient is coolest, or deferred
  - **[Cancel — capture flats during the next imaging session instead]**
- The achieved temp is recorded in `CCD-TEMP` regardless; post-processing tools will handle the mismatch (they may warn the user, but most modern stacking pipelines handle small temp deltas gracefully)

### 39.7 Auto-flats at dusk (during a session)

Inherits NINA's `FlatPanelFlats` instruction. Typical sequence structure:

```
Container: Tonight's Session
  Instructions:
    - WaitForTimeOf(astronomical_dusk)
    - Container: Lights
        - TakeManyExposures (× target1, all filters)
    - WaitForTimeOf(astronomical_dawn)
    - Container: Flats
        - FlatPanelFlats (× each filter used tonight, 30 frames each)
```

Server-side `FlatPanelFlats` reads which filters were used in the session (live), automatically generates the flat captures for each.

### 39.8 Dark library auto-generation

Inherits NINA's `DarkLibraryInstruction`. User defines a matrix:

```json
{
  "type": "DarkLibraryInstruction",
  "exposures": [30, 60, 120, 300, 600],
  "gains": [0, 100, 200],
  "temps": [-10, -5, 0],
  "framesPerCombination": 50
}
```

Server captures `5 × 3 × 3 × 50 = 2,250` dark frames over many hours (typically a moonless or cloudy night when imaging is impossible anyway). Stores at `/var/lib/openastroara/calibration/darks/`.

### 39.9 Calibration library storage on Pi

Calibration frames live in the frame store beside the lights, named by the profile's filename
template like every other frame. Calibration generated for a session carries that session's
target and observing night, so with the default template it lands next to the lights it
calibrates:

```
<store>/<target>/<night>/
├── Light/
├── Flat/     (per filter, at the lights' rotator angle)
├── Dark/     (per exposure + gain, at the lights' temperature)
└── Bias/     (per gain + offset + binning)
```

Matching runs on the catalog (`frames` rows carry filter, exposure, gain, offset, binning,
temperature, cooler set-point and rotator angle), not on folder names; the FITS headers carry
the same values for external post-processing tools.

### 39.10 Calibration library browsing in WILMA

Settings → Calibration Library:

- Tab per frame type (Darks / Bias / Flats)
- Browseable table: filter / exposure / gain / temp / rotator / focus / count / date
- "Verify integrity" button (read FITS, check for corruption)
- "Match to session" — reverse direction: pick a session, see which calibration frames in the library match it
- "Export" — download a tarball of selected frames to WILMA for use in PixInsight etc.
- "Delete" — remove old/superseded frames
- Storage usage indicator + auto-prune option (e.g., "keep latest 30 days, prune older if >50 GB")

### 39.11 Comparison to ASIAir / NINA / SharpCap

| Capability | ASIAir | NINA | ARA |
|---|---|---|---|
| Light/Dark/Bias/Flat as sequence types | Yes | Yes | Yes |
| Apply calibration at capture | No | No | No (capture-only philosophy) |
| Auto-flats at dusk with flat panel | Yes | Yes (FlatPanelFlats) | Yes (inherited) |
| Dark library auto-generation | Limited | Yes (DarkLibraryInstruction) | Yes (inherited) |
| Session metadata recorded in FITS | Yes | Yes | Yes (richer — full equipment state) |
| **Generate flats matching a past session** | **Yes** | **No** | **Yes (ARA-native feature)** |
| Library browsing UI | Limited | Sequencer view | Rich (Settings → Calibration Library) |

The "matching flats from past session" is genuinely a unique-to-ARA improvement over NINA, inspired by ASIAir's workflow.

---

## 40. Captured-image library workflow

WILMA's Image Library tab is the user's window into everything the Pi has captured. Frames are organized by session (the user's mental unit) and cross-indexed by target (so multi-night, multi-year projects line up perfectly). Available on desktop with full UX, on mobile with view-only UX (per §41).

### 40.1 Frame storage on Pi (recap)

Per §29 + §39: FITS frames live at the configured save path (USB drive recommended) at `<save-path>/captures/<session-id>/<target>/<filter>/<frame>.fits`. Sidecar previews at `<frame>.preview.jpg`. Metadata indexed in Pi-side SQLite `frames` table (see §39.3).

### 40.2 Preview tiers

Server generates two JPEG previews per captured FITS:

| Preview | Resolution | Size | Purpose |
|---|---|---|---|
| `<frame>.thumb.jpg` | Max 480×360 | ~50 KB | List views, dashboard tiles, search results |
| `<frame>.preview.jpg` | Native sensor resolution, quality 90 | ~3-8 MB | Full pinch-to-zoom pixel peep on mobile + desktop |

Both generated server-side at capture time (per §28.5 / §39 — already in the capture pipeline). Stretched per the user's profile-default stretch setting (see §65 for the full stretch palette, defaults policy, manual-stretch sliders, and cache strategy). Alternative stretches are available on demand via `?stretch=` on the preview endpoint (§65.6) and via the frame viewer's stretch picker (§65.9).

### 40.3 API endpoints

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/sessions` | List sessions (id, target, date, frame count, total integration, filters used) |
| `GET` | `/api/v1/sessions/{id}` | Full session metadata |
| `GET` | `/api/v1/sessions/{id}/frames` | List frames in session, filterable by frame type / filter / rating |
| `GET` | `/api/v1/frames/{id}` | Single frame metadata |
| `GET` | `/api/v1/frames/{id}/thumb` | Tiny JPEG (for lists) |
| `GET` | `/api/v1/frames/{id}/preview` | Full-resolution JPEG (for pixel peep). Accepts `?stretch=` + manual params per §65.6 |
| `GET` | `/api/v1/frames/{id}/fits` | Original FITS file (full bytes, large) |
| `PATCH` | `/api/v1/frames/{id}` | Update rating, tags, notes |
| `DELETE` | `/api/v1/frames/{id}` | Delete frame (FITS + previews + DB row) |
| `POST` | `/api/v1/frames/bulk` | Bulk operations (multi-rate, multi-tag, multi-delete) |
| `GET` | `/api/v1/targets` | Roll-up by target: cumulative integration time, sessions count, filter breakdown |
| `GET` | `/api/v1/targets/{name}/sessions` | List all sessions that imaged a given target |
| `POST` | `/api/v1/targets/{name}/resume` | Create a new sequence template seeded from the most-recent session's plate-solve + rotator + filter usage (per §40.6) |

### 40.4 Image Library tab UI (desktop)

```
┌──────────────────────────────────────────────────────────────┐
│  Image Library                                                │
│  [By Session ▼]  [▼ All filters]  [⭐ Any rating]  [🔎 Search] │
│  ────────────────────────────────────────────────────────────  │
│  ▼ 2026-05-18 — M42 Orion Nebula (Backyard Texas)              │
│    4h 12min total · L:48 R:32 G:32 B:32 (144 frames)           │
│    [Capture Matching Flats]  [Resume Target]                   │
│                                                                │
│    ┌──┐┌──┐┌──┐┌──┐┌──┐┌──┐┌──┐┌──┐                            │
│    │  ││  ││  ││  ││  ││  ││  ││  │   ... 144 thumbnails       │
│    └──┘└──┘└──┘└──┘└──┘└──┘└──┘└──┘                            │
│                                                                │
│  ▼ 2026-05-12 — NGC 6188 Fighting Dragons (Backyard Texas)    │
│    2h 30min total · Hα:30 OIII:30 SII:30 (90 frames)          │
│    [Capture Matching Flats]  [Resume Target]                   │
│    ...                                                         │
└──────────────────────────────────────────────────────────────┘
```

- **Group toggle**: [By Session] / [By Target] / [By Date]
- **Filter pills**: filter band, frame type (Light/Dark/Bias/Flat), rating
- **Search**: target name, filter, date range, free-text in notes
- **Per-session row**: [Capture Matching Flats] (§39.5) and **[Resume Target]** (§40.6)
- **Thumbnail strip**: tap any → full frame viewer

### 40.5 Frame viewer (desktop + mobile)

```
┌──────────────────────────────────────────────────┐
│  M42_L_2026-05-18T22:14:32_120s.fits      ⭐⭐⭐⭐  │
│  ──────────────────────────────────────────────  │
│                                                  │
│       [full preview image, pinch/scroll to zoom] │
│                                                  │
│  ──────────────────────────────────────────────  │
│  Exposure: 120s  Gain: 100  Offset: 50           │
│  Filter: L       Bin: 1×1                        │
│  HFR: 1.42       Stars: 487                      │
│  Median ADU: 1284   Background: 1102             │
│  Sensor temp: −10.0°C  Focus: 14820 steps        │
│  Captured: 2026-05-18 22:14:32 UTC               │
│                                                  │
│  Notes: [...]                                    │
│  Tags: [good_seeing]                             │
│                                                  │
│  [Rate]  [Tag]  [Open in App]  [Show in Folder]  │
│  [Download FITS]  [Delete]                       │
└──────────────────────────────────────────────────┘
```

- Pinch-to-zoom + pan on desktop (trackpad gestures) and mobile (touch)
- Full-resolution JPEG preview by default; **[Download FITS]** pulls original 50MB file
- **[Open in App]** invokes OS file-association (system "open with" → PixInsight / Siril / GraXpert / etc. based on user's default FITS handler)
- **[Show in Folder]** opens the file's location in Finder/Explorer (desktop only)
- 0–5 star rating; free-text tags; optional notes
- HFR / star count / median ADU shown inline (read from the session DB, originally computed server-side at capture time)

### 40.6 "Resume Target" workflow — multi-year project alignment

Critical for users building up integration on a target across months or years. The button on the per-session row in the library:

1. User picks a target with prior history (e.g., M42 with 4 sessions over 18 months)
2. WILMA calls `POST /api/v1/targets/M42/resume`
3. Server returns a **new sequence draft** pre-configured to align exactly with the most-recent session:
   - Plate-solve target = recorded center RA/Dec from that session
   - Rotator angle = recorded ROTANG from that session
   - Filter list = filters historically used (sorted by frequency)
   - Exposure / gain / offset defaults = pulled from that session
   - Profile reference = same equipment expected (warn if profile has changed substantially)
4. User reviews + tweaks (add/remove filters, change exposure count) → [Save] / [Run]
5. When the sequence runs, the **§28 recovery flow runs in reverse**: mount slews to target, plate-solves to the *recorded* RA/Dec/rotation (not just "close enough"), refines until within tight tolerance (default 30 arcsec position, 0.5° rotation — half the recovery defaults), then begins capturing
6. New frames written with `OBJECT` matching the target name, so they roll up into the same per-target aggregate

This is what makes "come back in 3 years and add more data" work: the rotator and plate-solve solution are reproducible because we recorded them precisely.

### 40.7 Auto-rating + HFR drift detection (the "clouds, not focus" pattern)

Server analyzes HFR and star count after each frame:

**Auto-rating (per-frame, inherited from NINA logic):**
- HFR > profile threshold (default 2× session-median) → frame rated 1⭐ (auto-reject suggested)
- Star count < profile threshold → rated 1⭐
- Median ADU below floor (severely underexposed) or above ceiling (saturation) → rated 2⭐
- Otherwise → rated 3⭐ by default; user upgrades to 4⭐/5⭐ if they pixel-peep and like it

**Pattern detection (ARA-native — flagged "clouds, not focus"):**
After each autofocus completes, server tracks:
- Frame immediately post-AF: HFR
- N consecutive subsequent frames: HFR
- If pattern emerges (good HFR → degraded HFR → AF retriggers → good HFR → degraded HFR again, within a short window), pattern is `cycling_degradation`
- Queue notification: *"Autofocus completed twice in 12 minutes but HFR degrades immediately after each focus run — likely transient clouds or seeing, not a focus mechanism issue. Check sky conditions."*
- Optional: pause the sequence after N consecutive bad frames (configurable in safety policies §35; default off)
- Bad frames during the cycle are auto-rated 1⭐ for post-processing rejection

### 40.8 Bulk operations

Multi-select frames via Shift+Click (desktop) or long-press + tap (mobile):
- **Rate selection** — set 0-5 stars on all
- **Tag selection** — add/remove tags on all
- **Delete selection** — confirm + remove from disk + DB
- **Download FITS for selection** — zip + download to WILMA
- **Export** — copy to a folder picked by the user (desktop only; on mobile this is "Save to Files" or share sheet)

### 40.9 Storage management

- Per-session row shows total disk used
- Filter view: "Show only frames > 30 days old, < 3⭐ rating" → bulk-prune candidates
- Auto-prune policy (Settings → Storage on the Pi): never / weekly / monthly, with rules ("delete frames < 2⭐ older than X days, never delete frames marked 4⭐+")
- All destructive operations confirm + are logged

---

## 41. Mobile companion mode (iOS / Android)

**Scope status: built (#1772). Store distribution is deferred.** iOS and Android builds can be side-loaded from a local build (CI compiles both, unsigned, but publishes no installable build). Store distribution is still deferred (see the `P1`–`P5` issue backlog per §18.G): it needs funded Apple Developer and Play Console accounts, signing and a per-platform review workflow. The server API surface (WebSocket event shapes, single-client policy semantics, mDNS discovery, GPS-push endpoint, emergency-stop authentication-free semantics) already covers this section, so no server change is needed.

**Companion Mode is Simple Mode on a phone.** It is not a second app, a second shell or a reduced desktop client. On an iPhone or Android phone, Ara opens straight into Simple Mode (the Simple shell, DESIGN.md "Simple Mode: Image First"). There is no toggle, and there is no way into Standard Mode. Simple Mode has one layout on every device, designed for the phone (§41.3), so everything it does on a tablet or a computer looks and works the same way on the phone: the same sections, the same Stop hold, the same message pills, the same night colours.

### 41.1 What the phone does

| Capability | Notes |
|---|---|
| Connect to the rig (mDNS discovery, no auth per §67) | Same first-run flow as desktop (§30), laid out for the phone |
| **Setup wizard** | Same wizard as desktop (§37), laid out for phone screens, so a new rig can be set up from the phone alone |
| **Location and time push** | When the rig reports no recent time sync, a question pill (Not now, Send) offers the phone's location and time (§31, §41.5). Not now holds until the next session |
| **Sky Atlas + Tonight's Sky + Simple search** | The embedded Stellarium Web Engine planetarium (§36); Simple search finds sky objects, Simple Settings, modes and imaged targets |
| **Every Simple Mode section** | Preview, Focus, P.A., Guider, Plan and Calib. (the menu button's words), and the device windows, reachable on the phone: behind the strip's Gear button upright, as icons in the banner sideways, each a 44 px target |
| **Preflight and Image this** | Preflight runs step by step; **Image this** on a target in the Sky Map or the Sky Album opens Plan with it |
| **Checking a running night** | The plan square, the latest frame, the pills and pause/stop on one screen; Monitor (#1724) as the read-only view. The menu holds every mode and page. The screen stays awake only while Monitor shows |
| **Frame viewing** | Pinch to zoom the latest frame; HFR, star count and temperature as Simple Mode shows them |
| **Emergency Stop** | The 60 px STOP, visible and holdable (2 s) from every section, including Monitor, and beside every open panel; same flow as desktop (§35.3). Only on first run, before any rig has ever been connected, it is drawn disabled in the same place, next to the "Rig not connected" banner (board pick, 2026-11-12). After a dropped link, or while planning offline, it stays enabled and answers a press as under DESIGN.md "No rig connected" |
| **Safety alarm** | Simple Mode's alarm (`safety.unsafe`, §35.5) with sound and vibration on a phone; Emergency Abort (a 2 s hold with the same fill as STOP, board pick 2026-11-12) or Silence |
| **Ara sheet and Simple Settings** | Change rig and profile, versions (the Ara button in the strip); Storage and Logs & bug report under Settings › Rig |
| **Plate-solve and autofocus** | The Focuser window has the Autofocus controls. The profile's plate-solve and autofocus settings are in All settings, behind the gear, on the same pages as in Standard Mode (record 0027) |

### 41.2 What the phone does not do

The sequence editor and sequence templates are absent, not blocked: Simple Mode never reaches them, so no phone surface mentions them and nothing redirects to the desktop. There is no Switch look button, no Experimental toggle, no "polite modal", no clipboard link to the desktop and no tab bar. Image library and FITS download go no further than Simple Mode already shows.

### 41.3 Mobile-specific behaviour

- **One switch.** `companionModeProvider` is true when the platform is iOS or Android and the view's shortest side is under 600 logical px. The shortest side is used so rotation never flips it. When it is true, "Simple Mode is showing" is true whatever the saved look says, and nothing is written. Tests override the provider.
- **One layout on every device (maintainer, 2026-12-24: "rebuild simple mode so it matches the phone version on tablet and pc, I want all versions to mirror one another").** Simple Mode has two arrangements, upright and sideways, on phones, tablets and computers alike; the separate layout for wide windows is gone. The upright one is for phones and for tablets that are rotated: it shows while their window is higher than wide. A computer always has the sideways one, in a window of any shape (`phoneIsSideways`).
- **Companion Mode is still a phone's alone.** An iPad or Android tablet (shortest side 600 px or more) and a computer keep Standard Mode behind Simple Mode, and its Switch look button. There is no tablet Companion Mode: what the switch above adds is the rules of this chapter (Simple Mode forced, the location pill, the alarm's vibration), not a layout.
- **Upright and sideways** (DESIGN.md "Simple Mode's layout"): the frame fills the screen and Stop stays in reach. Upright one deck along the bottom has the menu, Sky Map, shutter, settings chip and STOP, and panels are sheets on it. Sideways the device banner is on top and one bar down the right has the same controls with STOP at its foot. Turning a phone never leaves Companion Mode.
- **No popups.** Simple Mode's no-popups rule applies unchanged: questions and results are message pills, confirmations sit inline in the block that owns them, combo boxes open in place. This replaces full-screen modals.
- **Targets** are at least 44 px tall; text follows the user's size from 1x to 2x with nothing cut short, in English and Brazilian Portuguese.
- **Background caveat.** iOS suspends backgrounded apps harder than Android. On return to the foreground the app refreshes the rig state from the REST snapshot before showing live values, so nothing stale is shown. Tablets and computers read the same snapshot on a return (#2502). After a sleep or a lost link each device's last status counts as old ("Reading…", blue dot; "Last known" in Monitor) until that device answers. When a read fails meanwhile, the device is asked again 1.5 s later, at most twice, and then by its normal poll. A window that only lost the focus keeps its values. The faults, the open issues, the newest frame, the builds and the run stay as they were until their own answer replaces them.
- **Deferred:** push notifications (Firebase Cloud Messaging on Android, APNs on iOS, only between the app and the rig, no third-party telemetry path; the first mobile release uses in-app pills only), wake-from-notification to a frame, the Apple Watch and Wear OS app, and store distribution.

### 41.4 Shared Flutter codebase, one switch

```dart
// pseudocode
final companion = (Platform.isIOS || Platform.isAndroid) && view.shortestSide < 600;
final simpleShowing = companion || simpleModePreference; // companion forces Simple Mode
```

There is no `CompanionShell`: every device runs Simple Mode's one shell, and the switch adds only what a phone alone needs, so a fix to Simple Mode reaches all of them. Shared with the desktop client: the API client (generated from OpenAPI), Riverpod providers, the WebSocket connection and event handlers, saved-server state (no auth tokens per §67; the storage layer is reserved for future remote-access tokens) and the common widgets.

### 41.5 Phone-only entry point

- **First-launch location and time.** If the rig reports no recent time sync and the client is in Companion Mode, a question pill offers to send the phone's location and time, with the lookup and push Simple Mode's site fill from this device's GPS uses. It matches the "give the rig a clock and go" use case. It is a pill, never a modal.
- **Deferred:** wake-from-notification to the live frame view ("Frame 47 captured" opens that frame), with push notifications (§41.3).

### 41.6 Versioning + acronym

WILMA (Windows / iOS / Linux / Mac / Android) is preserved. iOS and Android phones run Companion Mode, which is Simple Mode (§41.3). Windows, macOS, Linux and tablets run the client with Standard Mode behind Simple Mode, in Simple Mode's same layout.

---

## 42. Hardware fault recovery (per-equipment)

Distinct from §28 (server crash recovery). This section covers per-equipment "something went wrong while the server was running" handling: camera disconnects mid-exposure, mount loses tracking, focuser stalls, EFW jams, dew heaters fail, etc. Most of this logic is preserved from NINA; this section documents what's preserved + the few ARA-native additions (switch value-tolerance, dew detection, hot-reconnect).

### 42.1 Retry-then-action pattern (universal)

Every fault uses the same flow:

```
Fault detected
   ↓
Retry N times with exponential backoff (default: 3 attempts, 5s/15s/30s)
   ↓ all retries failed
   ↓
Execute fault's configured action per profile
   ↓
   Continue   = log, keep going (use for benign / informational faults)
   Notify     = queued WebSocket event, sequence continues
   Pause      = sequence pauses at next safe point, equipment stays connected, user resumes manually
   Abort+park = abort the sequence and park (camera abort, guider stop, mount park, etc.)
```

Per-fault action is configurable in profile safety policies (§35 extension), with the defaults below.

### 42.2 Fault matrix

| Fault | Detection | Default action | Notes |
|---|---|---|---|
| Camera disconnect / capture error mid-exposure | Alpaca connection error or capture timeout | Reconnect → Pause if persistent | In-flight frame lost; next frame retries |
| Camera cooling failure (set temp not reached after timeout) | `CCDTemp` vs `SetCCDTemperature` drift > 5°C for > 5 min without closing by ≥0.5°C (an active descent restarts the window, #1210) | Notify | Don't abort — user may want to image at warmer temp |
| Camera dew heater unexpectedly OFF | Alpaca `DewHeaterPower` queried, expected vs reported | Re-command ON → Notify if still off | Camera-integrated heaters only |
| Mount loses tracking | Alpaca `Tracking = false` unexpectedly during exposure | Re-enable → Pause if rejected | Common cause of trailed stars |
| Mount slew error / refuses command | Alpaca slew returns error or doesn't complete | Retry → Abort + park | May indicate physical obstruction |
| Mount unexpected park / disconnect | Alpaca connection lost or mount auto-parks | Reconnect → Abort + park if persistent | Cable disconnect is most common |
| Focuser stalls | Commanded position not reached within timeout | Retry → Notify | Common in cold weather (lubricant viscosity). Backlash is not re-measured: moves land from above through a 1.5× overshoot (§59.7) |
| **EFW (filter wheel) jam / position not reached** | Commanded slot not reached within timeout | Retry → Notify | User must intervene physically |
| Rotator (CAA) runaway / position drift | Reported angle differs from commanded > tolerance (default 0.5°) | Re-issue → Notify | Mechanical issues |
| Guider (PHD2): loses calibration | PHD2 calibration-failed event | Recalibrate → Pause if persistent | Common after meridian flip |
| Guider (PHD2): loses guide star | PHD2 star-lost event for > 30s | Pause (the light in progress stops and is taken again; a dark or bias finishes) → wait for recovery (clouds passing) → after 3 min, probe the guide frame once a minute (`get_star_centroids`); stars back → stop guiding, re-center by plate solve, restart guiding, resume once guiding has settled (inside `SettleArcsec` for `SettleTimeSec`; the tolerance is in arc-seconds since #2249 and becomes guide-camera pixels with the guide image scale), as a relock does; a failed attempt retries after 5/10/15 min, never parks | Often transient. This is the safety-policy fault for a guided run; a dither that meets the lost star has its own handling in the dither row below. The long-outage half (2026-10-20): a star that returns outside the search box never relocks, so the relock-only resume left the run paused all night. The recovery defers to the safety engine, hands over on any user action, skips the slew below the horizon limit, and the resumed run's flip trigger evaluates on its next tick |
| Guider (PHD2): Dec runs away (#1589) | 10 guide frames in a row with the Dec pulse at (within 5 % of) the largest the run has sent, the Dec distance never shrinking, and ending at least 3x and 1 px above where the streak began (`GuideAxisRunaway`, the polar alignment residual's rule), with PHD2 reporting the tripping frame's Dec pulse cut to its Max Dec Duration (`DecLimited`, so growing pulses in Dec backlash do not count); settle frames count; dithers, star loss or a new calibration restart the streak; while the guider is paused the watch skips its frames, and the resume clears the streak | Stop guiding → `on_guider_lost` → resume once guiding is started again and has settled | A wrong Dec direction after a meridian flip. One trip per guided run. Dec only: RA running away is the mount not tracking. Calibrating again is the user's step (#1716) |
| Guider (PHD2): link down / guide camera dropped | The socket dropped or the ping streak failed (link down); the guider reports `EquipmentDisconnected` for the guide camera | `on_guider_lost` (default `pause_and_retry`) | Same shared path as every other device: the guider publishes `equipment.fault` (`device_type` `guider`, details `link_down` / `equipment_disconnected` / `star_lost` / `dec_runaway`) and the reaction service runs the plan below; the guider service keeps its own recoveries (§63.3 process restart, star-lost re-center) and reports the recovery to the hub, which resumes exactly the runs the reaction paused. A link down while guiding, or a guide camera drop while guiding with a run there (#2169), also stops the light in progress (not saved, not counted), and once the guider is back guiding is started again and must settle before the runs resume and the light is taken again; a start that fails or never settles leaves the runs paused and is tried again after 30 s, 1 min, then every 2 min (one notice, waits out a safety hold) until it works, the user takes the runs or the guider over, or the daemon stops. A guide camera drop is over only when real frames come (a guide step, two different frames of the guider's own loop, a calibration step when no guided run is paused for it, or a guide frame Ara takes to check, after 30 s, 1 min, then every 2 min, with or without a sequence running): the guider's `EquipmentReconnected` is only a hint to check now, and a guider reconnect does not end it, so the runs stay paused until the camera is back too. With no sequence running, the user is told about the drop only if the camera is still gone after 40 s; a run started meanwhile is paused then, and resumes without a guiding start. A guider loss during that restart is waited out like the first, and its recovery restarts guiding again. Darks, bias and flats always finish. The retired `guider.fault_action_taken` event is gone |
| Guider (PHD2): dither timeout | Dither not settled within the settle timeout | Warning, then the next frame starts | A settle timeout is never a reason to pause: no second dither, no pause (2026-11-15, #1894); a lost star or runaway is the star-lost watch's. A dither refused with the star lost waits up to 20 s for it (2026-10-18); one refused because the guider is stopped restarts guiding once (re-centering by plate solve first when guiding has been off for 3 min or more, whatever stopped it: a star loss, a park, or a plan that left guiding off between targets, 2026-10-20) and dithers when that works, and parks the run only when the restart fails; Resume restarts guiding itself. A guider that is calibrating or deliberately paused is never restarted: the run parks with that reason |
| Plate solve failure | After §28.2 retries (3 attempts) | Pause + notify | User can re-frame target or skip |
| ASTAP / Astrometry.net executable crash | Process exit code != 0 | Retry once → Notify | Re-invoke; bad images usually cause this |
| **External dew heater (Alpaca Switch) commanded ON but reporting OFF** (boolean switch) | Switch read-back mismatch | Re-command → Notify if still off | Power-port dew straps |
| **External switch value mismatch** (PWM heater, dimmable flat panel, etc. — value-based ISwitch) | Commanded value vs read-back outside tolerance (default ±5%) | Re-command → Notify | Pegasus PowerBox-style devices |
| **Dew formation suspected** | Pattern: humidity near 100% AND ambient at dew point AND HFR rising gradually (halos forming) | Notify | Advisory only — no auto-abort. User intervention required (wipe optics, enable heaters) |

The guider rows above follow the profile's `on_guider_lost` token (an unknown token falls back to `pause_and_retry`):

| `on_guider_lost` | Plan for a lost star, a link drop or a camera drop |
|---|---|
| `pause_and_retry` (default) | Pause the active runs (adoptable by the safety engine for a lost star only: a parked, stopped guider sends no guide step to resume on) and wait for the guider's recovery; the reaction service then resumes exactly the runs it paused. Nothing recovers: the runs stay paused |
| `skip_target` | Skip the active runs' current instructions (`equipment.fault_action_taken` action `skipped`, `skipped_runs`); nothing is paused |
| `abort_sequence` | Abort the active runs, no park (action `gave_up`, `aborted_runs`) |

With no run active the fault is recorded and broadcast and the action is `notify_only`. A user disconnecting the guider while the episode waits ends it with action `released` and leaves the runs paused. Not applied to the guider: the one-hour linger re-adoption, op-fault escalation, park on abort.

### 42.3 Hot-reconnect on disconnect

When any device disconnects mid-session, ARA Core attempts automatic reconnect with backoff before pausing the sequence:

```
Disconnect detected
   ↓
Attempt 1: reconnect immediately
   ↓ fail
Attempt 2: wait 5s, reconnect
   ↓ fail
Attempt 3: wait 15s, reconnect
   ↓ fail
Attempt 4: wait 30s, reconnect
   ↓ fail
Attempt 5: wait 60s, reconnect
   ↓ fail
Pause sequence + queue notification to WILMA
```

Most disconnects are transient (USB hub hiccup, AlpacaBridge restart, WiFi blip) and recover by attempt 2 or 3.

### 42.4 Switch value tolerance (Alpaca `ISwitch`)

ARA treats Alpaca Switch devices using the full `ISwitch` interface:

- **Boolean switches** (port on/off): fault if commanded state ≠ read-back state
- **Value-based switches** (PWM, dimmable): fault if `|commanded − readBack| > tolerance × range`
  - Default tolerance: 5% of the switch's min/max range
  - Tolerance configurable per switch in profile (some devices have 10%+ inherent noise)
  - Useful for: dew heater PWM, flat panel brightness, focuser temperature setpoint on heated focusers

### 42.5 Fault logging

Every detected fault is logged to the Pi session database:

```sql
CREATE TABLE faults (
  id TEXT PRIMARY KEY,
  session_id TEXT REFERENCES sessions(id),
  detected_at TIMESTAMP,
  equipment_type TEXT,       -- "camera", "mount", "focuser", "efw", "dewheater", etc.
  equipment_id TEXT,         -- Alpaca device id
  fault_type TEXT,           -- "disconnect", "tracking_lost", "value_mismatch", etc.
  details JSON,              -- fault-specific payload
  action_taken TEXT,         -- "retry", "reconnect", "pause", "abort"
  resolved_at TIMESTAMP,     -- null if unresolved
  affected_frames JSON       -- list of frame IDs that may have been impacted
);
```

### 42.6 Fault visibility in WILMA

- **Live**: dashboard equipment chip turns yellow/red on fault detection; tap → fault details modal with retry attempt count, last error message
- **Session library**: per-session fault count badge; tap session → "Faults" tab shows timeline with each fault, action taken, frame impact
- **Image library** (§40): individual frames captured during a fault window are marked with a fault icon overlay (e.g., "captured while mount tracking was lost — likely trailed")
- **Per-fault recommendation**: WILMA shows brief advice ("Mount lost tracking — check cable, weight balance, slew limits")

### 42.7 What's preserved verbatim from NINA

- Backlash compensation algorithm + per-direction step counts
- Focuser temperature compensation curves
- Autofocus retry logic + step pattern
- PHD2 calibration retry semantics
- Plate-solve retry strategy
- Per-instruction retry counts in the sequencer

### 42.8 What's ARA-native

- Switch value-tolerance for PWM/dimmable devices
- Dew formation detection from weather + HFR pattern (§40.7 + this section)
- Hot-reconnect with explicit backoff schedule (NINA had partial; ARA formalizes)
- Per-frame fault flagging in the image library
- Unified retry-then-action pattern across all fault types (NINA varies by subsystem)

---

## 43. Backup + restore

ARA's backup model is **"the USB drive IS the backup unit"** because §29 makes USB storage mandatory and ALL persistent state (profiles, sequences, session DB, calibration library, FITS frames, logs) lives there. The Pi's SD card is disposable.

### 43.1 The portability story

Because everything lives on USB, ARA Core gets a powerful invariant for free: **pull the USB drive out, plug it into a different Pi, and ARA picks up exactly where you left off.** Same profiles, same sessions, same calibration library, same in-flight sequence state.

This makes:
- **Pi replacement** trivial — SD card died? Buy a new one, flash Trixie, `apt install openastroara-server`, plug your USB in, you're back.
- **Field-to-home migration** seamless — image at a dark site on Pi A, drive home, plug the USB into Pi B (your home observatory Pi) for processing without moving files.
- **Hardware testing** safe — try a different Pi or Orange Pi or RockChip, swap USB between them, no data risk.

### 43.2 What backups protect against

The USB-IS-the-data model is fast and portable, but it has one failure mode: **the USB drive itself dies or is lost/stolen**. Backups address only this.

Four backup layers, in priority order:

| Layer | What it protects | Scope |
|---|---|---|
| **1. Drive-to-drive clone** (recommended primary) | USB drive failure, loss, theft | Everything: FITS + DB + profiles + sequences + calibration |
| **2. Real-time backup stream to desktop WILMA** (see §44) | USB drive failure mid-session — frames already streamed are safe on the PC | FITS files trickled to desktop in real time during imaging |
| **3. Server-generated backup ZIP** (downloadable via WILMA) | Profile/sequence/setting loss; quick portability | Profiles + sequences + DB + calibration metadata. **NOT FITS files** (too large). |
| **4. Auto-snapshots on the same USB** (low-value but cheap) | "I accidentally deleted my profile" / catastrophic bug in ARA writes bad DB | Profiles + sequences + DB snapshot. Stored under `.araback/` on the same drive. |

### 43.3 Drive-to-drive clone (primary backup mechanism)

The recommended user workflow: every few weeks, clone the working USB drive to a second drive kept in a separate location.

docs/DEPLOY.md documents the procedure:

```bash
# Identify both drives:
lsblk -f
# Working drive = /dev/sda, backup drive = /dev/sdb (example)

# Clone, drive-to-drive (full block-level copy):
sudo dd if=/dev/sda of=/dev/sdb bs=4M status=progress

# Or, file-level mirror (faster, only changed files):
sudo rsync -aAXxv --delete /media/openastroara/ /mnt/backup-drive/openastroara/
```

ARA does not automate this — the user manages their backup drive(s). A future release may add a "backup wizard" that guides the user through this with checks (drive size, free space, integrity verify) but stays out of the user's hardware.

### 43.4 Server-generated backup ZIP

For lightweight portability + WILMA-driven backup convenience:

`POST /api/v1/server/backup/create`
- Server zips: `profiles/`, `sequences/library/`, `templates/`, `db/openastroara.db` (snapshot), `calibration/` metadata sidecar JSONs only (not the FITS frames)
- Writes to `/media/openastroara/.araback/openastroara-backup-YYYY-MM-DDTHH-MM-SS.zip`
- Returns the zip's metadata + download URL

`GET /api/v1/server/backup/{filename}` → downloads the zip to WILMA.

`POST /api/v1/server/backup/restore` (multipart upload of a zip)
- Server validates zip integrity
- Pre-flight: lists what's in the zip + version compatibility
- User confirms via WILMA
- Server: stops sequence if running, backs up current state to a "pre-restore" snapshot, then unzips the backup zip over the current data, restarts to pick up new state
- WILMA reconnects

Typical zip size: 5-50 MB depending on history (vs the full USB which is GB to TB).

### 43.5 Auto-snapshots on the USB drive

Lowest-priority but cheap insurance against accidental corruption:

- Configurable in Settings → Backup:
  - "Auto-snapshot: Off / Daily at 2 AM / After every sequence"
- Server creates a backup zip (per §43.4) into `/media/openastroara/.araback/` with the daily/sequence-end timestamp
- Retention follows §43.5.1's grandfather-father-son policy (not a simple "last N")

This protects against "my profile got corrupted by a bug" but does NOT protect against drive failure (snapshots are on the same drive).

### 43.5.1 Retention + rotation policy

Backup zips are cheap (typical size 5-50 MB; cap below) but they accumulate fast under the "After every sequence" cadence (an active observatory could produce 30+ per month). ARA uses a **grandfather-father-son (GFS) rotation** so users keep useful history without manual cleanup:

| Tier | Cadence | Default retention | Source |
|---|---|---|---|
| **Daily** | One per calendar day (the latest snapshot from that day wins) | Last **14** | The most recent snapshot in each of the past 14 unique calendar days |
| **Weekly** | One per ISO week (Monday-Sunday); the latest snapshot from that week wins | Last **8** | The most recent snapshot in each of the past 8 unique ISO weeks |
| **Monthly** | One per calendar month; the latest snapshot from that month wins | Last **12** | The most recent snapshot in each of the past 12 unique months |
| **Yearly** | One per calendar year | Last **5** | The most recent snapshot in each of the past 5 years |

Net effect: up to ~39 snapshots kept across all tiers (14 + 8 + 12 + 5, minus overlaps when a recent snapshot satisfies multiple tiers). At ~50 MB max per snapshot, the worst-case retained total is ~2 GB — negligible against a multi-TB image library.

**Pruning runs after every new snapshot creation** (atomic — won't delete the just-written backup until the new one has been verified):

1. New snapshot lands at `/media/openastroara/.araback/snapshot-<unix-ts>.zip`
2. Validate the new zip (open + verify `manifest.json` per §43.7)
3. Compute the GFS-retained set from existing files in `.araback/` (sorted by mtime descending)
4. Delete files NOT in the retained set
5. Log `BACKUP_PRUNED` (info) with count + freed bytes

If validation in step 2 fails, the new snapshot is moved to `.quarantine/backups/` per §28.15 quarantine policy and pruning is skipped for that run — defense in depth against a partial write taking out the entire history.

**Per-snapshot size cap**:

- Manifest target: under **50 MB compressed** for a typical observatory profile (12 profiles, 47 sequences, ~20k frames-metadata rows, 153 calibration metadata files — per the §43.7 example)
- Hard ceiling: **200 MB compressed**. If a snapshot would exceed this, server logs `BACKUP_TOO_LARGE` and aborts that particular snapshot (other tiers continue) — likely indicates an out-of-policy growth (e.g., session notes accumulated as multi-MB blobs, or a bug). User sees a critical notification + advice to investigate.

**User-configurable per profile** (Settings → Backup → Retention):

| Setting | Default | Range |
|---|---|---|
| `auto_snapshot_cadence` | `daily_2am` | `off` / `daily_2am` / `after_each_sequence` / `both` |
| `retention_daily` | 14 | 0–60 |
| `retention_weekly` | 8 | 0–24 |
| `retention_monthly` | 12 | 0–36 |
| `retention_yearly` | 5 | 0–10 |
| `max_total_retained` | (computed) | 1–200 (hard ceiling regardless of GFS math) |

Setting a tier to `0` disables it for that tier. Setting `auto_snapshot_cadence: off` disables snapshots entirely (the GFS settings still apply if user manually invokes "Take snapshot now" from the Settings → Backup panel).

**The FITS library is NOT auto-snapshotted** — too large for ZIP rotation. Explicit advice in docs/DEPLOY.md + Settings → Backup panel:

> Your FITS frames and calibration files are NOT included in these auto-snapshots — they would be too large (often hundreds of GB). Protect them by periodically cloning the USB drive to a second drive (§43.3 drive-to-drive clone) or copying the `captures/` and `calibration/` directories to a desktop/NAS via WILMA's real-time backup stream (§44).
>
> Recommended cadence:
> - **Casual imagers**: clone the USB drive monthly
> - **Active observatories**: enable §44 real-time stream to a desktop with always-on storage
> - **Long-term projects**: copy seasonal snapshots to off-site backup (Backblaze, S3, physical drive in a different building)

**Manual external backup** — alongside the GFS auto-snapshots, users can request a one-shot full backup (per §43.4) at any time. Auto-snapshots and manual backups land in the same `.araback/` directory but manual snapshots get filename prefix `manual-` so they're recognizable and exempt from GFS pruning (kept forever unless user deletes via Settings → Backup → Browse Snapshots).

**§14 test cases (added):**

- `gfs_rotation_retains_correct_set_after_60_days` — simulate 60 days of daily snapshots → assert 14 daily + 8 weekly + 12 monthly (minus overlaps) retained
- `failed_snapshot_validation_quarantines_not_prunes` — inject corruption into a snapshot mid-write → assert quarantine + prior snapshots intact
- `size_ceiling_triggers_alert` — produce a synthetic 250 MB snapshot → assert `BACKUP_TOO_LARGE` logged + critical notification queued + tier skipped
- `manual_snapshots_exempt_from_gfs_pruning` — create 5 manual snapshots in a day → run pruning → assert all 5 retained

**§61 search registry entries:**

- `backup.auto_snapshot_cadence` — keywords: `auto backup, automatic snapshot, daily backup, after sequence backup, when does it back up`
- `backup.retention_daily` — keywords: `keep daily backups, daily retention, how many days backups, rotation daily`
- `backup.retention_weekly` — keywords: `weekly backups, retention weekly, grandfather father son, GFS, week rotation`
- `backup.retention_monthly` — keywords: `monthly backups, retention monthly, long term backup, archive month`
- `backup.retention_yearly` — keywords: `yearly backup, annual snapshot, long retention, year archive`
- `backup.max_total_retained` — keywords: `total backups, max snapshots, cap backups, limit backup count`
- `backup.fits_library_protection` — keywords: `back up frames, FITS backup, image backup, calibration backup, protect captures, why no auto backup frames`

### 43.6 Restore flow on a fresh Pi

User scenarios:

**Scenario A: Same USB drive, new Pi (most common)**
1. Flash Trixie on the new Pi's SD card, configure Wi-Fi, install openastroara-server per §34.1
2. Plug in the USB drive
3. First-run wizard detects existing ARA data on the drive, prompts: *"Found existing ARA data: 12 profiles, 47 sessions, 3.2 GB calibration library. Use this data?"* → [Use Existing Data] / [Initialize Fresh]
4. Server pins the UUID, registers existing structure, starts in `ready` mode with full history
5. WILMA reconnects automatically (no token per §67)

**Scenario B: Fresh USB drive + backup zip**
1. Same as above, but the USB is fresh
2. Plug in USB, run first-run wizard → server initializes empty structure
3. In WILMA: Settings → Backup → Restore from ZIP → upload `openastroara-backup-*.zip`
4. Server restores profiles + sequences + DB metadata
5. Note: calibration FITS files NOT in the backup zip; only the metadata. User must separately recover those from a drive clone if needed.

**Scenario C: Fresh USB drive + no backup (rebuilding from scratch)**
1. Plug in fresh USB, first-run wizard initializes
2. User goes through profile-setup wizard (§37) fresh
3. No historical data; user starts from zero

### 43.7 Backup metadata

Every backup zip has a top-level `manifest.json`:

```json
{
  "schemaVersion": "openastroara-backup-v1",
  "createdAt": "2026-05-19T03:14:15Z",
  "createdBy": "ara-pi-observatory",
  "serverVersion": "0.0.1-ara.1",
  "contents": {
    "profiles": 12,
    "sequences": 47,
    "templates": 4,
    "frames_metadata_rows": 18420,
    "calibration_metadata_files": 153
  },
  "totalSizeBytes": 24123456
}
```

Restore endpoint validates `schemaVersion` against current ARA Core's known versions before proceeding.

### 43.8 What's NOT backed up

These are deliberately excluded:

- **FITS frames** (`captures/` and `calibration/` FITS files) — too large for a portable ZIP. User backs these up via drive clone (§43.3). The DB has all metadata pointing at the frame paths, so restoring a backup with no FITS files leaves the DB "pointing at missing files" — WILMA shows these frames with a missing-file indicator and a "scan for files" button to relocate (e.g., user manually copied FITS to a different USB).
- **HiPS tile downloads on WILMA** — re-downloadable from CDS (§36)
- **WILMA bundled catalogs** — re-installable from app build (§36.1)
- **System logs older than 14 days** — pruned

### 43.9 Settings → Backup panel (WILMA)

```
┌──────────────────────────────────────────────────────┐
│  Backup                                              │
│  ──────────────────────────────────────────────────  │
│  Primary backup: clone the USB drive periodically    │
│  → [Open docs/DEPLOY.md instructions]                     │
│                                                       │
│  Server backup ZIP:                                   │
│    Last created: 2 days ago (24 MB)                   │
│    [Create Backup Now]  [Download Last Backup]        │
│                                                       │
│  Auto-snapshot to USB:                                │
│    [ Off ▼ ]                                          │
│    Options: Off / Daily at 2 AM / After every session │
│                                                       │
│  Restore:                                             │
│    [Restore from ZIP] (select a .zip from this device)│
└──────────────────────────────────────────────────────┘
```

### 43.10 Best-practice recommendation in README

> **Back up your USB drive.** ARA stores everything on your USB drive — profiles, sequences, sessions, calibration, frames. It's portable and durable, but USB drives can still fail. We strongly recommend cloning your working drive to a second drive every few weeks, and keeping the backup drive in a separate location (or at least a separate room). The drive-to-drive clone takes a few minutes and protects against the one failure mode the "everything on USB" model has: the drive itself dying. **For users with a desktop running WILMA on the same LAN, enable real-time backup streaming (§44) to get a continuously-mirrored copy of new frames on your PC, so even an unexpected USB failure mid-session loses at most the last in-flight frame.**

---

## 44. Real-time backup stream to desktop WILMA

Layer 2 of the backup strategy from §43.2. Optional, opt-in feature that pulls each newly-captured FITS file from the Pi to a desktop WILMA in real time during imaging. Result: the PC has a continuously-updating mirror of the Pi's frames. If the USB drive dies overnight, the user wakes up to find every captured frame already on their desktop.

### 44.1 What it does

- After each FITS file is finalized on the Pi (post-capture, post-preview-generation), the Pi enqueues the file for backup streaming
- A desktop WILMA, if connected with backup-stream enabled, polls the queue and pulls each file via HTTP
- WILMA writes to a user-configured local directory (default `~/Documents/OpenAstroAra/Backups/<pi-hostname>/<session>/<filter>/`)
- Verifies SHA-256 after download; re-requests on mismatch
- Acknowledges Pi when stored locally so the Pi can mark "synced to this WILMA"

### 44.2 Why pull-based, not push

WILMA could theoretically expose an HTTP endpoint for the Pi to POST to, but:
- WILMA on macOS/Windows behind home NAT has no stable inbound port
- WILMA mobile may be on cellular with no inbound connectivity
- Browser-style firewalls block inbound by default

WILMA pulling FROM the Pi (Pi is the LAN-stable listener) just works. No port forwarding, no firewall exceptions on the desktop.

### 44.3 Restrictions

- **Desktop WILMA only** (Windows, macOS, Linux desktop). Mobile companion mode (§41) does NOT participate — phones don't have terabytes of storage and would burn cellular data.
- **Same LAN recommended** but not required (can work over VPN, just slower)
- **Single active stream target per Pi for the initial release** — only one WILMA at a time is the "backup target." If two desktops both enable backup stream, Pi designates whichever connects first as the active one and tells the other "another WILMA is already streaming."
- A future release may add multi-target (mirror to two PCs simultaneously)

### 44.4 Bandwidth throttling

Streaming runs in the background and must not interfere with primary operations (live preview, WebSocket status, current sequence capture). Two control mechanisms:

**Token bucket bandwidth limit** (default 50% of measured uplink):
- WILMA measures effective bandwidth on first connection (one-time HTTP throughput test)
- Bucket refill rate: configurable in Settings → Backup → "Stream bandwidth limit"
- User can override to a fixed value (e.g., "10 Mbps") or set to "Use all available bandwidth"

**Capture-aware backoff**:
- During an active exposure: streaming throttles to ~10% of normal rate (avoid USB I/O competition on the Pi)
- Between exposures (filter changes, dithering, idle): streaming runs at full configured rate
- During dawn/dusk idle: full rate
- WILMA + Pi coordinate via the existing WebSocket events (`exposure.started`, `exposure.complete`)

### 44.5 Endpoints

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/server/backup-stream/status` | Returns `{ "enabled": bool, "active_target": "wilma-hostname", "pending_count": N, "synced_count": M, "queue_size_bytes": N }` |
| `POST` | `/api/v1/server/backup-stream/claim` | WILMA claims the stream slot for this Pi (returns 200 + slot ID + active target hostname for the takeover UX, or 409 if another WILMA is active). No auth per §67. |
| `POST` | `/api/v1/server/backup-stream/release` | WILMA voluntarily releases the slot (e.g., disk full, user opted out) |
| `GET` | `/api/v1/server/backup-stream/queue?limit=N` | Returns list of pending frames: `[ { "id", "sha256", "size_bytes", "captured_at", "session_id" } ]`, ordered oldest first |
| `GET` | `/api/v1/frames/{id}/fits` | (existing per §40.3) — Pulls the FITS bytes |
| `POST` | `/api/v1/server/backup-stream/ack` | WILMA acknowledges successful storage. Body: `{ "frame_id", "sha256_verified" }`. Pi marks the frame `synced_to_target: <wilma>`. |

### 44.6 State on the Pi

Sessions DB gains per-frame columns:
```sql
ALTER TABLE frames ADD COLUMN sync_target TEXT;       -- e.g., "wilma-mac-joey"
ALTER TABLE frames ADD COLUMN synced_at TIMESTAMP;    -- null if not yet synced
ALTER TABLE frames ADD COLUMN sha256 TEXT;            -- computed at capture time
```

Queue is implicit: `SELECT * FROM frames WHERE sync_target = '<active>' AND synced_at IS NULL ORDER BY captured_at`.

### 44.7 State on WILMA

WILMA's local DB (SQLite at `<wilma-data>/backup-stream.db`):
```sql
CREATE TABLE stream_state (
  pi_hostname TEXT PRIMARY KEY,
  local_root TEXT,           -- where to write files
  last_synced_frame_id TEXT,
  total_bytes_received INT,
  enabled BOOLEAN
);

CREATE TABLE local_frames (
  frame_id TEXT PRIMARY KEY,
  local_path TEXT,
  sha256 TEXT,
  pulled_at TIMESTAMP
);
```

### 44.8 User flow

1. User opens WILMA on desktop, navigates to Settings → Backup → Stream from Pi
2. Toggle: "Stream new frames to this device": [Off / On]
3. If turned On: WILMA calls `POST /api/v1/server/backup-stream/claim`. If another WILMA is already claimed: error "Another desktop is already streaming from this Pi (<hostname>). Disconnect it first."
4. User picks a local storage path (default `~/Documents/OpenAstroAra/Backups/<pi-hostname>/`)
5. WILMA shows storage estimate: "Pi has 47 GB of frames not yet on this device. Estimated download time at current bandwidth: 2h 14m. Free space on chosen drive: 412 GB."
6. Streaming begins; status visible in:
   - Persistent footer indicator: *"Backup stream: 12 of 144 frames synced (8.4 GB)"*
   - Dashboard tile: progress bar + estimated time remaining
   - Per-frame icon in Image Library: 🟢 (synced to this PC) / ⚪ (on Pi only)

### 44.9 Failure modes

| Failure | Behavior |
|---|---|
| WILMA closed mid-stream | Pi keeps frames; queue waits; resumes when WILMA reconnects |
| Network drops | Both sides retry with backoff; queue persists on Pi |
| SHA-256 mismatch on download | WILMA re-requests the file; logs an integrity error |
| WILMA disk fills | WILMA stops pulling, releases the slot, surfaces a clear notification: *"Backup stream paused — only 1.2 GB free on backup drive. Free space and re-enable."* |
| Pi USB unmounts mid-stream | §29.1.2 handles; stream pauses; resumes on remount |
| User unplugs Pi entirely | Frames already streamed are safe on WILMA. Frames not yet streamed are gone if the USB was the only copy. |

### 44.10 What this protects against (the headline benefit)

Compared to drive-clone backups (which happen weekly) and ZIP backups (which happen on user demand), the real-time stream protects against **mid-session USB drive failure**. The worst case becomes: lose the in-flight FITS frame (the one being captured at the instant of failure). All previously-captured frames are safe on the PC.

Combined with §29's mandatory-USB design, this makes ARA's reliability model significantly stronger than NINA's (where the only protection against drive failure is the user remembering to copy files off).

### 44.11 Out of initial scope

Deferred — see the `P1`–`P5` issue backlog:
- **Multi-target streaming** (mirror to two desktops simultaneously)
- **Cloud streaming** (rclone-based push to S3, Google Drive, etc.) — same protocol model but pull from a third-party endpoint
- **Selective stream** (only stream frames matching certain filters / rated 3⭐+) — initial version streams everything
- **WAN-friendly stream** (compressed transfer, delta-encoding, etc.) — initial version uses raw FITS over plain HTTP

---

## 45. Polar alignment — iPolar-style continuous loop

### 45.1 Why not three-point polar alignment (TPPA)

NINA's TPPA plugin slews to 3 widely-separated points, plate-solves each, and computes alignment from the geometric inconsistencies. It works, but:

- **Fragile** — tiny mount adjustments cause wild reported-error swings because each plate-solve carries solver noise, and that noise propagates into the alignment vector
- **Slow over Alpaca/HTTP** — main camera at full resolution = 50+ MB FITS per point × 3 points × multiple iterations = lots of waiting on transfers
- **Bad UX** — adjust the knob, wait 30s for the next solve, see the error jumped instead of decreased, adjust again, repeat

ARA first dropped TPPA's *workflow* (re-measure after every adjustment). The user's tip-of-the-spear hardware (iPolar) shows the better path for the adjust loop: a tight feedback loop with small images and a visual aim point. Since 2026-11-19 (§45.16 "Revisited again") the *measurement* that seeds that loop is TPPA's: three solves with two RA-motor turns (30° each by default since #2249), never a GoTo.

### 45.2 iPolar's approach + ARA's adaptation

iPolar uses a **dedicated small camera on the RA axis with a ~13° FOV pointed at the pole**. It plate-solves locally, shows a simple bullseye that turns green when aligned. Continuous loop, snappy, accurate because it measures the RA axis directly.

ARA does the same workflow but **with the user's main imaging camera** (no extra hardware required), using optimizations to overcome the size/speed problem:

1. **Autofocus first** — sharp stars solve faster and more reliably
2. **One dark-frame capture for noise subtraction** — clean signal at short exposures
3. **Bin frames aggressively** (2×2, 3×3, or 4×4 depending on camera capability) — drastically smaller FITS, fast transfer, plate-solve still works because the few stars needed for PA are bright
4. **Loop at ~500 ms** like iPolar — fast feedback, smoothed errors
5. **Zooming bullseye UI** — magnifies as the user converges toward the pole

This gives ARA users iPolar-quality alignment WITHOUT requiring a dedicated PA camera. The ROADMAP adds native support for an actual iPolar / PoleMaster / dedicated PA camera (see §45.10).

### 45.3 Workflow

```
1. User taps "Polar Align" in WILMA
2. Server prompts: "Roughly point your mount at the celestial pole"
   (Polaris in N hemisphere, Sigma Octantis area in S hemisphere)
3. As built (§45.18, §45.19): the user taps Home, then Start once the
   mount reads AtHome (a mount that can find Home and is elsewhere is
   refused, polar-align-not-home; one that cannot find Home starts
   where it is). Start takes no confirmation; a parked mount is
   refused (polar-align-mount-parked), never unparked. A start at the
   pole is accepted. Done sends the mount Home, verifies, and sends it
   Home again
4. Server: runs autofocus on main camera (fast — uses bundled exposure
   defaults from profile)
5. Server: captures 1 dark frame at the PA exposure/bin/temp (~3 sec)
6. Server: enters continuous loop:
     a. Capture frame at PA exposure (typically 0.5-1s), apply binning
     b. Dark-subtract using the cached dark from step 5
     c. Plate solve (ASTAP, small downsampled FITS)
     d. Compute mount RA axis vs celestial pole offset
     e. Push WebSocket event with offset vector + small JPEG preview
7. WILMA renders zooming bullseye:
     - Red zone when error > 1°
     - Yellow when 10' to 1°
     - Green when < 10'
     - Arrow indicates which way to adjust altitude/azimuth knobs
     - Numerical readout: "Az: -23' Alt: +14'"
     - Live frame preview in corner (small)
8. User adjusts mount alt/az knobs while watching bullseye live
9. When error is within user's target tolerance (default 1 arcmin),
   user taps [Done] — server logs the achieved error to session DB,
   stops the mount, sends it Home, verifies the alignment with a second
   three-point measurement, sends the mount Home again and reports the
   verdict (§45.19)
10. If user aborts or backs out: server kills the loop, mount stops
    where it is (a Find Home in flight is aborted). Every end of a
    run (Stop, failure, the verdict, shutdown), and Done before the
    mount goes Home, sends AbortSlew when a motor move or the run's
    Find Home may run, then MoveAxis 0 on both axes, confirms the stop on
    reads the mount took after it, and leaves tracking off
```

### 45.4 Binning per camera

**As built (#1133, 2026-10-19):** the PA frames come from the **guide camera through the guider
daemon** (§45.14's dedicated-camera path, which is what shipped — the main camera is never opened),
so the capability the server has is the daemon's `get_camera_frame_size`, not Alpaca `MaxBinX`.
The profile's `binning` is **0 = auto** by default: the server reads the frame size once per run and
picks the tier below by sensor area (`PolarAlignBinning`); 1–4 is the user's override. The guider
saves the binned frame, so the solver is told the binning (pixel scale × bin) — before #1133 a 2×2
frame was solved at half its true scale. Every guide camera in use (ASI120/290/174, ≤ 2.5 MP) lands
on 1×1, which is also what an unknown frame size (older daemon) falls back to. Caveat: the daemon
reports its *current* frame, so a guider already running binned reports the binned size and auto
picks a tier for that smaller frame (a lower one than the native sensor would get) — harmless for
every guide camera in use, and the override exists for the rest.

The original plan, kept for the tiers:

| Camera sensor size | Recommended bin | Resulting frame | Transfer time (USB 3.0) |
|---|---|---|---|
| Small (e.g., ASI120MM, 1.3 MP) | 1×1 (already small) | ~2.5 MB FITS | ~50 ms |
| Mid (e.g., ASI294MM, ~12 MP) | 3×3 | ~3 MB FITS | ~60 ms |
| Large (e.g., ASI2600MM, ~26 MP) | 4×4 | ~3 MB FITS | ~60 ms |
| Very large (e.g., QHY600M, ~62 MP) | 4×4 (cap) | ~8 MB FITS | ~150 ms |

User can override in Settings → Polar Align if their camera misbehaves at higher bin. Default works for 95% of cameras.

### 45.5 Dark frame caching

- One dark captured at the start of each PA session (~3 seconds with the chosen exposure/bin)
- Cached in-memory on the Pi for the duration of the PA session
- Discarded when PA workflow ends (don't pollute the regular calibration library)
- Optionally save to calibration library if user toggles "Save PA dark to library" — useful for users who do PA at consistent settings

### 45.6 Plate-solve tuning for PA

ASTAP can solve the binned, dark-subtracted, small-FOV PA frames much faster than full sequence frames:

- Search radius: tight (start at last-known pole RA/Dec)
- Downsample factor: 1 (already small)
- Star detection: aggressive (we don't need precise centroids; we need rough plate solution)
- Solve timeout: 5 seconds (if it can't solve in 5s with these stars + small FOV, something's wrong)

### 45.7 Latency budget per loop iteration

| Stage | Time |
|---|---|
| Exposure (binned, short) | 200-500 ms |
| Sensor download from camera over USB | 50-100 ms |
| Dark subtraction | <10 ms |
| Plate solve (ASTAP, RPi 5 CPU) | 100-300 ms |
| Error computation | <5 ms |
| WebSocket push to WILMA | ~10 ms (LAN) |
| WILMA bullseye update | instant |
| **Total per iteration** | **~400-1000 ms** |

The 500 ms aspiration is achievable on Pi 5 with most cameras; older Pi 4 + heavier sensors may land at 700-900 ms. Either way, an order of magnitude better than TPPA's "wait 30s per measurement" loop.

### 45.8 Math — error vector from plate solve

Given:
- `P_pole` = celestial pole position (NCP: RA=0, Dec=+90 for J2000; SCP: RA=0, Dec=−90)
- `P_solved` = where the mount's optical axis currently points (RA/Dec from plate solve)
- `P_mount_axis` = direction the RA axis is pointing (≠ P_solved if mount isn't perfectly polar-aligned)

To find `P_mount_axis`, server captures three frames with the mount's RA motor turning Δ (30° by default) between them (since 2026-11-19; before that, two frames one turn apart). The three solved positions lie on a small circle about the axis; its pole is `P_mount_axis` (`FitAxisThreePoint`, each solve moved to the last one's time by the Earth's turn). Difference between `P_mount_axis` and `P_pole` is the alignment error, decomposed into altitude + azimuth components per the user's site latitude.

Once `P_mount_axis` is known (after the initial 3-frame seed), subsequent single frames update the estimate via plate-solve + reverse-projection (no need to re-rotate the mount continuously).

The reverse projection holds only while the camera is fixed in alt/az, so the live loop needs tracking off (#2072): the routine confirms the mount reports tracking off and not slewing before the first live frame (within `TrackingConfirmTimeout`) and checks both on every frame; a mount still or again tracking, one that reads slewing (an iOptron reads tracking off while it slews), or one not connected when tracking off is sent (a disconnected mount reads tracking off, which confirms nothing) ends the run with `tracking_not_off`. A mount that drops its connection mid-loop is read again on the first frame after the reconnect. The two knob turns are worked out from the two pointings without a small-turn formula (`PolarAlignGeometry.KnobTurns`, since 2026-12-22): the camera's altitude gives the altitude knob's tilt, about the level line square to the mount axis's own azimuth, and the azimuth left over is the azimuth knob's turn. It is exact for turns of up to a degree on each knob with the camera up to 75° high and |cos ψ| at least 0.1 (ψ = the camera's azimuth from the mount axis's at the seed); nearer the zenith a big turn can be read as another one. Under |cos ψ| = 0.1 a small altitude turn is held back until it stands out from solve noise, and under 0.05 it is misread whatever its size (short, or even the wrong way), and the azimuth reading with it; under |cos ψ| = 0.2 the status and each `polar_align.progress` carry `readout_caution: "altitude_weak"` and the client says to trust Verify (the check stage). Each live frame logs its solved RA/Dec and the tracking state (EventId 4529); each seed logs the seed pointing and cos ψ (4594).

The readout also takes the RA axis, the tripod and the camera's holder to stand still. The solve's position angle shows when they do not (since 2026-12-25): with it a photo gives the camera's whole attitude, so the axis can be carried from the seed to the photo by the camera's own turn (`PolarAlignGeometry.AxisCarriedByCamera`), and the distance between that axis and the readout is what the shift does to the readout (`PolarAlignService.ShiftOfReadout`). It is judged there, in arcminutes, and not by the raw angle: a slip of the RA axis with the camera near the pole leaves the readout right and raises nothing. `PolarAlignShiftWatch` takes the median of five photos against the larger of 5′ and four times its noise, and says it once per measurement. The watch is off under |cos ψ| = 0.2, where the readout already carries `altitude_weak`, and with a solver that gives no angle. §45.11 says what follows.

This is the same math iPolar uses internally; we're just running it on the main camera at lower resolution instead of a dedicated PA cam.

### 45.9 API endpoints + WebSocket events

| Method | Path | Purpose |
|---|---|---|
| `POST` | `/api/v1/polar-align/start` | Initiate PA workflow. Body: `{ "exposure_seconds": 0.5, "bin": 4, "target_tolerance_arcmin": 1.0 }`. Defaults from profile. |
| `POST` | `/api/v1/polar-align/refocus` | Re-run autofocus (e.g., user adjusted focus knob) |
| `POST` | `/api/v1/polar-align/recapture-dark` | Capture a fresh dark (e.g., temp drifted) |
| `POST` | `/api/v1/polar-align/complete` | User marks done; server logs achieved error |
| `POST` | `/api/v1/polar-align/abort` | Cancel; mount stays in place |

WebSocket events broadcast continuously while PA loop is active:

```json
{
  "type": "polar_align.progress",
  "ts": "2026-05-19T03:14:15.234Z",
  "payload": {
    "iteration": 47,
    "azimuth_error_arcmin": -23.4,
    "altitude_error_arcmin": 14.2,
    "total_error_arcmin": 27.3,
    "direction_arrow_deg": 247,
    "zone": "yellow",       // red | yellow | green; null while readout_caution is mount_shifted
    "preview_jpeg_url": "/api/v1/polar-align/preview/47",
    "last_solve_seconds": 0.13,
    "stars_detected": 32
  }
}
```

Failure events:

```json
{
  "type": "polar_align.error",
  "payload": { "reason": "solve_failed", "iteration": 47, "stars_detected": 4 }
}
```

### 45.10 WILMA UI — zooming bullseye

```
┌──────────────────────────────────────────┐
│  Polar Alignment                          │
│  ────────────────────────────────────────  │
│                                            │
│        ╭──────────────────╮                │
│        │   ╭──────────╮   │                │
│        │   │  ╭────╮  │   │                │
│        │   │  │  ↗ │  │   │   ← bullseye   │
│        │   │  │ ●  │  │   │     (zooms in  │
│        │   │  ╰────╯  │   │      as error  │
│        │   │   3.7'   │   │      shrinks)  │
│        │   ╰──────────╯   │                │
│        ╰──────────────────╯                │
│                                            │
│  Az: -23'   Alt: +14'   Total: 27'         │
│  ●●●○○  (red — adjust mount knobs)         │
│                                            │
│  ┌─────┐  ┌─────────┐  ┌────────────┐     │
│  │frame│  │Recapture│  │  Refocus   │     │
│  └─────┘  │  Dark   │  └────────────┘     │
│           └─────────┘                       │
│  [Done — mount is aligned]  [Abort]        │
└──────────────────────────────────────────┘
```

- Bullseye **dynamically zooms** based on current error magnitude: outer ring covers ~5° at start, shrinks to 30' when error < 1°, shrinks to 1' when error < 5'. User always sees their dot near the center with the right scale.
- Arrow inside the dot points the direction the user should move the alt/az knobs
- Color zones: red (>1°), yellow (1° → 10'), green (<10' — within tolerance)
- [Done] button enabled only when in the green zone (configurable)
- [Recapture Dark] for when ambient temp drifts mid-session
- [Refocus] if user re-bumped the focuser
- Live frame preview in the bottom-left corner (small, just confirms "we have stars")

### 45.11 Failure modes

| Failure | Handling |
|---|---|
| Plate solve fails (clouds, no stars) | Loop pauses; WILMA shows "No solve — check sky and try again" with retry counter. After 5 consecutive failures, suggest user check focus / point closer to pole |
| A turn goes wrong: the mount does not turn, turns too far, the other way or past the pole, or its readings stall (§45.18) | No mount reading steers a turn: the plate solves judge it. The photo after each turn judges it before the motor starts again (#2067): a solved turn under 0.3 or over 3 times the told one (too far: 20° over at least) is `turn_not_as_told`, a turn about something else than an axis near the pole is `turn_off_axis`, and from here a turn the other way is `turn_wrong_way` (from Home it still fits). Two points closer than 20″, or a turn the photos could not judge that the fit finds out of those bounds, fail the fit (`axis_fit_failed`). A refused motor command is `slew_failed`. The turn guards that read the mount (`slew_stalled`, `slew_timeout`, `turn_mismatch`, `dec_moved`, `pier_changed`, `pier_flip`, `turn_wrong_way`, `pointing_unknown`) and the start refusals `polar-align-on-axis`, `polar-align-unconfirmed`, `polar-align-sweep-limit` and `polar-align-pointing-unknown` were removed 2026-11-24 |
| The mount does not stop after a turn (#2067) | As NINA waits while the mount slews: after the stop, two fresh readings 1.5 s apart must say not slewing and the same place, inside the 2.5 s settle, after a stop the mount took; a driver's old sample served again is no new reading, and the readings of a driver that does not stamp them must be 4.5 s apart, and a mount that says slewing for 6 s at one place is taken as still. The stop is sent again until the mount took one (at once after one that got no answer within 3 s), then when a reading shows it turning or nobody can see it (two failed readings in a row, or no new sample for 6 s), at most every 2 s; a late or failed reading is read again. A mount still turning after three stops, not seen still within 25 s of the first stop, that took no stop within 8 s, or that the daemon connected to anew since the turn began, ends the run `failed` (`slew_failed`, or `mount_did_not_stop` when the exit cannot confirm its stop either) and no frame is taken. A motor start with no answer within 10 s is stopped and ends the run `slew_failed`. After a command with no answer the mount is moved again only once it has answered a newer stop. Only the change between readings counts, never where the mount says it is |
| The mount's Dec readings across the three points | Not looked at: the Dec spread warning (#2081, `dec_spread_arcsec`) was removed 2026-11-24 (§45.18), since a mount at the pole can report a Dec past 90° |
| Something besides the knobs moved while the user adjusts: the RA axis slipped, the tripod leaned, the camera turned in its holder (2026-12-25) | `readout_caution: "mount_shifted"` on the status and each `polar_align.progress` until the axis is measured again: the numbers stay in view, faded and without a rating, both UIs say what may have happened and offer **Measure again** (`POST /polaralign/remeasure`). Nothing moves by itself, as hands are on the knobs. The Polar Aligner's motors stop with the cause `mount_shifted`, Resume is refused, and Measure again starts them. Motors that did not confirm that stop get it again after each photo, and then wait for Resume. The number is in no `zone`, is no `last_result` (an earlier one is dropped too) and no `complete` row, the Setup checklist does not count it as aligned, during the run or after a Stop, and the verdict after Done is not compared with it. Done stays possible |
| The mount does not turn cleanly during the verify measurement (2026-12-25) | The four points are off one circle: what is beyond the solves' noise goes into the stated σ (`misfit_arcsec`), and from 6″, three times the noise and 1′ of result on the check result carries `turn_not_clean` and both UIs say so beside the verdict. A clean slip of the RA axis alone moves a point along the circle: it changes no result and shows no misfit |
| The guide scope or the camera bends as the mount turns (2026-12-31, #2519) | The points can fit one circle and still give a wrong axis (near the pole a small slip is magnified). Each measurement's axis is also worked out from how its photos turned (position and roll). More than 2′ and three times the noise apart, or single turns that disagree by as much: the result is the photo turn's, σ at least a quarter of the gap and at least the scatter of the single turns, verdict `not_rated`, `camera_moves` true, and both looks name the guide scope and the camera. The align measurement says it as `measurement_camera_moves` on the status and on `polar_align.progress`; a repeat test then does not say that its ± was honest. Nothing more moves and Done stays free. A bend that is even with the turn shows in neither way; the guiding drift is the check for that |
| Mount is parked at Start (#2048) | Refused before anything moves (`polar-align-mount-parked`: "Mount is parked — unpark it and point near the pole first"); the routine never unparks |
| Mount reads tracking on in the live loop (#2072) | Tracking off (and not slewing) is confirmed, on a connected mount, before the first live frame and checked every frame; a mount that keeps or resumes tracking, or slews, ends the run `failed` with `tracking_not_off` (its sentence names which), before the readout can mistake the mount's turn for a knob move |
| A stop Polar Align did not raise (#2066, #2067, #2107): Stop Mount, Emergency Stop, the meridian-flip watchdog, a park, a Find Home, a pad stop (a rate-0 `/moveaxis`) during a turn, or the fault or safety reaction stopping the mount when its park is refused (`fault_reaction`, `pose_unverified`) | The run reads the mount's stop count once, when Start is called, and checks it before every motor move, Polar Aligner move and tracking switch-on, after every seed frame and each live frame, between the stages and on every poll of a move. Any count it did not raise fails the run with `slew_aborted_externally`, worded by what stopped it (Stop Mount, Emergency Stop, the watchdog, a park, a Find Home, the direction pad, the fault reaction, the safety reaction); the event's `stopped_by` names it, and the app words it in its own language (en, pt-BR): no further turn, no tracking on. Only the counts tagged `polar_align` are Polar Align's own: a Stop Mount that lands while one of its AbortSlew sends is refused stays a stop from outside. A pad stop is counted (`pad_stop`) before the axis stops, so the routine's next lease renewal is refused and the motor is not started again. After Stop Mount, the watchdog or a pad stop the exit stops the mount and confirms it as on any end. After Emergency Stop, a park or a Find Home the mount is the sender's: the exit sends no stop of its own (it would abort the park) and writes no tracking |
| A GoTo, Center, Home or Park while Polar Align runs; a pad move while it turns the mount (#2066, ARA-2) | Polar Align holds the mount's single motion owner (`IMountMotionControl.AcquireMotion`) for its whole run, its solves and the adjust loop included (Joey, 2026-11-20 on #2048), and gives it back once the run's exit has stopped the mount. Meanwhile the REST GoTo, sync, Park, Home and `/plate-solve/center` are refused (`polar-align-moving-mount`, 409), a sync too because it shifts the RA reading a turn steers by; every mediator GoTo (the sequencer's, Center's, the flip's) fails before anything reaches the mount, the mediator sync (Center's) is a clean "not synced", and a REST sync accepted before the run took the owner is dropped when it would go out. A pad move is refused only while a motor move runs or its stop is not confirmed yet. A pad stop (rate 0), Stop Mount, Emergency Stop, AbortSlew, tracking off and the safety, fault and shutdown parks are never refused. The safety park and the equipment-fault park stop Polar Align (handing them the mount, as Emergency Stop does) and the Polar Aligner first, each bounded at 10 s. Polar Align answers a takeover within 9 s: past that it fences the run, and no stop of that run (a stuck run's, an earlier Stop's still confirming) goes out after the park has started. An end that abandons a run stuck past its 15 s grace fences it the same way, so the run's exit sends nothing whenever it unwinds |
| The guider guides or calibrates, or another routine holds the mount, when Polar Align is to start (#2066 ARA-2, #2065 ARA-7) | Refused before anything moves (`polar-align-mount-busy`). The mount's own Slewing is not asked at Start, and the two readings before each turn (`mount_busy`) were removed 2026-11-24 (§45.18) |
| Mount does not confirm it stopped (any end of a run the routine does not hand to Emergency Stop, a park or a Find Home, #2048, #2066) | The stop (AbortSlew, MoveAxis 0 on both axes) is sent, and sent again on the rules of a turn's stop (the row above on a turn): until the mount took one, then when a new sample shows it moving or nobody can see it, at most every 2 s. A mount that is not connected gets its first round once it connects again, within 8 s (a round that cannot reach it is not a send and is retried on every poll). Two still, not-slewing fresh reads 1.5 s apart (4.5 s for a driver that does not stamp them), at least 2 s after the mount took a stop, confirm it; a mount that took none must stand for 6 s. With no confirmation within 20 s of the end of the first round, with no connection for those 8 s, or as soon as new samples show the mount moving on after three rounds, the daemon logs a Critical line and the run ends `failed` with `mount_did_not_stop` (or its own failure reason with the same sentence): "cut the mount's power". When Emergency Stop, the safety park or the fault park takes the mount over, or the run fails on a park, Find Home or Emergency Stop count, the exit sends no stop round and waits for no confirmation (the mount is the sender's), so that run never ends `mount_did_not_stop`. An unconfirmed stop, or a mount session that changed while the run was open (a reconnect, a power cycle), marks the mount's position unverified (`stop_unconfirmed`, #2066, #2065 ARA-10): GoTo, Park and the next polar alignment are refused. Since #2173 the user's Home (Find Home) runs while unverified on a mount whose `CanFindHome` is true (`POST /home` answers 202, not 409), and a Home that is seen to run and ends at Home on two still reads clears `stop_unconfirmed` by itself, with no confirm-home (ADR 0024 rule 4); a later power-loss or jump reading replaces it with a reason that still needs confirm-home after Home. A "not confirmed" the run's exit finds after the stop path read its finding is still reported, once |
| Camera reports cooler instability mid-PA | Notify, recapture dark, continue |
| User's site latitude too far from pole (extreme polar latitudes) | Workflow allows; bullseye math still works; just narrower workable window |
| Southern hemisphere | Same workflow, just plate-solving against SCP region instead of NCP — no code difference; the math uses lat/long from profile |

### 45.12 Profile settings

Polar Alignment section of profile (default values shown):

- Exposure time: 1 s (the 0.5 s first planned was too little signal for a guide scope at the pole)
- Binning: auto (`0`, per §45.4; 1–4 overrides)
- Target tolerance: 1 arcmin (controls when [Done] enables)
- Measurement spread: 60° in all (`turn_spread_deg`, which replaced `seed_rotation_deg` in #2249; the total RA spread of a measurement's solves, the align measurement's and the verify measurement's alike: three solves with two RA-motor turns of half of it each, or, when the verify measurement takes a fourth point, four solves with three turns of a third. NINA's Three Point Polar Alignment spreads 20° in all; a wider spread fits the axis about nine times more surely. Clamped to 20–90°, and cut further when a turn that wide could lift the counterweight above level — `PolarAlignSettingsClamp`)
- ~~Check turns~~ (`check_step_deg`): removed 2026-11-24 (§45.19). A stored value is ignored.
- Rough-stage main-camera exposure: 3 s (`coarse_exposure_seconds`, up to 60 s)
- ~~Use Home~~ (`use_home`): retired by #2048. Every run starts from the mount's Home position (§45.18) and goes Home by itself after Done (§45.19). A stored `use_home` is ignored.
- ~~Stop tracking when done~~ (`stop_tracking_when_done`): removed 2026-11-24 (§45.19). Every end of a run turns tracking off. A stored value is ignored.
- Loop cadence (target): 1000 ms (a 500 ms loop never fit a capture + fetch + solve on the Pi 4, §45.7)
- Save PA dark to library: off

Configurable in Settings → Polar Align AND in the profile wizard (could go as a brief screen, or as part of the mount config screen — TBD per wizard design).

### 45.13 Session log

After PA completes (or aborts), one row added to a `polar_alignments` table on the Pi:

```sql
CREATE TABLE polar_alignments (
  id TEXT PRIMARY KEY,
  session_id TEXT REFERENCES sessions(id),
  started_at TIMESTAMP,
  ended_at TIMESTAMP,
  final_error_arcmin REAL,
  iterations INT,
  outcome TEXT,             -- "complete" | "aborted" | "failed"
  notes TEXT
);
```

WILMA's Image Library + Dashboard can display: *"Polar alignment quality: 0.7' (last performed 2 nights ago)"* as a small status chip. Gives users awareness of when re-alignment might help.

### 45.14 Future expansion — dedicated PA camera support

When support is added for an iPolar / PoleMaster / dedicated PA camera attached via Alpaca:

- Polar Align workflow auto-detects an Alpaca camera tagged as "PolarAlignCamera" (separate from main imaging camera)
- Uses that camera's FOV / pixel scale for the math instead of binning the main camera
- Same UI, same loop, same math — just smaller frames and faster (no need for main camera autofocus or large transfer)
- User toggles in Settings: "Use dedicated PA camera if available"

### 45.15 What we're explicitly NOT doing

- ~~Three-point polar alignment (TPPA) — dropped per §45.1, re-affirmed with numbers in §45.16~~ — adopted 2026-11-19, see §45.16 "Revisited again"
- Drift-alignment method (the historical hour-of-RA-drift technique) — too slow + obsolete given plate-solve approach
- Pre-canned "well-known star" alignments (Polaris reticle patterns) — manual workflows, replaced by automated continuous loop

### 45.16 Solve-error budget and the 2-point call (2026-10-19, #1133)

> Superseded 2026-11-19: every stage now seeds with three solves and two RA-motor turns (10° each then,
> 30° each by default since #2249; see "Revisited again" at the end of this section). The 2-point call and
> its 30°/60° defaults below are history.

Written down after the on-sky nights of 2026-10-04 (41″ final on the HAE29C / ASI120MM Mini guide
scope, +1.9° residual confirmed by the rotate-by-hand readout) and 2026-10-16/18 (CM4 rig; the
§63 residual-from-guiding cross-check read ≥ 7.1′ ± 1.8′ on the first guided run of the night,
which is the number the bullseye should agree with to within its budget).

**Per-frame solve noise.** A guide-scope solve returns the frame centre to about **0.1–0.2 px**
(ASTAP, 30–100 stars, ≥ 10 s of exposure-equivalent signal at bin 1): at a typical guide-scope
scale of 3–4″/px that is **≈ 1″ per axis**, far below everything else here. The terms that matter:

| Term | Size | Where it goes |
|---|---|---|
| Solver centroid (above) | ≈ 1″ | Negligible |
| **Mount pointing jitter / flexure between frames** (the camera is the mount's RA axis stand-in) | 5–30″ | Every frame |
| **Seed RA rotation Δ read back from the mount** (encoder / driver rounding) | 1–5′ of RA → amplified below | Seed only |
| Refraction model (Bennett, no pressure/temperature) | ≤ 10″ at pole altitudes 30–60° | Fixed bias, under 0.2′ |
| Site latitude/longitude (§31, phone GPS) | 1″ per 30 m | Negligible |
| Clock (§31) | 15″ of RA per second, only through the seed's LST | Fixed bias |

**Why the 2-point seed amplifies.** `FitAxisTwoPoint` (§45.8) reads the axis off the chord of two
pointings Δ apart. A pointing error ε on either frame moves the axis by ≈ `ε / (2·sin(Δ/2))`, and an
error δ in the commanded/reported Δ moves it by ≈ `θ·δ / (2·tan(Δ/2))` for a pointing θ from the
axis. At the default **Δ = 30°** the factor is **1.9×**; at 10° it is 5.7×, at 60° 1.0×. With 30″ of
pointing jitter and a 2′ read-back error on a 5°-off seed that is **≈ 1′ + 0.3′** of seed error —
and the seed is a one-off: the live loop (§45.8 reverse-projection) does not re-fit it, so a seed
bias stays in the readout until Done. That is the number to compare with the §63 residual (above).

**Live-adjust noise.** After the seed, each frame's alt/az delta is a single solve against a
stationary camera (tracking off), so the per-frame scatter is the pointing jitter: **≈ 0.5′ 1σ**
(`polarSolveNoiseArcmin` in the client). This fixes two UI numbers:
- the **near-pole reticle** turns on under **2′** total (≈ 4σ): below that one zoom ring spanning
  the whole error would mostly show noise, so the bullseye becomes a 2′ reticle with 30″ rings and
  15″ ticks, and the dot is read against ticks a frame can resolve;
- the **bolt-direction nudge** fires only when one axis's error grew by more than max(0.5′, 10 %)
  while the other held within 0.5′ — a knob turned the wrong way, not scatter and not a bump.

**The 2-point vs 3-point call: stay 2-point.** A 3-point fit (two rotations, three solves) would
cut the seed's amplification from 1.9× to ≈ 1.2× and remove the read-back-Δ term. It costs a
second slew + settle + solve (≈ 20–40 s on the Pi 4), doubles the ways a seed can fail (§45.11),
and does nothing for the live loop, where all the time is spent. The seed error it would remove
(≈ 1′) is already inside the §45.12 1′ Done tolerance and under the §63 cross-check's own
uncertainty (± 1.8′ on 2026-10-18). Decision: keep the 2-point seed with **Δ = 30° default**;
users with a jittery mount raise `seed_rotation_deg` (since #2249 `turn_spread_deg`, the total spread, 60° by default; 60° halves the amplification) rather than
wait for a third point. Revisit only if a rig shows the bullseye and the §63 residual disagreeing
by more than 2′ with the seed at 60°.

**Revisited 2026-11-07 (#1591).** The CM4 night of 2026-11-04 met the revisit condition (the bullseye
said "Excellent" while the mount was degrees off). The answer is not a 3-point *seed* but a 3-point
*check* after the adjust loop: the routine is now three stages — coarse (Home, then this section's
2-point seed and live loop on the *main camera*, for the big moves), fine (the same seed and live
loop on the guide camera, with the seed turn's default raised to **60°**), and a check (Home, Dec
85°, three guide-camera solves 30° apart, `FitAxisThreePoint`, no adjusting). The check shares no
input with the fine readout, and the gap between them (`fine_delta_arcmin`, logged on every run) is
the evidence this section asked for. API_CONTRACT.md 2026-11-07 has the wire shape.

**Coarse stage, revised 2026-11-08 (#1727).** The first cut read each main-camera solve at Home as
the axis itself. On the first real night (GNTO, 2026-11-07) that zero sat 75′ in azimuth from the
fine stage's seed, and the three-point check sided with the fine stage: at Home the camera is not on
the axis (cone error, non-orthogonality, the Home position), by a degree on an ordinary rig. The
coarse stage now runs the seed turn and the two-point fit too; only the camera (and its 3 s
exposure) differs from the fine stage. Nothing in a polar-align readout is ever a pointing read as
the axis any more.


**Revisited again 2026-11-19 (#2048): three solves and motor moves, NINA's way.** On the HAE29C
(GNTO, 2026-11-18) the check's GoTo from Home to Dec 85° swung the tube toward the pier: at Home the
hour angle is ±6 h and a GoTo leaves the firmware to choose the pier side. The 60° seed turn above had
already been reported as alarming. Every stage now measures like NINA's TPPA: Home, the Dec motor
alone tilts the tube 5° off the pole, then three solves with two **10°** RA-motor turns (MoveAxis at
3°/s, 1°/s for the last 3°, stopped on the mount's position read from the driver four times a
second), and the axis is the circle through the three pointings (`FitAxisThreePoint`, each solve
moved to the last one's time). The 2-point seed's noise numbers above no longer apply: the
three-point fit has no read-back-Δ term (the mount's turns only cross-check it), and a short arc
trades amplification for safety — on the rig the fine stage and the check agreed to 0.62′ (check
0.79′, turn mismatch 0.05°). No polar-align move is a GoTo. API_CONTRACT.md 2026-11-19 has the wire shape.

**Revisited 2026-11-20 (#2048): start like NINA.** RC51 (HAE29C on AlpacaBridge) went into the pier
after Find Home: AlpacaBridge answers "at Home" from a fresh status read, and the routine took that
flag as proof of where the mount was. NINA's TPPA never calls Find Home or Park (PolarAlignment.cs
165-169, 510-526) and refuses a parked mount (1108-1110). Now no stage homes, no stage slews (the
`use_home: false` return GoTo is gone with `use_home`), and a parked mount is refused. Every run
starts from where the user pointed the mount, after a confirm step that shows the first turn's
direction (away from the meridian, unchanged). With no Home between the stages, a later stage turns
inside the band the user confirmed (`PlanStageTurns`): back over the arc when that ends no more than
2° past the start, away when that ends inside the band (2 × the larger step), else back to the start
with the RA motor first; coarse → fine → check at 10° runs 0 → 20 → 0 → 20. NINA's own start GoTo
(Alt = latitude + 2°, Az 1°) is not built: it waits for the mount-clock check (#2071), AlpacaBridge
#2395 (the `:MS2#` re-aim) and a pier-side read after the slew.

**Revisited 2026-11-20 (#2082): one measurement per Start.** A Start could run up to three full
measurements (coarse → fine → check), each with its own turns, a Next tap apart; NINA's TPPA makes one
per Start. Now a Start runs one: `fine` by default (the guide camera), `coarse` only as "Rough first
(main camera)" after the guide camera could not solve the pole field, or `check`. Next answers 409.
The in-run turn-back (`PlanStageTurns`) is gone: every Start, a Check included, goes through the
session's sweep plan (`PlanSweep`, #2089) and its confirm step, so the sweep limit (max(30°, 2 × step + 2°)) holds across repeated
Checks. Check on the adjust screen ends the live loop like Stop, then starts the confirmed check; the
check compares with the last run's readout. The Dec tilt is gone too: a start within 3° of the pole is
refused before anything moves, and the user points the tube 2–5° off it, as NINA's start does.
Part 2 (2026-11-20): `polar_align.camera` (guide, the default, or main) picks the camera of the
measurement, its live loop and the check; "Rough first" is the coarse stage, always on the main camera,
offered only after `seed_solve_failed` and confirmed like any start (its plan names the camera and the
turns). `polar_align.frames_per_point` (1–5, default 3): each point's frames, taken with the mount
still, are averaged as unit vectors and their rms scatter is logged; a point over 3″ is retaken once,
then the result is flagged noisy (`measurement_noisy`, the check's `noisy`); a retake with no solve keeps the first
set, flagged noisy. The scatter feeds #2072's σ. Each turn first checks the axis's offset from the sweep origin
(the tracking turn while the frames were taken included): past the run's limit plus 2° fails it as `sweep_limit`.

**Revisited 2026-11-21 (#2081): East/West and a saved motor direction.** The first turn's direction no
longer comes from Ara's hour-angle model (`AwayFromMeridianSign`, from LST − RA: arbitrary with a wrong
mount clock, #2071, or a false zero, #2070, and always east with no longitude). It is
`polar_align.east_direction` (NINA's EastDirection; null = east in the north, west in the south),
and it picks the way only when a run starts a new sweep origin: later runs of the session turn back
toward the origin (#2089), so repeated Starts never walk the mount one way (Joey, 2026-11-21). The
confirm step names the direction and the turns before anything moves; that is the "shown before
motion" (no Start-card line). The mid-move reversal is gone: ASCOM leaves the sign of a positive
MoveAxis rate to the driver (AlpacaBridge #2424), so the first run on a mount, and the first after its
driver name or version changes, turns 0.5° through the guarded move (rates matched, stall, bound, Dec
and pier checks, arrival), confirmed and inside the sweep limit, and saves the sign per profile and
driver. A turn that then reads more than 0.5° the wrong way fails as `turn_wrong_way`. Merge gate: the
rig check P0-6 (+rate primary MoveAxis direction from Home, AB #2424) posted on #2048.

### 45.17 Motion safety: NINA parity plus the guards that landed (2026-11-21, #2048, ADR 0024)

*(Superseded in part by §45.18, 2026-11-24: the rows marked "removed" below are gone from the code.)*

ADR 0024 is the rule; this section is the map. Polar Align moves the mount the way NINA's Three Point
Polar Alignment does (`isbeorn/nina.plugin.polaralignment` at `e5afbf54`, `PolarAlignment.cs`
`MoveToNextPoint`, 985-1042): one East/West setting, `MoveAxis(Primary, ±rate)` at the fastest rate at
or below the request, RA polled until the distance is turned, a failsafe of 2 × distance / rate, then
`MoveAxis 0`, a wait while `Slewing`, the settle and tracking on; `MoveAxis 0` on any error. Ara keeps
that and adds only the guards below, each merged on `stable/1.0`.

| Guard | Where | Pull request |
|---|---|---|
| No Find Home, GoTo or unpark; a parked mount refused; a daemon-checked confirm step; the sweep bound from a session origin, max(30°, 2 × step + 2°) | `PolarAlignService.cs`, `PolarAlignService.SweepOrigin.cs` | #2089 | *(§45.18: the confirm step and the sweep bound are removed)*
| Emergency Stop latches first; any stop Polar Align did not raise ends the run (`slew_aborted_externally`) | `EmergencyStopService.cs`, `PolarAlignService.MountStop.cs` | #2097 |
| Stop-contract holes: a lost mount gets its stop on reconnect, a pad stop ends the run, a takeover fences a stuck run, a GoTo raced by a stop is aborted again | `PolarAlignService.MountStop.cs`, `TelescopeService.cs` | #2112 (plan PR 1) |
| Named stop reasons; an unconfirmed stop leaves the position unverified (`stop_unconfirmed`) | `PolarAlignService.cs`, `TelescopeService.PoseTrust.cs` | #2118 (PR 2) |
| One measurement per Start; Check is its own confirmed Start; no Dec tilt, a start within 3° of the pole refused; the camera and frames per point | `PolarAlignService.cs`, `PolarAlignService.Stages.cs` | #2116, #2124 (PR 3, 5) | *(§45.18: no confirmation, and a start at the pole is accepted)*
| The settings section loads before it saves | client `polar_align_settings_state.dart` | #2114 (PR 4) |
| Fresh, timestamped mount reads only (`pointing_unknown`, `pose_ambiguous`) | `PolarAlignService.FreshReads.cs`, `TelescopeService.FreshReads.cs` | #2119 (PR 6) | *(removed, §45.18)*
| One motion owner for the whole run (`polar-align-moving-mount`, `mount_busy`); stops and safety parks always get through | `TelescopeService.MotionOwner.cs`, `PolarAlignService.MotionOwner.cs` | #2123 (PR 7) | *(§45.18: the readings before each turn and `mount_busy` are removed)*
| Move guards: matched rates never rounded up, `slew_timeout`, `slew_stalled`, `dec_moved`, `pier_changed`, the arrival check, ARA-13's field-rotation check (`pier_flip`), the 2″ Dec-spread warning | `PolarAlignService.MoveGuards.cs`, `PolarAlignService.Stages.cs` | #2128 (PR 8) | *(removed, §45.18)*
| East/West setting and a saved RA motor direction (`turn_wrong_way`, never reversed) | `PolarAlignService.SweepOrigin.cs`, `PolarAlignService.MotorDirection.cs` | #2157 (PR 9) | *(§45.18: the setting stays; the saved direction and its test are removed)*
| The mount clock gate (`mount-clock-not-verified`) | `TelescopeService.MountClock.cs` | #2087, #2120 (PR 10) |
| The pre-flight list; Start refuses on its first fail; the per-mount clearance confirm (`polar-align-clearance-not-confirmed`) | `PolarAlignPreflightEvaluator.cs`, `PolarAlignService.Preflight.cs` | #2129 (PR 11) | *(removed, §45.18)*
| Site, alt-az and CanMoveAxis refusals (`polar-align-site-not-set`, `polar-align-alt-az-mount`, `polar-align-cannot-move-axis`) | `PolarAlignPreflightEvaluator.cs` | #2159 (PR 13) | *(removed, §45.18)*
| The Polar Aligner's verified stop, follow check and caps | `PolarAligner.cs`, `PolarAlignerService.cs`, `PolarAlignService.Aligner.cs` | #2115 (PR 14) |
| Each fit's 1σ; "aligned" and the Check's verdict rate error + 2σ | `PolarAlignService.Uncertainty.cs` | #2131 (PR 15) |

**Dropped on 2026-11-21 as beyond NINA parity:** plan PR 12 (the counterweight limit and the start
band, #2065) and the rest of the old PR 13 (the pose envelope, the motion budget, the fork-mount
opt-in, the pier-side checks, the `motionsafety` marker). Their five placeholder pre-flight rows were
removed by #2159.

**No flag lifts a guard.** `force` on `POST /equipment/telescope/slew` lifts only `run_in_progress`;
it does not lift `mount_held`, `polar-align-moving-mount`, `below-horizon-limit`, `above-clearance-limit`
or `counterweight-limit` (the GoTo refusal of #2073, not the dropped #2065 limit; Move Admission, ADR 0026). A
Polar Align start has no `force`. There is no manual (hand-turn) mode: #2174 (#2170) removed #2121's, and a
mount that cannot move its RA axis is refused.

**Deviations, on purpose.** From the #2048 ARA spec (Joey's re-spec, 2026-11-20): Stop answers after
the stop is verified; AbortSlew goes before `MoveAxis 0`; `MoveAxis 0` is sent while adjusting too;
Polar Align turns tracking on while it measures, as NINA; Guiding taking the camera hands tracking back; an unconfirmed stop
is `failed` with `mount_did_not_stop`. From NINA: a turn is timed, with no reading of RA and so no 2×
failsafe (§45.18); the readings that confirm a stop come from the driver, never the cache (#2070's false
zero); the motor's sign is the driver's own (ASCOM leaves it open, AlpacaBridge #2424): from Home a turn the other way still
fits, and for a start from here the photos show it and the daemon remembers it until it ends (#2067, §45.18; not saved to disk).

**Rig checks** (posted on #2048 before the issue closes): the stop traces P0-3/4/5 tune
`PolarAlignService.MountStop.cs`'s timings; P0-6 (+rate direction) gated #2157 and passed on the rig 2026-11-21; staged runs at 5°, 10°
and 30° steps.

### 45.18 Timed RA turns from Home, judged by the plate solves (2026-11-24)

On the rig (iOptron HAE29C over Wi-Fi, replies stalling 1–4 s) Polar Align failed 15 of 15 attempts, each
ended by one of §45.17's verifications of the mount's readings. Joey's decision: base it on NINA's
three-point alignment, always start from the mount's **Home** position (tube at the pole, counterweights
down), where two 10° RA turns are safe on any equatorial mount, and let the plate solves be the truth
about what the mount did. The machinery that made a start from an arbitrary pose safe is deleted.

| What | Where |
|---|---|
| A start needs the mount at Home (`polar-align-not-home` when CanFindHome and not AtHome; a mount that cannot find Home is not asked), connected, not parked, a site latitude, the mount clock gate, a trusted position (the mount layer's refusal), a guider that neither guides nor calibrates, the motion owner, and the main camera's solver when the profile measures with it. No checklist, no plan, no confirmation; a start at the pole is accepted | `PolarAlignService.cs` (`ThrowIfStartRefusedAsync`, `ThrowIfNotAtHome`), `PolarAlignService.MotionOwner.cs` |
| A turn is timed, not read: the fastest rate at or below 3°/s (never above), degrees / rate seconds on the monotonic clock, the lease renewed every second (until the lease granted covers the rest of the turn, §45.19), `MoveAxis 0`, then the mount is seen standing still inside a 2.5 s settle (#2067, 2026-12-15). No mount reading steers it. A stop from outside ends the run and gets no renewal; every exit stops the motor; a refused motor command is `slew_failed` | `PolarAlignService.Turn.cs` |
| The turns go the profile's `polar_align.east_direction`; the first frame is looked for at the pole, each later one at the solve before it | `PolarAlignService.Stages.cs` |
| The fit is cross-checked against the told turns, sizes only (a driver that turns the other way still fits): `axis_fit_failed` when two points are closer than 20″ (the same field) or a solved turn is under 0.3 or over 3 times the told one (too far: 20° over at least, as for the photo after the turn; §45.19; first cut: more than 5° from it). Each turn was judged by its own photo before (`JudgeTurnOrFail`) | `PolarAlignService.Stages.cs` (`FitThreePointOrFail`), `PolarAlignService.TurnJudge.cs` |
| On a run from here a turn that ran long is taken off the turns after it (#2067): the photos say how far the motor has turned, and each next turn is what is left of the sweep, so the sweep ends where its plan checked it, on the way out, the way back (it goes to where the run began, or stays short of it on a mount that turns less than it is told) and the first turn after a 5° look. With less than half a step left the turn goes past that end only where the plan's own limits allow it; otherwise what is left does, down to 0.3 of a step, and under that the run ends as `not_safe_here` (a check with three points in hand finishes with them). An overrun of the last turn of a sweep cannot be prevented: only the photo after it shows it. From Home, on a mount with a counterweight, a turn is told as planned while it fits under level: what the photos show the motor turned since the mount stood at Home (since the start, on a mount that cannot find Home), the turn, one more overrun as large as the largest since then and the plan's tracking (2° at least) stay under 90°. A turn that does not fit is cut to the room there is, down to 0.3 of it, and under that the run ends as `not_safe_here` with `cause` `no_turn_left_from_home`. At the default 60°, stops that are all 6° late change no turn; all 12° late, only the check's third turn is cut and the counterweight ends at about 88° | `PolarAlignService.TurnJudge.cs` (`NextTurn`, `NextTurnFromHome`, `TurnBackAsync`), `PolarAlignService.Stages.cs` (`RunVerifyStageAsync`) |
| Two measurements, both on `polar_align.camera`: `align`, and after Done `verify` (§45.19; first cut: two stages started by name, `fine` and `check`); the `coarse` stage ("Rough first") is gone | `PolarAlignService.Stages.cs`, `Contracts/EquipmentDtos.cs` |
| Unchanged: the capture and solve plumbing, frames per point, the fit's σ, the live adjust loop, the Polar Aligner, the session log, the lease | `PolarAlignService.cs`, `PolarAlignService.MountStop.cs`, `PolarAlignService.Aligner.cs` |

Removed with it: the pre-flight list and the per-mount clearance, the start plan and its confirmation, the
session sweep origin and its 30° limit, the RA motor-direction test and its saved sign, the turn guards
(stall, time bound, Dec and pier-side watch, reading jump, runaway, arrival, clock-stop top-ups, the
field-rotation check, the Dec-spread warning), the fresh-read rules for planning and turning, the two
readings before each turn, the on-axis refusal and the 1° minimum cone, and `POST /polaralign/next`.
The API side is the 2026-11-24 entry of `design/API_CONTRACT.md`.

### 45.19 Done chains: Home, verify, Home (2026-11-24)

Joey's flow: **Home → Start → three-point measure → live knob adjust → Done → the mount goes Home → verify
(a second three-point measurement) → the mount goes Home → the user images.** One button starts it and one
button (Done) finishes it. There is no Check to start by name and no stage on Start.

| What | Where |
|---|---|
| Done (`POST /polaralign/complete`) answers at once and acts only while the run adjusts. The run task ends its loop, records the adjust readout (`last_result`, the `complete` row), stops the mount with the exit's own confirmed stop, ends the Polar Aligner's motors, and goes on by itself. At any other moment Done is an accept that does nothing | `PolarAlignService.Chain.cs` (`CompleteAsync`, `BeginVerifyAsync`), `PolarAlignService.cs` (`RunRoutineAsync`) |
| States after Done: `homing` → `checking` → `homing` → `checked`; `stage` is `verify` from Done on. `polar_align.stage` announces each, with `check_result` once the verdict is known (the last `homing`); `polar_align.checked` only once the mount is back Home, stopped, tracking off | `PolarAlignService.Chain.cs` (`VerifyAfterDoneAsync`), `PolarAlignService.Stages.cs` (`PublishStageAsync`, `FinishCheckedAsync`) |
| Home is the mount's own Find Home through `ITelescopeMediator.FindHome`, the seam the sequencer and End Night use. The run marks the motion (Stop sends AbortSlew; the REST endpoints refuse other moves), keeps its hold of the motion owner: its Find Home goes out as the holder's own move (`IMountMotionControl.ActAsHolder`), so every other GoTo, park or Find Home is still refused. The run's token (Stop) and a stop from outside end the wait. Tracking goes off before the last look at whether the run was stopped, and nothing that can wait stands between that look and the command; a cancelled Find Home is not sent. A Find Home that is refused or does not finish: `home_failed`; one in which the mount stands still, by its own readings against the sky: `home_stalled`, about 15 s after the command. The daemon's status can be many seconds old on a slow link, so before `home_stalled` the driver is asked whether the mount is at Home (`ReadAtHomeNowAsync`, 12 s at most, beside the wait): a yes starts the watch afresh and Find Home's own next look ends the trip, no answer is no proof and it is asked again. A Find Home that is not sent, because an earlier command still has no answer: `slew_failed` with `cause` `mount_not_answering` | `PolarAlignService.Chain.cs` (`GoHomeAsync`), `PolarAlignService.HomeWatch.cs`, `PolarAlignService.MountStop.cs` |
| The verify measurement is the align measurement again (over the same `turn_spread_deg`, in two turns of half of it, or in three of a third when a fourth point fits; tracking on for its turns), with the verdict beside the adjust readout at Done of the same run. A mount that cannot find Home makes no Home trip: its verify measurement turns the opposite way, back to where the run started | `PolarAlignService.Stages.cs` (`RunVerifyStageAsync`, `CheckResultFor`) |
| The verify measurement takes a fourth point on the same sweep (2026-12-25): three turns of a third of `turn_spread_deg`, so the tube ends where three points would leave it. It takes three where a fourth would add more than 20 s (its photos, the settle and the motor commands, but not how much longer a slow link takes to show the mount still; from the align points' own times, and once more from the check's own first point), would put two points under 40″ apart, or has no room for its longer tracking inside the counterweight, horizon and clearance limits; `check_solves_total` says how many. A repeat test keeps three | `PolarAlignService.FourthPoint.cs` (`CheckPointsAsync`, `FitCheckOfFour`), `PolarAlignGeometry.cs` (`FitAxisManyPoints`) |
| Measure again (`POST /polaralign/remeasure`, 2026-12-25), only while the run adjusts: the mount goes back to where the run began (Home, or two turns back on a mount that cannot find it and on a run from here) and the `align` measurement is taken again in the same run, with the turns, limits and stops of Start. From here the way is worked out afresh, with 1° to spare for where the timed turns back end, one photo is taken before the first turn back and one between the two (#2067), and with no safe turn left it is `polar-align-not-safe-here` and the run goes on adjusting | `PolarAlignService.MeasureAgain.cs`, `PolarAlignService.TurnJudge.cs` |
| After Done's stop the run's reading of the mount's stop count is taken again, so its own AbortSlew does not make the telescope service refuse the verify turns; a stop from outside still ends the run | `PolarAlignService.MountStop.cs` (`RebaselineAbortWatch`, `AbortBaselineSince`) |
| A solved turn is refused only under 0.3 or over 3 times the told turn (too far: 20° over at least, so that a turn cut to 5° may still run 12° over): a motor stop that stalls 1 to 4 s over Wi-Fi overruns a 10° turn at 2°/s by 2° to 8°, and three distinct points still fit the axis | `PolarAlignService.Stages.cs` (`MinSolvedTurnRatio`, `MaxSolvedTurnRatio`), `PolarAlignTurnJudge.cs` (`MostTurnDeg`) |
| The stop's confirmation counts a reading the mount sampled (`ReadAtUtc`) after the last stop round went out, whatever its age; each read is bounded by `TurnReadTimeout` (12 s), and a slower reply is not confirmed and read again within the window (20 s after the first round of stops, whatever the readings say; up to 8 s before it for a mount that is not connected). The exit and the turn share one check (`WatchUntilStillAsync`), and Stop waits for the run's own. A stop the mount took is sent again when a new sample shows motion, or while none comes in (two failed readings in a row, or 6 s); a mount that new samples show moving on after three rounds is reported at once; the (0, 0) placeholder and a missing reading never count | `PolarAlignService.StopCheck.cs` |
| No turn and no Find Home starts while the mount's connection is under 35 s old (`MovesMountConnectedFor`), for every driver: one may serve the position it connected with for 30 s, each time as new (the iOptron driver of AlpacaBridge 5 and 6), and a lost stop is not seen then. The age is the daemon's own session (`IMountMotionControl.ConnectedFor`), looked at before the first frame and before every move; `waiting_for_mount` tells the clients. Past 2 minutes of reconnects: `slew_failed`, cause `mount_reconnecting`. A mount that is not where the start saw it, or after a turn's wait not where it was before: `mount_moved`. A start from Home asks the driver for Home again before the first frame, however old the connection is, since the daemon's status lags behind the driver. The exit, which cannot wait, sends all three rounds of stops when the link came back in the middle of a move. Not seen: another program that connects the mount anew in the bridge | `PolarAlignService.MountWait.cs`, `PolarAlignService.StopCheck.cs` |
| A reconnect during a run no longer ends it or flags the pose at once: the run keeps measuring (and goes Home after Done), and the pose is flagged unverified at the run's end | `PolarAlignService.MountStop.cs` |
| A turn sends no lease renewal once the 3 s lease already granted outlasts the turn's end by 0.5 s, so the stop is never queued behind a renewal that stalls | `PolarAlignService.Turn.cs` (`TurnRaAsync`) |

Removed with it: the `stage` of Start and its `check` value, the Check from the adjust loop and its hand-over,
`check_step_deg`, `stop_tracking_when_done` and the hand-back of tracking after Done, and the readout kept
across runs for the next check to compare with. The API side is the 2026-11-24 "Done chains" entry of
`design/API_CONTRACT.md`.

---

## 46. Notifications system

In-app notifications only — no push, no email, no webhooks in the initial release (field users often have no internet). Every meaningful server event becomes a notification. Per-event opt-in/out, quiet hours, four severity levels with distinct UX treatments.

### 46.1 Delivery model

- Server emits events via existing WebSocket connection (the `/api/v1/stream` channel from §9)
- WILMA caches events locally; the **Notification Feed** is the persistent in-app view
- If WILMA is disconnected when an event fires: event is queued in Pi's SQLite `notifications` table; delivered on reconnect (oldest first)
- No third-party services (no FCM, no APNs, no SendGrid). Everything is LAN-local.

### 46.2 Severity levels and UX treatment

| Severity | Toast in WILMA | Audio | Vibration (mobile) | Feed entry | Badge | Acknowledgment |
|---|---|---|---|---|---|---|
| **info** | none (feed only) | — | — | yes | — | passive — auto-marked-read on view |
| **warning** | auto-dismiss toast (5 s) | — | — | yes | +1 | passive |
| **critical** | sticky toast until tapped | one chime | short pulse | yes | +1 | tap to acknowledge |
| **urgent** | full-screen modal | looping alarm (per §35.5) | continuous | yes | +1 | explicit user action required (e.g., [Emergency Abort] or [Acknowledge]) |

As built there is no `urgent` severity, and no severity starts a sound: the levels are info, warning, error and critical. The alarm of §35.5 rings for its own causes (#2467).

Quiet hours suppress info + warning (queue silently). Critical + urgent ALWAYS deliver regardless (safety + equipment failure can't wait).

### 46.3 Event catalog

The complete list of server events that produce notifications, with default severity. All severities are user-overridable per-event (§46.6).

**Sequence lifecycle:**
| Event kind | Default severity |
|---|---|
| `sequence.started` | info |
| `sequence.complete` | info |
| `sequence.paused` | warning |
| `sequence.resumed` | info |
| `sequence.aborted_manual` | warning |
| `sequence.aborted_safety` | critical |
| `target.switched` | info |

**Equipment:**
| Event kind | Default severity |
|---|---|
| `equipment.connected` | info |
| `equipment.disconnected` | warning |
| `equipment.reconnected` | info |
| `equipment.fault` | critical |

**Safety (also handled by §35 alarm system):**
| Event kind | Default severity |
|---|---|
| `safety.unsafe` | urgent |
| `safety.alarm` | urgent |

**Autofocus / plate solve:**
| Event kind | Default severity |
|---|---|
| `autofocus.complete` | info |
| `autofocus.failed` | warning |
| `platesolve.complete` | info |
| `platesolve.failed` | warning |

**Frames + quality:**
| Event kind | Default severity |
|---|---|
| `frame.captured` | **suppressed by default** (would be noisy — opt-in only) |
| `frame.quality_drift` | warning (per §40.7 HFR drift detection) |

**Cooler + guider:**
| Event kind | Default severity |
|---|---|
| `cooler.target_reached` | info |
| `cooler.target_failed` | warning |
| `guider.started` | info |
| `guider.lost_star` | warning |
| `guider.recovered` | info |
| `guider.dither_complete` | info |

**Meridian flip:**
| Event kind | Default severity |
|---|---|
| `meridian_flip.imminent` | info (with user-configurable advance warning, default 15 min) |
| `meridian_flip.starting` | info |
| `meridian_flip.complete` | info |
| `meridian_flip.failed` | critical |

**Polar align:**
| Event kind | Default severity |
|---|---|
| `polar_align.complete` | info |
| `polar_align.failed` | warning |

**Recovery (post-crash, per §28):**
| Event kind | Default severity |
|---|---|
| `recovery.started` | warning |
| `recovery.complete` | info |
| `recovery.failed` | critical |

**Storage (per §29 + §43):**
| Event kind | Default severity |
|---|---|
| `storage.low_space` | warning (configurable threshold; default <5% free) |
| `storage.unmounted` | urgent |
| `storage.remounted` | info |
| `backup.complete` | info |
| `backup.failed` | warning |
| `backup_stream.paused` | warning (§44 — disk full on WILMA, etc.) |

**Time / location:**
| Event kind | Default severity |
|---|---|
| `time_sync.required` | warning |
| `time_sync.drift_detected` | warning (drift > 30 s mid-session per §31) |

**Server lifecycle:**
| Event kind | Default severity |
|---|---|
| `server.starting` | info |
| `server.shutdown_imminent` | warning |
| `update.available` | info (per §33) |
| `update.applied` | info |
| `update.failed` | warning |

**Environmental:**
| Event kind | Default severity |
|---|---|
| `dew_detected` | warning (per §42) |
| `network.weak_signal` | warning (WILMA-side connection quality) |

### 46.4 WebSocket event shape

```json
{
  "type": "notification",
  "ts": "2026-05-19T03:14:15.234Z",
  "payload": {
    "id": "ntf_8K2x...",
    "event_kind": "frame.quality_drift",
    "severity": "warning",
    "title": "Image quality degrading",
    "body": "Autofocus completed twice in 12 min but HFR keeps rising — possible clouds. Check sky conditions.",
    "related": {
      "session_id": "sess_abc",
      "frame_id": "frm_xyz",
      "equipment_id": null
    },
    "actions": [
      { "label": "Pause Sequence", "endpoint": "/api/v1/sequence/pause" },
      { "label": "Dismiss", "endpoint": null }
    ]
  }
}
```

Some events come with optional action buttons (e.g., a `frame.quality_drift` notification offers [Pause Sequence] right in the toast).

### 46.5 Persistent storage on the Pi

```sql
CREATE TABLE notifications (
  id TEXT PRIMARY KEY,
  ts TIMESTAMP NOT NULL,
  event_kind TEXT NOT NULL,
  severity TEXT NOT NULL,           -- "info"|"warning"|"critical"|"urgent"
  title TEXT,
  body TEXT,
  payload JSON,                     -- full event-specific data
  related_session_id TEXT,
  related_frame_id TEXT,
  related_equipment_id TEXT,
  acknowledged BOOLEAN DEFAULT 0,
  acknowledged_at TIMESTAMP,
  acknowledged_by TEXT              -- which WILMA acknowledged
);
```

Auto-prune: keep last 30 days of info + warning; keep all critical + urgent indefinitely.

### 46.6 User preferences

Settings → Notifications panel in WILMA:

**Per-event opt-in/out** — list of all event kinds (§46.3) with:
- Toggle: notify yes/no
- Severity override: dropdown (info / warning / critical / urgent / suppressed)
- e.g., user can promote `frame.quality_drift` to critical, demote `cooler.target_reached` to suppressed

**Quiet hours:**
- Toggle: enable quiet hours
- Time range: start time → end time (server's local TZ)
- During quiet hours:
  - info: suppressed (still goes to feed; no toast/audio)
  - warning: suppressed (still goes to feed; no toast/audio)
  - critical: delivered with reduced volume audio (50%)
  - urgent: delivered at the volume of the device (as built: no such level, see §46.2)

**Defaults pre-filled** by the §37 wizard's notification screen (or implicitly with sensible defaults if user skips):

```json
{
  "quiet_hours": { "enabled": false, "start": "23:00", "end": "06:00" },
  "events": {
    "frame.captured": { "enabled": false },           // opt-in
    "target.switched": { "enabled": true, "severity": "info" },
    "sequence.complete": { "enabled": true, "severity": "info" },
    "safety.unsafe": { "enabled": true, "severity": "urgent" },
    "storage.unmounted": { "enabled": true, "severity": "urgent" },
    // ... rest at default per §46.3
  }
}
```

### 46.7 Notification feed UI (WILMA)

```
┌──────────────────────────────────────────────────────┐
│  Notifications                            ⚙  Mark all read  │
│  ──────────────────────────────────────────────────  │
│  🔴  Storage disconnected             3 min ago      │
│      USB drive disconnected. Sequence paused.        │
│      [Open Storage Settings]                          │
│                                                       │
│  🟠  Image quality degrading          12 min ago     │
│      Autofocus ran twice; HFR keeps rising —          │
│      possible clouds. [Pause Sequence]                │
│                                                       │
│  🔵  Target switched: M42 → NGC 6188  47 min ago     │
│                                                       │
│  🔵  Autofocus complete on L          1h 12m ago     │
│      HFR 1.42 → 1.18                                  │
│                                                       │
│  ... (older entries below, virtualized scroll)        │
└──────────────────────────────────────────────────────┘
```

- Severity icons: 🔵 info, 🟡 warning, 🟠 critical, 🔴 urgent
- Tap action button → executes the linked endpoint, marks acknowledged
- Tap row body → opens related session/frame if applicable
- Filter pills at top: [All] [Unread] [Critical+] [Last hour] [Last 24h]
- Persistent badge count in main app shell's notifications icon

### 46.8 API endpoints

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/notifications` | List notifications (paginated, filterable by severity / acknowledged / event_kind / date range) |
| `GET` | `/api/v1/notifications/{id}` | Single notification full payload |
| `POST` | `/api/v1/notifications/{id}/acknowledge` | Mark acknowledged |
| `POST` | `/api/v1/notifications/acknowledge-all` | Bulk acknowledge by filter |
| `DELETE` | `/api/v1/notifications/{id}` | Remove (rare — typically auto-pruned) |
| `GET` | `/api/v1/notifications/preferences` | Get user's notification preferences |
| `PUT` | `/api/v1/notifications/preferences` | Update preferences |

### 46.9 Future expansion paths

Out of scope for the initial release, queued in GAPS-ARA for future:

- **Push notifications** (FCM / APNs) — requires Firebase + Apple Developer accounts + privacy review
- **Email integration** — outbound SMTP from Pi (requires user to configure their mail server)
- **Discord / Slack webhooks** — POST notification payloads to user-configured webhook URLs
- **Generic webhook** — same shape, user-pasted URL
- **Notification scripting** — user-defined IFTTT-style "when X happens, do Y" rules (e.g., "when sequence.complete fires after 11pm, send IFTTT trigger to turn off observatory lights")

### 46.10 What "in-app only" means for unattended operation

The user said it best: "user may not have internet." In-app-only means:
- All notifications are deferred until WILMA reconnects
- Pi imaging continues regardless — the sequence doesn't pause just because WILMA isn't subscribing
- User wakes up, opens WILMA, sees the full feed of overnight events sorted by severity
- Critical events (USB unmount, safety abort) are still acted on by the Pi at the moment they happen (via safety policies §35); the notification just records "this happened and the policy fired"

---

## 47. Mosaic imaging (multi-panel)

Astrophotographers shoot multi-panel mosaics when a target is too large for one frame at their focal length — Andromeda at 2000mm, the Veil Nebula, Heart-and-Soul region, etc. NINA's Framing Assistant supports this; ARA preserves and modernizes the workflow in the **Planning tab's Frame mode** (the merged Sky Atlas + Framing surface, §25.5) with Stellarium Web Engine integration + mosaic-aware tracking.

### 47.1 What mosaic mode does

User defines an N×M grid of overlapping panels centered on a target. Each panel becomes a sub-target with a computed RA/Dec offset. The sequencer captures all panels (light + calibration). Stitching happens later in post-processing (PixInsight, Siril, AstroPixelProcessor — ARA does not stitch).

### 47.2 Building a mosaic in the Planning tab's Frame mode

UI flow:

1. User searches for / picks a target in the Planning tab (Stellarium Web Engine — §25.5)
2. Enables **Frame** and sets **Mosaic**: defines grid cols × rows (e.g., 3 × 2)
3. Sets overlap percentage (default **10%**; configurable 5-25%)
4. Optionally sets rotation angle (defaults to 0 if no rotator; else profile default)
5. The Stellarium framing overlay renders the panel grid as colored rectangles on the sky map — user sees exactly which areas each panel covers, can drag the whole mosaic to recenter, can rotate
6. User confirms → mosaic saved as a single logical entity with N×M panels

> **Implementation status (2026-10-12, #1146).** The Frame-mode FOV overlay and
> the **mosaic panel-grid preview** shipped; adding the framed grid to the
> sequence builds one target block per panel (`"<name> i/N"`, Center and Rotate
> at the framing angle) and registers a **mosaic project** on the daemon
> (`SqliteMosaicService`, `/api/v1/mosaics`). Per-panel completion is **derived
> from the frame catalog** (lights filed under each panel's block), not stored,
> so it survives restarts and Library deletes; the Library shows a Mosaics
> section. The §47.3 panel math below is the client's planetarium grid (sent as
> `panels`), with the daemon's optics-based spread as the fallback. See
> `design/API_CONTRACT.md` ("Mosaic projects persist", #1146) for the wire shape.

### 47.3 Panel math (computed server-side)

Given:
- `f` = telescope focal length (mm)
- `w_sensor`, `h_sensor` = sensor dimensions (mm) — derived from camera's pixel size × pixel count
- `overlap` = fractional overlap (0.10 = 10%)
- `cols`, `rows` = grid dimensions
- `center_ra`, `center_dec`, `rotation` = mosaic anchor

Per-panel field of view: `panel_fov_x = atan(w_sensor / f)`, `panel_fov_y = atan(h_sensor / f)` (radians)

Inter-panel center offset: `step_x = panel_fov_x * (1 - overlap)`, `step_y = panel_fov_y * (1 - overlap)`

Panel `(c, r)` center (where `c ∈ [0, cols-1]`, `r ∈ [0, rows-1]`):
```
dx = (c - (cols-1)/2) * step_x
dy = (r - (rows-1)/2) * step_y

# Rotate (dx, dy) by mosaic rotation
dx', dy' = rotate(dx, dy, mosaic_rotation)

# Convert to spherical offset from center
panel_ra  = center_ra  + dx' / cos(center_dec)
panel_dec = center_dec + dy'
```

(Spherical-projection corrections for large mosaics near the poles are needed in practice; ARA uses standard tangent-plane projection per NINA's existing math.)

**RA wrap handling (0h / 24h boundary):** per-panel `center_ra` is normalized via `((computed_ra + 360) % 360) % 360` before being passed to the mount or stored. Panels straddling RA 0h work correctly — e.g., a 6-panel mosaic centered at RA 23h45m with 1° panel spacing produces panel centers spanning 23h42m, 23h44m, 23h46m, 23h48m, 23h50m, 23h52m (and possibly wrapping into 00h01m, 00h03m for wider mosaics). NINA's `Coordinates` class handles this normalization correctly per the inherited math (`OpenAstroAra.Astrometry/Coordinates.cs`). §14.5 integration test suite includes a mosaic-across-RA-wrap test case (e.g., 5×5 mosaic centered at RA 23h55m) to prevent regression.

### 47.4 Panel scheduling — interleaved

ARA's sequencer runs panels in **interleaved order** by default (not sequential):

```
Instead of: panel(0,0) all-filters all-frames → panel(0,1) all-filters → ...
ARA does:   for filter in filters:
              for frame_index in range(per_panel_count):
                for (c,r) in panels:
                  slew to panel(c,r), capture 1 frame, dither
```

Why interleaved:
- All panels see roughly the same airmass, seeing, sky brightness at each stage
- Calibrating + stitching is more consistent
- Mid-session abort = each panel has roughly proportional data, not "panel 1 done, panel 6 zero"

Cost:
- More slews between panels (each transition = slew + plate-solve, ~30 s)
- Plate-solve verification per panel transition ensures position is correct

User can switch to **sequential** mode in the mosaic's settings if they prefer (e.g., very tight schedule, prefers to "finish" panels one at a time). Setting per-mosaic, not global.

### 47.5 Per-panel sub-target handling

Each panel is a target in the existing target system (§40) with:
- `name`: `"M31 Mosaic — panel 0,0"`, `"M31 Mosaic — panel 0,1"`, etc.
- `mosaic_id`: foreign key to the parent mosaic
- `panel_col`, `panel_row`: position within grid
- `center_ra`, `center_dec`, `rotation`: computed coordinates

Plate solving, autofocus, frame loop, dithering — all run per panel exactly as for any other target. The recovery flow (§28) works per panel.

### 47.6 Schema

As shipped in `SqliteAraDatabase.cs` (#1146). Completion is **not** a column:
a panel's light frames are the `frames` rows whose `target_name` is the
panel's block `"<name> i/N"` (1-based, row-major), so status, counts and the
newest frame are computed at read time. Earlier drafts of this section had a
`scheduling` column and a `(mosaic_id, panel_col, panel_row)` key; neither exists.

```sql
CREATE TABLE mosaics (
  id                     TEXT PRIMARY KEY NOT NULL,
  name                   TEXT NOT NULL,
  center_ra_deg          REAL NOT NULL,
  center_dec_deg         REAL NOT NULL,
  panels_x               INTEGER NOT NULL,   -- columns (clamped to 32)
  panels_y               INTEGER NOT NULL,   -- rows (clamped to 32)
  overlap_percent        REAL NOT NULL,
  position_angle_deg     REAL NOT NULL,
  frames_per_panel       INTEGER NOT NULL,   -- lights a panel owes to count as done
  created_at             TEXT NOT NULL,
  generated_sequence_id  TEXT
);

CREATE TABLE mosaic_panels (
  mosaic_id              TEXT NOT NULL REFERENCES mosaics(id) ON DELETE CASCADE,
  panel_index            INTEGER NOT NULL,   -- row-major, 0-based
  panel_x                INTEGER NOT NULL,
  panel_y                INTEGER NOT NULL,
  center_ra_deg          REAL NOT NULL,
  center_dec_deg         REAL NOT NULL,
  crosses_ra_wrap        INTEGER NOT NULL,   -- §47.3
  PRIMARY KEY (mosaic_id, panel_index)
);
```

### 47.7 API endpoints

As shipped (#1146; `design/API_CONTRACT.md` has the wire shapes):

| Method | Path | Purpose |
|---|---|---|
| `POST` | `/api/v1/mosaics` | Create a project (name, centre, grid, overlap, position angle, `panels` centres, `frames_per_panel`) |
| `GET` | `/api/v1/mosaics` | List projects, newest first (cursor-paged) |
| `GET` | `/api/v1/mosaics/{id}` | The plan |
| `GET` | `/api/v1/mosaics/{id}/panels` | Per-panel centre, `crosses_ra_wrap`, derived status / `frames_captured` / newest frame |
| `GET` | `/api/v1/mosaics/{id}/progress` | Panels done, current panel, frames owed per panel, frames so far |
| `DELETE` | `/api/v1/mosaics/{id}` | Remove the project (frames stay in the catalog) |

Not shipped: `PATCH` (edit a plan), `/build-sequence` (the client builds the
run), `/resume`, per-filter counts on `/panels`.

### 47.8 Storage layout for mosaic captures

Under the session's captures dir:

```
captures/<session-id>/
└── M31-mosaic/
    ├── panel-0-0/
    │   ├── L/   (all light frames for panel 0,0 with filter L)
    │   ├── R/
    │   ├── G/
    │   └── B/
    ├── panel-0-1/
    ├── panel-1-0/
    └── panel-1-1/
```

FITS headers include `MOSAIC` (mosaic name), `PANEL` (`"0,0"`), `PANELRA`, `PANELDEC`, plus all the standard session metadata from §39.3. Post-processing tools can use `MOSAIC` + `PANEL` to identify and group frames.

### 47.9 Mosaic-aware Resume Target

The §40.6 "Resume Target" workflow extends naturally to mosaics:

1. User picks a mosaic from the Image Library
2. WILMA calls `POST /api/v1/mosaics/{id}/resume`
3. Server analyzes panel completion:
   - Per panel, per filter: count frames vs target frame count from the original sequence
   - "Complete" = at least N frames per filter (configurable per panel/filter via "per-filter target count")
   - "Incomplete" = below threshold
4. Server returns a sequence draft that contains ONLY incomplete panels' filter passes, interleaved
5. New frames write to the same `captures/<session-id>/M31-mosaic/panel-X-Y/<filter>/` structure with `MOSAIC`/`PANEL` headers — they roll up cleanly into the existing mosaic rather than creating a duplicate

This means **a mosaic project across years**: user can shoot 2 panels one night, 2 more the next clear week, 2 more 6 months later, and ARA tracks panel-completion across sessions. WILMA's mosaic detail view shows the grid colored by completion (red = 0 frames, yellow = partial, green = complete).

### 47.10 Image Library — mosaic rollup view

In §40 Image Library, mosaics appear as a top-level grouping (alongside individual targets):

```
▼ M31 Mosaic — 3×2 grid, 10% overlap
   17h 42min total · 6 panels, 5 complete, 1 partial
   [Visualize Grid]  [Resume Mosaic]  [Capture Matching Flats — All Panels]

   ┌────┬────┬────┐
   │ ✅ │ ✅ │ ✅ │   row 1 — fully complete
   ├────┼────┼────┤
   │ ✅ │ ✅ │ 🟡 │   row 0 — panel (2,0) needs 6 more L + 4 R
   └────┴────┴────┘

   [drill-in: per-panel frame lists]
```

The visualization is the actual sky layout (rotated per mosaic rotation) so user sees the spatial relationship of completed vs incomplete panels.

### 47.11 What ARA does NOT do (post-processing concerns)

- **Stitching** — combining the N×M panels into a single image. User does this in PixInsight (mosaic plugin), Siril, ICE, AstroPixelProcessor, etc. ARA's job is capture + metadata; stitching is the user's processing pipeline.
- **Star matching across panel overlap regions** — same as above
- **Color calibration across panels** — same

ARA's contribution: ensure every panel's FITS file has consistent metadata, panels are captured under similar conditions (interleaved scheduling), and the user can return for missing data years later.

### 47.12 Profile defaults (set in §37 wizard or post-hoc Settings)

- Default mosaic overlap: 10%
- Default scheduling: interleaved
- Default per-filter frame count per panel: inherit from user's standard sequence preferences
- Mosaic naming pattern: `<target> Mosaic` (e.g., "M31 Mosaic")

### 47.13 Future expansion paths

- Adaptive panel sizing (variable focal length / FOV per panel — for super-wide mosaics combining wide-field and tighter panels)
- ARA-side stitching preview (low-res, just for sanity-check before user processes in PixInsight)
- Drift mosaicking (target drifts through FOV without slewing — for fast wide-field captures)

---

## 48. Auto-flats and dark library (sequence automation)

§39 covers the calibration philosophy + session-metadata-driven matching flats from past sessions. This section covers the *automation* layer — sequence step types that capture calibration during/after the imaging session without user intervention.

### 48.1 The "calibrate now or later" prompt (sequence start)

When a user starts a sequence, WILMA presents a one-time prompt asking whether to capture flats tonight:

```
┌──────────────────────────────────────────────────────┐
│  Capture calibration tonight?                        │
│  ──────────────────────────────────────────────────  │
│  Your sequence will use: L, R, G, B filters          │
│                                                       │
│  ○ Yes — flat panel at end of session                │
│  ○ Yes — sky flats at twilight                       │
│  ● No — capture them later                           │
│                                                       │
│  💡 ARA can recreate your exact equipment state —    │
│  focus per filter, rotator angle, sensor temp,       │
│  gain, offset — anytime from the Image Library.      │
│  Pick a past session → "Capture Matching Flats" and  │
│  the rig replays the geometry. (§39.5)               │
│                                                       │
│  ☑ Don't ask again — remember my preference          │
│                                                       │
│  [Start Sequence]                                     │
└──────────────────────────────────────────────────────┘
```

Three choices for flats:
- **Yes — flat panel at end of session** → server appends a `FlatPanelFlats` instruction to the sequence after the last imaging instruction
- **Yes — sky flats at twilight** → server appends a `SkyFlats` instruction triggered by morning astronomical twilight
- **No — capture them later** → no auto-append; user understands they can run §39.5 anytime to recreate

This prompt surfaces the §39.5 superpower at exactly the right moment — when the user is deciding whether to spend extra rig-time tonight on calibration or defer with confidence.

### 48.2 Preference persistence

User can opt out of the prompt with "Don't ask again — remember my preference":
- Profile gains a `calibration_capture_default` setting: `"ask" | "panel_at_end" | "sky_at_twilight" | "never"`
- Default = `"ask"` (the prompt is shown each sequence)
- Settings → Calibration in WILMA lets user change later

If "never" is set and user wants to capture occasionally, they manually add a `FlatPanelFlats` or `SkyFlats` instruction to the sequence editor.

### 48.3 Auto-flat step — `FlatPanelFlats` (preserved from NINA)

When the sequence reaches the `FlatPanelFlats` instruction (typically appended at end-of-night):

1. Server queries the sequence's prior instructions to detect which filters were used (live, from session DB)
2. For each filter:
   - Slew mount to the flat-friendly position (default: park position, or user-configured flat target)
   - Switch filter wheel to current filter
   - Move focuser to that filter's focus offset (so flats match imaging conditions)
   - Move the rotator to the lights' mechanical angle (CAA), and cool the camera to the lights' set-point
   - Turn on flat panel, set brightness, wait for stabilization
   - **Auto-exposure**: two test exposures fit a line through the panel's response (median of the frame's central area, pedestal fitted out), and the exposure and panel brightness are solved for `flat_target_percent` of the camera's own full scale (default 50% of its MaxADU, so 12-, 14- and 16-bit cameras all land mid-range). The solution is remembered per filter, gain and offset, so the next set starts from it
   - Capture N flats (default 30)
3. After all filters: turn off panel, log completion notification. The mount parks only when the user ticks it for that run in the Calibration dialog; end-of-session auto flats follow `post_flat_park_mount` (off by default — mount motion is opt-in)

Inherits NINA's existing implementation; ARA preserves verbatim.

### 48.4 Sky flats variant — `SkyFlats` (preserved from NINA)

When user picks sky flats:

- Sequencer waits until morning astronomical twilight starts (or evening if running backwards). Sky flats that Ara starts by itself after a night are for the next dawn only; flats that a person starts may still wait for the evening
- Slews to zenith (or user-configured sky-flat target — typically east in evening, west in morning to avoid the brightening/darkening direction)
- For each filter:
  - Auto-exposure to target ADU (sky brightness changes rapidly during twilight, so exposure time must adapt frame-to-frame)
  - Capture N flats per filter; adjust exposure as sky brightens/darkens
  - Stop if sky becomes too bright (overexposure) or too dim (insufficient stars-to-skybackground)

Inherits NINA's implementation.

### 48.5 Dark library — manual user-initiated, not prompted

Darks are NOT included in the sequence-start prompt for the initial release because:
- Darks don't match a specific session (they match camera + gain + temp + exposure — much more reusable)
- Building a dark library is typically a multi-hour overnight task, NOT a "tack onto tonight's imaging" thing
- Users typically build darks on cloudy/moony/full-moon nights when DSO imaging is impossible

User builds a dark library by:
1. Creating a new sequence in WILMA
2. Adding a `DarkLibraryInstruction` (NINA's existing instruction type, preserved)
3. Defining the matrix: list of (exposure, gain, temp) tuples + frames-per-combination
4. Running the sequence (typically overnight, unattended)

`DarkLibraryInstruction` semantics (preserved from NINA):
- For each (exposure, gain, temp) combination:
  - Set cooler target temp, wait for stabilization
  - Capture N frames with the camera's shutter closed (or in front of a dark cap)
  - Move to next combination
- Total runtime: hours to a full overnight, depending on matrix size

Bundled `dark-library.json` template (§38.7) gives users a starting point: typical CMOS combinations (30s × 5 gains × 3 temps × 50 frames = ~7,500 darks, ~7 hours).

### 48.6 Bias library

Bias frames are short-as-possible exposures with shutter closed — captures readout pattern. NINA's `TakeBiasExposures` instruction preserved. Typically:
- One bias library per camera + gain combination
- 100-500 frames per combo (stacks well, easy to capture in 1-2 minutes)
- Updated when user changes gain settings or replaces camera

User initiates manually; not part of the sequence-start prompt.

### 48.7 Calibration preference in profile schema

Profile JSON gains a `calibration` block (inside the existing safety/preferences area):

```json
{
  "calibration": {
    "capture_default": "ask",           // "ask" | "panel_at_end" | "sky_at_twilight" | "never"
    "flat_panel": {
      "target_percent": 50,             // share of the camera's MaxADU panel flats aim for
      "target_adu": 30000,              // superseded by target_percent for panel flats; kept for old profiles
      "target_adu_tolerance_pct": 5,
      "frames_per_filter": 30,
      "post_flat_park_mount": false     // end-of-session auto flats only; the dialog asks per run
    },
    "sky_flat": {
      "target_adu": 25000,
      "frames_per_filter": 20,
      "sky_target_azimuth": 90,          // east in morning, west in evening
      "sky_target_altitude": 75,
      "stop_at_max_adu": 50000,         // bail if oversaturated
      "stop_at_min_adu": 5000           // bail if too dark
    },
    "dark_library": {
      "default_frames_per_combination": 50,
      "default_temp_tolerance_c": 0.5
    }
  }
}
```

### 48.8 Settings → Calibration panel (WILMA)

Mirrors the schema above with editable fields, plus:
- "What ARA will do at sequence start" preview ("Will ask each time" / "Will capture sky flats automatically" / etc.)
- Link to §39.5 "Capture Matching Flats" workflow in Image Library

### 48.9 Future expansion paths

- **Scheduled dark library** — "build dark library every Sunday night if no sequence planned" — runs automatically when imaging is impossible
- **Smart dark management** — server identifies when dark library is stale (camera replaced, gain settings changed since last darks captured) and prompts user
- **Bias automation** — same model as flats prompt
- **Sky flat optimal target tracking** — server picks the best position by computing brightness gradient direction at the current twilight time (eastern sky brightens in dawn, western in dusk)

---

## 49. API documentation serving

ARA Core serves interactive Swagger UI documentation from its OpenAPI spec. Open access (no auth, per §67) — both the docs and the API itself, matching ASCOM Alpaca's convention.

### 49.1 Tool choice — Scalar (AOT-compatible Swagger UI replacement)

Original plan was `Swashbuckle.AspNetCore` + classic Swagger UI v5.x. Revised per §71 AOT decision: Swashbuckle relies on runtime reflection over MVC controllers, which is incompatible with `PublishAot=true`.

ARA uses **Microsoft.AspNetCore.OpenApi** (built-in, AOT-friendly, generates the spec at build time from endpoint metadata) to produce the OpenAPI document, and **Scalar.AspNetCore** to render the interactive docs UI. Scalar's rendering is visually similar to Swagger UI v5.x and equally familiar to ASCOM Alpaca consumers ([ascom-standards.org/api/](https://ascom-standards.org/api/) uses the same conceptual surface).

Source-of-truth spec is **generated** from endpoint metadata at build time (code-first per §71.3); `OpenAstroAra.Server/openapi.yaml` is committed for change tracking + Dart client generation and regenerated through `OpenApiContractSnapshotTest` (`OPENASTROARA_UPDATE_OPENAPI=1`), which fails CI when the committed file drifts from the mapped routes (#1131).

### 49.2 Endpoints

| Path | Returns |
|---|---|
| `/api/v1/docs` | Swagger UI HTML page (interactive API explorer) |
| `/api/v1/openapi.yaml` | Raw OpenAPI 3.1 spec (YAML) — for tools that consume the spec directly |
| `/api/v1/openapi.json` | Same spec, JSON format — Swagger UI fetches this |

All three are **open** — no auth required. Per §67, *all* endpoints (not just docs) are open in the initial release. future remote-access mode will gate state-mutating operations behind TLS + token.

### 49.3 Swagger UI styling

Match ASCOM's customizations for visual consistency:
- Hide the "base URL" input field (it's always the host the user is browsing)
- Hide the Swagger file description text
- Custom CSS pulled in via `Swashbuckle.AspNetCore`'s `InjectStylesheet` option
- Custom title: "OpenAstro Ara API"

```csharp
app.UseSwaggerUI(c => {
    c.SwaggerEndpoint("/api/v1/openapi.json", "OpenAstro Ara v0.0.1");
    c.RoutePrefix = "api/v1/docs";
    c.DocumentTitle = "OpenAstro Ara API";
    c.InjectStylesheet("/swagger-custom.css");
    c.DisplayRequestDuration();
    c.EnableFilter();
});
```

### 49.4 What the spec contains

Per §9 endpoint groups + later additions:

- Server (info, handshake, time-sync, storage, backup-stream, update)
- Equipment (per device type per Alpaca interface)
- Sequence (CRUD + run + import)
- Image (frames + previews + FITS + thumbnails)
- Session (history + matching-flats)
- Polar alignment
- Notifications
- Mosaic
- Calibration library
- Profiles

All request/response shapes typed via OpenAPI components. No authentication scheme declared in the initial release per §67. future remote-access mode will add a bearer-token scheme so Swagger UI's "Authorize" button works against remote endpoints.

### 49.5 "Try It Out" from the docs page

Swagger UI's built-in "Try It Out" works on every endpoint immediately — no auth setup required in the initial release per §67. Useful for:
- Debugging during development
- Power users exploring the API
- Plugin authors testing endpoints before integrating (when the plugin SDK ships — ROADMAP)

### 49.6 Where Swagger UI is reachable

Same port as the API (default 5400). On a Pi at `pi-observatory.local`:
- `http://pi-observatory.local:5555/api/v1/docs` — interactive docs
- `http://pi-observatory.local:5555/api/v1/openapi.yaml` — spec

WILMA's About panel can link to `<server>/api/v1/docs` so users discover it.

### 49.7 Future expansion

- Generated SDK packages from the OpenAPI spec for popular languages (Python, JavaScript, Go) — useful for plugin authors + community integrations
- Versioned doc browser (spec revisions as they accrue) — Swagger UI supports multi-spec selection

---

## 50. Session analytics + Stats dashboard

ARA's analytics layer is the feature designed to **leave NINA in the dust**. NINA captures rich session metadata but exposes almost none of it as insight. ARA mines that data to surface trends, correlations, equipment health, and milestones users have never had access to.

### 50.1 Why this matters as a differentiator

Astrophotography is high-effort, low-feedback. A user images for 6 hours, processes for another 6, and only then discovers their focuser drifted, their guiding got worse after midnight, or they wasted half the session on a target that was setting. ARA's analytics layer **closes that feedback loop**:

- "Your HFR creeps up 0.4 per 10°C drop — your tempcomp slope is wrong"
- "Guiding RMS doubles below 25° altitude — stop imaging Dragons before they're up that high"
- "Your camera's cooler power has crept up 18% over 6 months — sensor may be degrading"
- "You've spent 47h on Andromeda this year. Total integration target: 60h. ETA at your pace: 3 more clear weekends."
- "Tonight's frames have 0.3 better median HFR than your last M42 session — conditions are excellent"

NINA shows none of this. ARA does. It's a real differentiator because **the data is already captured** (per §39.3 session DB schema) — we just compute over it.

### 50.2 Data foundation — no new collection

All analytics derive from data already captured:

- `sessions` table (per §39.3): start/end, target, total frames, faults, recovery events
- `frames` table (per §39.3): per-frame HFR, star count, ADU stats, focus position, rotator angle, temp, filter, gain, offset, captured-at
- `polar_alignments` table (per §45.13): final error, iterations
- `faults` table (per §42.5): timeline of equipment issues
- `notifications` table (per §46.5): event log
- PHD2 guide log: imported into a `guide_samples` table during session (RMS values per sample)
- Weather station data: ambient temp, humidity, dew point at capture time (already in FITS headers per §39.3, also indexed)

The analytics layer adds **one** new computation step: a per-frame **composite quality score** (per §50.10), stored as `frames.quality_score` REAL column. Computed at capture time + on-demand recomputation if scoring algorithm updates.

### 50.3 Stats dashboard structure

New top-level tab in WILMA's main app shell, alongside Sequence/Imaging/Sky Atlas/Image Library/Logs: **Stats**.

Sub-views (left rail navigation):

```
Stats
├── Overview              — landing page, recent-night summary + headline metrics
├── Targets               — per-target rollups, progress tracking
├── Focus & Temperature   — HFR-vs-temp analysis per filter
├── Guiding               — RMS trends, correlations
├── Frame Quality         — distribution + composite score histograms
├── Equipment Health      — cooler power trend, mount accuracy, fault rates
├── Session Efficiency    — time breakdown, frame yield
├── Conditions            — frame quality correlated with weather + lunar
├── Achievements          — milestones + records (lightly gamified)
├── Calendar              — heatmap of imaging nights
└── Exports               — PDF/CSV/Astrobin output
```

### 50.4 Overview landing page

The default landing when user opens Stats. Six tiles:

```
┌────────────────┬────────────────┬────────────────┐
│  Last Night    │  This Month    │  This Year     │
│  4h 12m        │  47 hours      │  312 hours     │
│  144 frames    │  9 sessions    │  84 sessions   │
│  M42 + NGC6188 │  4 targets     │  18 targets    │
├────────────────┼────────────────┼────────────────┤
│  Best Target   │  Health Status │  Streak        │
│  Andromeda     │  All systems   │  🔥 4 nights   │
│  47h total     │  green         │  in a row      │
└────────────────┴────────────────┴────────────────┘
```

Below the tiles: 3-4 recent notifications + 1 hero chart (the year's monthly integration totals as a bar chart).

### 50.5 Targets view

Per-target rollups, sortable + searchable list:

| Target | Total Int. | Sessions | First Imaged | Last Imaged | Filters | Top HFR |
|---|---|---|---|---|---|---|
| Andromeda (M31) | 47h 12m | 14 | 2024-08-12 | 2026-05-15 | L,R,G,B,Hα | 1.18 |
| Dragons of Ara (NGC 6188) | 18h 30m | 6 | 2025-03-22 | 2026-04-30 | Hα,OIII,SII | 1.42 |

Tap a target → target detail page with:
- Per-filter integration breakdown (stacked bar)
- Cumulative integration over time (line chart)
- Per-session quality trend (HFR + star count over sessions)
- Plate-solve consistency check: did rotation/center drift across sessions? (important for multi-year stacking per §40.6)
- "Capture more data" CTA → §40.6 Resume Target flow
- "Capture matching flats" CTA → §39.5 flow

### 50.6 Focus & Temperature view

Killer chart: **HFR vs sensor temperature, scatter plot per filter, with linear regression**.

```
Filter L:  HFR
1.8 ┤              ●●
1.5 ┤        ●●● ●●●         ← regression: HFR = 1.2 + 0.05 × (T₀ - T)
1.2 ┤●●●●●●●●●                slope = 0.05 per °C
    └────────────────► sensor temp °C
   -15  -10  -5  0  +5
```

- Each dot = one captured frame
- Linear regression line + R² value
- Configured tempcomp slope from profile shown as reference (different color line)
- Insight callout: *"Measured slope is 0.05; your profile says 0.04. Consider updating to match reality."*

Across all filters: stacked or per-filter subplots. Filter-specific insights expose focus offsets that may need recalibration.

### 50.7 Guiding view

PHD2 RMS data over time:

- **RMS over recent sessions** — line chart per night, separate RA + Dec
- **RMS distribution histogram** — most sessions cluster around 0.5"; outliers reveal bad nights
- **RMS vs altitude** — scatter, reveals "guiding gets worse at low alt"
- **RMS vs wind speed** (if weather connected) — scatter, reveals wind sensitivity
- Per-session detail: RMS over the night with annotations for dithers / meridian flips / focus events

Insight examples:
- *"Your last 5 sessions averaged 0.42" RMS. The 5 before averaged 0.31". Something has changed — check belt tension, balance, cable drag."*
- *"RMS doubles when wind > 12 km/h. You may want to add a wind threshold to your safety policy (§35)."*

### 50.8 Frame Quality view

Composite quality score per frame (computed by §50.10). Three sub-views:

- **Distribution histogram** — quality score across all frames in selected date range, per filter
- **Quality over time of night** — scatter or rolling average; reveals transparency degradation patterns
- **Quality vs HFR + star count + ADU** — multi-dimensional view; lets user see what drove low scores

Pulls from this: the **"Best Frames" auto-sort filter** in the Image Library (§40) — user clicks "Show top 80%" and ARA filters frames by composite score.

### 50.9 Equipment Health view

Trends per equipment type. Cards:

- **Camera cooler power** — power draw to maintain set temp, trended over months. Rising = sensor degradation or thermal grease aging.
- **Mount tracking accuracy** — guide RMS as a proxy; trend over time. Reveals lubricant aging, belt stretch.
- **Filter wheel position errors** — frequency of EFW retries from §42. Rising = mechanical wear.
- **Focuser drift** — position drift between sessions at same temp. Reveals slop / backlash growing.
- **Disconnect frequency** — equipment disconnect events per type, per session. Reveals cable/connector issues.

Each card has a sparkline + a status indicator (green/yellow/red based on configurable thresholds) + a "View Detail" button drilling into the underlying data.

### 50.10 Composite quality score algorithm

For each captured frame:

```
quality_score = w1 * normalize(hfr_inverse)
              + w2 * normalize(star_count)
              + w3 * normalize(roundness)
              + w4 * normalize(median_adu_score)
              - w5 * normalize(eccentricity)
```

Where:
- `hfr_inverse` = 1 / HFR (lower HFR = better)
- `star_count` = stars detected
- `roundness` = average star roundness (1.0 = perfect circles)
- `median_adu_score` = closeness to user-configured ideal ADU (peaks at ideal, drops on either side)
- `eccentricity` = average star eccentricity (lower = better tracking)

Weights `w1..w5` default to `[0.4, 0.2, 0.15, 0.1, 0.15]` — configurable per profile. Normalized to 0-100 scale per filter (since narrowband filters have inherently fewer stars than broadband).

Stored as `frames.quality_score` REAL. Recomputed on capture. Algorithm version tracked so we can recompute if formula evolves.

### 50.11 Session Efficiency view

Time breakdown per session:

```
M42 session 2026-05-18 — 4h 32m total
████████████████████████████░░░░░░░░░░  Light frames (75%, 3h 24m)
███░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░  Autofocus (5%, 14m)
██░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░  Dither + settle (3%, 8m)
██░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░  Plate solve (3%, 8m)
█████░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░  Meridian flip (8%, 22m)
█░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░  Slew + filter changes (2%, 5m)
██░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░  Idle / waiting (4%, 11m)
```

Insight callout examples:
- *"Your meridian flip took 22 minutes; typical is 8-12. Plate-solve retried 3 times — check polar alignment."*
- *"Autofocus consumed 14 minutes across 4 runs. Consider lowering AF cadence (e.g., trigger only on >3°C temp change instead of every 90 min)."*

Per-session efficiency score (% light-frame time) plotted over recent sessions.

### 50.12 Conditions view

Frame quality correlated with environmental factors (when weather + lunar data available):

- **Quality vs ambient temperature**
- **Quality vs humidity**
- **Quality vs lunar illumination + lunar distance from target**
- **Quality vs altitude of target (airmass)**

These are scatter plots with smoothed trend lines. Surfaces insights like:
- *"Your imaging is consistently 15% worse when Moon > 60% illuminated and within 30° of target. Consider scheduling those nights for narrowband only."*
- *"Quality drops 8% per 10°C ambient temp drop — your dew heater may not be keeping up. Increase its power output."*

### 50.13 Achievements + milestones (lightly gamified)

Small ARA-flair feature for engagement. Tracks:

- **Streaks**: consecutive nights with imaging (encourages clear-night follow-through)
- **Records**: longest single session, most frames in one night, most targets in one session
- **Milestones**: first 10h on a target, first 100h total, first imaging across all 12 Messier seasons, etc.
- **Discovery badges**: first plate solve, first mosaic, first narrowband filter used, etc.

Achievements appear in a dedicated panel; recent achievements show as notification celebrations (info severity, never blocking).

Not heavy gamification — no points, no leaderboards. Just light "milestones along your astro journey" surfacing.

### 50.14 Calendar heatmap

GitHub-contributions-style calendar of imaging activity:

```
        Jan  Feb  Mar  Apr  May  Jun  Jul  Aug  Sep  Oct  Nov  Dec
Mon    ░░░  ▒▒░  ▓▓▓  ░▒▒  ▓▒░  ░░░  ░░░  ▓▒▒  ▓▓▓  ▒▒░  ▒▒▒  ▓▓▒
Tue    ░░░  ░▒░  ▒▓▓  ▒▒░  ▓▒▒  ░░░  ░░░  ▒▒▒  ▓▓▒  ▓▒░  ▒▓▓  ▓▓▒
...
```

Color intensity = frames captured (or hours integrated). Hover a day → session summary popup. Reveals patterns: "I always image on Thursdays" / "summer monsoon kills June for me" / "I peaked in October last year."

### 50.15 Exports

User can export analytics for sharing, archival, or external processing:

- **PDF report per target** — "Andromeda Imaging Summary" with all charts, sessions, sample frames. Useful for documenting projects or sharing with imaging groups.
- **CSV export of session data** — `sessions.csv`, `frames.csv`, `quality_scores.csv`. Power users analyze in Python/R/Excel.
- **Astrobin-format JSON** — pre-fills target + integration + filters for Astrobin posting. Saves the user from manually entering the info.
- **Equipment health PDF** — useful for warranty claims or mechanic consultations

### 50.16 API endpoints

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/stats/overview` | Tile data for §50.4 (last night, this month, this year, etc.) |
| `GET` | `/api/v1/stats/targets` | Per-target rollups |
| `GET` | `/api/v1/stats/targets/{name}` | Single-target detail (filter breakdown, cumulative integration, quality trend) |
| `GET` | `/api/v1/stats/focus-temp` | HFR-vs-temp data per filter for §50.6 |
| `GET` | `/api/v1/stats/guiding` | Guide RMS data per session + aggregates |
| `GET` | `/api/v1/stats/quality` | Quality score distributions + over-time |
| `GET` | `/api/v1/stats/equipment-health` | Per-equipment health metrics |
| `GET` | `/api/v1/stats/efficiency/{session_id}` | Time-breakdown analysis |
| `GET` | `/api/v1/stats/conditions` | Quality-vs-conditions correlations |
| `GET` | `/api/v1/stats/achievements` | List of unlocked milestones |
| `GET` | `/api/v1/stats/calendar` | Heatmap data (frames/hours per day) |
| `POST` | `/api/v1/stats/exports` | Generate an export (body: type + filters); returns download URL |

All endpoints accept date-range filters (`from`, `to`) for time-bounded analysis.

### 50.17 Charting + rendering

Flutter charting via **`fl_chart`** package — open-source, MIT, mature, covers line/bar/scatter/pie. Handles all chart types in §50.

For the calendar heatmap (§50.14): custom widget via Flutter `CustomPaint` since no off-the-shelf package matches GitHub-contributions-style well.

PDF generation: **`pdf`** package (Flutter, pure Dart). Generates client-side from the analytics data, no server round-trip needed.

### 50.18 Performance + caching

Analytics queries can be expensive on large datasets (years of frames). Two-tier caching:

- **Server-side materialized views** — daily aggregates pre-computed nightly into `stats_daily` table. Most queries hit the materialized view, not raw `frames`. Refreshed by a nightly background job.
- **Client-side response cache** — WILMA caches API responses with TTL (5 min for "Overview" tile data; 1 hour for trend charts). User pull-to-refresh forces a fresh fetch.

Heaviest charts (HFR-vs-temp with all-history) downsample on the server side (max 10k data points per chart) to keep frontend rendering snappy.

### 50.19 Shipped vs deferred — honest scope split

**Changed 2026-12-17 (ADR 0027):** both looks of the app now show one Stats page: the Overview, the Calendar heatmap, Best Frames and the Achievements. The Targets view, the Focus & Temperature, Guiding and Frame Quality charts and the export menu shipped and were then removed from the app. Their API endpoints stay. The split below is the original plan.

User wants the full dashboard. Here's the honest split given the engineering reality:

**Ship in the initial release:**
- §50.2 data foundation (already captured)
- §50.4 Overview tiles
- §50.5 Targets view + per-target detail
- §50.6 Focus & Temperature charts
- §50.7 Guiding charts
- §50.8 Frame Quality histogram + Best Frames auto-sort
- §50.10 Composite quality score (computed on capture)
- §50.14 Calendar heatmap
- §50.15 CSV export
- §50.16 API endpoints (all of them — server-side is straightforward)

**Deferred (ROADMAP):**
- §50.9 Equipment Health (requires careful threshold-tuning per equipment type)
- §50.11 Session Efficiency (requires instrumenting per-instruction timing in the sequencer — preserved from NINA but needs analytics hookup)
- §50.12 Conditions correlation (requires reliable weather data; many users don't have weather stations)
- §50.13 Achievements (nice but not essential; defining "interesting" milestones takes design iteration)
- §50.15 PDF + Astrobin exports (PDF generation is real work; Astrobin format is small)

That's still substantial — it leaves NINA's "no analytics" approach in the dust without overscoping.

### 50.20 Privacy

All analytics computed and stored locally on the Pi. **No telemetry leaves the user's network** (per §18.C). Calendar heatmaps, target lists, equipment health — all stay on the user's USB drive. ARA never aggregates user data across users.

If a user wants to share their analytics (e.g., PDF report to an astrophotography group), it's their explicit action via §50.15 exports.

---

## 51. Real-time acquisition diagnostics + smart corrections

§50 mines historical session data for retrospective insight. **§51 does the same analysis at the moment of capture and acts on it.** As each frame completes, ARA Core analyzes the multiple quality signals together, diagnoses WHY conditions changed, and either auto-corrects the rig or surfaces a precise, actionable notification — not "HFR went up" but **"clouds passing — pause until they clear"** or **"focuser drifted, refocusing"** or **"target at 7° altitude in the trees — advance to next target."**

This is the section designed to leave NINA, ASIAir, SharpCap, and competitors visibly behind. NINA detects HFR drift; ARA *diagnoses what caused it* and acts.

### 51.1 The signals (per-frame, already captured)

Each completed frame writes these metrics to the session DB (per §39.3 + §50.10):

| Signal | What it tracks |
|---|---|
| `hfr` | Half-Flux Radius (focus quality) |
| `star_count` | Stars detected above threshold |
| `roundness` | Average star roundness (1.0 = circular) |
| `eccentricity` | Average star eccentricity (0 = round, 1 = streak) |
| `median_adu` | Median background ADU |
| `background_gradient` | Vignette/light-pollution gradient steepness |
| `gain` / `offset` / `exposure` | Capture parameters |
| `set_temp` / `ccd_temp` | Cooler state |
| `ambient_temp` / `humidity` / `dew_point` | Weather (if connected) |
| `altitude` | Target altitude at exposure midpoint |
| `airmass` | Computed from altitude |
| `lunar_illumination` / `lunar_separation_deg` | Moon state |
| `plate_solve_result` | Solve success/failure for the frame |
| `guide_rms_total` / `guide_rms_ra` / `guide_rms_dec` | PHD2 RMS during exposure |
| `guide_star_lost_events` | Times guide star was lost during exposure |
| `composite_quality_score` | Per §50.10 |

Server keeps a **rolling buffer** of the last 10 frames' signals in memory for pattern detection.

### 51.2 The diagnostic decision tree

After each frame, server runs a rule-based diagnostic. The key insight: **multi-signal patterns disambiguate causes** that single signals can't.

| Pattern (current frame + rolling buffer) | Likely cause | Severity | Auto-action |
|---|---|---|---|
| HFR rising over 3 frames, star count stable, background stable, eccentricity stable | **Focuser drift** | warning | **Auto-refocus** on the current filter |
| Star count dropped >40% over 2 frames, HFR rising, background stable | **Clouds passing** | warning | Pause sequence; resume when star count recovers |
| Star count dropped to <5 (essentially zero), no HFR/background info reliable | **Aperture blocked** (tree, dome shutter, dew, cable across scope) | critical | Pause + notify *"Aperture may be blocked — check for trees, dew, or obstructions"* |
| Stars + HFR + roundness all stable, but median_adu rising over 5+ frames | **Light pollution increasing** (dawn approaching, Moon rising, neighbor's lights) | warning | Notify; suggest switching to narrowband if available |
| Eccentricity rising, HFR + star count + background stable | **Wind or tracking issue** | warning | Pause + check guide RMS; if guide RMS also up → pause until conditions improve |
| Guide RMS spike + guide_star_lost_events > 0 | **Clouds blocking guide star** | warning | Pause; resume when star reacquired |
| Plate solve failed N consecutive times mid-sequence | **Off-target or heavy clouds** | warning | Re-slew + blind plate solve; if still fails → notify |
| Target altitude < profile soft threshold (default 30°), trending down | **Target setting** | info | Notify "M42 at 22° and dropping — consider advancing to next target" |
| Target altitude < profile hard threshold (default 5°), trending down | **Target below horizon** | warning | Auto-advance to next target in sequence (per §28 logic) |
| HFR rising + cycling-degradation pattern (good after AF, degrades, AF retriggers, repeats) | **Transient atmospheric** (already covered §40.7) | warning | Notify "Autofocus isn't catching this — likely clouds or seeing" |
| CCD temp drifting from set_temp by >3°C | **Cooler struggling** (warm ambient, cooler failure) | warning | Notify; if persistent, suggest pausing |
| Humidity near 100% + ambient at dew point + HFR rising gradually | **Dew formation** (already covered §42) | warning | Notify "Dew suspected — check optics and heaters" |
| Frame quality score dropping monotonically over 5+ frames, no clear single-signal cause | **General degradation** (unknown) | info | Notify with current signal readout; let user investigate |

Decision-tree implementation: ~200 lines of Dart-port-of-C# in `OpenAstroAra.Sequencer/Diagnostics/AcquisitionDiagnostics.cs`. Pure-function: takes current frame metrics + rolling buffer, returns a `Diagnosis { cause, severity, suggested_action }`.

### 51.3 Auto-correction actions

When diagnosis returns an action, server may execute it autonomously, depending on user policy (§51.5):

| Action | What it does |
|---|---|
| `auto_refocus` | Triggers autofocus on the current filter; resumes capture after |
| `pause_until_recovery` | Pauses sequence; resumes when the inverse-signal recovers (star count > threshold again, etc.) |
| `skip_to_next_target` | Marks current target as "skipped due to altitude/conditions" in session log; advances to next |
| `re_slew_and_plate_solve` | Forces a fresh slew + plate solve to recover from off-target |
| `notify_only` | No autonomous action; just informs user with diagnosis |
| `safety_abort` | Hands off to §35 safety policy (only triggered by truly bad conditions, e.g., sustained dew + tracking loss + altitude below hard floor) |

### 51.4 Real-time UI in WILMA

Two surfaces:

**Health Indicator in main app shell (always visible during sequence):**

```
┌─────────────────────────────┐
│  🟢 All systems nominal     │
│  HFR 1.42 | Stars 487       │
│  Guide 0.42" | Air 1.1      │
└─────────────────────────────┘
```

Three states:
- 🟢 **Green** — all signals within nominal ranges
- 🟡 **Yellow** — one or more signals degraded, advisory only (or auto-action being taken, e.g., refocus running)
- 🔴 **Red** — significant degradation; sequence paused or action recommended

Tap → opens the Diagnostic Panel.

**Diagnostic Panel** (slide-over or modal):

```
┌──────────────────────────────────────────────────────┐
│  Acquisition Diagnostics                              │
│  ──────────────────────────────────────────────────  │
│  🟡 Clouds passing — pause until clear                │
│                                                       │
│  Last 5 frames star count: 487 → 432 → 290 → 156 → 47│
│  HFR rising: 1.42 → 1.55 → 1.78 → 2.41 → 3.20         │
│  Background ADU stable: ~1100                         │
│  → Pattern matches "transient clouds"                 │
│                                                       │
│  ARA will: pause sequence; resume when star count     │
│            recovers to >300 (currently 47)            │
│                                                       │
│  Recent live preview:                                 │
│    [thumbnail of latest frame — visibly cloudy]       │
│                                                       │
│  [Override — keep imaging]  [Stop sequence]           │
└──────────────────────────────────────────────────────┘
```

The diagnostic explains the WHY in plain language and shows the underlying numbers. Builds user trust ("how does ARA know it's clouds?") and teaches users to read the same signals themselves over time.

### 51.5 User policy — aggression dial

Profile gains a `realtime_diagnostics` block:

```json
{
  "realtime_diagnostics": {
    "mode": "notify_only",     // "aggressive" | "balanced" | "conservative" | "notify_only"
    "auto_refocus_threshold": 1.5,   // HFR multiplier triggering refocus
    "auto_skip_target_below_alt_deg": null,  // null = use profile hard threshold (§28)
    "pause_on_cloud_detection": true,
    "pause_threshold_star_count_drop_pct": 40,
    "max_consecutive_solve_failures_before_reslew": 3
  }
}
```

Modes:

- **aggressive** — ARA acts on warnings (auto-refocus, auto-pause, auto-skip) without asking; maximizes uptime
- **balanced** — acts on critical signals (pause for clouds, refocus for focus drift); notifies on warnings; user decides
- **conservative** — notifies only; doesn't auto-correct; user takes action manually
- **notify_only** *(current default)* — alerts but never acts; for users who want full manual control. The Diagnostic Panel + Health Indicator + per-frame FITS metadata enrichment all still run; ARA simply doesn't take autonomous corrective action

**Why notify_only is the initial default (instead of balanced):**

1. **Thresholds are uncalibrated.** The 40% star-drop threshold, HFR 1.5× refocus trigger, etc. are educated defaults — not per-user-tuned values. per-user threshold calibration (§51.9) is on the `P1`–`P5` issue backlog; until then, the risk of false-positive auto-actions outweighs the benefit. A spurious auto-pause during a clean Bortle 1 session would teach users to distrust + disable the feature entirely.
2. **Matches competitor posture.** NINA has no smart corrections at all. ZWO ASIAir auto-pauses only on hardware safety signals (cloud sensor, rain). `notify_only` aligns ARA's out-of-box behavior with what users already expect from the rest of the ecosystem.
3. **First-do-no-harm.** The diagnostic value (you see WHY a frame went bad) is preserved without surprise behavior. Power users who want auto-correction opt into `balanced` / `aggressive` in Settings → Diagnostics; that's a deliberate "I trust the smart features" choice rather than a default surprise.

When `balanced` graduates to being the default depends on telemetry from real users (per-user calibration must work reliably first). Until then, opt-in.

Settings → Diagnostics has the mode picker; no wizard screen added in the initial release (the default of `notify_only` is safe; users discover the picker via §61 search or while exploring Settings). Mode picker is registered in §51.12.

### 51.6 Server-side monitor loop

After each frame is finalized (post-FITS-write, post-preview-generation, post-quality-score-computation):

```
1. Append frame metrics to rolling buffer (drop oldest if > 10 frames)
2. Run diagnostic decision tree → returns Diagnosis object
3. If Diagnosis.severity != none:
     a. Log to faults table + notifications table
     b. If diagnostics.mode permits auto-action AND action is autonomous:
          - Execute the action (refocus / pause / skip)
          - Emit `diagnostic.action_taken` WebSocket event
     c. If action is "notify_only":
          - Emit `diagnostic.advisory` WebSocket event
4. Continue with next exposure
```

Total overhead per frame: < 50ms on Pi 5. Negligible vs the 30+ seconds of exposure.

### 51.7 API endpoints

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/diagnostics/current` | Current health status + most-recent diagnosis (for the Health Indicator) |
| `GET` | `/api/v1/diagnostics/buffer` | Rolling buffer of last N frames' metrics (for the Diagnostic Panel) |
| `GET` | `/api/v1/diagnostics/history?session_id=...` | All diagnostics fired in a session |
| `POST` | `/api/v1/diagnostics/override` | User overrides an auto-action ("no, keep imaging") |
| `PUT` | `/api/v1/diagnostics/policy` | Update user's diagnostic policy (mode + thresholds) |

WebSocket event types:

```json
{ "type": "diagnostic.advisory", "payload": { "cause": "clouds_passing", "severity": "warning", "signals": {...}, "suggested_action": "pause_until_recovery", "auto_action_taken": false } }
{ "type": "diagnostic.action_taken", "payload": { "cause": "focuser_drift", "action": "auto_refocus", "details": "Triggered AF on filter L" } }
{ "type": "diagnostic.recovered", "payload": { "cause": "clouds_passing", "duration_seconds": 423 } }
```

### 51.8 Per-frame metadata enrichment

Each frame's FITS header (per §39.3) is enriched with the diagnostic context at capture time:

| New FITS keyword | Value |
|---|---|
| `ARA-DIAG` | Active diagnosis name if non-nominal (e.g., `"clouds_passing"`); empty if green |
| `ARA-QSCORE` | Composite quality score (from §50.10) |

Post-processing tools and ARA's own §50 Frame Quality view can filter by diagnostic state — e.g., "show me all frames captured during cloudy windows" or "exclude all `clouds_passing` frames from stacking."

### 51.9 Learning over time (future expansion)

Rule-based diagnosis is what ships today. Future expansion adds:

- **Per-user calibration** — threshold-tuning from observed normal ranges. After a few sessions, ARA learns what "normal" star count looks like for the user's gear, sky, location; adjusts diagnostic thresholds rather than relying on global defaults.
- **ML pattern detection** — small on-device model trained on user's labeled diagnostic events ("yes, that was clouds" / "no, that was just dew"); improves diagnosis accuracy
- **Predictive alerts** — e.g., "based on the last 3 nights, you usually hit dew formation around 03:30 — your dew heaters typically don't keep up" → suggest enabling heaters proactively

All optional; user explicitly opts in to the learning system (no silent ML on private data).

### 51.10 Comparison to competitors

| Capability | ASIAir | NINA | SharpCap | ARA |
|---|---|---|---|---|
| HFR threshold alert | Yes | Yes | Yes | Yes |
| Multi-signal pattern diagnosis | No | No | Limited | **Yes** (§51.2) |
| Cause-naming notifications ("clouds passing" vs just "HFR up") | No | No | No | **Yes** |
| Auto-pause on cloud detection | No | No | No | **Yes** |
| Auto-correction (refocus, skip target, re-slew) | Limited | Manual | No | **Yes** |
| Configurable aggression level | No | Threshold settings only | Limited | **Yes** (§51.5) |
| Per-frame diagnostic FITS metadata | No | No | No | **Yes** (§51.8) |
| Learning over time (future) | No | No | No | **Planned** |

This is the section that's worth showing in marketing screenshots: a side-by-side of "ARA detected: clouds passing, pausing until recovery (4 frames in queue)" vs ASIAir's "HFR is high."

### 51.11 Shipped vs deferred — honest scope split

**Shipped:**
- Diagnostic decision tree (§51.2) with all 12 patterns — runs on every frame regardless of mode
- Auto-actions defined: `auto_refocus`, `pause_until_recovery`, `skip_to_next_target`, `re_slew_and_plate_solve`, `notify_only`, `safety_abort`
- Real-time Health Indicator + Diagnostic Panel UI (§51.4) — always visible during a session
- User policy / aggression dial (§51.5) with 4 modes
- **Default mode: `notify_only`** — diagnostics run + surface in UI + enrich FITS metadata, but ARA takes no autonomous action without explicit user opt-in
- Per-frame FITS metadata enrichment (§51.8)
- API endpoints + WebSocket events (§51.7)

**Future (ROADMAP):**
- Per-user threshold calibration (§51.9 first bullet) — once thresholds calibrate per user, `balanced` can become a safe default
- Promotion path: `balanced` becomes the default mode once telemetry confirms calibrated thresholds rarely false-positive
- ML pattern detection (§51.9 second bullet)
- Predictive alerts (§51.9 third bullet)
- More sophisticated patterns (we'll learn what works from real user feedback)

### 51.12 §61 search registry entries

- `diagnostics.mode` — keywords: `diagnostics mode, smart corrections, auto refocus, auto pause, auto skip, aggression dial, notify only, balanced, aggressive, conservative`
- `diagnostics.auto_refocus_threshold` — keywords: `hfr threshold, refocus trigger, focus drift sensitivity`
- `diagnostics.pause_on_cloud_detection` — keywords: `cloud detection, auto pause clouds, star count drop`
- `diagnostics.pause_threshold_star_count_drop_pct` — keywords: `star count drop, cloud sensitivity, pause threshold`
- `diagnostics.max_consecutive_solve_failures` — keywords: `plate solve failures, re-slew threshold, off-target detection`

---

## 52. Mount handling — Alpaca-only commitment + feature detection

### 52.1 Alpaca-only is a permanent architectural commitment

Decided in ADR 0003, with its one bounded addition for §77 planetary capture.

### 52.2 Bridge path for INDI / INDIGO users

Users with INDI or INDIGO equipment connect via a bridge that exposes the equipment as Alpaca:

- **INDIGO native Alpaca server** — INDIGO ships with an `-A` flag that exposes all connected INDIGO drivers as Alpaca devices on the local network. Zero-config for users already running INDIGO. Recommended path.
- **AlpacaPi** ([github.com/msproul/AlpacaPi](https://github.com/msproul/AlpacaPi)) — INDI → Alpaca bridge. Runs alongside INDI on the same Pi.
- **AlpacaBridge** ([github.com/AlpacaBridge](https://github.com/AlpacaBridge)) — bridges ASCOM COM (Windows) + USB drivers → Alpaca. Already the canonical equipment hub for ARA per §2.

ARA documentation (docs/DEPLOY.md + README) makes the bridge path explicit. Users coming from INDI ecosystems are pointed at these tools, not asked to wait for native ARA support that isn't coming.

### 52.3 Feature detection — no brand-specific code in ARA

ARA does **not** maintain a "known mount quirks database." Mount-specific logic is anti-pattern that defeats the abstraction layer. Instead, ARA queries Alpaca's standard capability flags + properties:

| What ARA needs to know | Standard Alpaca property |
|---|---|
| Can the mount Find Home? | `CanFindHome` |
| Can the mount park? | `CanPark` / `CanSetPark` |
| Slew speed options? | `AxisRates(TelescopeAxis)` |
| Settle time? | `SlewSettleTime` |
| Coordinate system? | `EquatorialSystem` |
| Alignment mode? | `AlignmentMode` |
| Tracking rates supported? | `TrackingRates` |
| Side of pier sensing? | `CanSetPierSide` / `SideOfPier` |
| Pulse guiding? | `CanPulseGuide` / `MaxPulseGuideRate` |
| Async slew? | `CanSlewAsync` / `CanSlewAltAzAsync` |
| Custom vendor commands? | `SupportedActions` (array of strings) |

ARA's UI adapts at runtime: if `CanFindHome = false`, the "Find Home" button is hidden. If `CanPulseGuide = false`, PHD2 is configured for ST4 guiding instead. Etc.

This is the standard Alpaca workflow. ARA doesn't second-guess it.

### 52.4 Sensible defaults, not brand-specific overrides

The wizard (§37) sets sensible defaults that work for any conformant Alpaca driver. Examples:

- Default slew settle time: 5 seconds (overridden by `SlewSettleTime` if the driver provides it)
- Default plate-solve tolerance after slew: 60 arcsec (per §28.2)
- Default meridian flip behavior: auto if `CanSetTracking = true` + `CanSlewAsync = true`, otherwise prompt
- Default tracking rate: sidereal

These are generic. Users override per-profile if needed. **Nothing in ARA's code says "if mount name contains 'iOptron CEM' then…"** — that path leads to brand-quirk cruft.

### 52.5 Optional first-connect conformance check

When ARA connects to an Alpaca mount for the first time, it can optionally run a lightweight conformance check (subset of ConformU's tests) and surface results:

- **Pass**: silent; mount is added normally
- **Warning**: e.g., *"Driver reports tracking but `CanSetTracking = false` — vendor bug? Behavior may be undefined."* — mount added but flagged
- **Fail (critical)**: e.g., driver returns malformed JSON or wrong types — surface error to user with link to driver project's issue tracker

This is **optional, off by default** in the initial release (requires implementation work). User toggle in Settings → Equipment → "Run conformance check on connection." a future release may turn it on by default as ARA's compliance testing matures.

Reporting workflow when a driver fails: ARA shows a "Report this issue" button that opens the driver's GitHub issues with a pre-filled bug report including the failing tests + Alpaca conformance test number. Encourages users to push driver quality upstream rather than have ARA work around bugs.

### 52.6 What about NINA's mount-specific code?

Decided in ADR 0003 (rule 2). During the Phase 8 port, ARA stripped NINA's brand-specific mount code. A driver discrepancy goes to the driver's author.

### 52.7 What future releases may add (without changing the core philosophy)

- **Community-curated tips file** — shared markdown file (e.g., `MOUNT_TIPS.md` in the open-astro/openastro-ara-community repo) where users contribute *user-knowledge* tips for specific mounts ("On Mach3, I found setting X helps for my setup"). This is documentation, not hardcoded behavior — ARA doesn't read it programmatically.
- **First-connect ConformU integration** — optional auto-run of the official ASCOM ConformU tool against connected mount, with results saved to the session log. Tightens feedback loop for surfacing driver bugs.
- **Driver version awareness** — show user a notification if a connected driver has a known bug fixed in a newer version (community-curated registry of "driver X v1.2.3 has issue Y, fixed in v1.2.4").

None of these change the core: **ARA stays Alpaca-only, trusts the standard, and pushes driver bugs upstream rather than working around them.**

### 52.8 Cross-section updates this commitment implies

- **§2.1** Equipment row — "Alpaca only" language is now permanent (not initial-release-only)
- **§6 / §20.3** Equipment provider abstraction stays at one implementation (`AlpacaEquipmentProvider`); the `IEquipmentProvider` interface need never be re-implemented
- **§37.2** Wizard's "Protocol choice" screen — drop INDI/INDIGO entirely (no "future support" placeholder). Just shows "ASCOM Alpaca" with a tooltip explaining the bridge path
- **§24 done criteria** — confirms Alpaca-only-forever as the architectural baseline
- **docs/DEPLOY.md / README** — explicit "If you have INDI/INDIGO equipment, run a bridge" guidance; link to AlpacaBridge, AlpacaPi, INDIGO Sky options

---

## 53. Accessibility (WCAG 2.2 AA, self-checked)

ARA commits to a **targeted accessibility baseline** that benefits many user groups beyond formally-impaired users — color-blind users (~8% of males), aging astrophotographers (median demographic is 50+), low-vision users, anyone using the app in bright dawn glare, anyone preserving night vision with a red headlamp, anyone keyboard-navigating on desktop, and observatories/outreach orgs that need to comply with ADA / Section 508 / EU EAA.

**Scope: WCAG 2.2 Level AA is the bar, self-checked, not formally certified** (decided 2026-11-03; it was "2.1 AA-leaning"). Every new or changed control meets AA: text contrast 4.5:1 (3:1 for large text and for non-text UI), keyboard reach with a visible focus that overlays don't hide, a non-drag alternative for any drag, a pointer-free alternative for any hold (a second press, a screen-reader action), and targets of at least 24 px (we keep 44). An AA failure is a bug, not a judgement call. We still don't pursue paid audits or market the compliance (§53.5).

**Night mode is exempt from contrast.** Its red-only palette can't reach 4.5:1 and isn't meant to; the user turns it on, and the default theme is what has to pass.

**Known gap:** white on Fault Red (`#E53935`) is 4.2:1. Both densities' Emergency Stop use `#D32F2F` (5.0:1, white label, darkening hold sweep; #1569). Other Fault Red fills (snackbars, the confirm dialog's EMERGENCY STOP button) stay on Fault Red until the maintainer decides whether Fault Red itself moves (ALP-4895).

### 53.1 What's in scope

| Requirement | Implementation |
|---|---|
| Color contrast 4.5:1 minimum for text | Verified across all `AraColors` tokens (§25.2) during Phase 12; failing combinations adjusted |
| Color + symbol on status indicators | Per §53.2 below |
| Font scaling honored | Flutter's `MediaQuery.textScaleFactor` respected automatically by `Text` widgets; ARA does not override |
| High-contrast theme variant | Not built; the plan is in §53.3 below |
| Reduce-motion OS setting honored | Wrap animations in a check on `reduceMotionOf(context)` (`lib/util/reduce_motion.dart`; covers iOS `AccessibilityFeatures.reduceMotion` plus the Android `disableAnimations` flag, with `ReduceMotionScope` at the app root); transitions become instant when user has reduced motion enabled |
| Keyboard navigation on desktop | Flutter Material widgets handle this by default; ARA verifies tab order on every screen |
| Visible focus indicators | Not met yet: the theme sets no focus colour. Most controls get only Material's faint overlay, under the 3:1 above, and Standard Mode's device buttons and Settings list show nothing |
| Touch targets ≥ 44pt | Flutter Material default for most controls; verified on custom controls |
| Semantic widget annotations on custom controls | Custom CustomPaint widgets (e.g., polar-align bullseye, frame viewer, sky atlas overlays) wrapped in `Semantics(label: ...)` to give screen readers a description |
| Screen reader smoke test | Manual test of major flows on VoiceOver (macOS/iOS) + TalkBack (Android) before the first public release. Verify nav rail, equipment chips, sequence editor, settings are announceable. |

### 53.2 Color-blind friendly status indicators

No status may rest on **color alone**. Colors and meanings follow DESIGN.md's status rule. The shared dot (`StatusDot`, `lib/widgets/status_indicator.dart`) sets changing and error apart by shape; the other states share one filled dot and need words beside it:

| State | Color | Symbol | Used in |
|---|---|---|---|
| Good: connected, healthy, done | 🟢 Green (`#4CAF50`) | ● filled dot; it blinks while the device works | Equipment chips, health indicator |
| Changing / in progress | 🔵 Blue (`#42A5F5`) | ○ ring | Guider calibrating or settling, server reconnecting |
| Warning: needs a look, nothing has failed | 🟡 Amber (`#FFB300`) | ● filled dot | A lost guide star still being searched for, an unsafe safety monitor, soft warnings |
| Error: something failed | 🔴 Red (`#E53935`) | larger filled dot with a dark "!" | Faults, a device that dropped |
| Off: not connected / not there | ⚪ Gray (`#606060`) | ● filled dot | Equipment not connected |
| Info | 🔵 Blue (`#42A5F5`) | ● filled dot | Diagnostics events |

`StatusDot` takes a state enum (`StatusLevel`) and draws the mark; `StatusIndicator` puts its words beside it (health indicator, server connection, faults). Equipment chips draw the dot on the device's icon; in Simple Mode's sideways banner they draw a mark of their own (`BannerMark`): a "!" for warning and error, a ring for changing, info and off. Notifications have icons of their own.

### 53.3 High-contrast theme variant

**Not built.** The app has no high-contrast theme and no Settings → Display page. The plan is a high-contrast dark variant beside the default dark theme (`AraColors` tokens from §25.2):

| Token | Default dark | High-contrast |
|---|---|---|
| Background primary | `#1A1A1A` | `#000000` |
| Panel background | `#262626` | `#0A0A0A` |
| Panel alternate | `#2E2E2E` | `#1A1A1A` |
| Text primary | `#E0E0E0` | `#FFFFFF` |
| Text secondary | `#A0A0A0` | `#D0D0D0` |
| Border | `#404040` | `#888888` (thicker borders too) |
| Accent (connected) | `#4CAF50` | `#00FF00` |
| Accent (busy) | `#FFB300` | `#FFCC00` |
| Accent (error) | `#E53935` | `#FF3333` |

Planned toggle: Settings → Display → "High contrast mode" (on/off). Persisted per-WILMA-device.

Also planned:
- Slightly larger default font (110% of base) when high contrast is enabled
- Thicker focus indicator borders
- Disable subtle hover/elevation effects that low-contrast users can't perceive

No light-theme variant in the initial release — observatory astrophotography is universally dark-themed (preserves night vision). Light theme is a future consideration if users ask (ROADMAP).

### 53.4 Implementation notes

**Flutter accessibility primitives ARA leans on:**
- `Semantics(label: ..., hint: ..., onTap: ...)` for custom controls' screen-reader descriptions
- `MergeSemantics` to combine related controls into logical units (e.g., a component's name + version in the Software panel)
- `ExcludeSemantics` for purely decorative elements (e.g., the drawing of the flat panel)
- `MediaQuery.of(context).textScaleFactor` — auto-applied by `Text` widgets; ARA doesn't override
- `reduceMotionOf(context)` (`lib/util/reduce_motion.dart`) — wrap animation builders in a check; default to instant when true. Covers iOS `AccessibilityFeatures.reduceMotion` plus the Android `disableAnimations` flag, with `ReduceMotionScope` at the app root
- `Focus` + `FocusableActionDetector` for keyboard-navigable custom widgets

**Per-screen review during Phase 12:** every screen the AI builds is verified for:
- Tab order is logical (top-left → bottom-right reading order, mostly)
- All actionable elements reachable by keyboard
- Visible focus indicator on every focusable element
- Custom CustomPaint widgets wrapped in Semantics

### 53.5 What's explicitly out of initial scope

- Formal WCAG 2.2 AA certification or compliance audit
- Paid third-party accessibility testing
- Compliance attestation documentation
- AAA-level requirements (e.g., 7:1 contrast, sign-language alternatives, etc.)
- "WCAG Compliant" marketing claims
- Light theme variant (observatory software is dark-themed)
- Voice control or Switch Control specific testing beyond what Flutter handles automatically

These are deferred — see the `P1`–`P5` issue backlog if user demand or legal requirements emerge (e.g., observatory deploying ARA for public outreach may need formal compliance).

### 53.6 Acknowledgment

The honest case for this baseline: it's cheap, it's the right thing to do, and the people who benefit are mostly *not* fully-blind astrophotographers — they're color-blind, aging, low-vision, glare-affected, and night-vision-preserving users who form a meaningful fraction of every demographic that uses astrophotography software. ARA does the baseline because it's craftsmanship, not because we're pursuing certifications.

---

## 54. Bug report submission + PII handling

§18.C established the "Submit Bug Report" feature: zip logs + open GitHub issue. This section specs how that handles potentially-sensitive information.

### 54.1 Design principle: logs keep full info on disk, sharing is review-first

ARA's local logs include data that's **useful for debugging** but potentially **sensitive when shared publicly**: GPS coordinates, equipment serial numbers, hostnames, paths with usernames. This data stays in logs locally — it helps the user diagnose their own issues — and is also genuinely useful for maintainer debugging (e.g., "the user's GPS shows the target was below horizon at that timestamp, which explains why the slew failed").

Removing this data from logs entirely would hurt debugging. The solution is **review-first submission**: the user sees what's about to be shared and chooses how much detail to include.

### 54.2 Submission flow

```
User taps [Submit Bug Report] in About panel
   ↓
WILMA generates a bug-report zip:
  - Last 5 log files
  - System info (OS, app version, .NET version, hardware)
  - server-info.json: equipment connected, capabilities, current state
  - notifications-recent.json: last 50 notifications
   ↓
WILMA scans the zip contents for sensitive patterns (per §54.4)
   ↓
WILMA shows the Review modal (per §54.3)
   ↓
User picks redaction mode + confirms
   ↓
WILMA applies the chosen redaction; produces final zip
   ↓
WILMA saves the final zip to user's Desktop OR offers it via system share sheet
   ↓
WILMA opens https://github.com/open-astro/openastro-ara/issues/new?template=bug_report.yml
   in the system browser with a pre-filled template and a reminder to attach the zip
```

User attaches the zip manually in GitHub — ARA cannot upload directly via API (would require auth + would feel sneaky for a public issue tracker).

**What Ara ships (2026-10-29): the whole-rig bundle.** Support → *Send me a bug report* → **Covers** picks the range: *Last night (whole rig)* (24 h, the default), *Last 3 days*, *Last 7 days*, or *Ara logs only* (the daemon's newest 3 logs, as the bundle was before, now with `manifest.json` and the 128 MB per-file cap). With a range the daemon packs, from every file written in it:

| ZIP folder | Source on the rig |
|---|---|
| `logs/` | Ara's daemon logs (`/var/lib/openastroara/logs`) |
| `ara-nina-logs/` | Ara's NINA-layer logs (`/var/lib/openastroara/.local/share/NINA/Logs`, where the Core logger wrote before #1591) |
| `alpacabridge/` | AlpacaBridge's daily logs (`/var/log/AlpacaBridge`) |
| `guider/` | openastro-guider's PHD2 debug and guide logs (`/var/lib/openastro-guider/PHD2`) |
| `system/` | package history (`/var/log/apt/history.log`, `/var/log/dpkg.log`) and the kernel ring buffer (`dmesg`, since boot) |
| `journal/` | `journalctl --since` for Ara, AlpacaBridge, the guider, `power-watch` (the under-voltage / throttle monitor, where a rig runs it) and the kernel, plus `--list-boots` |

plus `profile.json`, `system-info.json` and a `manifest.json` that lists every file included, cut or skipped and why. Each log file keeps its newest 128 MB (a PHD2 debug log reaches 245 MB a night) and the files stop at 1 GB of text (~100 MB zipped); the journal and `dmesg` exports are taken whole, bounded by journald's own size limit and the ring buffer; every text file passes the §54.3 sharing-mode scrub. The bundle packs in the background (`POST /api/v1/bugreport/prepare` with `since_utc` → `preparing`; the app polls `GET /api/v1/bugreport/{id}` and lists each source's files and size in the disclosure). The service unit carries `SupplementaryGroups=systemd-journal` so `journalctl` can read the journal; `apt/term.log` (root:adm) is left out rather than widening that further. On the CM4, a night packs in ~14 s: 115 MB of logs → a 6 MB ZIP.

### 54.3 Review modal

```
┌──────────────────────────────────────────────────────┐
│  Review Before Submitting                             │
│  ──────────────────────────────────────────────────  │
│  Your bug report will include:                        │
│                                                       │
│  📁 5 log files (24 MB)                               │
│  📋 System info (OS, app version, hardware)           │
│  📋 Equipment connection state                        │
│  📋 Recent notifications (50)                         │
│                                                       │
│  ⚠ Potentially sensitive information found:           │
│    • GPS coordinates: 30.27°N, 97.74°W (your site)    │
│    • Equipment serial numbers: 3 devices              │
│    • Hostname: pi-observatory.local                   │
│    • Username in paths: /home/joey/...                │
│                                                       │
│  GitHub issues are PUBLIC. Anyone can see this info.  │
│                                                       │
│  Sharing mode:                                        │
│   ○ Include everything (best for debugging)           │
│   ○ Coarse GPS only (round to ~111 km, city-level)    │
│   ● Redact all sensitive items — default (2026-12-28) │
│   ○ Let me edit the zip first                         │
│                                                       │
│  [Cancel]              [Continue with selection]      │
└──────────────────────────────────────────────────────┘
```

### 54.4 Sensitivity detection

**Status (2026-10-20, #1185):** shipped server-side as `BugReportRedactor`, applied while the daemon builds the bundle (so the ZIP the user downloads never held what the chosen mode scrubs). The profile is walked as JSON (keys decide); logs and `system-info.json` are scrubbed by pattern, line by line. The client does not scan or edit the zip; it scrubs its own log, saved beside the ZIP, with the same text patterns when the mode is `redacted` (`log_redaction.dart`).

| Pattern | Detection | Mode |
|---|---|---|
| GPS coordinates | profile keys exactly `latitude`, `latitude_deg`, `longitude`, `longitude_deg`, `lat`, `lon`, `lng` (numbers, or strings holding a number); `elevation`, `elevation_m`, `altitude_m` | coarse GPS rounds to the nearest degree (~111 km) and zeroes elevation; redacted zeroes both. Logs are **not** scanned for coordinates (a float in a log line is not reliably a coordinate) |
| Site, observer and time zone names | the profile's site fields that a shared profile drops (`ProfileSections.Site.Stripped`, one list for both) | redacted → `[REDACTED]` |
| Equipment serial numbers | profile keys containing `serial` (string or number), and everything in a list or group under such a key; the same holds for the host and secret rows | redacted → `[REDACTED-SN]` |
| Hostnames / endpoints | profile keys `host_name` / `host` / `*_host` / `endpoint` / `*address*` / `*_url`; in text: the rig's own name as a whole word, wherever it stands; names ending in `.local`, `.lan`, `.localdomain`, `.home.arpa` or `.fritz.box` (every label); a name without a dot in a URL; a name before a port (`(name:port)`, `at name:port`), but not a time, a source line (`at main.cpp:42`) or a USB port (`on usb-0000:01:00.0`), which look the same; the names in Ara's own log messages (`{Hostname}`, `{Host}`, `{OldAddress}`, `{Instance}`, …, in the log file and in the journal; a test holds every message that has a field with such a name against the patterns); the computer column of the journal and systemd's `Hostname set to <name>`; `localhost` stays | redacted → `[REDACTED-HOST]` (text keeps the suffix) |
| User names | `/home/<name>`, `/Users/<name>` (also after `file://`), `C:\Users\<name>` (single or JSON-escaped backslashes; spaces in the name when more path follows or the path stands in quotes), with or without more path after the name; apt's `Requested-By:` | redacted → `[REDACTED-USER]` |
| Internal IPs | RFC 1918 ranges (`10.x`, `192.168.x`, `172.16-31.x`); a public address is a deliberate remote-access setting and stays, and so does a `10.x` right after a version word (`Version=10.0.0.0`) with no port after it | redacted → `[REDACTED-IP]` |
| Tokens / secrets | profile keys containing `token` / `secret` / `password` / `passphrase` / `api_key` / `webhook` / `user_key` / `chat_id` or ending in `_key` — both halves of every notification channel, as the profile-share scrub does (non-empty; an empty one stays empty so the reader learns it is unset) | redacted → `[REDACTED]` |

The scrub is best-effort pattern matching; the disclosure dialog says what the chosen mode covers rather than claiming completeness. A profile that does not parse is scrubbed pair by pair with the same key rules; a list or a group under a sensitive key stays there. Not done: vendor-specific serial shapes in log lines (USB serial numbers in the kernel log too), MAC and IPv6 addresses, device unique ids, coordinates in log lines, the UTC offset in the journal's and the kernel log's times, other computers' names in places the table does not list (such as a URL with another ending: `.home`, `.internal`, an own domain), a user name in `/media/<name>/`, the words after the first space of a Windows user name that ends a path without quotes, and cross-referencing the profile's own names in logs.

### 54.5 Sharing modes

Chosen in the Support card before the bundle is built (`POST /bugreport/prepare` `{"mode": …}`); `system-info.json` and the preparation record the mode as `sharing_mode`. A request that names no mode gets `full`; the app always names one.

**1. Include everything** — `full`. Highest debug fidelity: logs and profile go as they are, except that the §54.6 credential shapes are stripped (the profile is re-serialized, indented, for that walk).

**2. Coarse GPS only** — `coarse_gps`. The profile's latitude/longitude are rounded to the nearest degree (~111 km) and elevation zeroed; everything else is as in full. Removes the "I just told the internet where my expensive observatory is" risk while keeping "was the target above the horizon" at region scale. A profile-only promise: log lines are not rewritten.

**3. Redact all sensitive items (the choice the card starts on)** — `redacted`. Every §54.4 row applies, with the placeholders in the table. The maintainer sees the structure of the issue (which device, which call) but not the identifying details.

**4. Let me edit the zip first** — deferred. The bundle is a plain ZIP saved where the user chooses, so editing it before attaching needs no feature.

### 54.6 Always-blacklisted patterns (regardless of mode)

Stripped from every text entry in every mode (`BugReportRedactor.StripCredentials`); not user-toggleable:

- **The daemon's own token header and bearer tokens**: `X-OpenAstroAra-Token: <20+ chars>` and `Bearer <20+ chars>` keep the header name and lose the value.
- **Known key shapes**: `ghp_…` / `github_pat_…` (GitHub), `sk_live_…` / `sk_test_…` (Stripe), `xoxb-` / `xoxa-` / `xoxp-` (Slack).
- **SSH / TLS keys**: `-----BEGIN … PRIVATE KEY-----` blocks.
- **File contents from outside ARA data dirs** — the bundle only ever holds the daemon's rolling logs, `profile.json` and the generated `system-info.json` (symlinks are refused). Hard whitelist.

Not done from the original list: generic base64-like `[A-Za-z0-9_-]{32,}=` strings (too many false positives against FITS keywords and ids).

### 54.7 Bug report template

GitHub issue auto-opened with this template pre-filled:

```markdown
## Description
<!-- What were you doing when this happened? -->

## Expected Behavior
<!-- What did you expect to happen? -->

## Actual Behavior
<!-- What happened instead? -->

## Steps to Reproduce
1. 
2. 
3. 

## Attachments
<!-- Drag the bug-report zip from your Desktop here. -->

## System Info
ARA Server version: 0.0.1-ara.X
WILMA client version: 0.0.1+X
OS: <auto-filled>
.NET / Flutter version: <auto-filled>
Sharing mode used: include-everything | coarse-gps | redacted | manual-edit
```

The "Sharing mode used" line tells the maintainer how much redaction was applied — so they don't waste time asking the user "what was your GPS?" if they chose "redacted."

### 54.8 What about private bug reports?

For users who absolutely don't want any info on a public GitHub issue, there is no built-in private channel. Recommended path documented in About → Help: email the maintainer directly with the zip. A future release may add a private-submission backend (with TLS, auth, rate-limiting) if user demand justifies the infrastructure.

### 54.9 Privacy-by-default summary

- Logs locally contain full info (useful for the user themselves)
- Logs are NEVER transmitted automatically
- Submission requires explicit user action + explicit review of contents
- Default mode (include-everything) is debug-friendly, but the user sees what they're sharing
- Power users can always hand-edit the zip
- Credentials/secrets are blacklisted regardless of user choice — these never leak

This matches the §18.C "no network telemetry" commitment: anything leaving the user's network is a deliberate user action.

---

## 55. Roadmap and permanent non-goals

**Moved 2026-07-09, retired 2026-09-28.** The consolidated roadmap that lived here moved to
`design/ROADMAP.md` on 2026-07-09; that file was retired on 2026-09-28 and everything still open is
now a GitHub issue labelled `P1`–`P5` (`gh issue list --label P1` … `--label P5`). Cross-references
to "§55" or "(ROADMAP)" elsewhere in this playbook mean that backlog; where they name a ROADMAP part,
the citation key in `design/README.md` resolves it.

**Out of scope permanently** (deliberately on no path — guard against scope-creep pull):

- **Native INDI / INDIGO protocol support** — Alpaca-only forever per §52; bridges only.
- **In-app FITS post-processing** (stacking, integration, gradient removal) — PixInsight / Siril /
  APP territory. ARA captures and organizes; processing is its own tool category.
- **Solar imaging specifics** (filter detection, prominence tracking) — solar imagers can use ARA;
  ARA won't specialize for them.
- **Mount homing mechanical-knob automation** — requires hardware; ARA guides the human.
- **Astrometric measurement tools** (MPC astrometry submission, supernova-search workflows) —
  research-grade, out of scope for the imaging tool.
- *Planetary / lunar lucky-imaging was removed from this list on 2026-08-02* — it is in scope via
  §77's native-SDK capture engine (#1179).

If something seems missing it is likely already shipped, a speculative per-section idea (the
playbook subsection is the reference), a settings knob rather than a feature, or outside ARA's
product scope as listed above.

---

## 56. Migrating from NINA

For existing NINA users coming to ARA, here's what's different and how to bring your work over. This section becomes the basis for a "Migrating from NINA" guide on the openastro-ara wiki/README during Phase 15.

### 56.1 What carries over

| What | How |
|---|---|
| Your sequence `.json` files | Import via WILMA → Sequencer → "Import from NINA" (§38.4). Server remaps equipment IDs to your current Alpaca devices; flags any unsupported instruction types for review. |
| Your imaging targets | Re-add manually in WILMA's Planning tab (Stellarium Web Engine — the merged Sky Atlas + Framing surface); search by name or coords; save as a target template. Existing FITS files keep their RA/Dec metadata, so old captures still align via §40.6 Resume Target. |
| Your imaging style (filters, exposures, gain/offset) | Configured fresh in the §37 wizard. Takes ~10 minutes for a standard rig. |
| Your existing FITS files | Drop them on the Pi's USB drive under any session folder; ARA's library scanner picks them up. Or process them externally in PixInsight/Siril unchanged. |
| Your bias/dark/flat libraries | Manually copy to `/media/openastroara/calibration/` matching the layout from §39.9. Or just re-capture fresh — for many users this is easier than migrating. |

### 56.2 What does NOT carry over

| Lost | Why |
|---|---|
| Your NINA profile | Different schema; rebuild in the wizard (§37) — ~10-15 minutes for a typical rig |
| Your AvalonDock UI layout | ARA's UI is fixed (§25); no dockable panels in the initial release |
| NINA plugins | No plugin support yet; the plugin SDK is on the `P1`–`P5` issue backlog and authors must port to Avalonia-native API |
| Crowdin translations | The client keeps its own English and Brazilian Portuguese texts (§18.E); other languages may return in future versions |
| ASCOM COM equipment | Use AlpacaBridge on Windows to expose COM drivers as Alpaca (§52.2). Direct COM is gone permanently. |
| Native vendor SDK support | All native SDKs removed (Nikon, Canon, ZWO direct, QHY direct, etc.). Use the vendor's Alpaca driver (most vendors ship one) or AlpacaBridge. |
| MGEN guider integration | Removed; use PHD2 (via openastro-phd2 for cross-platform) |
| PlateSolve2 | Removed; use ASTAP (§18.I) |
| In-app updater | Removed (§18.A); update via APT (`sudo apt upgrade openastroara-server`) or WILMA-push (§33) |
| **NINA's session database (data.db)** | **ARA ships with a greenfield EF Core schema (per §28.14); NINA's session/frame/calibration history is NOT imported.** Profiles + sequence files ARE importable per §56.4. Keep NINA installed if you need historical session lookups. A future release may add a NINA-DB importer if user demand emerges. |

### 56.2.1 Why no NINA database import (yet)

The choice was deliberate, not an oversight. Three reasons:

1. **NINA's schema is not designed for export.** It evolved organically across NINA versions; field meanings shifted; some tables are normalized differently per release. A faithful importer would need per-version schema detection + per-version mapping code, plus thorough manual testing against multiple real NINA databases. Significant ongoing maintenance burden.

2. **ARA's schema is greenfield-ARA-tuned.** Per §28.14 (EF Core migrations) + §50 (Stats schema) + §40 (library schema), ARA's data model includes fields NINA doesn't track (calibration_state signatures per §30.7, composite quality scores per §50.10, diagnostics flags per §51) and omits fields NINA tracks but ARA doesn't use. A faithful import would either fabricate values for ARA fields (misleading) or drop them (broken-feeling library).

3. **Greenfield is honest about the break.** ARA is a hard fork (per §0), not a continuation. A database import would suggest seamless migration that isn't actually true (no calibration history, no per-session HFR-vs-temp curves to compare to, no resume-target chains that span NINA → ARA). Saying "fresh start" explicitly lets users plan: keep NINA for historical lookups, start ARA for forward work.

What the user retains across the boundary:

- **All profile knowledge** is portable via §38 NINA profile import + §37 wizard (which is mandatory in ARA, so re-walks the user through ARA's superset of profile fields anyway)
- **All sequence files** import directly via §38.4 (NINA JSON sequence schema is preserved)
- **All FITS frames** are filesystem-portable (copy them into ARA's `/media/openastroara/` and use §40 library's "Resume Target" workflow to re-associate)
- **Calibration frames (FITS)** copy over the same way; ARA reads them via §39's session-metadata-driven matching even though it didn't capture them

### 56.2.2 NINA database importer (deferred)

If real users ask for it post-release, the path is:

- Single-shot CLI: `openastroara-server import-nina --source /path/to/nina/data.db`
- Read-only on the NINA DB; ARA's DB is the write target
- Per-NINA-version branching: detect NINA's schema version from the DB itself; apply the matching mapping
- Conservative: when in doubt, skip the row + log it (don't fabricate)
- Documented mapping: published list of "this NINA field → this ARA field; these NINA fields dropped because ARA doesn't track them; these ARA fields fabricated as null because NINA didn't track them"
- Idempotent: re-running the import doesn't double-create rows (keyed by NINA's original timestamps)
- Importer is **always optional** — never run automatically. User triggers explicitly.

Not in the initial release. Tracked in the `P1`–`P5` issue backlog if the user-demand signal materializes.

### 56.3 What's BETTER in ARA

The reasons to migrate, honestly:

| Feature | NINA | ARA |
|---|---|---|
| **Cross-platform client** | Windows only | Mac, Linux, Windows desktop + iOS/Android companion |
| **Headless server architecture** | No — laptop must stay running | Yes — Pi runs unattended; close your laptop, imaging keeps going |
| **Disconnect-resilient imaging** | No | Yes — §27 + §32 |
| **Per-frame quality analytics** | Basic | Comprehensive (§50 Stats dashboard + §51 real-time diagnostics) |
| **Real-time cause diagnosis** | No | Yes — "clouds passing" vs "focus drift" vs "trees" auto-detected (§51) |
| **Session-matching flats (replay equipment state)** | No | Yes — §39.5 |
| **Multi-year target alignment via Resume Target** | Manual | Automated — server replays plate-solve + rotator angle (§40.6) |
| **Real-time backup stream to desktop** | No | Yes — §44 |
| **Sky atlas and Tonight's Sky planetarium** | External tool needed | Native, embedded Stellarium Web Engine with bundled catalogs (§36) |
| **First-launch wizard guides full setup** | Sprawling settings tree | Guided wizard with five screens (§76) |
| **WILMA-pushed updates from app to Pi** | N/A | Yes — no internet on Pi needed (§33) |

### 56.4 Migration paths

**Quick start (most users)** — give it ~30 minutes for first session:
1. Install Pi OS Trixie + USB drive
2. `sudo apt install openastroara-server` (§34.1)
3. Open WILMA on your Mac, connect to the Pi
4. Run through the wizard (§37) — fresh profile setup
5. Import your one or two most-used NINA sequence files (§38.4)
6. First imaging session

**Deep migration (power users)** — bring everything over:
1. Quick-start steps 1-4
2. Manually copy `calibration/` from your old NINA setup to `/media/openastroara/calibration/`
3. Import all NINA sequence files
4. Run §40.6 Resume Target on existing target captures to verify alignment math still works
5. Spend a session validating that ARA's behavior matches what you expected from NINA

**Try-without-committing** — run both side by side:
1. Set up ARA Core on a Pi
2. Use ARA for one target, NINA for another in parallel (same night)
3. Compare results
4. Migrate fully once confident

### 56.5 Where to ask questions

- GitHub Discussions: `github.com/open-astro/openastro-ara/discussions`
- GitHub Issues for bugs: `github.com/open-astro/openastro-ara/issues`
- (Future) Discord / community channels when established

### 56.6 What ARA does NOT promise

In the interest of setting accurate expectations:
- ARA is not "NINA on Mac." It's a different architecture (headless server + cross-platform client) with different strengths and trade-offs.
- ARA is in the initial release. Polished UX takes iteration. Expect some rough edges that NINA-3.2 doesn't have.
- ARA is open-source and donation-supported. There's no commercial backing or guaranteed support timeline.
- Some NINA users will find ARA isn't right for them and will stay on NINA — that's a perfectly fine outcome. Stefan's NINA continues to be excellent for Windows users.

---

## 57. Stop Mount + slew safety

Centered on one principle: **whenever the mount is moving autonomously, the user can stop it in one tap.** A complementary control to §35.3 Emergency Stop, scoped narrowly to mount motion rather than full session abort.

### 57.1 Two distinct stop concepts, kept clearly separate

| Control | What it does | When visible | After triggering |
|---|---|---|---|
| **Stop Mount** (§57) | Issues Alpaca `AbortSlew()` — mount halts in place; nothing else touched | Contextual — only during autonomous slews | Sequence pauses; mount stays where halted; cooler/guider/etc. keep running. Modal prompts [Verify Position] / [Resume] / [Skip Target] / [End Session] |
| **Emergency Stop** (§35.3) | Full session abort — camera abort, guider stop, mount stopped where it is, sequence aborted | Persistent — always visible in WILMA shell | Session over |

Different buttons, different colors, different positions, different consequences. Stop Mount = "this slew is going somewhere I don't like." Emergency Stop = "kill everything now." Users learn the distinction quickly because each only appears when contextually relevant.

### 57.2 When Stop Mount appears

The button surfaces (as a large, prominent overlay near the top of the active view) any time the mount is autonomously slewing under server control:

- **Sequencer-initiated slew** — slew to target, slew between mosaic panels, slew to flat target
- **Meridian flip slew** — the actual flip movement (§58)
- **Recovery slew** — §28 mount-home or slew-to-saved-target during crash recovery
- **Plate-solve re-center slew** — post-slew correction
- **Park / unpark / home** — these are also slews; the button appears
- **Polar-align turns** — §45's single-axis motor moves (MoveAxis, not slews): the RA turns of each stage's seed and of the check

Does **not** appear for:
- Sidereal tracking (not a slew event)
- PHD2 guide corrections (sub-arcsecond, not user-visible motion)
- Manual slewing initiated from WILMA's manual control panel (those controls have their own abort built into the jog buttons)

The button disappears when the server detects `IsSlewing = false` plus a 1-second grace period (handles mounts that briefly stop between sub-slews).

### 57.3 Visual treatment

```
┌──────────────────────────────────────────────────────┐
│                                                       │
│  Mount is slewing to M81 (RA 9h55m, Dec +69°)        │
│  Est. arrival: 23 s                                   │
│                                                       │
│         ┌─────────────────────────┐                   │
│         │                         │                   │
│         │   ⛔  STOP MOUNT        │                   │
│         │                         │                   │
│         └─────────────────────────┘                   │
│                                                       │
│  Live position: RA 9h12m, Dec +52° → +69°             │
│                                                       │
└──────────────────────────────────────────────────────┘
```

Sized for panic-press: minimum 200×80 px on desktop, 280×80 pt on mobile. Red (`AraColors.accentError`). Single-tap, no confirmation gate (the button IS the confirmation). Z-index above modals so it's never hidden behind other UI.

Keyboard shortcut on desktop: **Space bar** when any slew is in progress. Single-press is fine — the button is only present during slews, so accidental Space-presses on other screens don't trigger it. Configurable per profile via `mount_safety.stop_mount_keyboard_shortcut_desktop`.

### 57.4 After the user taps Stop Mount

1. Server immediately issues `AbortSlew()` via Alpaca — universal call, every mount supports it (mandatory in `ITelescope`)
2. Server pauses the sequencer (in-flight instruction marked `paused`)
3. WebSocket event `mount.slew_aborted` fires; all connected clients update
4. WILMA shows a clear modal:

```
┌──────────────────────────────────────────────────────┐
│  Mount stopped at user request                        │
│  ──────────────────────────────────────────────────  │
│  Current position: RA 9h34m, Dec +61°                 │
│  Sequence paused at: "Slew to M81" (instruction 4/47) │
│                                                       │
│  Cooler, guider, and other equipment are still        │
│  running. Verify the mount is in a safe position      │
│  before resuming.                                     │
│                                                       │
│  [ Verify Position — show me an image ]               │
│  [ Resume slew to M81 ]                               │
│  [ Skip this target ]                                 │
│  [ End session ]                                      │
└──────────────────────────────────────────────────────┘
```

**[Verify Position — show me an image]** triggers a quick exposure (default 1-2 s) and plate-solves it; result shows where the mount is actually pointing vs where the slew intended. Lets the user confirm "OK, this is fine" before any further movement.

### 57.5 Latency target

Tap → `AbortSlew()` issued: **< 200 ms on LAN, < 500 ms over AP mode.** Tap → mount mechanically halted: depends on mount and slew speed but typically another 0.5-2 s. Total panic-to-stop budget: **< 3 seconds in the worst case.** Server logs the actual latency per Stop Mount incident in the `faults` table so we can tune.

### 57.6 Safety-speed slews

During all autonomous slews (sequencer, recovery, flip, plate-solve re-center, polar-align seed rotation), the server uses a **reduced slew rate** — default 50% of mount max, configurable per profile. Rationale: slower slew + fast Stop Mount = more time for the user to react before damage.

Manual slews from WILMA's control panel use the user-selected rate (the user has hands on the rig and can see what's happening). The safety speed applies only to server-initiated autonomous motion.

For mounts already at limited slew rates (some strain-wave mounts), this is a no-op. For fast mounts (CEM120, EQ8) it adds maybe 10-30 seconds per session transition, in exchange for meaningful "user can intervene before damage" headroom.

Profile setting:

```json
{
  "mount_safety": {
    "autonomous_slew_rate_pct": 50,
    "stop_mount_keyboard_shortcut_desktop": "Space"
  }
}
```

### 57.7 Hardware kill switch — docs/DEPLOY.md recommendation

Software stop has Alpaca + network + mount-controller + mechanical latency in series. For expensive rigs, docs/DEPLOY.md documents the recommendation: wire a physical e-stop button to cut mount power (mains-side or 12V-side). That's the gold standard. ARA does not implement this; ARA recommends it in user-facing docs.

### 57.8 API endpoints

| Method | Path | Purpose |
|---|---|---|
| `POST` | `/api/v1/mount/stop` | Issue `AbortSlew()` + pause sequence. Body empty. Returns current mount state + sequence state. Idempotency-Key required (§60.5). |
| `GET` | `/api/v1/mount/state` | Current mount state (slewing/idle/tracking/parked), position, predicted target if mid-slew |

WebSocket events:

```json
{ "type": "mount.slew_started",  "payload": { "target_ra": ..., "target_dec": ..., "estimated_seconds": ... } }
{ "type": "mount.slew_aborted",  "payload": { "halted_at_ra": ..., "halted_at_dec": ..., "reason": "user_request" } }
{ "type": "mount.slew_complete", "payload": { "final_ra": ..., "final_dec": ..., "duration_seconds": ... } }
```

### 57.9 What's deferred (Mount Safety v2)

The lean initial scope addresses the panic-button gap. The following are deferred to a "Mount Safety v2" pass (ROADMAP) once we see how lean §57 lands in practice:

- Horizon profile (alt-vs-azimuth table for declared obstructions)
- HA limit configuration (separate from `pause_after_min`)
- No-go polygons (oddly-shaped obstructions)
- High-dec slew warnings
- First-slew-on-profile confirmation (separate from §58's first-flip-confirm)
- Slew confirmation policy modes (`always_confirm` / `confirm_if_large` / `never`)
- Park-between-targets option

---

## 58. Meridian flip workflow

Builds on §57's primitives (Stop Mount, safety-speed slews, hardware-kill-switch recommendation). This section covers the specific orchestration of a meridian flip — pause windows, post-flip recovery, unattended-safety layers, graceful shutdown on failure.

### 58.1 What a meridian flip is (and isn't)

A German Equatorial Mount (GEM) — and every GEM-descendant including strain-wave mounts — tracks a target across the sky. When the target crosses the **meridian** (the N-S line through zenith), if the mount kept tracking, the OTA would eventually swing into the tripod, mount head, or pier. So the mount must flip — rotate the RA axis 180° and swing the camera to the other side — to keep imaging.

Three things must happen in a flip:
1. Stop imaging briefly (no exposures while the mount is moving)
2. Mount executes the flip slew
3. Re-acquire: plate-solve to confirm framing, optionally re-focus, restart guiding (PHD2 needs to know the axes are flipped)

**Important:** every GEM-descendant must flip eventually. Strain-wave mounts (AM5, HEM27/45, RST-135, NYX-101) **delay** the flip — typically 45-75 minutes past meridian — but they still flip. The advantage is a longer window, not a permanent exemption. The only setups that genuinely never flip are alt-az mounts (different geometry, but suffer field rotation) and true fork-on-wedge equatorial mounts (rare today).

### 58.2 Timing windows — three numbers, all configurable per profile

| Knob | Default | What it means |
|---|---|---|
| `pause_before_min` | 1.0 min | Stop starting new exposures within 1 min of meridian crossing |
| `pause_after_min` | 5.0 min | Wait this long *after* the crossing before flipping (target is safely past the meridian) |
| `max_wait_after_min` | `pause_after_min + 10` | If something prevented the flip from happening within this window, give up on this target |

**`pause_after_min` is a hardware constraint, not a user preference.** It expresses *"this is when my specific physical rig must flip by, before the OTA risks collision."* It depends on OTA length, dovetail saddle height, pier height, counterweight position. Get it wrong and the OTA can swing into the tripod.

### 58.3 Rule-of-thumb table per rig class

The wizard (§37.3 Screen 8) suggests a starting value based on rig class:

| Rig class | Suggested `pause_after_min` |
|---|---|
| Long SCT (C11, C14) / Long Newtonian on GEM | 1-2 min |
| Medium SCT/RC (8″) on GEM | 3-5 min |
| Medium refractor (ED102, FSQ-85) on GEM | 5-10 min |
| Tiny refractor (RedCat, FRA300) on GEM | 10-15 min |
| Any OTA on strain-wave mount (AM5, HEM, RST, NYX) | 45-75 min (still flips, just much later) |
| Fork-on-wedge equatorial (rare) | `enabled: false` |
| Alt-az / fork alt-az | `enabled: false` |

This is a starting suggestion; user adjusts for their specific setup. Pier height, saddle plate, dovetail length, and counterweight position all shift the actual safe value. Wizard prompts user to verify the first flip in-person.

### 58.4 Post-flip recovery — what runs, in what order

1. **Slew to target RA/Dec** — explicit slew after the flip completes, to clean up any drift
2. **Plate-solve + re-center** — mandatory. Tolerance per §28.2 (60″ position, 1° rotation). Up to 3 retries.
3. **Re-focus** — *conditional*. Default policy: re-focus only if sensor temp has drifted > 2°C since last AF run. Three options: `always` / `if_temp_drifted` / `never`.
4. **Restart guiding** — PHD2 needs to know the axes flipped. Two modes:
   - `auto_restore` (default) — PHD2's "Auto Restore Calibration" with reverse-Dec flag set. Fast (~30 s).
   - `full` — full PHD2 recalibration. Slow (5-10 min) but most reliable for finicky mounts.

### 58.5 Side-of-pier verification

As soon as the flip slew returns, before the re-center, re-focus or guider restart, ARA reads Alpaca's `SideOfPier` and compares it with the value read before the slew (#1589). A changed pier side verifies the flip. An unknown pier side (`pierUnknown`, before or after) verifies nothing: log a warning and continue. An unchanged known pier side is read again for up to 15 seconds first (#1134), because a driver may answer from a poll older than the end of the slew. A lost read in that time clears no doubt: the last side that was read decides. One that stays unchanged means the mount likely did not flip: with the §58.9 layers on (`flip_safety_enabled`, the default) the flip fails there and goes to the Layer-4 safe rest, so nothing re-centers or guides an unflipped mount; with them off, ARA posts a Warning notification at once and continues, because some Alpaca drivers lie about pier side. No brand-quirk database (per §52 Alpaca-only commitment).

With the profile's `meridian_use_side_of_pier` off (NINA's "Use Telescope Side Of Pier", #1589; on by default) the user has said this mount's pier side cannot be trusted: the trigger flips by time alone, the flip slew writes no pier-side hint, and this check compares nothing. The flip is not failed or warned about on the pier side, and the completed flip is recorded as not seen to change, for the user to check by eye. NINA has no after-flip pier-side check, so this is its behaviour. The other §58.9 layers are unchanged. What stops a second flip is then the trigger's own 11 h memory of its last flip at that position, as in NINA: a run the client builds for a target (the planner, a mosaic, Add to Sequence, the Simple Mode queue) has one flip trigger per target (on the target's imaging loop, or on the group that holds its filter loops), so that one memory covers every filter. The daemon's Resume Target body and the starter templates carry no flip trigger, as before: the user adds one.

The hour-angle inference this section once named for a driver without `SideOfPier` was dropped on purpose (#1589), and the code has none: the target crosses the meridian whether or not the mount flipped, so a side inferred from hour angle would always look changed and verify nothing. A mount that reports no pier side is the unknown case above.

Some drivers do report a side, but work it out from the hour angle: it reads "east" as soon as the target crosses the meridian, although the mount did not move (AlpacaBridge's iOptron and ZWO drivers). A run held across the meridian then looked flipped already and went on without its flip. So the mount service (`PierSideWatch`, #1134) keeps a mount seen on the west side before the meridian on the west side until it slews or its position shows that it was moved. The trigger flips such a run at the next step. Past NINA's one hour for a late flip it does so only when it, or the mount service, saw the mount on this target, on the west side, before the meridian. The daemon keeps this over its own restart in `{profileDir}/mount-pier-side.json` (#2355): the side the driver named before the meridian and names now, the mount's device id and position, and the time. The next read of a mount is compared with the last one, in the same way while it is connected, after a reconnect and after a restart. The kept side is forgotten for another mount, after more than 12 hours, at another declination (1°), and when both the right ascension and the hour angle changed (1°). It is also forgotten when the driver said "west" more than 15 minutes past the meridian and says "east" after a minute or more without a read: such a driver reads the side from the mount. In all these cases the driver's word counts and no flip comes from the kept side. When Ara saw the mount move (a go-to, a slewing read, or two different positions less than a minute apart), the daemon keeps that too, also over a restart, and the driver's side is good. When it did not (a mount first seen past the meridian, one that moved while nobody looked, another night, an unreadable file), nobody can say on which side the mount is (`TelescopeInfo.SideInDoubt`, #2355). A plan that comes to a light frame past the meridian on such a mount, with the flip on, and with no flip due by itself, takes no frame: it goes to `paused_awaiting_user`, `MeridianStopWatch` stops tracking and guiding, and the person's Resume turns tracking on and runs the flip routine, whose go-to puts the mount on the right side. A go-to of the plan or of the person settles it without a question. The daemon cannot see a mount that a person turned to the other side at the same target while it was off or disconnected, unless the driver had named the side that far past the meridian. It then keeps "west" until the mount moves, also against a driver that rightly says "east": the dome follower uses the wrong side, the guider calibrates again, and a plan runs the flip routine once, with a go-to to where the mount points already. With no pier side to go by (the switch off, or none reported), the trigger remembers by time alone that it saw the target before the meridian. The mount service remembers it too, as long as the mount only follows the sky (`TelescopeInfo.SideBeforeMeridian`), because the trigger is asked only at its own block's steps: a cooling or an autofocus between the go-to and the first frame can last over the whole flip window. A run held past the whole flip window then flips at the next step (#2356), also when a go-to already turned the mount: the routine runs once for nothing. The trigger forgets this after its flip, at another target, and when the mount says it is on the east side; what the run's other flip triggers remember by time alone for this target goes with its flip too, and the mount service forgets when the mount moves. This keeps a side that was seen; it still infers none. The guider asks the driver itself, stores its calibration under the driver's side and turns it over when that side changes. So while the kept side and the driver's side differ, guiding that starts again always calibrates again, and it does so once more after the late flip, because the guider holds that calibration under the wrong side. The calibration's record in the profile says so too, so this also holds after a restart of the daemon (`under_wrong_pier_side`, #2355). Neither time does it fall back to an earlier calibration.

### 58.6 Profile schema

Profile JSON gains a `meridian_flip` block (lives alongside §35.6 safety policy and §57 mount_safety):

```json
{
  "meridian_flip": {
    "enabled": true,
    "mode": "auto",                          // "auto" | "prompt" | "never"
    "pause_before_min": 1.0,
    "pause_after_min": 5.0,
    "max_wait_after_min": 15.0,
    "recenter_after_flip": true,
    "refocus_after_flip": "if_temp_drifted", // "always" | "if_temp_drifted" | "never"
    "refocus_temp_threshold_c": 2.0,
    "guider_recal": "auto_restore",          // "auto_restore" | "full" | "skip"
    "skip_target_if_below_floor": true,
    "first_flip_confirmed": false            // see §58.8
  }
}
```

For non-flipping setups (alt-az detected via Alpaca `AlignmentMode`, fork-on-wedge configured manually), set `enabled: false` and the meridian-flip UI is hidden from that profile's wizard + Settings.

### 58.7 Failure handling matrix

| Failure | Action |
|---|---|
| Mount slew error during flip | Retry 3× → pause sequence + critical notification |
| Post-flip plate-solve fails after 3 retries | Pause + warning notification (user can manually re-center) |
| Re-focus fails | Log warning, continue without re-focus (don't abort the night over a bad AF run) |
| Guider re-cal fails | Retry → pause + warning |
| Target below profile's hard altitude floor after flip | Skip target, advance to next; surface "M42 below horizon after flip" notification |

All equipment-impacting failures are subject to the unattended-safety pipeline in §58.9 if no user is present.

### 58.8 First-flip confirmation safety net

When a profile with no confirmed flip (`first_flip_confirmed: false`) fires its meridian-flip trigger, instead of flipping silently, ARA sends a critical notification after the pre-flip flight check passes and before it touches the guider or the mount, then waits 60 seconds, and after that for the meridian when the target is not past it yet. The alert and the countdown give the whole time until the mount moves. It does this on every flip until the user confirms one, not only the first:

> **Meridian flip not confirmed on this profile**
>
> This profile's meridian flips are not confirmed yet. The mount moves in about 10 min 36 s. Stop the run before then if the scope could hit the mount. Confirm a completed flip in Settings → Unattended running → When to stop.

The notification has no buttons. During the wait the run status counts down ("Meridian flip — not confirmed yet, the mount moves in 10:35"). If the user doesn't stop the run before then, the flip proceeds; a stop during the wait leaves the mount as it was. The wait is not a confirmation (#1589). When a flip runs to the end on an unconfirmed profile, ARA records it (`first_flip_completed_utc`, and `first_flip_pier_side_changed`: false when the mount reported no pier side, or the same pier side with flip safety off, or when "Use telescope side of pier" is off so nothing was compared (§58.5), so a driver that misreports pier side can still be confirmed after a check by eye) and posts a Warning asking the user to confirm it. The user confirms in Settings → Unattended running → When to stop (`POST /api/v1/profile/safety/first-flip/confirm`) if the scope cleared the mount and the tripod and frames and guiding came back; that sets `first_flip_confirmed: true` so later flips run silently. With no completed flip on record the confirm is refused (`first-flip-not-completed`). A flip that fails or is stopped records nothing (with flip safety on, an unchanged pier side fails the flip). ARA never confirms on its own. Re-arm (offered on a confirmed flip and on a completed flip not yet confirmed), a shared profile, an optics-train change and a new profile (a clone of the active profile from the wizard or a duplicate, or a create body) clear the confirmation and the record (the safety net assumes the rig hasn't changed since the user verified). A stored `true` with no completed flip on record (written by the earlier executor, which confirmed when its 60 s wait ended) loads as unconfirmed.

Catches the one failure mode that actually breaks gear: user creates a new profile, gets the timing number wrong, OTA tries to flip into the tripod. The 60-second pause is cheap insurance.

### 58.9 Unattended flip safety — four independent layers

For overnight unattended sessions (the most common astrophotography use case), four layers of defense protect a sleeping user. Each layer catches a different failure mode independently.

**Layer 1: Pre-flip flight check (runs ~2 minutes before the flip)**

Before issuing the flip slew, server verifies:

- **Endpoint prediction safe** — predict post-flip RA/Dec/alt/az. If below profile's hard altitude floor, skip target instead of flipping.
- **Mount reports healthy state** — no Alpaca-reported faults, tracking active, not parked, communication OK
- **Required equipment connected** — camera, guider (if re-cal enabled), focuser (if re-focus enabled). If anything is disconnected, attempt §42.3 hot-reconnect; if reconnect fails, abort the flip.
- **Predicted slew duration sane** — if mount estimates the flip slew will take longer than expected (e.g., > 90 s for a typical mount), suspect a stuck axis or driver confusion; abort and notify.

If any check fails, the flip does **not start**. Sequence pauses, urgent notification fires. Mount stays in pre-flip state (tracking sidereal) — a known-safe configuration.

**Layer 2: Watchdog during the flip slew**

Once the slew is in flight, a server-side watchdog samples mount state every 5 seconds:

- **Position must be progressing** — if reported RA/Dec hasn't changed for 15 seconds, mount is stalled → issue `AbortSlew`, mark flip failed
- **No position is not a stall while the mount says that it slews** (#2436) — a Celestron CGX looks for its home switches before it changes the pier side (27 to 39 s seen) and gives no RA/Dec until then. Only the time between positions that were read counts for the 15 seconds. The missing position has its own limit of 2 minutes. A mount that gives no position and does not say that it slews gets 15 seconds
- **Hard timeout** — flip slew must complete within 3× predicted duration or 5 minutes, whichever is shorter. Exceeded → `AbortSlew`, fail.
- **No Alpaca fault events** — driver reports a fault mid-slew → `AbortSlew`, fail
- **Pier side must change** — if mount reports `SideOfPier` unchanged after `IsSlewing = false` and for the 15 seconds after it (§58.5), flip likely didn't actually flip → fail (don't resume imaging on a possibly-still-on-wrong-side mount)

**Layer 3: Post-flip verification gate**

After the slew completes, before *any* imaging resumes:

- **Plate-solve mandatory** — up to 5 solve tries back to back (owner decision 2026-12-04, #1589; was 3 retries)
- **If all retries fail: imaging does NOT resume.** Sequence paused, urgent notification fires. Better to lose the rest of the night than to image with a misaimed scope.
- **Solved position must be within sanity bounds** of the intended target (default ± 2°). If solve succeeds but says "you're 30° off where you should be," fail at once rather than trust it: no sync, no slew, no further tries.

**Layer 4: Safe rest state on any failure**

When any of Layers 1-3 trigger a failure, the mount goes to a known-safe state immediately:

- If `Park` is configured and `CanPark = true` → **park the mount**. Safest possible position.
- If `Park` is not available → stop tracking, leave mount where the abort caught it.
- Cooler stays running (user may want to resume if conditions allow)
- Guider stopped (PHD2 corrections on a mis-aimed scope can drift further)
- Sequence marked paused; in-flight target's frames preserved
- A critical notification fires. It starts no alarm tone: the tone rings only for the causes in §35.5
- Exception (#2067): when the mount is stopped at any moment of the flip, from its notice and the wait for the meridian to the last settle (Stop Mount, Emergency Stop, the park of a reaction), the flip ends and Ara sends the mount nothing more, with flip safety on or off: no slew, no park, no tracking change, no autofocus, no guiding (a start of guiding that is under way is stopped). The run pauses with the urgent notification. After a person's stop no §58.12 countdown starts, because its end parks the mount; after a stop that Ara's own reaction sent, it does. The watchdog's own stop (Layer 2) is not such a stop: the safe rest follows it

**Clearance limit (#1589)**

A per-profile `clearance_max_altitude_deg`, active only while `clearance_limit_enabled` is on (off by default, so an upgraded profile behaves as before; the safety section, D9). It answers the 2026-11-05 near miss on the CM4: tracking M33 near the zenith with the rotator at PA 72°, the camera came close to the mount 30 minutes before any flip was due, and the only altitude limit was the horizon floor. While it is on:

- A REST GoTo (not a sync) to a target at or above it answers 409 `above-clearance-limit` (`altitude_deg`, `limit_deg`; `force` does not bypass it), and a sequence GoTo, a Center iteration or the flip goto fails the instruction before anything reaches the mount, with no op fault. It is one of Move Admission's position limits (ADR 0026).
- The flip does not start when the target will be at or above it at the flip (Layer 1's endpoint prediction, run whether or not `flip_safety_enabled` is on): nothing is touched and the run halts as on a failed flight check.
- `MountClearanceWatch` reads the mount's cached position every 5 s; a tracking, unparked, still mount at or above the limit has its tracking and guiding stopped, every active run paused (a plain daemon pause, so the §58.12 shutdown and its park do not start from it) and one Critical notification. It never slews, parks or unparks. Tracking turned back on above the limit is stopped again, with a new notification. The mount's RA follows the mount's own clock, so while the #2071 mount clock check has not verified that clock the watch takes the hour angle from the mount's own sidereal time, not the rig clock's; a mount that reports none is not judged (logged once) until its clock is verified.

At the limit counts as reached. One value covers the profile: it does not follow the rotator angle or the imaging train, so the user sets it for the angle where the camera comes closest. A pad move (MoveAxis) and the path of a slew are not checked; only where a slew ends is. PUT `/profile/safety` refuses a value not above 0° and under 90° (400).

### 58.10 Severity escalation during unattended hours

Profile gains an `unattended_hours` range (default: from astronomical dusk to astronomical dawn at site, or user-set time window). During unattended hours, all equipment-impacting event severities are **bumped one level**:

- `warning` → `critical`
- `critical` → `urgent`

As built: warning → error → critical. A critical message goes out through Pushover with high priority and starts no alarm tone (#2467).

Same events, graver severity, only when the user is presumed asleep. User adjusts the hours in profile if their schedule differs (e.g., a remote-observatory user with the observatory on a different timezone).

### 58.11 Connecting to "how the user hears about it"

the initial release's "no push notifications" limitation (§46.9) means the practical answer for the sleeping user is:

**Keep a desktop or tablet running WILMA on a device that is audibly near where you sleep, with its volume up.** The bundled safety alarm (§35.5) loops at the volume of the device until it is silenced or conditions clear. The app stays open, with the screen on (phone, tablet) or the computer awake. A Mac in the bedroom, an iPad on the nightstand, or a Linux laptop downstairs — anything that can play audio and has WILMA running.

docs/USER_GUIDE.md says so under "What the alarm needs to wake you".

True push notifications (FCM/APNs to phone lock screen even with WILMA closed) are committed on the `P1`–`P5` issue backlog per §46.9.

### 58.12 Unattended-failure graceful shutdown (30-minute countdown)

Triggers from **any** urgent-severity equipment-impacting failure where the sequence has paused awaiting user input. The flip failure case is one instance; mid-sequence equipment fault is another; storage unmount mid-night is another. Same pattern handles them all.

**The countdown:** when an urgent failure fires and the sequence enters `paused_awaiting_user` state, server starts a 30-minute countdown (profile `unattended_shutdown_wait_minutes`; new profiles default to 30, stored ones keep their value), and posts a notice with the time the rig shuts down. A step the plan asked for (`WaitForUser`) does not start it, and further failures before the user shows up join the same countdown (or the ladder that already ran) instead of starting another.

What starts the full wait again (= "user has come back"), for as long as the run still waits because of the failure (#2409):
- User acknowledges the urgent notification via WILMA (tap [Acknowledge])
- User issues any explicit API command (resume / abort / skip / Stop Mount / emergency stop / equipment control)
- User opens a new WebSocket connection from any WILMA device

What does NOT count as user attention:
- WILMA polling `/state` in the background
- Pre-existing WebSocket connections that have been quiet (heartbeat pings only)
- Background automated processes

A restart is silent. One notice comes 5 minutes before the shutdown (with a wait of 5 minutes or less: shortly after the first restart, once until the run pauses anew). Resume, Stop and Abort end the wait, and no countdown is left. A pause by a person, a `WaitForUser` step, a run that a person's Stop Mount holds and a profile with the shutdown off get none. A person who comes back during the shutdown stops it, and the full wait starts again while the run still waits. After a finished shutdown only a new pause starts a countdown.

If the whole wait elapses unattended, **graceful shutdown executes**.

**Shutdown sequence (in strict order, with timeouts):**

1. **Stop guider** (PHD2 stop, ~1 s)
2. **Warm cooler** — set target to ambient, ramp down at profile's configured rate (default 1°C/min, same as §28's ramp-up). Slow step — typically 10-30 min for a −10°C → +20°C ramp. Server doesn't block on this; warmup runs in background while subsequent steps execute.
3. **Park mount** if `CanPark = true` and a park position is configured (~30-60 s)
4. **Disconnect filter wheel / focuser / rotator / flat panel** (~5 s each)
5. **Disconnect camera** — *after* warmup completes. Important: don't disconnect mid-warmup; that strands the cooler at a cold setting and the sensor warms violently when power drops. Camera disconnect waits for ramp completion or a hard 30-min cap, whichever comes first.
6. **Mark session `ended_at`** in DB with reason `unattended_shutdown_after_failure`
7. **No alarm to stop** — the failure started no alarm tone (§58.9); an alarm that rings for a cause of §35.5 goes on until it is silenced or conditions clear

What stays running:
- The ARA server itself (so user can reconnect, review logs, see what happened)
- mDNS announce (so WILMA can still find the Pi)
- Notification system (both the failure event and the shutdown event remain in the feed)

**Why 30 minutes for new profiles** — 10 was too short (#1712). Long enough for a user who stepped outside to come back, grab their phone and tap acknowledge. Short enough that a sleeping user who genuinely doesn't wake up doesn't burn 6 hours of battery. NINA has no equivalent (it just keeps running); ASIAir powers things off harder on some failures but the threshold isn't user-configurable. ARA splits the difference and gives the user the dial.

**Configuration in profile:**

```json
{
  "unattended_failure_shutdown": {
    "enabled": true,
    "wait_minutes": 30,
    "actions": ["stop_guider", "warm_cooler", "park_mount", "disconnect_equipment"],
    "keep_server_running": true,
    "stop_alarm_after_shutdown": true
  }
}
```

The wait is configurable per profile (default 30 min; 5 for battery-limited field rigs). Disabling shutdown entirely is allowed but not recommended; wizard flags it as such.

### 58.13 What the user sees when they come back

When user reconnects to ARA the next morning, the first-screen-after-server-handshake shows a clear post-incident summary:

```
┌──────────────────────────────────────────────────────┐
│  Session ended overnight                              │
│  ──────────────────────────────────────────────────  │
│                                                       │
│  At 03:14 last night, meridian flip on M81 failed:    │
│  plate-solve after flip could not converge (3/3       │
│  retries failed).                                     │
│                                                       │
│  Sequence paused, critical notification sent, 10 min  │
│  with no response → equipment shut down gracefully    │
│  at 03:24.                                            │
│                                                       │
│  Frames captured: 47 (M81, all rated)                 │
│  Cooler warmed and camera disconnected normally.      │
│  Mount parked.                                        │
│                                                       │
│  [ Review failure details ]  [ View frames ]          │
│  [ Resume session ]  [ End session ]                  │
└──────────────────────────────────────────────────────┘
```

### 58.14 Pre-sleep checklist

Once the site is dark (the client's nautical-dark test, sun below −12°) and a sequence is running, ARA reads a one-shot self-test from the daemon (`GET /api/v1/preflight/today`) and shows it once per night as the bedtime card in WILMA (the evening's date is the acknowledgement key, so a 03:00 reconnect does not ask again); it stays on Setup → Before you sleep with a Refresh:

```
Tonight's sequence — pre-flight check

✓ Equipment: all 4 devices connected and healthy
✓ Storage: 412 GB free
✓ Plate solver: solver and star database (d50) present; not test-solved
✓ Cooler: at target (−10 °C)
✓ Mount safety: tracking; the flip watchdog uses the profile's expected slew time
✓ Tonight's sequence: M81 night is running

Planned meridian flips tonight:
  • 02:14 — M81 (alt 67° at flip, OK)
  • 04:33 — NGC 6188 (alt 12° at flip — below the soft warning, above the hard floor)

Unattended hours: 23:00 — 06:30
Alarm device: macbook-bedroom.local (alarm sound on). Keep the app open on it, with the volume up.
A phone or tablet must keep the screen on; a computer must stay awake.

  [ All good — let me go to bed ]   [ Adjust ]
```

Grading: the mount and camera must be connected (a failure otherwise); other selected devices that are not connected and unresolved faults are warnings; storage uses the profile's own warn/critical thresholds; the cooler is "at target" within 1 °C of its setpoint; a parked mount fails, an untracking one warns; the flip forecast is the active target's crossing of the flip point (meridian + `MinutesAfterMeridian`) graded against the site's soft warning and hard floor. Anything the daemon cannot read grades *unknown*, never a silent ok. The daemon's `all_good` field is false only for a failure or a flip below the hard floor. The app is stricter. An alarm that cannot ring (its sound off, no device, or this app is the alarm device and its Linux sound check finds a problem) is a warning too. With a warning or a failure no button, line or mark calls the night good: the first button then reads "I know — let me go to bed", and the Checklist step gets no check mark when it is answered (#2467). Both buttons answer the night.

Deferred (the card says so where it matters): a real test solve (the solver and star database are checked for presence only), a slew-rate check (Alpaca has no slew-duration estimate; the §58.9 watchdog uses the profile's expected flip seconds), forecasts for the sequence's non-active targets (only the live target's coordinates are readable; the card counts the rest), and verifying the alarm device is audible (the card names the connected client and whether "Play a sound for safety alerts" (`notifications.sound_alert`) is on; only a Linux alarm device can tell, for itself, that it has no sound output or plugins).

### 58.15 WebSocket events

Beyond the §46.3 catalog entries (`meridian_flip.imminent` info, `meridian_flip.starting` info, `meridian_flip.complete` info, `meridian_flip.failed` critical), §58 adds:

```json
{ "type": "meridian_flip.preflight_failed",   "payload": { "reason": "endpoint_below_floor", "target": "M42" } }
{ "type": "meridian_flip.watchdog_aborted",   "payload": { "stage": "slew", "reason": "position_stalled" } }
{ "type": "meridian_flip.postflip_solve_failed", "payload": { "retries": 3, "last_error": "..." } }
{ "type": "unattended_shutdown.countdown_started", "payload": { "wait_minutes": 10, "trigger_event_id": "..." } }
{ "type": "unattended_shutdown.completed",   "payload": { "actions_taken": [...], "duration_seconds": ... } }
```

### 58.16 API endpoints

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/meridian-flip/state` | Current flip state (idle/imminent/executing/complete/failed); time-to-next-flip estimate |
| `POST` | `/api/v1/meridian-flip/skip` | Skip the upcoming flip; advance to next target instead |
| `POST` | `/api/v1/profile/safety/first-flip/confirm` | User confirms the profile's completed flip (§58.8, #1589); `/api/v1/profile/safety/first-flip/rearm` asks again |
| `GET` | `/api/v1/preflight/today` | Pre-sleep checklist data (§58.14) |
| `POST` | `/api/v1/unattended-shutdown/acknowledge` | User acknowledges urgent failure, the full wait starts again while the run still waits |

All mutating endpoints require `Idempotency-Key` (§60.5).

### 58.17 What's deferred

- Per-target flip overrides in the sequence (per-target "always re-focus after flip" etc.)
- Custom `BeforeMeridianFlip` / `AfterMeridianFlip` user hook scripts (folds into the plugin/scripting ROADMAP work)
- Mount-driven trigger mode (using mount's reported pier-side change instead of HA timing — relies on driver honesty; future once Alpaca driver compliance settles per §52.5)
- "Permitted side of meridian" constraint (advanced — force always-east or always-west imaging)
- Push notifications to phone lock screen (FCM/APNs — §46.9, ROADMAP)

---

## 59. Autofocus — Smart Focus + Classic AF fallback

The most-tweaked NINA subsystem, redesigned. NINA's autofocus panel exposes 17 settings the user must understand before they can focus. **ARA exposes 6, and discovers the rest from observation.** This section is one of the §0.5 "better than NINA" wins.

### 59.1 Two modes — Smart Focus (primary) + Classic AF (calibration + fallback)

| Mode | When used | Duration per run |
|---|---|---|
| **Smart Focus** | After calibration. Every routine AF trigger uses this. | 30-90 s (2-3 exposures) |
| **Classic AF** (9-step parabolic/hyperbolic curve, HocusFocus star detection, inherited from NINA) | First calibration on a new profile. Fallback when Smart Focus diverges. User-requested via manual "Run full focus curve" button. | 3-5 min (9-11 exposures) |

Smart Focus is the visible mode; Classic AF runs only when needed. Users typically only see Classic AF on first night per profile (calibration) and almost never again.

### 59.2 The core insight behind Smart Focus

A defocused image carries information about *how far* and *which direction* it's out of focus, not just *that* it's out of focus. SCTs, Maksutovs, RCs, and Newtonians defocus into donuts whose diameter scales linearly with distance from focus; refractors broaden in characteristic FWHM patterns. Once we've learned the relationship between defocus distance and image features for a specific rig, **we don't need a 9-step curve every time — we need one image to read the rig's current state and predict the correct focuser move.**

NINA doesn't do this. ASIAir doesn't either. PixInsight has a research-grade tool for it but it's offline-only. ARA brings it to the live capture pipeline.

### 59.3 Smart Focus algorithm

**Phase 1 — Calibration (once per profile, ~5 minutes, auto-runs on first AF trigger of a new profile):**

Server runs a traditional 9-step Classic AF curve. At each step it records a feature vector richer than HFR alone:

- HFR (Half-Flux Radius)
- Star FWHM
- **Donut outer diameter** (obstructed scopes — SCT, Mak, RC, Newtonian)
- **Donut inner diameter** (central obstruction shadow)
- **Donut ring thickness** = outer − inner
- **Asymmetry coefficient** — intra-focal vs extra-focal star profiles differ; this disambiguates "which side of focus" we're on. Defined (#1139, 2026-10-28) as the rim-vs-core ratio **A = (rim − core) / (rim + core)**, per star, of the mean surface brightness in the core (r < 0.3·R90) and the rim (0.6·R90 ≤ r ≤ 0.9·R90), R90 being the radius that holds 90% of the star's light; the frame's value is the median over its stars. −1 = light in the core with a soft halo, +1 = light at the rim (or a dark obstruction hole), ≈ 0 = an evenly lit disc. The core is sampled from the frame, not only the detected blob, so an obstruction shadow below the detection threshold still reads dark. Not a focus measure (HFR/FWHM are): stars under 3 px (R90) read 0. Like the radial-profile skew, its sign per side depends on the rig's spherical aberration, so the side classifier learns it from the calibration sweep's labelled arms; both are candidates for refractors and obstructed scopes. Shown per probe in the run record (the V-curve tooltip) and on each Smart shot
- **Median star roundness**
- **Background-corrected star peak**
- **Stars detected count**

Server fits the curve as before and stores the **inverse mapping**: given a feature vector, what focuser offset would produce it? This calibration table persists in the profile across sessions.

After the curve, a backlash probe routine runs (§59.7) — adds 60-90 s.

After backlash probe, a collimation health check runs (§59.10) — adds zero time (uses calibration images already captured).

Total calibration cost: **~5 minutes, one-time per profile.**

**Phase 2 — Smart Focus run (every subsequent AF trigger):**

```
1. Take one exposure at current focuser position (5 s default)
2. Extract feature vector from the frame (same metrics as calibration)
   2a. Shot 1 already within target tolerance → bracket it instead of
       trusting one frame: shots 2-3 at ± the calibration's half-width
       (− side first, centre re-entered from above). Both sides ≥ 1.3×
       the centre → shot 4 at the parabola's vertex when it sits off
       the centre (kept only when < 0.97× the centre shot), then shot 5,
       a confirmation frame at the final position — up to FIVE shots.
       A side under 0.97×, no clear rise, a thin bracket shot, or a
       vertex outside the bracket → Classic AF (`bracket_failed`)
3. Predict offset + direction by looking up the feature vector in the
   calibration table — gives both magnitude AND sign
4. Move focuser by predicted offset, landing from above like every
   calibration sample (§59.7 — an upward move overshoots, then comes
   down; no user input)
5. Take second exposure, measure HFR
6. Done in TWO shots IF:
     - HFR within target tolerance (default 10% above the
       calibration's measured in-focus HFR)
     - HFR improved vs shot 1
7. Done in THREE shots IF: HFR improved but missed target →
   small correction (±20% of step 3's magnitude), final exposure
8. Fall back to Classic AF IF: HFR got worse after shot 2 (direction
   prediction wrong) OR feature vector outside calibration range OR
   fewer than 30 stars detected OR prediction confidence < threshold
```

Typical time: **30-90 seconds.** vs Classic AF's 3-5 minutes.

### 59.4 Telescope-type model

The features that matter differ by optical design. User declares once in the wizard:

| Type | Primary defocus features used |
|---|---|
| **Refractor** (no central obstruction) | FWHM, asymmetry coefficient, peak-to-background ratio |
| **Schmidt-Cassegrain (SCT)** | Donut outer/inner diameter, ring thickness, central shadow depth |
| **Maksutov-Cassegrain** | Same as SCT but with tighter inner-hole expectations (smaller secondary) |
| **Ritchey-Chrétien (RC)** | Donut features with smaller central obstruction model |
| **Newtonian** | Donut features + diffraction spike length/angle (spider vanes shift visibly when defocused) |
| **Other / unknown** | Fall back to HFR-only (Classic AF behavior) |

Wizard's telescope screen captures this once. Server uses the right feature extractor automatically. Tooltip on the dropdown shows example out-of-focus star images per type so the user understands what they're picking.

### 59.5 Triggers — when ARA auto-runs Smart Focus

Six trigger conditions, OR'd together, individually configurable:

| Trigger | Default | What it catches |
|---|---|---|
| **Sequence start** | ON | Establishes baseline |
| **Time interval** | 90 min | Long-term drift catch-all |
| **Sensor temp Δ** | 1.5 °C since last AF | Temperature is the dominant drift driver |
| **HFR drift** | 15% above session median over 3 frames | Catches drift the time-interval missed |
| **Post-meridian-flip** | per §58.4 `refocus_after_flip` policy | OTA flexure + temp drift during flip |
| **First use of a filter** | ON | Discovers per-filter focus offsets |

Each trigger consults `GET /api/v1/diagnostics/current` before firing (§59.9). Non-nominal diagnostic states defer the AF.

### 59.6 Filter policy — `use_current_filter` only

AF always runs on whichever filter is currently in the wheel. No swap-to-luminance behavior.

**Why this matters:** users with non-parfocal filters would have their focuser positioned wrong if AF swapped to L and then back to (e.g.) Hα. Per-filter offsets are learned naturally as the sequencer uses each filter for the first time and triggers AF (per the "first use of a filter" trigger).

If a filter has too few stars (< 30 detected at the calibration exposure time), server doubles exposure and retries once. Still fewer than 30 stars → AF skipped with a notification: *"Insufficient stars on this filter for autofocus. Continuing with previous focus position. Consider manual focus check from the equipment panel."*

The `always_luminance` alternative was considered and rejected: too dangerous when filters aren't parfocal, too time-costly when they are (extra swap = extra delay = extra mount tracking variance).

### 59.7 Backlash: measured once, cancelled by approaching from above

Backlash is **never manually measured by the user**. Ara does not compensate it by adding steps to a move; it makes every move that matters end the same way: **moving down**, the direction every calibration sample and sweep probe is approached from. A downward landing after an upward move first takes up the gear's slack, so the overshoot above the target must be larger than the backlash.

**Measurement (#1319):** a probe appended to the calibrating Classic sweep measures the upward backlash (three frames from best focus: down 4 steps, straight up to best, then up to best + the estimate). Stored on the focus calibration (`backlash_up_steps`, `backlash_verified`) and shown in the run record. 2026-10-17 on the CM4's ZWO EAF: 48 steps.

**Use:** the overshoot every landing from above passes through depends on the measurement (`SweepOvershoot`). With a verified backlash it is one sweep step, or **1.5 × the measured backlash** when that is more (`ApproachOvershoot`). Without one it is at least the half-width of the sweep (steps × step size): 70 steps for a sweep of 7 × 10, because 10 steps did not take up 32 steps of play on 2026-12-25. It never goes past the end of the focuser's travel. Smart Focus uses the larger of `ApproachOvershoot` and the overshoot of the sweep that Ara would run. It applies to the Classic sweep's entry and final move, each upward move of the coarse search (its first probe too), the landings of the backlash probe, the Smart bracket's + side, the centre and vertex returns, the return to the start after a failed or cancelled run, and since #1139 to Smart Focus's predicted move, trim and reversal when they go upward (they used to move straight up and stop a backlash short).

**Equipment change (#1362):** `EquipmentIdentityReconciler` re-reads the focuser's Alpaca `UniqueID` on every connect and at sequence start; a different device clears the focus calibration (backlash included), posts *"Focuser changed"* to the inbox, and the next AF run recalibrates.

**Not built, by decision (2026-10-28):** passive refinement of the backlash value from every Smart run, and re-measuring it after a focuser stall. The value only sizes an overshoot that already carries a 1.5× margin, so refining it buys nothing; a stall is reported as a §42.2 fault (row "Focuser stalls").

### 59.8 Curve fitting + Classic AF specifics (calibration + fallback path)

When Classic AF runs (calibration or fallback):

- **Primary algorithm:** parabolic with weighted least-squares
- **Auto-fallback:** hyperbolic if parabolic R² < 0.85
- **Trendlines:** available via advanced disclosure for unusual star profiles
- **Steps per run:** 9 (4 above + center + 4 below)
- **Step size:** auto from focuser's reported step size + previous curve width
- **Exposure per step:** 5 s default
- **Star detection:** HocusFocus algorithm (inherited from NINA), threshold 5σ above background, minimum 30 stars

### 59.9 Diagnostic integration — smart skip during bad conditions

Per §51 diagnostics: if the live signal pattern matches `clouds_passing`, `aperture_blocked`, or `dew_formation`, **AF triggers defer** rather than fire.

Smart Focus run takes 30-90 s and Classic AF fallback takes 5 min; running either during clouds will just fail and waste sky time. Better to wait for conditions to recover, then fire AF, then resume imaging.

Implementation: every AF trigger consults `GET /api/v1/diagnostics/current` before firing. If diagnostic state is non-nominal, queue the AF for "fire when state returns to green." User-visible notification: *"Autofocus deferred — clouds passing. Will run when conditions recover."*

NINA fires AF regardless of conditions. This is a meaningful sky-time savings per §0.5 pillar 1.

### 59.10 Collimation health detection — free byproduct of calibration

Calibration already captures donut images at multiple defocus distances. For obstructed scopes (SCT / Mak / RC / Newtonian), server extracts:

- Per-star donut outer-ring centroid
- Per-star donut inner-ring centroid (central obstruction shadow center)
- Per-step centroid offset vector (magnitude + direction)
- Per-step ring asymmetry coefficient

In perfect collimation, outer and inner centroids coincide. Offset → secondary tilt (SCT/Mak/RC) or primary+secondary tilt (Newtonian).

**Robustness:** server averages measurements across many stars near the center of the FOV (off-axis stars are affected by coma/field-curvature), and across multiple defocus steps (real miscollimation grows linearly with defocus; atmospheric seeing produces random offsets). False-positive resistance is the priority.

**Severity thresholds:**

| Centroid offset (% of donut diameter) | Verdict | Surface |
|---|---|---|
| < 5% | "Collimation looks good" | Info line in calibration completion summary |
| 5-15% | "Slight miscollimation detected" | Warning notification with clock-position direction |
| > 15% | "Significant miscollimation — recommended to collimate before continuing" | Critical notification |

**Direction reporting — clock position viewed from behind the eyepiece:**

> *"Donut centroid offset: 12% of donut diameter, toward 4 o'clock (viewed from behind the eyepiece).
> For your Schmidt-Cassegrain, this typically means the secondary mirror is tilted. Consult your scope's collimation procedure documentation.
> [Acknowledge]  [Don't warn again this session]"*

Notification stays in the feed; user can revisit anytime.

**What ARA does NOT do yet:**

- Prescriptive screw-turning guidance (per-scope-model + per-mount-orientation; consequences of bad guidance are real — wait for the community-curated knowledge base (ROADMAP))
- Auto-collimation routines (require motorized secondary or robotic collimation tools — out of scope)
- Refractor collimation detection (signature is subtle in defocus images; deferred — see the `P1`–`P5` issue backlog design pass)

### 59.11 Failure handling

| Failure | Action |
|---|---|
| Calibration curve quality bad (Classic AF couldn't fit even with hyperbolic fallback) | Notify user; abort calibration; Smart Focus disabled until manually re-attempted |
| Smart Focus shot 1 → shot 2: HFR worsened | Direction prediction wrong; reverse direction with half magnitude; take shot 3. If still worse → fall back to full Classic AF |
| Smart Focus diverges (3 shots, HFR still worse than start) | Restore original position; fall back to full Classic AF on next trigger; log; if happens twice in a session, mark calibration stale and queue re-calibration |
| Feature vector outside calibrated range (severely defocused) | Fall back to Classic AF — calibration only covers ±N steps |
| Diagnostic state non-nominal | Defer per §59.9 |
| Fewer than 30 stars detected at current filter | Double exposure, retry once; still <30 → skip AF + notify |
| Focuser stall (commanded position not reached) | Per §42.2 retry → recalibrate backlash → notify |
| Three consecutive AF runs with declining curve quality | Per §40.7 cycling-degradation pattern — notify *"AF can't catch this — probably transient atmospheric, not a focus issue"* + pause AF triggers for next 30 min |

### 59.12 UI during an AF run

Silent multi-minute UI is bad UX. WILMA shows a live AF panel during both Smart Focus and Classic AF:

```
┌──────────────────────────────────────────────────────┐
│  Smart Focus in progress (shot 2 of 2-3)             │
│  Filter: L   Calibrated: 2026-05-12                  │
│  ──────────────────────────────────────────────────  │
│                                                       │
│  Shot 1 — current position 14820:                     │
│    HFR 1.85   Donut Ø 24 px → prediction: move OUT 38│
│                                                       │
│  Shot 2 — predicted position 14858:                   │
│    HFR 1.42 ✓ (target ≤ 1.47)                         │
│                                                       │
│  [thumb of shot 2's frame]                            │
│                                                       │
│  [ Cancel — restore previous position ]               │
└──────────────────────────────────────────────────────┘
```

Classic AF (calibration / fallback) shows the traditional HFR-vs-position curve plot in real-time (as I specced in the earlier §59 draft):

```
┌──────────────────────────────────────────────────────┐
│  Calibrating Smart Focus (Classic AF, step 5 of 9)   │
│  Filter: L   Telescope: Schmidt-Cassegrain           │
│  ──────────────────────────────────────────────────  │
│  HFR                                                  │
│  3.5  ●                              ●                │
│  3.0     ●                        ●                   │
│  2.5        ●                  ●                      │
│  2.0           ●  ←now      ●                         │
│  1.5              ●  ?    ●                           │
│        14600  14700  14800  14900  15000              │
│  Stars: 487   Best so far: 14820 (HFR 1.4)            │
│  ──                                                   │
│  After this curve: backlash probe (~60s),             │
│  then collimation check (instant), then ready.        │
└──────────────────────────────────────────────────────┘
```

Implemented via existing WebSocket event stream — server emits `autofocus.shot_complete` / `autofocus.step_complete` events.

### 59.13 Profile schema

```json
{
  "autofocus": {
    "enabled": true,
    "telescope_type": "sct",                  // refractor | sct | mak | rc | newtonian | other
    "triggers": {
      "on_sequence_start": true,
      "time_interval_min": 90,
      "temp_delta_c": 1.5,
      "hfr_drift_pct": 15,
      "hfr_drift_consecutive_frames": 3,
      "post_meridian_flip": "if_temp_drifted",
      "first_use_of_filter": true
    },
    "target_hfr_tolerance_pct": 10,
    "diagnostic_skip_when_unstable": true,
    "classic_fallback_enabled": true,
    "backlash": {
      "auto_discover": true,
      "in_steps": null,
      "out_steps": null,
      "compensation_mode": "overshoot",
      "passive_refinement": true,
      "verified": false,
      "last_refined_at": null
    },
    "collimation_check": {
      "enabled": true,
      "warn_threshold_pct": 5,
      "critical_threshold_pct": 15,
      "last_check": null,
      "last_offset_pct": null,
      "last_offset_clock_position": null,
      "last_severity": null
    },
    "advanced": {
      "calibration_temp_delta_c": 8,
      "exposure_seconds": 5,
      "min_stars": 30,
      "classic_algorithm_primary": "parabolic",
      "classic_algorithm_fallback": "hyperbolic",
      "classic_fallback_r2_threshold": 0.85,
      "classic_steps_total": 9
    }
  }
}
```

**Six user-visible knobs.** Everything else (advanced + backlash details + collimation thresholds) hidden behind a disclosure. Compare to NINA's 17-knob panel.

### 59.14 Reformed wizard's focuser/telescope screen

```
Telescope type:        [▼ Schmidt-Cassegrain (SCT)             ]
                          Refractor
                          Schmidt-Cassegrain (SCT)
                          Maksutov-Cassegrain
                          Ritchey-Chrétien (RC)
                          Newtonian
                          Other / unknown

Focuser step size:     0.5 microns/step  (auto-detected from Alpaca)

Run focus on:          ☑ Sequence start
                       ☑ Filter change
                       ☑ Temp change > 1.5°C
                       ☑ Every 90 minutes
                       ☐ After meridian flip (configured per §58)

ARA will calibrate Smart Focus on your first autofocus run of
the night (~5 minutes, one-time per setup). It learns your rig
including backlash, and also checks collimation while it's at
it. After calibration, autofocus completes in 2-3 exposures.

  [< Back]    [Skip — use defaults]    [Next >]
```

**Five user-facing questions.** Zero backlash questions. Zero algorithm-internals questions. Vs NINA's seventeen.

### 59.15 API endpoints + WebSocket events

| Method | Path | Purpose |
|---|---|---|
| `POST` | `/api/v1/autofocus/run` | Manual trigger (runs Smart Focus if calibrated, else Classic AF) |
| `POST` | `/api/v1/autofocus/recalibrate` | Force full calibration (Classic curve + backlash probe + collimation check) |
| `POST` | `/api/v1/autofocus/cancel` | Cancel in-flight AF; restore previous position |
| `GET` | `/api/v1/autofocus/state` | Current state + current shot/step if running |
| `GET` | `/api/v1/autofocus/calibration` | Current calibration table (for display/debug) |
| `GET` | `/api/v1/autofocus/collimation` | Latest collimation check result |
| `GET` | `/api/v1/autofocus/history` | Per-session list of AF runs with metrics (for §50 Stats Focus & Temperature view) |

WebSocket events:

```json
{ "type": "autofocus.started",         "payload": { "mode": "smart" | "classic", "filter": "L", "trigger": "..." } }
{ "type": "autofocus.shot_complete",   "payload": { "shot_index": 1, "position": 14858, "hfr": 1.85, "stars": 487, "asymmetry": -0.42, "predicted_offset": -38, "direction_source": "classifier" } }
{ "type": "autofocus.step_complete",   "payload": { "step_index": 5, "position": 14820, "hfr": 1.43, "stars": 487 } }
{ "type": "autofocus.curve_fit",       "payload": { "algorithm": "parabolic", "r_squared": 0.94, "best_position": 14817 } }
{ "type": "autofocus.calibration_complete", "payload": { "best_position": 14817, "backlash_in": 23, "backlash_out": 18, "collimation_offset_pct": 4, "collimation_severity": "good" } }
{ "type": "autofocus.completed",       "payload": { "mode": "smart", "final_position": 14858, "final_hfr": 1.40, "duration_seconds": 47, "shots": 2 } }
{ "type": "autofocus.deferred",        "payload": { "reason": "clouds_passing" } }
{ "type": "autofocus.fallback_classic","payload": { "reason": "smart_focus_diverged" } }
{ "type": "autofocus.failed",          "payload": { "reason": "...", "restored_position": ... } }
{ "type": "collimation.warning",       "payload": { "offset_pct": 12, "clock_position": "4 o'clock", "scope_type": "sct" } }
```

### 59.16 §61 settings registry coverage

Every Smart Focus setting registered with appropriate `keywords`:

- `autofocus.enabled` — keywords: `autofocus, AF, smart focus, focus, automatic`
- `autofocus.telescope_type` — keywords: `telescope, scope, optical design, SCT, refractor, newtonian, RC, maksutov`
- `autofocus.triggers.time_interval_min` — keywords: `autofocus interval, focus frequency, AF every`
- `autofocus.triggers.temp_delta_c` — keywords: `temperature, temp, thermal, drift, focus on temp`
- `autofocus.triggers.first_use_of_filter` — keywords: `filter offset, per filter, filter change focus`
- `autofocus.collimation_check.enabled` — keywords: `collimation, alignment, donut, secondary mirror`
- `autofocus.classic_fallback_enabled` — keywords: `classic AF, full curve, NINA-style focus, fallback`

Search for "collimation" surfaces both the check-enabled toggle and the latest reading. Search for "backlash" surfaces the auto-discover toggle and current values in the advanced section.

### 59.17 What's NINA-preserved vs ARA-changed

**Preserved verbatim:** HocusFocus star detection algorithm, parabolic/hyperbolic/trendline curve fitting math, NINA's retry semantics within a Classic AF run, per-filter offset model, temp comp slope math.

**ARA additions:**
- Smart Focus feature-vector calibration table + inverse lookup
- 2-3 shot focus pattern after calibration
- Telescope-type model for feature selection
- Three-layer backlash auto-discovery
- Collimation health detection during calibration
- Diagnostic-skip integration with §51
- Equipment-change auto-invalidation
- Live UI panel showing per-shot progress
- Settings reduced from 17 to 6 visible
- §50 Stats Focus & Temperature integration (every AF run's curve / shots stored)

### 59.18 Future expansion paths

- **ML-driven feature extraction** — small on-device CNN trained on (out-of-focus image → focuser offset) pairs collected from early users' calibration runs (opt-in telemetry). Improves prediction accuracy and reduces shot count to 1-2 typical.
- **Temperature-aware backlash model** — backlash varies with lubricant viscosity at cold temps. Build backlash-vs-temp curve per profile.
- **Load-aware backlash** — vertical-hang imaging trains pull on the focuser differently than horizontal pointing. Account for mount altitude.
- **Prescriptive collimation guidance** — per-scope-model + per-mounting-orientation screw-direction guidance, community-curated knowledge base (paired with `MOUNT_TIPS.md` pattern from §52.7).
- **Star-test mode** — dedicated workflow for diagnosing collimation without running a sequence. User taps "Check Collimation"; server takes a single defocused image, shows annotated centroid offsets per star across the field.
- **Refractor collimation detection** — research-grade signal extraction from out-of-focus Airy disk distortion.
- **Collimation drift trending** — multi-session collimation tracking in §50 Stats Equipment Health.
- **Tilt-aware focus** — focus position varies across the field. A future release measures sensor tilt and accounts for it.
- **Adaptive step pattern in Classic AF** — start wide, narrow on subsequent steps once a rough minimum is found.
- **Multi-star sampling** — track 5 specific named stars instead of bulk HFR median (better for non-uniform fields).

---

## 60. API conventions

Cross-cutting rules that apply to every endpoint defined in §9 and elsewhere in the playbook. Belongs alongside §9 (contract) and §49 (docs) conceptually; placed at the end to avoid renumbering existing cross-references.

### 60.1 Error response shape — RFC 7807 problem+json

Every non-2xx response carries an `application/problem+json` body following RFC 7807. ASP.NET Core's `ProblemDetails` middleware handles the bulk of this for free.

```json
{
  "type": "https://openastro.net/errors/equipment-not-found",
  "title": "Equipment not found",
  "status": 404,
  "detail": "No camera with id 'cam-abc123' is connected",
  "instance": "/api/v1/equipment/camera/cam-abc123",
  "deviceType": "camera",
  "knownDevices": ["cam-xyz789"]
}
```

- `type` URLs do **not** need to resolve to a live page in the initial release (they're identifiers, not docs links). A future release may publish a real `/errors/` site.
- ARA-specific context lives as top-level extension fields, not nested under `extensions` (per RFC 7807 §3.2 — extension members are inline).
- 422 validation errors include an `errors` map keyed by JSON-pointer path, mirroring ASP.NET Core's default:
  ```json
  {
    "type": "https://openastro.net/errors/validation",
    "title": "Request validation failed",
    "status": 422,
    "errors": {
      "/schemaVersion": ["unrecognized version 'openastroara-sequence-v2'"],
      "/instructions/3/camera_id": ["camera 'cam-abc' not in active profile"]
    }
  }
  ```

### 60.2 Pagination — cursor-based, opaque token

All list endpoints (`/notifications`, `/frames`, `/sessions`, `/sequences`, `/mosaics`, `/stats/*` that return rows) follow the same shape:

```
GET /api/v1/notifications?limit=50&cursor=eyJ0cyI6IjIwMjYtMDUtMTkifQ

Response:
{
  "items": [ ... ],
  "next_cursor": "eyJ0cyI6IjIwMjYtMDUtMTgifQ" | null,
  "has_more": true
}
```

- Default `limit` = 50; maximum = 500; values outside the range clamp.
- `cursor` is opaque (base64-encoded JSON internally). Clients must not interpret or construct it; they only echo what the server returned.
- `next_cursor: null` + `has_more: false` means end of results.
- Endpoints where total count is genuinely useful (e.g., Stats Overview tiles) include `total` on the **first page only** (request without `cursor`). Subsequent pages omit it (computing total over a moving window is expensive and rarely needed once you're scrolling).

### 60.3 Request size limits

| Body type | Default cap | Override |
|---|---|---|
| JSON request body | 10 MB | `OPENASTROARA_MAX_JSON_MB` env var |
| Multipart upload (NINA import, backup restore, server update push) | 100 MB | `OPENASTROARA_MAX_UPLOAD_MB` env var |
| WebSocket message (in either direction) | 64 KB | not configurable |

Exceeding the cap returns 413 with a problem+json body explaining the limit + override path.

The server-update endpoint (§33.3) is a special case — its tarball is typically 30-50 MB; the 100 MB cap accommodates future growth without env-var tweaks.

### 60.4 `GET /api/v1/server/state` — UI rehydrate snapshot

Single endpoint that returns everything WILMA needs to redraw the app shell. Called on first connect and after every reconnect per §32.5. Not paginated; expected response size 5-50 KB JSON.

```json
{
  "server":          { "version": "0.0.1-ara.1", "status": "ready", "uptime_seconds": 12345, "session_id": "sess_abc" },
  "time_sync":       { ... §31.3 shape ... },
  "storage":         { ... §29.2 shape ... },
  "active_profile":  { "id": "prof_xyz", "name": "Backyard Texas" },
  "equipment": {
    "camera":  { "connected": true, "device_id": "...", "state": "idle" },
    "mount":   { "connected": true, "device_id": "...", "state": "tracking" },
    "focuser": { "connected": false },
    "filter_wheel": { "connected": true, "device_id": "...", "current_slot": 1 },
    "rotator":  { "connected": false },
    "guider":   { "connected": true, "rms_total": 0.42 },
    "dome": { "connected": false },
    "switch": { "connected": false },
    "weather": { "connected": false },
    "safety_monitor": { "connected": false },
    "flat_panel": { "connected": false }
  },
  "sequence":      { "id": "seq_def", "status": "running", "current_target": "M42", "current_instruction": "TakeManyExposures", "progress_pct": 47 },
  "current_frame": { "id": "frm_ghi", "exposure_remaining_seconds": 23.4, "preview_url": "/api/v1/frames/frm_ghi/preview" },
  "polar_align":   null,
  "diagnostics":   { ... §51.7 current shape ... },
  "active_alerts": [ ... open critical/urgent notifications, newest first ... ],
  "ws_resume_token": "ws_token_jkl"
}
```

**`ws_resume_token`** — the cleanest answer to "did WILMA miss any events while disconnected." Despite the name, this is a *replay cursor*, not an auth token (ARA has no API auth per §67). The server keeps a 1-hour ring buffer of WebSocket events. On reconnect, the client passes the cursor via WS query string (`?resume=ws_token_jkl`); server replays events the client missed, then resumes live streaming. Beyond 1 hour (or if the cursor is unrecognized), the client trusts the `/state` snapshot and starts fresh.

Any nullable section means "not currently active / not configured" — clients render accordingly rather than treating it as an error.

### 60.5 Idempotency — `Idempotency-Key` header, 24h dedup

Every mutating endpoint (POST / PUT / PATCH / DELETE) accepts an `Idempotency-Key: <client-generated-uuid>` header:

| Server sees | Behavior |
|---|---|
| Key + identical request body, within 24h | Returns the cached response verbatim |
| Key + different request body | 409 Conflict with problem+json explaining the mismatch |
| No key supplied | No dedup; request processed normally (client opted out) |

Required-vs-optional per-endpoint declared in the OpenAPI spec. Required on:

- `POST /api/v1/sequences/{id}/start`
- `POST /api/v1/server/emergency-stop`
- `POST /api/v1/polar-align/*`
- `POST /api/v1/server/update`
- `POST /api/v1/server/backup/restore`

Optional on read-only ops + naturally-idempotent ops (e.g., `PUT /api/v1/frames/{id}` rating update — setting the same rating twice is fine).

WILMA generates a fresh UUID per user-initiated mutation; HTTP-level retries after network blips reuse the key. Server-side storage: SQLite table `idempotency_keys (key TEXT PRIMARY KEY, request_hash TEXT, response_status INT, response_body BLOB, expires_at TIMESTAMP)` with 10k-entry LRU + nightly prune of expired rows.

### 60.6 Rate limiting

ARA keeps it minimal today — LAN-only, single user, no auth (per §67), no real abuse vector:

| Surface | Limit |
|---|---|
| WebSocket connections | 1 active per Pi (enforced by §27 single-client policy) |
| General API requests | None |
| Backup-stream pull (§44) | Client-side token-bucket bandwidth limit; no server-side cap |

A future release may add per-endpoint limits once §67.4 remote-access mode lands — at that point auth, TLS, and rate limiting all enter together for the internet-facing surface.

### 60.7 Cross-section updates

- **§9** — add forward-reference: "See §60 for shared API conventions (errors, pagination, size limits, idempotency)."
- **§9 endpoint list** — add `/api/v1/server/state` to the Server group.
- **§32.5** — replace "fetches `GET /api/v1/server/state` snapshot" (which referenced an unspec'd endpoint) with explicit reference to §60.4.
- **§40.3, §44.5, §46.8, §47.7, §50.16** — list endpoints inherit cursor pagination from §60.2 without restating.
- **OpenAPI spec (`openapi.yaml`)** — every endpoint documents its error shape via `application/problem+json` responses, declares whether `Idempotency-Key` is required, and references the shared component schemas for the pagination wrapper.

### 60.8 Liveness + readiness endpoints — `/healthz` + `/readyz`

Lightweight HTTP probes for external monitoring (uptime-kuma, Prometheus blackbox, Pingdom, etc.). Distinct from `/api/v1/server/state` (which is the heavy UI-rehydrate snapshot per §60.4) — these are cheap, low-latency, no-auth checks designed for high-frequency polling.

**Path convention.** Both endpoints live at the root, NOT under `/api/v1/` — they exist outside the versioned API surface because external monitors expect well-known names regardless of API version, and we want them callable even during partial startup states when the v1 router may not be fully mounted.

**Authentication.** None, matching §67 (trusted-LAN posture). Both endpoints are safe to expose on any interface the server binds to. future remote-access mode keeps them open on the LAN interface but adds auth on the remote interface.

**`GET /healthz` — liveness:**

- **Purpose:** "is the process alive and able to respond to HTTP?"
- **Response time target:** < 10 ms. No DB queries, no disk I/O, no equipment probing.
- **Logic:** if the HTTP handler runs, return 200. That's it. The fact that the response was produced proves liveness.
- **Response (200 OK):**
  ```
  Content-Type: text/plain
  ok
  ```
- **Cache headers:** `Cache-Control: no-store` so monitors get a fresh result every time.
- **Use case:** monitor's primary "is the server up?" check. Suitable for poll intervals as fast as every 5 s with negligible server cost.

**`GET /readyz` — readiness:**

- **Purpose:** "is the server able to do real work right now?" Checks the dependencies that must be healthy for capture, mount control, etc. to succeed.
- **Response time target:** < 100 ms (one DB ping, one storage stat, one cached AlpacaBridge handshake result — no fresh AlpacaBridge probe per request).
- **Checks performed:**
  | Check | Pass condition | Why it matters |
  |---|---|---|
  | `database` | `SELECT 1` returns within 50 ms | Capture pipeline writes to DB per §28.6; failure = no new frames recorded |
  | `storage` | `/media/openastroara` is mounted + writable (stat + a 1-byte test write to `.araback/.readyz_probe`, cleaned up next probe) | FITS writes per §28.7 fail without writable storage |
  | `alpaca_bridge` | Cached handshake result from §68.1 within last 30 s shows the bridge reachable | Equipment ops fail without a healthy bridge |
  | `pending_restart` | `/var/lib/openastroara/.needs-restart` flag is NOT set (per §34.7) | Server is running on stale binary; user should be aware |
  | `migration_state` | `__EFMigrationsHistory` matches expected current version (per §28.14) | Confirms schema is consistent with running binary |
- **Response (200 OK — all checks pass):**
  ```json
  {
    "status": "ready",
    "version": "0.0.1-ara.5",
    "uptime_s": 14523,
    "checks": {
      "database": "ok",
      "storage": "ok",
      "alpaca_bridge": "ok",
      "pending_restart": "ok",
      "migration_state": "ok"
    }
  }
  ```
- **Response (503 Service Unavailable — any check fails):**
  ```json
  {
    "status": "not_ready",
    "version": "0.0.1-ara.5",
    "uptime_s": 14523,
    "checks": {
      "database": "ok",
      "storage": "ok",
      "alpaca_bridge": {
        "status": "unreachable",
        "detail": "Last successful handshake 412s ago; min version 1.2.0 required"
      },
      "pending_restart": "ok",
      "migration_state": "ok"
    },
    "last_frame_age_s": 41
  }
  ```
  Failing checks include a `detail` string for human-readable troubleshooting. Passing checks collapse to the scalar `"ok"` to keep the response small.
- **HTTP status mapping:** `200` if all checks pass; `503` if any check fails. (`pending_restart` set to non-null reduces severity — see below.)
- **Severity nuance:** `pending_restart` set to true does NOT push readiness to 503 by default — the server is still doing real work, just on a stale binary. Reports `pending_restart: { status: "pending", new_version: "..." }` but `status` stays `"ready"`. Operators wanting strict readiness can interpret the nested status.

**Cache headers:** `Cache-Control: no-store` on both endpoints; `readyz` results are not cached server-side either (each request re-runs the checks against current state).

**Logging:** both endpoints log at Trace level (lower than Debug) to avoid drowning the log file when polled every 5 s. logrotate handles any residual volume per §29.9.

**Implementation surface:**

- ~30 LOC C# for the two handlers in `OpenAstroAra.Server/Endpoints/Health.cs`
- Storage write probe uses the same path as §28.7's atomic-write pipeline but with a single tiny file under `.araback/` so it doesn't pollute the FITS tree
- AlpacaBridge handshake cache is shared with §68.1 — `/readyz` reads the cache; the handshake itself runs on connect + periodically every 30 s

**§14.1 integration test cases (added):**

- `healthz_responds_200_ok_during_normal_operation`
- `healthz_responds_during_database_unavailable` — kill DB connection mid-test; `/healthz` still 200 (it doesn't check DB)
- `readyz_returns_503_when_alpaca_bridge_unreachable`
- `readyz_returns_503_when_storage_unwritable` — chmod 000 storage dir; `/readyz` returns 503 with `storage` failing
- `readyz_returns_200_with_pending_restart_status` — set `.needs-restart` flag; `/readyz` returns 200 but `pending_restart: pending`

**§61 search registry entry** (added in 12h Settings sub-PR — these are operator-facing endpoints surfaced in the in-app help):

- `monitoring.health_endpoints` — keywords: `health check, healthz, readyz, uptime monitor, prometheus, monitoring, uptime kuma, pingdom, status endpoint`

**docs/DEPLOY.md addition** (in §34.6's content list, item 8):

8. Monitoring sidebar — for users running uptime monitors or observatory dashboards:
   - `GET http://<pi>:5555/healthz` — liveness, poll every 30–60 s
   - `GET http://<pi>:5555/readyz` — readiness with check breakdown, poll every 5–10 min
   - Both are unauthenticated per §67 trusted-LAN posture
   - Example Prometheus blackbox config snippet (one-liner)

### 60.7.1 CORS policy (allow any origin for now)

`OpenAstroAra.Server` applies the most permissive CORS policy in the initial release:

```csharp
builder.Services.AddCors(o => o.AddDefaultPolicy(p => p
    .AllowAnyOrigin()
    .AllowAnyMethod()
    .AllowAnyHeader()));
// ...
app.UseCors();
```

This matches §67's trusted-LAN posture (no auth, all endpoints open). Cross-origin requests from any browser tool work freely:
- WILMA desktop client (in-process Flutter, same-origin — works trivially)
- Flutter web debug from `localhost:<dev-port>` during development
- Swagger UI rendered by Scalar (§49) — works from any origin including Mac dev machines hitting a Pi
- External monitoring dashboards (Grafana, Uptime Kuma) calling `/healthz` + `/readyz` (§60.8) from their own UI origins
- curl / Postman / direct REST clients (no preflight needed; no CORS impact)

**Why not tighter:**

CORS protects against browser-mediated CSRF when a malicious site can trick the browser into making authenticated requests to a target with the user's credentials. ARA has no auth (§67) — there are no credentials to steal and no CSRF surface to protect. Tightening CORS in this environment just makes legitimate cross-origin tooling harder without adding any real security.

**future remote-access mode (§67.4):**

When auth + TLS enter via the future remote-access interface, CORS tightens on that interface only:
- Remote interface: `AllowedOrigins` list configured by user (typically the URLs of dashboards / management consoles they trust)
- LAN interface: keeps `AllowAnyOrigin` (trusted LAN posture unchanged)

The split mirrors the auth split — same physical server binary, different policies per network interface.

**Implementation note (AOT-friendly):**

ASP.NET Core's `AddCors` middleware is fully AOT-compatible per §71. No reflection involved.

### 60.8.1 API versioning policy (v1 forever-additive; v2 only for breaking changes)

`/api/v1/` is the current API surface and stays additive-only forever. Breaking changes ship under `/api/v2/`; both versions coexist in the same binary for at least one release cycle (~1 year) after v2 GA, with explicit deprecation headers + CHANGELOG-documented sunset dates ≥ 6 months out.

**Additive changes (stay in v1):**

- New endpoints (`POST /api/v1/sequences/new-feature`)
- New optional fields in response bodies (clients that don't know about the field ignore it)
- New optional query parameters with safe defaults
- New optional request body fields with server-side defaults
- New WebSocket event types (clients that don't recognize them ignore per §60.9)
- New severity levels in existing fields where the field is documented as extensible
- New enum values in response fields documented as extensible

**Breaking changes (require v2):**

- Removing an endpoint entirely
- Removing a field from a response body
- Changing a field's type (e.g., `int` → `string`, scalar → array)
- Changing a field's semantics (e.g., a "duration" field switches from seconds → milliseconds)
- Making an optional field required in requests
- Renaming an endpoint (also `v1/old` 308-redirects to `v1/old-renamed` only if the change is truly cosmetic — otherwise it's v2)
- Changing authentication requirements on an endpoint (remote-access mode only; there is no auth today per §67)
- Restructuring nested objects (e.g., flattening or deepening)
- Changing pagination behavior (cursor format, page-size meaning)
- Changing error code semantics for existing endpoints

**Coexistence model:**

When v2 ships, the server's route table maps both:

```
GET /api/v1/profiles/{id}  → ProfilesV1Endpoint.Get(id)     // legacy shape preserved
GET /api/v2/profiles/{id}  → ProfilesV2Endpoint.Get(id)     // new shape
```

Both endpoints back onto the same underlying service layer; the version difference is purely the DTO + serialization boundary. Adapters translate the underlying domain model to the appropriate version shape — no duplicated business logic.

OpenAPI spec (§71.3) generates `openapi.yaml` covering both — clients can choose which version to bind against (Dart client generation can produce v1 or v2 stubs).

**Deprecation lifecycle:**

When a v1 endpoint is targeted for removal:

1. **GA + 0 months:** v2 ships; both endpoints respond identically (modulo the breaking change). CHANGELOG.md announces the deprecation; documents the v2 migration path.
2. **GA + 1 month:** v1 endpoint responses include HTTP headers:
   ```
   Deprecation: true
   Sunset: 2027-05-23T00:00:00Z
   Link: <https://openastro.net/docs/migrating-from-v1>; rel="deprecation"
   ```
3. **GA + 3 months:** server emits `api.deprecation_used` WS event (severity: info) every time a deprecated v1 endpoint is called, including endpoint path + client User-Agent. Logged for the maintainer to know whether anyone still uses it.
4. **GA + 6 months minimum:** v1 endpoint removal candidate. Final go/no-go based on telemetry from step 3 — if active users remain, slip the sunset date + announce.
5. **Removal:** v1 endpoint returns `410 Gone` with `application/problem+json` body referencing the v2 endpoint. Removed from server route table at the next major server release.

**API minimum-supported-version (MSV):**

Client + server negotiate compatible API versions via `/api/v1/server/state`'s `api_versions` field (added in this section). Server reports:

```json
{
  "api_versions": {
    "supported": ["v1"],
    "deprecated": [],
    "removed": [],
    "recommended": "v1"
  }
}
```

When v2 ships:

```json
{
  "api_versions": {
    "supported": ["v1", "v2"],
    "deprecated": ["v1"],
    "removed": [],
    "recommended": "v2"
  }
}
```

WILMA picks `recommended` unless the user-installed WILMA version doesn't support it (then falls back to highest mutually-supported). Surfaces "Your WILMA is using an older API version" notification (severity: info) per §46 when on a deprecated version, with [Update WILMA] action.

**Cross-references:**

- §33.7 — CHANGELOG.md is the canonical announcement surface for deprecation timelines
- §49 — Swagger UI shows both v1 + v2 specs side-by-side once v2 ships
- §60.9 — WebSocket protocol versioning is independent (X-Ara-WS-Version header)
- §71.3 — OpenAPI spec generated for both versions from endpoint metadata
- the `P1`–`P5` issue backlog — add a "first v2 API surface" entry when known breaking changes accumulate

### 60.9 WebSocket wire protocol

§60.1–§60.8 govern the REST surface. WebSocket has its own conventions, pinned here so client + server stay consistent.

**Endpoint:** `ws://<host>:5555/api/v1/ws` (no auth in the initial release per §67; future remote-access mode adds `wss://` + token via `Authorization` header on the upgrade request).

**Version negotiation:** the upgrade request includes header `X-Ara-WS-Version: 1`. Server responds:
- `101 Switching Protocols` on success
- `426 Upgrade Required` if the version is unsupported (with a `Sec-WebSocket-Version` body listing supported versions)
- `400 Bad Request` if the header is malformed

URL versioning (`/api/v1/ws`) and the header are belt-and-suspenders — different deprecation models. URL version changes for breaking event-shape changes; header version changes for breaking framing/heartbeat/compression conventions. Both rarely change.

**Frame size:** 1 MB max. Higher than the REST 64 KB cap (§60.3) because WS events can include batched notification groups + WS-resume replay bursts. Single events stay small (typical JSON event: 200 bytes – 4 KB; only stress cases approach the cap).

**Compression:** `permessage-deflate` extension enabled by default. Saves ~70% on JSON-heavy event traffic (which is most of it); negligible cost on already-compressed binary payloads (rare in WS — previews go over HTTP per §65). Clients can disable via the standard `Sec-WebSocket-Extensions: ` header omission; server falls back to uncompressed transparently.

**Heartbeat:** server sends a WS ping every 30 s. Client must respond with pong within 60 s of the ping. If 2 consecutive pings go unanswered, server closes the connection with code 1011 (`server_initiated_disconnect_unresponsive_client`). Client should likewise close + trigger §32 reconnect modal if it sees no server activity (ping OR event) for 90 s.

**Resume protocol:** after connect-upgrade succeeds, the client may send its FIRST message as a JSON resume request:

```json
{ "resume_token": "opaque-string-from-prior-ws_resume_token" }
```

Server responds with one of:
- `{ "resumed": true, "missed_events": <count>, "last_event_id": "<id>" }` then immediately replays the missed events as normal events
- `{ "resumed": false, "code": "resume_token_expired", "reason": "..." }` then continues as a fresh subscription (no replay)
- `{ "resumed": false, "code": "resume_token_invalid" }` if token is unparseable; client should clear and reconnect fresh

If the client's first message is anything OTHER than a resume request (e.g., immediately starts sending its own commands), server treats the connection as fresh (no replay). Resume is opt-in by sending the request as message #1.

Resume tokens are issued by REST (`GET /api/v1/server/state` per §60.4) and have a 1-hour validity window. After that window, `resume_token_expired` and the client falls back to a fresh `/api/v1/server/state` rehydrate.

**Event envelope:** every server-sent message follows:

```json
{
  "type": "frame.complete",
  "ts": "2026-05-23T19:14:33.123Z",
  "id": "evt-7f3a9b",
  "payload": { /* event-specific */ }
}
```

`id` is a monotonically increasing opaque ID per server boot; used internally for resume bookkeeping (the server tracks last-acked-by-each-client). Clients echo no IDs; resume tokens encode the bookmark server-side.

**Close codes:**

| Code | Direction | Meaning |
|---|---|---|
| 1000 | both | Normal closure (client logout, server shutdown) |
| 1001 | both | Going away (network change, app backgrounded) |
| 1011 | server → client | Server-side error (unrecoverable; client should reconnect after backoff) |
| 1012 | server → client | Service restart imminent (pairs with `server.restart_imminent` event from §34.7); client should reconnect after the configured delay |
| 4000 | reserved | (placeholder, unused in the initial release) |
| 4001 | server → client | (future remote-access mode only) Auth required / token invalid (§67.4) |
| 4002 | server → client | Resume token expired (client clears + reconnects with REST snapshot) |
| 4003 | server → client | WS protocol version mismatch (client must downgrade or upgrade) |
| 4004 | server → client | Single-client policy: another WILMA took over (§27) |

Codes 4000-4099 reserved for ARA-specific close reasons; 4100+ available for future additions (per-channel close, per-subscription close, etc.).

**Backpressure** (per §60.6 + §66.4): if a client's WS send buffer exceeds 256 messages (per-client bound from §66.2), server closes the connection with code 1011 + reason `client_too_slow`. Client reconnect uses the resume protocol to catch up.

**§14.1 server integration test cases (added):**

- `ws_upgrade_with_version_1_accepted`
- `ws_upgrade_with_version_2_returns_426`
- `ws_heartbeat_pings_every_30s_under_load`
- `ws_unresponsive_client_closes_with_1011_after_60s`
- `ws_resume_with_valid_token_replays_missed_events`
- `ws_resume_with_expired_token_returns_4002_close`
- `ws_oversize_frame_above_1MB_rejects_with_1009`
- `ws_compression_negotiation_works_with_permessage_deflate`

**§14.2 widget test cases (added):**

- `wilma_reconnects_after_ws_close_1012_with_configured_delay`
- `wilma_falls_back_to_rest_snapshot_after_resume_token_expired`
- `wilma_handles_4004_single_client_takeover_by_showing_session_transferred_modal`

**§61 search registry entries:**

- `monitoring.ws_protocol` — keywords: `websocket version, ws protocol, ws debugging, ws heartbeat, ws resume`

**Cross-references:**

- §32 — reconnect modal triggered by close codes 1001 / 1011 / 1012 / 1009
- §34.7 — code 1012 pairs with `server.restart_imminent` event
- §60.4 — `ws_resume_token` issued by `/api/v1/server/state`
- §66.4 — backpressure → code 1011 reason `client_too_slow`
- §67 — no auth in the initial release; 4001 reserved for future remote-access mode
- §27 — code 4004 single-client takeover

### 60.10 WebSocket event catalog — consolidated reference

Events are introduced across many sections (§28, §30.7, §32, §33.7, §34.7, §38, §39, §42, §44, §45, §46, §51, §57, §58, §61, §63, §64, §65, §66, §70, ...). This table consolidates them so client + server stay in sync; community contributors have a single reference; OpenAPI/AsyncAPI generation reads from one place.

**Code-side source of truth:** `OpenAstroAra.Server/Contracts/WsEvents/WsEventCatalog.cs` holds `public static readonly IReadOnlyDictionary<string, EventDef> All` mapping event type → `EventDef(string type, Type payloadType, string sourceSection, EventSeverity severity, string sinceVersion)`. The DI container registers this catalog (per §8.1); the WS broadcaster validates outgoing event types against it (unknown type → exception + log + drop, no silent transmission).

**Pre-PR gate (§14.4)** scans the codebase for `broadcaster.SendAsync(...)` / `_wsChannel.Writer.WriteAsync(...)` calls + extracts the event-type string + checks it's in the catalog. Fails the build if any WS-emit call references an event-type not registered. Same enforcement style as §61 settings-registry gate.

**OpenAPI/AsyncAPI generation** reads from `WsEventCatalog`: the `openapi.yaml` (per §71.3) gets `x-asyncapi` extension fields referencing each event type's payload schema; a separate `asyncapi.yaml` (also build-time-generated) provides the full AsyncAPI 3.0 spec for clients that consume it natively (Dart client generation per §14 uses both).

#### 60.10.1 Event severity convention

Each event has a `severity` field used by WILMA to route + style + persist:

| Severity | UX treatment | Persisted? |
|---|---|---|
| `debug` | Hidden by default; visible in dev mode | Yes (rotates with logs) |
| `info` | Feed entry only; no toast | Yes (30 d per §46) |
| `warning` | Feed + transient toast | Yes (30 d) |
| `critical` | Feed + sticky toast + chime | Yes (30 d) |
| `urgent` | Feed + modal + alarm per §35.5 | Yes (30 d) |

Severity is intrinsic to the event type (e.g., `capture.backpressure` is always `warning`); WILMA cannot override.

#### 60.10.2 Event categories + naming convention

Hierarchical dot-notation: `<domain>.<entity>.<action>`. Domains group functionality; entities are nouns; actions are past-tense verbs (state changes) or present-progressive (in-flight). Example: `equipment.camera.connected`, `capture.frame.started`, `mount.slewing`.

Domain reservations (so AI doesn't invent overlapping namespaces):

| Domain | Used by | Example |
|---|---|---|
| `capture` | Image capture pipeline + queue | `capture.started`, `capture.backpressure` |
| `frame` | Per-frame events | `frame.complete`, `frame.preview.ready` |
| `sequence` | Sequencer runtime | `sequence.started`, `sequence.instruction_complete` |
| `equipment.{type}` | Per-equipment-type | `equipment.camera.connected` |
| `mount`, `focuser`, `filterwheel`, etc. | Per-equipment-type detail events | `mount.slewing`, `focuser.moving` |
| `guider` | PHD2 wrapper | `guider.guiding`, `guider.dither_settled` |
| `polar_align` | §45 PA loop | `polar_align.frame_complete` |
| `meridian_flip` | §58 flip orchestration | `meridian_flip.starting` |
| `calibration` | §39 calibration + dark library | `calibration.flats_generated` |
| `mosaic` | §47 mosaic | `mosaic.panel_complete` |
| `session` | §40 session events | `session.started`, `session.restretch.progress` |
| `notification` | §46 in-app feed | `notification.posted` |
| `diagnostics` | §51 diagnostics | `diagnostics.health_changed` |
| `safety` | §35 safety triggers | `safety.policy_triggered` |
| `storage` | §29 storage events | `storage.usb_unplugged`, `storage.log_pressure` |
| `backup` | §43/§44 backup | `backup.stream.frame_available` |
| `data_manager` | §36.2 downloads | `data_manager.download.progress` |
| `server` | Lifecycle events | `server.pending_restart`, `server.migrating_database` |
| `worker` | §66 worker pool events | `worker.repeated_failure` |
| `live_view` | §64 live view | `live_view.frame_ready` |
| `bugreport` | §54 bug report | `bugreport.prepared` |
| `share` | §70 share | `share.export_complete` |
| `api` | API-level meta-events | `api.deprecation_used` |

#### 60.10.3 Catalog table (initial baseline)

Catalog is implementation source-of-truth in code; table here is the human-readable reference. Severity column key: D=debug, I=info, W=warning, C=critical, U=urgent.

| Event type | Payload type | §Source | Sev | API |
|---|---|---|---|---|
| **Capture pipeline** | | | | |
| `capture.started` | `CaptureStartedPayload` | §28 | I | v1 |
| `capture.progress` | `CaptureProgressPayload` | §28 | D | v1 |
| `capture.complete` | `CaptureCompletePayload` | §28 | I | v1 |
| `capture.aborted` | `CaptureAbortedPayload` | §28 | W | v1 |
| `capture.backpressure` | `BackpressurePayload` | §66 | W | v1 |
| **Frames + previews** | | | | |
| `frame.complete` | `FrameCompletePayload` | §28, §40 | I | v1 |
| `frame.recovered_orphan` | `FrameRecoveredPayload` | §28.8 | I | v1 |
| `frame.preview.ready` | `FramePreviewReadyPayload` | §65 | I | v1 |
| `frame.preview.variant.ready` | `FramePreviewVariantPayload` | §65 | I | v1 |
| `frame.preview.variant.evicted` | `FramePreviewVariantPayload` | §65 | D | v1 |
| `frame.quality_scored` | `FrameQualityPayload` | §50.10 | I | v1 |
| `frame.quality_drift_detected` | `FrameQualityDriftPayload` | §51 | W | v1 |
| `frame.filename_truncated` | `FilenameTruncatedPayload` | §38.6.1 | W | v1 |
| **Sequence runtime** | | | | |
| `sequence.created` | `SequenceCreatedPayload` | §38 | I | v1 |
| `sequence.updated` | `SequenceUpdatedPayload` | §38 | I | v1 |
| `sequence.deleted` | `SequenceDeletedPayload` | §38 | I | v1 |
| `sequence.started` | `SequenceStartedPayload` | §38 | I | v1 |
| `sequence.paused` | `SequencePausedPayload` | §28.12 | I | v1 |
| `sequence.resumed` | `SequenceResumedPayload` | §28.12 | I | v1 |
| `sequence.aborted` | `SequenceAbortedPayload` | §38 | W | v1 |
| `sequence.stopped` | `SequenceStoppedPayload` | §38 | I | v1 |
| `sequence.complete` | `SequenceCompletePayload` | §38 | I | v1 |
| `sequence.instruction_started` | `InstructionEventPayload` | §38 | D | v1 |
| `sequence.instruction_complete` | `InstructionEventPayload` | §38 | D | v1 |
| `sequence.instruction_failed` | `InstructionEventPayload` | §38 | W | v1 |
| `sequence.progress` | `SequenceProgressPayload` | §38 | D | v1 |
| `sequence.imported` | `SequenceImportedPayload` | §38.4 | I | v1 |
| `sequence.import_warning` | `SequenceImportWarningPayload` | §38.4 | W | v1 |
| `sequence.auto_flats_prompt` | `AutoFlatsPromptPayload` | §48 | I | v1 |
| `sequence.auto_flats_decided` | `AutoFlatsDecisionPayload` | §48 | I | v1 |
| **Equipment lifecycle (per-type repeats: camera/telescope/focuser/filterwheel/rotator/dome/switch/observingconditions/safetymonitor/flatdevice/guider)** | | | | |
| `equipment.{type}.connected` | `EquipmentConnectedPayload` | §6, §42 | I | v1 |
| `equipment.{type}.disconnected` | `EquipmentDisconnectedPayload` | §6, §42 | W | v1 |
| `equipment.{type}.state` | `Equipment{Type}StatePayload` | §6 | D | v1 |
| `equipment.{type}.error` | `EquipmentErrorPayload` | §42 | W | v1 |
| `equipment.{type}.reconnected` | `EquipmentReconnectedPayload` | §42 | I | v1 |
| `equipment.signature_changed` | `EquipmentSignaturePayload` | §30.7 | W | v1 |
| ~~`equipment.alpaca_bridge_outdated_warn`~~ | ~~`AlpacaBridgeVersionPayload`~~ | §68.1 | W | REMOVED with the §68.1 version gate (2026-06-21) |
| **Equipment detail events** | | | | |
| `mount.slewing` | `MountSlewPayload` | §57 | I | v1 |
| `mount.slew_complete` | `MountSlewPayload` | §57 | I | v1 |
| `mount.slew_aborted` | `MountSlewAbortedPayload` | §57 | W | v1 |
| `mount.parked` | `MountParkPayload` | §57 | I | v1 |
| `mount.unparked` | `MountParkPayload` | §57 | I | v1 |
| `focuser.moving` | `FocuserMovePayload` | §59 | D | v1 |
| `focuser.settled` | `FocuserMovePayload` | §59 | D | v1 |
| `focuser.backlash_compensating` | `FocuserBacklashPayload` | §59 | D | v1 |
| `filterwheel.rotating` | `FilterWheelChangePayload` | §6 | D | v1 |
| `filterwheel.settled` | `FilterWheelChangePayload` | §6 | D | v1 |
| `rotator.moving` | `RotatorMovePayload` | §47 | D | v1 |
| `rotator.settled` | `RotatorMovePayload` | §47 | D | v1 |
| `dome.slewing` | `DomeSlewPayload` | §6 | D | v1 |
| `dome.settled` | `DomeSlewPayload` | §6 | D | v1 |
| `switch.value_changed` | `SwitchValueChangedPayload` | §6 | D | v1 |
| `switch.value_mismatch` | `SwitchValueMismatchPayload` | §42.4 | W | v1 |
| `flatpanel.cover_moving` | `FlatPanelCoverPayload` | §48 | D | v1 |
| `flatpanel.cover_settled` | `FlatPanelCoverPayload` | §48 | D | v1 |
| `flatpanel.light_changed` | `FlatPanelLightPayload` | §48 | D | v1 |
| `observingconditions.reading` | `ObservingConditionsPayload` | §6 | D | v1 |
| `observingconditions.unsafe` | `ObservingConditionsUnsafePayload` | §35 | C | v1 |
| `safetymonitor.safe` | `SafetyMonitorPayload` | §35 | I | v1 |
| `safetymonitor.unsafe` | `SafetyMonitorPayload` | §35 | C | v1 |
| **Guider (PHD2 wrapper)** | | | | |
| `guider.calibrating` | `GuiderCalibratingPayload` | §63 | I | v1 |
| `guider.calibrated` | `GuiderCalibratedPayload` | §63 | I | v1 |
| `guider.guiding` | `GuiderGuidingPayload` | §63 | I | v1 |
| `guider.paused` | `GuiderPausedPayload` | §63 | I | v1 |
| `guider.star_lost` | `GuiderStarLostPayload` | §63 | W | v1 |
| `guider.settled` | `GuiderSettledPayload` | §63 | D | v1 |
| `guider.dither_started` | `GuiderDitherPayload` | §62 | D | v1 |
| `guider.dither_settled` | `GuiderDitherPayload` | §62 | D | v1 |
| `guider.recovered` | `GuiderRecoveredPayload` | §63 | I | v1 |
| `guider.crashed` | `GuiderCrashedPayload` | §63 | C | v1 |
| `guider.restart` | `GuiderRestartPayload` | §63 | W | v1 |
| **Polar alignment** | | | | |
| `polar_align.started` | `PolarAlignStartedPayload` | §45 | I | v1 |
| `polar_align.frame_complete` | `PolarAlignFramePayload` | §45 | D | v1 |
| `polar_align.paused` | `PolarAlignPausedPayload` | §45 | I | v1 |
| `polar_align.stopped` | `PolarAlignStoppedPayload` | §45 | I | v1 |
| `polar_align.solved` | `PolarAlignSolvedPayload` | §45 | I | v1 |
| `polar_align.unsolved` | `PolarAlignUnsolvedPayload` | §45 | W | v1 |
| **Meridian flip** | | | | |
| `meridian_flip.imminent` | `MeridianFlipImminentPayload` | §58 | I | v1 |
| `meridian_flip.preflight_failed` | `MeridianFlipPreflightPayload` | §58 | W | v1 |
| `meridian_flip.starting` | `MeridianFlipStartingPayload` | §58 | I | v1 |
| `meridian_flip.watchdog_aborted` | `MeridianFlipWatchdogPayload` | §58 | C | v1 |
| `meridian_flip.postflip_solve_failed` | `MeridianFlipSolvePayload` | §58 | W | v1 |
| `meridian_flip.complete` | `MeridianFlipCompletePayload` | §58 | I | v1 |
| `meridian_flip.failed` | `MeridianFlipFailedPayload` | §58 | C | v1 |
| **Calibration + dark library** | | | | |
| `calibration.flats_generated` | `CalibrationFlatsGeneratedPayload` | §39 | I | v1 |
| **Mosaic** | | | | |
| `mosaic.created` | `MosaicCreatedPayload` | §47 | I | v1 |
| `mosaic.panel_complete` | `MosaicPanelPayload` | §47 | I | v1 |
| `mosaic.complete` | `MosaicCompletePayload` | §47 | I | v1 |
| **Sessions + restretch** | | | | |
| `session.started` | `SessionStartedPayload` | §40 | I | v1 |
| `session.ended` | `SessionEndedPayload` | §40 | I | v1 |
| `session.restretch.progress` | `RestretchProgressPayload` | §65 | D | v1 |
| `session.restretch.complete` | `RestretchCompletePayload` | §65 | I | v1 |
| `session.restretch.failed` | `RestretchFailedPayload` | §65 | W | v1 |
| **Notifications + alarms** | | | | |
| `notification.posted` | `NotificationPayload` | §46 | varies | v1 |
| `notification.dismissed` | `NotificationDismissedPayload` | §46 | D | v1 |
| `notification.cleared` | `NotificationClearedPayload` | §46 | D | v1 |
| `notification.alarm.started` | `AlarmStartedPayload` | §35.5 | U | v1 |
| `notification.alarm.stopped` | `AlarmStoppedPayload` | §35.5 | I | v1 |
| **Safety triggers** | | | | |
| `safety.policy_triggered` | `SafetyPolicyPayload` | §35 | C | v1 |
| `safety.emergency_stop` | `EmergencyStopPayload` | §35.3 | U | v1 |
| **Diagnostics** | | | | |
| `diagnostics.health_changed` | `DiagnosticsHealthPayload` | §51 | varies | v1 |
| `diagnostics.issue_detected` | `DiagnosticsIssuePayload` | §51 | W | v1 |
| `diagnostics.auto_action_taken` | `DiagnosticsActionPayload` | §51 | I | v1 |
| `diagnostics.auto_action_skipped` | `DiagnosticsActionPayload` | §51 | D | v1 |
| `diagnostics.cleared` | `DiagnosticsClearedPayload` | §51 | I | v1 |
| **Storage** | | | | |
| `storage.usb_unplugged` | `StorageUsbPayload` | §29.1.2 | C | v1 |
| `storage.log_pressure` | `StorageLogPressurePayload` | §29.9 | varies | v1 |
| ~~`storage.unavailable`~~ | ~~`StorageUnavailablePayload`~~ | §28.8 | C | REMOVED: storage-less startup queues no notification; the §29 store-ejected refusal is the signal (#1208, 2026-10-05) |
| `storage.full_warning` | `StorageFullPayload` | §29 | W | v1 |
| **Backup + data manager** | | | | |
| `backup.zip_created` | `BackupZipPayload` | §43 | I | v1 |
| `backup.restore_progress` | `BackupRestorePayload` | §43 | D | v1 |
| `backup.restore_complete` | `BackupRestorePayload` | §43 | I | v1 |
| `backup.stream.frame_available` | `BackupStreamPayload` | §44 | D | v1 |
| `backup.stream.frame_claimed` | `BackupStreamPayload` | §44 | D | v1 |
| `backup.stream.backpressure` | `BackupStreamPayload` | §44 | W | v1 |
| `data_manager.download.progress` | `DataDownloadPayload` | §36.2 | D | v1 |
| `data_manager.download.complete` | `DataDownloadPayload` | §36.2 | I | v1 |
| `data_manager.download.failed` | `DataDownloadPayload` | §36.2 | W | v1 |
| **Server lifecycle** | | | | |
| `server.pending_restart` | `PendingRestartPayload` | §34.7 | I | v1 |
| `server.restart_imminent` | `RestartImminentPayload` | §34.7 | C | v1 |
| `server.migrating_database` | `MigrationProgressPayload` | §28.14 | I | v1 |
| `server.migration_complete` | `MigrationCompletePayload` | §28.14 | I | v1 |
| `server.migration_failed` | `MigrationFailedPayload` | §28.14 | C | v1 |
| **Workers + meta** | | | | |
| `worker.repeated_failure` | `WorkerFailurePayload` | §73.4 | W | v1 |
| `api.deprecation_used` | `ApiDeprecationPayload` | §60.8.1 | I | v1 |
| **Live View** | | | | |
| `live_view.started` | `LiveViewStatePayload` | §64 | I | v1 |
| `live_view.frame_ready` | `LiveViewFramePayload` | §64 | D | v1 |
| `live_view.stopped` | `LiveViewStatePayload` | §64 | I | v1 |
| `live_view.aborted` | `LiveViewAbortedPayload` | §64 | W | v1 |
| **Bug report + share** | | | | |
| `bugreport.prepared` | `BugReportPreparedPayload` | §54 | I | v1 |
| `bugreport.sharing_mode_set` | `BugReportModePayload` | §54 | D | v1 |

#### 60.10.4 §14 test cases

- `ws_emit_with_uncatalogued_event_type_throws_during_test_run`
- `every_section_referenced_event_type_present_in_catalog` — scans the playbook + WsEventCatalog.cs + asserts every event type referenced in either is registered
- `severity_field_matches_table_in_60.10.3`
- `asyncapi_yaml_regen_matches_committed_version` — same diff-gate pattern as OpenAPI per §71.3

#### 60.10.5 §61 search registry entries

- `monitoring.ws_event_catalog` — keywords: `websocket events, event list, event catalog, ws message types, event types`

---

## 61. Smart settings search

Addresses NINA's single biggest UX weakness: settings are scattered across a deep tree and users cannot find them. ARA commits to making every setting **discoverable in under 10 seconds without prior knowledge of where it lives** (per §0.5 design principle 3).

### 61.1 Two search locations

| Location | Trigger | Persistent? |
|---|---|---|
| **WILMA top bar** (right side, magnifying-glass icon) | Click icon, or keyboard shortcut `⌘K` (macOS) / `Ctrl+K` (Win/Linux) | Always one keystroke away from any screen |
| **Top of the Settings/Options tab** (default focus when entering Settings) | Auto-focused on tab open | Lives within Settings only |

Both surface the same search behavior. Companion Mode (§41, Simple Mode on a phone) has no top-bar location; the phone uses Simple Mode's own search and Simple Settings.

### 61.2 Results dropdown

User types `dither` → live-filtered results dropdown:

```
┌──────────────────────────────────────────────────────┐
│  🔍  dither                                           │
│  ──────────────────────────────────────────────────  │
│  Dither pixels                                        │
│  Settings → Guider → PHD2                             │
│  Currently: 5 px              [edit inline ▼]         │
│                                                       │
│  Dither settle threshold                              │
│  Settings → Guider → PHD2                             │
│  Currently: 1.5 px for 10 s   [edit inline ▼]         │
│                                                       │
│  Dither timeout action                                │
│  Settings → Safety → Faults                           │
│  Currently: Continue (warn)   [edit inline ▼]         │
│                                                       │
│  Auto-flat dither cadence                             │
│  Settings → Calibration                               │
│  (related — matches "dither")                         │
│                                                       │
│  ─────                                                │
│  Or jump to: Settings → Guider                        │
└──────────────────────────────────────────────────────┘
```

Three actions per result:

1. **Inline edit** — for booleans, sliders, dropdowns, short text fields, integer/range. Toggle or adjust without leaving the dropdown. Saves immediately on commit (debounced 500 ms for sliders).
2. **Jump to setting** — navigates to the parent panel with the setting highlighted (yellow border, 2-second fade-out).
3. **Show description** — hover/tap reveals the full description plus "users searching for X also adjust Y" cross-links.

### 61.3 Settings registry — the implementation foundation

Every setting in WILMA is registered with structured metadata. The registry is a Dart compile-time constant catalog at `client/openastroara_client/lib/settings/registry.dart`.

```dart
Setting(
  id: 'eq.guider.dither_main_px',
  label: 'Dither (main-camera pixels)',
  description:
    'How many main-camera pixels to dither between exposures; the '
    'daemon converts them to guide pixels. Larger values randomize '
    'hot-pixel positions more aggressively; smaller values settle faster.',
  keywords: ['dither', 'guide', 'guider', 'phd2', 'randomize', 'hot pixel'],
  path: ['Settings', 'Guider', 'PHD2'],
  type: SettingType.doubleRange(min: 0, max: 100, step: 0.5),
  defaultValue: 5,
  profilePath: 'phd2.dither_main_px',           // dotted path in profile JSON
  relatedSettings: [
    'guider.dither_settle_threshold',
    'guider.dither_timeout_action',
  ],
)
```

Serves three purposes:
1. **Search index** — fuzzy-matched against `label` + `description` + `keywords`
2. **Inline edit rendering** — `type` tells WILMA which control to draw
3. **Cross-linking** — `relatedSettings` powers "users searching for X also adjust Y" hints in §61.2

### 61.4 PR review rule

A setting that isn't registered in `registry.dart` doesn't merge. Mechanically enforced — not relying on reviewer vigilance.

Four-layer enforcement spec lives in [`design/COMMIT-PR-RULES.md` → "Settings-registry gate"](COMMIT-PR-RULES.md):

1. Local pre-commit hook (`check-settings-registry.mjs --staged`) — blocks the commit
2. CI check on every code PR — blocks merge (docs-only PRs skip it per #1020; they cannot touch `registry.dart`)
3. PR template mandatory checkbox — manual confirmation
4. Reviewer focus on `lib/screens/settings/**` and `lib/wizard/**` diffs

The gate activates at **Phase 12 of the port** (when Settings UI begins). Phase 12 sub-PR 12h is the natural home for the registry's initial bulk-population. After 12h, the gate is the steady-state enforcement for all subsequent work and all community contributions.

There is intentionally no opt-out. Discoverability is a first-class requirement per §0.5, and we enforce it mechanically because reviewer vigilance is unreliable over a project lifetime.

### 61.5 Search algorithm — fuzzy + keyword-weighted

- Dart `fuzzy` package (or similar) for typo tolerance ("dithr" finds "dither")
- Keyword matches score higher than label substring matches
- Multi-word queries AND-combine ("guide settle" finds settings with both terms)
- Common synonyms baked in:
  - "scope" → telescope
  - "filter wheel" / "fw" → EFW
  - "AF" → autofocus
  - "PA" → polar alignment
  - "cam" → camera
- Recent searches saved per WILMA device (top of dropdown when search is empty)
- Empty search shows: recent searches + "Common settings" curated list (top 8 most-edited settings across all users — could be a hand-curated list or telemetry-derived; hand-curated since no telemetry)

### 61.6 Coverage scope

The registry covers, at minimum:

- All profile settings (~80-100 entries when fully built out)
- All app-level preferences (theme, language, units, etc., ~20 entries)
- All safety policy fields (§35)
- All notification preferences (§46.6)
- All survey-manager controls (§36.2)
- All calibration settings (§48.7)
- All meridian flip + mount safety settings (§57 + §58)
- Storage / backup / network settings
- Display / accessibility settings (§53)

Roughly **200-250 searchable entries** total across the whole app. Real but bounded.

### 61.7 Inline edit — types and rendering

| `SettingType` | Inline control |
|---|---|
| `bool` | Toggle switch |
| `intRange(min, max)` | Slider with numeric input |
| `doubleRange(min, max, step)` | Slider with numeric input |
| `enum(values)` | Dropdown |
| `string` | Single-line text input |
| `duration` | Number + unit dropdown (s/min/hr) |
| `color` | Color swatch picker |
| `keyboardShortcut` | Capture-key input |
| `path` | File picker dialog (jump-only; not inline) |
| `complex` | Jump-only (e.g., horizon profile editor, polygons editor) |

For `jump-only` types, the inline-edit affordance is replaced by the [Jump to setting] button only.

### 61.8 No server endpoint required

The registry is purely client-side Dart code. WILMA already fetches setting *values* via existing endpoints (`GET /api/v1/profiles/{id}` for profile settings; WILMA-local preferences via `flutter_secure_storage` / `shared_preferences`). The search adds no new server endpoints.

This keeps the feature lightweight and means the search works even when the server is briefly disconnected (last-known values served from cache).

### 61.9 Mobile companion behavior

On a phone (§41, Companion Mode), the search is Simple Mode's own: sky objects, Simple Settings rows, the modes and imaged targets (PRODUCT.md, Simple Mode). It lists no settings that live only in Standard Mode, and never redirects to the desktop or links to Standard Mode. The earlier "[Open on desktop]" row and its `araapp://` deep link (the §41.2 desktop-redirect pattern) are dropped.

### 61.10 Future expansion — general command palette

Same `⌘K` / `Ctrl+K` shortcut, registry expands to include:

- **Actions** — "park mount", "run autofocus on L", "start sequence M42 LRGB"
- **Targets** — "M42" jumps to that target in Image Library or the Planning tab
- **Sessions** — "last week" jumps to recent sessions in the library
- **Help** — "how do I import a NINA sequence" surfaces relevant docs / wizard re-entry
- **Equipment** — "camera temp" jumps to live equipment panel with that reading highlighted

VS Code's `Cmd+Shift+P` pattern applied to astrophotography. Builds on §61's foundation — the registry just gains new entry kinds (`ActionEntry`, `TargetEntry`, `SessionEntry`, etc.) with the same search/dropdown/inline-action UX.

Committed on the `P1`–`P5` issue backlog.

### 61.11 Cross-section updates this enables

- **§25 UI sections** — every settings-bearing section is re-evaluated through the "is this discoverable via search?" lens
- **§37 wizard** — wizard remains the friendly setup flow; search is the friendly *re-find* flow afterwards
- **the `P1`–`P5` issue backlog** — general command palette explicitly listed as a committed expansion

---

## 62. Dither policy

PHD2 handles the actual mount nudging; ARA decides when/how/whether. Three "better than NINA" wins built in: auto-magnitude from pixel scale, auto-disable for short-exposure workflows, diagnostic-aware skip during bad conditions.

### 62.1 What dithering does (60-second context)

Between exposures, the mount nudges framing by a few pixels in random directions. Hot pixels and sensor artifacts then don't land on the same pixels in every frame; when frames stack, those artifacts average out. Without dither, hot pixels persist and you get walking-noise patterns in the integrated image.

The actual nudge happens via PHD2 — ARA sends PHD2 a `dither` JSON-RPC command, PHD2 commands the mount, PHD2 waits for guiding to re-settle, PHD2 reports back. Settle wait is typically 5-15 seconds depending on mount + atmosphere.

### 62.2 Default cadence — auto, based on exposure length

| Exposure length | Default cadence |
|---|---|
| ≥ 60 s (typical DSO) | Every frame |
| < 60 s (e.g., bright-target short subs, comet bursts) | Dither disabled |
| Calibration frames (flats/darks/bias) | Never |

Auto-determined from the sequence's exposure length per instruction. User override available per-instruction in the sequencer + per-profile as a default.

### 62.3 Default magnitude — auto-computed from pixel scale

NINA asks for "dither pixels" (typical answer: 5). The right answer depends on the rig — cameras with small pixels need more pixels to cover the same angular displacement.

```
target_angular_displacement = 5 arcsec    # rule of thumb for hot-pixel mitigation
pixel_scale = (camera_pixel_size_microns × 206.265) / telescope_focal_length_mm
dither_main_px = round(target_angular_displacement / pixel_scale)   # main-camera pixels since #2249 (was dither_pixels)
clamp to [3, 15]
```

Examples:
- ZWO ASI2600MM (3.76 μm) on 540 mm refractor → 1.43"/px → ~3.5 px dither
- ZWO ASI2600MC (3.76 μm) on 2000 mm SCT (C8 + 0.7 reducer) → 0.39"/px → ~13 px dither
- ZWO ASI120MM (3.75 μm) on 1480 mm SCT (C8 native) → 0.52"/px → ~10 px dither

Wizard shows: *"Dither magnitude: auto (~4 px for current rig)"*. Override available via slider in advanced disclosure.

### 62.4 Default direction + pattern

- **RA+Dec random** (default) — most thorough hot-pixel coverage
- **RA-only** — available via advanced disclosure for users on mounts with unreliable Dec axis (rare)
- **Spiral** — alternate pattern; useful for cameras with very localized fixed-pattern noise

### 62.5 Settle parameters

PHD2's settle behavior:

- **Settle pixels:** 1.5 px (PHD2's RMS error must drop below this)
- **Settle time:** 10 seconds (RMS must stay below threshold for this long)
- **Settle timeout:** 60 seconds (give up + continue with warning)

User can tighten/loosen in advanced. Most users never touch these.

### 62.6 Cross-meridian-flip behavior

When the §58 meridian flip's `guider_recal: auto_restore` path runs (PHD2's "Auto Restore Calibration" with reverse-Dec flag), dither direction handling is automatic — PHD2 knows the axes flipped and signs the dither commands correctly. Same path NINA uses.

If `guider_recal: full` (full re-calibration after flip), dither resumes after the new calibration completes. Equally automatic.

### 62.7 No-guider fallback (currently disabled)

If the profile has no guider configured OR PHD2 is connected but unresponsive: dither is disabled with a one-time per-session notification:

> *"Dither requires a guider — your sequence will continue without dithering. Hot pixels may persist in stacked images."*

Direct-mount-pulse dither (without guider) is technically possible but only useful for short-exposure workflows where dither matters less anyway. Deferred — see the `P1`–`P5` issue backlog.

### 62.8 Diagnostic-aware skip (the §59.9 pattern repeated)

Every dither command consults `GET /api/v1/diagnostics/current` before firing. Non-nominal states (`clouds_passing`, `aperture_blocked`, `dew_formation`) skip the dither — no point spending 10-15 s settling when the next exposure is just going to be paused anyway.

When diagnostic state recovers and exposures resume, the next dither cadence cycle picks up normally. Skipped dithers don't accumulate.

NINA dithers regardless of conditions; this is sky-time savings per §0.5 pillar 1.

### 62.9 Profile schema

```json
{
  "dither": {
    "enabled": true,
    "cadence": "auto",                  // "auto" | "every_frame" | "every_n_frames" | "disabled"
    "cadence_n_frames": 1,              // only used when cadence = "every_n_frames"
    "magnitude": "auto",                // "auto" | numeric pixel count
    "magnitude_target_arcsec": 5,       // when auto: target angular displacement
    "direction": "ra_dec_random",       // "ra_dec_random" | "ra_only" | "spiral"
    "settle": {
      "pixels": 1.5,
      "time_seconds": 10,
      "timeout_seconds": 60
    },
    "diagnostic_skip_when_unstable": true,
    "skip_for_short_exposures_threshold_sec": 60
  }
}
```

**Four user-visible settings** (enabled / cadence / magnitude / direction). Settle + diagnostic-skip + threshold are in the advanced disclosure.

### 62.10 Per-target-type overrides

Sequence instructions can override the profile defaults:

- DSO target (default): inherit profile (`every_frame`, auto-magnitude, RA+Dec)
- Short-exposure DSO bursts or comet cadence templates that opt out: `enabled: false`
- Calibration frames (always): `enabled: false`

A user with a DSO sequence followed by a quick lunar capture doesn't have to manually toggle dither off — the lunar instruction's template handles it.

### 62.11 Wizard exposure — minimal

Wizard's PHD2 / guider screen (§37.3 screen 10) updated to:

```
Dithering between exposures:

  Mode:           [▼ Auto (recommended)         ]
                     Auto (recommended)
                     Every frame
                     Every 3 frames
                     Every 5 frames
                     Disabled

  Magnitude:      [▼ Auto — ~4 px for your rig  ]

  Dithering nudges the mount slightly between exposures so hot
  pixels don't persist in stacked images. Auto mode picks the
  right cadence and magnitude based on your camera and scope.

  [< Back]    [Skip — use defaults]    [Next >]
```

Two questions. Both default to "auto." Most users tap [Next].

### 62.12 Failure handling

| Failure | Action |
|---|---|
| PHD2 settle timeout exceeded | Log warning, continue with next exposure (don't abort — slight star elongation in next frame is recoverable in processing) |
| PHD2 unresponsive to dither command | Per §42.2 retry, fall through to "no guider" path if persistent |
| Three consecutive dither timeouts in a session | Notify *"Guiding is unstable — dithering is repeatedly timing out. Check mount balance, cable drag, or wind."* + temporarily reduce cadence to every 3 frames automatically |

The "auto-reduce cadence on persistent failure" is an ARA-native graceful-degradation pattern.

### 62.13 API endpoints + WebSocket events

| Method | Path | Purpose |
|---|---|---|
| `POST` | `/api/v1/dither/trigger` | Manual dither (e.g., user observed walking noise); body: optional magnitude override |
| `GET` | `/api/v1/dither/state` | Current dither state (idle / dithering / settling); last dither timestamp + magnitude |

WebSocket events:

```json
{ "type": "dither.started",       "payload": { "magnitude_pixels": 4, "direction": "ra_dec_random" } }
{ "type": "dither.settling",      "payload": { "current_rms_pixels": 2.3, "target": 1.5 } }
{ "type": "dither.completed",     "payload": { "duration_seconds": 12, "final_rms_pixels": 0.9 } }
{ "type": "dither.skipped",       "payload": { "reason": "diagnostic_unstable" | "short_exposure" | "no_guider" } }
{ "type": "dither.timeout",       "payload": { "elapsed_seconds": 60, "final_rms_pixels": 2.1, "continued_anyway": true } }
```

### 62.14 §61 settings registry coverage

- `dither.enabled` — keywords: `dither, dithering, hot pixel, walking noise, sensor noise`
- `dither.cadence` — keywords: `dither frequency, dither every, dither interval, how often dither`
- `dither.magnitude` — keywords: `dither pixels, dither size, dither amount, dither distance`
- `dither.direction` — keywords: `dither direction, dither pattern, dither RA dec`
- `dither.settle.*` — keywords: `dither settle, settle time, settle threshold, PHD2 settle`

### 62.15 What's NINA-preserved vs ARA-changed

**Preserved verbatim:** PHD2 JSON-RPC dither command + settle protocol, settle threshold math, dither pattern algorithms (random/spiral).

**ARA additions:**
- Auto-compute magnitude from camera + telescope (vs fixed user-input)
- Auto-disable for short-exposure workflows (vs always-on)
- Per-target-type defaults via sequence templates
- Diagnostic-aware skip during bad conditions
- Auto-reduce cadence on persistent timeout failures
- Wizard reduced to 2 dither questions
- §30.7 equipment-change check invalidates dither magnitude when camera or telescope changes

### 62.16 Future expansion paths

- **Direct-mount-pulse dither** for no-guider workflows
- **Adaptive magnitude** — if server detects walking-noise patterns persisting in stacked frames, auto-increase dither magnitude
- **Per-filter cadence override** — narrowband dithered more aggressively than broadband
- **Dither-quality scoring** — per-dither analytics surfaced in §50 Stats Guiding view (e.g., "your dithers settle in 8s avg, but the last 5 took 22s — guiding may be degrading")

---

## 63. PHD2 lifecycle + profile/dark-library push

ARA's guider integration depends on **openastro-phd2**, a separately-maintained Linux/Pi-friendly fork of PHD2 with the systemd headless lifecycle, JSON-RPC API surface, and ASCOM Alpaca + INDI transports already designed. This section specs how ARA Core integrates with it — process supervision, profile management, dark library, equipment-change handling. The implementation pattern is *"ARA assumes openastro-phd2 is present and uses its documented RPC surface"* — ARA does not modify PHD2.

**Source of truth for the RPC surface:** [`openastro-phd2/doc/jsonrpc_api.md`](https://github.com/open-astro/openastro-phd2/blob/master/doc/jsonrpc_api.md) — 80+ documented methods. Pin to whatever version ships with the ARA Core .deb's Recommends (`openastro-phd2`).

### 63.1 Lifecycle — managed by openastro-phd2's own systemd unit

Installed by the `openastro-phd2` .deb (per §34.2 Recommends). ARA Core does **not** ship a competing systemd unit.

Existing service (from the .deb):

```ini
[Unit]
Description=OpenAstro PHD2 Headless Guiding Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=openastro-phd2
Group=openastro-phd2
WorkingDirectory=/var/lib/openastro-phd2
Environment=LD_LIBRARY_PATH=/usr/lib/openastro-phd2
ExecStart=/usr/bin/xvfb-run -a /usr/bin/openastro-phd2 --headless --headless-auto-connect
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
```

Notes for ARA:
- **`xvfb-run` is required** — PHD2 uses wxWidgets which needs a display context even headless. xvfb-run provides a virtual X server. Not optional, not removable.
- **`--headless --headless-auto-connect`** flags are PHD2 fork additions that make remote-RPC operation practical
- Service runs as user `openastro-phd2` (separate from `openastroara` — they're sibling services)
- PHD2's own logs + profiles + calibration data live under `/var/lib/openastro-phd2/`
- `RestartSec=3` is more aggressive than ARA's own server (5s) — appropriate because PHD2 should recover quickly to keep guiding available

ARA's Pi-side integration with the service:

- **Connection target:** `localhost:4400` (PHD2 default JSON-RPC port)
- **Restart authority:** ARA can request restart via `systemctl restart openastro-guider`. Authorised by a **polkit rule** ARA's .deb ships (`usr/share/polkit-1/rules.d/50-openastroara-guider.rules`: `org.freedesktop.systemd1.manage-units`, this unit, verbs start/restart, user openastroara) — NOT sudo: the daemon's unit runs with `NoNewPrivileges=true`, under which sudo refuses to run (verified on the Pi, #1093)
- **No interactive authentication:** every `systemctl` the daemon runs (guider start/restart/is-active, the storage and update template units, poweroff, host restart) passes `--no-ask-password`. Where the polkit rule is installed this changes nothing; where it is not (a dev box, a CI runner, a test host) the call fails fast with an access-denied exit instead of popping a desktop polkit password dialog. Test hosts replace the guider supervisor and poweroff starter with fakes, so a test run never reaches the real `systemctl` start/restart/poweroff path
- **Stop authority:** none granted — the polkit rule deliberately excludes `stop` (an admin's `systemctl stop openastro-guider` must not be undoable by the daemon); tests drive the fake guider instead
- **Status observation:** ARA polls `systemctl is-active openastro-guider` for service-level health alongside the JSON-RPC ping (unprivileged; note `is-active` on a unit that does not exist prints `inactive`, which is how the old `openastro-phd2` name went unnoticed)

### 63.2 Connection lifecycle (ARA's PHD2 client state machine)

ARA's `IGuider` client follows this state machine:

```
not_attempted
   ↓ first guiding-relevant operation
connecting (TCP connect to localhost:4400)
   ↓ TCP ack
connected_idle (RPC reachable, no equipment yet)
   ↓ ensure correct PHD2 profile + connect_equipment via set_connected(true)
connected_ready (camera + mount in PHD2, ready to guide)
   ↓ guide (start_guiding RPC)
calibrating
   ↓ cal complete
guiding
   ↓ sequencer-controlled
paused | settling-after-dither | star_lost | etc.
```

Surfaced via `/api/v1/guider/status` endpoint + `equipment.state` WebSocket events.

### 63.3 Crash detection + auto-restart layered on top of systemd

systemd's `Restart=on-failure` handles basic crash recovery. ARA layers additional monitoring:

- ARA's PHD2 client polls `get_app_state` every 10 s when idle, every 2 s during guiding
- 3 consecutive RPC failures → ARA classifies PHD2 as **down**
- ARA queries `systemctl is-active openastro-guider`:
  - If `activating` (systemd restarting) → wait with backoff (1s → 5s → 15s → 30s → 60s → 120s)
  - If `failed` (systemd gave up) → ARA fires **urgent** notification, guider-dependent ops disabled
  - If `active` but RPC unresponsive → ARA classifies as **hung**, issues `systemctl restart openastro-guider`
- Mid-guiding crash → §42.2 fault flow: pause sequence at safe point, critical notification, systemd auto-restarts
- **Host gate (#1192)**: the unit above is the *local* `openastro-guider`, so the whole tree — the
  connect-time `systemctl start`, the crash-recovery status poll/restart, and §63.12's manual
  restart — runs only when the profile's guider host is this machine (blank, `localhost`, a
  loopback/interface address, or this host's name — a name carrying a domain must be our own
  FQDN or have exactly `local`/`localdomain`/`lan`/`home`/`home.arpa`/`internal` as its domain;
  any other domain, `raspberrypi.foo.lan` included, is decided by a bounded DNS resolve, #1234). A remote guider host gets a "Guider connection
  lost" Warning and a plain reconnect loop for the same retry window; nothing local is started
  or restarted, and a remote guider that never returns leaves a `guider.process.failed`
  diagnostic. Recovery decides locality once per pass, pins the host:port that was live at the
  drop and abandons (log + Error) if the active profile's guider target changes; a profile
  switch to the same target keeps the pass (#1234).

### 63.4 Per-ARA-profile to PHD2-profile mapping

Each ARA profile maps 1:1 to a PHD2 profile by name. Mapping is `ara-<short-slug>`:

```
ARA profile "C14 on CEM120"     ↔ PHD2 profile "ara-c14-cem120"
ARA profile "RedCat on HEQ5"    ↔ PHD2 profile "ara-redcat-heq5"
ARA profile "Field rig AM5"     ↔ PHD2 profile "ara-field-am5"
```

**Profile lifecycle synced via RPC:**

| ARA event | PHD2 RPC sequence |
|---|---|
| User creates an ARA profile (§30.4) and reaches the guider wizard screen | `create_profile(name="ara-...", select=true)` |
| User loads an existing ARA profile (§30.2) | `set_profile_by_name(name="ara-...")` followed by validation of pushed params |
| User updates ARA profile equipment in §30.7 | `set_connected(false)` → `set_selected_camera/mount/...` → `set_connected(true)` |
| User deletes an ARA profile and ticks *Also delete its OpenAstro Guider profile* (default on; off when another ARA profile shares the twin) | `get_profiles` → `get_app_state` (must be Stopped: a guiding / calibrating / looping guider is never interrupted — the delete is queued on disk and drained on the next connect, before the ensure, or the first idle ping) → `get_connected` → `set_connected(false)` (the daemon refuses `delete_profile` while ANY equipment is connected) → `delete_profile(name=<display name>, delete_dark_files=…)` and the legacy `ara-<slug>-<id8>` name → when the selected twin went: the §63.4 ensure + §63.5 push for the now-active ARA profile → `set_connected(true)`. `DELETE /profiles/{id}` reports `deleted` / `queued` / `not_found` / `failed`; `GET /profiles/{id}/guider-twin` is the dialog's preview. A queued name a live ARA profile maps to again is dropped, not deleted (unless queued as shared). Under an imaging run or a polar alignment the delete is queued, never run. |
| User clones an ARA profile | `clone_profile(source="ara-...", new_name="ara-...-copy", select=true)` |

PHD2 preserves per-profile calibration + dark library data, so switching ARA profiles never loses guider state for either rig.

**The Guider follows the active profile (#1665).** Creating a profile that becomes active runs the same follow as selecting one, after the clone when the create is a duplicate. Creating without activating leaves the Guider alone. Unlike a select, the create runs the selection checks (#1306, #1308). A push refused by those checks still selects or creates the active profile's twin and sends no equipment selection. A refused or failed push, or a connect whose selection fails the same checks, leaves the Guider **out of step** with the reason recorded. A push or connect whose selection passes the checks clears it. A select's follow is not refused, but its selection is judged the same way after the push, so it cannot clear a bad selection. A disconnect makes the state unknown. After a push that failed (the Guider's equipment was away), Ara pushes the active profile again by itself: once when the guide camera is back and nothing uses the Guider, and once before a start of guiding would be refused (#2439). A refused selection is not pushed again. While out of step, Start guiding, a run's Start Guiding, polar alignment, the dark library and defect map builds, and the guide-camera focus loop refuse up front with the reason and send no capture RPC. `runtime.out_of_step_reason` carries the same text.

### 63.5 Profile parameters ARA pushes to PHD2

Captured by §37.3 Screen 10 wizard, pushed via `set_profile_setup` (which accepts any subset of fields):

| ARA-side input | PHD2 RPC field |
|---|---|
| Guide camera (Alpaca discovery from `discover_alpaca_servers` + `query_alpaca_devices`, or INDI camera name) | `set_selected_camera` + `set_selected_camera_id` (for Alpaca-with-multiple-devices) OR `set_selected_indi_camera_driver` |
| Guide camera pixel size | `get_alpaca_camera_pixelsize` auto-fetched, override via `set_profile_setup` if user manually entered |
| Guide scope focal length | `set_profile_setup({focal_length: ...})` |
| Mount (paired to ARA's mount selection) | `set_selected_mount` (Alpaca path uses `set_alpaca_server` + `set_selected_alpaca_device`) |
| Calibration step size | Auto-computed from FL/pixel scale; pushed via `set_profile_setup({calibration_step_ms: ...})` |
| RA aggressiveness | `set_algo_param(axis="ra", name="aggression", value=0.75)` — PHD2's wire name is `aggression` (`get_algo_param_names`: algorithmName, minMove, hysteresis/fastSwitch, aggression); "aggressiveness" is rejected with "could not set param" (#1093) |
| Dec aggressiveness | `set_algo_param(axis="dec", name="aggression", value=0.65)` |
| Min motion (RA + Dec) | `set_algo_param` per axis |
| Dec guide mode (auto / always-positive / always-negative) | `set_dec_guide_mode` |

**Important precondition:** PHD2 rejects `set_selected_*` and `set_profile_setup` while equipment is connected. ARA must:

```
1. set_connected(false)      # disconnect equipment
2. set_selected_camera(...)  # push new selections
   set_selected_mount(...)
   set_alpaca_server(...)
   set_profile_setup({...})  # push remaining params
3. set_connected(true)       # reconnect with new config
4. poll get_connected until true (with backoff + timeout)
```

ARA wraps this as a single atomic "update profile" operation; intermediate state isn't user-visible.

### 63.6 Dark library + defect map management

openastro-phd2 distinguishes two calibration-file types:

- **Dark library** — multi-exposure stack used by PHD2 during normal operation for noise subtraction
- **Defect map (hot-pixel map)** — per-pixel mask of consistently-bad pixels; PHD2 ignores those pixels during star detection

ARA exposes both, with dark library as primary (defect map is advanced):

**Build flow (initiated from wizard's Screen 10 or Settings → Guider → Build Dark Library):**

1. User taps [Build dark library now (~2 min)]
2. ARA prompts via modal: *"Cover the guide scope with a dark cap. Tap Continue when ready."*
3. ARA issues `build_dark_library({frame_count: 10, clear_existing: true, load_after: true, notes: "ARA wizard"})`
4. PHD2 captures the frame stack; WebSocket events stream progress (via PHD2's own event server, ingested by ARA — see §63.8)
5. Completion event from PHD2 → ARA fires `guider.dark_library.complete` event → modal updates: *"Dark library built. Uncover the guide scope before guiding starts."*
6. ARA records `calibration_state.guider.dark_library` in profile

**Defect map** is built less frequently (typically once per camera, very stable). Wizard offers a [Also build defect map (~3 min, advanced)] checkbox; default unchecked. Power users can enable from Settings → Guider → Advanced.

**Per-profile storage** — both dark library and defect map are stored per-PHD2-profile by PHD2 itself. ARA's per-ARA-profile mapping means each ARA profile gets its own dark library, automatically.

### 63.7 Equipment-change invalidation (extends §30.7)

The §30.7 invalidation matrix extends to invoke the PHD2 update sequence for guider-affecting changes:

| Equipment change | PHD2 update action | Dark library effect |
|---|---|---|
| Guide camera | Disconnect → `set_selected_camera`/`_id` to new device → reconnect | Invalidated (different sensor = different hot pixels) → rebuild required |
| Guide scope (focal length) | `set_profile_setup({focal_length: ...})`, no disconnect required for this specific field | Library still valid (geometry change doesn't affect dark frames) |
| Mount | Disconnect → `set_selected_mount` / `set_alpaca_server` / `set_selected_alpaca_device` → reconnect | Library still valid (mount change doesn't affect guide camera noise) |
| PHD2 config / aggressiveness / min-motion (user-edited in Settings → Guider → Advanced) | `set_algo_param` per changed param | Library still valid |

When dark library invalidates, ARA surfaces a banner in the main shell:

> *"Guide camera changed — PHD2's dark library is stale. Build a new one now (~2 min) or guiding will use unsubtracted frames."  [Build now]  [Later]*

If user defers, guiding continues with no dark subtraction. Quality may degrade (more star-detection false positives from hot pixels) but it works.

### 63.8 Log + event ingestion via PHD2's event stream

PHD2's JSON-RPC socket carries both method responses AND asynchronous events on the same connection. ARA subscribes to the event stream and ingests guiding-relevant events into ARA's session log:

- `StarLost` → ARA notification + session log entry
- `Calibrating` / `CalibrationComplete` / `CalibrationFailed`
- `SettleBegin` / `SettleDone` / `Settling`
- `GuideStep` (frequent — per-frame guide correction; ARA samples for §50 Stats, doesn't notify per-step)
- `Alert` (PHD2's own notification mechanism — passed through to ARA's notification feed)

Implementation: ARA maintains the persistent TCP connection PHD2 uses, dispatching events to the appropriate ARA subsystem (logging, notifications, Stats DB).

**ARA does NOT tail PHD2's log files.** The JSON-RPC event stream is the canonical channel. PHD2's `/var/lib/openastro-phd2/PHD2_GuideLog_*.txt` files are still written for forensic post-mortem use but ARA doesn't depend on them.

### 63.9 PHD2 version detection + handshake

On every (re)connect, ARA calls `get_app_state` and inspects PHD2 version info. The fork identifies itself distinctly from upstream PHD2:

- If version reports `openastro-phd2 vX.Y.Z` → log "Connected to openastro-phd2 vX.Y.Z" + verify against ARA's known-compatible range
- If version reports stock PHD2 → log warning *"Connected to upstream PHD2 — some Linux/headless features may be unavailable. Recommend installing openastro-phd2 from apt.openastro.net."* and continue (graceful degradation)
- If version is older than ARA's tested minimum → log compatibility warning + continue

ARA does not refuse to operate against upstream PHD2. The fork is recommended; not required.

### 63.10 PHD2 not installed — graceful degradation

If `openastro-phd2` is not installed (user opted out of Recommends, or removed it):

- ARA server still starts cleanly; reports `guider_available: false` in `/api/v1/server/state`
- Wizard's guider screen shows a banner: *"openastro-phd2 not detected. Install with `sudo apt install openastro-phd2`."*
- Sequences with guiding requirements warn before start: *"This sequence requires guiding but openastro-phd2 is not installed. Continue without guiding (frames may show star trails)?"*
- Dither auto-disables (per §62.7)

### 63.11 Failure handling matrix

| Failure | Action |
|---|---|
| openastro-phd2 not installed | `guider_available: false`; wizard banner; sequences warn before start |
| Service won't start (systemd `failed`) | Urgent notification; guider features disabled until user fix |
| RPC connect fails repeatedly | Backoff (1/5/15/30/60/120 s); after all fail, treat as hung, restart service |
| `set_connected(true)` fails (equipment not present after profile push) | Per §42.3 hot-reconnect; surface to wizard as "Equipment not connected in PHD2 — check that the camera/mount you selected is reachable" |
| Mid-session crash | Pause sequence per §42.2; critical notification; systemd auto-restarts; ARA reconnects |
| Hung mid-guiding (RPC unresponsive, process alive) | Force `systemctl restart openastro-guider`; treat as star_lost during recovery |
| `build_dark_library` fails | Surface specific error (no camera / capture active / save failure); user retries from Settings |
| Profile push fails (precondition violation) | Retry: send `set_connected(false)` first, then re-push; if still fails, surface explicit error |

### 63.12 API endpoints + WebSocket events

**Reconciliation (2026-07-28, §63.17 complete):** everything below shipped under the `/api/v1/equipment/guider/*` namespace (not the planned `/api/v1/guider/*`): status/connect/start/stop/dither + dark-library/defect-map build/status/enabled (earlier arcs), and via §63.17: `GET /choices`, `POST /discover` (60 s combined-sweep cap), `POST /profile/push` (+ `guider.profile_pushed`), `DELETE /darklibrary` (+ `guider.dark_library.invalidated` on guide-camera change), `POST /restart`. Planned events `guider.lifecycle`/`guider.crashed`/`guider.restart_failed` were superseded by `guider.state` + `guider.process.failed`; `guider.event_passthrough` remains unbuilt (no consumer).

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/guider/status` | PHD2 lifecycle state + version + last-seen app state + connected equipment |
| `POST` | `/api/v1/equipment/guider/restart` | Force `systemctl restart openastro-guider`; idempotent per §60.5. Only when the profile's guider host is this machine (§63.3 host gate, #1192) — for a remote host it is a logged no-op that still returns 202 |
| `POST` | `/api/v1/guider/profile/push` | Push current ARA-profile params to PHD2; runs the disconnect-update-reconnect sequence. 409 disconnected guider; 422 when the post-push reconnect fails, or (#1306) when a bare `Alpaca …` selection has no Alpaca host/port to serve it (no equipment selection is sent, but the active profile's twin still follows, #1665; the message names the slot) |
| `POST` | `/api/v1/guider/dark-library/build` | Initiate dark library build (with prompt-cover modal flow on client) |
| `GET` | `/api/v1/guider/dark-library/state` | Returns `get_calibration_files_status` result (paths, exists, loaded, frame count) |
| `DELETE` | `/api/v1/guider/dark-library` | `delete_calibration_files({delete_dark_library: true})` for current profile |
| `POST` | `/api/v1/guider/defect-map/build` | Build defect map (advanced; opt-in) |
| `GET` | `/api/v1/guider/equipment-choices` | Mirrors `get_equipment_choices` — lists available cameras/mounts for wizard dropdowns |
| `POST` | `/api/v1/guider/discover-alpaca` | Mirrors `discover_alpaca_servers` — surfaces Alpaca servers PHD2 can see (useful when ARA's discovery and PHD2's discovery disagree about what's on the network) |

WebSocket events:

```json
{ "type": "guider.lifecycle",      "payload": { "state": "connected_ready", "previous": "connecting", "phd2_version": "openastro-phd2 2.6.14" } }
{ "type": "guider.crashed",        "payload": { "uptime_seconds": 14523, "restart_attempt": 1 } }
{ "type": "guider.restart_failed", "payload": { "attempts": 5, "next_action": "user_intervention_required" } }
{ "type": "guider.profile_pushed", "payload": { "ara_profile_id": "...", "phd2_profile_name": "ara-c14-cem120", "fields_changed": ["camera", "mount", "focal_length"] } }
{ "type": "guider.dark_library.building", "payload": { "frame_index": 3, "total_frames": 10, "exposure_ms": 1500 } }
{ "type": "guider.dark_library.complete", "payload": { "frame_count": 10, "took_seconds": 117, "path": "..." } }
{ "type": "guider.dark_library.invalidated", "payload": { "reason": "guide_camera_changed" } }
{ "type": "guider.event_passthrough", "payload": { "phd2_event": "StarLost", "raw": {...} } }
```

### 63.13 §61 search registry coverage

- `guider.service_management` — keywords: `PHD2 service, openastro-phd2 systemd, guider service`
- `guider.profile.camera` — keywords: `guide camera, PHD2 camera, guider camera, OAG camera`
- `guider.profile.focal_length` — keywords: `guide scope focal length, guide scope FL, OAG focal length`
- `guider.profile.aggressiveness` — keywords: `PHD2 aggressiveness, guide aggressiveness, RA aggressive, Dec aggressive`
- `guider.dark_library_build` — keywords: `PHD2 dark, guide camera dark, hot pixel dark, dark library, build dark`
- `guider.defect_map_build` — keywords: `PHD2 defect map, hot pixel map, bad pixel map, defect map`
- `guider.restart` — keywords: `restart PHD2, restart guider, guider unresponsive, openastro-phd2 restart`

### 63.14 docs/DEPLOY.md updates

Replace any earlier wording about "one-time VNC setup of PHD2" with:

> *PHD2 is installed and managed automatically as the openastro-phd2 package (pulled in via Recommends when you install openastroara-server). It runs as a background service starting at Pi boot. ARA's wizard configures PHD2's profile, equipment selections, and dark library through PHD2's documented JSON-RPC API — you don't need to interact with PHD2 directly via VNC or a remote display.*

### 63.15 What's NINA-preserved vs ARA-changed

**Preserved (via openastro-phd2 itself, not ARA):** PHD2's JSON-RPC API contract (NINA depends on the same surface), settle event protocol, calibration data shape, guide algorithm internals.

**ARA additions:**
- systemd-managed PHD2 (via the openastro-phd2 .deb's own unit)
- Auto-restart with exponential backoff layered on systemd
- Hung-process detection via JSON-RPC ping
- Per-ARA-profile to PHD2-profile mapping
- Profile + dark-library push from ARA's wizard (vs NINA's "user runs PHD2 manually")
- Event stream ingestion into ARA's session log + Stats (§50)
- Equipment-change auto-update via the §30.7 invalidation pipeline
- Graceful handling when openastro-phd2 not installed

### 63.16 Future expansion paths

- **WILMA-pushed openastro-phd2 binary updates** (§33.6, ROADMAP) — same atomic-swap + rollback pattern as ARA Core's WILMA push, applied to the openastro-phd2 sibling package
- **AI-driven calibration assistance** — ARA observes user's manual PHD2 calibration once; learns optimal params; suggests improvements in subsequent sessions
- **Multi-guider support** — second OAG camera, dual-rig observatory setups
- **PHD2 advanced algorithm tuner** — visual UI for `set_algo_param` parameters with explanations, since PHD2's own UI is dense and headless ARA users can't access it

### 63.17 Guider equipment management in Ara Client

**Goal:** all guider configuration happens in Ara Client — equipment selection (guide camera, mount/aux-mount, rotator), Alpaca server binding, optics, and dark-library lifecycle — so the daemon's web portal is never required. Closes the unshipped rows of the §63.12 table.

Shipped surface note: the §63.12 table planned `/api/v1/guider/*`; what shipped is `/api/v1/equipment/guider/*`. §63.17 continues under the shipped namespace.

Six gated PRs, server-first pairs:

1. **Server — discovery & choices.** Add new `Phd2Method` request/response classes for `get_equipment_choices` + `discover_alpaca_servers` (no RPC classes exist for these yet — unlike the PR 2/4 RPCs below, whose wrappers are already in the tree) and expose them as `GET /api/v1/equipment/guider/choices` and `POST /api/v1/equipment/guider/discover`. Choices DTO carries camera/mount/aux-mount/rotator lists as reported by the daemon. FakeGuider coverage. (The per-device guider routes are deliberately absent from the hand-written openapi.yaml of the time (the #1131 generated snapshot lists them) — same as the shipped darklibrary endpoints — so no spec change.)
2. **Server — equipment apply & on-demand profile push.** Extend the §63.5 on-connect push with selected guide camera (`set_selected_camera_id`), Alpaca server (`set_alpaca_server`), and mount/aux-mount/rotator via `set_profile_setup`; persist selections in `Phd2Settings`. Add `POST /api/v1/equipment/guider/profile/push` (disconnect-update-reconnect per §63.11 precondition retry) emitting `guider.profile_pushed`. Verify rotator field support against the daemon's `jsonrpc_api.md`; if absent, file upstream (per the #57 pattern) and ship the rest without blocking.
3. **Client — guider equipment panel.** Expand `equipment_guider_panel.dart` with a Guider Equipment section: discover button, pickers for guide camera / mount / rotator fed by the choices endpoint, optics fields regrouped alongside, explicit Apply (= profile push) with pushed/failed feedback. Wizard guider step gains the same pickers. Search registry `eq.guider.equipment.*`.
4. **Server — dark-library management.** `DELETE /api/v1/equipment/guider/darklibrary` (`delete_calibration_files`, wrapper exists); emit `guider.dark_library.invalidated` (`reason: guide_camera_changed`) when the applied guide camera differs from the one the library was built with.
5. **Client — dark-library management UI.** Delete (with confirm) in the calibration dialog; "darks invalidated — rebuild" banner off the new WS event; library state surfaced in settings.
6. **Server+client — manual restart + polish.** `POST /api/v1/equipment/guider/restart` surfacing the existing §63.3 supervisor (idempotent per §60.5); update the "Guider is not Alpaca-discoverable" guidance copy in `EquipmentEndpoints.cs` (its detail text currently points users at host:port settings only); USER_GUIDE/DEPLOY wording; reconcile the §63.12 table against shipped reality.

Out of scope: §45 polar-align screens, structured EquipmentDisconnected routing (#58–61 follow-ups), multi-guider (§63.16).

---

## 64. Live View / Loop Imaging

A continuous loop of short exposures with previews pushed straight to WILMA and no FITS persistence. Used for **framing a target, eyeball focus checks, sky/cloud assessment, and dusk setup** — interactive workflows where the user is sitting at the screen and wants near-real-time visual feedback, but doesn't want to commit frames to the library.

Separate from running a Sequence (§38), Take One (single saved frame), Polar Alignment (§45, also a loop but with PA-specific overlay), and Smart Focus (§59, also short exposures but goal-directed).

### 64.1 What Live View is — 60-second context

The user opens the Imaging tab (§25.5), sets exposure / gain / binning, and taps **Live View**. The server starts capturing short frames in a loop, pushing each preview JPEG to WILMA as it finishes. Cadence is typically one frame every 2-4 seconds (bounded by exposure + Alpaca readout). No FITS files are written; no library entries are created. The user nudges the mount, turns a Bahtinov mask, or watches for clouds. When done, they tap **Stop** and the loop ends (current exposure aborted if mid-flight).

If they see a frame they want to keep, they tap **Save Current** and the next finished frame is promoted through the normal capture pipeline (FITS write, preview generation, library indexing, §40 + §51 metadata enrichment).

### 64.2 Why ARA has to build this from scratch (no NINA code to port)

NINA's existing Live View (`ImagingVM.StartLiveView`) is **driver-specific**: QHY uses native `BeginQHYCCDLive()` video-stream mode, Canon DSLRs use EOS native Live View, and `Generic` / ASCOM / Alpaca cameras return `CanShowLiveView => false` — the button is grayed out and the feature doesn't exist.

ARA is Alpaca-only forever (§52). Standard Alpaca `ICamera` has no streaming mode, and **ASCOM `IVideo` is deprecated** (kept only for backward compatibility). There is no standards path to native video streaming.

So ARA implements Live View as a server-side loop of short normal captures with previews routed straight to WebSocket and no FITS save. This works with every Alpaca camera — AlpacaBridge-driven (ZWO, QHY, SVBONY, ToupTek, PlayerOne), third-party ASCOM-Alpaca drivers, simulators for CI/dev. Cadence is bounded but adequate for the framing/focus-check use case.

Per §18.J, the Alpaca imaging path serves DSO + comets — high-frame-rate workflows never go through it (planetary is §77's native-capture engine, a separate path). The loop-of-captures approach is therefore not a temporary workaround; it's the right primitive for the still-imaging workloads this section covers.

### 64.3 Scope — framing + focus-check, not stacking

**In scope for the initial release:**
- Continuous loop of single short exposures
- Live preview JPEG per frame via WS
- Inline frame stats (HFR, star count, mean ADU) on each frame
- Exposure / gain / offset / binning controls, changeable mid-loop
- Single Save Current Frame action
- Mutual exclusion with Sequence, Polar Align, Smart Focus, plate-solve (all use the same camera)

**Out of scope for the initial release (deferred — see the `P1`–`P5` issue backlog):**
- Running-average / live stacking (covered by the live-stacking commitment in the `P1`–`P5` issue backlog)
- Multi-frame averaging for visible noise reduction during display

**Out of scope for THIS surface (Live View is the Alpaca still-imaging preview):**
- Native SDK video mode / high-frame-rate capture, ROI live capture, SER output — these are
  §77's planetary engine (native SDK path, separate Live-tab planetary mode per §77.4), not
  Live View features. Alpaca itself still has no video API (§18.J).

### 64.4 The loop — how it actually works

Server-side state machine:

```
IDLE → (start request) → STARTING → LOOPING → STOPPING → IDLE
                              ↑          │
                              └──── (frame complete, restart) ─────┘
```

Inside `LOOPING`:

1. Server calls Alpaca `StartExposure(duration, light=true)` with the configured exposure
2. Polls `ImageReady` until true (or `ExposureAbort` fires from a Stop request)
3. Calls `ImageArray`, downloads the bytes
4. In-memory: extracts a quick **frame stat block** (mean, median, std, HFR via Hocus Focus star detector, star count)
5. Generates a stretched JPEG (OpenCvSharp4, same stretch pipeline as §26 / §40.2 preview tier, no separate thumb — single JPEG only)
6. Writes JPEG to `/var/lib/openastroara/tmp/live-current.jpg` (overwrites previous)
7. Fires WS event `live.frame` with frame metadata + URL + frame counter
8. Loops back to step 1 immediately (no inter-frame sleep — Alpaca readout is the only cadence floor)

No FITS file is written. No SQLite row. No backup-stream enqueue. No §51 diagnostics. The frame exists only in `/tmp/` and is overwritten by the next one.

### 64.5 Exposure controls + cadence

Defaults from profile (see §64.12). User can change mid-loop:

| Control | Type | Range | Default | Notes |
|---|---|---|---|---|
| `exposure_seconds` | float | 0.001 - 30.0 | 2.0 | Short = fast cadence; long = better S/N for dim targets |
| `gain` | int | camera-dependent | profile default | Hot-mutable |
| `offset` | int | camera-dependent | profile default | Hot-mutable |
| `binning` | int (1, 2, 3, 4) | per camera caps | 1 | 2×2 or 3×3 useful for very dim framing |
| `filter_id` | string \| null | from filter wheel | current | Optional override; defaults to whatever's loaded |

**Mid-loop change behavior**: when a setting changes via `PATCH /api/v1/imaging/live/settings`, the in-flight exposure is **aborted** and the next loop iteration uses the new settings. Same abort semantics as Stop — fast response over completed-frame quality.

**Hard upper bound**: `exposure_seconds` capped at 30s. Longer than that defeats the interactive premise; user should use Take One instead. Server rejects requests > 30s with 422 (per §60 error conventions).

**Realistic cadence:**
| Exposure | Camera readout | Total per frame | Frames per minute |
|---|---|---|---|
| 0.5s | ~0.8s (ASI2600 16-bit) | ~1.3s | ~46/min |
| 2s | ~0.8s | ~2.8s | ~21/min |
| 10s | ~0.8s | ~10.8s | ~5.5/min |
| 30s | ~0.8s | ~30.8s | ~2/min |

Pi 4 can keep up with JPEG generation at this cadence with OpenCvSharp4 (full-sensor stretch + encode is ~200-500 ms on a 26 MP frame; bin-2 takes ~80-150 ms).

### 64.6 JPEG delivery + frame storage

**Storage**: single file at `/var/lib/openastroara/tmp/live-current.jpg`, overwritten every frame. The `tmp` directory is on the OS SD card (not the mandatory USB drive from §29) because:
- It's ephemeral and small (~150-800 KB per overwrite)
- USB drive should be reserved for FITS writes (SD wear protection per §29 is satisfied because we never accumulate; we just overwrite the same inode)
- A tmpfs mount would be ideal (zero SD wear) but tmpfs is RAM, and we want this to survive a brief WILMA disconnect without re-capture

**HTTP endpoint**: `GET /api/v1/imaging/live/current.jpg` serves the file. `Cache-Control: no-store` so WILMA always fetches fresh.

**Cache-busting**: each WS `live.frame` event carries an incrementing `frame_seq` counter. WILMA's `Image.network` URL is `/api/v1/imaging/live/current.jpg?seq=<N>` so Flutter's image cache treats each frame as a new resource.

**Why not WS binary frames**: tmpfile + URL preserves the same delivery pattern as `frame.complete` (§40), simplifies WILMA's `Image.network` wiring, and keeps WS messages small (just metadata + URL). The HTTP round-trip on LAN is 5-20 ms — well under per-frame readout. Trade-off accepted; a future release may revisit if native video mode lands and frame rates climb above ~5 fps.

**Cleanup**: server deletes the file on `live.stopped` and on server startup (in case of crash). The file is also harmless if it persists — it's just a stale preview.

### 64.7 Save Current Frame

Promotes the **next** finished frame through the normal capture pipeline. Not the *current* in-flight frame — the user has already seen it; they want the next one which presumably looks the same.

Flow:
1. WILMA: `POST /api/v1/imaging/live/save_current` (idempotency-key per §60)
2. Server arms a one-shot flag. Next finished frame:
   - Writes FITS to the configured session save path (§29, §39.3)
   - Generates thumb + preview per §40.2
   - Indexes in SQLite `frames` table with session metadata
   - Fires standard `frame.complete` WS event (so it shows up in the Image Library)
   - Tags the row with `capture_source = "live_view"` (so it's distinguishable in Stats and Library filters)
3. Live View loop continues uninterrupted (the saved frame is just the next iteration of the loop, dual-routed to disk + tmpfile)
4. Server fires `live.frame_saved` WS event with the saved frame's `id` and library URL

Saved frames are NOT part of any active session by default — they go to a synthetic session named `live-view-<date>` so they don't pollute real session metrics in §50 Stats. User can later promote them to a real session via Image Library bulk operations (§40).

If the user taps Save Current multiple times in quick succession, each tap arms a fresh one-shot (i.e., saves multiple consecutive frames). No coalescing — explicit intent each time.

### 64.8 Stop semantics — abort mid-exposure

Stop is **immediate**. When `POST /api/v1/imaging/live/stop` arrives mid-exposure:

1. Server calls Alpaca `AbortExposure` (or `StopExposure` if `CanAbortExposure=false` — most modern cameras support abort)
2. Discards any partial frame bytes (camera may or may not return them; either way they're dropped)
3. Deletes `live-current.jpg`
4. Fires `live.stopped` WS event with `reason: "user_requested"`
5. State → `IDLE`

Wait-time for Stop to take effect: typically < 100 ms. The user gets responsive UI even if they had set a 30s exposure.

**Other auto-stop triggers** (same code path, different `reason`):
| Trigger | `reason` | Notes |
|---|---|---|
| User Stop button | `user_requested` | Default |
| Sequence start | `sequence_started` | Sequence has priority; Live View yields |
| Plate solve invoked | `plate_solve_requested` | One-shot capture needs the camera |
| Smart Focus / Classic AF triggered | `autofocus_started` | §59 takes priority |
| Polar align invoked | `polar_align_started` | §45 takes priority |
| Take One invoked | `take_one_requested` | Single capture preempts loop |
| Camera disconnect | `equipment_disconnect` | Fault per §42 |
| WILMA disconnects > 5 min | `client_idle` | No active client means no consumer for the frames |
| Server shutdown | `server_shutdown` | Graceful via §57.8 / §35 |

WILMA receives the reason and updates UI accordingly (e.g., "Live View stopped — sequence started" toast).

### 64.9 Interaction with other systems

| System | Live View behavior |
|---|---|
| **Cooler (§28)** | Untouched. Live View is interactive (user at screen); cooler can be at any temperature including warming, ramping, or off. Warning displayed if cooler delta > 5°C from target (informational only). |
| **PHD2 / guider (§63)** | Untouched. If guiding is active, it stays active (probably useful — keeps target framed while user evaluates). User can stop guiding manually if it interferes. No auto-start. |
| **Mount / tracking (§57)** | Untouched. Tracking continues. User can slew manually via Equipment panel during Live View — Live View doesn't fight slews, frames just blur during the slew and re-stabilize after. |
| **Focuser** | Untouched. User can manually adjust focuser during Live View via Equipment panel — exactly the workflow for eyeball focus check with a Bahtinov mask. |
| **Filter wheel** | Untouched. User can change filter mid-loop via Equipment panel; current in-flight frame discarded, next frame uses new filter (similar mid-loop abort behavior as exposure change). |
| **Rotator** | Untouched. User can rotate during Live View for framing rotation checks. |
| **Sequence (§38)** | Mutually exclusive. Sequence start auto-stops Live View. Live View blocked while sequence is active or paused. Server returns 409 with `code: "sequence_active"` (§60 error). |
| **§51 diagnostics** | **Not run on live frames.** Diagnostics watch session integrity (clouds during a 4-hour run); Live View is interactive with a human present. The signals would be noisy and the auto-actions inappropriate. |
| **§35 safety policies** | Mostly irrelevant. Live View is an attended workflow; the unattended-failure shutdown machinery (§35, §58.12) doesn't engage. Stop-Mount safety button (§57) still works normally if user invokes. |
| **§42 equipment fault recovery** | Camera disconnect / fault aborts Live View per §64.8 auto-stop. Other equipment faults (mount, focuser, filter wheel) fire warnings via §46 but don't auto-stop Live View — user decides whether to continue. |
| **§44 backup stream** | Live View frames are never enqueued (no FITS = nothing to back up). Save Current frames go through standard backup-stream enqueue per §44.2. |

### 64.10 Single-session enforcement

Only one Live View session at a time, enforced by single-client policy from §27. The first WILMA connected can start Live View; if a second WILMA tries to connect, §27.4's popup-transfer flow fires, and the new client inherits the active Live View session on accept.

Server-side: in-memory `LiveViewService` is a singleton with a single state machine. Concurrent start requests get 409 with `code: "live_view_already_active"`.

### 64.11 Mobile companion behavior (§41)

> **Superseded in part (#1773).** §41 now makes the phone Simple Mode, where Preview runs Loop and Single as on the iPad. The monitor-only rules below are the pre-Simple-Mode design and are kept as history; the new phone Live View rules are decided with the Companion wave (#1772).

Phones / tablets were **monitor-only** during Live View, under §41's earlier mobile companion philosophy. Specifically:

- ✅ Subscribe to `live.frame` events and display the preview JPEG with pinch-to-zoom
- ✅ Display frame stats overlay (HFR, star count, mean ADU)
- ✅ See the Stop button (visible but disabled with tooltip "Use desktop to control Live View")
- ❌ Cannot start Live View
- ❌ Cannot change exposure / gain / binning / filter
- ❌ Cannot tap Save Current (desktop-only action)

Rationale: Live View is a setup workflow (framing, focus). The user is at the rig, not across the house. Mobile relevance is mostly "show the partner what I'm seeing." If mobile demand emerges, a future release can promote mobile to full control.

Emergency Stop (§35.3) on mobile is **always active** and stops Live View as a side effect — same as it stops anything else.

### 64.12 Profile schema

Minimal — Live View doesn't need much per-profile customization. Sits under `imaging.live_view`:

```yaml
imaging:
  live_view:
    default_exposure_seconds: 2.0   # 0.001 - 30.0
    default_gain: 100               # camera-dependent default
    default_offset: 50              # camera-dependent default
    default_binning: 1              # 1, 2, 3, 4 (clamped to camera caps)
    auto_save_path: synthetic       # "synthetic" (live-view-<date>) | "current_session"
    stretch: profile_default        # inherits §40.2 user stretch
```

`auto_save_path: current_session` is for power users who want Save Current frames to count toward an active session's metrics. Default `synthetic` keeps Live View saves out of session stats.

Wizard touchpoint: **none**. Defaults are camera-aware (gain/offset come from the camera-class defaults set in §37.4 Stage 4 — Imaging Tools) and the user picks per-session anyway. Live View settings are reachable via §61 settings search ("live view exposure", "live view gain").

### 64.13 API endpoints

Per §60 conventions: RFC 7807 errors, idempotency-key on mutating endpoints, JSON-pointer 422 validation.

| Method | Path | Purpose |
|---|---|---|
| `POST` | `/api/v1/imaging/live/start` | Start the loop. Body: `{ exposure_seconds, gain?, offset?, binning?, filter_id? }`. Returns `{ session_id, started_at, settings }`. Requires Idempotency-Key. |
| `POST` | `/api/v1/imaging/live/stop` | Stop the loop. Empty body. Returns `{ stopped_at, reason, frames_delivered }`. Requires Idempotency-Key. |
| `PATCH` | `/api/v1/imaging/live/settings` | Mid-loop settings change. Body is partial (any of `exposure_seconds`, `gain`, `offset`, `binning`, `filter_id`). Returns updated settings. Aborts in-flight exposure. |
| `POST` | `/api/v1/imaging/live/save_current` | Arm one-shot save of next frame. Returns `{ armed_at }`. Idempotency-Key dedups multi-tap. |
| `GET` | `/api/v1/imaging/live/state` | UI rehydrate. Returns `{ state: "idle"|"starting"|"looping"|"stopping", settings, frames_delivered, started_at, last_frame: { seq, hfr, stars, mean, timestamp } | null }`. Surfaced via `/api/v1/server/state` snapshot per §60 too. |
| `GET` | `/api/v1/imaging/live/current.jpg` | Latest preview JPEG. `Cache-Control: no-store`. 404 if state != `looping`. Optional `?seq=N` query honored for cache-busting (server ignores the value). |

All endpoints are open per §67 (no auth in the initial release). Rate-limiting deferred per §60.

Errors (per §60 RFC 7807):
| Code | Status | When |
|---|---|---|
| `sequence_active` | 409 | Sequence running or paused |
| `polar_align_active` | 409 | §45 PA in progress |
| `autofocus_active` | 409 | §59 Smart Focus / Classic AF in progress |
| `live_view_already_active` | 409 | Existing Live View session active (single-client violation) |
| `camera_disconnected` | 503 | Camera not connected |
| `cooler_warming` | 503 | Cooler is in warmup mode per §28 (informational; can be overridden with `force=true` query) |
| `invalid_exposure` | 422 | `exposure_seconds` out of [0.001, 30.0] |
| `invalid_binning` | 422 | Binning exceeds camera caps |

### 64.14 WebSocket events

All events fire on the existing `/api/v1/ws` channel per §27. WS resume per §60 covers Live View events for the 1-hour replay window.

| Event | Payload | When |
|---|---|---|
| `live.started` | `{ session_id, started_at, settings }` | Loop transitions to `LOOPING` |
| `live.frame` | `{ frame_seq, url, hfr, stars, mean, median, std, exposure_used, timestamp }` | Each frame finalized + JPEG written |
| `live.frame_saved` | `{ frame_seq, frame_id, library_url, saved_at }` | Save Current frame completes |
| `live.settings_changed` | `{ settings, reason: "user_patch" }` | After successful PATCH |
| `live.stopped` | `{ stopped_at, reason, frames_delivered }` | Loop transitions to `IDLE` |
| `live.error` | `{ error: { type, title, detail }, recoverable: bool }` | Capture error mid-loop (e.g., camera fault); follows RFC 7807 shape per §60. If `recoverable: false`, loop stops; if `true`, loop continues and the error is informational. |

WILMA subscribes by default when the Imaging tab is open; subscription persists when user switches tabs so frames continue arriving (frame counter visible in status bar).

### 64.15 §61 settings registry coverage

Per the registry gate in COMMIT-PR-RULES, every user-visible setting registered. Live View contributes 6:

| Registry entry | Section | Type | Search keywords |
|---|---|---|---|
| `imaging.live_view.default_exposure_seconds` | §64.12 | float | live view, exposure, framing, loop |
| `imaging.live_view.default_gain` | §64.12 | int | live view, gain |
| `imaging.live_view.default_offset` | §64.12 | int | live view, offset |
| `imaging.live_view.default_binning` | §64.12 | int (1-4) | live view, binning, framing |
| `imaging.live_view.auto_save_path` | §64.12 | enum | live view, save, session |
| `imaging.live_view.stretch` | §64.12 | enum | live view, stretch, preview |

All searchable from the §61 omnibar.

### 64.16 What's NINA-preserved vs ARA-new

**NINA-preserved**: nothing — NINA's Live View is driver-specific (QHY/Canon native), unavailable on Alpaca, deleted in Phase 8 along with the rest of the non-Alpaca camera-driver code.

**ARA-new**:
- Server-side `LiveViewService` singleton with state machine
- Loop-of-captures over Alpaca `ICamera` standard interface
- Single-overwrite tmpfile JPEG delivery
- WS `live.*` event family
- Save Current Frame promotion path (re-routes one frame through standard capture pipeline)
- Auto-stop on mutually-exclusive operations (sequence, AF, PA, plate-solve, Take One)
- ~~Mobile companion read-only view~~ (superseded by §41 and #1772)
- §61 settings registry entries
- Frame stat extraction reused from §51 / Hocus Focus (no new code, just calling existing analyzers)

### 64.17 Future expansion paths

- **Live stacking integration (§55 commitment)** — Live View becomes the realtime preview surface for the future live-stacking pipeline. User taps "Stack" instead of (or in addition to) Live View; same loop, but each frame is registered + integrated into a running stack; preview shows the integrated result, not the latest frame.
- **Mobile full control** — if demand emerges, ~~promote mobile companion from read-only to full Live View control~~ (superseded by §41 and #1772: phones run Simple Mode).
- **Multi-frame averaging for display** — server-side running average of last N frames for noise-reduced preview (display-only, doesn't change Save Current behavior). Trades latency for visible SNR.
- **Bahtinov mask focus indicator** — automatic detection of Bahtinov mask diffraction pattern with a numeric "focus quality" score on each live frame. Power-user feature; small audience but high value for that audience.

**Not this surface** (per §18.J as amended): native SDK video mode, ROI capture, and SER output live in §77's planetary engine (native SDK path with its own Live-tab mode, §77.4) — Alpaca itself provides no video API, so they never join this Alpaca-side surface.

---

## 65. Image stretching pipeline + preview API

§40.2 generates two JPEG previews per captured FITS using the user's default stretch. This section specs the stretch palette, defaults policy, server-side compute + cache strategy, and the API knobs the client uses to request alternative renderings. All pixel processing happens server-side via OpenCvSharp4 (per §26); the WILMA client receives JPEGs over HTTP and never touches FITS pixels in the initial release (real-time client-side slider deferred — see the `P1`–`P5` issue backlog, see §65.10).

### 65.1 Stretch palette (initial set)

Seven stretch IDs ship in the initial release:

| Stretch ID | Algorithm | Use case |
|---|---|---|
| `auto_stf` | PixInsight-style STF — auto blackpoint/midpoint/whitepoint from histogram median + MAD (Median Absolute Deviation). Adopted defaults: shadows clipping = −2.8 σ_MAD below median, target background = 0.25, highlights clipping = 99.998%. | **Default for Light frames.** General-purpose "make it look good." Matches NINA + PI expectations. |
| `linear` | Raw values clipped at supplied black/white percentiles (defaults: 0.5% / 99.5%) and rescaled to 0–255. | Technical inspection — clipping check, ADU verification, calibration-frame review. **Auto-default for Dark/Bias/Flat** per §65.2. |
| `log` | `log(x − bp + 1)` scaling, then rescale to 0–255. | High-dynamic-range objects (M42 core, globular clusters). |
| `asinh` | Lupton arcsinh: `asinh(beta · (x − bp)) / asinh(beta)`. Default β = 3.0, tunable via `beta` param. | Galaxies + faint nebulae. Well-behaved near zero, less likely to crush shadows than log. Modern preference among PI/Siril users. |
| `sqrt` | Gamma 0.5 after black/white-point clip. | Old-school but still useful for some targets. Cheap to compute. |
| `equalized` | Full histogram equalization. | "What's there?" quick-look pass; ignores absolute brightness. |
| `manual` | User-supplied `blackpoint`, `midpoint`, `whitepoint` (0–1 range). | Power-user override; backs the manual sliders in the frame viewer. |

No per-filter stretch palette in the initial release — stretches are universal across filters. (Per-filter defaults are a different question, addressed in §65.2.)

### 65.2 Defaults policy

Defaults compose as: **(frame-type auto-override) overrides (per-profile default) overrides (request-time `?stretch=` param)**.

- **Per-profile default for Light frames** — single setting in profile, default `auto_stf`. Applies to all filters; no per-filter override in the initial release.
- **Frame-type auto-override (automatic)** — Dark / Bias / Flat frames always render at `linear` regardless of profile default. Histogram games on calibration frames mislead users about clipping, signal-vs-noise, and bias level. No way to disable this auto-override in the initial release (power users can still request `?stretch=` per-request).
- **Per-filter defaults** — explicitly out of scope for the initial release. Profile carries one default for Lights; if the user wants different stretches per filter, they pick per-frame in the viewer. Adds complexity now without proven UX win; reconsider in future if users ask.

Profile schema additions:

```json
{
  "stretch_defaults": {
    "light_default": "auto_stf",
    "manual_default_params": { "blackpoint": 0.02, "midpoint": 0.5, "whitepoint": 0.98 },
    "asinh_default_beta": 3.0,
    "linear_clip_percentiles": [0.005, 0.995]
  }
}
```

### 65.3 Where compute happens

Server-side, on top of OpenCvSharp4 (per §26):

- **Capture-time preview** (`<frame>.preview.jpg`): generated server-side at capture time, using the profile's `light_default` (or frame-type auto-override). Cached on disk alongside the FITS. Always exists for completed frames.
- **Alternative stretches**: server compute on first request, cached at `<frame>.preview.<stretch-id>.jpg` (or `<frame>.preview.manual.<hash-of-params>.jpg` for manual stretch). Subsequent requests serve from cache.
- **Manual stretch sliders (frame viewer)**: each slider drag fires `GET /api/v1/frames/{id}/preview?stretch=manual&blackpoint=...&midpoint=...&whitepoint=...` debounced 200 ms. Server computes + caches; cache key includes the rounded param values (3 decimal places) to bound the cache entry count.
- **Client-side real-time slider (no server round-trip)**: deferred — see the `P1`–`P5` issue backlog (see §65.10). the initial release's 200 ms debounce + LAN-only deployment makes server round-trip adequate for the slider UX.

### 65.4 Cache strategy

Per-frame variant cache:

- **Default cap: 6 variants per frame**, plus the default-stretch preview that always exists.
- **LRU eviction** within a frame when cap is exceeded.
- **Cache cap configurable** via Settings → Image Processing → Preview Cache (range 1–20).
- **Manual-stretch entries** count against the cap but are coalesced by rounded params; rapid slider dragging doesn't blow the cache because near-identical param tuples hash to the same cache key.
- **Thumbnails** (`<frame>.thumb.jpg`) are **default stretch only** — re-stretch on thumbnails is not supported in the initial release (would multiply cache cost for negligible UX gain; frame viewer uses the full preview).
- **Disk overhead estimate**: 6 variants × 3–8 MB ≈ 18–48 MB extra per frame in the worst case (every variant requested). Most frames will have 0–2 alternate variants in practice. USB storage from §29 has plenty of headroom.
- **Eviction policy on storage pressure**: when free space on the configured save path drops below the §29 critical threshold, preview variants (NOT defaults, NOT FITS, NOT thumbnails) evict first as recoverable cache. WS event `frame.preview.variant.evicted` notifies the client so its UI knows to fall back to default if it had been showing an alt.

### 65.5 Batch re-stretch

For "re-stretch entire session in asinh":

- `POST /api/v1/sessions/{id}/restretch` enqueues a background job. Returns 202 + `job_id`.
- Job runs server-side, generating + caching alt-stretch variants for each frame matching the filter (frame_type / filter band).
- WS events report progress: `session.restretch.progress` + `session.restretch.complete` / `session.restretch.failed`.
- Cancellable: `DELETE /api/v1/jobs/{job_id}`.
- Rate-limited to one batch job per profile at a time; second `POST` while a job runs returns 409 with the running job's id.

### 65.6 API extensions to §40.3

Extends the existing `GET /api/v1/frames/{id}/preview` endpoint and adds three new endpoints:

```
GET /api/v1/frames/{id}/preview
  Query params:
    stretch       auto_stf | linear | log | asinh | sqrt | equalized | manual
                  (default: profile's light_default, or frame-type auto-override)
    blackpoint    0.0–1.0    (manual only)
    midpoint      0.0–1.0    (manual only)
    whitepoint    0.0–1.0    (manual only; must satisfy bp < mp < wp)
    beta          > 0        (asinh only; default = profile's asinh_default_beta or 3.0)
    bp_pct, wp_pct 0.0–1.0   (linear only; default = profile's linear_clip_percentiles)

  Responses:
    200 image/jpeg            — cached variant served
    202 Retry-After: 1        — compute queued (batch-job scenario); client retries
    400                       — invalid params (e.g., manual without all three points, bp ≥ wp)
    404                       — frame not found
```

```
GET  /api/v1/profiles/{id}/stretch-defaults    → returns the stretch_defaults block
PATCH /api/v1/profiles/{id}/stretch-defaults   → updates one or more fields
```

```
POST   /api/v1/sessions/{id}/restretch         → enqueue batch job
DELETE /api/v1/jobs/{job_id}                   → cancel batch job
GET    /api/v1/jobs/{job_id}                   → job status
```

```
DELETE /api/v1/frames/{id}/preview/variants    → flush all alt-stretch variants for a frame
                                                  (keeps default + thumb; useful for cache reset)
```

### 65.7 WebSocket events

```json
{ "type": "frame.preview.ready", "payload": { "frame_id": "...", "stretch_id": "auto_stf", "is_default": true } }
{ "type": "frame.preview.variant.ready", "payload": { "frame_id": "...", "stretch_id": "asinh", "params_hash": "..." } }
{ "type": "frame.preview.variant.evicted", "payload": { "frame_id": "...", "stretch_id": "asinh", "reason": "storage_pressure" | "lru_eviction" } }
{ "type": "session.restretch.progress", "payload": { "job_id": "...", "done": 42, "total": 144, "current_frame_id": "..." } }
{ "type": "session.restretch.complete", "payload": { "job_id": "...", "frames_processed": 144, "duration_seconds": 38 } }
{ "type": "session.restretch.failed", "payload": { "job_id": "...", "error": "...", "frames_processed": 42 } }
```

### 65.8 Mobile companion behavior (§41)

§41 (Companion Mode) keeps the sequence editor and templates off phones; the earlier view-only cap on equipment control no longer holds, since a phone runs Simple Mode's Preflight and device windows. Stretching is a **viewing** capability (the underlying FITS is unchanged), so mobile gets the full stretch palette + manual sliders via the same `?stretch=` API. Mobile UX uses tap-to-cycle through the preset stretches and manual sliders that open inline in the Simple Mode panel (no popup, §41.3).

### 65.9 Frame viewer UI integration (§40.5)

The §40.5 frame viewer mockup gets a stretch picker:

```
┌──────────────────────────────────────────────────┐
│  M42_L_2026-05-18T22:14:32_120s.fits      ⭐⭐⭐⭐  │
│  ──────────────────────────────────────────────  │
│                                                  │
│       [full preview image, pinch/scroll to zoom] │
│                                                  │
│  [Stretch: auto_stf ▼]  [⚙ Manual sliders]      │
│  ──────────────────────────────────────────────  │
│  ...metadata...                                  │
│  [Rate]  [Tag]  [Open in App]  [Show in Folder]  │
│  [Download FITS]  [Delete]                       │
└──────────────────────────────────────────────────┘
```

The picker is a popover with the 7 stretch IDs + the current default highlighted. **[⚙ Manual sliders]** expands an inline panel with blackpoint / midpoint / whitepoint sliders + asinh-β input (when `asinh` selected). Slider drags fire the debounced `?stretch=manual` request. "Reset to profile default" button.

### 65.10 Future paths

- **Real-time client-side slider on desktop**: WILMA desktop downloads the full FITS on user-initiated "Power Stretch" mode, parses it with a Dart FITS library, and re-stretches locally on every slider event with no server round-trip. Sub-frame-rate response. Out of scope for the initial release because of FITS-parser dependency + desktop-only execution model.
- **Per-filter stretch defaults**: if users request it, add `per_filter` map to `stretch_defaults` profile block.
- **Color-channel stretching**: for OSC cameras + LRGB composites, independent R/G/B blackpoint/midpoint/whitepoint (PixInsight's screen-color-balance equivalent). ARA stretches the channels uniformly today.
- **STF refinement**: NINA/PI users have tuned shadows/highlights clipping params over time; a future release could expose those as advanced knobs (currently fixed at the PI defaults).
- **GraXpert / starless preview**: starnet-style background extraction as a preview-only filter. Big win for inspecting nebulosity without star clutter, but ships ML model weights (~50 MB) — defer.
- **Per-target preferred stretch**: profile remembers "M31 always looks best at log; M42 at asinh β=4" via the §40.6 Resume Target flow.

### 65.11 §61 search registry entries

Per §0.5 pillar 3 + COMMIT-PR-RULES settings-registry gate. Every stretch knob is registered:

- `image_processing.stretch_default_light` — keywords: `default stretch, light stretch, auto stretch, stf, preview default, image rendering`
- `image_processing.stretch_default_calibration` — keywords: `dark stretch, bias stretch, flat stretch, calibration stretch, linear`
- `image_processing.manual_blackpoint_default` — keywords: `blackpoint, black point, shadows, clipping shadows`
- `image_processing.manual_midpoint_default` — keywords: `midpoint, mid point, gamma, midtone`
- `image_processing.manual_whitepoint_default` — keywords: `whitepoint, white point, highlights, clipping highlights`
- `image_processing.asinh_beta_default` — keywords: `asinh, arcsinh, beta, lupton, faint nebula`
- `image_processing.linear_clip_percentiles` — keywords: `linear clip, percentile clip, blackpoint percentile, whitepoint percentile`
- `image_processing.preview_cache_cap` — keywords: `preview cache, cache size, variants per frame, alt stretches`
- `image_processing.slider_debounce_ms` — keywords: `slider lag, slider responsiveness, debounce, stretch slider speed`
- `image_processing.open_frame_viewer` — keywords: `frame viewer, image viewer, stretch picker, preview options`

### 65.12 Implementation notes

- All stretch algorithms operate on the FITS as float-normalized (0.0–1.0) in OpenCvSharp4. STF auto-params computed from the histogram of a single channel (mono) or luminance (color).
- Manual-stretch param cache key: `sha1(blackpoint_3dp || midpoint_3dp || whitepoint_3dp || asinh_beta_3dp)` truncated to 8 chars.
- Color frames (OSC): preview generation applies STF/log/asinh/etc. to luminance, then re-applies channel ratios. Doesn't re-balance channels (that's future work).
- Saturation handling: in linear mode, saturated pixels (>= whitepoint) render as pure white. In other modes, they render at the algorithm's max output (255 after rescale).
- JPEG quality for alt variants matches §40.2 preview (quality 90).
- Compute budget per alt variant: ~50–200 ms on a Pi 4 for a 16 MP frame; faster on Pi 5. Capture pipeline (§28.5) is not blocked by alt-stretch compute (separate worker pool, lower priority).

---

## 66. Server concurrency model

Per §18.J, ARA's supported workloads are DSO + comet long-exposure capture (30–900 s exposures, occasionally short bursts to 1 s for bright targets or comet cadence). Image processing (FITS atomic-write per §28.7 + default-stretch preview per §65) takes ~1–3 s per frame on a Pi 4. The exposure-vs-processing ratio is therefore 10×–300× in capture's favor — the image processor is never the bottleneck for the supported workflows. This section specs the executor layout that exploits that headroom without over-engineering.

### 66.1 Executor pools

| Pool | Threads | Priority | Notes |
|---|---|---|---|
| **Capture** (per camera) | 1 | High | Latency-sensitive Alpaca state machine + readout. Always-available core. |
| **Image processor** | **1** | Normal | FITS atomic-write + default-stretch preview + thumbnail. Single worker is plenty for 30 s+ exposures; queue handles short-exposure bursts (calibration / comet cadence) without dropping. |
| **Alt-stretch** (§65) | 1 | Low | Handles `?stretch=X` API requests + batch re-stretch jobs. Doesn't compete with capture. |
| **WS broadcast** | 1 async | Normal | Pushes events to the single connected WILMA client (per §27). Per-client bounded send queue prevents memory leaks during disconnect scenarios. |
| **REST handler** | ASP.NET Core pool | Normal | Standard thread pool; sized to leave room for capture. |
| **Backup stream** (§44) | 1 | Lowest | Capture-aware backoff per existing §44.4 (pauses during active integration). |
| **Diagnostics** (§51) | 1 | Low | Best-effort frame analyzer; drops oldest on queue full. |
| **SQLite writer** | 1 | Normal | All writes serialized through a single writer task; reads concurrent via WAL (§28.6). |
| **Notification dispatch** (§46) | 1 async | Normal | Fan-out to WS + sound + persistence. |
| **Stats aggregator** (§50) | 1 | Idle | Runs nightly during astronomical dusk preparation or on-demand. |
| **PHD2 client** (§63) | 1 async | Normal | Persistent TCP socket + JSON-RPC reader. Events flow to WS broadcast. |

mDNS responder runs in `avahi-daemon` (system service, not ARA's concern).

### 66.2 Bounded queues

Bounding exists to prevent memory leaks during edge cases (WILMA disconnects, power user spams alt-stretch requests, USB drive briefly hangs), not to manage steady-state contention.

| Queue | Depth | Drop policy | Rationale |
|---|---|---|---|
| Image processor in-queue | 10 jobs | Block capture (rare) | Plenty for any flats/comet/calibration batch; never fills under DSO workload |
| Alt-stretch in-queue | 8 jobs | Reject API request with 503 + `Retry-After: 5` | Power-user flood protection |
| WS broadcast (per client) | 256 events | Disconnect client + flag for `ws_resume_token` replay (§60) | WILMA disconnect/stall protection |
| Backup stream buffer | 1 frame in flight | Block (pause stream) | Per §44.4 |
| Diagnostics in-queue | 3 frames | Drop oldest + log warning | Diagnostics is best-effort by design (§51) |
| SQLite writer | unbounded | Never drop | Critical path; SQLite is fast with WAL |
| Notification dispatch | 64 notifications | Drop `info` severity first; keep `warning`/`critical`/`urgent` | Storm protection |

### 66.3 Thread priorities

Standard .NET `ThreadPriority` settings on dedicated workers:

- `AboveNormal`: Capture
- `Normal`: Image processor, WS broadcast, REST handler, SQLite writer, notification dispatch, PHD2 client
- `BelowNormal`: Alt-stretch, diagnostics
- `Lowest`: Backup stream
- `Idle`: Stats aggregator

ASP.NET Core's thread pool keeps its own policy; the explicit-priority pools above are dedicated workers outside the pool.

### 66.4 Backpressure events

The only steady-state backpressure path is **image processor → capture**, and it should virtually never fire under normal workloads (DSO 30 s+). When it does fire (storage slow, USB stick instead of SSD, sustained short-exposure burst longer than the queue can hold), the server emits:

```json
{ "type": "capture.backpressure", "payload": { "queue_depth": 10, "queue_max": 10, "exposure_paused_ms": 1850 } }
```

**Silent + WS event only** per the bake decision — no user notification. The System panel in Simple's Preview (§66.7, #1175) shows process figures, not these events; backpressure stays WS-event + log only.

Other backpressure-adjacent events:

```json
{ "type": "storage.slow", "payload": { "fsync_ms": 1450, "threshold_ms": 1000 } }       // sustained fsync > 1s — warning notification, suggests USB SSD upgrade
{ "type": "diagnostics.frame_dropped", "payload": { "frame_id": "...", "reason": "queue_full" } }  // log-only
{ "type": "ws.client_disconnected", "payload": { "reason": "send_queue_full", "resume_token_offered": true } }
```

### 66.5 Memory budget on Pi 4 (4 GB)

Updated 2026-05-23 per §71 Native AOT decision — runtime baseline dropped from ~200 MB (JIT + ICU + full BCL) to ~50 MB (AOT, no JIT, InvariantGlobalization).

| Component | RAM | Notes |
|---|---|---|
| .NET runtime baseline (AOT) | ~50 MB | Native AOT publish per §71; no JIT, no ICU |
| Image processor working set | ~100 MB | 1 worker × FITS + intermediate Mats |
| Image processor queue | ~50 MB | Worst case: 10 jobs × ~5 MB Alpaca readout buffer (FITS itself written via atomic-rename, not held in memory) |
| Alt-stretch working buffers | ~100 MB | OpenCvSharp4 temp Mats |
| SQLite mmap | ~256 MB | Per §28.6 `mmap_size` |
| WS queues | ~10 MB | Bounded per §66.2 |
| PHD2 client | ~10 MB | Lightweight |
| Backup stream | ~50 MB | 1 frame buffered |
| Diagnostics worker | ~50 MB | 1 frame |
| Notification dispatch + REST handlers + logs | ~50 MB | Reduced from ~150 MB under JIT |
| **Estimated peak RSS** | **~600 MB** | Comfortable on 4 GB Pi; ~3.4 GB OS headroom |
| **Estimated idle RSS** | **~50 MB** | Boots and stays small when nothing is happening |

8 GB Pi 4 / Pi 5 has substantial additional comfort; 2 GB SBC variants (some Orange Pi / RockChip) now move from borderline to comfortable — docs/DEPLOY.md still recommends 4 GB minimum for cooler-thermal-stable Pis but 2 GB works in a pinch.

### 66.6 Storage I/O cascade

USB SSD per §29 keeps `fsync` latency to 5–50 ms typical. If USB stick is used despite §29's warning, latencies can climb to 200 ms – 2 s, which propagates:

1. `fsync` latency rises above 1 s → image processor takes longer per job → queue depth rises
2. If queue depth stays > 5 for > 30 s → emit `storage.slow` warning notification ("Storage write speed is slow. Consider upgrading to USB 3.0 SSD.")
3. If queue ever hits 10 → capture backpressure fires (`capture.backpressure` WS event), exposures briefly pause until queue drains

This cascade is self-healing once the user upgrades storage; no permanent damage and no data loss thanks to §28.7's atomic-write pattern.

### 66.7 Telemetry surface

ARA ships **log-only** telemetry today:
- Per-executor queue depth, throughput EWMA, backpressure event count written to the server log every 60 s during active session
- `capture.backpressure`, `storage.slow`, `diagnostics.frame_dropped`, `ws.client_disconnected` WS events for real-time visibility

Since #1175 it also ships `GET /api/v1/server/internal-state` (process memory, GC counts and
total pause, CPU share since the previous read, thread pool, open WebSocket clients, host load
and runtime — sampled on read, nothing in the background). The System panel in Simple's Preview
reads it; the WILMA Stats "Pi performance" section that also did was removed on 2026-12-17. Per-executor queue/throughput figures are still log-only.

It does **not** ship per-executor metrics (queue depth, throughput EWMA, backpressure counts) on that endpoint. Rationale: under DSO workloads the backpressure events fire essentially never, so the operational value of live per-pool figures is low; if a user does hit storage problems, the WS event + log entry is sufficient diagnosis.

### 66.8 Out of initial scope

- Per-executor metrics on `GET /api/v1/server/internal-state` (the process-level figures shipped in #1175; the per-pool ones stay log-only)
- Per-pool runtime tuning via API (`PATCH /api/v1/server/concurrency` to change worker counts on the fly) — fixed at startup in the initial release
- Dynamic priority adjustment under load (e.g., promoting capture to realtime priority on Pi 4 specifically) — fixed priorities
- Hot-reload of executor config without server restart
- High-frame-rate / planetary concurrency model — not part of this executor design; §77's capture engine owns its own two-thread ring/drain model (Alpaca still has no video API, §18.J)

### 66.9 §61 search registry entries

Pool sizes + queue depths are not exposed as user-facing settings in the initial release (fixed at the values above). No registry entries needed; if a future release adds runtime tuning per §66.8, those settings register at that time.

The only related entry needed in the initial release:

- `diagnostics.troubleshoot_storage_slow` — keywords: `storage slow, usb performance, fsync slow, capture pausing, backpressure, slow drive, upgrade ssd`

### 66.10 Performance SLO / latency-budget table (aspirational)

Consolidates targets that exist scattered through the playbook into one reference. Two columns: **baseline target** (what we aim for on a Pi 4; what feels good in a session) and **hard limit** (degraded but acceptable — beyond this number, user experience suffers enough that we should investigate). All measurements are on Pi 4 with USB 3.0 SSD storage and AlpacaBridge + openastro-phd2 colocated unless noted; Pi 5 numbers are typically 1.5–3× better.

In the initial release, these are **aspirational** — no automated gating in CI. Phase 14 may add opt-in perf tests that record measurements without failing the build; a future release may promote specific operations to hard CI gates once we have baseline data. Community contributors and the AI use the table as the design bar: anything materially worse than the target should be investigated; anything worse than the hard limit is a regression and should be fixed before merge.

**HTTP / WebSocket endpoints:**

| Operation | Baseline target | Hard limit | Source / cross-ref |
|---|---|---|---|
| `GET /healthz` response | < 10 ms | 100 ms | §60.8 |
| `GET /readyz` response | < 100 ms | 500 ms | §60.8 |
| `GET /api/v1/server/state` (snapshot) | < 200 ms | 1 s | §60.4 |
| `POST /api/v1/sequences/start` accept | < 50 ms | 200 ms | §38 |
| WebSocket event server → client (LAN, 1 KB JSON) | < 100 ms | 500 ms | §60.9 |
| WebSocket connect + resume replay (100 events) | < 1 s | 5 s | §60.9 |
| Idempotency dedup check (cached) | < 5 ms | 50 ms | §60.5 |

**Image / capture pipeline:**

| Operation | Baseline target | Hard limit | Source / cross-ref |
|---|---|---|---|
| FITS atomic write (16 MP frame, USB 3.0 SSD) | < 200 ms | 1 s | §28.7 |
| Frame → default-stretch preview JPEG (16 MP) | < 500 ms | 2 s | §65 |
| Alt-stretch generation (one variant, 16 MP, Pi 4) | < 200 ms | 2 s | §65, §66.5 |
| Alt-stretch generation (Pi 5) | < 100 ms | 1 s | §65 |
| Diagnostics enrichment per frame (HFR + star count + roundness) | < 300 ms | 1 s | §51 |
| Live View loop cadence (one frame) | 2–4 s | 8 s | §64 |
| Stretch slider debounce (server round-trip) | 200 ms | 500 ms | §65 |

**Equipment + integration:**

| Operation | Baseline target | Hard limit | Source / cross-ref |
|---|---|---|---|
| AlpacaBridge call (typical, LAN-local) | < 100 ms | 1 s | §68 |
| AlpacaBridge handshake on connect | < 200 ms | 2 s | §68.1 |
| PHD2 JSON-RPC roundtrip | < 50 ms | 500 ms | §63 |
| PHD2 connect + initial state sync | < 2 s | 10 s | §63.2 |
| Mount `AbortSlew()` round-trip (Stop Mount) | < 100 ms | 1 s | §57 |
| Camera `AbortExposure()` (Live View stop) | < 100 ms | 500 ms | §64 |
| ASTAP plate solve (1500×1000 px, typical sky) | < 3 s | 10 s | §18.I |
| ASTAP plate solve (full 6000×4000 px, dense field) | < 10 s | 30 s | §18.I |

**Polar alignment + autofocus:**

| Operation | Baseline target | Hard limit | Source / cross-ref |
|---|---|---|---|
| Polar-align loop (capture + solve + display, Pi 5) | < 500 ms | 1 s | §45 |
| Polar-align loop (Pi 4) | < 800 ms | 1.5 s | §45 |
| Smart Focus AF (calibrated, normal seeing) | 30–90 s | 5 min | §59 |
| Classic AF fallback (9-step curve fit) | 3–5 min | 10 min | §59 |
| Smart Focus calibration (per profile, one-time) | ~5 min | 10 min | §59 |

**Server lifecycle:**

| Operation | Baseline target | Hard limit | Source / cross-ref |
|---|---|---|---|
| Server cold boot to `/readyz` 200 | < 5 s | 30 s | §71 (AOT helps), §60.8 |
| EF Core migration (no pending migrations) | < 100 ms | 500 ms | §28.14 |
| EF Core migration (typical small migration) | 1–5 s | 30 s | §28.14 |
| Startup orphan scan (1 GB capture dir) | < 10 s | 60 s | §28.8 |
| Server graceful shutdown (SIGTERM → exit) | < 5 s | 30 s | §28.7, §34.7 |
| Sequence lock heartbeat interval | 30 s | n/a | §34.7 |
| systemd watchdog interval | 30 s ping / 60 s deadline | n/a | §13 |

**Memory / resource (steady-state on Pi 4 4 GB):**

| Metric | Baseline target | Hard limit | Source / cross-ref |
|---|---|---|---|
| Server idle RSS | ~50 MB | 200 MB | §66.5, §71 |
| Server peak RSS (active capture + diagnostics + WS + backup) | ~600 MB | 1.5 GB | §66.5 |
| .deb installed size | ~50 MB | 200 MB | §71 |
| `/var/log/openastroara/` 30-day footprint | 200–500 MB | 3 GB | §29.9 |
| Image processor queue depth | ≤ 5 jobs | 10 jobs (then backpressure) | §66.2 |

**WILMA-side (desktop):**

| Operation | Baseline target | Hard limit | Source / cross-ref |
|---|---|---|---|
| App cold start to "Servers" menu | < 2 s | 10 s | §25 |
| Connect to known server (mDNS cached) | < 1 s | 5 s | §30 |
| §61 ⌘K search response (typing → results) | < 50 ms | 200 ms | §61 |
| Settings panel paint after navigation | < 100 ms | 500 ms | §25 |
| Image library scroll (full thumbnails, 1000 frames) | 60 fps | 30 fps | §40 |

**Methodology:**

- All targets assume a healthy network (LAN < 5 ms RTT), no concurrent OS-level pressure (no `apt upgrade` mid-measurement), and Pi 4 with quality USB 3.0 SSD (per §29 mandatory USB)
- "Hard limit" exceeded → file an issue + add a regression test; treat as a bug
- "Target" exceeded but under hard limit → investigate when convenient; no PR-blocking gate
- Phase 14 testing strategy may add opt-in perf-recording in CI that posts measurements as PR comments without failing the build — gives contributors visibility without nag-blocking

**Future path:**

- Hard CI gates on the highest-leverage targets (`/healthz`, capture accept, WS event latency, polar-align loop)
- Per-Pi-model SLO variants (Pi 5 gets tighter targets; Orange Pi 5 / Rock Pi sensible defaults)
- User-facing "performance health" view in §50 Stats showing rolling p50/p95/p99 against the table
- Telemetry-driven SLO adjustment based on field measurements from opted-in users (per §18.C: local-only by default; a future release may add opt-in upload)

**§61 search registry entries:**

- `monitoring.performance_targets` — keywords: `performance, slo, latency budget, perf target, expected latency, how fast`
- `monitoring.troubleshoot_slow` — keywords: `slow server, slow capture, latency, lag, performance problem, slow pi`

---

## 67. Security model

Decided in ADR 0005. This section is the detail that goes with it.

### 67.1 Threat model

ARA users image from:
- Their own backyard (private LAN, often a single device)
- Remote observatories they own (private LAN, possibly behind a VPN)
- Dark sky party fields (shared LAN with other astrophotographers)

What each threat meets today:

| Threat | Current protection | Notes |
|---|---|---|
| Casual API access on shared LAN | None | Same as Alpaca + ASIAir. Single-client policy (§27) provides session ownership UX but isn't auth. |
| Network sniffing on shared Wi-Fi | None | Same as Alpaca + ASIAir. No TLS in the initial release (§2.3). |
| MITM attacks | None | Same as Alpaca + ASIAir. |
| Accidental reformat / wipe by another user | Label-echo confirmation (§29.1.3) | Destructive ops require typing the drive's exact label — protects against accidents, not malice |
| Malicious binary push to overwrite the server | SHA-256 verification (§33.4) | Binary integrity check is independent of auth; an attacker would need to upload a correctly-hashed binary, which requires already having the binary |

### 67.2 What protections still exist (defense without auth)

Several mechanisms reduce risk regardless of authentication:

- **mDNS discovery is client-initiated** — WILMA discovers servers; the user explicitly picks one. An attacker cannot push unsolicited commands to a WILMA client
- **Single-client policy (§27)** — only one WILMA controls the rig at a time. A second connection prompts the existing user to grant takeover; an opportunistic attacker can't silently snipe the session
- **Confirmation UX on destructive operations** — drive reformat (§29.1.3), polar align changes, emergency stops, sequence aborts all require explicit user actions; an attacker can't trigger them without UI interaction
- **SHA-256 verification on binary updates (§33.4)** — a malicious binary push must produce the correct SHA-256, which requires either possessing the legitimate binary or breaking SHA-256
- **No remote access by default** — ARA binds to LAN interfaces only. Reaching ARA from outside the LAN requires the user to set up port forwarding or VPN themselves
- **Local-logs-only telemetry (§18.C)** — no network calls leave the Pi unprompted; nothing for an attacker to spy on en route

### 67.3 User responsibility (deployment recommendations)

docs/DEPLOY.md (per §34.6) documents:

- **Home network**: trust your own LAN. Standard deployment.
- **Star party / shared LAN**: same posture as ASIAir. Standard deployment is fine. If you want isolation, run the Pi in AP mode (§32.6) so only your devices connect, or use the Pi's Ethernet interface with a dedicated cable.
- **Public Wi-Fi (coffee shop, airport, hotel)**: don't. Image on private networks.
- **Remote observatory access (over internet)**: use a VPN (WireGuard, Tailscale or the router's own). ARA does not plan a remote-access mode (§67.4).

### 67.4 Remote-access mode (not planned)

Not planned: decided in ADR 0005. Encrypted backups (§28.14, #1175) are not built for the same reason.

The design that was deferred here, kept for the record: an opt-in mode with TLS termination (Let's Encrypt or self-signed), token authentication, rate limiting with an optional IP allowlist, bound on a separate interface so LAN access stayed unauthenticated. Other mentions of a "future" or "planned" remote-access mode elsewhere in this playbook describe that shelved design, not a commitment.

### 67.5 What ARA does NOT do (current anti-features)

- **No authentication** — explicitly removed per §67. This is the whole point.
- **No transport encryption** — no TLS today (§2.3); arrives with remote-access mode
- **No audit logging** — events go to log files but aren't designed for security forensics
- **No anti-virus or behavior detection** — out of scope
- **No security scanning of equipment drivers** — ASCOM Alpaca trusts drivers; ARA inherits that
- **No code signing in the initial release** (per §18.F) — ships unsigned for cost reasons

### 67.6 If a security issue is found

Responsible disclosure: private email rather than public GitHub issue. Channel TBD on the OpenAstro wiki (`security@open-astro.dev` placeholder). There is no formal bug bounty.

The §54 bug report flow's redaction list still scrubs hostnames, paths, internal IPs, and any tokens that may exist (in case future deployments do use auth and a user submits a bug report from a remote-access-mode deployment) — defense in depth.

### 67.7 §61 search registry

- `security.deployment_recommendations` — keywords: `security, network safety, star party, public wifi, vpn, remote access, threat model, alpaca security, asiair security`
- `security.no_authentication` — keywords: `auth, authentication, token, password, login, why no password, secure server`
- `security.remote_access_v010` — keywords: `internet access, remote imaging, tls, auth, token, https, over internet, vpn alternative`

---

## 68. AlpacaBridge integration contract

ARA Core depends on [AlpacaBridge](https://github.com/AlpacaBridge) as the canonical equipment hub — it bridges ASCOM COM drivers (Windows) and direct USB drivers to standard ASCOM Alpaca, exposing devices over HTTP that ARA consumes. ARA does NOT re-document the ASCOM Alpaca protocol; for the authoritative protocol reference see [ascom-standards.org/api/](https://ascom-standards.org/api/) and the Alpaca DeviceAPI specification.

This section specs only the AlpacaBridge-specific assumptions ARA makes (handshake, missing-bridge UX, upgrade path) — everything else is "whatever ASCOM Alpaca says."

### 68.1 Handshake (no version gate)

> **Version gate REMOVED** (user decision 2026-06-21; reconciled here 2026-07-09): "Alpaca doesn't
> have a protection layer — it's supposed to be open by default." ASCOM Alpaca has no version
> handshake and AlpacaBridge serves no `/version` endpoint, so the previously-specced probe/gate
> (minimum 1.2.0, warn band, 503 `alpaca_bridge_outdated` block, advisory banner, and the
> `equipment.alpaca_bridge_outdated_warn` WS event) was pure friction and was deleted wholesale —
> probe, handshake service, gate, notifier, client banner/state, connect-path wiring, and all gate
> tests. Equipment connects go straight to the Alpaca client. `alpaca-bridge` remains pinned in the
> .deb's `Recommends` (per §34.2) as the distribution-level compatibility mechanism.

**Handshake on connect** (every time ARA's equipment layer establishes a connection to AlpacaBridge):

1. **Discovery.** Either auto-discover via Alpaca's standard UDP broadcast on port 32227 (default) or use the static address user entered in wizard Screen 2 (§37.3). A clean discovery response — even with zero devices — IS the handshake; reachability is the only gate.
2. **Capability listing.** ARA calls standard Alpaca `GET /management/v1/configureddevices` to learn what devices the bridge exposes. ARA does NOT assume any specific devices are present — per-device capabilities are read from each device's standard Alpaca interface (`CanCool`, `CanSetCCDTemperature`, `CanPark`, etc.). All graceful-degrade behavior is per the ASCOM Alpaca spec, not ARA-specific.

The handshake completes in < 200 ms on a healthy Pi-local AlpacaBridge. Cached for the duration of the session; re-runs on every reconnect.

### 68.2 Missing AlpacaBridge UX

If AlpacaBridge isn't reachable at all (no discovery response, no devices discoverable, connection refused):

- **Wizard Screen 2** (§37.3 — Connect to AlpacaBridge) shows the install command prominently:
  ```
  AlpacaBridge not detected.

  AlpacaBridge is ARA's equipment hub. It should have been installed
  alongside ARA Core via apt. If it wasn't, install it now:

      sudo apt install alpaca-bridge

  Then click [Retry detection].
  ```
- Wizard cannot advance past Screen 2 without a successful handshake. User can [Skip to manual entry] only if they need to point to a non-standard AlpacaBridge install (different host, custom port).
- After first-run setup, if AlpacaBridge goes missing (uninstalled, service stopped), WILMA's Equipment screen shows a critical notification with the same install command + `systemctl status alpaca-bridge` diagnostic snippet.

**Zero devices (#1580).** An AlpacaBridge that answers but has no devices yet is a fresh install: it does not add plugged-in gear on its own, so Retry detection alone cannot help. When the daemon can read the bridge's device catalog (`GET /equipment/alpacabridge/catalog`, API_CONTRACT 2026-11-11), Screen 2 shows the **Add your devices** panel (§76.2) under the detection result. The panel is offered only when that read succeeds, so reachability stays the only gate (§68.1): a non-AlpacaBridge server, or an AlpacaBridge too old to have the catalog, gets today's message with no panel. The missing-bridge panel above is unchanged.

### 68.3 Upgrade path

**Today:** apt-managed. ARA Core's .deb lists `alpaca-bridge` in `Recommends`, so `apt install openastroara-server` pulls it in by default. Updates flow naturally via `sudo apt upgrade`. Subject to the apt-mid-session safety policy in §34.7 — AlpacaBridge restart during a capture is gated by the same lock file mechanism (the sequence.lock check covers any service that integrates with ARA mid-flight).

**Future (ROADMAP):** WILMA-pushed updates per §33.6 — bundled AlpacaBridge binary streamable from WILMA, atomic-swap + rollback, no internet on the Pi required.

### 68.4 §61 search registry entries

- `equipment.alpacabridge.troubleshoot` — keywords: `alpaca bridge missing, equipment not found, alpaca bridge not detected, install alpaca bridge, equipment hub down` (carries the §68.2 guidance: install command, systemctl diagnostic, subnet note, override pointer). The former `equipment.alpacabridge.version` entry is MOOT — the version gate was removed; there is no version to explain.

### 68.5 §14.5 integration test cases (added)

- `alpacabridge_missing_blocks_wizard_advance` — wizard Screen 2 with no AlpacaBridge running → assert [Next] is disabled + install instructions visible
- (The former `alpacabridge_version_below_minimum_blocks_equipment` / `alpacabridge_version_in_warn_band_emits_banner` cases were deleted with the version gate.)

### 68.6 Cross-references

- §2 — target stack lists AlpacaBridge as required dep
- §34.2 — .deb Recommends pulls AlpacaBridge in
- §37.3 — wizard Screen 2 wires the user-visible side of the handshake
- §52 — Alpaca-only commitment (architectural rationale for the dependency)
- §33.6 + ROADMAP — WILMA-push extension
- §34.7 — apt-mid-session safety covers AlpacaBridge restart during sequence

---

## 69. In-app contextual help — tooltip registry

§61 makes settings searchable; this section makes individual *controls* explainable. The two registries are deliberately parallel — same enforcement model, same discoverability pillar (§0.5), distinct domains: §61 answers *"how do I find the setting for X?"*; §69 answers *"what does this control actually do?"*

### 69.1 Scope — what gets a help entry

Help is opt-in per control. The default is **no tooltip** — most controls' labels are self-explanatory and adding ? icons to every field produces visual noise without information value. A help entry is appropriate when:

- The label can't carry the full meaning without becoming verbose ("Pulse guide duration ms" — what's a reasonable value? Why would you change it?)
- The control's effect is non-obvious or has hidden side effects (toggling Smart Focus changes the entire focus pipeline behavior, not just one knob)
- The setting interacts with other settings in ways that aren't visible in the panel
- A novice user would not know whether to enable it
- A power user might want to know the underlying algorithm

A help entry is **not** appropriate when:

- The label is self-explanatory ("Camera connection address" — the field name says it all)
- The setting's effect is fully captured by its current value (a slider showing "Exposure: 60 s" needs no help)
- The control is a display-only status indicator (use a `?`-icon-style affordance only if there's a meaningful explanation; otherwise nothing)

When in doubt: **omit the help entry**. The cost of a missing helpful tooltip is one user reading the wiki; the cost of a help icon on every control is the visual sprawl that NINA suffers from.

### 69.2 Help registry — `lib/help/registry.dart`

Parallel structure to §61's settings registry. Single source of truth for all in-app help content.

```dart
// client/openastroara_client/lib/help/registry.dart

class Help {
  final String key;            // unique identifier, dotted path (mirrors §61 setting IDs where applicable)
  final String title;          // short header for the tooltip + modal
  final String body;           // 1-3 paragraph explanation, Markdown supported
  final String? learnMoreUrl;  // optional deep link to wiki at openastro.net/wiki/...
  final List<String> relatedHelpKeys;  // cross-links to related entries
  final List<String> relatedSettings;  // cross-links into §61 registry by setting ID
}

const Map<String, Help> helpRegistry = {
  'guider.use_advanced_algorithms': Help(
    key: 'guider.use_advanced_algorithms',
    title: 'Advanced guiding algorithms',
    body: '''
When enabled, PHD2 uses the predictive PEC algorithm instead of
the default hysteresis controller. Predictive PEC tracks periodic
error in your mount's worm gear and feeds corrections forward,
reducing RA RMS by 30-60% on mounts with smooth, repeatable PE.

Recommended **on** for: belt-driven mounts, strain-wave mounts after
PEC training, GEMs with characterized periodic error.

Recommended **off** for: mounts you haven't trained, mounts with
stiction or sticking, debugging poor guiding (rule out the algorithm
before tuning it).
''',
    learnMoreUrl: 'wiki/guiding/predictive-pec',
    relatedHelpKeys: ['guider.aggressiveness', 'guider.min_move'],
    relatedSettings: ['guider.aggressiveness_ra', 'guider.aggressiveness_dec'],
  ),

  // ... more entries
};
```

### 69.3 Widget integration

Every Flutter control that carries help references it via `helpKey`:

```dart
SwitchListTile(
  title: const Text('Use advanced guiding algorithms'),
  value: profile.guider.useAdvanced,
  onChanged: (v) => ...,
  secondary: HelpIcon(helpKey: 'guider.use_advanced_algorithms'),
)
```

`HelpIcon` is a reusable widget:

- Renders as a small ⓘ glyph (consistent with §53 a11y's symbol-+-color convention — has a `Semantics(label: 'Help')` wrapper)
- On hover (desktop) or long-press (mobile/touch): shows tooltip with `Help.title` + first sentence of `body`
- On tap/click: opens a modal sheet with full `body` (Markdown rendered), [Learn more] button if `learnMoreUrl` is set, and a "Related" section listing `relatedHelpKeys` and `relatedSettings` as clickable chips (jump to that help entry or deep-link to the setting per §61)
- Modal sheet is dismissible; never blocks
- Modal width caps at 600 px to avoid line-length issues on wide screens

Controls without a `helpKey` render no icon — the default is silence.

### 69.4 Enforcement gate (mirrors COMMIT-PR-RULES.md §61 settings-registry gate)

Same defense-in-depth four layers, applied to the help registry:

**Layer 1 — Local pre-commit hook** (`.husky/pre-commit`):
```bash
node scripts/check-help-registry.mjs --staged
```

The script scans the diff for widgets that use `helpKey:` and verifies each referenced key exists in `lib/help/registry.dart` with non-empty `title` + non-empty `body`. Fails commit on:
- Widget references a `helpKey` that doesn't exist in the registry
- Registry entry has empty `title`, empty `body`, or `body` < 50 chars (too terse to be useful)
- Duplicate `key` across registry entries
- `learnMoreUrl` doesn't start with `wiki/` or `https://openastro.net/`

**Layer 2 — CI check** (GitHub Actions): same script runs against PR diff (on code PRs; docs-only PRs skip it per #1020).

**Layer 3 — PR template checkbox** (`.github/PULL_REQUEST_TEMPLATE.md`):
```markdown
## Help registry (mandatory checkbox if applicable)

- [ ] This PR adds NO new controls that reference helpKey (skip remaining boxes)
- [ ] This PR adds controls with helpKey AND all referenced keys are registered in `lib/help/registry.dart` with meaningful title + body (50+ chars)
- [ ] Body text passes the "novice user reading this would know whether to use the setting" test
- [ ] Cross-links via `relatedHelpKeys` / `relatedSettings` added where applicable
```

**Layer 4 — reviewer focus** (the prompt in `.github/workflows/claude-review.yml`):

The reviewer has no per-repo config file; its rubric lives in the workflow's
prompt. To make help-registry quality a review concern, add to that prompt:

- For `client/openastroara_client/lib/help/registry.dart` — every Help entry
  needs a body that would help a novice decide whether to use the setting. Flag
  entries whose body just restates the label or says "this setting" without
  explaining WHAT it does. A body should explain the effect, the recommendation
  (when to enable, when not to), and any surprising interactions.
- For `client/openastroara_client/lib/screens/**` — for widgets using `helpKey`,
  verify the key exists in the registry. For widgets that don't but would benefit
  (non-obvious effect, novice would be confused), suggest one. Don't suggest help
  entries for obvious labels (e.g. "Camera address" needs none).

(Historical: this layer was originally specified as `path_instructions` in
`.coderabbit.yaml`. CodeRabbit left the org 2026-05-29 and that file is gone —
see COMMIT-PR-RULES.md's reviewer-history table.)

### 69.5 Per-screen "Learn more" link (complementary to per-control help)

**Not built.** No screen has this link; the help in the app is per control (§69.1).

Independent of per-control help, every major screen header includes a single `[Learn more]` link in the top-right:

```
┌──────────────────────────────────────────────────┐
│ Sequencer                       [Learn more ↗]   │
├──────────────────────────────────────────────────┤
│ ... screen content ...                            │
```

This links to the relevant openastro.net wiki section at a per-screen anchor (e.g., `wiki/wilma/sequencer`). For *workflow* and *concept* explanations (what is a meridian flip? why dither? how does session metadata work?) that don't belong attached to any one control. Always opens in the user's default browser via `url_launcher`.

The per-screen link is unconditional and always present; the per-control help icons are opt-in per the §69.1 scope rules.

### 69.6 Coverage during the port itself

Same activation gate as the settings registry per COMMIT-PR-RULES.md:

- Phases 0.5–11 — no Flutter UI yet; rule does not apply
- **Phase 12 — gate is live.** Phase 12 sub-PRs that add controls must register any help they reference
- Phase 12 sub-PR 12h (Settings) is the natural home for the registry's initial bulk-population — every help entry referenced by earlier 12a-12g sub-PRs is consolidated in 12h alongside the §61 registry

### 69.7 §61 search registry entries

The help registry surfaces itself via §61 search (searching for "guiding" should surface both the *setting* and the *help entry*):

- `app.help.search` — keywords: `help, what does this do, explain, learn more, tooltip, how does this work`
- `app.help.disable_tooltips` — keywords: `hide tooltips, disable help icons, less visual clutter, stop popups`

(The `disable_tooltips` setting lets power users globally suppress the ⓘ icons app-wide once they've learned the UI. Persisted in user prefs; defaults to `show`.)

### 69.8 §14.2 widget test cases (added)

- `help_icon_renders_when_helpkey_present`
- `help_icon_absent_when_helpkey_unset`
- `help_modal_opens_on_tap_with_body_content`
- `help_modal_related_chips_navigate_to_settings` — chip click triggers §61 deep-link
- `disable_tooltips_setting_hides_all_icons_globally`

### 69.9 Cross-references

- §0.5 — discoverability pillar (search for settings via §61, explanations via §69, concepts via wiki)
- §25 — visual design (HelpIcon glyph + tooltip styling matches AraColors theme)
- §53 — a11y (HelpIcon has Semantics label; tooltip respects reduce-motion)
- §61 — settings search registry (parallel enforcement model)
- COMMIT-PR-RULES.md — help registry gate parallel to settings registry gate

---

## 70. Profile + sequence sharing between users

Distinct from §43 backup/restore (same-user disaster recovery) and from §38 NINA import (one-time format migration). This is the *"my friend has a similar rig and wants my settings"* flow — peer-to-peer file sharing of templates, not central infrastructure.

§38 already makes sequences shareable by construction (NINA-compatible JSON with no equipment-specific calibration baked in). §70 adds the profile side: an equipment-stripped export format + import flow that walks the recipient through wizard'ing their own gear into the donated template.

ARA ships file-based sharing only today (email, USB stick, Discord attachments) — no central registry, no rating system, no curation. "OpenAstro Hub" is the bigger lift (see the `P1`–`P5` issue backlog).

### 70.1 What gets stripped — the share-vs-backup distinction

| Field | Backup (§43) | Share (§70) | Reason |
|---|---|---|---|
| Profile name | ✓ | ✓ | Donor's name is helpful context ("Bortle 4 wide-field setup") |
| Equipment **types** (camera model, focal length, filter wheel slot count, etc.) | ✓ | ✓ | Recipient needs to know what gear this template was designed for |
| Equipment **UUIDs / serial numbers / Alpaca device IDs** | ✓ | ✗ stripped | Donor's serial numbers don't match recipient's hardware |
| `calibration_state` block (per §30.7) | ✓ | ✗ stripped | Calibration is donor-rig-specific; reusing it on recipient's gear would be actively wrong |
| Filter offsets per-temperature curves | ✓ | ✗ stripped | Filter-stack-specific to donor; recipient must re-derive |
| PHD2 calibration vectors (per §63) | ✓ | ✗ stripped | Mount-specific |
| Dark library references | ✓ | ✗ stripped | Tied to donor's camera + sensor temp history |
| Sky data download manifest (§36 Data Manager state) | ✓ | ✗ stripped | Recipient picks their own surveys based on their FL |
| General settings (dither cadence, AF triggers, meridian-flip timing knobs, safety policy, diagnostic mode, etc.) | ✓ | ✓ | The interesting part of the donation — donor's tuning judgement |
| Sequence templates referenced by profile | ✓ | ✓ (bundled in share file) | Recipient gets the full picture |
| Custom keyboard shortcuts, WILMA UI prefs | ✓ | ✗ stripped | Per-user, not per-rig |
| Notes / comments fields | ✓ | ✓ optional (opt-out at export time) | Donor may have annotated rationale worth sharing |

### 70.2 Share file format — `profile-share-v1`

Bundled JSON with explicit schema versioning per §60-style conventions. Single self-contained file (not a zip — keeps email-attaching friction-free):

```json
{
  "schemaVersion": "profile-share-v1",
  "sharedAt": "2026-06-01T20:14:33Z",
  "sourceAraVersion": "0.0.1-ara.6",
  "donor": {
    "displayName": "Joey's C8 Setup",
    "comment": "Bortle 4 backyard, dew-prone summers"
  },
  "rigDescription": {
    "telescope_type": "SCT",
    "focal_length_mm": 2032,
    "aperture_mm": 203,
    "focal_ratio": 10.0,
    "reducer_in_use": true,
    "effective_focal_length_mm": 1280,
    "camera_make": "ZWO",
    "camera_model": "ASI2600MM Pro",
    "sensor_type": "mono",
    "pixel_size_um": 3.76,
    "has_cooler": true,
    "has_filter_wheel": true,
    "filter_wheel_slots": 7,
    "filter_names": ["L", "R", "G", "B", "Ha", "OIII", "SII"],
    "has_focuser": true,
    "focuser_type": "stepper",
    "has_guider": true,
    "guide_scope_focal_length_mm": 240,
    "mount_class": "GEM"
  },
  "settings": {
    "dither": { ... },
    "autofocus": { ... },
    "meridian_flip": { ... },
    "safety": { ... },
    "diagnostics": { ... }
  },
  "sequence_templates": [
    {
      "name": "LRGB DSO — donor's defaults",
      "schemaVersion": "openastroara-sequence-v1",
      ...
    }
  ]
}
```

Key shape choices:
- **`schemaVersion: "profile-share-v1"`** — distinct from `openastroara-sequence-v1` (§38) and from full-profile backup schema (§43). Import endpoint dispatches by schemaVersion.
- **`rigDescription`** uses *types* and *capabilities*, never serials or driver IDs. Tells the recipient "this template was designed for a 200mm SCT with a cooled mono CMOS" so they can judge applicability.
- **`settings`** is verbatim from the donor's profile, minus all calibration-state blocks (per §30.7's `calibration_state` schema). Everything that's purely user judgement passes through; everything derived from observation / hardware doesn't.
- **`sequence_templates`** bundles any sequence templates the profile references inline, so the recipient gets a complete working template without separate file shuffling. Each is full §38 schema.
- File extension: `.araprofile.json`. Magic prefix in the schemaVersion field makes it unambiguous on import.

### 70.3 Export flow

**WILMA UI:** Profile screen → `[...]` overflow menu → "Share profile (template)":

```
┌─ Share profile: "Joey's C8 Setup" ──────────────┐
│                                                  │
│ This creates a template that strips your        │
│ equipment-specific data so a friend can use it  │
│ as a starting point for their own setup.        │
│                                                  │
│ What's included:                                 │
│   ✓ General settings (dithering, autofocus,    │
│     meridian flip, safety, diagnostics)         │
│   ✓ Rig description (scope type, FL, camera    │
│     model — no serial numbers)                  │
│   ✓ 3 sequence templates                       │
│                                                  │
│ What's stripped:                                 │
│   ✗ Equipment serial numbers + Alpaca IDs      │
│   ✗ Calibration data (focus, guider, filter   │
│     offsets, dark library)                     │
│   ✗ Your sky data downloads                    │
│   ✗ WILMA UI preferences                       │
│                                                  │
│ Optional:                                        │
│   [✓] Include donor name + comment             │
│   Donor display name: [Joey's C8 Setup        ] │
│   Comment (optional):  [Bortle 4 backyard...  ] │
│                                                  │
│              [Cancel]  [Export to file...]      │
└──────────────────────────────────────────────────┘
```

`[Export to file...]` triggers a platform-native save dialog (Flutter `file_picker`) defaulting to `<profile_name>.araprofile.json`. File is written via `POST /api/v1/profiles/{id}/share-export` which returns the rendered JSON (server does the stripping; WILMA just hands it to the file picker). Server logs the export action (donor name + timestamp) at Info level so the donor has a record.

**The "include donor name" toggle:** opt-out for users who want to share anonymously. Defaults checked because attribution is socially useful, but users sharing to public forums may prefer to strip.

### 70.4 Import flow — "wizard the template"

**WILMA UI:** Profiles screen → `[+ New profile]` → option "From shared template":

```
┌─ Import shared profile ────────────────────────┐
│                                                 │
│ Select an .araprofile.json file...             │
│                          [Browse...]            │
└─────────────────────────────────────────────────┘
```

After file selection, the share is parsed + validated server-side via `POST /api/v1/profiles/share-import {file_contents}` which returns a preview:

```
┌─ Imported template: "Joey's C8 Setup" ─────────┐
│                                                 │
│ Shared by: Joey                                 │
│ Note: "Bortle 4 backyard, dew-prone summers"   │
│ Exported: 2026-06-01 from ARA 0.0.1-ara.6      │
│                                                 │
│ ⚠ This is a template, not a complete profile.  │
│   You'll need to wizard your own equipment     │
│   to make it usable.                            │
│                                                 │
│ Original rig:                                   │
│   • Telescope: SCT, 2032 mm @ f/10             │
│     (with reducer: 1280 mm)                     │
│   • Camera: ZWO ASI2600MM Pro (mono)            │
│   • Filter wheel: 7-slot mono (L R G B Ha OIII │
│     SII)                                        │
│   • Mount: GEM                                  │
│                                                 │
│ Your equipment vs. this template:               │
│   Telescope: SCT @ 2032mm vs. yours           │
│              [Compatible — same scope type ✓]  │
│   Camera:    Mono CMOS vs. yours              │
│              [Compatible — same sensor type ✓]  │
│                                                 │
│ Settings to import:                             │
│   ✓ Dither, autofocus, meridian flip, safety,  │
│     diagnostics tuning                          │
│   ✓ 3 sequence templates                       │
│                                                 │
│ Next steps after import:                        │
│   1. Wizard's "Use existing template" path     │
│   2. You fill in your equipment serial         │
│      numbers + Alpaca addresses                 │
│   3. Calibration runs on first session         │
│                                                 │
│           [Cancel]  [Import + start wizard]    │
└─────────────────────────────────────────────────┘
```

**Compatibility check (best-effort).** Server compares the template's `rigDescription` against equipment WILMA has previously seen (any profile this user has set up). For each category (telescope type, camera sensor type, filter wheel slot count, mount class), it emits one of:
- **Compatible ✓** — types match; template should apply cleanly
- **Different ⚠** — types differ but template is still usable; donor's settings may need re-tuning (e.g., SCT vs refractor — focus algorithm choice may differ)
- **Major mismatch ⛔** — fundamental incompatibility (e.g., template designed for mono w/ filter wheel; recipient has OSC and no filter wheel) — settings will import but several will need manual review

The check is informational, never blocking. User decides whether to import.

**`[Import + start wizard]` flow:**
1. Server creates a draft profile from the template's settings, leaves all equipment fields empty
2. WILMA jumps to wizard (§37) at Screen 1 (Welcome) with the draft profile pre-loaded
3. Wizard runs in "use existing template" mode — equipment screens (2–14) ask the user to wire up their gear; settings screens (15–18) show the donor's values pre-filled with a small "from template" badge next to each (user can change before continuing)
4. On wizard completion, profile is saved + calibration_state initialized empty (per §30.7) so first-session-with-this-profile triggers the equipment-change check and runs fresh calibration
5. Donor name + comment surface in the profile metadata sidebar ("Imported from Joey's C8 Setup template — 2026-06-01")

### 70.5 Sequence sharing — already covered, formalize the button

Sequences are portable as-is per §38 (NINA-compatible JSON, no equipment-specific calibration). ARA adds the explicit share affordance:

**Sequencer screen → `[...]` menu:**
- Save sequence
- Save as template
- **Share sequence (.araseq.json)** ← new

`POST /api/v1/sequences/{id}/share-export` returns a self-contained JSON bundling:
- The sequence itself (full §38 schema, `schemaVersion: "openastroara-sequence-v1"`)
- All referenced sequence templates (inlined)
- Donor name + comment (optional, same toggle as profile share)
- Source ARA version

File extension `.araseq.json`. Import goes through the existing §38.4 import endpoint, which already handles equipment-remap + unsupported-instruction warnings — no new flow needed beyond a [Browse for .araseq.json file] entry point in the Sequencer screen.

### 70.6 Future expansion — OpenAstro Hub (deferred)

Per the `P1`–`P5` issue backlog, future releases add central infrastructure:

- **openastro.net/hub/profiles** — browseable catalog of community-shared profile templates with filters (rig class, FL range, sensor type, Bortle target)
- **openastro.net/hub/sequences** — same for sequence templates
- **WILMA browse + import in-app** — Settings → Hub → Browse Templates → preview + one-click import (which then runs the same wizard'ing flow as §70.4)
- **Contributor model** — submitter accounts on openastro.net, moderation, ratings, comment threads, "tested by" badges
- **Curated starter packs** — official "Beginner — small refractor + DSLR", "Intermediate — APO + cooled CMOS", "Advanced — RC + filter wheel + AO unit" templates published by the Open Astro maintainers
- **Hub-side validation** — submissions go through a `validate-share-file` server that enforces schemaVersion + scope-type-coherence + no-PII checks before publishing

The §70 file format (`profile-share-v1`, `araseq.json`) is the on-disk wire format the Hub later wraps in catalog metadata — no breaking changes when the Hub ships.

### 70.7 API + endpoints

| Endpoint | Method | Purpose |
|---|---|---|
| `/api/v1/profiles/{id}/share-export` | POST | Body: `{ include_donor_name: bool, donor_display_name: string?, comment: string? }`. Returns the rendered share JSON (server strips equipment-specific fields). |
| `/api/v1/profiles/share-import` | POST | Body: `{ file_contents: string }`. Parses + validates + returns preview JSON (compatibility check + settings summary). Does NOT create the profile yet — that happens via `share-import/commit`. |
| `/api/v1/profiles/share-import/commit` | POST | Body: `{ preview_id: string }`. Creates the draft profile from the preview, returns the profile ID. WILMA then redirects to wizard. |
| `/api/v1/sequences/{id}/share-export` | POST | Same shape as profile-share, scoped to sequences + their referenced templates. |
| `/api/v1/sequences/share-import` | POST | Existing §38.4 endpoint accepts `.araseq.json` (recognized via schemaVersion field); no new endpoint needed. |

### 70.8 §61 search registry entries

- `profile.share.export` — keywords: `share profile, export template, send to friend, share my setup, donate template, profile template, share rig`
- `profile.share.import` — keywords: `import template, friend's profile, use someone's profile, shared template, .araprofile, import setup`
- `sequence.share.export` — keywords: `share sequence, export sequence, send sequence, .araseq, sequence template share`
- `sequence.share.import` — keywords: `import sequence, friend's sequence, sequence from someone`

### 70.9 §14 test cases

**§14.1 server integration tests:**
- `profile_share_export_strips_calibration_state`
- `profile_share_export_strips_equipment_uuids`
- `profile_share_export_includes_general_settings`
- `profile_share_import_rejects_wrong_schemaVersion`
- `profile_share_import_compatibility_check_flags_mono_to_osc_mismatch`
- `sequence_share_export_bundles_referenced_templates`

**§14.2 widget tests:**
- `share_profile_dialog_shows_strip_summary`
- `share_profile_donor_name_toggle_persists_setting`
- `import_share_preview_renders_compatibility_badges`
- `import_share_commit_redirects_to_wizard_with_draft_profile`

### 70.10 Cross-references

- §30.7 — `calibration_state` block is the canonical list of what gets stripped at export
- §37 — wizard's "use existing template" mode is the import flow's landing destination
- §38 — sequence file format is the basis for sequence sharing
- §43 — backup/restore (same-user disaster recovery — keep distinct from §70's peer sharing)
- the `P1`–`P5` issue backlog — OpenAstro Hub entry
- §61 + §69 — search + help registries surface the share/import affordances
- §67 — security model (no auth in the initial release; share files are user-mediated, no server-to-server trust assumed)

---

## 71. Native AOT compilation — server build mode

The .deb-installed ARA Core server publishes as **.NET Native AOT** (ahead-of-time native code, no JIT, no IL runtime). The decision was made for Pi 4 startup speed + memory headroom — a fully AOT-compiled binary boots in ~100 ms and idles at ~50 MB RSS vs the ~1-2 s startup + ~150-200 MB RSS of a plain JIT publish. On a 4 GB Pi 4 that runs ARA + openastro-phd2 + AlpacaBridge + system services, the headroom matters.

This decision propagates as a constraint discipline across every server-side library choice and every code pattern that touches runtime reflection.

### 71.1 What AOT requires

The `OpenAstroAra.Server.csproj` sets:

```xml
<PropertyGroup>
  <PublishAot>true</PublishAot>
  <InvariantGlobalization>true</InvariantGlobalization>
  <TrimmerSingleWarn>false</TrimmerSingleWarn>
  <SuppressTrimAnalysisWarnings>false</SuppressTrimAnalysisWarnings>
</PropertyGroup>
```

`InvariantGlobalization=true` drops the ICU library (~30 MB savings) — the translated texts are in the client (§18.E), so the server needs no locale-sensitive comparisons. UTC throughout per §31.5 means no timezone math relies on ICU.

**No runtime reflection or code generation.** That rules out:
- `System.Reflection.Emit` (no dynamic IL)
- Reflection-based serialization (must use source-generated `JsonSerializerContext`)
- Reflection-based DI containers (Autofac, Castle.Windsor) — stick with `Microsoft.Extensions.DependencyInjection`
- Reflection-based ORMs that don't have source-gen variants
- Reflection-based validators (FluentValidation's reflection mode — must use compiled validators or hand-written)
- `Activator.CreateInstance(Type)` patterns without `[DynamicallyAccessedMembers]` annotations
- Dynamic assembly loading (rules out the future plugin SDK in its current sketched form — see §71.6)

### 71.2 JSON serialization — source generators everywhere

Every DTO that crosses an API boundary or WS event boundary needs a `[JsonSerializable]` entry in a `JsonSerializerContext`-derived class. ARA Core ships a single root context that aggregates all serializable types:

```csharp
namespace OpenAstroAra.Server.Serialization;

[JsonSourceGenerationOptions(
    WriteIndented = false,
    PropertyNamingPolicy = JsonKnownNamingPolicy.SnakeCaseLower,
    DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull)]
[JsonSerializable(typeof(FrameDto))]
[JsonSerializable(typeof(SessionDto))]
[JsonSerializable(typeof(ProfileDto))]
[JsonSerializable(typeof(EquipmentStateDto))]
[JsonSerializable(typeof(NotificationDto))]
[JsonSerializable(typeof(WsEventEnvelope))]
[JsonSerializable(typeof(ProblemDetails))]  // §60.1 errors
// ... every public DTO
public partial class AraJsonContext : JsonSerializerContext { }
```

Usage in endpoint handlers:

```csharp
app.MapGet("/api/v1/frames/{id}", async (string id, AraDb db) =>
{
    var frame = await db.Frames.FindAsync(id);
    return Results.Json(frame, AraJsonContext.Default.FrameDto);
});
```

Build-time source-gen emits all serialization code; no reflection at runtime. The settings-registry-gate-style enforcement: any DTO returned from an endpoint must have a `[JsonSerializable]` entry, or the build fails (compiler error). No runtime surprise.

**Discipline cost:** every new DTO type touches `AraJsonContext`. ~30 seconds per DTO. Pre-commit gate (per §14.4) scans endpoint return types + verifies they're in the context — fails build before PR if missed.

### 71.3 OpenAPI spec generation — Microsoft.AspNetCore.OpenApi, not Swashbuckle

Swashbuckle (current de-facto Swagger generator) uses runtime reflection over MVC controllers to discover endpoints — incompatible with AOT.

ARA uses **Microsoft.AspNetCore.OpenApi** (built into ASP.NET Core 8+, AOT-compatible) which generates the OpenAPI document at build time via source generators. Swagger UI is served via the lightweight `Scalar.AspNetCore` package (also AOT-friendly) rather than Swashbuckle.UI.

```csharp
builder.Services.AddOpenApi();
// ...
app.MapOpenApi();              // /openapi/v1.json at runtime (cached, AOT-friendly)
app.MapScalarApiReference();   // /api/v1/docs UI
```

Endpoint metadata (descriptions, tags, response shapes) declared inline via `.WithName("GetFrame")`, `.WithDescription("...")`, `.Produces<FrameDto>(200, "application/json")`. §49 Swagger UI conventions carry over; the renderer changes from `swagger-ui` to Scalar's renderer (visually similar, ASCOM-ecosystem-friendly).

**Phase 5 implication:** the OpenAPI generation approach is **code-first via endpoint metadata** — the source code is the source of truth; `openapi.yaml` is the generated artifact (committed for change tracking + Dart client generation; since #1131 regenerated through `OpenApiContractSnapshotTest`, which fails CI when the committed file drifts). Closes Tier-1 gap #3 from the fourth review pass.

### 71.4 EF Core migrations — compiled models + source-gen migrations

§28.14 specs EF Core for SQLite schema management. AOT requires:

```xml
<PackageReference Include="Microsoft.EntityFrameworkCore.Sqlite" />
<PackageReference Include="Microsoft.EntityFrameworkCore.Design" PrivateAssets="all" />
```

`AraDbContext` uses `[DynamicallyAccessedMembers]` annotations on entity types + a **compiled model** generated at build time:

```bash
# Generate compiled model (run after model changes; commit the output)
dotnet ef dbcontext optimize --output-dir CompiledModels --namespace OpenAstroAra.Data.CompiledModels
```

```csharp
public class AraDbContext : DbContext
{
    protected override void OnConfiguring(DbContextOptionsBuilder optionsBuilder)
    {
        optionsBuilder
            .UseModel(AraDbContextModel.Instance)  // compiled-model entry point
            .UseSqlite(connectionString);
    }
}
```

Migrations are still generated via `dotnet ef migrations add` — the migration files are pure C# code (no reflection at runtime). `Database.MigrateAsync()` on startup works under AOT because EF Core's migration runner uses the compiled model + source-gen.

**One subtle gotcha:** EF Core's automatic SQL query translation uses some reflection. For complex LINQ queries, prefer raw SQL via `db.Database.ExecuteSqlRaw` or `db.Frames.FromSql(...)` when the query is hot-path or complex. Simple queries (`db.Frames.Where(f => f.SessionId == id)`) work fine — the AOT toolchain warns about anything it can't translate at compile time.

§28.14 §14.1 test cases extended:
- `migrations_apply_under_aot` — run `dotnet publish -c Release` then `./OpenAstroAra.Server` + verify all migrations apply
- `linq_query_aot_compatible` — every repository method's LINQ verified at compile time via trimmer warnings (CI fails on any new IL2026/IL2104/IL3050 warnings)

### 71.5 Dependency injection + middleware

The built-in `Microsoft.Extensions.DependencyInjection` container is AOT-compatible. No need for Autofac, Castle, SimpleInjector, etc.

Services registered explicitly (no auto-scan-and-register patterns):

```csharp
builder.Services.AddSingleton<IFrameRepository, FrameRepository>();
builder.Services.AddSingleton<ISessionService, SessionService>();
builder.Services.AddScoped<ICaptureOrchestrator, CaptureOrchestrator>();
// ... etc
```

Middleware works normally (AOT-compatible). Hosted services (background workers per §66) work normally.

### 71.6 Plugin SDK (deferred) — AOT constraint propagates

§10 + the `P1`–`P5` issue backlog commit to a plugin SDK. AOT rules out dynamic-load-of-arbitrary-DLLs-at-runtime — `Assembly.Load(string path)` doesn't work in a Native AOT executable.

The plugin design pass (already deferred) must pick an AOT-compatible model:
- **Option A:** plugins as separate processes communicating over a local UNIX socket / named pipe (process boundary; ARA Core stays pure AOT)
- **Option B:** plugins compiled into a per-build "with-plugins" variant — community-contributed plugins go through a curation + per-build-rebuild cycle
- **Option C:** drop dynamic plugins entirely; offer scripting hooks (Lua / Wasm) instead — Wasm runtimes are AOT-compatible and provide sandbox isolation

This decision is captured here as a constraint, deferred to the plugin SDK design session (ROADMAP).

### 71.7 Build pipeline

The Phase 10 publish command (§13) becomes:

```bash
dotnet publish OpenAstroAra.Server \
  -c Release \
  -r linux-arm64 \
  -p:PublishAot=true \
  -p:InvariantGlobalization=true \
  -o ./publish/arm64
```

Cross-compilation from x64 to ARM64 works for AOT via the `Microsoft.DotNet.ILCompiler` cross-targeting package (auto-pulled by `-r linux-arm64`). CI matrix uses Linux ARM64 self-hosted runner OR x64 with QEMU + the cross-toolchain. Build time is ~3-5x longer than plain JIT publish (ILC + linker are slower than CSC) — acceptable given it runs per-tag, not per-commit.

**Pre-PR gate (§14.4)** adds an AOT-warning check: `dotnet publish -p:PublishAot=true` exit 0 + no IL2026/IL2104/IL3050 warnings. Suppressions require `[UnconditionalSuppressMessage]` with justification text — a reviewer concern, added to the rubric in `.github/workflows/claude-review.yml`.

### 71.8 §61 search registry entries

Operational surface for developers + curious users:

- `server.build.aot_mode` — keywords: `aot, native aot, ahead of time compilation, publish mode, build type, server runtime`
- `server.build.troubleshoot_trim_warnings` — keywords: `trim warning, aot warning, IL2026, IL3050, dynamicallyaccessedmembers, reflection error`

### 71.9 Cross-references — sections updated by this decision

- **§2** target stack — note "PublishAot=true" added to "Hosting" row
- **§5** Phase 1 — .NET 10 bump includes AOT-mode setup (Phase 0.5p / Phase 1 absorbed per §3)
- **§10 / §13** publish commands — add `-p:PublishAot=true -p:InvariantGlobalization=true`
- **§14.4** pre-PR gate — add AOT publish + warning check
- **§28.14** EF Core migrations — compiled-model requirement (subsection added per §71.4)
- **§49** Swagger UI — replace Swashbuckle with Microsoft.AspNetCore.OpenApi + Scalar.AspNetCore
- **§60** API conventions — OpenAPI generation mode (code-first via endpoint metadata; spec is a generated artifact)
- **§66** server concurrency — RSS budget revised: ~50 MB idle (was implicit ~150 MB), ~600 MB peak (was ~1 GB) — even more headroom on Pi 4
- **§10 / ROADMAP** plugin SDK — AOT constraints propagate (§71.6)

---

## 72. FITS library — P/Invoke wrap of cfitsio

ARA Core reads and writes FITS files via P/Invoke into **CFITSIO** ([heasarc.gsfc.nasa.gov/fitsio/](https://heasarc.gsfc.nasa.gov/fitsio/)), NASA's reference C implementation. Chosen for correctness — CFITSIO is the de-facto correct FITS implementation, used by every major astronomy tool. Tradeoffs: native dependency adds distribution + dev-setup steps; P/Invoke layer needs maintenance.

### 72.1 Why cfitsio over alternatives

| Option | Rejected because |
|---|---|
| In-house minimal writer | We'd own correctness for FITS header conventions, integer/float bytewidth handling, BSCALE/BZERO scaling, COMMENT/HISTORY card formatting. Downstream tools (PixInsight, Siril, Astrobin) have hard expectations; getting a corner case wrong silently corrupts data. CFITSIO has 30 years of validation against these. |
| nom.tam.fits port | 2-3 weeks of Phase 6/7 work for a comprehensive library where we'd use ~10%. Ongoing maintenance to track Java upstream. |
| CSharpFITS package | Last upstream commit ~2018; AOT compatibility unverified; .NET 10 compatibility unverified. Risk of discovering blockers late in Phase 6. |

### 72.2 Distribution

**Pi (.deb path):** add `libcfitsio10` to `Depends` in §34.2:

```
Depends: libc6 (>= 2.38), libgcc-s1, libstdc++6, libcfitsio10, exfatprogs, polkitd, curl
```

`libcfitsio10` ships in Debian Trixie's repos — `apt install` pulls it transparently. No build step required on the Pi.

**Dev machines (Linux/macOS/Windows):**

- **Linux dev:** `sudo apt install libcfitsio10` (Debian/Ubuntu) or distro equivalent — the runtime package is enough since the resolver in §72.3 handles the versioned soname, and it keeps a dev box identical to the SBC. `libcfitsio-dev` also works. CFITSIO version 4.x+.
- **macOS dev:** `brew install cfitsio` — installs to `/opt/homebrew/lib/libcfitsio.dylib` (Apple Silicon) or `/usr/local/lib/libcfitsio.dylib` (Intel).
- **Windows dev:** vcpkg recommended (`vcpkg install cfitsio:x64-windows`) or pre-built binary from heasarc. Set `OPENASTROARA_CFITSIO_PATH` to the full path of `cfitsio.dll`; the resolver tries it before the default search (§72.3). It works the same on Linux/macOS for a library outside the loader path.

docs/DEPLOY.md adds a "Development setup" section listing platform-specific install commands. README's developer-onboarding section links to it.

**CI matrix (per §14.3):** every runner (Linux x64, Linux ARM64, macOS, Windows) installs cfitsio in the setup step. Add to `.github/workflows/ci.yml`:

```yaml
- name: Install CFITSIO (Linux)
  if: runner.os == 'Linux'
  run: sudo apt-get install -y libcfitsio10   # runtime package only, same as the .deb's Depends
- name: Install CFITSIO (macOS)
  if: runner.os == 'macOS'
  run: brew install cfitsio
- name: Install CFITSIO (Windows)
  if: runner.os == 'Windows'
  run: vcpkg install cfitsio:x64-windows
```

### 72.3 P/Invoke wrapper layer

`src/OpenAstroAra.Image/Fits/` holds the wrapper. Uses `[LibraryImport]` source generators (AOT-compatible per §71):

```csharp
// src/OpenAstroAra.Image/Fits/CFitsIO.cs
using System.Runtime.InteropServices;

namespace OpenAstroAra.Image.Fits;

internal static partial class CFitsIO
{
    private const string LibraryName = "cfitsio";

    // The disk-file entry points take the name literally. ffinit/ffopen parse CFITSIO's
    // extended filename syntax, so a target name in the path ("Lion Nebula (Sh2-132)")
    // reads as a template or HDU filter and the create fails (status 105/366).
    [LibraryImport(LibraryName, EntryPoint = "ffdkinit", StringMarshalling = StringMarshalling.Utf8)]
    internal static partial int CreateFile(out IntPtr fptr, string filename, out int status);

    [LibraryImport(LibraryName, EntryPoint = "ffdkopn", StringMarshalling = StringMarshalling.Utf8)]
    internal static partial int OpenFile(out IntPtr fptr, string filename, int mode, out int status);

    [LibraryImport(LibraryName, EntryPoint = "ffclos")]
    internal static partial int CloseFile(IntPtr fptr, out int status);

    [LibraryImport(LibraryName, EntryPoint = "ffcrim")]
    internal static partial int CreateImage(IntPtr fptr, int bitpix, int naxis, long[] naxes, out int status);

    [LibraryImport(LibraryName, EntryPoint = "ffppx")]
    internal static partial int WritePixels(IntPtr fptr, int datatype, long[] firstpix, long nelements, IntPtr buffer, out int status);

    [LibraryImport(LibraryName, EntryPoint = "ffpky", StringMarshalling = StringMarshalling.Utf8)]
    internal static partial int WriteKey(IntPtr fptr, int datatype, string keyname, IntPtr value, string comment, out int status);

    // ~20-25 functions total; the subset ARA actually uses
}
```

Platform-specific name resolution. The runtime probes only the **bare** name
(`libcfitsio.so` / `libcfitsio.dylib` / `cfitsio.dll`); it never appends a
version suffix. On Linux the bare `libcfitsio.so` symlink comes from
`libcfitsio-dev`, which a production SBC never has: the runtime package
`libcfitsio10` installs `libcfitsio.so.10` only, so a stock `.deb` install
failed every capture with `DllNotFoundException` until 2026-09-27. `CFitsIO`
therefore registers a `DllImportResolver` (`CFitsIOResolver`) that tries, in order:
1. `OPENASTROARA_CFITSIO_PATH`, when set: the full path to the library file (e.g. `C:\vcpkg\installed\x64-windows\bin\cfitsio.dll`). If it doesn't load, resolution carries on: the boot log warns when a fallback loads instead, and when nothing loads the Error line lists the path under `Tried:`.
2. The runtime's default probe of the bare name (`libcfitsio.so` / `libcfitsio.dylib` / `cfitsio.dll`).
3. The ABI 10 versioned soname: `libcfitsio.so.10` on Linux, `libcfitsio.10.dylib` on macOS, none on Windows. ABI 9 (CFITSIO 3.49 to 4.0: Debian 11, Ubuntu 22.04) is not tried; those distros are not targets. On Apple Silicon the dylib name rarely fires, because a bare `dlopen` searches only the DYLD fallback paths and not `/opt/homebrew/lib`; the working mac path is the `CopyLibCfitsioMacOS` build target that stages the dylib next to the binary (docs/RUNNING.md).

The fallback is not redundant with the assembly-level `DefaultDllImportSearchPaths`
attribute; removing it reintroduces the Pi capture failure.

Boot probe (#1120): the daemon calls `FitsLibraryProbe.Probe()` at startup, before it accepts requests, and logs the outcome. Success is an Information line naming the candidate that loaded (`CFITSIO loaded from libcfitsio.so.10`). A set `OPENASTROARA_CFITSIO_PATH` that did not load is a Warning even when a fallback did. When nothing loads it logs an Error, `Cannot load libcfitsio. Install via: sudo apt install libcfitsio10. Tried: <every candidate>. … Loader: <runtime message>` (platform-equivalent hint on macOS/Windows), and keeps running: equipment, planning and the client still work, and captures fail at the FITS write until the library is installed.

### 72.4 Managed wrapper layer

Above the raw P/Invoke, a typed managed API ARA code uses:

```csharp
// src/OpenAstroAra.Image/Fits/FitsImage.cs
namespace OpenAstroAra.Image.Fits;

public sealed class FitsImage : IDisposable
{
    public static FitsImage Create(string path, int width, int height, FitsBitDepth bitDepth) { ... }
    public static FitsImage Open(string path, FitsOpenMode mode = FitsOpenMode.ReadOnly) { ... }

    public IReadOnlyDictionary<string, FitsHeaderValue> Headers { get; }
    public void SetHeader(string key, object value, string? comment = null);

    public void WriteImageData(ReadOnlySpan<ushort> data);  // 16-bit data path
    public void WriteImageData(ReadOnlySpan<float> data);   // float path
    public ushort[] ReadImageData16();
    public float[] ReadImageDataFloat();

    public void Dispose();  // closes file handle
}
```

All ARA capture / library / diagnostic code uses `FitsImage` — never raw P/Invoke directly. Keeps the surface clean + testable + lets us swap the underlying library later if needed (e.g., move to in-house if cfitsio P/Invoke proves problematic).

### 72.5 Atomic write integration (§28.7)

`FitsImage.Create()` writes to `<path>.tmp` internally; `Dispose()` flushes + closes + atomically renames to the final path + fsyncs the directory. The §28.7 atomic-write pipeline is implemented inside `FitsImage` rather than scattered across call sites — guarantees no torn FITS under the real name even if callers forget the pattern.

```csharp
using (var fits = FitsImage.Create(framePath, w, h, FitsBitDepth.UnsignedInt16))
{
    fits.SetHeader("EXPOSURE", exposureSeconds, "Exposure time in seconds");
    fits.SetHeader("CCD-TEMP", sensorTemp, "CCD temperature (C)");
    fits.SetHeader("INSTRUME", cameraName, "Camera model");
    fits.WriteImageData(pixelBuffer);
}
// Dispose() runs atomic rename + fsync; if any step throws, .tmp is cleaned up
```

### 72.6 NINA-compatible header tags

ARA writes the same FITS header tags NINA writes, so downstream tools that recognize NINA's conventions (PixInsight scripts, Astrobin upload, Siril metadata extraction) work transparently with ARA-produced files. `AraFitsTags.cs` holds the canonical list inherited from NINA's `FitsHeader.cs` — equivalent to §17.2 fork hygiene (preserve NINA's externally-visible conventions for downstream tool compatibility).

### 72.7 §14 test cases

**§14.1 server integration tests:**
- `cfitsio_loads_on_startup` — assert `LoadLibrary` succeeds; fails with clear error on missing lib
- `fits_create_writes_valid_file_per_pixinsight_round_trip` — write FITS via ARA, read back via reference Python `astropy.io.fits`, assert all headers + pixel data match
- `fits_atomic_write_no_torn_file_on_crash` — start a FITS write, kill the process mid-write, assert no file appears under the real name (only `.tmp` remains, cleanup by §28.8 orphan scan)
- `fits_headers_preserve_nina_conventions` — fixture FITS from NINA, read via ARA, assert all standard tags (DATE-OBS, EXPOSURE, CCD-TEMP, INSTRUME, etc.) preserve verbatim

### 72.8 §61 search registry entries

- `image.fits.library` — keywords: `fits library, cfitsio, fits writer, fits reader, fits format`
- `image.fits.troubleshoot_missing_cfitsio` — keywords: `cfitsio not found, libcfitsio missing, cfitsio install, fits library not loaded`

### 72.9 Cross-references

- §17.2 — fork hygiene (NINA-compatible FITS conventions preserved for downstream tool compatibility)
- §28.7 — atomic FITS write pipeline (implemented inside `FitsImage`)
- §28.8 — startup orphan scan (cleans up stale `.tmp` files)
- §34.2 — .deb Depends adds `libcfitsio10`
- §40 — image library reads FITS via `FitsImage.Open`
- §51 — diagnostics enrichment writes additional header tags via `FitsImage.SetHeader`
- §65 — image stretching reads pixel data via `FitsImage.ReadImageData*`
- §71 — AOT compatibility maintained via `[LibraryImport]` source generators

---

## 73. Exception handling strategy

§60.1 specs the wire-format for errors (RFC 7807 problem+json). This section specs the in-process handling that produces those responses: middleware, exception taxonomy, Serilog enrichment, and background-worker conventions.

### 73.1 ASP.NET Core middleware-based handling

`Program.cs` registers global exception handling via the modern `IExceptionHandler` pattern (built into ASP.NET Core 8+, AOT-compatible per §71):

```csharp
builder.Services.AddExceptionHandler<AraExceptionHandler>();
builder.Services.AddProblemDetails();  // wires problem+json content negotiation
// ...
app.UseExceptionHandler();
app.UseStatusCodePages();              // 404/405/etc. also get problem+json
```

`AraExceptionHandler` implements `IExceptionHandler.TryHandleAsync` — translates exceptions into `ProblemDetails` per §60.1 + extension fields, returns `true` to short-circuit the pipeline. The middleware catches **every** unhandled exception from endpoint handlers + middleware below it; endpoints don't need their own try/catch unless they have a specific reason to translate a domain error.

### 73.2 Exception taxonomy

ARA Core defines a small set of domain exception types that map cleanly to HTTP status codes. All inherit from `AraException` (base type carrying problem+json `type` URI + `title` + extension fields):

| Exception type | HTTP status | When to throw |
|---|---|---|
| `AraValidationException` | 422 | Request body / params fail validation (`errors` map keyed by JSON-pointer per §60.1) |
| `AraNotFoundException` | 404 | Referenced resource (frame, sequence, profile, session, target ID) doesn't exist |
| `AraConflictException` | 409 | State conflict (sequence already running, idempotency-key collision, equipment-change conflict) |
| `AraPreconditionFailedException` | 412 | Precondition header check failed |
| `AraServiceUnavailableException` | 503 | Equipment disconnected / AlpacaBridge unreachable / dependent service down (per §68 / §42) |
| `AraGoneException` | 410 | Deprecated v1 endpoint past sunset (per §60.8.1) |
| `AraRateLimitedException` | 429 | Rate limit exceeded (future remote-access mode only — ARA doesn't rate-limit today per §60.6) |
| **Any other `Exception`** | 500 | Unhandled / unexpected — middleware logs as critical + returns generic problem+json without leaking exception details to client |

All domain exception types live in `OpenAstroAra.Server.Contracts/Exceptions/`. Each carries the `problem+json type URI` + `title` constants — the middleware just calls `ex.ToProblemDetails()` to construct the response.

**Endpoint usage:**

```csharp
app.MapPost("/api/v1/sequences/{id}/start", async (string id, SequenceStartRequestDto req, ISequenceService svc, CancellationToken ct) =>
{
    // No try/catch — let middleware handle anything thrown
    var state = await svc.StartAsync(id, req, ct);
    return Results.Ok(state, AraJsonContext.Default.SequenceRunStateDto);
})
.WithName("StartSequence")
.Produces<SequenceRunStateDto>(200)
.ProducesProblem(404)
.ProducesProblem(409)
.ProducesProblem(422);
```

Service layer throws the right domain exception (e.g., `throw new AraConflictException("Sequence already running", "sequence_already_running")`); middleware translates.

### 73.3 Serilog structured-exception logging

Serilog (already in §2 stack) handles structured logging including exception serialization. Pi-side logs go to `/var/log/openastroara/` per §29.9; structured fields enable jq/grep filtering.

**Per-exception log structure:**

```json
{
  "@t": "2026-05-23T19:14:33.123Z",
  "@l": "Error",
  "@mt": "Unhandled {ExceptionType} on {RequestMethod} {RequestPath}",
  "@x": "<full exception with stack>",
  "ExceptionType": "AraNotFoundException",
  "RequestMethod": "POST",
  "RequestPath": "/api/v1/sequences/abc-123/start",
  "CorrelationId": "01H8K3X9...",
  "ClientIp": "192.168.1.50",
  "UserAgent": "OpenAstroAra-WILMA/0.0.1-ara.6 (macOS)",
  "DurationMs": 142
}
```

**Correlation ID** is sourced from the W3C `traceparent` header if present, else generated by the server at request entry (ULID format for monotonic IDs). Propagates through:
- HTTP response header `X-Correlation-Id: <id>` on every response (including errors)
- All log lines emitted during the request (via Serilog's `LogContext.PushProperty("CorrelationId", id)`)
- WebSocket events emitted as a side-effect of the request (in the event envelope's `correlation_id` field)
- Bug report zip (§54) captures recent correlation IDs so users + maintainers can cross-reference WILMA-side errors with server logs

**Enricher chain:**

```csharp
builder.Host.UseSerilog((ctx, cfg) => cfg
    .Enrich.FromLogContext()
    .Enrich.WithProperty("Application", "OpenAstroAra.Server")
    .Enrich.WithProperty("Version", AssemblyVersion)
    .Enrich.With<CorrelationIdEnricher>()
    .Enrich.With<ClientIpEnricher>()        // LAN-only per §67
    .WriteTo.Console()                       // journald per §13
    .WriteTo.File("/var/log/openastroara/ara-.log",
        rollingInterval: RollingInterval.Day,
        fileSizeLimitBytes: 100 * 1024 * 1024,
        retainedFileCountLimit: 30,
        formatter: new Serilog.Formatting.Json.JsonFormatter()));
```

**Log levels:**

| Level | When |
|---|---|
| `Verbose` | Per-frame diagnostic noise; off by default; on under `OPENASTROARA_LOG_LEVEL=Verbose` |
| `Debug` | Capture pipeline state transitions, equipment polls; on in dev; off in production .deb |
| `Information` | Sequence start/stop, equipment connect/disconnect, profile load, request entry/exit with timing |
| `Warning` | Recoverable issues — retry attempts, deprecated API use, capacity warnings, simulator detected (dev only), pre-restart deferral per §34.7 |
| `Error` | Unhandled exceptions at endpoint boundary, equipment connection failures after exhausted retries, sequence aborts due to faults, cfitsio missing at boot (the daemon keeps running; §72.3) |
| `Fatal` | Startup failures preventing service from accepting connections — DB migration aborted (a missing or read-only store is never `Fatal`: the daemon starts storage-less per §28.8, logging `Information`, `Debug` or `Warning` by case, and the §29 gate refuses capture into an unmounted store) |

Production .deb defaults to `Information` minimum. Log pressure handling per §29.9 downgrades to `Warning` under disk pressure.

### 73.4 Background worker exception handling

`§66` worker pools (image processor, alt-stretch, diagnostics, backup stream, notification dispatcher, etc.) wrap each iteration body in try/catch so a per-iteration failure doesn't crash the worker:

```csharp
public sealed class ImageProcessorWorker : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                var job = await _queue.DequeueAsync(stoppingToken);
                await ProcessFrameAsync(job, stoppingToken);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                // Graceful shutdown — break the loop
                break;
            }
            catch (Exception ex)
            {
                _logger.LogError(ex,
                    "Image processor worker iteration failed for job {JobId}; continuing", job?.Id);
                // Continue to next iteration; don't crash the worker
            }
        }
    }
}
```

**Crash-vs-continue policy:** workers ALWAYS continue on per-iteration exceptions in the initial release (resilience over loud failure). The exception is logged at Error level; if the same exception type recurs > 10× per minute on the same worker, a `worker.repeated_failure` WS event fires (severity: warning) so the user knows something is wrong even though the worker is still "running".

systemd watchdog (per §13) is the safety net if a worker locks up entirely — at the 45 s last-tick-stale threshold, the heartbeat skips its ping, systemd kills + restarts the whole daemon. Workers' loops update a per-worker last-tick timestamp every iteration.

### 73.5 NINA inherited code — exception translation

Inherited NINA service code may throw exception types we don't want to surface as-is (their messages reference NINA-specific concepts, contain WPF-thread context, etc.). The pattern:

- Service-layer wrappers around NINA code catch the inherited exception + translate to an `Ara*Exception` with a friendly message
- Stack traces preserved (`throw new AraConflictException(..., innerException: nina_ex)`) so debug context isn't lost
- Endpoint-layer code only ever sees `Ara*` exception types

Phase 6-9 implementation per §10.6-§10.9 specs which NINA service per row gets wrapped; wrapping = adding an `OpenAstroAra.Server/Services/*Service.cs` adapter that translates exceptions.

### 73.6 What NOT to do

- **Don't** swallow exceptions with empty catch blocks. Every catch logs OR rethrows OR translates.
- **Don't** catch `Exception` in endpoints. Let middleware handle. Only catch in workers (per §73.4) and in service-layer translation (per §73.5).
- **Don't** put try/catch around DI resolution / startup. If DI fails, the server should crash hard and systemd's restart loop logs it loudly.
- **Don't** include exception stack traces in problem+json responses sent to the client. The `detail` field is for human-readable messages; correlation ID is how the user + maintainer cross-reference to logs.
- **Don't** use exceptions for control flow (e.g., `try { Parse... } catch { return default }`). Performance hit + clutters logs.

### 73.7 §14 test cases

**§14.1 server integration tests:**

- `unhandled_endpoint_exception_returns_500_problem_json_with_correlation_id`
- `validation_exception_returns_422_with_errors_map_per_60.1`
- `not_found_returns_404_problem_json`
- `conflict_exception_returns_409_with_code_extension`
- `correlation_id_from_traceparent_header_propagates_to_log_lines`
- `correlation_id_generated_when_traceparent_absent`
- `background_worker_exception_logged_but_worker_continues_processing`
- `repeated_worker_failures_emit_worker_repeated_failure_ws_event`
- `exception_stack_trace_does_not_leak_to_client_response`

### 73.8 §61 search registry entries

- `monitoring.correlation_ids` — keywords: `correlation id, trace id, request id, error correlation, debugging, log correlation`
- `monitoring.error_responses` — keywords: `error response, error format, problem json, problem+json, RFC 7807`

### 73.9 Cross-references

- §60.1 — RFC 7807 wire format (this section specs how exceptions become §60.1 responses)
- §29.9 — log rotation + pressure handling (downgrades log level under disk pressure)
- §54 — bug report zip captures correlation IDs
- §60.9 — WS event envelope includes correlation_id field for side-effect events
- §66 — background worker pools use the §73.4 exception-handling pattern
- §13 — systemd watchdog is the safety net for fully-stuck workers
- §71 — `IExceptionHandler` pattern is AOT-compatible (built-in, no reflection)

---

## 74. Contributor / dev-onboarding doc spec

CONTRIBUTING.md is in the post-Phase-15 documentation queue (§55 + post-port doc list). This section specs what it must cover so the AI's Phase 15 doc-writing pass produces a complete, usable onboarding guide rather than a generic placeholder.

ARA's tech stack — .NET 10 Native AOT (§71) + Flutter (§12) + cfitsio via P/Invoke (§72) + ASTAP external process (§18.I) + Alpaca simulators (§14.5) — is wider than a typical hobby astronomy project. Without a clear onboarding doc, contributors hit dep-install friction in their first hour and bounce.

### 74.1 Required CONTRIBUTING.md sections

**1. Prerequisites per OS** — concrete commands for each:

- **macOS** (Apple Silicon primary, Intel supported):
  ```
  # .NET 11 SDK plus the .NET 10 runtime (projects target net10.0)
  brew install --cask dotnet-sdk
  # then the ASP.NET Core Runtime 10 installer from dot.net
  # OR both from Microsoft's installers on dot.net

  # Flutter at the pinned version (per §12.1). NOT `brew install --cask
  # flutter` — that tracks latest stable and drifts off the pin.
  git clone https://github.com/flutter/flutter.git -b "$(cat client/openastroara_client/.flutter-version)" ~/development/flutter
  export PATH="$HOME/development/flutter/bin:$PATH"

  # CFITSIO (per §72.2)
  brew install cfitsio

  # ASTAP (per §18.I)
  # Download from astap.nl, install into /Applications/ASTAP.app
  ```

- **Linux (Debian/Ubuntu)** — primary dev environment matching production:
  ```
  # .NET 11 SDK plus the .NET 10 runtime (projects target net10.0)
  curl -sSL https://dot.net/install.sh | bash -s -- --channel 11.0
  curl -sSL https://dot.net/install.sh | bash -s -- --channel 10.0 --runtime aspnetcore

  # Flutter at the pinned version — see docs/RUNNING.md
  git clone https://github.com/flutter/flutter.git -b "$(cat client/openastroara_client/.flutter-version)" ~/development/flutter
  export PATH="$HOME/development/flutter/bin:$PATH"

  # CFITSIO + ASTAP (runtime package only, same as the .deb's Depends; see §72.2)
  sudo apt install libcfitsio10 astap
  ```

- **Windows** — secondary; works but less tested:
  ```
  # .NET 11 SDK plus the .NET 10 runtime (projects target net10.0)
  winget install Microsoft.DotNet.SDK.11
  winget install Microsoft.DotNet.AspNetCore.10
  # OR choco install dotnet-sdk

  # Flutter
  choco install flutter

  # CFITSIO
  vcpkg install cfitsio:x64-windows
  # set OPENASTROARA_CFITSIO_PATH to the full path of cfitsio.dll (§72.3)

  # ASTAP
  # Download installer from astap.nl
  ```

**2. Bootstrap script** — `scripts/bootstrap-dev.sh` (also called by §14.4 pre-PR gate's first run):
- Detects OS + installs missing deps via OS package manager
- Pulls Alpaca simulators per §14.5.1 (SHA-256 checksum verification)
- Pulls test fixtures
- Runs `dotnet restore` + `flutter pub get` + `dart run build_runner build` for codegen
- Verifies build succeeds: `dotnet build` + `flutter build linux` (or platform native)
- Outputs a "✓ Ready to develop" summary OR explicit per-failure remediation steps

**3. Build verification** — quick smoke commands to confirm setup:
```
dotnet build OpenAstroAra.sln -c Debug
cd client/openastroara_client && flutter test test/    # widget tests
cd client/openastroara_client && flutter build linux   # or macos/windows
```

**4. Running tests** — per §14 layer breakdown:
- Server unit + integration: `dotnet test OpenAstroAra.sln`
- Server E2E smoke (§14.9): `./scripts/run-e2e.sh` (starts sims + server + runs Flutter integration tests)
- Flutter widget: `cd client/openastroara_client && flutter test test/`
- Flutter integration with mocked server: `flutter test integration_test/mocked/`
- Coverage report: `./scripts/coverage-report.sh`

**5. Running simulators locally** — for dev work without real hardware:
- Alpaca simulators: `./scripts/start-sims.sh` (binds standard ports per §14.5.1)
- PHD2 simulator: `./scripts/start-phd2-sim.sh` (headless via xvfb-run)
- Combined: `./scripts/start-dev-env.sh` (starts sims + PHD2 + server; tears down on Ctrl+C)

**6. IDE configuration** — recommended setups:
- **VS Code**: bundled `.vscode/extensions.json` recommends C# Dev Kit + Flutter + GitLens; `.vscode/settings.json` (committed) sets format-on-save + omnisharp config
- **JetBrains Rider**: open `OpenAstroAra.sln`; install Flutter plugin from JetBrains Marketplace; recommended Rider settings exported in `design/rider-settings.zip`
- **Cursor / Windsurf**: VS Code config works; bundled `.cursor/rules` files provide ARA-specific context (link to playbook, COMMIT-PR-RULES, settings + help registries)
- **Claude Code**: bundled `CLAUDE.md` at repo root provides project-specific instructions per the [Anthropic docs convention](https://docs.claude.com/en/docs/claude-code/memory)

**7. Review + pre-commit hook setup**:
- Nothing to configure for review: `.github/workflows/claude-review.yml` runs automatically on every PR. There is no per-repo reviewer config file to create.
- Local pre-commit hook setup: `./scripts/install-hooks.sh` installs Husky or lefthook + wires the §61 settings-registry gate, §69 help-registry gate, AOT-warning check, and other pre-commit checks per §14.4
- Bypass policy: **no `--no-verify`** per §19.1 git safety; if a hook fails, fix the root cause

**8. PR workflow** — links to COMMIT-PR-RULES.md authoritative spec:
- Branch naming: `feature/<short-name>`, `fix/<short-name>`, `chore/<short-name>` per COMMIT-PR-RULES.md community section
- Pre-PR gate (§14.4) MUST pass green before opening
- Screenshots required for any user-visible Flutter UI change per §14.6
- §61 settings-registry + §69 help-registry entries required for new settings/controls
- The review poll-and-fix loop runs automatically; address Defects via additional commits (Notes never block)
- Maintainer reviews + merges

**9. Where to ask questions** — community surfaces:
- GitHub Discussions for design questions
- GitHub Issues for bug reports (use bundled bug-report template per §54)
- Cross-link to openastro.net wiki for end-user help

**10. Common gotchas** — accumulated knowledge:
- "AOT build warnings" → see §71.7 troubleshooting
- "CFITSIO not loaded" → see §72.2 dev setup
- "Alpaca simulators won't start" → see §14.5.1 checksum verification path
- "Flutter version mismatch" → see §12.1 (the pin lives in `.flutter-version`; docs/RUNNING.md has the install steps)
- "Settings-registry gate failing" → see COMMIT-PR-RULES.md gate spec
- "Tests pass locally but fail in CI" → check that bootstrap-dev.sh has been re-run since the last dep change

### 74.2 Bootstrap script (`scripts/bootstrap-dev.sh`) requirements

Phase 15 deliverable. Must:
- Detect OS via `uname` / `$OSTYPE`
- Use the OS's package manager (`brew`, `apt`, `winget`/`choco`) — fail clearly if missing
- Be idempotent (re-runnable safely; checks existing installs before re-installing)
- Have a `--check-only` mode (lists what's missing without installing)
- Have a `--verbose` mode for debugging
- Exit with clear remediation message on any failure
- Total run time on a fresh machine: < 10 minutes (excluding network speed for downloads)

### 74.3 What CONTRIBUTING.md does NOT cover

- Design rationale — that's in `design/PORT_PLAYBOOK.md` (link prominently)
- Per-feature implementation guidance — in playbook sections
- Architecture decisions — in the playbook and `design/README.md` "Standing decisions"
- PR review criteria — in COMMIT-PR-RULES.md
- Code style — enforced by `dotnet format` + `dart format` in the pre-PR gate; CONTRIBUTING.md just says "run them"

CONTRIBUTING.md is **purely operational** — "how do I set up + work on the code." Conceptual docs live elsewhere; the reader should be able to skip CONTRIBUTING.md once they're set up.

### 74.4 v2 community contributor extensions

COMMIT-PR-RULES.md's "Future scope — community contributor workflow" section (already drafted) defines the post-release contributor PR workflow. CONTRIBUTING.md links to that for the PR section; Phase 15 doesn't write it (it's post-release scope).

### 74.5 §61 search registry entry

- `contributing.dev_setup` — keywords: `contribute, dev environment, setup, build, develop, contributor, onboarding, prerequisites`

### 74.6 Cross-references

- §14 — testing strategy (CONTRIBUTING references for "how to run tests")
- §19.1 — git safety (CONTRIBUTING references for "what NOT to do")
- §61 — settings-registry gate (CONTRIBUTING references for "registry compliance")
- §69 — help-registry gate (CONTRIBUTING references for "help compliance")
- §71 — AOT discipline (CONTRIBUTING points to §71.1 + §71.2 + §71.7)
- §72 — cfitsio dev setup (CONTRIBUTING references for "FITS lib install")
- COMMIT-PR-RULES.md — PR workflow + review loop

---

## 75. Client distribution — WILMA desktop packaging

§18.G locks "desktop only in the initial release; mobile deferred — see the `P1`–`P5` issue backlog" and names the formats (`.dmg`, `.zip`, and for Linux a tarball with a `.deb`, a `.rpm` and an Arch package). §18.F locks "ship unsigned." This section spells out the build pipeline, per-OS install + first-run UX, distribution channels, and update mechanism so Phase 12/15 doesn't have to improvise.

Server-side distribution (.deb via apt.openastro.net) is §34 — completely separate concern, different release cadence, different audience (the Pi gets one binary; WILMA ships three per release tag).

### 75.1 Build matrix

**Superseded (#2093):** no client binaries are published yet; CI builds the Linux packages only to try them (§75.4). The real `release.yml` publishes the notes and the source, and the server package goes out on apt; `docs/RELEASES.md` describes it. The plan below is kept as history.

The original plan: a `release.yml` firing on a release tag would produce three artifacts per release:

| Platform | Artifact | Build runner | Build command | Approx size |
|---|---|---|---|---|
| **macOS** (universal: arm64 + x86_64) | `OpenAstroAra-{version}-macos.dmg` | `macos-14` (arm64; lipo's the x86_64 binary in) | `flutter build macos --release` → `create-dmg` wrap | ~80 MB |
| **Windows** (x64) | `OpenAstroAra-{version}-windows-x64.zip` | `windows-2022` | `flutter build windows --release` → 7-zip the `build\windows\runner\Release\` tree | ~60 MB |
| **Linux** (x86-64, Wayland only) | `openastroara-client-{version}-linux-x86_64.tar.gz`, a `.deb`, a `.rpm` and an Arch `.pkg.tar.zst` (§75.4) | `ubuntu-24.04` (glibc 2.39 floor) | `flutter build linux --release` → `packaging/client/build.sh` | ~30 MB each |

**Why these specific runner images:**
- `macos-14` is Apple Silicon (M1) — native arm64 builds + can cross-compile x86_64 via Xcode toolchain
- `windows-2022` has all the Visual Studio C++ runtime bits Flutter Windows builds need
- `ubuntu-24.04` for Linux, pinned: the glibc 2.39 floor is the support contract (Ubuntu/Kubuntu 24.04 LTS, Fedora KDE current, Arch; #1204), and `ubuntu-latest` would silently raise it

**Linux target (decided 2026-09-29, #1204; runner landed 2026-10-05, #1201/#1275):** x86-64 only, **Wayland only** — the runner restricts GDK to the Wayland backend and refuses X11 with a message; the planetarium overlay relies on Wayland stacking. Supported and tested on three distros, one per family: Ubuntu/Kubuntu 24.04 LTS, Fedora KDE (current), Arch. The earlier AppImage/`ubuntu-22.04`/X11 plan in this section is superseded by the packages of §75.4 (#1203).

**No Apple Silicon-only or Intel-only macOS variants.** Universal binary keeps the download story one-link-per-OS.

**Flutter version pinning** per §12.1: every build runner uses `subosito/flutter-action@v2` with `flutter-version-file: client/openastroara_client/.flutter-version` to match dev environments byte-for-byte.

### 75.2 macOS — .dmg via `create-dmg`

```yaml
- name: Build .dmg
  run: |
    cd client/openastroara_client
    flutter build macos --release
    npm install -g create-dmg
    create-dmg \
      'build/macos/Build/Products/Release/OpenAstro Ara.app' \
      --dmg-title="OpenAstro Ara ${{ env.VERSION }}" \
      --overwrite \
      dist/
```

Contents of the .dmg:
- `OpenAstro Ara.app` (the universal-binary application bundle)
- Alias to `/Applications/` (drag-to-install pattern; idiomatic for macOS)
- Background image with arrow showing the drag (TODO(branding): user supplies the PNG)

`Info.plist` bundle identifier: `net.openastro.ara.client` (matches §17.1 reverse-DNS naming convention).

**Gatekeeper warning is expected** — see §75.5.

**No notarization in the initial release** — notarization requires an Apple Developer ID ($99/yr) per §18.F. README documents the right-click → Open or `xattr` workaround.

### 75.3 Windows — .zip (with .msix later)

```yaml
- name: Build .zip
  run: |
    cd client/openastroara_client
    flutter build windows --release
    cd build/windows/x64/runner/Release
    7z a -tzip ../../../../../../dist/OpenAstroAra-${{ env.VERSION }}-windows-x64.zip *
```

Contents of the .zip:
- `openastroara_client.exe` (the main executable — renamed by Phase 12 to `OpenAstroAra.exe`)
- Bundled DLLs (Flutter engine, Skia, ICU data)
- `data/` (Flutter assets, fonts, embedded HiPS placeholder, etc.)

Install pattern: user unzips anywhere (typically `C:\Program Files\OpenAstro Ara\` or their Downloads folder); runs the .exe. No installer, no registry writes, no Start Menu shortcut auto-creation in the initial release — fully portable.

**`.msix` deferred — see the `P1`–`P5` issue backlog** because it requires either an EV signing cert (~$400/yr) or the user enabling sideloading/developer mode. The `.zip` route works without either.

**SmartScreen warning is expected** — see §75.5.

### 75.4 Linux — tarball, `.deb`, `.rpm` and Arch package via nfpm

Decided in #1203 (2026-11-06). It superseded the AppImage plan that stood here: WebKitGTK, which draws the planetarium, cannot be packed into one cleanly. No Flatpak either.

`packaging/client/build.sh <release bundle> <output folder>` makes all four from one release bundle, with the version of the `VERSION` file. The three packages come from one nfpm config, `packaging/client/nfpm.yaml`; the script pins nfpm by version and checksum.

| Path | What |
|---|---|
| `/opt/openastroara-client/` | the bundle (the server's package has `/opt/openastroara/`) |
| `/usr/bin/openastroara` | link to the program in it |
| `/usr/share/applications/`, `/usr/share/icons/hicolor/` | the desktop entry and the icon, from the bundle's `share/` |
| `/usr/share/doc/openastroara-client/` | the licences |

- **Dependencies** come from the table in `docs/RUNNING.md`, the one list. A row marked "(optional)" becomes a recommended package (on Arch an optional one), every other row a hard dependency. The sound packages are hard, because the safety alarm needs them.
- **The tarball** is the bundle with its `share/` and the licences, for other distros and for the AUR.
- **AUR:** `packaging/client/aur/PKGBUILD` is the recipe `openastroara-client-bin`. It installs from the tarball of a release. Nobody has published it; `docs/RELEASES.md` has the steps.
- **CI** (`client-build`, Linux leg) makes the four on each client pull request. It installs each package with the package manager of a clean Ubuntu, Fedora and Arch container, checks it with that family's own tools and starts the installed app. Then they are thrown away. `release.yml` does the same for a release and publishes the tarball only (#2400).

**No ARM64 Linux desktop packages in the initial release.** The Pi (ARM64) is server-only; ARM64 Linux desktop (Asahi-on-Mac, Pinebook) is a thin slice and can wait.

### 75.5 First-run gatekeeper / SmartScreen / Linux UX

Because everything ships unsigned per §18.F, macOS and Windows show a "this is from an unidentified developer" warning on first launch. README has a "First-run on each OS" section with copy-paste workarounds — duplicated in WILMA's GitHub Releases description for each release so users hit the workaround at download time:

**macOS first-run:**
```
1. Open the .dmg → drag OpenAstro Ara.app to Applications
2. First launch: System refuses ("OpenAstro Ara can't be opened — Apple cannot
   check it for malicious software")
3. Right-click the app in Finder → Open → confirm
   OR run:  xattr -d com.apple.quarantine "/Applications/OpenAstro Ara.app"
4. Subsequent launches: works normally
```

**Windows first-run:**
```
1. Unzip the .zip to your chosen folder (e.g., C:\Program Files\OpenAstro Ara\)
2. Double-click OpenAstroAra.exe
3. Windows SmartScreen: "Windows protected your PC"
4. Click "More info" → "Run anyway"
5. Subsequent launches: works normally
```

**Linux first-run:**
```
1. Install the package file with the package manager, which brings what the app needs:
     Ubuntu/Kubuntu:  sudo apt install ./openastroara-client_*.deb
     Fedora:          sudo dnf install ./openastroara-client-*.rpm
     Arch:            sudo pacman -U openastroara-client-*.pkg.tar.zst
2. Start "OpenAstro Ara" from the menu, or type openastroara
```

There is no such warning on Linux. Two notes go with the install text:
- A GPS receiver on a serial port needs the user in the group `dialout` (Debian, Ubuntu, Fedora) or `uucp` (Arch).
- Minimal wlroots desktops (sway, Hyprland) have no FileChooser portal, so Ara cannot open a file dialog there until the user installs one. They have no Secret Service either; Ara needs none (#1202).

Per §54.7 the bug-report template includes a per-OS install-state field so users with first-run problems don't waste a round trip to clarify.

### 75.6 Distribution channels

The client ships from **GitHub Releases only** today — no Homebrew tap, no Chocolatey, no AUR, no Snap, no Mac App Store, no Microsoft Store, no Play Store, no App Store. Release-page URL is the single linkable distribution point: `https://github.com/open-astro/openastro-ara/releases/latest`.

**Future distribution expansions** (ROADMAP — committed but not in the initial release):
- Homebrew cask (`brew install --cask openastroara`) — Cask submission is straightforward once a few releases have shipped
- Chocolatey package (`choco install openastroara`) — Community repo submission
- AUR (`yay -S openastroara-client-bin`) — the recipe is in `packaging/client/aur/` (§75.4) and needs a published tarball
- iOS / Android via App Store / Play Store (per §18.G mobile-deferred decision)

**No auto-update inside the client** in the initial release (matches §18.A's drop-the-updater decision; same rationale applies to the WILMA app). On launch WILMA checks its embedded server binary's bundled version vs. the connected server (§33.2); WILMA's own version check against GitHub Releases happens via the same `/server/release-notes` modal pattern extended to the client — deferred — see the `P1`–`P5` issue backlog since early users pull from Releases directly.

### 75.7 Update mechanism (manual for now)

| Step | User action | What WILMA does |
|---|---|---|
| 1 | Visit GitHub Releases, download new artifact for their OS | (no involvement) |
| 2 | Replace old artifact: drag new .app to Applications (macOS, overwrite prompt), unzip over old folder (Windows), install the new package file over the old one (Linux) | (no involvement) |
| 3 | Launch the new WILMA | Same first-run UX as initial install **if the .dmg/zip is a fresh download** (macOS quarantine flag is per-file; Linux has no prompt; Windows SmartScreen recognizes the path-and-hash combo and usually skips the prompt) |
| 4 | Connect to Pi | §33.2 version check fires — if Pi runs older server, WILMA offers to push the embedded server binary per §33.3 |

**Profile + settings persistence across updates**: WILMA reads/writes its state to per-OS user-data dirs (not inside the .app, the unzipped folder or `/opt`), so updating the app never loses preferences:
- macOS: `~/Library/Application Support/net.openastro.ara/`
- Windows: `%APPDATA%\OpenAstroAra\`
- Linux: `${XDG_DATA_HOME:-~/.local/share}/org.openastro.openastroara/` (an older `openastroara` folder beside it is used only while this one does not exist), WebKit's cache in `~/.cache/org.openastro.openastroara/`; `~/.config/openastroara/` holds nothing but the `webkit-no-dmabuf` marker (`docs/RUNNING.md`)

Implementation: `path_provider` package's `getApplicationSupportDirectory()` returns the right path per OS. Bundled catalogs (§36) live in `getApplicationDocumentsDirectory()` so they're user-visible.

### 75.8 CI release pipeline (`.github/workflows/release.yml`)

**Superseded (#2093):** the real `release.yml` publishes the notes, the source tarball and the Linux and Windows apps (#2400); the server package goes out on apt (`docs/RELEASES.md`). This was the original binary plan, kept as history. Three parallel jobs (one per OS):

```yaml
name: Release

on:
  push:
    tags:
      - 'v*-ara.*'

jobs:
  build-macos:
    runs-on: macos-14
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          flutter-version-file: client/openastroara_client/.flutter-version
      - run: # build .dmg per §75.2

  build-windows:
    runs-on: windows-2022
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          flutter-version-file: client/openastroara_client/.flutter-version
      - run: # build .zip per §75.3

  build-linux:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          flutter-version-file: client/openastroara_client/.flutter-version
      - run: # build the tarball and the packages per §75.4

  publish:
    needs: [build-macos, build-windows, build-linux]
    runs-on: ubuntu-22.04
    steps:
      - uses: actions/download-artifact@v4   # pull all three artifacts
      - uses: softprops/action-gh-release@v2
        with:
          files: |
            dist/*.dmg
            dist/*.zip
            dist/openastroara-client*
          body_path: RELEASE_NOTES.md   # generated per release per §33.7
          fail_on_unmatched_files: true
```

**SHA-256 checksums** published alongside each artifact (the publish job computes them and appends a `## Verification` section to the release notes — same pattern as the §33.3 server update gate).

**Reproducible-ish builds**: same Flutter version, same SDK, same dependency lockfiles (per §12.1 pubspec.yaml + .flutter-version pinning). Not bit-for-bit reproducible (timestamps differ); reproducibility-as-an-audit-property is future work if anyone asks.

### 75.9 Uninstall

- **macOS**: drag `OpenAstro Ara.app` to Trash. Optional user-data cleanup: `rm -rf ~/Library/Application\ Support/net.openastro.ara/`
- **Windows**: delete the unzipped folder. Optional: `rmdir /s %APPDATA%\OpenAstroAra`
- **Linux**: `sudo apt remove openastroara-client` (Fedora `sudo dnf remove`, Arch `sudo pacman -R`), or delete the unpacked tarball. Optional: `rm -rf ~/.local/share/org.openastro.openastroara ~/.cache/org.openastro.openastroara ~/.config/openastroara`. Leave `~/.local/share/openastroara` alone on a computer that also runs the daemon by hand: its profiles are there

README's "Uninstall" section documents this. No in-app uninstaller in the initial release; portable formats don't typically have one.

### 75.10 §61 search registry entries

Distribution + install settings aren't surfaced inside WILMA's Settings UI (they're install-time concerns, not runtime tunables), so no §61 entries are needed. The only WILMA-side update-related visibility is the §33.7 release-notes modal, which is already registered.

If a future release adds an in-app updater for the client, register the related settings at that time (`updates.auto_check`, `updates.check_channel` for stable/beta, etc.).

### 75.11 §14 test cases

- `release_workflow_builds_all_three_platforms` — CI smoke: PR to `release.yml` triggers a dry-run build matrix on all three runners; gates merge on green
- `dmg_contains_universal_binary` — `lipo -info` on the bundled binary asserts `arm64 x86_64`
- Linux: `scripts/linux-smoke.sh` installs each package in a clean Ubuntu, Fedora and Arch container and starts the installed app under Wayland (§75.4) — runs on each client pull request
- `windows_zip_extracts_and_launches_in_clean_windows_sandbox` — Windows Sandbox / fresh runner extracts the zip and asserts the .exe starts (headless mode flag `--check` returns exit 0 in 10s)
- `user_data_dir_persists_across_app_replacement` — install v0.0.1-ara.1, write a sentinel preference, install v0.0.1-ara.2 (overwrite), launch, assert sentinel still present

### 75.12 Cross-references

- §12 — Flutter scaffold (build commands match Phase 12.1)
- §12.1 — Flutter SDK pinning (.flutter-version drives the release matrix)
- §17.1 — Reverse-DNS bundle identifier
- §18.A — No in-app updater (applies to client too in the initial release)
- §18.F — Ship unsigned (rationale)
- §18.G — Distribution formats locked (this section elaborates)
- §33.2 — Version check on connect (WILMA-vs-server version handshake)
- §33.7 — Release-notes modal (extends to client-side once auto-update ships)
- §34 — Server-side .deb distribution (parallel, separate concern)
- §36 — Bundled catalogs in `getApplicationDocumentsDirectory()`
- §54.7 — Bug-report template (install-state field)
- the `P1`–`P5` issue backlog — distribution expansions (Homebrew, Chocolatey, AUR, mobile stores)
- §75.6 — Distribution channels
- CONTRIBUTING.md (§74) — local build commands match the release workflow's

---

## 76. Wizard 2.0 — five screens, Alpaca as the source of truth

**Intent** (Joey, 2026-08-02): the 17-step profile wizard is over-asking. When the user connects
to AlpacaBridge we can *see* the hardware — pixel size, sensor geometry, filter names, focuser
step size, rotator reverse, mount props. The wizard's job is not to collect those facts into a
duplicate form; it is to **verify** them, and when one is wrong or missing, send the user to the
place that owns it (AlpacaBridge) rather than growing a second copy that can drift. Design it
"like Apple would": a first-time user taps through five screens with near-zero typing; power
users reach everything through disclosures, not extra steps.

### 76.1 Philosophy

- **Device facts live in Alpaca.** Pixel size, sensor dims, max bin, filter names + focus
  offsets, focuser step size / temp-comp capability, rotator step size / reverse, mount name /
  axis rates, telescope focal length + aperture (Alpaca `FocalLength`/`ApertureDiameter`) are
  READ, displayed, and never asked. A missing/implausible fact gets a ⚠️ card state with a
  deep link to the Alpaca **standard** browser setup page
  (`http://host:port/setup/v1/{type}/{n}/setup` — spec-mandated, so it works on AlpacaBridge
  and any conformant server) plus a **Recheck** button that re-reads.
- **Ara-only tunables get defaults + disclosures.** Values with no Alpaca home (meridian-flip
  policy, park mode, dither/settle, rotator min/max travel, gain/offset/read-noise/QE) are
  defaulted and editable inline inside a per-card "Details" expander — a disclosure, not a step.
- **Policy the user must decide stays a question.** Profile name/site, guide scope vs OAG,
  guide exposure range, save location. Nothing else is asked.
- **Fallback, visually secondary:** non-Bridge servers that don't report optics get an inline
  "enter it here" field on the ⚠️ card so third-party gear is never bricked.
- **Derived, never asked:** ASTAP downsample from image scale (search radius deliberately
  stays at its §37.8 default — it reflects MOUNT POINTING uncertainty, not optics, so deriving
  it from image scale would be false precision); autofocus step size seeded from focuser step
  size; OAG guide focal length = main focal length; guide-camera pixel size from its Alpaca
  camera. Autofocus, imaging defaults, safety thresholds, and site
  preferences take thoughtful defaults and live in Options — the wizard never mentions them.

**Adding a device writes through to AlpacaBridge (#1580).** On a fresh rig the wizard can create a device on the bridge (Screen 2, Add your devices): Ara sends the form the bridge's own catalog described and the bridge registers and stores the device. Ara keeps no copy of the device or of what each driver needs, so "device facts live in Alpaca" still holds: AlpacaBridge stores the device, Ara only sends the form. The attached camera a user picks fills the catalog's `serialNumber` and `cameraName` fields (the entry then binds by serial), never `cameraIndex`.

### 76.2 The five screens

| # | Screen | User does |
|---|--------|-----------|
| 1 | Welcome | Profile name; one-tap location (GPS, or mount site lat/long once connected) |
| 2 | Connect | Tap the UDP-discovered AlpacaBridge ("Found rc91 · 9 devices"); manual host is the fallback path (§68.2 missing-bridge UX unchanged). Whenever the bridge answers and the daemon can read its device catalog (§68.2), the screen shows **Add your devices** below the result: a **Found on this rig** list of the attached cameras the bridge has not configured yet, each ticked, and one **Add selected (n)** that adds them one at a time (a row that needs a value opens its form first; each row ends Added or Failed with Retry and Edit). **Add a device by hand** is the fallback: one list of the catalog's drivers, then (cameras) the attached camera, then a form built from the bridge's catalog; Add creates the device on the bridge and the list refreshes. One add runs at a time. The same panel is Simple Mode's empty Devices section. |
| 3 | Your equipment | Confirm auto-assigned device cards (real names via `/management/v1/configureddevices`); fix gaps in AlpacaBridge via deep link + Recheck; per-card Details disclosure for Ara-only tunables |
| 4 | Guiding | Guide scope (enter FL) vs OAG (inherits main FL); guide exposure min/max range (drives BOTH dark-library coverage and guider exposure bounds — one choice, two consumers, cannot disagree); "Build dark library now" toggle (default on, "cover the guide scope" prompt); Advanced disclosure: dither, settle, calibration cadence |
| 5 | Save + Done | Save location (sensible default); Finish saves the profile, provisions the guider twin profile named after the wizard profile, pushes guider config, kicks off the darks build (§63.6) over the chosen range with live progress streamed via §63.8 ("Building dark library… 12/40 — you're all set, this finishes in the background") |

Auto-assignment slots discovered devices; a question is asked only on genuine ambiguity (two
cameras → main vs guide, guessed by sensor size with a swap affordance).

### 76.3 Readiness model

Per assigned device: `needed` (facts Ara requires to image), `got` (read from Alpaca), and
`missing` → card state ✅/⚠️. All assigned devices are connected and read **in parallel** on
entering Screen 3. Finish is allowed with amber cards ("finish anyway") — the Checklist tab
checklist carries the ⚠️ forward. Darks-build failure (camera unreachable, saturated frames
suggesting an uncovered scope) degrades to an amber "build darks later from the Guider panel"
note; it never fails the wizard.

### 76.4 Guider provisioning + idempotence

Finishing the wizard creates/updates the guider twin profile named after the wizard profile
(existing `PHD2Guider.AraProfileResolver` machinery), wired to the assigned guide camera +
mount. The guider daemon speaks to ONE Alpaca server per profile, so when camera and mount
live on different servers the CAMERA's server wins (the guide-setup-wizard rule shipped with
PR #897; not yet paginated as a §63 subsection). Re-running the wizard on an existing profile updates
the twin and offers a darks rebuild — never duplicates. The Checklist tab's guiding step becomes a
checklist that is already green, with re-run entry points for hardware changes.

### 76.5 Slice plan (each a gated PR)

- **S1** — readiness model + parallel fact-fetch layer (plumbing, no visual redesign)
- **S2** — screens 1–3 (Welcome, Connect, equipment cards + deep link + disclosures)
- **S3** — Guiding screen (decisions, exposure range picker shared with the §63.6 dark-library semantics)
- **S4** — Save/Done + guider provisioning + darks kickoff with live progress
- **S5** — defaults derivation (ASTAP downsample + AF step; solve radius stays default, see
  §76.1), retire old screens, migrate tests/help/§61 search

### 76.6 Cross-references

- §37 — original 17-step wizard spec (superseded by this section; screens map noted in S5)
- §63.6 dark library (progress streamed via §63.8) · §63.17 guider equipment management
  (later guider panels/wizard shipped in PRs #883–#885/#897 without new § numbers) · §68
  AlpacaBridge contract
- §45 polar align (consumes the profile this wizard produces)

## 77. Planetary / SER capture — high-speed video in Ara Server (native SDK P/Invoke)

**Intent** (Joey, 2026-08-02): planetary (lucky) imaging as a first-class mode. The Alpaca HTTP
imaging path tops out at a few fps; planetary wants 100–500 fps ROI video, so the capture loop
runs natively against the vendor SDK, writing SER files straight to local USB storage at full
camera speed, while the Ara client acts as remote control and throttled preview. Precedent: the
ASIAIR (Pi CM4-class) ships exactly this architecture — native SDK on the box, local recording,
throttled app preview — proving the hardware tier works, with a known fps ceiling versus a
USB3-connected PC that we accept and surface honestly.

**PLACEMENT AMENDED (Joey, 2026-08-02, same day — supersedes the first draft of this section):
the capture engine lives in `OpenAstroAra.Server`, NOT in AlpacaBridge.** The original draft
put it in the bridge on the premise that the vendor `.so` files exist only inside that process.
That premise was wrong: the AlpacaBridge deb installs every camera SDK to
`/usr/lib/alpacabridge/` and registers it with `ldconfig` as a deliberate system-level contract
for companion processes (SmartGuider already drives `libASICamera2.so` this way via Python
ctypes). Ara Server P/Invokes those same libraries directly. Ruling principle: **AlpacaBridge
is a pure standard Alpaca bridge, forever — no ARA-specific planetary/SER/video logic goes in
it.** (AlpacaBridge PR #168 — the C++ engine built to the first draft — was closed unmerged and
serves as the reference implementation for the C# port; its design and test matrix carry over
1:1.) This is the one narrow, documented exception to §52's "equipment via Alpaca only": the
video-mode subset of each camera SDK (open/init/ROI/gain/exposure/start-video/get-frame/stop,
~10 functions per vendor), used only while a camera is detached from the Alpaca surface per
§77.2.

**Fault-domain tradeoff — ACCEPTED, with a documented escape hatch.** In-process P/Invoke means
a native crash inside a closed-source vendor `.so` (segfault during a 100–500 fps USB stream —
the workload most likely to find one) is not catchable by managed `try/catch` and takes down
the whole daemon, including any concurrent DSO sequence, guiding session, or WS clients — a
blast radius the bridge-side draft confined to AlpacaBridge's process. Accepted for P1 because:
(a) planetary sessions are operator-attended and in practice exclusive — nobody runs a DSO
sequence on the same rig while recording Jupiter (the §77.2 gate already refuses to enter while
a sequence holds the camera, and §77.4's sequencer clip plans make planetary a run *mode*, not
a background task); (b) systemd restarts the daemon and §28 checkpointing recovers state; and
(c) the same ASI video loop runs inside ASIAIR's single app process at fleet scale, so the
empirical crash rate is low. **Escape hatch if field crashes show:** promote the engine to a
spawned `openastroara-capture` worker process (same repo, same code, thin pipe IPC for
stats/control) — the `IVideoCapture` seam is process-location-agnostic by design, so this is a
hosting change, not a redesign. It stays an ARA-owned process either way; nothing moves back
into AlpacaBridge.

### 77.1 Ara Server video capture engine

- **`IVideoCapture` seam** (ours, ~30 lines): `Start(request)`, blocking `GetFrame(buffer,
  timeoutMs)` pull, `Stop()`, SDK-side dropped-frame counter. One P/Invoke implementation per
  vendor SDK behind it; the SER writer / ring buffer / preview tap sit on top, vendor-agnostic.
  Pull matches ZWO/SVB/Player One; callback-push SDKs (ToupTek) adapt inside their glue.
- **Vendor sequencing**: ZWO first (`ASIStartVideoCapture`/`ASIGetVideoData`, best documented),
  then QHY (`BeginQHYCCDLive`), ToupTek/Player One (callback-push models), **Svbony once its
  `.so` ships in the AlpacaBridge deb** (Joey is arranging it; SVB API is ASI-like). Every
  deb-shipped vendor is in scope — the seam exists so each is a glue module, not an
  architecture change. The `.so` inventory in `/usr/lib/alpacabridge/` (ldconfig-registered by
  the bridge deb) is the load-bearing contract; AlpacaBridge keeps shipping them for exactly
  this kind of companion use. NOT used: Spinnaker (closed, FLIR-only, no source, can't drive
  our cameras); Aravis (LGPL GenICam) noted as a possible future backend if industrial cameras
  ever matter.
- **RAM ring buffer, adaptively sized**: `clamp(25% of MemAvailable at capture start, 64 MB,
  512 MB)` — 512 MB on a Pi 5, ~128–256 MB on a 2 GB iOptron iMate; pre-allocated, no
  allocation in the hot path. At 90 MB/s that is ~1.5–5 s of stall absorption.
- **SER writer**: dedicated drain thread, large sequential writes with `O_DIRECT`/`io_uring` —
  mandatory, not optional: page-cache writeback would eat all free RAM on a 2 GB box
  mid-capture. SER = 178-byte header + raw frames + optional timestamp trailer; written by us
  (no external video framework — ffmpeg/GStreamer are encoded-video tools, wrong layer, and
  stacking needs raw frames).
- **Honest accounting**: measured sustained disk rate at capture start, live achieved-vs-
  requested fps, dropped-frame counter, disk-space remaining. No silent loss, ever.
- **usbfs tuning**: Linux defaults `usbcore.usbfs_memory_mb` to 16 MB — far too small for
  100+ MB/s bulk transfers. The daemon auto-tunes it by box RAM (≈256 MB on 2 GB, up to
  1000 MB on 8 GB; it is PINNED kernel memory, so it scales down with the ring), applied live
  via `/sys/module/usbcore/parameters/usbfs_memory_mb` and persisted for boot by the **Ara**
  deb (§34 owns the packaging; the privilege is a deb-installed rule scoped to exactly that
  path — no general root in the API).
  Ara Options surfaces "Capture tuning — usbfs N MB (auto) · ring M MB (auto)" with override.
- **Bandwidth reality**: Pi 4/CM4 shares one PCIe Gen2 x1 for both USB3 ports (~350–400 MB/s
  combined) — planetary ROIs (~90 MB/s in + out) fit comfortably; full-sensor 16-bit high-fps
  runs are where drops appear (same tier as ASIAIR). Pi 5 raises the ceiling. USB3 SSD
  required; SD card storage is refused with a clear message.

### 77.2 Mode arbitration

A camera cannot be in Alpaca still-imaging and SDK video mode at once — and with the engine in
Ara Server the gate needs **no new bridge API at all** (the point of the placement amendment):
entering planetary mode is Ara PUTting `Connected=false` to the bridge for that camera
(standard Alpaca), then opening it natively via the SDK; leaving is SDK close → Alpaca
reconnect. Same spirit as the §63.5 guider disconnected-window, owned entirely Ara-side. Ara
refuses to enter while a sequence holds the camera. Residual risk accepted: another Alpaca
client could reconnect the camera mid-video-session (single-operator boxes; the SDK's exclusive
USB open makes the bridge's reconnect fail loudly rather than corrupt the stream). No 409-hold
gate goes into the bridge — AlpacaBridge stays pure Alpaca.

**Documented assumption — the bridge releases the SDK handle synchronously on disconnect.**
The handoff relies on `Connected=false` closing the vendor SDK handle before the PUT returns.
This holds by AlpacaBridge's own driver contract (its AGENTS.md concurrency rules:
`set_connected(false)` clears driver state then performs the SDK close inside the call, and
camera drivers stop-and-join their exposure worker first), but SDK closes can be slow (QHY's
bounded-join-then-detach path defers the physical close until in-flight calls finish). So the
video-mode open is written defensively regardless: retry the SDK open for a few seconds before
failing, and surface a clear "camera still held by the bridge" error rather than a raw vendor
error code.

### 77.3 Pointing — solve where you can, capture where you can't

Planets won't plate-solve on the planetary chip (arcminute FOV, no stars). The guide scope
will. Flow: ephemeris goto (planning engine already computes ephemerides) → §45 capture-fetch
machinery grabs a guide-camera frame → ASTAP solve → offset-correct → iterate until the planet
is centered within the planetary chip's FOV → track at sidereal/lunar/solar rate → hand off to
video mode. This is the §45 polar-align centering loop pointed at a different target, and it is
the workflow ASIAIR makes users do by hand.

### 77.4 Ara integration

- **Live-tab planetary mode** (§64 surface, different engine): preview from the daemon's ring
  tap at 5–10 fps JPEG (full-rate frames never leave the box), ROI drawn on the preview,
  gain/exposure controls, big Record SER button, achieved-fps/drops/disk readouts, capture
  file list on the USB store (SER grows ~5 GB/min — surface it).
- **Sequencer planetary steps**: clip plans ("record N s, repeat ×M" — 60–120 s clips per
  planet-rotation discipline), mono RGB filter cycling (filter change + §59 focus offset +
  clip, loop), automatic §77.3 re-centering between clips (drift at planetary scales), and
  temperature-triggered refocus via the existing §59 machinery.
- **Out of scope permanently**: stacking/derotation — AutoStakkert/WinJUPOS stay desktop
  tools; Ara's job ends at clean SERs + honest metadata on the USB drive.

### 77.5 Slice plan (each a gated PR)

- **P1** — Server: `IVideoCapture` seam + ZWO P/Invoke glue + ring buffer + SER writer + drop
  accounting (bench-tested with a synthetic frame source; reference implementation = closed
  AlpacaBridge PR #168, C++ → C# port)
- **P2** — mode arbitration (Alpaca disconnected-window) + usbfs auto-tune + capture REST/WS
  surface on the daemon
- **P3** — Ara Live-tab planetary mode (preview tap, record control, readouts)
- **P4** — pointing: ephemeris goto + guide-cam solve-and-center loop
- **P5** — sequencer clip plans + RGB cycling + inter-clip re-centering
- **P6+** — QHY / ToupTek / Player One / Svbony vendor glue as their turn comes

### 77.6 Cross-references

- §45 (capture-fetch + centering loop) · §52 (the Alpaca-only commitment — §77 is its one
  documented exception, video-subset P/Invoke only) · §59 (focus offsets, temp refocus) ·
  §63.5 (disconnected-window precedent) · §64/§65 (Live surface + preview pipeline) · §68
  (AlpacaBridge version contract — unchanged; the bridge gains no video API) · §34 (Ara deb
  owns the usbfs persistence + sudoers scope)
