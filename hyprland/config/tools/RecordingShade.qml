import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "CaptureGeometry.js" as Geometry

PanelWindow {
    id: shade
    PillTheme { id: theme }
    required property var display
    required property var selection
    screen: Quickshell.screens.find(s => s.name === display.name) || Quickshell.screens[0]
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    // Empty input region: applications remain clickable across both displays.
    mask: Region {}
    WlrLayershell.namespace: "dotfiles-record-shade"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    readonly property var projectedSelection: Geometry.projectRect(selection, display)
    readonly property var localSelection: Geometry.local(selection, display)
    readonly property bool target: localSelection.width > 0 && localSelection.height > 0
    readonly property color dim: Qt.alpha("#141215", 0.62)
    readonly property bool showIndicator: target
        && Math.abs(projectedSelection.x - localSelection.x) < 1
        && Math.abs(projectedSelection.y - localSelection.y) < 1
        && (localSelection.y >= indicator.height + 14
            || localSelection.y + localSelection.height + indicator.height + 14 <= shade.height)
    property real pulse: 1

    SequentialAnimation on pulse {
        running: shade.visible
        loops: Animation.Infinite
        NumberAnimation { from: 1.0; to: 0.62; duration: 1100; easing.type: Easing.InOutSine }
        NumberAnimation { from: 0.62; to: 1.0; duration: 1100; easing.type: Easing.InOutSine }
    }

    Rectangle { width: shade.width; height: shade.target ? localSelection.y : shade.height; color: shade.dim }
    Rectangle { visible: shade.target; x: 0; y: localSelection.y; width: localSelection.x; height: localSelection.height; color: shade.dim }
    Rectangle { visible: shade.target; x: localSelection.x + localSelection.width; y: localSelection.y; width: Math.max(0, shade.width - x); height: localSelection.height; color: shade.dim }
    Rectangle { visible: shade.target; x: 0; y: localSelection.y + localSelection.height; width: shade.width; height: Math.max(0, shade.height - y); color: shade.dim }

    // These edges are strictly outside the encoded global rectangle.
    Item {
        anchors.fill: parent
        opacity: 0.72 + 0.28 * shade.pulse
        Rectangle { x: projectedSelection.x - 2; y: projectedSelection.y - 2; width: projectedSelection.width + 4; height: 2; color: theme.errorRole }
        Rectangle { x: projectedSelection.x - 2; y: projectedSelection.y + projectedSelection.height; width: projectedSelection.width + 4; height: 2; color: theme.errorRole }
        Rectangle { x: projectedSelection.x - 2; y: projectedSelection.y; width: 2; height: projectedSelection.height; color: theme.errorRole }
        Rectangle { x: projectedSelection.x + projectedSelection.width; y: projectedSelection.y; width: 2; height: projectedSelection.height; color: theme.errorRole }
    }

    // Placed strictly outside the recorded area when there is clearance.
    Item {
        id: indicator
        visible: shade.showIndicator
        width: indicatorRow.implicitWidth + 22
        height: 30
        x: Math.round(Math.max(8, Math.min(shade.width - width - 8, localSelection.x)))
        y: Math.round(localSelection.y >= height + 12
            ? localSelection.y - height - 10
            : localSelection.y + localSelection.height + 10)

        RectangularShadow {
            anchors.fill: indicatorPill
            radius: indicatorPill.radius
            blur: 24
            offset: Qt.vector2d(0, 6)
            color: theme.overviewShadow
        }
        Rectangle {
            id: indicatorPill
            anchors.fill: parent
            radius: height / 2
            color: theme.sheetSurface
            Row {
                id: indicatorRow
                anchors.centerIn: parent
                spacing: 7
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 8; height: 8; radius: 4
                    color: theme.errorRole
                    opacity: 0.45 + 0.55 * shade.pulse
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Recording"
                    font.family: theme.fontFamily
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    color: theme.overviewInk
                }
            }
        }
    }
}
