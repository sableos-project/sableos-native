import MarathonOS.Shell
import QtQuick

// Two short presses of the power key open the camera, whatever the first one
// did to the screen. Settings > Lock turns it off (keys/powerTwice).
QtObject {
    id: root

    property bool busy: false
    // The longest between letting the key go and pressing it again.
    property int gap: 350
    property double letGo: 0
    // The press now down opened the camera.
    property bool opened: false

    // The key went down: true when that is the second press.
    function pressed(): bool {
        const second = !busy && Date.now() - letGo < gap && String(SettingsManagerCpp.get("keys/powerTwice", "true")) === "true";
        letGo = 0;
        opened = second;
        return second;
    }

    // The key went up after a `brief` press, not one that opened the power
    // menu: true when the press has done its work.
    function released(brief: bool): bool {
        const done = opened;
        opened = false;
        letGo = done || !brief ? 0 : Date.now();
        return done;
    }
}
