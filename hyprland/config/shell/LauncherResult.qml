import QtQuick
import QtQuick.Layouts
import Quickshell

Rectangle {
    id: root
    required property var theme
    required property var modelData
    required property int index
    property bool selected: false
    property bool isFirst: false
    property bool isLast: false
    property bool favorite: false
    property bool canReuseValue: false
    signal pointerMoved(real x, real y)
    signal activated()
    signal reuseRequested()

    height: 54
    topLeftRadius: selected ? 18 : isFirst ? 22 : 6
    topRightRadius: topLeftRadius
    bottomLeftRadius: selected ? 18 : isLast ? 22 : 6
    bottomRightRadius: bottomLeftRadius
    color: selected ? theme.primaryContainer : theme.surfaceContainerHigh
    Behavior on color { ColorAnimation { duration: 140 } }
    Behavior on topLeftRadius { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }
    Behavior on bottomLeftRadius { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }

    MouseArea {
        anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
        onPositionChanged: mouse => root.pointerMoved(mouse.x, mouse.y)
        onClicked: root.activated()
    }

    RowLayout {
        anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
        spacing: 12
        Rectangle {
            Layout.preferredWidth: 38; Layout.preferredHeight: 38
            radius: root.selected ? 19 : 13
            color: resultIcon.visible ? "transparent"
                : root.selected ? root.theme.primary : root.theme.surfaceContainerHighest
            Behavior on radius { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }
            Behavior on color { ColorAnimation { duration: 140 } }
            SystemImage {
                id: resultIcon; anchors.centerIn: parent; width: 32; height: 32
                iconSource: root.modelData.icon || ""
                symbolicColor: root.selected ? root.theme.primaryContainerInk : root.theme.text
                sourceSize.width: 64; sourceSize.height: 64; fillMode: Image.PreserveAspectFit
            }
            Text {
                anchors.centerIn: parent; visible: !resultIcon.visible
                text: root.modelData.glyph || ({app: "◇", file: "▤", bookmark: "↗", web: "⌕", currency: "⇄", date: "◷", calculation: "="})[root.modelData.kind] || "·"
                width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                font: root.theme.textFont
                color: root.selected ? root.theme.primaryInk : root.theme.primary
                textFormat: Text.PlainText
            }
        }
        Text {
            Layout.fillWidth: true
            text: root.modelData.name; textFormat: Text.PlainText
            font: root.theme.textFont
            color: root.selected ? root.theme.primaryContainerInk : root.theme.text
            elide: Text.ElideRight
        }
        Text {
            Layout.preferredWidth: Math.min(implicitWidth, root.width * 0.44)
            text: root.modelData.description || (root.modelData.kind === "currency" ? root.modelData.rateDate || "" : "")
            textFormat: Text.PlainText; horizontalAlignment: Text.AlignRight
            font: root.theme.textFont
            color: root.selected ? Qt.alpha(root.theme.primaryContainerInk, 0.8) : root.theme.secondary
            elide: Text.ElideRight
        }
        Text { text: "★"; visible: root.favorite; color: root.theme.tertiary; font: root.theme.textFont }
        ShellButton {
            visible: root.canReuseValue
            theme: root.theme
            text: "Tab"
            Accessible.name: "Use result in search (Tab)"
            activeFocusOnTab: false
            Layout.preferredHeight: 30
            radius: 15
            color: root.theme.surfaceContainerHighest
            onClicked: root.reuseRequested()
        }
    }

    Accessible.role: Accessible.Button
    Accessible.name: modelData.name + ". " + (modelData.description || "")
    Accessible.onPressAction: activated()
}
