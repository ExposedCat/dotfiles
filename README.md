# Dotfiles

Fedora 45 x86_64 workstation with a Hyprland and UWSM session, a Quickshell
desktop, and a Fedora `dev` Distrobox. This branch supports both Fedora
Workstation and a clean Fedora installation with no desktop environment.

## Setup

For a clean Hyprland-only system, boot the
[Fedora Everything 45 network installer](https://fedoraproject.org/misc/#everything)
and choose **Fedora Custom Operating System**. On the installed system, sign
in at a text console as your normal user. Install Git with `sudo dnf5 install git`
if needed, then clone this branch. See [What to restore](#what-to-restore)
before starting your first desktop session.

```bash
./_scripts/bootstrap
./containers/dev/create
./hyprland/manage install
uwsm start -e -D Hyprland hyprland.desktop
```

On Fedora Workstation, you can select **Hyprland (uwsm-managed)** in GDM
after installing the Hyprland configuration. On a minimal installation the
`uwsm` command above is enough. The [host bootstrap](hyprland-packages.md)
installs the required standalone GNOME services and schemas.

Open a terminal in Hyprland and run the loader from the host shell. In the
default Ptyxis window, the Bash profile opens a host shell.

```bash
./_scripts/load --desktop-only --skip-auto-login
./hyprland/manage check
./xdg-desktop-portal/manage check
./services/secrets/manage check
```

The desktop pass installs the portal, keyring service, audio profiles, and
desktop preferences. Then run `./_scripts/load --skip-auto-login` to add the
Flatpaks, FLSUN presets, and locally built apps, including the screen recorder.
The default `./_scripts/load` also configures greetd after the rest succeeds.

`./_scripts/dump` captures selected installed settings back into the checkout.
It stages all sources before updating files. Review `git diff` afterward.
Hyprland's source configuration is edited directly in `hyprland/config/`.

## What to restore

- The repo restores the [HP and Dell monitor layout](hyprland/config/modules/monitors.lua),
  [ALSA profiles](alsa-card-profile/mixer/profile-sets), [WirePlumber rules](wireplumber/wireplumber.conf.d),
  and [PipeWire settings](pipewire/pipewire.conf.d). Monitor descriptions are matched
  at login. The audio rules match the HDMI card's PCI address and the PodMic's
  device ID, so check those identifiers if the hardware or slot changes.
- The full loader restores the [FLSUN i3 C Plus presets](apps/README.md#prusaslicer-presets)
  into the PrusaSlicer Flatpak profile. Existing presets take precedence.
- Back up personal files, Flatpak app data under `~/.var/app`,
  `~/.config/openlogi/`, and any custom icon theme under `~/.local/share/icons`.
  Restore them to the new home directory. OpenLogi's
  [portable bindings](apps/README.md#openlogi-settings) use the current home
  directory on either install.
- To keep saved credentials, restore `~/.local/share/keyrings/v1/` before
  starting oo7. Restore the GOA account settings in `~/.config/goa-1.0/` if
  needed. The keyring remains protected by its original password. Reseal it
  after reinstall so auto-login can unlock it on the new system.

Open **Online Accounts** in the launcher to add accounts or sign in again
using the standalone GOA settings app.

## Hyprland

```bash
./hyprland/manage install
./hyprland/manage check
./xdg-desktop-portal/manage install
./xdg-desktop-portal/manage check
```

**Install replaces `~/.config/hypr/`** with the managed configuration and native
helper, carrying forward the portal's generated `xdph.conf`. It validates the
staged configuration and restores the previous directory if the live reload
fails. The installer keeps the ten most recent full snapshots in
`~/.local/state/dotfiles/hyprland/backups/`.

```bash
./hyprland/manage backups
./hyprland/manage rollback           # Latest pre-install snapshot
./hyprland/manage rollback BACKUP_ID # Specific snapshot
```

The live reload uses the Hyprland session environment. Run the commands from
that session when applying changes to a running desktop.

| Shortcut | Action |
| --- | --- |
| `Super+Space` | Launcher |
| `Super+Return` | Ptyxis terminal |
| `Super+N` | Notification center |
| `Super+Shift+V` | Clipboard history |
| `Super+L` | Lock |
| `Print` / `Alt+Print` | Region / window screenshot |
| `Ctrl+Shift+Alt+R` | Screen recording |
| `Super+0` | Pick a screen color |

See the [full keybindings](hyprland/config/modules/keybindings.lua) and
[native helpers](hyprland/native/README.md). The portal uses Nautilus for file
selection and the custom Quickshell picker for sharing. Finish any active
portal requests or screen sharing before reinstalling it.

To share a region, select a monitor and click **Select region…** to open the
screenshot selector. Drag on that monitor, then click the screen-share icon
or press any key except Escape to confirm. Escape cancels the request.

## Auto-login and keyring

After verifying Hyprland, run `./services/login/manage install` and reboot to
activate auto-login. After logout, greetd shows a text login prompt.
`./services/login/manage check` verifies the setup. The `revert` action selects
GDM if it is installed, otherwise it restores a text login on the next boot.

For automatic oo7 unlocking, run `./services/secrets/manage seal` as your
normal user after restoring or creating the oo7 login keyring. Enter the
password that opens the keyring. The script tests the password against a
private copy of the keyring and saves an encrypted systemd user credential.
The credential is tied to the account and OS installation, so regenerate it
after a reinstall or keyring password change. The next boot uses the new
credential.

## Other entry points

| Path | Purpose |
| --- | --- |
| [Desktop apps](apps/README.md) | Desktop Flatpaks, FLSUN presets, and pinned Bazecor, Brevlada, OpenLogi, and `wl-screenrec` builds. |
| [Ptyxis](ptyxis/manage) | Ptyxis preferences, Fish in the `dev` container, font fallback, and the default terminal for applications that use XDG terminal selection. |
| [Sleep](services/sleep/manage) | Deep sleep, wake diagnostics, and Logi Bolt wake rules. |
| [mDNS](services/mdns/manage) | Resolve `.local` hostnames. Use `check` to verify. |
| [Dev container](containers/dev/Containerfile) | Fedora 44 build environment with Fish, pm3, `tito`, and the GitHub CLI, exported to the host under `~/.local/bin/` (COPR builds are triggered from the web UI after pushing a `tito` tag; no COPR API token needed). Rerun `containers/dev/setup-host-commands` inside `dev` if a package update replaces the Flatpak or `xdg-open` forwarding. |
| [Agent setup](claude/install) | Install shared global instructions and repo skills across Codex, Claude, Antigravity, and OpenCode. |

Build output, local snapshots, and preview artifacts stay outside this checkout.
Use the [isolated GUI skill](codex/skills/isolated-gui/SKILL.md) for GUI checks.
