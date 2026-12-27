pragma Singleton
import QtQml

QtObject {
    property var launches: []
    function launchApp(id) {
        launches = launches.concat([id]);
    }
}
