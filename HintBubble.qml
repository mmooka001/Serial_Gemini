import QtQuick
import QtQuick.Controls

ToolTip {
    id: bubble
    required property AppTheme theme
    delay: 550
    timeout: 5000
    padding: 9
    margins: 8
    y: (parent ? -height - 7 : 0) + bubbleGlass.slideOffset
    x: parent ? (parent.width - width) / 2 : 0
    contentItem: Text {
        text: bubble.text
        textFormat: Text.PlainText
        color: bubble.theme.text
        font.pixelSize: bubble.theme.uiPixels(11)
        wrapMode: Text.Wrap
    }
    width: Math.min(338, Math.max(40, implicitWidth))
    transformOrigin: Item.Bottom
    background: GlassPopupSurface {
        id: bubbleGlass
        popup: bubble
        backdrop: bubble.theme.popupBackdrop
        tint: bubble.theme.raised
        dark: bubble.theme.dark
        radius: 14
        blurSigma: 11
        slideDistance: 8
    }
    enter: bubble.theme.popupMotion ? bubbleGlass.enterMotion : null
    exit: bubble.theme.popupMotion ? bubbleGlass.exitMotion : null
}
