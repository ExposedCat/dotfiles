# Hyprland desktop packages

On Fedora 45 x86_64, run `./_scripts/bootstrap` to install host dependencies.
Fedora's Custom Operating System install supplies `core`. The bootstrap
installs `standard`, `base-graphical`, `hardware-support`, `fonts`,
`multimedia`, `networkmanager-submodules`, and `printing`.
It enables the `nett00n/hyprland` COPR for Hyprland 0.57 and Quickshell 0.3.2,
the `alebastr/sway-extras` COPR for the legacy tray proxy, and RPM Fusion
Free for FFmpeg and AMD VA-API encoding. It installs the GNOME settings schemas,
Nautilus, GNOME Online Accounts, and the GNOME portal as individual packages.
Hyprland with UWSM provides the graphical session and Quickshell provides
the Polkit agent.

On AMD, the RPM Fusion VA-API driver supplies H.264 and HEVC encoding.
If an existing Fedora install has a Mesa version that RPM Fusion does
not yet match, the bootstrap keeps Fedora's driver. Rerun the bootstrap
after the matching build is available to enable those codecs.

- hyprland
- hyprland-guiutils
- uwsm
- greetd and greetd-selinux (optional boot auto-login via `services/login/manage`)
- quickshell (0.3.2+; bar, notifications/history, Polkit, volume OSD, power menu)
- hyprlock
- polkit
- ptyxis
- nautilus
- udisks2
- gvfs and gvfs-fuse (removable-media automount and file-manager volume discovery)
- gvfs-mtp, gvfs-gphoto2, gvfs-afc (phones and cameras)
- qalculate (launcher currencies, units, and advanced calculations)
- ibus (installed emoji/Unicode catalogs and native IBus API for launcher characters)
- xdg-user-dirs (screenshot directory)
- ddcutil (external-monitor brightness)
- qt6-qtwayland
- qt6-qtsvg
- MacTahoe-blue (optional theme restored from the home backup)
- adwaita-icon-theme (folders, Places, and file types)
- hicolor-icon-theme (fallback)
- Lucide SVG assets (small shell controls and indicators)
- xdg-desktop-portal
- xdg-desktop-portal-hyprland
- xdg-desktop-portal-gtk
- xdg-desktop-portal-gnome (modern Nautilus file chooser)
- pipewire
- pipewire-utils (`pw-cli` for stopping screen sharing from the pill)
- pipewire-pulseaudio
- pulseaudio-utils (pactl, recording audio source discovery)
- wireplumber
- NetworkManager
- NetworkManager-wifi
- bluez
- upower
- tuned-ppd
- grim
- wl-screenrec
- ffmpeg (VA-API decode, scale/overlay and H.264/HEVC encode; libx264 for recording composition recovery)
- wl-clipboard
- gnome-online-accounts
- gnome-online-accounts-gtk (standalone Online Accounts settings)
- gsettings-desktop-schemas
- evolution-data-server (selected GNOME calendars and today's events)
- libgweather4 (saved GNOME Clocks locations)
- libsecret
- oo7-daemon
- oo7-portal
- pam_oo7

The bootstrap also installs the tools used to build and restore the setup,
including Git, Podman, Distrobox, Flatpak, and Avahi. The loader installs the
locally built `wl-screenrec` RPM separately.

Custom desktop and portal helpers are Rust executables built from `hyprland/native/`.
Build dependencies live in the `dev` container: Rust 1.92+, a C compiler,
pkg-config, and GLib/GIO development headers. Python and PyGObject are needed
only for the repository’s isolated GUI and D-Bus test harnesses.
