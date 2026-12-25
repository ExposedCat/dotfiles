import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

ColumnLayout {
    id: root
    required property var shell
    required property var theme
    readonly property var stats: shell.stats
    readonly property var snapshot: stats.sample
    readonly property font valueFont: Qt.font({family: theme.fontFamily, pixelSize: theme.bodySize + 6, weight: theme.fontWeight, features: {"tnum": 1}})
    property string metric: "cpu"
    property var devices: []
    property bool networkUnavailable: false
    property var speedResult: null
    property string testPhase: ""
    property string testError: ""
    readonly property bool testing: testProcess.running || fixtureTest.running
    readonly property string resultPath: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/dotfiles/hyprland/internet-speed.json"
    function percent(value) { return typeof value !== "number" || !Number.isFinite(value) ? "—" : Math.round(value) + "%"; }
    function detail(key) {
        if (key === "memory") return stats.bytes(snapshot.memoryUsed) + " / " + stats.bytes(snapshot.memoryTotal);
        const temperature = snapshot[key === "cpu" ? "cpuTemperature" : "gpuTemperature"];
        const parts = [];
        if (typeof temperature === "number" && Number.isFinite(temperature)) parts.push(Math.round(temperature) + " °C");
        if (key === "gpu" && snapshot.vramUsed != null) parts.push(stats.bytes(snapshot.vramUsed) + (snapshot.vramTotal > 0 ? " / " + stats.bytes(snapshot.vramTotal) : "") + " VRAM");
        return parts.join(" · ") || (key === "cpu" ? "Processor" : snapshot.gpu == null ? "Unavailable" : "Graphics");
    }
    function uptime(seconds) {
        if (typeof seconds !== "number" || !Number.isFinite(seconds)) return "—";
        const minutes = Math.floor(seconds / 60), hours = Math.floor(minutes / 60);
        return (hours >= 24 ? Math.floor(hours / 24) + "d " : "") + hours % 24 + "h " + minutes % 60 + "m";
    }
    function rateNumber(value) {
        if (value === undefined || value === null) return "—";
        return value >= 1000 ? (value / 1000).toFixed(2) : value.toFixed(1);
    }
    function rateUnit(value) { return value === undefined || value === null ? "" : value >= 1000 ? "Gb/s" : "Mb/s"; }
    function updateDevices(data) {
        const status = data.devices.map(d => ({name: d.name, state: d.state, speed: d.speed, connected: d.connected}));
        // Quiet status polling must not rebuild controls or animate refresh.
        if (JSON.stringify(status) !== JSON.stringify(devices)) devices = status;
        networkUnavailable = !!data.unavailable;
    }
    function refreshNetwork() {
        if (shell.fixture) { updateDevices({devices: shell.fixtureData.ethernetDevices || [{name: "enp5s0", state: "Connected", speed: 1000, connected: true}]}); return; }
        if (!networkReader.running) networkReader.running = true;
    }
    function testSpeed() {
        if (testing) return;
        testError = ""; testPhase = "download";
        if (shell.fixture) fixtureTest.start();
        else testProcess.running = true;
    }
    function loadSpeedResult() {
        if (shell.fixture) { speedResult = shell.fixtureData.internetSpeed || null; return; }
        try {
            const data = JSON.parse(savedSpeed.text());
            const value = data.result;
            if (data.version === 1 && value && Number.isFinite(value.download) && Number.isFinite(value.upload) && value.measuredAt > 0) speedResult = value;
        } catch (e) { /* No previous measurement yet. */ }
    }
    spacing: 12
    Repeater {
        model: [{key: "cpu", label: "CPU", icon: "cpu"}, {key: "memory", label: "Memory", icon: "memory-stick"}, {key: "gpu", label: "GPU", icon: "gpu"}]
        ColumnLayout {
            id: meter
            required property var modelData
            readonly property bool gpu: modelData.key === "gpu"
            objectName: "systemMetric:" + modelData.key
            Layout.fillWidth: true
            spacing: 8
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: modelData.label + " " + root.percent(root.snapshot[modelData.key]) + ", " + root.detail(modelData.key)
            onActiveFocusChanged: { if (activeFocus) root.metric = modelData.key; else { history.inspectionIndex = -1; vramHistory.inspectionIndex = -1; } }
            TapHandler { onTapped: { meter.forceActiveFocus(); root.metric = meter.gpu && vramHistory.pointerInside ? "vram" : meter.modelData.key; } }
            Keys.onLeftPressed: (root.metric === "vram" && meter.gpu ? vramHistory : history).moveInspection(-1)
            Keys.onRightPressed: (root.metric === "vram" && meter.gpu ? vramHistory : history).moveInspection(1)
            RowLayout {
                id: metricHeader
                objectName: "systemHeader:" + meter.modelData.key
                Layout.fillWidth: true
                spacing: 12
                ShellIcon { objectName: "systemIcon:" + meter.modelData.key; name: meter.modelData.icon; Layout.preferredWidth: metricText.implicitHeight; Layout.preferredHeight: metricText.implicitHeight; tint: root.theme.text }
                ColumnLayout {
                    id: metricText
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    spacing: 0
                    Text { text: meter.modelData.label; color: root.theme.text; font: root.theme.textFont }
                    Text { Layout.fillWidth: true; text: root.detail(meter.modelData.key); color: root.theme.text; font: root.theme.textFont; elide: Text.ElideRight }
                }
                Text { objectName: "systemValue:" + meter.modelData.key; text: root.percent(root.snapshot[meter.modelData.key]); color: root.theme.text; font: root.valueFont }
            }
            RowLayout {
                Layout.fillWidth: true; spacing: 16
                ColumnLayout {
                    Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.preferredWidth: 1; spacing: 4
                    StatsHistory {
                        id: history
                        Layout.fillWidth: true; Layout.preferredHeight: 52
                        shell: root.shell; theme: root.theme; metric: meter.modelData.key
                        active: root.stats.active
                        label: meter.modelData.label + (meter.gpu ? " load" : "")
                        samples: root.stats.history; endTime: root.stats.sampleTime
                        value: root.snapshot[meter.modelData.key] ?? null
                        selected: root.metric === metric
                        onHovered: root.metric = metric
                    }
                }
                ColumnLayout {
                    visible: meter.gpu
                    Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.preferredWidth: 1; spacing: 4
                    StatsHistory {
                        id: vramHistory
                        Layout.fillWidth: true; Layout.preferredHeight: 52
                        shell: root.shell; theme: root.theme; metric: "vram"; label: "VRAM"
                        active: root.stats.active
                        objectName: meter.gpu ? "systemHistory:vram" : ""
                        samples: root.stats.history; endTime: root.stats.sampleTime
                        value: root.stats.vram; selected: root.metric === metric
                        activeFocusOnTab: meter.gpu
                        onHovered: root.metric = metric
                        onActiveFocusChanged: { if (activeFocus) root.metric = metric; else inspectionIndex = -1; }
                    }
                }
            }
        }
    }
    Rectangle { Layout.fillWidth: true; Layout.topMargin: 4; implicitHeight: 1; color: Qt.alpha(root.theme.text, 0.10) }
    ColumnLayout {
        objectName: "systemNetwork"
        Layout.fillWidth: true
        spacing: 10
        RowLayout {
            Layout.fillWidth: true; spacing: 12
            ColumnLayout {
                Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 6
                Repeater {
                    model: root.networkUnavailable ? [] : root.devices
                    RowLayout {
                        required property var modelData
                        Layout.fillWidth: true; spacing: 10
                        Item {
                            implicitWidth: 36; implicitHeight: 36
                            Rectangle { anchors.fill: parent; radius: modelData.connected ? 12 : 18; color: modelData.connected ? root.theme.primary : root.theme.surfaceContainerHighest }
                            ShellIcon { anchors.centerIn: parent; width: 18; height: 18; name: "ethernet-port"; tint: modelData.connected ? root.theme.primaryInk : root.theme.overviewSecondary }
                        }
                        Text { font: root.theme.textFont; text: modelData.state; color: root.theme.text }
                        Text { visible: root.devices.length > 1; text: modelData.name; textFormat: Text.PlainText; elide: Text.ElideRight; color: root.theme.secondary; font: root.theme.textFont }
                        Text {
                            Layout.fillWidth: true; elide: Text.ElideRight
                            font: root.theme.textFont
                            text: modelData.speed > 0 ? "· " + Number(modelData.speed / (modelData.speed >= 1000 ? 1000 : 1)) + (modelData.speed >= 1000 ? " Gb/s" : " Mb/s") : ""
                            color: root.theme.secondary
                        }
                    }
                }
                Text {
                    font: root.theme.textFont
                    visible: root.networkUnavailable || root.devices.length === 0
                    text: root.networkUnavailable ? "Connection status unavailable" : networkReader.running ? "Checking…" : "No Ethernet connection"
                    color: root.theme.secondary
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }
            Text {
                objectName: "network-test-status"
                font: root.theme.textFont
                text: root.testing ? (root.testPhase === "upload" ? "Measuring upload…" : "Measuring download…")
                    : root.testError || (root.speedResult ? "Tested " + Qt.formatDateTime(new Date(root.speedResult.measuredAt), "d MMM, hh:mm") : "No speed test yet")
                color: root.testError && !root.testing ? root.theme.red : root.theme.secondary
            }
            ShellButton {
                id: measure
                objectName: "network-measure"
                theme: root.theme
                icon: "gauge"; pending: root.testing; enabled: !pending
                iconTint: root.theme.overviewInk
                hint: "Measure internet speed"; implicitWidth: 40; implicitHeight: 40; radius: 20
                onClicked: root.testSpeed()
            }
        }
        RowLayout {
            Layout.fillWidth: true; spacing: 10
            Repeater {
                model: [{key: "download", liveKey: "down", label: "Download", icon: "arrow-down"}, {key: "upload", liveKey: "up", label: "Upload", icon: "arrow-up"}]
                Rectangle {
                    id: rate
                    required property var modelData
                    readonly property var value: root.speedResult ? root.speedResult[modelData.key] : null
                    objectName: "network-" + modelData.key
                    Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.minimumWidth: 0
                    implicitHeight: rateContents.implicitHeight + 20
                    radius: 14; color: root.theme.overviewControls
                    Accessible.name: modelData.label
                    ColumnLayout {
                        id: rateContents
                        anchors { left: parent.left; right: parent.right; margins: 12; verticalCenter: parent.verticalCenter }
                        spacing: 4
                        RowLayout {
                            Layout.fillWidth: true; spacing: 6
                            ShellIcon { name: rate.modelData.icon; tint: root.theme.overviewAccent; Layout.preferredWidth: 18; Layout.preferredHeight: 18 }
                            Text { text: rate.modelData.label; color: root.theme.secondary; font: root.theme.textFont }
                            Item { Layout.fillWidth: true }
                            Text { text: root.stats.bytes(root.snapshot[rate.modelData.liveKey]) + "/s"; color: root.theme.text; font: root.theme.textFont }
                        }
                        RowLayout {
                            Layout.fillWidth: true; spacing: 6
                            Text { objectName: "network-value-" + rate.modelData.key; text: root.rateNumber(rate.value); color: root.theme.text; font: root.valueFont; Layout.alignment: Qt.AlignBaseline }
                            Text { text: root.rateUnit(rate.value); color: root.theme.secondary; font: root.theme.textFont; Layout.alignment: Qt.AlignBaseline }
                            Item { Layout.fillWidth: true }
                        }
                    }
                }
            }
        }
    }
    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Qt.alpha(root.theme.text, 0.10) }
    RowLayout {
        objectName: "systemFooter"
        Layout.fillWidth: true; spacing: 18
        Repeater {
            model: [{label: "Disk", value: root.percent(root.snapshot.disk) + (root.snapshot.disk == null ? "" : " used")}, {label: "Swap", value: root.stats.bytes(root.snapshot.swapUsed)}, {label: "Up", value: root.uptime(root.snapshot.uptime)}]
            RowLayout {
                required property var modelData
                Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 8
                Text { text: modelData.label; color: root.theme.text; font: root.theme.textFont }
                Text { Layout.fillWidth: true; text: modelData.value; color: root.theme.text; font: root.theme.textFont; elide: Text.ElideRight }
            }
        }
    }
    Text { Layout.fillWidth: true; text: root.stats.error; visible: text.length > 0; wrapMode: Text.Wrap; color: root.theme.red; font: root.theme.textFont }
    FileView { id: savedSpeed; path: root.shell.fixture ? "" : root.resultPath; blockLoading: true; printErrors: false }
    Component.onCompleted: { loadSpeedResult(); if (shell.panel === "system") refreshNetwork(); }
    Process {
        id: networkReader
        command: [root.shell.backend, "shell", "ethernet"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { const data = JSON.parse(text); if (!data.unavailable) root.updateDevices(data); else root.networkUnavailable = true; }
                catch (e) { root.networkUnavailable = true; }
            }
        }
        onExited: (code, status) => { if (code !== 0) root.networkUnavailable = true; }
    }
    Process {
        id: testProcess
        command: [root.shell.backend, "shell", "speed-test"]
        stdout: SplitParser {
            onRead: line => {
                try {
                    const data = JSON.parse(line);
                    if (data.phase) root.testPhase = data.phase;
                    if (data.error) root.testError = data.error;
                    if (data.result) { root.speedResult = data.result; root.testPhase = ""; root.testError = ""; }
                } catch (e) { root.testError = "Speed test failed. Try again."; }
            }
        }
        onExited: (code, status) => { root.testPhase = ""; if (code !== 0 && !root.testError) root.testError = "Speed test failed. Try again."; }
    }
    Timer {
        id: fixtureTest; interval: 1500
        onTriggered: { root.speedResult = root.shell.fixtureData.internetSpeed || {download: 928.4, upload: 612.7, measuredAt: Date.now()}; root.testPhase = ""; }
    }
    Connections { target: root.shell; function onPanelChanged() { if (root.shell.panel === "system") root.refreshNetwork(); } }
    Timer { interval: 3000; repeat: true; running: root.shell.panel === "system"; onTriggered: root.refreshNetwork(); }
}
