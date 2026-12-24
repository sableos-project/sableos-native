import QtQuick

// The games' own part, without the games: what the pages ask of it is kept.
FocusScope {
    property string game
    property int option: 0
    property bool playing: false
    property bool live: true
    property var extras: [
        {
            id: 7,
            label: "Hint"
        }
    ]
    property var asked: []
    property bool inside: false
    readonly property var catalog: [entry("snake", "Snake", "Arcade", null), entry("blocks", "Blocks", "Arcade", null), entry("sudoku", "Sudoku", "Puzzles", {
            name: "Level",
            values: ["Easy", "Medium", "Hard"],
            first: 1
        }), entry("tilt", "Tilt Circuit", "Tilt", null)]

    signal pauseAsked
    signal menuAsked
    signal felt(real strength)

    // As the real one: while a game is played its arrows go nowhere else.
    Keys.onPressed: event => event.accepted = playing && event.key >= Qt.Key_Left && event.key <= Qt.Key_Down

    function entry(id, title, group, choice) {
        return {
            id: id,
            title: title,
            tagline: "About " + title,
            group: group,
            field: "#101820",
            bar: "#0A1018",
            accent: "#2E9BD6",
            muted: "#9AA8B4",
            pages: [
                {
                    title: "The goal",
                    rules: ["Go on.", "Do not stop."]
                }
            ],
            keys: [["Move", "The arrows"]],
            choice: choice
        };
    }
    function note(what) {
        asked = asked.concat([what]);
    }
    function tick(seconds) {
    }
    function restart() {
        note("restart");
    }
    function act(id) {
        note("act " + id);
    }
    function back() {
        const was = inside;
        inside = false;
        return was;
    }
    function tilt(x, y) {
        note("tilt");
    }
    function keep() {
        note("keep");
    }
}
