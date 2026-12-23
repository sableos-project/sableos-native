import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Nemo.Configuration 1.0
import Nemo.DBus 2.0
import "Weather.js" as Weather
import "sable/ui"

// Weather: marathon-weatherd's forecast for the phone's place, which the
// home screen and the lock screen show too, and the places the owner keeps.
ApplicationWindow {
    id: root

    property var forecast: null
    property string status
    property bool fahrenheit: false
    property bool milesPerHour: false
    readonly property bool twelveHour: /ap/i.test(Qt.locale().timeFormat(Locale.ShortFormat))
    // [{ name, region, latitude, longitude }]
    property QtObject placesStore: ConfigurationValue {
        key: "/apps/weather/places"
        defaultValue: "[]"
    }
    readonly property var places: {
        try {
            const list = JSON.parse(placesStore.value);
            return Array.isArray(list) ? list : [];
        } catch (e) {
            return [];
        }
    }
    readonly property alias tools: tools
    // The page's seconds, moved on while the app is in front.
    property real now: Date.now() / 1000
    property bool ticking: true

    function refresh() {
        daemon.call("Refresh", []);
    }
    function search(text, done, failed) {
        daemon.typedCall("Search", [
            {
                type: "s",
                value: text
            }
        ], json => done(JSON.parse(json)), failed);
    }
    function follow() {
        daemon.call("SetAutomatic", []);
    }
    // Shows `place`, here and on the home screen, and keeps it.
    function choose(place) {
        daemon.typedCall("SetLocation", [
            {
                type: "s",
                value: place.name
            },
            {
                type: "s",
                value: place.region
            },
            {
                type: "d",
                value: place.latitude
            },
            {
                type: "d",
                value: place.longitude
            }
        ]);
        if (!places.some(p => same(p, place)))
            placesStore.value = JSON.stringify(places.concat([place]));
    }
    function forget(place) {
        placesStore.value = JSON.stringify(places.filter(p => !same(p, place)));
    }
    function same(a, b) {
        return Math.abs(a.latitude - b.latitude) < 0.001 && Math.abs(a.longitude - b.longitude) < 0.001;
    }
    function take(json) {
        try {
            forecast = json ? JSON.parse(json) : null;
        } catch (e) {
            forecast = null;
        }
    }
    function degrees(celsius) {
        return Weather.temperature(celsius, fahrenheit);
    }

    appId: "weather"
    Component.onCompleted: {
        tools.ask("Units", "", [], (fahrenheit, miles) => {
            root.fahrenheit = fahrenheit;
            root.milesPerHour = miles;
        });
        refresh();
    }

    DBusInterface {
        id: daemon

        property string forecast
        property string state

        service: "org.marathonos.Weather"
        path: "/org/marathonos/Weather"
        iface: "org.marathonos.Weather1"
        propertiesEnabled: true
        onForecastChanged: root.take(forecast)
        onStateChanged: root.status = state
    }
    Service {
        id: tools

        name: "Tools"
    }
    Timer {
        interval: 60000
        repeat: true
        running: root.ticking && Application.state === Qt.ApplicationActive
        triggeredOnStart: true
        onTriggered: root.now = Date.now() / 1000
    }

    cover: Component {
        CoverBackground {
            CoverPlaceholder {
                text: root.forecast ? root.degrees(root.forecast.current.temperature) + "\n" + root.forecast.location.name : qsTr("Weather")
                icon.source: "image://theme/icon-l-weather-d000-dark"
            }
        }
    }
    initialPage: Component {
        TodayPage {
            app: root
        }
    }
}
