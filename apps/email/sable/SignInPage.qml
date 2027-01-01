pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../MailLogic.js" as Logic
import "Mail.js" as Mail
import "ui"
import "ui/Look.js" as Look

// An account by its address and password. The servers of the big providers
// are known; another's are looked up by the address, and guessed where nobody
// lists them, for one to check.
SablePage {
    id: page

    property var app
    property string provider: "other"
    property string address: ""
    readonly property var mail: app.mail
    readonly property bool known: Logic.presets[provider] !== undefined
    readonly property string email: emailField.text.trim()
    readonly property string password: known ? Logic.appPassword(passwordField.text) : passwordField.text
    property bool showServers: false
    // The address whose servers are being looked up, the one they were last
    // looked up for, and whether to sign in once they are there.
    property string finding: ""
    property string sought: ""
    property bool waiting: false
    property bool pop: false
    property bool deletes: false
    property int incomingSecurity: 1
    property int outgoingSecurity: 1
    property bool busy: false
    property string trouble: ""
    // What was filled in for the address, to tell it from what was typed.
    property var guessed: ({
            incoming: "",
            outgoing: "",
            username: ""
        })

    readonly property var securities: ({
            "0": qsTr("None"),
            "1": qsTr("SSL/TLS"),
            "2": qsTr("STARTTLS")
        })
    readonly property var help: ({
            "gmail": {
                text: qsTr("Google wants an app password here, not your own. Turn on 2-Step Verification, then press Enter to make one."),
                url: "https://myaccount.google.com/apppasswords"
            },
            "yahoo": {
                text: qsTr("Yahoo wants an app password here, not your own. Press Enter to make one under Account Security."),
                url: "https://login.yahoo.com/account/security"
            },
            "icloud": {
                text: qsTr("Apple wants an app-specific password here, not your own. Press Enter to make one."),
                url: "https://account.apple.com/account/manage"
            },
            "fastmail": {
                text: qsTr("Fastmail wants an app password here, not your own. Press Enter to make one."),
                url: "https://app.fastmail.com/settings/security/devicekeys"
            }
        })

    objectName: "signInPage"
    onStatusChanged: {
        if (status !== PageStatus.Active)
            passwordField.hidePassword();
        else if (!passwordField.activeFocus)
            (address === "" ? emailField : passwordField).forceActiveFocus();
    }
    Component.onCompleted: {
        usePreset(provider);
        emailField.text = address;
        find();
    }
    Component.onDestruction: if (busy)
        mail.cancelAccountSetup()
    onEmailChanged: {
        const preset = Logic.presetForEmail(email);
        if (preset !== "" && preset !== provider)
            usePreset(preset);
        else if (!known)
            guess();
    }

    // Asks once for each address, and only for one nobody here knows.
    function find() {
        if (known || !Logic.emailValid(email) || email === sought || Logic.outlookPersonal(email))
            return;
        finding = sought = email;
        mail.findServers(email);
    }

    function useFound(s) {
        const ours = Logic.presetForHost(s.host || "");
        if (ours !== "")
            return usePreset(ours);
        // What was typed meanwhile stays.
        if (!s.host || pop || incomingHost.text !== guessed.incoming || outgoingHost.text !== guessed.outgoing) {
            showServers = true;
            return;
        }
        pop = s.security >= 10;
        incomingHost.text = s.host;
        incomingPort.text = s.port;
        incomingSecurity = s.security % 10;
        outgoingHost.text = s.smtpHost;
        outgoingPort.text = s.smtpPort;
        outgoingSecurity = s.smtpSecurity;
        const name = s.username === email ? "" : s.username;
        if (userField.text === guessed.username)
            userField.text = name;
        guessed = {
            incoming: s.host,
            outgoing: s.smtpHost,
            username: name
        };
    }

    function usePreset(id) {
        const p = Logic.presets[id];
        provider = p ? id : "other";
        if (!p)
            return;
        pop = false;
        incomingHost.text = p.imapHost;
        incomingPort.text = p.imapPort;
        incomingSecurity = p.imapEnc;
        outgoingHost.text = p.smtpHost;
        outgoingPort.text = p.smtpPort;
        outgoingSecurity = p.smtpEnc;
    }

    // Only where nothing else was typed.
    function guess() {
        const g = Object.assign({
            incoming: "",
            outgoing: "",
            username: ""
        }, Mail.guess(email, pop));
        if (incomingHost.text === guessed.incoming)
            incomingHost.text = g.incoming;
        if (outgoingHost.text === guessed.outgoing)
            outgoingHost.text = g.outgoing;
        if (userField.text === guessed.username)
            userField.text = "";
        guessed = g;
    }

    function setPop(on) {
        pop = on;
        incomingPort.text = Mail.incomingPort(incomingSecurity, pop);
        guess();
    }

    function askSecurity(out) {
        menu.show(qsTr("Security"), Logic.encryptions.map(e => ({
                    icon: (out ? outgoingSecurity : incomingSecurity) === e ? "check" : "",
                    name: securities[e],
                    act: () => {
                        if (out) {
                            page.outgoingSecurity = e;
                            outgoingPort.text = Logic.smtpPorts[e];
                        } else {
                            page.incomingSecurity = e;
                            incomingPort.text = Mail.incomingPort(e, page.pop);
                        }
                    }
                })));
    }

    function complain(what, field) {
        trouble = what;
        field.forceActiveFocus();
    }

    function submit() {
        if (waiting) {
            waiting = false;
            return;
        }
        if (busy) {
            mail.cancelAccountSetup();
            return;
        }
        trouble = "";
        if (!Logic.emailValid(email))
            return complain(qsTr("Enter your whole email address, like name@example.com."), emailField);
        if (Logic.outlookPersonal(email))
            return complain(qsTr("Outlook, Hotmail and Live take no passwords here. Their sign-in comes in an update."), emailField);
        if (password === "" || (provider === "gmail" && password.length !== 16))
            return complain(provider === "gmail" ? qsTr("Enter the 16 letters of the app password.") : qsTr("Enter your password."), passwordField);
        find();
        if (finding !== "") {
            waiting = true;
            return;
        }
        if (incomingHost.text.trim() === "" || outgoingHost.text.trim() === "") {
            showServers = true;
            return complain(qsTr("Enter your provider's servers. Their help pages list them."), incomingHost.text.trim() === "" ? incomingHost : outgoingHost);
        }
        busy = mail.addImapAccount(nameField.text.trim() || email, email, incomingHost.text.trim(), parseInt(incomingPort.text) || 0, Mail.incoming(incomingSecurity, pop, deletes), outgoingHost.text.trim(), parseInt(outgoingPort.text) || 0, outgoingSecurity, userField.text.trim() || email, password);
        if (!busy)
            trouble = qsTr("Couldn't start signing in. Close Mail and open it again.");
    }

    // Up and Down go over what is shown.
    function move(by) {
        const rows = Array.from(form.children).filter(c => c.visible && c.takes === true);
        const at = rows.findIndex(c => c.activeFocus);
        const next = rows[at + by];
        if (!next)
            return false;
        next.forceActiveFocus();
        sheet.contentY = Math.max(0, Math.min(sheet.contentHeight - sheet.height, Math.max(next.y + next.height - sheet.height, Math.min(sheet.contentY, next.y))));
        return true;
    }

    component Entry: Field {
        readonly property bool takes: true

        width: form.width
        height: 54 * u
        u: page.u
        onEntered: if (!page.move(1))
            page.submit()
    }
    component Choice: ListRow {
        readonly property bool takes: true

        width: form.width
        contentHeight: 44 * u
        u: page.u
        trailingColor: Look.accent
    }
    component Switch: ToggleRow {
        readonly property bool takes: true

        width: form.width
        contentHeight: 50 * u
        u: page.u
    }

    Connections {
        target: page.mail
        ignoreUnknownSignals: true

        function onServersFound(email, servers) {
            if (email !== page.finding)
                return;
            page.finding = "";
            page.useFound(servers);
            if (!page.waiting)
                return;
            page.waiting = false;
            page.submit();
        }
        function onAccountSetupSucceeded(accountId) {
            page.busy = false;
            passwordField.text = "";
            Notices.show(qsTr("The account was added"));
            page.app.showInbox();
        }
        function onAccountSetupFailed(reason) {
            page.busy = false;
            if (!page.known)
                page.showServers = true;
            if (reason !== "cancelled")
                page.trouble = Logic.setupFailureText(reason, page.provider);
        }
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: ({
                "gmail": qsTr("Gmail"),
                "yahoo": qsTr("Yahoo"),
                "icloud": qsTr("iCloud"),
                "fastmail": qsTr("Fastmail")
            })[page.provider] || qsTr("Another provider")
        note: page.busy ? qsTr("Signing in…") : page.finding !== "" ? qsTr("Finding the servers…") : ""
    }
    SilicaFlickable {
        id: sheet

        anchors {
            top: title.bottom
            bottom: problem.top
        }
        width: parent.width
        contentHeight: form.height
        clip: true

        Column {
            id: form

            width: parent.width
            enabled: !page.busy && !page.waiting
            // Before the page scrolls by them.
            Keys.onDownPressed: event => event.accepted = page.move(1)
            Keys.onUpPressed: event => event.accepted = page.move(-1)

            ListRow {
                readonly property bool takes: true

                objectName: "help"
                width: form.width
                contentHeight: words.height + 16 * page.u
                visible: page.known
                u: page.u
                Accessible.name: words.text
                onClicked: Qt.openUrlExternally(page.help[page.provider].url)

                Text {
                    id: words

                    x: 16 * page.u
                    y: 8 * page.u
                    width: parent.width - 2 * x
                    text: page.known ? page.help[page.provider].text : ""
                    wrapMode: Text.Wrap
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 15 * page.u
                }
            }
            Entry {
                id: emailField

                objectName: "emailField"
                label: qsTr("Email address")
                hint: "name@example.com" // i18n: literal
                input.inputMethodHints: Qt.ImhEmailCharactersOnly | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
                input.onActiveFocusChanged: if (!input.activeFocus)
                    page.find()
            }
            Entry {
                id: passwordField

                objectName: "passwordField"
                label: page.known ? qsTr("App password") : qsTr("Password")
                secret: true
                allowPasswordReveal: true
            }
            Entry {
                id: nameField

                objectName: "nameField"
                label: qsTr("Your name")
                hint: qsTr("As others see it")
                input.inputMethodHints: Qt.ImhNone
            }
            Switch {
                objectName: "serverSwitch"
                title: qsTr("Server settings")
                detail: page.showServers ? "" : incomingHost.text
                on: page.showServers
                onToggled: page.showServers = !page.showServers
            }
            ListHeading {
                width: form.width
                visible: page.showServers
                u: page.u
                text: qsTr("Incoming mail")
            }
            Choice {
                objectName: "kindRow"
                visible: page.showServers && !page.known
                title: qsTr("Kind")
                trailing: page.pop ? "POP3" : "IMAP" // i18n: literal
                onClicked: page.setPop(!page.pop)
            }
            Entry {
                id: incomingHost

                objectName: "incomingHost"
                visible: page.showServers
                label: qsTr("Server")
                hint: page.pop ? "pop.example.com" : "imap.example.com" // i18n: literal
                input.inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase
            }
            Choice {
                objectName: "incomingSecurity"
                visible: page.showServers
                title: qsTr("Security")
                trailing: page.securities[page.incomingSecurity]
                onClicked: page.askSecurity(false)
            }
            Entry {
                id: incomingPort

                objectName: "incomingPort"
                visible: page.showServers
                label: qsTr("Port")
                text: "993"
                input.inputMethodHints: Qt.ImhDigitsOnly
            }
            Switch {
                objectName: "deleteSwitch"
                visible: page.showServers && page.pop
                title: qsTr("Delete from the server too")
                detail: page.deletes ? qsTr("What you delete here is gone everywhere") : qsTr("Your other devices keep what you delete here")
                on: page.deletes
                onToggled: page.deletes = !page.deletes
            }
            ListHeading {
                width: form.width
                visible: page.showServers
                u: page.u
                text: qsTr("Outgoing mail")
            }
            Entry {
                id: outgoingHost

                objectName: "outgoingHost"
                visible: page.showServers
                label: qsTr("Server")
                hint: "smtp.example.com" // i18n: literal
                input.inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase
            }
            Choice {
                objectName: "outgoingSecurity"
                visible: page.showServers
                title: qsTr("Security")
                trailing: page.securities[page.outgoingSecurity]
                onClicked: page.askSecurity(true)
            }
            Entry {
                id: outgoingPort

                objectName: "outgoingPort"
                visible: page.showServers
                label: qsTr("Port")
                text: "465"
                input.inputMethodHints: Qt.ImhDigitsOnly
            }
            Entry {
                id: userField

                objectName: "userField"
                visible: page.showServers
                label: qsTr("User name")
                hint: page.email || qsTr("The email address")
                input.inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
            }
        }

        VerticalScrollDecorator {}
    }
    Text {
        id: problem

        objectName: "problem"
        anchors.bottom: bar.top
        x: 16 * page.u
        width: parent.width - 2 * x
        // Clear of the round button.
        height: text === "" ? 0 : contentHeight + 22 * page.u
        topPadding: 8 * page.u
        text: page.trouble
        wrapMode: Text.Wrap
        color: Look.alert
        font.family: Theme.fontFamily
        font.pixelSize: 15 * page.u
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "submit",
                icon: page.busy || page.waiting ? "close" : "check",
                name: page.busy || page.waiting ? qsTr("Cancel") : qsTr("Sign in"),
                main: true
            }
        ]
        onPicked: page.submit()
    }
}
