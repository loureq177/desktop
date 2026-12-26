import ".."
import QtQuick
import QtQuick.Controls

// Only while there is something to scroll: a view a pixel short of its rows (rounding) has nothing.
// Appears while scrolling or hovering the right-edge gutter, and stays grabbable until the fade-out delay expires.
ScrollBar {
	id: bar

	// The view's offset in its own heights: unlike position, still when rows come or go.
	readonly property real offset: size > 0 ? position / size : 0
	property bool scrolling: false
	readonly property bool shown: scrolling || hovered || pressed

	visible: size < 0.99
	policy: ScrollBar.AlwaysOn
	hoverEnabled: true
	// Keep the 10px gutter interactive so hovering reveals and grabs the thumb even after it fades.
	interactive: true
	minimumSize: height > 0 ? Math.min(1, 36 / height) : 0.08
	implicitWidth: 10
	leftPadding: hovered || pressed ? 1 : 3
	rightPadding: 1
	onOffsetChanged: {
		scrolling = true;
		still.restart();
	}

	Timer {
		id: still
		interval: 1000
		onTriggered: bar.scrolling = false
	}

	background: Item {
		implicitWidth: 10
	}

	contentItem: Rectangle {
		implicitWidth: bar.hovered || bar.pressed ? 8 : 6
		radius: width / 2
		color: bar.pressed ? Theme.textDim : bar.hovered ? Theme.textMuted : Theme.border
		opacity: bar.shown ? 1 : 0

		Behavior on opacity {
			NumberAnimation {
				duration: Theme.animFast
			}
		}
	}
}
