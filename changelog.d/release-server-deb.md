### Breaking changes
- **Ara Server no longer installs a package sent to it over the network** (#1122): `POST /api/v1/server/update` and `POST /api/v1/server/update/{id}/apply` answer 403 (`pushed_updates_off`) with the reason. Ara has no login, so anyone on the rig's network could have installed a package that runs as root. No Ara app uses these routes, and installing with `apt` or `dpkg` on the rig works as before. **After upgrading:** if a tool of your own sends packages this way, set `OPENASTROARA_PUSHED_UPDATE=1` in `/etc/openastroara/server.env` and restart `openastroara-server`, or install the package over ssh.

### Added
- **A ready-made Ara Server package with every release**: from the first release on, `sudo apt install openastroara-server` installs Ara Server from the OpenAstro apt repository, on a 64-bit ARM computer with Debian 13 (trixie) or newer, with the plate solver and the sky catalogs inside. It is free for everyone, and apt is the only place it is published. Each package is installed and started on a clean Debian before it is published. `docs/DEPLOY.md` says how to set it up. There is no ready-made app yet.

### Fixed (packaging)
- **The server package asks for everything it needs**: it now brings `libfontconfig1`, without which image previews fail on a minimal Debian, and `adduser`, without which the install fails there. It also says how much disk space it takes.
