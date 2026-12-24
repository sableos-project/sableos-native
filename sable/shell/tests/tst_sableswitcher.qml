import QtQuick
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"

// Frames, home: what is pressed there is reached, with apps open and without.
TestCase {
    id: tc

    name: "SableSwitcher"
    when: windowShown
    visible: true
    width: 720
    height: 604

    Component {
        id: switcherComponent

        MarathonTaskSwitcher {
            width: tc.width
            height: tc.height
        }
    }

    function test_theSpeakerIsPressed_data() {
        return [
            {
                tag: "nothing open",
                tasks: 0
            },
            {
                tag: "an app open",
                tasks: 1
            }
        ];
    }

    function test_theSpeakerIsPressed(data) {
        Tasks.clear();
        for (let i = 0; i < data.tasks; ++i)
            Tasks.append({
                taskId: "task" + i,
                appId: "app" + i,
                title: "App " + i,
                icon: "",
                type: "marathon",
                surfaceId: -1
            });
        const switcher = createTemporaryObject(switcherComponent, tc);
        const speaker = findChild(switcher, "homeProfile");
        tryVerify(() => speaker.visible && speaker.width > 0);
        waitForRendering(switcher);
        const asked = SableLook.profilesAsked;
        const at = speaker.mapToItem(switcher, speaker.width / 2, speaker.height / 2);
        mouseClick(switcher, at.x, at.y);
        compare(SableLook.profilesAsked, asked + 1);
    }
}
