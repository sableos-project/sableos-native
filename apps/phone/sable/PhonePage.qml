pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../Phone.js" as Phone
import "People.js" as People
import "ui"
import "ui/Look.js" as Look
import "ui/Sims.js" as Sims

// Phone: the calls, by day, and the dial pad. Typing a name or a number
// searches people and calls; a digit on the calls page starts dialling.
SablePage {
    id: page

    property var desk
    readonly property var phone: desk.host
    property string tab: "calls"
    readonly property bool calls: tab === "calls"
    // The SIM whose calls are listed, 0 for both; a search looks through all.
    property int simShown: 0
    readonly property bool twoSims: Telephony.sims.length > 1
    readonly property var shown: !twoSims || simShown === 0 ? phone.callHistory : phone.callHistory.filter(c => c.sim === simShown)
    readonly property var rows: search.text.trim() !== "" ? People.searchRows(desk.contacts, phone.callHistory, desk.names, search.text, desk.byLast) : People.callRows(shown, desk.names, "")

    // As PhoneApp asks for Marathon's page: 0 is the dialer, 1 the calls.
    readonly property QtObject tabs: QtObject {
        readonly property int currentIndex: page.calls ? 1 : 0

        function moveTo(index) {
            page.show(index === 0 ? "pad" : "calls");
        }
    }

    objectName: "phonePage"

    function show(id) {
        if (!calls || id !== "calls")
            search.clear();
        tab = id;
        list.currentIndex = -1;
        page.forceActiveFocus();
    }

    // Seen while it is on screen, and missed calls that come in then too.
    readonly property bool seeing: calls && status === PageStatus.Active && Application.state === Qt.ApplicationActive
    function _seen() {
        if (seeing && phone.missedCount > 0)
            phone.markCallLogSeen();
    }
    onSeeingChanged: Qt.callLater(_seen)
    Connections {
        target: page.phone

        function onMissedCountChanged() {
            Qt.callLater(page._seen);
        }
    }
    onStatusChanged: if (status === PageStatus.Active)
        phone.requestContacts()

    function dayName(section) {
        if (section === "people")
            return qsTr("Contacts");
        const today = new Date();
        const yesterday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1);
        if (section === String(People.day(today)))
            return qsTr("Today");
        if (section === String(People.day(yesterday)))
            return qsTr("Yesterday");
        const n = Number(section);
        const date = new Date(Math.floor(n / 10000), Math.floor(n / 100) % 100 - 1, n % 100);
        // This week by its day, before that by its date.
        return today - date < 6.5 * 86400000 ? date.toLocaleDateString(Qt.locale(), "dddd") : date.toLocaleDateString(Qt.locale(), Locale.LongFormat);
    }

    function kindOf(type) {
        switch (type) {
        case "missed":
            return qsTr("Missed");
        case "rejected":
            return qsTr("Declined");
        case "blocked":
            return qsTr("Blocked");
        case "outgoing":
            return qsTr("Outgoing");
        }
        return qsTr("Incoming");
    }

    function open(row) {
        if (row.section === "people")
            desk.callPerson(row.contact, menu);
        else if (row.number !== "")
            phone.call(row.number);
    }

    function rowMenu(row) {
        if (row.section === "people")
            return menu.show(row.contact.name, desk.personActions(row.contact));
        const known = row.number !== "";
        menu.show(row.name || Phone.format(row.number) || qsTr("Hidden number"), (known ? desk.callLines(row.number) : []).concat([known ? {
                icon: "keypad",
                name: qsTr("Edit before calling"),
                act: () => {
                    phone.dialedNumber = row.number;
                    page.show("pad");
                }
            } : null, row.contact ? {
                icon: "book",
                name: qsTr("Open contact"),
                act: () => desk.openPerson(row.contact)
            } : known ? {
                icon: "add-person",
                name: qsTr("Add to contacts"),
                act: () => desk.edit(null, row.number)
            } : null], known ? desk.numberActions(row.number, row.name) : [], [
            {
                icon: "delete",
                name: qsTr("Delete from calls"),
                act: () => row.ids.forEach(id => CallHistory.deleteCall(id))
            }
        ]));
    }

    function mainMenu() {
        const number = phone.dialedNumber;
        menu.show("", [!calls && number !== "" && !desk.contactOf(number) ? {
                icon: "add-person",
                name: qsTr("Add to contacts"),
                act: () => desk.edit(null, number)
            } : null, !calls && Phone.dialable(Clipboard.text) !== "" ? {
                icon: "copy",
                name: qsTr("Paste number"),
                act: () => phone.dialedNumber += Phone.dialable(Clipboard.text)
            } : null,
            {
                icon: "speed",
                name: qsTr("Speed dial"),
                act: () => desk.page("SpeedDialPage.qml")
            },
            {
                icon: "block",
                name: qsTr("Blocked callers"),
                act: () => desk.page("RulesPage.qml")
            },
            {
                icon: "bell",
                name: qsTr("Ringtones"),
                act: () => desk.page("RingsPage.qml")
            },
            calls && twoSims ? {
                icon: "calls",
                name: qsTr("Show calls of"),
                act: () => menu.show(qsTr("Show calls of"), Sims.filters(Telephony.sims).map(f => ({
                                icon: "calls",
                                name: f.name,
                                key: Number(f.id) === simShown ? qsTr("Now") : "",
                                act: () => simShown = Number(f.id)
                            })))
            } : null, Telephony.sims.length > 1 ? {
                icon: "call",
                name: qsTr("SIM for calls"),
                act: () => menu.show(qsTr("SIM for calls"), Sims.defaults(Telephony.sims, "call", Telephony.callsSim, slot => Telephony.chooseSim(slot)).concat([
                        {
                            icon: "settings",
                            name: qsTr("Rules for some numbers"),
                            act: () => desk.page("SimRulesPage.qml")
                        }
                    ]))
            } : null,
            {
                icon: "voicemail",
                name: qsTr("Voicemail number"),
                act: () => desk.page("NumberDialog.qml", {
                        purpose: "voicemail"
                    })
            },
            calls && phone.callHistory.length > 0 ? {
                icon: "delete",
                name: qsTr("Clear all calls"),
                act: () => clearing.execute(qsTr("Cleared calls"), () => CallHistory.clearHistory())
            } : null]);
    }

    RemorsePopup {
        id: clearing
    }

    keyed: event => {
        if (event.modifiers & Qt.ControlModifier)
            return false;
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Right:
            show(calls ? "pad" : "calls");
            return true;
        case Qt.Key_Menu:
            if (calls && list.activeFocus && rows[list.currentIndex])
                rowMenu(rows[list.currentIndex]);
            else
                mainMenu();
            return true;
        }
        if (!calls)
            return pad.key(event);
        if (event.isAutoRepeat)
            return search.hold(event);
        if (event.key === Qt.Key_Down && !list.activeFocus) {
            page.enterList();
            return true;
        }
        if (/^[0-9*#+]$/.test(event.text)) {
            show("pad");
            pad.type(event.text);
            return true;
        }
        if (/^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
            search.start(event.text);
            return true;
        }
        return false;
    }

    function enterList() {
        if (list.count === 0)
            return;
        list.currentIndex = 0;
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Phone")
        icon: page.calls ? "search" : ""
        iconName: qsTr("Search")
        onIconClicked: search.start("")
    }
    // A call goes on behind the app's pages.
    MouseArea {
        id: returnToCall

        objectName: "returnToCall"
        anchors.top: title.bottom
        width: parent.width
        height: visible ? 38 * page.u : 0
        visible: page.phone.inCall && !page.phone.callPage
        onClicked: page.phone.showCallPage()
        Accessible.role: Accessible.Button
        Accessible.name: qsTr("Return to the call")
        Accessible.onPressAction: clicked(null)

        Rectangle {
            anchors.fill: parent
            color: Look.call
        }
        Text {
            anchors.centerIn: parent
            text: qsTr("Return to the call")
            color: Look.black
            font.family: Theme.fontFamily
            font.pixelSize: 16 * page.u
            font.weight: Font.DemiBold
        }
    }
    SearchBar {
        id: search

        objectName: "searchBar"
        anchors.top: returnToCall.bottom
        width: parent.width
        visible: page.calls
        u: page.u
        prompt: qsTr("Name or number")
        onHeld: letter => {
            page.forceActiveFocus();
            page.desk.speedDial(letter);
        }
        onEntered: page.enterList()
        onClosed: page.forceActiveFocus()
    }

    TabRow {
        id: simTabs

        objectName: "simTabs"
        anchors.top: search.visible ? search.bottom : returnToCall.bottom
        width: parent.width
        u: page.u
        visible: page.calls && page.twoSims && search.text.trim() === ""
        height: visible ? 36 * u : 0
        names: Sims.filters(Telephony.sims)
        current: String(page.simShown)
        onPicked: id => {
            page.simShown = Number(id);
            list.currentIndex = -1;
            page.forceActiveFocus();
        }
    }

    Item {
        anchors {
            top: simTabs.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "calls"
            anchors.fill: parent
            visible: page.calls
            model: page.rows
            currentIndex: -1
            section.property: "section"
            section.delegate: ListHeading {
                required property string section

                u: page.u
                text: page.dayName(section)
            }
            delegate: Loader {
                id: slot

                required property var modelData
                required property int index

                width: list.width
                sourceComponent: modelData.section === "people" ? person : call
                onActiveFocusChanged: if (activeFocus && item && !item.activeFocus)
                    item.forceActiveFocus()

                Component {
                    id: person

                    PersonRow {
                        objectName: "personRow"
                        width: slot.width
                        u: page.u
                        contact: slot.modelData.contact
                        onClicked: page.open(slot.modelData)
                        onMenuRequested: page.rowMenu(slot.modelData)
                    }
                }
                Component {
                    id: call

                    ListRow {
                        id: row

                        readonly property var data_: slot.modelData
                        readonly property bool missed: data_.type === "missed"

                        objectName: "callRow"
                        width: slot.width
                        u: page.u
                        lead: 56
                        tail: number.visible ? 60 : 16
                        strong: missed
                        title: (data_.name || Phone.format(data_.number) || qsTr("Hidden number")) + (data_.ids.length > 1 ? " (" + data_.ids.length + ")" : "")
                        detail: [page.kindOf(data_.type), data_.name ? Phone.format(data_.number) : "", data_.duration > 0 && data_.ids.length === 1 ? Phone.duration(data_.duration) : ""].filter(t => t !== "").join(" · ")
                        detailColor: missed ? Look.alert : Look.muted
                        trailing: data_.at > 0 ? new Date(data_.at).toLocaleTimeString(Qt.locale(), Locale.ShortFormat) : ""
                        trailingColor: missed ? Look.accent : Look.muted
                        onClicked: page.open(data_)
                        onMenuRequested: page.rowMenu(data_)

                        SableIcon {
                            x: 18 * row.u
                            y: (row.contentHeight - height) / 2
                            name: row.data_.type === "blocked" ? "block" : row.data_.type === "outgoing" ? "outgoing" : row.missed || row.data_.type === "rejected" ? "missed" : "incoming"
                            size: 24 * row.u
                            color: row.missed ? Look.alert : Look.ink
                        }
                        MouseArea {
                            id: number

                            objectName: "callBack"
                            anchors.right: parent.right
                            anchors.rightMargin: 10 * row.u
                            width: 44 * row.u
                            height: row.contentHeight
                            visible: row.data_.number !== ""
                            onClicked: page.open(row.data_)
                            Accessible.ignored: true

                            SableIcon {
                                anchors.centerIn: parent
                                name: "call"
                                size: 23 * row.u
                                color: Look.callText
                            }
                        }
                    }
                }
            }

            VerticalScrollDecorator {}
        }

        EmptyNote {
            u: page.u
            visible: page.calls && list.count === 0
            title: search.text.trim() !== "" ? qsTr("Nobody found") : page.phone.callHistory.length > 0 ? qsTr("No calls on this SIM") : qsTr("No calls yet")
            text: search.text.trim() !== "" || page.phone.callHistory.length > 0 ? "" : qsTr("Type a name or a number to call.")
        }

        DialPad {
            id: pad

            objectName: "dialPad"
            anchors.fill: parent
            visible: !page.calls
            u: page.u
            desk: page.desk
            onMenuRequested: page.mainMenu()
        }
    }

    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "calls",
                icon: "calls",
                name: qsTr("Calls"),
                on: page.calls,
                count: page.calls ? 0 : page.phone.missedCount
            },
            {
                id: "pad",
                icon: "keypad",
                name: qsTr("Dial pad"),
                on: !page.calls
            },
            {
                id: "voicemail",
                icon: "voicemail",
                name: qsTr("Voicemail")
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            if (id === "voicemail")
                page.desk.callVoicemail();
            else if (id === "menu")
                page.mainMenu();
            else
                page.show(id);
        }
    }
}
