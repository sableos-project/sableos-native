import QtQuick
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"

// A ringing call, and one answered over the lock screen (SableRinging.qml).
TestCase {
    id: tc

    name: "SableRinging"
    when: windowShown
    visible: true
    width: 720
    height: 720

    Component {
        id: overlayComponent

        IncomingCallOverlay {}
    }

    property var overlay: null

    function init() {
        UIStore.opened = [];
        NavigationRouter.deepLinks = [];
        SessionStore.isLocked = false;
        Modem.callMuted = false;
        Modem.speakerphone = false;
        Modem.callState = "incoming";
        overlay = createTemporaryObject(overlayComponent, tc);
        overlay.show("+15550100", "Alex Rivera");
        waitForRendering(overlay);
        failOnWarning(/is not a function|undefined/);
    }

    function press(id) {
        let key = null;
        tryVerify(() => (key = findChild(overlay, "ring-" + id)) !== null && key.width > 0, 3000, id);
        wait(20);
        mouseClick(key);
    }

    function test_answer() {
        compare(findChild(overlay, "callerTitle").text, "Alex Rivera");
        press("answer");
        compare(Modem.callState, "active");
        compare(UIStore.opened, ["phone"]);
    }

    function test_decline() {
        press("decline");
        compare(Modem.callState, "idle");
        compare(UIStore.opened, []);
    }

    function test_declineAndWrite() {
        press("reply");
        compare(Modem.callState, "idle");
        compare(NavigationRouter.deepLinks, [
            {
                appId: "messages",
                params: {
                    number: "+15550100",
                    name: "Alex Rivera"
                }
            }
        ]);
    }

    // Locked, nothing opens the messages; the answered call has its keys.
    function test_locked() {
        SessionStore.isLocked = true;
        verify(findChild(overlay, "ring-reply") === null);
        press("answer");
        verify(overlay.inCall);
        press("mute");
        verify(Modem.callMuted);
        press("speaker");
        verify(Modem.speakerphone);
        press("end");
        compare(Modem.callState, "idle");
    }

    function test_nothingOverlaps_data() {
        return [
            {
                tag: "square",
                h: 720
            },
            {
                tag: "tall",
                h: 1560
            }
        ];
    }

    function test_nothingOverlaps(data) {
        tc.height = data.h;
        waitForRendering(overlay);
        const y = item => item.mapToItem(overlay, 0, 0).y;
        const line = findChild(overlay, "callerLine");
        verify(y(findChild(overlay, "face")) >= 0);
        verify(y(line) + line.height <= y(findChild(overlay, "ring-silence")));
        verify(y(findChild(overlay, "ring-silence")) < y(findChild(overlay, "ring-answer")));
        tc.height = 720;
    }
}
