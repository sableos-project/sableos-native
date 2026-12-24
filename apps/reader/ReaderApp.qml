import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Nemo.Configuration 1.0
import "Reading.js" as Reading
import "sable/ui"

// Reader: the books in the owner's folders. sabled finds them, reads them
// and keeps the places.
ApplicationWindow {
    id: root

    property string route: typeof MARATHON_APP_ROUTE !== "undefined" ? MARATHON_APP_ROUTE : ""
    property string routeParams: typeof MARATHON_APP_ROUTE_PARAMS !== "undefined" ? MARATHON_APP_ROUTE_PARAMS : ""
    property var books: []
    property bool loaded: false
    property string problem
    property string reading // the open book's title, for the cover
    property var service: Service {
        name: "Reader"
    }
    // Media keeps the audiobooks; one added here is there.
    property var audiobooks: Service {
        name: "Podcasts"
    }
    property QtObject kept: ConfigurationValue {
        key: "/apps/reader/look"
        defaultValue: "{}"
    }
    property QtObject catalogStore: ConfigurationValue {
        key: "/apps/reader/catalogs"
        defaultValue: "[]"
    }
    property QtObject sortStore: ConfigurationValue {
        key: "/apps/reader/sort"
        defaultValue: "title"
    }
    // The owner's own fonts: [{ name, file }], and the one that is chosen.
    property var fonts: []
    readonly property string ownFont: ownLoader.status === FontLoader.Ready ? ownLoader.name : ""
    property FontLoader ownLoader: FontLoader {
        readonly property var font: root.fonts.find(f => f.name === root.look.font)

        source: font ? "file://" + font.file : ""
    }
    readonly property var catalogs: Reading.catalogs(catalogStore.value)
    readonly property var look: Reading.look(kept.value)

    function refresh() {
        service.ask("List", "", [], json => {
            root.books = JSON.parse(json);
            root.loaded = true;
            root.problem = "";
        }, () => {
            root.loaded = true;
            root.problem = qsTr("The books could not be listed.");
        });
    }
    function loadFonts() {
        service.ask("Fonts", "", [], json => {
            const found = JSON.parse(json);
            if (JSON.stringify(found) !== JSON.stringify(root.fonts))
                root.fonts = found;
        });
    }
    function setLook(key, value) {
        kept.value = Reading.changed(look, key, value);
    }

    // A book, where it was left or at `start`; `instead` of the page shown.
    function openBook(path, start, instead) {
        const page = Qt.resolvedUrl(Reading.isPages(path) ? "ComicPage.qml" : "BookPage.qml");
        const values = {
            app: root,
            path: path,
            start: start || null
        };
        if (instead)
            pageStack.replace(page, values);
        else
            pageStack.push(page, values);
    }

    // Audiobooks play in Media, with the headphones' keys and the lock screen.
    function listen() {
        Navigation.launchAppWithRoute("music", "/books", "{}");
    }

    // A file another app opens: Files, or a print in Print To Go.
    function openRoute(route, params) {
        if (route !== "/book")
            return;
        const path = JSON.parse(params || "{}").path;
        if (!path)
            return;
        pageStack.pop(pageStack.find(p => p.objectName === "shelfPage"), PageStackAction.Immediate);
        pageStack.push(Qt.resolvedUrl(Reading.isPages(path) ? "ComicPage.qml" : "BookPage.qml"), {
            app: root,
            path: path
        }, PageStackAction.Immediate);
    }

    appId: "reader"
    Component.onCompleted: {
        refresh();
        if (!Reading.fonts.includes(look.font))
            loadFonts();
        openRoute(route, routeParams);
    }

    Connections {
        target: typeof NavigationRouter !== "undefined" ? NavigationRouter : null
        ignoreUnknownSignals: true

        function onDeepLinkRequested(appId, route, params) {
            if (appId !== root.appId)
                return;
            root.activate();
            root.openRoute(route, JSON.stringify(params || {}));
        }
    }

    cover: Component {
        CoverBackground {
            CoverPlaceholder {
                text: root.reading !== "" ? root.reading : qsTr("Reader")
                icon.source: "image://theme/icon-l-document"
            }
        }
    }
    initialPage: Component {
        ShelfPage {
            app: root
        }
    }
}
