use crate::util::runtime;
use anyhow::{Context, Result, bail};
use std::{
    collections::HashMap,
    fs::{self, File, OpenOptions},
    io::{Read, Seek, SeekFrom},
    os::{
        fd::{AsFd, AsRawFd, FromRawFd, OwnedFd, RawFd},
        unix::fs::{DirBuilderExt, OpenOptionsExt},
    },
    path::{Path, PathBuf},
    ptr,
    time::Instant,
};
use wayland_client::{
    Connection, Dispatch, EventQueue, QueueHandle, WEnum,
    protocol::{wl_buffer, wl_output, wl_registry, wl_shm, wl_shm_pool},
};
use wayland_protocols::ext::{
    foreign_toplevel_list::v1::client::{
        ext_foreign_toplevel_handle_v1, ext_foreign_toplevel_list_v1,
    },
    image_capture_source::v1::client::{
        ext_foreign_toplevel_image_capture_source_manager_v1, ext_image_capture_source_v1,
        ext_output_image_capture_source_manager_v1,
    },
    image_copy_capture::v1::client::{
        ext_image_copy_capture_frame_v1, ext_image_copy_capture_manager_v1,
        ext_image_copy_capture_session_v1,
    },
};
use wayland_protocols_wlr::screencopy::v1::client::{
    zwlr_screencopy_frame_v1, zwlr_screencopy_manager_v1,
};

pub const BMP_HEADER_LEN: usize = 128;
const WINDOW_PADDING: usize = 24;
const WINDOW_RADIUS: u32 = 10;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PixelFormat {
    Bgrx,
    Bgra,
    Rgbx,
    Rgba,
    Xrgb2101010,
    Xbgr2101010,
    Rgb888,
    Bgr888,
}

impl PixelFormat {
    pub fn from_wl(format: wl_shm::Format) -> Option<Self> {
        match format {
            wl_shm::Format::Xrgb8888 => Some(Self::Bgrx),
            wl_shm::Format::Argb8888 => Some(Self::Bgra),
            wl_shm::Format::Xbgr8888 => Some(Self::Rgbx),
            wl_shm::Format::Abgr8888 => Some(Self::Rgba),
            wl_shm::Format::Xrgb2101010 | wl_shm::Format::Argb2101010 => Some(Self::Xrgb2101010),
            wl_shm::Format::Xbgr2101010 | wl_shm::Format::Abgr2101010 => Some(Self::Xbgr2101010),
            wl_shm::Format::Rgb888 => Some(Self::Rgb888),
            wl_shm::Format::Bgr888 => Some(Self::Bgr888),
            _ => None,
        }
    }

    pub fn to_wl(self) -> wl_shm::Format {
        match self {
            Self::Bgrx => wl_shm::Format::Xrgb8888,
            Self::Bgra => wl_shm::Format::Argb8888,
            Self::Rgbx => wl_shm::Format::Xbgr8888,
            Self::Rgba => wl_shm::Format::Abgr8888,
            Self::Xrgb2101010 => wl_shm::Format::Xrgb2101010,
            Self::Xbgr2101010 => wl_shm::Format::Xbgr2101010,
            Self::Rgb888 => wl_shm::Format::Rgb888,
            Self::Bgr888 => wl_shm::Format::Bgr888,
        }
    }

    pub fn bpp(self) -> usize {
        match self {
            Self::Rgb888 | Self::Bgr888 => 3,
            _ => 4,
        }
    }

    pub fn direct_bmp(self) -> bool {
        matches!(self, Self::Bgrx | Self::Bgra | Self::Rgbx | Self::Rgba)
    }

    #[inline(always)]
    pub fn read_rgb(self, px: &[u8]) -> [u8; 3] {
        match self {
            Self::Bgrx | Self::Bgra => [px[2], px[1], px[0]],
            Self::Rgbx | Self::Rgba => [px[0], px[1], px[2]],
            Self::Rgb888 => [px[0], px[1], px[2]],
            Self::Bgr888 => [px[2], px[1], px[0]],
            Self::Xrgb2101010 => {
                let v = u32::from_le_bytes([px[0], px[1], px[2], px[3]]);
                [
                    (((v >> 20) & 0x3ff) >> 2) as u8,
                    (((v >> 10) & 0x3ff) >> 2) as u8,
                    ((v & 0x3ff) >> 2) as u8,
                ]
            }
            Self::Xbgr2101010 => {
                let v = u32::from_le_bytes([px[0], px[1], px[2], px[3]]);
                [
                    ((v & 0x3ff) >> 2) as u8,
                    (((v >> 10) & 0x3ff) >> 2) as u8,
                    (((v >> 20) & 0x3ff) >> 2) as u8,
                ]
            }
        }
    }
}

fn pick_preferred_format(formats: &[wl_shm::Format]) -> Option<PixelFormat> {
    const PREFERENCE: &[wl_shm::Format] = &[
        wl_shm::Format::Xrgb8888,
        wl_shm::Format::Argb8888,
        wl_shm::Format::Xbgr8888,
        wl_shm::Format::Abgr8888,
        wl_shm::Format::Xrgb2101010,
        wl_shm::Format::Argb2101010,
        wl_shm::Format::Xbgr2101010,
        wl_shm::Format::Abgr2101010,
        wl_shm::Format::Rgb888,
        wl_shm::Format::Bgr888,
    ];
    for wanted in PREFERENCE {
        if formats.contains(wanted) {
            return PixelFormat::from_wl(*wanted);
        }
    }
    None
}

pub fn write_bmp_header(
    dst: &mut [u8; BMP_HEADER_LEN],
    width: u32,
    height: u32,
    format: PixelFormat,
    y_invert: bool,
) {
    dst.fill(0);
    let pixel_bytes = width.saturating_mul(height).saturating_mul(4);
    let file_size = (BMP_HEADER_LEN as u32).saturating_add(pixel_bytes);
    let bi_height = if y_invert {
        height as i32
    } else {
        -(height as i32)
    };
    dst[0..2].copy_from_slice(b"BM");
    dst[2..6].copy_from_slice(&file_size.to_le_bytes());
    dst[10..14].copy_from_slice(&(BMP_HEADER_LEN as u32).to_le_bytes());

    let rgba_order = matches!(format, PixelFormat::Rgbx | PixelFormat::Rgba);
    let header_size: u32 = if rgba_order { 108 } else { 40 };
    let compression: u32 = if rgba_order { 3 } else { 0 };
    dst[14..18].copy_from_slice(&header_size.to_le_bytes());
    dst[18..22].copy_from_slice(&(width as i32).to_le_bytes());
    dst[22..26].copy_from_slice(&bi_height.to_le_bytes());
    dst[26..28].copy_from_slice(&1u16.to_le_bytes());
    dst[28..30].copy_from_slice(&32u16.to_le_bytes());
    dst[30..34].copy_from_slice(&compression.to_le_bytes());
    dst[34..38].copy_from_slice(&pixel_bytes.to_le_bytes());
    dst[38..42].copy_from_slice(&2835i32.to_le_bytes());
    dst[42..46].copy_from_slice(&2835i32.to_le_bytes());
    if rgba_order {
        dst[54..58].copy_from_slice(&0x0000_00FFu32.to_le_bytes());
        dst[58..62].copy_from_slice(&0x0000_FF00u32.to_le_bytes());
        dst[62..66].copy_from_slice(&0x00FF_0000u32.to_le_bytes());
        dst[66..70].copy_from_slice(&0u32.to_le_bytes());
        dst[70..74].copy_from_slice(b"BGRs");
    }
}

struct ShmSlot {
    path: Option<PathBuf>,
    fd: OwnedFd,
    ptr: *mut u8,
    cap: usize,
    pool: wl_shm_pool::WlShmPool,
}

impl ShmSlot {
    fn new_file(
        shm: &wl_shm::WlShm,
        qh: &QueueHandle<WlState>,
        path: PathBuf,
        initial_cap: usize,
    ) -> Result<Self> {
        if let Some(parent) = path.parent() {
            let mut builder = fs::DirBuilder::new();
            builder.recursive(true).mode(0o700);
            builder.create(parent)?;
        }
        let file = OpenOptions::new()
            .create(true)
            .read(true)
            .write(true)
            .truncate(true)
            .mode(0o600)
            .open(&path)?;
        let fd: OwnedFd = file.into();
        Self::from_fd(shm, qh, Some(path), fd, initial_cap)
    }

    fn new_memfd(
        shm: &wl_shm::WlShm,
        qh: &QueueHandle<WlState>,
        name: &std::ffi::CStr,
        initial_cap: usize,
    ) -> Result<Self> {
        let raw = unsafe { libc::memfd_create(name.as_ptr(), libc::MFD_CLOEXEC) };
        if raw < 0 {
            return Err(std::io::Error::last_os_error()).context("memfd_create failed");
        }
        let fd = unsafe { OwnedFd::from_raw_fd(raw) };
        Self::from_fd(shm, qh, None, fd, initial_cap)
    }

    fn from_fd(
        shm: &wl_shm::WlShm,
        qh: &QueueHandle<WlState>,
        path: Option<PathBuf>,
        fd: OwnedFd,
        initial_cap: usize,
    ) -> Result<Self> {
        let cap = initial_cap.max(4096);
        if unsafe { libc::ftruncate(fd.as_raw_fd(), cap as libc::off_t) } != 0 {
            return Err(std::io::Error::last_os_error()).context("ftruncate SHM failed");
        }
        let mapped = unsafe {
            libc::mmap(
                ptr::null_mut(),
                cap,
                libc::PROT_READ | libc::PROT_WRITE,
                libc::MAP_SHARED,
                fd.as_raw_fd(),
                0,
            )
        };
        if mapped == libc::MAP_FAILED {
            return Err(std::io::Error::last_os_error()).context("mmap SHM failed");
        }
        unsafe {
            ptr::write_bytes(mapped as *mut u8, 0, cap);
        }
        let pool = shm.create_pool(fd.as_fd(), cap as i32, qh, ());
        Ok(Self {
            path,
            fd,
            ptr: mapped as *mut u8,
            cap,
            pool,
        })
    }

    fn ensure_capacity(&mut self, needed: usize) -> Result<()> {
        if needed <= self.cap {
            return Ok(());
        }
        let new_cap = (needed.next_multiple_of(4096)).max(self.cap * 2);
        if unsafe { libc::ftruncate(self.fd.as_raw_fd(), new_cap as libc::off_t) } != 0 {
            return Err(std::io::Error::last_os_error()).context("ftruncate resize failed");
        }
        let mapped = unsafe {
            libc::mmap(
                ptr::null_mut(),
                new_cap,
                libc::PROT_READ | libc::PROT_WRITE,
                libc::MAP_SHARED,
                self.fd.as_raw_fd(),
                0,
            )
        };
        if mapped == libc::MAP_FAILED {
            return Err(std::io::Error::last_os_error()).context("mmap resize failed");
        }
        unsafe {
            libc::munmap(self.ptr as *mut libc::c_void, self.cap);
            ptr::write_bytes((mapped as *mut u8).add(self.cap), 0, new_cap - self.cap);
        }
        self.ptr = mapped as *mut u8;
        self.cap = new_cap;
        self.pool.resize(new_cap as i32);
        Ok(())
    }

    fn as_slice(&self, len: usize) -> &[u8] {
        assert!(len <= self.cap);
        unsafe { std::slice::from_raw_parts(self.ptr, len) }
    }

    fn as_mut_slice(&mut self, len: usize) -> &mut [u8] {
        assert!(len <= self.cap);
        unsafe { std::slice::from_raw_parts_mut(self.ptr, len) }
    }
}

impl Drop for ShmSlot {
    fn drop(&mut self) {
        self.pool.destroy();
        unsafe {
            libc::munmap(self.ptr as *mut libc::c_void, self.cap);
        }
        if let Some(path) = &self.path {
            let _ = fs::remove_file(path);
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CaptureRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub scale: f64,
}

#[derive(Clone, Debug)]
pub struct MonitorSpec {
    pub name: String,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub physical_width: f64,
    pub physical_height: f64,
    pub scale: f64,
    pub transform: u64,
    pub focused: bool,
    pub capture: CaptureRect,
}

impl MonitorSpec {
    pub fn identity_capture(&self) -> CaptureRect {
        CaptureRect {
            x: self.x,
            y: self.y,
            width: self.width,
            height: self.height,
            scale: self.scale,
        }
    }
}

fn align_along_axis(
    a_pos: f64,
    a_len: f64,
    a_cpos: f64,
    a_clen: f64,
    b_pos: f64,
    b_len: f64,
    b_clen: f64,
    a_factor: f64,
) -> f64 {
    let span_diff = a_len - b_len;
    if span_diff.abs() > 1.0 {
        let t = (b_pos - a_pos) / span_diff;
        if (-1e-3..=1.001).contains(&t) {
            return (a_cpos + t.clamp(0.0, 1.0) * (a_clen - b_clen)).round();
        }
    }
    let delta_center = (b_pos + b_len * 0.5) - (a_pos + a_len * 0.5);
    (a_cpos + a_clen * 0.5 + delta_center * a_factor - b_clen * 0.5).round()
}

pub fn apply_capture_layout(monitors: &mut [MonitorSpec]) {
    for m in monitors.iter_mut() {
        m.capture = m.identity_capture();
    }
    if monitors.len() < 2 {
        return;
    }
    if monitors.iter().any(|m| {
        m.physical_width <= 0.0
            || m.physical_height <= 0.0
            || m.width <= 0.0
            || m.height <= 0.0
    }) {
        return;
    }

    let densities: Vec<f64> = monitors
        .iter()
        .map(|m| m.width.hypot(m.height) / m.physical_width.hypot(m.physical_height))
        .collect();
    let max_density = densities.iter().copied().fold(0.0f64, f64::max);
    let min_density = densities.iter().copied().fold(f64::INFINITY, f64::min);
    if min_density <= 0.0 || max_density / min_density < 1.02 {
        return;
    }

    let factors: Vec<f64> = densities.iter().map(|&d| max_density / d).collect();
    let sizes: Vec<(f64, f64, f64)> = monitors
        .iter()
        .zip(&factors)
        .map(|(m, &f)| {
            let cw = (m.width * f).round().max(1.0);
            let ch = (m.height * f).round().max(1.0);
            let cscale = (m.width * m.scale) / cw;
            (cw, ch, cscale)
        })
        .collect();

    let anchor = densities
        .iter()
        .enumerate()
        .max_by(|&(ia, da), &(ib, db)| {
            da.total_cmp(db).then_with(|| {
                (monitors[ia].width * monitors[ia].height)
                    .total_cmp(&(monitors[ib].width * monitors[ib].height))
            })
        })
        .map(|(i, _)| i)
        .unwrap();

    let mut placed = vec![false; monitors.len()];
    let mut positions = vec![(0.0f64, 0.0f64); monitors.len()];
    placed[anchor] = true;

    const EDGE_TOL: f64 = 2.0;
    for _ in 1..monitors.len() {
        let mut best_touch: Option<(usize, f64, f64, f64)> = None;
        for (bi, b) in monitors.iter().enumerate() {
            if placed[bi] {
                continue;
            }
            for (ai, a) in monitors.iter().enumerate() {
                if !placed[ai] {
                    continue;
                }
                let (ax, ay) = positions[ai];
                let (acw, ach, _) = sizes[ai];
                let (bcw, bch, _) = sizes[bi];
                let x_overlap = (a.x + a.width).min(b.x + b.width) - a.x.max(b.x);
                let y_overlap = (a.y + a.height).min(b.y + b.height) - a.y.max(b.y);
                let candidate = if x_overlap > 0.0 && (b.y + b.height - a.y).abs() <= EDGE_TOL {
                    let bx = align_along_axis(a.x, a.width, ax, acw, b.x, b.width, bcw, factors[ai]);
                    Some((x_overlap, bx, ay - bch))
                } else if x_overlap > 0.0 && (b.y - (a.y + a.height)).abs() <= EDGE_TOL {
                    let bx = align_along_axis(a.x, a.width, ax, acw, b.x, b.width, bcw, factors[ai]);
                    Some((x_overlap, bx, ay + ach))
                } else if y_overlap > 0.0 && (b.x + b.width - a.x).abs() <= EDGE_TOL {
                    let by = align_along_axis(a.y, a.height, ay, ach, b.y, b.height, bch, factors[ai]);
                    Some((y_overlap, ax - bcw, by))
                } else if y_overlap > 0.0 && (b.x - (a.x + a.width)).abs() <= EDGE_TOL {
                    let by = align_along_axis(a.y, a.height, ay, ach, b.y, b.height, bch, factors[ai]);
                    Some((y_overlap, ax + acw, by))
                } else {
                    None
                };
                if let Some((overlap, bx, by)) = candidate
                    && best_touch.is_none_or(|(_, best_ov, _, _)| overlap > best_ov)
                {
                    best_touch = Some((bi, overlap, bx, by));
                }
            }
        }
        if let Some((bi, _, bx, by)) = best_touch {
            positions[bi] = (bx, by);
            placed[bi] = true;
            continue;
        }

        let mut best_gap: Option<(usize, f64, f64, f64)> = None;
        for (bi, b) in monitors.iter().enumerate() {
            if placed[bi] {
                continue;
            }
            let (bcx, bcy) = (b.x + b.width * 0.5, b.y + b.height * 0.5);
            for (ai, a) in monitors.iter().enumerate() {
                if !placed[ai] {
                    continue;
                }
                let (acx, acy) = (a.x + a.width * 0.5, a.y + a.height * 0.5);
                let dist = (bcx - acx).hypot(bcy - acy);
                let (ax, ay) = positions[ai];
                let (acw, ach, _) = sizes[ai];
                let (bcw, bch, _) = sizes[bi];
                let bx = (ax + acw * 0.5 + (bcx - acx) * factors[ai] - bcw * 0.5).round();
                let by = (ay + ach * 0.5 + (bcy - acy) * factors[ai] - bch * 0.5).round();
                if best_gap.is_none_or(|(_, best_d, _, _)| dist < best_d) {
                    best_gap = Some((bi, dist, bx, by));
                }
            }
        }
        if let Some((bi, _, bx, by)) = best_gap {
            positions[bi] = (bx, by);
            placed[bi] = true;
        }
    }

    let min_x = positions.iter().map(|&(x, _)| x).fold(f64::INFINITY, f64::min);
    let min_y = positions.iter().map(|&(_, y)| y).fold(f64::INFINITY, f64::min);
    for (i, m) in monitors.iter_mut().enumerate() {
        let (cw, ch, cscale) = sizes[i];
        m.capture = CaptureRect {
            x: positions[i].0 - min_x,
            y: positions[i].1 - min_y,
            width: cw,
            height: ch,
            scale: cscale,
        };
    }
}

#[derive(Clone, Debug)]
pub struct CapturedOutput {
    pub monitor: MonitorSpec,
    pub plain_path: PathBuf,
    pub cursor_path: Option<PathBuf>,
}

pub struct WindowCapture {
    pub width: u32,
    pub height: u32,
    pub stride: usize,
    pub format: PixelFormat,
    pub y_invert: bool,
    pub raw: Vec<u8>,
}

#[derive(Clone)]
struct OutputEntry {
    global_name: u32,
    proxy: wl_output::WlOutput,
    name: String,
    transform: u64,
}

struct ToplevelEntry {
    proxy: ext_foreign_toplevel_handle_v1::ExtForeignToplevelHandleV1,
    identifier: String,
}

#[derive(Default)]
struct WlrFrameState {
    format: Option<wl_shm::Format>,
    width: u32,
    height: u32,
    stride: u32,
    buffer_done: bool,
    y_invert: bool,
    ready: bool,
    failed: bool,
}

#[derive(Default)]
struct ExtSessionState {
    width: u32,
    height: u32,
    formats: Vec<wl_shm::Format>,
    done: bool,
    stopped: bool,
    ready: bool,
    failed: bool,
}

#[derive(Default)]
struct WlState {
    shm: Option<wl_shm::WlShm>,
    wlr_mgr: Option<zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1>,
    ext_mgr: Option<ext_image_copy_capture_manager_v1::ExtImageCopyCaptureManagerV1>,
    ext_out_src: Option<ext_output_image_capture_source_manager_v1::ExtOutputImageCaptureSourceManagerV1>,
    ext_top_src:
        Option<ext_foreign_toplevel_image_capture_source_manager_v1::ExtForeignToplevelImageCaptureSourceManagerV1>,
    top_list: Option<ext_foreign_toplevel_list_v1::ExtForeignToplevelListV1>,
    outputs: Vec<OutputEntry>,
    toplevels: Vec<ToplevelEntry>,
    toplevel_by_id: HashMap<String, usize>,
    wlr_frames: Vec<WlrFrameState>,
    ext_sessions: Vec<ExtSessionState>,
}

impl Dispatch<wl_registry::WlRegistry, ()> for WlState {
    fn event(
        state: &mut Self,
        registry: &wl_registry::WlRegistry,
        event: wl_registry::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        match event {
            wl_registry::Event::Global {
                name,
                interface,
                version,
            } => match interface.as_str() {
                "wl_shm" if state.shm.is_none() => {
                    state.shm = Some(registry.bind(name, version.min(2), qh, ()));
                }
                "zwlr_screencopy_manager_v1" if state.wlr_mgr.is_none() => {
                    state.wlr_mgr = Some(registry.bind(name, version.min(3), qh, ()));
                }
                "ext_image_copy_capture_manager_v1" if state.ext_mgr.is_none() => {
                    state.ext_mgr = Some(registry.bind(name, version.min(1), qh, ()));
                }
                "ext_output_image_capture_source_manager_v1" if state.ext_out_src.is_none() => {
                    state.ext_out_src = Some(registry.bind(name, version.min(1), qh, ()));
                }
                "ext_foreign_toplevel_image_capture_source_manager_v1"
                    if state.ext_top_src.is_none() =>
                {
                    state.ext_top_src = Some(registry.bind(name, version.min(1), qh, ()));
                }
                "ext_foreign_toplevel_list_v1" if state.top_list.is_none() => {
                    state.top_list = Some(registry.bind(name, version.min(1), qh, ()));
                }
                "wl_output" => {
                    let proxy: wl_output::WlOutput =
                        registry.bind(name, version.min(4), qh, name);
                    state.outputs.push(OutputEntry {
                        global_name: name,
                        proxy,
                        name: String::new(),
                        transform: 0,
                    });
                }
                _ => {}
            },
            wl_registry::Event::GlobalRemove { name } => {
                if let Some(pos) = state.outputs.iter().position(|o| o.global_name == name) {
                    let entry = state.outputs.remove(pos);
                    entry.proxy.release();
                }
            }
            _ => {}
        }
    }
}

impl Dispatch<wl_shm::WlShm, ()> for WlState {
    fn event(
        _: &mut Self,
        _: &wl_shm::WlShm,
        _: wl_shm::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}
impl Dispatch<wl_shm_pool::WlShmPool, ()> for WlState {
    fn event(
        _: &mut Self,
        _: &wl_shm_pool::WlShmPool,
        _: wl_shm_pool::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}
impl Dispatch<wl_buffer::WlBuffer, ()> for WlState {
    fn event(
        _: &mut Self,
        _: &wl_buffer::WlBuffer,
        _: wl_buffer::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}
impl Dispatch<wl_output::WlOutput, u32> for WlState {
    fn event(
        state: &mut Self,
        _: &wl_output::WlOutput,
        event: wl_output::Event,
        global_name: &u32,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let Some(entry) = state
            .outputs
            .iter_mut()
            .find(|o| o.global_name == *global_name)
        else {
            return;
        };
        match event {
            wl_output::Event::Name { name } => entry.name = name,
            wl_output::Event::Geometry {
                transform: WEnum::Value(t),
                ..
            } => entry.transform = t as u64,
            _ => {}
        }
    }
}

impl Dispatch<ext_foreign_toplevel_list_v1::ExtForeignToplevelListV1, ()> for WlState {
    fn event(
        state: &mut Self,
        _: &ext_foreign_toplevel_list_v1::ExtForeignToplevelListV1,
        event: ext_foreign_toplevel_list_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let ext_foreign_toplevel_list_v1::Event::Toplevel { toplevel } = event {
            state.toplevels.push(ToplevelEntry {
                proxy: toplevel,
                identifier: String::new(),
            });
        }
    }
    wayland_client::event_created_child!(WlState, ext_foreign_toplevel_list_v1::ExtForeignToplevelListV1, [
        ext_foreign_toplevel_list_v1::EVT_TOPLEVEL_OPCODE => (ext_foreign_toplevel_handle_v1::ExtForeignToplevelHandleV1, ()),
    ]);
}

impl Dispatch<ext_foreign_toplevel_handle_v1::ExtForeignToplevelHandleV1, ()> for WlState {
    fn event(
        state: &mut Self,
        proxy: &ext_foreign_toplevel_handle_v1::ExtForeignToplevelHandleV1,
        event: ext_foreign_toplevel_handle_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            ext_foreign_toplevel_handle_v1::Event::Identifier { identifier } => {
                if let Some(idx) = state.toplevels.iter().position(|t| &t.proxy == proxy) {
                    let old = std::mem::replace(&mut state.toplevels[idx].identifier, identifier.clone());
                    if !old.is_empty() {
                        state.toplevel_by_id.remove(&old);
                    }
                    state.toplevel_by_id.insert(identifier, idx);
                }
            }
            ext_foreign_toplevel_handle_v1::Event::Closed => {
                if let Some(idx) = state.toplevels.iter().position(|t| &t.proxy == proxy) {
                    let removed = state.toplevels.swap_remove(idx);
                    if !removed.identifier.is_empty() {
                        state.toplevel_by_id.remove(&removed.identifier);
                    }
                    if idx < state.toplevels.len() {
                        let moved_id = state.toplevels[idx].identifier.clone();
                        if !moved_id.is_empty() {
                            state.toplevel_by_id.insert(moved_id, idx);
                        }
                    }
                    removed.proxy.destroy();
                }
            }
            _ => {}
        }
    }
}

impl Dispatch<ext_output_image_capture_source_manager_v1::ExtOutputImageCaptureSourceManagerV1, ()>
    for WlState
{
    fn event(
        _: &mut Self,
        _: &ext_output_image_capture_source_manager_v1::ExtOutputImageCaptureSourceManagerV1,
        _: ext_output_image_capture_source_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}
impl
    Dispatch<
        ext_foreign_toplevel_image_capture_source_manager_v1::ExtForeignToplevelImageCaptureSourceManagerV1,
        (),
    > for WlState
{
    fn event(
        _: &mut Self,
        _: &ext_foreign_toplevel_image_capture_source_manager_v1::ExtForeignToplevelImageCaptureSourceManagerV1,
        _: ext_foreign_toplevel_image_capture_source_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}
impl Dispatch<ext_image_capture_source_v1::ExtImageCaptureSourceV1, ()> for WlState {
    fn event(
        _: &mut Self,
        _: &ext_image_capture_source_v1::ExtImageCaptureSourceV1,
        _: ext_image_capture_source_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}
impl Dispatch<ext_image_copy_capture_manager_v1::ExtImageCopyCaptureManagerV1, ()> for WlState {
    fn event(
        _: &mut Self,
        _: &ext_image_copy_capture_manager_v1::ExtImageCopyCaptureManagerV1,
        _: ext_image_copy_capture_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ext_image_copy_capture_session_v1::ExtImageCopyCaptureSessionV1, usize> for WlState {
    fn event(
        state: &mut Self,
        _: &ext_image_copy_capture_session_v1::ExtImageCopyCaptureSessionV1,
        event: ext_image_copy_capture_session_v1::Event,
        idx: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let Some(s) = state.ext_sessions.get_mut(*idx) else {
            return;
        };
        match event {
            ext_image_copy_capture_session_v1::Event::BufferSize { width, height } => {
                s.width = width;
                s.height = height;
            }
            ext_image_copy_capture_session_v1::Event::ShmFormat {
                format: WEnum::Value(fmt),
            } => {
                s.formats.push(fmt);
            }
            ext_image_copy_capture_session_v1::Event::Done => s.done = true,
            ext_image_copy_capture_session_v1::Event::Stopped => s.stopped = true,
            _ => {}
        }
    }
}

impl Dispatch<ext_image_copy_capture_frame_v1::ExtImageCopyCaptureFrameV1, usize> for WlState {
    fn event(
        state: &mut Self,
        _: &ext_image_copy_capture_frame_v1::ExtImageCopyCaptureFrameV1,
        event: ext_image_copy_capture_frame_v1::Event,
        idx: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let Some(s) = state.ext_sessions.get_mut(*idx) else {
            return;
        };
        match event {
            ext_image_copy_capture_frame_v1::Event::Ready => s.ready = true,
            ext_image_copy_capture_frame_v1::Event::Failed { .. } => s.failed = true,
            _ => {}
        }
    }
}

impl Dispatch<zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1, ()> for WlState {
    fn event(
        _: &mut Self,
        _: &zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1,
        _: zwlr_screencopy_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<zwlr_screencopy_frame_v1::ZwlrScreencopyFrameV1, usize> for WlState {
    fn event(
        state: &mut Self,
        _: &zwlr_screencopy_frame_v1::ZwlrScreencopyFrameV1,
        event: zwlr_screencopy_frame_v1::Event,
        idx: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let Some(f) = state.wlr_frames.get_mut(*idx) else {
            return;
        };
        match event {
            zwlr_screencopy_frame_v1::Event::Buffer {
                format: WEnum::Value(fmt),
                width,
                height,
                stride,
            } => {
                if f.format.is_none() || PixelFormat::from_wl(fmt).is_some_and(|p| p.direct_bmp()) {
                    f.format = Some(fmt);
                    f.width = width;
                    f.height = height;
                    f.stride = stride;
                }
            }
            zwlr_screencopy_frame_v1::Event::BufferDone => f.buffer_done = true,
            zwlr_screencopy_frame_v1::Event::Flags {
                flags: WEnum::Value(flags),
            } => {
                f.y_invert = flags.contains(zwlr_screencopy_frame_v1::Flags::YInvert);
            }
            zwlr_screencopy_frame_v1::Event::Ready { .. } => f.ready = true,
            zwlr_screencopy_frame_v1::Event::Failed => f.failed = true,
            _ => {}
        }
    }
}

pub struct WaylandCapturer {
    conn: Connection,
    queue: EventQueue<WlState>,
    qh: QueueHandle<WlState>,
    state: WlState,
    shm_dir: PathBuf,
    output_slots: Vec<ShmSlot>,
    window_slot: Option<ShmSlot>,
}

impl WaylandCapturer {
    pub fn connect(persistent: bool) -> Result<Self> {
        let conn = Connection::connect_to_env().context("Could not connect to Wayland display")?;
        let display = conn.display();
        let mut queue = conn.new_event_queue::<WlState>();
        let qh = queue.handle();
        let mut state = WlState::default();
        let _registry = display.get_registry(&qh, ());
        queue.roundtrip(&mut state)?;
        queue.roundtrip(&mut state)?;
        if state.shm.is_none() {
            bail!("Wayland compositor does not advertise wl_shm");
        }
        let shm_dir = runtime()?.join(format!("dotfiles-capture-shm-{}", std::process::id()));
        let mut capturer = Self {
            conn,
            queue,
            qh,
            state,
            shm_dir,
            output_slots: Vec::new(),
            window_slot: None,
        };
        if persistent {
            capturer.prewarm_pools()?;
        }
        Ok(capturer)
    }

    fn prewarm_pools(&mut self) -> Result<()> {
        let shm = self.state.shm.clone().context("Missing wl_shm")?;
        self.window_slot = Some(ShmSlot::new_memfd(
            &shm,
            &self.qh,
            c"dotfiles-win-cap",
            2560 * 1440 * 4 + 4096,
        )?);
        let initial_slots = self.state.outputs.len().max(1) + 1;
        for i in 0..initial_slots {
            let path = self.shm_dir.join(format!("output-{i}.bmp"));
            self.output_slots.push(ShmSlot::new_file(
                &shm,
                &self.qh,
                path,
                BMP_HEADER_LEN + 2560 * 1440 * 4,
            )?);
        }
        self.conn.flush()?;
        Ok(())
    }

    pub fn poll_fd(&self) -> RawFd {
        self.conn.as_fd().as_raw_fd()
    }

    pub fn dispatch_nonblocking(&mut self) -> Result<()> {
        self.conn.flush()?;
        if let Some(guard) = self.conn.prepare_read() {
            let _ = guard.read();
        }
        self.queue.dispatch_pending(&mut self.state)?;
        Ok(())
    }

    fn ensure_output_slot(&mut self, index: usize, needed: usize) -> Result<()> {
        let shm = self.state.shm.clone().context("Missing wl_shm")?;
        while self.output_slots.len() <= index {
            let i = self.output_slots.len();
            let path = self.shm_dir.join(format!("output-{i}.bmp"));
            self.output_slots
                .push(ShmSlot::new_file(&shm, &self.qh, path, needed)?);
        }
        self.output_slots[index].ensure_capacity(needed)
    }

    pub fn capture_window(&mut self, stable_id: &str, with_cursor: bool) -> Result<WindowCapture> {
        self.dispatch_nonblocking()?;
        let handle = match self.state.toplevel_by_id.get(stable_id) {
            Some(&idx) => self.state.toplevels[idx].proxy.clone(),
            None => {
                self.queue.roundtrip(&mut self.state)?;
                let idx = *self
                    .state
                    .toplevel_by_id
                    .get(stable_id)
                    .context("No active window is available to capture")?;
                self.state.toplevels[idx].proxy.clone()
            }
        };
        let top_src_mgr = self
            .state
            .ext_top_src
            .clone()
            .context("Compositor does not support foreign toplevel capture")?;
        let ext_mgr = self
            .state
            .ext_mgr
            .clone()
            .context("Compositor does not support image copy capture")?;
        let shm = self.state.shm.clone().context("Missing wl_shm")?;

        self.state.ext_sessions.clear();
        self.state.ext_sessions.push(ExtSessionState::default());

        let source = top_src_mgr.create_source(&handle, &self.qh, ());
        let options = if with_cursor {
            ext_image_copy_capture_manager_v1::Options::PaintCursors
        } else {
            ext_image_copy_capture_manager_v1::Options::empty()
        };
        let session = ext_mgr.create_session(&source, options, &self.qh, 0);
        self.conn.flush()?;

        while !self.state.ext_sessions[0].done && !self.state.ext_sessions[0].stopped {
            self.queue.blocking_dispatch(&mut self.state)?;
        }
        let s = &self.state.ext_sessions[0];
        if s.stopped || s.width == 0 || s.height == 0 {
            session.destroy();
            source.destroy();
            bail!("Window could not be captured");
        }
        let width = s.width;
        let height = s.height;
        let format = pick_preferred_format(&s.formats)
            .context("Window capture advertised no supported SHM format")?;
        let stride = width as usize * format.bpp();
        let byte_len = stride
            .checked_mul(height as usize)
            .context("Window buffer dimensions overflow")?;

        if self.window_slot.is_none() {
            self.window_slot = Some(ShmSlot::new_memfd(
                &shm,
                &self.qh,
                c"dotfiles-win-cap",
                byte_len,
            )?);
        }
        let slot = self.window_slot.as_mut().unwrap();
        slot.ensure_capacity(byte_len)?;
        let buffer = slot.pool.create_buffer(
            0,
            width as i32,
            height as i32,
            stride as i32,
            format.to_wl(),
            &self.qh,
            (),
        );
        let frame = session.create_frame(&self.qh, 0);
        frame.attach_buffer(&buffer);
        frame.capture();
        self.conn.flush()?;

        let deadline = Instant::now() + std::time::Duration::from_secs(5);
        while !self.state.ext_sessions[0].ready
            && !self.state.ext_sessions[0].failed
            && !self.state.ext_sessions[0].stopped
        {
            if Instant::now() >= deadline {
                frame.destroy();
                buffer.destroy();
                session.destroy();
                source.destroy();
                bail!("Timed out capturing the active window");
            }
            self.queue.blocking_dispatch(&mut self.state)?;
        }
        let ok = self.state.ext_sessions[0].ready;
        frame.destroy();
        buffer.destroy();
        session.destroy();
        source.destroy();
        let _ = self.conn.flush();
        if !ok {
            bail!("Could not capture the active window");
        }
        let raw = self
            .window_slot
            .as_ref()
            .unwrap()
            .as_slice(byte_len)
            .to_vec();
        Ok(WindowCapture {
            width,
            height,
            stride,
            format,
            y_invert: false,
            raw,
        })
    }

    pub fn capture_outputs(
        &mut self,
        monitors: &[MonitorSpec],
        session_dir: &Path,
        with_cursor: bool,
        cursor_pos: Option<(f64, f64)>,
    ) -> Result<Vec<CapturedOutput>> {
        self.dispatch_nonblocking()?;
        let mut targets: Vec<(MonitorSpec, wl_output::WlOutput)> = Vec::with_capacity(monitors.len());
        for m in monitors {
            if let Some(entry) = self.state.outputs.iter().find(|o| o.name == m.name) {
                targets.push((m.clone(), entry.proxy.clone()));
            }
        }
        if targets.len() != monitors.len() {
            self.queue.roundtrip(&mut self.state)?;
            targets.clear();
            for m in monitors {
                if let Some(entry) = self.state.outputs.iter().find(|o| o.name == m.name) {
                    targets.push((m.clone(), entry.proxy.clone()));
                }
            }
        }
        if targets.is_empty() {
            bail!("No active displays are available");
        }

        let cursor_targets: Vec<usize> = if with_cursor {
            targets
                .iter()
                .enumerate()
                .filter_map(|(i, (mon, _))| monitor_needs_cursor(mon, cursor_pos).then_some(i))
                .collect()
        } else {
            Vec::new()
        };

        if self.state.wlr_mgr.is_some() {
            self.capture_outputs_wlr(&targets, &cursor_targets, session_dir)
        } else if self.state.ext_mgr.is_some() && self.state.ext_out_src.is_some() {
            self.capture_outputs_ext(&targets, &cursor_targets, session_dir)
        } else {
            bail!("Compositor advertises neither zwlr_screencopy nor ext_image_copy_capture");
        }
    }

    fn capture_outputs_wlr(
        &mut self,
        targets: &[(MonitorSpec, wl_output::WlOutput)],
        cursor_targets: &[usize],
        session_dir: &Path,
    ) -> Result<Vec<CapturedOutput>> {
        let wlr_mgr = self.state.wlr_mgr.clone().unwrap();
        let frame_count = targets.len() + cursor_targets.len();

        self.state.wlr_frames.clear();
        self.state
            .wlr_frames
            .resize_with(frame_count, WlrFrameState::default);

        let mut wlr_proxies = Vec::with_capacity(frame_count);
        for (i, (_, output)) in targets.iter().enumerate() {
            wlr_proxies.push(wlr_mgr.capture_output(0, output, &self.qh, i));
        }
        for (k, &target_idx) in cursor_targets.iter().enumerate() {
            let (_, output) = &targets[target_idx];
            wlr_proxies.push(wlr_mgr.capture_output(1, output, &self.qh, targets.len() + k));
        }

        self.queue.roundtrip(&mut self.state)?;

        let mut buffers = Vec::with_capacity(frame_count);
        for (i, frame) in wlr_proxies.iter().enumerate() {
            let info = &self.state.wlr_frames[i];
            let wl_fmt = info
                .format
                .context("Output screencopy did not advertise a SHM format")?;
            let width = info.width;
            let height = info.height;
            let stride = info.stride;
            let needed = BMP_HEADER_LEN + (stride as usize) * (height as usize);
            self.ensure_output_slot(i, needed)?;
            let buf = self.output_slots[i].pool.create_buffer(
                BMP_HEADER_LEN as i32,
                width as i32,
                height as i32,
                stride as i32,
                wl_fmt,
                &self.qh,
                (),
            );
            frame.copy(&buf);
            buffers.push(buf);
        }

        self.conn.flush()?;

        let deadline = Instant::now() + std::time::Duration::from_secs(5);
        while !self.state.wlr_frames.iter().all(|f| f.ready || f.failed) {
            if Instant::now() >= deadline {
                for b in buffers {
                    b.destroy();
                }
                for f in wlr_proxies {
                    f.destroy();
                }
                bail!("Timed out capturing displays");
            }
            self.queue.blocking_dispatch(&mut self.state)?;
        }

        for b in buffers {
            b.destroy();
        }
        for f in wlr_proxies {
            f.destroy();
        }
        let _ = self.conn.flush();

        if self.state.wlr_frames.iter().any(|f| f.failed || !f.ready) {
            bail!("Display capture failed");
        }

        let mut outputs = Vec::with_capacity(targets.len());
        for (i, (mon, _)) in targets.iter().enumerate() {
            let info = &self.state.wlr_frames[i];
            let fmt = PixelFormat::from_wl(info.format.unwrap())
                .context("Unsupported display SHM format")?;
            let plain_path = session_dir.join(format!("screen-{i}.bmp"));
            finalize_output_bmp(
                &mut self.output_slots[i],
                &plain_path,
                info.width,
                info.height,
                info.stride as usize,
                fmt,
                info.y_invert,
                mon.transform,
            )?;

            let cursor_path = if let Some(k) = cursor_targets.iter().position(|&idx| idx == i) {
                let ci = targets.len() + k;
                let cinfo = &self.state.wlr_frames[ci];
                let cfmt = PixelFormat::from_wl(cinfo.format.unwrap())
                    .context("Unsupported display SHM format")?;
                let cpath = session_dir.join(format!("screen-{i}-cursor.bmp"));
                finalize_output_bmp(
                    &mut self.output_slots[ci],
                    &cpath,
                    cinfo.width,
                    cinfo.height,
                    cinfo.stride as usize,
                    cfmt,
                    cinfo.y_invert,
                    mon.transform,
                )?;
                Some(cpath)
            } else {
                None
            };

            outputs.push(CapturedOutput {
                monitor: mon.clone(),
                plain_path,
                cursor_path,
            });
        }

        Ok(outputs)
    }

    fn capture_outputs_ext(
        &mut self,
        targets: &[(MonitorSpec, wl_output::WlOutput)],
        cursor_targets: &[usize],
        session_dir: &Path,
    ) -> Result<Vec<CapturedOutput>> {
        let ext_mgr = self.state.ext_mgr.clone().unwrap();
        let ext_out = self.state.ext_out_src.clone().unwrap();
        let total = targets.len() + cursor_targets.len();

        self.state.ext_sessions.clear();
        self.state
            .ext_sessions
            .resize_with(total, ExtSessionState::default);

        let mut sources = Vec::with_capacity(targets.len());
        let mut sessions = Vec::with_capacity(total);
        for (i, (_, output)) in targets.iter().enumerate() {
            let src = ext_out.create_source(output, &self.qh, ());
            let sess = ext_mgr.create_session(
                &src,
                ext_image_copy_capture_manager_v1::Options::empty(),
                &self.qh,
                i,
            );
            sources.push(src);
            sessions.push(sess);
        }
        for (k, &target_idx) in cursor_targets.iter().enumerate() {
            let sess = ext_mgr.create_session(
                &sources[target_idx],
                ext_image_copy_capture_manager_v1::Options::PaintCursors,
                &self.qh,
                targets.len() + k,
            );
            sessions.push(sess);
        }
        self.conn.flush()?;
        while self.state.ext_sessions.iter().any(|s| !s.done && !s.stopped) {
            self.queue.blocking_dispatch(&mut self.state)?;
        }

        let mut buffers = Vec::with_capacity(total);
        let mut frames = Vec::with_capacity(total);
        let mut chosen_formats = Vec::with_capacity(total);
        for (i, sess) in sessions.iter().enumerate() {
            let (width, height, fmt) = {
                let s = &self.state.ext_sessions[i];
                if s.stopped || s.width == 0 || s.height == 0 {
                    bail!("Output capture session stopped");
                }
                let fmt = pick_preferred_format(&s.formats)
                    .context("Output capture advertised no supported SHM format")?;
                (s.width, s.height, fmt)
            };
            let stride = width as usize * fmt.bpp();
            let needed = BMP_HEADER_LEN + stride * height as usize;
            self.ensure_output_slot(i, needed)?;
            let buf = self.output_slots[i].pool.create_buffer(
                BMP_HEADER_LEN as i32,
                width as i32,
                height as i32,
                stride as i32,
                fmt.to_wl(),
                &self.qh,
                (),
            );
            let frame = sess.create_frame(&self.qh, i);
            frame.attach_buffer(&buf);
            frame.capture();
            buffers.push(buf);
            frames.push(frame);
            chosen_formats.push((width, height, stride, fmt));
        }
        self.conn.flush()?;
        while self
            .state
            .ext_sessions
            .iter()
            .any(|s| !s.ready && !s.failed && !s.stopped)
        {
            self.queue.blocking_dispatch(&mut self.state)?;
        }
        for f in frames {
            f.destroy();
        }
        for b in buffers {
            b.destroy();
        }
        for sess in sessions {
            sess.destroy();
        }
        for src in sources {
            src.destroy();
        }
        let _ = self.conn.flush();
        if self.state.ext_sessions.iter().any(|s| !s.ready) {
            bail!("Display capture failed");
        }

        let mut outputs = Vec::with_capacity(targets.len());
        for (i, (mon, _)) in targets.iter().enumerate() {
            let (w, h, stride, fmt) = chosen_formats[i];
            let plain_path = session_dir.join(format!("screen-{i}.bmp"));
            finalize_output_bmp(
                &mut self.output_slots[i],
                &plain_path,
                w,
                h,
                stride,
                fmt,
                false,
                mon.transform,
            )?;
            let cursor_path = if let Some(k) = cursor_targets.iter().position(|&idx| idx == i) {
                let ci = targets.len() + k;
                let (cw, ch, cstride, cfmt) = chosen_formats[ci];
                let cpath = session_dir.join(format!("screen-{i}-cursor.bmp"));
                finalize_output_bmp(
                    &mut self.output_slots[ci],
                    &cpath,
                    cw,
                    ch,
                    cstride,
                    cfmt,
                    false,
                    mon.transform,
                )?;
                Some(cpath)
            } else {
                None
            };
            outputs.push(CapturedOutput {
                monitor: mon.clone(),
                plain_path,
                cursor_path,
            });
        }
        Ok(outputs)
    }
}

fn monitor_needs_cursor(mon: &MonitorSpec, cursor_pos: Option<(f64, f64)>) -> bool {
    let Some((cx, cy)) = cursor_pos else {
        return true;
    };
    const CURSOR_MARGIN: f64 = 128.0;
    cx >= mon.x - CURSOR_MARGIN
        && cx < mon.x + mon.width + CURSOR_MARGIN
        && cy >= mon.y - CURSOR_MARGIN
        && cy < mon.y + mon.height + CURSOR_MARGIN
}

impl Drop for WaylandCapturer {
    fn drop(&mut self) {
        self.output_slots.clear();
        let _ = fs::remove_dir(&self.shm_dir);
    }
}

fn finalize_output_bmp(
    slot: &mut ShmSlot,
    dest_path: &Path,
    width: u32,
    height: u32,
    stride: usize,
    format: PixelFormat,
    y_invert: bool,
    transform: u64,
) -> Result<()> {
    let direct = transform == 0 && format.direct_bmp() && stride == width as usize * 4;
    if direct {
        let mut header = [0u8; BMP_HEADER_LEN];
        write_bmp_header(&mut header, width, height, format, y_invert);
        slot.as_mut_slice(BMP_HEADER_LEN).copy_from_slice(&header);
        if let Some(slot_path) = &slot.path {
            let _ = fs::remove_file(dest_path);
            if fs::hard_link(slot_path, dest_path).is_ok() {
                return Ok(());
            }
        }
        let total = BMP_HEADER_LEN + stride * height as usize;
        fs::write(dest_path, slot.as_slice(total))?;
        return Ok(());
    }

    let raw = slot.as_slice(BMP_HEADER_LEN + stride * height as usize);
    let pixels = &raw[BMP_HEADER_LEN..];
    let (out_w, out_h) = if transform % 2 == 1 {
        (height, width)
    } else {
        (width, height)
    };
    let mut out = vec![0u8; BMP_HEADER_LEN + out_w as usize * out_h as usize * 4];
    let mut header = [0u8; BMP_HEADER_LEN];
    write_bmp_header(&mut header, out_w, out_h, PixelFormat::Bgrx, false);
    out[..BMP_HEADER_LEN].copy_from_slice(&header);
    let bpp = format.bpp();
    let dst = &mut out[BMP_HEADER_LEN..];
    for sy in 0..height as usize {
        let src_row = if y_invert {
            (height as usize - 1 - sy) * stride
        } else {
            sy * stride
        };
        for sx in 0..width as usize {
            let (dx, dy) = map_transform(sx, sy, width as usize, height as usize, transform);
            let [r, g, b] = format.read_rgb(&pixels[src_row + sx * bpp..]);
            let di = (dy * out_w as usize + dx) * 4;
            dst[di] = b;
            dst[di + 1] = g;
            dst[di + 2] = r;
            dst[di + 3] = 255;
        }
    }
    fs::write(dest_path, &out)?;
    Ok(())
}

#[inline(always)]
fn map_transform(x: usize, y: usize, w: usize, h: usize, transform: u64) -> (usize, usize) {
    match transform & 7 {
        1 => (y, w - 1 - x),
        2 => (w - 1 - x, h - 1 - y),
        3 => (h - 1 - y, x),
        4 => (w - 1 - x, y),
        5 => (y, x),
        6 => (x, h - 1 - y),
        7 => (h - 1 - y, w - 1 - x),
        _ => (x, y),
    }
}

pub fn frame_window_raw(
    raw: &[u8],
    w: u32,
    h: u32,
    stride: usize,
    format: PixelFormat,
    y_invert: bool,
) -> Result<(u32, u32, Vec<u8>)> {
    let width = w
        .checked_add(2 * WINDOW_PADDING as u32)
        .context("Window is too wide")?;
    let height = h
        .checked_add(2 * WINDOW_PADDING as u32)
        .context("Window is too tall")?;
    if w == 0 || h == 0 || u64::from(width) * u64::from(height) > 256_000_000 {
        bail!("Capture dimensions exceed the image limit");
    }
    let wu = w as usize;
    let hu = h as usize;
    let fw = width as usize;
    let fh = height as usize;
    let mut out = vec![255u8; fw * fh * 3];
    let bpp = format.bpp();

    for y in 0..hu {
        let sy = if y_invert { hu - 1 - y } else { y };
        let srow = &raw[sy * stride..sy * stride + wu * bpp];
        let dst_start = ((y + WINDOW_PADDING) * fw + WINDOW_PADDING) * 3;
        let drow = &mut out[dst_start..dst_start + wu * 3];
        match format {
            PixelFormat::Bgrx | PixelFormat::Bgra => {
                for (sp, dp) in srow.chunks_exact(4).zip(drow.chunks_exact_mut(3)) {
                    dp[0] = sp[2];
                    dp[1] = sp[1];
                    dp[2] = sp[0];
                }
            }
            PixelFormat::Rgbx | PixelFormat::Rgba => {
                for (sp, dp) in srow.chunks_exact(4).zip(drow.chunks_exact_mut(3)) {
                    dp[0] = sp[0];
                    dp[1] = sp[1];
                    dp[2] = sp[2];
                }
            }
            PixelFormat::Rgb888 => drow.copy_from_slice(srow),
            _ => {
                for (sp, dp) in srow.chunks_exact(bpp).zip(drow.chunks_exact_mut(3)) {
                    dp.copy_from_slice(&format.read_rgb(sp));
                }
            }
        }
    }

    let radius = WINDOW_RADIUS.min(w / 2).min(h / 2);
    for y in 0..radius {
        for x in 0..radius {
            let dx = (radius - x) as f32 - 0.5;
            let dy = (radius - y) as f32 - 0.5;
            let coverage = (radius as f32 + 0.5 - dx.hypot(dy)).clamp(0., 1.);
            for (cx, cy) in [
                (x, y),
                (w - 1 - x, y),
                (x, h - 1 - y),
                (w - 1 - x, h - 1 - y),
            ] {
                let idx = ((WINDOW_PADDING + cy as usize) * fw + WINDOW_PADDING + cx as usize) * 3;
                for c in 0..3 {
                    out[idx + c] = (255. - f32::from(255 - out[idx + c]) * coverage).round() as u8;
                }
            }
        }
    }
    Ok((width, height, out))
}

pub fn encode_png_fast(rgb: &[u8], width: u32, height: u32) -> Result<Vec<u8>> {
    let mut buf = Vec::with_capacity((rgb.len() / 4).max(4096));
    {
        let mut enc = png::Encoder::new(&mut buf, width, height);
        enc.set_color(png::ColorType::Rgb);
        enc.set_depth(png::BitDepth::Eight);
        enc.set_compression(png::Compression::Fast);
        enc.set_filter(png::Filter::Paeth);
        let mut writer = enc.write_header()?;
        writer.write_image_data(rgb)?;
    }
    Ok(buf)
}

#[derive(Clone, Copy, Debug)]
pub struct LogicalRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

fn read_bmp_file(path: &Path) -> Result<(u32, u32, PixelFormat, bool, Vec<u8>)> {
    let data = fs::read(path)?;
    if data.len() < 54 || &data[0..2] != b"BM" {
        bail!("Invalid BMP capture file");
    }
    let offset = u32::from_le_bytes(data[10..14].try_into().unwrap()) as usize;
    let width = i32::from_le_bytes(data[18..22].try_into().unwrap());
    let raw_h = i32::from_le_bytes(data[22..26].try_into().unwrap());
    let bpp = u16::from_le_bytes(data[28..30].try_into().unwrap());
    let compression = u32::from_le_bytes(data[30..34].try_into().unwrap());
    if width <= 0 || raw_h == 0 || bpp != 32 {
        bail!("Unsupported BMP layout");
    }
    let y_invert = raw_h > 0;
    let height = raw_h.unsigned_abs();
    let format = if compression == 3 && data.len() >= 66 {
        let r_mask = u32::from_le_bytes(data[54..58].try_into().unwrap());
        if r_mask == 0x0000_00FF {
            PixelFormat::Rgbx
        } else {
            PixelFormat::Bgrx
        }
    } else {
        PixelFormat::Bgrx
    };
    let needed = offset + width as usize * height as usize * 4;
    if data.len() < needed {
        bail!("Truncated BMP capture file");
    }
    Ok((width as u32, height, format, y_invert, data))
}

pub fn sample_bmp_pixel(path: &Path, x: u32, y: u32) -> Result<[u8; 3]> {
    let mut file = File::open(path)?;
    let mut header = [0u8; 66];
    file.read_exact(&mut header)?;
    if &header[0..2] != b"BM" {
        let img = image::open(path)?.into_rgb8();
        let px = img
            .get_pixel_checked(x, y)
            .context("The selected pixel is outside the display capture")?;
        return Ok(px.0);
    }
    let offset = u32::from_le_bytes(header[10..14].try_into().unwrap()) as u64;
    let width = i32::from_le_bytes(header[18..22].try_into().unwrap()) as u32;
    let raw_h = i32::from_le_bytes(header[22..26].try_into().unwrap());
    let height = raw_h.unsigned_abs();
    if x >= width || y >= height {
        bail!("The selected pixel is outside the display capture");
    }
    let compression = u32::from_le_bytes(header[30..34].try_into().unwrap());
    let format = if compression == 3 && u32::from_le_bytes(header[54..58].try_into().unwrap()) == 0x0000_00FF {
        PixelFormat::Rgbx
    } else {
        PixelFormat::Bgrx
    };
    let row = if raw_h > 0 { height - 1 - y } else { y };
    let pos = offset + (row as u64 * width as u64 + x as u64) * 4;
    file.seek(SeekFrom::Start(pos))?;
    let mut px = [0u8; 4];
    file.read_exact(&mut px)?;
    Ok(format.read_rgb(&px))
}

#[inline(always)]
fn catmull_rom_weights(t: f32) -> [f32; 4] {
    let t2 = t * t;
    let t3 = t2 * t;
    [
        0.5 * (-t + 2.0 * t2 - t3),
        0.5 * (2.0 - 5.0 * t2 + 3.0 * t3),
        0.5 * (t + 4.0 * t2 - 3.0 * t3),
        0.5 * (-t2 + t3),
    ]
}

fn resample_catmull_rom(
    pixels: &[u8],
    sw: usize,
    sh: usize,
    fmt: PixelFormat,
    y_invert: bool,
    rgb: &mut [u8],
    out_w: usize,
    dx0: usize,
    dy0: usize,
    dx1: usize,
    dy1: usize,
    origin_x: f64,
    origin_y: f64,
    ratio_x: f64,
    ratio_y: f64,
) {
    let dw = dx1 - dx0;
    if dw == 0 || dy1 <= dy0 {
        return;
    }
    let max_x = sw as i64 - 1;
    let max_y = sh as i64 - 1;

    let mut x_taps: Vec<([usize; 4], [f32; 4])> = Vec::with_capacity(dw);
    for dx in dx0..dx1 {
        let sx = (dx as f64 + 0.5 - origin_x) * ratio_x - 0.5;
        let base = sx.floor() as i64;
        let frac = (sx - base as f64) as f32;
        let idx = [
            (base - 1).clamp(0, max_x) as usize,
            base.clamp(0, max_x) as usize,
            (base + 1).clamp(0, max_x) as usize,
            (base + 2).clamp(0, max_x) as usize,
        ];
        x_taps.push((idx, catmull_rom_weights(frac)));
    }

    let mut cache_rows: [Vec<[f32; 3]>; 4] = std::array::from_fn(|_| vec![[0.0; 3]; dw]);
    let mut cache_keys: [usize; 4] = [usize::MAX; 4];

    for dy in dy0..dy1 {
        let sy = (dy as f64 + 0.5 - origin_y) * ratio_y - 0.5;
        let base = sy.floor() as i64;
        let frac = (sy - base as f64) as f32;
        let wy = catmull_rom_weights(frac);
        let y_idx = [
            (base - 1).clamp(0, max_y) as usize,
            base.clamp(0, max_y) as usize,
            (base + 1).clamp(0, max_y) as usize,
            (base + 2).clamp(0, max_y) as usize,
        ];

        for &sy_clamped in &y_idx {
            let slot = sy_clamped & 3;
            if cache_keys[slot] == sy_clamped {
                continue;
            }
            cache_keys[slot] = sy_clamped;
            let src_y = if y_invert { sh - 1 - sy_clamped } else { sy_clamped };
            let row_off = src_y * sw * 4;
            let dst_row = &mut cache_rows[slot];
            for (k, &(xi, wx)) in x_taps.iter().enumerate() {
                let p0 = fmt.read_rgb(&pixels[row_off + xi[0] * 4..]);
                let p1 = fmt.read_rgb(&pixels[row_off + xi[1] * 4..]);
                let p2 = fmt.read_rgb(&pixels[row_off + xi[2] * 4..]);
                let p3 = fmt.read_rgb(&pixels[row_off + xi[3] * 4..]);
                dst_row[k] = [
                    p0[0] as f32 * wx[0] + p1[0] as f32 * wx[1] + p2[0] as f32 * wx[2] + p3[0] as f32 * wx[3],
                    p0[1] as f32 * wx[0] + p1[1] as f32 * wx[1] + p2[1] as f32 * wx[2] + p3[1] as f32 * wx[3],
                    p0[2] as f32 * wx[0] + p1[2] as f32 * wx[1] + p2[2] as f32 * wx[2] + p3[2] as f32 * wx[3],
                ];
            }
        }

        let r0 = &cache_rows[y_idx[0] & 3];
        let r1 = &cache_rows[y_idx[1] & 3];
        let r2 = &cache_rows[y_idx[2] & 3];
        let r3 = &cache_rows[y_idx[3] & 3];
        let dstart = (dy * out_w + dx0) * 3;
        let drow = &mut rgb[dstart..dstart + dw * 3];
        for k in 0..dw {
            let r = r0[k][0] * wy[0] + r1[k][0] * wy[1] + r2[k][0] * wy[2] + r3[k][0] * wy[3];
            let g = r0[k][1] * wy[0] + r1[k][1] * wy[1] + r2[k][1] * wy[2] + r3[k][1] * wy[3];
            let b = r0[k][2] * wy[0] + r1[k][2] * wy[1] + r2[k][2] * wy[2] + r3[k][2] * wy[3];
            drow[k * 3] = r.clamp(0.0, 255.0).round() as u8;
            drow[k * 3 + 1] = g.clamp(0.0, 255.0).round() as u8;
            drow[k * 3 + 2] = b.clamp(0.0, 255.0).round() as u8;
        }
    }
}

pub fn crop_region_from_outputs(
    outputs: &[CapturedOutput],
    sel: LogicalRect,
    include_cursor: bool,
) -> Result<(u32, u32, Vec<u8>)> {
    let mut intersecting = Vec::new();
    let mut max_scale = 0.0f64;
    for out in outputs {
        let cap = out.monitor.capture;
        let left = sel.x.max(cap.x);
        let top = sel.y.max(cap.y);
        let right = (sel.x + sel.width).min(cap.x + cap.width);
        let bottom = (sel.y + sel.height).min(cap.y + cap.height);
        if right > left && bottom > top {
            max_scale = max_scale.max(cap.scale);
            intersecting.push((out, cap, left, top, right, bottom));
        }
    }
    if intersecting.is_empty() || max_scale <= 0.0 {
        bail!("Selection does not intersect any captured display");
    }
    let out_w = ((sel.width * max_scale).round() as u32).max(1);
    let out_h = ((sel.height * max_scale).round() as u32).max(1);
    if u64::from(out_w) * u64::from(out_h) > 256_000_000 {
        bail!("Capture dimensions exceed the image limit");
    }
    let mut rgb = vec![0u8; out_w as usize * out_h as usize * 3];

    for (out, cap, left, top, right, bottom) in intersecting {
        let src_path = if include_cursor {
            out.cursor_path.as_deref().unwrap_or(&out.plain_path)
        } else {
            &out.plain_path
        };
        let (sw, sh, fmt, y_invert, data) = read_bmp_file(src_path)?;
        let offset = u32::from_le_bytes(data[10..14].try_into().unwrap()) as usize;
        let pixels = &data[offset..];

        let dx0 = (((left - sel.x) * max_scale).round() as i64).clamp(0, out_w as i64) as usize;
        let dy0 = (((top - sel.y) * max_scale).round() as i64).clamp(0, out_h as i64) as usize;
        let dx1 = (((right - sel.x) * max_scale).round() as i64).clamp(0, out_w as i64) as usize;
        let dy1 = (((bottom - sel.y) * max_scale).round() as i64).clamp(0, out_h as i64) as usize;

        let same_scale = (cap.scale - max_scale).abs() < 1e-6
            && (sw as f64 - cap.width * cap.scale).abs() < 0.5
            && (sh as f64 - cap.height * cap.scale).abs() < 0.5;
        let sx_base = ((left - cap.x) * cap.scale).round() as i64;
        let sy_base = ((top - cap.y) * cap.scale).round() as i64;

        if same_scale
            && sx_base >= 0
            && sy_base >= 0
            && (sx_base as usize + (dx1 - dx0)) <= sw as usize
            && (sy_base as usize + (dy1 - dy0)) <= sh as usize
        {
            let sx0 = sx_base as usize;
            let sy0 = sy_base as usize;
            let span = dx1 - dx0;
            for row in 0..(dy1 - dy0) {
                let sy = sy0 + row;
                let src_y = if y_invert { sh as usize - 1 - sy } else { sy };
                let srow = &pixels[(src_y * sw as usize + sx0) * 4..(src_y * sw as usize + sx0 + span) * 4];
                let dstart = ((dy0 + row) * out_w as usize + dx0) * 3;
                let drow = &mut rgb[dstart..dstart + span * 3];
                match fmt {
                    PixelFormat::Bgrx | PixelFormat::Bgra => {
                        for (sp, dp) in srow.chunks_exact(4).zip(drow.chunks_exact_mut(3)) {
                            dp[0] = sp[2];
                            dp[1] = sp[1];
                            dp[2] = sp[0];
                        }
                    }
                    PixelFormat::Rgbx | PixelFormat::Rgba => {
                        for (sp, dp) in srow.chunks_exact(4).zip(drow.chunks_exact_mut(3)) {
                            dp[0] = sp[0];
                            dp[1] = sp[1];
                            dp[2] = sp[2];
                        }
                    }
                    _ => {
                        for (sp, dp) in srow.chunks_exact(4).zip(drow.chunks_exact_mut(3)) {
                            dp.copy_from_slice(&fmt.read_rgb(sp));
                        }
                    }
                }
            }
        } else {
            let ratio_x = (sw as f64) / (cap.width * max_scale);
            let ratio_y = (sh as f64) / (cap.height * max_scale);
            let origin_x = (cap.x - sel.x) * max_scale;
            let origin_y = (cap.y - sel.y) * max_scale;
            resample_catmull_rom(
                pixels,
                sw as usize,
                sh as usize,
                fmt,
                y_invert,
                &mut rgb,
                out_w as usize,
                dx0,
                dy0,
                dx1,
                dy1,
                origin_x,
                origin_y,
                ratio_x,
                ratio_y,
            );
        }
    }

    Ok((out_w, out_h, rgb))
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{Rgb, RgbImage, imageops};

    fn legacy_frame_window(window: &RgbImage) -> RgbImage {
        let (w, h) = window.dimensions();
        let width = w + 2 * WINDOW_PADDING as u32;
        let height = h + 2 * WINDOW_PADDING as u32;
        let mut framed = RgbImage::from_pixel(width, height, Rgb([255; 3]));
        imageops::replace(
            &mut framed,
            window,
            WINDOW_PADDING.try_into().unwrap(),
            WINDOW_PADDING.try_into().unwrap(),
        );
        let radius = WINDOW_RADIUS.min(w / 2).min(h / 2);
        for y in 0..radius {
            for x in 0..radius {
                let dx = (radius - x) as f32 - 0.5;
                let dy = (radius - y) as f32 - 0.5;
                let coverage = (radius as f32 + 0.5 - dx.hypot(dy)).clamp(0., 1.);
                for (cx, cy) in [
                    (x, y),
                    (w - 1 - x, y),
                    (x, h - 1 - y),
                    (w - 1 - x, h - 1 - y),
                ] {
                    let pixel = framed.get_pixel_mut(WINDOW_PADDING as u32 + cx, WINDOW_PADDING as u32 + cy);
                    for channel in &mut pixel.0 {
                        *channel = (255. - f32::from(255 - *channel) * coverage).round() as u8;
                    }
                }
            }
        }
        framed
    }

    #[test]
    fn frame_window_raw_is_byte_identical_to_legacy() {
        let (w, h) = (64u32, 48u32);
        let mut rgb = RgbImage::new(w, h);
        let mut bgrx = vec![0u8; (w * h * 4) as usize];
        let mut rgbx = vec![0u8; (w * h * 4) as usize];
        for y in 0..h {
            for x in 0..w {
                let r = ((x * 7 + y * 3) % 256) as u8;
                let g = ((x * 5 + y * 11) % 256) as u8;
                let b = ((x * 13 + y * 2) % 256) as u8;
                rgb.put_pixel(x, y, Rgb([r, g, b]));
                let i = (y * w + x) as usize * 4;
                bgrx[i..i + 4].copy_from_slice(&[b, g, r, 255]);
                rgbx[i..i + 4].copy_from_slice(&[r, g, b, 255]);
            }
        }
        let expected = legacy_frame_window(&rgb);
        for (raw, fmt) in [(&bgrx, PixelFormat::Bgrx), (&rgbx, PixelFormat::Rgbx)] {
            let (fw, fh, actual) = frame_window_raw(raw, w, h, (w * 4) as usize, fmt, false).unwrap();
            assert_eq!((fw, fh), expected.dimensions());
            assert_eq!(actual, expected.as_raw().as_slice());
        }
    }

    #[test]
    fn bmp_header_round_trips_and_samples_exact_pixels() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("test.bmp");
        let (w, h) = (8u32, 6u32);
        for (fmt, y_invert) in [
            (PixelFormat::Bgrx, false),
            (PixelFormat::Bgrx, true),
            (PixelFormat::Rgbx, false),
        ] {
            let mut data = vec![0u8; BMP_HEADER_LEN + (w * h * 4) as usize];
            let mut hdr = [0u8; BMP_HEADER_LEN];
            write_bmp_header(&mut hdr, w, h, fmt, y_invert);
            data[..BMP_HEADER_LEN].copy_from_slice(&hdr);
            for y in 0..h {
                for x in 0..w {
                    let sy = if y_invert { h - 1 - y } else { y };
                    let idx = BMP_HEADER_LEN + ((sy * w + x) as usize) * 4;
                    let r = (x * 20 + 10) as u8;
                    let g = (y * 30 + 5) as u8;
                    let b = ((x + y) * 15) as u8;
                    match fmt {
                        PixelFormat::Bgrx => data[idx..idx + 4].copy_from_slice(&[b, g, r, 255]),
                        PixelFormat::Rgbx => data[idx..idx + 4].copy_from_slice(&[r, g, b, 255]),
                        _ => unreachable!(),
                    }
                }
            }
            fs::write(&path, &data).unwrap();
            for y in 0..h {
                for x in 0..w {
                    let px = sample_bmp_pixel(&path, x, y).unwrap();
                    assert_eq!(px, [(x * 20 + 10) as u8, (y * 30 + 5) as u8, ((x + y) * 15) as u8]);
                }
            }
        }
    }

    #[test]
    fn encode_png_fast_decodes_byte_identical() {
        let (w, h) = (32u32, 24u32);
        let rgb: Vec<u8> = (0..(w * h * 3) as usize).map(|i| (i * 19 % 251) as u8).collect();
        let encoded = encode_png_fast(&rgb, w, h).unwrap();
        let decoded = image::load_from_memory(&encoded).unwrap().into_rgb8();
        assert_eq!(decoded.dimensions(), (w, h));
        assert_eq!(decoded.as_raw().as_slice(), rgb.as_slice());
    }

    #[test]
    fn crop_region_composites_single_and_multi_output_with_cursor() {
        let dir = tempfile::tempdir().unwrap();
        let write_solid_bmp = |name: &str, w: u32, h: u32, rgb: [u8; 3]| -> PathBuf {
            let p = dir.path().join(name);
            let mut data = vec![0u8; BMP_HEADER_LEN + (w * h * 4) as usize];
            let mut hdr = [0u8; BMP_HEADER_LEN];
            write_bmp_header(&mut hdr, w, h, PixelFormat::Bgrx, false);
            data[..BMP_HEADER_LEN].copy_from_slice(&hdr);
            for px in data[BMP_HEADER_LEN..].chunks_exact_mut(4) {
                px.copy_from_slice(&[rgb[2], rgb[1], rgb[0], 255]);
            }
            fs::write(&p, &data).unwrap();
            p
        };
        let left_path = write_solid_bmp("left.bmp", 10, 10, [10, 20, 30]);
        let left_cursor_path = dir.path().join("left-cursor.bmp");
        {
            let mut data = fs::read(&left_path).unwrap();
            for y in 2..4usize {
                for x in 6..8usize {
                    let i = BMP_HEADER_LEN + (y * 10 + x) * 4;
                    data[i..i + 4].copy_from_slice(&[0, 0, 255, 255]);
                }
            }
            fs::write(&left_cursor_path, &data).unwrap();
        }
        let right_path = write_solid_bmp("right.bmp", 10, 10, [100, 110, 120]);
        let mut monitors = vec![
            MonitorSpec {
                name: "DP-1".into(),
                x: 0.,
                y: 0.,
                width: 10.,
                height: 10.,
                physical_width: 0.,
                physical_height: 0.,
                scale: 1.,
                transform: 0,
                focused: true,
                capture: CaptureRect { x: 0., y: 0., width: 10., height: 10., scale: 1. },
            },
            MonitorSpec {
                name: "DP-2".into(),
                x: 10.,
                y: 0.,
                width: 10.,
                height: 10.,
                physical_width: 0.,
                physical_height: 0.,
                scale: 1.,
                transform: 0,
                focused: false,
                capture: CaptureRect { x: 10., y: 0., width: 10., height: 10., scale: 1. },
            },
        ];
        apply_capture_layout(&mut monitors);
        let outputs = vec![
            CapturedOutput {
                monitor: monitors[0].clone(),
                plain_path: left_path,
                cursor_path: Some(left_cursor_path),
            },
            CapturedOutput {
                monitor: monitors[1].clone(),
                plain_path: right_path,
                cursor_path: None,
            },
        ];
        let sel = LogicalRect { x: 5., y: 0., width: 10., height: 6. };
        let (w, h, no_cur) = crop_region_from_outputs(&outputs, sel, false).unwrap();
        assert_eq!((w, h), (10, 6));
        assert_eq!(&no_cur[0..3], &[10, 20, 30]);
        assert_eq!(&no_cur[5 * 3..6 * 3], &[100, 110, 120]);
        assert_eq!(&no_cur[(2 * 10 + 1) * 3..(2 * 10 + 2) * 3], &[10, 20, 30]);

        let (_, _, with_cur) = crop_region_from_outputs(&outputs, sel, true).unwrap();
        assert_eq!(&with_cur[(2 * 10 + 1) * 3..(2 * 10 + 2) * 3], &[255, 0, 0]);
        assert_eq!(&with_cur[(3 * 10 + 2) * 3..(3 * 10 + 3) * 3], &[255, 0, 0]);
        assert_eq!(&with_cur[5 * 3..6 * 3], &[100, 110, 120]);
    }

    #[test]
    fn apply_capture_layout_aligns_physically_equal_stacked_monitors() {
        let mut monitors = vec![
            MonitorSpec {
                name: "DP-3".into(),
                x: 0.,
                y: 1080.,
                width: 2560.,
                height: 1440.,
                physical_width: 600.,
                physical_height: 340.,
                scale: 1.,
                transform: 0,
                focused: false,
                capture: CaptureRect { x: 0., y: 1080., width: 2560., height: 1440., scale: 1. },
            },
            MonitorSpec {
                name: "HDMI-A-1".into(),
                x: 320.,
                y: 0.,
                width: 1920.,
                height: 1080.,
                physical_width: 600.,
                physical_height: 340.,
                scale: 1.,
                transform: 0,
                focused: true,
                capture: CaptureRect { x: 320., y: 0., width: 1920., height: 1080., scale: 1. },
            },
        ];
        apply_capture_layout(&mut monitors);

        assert_eq!(monitors[1].capture.x, 0.);
        assert_eq!(monitors[1].capture.y, 0.);
        assert_eq!(monitors[1].capture.width, 2560.);
        assert_eq!(monitors[1].capture.height, 1440.);
        assert!((monitors[1].capture.scale - 0.75).abs() < 1e-9);

        assert_eq!(monitors[0].capture.x, 0.);
        assert_eq!(monitors[0].capture.y, 1440.);
        assert_eq!(monitors[0].capture.width, 2560.);
        assert_eq!(monitors[0].capture.height, 1440.);
        assert!((monitors[0].capture.scale - 1.0).abs() < 1e-9);
    }

    #[test]
    fn apply_capture_layout_aligns_side_by_side_and_preserves_single_monitor() {
        let mut side_by_side = vec![
            MonitorSpec {
                name: "HDMI-A-1".into(),
                x: 0.,
                y: 180.,
                width: 1920.,
                height: 1080.,
                physical_width: 600.,
                physical_height: 340.,
                scale: 1.,
                transform: 0,
                focused: false,
                capture: CaptureRect { x: 0., y: 180., width: 1920., height: 1080., scale: 1. },
            },
            MonitorSpec {
                name: "DP-3".into(),
                x: 1920.,
                y: 0.,
                width: 2560.,
                height: 1440.,
                physical_width: 600.,
                physical_height: 340.,
                scale: 1.,
                transform: 0,
                focused: true,
                capture: CaptureRect { x: 1920., y: 0., width: 2560., height: 1440., scale: 1. },
            },
        ];
        apply_capture_layout(&mut side_by_side);
        assert_eq!(side_by_side[0].capture, CaptureRect { x: 0., y: 0., width: 2560., height: 1440., scale: 0.75 });
        assert_eq!(side_by_side[1].capture, CaptureRect { x: 2560., y: 0., width: 2560., height: 1440., scale: 1.0 });

        let mut single = vec![side_by_side[0].clone()];
        apply_capture_layout(&mut single);
        assert_eq!(single[0].capture, CaptureRect { x: 0., y: 180., width: 1920., height: 1080., scale: 1.0 });
    }

    #[test]
    fn crop_region_equalizes_two_monitors_and_keeps_solo_monitor_native() {
        let dir = tempfile::tempdir().unwrap();
        let write_solid_bmp = |name: &str, w: u32, h: u32, rgb: [u8; 3]| -> PathBuf {
            let p = dir.path().join(name);
            let mut data = vec![0u8; BMP_HEADER_LEN + (w * h * 4) as usize];
            let mut hdr = [0u8; BMP_HEADER_LEN];
            write_bmp_header(&mut hdr, w, h, PixelFormat::Bgrx, false);
            data[..BMP_HEADER_LEN].copy_from_slice(&hdr);
            for px in data[BMP_HEADER_LEN..].chunks_exact_mut(4) {
                px.copy_from_slice(&[rgb[2], rgb[1], rgb[0], 255]);
            }
            fs::write(&p, &data).unwrap();
            p
        };
        let top_path = write_solid_bmp("top.bmp", 12, 9, [20, 40, 200]);
        let bottom_path = write_solid_bmp("bottom.bmp", 16, 12, [200, 50, 30]);
        let mut monitors = vec![
            MonitorSpec {
                name: "DP-3".into(),
                x: 0.,
                y: 9.,
                width: 16.,
                height: 12.,
                physical_width: 600.,
                physical_height: 340.,
                scale: 1.,
                transform: 0,
                focused: false,
                capture: CaptureRect { x: 0., y: 9., width: 16., height: 12., scale: 1. },
            },
            MonitorSpec {
                name: "HDMI-A-1".into(),
                x: 2.,
                y: 0.,
                width: 12.,
                height: 9.,
                physical_width: 600.,
                physical_height: 340.,
                scale: 1.,
                transform: 0,
                focused: true,
                capture: CaptureRect { x: 2., y: 0., width: 12., height: 9., scale: 1. },
            },
        ];
        apply_capture_layout(&mut monitors);
        let outputs = vec![
            CapturedOutput {
                monitor: monitors[0].clone(),
                plain_path: bottom_path,
                cursor_path: None,
            },
            CapturedOutput {
                monitor: monitors[1].clone(),
                plain_path: top_path,
                cursor_path: None,
            },
        ];

        let (both_w, both_h, both_rgb) = crop_region_from_outputs(
            &outputs,
            LogicalRect { x: 0., y: 0., width: 16., height: 24. },
            false,
        )
        .unwrap();
        assert_eq!((both_w, both_h), (16, 24));
        for y in 0..12usize {
            for x in 0..16usize {
                let i = (y * 16 + x) * 3;
                assert_eq!(&both_rgb[i..i + 3], &[20, 40, 200], "top pixel ({x},{y})");
            }
        }
        for y in 12..24usize {
            for x in 0..16usize {
                let i = (y * 16 + x) * 3;
                assert_eq!(&both_rgb[i..i + 3], &[200, 50, 30], "bottom pixel ({x},{y})");
            }
        }

        let (solo_w, solo_h, solo_rgb) = crop_region_from_outputs(
            &outputs,
            LogicalRect { x: 0., y: 0., width: 16., height: 12. },
            false,
        )
        .unwrap();
        assert_eq!((solo_w, solo_h), (12, 9));
        assert!(solo_rgb.chunks_exact(3).all(|p| p == [20, 40, 200]));
    }

    #[test]
    fn monitor_needs_cursor_selects_overlapping_and_seam_monitors() {
        let bottom = MonitorSpec {
            name: "DP-3".into(),
            x: 0.,
            y: 1080.,
            width: 2560.,
            height: 1440.,
            physical_width: 600.,
            physical_height: 340.,
            scale: 1.,
            transform: 0,
            focused: true,
            capture: CaptureRect { x: 0., y: 1080., width: 2560., height: 1440., scale: 1. },
        };
        let top = MonitorSpec {
            name: "HDMI-A-1".into(),
            x: 320.,
            y: 0.,
            width: 1920.,
            height: 1080.,
            physical_width: 600.,
            physical_height: 340.,
            scale: 1.,
            transform: 0,
            focused: false,
            capture: CaptureRect { x: 320., y: 0., width: 1920., height: 1080., scale: 1. },
        };
        assert!(monitor_needs_cursor(&bottom, Some((1280., 1800.))));
        assert!(!monitor_needs_cursor(&top, Some((1280., 1800.))));

        assert!(monitor_needs_cursor(&bottom, Some((1000., 1082.))));
        assert!(monitor_needs_cursor(&top, Some((1000., 1082.))));

        assert!(monitor_needs_cursor(&bottom, None));
        assert!(monitor_needs_cursor(&top, None));
    }

    #[test]
    #[ignore]
    fn wayland_capture_outputs_renders_cursor_when_enabled() {
        let mut capturer = WaylandCapturer::connect(false).expect("connect to Wayland");
        assert!(!capturer.state.outputs.is_empty(), "expected at least one Wayland output");
        let monitors: Vec<MonitorSpec> = capturer
            .state
            .outputs
            .iter()
            .map(|o| MonitorSpec {
                name: o.name.clone(),
                x: 0.,
                y: 0.,
                width: 800.,
                height: 600.,
                physical_width: 0.,
                physical_height: 0.,
                scale: 1.,
                transform: o.transform,
                focused: true,
                capture: CaptureRect { x: 0., y: 0., width: 800., height: 600., scale: 1. },
            })
            .collect();
        let dir = tempfile::tempdir().unwrap();
        let sel = LogicalRect { x: 180., y: 130., width: 64., height: 64. };

        let plain_only = capturer
            .capture_outputs(&monitors, dir.path(), false, None)
            .expect("plain capture_outputs");
        assert_eq!(plain_only.len(), 1);
        assert!(plain_only[0].cursor_path.is_none());
        let (w0, h0, plain_rgb) = crop_region_from_outputs(&plain_only, sel, false).unwrap();
        assert_eq!((w0, h0), (64, 64));
        let plain_non_bg = plain_rgb
            .chunks_exact(3)
            .filter(|p| *p != [0x20, 0x30, 0x40])
            .count();
        assert_eq!(plain_non_bg, 0, "plain capture unexpectedly contained cursor pixels");

        let with_cur_dir = tempfile::tempdir().unwrap();
        let captured = capturer
            .capture_outputs(&monitors, with_cur_dir.path(), true, Some((200., 150.)))
            .expect("cursor capture_outputs");
        assert_eq!(captured.len(), 1);
        assert!(captured[0].cursor_path.is_some(), "cursor_path missing");
        let (w1, h1, with_cursor) = crop_region_from_outputs(&captured, sel, true).unwrap();
        assert_eq!((w1, h1), (64, 64));
        let diff_pixels = plain_rgb
            .chunks_exact(3)
            .zip(with_cursor.chunks_exact(3))
            .filter(|(a, b)| a != b)
            .count();
        assert!(diff_pixels > 50, "expected visible cursor pixels, found only {diff_pixels}");
        eprintln!("E2E cursor crop verified: {diff_pixels} cursor pixels in 64x64 patch");
    }
}
