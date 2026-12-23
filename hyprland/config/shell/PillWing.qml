import QtQuick

Item {
    id: root
    required property var shell
    required property var theme
    required property var spaces
    property bool workspace: false
    property bool showing: false
    property real reveal: showing ? 1 : 0
    readonly property real naturalWidth: workspace ? switches.implicitWidth : 96
    property alias workspaceIndicator: switches
    width: naturalWidth; height: 40
    opacity: reveal
    visible: reveal > 0
    Behavior on reveal { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

    WorkspaceDots {
        id: switches
        shell: root.shell; theme: root.theme; spaces: root.spaces; floating: true
        framed: false; dot: 8; activeWidth: 26; gap: 8
        implicitHeight: 40
        selectedId: root.shell.osd.workspaceId
        visible: root.workspace
    }

    Item {
        id: osdBar
        visible: !root.workspace
        anchors.fill: parent
        readonly property real level: Math.max(0, Math.min(1, root.shell.osd.level))
        readonly property real center: level * (width - 4) + 2
        readonly property color fillColor: root.shell.osd.muted ? root.theme.secondary : root.theme.primary

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, osdBar.center - 5)
            height: 10
            topLeftRadius: 5; bottomLeftRadius: 5
            topRightRadius: 3; bottomRightRadius: 3
            color: osdBar.fillColor
            Behavior on width { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
        }

        Rectangle {
            x: osdBar.center - 1.5
            anchors.verticalCenter: parent.verticalCenter
            width: 3; height: 18; radius: 1.5
            color: osdBar.fillColor
            Behavior on x { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
        }

        Rectangle {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: Math.max(0, osdBar.width - osdBar.center - 5)
            height: 10
            topLeftRadius: 3; bottomLeftRadius: 3
            topRightRadius: 5; bottomRightRadius: 5
            color: root.theme.surfaceContainerHighest
        }

        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.shell.toggle("mixer") }
    }
}
