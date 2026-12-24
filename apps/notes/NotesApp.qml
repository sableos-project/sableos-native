pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Nemo.Configuration 1.0
import Sailfish.Share 1.0
import "NotesStore.js" as Store
import "pages"
import "cover"
import "sable"

ApplicationWindow {
    id: app

    // SableOS's pages (sable/); Marathon's own without.
    property bool sable: true
    property var sortSetting: ConfigurationValue {
        key: "/apps/notes/sort"
        defaultValue: "date"
    }

    // SableOS: the copy in the Work space keeps its own.
    readonly property bool inWork: typeof MARATHON_APP_PATH !== "undefined" && MARATHON_APP_PATH.includes("/work-notes/")
    property var store: inWork ? workStore.createObject(app) : settingsStore
    property var settingsStore: ConfigurationValue {
        key: "/apps/notes/data"
        defaultValue: ""
    }
    property Component workStore: Component {
        WorkStore {}
    }
    property var imported: ConfigurationValue {
        key: "/apps/notes/legacyImported"
        defaultValue: false
    }
    // The MarathonUI app kept its notes in the shell's settings store.
    property var legacySettings: typeof Settings !== "undefined" ? Settings : null
    property var permissions: typeof Permissions !== "undefined" ? Permissions : null
    readonly property var saved: Store.decode(store.value)
    readonly property var notes: saved ? saved.notes : []
    readonly property int nextId: saved ? saved.nextId : 0
    property string route: typeof MARATHON_APP_ROUTE !== "undefined" ? MARATHON_APP_ROUTE : ""

    // Never over a store that could not be read.
    function save(next) {
        if (!saved) {
            console.warn("Notes: the saved notes cannot be read; not saving over them");
            return false;
        }
        store.value = Store.encode(next, nextId);
        return true;
    }

    // Asking without the storage grant would prompt for it, and without it
    // the old app could not have saved anything.
    function importLegacy() {
        if (inWork || imported.value || !legacySettings || !permissions || !permissions.hasPermission(appId, "storage"))
            return;
        const old = Store.parse(legacySettings.get("notes/data", "[]"));
        if (old.length > 0)
            save(Store.merge(notes, old, nextId));
        imported.value = true;
    }

    // From the share sheet: a new note, opened.
    function receiveShare(resources) {
        const text = Store.sharedText(resources);
        if (text === "")
            return;
        const next = Store.create(notes, text, Date.now(), nextId);
        if (!save(next))
            return;
        activate();
        openNote(next[0].id);
    }

    function openNote(id) {
        pageStack.push(Qt.resolvedUrl(sable ? "sable/NotePage.qml" : "pages/NoteEditorPage.qml"), {
            store: app,
            noteId: id
        });
    }

    // For SableOS's page, a new one can start in a folder and with some text.
    function newNote(folder, start) {
        if (!sable)
            return openNote(-1);
        pageStack.push(Qt.resolvedUrl("sable/NotePage.qml"), {
            store: app,
            folder: folder || "",
            start: start || ""
        });
    }

    // Asks on `menu` which folder the note goes into.
    function moveNote(id, menu) {
        const current = Store.tagOf(notes.find(n => n.id === id));
        const to = tag => save(Store.edit(notes, id, {
                tag: tag
            }));
        menu.show(qsTr("Move to a folder"), Store.folders(notes).filter(f => f.tag !== "").map(f => ({
                    icon: f.tag === current ? "check" : "folder",
                    name: f.tag,
                    act: () => to(f.tag)
                })).concat([
            {
                icon: "new-folder",
                name: qsTr("New folder"),
                act: () => pageStack.push(Qt.resolvedUrl("sable/FolderForm.qml")).named.connect(to)
            },
            current !== "" ? {
                icon: "close",
                name: qsTr("No folder"),
                act: () => to("")
            } : null]));
    }

    // "/new" with a text: SableOS's page with it written, kept on leaving.
    function openRoute(name, paramsJson) {
        if (name !== "/new" || !sable)
            return;
        let text = "";
        try {
            text = String(JSON.parse(paramsJson || "{}").text || "").trim();
        } catch (e) {}
        pageStack.push(Qt.resolvedUrl("sable/NotePage.qml"), {
            store: app,
            start: text,
            keepsStart: true
        }, PageStackAction.Immediate);
    }

    appId: "notes"
    onApplicationActiveChanged: {
        const page = pageStack.currentPage;
        if (!applicationActive && page && page.commit)
            page.commit();
    }
    Component.onCompleted: {
        if (saved && saved.legacy)
            save(notes);
        importLegacy();
        if (sable && (route === "/folders" || route === "/tasks"))
            pageStack.currentPage.show(route.slice(1));
        else if (route === "/folders" || route === "/tasks")
            pageStack.push(Qt.resolvedUrl(route === "/folders" ? "pages/FoldersPage.qml" : "pages/TasksPage.qml"), {
                store: app
            }, PageStackAction.Immediate);
        else if (typeof MARATHON_APP_ROUTE_PARAMS !== "undefined")
            openRoute(route, MARATHON_APP_ROUTE_PARAMS);
    }

    Connections {
        target: typeof NavigationRouter !== "undefined" ? NavigationRouter : null
        ignoreUnknownSignals: true

        function onDeepLinkRequested(appId, route, params) {
            if (appId !== app.appId)
                return;
            app.activate();
            app.openRoute(route, JSON.stringify(params || {}));
        }
    }

    NotesActions {
        store: app
    }

    ShareProvider {
        method: "text"
        capabilities: ["text/plain", "text/x-url"]
        onTriggered: resources => app.receiveShare(resources)
    }

    cover: Component {
        NotesCover {
            notes: Store.sorted(app.notes)
            onNewNoteRequested: {
                app.activate();
                app.newNote();
            }
        }
    }

    initialPage: sable ? sableHome : marathonNotes

    Component {
        id: sableHome

        NotesHome {
            store: app
        }
    }
    Component {
        id: marathonNotes

        NotesPage {
            store: app
        }
    }
}
