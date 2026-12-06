import QtQuick

// 只绘制材质，采样独立的背景层；文字和输入事件由上方的原始控件负责。
// 几何与光学参数严格对应 FlClash prism_ui/lib/liquid_glass.dart。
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

    // FlClash LiquidGlassStyle 参数（默认 menu 材质）
    property color baseColor: dark ? "#36383e" : "#fafbfd"
    property real materialMix: dark ? 0.63 : 0.55
    property real blurRadius: 12
    readonly property bool preblur: shaderAvailable && blurRadius > 2
    // 贴合 prism_ui 降采样模糊策略：让 1 个高斯 tap 约等于 1 个捕获像素。
    readonly property real blurDownsample: Math.max(1.5, Math.min(4.0, blurRadius / 3.6))
    property real refraction: 60
    property real bevelWidth: 20
    property real cornerRadius: 24
    property real saturation: dark ? 1.75 : 2.0
    property real brightness: dark ? 1.8 : 1.1
    property real contrast: dark ? -0.53 : 0.0
    property real rim: 0.0
    property real rimWidth: 1.3
    property real rimTail: 0.0
    property real rimFocus: 0.0
    property real rimAdded: 0.0
    property real endShade: 0.0
    property real dispersion: 0.0
    property real rimBlur: 0.0
    property real hairline: 0.0
    property real hairlineSide: 0.0
    property bool drawShadow: false

    // FlClash LiquidGlassRim 参数（menu / alert 外部细描边与 9 层加法高光）
    property real rimLineSide: dark ? 0.27 : 0.25
    property real rimLineCorner: dark ? 0.10 : 0.15
    property real rimLineFlat: dark ? 0.02 : 0.09
    property real rimShine: dark ? 0.22 : 0.16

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

    // --- prism_ui 精确 Impeller 超椭圆八分弧计算 ---
    function octantFit(ratio) {
        const table = [
            [2.0, 2.00000000, 1.13276676],
            [2.1, 2.18349805, 1.20311921],
            [2.2, 2.33888662, 1.28698796],
            [2.3, 2.48660575, 1.36351941],
            [2.4, 2.62226596, 1.44717976],
            [2.5, 2.75148990, 1.53385819],
            [3.0, 3.36298265, 1.98288283],
            [3.5, 4.08649929, 2.23811846],
            [4.0, 4.85481134, 2.47563463],
            [4.5, 5.62945551, 2.72948597],
            [5.0, 6.43023796, 2.98020421]
        ]
        const r = Math.max(2.0, ratio)
        const last = table[table.length - 1]
        const past = r - last[0]
        if (past > 0) {
            return {
                n: last[1] + 1.559599389 * past,
                jointAt: 1 - 1 / (last[2] + 0.522807185 * past)
            }
        }
        let idx = 0
        while (idx < table.length - 2 && r > table[idx + 1][0])
            idx++
        const a = table[idx]
        const b = table[idx + 1]
        const t = Math.max(0, (r - a[0]) / (b[0] - a[0]))
        const n = a[1] + (b[1] - a[1]) * t
        const k = a[2] + (b[2] - a[2]) * t
        return { n: n, jointAt: 1 - 1 / k }
    }

    function superellipseOctant(a, radius) {
        if (radius <= 1e-3 || a <= 1e-3)
            return { n: 0, jx: 0, jy: 0, arc: 0, cx: 0, cy: 0 }
        const fit = octantFit(a * 2 / radius)
        const n = fit.n
        const jx = fit.jointAt * a
        const jy = Math.pow(Math.max(1 - Math.pow(fit.jointAt, n), 1e-9), 1 / n) * a
        const tangent = Math.pow(Math.max(jx / Math.max(jy, 1e-6), 1e-6), n - 1)
        const diagonal = (jx - tangent * jy) / Math.max(1 - tangent, 1e-6)
        const meet = a - (1 - Math.SQRT1_2) * radius
        const arc = (meet - diagonal) * Math.SQRT2
        const chordX = meet - jx
        const chordY = meet - jy
        const chordSq = chordX * chordX + chordY * chordY
        const chordLen = Math.max(Math.sqrt(chordSq), 1e-6)
        const reach = Math.sqrt(Math.max(0, arc * arc - chordSq / 4))
        const cx = (jx + meet) / 2 + (chordY / chordLen) * reach
        const cy = (jy + meet) / 2 - (chordX / chordLen) * reach
        return { n: n, jx: jx, jy: jy, arc: arc, cx: cx, cy: cy }
    }

    function computeCurveParams(w, h, r) {
        const clamped = Math.min(Math.max(0, r), Math.min(w, h) / 2)
        const along = superellipseOctant(w / 2, clamped)
        const across = superellipseOctant(h / 2, clamped)
        return {
            along: Qt.vector4d(along.n, along.jx, along.jy, along.arc),
            across: Qt.vector4d(across.n, across.jx, across.jy, across.arc),
            centers: Qt.vector4d(along.cx, along.cy, across.cx, across.cy)
        }
    }

    function computeShineParams(w, h, r, shine) {
        if (shine <= 0 || w <= 1 || h <= 1) {
            const z = Qt.vector4d(0, 0, 0, 0)
            return { t0: z, t1: z, l0: z, l1: z }
        }
        const round = Math.min(Math.max(0, r), Math.min(w, h) / 2)
        const hw = w / 2
        const hh = h / 2
        const stops = [
            [1.53, 0.0, 0.68],
            [1.0,  0.0, 0.48],
            [0.3,  0.3, 0.38],
            [0.0,  1.0, 0.17],
            [0.0,  1.5, 0.07],
            [0.0,  2.0, 0.03]
        ]
        const turns = [0.0]
        const lits = [shine]
        for (let i = 0; i < stops.length; ++i) {
            const s = stops[i]
            const turn = Math.atan2(
                hw - Math.min(s[0] * round, hw),
                hh - Math.min(s[1] * round, hh)
            )
            turns.push(Math.max(turns[turns.length - 1], turn))
            lits.push(shine * s[2])
        }
        turns.push(Math.PI / 2)
        lits.push(0.0)
        return {
            t0: Qt.vector4d(turns[0], turns[1], turns[2], turns[3]),
            t1: Qt.vector4d(turns[4], turns[5], turns[6], turns[7]),
            l0: Qt.vector4d(lits[0], lits[1], lits[2], lits[3]),
            l1: Qt.vector4d(lits[4], lits[5], lits[6], lits[7])
        }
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
        smooth: true
        live: root.shaderAvailable
        textureSize: root.preblur
                     ? Qt.size(Math.max(1, Math.ceil(root.width * 2 / root.blurDownsample)),
                               Math.max(1, Math.ceil(root.height * 2 / root.blurDownsample)))
                     : Qt.size(Math.max(1, Math.ceil(root.width * Screen.devicePixelRatio)),
                               Math.max(1, Math.ceil(root.height * Screen.devicePixelRatio)))
    }

    // 先水平再垂直分离式高斯预模糊，折射采样直接读取平滑后的背景。
    ShaderEffect {
        id: blurHorizontal
        anchors.fill: parent
        visible: false
        property var source: root.preblur ? backdropTexture : null
        property vector2d sampleStep: Qt.vector2d((root.blurRadius / 3.6) / Math.max(1, width), 0)
        fragmentShader: "qrc:/shaders/glassblur.frag.qsb"
    }
    ShaderEffectSource {
        id: horizontalTexture
        sourceItem: root.preblur ? blurHorizontal : null
        visible: false
        smooth: true
        textureSize: Qt.size(Math.max(1, Math.ceil(root.width / root.blurDownsample)),
                             Math.max(1, Math.ceil(root.height / root.blurDownsample)))
    }
    ShaderEffect {
        id: blurVertical
        anchors.fill: parent
        visible: false
        property var source: root.preblur ? horizontalTexture : null
        property vector2d sampleStep: Qt.vector2d(0, (root.blurRadius / 3.6) / Math.max(1, height))
        fragmentShader: "qrc:/shaders/glassblur.frag.qsb"
    }
    ShaderEffectSource {
        id: blurredTexture
        sourceItem: root.preblur ? blurVertical : null
        visible: false
        smooth: true
        textureSize: horizontalTexture.textureSize
    }

    Rectangle {
        visible: !root.shaderAvailable && root.selectedIndex >= 0
        x: root.selectionRect.x
        y: root.selectionRect.y
        width: root.selectionRect.width
        height: root.selectionRect.height
        radius: root.cornerRadius
        color: root.dark ? Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.92)
                         : Qt.rgba(root.baseColor.r, root.baseColor.g, root.baseColor.b, 0.94)
        border.color: root.dark ? "#28ffffff" : "#1c000000"
        border.width: 1
        Behavior on y {
            enabled: root.ready && root.animationsEnabled
            NumberAnimation { duration: root.moveDuration; easing.type: Easing.OutQuint }
        }
    }

    ShaderEffect {
        id: glassEffect
        visible: root.shaderAvailable
        anchors.fill: parent

        property real lensX: root.selectionRect.x
        property real lensY: root.selectionRect.y
        property real lensWidth: root.selectionRect.width
        property real lensHeight: root.selectionRect.height

        readonly property var curveData: root.computeCurveParams(lensWidth, lensHeight, root.cornerRadius)
        readonly property var shineData: root.computeShineParams(lensWidth, lensHeight, root.cornerRadius, root.rimShine)

        property var source: root.preblur ? blurredTexture : backdropTexture
        property vector2d surfaceSize: Qt.vector2d(width, height)
        property vector4d lensRect: Qt.vector4d(lensX, lensY, lensWidth, lensHeight)
        property real pixelSize: 1 / Screen.devicePixelRatio
        property real presence: root.selectedIndex >= 0 ? 1 : 0
        property real darkMode: root.dark ? 1 : 0
        property real cornerRadius: root.cornerRadius
        property vector4d alongCurve: curveData.along
        property vector4d acrossCurve: curveData.across
        property vector4d arcCenters: curveData.centers
        property vector4d tint: Qt.vector4d(root.baseColor.r, root.baseColor.g, root.baseColor.b, root.materialMix)
        property vector4d optics: Qt.vector4d(root.refraction, root.saturation, root.brightness, root.contrast)
        property vector4d shapeOpt: Qt.vector4d(root.bevelWidth, root.blurRadius, root.rimBlur, root.drawShadow ? 1 : 0)
        property vector4d lightOpt: Qt.vector4d(root.rim, root.rimWidth, root.endShade, root.dispersion)
        property vector4d rimOpt: Qt.vector4d(root.rimTail, root.rimFocus, root.rimAdded, root.hairlineSide)
        property vector4d edgeOpt: Qt.vector4d(root.hairline, root.rimLineSide, root.rimLineCorner, root.rimLineFlat)
        property vector4d shineTurns0: shineData.t0
        property vector4d shineTurns1: shineData.t1
        property vector4d shineLit0: shineData.l0
        property vector4d shineLit1: shineData.l1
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
