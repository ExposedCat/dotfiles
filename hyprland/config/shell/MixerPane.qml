import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

Flickable {
    id: root
    required property var shell
    required property var theme
    property var focusedSlider: null
    property string devicePicker: ""
    readonly property var audio: shell.audio
    readonly property var outputDevices: audio.outputs.map(n => n.description || n.name)
    readonly property var inputDevices: audio.inputs.map(n => n.description || n.name)
    readonly property int selectedOutput: audio.outputs.indexOf(audio.sink)
    readonly property int selectedInput: audio.inputs.indexOf(audio.source)
    readonly property bool micAvailable: shell.fixture || !!(audio.source && audio.source.ready && audio.source.audio)
    readonly property var pickerDevices: devicePicker === "audioOutput" ? outputDevices : devicePicker === "audioInput" ? inputDevices : []
    readonly property int pickerSelected: devicePicker === "audioOutput" ? selectedOutput : devicePicker === "audioInput" ? selectedInput : -1
    readonly property bool pickerIsInput: devicePicker === "audioInput"

    implicitHeight: channels.implicitHeight
    contentWidth: width
    contentHeight: channels.implicitHeight
    flickableDirection: Flickable.VerticalFlick
    interactive: contentHeight + bottomMargin > height
    boundsBehavior: Flickable.StopAtBounds
    clip: true
    PillWheel { flickable: root }

    function follow(slider) { focusedSlider = slider; }

    function toggleDevicePicker(name) { devicePicker = devicePicker === name ? "" : name; }

    function closeDevicePicker() {
        if (!devicePicker) return false;
        devicePicker = "";
        return true;
    }

    function matchInstalledIcon(candidate) {
        const clean = (candidate || "").replace(/\.desktop$/i, "").replace(/\.exe$/i, "").trim();
        if (!clean) return "";
        const entry = DesktopEntries.byId(clean);
        if (entry?.icon) return entry.icon;
        if (Quickshell.iconPath(clean, true)) return clean;
        const lower = clean.toLowerCase();
        if (lower !== clean && Quickshell.iconPath(lower, true)) return lower;
        const needle = lower.replace(/[^a-z0-9]/g, "");
        if (!needle) return "";
        const apps = shell.applications?.apps || [];
        for (const app of apps) {
            if (!app.icon) continue;
            const idKey = (app.id || "").toLowerCase().replace(/\.desktop$/, "").replace(/[^a-z0-9]/g, "");
            const nameKey = (app.name || "").toLowerCase().replace(/[^a-z0-9]/g, "");
            if (idKey === needle || nameKey === needle || (needle.length >= 4 && (nameKey.includes(needle) || needle.includes(nameKey))))
                return app.icon;
        }
        return "";
    }

    function resolveAppIcon(metadata, fallbackLabel) {
        const direct = metadata["application.icon_name"] || metadata["application.icon-name"] || "";
        if (direct && Quickshell.iconPath(direct, true)) return direct;
        const binary = (metadata["application.process.binary"] || "").replace(/\.exe$/i, "");
        const genericBin = /^(wine(64)?-preloader|wineserver|python3?|node|electron|java|bash|sh)$/i.test(binary);
        const candidates = [
            metadata["application.id"],
            metadata["application.name"],
            fallbackLabel,
            metadata["pipewire.access.portal.app_id"],
            genericBin ? "" : binary
        ];
        for (const candidate of candidates) {
            const icon = matchInstalledIcon(candidate);
            if (icon) return icon;
        }
        return direct || metadata["pipewire.access.portal.app_id"] || "";
    }

    Connections {
        target: root.shell
        function onPanelChanged() { if (root.shell.panel !== "mixer") root.closeDevicePicker(); }
        function onPillHiddenChanged() { if (root.shell.pillHidden) root.closeDevicePicker(); }
    }

    onDevicePickerChanged: {
        if (devicePicker && pickerDevices.length > 0) {
            Qt.callLater(() => {
                pickerList.currentIndex = Math.max(0, root.pickerSelected);
                pickerList.positionViewAtIndex(pickerList.currentIndex, ListView.Contain);
                pickerList.forceActiveFocus();
            });
        }
    }

    ColumnLayout {
        id: channels
        width: root.width
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            MixerMasterCard {
                theme: root.theme
                controlId: "Output"
                selectorName: "audioOutput"
                title: "Output"
                hint: "Output volume"
                icon: root.audio.muted ? "volume-x" : "volume-2"
                muted: root.audio.muted
                backendValue: root.audio.volume
                available: root.audio.available
                deviceName: root.selectedOutput >= 0 ? root.outputDevices[root.selectedOutput] : "No output"
                hasDevices: root.outputDevices.length > 0
                expanded: root.devicePicker === selectorName
                cardColor: root.theme.tertiaryContainer
                accentColor: root.theme.primary
                accentInk: root.theme.primaryInk
                onToggleRequested: root.audio.toggleMute()
                onDevicePickerRequested: root.toggleDevicePicker(selectorName)
                onMoved: value => root.audio.setVolume(value, false)
                onFocused: slider => root.follow(slider)
            }

            MixerMasterCard {
                theme: root.theme
                controlId: "Input"
                selectorName: "audioInput"
                title: "Microphone"
                hint: "Microphone volume"
                icon: root.audio.micMuted ? "mic-off" : "mic"
                muted: root.audio.micMuted
                backendValue: root.audio.micVolume
                available: root.micAvailable
                deviceName: root.selectedInput >= 0 ? root.inputDevices[root.selectedInput] : "No input"
                hasDevices: root.inputDevices.length > 0
                expanded: root.devicePicker === selectorName
                cardColor: root.theme.secondaryContainer
                accentColor: root.theme.secondaryRole
                accentInk: root.theme.secondaryInk
                onToggleRequested: root.audio.toggleMicMute()
                onDevicePickerRequested: root.toggleDevicePicker(selectorName)
                onMoved: value => root.audio.setVolume(value, true)
                onFocused: slider => root.follow(slider)
            }
        }

        // Expandable Segmented Device Picker
        ColumnLayout {
            Layout.fillWidth: true
            visible: root.devicePicker.length > 0 && root.pickerDevices.length > 0
            spacing: 4

            ListView {
                id: pickerList
                objectName: root.devicePicker
                Layout.fillWidth: true
                readonly property int shownRows: Math.min(4, root.pickerDevices.length)
                implicitHeight: shownRows * 52 + Math.max(0, shownRows - 1) * 4
                spacing: 4
                clip: true
                model: root.devicePicker ? root.pickerDevices : []
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height
                keyNavigationEnabled: true
                PillWheel { flickable: pickerList }
                ScrollBar.vertical: ScrollBar {}
                Keys.onReturnPressed: { root.audio.selectDevice(currentIndex, root.pickerIsInput); root.closeDevicePicker(); }
                Keys.onEnterPressed: { root.audio.selectDevice(currentIndex, root.pickerIsInput); root.closeDevicePicker(); }
                Keys.onSpacePressed: { root.audio.selectDevice(currentIndex, root.pickerIsInput); root.closeDevicePicker(); }

                delegate: Rectangle {
                    id: devRow
                    required property string modelData
                    required property int index
                    objectName: root.devicePicker + ":" + index
                    readonly property bool isCurrent: index === root.pickerSelected
                    readonly property bool hovered: devMouse.containsMouse || (pickerList.activeFocus && ListView.isCurrentItem)
                    width: pickerList.width
                    height: 52
                    topLeftRadius: isCurrent || hovered ? 16 : index === 0 ? 22 : 6
                    topRightRadius: topLeftRadius
                    bottomLeftRadius: isCurrent || hovered ? 16 : index === pickerList.count - 1 ? 22 : 6
                    bottomRightRadius: bottomLeftRadius
                    color: isCurrent ? root.theme.primaryContainer
                        : hovered ? root.theme.surfaceContainerHighest
                        : root.theme.surfaceContainerHigh
                    Behavior on color { ColorAnimation { duration: 130 } }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
                        spacing: 10
                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: devRow.modelData
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            font: root.theme.textFont
                            color: devRow.isCurrent ? root.theme.primaryContainerInk : root.theme.overviewInk
                        }
                        ShellIcon {
                            visible: devRow.isCurrent
                            name: "check"
                            tint: root.theme.primary
                            Layout.preferredWidth: 20; Layout.preferredHeight: 20
                        }
                    }

                    MouseArea {
                        id: devMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.audio.selectDevice(devRow.index, root.pickerIsInput);
                            root.closeDevicePicker();
                        }
                    }
                }
            }
        }

        // Per-App Streams Section
        ColumnLayout {
            Layout.fillWidth: true
            visible: appRepeater.count > 0
            spacing: 4

            Repeater {
                    id: appRepeater
                    model: ScriptModel { values: Object.keys(root.audio.playback.apps) }
                    onItemRemoved: (index, item) => {
                        if (root.focusedSlider === item.slider) root.focusedSlider = null;
                    }
                    MixerFader {
                        required property int index
                        required property string modelData
                        readonly property var streams: root.audio.playback.apps[modelData] || []
                        readonly property var metadata: streams[0]?.properties || ({})
                        readonly property string desktopId: (metadata["application.id"] || metadata["application.process.binary"] || "").replace(/\.desktop$/, "")
                        readonly property var desktopEntry: desktopId ? DesktopEntries.byId(desktopId) : null
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        shell: root.shell
                        theme: root.theme
                        controlId: modelData
                        label: desktopEntry?.name || metadata["application.name"] || metadata["node.name"]
                            || metadata["media.name"] || "Application"
                        hint: label + " volume"
                        appIcon: root.resolveAppIcon(metadata, label)
                        fallbackAppIcon: desktopEntry?.icon || metadata["pipewire.access.portal.app_id"] || ""
                        icon: muted ? "volume-x" : "volume-2"
                        available: streams.length > 0
                        muted: available && streams.every(stream => stream.muted)
                        backendValue: available ? Math.max(...streams.map(stream => stream.volume)) : 0
                        isFirst: index === 0
                        isLast: index === appRepeater.count - 1
                        onToggleRequested: root.audio.playback.setMuted(modelData, !muted)
                    onFocused: slider => root.follow(slider)
                    onMoved: value => root.audio.playback.setVolume(modelData, value)
                }
            }
        }
    }
}
