import QtQuick
import QtQuick.Layouts
import Quickshell

Item {
    id: root
    required property var shell
    required property var theme
    readonly property var request: shell.dialogs.data
    readonly property bool unresponsive: request.unresponsiveApp.length > 0
    // Entries load in the background, so the lookup follows their list.
    readonly property var application: unresponsive && DesktopEntries.applications.values.length > 0 ? DesktopEntries.heuristicLookup(request.unresponsiveApp) : null
    readonly property real desiredWidth: 440
    readonly property real desiredHeight: content.implicitHeight + 40
    enabled: shell.dialogs.pending
    // The question arrives unexpectedly, so no button may catch a stray Return.
    function activate() { focusSearch(); }
    function focusSearch() { forceActiveFocus(); }
    ColumnLayout {
        id: content
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
        spacing: 18
        RowLayout {
            Layout.fillWidth: true; spacing: 14
            SystemImage {
                id: applicationIcon
                iconSource: root.application ? root.application.icon : ""
                sourceSize: Qt.size(96, 96)
                Layout.preferredWidth: 48; Layout.preferredHeight: 48; Layout.alignment: Qt.AlignTop
            }
            ShellIcon { visible: !applicationIcon.visible; name: root.unresponsive ? "loader-circle" : "shield-check"; Layout.preferredWidth: 26; Layout.preferredHeight: 26; Layout.alignment: Qt.AlignTop }
            ColumnLayout {
                Layout.fillWidth: true; spacing: 4
                Text {
                    objectName: "dialogHeading"
                    Layout.fillWidth: true
                    text: root.unresponsive ? (root.application ? root.application.name : root.request.unresponsiveApp) + " is not responding" : root.request.title
                    textFormat: Text.PlainText; wrapMode: Text.Wrap; color: root.theme.text
                    font.family: root.theme.fontFamily; font.pixelSize: root.theme.bodySize; font.weight: Font.DemiBold
                }
                Text {
                    objectName: "dialogBody"
                    Layout.fillWidth: true
                    text: root.request.body; textFormat: Text.PlainText; color: root.theme.secondary; font: root.theme.textFont
                    wrapMode: Text.Wrap; elide: Text.ElideRight; maximumLineCount: root.unresponsive ? 2 : 12
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true; spacing: 8
            Item { Layout.fillWidth: true }
            Repeater {
                id: buttons
                model: root.request.buttons
                PortalButton {
                    required property string modelData
                    required property int index
                    theme: root.theme; text: modelData; primary: index === buttons.count - 1
                    onClicked: root.shell.dialogs.answer(modelData)
                }
            }
        }
    }
}
