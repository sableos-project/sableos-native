// SPDX-License-Identifier: Apache-2.0
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls

Rectangle {
    id: card
    required property string title
    required property string detail
    required property string note
    required property color ink
    required property color secondary
    required property color surface
    color: surface
    radius: 12
    implicitHeight: body.implicitHeight + 20
    Accessible.role: Accessible.StaticText
    Accessible.name: title + ". " + detail + ". " + note
    Column {
        id: body
        x: 10
        y: 10
        width: Math.max(0, card.width - 20)
        spacing: 4
        Label {
            objectName: "originTitle"
            text: card.title
            textFormat: Text.PlainText
            width: body.width
            wrapMode: Text.Wrap
            color: card.ink
            font.bold: true
        }
        Label {
            text: card.detail
            textFormat: Text.PlainText
            width: body.width
            wrapMode: Text.Wrap
            color: card.secondary
        }
        Label {
            text: card.note
            textFormat: Text.PlainText
            width: body.width
            wrapMode: Text.Wrap
            color: card.secondary
        }
    }
}
