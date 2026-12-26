# The app talks to AlpacaBridge only to find, set up and update an SBC

Status: proposed

## Context

The app reaches a rig through Ara Server ([0002](0002-headless-daemon-and-flutter-client.md)), and Ara Server reaches the equipment through AlpacaBridge ([0003](0003-alpaca-only-equipment.md)). A new SBC runs AlpacaBridge alone. Nothing on it answers the app, so a person had to install Ara Server over SSH before the app could show anything.

AlpacaBridge already answers on the network, runs its own updates from the package server, and has a root helper for them. It can install Ara Server and Ara Guider the same way. The app then needs a way to find such an SBC, to start the installation and to follow it, while there is no Ara Server to ask.

## Decision

The app talks to AlpacaBridge itself for three things: to find an SBC that has no Ara Server, to set it up, and to update what is installed on it. AlpacaBridge does the work and holds the package names, the download server and the root helper. The app sends no package name and no version. It asks for the status, starts the check or the installation, follows it, and says in its own words what AlpacaBridge reports by code. A reason that only AlpacaBridge can name, for example which package is broken, is shown in its words.

Everything else goes through Ara Server, as before: equipment, sequences, settings, pictures. The app does not read a device from AlpacaBridge and does not command one.

The calls are the ones under `/management/v1/` for the description, the clock, the name of the SBC's own Wi-Fi, AlpacaBridge's update and the suite. They sit in one file of the client, `box_api.dart`, and the question "is this our AlpacaBridge" sits in the discovery service. The app accepts only an AlpacaBridge that names OpenAstro as its maker; another Alpaca server on the network is not asked anything more.

An update restarts AlpacaBridge and Ara Server, so it must never begin on a rig in use. AlpacaBridge knows only its own cameras and mounts, and older versions of it refuse nothing. So before the app changes anything, the clock included, and again right before it starts an update or an installation, it asks Ara Server itself whether the rig is free ([0025](0025-rig-occupancy-is-one-register.md)). No clear answer counts as busy.

An update also takes the rig away from every device that uses it. When Ara Server stops answering, the app reads the status from AlpacaBridge before it warns of a lost rig.

## Rules

1. The client calls AlpacaBridge in two files only: `box_api.dart` for the set-up and update of an SBC, and `server_discovery_service.dart` for its description. Scope: `client/openastroara_client/lib/**/*.dart`. Checked by: `test/services/bridge_calls_test.dart`.
2. The client uses AlpacaBridge's `/management/v1/` routes and none of its device routes (`/api/v1/`), so equipment is read and commanded through Ara Server alone. Scope: `client/openastroara_client/lib/services/box_api.dart`. Checked by: `test/services/bridge_calls_test.dart`, review (a request that leaves `/management/v1/`).
3. The client sends AlpacaBridge no package name, version or download address; an installation request has no body. Scope: `client/openastroara_client/lib/services/box_api.dart`. Checked by: `test/services/box_api_test.dart` ("an install names nothing, and a refusal gives the reason").
4. Opening the set-up page or Software & updates changes nothing on the SBC; the first change follows a press of Start, Update now or Try again. Scope: `client/openastroara_client/lib/state/box_state.dart`, `client/openastroara_client/lib/state/software_state.dart`. Checked by: `test/state/box_state_test.dart` ("Start checks, installs, shows each step, and ends at the new rig"), `test/state/software_state_test.dart` ("happens when the page opens, unless the SBC looked today, and on Check again").
5. The app asks Ara Server whether the rig is free before it changes anything on an SBC, the clock included, and again right before it starts an update or an installation, AlpacaBridge's own update included. It goes on only after a yes, or when nobody listens on Ara Server's port. Scope: `client/openastroara_client/lib/state/box_state.dart`. Checked by: `test/state/software_state_test.dart` ("changes nothing on a rig in use, or one that does not say so clearly, not even its clock", "asks the rig once more right before the press, also before the own update of AlpacaBridge").

## Alternatives rejected

- **The app installs over SSH**: no change to AlpacaBridge, but the app would need the SBC's password and would run commands as root on it.
- **A small Ara service on every image that only installs**: the app would keep one partner, but that is one more service to ship, update and secure, for a job that AlpacaBridge does for itself already.
- **The person installs with a command on the SBC**: nothing to build, but it needs a terminal, and a phone has none.
- **Ara Server is on every image from the start**: no installation at all on a new image, but it does not help an SBC that has AlpacaBridge today.

## Consequences

- The app now depends on a second API. The two repositories hold the same sample answers in their tests, and neither changes the contract alone.
- AlpacaBridge's management routes have no login, as Ara Server's have none ([0005](0005-trusted-lan-single-client.md)). A device on the same network can start the installation or an update. It can start only the packages that AlpacaBridge itself names.
- An SBC whose AlpacaBridge is older than the suite routes, or than the update of installed parts, needs two steps: its own update, then the rest. AlpacaBridge's own update has no way back to the old version; the second step has.
- An Ara Server that is still starting refuses a connection as one that is not there does. So on an SBC that may have one, the app waits 30 seconds before it believes that there is none, and Start or Update now takes that long.
- An SBC with an old AlpacaBridge, or one on which an installation or an update goes on or once broke off, cannot say whether it is new or a rig whose Ara Server is down. So the app never offers a rig of the running session as new; it knows that rig by its address, or by the name of the SBC's own Wi-Fi. A person who has used a rig before is offered such an SBC only when they ask for a new one, and only after it has answered for 30 seconds without an Ara Server.
- After a restart of the app, a person who asks for a new SBC can still be offered their own rig while its Ara Server is down. The page says before Start that AlpacaBridge restarts and that the equipment is disconnected; the set-up then finds everything installed. This stays, because it is also the way to an SBC whose card was written anew.

## How to reverse

Delete `box_api.dart`, `box_state.dart`, `software_state.dart`, `setup_box_screen.dart`, `software_panel.dart`, `new_box_rows.dart`, `box_parts.dart` and `update_dot.dart` with their call sites, the second search in the discovery service, and their tests. What warns of a lost rig then reads `shutdown_state.dart` again instead of `rigAwayProvider`. An SBC then gets its updates from AlpacaBridge's own page or from apt, and a new SBC needs Ara Server on its image, or an installation by hand. AlpacaBridge can keep its suite routes without the app.

## Links

- [A headless daemon on the rig and a Flutter client](0002-headless-daemon-and-flutter-client.md)
- [Equipment is controlled only through ASCOM Alpaca](0003-alpaca-only-equipment.md)
- [A trusted LAN with one controlling client](0005-trusted-lan-single-client.md)
- [The daemon holds no root privilege, and root work runs in polkit-scoped helper units](0017-the-daemon-holds-no-root-privilege.md)
