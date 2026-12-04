import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    id: root
    required property bool active
    property var apps: ({})
    // Keep only the most recent pending write for each stream and control.
    readonly property var pending: new Map()

    function update(streams) {
        const apps = Object.create(null);
        for (const stream of streams) {
            const props = stream.properties || {};
            const appId = props["application.id"]?.replace(/\.desktop$/, "");
            const name = props["application.name"];
            const binary = props["application.process.binary"];
            const key = appId ? "app:" + appId
                : name || binary ? "process:" + JSON.stringify([name, binary]) : "stream:" + stream.index;
            if (!apps[key]) apps[key] = [];
            apps[key].push({
                index: stream.index,
                properties: props,
                muted: stream.mute,
                volume: Math.max(0, ...Object.values(stream.volume || {}).map(channel => channel.value)) / 65536
            });
        }
        root.apps = apps;
    }

    function setVolume(key, value) {
        const percent = Math.round(Math.max(0, Math.min(1, value)) * 100);
        queue(key, "set-sink-input-volume", percent + "%");
    }

    function setMuted(key, muted) {
        queue(key, "set-sink-input-mute", muted ? "1" : "0");
    }

    function queue(key, action, value) {
        for (const stream of apps[key] || []) {
            pending.set(action + ":" + stream.index, ["pactl", action, String(stream.index), value]);
        }
        writeDelay.start();
    }

    function writeNext() {
        if (writer.running || !pending.size) return;
        const [key, command] = pending.entries().next().value;
        pending.delete(key);
        writer.exec(command);
    }

    onActiveChanged: {
        if (active) subscriber.running = true;
        else {
            subscriber.running = false;
            apps = {};
        }
    }

    // PipeWire's PulseAudio server exposes stream volume even when the
    // native node is missing the channel map Quickshell needs.
    Process {
        id: subscriber
        command: ["pactl", "subscribe"]
        environment: ({LC_ALL: "C"})
        stdout: SplitParser {
            onRead: line => { if (line.includes(" on sink-input ")) readDelay.start(); }
        }
        onStarted: readDelay.start()
        onExited: {
            if (!root.active) return;
            root.pending.clear();
            root.apps = {};
        }
    }
    Timer {
        interval: 1000
        running: root.active && !subscriber.running
        onTriggered: subscriber.running = true
    }
    Timer {
        id: readDelay
        interval: 35
        onTriggered: {
            if (!root.active) return;
            if (reader.running) start();
            else reader.running = true;
        }
    }
    Process {
        id: reader
        command: ["pactl", "--format=json", "list", "sink-inputs"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (!root.active || !subscriber.running || !text.trim()) return;
                try { root.update(JSON.parse(text)); }
                catch (error) { console.warn("Could not read playback volumes:", error); }
            }
        }
    }
    Timer { id: writeDelay; interval: 35; onTriggered: root.writeNext() }
    Process {
        id: writer
        onExited: {
            readDelay.start();
            Qt.callLater(root.writeNext);
        }
    }
}
