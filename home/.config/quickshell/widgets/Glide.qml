import ".."
import QtQuick

// The parent, moved by its view, slides there through `shift`; the view's own layout stays
// exact, so a height that comes late moves the rest too (a displaced transition loses it).
Item {
	id: glide

	// A top row gone moves the view's origin, not the rows: measured from it.
	property Flickable view: null
	// Off, it only takes note: for a view that is still sliding in.
	property bool active: true
	property real offset: 0
	property real last: NaN
	property real lastY: 0
	readonly property real place: parent.y - (view ? view.originY : 0)
	readonly property Translate shift: Translate {
		y: glide.offset
	}

	// Where the view first puts it is no move, nor where it corrects that (its origin, scrolled).
	property bool placed: false
	Component.onCompleted: Qt.callLater(() => {
		glide.last = glide.place;
		glide.lastY = glide.view ? glide.view.contentY : 0;
		glide.placed = true;
		// Made as the view scrolls to it, most likely.
		scrolled.restart();
	})

	// Scrolling past rows of other heights, the view guesses its origin anew: no move of
	// theirs, unless the rows changed just before (one gone at the end scrolls it too).
	Timer {
		id: scrolled
		interval: 150
	}
	Timer {
		id: changed
		interval: 1000
	}
	Connections {
		target: glide.view
		function onContentYChanged(): void {
			scrolled.restart();
		}
		function onCountChanged(): void {
			changed.restart();
		}
	}

	onPlaceChanged: {
		if (!placed)
			return;
		var scrolling = scrolled.running || (view !== null && (view.moving || view.contentY !== lastY));
		lastY = view ? view.contentY : 0;
		if (!isNaN(last) && active && !(scrolling && !changed.running)) {
			offset += last - place;
			slide.restart();
		}
		last = place;
	}

	NumberAnimation {
		id: slide
		target: glide
		property: "offset"
		to: 0
		// The drawers' curve.
		duration: Theme.animNormal
		easing.type: Easing.BezierSpline
		easing.bezierCurve: Theme.easeOutQuint
	}
}
