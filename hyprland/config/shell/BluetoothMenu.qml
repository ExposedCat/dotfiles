import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Services.UPower

Item {
    id: root
    required property var shell
    required property var theme
    property real scrollBottomPadding: 0
    implicitHeight: mainCol.implicitHeight
    readonly property var bluetooth: shell.bluetooth
    property string selectedAddress: ""
    property bool powerSelected: false
    property var rowItems: ({})
    property var deviceMap: ({})

    function isRawMac(text) {
        return /^[0-9a-f]{2}([:-][0-9a-f]{2}){5}$/i.test((text || "").trim());
    }

    function displayName(device) {
        return device?.name || device?.deviceName || device?.address || "";
    }

    function isUnnamed(device) {
        const label = displayName(device);
        return !label || isRawMac(label);
    }

    function syncModel(model, keys) {
        const wanted = {};
        for (const key of keys) wanted[key] = true;
        for (let i = model.count - 1; i >= 0; --i) {
            if (!wanted[model.get(i).address]) model.remove(i);
        }
        for (let i = 0; i < keys.length; ++i) {
            let at = -1;
            for (let j = i; j < model.count; ++j) {
                if (model.get(j).address === keys[i]) { at = j; break; }
            }
            if (at < 0) model.insert(i, {address: keys[i]});
            else if (at !== i) model.move(at, i, 1);
        }
    }

    function syncDevices() {
        const all = bluetooth.devices || [];
        const map = {};
        const paired = [];
        const nearby = [];
        for (const device of all) {
            if (!device || !device.address) continue;
            map[device.address] = device;
            const remembered = !!(device.paired || device.bonded || device.connected);
            if (remembered) paired.push(device);
            else if (bluetooth.enabled && !isUnnamed(device)) nearby.push(device);
        }
        paired.sort((a, b) => Number(!!b.connected) - Number(!!a.connected) || displayName(a).localeCompare(displayName(b)));
        deviceMap = map;
        syncModel(pairedModel, paired.map(d => d.address));
        syncModel(nearbyModel, nearby.map(d => d.address));
    }

    ListModel { id: pairedModel }
    ListModel { id: nearbyModel }

    Connections {
        target: root.bluetooth
        function onDevicesChanged() { root.syncDevices(); }
        function onEnabledChanged() { root.syncDevices(); }
        function onPendingChanged() { root.syncDevices(); }
    }
    Component.onCompleted: syncDevices()

    function selectDevice(address) { selectedAddress = address; powerSelected = false; }

    function deviceIcon(device) {
        const icon = device?.icon || "";
        if (icon.includes("head")) return "headphones";
        if (icon.includes("keyboard")) return "keyboard";
        if (icon.includes("mouse")) return "mouse";
        if (icon.includes("audio")) return "speaker";
        return "bluetooth";
    }

    function powerDevice(device) {
        if (shell.fixture || !device?.connected) return null;
        const parts = device.address.toLowerCase().split(":");
        if (parts.length !== 6) return null;
        const address = new RegExp("(^|[^0-9a-f])" + parts.join("[:_-]") + "($|[^0-9a-f])");
        return UPower.devices.values.find(power => {
            const path = power.nativePath;
            return !!path && (path === device.dbusPath || address.test(path.toLowerCase()));
        }) || null;
    }

    function batteryIcon(level, charging) {
        if (charging) return "battery-charging";
        if (level < 10) return "battery-exclamation-point";
        if (level < 30) return "battery-low";
        if (level < 75) return "battery-medium";
        return "battery-full";
    }

    function restoreFocus() {
        if (powerSelected) powerSwitch.forceActiveFocus();
        else if (rowItems[selectedAddress]?.enabled) rowItems[selectedAddress].forceActiveFocus();
        else root.forceActiveFocus();
    }

    Connections {
        target: root.shell
        function onPanelChanged() {
            if (root.shell.panel === "bluetooth") {
                root.syncDevices();
                Qt.callLater(root.restoreFocus);
            }
        }
    }

    ColumnLayout {
        id: mainCol
        anchors { left: parent.left; right: parent.right }
        spacing: 12

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 60
            radius: 24
            color: root.bluetooth.enabled ? root.theme.primaryContainer : root.theme.surfaceContainerHigh
            Behavior on color { ColorAnimation { duration: 150 } }

            RowLayout {
                anchors { fill: parent; leftMargin: 16; rightMargin: 14 }
                spacing: 12

                ShellIcon {
                    objectName: "bluetooth-header-icon"
                    Layout.preferredWidth: 22; Layout.preferredHeight: 22
                    name: root.bluetooth.enabled ? "bluetooth" : "bluetooth-off"
                    tint: root.bluetooth.enabled ? root.theme.primary : root.theme.overviewSecondary
                }

                Text {
                    Layout.fillWidth: true
                    text: "Bluetooth"
                    font.family: root.theme.fontFamily
                    font.pixelSize: 20
                    font.weight: Font.DemiBold
                    color: root.bluetooth.enabled ? root.theme.primaryContainerInk : root.theme.overviewInk
                }

                Spinner {
                    objectName: "bluetooth-discovery"
                    visible: root.bluetooth.enabled && root.bluetooth.searching
                    running: visible
                    tint: root.theme.primary
                    Layout.preferredWidth: 18; Layout.preferredHeight: 18
                    Accessible.name: "Discovering Bluetooth devices"
                }

                Switch {
                    id: powerSwitch
                    objectName: "bluetooth-power"
                    implicitWidth: 52; implicitHeight: 30; padding: 0
                    hoverEnabled: true
                    checked: root.bluetooth.enabled
                    enabled: root.shell.fixture || !!root.bluetooth.adapter
                    Accessible.name: "Bluetooth power"
                    onActiveFocusChanged: { if (activeFocus) root.powerSelected = true; }
                    onToggled: { root.powerSelected = true; if (checked !== root.bluetooth.enabled) root.bluetooth.togglePower(); }
                    indicator: Rectangle {
                        implicitWidth: 52; implicitHeight: 30; radius: 15
                        color: powerSwitch.checked ? root.theme.primary : root.theme.surfaceContainerHighest
                        y: Math.round((powerSwitch.height - height) / 2)
                        Behavior on color { ColorAnimation { duration: 150 } }
                        Rectangle {
                            x: powerSwitch.checked ? 26 : 4; y: 4; width: 22; height: 22; radius: 11
                            color: powerSwitch.checked ? root.theme.primaryInk : root.theme.secondary
                            Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutBack; easing.overshoot: 1.1 } }
                            ShellIcon {
                                anchors.centerIn: parent
                                visible: powerSwitch.checked
                                width: 13; height: 13
                                name: "check"
                                tint: root.theme.primary
                            }
                        }
                    }
                    contentItem: Item {}
                }
            }
        }

        Flickable {
            id: devicesFlick
            objectName: "bluetooth-devices"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            implicitHeight: Math.min(440, deviceList.implicitHeight)
            contentWidth: width
            contentHeight: deviceList.implicitHeight
            bottomMargin: emptyState.visible ? 0 : root.scrollBottomPadding
            visible: (root.shell.fixture || !!root.bluetooth.adapter)
                && (pairedModel.count > 0 || nearbyModel.count > 0)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            PillWheel { flickable: devicesFlick }
            ScrollBar.vertical: ScrollBar {}

            ColumnLayout {
                id: deviceList
                width: devicesFlick.width
                spacing: 12

                // Paired Bento Tiles
                GridLayout {
                    Layout.fillWidth: true
                    visible: pairedModel.count > 0
                    columns: Math.max(1, Math.min(2, pairedModel.count))
                    columnSpacing: 10
                    rowSpacing: 10

                    Repeater {
                        model: pairedModel
                        BluetoothDeviceCard {
                            required property int index
                            required property string address
                            shell: root.shell
                            theme: root.theme
                            menu: root
                            device: root.deviceMap[address] || null
                            remembered: true
                            tile: true
                        }
                    }
                }

                // Nearby Named Devices (Segmented List)
                ColumnLayout {
                    Layout.fillWidth: true
                    visible: nearbyModel.count > 0
                    spacing: 3

                    Repeater {
                        model: nearbyModel
                        BluetoothDeviceCard {
                            required property int index
                            required property string address
                            shell: root.shell
                            theme: root.theme
                            menu: root
                            device: root.deviceMap[address] || null
                            remembered: false
                            tile: false
                            isFirst: index === 0
                            isLast: index === nearbyModel.count - 1
                        }
                    }
                }
            }
        }

        Text {
            id: emptyState
            Layout.bottomMargin: root.scrollBottomPadding
            Layout.fillWidth: true
            font: root.theme.textFont
            color: root.theme.secondary
            wrapMode: Text.Wrap
            visible: (!root.shell.fixture && !root.bluetooth.adapter)
                || (root.bluetooth.enabled && !root.bluetooth.searching && !devicesFlick.visible)
            text: !root.shell.fixture && !root.bluetooth.adapter ? "Bluetooth unavailable" : "No devices found"
        }
    }
}
