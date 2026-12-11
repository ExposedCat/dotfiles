-- Application windows and shell layers.
-- BEGIN dotfiles-portals
hl.window_rule({
    name = "desktop-portal-dialogs",
    match = { class = "org.quickshell", title = "^Desktop portal:.*$" },
    float = true,
    center = true,
    no_anim = true,
})
-- END dotfiles-portals
-- Blur only the pill's painted pixels; the surrounding native surface is clear.
hl.layer_rule({
    name = "floating-pill-glass",
    match = { namespace = "^dotfiles-(bar|clipboard)$" },
    blur = true,
    ignore_alpha = 0.2,
    no_anim = true,
})
hl.layer_rule({
    name = "static-screen-corners",
    match = { namespace = "^dotfiles-screen-corners$" },
    no_anim = true,
})

-- Capture tools must appear immediately, with no layer fade.
hl.layer_rule({
    name = "instant-capture-overlays",
    match = { namespace = "^dotfiles-(capture(-warmup)?|record-shade|color-picker)$" },
    no_anim = true,
})

-- Keep compositor blur opt-in for shell layers and portal dialogs. Ordinary
-- windows with transparent CSD or drop-shadow gutters should not blur behind
-- their bounding box.
hl.window_rule({
    name = "no-window-blur",
    match = { class = "negative:^org\\.quickshell$" },
    no_blur = true,
})

-- Match the pill's glass blur, excluding the clear area around each banner.
-- The banner items own their horizontal entrance/exit motion.
hl.layer_rule({
    name = "notification-banner-motion",
    match = { namespace = "^dotfiles-notifications$" },
    blur = true,
    ignore_alpha = 0.2,
    no_anim = true,
})

-- BEGIN dotfiles-steam-notifications
-- Steam uses its own Xwayland windows for desktop toasts. Place them using
-- monitor-local dimensions so stacked/mixed-resolution displays do not offset them.
-- Silent placement keeps the active monitor and pointer where they are.
hl.window_rule({
    name = "steam-desktop-notifications",
    match = {
        class = "^(steam|Steam)$",
        title = "^notificationtoasts_[0-9]+_desktop$",
    },
    float = true,
    monitor = "desc:HP Inc. OMEN 27i IPS 6CM1290P75 silent",
    move = { "monitor_w - window_w - 12", "monitor_h - window_h - 12" },
    pin = true,
    no_initial_focus = true,
    focus_on_activate = false,
    no_anim = true,
})
-- END dotfiles-steam-notifications

-- Wargaming Game Center uses floating Xwayland Qt TrayBalloon popups for
-- desktop toasts (e.g. install/update finished). Place them like Steam toasts.
hl.window_rule({
    name = "wgc-desktop-notifications",
    match = {
        initial_class = "^steam_app_3016445442$",
        initial_title = "^(|wgc|Wargaming\\.net Game Center)$",
        xwayland = true,
        float = true,
    },
    float = true,
    monitor = "desc:HP Inc. OMEN 27i IPS 6CM1290P75 silent",
    move = { "monitor_w - window_w - 12", "monitor_h - window_h - 12" },
    pin = true,
    no_initial_focus = true,
    focus_on_activate = false,
    no_anim = true,
})

local telegramClass = "^(org\\.telegram\\.desktop|telegram-desktop|TelegramDesktop)$"
local telegramViewer = "^(Media viewer|Просмотр медиа)$"

hl.window_rule({
    -- Keep ordinary app maximize requests from disrupting the tiled layout.
    -- Telegram's media viewer has its own fullscreen policy below.
    name  = "suppress-maximize-events",
    match = { class = "negative:" .. telegramClass },
    suppress_event = "maximize",
})
hl.window_rule({
    name = "suppress-telegram-main-maximize",
    match = { class = telegramClass, title = "negative:" .. telegramViewer },
    suppress_event = "maximize",
})

hl.window_rule({
    name = "telegram-media-viewer",
    match = { class = telegramClass, title = telegramViewer },
    float = true,
    -- Telegram clears its windowed-mode flag on a maximized configure, but not
    -- on a forced fullscreen configure. That flag disables click-to-close.
    -- Keep the monitor covered while giving Telegram its normal preview state.
    fullscreen_state = "2 1",
    sync_fullscreen = false,
    no_anim = true,
    -- Open fullscreen immediately, without a floating-size or pop-in transition.
    -- Ignore Qt's remembered output and maximize requests on the way to fullscreen.
    suppress_event = "maximize fullscreenoutput",
})

-- Telegram's Wayland Mini Apps run in a frameless GTK4/WebKitGTK -webviewhelper
-- window whose HTML shell keeps a 14/12/14/16 px drop-shadow gutter unless the
-- client is told it is fullscreen. Hyprland ignores the xdg_surface geometry
-- origin, which shifts content down-right and clips the opposite edges.
local telegramMiniAppTag = "telegram-mini-app"

local function isTelegramMiniApp(window)
    if window.xwayland or window.pid <= 0 then return false end
    local cmdline = io.open("/proc/" .. window.pid .. "/cmdline", "rb")
    if not cmdline then return false end
    local raw = cmdline:read("*a")
    cmdline:close()
    return raw ~= nil and raw:find("\0-webviewhelper\0", 1, true) ~= nil
end

local function applyTelegramMiniAppState(window)
    if not window or not isTelegramMiniApp(window) then return end
    hl.dispatch(hl.dsp.window.tag({ window = window, tag = "+" .. telegramMiniAppTag }))
    if window.fullscreen_client ~= 2 then
        hl.dispatch(hl.dsp.window.fullscreen_state({
            internal = window.fullscreen,
            client = 2,
            action = "set",
            window = window,
        }))
    end
end

hl.window_rule({
    name = "telegram-mini-apps",
    match = { tag = telegramMiniAppTag },
    sync_fullscreen = false,
    suppress_event = "fullscreen",
})
hl.on("window.open", applyTelegramMiniAppState)
for _, window in ipairs(hl.get_windows()) do applyTelegramMiniAppState(window) end

-- Telegram's PiP window locks its Wayland buffer to the video's aspect ratio
-- inside PipPanel::handleWaylandResize, while Hyprland ignores xdg_surface
-- geometry shrinks. Lock resize proportions on the compositor side so dragging
-- an edge or corner never leaves a dead empty region below or beside the video.
hl.window_rule({
    name = "telegram-pip",
    match = {
        class = telegramClass,
        title = "^TelegramDesktop$",
        float = true,
    },
    keep_aspect_ratio = true,
    rounding = 0,
})

hl.window_rule({
    -- Fix some dragging issues with XWayland
    name  = "fix-xwayland-drags",
    match = {
        class      = "^$",
        title      = "^$",
        xwayland   = true,
        float      = true,
        fullscreen = false,
        pin        = false,
    },

    no_focus = true,
})

-- xembedsniproxy bridges legacy XEmbed tray icons (Wine/Proton apps such as
-- Wargaming Game Center) to the SNI tray. Each icon keeps a mapped 32x32
-- Xwayland container that KWin hides through _NET_WM_WINDOW_OPACITY, which
-- Hyprland ignores, so it shows up as a black square in a monitor corner.
-- Park it on a hidden special workspace so it stays mapped for click forwarding
-- without pinning normal workspaces alive or getting reassigned across monitors.
local xembedTag = "xembed-sni"
local xembedWorkspace = "special:xembed-sni"

local function isXembedContainer(window)
    if not window.xwayland or window.class ~= "" or window.title ~= "" then return false end
    local comm = io.open("/proc/" .. window.pid .. "/comm")
    if not comm then return false end
    local name = comm:read("l")
    comm:close()
    return name == "xembedsniproxy"
end

local function parkXembedContainer(window)
    if not window or not isXembedContainer(window) then return end
    hl.dispatch(hl.dsp.window.tag({ window = window, tag = "+" .. xembedTag }))
    if not window.workspace or window.workspace.addressable_name ~= xembedWorkspace then
        hl.dispatch(hl.dsp.window.move({ window = window, workspace = xembedWorkspace, follow = false }))
    end
end

hl.window_rule({
    name = "hide-xembed-sni-containers",
    match = { tag = xembedTag },
    opacity = "0 override 0 override 0 override",
    no_blur = true,
    no_shadow = true,
    no_dim = true,
    no_anim = true,
    no_initial_focus = true,
    border_size = 0,
})
hl.on("window.open", parkXembedContainer)
hl.on("window.move_to_workspace", parkXembedContainer)
for _, window in ipairs(hl.get_windows()) do parkXembedContainer(window) end

-- Layer rules also return a handle.
-- local overlayLayerRule = hl.layer_rule({
--     name  = "no-anim-overlay",
--     match = { namespace = "^my-overlay$" },
--     no_anim = true,
-- })
-- overlayLayerRule:set_enabled(false)
