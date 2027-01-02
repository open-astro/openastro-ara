### Fixed (connection)
- **The search for a rig no longer looks through a Tailscale network** (connection, #2552): on a Linux or Windows computer with Tailscale, the app took the Tailscale connection for the local network and asked each address near its own. It now leaves that network alone, as it does for other VPNs. To reach a rig through Tailscale, type its address.
