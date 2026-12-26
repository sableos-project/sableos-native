import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0 as M
import "../ui"

// RowList, AskSheet, and Back over a SablePage.
TestCase {
    id: testCase

    name: "SableRowList"
    when: windowShown
    visible: true
    width: 720
    height: 720

    property var did: []

    Component {
        id: listComponent

        RowList {
            width: 720
            height: 720
            u: 1.75
            currentIndex: 0
            rows: [
                {
                    id: "open",
                    section: "One",
                    icon: "lock",
                    title: "Open",
                    act: () => testCase.did.push("open")
                },
                {
                    id: "switch",
                    section: "One",
                    title: "Switch",
                    on: false,
                    act: on => testCase.did.push(on)
                },
                {
                    id: "pick",
                    section: "Two",
                    title: "Pick",
                    choices: [
                        {
                            name: "A",
                            act: () => testCase.did.push("A")
                        },
                        {
                            name: "B",
                            on: true,
                            act: () => testCase.did.push("B")
                        }
                    ]
                },
                {
                    id: "busy",
                    section: "Two",
                    title: "Busy",
                    busy: true,
                    act: () => testCase.did.push("busy")
                },
                {
                    id: "note",
                    section: "Two",
                    title: "Note",
                    detail: "A long text that does not fit on one line of a phone as small as this one is, and so it goes on to the next.",
                    note: true
                }
            ]
        }
    }
    Component {
        id: pageComponent

        M.ApplicationWindow {
            width: 720
            height: 720
            initialPage: Component {
                SablePage {}
            }
        }
    }

    function init() {
        did = [];
    }

    function make() {
        const list = createTemporaryObject(listComponent, testCase);
        tryCompare(list, "count", 5);
        list.focusRow(0);
        tryVerify(() => list.currentItem.activeFocus);
        return list;
    }

    function test_keys() {
        const list = make();
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(did, ["open", true]);
    }

    function test_choices() {
        const list = make();
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        tryCompare(list, "count", 7);
        // Onto what is chosen.
        tryCompare(list, "currentIndex", 4);
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Return);
        compare(did, ["A"]);
        tryCompare(list, "count", 5);
        tryCompare(list, "currentIndex", 2);
        verify(!list.back());
        list.press(list.shown[2], 2);
        verify(list.back());
        compare(list.opened, "");
    }

    function test_busy() {
        const list = make();
        list.press(list.shown[3], 3);
        compare(did, []);
    }

    function test_noteIsAsLongAsItsText() {
        const list = make();
        list.forceLayout();
        list.focusRow(4);
        tryVerify(() => list.currentItem.height > 70 * list.u);
    }

    function test_backClosesWhatLiesOver() {
        const app = createTemporaryObject(pageComponent, testCase);
        tryVerify(() => app.pageStack.currentPage !== null);
        const page = app.pageStack.currentPage;
        page.menu.show("Menu", [
            {
                name: "One",
                act: () => {}
            }
        ]);
        app.handleBack();
        verify(!page.menu.open);
        page.sheet.ask("Delete?", "", "Delete", () => testCase.did.push("deleted"));
        app.handleBack();
        verify(!page.sheet.open);
        compare(did, []);
        page.sheet.ask("Delete?", "", "Delete", () => testCase.did.push("deleted"));
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Return);
        compare(did, ["deleted"]);
    }
}
