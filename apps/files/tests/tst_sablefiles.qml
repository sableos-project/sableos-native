import QtQuick
import QtTest
import Sailfish.Silica 1.0
import "../sable/Kinds.js" as Kinds
import ".."

// SableOS's files on the Q25's screen.
TestCase {
    id: testCase

    name: "SableFiles"
    when: windowShown
    visible: true
    width: 720
    height: 650

    property var app
    property var page
    // A folder for pictures; none unless asked for.
    property string shots

    Component {
        id: appComponent
        FilesApp {
            width: 720
            height: 650
        }
    }

    function file(name, extra) {
        return Object.assign({
            name: name,
            path: "/home/user/Downloads/" + name,
            url: "file:///home/user/Downloads/" + name,
            isDir: false,
            size: 240000,
            modified: Date.now(),
            mimeType: "application/pdf"
        }, extra || {});
    }

    function open() {
        app = createTemporaryObject(appComponent, testCase);
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy);
        page = app.pageStack.currentPage;
        const list = findChild(page, "filesList");
        tryVerify(() => list.currentItem && list.currentItem.item && list.currentItem.item.activeFocus);
        return list;
    }

    function pushed(depth) {
        tryCompare(app.pageStack, "depth", depth);
        tryVerify(() => !app.pageStack.busy);
        return app.pageStack.currentPage;
    }

    function openDownloads() {
        open();
        keyClick(Qt.Key_Return);
        const folder = pushed(2);
        folder.entries.append(file("Trips", {
            isDir: true,
            mimeType: "inode/directory"
        }));
        folder.entries.append(file("Checklist v3.pdf"));
        folder.entries.append(file("Rota archive.zip", {
            size: 1800000,
            mimeType: "application/zip",
            modified: Date.now() - 86400000
        }));
        folder.entries.append(file("Notes.txt", {
            mimeType: "text/plain"
        }));
        folder.toRow(0);
        return folder;
    }

    function shot(name) {
        if (shots === "")
            return;
        wait(150);
        grabImage(app).save(shots + "/files-" + name + ".png");
    }

    function type(text) {
        for (const c of text)
            keyClick(c);
    }

    function test_words() {
        const now = new Date(2026, 11, 23, 12);
        compare(Kinds.dayText(new Date(2026, 11, 23, 1).getTime(), now), "today");
        compare(Kinds.dayText(new Date(2026, 11, 22, 23).getTime(), now), "yesterday");
        compare(Kinds.dayText(new Date(2026, 11, 21, 9).getTime(), now), "Monday");
        compare(Kinds.dayText(new Date(2025, 5, 2).getTime(), now), "2 Jun 2025");
        compare(Kinds.folderOf("/home/user/Music/a.mp3"), "~/Music");
        compare(Kinds.icon(file("a.zip", {
            mimeType: "application/zip"
        })), "zip");
    }

    function test_places() {
        const list = open();
        compare(page.rows.length, 3);
        compare(list.currentIndex, 1);
        compare(list.currentItem.item.title, "Downloads");
        shot("places");
        keyClick(Qt.Key_Down);
        compare(list.currentItem.item.title, "CARD");
        keyClick(Qt.Key_Menu);
        verify(page.menu.open);
        compare(page.menu.items[1].name, "Eject");
        page.menu.close();
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Up);
        compare(list.currentIndex, 1);
    }

    function test_folder() {
        const folder = openDownloads();
        const list = findChild(folder, "folderView");
        compare(list.count, 4);
        verify(list.currentItem.activeFocus);
        shot("folder");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Space);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Space);
        compare(folder.picked.length, 2);
        shot("picked");
        keyClick(Qt.Key_C);
        compare(folder.shelf.paths, ["/home/user/Downloads/Checklist v3.pdf", "/home/user/Downloads/Rota archive.zip"]);
        keyClick(Qt.Key_Escape);
        compare(folder.picked.length, 0);
        verify(folder.canPaste);
        keyClick(Qt.Key_V);
        compare(folder.shelf.paths.length, 0);
        keyClick(Qt.Key_Menu);
        verify(folder.menu.open);
        shot("menu");
        folder.menu.close();
        keyClick(Qt.Key_D);
        tryVerify(() => folder.entries.done.length === 1, 8000);
        compare(folder.entries.done[0][0], "remove");
    }

    function test_names() {
        const folder = openDownloads();
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_R);
        const form = pushed(3);
        const field = findChild(form, "nameField");
        tryVerify(() => field.input.activeFocus);
        compare(field.input.selectedText, "Checklist v3");
        type("done");
        keyClick(Qt.Key_Return);
        pushed(2);
        compare(folder.entries.done[0], ["rename", "/home/user/Downloads/Checklist v3.pdf", "done.pdf"]);
        tryVerify(() => findChild(folder, "folderView").currentItem.activeFocus);
        keyClick(Qt.Key_N);
        const make = pushed(3);
        tryVerify(() => findChild(make, "nameField").input.activeFocus);
        type("a/b");
        keyClick(Qt.Key_Return);
        compare(app.pageStack.depth, 3);
        findChild(make, "nameField").text = "work";
        keyClick(Qt.Key_Return);
        pushed(2);
        compare(folder.entries.created, "work");
    }

    function test_openAndDetails() {
        const folder = openDownloads();
        keyClick(Qt.Key_I);
        compare(pushed(3).objectName, "aboutPage");
        app.pageStack.pop();
        pushed(2);
        folder.toRow(3);
        keyClick(Qt.Key_Return);
        compare(pushed(3).objectName, "textPage");
        app.pageStack.pop();
        pushed(2);
        folder.toRow(0);
        keyClick(Qt.Key_Return);
        compare(pushed(3).title, "Trips");
    }

    function test_search() {
        const folder = openDownloads();
        folder.entries.findable = [file("Leeds itinerary.txt", {
                path: "/tmp/files-test/Downloads/Trips/Leeds itinerary.txt"
            }), file("Photo.jpg")];
        keyClick(Qt.Key_S);
        type("leeds");
        const list = findChild(folder, "folderView");
        compare(list.count, 1);
        compare(list.itemAtIndex(0).detail, "/tmp/files-test/Downloads/Trips");
        shot("search");
    }
}
