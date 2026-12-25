import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets

PanelWindow {
    id: bar
    required property var shell
    required property var theme
    readonly property alias pillTheme: colors
    readonly property bool fullscreen: shell.fixture ? !!shell.fixtureData.fullscreen
        : occupancy.fullscreenOutputs.includes(screen?.name)
    readonly property bool workspaceEmpty: shell.fixture ? shell.fixtureData.workspaceEmpty === true
        : occupancy.emptyOutputs.includes(screen?.name)
    WorkspaceOccupancy { id: occupancy; enabled: !bar.shell.fixture && !!bar.screen }
    function workspaceActivated(identity) { occupancy.activateWorkspace(identity); }
    function workspaceMonitor(identity) { return occupancy.workspaceOutputs[String(identity)] || ""; }
    readonly property bool idleHidden: shell.pillSuppressed || (fullscreen && !shell.superHeld)
    readonly property bool pillConcealed: idleHidden || shell.pillHidden
    // Value feedback can briefly reveal the pill even while its idle state is hidden.
    readonly property bool hidden: !feedbackReveal && (shell.pillHidden || (!shell.panel && idleHidden))
    // Standalone views fade and slide at full size when there is no idle pill.
    // Keep their geometry and content until the closing animation finishes.
    property real hiddenPanelReveal: idleHidden && !!shell.panel ? 1 : 0
    Behavior on hiddenPanelReveal {
        enabled: bar.idleHidden
        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
    }
    readonly property bool hiddenPanelVisible: idleHidden && (!!shell.panel || hiddenPanelReveal > 0)
    onHiddenPanelRevealChanged: {
        if (idleHidden && !shell.panel && hiddenPanelReveal === 0) { shownPanel = ""; launcherDragged = false; }
    }
    // The pill stays on the main screen; its workspace controls follow the
    // focused monitor. Feedback retains the monitor that emitted the switch.
    readonly property string workspaceOutput: !expanded && shell.osd.visible && shell.osd.kind === "workspace" && shell.osd.output
        ? shell.osd.output : shell.focusedScreen?.name || screen?.name || ""
    readonly property var spaces: shell.fixture
        ? (shell.fixtureData.workspacesByMonitor?.[workspaceOutput] || shell.fixtureData.workspaces || [{id: 1, active: true}, {id: 2, active: false}, {id: 3, active: false}])
        : occupancy.workspacesByMonitor[workspaceOutput] || []
    readonly property bool desktopOverviewAvailable: workspaceEmpty && !pillConcealed
    readonly property bool desktopExpanded: desktopOverviewAvailable && !shell.panel
    readonly property bool expanded: desktopExpanded || (!pillConcealed && (hoverExpanded || trayMenu.visible))
        || shell.panel.length > 0
    readonly property bool popupOpen: expanded && !shell.panel && !hiddenPanelVisible
    readonly property point pointerPosition: hover.point.position
    // Music shapes the header-sized pill, idle or showing feedback, unless
    // notifications are muted.
    readonly property bool musicEffect: (pillState === "compact" || pillState === "osd") && !shell.notifications.dnd
        && shell.media.playingPlayers.length > 0
    readonly property string pillState: hidden ? "hidden" : shell.panel || (popupOpen ? "expanded"
        : valueFeedbackVisible || workspaceFeedbackVisible ? "osd" : "compact")
    // Track the pointer on the fixed native surface, not the animated header.
    readonly property bool pillHovered: hover.hovered && (
        (hover.point.position.x >= pill.x && hover.point.position.x < pill.x + pill.width
            && hover.point.position.y >= pill.y && hover.point.position.y < pill.y + headerHeight)
        || (popupOpen && hover.point.position.x >= expansionTarget.x
            && hover.point.position.x < expansionTarget.x + expansionTarget.width
            && hover.point.position.y >= expansionTarget.y && hover.point.position.y < expansionTarget.y + expansionTarget.height))
    // Workspace feedback can give way to the full overview. A value OSD or
    // temporary suppression can end while the pointer is still on the pill.
    readonly property bool canExpandOnHover: !workspaceEmpty && pillHovered && !hidden && !shell.panel && !valueFeedbackVisible && !suppressHover
    onPillHoveredChanged: {
        if (pillHovered) collapse.stop();
        else collapse.restart();
    }
    property bool hoverExpanded: false
    property bool suppressHover: false
    property string shownPanel: ""
    property bool panelCentered: false
    readonly property var paneNames: ["launcher", "portal", "credentials", "authentication", "notifications", "calendar", "bluetooth", "vpn", "camera", "power", "media", "mixer", "system", "weather"]
    readonly property bool paneHasSearch: ["launcher", "portal", "credentials", "authentication", "weather"].includes(shell.panel)
    property var retained: ({})
    readonly property bool workspaceFeedbackVisible: !expanded && !hiddenPanelVisible && !pillConcealed
        && shell.osd.visible && shell.osd.kind === "workspace"
    readonly property bool valueFeedbackVisible: !panelVisible && shell.osd.visible && shell.osd.kind !== "workspace"
    readonly property bool feedbackReveal: valueFeedbackVisible && pillConcealed
    readonly property real feedbackLeft: workspaceFeedbackVisible ? workspaceWing.naturalWidth + 14 : 0
    readonly property int valueFeedbackGap: 14
    readonly property real feedbackRight: valueFeedbackVisible && !feedbackReveal
        ? valueWing.naturalWidth + valueFeedbackGap + (sideInset - compactRightInset) : 0
    onPillConcealedChanged: { if (pillConcealed) trayMenu.visible = false; }
    onWorkspaceEmptyChanged: {
        trayMenu.visible = false;
        if (workspaceEmpty) hoverExpanded = false;
    }
    onPopupOpenChanged: { if (popupOpen) { warm.restart(); shell.vpn.refresh(); shell.camera.refresh(); } }
    function retain(name) {
        if (retained[name]) return;
        const next = Object.assign({}, retained); next[name] = true; retained = next;
    }
    function componentFor(name) {
        return ({launcher: launcherComponent, portal: portalComponent, credentials: credentialComponent, authentication: authenticationComponent, notifications: notificationsComponent, calendar: calendarComponent, bluetooth: bluetoothComponent, vpn: vpnComponent, camera: cameraComponent, power: powerComponent, media: mediaComponent, mixer: mixerComponent, system: statsComponent, weather: weatherComponent})[name];
    }
    function mixColor(a, b, t) {
        return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t);
    }
    Timer { id: warm; interval: 100; onTriggered: { bar.retain("launcher"); bar.retain("media"); bar.retain("mixer"); } }
    Timer { id: unload; interval: 120000; onTriggered: { const keep = {}; for (const name of ["launcher", "media", "mixer"]) if (bar.retained[name]) keep[name] = true; bar.retained = keep; } }
    property real paneWidth: 620
    property real paneHeight: 480
    property real calendarWidth: 1160
    property real calendarHeight: 560
    readonly property int calendarInset: 20
    property real mediaHeight: 240
    property real systemHeight: 540
    property real weatherHeight: 220
    property real vpnHeight: 160
    property real cameraHeight: 330
    property real bluetoothHeight: 340
    property real bluetoothTop: theme.panelGap
    property real powerHeight: 150
    property real mixerHeight: 2 * (50 + 24 + overviewInset) + colors.overviewGap
    property bool launcherDragged: false
    property point launcherPosition: Qt.point(0, 0)
    property point dragStart: Qt.point(0, 0)
    property point dragOrigin: Qt.point(0, 0)
    property bool dragPressed: false
    property var focusGrab: null
    readonly property bool pinnedLauncher: (shell.panel === "launcher" || (hiddenPanelVisible && shownPanel === "launcher")) && launcherDragged
    readonly property bool wantsFocusGrab: !!shell.panel && shell.panel !== "authentication" && !hidden && !shell.captureActive && (!pinnedLauncher || dragPressed) && !centerFocus.editing
    readonly property bool nativeActive: !!bar.contentItem.Window.window && bar.contentItem.Window.window.active
    function beginLauncherDrag(x, y) {
        if (shell.panel !== "launcher") return;
        dragStart = Qt.point(x, y); dragOrigin = Qt.point(pill.x, pill.y); dragPressed = true;
    }
    function moveLauncherDrag(x, y) {
        if (!dragPressed || shell.panel !== "launcher") return;
        const dx = x - dragStart.x, dy = y - dragStart.y;
        if (!launcherDragged && Math.hypot(dx, dy) < 5) return;
        launcherPosition = Qt.point(Math.round(Math.max(12, Math.min(width - paneWidth - 12, dragOrigin.x + dx))),
                                  Math.round(Math.max(8, Math.min(height - paneHeight - 12, dragOrigin.y + dy))));
        launcherDragged = true;
    }
    function endLauncherDrag() { dragPressed = false; }
    function suppressHoverBriefly() {
        suppressHover = true;
        hoverRelease.restart();
        hoverExpanded = false;
    }
    function lostFocus() {
        // Polkit owns exclusive keyboard focus; its handoff must not dismiss it.
        if (shell.panel === "authentication") return;
        if (shell.panel && !pinnedLauncher && !dragPressed && !hidden && !shell.captureActive) {
            suppressHoverBriefly();
            dismiss();
        }
    }
    function applicationFocused() { if (!shell.captureActive) focusLoss.restart(); }
    Component { id: panelFocusGrab; HyprlandFocusGrab {} }
    Component.onCompleted: {
        if (Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")) {
            focusGrab = panelFocusGrab.createObject(bar, {windows: [bar, trayMenu]});
            focusGrab.cleared.connect(() => { if (bar.wantsFocusGrab) bar.lostFocus(); });
            if (wantsFocusGrab) armFocus.restart();
        }
    }
    onWantsFocusGrabChanged: {
        if (focusGrab) {
            if (wantsFocusGrab) armFocus.restart();
            else { armFocus.stop(); focusGrab.active = false; }
        }
    }
    Timer { id: armFocus; interval: 0; onTriggered: { if (bar.focusGrab && bar.wantsFocusGrab) bar.focusGrab.active = true; } }
    Timer { id: focusLoss; interval: 50; onTriggered: { if (!bar.nativeActive && !trayMenu.visible) bar.lostFocus(); } }
    Timer { id: hoverRelease; interval: 300; onTriggered: bar.suppressHover = false }
    onNativeActiveChanged: { if (!nativeActive && shell.panel && !shell.captureActive) focusLoss.restart(); }
    onMediaHeightChanged: { if (shell.panel === "media") selectPanel("media"); }
    onCalendarWidthChanged: { if (shell.panel === "calendar") selectPanel("calendar"); }
    onCalendarHeightChanged: { if (shell.panel === "calendar") selectPanel("calendar"); }
    onSystemHeightChanged: { if (shell.panel === "system") selectPanel("system"); }
    onVpnHeightChanged: { if (shell.panel === "vpn") selectPanel("vpn"); }
    onCameraHeightChanged: { if (shell.panel === "camera") selectPanel("camera"); }
    onBluetoothHeightChanged: { if (shell.panel === "bluetooth") selectPanel("bluetooth"); }
    onMixerHeightChanged: { if (shell.panel === "mixer") selectPanel("mixer"); }
    onPowerHeightChanged: { if (shell.panel === "power") selectPanel("power"); }
    readonly property int headerHeight: 42
    onWeatherHeightChanged: { if (shell.panel === "weather") selectPanel("weather"); }
    readonly property int overviewTop: 136
    readonly property int overviewInset: colors.overviewInset
    readonly property real overviewRadius: colors.overviewRadius
    readonly property int popupHeight: overviewTop + overview.implicitHeight + 22
    readonly property int pillRadius: 21
    readonly property int sideInset: 16
    readonly property int clockGap: 10
    readonly property int compactClockWidth: Math.ceil(clockMetrics.width) + 2
    readonly property int compactContentWidth: compactClockWidth + clockGap + layoutChip.width
    readonly property real clockCenter: Math.round((width - compactContentWidth) / 2) + compactClockWidth / 2
    readonly property int layoutLeft: Math.round(clockCenter + compactClockWidth / 2 + clockGap)
    readonly property int notificationGap: 8
    readonly property int notificationCompactWidth: notificationsMuted ? privacyButtonWidth
        : Math.max(privacyButtonWidth, Math.ceil(compactBadgeMetrics.width) + 12)
    readonly property bool hasNotifications: shell.notifications.entries.length > 0
    readonly property bool hasUnreadNotifications: shell.notifications.unread > 0
    readonly property int notificationCount: shell.notifications.unread > 0 ? shell.notifications.unread : shell.notifications.entries.length
    readonly property bool notificationsMuted: shell.notifications.dnd
    readonly property bool showNotificationIndicator: notificationsMuted || hasNotifications
    readonly property int notificationSpace: showNotificationIndicator ? notificationGap + notificationCompactWidth : 0
    readonly property int privacyGap: showNotificationIndicator ? privacyButtonSpacing : 8
    readonly property int privacyButtonWidth: 30
    readonly property int privacyIconSize: 18
    readonly property int privacyButtonSpacing: 6
    readonly property int privacyRightInset: Math.round((headerHeight - privacyButtonWidth) / 2)
    readonly property int privacyCount: Number(shell.audio.micInUse) + Number(shell.camera.indicatorVisible) + Number(shell.screenSharing)
    readonly property int privacySpace: privacyCount > 0 ? privacyGap + privacyCount * privacyButtonWidth + (privacyCount - 1) * privacyButtonSpacing : 0
    readonly property int compactRightSpace: privacySpace + notificationSpace
    readonly property int compactRightInset: privacyCount > 0 || showNotificationIndicator ? privacyRightInset : sideInset
    readonly property real compactBaseWidth: 2 * sideInset + compactContentWidth
    readonly property real compactWidth: Math.ceil((sideInset + compactContentWidth + compactRightSpace + compactRightInset) / 2) * 2
    readonly property real compactRightExtra: compactWidth - compactBaseWidth
    readonly property real valueFeedbackWidth: 2 * sideInset + notificationSpace + valueWing.naturalWidth
    readonly property real popupWidth: Math.min(width - 24, 2 * overviewInset + Math.ceil(overview.implicitWidth / 2) * 2)
    readonly property real popupX: desktopExpanded ? Math.round((width - popupWidth) / 2)
        : Math.round(Math.max(12, Math.min(width - popupWidth - 12, clockCenter - popupWidth / 2)))
    function centeredY(itemHeight) { return Math.max(theme.panelGap, Math.round((height - itemHeight) / 2)); }
    readonly property real popupY: desktopExpanded ? centeredY(popupHeight) : theme.panelGap
    readonly property real bluetoothY: Math.min(bluetoothTop, Math.floor(height / 2))
    readonly property bool panelVisible: !!shell.panel || hiddenPanelVisible
    readonly property real targetWidth: Math.min(width - 24, panelVisible ? paneWidth : popupOpen ? popupWidth
        : feedbackReveal ? valueFeedbackWidth : compactWidth + feedbackLeft + feedbackRight)
    readonly property real targetHeight: panelVisible ? paneHeight : popupOpen ? popupHeight : headerHeight
    readonly property real targetY: {
        if (pinnedLauncher) return launcherPosition.y;
        if (panelVisible && panelCentered) return shownPanel === "bluetooth" ? bluetoothY : centeredY(targetHeight);
        return popupOpen ? popupY : theme.panelGap;
    }
    // Animate position and size together, including the return from a drag.
    // Standalone views use the reveal animation instead of the compact morph.
    // Snap all painted coordinates to whole pixels to avoid text shimmer.
    readonly property rect targetGeometry: Qt.rect(
        pinnedLauncher ? launcherPosition.x : popupOpen ? popupX
            : (width - targetWidth) / 2 + (!expanded && !hiddenPanelVisible && !feedbackReveal
                ? (compactRightExtra + feedbackRight - feedbackLeft) / 2 : 0),
        targetY, targetWidth, targetHeight)
    property rect animatedGeometry: targetGeometry
    Behavior on animatedGeometry {
        enabled: !bar.dragPressed && !bar.idleHidden
        PropertyAnimation { id: pillResize; duration: 220; easing.type: Easing.InOutCubic }
    }
    readonly property rect pillGeometry: Qt.rect(pill.x, pill.y, pill.width, pill.height)
    readonly property rect paneGeometry: Qt.rect(pill.x + panelLoader.x, pill.y + panelLoader.y, panelLoader.width, panelLoader.height)
    readonly property var activePane: panelLoader.item
    readonly property real detailsOpacity: feedbackReveal ? 0 : Math.min(1, Math.max(0, (pill.height - headerHeight) / (popupHeight - headerHeight)))
    readonly property real overviewControlLeft: popupX + overviewInset - pill.x
    readonly property real overviewOpacity: detailsOpacity * header.opacity
    PillTheme { id: colors }
    TextMetrics { id: clockMetrics; font: Qt.font({family: colors.fontFamily, pixelSize: 20, weight: Font.Medium, features: {"tnum": 1}}); text: "00:00" }
    TextMetrics { id: compactBadgeMetrics; font: Qt.font({family: colors.fontFamily, pixelSize: 16, weight: Font.Bold, features: {"tnum": 1}}); text: bar.notificationCount > 99 ? "99+" : String(bar.notificationCount) }

    // This native surface never changes size or takes reserved app space.
    anchors { top: true; left: true; right: true }
    implicitHeight: screen ? screen.height : 1080
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.namespace: "dotfiles-bar"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: hidden || shell.captureActive ? WlrKeyboardFocus.None : shell.panel === "authentication" ? WlrKeyboardFocus.Exclusive : ["launcher", "portal", "credentials", "media", "mixer", "system", "power", "bluetooth", "vpn", "camera", "calendar", "weather"].includes(shell.panel) ? WlrKeyboardFocus.OnDemand : shell.panel === "notifications" ? centerFocus.keyboardMode : fullscreen && shell.superHeld && shell.focusedScreen === screen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    Region { id: pillInput; item: pill }
    // A fast pointer can reach the controls before the painted pill does.
    // Keep that destination interactive throughout hover expansion.
    Item {
        id: expansionTarget
        x: bar.popupX; y: bar.popupY
        width: bar.popupWidth; height: bar.popupHeight
    }
    Region { id: expansionInput; item: expansionTarget }
    Region { id: outsideInput; item: bar.contentItem }
    // Keep the native input region and focus grab intact until release. A fast
    // pointer can get ahead of the painted surface between rendering frames.
    mask: Region { regions: bar.hidden || bar.shell.pillHidden ? [] : bar.shell.panel && (!bar.pinnedLauncher || bar.dragPressed) ? [outsideInput] : bar.popupOpen ? [pillInput, expansionInput] : [pillInput] }
    ReplyFocus { id: centerFocus; available: bar.shell.panel === "notifications" && !bar.hidden && !bar.shell.captureActive; store: bar.shell.notifications; surface: "center"; targetWindow: bar }
    MouseArea {
        anchors.fill: parent
        enabled: bar.shell.panel.length > 0 && !bar.pinnedLauncher && !bar.dragPressed
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        onPressed: bar.dismiss()
        onWheel: event => event.accepted = false
    }
    function dismiss() { endLauncherDrag(); shell.panel = ""; }
    function handleEscape() {
        if (shell.panel === "mixer" && activePane?.closeDevicePicker?.()) return;
        if (shell.panel === "camera" && activePane?.handleEscape?.()) return;
        if (shell.panel === "credentials" && shell.credentials.active) shell.credentials.finish({response: 1});
        else dismiss();
    }
    function openPanel(name) { trayMenu.visible = false; shell.toggle(name); }
    property var portalPane: null
    property var credentialPane: null
    property var authenticationPane: null
    function finishPanelClose() {
        if (!shell.panel && !hiddenPanelVisible && pill.height === targetHeight) {
            shownPanel = "";
            launcherDragged = false;
        }
    }
    function selectPanel(name) {
        // Retain this geometry until the closing fade has finished. The popup's
        // layout must not be resized to the compact pill while still visible.
        const portalWidth = portalPane?.desiredWidth || (shell.portal.data.kind === "share" ? 680 : shell.portal.data.kind === "access" ? 440 : 560);
        const maxHeight = name === "bluetooth" && panelCentered ? height - bluetoothY - 12 : height - 24;
        paneWidth = Math.min(width - 24, name === "authentication" ? (authenticationPane?.desiredWidth || 480) : name === "credentials" ? (credentialPane?.desiredWidth || 460) : name === "vpn" ? 460 : name === "camera" ? (shell.camera.previewExpanded ? Math.min(width - 48, 1040) : shell.camera.waytuberActive ? 820 : 580) : name === "bluetooth" ? 520 : name === "portal" ? portalWidth : name === "launcher" ? 560 : name === "weather" ? 1060 : name === "mixer" ? 680 : name === "calendar" ? calendarWidth : name === "power" ? 600 : 620);
        paneHeight = Math.min(maxHeight, name === "authentication" ? (authenticationPane?.desiredHeight || 260) : name === "credentials" ? (credentialPane?.desiredHeight || 340) : name === "portal" ? (portalPane?.desiredHeight || 428) : name === "launcher" ? 428 : name === "mixer" ? mixerHeight : name === "notifications" ? 816 : name === "calendar" ? calendarHeight : name === "bluetooth" ? bluetoothHeight : name === "vpn" ? vpnHeight : name === "camera" ? cameraHeight : name === "media" ? mediaHeight : name === "system" ? systemHeight : name === "weather" ? weatherHeight : name === "power" ? powerHeight : 220);
        retain(name); shownPanel = name;
    }
    Connections {
        target: bar.portalPane
        function onDesiredWidthChanged() { if (bar.shell.panel === "portal") bar.selectPanel("portal"); }
        function onDesiredHeightChanged() { if (bar.shell.panel === "portal") bar.selectPanel("portal"); }
    }
    Connections {
        target: bar.credentialPane
        function onDesiredWidthChanged() { if (bar.shell.panel === "credentials") bar.selectPanel("credentials"); }
        function onDesiredHeightChanged() { if (bar.shell.panel === "credentials") bar.selectPanel("credentials"); }
    }
    Connections {
        target: bar.authenticationPane
        function onDesiredHeightChanged() { if (bar.shell.panel === "authentication") bar.selectPanel("authentication"); }
    }
    Connections {
        target: bar.shell.camera
        function onPreviewExpandedChanged() { if (bar.shell.panel === "camera") bar.selectPanel("camera"); }
        function onWaytuberActiveChanged() { if (bar.shell.panel === "camera") bar.selectPanel("camera"); }
    }
    onWidthChanged: { if (shell.panel) selectPanel(shell.panel); }
    onHeightChanged: { if (shell.panel) selectPanel(shell.panel); }
    Shortcut { sequence: "Escape"; enabled: !!bar.shell.panel && !bar.shell.captureActive; context: Qt.WindowShortcut; onActivated: bar.handleEscape() }
    Connections {
        target: bar.shell
        function onCaptureActiveChanged() {
            focusLoss.stop();
            if (!bar.shell.captureActive && bar.shell.panel && !bar.hidden) {
                if (centerFocus.editing && centerFocus.grab) centerFocus.grab.active = true;
                if (bar.paneHasSearch && panelLoader.item) panelLoader.item.focusSearch();
            }
        }
        function onPanelChanged() {
            focusLoss.stop();
            bar.dragPressed = false;
            if (bar.shell.panel) bar.launcherDragged = false;
            if (bar.shell.panel) {
                unload.stop();
                // Keep the origin through resizes and switches between panels.
                if (!bar.shownPanel) bar.panelCentered = bar.desktopOverviewAvailable;
                if (bar.shell.panel === "bluetooth" && bar.panelCentered && bar.shownPanel !== "bluetooth")
                    bar.bluetoothTop = bar.centeredY(bar.popupHeight);
                bar.selectPanel(bar.shell.panel);
                trayMenu.visible = false;
                if (bar.paneHasSearch) { if (panelLoader.item) panelLoader.item.activate(); focusDelay.restart(); }
            } else {
                unload.restart();
                if (bar.launcherDragged) bar.suppressHoverBriefly();
                else bar.hoverExpanded = !bar.workspaceEmpty && !bar.idleHidden && !bar.shell.pillHidden && !bar.suppressHover && bar.pillHovered;
                bar.finishPanelClose();
            }
        }
    }
    Connections {
        target: centerFocus.grab
        function onCleared() { if (centerFocus.editing) bar.lostFocus(); }
    }
    onHiddenChanged: {
        if (hidden) {
            trayMenu.visible = false; collapse.stop(); focusLoss.stop();
            if (idleHidden) hoverExpanded = false;
        }
        else if (!shell.captureActive && paneHasSearch && panelLoader.item) panelLoader.item.focusSearch();
    }
    onFullscreenChanged: { if (fullscreen) hoverExpanded = false; }
    Timer { id: focusDelay; interval: 230; onTriggered: { if (!bar.shell.captureActive && bar.paneHasSearch && panelLoader.item) panelLoader.item.focusSearch(); } }
    Timer {
        interval: 140
        running: bar.canExpandOnHover && !bar.popupOpen
        onTriggered: { if (bar.canExpandOnHover && !bar.popupOpen) bar.hoverExpanded = true; }
    }
    Timer { id: collapse; interval: 240; onTriggered: { if (!bar.pillHovered && !bar.shell.panel && !trayMenu.visible && !bar.hidden) bar.hoverExpanded = false; } }
    TrayMenu { id: trayMenu; theme: colors; onVisibleChanged: { if (!visible && !bar.pillHovered) collapse.restart(); } }
    HoverHandler { id: hover; enabled: !bar.hidden }
    Item {
        id: pill
        objectName: "floatingPill"
        readonly property string gradientKey: bar.shownPanel === "portal" ? bar.shell.portal.data.kind || "apps" : bar.shownPanel
        readonly property var panelGradient: colors.popupGradients[gradientKey] || null
        readonly property real frameRadius: ["portal", "notifications", "credentials", "authentication"].includes(bar.shownPanel)
            ? 32 : bar.overviewRadius
        width: Math.round(bar.animatedGeometry.width / 2) * 2
        height: Math.round(bar.animatedGeometry.height)
        x: Math.round(bar.animatedGeometry.x)
        y: Math.round(bar.animatedGeometry.y)
        transform: Translate { y: bar.idleHidden && !bar.feedbackReveal ? Math.round(-12 * (1 - bar.hiddenPanelReveal)) : 0 }
        opacity: bar.feedbackReveal ? 1 : bar.shell.pillHidden ? 0 : bar.idleHidden ? bar.hiddenPanelReveal : 1
        onHeightChanged: bar.finishPanelClose()
        PillBackdrop {
            anchors.fill: parent
            theme: colors
            compactHeight: bar.headerHeight
            compactRadius: bar.pillRadius
            frameRadius: pill.frameRadius
            panelGradient: pill.panelGradient
            overviewBlend: bar.overviewOpacity
            resizing: pillResize.running
            targetArea: bar.targetWidth * bar.targetHeight
            liquid: pillLiquid.covering
        }
        PillLiquid {
            id: pillLiquid
            theme: colors
            levels: bar.shell.musicLevels
            pillWidth: pill.width
            pillHeight: pill.height
            headroom: pill.y
            // Wait until a closing panel has shrunk back to the header.
            active: bar.musicEffect && pill.height <= bar.headerHeight
        }
        ClippingRectangle {
            anchors.fill: parent
            color: "transparent"
            radius: panelLoader.scrollsToBottom ? pill.frameRadius : 0
            clip: true
            MouseArea { anchors.fill: parent; onWheel: event => event.accepted = false }
            Item {
                id: header
                objectName: "pillHeader"
                width: parent.width; height: Math.min(pill.height, bar.popupHeight)
                visible: !bar.idleHidden || bar.feedbackReveal
                opacity: !visible || bar.shownPanel ? 0 : 1
                enabled: opacity > 0.95
                Behavior on opacity { enabled: !bar.idleHidden; NumberAnimation { duration: 100 } }

                Item {
                    id: timeButton
                    visible: !bar.feedbackReveal
                    readonly property real expandedWidth: Math.min(280, bar.popupWidth - 2 * bar.overviewInset - (bar.shell.audio.micInUse ? 224 : 108))
                    readonly property real expandedCenter: bar.popupX + bar.popupWidth / 2
                    width: Math.round(bar.compactClockWidth + (expandedWidth - bar.compactClockWidth) * bar.detailsOpacity)
                    height: Math.round(bar.headerHeight + (bar.overviewTop - 10 - bar.headerHeight) * bar.detailsOpacity)
                    x: Math.round(bar.clockCenter + (expandedCenter - bar.clockCenter) * bar.detailsOpacity - width / 2) - pill.x
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Calendar"
                    Accessible.onPressAction: bar.openPanel("calendar")
                    Keys.onReturnPressed: bar.openPanel("calendar")
                    Keys.onSpacePressed: bar.openPanel("calendar")
                    Text {
                        id: clockLabel
                        x: Math.round((parent.width - width) / 2)
                        y: Math.round((bar.headerHeight - height) / 2 + 24 * bar.detailsOpacity)
                        text: Qt.formatDateTime(bar.shell.clock.date, "hh:mm")
                        font.family: colors.fontFamily
                        font.features: colors.textFont.features
                        font.weight: bar.detailsOpacity > 0.3 ? Font.DemiBold : Font.Medium
                        font.letterSpacing: -1.8 * bar.detailsOpacity
                        font.pixelSize: Math.round(20 + (62 - 20) * bar.detailsOpacity)
                        color: colors.overviewInk
                    }
                    Text {
                        width: parent.width
                        y: clockLabel.y + clockLabel.height + 2
                        text: Qt.formatDateTime(bar.shell.clock.date, "dddd, MMMM d")
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        font.family: colors.fontFamily
                        font.pixelSize: 19
                        font.weight: Font.DemiBold
                        color: colors.primary
                        opacity: bar.detailsOpacity
                        visible: opacity > 0
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: bar.openPanel("calendar") }
                }
                Rectangle {
                    id: layoutChip
                    readonly property real compactX: bar.layoutLeft - pill.x
                    width: Math.ceil(layoutLabel.implicitWidth) + 16
                    height: 26
                    radius: 13
                    x: Math.round(compactX)
                    y: Math.round((bar.headerHeight - height) / 2)
                    color: colors.compactChipSurface
                    opacity: 1 - bar.detailsOpacity
                    visible: !bar.feedbackReveal && opacity > 0
                    Text {
                        id: layoutLabel
                        x: Math.round((parent.width - width) / 2)
                        y: Math.round((parent.height - height) / 2)
                        text: bar.shell.layoutLabel
                        font.family: colors.fontFamily
                        font.pixelSize: 15
                        font.weight: Font.Bold
                        color: colors.compactInk
                    }
                }
                ShellButton {
                    objectName: "pillAppearanceButton"
                    readonly property int expandedSize: 48
                    readonly property real compactX: bar.sideInset
                    readonly property real expandedX: bar.overviewControlLeft
                    x: Math.round(compactX + (expandedX - compactX) * bar.detailsOpacity)
                    y: Math.round(5 + 17 * bar.detailsOpacity)
                    width: Math.round(18 + (expandedSize - 18) * bar.detailsOpacity)
                    height: Math.round(32 + (expandedSize - 32) * bar.detailsOpacity)
                    radius: hovered || activeFocus ? 17 : height / 2
                    color: Qt.alpha(hovered || activeFocus ? colors.surfaceContainerHighest : colors.surfaceContainerHigh, bar.detailsOpacity)
                    opacity: bar.detailsOpacity
                    visible: !bar.feedbackReveal && opacity > 0
                    enabled: bar.popupOpen && opacity > 0.95 && bar.shell.appearance.available && !bar.shell.appearance.pending
                    theme: colors
                    hint: bar.shell.appearance.error || (bar.shell.appearance.dark ? "Switch to light style" : "Switch to dark style")
                    onClicked: bar.shell.appearance.toggle()
                    ShellIcon {
                        name: bar.shell.appearance.dark ? "moon" : "sun"
                        tint: colors.overviewInk
                        width: 22; height: 22
                        x: Math.round((parent.width - width) / 2)
                        y: Math.round((parent.height - height) / 2)
                        opacity: bar.detailsOpacity
                        visible: opacity > 0
                    }
                }
                ShellButton {
                    id: notificationButton
                    objectName: "pillNotificationIndicator"
                    readonly property int expandedSize: 48
                    readonly property real compactX: bar.feedbackReveal ? bar.sideInset : layoutChip.compactX + layoutChip.width + bar.notificationGap
                    readonly property real expandedX: bar.popupX + bar.popupWidth - bar.overviewInset - expandedSize - pill.x
                    x: Math.round(compactX + (expandedX - compactX) * bar.detailsOpacity)
                    y: Math.round(bar.privacyRightInset + (22 - bar.privacyRightInset) * bar.detailsOpacity)
                    width: Math.round(bar.notificationCompactWidth + (expandedSize - bar.notificationCompactWidth) * bar.detailsOpacity)
                    height: Math.round(bar.privacyButtonWidth + (expandedSize - bar.privacyButtonWidth) * bar.detailsOpacity)
                    radius: hovered || activeFocus ? 17 : height / 2
                    animateShape: bar.detailsOpacity === 0 || bar.detailsOpacity === 1
                    color: Qt.alpha(hovered || activeFocus ? colors.surfaceContainerHighest : colors.primaryContainer, bar.detailsOpacity)
                    opacity: bar.showNotificationIndicator ? 1 : bar.detailsOpacity
                    visible: opacity > 0
                    enabled: bar.showNotificationIndicator || (bar.popupOpen && opacity > 0.95)
                    theme: colors
                    hint: bar.notificationsMuted ? "Notifications muted" : "Notifications"
                    onClicked: bar.openPanel("notifications")
                    Rectangle {
                        anchors.fill: parent
                        radius: parent.radius
                        color: colors.compactChipSurface
                        opacity: bar.notificationsMuted ? 1 - bar.detailsOpacity : 0
                        visible: opacity > 0
                    }
                    ShellIcon {
                        name: "bell-off-solid"
                        tint: colors.compactInk
                        width: bar.privacyIconSize; height: bar.privacyIconSize
                        x: Math.round((parent.width - width) / 2)
                        y: Math.round((parent.height - height) / 2)
                        opacity: bar.notificationsMuted ? 1 - bar.detailsOpacity : 0
                        visible: opacity > 0
                    }
                    ShellIcon {
                        name: bar.notificationsMuted ? "bell-off" : "bell"
                        tint: colors.primaryContainerInk
                        width: 22; height: 22
                        x: Math.round((parent.width - width) / 2)
                        y: Math.round((parent.height - height) / 2)
                        opacity: bar.detailsOpacity
                        visible: opacity > 0
                    }
                    Rectangle {
                        id: notificationDot
                        objectName: "pillNotificationDot"
                        readonly property int expandedBadgeH: 24
                        readonly property int badgeH: Math.round(bar.privacyButtonWidth + (expandedBadgeH - bar.privacyButtonWidth) * bar.detailsOpacity)
                        width: Math.max(badgeH, Math.ceil(badgeLabel.implicitWidth) + 12)
                        height: badgeH
                        radius: badgeH / 2
                        x: Math.round((parent.width - width) / 2 + 16 * bar.detailsOpacity)
                        y: Math.round((parent.height - height) / 2 - 16 * bar.detailsOpacity)
                        color: bar.hasUnreadNotifications
                            ? (bar.detailsOpacity > 0.5 ? colors.tertiary : colors.primary)
                            : colors.compactChipSurface
                        border.width: bar.detailsOpacity > 0.5 ? 2 : 0
                        border.color: colors.surfaceContainer
                        opacity: bar.notificationsMuted ? bar.detailsOpacity : 1
                        visible: bar.hasNotifications && opacity > 0
                        Text {
                            id: badgeLabel
                            x: Math.round((parent.width - width) / 2)
                            y: Math.round((parent.height - height) / 2)
                            text: bar.notificationCount > 99 ? "99+" : String(bar.notificationCount)
                            textFormat: Text.PlainText
                            font.family: colors.fontFamily
                            font.pixelSize: Math.round(16 + (13 - 16) * bar.detailsOpacity)
                            font.weight: Font.Bold
                            font.features: colors.textFont.features
                            color: bar.hasUnreadNotifications
                                ? (bar.detailsOpacity > 0.5 ? colors.tertiaryInk : colors.primaryInk)
                                : colors.compactInk
                        }
                    }
                }
                ShellButton {
                    id: micButton
                    objectName: "pillMicrophoneIndicator"
                    readonly property int expandedSize: 48
                    readonly property real compactX: layoutChip.compactX + layoutChip.width + bar.notificationSpace + bar.privacyGap
                    readonly property real expandedX: notificationButton.expandedX - 10 - expandedSize
                    readonly property bool muted: bar.shell.audio.activeMicsMuted
                    readonly property color compactColor: muted ? colors.compactChipSurface : colors.tertiary
                    readonly property color expandedColor: muted
                        ? (hovered || activeFocus ? colors.surfaceContainerHighest : colors.surfaceContainerHigh)
                        : (hovered || activeFocus ? Qt.lighter(colors.tertiary, 1.06) : colors.tertiary)
                    x: Math.round(compactX + (expandedX - compactX) * bar.detailsOpacity)
                    y: Math.round(bar.privacyRightInset + (22 - bar.privacyRightInset) * bar.detailsOpacity)
                    width: Math.round(bar.privacyButtonWidth + (expandedSize - bar.privacyButtonWidth) * bar.detailsOpacity)
                    height: Math.round(bar.privacyButtonWidth + (expandedSize - bar.privacyButtonWidth) * bar.detailsOpacity)
                    radius: hovered || activeFocus ? 17 : height / 2
                    animateShape: bar.detailsOpacity === 0 || bar.detailsOpacity === 1
                    color: bar.mixColor(compactColor, expandedColor, bar.detailsOpacity)
                    visible: !bar.feedbackReveal && bar.shell.audio.micInUse
                    enabled: visible
                    theme: colors
                    hint: muted ? "Unmute microphone" : "Mute microphone"
                    onClicked: bar.shell.audio.toggleActiveMics()
                    ShellIcon {
                        name: micButton.muted ? "mic-off-solid" : "mic-solid"
                        tint: micButton.muted ? colors.compactInk : colors.tertiaryInk
                        width: bar.privacyIconSize; height: bar.privacyIconSize
                        x: Math.round((parent.width - width) / 2)
                        y: Math.round((parent.height - height) / 2)
                        opacity: 1 - bar.detailsOpacity
                        visible: opacity > 0
                    }
                    ShellIcon {
                        name: micButton.muted ? "mic-off" : "mic"
                        tint: micButton.muted ? colors.overviewInk : colors.tertiaryInk
                        width: 22; height: 22
                        x: Math.round((parent.width - width) / 2)
                        y: Math.round((parent.height - height) / 2)
                        opacity: bar.detailsOpacity
                        visible: opacity > 0
                    }
                }
                PillPrivacyButton {
                    objectName: "pillScreenSharingIndicator"
                    x: Math.round(layoutChip.compactX + layoutChip.width + bar.notificationSpace + bar.privacyGap
                        + (Number(bar.shell.audio.micInUse) + Number(bar.shell.camera.indicatorVisible)) * (bar.privacyButtonWidth + bar.privacyButtonSpacing))
                    y: bar.privacyRightInset
                    opacity: 1 - bar.detailsOpacity
                    visible: !bar.feedbackReveal && bar.shell.screenSharing && opacity > 0
                    enabled: visible && opacity > 0.5
                    theme: colors
                    width: bar.privacyButtonWidth; height: bar.privacyButtonWidth
                    iconSize: bar.privacyIconSize
                    badgeColor: colors.errorRole
                    iconTint: colors.errorInk
                    icon: "screen-share-solid"
                    hint: "Stop screen sharing"
                    onClicked: bar.shell.stopScreenSharing()
                }
                PillOverview {
                    id: overview
                    x: bar.overviewControlLeft; y: bar.overviewTop
                    width: Math.max(0, bar.popupWidth - 2 * bar.overviewInset)
                    height: implicitHeight
                    shell: bar.shell; theme: colors; spaces: bar.spaces
                    opacity: bar.detailsOpacity
                    enabled: bar.popupOpen && opacity > 0.95
                    onPanelRequested: name => bar.openPanel(name)
                    onTrayMenuRequested: (trayItem, trayAnchor) => {
                        const point = trayAnchor.mapToItem(bar.contentItem, 0, trayAnchor.height);
                        trayMenu.open(trayItem, bar, point.x, point.y, trayAnchor.width);
                    }
                }
                ShellButton {
                    id: cameraButton
                    objectName: "pillCameraIndicator"
                    readonly property bool compactShown: bar.shell.camera.indicatorVisible
                    readonly property bool active: bar.shell.camera.waytuberOn
                    readonly property bool live: bar.shell.camera.cameraLive
                    readonly property real morph: compactShown ? bar.detailsOpacity : 1
                    readonly property real compactX: layoutChip.compactX + layoutChip.width + bar.notificationSpace + bar.privacyGap
                        + (bar.shell.audio.micInUse ? bar.privacyButtonWidth + bar.privacyButtonSpacing : 0)
                    readonly property real expandedX: overview.x + overview.cameraSlotX
                    readonly property real expandedY: overview.y + overview.cameraSlotY
                    readonly property int expandedSize: colors.overviewControlSize
                    readonly property color compactColor: live ? colors.green : colors.compactChipSurface
                    readonly property color expandedColor: active ? colors.primary
                        : hovered || activeFocus ? Qt.lighter(colors.surfaceContainerHighest, 1.12)
                        : colors.surfaceContainerHighest
                    readonly property real expandedRadius: active ? colors.overviewControlRadius
                        : hovered || activeFocus ? 22 : expandedSize / 2
                    x: Math.round(compactX + (expandedX - compactX) * morph)
                    y: Math.round(bar.privacyRightInset + (expandedY - bar.privacyRightInset) * morph)
                    width: Math.round(bar.privacyButtonWidth + (expandedSize - bar.privacyButtonWidth) * morph)
                    height: Math.round(bar.privacyButtonWidth + (expandedSize - bar.privacyButtonWidth) * morph)
                    radius: bar.privacyButtonWidth / 2 + (expandedRadius - bar.privacyButtonWidth / 2) * morph
                    animateShape: bar.detailsOpacity === 0 || bar.detailsOpacity === 1
                    color: bar.mixColor(compactColor, expandedColor, morph)
                    opacity: compactShown ? 1 : bar.detailsOpacity
                    visible: !bar.feedbackReveal && opacity > 0
                    enabled: !bar.feedbackReveal && (compactShown || (bar.popupOpen && bar.detailsOpacity > 0.95))
                    theme: colors
                    selected: active
                    hint: bar.shell.camera.summary
                    onClicked: bar.openPanel("camera")
                    ShellIcon {
                        name: cameraButton.active ? "video-solid" : "video-off-solid"
                        tint: cameraButton.live ? colors.greenInk : colors.compactInk
                        width: bar.privacyIconSize; height: bar.privacyIconSize
                        x: Math.round((parent.width - width) / 2)
                        y: Math.round((parent.height - height) / 2)
                        opacity: cameraButton.compactShown ? 1 - bar.detailsOpacity : 0
                        visible: opacity > 0
                    }
                    ShellIcon {
                        name: cameraButton.active ? "video" : "video-off"
                        tint: cameraButton.active ? colors.primaryInk : colors.overviewInk
                        width: colors.overviewControlIconSize; height: colors.overviewControlIconSize
                        x: Math.round((parent.width - width) / 2)
                        y: Math.round((parent.height - height) / 2)
                        opacity: bar.detailsOpacity
                        visible: opacity > 0
                    }
                }
            }
            Item {
                id: panelLoader
                readonly property real inset: ["mixer", "power", "camera"].includes(bar.shownPanel) ? bar.overviewInset
                    : bar.shownPanel === "calendar" ? bar.calendarInset
                    : ["launcher", "portal", "credentials", "authentication"].includes(bar.shownPanel) ? 12 : 24
                readonly property real bottomInset: ["notifications", "calendar"].includes(bar.shownPanel) ? y : inset
                // Give these scroll views the full height. Their own margins
                // add the inset at the end of the scroll range.
                readonly property bool scrollsToBottom: ["launcher", "notifications", "calendar", "bluetooth", "vpn", "camera", "weather", "media", "mixer"].includes(bar.shownPanel)
                x: bar.launcherDragged ? inset : Math.round((bar.width - bar.paneWidth) / 2) - pill.x + inset
                y: ["mixer", "calendar", "power", "camera"].includes(bar.shownPanel) ? inset : ["launcher", "portal", "credentials", "authentication"].includes(bar.shownPanel) ? 8 : 16
                width: bar.paneWidth - inset * 2
                height: bar.paneHeight - y - (scrollsToBottom ? 0 : bottomInset)
                readonly property var item: bar.shownPanel ? paneSlots.itemAt(bar.paneNames.indexOf(bar.shownPanel))?.item || null : null
                Repeater {
                    id: paneSlots
                    model: bar.paneNames
                    Loader {
                        required property string modelData
                        anchors.fill: parent
                        active: !!bar.retained[modelData]
                        asynchronous: false
                        opacity: modelData === bar.shownPanel && (bar.shell.panel || bar.hiddenPanelVisible)
                            && pill.height > bar.headerHeight + 30 && (!asynchronous || status === Loader.Ready) ? 1 : 0
                        visible: opacity > 0
                        enabled: modelData === bar.shell.panel
                        // Fade the notification stack as one image so its back
                        // layers stay behind the front card during the fade.
                        layer.enabled: modelData === "notifications" && opacity > 0 && opacity < 1
                        Behavior on opacity {
                            // A view being replaced must disappear before its
                            // retained loader takes on the next view's size.
                            enabled: !bar.shell.panel || modelData === bar.shell.panel
                            NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                        }
                        sourceComponent: bar.componentFor(modelData)
                        onLoaded: { if (modelData === "portal") bar.portalPane = item; if (modelData === "credentials") bar.credentialPane = item; if (modelData === "authentication") bar.authenticationPane = item; if (modelData === bar.shell.panel && bar.paneHasSearch) { item.activate(); if (["portal", "credentials", "authentication"].includes(modelData)) Qt.callLater(() => bar.selectPanel(modelData)); } }
                    }
                }
            }

        }
        Keys.onEscapePressed: bar.handleEscape()
    }
    PillWing {
        id: workspaceWing; objectName: "workspaceWing"
        parent: header
        shell: bar.shell; theme: colors; spaces: bar.spaces; workspace: true
        showing: bar.workspaceFeedbackVisible
        visible: !bar.feedbackReveal && reveal > 0
        x: bar.sideInset; y: 0
    }
    PillWing {
        id: valueWing; objectName: "valueWing"
        readonly property real compactX: bar.feedbackReveal ? bar.sideInset + bar.notificationSpace
            : layoutChip.compactX + layoutChip.width + bar.compactRightSpace + bar.valueFeedbackGap
        // In the open overview the bar sits in the footer between the
        // workspace dots and the tray.
        readonly property real footerSpace: Math.max(0, overview.footerGapRight - overview.footerGapLeft)
        readonly property real expandedWidth: Math.min(180, footerSpace)
        readonly property real expandedX: overview.x + overview.footerGapLeft + (footerSpace - expandedWidth) / 2
        readonly property real expandedY: overview.y + overview.footerTop + (overview.footerHeight - height) / 2
        parent: header
        shell: bar.shell; theme: colors; spaces: bar.spaces
        showing: bar.valueFeedbackVisible
        visible: showing && reveal > 0
        width: Math.round(naturalWidth + (expandedWidth - naturalWidth) * bar.detailsOpacity)
        x: Math.round(compactX + (expandedX - compactX) * bar.detailsOpacity)
        y: Math.round(expandedY * bar.detailsOpacity)
    }
    Component {
        id: launcherComponent
        LauncherPane {
            shell: bar.shell; theme: colors
            scrollBottomPadding: panelLoader.bottomInset
            onDragStarted: (x, y) => bar.beginLauncherDrag(x, y)
            onDragMoved: (x, y) => bar.moveLauncherDrag(x, y)
            onDragFinished: bar.endLauncherDrag()
        }
    }
    Component { id: authenticationComponent; AuthenticationPane { shell: bar.shell; theme: colors } }
    Component { id: credentialComponent; CredentialPane { shell: bar.shell; theme: colors } }
    Component { id: portalComponent; PortalPane { shell: bar.shell; theme: colors } }
    Component {
        id: notificationsComponent
        NotificationCenter { shell: bar.shell; theme: colors; scrollBottomPadding: panelLoader.bottomInset }
    }
    Component {
        id: calendarComponent
        CalendarPane {
            shell: bar.shell; theme: colors
            heightBudget: bar.height - 24 - 2 * bar.calendarInset
            bottomMargin: panelLoader.bottomInset
            onDesiredWidthChanged: bar.calendarWidth = desiredWidth
            onImplicitHeightChanged: bar.calendarHeight = implicitHeight + 2 * bar.calendarInset
            Component.onCompleted: {
                bar.calendarWidth = desiredWidth;
                bar.calendarHeight = implicitHeight + 2 * bar.calendarInset;
            }
        }
    }
    Component {
        id: bluetoothComponent
        BluetoothMenu {
            shell: bar.shell; theme: colors
            scrollBottomPadding: panelLoader.bottomInset
            onImplicitHeightChanged: bar.bluetoothHeight = implicitHeight + 40
            Component.onCompleted: bar.bluetoothHeight = implicitHeight + 40
        }
    }
    Component {
        id: vpnComponent
        VpnMenu {
            shell: bar.shell; theme: colors
            scrollBottomPadding: panelLoader.bottomInset
            onImplicitHeightChanged: bar.vpnHeight = implicitHeight + 40
            Component.onCompleted: bar.vpnHeight = implicitHeight + 40
        }
    }
    Component {
        id: cameraComponent
        CameraMenu {
            shell: bar.shell; theme: colors
            bottomMargin: panelLoader.bottomInset
            onImplicitHeightChanged: bar.cameraHeight = Math.min(bar.height - 32, implicitHeight + 2 * bar.overviewInset)
            Component.onCompleted: bar.cameraHeight = Math.min(bar.height - 32, implicitHeight + 2 * bar.overviewInset)
        }
    }
    Component {
        id: weatherComponent
        WeatherPane {
            shell: bar.shell; theme: colors
            bottomMargin: panelLoader.bottomInset
            onImplicitHeightChanged: bar.weatherHeight = Math.max(164, implicitHeight + 40)
            Component.onCompleted: bar.weatherHeight = Math.max(164, implicitHeight + 40)
        }
    }
    Component {
        id: powerComponent
        PowerPane {
            shell: bar.shell; theme: colors
            onImplicitHeightChanged: bar.powerHeight = implicitHeight + 2 * bar.overviewInset
            Component.onCompleted: bar.powerHeight = implicitHeight + 2 * bar.overviewInset
        }
    }
    Component {
        id: mediaComponent
        MediaPane {
            shell: bar.shell; theme: colors
            bottomMargin: panelLoader.bottomInset
            onImplicitHeightChanged: bar.mediaHeight = implicitHeight + 40
            Component.onCompleted: bar.mediaHeight = implicitHeight + 40
        }
    }
    Component {
        id: mixerComponent
        MixerPane {
            shell: bar.shell; theme: colors
            bottomMargin: panelLoader.bottomInset
            onImplicitHeightChanged: bar.mixerHeight = implicitHeight + 2 * bar.overviewInset
            Component.onCompleted: bar.mixerHeight = implicitHeight + 2 * bar.overviewInset
        }
    }
    Component {
        id: statsComponent
        StatsPane {
            shell: bar.shell; theme: colors
            onImplicitHeightChanged: bar.systemHeight = implicitHeight + 40
            Component.onCompleted: bar.systemHeight = implicitHeight + 40
        }
    }
}
