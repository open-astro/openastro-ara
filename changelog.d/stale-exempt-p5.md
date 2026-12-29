### Changed (CI)
- **Parked issues are never marked stale or closed** (`scripts/stale-issues.py`, #2374): an issue labelled `P5` waits for a maintainer decision, so it has no activity by design. The daily run now leaves it open, as it does for `P1` and `P2`. `P3`, `P4` and `P6` issues are marked and closed as before.
