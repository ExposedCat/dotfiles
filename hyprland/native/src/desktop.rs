use crate::{clipboard, shell, util::*};
use anyhow::{Context, Result, bail};
use gio::prelude::*;
use glib::variant::ToVariant;
use serde_json::{Value, json};
use std::{env, process::Command, time::Duration};
const PREFIX: &str = "dotfiles-hyprland-";
const BACKGROUND: &[&str] = &[
    "agents",
    "automount",
    "clipboard",
    "shell",
    "capture",
    "xembed-sni-proxy",
];
fn active(name: &str) -> bool {
    Command::new("systemctl")
        .args(["--user", "is-active", "--quiet", &format!("{PREFIX}{name}")])
        .status()
        .is_ok_and(|s| s.success())
}
fn in_session_slice(name: &str) -> bool {
    Command::new("systemctl")
        .args([
            "--user",
            "show",
            "--property=Slice",
            "--value",
            &format!("{PREFIX}{name}.service"),
        ])
        .output()
        .is_ok_and(|out| out.status.success() && out.stdout == b"session.slice\n")
}
fn service(name: &str, args: &[String], restart: bool) -> Result<()> {
    if active(name) {
        return Ok(());
    }
    let mut c = command(&["systemd-run", "--user", "--quiet", "--collect"]);
    c.arg(format!("--unit={PREFIX}{name}")).args([
        "--slice=session.slice",
        "--property=PartOf=graphical-session.target",
        "--property=After=graphical-session.target",
        "--property=Requisite=graphical-session.target",
        "--property=UMask=0077",
    ]);
    for key in [
        "DISPLAY",
        "WAYLAND_DISPLAY",
        "HYPRLAND_INSTANCE_SIGNATURE",
        "XDG_CURRENT_DESKTOP",
        "XDG_SESSION_ID",
        "XDG_SEAT",
        "XDG_VTNR",
        "XDG_CACHE_HOME",
    ] {
        if let Ok(value) = env::var(key) {
            c.arg(format!("--setenv={key}={value}"));
        }
    }
    c.arg(format!(
        "--setenv=XDG_CONFIG_HOME={}",
        xdg("XDG_CONFIG_HOME", ".config").display()
    ))
    .arg(format!(
        "--setenv=XDG_STATE_HOME={}",
        xdg("XDG_STATE_HOME", ".local/state").display()
    ));
    if restart {
        c.args(["--property=Restart=on-failure", "--property=RestartSec=2"]);
    }
    c.arg("--").args(args);
    output(c, None, Duration::from_secs(30))?;
    Ok(())
}
fn strings(args: &[&str]) -> Vec<String> {
    args.iter().map(|s| s.to_string()).collect()
}
fn start_or_refresh(name: &str, args: &[String], restart: bool, refresh: bool) -> Result<()> {
    if refresh && active(name) {
        if in_session_slice(name) {
            run(&["systemctl", "--user", "restart", &format!("{PREFIX}{name}")])?;
            return Ok(());
        }
        run(&["systemctl", "--user", "stop", &format!("{PREFIX}{name}")])?;
    }
    service(name, args, restart)
}
pub fn session_start(refresh: bool) -> Result<()> {
    if !env::var("XDG_CURRENT_DESKTOP")
        .unwrap_or_default()
        .split(':')
        .any(|s| s == "Hyprland")
    {
        bail!("Desktop services must be started inside the Hyprland session");
    }
    let _lock = Lock::acquire(&runtime()?.join("dotfiles-hyprland-services.lock"), false)?;
    start_or_refresh(
        "automount",
        &strings(&[
            &root().join("bin/dotfiles-desktop").to_string_lossy(),
            "desktop",
            "automount",
        ]),
        true,
        refresh,
    )?;
    start_or_refresh(
        "clipboard",
        &strings(&[
            &root().join("bin/dotfiles-desktop").to_string_lossy(),
            "desktop",
            "clipboard-watch",
        ]),
        true,
        refresh,
    )?;
    std::fs::create_dir_all(xdg("XDG_STATE_HOME", ".local/state").join("dotfiles/hyprland"))?;
    for (name, path, field) in [
        ("shell", "shell/shell.qml", "polkit"),
        ("capture", "tools/capture-daemon.qml", "ready"),
    ] {
        if root().join(path).is_file() {
            start_or_refresh(
                name,
                &strings(&[
                    "/usr/bin/quickshell",
                    "--no-duplicate",
                    "--path",
                    &root().join(path).to_string_lossy(),
                ]),
                true,
                refresh,
            )?;
            wait_shell(path, name, field)?;
        } else if active(name) {
            run(&["systemctl", "--user", "stop", &format!("{PREFIX}{name}")])?;
        }
    }
    let xembed = std::path::Path::new("/usr/bin/xembedsniproxy");
    if xembed.is_file() {
        // Never restart a running proxy on refresh: it is a system binary with
        // nothing to reload, and dropping the tray manager makes Wine move
        // docked icons into its own fallback tray window, where they stay
        // unmapped (and unclickable) after the new proxy embeds them.
        service(
            "xembed-sni-proxy",
            &strings(&["/usr/bin/xembedsniproxy"]),
            true,
        )?;
    } else if active("xembed-sni-proxy") {
        run(&[
            "systemctl",
            "--user",
            "stop",
            &format!("{PREFIX}xembed-sni-proxy"),
        ])?;
    }
    let agents_loaded = Command::new("systemctl")
        .args([
            "--user",
            "show",
            "--property=LoadState",
            "--value",
            &format!("{PREFIX}agents.service"),
        ])
        .output()
        .is_ok_and(|out| out.status.success() && out.stdout == b"loaded\n");
    if refresh && agents_loaded {
        if in_session_slice("agents") {
            run(&["systemctl", "--user", "restart", &format!("{PREFIX}agents")])?;
        } else {
            run(&["systemctl", "--user", "stop", &format!("{PREFIX}agents")])?;
            service(
                "agents",
                &strings(&[
                    &root().join("bin/dotfiles-desktop").to_string_lossy(),
                    "desktop",
                    "agents",
                ]),
                true,
            )?;
        }
    } else {
        service(
            "agents",
            &strings(&[
                &root().join("bin/dotfiles-desktop").to_string_lossy(),
                "desktop",
                "agents",
            ]),
            true,
        )?;
    }
    Ok(())
}
fn wait_shell(path: &str, target: &str, field: &str) -> Result<()> {
    for _ in 0..30 {
        let value = output(
            command(&[
                "/usr/bin/quickshell",
                "ipc",
                "--path",
                &root().join(path).to_string_lossy(),
                "call",
                target,
                "status",
            ]),
            None,
            Duration::from_secs(1),
        );
        if let Ok(value) = value
            && let Ok(value) = serde_json::from_str::<Value>(&value)
            && value.get(field).is_some()
            && (field != "ready" || value[field] == true)
        {
            return Ok(());
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    bail!("Desktop {target} did not become ready; inspect its systemd journal")
}
pub fn apps() -> Vec<Value> {
    let icons = crate::icons::IconResolver::from_environment();
    let mut apps: Vec<_> = gio::AppInfo::all()
        .into_iter()
        .filter(|a| a.should_show())
        .filter_map(|app| {
            let desktop = app.downcast_ref::<gio_unix::DesktopAppInfo>()?;
            let icon = icons.resolve_gio_icon(app.icon().as_ref());
            Some(json!({
                "id": app.id().map(|s| s.to_string()),
                "name": app.display_name().as_str(),
                "description": app.description().unwrap_or_default().as_str(),
                "keywords": desktop.keywords().iter().map(|s| s.to_string()).collect::<Vec<_>>(),
                "icon": icon,
            }))
        })
        .collect();
    apps.sort_by_key(|a| s(a, "name").to_lowercase());
    apps
}
pub fn launch(identity: &str) -> Result<()> {
    let app = gio_unix::DesktopAppInfo::new(identity)
        .filter(|a| a.should_show())
        .context("This application is no longer available")?;
    status(
        command(&[
            "uwsm",
            "app",
            // Scope mode execs the application, so the launch deadline would
            // kill it. Service mode returns after systemd accepts the launch.
            "-t",
            "service",
            "--",
            &app.filename()
                .context("Missing desktop filename")?
                .to_string_lossy(),
        ]),
        None,
        Duration::from_secs(10),
    )?;
    Ok(())
}
fn ipc(args: &[&str]) -> Result<()> {
    ipc_output(args).map(drop)
}
fn ipc_output(args: &[&str]) -> Result<String> {
    let mut cmd = command(&[
        "quickshell",
        "ipc",
        "--path",
        &root().join("shell/shell.qml").to_string_lossy(),
        "call",
        "shell",
    ]);
    cmd.args(args);
    output(cmd, None, Duration::from_secs(3))
}
fn media(method: &str) -> Result<()> {
    let action = match method {
        "PlayPause" => "toggle",
        "Next" => "next",
        "Previous" => "previous",
        _ => bail!("Unknown media action"),
    };
    // The shell tracks which player is current, so the keys follow the pill.
    // Guess from the bus only when the shell cannot answer. `quickshell ipc`
    // exits successfully even when the function is missing, so check the reply.
    if let Ok(reply) = ipc_output(&["media", action])
        && matches!(reply.trim(), "handled" | "none")
    {
        return Ok(());
    }
    let bus = gio::bus_get_sync(gio::BusType::Session, gio::Cancellable::NONE)?;
    let names = bus
        .call_sync(
            Some("org.freedesktop.DBus"),
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            "ListNames",
            None,
            None,
            gio::DBusCallFlags::NONE,
            1500,
            gio::Cancellable::NONE,
        )?
        .child_value(0)
        .get::<Vec<String>>()
        .context("Invalid bus names")?;
    let mut players = vec![];
    for name in names
        .into_iter()
        .filter(|n| n.starts_with("org.mpris.MediaPlayer2."))
    {
        if let Ok(result) = bus.call_sync(
            Some(&name),
            "/org/mpris/MediaPlayer2",
            "org.freedesktop.DBus.Properties",
            "Get",
            Some(&("org.mpris.MediaPlayer2.Player", "PlaybackStatus").to_variant()),
            None,
            gio::DBusCallFlags::NONE,
            1500,
            gio::Cancellable::NONE,
        ) {
            let status = result
                .child_value(0)
                .as_variant()
                .and_then(|v| v.get::<String>())
                .unwrap_or_default();
            players.push((status != "Playing", name));
        }
    }
    players.sort();
    for (_, name) in players {
        if bus
            .call_sync(
                Some(&name),
                "/org/mpris/MediaPlayer2",
                "org.mpris.MediaPlayer2.Player",
                method,
                None,
                None,
                gio::DBusCallFlags::NONE,
                1500,
                gio::Cancellable::NONE,
            )
            .is_ok()
        {
            break;
        }
    }
    Ok(())
}
fn brightness(direction: &str) -> Result<()> {
    if !["up", "down"].contains(&direction) {
        bail!("Expected up or down");
    }
    let monitors = shell::monitors()?;
    let m = rows(&monitors)
        .iter()
        .find(|m| m["focused"] == true)
        .context("No focused monitor")?;
    let serial = s(m, "serial");
    if serial.is_empty() {
        bail!("Focused monitor has no serial for DDC selection");
    }
    let Some(_lock) = try_lock(&runtime()?.join("dotfiles-monitor-brightness.lock"))? else {
        return Ok(());
    };
    output(
        command(&[
            "ddcutil",
            "--sn",
            serial,
            "--noverify",
            "setvcp",
            "10",
            if direction == "up" { "+" } else { "-" },
            "5",
        ]),
        None,
        Duration::from_secs(5),
    )?;
    let (c, max) = shell::ddc_read(serial)?;
    let _ = ipc(&["brightness", s(m, "name"), &c.to_string(), &max.to_string()]);
    Ok(())
}
pub fn main(args: &[String]) -> Result<()> {
    let mut args = args.to_vec();
    if args.len() > 2 && args[1] == "--" {
        args.remove(1);
    }
    let args = &args;
    match arg(args, 0)? {
        "agents" => crate::agents::run(args.iter().any(|s| s == "--test-bus")),
        "automount" => crate::automount::run(args.iter().any(|s| s == "--check")),
        "session-start" => session_start(args.iter().any(|s| s == "--refresh")),
        "session-stop" => {
            let mut c = command(&["systemctl", "--user", "stop"]);
            c.args(BACKGROUND.iter().map(|s| format!("{PREFIX}{s}.service")));
            output(c, None, Duration::from_secs(30))?;
            Ok(())
        }
        "apps-list" => emit(&json!(apps())),
        "app-launch" => launch(arg(args, 1)?),
        "clipboard" => ipc(&["clipboard", &clipboard::location()?.to_string()]),
        "clipboard-watch" => clipboard::watch(),
        "clipboard-list" => clipboard::list(),
        "clipboard-clear" => clipboard::clear(),
        "clipboard-preview" => clipboard::preview(arg(args, 1)?, arg(args, 2)?),
        "clipboard-paste" => clipboard::paste(arg(args, 1)?, arg(args, 2)?),
        "clipboard-serve" => clipboard::serve(arg(args, 1)?),
        "copy-text" => {
            status(
                command(&["wl-copy"]),
                Some(arg(args, 1)?.as_bytes().to_vec()),
                Duration::from_secs(5),
            )?;
            Ok(())
        }
        "launcher" => ipc(&["toggle", "launcher"]),
        "shell" => ipc(&["toggle", arg(args, 1)?]),
        "pill" => ipc(&[
            "gesture",
            arg(args, 1)?,
            args.get(2).map(String::as_str).unwrap_or(""),
        ]),
        "media" => media(arg(args, 1)?),
        "brightness" => brightness(arg(args, 1)?),
        "lock" => service(
            "lock",
            &strings(&["/usr/bin/hyprlock", "--no-fade-in"]),
            false,
        ),
        "screenshot" => crate::capture::main(&["select".into(), arg(args, 1)?.into()]),
        "record" => crate::capture::main(&["select".into(), "record".into()]),
        x => bail!("Unknown desktop action: {x}"),
    }
}
