import MarathonOS.Shell
import QtQuick
import "../core/Weather.js" as Weather

// The date, the weather and the sound profile over Frames.
Item {
    id: header

    property date today: new Date()
    // With nothing open, the clock below has the date.
    property bool soundOnly: false
    readonly property var forecast: WeatherClient.forecast
    readonly property var current: forecast.current || null

    height: SableLook.dp(38)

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
        visible: !header.soundOnly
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
        visible: header.current !== null && !header.soundOnly
        readonly property string degrees: header.current ? Weather.temperature(header.current.temperature, SettingsManagerCpp.fahrenheit) : ""
        // Beside a long date there is room for the degrees alone (Text shows
        // the longest of what U+009C divides that fits).
        //: %1 is the temperature, %2 the conditions, e.g. 6°, Partly cloudy
        text: header.current ? qsTr("%1, %2").arg(degrees).arg(Weather.condition(header.current.symbol)) + "\u009C" + degrees : ""
        color: SableLook.muted
        horizontalAlignment: Text.AlignRight
        elide: Text.ElideRight
        font.family: MTypography.fontFamily
        font.pixelSize: SableLook.dp(14)
    }

    GlyphIcon {
        id: glyph

        anchors.right: sound.left
        anchors.verticalCenter: parent.verticalCenter
        visible: header.current !== null && !header.soundOnly
        size: SableLook.dp(22)
        name: header.current ? Weather.glyph(header.current.symbol, ((header.forecast.hourly || [])[0] || {}).is_day) : ""
    }

    // The sound profile in use; a press shows them all.
    MouseArea {
        id: sound

        objectName: "homeProfile"
        anchors.right: parent.right
        width: SableLook.dp(46)
        height: parent.height
        Accessible.role: Accessible.Button
        Accessible.name: qsTr("Sound profile, %1").arg(SableLook.soundProfile.name)
        Accessible.onPressAction: sound.clicked(null)
        onClicked: SableLook.profilesRequested()

        GlyphIcon {
            objectName: "homeProfileIcon"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            size: SableLook.dp(28)
            name: SableLook.soundProfile.glyph
            color: sound.pressed ? SableLook.accent : SableLook.ink
        }
    }
}
