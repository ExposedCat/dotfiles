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
    property string activeModelId: ""
    property string activeModelName: ""
    property var expressions: ["neutral"]
    property var models: []
    property string activeExpression: "neutral"
    property bool micEnabled: false
    property real micThreshold: 0.025
    property real micGain: 5.5
    property bool vmcEnabled: false
    property int vmcPort: 39539
    property bool faceCamEnabled: false
    property bool idleEnabled: true
    property int camWidth: 1280
    property int camHeight: 720
    property int camFps: 30
    property bool camLazyRender: true
    property string backgroundKey: "studio"
    property bool busy: false
    property string error: ""

    readonly property bool indicatorVisible: cameraInUse || waytuberActive
    readonly property string summary: {
        if (waytuberActive) {
            if (waytuberStreaming || virtualCameraStreaming) return "Waytuber streaming (" + (activeModelName || "avatar") + ")";
            if (waytuberEnabled) return "Waytuber ready (" + (activeModelName || "avatar") + ")";
            return "Waytuber (camera off)";
        }
        if (cameraInUse) return "Camera active (" + activeCameraNames.join(", ") + ")";
        return "Camera";
    }

    function applyStatus(status) {
        if (!status || typeof status !== "object") return;
        const nextActive = !!status.running;
        if (waytuberActive !== nextActive) waytuberActive = nextActive;
        const nextEnabled = !!status.camera_enabled;
        if (waytuberEnabled !== nextEnabled) waytuberEnabled = nextEnabled;
        const nextStreaming = !!status.camera_streaming;
        if (waytuberStreaming !== nextStreaming) waytuberStreaming = nextStreaming;

        if (status.active_model) {
            const id = status.active_model.id || "";
            const name = status.active_model.name || "";
            const exprs = Array.isArray(status.active_model.expressions) && status.active_model.expressions.length > 0
                ? status.active_model.expressions : ["neutral"];
            if (activeModelId !== id) activeModelId = id;
            if (activeModelName !== name) activeModelName = name;
            if (JSON.stringify(expressions) !== JSON.stringify(exprs)) expressions = exprs;
        }
        if (typeof status.active_expression === "string" && activeExpression !== status.active_expression) {
            activeExpression = status.active_expression;
        }
        const tc = status.tracking?.config;
        if (tc) {
            if (micEnabled !== !!tc.mic_enabled) micEnabled = !!tc.mic_enabled;
            if (tc.mic_threshold !== undefined) micThreshold = Number(tc.mic_threshold);
            if (tc.mic_gain !== undefined) micGain = Number(tc.mic_gain);
            if (vmcEnabled !== !!tc.vmc_enabled) vmcEnabled = !!tc.vmc_enabled;
            if (tc.vmc_port !== undefined) vmcPort = Number(tc.vmc_port);
            if (faceCamEnabled !== !!tc.camera_portal_enabled) faceCamEnabled = !!tc.camera_portal_enabled;
            if (idleEnabled !== !!tc.idle_enabled) idleEnabled = !!tc.idle_enabled;
        }
        const cc = status.camera_config;
        if (cc) {
            if (cc.width) camWidth = Number(cc.width);
            if (cc.height) camHeight = Number(cc.height);
            if (cc.fps) camFps = Number(cc.fps);
            camLazyRender = cc.lazy_render !== false;
            const bg = cc.background;
            const nextBg = !bg ? "studio"
                : bg.a === 0 ? "transparent"
                : (bg.r === 0 && bg.g === 255 && bg.b === 0 && bg.a === 255) ? "chroma" : "studio";
            if (backgroundKey !== nextBg) backgroundKey = nextBg;
        }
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
                const nextModels = fx.models || [];
                if (JSON.stringify(models) !== JSON.stringify(nextModels)) models = nextModels;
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

    function setCameraEnabled(enabled) {
        runAction(["SetCameraEnabled", "b", enabled ? "true" : "false"], false);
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
        if (!name || name === activeExpression) return;
        runAction(["SetExpression", "s", name, "d", "1.0", "b", "true"], false);
    }

    function setTracking(patch) {
        const mic = patch.mic !== undefined ? patch.mic : micEnabled;
        const vmc = patch.vmc !== undefined ? patch.vmc : vmcEnabled;
        const face = patch.face !== undefined ? patch.face : faceCamEnabled;
        const idle = patch.idle !== undefined ? patch.idle : idleEnabled;
        runAction([
            "ConfigureTracking", "bddbqbb",
            mic ? "true" : "false",
            String(micThreshold),
            String(micGain),
            vmc ? "true" : "false",
            String(vmcPort),
            face ? "true" : "false",
            idle ? "true" : "false"
        ], false);
    }

    function setBackground(bgName) {
        if (!bgName || bgName === backgroundKey) return;
        runAction([
            "ConfigureCamera", "uuusb",
            String(camWidth),
            String(camHeight),
            String(camFps),
            bgName,
            camLazyRender ? "true" : "false"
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
        interval: 3000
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
                    if (Array.isArray(list) && JSON.stringify(root.models) !== JSON.stringify(list)) {
                        root.models = list;
                    }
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
