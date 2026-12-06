import QtQuick

Transition {
    id: motion
    required property Item panel
    property bool closing: false
    property real slideDistance: -14

    NumberAnimation {
        target: motion.panel
        property: "slideOffset"
        from: motion.closing ? 0 : motion.slideDistance
        to: motion.closing ? motion.slideDistance : 0
        duration: motion.closing ? 135 : 215
        easing.type: motion.closing ? Easing.InCubic : Easing.OutBack
        easing.overshoot: 0.7
    }

    NumberAnimation {
        property: "scale"
        from: motion.closing ? 1 : 0.91
        to: motion.closing ? 0.92 : 1
        duration: motion.closing ? 135 : 215
        easing.type: motion.closing ? Easing.InCubic : Easing.OutBack
        easing.overshoot: 0.8
    }
    NumberAnimation {
        property: "opacity"
        from: motion.closing ? 1 : 0
        to: motion.closing ? 0 : 1
        duration: 135
    }
}
