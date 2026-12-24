import QtQuick
import Sailfish.Silica 1.0
import Sailfish.Share 1.0
import Marathon.Silica 1.0
import MarathonOS.Files 1.0
import "Kinds.js" as Kinds

// What can be done to files from either page.
Item {
    id: actions

    property var page
    property var shelf
    property FolderModel files

    signal changed

    // What a FolderModel call answered: "" for done, else why not.
    function report(error) {
        if (error === "exists")
            Notices.show(qsTr("There's already something with that name"));
        else if (error !== "")
            Notices.show(error);
        changed();
    }

    // A folder here, a text file in a page of its own and any other in the
    // app that takes it.
    function open(entry) {
        if (entry.isDir)
            return pageStack.push(Qt.resolvedUrl("FolderPage.qml"), {
                folder: entry.path,
                shelf: shelf
            });
        const read = Kinds.isText(entry.mimeType) || entry.mimeType === "application/octet-stream" ? files.readText(entry.path) : {
            error: "not text"
        };
        if (read.error === undefined)
            pageStack.push(Qt.resolvedUrl("TextPage.qml"), {
                name: entry.name,
                url: entry.url,
                text: read.text,
                truncated: read.truncated
            });
        else
            Qt.openUrlExternally(entry.url);
    }

    function send(entries) {
        const own = entries.filter(e => !e.isDir);
        if (own.length === 0)
            return Notices.show(qsTr("A folder can't be shared, only the files in it"));
        share.mimeType = own.every(e => e.mimeType === own[0].mimeType) ? own[0].mimeType : "application/octet-stream";
        share.resources = own.map(e => e.path);
        share.trigger();
    }

    function put(entries, move) {
        shelf.put(entries.map(e => e.path), move);
        Notices.show(move ? qsTr("Open a folder and press V to move it there") : qsTr("Open a folder and press V to copy it there"));
    }

    function rename(entry) {
        pageStack.push(Qt.resolvedUrl("NameForm.qml"), {
            title: qsTr("Rename"),
            name: entry.name
        }).named.connect(name => actions.report(files.rename(entry.path, name)));
    }

    function remove(entries) {
        const paths = entries.map(e => e.path);
        remorse.execute(paths.length === 1 ? qsTr("Deleting %1").arg(entries[0].name) : qsTr("Deleting %1 files").arg(paths.length), () => actions.report(files.remove(paths)));
    }

    function about(entry) {
        pageStack.push(Qt.resolvedUrl("AboutPage.qml"), {
            entry: entry
        });
    }

    // The menu for one file, or for those picked.
    function menuFor(entries) {
        const one = entries.length === 1 ? entries[0] : null;
        page.menu.show(one ? one.name : qsTr("%1 picked").arg(entries.length), [one ? {
                icon: Kinds.icon(one),
                name: qsTr("Open"),
                act: () => actions.open(one)
            } : null, entries.some(e => !e.isDir) ? {
                icon: "share",
                name: qsTr("Share"),
                key: "F",
                act: () => actions.send(entries)
            } : null,
            {
                icon: "copy",
                name: qsTr("Copy"),
                key: "C",
                act: () => actions.put(entries, false)
            },
            {
                icon: "cut",
                name: qsTr("Move"),
                key: "X",
                act: () => actions.put(entries, true)
            },
            one ? {
                icon: "edit",
                name: qsTr("Rename"),
                key: "R",
                act: () => actions.rename(one)
            } : null, one ? {
                icon: "document",
                name: qsTr("Details"),
                key: "I",
                act: () => actions.about(one)
            } : null,
            {
                icon: "delete",
                name: qsTr("Delete"),
                key: "D",
                act: () => actions.remove(entries)
            }
        ]);
    }

    // A key on `entries`: true if it was one of the menu's.
    function keyed(event, entries) {
        const one = entries.length === 1 ? entries[0] : null;
        switch (event.key) {
        case Qt.Key_F:
            send(entries);
            return true;
        case Qt.Key_C:
            put(entries, false);
            return true;
        case Qt.Key_X:
            put(entries, true);
            return true;
        case Qt.Key_R:
            if (one)
                rename(one);
            return true;
        case Qt.Key_I:
            if (one)
                about(one);
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
        case Qt.Key_Delete:
            remove(entries);
            return true;
        case Qt.Key_Menu:
            menuFor(entries);
            return true;
        }
        return false;
    }

    width: page.width
    height: page.height

    ShareAction {
        id: share

        title: qsTr("Share file")
    }
    RemorsePopup {
        id: remorse
    }
}
