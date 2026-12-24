import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
    id: root
    required property var shell
    required property var theme
    readonly property var cam: shell.camera
    readonly property var cal: cam.calibrationState
    readonly property bool opened: cam.calibrationOpen

    screen: shell.mainScreen
    visible: opened
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.namespace: "dotfiles-camera-calibration"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Item {
        anchors.fill: parent
        focus: root.opened
        Keys.onEscapePressed: root.cam.closeCalibration()
        Keys.onReturnPressed: {
            if (root.cal.completed) root.cam.closeCalibration();
            else if (root.cal.active) root.cam.calibrationNext();
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0.05, 0.04, 0.06, 0.62)
        MouseArea {
            anchors.fill: parent
            onClicked: root.cam.closeCalibration()
        }
    }

    CameraCalibrationView {
        anchors.centerIn: parent
        width: Math.min(root.width - 64, 1120)
        height: Math.min(root.height - 64, 590)
        cam: root.cam
        theme: root.theme
    }
}
