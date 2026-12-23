import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: root
    required property var shell
    required property var theme
    property real scrollBottomPadding: 0
    readonly property var cam: shell.camera

    spacing: 14

    RowLayout {
        Layout.fillWidth: true
        spacing: 10
        ShellIcon {
            name: root.cam.cameraInUse || root.cam.waytuberEnabled ? "video" : "video-off"
            tint: root.cam.cameraInUse ? root.theme.overviewAccent : root.theme.overviewInk
            Layout.preferredWidth: 22; Layout.preferredHeight: 22
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 1
            Text {
                text: root.cam.waytuberActive ? "Waytuber Camera" : "Camera"
                color: root.theme.text
                font: root.theme.textFont
            }
            Text {
                text: root.cam.waytuberActive
                    ? (root.cam.waytuberStreaming || root.cam.virtualCameraStreaming
                        ? "Streaming · " + (root.cam.activeModel.name || "Avatar")
                        : root.cam.waytuberEnabled
                            ? "Standby · " + (root.cam.activeModel.name || "Avatar")
                            : "Virtual camera off")
                    : root.cam.cameraInUse
                        ? "In use: " + root.cam.activeCameraNames.join(", ")
                        : "Idle"
                color: root.theme.secondary
                font.family: root.theme.fontFamily
                font.pixelSize: 13
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
        }
        Spinner {
            running: root.cam.busy
            visible: running
            Layout.preferredWidth: 20; Layout.preferredHeight: 20
        }
        PillToggle {
            objectName: "cameraVirtualToggle"
            visible: root.cam.waytuberActive
            theme: root.theme
            selected: root.cam.waytuberEnabled
            enabled: !root.cam.busy
            text: root.cam.waytuberEnabled ? "On" : "Off"
            implicitWidth: 66
            onClicked: root.cam.toggleCamera()
        }
    }

    Flickable {
        id: scroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 0
        implicitHeight: Math.min(460, contentCol.implicitHeight + root.scrollBottomPadding)
        contentWidth: width
        contentHeight: contentCol.implicitHeight + root.scrollBottomPadding
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        PillWheel { id: wheel; flickable: scroll; duration: 150 }
        ScrollBar.vertical: ScrollBar {
            onPressedChanged: { if (pressed) wheel.stop(); }
        }

        ColumnLayout {
            id: contentCol
            width: scroll.width
            spacing: 14

            Rectangle {
                visible: root.cam.cameraInUse
                Layout.fillWidth: true
                implicitHeight: activeCamCol.implicitHeight + 20
                radius: 16
                color: root.theme.surfaceContainerHigh
                ColumnLayout {
                    id: activeCamCol
                    anchors { fill: parent; margins: 10; leftMargin: 12; rightMargin: 12 }
                    spacing: 4
                    Text {
                        text: "Active cameras"
                        color: root.theme.secondary
                        font.family: root.theme.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }
                    Repeater {
                        model: root.cam.activeCameraNames
                        RowLayout {
                            required property string modelData
                            spacing: 8
                            Rectangle {
                                width: 7; height: 7; radius: 4
                                color: root.theme.green
                            }
                            Text {
                                text: modelData
                                textFormat: Text.PlainText
                                color: root.theme.text
                                font.family: root.theme.fontFamily
                                font.pixelSize: 14
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                    }
                }
            }

            ColumnLayout {
                visible: root.cam.waytuberActive
                Layout.fillWidth: true
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "Models"
                        color: root.theme.secondary
                        font.family: root.theme.fontFamily
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                    ShellButton {
                        objectName: "cameraPickModelButton"
                        theme: root.theme
                        implicitHeight: 30
                        implicitWidth: pickLabel.implicitWidth + 22
                        radius: 15
                        color: hovered || activeFocus ? root.theme.surfaceContainerHighest : root.theme.surfaceContainerHigh
                        hint: "Choose a .vrm, .glb, or PNGTuber file"
                        onClicked: root.cam.pickModel()
                        Text {
                            id: pickLabel
                            anchors.centerIn: parent
                            text: "Pick file…"
                            color: root.theme.overviewInk
                            font.family: root.theme.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.Medium
                        }
                    }
                }

                Repeater {
                    model: root.cam.models
                    Rectangle {
                        id: modelRow
                        required property var modelData
                        readonly property bool isActive: modelData.id === root.cam.activeModel.id
                        Layout.fillWidth: true
                        implicitHeight: 46
                        radius: 15
                        color: isActive ? root.theme.primaryContainer
                            : rowMouse.containsMouse ? root.theme.surfaceContainerHighest
                            : root.theme.surfaceContainerHigh
                        Behavior on color { ColorAnimation { duration: 140 } }

                        RowLayout {
                            anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
                            spacing: 10
                            Text {
                                Layout.fillWidth: true
                                text: modelRow.modelData.name
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: modelRow.isActive ? root.theme.primaryContainerInk : root.theme.text
                                font: root.theme.textFont
                            }
                            Text {
                                text: modelRow.modelData.kind
                                textFormat: Text.PlainText
                                color: root.theme.secondary
                                font.family: root.theme.fontFamily
                                font.pixelSize: 12
                            }
                            ShellIcon {
                                name: "check"
                                tint: root.theme.overviewAccent
                                visible: modelRow.isActive
                                Layout.preferredWidth: 18; Layout.preferredHeight: 18
                            }
                        }
                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            enabled: !root.cam.busy
                            onClicked: root.cam.loadModel(modelRow.modelData.source || modelRow.modelData.id)
                        }
                    }
                }
            }

            ColumnLayout {
                visible: root.cam.waytuberActive && (root.cam.activeModel.expressions || []).length > 0
                Layout.fillWidth: true
                spacing: 8
                Text {
                    text: "Expression"
                    color: root.theme.secondary
                    font.family: root.theme.fontFamily
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: root.cam.activeModel.expressions || []
                        PillToggle {
                            required property string modelData
                            theme: root.theme
                            implicitHeight: 34
                            implicitWidth: Math.max(64, exprText.implicitWidth + 24)
                            selected: root.cam.activeExpression === modelData
                            enabled: !root.cam.busy
                            onClicked: root.cam.setExpression(modelData)
                            Text {
                                id: exprText
                                anchors.centerIn: parent
                                text: modelData
                                textFormat: Text.PlainText
                                color: parent.selected ? root.theme.primaryInk : root.theme.overviewInk
                                font.family: root.theme.fontFamily
                                font.pixelSize: 13
                                font.weight: Font.Medium
                            }
                        }
                    }
                }
            }

            ColumnLayout {
                visible: root.cam.waytuberActive
                Layout.fillWidth: true
                spacing: 8
                Text {
                    text: "Tracking"
                    color: root.theme.secondary
                    font.family: root.theme.fontFamily
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    PillToggle {
                        theme: root.theme
                        implicitHeight: 34
                        implicitWidth: 94
                        selected: !!root.cam.trackingConfig.camera_portal_enabled
                        enabled: !root.cam.busy
                        text: "Face cam"
                        onClicked: root.cam.updateTracking({camera_portal_enabled: !root.cam.trackingConfig.camera_portal_enabled})
                    }
                    PillToggle {
                        theme: root.theme
                        implicitHeight: 34
                        implicitWidth: 108
                        selected: !!root.cam.trackingConfig.mic_enabled
                        enabled: !root.cam.busy
                        text: "Mic lip-sync"
                        onClicked: root.cam.updateTracking({mic_enabled: !root.cam.trackingConfig.mic_enabled})
                    }
                    PillToggle {
                        theme: root.theme
                        implicitHeight: 34
                        implicitWidth: 68
                        selected: !!root.cam.trackingConfig.idle_enabled
                        enabled: !root.cam.busy
                        text: "Idle"
                        onClicked: root.cam.updateTracking({idle_enabled: !root.cam.trackingConfig.idle_enabled})
                    }
                    PillToggle {
                        theme: root.theme
                        implicitHeight: 34
                        implicitWidth: 72
                        selected: !!root.cam.trackingConfig.vmc_enabled
                        enabled: !root.cam.busy
                        text: "VMC"
                        onClicked: root.cam.updateTracking({vmc_enabled: !root.cam.trackingConfig.vmc_enabled})
                    }
                }
            }

            ColumnLayout {
                visible: root.cam.waytuberActive
                Layout.fillWidth: true
                spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "Background"
                        color: root.theme.secondary
                        font.family: root.theme.fontFamily
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }
                    ShellButton {
                        theme: root.theme
                        implicitHeight: 28
                        implicitWidth: resetLabel.implicitWidth + 20
                        radius: 14
                        color: hovered || activeFocus ? root.theme.surfaceContainerHighest : root.theme.surfaceContainerHigh
                        onClicked: root.cam.resetPose()
                        Text {
                            id: resetLabel
                            anchors.centerIn: parent
                            text: "Reset pose"
                            color: root.theme.overviewInk
                            font.family: root.theme.fontFamily
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                    }
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: [
                            {key: "studio", label: "Studio"},
                            {key: "chroma", label: "Chroma"},
                            {key: "transparent", label: "Transparent"}
                        ]
                        PillToggle {
                            required property var modelData
                            theme: root.theme
                            implicitHeight: 34
                            implicitWidth: Math.max(76, bgText.implicitWidth + 24)
                            selected: root.cam.backgroundKey === modelData.key
                            enabled: !root.cam.busy
                            onClicked: root.cam.setBackground(modelData.key)
                            Text {
                                id: bgText
                                anchors.centerIn: parent
                                text: modelData.label
                                textFormat: Text.PlainText
                                color: parent.selected ? root.theme.primaryInk : root.theme.overviewInk
                                font.family: root.theme.fontFamily
                                font.pixelSize: 13
                                font.weight: Font.Medium
                            }
                        }
                    }
                }
            }

            Text {
                visible: root.cam.error.length > 0
                Layout.fillWidth: true
                text: root.cam.error
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: root.theme.red
                font.family: root.theme.fontFamily
                font.pixelSize: 13
            }
        }
    }
}
