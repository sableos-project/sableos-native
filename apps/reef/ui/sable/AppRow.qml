import QtQuick
import Shipwright.Reef 1.0
import "../components/Texts.js" as Texts
import "ui"
import "ui/Look.js" as Look

// An app in a list: its icon, what it is, and what can be done with it.
ListRow {
    id: row

    property string name
    readonly property var app: {
        void Reef.revision;
        return Reef.appRow(name);
    }

    function stateText() {
        switch (app.jobState || "") {
        case "pending":
            return qsTr("Waiting");
        case "installing":
            return app.jobPercent >= 0 ? qsTr("%1%").arg(app.jobPercent) : qsTr("Installing");
        case "removing":
            return qsTr("Removing");
        case "failed":
            return qsTr("Failed");
        }
        if (app.installState === "update_available")
            return qsTr("Update");
        if (app.installState === "installed")
            return qsTr("Installed");
        return app.licenceModel === "free" ? "" : Texts.price(app.licenceModel, app.licensed);
    }

    objectName: "app-" + name
    lead: 62
    title: app.title || ""
    detail: [app.source === "fdroid" ? qsTr("Android") : app.desktopOnly ? qsTr("For a desktop") : "", app.summary || ""].filter(t => t !== "").join(", ")
    trailing: stateText()
    trailingColor: app.jobState === "failed" ? Look.alert : app.installState === "update_available" || (app.jobState || "") !== "" ? Look.accent : Look.muted

    AppPicture {
        x: 14 * row.u
        y: (row.contentHeight - height) / 2
        width: 38 * row.u
        path: row.app.iconPath || ""
        title: row.title
    }
}
