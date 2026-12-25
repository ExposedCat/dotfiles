import QtQuick
import QtQuick.Layouts

Rectangle {
    id: root
    required property var theme
    property string icon: ""
    property color iconTint: "transparent"
    property color textTint: danger ? theme.red : selected ? theme.accent : theme.text
    property string text: ""
    property string hint: ""
    // Hints name icon buttons for accessibility; the shell never shows tooltips.
    property bool selected: false
    property bool danger: false
    property bool indicator: false
    property alias mouseButtons: pointer.acceptedButtons
    signal clicked(int button)
    signal scrolled(real delta)
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: text || hint
    Accessible.onPressAction: clicked(Qt.LeftButton)
    Keys.onReturnPressed: clicked(Qt.LeftButton)
    Keys.onSpacePressed: clicked(Qt.LeftButton)
    readonly property real implicitContentWidth: content.implicitWidth
    property int iconSize: 21
    property bool pending: false
    property bool elideText: false
    property bool animateShape: true
    implicitWidth: content.implicitWidth + 22
    implicitHeight: 36
    radius: 12
    readonly property bool hovered: buttonHover.hovered
    color: selected ? theme.primaryContainer
        : hovered || activeFocus ? theme.surfaceContainerHighest
        : Qt.alpha(theme.surfaceContainerHighest, 0)
    opacity: enabled || pending ? 1 : 0.45
    scale: pointer.pressed ? 0.95 : 1
    Behavior on color { enabled: root.animateShape; ColorAnimation { duration: 150 } }
    Behavior on radius { enabled: root.animateShape; NumberAnimation { duration: 220; easing.type: Easing.OutBack; easing.overshoot: 1.15 } }
    Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
    RowLayout {
        id: content
        x: Math.round((parent.width - width) / 2)
        y: Math.round((parent.height - height) / 2)
        spacing: 7
        ShellIcon {
            name: root.icon
            tint: root.iconTint
            Layout.preferredWidth: root.iconSize; Layout.preferredHeight: root.iconSize
            visible: root.icon.length > 0 && !root.pending
        }
        Spinner { visible: root.pending; running: visible; tint: root.iconTint; Layout.preferredWidth: root.iconSize; Layout.preferredHeight: root.iconSize }
        Text { font: root.theme.textFont; Layout.maximumWidth: root.elideText ? Math.max(0, root.width - 22 - (root.icon.length > 0 || root.pending ? root.iconSize + 7 : 0) - (root.indicator ? 13 : 0)) : Infinity; elide: Text.ElideRight; visible: root.text.length > 0; text: root.text; textFormat: Text.PlainText; color: root.textTint }
        Rectangle { visible: root.indicator; Layout.preferredWidth: 6; Layout.preferredHeight: 6; radius: 3; color: root.theme.accent }
    }
    HoverHandler { id: buttonHover }
    MouseArea {
        id: pointer
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton
        onClicked: event => root.clicked(event.button)
        onWheel: event => root.scrolled(event.angleDelta.y)
    }
}
