import QtQuick
import Sailfish.Silica
import Sailfish.Silica as S
import "Look.js" as Look

// A page's title as SableOS's own pages have it (sable/apps/ui/TitleBar.qml):
// at the left, clear of the arrow back, with a line under it.
SilicaControl {
    id: root

    property alias title: titleText.text
    property alias _titleItem: titleText
    property alias wrapMode: titleText.wrapMode
    property alias titleColor: titleText.color
    // At the right of the title, for what an app puts beside it.
    property alias extraContent: extra
    property string description
    property int descriptionWrapMode: Text.NoWrap
    property Item page
    property real leftMargin: Theme.horizontalPageMargin
    property real rightMargin: Theme.horizontalPageMargin
    property real descriptionRightMargin: rightMargin
    // One line of the title is level with the arrow; more goes under it.
    property real topMargin: _cutout + Math.max(0, Math.round((_preferredHeight - line.height) / 2))
    readonly property real titleHeight: titleText.height
    property bool interactive: enabled && page && page.canNavigateForward
    readonly property bool defaultHighlighted: interactive && forward.containsPress
    property real _preferredHeight: Theme.itemSizeSmall
    readonly property real _cutout: page && page.orientation !== Orientation.Portrait ? 0 : S.Screen.topCutout.height
    // The arrow back is on every page above the first (PageStackGlassIndicator).
    readonly property bool _arrow: !!page && page.backNavigation && page.showNavigationIndicator && _place > 0
    // The page's place in the stack. One that is leaving has none, and
    // keeps its title where it was.
    readonly property int _index: page && page.__stack_container ? page.__stack_container.pageStackIndex : -1
    property int _place
    readonly property real _start: leftMargin + (_arrow ? Theme.itemSizeExtraSmall * 0.32 + Theme.paddingLarge : 0)
    // The arrow on, where a page has one after it.
    readonly property real _end: rightMargin + (interactive ? Theme.itemSizeExtraSmall * 0.32 + Theme.paddingLarge : 0)

    function _findPage() {
        let item = root.parent;
        while (item && !item.hasOwnProperty("__silica_page"))
            item = item.parent;
        return item;
    }

    width: parent ? parent.width : S.Screen.width
    implicitHeight: titleText.y + titleText.height + (description !== "" ? about.height : 0) + Theme.paddingMedium
    height: Math.max(_cutout + _preferredHeight, implicitHeight)
    highlighted: defaultHighlighted
    on_IndexChanged: {
        if (_index >= 0)
            _place = _index;
    }
    // In a list's header it has no page yet.
    Component.onCompleted: {
        if (!page)
            page = _findPage();
        if (!page)
            Qt.callLater(() => {
                if (!root.page)
                    root.page = root._findPage();
            });
    }

    FontMetrics {
        id: line

        font: titleText.font
    }
    Label {
        id: titleText

        objectName: "sableTitle"
        x: root._start
        y: root.topMargin
        width: Math.min(implicitWidth, root.width - x - root._end - (extra.children.length > 0 ? extra.childrenRect.width + Theme.paddingLarge : 0))
        truncationMode: TruncationMode.Fade
        color: root.highlighted ? palette.highlightColor : palette.primaryColor
        font.pixelSize: Theme.fontSizeLarge
        font.family: Theme.fontFamily
    }
    Label {
        id: about

        x: root._start
        anchors.top: titleText.bottom
        width: root.width - x - Math.max(root._end, root.descriptionRightMargin)
        visible: text !== ""
        text: root.description
        wrapMode: root.descriptionWrapMode
        truncationMode: wrapMode === Text.NoWrap ? TruncationMode.Fade : TruncationMode.None
        color: palette.secondaryColor
        font.pixelSize: Theme.fontSizeExtraSmall
    }
    Item {
        id: extra

        anchors {
            left: titleText.right
            leftMargin: Theme.paddingLarge
            right: parent.right
            rightMargin: root._end
            top: parent.top
            bottom: parent.bottom
        }
    }
    MouseArea {
        id: forward

        x: titleText.x
        width: root.width - x
        height: root.height
        enabled: root.interactive
        visible: enabled
        z: -1
        onClicked: pageStack.navigateForward()
    }
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: Look.line
    }
}
