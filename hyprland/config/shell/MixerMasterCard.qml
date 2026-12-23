import QtQuick
import QtQuick.Layouts

Rectangle {
    id: card
    required property var theme
    property string controlId: ""
    property string selectorName: ""
    property string title: ""
    property string hint: ""
    property string icon: "volume-2"
    property bool muted: false
    property real backendValue: 0
    property bool available: true
    property string deviceName: ""
    property bool hasDevices: false
    property bool expanded: false
    property color cardColor: theme.tertiaryContainer
    property color accentColor: theme.primary
    property color accentInk: theme.primaryInk
    signal toggleRequested()
    signal devicePickerRequested()
    signal moved(real value)
    signal focused(var slider)

    Layout.fillWidth: true
    Layout.preferredWidth: 1
    Layout.minimumWidth: 0
    implicitHeight: cardCol.implicitHeight + 32
    radius: 26
    color: cardColor

    ColumnLayout {
        id: cardCol
        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 16; rightMargin: 16 }
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            ShellButton {
                objectName: "audioIcon:" + card.controlId
                theme: card.theme
                Layout.preferredWidth: 48
                Layout.preferredHeight: 48
                radius: card.muted ? 24 : 16
                color: card.muted ? card.theme.surfaceContainerHighest : card.accentColor
                icon: card.icon
                iconSize: 22
                iconTint: card.muted ? card.theme.overviewSecondary : card.accentInk
                enabled: card.available || card.hasDevices
                mouseButtons: Qt.LeftButton | Qt.RightButton
                hint: card.hint + (card.muted ? " · unmute" : " · mute") + "; right-click to choose device"
                onClicked: button => {
                    if (button === Qt.RightButton) card.devicePickerRequested();
                    else if (card.available) card.toggleRequested();
                }
            }

            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: card.title
                elide: Text.ElideRight
                font.family: card.theme.fontFamily
                font.pixelSize: 20
                font.weight: Font.Bold
                color: card.theme.overviewInk
            }

            Text {
                text: card.available ? Math.round(masterSlider.value * 100) + "%" : "—"
                font.family: card.theme.fontFamily
                font.features: card.theme.textFont.features
                font.pixelSize: 22
                font.weight: Font.Bold
                color: card.muted ? card.theme.overviewSecondary : card.accentColor
            }
        }

        Rectangle {
            id: devChip
            objectName: card.selectorName + "Button"
            Layout.fillWidth: true
            implicitHeight: 38
            radius: card.expanded || chipMouse.containsMouse ? 14 : 19
            color: card.expanded ? card.theme.primaryContainer
                : chipMouse.containsMouse ? card.theme.surfaceContainerHighest
                : Qt.alpha(card.theme.overviewInk, 0.08)
            Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
            Behavior on color { ColorAnimation { duration: 130 } }

            RowLayout {
                anchors { fill: parent; leftMargin: 14; rightMargin: 12 }
                spacing: 6
                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: card.deviceName
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: card.theme.fontFamily
                    font.pixelSize: 18
                    font.weight: Font.Medium
                    color: card.expanded ? card.theme.primaryContainerInk : card.theme.overviewSecondary
                }
                ShellIcon {
                    name: card.expanded ? "chevron-up" : "chevron-down"
                    Layout.preferredWidth: 18; Layout.preferredHeight: 18
                    tint: card.expanded ? card.theme.primary : card.theme.overviewSecondary
                }
            }

            MouseArea {
                id: chipMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: card.hasDevices
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: card.devicePickerRequested()
            }
        }

        PillSlider {
            id: masterSlider
            objectName: "fader:" + card.controlId
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredHeight: 30
            muted: card.muted
            activeColor: card.accentColor
            trackColor: card.theme.surfaceContainerHighest
            mutedColor: Qt.alpha(card.theme.overviewSecondary, 0.45)
            backendValue: card.backendValue
            enabled: card.available
            wheelEnabled: true
            onMoved: { card.focused(this); card.moved(value); }
            onHoveredChanged: { if (hovered) card.focused(this); }
            onActiveFocusChanged: { if (activeFocus) card.focused(this); }
            onPressedChanged: { if (pressed) card.focused(this); }
            Accessible.name: card.hint
        }
    }
}
