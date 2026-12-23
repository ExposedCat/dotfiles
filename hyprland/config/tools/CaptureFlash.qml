import QtQuick
import QtQuick.Shapes
import QtQuick.Effects

Item {
    id: root
    PillTheme { id: theme }
    required property var controller
    required property var screen
    readonly property var rect: controller.flashRect
    readonly property real localX: rect.x - (screen ? screen.x : 0)
    readonly property real localY: rect.y - (screen ? screen.y : 0)
    readonly property real localW: rect.width
    readonly property real localH: rect.height
    readonly property bool intersects: localW > 0 && localH > 0 && !!screen
        && localX < screen.width && localY < screen.height
        && localX + localW > 0 && localY + localH > 0
    property bool animating: false
    property real phase: 0

    function smoothstep(edge0, edge1, x) {
        const u = Math.max(0, Math.min(1, (x - edge0) / (edge1 - edge0)));
        return u * u * (3 - 2 * u);
    }

    readonly property real envelope: {
        const t = Math.max(0, Math.min(1, phase));
        const fadeIn = smoothstep(0.0, 0.16, t);
        const fadeOut = Math.pow(1 - smoothstep(0.32, 1.0, t), 1.6);
        return fadeIn * fadeOut;
    }
    readonly property real sheen: {
        const t = Math.max(0, Math.min(1, phase));
        const eased = 0.5 - 0.5 * Math.cos(Math.PI * t);
        return -0.15 + 1.30 * eased;
    }

    anchors.fill: parent
    visible: animating && intersects && !controller.opening && !controller.active

    Connections {
        target: controller
        function onFlashSequenceChanged() {
            if (!root.intersects) return;
            sweep.stop();
            root.phase = 0;
            root.animating = true;
            sweep.start();
        }
        function onOpeningChanged() {
            if (controller.opening) {
                sweep.stop();
                root.animating = false;
                root.phase = 0;
            }
        }
    }

    NumberAnimation {
        id: sweep
        target: root
        property: "phase"
        from: 0
        to: 1
        duration: 520
        easing.type: Easing.Linear
        onStopped: {
            if (root.phase >= 0.999) root.animating = false;
        }
    }

    component PerimeterRing: Shape {
        id: ring
        required property real thickness
        required property real x0
        required property real y0
        required property real x1
        required property real y1
        required property real radius
        required property real p0
        required property real p1
        required property real p2
        required property color baseColor
        required property color shoulderColor
        required property color crestColor

        readonly property real ro: Math.max(0, Math.min(radius, (x1 - x0) / 2, (y1 - y0) / 2))
        readonly property real ix0: x0 + thickness
        readonly property real iy0: y0 + thickness
        readonly property real ix1: Math.max(ix0 + 1, x1 - thickness)
        readonly property real iy1: Math.max(iy0 + 1, y1 - thickness)
        readonly property real ri: Math.max(0, Math.min(ro - thickness, (ix1 - ix0) / 2, (iy1 - iy0) / 2))

        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeWidth: -1
            strokeColor: "transparent"
            fillRule: ShapePath.OddEvenFill
            fillGradient: LinearGradient {
                x1: ring.x0; y1: ring.y0
                x2: ring.x1; y2: ring.y1
                GradientStop { position: 0.0; color: ring.baseColor }
                GradientStop { position: ring.p0; color: ring.shoulderColor }
                GradientStop { position: ring.p1; color: ring.crestColor }
                GradientStop { position: ring.p2; color: ring.shoulderColor }
                GradientStop { position: 1.0; color: ring.baseColor }
            }
            startX: ring.x0 + ring.ro; startY: ring.y0
            PathLine { x: ring.x1 - ring.ro; y: ring.y0 }
            PathArc { x: ring.x1; y: ring.y0 + ring.ro; radiusX: ring.ro; radiusY: ring.ro }
            PathLine { x: ring.x1; y: ring.y1 - ring.ro }
            PathArc { x: ring.x1 - ring.ro; y: ring.y1; radiusX: ring.ro; radiusY: ring.ro }
            PathLine { x: ring.x0 + ring.ro; y: ring.y1 }
            PathArc { x: ring.x0; y: ring.y1 - ring.ro; radiusX: ring.ro; radiusY: ring.ro }
            PathLine { x: ring.x0; y: ring.y0 + ring.ro }
            PathArc { x: ring.x0 + ring.ro; y: ring.y0; radiusX: ring.ro; radiusY: ring.ro }
            PathMove { x: ring.ix0 + ring.ri; y: ring.iy0 }
            PathLine { x: ring.ix1 - ring.ri; y: ring.iy0 }
            PathArc { x: ring.ix1; y: ring.iy0 + ring.ri; radiusX: ring.ri; radiusY: ring.ri }
            PathLine { x: ring.ix1; y: ring.iy1 - ring.ri }
            PathArc { x: ring.ix1 - ring.ri; y: ring.iy1; radiusX: ring.ri; radiusY: ring.ri }
            PathLine { x: ring.ix0 + ring.ri; y: ring.iy1 }
            PathArc { x: ring.ix0; y: ring.iy1 - ring.ri; radiusX: ring.ri; radiusY: ring.ri }
            PathLine { x: ring.ix0; y: ring.iy0 + ring.ri }
            PathArc { x: ring.ix0 + ring.ri; y: ring.iy0; radiusX: ring.ri; radiusY: ring.ri }
        }
    }

    Item {
        id: frame
        readonly property real glowPad: 28
        readonly property real rw: Math.round(root.localW)
        readonly property real rh: Math.round(root.localH)
        readonly property real radius: Math.min(root.rect.radius || 0, rw / 2, rh / 2)
        readonly property real x0: glowPad
        readonly property real y0: glowPad
        readonly property real x1: glowPad + rw
        readonly property real y1: glowPad + rh

        readonly property real bandHalf: 0.24
        readonly property real p0: Math.max(0.001, Math.min(0.997, root.sheen - bandHalf))
        readonly property real p1: Math.max(p0 + 0.001, Math.min(0.998, root.sheen))
        readonly property real p2: Math.max(p1 + 0.001, Math.min(0.999, root.sheen + bandHalf))

        x: Math.round(root.localX) - glowPad
        y: Math.round(root.localY) - glowPad
        width: rw + 2 * glowPad
        height: rh + 2 * glowPad

        PerimeterRing {
            anchors.fill: parent
            opacity: 0.88 * root.envelope
            thickness: 8 + 6 * root.envelope
            x0: frame.x0; y0: frame.y0; x1: frame.x1; y1: frame.y1
            radius: frame.radius
            p0: frame.p0; p1: frame.p1; p2: frame.p2
            baseColor: Qt.alpha(theme.secondaryRole, 0.72)
            shoulderColor: Qt.alpha(theme.primary, 0.94)
            crestColor: "#fffcf8f7"
            layer.enabled: root.animating
            layer.textureSize: Qt.size(
                Math.max(16, Math.min(1280, Math.round(width / 2))),
                Math.max(16, Math.min(720, Math.round(height / 2)))
            )
            layer.effect: MultiEffect {
                blurEnabled: true
                blur: 0.94
                blurMax: 32
                autoPaddingEnabled: false
            }
        }
    }
}
