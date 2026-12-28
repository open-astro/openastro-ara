### Fixed (rotator)
- **Verify Position no longer says the rotator was synced when it was not** (#1545): when the rotator's driver refused the angle, Ara logged it at debug level and the check still reported the angle as synced. The check now reports no sync and logs a warning. Center and Rotate goes on without the sync, as before, because its turn is relative, and logs a warning.
