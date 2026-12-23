import QtQuick
import QtQuick.Layouts
import Quickshell.Services.SystemTray

Item {
    id: root
    required property var shell
    required property var theme
    required property var spaces
    signal panelRequested(string name)
    signal trayMenuRequested(var trayItem, Item trayAnchor)

    readonly property real actionsHeight: controlGrid.implicitHeight
    readonly property int gap: theme.overviewGap
    readonly property int footerSpacing: 14
    readonly property int footerHeight: 38
    readonly property int controlSize: theme.overviewControlSize
    readonly property int trayIconWidth: 38
    implicitWidth: Math.max(520, workspaceWidget.implicitWidth + gap + controlGrid.width + 92)
    readonly property real footerTop: actionsHeight + (mediaStrip.player ? gap + mediaStrip.height : 0) + footerSpacing
    implicitHeight: footerTop + footerHeight
    readonly property real footerGapLeft: workspaceWidget.x + workspaceWidget.width + gap
    readonly property real footerGapRight: trayStrip.x - gap

    ShellButton {
        id: weatherTile
        objectName: "pillWeatherButton"
        theme: root.theme
        width: Math.max(0, controlGrid.x - root.gap)
        height: root.actionsHeight
        radius: hovered ? 24 : root.theme.overviewTileRadius
        color: root.theme.tertiaryContainer
        hint: root.shell.weather.summary
        onClicked: root.panelRequested("weather")

        Column {
            anchors { left: parent.left; right: parent.right; margins: 16; verticalCenter: parent.verticalCenter }
            spacing: 6

            Item {
                width: parent.width; height: Math.max(city.implicitHeight, arrowPill.height)
                Text {
                    id: city
                    anchors { left: parent.left; right: arrowPill.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                    text: root.shell.weather.location?.name || "Weather"
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: root.theme.fontFamily
                    font.weight: Font.Bold
                    font.pixelSize: 20
                    color: root.theme.tertiaryContainerInk
                }
                Rectangle {
                    id: arrowPill
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    width: 30; height: 30; radius: 15
                    color: Qt.alpha(root.theme.tertiaryContainerInk, weatherTile.hovered ? 0.18 : 0.10)
                    ShellIcon {
                        anchors.centerIn: parent
                        width: 17; height: 17
                        name: "arrow-up-right"
                        tint: root.theme.tertiaryContainerInk
                    }
                }
            }

            RowLayout {
                width: parent.width
                height: Math.max(50, implicitHeight)
                spacing: 10
                Item {
                    readonly property var badge: root.theme.weatherBadgeStyle(root.shell.weather.day.symbol)
                    Layout.preferredWidth: 50; Layout.preferredHeight: 50
                    ExpressiveShape {
                        anchors.fill: parent
                        variant: parent.badge.shape
                        color: parent.badge.fill
                        rotation: weatherTile.hovered ? (parent.badge.radial ? 20 : 0) : 0
                        scale: weatherTile.hovered && !parent.badge.radial ? 1.07 : 1
                        Behavior on rotation { NumberAnimation { duration: 360; easing.type: Easing.OutBack } }
                        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
                    }
                    ShellIcon {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: Math.round(parent.height * parent.badge.offsetY)
                        width: 24; height: 24
                        name: root.shell.weather.day.symbol
                        tint: parent.badge.ink
                    }
                }
                Text {
                    Layout.alignment: Qt.AlignBaseline
                    visible: !!root.shell.weather.current
                    text: Number.isFinite(root.shell.weather.current?.temperature_2m)
                        ? root.shell.weather.rounded(root.shell.weather.current.temperature_2m, "°")
                        : "—"
                    textFormat: Text.PlainText
                    font.family: root.theme.fontFamily
                    font.features: root.theme.textFont.features
                    font.weight: Font.ExtraBold
                    font.pixelSize: 48
                    font.letterSpacing: -1.6
                    color: root.theme.tertiaryContainerInk
                }
                Text {
                    readonly property real apparent: root.shell.weather.current?.apparent_temperature ?? NaN
                    Layout.alignment: Qt.AlignBaseline
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: Number.isFinite(apparent)
                    text: visible ? "Feels " + root.shell.weather.rounded(apparent, "°") : ""
                    Accessible.name: visible ? text : ""
                    elide: Text.ElideRight
                    font.family: root.theme.fontFamily
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                    font.features: root.theme.textFont.features
                    color: Qt.alpha(root.theme.tertiaryContainerInk, 0.8)
                }
            }

            Text {
                width: parent.width
                text: root.shell.weather.current ? root.shell.weather.day.label
                    : root.shell.weather.location ? root.shell.weather.summary : "Set location"
                elide: Text.ElideRight
                font.family: root.theme.fontFamily
                font.pixelSize: 19
                font.weight: Font.Medium
                color: Qt.alpha(root.theme.tertiaryContainerInk, 0.86)
            }
        }
    }

    component Control: PillControl {
        theme: root.theme
        width: root.controlSize; height: root.controlSize
    }

    Grid {
        id: controlGrid
        objectName: "pillControlButtons"
        anchors.right: parent.right
        columns: 3; spacing: root.theme.overviewControlGap
        width: columns * root.controlSize + (columns - 1) * spacing

        Control {
            objectName: "pillVpnButton"
            icon: root.shell.vpn.active ? "shield-check" : "shield-lock"
            selected: root.shell.vpn.active
            hint: root.shell.vpn.active ? "VPN (" + root.shell.vpn.activeNames.join(", ") + ")" : "VPN"
            onClicked: root.panelRequested("vpn")
        }
        Control {
            icon: root.shell.audio.muted ? "volume-x" : "volume-2"
            hint: "Sound"; onClicked: root.panelRequested("mixer")
            onScrolled: delta => root.shell.audio.adjust(delta > 0 ? 0.05 : -0.05)
        }
        Control { icon: "activity"; hint: "System statistics"; onClicked: root.panelRequested("system") }
        Control { icon: "ethernet-port"; hint: "Network"; onClicked: root.panelRequested("ethernet") }
        Control {
            objectName: "pillBluetoothButton"
            icon: root.shell.bluetooth.enabled ? "bluetooth" : "bluetooth-off"
            selected: root.shell.bluetooth.enabled
            hint: "Bluetooth"; onClicked: root.panelRequested("bluetooth")
        }
        Control { icon: "power"; hint: "Power"; danger: true; onClicked: root.panelRequested("power") }
        Control {
            objectName: "pillOverviewMicrophone"
            visible: root.shell.audio.micInUse
            icon: root.shell.audio.activeMicsMuted ? "mic-off" : "mic"
            selected: !root.shell.audio.activeMicsMuted
            hint: root.shell.audio.activeMicsMuted ? "Unmute microphone" : "Mute microphone"
            onClicked: root.shell.audio.toggleActiveMics()
        }
        Control {
            objectName: "pillOverviewCamera"
            visible: root.shell.camera.indicatorVisible
            icon: root.shell.camera.cameraInUse || root.shell.camera.waytuberEnabled ? "video" : "video-off"
            selected: root.shell.camera.cameraInUse || root.shell.camera.waytuberEnabled
            hint: root.shell.camera.summary
            onClicked: root.panelRequested("camera")
        }
        Control {
            objectName: "pillOverviewScreenSharing"
            visible: root.shell.screenSharing
            selected: true
            icon: "screen-share"; hint: "Stop screen sharing"
            onClicked: root.shell.stopScreenSharing()
        }
    }

    MediaStrip {
        id: mediaStrip
        objectName: "pillMediaStrip"
        y: root.actionsHeight + root.gap
        width: root.width; height: implicitHeight
        visible: !!player
        shell: root.shell; theme: root.theme; player: root.shell.media.player
        showPlayerList: root.shell.media.players.length > 1
        onPlayerListRequested: root.panelRequested("media")
    }

    WorkspaceDots {
        id: workspaceWidget
        x: 2; y: root.footerTop
        height: root.footerHeight
        dot: 10; activeWidth: 34; gap: 10
        shell: root.shell; theme: root.theme; spaces: root.spaces; floating: true
    }

    Flickable {
        id: trayStrip
        anchors { right: parent.right; rightMargin: 2 }
        y: root.footerTop
        width: Math.min(trayIcons.implicitWidth, controlGrid.width)
        height: root.footerHeight
        contentWidth: trayIcons.implicitWidth; contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        acceptedButtons: Qt.LeftButton
        interactive: contentWidth > width
        clip: true
        Row {
            id: trayIcons
            height: root.footerHeight; spacing: 5
            Repeater {
                model: root.shell.fixture ? [] : SystemTray.items
                Item {
                    id: tray
                    required property var modelData
                    implicitWidth: root.trayIconWidth; implicitHeight: root.footerHeight
                    Rectangle {
                        anchors.centerIn: parent
                        width: 36; height: 36; radius: 18
                        color: trayPointer.containsMouse ? root.theme.surfaceContainerHighest : root.theme.surfaceContainerHigh
                        Behavior on color { ColorAnimation { duration: 140 } }
                    }
                    Image {
                        anchors.centerIn: parent
                        width: 20; height: 20; sourceSize.width: 20; sourceSize.height: 20
                        source: tray.modelData.icon
                    }
                    MouseArea {
                        id: trayPointer
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                        onClicked: event => {
                            if (event.button === Qt.RightButton || tray.modelData.onlyMenu)
                                root.trayMenuRequested(tray.modelData, tray);
                            else if (event.button === Qt.MiddleButton) tray.modelData.secondaryActivate();
                            else tray.modelData.activate();
                        }
                        onWheel: event => tray.modelData.scroll(event.angleDelta.y, false)
                    }
                }
            }
        }
    }
}
