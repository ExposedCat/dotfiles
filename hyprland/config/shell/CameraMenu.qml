import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Widgets

Item {
    id: root
    required property var shell
    required property var theme
    property real bottomMargin: 0
    readonly property var cam: shell.camera
    property bool cameraPickerOpen: false
    property bool modelPickerOpen: false

    implicitHeight: mainCol.implicitHeight

    function handleEscape() {
        if (cameraPickerOpen) { cameraPickerOpen = false; return true; }
        if (modelPickerOpen) { modelPickerOpen = false; return true; }
        if (cam.previewExpanded) { cam.previewExpanded = false; return true; }
        return false;
    }

    function bgLabel(key) {
        if (key === "chroma") return "Chroma";
        if (key === "transparent") return "Clear";
        return "Studio";
    }

    Connections {
        target: root.shell
        function onPanelChanged() {
            if (root.shell.panel !== "camera") {
                root.cameraPickerOpen = false;
                root.modelPickerOpen = false;
            }
        }
    }

    component BentoTile: Rectangle {
        id: tile
        property string iconName: ""
        property string label: ""
        property bool active: false
        signal activated()
        readonly property bool hovered: tileMouse.containsMouse || activeFocus

        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredWidth: 1
        Layout.minimumWidth: 0
        radius: active ? 18 : hovered ? 20 : 24
        color: active ? root.theme.primary
            : hovered ? root.theme.surfaceContainerHighest
            : root.theme.surfaceContainerHigh
        Behavior on color { ColorAnimation { duration: 150 } }
        Behavior on radius { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }

        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.checkable: true
        Accessible.checked: active
        Accessible.onPressAction: activated()
        Keys.onReturnPressed: activated()
        Keys.onSpacePressed: activated()

        MouseArea {
            id: tileMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tile.activated()
        }

        ColumnLayout {
            anchors { fill: parent; leftMargin: 16; rightMargin: 16; topMargin: 14; bottomMargin: 14 }
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                ShellIcon {
                    Layout.preferredWidth: 22; Layout.preferredHeight: 22
                    name: tile.iconName
                    tint: tile.active ? root.theme.primaryInk : root.theme.overviewInk
                }
                Item { Layout.fillWidth: true }
                ShellIcon {
                    visible: tile.active
                    Layout.preferredWidth: 16; Layout.preferredHeight: 16
                    name: "check"
                    tint: root.theme.primaryInk
                }
            }

            Item { Layout.fillHeight: true }

            Text {
                Layout.fillWidth: true
                text: tile.label
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: root.theme.fontFamily
                font.pixelSize: 18
                font.weight: tile.active ? Font.Bold : Font.DemiBold
                color: tile.active ? root.theme.primaryInk : root.theme.overviewInk
            }
        }
    }

    component QuickChip: Rectangle {
        id: chip
        property string iconName: ""
        property string label: ""
        property bool active: false
        signal activated()
        readonly property bool hovered: chipMouse.containsMouse || activeFocus

        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.minimumWidth: 0
        implicitHeight: 46
        radius: active ? 18 : hovered ? 20 : 23
        color: active ? root.theme.primary
            : hovered ? root.theme.surfaceContainerHighest
            : root.theme.surfaceContainerHigh
        Behavior on color { ColorAnimation { duration: 140 } }
        Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }

        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: activated()
        Keys.onReturnPressed: activated()
        Keys.onSpacePressed: activated()

        RowLayout {
            anchors.centerIn: parent
            spacing: 8
            ShellIcon {
                Layout.preferredWidth: 19; Layout.preferredHeight: 19
                name: chip.iconName
                tint: chip.active ? root.theme.primaryInk : root.theme.overviewInk
            }
            Text {
                text: chip.label
                textFormat: Text.PlainText
                font.family: root.theme.fontFamily
                font.pixelSize: 17
                font.weight: chip.active ? Font.Bold : Font.DemiBold
                color: chip.active ? root.theme.primaryInk : root.theme.overviewInk
            }
        }

        MouseArea {
            id: chipMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.activated()
        }
    }

    ColumnLayout {
        id: mainCol
        width: root.width
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 12

            // ============ LEFT: HERO CAMERA PREVIEW STAGE ============
            ClippingRectangle {
                id: previewStage
                Layout.fillWidth: true
                Layout.preferredWidth: root.cam.previewExpanded ? 1 : 5
                Layout.minimumWidth: 0
                implicitHeight: root.cam.previewExpanded
                    ? Math.round(Math.max(880, width) * 9 / 16)
                    : 304
                Layout.preferredHeight: implicitHeight
                radius: 26
                color: root.theme.surfaceContainerHigh

                // Live Video Feed
                Image {
                    id: feedImage
                    readonly property bool splitDebug: root.cam.debugOverlay && root.cam.defaultCamera?.name === "waytuber-camera"
                    anchors.fill: parent
                    source: root.cam.previewFrameUrl
                    cache: false
                    asynchronous: false
                    smooth: true
                    fillMode: splitDebug ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                    visible: root.cam.previewActive && root.cam.previewFrameUrl.length > 0
                    transform: Scale {
                        origin.x: feedImage.width / 2
                        xScale: (!feedImage.splitDebug && root.cam.previewMirrored) ? -1 : 1
                    }
                }

                // Idle / Starting State
                Column {
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -14
                    spacing: 14
                    visible: !root.cam.previewActive || root.cam.previewFrameUrl.length === 0

                    Rectangle {
                        id: playPill
                        objectName: "cameraPreviewButton"
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: !root.cam.previewActive
                        height: 52
                        width: playRow.implicitWidth + 36
                        radius: playMouse.containsMouse ? 20 : 26
                        color: !root.cam.defaultCamera ? root.theme.surfaceContainerHighest
                            : playMouse.containsMouse ? root.theme.primary
                            : root.theme.primaryContainer
                        opacity: root.cam.defaultCamera ? 1 : 0.45
                        Behavior on color { ColorAnimation { duration: 140 } }
                        Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }

                        RowLayout {
                            id: playRow
                            anchors.centerIn: parent
                            spacing: 10
                            ShellIcon {
                                Layout.preferredWidth: 20; Layout.preferredHeight: 20
                                name: "play"
                                tint: playMouse.containsMouse ? root.theme.primaryInk : root.theme.primary
                            }
                            Text {
                                text: "Preview"
                                font.family: root.theme.fontFamily
                                font.pixelSize: 19
                                font.weight: Font.Bold
                                color: playMouse.containsMouse ? root.theme.primaryInk : root.theme.primaryContainerInk
                            }
                        }

                        MouseArea {
                            id: playMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !!root.cam.defaultCamera
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                root.cameraPickerOpen = false;
                                root.cam.startPreview(root.cam.defaultCamera);
                            }
                        }
                    }

                    Spinner {
                        anchors.horizontalCenter: parent.horizontalCenter
                        running: root.cam.previewActive && root.cam.previewFrameUrl.length === 0
                        visible: running
                        width: 28; height: 28
                    }
                }

                // Inline Camera Picker Drawer Overlay (zero layout jump)
                Rectangle {
                    visible: root.cameraPickerOpen && root.cam.cameraSources.length > 0
                    anchors {
                        left: parent.left; right: parent.right
                        bottom: bottomOverlay.top
                        leftMargin: 12; rightMargin: 12; bottomMargin: 8
                    }
                    implicitHeight: pickerCol.implicitHeight + 12
                    radius: 22
                    color: Qt.alpha(root.theme.sheetSurface, 0.94)
                    border.width: 1
                    border.color: Qt.alpha(root.theme.overviewInk, 0.08)

                    ColumnLayout {
                        id: pickerCol
                        anchors { fill: parent; margins: 6 }
                        spacing: 4

                        Repeater {
                            model: root.cam.cameraSources
                            Rectangle {
                                id: camRow
                                required property int index
                                required property var modelData
                                objectName: "cameraSource:" + index
                                readonly property bool selected: root.cam.defaultCamera && modelData.id === root.cam.defaultCamera.id
                                readonly property bool hovered: camRowMouse.containsMouse
                                Layout.fillWidth: true
                                implicitHeight: 46
                                radius: 16
                                color: selected ? root.theme.primaryContainer
                                    : hovered ? root.theme.surfaceContainerHighest
                                    : "transparent"
                                Behavior on color { ColorAnimation { duration: 120 } }

                                RowLayout {
                                    anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                                    spacing: 10
                                    ShellIcon {
                                        Layout.preferredWidth: 18; Layout.preferredHeight: 18
                                        name: "video"
                                        tint: camRow.selected ? root.theme.primary : root.theme.overviewSecondary
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: camRow.modelData.description || camRow.modelData.name
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        font.family: root.theme.fontFamily
                                        font.pixelSize: 17
                                        font.weight: camRow.selected ? Font.DemiBold : Font.Normal
                                        color: camRow.selected ? root.theme.primaryContainerInk : root.theme.overviewInk
                                    }
                                    ShellIcon {
                                        visible: camRow.selected
                                        Layout.preferredWidth: 18; Layout.preferredHeight: 18
                                        name: "check"
                                        tint: root.theme.primary
                                    }
                                }

                                MouseArea {
                                    id: camRowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.cam.selectDefaultCamera(camRow.modelData);
                                        root.cameraPickerOpen = false;
                                    }
                                }
                            }
                        }

                        Rectangle {
                            visible: root.cam.waytuberOn && root.cam.physicalCameras.length > 0
                            Layout.fillWidth: true
                            implicitHeight: 1
                            color: Qt.alpha(root.theme.overviewInk, 0.08)
                        }

                        Repeater {
                            model: root.cam.waytuberOn ? root.cam.physicalCameras : []
                            Rectangle {
                                id: trackCamRow
                                required property var modelData
                                readonly property string desc: modelData.description || modelData.name
                                readonly property bool selected: root.cam.trackingCameraDevice === desc
                                    || root.cam.trackingCameraDevice === modelData.name
                                    || (root.cam.trackingCameraDevice.length === 0 && root.cam.physicalCameras.length === 1)
                                readonly property bool hovered: trackCamMouse.containsMouse
                                Layout.fillWidth: true
                                implicitHeight: 42
                                radius: 14
                                color: selected ? root.theme.primaryContainer
                                    : hovered ? root.theme.surfaceContainerHighest
                                    : "transparent"
                                RowLayout {
                                    anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                                    spacing: 10
                                    ShellIcon {
                                        Layout.preferredWidth: 16; Layout.preferredHeight: 16
                                        name: "eye"
                                        tint: trackCamRow.selected ? root.theme.primary : root.theme.overviewSecondary
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: trackCamRow.desc
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        font.family: root.theme.fontFamily
                                        font.pixelSize: 15
                                        font.weight: trackCamRow.selected ? Font.DemiBold : Font.Normal
                                        color: trackCamRow.selected ? root.theme.primaryContainerInk : root.theme.overviewInk
                                    }
                                    ShellIcon {
                                        visible: trackCamRow.selected
                                        Layout.preferredWidth: 16; Layout.preferredHeight: 16
                                        name: "check"
                                        tint: root.theme.primary
                                    }
                                }
                                MouseArea {
                                    id: trackCamMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.cam.selectTrackingCamera(trackCamRow.modelData);
                                        root.cameraPickerOpen = false;
                                    }
                                }
                            }
                        }
                    }
                }

                // Bottom Floating Control Strip inside Preview Stage
                RowLayout {
                    id: bottomOverlay
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 12 }
                    spacing: 8

                    // Default Camera Selector Pill
                    Rectangle {
                        id: camSelectorPill
                        objectName: "cameraDefaultButton"
                        readonly property real reserveRight: actionPill.visible ? actionPill.implicitWidth + 8 : 0
                        readonly property real maxPillWidth: Math.max(120, parent.width - reserveRight)
                        readonly property real naturalWidth: 14 + 18 + 8 + camSelText.implicitWidth + (camSelChevron.visible ? 8 + 16 : 0) + 14
                        Layout.preferredWidth: Math.min(maxPillWidth, naturalWidth)
                        Layout.maximumWidth: maxPillWidth
                        implicitHeight: 42
                        radius: 21
                        color: root.cameraPickerOpen ? root.theme.primaryContainer
                            : camSelMouse.containsMouse && camSelMouse.enabled ? Qt.alpha(root.theme.surfaceContainerHighest, 0.92)
                            : Qt.alpha(root.theme.sheetSurface, 0.84)
                        Behavior on color { ColorAnimation { duration: 130 } }

                        RowLayout {
                            id: camSelRow
                            anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                            spacing: 8
                            ShellIcon {
                                Layout.preferredWidth: 18; Layout.preferredHeight: 18
                                name: root.cam.defaultCamera ? "video" : "video-off"
                                tint: root.cam.defaultCamera ? root.theme.primary : root.theme.overviewSecondary
                            }
                            Text {
                                id: camSelText
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: root.cam.defaultCameraLabel
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: root.theme.fontFamily
                                font.pixelSize: 16
                                font.weight: Font.DemiBold
                                color: root.cameraPickerOpen ? root.theme.primaryContainerInk : root.theme.overviewInk
                            }
                            ShellIcon {
                                id: camSelChevron
                                visible: root.cam.cameraSources.length > 0
                                Layout.preferredWidth: 16; Layout.preferredHeight: 16
                                name: root.cameraPickerOpen ? "chevron-down" : "chevron-up"
                                tint: root.cameraPickerOpen ? root.theme.primary : root.theme.overviewSecondary
                            }
                        }

                        MouseArea {
                            id: camSelMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: root.cam.cameraSources.length > 0
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                root.modelPickerOpen = false;
                                root.cameraPickerOpen = !root.cameraPickerOpen;
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Floating Preview Actions Pill
                    Rectangle {
                        id: actionPill
                        visible: root.cam.previewActive || !!root.cam.defaultCamera
                        implicitHeight: 42
                        implicitWidth: actionRow.implicitWidth + 8
                        radius: 21
                        color: Qt.alpha(root.theme.sheetSurface, 0.84)

                        RowLayout {
                            id: actionRow
                            anchors.centerIn: parent
                            spacing: 4

                            ShellButton {
                                visible: root.cam.previewActive && root.cam.waytuberOn
                                theme: root.theme
                                Layout.preferredWidth: 34; Layout.preferredHeight: 34
                                radius: 17
                                color: root.cam.debugOverlay ? root.theme.primaryContainer : "transparent"
                                icon: "grid-2x2"
                                iconSize: 17
                                iconTint: root.cam.debugOverlay ? root.theme.primary : root.theme.overviewInk
                                hint: root.cam.debugOverlay ? "Hide tracking points" : "Show tracking points"
                                onClicked: root.cam.toggleDebugOverlay()
                            }

                            ShellButton {
                                visible: root.cam.previewActive
                                theme: root.theme
                                Layout.preferredWidth: 34; Layout.preferredHeight: 34
                                radius: 17
                                color: root.cam.previewMirrored ? root.theme.primaryContainer : "transparent"
                                icon: "flip-horizontal-2"
                                iconSize: 17
                                iconTint: root.cam.previewMirrored ? root.theme.primary : root.theme.overviewInk
                                hint: root.cam.previewMirrored ? "Unmirror preview" : "Mirror preview"
                                onClicked: root.cam.togglePreviewMirrored()
                            }

                            ShellButton {
                                objectName: "camera-preview-expand"
                                visible: !!root.cam.defaultCamera
                                theme: root.theme
                                Layout.preferredWidth: 34; Layout.preferredHeight: 34
                                radius: 17
                                color: "transparent"
                                icon: root.cam.previewExpanded ? "minimize-2" : "maximize-2"
                                iconSize: 17
                                iconTint: root.theme.overviewInk
                                hint: root.cam.previewExpanded ? "Shrink preview" : "Expand preview"
                                onClicked: {
                                    root.cameraPickerOpen = false;
                                    root.cam.togglePreviewExpanded();
                                }
                            }

                            ShellButton {
                                objectName: "camera-preview-stop"
                                visible: root.cam.previewActive
                                theme: root.theme
                                Layout.preferredWidth: 34; Layout.preferredHeight: 34
                                radius: 17
                                color: root.theme.errorContainer
                                icon: "x"
                                iconSize: 17
                                iconTint: root.theme.errorContainerInk
                                hint: "Stop preview"
                                onClicked: root.cam.stopPreview()
                            }
                        }
                    }
                }
            }

            // ============ RIGHT: WAYTUBER BENTO COLUMN ============
            ColumnLayout {
                visible: root.cam.waytuberActive && !root.cam.previewExpanded
                Layout.preferredWidth: 280
                Layout.minimumWidth: 260
                Layout.maximumWidth: 290
                Layout.preferredHeight: previewStage.implicitHeight
                spacing: 10

                // Waytuber Power Pill
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 56
                    radius: 24
                    color: root.cam.waytuberEnabled ? root.theme.primaryContainer : root.theme.surfaceContainerHigh
                    Behavior on color { ColorAnimation { duration: 150 } }

                    RowLayout {
                        anchors { fill: parent; leftMargin: 16; rightMargin: 14 }
                        spacing: 10

                        ShellIcon {
                            Layout.preferredWidth: 20; Layout.preferredHeight: 20
                            name: root.cam.waytuberEnabled ? "video" : "video-off"
                            tint: root.cam.waytuberEnabled ? root.theme.primary : root.theme.overviewSecondary
                        }

                        Text {
                            Layout.fillWidth: true
                            text: "Waytuber"
                            font.family: root.theme.fontFamily
                            font.pixelSize: 19
                            font.weight: Font.DemiBold
                            color: root.cam.waytuberEnabled ? root.theme.primaryContainerInk : root.theme.overviewInk
                        }

                        Switch {
                            id: cameraSwitch
                            objectName: "camera-power"
                            implicitWidth: 50; implicitHeight: 28; padding: 0
                            hoverEnabled: true
                            checked: root.cam.waytuberEnabled
                            Accessible.name: "Waytuber virtual camera"
                            onToggled: {
                                if (checked !== root.cam.waytuberEnabled) root.cam.setCameraEnabled(checked);
                            }
                            indicator: Rectangle {
                                implicitWidth: 50; implicitHeight: 28; radius: 14
                                color: cameraSwitch.checked ? root.theme.primary : root.theme.surfaceContainerHighest
                                y: Math.round((cameraSwitch.height - height) / 2)
                                Behavior on color { ColorAnimation { duration: 150 } }
                                Rectangle {
                                    x: cameraSwitch.checked ? 25 : 4; y: 4; width: 20; height: 20; radius: 10
                                    color: cameraSwitch.checked ? root.theme.primaryInk : root.theme.secondary
                                    Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutBack; easing.overshoot: 1.1 } }
                                    ShellIcon {
                                        anchors.centerIn: parent
                                        visible: cameraSwitch.checked
                                        width: 12; height: 12
                                        name: "check"
                                        tint: root.theme.primary
                                    }
                                }
                            }
                            contentItem: Item {}
                        }
                    }
                }

                // 2x2 Spacious Bento Tiles
                GridLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    columns: 2
                    columnSpacing: 10
                    rowSpacing: 10

                    BentoTile {
                        iconName: root.cam.faceCamEnabled ? "eye" : "eye-off"
                        label: "Face"
                        active: root.cam.faceCamEnabled
                        onActivated: root.cam.toggleFaceCam()
                    }

                    BentoTile {
                        iconName: root.cam.micEnabled ? "mic" : "mic-off"
                        label: "Mic"
                        active: root.cam.micEnabled
                        onActivated: root.cam.toggleMic()
                    }

                    BentoTile {
                        objectName: "camera-calibrate-tile"
                        iconName: "gauge"
                        label: "Calibrate"
                        active: root.cam.calibrated
                        onActivated: root.cam.openCalibration()
                    }

                    BentoTile {
                        iconName: "sun"
                        label: root.bgLabel(root.cam.backgroundKey)
                        active: root.cam.backgroundKey !== "studio"
                        onActivated: root.cam.cycleBackground()
                    }
                }

                // Model + Load Footer Row
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Rectangle {
                        id: modelPill
                        readonly property bool selectable: root.cam.models.length > 1
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        implicitHeight: 50
                        radius: (selectable && modelMouse.containsMouse) || root.modelPickerOpen ? 18 : 24
                        color: root.modelPickerOpen ? root.theme.primaryContainer
                            : selectable && modelMouse.containsMouse ? root.theme.surfaceContainerHighest
                            : root.theme.surfaceContainerHigh
                        Behavior on color { ColorAnimation { duration: 130 } }
                        Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }

                        RowLayout {
                            anchors { fill: parent; leftMargin: 16; rightMargin: 14 }
                            spacing: 8
                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: root.cam.activeModelName || "Model"
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: root.theme.fontFamily
                                font.pixelSize: 17
                                font.weight: Font.DemiBold
                                color: root.modelPickerOpen ? root.theme.primaryContainerInk : root.theme.overviewInk
                            }
                            ShellIcon {
                                visible: modelPill.selectable
                                Layout.preferredWidth: 16; Layout.preferredHeight: 16
                                name: root.modelPickerOpen ? "chevron-up" : "chevron-down"
                                tint: root.modelPickerOpen ? root.theme.primary : root.theme.overviewSecondary
                            }
                        }

                        MouseArea {
                            id: modelMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: modelPill.selectable
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.modelPickerOpen = !root.modelPickerOpen
                        }
                    }

                    Rectangle {
                        id: loadModelBtn
                        implicitWidth: loadRow.implicitWidth + 28
                        implicitHeight: 50
                        radius: loadMouse.containsMouse ? 18 : 24
                        color: loadMouse.containsMouse ? root.theme.surfaceContainerHighest : root.theme.surfaceContainerHigh
                        Behavior on color { ColorAnimation { duration: 130 } }
                        Behavior on radius { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }

                        RowLayout {
                            id: loadRow
                            anchors.centerIn: parent
                            spacing: 8
                            ShellIcon {
                                Layout.preferredWidth: 18; Layout.preferredHeight: 18
                                name: "folder"
                                tint: root.theme.overviewInk
                            }
                            Text {
                                text: "Load"
                                font.family: root.theme.fontFamily
                                font.pixelSize: 17
                                font.weight: Font.DemiBold
                                color: root.theme.overviewInk
                            }
                        }

                        MouseArea {
                            id: loadMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.cam.pickModel()
                        }
                    }
                }
            }
        }

        // Optional Model Picker Strip (only opens when >1 model & clicked)
        RowLayout {
            visible: root.modelPickerOpen && root.cam.models.length > 1 && !root.cam.previewExpanded
            Layout.fillWidth: true
            spacing: 8

            Repeater {
                model: root.cam.models
                QuickChip {
                    required property var modelData
                    iconName: "video"
                    label: modelData.name
                    active: modelData.id === root.cam.activeModelId
                    onActivated: {
                        root.cam.loadModel(modelData);
                        root.modelPickerOpen = false;
                    }
                }
            }
        }

        // Expanded Mode Quick Strip (below large 16:9 preview)
        RowLayout {
            visible: root.cam.previewExpanded && root.cam.waytuberActive
            Layout.fillWidth: true
            spacing: 10

            QuickChip {
                iconName: root.cam.faceCamEnabled ? "eye" : "eye-off"
                label: "Face"
                active: root.cam.faceCamEnabled
                onActivated: root.cam.toggleFaceCam()
            }

            QuickChip {
                iconName: "grid-2x2"
                label: "Debug"
                active: root.cam.debugOverlay
                onActivated: root.cam.toggleDebugOverlay()
            }

            QuickChip {
                iconName: "gauge"
                label: "Calibrate"
                active: root.cam.calibrated
                onActivated: root.cam.openCalibration()
            }

            QuickChip {
                iconName: root.cam.micEnabled ? "mic" : "mic-off"
                label: "Mic"
                active: root.cam.micEnabled
                onActivated: root.cam.toggleMic()
            }

            QuickChip {
                iconName: "sun"
                label: root.bgLabel(root.cam.backgroundKey)
                active: root.cam.backgroundKey !== "studio"
                onActivated: root.cam.cycleBackground()
            }
        }
    }
}
