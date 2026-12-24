pragma Singleton
import QtQml

QtObject {
    property var history: [
        {
            "text": "hello",
            "timestamp": 0
        }
    ]
    property bool cleared: false
    property bool incognito: false
    function clearHistory() {
        cleared = true;
        history = [];
    }
    function deleteItem(index) {
    }
}
