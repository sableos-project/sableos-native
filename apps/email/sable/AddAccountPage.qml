pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../MailLogic.js" as Logic
import "ui"
import "ui/Look.js" as Look

// Whose mail to add. Google and Microsoft sign in through the browser where
// the mail service can; the others take an app password.
SablePage {
    id: page

    property var app
    readonly property var mail: app.mail
    property string waitingFor: ""
    property string trouble: ""
    readonly property var providers: [
        {
            id: "gmail",
            name: qsTr("Gmail")
        },
        {
            id: "yahoo",
            name: qsTr("Yahoo")
        },
        {
            id: "icloud",
            name: qsTr("iCloud")
        },
        {
            id: "fastmail",
            name: qsTr("Fastmail")
        },
        {
            id: "outlook",
            name: qsTr("Outlook and Hotmail")
        },
        {
            id: "other",
            name: qsTr("Another provider"),
            note: qsTr("Any with IMAP or POP")
        }
    ]

    objectName: "addAccountPage"
    Component.onCompleted: mail.checkOAuthProviders()
    Component.onDestruction: if (waitingFor !== "")
        mail.cancelOAuthLogin()
    onStatusChanged: if (status === PageStatus.Active) {
        list.currentIndex = Math.max(0, list.currentIndex);
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    function browser(id) {
        return mail.oauthProviders.indexOf(id) >= 0;
    }

    function note(provider) {
        if (waitingFor === provider.id)
            return qsTr("Go on in the browser. Enter here cancels.");
        if (browser(provider.id))
            return qsTr("Signs in through the browser");
        if (provider.id === "outlook")
            return qsTr("Its sign-in comes in an update");
        return provider.note || qsTr("With an app password");
    }

    function choose(id) {
        trouble = "";
        if (waitingFor !== "") {
            mail.cancelOAuthLogin();
            waitingFor = "";
        } else if (browser(id)) {
            waitingFor = id;
            if (!mail.startOAuthLogin(id)) {
                waitingFor = "";
                trouble = qsTr("Sign-in couldn't start. Try again.");
            }
        } else if (id === "outlook") {
            Notices.show(qsTr("Outlook takes no app passwords. Its sign-in comes in an update."));
        } else {
            pageStack.push(Qt.resolvedUrl("SignInPage.qml"), {
                app: app,
                provider: id
            });
        }
    }

    Connections {
        target: page.mail
        ignoreUnknownSignals: true

        function onOauthAuthUrlReady(url) {
            Qt.openUrlExternally(url);
        }
        function onOauthLoginSucceeded(accountId) {
            page.waitingFor = "";
            page.app.showInbox();
        }
        function onOauthLoginFailed(code, message) {
            page.waitingFor = "";
            page.trouble = code === "cancelled" ? "" : Logic.oauthErrorText(code, message);
        }
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Add an account")
    }
    SilicaListView {
        id: list

        objectName: "providers"
        anchors {
            top: title.bottom
            bottom: problem.top
        }
        width: parent.width
        clip: true
        model: page.providers
        delegate: ListRow {
            required property var modelData

            objectName: "provider-" + modelData.id
            width: list.width
            contentHeight: 54 * u
            u: page.u
            title: modelData.name
            detail: page.note(modelData)
            detailColor: page.waitingFor === modelData.id ? Look.accent : Look.muted
            onClicked: page.choose(modelData.id)
        }
    }
    Text {
        id: problem

        objectName: "problem"
        anchors.bottom: parent.bottom
        x: 16 * page.u
        width: parent.width - 2 * x
        height: text === "" ? 0 : contentHeight + 20 * page.u
        topPadding: 8 * page.u
        text: page.trouble
        wrapMode: Text.Wrap
        color: Look.alert
        font.family: Theme.fontFamily
        font.pixelSize: 15 * page.u
    }
}
