# The app talks to AlpacaBridge only to find, set up and update an SBC, and for its remote access

Status: proposed

## Context

The app reaches a rig through Ara Server ([0002](0002-headless-daemon-and-flutter-client.md)), and Ara Server reaches the equipment through AlpacaBridge ([0003](0003-alpaca-only-equipment.md)). A new SBC runs AlpacaBridge alone. Nothing on it answers the app, so a person had to install Ara Server over SSH before the app could show anything.

AlpacaBridge already answers on the network, runs its own updates from the package server, and has a root helper for them. It can install Ara Server and Ara Guider the same way. The app then needs a way to find such an SBC, to start the installation and to follow it, while there is no Ara Server to ask.

A person away from home reaches the rig through a VPN ([0005](0005-trusted-lan-single-client.md)). Tailscale is the one that needs no change to a router, but to install it and to link it took SSH. AlpacaBridge is on every SBC, with or without Ara, and already has the root helper that installs packages, so Tailscale's installation belongs there (#2552).

## Decision

The app talks to AlpacaBridge itself for four things: to find an SBC that has no Ara Server, to set it up, to update what is installed on it, and to turn its remote access through Tailscale on and off. AlpacaBridge does the work and holds the package names, the download server and the root helper. The app sends no package name and no version. It asks for the status, starts the check or the installation, follows it, and says in its own words what AlpacaBridge reports by code. A reason that only AlpacaBridge can name, for example which package is broken, is shown in its words.

Everything else goes through Ara Server, as before: equipment, sequences, settings, pictures. The app does not read a device from AlpacaBridge and does not command one.

The calls are the ones under `/management/v1/` for the description, the clock, the name of the SBC's own Wi-Fi, AlpacaBridge's update, the suite and Tailscale. They sit in one file of the client, `box_api.dart`, and the question "is this our AlpacaBridge" sits in the discovery service. The app accepts only an AlpacaBridge that names OpenAstro as its maker; another Alpaca server on the network is not asked anything more.

An update restarts AlpacaBridge and Ara Server, so it must never begin on a rig in use. AlpacaBridge knows only its own cameras and mounts, and older versions of it refuse nothing. So before the app changes anything, the clock included, and again right before it starts an update or an installation, it asks Ara Server itself whether the rig is free ([0025](0025-rig-occupancy-is-one-register.md)). No clear answer counts as busy.

Remote access can restart Tailscale, but it restarts neither AlpacaBridge nor Ara Server nor Ara Guider. Its installation takes the SBC's network and disk, so that one step asks Ara Server first too. So does Turn on while Tailscale does not answer, because it can finish an installation that was cut off. Turn on where Tailscale is installed and answers, Turn off and Unlink do not ask: a person who finds a stranger's account on the rig must be able to shut it out while the rig works too.

Two things still hold Turn off and Unlink back. Only one remote access action runs at a time, so neither can be pressed while another one runs. And Unlink needs internet on the SBC: without it remote access goes off, but the SBC stays linked, and a person has to press Unlink again when there is internet.

AlpacaBridge asks nobody to prove that the SBC is theirs, because it has no login. So the page names the linked account whenever Tailscale on the SBC answers and names it, also while remote access is off. Otherwise it says that the account is not known. It also says who can control the rig. To keep the SBC's own network private is the owner's part.

An update also takes the rig away from every device that uses it. When Ara Server stops answering, the app reads the status from AlpacaBridge before it warns of a lost rig.

## Rules

1. The client calls AlpacaBridge in two files only: `box_api.dart` for the set-up, the update and the remote access of an SBC, and `server_discovery_service.dart` for its description. Scope: `client/openastroara_client/lib/**/*.dart`. Checked by: `test/services/bridge_calls_test.dart`.
2. The client uses AlpacaBridge's `/management/v1/` routes and none of its device routes (`/api/v1/`), so equipment is read and commanded through Ara Server alone. Scope: `client/openastroara_client/lib/services/box_api.dart`. Checked by: `test/services/bridge_calls_test.dart`, review (a request that leaves `/management/v1/`).
3. The client sends AlpacaBridge no package name, version or download address; an installation request has no body, and neither has one that changes remote access. Scope: `client/openastroara_client/lib/services/box_api.dart`. Checked by: `test/services/box_api_test.dart` ("an install names nothing, and a refusal gives the reason", "a press sends no body, and an AlpacaBridge without remote access answers null").
4. Opening the set-up page, Software & updates or Remote access changes nothing on the SBC; the first change follows a press of Start, Update now, Try again, Turn on, Turn off or Unlink. Scope: `client/openastroara_client/lib/state/box_state.dart`, `client/openastroara_client/lib/state/software_state.dart`, `client/openastroara_client/lib/state/remote_access_state.dart`. Checked by: `test/state/box_state_test.dart` ("Start checks, installs, shows each step, and ends at the new rig"), `test/state/software_state_test.dart` ("happens when the page opens, unless the SBC looked today, and on Check again"), `test/state/remote_access_state_test.dart` ("opening the page changes nothing on the SBC, and it is asked often only while something happens (#2552)").
5. To set up or update an SBC, the app asks Ara Server whether the rig is free before it changes anything on it, the clock included, and again right before it starts an update or an installation, AlpacaBridge's own update included. It goes on only after a yes, or when nobody listens on Ara Server's port. Scope: `client/openastroara_client/lib/state/box_state.dart`. Checked by: `test/state/software_state_test.dart` ("changes nothing on a rig in use, or one that does not say so clearly, not even its clock", "asks the rig once more right before the press, also before the own update of AlpacaBridge").
6. The app asks Ara Server whether the rig is free before it has Tailscale installed, and before it turns remote access on while Tailscale does not answer. It goes on only after a yes or when nobody listens on Ara Server's port. Turning remote access off and unlinking the SBC are never refused for a rig in use. Scope: `client/openastroara_client/lib/state/remote_access_state.dart`. Checked by: `test/state/remote_access_state_test.dart` ("an installation waits for a free rig, and says why (#2552)", "a rig in use holds back no Turn off, no Unlink and no Turn on without an installation (#2552)").
7. The Remote access page names the linked Tailscale account whenever Tailscale on the SBC answers and names it, also while remote access is off or has expired. Otherwise it says that the account is not known, and still offers Unlink, and Turn off while remote access is on or may be on. Scope: `client/openastroara_client/lib/screens/settings/panels/remote_access_panel.dart`. Checked by: `test/screens/settings/remote_access_panel_test.dart` ("the account stays in view while it is linked, also when it is off or has expired (#2552)", "an account that nobody can name is called unknown, and can be unlinked (#2552)", "a Tailscale that does not answer can be turned on, turned off and unlinked (#2552)").
8. The address of Tailscale's sign-in page is shown on the Remote access page only, as a button and a QR code, and goes into no log and no file: whoever opens it can link the SBC to their own account. Scope: `client/openastroara_client/lib/services/box_api.dart`, `client/openastroara_client/lib/state/remote_access_state.dart`, `client/openastroara_client/lib/screens/settings/panels/remote_access_panel.dart`. Checked by: review (`loginUrl` passed to a log call, an exception text, a saved file or a report).

## Alternatives rejected

- **The app installs over SSH**: no change to AlpacaBridge, but the app would need the SBC's password and would run commands as root on it.
- **A small Ara service on every image that only installs**: the app would keep one partner, but that is one more service to ship, update and secure, for a job that AlpacaBridge does for itself already.
- **The person installs with a command on the SBC**: nothing to build, but it needs a terminal, and a phone has none.
- **Ara Server installs Tailscale itself**: no new call to AlpacaBridge, but Ara Server holds no root privilege ([0017](0017-the-daemon-holds-no-root-privilege.md)), so a second root helper would install packages beside the one AlpacaBridge has, and an SBC without Ara would have no remote access.
- **A proof that the SBC is the person's own before it can be linked**, such as a button on it or a code on a screen: safer on a shared network, but most SBCs have neither, and every device on that network can already move the mount.
- **Ara Server is on every image from the start**: no installation at all on a new image, but it does not help an SBC that has AlpacaBridge today.

## Consequences

- The app now depends on a second API. The two repositories hold the same sample answers in their tests, and neither changes the contract alone.
- AlpacaBridge's management routes have no login, as Ara Server's have none ([0005](0005-trusted-lan-single-client.md)). A device on the same network can start the installation or an update. It can start only the packages that AlpacaBridge itself names.
- Anybody on the SBC's network can link it to their own Tailscale account, and everybody whom that account lets in can control the rig, its mount included, from anywhere. Remote access makes the trusted network of [0005](0005-trusted-lan-single-client.md) as large as the Tailscale network, so its owner decides who is on it.
- An SBC whose AlpacaBridge is older than the suite routes, or than the update of installed parts, needs two steps: its own update, then the rest. AlpacaBridge's own update has no way back to the old version; the second step has.
- An Ara Server that is still starting refuses a connection as one that is not there does. So on an SBC that may have one, the app waits 30 seconds before it believes that there is none, and Start or Update now takes that long.
- An SBC with an old AlpacaBridge, or one on which an installation or an update goes on or once broke off, cannot say whether it is new or a rig whose Ara Server is down. So the app never offers a rig of the running session as new; it knows that rig by its address, or by the name of the SBC's own Wi-Fi. A person who has used a rig before is offered such an SBC only when they ask for a new one, and only after it has answered for 30 seconds without an Ara Server.
- After a restart of the app, a person who asks for a new SBC can still be offered their own rig while its Ara Server is down. The page says before Start that AlpacaBridge restarts and that the equipment is disconnected; the set-up then finds everything installed. This stays, because it is also the way to an SBC whose card was written anew.

## How to reverse

Delete `box_api.dart`, `box_state.dart`, `software_state.dart`, `setup_box_screen.dart`, `software_panel.dart`, `new_box_rows.dart`, `box_parts.dart` and `update_dot.dart` with their call sites, the second search in the discovery service, and their tests. What warns of a lost rig then reads `shutdown_state.dart` again instead of `rigAwayProvider`. An SBC then gets its updates from AlpacaBridge's own page or from apt, and a new SBC needs Ara Server on its image, or an installation by hand. AlpacaBridge can keep its suite routes without the app.

Remote access alone goes with `remote_access_state.dart`, `remote_access_panel.dart`, the `tailscale` calls of `box_api.dart` and the `qr` package. An SBC that is linked stays linked then, until somebody unlinks it on AlpacaBridge's own page (This box).

## Links

- [A headless daemon on the rig and a Flutter client](0002-headless-daemon-and-flutter-client.md)
- [Equipment is controlled only through ASCOM Alpaca](0003-alpaca-only-equipment.md)
- [A trusted LAN with one controlling client](0005-trusted-lan-single-client.md)
- [The daemon holds no root privilege, and root work runs in polkit-scoped helper units](0017-the-daemon-holds-no-root-privilege.md)
