import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0

TestCase {
    id: tc

    name: "SableThemeIcons"
    when: windowShown
    width: 96
    height: 96

    Rectangle {
        id: canvas

        width: 80
        height: 80
        color: "#234567"

        Image {
            id: glyph

            anchors.centerIn: parent
            width: 64
            height: 64
            fillMode: Image.PreserveAspectFit
            cache: false
        }
    }

    function test_essentialIcons_data() {
        return [
            {
                tag: "close",
                icon: "icon-m-close"
            },
            {
                tag: "show-password",
                icon: "icon-splus-show-password"
            },
            {
                tag: "hide-password",
                icon: "icon-splus-hide-password"
            },
            {
                tag: "error",
                icon: "icon-splus-error"
            }
        ];
    }

    function test_essentialIcons(row) {
        glyph.source = "image://theme/" + row.icon;
        tryCompare(glyph, "status", Image.Ready);
        verify(waitForRendering(canvas));
        const image = grabImage(canvas);
        const background = canvas.color;
        let visiblePixels = 0;
        for (let y = 8; y < 72; ++y) {
            for (let x = 8; x < 72; ++x) {
                if (!Qt.colorEqual(image.pixel(x, y), background))
                    ++visiblePixels;
            }
        }
        verify(visiblePixels > 20, row.icon + " rendered as a transparent fallback");
    }
}
