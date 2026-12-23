import QtQuick
import Nemo.DBus 2.0

// One of SableOS's services (sable/crates/sabled), or another on the session
// bus. `ask("Save", "s", [text], done, failed)` calls a method, with a D-Bus
// type for each value.
Item {
    id: service

    property string name // "Tasks" for org.sableos.Tasks
    property alias service: bus.service
    property alias path: bus.path
    property alias iface: bus.iface

    function ask(method, types, values, done, failed) {
        const args = (values || []).map((value, i) => ({
                    type: types[i],
                    value: value
                }));
        bus.typedCall(method, args, done || (() => {}), failed || (() => {}));
    }

    DBusInterface {
        id: bus

        service: "org.sableos." + service.name
        path: "/org/sableos/" + service.name
        iface: "org.sableos." + service.name + "1"
    }
}
