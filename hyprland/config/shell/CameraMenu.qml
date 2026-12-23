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
    readonly property var backgroundChoices: [
        {key: "studio", label: "Studio"},
        {key: "chroma", label: "Chroma"},
        {key: "transparent", label: "Clear"}
    ]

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

                Spinner {
                    visible: root.cam.busy
                    running: visible
                    Layout.preferredWidth: 18; Layout.preferredHeight: 18
                }

                Switch {
                    id: cameraSwitch
                    objectName: "camera-power"
                    visible: root.cam.waytuberActive
                    implicitWidth: 52; implicitHeight: 30; padding: 0
                    hoverEnabled: true
                    checked: root.cam.waytuberEnabled
                    enabled: !root.cam.busy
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

        RowLayout {
            visible: root.cam.waytuberActive
            Layout.fillWidth: true
            spacing: 8

            PillComboBox {
                id: modelBox
                objectName: "camera-model"
                theme: root.theme
                Layout.fillWidth: true
                model: root.cam.models
                optionLabel: item => item.name
                displayText: root.cam.activeModelName || "No models"
                emptyText: "No models"
                currentIndex: {
                    const list = root.cam.models || [];
                    for (let i = 0; i < list.length; ++i) {
                        if (list[i].id === root.cam.activeModelId) return i;
                    }
                    return -1;
                }
                enabled: !root.cam.busy && root.cam.models.length > 0
                onActivated: index => {
                    const item = root.cam.models[index];
                    if (item && item.id !== root.cam.activeModelId) {
                        root.cam.loadModel(item.source || item.id);
                    }
                }
            }

            ShellButton {
                objectName: "camera-pick"
                theme: root.theme
                icon: "folder"
                iconTint: root.theme.overviewInk
                hint: "Load model file"
                implicitWidth: 42; implicitHeight: 42; radius: 21
                color: hovered || activeFocus ? root.theme.surfaceContainerHighest : root.theme.surfaceContainerHigh
                onClicked: root.cam.pickModel()
            }

            ShellButton {
                objectName: "camera-reset-pose"
                theme: root.theme
                icon: "rotate-cw"
                iconTint: root.theme.overviewInk
                hint: "Reset pose"
                implicitWidth: 42; implicitHeight: 42; radius: 21
                color: hovered || activeFocus ? root.theme.surfaceContainerHighest : root.theme.surfaceContainerHigh
                enabled: !root.cam.busy
                onClicked: root.cam.resetPose()
            }
        }

        RowLayout {
            visible: root.cam.waytuberActive
            Layout.fillWidth: true
            spacing: 8

            PillToggle {
                theme: root.theme
                Layout.fillWidth: true; Layout.preferredWidth: 1
                selected: root.cam.faceCamEnabled
                enabled: !root.cam.busy
                text: "Face"
                onClicked: root.cam.setTracking({face: !root.cam.faceCamEnabled})
            }

            PillToggle {
                theme: root.theme
                Layout.fillWidth: true; Layout.preferredWidth: 1
                selected: root.cam.micEnabled
                enabled: !root.cam.busy
                text: "Mic"
                onClicked: root.cam.setTracking({mic: !root.cam.micEnabled})
            }

            PillToggle {
                theme: root.theme
                Layout.fillWidth: true; Layout.preferredWidth: 1
                selected: root.cam.vmcEnabled
                enabled: !root.cam.busy
                text: "VMC"
                onClicked: root.cam.setTracking({vmc: !root.cam.vmcEnabled})
            }
        }

        RowLayout {
            visible: root.cam.waytuberActive
            Layout.fillWidth: true
            spacing: 8

            PillComboBox {
                id: exprBox
                objectName: "camera-expression"
                theme: root.theme
                Layout.fillWidth: true; Layout.preferredWidth: 1
                model: root.cam.expressions
                displayText: root.cam.activeExpression
                currentIndex: Math.max(0, root.cam.expressions.indexOf(root.cam.activeExpression))
                enabled: !root.cam.busy && root.cam.expressions.length > 0
                onActivated: index => root.cam.setExpression(root.cam.expressions[index])
            }

            PillComboBox {
                id: bgBox
                objectName: "camera-background"
                theme: root.theme
                Layout.fillWidth: true; Layout.preferredWidth: 1
                model: root.backgroundChoices
                optionLabel: item => item.label
                displayText: {
                    const hit = root.backgroundChoices.find(c => c.key === root.cam.backgroundKey);
                    return hit ? hit.label : "Studio";
                }
                currentIndex: Math.max(0, root.backgroundChoices.findIndex(c => c.key === root.cam.backgroundKey))
                enabled: !root.cam.busy
                onActivated: index => root.cam.setBackground(root.backgroundChoices[index].key)
            }
        }

        Text {
            visible: !root.cam.waytuberActive && root.cam.cameraInUse
            Layout.fillWidth: true
            text: root.cam.activeCameraNames.join(", ")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font: root.theme.textFont
            color: root.theme.secondary
        }

        Text {
            visible: root.cam.error.length > 0
            Layout.fillWidth: true
            text: root.cam.error
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font: root.theme.textFont
            color: root.theme.red
        }
    }
}
