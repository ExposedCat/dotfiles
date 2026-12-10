use crate::util::emit;
use anyhow::{Context, Result};
use libloading::{Library, Symbol};
use serde_json::{Value, json};
use std::{
    collections::{BTreeSet, HashMap, HashSet},
    env,
    ffi::{CString, c_char, c_int, c_long, c_uchar, c_uint, c_ulong, c_void},
    fs,
    io::{BufRead, BufReader, Read, Write},
    os::fd::AsRawFd,
    os::unix::net::UnixStream,
    path::PathBuf,
    ptr,
    time::{Duration, Instant},
};

const FREEZE_AFTER: Duration = Duration::from_millis(450);
const MAX_REFOCUS_HOLD: Duration = Duration::from_secs(5);
const SAMPLE_INTERVAL_MS: i32 = 120;

#[derive(Clone, Debug)]
struct VisibleGame {
    address: String,
    pid: u32,
    monitor: String,
    focused: bool,
    xwayland: bool,
}

#[derive(Clone, Debug)]
struct GameState {
    pid: u32,
    monitor: String,
    focused: bool,
    xwayland: bool,
    ever_rendered: bool,
    last_frame_at: Instant,
    unfocused_since: Option<Instant>,
    refocused_at: Option<Instant>,
    frozen: bool,
    last_drm_ns: Option<u64>,
    x11_window: Option<c_ulong>,
    xdamage: Option<c_ulong>,
}

impl GameState {
    fn new(game: &VisibleGame, now: Instant, initial_drm_ns: Option<u64>) -> Self {
        let ever_rendered = initial_drm_ns.is_some_and(|ns| ns > 0);
        Self {
            pid: game.pid,
            monitor: game.monitor.clone(),
            focused: game.focused,
            xwayland: game.xwayland,
            ever_rendered,
            last_frame_at: now,
            unfocused_since: (!game.focused).then_some(now),
            refocused_at: None,
            frozen: false,
            last_drm_ns: initial_drm_ns,
            x11_window: None,
            xdamage: None,
        }
    }

    fn update_focus(&mut self, focused: bool, monitor: String, now: Instant) {
        self.monitor = monitor;
        if focused == self.focused {
            return;
        }
        self.focused = focused;
        if focused {
            self.unfocused_since = None;
            if self.frozen {
                self.refocused_at = Some(now);
            }
        } else {
            self.refocused_at = None;
            self.unfocused_since = Some(now);
        }
    }

    fn record_frame(&mut self, now: Instant) {
        self.ever_rendered = true;
        self.last_frame_at = now;
        if self.frozen {
            if self.focused {
                if self.refocused_at.is_none_or(|t| now > t) {
                    self.frozen = false;
                    self.refocused_at = None;
                }
            } else {
                self.frozen = false;
            }
        }
    }

    fn evaluate(&mut self, now: Instant) {
        if self.focused {
            if self.frozen
                && self
                    .refocused_at
                    .is_some_and(|t| now.saturating_duration_since(t) >= MAX_REFOCUS_HOLD)
            {
                self.frozen = false;
                self.refocused_at = None;
            }
            return;
        }
        let unfocused_for = self
            .unfocused_since
            .map(|t| now.saturating_duration_since(t))
            .unwrap_or_default();
        let stalled_for = now.saturating_duration_since(self.last_frame_at);
        if self.ever_rendered && unfocused_for >= FREEZE_AFTER && stalled_for >= FREEZE_AFTER {
            self.frozen = true;
        }
    }
}

#[derive(Default)]
struct Tracker {
    games: HashMap<String, GameState>,
}

impl Tracker {
    fn sync(
        &mut self,
        visible: &[VisibleGame],
        now: Instant,
        mut read_drm: impl FnMut(u32) -> Option<u64>,
        mut on_remove: impl FnMut(&mut GameState),
    ) {
        let keep: HashSet<&str> = visible.iter().map(|g| g.address.as_str()).collect();
        let removed: Vec<String> = self
            .games
            .keys()
            .filter(|addr| !keep.contains(addr.as_str()))
            .cloned()
            .collect();
        for addr in removed {
            if let Some(mut state) = self.games.remove(&addr) {
                on_remove(&mut state);
            }
        }
        for game in visible {
            if let Some(state) = self.games.get_mut(&game.address) {
                state.update_focus(game.focused, game.monitor.clone(), now);
            } else {
                let drm = read_drm(game.pid);
                self.games
                    .insert(game.address.clone(), GameState::new(game, now, drm));
            }
        }
    }

    fn frozen_outputs(&self) -> Vec<String> {
        let mut outputs = BTreeSet::new();
        for state in self.games.values() {
            if state.frozen && !state.monitor.is_empty() {
                outputs.insert(state.monitor.clone());
            }
        }
        outputs.into_iter().collect()
    }
}

fn hypr_socket_path(name: &str) -> Result<PathBuf> {
    let runtime = env::var_os("XDG_RUNTIME_DIR").context("XDG_RUNTIME_DIR is not set")?;
    let sig = env::var_os("HYPRLAND_INSTANCE_SIGNATURE")
        .context("HYPRLAND_INSTANCE_SIGNATURE is not set")?;
    Ok(PathBuf::from(runtime).join("hypr").join(sig).join(name))
}

fn hypr_query_json(cmd: &str) -> Result<Value> {
    let mut stream = UnixStream::connect(hypr_socket_path(".socket.sock")?)?;
    stream.set_read_timeout(Some(Duration::from_secs(2)))?;
    stream.write_all(cmd.as_bytes())?;
    let mut buf = String::new();
    stream.read_to_string(&mut buf)?;
    Ok(serde_json::from_str(&buf)?)
}

fn query_visible_games() -> Result<Vec<VisibleGame>> {
    let monitors = hypr_query_json("j/monitors")?;
    let clients = hypr_query_json("j/clients")?;
    let mut active_ws_by_mon: HashMap<i64, (String, i64)> = HashMap::new();
    if let Some(arr) = monitors.as_array() {
        for m in arr {
            if let (Some(id), Some(name), Some(ws)) = (
                m["id"].as_i64(),
                m["name"].as_str(),
                m["activeWorkspace"]["id"].as_i64(),
            ) {
                active_ws_by_mon.insert(id, (name.to_owned(), ws));
            }
        }
    }
    let mut out = Vec::new();
    if let Some(arr) = clients.as_array() {
        for c in arr {
            let mapped = c["mapped"].as_bool().unwrap_or(false);
            let hidden = c["hidden"].as_bool().unwrap_or(false);
            let fullscreen = c["fullscreen"].as_i64().unwrap_or(0);
            if !mapped || hidden || fullscreen == 0 {
                continue;
            }
            let is_game = c["tags"].as_array().is_some_and(|tags| {
                tags.iter()
                    .filter_map(Value::as_str)
                    .any(|t| t == "game" || t == "game*")
            });
            if !is_game {
                continue;
            }
            let Some(mon_id) = c["monitor"].as_i64() else {
                continue;
            };
            let Some(ws_id) = c["workspace"]["id"].as_i64() else {
                continue;
            };
            let Some((mon_name, active_ws)) = active_ws_by_mon.get(&mon_id) else {
                continue;
            };
            if ws_id != *active_ws {
                continue;
            }
            let Some(address) = c["address"].as_str() else {
                continue;
            };
            let pid = c["pid"].as_u64().unwrap_or(0) as u32;
            if pid == 0 {
                continue;
            }
            let focused = c["focusHistoryID"].as_i64() == Some(0);
            let xwayland = c["xwayland"].as_bool().unwrap_or(false);
            out.push(VisibleGame {
                address: address.to_owned(),
                pid,
                monitor: mon_name.clone(),
                focused,
                xwayland,
            });
        }
    }
    Ok(out)
}

fn read_drm_gfx_ns(pid: u32) -> Option<u64> {
    let dir = fs::read_dir(format!("/proc/{pid}/fdinfo")).ok()?;
    let mut seen_clients: HashSet<String> = HashSet::new();
    let mut total: u64 = 0;
    let mut found = false;
    for entry in dir.flatten() {
        let Ok(text) = fs::read_to_string(entry.path()) else {
            continue;
        };
        if !text.contains("drm-engine-gfx:") {
            continue;
        }
        let mut client_id: Option<&str> = None;
        let mut gfx_ns: Option<u64> = None;
        for line in text.lines() {
            if let Some(rest) = line.strip_prefix("drm-client-id:") {
                client_id = Some(rest.trim());
            } else if let Some(rest) = line.strip_prefix("drm-engine-gfx:") {
                let num = rest.trim().strip_suffix("ns").unwrap_or(rest).trim();
                gfx_ns = num.parse::<u64>().ok();
            }
        }
        if let Some(ns) = gfx_ns {
            let unique = client_id
                .map(|id| seen_clients.insert(id.to_owned()))
                .unwrap_or(true);
            if unique {
                total = total.saturating_add(ns);
                found = true;
            }
        }
    }
    found.then_some(total)
}

#[repr(C)]
struct XDamageNotifyEvent {
    event_type: c_int,
    serial: c_ulong,
    send_event: c_int,
    display: *mut c_void,
    drawable: c_ulong,
    damage: c_ulong,
    level: c_int,
    more: c_int,
    timestamp: c_ulong,
    area: [c_int; 4],
    geometry: [c_int; 4],
}

#[repr(C)]
union XEventRaw {
    event_type: c_int,
    pad: [c_long; 24],
}

unsafe extern "C" fn ignore_x11_error(_dpy: *mut c_void, _err: *mut c_void) -> c_int {
    0
}

struct XDamageMonitor {
    _x11: Library,
    _xdamage: Library,
    display: *mut c_void,
    fd: c_int,
    damage_event_base: c_int,
    atom_client_list: c_ulong,
    atom_wm_pid: c_ulong,
    x_default_root: unsafe extern "C" fn(*mut c_void) -> c_ulong,
    x_get_window_property: unsafe extern "C" fn(
        *mut c_void,
        c_ulong,
        c_ulong,
        c_long,
        c_long,
        c_int,
        c_ulong,
        *mut c_ulong,
        *mut c_int,
        *mut c_ulong,
        *mut c_ulong,
        *mut *mut c_uchar,
    ) -> c_int,
    x_free: unsafe extern "C" fn(*mut c_void) -> c_int,
    x_pending: unsafe extern "C" fn(*mut c_void) -> c_int,
    x_next_event: unsafe extern "C" fn(*mut c_void, *mut XEventRaw) -> c_int,
    x_flush: unsafe extern "C" fn(*mut c_void) -> c_int,
    x_close_display: unsafe extern "C" fn(*mut c_void) -> c_int,
    xdamage_create: unsafe extern "C" fn(*mut c_void, c_ulong, c_int) -> c_ulong,
    xdamage_destroy: unsafe extern "C" fn(*mut c_void, c_ulong),
    xdamage_subtract: unsafe extern "C" fn(*mut c_void, c_ulong, c_ulong, c_ulong),
}

impl XDamageMonitor {
    fn open() -> Option<Self> {
        let display_name = env::var("DISPLAY").ok()?;
        if display_name.is_empty() {
            return None;
        }
        unsafe {
            let x11 = Library::new("libX11.so.6").ok()?;
            let xdamage = Library::new("libXdamage.so.1").ok()?;

            let x_open: Symbol<unsafe extern "C" fn(*const c_char) -> *mut c_void> =
                x11.get(b"XOpenDisplay\0").ok()?;
            let x_set_err: Symbol<
                unsafe extern "C" fn(unsafe extern "C" fn(*mut c_void, *mut c_void) -> c_int) -> *mut c_void,
            > = x11.get(b"XSetErrorHandler\0").ok()?;
            let x_connection_number: Symbol<unsafe extern "C" fn(*mut c_void) -> c_int> =
                x11.get(b"XConnectionNumber\0").ok()?;
            let x_intern_atom: Symbol<
                unsafe extern "C" fn(*mut c_void, *const c_char, c_int) -> c_ulong,
            > = x11.get(b"XInternAtom\0").ok()?;
            let x_default_root = *x11.get::<unsafe extern "C" fn(*mut c_void) -> c_ulong>(b"XDefaultRootWindow\0").ok()?;
            let x_get_window_property = *x11
                .get::<unsafe extern "C" fn(
                    *mut c_void,
                    c_ulong,
                    c_ulong,
                    c_long,
                    c_long,
                    c_int,
                    c_ulong,
                    *mut c_ulong,
                    *mut c_int,
                    *mut c_ulong,
                    *mut c_ulong,
                    *mut *mut c_uchar,
                ) -> c_int>(b"XGetWindowProperty\0")
                .ok()?;
            let x_free = *x11.get::<unsafe extern "C" fn(*mut c_void) -> c_int>(b"XFree\0").ok()?;
            let x_pending = *x11.get::<unsafe extern "C" fn(*mut c_void) -> c_int>(b"XPending\0").ok()?;
            let x_next_event = *x11
                .get::<unsafe extern "C" fn(*mut c_void, *mut XEventRaw) -> c_int>(b"XNextEvent\0")
                .ok()?;
            let x_flush = *x11.get::<unsafe extern "C" fn(*mut c_void) -> c_int>(b"XFlush\0").ok()?;
            let x_close_display = *x11
                .get::<unsafe extern "C" fn(*mut c_void) -> c_int>(b"XCloseDisplay\0")
                .ok()?;

            let xdamage_query: Symbol<
                unsafe extern "C" fn(*mut c_void, *mut c_int, *mut c_int) -> c_int,
            > = xdamage.get(b"XDamageQueryExtension\0").ok()?;
            let xdamage_create = *xdamage
                .get::<unsafe extern "C" fn(*mut c_void, c_ulong, c_int) -> c_ulong>(b"XDamageCreate\0")
                .ok()?;
            let xdamage_destroy = *xdamage
                .get::<unsafe extern "C" fn(*mut c_void, c_ulong)>(b"XDamageDestroy\0")
                .ok()?;
            let xdamage_subtract = *xdamage
                .get::<unsafe extern "C" fn(*mut c_void, c_ulong, c_ulong, c_ulong)>(b"XDamageSubtract\0")
                .ok()?;

            x_set_err(ignore_x11_error);
            let cname = CString::new(display_name).ok()?;
            let display = x_open(cname.as_ptr());
            if display.is_null() {
                return None;
            }
            let mut ev_base = 0;
            let mut err_base = 0;
            if xdamage_query(display, &mut ev_base, &mut err_base) == 0 {
                x_close_display(display);
                return None;
            }
            let fd = x_connection_number(display);
            let atom_client_list =
                x_intern_atom(display, b"_NET_CLIENT_LIST\0".as_ptr() as *const c_char, 0);
            let atom_wm_pid =
                x_intern_atom(display, b"_NET_WM_PID\0".as_ptr() as *const c_char, 0);

            Some(Self {
                _x11: x11,
                _xdamage: xdamage,
                display,
                fd,
                damage_event_base: ev_base,
                atom_client_list,
                atom_wm_pid,
                x_default_root,
                x_get_window_property,
                x_free,
                x_pending,
                x_next_event,
                x_flush,
                x_close_display,
                xdamage_create,
                xdamage_destroy,
                xdamage_subtract,
            })
        }
    }

    fn find_window_by_pid(&self, pid: u32) -> Option<c_ulong> {
        unsafe {
            let root = (self.x_default_root)(self.display);
            let mut actual_type: c_ulong = 0;
            let mut actual_format: c_int = 0;
            let mut nitems: c_ulong = 0;
            let mut bytes_after: c_ulong = 0;
            let mut prop: *mut c_uchar = ptr::null_mut();
            let status = (self.x_get_window_property)(
                self.display,
                root,
                self.atom_client_list,
                0,
                4096,
                0,
                0,
                &mut actual_type,
                &mut actual_format,
                &mut nitems,
                &mut bytes_after,
                &mut prop,
            );
            if status != 0 || prop.is_null() || actual_format != 32 {
                if !prop.is_null() {
                    (self.x_free)(prop as *mut c_void);
                }
                return None;
            }
            let wins = std::slice::from_raw_parts(prop as *const c_ulong, nitems as usize);
            let mut matched = None;
            for &win in wins {
                let mut p_type: c_ulong = 0;
                let mut p_fmt: c_int = 0;
                let mut p_items: c_ulong = 0;
                let mut p_after: c_ulong = 0;
                let mut p_data: *mut c_uchar = ptr::null_mut();
                let st = (self.x_get_window_property)(
                    self.display,
                    win,
                    self.atom_wm_pid,
                    0,
                    1,
                    0,
                    0,
                    &mut p_type,
                    &mut p_fmt,
                    &mut p_items,
                    &mut p_after,
                    &mut p_data,
                );
                if st == 0 && !p_data.is_null() && p_fmt == 32 && p_items >= 1 {
                    let wpid = *(p_data as *const c_ulong) as c_uint;
                    if wpid == pid {
                        matched = Some(win);
                    }
                }
                if !p_data.is_null() {
                    (self.x_free)(p_data as *mut c_void);
                }
                if matched.is_some() {
                    break;
                }
            }
            (self.x_free)(prop as *mut c_void);
            matched
        }
    }

    fn attach(&self, win: c_ulong) -> Option<c_ulong> {
        unsafe {
            // XDamageReportNonEmpty = 3
            let dmg = (self.xdamage_create)(self.display, win, 3);
            (self.x_flush)(self.display);
            (dmg != 0).then_some(dmg)
        }
    }

    fn detach(&self, dmg: c_ulong) {
        unsafe {
            (self.xdamage_destroy)(self.display, dmg);
            (self.x_flush)(self.display);
        }
    }

    fn drain_damaged_windows(&self) -> HashSet<c_ulong> {
        let mut damaged = HashSet::new();
        unsafe {
            while (self.x_pending)(self.display) > 0 {
                let mut ev = XEventRaw { pad: [0; 24] };
                (self.x_next_event)(self.display, &mut ev);
                if ev.event_type == self.damage_event_base {
                    let dev = &*(&ev as *const XEventRaw as *const XDamageNotifyEvent);
                    damaged.insert(dev.drawable);
                    (self.xdamage_subtract)(self.display, dev.damage, 0, 0);
                }
            }
            if !damaged.is_empty() {
                (self.x_flush)(self.display);
            }
        }
        damaged
    }
}

impl Drop for XDamageMonitor {
    fn drop(&mut self) {
        unsafe {
            (self.x_close_display)(self.display);
        }
    }
}

pub fn watch() -> Result<()> {
    let stream = UnixStream::connect(hypr_socket_path(".socket2.sock")?)?;
    stream.set_nonblocking(true)?;
    let sock_fd = stream.as_raw_fd();
    let mut reader = BufReader::new(stream);
    let x11 = XDamageMonitor::open();
    let mut tracker = Tracker::default();

    let refresh = |tracker: &mut Tracker, now: Instant| {
        if let Ok(visible) = query_visible_games() {
            tracker.sync(&visible, now, read_drm_gfx_ns, |removed| {
                if let (Some(x), Some(dmg)) = (&x11, removed.xdamage.take()) {
                    x.detach(dmg);
                }
            });
            if let Some(x) = &x11 {
                for state in tracker.games.values_mut() {
                    if state.xwayland && state.xdamage.is_none() {
                        if let Some(win) = x.find_window_by_pid(state.pid) {
                            state.x11_window = Some(win);
                            state.xdamage = x.attach(win);
                        }
                    }
                }
            }
        }
    };

    refresh(&mut tracker, Instant::now());
    let initial = tracker.frozen_outputs();
    emit(&json!({ "outputs": initial }))?;
    let mut last_emitted = Some(initial);

    let mut line = String::new();
    loop {
        let mut fds = [
            libc::pollfd {
                fd: sock_fd,
                events: libc::POLLIN,
                revents: 0,
            },
            libc::pollfd {
                fd: x11.as_ref().map(|x| x.fd).unwrap_or(-1),
                events: libc::POLLIN,
                revents: 0,
            },
        ];
        let timeout_ms = if tracker.games.is_empty() {
            -1
        } else {
            SAMPLE_INTERVAL_MS
        };
        let nfds: libc::nfds_t = if x11.is_some() { 2 } else { 1 };
        let rc = unsafe { libc::poll(fds.as_mut_ptr(), nfds, timeout_ms) };
        if rc < 0 {
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            return Err(err.into());
        }

        let now = Instant::now();
        let mut needs_refresh = false;
        if (fds[0].revents & (libc::POLLHUP | libc::POLLERR)) != 0 {
            break;
        }
        if (fds[0].revents & libc::POLLIN) != 0 {
            loop {
                line.clear();
                match reader.read_line(&mut line) {
                    Ok(0) => return Ok(()),
                    Ok(_) => {
                        let ev = line.split(">>").next().unwrap_or("");
                        if matches!(
                            ev,
                            "activewindow"
                                | "activewindowv2"
                                | "focusedmon"
                                | "focusedmonv2"
                                | "workspace"
                                | "workspacev2"
                                | "openwindow"
                                | "closewindow"
                                | "movewindow"
                                | "movewindowv2"
                                | "fullscreen"
                                | "monitoradded"
                                | "monitorremoved"
                        ) {
                            needs_refresh = true;
                        }
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                    Err(e) => return Err(e.into()),
                }
            }
        }
        if needs_refresh {
            refresh(&mut tracker, now);
        }

        let damaged = x11
            .as_ref()
            .map(|x| x.drain_damaged_windows())
            .unwrap_or_default();

        for state in tracker.games.values_mut() {
            if let Some(win) = state.x11_window
                && state.xdamage.is_some()
            {
                if damaged.contains(&win) {
                    state.record_frame(now);
                }
            } else if let Some(ns) = read_drm_gfx_ns(state.pid) {
                if state.last_drm_ns.is_some_and(|prev| ns > prev) {
                    state.record_frame(now);
                }
                state.last_drm_ns = Some(ns);
            }
            state.evaluate(now);
        }

        let outputs = tracker.frozen_outputs();
        if last_emitted.as_ref() != Some(&outputs) {
            emit(&json!({ "outputs": outputs }))?;
            last_emitted = Some(outputs);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_game(focused: bool) -> VisibleGame {
        VisibleGame {
            address: "0x1".into(),
            pid: 42,
            monitor: "DP-3".into(),
            focused,
            xwayland: true,
        }
    }

    #[test]
    fn live_borderless_game_never_blurs_when_unfocused() {
        let t0 = Instant::now();
        let mut tracker = Tracker::default();
        tracker.sync(&[sample_game(true)], t0, |_| Some(100), |_| {});
        tracker.sync(&[sample_game(false)], t0 + Duration::from_millis(50), |_| Some(200), |_| {});

        for step in 1..=10 {
            let now = t0 + Duration::from_millis(50 + step * 100);
            let s = tracker.games.get_mut("0x1").unwrap();
            s.record_frame(now);
            s.evaluate(now);
            assert!(tracker.frozen_outputs().is_empty());
        }
    }

    #[test]
    fn stalled_exclusive_fullscreen_blurs_and_clears_on_first_frame_after_refocus() {
        let t0 = Instant::now();
        let mut tracker = Tracker::default();
        tracker.sync(&[sample_game(true)], t0, |_| Some(100), |_| {});
        tracker.games.get_mut("0x1").unwrap().record_frame(t0);

        let t_unfocus = t0 + Duration::from_millis(100);
        tracker.sync(&[sample_game(false)], t_unfocus, |_| Some(100), |_| {});
        tracker
            .games
            .get_mut("0x1")
            .unwrap()
            .evaluate(t_unfocus + Duration::from_millis(300));
        assert!(tracker.frozen_outputs().is_empty());

        let t_frozen = t_unfocus + Duration::from_millis(500);
        tracker.games.get_mut("0x1").unwrap().evaluate(t_frozen);
        assert_eq!(tracker.frozen_outputs(), vec!["DP-3".to_owned()]);

        // Refocus while D3D11 swapchain is still resetting: stays blurred until a live frame arrives
        let t_refocus = t_frozen + Duration::from_millis(1000);
        tracker.sync(&[sample_game(true)], t_refocus, |_| Some(100), |_| {});
        tracker
            .games
            .get_mut("0x1")
            .unwrap()
            .evaluate(t_refocus + Duration::from_millis(1500));
        assert_eq!(tracker.frozen_outputs(), vec!["DP-3".to_owned()]);

        // First fresh frame clears the blur immediately
        let t_wake = t_refocus + Duration::from_millis(2000);
        let s = tracker.games.get_mut("0x1").unwrap();
        s.record_frame(t_wake);
        s.evaluate(t_wake);
        assert!(tracker.frozen_outputs().is_empty());
    }

    #[test]
    fn refocus_timeout_prevents_stuck_blur() {
        let t0 = Instant::now();
        let mut tracker = Tracker::default();
        tracker.sync(&[sample_game(false)], t0, |_| Some(100), |_| {});
        tracker
            .games
            .get_mut("0x1")
            .unwrap()
            .evaluate(t0 + Duration::from_millis(600));
        assert_eq!(tracker.frozen_outputs(), vec!["DP-3".to_owned()]);

        let t_refocus = t0 + Duration::from_millis(800);
        tracker.sync(&[sample_game(true)], t_refocus, |_| Some(100), |_| {});
        tracker
            .games
            .get_mut("0x1")
            .unwrap()
            .evaluate(t_refocus + MAX_REFOCUS_HOLD);
        assert!(tracker.frozen_outputs().is_empty());
    }

    #[test]
    fn switching_workspace_clears_blur_immediately() {
        let t0 = Instant::now();
        let mut tracker = Tracker::default();
        tracker.sync(&[sample_game(false)], t0, |_| Some(100), |_| {});
        tracker
            .games
            .get_mut("0x1")
            .unwrap()
            .evaluate(t0 + Duration::from_millis(600));
        assert_eq!(tracker.frozen_outputs(), vec!["DP-3".to_owned()]);

        tracker.sync(&[], t0 + Duration::from_millis(700), |_| None, |_| {});
        assert!(tracker.frozen_outputs().is_empty());
    }
}
