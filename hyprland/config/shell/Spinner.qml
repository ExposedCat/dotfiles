import QtQuick

Item {
    id: root
    property bool running: true
    property color tint: "transparent"
    implicitWidth: 22
    implicitHeight: 22
    ShellIcon { anchors.fill: parent; name: "loader-circle"; tint: root.tint }
    RotationAnimator on rotation { from: 0; to: 360; duration: 850; loops: Animation.Infinite; running: root.running && root.visible }
}
