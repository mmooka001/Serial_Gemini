import QtQuick

Transition {
    id: motion
    required property Item panel
    property bool closing: false
    property real slideDistance: -12

    NumberAnimation {
        target: motion.panel
        property: "slideOffset"
        from: motion.closing ? 0 : motion.slideDistance
        to: motion.closing ? motion.slideDistance : 0
        duration: motion.closing ? 170 : 260
        easing.type: motion.closing ? Easing.InCubic : Easing.OutCubic
    }

    NumberAnimation {
        target: motion.panel
        property: "morphProgress"
        from: motion.closing ? 1 : 0
        to: motion.closing ? 0 : 1
        duration: motion.closing ? 165 : 280
        easing.type: motion.closing ? Easing.InCubic : Easing.OutCubic
    }

    // 贴近 FlClash 弹簧展开（轻微过冲后收稳，收起时向锚点顺滑回缩）。
    NumberAnimation {
        property: "scale"
        from: motion.closing ? 1 : 0.76
        to: motion.closing ? 0.80 : 1
        duration: motion.closing ? 170 : 280
        easing.type: motion.closing ? Easing.InCubic : Easing.OutBack
        easing.overshoot: 1.05
    }

    NumberAnimation {
        property: "opacity"
        from: motion.closing ? 1 : 0
        to: motion.closing ? 0 : 1
        duration: motion.closing ? 145 : 115
        easing.type: motion.closing ? Easing.InCubic : Easing.OutCubic
    }
}
