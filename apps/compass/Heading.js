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

// How the dial leans for the way up `up` (x right, y to the screen's top, z out
// of it), in degrees about the screen's x and y axes: as a card that floats in a
// liquid compass does, nearly round with the phone flat and almost edge-on with
// it upright. Flat it still leans a little, so that it always stands as a body.
function lean(up) {
    const least = 32, most = 74;
    const length = Math.sqrt(up.x * up.x + up.y * up.y + up.z * up.z) || 1;
    const tilt = Math.acos(Math.min(1, Math.abs(up.z) / length)) * 2 / Math.PI;
    const side = 0.8 * Math.max(-1, Math.min(1, up.x / length));
    const across = Math.sqrt(side * side + 1);
    return {
        x: side / across,
        y: 1 / across,
        angle: least + (most - least) * tilt
    };
}
