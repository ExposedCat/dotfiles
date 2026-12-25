# Desktop applications

The locally built apps section of [`_scripts/load`](../_scripts/load) pins and
installs the three packages below. Source checkouts live under
`${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/apps`.

| App | Source and installation |
| --- | --- |
| Fullcor | `Chipi-Chapa-Corp/Fullcor`, independent fork of Bazecor. Installed as `com.chipichapa.Fullcor` from its GitHub Pages Flatpak repository (`https://chipi-chapa-corp.github.io/Fullcor/flatpak/fullcor.flatpakrepo`). See [Fullcor Flatpak](#fullcor-flatpak) for device access and profile migration. |
| OpenLogi | `Chipi-Chapa-Corp/OpenLogi`, branch `feat/gesture-repeat-with-sensitivity`: upstream PRs #2022 and #1245 adopted, plus configurable repeat distance submitted upstream as [#2551](https://github.com/AprilNEA/OpenLogi/pull/2551). Build CLI, desktop and agent together with Rust 1.99.0. Install a versioned directory and use the upstream systemd user unit with the local executable path and graphical session lifecycle. |
| wl-screenrec | Upstream v0.3.1. Build an RPM in the pinned Fedora 45 container against FFmpeg 9. Install through rpm-ostree if that package version is not already installed; a staged RPM takes effect at the next normal reboot. |

Builds run in the development Toolbox (`dev`, or `DOTFILES_BUILD_CONTAINER` when
invoked from the host). The container recipe includes native build dependencies.
wl-screenrec uses its own [Fedora 45 RPM recipe](wl-screenrec). Update the
expected RPM version or release in `_scripts/load` when changing that recipe.
Setting up OpenLogi's device rules can require administrator authentication.

## OpenLogi settings

OpenLogi's sensitivity and axis bias default to upstream behavior. Its repeat
distance defaults to 600 raw movement units. The hold gate, first-swipe travel
and repeat spacing are independent controls. This PC's mouse uses these fields
in its existing `[devices."..."]` table:

```toml
gesture_hold = 0
gesture_sensitivity = 100
gesture_axis_bias = 0
gesture_repeat_distance = 20
```

This removes the time gate and sets both initial travel and subsequent repeat
spacing to 20 raw units. Setup preserves existing device settings on subsequent
runs. Capture logs include `gesture_repeat_distance` to verify the runtime value.

Route media and brightness gestures through the desktop helper rather than
OpenLogi's built-in actions. Its `PlayPause` action picks an MPRIS player on its
own, while the helper controls the player the shell shows:

```toml
["devices"."...".bindings."GestureButton"."Click"]
"RunShellCommand" = "/var/home/kitkat/.config/hypr/bin/dotfiles-desktop desktop media PlayPause"

["devices"."...".bindings."GestureButton"."Left"]
"RunShellCommand" = "/var/home/kitkat/.config/hypr/bin/dotfiles-desktop desktop brightness down"

["devices"."...".bindings."GestureButton"."Right"]
"RunShellCommand" = "/var/home/kitkat/.config/hypr/bin/dotfiles-desktop desktop brightness up"
```

Restart `openlogi-agent.service` after editing the file by hand.

## Fullcor Flatpak

Fullcor is installed from the GitHub Pages Flatpak repository at
`https://chipi-chapa-corp.github.io/Fullcor/flatpak/fullcor.flatpakrepo`
with Flathub as its runtime source.

Fullcor checks for `/etc/udev/rules.d/60-dygma.rules` on startup and prompts
if it needs to install the rule. If the Flatpak cannot install it, Fullcor
shows the command to run on the host. The Flatpak uses the host rule to
access the keyboard and can read and write backups in `~/Dygma`.

On first install, the loader copies any existing Bazecor profile
(`~/.var/app/com.dygma.bazecor/config/Bazecor` or `~/.config/Bazecor`) into
`~/.var/app/com.chipichapa.Fullcor/config/Fullcor` and removes the legacy
`com.dygma.bazecor` Flatpak.
