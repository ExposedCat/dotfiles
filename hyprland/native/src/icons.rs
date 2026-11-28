use crate::util::{home, xdg};
use gio::prelude::*;
use std::{
    collections::{HashMap, HashSet, VecDeque},
    env, fs,
    path::{Path, PathBuf},
};

const TARGET_SIZE: u32 = 64;
const EXTENSIONS: &[&str] = &["svg", "png", "xpm"];

#[derive(Clone, Copy, PartialEq, Eq)]
enum DirType {
    Fixed,
    Scalable,
    Threshold,
}

#[derive(Clone)]
struct DirSpec {
    size: u32,
    scale: u32,
    min_size: Option<u32>,
    max_size: Option<u32>,
    threshold: u32,
    kind: DirType,
    context: String,
}

impl Default for DirSpec {
    fn default() -> Self {
        Self {
            size: 48,
            scale: 1,
            min_size: None,
            max_size: None,
            threshold: 2,
            kind: DirType::Threshold,
            context: String::new(),
        }
    }
}

struct ThemeEntry {
    dirs: Vec<PathBuf>,
}

/// Resolves Freedesktop themed and file icons directly from the filesystem so
/// long-lived shells never get stuck on stale mmapped `icon-theme.cache` files.
pub struct IconResolver {
    themes: Vec<ThemeEntry>,
    pixmap_dirs: Vec<PathBuf>,
}

impl IconResolver {
    pub fn from_environment() -> Self {
        let theme = active_theme();
        let (icon_dirs, pixmap_dirs) = search_dirs();
        Self::new(&theme, icon_dirs, pixmap_dirs)
    }

    pub fn new(theme: &str, icon_dirs: Vec<PathBuf>, pixmap_dirs: Vec<PathBuf>) -> Self {
        let mut themes = Vec::new();
        let mut visited = HashSet::new();
        let mut queue = VecDeque::new();
        if !theme.trim().is_empty() {
            queue.push_back(theme.trim().to_string());
        }
        queue.push_back("hicolor".to_string());

        while let Some(name) = queue.pop_front() {
            if name.is_empty() || !visited.insert(name.clone()) {
                continue;
            }
            let (entry, inherits) = load_theme(&name, &icon_dirs);
            for parent in inherits {
                if !visited.contains(&parent) {
                    queue.push_back(parent);
                }
            }
            if !entry.dirs.is_empty() {
                themes.push(entry);
            }
        }

        let pixmap_dirs = pixmap_dirs.into_iter().filter(|d| d.is_dir()).collect();
        Self {
            themes,
            pixmap_dirs,
        }
    }

    pub fn resolve_name(&self, name: &str) -> Option<PathBuf> {
        let name = name.trim();
        if name.is_empty() {
            return None;
        }
        if Path::new(name).is_absolute() {
            let path = PathBuf::from(name);
            return path.is_file().then_some(path);
        }

        let stem = strip_icon_extension(name);
        for theme in &self.themes {
            for dir in &theme.dirs {
                if let Some(found) = probe_dir(dir, stem, name) {
                    return Some(found);
                }
            }
        }
        for dir in &self.pixmap_dirs {
            if let Some(found) = probe_dir(dir, stem, name) {
                return Some(found);
            }
        }
        None
    }

    pub fn resolve_gio_icon(&self, icon: Option<&gio::Icon>) -> String {
        let Some(icon) = icon else {
            return String::new();
        };
        if let Some(file) = icon.downcast_ref::<gio::FileIcon>() {
            return file
                .file()
                .path()
                .filter(|p| p.is_file())
                .map(|p| file_uri(&p))
                .unwrap_or_default();
        }
        if let Some(themed) = icon.downcast_ref::<gio::ThemedIcon>() {
            let names = themed.names();
            for name in &names {
                if let Some(path) = self.resolve_name(name.as_str()) {
                    return file_uri(&path);
                }
            }
            return names
                .first()
                .map(|n| n.to_string())
                .filter(|n| !Path::new(n).is_absolute())
                .unwrap_or_default();
        }
        let raw = icon.to_string().map(|s| s.to_string()).unwrap_or_default();
        if let Some(path) = self.resolve_name(&raw) {
            return file_uri(&path);
        }
        if Path::new(&raw).is_absolute() {
            String::new()
        } else {
            raw
        }
    }
}

fn active_theme() -> String {
    let available = gio::SettingsSchemaSource::default()
        .and_then(|source| source.lookup("org.gnome.desktop.interface", true))
        .is_some();
    if available {
        let theme = gio::Settings::new("org.gnome.desktop.interface").string("icon-theme");
        if !theme.trim().is_empty() {
            return theme.to_string();
        }
    }
    "hicolor".to_string()
}

fn push_unique(list: &mut Vec<PathBuf>, seen: &mut HashSet<PathBuf>, path: PathBuf) {
    if seen.insert(path.clone()) {
        list.push(path);
    }
}

fn search_dirs() -> (Vec<PathBuf>, Vec<PathBuf>) {
    let mut icon_dirs = Vec::new();
    let mut icon_seen = HashSet::new();
    let mut pixmap_dirs = Vec::new();
    let mut pixmap_seen = HashSet::new();

    let legacy_icons = home().join(".icons");
    let data_home = xdg("XDG_DATA_HOME", ".local/share");
    let user_icons = data_home.join("icons");

    push_unique(&mut icon_dirs, &mut icon_seen, legacy_icons.clone());
    push_unique(&mut icon_dirs, &mut icon_seen, user_icons.clone());

    push_unique(&mut pixmap_dirs, &mut pixmap_seen, legacy_icons);
    push_unique(&mut pixmap_dirs, &mut pixmap_seen, user_icons);
    push_unique(&mut pixmap_dirs, &mut pixmap_seen, data_home.join("pixmaps"));

    let data_dirs = env::var_os("XDG_DATA_DIRS")
        .filter(|v| !v.is_empty())
        .map(|v| env::split_paths(&v).collect::<Vec<_>>())
        .unwrap_or_else(|| {
            vec![
                PathBuf::from("/usr/local/share"),
                PathBuf::from("/usr/share"),
            ]
        });

    for dir in data_dirs {
        if dir.as_os_str().is_empty() {
            continue;
        }
        push_unique(&mut icon_dirs, &mut icon_seen, dir.join("icons"));
        push_unique(&mut pixmap_dirs, &mut pixmap_seen, dir.join("pixmaps"));
    }
    push_unique(
        &mut pixmap_dirs,
        &mut pixmap_seen,
        PathBuf::from("/usr/share/pixmaps"),
    );

    (icon_dirs, pixmap_dirs)
}

fn load_theme(name: &str, icon_dirs: &[PathBuf]) -> (ThemeEntry, Vec<String>) {
    let mut inherits = Vec::new();
    let mut inherit_seen = HashSet::new();
    let mut declared_dirs = Vec::new();
    let mut declared_seen = HashSet::new();
    let mut specs: HashMap<String, DirSpec> = HashMap::new();
    let mut theme_roots = Vec::new();

    for (base_idx, base) in icon_dirs.iter().enumerate() {
        let theme_root = base.join(name);
        if !theme_root.is_dir() {
            continue;
        }
        theme_roots.push((base_idx, theme_root.clone()));
        let index = theme_root.join("index.theme");
        if let Ok(text) = fs::read_to_string(&index) {
            parse_index(
                &text,
                &mut inherits,
                &mut inherit_seen,
                &mut declared_dirs,
                &mut declared_seen,
                &mut specs,
            );
        }
    }

    let mut ranked = Vec::new();
    let mut path_seen = HashSet::new();
    for (base_idx, theme_root) in theme_roots {
        for subdir in &declared_dirs {
            let path = theme_root.join(subdir);
            if !path.is_dir() || !path_seen.insert(path.clone()) {
                continue;
            }
            let spec = specs.get(subdir).cloned().unwrap_or_default();
            let key = dir_rank(subdir, &spec, base_idx);
            ranked.push((key, path));
        }
    }
    ranked.sort_by_key(|(key, _)| *key);
    let dirs = ranked.into_iter().map(|(_, path)| path).collect();
    (ThemeEntry { dirs }, inherits)
}

fn parse_index(
    text: &str,
    inherits: &mut Vec<String>,
    inherit_seen: &mut HashSet<String>,
    declared_dirs: &mut Vec<String>,
    declared_seen: &mut HashSet<String>,
    specs: &mut HashMap<String, DirSpec>,
) {
    let mut section = String::new();
    for raw in text.lines() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            section = line[1..line.len() - 1].trim().to_string();
            continue;
        }
        let Some((key, value)) = line.split_once('=') else {
            continue;
        };
        let key = key.trim();
        let value = value.trim();
        if section == "Icon Theme" {
            match key {
                "Inherits" => {
                    for parent in value.split(',').map(str::trim).filter(|s| !s.is_empty()) {
                        if inherit_seen.insert(parent.to_string()) {
                            inherits.push(parent.to_string());
                        }
                    }
                }
                "Directories" | "ScaledDirectories" => {
                    for dir in value.split(',').map(str::trim).filter(|s| !s.is_empty()) {
                        if declared_seen.insert(dir.to_string()) {
                            declared_dirs.push(dir.to_string());
                        }
                    }
                }
                _ => {}
            }
        } else if !section.is_empty() {
            let spec = specs.entry(section.clone()).or_default();
            match key {
                "Size" => {
                    if let Ok(v) = value.parse() {
                        spec.size = v;
                    }
                }
                "Scale" => {
                    if let Ok(v) = value.parse() {
                        spec.scale = v;
                    }
                }
                "MinSize" => {
                    if let Ok(v) = value.parse() {
                        spec.min_size = Some(v);
                    }
                }
                "MaxSize" => {
                    if let Ok(v) = value.parse() {
                        spec.max_size = Some(v);
                    }
                }
                "Threshold" => {
                    if let Ok(v) = value.parse() {
                        spec.threshold = v;
                    }
                }
                "Type" => {
                    spec.kind = match value {
                        "Fixed" => DirType::Fixed,
                        "Scalable" => DirType::Scalable,
                        _ => DirType::Threshold,
                    };
                }
                "Context" => spec.context = value.to_string(),
                _ => {}
            }
        }
    }
}

fn dir_rank(subdir: &str, spec: &DirSpec, base_idx: usize) -> (u8, u8, u8, u32, u32, u8, usize) {
    let scale = spec.scale.max(1);
    let eff_size = spec.size.saturating_mul(scale);
    let eff_min = spec.min_size.unwrap_or(spec.size).saturating_mul(scale);
    let eff_max = spec.max_size.unwrap_or(spec.size).saturating_mul(scale);
    let eff_threshold = spec.threshold.saturating_mul(scale);

    let (size_bucket, size_distance) = match spec.kind {
        DirType::Scalable => {
            if eff_min <= TARGET_SIZE && TARGET_SIZE <= eff_max {
                (0, 0)
            } else if eff_min > TARGET_SIZE {
                (1, eff_min - TARGET_SIZE)
            } else {
                (2, TARGET_SIZE - eff_max)
            }
        }
        DirType::Threshold => {
            let diff = eff_size.abs_diff(TARGET_SIZE);
            if diff <= eff_threshold {
                (0, diff)
            } else if eff_size > TARGET_SIZE {
                (1, eff_size - TARGET_SIZE)
            } else {
                (2, TARGET_SIZE - eff_size)
            }
        }
        DirType::Fixed => {
            if eff_size == TARGET_SIZE {
                (0, 0)
            } else if eff_size > TARGET_SIZE {
                (1, eff_size - TARGET_SIZE)
            } else {
                (2, TARGET_SIZE - eff_size)
            }
        }
    };

    let is_symbolic_dir = u8::from(
        subdir
            .split('/')
            .any(|part| part.eq_ignore_ascii_case("symbolic")),
    );
    let is_not_scalable_dir = u8::from(
        !subdir
            .split('/')
            .any(|part| part.eq_ignore_ascii_case("scalable")),
    );
    let is_not_apps = u8::from(
        !(spec.context.eq_ignore_ascii_case("Applications")
            || subdir.split('/').any(|part| part == "apps")),
    );
    (
        is_symbolic_dir,
        size_bucket,
        is_not_scalable_dir,
        size_distance,
        eff_size.abs_diff(TARGET_SIZE),
        is_not_apps,
        base_idx,
    )
}

fn strip_icon_extension(name: &str) -> &str {
    for ext in [".svg", ".png", ".xpm"] {
        if let Some(stem) = name.strip_suffix(ext)
            && !stem.is_empty()
        {
            return stem;
        }
    }
    name
}

fn probe_dir(dir: &Path, stem: &str, raw: &str) -> Option<PathBuf> {
    for ext in EXTENSIONS {
        let candidate = dir.join(format!("{stem}.{ext}"));
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    if stem != raw {
        let exact = dir.join(raw);
        if exact.is_file() {
            return Some(exact);
        }
    }
    None
}

fn file_uri(path: &Path) -> String {
    url::Url::from_file_path(path)
        .map(String::from)
        .unwrap_or_else(|_| path.to_string_lossy().into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(path: &Path, content: &[u8]) {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, content).unwrap();
    }

    #[test]
    fn resolves_newly_installed_icon_ignoring_stale_cache() {
        let tmp = tempfile::tempdir().unwrap();
        let hicolor = tmp.path().join("icons/hicolor");
        write(
            &hicolor.join("index.theme"),
            b"[Icon Theme]\nName=Hicolor\nDirectories=256x256/apps,scalable/apps\n\n[256x256/apps]\nSize=256\nContext=Applications\nType=Threshold\n\n[scalable/apps]\nSize=128\nMinSize=1\nMaxSize=512\nContext=Applications\nType=Scalable\n",
        );
        // Simulate a stale/empty GTK icon cache file next to newly exported icons.
        write(&hicolor.join("icon-theme.cache"), b"stale-cache");
        let svg = hicolor.join("scalable/apps/com.example.NewApp.svg");
        let png = hicolor.join("256x256/apps/com.example.NewApp.png");
        write(&svg, b"<svg/>");
        write(&png, b"png");

        let resolver = IconResolver::new("MissingTheme", vec![tmp.path().join("icons")], vec![]);
        assert_eq!(resolver.resolve_name("com.example.NewApp"), Some(svg));
    }

    #[test]
    fn respects_theme_inheritance_and_prefers_crisp_sizes() {
        let tmp = tempfile::tempdir().unwrap();
        let user_icons = tmp.path().join("user/icons");
        let sys_icons = tmp.path().join("sys/icons");

        write(
            &user_icons.join("Custom/index.theme"),
            b"[Icon Theme]\nName=Custom\nInherits=hicolor\nDirectories=apps/scalable\n\n[apps/scalable]\nSize=64\nMinSize=16\nMaxSize=512\nContext=Applications\nType=Scalable\n",
        );
        let themed = user_icons.join("Custom/apps/scalable/firefox.svg");
        write(&themed, b"<svg/>");

        write(
            &sys_icons.join("hicolor/index.theme"),
            b"[Icon Theme]\nName=Hicolor\nDirectories=16x16/apps,128x128/apps,512x512/apps\n\n[16x16/apps]\nSize=16\nContext=Applications\nType=Threshold\n\n[128x128/apps]\nSize=128\nContext=Applications\nType=Threshold\n\n[512x512/apps]\nSize=512\nContext=Applications\nType=Threshold\n",
        );
        write(&sys_icons.join("hicolor/128x128/apps/firefox.png"), b"png");
        write(&user_icons.join("hicolor/16x16/apps/app-png.png"), b"png");
        let best_png = user_icons.join("hicolor/512x512/apps/app-png.png");
        write(&best_png, b"png");

        let resolver = IconResolver::new("Custom", vec![user_icons, sys_icons], vec![]);
        assert_eq!(resolver.resolve_name("firefox"), Some(themed));
        assert_eq!(resolver.resolve_name("app-png"), Some(best_png));
    }

    #[test]
    fn falls_back_to_pixmaps_and_handles_missing_file_icons() {
        let tmp = tempfile::tempdir().unwrap();
        let pixmaps = tmp.path().join("pixmaps");
        let pix = pixmaps.join("legacy-app.png");
        write(&pix, b"png");

        let resolver = IconResolver::new("hicolor", vec![], vec![pixmaps]);
        assert_eq!(resolver.resolve_name("legacy-app.png"), Some(pix));

        let missing = gio::FileIcon::new(&gio::File::for_path(tmp.path().join("missing.png")));
        assert_eq!(resolver.resolve_gio_icon(Some(missing.upcast_ref())), "");
    }
}
