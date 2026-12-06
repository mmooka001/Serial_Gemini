pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls

ComboBox {
    id: control

    property bool dark: true
    property bool popupMotion: true
    property real uiFontScale: 1
    property bool portDetails: false
    property Item backdropItem: null
    property color textColor: "#ffffff"
    property color secondaryTextColor: "#afb1b3"
    property color inputColor: "#1e1f22"
    property color surfaceColor: "#2b2d30"
    property color outlineColor: "#22ffffff"
    property color accentColor: "#3574f0"

    hoverEnabled: true
    leftPadding: 12
    rightPadding: 30
    topPadding: 0
    bottomPadding: 0
    font.pixelSize: Math.round(12 * uiFontScale)

    background: Rectangle {
        radius: 9
        color: control.inputColor
        border.color: control.popup.visible || control.visualFocus
                      ? Qt.rgba(control.accentColor.r, control.accentColor.g, control.accentColor.b, 0.55)
                      : "transparent"
        Behavior on border.color { ColorAnimation { duration: 140 } }
    }
    contentItem: Text {
        text: control.displayText
        color: control.textColor
        font: control.font
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
    indicator: Text {
        x: control.width - width - 11
        y: (control.height - height) / 2
        text: "\uE70D"
        font.family: "Segoe Fluent Icons"
        font.pixelSize: 10
        color: control.secondaryTextColor
        rotation: control.popup.visible ? 180 : 0
        Behavior on rotation { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    }

    delegate: ItemDelegate {
        id: option
        required property int index
        required property var modelData
        width: optionsView.width
        implicitHeight: Math.max(36, contentItem.implicitHeight + topPadding + bottomPadding)
        leftPadding: 12
        rightPadding: 28
        topPadding: control.portDetails ? 9 : 7
        bottomPadding: topPadding
        hoverEnabled: true
        highlighted: control.highlightedIndex === index

        contentItem: Column {
            spacing: 4
            Text {
                width: parent.width
                text: control.textRole ? String(option.modelData[control.textRole]) : String(option.modelData)
                color: control.textColor
                font.pixelSize: control.font.pixelSize
                font.weight: control.currentIndex === option.index ? Font.DemiBold : Font.Normal
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                visible: control.portDetails && text.length > 0
                text: {
                    if (!control.portDetails)
                        return ""
                    var info = option.modelData
                    return (info.description || "")
                            + (info.manufacturer ? " (" + info.manufacturer + ")" : "")
                }
                color: control.secondaryTextColor
                font.pixelSize: Math.round(10 * control.uiFontScale)
                wrapMode: Text.Wrap
            }
        }
        background: Rectangle {
            radius: 9
            color: option.down || option.hovered || option.highlighted
                   ? Qt.rgba(control.textColor.r, control.textColor.g, control.textColor.b, control.dark ? 0.09 : 0.06)
                   : "transparent"
        }
        Text {
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: "\uE73E"
            font.family: "Segoe Fluent Icons"
            font.pixelSize: 10
            color: control.accentColor
            visible: control.currentIndex === option.index
        }
    }

    popup: Popup {
        id: menu
        x: comboGlass.offsetX
        y: control.height + 6 + comboGlass.offsetY + comboGlass.slideOffset
        width: Math.max(control.width, 120)
        implicitHeight: Math.min(optionsView.contentHeight + topPadding + bottomPadding, 280)
        padding: 6
        margins: 6
        transformOrigin: Item.Top
        enter: control.popupMotion ? comboGlass.enterMotion : null
        exit: control.popupMotion ? comboGlass.exitMotion : null
        onAboutToShow: Qt.callLater(function() {
            if (!menu.visible) return
            optionsView.forceLayout()
            optionsView.positionViewAtIndex(control.currentIndex, ListView.Contain)
        })

        background: GlassPopupSurface {
            id: comboGlass
            popup: menu
            backdrop: control.backdropItem
            tint: control.surfaceColor
            dark: control.dark
            radius: 20
            dragHeight: height
        }
        contentItem: ListView {
            id: optionsView
            clip: true
            model: menu.visible ? control.delegateModel : null
            currentIndex: control.highlightedIndex
            highlight: null
            cacheBuffer: 400
            boundsBehavior: Flickable.StopAtBounds
            ScrollIndicator.vertical: ScrollIndicator { }
        }
    }
}
