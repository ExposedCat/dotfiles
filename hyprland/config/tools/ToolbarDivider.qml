import QtQuick
import QtQuick.Layouts

Item {
    id: root
    required property var theme
    property bool vertical: false
    property real span: 20

    Layout.preferredWidth: vertical ? Math.max(24, span + 20) : 9
    Layout.preferredHeight: vertical ? 9 : 24
    Layout.alignment: Qt.AlignCenter

    Rectangle {
        anchors.centerIn: parent
        width: root.vertical ? root.span : 1
        height: root.vertical ? 1 : 20
        radius: 0.5
        color: Qt.alpha(root.theme.overviewSecondary, 0.24)
    }
}
