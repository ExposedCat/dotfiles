import QtQuick

Rectangle {
    id: root
    required property var theme
    property bool active: true
    radius: height / 2
    color: theme.surfaceContainerHighest
    opacity: 0.72
    SequentialAnimation on opacity {
        loops: Animation.Infinite
        running: root.visible && root.active
        NumberAnimation { to: 0.35; duration: 850; easing.type: Easing.InOutSine }
        NumberAnimation { to: 0.82; duration: 850; easing.type: Easing.InOutSine }
    }
}
