.pragma library

// How far from level or plumb the phone lies, from which way is up (x to the
// screen's right, y to its top, z out of it).

function length(up) {
    return Math.sqrt(up.x * up.x + up.y * up.y + up.z * up.z) || 1;
}

function degrees(radians) {
    return radians * 180 / Math.PI;
}

// On its back or its face, rather than on an edge.
function flat(up) {
    return Math.abs(up.z) / length(up) > 0.7;
}

// Lying: how much higher its right and its top are than its middle.
function slope(up) {
    const l = length(up), side = up.z < 0 ? -1 : 1;
    return {
        x: degrees(Math.asin(-up.x / l)) * side,
        y: degrees(Math.asin(-up.y / l)) * side
    };
}

// Standing: how far it is turned from the nearest edge down, -45 to 45.
function turn(up) {
    const all = degrees(Math.atan2(up.x, up.y));
    return all - 90 * Math.round(all / 90);
}

// "0.4°"; never "-0.0°".
function shown(angle) {
    return Math.abs(angle).toFixed(1) + "°";
}
