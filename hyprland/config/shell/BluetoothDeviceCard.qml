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
    readonly property var output: device?.connected ? shell.audio.bluetoothOutput(address) : null
    readonly property var alternative: output ? shell.audio.alternativeOutput(address) : null
    readonly property var power: menu.powerDevice(device)
    readonly property real battery: {
        if (!device?.connected) return NaN;
        const level = (shell.fixture || device.batteryAvailable) && Number.isFinite(device.battery)
            ? device.battery : power?.percentage;
        return Number.isFinite(level) ? Math.max(0, Math.min(100, Math.round(level * 100))) : NaN;
    }
    readonly property bool charging: shell.fixture ? !!device?.charging : power?.state === UPowerDeviceState.Charging
    readonly property bool pending: shell.bluetooth.busy(device)
    readonly property string titleText: menu.displayName(device)
    readonly property bool connected: !!device?.connected
    readonly property bool showBattery: shell.bluetooth.enabled && !pending && Number.isFinite(battery)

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
        radius: cardRoot.connected ? 20 : hovered ? 22 : 26
        color: cardRoot.connected ? cardRoot.theme.primary
            : hovered ? cardRoot.theme.surfaceContainerHighest
            : cardRoot.theme.surfaceContainerHigh
        Behavior on color { ColorAnimation { duration: 150 } }
        Behavior on radius { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }
        opacity: cardRoot.shell.bluetooth.enabled ? 1 : 0.45
        enabled: cardRoot.shell.bluetooth.enabled && !cardRoot.pending
        activeFocusOnTab: cardRoot.tile
        Accessible.role: Accessible.Button
        Accessible.name: (cardRoot.connected ? "Disconnect " : "Connect to ") + cardRoot.titleText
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
            cursorShape: Qt.PointingHandCursor
            onClicked: { tileButton.forceActiveFocus(Qt.MouseFocusReason); tileButton.activate(); }
        }

        ColumnLayout {
            anchors { fill: parent; margins: 16 }
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                ShellIcon {
                    Layout.preferredWidth: 26; Layout.preferredHeight: 26
                    name: cardRoot.menu.deviceIcon(cardRoot.device)
                    tint: cardRoot.connected ? cardRoot.theme.primaryInk : cardRoot.theme.overviewInk
                }

                Item { Layout.fillWidth: true }

                Spinner {
                    objectName: cardRoot.tile ? "bluetooth-pending:" + cardRoot.address : ""
                    running: cardRoot.pending
                    visible: running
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
                        color: cardRoot.connected ? cardRoot.theme.primaryInk : cardRoot.theme.primary
                    }
                    ShellIcon {
                        objectName: cardRoot.tile ? "bluetooth-battery:" + cardRoot.address : ""
                        anchors.verticalCenter: parent.verticalCenter
                        name: cardRoot.showBattery ? cardRoot.menu.batteryIcon(cardRoot.battery, cardRoot.charging) : ""
                        tint: cardRoot.connected ? cardRoot.theme.primaryInk : cardRoot.theme.primary
                        width: 19; height: 19
                    }
                }

                ShellIcon {
                    objectName: cardRoot.tile ? "bluetooth-connected:" + cardRoot.address : ""
                    name: "bluetooth-connected"
                    tint: cardRoot.theme.primaryInk
                    visible: cardRoot.shell.bluetooth.enabled && cardRoot.connected && !cardRoot.pending && !cardRoot.showBattery
                    Layout.preferredWidth: 20; Layout.preferredHeight: 20
                }

                ShellButton {
                    objectName: cardRoot.tile ? "bluetooth-output:" + cardRoot.address : ""
                    Layout.preferredWidth: 34; Layout.preferredHeight: 34
                    visible: !!cardRoot.alternative
                    enabled: cardRoot.shell.bluetooth.enabled && !cardRoot.pending
                    theme: cardRoot.theme
                    radius: 17
                    selected: cardRoot.shell.audio.sink === cardRoot.output
                    icon: selected ? "earbuds-off" : "earbuds"
                    iconSize: 18
                    iconTint: cardRoot.connected ? cardRoot.theme.primaryInk : cardRoot.theme.overviewInk
                    color: Qt.alpha(cardRoot.connected ? cardRoot.theme.primaryInk : cardRoot.theme.overviewInk, hovered ? 0.22 : 0.12)
                    hint: selected ? "Use " + (cardRoot.alternative?.description || cardRoot.alternative?.name || "other speakers")
                        : "Use " + cardRoot.titleText + " for sound"
                    onClicked: cardRoot.shell.audio.toggleBluetoothOutput(cardRoot.address)
                }
            }

            Item { Layout.fillHeight: true }

            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: cardRoot.titleText
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: cardRoot.theme.fontFamily
                font.pixelSize: 20
                font.weight: cardRoot.connected ? Font.Bold : Font.DemiBold
                color: cardRoot.connected ? cardRoot.theme.primaryInk : cardRoot.theme.overviewInk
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
        color: hovered ? cardRoot.theme.surfaceContainerHighest : cardRoot.theme.surfaceContainerHigh
        Behavior on color { ColorAnimation { duration: 140 } }
        Behavior on topLeftRadius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
        Behavior on bottomLeftRadius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
        opacity: cardRoot.shell.bluetooth.enabled ? 1 : 0.45
        enabled: cardRoot.shell.bluetooth.enabled && !cardRoot.pending
        activeFocusOnTab: !cardRoot.tile
        Accessible.role: Accessible.Button
        Accessible.name: "Connect to " + cardRoot.titleText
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

            Spinner {
                objectName: !cardRoot.tile ? "bluetooth-pending:" + cardRoot.address : ""
                running: cardRoot.pending
                visible: running
                Layout.preferredWidth: 20; Layout.preferredHeight: 20
            }
        }

        MouseArea {
            id: rowMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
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
