import ".."
import QtQuick
import QtQuick.Shapes

// A card's face with Hyprland's corners: rounding.power shapes them as it does the
// windows' (2 is a circle's arc). Each corner is one cubic through the curve's middle.
Shape {
	id: root

	property color color: "transparent"
	property color borderColor: "transparent"
	property real borderWidth: 0
	property real radius: Theme.roundingWindow
	property real power: Theme.ui.rounding.power ?? 2

	// The stroke is centred on the path: half of it in from the edge.
	readonly property real i: borderWidth / 2
	readonly property real r: Math.max(0, Math.min(radius, width / 2, height / 2) - i)
	// The handle that puts the cubic's midpoint on |x|^p + |y|^p = 1.
	readonly property real k: r * (1 - (8 * Math.pow(2, -1 / Math.max(1, power)) - 4) / 3)

	preferredRendererType: Shape.CurveRenderer

	ShapePath {
		fillColor: root.color
		strokeColor: root.borderWidth > 0 ? root.borderColor : "transparent"
		strokeWidth: root.borderWidth
		joinStyle: ShapePath.RoundJoin

		startX: root.i + root.r
		startY: root.i

		PathLine { x: root.width - root.i - root.r; y: root.i }
		PathCubic {
			x: root.width - root.i; y: root.i + root.r
			control1X: root.width - root.i - root.k; control1Y: root.i
			control2X: root.width - root.i; control2Y: root.i + root.k
		}
		PathLine { x: root.width - root.i; y: root.height - root.i - root.r }
		PathCubic {
			x: root.width - root.i - root.r; y: root.height - root.i
			control1X: root.width - root.i; control1Y: root.height - root.i - root.k
			control2X: root.width - root.i - root.k; control2Y: root.height - root.i
		}
		PathLine { x: root.i + root.r; y: root.height - root.i }
		PathCubic {
			x: root.i; y: root.height - root.i - root.r
			control1X: root.i + root.k; control1Y: root.height - root.i
			control2X: root.i; control2Y: root.height - root.i - root.k
		}
		PathLine { x: root.i; y: root.i + root.r }
		PathCubic {
			x: root.i + root.r; y: root.i
			control1X: root.i; control1Y: root.i + root.k
			control2X: root.i + root.k; control2Y: root.i
		}
	}
}
