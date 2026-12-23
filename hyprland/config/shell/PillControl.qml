import QtQuick

ShellButton {
    property int preferredIconSize: theme.overviewControlIconSize
    readonly property bool highlighted: hovered || activeFocus

    implicitWidth: theme.overviewControlSize
    implicitHeight: implicitWidth
    radius: selected || danger ? theme.overviewControlRadius
        : highlighted ? 22 : Math.min(width, height) / 2
    iconSize: Math.min(preferredIconSize, Math.max(0, width - 14))
    iconTint: selected ? theme.primaryInk
        : danger ? (highlighted ? theme.errorInk : theme.errorContainerInk)
        : theme.overviewInk
    color: selected ? theme.primary
        : danger ? (highlighted ? theme.errorRole : theme.errorContainer)
        : highlighted ? Qt.lighter(theme.surfaceContainerHighest, 1.12)
        : theme.surfaceContainerHighest
}
