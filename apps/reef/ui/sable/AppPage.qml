pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Shipwright.Reef 1.0
import "../components/Texts.js" as Texts
import "ui"
import "ui/Look.js" as Look

// An app: what it is, what it may use, and putting it on the phone. Enter
// presses the button, U updates, D removes, G shows the pictures, W its site.
SablePage {
    id: page

    property string packageName
    readonly property var pkg: {
        void Reef.revision;
        return Reef.packageDetails(packageName);
    }
    // The list's row has the progress, and knows a finished install first.
    readonly property var row: {
        void Reef.revision;
        return Reef.appRow(packageName);
    }
    readonly property string found: row.installState || pkg.installState || ""
    readonly property bool installed: found !== "" && found !== "not_installed"
    readonly property bool updatable: found === "update_available"
    readonly property string job: row.jobState || ""
    readonly property bool working: job === "pending" || job === "installing" || job === "removing" || job === "cancelling"
    readonly property bool canBuy: (pkg.licenceModel === "one_off" || pkg.licenceModel === "subscription") && !pkg.licensed && Texts.isHttps(pkg.purchaseUrl)
    readonly property var changes: Texts.changelog(pkg.changelogJson)
    readonly property var warnings: (pkg.notices || []).map(n => Texts.notice(n)).filter(t => t !== "").concat(services(), phoneChanges())
    readonly property var uses: {
        const android = (pkg.abilities || []).map(a => Texts.ability(a)).filter(t => t !== "");
        return android.length > 0 ? android : (pkg.permissions || []).map(p => Texts.permission(p).label);
    }

    objectName: "appPage"

    function services() {
        return JSON.parse(pkg.servicesJson || "[]").map(s => qsTr("%1 (%2)").arg(s.description || s.name).arg(Texts.startsText(s.starts)));
    }

    function phoneChanges() {
        return JSON.parse(pkg.systemChangesJson || "[]").map(c => c.description);
    }

    // The buttons there are now: the first is the one Enter presses.
    readonly property var actions: {
        const out = [];
        if (job === "pending" || job === "installing")
            out.push("cancel");
        if (working)
            return out;
        if (updatable)
            out.push("update");
        if (installed)
            out.push("open");
        else if (pkg.installable === true && !row.blocked)
            out.push("install");
        if (canBuy && installed)
            out.push("buy");
        return out;
    }
    readonly property var names: ({
            cancel: qsTr("Cancel"),
            update: qsTr("Update"),
            open: qsTr("Open"),
            install: qsTr("Install"),
            buy: qsTr("Buy")
        })

    function act(id) {
        switch (id) {
        case "cancel":
            Reef.cancel(packageName);
            break;
        case "update":
            Reef.update(packageName);
            break;
        case "open":
            Reef.open(packageName);
            break;
        case "install":
            Reef.install(packageName);
            break;
        case "buy":
            const url = Reef.buyUrl(packageName);
            if (url === "")
                Notices.show(Texts.message(Reef.lastError));
            else
                Texts.openHttps(url);
        }
    }

    function remove() {
        remorse.execute(qsTr("Removing %1").arg(pkg.title), () => Reef.uninstall(page.packageName));
    }

    readonly property bool removable: installed && !working && pkg.installable === true

    function pictures(index) {
        pageStack.push(Qt.resolvedUrl("../pages/ScreenshotPage.qml"), {
            paths: pkg.screenshotPaths,
            startIndex: index
        });
    }

    function status() {
        if (job === "failed")
            return row.jobError ? qsTr("Couldn't finish: %1").arg(row.jobError) : qsTr("Couldn't finish.");
        if (job === "pending")
            return qsTr("Waiting");
        if (job === "removing")
            return qsTr("Removing");
        if (job === "cancelling")
            return qsTr("Stopping");
        if (job === "installing")
            return row.jobPercent >= 0 ? qsTr("Installing, %1%").arg(row.jobPercent) : qsTr("Installing");
        if (updatable)
            return qsTr("%1 installed, %2 available").arg(pkg.installedVersion).arg(pkg.updateVersion || pkg.version);
        if (installed)
            return qsTr("Installed, up to date");
        if (row.blocked)
            return qsTr("This phone can't run it");
        if (pkg.installable !== true)
            return qsTr("It can't be installed on this phone");
        return row.desktopOnly ? qsTr("A desktop app: it may not fit this screen") : "";
    }

    function mainMenu() {
        menu.show(pkg.title || "", actions.map(id => ({
                    icon: id === "open" ? "play" : id === "cancel" ? "close" : "download",
                    name: names[id],
                    key: id === "update" ? "U" : "",
                    act: () => page.act(id)
                })).concat([(pkg.screenshotPaths || []).length > 0 ? {
                icon: "picture",
                name: qsTr("Pictures"),
                key: "G",
                act: () => page.pictures(0)
            } : null, Texts.isHttps(pkg.homepage) ? {
                icon: "world",
                name: qsTr("Website"),
                key: "W",
                act: () => Texts.openHttps(page.pkg.homepage)
            } : null, Texts.isHttps(pkg.source) ? {
                icon: "terminal",
                name: qsTr("Source code"),
                act: () => Texts.openHttps(page.pkg.source)
            } : null, removable ? {
                icon: "delete",
                name: qsTr("Remove"),
                key: "D",
                act: page.remove
            } : null]));
    }

    keyed: event => {
        const step = 90 * page.u;
        const to = y => flick.contentY = Math.max(0, Math.min(y, flick.contentHeight - flick.height));
        switch (event.key) {
        case Qt.Key_Down:
            to(flick.contentY + step);
            return true;
        case Qt.Key_Up:
            to(flick.contentY - step);
            return true;
        case Qt.Key_Space:
            to(flick.contentY + flick.height * 0.8);
            return true;
        }
        if (event.isAutoRepeat)
            return false;
        switch (event.key) {
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
            if (actions.length > 0)
                act(actions[0]);
            return true;
        case Qt.Key_U:
            if (updatable && !working)
                act("update");
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
            if (removable)
                remove();
            return true;
        case Qt.Key_G:
            if ((pkg.screenshotPaths || []).length > 0)
                pictures(0);
            return true;
        case Qt.Key_W:
            Texts.openHttps(pkg.homepage);
            return true;
        case Qt.Key_T:
            to(0);
            return true;
        case Qt.Key_B:
            to(flick.contentHeight);
            return true;
        case Qt.Key_Menu:
            mainMenu();
            return true;
        }
        return false;
    }
    Component.onCompleted: Reef.loadDetails(packageName)
    onStatusChanged: if (status === PageStatus.Active)
        forceActiveFocus()

    component Words: Text {
        x: 16 * page.u
        width: page.width - 2 * x
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 15 * page.u
    }
    component Part: Column {
        id: part

        property string title
        default property alias inside: body.data

        width: page.width

        ListHeading {
            width: page.width
            u: page.u
            text: part.title
        }
        Column {
            id: body

            width: page.width
            topPadding: 8 * page.u
            bottomPadding: 12 * page.u
            spacing: 5 * page.u
        }
    }

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.pkg.title || ""
        icon: "menu"
        iconName: qsTr("More")
        onIconClicked: page.mainMenu()
    }
    Flickable {
        id: flick

        objectName: "appFlick"
        anchors {
            top: heading.bottom
            bottom: parent.bottom
        }
        width: parent.width
        contentHeight: column.height
        clip: true

        Behavior on contentY {
            enabled: !flick.moving

            NumberAnimation {
                duration: 100
            }
        }

        Column {
            id: column

            width: page.width

            Item {
                width: page.width
                height: Math.max(picture.height, about.height) + 26 * page.u

                AppPicture {
                    id: picture

                    x: 16 * page.u
                    y: 13 * page.u
                    width: 64 * page.u
                    path: page.pkg.iconPath || ""
                    title: page.pkg.title || ""
                }
                Column {
                    id: about

                    anchors.left: picture.right
                    anchors.verticalCenter: picture.verticalCenter
                    width: page.width - x

                    Words {
                        x: 14 * page.u
                        width: about.width - 30 * page.u
                        text: page.pkg.summary || ""
                        color: Look.ink
                        font.pixelSize: 16 * page.u
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                    Words {
                        objectName: "facts"
                        x: 14 * page.u
                        width: about.width - 30 * page.u
                        text: [page.row.source === "fdroid" ? qsTr("Android") : "", Texts.price(page.pkg.licenceModel, page.pkg.licensed), page.pkg.sizeText || "", page.pkg.publisher || ""].filter(t => t !== "").join(", ")
                        font.pixelSize: 14 * page.u
                        maximumLineCount: 1
                        elide: Text.ElideRight
                    }
                }
            }
            Row {
                x: 16 * page.u
                height: visible ? 52 * page.u : 0
                spacing: 10 * page.u
                visible: page.actions.length > 0

                Repeater {
                    model: page.actions

                    MouseArea {
                        id: button

                        required property string modelData
                        required property int index
                        readonly property bool first: index === 0 && modelData !== "cancel"

                        objectName: "do-" + modelData
                        width: (page.width - 32 * page.u - (page.actions.length - 1) * 10 * page.u) / page.actions.length
                        height: 42 * page.u
                        onClicked: page.act(modelData)
                        Accessible.role: Accessible.Button
                        Accessible.name: page.names[modelData]
                        Accessible.onPressAction: clicked(null)

                        Rectangle {
                            anchors.fill: parent
                            radius: 4 * page.u
                            color: button.first ? (button.pressed ? Look.ink : Look.accent) : button.pressed ? Look.raised : Look.black
                            border.width: button.first ? 0 : Math.max(1, page.u)
                            border.color: Look.outline
                        }
                        Text {
                            anchors.centerIn: parent
                            text: page.names[button.modelData]
                            color: button.first ? Look.black : Look.ink
                            font.family: Theme.fontFamily
                            font.pixelSize: 17 * page.u
                        }
                    }
                }
            }
            Item {
                width: page.width
                height: 12 * page.u
                visible: page.job === "installing"

                Rectangle {
                    x: 16 * page.u
                    width: page.width - 2 * x
                    height: 4 * page.u
                    radius: height / 2
                    color: Look.line

                    Rectangle {
                        objectName: "bar"
                        width: parent.width * Math.max(0, page.row.jobPercent || 0) / 100
                        height: parent.height
                        radius: height / 2
                        color: Look.accent
                    }
                }
            }
            Words {
                objectName: "status"
                visible: text !== ""
                text: page.status()
                color: page.job === "failed" || page.row.blocked ? Look.alert : Look.muted
                font.pixelSize: 14 * page.u
                bottomPadding: 12 * page.u
            }
            ListView {
                objectName: "pictures"
                width: page.width
                height: count > 0 ? 210 * page.u : 0
                visible: count > 0
                orientation: ListView.Horizontal
                spacing: 8 * page.u
                leftMargin: 16 * page.u
                rightMargin: 16 * page.u
                model: page.pkg.screenshotPaths || []

                delegate: MouseArea {
                    id: shot

                    required property string modelData
                    required property int index

                    width: 110 * page.u
                    height: 198 * page.u
                    onClicked: page.pictures(index)
                    Accessible.role: Accessible.Button
                    Accessible.name: qsTr("Picture %1").arg(index + 1)

                    Rectangle {
                        anchors.fill: parent
                        color: Look.raised
                    }
                    Image {
                        anchors.fill: parent
                        source: Texts.imageUrl(shot.modelData)
                        sourceSize: Qt.size(width, height)
                        fillMode: Image.PreserveAspectCrop
                        verticalAlignment: Image.AlignTop
                        asynchronous: true
                    }
                }
            }
            Part {
                title: qsTr("Before you install")
                visible: page.warnings.length > 0

                Repeater {
                    model: page.warnings

                    Words {
                        required property string modelData

                        text: modelData
                        color: Look.ink
                    }
                }
            }
            Part {
                title: qsTr("About")
                visible: !!page.pkg.description

                Words {
                    objectName: "description"
                    text: page.pkg.description || ""
                }
            }
            Part {
                title: page.changes.length > 0 && page.changes[0].version ? qsTr("New in %1").arg(page.changes[0].version) : qsTr("What's new")
                visible: page.changes.length > 0 && page.changes[0].notes.length > 0

                Repeater {
                    model: page.changes.length > 0 ? page.changes[0].notes : []

                    Words {
                        required property string modelData

                        text: modelData
                    }
                }
            }
            Part {
                title: qsTr("What it may do")

                Words {
                    visible: page.pkg.sandboxed === false
                    text: qsTr("Parts of it run outside the app sandbox, with your access to files.")
                    color: Look.ink
                }
                Words {
                    objectName: "uses"
                    text: page.uses.length > 0 ? page.uses.join("\n") : qsTr("It asks for nothing special.")
                    lineHeight: 1.25
                }
            }
            Part {
                title: qsTr("Details")

                Words {
                    text: [qsTr("Version %1").arg(page.pkg.version || "–"), page.pkg.updated ? qsTr("Updated %1").arg(Texts.date(page.pkg.updated)) : "", page.pkg.spdx ? qsTr("Licence: %1").arg(Texts.licence(page.pkg.spdx)) : ""].filter(t => t !== "").join("\n")
                    lineHeight: 1.25
                }
            }
        }

        VerticalScrollDecorator {}
    }
    RemorsePopup {
        id: remorse
    }
}
