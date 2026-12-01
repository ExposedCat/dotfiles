import QtQuick

HoverHandler {
    // The shape stays on the last control only while the pointer is inside
    // this band, so leaving it upward or downward drops the shape alike.
    property real holdTop: 0
    property real holdHeight: parent?.height ?? 0
    readonly property bool holding: hovered && point.position.y >= holdTop && point.position.y < holdHeight
}
