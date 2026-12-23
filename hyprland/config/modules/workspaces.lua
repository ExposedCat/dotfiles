-- Independent, dynamic workspace lists. Hyprland collects hidden empty
-- workspaces itself; each monitor keeps an empty workspace at both ends.
local M = {}
local rules = {}
local pending = false
local listeners = {}
local carried = {}
local lastMoveDir = {}
local slideSpeed = 2.2
local carryTimeout = math.ceil(slideSpeed * 100) + 30

hl.animation({ leaf = "workspaces", enabled = true, speed = slideSpeed, bezier = "easeInOutCubic", style = "slide" })

local function setWorkspaceSlide(style)
    for _, leaf in ipairs({ "workspacesIn", "workspacesOut" }) do
        hl.animation({ leaf = leaf, enabled = true, speed = slideSpeed, bezier = "easeInOutCubic", style = style })
    end
end

setWorkspaceSlide("slide")

function M.list(monitor)
    local result = {}
    if not monitor then return result end
    for _, workspace in ipairs(hl.get_workspaces()) do
        if workspace.id and workspace.id > 0 and workspace.monitor
            and workspace.monitor.name == monitor.name and not workspace.special then
            table.insert(result, workspace)
        end
    end
    table.sort(result, function(a, b) return a.id < b.id end)
    return result
end

local function reconcile()
    local used, desired = {}, {}
    for _, workspace in ipairs(hl.get_workspaces()) do
        if workspace.id then used[workspace.id] = true end
    end
    local function allocate(preferred, direction)
        local id = preferred
        while id > 0 and used[id] do id = id + direction end
        if id <= 0 then
            id = 1
            while used[id] do id = id + 1 end
        end
        used[id] = true
        return id
    end
    local function make_room(workspaces)
        -- Numbered IDs must stay positive. Shift only this monitor's prefix
        -- into the next free ID, backwards, preserving objects and slide order.
        local hole = workspaces[1].id
        while used[hole] do hole = hole + 1 end
        for index = #workspaces, 1, -1 do
            local workspace = workspaces[index]
            local id = workspace.id
            if id < hole then
                if rules[id] then
                    rules[id].rule:set_enabled(false)
                    rules[id] = nil
                end
                hl.dispatch(hl.dsp.workspace.change_id({ workspace = id, id = hole }))
                used[hole], used[id] = true, nil
                hole = id
            end
        end
    end
    for _, monitor in ipairs(hl.get_monitors()) do
        if monitor.enabled and not monitor.is_mirror then
            local workspaces = M.list(monitor)
            local occupied, visible
            for _, workspace in ipairs(workspaces) do
                if workspace.windows > 0 then occupied = true end
                if workspace.visible then visible = workspace end
            end
            local first, last = workspaces[1], workspaces[#workspaces]
            local head, tail
            if occupied then
                head, tail = first.id, last.id
                if first.windows > 0 then
                    local available = first.id - 1
                    while available > 0 and used[available] do available = available - 1 end
                    if available == 0 then make_room(workspaces) end
                    head = allocate(first.id - 1, -1)
                    desired[head] = { monitor = monitor.name, persistent = true }
                end
                tail = last.id
                if last.windows > 0 then
                    tail = allocate(last.id + 1, 1)
                    desired[tail] = { monitor = monitor.name, persistent = true }
                end
            else
                -- An entirely empty monitor needs one workspace, not two.
                head = (visible or first or {}).id or allocate(1, 1)
                tail = head
                if not first then desired[head] = { monitor = monitor.name, persistent = true } end
            end
            for _, workspace in ipairs(workspaces) do
                local persistent = workspace.id == head or workspace.id == tail
                if persistent or workspace.windows > 0 or workspace.visible then
                    desired[workspace.id] = {
                        monitor = monitor.name, persistent = persistent,
                    }
                end
            end
        end
    end
    for id, previous in pairs(rules) do
        if not desired[id] and previous.enabled then
            previous.rule:set_enabled(false)
            previous.enabled = false
        end
    end
    for id, spec in pairs(desired) do
        local previous = rules[id]
        if not previous or previous.monitor ~= spec.monitor
            or previous.persistent ~= spec.persistent then
            if previous then previous.rule:set_enabled(false) end
            spec.rule = hl.workspace_rule({
                workspace = tostring(id), monitor = spec.monitor,
                persistent = spec.persistent,
            })
            spec.enabled = true
            rules[id] = spec
        elseif not previous.enabled then
            previous.rule:set_enabled(true)
            previous.enabled = true
        end
    end
end

local function schedule()
    if pending then return end
    -- --verify-config emits config.reloaded without starting a Wayland server
    -- or event loop. Creating a timer there crashes Hyprland 0.57.
    if not os.getenv("WAYLAND_DISPLAY") then return end
    pending = true
    -- Window-close/move events can fire before the window count is updated.
    -- Coalesce them and let Hyprland finish its lifecycle/animation work first.
    hl.timer(function()
        pending = false
        reconcile()
        for _, listener in ipairs(listeners) do listener() end
    end, { timeout = 30, type = "oneshot" })
end

function M.onChange(listener)
    table.insert(listeners, listener)
end

function M.isGame(window)
    for _, name in ipairs(window.tags or {}) do
        if name == "game" or name == "game*" then return true end
    end
    return false
end

local isGame = M.isGame

local function hasFullscreenGame(workspace)
    if not workspace or not workspace.has_fullscreen then return false end
    for _, candidate in ipairs(hl.get_windows()) do
        if candidate.mapped and candidate.workspace == workspace
            and (candidate.fullscreen or 0) ~= 0 and isGame(candidate) then
            return true
        end
    end
    return false
end

local function finishCarry(monitor)
    local carry = carried[monitor]
    if not carry then return end
    carried[monitor] = nil
    if carry.timer then carry.timer:set_enabled(false) end
    local window = carry.window
    if not window.mapped then return end
    local destination = carry.restoreWorkspace and carry.destination or window.workspace
    if window.pinned then
        hl.dispatch(hl.dsp.window.pin({ window = window, action = "unset" }))
    end
    if destination and destination.id and (not window.workspace or window.workspace.id ~= destination.id) then
        hl.dispatch(hl.dsp.window.move({ window = window, workspace = destination.id, follow = false }))
    end
    if carry.retile and window.floating then
        hl.dispatch(hl.dsp.window.float({ window = window, action = "unset" }))
    end
end

local function finishCarryForWindow(window, skipMonitor)
    for monitor, carry in pairs(carried) do
        if monitor ~= skipMonitor and carry.window == window then
            finishCarry(monitor)
        end
    end
end

M.finishCarryForWindow = finishCarryForWindow

local function createInsertWorkspace(monitor, workspaces, insertIdx)
    local used = {}
    for _, workspace in ipairs(hl.get_workspaces()) do
        if workspace.id then used[workspace.id] = true end
    end
    for id, spec in pairs(rules) do
        if spec.enabled then used[id] = true end
    end

    local leftId = (insertIdx > 1 and workspaces[insertIdx - 1].id) or 0
    local rightWs = workspaces[insertIdx]
    local newId
    if not rightWs then
        newId = leftId + 1
        while used[newId] do newId = newId + 1 end
    else
        for id = leftId + 1, rightWs.id - 1 do
            if not used[id] then
                newId = id
                break
            end
        end
        if not newId then
            local hole = rightWs.id + 1
            while used[hole] do hole = hole + 1 end
            for j = #workspaces, insertIdx, -1 do
                local ws = workspaces[j]
                local id = ws.id
                if id < hole then
                    if rules[id] then
                        rules[id].rule:set_enabled(false)
                        rules[id] = nil
                    end
                    hl.dispatch(hl.dsp.workspace.change_id({ workspace = id, id = hole }))
                    used[hole], used[id] = true, nil
                    hole = id
                end
            end
            newId = hole
        end
    end

    if rules[newId] then
        rules[newId].rule:set_enabled(false)
    end
    rules[newId] = {
        monitor = monitor.name,
        persistent = true,
        enabled = true,
        rule = hl.workspace_rule({
            workspace = tostring(newId),
            monitor = monitor.name,
            persistent = true,
        }),
    }
    for _, ws in ipairs(M.list(monitor)) do
        if ws.id == newId then return ws end
    end
    return { id = newId, monitor = monitor, has_fullscreen = false, windows = 0 }
end

local function moveWithShortSlide(window, workspace)
    local monitor = workspace.monitor
    local width = monitor.mode.width
    local x = window.at.x - monitor.x
    local visible = math.max(0, math.min(width, x + window.size.x) - math.max(0, x))
    local percent = math.max(1, math.min(25, math.floor(100 * visible / (3 * width))))
    local prevFullscreen = window.fullscreen or 0
    local dispatch = hl.dsp.window.move({ workspace = workspace.id, window = window })
    setWorkspaceSlide(string.format("slide %d%%", percent))
    local ok, result = pcall(hl.dispatch, dispatch)
    setWorkspaceSlide("slide")
    if not ok then error(result, 0) end
    if prevFullscreen ~= 0 and window.mapped and (window.fullscreen or 0) == 0
        and window.workspace and window.workspace.id == workspace.id then
        local mode = prevFullscreen == 1 and "maximized" or "fullscreen"
        hl.dispatch(hl.dsp.window.fullscreen({ window = window, mode = mode, action = "set" }))
    end
end

local function target(workspace, move, window)
    if not workspace then return end
    local monitor = workspace.monitor.name
    if not move then
        finishCarry(monitor)
        hl.dispatch(hl.dsp.focus({ workspace = workspace.id }))
        return
    end

    window = window or hl.get_active_window()
    if not window or not window.mapped or (window.workspace and window.workspace.id == workspace.id) then return end
    if hasFullscreenGame(workspace) and not isGame(window) then
        finishCarry(monitor)
        return
    end
    finishCarryForWindow(window, monitor)
    local carry = carried[monitor]
    if carry and (carry.window ~= window or carry.restoreWorkspace) then
        finishCarry(monitor)
        carry = nil
    end
    -- Preserve fullscreen, game, special-workspace and group behavior when
    -- pinning/floating would disrupt the layout or trigger XWayland relayout.
    if window.fullscreen ~= 0 or isGame(window) or window.group
        or window.monitor ~= workspace.monitor
        or not window.workspace or window.workspace.special
        or workspace.has_fullscreen then
        finishCarry(monitor)
        moveWithShortSlide(window, workspace)
        return
    end
    local dispatch = hl.dsp.window.move({ workspace = workspace.id, window = window })
    if window.pinned and not carry then
        hl.dispatch(dispatch)
        return
    end
    if not carry then
        carry = { window = window, retile = not window.floating, destination = workspace }
        carried[monitor] = carry
        -- Keep the pin for the slide duration plus a frame to settle.
        carry.timer = hl.timer(function() finishCarry(monitor) end, { timeout = carryTimeout, type = "oneshot" })
        if carry.retile then
            local position, size = window.at, window.size
            hl.dispatch(hl.dsp.window.float({ window = window, action = "set" }))
            hl.dispatch(hl.dsp.window.resize({ window = window, x = size.x, y = size.y }))
            hl.dispatch(hl.dsp.window.move({ window = window, x = position.x, y = position.y, relative = false }))
        end
        hl.dispatch(hl.dsp.window.pin({ window = window, action = "set" }))
        if not window.pinned then
            finishCarry(monitor)
            moveWithShortSlide(window, workspace)
            return
        end
    else
        carry.destination = workspace
        carry.timer:set_timeout(carryTimeout)
    end
    hl.dispatch(dispatch)
    if not window.workspace or window.workspace.id ~= workspace.id then
        finishCarry(monitor)
    else
        carry.destination = window.workspace
    end
end

local function insertIndexForMove(workspaces, currentIdx, targetIdx, direction)
    local adjacentSolo = (targetIdx == currentIdx + direction)
        and workspaces[currentIdx]
        and workspaces[currentIdx].windows <= 1
    if adjacentSolo then
        return direction > 0 and (targetIdx + 1) or targetIdx
    end
    return direction > 0 and targetIdx or (targetIdx + 1)
end

function M.detachIntoNewWorkspace(window, direction)
    if not window or not window.mapped or not window.workspace or window.workspace.special then return end
    local ws = window.workspace
    local monitor = ws.monitor
    if not monitor or ws.windows <= 1 then return end
    local dir = direction or lastMoveDir[monitor.name] or 1
    local workspaces = M.list(monitor)
    for index, candidate in ipairs(workspaces) do
        if candidate.id == ws.id then
            local insertIdx = dir > 0 and index or (index + 1)
            local inserted = createInsertWorkspace(monitor, workspaces, insertIdx)
            target(inserted, true, window)
            schedule()
            return
        end
    end
end

function M.step(direction, move, window, insert)
    local monitor = hl.get_active_monitor()
    if not monitor or not monitor.active_workspace then return end
    local workspaces = M.list(monitor)
    for index, workspace in ipairs(workspaces) do
        if workspace.id == monitor.active_workspace.id then
            local nextIndex = index + direction
            if move then
                local moving = window or hl.get_active_window()
                if not moving or not moving.mapped then return end
                lastMoveDir[monitor.name] = direction
                if insert then
                    local candidate = workspaces[nextIndex]
                    if not candidate then return end
                    if candidate.windows == 0 then
                        target(candidate, true, moving)
                    else
                        local insertIdx = insertIndexForMove(workspaces, index, nextIndex, direction)
                        local inserted = createInsertWorkspace(monitor, workspaces, insertIdx)
                        target(inserted, true, moving)
                        schedule()
                    end
                    return
                end
                local ownWorkspace = (moving.fullscreen or 0) ~= 0 or isGame(moving)
                while workspaces[nextIndex] do
                    local candidate = workspaces[nextIndex]
                    local blocked = ownWorkspace and candidate.windows > 0
                        or (not ownWorkspace and candidate.has_fullscreen)
                    if not blocked then break end
                    nextIndex = nextIndex + direction
                end
            end
            target(workspaces[nextIndex], move, window)
            return
        end
    end
end

function M.select(index, move, insert)
    local monitor = hl.get_active_monitor()
    if not monitor or not monitor.active_workspace then return end
    local workspaces = M.list(monitor)
    local dest = workspaces[index]
    if not dest then return end
    if not move then
        target(dest, false)
        return
    end
    local currentIdx
    for i, ws in ipairs(workspaces) do
        if ws.id == monitor.active_workspace.id then
            currentIdx = i
            break
        end
    end
    if currentIdx and currentIdx ~= index then
        lastMoveDir[monitor.name] = index > currentIdx and 1 or -1
    end
    if not insert then
        target(dest, true)
        return
    end
    local moving = hl.get_active_window()
    if not moving or not moving.mapped then return end
    if not currentIdx or currentIdx == index then
        M.detachIntoNewWorkspace(moving, lastMoveDir[monitor.name] or 1)
        return
    end
    if dest.windows == 0 then
        target(dest, true, moving)
        return
    end
    local direction = index > currentIdx and 1 or -1
    local insertIdx = insertIndexForMove(workspaces, currentIdx, index, direction)
    local inserted = createInsertWorkspace(monitor, workspaces, insertIdx)
    target(inserted, true, moving)
    schedule()
end

hl.on("workspace.active", function(workspace)
    schedule()
    local carry = workspace.monitor and carried[workspace.monitor.name]
    if carry and carry.timer and (not carry.destination or carry.destination.id ~= workspace.id) then
        -- The compositor also carries pins during switches from gestures or
        -- other applications. Restore this window after that switch returns.
        carry.restoreWorkspace = carry.window.pinned and carry.window.workspace and carry.window.workspace.id == workspace.id
        carry.timer:set_timeout(1)
    end
end)

for _, event in ipairs({ "window.close", "window.destroy" }) do
    hl.on(event, function(window)
        if window then finishCarryForWindow(window) end
        schedule()
    end)
end

hl.on("config.unload", function()
    for monitor in pairs(carried) do finishCarry(monitor) end
end)

for _, event in ipairs({
    "hyprland.start", "config.reloaded", "monitor.added", "monitor.removed",
    "workspace.created", "workspace.removed",
    "workspace.move_to_monitor", "window.open",
    "window.move_to_workspace",
}) do
    hl.on(event, schedule)
end

return M
