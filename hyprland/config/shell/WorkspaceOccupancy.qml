import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

Scope {
    id: root
    property bool enabled: true
    property var emptyOutputs: []
    property var fullscreenOutputs: []
    property var workspacesByMonitor: ({})
    property var workspaceOutputs: ({})
    property int revision: 0
    property int queryRevision: -1
    property bool immediatePending: false

    function runQuery() {
        if (!enabled || query.running) return;
        immediatePending = false;
        queryRevision = revision;
        query.running = true;
    }

    function refresh(immediate) {
        if (!enabled) return;
        revision++;
        if (immediate) {
            settle.stop();
            if (query.running) immediatePending = true;
            else runQuery();
        } else {
            settle.restart();
        }
    }

    function arraysEqual(a, b) {
        if (a.length !== b.length) return false;
        for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
        return true;
    }

    function activateWorkspace(identity) {
        if (!enabled) return;
        const key = String(identity);
        const monitor = workspaceOutputs[key];
        if (!monitor) return;
        const list = workspacesByMonitor[monitor];
        if (!list) return;
        let activated = null;
        let changed = false;
        const nextList = list.map(space => {
            const active = String(space.id) === key;
            if (active) activated = space;
            if (active !== space.active) changed = true;
            return { id: space.id, active: active, fullscreen: space.fullscreen };
        });
        if (!activated) return;
        if (changed) {
            const nextByMonitor = Object.assign({}, workspacesByMonitor);
            nextByMonitor[monitor] = nextList;
            workspacesByMonitor = nextByMonitor;
        }
        const hasFullscreen = fullscreenOutputs.includes(monitor);
        if (activated.fullscreen !== hasFullscreen) {
            fullscreenOutputs = activated.fullscreen
                ? fullscreenOutputs.concat([monitor])
                : fullscreenOutputs.filter(name => name !== monitor);
        }
    }

    function applySnapshot(text) {
        const nextEmpty = [];
        const nextFullscreen = [];
        const nextByMonitor = {};
        const nextOutputs = {};
        for (const line of text.split("\n")) {
            if (!line) continue;
            const parts = line.split("\t");
            if (parts[0] === "M" && parts.length >= 4) {
                const monitor = parts[1];
                if (parts[2] === "1") nextEmpty.push(monitor);
                if (parts[3] === "1") nextFullscreen.push(monitor);
                if (!nextByMonitor[monitor]) nextByMonitor[monitor] = [];
            } else if (parts[0] === "W" && parts.length >= 5) {
                const monitor = parts[1];
                const id = Number(parts[2]);
                if (!Number.isFinite(id) || id <= 0) continue;
                if (!nextByMonitor[monitor]) nextByMonitor[monitor] = [];
                nextByMonitor[monitor].push({
                    id: id,
                    active: parts[3] === "1",
                    fullscreen: parts[4] === "1",
                });
                nextOutputs[String(id)] = monitor;
            }
        }
        nextEmpty.sort();
        nextFullscreen.sort();
        for (const monitor of Object.keys(nextByMonitor)) {
            nextByMonitor[monitor].sort((a, b) => a.id - b.id);
        }
        if (!arraysEqual(emptyOutputs, nextEmpty)) emptyOutputs = nextEmpty;
        if (!arraysEqual(fullscreenOutputs, nextFullscreen)) fullscreenOutputs = nextFullscreen;
        if (JSON.stringify(workspacesByMonitor) !== JSON.stringify(nextByMonitor)) workspacesByMonitor = nextByMonitor;
        if (JSON.stringify(workspaceOutputs) !== JSON.stringify(nextOutputs)) workspaceOutputs = nextOutputs;
    }

    onEnabledChanged: refresh(true)
    Component.onCompleted: refresh(true)
    Connections {
        target: Hyprland
        enabled: root.enabled
        function onRawEvent(event) {
            if (event.name === "workspacev2") {
                const comma = event.data.indexOf(",");
                root.activateWorkspace(comma >= 0 ? event.data.slice(0, comma) : event.data);
                root.refresh(true);
            } else if (event.name === "fullscreen") {
                root.refresh(true);
            } else if (["openwindow", "closewindow", "movewindowv2", "activespecialv2",
                        "createworkspacev2", "destroyworkspacev2", "moveworkspacev2",
                        "changeworkspaceid", "monitoraddedv2", "monitorremoved",
                        "configreloaded"].includes(event.name)) {
                root.refresh(false);
            }
        }
    }
    Timer {
        id: settle
        interval: 35
        onTriggered: root.runQuery()
    }
    Process {
        id: query
        // Quickshell's Hyprland cache misses changeworkspaceid and can lag behind moves.
        // Read monitor occupancy, fullscreen state, and workspace lists atomically.
        command: ["hyprctl", "repl", `
            local tab, nl = string.char(9), string.char(10)
            local rows = {}
            for _, monitor in ipairs(hl.get_monitors()) do
                local active = hl.get_active_workspace(monitor)
                local special = hl.get_active_special_workspace(monitor)
                local empty = active and active.windows == 0 and not special and "1" or "0"
                local fullscreen = ((active and active.has_fullscreen) or (special and special.has_fullscreen)) and "1" or "0"
                rows[#rows + 1] = "M" .. tab .. monitor.name .. tab .. empty .. tab .. fullscreen
            end
            for _, workspace in ipairs(hl.get_workspaces()) do
                if workspace.id and workspace.id > 0 and workspace.monitor and not workspace.special then
                    rows[#rows + 1] = "W" .. tab .. workspace.monitor.name .. tab .. tostring(workspace.id)
                        .. tab .. (workspace.visible and "1" or "0")
                        .. tab .. (workspace.has_fullscreen and "1" or "0")
                end
            end
            return table.concat(rows, nl)
        `]
        stdout: StdioCollector { id: result }
        onExited: code => {
            if (root.queryRevision !== root.revision) {
                if (root.immediatePending) root.runQuery();
                else settle.restart();
            } else if (code === 0) {
                root.applySnapshot(result.text);
            }
        }
    }
}
