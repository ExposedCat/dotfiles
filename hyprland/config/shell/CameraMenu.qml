import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    required property var shell
    required property var theme
    property real scrollBottomPadding: 0
    implicitHeight: mainCol.implicitHeight
    readonly property var cam: shell.camera

    function bgLabel(key) {
        if (key === "chroma") return "Chroma";
        if (key === "transparent") return "Clear";
        return "Studio";
    }

    component BentoTile: Rectangle {
        id: tile
        property string iconName: ""
        property string label: ""
        property bool active: false
        signal activated()
        readonly property bool hovered: tileMouse.containsMouse || activeFocus

        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.minimumWidth: 0
        implicitHeight: 88
        radius: active ? 20 : hovered ? 22 : 26
        color: active ? root.theme.primary
            : hovered ? root.theme.surfaceContainerHighest
            : root.theme.surfaceContainerHigh
        Behavior on color { ColorAnimation { duration: 150 } }
        Behavior on radius { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }

        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.checkable: true
        Accessible.checked: active
        Accessible.onPressAction: activated()
        Keys.onReturnPressed: activated()
        Keys.onSpacePressed: activated()

        MouseArea {
            id: tileMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tile.activated()
        }

        ColumnLayout {
            anchors { fill: parent; margins: 14 }
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                ShellIcon {
                    Layout.preferredWidth: 22; Layout.preferredHeight: 22
                    name: tile.iconName
                    tint: tile.active ? root.theme.primaryInk : root.theme.overviewInk
                }
                Item { Layout.fillWidth: true }
                ShellIcon {
                    visible: tile.active
                    Layout.preferredWidth: 18; Layout.preferredHeight: 18
                    name: "check"
                    tint: root.theme.primaryInk
                }
            }

            Item { Layout.fillHeight: true }

            Text {
                Layout.fillWidth: true
                text: tile.label
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: root.theme.fontFamily
                font.pixelSize: 18
                font.weight: tile.active ? Font.Bold : Font.DemiBold
                color: tile.active ? root.theme.primaryInk : root.theme.overviewInk
            }
        }
    }

    component SegmentedRow: Rectangle {
        id: seg
        property string iconName: ""
        property string label: ""
        property string valueText: ""
        property bool selected: false
        property bool isFirst: true
        property bool isLast: true
        signal activated()
        readonly property bool hovered: segMouse.containsMouse || activeFocus

        Layout.fillWidth: true
        implicitHeight: 54
        topLeftRadius: hovered ? 16 : isFirst ? 20 : 6
        topRightRadius: topLeftRadius
        bottomLeftRadius: hovered ? 16 : isLast ? 20 : 6
        bottomRightRadius: bottomLeftRadius
        color: selected ? root.theme.primaryContainer
            : hovered ? root.theme.surfaceContainerHighest
            : root.theme.surfaceContainerHigh
        Behavior on color { ColorAnimation { duration: 140 } }
        Behavior on topLeftRadius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
        Behavior on bottomLeftRadius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }

        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: activated()
        Keys.onReturnPressed: activated()
        Keys.onSpacePressed: activated()

        RowLayout {
            anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
            spacing: 12

            ShellIcon {
                Layout.preferredWidth: 20; Layout.preferredHeight: 20
                name: seg.iconName
                tint: seg.selected ? root.theme.primary : root.theme.overviewSecondary
            }

            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: seg.label
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: root.theme.fontFamily
                font.pixelSize: 19
                font.weight: seg.selected ? Font.DemiBold : Font.Normal
                color: seg.selected ? root.theme.primaryContainerInk : root.theme.overviewInk
            }

            Text {
                visible: seg.valueText.length > 0
                text: seg.valueText
                textFormat: Text.PlainText
                font.family: root.theme.fontFamily
                font.pixelSize: 17
                color: root.theme.secondary
            }

            ShellIcon {
                visible: seg.selected
                Layout.preferredWidth: 19; Layout.preferredHeight: 19
                name: "check"
                tint: root.theme.primary
            }
        }

        MouseArea {
            id: segMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: seg.activated()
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
            color: (root.cam.waytuberActive ? root.cam.waytuberEnabled : root.cam.cameraInUse)
                ? root.theme.primaryContainer : root.theme.surfaceContainerHigh
            Behavior on color { ColorAnimation { duration: 150 } }

            RowLayout {
                anchors { fill: parent; leftMargin: 16; rightMargin: 14 }
                spacing: 12

                ShellIcon {
                    Layout.preferredWidth: 22; Layout.preferredHeight: 22
                    name: root.cam.cameraInUse || root.cam.waytuberEnabled ? "video" : "video-off"
                    tint: root.cam.cameraInUse || root.cam.waytuberEnabled
                        ? root.theme.primary : root.theme.overviewSecondary
                }

                Text {
                    Layout.fillWidth: true
                    text: root.cam.waytuberActive ? "Waytuber" : "Camera"
                    font.family: root.theme.fontFamily
                    font.pixelSize: 20
                    font.weight: Font.DemiBold
                    color: (root.cam.waytuberActive ? root.cam.waytuberEnabled : root.cam.cameraInUse)
                        ? root.theme.primaryContainerInk : root.theme.overviewInk
                }

                Switch {
                    id: cameraSwitch
                    objectName: "camera-power"
                    visible: root.cam.waytuberActive
                    implicitWidth: 52; implicitHeight: 30; padding: 0
                    hoverEnabled: true
                    checked: root.cam.waytuberEnabled
                    Accessible.name: "Virtual camera"
                    onToggled: {
                        if (checked !== root.cam.waytuberEnabled) root.cam.setCameraEnabled(checked);
                    }
                    indicator: Rectangle {
                        implicitWidth: 52; implicitHeight: 30; radius: 15
                        color: cameraSwitch.checked ? root.theme.primary : root.theme.surfaceContainerHighest
                        y: Math.round((cameraSwitch.height - height) / 2)
                        Behavior on color { ColorAnimation { duration: 150 } }
                        Rectangle {
                            x: cameraSwitch.checked ? 26 : 4; y: 4; width: 22; height: 22; radius: 11
                            color: cameraSwitch.checked ? root.theme.primaryInk : root.theme.secondary
                            Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutBack; easing.overshoot: 1.1 } }
                            ShellIcon {
                                anchors.centerIn: parent
                                visible: cameraSwitch.checked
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

        GridLayout {
            visible: root.cam.waytuberActive
            Layout.fillWidth: true
            columns: 3
            columnSpacing: 10
            rowSpacing: 10

            BentoTile {
                iconName: root.cam.faceCamEnabled ? "eye" : "eye-off"
                label: "Face"
                active: root.cam.faceCamEnabled
                onActivated: root.cam.toggleFaceCam()
            }

            BentoTile {
                iconName: root.cam.micEnabled ? "mic" : "mic-off"
                label: "Mic"
                active: root.cam.micEnabled
                onActivated: root.cam.toggleMic()
            }

            BentoTile {
                iconName: "activity"
                label: "VMC"
                active: root.cam.vmcEnabled
                onActivated: root.cam.toggleVmc()
            }
        }

        ColumnLayout {
            visible: root.cam.waytuberActive
            Layout.fillWidth: true
            spacing: 3

            Repeater {
                model: root.cam.models
                SegmentedRow {
                    required property int index
                    required property var modelData
                    iconName: "video"
                    label: modelData.name
                    selected: modelData.id === root.cam.activeModelId
                    isFirst: index === 0
                    isLast: false
                    onActivated: root.cam.loadModel(modelData)
                }
            }

            SegmentedRow {
                iconName: "folder"
                label: "Load model…"
                isFirst: root.cam.models.length === 0
                isLast: false
                onActivated: root.cam.pickModel()
            }

            SegmentedRow {
                iconName: "sun"
                label: "Background"
                valueText: root.bgLabel(root.cam.backgroundKey)
                isFirst: false
                isLast: false
                onActivated: root.cam.cycleBackground()
            }

            SegmentedRow {
                iconName: "rotate-cw"
                label: "Reset pose"
                isFirst: false
                isLast: true
                onActivated: root.cam.resetPose()
            }
        }

        ColumnLayout {
            visible: !root.cam.waytuberActive && root.cam.cameraInUse
            Layout.fillWidth: true
            spacing: 3

            Repeater {
                model: root.cam.activeCameraNames
                SegmentedRow {
                    required property int index
                    required property string modelData
                    iconName: "video"
                    label: modelData
                    selected: true
                    isFirst: index === 0
                    isLast: index === root.cam.activeCameraNames.length - 1
                }
            }
        }
    }
}
