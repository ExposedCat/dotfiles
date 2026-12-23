// Adapted from Ricelin's PillBody.qml, copyright (c) 2026 Gakuseei.
// https://github.com/Gakuseei/Ricelin — MIT; see RICELIN-LICENSE.txt.
import QtQuick

Item {
    id: root
    required property var theme
    property real radius: 20
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: root.theme.sheetSurface
    }
}
