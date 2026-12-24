import "../.."
import "../../widgets"
import QtQuick

// Subtle shader-lit wrapper for bar items on hover.
Item {
	id: litRoot

	property bool lit: false
	property color rest: Theme.textMain
	property color towards: Theme.textMain
	property bool halo: false
	property real level: lit ? 1 : 0
	default property alias content: holder.data
	readonly property bool dim: Qt.colorEqual(rest, Theme.textDim)

	width: holder.childrenRect.width + 4
	height: holder.childrenRect.height + 4
	Behavior on level { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

	Item {
		id: holder
		x: 2
		y: 2
		width: childrenRect.width
		height: childrenRect.height
	}

	layer.enabled: true
	layer.samplerName: "source"
	layer.effect: ShaderEffect {
		property real lift: litRoot.level * (litRoot.dim ? 1 : 0.35)
		property color towards: litRoot.dim ? litRoot.towards : Theme.textStrong
		fragmentShader: Qt.resolvedUrl("../../shaders/lit.frag.qsb")
		layer.enabled: litRoot.halo
		layer.effect: Halo {}
	}
}
