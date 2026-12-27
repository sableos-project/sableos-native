pragma Singleton
import QtQml

QtObject {
    property bool hasActiveCalls: false
    property var wakelocks: []
    function acquireWakelock(name) {
        wakelocks = wakelocks.filter(n => n !== name).concat([name]);
        return true;
    }
    function releaseWakelock(name) {
        wakelocks = wakelocks.filter(n => n !== name);
        return true;
    }
    property bool isCharging: false
    property bool isPluggedIn: false
    property int batteryLevel: 82
    property int estimatedBatteryTime: -1
    property bool isPowerSaveMode: false
    property string powerProfile: "balanced"
}
