import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Nemo.Configuration 1.0
import "Reading.js" as Reading
import "sable/ui"

// Reader: the books in the owner's folders. sabled finds them, reads them
// and keeps the places.
ApplicationWindow {
    id: root

    property var books: []
    property bool loaded: false
    property string problem
    property string reading // the open book's title, for the cover
    property var service: Service {
        name: "Reader"
    }
    property QtObject kept: ConfigurationValue {
        key: "/apps/reader/look"
        defaultValue: "{}"
    }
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
    function setLook(key, value) {
        kept.value = Reading.changed(look, key, value);
    }

    appId: "reader"
    Component.onCompleted: refresh()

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
