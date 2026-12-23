import QtQuick
import QtQuick.Controls

Slider {
    id: root
    property real backendValue: 0
    property bool muted: false
    property color activeColor: "#efd2cc"
    property color trackColor: "#3d393d"
    property color mutedColor: "#70c4bcbd"
    implicitHeight: 30
    hoverEnabled: true

    Binding {
        target: root
        property: "value"
        value: root.backendValue
        when: !root.pressed
        restoreMode: Binding.RestoreNone
    }

    background: Item {
        x: root.leftPadding; width: root.availableWidth
        y: root.topPadding; height: root.availableHeight
        readonly property real center: root.visualPosition * (width - root.handle.width) + root.handle.width / 2
        readonly property real gap: 6
        readonly property real trackHeight: 16

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, parent.center - parent.gap)
            height: parent.trackHeight
            topLeftRadius: height / 2; bottomLeftRadius: height / 2
            topRightRadius: 4; bottomRightRadius: 4
            color: root.muted ? root.mutedColor : root.activeColor
        }

        Rectangle {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: Math.max(0, parent.width - parent.center - parent.gap)
            height: parent.trackHeight
            topLeftRadius: 4; bottomLeftRadius: 4
            topRightRadius: height / 2; bottomRightRadius: height / 2
            color: root.trackColor

            Rectangle {
                anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                width: 4; height: 4; radius: 2
                color: root.muted ? root.mutedColor : root.activeColor
                opacity: 0.7
                visible: parent.width > 16
            }
        }
    }

    handle: Rectangle {
        x: root.leftPadding + root.visualPosition * (root.availableWidth - width)
        y: root.topPadding + (root.availableHeight - height) / 2
        width: 4
        height: 26
        radius: 2
        color: root.muted ? root.mutedColor : root.activeColor
    }

    HoverHandler { cursorShape: root.enabled ? Qt.SizeHorCursor : Qt.ArrowCursor }
}
