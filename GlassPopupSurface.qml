import QtQuick
import QtQuick.Templates as T
import QtQuick.Effects

Item {
    id: surface
    required property T.Popup popup
    required property Item backdrop
    required property color tint
    required property bool dark
    property real radius: 19
    property real dragHeight: 0
    property real slideOffset: 0
    property real slideDistance: -14
    readonly property Transition enterMotion: GlassPopupMotion {
        panel: surface
        slideDistance: surface.slideDistance
    }
    readonly property Transition exitMotion: GlassPopupMotion {
        panel: surface
        slideDistance: surface.slideDistance
        closing: true
    }
    readonly property Item frame: popup?.contentItem?.parent ?? null
    readonly property bool dragging: pointer.active
    property real offsetX: dragging ? pointer.activeTranslation.x : 0
    property real offsetY: dragging ? pointer.activeTranslation.y : 0
    readonly property real samplePadding: 16

    Connections {
        target: surface.popup
        function onClosed() { surface.slideOffset = 0 }
    }

    Behavior on offsetX {
        enabled: !surface.dragging && (surface.popup?.opened ?? false)
        SpringAnimation { spring: 5; damping: 0.40; epsilon: 0.08 }
    }
    Behavior on offsetY {
        enabled: !surface.dragging && (surface.popup?.opened ?? false)
        SpringAnimation { spring: 5; damping: 0.40; epsilon: 0.08 }
    }

    Item {
        id: dragStrip
        parent: surface.frame ?? surface
        width: surface.width
        height: surface.dragHeight
    }
    DragHandler {
        id: pointer
        parent: surface.dragHeight >= surface.height ? surface.frame ?? surface : dragStrip
        enabled: surface.dragHeight > 0 && (surface.popup?.opened ?? false)
        acceptedButtons: Qt.LeftButton
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        dragThreshold: 3
        cursorShape: Qt.ClosedHandCursor
        target: null
    }

    Loader {
        anchors.fill: parent
        active: surface.popup?.visible ?? false
        sourceComponent: Item {
            RectangularShadow {
                anchors.fill: parent
                visible: glass.shaderAvailable
                radius: surface.radius
                blur: 18
                offset: Qt.vector2d(0, 5)
                color: surface.dark ? "#47000000" : "#260e1320"
            }
            LiquidGlassSelection {
                id: glass
                x: -surface.samplePadding
                y: -surface.samplePadding
                width: surface.width + 2 * surface.samplePadding
                height: surface.height + 2 * surface.samplePadding
                sourceItem: surface.backdrop
                sourceRect: {
                    const frame = surface.frame
                    if (!sourceItem || !frame || !frame.parent) return Qt.rect(0, 0, width, height)
                    return frame.parent.mapToItem(sourceItem, frame.x + x, frame.y + y, width, height)
                }
                fixedRect: Qt.rect(-x, -y, surface.width, surface.height)
                dark: surface.dark
                baseColor: surface.tint
                materialMix: dark ? 0.59 : 0.54
                blurRadius: 16
                cornerRadius: surface.radius
                cornerExponent: 2.8
                drawShadow: false
                bevelWidth: 4
                glassDepth: 8
                edgeStrength: 0.44
                dispersion: 0.30
                saturation: 1.42
                brightness: dark ? 1.22 : 1.06
                deformation: Qt.vector2d(
                    0.035 * surface.offsetX / (30 + Math.abs(surface.offsetX)),
                    0.035 * surface.offsetY / (30 + Math.abs(surface.offsetY)))
                animationsEnabled: false
            }
        }
    }
}
