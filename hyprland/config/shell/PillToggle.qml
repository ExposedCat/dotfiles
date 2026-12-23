import QtQuick

ShellButton {
    id: root
    implicitHeight: 38
    radius: selected ? 14 : height / 2
    iconTint: selected ? theme.primaryInk : theme.overviewInk
    textTint: selected ? theme.primaryInk : theme.overviewInk
    color: selected ? theme.primary
        : hovered || activeFocus ? theme.surfaceContainerHighest
        : theme.surfaceContainerHigh
    Accessible.checkable: true
    Accessible.checked: selected
}
