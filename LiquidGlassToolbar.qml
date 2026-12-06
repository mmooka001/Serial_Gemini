import QtQuick

Item {
    id: control

    required property Item sourceItem
    property rect sourceRect: Qt.rect(0, 0, width, height)
    property color baseColor: "#25292e"
    property bool dark: true
    property int currentIndex: 0
    property int count: 4
    property real itemHeight: 48
    property real spacing: 4
    property bool dragging: false
    readonly property int hoveredIndex: pointer.containsMouse ? indexAt(pointer.mouseY) : -1
    readonly property int pressedIndex: pointer.pressed ? pressIndex : -1
    readonly property int previewIndex: dragging ? indexAt(pointer.mouseY)
                                                 : (pointer.pressed && pressIndex >= 0 ? pressIndex : currentIndex)
    signal activated(int index, bool toggle)

    property int pressIndex: -1
    property bool initialized: false
    property bool settled: true
    property bool tapPop: false
    property real pointerX: width / 2
    property real pointerY: itemHeight / 2
    property real centerX: width / 2
    property real centerY: itemHeight / 2
    property real velocityX: 0
    property real velocityY: 0
    property real lift: 0
    property real liftVelocity: 0
    property real stretch: 0
    property real bendX: 0
    property real bendY: 0
    property int restIndex: 0

    readonly property bool lifting: pointer.pressed || dragging || tapPop
    readonly property real targetX: dragging ? width / 2 + Math.max(-2.5, rubberBand(pointerX - width / 2, 11)) : width / 2
    readonly property real targetY: {
        if (dragging)
            return constrainedY(pointerY)
        const idx = pointer.pressed && pressIndex >= 0
                    ? pressIndex
                    : (currentIndex >= 0 ? currentIndex : restIndex)
        return idx * (itemHeight + spacing) + itemHeight / 2
    }
    readonly property real restWidth: Math.max(1, width - 8)
    readonly property real restHeight: itemHeight - 4
    // 左侧为竖排导航栏：按下抬起时横向微涨不显瘦、纵向适度拉长呈紧凑竖向胶囊形（约 58 × 64）。
    readonly property real bubbleWidth: Math.max(1, (restWidth + 2 * lift) * (1 - stretch * 0.35))
    readonly property real bubbleHeight: Math.max(1, (restHeight + 20 * lift) * (1 + stretch))
    readonly property real bubbleRadius: {
        const restR = 14
        const capsuleR = Math.min(bubbleWidth, bubbleHeight) * 0.5
        return restR + (capsuleR - restR) * Math.max(0, Math.min(1, lift * 1.15))
    }

    function indexAt(y: real): int {
        return Math.max(0, Math.min(count - 1, Math.floor((y + spacing / 2) / (itemHeight + spacing))))
    }
    function rubberBand(distance: real, limit: real): real {
        return distance / (1 + Math.abs(distance) / limit)
    }
    function constrainedY(y: real): real {
        var minimum = itemHeight / 2
        var maximum = Math.max(0, count - 1) * (itemHeight + spacing) + minimum
        if (y < minimum) return minimum + rubberBand(y - minimum, 9)
        if (y > maximum) return maximum + rubberBand(y - maximum, 9)
        return y
    }
    function wake() {
        if (initialized) settled = false
    }
    function cancelDrag() {
        if (dragging) velocityY *= 0.35
        dragging = false
        pressIndex = -1
        wake()
    }
    function advance(dt: real) {
        dt = Math.max(0.001, Math.min(dt, 0.032))
        var steps = Math.ceil(dt / 0.008)
        var step = dt / steps
        var stiffness = 320
        var damping = 26
        // 贴近 FlClash _pressSpring (stiffness 311, damping ratio ~0.62) 驱动透镜抬起回弹。
        var liftStiffness = lifting ? 340 : 280
        var liftDamping = lifting ? 24 : 25
        var liftTarget = lifting ? 1.0 : 0.0

        if (dragging) {
            var followSpeed = (targetY - centerY) / dt
            velocityY += (followSpeed - velocityY) * (1 - Math.exp(-dt * 22))
            centerY = targetY
        }
        for (var i = 0; i < steps; ++i) {
            velocityX += ((targetX - centerX) * stiffness - velocityX * damping) * step
            centerX += velocityX * step
            if (!dragging) {
                velocityY += ((targetY - centerY) * stiffness - velocityY * damping) * step
                centerY += velocityY * step
            }
            liftVelocity += ((liftTarget - lift) * liftStiffness - liftVelocity * liftDamping) * step
            lift = Math.max(0, Math.min(1.18, lift + liftVelocity * step))
        }
        // 轻点释放后，等透镜弹到接近峰值再回落（同 FlClash _liftSnap）。
        if (tapPop && !pointer.pressed && !dragging && lift >= 0.90) {
            tapPop = false
        }

        var tension = targetY - centerY
        var desiredStretch = Math.max(-0.025, Math.min(0.085, Math.abs(velocityY) / 7200 + tension / 1100))
        var smoothing = 1 - Math.exp(-dt * 17)
        stretch += (desiredStretch - stretch) * smoothing
        bendX += (Math.max(-0.07, Math.min(0.07, (targetX - centerX) / 110)) - bendX) * smoothing
        bendY += (Math.max(-0.065, Math.min(0.065, velocityY / 9000)) - bendY) * smoothing

        if (!lifting && Math.abs(targetX - centerX) < 0.025 && Math.abs(targetY - centerY) < 0.025
                && Math.abs(velocityX) + Math.abs(velocityY) < 0.12
                && Math.abs(lift) < 0.002 && Math.abs(liftVelocity) < 0.05
                && Math.abs(stretch) + Math.abs(bendX) + Math.abs(bendY) < 0.001) {
            centerX = targetX
            centerY = targetY
            velocityX = 0
            velocityY = 0
            lift = 0
            liftVelocity = 0
            stretch = 0
            bendX = 0
            bendY = 0
            settled = true
        }
    }
    onTargetXChanged: wake()
    onTargetYChanged: wake()
    onDraggingChanged: wake()
    onLiftingChanged: wake()
    onCurrentIndexChanged: if (currentIndex >= 0) restIndex = currentIndex
    Component.onCompleted: {
        centerX = targetX
        centerY = targetY
        if (currentIndex >= 0) restIndex = currentIndex
        initialized = true
    }

    FrameAnimation {
        running: control.visible && !control.settled
        onTriggered: control.advance(frameTime)
    }
    Connections {
        target: control.Window.window
        function onActiveChanged() {
            if (target && !target.active) {
                control.tapPop = false
                control.cancelDrag()
            }
        }
    }

    // 抬起后的悬浮液态透镜：盖在图标上方，带放大、曲率折射与红蓝分光。
    LiquidGlassSelection {
        x: -14; y: -22
        width: control.width + 28
        height: control.height + 44
        visible: control.lift > 0.005
        sourceItem: control.sourceItem
        sourceRect: Qt.rect(control.sourceRect.x - 14, control.sourceRect.y - 22,
                            control.sourceRect.width + 28, control.sourceRect.height + 44)
        fixedRect: Qt.rect(control.centerX + 14 - control.bubbleWidth / 2,
                           control.centerY + 22 - control.bubbleHeight / 2,
                           control.bubbleWidth, control.bubbleHeight)
        selectedIndex: 0
        readonly property real liftFactor: Math.max(0, Math.min(1, control.lift))
        opacity: Math.min(1, liftFactor * 1.4)
        baseColor: control.dark ? "#ffffff" : "#ffffff"
        // 严格对应 prism_ui LiquidGlassStyle.lens.scale(lift)，透明画布下补轻微玻璃体透光
        materialMix: (control.dark ? 0.11 : 0.22) * liftFactor
        blurRadius: 0.0
        refraction: -5.2 * liftFactor
        bevelWidth: 6.5
        cornerRadius: control.bubbleRadius
        saturation: 1.0 + 0.15 * liftFactor
        brightness: 1.0 + (control.dark ? 0.33 : 0.03) * liftFactor
        contrast: 0.0
        rim: (control.dark ? 0.34 : 0.65) * liftFactor
        rimWidth: 1.2
        rimTail: 0.0
        rimFocus: 0.0
        rimAdded: 0.0
        endShade: 0.045 * liftFactor
        dispersion: 7.5 * liftFactor
        rimBlur: 1.5 * liftFactor
        hairline: 0.42 * liftFactor
        hairlineSide: 0.42 * liftFactor
        rimLineSide: 0.0
        rimShine: 0.0
        drawShadow: true
        dark: control.dark
        animationsEnabled: false
        deformation: Qt.vector2d(control.bendX, control.bendY)
    }

    MouseArea {
        id: pointer
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        preventStealing: true
        cursorShape: control.dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
        onPressed: (mouse) => {
            control.pressIndex = control.indexAt(mouse.y)
            control.pointerX = mouse.x
            control.pointerY = mouse.y
            control.tapPop = true
            control.wake()
        }
        onPositionChanged: (mouse) => {
            if (!pressed || control.pressIndex < 0) return
            if (!control.dragging && Math.max(Math.abs(mouse.x - control.pointerX),
                                             Math.abs(mouse.y - control.pointerY)) < 3) return
            control.pointerX = mouse.x
            control.pointerY = mouse.y
            control.dragging = true
        }
        onReleased: (mouse) => {
            const wasDragging = control.dragging
            const index = wasDragging ? control.indexAt(mouse.y) : control.pressIndex
            if (wasDragging) control.tapPop = false
            control.cancelDrag()
            if (index >= 0 && (wasDragging || containsMouse))
                control.activated(index, !wasDragging)
        }
        onCanceled: {
            control.tapPop = false
            control.cancelDrag()
        }
    }
}
