pragma Singleton
import QtQml

QtObject {
    property bool hasModem: true
    property var sims: []
    property int textsSim: 1
    property int dataSim: 1

    function chooseSim(slot) {
        textsSim = slot;
    }
}
