-- Games open fullscreen on a workspace of their own, next to the current one.
-- Rules tag game windows while they map, so placement happens before the
-- first frame and before Proton settles its window size. Later windows of a
-- running game (launcher -> game, splash -> main window) join its workspace.
local tag = "game"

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

-- Games often set fixed X11 size hints, which would make Hyprland float them.
hl.window_rule({
    name = "game-workspace",
    match = { tag = tag },
    workspace = "emptynm",
    tile = true,
    fullscreen = true,
})

local function isGame(window)
    for _, name in ipairs(window.tags or {}) do
        if name == tag or name == tag .. "*" then return true end
    end
    return false
end

local function pattern(class)
    return "^" .. class:gsub("[%^%$%(%)%.%[%]%*%+%-%?{}|\\]", "\\%0") .. "$"
end

-- Native Linux games have no common class. Steam exports SteamGameId to the
-- processes it launches; Proton windows are covered by the rules above.
local function steamGame(window)
    if window.class == "" or window.title == "" or window.class:match("^steam")
        or window.class == "gamescope" or not window.pid or window.pid <= 0 then
        return false
    end
    local file = io.open("/proc/" .. window.pid .. "/environ", "rb")
    if not file then return false end
    local environ = "\0" .. (file:read("a") or "")
    file:close()
    local id = environ:match("\0SteamGameId=([^\0]*)")
    return id ~= nil and id ~= "" and id ~= "0"
end

-- Tag future windows of a native game's class while they map.
local nativeRules = {}
local function tagClass(class)
    if nativeRules[class] then return end
    nativeRules[class] = hl.window_rule({
        match = { class = pattern(class), modal = false },
        tag = "+" .. tag,
    })
end

-- One rule per running game sends its new windows to the game's workspace.
-- Registered after "game-workspace", so it overrides the empty workspace.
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

hl.on("window.open", function(window)
    if window and not isGame(window) and steamGame(window) then
        tagClass(window.class)
        hl.dispatch(hl.dsp.window.tag({ window = window, tag = "+" .. tag }))
        if window.floating then
            hl.dispatch(hl.dsp.window.float({ window = window, action = "unset" }))
        end
        local id = placed[window.class] and placed[window.class].workspace or "emptynm"
        if window.workspace and window.workspace.id ~= id
            and not (id == "emptynm" and window.workspace.windows <= 1) then
            hl.dispatch(hl.dsp.window.move({ window = window, workspace = id }))
        end
        hl.dispatch(hl.dsp.window.fullscreen({ window = window, mode = "fullscreen", action = "set" }))
    end
    refresh()
end)
hl.on("window.close", refresh)
for _, event in ipairs({
    "window.destroy", "window.move_to_workspace", "window.fullscreen",
    "workspace.created", "workspace.removed",
}) do
    hl.on(event, function() refresh() end)
end

-- Rebuild per-game rules after a config reload.
for _, window in ipairs(hl.get_windows()) do
    if isGame(window) and not window.class:match("^steam_app_[0-9]+$")
        and window.class ~= "gamescope" then
        tagClass(window.class)
    end
end
refresh()
