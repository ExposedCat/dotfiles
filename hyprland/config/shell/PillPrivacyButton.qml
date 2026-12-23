import QtQuick

ShellButton {
    property color badgeColor: theme.compactChipSurface
    implicitWidth: 30
    implicitHeight: 30
    radius: Math.min(width, height) / 2
    iconSize: 18
    color: badgeColor
}
