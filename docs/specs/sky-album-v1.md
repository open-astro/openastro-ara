# Sky Album v1

A collector's album for imaged targets. Every catalog is a **Book** of **Cards**; a card you have imaged shows its **Art** in colour and a **Tier**, a card you have not imaged yet shows the same Art dimmed. The point is to make you want to go out and fill the gaps.

Status: slices 1 to 8 built. Revised 2026-11-05 by [#1535](https://github.com/open-astro/openastro-ara/issues/1535): premade Art on the front, a client-side collection cache, and the baseball-card back. Produced by the wayfinder map in [#1489](https://github.com/open-astro/openastro-ara/issues/1489); each section links the ticket that settled it. Implementation follows the slices in the last section.

## Vocabulary

Add to `GLOSSARY.md` in the first implementation slice:

- **Sky Album**: the screen that shows the Books.
- **Book**: one catalog's complete set of Cards (Messier, Caldwell, RCW, NGC, IC, Sharpless).
- **Card**: one catalog object's slot in a Book.
- **Collected**: a Card at bronze or better.
- **Tier**: bronze, silver or gold, derived from the lights the Card has recorded.
- **Art**: the premade picture on a Card's front, never the user's capture.
- **Night**: the observing night a light belongs to, by the noon rule.
- **Placeholder**: what a Card shows when it has no Art.

## Scope

In v1: Messier (110), Caldwell (109) RCW (181, [#1629](https://github.com/open-astro/openastro-ara/issues/1629)), NGC (7,996), IC (5,341) and Sharpless (312, [#1887](https://github.com/open-astro/openastro-ara/issues/1887)) Books; frames matched to catalog objects by field-of-view containment on the mount pointing saved per frame; tiers; a Simple Mode entry point; the Tonight's Sky tie-in; the catalog data fix that completes both Books; premade Art per Card with a collection cache on the client ([#1535](https://github.com/open-astro/openastro-ara/issues/1535)).

After v1: Standard Mode opens it too, from its bottom bar (one app, two looks, record 0027). A Card's action there asks for the plan, as every target in Standard Mode does.

Out of scope, by decision of the map: difficulty or global rarity, sky-survey thumbnails, plate-solve refinement of the frame centre, custom books, AstroBin, sharing, cryptographically signed provenance, rig pointing measurement, re-keying the Stats Targets section.

## Matching rule ([#1497](https://github.com/open-astro/openastro-ara/issues/1497), [#1499](https://github.com/open-astro/openastro-ara/issues/1499))

- A frame **contains** an object when the great-circle separation between the object's catalog position and the frame's pointing is at most half the frame's short side. FOV per axis is `width x pixel_scale_arcsec` and `height x pixel_scale_arcsec`. This is the inscribed circle: conservative, rotation independent, no sky position angle needed. Frame corners are never credited.
- Every object a frame contains is collected by it (M81 and M82 from one field), each with full exposure credit.
- A frame with no stored pointing, or no pixel scale, falls back to **alias matching**: its `target_name` compared against the object's id, name and `PlanningDso.aliases` after normalising both sides: lower-case, whitespace removed, and the words `messier` / `caldwell` folded to `m` / `c`, so `M31`, `M 31` and `Messier 31` all match.
- Pointing is stored only when the daemon's `FramePointing` is J2000. JNOW (SOFA missing), B1950 and J2050 frames store nothing and use the alias fallback.
- **Provenance ([#1502](https://github.com/open-astro/openastro-ara/issues/1502)):** only frames Ara captured fill a card. Ara writes `SWCREATE = 'OpenAstro Ara'` into every header; the drive scan also catalogs foreign frames (NINA archives) into recovered rows, and those never count. No signing in v1: nothing leaves the device, so a forged frame only fools its owner, and a key on an open-source SBC is the owner's anyway. Signed provenance is out of scope until sharing exists.

## Daemon ([#1499](https://github.com/open-astro/openastro-ara/issues/1499))

### New `frames` columns

Added with `AddColumnIfMissingAsync` next to the existing additive columns in `SqliteAraDatabase.cs`:

| Column | Type | Set by |
|---|---|---|
| `ra_deg` | REAL NULL | capture when J2000; backfill |
| `dec_deg` | REAL NULL | capture when J2000; backfill |
| `pixel_scale_arcsec` | REAL NULL | arcsec per stored pixel, for the binned image `width`/`height` describe. Capture: `206.265 x pixel_um x applied bin / effective focal_mm` from the profile optics; when the profile's pixel size is 0, `pixel_um` is the connected camera's (the XPIXSZ header follows the same rule). Backfill and rescan: `206.265 x XPIXSZ_um / FOCALLEN_mm`, where `XPIXSZ` is already multiplied by bin. The header writer bins `XPIXSZ` by the requested bin, so the two differ when a driver coerces the bin; the capture value is the right one |
| `updated_utc` | TEXT NULL | insert and every backfill write |
| `pointing_probed_utc` | TEXT NULL | capture (an Ara capture never needs its lossier header re-read), rescan recovery, and backfill whether or not the file had the cards |
| `captured_by_ara` | INTEGER NULL | 1 at capture; backfill sets 1 when `SWCREATE` starts with `OpenAstro Ara` (the XISF writer appends a version), else 0 |

`CameraService.RegisterFrameAsync` receives `job.Pointing` and the pixel scale; `FrameDto` gains the matching optional fields. `CaptureScanService.TryRecoverAsync` parses `OBJCTRA`/`OBJCTDEC` (via `ParseTargetCoordinates`), `EQUINOX`, `FOCALLEN` and `XPIXSZ` so a drive rescan fills the same columns for recovered rows.

### Backfill

One idempotent pass at startup, after the orphan scan, under the same guard as the startup scan in `Program.cs`:

1. `SELECT id, file_path FROM frames WHERE frame_type = 'light' AND pointing_probed_utc IS NULL`.
2. For each row, `FrameFileReader.ReadHeaderInfo`; take RA/Dec only when `EQUINOX` is `2000.0`; take pixel scale from `FOCALLEN` and `XPIXSZ` when both are present and positive; set `captured_by_ara` from `SWCREATE`.
3. Write what was found, set `pointing_probed_utc` when the header was read (whether or not it had the cards), bump `updated_utc` only when a value changed. If the read throws (file missing, drive not mounted), leave `pointing_probed_utc` unset so the row is probed again next boot.

Never routed through `POST /api/v1/stats/rebuild-catalog`: that endpoint deletes `frames` and `sessions` and re-inserts under new ids.

### Endpoint

`GET /api/v1/stats/album-frames?since=<utc>` in the §50 stats group, read only.

```json
{
  "total_lights": 4821,
  "frames": [
    {
      "frame_id": "…",
      "ra_deg": 10.6847, "dec_deg": 41.2687,
      "width": 4144, "height": 2822, "bin": 1,
      "pixel_scale_arcsec": 1.56,
      "captured_utc": "2026-03-02T11:20:31Z",
      "updated_utc": "2026-03-02T11:20:31Z",
      "exposure_seconds": 180,
      "filter_name": "Ha",
      "target_name": "M31",
      "composite_score": 0.83,
      "profile_id": "…"
    }
  ]
}
```

- Rows are lights with `captured_by_ara = 1` only; foreign frames are never served. Without `since`, every such light. With `since`, lights whose `updated_utc` is later than it; the client sends the newest `updated_utc` it holds for that rig as `since`. `total_lights` is always the full count. Keys are snake_case, as every daemon reply (the `SnakeCaseLower` policy).
- `profile_id` comes from the session join. `composite_score` is `json_extract(quality_score_json, '$.composite')`, null when absent.
- `GET /api/v1/frames` and `GET /api/v1/stats/targets` are untouched.

## Client

### State

The collection cache is decided in [ADR 0001](../adr/0001-collection-cache-is-a-high-water-mark.md). It lives in a JSON file in the app support directory (the pattern `safety_alarm_state` uses). It stores the wire rows as `AlbumFrame.toJson()` writes them (`AlbumCollectionStore.save`): `frame_id`, pointing (`ra_deg`, `dec_deg`), image size (`width`, `height`), `pixel_scale_arcsec`, `captured_utc`, `exposure_seconds`, `filter_name`, `target_name`, `updated_utc`, and no object ids, plus the per-rig `since` high-water map. Matching happens at read time in `albumBookProvider`, so a catalog fix re-matches old frames without a refetch. Each match indexes the Book once ([#1887](https://github.com/open-astro/openastro-ara/issues/1887)): a position frame tests only the objects within its circle's reach in declination, and a name-only frame is one lookup of its folded name; the credits are those of testing every object against every frame. On album open the client fetches with the newest `updated_utc` it holds for that rig as `since` and merges by `frame_id` as ADR 0001 says (a pointing backfill can add objects to a frame). Rows are matched against `bundledCatalogProvider` (not the culled planning catalog, so every Book object is present), producing per-object aggregates:

| Field | Rule |
|---|---|
| frame count | lights that contain the object |
| integration hours | sum of `exposure_seconds` of those lights ([#1498](https://github.com/open-astro/openastro-ara/issues/1498): all lights, any filter, any rating) |
| first capture | min `captured_utc` |
| nights | lights grouped by Night: `captured_utc` on the site's clock, anything before local noon belongs to the previous evening, the `preflightNightKey` rule. The client has no zone database, so the site's clock is UTC plus the solar offset of the profile's site longitude (longitude / 15 h; the longitude wins over the profile's zone name); with no site read, the device's local time. Limit: a site whose civil zone differs from its solar offset can place a late light on the wrong side of noon. Per Night: light count, the most common `exposure_seconds` (the "sub"), hours |
| filters used | distinct `filter_name`, in first-seen order |
| tier | none below 15 min of lights; bronze at 15 min; silver at 1 h; gold at 5 h (bronze was 1 light until 2026-11-18). Derived, never stored, never drops (the cache keeps every light) |

### Layout ([#1500](https://github.com/open-astro/openastro-ara/issues/1500))

Files: `screens/album/`, `state/album/`, `widgets/album/`. From `screens/simple/` it takes only the phone's page frame (`phone_page.dart`, `phone_sheet.dart`; #2257); the only other shell-specific behaviour arrives as the callback below.

- App bar: the album icon and "Sky Album"; in Simple Mode the page header, with the title and no icon.
- Catalog filter (decided 2026-11-06, replacing a one-Book switch that hid a card collected in the other Book): chips "Messier · n", "Caldwell · n", "RCW · n" (third Book, [#1629](https://github.com/open-astro/openastro-ara/issues/1629)), "NGC · n", "IC · n" and "Sharpless (Sh2) · n" (Books four to six, [#1887](https://github.com/open-astro/openastro-ara/issues/1887); the row wraps at phone width), multi-select, each with its own collected count. None selected shows every catalog, Messier first; any selected shows only those. Each card keeps its own catalog label and number over its catalog's size.
- A filter on the same row, right of the catalogs: All / Collected / Missing (decided 2026-11-05). It narrows the grid only; the counts stay the catalogs shown, and the shelf hides under Collected.
- Book membership ([#1629](https://github.com/open-astro/openastro-ara/issues/1629), decided 2026-11-12, replacing a precedence rule that hid an RCW object already in Messier or Caldwell): each object is one Card; what differs is how many catalogs point to it. A Book shows every object it claims, so each chip counts that catalog's true number, and one frame of M8 counts under Messier and RCW alike; the grid, the chips and the aggregates all read that one rule (`bookObjects`). With several catalogs shown, the grid shows an object once, labelled by its first Book in Book order (M8 is `M 8`; with RCW alone it is its RCW Card), and the header's `n / total`, the tier counts and both shelves count each object once too. A Card shows the Art of its own label, else the object's Art from another Book with that Art's credit, so an RCW Card that is also a Messier or Caldwell object shows that picture. The set number on a Card's back is the Book's full size (`38 / 181`). The RCW Book claims an object by an `RCW n` designation or alias (an object folded into an NGC/IC row keeps `RCW n` as an alias; with several, the lowest number labels the Card); Gum numbers are aliases, so `Gum 15` fills the same Card. Cards without Art show the Placeholder. The published catalogue has 181 rows (RCW 1 to 182 without 116), not the 182 the issue counted. The NGC, IC and Sharpless Books ([#1887](https://github.com/open-astro/openastro-ara/issues/1887)) claim an object by `NGC n`, `IC n` (each with an optional letter suffix) or `Sh2-n` on its id or an alias, zero padding and the space tolerated; the lowest number, then the lowest suffix, labels the Card. A suffixed row (`NGC 5194A`) is its own Card, sorted after the plain number, and its suffix is part of the label. Labels are `NGC 224`, `IC 434`, `Sh2-101`. Each Book's size is what the bundle yields, not the published catalogue length: NGC 7,996, IC 5,341, Sharpless 312 Cards (the set number reads `891 / 7996`). The claim is worked out once per row and Book (an `Expando`, as the RCW number was), not per build. New Cards show the Placeholder until Art is supplied. Nicknames come from the curated table `lib/util/common_names.dart`, each entry citing its source; a nickname also reaches the object's Card in every other Book.
- Header line, below: `n / total collected` over the catalogs shown, with per-tier counts. Each line wraps on a narrow window or at large text.
- Tonight shelf (see tie-in) above the grid when it has cards.
- Binder grid: cards at 2.5:3.5, max about 130 px wide. Card front ([#1535](https://github.com/open-astro/openastro-ara/issues/1535)): the Card's Art filling the picture, in colour when Collected and dimmed to grey while missing; the Placeholder, a grey silhouette icon per object type, when the Card has no Art; catalog label (`M 31`, `C 14`); name. Border colour per tier, a subtle glow on gold, grey text on missing cards.
- Card back ([#1535](https://github.com/open-astro/openastro-ara/issues/1535), the baseball-card back): in-place flip, the flipped card scaling up over its neighbours. From top: a name banner in the Tier colour with the catalog-number badge, the name in capitals and the set number (catalog number over Book size, `63 / 109`); a bio line from the bundled catalog row and the manifest (type, constellation, V magnitude, major axis, distance); the stats table, one row per Night (night, lights, sub, hours), the latest four Nights, then a totals row stating the full count and the hours with their unit (`Total · 9 nights`, `6.0 h`); a "Did you know?" line from the manifest; one action button, "Image this target" on a Card with no lights, "Add more time" on one with lights (a missing Card under 15 min of lights included); the art credit line (`Art (cropped): ESO · CC BY 4.0`, "cropped" marking the change CC BY asks to be stated, the licence name a link to its deed; a source that names no CC BY version links the CC BY licence family). Tapping outside it, or on the card again, flips it back.
- Since the last open (decided 2026-11-07): only an open refreshes the cache, so the tiers held before its fetch are what the user last saw. Cards collected or up a tier after the fetch sit on a shelf above the grid (above the Tonight shelf), in Book order over the catalogs shown, titled "2 new cards · 1 tier up since your last visit" ("n new cards" on the first open, with an empty cache); hidden under Missing. Each plays a one-time reveal there (grey Art to colour, old tier border to new; instant under Reduce Motion); the grid copy stays plain. No new storage.
- Empty and failure states ([#1502](https://github.com/open-astro/openastro-ara/issues/1502)): with no lights at all the grid is fully grey with one caption, "Image a target to collect your first card"; the shelf still shows. If the fetch fails, show cached rows when present, else grey cards plus the app's usual error pill.

### Tonight's Sky tie-in ([#1501](https://github.com/open-astro/openastro-ara/issues/1501))

- The shelf is `tonightSkyProvider` (the ranking Simple Mode already shows as Tonight's best) filtered to the missing cards of the catalogs shown, in ranker order, capped at 8. No extra threshold. Hidden when the ranker returns nothing, when no album rows have loaded (every card would look missing) and under the Collected filter. Title: "N missing cards well placed tonight". Shelf cards flip like grid cards; there is no separate start button. Its lookup of the missing cards by designation is built once per set of Book results, not on every build.
- Callback contract: the shell passes `void Function(PlanningDso target, String label)`. The album fires it from the card back's action button, grid and shelf alike, with the Card's label ("M 31", "RCW 38").
- Simple Mode's implementation: pop the album, set the planetarium selection the way `simpleSelectionOf` does for a Tonight's best tap (altitude and rise from the ranker when the object is in it, else from the catalog position only), and open the plan sheet with the target picked. The label leads the selection's designations, so the plan reads "Andromeda Galaxy (M 31)" as the Card did, not "Andromeda Galaxy (NGC 224)". Nothing is queued automatically.

### Entry point

A "Sky Album" item in Simple Mode's menu, under Pages with Library and Stats, pushing the screen the way `ImageLibraryScreen` is pushed from `simple_shell.dart`. No reverse link from the plan panel in v1.

## Art and data ([#1535](https://github.com/open-astro/openastro-ara/issues/1535))

- **Licences:** CC BY (any version), CC0 and public domain only, amateur Wikimedia Commons photos included. No ShareAlike, NonCommercial or NoDerivatives: the card crops and dims the Art.
- **Framing:** zoomed to fill the card's picture shape (5:6), no black bars (decided 2026-11-06 at card review). Wide objects are turned upright first so less is trimmed. A Card whose object the fill would cut is reframed with a crop box or kept whole on black (`fit: contain`). A source photo that crops the object itself is rejected.
- **Coverage:** decided per object. A Card with no acceptable Art shows the Placeholder.
- **Format:** one WebP per Card at 560×672 (about 31 KB each, about 7 MB for 219 Cards), bundled with the app so the album works offline.
- **Manifest:** one JSON row per object: source URL, credit, licence, crop box, distance, the "Did you know?" line. Each row also carries the distance and the "Did you know?" line in Brazilian Portuguese (`pt`), which a Portuguese device shows; the object type on the bio line is an app string, so it follows the language too (decided 2026-11-06). A script in `scripts/` downloads, crops and writes the WebP from it; the outputs are committed, so builds need no network. Trivia and distances are drafted from the OpenNGC notes and standard references and reviewed per Card from a contact sheet.
- **Credits:** the line on each Card's back, and every credit with its source link, licence link (CC BY and CC0) and a "Cropped and resized" note registered with Flutter's licence registry, so the existing About page lists them. Every licence allows commercial use (decided 2026-11-06 for the paid Ara Pro tier).

## Catalog data fix ([#1500](https://github.com/open-astro/openastro-ara/issues/1500))

The bundled OpenNGC file lists NGC and IC objects only, so both Books come up short. Fix the data, never special-case the album:

| Missing | Object | Fix |
|---|---|---|
| M40 | Winnecke 4 | add a row |
| M45 | Pleiades (Mel 22) | add a row |
| M102 | NGC 5866 | set the `M` column on the existing row |
| C9 | Cave Nebula (Sh2-155) | add the `C 9` identifier, or alias the `sh2.csv` row |
| C14 | Double Cluster (NGC 869 / 884) | add the `C 14` identifier to one row and alias the other |
| C41 | Hyades (Mel 25) | add a row |
| C99 | Coalsack | add a row |

Search gains these objects as a side effect, and so does Tonight's Sky except M40 and C41: `planningCull` drops M40 as a star (`**`) and C41 as an open cluster with no magnitude, so the shelf never offers those two. Positions and sizes come from OpenNGC's addendum where it has them.

## Tests

- Daemon: `RegisterFrameAsync` stores pointing only for J2000 and sets `captured_by_ara`; the backfill pass fills from a FITS header fixture, marks a NINA-style header (no Ara `SWCREATE`) as not Ara, sets `pointing_probed_utc` on a file without cards, and is a no-op on the second run; `album-frames` honours `since`, excludes foreign frames and reports `total_lights`.
- Client (pure Dart): containment on a synthetic frame (object at centre, at half the short side, just outside it, at a corner); alias fallback with `M31`, `M 31`, `Messier 31`; tier thresholds at the boundaries; aggregate fields; merge by `frame_id`, including a `since` response that only re-delivers cached rows. (The count reload rule is gone: the collection-cache bullet below replaces it.)
- Album screen widget test with a fake callback and neither shell: a tap on a missing card's action calls the callback with that `PlanningDso`.
- Catalog: after the data fix, the Messier Book has 110 cards and the Caldwell Book 109.
- Catalog (#1629): the RCW Book has 181 Cards (every `rcw.csv` row, a position each), M8, M16, M17, M20, C 69, C 92 and C 100 among them, while Messier keeps 110 and Caldwell 109; a frame of an object in two Books counts in both chips; with every catalog shown the shared object is one Card, its Messier or Caldwell one; with RCW alone it is the RCW Card carrying the Messier or Caldwell Art; a Gum number finds its RCW object; `rcw.csv` fails on a short file or a shifted column.
- Catalog (#1887): the NGC Book has 7,996 Cards, the IC Book 5,341 and the Sharpless Book 312 (the counts the bundle yields), with NGC 891, IC 1805 and Sh2-129 among them; Messier, Caldwell and RCW keep 110, 109 and 181; every key of the common-names table names a row in the bundle; a nickname finds its object by search (Flying Bat finds Sh2-129; Seagull Nebula lists both IC 2177 and Sh2-292); a new IC Card (IC 1805) shows its nickname on the front and the back; matching through the index credits exactly the frames a scan of every object does (an object on the circle's edge and one inside its edge allowance, an RA wrap, a corrupt pointing past the pole, folded names); the six Books against 2,000 position and 200 name-only frames read each Card and each frame a few times only (counted, not timed); the Tonight shelf follows a catalog chip and a refresh while the Album stays open.
- Collection cache ([#1535](https://github.com/open-astro/openastro-ara/issues/1535), pure Dart): a newer `updated_utc` replaces a cached row; a full reply with fewer rows removes nothing; a Tier never drops; Night grouping across local midnight and on a spring-forward day; the sub column picks the most common exposure.
- Card widgets: a Card with no Art shows the Placeholder; a missing Card shows dimmed Art; the back shows the latest four Nights and a totals row with the full count; every Card's credit is in the licence registry.

## Slices

Each slice is one PR against `master`, in this order; each lists the spec section it implements.

1. Catalog data fix + `GLOSSARY.md` terms.
2. Daemon: columns, capture path, rescan parsing, backfill pass, tests.
3. Daemon: `album-frames` endpoint, tests.
4. Client: album state, matching, aggregates, tiers, pure tests.
5. Client: album screen, card flip, shelf, widget test with a fake callback.
6. Simple Mode: rail menu item, callback implementation.
7. Art and data ([#1535](https://github.com/open-astro/openastro-ara/issues/1535)): manifest, script, the 219-Card Art set with contact-sheet review, trivia and distances, credits in About.
8. Client ([#1535](https://github.com/open-astro/openastro-ara/issues/1535)): collection cache with the merge rule and Night grouping, card front on Art plus Placeholder, the baseball-card back. Removes slice 4's count reload (`needsFullReload` and its test).

## Known limits

- Frames captured with no focal length in the profile, or with no pixel size in the profile and none reported by the camera, have no pixel scale and rely on the alias fallback.
- Gold at 5 h is fixed regardless of focal length; wide-field rigs reach it faster.
- The collection cache has no reset in v1; a wrongly credited Card stays until app data is cleared.
- Distance and the "Did you know?" line are curated by hand per Card, so they are only as current as the manifest.
- A collected card whose object is outside the planning cull or below the horizon shows no altitude or rise when handed to the plan sheet.
