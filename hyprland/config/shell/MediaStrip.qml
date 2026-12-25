import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell.Widgets

Rectangle {
    id: root
    required property var shell
    required property var theme
    required property var player
    property bool showPlayerList: false
    signal playerListRequested()
    readonly property bool playing: shell.media.isPlaying(player)
    readonly property real duration: Math.max(0, player?.length || 0)
    readonly property int coverSize: width < 372 ? 56 : 74
    readonly property int padding: 12
    Accessible.name: player?.identity || "Media player"
    implicitHeight: Math.max(coverSize, body.implicitHeight) + 2 * padding
    radius: theme.overviewTileRadius
    color: theme.secondaryContainer

    RowLayout {
        anchors { fill: parent; margins: root.padding; rightMargin: 14 }
        spacing: root.coverSize === 74 ? 14 : 10

        Item {
            Layout.preferredWidth: root.coverSize; Layout.preferredHeight: root.coverSize
            Layout.alignment: Qt.AlignVCenter

            Item {
                id: artContent
                anchors.fill: parent
                visible: !root.playing
                ClippingRectangle {
                    anchors.fill: parent
                    radius: 18
                    color: root.theme.primaryContainer
                    Image {
                        id: squareArt
                        anchors.fill: parent
                        source: root.visible ? root.player?.trackArtUrl || "" : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: 2 * root.coverSize; sourceSize.height: 2 * root.coverSize
                        visible: status === Image.Ready
                    }
                    ShellIcon { anchors.centerIn: parent; name: "music"; tint: root.theme.primaryContainerInk; width: 26; height: 26; visible: !squareArt.visible }
                }
            }

            Item {
                id: scallopedWrap
                anchors.fill: parent
                visible: root.playing

                RotationAnimator on rotation {
                    from: 0; to: 360
                    duration: 18000
                    loops: Animation.Infinite
                    running: root.visible && root.playing
                }

                Item {
                    id: cookieMask
                    anchors.fill: parent
                    layer.enabled: true
                    visible: false
                    ExpressiveShape {
                        anchors.fill: parent
                        variant: "cookie8"
                        color: "#ffffff"
                    }
                }

                Item {
                    id: artSource
                    anchors.fill: parent
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        maskEnabled: true
                        maskSource: cookieMask
                    }
                    Rectangle {
                        anchors.fill: parent
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: root.theme.primaryContainer }
                            GradientStop { position: 1; color: root.theme.errorContainer }
                        }
                    }
                    Image {
                        id: art
                        anchors.fill: parent
                        source: root.visible ? root.player?.trackArtUrl || "" : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: 2 * root.coverSize; sourceSize.height: 2 * root.coverSize
                        visible: status === Image.Ready
                    }
                }
            }
            ShellIcon {
                anchors.centerIn: parent
                name: "music"
                tint: root.theme.primaryContainerInk
                width: 26; height: 26
                visible: root.playing && !art.visible
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                enabled: !!root.player?.canTogglePlaying
                onClicked: root.shell.media.action(root.player, "toggle")
            }
        }

        ColumnLayout {
            id: body
            Layout.fillWidth: true; Layout.minimumWidth: 0; Layout.alignment: Qt.AlignVCenter
            spacing: 6

            RowLayout {
                Layout.fillWidth: true; spacing: 8
                ColumnLayout {
                    Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 1
                    Text {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        text: root.player?.trackTitle || root.player?.identity || ""
                        textFormat: Text.PlainText; elide: Text.ElideRight
                        font.family: root.theme.fontFamily
                        font.pixelSize: 20
                        font.weight: Font.Bold
                        color: root.theme.secondaryContainerInk
                    }
                    Text {
                        Layout.fillWidth: true; Layout.minimumWidth: 0
                        text: root.player?.trackArtist || (root.player?.trackTitle ? root.player?.identity || "" : "")
                        visible: text.length > 0
                        textFormat: Text.PlainText; elide: Text.ElideRight
                        font.family: root.theme.fontFamily
                        font.pixelSize: 17
                        font.weight: Font.Medium
                        color: Qt.alpha(root.theme.secondaryContainerInk, 0.78)
                    }
                }
                Row {
                    spacing: 4
                    Transport {
                        icon: "skip-back"; hint: "Previous track"
                        visible: !!root.player?.canGoPrevious
                        onClicked: root.shell.media.action(root.player, "previous")
                    }
                    ShellButton {
                        id: playPause
                        theme: root.theme
                        width: root.playing ? 48 : 40; height: 40
                        radius: root.playing ? 14 : 20
                        iconSize: 20
                        icon: root.playing ? "pause" : "play"
                        hint: (root.playing ? "Pause " : "Play ") + (root.player?.identity || "media")
                        selected: root.playing
                        enabled: !!root.player?.canTogglePlaying
                        iconTint: root.theme.secondaryInk
                        color: root.theme.secondaryRole
                        Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutBack; easing.overshoot: 1.15 } }
                        onClicked: root.shell.media.action(root.player, "toggle")
                    }
                    Transport {
                        icon: "skip-forward"; hint: "Next track"
                        visible: !!root.player?.canGoNext
                        onClicked: root.shell.media.action(root.player, "next")
                    }
                    Transport {
                        visible: root.showPlayerList
                        icon: "layers"; hint: "Show all media players"
                        onClicked: root.playerListRequested()
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true; spacing: 8
                visible: root.duration > 0
                Text {
                    text: root.shell.media.time(seek.value)
                    color: Qt.alpha(root.theme.secondaryContainerInk, 0.8)
                    font.family: root.theme.fontFamily
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                    font.features: root.theme.textFont.features
                }
                MediaSeekSlider {
                    id: seek
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    playing: root.playing
                    activeColor: root.theme.secondaryRole
                    trackColor: Qt.alpha(root.theme.secondaryContainerInk, 0.24)
                    trackKey: [root.player?.dbusName, root.player?.trackTitle, root.player?.trackArtist].join("\n")
                    to: Math.max(1, root.duration)
                    backendValue: Math.min(to, root.shell.media.positionOf(root.player))
                    enabled: !!root.player?.canSeek && root.duration > 0
                    onSeekRequested: position => root.shell.media.action(root.player, "seek", position)
                }
                Text {
                    text: root.shell.media.time(root.duration)
                    color: Qt.alpha(root.theme.secondaryContainerInk, 0.8)
                    font.family: root.theme.fontFamily
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                    font.features: root.theme.textFont.features
                }
            }
        }
    }

    component Transport: ShellButton {
        anchors.verticalCenter: parent.verticalCenter
        theme: root.theme
        width: 34; height: 34
        radius: 17; iconSize: 18
        iconTint: root.theme.secondaryContainerInk
        color: Qt.alpha(root.theme.secondaryContainerInk, hovered || activeFocus ? 0.14 : 0)
    }
}
