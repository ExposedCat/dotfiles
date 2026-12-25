import QtQuick
import Quickshell
import Quickshell.Bluetooth

Scope {
    id: root
    required property var shell
    readonly property var adapter: shell.fixture ? null : Bluetooth.defaultAdapter
    property bool fixtureEnabled: true
    readonly property bool enabled: shell.fixture ? fixtureEnabled : !!(adapter && adapter.enabled)
    readonly property bool hasPending: Object.keys(pending).length > 0
    readonly property bool searching: enabled && shell.panel === "bluetooth" && !hasPending && (shell.fixture || !!(adapter && adapter.discovering))
    readonly property var devices: {
        const all = shell.fixture ? fixtureDevices : adapter ? adapter.devices.values : [];
        return all.filter(d => d !== null).sort((a, b) => Number(b.connected) - Number(a.connected) || (a.name || a.deviceName || a.address).localeCompare(b.name || b.deviceName || b.address));
    }
    property var fixtureDevices: []
    property var pending: ({})
    property var errors: ({})
    property var scanAdapter: null

    function discover() {
        const wanted = shell.panel === "bluetooth" && enabled && Object.keys(pending).length === 0;
        if (scanAdapter && (!wanted || scanAdapter !== adapter)) { scanAdapter.discovering = false; scanAdapter = null; }
        if (wanted && adapter && !adapter.discovering) { scanAdapter = adapter; adapter.discovering = true; }
    }

    function togglePower() {
        if (shell.fixture) { fixtureEnabled = !fixtureEnabled; shell.fixtureEvent("bluetooth-power", {enabled: fixtureEnabled}); return; }
        if (adapter) adapter.enabled = !adapter.enabled;
    }

    function pendingAction(device) {
        if (!device) return "";
        const job = pending[device.address];
        if (job) return job.pairing ? "pair" : job.connect ? "connect" : "disconnect";
        if (device.pairing) return "pair";
        if (device.state === BluetoothDeviceState.Disconnecting) return "disconnect";
        if (device.state === BluetoothDeviceState.Connecting) return "connect";
        return "";
    }

    function busy(device) { return pendingAction(device).length > 0; }

    function toggle(device) {
        if (!device || busy(device)) return;
        const connect = !device.connected;
        const next = Object.assign({}, pending);
        next[device.address] = {
            connect: connect,
            pairing: connect && !device.paired,
            started: Date.now(),
            sawTransition: false,
            settledAt: 0
        };
        pending = next;
        const clear = Object.assign({}, errors); delete clear[device.address]; errors = clear;
        discover();
        if (shell.fixture) { shell.fixtureEvent("bluetooth", {address: device.address, connect: connect}); return; }
        if (!connect) device.disconnect();
        else if (!device.paired) device.pair();
        else device.connect();
    }

    function cancelPairing(path) {
        const device = devices.find(d => d.dbusPath === path);
        if (!device || !pending[device.address]?.pairing) return;
        const next = Object.assign({}, pending); delete next[device.address]; pending = next;
        discover();
        if (!shell.fixture && device.pairing) device.cancelPair();
    }

    function loadFixture() {
        fixtureEnabled = shell.fixtureData.bluetoothEnabled !== false;
        fixtureDevices = shell.fixtureData.bluetoothDevices || [
            {address: "fixture-headphones", name: "Headphones", icon: "audio-headphones", connected: true, paired: true},
            {address: "fixture-keyboard", name: "Keyboard", icon: "input-keyboard", connected: false, paired: true},
            {address: "fixture-speaker", name: "Living room speaker", icon: "audio-card", connected: false, paired: false}
        ];
        if (shell.fixtureData.bluetoothPending) {
            const seed = {};
            const now = Date.now();
            for (const address of Object.keys(shell.fixtureData.bluetoothPending)) {
                const entry = shell.fixtureData.bluetoothPending[address];
                seed[address] = {
                    connect: !!entry.connect,
                    pairing: !!entry.pairing,
                    started: now,
                    sawTransition: false,
                    settledAt: 0,
                    pinned: !!entry.pinned
                };
            }
            pending = seed;
        } else {
            pending = ({});
        }
    }

    Connections { target: root.shell; function onPanelChanged() { root.discover(); } function onFixtureDataChanged() { root.loadFixture(); } }
    onAdapterChanged: discover()
    onEnabledChanged: { discover(); if (!enabled) { pending = ({}); errors = ({}); } }
    Component.onDestruction: { if (scanAdapter) scanAdapter.discovering = false; }

    Timer {
        interval: 100; repeat: true; running: root.hasPending
        onTriggered: {
            const now = Date.now();
            const next = Object.assign({}, root.pending);
            const nextErrors = Object.assign({}, root.errors);
            let pendingChanged = false;
            let errorsChanged = false;
            for (const address of Object.keys(next)) {
                const job = next[address];
                const device = root.devices.find(d => d.address === address);
                if (!device) { delete next[address]; pendingChanged = true; continue; }
                if (root.shell.fixture) {
                    if (!job.pinned && now - job.started > 1200 && !(job.pairing && root.shell.fixtureData.bluetoothManualPairing)) {
                        root.fixtureDevices = root.fixtureDevices.map(d => d.address === address ? Object.assign({}, d, {connected: job.connect, paired: true}) : d);
                        delete next[address];
                        pendingChanged = true;
                    }
                    continue;
                }
                if (device.connected === job.connect) {
                    delete next[address];
                    pendingChanged = true;
                    continue;
                }
                if (job.pairing && device.paired) {
                    job.pairing = false;
                    job.sawTransition = false;
                    job.settledAt = 0;
                    device.connect();
                    continue;
                }
                const expectedState = job.connect ? BluetoothDeviceState.Connecting : BluetoothDeviceState.Disconnecting;
                if (!job.pairing && device.state === expectedState) {
                    job.sawTransition = true;
                    job.settledAt = 0;
                } else if (!job.pairing && job.sawTransition && device.state !== expectedState) {
                    if (!job.settledAt) job.settledAt = now;
                    else if (now - job.settledAt >= 600) {
                        nextErrors[address] = job.connect ? "Could not connect. Try again." : "Could not disconnect. Try again.";
                        delete next[address];
                        pendingChanged = true;
                        errorsChanged = true;
                        continue;
                    }
                }
                const timeout = job.connect ? 25000 : 10000;
                if (now - job.started > timeout) {
                    nextErrors[address] = job.connect ? "Could not connect. Try again." : "Could not disconnect. Try again.";
                    if (job.pairing && device.pairing) device.cancelPair();
                    delete next[address];
                    pendingChanged = true;
                    errorsChanged = true;
                }
            }
            if (pendingChanged) { root.pending = next; root.discover(); }
            if (errorsChanged) root.errors = nextErrors;
        }
    }
}
