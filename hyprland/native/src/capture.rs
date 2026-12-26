use crate::capture_wayland::{
    CaptureRect, CapturedOutput, LogicalRect, MonitorSpec, WaylandCapturer, apply_capture_layout,
    crop_region_from_outputs, encode_png_fast, frame_window_raw, sample_bmp_pixel,
};
use crate::recording_audio::Options as AudioOptions;
use crate::recording_compose::compose;
use crate::util::*;
use anyhow::{Context, Result, bail};
use serde_json::{Value, json};
use std::{
    fs,
    io::{BufRead, BufReader, Read, Write},
    os::{
        fd::{AsRawFd, RawFd},
        unix::{
            fs::PermissionsExt,
            net::{UnixListener, UnixStream},
            process::CommandExt,
        },
    },
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
    time::{Duration, Instant, SystemTime},
};
use wl_clipboard_rs::copy::{MimeType, Options as CopyOptions, Source as CopySource};

const RECORD: &str = "dotfiles-hyprland-record.service";
const WORKER_SOCKET: &str = "dotfiles-capture-worker.sock";

static CLIPBOARD_GENERATION: AtomicU64 = AtomicU64::new(0);

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum RecordingQuality {
    Minimal,
    #[default]
    Medium,
    Lossless,
}
impl RecordingQuality {
    fn parse(value: &str) -> Result<Self> {
        match value {
            "minimal" => Ok(Self::Minimal),
            "medium" => Ok(Self::Medium),
            "lossless" => Ok(Self::Lossless),
            _ => bail!("Recording quality must be minimal, medium, or lossless"),
        }
    }
    fn as_str(self) -> &'static str {
        match self {
            Self::Minimal => "minimal",
            Self::Medium => "medium",
            Self::Lossless => "lossless",
        }
    }
    pub fn capped_dimensions(self, width: u64, height: u64) -> Option<(u64, u64)> {
        if self != Self::Minimal {
            return None;
        }
        let (limit_w, limit_h) = if width >= height {
            (1920, 1080)
        } else {
            (1080, 1920)
        };
        if width <= limit_w && height <= limit_h {
            return None;
        }
        let factor = (limit_w as f64 / width as f64).min(limit_h as f64 / height as f64);
        let scaled_w = (((width as f64 * factor).round_ties_even() as u64) / 2 * 2).max(2);
        let scaled_h = (((height as f64 * factor).round_ties_even() as u64) / 2 * 2).max(2);
        Some((scaled_w, scaled_h))
    }
    pub fn vaapi_qp(self) -> Option<u8> {
        match self {
            Self::Minimal => Some(32),
            Self::Medium => Some(22),
            Self::Lossless => None,
        }
    }
    pub fn software_crf(self) -> Option<u8> {
        match self {
            Self::Minimal => Some(30),
            Self::Medium => Some(20),
            Self::Lossless => None,
        }
    }
    fn apply_wl_screenrec(
        self,
        command: &mut Command,
        resolution: Option<(u64, u64)>,
        intermediate: bool,
    ) {
        if let Some((w, h)) = resolution {
            command.args(["--encode-resolution", &format!("{w}x{h}")]);
        }
        match self.vaapi_qp() {
            Some(qp) => {
                let qp = if intermediate { qp.min(18) } else { qp };
                command.args(["--ffmpeg-encoder-options", &format!("rc_mode=CQP,qp={qp}")]);
            }
            None => {
                command.args([
                    "--no-hw",
                    "--ffmpeg-encoder",
                    "libx264rgb",
                    "--encode-pixfmt",
                    "bgr0",
                    "--ffmpeg-encoder-options",
                    "preset=ultrafast,qp=0",
                ]);
            }
        }
    }
}
#[derive(Debug, PartialEq, Eq)]
struct RecordingOptions {
    audio: AudioOptions,
    fps: u32,
    quality: RecordingQuality,
}
impl RecordingOptions {
    fn parse(args: &[String]) -> Result<Self> {
        let mut fps = 60;
        let mut quality = RecordingQuality::default();
        let mut audio = vec![];
        let mut args = args.iter();
        while let Some(flag) = args.next() {
            if flag == "--fps" {
                fps = args
                    .next()
                    .context("Missing recording frame rate")?
                    .parse()?;
                if ![60, 120, 144, 165].contains(&fps) {
                    bail!("Recording frame rate must be 60, 120, 144, or 165");
                }
            } else if flag == "--quality" {
                quality =
                    RecordingQuality::parse(args.next().context("Missing recording quality")?)?;
            } else {
                audio.push(flag.clone());
            }
        }
        Ok(Self {
            audio: AudioOptions::parse(&audio)?,
            fps,
            quality,
        })
    }
    fn flags(&self) -> Vec<String> {
        let mut flags = vec![
            "--fps".into(),
            self.fps.to_string(),
            "--quality".into(),
            self.quality.as_str().into(),
        ];
        flags.extend(self.audio.flags().into_iter().map(String::from));
        flags
    }
}

fn hypr_socket_path(filename: &str) -> Result<PathBuf> {
    let sig = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE")
        .context("HYPRLAND_INSTANCE_SIGNATURE is not set")?;
    Ok(runtime()?.join("hypr").join(sig).join(filename))
}

fn hypr_json(command_str: &str) -> Result<Value> {
    let path = hypr_socket_path(".socket.sock")?;
    let mut stream = UnixStream::connect(&path)?;
    stream.set_read_timeout(Some(Duration::from_secs(2)))?;
    stream.set_write_timeout(Some(Duration::from_secs(2)))?;
    stream.write_all(command_str.as_bytes())?;
    let mut buf = Vec::with_capacity(4096);
    stream.read_to_end(&mut buf)?;
    Ok(serde_json::from_slice(&buf)?)
}

fn preferences_path() -> PathBuf {
    xdg("XDG_STATE_HOME", ".local/state").join("dotfiles/hyprland/capture.json")
}
fn preferences() -> Value {
    read_json(&preferences_path())
        .ok()
        .filter(Value::is_object)
        .unwrap_or(json!({}))
}
fn recording() -> bool {
    Command::new("systemctl")
        .args(["--user", "is-active", "--quiet", RECORD])
        .status()
        .is_ok_and(|s| s.success())
}
fn resolve_output_dir(kind: &str) -> Result<PathBuf> {
    let image = kind == "image";
    let base = run(&["xdg-user-dir", if image { "PICTURES" } else { "VIDEOS" }])
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(|s| PathBuf::from(s.trim()))
        .unwrap_or_else(|| home().join(if image { "Pictures" } else { "Videos" }));
    let dir = base.join(if image { "Screenshots" } else { "Recordings" });
    fs::create_dir_all(&dir)?;
    Ok(dir)
}
fn next_output_path(dir: &Path, kind: &str) -> PathBuf {
    dir.join(format!(
        "{}.{}",
        chrono::Local::now().format("capture-%Y%m%d-%H%M%S-%6f"),
        if kind == "image" { "png" } else { "mp4" }
    ))
}
fn output_path(kind: &str) -> Result<PathBuf> {
    Ok(next_output_path(&resolve_output_dir(kind)?, kind))
}

pub fn capture_box(output: &Value) -> &Value {
    if output["capture"].is_object() {
        &output["capture"]
    } else {
        output
    }
}

pub fn intersection(rect: &Value, out: &Value) -> Value {
    let x = n(rect, "x").max(n(out, "x"));
    let y = n(rect, "y").max(n(out, "y"));
    let right = (n(rect, "x") + n(rect, "width")).min(n(out, "x") + n(out, "width"));
    let bottom = (n(rect, "y") + n(rect, "height")).min(n(out, "y") + n(out, "height"));
    json!({"x":x,"y":y,"width":(right-x).max(0.),"height":(bottom-y).max(0.)})
}
fn selected<'a>(rect: &Value, outputs: &'a Value) -> Vec<(&'a Value, Value)> {
    rows(outputs)
        .iter()
        .filter_map(|o| {
            let p = intersection(rect, capture_box(o));
            if n(&p, "width") > 0. && n(&p, "height") > 0. {
                Some((o, p))
            } else {
                None
            }
        })
        .collect()
}

fn parse_monitors(monitors: &Value) -> Result<Vec<MonitorSpec>> {
    let mut specs = Vec::new();
    for m in rows(monitors) {
        if m["disabled"] == true {
            continue;
        }
        let scale = m["scale"]
            .as_f64()
            .filter(|&s| s > 0.)
            .context("Invalid monitor scale")?;
        let transform = m["transform"].as_u64().unwrap_or(0);
        let (mut w, mut h) = (n(m, "width"), n(m, "height"));
        let (mut pw, mut ph) = (
            m["physicalWidth"].as_f64().unwrap_or(0.),
            m["physicalHeight"].as_f64().unwrap_or(0.),
        );
        if transform % 2 == 1 {
            std::mem::swap(&mut w, &mut h);
            std::mem::swap(&mut pw, &mut ph);
        }
        let x = n(m, "x");
        let y = n(m, "y");
        let width = w / scale;
        let height = h / scale;
        specs.push(MonitorSpec {
            name: s(m, "name").into(),
            x,
            y,
            width,
            height,
            physical_width: pw,
            physical_height: ph,
            scale,
            transform,
            focused: m["focused"] == true,
            capture: CaptureRect {
                x,
                y,
                width,
                height,
                scale,
            },
        });
    }
    Ok(specs)
}

fn cursor_position() -> Option<(f64, f64)> {
    let pos = hypr_json("j/cursorpos").ok()?;
    Some((pos["x"].as_f64()?, pos["y"].as_f64()?))
}

fn outputs_to_json(captured: &[CapturedOutput]) -> Value {
    let rows: Vec<Value> = captured
        .iter()
        .map(|o| {
            let mut obj = json!({
                "name": o.monitor.name,
                "x": o.monitor.x,
                "y": o.monitor.y,
                "width": o.monitor.width,
                "height": o.monitor.height,
                "scale": o.monitor.scale,
                "capture": {
                    "x": o.monitor.capture.x,
                    "y": o.monitor.capture.y,
                    "width": o.monitor.capture.width,
                    "height": o.monitor.capture.height,
                    "scale": o.monitor.capture.scale,
                },
                "focused": o.monitor.focused,
                "plain": url::Url::from_file_path(&o.plain_path).unwrap().as_str(),
            });
            if let Some(cursor_path) = &o.cursor_path {
                obj["cursor"] = json!(url::Url::from_file_path(cursor_path).unwrap().as_str());
            }
            obj
        })
        .collect();
    json!(rows)
}

fn write_file_fast(path: &Path, data: &[u8]) -> Result<()> {
    let parent = path.parent().context("No parent directory")?;
    let mut tmp = tempfile::NamedTempFile::new_in(parent)?;
    tmp.write_all(data)?;
    tmp.persist(path).map_err(|e| e.error)?;
    Ok(())
}

fn copy_png_in_process(png: Vec<u8>, generation: u64) -> Result<()> {
    if generation < CLIPBOARD_GENERATION.load(Ordering::Acquire) {
        return Ok(());
    }
    let mut options = CopyOptions::new();
    options
        .foreground(true)
        .omit_additional_text_mime_types(true);
    let prepared = options.prepare_copy(
        CopySource::Bytes(png.into_boxed_slice()),
        MimeType::Specific("image/png".into()),
    )?;
    std::thread::spawn(move || {
        let _ = prepared.serve();
    });
    Ok(())
}

fn save_screenshot_daemon(png: Vec<u8>, dir: &Path, generation: u64) -> Result<PathBuf> {
    let target = next_output_path(dir, "image");
    copy_png_in_process(png.clone(), generation)?;
    write_file_fast(&target, &png)?;
    Ok(target)
}

fn save_screenshot(image: Vec<u8>) -> Result<PathBuf> {
    let target = output_path("image")?;
    write_file_fast(&target, &image)?;
    status(
        command(&["wl-copy", "--type", "image/png"]),
        Some(image),
        Duration::from_secs(5),
    )?;
    println!("{}", target.display());
    Ok(target)
}

fn active_window_meta() -> Result<(String, Value)> {
    let active = hypr_json("j/activewindow")?;
    let id = active["stableId"]
        .as_str()
        .filter(|id| !id.is_empty())
        .context("No active window is available to capture")?
        .to_string();
    let x = active["at"][0].as_f64().unwrap_or(0.);
    let y = active["at"][1].as_f64().unwrap_or(0.);
    let w = active["size"][0].as_f64().unwrap_or(0.);
    let h = active["size"][1].as_f64().unwrap_or(0.);
    let floating = active["floating"] == true;
    let fullscreen = active["fullscreen"].as_i64().unwrap_or(0) != 0;
    let radius = if floating && !fullscreen { 10 } else { 0 };
    let flash = json!({
        "event": "flash",
        "x": x,
        "y": y,
        "width": w,
        "height": h,
        "radius": radius,
    });
    Ok((id, flash))
}

fn capture_window_standalone(cursor: bool) -> Result<()> {
    let (id, _) = active_window_meta()?;
    let mut capturer = WaylandCapturer::connect(false)?;
    let captured = capturer.capture_window(&id, cursor)?;
    let (fw, fh, rgb) = frame_window_raw(
        &captured.raw,
        captured.width,
        captured.height,
        captured.stride,
        captured.format,
        captured.y_invert,
    )?;
    let png = encode_png_fast(&rgb, fw, fh)?;
    save_screenshot(png)?;
    Ok(())
}

fn capture_ipc(args: &[&str]) -> Result<String> {
    let mut c = command(&[
        "quickshell",
        "ipc",
        "--path",
        &root().join("tools/capture-daemon.qml").to_string_lossy(),
        "call",
        "capture",
    ]);
    c.args(args);
    output(c, None, Duration::from_secs(2))
}

fn cancel_capture_ui(pid: u32, directory: &Path) {
    let cmd = command(&[
        "quickshell",
        "ipc",
        "--pid",
        &pid.to_string(),
        "call",
        "capture",
        "cancelSession",
        &directory.to_string_lossy(),
    ]);
    let _ = output(cmd, None, Duration::from_secs(2));
}

fn open_warm(directory: &Path, stop: Option<&AtomicBool>) -> Result<bool> {
    let mut client = match UnixStream::connect(runtime()?.join("dotfiles-capture.sock")) {
        Ok(client) => client,
        Err(e)
            if matches!(
                e.kind(),
                std::io::ErrorKind::NotFound | std::io::ErrorKind::ConnectionRefused
            ) =>
        {
            return Ok(false);
        }
        Err(e) => return Err(e.into()),
    };
    let pid = {
        client.set_read_timeout(Some(Duration::from_secs(2)))?;
        client.set_write_timeout(Some(Duration::from_secs(2)))?;
        writeln!(
            client,
            "{}",
            json!({"action":"open","directory":directory,"keepAlive":true})
        )?;
        let mut bytes = vec![];
        let mut b = [0; 1024];
        loop {
            let n = client.read(&mut b)?;
            if n == 0 || bytes.len() > 65536 {
                bail!("Capture UI did not acknowledge the session");
            }
            bytes.extend_from_slice(&b[..n]);
            if bytes.contains(&b'\n') {
                break;
            }
        }
        let line = bytes.split(|&b| b == b'\n').next().unwrap();
        let reply: Value = serde_json::from_slice(line)?;
        if reply["accepted"] != true {
            bail!("The capture UI is already busy");
        }
        reply["pid"]
            .as_i64()
            .filter(|&pid| pid > 0 && pid <= i32::MAX as i64)
            .context("Invalid capture UI process ID")? as i32
    };
    let mut polls = 0;
    while !directory.join("result.json").is_file() {
        if stop.is_some_and(|stop| stop.load(Ordering::Relaxed)) {
            return Ok(true);
        }
        if unsafe { libc::kill(pid, 0) } != 0
            && std::io::Error::last_os_error().raw_os_error() == Some(libc::ESRCH)
        {
            bail!("The capture UI stopped before finishing");
        }
        std::thread::sleep(Duration::from_millis(25));
        polls += 1;
        if polls % 40 == 0
            && capture_ipc(&["status"])
                .ok()
                .and_then(|s| serde_json::from_str::<Value>(&s).ok())
                .is_some_and(|s| s["active"] == false)
        {
            return Ok(true);
        }
    }
    Ok(true)
}

fn try_worker_request(request: &Value, stop: Option<&AtomicBool>) -> Result<Option<Value>> {
    let mut client = match UnixStream::connect(runtime()?.join(WORKER_SOCKET)) {
        Ok(c) => c,
        Err(e)
            if matches!(
                e.kind(),
                std::io::ErrorKind::NotFound | std::io::ErrorKind::ConnectionRefused
            ) =>
        {
            return Ok(None);
        }
        Err(e) => return Err(e.into()),
    };
    client.set_write_timeout(Some(Duration::from_secs(2)))?;
    writeln!(client, "{request}")?;
    client.flush()?;

    if let Some(stop) = stop {
        client.set_nonblocking(true)?;
        let mut bytes = Vec::new();
        let mut buf = [0u8; 4096];
        loop {
            if stop.load(Ordering::Relaxed) {
                return Ok(Some(json!({"ok": true, "cancelled": true})));
            }
            let mut pfd = libc::pollfd {
                fd: client.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            };
            let rc = unsafe { libc::poll(&mut pfd, 1, 25) };
            if rc > 0 {
                match client.read(&mut buf) {
                    Ok(0) => bail!("Capture worker disconnected before replying"),
                    Ok(n) => {
                        bytes.extend_from_slice(&buf[..n]);
                        if let Some(pos) = bytes.iter().position(|&b| b == b'\n') {
                            return Ok(Some(serde_json::from_slice(&bytes[..pos])?));
                        }
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {}
                    Err(e) => return Err(e.into()),
                }
            }
        }
    } else {
        let mut reader = BufReader::new(client);
        let mut line = String::new();
        let n = reader.read_line(&mut line)?;
        if n == 0 {
            bail!("Capture worker disconnected before replying");
        }
        Ok(Some(serde_json::from_str(&line)?))
    }
}

fn select(mode: &str) -> Result<()> {
    if !["region", "window", "record", "color"].contains(&mode) {
        bail!("Invalid capture mode");
    }
    if let Some(reply) = try_worker_request(&json!({"action": "select", "mode": mode}), None)? {
        if reply["ok"] == true {
            if let Some(path) = reply["path"].as_str() {
                println!("{path}");
            }
            return Ok(());
        }
        if let Some(err) = reply["error"].as_str() {
            bail!("{err}");
        }
        return Ok(());
    }

    if mode == "record" && recording() {
        let _ = capture_ipc(&["recordingStopped"]);
        run(&["systemctl", "--user", "stop", RECORD])?;
        return Ok(());
    }
    let Some(_lock) = try_lock(&runtime()?.join("dotfiles-capture.lock"))? else {
        return Ok(());
    };
    if mode == "window" {
        return capture_window_standalone(preferences()["cursor"] == true);
    }
    let dir = tempfile::Builder::new()
        .prefix("dotfiles-capture-")
        .tempdir_in(runtime()?)?;
    let picker = mode == "color";
    let mut monitors = parse_monitors(&hypr_json("j/monitors")?)?;
    if monitors.is_empty() {
        bail!("No active displays are available");
    }
    if !picker {
        apply_capture_layout(&mut monitors);
    }
    let mut capturer = WaylandCapturer::connect(false)?;
    let cursor_pos = (!picker).then(cursor_position).flatten();
    let captured = capturer.capture_outputs(&monitors, dir.path(), !picker, cursor_pos)?;
    let outputs = outputs_to_json(&captured);
    if picker {
        atomic_json(
            &dir.path().join("session.json"),
            &json!({"outputs": outputs}),
        )?;
        run_capture_ui(dir.path(), "color-picker.qml", None)?;
        return copy_picked_color(dir.path(), &outputs, false);
    }
    let data = json!({
        "mode": mode,
        "outputs": outputs,
        "render": dir.path().join("render.bmp"),
        "selection": null,
        "preferences": preferences()
    });
    atomic_json(&dir.path().join("session.json"), &data)?;
    if !open_warm(dir.path(), None)? {
        run_capture_ui(dir.path(), "capture.qml", None)?;
    }
    let result = dir.path().join("result.json");
    if result.is_file() {
        let result = read_json(&result)?;
        if let Some(error) = result["error"].as_str() {
            bail!("{error}");
        }
    }
    Ok(())
}

fn run_capture_ui(directory: &Path, config: &str, stop: Option<&AtomicBool>) -> Result<()> {
    let mut c = command(&[
        "quickshell",
        "--path",
        &root().join("tools").join(config).to_string_lossy(),
    ]);
    c.env("DOTFILES_CAPTURE_SESSION", directory);
    let parent = std::process::id() as libc::pid_t;
    unsafe {
        c.pre_exec(move || {
            if libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM) == -1 {
                return Err(std::io::Error::last_os_error());
            }
            if libc::getppid() != parent {
                return Err(std::io::Error::from_raw_os_error(libc::ESRCH));
            }
            Ok(())
        });
    }
    let status = if let Some(stop) = stop {
        use wait_timeout::ChildExt;
        let mut child = c.stdout(Stdio::from(std::io::stderr())).spawn()?;
        loop {
            if stop.load(Ordering::Relaxed) {
                cancel_capture_ui(child.id(), directory);
                if child.wait_timeout(Duration::from_secs(1))?.is_none() {
                    let _ = child.kill();
                    child.wait()?;
                    let cmd = command(&[
                        "quickshell",
                        "ipc",
                        "--path",
                        &root().join("shell/shell.qml").to_string_lossy(),
                        "call",
                        "shell",
                        "capture",
                        "false",
                    ]);
                    let _ = output(cmd, None, Duration::from_secs(2));
                }
                return Ok(());
            }
            if let Some(status) = child.wait_timeout(Duration::from_millis(25))? {
                break status;
            }
        }
    } else {
        c.status()?
    };
    if !status.success() {
        bail!("Capture UI failed");
    }
    Ok(())
}

pub fn select_share_region(
    source: &Value,
    stop: &AtomicBool,
    preview: bool,
) -> Result<Option<[i64; 4]>> {
    if source["kind"] != "screen" {
        bail!("Regions can only be selected on a monitor");
    }
    let monitors_val = hypr_json("j/monitors")?;
    let enabled: Vec<_> = rows(&monitors_val)
        .iter()
        .filter(|monitor| monitor["disabled"] != true)
        .collect();
    let selected_mon = enabled
        .iter()
        .copied()
        .find(|monitor| monitor["name"] == source["output"]);
    let monitor = if preview {
        selected_mon
            .or_else(|| {
                enabled
                    .iter()
                    .copied()
                    .find(|monitor| monitor["focused"] == true)
            })
            .or_else(|| enabled.first().copied())
    } else {
        selected_mon
    }
    .context("The selected monitor is unavailable")?;

    let monitor_name = s(monitor, "name").to_string();
    let specs = parse_monitors(&json!([monitor]))?;
    let output_meta = json!({
        "name": specs[0].name,
        "x": specs[0].x,
        "y": specs[0].y,
        "width": specs[0].width,
        "height": specs[0].height,
        "scale": specs[0].scale,
        "focused": specs[0].focused,
    });

    if let Some(reply) = try_worker_request(
        &json!({"action": "share", "output": monitor_name}),
        Some(stop),
    )? {
        if stop.load(Ordering::Relaxed) || reply["cancelled"] == true {
            return Ok(None);
        }
        if let Some(error) = reply["error"].as_str() {
            bail!("{error}");
        }
        if reply["selection"].is_null() {
            return Ok(None);
        }
        return share_region_coordinates(
            &reply["selection"],
            &output_meta,
            (!preview).then_some(source),
        )
        .map(Some);
    }

    let Some(_lock) = try_lock(&runtime()?.join("dotfiles-capture.lock"))? else {
        bail!("Another capture selector is open");
    };
    let dir = tempfile::Builder::new()
        .prefix("dotfiles-capture-")
        .tempdir_in(runtime()?)?;
    let mut capturer = WaylandCapturer::connect(false)?;
    let captured = capturer.capture_outputs(&specs, dir.path(), false, None)?;
    let outputs = outputs_to_json(&captured);
    if stop.load(Ordering::Relaxed) {
        return Ok(None);
    }
    atomic_json(
        &dir.path().join("session.json"),
        &json!({"mode":"share","outputs":outputs}),
    )?;
    if !open_warm(dir.path(), Some(stop))? {
        run_capture_ui(dir.path(), "capture.qml", Some(stop))?;
    }
    if stop.load(Ordering::Relaxed) {
        return Ok(None);
    }
    let result = read_json(&dir.path().join("result.json"))?;
    if let Some(error) = result["error"].as_str() {
        bail!("{error}");
    }
    if result["selection"].is_null() {
        return Ok(None);
    }
    share_region_coordinates(
        &result["selection"],
        &outputs[0],
        (!preview).then_some(source),
    )
    .map(Some)
}

fn share_region_coordinates(
    selection: &Value,
    output: &Value,
    source: Option<&Value>,
) -> Result<[i64; 4]> {
    let axis = |origin, length| -> Result<(i64, i64)> {
        let start = selection[origin]
            .as_f64()
            .context("Missing selection origin")?;
        let extent = selection[length]
            .as_f64()
            .context("Missing selection size")?;
        let output_start = n(output, origin);
        let output_extent = n(output, length);
        let limit = match source {
            Some(source) => source[length].as_i64().context("Missing monitor size")?,
            None => output_extent.round() as i64,
        };
        if limit <= 0 || (output_extent - limit as f64).abs() > 1. {
            bail!("The monitor size changed while selecting the sharing region");
        }
        let position = |logical: f64| ((logical - output_start).floor() as i64).clamp(0, limit);
        let left = position(start);
        let right = position(start + extent);
        if right <= left {
            bail!("The selected region is empty");
        }
        Ok((left, right - left))
    };
    let (x, width) = axis("x", "width")?;
    let (y, height) = axis("y", "height")?;
    Ok([x, y, width, height])
}

fn copy_picked_color(directory: &Path, outputs: &Value, in_daemon: bool) -> Result<()> {
    let result = match fs::read(directory.join("result.json")) {
        Ok(result) => serde_json::from_slice::<Value>(&result)?,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(error.into()),
    };
    let output = rows(outputs)
        .iter()
        .find(|output| output["name"] == result["output"])
        .context("The selected display is unavailable")?;
    let path = url::Url::parse(s(output, "plain"))?
        .to_file_path()
        .map_err(|_| anyhow::anyhow!("Invalid display capture path"))?;
    let coordinate = |key| result[key].as_u64().and_then(|n| u32::try_from(n).ok());
    let (x, y) = coordinate("x")
        .zip(coordinate("y"))
        .context("The selected pixel is outside the display capture")?;
    let [r, g, b] = sample_bmp_pixel(&path, x, y)?;
    let hex = format!("#{r:02X}{g:02X}{b:02X}").into_bytes();
    if in_daemon {
        let mut options = CopyOptions::new();
        options.foreground(true);
        let prepared = options.prepare_copy(
            CopySource::Bytes(hex.into_boxed_slice()),
            MimeType::Specific("text/plain".into()),
        )?;
        std::thread::spawn(move || {
            let _ = prepared.serve();
        });
        Ok(())
    } else {
        status(
            command(&["wl-copy", "--type", "text/plain"]),
            Some(hex),
            Duration::from_secs(5),
        )
    }
}

fn session(args: &[String]) -> Result<(PathBuf, Value, Vec<String>)> {
    let mut args = args.to_vec();
    let dir = if args.first().is_some_and(|a| a == "--session") {
        let dir = PathBuf::from(arg(&args, 1)?);
        args.drain(..2);
        dir
    } else {
        std::env::var_os("DOTFILES_CAPTURE_SESSION")
            .map(PathBuf::from)
            .context("No capture session")?
    };
    let dir = dir.canonicalize()?;
    let data = read_json(&dir.join("session.json"))?;
    Ok((dir, data, args))
}

fn load_render_as_png(path: &Path) -> Result<Vec<u8>> {
    let raw = fs::read(path)?;
    if raw.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Ok(raw);
    }
    let img = image::load_from_memory(&raw)?.into_rgb8();
    let (w, h) = img.dimensions();
    encode_png_fast(img.as_raw(), w, h)
}

fn export(dir: &Path, data: &Value) -> Result<()> {
    let path = PathBuf::from(s(data, "render"));
    if path.parent() != Some(dir) || path.is_symlink() || !path.is_file() {
        bail!("The selected image could not be rendered");
    }
    let png = load_render_as_png(&path)?;
    save_screenshot(png)?;
    Ok(())
}

// --- Resident capture daemon (spawned by capture-daemon.qml) ---

struct ActiveSession {
    id: u64,
    _dir: tempfile::TempDir,
    dir_path: PathBuf,
    outputs: Vec<CapturedOutput>,
    waiter: Option<UnixStream>,
    share: bool,
}

struct Daemon {
    capturer: WaylandCapturer,
    monitors: Vec<MonitorSpec>,
    monitors_dirty: bool,
    prefs: Value,
    prefs_mtime: Option<SystemTime>,
    pictures_dir: PathBuf,
    next_session_id: u64,
    active_session: Option<ActiveSession>,
    color_busy: Arc<AtomicBool>,
    out: Arc<Mutex<std::io::Stdout>>,
}

impl Daemon {
    fn new() -> Result<Self> {
        let capturer = WaylandCapturer::connect(true)?;
        let monitors = hypr_json("j/monitors")
            .and_then(|v| parse_monitors(&v))
            .unwrap_or_default();
        let prefs_path = preferences_path();
        let prefs_mtime = fs::metadata(&prefs_path).and_then(|m| m.modified()).ok();
        let prefs = preferences();
        let pictures_dir = resolve_output_dir("image")?;
        Ok(Self {
            capturer,
            monitors,
            monitors_dirty: false,
            prefs,
            prefs_mtime,
            pictures_dir,
            next_session_id: 1,
            active_session: None,
            color_busy: Arc::new(AtomicBool::new(false)),
            out: Arc::new(Mutex::new(std::io::stdout())),
        })
    }

    fn emit_ui(&self, value: &Value) {
        if let Ok(mut out) = self.out.lock() {
            let _ = serde_json::to_writer(&mut *out, value);
            let _ = out.write_all(b"\n");
            let _ = out.flush();
        }
    }

    fn refresh_prefs(&mut self) {
        let path = preferences_path();
        let mtime = fs::metadata(&path).and_then(|m| m.modified()).ok();
        if mtime != self.prefs_mtime {
            self.prefs_mtime = mtime;
            self.prefs = preferences();
        }
    }

    fn ensure_monitors(&mut self) -> Result<&[MonitorSpec]> {
        if self.monitors.is_empty() || self.monitors_dirty {
            self.monitors = parse_monitors(&hypr_json("j/monitors")?)?;
            self.monitors_dirty = false;
        }
        Ok(&self.monitors)
    }

    fn handle_window_capture(
        &mut self,
        stable_id: &str,
        flash: Value,
        reply: Option<UnixStream>,
    ) {
        self.refresh_prefs();
        let cursor = self.prefs["cursor"] == true;
        let captured = match self.capturer.capture_window(stable_id, cursor) {
            Ok(c) => c,
            Err(err) => {
                eprintln!("Window capture failed: {err:#}");
                if let Some(mut s) = reply {
                    let _ = writeln!(s, "{}", json!({"ok": false, "error": format!("{err:#}")}));
                }
                return;
            }
        };
        // Pixels are frozen in RAM: trigger the perimeter flash immediately!
        self.emit_ui(&flash);

        let generation = CLIPBOARD_GENERATION.fetch_add(1, Ordering::AcqRel) + 1;
        let pictures_dir = self.pictures_dir.clone();
        std::thread::spawn(move || {
            let result = (|| -> Result<PathBuf> {
                let (fw, fh, rgb) = frame_window_raw(
                    &captured.raw,
                    captured.width,
                    captured.height,
                    captured.stride,
                    captured.format,
                    captured.y_invert,
                )?;
                let png = encode_png_fast(&rgb, fw, fh)?;
                save_screenshot_daemon(png, &pictures_dir, generation)
            })();
            if let Some(mut s) = reply {
                match result {
                    Ok(path) => {
                        let _ = writeln!(s, "{}", json!({"ok": true, "path": path}));
                    }
                    Err(err) => {
                        let _ =
                            writeln!(s, "{}", json!({"ok": false, "error": format!("{err:#}")}));
                    }
                }
            } else if let Err(err) = result {
                eprintln!("Window screenshot save failed: {err:#}");
            }
        });
    }

    fn handle_interactive_select(
        &mut self,
        mode: &str,
        only_output: Option<&str>,
        mut reply: Option<UnixStream>,
    ) {
        if mode == "record" && recording() {
            self.emit_ui(&json!({"event": "recordingStopped"}));
            std::thread::spawn(move || {
                let _ = run(&["systemctl", "--user", "stop", RECORD]);
            });
            if let Some(mut s) = reply {
                let _ = writeln!(s, "{}", json!({"ok": true}));
            }
            return;
        }
        if mode == "color" {
            if self.color_busy.swap(true, Ordering::AcqRel) {
                if let Some(mut s) = reply {
                    let _ = writeln!(s, "{}", json!({"ok": true}));
                }
                return;
            }
            let result = (|| -> Result<()> {
                let monitors = self.ensure_monitors()?.to_vec();
                let dir = tempfile::Builder::new()
                    .prefix("dotfiles-capture-")
                    .tempdir_in(runtime()?)?;
                let captured = self
                    .capturer
                    .capture_outputs(&monitors, dir.path(), false, None)?;
                let outputs = outputs_to_json(&captured);
                atomic_json(
                    &dir.path().join("session.json"),
                    &json!({"outputs": outputs}),
                )?;
                let busy = self.color_busy.clone();
                std::thread::spawn(move || {
                    let res = (|| -> Result<()> {
                        run_capture_ui(dir.path(), "color-picker.qml", None)?;
                        copy_picked_color(dir.path(), &outputs, true)
                    })();
                    busy.store(false, Ordering::Release);
                    if let Some(mut s) = reply {
                        match res {
                            Ok(()) => {
                                let _ = writeln!(s, "{}", json!({"ok": true}));
                            }
                            Err(err) => {
                                let _ = writeln!(
                                    s,
                                    "{}",
                                    json!({"ok": false, "error": format!("{err:#}")})
                                );
                            }
                        }
                    } else if let Err(err) = res {
                        eprintln!("Color picker failed: {err:#}");
                    }
                });
                Ok(())
            })();
            if let Err(err) = result {
                self.color_busy.store(false, Ordering::Release);
                eprintln!("Color capture failed: {err:#}");
            }
            return;
        }

        if self.active_session.is_some() {
            if let Some(mut s) = reply {
                let _ = writeln!(
                    s,
                    "{}",
                    json!({"ok": false, "error": "Another capture selector is open"})
                );
            }
            return;
        }

        let share = mode == "share";
        let result = (|| -> Result<()> {
            let all_monitors = self.ensure_monitors()?.to_vec();
            let mut monitors: Vec<MonitorSpec> = match only_output {
                Some(name) => all_monitors
                    .into_iter()
                    .filter(|m| m.name == name)
                    .collect(),
                None => all_monitors,
            };
            if monitors.is_empty() {
                bail!("No active displays are available");
            }
            if !share {
                apply_capture_layout(&mut monitors);
            }
            let dir = tempfile::Builder::new()
                .prefix("dotfiles-capture-")
                .tempdir_in(runtime()?)?;
            let dir_path = dir.path().to_path_buf();
            let cursor_pos = (!share).then(cursor_position).flatten();
            let captured = self
                .capturer
                .capture_outputs(&monitors, &dir_path, !share, cursor_pos)?;
            let outputs = outputs_to_json(&captured);
            self.refresh_prefs();
            let session_id = self.next_session_id;
            self.next_session_id += 1;

            let session_data = if share {
                json!({
                    "mode": "share",
                    "outputs": outputs,
                })
            } else {
                json!({
                    "mode": mode,
                    "outputs": outputs,
                    "render": dir_path.join("render.bmp"),
                    "selection": null,
                    "preferences": self.prefs,
                })
            };
            if mode == "record" {
                fs::write(
                    dir_path.join("session.json"),
                    serde_json::to_vec(&session_data)?,
                )?;
            }
            self.emit_ui(&json!({
                "event": "open",
                "sessionId": session_id,
                "directory": dir_path,
                "session": session_data,
            }));
            self.active_session = Some(ActiveSession {
                id: session_id,
                _dir: dir,
                dir_path,
                outputs: captured,
                waiter: reply.take(),
                share,
            });
            Ok(())
        })();

        if let Err(err) = result {
            eprintln!("Capture open failed: {err:#}");
            if let Some(mut s) = reply {
                let _ = writeln!(s, "{}", json!({"ok": false, "error": format!("{err:#}")}));
            }
        }
    }

    fn handle_hypr_event(&mut self, line: &str) {
        if let Some(payload) = line.strip_prefix("custom>>dotfiles-capture,") {
            let mut parts = payload.split(',');
            let mode = parts.next().unwrap_or("");
            match mode {
                "window" => {
                    let stable_id = parts.next().unwrap_or("");
                    if stable_id.is_empty() {
                        return;
                    }
                    let x = parts.next().and_then(|v| v.parse::<f64>().ok()).unwrap_or(0.);
                    let y = parts.next().and_then(|v| v.parse::<f64>().ok()).unwrap_or(0.);
                    let w = parts.next().and_then(|v| v.parse::<f64>().ok()).unwrap_or(0.);
                    let h = parts.next().and_then(|v| v.parse::<f64>().ok()).unwrap_or(0.);
                    let radius = parts.next().and_then(|v| v.parse::<i64>().ok()).unwrap_or(0);
                    let flash = json!({
                        "event": "flash",
                        "x": x,
                        "y": y,
                        "width": w,
                        "height": h,
                        "radius": radius,
                    });
                    self.handle_window_capture(stable_id, flash, None);
                }
                "region" | "record" | "color" => {
                    self.handle_interactive_select(mode, None, None);
                }
                _ => {}
            }
        } else if let Some(rest) = line
            .strip_prefix("focusedmonv2>>")
            .or_else(|| line.strip_prefix("focusedmon>>"))
        {
            if let Some(mon_name) = rest.split(',').next() {
                for m in &mut self.monitors {
                    m.focused = m.name == mon_name;
                }
            }
        } else if line.starts_with("monitoradded")
            || line.starts_with("monitorremoved")
            || line.starts_with("configreloaded")
        {
            self.monitors_dirty = true;
        }
    }

    fn handle_worker_client(&mut self, mut stream: UnixStream) {
        let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
        let mut reader = BufReader::new(stream.try_clone().unwrap());
        let mut line = String::new();
        if reader.read_line(&mut line).unwrap_or(0) == 0 {
            return;
        }
        let Ok(msg) = serde_json::from_str::<Value>(&line) else {
            let _ = writeln!(stream, "{}", json!({"ok": false, "error": "Invalid request"}));
            return;
        };
        let _ = stream.set_read_timeout(None);
        match s(&msg, "action") {
            "select" => match s(&msg, "mode") {
                "window" => match active_window_meta() {
                    Ok((id, flash)) => self.handle_window_capture(&id, flash, Some(stream)),
                    Err(err) => {
                        let _ = writeln!(
                            stream,
                            "{}",
                            json!({"ok": false, "error": format!("{err:#}")})
                        );
                    }
                },
                mode @ ("region" | "record" | "color") => {
                    self.handle_interactive_select(mode, None, Some(stream));
                }
                _ => {
                    let _ = writeln!(
                        stream,
                        "{}",
                        json!({"ok": false, "error": "Invalid capture mode"})
                    );
                }
            },
            "share" => {
                let output_name = s(&msg, "output").to_string();
                self.handle_interactive_select("share", Some(&output_name), Some(stream));
            }
            _ => {
                let _ = writeln!(
                    stream,
                    "{}",
                    json!({"ok": false, "error": "Unknown worker action"})
                );
            }
        }
    }

    fn handle_ui_command(&mut self, line: &str) {
        let Ok(msg) = serde_json::from_str::<Value>(line) else {
            return;
        };
        match s(&msg, "action") {
            "preferences" => {
                if msg["data"].is_object() {
                    self.prefs = msg["data"].clone();
                    let data = self.prefs.clone();
                    let path = preferences_path();
                    if atomic_json(&path, &data).is_ok() {
                        self.prefs_mtime = fs::metadata(&path).and_then(|m| m.modified()).ok();
                    }
                }
            }
            "exportRegion" => {
                let sid = msg["sessionId"].as_u64().unwrap_or(0);
                let include_cursor = msg["includeCursor"] == true;
                let sel = &msg["selection"];
                let rect = LogicalRect {
                    x: n(sel, "x"),
                    y: n(sel, "y"),
                    width: n(sel, "width"),
                    height: n(sel, "height"),
                };
                let Some(active) = &self.active_session else {
                    self.emit_ui(&json!({"event": "exportResult", "sessionId": sid, "ok": false, "error": "No active capture session"}));
                    return;
                };
                if active.id != sid {
                    return;
                }
                let outputs = active.outputs.clone();
                let pictures_dir = self.pictures_dir.clone();
                let generation = CLIPBOARD_GENERATION.fetch_add(1, Ordering::AcqRel) + 1;
                let out = self.out.clone();
                std::thread::spawn(move || {
                    let res = (|| -> Result<PathBuf> {
                        let (w, h, rgb) =
                            crop_region_from_outputs(&outputs, rect, include_cursor)?;
                        let png = encode_png_fast(&rgb, w, h)?;
                        save_screenshot_daemon(png, &pictures_dir, generation)
                    })();
                    let reply = match res {
                        Ok(path) => {
                            json!({"event": "exportResult", "sessionId": sid, "ok": true, "path": path})
                        }
                        Err(err) => {
                            json!({"event": "exportResult", "sessionId": sid, "ok": false, "error": format!("{err:#}")})
                        }
                    };
                    if let Ok(mut out) = out.lock() {
                        let _ = serde_json::to_writer(&mut *out, &reply);
                        let _ = out.write_all(b"\n");
                        let _ = out.flush();
                    }
                });
            }
            "exportRender" => {
                let sid = msg["sessionId"].as_u64().unwrap_or(0);
                let path = PathBuf::from(s(&msg, "path"));
                let valid = self
                    .active_session
                    .as_ref()
                    .is_some_and(|a| a.id == sid && path.parent() == Some(a.dir_path.as_path()));
                if !valid {
                    self.emit_ui(&json!({"event": "exportResult", "sessionId": sid, "ok": false, "error": "Invalid render path"}));
                    return;
                }
                let pictures_dir = self.pictures_dir.clone();
                let generation = CLIPBOARD_GENERATION.fetch_add(1, Ordering::AcqRel) + 1;
                let out = self.out.clone();
                std::thread::spawn(move || {
                    let res = (|| -> Result<PathBuf> {
                        let png = load_render_as_png(&path)?;
                        save_screenshot_daemon(png, &pictures_dir, generation)
                    })();
                    let reply = match res {
                        Ok(path) => {
                            json!({"event": "exportResult", "sessionId": sid, "ok": true, "path": path})
                        }
                        Err(err) => {
                            json!({"event": "exportResult", "sessionId": sid, "ok": false, "error": format!("{err:#}")})
                        }
                    };
                    if let Ok(mut out) = out.lock() {
                        let _ = serde_json::to_writer(&mut *out, &reply);
                        let _ = out.write_all(b"\n");
                        let _ = out.flush();
                    }
                });
            }
            "sessionDone" => {
                let sid = msg["sessionId"].as_u64().unwrap_or(0);
                if self.active_session.as_ref().is_some_and(|a| a.id == sid)
                    && let Some(mut active) = self.active_session.take()
                    && let Some(mut waiter) = active.waiter.take()
                {
                    let mut reply = json!({"ok": msg["error"].is_null()});
                    if active.share {
                        reply["selection"] = msg["selection"].clone();
                    }
                    if let Some(err) = msg["error"].as_str() {
                        reply["error"] = json!(err);
                    }
                    let _ = writeln!(waiter, "{reply}");
                }
            }
            _ => {}
        }
    }

    fn check_share_waiter_disconnected(&mut self) {
        let disconnected = self.active_session.as_ref().is_some_and(|a| {
            a.share
                && a.waiter.as_ref().is_some_and(|w| {
                    let mut pfd = libc::pollfd {
                        fd: w.as_raw_fd(),
                        events: libc::POLLIN,
                        revents: 0,
                    };
                    let rc = unsafe { libc::poll(&mut pfd, 1, 0) };
                    rc > 0 && (pfd.revents & (libc::POLLHUP | libc::POLLERR | libc::POLLIN)) != 0
                })
        });
        if disconnected && let Some(active) = &self.active_session {
            self.emit_ui(&json!({"event": "cancel", "sessionId": active.id}));
        }
    }
}

fn read_nonblocking_lines(fd: RawFd, buf: &mut Vec<u8>) -> (Vec<String>, bool) {
    let mut lines = Vec::new();
    let mut tmp = [0u8; 8192];
    let mut eof = false;
    loop {
        let n = unsafe { libc::read(fd, tmp.as_mut_ptr() as *mut libc::c_void, tmp.len()) };
        if n > 0 {
            buf.extend_from_slice(&tmp[..n as usize]);
        } else if n == 0 {
            eof = true;
            break;
        } else {
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::WouldBlock
                || err.kind() == std::io::ErrorKind::Interrupted
            {
                break;
            }
            eof = true;
            break;
        }
    }
    while let Some(pos) = buf.iter().position(|&b| b == b'\n') {
        let raw = buf.drain(..=pos).collect::<Vec<u8>>();
        let trimmed = raw
            .strip_suffix(b"\n")
            .unwrap_or(&raw)
            .strip_suffix(b"\r")
            .unwrap_or(raw.strip_suffix(b"\n").unwrap_or(&raw));
        if let Ok(line) = std::str::from_utf8(trimmed) {
            lines.push(line.to_string());
        }
    }
    (lines, eof)
}

fn set_nonblocking(fd: RawFd) -> Result<()> {
    let flags = unsafe { libc::fcntl(fd, libc::F_GETFL) };
    if flags < 0 {
        return Err(std::io::Error::last_os_error().into());
    }
    if unsafe { libc::fcntl(fd, libc::F_SETFL, flags | libc::O_NONBLOCK) } != 0 {
        return Err(std::io::Error::last_os_error().into());
    }
    Ok(())
}

fn run_daemon() -> Result<()> {
    let mut daemon = Daemon::new()?;
    let sock_path = runtime()?.join(WORKER_SOCKET);
    let _ = fs::remove_file(&sock_path);
    let listener = UnixListener::bind(&sock_path)?;
    fs::set_permissions(&sock_path, fs::Permissions::from_mode(0o600))?;
    listener.set_nonblocking(true)?;

    let stdin_fd = std::io::stdin().as_raw_fd();
    set_nonblocking(stdin_fd)?;

    let mut socket2: Option<UnixStream> = hypr_socket_path(".socket2.sock")
        .and_then(|p| Ok(UnixStream::connect(p)?))
        .ok();
    if let Some(ref s2) = socket2 {
        let _ = s2.set_nonblocking(true);
    }

    let mut stdin_buf = Vec::new();
    let mut s2_buf = Vec::new();
    let mut last_s2_retry = Instant::now();

    daemon.emit_ui(&json!({"event": "ready"}));

    loop {
        if socket2.is_none() && last_s2_retry.elapsed() >= Duration::from_secs(2) {
            last_s2_retry = Instant::now();
            if let Ok(s2) = hypr_socket_path(".socket2.sock").and_then(|p| Ok(UnixStream::connect(p)?)) {
                let _ = s2.set_nonblocking(true);
                socket2 = Some(s2);
                daemon.monitors_dirty = true;
            }
        }

        let wl_fd = daemon.capturer.poll_fd();
        let mut fds = vec![
            libc::pollfd {
                fd: stdin_fd,
                events: libc::POLLIN,
                revents: 0,
            },
            libc::pollfd {
                fd: wl_fd,
                events: libc::POLLIN,
                revents: 0,
            },
            libc::pollfd {
                fd: listener.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            },
        ];
        let s2_slot = if let Some(ref s2) = socket2 {
            fds.push(libc::pollfd {
                fd: s2.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            });
            Some(fds.len() - 1)
        } else {
            None
        };
        let waiter_slot = daemon
            .active_session
            .as_ref()
            .filter(|a| a.share)
            .and_then(|a| a.waiter.as_ref())
            .map(|w| {
                fds.push(libc::pollfd {
                    fd: w.as_raw_fd(),
                    events: libc::POLLIN,
                    revents: 0,
                });
                fds.len() - 1
            });

        let timeout = if socket2.is_none() { 1000 } else { -1 };
        let rc = unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as libc::nfds_t, timeout) };
        if rc < 0 {
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            return Err(err.into());
        }

        if (fds[0].revents & (libc::POLLIN | libc::POLLHUP | libc::POLLERR)) != 0 {
            let (lines, eof) = read_nonblocking_lines(stdin_fd, &mut stdin_buf);
            for line in lines {
                daemon.handle_ui_command(&line);
            }
            if eof {
                break;
            }
        }

        if (fds[1].revents & libc::POLLIN) != 0 {
            daemon.capturer.dispatch_nonblocking()?;
        }

        if (fds[2].revents & libc::POLLIN) != 0 {
            while let Ok((stream, _)) = listener.accept() {
                daemon.handle_worker_client(stream);
            }
        }

        if let Some(idx) = s2_slot
            && (fds[idx].revents & (libc::POLLIN | libc::POLLHUP | libc::POLLERR)) != 0
        {
            let s2_fd = socket2.as_ref().unwrap().as_raw_fd();
            let (lines, eof) = read_nonblocking_lines(s2_fd, &mut s2_buf);
            for line in lines {
                daemon.handle_hypr_event(&line);
            }
            if eof {
                socket2 = None;
                s2_buf.clear();
                last_s2_retry = Instant::now();
            }
        }

        if let Some(idx) = waiter_slot
            && fds[idx].revents != 0
        {
            daemon.check_share_waiter_disconnected();
        }
    }

    let _ = fs::remove_file(&sock_path);
    Ok(())
}

fn record(dir: &Path, data: &Value, args: &[String]) -> Result<()> {
    let name = arg(args, 1)?;
    let mut x = arg(args, 2)?.parse::<f64>()?;
    let mut y = arg(args, 3)?.parse::<f64>()?;
    let mut w = arg(args, 4)?.parse::<f64>()?;
    let mut h = arg(args, 5)?.parse::<f64>()?;
    let cursor = arg(args, 6)? == "yes";
    let options = RecordingOptions::parse(&args[7..])?;
    if name != "desktop" {
        let monitor = rows(&data["outputs"])
            .iter()
            .find(|o| s(o, "name") == name)
            .context("Monitor is no longer available")?;
        let cap = capture_box(monitor);
        let sx = n(cap, "width") / n(monitor, "width");
        let sy = n(cap, "height") / n(monitor, "height");
        w = w.min(n(monitor, "width") - x) * sx;
        h = h.min(n(monitor, "height") - y) * sy;
        x = n(cap, "x") + x * sx;
        y = n(cap, "y") + y * sy;
    }
    if w < 2. || h < 2. {
        bail!("Select a larger recording area");
    }
    let rect = json!({"x":x,"y":y,"width":w,"height":h});
    let parts = selected(&rect, &data["outputs"]);
    if parts.is_empty() {
        bail!("Recording area is outside the visible displays");
    }
    let target = output_path("video")?;
    let mut c = command(&["systemd-run", "--user", "--wait", "--collect", "--quiet"]);
    c.arg(format!("--unit={RECORD}")).args([
        "--property=PartOf=graphical-session.target",
        "--property=KillSignal=SIGINT",
        "--property=TimeoutStopSec=4200",
        "--property=KillMode=mixed",
        "--property=SuccessExitStatus=SIGINT",
        "--property=UMask=0077",
    ]);
    for key in [
        "WAYLAND_DISPLAY",
        "HYPRLAND_INSTANCE_SIGNATURE",
        "XDG_CURRENT_DESKTOP",
        "PULSE_SERVER",
        "PULSE_COOKIE",
        "PULSE_RUNTIME_PATH",
        "PIPEWIRE_REMOTE",
        "PIPEWIRE_RUNTIME_DIR",
    ] {
        if let Ok(value) = std::env::var(key) {
            c.arg(format!("--setenv={key}={value}"));
        }
    }
    if parts.len() == 1
        && ["x", "y", "width", "height"]
            .iter()
            .all(|k| (n(&parts[0].1, k) - n(&rect, k)).abs() < 1e-6)
    {
        let monitor = parts[0].0;
        let cap = capture_box(monitor);
        let rx = n(monitor, "width") / n(cap, "width");
        let ry = n(monitor, "height") / n(cap, "height");
        let lx = (n(monitor, "x") + (x - n(cap, "x")) * rx).round() as i64;
        let ly = (n(monitor, "y") + (y - n(cap, "y")) * ry).round() as i64;
        let lw = ((w * rx).round() as i64 / 2 * 2).max(0);
        let lh = ((h * ry).round() as i64 / 2 * 2).max(0);
        if lw < 2 || lh < 2 {
            bail!("Select a larger recording area");
        }
        let scale = monitor["scale"].as_f64().unwrap_or(1.);
        let phys_w = (lw as f64 * scale).round_ties_even() as u64;
        let phys_h = (lh as f64 * scale).round_ties_even() as u64;
        let encode_resolution = options.quality.capped_dimensions(phys_w, phys_h);
        c.args([
            "--",
            "/usr/bin/wl-screenrec",
            "--geometry",
            &format!("{lx},{ly} {lw}x{lh}"),
            "--filename",
        ])
        .arg(&target)
        .args(["--max-fps", &options.fps.to_string()]);
        options
            .quality
            .apply_wl_screenrec(&mut c, encode_resolution, false);
        if !cursor {
            c.arg("--no-cursor");
        }
        options.audio.resolve()?.apply(&mut c);
    } else {
        c.arg("--")
            .arg(std::env::current_exe()?)
            .args(["capture", "--session"])
            .arg(dir)
            .args([
                "record-worker",
                &rect.to_string(),
                if cursor { "yes" } else { "no" },
            ])
            .arg(&target)
            .args(options.flags());
    }
    if !c.status()?.success() {
        bail!("Recorder failed; inspect its user-service journal");
    }
    if target.metadata()?.len() == 0 {
        bail!("Recorder produced no video");
    }
    println!("{}", target.display());
    Ok(())
}

fn record_worker(
    data: &Value,
    rect: &Value,
    cursor: bool,
    target: &Path,
    options: RecordingOptions,
) -> Result<()> {
    use wait_timeout::ChildExt;
    let parts = selected(rect, &data["outputs"]);
    if parts.is_empty() {
        bail!("Recording area is outside the visible displays");
    }
    let input = options.audio.resolve()?;
    let dir = tempfile::Builder::new()
        .prefix("capture-parts-")
        .tempdir_in(target.parent().context("Missing output directory")?)?
        .keep();
    let stop = Arc::new(AtomicBool::new(false));
    let mut handlers = vec![];
    for signal in [libc::SIGINT, libc::SIGTERM] {
        handlers.push(signal_hook::flag::register(signal, stop.clone())?);
    }
    let mut children = vec![];
    let mut clips = vec![];
    let started = Instant::now();
    let outcome = (|| -> Result<()> {
        for (i, (monitor, _)) in parts.into_iter().enumerate() {
            if stop.load(Ordering::Relaxed) {
                break;
            }
            let path = dir.join(format!("output-{i}.mkv"));
            let mut c = command(&[
                "/usr/bin/wl-screenrec",
                "--output",
                s(monitor, "name"),
                "--filename",
            ]);
            c.arg(&path).args(["--max-fps", &options.fps.to_string()]);
            options.quality.apply_wl_screenrec(&mut c, None, true);
            if !cursor {
                c.arg("--no-cursor");
            }
            if i == 0 {
                input.apply(&mut c);
            }
            let offset = started.elapsed().as_secs_f64();
            children.push(c.spawn()?);
            clips.push((path, monitor.clone(), offset));
        }
        while !stop.load(Ordering::Relaxed) {
            for c in &mut children {
                if c.try_wait()?.is_some() {
                    bail!("A display recorder stopped unexpectedly");
                }
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        Ok(())
    })();
    for c in &mut children {
        if c.try_wait().ok().flatten().is_none() {
            unsafe {
                libc::kill(c.id() as i32, libc::SIGINT);
            }
        }
    }
    for c in &mut children {
        if c.wait_timeout(Duration::from_secs(15))
            .ok()
            .flatten()
            .is_none()
        {
            let _ = c.kill();
        }
        let _ = c.wait();
    }
    for h in handlers {
        signal_hook::low_level::unregister(h);
    }
    let outcome = outcome.and_then(|_| {
        if clips.is_empty()
            || clips
                .iter()
                .any(|(p, _, _)| p.metadata().map_or(true, |m| m.len() == 0))
        {
            bail!("A display recorder produced no video");
        }
        compose(
            &clips,
            rect,
            target,
            options.audio.enabled(),
            options.fps,
            options.quality,
        )
    });
    if outcome.is_ok() {
        fs::remove_dir_all(&dir)?;
    } else {
        eprintln!(
            "Uncombined display recordings retained in {}",
            dir.display()
        );
    }
    outcome
}

pub fn main(args: &[String]) -> Result<()> {
    if args.first().is_some_and(|s| s == "daemon") {
        return run_daemon();
    }
    if args.first().is_some_and(|s| s == "audio-input") {
        return emit(&AudioOptions::parse(&args[1..])?.resolve()?.description());
    }
    if args.first().is_some_and(|s| s == "select") {
        return select(arg(args, 1)?);
    }
    if args.first().is_some_and(|s| s == "preferences") {
        let data: Value = serde_json::from_str(arg(args, 1)?)?;
        if !data.is_object() {
            bail!("Expected capture preferences object");
        }
        return atomic_json(&preferences_path(), &data);
    }
    if args.first().is_some_and(|s| s == "stop") {
        run(&["systemctl", "--user", "stop", RECORD])?;
        return Ok(());
    }
    let (dir, data, args) = session(args)?;
    match arg(&args, 0)? {
        "info" => emit(&data),
        "export" => export(&dir, &data),
        "record" => record(&dir, &data, &args),
        "record-worker" => record_worker(
            &data,
            &serde_json::from_str(arg(&args, 1)?)?,
            arg(&args, 2)? == "yes",
            Path::new(arg(&args, 3)?),
            RecordingOptions::parse(&args[4..])?,
        ),
        x => bail!("Unknown capture action: {x}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn strings(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| (*s).into()).collect()
    }

    #[test]
    fn recording_options_default_to_medium_quality() {
        let parsed = RecordingOptions::parse(&[]).unwrap();
        assert_eq!(parsed.fps, 60);
        assert_eq!(parsed.quality, RecordingQuality::Medium);
        assert_eq!(
            parsed.flags(),
            strings(&["--fps", "60", "--quality", "medium"])
        );
    }

    fn command_args(command: &Command) -> Vec<String> {
        command
            .get_args()
            .map(|a| a.to_string_lossy().into_owned())
            .collect()
    }

    #[test]
    fn recording_options_parse_and_round_trip_quality_presets() {
        for (name, quality, qp, crf) in [
            ("minimal", RecordingQuality::Minimal, Some(32), Some(30)),
            ("medium", RecordingQuality::Medium, Some(22), Some(20)),
            ("lossless", RecordingQuality::Lossless, None, None),
        ] {
            let args = strings(&["--fps", "144", "--quality", name, "--speakers", "--mic"]);
            let parsed = RecordingOptions::parse(&args).unwrap();
            assert_eq!(parsed.fps, 144);
            assert_eq!(parsed.quality, quality);
            assert_eq!(parsed.quality.vaapi_qp(), qp);
            assert_eq!(parsed.quality.software_crf(), crf);
            assert_eq!(RecordingOptions::parse(&parsed.flags()).unwrap(), parsed);
        }
    }

    #[test]
    fn minimal_caps_resolution_to_1080p_without_upscaling() {
        assert_eq!(
            RecordingQuality::Minimal.capped_dimensions(2560, 1440),
            Some((1920, 1080))
        );
        assert_eq!(
            RecordingQuality::Minimal.capped_dimensions(3840, 2160),
            Some((1920, 1080))
        );
        assert_eq!(
            RecordingQuality::Minimal.capped_dimensions(3440, 1440),
            Some((1920, 804))
        );
        assert_eq!(
            RecordingQuality::Minimal.capped_dimensions(1440, 2560),
            Some((1080, 1920))
        );
        assert_eq!(
            RecordingQuality::Minimal.capped_dimensions(1920, 1080),
            None
        );
        assert_eq!(RecordingQuality::Minimal.capped_dimensions(604, 528), None);
        assert_eq!(RecordingQuality::Medium.capped_dimensions(2560, 1440), None);
        assert_eq!(
            RecordingQuality::Lossless.capped_dimensions(2560, 1440),
            None
        );
    }

    #[test]
    fn wl_screenrec_args_match_each_quality_tier() {
        let mut minimal = Command::new("/usr/bin/wl-screenrec");
        RecordingQuality::Minimal.apply_wl_screenrec(&mut minimal, Some((1920, 1080)), false);
        assert_eq!(
            command_args(&minimal),
            strings(&[
                "--encode-resolution",
                "1920x1080",
                "--ffmpeg-encoder-options",
                "rc_mode=CQP,qp=32",
            ])
        );

        let mut minimal_intermediate = Command::new("/usr/bin/wl-screenrec");
        RecordingQuality::Minimal.apply_wl_screenrec(&mut minimal_intermediate, None, true);
        assert_eq!(
            command_args(&minimal_intermediate),
            strings(&["--ffmpeg-encoder-options", "rc_mode=CQP,qp=18"])
        );

        let mut medium = Command::new("/usr/bin/wl-screenrec");
        RecordingQuality::Medium.apply_wl_screenrec(&mut medium, None, false);
        assert_eq!(
            command_args(&medium),
            strings(&["--ffmpeg-encoder-options", "rc_mode=CQP,qp=22"])
        );

        let mut lossless = Command::new("/usr/bin/wl-screenrec");
        RecordingQuality::Lossless.apply_wl_screenrec(&mut lossless, None, false);
        assert_eq!(
            command_args(&lossless),
            strings(&[
                "--no-hw",
                "--ffmpeg-encoder",
                "libx264rgb",
                "--encode-pixfmt",
                "bgr0",
                "--ffmpeg-encoder-options",
                "preset=ultrafast,qp=0",
            ])
        );
    }

    #[test]
    fn recording_options_reject_missing_or_unknown_quality() {
        assert!(RecordingOptions::parse(&strings(&["--quality"])).is_err());
        assert!(RecordingOptions::parse(&strings(&["--quality", "ultra"])).is_err());
    }
}
