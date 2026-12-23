import MarathonOS.Shell
import QtQuick
import "../core/Weather.js" as Weather

// The date and the weather over Frames.
Item {
    id: header

    property date today: new Date()
    readonly property var forecast: WeatherClient.forecast
    readonly property var current: forecast.current || null

    height: SableLook.dp(30)

    // The date turns over at midnight, and while the phone slept.
    Timer {
        interval: 60000
        repeat: true
        running: Display.screenOn && header.visible
        triggeredOnStart: true
        onTriggered: {
            const now = new Date();
            if (now.toDateString() !== header.today.toDateString())
                header.today = now;
        }
    }

    Text {
        id: day

        objectName: "homeDate"
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        //: Qt date format pattern: weekday, month and day over the open apps, e.g. Tuesday, December 22
        readonly property string pattern: qsTr("dddd, MMMM d")
        text: Qt.formatDate(header.today, pattern)
        color: SableLook.ink
        font.family: MTypography.fontFamily
        font.pixelSize: SableLook.dp(18)
        font.weight: Font.Light
    }

    Text {
        objectName: "homeWeather"
        anchors.left: day.right
        anchors.leftMargin: SableLook.dp(10)
        anchors.right: glyph.left
        anchors.rightMargin: SableLook.dp(8)
        anchors.baseline: day.baseline
        visible: header.current !== null
        //: %1 is the temperature, %2 the conditions, e.g. 6°, Partly cloudy
        text: header.current ? qsTr("%1, %2").arg(Weather.temperature(header.current.temperature, SettingsManagerCpp.fahrenheit)).arg(Weather.condition(header.current.symbol)) : ""
        color: SableLook.muted
        elide: Text.ElideRight
        font.family: MTypography.fontFamily
        font.pixelSize: SableLook.dp(14)
    }

    GlyphIcon {
        id: glyph

        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        visible: header.current !== null
        size: SableLook.dp(22)
        name: header.current ? Weather.glyph(header.current.symbol, ((header.forecast.hourly || [])[0] || {}).is_day) : ""
    }
}
