pragma Singleton
import QtQuick

// The store's backend with a handful of apps; `asked` has what was asked of it.
QtObject {
    id: reef

    property var asked: []
    property int revision: 0
    property bool busy: false
    property string busyText
    property string lastError
    property bool refreshOnStart: false
    property string searchText
    property bool jobsRunning: false
    property bool sourcesLoaded: true
    property var settings: ({
            autoUpdate: true,
            flathub: true,
            fdroid: true
        })
    property var apps: ({})
    readonly property int updatesCount: installedModel.names.filter(n => apps[n].installState === "update_available").length

    component Rows: ListModel {
        property var names: []

        dynamicRoles: false
        onNamesChanged: {
            clear();
            names.forEach(n => append({
                    name: n,
                    installState: reef.apps[n].installState
                }));
        }
    }
    property Rows featuredModel: Rows {}
    property Rows recentModel: Rows {}
    property Rows browseModel: Rows {}
    property Rows installedModel: Rows {}
    property Rows catalogueModel: Rows {}
    property QtObject categoriesModel: QtObject {
        readonly property var all: [["games", "Games", 212], ["internet", "Internet", 340], ["office", "Office", 96], ["audio", "Music and audio", 128], ["education", "Education", 75]]
        property int count: all.length
        function get(i) {
            return {
                categoryId: all[i][0],
                label: all[i][1],
                count: all[i][2]
            };
        }
    }
    property QtObject collectionsModel: QtObject {
        property int count: 1
        function get(i) {
            return {
                collectionId: "keyboard",
                title: "Good with a keyboard",
                subtitle: "",
                apps: ["notes", "chess", "maps", "podcasts", "feeds"]
            };
        }
    }

    function reset() {
        const app = (title, summary, more) => Object.assign({
                title: title,
                summary: summary,
                source: "flathub",
                licenceModel: "free",
                licensed: false,
                installState: "not_installed",
                installable: true,
                desktopOnly: false,
                blocked: false,
                jobState: "",
                jobPercent: -1,
                jobError: "",
                iconPath: ""
            }, more);
        apps = {
            chess: app("Chess", "Play against the phone or a friend"),
            feeds: app("Newsflash", "Keep up with the sites you read", {
                installState: "update_available"
            }),
            maps: app("Organic Maps", "Maps that work offline", {
                source: "fdroid",
                installState: "installed"
            }),
            notes: app("Iotas", "Simple notes with Nextcloud sync"),
            podcasts: app("AntennaPod", "Podcast manager and player", {
                source: "fdroid"
            }),
            scanner: app("Old Scanner", "Scans", {
                blocked: true
            })
        };
        featuredModel.names = ["feeds", "chess"];
        installedModel.names = ["feeds", "maps"];
        catalogueModel.names = Object.keys(apps);
        searchText = "";
        asked = [];
        busy = false;
        lastError = "";
        revision++;
    }

    function change(name, values) {
        Object.assign(apps[name], values);
        installedModel.names = Object.keys(apps).filter(n => apps[n].installState !== "not_installed");
        revision++;
    }

    function ask(what, name) {
        asked = asked.concat([what + " " + (name || "")]);
    }

    function appRow(name) {
        return apps[name] ? Object.assign({
            name: name
        }, apps[name]) : ({});
    }
    function packageDetails(name) {
        return Object.assign(appRow(name), {
            description: "Reads your feeds from the services you use, or keeps them on the phone.\n\nArticles are there offline, with their pictures.",
            publisher: "Jan Lukas Gernert",
            sizeText: "24 MB",
            version: "3.4",
            installedVersion: "3.2",
            updateVersion: "3.4",
            updated: "2026-12-09",
            spdx: "GPL-3.0-or-later",
            homepage: "https://example.org",
            source: "",
            permissions: ["Internet", "Notifications"],
            abilities: [],
            notices: name === "podcasts" ? ["anti:NonFreeNet"] : [],
            screenshotPaths: [],
            sandboxed: true,
            changelogJson: JSON.stringify([
                {
                    version: "3.4",
                    date: "2026-12-09",
                    notes: ["Swipe between articles", "Faster search"]
                }
            ])
        });
    }
    onSearchTextChanged: catalogueModel.names = Object.keys(apps).filter(n => apps[n].title.toLowerCase().includes(searchText.toLowerCase()))
    function browse(kind, id) {
        ask("browse " + kind, id);
        browseModel.names = Object.keys(apps);
    }
    function handlerSetting(key) {
        return settings[key] === true;
    }
    function setHandlerSetting(key, on) {
        settings[key] = on;
        revision++;
    }
    function loadDetails(name) {
    }
    function install(name) {
        ask("install", name);
        change(name, {
            jobState: "installing",
            jobPercent: 40
        });
    }
    function update(name) {
        ask("update", name);
    }
    function cancel(name) {
        ask("cancel", name);
        change(name, {
            jobState: ""
        });
    }
    function open(name) {
        ask("open", name);
    }
    function uninstall(name) {
        ask("uninstall", name);
    }
    function updateAll() {
        ask("updateAll");
    }
    function refresh() {
        ask("refresh");
    }
    function checkPurchases() {
    }
    function pollHandler() {
    }
    function findApps() {
        return [];
    }
}
