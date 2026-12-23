import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    required property var shell
    required property var theme
    readonly property var authentication: shell.authentication
    readonly property var flow: authentication.flow
    readonly property real desiredWidth: 480
    readonly property real desiredHeight: content.implicitHeight + 40
    function activate() { password.clear(); Qt.callLater(focusSearch); }
    function focusSearch() { if (shell.panel === "authentication" && password.enabled) password.forceActiveFocus(); }
    function submit() {
        const response = password.text;
        password.clear();
        authentication.submit(response);
    }
    Connections {
        target: root.authentication
        function onCleared() { password.clear(); }
        function onFocusRequested() { Qt.callLater(root.focusSearch); }
    }
    ColumnLayout {
        id: content
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
        spacing: 16
        RowLayout {
            Layout.fillWidth: true; spacing: 10
            ShellIcon { name: "shield-check"; Layout.preferredWidth: 26; Layout.preferredHeight: 26; Layout.alignment: Qt.AlignTop }
            Text {
                objectName: "authenticationDescription"
                Layout.fillWidth: true; font: root.theme.textFont; text: root.authentication.message
                textFormat: Text.PlainText; wrapMode: Text.Wrap; color: root.theme.text
            }
        }
        PillComboBox {
            id: identity
            theme: root.theme; Layout.fillWidth: true
            visible: !root.authentication.testing && root.flow && root.flow.identities.length > 1
            model: root.flow ? root.flow.identities : []
            currentIndex: root.flow ? root.flow.identities.indexOf(root.flow.selectedIdentity) : -1
            optionLabel: value => value ? String(value.name || value.userName || value.uid || value) : ""
            displayText: optionLabel(currentValue)
            onActivated: { if (root.flow) root.flow.selectedIdentity = currentValue; password.clear(); Qt.callLater(root.focusSearch); }
        }
        Text { font: root.theme.textFont; text: root.authentication.inputPrompt; color: root.theme.secondary; textFormat: Text.PlainText }
        TextField {
            id: password; objectName: "authenticationPassword"
            font: root.theme.textFont; Layout.fillWidth: true; implicitHeight: 46
            enabled: root.authentication.active && (root.authentication.testing || !!(root.flow && root.flow.isResponseRequired))
            echoMode: root.flow && root.flow.responseVisible ? TextInput.Normal : TextInput.Password
            inputMethodHints: echoMode === TextInput.Password ? Qt.ImhHiddenText | Qt.ImhNoPredictiveText | Qt.ImhSensitiveData : Qt.ImhNone
            passwordCharacter: "•"; color: root.theme.text; leftPadding: 14; rightPadding: 14
            selectByMouse: true; hoverEnabled: true
            background: Rectangle {
                radius: 14; color: root.theme.surfaceContainerHighest
                border.width: password.activeFocus ? 2 : 0; border.color: root.theme.primary
            }
            onAccepted: root.submit()
        }
        Text {
            font: root.theme.textFont; Layout.fillWidth: true; visible: text.length > 0
            text: root.authentication.testing ? (root.shell.fixtureData.authError || "") : root.flow ? (root.flow.supplementaryMessage || (root.flow.failed ? "Authentication failed. Try again." : "")) : ""
            textFormat: Text.PlainText; wrapMode: Text.Wrap
            color: root.flow && (root.flow.supplementaryIsError || root.flow.failed) ? root.theme.red : root.theme.secondary
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            ShellButton {
                id: cancel; theme: root.theme; text: "Cancel"
                onClicked: root.authentication.cancel()
            }
            ShellButton {
                id: confirm; theme: root.theme; text: "Authenticate"; selected: true; enabled: password.enabled
                onClicked: root.submit()
            }
        }
    }
    Component.onDestruction: password.clear()
}
