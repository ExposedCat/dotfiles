-- Games open fullscreen on a workspace of their own on the main monitor, at the
-- nearer end of its workspace list (the right end on a tie).
-- Rules tag game windows while they map, so placement happens before the
-- first frame and before Proton/SDL settles its window size. Later windows of a
-- running game (launcher -> game, splash -> main window) join its workspace.
local monitors = require("modules.monitors")
local workspaces = require("modules.workspaces")
local tag = "game"

local function pattern(class)
    return "^" .. class:gsub("[%^%$%(%)%.%[%]%*%+%-%?{}|\\]", "\\%0") .. "$"
end

local function nativeStatePath()
    local state = os.getenv("XDG_STATE_HOME")
    if not state or state == "" then
        local home = os.getenv("HOME")
        if not home or home == "" then return nil end
        state = home .. "/.local/state"
    end
    return state .. "/hypr-native-games.txt"
end

-- Tag native Linux Steam game classes before mapping so they never tile onto
-- the current workspace first (which can make SDL/Unity drop fullscreen).
local nativeRules = {}

local function saveNativeClasses()
    if not os.getenv("WAYLAND_DISPLAY") then return end
    local path = nativeStatePath()
    if not path then return end
    local classes = {}
    for class in pairs(nativeRules) do table.insert(classes, class) end
    table.sort(classes)
    local tmp = path .. ".tmp"
    local file = io.open(tmp, "w")
    if not file then return end
    for _, class in ipairs(classes) do file:write(class, "\n") end
    file:close()
    os.rename(tmp, path)
end

local function tagClass(class, persist)
    if not class or class == "" or nativeRules[class] then return end
    nativeRules[class] = hl.window_rule({
        match = { class = pattern(class), modal = false },
        tag = "+" .. tag,
    })
    if persist then saveNativeClasses() end
end

do
    local path = nativeStatePath()
    local file = path and io.open(path, "r")
    if file then
        for line in file:lines() do
            local class = line:match("^%s*(.-)%s*$")
            if class ~= "" then tagClass(class, false) end
        end
        file:close()
    end
end

-- Proton names each game's windows steam_app_<id>. Untitled windows are
-- tooltips and tray popups; launcher windows sharing a game's app ID stay put.
local launcherTitles = "^(|wgc|Wargaming\\.net Game Center)$"

hl.window_rule({
    name = "tag-proton-games",
    match = {
        class = "^steam_app_[0-9]+$",
        initial_title = "negative:" .. launcherTitles,
        modal = false,
    },
    tag = "+" .. tag,
})
hl.window_rule({
    name = "tag-gamescope",
    match = { class = "^gamescope$" },
    tag = "+" .. tag,
})

-- Keep unfocused game windows ticking so backgrounded multiplayer games do not
-- stall their main/network loop on Wayland frame callbacks or FIFO locks.
hl.config({
    misc = {
        render_unfocused_fps = 60,
    },
    render = {
        not_shown_fifo_lock = 1,
    },
})

-- Games often set fixed X11 size hints, which would make Hyprland float them.
-- The monitor rule focuses the main monitor before the relative workspace
-- selectors below are resolved.
hl.window_rule({
    name = "game-workspace",
    match = { tag = tag },
    monitor = monitors.main,
    tile = true,
    fullscreen = true,
    render_unfocused = true,
})

-- Both ends of a monitor's list are empty; "m~1" resolves to the leftmost.
-- "emptynm" reuses an empty current workspace, so it wins whenever that holds.
local leftEmpty, rightEmpty = "m~1", "emptynm"
local nearestEmpty = rightEmpty
local emptyRules = {}
for side, selector in pairs({ left = leftEmpty, right = rightEmpty }) do
    emptyRules[selector] = hl.window_rule({
        name = "game-workspace-" .. side,
        match = { tag = tag },
        workspace = selector,
        enabled = selector == nearestEmpty,
    })
end

local function gameMonitor()
    return hl.get_monitor(monitors.main) or hl.get_active_monitor()
end

local function updateNearestEmpty()
    local monitor = gameMonitor()
    if not monitor or not monitor.active_workspace then return end
    local list = workspaces.list(monitor)
    for index, workspace in ipairs(list) do
        if workspace.id == monitor.active_workspace.id then
            local leftCloser = workspace.windows > 0 and index - 1 < #list - index
            nearestEmpty = leftCloser and leftEmpty or rightEmpty
        end
    end
    for selector, rule in pairs(emptyRules) do rule:set_enabled(selector == nearestEmpty) end
end

local isGame = workspaces.isGame

-- Native Linux games and Wayland-native Proton windows have no steam_app_* class.
-- Steam and Raesir export SteamGameId or SteamAppId to launched processes.
local function steamGame(window)
    if window.class == "" or window.title == "" or window.class:match("^steam")
        or window.class == "gamescope" or not window.pid or window.pid <= 0 then
        return false
    end
    local title = window.initial_title or window.title or ""
    if title == "" or title == "wgc" or title == "Wargaming.net Game Center" then
        return false
    end
    local file = io.open("/proc/" .. window.pid .. "/environ", "rb")
    if not file then return false end
    local environ = "\0" .. (file:read("a") or "")
    file:close()
    local id = environ:match("\0SteamGameId=([^\0]*)") or environ:match("\0SteamAppId=([^\0]*)")
    return id ~= nil and id ~= "" and id ~= "0"
end

-- One rule per running game sends its new windows to the game's workspace.
-- Registered after the "game-workspace-*" rules, so it overrides the empty workspace.
local placed = {}
local function refresh(closing)
    local desired = {}
    for _, window in ipairs(hl.get_windows()) do
        local workspace = window.workspace
        if window ~= closing and window.mapped and workspace and workspace.id
            and workspace.id > 0 and not workspace.special and isGame(window) then
            if not desired[window.class] or (window.fullscreen or 0) ~= 0 then
                desired[window.class] = workspace.id
            end
        end
    end
    for class, entry in pairs(placed) do
        if desired[class] ~= entry.workspace then
            entry.rule:set_enabled(false)
            placed[class] = nil
        end
    end
    for class, id in pairs(desired) do
        if not placed[class] then
            placed[class] = {
                workspace = id,
                rule = hl.window_rule({
                    match = { class = pattern(class), tag = tag },
                    workspace = tostring(id),
                }),
            }
        end
    end
end

-- On a native game's very first launch (before its class is persisted), it maps
-- tiled on the current workspace before window.open moves and fullscreens it.
-- SDL/Unity can react to that initial configure by dropping fullscreen right
-- after. Re-assert fullscreen once during startup unless Super is held.
local startupGuards = {}

local function clearGuard(address)
    local timer = address and startupGuards[address]
    if timer then
        startupGuards[address] = nil
        timer:set_enabled(false)
    end
end

local function guardColdFullscreen(window)
    if not os.getenv("WAYLAND_DISPLAY") or not window or not window.address then return end
    local address = window.address
    clearGuard(address)
    startupGuards[address] = hl.timer(function()
        startupGuards[address] = nil
    end, { timeout = 2500, type = "oneshot" })
end

hl.on("window.open", function(window)
    if window and not isGame(window) and steamGame(window) then
        tagClass(window.class, true)
        hl.dispatch(hl.dsp.window.tag({ window = window, tag = "+" .. tag }))
        if window.floating then
            hl.dispatch(hl.dsp.window.float({ window = window, action = "unset" }))
        end
        local id = placed[window.class] and placed[window.class].workspace or nearestEmpty
        if not placed[window.class] then
            hl.dispatch(hl.dsp.window.move({ window = window, monitor = gameMonitor() }))
        end
        if window.workspace and window.workspace.id ~= id
            and not (id == nearestEmpty and window.workspace.windows <= 1) then
            hl.dispatch(hl.dsp.window.move({ window = window, workspace = id }))
        end
        hl.dispatch(hl.dsp.window.fullscreen({ window = window, mode = "fullscreen", action = "set" }))
        guardColdFullscreen(window)
    end
    refresh()
end)
-- XWayland exposes stacked monitors side-by-side in XRandR, so a floating
-- Wine/Proton window can send a ConfigureRequest that lands completely outside
-- every Wayland monitor. Pull completely off-screen floating windows back in.
local offscreenTimers = {}

local function clearOffscreenTimer(address)
    local timer = address and offscreenTimers[address]
    if timer then
        offscreenTimers[address] = nil
        timer:set_enabled(false)
    end
end

local function monitorRect(monitor)
    local mode = monitor and monitor.mode
    if not monitor or not monitor.enabled or not mode then return nil end
    local scale = monitor.scale or 1
    if scale <= 0 then scale = 1 end
    local width, height = mode.width / scale, mode.height / scale
    if monitor.transform == 1 or monitor.transform == 3
        or monitor.transform == 5 or monitor.transform == 7 then
        width, height = height, width
    end
    return monitor.x, monitor.y, width, height
end

local function isCompletelyOffscreen(window)
    local at, size = window.at, window.size
    if not at or not size or size.x <= 0 or size.y <= 0 then return false end
    local x1, y1 = at.x, at.y
    local x2, y2 = x1 + size.x, y1 + size.y
    for _, monitor in ipairs(hl.get_monitors()) do
        local mx, my, mw, mh = monitorRect(monitor)
        if mx and x2 > mx and x1 < mx + mw and y2 > my and y1 < my + mh then
            return false
        end
    end
    return true
end

local function rescueOffscreen(window)
    if not window or not window.mapped or not window.floating or (window.fullscreen or 0) ~= 0 then
        return
    end
    if not window.workspace or window.workspace.special then return end
    workspaces.repairWorkspaceMonitor(window)
    if not isCompletelyOffscreen(window) then return end
    local monitor = window.monitor or hl.get_active_monitor()
    local mx, my, mw, mh = monitorRect(monitor)
    if not mx then return end
    local width = math.min(window.size.x, mw)
    local height = math.min(window.size.y, mh)
    local x = math.floor(mx + (mw - width) / 2)
    local y = math.floor(my + (mh - height) / 2)
    hl.dispatch(hl.dsp.window.move({ window = window, x = x, y = y, relative = false }))
end

local function watchOffscreen(window)
    if not window or not window.mapped then return end
    rescueOffscreen(window)
    if not os.getenv("WAYLAND_DISPLAY") or not window.address or not window.floating
        or (window.fullscreen or 0) ~= 0 or not window.xwayland then
        return
    end
    local address = window.address
    clearOffscreenTimer(address)
    offscreenTimers[address] = hl.timer(function()
        offscreenTimers[address] = nil
        rescueOffscreen(window)
    end, { timeout = 150, type = "oneshot" })
end

hl.on("window.fullscreen", function(window)
    if window and startupGuards[window.address] and (window.fullscreen or 0) == 0 then
        clearGuard(window.address)
        if not hl.is_key_down("Super_L") and not hl.is_key_down("Super_R") then
            hl.dispatch(hl.dsp.window.fullscreen({ window = window, mode = "fullscreen", action = "set" }))
        end
    end
    watchOffscreen(window)
    refresh()
end)
hl.on("window.open", watchOffscreen)
hl.on("window.update_state", watchOffscreen)
hl.on("window.close", function(window)
    if window then
        clearGuard(window.address)
        clearOffscreenTimer(window.address)
    end
    refresh(window)
end)
hl.on("window.destroy", function(window)
    if window then
        clearGuard(window.address)
        clearOffscreenTimer(window.address)
    end
    refresh()
end)
hl.on("config.unload", function()
    for address in pairs(startupGuards) do clearGuard(address) end
    for address in pairs(offscreenTimers) do clearOffscreenTimer(address) end
end)
hl.on("window.move_to_workspace", function(window)
    watchOffscreen(window)
    refresh()
end)
for _, event in ipairs({
    "workspace.created", "workspace.removed",
}) do
    hl.on(event, function() refresh() end)
end
hl.on("monitor.focused", updateNearestEmpty)
workspaces.onChange(updateNearestEmpty)
updateNearestEmpty()

-- Rebuild per-game rules after a config reload.
for _, window in ipairs(hl.get_windows()) do
    if (isGame(window) or steamGame(window)) and window.class ~= ""
        and not window.class:match("^steam_app_[0-9]+$")
        and window.class ~= "gamescope" then
        tagClass(window.class, true)
    end
    rescueOffscreen(window)
end
refresh()
