import QtQuick
import QtTest
import MarathonOS.Shell

// A second call while one is up (SableWaitingCall.qml).
TestCase {
    id: tc

    name: "SableWaitingCall"
    when: windowShown
    visible: true
    width: 720
    height: 720

    SableWaitingCall {
        id: window

        anchors.fill: parent
        nameOf: number => number === "+15550100" ? "Alex Rivera" : ""
    }
    SignalSpy {
        id: closedSpy

        target: window
        signalName: "closed"
    }

    function show(state) {
        Modem.calls = JSON.stringify([
            {
                number: "+15550100",
                state: "active",
                incoming: true,
                answeredMs: Date.now() - 134000
            },
            {
                number: "+15550123",
                state: state,
                incoming: true,
                answeredMs: 0
            }
        ]);
    }

    function init() {
        Modem.calls = "[]";
        Modem.callLog = [];
        closedSpy.clear();
    }

    function test_onlyWhileOneWaits() {
        verify(!window.open);
        show("waiting");
        verify(window.open);
        compare(findChild(window, "firstName").text, "Alex Rivera");
        verify(findChild(window, "waitingName").text !== "");
        show("held");
        verify(!window.open);
        compare(closedSpy.count, 1);
        Modem.calls = "nonsense";
        verify(!window.open);
    }

    function test_theThreeAnswers_data() {
        return [
            {
                tag: "hold",
                downs: 0
            },
            {
                tag: "end",
                downs: 1
            },
            {
                tag: "decline",
                downs: 2
            }
        ];
    }

    function test_theThreeAnswers(data) {
        show("waiting");
        tryVerify(() => window.activeFocus);
        for (let i = 0; i < data.downs; i++)
            keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(Modem.callLog, [data.tag]);
        tryVerify(() => findChild(window, "waiting-decline").y > findChild(window, "waiting-end").y && findChild(window, "waiting-end").y > 0);
        mouseClick(findChild(window, "waiting-" + data.tag));
        compare(Modem.callLog, [data.tag, data.tag]);
    }
}
