pragma Singleton
import QtQml

QtObject {
    property int hints: 0

    function focusHints() {
        return hints;
    }
}
