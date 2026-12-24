import ".."
import QtQuick
import QtQuick.Shapes

// Superellipse gradient outline matching Hyprland's active border (odd-even ring, zero interior bleed).
Shape {
	id: ring

	property real borderWidth: 2
	property real radius: Theme.roundingShown
	property real power: Theme.ui.rounding.power ?? 2
	property color startColor: Theme.border
	property color endColor: Theme.border

	readonly property real rOuter: Math.max(0, Math.min(radius, width / 2, height / 2))
	readonly property real kOuter: rOuter * (1 - (8 * Math.pow(2, -1 / Math.max(1, power)) - 4) / 3)
	readonly property real bw: Math.max(0, Math.min(borderWidth, width / 2, height / 2))
	readonly property real rInner: Math.max(0, Math.min(radius - bw, (width - 2 * bw) / 2, (height - 2 * bw) / 2))
	readonly property real kInner: rInner * (1 - (8 * Math.pow(2, -1 / Math.max(1, power)) - 4) / 3)

	Behavior on startColor { ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
	Behavior on endColor { ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

	preferredRendererType: Shape.CurveRenderer

	ShapePath {
		fillRule: ShapePath.OddEvenFill
		strokeColor: "transparent"
		strokeWidth: 0
		fillGradient: LinearGradient {
			x1: 0
			y1: 0
			x2: ring.width
			y2: ring.height
			GradientStop { position: 0.0; color: ring.startColor }
			GradientStop { position: 1.0; color: ring.endColor }
		}

		startX: ring.rOuter
		startY: 0
		PathLine { x: ring.width - ring.rOuter; y: 0 }
		PathCubic {
			x: ring.width; y: ring.rOuter
			control1X: ring.width - ring.kOuter; control1Y: 0
			control2X: ring.width; control2Y: ring.kOuter
		}
		PathLine { x: ring.width; y: ring.height - ring.rOuter }
		PathCubic {
			x: ring.width - ring.rOuter; y: ring.height
			control1X: ring.width; control1Y: ring.height - ring.kOuter
			control2X: ring.width - ring.kOuter; control2Y: ring.height
		}
		PathLine { x: ring.rOuter; y: ring.height }
		PathCubic {
			x: 0; y: ring.height - ring.rOuter
			control1X: ring.kOuter; control1Y: ring.height
			control2X: 0; control2Y: ring.height - ring.kOuter
		}
		PathLine { x: 0; y: ring.rOuter }
		PathCubic {
			x: ring.rOuter; y: 0
			control1X: 0; control1Y: ring.kOuter
			control2X: ring.kOuter; control2Y: 0
		}

		PathMove { x: ring.bw + ring.rInner; y: ring.bw }
		PathLine { x: ring.width - ring.bw - ring.rInner; y: ring.bw }
		PathCubic {
			x: ring.width - ring.bw; y: ring.bw + ring.rInner
			control1X: ring.width - ring.bw - ring.kInner; control1Y: ring.bw
			control2X: ring.width - ring.bw; control2Y: ring.bw + ring.kInner
		}
		PathLine { x: ring.width - ring.bw; y: ring.height - ring.bw - ring.rInner }
		PathCubic {
			x: ring.width - ring.bw - ring.rInner; y: ring.height - ring.bw
			control1X: ring.width - ring.bw; control1Y: ring.height - ring.bw - ring.kInner
			control2X: ring.width - ring.bw - ring.kInner; control2Y: ring.height - ring.bw
		}
		PathLine { x: ring.bw + ring.rInner; y: ring.height - ring.bw }
		PathCubic {
			x: ring.bw; y: ring.height - ring.bw - ring.rInner
			control1X: ring.bw + ring.kInner; control1Y: ring.height - ring.bw
			control2X: ring.bw; control2Y: ring.height - ring.bw - ring.kInner
		}
		PathLine { x: ring.bw; y: ring.bw + ring.rInner }
		PathCubic {
			x: ring.bw + ring.rInner; y: ring.bw
			control1X: ring.bw; control1Y: ring.bw + ring.kInner
			control2X: ring.bw + ring.kInner; control2Y: ring.bw
		}
	}
}
