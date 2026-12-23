import QtQuick
import QtQuick.Shapes

PillSlider {
    id: root
    objectName: "mediaSeek"
    property real pendingPosition: NaN
    property string trackKey: ""
    property string pressedTrack: ""
    property bool playing: false
    property real wavePhase: 0
    property real waveAmplitude: playing ? 3.2 : 0
    signal seekRequested(real position)
    Accessible.name: "Playback position"
    activeColor: "#e8c6d2"
    trackColor: "#3df5ebf0"
    implicitHeight: 22

    Behavior on waveAmplitude { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

    FrameAnimation {
        running: root.visible && (root.playing || root.waveAmplitude > 0.05)
        onTriggered: root.wavePhase = (root.wavePhase + frameTime * 4.2) % (Math.PI * 2)
    }

    onMoved: {
        if (pressed) pendingPosition = value;
        else seekRequested(value);
    }
    onPressedChanged: {
        if (pressed) {
            pressedTrack = trackKey;
        } else if (Number.isFinite(pendingPosition)) {
            const position = pendingPosition;
            pendingPosition = NaN;
            if (pressedTrack === trackKey) seekRequested(position);
        }
    }

    background: Item {
        id: trackBox
        x: root.leftPadding; width: root.availableWidth
        y: root.topPadding; height: root.availableHeight
        readonly property real center: root.visualPosition * (width - root.handle.width) + root.handle.width / 2
        readonly property real midY: height / 2
        readonly property real activeEnd: Math.max(0, center - 7)
        readonly property real inactiveStart: Math.min(width, center + 7)
        readonly property var wavePoints: {
            const end = activeEnd;
            const amp = root.waveAmplitude;
            const phase = root.wavePhase;
            const cy = midY;
            if (end < 2) return [];
            if (amp < 0.08) return [Qt.point(2, cy), Qt.point(end, cy)];
            const pts = [];
            const step = 3;
            for (let x = 2; x <= end; x += step)
                pts.push(Qt.point(x, cy + Math.sin(x * 0.23 - phase) * amp));
            if (pts.length === 0 || pts[pts.length - 1].x < end)
                pts.push(Qt.point(end, cy + Math.sin(end * 0.23 - phase) * amp));
            return pts;
        }

        Rectangle {
            x: trackBox.inactiveStart
            y: trackBox.midY - 2
            width: Math.max(0, trackBox.width - trackBox.inactiveStart)
            height: 4
            radius: 2
            color: root.trackColor
            visible: width > 1
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            visible: trackBox.wavePoints.length > 1
            ShapePath {
                strokeColor: root.activeColor
                strokeWidth: 4
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                fillColor: "transparent"
                PathPolyline { path: trackBox.wavePoints }
            }
        }
    }

    handle: Rectangle {
        x: root.leftPadding + root.visualPosition * (root.availableWidth - width)
        y: root.topPadding + (root.availableHeight - height) / 2
        width: 4
        height: 16
        radius: 2
        color: root.activeColor
    }
}
