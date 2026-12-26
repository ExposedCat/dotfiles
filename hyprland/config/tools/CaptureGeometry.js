.pragma library

function captureBox(output) {
    return output && output.capture ? output.capture : output;
}
function bounds(outputs) {
    const boxes = outputs.map(captureBox);
    const x = Math.min(...boxes.map(o => o.x)), y = Math.min(...boxes.map(o => o.y));
    return {x: x, y: y, width: Math.max(...boxes.map(o => o.x + o.width)) - x,
            height: Math.max(...boxes.map(o => o.y + o.height)) - y};
}
function intersect(a, b) {
    const x = Math.max(a.x, b.x), y = Math.max(a.y, b.y);
    return {x: x, y: y, width: Math.max(0, Math.min(a.x + a.width, b.x + b.width) - x),
            height: Math.max(0, Math.min(a.y + a.height, b.y + b.height) - y)};
}
function valid(rect) {
    return !!rect && [rect.x, rect.y, rect.width, rect.height].every(Number.isFinite) && rect.width >= 2 && rect.height >= 2;
}
function restore(rect, outputs) {
    if (!valid(rect)) return {x: 0, y: 0, width: 0, height: 0};
    const clipped = intersect(rect, bounds(outputs));
    return valid(clipped) && outputs.some(o => valid(intersect(clipped, captureBox(o)))) ? clipped : {x: 0, y: 0, width: 0, height: 0};
}
function local(rect, output) {
    const box = captureBox(output);
    const clipped = intersect(rect, box);
    const sx = box.width > 0 ? output.width / box.width : 1;
    const sy = box.height > 0 ? output.height / box.height : 1;
    return {x: (clipped.x - box.x) * sx, y: (clipped.y - box.y) * sy, width: clipped.width * sx, height: clipped.height * sy};
}
function projectRect(rect, output) {
    const box = captureBox(output);
    const sx = box.width > 0 ? output.width / box.width : 1;
    const sy = box.height > 0 ? output.height / box.height : 1;
    return {x: (rect.x - box.x) * sx, y: (rect.y - box.y) * sy, width: rect.width * sx, height: rect.height * sy};
}
function toCapturePoint(localX, localY, output) {
    const box = captureBox(output);
    const sx = output.width > 0 ? box.width / output.width : 1;
    const sy = output.height > 0 ? box.height / output.height : 1;
    return {x: box.x + localX * sx, y: box.y + localY * sy};
}
function nearestOutput(lx, ly, outputs) {
    let best = null;
    let bestDist = Infinity;
    for (const o of outputs) {
        if (lx >= o.x && lx < o.x + o.width && ly >= o.y && ly < o.y + o.height) {
            return o;
        }
        const cx = Math.max(o.x, Math.min(o.x + o.width, lx));
        const cy = Math.max(o.y, Math.min(o.y + o.height, ly));
        const d = (lx - cx) * (lx - cx) + (ly - cy) * (ly - cy);
        if (d < bestDist) {
            bestDist = d;
            best = o;
        }
    }
    return best;
}
function logicalToCapturePoint(lx, ly, outputs) {
    const best = nearestOutput(lx, ly, outputs);
    if (!best) return {x: Math.round(lx), y: Math.round(ly)};
    return toCapturePoint(Math.round(lx - best.x), Math.round(ly - best.y), best);
}
function exportScale(rect, outputs) {
    let maxScale = 0;
    for (const o of outputs) {
        const box = captureBox(o);
        if (valid(intersect(rect, box))) {
            maxScale = Math.max(maxScale, box.scale || o.scale || 1);
        }
    }
    return maxScale > 0 ? maxScale : 1;
}

function toolbar(rect, screenWidth, screenHeight, horizontal, vertical) {
    const margin = 8, gap = 12;
    function clamp(value, size, limit) { return Math.max(margin, Math.min(limit - size - margin, value)); }
    function candidate(side, x, y, size, upright) {
        return {side: side, x: Math.round(x), y: Math.round(y), width: size.width, height: size.height, vertical: upright};
    }
    function fits(item) {
        return item.x >= margin && item.y >= margin
            && item.x + item.width <= screenWidth - margin && item.y + item.height <= screenHeight - margin;
    }
    const centerX = clamp(rect.x + (rect.width - horizontal.width) / 2, horizontal.width, screenWidth);
    const centerY = clamp(rect.y + (rect.height - vertical.height) / 2, vertical.height, screenHeight);
    const candidates = [
        candidate("bottom", centerX, rect.y + rect.height + gap, horizontal, false),
        candidate("top", centerX, rect.y - horizontal.height - gap, horizontal, false),
        candidate("left", rect.x - vertical.width - gap, centerY, vertical, true),
        candidate("right", rect.x + rect.width + gap, centerY, vertical, true)
    ];
    return candidates.find(fits) || candidate("inner-top", centerX,
        clamp(rect.y + gap, horizontal.height, screenHeight), horizontal, false);
}

// Side under the pointer, so a press near an edge drags that side instead of
// starting a new selection. Corners are left to the plain select gesture.
function edgeAt(rect, x, y, tolerance) {
    if (!valid(rect)) return "";
    const left = rect.x, right = rect.x + rect.width, top = rect.y, bottom = rect.y + rect.height;
    const withinX = x > left + tolerance && x < right - tolerance;
    const withinY = y > top + tolerance && y < bottom - tolerance;
    if (withinX && Math.abs(y - top) <= tolerance) return "top";
    if (withinX && Math.abs(y - bottom) <= tolerance) return "bottom";
    if (withinY && Math.abs(x - left) <= tolerance) return "left";
    if (withinY && Math.abs(x - right) <= tolerance) return "right";
    return "";
}
function resize(start, edge, point) {
    let left = start.x, right = start.x + start.width, top = start.y, bottom = start.y + start.height;
    if (edge === "left") left = point.x;
    else if (edge === "right") right = point.x;
    else if (edge === "top") top = point.y;
    else if (edge === "bottom") bottom = point.y;
    return {x: Math.min(left, right), y: Math.min(top, bottom), width: Math.abs(right - left), height: Math.abs(bottom - top)};
}
