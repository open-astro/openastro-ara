### Changed (CI)
- **`P5` issues are never marked stale or closed** (`scripts/stale-issues.py`, #2374): some issues labelled `P5` wait for a maintainer decision, so they have no activity by design. The daily run now leaves them open, as it does for `P1` and `P2`. `P3`, `P4` and `P6` issues are marked and closed as before.
