import ".."
import QtQuick

// Text in the shell's type: the UI font at the body size in the main colour,
// unless told otherwise. `tabular` keeps changing figures aligned; `mono` is for code/raw text.
Text {
	property bool mono: false
	property bool tabular: false

	// Hinted glyphs: Qt's own rendering is softer at these sizes.
	renderType: Text.NativeRendering

	font.family: mono ? Theme.fontMono : Theme.fontFamily
	font.features: tabular ? ({ "tnum": 1 }) : ({})
	font.pixelSize: Theme.fontSize
	color: Theme.textMain
}
