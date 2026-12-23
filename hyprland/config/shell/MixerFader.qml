import QtQuick
import QtQuick.Layouts

Rectangle {
    id: root
    required property var shell
    required property var theme
    property string icon: "volume-2"
    property string appIcon: ""
    property string fallbackAppIcon: ""
    property string label: ""
    property string controlId: ""
    property string hint: ""
    property real backendValue: 0
    property bool available: true
    property bool muted: false
    property bool isFirst: true
    property bool isLast: true
    property alias slider: fader
    signal moved(real value)
    signal released(real value)
    signal focused(var slider)
    signal toggleRequested()

    implicitHeight: row.implicitHeight + 24
    topLeftRadius: isFirst ? 22 : 6
    topRightRadius: topLeftRadius
    bottomLeftRadius: isLast ? 22 : 6
    bottomRightRadius: bottomLeftRadius
    color: root.theme.surfaceContainerHigh

    TextMetrics {
        id: percentMetrics
        font.family: root.theme.fontFamily
        font.pixelSize: 20
        font.weight: Font.Bold
        font.features: root.theme.textFont.features
        text: "100%"
    }

    RowLayout {
        id: row
        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 14; rightMargin: 16 }
        spacing: 14

        ShellButton {
            id: toggleButton
            objectName: "audioIcon:" + root.controlId
            theme: root.theme
            Layout.preferredWidth: 46
            Layout.preferredHeight: 46
            Layout.alignment: Qt.AlignVCenter
            radius: root.muted ? 23 : 15
            color: appImage.visible && !root.muted ? "transparent" : root.theme.surfaceContainerHighest
            enabled: root.available
            icon: appImage.visible ? "" : root.icon
            iconSize: 22
            iconTint: root.muted ? root.theme.overviewSecondary : root.theme.tertiary
            hint: root.hint + (root.muted ? " · unmute" : " · mute")
            onClicked: { if (root.available) root.toggleRequested(); }

            SystemImage {
                id: appImage
                anchors.centerIn: parent
                width: 36; height: 36
                iconSource: root.appIcon
                fallbackIcon: root.fallbackAppIcon
                symbolicColor: root.muted ? root.theme.overviewSecondary : root.theme.overviewInk
                sourceSize.width: 72; sourceSize.height: 72
                fillMode: Image.PreserveAspectFit
                opacity: root.muted ? 0.42 : 1
            }

            Rectangle {
                visible: appImage.visible && root.muted
                anchors { right: parent.right; bottom: parent.bottom; margins: 1 }
                width: 20; height: 20; radius: 10
                color: root.theme.errorContainer
                ShellIcon {
                    anchors.centerIn: parent
                    width: 12; height: 12
                    name: "volume-x"
                    tint: root.theme.errorContainerInk
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Text {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.label
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: root.theme.fontFamily
                    font.pixelSize: 20
                    font.weight: Font.DemiBold
                    color: root.muted ? root.theme.overviewSecondary : root.theme.overviewInk
                }

                Text {
                    Layout.preferredWidth: Math.ceil(percentMetrics.advanceWidth)
                    horizontalAlignment: Text.AlignRight
                    text: root.available ? Math.round(fader.value * 100) + "%" : "—"
                    color: root.muted ? root.theme.overviewSecondary : root.theme.tertiary
                    font.family: root.theme.fontFamily
                    font.pixelSize: 20
                    font.weight: Font.Bold
                    font.features: root.theme.textFont.features
                }
            }

            PillSlider {
                id: fader
                objectName: "fader:" + root.controlId
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredHeight: 30
                muted: root.muted
                activeColor: root.theme.tertiary
                trackColor: root.theme.surfaceContainerHighest
                mutedColor: Qt.alpha(root.theme.overviewSecondary, 0.45)
                backendValue: root.backendValue
                enabled: root.available
                wheelEnabled: true
                onMoved: { root.focused(this); root.moved(value); }
                onHoveredChanged: { if (hovered) root.focused(this); }
                onActiveFocusChanged: { if (activeFocus) root.focused(this); }
                onPressedChanged: { if (pressed) root.focused(this); else root.released(value); }
                Accessible.name: root.hint
            }
        }
    }
}
