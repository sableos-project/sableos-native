import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0

// Opening the phone with the owner's face: learn it, learn it again, forget it.
RowsPage {
    id: page

    property bool removing: false

    function add() {
        const dialog = pageStack.push(Qt.resolvedUrl("../pages/RemotePinDialog.qml"), {
            title: qsTr("Face unlock"),
            message: qsTr("Enter your PIN, then hold the phone upright, at arm's length, with light on your face."),
            acceptText: qsTr("Next")
        });
        dialog.accepted.connect(() => learning.pin = dialog.pin);
    }

    function remove() {
        const dialog = pageStack.push(Qt.resolvedUrl("../pages/RemotePinDialog.qml"), {
            title: qsTr("Face unlock"),
            message: qsTr("Enter your PIN to make the phone forget your face."),
            acceptText: qsTr("Remove")
        });
        dialog.accepted.connect(() => {
            page.removing = true;
            Security.deleteFace(dialog.pin);
        });
    }

    objectName: "facePage"
    title: qsTr("Face unlock")
    note: removing ? qsTr("Checking…") : ""
    rows: [
        {
            id: "learn",
            icon: "person",
            title: Security.faceEnrolled ? qsTr("Look again") : qsTr("Set up"),
            detail: Security.faceEnrolled ? qsTr("If the phone often doesn't know you, or you look different") : qsTr("Takes about 20 seconds. The first time also downloads 39 MB"),
            busy: page.removing,
            act: () => page.add()
        },
        Security.faceEnrolled && Security.faceBlocked === "attempts" ? {
            id: "blocked",
            icon: "alert",
            alert: true,
            note: true,
            title: qsTr("Off until you use your PIN"),
            detail: qsTr("The camera saw 5 faces that aren't yours.")
        } : null,
        {
            id: "how",
            icon: "info",
            note: true,
            title: qsTr("Opens the lock screen only"),
            detail: qsTr("Vault and changes to your security still ask for your PIN, and so does the phone after a restart.")
        },
        {
            id: "photo",
            icon: "alert",
            note: true,
            title: qsTr("Less safe than a PIN"),
            detail: qsTr("The front camera is an ordinary one: a good photo of you, or someone who looks like you, may open the phone.")
        },
        {
            id: "private",
            icon: "shield",
            note: true,
            title: qsTr("Stays on this phone"),
            detail: qsTr("No picture is kept, only the numbers that tell your face from others.")
        }
    ].filter(r => r)
    more: [Security.faceEnrolled && !removing ? {
            icon: "delete",
            name: qsTr("Remove my face"),
            act: () => page.remove()
        } : null]

    // Once the PIN dialog has gone.
    QtObject {
        id: learning

        property string pin: ""
    }
    onStatusChanged: {
        if (status !== PageStatus.Active || learning.pin === "")
            return;
        const pin = learning.pin;
        learning.pin = "";
        pageStack.push(Qt.resolvedUrl("FaceLearnPage.qml"), {
            pin: pin
        });
    }

    Connections {
        target: Security

        function onFaceDeleted() {
            page.removing = false;
            Notices.show(qsTr("Your face is forgotten"));
        }
        function onFaceFailed(reason) {
            if (page.removing)
                Notices.show(reason);
            page.removing = false;
        }
    }
}
