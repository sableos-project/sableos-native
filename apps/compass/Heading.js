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
// of it), in degrees about the screen's x and y axes. It is always looked at from
// the front, so that it stands as a body however the phone lies, flat on a table
// too; it leans further back as the phone is raised, and to the side with it.
function lean(up) {
    const least = 48, most = 62;
    const side = 0.7 * Math.max(-1, Math.min(1, up.x));
    const length = Math.sqrt(side * side + 1);
    return {
        x: side / length,
        y: 1 / length,
        angle: least + (most - least) * Math.min(1, Math.abs(up.y))
    };
}
