pragma Singleton
import QtQml

QtObject {
    property int revision: 0
    // Ids by number, address or name.
    property var people: ({})

    function personOf(who) {
        return people[who] ?? 0;
    }
    function getContactByNumber(number) {
        return {};
    }
}
