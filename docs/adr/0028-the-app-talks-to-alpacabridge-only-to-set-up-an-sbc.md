# The app talks to AlpacaBridge only to find, set up and update an SBC

Status: proposed

## Context

The app reaches a rig through Ara Server ([0002](0002-headless-daemon-and-flutter-client.md)), and Ara Server reaches the equipment through AlpacaBridge ([0003](0003-alpaca-only-equipment.md)). A new SBC runs AlpacaBridge alone. Nothing on it answers the app, so a person had to install Ara Server over SSH before the app could show anything.

AlpacaBridge already answers on the network, runs its own updates from the package server, and has a root helper for them. It can install Ara Server and Ara Guider the same way. The app then needs a way to find such an SBC, to start the installation and to follow it, while there is no Ara Server to ask.

## Decision

The app talks to AlpacaBridge itself for three things: to find an SBC that has no Ara Server, to set it up, and to update what is installed on it. AlpacaBridge does the work and holds the package names, the download server and the root helper. The app sends no package name and no version. It asks for the status, starts the check or the installation, follows it, and says in its own words what AlpacaBridge reports by code.

Everything else goes through Ara Server, as before: equipment, sequences, settings, pictures. The app does not read a device from AlpacaBridge and does not command one.

The calls are the ones under `/management/v1/` for the description, the clock, the name of the SBC's own Wi-Fi, AlpacaBridge's update and the suite. They sit in one file of the client, `box_api.dart`, and the question "is this our AlpacaBridge" sits in the discovery service. The app accepts only an AlpacaBridge that names OpenAstro as its maker; another Alpaca server on the network is not asked anything more.

## Rules

1. The client calls AlpacaBridge in two files only: `box_api.dart` for the set-up and update of an SBC, and `server_discovery_service.dart` for its description. Scope: `client/openastroara_client/lib/**/*.dart`. Checked by: `test/services/bridge_calls_test.dart`.
2. The client uses AlpacaBridge's `/management/v1/` routes and none of its device routes (`/api/v1/`), so equipment is read and commanded through Ara Server alone. Scope: `client/openastroara_client/lib/services/box_api.dart`. Checked by: `test/services/bridge_calls_test.dart`, review (a request that leaves `/management/v1/`).
3. The client sends AlpacaBridge no package name, version or download address; an installation request has no body. Scope: `client/openastroara_client/lib/services/box_api.dart`. Checked by: `test/services/box_api_test.dart` ("an install names nothing, and a refusal gives the reason").
4. Opening the set-up page changes nothing on the SBC; the first change follows a press of Start or Try again. Scope: `client/openastroara_client/lib/state/box_state.dart`. Checked by: `test/state/box_state_test.dart` ("Start checks, installs, shows each step, and ends at the new rig").

## Alternatives rejected

- **The app installs over SSH**: no change to AlpacaBridge, but the app would need the SBC's password and would run commands as root on it.
- **A small Ara service on every image that only installs**: the app would keep one partner, but that is one more service to ship, update and secure, for a job that AlpacaBridge does for itself already.
- **The person installs with a command on the SBC**: nothing to build, but it needs a terminal, and a phone has none.
- **Ara Server is on every image from the start**: no installation at all on a new image, but it does not help an SBC that has AlpacaBridge today.

## Consequences

- The app now depends on a second API. The two repositories hold the same sample answers in their tests, and neither changes the contract alone.
- AlpacaBridge's management routes have no login, as Ara Server's have none ([0005](0005-trusted-lan-single-client.md)). A device on the same network can start the installation. It can start only the packages that AlpacaBridge itself names.
- An SBC whose AlpacaBridge is older than the suite routes needs two steps: its own update, then the installation.
- An SBC with an old AlpacaBridge, or one on which an installation once broke off, cannot say whether it is new or a rig whose Ara Server is down. So the app never offers a rig of the running session as new; it knows that rig by its address, or by the name of the SBC's own Wi-Fi. A person who has used a rig before is offered such an SBC only when they ask for a new one, and only after it has answered for 30 seconds without an Ara Server.
- After a restart of the app, a person who asks for a new SBC can still be offered their own rig while its Ara Server is down. The page says before Start that AlpacaBridge restarts and that the equipment is disconnected; the set-up then finds everything installed. This stays, because it is also the way to an SBC whose card was written anew.

## How to reverse

Delete `box_api.dart`, `box_state.dart`, `setup_box_screen.dart`, `new_box_rows.dart` with their two call sites, the second search in the discovery service, and their tests. The code stands alone. A new SBC then needs Ara Server on its image, or an installation by hand. AlpacaBridge can keep its suite routes without the app.

## Links

- [A headless daemon on the rig and a Flutter client](0002-headless-daemon-and-flutter-client.md)
- [Equipment is controlled only through ASCOM Alpaca](0003-alpaca-only-equipment.md)
- [A trusted LAN with one controlling client](0005-trusted-lan-single-client.md)
- [The daemon holds no root privilege, and root work runs in polkit-scoped helper units](0017-the-daemon-holds-no-root-privilege.md)
