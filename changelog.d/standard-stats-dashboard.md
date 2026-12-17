### Breaking changes
- **The Stats charts and Export CSV are gone from the app**: Standard no longer shows the list of hours per target, the charts of focus against temperature, guiding and frame quality, or the Pi's performance, and it no longer exports to CSV or AstroBin. The rig still serves the exports. **After upgrading:** open `http://<your rig's address>/api/v1/stats/export/csv?scope=sessions` in a browser, with the address and port the app connects to, for the CSV (`scope=frames` for every frame), or `/api/v1/stats/export/astrobin?target=M31` for AstroBin.

### Changed
- **Standard has Simple's Stats page**: your total hours big at the top, the calendar of your nights under it, then your best frames, and your records and badges.
