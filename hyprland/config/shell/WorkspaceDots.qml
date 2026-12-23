import QtQuick
import Quickshell.Hyprland

Item {
    id: root
    required property var shell
    required property var theme
    required property var spaces
    property int fixtureActive: 0
    property string selectedId: ""
    property bool floating: false
    readonly property int current: {
        const selected = selectedId ? spaces.findIndex(w => String(w.id) === selectedId) : -1;
        return selected >= 0 ? selected : shell.fixture ? Math.min(fixtureActive, Math.max(0, spaces.length - 1)) : Math.max(0, spaces.findIndex(w => w.active));
    }
    property real gap: 10
    property real dot: 10
    property real activeWidth: 34
    property real pillPadding: 13
    property bool framed: true
    readonly property real stripWidth: dots.implicitWidth + (framed ? 2 * pillPadding : 0)
    implicitWidth: floating ? stripWidth : Math.max(108, stripWidth + 16) + theme.panelWing * 2
    implicitHeight: Math.max(32, theme.panelHeight)

    function activate(index) {
        if (index < 0 || index >= spaces.length) return;
        if (shell.fixture) { fixtureActive = index; shell.fixtureEvent("workspace", {id: spaces[index].id}); }
        else Hyprland.dispatch("hl.dsp.focus({ workspace = " + spaces[index].id + " })");
    }

    NotchSurface { visible: !root.floating; anchors.fill: parent; wing: root.theme.panelWing; color: root.theme.background }

    Rectangle {
        visible: root.floating && root.framed
        anchors.verticalCenter: parent.verticalCenter
        width: root.stripWidth
        height: 30
        radius: 15
        color: root.theme.surfaceContainerHigh
    }

    Row {
        id: dots
        x: root.floating ? (root.framed ? root.pillPadding : 0) : Math.round((root.width - width) / 2)
        y: Math.round((root.height - height) / 2)
        spacing: root.gap
        Repeater {
            model: root.spaces
            Item {
                id: slot
                required property int index
                required property var modelData
                readonly property bool isCurrent: index === root.current
                width: isCurrent ? root.activeWidth : root.dot
                height: 28
                Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutBack; easing.overshoot: 1.15 } }

                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width
                    height: root.dot
                    radius: height / 2
                    color: slot.isCurrent ? root.theme.primary
                        : hover.hovered ? root.theme.overviewSecondary
                        : root.theme.overviewDot
                    Behavior on color { ColorAnimation { duration: 140 } }
                }

                HoverHandler { id: hover }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.activate(slot.index) }
                Accessible.role: Accessible.Button
                Accessible.name: "Workspace " + modelData.id
                Accessible.onPressAction: root.activate(index)
                activeFocusOnTab: true
                Keys.onReturnPressed: root.activate(index)
                Keys.onSpacePressed: root.activate(index)
            }
        }
    }

    property real scrollRemainder: 0
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        onWheel: event => {
            const angle = event.angleDelta.y || event.angleDelta.x;
            root.scrollRemainder += angle || (event.pixelDelta.y || event.pixelDelta.x) * 2.4;
            if (Math.abs(root.scrollRemainder) < 120) return;
            root.activate(Math.max(0, Math.min(root.spaces.length - 1, root.current + (root.scrollRemainder > 0 ? -1 : 1))));
            root.scrollRemainder = 0;
        }
    }
}
