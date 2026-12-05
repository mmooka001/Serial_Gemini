import QtQuick
import QtQuick.Shapes

// 将 mmooka 折线 M 居中放在双节点上方，形成猫耳与眼睛的轮廓。
Item {
    id: root
    property color strokeColor: "#ffffff"
    implicitWidth: 32
    implicitHeight: 32

    Shape {
        // 轮廓（含描边）的边界中心是 (14.5, 13.35)。
        x: root.width / 2 - 14.5
        y: root.height / 2 - 13.35
        width: 32
        height: 32
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: root.strokeColor
            strokeWidth: 1.7
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            startX: 10.6; startY: 19.5
            PathLine { x: 18.4; y: 19.5 }
        }
        ShapePath {
            strokeColor: root.strokeColor
            strokeWidth: 1.7
            fillColor: "transparent"
            PathAngleArc { centerX: 7; centerY: 19.5; radiusX: 3.6; radiusY: 3.6; startAngle: 0; sweepAngle: 360 }
        }
        ShapePath {
            strokeColor: root.strokeColor
            strokeWidth: 1.7
            fillColor: "transparent"
            PathAngleArc { centerX: 22; centerY: 19.5; radiusX: 3.6; radiusY: 3.6; startAngle: 0; sweepAngle: 360 }
        }
        ShapePath {
            strokeColor: root.strokeColor
            strokeWidth: 1.7
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            startX: 3.1; startY: 14.4
            PathLine { x: 6.7; y: 3.6 }
            PathLine { x: 14.5; y: 11.28 }
            PathLine { x: 22.3; y: 3.6 }
            PathLine { x: 25.9; y: 14.4 }
        }
    }
}
