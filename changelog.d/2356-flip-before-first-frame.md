### Fixed

- **A plan that crosses the meridian before its first frame now flips before that frame** (daemon, #2356): Ara asked about the flip only at the plan's imaging steps. When cooling, autofocus or a pause between the go-to and the first frame lasted past the whole flip time, the plan went on without the flip on a mount that reports no pier side, with **Use telescope side of pier** off, and on every mount when more than an hour had passed.
- **A plan with two flip triggers over one target makes the late flip once** (daemon, #2356).
