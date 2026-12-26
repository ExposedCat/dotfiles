import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "CaptureGeometry.js" as Geometry

Scope {
    id: root
    property bool persistent: false
    property bool active: false
    property bool opening: false
    property bool finishing: false
    property bool finishAfterSettings: false
    property bool warmed: false
    property bool workerReady: false
    property int workerSessionId: 0
    property string sessionDirectory: ""
    property var sessionClient: null
    property string failure: ""
    property var firstFrames: ({})
    property var data: ({ outputs: [], mode: "region", selection: null })
    readonly property var targetSurfaces: surfaces?.instances?.filter(surface => surface.targeted) ?? []
    readonly property bool snapshotsReady: data.outputs.length > 0 && targetSurfaces.length === data.outputs.length
        && targetSurfaces.every(surface => surface.snapshotReady)
    readonly property bool snapshotFailed: targetSurfaces.some(surface => surface.snapshotFailed)
    readonly property bool selectorReady: targetSurfaces.every(surface => firstFrames[surface.display.name])
        && targetSurfaces.some(surface => surface.current && surface.keyboardActive)
    onSnapshotsReadyChanged: Qt.callLater(updateSelection)
    onSnapshotFailedChanged: Qt.callLater(updateSelection)
    readonly property bool sharing: data.mode === "share"
    property var shareSelection: null
    property string current: ""
    property bool includeCursor: false
    property bool recordSpeakers: false
    property bool recordMic: false
    property int recordFps: 60
    readonly property var recordingRates: [60, 120, 144, 165]
    property string recordQuality: "medium"
    readonly property var recordingQualities: ["minimal", "medium", "lossless"]
    readonly property string recordQualityLabel: recordQuality[0].toUpperCase() + recordQuality.slice(1)
    property var selection: ({x: 0, y: 0, width: 0, height: 0})
    property var strokes: []
    property var draft: null
    property bool dragging: false
    property string tool: ""
    property color ink: "#e27c85"
    property var preferences: ({})
    property string savedPreferences: ""
    readonly property var desktopBounds: data.outputs.length ? Geometry.bounds(data.outputs) : ({x: 0, y: 0, width: 0, height: 0})
    readonly property bool selected: Geometry.valid(selection)
    readonly property bool canFastExport: worker.running && workerSessionId > 0 && strokes.length === 0 && !draft
    property bool recording: false
    property bool exporting: false
    property var heldKeys: ({})
    property bool closePending: false
    property bool recordPending: false
    property string error: ""
    property var recordArguments: []
    property var recordSelection: ({ monitor: "", x: 0, y: 0, width: 0, height: 0 })
    property var flashRect: ({ x: 0, y: 0, width: 0, height: 0, radius: 0 })
    property int flashSequence: 0
    readonly property string helper: Quickshell.env("DOTFILES_DESKTOP_BINARY") || (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/hypr/bin/dotfiles-desktop"
    property string shellConfig: Quickshell.shellDir + "/../shell/shell.qml"
    readonly property string defaultShellConfig: Quickshell.shellDir + "/../shell/shell.qml"
    property bool handoffPending: false
    property bool handoffDone: false
    property bool handoffValue: false
    property int handoffId: 0
    property int shellHandoffId: 0
    property var shellConnection: null
    readonly property bool handoffReady: !!shellConnection?.connected

    function triggerFlash(x, y, width, height, radius) {
        if (width <= 0 || height <= 0) return;
        flashRect = { x: x, y: y, width: width, height: height, radius: radius || 0 };
        flashSequence++;
    }

    function sendWorker(payload) {
        if (!worker.running) return false;
        worker.write(JSON.stringify(payload) + "\n");
        return true;
    }

    function connectShell() {
        const old = shellConnection;
        shellConnection = null;
        if (old) old.destroy();
        shellConnection = shellConnectionFactory.createObject(root);
    }

    function handoff(active) {
        handoffValue = active;
        handoffId++;
        handoffPending = true;
        handoffDone = false;
        if (shellConfig !== defaultShellConfig || shellHandoff.running) { legacyHandoff(); return; }
        if (handoffReady) { handoffTimeout.restart(); sendHandoff(); }
        else { legacyHandoff(); connectShell(); }
    }
    function sendHandoff() {
        if (!handoffPending) return;
        shellConnection.write(JSON.stringify({action: "capture", active: handoffValue, id: handoffId}) + "\n");
        shellConnection.flush();
    }
    function legacyHandoff() {
        if (!handoffPending || shellHandoff.running) return;
        handoffPending = false;
        handoffTimeout.stop();
        shellHandoffId = handoffId;
        shellHandoff.command = ["/usr/bin/quickshell", "ipc", "--path", shellConfig, "call", "shell", "capture", String(handoffValue)];
        shellHandoff.running = true;
    }
    function handoffComplete() {
        handoffPending = false;
        handoffDone = true;
        handoffTimeout.stop();
        if (opening) updateSelection();
        else if (finishing) finishSession();
    }

    function updateSelection() {
        if (opening) {
            if (snapshotFailed) failSession("Could not load a monitor snapshot");
            else if (snapshotsReady && handoffDone) {
                active = true;
                opening = false;
            }
        } else if (active && !recording && !snapshotsReady) {
            failSession("A captured display is no longer available at its original size");
        }
    }

    function openSessionData(directory, next, sessionId = 0, client = null) {
        if (active || opening || finishing || handoffPending || shellHandoff.running || exporter.running || recorder.running || !directory) return false;
        if (!next || !next.outputs || !next.outputs.length) return false;
        sessionDirectory = directory;
        workerSessionId = sessionId;
        failure = ""; error = ""; recording = false; exporting = false; firstFrames = ({});
        heldKeys = ({}); closePending = false; recordPending = false;
        preferences = next.preferences || preferences;
        includeCursor = next.mode !== "share" && !!preferences.cursor;
        recordSpeakers = !!preferences.recordSpeakers;
        recordMic = !!preferences.recordMic;
        recordFps = recordingRates.includes(preferences.recordFps) ? preferences.recordFps : 60;
        recordQuality = recordingQualities.includes(preferences.recordQuality) ? preferences.recordQuality : "medium";
        const saved = next.mode === "share" ? null : next.selection || preferences[next.mode];
        let rect = saved;
        if (saved && saved.monitor) {
            const output = next.outputs.find(o => o.name === saved.monitor);
            if (output) {
                const box = Geometry.captureBox(output);
                const sx = output.width > 0 ? box.width / output.width : 1;
                const sy = output.height > 0 ? box.height / output.height : 1;
                rect = {x: box.x + saved.x * sx, y: box.y + saved.y * sy, width: saved.width * sx, height: saved.height * sy};
            } else {
                rect = null;
            }
        }
        selection = Geometry.restore(rect, next.outputs);
        shareSelection = null;
        strokes = []; draft = null; dragging = false; tool = "";
        current = (next.outputs.find(o => o.focused) || next.outputs[0]).name;
        data = next;
        sessionClient = client;
        opening = true;
        handoff(true);
        Qt.callLater(updateSelection);
        return true;
    }

    function openSession(directory, client = null) {
        if (!directory) return false;
        sessionDirectory = directory;
        try {
            sessionFile.reload();
            const next = JSON.parse(sessionFile.text());
            return openSessionData(directory, next, 0, client);
        } catch (error) { console.warn("Could not open capture session:", error); return false }
    }
    function remember() {
        if (sharing || !data.outputs.length) return;
        const next = Object.assign({}, preferences, {cursor: includeCursor, recordSpeakers: recordSpeakers, recordMic: recordMic, recordFps: recordFps, recordQuality: recordQuality});
        if (selected) next[data.mode] = selection;
        preferences = next;
        savePreferences();
    }
    function cycleRecordingFps() {
        recordFps = recordingRates[(recordingRates.indexOf(recordFps) + 1) % recordingRates.length];
        remember();
    }
    function cycleRecordingQuality() {
        recordQuality = recordingQualities[(recordingQualities.indexOf(recordQuality) + 1) % recordingQualities.length];
        remember();
    }
    function savePreferences() {
        const value = JSON.stringify(preferences);
        if (value === savedPreferences) return;
        if (worker.running) {
            savedPreferences = value;
            sendWorker({action: "preferences", data: preferences});
            return;
        }
        if (settingsWriter.running) return;
        savedPreferences = value;
        settingsWriter.command = [helper, "capture", "preferences", value];
        settingsWriter.running = true;
    }
    function undo() { strokes = strokes.slice(0, -1); }
    function shareRegion() {
        shareSelection = selection;
        closeSession();
    }
    function cancelSelection(force = false) {
        shareSelection = null;
        closeSession(force);
    }
    function failSession(reason) {
        failure = reason;
        console.warn("Capture selector: " + reason);
        cancelSelection(true);
    }
    function closeSession(force = false) {
        if (finishing) return;
        if (!force && (Object.keys(heldKeys).length || dragging)) { closePending = true; return }
        closePending = false; recordPending = false;
        heldKeys = ({}); dragging = false;
        recordDelay.stop();
        opening = false;
        active = false;
        recording = false;
        exporting = false;
        sessionClient = null;
        finishing = true;
        if (handoffValue || handoffPending || shellHandoff.running) handoff(false);
        else finishSession();
    }
    function finishSession() {
        if (settingsWriter.running) { finishAfterSettings = true; return; }
        finishAfterSettings = false;
        finishing = false;
        const sid = workerSessionId;
        workerSessionId = 0;
        if (sid > 0 && worker.running) {
            sendWorker({
                action: "sessionDone",
                sessionId: sid,
                selection: sharing ? shareSelection : null,
                error: failure || null
            });
        } else if (sessionDirectory) {
            const result = {done: true, completedAt: Date.now(), session: sessionDirectory};
            if (sharing) result.selection = shareSelection;
            if (failure) result.error = failure;
            resultFile.setText(JSON.stringify(result));
        }
        if (!persistent) { Qt.quit(); return }
        data = {outputs: [], mode: "region", selection: null};
    }
    function logicalKey(key) { return [Qt.Key_Super_L, Qt.Key_Super_R].includes(key) ? Qt.Key_Meta : key; }
    function keyIdentity(key, scanCode) { return scanCode ? "scan:" + scanCode : "key:" + logicalKey(key); }
    function keyPressed(key, modifiers, repeat, scanCode = 0) {
        if (repeat) return;
        const next = Object.assign({}, heldKeys);
        next[keyIdentity(key, scanCode)] = logicalKey(key);
        for (const [flag, code] of [[Qt.ControlModifier, Qt.Key_Control], [Qt.ShiftModifier, Qt.Key_Shift],
                                   [Qt.AltModifier, Qt.Key_Alt], [Qt.MetaModifier, Qt.Key_Meta],
                                   [Qt.GroupSwitchModifier, Qt.Key_AltGr]])
            if ((modifiers & flag) && !Object.values(next).includes(code)) next[keyIdentity(code, 0)] = code;
        heldKeys = next;
    }
    function keyReleased(key, repeat, scanCode = 0) {
        if (repeat) return;
        const next = Object.assign({}, heldKeys);
        delete next[keyIdentity(key, scanCode)];
        delete next[keyIdentity(key, 0)];
        heldKeys = next;
        if (closePending || recordPending) Qt.callLater(finishInput);
    }
    function finishInput() {
        if (Object.keys(heldKeys).length || dragging) return;
        if (closePending) closeSession();
        else if (recordPending) startRecording();
    }
    function noteFrame(name) {
        if (!active || firstFrames[name]) return;
        const frames = Object.assign({}, firstFrames); frames[name] = Date.now(); firstFrames = frames;
    }

    function beginRecording() {
        const scale = Geometry.exportScale(selection, data.outputs);
        const w = Math.floor((selection.width * scale) / 2) * 2;
        const h = Math.floor((selection.height * scale) / 2) * 2;
        if (w < 2 || h < 2) return;
        remember();
        recordSelection = Object.assign({}, selection);
        recordArguments = [helper, "capture", "--session", sessionDirectory, "record", "desktop",
                           String(selection.x), String(selection.y), String(selection.width), String(selection.height),
                           includeCursor ? "yes" : "no",
                           "--fps", String(recordFps), "--quality", recordQuality];
        if (recordSpeakers) recordArguments.push("--speakers");
        if (recordMic) recordArguments.push("--mic");
        if (Object.keys(heldKeys).length) recordPending = true;
        else startRecording();
    }
    function startRecording() { recordPending = false; heldKeys = ({}); recording = true; handoff(false); recordDelay.start(); }

    function exportRegion() {
        if (exporting) return;
        exporting = true;
        error = "";
        remember();
        if (!sendWorker({
            action: "exportRegion",
            sessionId: workerSessionId,
            selection: selection,
            includeCursor: includeCursor
        })) {
            failSession("Capture worker is unavailable");
        }
    }

    function exportImage(item, scale) {
        if (exporting) return;
        exporting = true;
        error = "";
        remember();
        const pixelRatio = item.Screen.devicePixelRatio || 1;
        const directory = sessionDirectory;
        const sid = workerSessionId;
        const started = item.grabToImage(result => {
            if (!active || !exporting || directory !== sessionDirectory) return;
            if (!result.saveToFile(data.render)) {
                failSession("Could not render the selected image");
                return;
            }
            if (sid > 0 && worker.running) {
                sendWorker({action: "exportRender", sessionId: sid, path: data.render});
            } else {
                exporter.running = true;
            }
        }, Qt.size(Math.max(1, Math.round(item.width * scale / pixelRatio)), Math.max(1, Math.round(item.height * scale / pixelRatio))));
        if (!started) failSession("Could not start rendering the selected image");
    }

    Process {
        id: worker
        command: [root.helper, "capture", "daemon"]
        running: root.persistent
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => {
                try {
                    const msg = JSON.parse(line);
                    if (msg.event === "ready") {
                        root.workerReady = true;
                    } else if (msg.event === "flash") {
                        root.triggerFlash(msg.x, msg.y, msg.width, msg.height, msg.radius);
                    } else if (msg.event === "open") {
                        const accepted = root.openSessionData(msg.directory, msg.session, msg.sessionId || 0, null);
                        if (!accepted && msg.sessionId) {
                            root.sendWorker({action: "sessionDone", sessionId: msg.sessionId, selection: null, error: "The capture UI is already busy"});
                        }
                    } else if (msg.event === "exportResult") {
                        if (!root.active || !root.exporting || msg.sessionId !== root.workerSessionId) return;
                        root.exporting = false;
                        if (msg.ok) root.closeSession();
                        else root.failSession(msg.error || "Could not save or copy the image");
                    } else if (msg.event === "cancel") {
                        if (msg.sessionId === root.workerSessionId && (root.active || root.opening) && !root.recording)
                            root.cancelSelection(true);
                    } else if (msg.event === "recordingStopped") {
                        if (root.recording) { root.active = false; root.recording = false; }
                    }
                } catch (err) {
                    console.warn("Capture worker message error:", err);
                }
            }
        }
        onExited: (code, status) => {
            root.workerReady = false;
            if (root.persistent) workerRestart.restart();
        }
    }
    Timer {
        id: workerRestart
        interval: 500
        onTriggered: { if (root.persistent && !worker.running) worker.running = true; }
    }

    Process {
        id: settingsWriter
        onExited: (code, status) => {
            if (code !== 0) savedPreferences = "";
            else root.savePreferences();
            if (root.finishAfterSettings && !running) root.finishSession();
        }
    }

    FileView {
        id: sessionFile
        path: root.sessionDirectory && root.workerSessionId === 0 ? root.sessionDirectory + "/session.json" : ""
        preload: false
        blockLoading: true
        blockAllReads: true
        printErrors: false
    }
    FileView { id: resultFile; path: root.sessionDirectory ? root.sessionDirectory + "/result.json" : ""; preload: false; blockWrites: true; atomicWrites: true; printErrors: false }
    Component.onCompleted: {
        connectShell();
        if (!persistent && !openSession(Quickshell.env("DOTFILES_CAPTURE_SESSION"))) Qt.quit();
    }
    IpcHandler {
        target: "capture"
        function open(directory: string): bool { return root.openSession(directory) }
        function flash(x: real, y: real, width: real, height: real, radius: int): void { root.triggerFlash(x, y, width, height, radius) }
        function cancel(): void { if ((root.active || root.opening) && !root.recording) root.cancelSelection(true) }
        function cancelSession(directory: string): void {
            if (directory === root.sessionDirectory && (root.active || root.opening) && !root.recording)
                root.cancelSelection(true);
        }
        function recordingStopped(): void { if (root.recording) { root.active = false; root.recording = false; } }
        function status(): string { return JSON.stringify({active: root.active || root.opening || root.finishing || recorder.running, ready: !root.persistent || (root.warmed && root.workerReady), fastHandoff: root.handoffReady, outputs: root.data.outputs.length, frames: root.firstFrames}) }
    }
    CaptureEndpoint {
        endpoint: root.persistent ? "dotfiles-capture.sock" : ""
        onRequest: (message, client) => {
            if (message.action === "flash") {
                root.triggerFlash(message.x, message.y, message.width, message.height, message.radius || 0);
                reply(client, {accepted: true});
                return;
            }
            if (message.action !== "open" || typeof message.directory !== "string") return;
            const accepted = root.openSession(message.directory, message.keepAlive ? client : null);
            reply(client, {accepted: accepted, pid: Quickshell.processId});
        }
        onDisconnected: client => {
            if (client === root.sessionClient && (root.opening || (root.active && !root.recording)))
                root.cancelSelection(true);
        }
    }
    Component {
        id: shellConnectionFactory
        Socket {
            id: connection
            path: Quickshell.env("XDG_RUNTIME_DIR") + "/dotfiles-capture-shell.sock"
            connected: true
            onConnectionStateChanged: {
                if (root.shellConnection !== connection) return;
                if (connected) root.sendHandoff();
                else if (root.handoffPending) root.legacyHandoff();
            }
            onError: { if (root.shellConnection === connection) root.legacyHandoff(); }
            parser: SplitParser {
                onRead: line => {
                    if (root.shellConnection !== connection) return;
                    try {
                        const result = JSON.parse(line);
                        if (root.handoffPending && result.id === root.handoffId && result.accepted) root.handoffComplete();
                    } catch (error) { root.legacyHandoff(); }
                }
            }
        }
    }
    Timer { id: handoffTimeout; interval: 200; onTriggered: root.legacyHandoff() }
    Process {
        id: shellHandoff
        onExited: {
            if (root.shellHandoffId === root.handoffId) root.handoffComplete();
            else if (root.handoffPending) root.legacyHandoff();
        }
    }
    Timer { interval: 3000; running: root.opening; onTriggered: root.failSession("Timed out preparing the screenshot selector") }
    Timer {
        interval: 1500
        running: root.active && !root.recording && !root.selectorReady
        onTriggered: root.failSession("The capture selector did not get a frame and keyboard focus on the selected displays")
    }
    Timer {
        interval: 500
        running: root.closePending || root.recordPending
        onTriggered: {
            if (root.closePending) root.closeSession(true);
            else root.failSession("Timed out waiting for the recording shortcut to release");
        }
    }
    PanelWindow {
        id: warmup
        visible: root.persistent && !root.warmed && !root.active && Quickshell.screens.length > 0
        anchors { top: true; left: true }
        implicitWidth: 1; implicitHeight: 1
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        mask: Region {}
        WlrLayershell.namespace: "dotfiles-capture-warmup"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        Connections { target: warmup.contentItem.Window.window; function onFrameSwapped() { root.warmed = true } }
    }
    Process {
        id: exporter
        command: [root.helper, "capture", "--session", root.sessionDirectory, "export"]
        onExited: (code, status) => {
            if (!root.active || !root.exporting) return;
            root.exporting = false;
            if (code === 0) root.closeSession();
            else root.failSession("Could not save or copy the image");
        }
    }
    Timer {
        interval: 10000
        running: root.exporting
        onTriggered: {
            root.failSession("Timed out saving the screenshot");
            exporter.running = false;
        }
    }
    Timer {
        id: recordDelay
        interval: 180
        onTriggered: { recorder.command = root.recordArguments; recorder.running = true }
    }
    Process {
        id: recorder
        onExited: (code, status) => {
            if (code === 0) root.closeSession();
            else { root.recording = false; root.error = "Recording failed. Check dotfiles-hyprland-record.service in the user journal." }
        }
    }
    Variants {
        id: surfaces
        model: Quickshell.screens
        delegate: CaptureSurface {
            required property var modelData
            controller: root
            screen: modelData
            display: root.data.outputs.find(o => o.name === modelData.name)
                || ({name: modelData.name, x: 0, y: 0, width: 0, height: 0, scale: 1, plain: "", cursor: ""})
        }
    }
    Variants {
        model: root.recording ? root.data.outputs : []
        delegate: RecordingShade {
            required property var modelData
            display: modelData
            selection: root.recordSelection
        }
    }
}
