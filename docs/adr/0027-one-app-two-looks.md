# Ara is one app with two looks, and a feature works in both

Status: accepted

## Context

Ara has two designs over one rig: Simple Mode and Standard Mode ([record 0009](0009-simple-mode-is-a-shell-over-the-same-rig.md)). Each was built and fixed on its own, so dozens of features came to work in only one of them. An audit on 2026-12-15 found safety help among them: the question before gear moves during a run was missing in Standard Mode. A person who switched looks lost features, and nothing in a review said so: a pull request that adds a feature to one look is complete by its own tests.

## Decision

We decided (2026-12-15, by the maintainer) that Ara is one app with two looks and one switch between them. A person picks the look they like, not the features they get. Whoever adds or changes a user-facing feature makes it work in Simple Mode, in Simple Mode on a phone and in Standard Mode, in the same pull request. "Works" means that a person can reach it from that look's main screen and use it there.

Simple Mode stays simple. A rare expert feature gets a link in Simple Mode that opens the page Standard Mode uses; it does not get a second panel. Phones always show Simple Mode.

One list in the client, `lib/features/feature_list.dart`, names each feature with its way into each look. The features that one look lacked on that day are in it as gaps. Tests press through every way in, and the list of gaps may only get shorter.

One feature stays in Standard Mode only, on purpose (2026-12-16, by the maintainer): the editor that builds, loads, saves, imports and exports a sequence step by step, because Simple Mode plans targets. The detailed Stats charts with their export were a second one until 2026-12-17, when the maintainer chose Simple Mode's Stats page for both looks and the app dropped them.

## Rules

1. A pull request that adds or changes a user-facing feature makes it work in Simple Mode, in Simple Mode on a phone and in Standard Mode, and keeps the feature's line in the list right. Scope: `client/openastroara_client/lib/screens/**/*.dart`, `client/openastroara_client/lib/widgets/**/*.dart`, `client/openastroara_client/lib/features/feature_list.dart`. Checked by: `test/both_looks/every_way_in_test.dart`, review (a feature added or changed in one look only).
2. Every screen, tab, panel, window, dialog and settings page of the client belongs to a feature in the list. Scope: `client/openastroara_client/lib/screens/**/*.dart`, `client/openastroara_client/lib/widgets/**/*.dart`, `client/openastroara_client/lib/features/feature_list.dart`. Checked by: `test/both_looks/nothing_unlisted_test.dart`.
3. The gaps in the list only get fewer: a pull request closes gaps and adds none. Scope: `client/openastroara_client/lib/features/feature_list.dart`. Checked by: `scripts/check-feature-gaps.py`.
4. Only the maintainer allows one look to go without a feature; the list then says `Allowed` with the reason and the issue, pull request or record that holds the decision. Scope: `client/openastroara_client/lib/features/feature_list.dart`. Checked by: `scripts/check-feature-gaps.py` (it warns of each new one), review (a new `Allowed` whose `decidedIn` holds no decision by the maintainer).
5. A rare expert feature reaches Simple Mode as a link to the page Standard Mode uses, not as a second panel with the same controls. Scope: `client/openastroara_client/lib/screens/simple/**/*.dart`. Checked by: review (a Simple Mode panel that repeats the controls of a settings page).
6. A phone shows Simple Mode, and no setting changes that. Scope: `client/openastroara_client/lib/state/simple_mode_state.dart`. Checked by: `test/state/companion_mode_test.dart`.

## Alternatives rejected

- **Simple Mode offers a chosen part of the features**: the rule until now, and less work per feature, but nobody could say which part, the two looks drifted, and a person found out at night what their look lacked.
- **Merge both looks into one screen**: one layout to maintain, but record 0009 rejected it for a reason that still holds: each audience wants its own density.
- **Keep the list in a document or an issue**: nothing to build, but nothing fails when it goes stale. A list in the code is pressed through on every pull request.
- **Compare the two looks automatically, without a list**: no list to keep, but the same feature has other names and another place in each look, so a machine cannot pair them.

## Consequences

- A feature costs more: a pull request carries two layouts, a phone check, and the words in each language.
- Two people no longer split a feature into "Standard Mode first, Simple Mode later".
- The list is one file that many pull requests touch, so it meets merge conflicts. Each feature is its own block, which keeps them small.
- The way-in tests prove that a feature opens. Whether it then works is up to its own tests.

## How to reverse

Delete the list, `test/both_looks/`, `scripts/check-feature-gaps.py` with its job, and the "Both looks" section of the pull request template. The code is small and stands alone. What does not come back is the parity: after some months without the rule, finding and closing the gaps again costs another audit and a long run of pull requests.

## Links

- [Simple Mode is a second shell over the same rig](0009-simple-mode-is-a-shell-over-the-same-rig.md)
- [`feature_list.dart`](../../client/openastroara_client/lib/features/feature_list.dart)
- [`DESIGN.md`](../../DESIGN.md) ("The Two Densities Rule", "Simple Mode: Image First")
