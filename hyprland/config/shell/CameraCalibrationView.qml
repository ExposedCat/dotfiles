import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets

Rectangle {
    id: card
    required property var cam
    required property var theme
    readonly property var cal: cam.calibrationState

    objectName: "cameraCalibrationCard"
    radius: 32
    color: theme.sheetSurface
    border.width: 1
    border.color: Qt.alpha(theme.overviewInk, 0.08)

    component ActionPill: Rectangle {
        id: btn
        property string label: ""
        property string iconName: ""
        property bool primary: false
        property bool subtle: false
        property real fillProgress: 0
        signal activated()
        readonly property bool hovered: btnMouse.containsMouse || activeFocus

        implicitHeight: 48
        implicitWidth: btnRow.implicitWidth + (primary ? 40 : 32)
        radius: hovered ? 18 : 24
        color: primary ? (hovered ? Qt.lighter(card.theme.primary, 1.04) : card.theme.primary)
            : subtle ? (hovered ? card.theme.surfaceContainerHigh : "transparent")
            : (hovered ? card.theme.surfaceContainerHighest : card.theme.surfaceContainerHigh)
        clip: true
        Behavior on color { ColorAnimation { duration: 130 } }
        Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }

        Rectangle {
            visible: btn.primary && btn.fillProgress > 0.01
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
            width: parent.width * Math.max(0, Math.min(1, btn.fillProgress))
            color: Qt.alpha(card.theme.green, 0.35)
            Behavior on width { NumberAnimation { duration: 100 } }
        }

        RowLayout {
            id: btnRow
            anchors.centerIn: parent
            spacing: 8
            ShellIcon {
                visible: btn.iconName.length > 0
                Layout.preferredWidth: 18; Layout.preferredHeight: 18
                name: btn.iconName
                tint: btn.primary ? card.theme.primaryInk : card.theme.overviewInk
            }
            Text {
                text: btn.label
                textFormat: Text.PlainText
                font.family: card.theme.fontFamily
                font.pixelSize: 16
                font.weight: btn.primary ? Font.Bold : Font.DemiBold
                color: btn.primary ? card.theme.primaryInk
                    : btn.subtle ? card.theme.overviewSecondary
                    : card.theme.overviewInk
            }
        }

        MouseArea {
            id: btnMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: btn.activated()
        }
    }

    MouseArea { anchors.fill: parent }

    RowLayout {
        anchors { fill: parent; margins: 24 }
        spacing: 24

        // ============ LEFT: LARGE LIVE AVATAR + LANDMARKS PREVIEW ============
        ClippingRectangle {
            id: previewStage
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: 26
            color: card.theme.surfaceContainerHigh

            Image {
                id: feedImage
                anchors.fill: parent
                source: card.cam.previewFrameUrl
                cache: false
                asynchronous: false
                smooth: true
                fillMode: Image.PreserveAspectCrop
                visible: card.cam.previewActive && card.cam.previewFrameUrl.length > 0
                transform: Scale {
                    origin.x: feedImage.width / 2
                    xScale: card.cam.previewMirrored ? -1 : 1
                }
            }

            Column {
                anchors.centerIn: parent
                spacing: 14
                visible: card.cam.previewFrameUrl.length === 0

                Spinner {
                    anchors.horizontalCenter: parent.horizontalCenter
                    running: card.cam.calibrationOpen && card.cam.previewFrameUrl.length === 0
                    width: 32; height: 32
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Starting camera preview…"
                    font.family: card.theme.fontFamily
                    font.pixelSize: 16
                    color: card.theme.overviewSecondary
                }
            }

            // Live Detection Status Pill (top-right inside preview so it never covers top-left PiP)
            Rectangle {
                anchors { top: parent.top; right: parent.right; margins: 14 }
                implicitHeight: 38
                implicitWidth: statusRow.implicitWidth + 24
                radius: 19
                color: Qt.alpha(card.theme.sheetSurface, 0.86)

                RowLayout {
                    id: statusRow
                    anchors.centerIn: parent
                    spacing: 8

                    Rectangle {
                        width: 10; height: 10; radius: 5
                        color: card.cal.face_detected ? card.theme.green : card.theme.amber
                        Behavior on color { ColorAnimation { duration: 150 } }
                    }

                    Text {
                        text: {
                            if (!card.cal.face_detected) return "No face";
                            if (card.cal.hands_detected > 0) {
                                return "Face · " + card.cal.hands_detected + (card.cal.hands_detected === 1 ? " hand" : " hands");
                            }
                            return "Face tracked";
                        }
                        textFormat: Text.PlainText
                        font.family: card.theme.fontFamily
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                        color: card.theme.overviewInk
                    }
                }
            }

            // Bottom-right Mirror Toggle
            ShellButton {
                anchors { right: parent.right; bottom: parent.bottom; margins: 14 }
                theme: card.theme
                width: 40; height: 40; radius: 20
                color: card.cam.previewMirrored ? card.theme.primaryContainer : Qt.alpha(card.theme.sheetSurface, 0.84)
                icon: "flip-horizontal-2"
                iconSize: 18
                iconTint: card.cam.previewMirrored ? card.theme.primary : card.theme.overviewInk
                hint: card.cam.previewMirrored ? "Unmirror preview" : "Mirror preview"
                onClicked: card.cam.togglePreviewMirrored()
            }
        }

        // ============ RIGHT: STEP-BY-STEP GUIDED WIZARD ============
        ColumnLayout {
            Layout.preferredWidth: 380
            Layout.minimumWidth: 350
            Layout.maximumWidth: 400
            Layout.fillHeight: true
            spacing: 16

            // Segmented Progress Header + Close Button
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: Math.max(1, card.cal.total_steps || 6)
                        Rectangle {
                            required property int index
                            readonly property bool done: card.cal.completed || index < card.cal.step_index
                            readonly property bool current: !card.cal.completed && card.cal.active && index === card.cal.step_index
                            Layout.fillWidth: true
                            implicitHeight: 6
                            radius: 3
                            color: card.theme.surfaceContainerHighest
                            clip: true

                            Rectangle {
                                anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
                                radius: 3
                                width: parent.done ? parent.width
                                    : parent.current ? parent.width * Math.max(0.12, card.cal.step_progress || 0)
                                    : 0
                                color: parent.done ? card.theme.green : card.theme.primary
                                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                Behavior on color { ColorAnimation { duration: 180 } }
                            }
                        }
                    }
                }

                ShellButton {
                    objectName: "camera-calibration-close"
                    theme: card.theme
                    Layout.preferredWidth: 38; Layout.preferredHeight: 38
                    radius: 19
                    color: card.theme.surfaceContainerHigh
                    icon: "x"
                    iconSize: 18
                    iconTint: card.theme.overviewInk
                    hint: "Close calibration"
                    onClicked: card.cam.closeCalibration()
                }
            }

            // Active Step Content
            ColumnLayout {
                visible: !card.cal.completed
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 14

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        Layout.fillWidth: true
                        text: card.cal.step_title || "Neutral pose"
                        textFormat: Text.PlainText
                        font.family: card.theme.fontFamily
                        font.pixelSize: 28
                        font.weight: Font.Bold
                        color: card.theme.overviewInk
                    }

                    Rectangle {
                        implicitHeight: 30
                        implicitWidth: stepNum.implicitWidth + 20
                        radius: 15
                        color: card.theme.surfaceContainerHigh
                        Text {
                            id: stepNum
                            anchors.centerIn: parent
                            text: ((card.cal.step_index || 0) + 1) + " / " + (card.cal.total_steps || 6)
                            font.family: card.theme.fontFamily
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            color: card.theme.overviewSecondary
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: card.cal.instruction || "Look naturally at the screen and relax your face"
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    lineHeight: 1.35
                    font.family: card.theme.fontFamily
                    font.pixelSize: 16
                    color: card.theme.overviewSecondary
                }

                // Neutral Lock Bar
                Rectangle {
                    visible: card.cal.step_id === "neutral"
                    Layout.fillWidth: true
                    implicitHeight: 10
                    radius: 5
                    color: card.theme.surfaceContainerHighest
                    clip: true

                    Rectangle {
                        anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
                        radius: 5
                        width: parent.width * Math.max(0, Math.min(1, card.cal.step_progress || 0))
                        color: card.theme.primary
                        Behavior on width { NumberAnimation { duration: 120 } }
                    }
                }

                // Live Interactive Checklist
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Repeater {
                        model: card.cal.checklist || []
                        Rectangle {
                            id: checkCard
                            required property var modelData
                            readonly property bool done: !!modelData.done
                            Layout.fillWidth: true
                            implicitHeight: 48
                            radius: 18
                            color: done ? card.theme.primaryContainer : card.theme.surfaceContainerHigh
                            Behavior on color { ColorAnimation { duration: 180 } }

                            RowLayout {
                                anchors { fill: parent; leftMargin: 14; rightMargin: 16 }
                                spacing: 12

                                Rectangle {
                                    Layout.preferredWidth: 24; Layout.preferredHeight: 24
                                    radius: 12
                                    color: checkCard.done ? card.theme.primary : "transparent"
                                    border.width: checkCard.done ? 0 : 2
                                    border.color: Qt.alpha(card.theme.overviewSecondary, 0.5)
                                    Behavior on color { ColorAnimation { duration: 160 } }

                                    ShellIcon {
                                        anchors.centerIn: parent
                                        visible: checkCard.done
                                        width: 14; height: 14
                                        name: "check"
                                        tint: card.theme.primaryInk
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: checkCard.modelData.label || ""
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    font.family: card.theme.fontFamily
                                    font.pixelSize: 16
                                    font.weight: checkCard.done ? Font.DemiBold : Font.Medium
                                    color: checkCard.done ? card.theme.primaryContainerInk : card.theme.overviewInk
                                }
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }

            // Completed State Content
            ColumnLayout {
                visible: !!card.cal.completed
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 16

                Item { Layout.fillHeight: true }

                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    width: 68; height: 68; radius: 34
                    color: card.theme.green

                    ShellIcon {
                        anchors.centerIn: parent
                        width: 32; height: 32
                        name: "check"
                        tint: card.theme.greenInk
                    }
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: "Calibration saved"
                    font.family: card.theme.fontFamily
                    font.pixelSize: 28
                    font.weight: Font.Bold
                    color: card.theme.overviewInk
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    lineHeight: 1.35
                    text: "Your personal head angle, eye blinks, expressions, and limb ranges are now active."
                    font.family: card.theme.fontFamily
                    font.pixelSize: 16
                    color: card.theme.overviewSecondary
                }

                Item { Layout.fillHeight: true }
            }

            // Bottom Action Controls
            RowLayout {
                visible: !card.cal.completed
                Layout.fillWidth: true
                spacing: 8

                ActionPill {
                    label: (card.cal.step_index || 0) > 0 ? "Back" : "Cancel"
                    subtle: true
                    onActivated: {
                        if ((card.cal.step_index || 0) > 0) card.cam.calibrationBack();
                        else card.cam.closeCalibration();
                    }
                }

                Item { Layout.fillWidth: true }

                ActionPill {
                    label: "Skip"
                    onActivated: card.cam.calibrationSkip()
                }

                ActionPill {
                    primary: true
                    label: (card.cal.step_index || 0) + 1 >= (card.cal.total_steps || 6) ? "Finish" : "Next"
                    fillProgress: card.cal.hold_progress || 0
                    onActivated: card.cam.calibrationNext()
                }
            }

            RowLayout {
                visible: !!card.cal.completed
                Layout.fillWidth: true
                spacing: 8

                ActionPill {
                    label: "Reset"
                    subtle: true
                    onActivated: {
                        card.cam.resetCalibration();
                        card.cam.closeCalibration();
                    }
                }

                ActionPill {
                    label: "Again"
                    iconName: "rotate-cw"
                    onActivated: card.cam.openCalibration()
                }

                Item { Layout.fillWidth: true }

                ActionPill {
                    primary: true
                    label: "Done"
                    onActivated: card.cam.closeCalibration()
                }
            }
        }
    }
}
