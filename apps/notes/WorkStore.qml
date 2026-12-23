import QtQuick
import QtQuick.LocalStorage

// SableOS: what Notes' copy in the Work space keeps its notes in. The
// settings store the other Notes uses is one for all apps, outside Work.
QtObject {
    id: root

    property string value: ""
    property var _database: LocalStorage.openDatabaseSync("notes", "1", "Notes in Work", 1000000)
    property bool _read: false

    Component.onCompleted: {
        _database.transaction(tx => {
            tx.executeSql("CREATE TABLE IF NOT EXISTS store (id INTEGER PRIMARY KEY, json TEXT NOT NULL)");
            const rows = tx.executeSql("SELECT json FROM store WHERE id = 1").rows;
            if (rows.length > 0)
                root.value = rows.item(0).json;
        });
        _read = true;
    }
    onValueChanged: if (_read)
        _database.transaction(tx => tx.executeSql("INSERT OR REPLACE INTO store VALUES (1, ?)", [value]))
}
