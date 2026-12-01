import QtQuick
import QtQuick.Shapes
import QtQuick.Effects

// Ferrofluid pill. While music plays, the compact pill itself is drawn here as
// one shape, so its glass and top highlight follow the moving surface instead
// of sitting on top of it. Soft bumps rise from the top and bottom edges like
// a spectrum analyser: bass in the middle, treble toward the ends, the left
// half following the left channel and the right half the right. Each bump
// jumps up with its band and sinks back slowly, like the bars on a stereo, and
// every kick pushes the bumps further. Neighbouring bumps share their readings
// so each edge moves as a smooth wave, and every bump gets a slightly
// different place, height and spring and drifts gently, so the pill looks
// alive without turning ragged. The round ends stay still, and the top edge
// rises only as far as the gap above the pill allows.
Shape {
    id: root
    required property var theme
    required property var levels
    required property real pillWidth
    required property real pillHeight
    property bool active: false
    // Free space above the pill, so the top bumps stay on screen.
    property real headroom: 8
    readonly property real reach: 24
    readonly property real rimWidth: 1.25
    // Bumps per edge, and their average pitch in pixels.
    readonly property int bumpCount: 6
    readonly property real bumpSpacing: Math.max(1, (pillWidth - pillHeight) / bumpCount)
    // Bump height at a full band level, and how fast a bump's band reading
    // falls back, in pixels and pixels per second.
    readonly property real bandHeight: 11
    readonly property real bandFall: 16
    // Band readings below this share of the range leave the pill flat, so
    // quiet passages do not keep it faintly deformed.
    readonly property real bandFloor: 0.3
    // Outline sampling step along the edge, in pixels.
    readonly property real sampleStep: 2
    property real clock: 0
    property real strength: active ? 1 : 0
    Behavior on strength { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
    // Damped springs per side for a gentle swell of both edges on each kick.
    property real leftSwell: 0
    property real rightSwell: 0
    property real leftVelocity: 0
    property real rightVelocity: 0
    // Per bump: edge, home x and how it wanders, current x, band position,
    // foot half-width, stiffness, scale, the band reading it rests on, height,
    // and velocity. Top bumps come first, each edge sorted left to right.
    property var bumps: []
    property var surface: null
    property real motion: 0
    property var outline: []
    property var highlight: []
    // The source of the soft shadow cast downward by the raised surface.
    property var shadow: []
    readonly property real loudest: Math.max(0, ...(levels.left ?? []), ...(levels.right ?? []))
    // Only the compact pill moves. When it opens into a panel this shape
    // vanishes at once and the backdrop draws the pill again, so nothing
    // follows the growing outline during the morph.
    readonly property bool animating: active && (motion > 0.5 || loudest > 0.02)
    // The backdrop hides its own compact pill while this is true.
    readonly property bool covering: active && outline.length > 0

    x: -reach; y: -reach
    width: pillWidth + 2 * reach
    height: pillHeight + 2 * reach
    visible: covering
    enabled: false
    preferredRendererType: Shape.CurveRenderer

    onActiveChanged: { if (active) refresh(); else settle(); }
    onPillWidthChanged: { if (active && !animating) refresh(); }
    onPillHeightChanged: { if (active && !animating) refresh(); }
    Connections {
        target: root.levels
        function onBeatsChanged() {
            if (!root.active) return;
            root.layout();
            const kick = 220 * root.levels.beatStrength;
            const bass = values => Math.max(values[0] ?? 0, values[1] ?? 0);
            const l = bass(root.levels.left), r = bass(root.levels.right), loudest = Math.max(l, r, 0.01);
            const leftKick = kick * (0.35 + 0.65 * l / loudest), rightKick = kick * (0.35 + 0.65 * r / loudest);
            root.leftVelocity += 0.5 * leftKick;
            root.rightVelocity += 0.5 * rightKick;
            const beat = root.levels.beats;
            root.bumps.forEach((bump, index) => {
                const share = root.sideShare(bump.x);
                bump.velocity += (leftKick + (rightKick - leftKick) * share) * (0.85 + 0.15 * root.noise(index, beat));
            });
            root.motion = Math.abs(root.leftVelocity) + Math.abs(root.rightVelocity);
        }
    }

    // Deterministic 0..1 noise, so fixture sessions render the same bumps.
    function noise(index, seed) {
        const v = Math.sin(index * 12.9898 + seed * 78.233) * 43758.5453;
        return v - Math.floor(v);
    }
    // Crossfade from the left channel to the right across the width.
    function sideShare(x) {
        return Math.max(0, Math.min(1, 0.5 + (x - reach - pillWidth / 2) / pillWidth * 1.2));
    }
    // A channel's level at a 0..1 position from bass to treble.
    function bandLevel(values, f) {
        const last = (values?.length ?? 0) - 1;
        if (last < 0) return 0;
        const at = f * last, i = Math.min(last - 1, Math.floor(at)), t = at - i;
        return last === 0 ? values[0] : values[i] + (values[i + 1] - values[i]) * t;
    }
    // Sample the pill outline clockwise from the middle of its left end: the
    // upper left quarter, the top edge, the right end, the bottom edge, and the
    // lower left quarter. Only the straight edges move, fading in from the
    // ends. Bumps sit unevenly along both edges and keep their motion when the
    // pill resizes.
    function layout() {
        if (surface && surface.width === pillWidth && surface.height === pillHeight) return;
        const r = pillHeight / 2, straight = Math.max(0, pillWidth - pillHeight);
        const left = reach + r, right = left + straight, top = reach, bottom = reach + pillHeight, cy = reach + r;
        const arcStep = sampleStep / Math.max(1, r);
        const samples = [];
        const arc = (from, to, cx) => {
            const count = Math.max(1, Math.ceil((to - from) / arcStep));
            for (let k = 0; k < count; k++) {
                const a = from + (to - from) * k / count;
                samples.push({x: cx + r * Math.cos(a), y: cy + r * Math.sin(a), nx: Math.cos(a), ny: Math.sin(a), edge: 0, weight: 0});
            }
        };
        const ramp = v => v <= 0 ? 0 : v >= 1 ? 1 : v * v * (3 - 2 * v);
        const fade = x => straight > 0 ? ramp((x - left) / (0.12 * straight)) * ramp((right - x) / (0.12 * straight)) : 0;
        const edgeCount = Math.floor(straight / sampleStep) + 1;
        arc(Math.PI, 1.5 * Math.PI, left);
        const topFirst = samples.length;
        for (let k = 0; k < edgeCount; k++) {
            const x = left + k * sampleStep;
            samples.push({x: x, y: top, nx: 0, ny: -1, edge: -1, weight: fade(x)});
        }
        // The highlight runs along the upper half, to the middle of the right end.
        arc(-0.5 * Math.PI, 0, right);
        const upperEnd = samples.length;
        arc(0, 0.5 * Math.PI, right);
        const bottomFirst = samples.length;
        for (let k = 0; k < edgeCount; k++) {
            const x = right - k * sampleStep;
            samples.push({x: x, y: bottom, nx: 0, ny: 1, edge: 1, weight: fade(x)});
        }
        arc(0.5 * Math.PI, Math.PI, left);

        const count = bumpCount;
        const next = [];
        [-1, 1].forEach((edge, side) => {
            for (let i = 0; i < count; i++) {
                const n = i + side * 31, old = bumps[next.length];
                const home = left + straight * (i + 0.5 + 0.3 * (noise(n, 2) - 0.5)) / count;
                next.push({edge: edge, home: home, x: home, band: 0,
                    phase: 2 * Math.PI * noise(n, 3), rate: 0.4 + 0.4 * noise(n, 4), wander: bumpSpacing * (0.05 + 0.07 * noise(n, 5)),
                    foot: 0.42 * bumpSpacing * (0.9 + 0.2 * noise(n, 6)), stiffness: 110 + 40 * noise(n, 0), scale: 0.85 + 0.3 * noise(n, 1),
                    drive: old?.drive ?? 0, height: old?.height ?? 0, velocity: old?.velocity ?? 0});
            }
        });
        bumps = next;
        surface = {width: pillWidth, height: pillHeight, samples: samples, left: left, right: right, straight: straight,
            topFirst: topFirst, bottomFirst: bottomFirst, edgeCount: edgeCount, upperEnd: upperEnd};
    }
    function refresh() {
        layout();
        render();
    }
    // Drop all motion; the pill stays drawn flat while active.
    function settle() {
        leftSwell = rightSwell = leftVelocity = rightVelocity = 0;
        bumps.forEach(bump => { bump.drive = bump.height = bump.velocity = 0; });
        motion = 0;
        if (active) render();
        else clear();
    }
    function step(dt) {
        dt = Math.min(0.05, Math.max(0.001, dt));
        clock += dt;
        layout();
        // The swell wobbles about twice a second and settles within half a
        // second; each bump follows its band reading at its own pace with
        // little bounce, like a thick liquid. The reading jumps up at once and
        // falls slowly, so hits stand out.
        const stiffness = 160, damping = 12;
        leftVelocity += (-stiffness * leftSwell - damping * leftVelocity) * dt;
        rightVelocity += (-stiffness * rightSwell - damping * rightVelocity) * dt;
        leftSwell += leftVelocity * dt;
        rightSwell += rightVelocity * dt;
        let moving = Math.abs(leftVelocity) + Math.abs(rightVelocity);
        let resting = Math.abs(leftSwell) + Math.abs(rightSwell);
        const half = surface.straight / 2, centre = surface.left + half;
        const readings = bumps.map(bump => {
            bump.x = Math.max(surface.left, Math.min(surface.right, bump.home + bump.wander * Math.sin(bump.phase + clock * bump.rate)));
            bump.band = half > 0 ? Math.min(1, Math.abs(bump.x - centre) / half) : 0;
            const share = sideShare(bump.x);
            return bandLevel(levels.left, bump.band) * (1 - share) + bandLevel(levels.right, bump.band) * share;
        });
        bumps.forEach((bump, i) => {
            const same = j => bumps[j]?.edge === bump.edge ? readings[j] : readings[i];
            const blended = 0.5 * readings[i] + 0.25 * same(i - 1) + 0.25 * same(i + 1);
            const level = Math.max(0, blended - bandFloor) / (1 - bandFloor);
            bump.drive = Math.max(level * bandHeight * bump.scale, bump.drive - bandFall * dt);
            bump.velocity += (-bump.stiffness * (bump.height - bump.drive) - 13 * bump.velocity) * dt;
            bump.height += bump.velocity * dt;
            moving += Math.abs(bump.velocity);
            resting += Math.abs(bump.height) + bump.drive;
        });
        // Settle exactly so the frame loop can stop.
        if (moving < 0.5 && resting < 0.05) {
            settle();
            return;
        }
        motion = moving;
        render();
    }
    function render() {
        if (!surface) return;
        const {samples, topFirst, bottomFirst, edgeCount, left, right, upperEnd} = surface;
        // Soft bells on each edge, summed so neighbours merge into one wave.
        // Each bump only touches the samples under its own foot.
        const raised = new Array(samples.length).fill(0);
        bumps.forEach(bump => {
            if (bump.height <= 0) return;
            const reachX = bump.foot + 0.25 * bump.height;
            const from = Math.max(0, Math.ceil((bump.edge < 0 ? bump.x - reachX - left : right - bump.x - reachX) / sampleStep));
            const to = Math.min(edgeCount - 1, Math.floor((bump.edge < 0 ? bump.x + reachX - left : right - bump.x + reachX) / sampleStep));
            const first = bump.edge < 0 ? topFirst : bottomFirst;
            for (let k = from; k <= to; k++) {
                const u = Math.abs(samples[first + k].x - bump.x);
                if (u < reachX) raised[first + k] += bump.height * (0.5 + 0.5 * Math.cos(Math.PI * u / reachX));
            }
        });
        // Ease toward each edge's limit instead of cutting the bumps flat.
        // The top edge has only the gap above the pill to move into.
        const topLimit = Math.max(0.5, Math.min(reach - 2, headroom - 1.5)), bottomLimit = reach - 2;
        const lifts = samples.map((p, index) => {
            if (!p.edge) return 0;
            const limit = p.edge < 0 ? topLimit : bottomLimit;
            const body = 0.12 * (leftSwell + (rightSwell - leftSwell) * sideShare(p.x));
            const raw = Math.max(0, p.weight * strength * (body + raised[index] * (p.edge < 0 ? 0.7 : 1)));
            return limit * Math.tanh(raw / limit);
        });
        const points = samples.map((p, index) => Qt.point(p.x + p.nx * lifts[index], p.y + p.ny * lifts[index]));
        // The shadow follows the surface moved down and spread a little.
        // Where the surface rests, it tucks well inside the pill edge, so the
        // blur stays hidden under the pill and only the bumps cast one.
        shadow = samples.map((p, index) => {
            const d = lifts[index], grow = Math.min(1, d / 4), out = -10 * (1 - grow) + (d + 2) * grow;
            return Qt.point(p.x + p.nx * out, p.y + p.ny * out + 4 * grow);
        });
        // The highlight is the upper half of the outline minus the same line
        // moved down by the rim width, like the backdrop's own pill.
        const upper = points.slice(0, upperEnd);
        highlight = upper.concat(upper.map(p => Qt.point(p.x, p.y + rimWidth)).reverse());
        outline = points;
    }
    function clear() {
        outline = highlight = shadow = [];
    }

    FrameAnimation {
        running: root.animating
        onTriggered: root.step(frameTime)
    }
    // The backdrop's 132 degree glass wash across the pill's own box.
    readonly property real washAngle: 132 * Math.PI / 180
    readonly property real washReach: (pillWidth * Math.abs(Math.sin(washAngle)) + pillHeight * Math.abs(Math.cos(washAngle))) / 2
    // Drawn behind the pill and blurred into a soft shadow.
    Shape {
        z: -1
        anchors.fill: parent
        opacity: 0.5
        preferredRendererType: Shape.CurveRenderer
        layer.enabled: true
        layer.effect: MultiEffect {
            blurEnabled: true
            blur: 0.7
            blurMax: 16
        }
        ShapePath {
            strokeWidth: -1
            fillColor: "black"
            PathPolyline { path: root.shadow }
        }
    }
    ShapePath {
        strokeWidth: -1
        fillGradient: LinearGradient {
            x1: root.reach + root.pillWidth / 2 - Math.sin(root.washAngle) * root.washReach
            y1: root.reach + root.pillHeight / 2 + Math.cos(root.washAngle) * root.washReach
            x2: root.reach + root.pillWidth / 2 + Math.sin(root.washAngle) * root.washReach
            y2: root.reach + root.pillHeight / 2 - Math.cos(root.washAngle) * root.washReach
            GradientStop { position: root.theme.compactGlassStops[0][0]; color: root.theme.compactGlassStops[0][1] }
            GradientStop { position: root.theme.compactGlassStops[1][0]; color: root.theme.compactGlassStops[1][1] }
            GradientStop { position: root.theme.compactGlassStops[2][0]; color: root.theme.compactGlassStops[2][1] }
        }
        PathPolyline { path: root.outline }
    }
    ShapePath {
        strokeWidth: -1
        fillColor: root.theme.glassHighlight
        PathPolyline { path: root.highlight }
    }
}
