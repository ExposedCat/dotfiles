import QtQuick
import QtQuick.Layouts

Rectangle {
    id: root
    required property var theme
    property string text: ""
    property bool primary: false
    signal clicked()
    implicitWidth: Math.max(76, label.implicitWidth + 30)
    implicitHeight: 40
    radius: primary ? 14 : height / 2
    color: primary && enabled ? root.theme.primary : pointer.containsMouse || activeFocus ? root.theme.surfaceContainerHighest : root.theme.surfaceContainerHigh
    opacity: enabled ? 1 : 0.45
    scale: pointer.pressed ? 0.95 : 1
    Behavior on color { ColorAnimation { duration: 140 } }
    Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: clicked()
    Keys.onReturnPressed: clicked()
    Keys.onSpacePressed: clicked()
    Text { font.family: root.theme.fontFamily; font.weight: root.primary ? Font.DemiBold : root.theme.fontWeight; font.pixelSize: root.theme.bodySize; id: label; anchors.centerIn: parent; text: root.text; textFormat: Text.PlainText; color: root.primary && root.enabled ? root.theme.primaryInk : root.theme.text }
    MouseArea { id: pointer; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.clicked() }
}
