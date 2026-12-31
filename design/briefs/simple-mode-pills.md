# Simple Mode message pills: design brief (phase A)

Shaped 2026-11-02 (`/impeccable shape`). Paperclip: ALP-4825 (part of ALP-4810). Parent brief: [`simple-mode.md`](simple-mode.md). Visual rules: `DESIGN.md`, "Simple Mode: Image First".

## Job and audience

- **Who:** the Simple Mode user, at the rig or on the couch, at night, mid-task, often half dark-adapted.
- **Job:** learn what just happened (a result, a failure, a question) without a popup. Messages sit in the image, out of the way, and never block a control.
- **Mode:** Operate. Precision and restraint; nothing decorative.

## The kinds

| Kind | Look | Lifetime |
|---|---|---|
| Result | green dot, title, optional detail | fades after 10 s |
| Refused (nothing went wrong) | amber dot and outline | fades after 10 s |
| Error | red outline, title, detail in `error-text` | fades after 20 s on screen, or on ×; one that must be read (a failed step of Emergency Stop) stays until × |
| Warning (done, but the rig needs a look) | amber dot and outline | stays until × |
| Question | amber outline, title, its buttons | stays until answered |
| News (a newer version of the app) | grey dot | stays until × |

The outline shows only on a pill that stands free. In the status card the dot carries the colour, and a warning has an amber tint.

## Placement and stacking

Decided on the mock (2026-11-02, option A, one line): the corners are re-dealt.

- Message pills stack in the **top-left** corner, under the strip; under the Preflight strip or offer only when it would overlap them (a wide window keeps them beside it, 2026-11-13).
- The status lines (what the rig is doing) share the messages' card (#1782, supersedes the top-right status pill): one frosted card in the top-left corner, the status lines first in their stack order, then the messages newest first, each entry behind a hairline. The card is as wide as its widest line up to 420 px, 420 px while a question holds actions, the whole row on a phone. "+N more" folds messages only. Nothing is drawn while there is no line and no message.
- The plan squares move to the **bottom-right**, above the bottom row.
- Newest on top; as many as fit above the bar upright, and in the room that the open panel leaves under the banner sideways (2026-12-24; above the left rail until then), the rest fold into "+N more", at the end of the newest pill when there is no room below.
- In the immersive view errors and questions stay; results fade as usual.

## What switches in phase A

Simple Mode only. One call (`userNotifier(context)`) shows a pill in Simple Mode and today's snackbar in Standard Mode, so Standard Mode is unchanged.

- Focus: nudge errors.
- Polar align: start, stop and take-frame errors.
- Take One, live view and abort errors (shared with the Live tab).
- The Emergency Stop result.
- The planetarium's "needs internet" note.
- Target search without its dialog: a name the server resolves centres the sky; pasted coordinates give an error pill.
- Emergency Stop from a keyboard or screen reader: press again within 3 s (the button reads PRESS AGAIN, and screen readers announce it) instead of the confirm dialog. Standard Mode keeps its dialog.

## Access and motion

- Each pill is announced to screen readers when it appears.
- × and question buttons are at least 44 px.
- Reduced motion: no slide, the pill just appears and disappears.
- Night mode tints the pills like everything else (in-app, so the red filter applies; a system notification would not, which is one reason these are not OS notifications).

## Not in phase A

The daemon's prompts: takeover request and session transferred, safety alarm (must stay unmissable, with its audible escalation), bedtime checklist, morning summary, manual filter swap, auto flats and calibration, profile replay. Phase B, next slice, each keeping its automation.

## Status

Phase A built on `feat/simple-mode` (2026-11-02). Phase B (the daemon's prompts) is next.
