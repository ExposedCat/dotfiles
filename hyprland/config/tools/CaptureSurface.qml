import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "CaptureGeometry.js" as Geometry

PanelWindow {
    id: window
    objectName: "captureSurface:" + display.name
    PillTheme { id: theme }
    readonly property var palette: theme
    required property var controller
    required property var display
    readonly property bool targeted: display.width > 0 && display.height > 0
    readonly property bool snapshotFailed: targeted && (snapshot.status === Image.Error
        || (!!display.cursor && cursorSnapshot.status === Image.Error))
    readonly property bool snapshotReady: targeted && snapshot.status === Image.Ready
        && (!display.cursor || cursorSnapshot.status === Image.Ready)
        && !!screen && screen.x === display.x && screen.y === display.y
        && Math.abs(width - display.width) < 1 && Math.abs(height - display.height) < 1
    readonly property bool showing: targeted && controller.active && !controller.recording && controller.snapshotsReady
    readonly property bool keyboardActive: showing && !!scene.Window.window?.active
    // Keep a transparent, input-free surface at its final size while idle.
    // Resizing a 1px buffer on open can briefly stretch it across the monitor
    // before the compositor receives the new full-size frame.
    anchors { top: true; bottom: true; left: true; right: true }
    mask: Region { width: window.showing ? window.width : 0; height: window.showing ? window.height : 0 }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    visible: controller.persistent || (targeted && (controller.opening || controller.active))
    WlrLayershell.namespace: "dotfiles-capture"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: showing && current ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    readonly property string tool: controller.tool
    readonly property var strokes: controller.strokes
    readonly property color ink: controller.ink
    readonly property bool current: controller.current === display.name
    readonly property bool selected: controller.selected
    readonly property bool video: controller.data.mode === "record"
    readonly property bool sharing: controller.sharing
    readonly property bool busy: controller.closePending || controller.recordPending || controller.exporting
    readonly property var captureBox: Geometry.captureBox(display)
    readonly property real captureToLocalX: captureBox.width > 0 ? display.width / captureBox.width : 1
    readonly property real captureToLocalY: captureBox.height > 0 ? display.height / captureBox.height : 1
    readonly property var projectedSelection: Geometry.projectRect(controller.selection, display)
    readonly property var localSelection: Geometry.local(controller.selection, display)
    readonly property bool intersects: localSelection.width > 0 && localSelection.height > 0
    readonly property color scrimColor: Qt.alpha("#141215", 0.62)
    readonly property color modeAccent: video ? theme.errorRole : theme.primary

    Connections {
        target: controller
        function onOpeningChanged() {
            if (!controller.opening) return;
            textInput.visible = false;
            textInput.focus = false;
            textInput.text = "";
            pointer.dragMode = "";
            pointer.startSelection = null;
            scene.focus = Qt.binding(() => window.current);
        }
    }
    function repaint() { selectionContent.repaint(); }
    function undo() { controller.undo(); }
    function insideSelection(x, y) {
        const rect = projectedSelection;
        return selected && x >= rect.x && x < rect.x + rect.width && y >= rect.y && y < rect.y + rect.height;
    }
    readonly property int edgeTolerance: 10
    function edgeAt(x, y) { return selected ? Geometry.edgeAt(projectedSelection, x, y, edgeTolerance) : ""; }
    function finish() {
        if (!selected || controller.exporting || controller.closePending || controller.recordPending || controller.dragging) return;
        if (textInput.visible) { textInput.commit(); return; }
        if (sharing) controller.shareRegion();
        else if (video) controller.beginRecording();
        else if (controller.canFastExport) controller.exportRegion();
        else controller.exportImage(selectionContent, Geometry.exportScale(controller.selection, controller.data.outputs));
    }
    function command(event) {
        if (textInput.visible) return [Qt.Key_Escape, Qt.Key_Return, Qt.Key_Enter].includes(event.key);
        return true;
    }

    component ActionButton: Rectangle {
        id: button
        property string caption: ""
        property string icon: ""
        property int iconSize: 19
        property string label: ""
        property string unit: ""
        property bool chosen: false
        property bool checkable: false
        property string tone: "default"
        readonly property bool hovered: buttonHover.hovered
        readonly property bool hasText: label.length > 0 || unit.length > 0
        readonly property color restingFill: tone === "record" ? theme.errorRole
            : tone === "primary" ? theme.primary
            : chosen ? theme.primary
            : theme.surfaceContainerHigh
        readonly property color hoverFill: tone === "record" ? Qt.lighter(theme.errorRole, 1.07)
            : tone === "primary" ? Qt.lighter(theme.primary, 1.05)
            : chosen ? Qt.lighter(theme.primary, 1.05)
            : theme.surfaceContainerHighest
        readonly property color inkColor: tone === "record" ? theme.errorInk
            : tone === "primary" || chosen ? theme.primaryInk
            : theme.overviewInk
        signal clicked()

        implicitHeight: 40
        implicitWidth: 40
        radius: chosen ? 13 : hovered ? 15 : Math.min(width, height) / 2
        color: hovered ? hoverFill : restingFill
        opacity: enabled ? 1 : 0.45
        scale: buttonMouse.pressed ? 0.93 : 1
        Behavior on color { ColorAnimation { duration: 150 } }
        Behavior on radius { NumberAnimation { duration: 220; easing.type: Easing.OutBack; easing.overshoot: 1.15 } }
        Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

        Accessible.role: checkable ? Accessible.CheckBox : Accessible.Button
        Accessible.name: caption
        Accessible.checkable: checkable
        Accessible.checked: checkable && chosen
        Accessible.onPressAction: clicked()

        Row {
            anchors.centerIn: parent
            spacing: button.icon && button.hasText ? 6 : 0
            ToolIcon {
                visible: button.icon.length > 0
                anchors.verticalCenter: parent.verticalCenter
                width: button.iconSize; height: width
                name: button.icon
                tint: button.inkColor
            }
            Row {
                visible: button.hasText
                anchors.verticalCenter: parent.verticalCenter
                spacing: button.unit.length > 0 ? 3 : 0
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: button.label
                    textFormat: Text.PlainText
                    color: button.inkColor
                    font.family: theme.fontFamily
                    font.pixelSize: 14
                    font.weight: button.tone === "record" || button.tone === "primary" ? Font.Bold : Font.DemiBold
                    font.features: theme.textFont.features
                }
                Text {
                    id: unitText
                    visible: button.unit.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: 1
                    text: button.unit
                    textFormat: Text.PlainText
                    color: Qt.alpha(button.inkColor, 0.72)
                    font.family: theme.fontFamily
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }
            }
        }
        HoverHandler { id: buttonHover }
        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: button.clicked()
        }
    }

    CaptureFlash {
        controller: window.controller
        screen: window.screen
    }

    Item {
        id: scene
        visible: window.showing
        objectName: "captureScene:" + display.name
        anchors.fill: parent
        focus: window.current
        Keys.onShortcutOverride: event => { if (window.command(event)) event.accepted = true; }
        Keys.onPressed: event => {
            controller.keyPressed(event.key, event.modifiers, event.isAutoRepeat, event.nativeScanCode);
            if (window.busy) {
                event.accepted = true;
                if (event.key === Qt.Key_Escape && !event.isAutoRepeat) controller.cancelSelection();
            } else if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                if (!event.isAutoRepeat) {
                    if (textInput.visible) { textInput.visible = false; scene.forceActiveFocus(); }
                    else controller.cancelSelection();
                }
            } else if (textInput.visible && [Qt.Key_Return, Qt.Key_Enter].includes(event.key)) {
                event.accepted = true;
                if (!event.isAutoRepeat) textInput.commit();
            } else if (!window.sharing && !textInput.visible && [Qt.Key_Backspace, Qt.Key_Delete].includes(event.key)) {
                event.accepted = true;
                if (!event.isAutoRepeat) window.undo();
            } else if (window.command(event)) {
                event.accepted = true;
                if (!event.isAutoRepeat) window.finish();
            } else event.accepted = false;
        }
        Keys.onReleased: event => {
            const consume = window.busy || window.command(event);
            controller.keyReleased(event.key, event.isAutoRepeat, event.nativeScanCode);
            event.accepted = consume;
        }
        Connections {
            target: scene.Window.window
            function onFrameSwapped() {
                // Only count a complete overlay at the current output size.
                if (window.showing && Math.abs(window.width - display.width) < 1 && Math.abs(window.height - display.height) < 1)
                    controller.noteFrame(display.name);
            }
        }
        Image { id: snapshot; anchors.fill: parent; source: display.plain; asynchronous: true; visible: !controller.includeCursor || !display.cursor; fillMode: Image.Stretch }
        Image { id: cursorSnapshot; anchors.fill: parent; source: display.cursor || ""; asynchronous: true; visible: controller.includeCursor && !!display.cursor; fillMode: Image.Stretch }
        Item {
            x: window.projectedSelection.x; y: window.projectedSelection.y
            visible: window.selected && (controller.strokes.length > 0 || controller.draft !== null || !controller.canFastExport)
            transform: Scale { xScale: window.captureToLocalX; yScale: window.captureToLocalY }
            CaptureContent {
                id: selectionContent
                controller: window.controller
            }
        }
        Rectangle { width: scene.width; height: window.intersects ? window.localSelection.y : scene.height; color: window.scrimColor }
        Rectangle { visible: window.intersects; x: 0; y: window.localSelection.y; width: window.localSelection.x; height: window.localSelection.height; color: window.scrimColor }
        Rectangle { visible: window.intersects; x: window.localSelection.x + window.localSelection.width; y: window.localSelection.y; width: Math.max(0, scene.width - x); height: window.localSelection.height; color: window.scrimColor }
        Rectangle { visible: window.intersects; x: 0; y: window.localSelection.y + window.localSelection.height; width: scene.width; height: Math.max(0, scene.height - y); color: window.scrimColor }

        Rectangle {
            visible: window.selected
            x: window.projectedSelection.x - 1
            y: window.projectedSelection.y - 1
            width: window.projectedSelection.width + 2
            height: window.projectedSelection.height + 2
            color: "transparent"
            border.color: window.modeAccent
            border.width: 2
        }

        Repeater {
            objectName: "captureEdgeHandles"
            model: window.selected && !(controller.dragging && pointer.dragMode !== "resize") ? ["top", "bottom", "left", "right"] : []
            Rectangle {
                required property string modelData
                readonly property var rect: window.projectedSelection
                readonly property bool horizontal: modelData === "top" || modelData === "bottom"
                readonly property real span: Math.min(34, Math.max(10, Math.floor((horizontal ? rect.width : rect.height) * 0.42)))
                readonly property bool active: pointer.activeEdge === modelData
                objectName: "captureEdgeHandle:" + modelData
                width: horizontal ? span : 7
                height: horizontal ? 7 : span
                radius: 3.5
                color: active ? window.modeAccent : theme.overviewInk
                border.color: theme.sheetSurface
                border.width: 1.5
                scale: active ? 1.18 : 1
                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutBack; easing.overshoot: 1.2 } }
                x: (modelData === "left" ? rect.x : modelData === "right" ? rect.x + rect.width : rect.x + rect.width / 2) - width / 2
                y: (modelData === "top" ? rect.y : modelData === "bottom" ? rect.y + rect.height : rect.y + rect.height / 2) - height / 2
            }
        }

        Item {
            id: sizeBadge
            objectName: "captureSizeBadge"
            enabled: false
            readonly property real outputScale: Geometry.exportScale(controller.selection, controller.data.outputs)
            readonly property int reportedWidth: window.video
                ? Math.floor((controller.selection.width * outputScale) / 2) * 2
                : Math.round(controller.selection.width * outputScale)
            readonly property int reportedHeight: window.video
                ? Math.floor((controller.selection.height * outputScale) / 2) * 2
                : Math.round(controller.selection.height * outputScale)
            readonly property bool canPlaceTop: window.localSelection.y >= height + 18
                && !(toolbar.visible && toolbar.placement.side === "top"
                    && badgeLeft < toolbar.x + toolbar.width + 8 && badgeLeft + width > toolbar.x - 8)
            readonly property bool canPlaceInside: window.localSelection.width >= width + 24
                && window.localSelection.height >= height + 24
            readonly property bool canPlaceBottom: window.localSelection.y + window.localSelection.height + height + 18 <= scene.height
                && !(toolbar.visible && toolbar.placement.side === "bottom"
                    && badgeLeft < toolbar.x + toolbar.width + 8 && badgeLeft + width > toolbar.x - 8)
            readonly property real badgeLeft: Math.round(Math.max(8, Math.min(scene.width - width - 8, window.localSelection.x)))
            visible: window.current && window.selected && window.intersects && reportedWidth >= 2 && reportedHeight >= 2
                && (canPlaceTop || canPlaceInside || canPlaceBottom)
            width: sizeRow.implicitWidth + 22
            height: 30
            x: canPlaceTop || canPlaceBottom ? badgeLeft : Math.round(window.localSelection.x + 10)
            y: Math.round(canPlaceTop ? window.localSelection.y - height - 10
                : canPlaceInside ? window.localSelection.y + 10
                : window.localSelection.y + window.localSelection.height + 10)

            RectangularShadow {
                anchors.fill: sizePill
                radius: sizePill.radius
                blur: 22
                offset: Qt.vector2d(0, 6)
                color: theme.overviewShadow
            }
            Rectangle {
                id: sizePill
                anchors.fill: parent
                radius: height / 2
                color: Qt.alpha(theme.sheetSurface, 0.94)
                Row {
                    id: sizeRow
                    anchors.centerIn: parent
                    spacing: 6
                    Rectangle {
                        visible: window.video
                        anchors.verticalCenter: parent.verticalCenter
                        width: 7; height: 7; radius: 3.5
                        color: theme.errorRole
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(sizeBadge.reportedWidth)
                        textFormat: Text.PlainText
                        color: theme.overviewInk
                        font.family: theme.fontFamily
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        font.features: theme.textFont.features
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "×"
                        textFormat: Text.PlainText
                        color: theme.overviewSecondary
                        font.family: theme.fontFamily
                        font.pixelSize: 13
                        font.weight: Font.Medium
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(sizeBadge.reportedHeight)
                        textFormat: Text.PlainText
                        color: theme.overviewInk
                        font.family: theme.fontFamily
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        font.features: theme.textFont.features
                    }
                }
            }
        }

        MouseArea {
            id: pointer
            objectName: "capturePointer"
            anchors.fill: parent
            enabled: !window.busy
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            preventStealing: true
            hoverEnabled: true
            readonly property string hoveredEdge: containsMouse && !dragMode ? window.edgeAt(mouseX, mouseY) : ""
            readonly property string activeEdge: dragMode === "resize" ? resizeEdge : hoveredEdge
            // While a button is held, show the running gesture; otherwise preview
            // what a press at this spot would start.
            cursorShape: {
                const edge = dragMode ? resizeEdge : window.edgeAt(mouseX, mouseY);
                if (edge) return edge === "left" || edge === "right" ? Qt.SizeHorCursor : Qt.SizeVerCursor;
                if (dragMode === "move") return Qt.ClosedHandCursor;
                if (dragMode === "text") return Qt.IBeamCursor;
                if (dragMode) return Qt.CrossCursor;
                if (window.insideSelection(mouseX, mouseY)) return !window.tool ? Qt.OpenHandCursor : window.tool === "text" ? Qt.IBeamCursor : Qt.CrossCursor;
                return Qt.CrossCursor;
            }
            property real startX: 0
            property real startY: 0
            property string dragMode: ""
            property string resizeEdge: ""
            property var startSelection: null
            function point(mouse) {
                const bounds = controller.desktopBounds;
                const raw = Geometry.logicalToCapturePoint(display.x + mouse.x, display.y + mouse.y, controller.data.outputs);
                return {x: Math.max(bounds.x, Math.min(bounds.x + bounds.width, raw.x)),
                        y: Math.max(bounds.y, Math.min(bounds.y + bounds.height, raw.y))};
            }
            function move(mouse) {
                const p = point(mouse);
                if (dragMode === "resize") controller.selection = Geometry.resize(startSelection, resizeEdge, p);
                else if (dragMode === "select") controller.selection = {x: Math.min(startX, p.x), y: Math.min(startY, p.y), width: Math.abs(p.x - startX), height: Math.abs(p.y - startY)};
                else if (dragMode === "move") {
                    const bounds = controller.desktopBounds;
                    controller.selection = {
                        x: Math.max(bounds.x, Math.min(bounds.x + bounds.width - startSelection.width, startSelection.x + p.x - startX)),
                        y: Math.max(bounds.y, Math.min(bounds.y + bounds.height - startSelection.height, startSelection.y + p.y - startY)),
                        width: startSelection.width, height: startSelection.height
                    };
                } else if (dragMode === "draw" && controller.draft) {
                    const draft = Object.assign({}, controller.draft, {x2: p.x, y2: p.y, points: controller.draft.points.concat([p])});
                    controller.draft = draft;
                }
            }
            function begin(mouse) {
                controller.dragging = true;
                const p = point(mouse); startX = p.x; startY = p.y;
                // Keep exclusive keyboard focus stable during a geometry drag:
                // changing it mid-press can cancel Wayland's pointer grab.
                const inside = window.insideSelection(mouse.x, mouse.y);
                const editingText = window.tool === "text" && mouse.button === Qt.LeftButton && inside;
                if (!editingText && textInput.visible) {
                    textInput.visible = false;
                    if (window.current) scene.forceActiveFocus();
                }
                if (editingText) controller.current = display.name;
                startSelection = Object.assign({}, controller.selection);
                resizeEdge = mouse.button === Qt.LeftButton ? window.edgeAt(mouse.x, mouse.y) : "";
                if (resizeEdge) {
                    dragMode = "resize";
                    textInput.visible = false;
                } else if (mouse.button === Qt.RightButton || !inside) {
                    dragMode = "select";
                    textInput.visible = false;
                    controller.selection = {x: p.x, y: p.y, width: 0, height: 0};
                } else if (!window.tool) {
                    dragMode = "move";
                    textInput.visible = false;
                } else {
                    dragMode = window.tool === "text" ? "text" : "draw";
                    if (dragMode === "text") {
                        textInput.x = Math.max(8, Math.min(scene.width - textInput.width - 8, mouse.x));
                        textInput.y = Math.max(8, Math.min(scene.height - textInput.height - 8, mouse.y));
                        textInput.text = ""; textInput.visible = true; textInput.forceActiveFocus();
                    } else controller.draft = {type: window.tool, x: p.x, y: p.y, x2: p.x, y2: p.y, color: window.ink.toString(), points: [p]};
                }
            }
            onPositionChanged: mouse => { if (pressed) move(mouse); }
            function end(mouse) {
                move(mouse);
                if (controller.draft) { controller.strokes = controller.strokes.concat([controller.draft]); controller.draft = null; }
                if (dragMode !== "text") {
                    const output = Geometry.nearestOutput(display.x + mouse.x, display.y + mouse.y, controller.data.outputs);
                    if (output) controller.current = output.name;
                }
                if (dragMode === "select" || dragMode === "move" || dragMode === "resize") controller.remember();
                dragMode = ""; resizeEdge = "";
                controller.dragging = false;
                Qt.callLater(() => controller.finishInput());
            }
            function cancel() { controller.draft = null; dragMode = ""; resizeEdge = ""; controller.dragging = false; Qt.callLater(() => controller.finishInput()); }
            onPressed: mouse => begin(mouse)
            onReleased: mouse => end(mouse)
            onCanceled: cancel()
        }

        TextField {
            id: textInput
            objectName: "captureAnnotationInput"
            font.family: theme.fontFamily
            font.pixelSize: 18
            font.weight: theme.fontWeight
            Keys.forwardTo: [scene]
            visible: false
            width: Math.min(360, scene.width - 16)
            implicitHeight: 44
            leftPadding: 18; rightPadding: 18
            topPadding: 10; bottomPadding: 10
            color: window.ink
            placeholderText: "Type a label, then Enter"
            placeholderTextColor: theme.overviewSecondary
            selectionColor: theme.primaryContainer
            selectedTextColor: theme.primaryContainerInk
            background: Item {
                RectangularShadow {
                    anchors.fill: inputBg
                    radius: inputBg.radius
                    blur: 28
                    offset: Qt.vector2d(0, 8)
                    color: theme.overviewShadow
                }
                Rectangle {
                    id: inputBg
                    anchors.fill: parent
                    radius: height / 2
                    color: theme.sheetSurface
                    border.width: textInput.activeFocus ? 1.5 : 0
                    border.color: Qt.alpha(theme.primary, 0.55)
                }
            }
            function commit() {
                if (text.length) {
                    const p = Geometry.toCapturePoint(x + leftPadding, y + topPadding, display);
                    controller.strokes = controller.strokes.concat([{type: "text", x: p.x, y: p.y, text: text, color: window.ink.toString()}]);
                }
                visible = false; scene.forceActiveFocus();
            }
            onAccepted: commit()
        }

        Item {
            id: toolbar
            objectName: "captureToolbar"
            visible: window.current && window.selected && !controller.dragging
            enabled: !window.busy

            readonly property int pad: 8
            readonly property int controlSize: 40
            readonly property int gap: 6
            readonly property int dividerSize: 9
            readonly property int inkTrayExtent: 4 * 28 + 3 * 2 + 12

            TextMetrics {
                id: fpsNumberMetrics
                font.family: theme.fontFamily
                font.pixelSize: 14
                font.weight: Font.DemiBold
                font.features: theme.textFont.features
                text: "165"
            }
            TextMetrics {
                id: fpsUnitMetrics
                font.family: theme.fontFamily
                font.pixelSize: 11
                font.weight: Font.Medium
                text: "fps"
            }
            TextMetrics {
                id: qualityLabelMetrics
                font.family: theme.fontFamily
                font.pixelSize: 14
                font.weight: Font.DemiBold
                text: "Lossless"
            }
            TextMetrics {
                id: recordLabelMetrics
                font.family: theme.fontFamily
                font.pixelSize: 14
                font.weight: Font.Bold
                text: "Record"
            }
            TextMetrics {
                id: shareLabelMetrics
                font.family: theme.fontFamily
                font.pixelSize: 14
                font.weight: Font.Bold
                text: "Share"
            }

            readonly property int fpsChipWidth: Math.max(66, Math.ceil(fpsNumberMetrics.advanceWidth + 3 + fpsUnitMetrics.advanceWidth) + 22)
            readonly property int qualityChipWidth: Math.max(76, Math.ceil(qualityLabelMetrics.advanceWidth) + 24)
            readonly property int recordChipWidth: Math.max(96, 18 + 6 + Math.ceil(recordLabelMetrics.advanceWidth) + 28)
            readonly property int videoColumnWidth: Math.max(fpsChipWidth, qualityChipWidth)
            readonly property int shareChipWidth: Math.max(96, 18 + 6 + Math.ceil(shareLabelMetrics.advanceWidth) + 28)

            readonly property size shareSize: Qt.size(shareChipWidth, 46)
            readonly property var horizontalSize: window.sharing ? shareSize : window.video
                ? ({
                    width: Math.min(scene.width - 16,
                        2 * pad + 3 * controlSize + 2 * dividerSize + fpsChipWidth + qualityChipWidth + recordChipWidth + 7 * gap),
                    height: controlSize + 2 * pad
                })
                : ({
                    width: Math.min(scene.width - 16,
                        2 * pad + 6 * controlSize + 2 * dividerSize + inkTrayExtent + 8 * gap),
                    height: controlSize + 2 * pad
                })
            readonly property var verticalSize: window.sharing ? shareSize : window.video
                ? ({
                    width: videoColumnWidth + 2 * pad,
                    height: Math.min(scene.height - 16,
                        2 * pad + 6 * controlSize + 2 * dividerSize + 7 * gap)
                })
                : ({
                    width: controlSize + 2 * pad,
                    height: Math.min(scene.height - 16,
                        2 * pad + 6 * controlSize + 2 * dividerSize + inkTrayExtent + 8 * gap)
                })

            readonly property var placement: Geometry.toolbar(window.localSelection, scene.width, scene.height, horizontalSize, verticalSize)
            readonly property bool vertical: placement.vertical
            x: placement.x; y: placement.y
            width: placement.width; height: placement.height
            HoverHandler { id: toolbarHover }

            RectangularShadow {
                visible: !window.sharing
                anchors.fill: toolbarSurface
                radius: toolbarSurface.radius
                blur: 32
                offset: Qt.vector2d(0, 10)
                color: theme.overviewShadow
            }
            Rectangle {
                id: toolbarSurface
                visible: !window.sharing
                anchors.fill: parent
                radius: toolbar.vertical ? Math.min(28, width / 2) : height / 2
                color: theme.sheetSurface
            }

            RectangularShadow {
                visible: window.sharing
                anchors.fill: shareButton
                radius: shareButton.radius
                blur: 28
                offset: Qt.vector2d(0, 8)
                color: theme.overviewShadow
            }
            ActionButton {
                id: shareButton
                objectName: "captureShareButton"
                visible: window.sharing
                anchors.fill: parent
                tone: "primary"
                caption: "Share region"
                icon: "screen-share"; iconSize: 18
                label: "Share"
                onClicked: window.finish()
            }

            Flickable {
                visible: !window.sharing
                anchors.fill: parent
                anchors.margins: toolbar.pad
                clip: true
                contentWidth: controls.implicitWidth
                contentHeight: controls.implicitHeight
                flickableDirection: toolbar.vertical ? Flickable.VerticalFlick : Flickable.HorizontalFlick
                boundsBehavior: Flickable.StopAtBounds

                GridLayout {
                    id: controls
                    width: toolbar.vertical ? parent.width : implicitWidth
                    height: toolbar.vertical ? implicitHeight : parent.height
                    columns: toolbar.vertical ? 1 : 20
                    columnSpacing: toolbar.gap
                    rowSpacing: toolbar.gap

                    Repeater {
                        id: toolButtons
                        objectName: "captureTools"
                        model: window.video || window.sharing ? [] : ["pen", "arrow", "box", "text", "blur"]
                        ActionButton {
                            required property string modelData
                            objectName: "captureTool:" + modelData
                            Layout.preferredWidth: toolbar.controlSize
                            Layout.preferredHeight: toolbar.controlSize
                            Layout.alignment: Qt.AlignCenter
                            caption: modelData[0].toUpperCase() + modelData.slice(1)
                            icon: ({pen:"pen-line", arrow:"move-up-right", box:"square", text:"type", blur:"opacity"})[modelData]
                            chosen: window.tool === modelData
                            onClicked: controller.tool = controller.tool === modelData ? "" : modelData
                        }
                    }

                    ToolbarDivider { visible: !window.video && !window.sharing; theme: window.palette; vertical: toolbar.vertical }

                    Rectangle {
                        id: inkTray
                        visible: !window.video && !window.sharing
                        Layout.preferredWidth: toolbar.vertical ? toolbar.controlSize : toolbar.inkTrayExtent
                        Layout.preferredHeight: toolbar.vertical ? toolbar.inkTrayExtent : toolbar.controlSize
                        Layout.alignment: Qt.AlignCenter
                        radius: 20
                        color: theme.surfaceContainerHigh

                        GridLayout {
                            anchors.centerIn: parent
                            columns: toolbar.vertical ? 1 : 4
                            columnSpacing: 2
                            rowSpacing: 2
                            Repeater {
                                id: inkButtons
                                model: window.video || window.sharing ? [] : ["#e27c85", "#eab982", "#a6c47e", "#f4f0ef"]
                                Item {
                                    id: swatch
                                    required property string modelData
                                    readonly property bool active: window.ink.toString().toLowerCase() === modelData.toLowerCase()
                                    readonly property bool hovered: swatchHover.hovered
                                    Layout.preferredWidth: 28
                                    Layout.preferredHeight: 28
                                    scale: swatchMouse.pressed ? 0.88 : active ? 1.04 : hovered ? 1.08 : 1
                                    Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutBack; easing.overshoot: 1.25 } }

                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 24; height: 24; radius: 12
                                        color: "transparent"
                                        border.width: swatch.active ? 2 : 0
                                        border.color: theme.overviewInk
                                        opacity: swatch.active ? 1 : 0
                                        Behavior on opacity { NumberAnimation { duration: 140 } }
                                    }
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: swatch.active ? 16 : 18
                                        height: width
                                        radius: width / 2
                                        color: swatch.modelData
                                        Behavior on width { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                    }
                                    HoverHandler { id: swatchHover }
                                    MouseArea {
                                        id: swatchMouse
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: controller.ink = swatch.modelData
                                    }
                                }
                            }
                        }
                    }

                    ToolbarDivider { visible: !window.video && !window.sharing; theme: window.palette; vertical: toolbar.vertical }

                    ActionButton {
                        id: primaryButton
                        objectName: "captureCursorButton"
                        Layout.preferredWidth: toolbar.vertical && window.video ? toolbar.videoColumnWidth : toolbar.controlSize
                        Layout.preferredHeight: toolbar.controlSize
                        Layout.alignment: Qt.AlignCenter
                        checkable: true
                        caption: "Cursor " + (controller.includeCursor ? "On" : "Off")
                        icon: controller.includeCursor ? "mouse-pointer-2" : "mouse-pointer-2-off"
                        chosen: controller.includeCursor
                        onClicked: { controller.includeCursor = !controller.includeCursor; controller.remember(); }
                    }

                    ActionButton {
                        objectName: "captureSpeakersButton"
                        visible: window.video
                        Layout.preferredWidth: toolbar.vertical ? toolbar.videoColumnWidth : toolbar.controlSize
                        Layout.preferredHeight: toolbar.controlSize
                        Layout.alignment: Qt.AlignCenter
                        checkable: true
                        caption: "Record speakers " + (controller.recordSpeakers ? "On" : "Off")
                        icon: controller.recordSpeakers ? "volume-2" : "volume-x"
                        chosen: controller.recordSpeakers
                        onClicked: { controller.recordSpeakers = !controller.recordSpeakers; controller.remember(); }
                    }

                    ActionButton {
                        objectName: "captureMicButton"
                        visible: window.video
                        Layout.preferredWidth: toolbar.vertical ? toolbar.videoColumnWidth : toolbar.controlSize
                        Layout.preferredHeight: toolbar.controlSize
                        Layout.alignment: Qt.AlignCenter
                        checkable: true
                        caption: "Record mic " + (controller.recordMic ? "On" : "Off")
                        icon: controller.recordMic ? "mic" : "mic-off"
                        chosen: controller.recordMic
                        onClicked: { controller.recordMic = !controller.recordMic; controller.remember(); }
                    }

                    ToolbarDivider { visible: window.video; theme: window.palette; vertical: toolbar.vertical; span: Math.max(24, toolbar.videoColumnWidth - 20) }

                    ActionButton {
                        objectName: "captureFpsButton"
                        visible: window.video
                        Layout.preferredWidth: toolbar.vertical ? toolbar.videoColumnWidth : toolbar.fpsChipWidth
                        Layout.preferredHeight: toolbar.controlSize
                        Layout.alignment: Qt.AlignCenter
                        caption: "Frame rate " + controller.recordFps + " FPS"
                        label: String(controller.recordFps)
                        unit: "fps"
                        onClicked: controller.cycleRecordingFps()
                    }

                    ActionButton {
                        id: qualityButton
                        objectName: "captureQualityButton"
                        visible: window.video
                        Layout.preferredWidth: toolbar.vertical ? toolbar.videoColumnWidth : toolbar.qualityChipWidth
                        Layout.preferredHeight: toolbar.controlSize
                        Layout.alignment: Qt.AlignCenter
                        caption: "Quality " + controller.recordQualityLabel
                        label: controller.recordQualityLabel
                        onClicked: controller.cycleRecordingQuality()
                    }

                    ToolbarDivider { visible: window.video; theme: window.palette; vertical: toolbar.vertical; span: Math.max(24, toolbar.videoColumnWidth - 20) }

                    ActionButton {
                        objectName: "captureRecordButton"
                        visible: window.video
                        Layout.preferredWidth: toolbar.vertical ? toolbar.videoColumnWidth : toolbar.recordChipWidth
                        Layout.preferredHeight: toolbar.controlSize
                        Layout.alignment: Qt.AlignCenter
                        tone: "record"
                        caption: "Start recording"
                        icon: "video"
                        iconSize: 18
                        label: toolbar.vertical ? "" : "Record"
                        onClicked: window.finish()
                    }
                }
            }
        }

        Item {
            id: statusBanner
            visible: controller.error.length > 0 || (!window.sharing && window.current && !window.selected && !controller.dragging)
            anchors { top: parent.top; topMargin: 14; horizontalCenter: parent.horizontalCenter }
            width: Math.min(scene.width - 32, statusRow.implicitWidth + 32)
            height: Math.max(42, statusRow.implicitHeight + 18)

            RectangularShadow {
                anchors.fill: statusPill
                radius: statusPill.radius
                blur: 28
                offset: Qt.vector2d(0, 8)
                color: theme.overviewShadow
            }
            Rectangle {
                id: statusPill
                anchors.fill: parent
                radius: height / 2
                color: controller.error.length > 0 ? theme.errorContainer : theme.sheetSurface
                Row {
                    id: statusRow
                    anchors.centerIn: parent
                    spacing: 10
                    ToolIcon {
                        visible: controller.error.length === 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: 18; height: 18
                        name: window.video ? "video" : "scan"
                        tint: window.modeAccent
                    }
                    Text {
                        id: status
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, scene.width - 96)
                        text: controller.error || (window.video ? "Drag to record a region" : "Drag to select a region")
                        wrapMode: Text.Wrap
                        font.family: theme.fontFamily
                        font.pixelSize: 16
                        font.weight: Font.Medium
                        color: controller.error.length > 0 ? theme.errorContainerInk : theme.overviewInk
                    }
                    Rectangle {
                        visible: controller.error.length === 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: escLabel.implicitWidth + 14
                        height: 24
                        radius: 12
                        color: theme.surfaceContainerHigh
                        Text {
                            id: escLabel
                            anchors.centerIn: parent
                            text: "Esc"
                            font.family: theme.fontFamily
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            color: theme.overviewSecondary
                        }
                    }
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            z: 100
            enabled: !window.busy
            acceptedButtons: Qt.RightButton
            preventStealing: true
            // This layer covers the toolbar too, so it owns the visible cursor.
            cursorShape: toolbarHover.hovered && !controller.dragging ? Qt.PointingHandCursor : pointer.cursorShape
            onPressed: mouse => pointer.begin(mouse)
            onPositionChanged: mouse => { if (pressed) pointer.move(mouse); }
            onReleased: mouse => pointer.end(mouse)
            onCanceled: pointer.cancel()
        }
    }
}
