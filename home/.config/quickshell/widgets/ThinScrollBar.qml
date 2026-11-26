import ".."
import QtQuick
import QtQuick.Controls

// Only while there is something to scroll: a view a pixel short of its rows (rounding) has nothing.
// Seen only while the view scrolls or the bar is dragged, gone the moment it stops.
ScrollBar {
	id: bar

	// The view's offset in its own heights: unlike position, still when rows come or go.
	readonly property real offset: size > 0 ? position / size : 0
	property bool scrolling: false

	visible: size < 0.99
	policy: ScrollBar.AlwaysOn
	// Unseen, it lets clicks through to the rows under it.
	interactive: scrolling || pressed
	onOffsetChanged: {
		scrolling = true;
		still.restart();
	}

	// Between a touchpad's events and a glide's frames: longer than either's gap.
	Timer {
		id: still
		interval: 100
		onTriggered: bar.scrolling = false
	}

	contentItem: Rectangle {
		implicitWidth: 4
		radius: Theme.roundingSubtle
		color: bar.pressed ? Theme.textDim : Theme.border
		opacity: bar.scrolling || bar.pressed ? 1 : 0
	}
}
