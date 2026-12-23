import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

Scope {
    id: root
    required property var shell
    property bool fixture: shell.fixture
    property var fixtureData: shell.fixtureData

    readonly property var candidates: (fixture ? fixtureData.cameraNodes || [] : Pipewire.nodes.values)
        .filter(n => n && !n.audio)
    readonly property var cameraSources: candidates.filter(n =>
        n.properties?.["media.class"] === "Video/Source" && n.properties?.["media.role"] === "Camera")
    readonly property var cameraLinks: (fixture ? fixtureData.cameraLinks || [] : Pipewire.linkGroups.values)
        .filter(link => link && link.source && cameraSources.some(node => node.id === link.source.id))
    readonly property var activeCameras: [...new Set(
        cameraLinks.filter(link => link.state === PwLinkState.Active).map(link => link.source)
    )]
    readonly property bool cameraInUse: activeCameras.length > 0
    readonly property var activeCameraNames: activeCameras.map(n => n.description || n.name)
    readonly property bool virtualCameraStreaming: activeCameras.some(n => n.name === "waytuber-camera")

    property bool waytuberActive: false
    property bool waytuberEnabled: false
    property bool waytuberStreaming: false
    property var activeModel: ({id: "", name: "", kind: "", expressions: []})
    property var models: []
    property string activeExpression: "neutral"
    property var trackingConfig: ({
        mic_enabled: false,
        mic_threshold: 0.025,
        mic_gain: 5.5,
        vmc_enabled: false,
        vmc_port: 39539,
        camera_portal_enabled: false,
        idle_enabled: true
    })
    property var cameraConfig: ({
        width: 1280,
        height: 720,
        fps: 30,
        background: {r: 18, g: 22, b: 34, a: 255},
        lazy_render: true
    })
    property bool busy: false
    property string error: ""

    readonly property bool indicatorVisible: cameraInUse || waytuberActive
    readonly property string backgroundKey: {
        const bg = cameraConfig?.background;
        if (!bg) return "studio";
        if (bg.a === 0) return "transparent";
        if (bg.r === 0 && bg.g === 255 && bg.b === 0 && bg.a === 255) return "chroma";
        return "studio";
    }
    readonly property string summary: {
        if (waytuberActive) {
            if (waytuberStreaming || virtualCameraStreaming) return "Waytuber streaming (" + (activeModel.name || "avatar") + ")";
            if (waytuberEnabled) return "Waytuber ready (" + (activeModel.name || "avatar") + ")";
            return "Waytuber (camera off)";
        }
        if (cameraInUse) return "Camera active (" + activeCameraNames.join(", ") + ")";
        return "Camera";
    }

    function applyStatus(status) {
        if (!status || typeof status !== "object") return;
        waytuberActive = !!status.running;
        waytuberEnabled = !!status.camera_enabled;
        waytuberStreaming = !!status.camera_streaming;
        if (status.active_model) activeModel = status.active_model;
        if (typeof status.active_expression === "string") activeExpression = status.active_expression;
        if (status.tracking?.config) trackingConfig = status.tracking.config;
        if (status.camera_config) cameraConfig = status.camera_config;
        error = "";
    }

    function decodeBusctlJson(raw) {
        const outer = JSON.parse(raw);
        if (!outer || !Array.isArray(outer.data) || typeof outer.data[0] !== "string") return null;
        return JSON.parse(outer.data[0]);
    }

    function refresh() {
        if (fixture) {
            const fx = fixtureData.waytuber;
            if (fx) {
                applyStatus(fx.status || fx);
                models = fx.models || [];
            } else {
                waytuberActive = false;
                waytuberEnabled = false;
                waytuberStreaming = false;
                models = [];
            }
            return;
        }
        if (!statusReader.running) statusReader.running = true;
    }

    function refreshModels() {
        if (fixture || !waytuberActive) return;
        if (!modelsReader.running) modelsReader.running = true;
    }

    function runAction(args, refreshModelListAfter) {
        if (fixture) {
            shell.fixtureEvent("camera", {args: args});
            return;
        }
        if (actionRunner.running) return;
        error = "";
        busy = true;
        actionRunner.refreshModelsAfter = !!refreshModelListAfter;
        actionRunner.command = [
            "busctl", "--user", "-j", "call",
            "io.github.waytuber.Daemon",
            "/io/github/waytuber/Daemon",
            "io.github.waytuber.Daemon"
        ].concat(args);
        actionRunner.running = true;
    }

    function toggleCamera() {
        runAction(["ToggleCamera"], false);
    }

    function loadModel(spec) {
        if (!spec) return;
        runAction(["LoadModel", "s", spec], true);
    }

    function pickModel() {
        if (fixture) {
            shell.fixtureEvent("camera", {action: "pick"});
            return;
        }
        shell.panel = "";
        Quickshell.execDetached([
            "busctl", "--user", "call",
            "io.github.waytuber.Daemon",
            "/io/github/waytuber/Daemon",
            "io.github.waytuber.Daemon",
            "PickModel"
        ]);
    }

    function setExpression(name) {
        if (!name) return;
        runAction(["SetExpression", "s", name, "d", "1.0", "b", "true"], false);
    }

    function updateTracking(patch) {
        const cfg = Object.assign({}, trackingConfig, patch);
        runAction([
            "ConfigureTracking", "bddbqbb",
            cfg.mic_enabled ? "true" : "false",
            String(cfg.mic_threshold ?? 0.025),
            String(cfg.mic_gain ?? 5.5),
            cfg.vmc_enabled ? "true" : "false",
            String(cfg.vmc_port ?? 39539),
            cfg.camera_portal_enabled ? "true" : "false",
            cfg.idle_enabled ? "true" : "false"
        ], false);
    }

    function setBackground(bgName) {
        const cfg = cameraConfig || {};
        runAction([
            "ConfigureCamera", "uuusb",
            String(cfg.width ?? 1280),
            String(cfg.height ?? 720),
            String(cfg.fps ?? 30),
            bgName,
            cfg.lazy_render === false ? "false" : "true"
        ], false);
    }

    function resetPose() {
        runAction(["ResetPose"], false);
    }

    onCameraSourcesChanged: {
        if (!fixture) probeDelay.restart();
    }

    Component.onCompleted: refresh()

    Connections {
        target: root.shell
        function onPanelChanged() {
            if (root.shell.panel === "camera") {
                root.refresh();
                root.refreshModels();
            }
        }
        function onFixtureDataChanged() {
            if (root.fixture) root.refresh();
        }
    }

    Timer {
        id: probeDelay
        interval: 250
        onTriggered: root.refresh()
    }

    Timer {
        interval: 2500
        repeat: true
        running: !root.fixture && (root.shell.panel === "camera" || root.waytuberActive)
        onTriggered: root.refresh()
    }

    Timer {
        interval: 10000
        repeat: true
        running: !root.fixture && !root.waytuberActive
        onTriggered: root.refresh()
    }

    Process {
        id: statusReader
        command: [
            "busctl", "--user", "-j", "call",
            "io.github.waytuber.Daemon",
            "/io/github/waytuber/Daemon",
            "io.github.waytuber.Daemon",
            "GetStatus"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = root.decodeBusctlJson(text);
                    if (data) {
                        const wasActive = root.waytuberActive;
                        root.applyStatus(data);
                        if (!wasActive || root.models.length === 0) root.refreshModels();
                    }
                } catch (e) {
                    root.waytuberActive = false;
                }
            }
        }
        onExited: (code, status) => {
            if (code !== 0) {
                root.waytuberActive = false;
                root.waytuberEnabled = false;
                root.waytuberStreaming = false;
            }
        }
    }

    Process {
        id: modelsReader
        command: [
            "busctl", "--user", "-j", "call",
            "io.github.waytuber.Daemon",
            "/io/github/waytuber/Daemon",
            "io.github.waytuber.Daemon",
            "ListModels"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const list = root.decodeBusctlJson(text);
                    if (Array.isArray(list)) root.models = list;
                } catch (e) {}
            }
        }
    }

    Process {
        id: actionRunner
        property bool refreshModelsAfter: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = root.decodeBusctlJson(text);
                    if (parsed && typeof parsed.running === "boolean") {
                        root.applyStatus(parsed);
                    }
                } catch (e) {}
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const msg = text.trim();
                if (msg) root.error = msg;
            }
        }
        onExited: (code, status) => {
            root.busy = false;
            if (code === 0) root.error = "";
            root.refresh();
            if (refreshModelsAfter) root.refreshModels();
        }
    }

    PwObjectTracker { objects: root.fixture ? [] : root.candidates }
    PwObjectTracker { objects: root.fixture ? [] : root.cameraLinks }
}
