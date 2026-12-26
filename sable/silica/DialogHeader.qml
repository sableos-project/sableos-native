import QtQuick
import Sailfish.Silica
import Sailfish.Silica as S
import "Look.js" as Look

// The top of a dialog: what leaves it as it was at the left, what does it at
// the right in the accent, and its title under them. The first two stay when
// the dialog is scrolled.
BackgroundItem {
    id: root

    property Item dialog: _above("__silica_dialog")
    property Flickable flickable
    property string defaultAcceptText: qsTrId("components-he-dialog_accept")
    property string defaultCancelText: qsTrId("components-he-dialog_cancel")
    property string acceptText: defaultAcceptText
    property string cancelText: defaultCancelText
    property alias title: titleText.text
    property bool acceptTextVisible: acceptText !== ""
    property alias extraContent: extra
    property bool reserveExtraContent: extra.children.length > 0
    property real spacing: Theme.paddingMedium
    property real leftMargin: Theme.horizontalPageMargin
    property real rightMargin: Theme.horizontalPageMargin
    default property alias _children: accept.data
    readonly property real _overlayHeight: bar.height
    readonly property bool _canGoBack: !!dialog && dialog.backNavigation && dialog._depth !== 0
    readonly property real _cutout: dialog && dialog.orientation === Orientation.Portrait ? S.Screen.topCutout.height : 0

    function _above(name) {
        let item = parent;
        while (item && !item.hasOwnProperty(name))
            item = item.parent;
        return item;
    }
    // The list or page it scrolls with.
    function _findFlickable() {
        let item = parent;
        while (item && item !== dialog) {
            if (item.maximumFlickVelocity !== undefined && !item.hasOwnProperty("__silica_hidden_flickable"))
                return item;
            item = item.parent;
        }
        return null;
    }
    function _headerText() {
        return acceptText;
    }
    function _titleText() {
        return titleText.text;
    }

    down: false
    highlighted: false
    highlightedColor: "transparent"
    width: parent ? parent.width : S.Screen.width
    height: bar.height + (titleText.text !== "" ? titleText.height + Theme.paddingMedium : 0) + spacing
    Component.onCompleted: {
        if (!dialog)
            dialog = _above("__silica_dialog");
        if (dialog)
            dialog._dialogHeader = root;
        else
            console.warn("DialogHeader must be in a Dialog");
        if (!flickable)
            flickable = _findFlickable();
    }

    Item {
        id: bar

        parent: root.flickable ? root.flickable.contentItem : root
        // Just below a pulley menu.
        z: 9999
        x: root.flickable ? root.x : 0
        y: root.flickable ? Math.max(root.flickable.contentY, root.flickable.originY) : 0
        width: root.width
        height: root._cutout + Theme.itemSizeSmall

        PanelBackground {
            anchors.fill: parent
            position: Dock.Top
        }
        Choice {
            id: cancel

            objectName: "dialogCancel"
            text: root.cancelText
            textX: root.leftMargin
            width: Math.min(implicitWidth, parent.width / 2)
            enabled: text !== "" && root._canGoBack
            visible: enabled
            onClicked: root.dialog.reject()
        }
        Item {
            id: extra

            anchors {
                left: cancel.right
                right: accept.left
                verticalCenter: parent.verticalCenter
                verticalCenterOffset: root._cutout / 2
            }
        }
        Choice {
            id: accept

            objectName: "dialogAccept"
            anchors.right: parent.right
            text: root.acceptText
            textX: width - textWidth - root.rightMargin
            width: Math.min(implicitWidth, parent.width - (cancel.visible ? cancel.width : 0))
            textColor: root.palette.highlightColor
            bold: true
            enabled: text !== ""
            opacity: !root.dialog || root.dialog.canAccept ? 1 : Theme.opacityLow
            onClicked: root.dialog.accept()
        }
    }
    Label {
        id: titleText

        x: root.leftMargin
        y: bar.height + Theme.paddingMedium
        width: root.width - root.leftMargin - root.rightMargin
        visible: text !== ""
        color: palette.primaryColor
        font.pixelSize: Theme.fontSizeLarge
        font.family: Theme.fontFamily
        wrapMode: Text.Wrap
    }

    component Choice: BackgroundItem {
        id: choice

        property alias text: words.text
        property alias textX: words.x
        property alias textColor: words.color
        property alias bold: metrics.font.bold
        readonly property real textWidth: words.width

        implicitWidth: metrics.advanceWidth + 2 + root.leftMargin + Theme.paddingLarge
        height: bar.height

        TextMetrics {
            id: metrics

            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSizeMedium
            text: words.text
        }
        Label {
            id: words

            y: root._cutout + (Theme.itemSizeSmall - height) / 2
            width: Math.min(Math.ceil(metrics.advanceWidth) + 2, choice.width - root.leftMargin - Theme.paddingLarge)
            textFormat: Text.PlainText
            truncationMode: TruncationMode.Fade
            color: palette.primaryColor
            font: metrics.font
        }
    }
}
