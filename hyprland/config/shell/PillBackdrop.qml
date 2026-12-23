import QtQuick
import QtQuick.Effects

Item {
    id: root
    required property var theme
    required property real compactHeight
    required property real compactRadius
    required property real frameRadius
    property var panelGradient: null
    property real overviewBlend: 0
    property bool resizing: false
    property real targetArea: 0
    property bool liquid: false
    readonly property bool compact: !panelGradient && height <= compactHeight
    readonly property real expandedOpacity: panelGradient ? 1 : overviewBlend
    enabled: false

    RectangularShadow {
        anchors.fill: parent
        radius: root.frameRadius
        blur: 36
        offset: Qt.vector2d(0, 12)
        color: root.theme.overviewShadow
        opacity: root.compact ? 0 : root.expandedOpacity
        visible: opacity > 0
    }

    PillOverviewSurface {
        anchors.fill: parent
        theme: root.theme
        radius: root.compact ? root.compactRadius : root.compactRadius + (root.frameRadius - root.compactRadius) * root.expandedOpacity
        glassStops: root.compact ? root.theme.compactGlassStops : null
        panelGradient: root.panelGradient
        overviewBlend: root.overviewBlend
        opacity: root.compact ? (root.liquid ? 0 : 1) : 1
        visible: opacity > 0
        Behavior on color { ColorAnimation { duration: 180; easing.type: Easing.OutCubic } }
    }
}
