import QtQuick

// Settings kept in memory: dconf keeps none without a session bus.
QtObject {
    property string key
    property var defaultValue
    property var value: defaultValue
}
