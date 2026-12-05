import QtQuick

// 只绘制材质，采样独立的背景层；文字和输入事件由上方的原始控件负责。
Item {
    id: root

    required property Item sourceItem
    property Item selectedItem: null
    property int selectedIndex: 0
    property bool dark: true
    readonly property bool shaderAvailable: GraphicsInfo.api !== GraphicsInfo.Software
    property real horizontalInset: 4
    property real verticalInset: 2
    property int moveDuration: 380
    property color baseColor: dark ? "#222428" : "#f5f6f8"
    property real materialMix: 0.10
    property real blurRadius: 0.7
    readonly property bool preblur: shaderAvailable && blurRadius > 2
    property real glassDepth: 7
    property real bevelWidth: 5
    property real cornerRadius: 14
    property real cornerExponent: 2
    property bool drawShadow: true
    property real edgeStrength: 1
    property real saturation: 1.2
    property real brightness: dark ? 1.12 : 1
    property real dispersion: 1.4
    property real refractionScale: 1
    property vector2d deformation: Qt.vector2d(0, 0)
    property real contentOffsetY: 0
    property rect fixedRect: Qt.rect(0, 0, 0, 0)
    property bool animationsEnabled: true
    property rect sourceRect: Qt.rect(0, 0, width, height)
    property bool ready: false
    property Item lastSelectedItem: null
    readonly property rect selectionRect: {
        if (fixedRect.width > 0 && fixedRect.height > 0)
            return fixedRect
        if (!lastSelectedItem || !lastSelectedItem.parent || !sourceItem)
            return Qt.rect(4, 2, width - 8, 44)
        return Qt.rect(lastSelectedItem.x + horizontalInset,
                       lastSelectedItem.y - contentOffsetY + verticalInset,
                       lastSelectedItem.width - 2 * horizontalInset,
                       lastSelectedItem.height - 2 * verticalInset)
    }

    onSelectedItemChanged: {
        if (selectedItem)
            lastSelectedItem = selectedItem
    }
    Component.onCompleted: {
        if (selectedItem)
            lastSelectedItem = selectedItem
        ready = true
    }

    Rectangle {
        id: fallbackBackdrop
        width: root.width
        height: root.height
        color: root.baseColor
        visible: false
    }

    ShaderEffectSource {
        id: backdropTexture
        width: root.width
        height: root.height
        sourceItem: root.sourceItem || fallbackBackdrop
        sourceRect: root.sourceItem ? root.sourceRect : Qt.rect(0, 0, root.width, root.height)
        hideSource: false
        visible: false
        live: root.shaderAvailable
        textureSize: Qt.size(Math.ceil(root.width * Screen.devicePixelRatio),
                             Math.ceil(root.height * Screen.devicePixelRatio))
    }

    // 先水平再垂直采样，折射时读取平滑后的背景。
    ShaderEffect {
        id: blurHorizontal
        anchors.fill: parent
        visible: false
        property var source: root.preblur ? backdropTexture : null
        property vector2d sampleStep: Qt.vector2d(root.blurRadius / (8 * Math.max(1, width)), 0)
        fragmentShader: "qrc:/shaders/glassblur.frag.qsb"
    }
    ShaderEffectSource {
        id: horizontalTexture
        sourceItem: root.preblur ? blurHorizontal : null
        visible: false
        textureSize: Qt.size(Math.ceil(root.width / 2), Math.ceil(root.height / 2))
    }
    ShaderEffect {
        id: blurVertical
        anchors.fill: parent
        visible: false
        property var source: root.preblur ? horizontalTexture : null
        property vector2d sampleStep: Qt.vector2d(0, root.blurRadius / (8 * Math.max(1, height)))
        fragmentShader: "qrc:/shaders/glassblur.frag.qsb"
    }
    ShaderEffectSource {
        id: blurredTexture
        sourceItem: root.preblur ? blurVertical : null
        visible: false
        textureSize: horizontalTexture.textureSize
    }

    Rectangle {
        visible: !root.shaderAvailable && root.selectedIndex >= 0
        x: root.selectionRect.x
        y: root.selectionRect.y
        width: root.selectionRect.width
        height: root.selectionRect.height
        radius: root.cornerRadius
        color: root.dark ? Qt.lighter(root.baseColor, 1.18) : Qt.darker(root.baseColor, 1.06)
        border.color: root.dark ? "#35ffffff" : "#22000000"
        Behavior on y {
            enabled: root.ready && root.animationsEnabled
            NumberAnimation { duration: root.moveDuration; easing.type: Easing.OutQuint }
        }
    }

    ShaderEffect {
        visible: root.shaderAvailable
        anchors.fill: parent
        property var source: root.preblur ? blurredTexture : backdropTexture
        property vector2d surfaceSize: Qt.vector2d(width, height)
        property real lensY: root.selectionRect.y
        property real lensHeight: root.selectionRect.height
        property real lensX: root.selectionRect.x
        property real lensWidth: root.selectionRect.width
        property real pixelSize: 1 / Screen.devicePixelRatio
        property real presence: root.selectedIndex >= 0 ? 1 : 0
        property real darkMode: root.dark ? 1 : 0
        property color baseColor: root.baseColor
        property real materialMix: root.materialMix
        property real blurRadius: root.blurRadius > 2 ? 0 : root.blurRadius
        property real glassDepth: root.glassDepth
        property real bevelWidth: root.bevelWidth
        property real cornerRadius: root.cornerRadius
        property real cornerExponent: root.cornerExponent
        property real shadowStrength: root.drawShadow ? 1 : 0
        property real edgeStrength: root.edgeStrength
        property real saturation: root.saturation
        property real brightness: root.brightness
        property real dispersion: root.dispersion
        property real refractionScale: root.refractionScale
        property vector2d deformation: root.deformation
        fragmentShader: "qrc:/shaders/liquidglass.frag.qsb"

        Behavior on lensY {
            enabled: root.ready && root.animationsEnabled
            NumberAnimation { duration: root.moveDuration; easing.type: Easing.OutQuint }
        }
        Behavior on lensHeight {
            enabled: root.ready && root.animationsEnabled
            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
        }
        Behavior on presence {
            enabled: root.ready && root.animationsEnabled
            NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
        }
    }
}
