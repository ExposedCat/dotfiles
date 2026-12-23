-- Everyday controls. Super+V remains the existing floating-window shortcut.
local programs = require("modules.programs")
local terminal = programs.terminal
local fileManager = programs.fileManager
local helper = programs.helper
local workspaces = require("modules.workspaces")
local pill = require("modules.pill")

local mainMod = "SUPER" -- Sets "Windows" key as main modifier

-- Example binds, see https://wiki.hypr.land/configuring/core/binds/ for more
hl.bind(mainMod .. " + Return", hl.dsp.exec_cmd(terminal))

-- Keep both actions on the window focused when the shortcut began.
local closeShortcut = mainMod .. " + Q"
local closeTarget
hl.bind(closeShortcut, function()
    closeTarget = hl.get_active_window()
end, { dont_inhibit = true })
hl.bind(closeShortcut, function()
    local window = closeTarget
    closeTarget = nil
    if window and window.mapped and window.pid > 1 then
        hl.dispatch(hl.dsp.window.kill({ window = window }))
    end
end, { long_press = true, dont_inhibit = true })
hl.bind(closeShortcut, function()
    local window = closeTarget
    closeTarget = nil
    if window and window.mapped then
        hl.dispatch(hl.dsp.window.close({ window = window }))
    end
end, { release = true, dont_inhibit = true })

hl.bind(mainMod .. " + F", hl.dsp.window.fullscreen({ action = "toggle", mode = "fullscreen" }))
hl.bind(mainMod .. " + CTRL + SHIFT + F", function() pill.open("visibility") end)
hl.bind(mainMod .. " + M", function() pill.open("power") end)
hl.bind(mainMod .. " + N", function() pill.open("notifications") end)
hl.bind(mainMod .. " + E", hl.dsp.exec_cmd(fileManager))
hl.bind(mainMod .. " + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mainMod .. " + R", function() pill.open("launcher") end)
hl.bind(mainMod .. " + space", function() pill.open("launcher") end)
hl.bind(mainMod .. " + L", hl.dsp.exec_cmd(helper .. " lock"))
hl.bind(mainMod .. " + SHIFT + V", hl.dsp.exec_cmd(helper .. " clipboard"))
hl.bind(mainMod .. " + 0", function()
    hl.dispatch(hl.dsp.event("dotfiles-capture,color"))
end)
hl.bind("Print", function()
    hl.dispatch(hl.dsp.event("dotfiles-capture,region"))
end)
hl.bind("ALT + Print", function()
    local window = hl.get_active_window()
    if not window or not window.mapped or not window.stable_id or window.stable_id == "" then
        return
    end
    local at = window.at
    local size = window.size
    local radius = (window.floating and (window.fullscreen or 0) == 0) and 10 or 0
    hl.dispatch(hl.dsp.event(string.format(
        "dotfiles-capture,window,%s,%d,%d,%d,%d,%d",
        window.stable_id,
        math.floor(at.x),
        math.floor(at.y),
        math.floor(size.x),
        math.floor(size.y),
        radius
    )))
end)
hl.bind("CTRL + SHIFT + ALT + R", function()
    hl.dispatch(hl.dsp.event("dotfiles-capture,record"))
end)
hl.bind(mainMod .. " + P", hl.dsp.window.pseudo())
hl.bind(mainMod .. " + J", hl.dsp.layout("togglesplit"))    -- dwindle only

-- Move focus with mainMod + arrow keys
hl.bind(mainMod .. " + left",  hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + right", hl.dsp.focus({ direction = "right" }))
hl.bind(mainMod .. " + up",    hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + down",  hl.dsp.focus({ direction = "down" }))

-- Keyboard workspace shortcuts, scoped to the focused monitor.
hl.bind("SUPER + Page_Up", function() workspaces.step(-1) end)
hl.bind("SUPER + Page_Down", function() workspaces.step(1) end)
hl.bind("CTRL + ALT + left", function() workspaces.step(-1) end)
hl.bind("CTRL + ALT + right", function() workspaces.step(1) end)
hl.bind("SUPER + SHIFT + Page_Up", function() workspaces.step(-1, true) end)
hl.bind("SUPER + SHIFT + Page_Down", function() workspaces.step(1, true) end)
hl.bind("CTRL + ALT + SHIFT + left", function() workspaces.step(-1, true) end)
hl.bind("CTRL + ALT + SHIFT + right", function() workspaces.step(1, true) end)

-- Switch workspaces with mainMod + [1-9]
-- Move active window to a workspace with mainMod + SHIFT + [0-9]
for i = 1, 10 do
    local key = i % 10 -- 10 maps to key 0
    if key ~= 0 then
        hl.bind(mainMod .. " + " .. key, function() workspaces.select(i) end)
    end
    hl.bind(mainMod .. " + SHIFT + " .. key, function() workspaces.select(i, true) end)
end

-- Example special workspace (scratchpad)
hl.bind(mainMod .. " + S",         hl.dsp.workspace.toggle_special("magic"))
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.window.move({ workspace = "special:magic" }))

-- OpenLogi can send a wheel event from a side button. Hyprland keeps its
-- window drag active on wheel events, but ends it on key or button events.
local openLogiDevices = { "ol-action-injector", "ol-action-injector-1" }
local wheelSwitchPending = false
local moveDragging = false
local grabbedWindow
local dragStartedTiled = false
local dragMoved = false
local dragLastDir
local dragFromSolo = false
local dragNativeRestarted = false
local ctrlEngaged = false
local savedDragBox
local followTimer
local followOffset
local followLastCursor
local windowsMovePaused = false
local ctrlDown = {}
local superDown = {}
local ctrlBinds = {}

local modifierKeycodes = {
    [37] = true, [105] = true,  -- Control_L / Control_R
    [50] = true, [62] = true,   -- Shift_L / Shift_R
    [64] = true, [108] = true,  -- Alt_L / Alt_R
    [133] = true, [134] = true, -- Super_L / Super_R
}

local function isCtrlDown()
    return ctrlDown[37] == true or ctrlDown[105] == true
end

local function isSuperDown()
    return superDown[133] == true or superDown[134] == true
end

local function setCtrlBindsEnabled(enabled)
    for _, bind in ipairs(ctrlBinds) do
        bind:set_enabled(enabled)
    end
end

local function setWindowsMoveAnim(enabled)
    if enabled then
        if not windowsMovePaused then return end
        windowsMovePaused = false
        hl.animation({ leaf = "windowsMove", enabled = true, speed = 2.2, bezier = "easeInOutCubic" })
    else
        if windowsMovePaused then return end
        windowsMovePaused = true
        hl.animation({ leaf = "windowsMove", enabled = false })
    end
end

local function stopFollow()
    if followTimer then
        followTimer:set_enabled(false)
        followTimer = nil
    end
    followOffset = nil
    followLastCursor = nil
    setWindowsMoveAnim(true)
end

local function startFollow(window, offset)
    stopFollow()
    if not os.getenv("WAYLAND_DISPLAY") or not window or not window.mapped or not offset then return end
    followOffset = offset
    followLastCursor = hl.get_cursor_pos()
    setWindowsMoveAnim(false)
    followTimer = hl.timer(function()
        if not moveDragging or not grabbedWindow or not grabbedWindow.mapped or not grabbedWindow.floating then
            stopFollow()
            return
        end
        local cursor = hl.get_cursor_pos()
        if not cursor then return end
        if followLastCursor and cursor.x == followLastCursor.x and cursor.y == followLastCursor.y then
            return
        end
        followLastCursor = cursor
        hl.dispatch(hl.dsp.window.move({
            window = grabbedWindow,
            x = math.floor(cursor.x + followOffset.x + 0.5),
            y = math.floor(cursor.y + followOffset.y + 0.5),
            relative = false,
        }))
    end, { timeout = 8, type = "repeat" })
end

local function clearGrabbed()
    stopFollow()
    setCtrlBindsEnabled(false)
    grabbedWindow = nil
    dragStartedTiled = false
    dragMoved = false
    dragLastDir = nil
    dragFromSolo = false
    dragNativeRestarted = false
    ctrlEngaged = false
    savedDragBox = nil
end

local function windowBeingDragged()
    -- A tiled window becomes floating once the native move drag starts.
    if grabbedWindow and grabbedWindow.mapped and grabbedWindow.floating then
        return grabbedWindow
    end
end

local function captureDragBox(window)
    if not window or not window.mapped or not window.floating then return nil end
    local at, size = window.at, window.size
    local cursor = hl.get_cursor_pos()
    if not at or not size then return nil end
    return {
        x = at.x,
        y = at.y,
        w = size.x,
        h = size.y,
        offsetX = cursor and (at.x - cursor.x) or nil,
        offsetY = cursor and (at.y - cursor.y) or nil,
    }
end

local function restoreFloatingUnderCursor(window, box)
    if not window or not window.mapped or not box then return end
    local x, y, w, h = box.x, box.y, box.w, box.h
    local cursor = hl.get_cursor_pos()
    if cursor then
        if cursor.x < x + 4 then x = cursor.x - 4
        elseif cursor.x > x + w - 4 then x = cursor.x - w + 4 end
        if cursor.y < y + 4 then y = cursor.y - 4
        elseif cursor.y > y + h - 4 then y = cursor.y - h + 4 end
    end
    local wasPaused = windowsMovePaused
    setWindowsMoveAnim(false)
    if not window.floating then
        hl.dispatch(hl.dsp.window.float({ window = window, action = "set" }))
    end
    hl.dispatch(hl.dsp.window.resize({ window = window, x = w, y = h }))
    hl.dispatch(hl.dsp.window.move({ window = window, x = x, y = y, relative = false }))
    if not wasPaused then
        setWindowsMoveAnim(true)
    end
end

local function onCtrlPress()
    if ctrlEngaged or not moveDragging or not grabbedWindow or not grabbedWindow.mapped or not savedDragBox then
        return
    end
    ctrlEngaged = true
    local window = grabbedWindow
    local box = savedDragBox
    stopFollow()
    restoreFloatingUnderCursor(window, box)
    if dragMoved and not workspaces.isAside(window) then
        workspaces.pushAside(window, dragLastDir, dragFromSolo)
    end
    hl.dispatch(hl.dsp.window.drag())
    dragNativeRestarted = true
end

local function onCtrlRelease()
    if isCtrlDown() or not ctrlEngaged then return end
    ctrlEngaged = false
    if not moveDragging or not grabbedWindow or not grabbedWindow.mapped then return end
    local window = grabbedWindow
    local box = savedDragBox or captureDragBox(window)
    savedDragBox = nil
    if workspaces.isAside(window) then
        workspaces.pullBack(window)
    end
    if window.floating and box and box.offsetX and box.offsetY then
        startFollow(window, { x = box.offsetX, y = box.offsetY })
    end
end

for _, key in ipairs({ "Control_L", "Control_R" }) do
    local pressBind = hl.bind(key, function()
        if isCtrlDown() then
            onCtrlPress()
        else
            onCtrlRelease()
        end
    end, { ignore_mods = true, non_consuming = true })
    pressBind:set_enabled(false)
    table.insert(ctrlBinds, pressBind)

    local releaseBind = hl.bind(key, onCtrlRelease, { release = true, ignore_mods = true, non_consuming = true })
    releaseBind:set_enabled(false)
    table.insert(ctrlBinds, releaseBind)
end

for direction, wheel in pairs({ [-1] = "mouse_up", [1] = "mouse_down" }) do
    local function switchWorkspace()
        pill.cancel()
        workspaces.step(direction)
    end

    local function moveWorkspace(window)
        local cursor = hl.get_cursor_pos()
        pill.cancel()
        if window and window == grabbedWindow and workspaces.isAside(window) then
            workspaces.pullBack(window)
        end
        local moved, fromSolo = workspaces.step(direction, true, window)
        if window and window == grabbedWindow and moved then
            dragMoved = true
            dragLastDir = direction
            dragFromSolo = fromSolo
        end
        -- Moving and following a window can warp the cursor to its center.
        local current = hl.get_cursor_pos()
        if cursor and current and (cursor.x ~= current.x or cursor.y ~= current.y) then
            hl.dispatch(hl.dsp.cursor.move(cursor))
        end
    end

    local function switchOrMoveDragged()
        local window = windowBeingDragged()
        if window then
            moveWorkspace(window)
        else
            switchWorkspace()
        end
    end

    local function switchWithWheel()
        if wheelSwitchPending then return end
        wheelSwitchPending = true
        hl.timer(function() wheelSwitchPending = false end, { timeout = 300, type = "oneshot" })
        switchOrMoveDragged()
    end

    hl.bind(mainMod .. " + " .. wheel, switchWithWheel, { device = { inclusive = false, list = openLogiDevices } })
    hl.bind(mainMod .. " + CTRL + " .. wheel, switchWithWheel, { device = { inclusive = false, list = openLogiDevices } })
    hl.bind(wheel, switchWorkspace, { device = { list = openLogiDevices } })
    hl.bind("SHIFT + " .. wheel, function() moveWorkspace() end, { device = { list = openLogiDevices } })
    hl.bind(mainMod .. " + " .. wheel, switchOrMoveDragged, { device = { list = openLogiDevices } })
    hl.bind(mainMod .. " + CTRL + " .. wheel, switchOrMoveDragged, { device = { list = openLogiDevices } })
end

local function fullscreenAtCursor()
    local monitor = hl.get_monitor_at_cursor()
    local workspace = monitor and hl.get_active_workspace(monitor)
    return workspace ~= nil and workspace.has_fullscreen
end

-- Move/resize windows with mainMod + LMB/RMB and dragging
local function bindWindowMouse(button, action, movesWindow)
    local dragging, forwarded = false, false
    local function onMouseBind()
        -- The native dispatcher calls this binding again on release.
        if dragging then
            local window = grabbedWindow
            local retile = dragStartedTiled and dragNativeRestarted
            dragging = false
            if movesWindow then
                moveDragging = false
                if window then
                    workspaces.commitAside(window)
                end
                clearGrabbed()
                if window then
                    workspaces.finishCarryForWindow(window)
                end
            end
            hl.dispatch(action)
            if movesWindow and retile and window and window.mapped and window.floating then
                hl.dispatch(hl.dsp.window.float({ window = window, action = "unset" }))
            end
            return
        end
        pill.cancel()
        forwarded = pill.fullscreenPeekAtCursor() or fullscreenAtCursor()
        if forwarded then return { pass_event = true } end

        local result = hl.dispatch(action)
        if result.ok and not result.pass_event then
            dragging = true
            if movesWindow then
                moveDragging = true
                grabbedWindow = hl.get_active_window()
                dragStartedTiled = grabbedWindow ~= nil and not grabbedWindow.floating
                dragMoved = false
                dragLastDir = nil
                dragFromSolo = false
                dragNativeRestarted = false
                ctrlEngaged = false
                savedDragBox = nil
                setCtrlBindsEnabled(true)
            end
        end
    end

    hl.bind(mainMod .. " + " .. button, onMouseBind, { mouse = true })

    -- Replay short windowed clicks without Super. A press already delivered to
    -- the fullscreen overlay gets its physical release, even if Super is up.
    local press = hl.dsp.send_key_state({ mods = "", key = button, state = "down" })
    local release = hl.dsp.send_key_state({ mods = "", key = button, state = "up" })
    hl.bind(mainMod .. " + " .. button, function()
        if forwarded then return end
        hl.dispatch(press)
        hl.dispatch(release)
    end, { click = true, non_consuming = true })
end
bindWindowMouse("mouse:272", hl.dsp.window.drag(), true)
bindWindowMouse("mouse:273", hl.dsp.window.resize(), false)
hl.on("input.keyboard.key", function(code, _, state)
    if state == 2 then return end
    if code == 37 or code == 105 then
        ctrlDown[code] = state == 1 or nil
        if moveDragging and grabbedWindow and grabbedWindow.mapped and grabbedWindow.floating then
            savedDragBox = captureDragBox(grabbedWindow)
            if state == 1 then stopFollow() end
        end
        return
    end
    if code == 133 or code == 134 then
        superDown[code] = state == 1 or nil
        if state == 0 and not isSuperDown() and moveDragging then
            local window = grabbedWindow
            local retile = dragStartedTiled and dragNativeRestarted
            moveDragging = false
            if window then workspaces.commitAside(window) end
            clearGrabbed()
            if window then
                workspaces.finishCarryForWindow(window)
                if retile and window.mapped and window.floating then
                    hl.dispatch(hl.dsp.window.float({ window = window, action = "unset" }))
                end
            end
        end
        return
    end
    if state == 1 and not modifierKeycodes[code] and moveDragging then
        local window = grabbedWindow
        moveDragging = false
        if window then
            workspaces.pullBack(window)
            workspaces.finishCarryForWindow(window)
        end
        clearGrabbed()
    end
end)
for _, event in ipairs({ "window.close", "window.destroy" }) do
    hl.on(event, function(window)
        if grabbedWindow and window and grabbedWindow.address == window.address then
            moveDragging = false
            clearGrabbed()
        end
    end)
end
hl.on("config.unload", function()
    moveDragging = false
    clearGrabbed()
end)

-- Audio and external-monitor brightness (DDC/CI on the focused display).
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"),      { locked = true, repeating = true })
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),     { locked = true, repeating = true })
hl.bind("XF86AudioMicMute",     hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"),   { locked = true, repeating = true })
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd(helper .. " brightness up"), { repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(helper .. " brightness down"), { repeating = true })

-- Standard MPRIS control; prefer a currently playing application.
hl.bind("XF86AudioNext", hl.dsp.exec_cmd(helper .. " media Next"), { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd(helper .. " media PlayPause"), { locked = true })
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd(helper .. " media PlayPause"), { locked = true })
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd(helper .. " media Previous"), { locked = true })
