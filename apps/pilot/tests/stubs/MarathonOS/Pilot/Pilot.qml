pragma Singleton
import QtQml

// The runner's client of pilotd, for the tests: answers from properties,
// records what the app asked.
QtObject {
    property bool connected: true
    property bool offline: false
    property bool busy: false
    property string lastResponse: ""
    property string error: ""
    property bool voiceAvailable: false
    property string modelState: "{}"
    property var downloads: []
    property var settingsValue: ({
            consent: {},
            onboarded: true,
            guide: []
        })
    property var asked: []
    property int listens: 0
    property int refreshes: 0
    property int warms: 0

    signal turnFinished(string json)
    signal wiped
    signal eventsRequested
    signal sheetRequested
    signal listenRequested
    signal nowChanged(string json)
    signal timerExtended(int oldCookie, string json)
    signal clockCancelled(int cookie)
    signal turnProgress(string json)
    signal serverChecked(string json)
    property int serverChecks: 0
    property int heldListens: 0
    property int finishes: 0
    property string voiceModelValue: "ready"
    property int voiceDownloads: 0
    signal voiceModelFetched(string error)

    function reset() {
        busy = false;
        voiceAvailable = false;
        modelState = "{}";
        downloads = [];
        asked = [];
        listens = 0;
        refreshes = 0;
        warms = 0;
        serverChecks = 0;
        heldListens = 0;
        finishes = 0;
        voiceModelValue = "ready";
        voiceDownloads = 0;
        settingsValue = {
            consent: {},
            onboarded: true,
            guide: []
        };
    }
    function ask(text, spoken) {
        asked = asked.concat([text]);
        busy = true;
    }
    function finish(json) {
        busy = false;
        turnFinished(json);
    }
    function confirm(id, approved) {
    }
    function settings() {
        return JSON.stringify(settingsValue);
    }
    function setConsent(name, on) {
        return "";
    }
    function clearOnScreen() {
    }
    property string opened: ""
    function openUrl(url) {
        opened = url;
    }
    function clearConversation() {
    }
    function capabilities() {
        return "[]";
    }
    function memories() {
        return "[]";
    }
    function forget(id) {
        return true;
    }
    function setGuide(step, done) {
        return "";
    }
    function setName(name) {
        return "";
    }
    function setServer(json) {
        const s = JSON.parse(json);
        s.has_key = s.key ? true : false;
        delete s.key;
        settingsValue = Object.assign({}, settingsValue, {
            cosgrove: s
        });
        return "";
    }
    function checkServer() {
        serverChecks++;
    }
    property var feeds: [
        {
            name: "One News",
            url: "https://one.example/rss"
        }
    ]
    signal newsFeedAdded(string name)
    function newsFeeds() {
        return JSON.stringify(feeds);
    }
    function addNewsFeed(url) {
        const bad = url.indexOf("rss") < 0;
        if (!bad)
            feeds = feeds.concat([
                {
                    name: "Two",
                    url: url
                }
            ]);
        newsFeedAdded(bad ? "" : "Two");
    }
    function removeNewsFeed(url) {
        feeds = feeds.filter(f => f.url !== url);
        return "";
    }
    function egressLog(limit) {
        return "[]";
    }
    function exportTo(path) {
        return "";
    }
    function defaultExportPath() {
        return "/tmp/pilot-export.json";
    }
    function wipe() {
        return "";
    }
    function voiceModelsBytes() {
        return 0;
    }
    function removeVoiceModels() {
        return "";
    }
    function downloadModels(allowMetered) {
        downloads = downloads.concat([allowMetered]);
    }
    function triage() {
        return "[]";
    }
    function listen() {
        listens++;
    }
    function listenHeld() {
        heldListens++;
        busy = true;
    }
    function finishListening() {
        finishes++;
    }
    function voiceModel() {
        return voiceModelValue;
    }
    function downloadVoiceModel() {
        voiceDownloads++;
        voiceModelValue = "0";
    }
    function look(question, path) {
    }
    function photoPath() {
        return "/tmp/pilot-look.jpg";
    }
    function warm() {
        warms++;
    }
    function refreshNow() {
        refreshes++;
    }
    function cancelClock(cookie) {
    }
    function extendTimer(cookie, seconds) {
    }
}
