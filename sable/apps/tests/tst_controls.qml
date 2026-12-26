import QtQuick
import QtTest
import Sailfish.Silica 1.0
import "../ui"
import "Phones.js" as Phones

// The shared controls on every phone's screen: the names fit, and what is
// pressed is large enough.
TestCase {
    id: testCase

    name: "Controls"
    when: windowShown
    visible: true
    width: 1440
    height: 2400

    Component {
        id: screenComponent

        Item {
            id: screen

            property real dpi
            readonly property alias u: units.u

            ScreenUnits {
                id: units

                across: screen.width
                down: screen.height
                dpi: screen.dpi
            }
            Rectangle {
                anchors.fill: parent
                color: "black"
            }
            Column {
                width: parent.width

                TitleBar {
                    width: parent.width
                    u: units.u
                    title: "Security and privacy"
                    icon: "search"
                }
                TabRow {
                    objectName: "tabs"
                    width: parent.width
                    u: units.u
                    current: "all"
                    names: [
                        {
                            id: "all",
                            name: "Everything"
                        },
                        {
                            id: "calls",
                            name: "Calls"
                        },
                        {
                            id: "texts",
                            name: "Messages"
                        }
                    ]
                }
                ListRow {
                    objectName: "row"
                    width: parent.width
                    u: units.u
                    title: "Lock screen"
                    detail: "PIN, 6 digits"
                }
                ToggleRow {
                    objectName: "toggle"
                    width: parent.width
                    u: units.u
                    title: "Vibrate"
                    on: true
                }
            }
            ActionBar {
                objectName: "bar"
                anchors.bottom: parent.bottom
                width: parent.width
                u: units.u
                actions: ["Back", "Search", "Add", "Favourites", "More"].map((name, i) => ({
                            id: name,
                            name: name,
                            icon: ["back", "search", "add", "favourite", "menu"][i],
                            main: i === 2
                        }))
            }
        }
    }

    function texts(item) {
        let out = item.truncated !== undefined && item.visible && item.text !== "" ? [item] : [];
        for (let i = 0; item.children && i < item.children.length; i++)
            out = out.concat(texts(item.children[i]));
        return out;
    }

    function test_namesFit_data() {
        return Phones.phones.map(p => Object.assign({
                tag: p.id
            }, p));
    }
    function test_namesFit(phone) {
        const screen = createTemporaryObject(screenComponent, testCase, {
            width: phone.width,
            height: phone.height,
            dpi: phone.dpi
        });
        waitForRendering(screen);
        verify(texts(screen).length >= 14);
        for (const text of texts(screen)) {
            verify(!text.truncated, `"${text.text}" is cut off`);
            const at = text.mapToItem(screen, 0, 0);
            verify(at.x >= 0 && at.x + text.width <= phone.width, `"${text.text}" runs off the screen`);
        }
        // 44 units is 7 mm on each of them.
        const row = findChild(screen, "row");
        verify(row.height >= 44 * screen.u);
        const bar = findChild(screen, "bar");
        for (const id of ["Back", "Favourites"]) {
            const action = findChild(bar, "action-" + id);
            verify(texts(action).every(t => t.width <= action.width), `${id} is wider than its place`);
        }
    }
}
