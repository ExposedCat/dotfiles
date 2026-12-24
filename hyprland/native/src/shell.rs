use crate::util::*;
use anyhow::{Context, Result, bail};
use gio::prelude::*;
use glib::variant::ToVariant;
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    fs,
    io::{Read, Write},
    os::unix::net::UnixStream,
    path::PathBuf,
    process::Command,
    time::{Duration, Instant},
};

pub fn main(args: &[String]) -> Result<()> {
    match arg(args, 0)? {
        "session-info" => emit(&session_info()),
        "ethernet" => emit(&ethernet()),
        "vpn-list" => emit(&vpn_list()),
        "vpn" => vpn(arg(args, 1)?, arg(args, 2)?),
        "audio-levels" => crate::visualizer::run(),
        "stats-watch" => {
            let mut sampler = Sampler::new(PathBuf::from("/"));
            loop {
                let result = sampler
                    .sample()
                    .unwrap_or_else(|e| json!({"error":e.to_string()}));
                emit(&result)?;
                std::thread::sleep(Duration::from_secs(1));
            }
        }
        "appearance-watch" => {
            let settings = gio::Settings::new("org.gnome.desktop.interface");
            settings.connect_changed(Some("color-scheme"), |s, _| {
                let _ = emit(&appearance(s));
            });
            emit(&appearance(&settings))?;
            glib::MainLoop::new(None, false).run();
            Ok(())
        }
        "appearance-set" => set_appearance(arg(args, 1)?),
        "brightness-list" => emit(&brightness_list()?),
        "brightness-set" => emit(&brightness_set(arg(args, 1)?, arg(args, 2)?.parse()?)?),
        "speed-test" => speed_test(),
        "server-watch" => server_watch(),
        "camera-preview" => camera_preview(
            arg(args, 1)?,
            args.get(2).and_then(|s| s.parse().ok()).unwrap_or(24),
        ),
        "power" => match arg(args, 1)? {
            "server" => server_mode(),
            action => {
                let command: &[&str] = match action {
                    "lock" => &[
                        "systemd-run",
                        "--user",
                        "--collect",
                        "--quiet",
                        "--unit=dotfiles-hyprland-lock",
                        "--property=PartOf=graphical-session.target",
                        "/usr/bin/hyprlock",
                        "--no-fade-in",
                    ],
                    "logout" => &["uwsm", "stop"],
                    "suspend" => &["systemctl", "suspend"],
                    "reboot" => &["systemctl", "reboot"],
                    "poweroff" => &["systemctl", "poweroff"],
                    _ => bail!("Unknown power action"),
                };
                run(command)?;
                Ok(())
            }
        },
        x => bail!("Unknown shell action: {x}"),
    }
}
fn parse_cursor_pos(output: &str) -> Option<(i32, i32)> {
    let (x, y) = output.trim().split_once(',')?;
    Some((x.trim().parse().ok()?, y.trim().parse().ok()?))
}
fn wait_for_cursor_settle<F, S>(
    mut sample: F,
    mut sleep: S,
    settle: Duration,
    poll: Duration,
    max_wait: Duration,
) where
    F: FnMut() -> Option<(i32, i32)>,
    S: FnMut(Duration),
{
    let Some(mut last) = sample() else {
        sleep(settle);
        return;
    };
    let mut elapsed = Duration::ZERO;
    let mut still = Duration::ZERO;
    while still < settle && elapsed < max_wait {
        let step = poll.min(settle - still).min(max_wait - elapsed);
        sleep(step);
        elapsed += step;
        match sample() {
            Some(pos) if pos == last => still += step,
            Some(pos) => {
                last = pos;
                still = Duration::ZERO;
            }
            None => still += step,
        }
    }
}
fn monitors_asleep(monitors: &Value) -> bool {
    let mut enabled = 0usize;
    for m in rows(monitors) {
        if m["disabled"] == true {
            continue;
        }
        enabled += 1;
        if m["dpmsStatus"] != false {
            return false;
        }
    }
    enabled > 0
}
fn hypr_monitors() -> Result<Value> {
    let signature = std::env::var("HYPRLAND_INSTANCE_SIGNATURE")
        .context("HYPRLAND_INSTANCE_SIGNATURE is not set")?;
    let path = runtime()?.join("hypr").join(signature).join(".socket.sock");
    let mut stream = UnixStream::connect(&path)?;
    stream.set_read_timeout(Some(Duration::from_secs(2)))?;
    stream.set_write_timeout(Some(Duration::from_secs(2)))?;
    stream.write_all(b"j/monitors")?;
    let mut body = String::new();
    stream.read_to_string(&mut body)?;
    Ok(serde_json::from_str(&body)?)
}
struct PowerProfileHold {
    bus: gio::DBusConnection,
    cookie: u32,
}
impl PowerProfileHold {
    fn acquire(profile: &str, reason: &str) -> Result<Self> {
        let bus = gio::bus_get_sync(gio::BusType::System, gio::Cancellable::NONE)?;
        let cookie = bus
            .call_sync(
                Some("org.freedesktop.UPower.PowerProfiles"),
                "/org/freedesktop/UPower/PowerProfiles",
                "org.freedesktop.UPower.PowerProfiles",
                "HoldProfile",
                Some(&(profile, reason, "dotfiles-desktop").to_variant()),
                None,
                gio::DBusCallFlags::NONE,
                3000,
                gio::Cancellable::NONE,
            )?
            .child_value(0)
            .get::<u32>()
            .context("Invalid power profile hold cookie")?;
        Ok(Self { bus, cookie })
    }
}
impl Drop for PowerProfileHold {
    fn drop(&mut self) {
        let _ = self.bus.call_sync(
            Some("org.freedesktop.UPower.PowerProfiles"),
            "/org/freedesktop/UPower/PowerProfiles",
            "org.freedesktop.UPower.PowerProfiles",
            "ReleaseProfile",
            Some(&(self.cookie,).to_variant()),
            None,
            gio::DBusCallFlags::NONE,
            3000,
            gio::Cancellable::NONE,
        );
    }
}
fn watch_until_awake<F, S>(mut asleep: F, mut sleep: S, interval: Duration)
where
    F: FnMut() -> bool,
    S: FnMut(Duration),
{
    while asleep() {
        sleep(interval);
    }
}
fn server_watch() -> Result<()> {
    let Some(_lock) = try_lock(&runtime()?.join("dotfiles-server-mode.lock"))? else {
        return Ok(());
    };
    if !hypr_monitors().is_ok_and(|m| monitors_asleep(&m)) {
        return Ok(());
    }
    let _hold = PowerProfileHold::acquire("power-saver", "Server mode (displays off)")?;
    watch_until_awake(
        || hypr_monitors().is_ok_and(|m| monitors_asleep(&m)),
        std::thread::sleep,
        Duration::from_millis(500),
    );
    Ok(())
}
fn spawn_server_watch() -> Result<()> {
    let active = Command::new("systemctl")
        .args(["--user", "is-active", "--quiet", "dotfiles-hyprland-server"])
        .status()
        .is_ok_and(|s| s.success());
    if active {
        return Ok(());
    }
    let exe = std::env::current_exe().context("Cannot resolve dotfiles-desktop path")?;
    let mut c = command(&[
        "systemd-run",
        "--user",
        "--collect",
        "--quiet",
        "--unit=dotfiles-hyprland-server",
        "--slice=session.slice",
        "--property=PartOf=graphical-session.target",
    ]);
    for key in ["HYPRLAND_INSTANCE_SIGNATURE", "WAYLAND_DISPLAY"] {
        if let Ok(value) = std::env::var(key) {
            c.arg(format!("--setenv={key}={value}"));
        }
    }
    c.arg(exe).args(["shell", "server-watch"]);
    output(c, None, Duration::from_secs(5))?;
    Ok(())
}
fn server_mode() -> Result<()> {
    wait_for_cursor_settle(
        || {
            run(&["hyprctl", "cursorpos"])
                .ok()
                .as_deref()
                .and_then(parse_cursor_pos)
        },
        std::thread::sleep,
        Duration::from_millis(500),
        Duration::from_millis(100),
        Duration::from_millis(2500),
    );
    let response = run(&["hyprctl", "dispatch", r#"hl.dsp.dpms("off")"#])?;
    if response.trim() != "ok" {
        bail!("hyprctl dispatch hl.dsp.dpms(\"off\"): {}", response.trim());
    }
    if let Err(error) = spawn_server_watch() {
        eprintln!("server power-saver hold skipped: {error:#}");
    }
    Ok(())
}
fn appearance(settings: &gio::Settings) -> Value {
    json!({"dark":settings.string("color-scheme")=="prefer-dark"})
}
fn set_appearance(mode: &str) -> Result<()> {
    set_appearance_with(mode, &gio::Settings::new("org.gnome.desktop.interface"))
}
fn set_appearance_with(mode: &str, s: &gio::Settings) -> Result<()> {
    if !["light", "dark"].contains(&mode) {
        bail!("Expected light or dark");
    }
    let theme = s.string("gtk-theme");
    let family = match theme.as_str() {
        "Adwaita" | "Adwaita-dark" => Some(("Adwaita", "Adwaita-dark")),
        "adw-gtk3" | "adw-gtk3-dark" => Some(("adw-gtk3", "adw-gtk3-dark")),
        _ => None,
    };
    if !s.is_writable("color-scheme") || (family.is_some() && !s.is_writable("gtk-theme")) {
        bail!("System appearance settings are locked");
    }
    if let Some((light, dark)) = family {
        s.set_string("gtk-theme", if mode == "dark" { dark } else { light })?;
    }
    s.set_string(
        "color-scheme",
        if mode == "dark" {
            "prefer-dark"
        } else {
            "prefer-light"
        },
    )?;
    gio::Settings::sync();
    Ok(())
}
fn session_info() -> Value {
    let devices = json(&["hyprctl", "devices", "-j"]).unwrap_or(Value::Null);
    let keyboard = rows(&devices["keyboards"])
        .iter()
        .find(|k| k["main"] == true);
    json!({"layout":keyboard.and_then(|k|k["active_keymap"].as_str()).unwrap_or("English (US)"), "keyboard":keyboard.map(|k|s(k,"name")).unwrap_or("")})
}
fn ethernet() -> Value {
    let mut c = command(&[
        "/usr/bin/nmcli",
        "-t",
        "--escape",
        "no",
        "-f",
        "DEVICE,TYPE,STATE",
        "device",
        "status",
    ]);
    c.env("LC_ALL", "C");
    let Ok(output) = output(c, None, Duration::from_secs(3)) else {
        return json!({"devices":[],"unavailable":true});
    };
    ethernet_lines(&output)
}
fn ethernet_lines(output: &str) -> Value {
    let devices:Vec<_>=output.lines().filter_map(|line| {let fields:Vec<_>=line.splitn(3,':').collect(); if fields.len()!=3||fields[1]!="ethernet" {return None;}
        let connected=fields[2].starts_with("connected"); let speed=fs::read_to_string(PathBuf::from("/sys/class/net").join(fields[0]).join("speed")).ok().and_then(|s|s.trim().parse::<u64>().ok()).unwrap_or(0);
        let state=if connected {"Connected"}else{match fields[2]{"disconnected"=>"Disconnected","unavailable"=>"Cable unplugged","unmanaged"=>"Unmanaged",other=>other}};
        Some(json!({"name":fields[0],"state":state,"connected":connected,"speed":if connected{speed}else{0}}))}).collect();
    json!({"devices":devices,"unavailable":false})
}
fn vpn_list() -> Value {
    let mut c = command(&[
        "/usr/bin/nmcli",
        "-t",
        "--escape",
        "no",
        "-f",
        "UUID,TYPE,STATE,NAME",
        "connection",
        "show",
    ]);
    c.env("LC_ALL", "C");
    let Ok(output) = output(c, None, Duration::from_secs(3)) else {
        return json!({"profiles":[],"unavailable":true});
    };
    json!({"profiles":vpn_lines(&output),"unavailable":false})
}
fn vpn_lines(output: &str) -> Vec<Value> {
    let mut profiles: Vec<(String, String, Value)> = output
        .lines()
        .filter_map(|line| {
            let mut fields = line.splitn(4, ':');
            let uuid = fields.next()?.trim();
            let kind = fields.next()?.trim();
            let raw_state = fields.next()?.trim();
            let name = fields.next()?.trim();
            if uuid.is_empty() || name.is_empty() || !matches!(kind, "vpn" | "wireguard") {
                return None;
            }
            let state = match raw_state {
                "activated" => "connected",
                "activating" => "connecting",
                "deactivating" => "disconnecting",
                _ => "disconnected",
            };
            Some((
                name.to_ascii_lowercase(),
                uuid.to_string(),
                json!({
                    "uuid": uuid,
                    "name": name,
                    "kind": kind,
                    "state": state,
                    "active": state == "connected",
                }),
            ))
        })
        .collect();
    profiles.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
    profiles.into_iter().map(|(_, _, value)| value).collect()
}
fn vpn(action: &str, uuid: &str) -> Result<()> {
    let (wait_secs, timeout) = match action {
        "up" => ("90", Duration::from_secs(95)),
        "down" => ("15", Duration::from_secs(20)),
        _ => bail!("Expected up or down"),
    };
    if uuid.is_empty()
        || uuid.starts_with('-')
        || !uuid.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
    {
        bail!("Invalid VPN profile identifier");
    }
    let mut c = command(&[
        "/usr/bin/nmcli",
        "--wait",
        wait_secs,
        "connection",
        action,
        "uuid",
        uuid,
    ]);
    c.env("LC_ALL", "C");
    match output(c, None, timeout) {
        Ok(_) => emit(&json!({"ok": true})),
        Err(error) => {
            let _ = emit(&json!({"ok": false, "error": nmcli_error(&error)}));
            Err(error)
        }
    }
}
fn nmcli_error(error: &anyhow::Error) -> String {
    let text = error.to_string();
    let detail = text
        .split_once("Error: ")
        .map(|(_, rest)| rest)
        .unwrap_or(&text);
    let line = detail.lines().next().unwrap_or("").trim();
    if line.is_empty() {
        "VPN action failed.".to_string()
    } else {
        line.to_string()
    }
}
pub struct Sampler {
    root: PathBuf,
    cpu: Option<(u64, u64)>,
    net: Option<(Instant, u64, u64)>,
}
impl Sampler {
    pub fn new(root: PathBuf) -> Self {
        Self {
            root,
            cpu: None,
            net: None,
        }
    }
    fn read(&self, path: &str) -> Result<String> {
        Ok(fs::read_to_string(
            self.root.join(path.trim_start_matches('/')),
        )?)
    }
    pub fn sample(&mut self) -> Result<Value> {
        let now = Instant::now();
        let values: Vec<u64> = self
            .read("proc/stat")?
            .lines()
            .next()
            .context("Empty CPU statistics")?
            .split_whitespace()
            .skip(1)
            .take(8)
            .map(str::parse)
            .collect::<std::result::Result<_, _>>()?;
        if values.len() < 4 {
            bail!("Truncated CPU statistics");
        }
        let total = values.iter().sum();
        let idle = values[3] + values.get(4).copied().unwrap_or(0);
        let cpu = self.cpu.and_then(|(t, i)| {
            let dt = u64::checked_sub(total, t)?;
            if dt == 0 {
                return None;
            }
            let di = idle.saturating_sub(i);
            Some((100. * dt.saturating_sub(di) as f64 / dt as f64).clamp(0., 100.))
        });
        self.cpu = Some((total, idle));
        let memory: HashMap<String, u64> = self
            .read("proc/meminfo")?
            .lines()
            .filter_map(|l| {
                let (k, v) = l.split_once(':')?;
                Some((
                    k.into(),
                    v.split_whitespace().next()?.parse::<u64>().ok()? * 1024,
                ))
            })
            .collect();
        let total = *memory
            .get("MemTotal")
            .filter(|&&n| n > 0)
            .context("Missing memory total")?;
        let used = total.saturating_sub(
            *memory
                .get("MemAvailable")
                .or(memory.get("MemFree"))
                .unwrap_or(&0),
        );
        let (mut rx, mut tx) = (0u64, 0u64);
        for line in self.read("proc/net/dev")?.lines().skip(2) {
            let Some((device, data)) = line.split_once(':') else {
                continue;
            };
            if device.trim() == "lo" {
                continue;
            }
            let data: Vec<_> = data.split_whitespace().collect();
            if data.len() >= 9 {
                rx = rx.saturating_add(data[0].parse()?);
                tx = tx.saturating_add(data[8].parse()?);
            }
        }
        let (down, up) = self
            .net
            .map(|(at, r, t)| {
                let dt = now.duration_since(at).as_secs_f64().max(f64::EPSILON);
                (
                    rx.saturating_sub(r) as f64 / dt,
                    tx.saturating_sub(t) as f64 / dt,
                )
            })
            .unwrap_or((0., 0.));
        self.net = Some((now, rx, tx));
        let disk = if self.root == std::path::Path::new("/") {
            home()
        } else {
            self.root.clone()
        };
        let name = std::ffi::CString::new(disk.as_os_str().as_encoded_bytes())?;
        let mut stat = std::mem::MaybeUninit::<libc::statvfs>::uninit();
        if unsafe { libc::statvfs(name.as_ptr(), stat.as_mut_ptr()) } != 0 {
            return Err(std::io::Error::last_os_error().into());
        }
        let stat = unsafe { stat.assume_init() };
        let disk_total = stat.f_blocks * stat.f_frsize;
        let disk_used = (stat.f_blocks - stat.f_bfree) * stat.f_frsize;
        let mut result = json!({"cpu":cpu,"memoryUsed":used,"memoryTotal":total,"memory":used as f64*100./total as f64,"swapUsed":memory.get("SwapTotal").unwrap_or(&0).saturating_sub(*memory.get("SwapFree").unwrap_or(&0)),"down":down,"up":up,"diskUsed":disk_used,"diskTotal":disk_total,"disk":if disk_total>0{disk_used as f64*100./disk_total as f64}else{0.},"diskPath":disk,"uptime":self.read("proc/uptime")?.split_whitespace().next().unwrap_or("0").parse::<f64>()?,"gpu":null,"gpuTemperature":null,"cpuTemperature":null,"vramUsed":null,"vramTotal":null});
        for sensor in entries(self.root.join("sys/class/hwmon")) {
            for label in entries(sensor) {
                if !label.to_string_lossy().ends_with("_label") {
                    continue;
                }
                let text = fs::read_to_string(&label).unwrap_or_default();
                if ["Tdie", "Tctl", "Package id 0"].contains(&text.trim())
                    && let Some(n) = number(&PathBuf::from(
                        label.to_string_lossy().replace("_label", "_input"),
                    ))
                {
                    result["cpuTemperature"] = json!(n / 1000.);
                    break;
                }
            }
            if !result["cpuTemperature"].is_null() {
                break;
            }
        }
        let mut cards = entries(self.root.join("sys/class/drm"));
        cards.retain(|card| {
            card.file_name()
                .and_then(|name| name.to_str())
                .and_then(|name| name.strip_prefix("card"))
                .is_some_and(|index| !index.is_empty() && index.bytes().all(|b| b.is_ascii_digit()))
        });
        // DRM card numbers reflect enumeration, not which GPU is primary.
        // Prefer the firmware primary, then the largest VRAM capacity when
        // no primary is exposed. Keep all metrics on the same selected card.
        cards.sort_by_cached_key(|card| {
            let device = card.join("device");
            std::cmp::Reverse((
                number(&device.join("boot_vga")) == Some(1.),
                number(&device.join("mem_info_vram_total")).unwrap_or(0.) as u64,
            ))
        });
        for card in cards {
            let device = card.join("device");
            if let Some(busy) = number(&device.join("gpu_busy_percent")) {
                result["gpu"] = json!(busy);
                result["vramUsed"] = json!(number(&device.join("mem_info_vram_used")));
                result["vramTotal"] = json!(number(&device.join("mem_info_vram_total")));
                for sensor in entries(device.join("hwmon")) {
                    if let Some(n) = number(&sensor.join("temp1_input")) {
                        result["gpuTemperature"] = json!(n / 1000.);
                    }
                }
                break;
            }
        }
        if result["gpu"].is_null()
            && self.root == std::path::Path::new("/")
            && exists("nvidia-smi")
            && let Ok(text) = output(
                command(&[
                    "nvidia-smi",
                    "--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total",
                    "--format=csv,noheader,nounits",
                ]),
                None,
                Duration::from_secs(1),
            )
        {
            let ns: Vec<f64> = text
                .lines()
                .next()
                .unwrap_or("")
                .split(',')
                .filter_map(|s| s.trim().parse().ok())
                .collect();
            if ns.len() == 4 {
                result["gpu"] = json!(ns[0]);
                result["gpuTemperature"] = json!(ns[1]);
                result["vramUsed"] = json!(ns[2] * 1048576.);
                result["vramTotal"] = json!(ns[3] * 1048576.);
            }
        }
        Ok(result)
    }
}
fn entries(path: PathBuf) -> Vec<PathBuf> {
    let mut result: Vec<_> = fs::read_dir(path)
        .into_iter()
        .flatten()
        .filter_map(|r| r.ok().map(|r| r.path()))
        .collect();
    result.sort();
    result
}
fn number(path: &std::path::Path) -> Option<f64> {
    fs::read_to_string(path).ok()?.trim().parse().ok()
}
pub fn monitors() -> Result<Value> {
    json(&["hyprctl", "monitors", "-j"])
}
pub fn ddc_read(serial: &str) -> Result<(u32, u32)> {
    let text = output(
        command(&["ddcutil", "--sn", serial, "--terse", "getvcp", "10"]),
        None,
        Duration::from_secs(5),
    )?;
    for l in text.lines() {
        let p: Vec<_> = l.split_whitespace().collect();
        if p.len() == 5 && p[..3] == ["VCP", "10", "C"] {
            let c = p[3].parse()?;
            let m = p[4].parse()?;
            if m > 0 && c <= m {
                return Ok((c, m));
            }
        }
    }
    bail!("Monitor returned an invalid brightness level")
}
fn brightness_list() -> Result<Value> {
    let ms = monitors()?;
    let devices:Vec<_>=rows(&ms).iter().map(|m|{let mut row=json!({"name":m["name"],"description":m["description"].as_str().filter(|s|!s.is_empty()).unwrap_or(s(m,"name")),"supported":false,"level":0,"error":""});if !s(m,"serial").is_empty()&& let Ok((c,max))=ddc_read(s(m,"serial")){row["supported"]=json!(true);row["level"]=json!(c as f64/max as f64);return row;}row["error"]=json!("Brightness control is unavailable for this monitor.");row}).collect();
    Ok(json!({"devices":devices}))
}
fn brightness_set(name: &str, level: f64) -> Result<Value> {
    if !level.is_finite() || !(0.0..=1.0).contains(&level) {
        bail!("Brightness must be between 0 and 1");
    }
    let ms = monitors()?;
    let m = rows(&ms)
        .iter()
        .find(|m| s(m, "name") == name)
        .context("The selected monitor is no longer available")?;
    let serial = s(m, "serial");
    if serial.is_empty() {
        bail!("This monitor has no DDC serial");
    }
    let _lock = Lock::acquire(&runtime()?.join("dotfiles-monitor-brightness.lock"), false)?;
    let (_, max) = ddc_read(serial)?;
    output(
        command(&[
            "ddcutil",
            "--sn",
            serial,
            "--noverify",
            "setvcp",
            "10",
            &(level * max as f64).round_ties_even().to_string(),
        ]),
        None,
        Duration::from_secs(5),
    )?;
    let (c, max) = ddc_read(serial)?;
    Ok(json!({"name":name,"level":c as f64/max as f64,"current":c,"maximum":max}))
}

fn transfer(
    direction: &str,
    size: u64,
    payload: &std::path::Path,
    epoch: Instant,
) -> Result<(f64, f64, f64)> {
    let nonce = transfer_nonce();
    let mut c = command(&[
        "/usr/bin/curl",
        "--disable",
        "--silent",
        "--show-error",
        "--fail",
        "--connect-timeout",
        "5",
        "--max-time",
        "8",
        "--proto",
        "=https",
        "--header",
        "Cache-Control: no-store",
        "--header",
        "Accept-Encoding: identity",
        "--output",
        "/dev/null",
        "--write-out",
        "%{json}",
    ]);
    if direction == "download" {
        c.arg(format!(
            "https://speed.cloudflare.com/__down?bytes={size}&nonce={nonce}"
        ));
    } else {
        c.args(["--request", "POST", "--upload-file"])
            .arg(payload)
            .args([
                "--header",
                "Content-Type: application/octet-stream",
                "--header",
                "Expect:",
            ])
            .arg(format!("https://speed.cloudflare.com/__up?nonce={nonce}"));
    }
    // Curl bounds the request; retain useful partial downloads when its time budget expires.
    let result = c.output()?;
    let end = epoch.elapsed().as_secs_f64();
    let data: Value = serde_json::from_slice(&result.stdout)?;
    measurement(direction, size, result.status.code(), &data, end)
}
fn transfer_nonce() -> String {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    format!(
        "{:x}-{:x}-{:x}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos(),
        NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
    )
}
fn measurement(
    direction: &str,
    size: u64,
    exit_code: Option<i32>,
    data: &Value,
    end: f64,
) -> Result<(f64, f64, f64)> {
    let bytes = data[if direction == "download" {
        "size_download"
    } else {
        "size_upload"
    }]
    .as_f64()
    .context("Missing payload byte count")?;
    let total = data["time_total"]
        .as_f64()
        .context("Missing transfer duration")?;
    let ready = data[if direction == "download" {
        "time_starttransfer"
    } else {
        "time_pretransfer"
    }]
    .as_f64()
    .context("Missing transfer start time")?;
    let partial = direction == "download" && exit_code == Some(28) && bytes >= 65536.;
    if data["http_code"] != 200
        || bytes <= 0.
        || total <= ready
        || ready < 0.
        || ![bytes, total, ready].iter().all(|n| n.is_finite())
        || (!(exit_code == Some(0)) && !partial)
        || ((exit_code == Some(0)) && bytes != size as f64)
    {
        bail!("Invalid {direction} measurement");
    }
    Ok((bytes, end - total + ready, end))
}
fn measure_direction(direction: &str, path: &std::path::Path) -> Result<f64> {
    const PROBE: u64 = 256 * 1024;
    const MAX: u64 = 32 * 1024 * 1024;
    let prepare = |size| -> Result<()> {
        if direction == "upload" {
            fs::File::create(path)?.set_len(size)?;
        }
        Ok(())
    };
    let epoch = Instant::now();
    prepare(PROBE)?;
    let (b, s, e) = transfer(direction, PROBE, path, epoch)?;
    let mut size = ((b / (e - s) * 1.5 / 4.) as u64).clamp(PROBE, MAX);
    let mut rate = 0.;
    for _ in 0..3 {
        prepare(size)?;
        let samples = std::thread::scope(|scope| {
            let threads: Vec<_> = (0..4)
                .map(|_| scope.spawn(|| transfer(direction, size, path, epoch)))
                .collect();
            threads
                .into_iter()
                .map(|t| {
                    t.join()
                        .map_err(|_| anyhow::anyhow!("Speed worker panicked"))?
                })
                .collect::<Result<Vec<_>>>()
        })?;
        let bytes: f64 = samples.iter().map(|x| x.0).sum();
        let elapsed = samples
            .iter()
            .map(|x| x.2)
            .fold(f64::NEG_INFINITY, f64::max)
            - samples.iter().map(|x| x.1).fold(f64::INFINITY, f64::min);
        if elapsed <= 0. || !elapsed.is_finite() {
            bail!("No usable transfer measurement");
        }
        rate = bytes * 8. / elapsed / 1_000_000.;
        if elapsed >= 0.9 || size == MAX {
            break;
        }
        size = ((size as f64 * (1.5 / elapsed).max(2.)) as u64).min(MAX);
    }
    Ok(rate)
}
fn speed_test() -> Result<()> {
    let result = (|| -> Result<Value> {
        let tmp = tempfile::tempdir()?;
        let p = tmp.path().join("payload.bin");
        emit(&json!({"phase":"download"}))?;
        let down = measure_direction("download", &p)?;
        emit(&json!({"phase":"upload"}))?;
        let up = measure_direction("upload", &p)?;
        Ok(
            json!({"download":(down*10.).round()/10.,"upload":(up*10.).round()/10.,"measuredAt":chrono::Utc::now().timestamp_millis(),"provider":"Cloudflare"}),
        )
    })();
    match result {
        Ok(result) => {
            if let Err(e) = atomic_json(
                &xdg("XDG_CACHE_HOME", ".cache").join("dotfiles/hyprland/internet-speed.json"),
                &json!({"version":1,"result":result}),
            ) {
                eprintln!("Could not cache speed result: {e}");
            }
            emit(&json!({"result":result}))
        }
        Err(e) => {
            emit(&json!({"error":"Speed test failed. Try again."}))?;
            Err(e)
        }
    }
}

fn find_jpeg_marker(haystack: &[u8], marker: [u8; 2], from: usize) -> Option<usize> {
    if haystack.len() < from + 2 {
        return None;
    }
    haystack[from..]
        .windows(2)
        .position(|w| w == marker)
        .map(|i| from + i)
}

fn camera_preview(target: &str, fps: u32) -> Result<()> {
    use std::os::unix::process::CommandExt;
    use std::process::Stdio;
    use std::sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    };

    let stop = Arc::new(AtomicBool::new(false));
    let _ = signal_hook::flag::register(signal_hook::consts::SIGTERM, stop.clone());
    let _ = signal_hook::flag::register(signal_hook::consts::SIGINT, stop.clone());

    let runtime_dir = runtime().unwrap_or_else(|_| PathBuf::from("/tmp"));
    let pid = std::process::id();
    let paths = [
        runtime_dir.join(format!("dotfiles-cam-preview-{pid}-0.jpg")),
        runtime_dir.join(format!("dotfiles-cam-preview-{pid}-1.jpg")),
    ];

    let mut cmd = Command::new("gst-launch-1.0");
    cmd.args([
        "-q",
        "pipewiresrc",
        &format!("target-object={target}"),
        "stream-properties=props,node.name=dotfiles-camera-preview,application.name=dotfiles-camera-preview",
        "!",
        "videoconvert",
        "!",
        "jpegenc",
        "quality=82",
        "!",
        "fdsink",
        "fd=1",
        "sync=false",
    ])
    .stdout(Stdio::piped())
    .stderr(Stdio::null());
    unsafe {
        cmd.pre_exec(|| {
            libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGKILL);
            Ok(())
        });
    }

    let mut child = cmd.spawn().context("launching gst-launch-1.0 camera preview")?;

    struct PreviewGuard {
        child: std::process::Child,
        paths: [PathBuf; 2],
    }
    impl Drop for PreviewGuard {
        fn drop(&mut self) {
            let _ = self.child.kill();
            let _ = self.child.wait();
            for p in &self.paths {
                let _ = fs::remove_file(p);
            }
        }
    }

    let mut reader = child
        .stdout
        .take()
        .context("taking gst-launch-1.0 stdout")?;
    let reader_fd = std::os::fd::AsRawFd::as_raw_fd(&reader);
    let _guard = PreviewGuard {
        child,
        paths: paths.clone(),
    };

    let min_interval = Duration::from_secs_f64(1.0 / fps.clamp(1, 60) as f64);
    let mut chunk = vec![0u8; 65536];
    let mut buf = Vec::with_capacity(131072);
    let mut seq = 0u64;
    let mut last_emit = Instant::now() - min_interval;
    let mut stdout = std::io::stdout().lock();

    while !stop.load(Ordering::Relaxed) {
        let mut pfd = libc::pollfd {
            fd: reader_fd,
            events: libc::POLLIN,
            revents: 0,
        };
        let ready = unsafe { libc::poll(&mut pfd, 1, 100) };
        if ready == 0 {
            continue;
        }
        if ready < 0 {
            if std::io::Error::last_os_error().kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            break;
        }
        if (pfd.revents & (libc::POLLERR | libc::POLLNVAL)) != 0 {
            break;
        }
        let n = match reader.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => break,
        };
        buf.extend_from_slice(&chunk[..n]);
        loop {
            let Some(start) = find_jpeg_marker(&buf, [0xFF, 0xD8], 0) else {
                buf.clear();
                break;
            };
            if start > 0 {
                buf.drain(..start);
            }
            let Some(end) = find_jpeg_marker(&buf, [0xFF, 0xD9], 2) else {
                break;
            };
            let frame_len = end + 2;
            let now = Instant::now();
            if now.duration_since(last_emit) >= min_interval {
                last_emit = now;
                let path = &paths[(seq & 1) as usize];
                if fs::write(path, &buf[..frame_len]).is_ok() {
                    seq += 1;
                    if writeln!(stdout, "file://{}?{seq}", path.display()).is_err()
                        || stdout.flush().is_err()
                    {
                        return Ok(());
                    }
                }
            }
            buf.drain(..frame_len);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn vpn_lines_parses_vpn_and_wireguard_and_preserves_colons() {
        let sample = "\
fe8a11a4-6586-3d24-b8ee-00ee379cf063:802-3-ethernet:activated:eno1
5eacc07e-942a-4e51-8096-88ea81002e06:vpn:activated:fel
11111111-2222-3333-4444-555555555555:wireguard::Work: EU
22222222-2222-3333-4444-555555555555:vpn:activating:alpha
";
        let profiles = vpn_lines(sample);
        assert_eq!(profiles.len(), 3);
        assert_eq!(profiles[0]["name"], "alpha");
        assert_eq!(profiles[0]["state"], "connecting");
        assert_eq!(profiles[0]["active"], false);
        assert_eq!(profiles[1]["name"], "fel");
        assert_eq!(profiles[1]["state"], "connected");
        assert_eq!(profiles[1]["active"], true);
        assert_eq!(profiles[2]["name"], "Work: EU");
        assert_eq!(profiles[2]["kind"], "wireguard");
        assert_eq!(profiles[2]["state"], "disconnected");
    }

    #[test]
    fn nmcli_error_strips_command_prefix() {
        let err = anyhow::anyhow!(
            "\"/usr/bin/nmcli\" \"connection\" \"up\": Error: Connection activation failed: Secrets were required"
        );
        assert_eq!(
            nmcli_error(&err),
            "Connection activation failed: Secrets were required"
        );
    }

    #[test]
    fn parse_cursor_pos_parses_hyprctl_output() {
        assert_eq!(parse_cursor_pos("1280, 720\n"), Some((1280, 720)));
        assert_eq!(parse_cursor_pos("-10, 0"), Some((-10, 0)));
        assert_eq!(parse_cursor_pos("invalid"), None);
    }

    #[test]
    fn cursor_settle_waits_for_stillness_after_release_motion() {
        let mut positions = vec![
            Some((100, 100)),
            Some((104, 101)),
            Some((106, 101)),
            Some((106, 101)),
            Some((106, 101)),
            Some((106, 101)),
        ]
        .into_iter();
        let mut waited = Duration::ZERO;
        wait_for_cursor_settle(
            || positions.next().unwrap_or(Some((106, 101))),
            |d| waited += d,
            Duration::from_millis(300),
            Duration::from_millis(100),
            Duration::from_millis(2000),
        );
        assert_eq!(waited, Duration::from_millis(500));
    }

    #[test]
    fn cursor_settle_caps_at_max_wait_and_handles_missing_cursor() {
        let mut x = 0;
        let mut waited = Duration::ZERO;
        wait_for_cursor_settle(
            || {
                x += 1;
                Some((x, 0))
            },
            |d| waited += d,
            Duration::from_millis(500),
            Duration::from_millis(100),
            Duration::from_millis(1000),
        );
        assert_eq!(waited, Duration::from_millis(1000));

        let mut fallback_wait = Duration::ZERO;
        wait_for_cursor_settle(
            || None,
            |d| fallback_wait += d,
            Duration::from_millis(500),
            Duration::from_millis(100),
            Duration::from_millis(2500),
        );
        assert_eq!(fallback_wait, Duration::from_millis(500));
    }

    #[test]
    fn monitors_asleep_requires_all_enabled_monitors_dpms_off() {
        assert!(monitors_asleep(&json!([
            {"name": "DP-3", "disabled": false, "dpmsStatus": false},
            {"name": "HDMI-A-1", "disabled": false, "dpmsStatus": false}
        ])));
        assert!(monitors_asleep(&json!([
            {"name": "DP-3", "disabled": false, "dpmsStatus": false},
            {"name": "DP-1", "disabled": true, "dpmsStatus": true}
        ])));
        assert!(!monitors_asleep(&json!([
            {"name": "DP-3", "disabled": false, "dpmsStatus": false},
            {"name": "HDMI-A-1", "disabled": false, "dpmsStatus": true}
        ])));
        assert!(!monitors_asleep(&json!([])));
        assert!(!monitors_asleep(&json!([
            {"name": "DP-1", "disabled": true, "dpmsStatus": false}
        ])));
    }

    #[test]
    fn watch_until_awake_stops_as_soon_as_display_wakes() {
        let mut states = vec![true, true, true, false].into_iter();
        let mut sleeps = 0usize;
        watch_until_awake(
            || states.next().unwrap_or(false),
            |_| sleeps += 1,
            Duration::from_millis(500),
        );
        assert_eq!(sleeps, 3);
    }
}
