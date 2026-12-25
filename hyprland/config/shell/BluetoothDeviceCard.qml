import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower

ColumnLayout {
    id: cardRoot
    required property var shell
    required property var theme
    required property var menu
    required property var device
    property bool remembered: false
    property bool tile: false
    property bool isFirst: true
    property bool isLast: true

    readonly property string address: device?.address || ""
    readonly property string pendingAction: shell.bluetooth.pendingAction(device)
    readonly property bool pending: pendingAction.length > 0
    readonly property bool disconnecting: pendingAction === "disconnect"
    readonly property bool connecting: pendingAction === "connect" || pendingAction === "pair"
    readonly property bool connected: !!device?.connected
    readonly property bool isAudioDevice: {
        const icon = (device?.icon || "").toLowerCase();
        return icon.includes("head") || icon.includes("audio");
    }
    readonly property var output: connected ? shell.audio.bluetoothOutput(address) : null
    readonly property var alternative: output ? shell.audio.alternativeOutput(address) : null
    readonly property bool audioMissing: connected && !pending && isAudioDevice
        && !audioGraceTimer.running
        && (!shell.fixture || !!shell.fixtureData.checkBluetoothAudio)
        && shell.audio.outputs.length > 0 && !output
    onConnectedChanged: {
        if (connected) audioGraceTimer.restart();
        else audioGraceTimer.stop();
    }
    Timer { id: audioGraceTimer; interval: 3500; repeat: false }
    readonly property bool activeTile: connected && !disconnecting && !audioMissing
    readonly property color tileInk: disconnecting ? theme.primaryContainerInk
        : activeTile ? theme.primaryInk
        : theme.overviewInk
    readonly property string statusText: disconnecting ? "Disconnecting…"
        : pendingAction === "pair" ? "Pairing…"
        : connecting ? "Connecting…"
        : audioMissing ? "No audio"
        : ""
    readonly property var power: menu.powerDevice(device)
    readonly property real battery: {
        if (!connected) return NaN;
        const level = (shell.fixture || device.batteryAvailable) && Number.isFinite(device.battery)
            ? device.battery : power?.percentage;
        return Number.isFinite(level) ? Math.max(0, Math.min(100, Math.round(level * 100))) : NaN;
    }
    readonly property bool charging: shell.fixture ? !!device?.charging : power?.state === UPowerDeviceState.Charging
    readonly property string titleText: menu.displayName(device)
    readonly property bool showBattery: shell.bluetooth.enabled && !pending && !audioMissing && Number.isFinite(battery)

    Layout.fillWidth: true
    Layout.preferredWidth: tile ? 1 : -1
    Layout.minimumWidth: 0
    spacing: 4

    // ============ BENTO TILE (PAIRED DEVICES) ============
    Rectangle {
        id: tileButton
        visible: cardRoot.tile
        objectName: cardRoot.tile ? "bluetooth-device:" + cardRoot.address : ""
        readonly property bool hovered: tileMouse.containsMouse || activeFocus
        Layout.fillWidth: true
        implicitHeight: 108
        radius: cardRoot.activeTile ? 20 : (hovered || cardRoot.pending) ? 22 : 26
        color: cardRoot.disconnecting ? cardRoot.theme.primaryContainer
            : cardRoot.activeTile ? cardRoot.theme.primary
            : (hovered || cardRoot.connecting || cardRoot.audioMissing) ? cardRoot.theme.surfaceContainerHighest
            : cardRoot.theme.surfaceContainerHigh
        Behavior on color { ColorAnimation { duration: 150 } }
        Behavior on radius { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }
        opacity: cardRoot.shell.bluetooth.enabled ? 1 : 0.45
        enabled: cardRoot.shell.bluetooth.enabled && !cardRoot.pending
        activeFocusOnTab: cardRoot.tile
        Accessible.role: Accessible.Button
        Accessible.name: (cardRoot.connected ? "Disconnect " : "Connect to ") + cardRoot.titleText
        Accessible.description: cardRoot.statusText || (cardRoot.connected ? "Connected" : "Disconnected")
        function activate() { cardRoot.menu.selectDevice(cardRoot.address); cardRoot.shell.bluetooth.toggle(cardRoot.device); }
        Accessible.onPressAction: activate()
        Keys.onReturnPressed: activate()
        Keys.onSpacePressed: activate()
        onActiveFocusChanged: { if (activeFocus) cardRoot.menu.selectDevice(cardRoot.address); }
        Component.onCompleted: {
            if (cardRoot.tile) {
                const items = Object.assign({}, cardRoot.menu.rowItems);
                items[cardRoot.address] = tileButton;
                cardRoot.menu.rowItems = items;
            }
        }
        Component.onDestruction: {
            if (cardRoot.menu.rowItems[cardRoot.address] === tileButton) {
                const items = Object.assign({}, cardRoot.menu.rowItems);
                delete items[cardRoot.address];
                cardRoot.menu.rowItems = items;
            }
        }

        MouseArea {
            id: tileMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: cardRoot.pending ? Qt.BusyCursor : Qt.PointingHandCursor
            onClicked: { tileButton.forceActiveFocus(Qt.MouseFocusReason); tileButton.activate(); }
        }

        ColumnLayout {
            anchors { fill: parent; margins: 16 }
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                ShellIcon {
                    Layout.preferredWidth: 26; Layout.preferredHeight: 26
                    name: cardRoot.menu.deviceIcon(cardRoot.device)
                    tint: cardRoot.audioMissing ? cardRoot.theme.amber : cardRoot.tileInk
                }

                Item { Layout.fillWidth: true }

                Spinner {
                    objectName: cardRoot.tile ? "bluetooth-pending:" + cardRoot.address : ""
                    running: cardRoot.pending
                    visible: running
                    tint: cardRoot.disconnecting ? cardRoot.theme.primaryContainerInk : cardRoot.theme.primary
                    Layout.preferredWidth: 20; Layout.preferredHeight: 20
                }

                Row {
                    visible: cardRoot.showBattery
                    spacing: 4
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Number.isFinite(cardRoot.battery) ? cardRoot.battery + "%" : ""
                        font.family: cardRoot.theme.fontFamily
                        font.features: cardRoot.theme.textFont.features
                        font.pixelSize: 17
                        font.weight: Font.Bold
                        color: cardRoot.tileInk
                    }
                    ShellIcon {
                        objectName: cardRoot.tile ? "bluetooth-battery:" + cardRoot.address : ""
                        anchors.verticalCenter: parent.verticalCenter
                        name: cardRoot.showBattery ? cardRoot.menu.batteryIcon(cardRoot.battery, cardRoot.charging) : ""
                        tint: cardRoot.tileInk
                        width: 19; height: 19
                    }
                }

                ShellIcon {
                    objectName: cardRoot.tile ? "bluetooth-connected:" + cardRoot.address : ""
                    name: "bluetooth-connected"
                    tint: cardRoot.tileInk
                    visible: cardRoot.shell.bluetooth.enabled && cardRoot.activeTile && !cardRoot.pending && !cardRoot.showBattery
                    Layout.preferredWidth: 20; Layout.preferredHeight: 20
                }

                ShellButton {
                    objectName: cardRoot.tile ? "bluetooth-output:" + cardRoot.address : ""
                    Layout.preferredWidth: 34; Layout.preferredHeight: 34
                    visible: !!cardRoot.alternative && !cardRoot.disconnecting
                    enabled: cardRoot.shell.bluetooth.enabled && !cardRoot.pending
                    theme: cardRoot.theme
                    radius: 17
                    selected: cardRoot.shell.audio.sink === cardRoot.output
                    icon: selected ? "earbuds-off" : "earbuds"
                    iconSize: 18
                    iconTint: cardRoot.tileInk
                    color: Qt.alpha(cardRoot.tileInk, hovered ? 0.22 : 0.12)
                    hint: selected ? "Use " + (cardRoot.alternative?.description || cardRoot.alternative?.name || "other speakers")
                        : "Use " + cardRoot.titleText + " for sound"
                    onClicked: cardRoot.shell.audio.toggleBluetoothOutput(cardRoot.address)
                }
            }

            Item { Layout.fillHeight: true }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: cardRoot.titleText
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: cardRoot.theme.fontFamily
                    font.pixelSize: cardRoot.statusText.length > 0 ? 18 : 20
                    font.weight: cardRoot.activeTile ? Font.Bold : Font.DemiBold
                    color: cardRoot.tileInk
                }

                Text {
                    objectName: cardRoot.tile ? "bluetooth-status:" + cardRoot.address : ""
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: cardRoot.statusText.length > 0
                    text: cardRoot.statusText
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: cardRoot.theme.fontFamily
                    font.pixelSize: 14
                    font.weight: Font.Medium
                    color: cardRoot.audioMissing ? cardRoot.theme.amber : Qt.alpha(cardRoot.tileInk, 0.82)
                }
            }
        }
    }

    // ============ SEGMENTED ROW (NEARBY DEVICES) ============
    Rectangle {
        id: rowButton
        visible: !cardRoot.tile
        objectName: !cardRoot.tile ? "bluetooth-device:" + cardRoot.address : ""
        readonly property bool hovered: rowMouse.containsMouse || activeFocus
        Layout.fillWidth: true
        implicitHeight: 54
        topLeftRadius: hovered ? 16 : cardRoot.isFirst ? 20 : 6
        topRightRadius: topLeftRadius
        bottomLeftRadius: hovered ? 16 : cardRoot.isLast ? 20 : 6
        bottomRightRadius: bottomLeftRadius
        color: hovered || cardRoot.pending ? cardRoot.theme.surfaceContainerHighest : cardRoot.theme.surfaceContainerHigh
        Behavior on color { ColorAnimation { duration: 140 } }
        Behavior on topLeftRadius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
        Behavior on bottomLeftRadius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
        opacity: cardRoot.shell.bluetooth.enabled ? 1 : 0.45
        enabled: cardRoot.shell.bluetooth.enabled && !cardRoot.pending
        activeFocusOnTab: !cardRoot.tile
        Accessible.role: Accessible.Button
        Accessible.name: "Connect to " + cardRoot.titleText
        Accessible.description: cardRoot.statusText || "Available"
        function activate() { cardRoot.menu.selectDevice(cardRoot.address); cardRoot.shell.bluetooth.toggle(cardRoot.device); }
        Accessible.onPressAction: activate()
        Keys.onReturnPressed: activate()
        Keys.onSpacePressed: activate()
        onActiveFocusChanged: { if (activeFocus) cardRoot.menu.selectDevice(cardRoot.address); }
        Component.onCompleted: {
            if (!cardRoot.tile) {
                const items = Object.assign({}, cardRoot.menu.rowItems);
                items[cardRoot.address] = rowButton;
                cardRoot.menu.rowItems = items;
            }
        }
        Component.onDestruction: {
            if (cardRoot.menu.rowItems[cardRoot.address] === rowButton) {
                const items = Object.assign({}, cardRoot.menu.rowItems);
                delete items[cardRoot.address];
                cardRoot.menu.rowItems = items;
            }
        }

        RowLayout {
            anchors { fill: parent; leftMargin: 16; rightMargin: 14 }
            spacing: 12

            ShellIcon {
                Layout.preferredWidth: 20; Layout.preferredHeight: 20
                name: cardRoot.menu.deviceIcon(cardRoot.device)
                tint: cardRoot.theme.overviewSecondary
            }

            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: cardRoot.titleText
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: cardRoot.theme.fontFamily
                font.pixelSize: 19
                color: cardRoot.theme.overviewSecondary
            }

            Text {
                visible: cardRoot.pending && cardRoot.statusText.length > 0
                text: cardRoot.statusText
                textFormat: Text.PlainText
                font.family: cardRoot.theme.fontFamily
                font.pixelSize: 15
                color: cardRoot.theme.overviewSecondary
            }

            Spinner {
                objectName: !cardRoot.tile ? "bluetooth-pending:" + cardRoot.address : ""
                running: cardRoot.pending
                visible: running
                tint: cardRoot.theme.primary
                Layout.preferredWidth: 20; Layout.preferredHeight: 20
            }
        }

        MouseArea {
            id: rowMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: cardRoot.pending ? Qt.BusyCursor : Qt.PointingHandCursor
            onClicked: { rowButton.forceActiveFocus(Qt.MouseFocusReason); rowButton.activate(); }
        }
    }

    Text {
        Layout.fillWidth: true; Layout.leftMargin: 10; Layout.rightMargin: 10
        text: cardRoot.shell.bluetooth.errors[cardRoot.address] || ""
        visible: text.length > 0
        wrapMode: Text.Wrap
        color: cardRoot.theme.red
        font.family: cardRoot.theme.fontFamily
        font.pixelSize: 17
    }
}
