import QtQuick
import QtQuick.Controls

CheckBox {
    font.family: root.theme.fontFamily; font.weight: root.theme.fontWeight; font.pixelSize: root.theme.bodySize
    id: root
    required property var theme
    implicitHeight: 32
    spacing: 9
    padding: 0
    indicator: Rectangle {
        id: box
        implicitWidth: 20; implicitHeight: 20
        x: 0; y: (root.height - height) / 2
        radius: root.checked ? 6 : 10
        color: root.checked ? root.theme.primary : root.theme.surfaceContainerHighest
        border.width: root.activeFocus ? 2 : 0
        border.color: root.theme.primary
        Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
        Text { font.family: root.theme.fontFamily; font.weight: Font.Bold; font.pixelSize: 14; anchors.centerIn: parent; visible: root.checked; text: "✓"; color: root.theme.primaryInk }
    }
    contentItem: Text {
        font.family: root.theme.fontFamily; font.weight: root.theme.fontWeight; font.pixelSize: root.theme.bodySize
        text: root.text; textFormat: Text.PlainText
        leftPadding: root.indicator.width + root.spacing
        verticalAlignment: Text.AlignVCenter
        color: root.theme.secondary;
    }
    HoverHandler { cursorShape: Qt.PointingHandCursor }
}
