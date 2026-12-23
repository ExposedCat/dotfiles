import QtQuick
import QtQuick.Shapes

Item {
    id: root
    property string variant: "cookie8"
    property color color: "#f0cfa8"

    readonly property string svgPath: variant === "sunny12"
        ? "M50 3 C57 3 61 11 68 10 C75 9 81 15 80 22 C79 29 87 33 89 40 C91 47 97 50 97 50 C97 50 91 53 89 60 C87 67 79 71 80 78 C81 85 75 91 68 90 C61 89 57 97 50 97 C43 97 39 89 32 90 C25 91 19 85 20 78 C21 71 13 67 11 60 C9 53 3 50 3 50 C3 50 9 47 11 40 C13 33 21 29 20 22 C19 15 25 9 32 10 C39 11 43 3 50 3 Z"
        : "M50 2 C61 2 67 11 76 12 C85 13 87 15 88 24 C89 33 98 39 98 50 C98 61 89 67 88 76 C87 85 85 87 76 88 C67 89 61 98 50 98 C39 98 33 89 24 88 C15 87 13 85 12 76 C11 67 2 61 2 50 C2 39 11 33 12 24 C13 15 15 13 24 12 C33 11 39 2 50 2 Z"

    Shape {
        width: 100; height: 100
        preferredRendererType: Shape.CurveRenderer
        transform: Scale { xScale: root.width / 100; yScale: root.height / 100 }
        ShapePath {
            strokeWidth: -1
            fillColor: root.color
            PathSvg { path: root.svgPath }
        }
    }
}
