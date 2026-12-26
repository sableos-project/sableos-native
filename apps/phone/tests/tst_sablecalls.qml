import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../Phone.js" as Phone
import ".."

// SableOS's page for the calls that are up (sable/CallPage.qml).
TestCase {
    id: testCase

    name: "SableCalls"
    when: windowShown
    visible: true
    width: 1440
    height: 2400

    QtObject {
        id: seenStub

        property var value: 0
    }
    Component {
        id: appComponent

        PhoneApp {
            width: 720
            height: 720
            callLogSeen: seenStub
        }
    }

    function init() {
        Telephony.reset();
        Contacts.reset();
        CallHistory.reset();
        Permissions.reset();
        Contacts.contacts = [
            {
                id: 1,
                name: "Alex Rivera",
                phone: "+15550100"
            },
            {
                id: 2,
                name: "Priya Nair",
                phone: "+15550123"
            }
        ];
    }

    function line(number, state, answeredMs) {
        return {
            number: number,
            state: state,
            incoming: false,
            answeredMs: answeredMs || 0
        };
    }

    function set(...calls) {
        Telephony.calls = JSON.stringify(calls);
    }

    // The app in a call with Alex, answered two minutes ago.
    function inCall(size) {
        const app = createTemporaryObject(appComponent, testCase, size || {});
        tryVerify(() => app.pageStack.currentPage !== null);
        app.call("+15550100");
        Telephony.setState("dialing");
        set(line("+15550100", "dialing"));
        tryVerify(() => app.callPage !== null && app.pageStack.currentPage === app.callPage && !app.pageStack.busy);
        set(line("+15550100", "active", Date.now() - 120000));
        Telephony.setState("active");
        Telephony.log = [];
        return app;
    }

    function test_oneCall() {
        const app = inCall();
        const page = app.callPage;
        compare(page.objectName, "callPage");
        compare(findChild(page, "nameLabel").text, "Alex Rivera");
        app.followCall();
        tryVerify(() => /^(1:59|2:0)/.test(findChild(page, "statusLabel").text));
        keyClick("m");
        keyClick("s");
        keyClick("h");
        compare(Telephony.log, ["mute:true", "speaker:true", "hold"]);
        Telephony.setState("held");
        compare(findChild(page, "statusLabel").text, "On hold");
        tryVerify(() => findChild(page, "do-hold").x > findChild(page, "do-mute").x);
        mouseClick(findChild(page, "do-hold"));
        compare(Telephony.log[3], "hold");
        mouseClick(findChild(page, "endCall"));
        compare(Telephony.log[4], "hangup");
        tryVerify(() => app.callPage === null);
    }

    function test_tones() {
        const app = inCall();
        keyClick("d");
        verify(findChild(app.callPage, "tonePad").visible);
        mouseClick(findChild(app.callPage, "tone-5"));
        keyClick("9");
        compare(Telephony.log, ["dtmf:5", "dtmf:9"]);
        compare(findChild(app.callPage, "numberLabel").text, "59");
    }

    function test_twoCalls() {
        const app = inCall();
        const page = app.callPage;
        set(line("+15550123", "active", Date.now() - 21000), line("+15550100", "held", Date.now() - 120000));
        Telephony.activeNumber = "+15550123";
        verify(page.two);
        compare(app.callName, "Priya Nair");
        compare(findChild(page, "call-0").title, "Priya Nair");
        compare(findChild(page, "call-1").title, "Alex Rivera");
        compare(findChild(page, "call-1").detail, "On hold");
        verify(!findChild(page, "do-hold").enabled);
        verify(!findChild(page, "do-add").enabled);
        waitForRendering(page);
        mouseClick(findChild(page, "do-swap"));
        keyClick("j");
        compare(Telephony.log, ["hold", "merge"]);
        // Joined, once the modem says so.
        verify(!page.joined);
        set(line("+15550123", "active", 1), line("+15550100", "active", 1));
        verify(page.joined);
        verify(!findChild(page, "pair").visible);
    }

    // Ending one of two leaves the page with the other.
    function test_endOneOfTwo() {
        const app = inCall();
        const page = app.callPage;
        set(line("+15550123", "active", 1), line("+15550100", "held", 1));
        Telephony.activeNumber = "+15550123";
        page.end();
        compare(Telephony.log, ["hangup"]);
        set(line("+15550100", "held", 1));
        Telephony.activeNumber = "+15550100";
        Telephony.setState("held");
        compare(app.callPage, page);
        compare(findChild(page, "nameLabel").text, "Alex Rivera");
    }

    function test_addCall() {
        const app = inCall();
        keyClick("a");
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage.objectName === "addCallPage");
        app.dialedNumber = "+15550123";
        findChild(app.pageStack.currentPage, "dialPad").call();
        compare(Telephony.log, ["dial:+15550123"]);
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage === app.callPage);
        // It fails: the first is still there.
        set(line("+15550100", "held", 1));
        Telephony.callFailed("no");
        verify(app.callPage !== null);
    }

    function test_listOfCalls() {
        compare(Phone.calls("").length, 0);
        compare(Phone.calls("{").length, 0);
        compare(Phone.calls("{}").length, 0);
        compare(Phone.calls('[{"number":"1"}]').length, 1);
    }

    function test_everyPhone_data() {
        return [
            {
                tag: "q25",
                width: 720,
                height: 660,
                dpi: 280
            },
            {
                tag: "titan2",
                width: 1440,
                height: 1340,
                dpi: 420
            },
            {
                tag: "pixel7",
                width: 1080,
                height: 2200,
                dpi: 420
            }
        ];
    }

    // Nothing lies over anything else, with one call, two, and the keypad.
    function test_everyPhone(data) {
        const app = inCall({
            width: data.width,
            height: data.height
        });
        const page = app.callPage;
        page.design.dpi = data.dpi;
        const controls = findChild(page, "controls");
        const status = findChild(page, "statusLabel");
        const bottom = item => item.mapToItem(page, 0, item.height).y;
        verify(bottom(status) <= controls.y);
        verify(bottom(controls) < findChild(page, "endCall").y);
        page.keypadOpen = true;
        verify(findChild(page, "tone-1").height >= 40 * page.u);
        tryVerify(() => bottom(findChild(page, "tone-0")) > bottom(findChild(page, "tone-7")) && bottom(findChild(page, "tone-0")) <= controls.y + 1);
        page.keypadOpen = false;
        set(line("+15550123", "active", 1), line("+15550100", "held", 1));
        tryVerify(() => bottom(findChild(page, "bothCalls")) <= findChild(page, "pair").y);
    }
}
