import QtQuick

Rectangle {
    id: root
    required property var theme
    property var glassStops: null
    property bool frameOnly: false
    property real resolutionScale: 1
    property var panelGradient: null
    property real overviewBlend: 0
    property color rimColor: theme.overviewRim
    property color highlightColor: theme.overviewHighlight
    property bool highlightInsideRim: true

    color: frameOnly ? "transparent"
        : glassStops && glassStops.length > 0 ? glassStops[0][1]
        : theme.sheetSurface
}
