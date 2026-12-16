# Planetarium page logic tests

`node --test tool/page_logic/*.test.js` runs the pure logic of
`assets/stellarium/index.html` (GoTo outcome polling, coordinate parsing)
without a browser: `load_page.js` cuts named top-level functions out of the
page and evaluates them in a `node:vm` sandbox with the globals each test
supplies. `whole_page.js` runs both of the page's scripts over a fake document,
sky engine and network, for what its parts do together (a press, a command from
the app). `page_state.test.js` lists every variable the page keeps and what a
change of look or rig does to it; a new one fails until it is on the list. CI runs it in shard 1/3 of the `Client (analyze + test)` job on
Linux, macOS and Windows: on a pull request and on `master`. The merge queue
runs only the Linux shard.
Needs Node 20+; nothing to install. Pass the files, not the directory:
Node 22/24 treat the argument as a pattern and reject a bare directory.

`tool/stellarium_bridge_test/` is the other half — the real engine in headless
Chrome via Docker, for the parts that need WebGL.
