import QtQuick
import QtQuick.Templates as T
import QtQuick.Effects

Item {
    id: surface
    required property T.Popup popup
    required property Item backdrop
    required property color tint
    required property bool dark
    property bool alert: false
    property real radius: alert ? 30 : 24
    property real blurSigma: alert ? 16 : 12
    property real dragHeight: 0
    property real slideOffset: 0
    property real slideDistance: -12
    property real morphProgress: 1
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
    readonly property real samplePadding: Math.max(30, Math.ceil(blurSigma * 2.5))

    Connections {
        target: surface.popup
        function onClosed() {
            surface.slideOffset = 0
            surface.morphProgress = 1
        }
    }

    Behavior on offsetX {
        enabled: !surface.dragging && (surface.popup?.opened ?? false)
        SpringAnimation { spring: 5; damping: 0.42; epsilon: 0.08 }
    }
    Behavior on offsetY {
        enabled: !surface.dragging && (surface.popup?.opened ?? false)
        SpringAnimation { spring: 5; damping: 0.42; epsilon: 0.08 }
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
            // FlClash menuShadows: 单层宽投影（亮色 alpha 0.118，暗色 1.5x，blur 29，offset (0, 8)）。
            RectangularShadow {
                anchors.fill: parent
                visible: glass.shaderAvailable
                radius: glass.cornerRadius
                blur: 29
                offset: Qt.vector2d(0, 8)
                color: surface.dark ? "#2e000000" : "#1e000000"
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
                // 严格对应 prism_ui LiquidGlassStyle.menu / alert
                materialMix: surface.dark ? 0.63 : 0.55
                blurRadius: surface.blurSigma
                refraction: 60
                bevelWidth: 20
                cornerRadius: Math.min(Math.min(surface.width, surface.height) * 0.5,
                                       surface.radius + (1 - surface.morphProgress) * 10)
                saturation: surface.dark ? 1.75 : 2.0
                brightness: surface.dark ? 1.8 : 1.1
                contrast: surface.dark ? -0.53 : 0.0
                rim: 0.0
                hairline: 0.0
                hairlineSide: 0.0
                dispersion: 0.0
                rimBlur: 0.0
                endShade: 0.0
                drawShadow: false
                // 严格对应 prism_ui LiquidGlassRim.menu / alert
                rimLineSide: surface.alert ? (surface.dark ? 0.75 : 0.35) : (surface.dark ? 0.27 : 0.25)
                rimLineCorner: surface.alert ? (surface.dark ? 0.10 : 0.22) : (surface.dark ? 0.10 : 0.15)
                rimLineFlat: surface.alert ? (surface.dark ? 0.03 : 0.12) : (surface.dark ? 0.02 : 0.09)
                rimShine: surface.dark ? 0.22 : 0.16
                deformation: Qt.vector2d(
                    0.032 * surface.offsetX / (30 + Math.abs(surface.offsetX)),
                    0.032 * surface.offsetY / (30 + Math.abs(surface.offsetY)))
                animationsEnabled: false
            }
        }
    }
}
