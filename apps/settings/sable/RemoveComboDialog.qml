import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0

// The PIN, to take the trackpad pattern away.
Dialog {
    property alias pin: field.text

    canAccept: pin.length >= 4

    Column {
        width: parent.width

        DialogHeader {
            acceptText: qsTr("Remove")
            title: qsTr("Remove trackpad pattern")
        }
        PasswordField {
            id: field

            width: parent.width
            label: qsTr("PIN")
            placeholderText: qsTr("Your PIN")
            inputMethodHints: Qt.ImhDigitsOnly
            focus: true
        }
    }
}
