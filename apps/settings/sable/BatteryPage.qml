pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic
import "ui/Look.js" as Look

// The charge, how the phone uses it, and how it went.
RowsPage {
    id: page

    readonly property var profiles: [
        {
            id: "performance",
            name: qsTr("Performance"),
            detail: qsTr("Fastest, uses more battery")
        },
        {
            id: "balanced",
            name: qsTr("Balanced"),
            detail: qsTr("Balances speed and battery life")
        },
        {
            id: "power-saver",
            name: qsTr("Power saver"),
            detail: qsTr("Slower, makes the battery last longer")
        }
    ]
    // Power saver is the power-saver profile plus the top menu's Battery card state.
    readonly property var profile: profiles.find(p => p.id === (Power.isPowerSaveMode ? "power-saver" : Power.powerProfile)) || profiles[1]
    readonly property bool hasLevel: Power.batteryLevel >= 0
    property int hours: 24
    // UPower's draw while on battery, over the period.
    readonly property real averageDraw: {
        const drawn = [...Power.rateHistory].filter((r, i) => i % 2 === 1 && r > 0);
        return drawn.length > 0 ? drawn.reduce((a, b) => a + b, 0) / drawn.length : 0;
    }

    function setProfile(id) {
        if (id === "power-saver") {
            Power.setPowerSaveMode(true);
            return;
        }
        if (Power.isPowerSaveMode)
            Power.setPowerSaveMode(false);
        Power.setPowerProfile(id);
    }

    function fact(id, title, value) {
        return {
            id: id,
            section: qsTr("Details"),
            title: title,
            value: value
        };
    }

    objectName: "batteryPage"
    title: qsTr("Battery")
    rows: [
        {
            id: "level",
            icon: "battery",
            alert: hasLevel && Power.batteryLevel <= 15 && !Power.isCharging,
            title: hasLevel ? qsTr("%1% left").arg(Power.batteryLevel) : qsTr("Battery level unavailable"),
            detail: hasLevel || Power.isCharging || Power.isPluggedIn ? Logic.batteryStatus(Power.isCharging, Power.isPluggedIn, Power.estimatedBatteryTime) : ""
        },
        Power.powerProfilesSupported ? {
            id: "profile",
            icon: "speed",
            title: qsTr("Power use"),
            detail: profile.detail,
            value: profile.name,
            choices: profiles.map(p => ({
                        name: p.name,
                        detail: p.detail,
                        on: p === page.profile,
                        act: () => page.setProfile(p.id)
                    }))
        } : null,
        {
            id: "period",
            section: qsTr("History"),
            icon: "history",
            title: qsTr("Period"),
            value: hours > 24 ? qsTr("Last 7 days") : qsTr("Last 24 hours"),
            choices: [24, 24 * 7].map(h => ({
                        name: h > 24 ? qsTr("Last 7 days") : qsTr("Last 24 hours"),
                        on: h === page.hours,
                        act: () => page.hours = h
                    }))
        },
        {
            id: "graph",
            section: qsTr("History"),
            body: graph,
            bodyHeight: 168
        },
        averageDraw > 0 ? Object.assign(fact("average", qsTr("Average power draw"), qsTr("%1 W").arg(averageDraw.toLocaleString(Qt.locale(), "f", 2))), {
            section: qsTr("History")
        }) : null].concat(!details.available ? [] : [fact("voltage", qsTr("Voltage"), qsTr("%1 V").arg(details.voltage.toFixed(2))), fact("current", Power.isCharging ? qsTr("Charging current") : qsTr("Current"), qsTr("%1 mA").arg(Math.round(details.current * 1000))), fact("power", Power.isCharging ? qsTr("Charging power") : qsTr("Power"), qsTr("%1 W").arg(details.power.toFixed(2))), details.hasTemperature ? fact("temperature", qsTr("Temperature"), qsTr("%1 °C").arg(details.temperature.toFixed(1))) : null]).filter(r => r)

    onStatusChanged: if (status === PageStatus.Active)
        Power.loadHistory(hours)
    onHoursChanged: Power.loadHistory(hours)

    BatteryDetails {
        id: details
    }
    Timer {
        interval: 2000
        repeat: true
        running: page.status === PageStatus.Active && Application.state === Qt.ApplicationActive
        onTriggered: details.refresh()
    }

    // Charge over time, and the power drawn beneath it: drawn once per read,
    // from what UPower already keeps.
    Component {
        id: graph

        FocusScope {
            id: area

            Rectangle {
                anchors.fill: parent
                color: area.activeFocus ? Look.raised : Look.black
            }
            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Look.line
            }
            Canvas {
                id: canvas

                objectName: "historyGraph"
                x: 16 * page.u
                y: 14 * page.u
                width: parent.width - 2 * x
                height: parent.height - 44 * page.u
                renderStrategy: Canvas.Cooperative
                onWidthChanged: requestPaint()
                onPaint: {
                    const ctx = getContext("2d");
                    ctx.reset();
                    const w = width, h = height;
                    const now = Date.now() / 1000;
                    const from = now - page.hours * 3600;
                    const x = t => Math.max(0, (t - from) / (now - from) * w);
                    ctx.strokeStyle = Look.outline;
                    ctx.lineWidth = 1;
                    for (const f of [0, 0.5, 1]) {
                        ctx.beginPath();
                        ctx.moveTo(0, Math.round(f * (h - 1)) + 0.5);
                        ctx.lineTo(w, Math.round(f * (h - 1)) + 0.5);
                        ctx.stroke();
                    }
                    const line = (points, y) => {
                        ctx.beginPath();
                        for (let i = 0; i < points.length; i += 2)
                            ctx[i === 0 ? "moveTo" : "lineTo"](x(points[i]), y(points[i + 1]));
                    };
                    const rate = [...Power.rateHistory];
                    const peak = Math.max(0, ...rate.filter((r, i) => i % 2 === 1));
                    if (peak > 0) {
                        line(rate, r => h - r / peak * h * 0.5);
                        ctx.strokeStyle = Look.muted;
                        ctx.stroke();
                    }
                    const charge = [...Power.chargeHistory];
                    if (charge.length < 2)
                        return;
                    line(charge, c => h - c / 100 * h);
                    ctx.lineTo(w, h - charge[charge.length - 1] / 100 * h);
                    ctx.strokeStyle = Look.accent;
                    ctx.lineWidth = Math.max(2, 1.5 * page.u);
                    ctx.stroke();
                    ctx.lineTo(w, h);
                    ctx.lineTo(x(charge[0]), h);
                    ctx.closePath();
                    ctx.globalAlpha = 0.2;
                    ctx.fillStyle = Look.accent;
                    ctx.fill();
                }

                Connections {
                    function onHistoryChanged() {
                        canvas.requestPaint();
                    }

                    target: Power
                }
            }
            Text {
                anchors {
                    left: canvas.left
                    top: canvas.bottom
                    topMargin: 5 * page.u
                }
                text: page.hours > 24 ? qsTr("7 days ago") : qsTr("24 hours ago")
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 13 * page.u
            }
            Text {
                anchors {
                    right: canvas.right
                    top: canvas.bottom
                    topMargin: 5 * page.u
                }
                text: qsTr("Now")
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 13 * page.u
            }
        }
    }
}
