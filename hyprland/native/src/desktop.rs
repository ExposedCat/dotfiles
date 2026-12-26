use crate::{clipboard, shell, util::*};
use anyhow::{Context, Result, bail};
use gio::prelude::*;
use glib::variant::ToVariant;
use serde_json::{Value, json};
use std::{
    collections::HashSet,
    env,
    ffi::OsString,
    io::{BufRead, BufReader},
    os::unix::{net::UnixStream, process::CommandExt},
    path::Path,
    process::Command,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    time::{Duration, Instant},
};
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
const GENERIC_EXECUTABLES: &[&str] = &[
    "bash",
    "bwrap",
    "dotfiles-desktop",
    "env",
    "fish",
    "flatpak",
    "gio",
    "node",
    "python",
    "python3",
    "sh",
    "systemd-run",
    "uwsm",
    "xdg-open",
    "zsh",
];

fn push_key(keys: &mut Vec<String>, value: &str) {
    let normalized = value.trim().to_ascii_lowercase();
    if !normalized.is_empty() && !keys.iter().any(|existing| existing == &normalized) {
        keys.push(normalized);
    }
}

fn app_match_keys(app: &gio_unix::DesktopAppInfo, identity: &str) -> Vec<String> {
    let mut keys = Vec::new();
    let base_id = identity.strip_suffix(".desktop").unwrap_or(identity);
    push_key(&mut keys, base_id);
    if let Some(wm_class) = app.startup_wm_class() {
        push_key(&mut keys, wm_class.as_str());
    }
    if let Some(flatpak_id) = app.string("X-Flatpak") {
        push_key(&mut keys, flatpak_id.as_str());
    }
    if let Some(executable) = app.executable()
        && let Some(name) = executable.file_name().and_then(|n| n.to_str())
    {
        let lower = name.to_ascii_lowercase();
        if !GENERIC_EXECUTABLES.contains(&lower.as_str()) {
            push_key(&mut keys, &lower);
        }
    }
    keys
}

fn normalize_address(addr: &str) -> Option<String> {
    let trimmed = addr.trim();
    let hex = trimmed
        .strip_prefix("0x")
        .or_else(|| trimmed.strip_prefix("0X"))
        .unwrap_or(trimmed);
    if hex.is_empty() || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    Some(hex.to_ascii_lowercase())
}

fn matching_windows<F>(clients: &Value, keys: &[String], mut flatpak_lookup: F) -> Vec<String>
where
    F: FnMut(i64) -> Option<String>,
{
    if keys.is_empty() {
        return Vec::new();
    }
    let mut matches: Vec<(i64, String)> = Vec::new();
    for client in rows(clients) {
        if client["mapped"] != true || client["hidden"] == true {
            continue;
        }
        let Some(addr) = normalize_address(s(client, "address")) else {
            continue;
        };
        let pid = client["pid"].as_i64().unwrap_or(0);
        let class_match = ["class", "initialClass"].iter().any(|field| {
            let value = s(client, field).trim().to_ascii_lowercase();
            !value.is_empty() && keys.iter().any(|k| k == &value)
        });
        let flatpak_match = !class_match
            && flatpak_lookup(pid)
                .map(|id| id.to_ascii_lowercase())
                .is_some_and(|id| keys.iter().any(|k| k == &id));
        if class_match || flatpak_match {
            let history = client["focusHistoryID"]
                .as_i64()
                .filter(|&v| v >= 0)
                .unwrap_or(i64::MAX);
            matches.push((history, addr));
        }
    }
    matches.sort();
    matches.into_iter().map(|(_, addr)| addr).collect()
}

#[derive(Debug, PartialEq, Eq)]
enum Socket2Outcome {
    Ignore,
    OpenedNewWindow,
    ActivatedCandidate,
    UrgentCandidate(String),
    FocusedOtherWindow,
}

fn classify_socket2_event(
    line: &str,
    candidates: &HashSet<String>,
    initial_active: Option<&str>,
    any_urgent: bool,
) -> Socket2Outcome {
    let Some((event, payload)) = line.trim().split_once(">>") else {
        return Socket2Outcome::Ignore;
    };
    match event {
        "openwindow" => Socket2Outcome::OpenedNewWindow,
        "activewindowv2" => {
            let Some(addr) = normalize_address(payload) else {
                return Socket2Outcome::Ignore;
            };
            if candidates.contains(&addr) {
                Socket2Outcome::ActivatedCandidate
            } else if initial_active.is_some_and(|prev| prev == addr) {
                Socket2Outcome::Ignore
            } else {
                Socket2Outcome::FocusedOtherWindow
            }
        }
        "urgent" => match normalize_address(payload) {
            Some(addr)
                if candidates.contains(&addr)
                    || (any_urgent && initial_active != Some(addr.as_str())) =>
            {
                Socket2Outcome::UrgentCandidate(addr)
            }
            _ => Socket2Outcome::Ignore,
        },
        _ => Socket2Outcome::Ignore,
    }
}

fn hypr_socket2() -> Option<UnixStream> {
    let signature = env::var("HYPRLAND_INSTANCE_SIGNATURE").ok()?;
    let path = runtime().ok()?.join("hypr").join(signature).join(".socket2.sock");
    UnixStream::connect(path).ok()
}

fn focus_window_address(normalized_addr: &str) {
    let lua = format!(r#"hl.dispatch(hl.dsp.focus({{ window = "address:0x{normalized_addr}" }}))"#);
    let _ = output(command(&["hyprctl", "eval", &lua]), None, Duration::from_secs(2));
}

fn mapped_addresses(clients: &Value) -> HashSet<String> {
    rows(clients)
        .iter()
        .filter(|c| c["mapped"] == true && c["hidden"] != true)
        .filter_map(|c| normalize_address(s(c, "address")))
        .collect()
}

pub(crate) struct LaunchFocusGuard {
    candidates: Vec<String>,
    any_urgent: bool,
    initial_addresses: HashSet<String>,
    initial_active: Option<String>,
    socket2: Option<UnixStream>,
}

impl LaunchFocusGuard {
    pub(crate) fn prepare(keys: &[String]) -> Option<Self> {
        if keys.is_empty() || env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_none() {
            return None;
        }
        let clients = json(&["hyprctl", "-j", "clients"]).ok()?;
        let normalized_keys: Vec<String> = keys
            .iter()
            .map(|k| k.trim().to_ascii_lowercase())
            .filter(|k| !k.is_empty())
            .collect();
        let candidates = matching_windows(
            &clients,
            &normalized_keys,
            crate::portals_extra::flatpak_id_for_pid,
        );
        if candidates.is_empty() {
            return None;
        }
        let initial_addresses = mapped_addresses(&clients);
        let initial_active = json(&["hyprctl", "-j", "activewindow"])
            .ok()
            .and_then(|v| normalize_address(s(&v, "address")));
        let socket2 = hypr_socket2();
        Some(Self {
            candidates,
            any_urgent: false,
            initial_addresses,
            initial_active,
            socket2,
        })
    }

    pub(crate) fn prepare_urgent_only() -> Option<Self> {
        if env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_none() {
            return None;
        }
        let socket2 = hypr_socket2()?;
        let initial_active = json(&["hyprctl", "-j", "activewindow"])
            .ok()
            .and_then(|v| normalize_address(s(&v, "address")));
        Some(Self {
            candidates: Vec::new(),
            any_urgent: true,
            initial_addresses: HashSet::new(),
            initial_active,
            socket2: Some(socket2),
        })
    }

    pub(crate) fn finish(self, wait: Duration) {
        self.finish_until(wait, || false);
    }

    pub(crate) fn finish_until(self, wait: Duration, cancelled: impl Fn() -> bool) {
        let candidate_set: HashSet<String> = self.candidates.iter().cloned().collect();
        let deadline = Instant::now() + wait;
        if let Some(stream) = self.socket2 {
            let mut reader = BufReader::new(stream);
            let mut line = String::new();
            while !cancelled() {
                let Some(remaining) = deadline.checked_duration_since(Instant::now()) else {
                    break;
                };
                if remaining.is_zero() {
                    break;
                }
                let _ = reader
                    .get_ref()
                    .set_read_timeout(Some(remaining.min(Duration::from_millis(50))));
                line.clear();
                match reader.read_line(&mut line) {
                    Ok(0) => break,
                    Ok(_) => match classify_socket2_event(
                        &line,
                        &candidate_set,
                        self.initial_active.as_deref(),
                        self.any_urgent,
                    ) {
                        Socket2Outcome::Ignore => {}
                        Socket2Outcome::OpenedNewWindow
                        | Socket2Outcome::ActivatedCandidate
                        | Socket2Outcome::FocusedOtherWindow => return,
                        Socket2Outcome::UrgentCandidate(addr) => {
                            if cancelled() {
                                return;
                            }
                            if self.any_urgent {
                                let Ok(clients) = json(&["hyprctl", "-j", "clients"]) else {
                                    return;
                                };
                                if !mapped_addresses(&clients).contains(&addr) {
                                    continue;
                                }
                            }
                            focus_window_address(&addr);
                            return;
                        }
                    },
                    Err(err)
                        if matches!(
                            err.kind(),
                            std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut
                        ) => {}
                    Err(_) => break,
                }
            }
        } else {
            while !cancelled() {
                let Some(remaining) = deadline.checked_duration_since(Instant::now()) else {
                    break;
                };
                if remaining.is_zero() {
                    break;
                }
                std::thread::sleep(remaining.min(Duration::from_millis(50)));
            }
        }

        if cancelled() || self.candidates.is_empty() {
            return;
        }
        let Ok(clients) = json(&["hyprctl", "-j", "clients"]) else {
            return;
        };
        let current = mapped_addresses(&clients);
        if current.iter().any(|addr| !self.initial_addresses.contains(addr)) {
            return;
        }
        let Some(target) = self.candidates.iter().find(|addr| current.contains(*addr)) else {
            return;
        };
        let active = json(&["hyprctl", "-j", "activewindow"])
            .ok()
            .and_then(|v| normalize_address(s(&v, "address")));
        if active.as_deref() == Some(target.as_str()) || cancelled() {
            return;
        }
        focus_window_address(target);
    }
}

fn matching_window_for_pid<F>(
    clients: &Value,
    sender_pid: i64,
    mut flatpak_lookup: F,
) -> Option<String>
where
    F: FnMut(i64) -> Option<String>,
{
    if sender_pid <= 0 {
        return None;
    }
    let sender_flatpak = flatpak_lookup(sender_pid).map(|id| id.to_ascii_lowercase());
    let mut exact: Vec<(i64, String)> = Vec::new();
    let mut flatpak: Vec<(i64, String)> = Vec::new();
    for client in rows(clients) {
        if client["mapped"] != true || client["hidden"] == true {
            continue;
        }
        let Some(addr) = normalize_address(s(client, "address")) else {
            continue;
        };
        let history = client["focusHistoryID"]
            .as_i64()
            .filter(|&v| v >= 0)
            .unwrap_or(i64::MAX);
        let pid = client["pid"].as_i64().unwrap_or(0);
        if pid == sender_pid {
            exact.push((history, addr));
        } else if let Some(ref target_id) = sender_flatpak
            && flatpak_lookup(pid)
                .map(|id| id.to_ascii_lowercase())
                .as_deref()
                == Some(target_id.as_str())
        {
            flatpak.push((history, addr));
        }
    }
    exact.sort();
    if let Some((_, addr)) = exact.into_iter().next() {
        return Some(addr);
    }
    flatpak.sort();
    flatpak.into_iter().next().map(|(_, addr)| addr)
}

pub(crate) fn desktop_entry_keys(desktop_entry: &str) -> Vec<String> {
    let trimmed = desktop_entry.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    let base = trimmed.strip_suffix(".desktop").unwrap_or(trimmed);
    let id = format!("{base}.desktop");
    let mut keys = gio_unix::DesktopAppInfo::new(&id)
        .map(|app| app_match_keys(&app, &id))
        .unwrap_or_default();
    push_key(&mut keys, base);
    keys
}

pub(crate) fn uri_scheme(target: &str) -> Option<&str> {
    let (scheme, _) = target.split_once(':')?;
    let mut chars = scheme.chars();
    let first = chars.next()?;
    if !first.is_ascii_alphabetic() {
        return None;
    }
    if !chars.all(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '-' | '.')) {
        return None;
    }
    Some(scheme)
}

fn app_info_keys(info: &gio::AppInfo) -> Vec<String> {
    let Some(desktop) = info.downcast_ref::<gio_unix::DesktopAppInfo>() else {
        return Vec::new();
    };
    let Some(id) = info.id() else {
        return Vec::new();
    };
    app_match_keys(desktop, id.as_str())
}

pub(crate) fn default_app_keys_for_mime(mime: &str) -> Vec<String> {
    gio::AppInfo::default_for_type(mime, false)
        .map(|info| app_info_keys(&info))
        .unwrap_or_default()
}

fn default_app_keys_for_gio_file(file: &gio::File) -> Vec<String> {
    file.query_info(
        "standard::content-type",
        gio::FileQueryInfoFlags::NONE,
        gio::Cancellable::NONE,
    )
    .ok()
    .and_then(|info| info.content_type())
    .map(|mime| default_app_keys_for_mime(mime.as_str()))
    .unwrap_or_default()
}

pub(crate) fn default_app_keys_for_uri(uri: &str) -> Vec<String> {
    let Some(scheme) = uri_scheme(uri) else {
        return Vec::new();
    };
    if scheme.eq_ignore_ascii_case("file") {
        return default_app_keys_for_gio_file(&gio::File::for_uri(uri));
    }
    gio::AppInfo::default_for_uri_scheme(&scheme.to_ascii_lowercase())
        .map(|info| app_info_keys(&info))
        .unwrap_or_default()
}

fn default_app_keys_for_target(target: &str) -> Vec<String> {
    if let Some(scheme) = uri_scheme(target)
        && !Path::new(target).exists()
    {
        if (scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https"))
            && env::var_os("BROWSER").is_some()
        {
            return Vec::new();
        }
        return default_app_keys_for_uri(target);
    }
    default_app_keys_for_gio_file(&gio::File::for_path(target))
}

pub(crate) fn xdg_open(args: &[OsString]) -> Result<()> {
    if Path::new("/run/.containerenv").exists() || Path::new("/.dockerenv").exists() {
        if Path::new("/usr/bin/host-spawn").is_file() {
            let uid = unsafe { libc::geteuid() };
            let host_runtime = format!("/run/user/{uid}");
            let host_bus = format!("unix:path={host_runtime}/bus");
            let container_runtime = format!("/run/host/run/user/{uid}");
            let container_bus = format!("unix:path={container_runtime}/bus");
            let mut forward = String::from("TERM,XDG_ACTIVATION_TOKEN,DESKTOP_STARTUP_ID");
            for name in [
                "DISPLAY",
                "WAYLAND_DISPLAY",
                "XDG_CURRENT_DESKTOP",
                "XDG_SESSION_DESKTOP",
                "XDG_SESSION_TYPE",
                "HYPRLAND_INSTANCE_SIGNATURE",
            ] {
                if env::var_os(name).is_some_and(|v| !v.is_empty()) {
                    forward.push(',');
                    forward.push_str(name);
                }
            }
            let host_xdg_open = home().join(".local/bin/xdg-open");
            let mut cmd = Command::new("/usr/bin/host-spawn");
            cmd.env("XDG_RUNTIME_DIR", &container_runtime)
                .env("DBUS_SESSION_BUS_ADDRESS", &container_bus)
                .arg("--no-pty")
                .arg(format!("--env={forward}"))
                .arg("/usr/bin/env")
                .arg(format!("XDG_RUNTIME_DIR={host_runtime}"))
                .arg(format!("DBUS_SESSION_BUS_ADDRESS={host_bus}"))
                .arg(host_xdg_open)
                .args(args);
            return Err(cmd.exec().into());
        }
        let mut cmd = Command::new("/usr/bin/xdg-open");
        cmd.args(args);
        return Err(cmd.exec().into());
    }

    let guard = if args.len() == 1 {
        args[0]
            .to_str()
            .filter(|target| !target.is_empty() && !target.starts_with('-'))
            .map(default_app_keys_for_target)
            .and_then(|keys| LaunchFocusGuard::prepare(&keys))
    } else {
        None
    };
    let cancel = Arc::new(AtomicBool::new(false));
    let worker = guard.map(|guard| {
        let cancel = cancel.clone();
        std::thread::spawn(move || {
            guard.finish_until(Duration::from_millis(750), || {
                cancel.load(Ordering::SeqCst)
            });
        })
    });

    let status = Command::new("/usr/bin/xdg-open")
        .args(args)
        .status()
        .context("Failed to execute /usr/bin/xdg-open")?;
    if !status.success() {
        cancel.store(true, Ordering::SeqCst);
        if let Some(worker) = worker {
            let _ = worker.join();
        }
        std::process::exit(status.code().unwrap_or(1));
    }
    if let Some(worker) = worker {
        let _ = worker.join();
    }
    Ok(())
}

fn fallback_app_keys(app_name: &str, app_icon: &str) -> Vec<String> {
    let mut keys = Vec::new();
    let icon = app_icon.trim();
    if !icon.is_empty() && !icon.contains('/') && !icon.contains(':') {
        push_key(&mut keys, icon);
    }
    let name = app_name.trim();
    if !name.is_empty() {
        push_key(&mut keys, name);
        let lower_name = name.to_ascii_lowercase();
        for info in gio::AppInfo::all() {
            if info.display_name().as_str().to_ascii_lowercase() != lower_name {
                continue;
            }
            if let Some(desktop) = info.downcast_ref::<gio_unix::DesktopAppInfo>()
                && let Some(id) = info.id()
            {
                for key in app_match_keys(desktop, id.as_str()) {
                    push_key(&mut keys, &key);
                }
            }
        }
    }
    keys
}

fn focus_app(desktop_entry: &str, app_name: &str, app_icon: &str, sender_pid: i64) -> Result<()> {
    if env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_none() {
        return Ok(());
    }
    let clients = json(&["hyprctl", "-j", "clients"])?;
    let target = matching_window_for_pid(
        &clients,
        sender_pid,
        crate::portals_extra::flatpak_id_for_pid,
    )
    .or_else(|| {
        let keys = desktop_entry_keys(desktop_entry);
        matching_windows(&clients, &keys, crate::portals_extra::flatpak_id_for_pid)
            .into_iter()
            .next()
    })
    .or_else(|| {
        let keys = fallback_app_keys(app_name, app_icon);
        matching_windows(&clients, &keys, crate::portals_extra::flatpak_id_for_pid)
            .into_iter()
            .next()
    });
    let Some(target) = target else {
        return Ok(());
    };
    let active = json(&["hyprctl", "-j", "activewindow"])
        .ok()
        .and_then(|v| normalize_address(s(&v, "address")));
    if active.as_deref() != Some(target.as_str()) {
        focus_window_address(&target);
    }
    Ok(())
}

pub fn launch(identity: &str) -> Result<()> {
    let app = gio_unix::DesktopAppInfo::new(identity)
        .filter(|a| a.should_show())
        .context("This application is no longer available")?;
    let keys = app_match_keys(&app, identity);
    let guard = LaunchFocusGuard::prepare(&keys);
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
    if let Some(guard) = guard {
        guard.finish(Duration::from_millis(750));
    }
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
        "focus-app" => focus_app(
            args.get(1).map(String::as_str).unwrap_or(""),
            args.get(2).map(String::as_str).unwrap_or(""),
            args.get(3).map(String::as_str).unwrap_or(""),
            args.get(4).and_then(|v| v.parse::<i64>().ok()).unwrap_or(0),
        ),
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalize_address_handles_prefix_case_and_invalid() {
        assert_eq!(normalize_address("0x55B55A7C5960").as_deref(), Some("55b55a7c5960"));
        assert_eq!(normalize_address("55b55a7c5960\n").as_deref(), Some("55b55a7c5960"));
        assert_eq!(normalize_address(""), None);
        assert_eq!(normalize_address("0xzz"), None);
        assert_eq!(normalize_address("0x123; evil()"), None);
    }

    #[test]
    fn matching_windows_prefers_recent_focus_and_matches_flatpak() {
        let clients = json!([
            {
                "address": "0x200",
                "mapped": true,
                "hidden": false,
                "class": "zen-alpha",
                "initialClass": "zen-alpha",
                "pid": 200,
                "focusHistoryID": 4
            },
            {
                "address": "0x100",
                "mapped": true,
                "hidden": false,
                "class": "app.zen_browser.zen",
                "initialClass": "app.zen_browser.zen",
                "pid": 100,
                "focusHistoryID": 1
            },
            {
                "address": "0x300",
                "mapped": false,
                "hidden": false,
                "class": "app.zen_browser.zen",
                "initialClass": "app.zen_browser.zen",
                "pid": 300,
                "focusHistoryID": 0
            },
            {
                "address": "0x400",
                "mapped": true,
                "hidden": true,
                "class": "app.zen_browser.zen",
                "initialClass": "app.zen_browser.zen",
                "pid": 400,
                "focusHistoryID": 0
            }
        ]);
        let keys = vec!["app.zen_browser.zen".into(), "zen".into()];
        let found = matching_windows(&clients, &keys, |pid| {
            (pid == 200).then(|| "app.zen_browser.zen".into())
        });
        assert_eq!(found, vec!["100", "200"]);
    }

    #[test]
    fn classify_socket2_event_tracks_new_activated_urgent_and_user_switch() {
        let candidates: HashSet<String> = ["aaa".into(), "bbb".into()].into_iter().collect();
        assert_eq!(
            classify_socket2_event(
                "openwindow>>ccc,11,org.gnome.Ptyxis,Terminal\n",
                &candidates,
                Some("111"),
                false,
            ),
            Socket2Outcome::OpenedNewWindow
        );
        assert_eq!(
            classify_socket2_event("activewindowv2>>AAA\n", &candidates, Some("111"), false),
            Socket2Outcome::ActivatedCandidate
        );
        assert_eq!(
            classify_socket2_event("activewindowv2>>111\n", &candidates, Some("111"), false),
            Socket2Outcome::Ignore
        );
        assert_eq!(
            classify_socket2_event("activewindowv2>>999\n", &candidates, Some("111"), false),
            Socket2Outcome::FocusedOtherWindow
        );
        assert_eq!(
            classify_socket2_event("urgent>>bbb\n", &candidates, Some("111"), false),
            Socket2Outcome::UrgentCandidate("bbb".into())
        );
        assert_eq!(
            classify_socket2_event("urgent>>999\n", &candidates, Some("111"), false),
            Socket2Outcome::Ignore
        );
        let empty: HashSet<String> = HashSet::new();
        assert_eq!(
            classify_socket2_event("urgent>>999\n", &empty, Some("111"), true),
            Socket2Outcome::UrgentCandidate("999".into())
        );
        assert_eq!(
            classify_socket2_event("urgent>>111\n", &empty, Some("111"), true),
            Socket2Outcome::Ignore
        );
    }

    #[test]
    fn uri_scheme_parses_rfc3986_schemes_only() {
        assert_eq!(uri_scheme("https://example.com"), Some("https"));
        assert_eq!(uri_scheme("mailto:a@b.c"), Some("mailto"));
        assert_eq!(uri_scheme("t3code-dev://open"), Some("t3code-dev"));
        assert_eq!(uri_scheme("custom+1.0:foo"), Some("custom+1.0"));
        assert_eq!(uri_scheme("/tmp/a:b.txt"), None);
        assert_eq!(uri_scheme("123:abc"), None);
        assert_eq!(uri_scheme("no-scheme"), None);
    }

    #[test]
    fn matching_window_for_pid_prefers_exact_pid_then_flatpak_sibling() {
        let clients = json!([
            {
                "address": "0x200",
                "mapped": true,
                "hidden": false,
                "pid": 200,
                "focusHistoryID": 2
            },
            {
                "address": "0x100",
                "mapped": true,
                "hidden": false,
                "pid": 100,
                "focusHistoryID": 5
            },
            {
                "address": "0x300",
                "mapped": true,
                "hidden": false,
                "pid": 300,
                "focusHistoryID": 1
            }
        ]);
        let flatpak_of = |pid: i64| match pid {
            100 | 200 | 201 => Some("org.telegram.desktop".into()),
            _ => None,
        };
        assert_eq!(
            matching_window_for_pid(&clients, 100, flatpak_of).as_deref(),
            Some("100")
        );
        assert_eq!(
            matching_window_for_pid(&clients, 201, flatpak_of).as_deref(),
            Some("200")
        );
        assert_eq!(matching_window_for_pid(&clients, 999, flatpak_of), None);
        assert_eq!(matching_window_for_pid(&clients, 0, flatpak_of), None);
    }
}
