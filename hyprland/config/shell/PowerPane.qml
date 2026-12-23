import QtQuick
import QtQuick.Layouts

ColumnLayout {
    id: root
    required property var shell
    required property var theme
    property string confirmAction: ""
    spacing: 12

    Connections {
        target: root.shell
        function onPanelChanged() { if (root.shell.panel !== "power") root.confirmAction = ""; }
    }

    RowLayout {
        id: actions
        Layout.alignment: Qt.AlignHCenter
        spacing: 12

        Repeater {
            id: buttons
            model: [
                {id: "lock", title: "Lock", icon: "lock-keyhole", shape: "circle"},
                {id: "server", title: "Server", icon: "server", shape: "shield"},
                {id: "suspend", title: "Suspend", icon: "moon", shape: "arch"},
                {id: "logout", title: "Log out", icon: "log-out", shape: "squircle", danger: true},
                {id: "reboot", title: "Restart", icon: "rotate-cw", shape: "pill", danger: true},
                {id: "poweroff", title: "Shut down", icon: "power", shape: "scallop", danger: true}
            ]

            Item {
                id: tile
                required property var modelData
                readonly property bool selected: root.confirmAction === modelData.id
                readonly property bool danger: !!modelData.danger
                readonly property bool hovered: tileHover.hovered
                readonly property color fillColor: selected ? root.theme.errorRole
                    : danger ? root.theme.errorContainer
                    : modelData.shape === "circle" ? root.theme.secondaryContainer
                    : modelData.shape === "shield" ? root.theme.tertiaryContainer
                    : root.theme.primaryContainer
                readonly property color iconColor: selected ? root.theme.errorInk
                    : danger ? root.theme.errorContainerInk
                    : modelData.shape === "circle" ? root.theme.secondaryContainerInk
                    : modelData.shape === "shield" ? root.theme.tertiaryContainerInk
                    : root.theme.primaryContainerInk

                implicitWidth: 80
                implicitHeight: 102
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: (selected ? "Confirm " : "") + modelData.title
                Accessible.onPressAction: activate()
                Keys.onReturnPressed: activate()
                Keys.onSpacePressed: activate()

                function activate() {
                    if (danger && !selected) root.confirmAction = modelData.id;
                    else { root.shell.power(modelData.id); root.shell.panel = ""; }
                }

                Column {
                    anchors.centerIn: parent
                    spacing: 8

                    Item {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 66; height: 66
                        scale: tilePointer.pressed ? 0.92 : tile.hovered || tile.selected || tile.activeFocus ? 1.07 : 1
                        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack; easing.overshoot: 1.2 } }

                        ExpressiveShape {
                            anchors.fill: parent
                            visible: tile.modelData.shape === "scallop"
                            variant: "cookie8"
                            color: tile.fillColor
                        }

                        Rectangle {
                            anchors.fill: parent
                            visible: tile.modelData.shape !== "scallop"
                            color: tile.fillColor
                            topLeftRadius: tile.modelData.shape === "circle" || tile.modelData.shape === "arch" || tile.modelData.shape === "pill" ? 33 : tile.modelData.shape === "shield" ? 14 : 20
                            topRightRadius: tile.modelData.shape === "circle" || tile.modelData.shape === "arch" ? 33 : tile.modelData.shape === "pill" ? 16 : tile.modelData.shape === "shield" ? 14 : 20
                            bottomRightRadius: tile.modelData.shape === "circle" || tile.modelData.shape === "pill" || tile.modelData.shape === "shield" ? 33 : tile.modelData.shape === "arch" ? 14 : 20
                            bottomLeftRadius: tile.modelData.shape === "circle" || tile.modelData.shape === "shield" ? 33 : tile.modelData.shape === "arch" ? 14 : tile.modelData.shape === "pill" ? 16 : 20
                            Behavior on color { ColorAnimation { duration: 150 } }
                        }

                        ShellIcon {
                            anchors.centerIn: parent
                            width: 26; height: 26
                            name: tile.modelData.icon
                            tint: tile.iconColor
                        }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: tile.modelData.title
                        textFormat: Text.PlainText
                        font.family: root.theme.fontFamily
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                        color: tile.selected ? root.theme.errorRole : root.theme.overviewSecondary
                    }
                }

                HoverHandler { id: tileHover }
                MouseArea {
                    id: tilePointer
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: tile.activate()
                }
            }
        }
    }

    Text {
        Layout.alignment: Qt.AlignHCenter
        visible: root.confirmAction.length > 0
        text: "Click again to confirm"
        color: root.theme.errorRole
        font.family: root.theme.fontFamily
        font.pixelSize: 17
        font.weight: Font.DemiBold
    }

    Text {
        Layout.fillWidth: true
        text: root.shell.actionError
        visible: text.length > 0
        color: root.theme.red
        wrapMode: Text.Wrap
        font: root.theme.textFont
    }
}
