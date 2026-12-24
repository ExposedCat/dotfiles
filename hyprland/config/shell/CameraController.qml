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
    readonly property var physicalCameras: cameraSources.filter(n => n.name !== "waytuber-camera")
    readonly property var cameraLinks: (fixture ? fixtureData.cameraLinks || [] : Pipewire.linkGroups.values)
        .filter(link => link && link.source
            && link.target?.name !== "dotfiles-camera-preview"
            && cameraSources.some(node => node.id === link.source.id))
    readonly property var activeCameras: [...new Set(
        cameraLinks.filter(link => link.state === PwLinkState.Active).map(link => link.source)
    )]
    readonly property bool cameraInUse: activeCameras.length > 0
    readonly property var activeCameraNames: activeCameras.map(n => n.description || n.name)
    readonly property bool virtualCameraStreaming: activeCameras.some(n => n.name === "waytuber-camera")

    property string defaultCameraName: ""
    readonly property var defaultCamera: {
        if (cameraSources.length === 0) return null;
        if (defaultCameraName.length > 0) {
            const match = cameraSources.find(n => n.name === defaultCameraName);
            if (match) return match;
        }
        return physicalCameras.length > 0 ? physicalCameras[0] : cameraSources[0];
    }
    readonly property string defaultCameraLabel: defaultCamera
        ? (defaultCamera.description || defaultCamera.name) : "No camera"

    property bool waytuberActive: false
    property bool waytuberEnabled: false
    property bool waytuberStreaming: false
    property string activeModelId: ""
    property string activeModelName: ""
    property var expressions: ["neutral"]
    property var models: []
    property string activeExpression: "neutral"
    property bool micEnabled: false
    property real micThreshold: 0.008
    property real micGain: 14.0
    property bool vmcEnabled: false
    property int vmcPort: 39539
    property bool faceCamEnabled: false
    property bool faceCamActive: false
    property bool faceDetected: false
    property bool debugOverlay: false
    property bool calibrated: false
    property bool calibrationOpen: false
    property var calibrationState: ({
        active: false,
        completed: false,
        step_id: "idle",
        step_title: "",
        instruction: "",
        step_index: 0,
        total_steps: 6,
        step_progress: 0,
        hold_progress: 0,
        face_detected: false,
        hands_detected: 0,
        checklist: [],
        profile_saved: false
    })
    property string trackingCameraDevice: ""
    property bool idleEnabled: true
    property int camWidth: 1280
    property int camHeight: 720
    property int camFps: 30
    property bool camLazyRender: true
    property string backgroundKey: "studio"
    property double ignorePollUntil: 0

    property bool previewActive: false
    property bool previewExpanded: false
    property bool previewMirrored: true
    property string previewFrameUrl: ""
    property string previewTargetSerial: ""
    property string previewCameraName: ""
    property bool previewPendingRestart: false
    property int previewRetries: 0

    readonly property bool waytuberOn: waytuberActive && waytuberEnabled
    readonly property bool cameraLive: waytuberOn && (cameraInUse || waytuberStreaming)
    readonly property bool indicatorVisible: waytuberOn || cameraInUse
    readonly property bool overviewVisible: waytuberActive || cameraSources.length > 0

    readonly property string summary: {
        if (cameraLive) return "Waytuber streaming (" + (activeModelName || "avatar") + ")";
        if (waytuberOn) return "Waytuber ready (" + (activeModelName || "avatar") + ")";
        if (cameraInUse) return "Camera in use (" + activeCameraNames.join(", ") + ")";
        return defaultCamera ? "Camera (" + defaultCameraLabel + ")" : "Camera";
    }

    function nodeSerial(node) {
        if (!node) return "";
        const s = node.properties?.["object.serial"];
        return s !== undefined && s !== null && String(s).length > 0 ? String(s) : String(node.id);
    }

    function applyStatus(status, fromPoll) {
        if (!status || typeof status !== "object") return;
        if (fromPoll && Date.now() < ignorePollUntil) return;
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
            if (debugOverlay !== !!tc.debug_overlay) debugOverlay = !!tc.debug_overlay;
        }
        const nextFaceActive = !!status.tracking?.camera_portal_active;
        if (faceCamActive !== nextFaceActive) faceCamActive = nextFaceActive;
        const nextFaceDet = !!status.tracking?.face_detected;
        if (faceDetected !== nextFaceDet) faceDetected = nextFaceDet;
        const nextCal = !!status.tracking?.calibrated;
        if (calibrated !== nextCal) calibrated = nextCal;
        const nextTrackDev = status.tracking?.active_camera_device || status.tracking?.config?.camera_device || "";
        if (trackingCameraDevice !== nextTrackDev) trackingCameraDevice = nextTrackDev;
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
    }

    function decodeBusctlJson(raw) {
        const outer = JSON.parse(raw);
        if (!outer || !Array.isArray(outer.data) || typeof outer.data[0] !== "string") return null;
        return JSON.parse(outer.data[0]);
    }

    function refreshDefaultCamera() {
        if (fixture) {
            defaultCameraName = fixtureData.defaultCameraName || "";
            return;
        }
        if (!defaultCamReader.running) defaultCamReader.running = true;
    }

    function selectDefaultCamera(node) {
        if (!node) return;
        defaultCameraName = node.name || "";
        if (fixture) {
            shell.fixtureEvent("camera", {action: "setDefault", id: node.id, name: node.name});
        } else {
            Quickshell.execDetached(["wpctl", "set-default", String(node.id)]);
            defaultCamSync.restart();
        }
        if (previewActive) startPreview(node);
    }

    function startPreview(node) {
        const target = node || defaultCamera;
        if (!target) return;
        const serial = nodeSerial(target);
        const name = target.description || target.name || "Camera";
        previewActive = true;
        previewCameraName = name;
        previewRetries = 0;
        if (fixture) {
            previewFrameUrl = fixtureData.cameraPreviewUrl || "";
            shell.fixtureEvent("camera", {action: "previewStart", id: target.id, name: name});
            return;
        }
        if (previewProc.running && previewTargetSerial === serial && !previewPendingRestart) return;
        previewFrameUrl = "";
        previewTargetSerial = serial;
        if (previewProc.running) {
            previewPendingRestart = true;
            previewProc.running = false;
        } else {
            previewPendingRestart = false;
            previewProc.running = true;
        }
    }

    function stopPreview() {
        previewActive = false;
        previewExpanded = false;
        previewFrameUrl = "";
        previewTargetSerial = "";
        previewPendingRestart = false;
        previewRetries = 0;
        if (previewProc.running) previewProc.running = false;
        if (fixture) shell.fixtureEvent("camera", {action: "previewStop"});
    }

    function togglePreview() {
        if (previewActive) stopPreview();
        else startPreview(defaultCamera);
    }

    function togglePreviewExpanded() {
        if (!previewActive) {
            startPreview(defaultCamera);
            previewExpanded = true;
            return;
        }
        previewExpanded = !previewExpanded;
    }

    function togglePreviewMirrored() {
        previewMirrored = !previewMirrored;
    }

    function refresh() {
        refreshDefaultCamera();
        if (fixture) {
            const fx = fixtureData.waytuber;
            if (fx) {
                applyStatus(fx.status || fx, false);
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

    function dispatch(args) {
        if (fixture) {
            shell.fixtureEvent("camera", {args: args});
            return;
        }
        ignorePollUntil = Date.now() + 900;
        Quickshell.execDetached([
            "busctl", "--user", "call",
            "io.github.waytuber.Daemon",
            "/io/github/waytuber/Daemon",
            "io.github.waytuber.Daemon"
        ].concat(args));
        postActionSync.restart();
    }

    function setCameraEnabled(enabled) {
        waytuberEnabled = !!enabled;
        if (!enabled && previewActive && defaultCamera?.name === "waytuber-camera") {
            stopPreview();
        }
        dispatch(["SetCameraEnabled", "b", enabled ? "true" : "false"]);
    }

    function loadModel(model) {
        if (!model) return;
        activeModelId = model.id || "";
        activeModelName = model.name || "";
        if (Array.isArray(model.expressions) && model.expressions.length > 0) {
            expressions = model.expressions;
        }
        dispatch(["LoadModel", "s", model.source || model.id]);
    }

    function pickModel() {
        if (fixture) {
            shell.fixtureEvent("camera", {action: "pick"});
            return;
        }
        stopPreview();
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
        activeExpression = name;
        dispatch(["SetExpression", "s", name, "d", "1.0", "b", "true"]);
    }

    function toggleFaceCam() {
        faceCamEnabled = !faceCamEnabled;
        sendTracking();
    }

    function toggleMic() {
        micEnabled = !micEnabled;
        sendTracking();
    }

    function toggleVmc() {
        vmcEnabled = !vmcEnabled;
        sendTracking();
    }

    function toggleDebugOverlay() {
        debugOverlay = !debugOverlay;
        dispatch(["SetDebugOverlay", "b", debugOverlay ? "true" : "false"]);
    }

    function selectTrackingCamera(node) {
        const target = node ? (node.name || node.description || "") : "auto";
        trackingCameraDevice = node ? (node.description || node.name || "") : "";
        dispatch(["SetTrackingCamera", "s", target]);
    }

    function sendTracking() {
        dispatch([
            "ConfigureTracking", "bddbqbb",
            micEnabled ? "true" : "false",
            String(micThreshold),
            String(micGain),
            vmcEnabled ? "true" : "false",
            String(vmcPort),
            faceCamEnabled ? "true" : "false",
            idleEnabled ? "true" : "false"
        ]);
    }

    function cycleBackground() {
        const order = ["studio", "chroma", "transparent"];
        const next = order[(order.indexOf(backgroundKey) + 1) % order.length];
        backgroundKey = next;
        dispatch([
            "ConfigureCamera", "uuusb",
            String(camWidth),
            String(camHeight),
            String(camFps),
            next,
            camLazyRender ? "true" : "false"
        ]);
    }

    function waytuberCameraNode() {
        return cameraSources.find(n => n.name === "waytuber-camera") || defaultCamera;
    }

    function applyCalibrationState(data) {
        if (!data || typeof data !== "object") return;
        calibrationState = data;
        if (typeof data.profile_saved === "boolean" && calibrated !== data.profile_saved) {
            calibrated = data.profile_saved;
        }
    }

    function runCalibrationMethod(method) {
        if (fixture) {
            shell.fixtureEvent("camera", {action: method});
            return;
        }
        calActionProc.command = [
            "busctl", "--user", "-j", "call",
            "io.github.waytuber.Daemon",
            "/io/github/waytuber/Daemon",
            "io.github.waytuber.Daemon",
            method
        ];
        calActionProc.running = true;
    }

    function openCalibration() {
        calibrationOpen = true;
        shell.panel = "";
        previewExpanded = false;
        const target = waytuberCameraNode();
        if (target) startPreview(target);
        if (fixture) {
            if (fixtureData.calibration) applyCalibrationState(fixtureData.calibration);
            shell.fixtureEvent("camera", {action: "StartCalibration"});
            return;
        }
        runCalibrationMethod("StartCalibration");
    }

    function closeCalibration() {
        const wasActive = !!calibrationState.active;
        calibrationOpen = false;
        if (shell.panel !== "camera") stopPreview();
        if (fixture) {
            shell.fixtureEvent("camera", {action: "CancelCalibration"});
            return;
        }
        if (wasActive) runCalibrationMethod("CancelCalibration");
        postActionSync.restart();
    }

    function calibrationNext() { runCalibrationMethod("CalibrationNext"); }
    function calibrationBack() { runCalibrationMethod("CalibrationBack"); }
    function calibrationSkip() { runCalibrationMethod("CalibrationSkip"); }
    function resetCalibration() { runCalibrationMethod("ResetCalibration"); }

    function resetPose() {
        dispatch(["Recalibrate"]);
    }

    onCameraSourcesChanged: {
        if (!fixture) probeDelay.restart();
        if (calibrationOpen) {
            const wt = waytuberCameraNode();
            if (wt && (!previewActive || nodeSerial(wt) !== previewTargetSerial)) {
                startPreview(wt);
            }
            return;
        }
        if (previewActive && defaultCamera && nodeSerial(defaultCamera) !== previewTargetSerial) {
            startPreview(defaultCamera);
        } else if (previewActive && cameraSources.length === 0) {
            stopPreview();
        }
    }

    Component.onCompleted: refresh()

    Connections {
        target: root.shell
        function onPanelChanged() {
            if (root.shell.panel === "camera") {
                root.refresh();
                root.refreshModels();
            } else if (!root.calibrationOpen && (root.previewActive || root.previewExpanded)) {
                root.stopPreview();
            }
        }
        function onPillHiddenChanged() {
            if (root.shell.pillHidden && !root.calibrationOpen && (root.previewActive || root.previewExpanded)) {
                root.stopPreview();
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
        id: defaultCamSync
        interval: 250
        onTriggered: root.refreshDefaultCamera()
    }

    Timer {
        id: previewWatchdog
        interval: 3500
        running: !root.fixture && root.previewActive && root.previewFrameUrl.length === 0
        onTriggered: {
            if (!root.previewActive || root.previewFrameUrl.length > 0) return;
            if (root.previewRetries < 1 && root.defaultCamera) {
                root.previewRetries += 1;
                root.previewTargetSerial = root.nodeSerial(root.defaultCamera);
                if (previewProc.running) {
                    root.previewPendingRestart = true;
                    previewProc.running = false;
                } else {
                    previewProc.running = true;
                }
            } else {
                root.stopPreview();
            }
        }
    }

    Timer {
        id: calibrationPoller
        interval: 140
        repeat: true
        running: !root.fixture && root.calibrationOpen
        onTriggered: {
            if (!calStateReader.running && !calActionProc.running) {
                calStateReader.running = true;
            }
        }
    }

    Timer {
        id: postActionSync
        interval: 600
        onTriggered: {
            root.ignorePollUntil = 0;
            root.refresh();
            root.refreshModels();
        }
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
        id: defaultCamReader
        command: ["pw-metadata", "-n", "default", "0", "default.video.source"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = text.match(/value:'(\{[^']+\})'/);
                if (m) {
                    try {
                        const parsed = JSON.parse(m[1]);
                        if (typeof parsed.name === "string" && root.defaultCameraName !== parsed.name) {
                            root.defaultCameraName = parsed.name;
                        }
                    } catch (e) {}
                }
            }
        }
    }

    Process {
        id: previewProc
        command: [root.shell.helper, "shell", "camera-preview", root.previewTargetSerial, "24"]
        stdout: SplitParser {
            onRead: line => {
                const trimmed = line.trim();
                if (trimmed.startsWith("file://") && root.previewActive && !root.previewPendingRestart) {
                    root.previewRetries = 0;
                    root.previewFrameUrl = trimmed;
                }
            }
        }
        onExited: (code, status) => {
            if (root.previewPendingRestart && root.previewActive && root.previewTargetSerial.length > 0) {
                root.previewPendingRestart = false;
                previewProc.running = true;
            } else if (root.previewActive) {
                root.previewActive = false;
                root.previewExpanded = false;
                root.previewFrameUrl = "";
            }
        }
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
                        root.applyStatus(data, true);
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
        id: calActionProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = root.decodeBusctlJson(text);
                    if (data) root.applyCalibrationState(data);
                } catch (e) {}
            }
        }
    }

    Process {
        id: calStateReader
        command: [
            "busctl", "--user", "-j", "call",
            "io.github.waytuber.Daemon",
            "/io/github/waytuber/Daemon",
            "io.github.waytuber.Daemon",
            "GetCalibrationState"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = root.decodeBusctlJson(text);
                    if (data) root.applyCalibrationState(data);
                } catch (e) {}
            }
        }
    }

    PwObjectTracker { objects: root.fixture ? [] : root.candidates }
    PwObjectTracker { objects: root.fixture ? [] : root.cameraLinks }
}
