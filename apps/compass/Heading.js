.pragma library

// A heading in words, and turning a dial the short way round.

const POINTS = [qsTr("North"), qsTr("Northeast"), qsTr("East"), qsTr("Southeast"), qsTr("South"), qsTr("Southwest"), qsTr("West"), qsTr("Northwest")];

function wrap(degrees) {
    return ((degrees % 360) + 360) % 360;
}

function word(degrees) {
    return POINTS[Math.round(wrap(degrees) / 45) % 8];
}

// 359.6 reads as 0, not 360.
function whole(degrees) {
    return Math.round(wrap(degrees)) % 360;
}

// `to` as the angle nearest `from`, so that 350 to 10 goes through north.
function near(from, to) {
    return from + wrap(to - from + 180) - 180;
}

// The dial is looked at from the front as well as from above, so that it stands
// as a body on a phone lying flat too: `up` with that view in it.
function seen(up) {
    return {
        x: up.x,
        y: up.y + 0.55 * (1 - Math.abs(up.y)),
        z: up.z
    };
}

// How far the dial leans for the way up `up` (x right, y to the screen's
// top, z out of it): level with the ground, but never so far that it cannot
// be read. Degrees about the screen's x and y axes.
function lean(up) {
    const most = 62;
    const length = Math.sqrt(up.x * up.x + up.y * up.y);
    // Face down reads as face up.
    const angle = Math.min(most, Math.atan2(length, Math.abs(up.z)) * 180 / Math.PI);
    if (length < 0.01)
        return {
            x: 0,
            y: 0,
            angle: 0
        };
    return {
        x: up.x / length,
        y: up.y / length,
        angle: angle
    };
}
